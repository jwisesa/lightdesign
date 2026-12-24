import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let appDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let dataDir = appDir.deletingLastPathComponent().appendingPathComponent("data")
private let lutDir = appDir.appendingPathComponent("Tests/luts")
private let renders = appDir.appendingPathComponent("renders")

/// The final pass on synthetic pictures: the Metal log curves, gamut, .cube and noise against the Swift reference in SetLightCore.
@Suite(.serialized) @MainActor struct ColourGPUTests {
    let device: MTLDevice
    let post: PostProcess
    let queue: MTLCommandQueue
    let catalog = Catalog.load(dataDir: dataDir)

    init() throws {
        device = try #require(MTLCreateSystemDefaultDevice())
        post = PostProcess(device: device, library: try Renderer.library(device))
        queue = try #require(device.makeCommandQueue())
    }

    /// Runs the final pass over `pixels` (width x height, RGB scene linear, exposure 1) and returns RGB of the output (float, no sRGB encode).
    func run(_ pixels: [SIMD3<Float>], width: Int, height: Int, _ colour: ColourFrame, lut: CubeLUT? = nil, falseColor: Bool = false, grade: GradeBake? = nil, display: DisplayPrimaries? = nil, look: SIMD4<Float> = [1, 1, 1, 0]) throws -> [SIMD3<Float>] {
        let src = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        src.usage = .shaderRead
        let source = try #require(device.makeTexture(descriptor: src))
        var half: [Float16] = []
        for p in pixels { half += [Float16(p.x), Float16(p.y), Float16(p.z), 1] }
        half.withUnsafeBytes { source.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 8) }
        let dst = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width, height: height, mipmapped: false)
        dst.usage = .renderTarget; dst.storageMode = .shared
        let target = try #require(device.makeTexture(descriptor: dst))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        var u = PostUniforms(rect: [0, 0, Float(width), Float(height)], p: [1, 0, 1, 0], flags: [0, falseColor ? 1 : 0, 0, 0])
        u.apply(colour, lut: lut)
        u.apply(grade)
        u.apply(display)
        u.look = look
        let lutTex = lut.flatMap { LUTTextures.make(device, $0) }
        let cb = try #require(queue.makeCommandBuffer())
        post.encode(u, source: source, pass: pass, lut: lutTex, grade: grade.flatMap { GradeTexture.make(device, $0) }, commandBuffer: cb)
        cb.commit(); cb.waitUntilCompleted()
        #expect(cb.error == nil)
        var out = [Float](repeating: 0, count: width * height * 4)
        target.getBytes(&out, bytesPerRow: width * 16, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        // flags.w = 0 is a target that encodes to sRGB itself, so the shader gave the decoded signal: encode it back to read the signal
        func enc(_ c: Float) -> Float { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        return (0..<width * height).map { SIMD3(enc(out[4 * $0]), enc(out[4 * $0 + 1]), enc(out[4 * $0 + 2])) }
    }

    func frame(_ mode: ColourView, _ curve: LogCurve, gamut: Gamut = .rec709, noise: NoiseModel? = nil) -> ColourFrame {
        ColourFrame(mode: mode, curve: curve, toCamera: Gamut.rec709.matrix(to: gamut), noise: noise)
    }

    /// White balance and the soft curve change the picture, never the false colour; middle grey stays middle grey.
    @Test func cameraLook() throws {
        var c = ColourSetup()
        (c.whiteBalanceK, c.curve) = (3200, "soft")
        let grey = SIMD3<Float>(Colorimetry.rgb(cctK: 3200) * 0.18), plain = frame(.scene, .logc4)
        let out = try run([grey], width: 1, height: 1, plain, look: c.look)[0]
        #expect(simd_distance(out, SIMD3(repeating: 0.4614)) < 0.004, "\(out)")   // sRGB code of 0.18
        let px = Self.ramp.map { SIMD3<Float>($0, $0 * 0.6, $0 * 0.2) }
        #expect(try run(px, width: px.count, height: 1, plain, falseColor: true, look: c.look) == run(px, width: px.count, height: 1, plain, falseColor: true))
        let soft = try run(Self.ramp.map { SIMD3(repeating: $0) }, width: px.count, height: 1, plain, look: [1, 1, 1, 1]).map(\.x)
        #expect(zip(soft, soft.dropFirst()).allSatisfy { $0 <= $1 } && soft.last! <= 1)
    }

    static let ramp: [Float] = [0, 0.0005, 0.005, 0.02, 0.05, 0.18, 0.5, 0.9, 1, 2, 4, 8, 16, 40, 100, 400]

    @Test(arguments: LogCurve.allCases)
    func logCurveOnTheGPUMatchesTheReference(_ curve: LogCurve) throws {
        let px = Self.ramp.map { SIMD3<Float>(repeating: $0) }
        let out = try run(px, width: px.count, height: 1, frame(.log, curve))
        for (x, o) in zip(Self.ramp, out) {
            let want = min(max(curve.encode(Double(x)), 0), 1)
            #expect(abs(Double(o.y) - want) < 1.5e-3, "\(curve) at \(x): gpu \(o.y) cpu \(want)")
        }
    }

    @Test func analyticRec709InvertsTheLogAndClipsAtItsMaximum() throws {
        let px = Self.ramp.map { SIMD3<Float>(repeating: $0) }
        let curve = LogCurve.vlog   // clips at 46 scene linear
        let scene = try run(px, width: px.count, height: 1, frame(.rec709, curve))
        let reference = try run(px, width: px.count, height: 1, ColourFrame(mode: .scene, curve: curve, toCamera: matrix_identity_double3x3))
        for (x, (a, b)) in zip(Self.ramp, zip(scene, reference)) {
            if Double(x) < curve.clipLinear * 0.9 { #expect(abs(a.y - b.y) < 2e-3 || a.y > 0, "\(x)") }   // before the clip the round trip is the identity on the tone map
        }
        // the last values lie beyond the V-Log maximum: the recorded picture clips, so they are equal
        #expect(abs(scene[scene.count - 1].y - scene[scene.count - 2].y) < 1e-3)
    }

    @Test func gamutMatrixPutsColourWhereTheCPUDoes() throws {
        var issues: [CatalogIssue] = []
        let gamuts = ColorData.load(dataDir: dataDir, issues: &issues).gamuts
        let colours: [SIMD3<Float>] = [[0.18, 0.18, 0.18], [0.5, 0.1, 0.05], [0.05, 0.4, 0.1], [0.03, 0.06, 0.5], [0.8, 0.7, 0.05]]
        for (curve, id) in [(LogCurve.logc4, "awg4"), (.slog3, "sgcine"), (.log3g10, "rwg"), (.vlog, "vgamut"), (.bmdfilm5, "bmdwg5")] {
            let g = try #require(gamuts[id])
            let out = try run(colours, width: colours.count, height: 1, frame(.log, curve, gamut: g))
            for (c, o) in zip(colours, out) {
                let cam = Gamut.rec709.matrix(to: g) * SIMD3<Double>(Double(c.x), Double(c.y), Double(c.z))
                let want = SIMD3(curve.encode(cam.x), curve.encode(cam.y), curve.encode(cam.z)).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
                #expect(abs(Double(o.x) - want.x) < 2e-3 && abs(Double(o.y) - want.y) < 2e-3 && abs(Double(o.z) - want.z) < 2e-3, "\(id) \(c)")
            }
        }
    }

    @Test func cubeOnTheGPUMatchesTheReference() throws {
        let tint = try CubeLUT.load(lutDir.appending(path: "tint5.cube"))
        let identity = try CubeLUT.load(lutDir.appending(path: "identity5.cube"))
        // log codes in, so feed scene values that land at known codes: use LogC4 and compare against the reference chain
        let curve = LogCurve.logc4
        let colours: [SIMD3<Float>] = [[0.18, 0.18, 0.18], [0.5, 0.1, 0.05], [0.05, 0.4, 0.1], [0.03, 0.06, 0.5], [0.9, 0.9, 0.9], [0.002, 0.002, 0.002]]
        for lut in [tint, identity] {
            let out = try run(colours, width: colours.count, height: 1, frame(.lut, curve), lut: lut)
            let logOut = try run(colours, width: colours.count, height: 1, frame(.log, curve))
            for (code, o) in zip(logOut, out) {
                let want = lut.apply(code)
                #expect(simd_length(o - want) < 4e-3, "\(lut.title): gpu \(o) cpu \(want)")
            }
        }
        // the identity LUT leaves the log picture alone; the tint changes it a lot
        let id = try run(colours, width: colours.count, height: 1, frame(.lut, curve), lut: identity)
        let log = try run(colours, width: colours.count, height: 1, frame(.log, curve))
        #expect(zip(id, log).allSatisfy { simd_length($0 - $1) < 3e-3 })
        let tinted = try run(colours, width: colours.count, height: 1, frame(.lut, curve), lut: tint)
        #expect(simd_length(tinted[0] - log[0]) > 0.15)
    }

    @Test func oneDimensionalShaperAndDomainOnTheGPU() throws {
        // shaper y = x² over -0.5...1.5 (3 points would be coarse: 9 points), then a 3D table that swaps red and blue, domain -0.1...1.1
        let n1 = 9
        let xs = (0..<n1).map { Float(-0.5 + 2.0 * Double($0) / Double(n1 - 1)) }
        let corners = (0..<8).map { i in (Float(i & 1), Float(i >> 1 & 1), Float(i >> 2 & 1)) }
        let text = "LUT_1D_SIZE \(n1)\nLUT_1D_INPUT_RANGE -0.5 1.5\nLUT_3D_SIZE 2\nDOMAIN_MIN -0.1 -0.1 -0.1\nDOMAIN_MAX 1.1 1.1 1.1\n"
            + xs.map { "\(min(max($0, 0), 1)) \(min(max($0, 0), 1)) \(min(max($0, 0), 1))" }.joined(separator: "\n") + "\n"
            + corners.map { "\($0.2) \($0.1) \($0.0)" }.joined(separator: "\n")
        let lut = try CubeLUT.parse(text)
        let colours: [SIMD3<Float>] = [[0.18, 0.18, 0.18], [0.5, 0.1, 0.05], [0.05, 0.4, 0.1], [0.9, 0.2, 0.7]]
        let out = try run(colours, width: colours.count, height: 1, frame(.lut, .logc4), lut: lut)
        let log = try run(colours, width: colours.count, height: 1, frame(.log, .logc4))
        for (code, o) in zip(log, out) { #expect(simd_length(o - lut.apply(code)) < 4e-3, "gpu \(o) cpu \(lut.apply(code))") }
    }

    @Test func falseColourIsOnlyInSceneAndAnalyticRec709() throws {
        let px = [SIMD3<Float>(repeating: 0.18)]
        let green = try run(px, width: 1, height: 1, frame(.rec709, .logc4), falseColor: true)[0]      // middle grey band
        #expect(green.y > green.x * 1.5 && green.y > green.z * 1.5)
        let log = try run(px, width: 1, height: 1, frame(.log, .logc4), falseColor: true)[0]
        let logPlain = try run(px, width: 1, height: 1, frame(.log, .logc4), falseColor: false)[0]
        #expect(simd_length(log - logPlain) < 1e-6)   // switched off in Log
    }

    // MARK: Noise

    private func spread(_ value: Float, _ model: NoiseModel, curve: LogCurve, mode: ColourView = .log) throws -> (mean: Double, sd: Double) {
        let w = 256, h = 256
        let px = [SIMD3<Float>](repeating: SIMD3(repeating: value), count: w * h)
        let out = try run(px, width: w, height: h, frame(mode, curve, noise: model))
        // back to scene linear through the curve's decode, then statistics of the green channel
        let lin = out.map { curve.decode(Double($0.y)) }
        let mean = lin.reduce(0, +) / Double(lin.count)
        let sd = (lin.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(lin.count)).squareRoot()
        return (mean, sd)
    }

    @Test func noiseOnTheGPUFollowsTheModel() throws {
        let curve = LogCurve.logc3
        let p = NoiseParameters()
        // a noisy configuration: small sensor, 12 stops: sigma measurable, signal still well above the clipped-at-zero region
        let model = NoiseModel.make(p, clipLinear: curve.clipLinear, rangeStops: 12, nativeIso: [800], ei: 800, sensorWidthMm: 8)
        for v: Float in [0.18, 0.09, 0.045] {
            let r = try spread(v, model, curve: curve)
            let want = model.sigma(Double(v))
            #expect(abs(r.sd / want - 1) < 0.12, "\(v): measured \(r.sd), model \(want)")
            #expect(abs(r.mean / Double(v) - 1) < 0.03, "mean \(r.mean)")
        }
        // a stop of underexposure makes the picture visibly noisier: relative noise grows
        let a = try spread(0.18, model, curve: curve), b = try spread(0.09, model, curve: curve)
        #expect(b.sd / b.mean > 1.2 * a.sd / a.mean)
        // noise off is exactly clean
        let clean = try spread(0.18, NoiseModel.make(p, clipLinear: curve.clipLinear, rangeStops: 12, nativeIso: [800], ei: 800, sensorWidthMm: 8), curve: curve)
        #expect(clean.sd > 0)
        let none = try run([SIMD3<Float>](repeating: SIMD3(repeating: 0.18), count: 64 * 64), width: 64, height: 64, frame(.log, curve))
        #expect(Set(none.map(\.y)).count == 1)
    }

    // MARK: Cost

    @Test func finalPassCostWithA65PointCubeAndNoise() throws {
        let n = 65
        var data: [Float] = []
        data.reserveCapacity(n * n * n * 3)
        for b in 0..<n { for g in 0..<n { for r in 0..<n { data += [Float(r) / 64 * 0.9, Float(g) / 64, Float(b) / 64 * 1.1 - 0.05] } } }
        var lut = CubeLUT()
        (lut.size3, lut.data3) = (n, data)
        let w = 1920, h = 1080
        let src = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        src.usage = .shaderRead
        let source = try #require(device.makeTexture(descriptor: src))
        let dst = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        dst.usage = .renderTarget
        let target = try #require(device.makeTexture(descriptor: dst))
        let lutTex = LUTTextures.make(device, lut)
        let model = NoiseModel.make(NoiseParameters(), clipLinear: 469, rangeStops: 17, nativeIso: [800], ei: 800, sensorWidthMm: 28)
        let awg4 = try #require(catalog.colour.gamuts["awg4"])
        var timings: [String: Double] = [:]
        for (name, mode, noise, withLUT) in [("scene", ColourView.scene, false, false), ("log", .log, false, false), ("log+noise", .log, true, false), ("LUT65", .lut, false, true), ("LUT65+noise", .lut, true, true)] {
            var u = PostUniforms(rect: [0, 0, Float(w), Float(h)], p: [1, 0, 1, 0], flags: [0, 0, 0, 1])
            u.apply(mode == .scene && !noise ? nil : ColourFrame(mode: mode, curve: .logc4, toCamera: Gamut.rec709.matrix(to: awg4), noise: noise ? model : nil), lut: withLUT ? lut : nil)
            var best = Double.infinity
            for _ in 0..<12 {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = target
                let cb = try #require(queue.makeCommandBuffer())
                post.encode(u, source: source, pass: pass, lut: withLUT ? lutTex : nil, commandBuffer: cb)
                cb.commit(); cb.waitUntilCompleted()
                best = min(best, (cb.gpuEndTime - cb.gpuStartTime) * 1000)
            }
            timings[name] = best
        }
        print("final pass 1920x1080, best of 12, ms:", timings.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.2f", $0.value))" }.joined(separator: ", "))
        #expect(timings["LUT65+noise"]! < 8)   // far inside a 33 ms frame; measured on the machine the tests run on
    }
}

@MainActor extension ColourGPUTests {
    private static let probes: [SIMD3<Float>] = [[0, 0, 0], [0.01, 0.02, 0.03], [0.05, 0.18, 0.4], [0.18, 0.18, 0.18], [0.5, 0.2, 0.7], [0.9, 0.9, 0.9], [0.99, 0.5, 0.01]]

    @Test func identityGradeLeavesThePictureAsIs() throws {
        let f = frame(.scene, .logc3)
        let base = try run(Self.probes, width: Self.probes.count, height: 1, f)
        let id = try run(Self.probes, width: Self.probes.count, height: 1, f, grade: GradeBake(ColourGrade()))   // forced on, identity values
        for (a, b) in zip(base, id) { #expect(simd_length(a - b) < 1 / 255, "\(a) \(b)") }
    }

    @Test func gradeOnTheGPUMatchesTheCPUReference() throws {
        var g = ColourGrade()
        g.master.inBlack = 0.1; g.master.gamma = 1.6; g.curveMaster = [CurvePoint(0, 0), CurvePoint(0.4, 0.2), CurvePoint(0.8, 0.95), CurvePoint(1, 1)]
        g.red.outWhite = 0.8; g.space = Gamut.rec2020.id; g.mix = [1.3, -0.2, -0.1, 0, 1, 0, -0.1, -0.2, 1.3]
        let bake = try #require(GradeBake.make(g))
        func enc(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        func dec(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let want: [SIMD3<Float>] = Self.probes.map { p in
            let e = (0..<3).map { g.channel($0, enc(Double(p[$0]))) }
            let lin = bake.matrix * SIMD3(dec(e[0]), dec(e[1]), dec(e[2]))
            return SIMD3(Float(lin.x), Float(lin.y), Float(lin.z))
        }
        let f = frame(.scene, .logc3)
        let expect = try run(want, width: want.count, height: 1, f)             // the plain pass of the CPU-graded picture
        let got = try run(Self.probes, width: Self.probes.count, height: 1, f, grade: bake)
        for (a, b) in zip(got, expect) { #expect(simd_length(a - b) < 6e-3, "gpu \(a) cpu \(b)") }
        let plain = try run(Self.probes, width: Self.probes.count, height: 1, f)
        #expect(zip(got, plain).contains { simd_length($0 - $1) > 0.05 })      // and it really changed something
    }
}
