import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let renders = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("renders")
private let dataDir = renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")
private let W = 640, H = 360

@MainActor private func device() throws -> MTLDevice { try #require(MTLCreateSystemDefaultDevice()) }

private func location(_ id: String, _ c: Catalog) throws -> SceneDocument {
    var s = SceneFile.defaultScene(c)
    s.apply(try #require(c.locations.first { $0.id == id }))
    return s
}

/// Extension of the serialized render suite, so GPU timings are not shared with other tests.
extension RenderTests {
    /// Camera at (0, 1, 0) looking along -z; exposure 1, so the linear picture is cd/m².
    private func hazeInput(_ items: [DrawItem] = [], _ lights: [RenderLight] = [], visibility: Double) -> FrameInput {
        let cam = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: 50, position: [0, 1, 0], focusM: 5)
        let m = ViewMath.camera(cam, sensor: SensorMode(name: "t", widthMm: 36, heightMm: 20.25), aspect: 16.0 / 9)
        var f = FrameInput(items: items, lights: lights, view: m.view, proj: m.proj, kind: .monitor, exposure: 1)
        f.haze = Haze(visibilityM: visibility)
        return f
    }

    /// Mean of the middle 32 x 8 pixels (the march jitter averages out).
    private func centre(_ r: Renderer, _ f: FrameInput) throws -> Double {
        let px = try r.linear(f, rect: (0, 0, W, H), width: W, height: H)
        var sum = 0.0
        for y in (H / 2 - 4)..<(H / 2 + 4) { for x in (W / 2 - 16)..<(W / 2 + 16) { sum += Double(px[y * W + x].y) } }
        return sum / 256
    }

    @Test func hazeTransmittance() throws {
        let r = try Renderer(device: device())
        // an 18% card under 1000 lx as an emitter: nothing attenuates the light, nothing scatters from a lamp
        let L: Float = 0.18 * 1000 / .pi, ambient: Float = 20
        let card = DrawItem(mesh: Mesh(positions: [[-1, 0, -5], [1, 0, -5], [1, 2, -5], [-1, 2, -5]], normals: Array(repeating: [0, 0, 1], count: 4),
                                       indices: [0, 1, 2, 0, 2, 3]), transform: matrix_identity_float4x4,
                            material: .emissive(nits: L, rgb: [1, 1, 1]), views: [.monitor], castsShadow: false)
        var f = hazeInput([card], visibility: 10)
        f.hazeAmbient = SIMD3(repeating: ambient)
        let k = Exposure.scale(tStop: 8, shutterS: 0.02, iso: 800)
        f.exposure = Float(k)
        let t = exp(-3.912 / 10 * 5)
        let expected = 0.18 * t + k * Double(ambient) * (1 - t)
        let got = try centre(r, f)
        print("haze card at 5 m, V 10 m: \(got), expected \(expected)")
        #expect(abs(got - expected) <= 0.03 * expected)
    }

    /// Scattered luminance on a ray passing `h` from an isotropically emitting light `z0` along it, 0...60 m (Simpson).
    private func lineIntegral(sigma: Double, I: Double, h: Double, z0: Double, g: Double) -> Double {
        let n = 6000, d = 60.0 / Double(n)
        func f(_ s: Double) -> Double {
            let r = ((s - z0) * (s - z0) + h * h).squareRoot()
            let mu = (z0 - s) / r   // light travel direction against the direction back to the camera
            let phase = (1 - g * g) / (4 * .pi * pow(1 + g * g - 2 * g * mu, 1.5))
            return sigma * phase * I / (r * r) * exp(-sigma * (s + r))
        }
        var sum = f(0) + f(60)
        for i in 1..<n { sum += Double(i % 2 == 1 ? 4 : 2) * f(Double(i) * d) }
        return sum * d / 3
    }

    @Test func hazeInScatter() throws {
        let r = try Renderer(device: device())
        let h = 2.0, z0 = 20.0, I = 1e6
        // beam so wide that the profile is flat
        let light = RenderLight(id: UUID(), kind: .spot, position: [0, 3, -20], direction: [0, -1, 0], candela: Float(I),
                                beamDeg: 100_000, rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: false)
        for (sigma, g) in [(1e-4, 0.0), (0.01, 0.0), (0.01, 0.6)] {
            var f = hazeInput([], [light], visibility: 3.912 / sigma)
            f.hazeG = Float(g)
            let got = try centre(r, f), cpu = lineIntegral(sigma: sigma, I: I, h: h, z0: z0, g: g)
            print("haze in-scatter sigma \(sigma) g \(g): GPU \(got), CPU Simpson \(cpu), sigma*I/(4h) \(sigma * I / (4 * h))")
            #expect(abs(got - cpu) <= 0.1 * cpu)
            // the closed form holds for an unattenuated infinite line: only the thin case is near it
            if sigma < 1e-3 { #expect(abs(got - sigma * I / (4 * h)) <= 0.1 * sigma * I / (4 * h)) }
        }
    }

    @Test func hazeSunShaft() throws {
        let r = try Renderer(device: device())
        let c = Catalog.load(dataDir: dataDir)
        var s = try location("bedroom", c)
        s.lights = []
        var sun = SunSetting()
        (sun.local, sun.northDeg) = ("2026-06-21T17:00", 180)   // evening sun through the window on wall 0 (-x)
        s.sun = sun
        s.camera.position = [-0.6, 1.3, s.room.depth / 2 - 0.1]
        (s.camera.yawDeg, s.camera.pitchDeg) = ViewMath.angles(from: s.camera.position, to: [-0.6, 1.2, -1.8])
        s.camera.focalMm = 16
        (s.camera.iso, s.camera.tStop) = (100, 5.6)
        s.haze = Haze(visibilityM: 25)
        try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 1280, height: 720), to: renders.appendingPathComponent("haze_bedroom_shaft.png"))
        let px = try r.renderLinear(s, c, view: .monitor, width: W, height: H)
        let rect = Renderer.imageRect(s, c, view: .monitor, width: W, height: H)
        let m = ViewMath.camera(s.camera, sensor: c.imageSensor(s.camera), aspect: Double(rect.w) / Double(rect.h))
        let resolved = s.sunResolved
        let toSun = try #require(resolved.room.daylight).toSun
        // metres of sunlit air on each pixel's ray
        func lit(_ x: Int, _ y: Int) -> Double {
            let ray = ViewMath.ray(CGPoint(x: Double(x - rect.x) + 0.5, y: Double(y - rect.y) + 0.5), view: m.view, proj: m.proj,
                                   size: CGSize(width: rect.w, height: rect.h))
            let dir = simd_normalize(ray.direction)
            // to where the ray leaves the room (furniture ignored)
            let lo = SIMD3(-s.room.width / 2, 0, -s.room.depth / 2), hi = SIMD3(s.room.width / 2, s.room.height, s.room.depth / 2)
            let far = (0..<3).map { dir[$0] > 0 ? (hi[$0] - ray.origin[$0]) / dir[$0] : dir[$0] < 0 ? (lo[$0] - ray.origin[$0]) / dir[$0] : .infinity }
            let length = max(0, far.min() ?? 0), n = 60
            return (0..<n).reduce(0) { sum, i in
                sum + (resolved.room.sunlit(ray.origin + dir * (length * (Double(i) + 0.5) / Double(n)), toSun: toSun) ? length / Double(n) : 0)
            }
        }
        func mean(_ x: Int, _ y: Int) -> Double {
            var sum = 0.0
            for dy in -2...2 { for dx in -2...2 { sum += Double(px[(y + dy) * W + x + dx].y) } }
            return sum / 25
        }
        // the pair on one image row, 60 px apart, with the most sunlit air against none: geometry only, no brightness
        var best = (lit: 0.0, x: 0, other: 0, y: 0)
        for y in stride(from: rect.y + 20, to: rect.y + rect.h - 20, by: 12) {
            for x in stride(from: rect.x + 70, to: rect.x + rect.w - 70, by: 12) {
                let a = lit(x, y)
                guard a > best.lit else { continue }
                if let other = [x - 60, x + 60].first(where: { lit($0, y) == 0 }) { best = (a, x, other, y) }
            }
        }
        let a = mean(best.x, best.y), b = mean(best.other, best.y)
        print("haze shaft: pixel (\(best.x), \(best.y)) crosses \(best.lit) m of sunlit air = \(a); (\(best.other), \(best.y)) = \(b); ratio \(a / b)")
        #expect(best.lit > 0.3)
        #expect(a >= 1.5 * b)
    }

    /// Fog pass cost and a light drag with it, and pictures of presets in haze.
    @Test func hazePerformanceAndPictures() throws {
        let device = try device()
        let queue = try #require(device.makeCommandQueue())
        let c = Catalog.load(dataDir: dataDir)
        let r = try Renderer(device: device)
        for id in ["dining-living", "bar", "garage", "warehouse"] where c.locations.contains(where: { $0.id == id }) {
            for v in [nil, 25.0, 10.0] {
                var s = try location(id, c)
                s.haze = v.map(Haze.init)
                try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 1280, height: 720),
                                         to: renders.appendingPathComponent("haze_\(id)_\(v.map { String(Int($0)) } ?? "clear").png"))
            }
        }
        var s = try location("dining-living", c)
        let fixture = try #require(s.lights.first?.fixtureId ?? c.fixtures.first?.id)
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1])) }
        for i in s.lights.indices { s.lights[i].castsShadows = true; s.lights[i].candelaOverride = 5000 }
        s.sun = SunSetting()
        s.haze = Haze(visibilityM: 25)
        print("haze perf lights: \(Photometry.renderLights(s, c).count) incl. sun and windows")
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        func frame(_ s: SceneDocument) throws -> (gpu: Double, wall: Double) {
            let t = Date()
            let cb = try #require(queue.makeCommandBuffer())
            r.draw(s, c, view: .monitor, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
            cb.commit()
            cb.waitUntilCompleted()
            #expect(cb.error == nil)
            return ((cb.gpuEndTime - cb.gpuStartTime) * 1000, Date().timeIntervalSince(t) * 1000)
        }
        func gpu(_ on: Bool) throws -> Double {
            r.fogEnabled = on
            _ = try frame(s); _ = try frame(s)
            return try (0..<15).map { _ in try frame(s).gpu }.sorted()[7]
        }
        let without = try gpu(false), with = try gpu(true)
        print("haze fog pass: \(with - without) ms GPU (median, \(without) -> \(with)) at 1920x1080")
        var wall = 0.0
        for _ in 0..<30 { s.lights[0].position.x += 0.02; wall += try frame(s).wall }
        print("haze light drag \(wall / 30) ms/frame")
        #if !DEBUG
        #expect(with - without <= 4)
        #expect(wall / 30 <= 33)
        #endif
    }
}
