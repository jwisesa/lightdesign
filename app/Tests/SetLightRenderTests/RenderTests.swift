import ImageIO
import CoreGraphics
import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let renders = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("renders")
private let sensor = SensorMode(name: "test", widthMm: 36, heightMm: 20.25)   // 16:9
private let catalog = Catalog(cameras: [CameraBody(id: "cam", brand: "T", model: "T", modes: [sensor], unusableModes: [])])

private func rig(position: SIMD3<Double>, focus: Double, tStop: Double = 8, pitch: Double = 0, focal: Double = 50) -> CameraRig {
    CameraRig(bodyId: "cam", sensorMode: "test", lensId: "", focalMm: focal, position: position, pitchDeg: pitch,
              focusM: focus, tStop: tStop, shutterAngleDeg: 180, fps: 25, iso: 800)
}

/// Rectangle centred on `c`, spanned by half-extents `u` and `v`, normal u×v.
private func quad(_ c: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, albedo: Float) -> DrawItem {
    let n = simd_normalize(simd_cross(u, v))
    return DrawItem(mesh: Mesh(positions: [c - u - v, c + u - v, c + u + v, c - u + v], normals: [n, n, n, n],
                               indices: [0, 1, 2, 0, 2, 3]),
                    transform: matrix_identity_float4x4, material: .diffuse(albedo: SIMD3(repeating: albedo)),
                    views: [.monitor, .thirdEye], castsShadow: true)
}

private func spot(at p: SIMD3<Float>, toward t: SIMD3<Float>, candela: Float, beam: Float = 60, shadows: Bool = true) -> RenderLight {
    RenderLight(id: UUID(), kind: .spot, position: p, direction: simd_normalize(t - p), candela: candela, beamDeg: beam,
                rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: shadows)
}

@MainActor private func makeRenderer() throws -> Renderer {
    try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
}

private let W = 640, H = 360

/// Renders hand-built items through the real camera, exposure and optics code; also writes a PNG.
@MainActor private func render(_ r: Renderer, _ items: [DrawItem], _ lights: [RenderLight], _ cam: CameraRig, name: String) throws -> [SIMD4<Float>] {
    let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
    let shutter = Exposure.shutterSeconds(angleDeg: cam.shutterAngleDeg, fps: cam.fps)
    let input = FrameInput(
        items: items, lights: lights, view: m.view, proj: m.proj, kind: .monitor,
        exposure: Float(Exposure.scale(tStop: cam.tStop, shutterS: shutter, iso: cam.iso)),
        cocInfinityPx: Float(Optics.cocPixels(depthM: 1e7, camera: cam, sensor: sensor, imageWidthPx: W)),
        focusM: Float(cam.focusM))
    let rect = (x: 0, y: 0, w: W, h: H)
    try ImageExport.writePNG(r.image(input, rect: rect, width: W, height: H), to: renders.appendingPathComponent("\(name).png"))
    return try r.linear(input, rect: rect, width: W, height: H)
}

@Suite(.serialized) @MainActor struct RenderTests {
    @Test func shaderLibraryCompiles() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        _ = try device.makeLibrary(source: Shaders.source, options: nil)
        _ = try Renderer(device: device)
    }

    /// 18% card facing a spot, camera at `distance` along the light axis side.
    private func greyCard(_ r: Renderer, lightDistance d: Float, name: String) throws -> Float {
        let card = quad([0, 1, 0], [0.5, 0, 0], [0, 0.5, 0], albedo: 0.18)
        // 1000 lx at 2 m
        let light = spot(at: [0, 1, d], toward: [0, 1, 0], candela: 4000)
        let px = try render(r, [card], [light], rig(position: [0, 1, 1.5], focus: 1.5), name: name)
        return px[(H / 2) * W + W / 2].y
    }

    @Test func greyCardAndInverseSquare() throws {
        let r = try makeRenderer()
        let near = try greyCard(r, lightDistance: 2, name: "greycard")
        let far = try greyCard(r, lightDistance: 4, name: "greycard_far")
        print("grey card \(near), doubled distance \(far), \(log2(far / near)) stops")
        #expect(near >= 0.143 && near <= 0.227)
        #expect(abs(log2(far / near) + 2) <= 0.15)
    }

    @Test func shadow() throws {
        let r = try makeRenderer()
        let floor = quad([0, 0, 0], [3, 0, 0], [0, 0, -3], albedo: 0.5)
        // blocker 1 m above x = 0, light straight above it
        let box = quad([0, 1, 0], [0.4, 0, 0], [0, 0, -0.4], albedo: 0.5)
        let light = spot(at: [0, 3, 0], toward: [0, 0, 0], candela: 9000, beam: 90)
        let cam = rig(position: [0, 3, 5], focus: 5.8, pitch: -31, focal: 35)
        // camera sees under the blocker: floor point (0,0,0.4) is shadowed, (1.2,0,0.4) lit
        let px = try render(r, [floor, box], [light], cam, name: "shadow")
        let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
        func value(_ p: SIMD3<Double>) throws -> Float {
            let q = try #require(ViewMath.project(p, view: m.view, proj: m.proj, size: CGSize(width: W, height: H)))
            return px[Int(q.y) * W + Int(q.x)].y
        }
        let dark = try value([0, 0, 0.4]), lit = try value([1.2, 0, 0.4])
        print("shadow \(dark) / lit \(lit)")
        #expect(lit > 0.01)
        #expect(dark < 0.05 * lit)
    }

    /// 10–90% width of a vertical albedo edge at `depth`, in pixels.
    private func edgeWidth(_ r: Renderer, depth: Float, cam: CameraRig, name: String) throws -> Double {
        let left = quad([-2, 1, -depth], [2, 0, 0], [0, 2, 0], albedo: 0.05)
        let right = quad([2, 1, -depth], [2, 0, 0], [0, 2, 0], albedo: 0.8)
        let light = spot(at: [0, 1, 6], toward: [0, 1, -depth], candela: 60000, beam: 90, shadows: false)
        let px = try render(r, [left, right], [light], cam, name: name)
        // average rows to cancel the sampling noise
        var line = [Double](repeating: 0, count: W)
        for y in (H / 2 - 40)..<(H / 2 + 40) { for x in 0..<W { line[x] += Double(px[y * W + x].y) / 80 } }
        let lo = line[W / 2 - 60], hi = line[W / 2 + 60]
        func crossing(_ f: Double) -> Double {
            let v = lo + (hi - lo) * f
            for x in (W / 2 - 60)..<(W / 2 + 60) where line[x] < v && line[x + 1] >= v {
                return Double(x) + (v - line[x]) / (line[x + 1] - line[x])
            }
            return .nan
        }
        return crossing(0.9) - crossing(0.1)
    }

    @Test func depthOfField() throws {
        let r = try makeRenderer()
        let cam = rig(position: [0, 1, 0], focus: 2, tStop: 2, focal: 50)
        let expected = Optics.cocPixels(depthM: 4, camera: cam, sensor: sensor, imageWidthPx: W)
        let blurred = try edgeWidth(r, depth: 4, cam: cam, name: "dof_blurred")
        let sharp = try edgeWidth(r, depth: 2, cam: cam, name: "dof_sharp")
        print("edge width at 2x focus \(blurred) px, cocPixels \(expected); at focus \(sharp) px")
        #expect(abs(blurred - expected) <= 0.3 * expected)
        #expect(sharp <= 2)
    }

    @Test func performance() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let data = renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")
        let c = Catalog.load(dataDir: data)
        var s = SceneFile.defaultScene(c)
        s.character.characterId = c.characters.first?.id   // textured character when converted
        let fixture = try #require(s.lights.first?.fixtureId ?? c.fixtures.first?.id)
        while s.lights.count < 4 {
            s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1]))
        }
        for i in s.lights.indices { s.lights[i].castsShadows = true; s.lights[i].candelaOverride = s.lights[i].candelaOverride ?? 5000 }
        #expect(Photometry.renderLights(s, c).filter { $0.candela > 0 }.count >= 4)
        #expect(!SceneMeshes.build(s, c).isEmpty)

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        for view in [ViewKind.monitor, .thirdEye] {
            var gpu = 0.0
            func frame() throws {
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
                gpu += cb.gpuEndTime - cb.gpuStartTime
            }
            try frame()   // warm up
            gpu = 0
            let start = Date()
            for _ in 0..<100 { try frame() }
            let ms = Date().timeIntervalSince(start) * 10
            print("\(view.rawValue) 1920x1080, 4 shadowed lights: \(ms) ms/frame wall, \(gpu * 10) ms GPU")
            #expect(ms <= 33)
            // dragging a light: geometry is rebuilt every frame
            let drag = Date()
            var worst = 0.0
            for _ in 0..<30 {
                s.lights[0].position.x += 0.02
                let t = Date()
                try frame()
                worst = max(worst, Date().timeIntervalSince(t) * 1000)
            }
            print("\(view.rawValue) worst drag frame \(worst) ms")
            #if !DEBUG
            #expect(worst <= 33)
            #endif
            let moving = Date().timeIntervalSince(drag) * 1000 / 30
            print("\(view.rawValue) while moving a light: \(moving) ms/frame wall")
            #if !DEBUG
            #expect(moving <= 33)
            #endif
            var settle = 0
            while !r.bounceConverged && settle < 20 { try frame(); settle += 1 }
            print("\(view.rawValue) bounce converged \(settle) frames after the drag")
            #expect(r.bounceConverged && settle <= 10)
        }
        // exports, each under 500 ms
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        func timed(_ name: String, _ work: () throws -> Void) rethrows {
            let t = Date()
            try work()
            let ms = Date().timeIntervalSince(t) * 1000
            print("\(name) export \(ms) ms")
            #if !DEBUG
            #expect(ms < 500)
            #endif
        }
        try timed("still") {
            try ImageExport.writeStill(r.renderImage(s, c, view: .monitor, width: 1920, height: 1080), s, c, to: out.appendingPathComponent("s.png"))
        }
        try timed("pdf") { try PlanExport.write(FloorPlan(s, c), to: out.appendingPathComponent("p.pdf")) }
        try timed("svg") { try PlanExport.write(FloorPlan(s, c), to: out.appendingPathComponent("p.svg")) }
    }
}

extension RenderTests {
    private func closedRoom(albedo: Double? = nil) -> Room {
        var room = Room(hasCeiling: true)
        if let a = albedo { (room.wallAlbedo, room.floorAlbedo, room.ceilingAlbedo) = (a, a, a) }
        return room
    }
    private func roomItems(_ room: Room) -> [DrawItem] {
        var s = SceneDocument(camera: rig(position: [0, 1, 0], focus: 1))
        s.room = room
        return Array(SceneMeshes.build(static: s, catalog).prefix(room.hasCeiling ? 6 : 5))
    }
    private func frameInput(_ items: [DrawItem], _ lights: [RenderLight], _ cam: CameraRig, room: Room) -> FrameInput {
        let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
        let shutter = Exposure.shutterSeconds(angleDeg: cam.shutterAngleDeg, fps: cam.fps)
        return FrameInput(items: items, lights: lights, view: m.view, proj: m.proj, kind: .monitor,
                          exposure: Float(Exposure.scale(tStop: cam.tStop, shutterS: shutter, iso: cam.iso)), room: room)
    }

    @Test func directEnergyOnPatches() throws {
        let r = try makeRenderer()
        let room = closedRoom()
        let light = spot(at: [0, 2, 0], toward: [0, 0, 0], candela: 10000, beam: 40)
        let input = frameInput(roomItems(room), [light], rig(position: [0, 1.5, 2], focus: 2), room: room)
        _ = try r.image(input, rect: (0, 0, W, H), width: W, height: H)
        try ImageExport.writePNG(r.image(input, rect: (0, 0, W, H), width: W, height: H), to: renders.appendingPathComponent("direct_energy.png"))
        var total = 0.0
        for (p, e) in zip(r.bounce.patches, r.bounce.Ed) { total += Double(p.area * e.y) }
        let steps = 2000, top = Double.pi / 3, h = top / Double(steps)
        func f(_ t: Double) -> Double { exp(-log(2.0) * pow(t / (.pi / 9), 2)) * sin(t) }
        var sum = f(0) + f(top)
        for i in 1..<steps { sum += Double(i % 2 == 1 ? 4 : 2) * f(Double(i) * h) }
        let phi = 2 * .pi * 10000 * sum * h / 3
        print("direct flux on patches \(total) lm, analytic \(phi) lm")
        #expect(abs(total - phi) <= 0.03 * phi)
    }

    @Test func greyCardWithBounce() throws {
        let r = try makeRenderer()
        for albedo in [0.0, 0.6] {
            var room = closedRoom(albedo: albedo == 0 ? 0 : nil)
            room.wallAlbedo = albedo
            // card tessellated so that its centre is a gather vertex
            var cells: [DrawItem] = []
            for i in 0..<8 {
                for j in 0..<8 {
                    var q = quad([-0.5 + (Float(i) + 0.5) / 8, 0.5 + (Float(j) + 0.5) / 8, 0], [1 / 16, 0, 0], [0, 1 / 16, 0], albedo: 0.18)
                    q.receivesBounce = true
                    cells.append(q)
                }
            }
            let input = frameInput(roomItems(room) + cells, [spot(at: [0, 1, 2], toward: [0, 1, 0], candela: 4000)],
                                   rig(position: [0, 1, 1.5], focus: 1.5), room: room)
            try ImageExport.writePNG(r.image(input, rect: (0, 0, W, H), width: W, height: H),
                                     to: renders.appendingPathComponent("greycard_bounce_\(Int(albedo * 10)).png"))
            let px = try r.linear(input, rect: (0, 0, W, H), width: W, height: H)[(H / 2) * W + W / 2].y
            let eInd = Radiosity.gather(p: [0, 1, 0], n: [0, 0, 1], patches: r.bounce.patches, M: r.bounce.M).y
            let expected = 0.18 * (1000 + eInd) / 1000
            print("card, walls \(albedo): \(px), E_ind \(eInd) lx, expected \(expected)")
            if albedo == 0 { #expect(px >= 0.143 && px <= 0.227) } else { #expect(abs(px - expected) <= 0.05 * expected) }
        }
    }

    @Test func shadowSide() throws {
        let r = try makeRenderer()
        let data = renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")
        let c = Catalog.load(dataDir: data)
        var s = SceneFile.defaultScene(c)
        s.character.characterId = nil   // the assertions below probe the mannequin mesh
        for on in [false, true] {
            s.bounce = on
            try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 1920, height: 1080),
                                     to: renders.appendingPathComponent("bounce_\(on ? "on" : "off").png"))
        }
        // key only, in front; look at the back
        s.lights.removeAll { $0.name != "Key" }
        #expect(s.lights.count == 1)
        let body = SceneMeshes.build(static: s, c)[s.room.hasCeiling ? 6 : 5].mesh
        let target = SIMD3<Float>(0, Float(s.character.heightM) * 0.65, Float(s.character.position.z) - 1)
        let v = try #require(body.positions.indices.filter { body.normals[$0].z < -0.99 }
            .min { simd_distance(body.positions[$0], target) < simd_distance(body.positions[$1], target) })
        let p = body.positions[v], n = body.normals[v]
        s.camera.position = SIMD3<Double>(Double(p.x), Double(p.y), Double(p.z) - 1.2)
        (s.camera.yawDeg, s.camera.pitchDeg) = ViewMath.angles(from: s.camera.position, to: SIMD3<Double>(p))
        s.camera.focusM = 1.2
        let m = ViewMath.camera(s.camera, sensor: c.imageSensor(s.camera), aspect: c.imageSensor(s.camera).widthMm / c.imageSensor(s.camera).heightMm)
        let rect = Renderer.imageRect(s, c, view: .monitor, width: W, height: H)
        let q = try #require(ViewMath.project(SIMD3<Double>(p), view: m.view, proj: m.proj, size: CGSize(width: rect.w, height: rect.h)))
        let index = (Int(q.y) + rect.y) * W + Int(q.x) + rect.x
        s.bounce = false
        let off = try r.renderLinear(s, c, view: .monitor, width: W, height: H)[index].y
        s.bounce = true
        let on = try r.renderLinear(s, c, view: .monitor, width: W, height: H)[index].y
        let shutter = Exposure.shutterSeconds(angleDeg: s.camera.shutterAngleDeg, fps: s.camera.fps)
        let k = Float(Exposure.scale(tStop: s.camera.tStop, shutterS: shutter, iso: s.camera.iso))
        let e = Radiosity.gather(p: p, n: n, patches: r.bounce.patches, M: r.bounce.M).y
        let expected = k * Float(s.character.albedo) * e / .pi
        print("back pixel: off \(off), on \(on), CPU gather \(expected)")
        #expect(off == 0)
        #expect(on > 0)
        #expect(abs(on - expected) <= 0.05 * expected)
    }
}

/// UI aiming must be the inverse of the forward vector used by lights, gizmos and the camera.
@Test func aimingMatchesForward() {
    let from = SIMD3<Double>(1, 2, 3), to = SIMD3<Double>(-1, 0.5, -2)
    let a = ViewMath.angles(from: from, to: to)
    #expect(simd_distance(ViewMath.forward(yawDeg: a.yaw, tiltDeg: a.pitch), simd_normalize(to - from)) < 1e-9)
}

extension RenderTests {
    private var dataCatalog: Catalog {
        Catalog.load(dataDir: renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data"))
    }
    private func location(_ id: String, _ c: Catalog) throws -> SceneDocument {
        var s = SceneFile.defaultScene(c)
        s.apply(try #require(c.locations.first { $0.id == id }))
        return s
    }

    @Test func locationRenders() throws {
        let r = try makeRenderer()
        let c = dataCatalog
        for preset in c.locations {
            var s = try location(preset.id, c)
            s.camera.focalMm = 25
            s.orbit = OrbitState(target: [0, 0.8, 0], azimuthDeg: 20, elevationDeg: 40, distanceM: s.room.width * 1.7)
            r.gizmos = Gizmos(camera: false, lights: [])
            for view in [ViewKind.monitor, .thirdEye] {
                try ImageExport.writePNG(r.renderImage(s, c, view: view, width: 1280, height: 720),
                                         to: renders.appendingPathComponent("loc_\(preset.id)_\(view.rawValue).png"))
            }
        }
    }

    @Test func stillHasSlateAndMetadata() throws {
        let r = try makeRenderer()
        let c = dataCatalog
        let s = SceneFile.defaultScene(c)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("still-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try ImageExport.writeStill(r.renderImage(s, c, view: .monitor, width: 1920, height: 1080), s, c, to: url)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let p = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(p[kCGImagePropertyPixelWidth] as? Int == 1920 && p[kCGImagePropertyPixelHeight] as? Int == 1200)
        let png = try #require(p[kCGImagePropertyPNGDictionary] as? [CFString: Any])
        #expect((png[kCGImagePropertyPNGDescription] as? String)?.contains("\"tStop\":2.8") == true)
    }

    @Test func darkWindowIsNoWindow() throws {
        let r = try makeRenderer()
        let c = dataCatalog
        var s = try location("bedroom", c)
        s.room.skyLuminance = nil
        let dark = try r.renderLinear(s, c, view: .monitor, width: W, height: H)
        s.room.windows = nil
        // a fresh renderer: a warm-started solve would differ in the last bits
        #expect(try makeRenderer().renderLinear(s, c, view: .monitor, width: W, height: H) == dark)
    }

    @Test func movingAPropRebuildsOnlyThatProp() throws {
        let r = try makeRenderer()
        let c = dataCatalog
        var s = try location("office", c)
        _ = try r.renderImage(s, c, view: .monitor, width: W, height: H)
        let (fixed, built) = (r.staticBuilds, r.propBuilds)
        #expect(built == s.props?.count)
        s.props?[0].position.x -= 1
        _ = try r.renderImage(s, c, view: .monitor, width: W, height: H)
        #expect(r.staticBuilds == fixed && r.propBuilds == built + 1)
    }

    @Test func propDragPerformance() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = dataCatalog
        var s = try location("dining-living", c)
        s.room.skyLuminance = nil   // exactly four shadowed lights
        let fixture = try #require(s.lights.first?.fixtureId)
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1])) }
        for i in s.lights.indices { s.lights[i].candelaOverride = 5000 }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        for daylight in [false, true] {
            s.room.skyLuminance = daylight ? Photometry.skyLuminance : nil
            for view in [ViewKind.monitor, .thirdEye] {
                func frame() throws {
                    let cb = try #require(queue.makeCommandBuffer())
                    r.draw(s, c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                    cb.commit()
                    cb.waitUntilCompleted()
                    #expect(cb.error == nil)
                }
                let load = Date()
                try frame()
                print("preset first frame \(Date().timeIntervalSince(load) * 1000) ms")
                #if !DEBUG
                #expect(Date().timeIntervalSince(load) < 1)
                #endif
                var worst = 0.0
                let drag = Date()
                for _ in 0..<30 {
                    s.props?[0].position.x -= 0.01
                    let t = Date()
                    try frame()
                    worst = max(worst, Date().timeIntervalSince(t) * 1000)
                }
                print("\(view.rawValue) prop drag, daylight \(daylight): \(Date().timeIntervalSince(drag) * 1000 / 30) ms/frame, worst \(worst) ms")
                #if !DEBUG
                #expect(worst <= 33)
                #endif
            }
        }
    }
}
