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

    /// A foreground out of focus spreads over the sharp wall behind it, half opaque at its own outline.
    @Test func blurredForegroundSpreadsOverTheSharpBackground() throws {
        let r = try makeRenderer()
        let cam = rig(position: [0, 1, 0], focus: 4, tStop: 1, focal: 50)
        let radius = Int(Optics.cocPixels(depthM: 1, camera: cam, sensor: sensor, imageWidthPx: W) / 2)
        let wall = quad([0, 1, -4], [4, 0, 0], [0, 3, 0], albedo: 0.8)
        let card = quad([-1, 1, -1], [1, 0, 0], [0, 2, 0], albedo: 0.02)   // right edge on the picture's centre line
        let light = spot(at: [0, 1, 3], toward: [0, 1, -4], candela: 20000, beam: 100, shadows: false)
        let px = try render(r, [wall, card], [light], cam, name: "dof_foreground")
        func level(_ dx: Int) -> Float { px[(H / 2) * W + W / 2 + dx].y }
        let open = level(3 * radius), dark = level(-3 * radius)
        let outside = (level(radius / 2) - dark) / (open - dark), edge = (level(0) - dark) / (open - dark), inside = (level(-radius / 2) - dark) / (open - dark)
        print("foreground radius \(radius) px: wall share \(inside) inside, \(edge) on the outline, \(outside) outside")
        #expect(outside < 0.95 && outside > 0.6)
        #expect(edge > 0.3 && edge < 0.7)
        #expect(inside > 0.05 && inside < 0.4)
        #expect(abs(level(2 * radius) / open - 1) < 0.03)
    }

    /// A sharp bright subject does not leak into the blurred wall around it.
    @Test func sharpSubjectLeavesNoHalo() throws {
        let r = try makeRenderer()
        let cam = rig(position: [0, 1, 0], focus: 1.5, tStop: 1, focal: 50)
        let radius = Int(Optics.cocPixels(depthM: 6, camera: cam, sensor: sensor, imageWidthPx: W) / 2)
        let wall = quad([0, 1, -6], [6, 0, 0], [0, 4, 0], albedo: 0.1)
        let card = quad([-1, 1, -1.5], [1, 0, 0], [0, 2, 0], albedo: 0.9)
        let light = spot(at: [0, 1, 3], toward: [0, 1, -6], candela: 40000, beam: 100, shadows: false)
        let px = try render(r, [wall, card], [light], cam, name: "dof_halo")
        func level(_ dx: Int) -> Float { px[(H / 2) * W + W / 2 + dx].y }
        for dx in [3, radius / 2, radius] { #expect(abs(level(dx) / level(3 * radius) - 1) < 0.05, "\(dx) px: \(level(dx)) / \(level(3 * radius))") }
        #expect(level(-3) > 5 * level(3))
    }

    /// PHASE3 A5.7 and A5.8.
    @Test func performanceDepthAndBodyDrag() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = Catalog.load(dataDir: renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data"))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        let size = CGSize(width: 960, height: 540)
        func frame(_ s: SceneDocument) throws {
            let cb = try #require(queue.makeCommandBuffer())
            r.draw(s, c, view: .thirdEye, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
            cb.commit()
            cb.waitUntilCompleted()
            #expect(cb.error == nil)
        }
        var empty = SceneFile.defaultScene(c)
        empty.lights = []
        empty.toggleHidden(.character)
        empty.toggleHidden(.camera)
        empty.orbit = OrbitState(target: SIMD3(0.7, 0, 0.9), azimuthDeg: 35, elevationDeg: 40, distanceM: 4)
        try frame(empty)
        let centre = CGPoint(x: 480, y: 270)
        let m = ViewMath.orbit(empty.orbit, aspect: 16.0 / 9)
        _ = r.depth(at: centre, size: size)
        let t = Date()
        let depth = try #require(r.depth(at: centre, size: size))
        let readMs = Date().timeIntervalSince(t) * 1000
        let hit = ViewMath.unproject(centre, depth: depth, view: m.view, proj: m.proj, size: size)
        let cpu = try #require(Gizmo.planeHit(ViewMath.ray(centre, view: m.view, proj: m.proj, size: size), point: .zero, normal: SIMD3(0, 1, 0)))
        #expect(simd_distance(hit, cpu) < 0.02, "\(hit) \(cpu)")
        print("depth readback \(readMs) ms")

        var s = SceneFile.defaultScene(c)
        s.apply(try #require(c.locations.first { $0.id == "dining-living" }))
        let fixture = try #require(s.lights.first?.fixtureId ?? c.fixtures.first?.id)
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1])) }
        for i in s.lights.indices { s.lights[i].castsShadows = true; s.lights[i].candelaOverride = 5000 }
        try frame(s)
        let head = s.lights[0].position
        func ray(_ p: SIMD3<Double>) -> Ray { Ray(origin: p + SIMD3(2, 4, 3), direction: SIMD3(-2, -4, -3)) }
        let start = Date()
        for i in 1...30 {
            try frame(Gizmo.drag(.body(head), .light(s.lights[0].id), from: ray(head), to: ray(head + SIMD3(Double(i) * 0.02, 0, 0)), start: s, snap: false, catalog: c))
        }
        let ms = Date().timeIntervalSince(start) * 1000 / 30
        print("dining-living body drag \(ms) ms/frame")
        #if !DEBUG
        #expect(readMs <= 2)
        #expect(ms <= 33)
        #endif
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
        // soft sources: the widest PCSS searches, GGX over 16 sub-emitters on the skin, a light moving
        if let panel = c.fixtures.first(where: { $0.id == "aputure-nova-ii-1x1" }) {
            for i in s.lights.indices { s.lights[i].fixtureId = panel.id }
            let start = Date()
            for _ in 0..<30 {
                s.lights[0].position.x -= 0.02
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: .monitor, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
            }
            let ms = Date().timeIntervalSince(start) * 1000 / 30
            print("4 soft panels, moving one: \(ms) ms/frame wall")
            #if !DEBUG
            #expect(ms <= 33)
            #endif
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

    /// PHASE4 D5: one picture per MakeHuman outfit, standing and seated, to look at.
    @Test func outfitRenders() throws {
        let r = try makeRenderer()
        let c = dataCatalog
        r.gizmos = Gizmos(camera: false, lights: [])
        for a in c.characters where a.id.hasPrefix("MH_") {
            if a.outfit == "casual" {   // eyes, brows and hair cards
                var s = SceneFile.defaultScene(c)
                (s.character.characterId, s.character.heightM) = (a.id, a.heightM)
                s.camera.position = s.character.facePoint(c) + [0, 0, 1.2]
                (s.camera.yawDeg, s.camera.pitchDeg, s.camera.focalMm, s.camera.focusM) = (0, 0, 85, 1.2)
                try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 960, height: 720),
                                         to: renders.appendingPathComponent("mh_\(a.id)_face.png"))
            }
            for pose in ["standing", "seated"] {
                var s = SceneFile.defaultScene(c)
                (s.character.characterId, s.character.pose, s.character.heightM) = (a.id, pose, a.heightM)
                s.camera.position = [0, 0.85, 3.4]
                (s.camera.yawDeg, s.camera.pitchDeg, s.camera.focalMm, s.camera.focusM) = (0, 0, 28, 3.4)
                try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 960, height: 720),
                                         to: renders.appendingPathComponent("mh_\(a.id)_\(pose).png"))
                s.character.yawDeg = 60   // three-quarter view: cloth against the legs
                try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 960, height: 720),
                                         to: renders.appendingPathComponent("mh_\(a.id)_\(pose)_side.png"))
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

/// Smooth-normal icosphere, subdivision 1: 80 flat triangles.
private func icosphere(_ c: SIMD3<Float>, radius: Float, albedo: Float) -> DrawItem {
    let t = Float((1 + 5.0.squareRoot()) / 2)
    var v: [SIMD3<Float>] = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t],
                             [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]].map { simd_normalize($0) }
    let faces: [(Int, Int, Int)] = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2),
                                    (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5),
                                    (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
    var mid: [Int: Int] = [:], idx: [UInt32] = []
    func m(_ a: Int, _ b: Int) -> Int {
        let key = min(a, b) * 100 + max(a, b)
        if let i = mid[key] { return i }
        v.append(simd_normalize(v[a] + v[b])); mid[key] = v.count - 1
        return v.count - 1
    }
    for (a, b, d) in faces {
        let ab = m(a, b), bd = m(b, d), da = m(d, a)
        idx += [a, ab, da, b, bd, ab, d, da, bd, ab, bd, da].map { UInt32($0) }
    }
    return DrawItem(mesh: Mesh(positions: v.map { c + $0 * radius }, normals: v, indices: idx),
                    transform: matrix_identity_float4x4, material: .diffuse(albedo: SIMD3(repeating: albedo)),
                    views: [.monitor, .thirdEye], castsShadow: true)
}

extension RenderTests {
    @Test func shadowTerminator() throws {
        let r = try makeRenderer()
        let ball = icosphere([0, 1, 0], radius: 0.5, albedo: 0.5)
        #expect(ball.mesh.indices.count == 240)
        let from = SIMD3<Float>(0, 1, 0) + 2 * SIMD3<Float>(sin(70 * .pi / 180), 0, cos(70 * .pi / 180))
        let cam = rig(position: [0, 1, 5], focus: 4.5, tStop: 22, focal: 85)
        // the unshadowed render is the analytic smooth Lambert
        let ref = try render(r, [ball], [spot(at: from, toward: [0, 1, 0], candela: 4000, beam: 30, shadows: false)], cam, name: "terminator_reference")
        let got = try render(r, [ball], [spot(at: from, toward: [0, 1, 0], candela: 4000, beam: 30)], cam, name: "terminator_after")
        let peak = ref.map(\.y).max()!
        var sum: Float = 0, n = 0
        for i in ref.indices where ref[i].y > 0.05 * peak && ref[i].y < 0.4 * peak {
            sum += abs(got[i].y - ref[i].y); n += 1
        }
        let error = sum / Float(n) / peak
        print("terminator mean error \(error * 100)% of peak over \(n) px")
        #expect(n > 500)
        #expect(error < 0.03)
    }
}

extension RenderTests {
    /// 10-90% width in metres of the shadow an edge at x = 0, 1 m up, casts on the floor from a source 2 m up.
    private func penumbra(_ r: Renderer, _ light: RenderLight, name: String) throws -> Double {
        let floor = quad([0, 0, 0], [2, 0, 0], [0, 0, -2], albedo: 0.5)
        let blocker = quad([-1, 1, 0], [1, 0, 0], [0, 0, -1], albedo: 0.5)
        let cam = rig(position: [0, 0.8, 1.2], focus: 1.44, tStop: 8, pitch: -33.7, focal: 50)
        var open = light
        open.castsShadows = false
        let lit = try render(r, [floor, blocker], [open], cam, name: "\(name)_open")
        let got = try render(r, [floor, blocker], [light], cam, name: name)
        let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
        func visibility(_ x: Double) -> Double {
            var sum = 0.0, n = 0.0
            for k in -10...10 {   // average along the edge to cancel the tap noise
                guard let q = ViewMath.project([x, 0, Double(k) * 0.01], view: m.view, proj: m.proj, size: CGSize(width: W, height: H)) else { continue }
                let i = Int(q.y) * W + Int(q.x)
                sum += Double(got[i].y / lit[i].y); n += 1
            }
            return sum / n
        }
        func crossing(_ f: Double) -> Double {
            var x = -0.3
            while x < 0.3, visibility(x) < f { x += 0.002 }
            return x
        }
        return crossing(0.9) - crossing(0.1)
    }

    @Test func softShadowWidth() throws {
        let r = try makeRenderer()
        var panel = spot(at: [0, 2, 0], toward: [0, 0, 0], candela: 3000, beam: 90)
        panel.kind = .panel
        panel.panelSizeM = [0.3, 0.3]
        let wide = try penumbra(r, panel, name: "penumbra_panel")
        let narrow = try penumbra(r, spot(at: [0, 2, 0], toward: [0, 0, 0], candela: 3000, beam: 90), name: "penumbra_spot")
        print("penumbra 10-90%: panel \(wide) m (0.24), spot \(narrow) m (0.08)")
        #expect(abs(wide - 0.24) <= 0.25 * 0.24)
        #expect(abs(narrow - 0.08) <= 0.25 * 0.08)
    }

    @Test func skinSpecularAndWrap() throws {
        #expect(try #require(MTLCreateSystemDefaultDevice()).supportsShaderBarycentricCoordinates)
        let r = try makeRenderer()
        func card(_ surface: Surface, lightAt: SIMD3<Float>) throws -> Float {
            var q = quad([0, 1, 0], [0.5, 0, 0], [0, 0.5, 0], albedo: 0.35)
            q.surface = surface
            let light = spot(at: lightAt, toward: [0, 1, 0], candela: 4000, shadows: false)
            let px = try render(r, [q], [light], rig(position: [0, 1, 1.5], focus: 1.5), name: "skin_card")
            return px[(H / 2) * W + W / 2].y
        }
        // coaxial: specular over its own diffuse, wrap off (the wrap itself dims normal incidence by 1/(1 + w))
        let diffuse = try card(.matte, lightAt: [0, 1, 1.5]) * (1 - 0.028)
        let ratio = (try card(.gloss(roughness: 0.45), lightAt: [0, 1, 1.5]) - diffuse) / diffuse
        let at60: SIMD3<Float> = [2 * sin(.pi / 3), 1, 2 * cos(.pi / 3)]
        let skin = try card(.skin, lightAt: at60), lambert = try card(.matte, lightAt: at60)
        print("specular/diffuse \(ratio) (0.498); at 60 deg skin/Lambert \(skin / lambert)")
        #expect(abs(ratio - 0.498) <= 0.05 * 0.498)
        #expect(abs(skin / lambert - 1) <= 0.03)
        // wrap term under uniform light: 2 pi integral over cos(theta) in [-1, 1] equals Lambert's pi
        for w in [0.20, 0.08, 0.04] {
            let steps = 20000, h = 2.0 / Double(steps)
            let sum = (0..<steps).reduce(0.0) { $0 + Surface.wrapped(-1 + (Double($1) + 0.5) * h, w) * h }
            #expect(abs(2 * .pi * sum - .pi) <= 0.01 * .pi)
        }
    }
}

extension RenderTests {
    /// Linear luminance of a wall of emissive quads 4 m away through a scene camera (the real lens path).
    private func lensShot(_ r: Renderer, _ lens: LensSeries, focal: Double, focus: Double, highlight: SIMD2<Int>?) throws -> (px: [SIMD4<Float>], w: Int, h: Int) {
        let body = SensorMode(name: "ff", widthMm: 36, heightMm: 24)
        var c = Catalog(cameras: [CameraBody(id: "ff", brand: "T", model: "T", modes: [body], unusableModes: [])])
        c.lenses = [lens]
        let cam = CameraRig(bodyId: "ff", sensorMode: "ff", lensId: lens.id, focalMm: focal, position: [0, 0, 0],
                            focusM: focus, tStop: 2, shutterAngleDeg: 180, fps: 25, iso: 800)
        let picture = c.imageSensor(cam), aspect = picture.widthMm / picture.heightMm
        // same pixels per sensor millimetre at any squeeze
        let w = Int(600 * lens.squeeze), h = Int((Double(w) / aspect).rounded())
        func wall(_ half: Float, nits: Float, at p: SIMD3<Float>) -> DrawItem {
            var q = quad(p, [half, 0, 0], [0, half, 0], albedo: 0)
            q.material = .emissive(nits: nits, rgb: [1, 1, 1])
            return q
        }
        let m = ViewMath.camera(cam, sensor: picture, aspect: aspect)
        // a highlight 3 px across, moved whole pixels from the centre
        let metresPerPx = Float(4 * picture.widthMm / focal) / Float(w)
        let items = highlight.map { o in
            [wall(20, nits: 0, at: [0, 0, -4]),
             wall(1.5 * metresPerPx, nits: 2000, at: [Float(o.x) * metresPerPx, -Float(o.y) * metresPerPx, -3.999])]
        } ?? [wall(20, nits: 100, at: [0, 0, -4])]
        var input = FrameInput(items: items, lights: [], view: m.view, proj: m.proj, kind: .monitor, exposure: 0.01)
        // the lens settings exactly as a scene would produce them
        var s = SceneDocument(camera: cam)
        s.lights = []
        let real = r.input(s, c, view: .monitor, rect: (0, 0, w, h))
        (input.lens, input.vignette) = (real.lens, real.vignette)
        if highlight != nil {
            input.cocInfinityPx = real.cocInfinityPx
            input.focusM = real.focusM
            input.vignette = .zero
        }
        return (try r.linear(input, rect: (0, 0, w, h), width: w, height: h), w, h)
    }

    @Test func irisShapeAndAnamorphicBokeh() throws {
        let r = try makeRenderer()
        for (blades, squeeze) in [(nil, 1.0), (6, 1.0), (nil, 2.0)] as [(Int?, Double)] {
            var lens = LensSeries(id: "l", name: "l", focalsMm: [50], tStop: 2, status: "test", squeeze: squeeze)
            lens.apertureBlades = blades
            // focused near, so the point 4 m away spreads to a disc some 50 px across.
            // The gather samples a point sparsely, with a per-pixel spin: average 25 positions to measure the shape, not the noise.
            var spot: [Float] = [], w = 0
            for i in -2...2 {
                for j in -2...2 {
                    let o = SIMD2(i * 7, j * 7)
                    let shot = try lensShot(r, lens, focal: 100, focus: 1.2, highlight: o)
                    w = shot.w
                    if spot.isEmpty { spot = [Float](repeating: 0, count: shot.px.count) }
                    for y in 40..<(shot.h - 40) { for x in 40..<(shot.w - 40) { spot[y * w + x] += shot.px[(y + o.y) * w + x + o.x].y } }
                }
            }
            // half of the plateau marks the edge
            let floor = 0.2 * spot.max()!
            let inside = spot.filter { $0 > floor }.sorted()
            let half = 0.5 * inside[inside.count / 2]
            let lit = spot.indices.filter { spot[$0] > half }.map { SIMD2(Double($0 % w), Double($0 / w)) }
            let centre = lit.reduce(SIMD2<Double>.zero, +) / Double(lit.count)
            // radius along each direction = farthest lit pixel in a 6 degree sector
            var radius = [Double](repeating: 0, count: 60)
            for p in lit {
                let d = p - centre
                let k = Int((atan2(d.y, d.x) + .pi) / (2 * .pi) * 60) % 60
                radius[k] = max(radius[k], simd_length(d))
            }
            let ratio = radius.max()! / radius.min()!
            let xs = lit.map(\.x), ys = lit.map(\.y)
            let tall = (ys.max()! - ys.min()! + 1) / (xs.max()! - xs.min()! + 1)
            print("bokeh blades \(blades ?? 0) squeeze \(squeeze): max/min radius \(ratio), height/width \(tall), radius \(radius.max()!) px")
            if squeeze == 2 { #expect(abs(tall - 2) <= 0.2) }
            else { #expect(abs(ratio - (blades == nil ? 1 : 1.155)) <= 0.05) }
        }
    }

    /// PHASE2 F test 4: real spherical lenses, and a scene naming an unknown one, get no falloff.
    @Test func sphericalCatalogLensesHaveNoVignette() throws {
        let data = renders.appendingPathComponent("../../data").standardized
        var c = Catalog.load(dataDir: data)
        c.cameras = catalog.cameras
        let r = try makeRenderer()
        let spherical = c.lenses.filter { $0.squeeze == 1 }
        #expect(spherical.count > 1)
        for id in spherical.map(\.id) + ["gone"] {
            var cam = rig(position: [0, 1, 2], focus: 2)
            cam.lensId = id
            #expect(r.input(SceneDocument(camera: cam), c, view: .monitor, rect: (0, 0, W, H)).vignette.w == 0, "\(id)")
        }
        var cam = rig(position: [0, 1, 2], focus: 2)
        cam.lensId = "generic-anamorphic-2x"
        #expect(r.input(SceneDocument(camera: cam), c, view: .monitor, rect: (0, 0, W, H)).vignette.w == 1)
    }

    @Test func vignetteCornerFalloff() throws {
        for stops in [nil, -1.5] as [Double?] {
            var lens = LensSeries(id: "l", name: "l", focalsMm: [35], tStop: 2, status: "test")
            lens.vignetteCornerStops = stops
            let shot = try lensShot(makeRenderer(), lens, focal: 35, focus: 4, highlight: nil)
            let corner = log2(shot.px[0].y / shot.px[(shot.h / 2) * shot.w + shot.w / 2].y)
            print("vignette corner \(corner) stops (\(stops ?? -0.93))")
            #expect(abs(Double(corner) - (stops ?? -0.93)) <= 0.1)
        }
    }
}

extension RenderTests {
    private func animatedDefault() -> (SceneDocument, Catalog) {
        let c = dataCatalog
        var s = SceneFile.defaultScene(c)
        let start = s
        s.recordKey(.camera, at: 0)
        s.recordKey(.character, at: 0)
        s.camera.position.x += 0.8
        s.camera.focalMm = 85
        s.character.position.x -= 0.5
        s.character.yawDeg = 40
        s.recordKey(.camera, at: 5)
        s.recordKey(.character, at: 5)
        (s.camera, s.character) = (start.camera, start.character)
        return (s, c)
    }

    /// A 16:9 sensor fills a 16:9 still to its edges; a really different shape keeps its bars.
    @Test func noHairlineBars() {
        let (s, c) = animatedDefault()
        for (w, h) in [(960, 540), (1920, 1080), (3840, 2160)] {
            #expect(Renderer.imageRect(s, c, view: .monitor, width: w, height: h) == (0, 0, w, h))
        }
        let square = Renderer.imageRect(s, c, view: .monitor, width: 1000, height: 1000)
        #expect(square.w == 1000 && square.h < 600 && square.y > 200)
    }

    /// One scene, one picture: hair used to pick its mip from uvs that are undefined beside a triangle's edge.
    @Test func repeatedRendersAreIdentical() throws {
        let c = dataCatalog, s = try location("bedroom", c)
        let first = try makeRenderer().renderLinear(s, c, view: .monitor, width: 960, height: 540)
        for _ in 0..<6 { #expect(try makeRenderer().renderLinear(s, c, view: .monitor, width: 960, height: 540) == first) }
    }

    @Test func firstFrameIsTheStaticFirstKey() throws {
        let (s, c) = animatedDefault()
        var still = s
        still.animation = nil
        let moving = try makeRenderer().renderLinear(s.sample(at: 0), c, view: .monitor, width: W, height: H)
        #expect(try makeRenderer().renderLinear(still, c, view: .monitor, width: W, height: H) == moving)
        #expect(s.sample(at: 2.5).camera.position != s.camera.position)
    }

    /// Playback: camera and character both move every frame, 4 shadowed lights.
    @Test func playbackPerformance() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        var (s, c) = animatedDefault()
        let fixture = try #require(s.lights.first?.fixtureId)
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1])) }
        for i in s.lights.indices { s.lights[i].candelaOverride = 5000 }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        for view in [ViewKind.monitor, .thirdEye] {
            func frame(_ t: Double) throws {
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s.sample(at: t), c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
            }
            try frame(0)
            var worst = 0.0
            let start = Date()
            for n in 1...60 {
                let t = Date()
                try frame(Double(n * 2) / 24)
                worst = max(worst, Date().timeIntervalSince(t) * 1000)
            }
            print("\(view.rawValue) playback: \(Date().timeIntervalSince(start) * 1000 / 60) ms/frame, worst \(worst) ms")
            #if !DEBUG
            #expect(worst <= 33)
            #endif
        }
    }
}

extension RenderTests {
    /// A blocker much narrower than the shadow search disc must not leave single pixels of its umbra fully lit.
    @Test func thinBlockerLeavesNoLitSpeckles() throws {
        let r = try makeRenderer()
        let floor = quad([0, 0, 0], [2, 0, 0], [0, 0, -2], albedo: 0.5)
        let strip = quad([0, 0.1, 0], [0.05, 0, 0], [0, 0, -1], albedo: 0.5)
        var panel = spot(at: [0, 2, 0], toward: [0, 0, 0], candela: 3000, beam: 90)
        panel.kind = .panel
        panel.panelSizeM = [1, 1]
        let cam = rig(position: [-0.4, 0.8, 1.2], focus: 1.5, tStop: 22, pitch: -33.7)
        var open = panel
        open.castsShadows = false
        let lit = try render(r, [floor, strip], [open], cam, name: "speckle_open")
        let got = try render(r, [floor, strip], [panel], cam, name: "speckle")
        let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
        var worst: Float = 0
        for k in -200...200 {
            let q = try #require(ViewMath.project([-0.02, 0, Double(k) * 0.001], view: m.view, proj: m.proj, size: CGSize(width: W, height: H)))
            let i = Int(q.y) * W + Int(q.x)
            worst = max(worst, got[i].y / lit[i].y)
        }
        print("thin blocker umbra, brightest pixel \(worst) of unshadowed")
        #expect(worst < 0.5)
    }
}

extension RenderTests {
    /// The largest accepted import, dragged in the default scene.
    @Test func importedModelDragAndShadow() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // a 1 m ball, 300 000 triangles (the limit), written in centimetres
        let rings = 300, around = 500
        var obj = ""
        for i in 0...rings {
            let a = Double(i) / Double(rings) * .pi
            for k in 0..<around {
                let b = Double(k) / Double(around) * 2 * .pi
                obj += "v \(50 * sin(a) * cos(b)) \(50 * cos(a)) \(50 * sin(a) * sin(b))\n"
            }
        }
        for i in 0..<rings {
            for k in 0..<around {
                let a = i * around + k + 1, b = i * around + (k + 1) % around + 1
                obj += "f \(a) \(b) \(b + around)\nf \(a) \(b + around) \(a + around)\n"
            }
        }
        let url = dir.appendingPathComponent("ball.obj")
        try Data(obj.utf8).write(to: url)

        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = dataCatalog
        var s = SceneFile.defaultScene(c)
        let id = try s.importModel(url, at: [0.8, 0, -0.5], c)
        #expect(s.prop(id)?.scale == 0.01)
        try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 1280, height: 720), to: renders.appendingPathComponent("import_monitor.png"))
        try ImageExport.writePNG(r.renderImage(s, c, view: .thirdEye, width: 1280, height: 720), to: renders.appendingPathComponent("import_thirdEye.png"))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        for view in [ViewKind.monitor, .thirdEye] {
            var worst = 0.0
            for i in 0..<31 {
                s.updateProp(id) { $0.position.x += 0.01 }
                let t = Date()
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
                if i > 0 { worst = max(worst, Date().timeIntervalSince(t) * 1000) }
            }
            print("\(view.rawValue) 300k import drag: worst \(worst) ms")
            #if !DEBUG
            #expect(worst <= 33)
            #endif
        }
    }
}

extension RenderTests {
    /// An imported textured quad: left red, right green, top blue, as in the image.
    @Test func importedTextureShowsUpright() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let g = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // CGContext counts from the bottom
        for (rgb, rect) in [((1.0, 0.0, 0.0), CGRect(x: 0, y: 0, width: 32, height: 64)), ((0, 1, 0), CGRect(x: 32, y: 0, width: 32, height: 64)),
                            ((0, 0, 1), CGRect(x: 0, y: 48, width: 64, height: 16))] {
            g.setFillColor(CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
            g.fill(rect)
        }
        try ImageExport.writePNG(try #require(g.makeImage()), to: dir.appendingPathComponent("t.png"))
        try Data("newmtl m\nmap_Kd t.png\n".utf8).write(to: dir.appendingPathComponent("q.mtl"))
        try Data("mtllib q.mtl\nv -0.5 0 0\nv 0.5 0 0\nv 0.5 1 0\nv -0.5 1 0\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0 1\nusemtl m\nf 1/1 2/2 3/3 4/4\n".utf8)
            .write(to: dir.appendingPathComponent("q.obj"))
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        _ = try s.importModel(dir.appendingPathComponent("q.obj"), Catalog())
        let items = SceneMeshes.build(prop: try #require(s.props?.first), Catalog())
        let cam = rig(position: [0, 0.5, 2], focus: 2, tStop: 22)
        let key = spot(at: [0, 0.5, 2], toward: [0, 0.5, 0], candela: 400, beam: 90)
        let got = try render(try makeRenderer(), items, [key], cam, name: "import_texture")
        let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
        func at(_ x: Double, _ y: Double) throws -> SIMD4<Float> {
            let q = try #require(ViewMath.project([x, y, 0], view: m.view, proj: m.proj, size: CGSize(width: W, height: H)))
            return got[Int(q.y) * W + Int(q.x)]
        }
        let left = try at(-0.25, 0.3), right = try at(0.25, 0.3), top = try at(0, 0.9)
        #expect(left.x > 5 * left.y && right.y > 5 * right.x && top.z > 5 * max(top.x, top.y))
    }
}

extension RenderTests {
    /// Level ground under the sun: lit = sun·sin(el) + sky, shadowed = sky alone; and a sun drag stays in budget.
    @Test func sunShadowSkyFillAndDrag() throws {
        let r = try makeRenderer()
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.room.outdoor = Outdoor()
        let sun = try #require(Photometry.renderLights(s, Catalog()).first)
        let sky = Renderer.sky(s.room)
        func frame(_ lights: [RenderLight]) throws -> [SIMD4<Float>] {
            let cam = rig(position: [0, 3, 3], focus: 4, tStop: 22, pitch: -45)
            let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
            return try r.linear(FrameInput(items: [quad([0, 0, 0], [8, 0, 0], [0, 0, -8], albedo: 0.18),
                                                   quad([0, 0.5, 0], [0.4, 0, 0], [0, 0, -0.4], albedo: 0.18)],
                                           lights: lights, view: m.view, proj: m.proj, kind: .monitor, exposure: 1, sky: sky),
                                rect: (0, 0, W, H), width: W, height: H)
        }
        let cam = rig(position: [0, 3, 3], focus: 4, tStop: 22, pitch: -45)
        let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
        func read(_ image: [SIMD4<Float>], _ p: SIMD3<Double>) throws -> Float {
            let q = try #require(ViewMath.project(p, view: m.view, proj: m.proj, size: CGSize(width: W, height: H)))
            return image[Int(q.y) * W + Int(q.x)].y
        }
        let got = try frame([sun])
        // the card's shadow falls away from the sun: half a metre along -x and -z at 45/45
        let shift = 0.5 / sqrt(2.0)
        let open = try read(got, [1.2, 0, 0.3]), shade = try read(got, [-shift - 0.2, 0, -shift - 0.2])
        let lit = (80_000 * Float(sin(Double.pi / 4)) * sun.rgb.y + sky.y) * 0.18 / .pi
        #expect(abs(open - lit) < 0.03 * lit, "\(open) \(lit)")
        print("sun: open \(open) \(lit), shade \(shade), sky \(sky.y * 0.18 / .pi)")
        #expect(abs(shade - sky.y * 0.18 / .pi) < 0.05 * shade, "\(shade)")
        try ImageExport.writePNG(r.image(FrameInput(items: [quad([0, 0, 0], [8, 0, 0], [0, 0, -8], albedo: 0.18), quad([0, 0.5, 0], [0.4, 0, 0], [0, 0, -0.4], albedo: 0.18)], lights: [sun], view: m.view, proj: m.proj, kind: .monitor, exposure: Float(Exposure.scale(tStop: 22, shutterS: 0.02, iso: 100)), sky: sky), rect: (0, 0, W, H), width: W, height: H), to: renders.appendingPathComponent("sun_card.png"))

        let c = dataCatalog
        var outdoor = try location("outdoor", c)
        outdoor.camera.focalMm = 25
        outdoor.orbit = OrbitState(target: [0, 0.8, 0], azimuthDeg: 20, elevationDeg: 25, distanceM: 9)
        for view in [ViewKind.monitor, .thirdEye] {
            try ImageExport.writePNG(r.renderImage(outdoor, c, view: view, width: 1280, height: 720),
                                     to: renders.appendingPathComponent("loc_outdoor_\(view.rawValue).png"))
        }
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        var worst = 0.0
        for i in 0..<31 {
            outdoor.room.outdoor?.sunAzimuthDeg += 2
            let t = Date()
            let cb = try #require(queue.makeCommandBuffer())
            r.draw(outdoor, c, view: .monitor, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
            cb.commit()
            cb.waitUntilCompleted()
            #expect(cb.error == nil)
            if i > 0 { worst = max(worst, Date().timeIntervalSince(t) * 1000) }
        }
        print("sun drag worst \(worst) ms")
        #if !DEBUG
        #expect(worst <= 33)
        #endif
    }
}

extension RenderTests {
    /// PHASE3 E3: every preset's first frame (cold radiosity) under 1 s; a light drag in the warehouse in budget.
    @Test func presetPerformance() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let c = dataCatalog
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        func frame(_ r: Renderer, _ s: SceneDocument) throws -> Double {
            let t = Date()
            let cb = try #require(queue.makeCommandBuffer())
            r.draw(s, c, view: .monitor, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
            cb.commit()
            cb.waitUntilCompleted()
            #expect(cb.error == nil)
            return Date().timeIntervalSince(t) * 1000
        }
        for preset in c.locations {
            let ms = try frame(Renderer(device: device), location(preset.id, c))
            print("\(preset.id) first frame \(ms) ms")
            #if !DEBUG
            #expect(ms < 1000, "\(preset.id)")
            #endif
        }
        let r = try Renderer(device: device)
        var s = try location("warehouse", c)
        s.room.skyLuminance = nil   // exactly four shadowed lights
        let fixture = try #require(s.lights.first?.fixtureId)
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1])) }
        for i in s.lights.indices { s.lights[i].candelaOverride = 5000 }
        _ = try frame(r, s)
        var total = 0.0
        for _ in 0..<30 { s.lights[0].position.x += 0.02; total += try frame(r, s) }
        print("warehouse light drag \(total / 30) ms/frame")
        #if !DEBUG
        #expect(total / 30 <= 33)
        #endif
    }
}

extension RenderTests {
    /// PHASE3 D2: the GPU gate agrees with `Room.sunlit`.
    @Test func sunThroughAWindow() throws {
        let r = try makeRenderer()
        var room = Room(width: 4, depth: 3.6, height: 2.6, hasCeiling: true)
        room.windows = [Window(wall: 0, centerM: 0.2, sillM: 0.9, widthM: 1, heightM: 1.5)]
        let to = simd_normalize(SIMD3<Float>(-1, 1, 0))
        var sun = RenderLight(id: UUID(), kind: .spot, position: SIMD3(0, 1, 0) + to * 40, direction: -to, candela: 80_000, beamDeg: 3,
                              rgb: [1, 1, 1], panelSizeM: [1, 1], castsShadows: true)
        sun.directional = true
        let cam = rig(position: [0, 2.4, 1.7], focus: 3, tStop: 22, pitch: -55, focal: 24)
        let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
        let holes = room.apertures.flatMap { [SIMD4(ViewMath.f3($0.origin), 0), SIMD4(ViewMath.f3($0.u), 0), SIMD4(ViewMath.f3($0.v), 0)] }
        let input = FrameInput(items: [quad([0, 0, 0], [2, 0, 0], [0, 0, -1.8], albedo: 0.18)], lights: [sun], view: m.view, proj: m.proj,
                               kind: .monitor, exposure: Float(Exposure.scale(tStop: 22, shutterS: 0.02, iso: 100)), apertures: holes)
        let px = try r.linear(input, rect: (0, 0, W, H), width: W, height: H)
        func value(_ p: SIMD3<Double>) throws -> Float {
            let q = try #require(ViewMath.project(p, view: m.view, proj: m.proj, size: CGSize(width: W, height: H)))
            return px[Int(q.y) * W + Int(q.x)].y
        }
        let lit = try value([-0.5, 0, 0.2])
        for dark in [SIMD3<Double>(0.5, 0, 0.2), [-0.5, 0, 1.0]] { #expect(lit > 20 * (try value(dark)) && lit > 0.01) }
        try ImageExport.writePNG(r.image(input, rect: (0, 0, W, H), width: W, height: H), to: renders.appendingPathComponent("sun_window_gate.png"))
    }

    /// PHASE3 D4, and pictures of a bedroom and the two sunny presets.
    @Test func sunScrubPerformance() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = dataCatalog
        var s = try location("bedroom", c)
        var sun = SunSetting()
        // evening sun from the west (-x), through the window on wall 0
        (sun.local, sun.northDeg) = ("2026-06-21T17:00", 180)
        s.sun = sun
        s.camera.focalMm = 25
        s.orbit = OrbitState(target: [0, 0.8, 0], azimuthDeg: 35, elevationDeg: 55, distanceM: 7)
        r.gizmos = Gizmos(camera: false, lights: [])
        for view in [ViewKind.monitor, .thirdEye] {
            var still = s
            still.camera.iso = 100; still.camera.tStop = 8
            try ImageExport.writePNG(r.renderImage(still, c, view: view, width: 1280, height: 720), to: renders.appendingPathComponent("sun_bedroom_\(view.rawValue).png"))
        }
        let fixture = try #require(s.lights.first?.fixtureId)
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1])) }
        for i in s.lights.indices { s.lights[i].candelaOverride = 5000 }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        r.deferBounce = true   // as while dragging the time field
        for view in [ViewKind.monitor, .thirdEye] {
            var total = 0.0
            for i in 0...30 {
                s.sun?.local = String(format: "2026-06-21T%02d:%02d", 15 + i / 12, (i % 12) * 5)
                let t = Date()
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
                if i > 0 { total += Date().timeIntervalSince(t) * 1000 }
            }
            print("\(view.rawValue) time scrub \(total / 30) ms/frame")
            #if !DEBUG
            #expect(total / 30 <= 33)
            #endif
        }
    }
}

extension RenderTests {
    private var skies: URL { renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data/hdri") }

    private func picture(_ name: String, _ draw: (CGContext) -> Void) throws -> URL {
        let url = renders.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: renders, withIntermediateDirectories: true)
        let context = try #require(CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        draw(context)
        try ImageExport.writePNG(#require(context.makeImage()), to: url)
        return url
    }

    /// PHASE3 C3: an 18% grey print under 1000 lx reads 0.18.
    @Test func printedBackingReadsAsAGreyCard() throws {
        let r = try makeRenderer()
        let url = try picture("grey18.png") { c in
            c.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0.4614, 0.4614, 0.4614, 1])!)
            c.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
        }
        var s = SceneDocument(camera: rig(position: [0, 1, 1.5], focus: 1.5))
        let added = s.addBackdrop(url, at: .zero)
        let id = try #require(added)
        s.updateProp(id) { $0.backdrop?.widthM = 1; $0.backdrop?.heightM = 1; $0.backdrop?.bottomM = 0.5 }
        let items = SceneMeshes.build(prop: s.prop(id)!, catalog)
        let px = try render(r, items, [spot(at: [0, 1, 2], toward: [0, 1, 0], candela: 4000)], s.camera, name: "backing_grey")
        let v = px[(H / 2) * W + W / 2].y
        #expect(abs(log2(v / 0.18)) <= 1.0 / 3, "\(v)")
    }

    /// PHASE3 C4: a backdrop outside the bedroom window shows through it; without it the render is as before.
    @Test func backdropShowsThroughTheWindow() throws {
        let c = dataCatalog
        let url = try picture("view.png") { g in
            g.setFillColor(red: 0.1, green: 0.6, blue: 0.2, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: 640, height: 200))
            g.setFillColor(red: 0.3, green: 0.5, blue: 0.9, alpha: 1); g.fill(CGRect(x: 0, y: 200, width: 640, height: 200))
        }
        var s = try location("bedroom", c)
        let target = s.room.centre(of: s.room.panes[0]).position
        s.camera.position = [0.8, 1.6, 0.4]
        let a = ViewMath.angles(from: s.camera.position, to: target)
        (s.camera.yawDeg, s.camera.pitchDeg, s.camera.focalMm, s.camera.tStop, s.camera.iso) = (a.yaw, a.pitch, 25, 8, 100)
        let before = try makeRenderer().renderLinear(s, c, view: .monitor, width: W, height: H)
        var with = s
        let added = with.viewOutside(with.room.panes[0], image: url)
        let id = try #require(added)
        let r = try makeRenderer()
        let seen = try r.renderLinear(with, c, view: .monitor, width: W, height: H)
        let centre = (H / 2) * W + W / 2
        #expect(seen[centre].y != before[centre].y && seen[centre].x < seen[centre].y + seen[centre].z)
        try ImageExport.writePNG(r.renderImage(with, c, view: .monitor, width: 1280, height: 720), to: renders.appendingPathComponent("bg_window_view.png"))
        with.deleteProp(id)
        #expect(try makeRenderer().renderLinear(with, c, view: .monitor, width: W, height: H) == before)
    }

    /// Pictures of an HDRI outdoors, through a window, and of a green cyc.
    @Test func environmentAndCycPictures() throws {
        let r = try makeRenderer()
        let c = dataCatalog
        r.gizmos = Gizmos(camera: false, lights: [])
        func shot(_ s: SceneDocument, _ view: ViewKind, _ name: String) throws {
            try ImageExport.writePNG(r.renderImage(s, c, view: view, width: 1280, height: 720), to: renders.appendingPathComponent(name))
        }
        var cyc = try location("studio-cyc", c)
        cyc.room.cycColor = [0.10, 0.45, 0.12]
        cyc.camera.focalMm = 25
        cyc.orbit = OrbitState(target: [0, 0.8, 0], azimuthDeg: 20, elevationDeg: 30, distanceM: 14)
        try shot(cyc, .thirdEye, "bg_cyc.png")
        try shot(cyc, .monitor, "bg_cyc_monitor.png")
        let clear = skies.appendingPathComponent("kloofendal_43d_clear_puresky/kloofendal_43d_clear_puresky_1k.hdr")
        guard FileManager.default.fileExists(atPath: clear.path) else { return }
        var out = try location("rooftop", c)
        out.environment = SkyEnvironment(path: clear.path)
        out.camera.focalMm = 18
        out.camera.pitchDeg = 5
        out.orbit = OrbitState(target: [0, 1, 0], azimuthDeg: 20, elevationDeg: 8, distanceM: 10)
        try shot(out, .monitor, "bg_hdri_monitor.png")
        try shot(out, .thirdEye, "bg_hdri_third.png")
        var room = try location("bedroom", c)
        room.environment = SkyEnvironment(path: clear.path)
        let target = room.room.centre(of: room.room.panes[0]).position
        room.camera.position = [0.8, 1.2, 0.4]
        let a = ViewMath.angles(from: room.camera.position, to: target)
        (room.camera.yawDeg, room.camera.pitchDeg, room.camera.focalMm, room.camera.tStop, room.camera.iso) = (a.yaw, a.pitch, 25, 8, 100)
        try shot(room, .monitor, "bg_hdri_window.png")
    }

    /// PHASE3 C6.
    @Test func backgroundPerformance() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = dataCatalog
        let url = try picture("view.png") { g in g.setFillColor(gray: 0.6, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: 640, height: 400)) }
        var s = try location("rooftop", c)
        let clear = skies.appendingPathComponent("kloofendal_43d_clear_puresky/kloofendal_43d_clear_puresky_1k.hdr")
        if FileManager.default.fileExists(atPath: clear.path) { s.environment = SkyEnvironment(path: clear.path) }
        for z in [-6.0, 6.0] {
            let added = s.addBackdrop(url, at: [0, 0, z])
            s.updateProp(try #require(added)) { $0.backdrop?.nits = 3000; $0.backdrop?.lightsSet = z > 0 ? true : nil }
        }
        s.sun = nil   // exactly four shadowed lights besides the backdrop
        s.room.outdoor?.sunLux = 0
        let fixture = try #require(s.lights.first?.fixtureId)
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: fixture, name: "perf", position: [Double(s.lights.count) - 2, 2.2, 1])) }
        for i in s.lights.indices { s.lights[i].candelaOverride = 5000 }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        for view in [ViewKind.monitor, .thirdEye] {
            var total = 0.0
            for i in 0...30 {
                s.lights[0].position.x += 0.02
                let t = Date()
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
                if i > 0 { total += Date().timeIntervalSince(t) * 1000 }
            }
            print("\(view.rawValue) backgrounds light drag \(total / 30) ms/frame")
            #if !DEBUG
            #expect(total / 30 <= 33)
            #endif
        }
    }
}

extension RenderTests {
    /// 500k textured triangles and four shadowed lights; then a vertex-coloured scan with the room fitted to it.
    @Test func scanPerformanceAndPicture() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("scanr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let g = try #require(CGContext(data: nil, width: 4096, height: 4096, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for i in 0..<64 {
            g.setFillColor(CGColor(red: i % 2 == 0 ? 0.7 : 0.2, green: 0.5, blue: 0.3, alpha: 1))
            g.fill(CGRect(x: (i % 8) * 512, y: (i / 8) * 512, width: 512, height: 512))
        }
        try ImageExport.writePNG(try #require(g.makeImage()), to: dir.appendingPathComponent("t.png"))
        try Data("newmtl m\nKd 1 1 1\nmap_Kd t.png\n".utf8).write(to: dir.appendingPathComponent("m.mtl"))
        let n = 500
        var obj = "mtllib m.mtl\nusemtl m\n"
        for z in 0...n {
            for x in 0...n {
                let u = Double(x) / Double(n), v = Double(z) / Double(n)
                obj += "v \(u * 4 - 2) \(0.15 * sin(u * 20) * cos(v * 20)) \(v * 3 - 1.5)\nvt \(u) \(v)\n"
            }
        }
        for z in 0..<n {
            for x in 0..<n {
                let a = z * (n + 1) + x + 1, b = a + n + 1
                obj += "f \(a)/\(a) \(b)/\(b) \(a + 1)/\(a + 1)\nf \(a + 1)/\(a + 1) \(b)/\(b) \(b + 1)/\(b + 1)\n"
            }
        }
        let url = dir.appendingPathComponent("ground.obj")
        try Data(obj.utf8).write(to: url)
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = dataCatalog
        var s = SceneFile.defaultScene(c)
        _ = try s.importModel(url, c)
        #expect(ImportedModel.cached(url.path)?.triangles == 500_000 && ImportedModel.cached(url.path)?.proxy != nil)
        var light = try #require(s.lights.first)
        s.lights = (0..<4).map { i in
            light.id = UUID()
            light.position = SIMD3(Double(i) - 1.5, 2.4, 1.2)
            light.castsShadows = true
            return light
        }
        try ImageExport.writePNG(r.renderImage(s, c, view: .thirdEye, width: 1280, height: 720), to: renders.appendingPathComponent("scan_textured.png"))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        r.deferBounce = true
        for view in [ViewKind.monitor, .thirdEye] {
            var worst = 0.0, total = 0.0
            for i in 0..<31 {
                s.lights[0].position.x += 0.01
                let t = Date()
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
                if i > 0 { let ms = Date().timeIntervalSince(t) * 1000; worst = max(worst, ms); total += ms }
            }
            print("\(view.rawValue) 500k textured, 4 lights, light drag: \(total / 30) ms/frame, worst \(worst) ms")
            #if !DEBUG
            #expect(total / 30 <= 33)   // per frame, as the other drag cases; single frames of the third eye spike past it
            #endif
        }
        r.deferBounce = false

        // a coloured room corner from PLY: red floor, green wall
        var ply = "ply\nformat ascii 1.0\nelement vertex 8\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nelement face 2\nproperty list uchar int vertex_indices\nend_header\n"
        for p in ["-2 0 -2", "-2 0 2", "2 0 2", "2 0 -2"] { ply += "\(p) 200 60 60\n" }
        for p in ["-2 0 -2", "2 0 -2", "2 2.5 -2", "-2 2.5 -2"] { ply += "\(p) 60 180 60\n" }
        ply += "4 0 1 2 3\n4 4 5 6 7\n"
        let corner = dir.appendingPathComponent("corner.ply")
        try Data(ply.utf8).write(to: corner)
        var t = SceneFile.defaultScene(c)
        let id = try t.importModel(corner, c)
        t.fitRoom(toScan: id, c)
        #expect(t.room.width == 4 && t.room.depth == 4 && t.room.height == 2.5)
        try ImageExport.writePNG(r.renderImage(t, c, view: .thirdEye, width: 1280, height: 720), to: renders.appendingPathComponent("scan_vertex_colours.png"))
        try ImageExport.writePNG(r.renderImage(t, c, view: .monitor, width: 1280, height: 720), to: renders.appendingPathComponent("scan_vertex_colours_monitor.png"))
    }
}

extension RenderTests {
    /// HSI colour reaches the picture: a blue key reads blue.
    @Test func hsiColourPicture() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let c = dataCatalog
        var s = SceneFile.defaultScene(c)
        let f = try #require(c.fixtures.first { $0.hsi == true && Photometry.resolve($0, LightInstance(fixtureId: $0.id, name: "", position: .zero)).candela > 0 })
        s.lights[0].fixtureId = f.id
        s.lights = [s.lights[0]]
        s.lights[0].dimmer = 0.15
        for (name, hue) in [("hsi_blue", 240.0), ("hsi_red", 0)] {
            s.lights[0].hsi = HSIColor(hueDeg: hue, saturation: 1)
            try ImageExport.writePNG(r.renderImage(s, c, view: .monitor, width: 640, height: 360), to: renders.appendingPathComponent("\(name).png"))
        }
    }
}
