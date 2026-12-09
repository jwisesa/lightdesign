import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let renders = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("renders")
private let dataDir = renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")
private let sensor = SensorMode(name: "test", widthMm: 36, heightMm: 20.25)
private let W = 160, H = 90
private let full = (x: 0, y: 0, w: 160, h: 90)
private let greyExposure = Float(Exposure.scale(tStop: 8, shutterS: 0.02, iso: 800))

private func location(_ id: String, _ c: Catalog) throws -> SceneDocument {
    var s = SceneFile.defaultScene(c)
    s.apply(try #require(c.locations.first { $0.id == id }))
    return s
}

private func quad(_ c: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, albedo: Float) -> DrawItem {
    let n = simd_normalize(simd_cross(u, v))
    return DrawItem(mesh: Mesh(positions: [c - u - v, c + u - v, c + u + v, c - u + v], normals: [n, n, n, n], indices: [0, 1, 2, 0, 2, 3]),
                    transform: matrix_identity_float4x4, material: .diffuse(albedo: SIMD3(repeating: albedo)), views: [.monitor], castsShadow: true)
}

private func spot(at p: SIMD3<Float>, toward t: SIMD3<Float>, candela: Float, beam: Float = 60) -> RenderLight {
    RenderLight(id: UUID(), kind: .spot, position: p, direction: simd_normalize(t - p), candela: candela, beamDeg: beam,
                rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: true)
}

private func input(_ items: [DrawItem], _ lights: [RenderLight], eye: SIMD3<Double> = [0, 1, 1.5], pitch: Double = 0, focal: Double = 50,
                   exposure: Float = greyExposure, grips: [GripSurface] = []) -> FrameInput {
    let cam = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: focal, position: eye, pitchDeg: pitch, focusM: 1.5)
    let m = ViewMath.camera(cam, sensor: sensor, aspect: 16.0 / 9)
    var f = FrameInput(items: items, lights: lights, view: m.view, proj: m.proj, kind: .monitor, exposure: exposure)
    f.grips = grips
    return f
}

/// Mean exposed luminance of a block in the middle.
private func centre(_ px: [SIMD4<Float>]) -> Double {
    var sum = 0.0
    for y in (H / 2 - 5)..<(H / 2 + 5) { for x in (W / 2 - 8)..<(W / 2 + 8) { sum += Double(px[y * W + x].y) } }
    return sum / 160
}

@MainActor private func traced(_ t: PathTracer, _ f: FrameInput, spp: Int = 256, name: String? = nil) throws -> [SIMD4<Float>] {
    try t.start(f, rect: full, width: W, height: H)
    try t.run(cap: spp, noiseTarget: 0)
    if let name { try ImageExport.writePNG(t.image(), to: renders.appendingPathComponent("pt_\(name).png")) }
    return try t.linear()
}

extension RenderTests {
    private func tracer() throws -> PathTracer { try PathTracer(device: try #require(MTLCreateSystemDefaultDevice())) }

    @Test func pathTracedGreyCard() throws {
        let t = try tracer()
        let card = quad([0, 1, 0], [0.5, 0, 0], [0, 0.5, 0], albedo: 0.18)
        let near = centre(try traced(t, input([card], [spot(at: [0, 1, 2], toward: [0, 1, 0], candela: 4000)]), name: "greycard"))
        let far = centre(try traced(t, input([card], [spot(at: [0, 1, 4], toward: [0, 1, 0], candela: 4000)])))
        print("PT grey card \(near) (\(log2(near / 0.18)) stops from 0.18), doubled distance \(log2(far / near)) stops")
        #expect(abs(log2(near / 0.18)) <= 1.0 / 3)
        #expect(abs(log2(far / near) + 2) <= 0.15)
    }

    /// A closed 4 x 4 x 3 m room of 0.5 reflectance around one isotropic 1000 cd light.
    @Test func pathTracedFurnace() throws {
        var room = Room(width: 4, depth: 4, height: 3, hasCeiling: true)
        (room.wallAlbedo, room.floorAlbedo, room.ceilingAlbedo) = (0.5, 0.5, 0.5)
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.room = room
        let shell = Array(SceneMeshes.build(static: s, Catalog()).prefix(6))
        let light = spot(at: [0, 1.5, 0], toward: [0, 0, 0], candela: 1000, beam: 100_000)
        // probes spread evenly over the area of all six faces, looking straight at them
        var probes: [PathProbe] = []
        let faces: [(o: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>, n: SIMD3<Float>)] = [
            ([-2, 0, -2], [4, 0, 0], [0, 0, 4], [0, 1, 0]), ([-2, 3, -2], [4, 0, 0], [0, 0, 4], [0, -1, 0]),
            ([-2, 0, -2], [0, 0, 4], [0, 3, 0], [1, 0, 0]), ([2, 0, -2], [0, 0, 4], [0, 3, 0], [-1, 0, 0]),
            ([-2, 0, -2], [4, 0, 0], [0, 3, 0], [0, 0, 1]), ([-2, 0, 2], [4, 0, 0], [0, 3, 0], [0, 0, -1]),
        ]
        for f in faces {
            let nu = Int(simd_length(f.u) * 10), nv = Int(simd_length(f.v) * 10)
            for j in 0..<nv {
                for i in 0..<nu {
                    let p = f.o + f.u * ((Float(i) + 0.5) / Float(nu)) + f.v * ((Float(j) + 0.5) / Float(nv))
                    probes.append(PathProbe(origin: SIMD4(p + f.n * 0.1, 0), direction: SIMD4(-f.n, 0)))
                }
            }
        }
        let width = 100, height = (probes.count + width - 1) / width
        let used = probes.count
        while probes.count < width * height { probes.append(probes[probes.count - used]) }
        let t = try tracer()
        try t.start(input(shell, [light], exposure: 0.001), rect: (0, 0, width, height), width: width, height: height, probes: probes)
        try t.run(cap: 256, noiseTarget: 0)
        let L = t.probeLuminance().prefix(used)
        let traced = L.reduce(0, +) / Double(used) * .pi / 0.5
        let area = 2.0 * (4 * 4 + 4 * 3 + 4 * 3)
        let theory = 4 * .pi * 1000 / (area * (1 - 0.5))

        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        var f = input(shell, [light])
        f.room = room
        _ = try r.linear(f, rect: full, width: W, height: H)
        var flux = 0.0, total = 0.0
        for (i, p) in r.bounce.patches.enumerated() {
            flux += Double(p.area * r.bounce.M[i].y / p.rho)   // M = rho (direct + indirect)
            total += Double(p.area)
        }
        let raster = flux / total
        print("PT furnace: path traced \(traced) lx, theory \(theory) lx (\(traced / theory - 1)), raster radiosity \(raster) lx (\(raster / traced - 1) of traced)")
        #expect(abs(traced - theory) <= 0.05 * theory)
        #expect(abs(raster - traced) <= 0.25 * traced)
    }

    @Test func pathTracedAgainstRaster() throws {
        let c = Catalog.load(dataDir: dataDir)
        let s = SceneFile.defaultScene(c)
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        let t = try tracer()
        let w = 640, h = 360
        let raster = try r.renderLinear(s, c, view: .monitor, width: w, height: h)
        try t.start(s, c, width: w, height: h)
        try t.run(cap: 256, noiseTarget: 0)
        let pt = try t.linear()
        let rect = Renderer.imageRect(s, c, view: .monitor, width: w, height: h)
        let mode = c.imageSensor(s.camera)
        let m = ViewMath.camera(s.camera, sensor: mode, aspect: Double(rect.w) / Double(rect.h))
        let q = try #require(ViewMath.project(s.character.facePoint(c), view: m.view, proj: m.proj, size: CGSize(width: rect.w, height: rect.h)))
        func face(_ px: [SIMD4<Float>]) -> Double {
            var sum = 0.0
            for dy in -8..<8 { for dx in -6..<6 { sum += Double(px[(Int(q.y) + rect.y + dy) * w + Int(q.x) + rect.x + dx].y) } }
            return sum / 192
        }
        let a = face(pt), b = face(raster)
        print("PT face region: path traced \(a), raster \(b), \(log2(a / b)) stops")
        #expect(abs(log2(a / b)) <= 1)
    }

    @Test func pathTracedSunNetAndBoard() throws {
        let t = try tracer()
        // sun through a window: the holes are geometry here
        var room = Room(width: 4, depth: 3.6, height: 2.6, hasCeiling: true)
        room.windows = [Window(wall: 0, centerM: 0.2, sillM: 0.9, widthM: 1, heightM: 1.5)]
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.room = room
        let to = simd_normalize(SIMD3<Float>(-1, 1, 0))
        var sun = RenderLight(id: UUID(), kind: .spot, position: SIMD3(0, 1, 0) + to * 40, direction: -to, candela: 80_000, beamDeg: 3,
                              rgb: [1, 1, 1], panelSizeM: [1, 1], castsShadows: true)
        sun.directional = true
        var f = input(Array(SceneMeshes.build(static: s, Catalog()).prefix(6)), [sun], eye: [0, 2.4, 1.7], pitch: -55, focal: 24,
                      exposure: Float(Exposure.scale(tStop: 22, shutterS: 0.02, iso: 100)))
        f.apertures = room.apertures.flatMap { [SIMD4(ViewMath.f3($0.origin), 0), SIMD4(ViewMath.f3($0.u), 0), SIMD4(ViewMath.f3($0.v), 0)] }
        let px = try traced(t, f, name: "sun_window")
        let cam = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: 24, position: [0, 2.4, 1.7], pitchDeg: -55, focusM: 1.5)
        let m = ViewMath.camera(cam, sensor: sensor, aspect: 16.0 / 9)
        func value(_ p: SIMD3<Double>) throws -> Float {
            let q = try #require(ViewMath.project(p, view: m.view, proj: m.proj, size: CGSize(width: W, height: H)))
            return px[Int(q.y) * W + Int(q.x)].y
        }
        let lit = try value([-0.5, 0, 0.2]), dark = try value([0.5, 0, 0.2])
        print("PT sun floor lit \(lit), unlit \(dark), ratio \(lit / dark)")
        #expect(lit > 20 * dark && lit > 0.01)

        // a 0.5 net between the light and the card, out of the camera's view
        let card = quad([0, 1, 0], [0.5, 0, 0], [0, 0.5, 0], albedo: 0.18)
        let light = spot(at: [0, 1, 3], toward: [0, 1, 0], candela: 9000)
        let net = GripSurface(id: UUID(), centre: [0, 1, 2.5], normal: [0, 0, 1], du: [1, 0, 0], dv: [0, 1, 0], effect: .net(0.5))
        let open = centre(try traced(t, input([card], [light]), spp: 64))
        let netted = centre(try traced(t, input([card], [light], grips: [net]), spp: 64))
        print("PT net 0.5: \(netted / open)")
        #expect(abs(netted / open - 0.5) <= 0.025)

        // a 0.8 board lit from the side, a card 3 m out on its axis, the light itself hidden from the card
        let board = GripSurface(id: UUID(), centre: [0, 1, 0], normal: [0, 0, 1], du: [1, 0, 0], dv: [0, 1, 0], effect: .board(0.8))
        var face = quad([0, 1, 0.001], [0.5, 0, 0], [0, 0.5, 0], albedo: 0.8)
        face.grip = .board(0.8)
        // the card faces the board (-z); the camera looks at it from the board's side, off axis
        let target = quad([0, 1, 3], [-0.2, 0, 0], [0, 0.2, 0], albedo: 0.18)
        let flag = quad([0.9, 1, 2.4], [0, 0, 0.8], [0, 1, 0], albedo: 0)
        let key = spot(at: [2, 1, 2], toward: [0, 1, 0], candela: 20_000, beam: 40)
        let cam2 = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: 85, position: [-0.8, 1, 1.6], focusM: 1.6)
        var look = cam2
        (look.yawDeg, look.pitchDeg) = ViewMath.angles(from: cam2.position, to: [0, 1, 3])
        let m2 = ViewMath.camera(look, sensor: sensor, aspect: 16.0 / 9)
        func boardInput(_ items: [DrawItem]) -> FrameInput {
            var f = FrameInput(items: items, lights: [key], view: m2.view, proj: m2.proj, kind: .monitor, exposure: greyExposure)
            f.grips = [board]
            return f
        }
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        let withFlag = centre(try r.linear(boardInput([face, target, flag]), rect: full, width: W, height: H))
        let ptBoard = centre(try traced(t, boardInput([face, target, flag]), spp: 1024, name: "board"))
        print("PT board: path traced \(ptBoard), raster estimate \(withFlag), \(log2(ptBoard / withFlag)) stops")
        #expect(abs(ptBoard - withFlag) <= 0.2 * withFlag)
    }

    @Test func pathTracerUnsupported() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        PathTracer.disabled = true
        defer { PathTracer.disabled = false }
        #expect(!PathTracer.isSupported(device))
        #expect(throws: PathTracer.Failure.self) { try PathTracer(device: device) }
    }

    @Test func pathTracerPerformance() throws {
        let c = Catalog.load(dataDir: dataDir)
        let s = try location("dining-living", c)
        let t = try tracer()
        let began = Date()
        try t.start(s, c, width: 1920, height: 1080)
        let setup = Date().timeIntervalSince(began)
        let start = Date()
        let result = try t.run(cap: 16, noiseTarget: 0)
        let ms = Date().timeIntervalSince(start) * 1000 / Double(result.samples)
        print("PT dining-living 1920x1080: setup \(setup) s, \(ms) ms/sample, \(ms * 256 / 1000) s to 256 spp (extrapolated), noise \(result.noise) at \(result.samples), longest command buffer \(t.worstGPUms) ms")
        #if !DEBUG
        #expect(ms * 256 / 1000 <= 300)
        #expect(t.worstGPUms <= 50)
        #endif
    }
}
