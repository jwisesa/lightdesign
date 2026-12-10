import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let rtSupported = MTLCreateSystemDefaultDevice()?.supportsRaytracing ?? false

/// Path tracer facts that need no ray tracing: struct layouts against the MSL, shared exposure maths, accumulation statistics.
/// The one test that does trace is skipped on GPUs without Metal ray tracing.
extension RenderTests {
    @Test func pathTracerStructLayoutsMatchTheShaders() {
        #expect(MemoryLayout<MTLResourceID>.size == 8)
        // Instance: 5 pointers + texture handle = 48, then float4x4 x2, float4 x4, uint4
        #expect(MemoryLayout<Instance>.offset(of: \.model) == 48 && MemoryLayout<Instance>.offset(of: \.normal) == 112)
        #expect(MemoryLayout<Instance>.offset(of: \.color) == 176 && MemoryLayout<Instance>.offset(of: \.info) == 192)
        #expect(MemoryLayout<Instance>.offset(of: \.shade) == 208 && MemoryLayout<Instance>.offset(of: \.grip) == 224)
        #expect(MemoryLayout<Instance>.offset(of: \.flags) == 240)
        #expect(MemoryLayout<Instance>.size == 256 && MemoryLayout<Instance>.stride == 256)
        #expect(MemoryLayout<Trace>.offset(of: \.lens) == 64 && MemoryLayout<Trace>.offset(of: \.iris) == 80)
        #expect(MemoryLayout<Trace>.offset(of: \.sky) == 96 && MemoryLayout<Trace>.offset(of: \.env) == 112)
        #expect(MemoryLayout<Trace>.offset(of: \.size) == 128 && MemoryLayout<Trace>.offset(of: \.counts) == 144)
        #expect(MemoryLayout<Trace>.size == 160 && MemoryLayout<Trace>.stride == 160)
        #expect(MemoryLayout<PathProbe>.stride == 32)
        // Light (Shaders.common): float4x4 + 7 float4 = 176 with iesR at 144
        #expect(MemoryLayout<LightUniforms>.stride == 176 && MemoryLayout<LightUniforms>.offset(of: \.iesR) == 144)
        // the MSL declares the same fields in the same order
        let msl = PathShaders.source
        #expect(msl.contains("float4x4 model; float4x4 normal; float4 color; float4 info; float4 shade; float4 grip; uint4 flags;"))
        #expect(msl.contains("struct Trace { float4x4 camera; float4 lens; float4 iris; float4 sky; float4 env; uint4 size; uint4 counts; };"))
        #expect(msl.contains("struct Probe { float4 origin; float4 direction; };"))
        #expect(msl.contains("struct Light { float4x4 shadowVP; float4 pos; float4 dir; float4 intensity; float4 params; float4 shadow; float4 iesR; float4 iesU; };"))
    }

    /// The sun disc in `direct` is tan(0.265 deg), the half angle the raster's sun penumbra uses.
    @Test func pathTracerSunConeMatchesTheRasterSun() {
        let literal = "0.0046251"
        #expect(PathShaders.source.contains("float r = \(literal) * sqrt(rng.next())"))
        #expect(abs(Double(literal)! - tan(0.265 * .pi / 180)) < 1e-7)
    }

    @Test func fireflyClampIsTwentyTimesMiddleGreyAfterExposure() {
        for (t, shutter, iso) in [(8.0, 0.02, 800.0), (22, 0.02, 100), (1.4, 1.0 / 48, 3200)] {
            let k = Float(Exposure.scale(tStop: t, shutterS: shutter, iso: iso))
            #expect(abs(PathTracer.fireflyClamp(exposure: k) * k - 3.6) < 3.6e-5)
        }
        #expect(PathTracer.fireflyClamp(exposure: 0).isFinite)
    }

    /// What `pathTracedGreyCard` expects of the GPU, from the shared photometry and exposure formulas alone:
    /// 4000 cd at 2 m is 1000 lx, an 18% card gives 0.18 * 1000 / pi cd/m2, and T8, 1/50 s, ISO 800 maps that to 0.18.
    @Test func greyCardExpectationFromSharedFormulas() throws {
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.lights = [LightInstance(fixtureId: "none", name: "L", position: [0, 3, 0], tiltDeg: -90, candelaOverride: 4000)]
        func exposed(_ y: Double) throws -> Double {
            let e = try #require(Photometry.illuminance(at: [0, y, 0], normal: [0, 1, 0], s, Catalog()).first).1
            return 0.18 * e / .pi * Exposure.scale(tStop: 8, shutterS: 0.02, iso: 800)
        }
        let two = try #require(Photometry.illuminance(at: [0, 1, 0], normal: [0, 1, 0], s, Catalog()).first).1
        #expect(abs(two - 1000) < 1e-6)
        #expect(abs(try exposed(1) - 0.18) < 1e-6)
        #expect(abs(log2(try exposed(-1) / (try exposed(1))) + 2) < 1e-9)   // 2 m to 4 m
    }

    /// A net is two faces with opposite normals on opposite sides of the plane, never coplanar.
    @Test func netFacesAreNotCoplanar() throws {
        let g = GripSurface(id: UUID(), centre: [0, 1, 2.5], normal: [0, 0, 1], du: [1, 0, 0], dv: [0, 1, 0], effect: .net(0.5))
        let faces = PathTracer.netFaces(g)
        #expect(faces.count == 2)
        let front = faces[0].mesh, back = faces[1].mesh
        #expect(front.normals.allSatisfy { $0 == [0, 0, 1] } && back.normals.allSatisfy { $0 == [0, 0, -1] })
        #expect(abs(front.positions[0].z - 2.501) < 1e-6 && abs(back.positions[0].z - 2.499) < 1e-6)
        #expect(Set(front.positions.map(\.x)) == [-0.5, 0.5] && Set(front.positions.map(\.y)) == [0.5, 1.5])
        #expect(faces.allSatisfy { if case .net(let t)? = $0.grip { t == 0.5 } else { false } })
    }

    /// 16 samples per pixel, half at luminance 1 and half at 3 (grey): mean 2, population variance 1,
    /// standard error sqrt(1/15), relative 0.1291. Black pixels are held to the floor of 10% of middle grey.
    @Test func noiseEstimateIsTheRelativeStandardError() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let w = 16, h = 9
        let accum = try #require(device.makeBuffer(length: w * h * 16, options: .storageModeShared))
        let stats = try #require(device.makeBuffer(length: w * h * 8, options: .storageModeShared))
        let a = accum.contents().bindMemory(to: SIMD4<Float>.self, capacity: w * h)
        let s = stats.contents().bindMemory(to: SIMD2<Float>.self, capacity: w * h)
        for i in 0..<(w * h) { (a[i], s[i]) = (SIMD4(32, 32, 32, 0), SIMD2(8 * 1 + 8 * 9, 16)) }
        let noise = PathTracer.noise(accum, stats, width: w, height: h, exposure: 1)
        #expect(abs(noise - (1.0 / 15).squareRoot() / 2) < 1e-4)
        // constant radiance has no error
        for i in 0..<(w * h) { (a[i], s[i]) = (SIMD4(16, 16, 16, 0), SIMD2(16, 16)) }
        #expect(PathTracer.noise(accum, stats, width: w, height: h, exposure: 1) < 1e-6)
        // pixels with fewer than 2 samples are ignored
        for i in 0..<(w * h) { (a[i], s[i]) = (.zero, SIMD2(0, 1)) }
        #expect(PathTracer.noise(accum, stats, width: w, height: h, exposure: 1) == 0)
    }

    /// A net dims by its transmission from either side (a coplanar back face tied with the front one).
    @Test(.enabled(if: rtSupported)) func pathTracedNetFromBothSides() throws {
        let t = try PathTracer(device: try #require(MTLCreateSystemDefaultDevice()))
        let sensor = SensorMode(name: "test", widthMm: 36, heightMm: 20.25)
        let exposure = Float(Exposure.scale(tStop: 8, shutterS: 0.02, iso: 800))
        func card(facing side: Float) -> DrawItem {
            let u = SIMD3<Float>(0.5, 0, 0), v = SIMD3<Float>(0, 0.5, 0), c = SIMD3<Float>(0, 1, 0), n = SIMD3<Float>(0, 0, side)
            return DrawItem(mesh: Mesh(positions: [c - u - v, c + u - v, c + u + v, c - u + v], normals: [n, n, n, n], indices: [0, 1, 2, 0, 2, 3]),
                            transform: matrix_identity_float4x4, material: .diffuse(albedo: SIMD3(repeating: 0.18)), views: [.monitor], castsShadow: true)
        }
        func level(side: Float, netted: Bool) throws -> Double {
            let lightZ = 3 * side, netZ = 2.5 * side
            let light = RenderLight(id: UUID(), kind: .spot, position: [0, 1, lightZ], direction: [0, 0, -side], candela: 9000, beamDeg: 60,
                                    rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: true)
            let cam = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: 50, position: [0, 1, Double(1.5 * side)], pitchDeg: 0, focusM: 1.5)
            var look = cam
            look.yawDeg = side > 0 ? 0 : 180
            let m = ViewMath.camera(look, sensor: sensor, aspect: 16.0 / 9)
            var f = FrameInput(items: [card(facing: side)], lights: [light], view: m.view, proj: m.proj, kind: .monitor, exposure: exposure)
            if netted { f.grips = [GripSurface(id: UUID(), centre: [0, 1, netZ], normal: [0, 0, 1], du: [1, 0, 0], dv: [0, 1, 0], effect: .net(0.5))] }
            try t.start(f, rect: (0, 0, 160, 90), width: 160, height: 90)
            try t.run(cap: 64, noiseTarget: 0)
            let px = try t.linear()
            var sum = 0.0
            for y in 40..<50 { for x in 72..<88 { sum += Double(px[y * 160 + x].y) } }
            return sum / 160
        }
        for side: Float in [1, -1] {
            let ratio = try level(side: side, netted: true) / level(side: side, netted: false)
            #expect(abs(ratio - 0.5) <= 0.025, "side \(side): \(ratio)")
        }
    }
}
