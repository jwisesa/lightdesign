import Foundation
import simd
import Testing
@testable import SetLightCore

private let dataDir = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardizedFileURL
private let lutDir = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../luts").standardizedFileURL

private func code(_ c: LogCurve, _ x: Double) -> Double { c.encode(x) * 1023 }

// MARK: Curves against published code values (docs/research/curve-math-*.md and color-sources.md of the colour-science project)

@Test func arriLogC() {
    #expect(abs(LogCurve.logc3.encode(0.18) - 0.391007) < 1e-5)   // 400/1023, ARRI "Log C curve, usage in VFX"
    #expect(abs(LogCurve.logc3.encode(0) - 0.092809) < 1e-6)
    #expect(abs(LogCurve.logc4.encode(0.18) - 0.2784) < 5e-4)     // ARRI LogC4 specification appendix B
    #expect(abs(LogCurve.logc4.encode(0) - 0.092864) < 1e-6)
    #expect(abs(LogCurve.logc4.decode(1) - 469.8) < 0.1)          // hardware maximum, scene value
    #expect(abs(LogCurve.logc4.decode(0) - (-0.0181)) < 1e-4)
}

@Test func redLog3G10() {
    let c = LogCurve.log3g10
    #expect(abs(c.encode(0.18) - 0.333333) < 1e-5)   // RED white paper rev C table
    #expect(abs(c.encode(0) - 0.091551) < 1e-5)
    #expect(abs(c.encode(1) - 0.493449) < 1e-5)
    #expect(abs(c.encode(-0.01)) < 1e-9)
    #expect(abs(c.decode(1) - 184.322) < 0.05)
}

@Test func sonyPanasonicCanon() {
    // Sony S-Log3 technical summary: 0% / 18% / 90% = 95 / 420 / 598 (10-bit, full range)
    #expect(abs(code(.slog3, 0) - 95) < 0.5 && abs(code(.slog3, 0.18) - 420) < 0.5 && abs(code(.slog3, 0.9) - 598) < 0.5)
    // Panasonic V-Log reference manual: 128 / 433 / 602
    #expect(abs(code(.vlog, 0) - 128) < 0.5 && abs(code(.vlog, 0.18) - 433) < 0.5 && abs(code(.vlog, 0.9) - 602) < 0.5)
    // Canon white paper (original Canon Log): 128 / 351 / 614 (the paper's x is reflection / 0.9)
    #expect(abs(code(.clog, 0) - 128) < 0.5 && abs(code(.clog, 0.18) - 351) < 0.5 && abs(code(.clog, 0.9) - 614) < 0.5)
}

@Test func appleFujiNikonDJIBlackmagicKinefinity() {
    // Apple Log white paper: 0.150477 / 0.488272 / 0.681686, 1200% = 1.0
    #expect(abs(LogCurve.applelog.encode(0) - 0.150477) < 1e-5 && abs(LogCurve.applelog.encode(0.18) - 0.488272) < 1e-5)
    #expect(abs(LogCurve.applelog.encode(0.9) - 0.681686) < 1e-5 && abs(LogCurve.applelog.encode(12) - 1) < 1e-5)
    // Fujifilm data sheets: F-Log 95 / 470 / 705, F-Log2 and F-Log2 C 95 / 400 / 570
    #expect(abs(code(.flog, 0) - 95) < 0.5 && abs(code(.flog, 0.18) - 470) < 0.5 && abs(code(.flog, 0.9) - 705) < 0.5)
    for c in [LogCurve.flog2, .flog2c] { #expect(abs(code(c, 0) - 95) < 0.5 && abs(code(c, 0.18) - 400) < 0.5 && abs(code(c, 0.9) - 570) < 0.5) }
    // DJI D-Log white paper: 95 / 408 / 586
    #expect(abs(code(.dlog, 0) - 95) < 0.5 && abs(code(.dlog, 0.18) - 408) < 0.5 && abs(code(.dlog, 0.9) - 586) < 0.5)
    // Blackmagic Gen 5 technical reference: 18% = 0.3835616438 (code 400 in legal range)
    #expect(abs(LogCurve.bmdfilm5.encode(0.18) - 0.3835616438) < 1e-8 && abs(LogCurve.bmdfilm5.encode(0.18) * 876 + 64 - 400) < 0.01)
    // Nikon N-Log specification gives the formula only; values derived from it (127.23 / 372.03 / 603.2)
    #expect(abs(code(.nlog, 0) - 127.23) < 0.1 && abs(code(.nlog, 0.18) - 372.03) < 0.1 && abs(code(.nlog, 0.9) - 603.2) < 0.1)
    // Kinefinity KineLOG3: IRE 39.2 at 18% (0.391928), the 1.0-white convention is itself UNVERIFIED
    #expect(abs(LogCurve.kinelog3.encode(0.18) - 0.391928) < 1e-5)
}

@Test(arguments: LogCurve.allCases)
func roundTrip(_ c: LogCurve) {
    for x in [0.0, 0.0005, 0.005, 0.02, 0.18, 0.5, 0.9, 1, 4, 8] {
        let y = c.encode(x)
        #expect(y.isFinite)
        #expect(abs(c.decode(y) - x) <= 2e-5 * max(x, 1) + 1e-7, "\(c) at \(x): \(c.decode(y))")
    }
    // monotonic over the range the renderer can produce
    var last = -Double.infinity
    for i in 0...200 { let y = c.encode(Double(i) * 0.05); #expect(y >= last); last = y }
    #expect(c.clipLinear > 1)   // code 1.0 sits above 100% white
}

@Test func curveStatusLabelsFollowTheSource() throws {
    struct F: Decodable { struct C: Decodable { var status: String; var formula: Bool }; var curves: [String: C] }
    let f = try JSONDecoder().decode(F.self, from: Data(contentsOf: dataDir.appending(path: "color/curves.json")))
    for id in ["logc3", "logc4", "log3g10", "vlog", "slog3", "clog", "applelog", "flog", "flog2", "flog2c", "nlog", "dlog", "kinelog3", "bmdfilm5"] {
        #expect(f.curves[id]?.status == "VERIFIED" && f.curves[id]?.formula == true, "\(id)")
    }
    #expect(f.curves["clog3"]?.status == "UNVERIFIED" && f.curves["clog3"]?.formula == true)
    #expect(f.curves["clog2"]?.status == "UNVERIFIED" && f.curves["clog2"]?.formula == false)   // no formula in the source: not invented
    #expect(f.curves["slog2"]?.formula == false && f.curves["dlogm"]?.status == "PLANNING-ONLY" && f.curves["zlog2"]?.status == "PLANNING-ONLY")
    // every LogCurve case has a curves.json entry with a formula
    for c in LogCurve.allCases { #expect(f.curves[c.rawValue]?.formula == true, "\(c)") }
}

// MARK: Gamut matrices

private func gamuts() -> [String: Gamut] { var i: [CatalogIssue] = []; return ColorData.load(dataDir: dataDir, issues: &i).gamuts }
private func rows(_ m: simd_double3x3) -> [[Double]] { (0..<3).map { r in (0..<3).map { m[$0][r] } } }

@Test func gamutMatricesPreserveWhite() {
    var seen = 0
    for g in gamuts().values {
        let m = g.matrix(to: .rec709)
        let w = m * SIMD3(1, 1, 1)
        #expect(simd_length(w - SIMD3(1, 1, 1)) < 1e-9, "\(g.id) white")
        let back = Gamut.rec709.matrix(to: g) * m
        #expect(abs(back.columns.0.x - 1) < 1e-9 && abs(back.columns.1.y - 1) < 1e-9 && abs(back.columns.2.z - 1) < 1e-9)
        seen += 1
    }
    #expect(seen >= 8)
}

@Test func matricesMatchPublishedOnes() {
    let g = gamuts()
    // BT.2087 Rec.709 -> Rec.2020 (4 decimals)
    let m = rows(Gamut.rec709.matrix(to: g["rec2020"]!))
    let pub: [[Double]] = [[0.6274, 0.3293, 0.0433], [0.0691, 0.9195, 0.0114], [0.0164, 0.0880, 0.8956]]
    for r in 0..<3 { for c in 0..<3 { #expect(abs(m[r][c] - pub[r][c]) < 1e-4) } }
    // DJI D-Gamut white paper: D-Gamut -> Rec.709 (4 decimals)
    let d = rows(g["dgamut"]!.matrix(to: .rec709))
    let dp: [[Double]] = [[1.6746, -0.5797, -0.0949], [-0.0981, 1.3340, -0.2359], [-0.0410, -0.2430, 1.2840]]
    for r in 0..<3 { for c in 0..<3 { #expect(abs(d[r][c] - dp[r][c]) < 5e-4, "dgamut \(r)\(c): \(d[r][c])") } }
    // ARRI publishes AWG3 -> AP0 and AWG4 -> AP0 with CAT02; ours derives with Bradford, so they agree only to ~4e-3
    let a3 = rows(g["awg3"]!.matrix(to: g["ap0"]!)), p3: [[Double]] = [[0.680205, 0.236137, 0.083658], [0.085415, 1.017471, -0.102886], [0.002057, -0.062563, 1.060506]]
    let a4 = rows(g["awg4"]!.matrix(to: g["ap0"]!)), p4: [[Double]] = [[0.7509573628, 0.1444227867, 0.1046198505], [0.0008218371, 1.0073975849, -0.008219422], [-0.0004999521, -0.0008541772, 1.0013541294]]
    for r in 0..<3 { for c in 0..<3 { #expect(abs(a3[r][c] - p3[r][c]) < 5e-3 && abs(a4[r][c] - p4[r][c]) < 5e-3, "awg \(r)\(c)") } }
}

@Test func greyStaysGreyThroughEveryCameraSpace() {
    for g in gamuts().values {
        let v = Gamut.rec709.matrix(to: g) * SIMD3(0.18, 0.18, 0.18)
        #expect(abs(v.x - 0.18) < 1e-9 && abs(v.y - 0.18) < 1e-9 && abs(v.z - 0.18) < 1e-9, "\(g.id)")
    }
}

// MARK: Camera profiles

@Test func profilesFollowTheCatalog() {
    var issues: [CatalogIssue] = []
    let d = ColorData.load(dataDir: dataDir, issues: &issues)
    #expect(issues.isEmpty)
    let cat = Catalog.load(dataDir: dataDir)
    #expect(cat.colour.cameras.count == d.cameras.count && d.cameras.count >= 45)
    #expect(d.defaultProfile("arri-alexa35")?.id == "logc4/awg4" && d.defaultProfile("arri-alexa35")?.status == .verified)
    #expect(d.defaultProfile("sony-fx3")?.id == "slog3/sgcine")
    #expect(d.defaultProfile("canon-c400")?.id == "clog3/cinegamut")   // Canon Log 2 has no formula, so the first usable is Canon Log 3
    #expect(d.defaultProfile("canon-c400")?.status == .unverified)
    #expect(d.profiles("canon-c400").first?.usable == false)
    #expect(d.defaultProfile("nikon-z9")?.id == "nlog/rec2020")
    // cameras without usable log data (film cameras: Cineon has no formula here)
    for id in ["arricam-lt", "bolex-h16", "imax-msm-9802"] { #expect(d.defaultProfile(id) == nil && d.profiles(id).isEmpty) }
    // every camera of the catalog is either listed or has no profile at all
    let without = cat.cameras.filter { d.cameras[$0.id] == nil }.map(\.id)
    #expect(without.count == cat.cameras.count - d.cameras.count && without.contains("arricam-st"))
}

@Test func effectiveViewNeedsWhatItNeeds() {
    var issues: [CatalogIssue] = []
    let d = ColorData.load(dataDir: dataDir, issues: &issues)
    func view(_ v: ColourView, _ body: String, rec: String? = nil, lut: Bool = false) -> ColourView {
        d.effectiveView(ColourSetup(recording: rec, view: v.rawValue), body: body, lutLoaded: lut)
    }
    #expect(view(.log, "arri-alexa35") == .log && view(.rec709, "arri-alexa35") == .rec709)
    #expect(view(.lut, "arri-alexa35") == .scene && view(.lut, "arri-alexa35", lut: true) == .lut)
    #expect(view(.log, "canon-c400") == .log && view(.rec709, "canon-c400") == .scene)   // UNVERIFIED: no analytic Rec.709
    #expect(view(.log, "canon-c400", rec: "clog2/cinegamut") == .scene)                  // no formula
    #expect(view(.log, "arricam-lt") == .scene && view(.log, "nope") == .scene)
    #expect(d.effectiveView(nil, body: "arri-alexa35", lutLoaded: true) == .scene)
}

// MARK: Scene files

@Test func sceneColourIsOptionalAndLoose() throws {
    let cat = Catalog.load(dataDir: dataDir)
    var s = SceneFile.defaultScene(cat)
    let plain = SceneFile.encode(s)
    #expect(!String(decoding: plain, as: UTF8.self).contains("colour"))   // nothing written when unset
    #expect(try SceneFile.decode(plain).colour == nil)
    s.colour = ColourSetup(recording: "slog3/sgamut3", view: "log", lutPath: "/tmp/x.cube", noise: true)
    #expect(try SceneFile.decode(SceneFile.encode(s)).colour == s.colour)
    // a future view name is kept and falls back to Scene
    var future = s; future.colour?.view = "hdr-pq"
    let back = try SceneFile.decode(SceneFile.encode(future))
    #expect(back.colour?.mode == .scene)
}

// MARK: Noise

@Test func noiseGrowsWithUnderexposureAndIso() {
    let p = NoiseParameters()
    let clip = LogCurve.logc4.clipLinear
    func model(_ ei: Double, native: [Double]? = [800]) -> NoiseModel {
        .make(p, clipLinear: clip, rangeStops: 17, nativeIso: native, ei: ei, sensorWidthMm: 28)
    }
    let m = model(800)
    // 18% grey and one stop under: SNR falls by about a stop or less (shot noise sqrt), never rises
    #expect(m.snr(0.09) < m.snr(0.18) && m.snr(0.045) < m.snr(0.09))
    #expect(m.sigma(0.09) / 0.09 > m.sigma(0.18) / 0.18)
    // near the floor read noise dominates: one stop less light doubles the relative noise
    let low = 0.18 / 2048
    #expect(m.sigma(low / 2) / (low / 2) > 1.8 * m.sigma(low) / low)
    // the floor sits at clip / 2^DR: SNR about 1 there (a little under: shot noise adds)
    #expect((0.7...1.0).contains(m.snr(clip / exp2(17))))
    // ISO above the native branch costs noise; dual native resets it
    let dual: [Double] = [800, 3200]
    #expect(model(1600).sigma(0.18) / 0.18 > model(800).sigma(0.18) / 0.18)
    #expect(model(3200, native: dual).isoBranch == 3200 && model(1600, native: dual).isoBranch == 800)
    #expect(abs(model(3200, native: dual).sigma(0.18) / model(800, native: dual).sigma(0.18) - 1) < 1e-9)
    #expect(model(6400, native: dual).sigma(0.18) > model(3200, native: dual).sigma(0.18))
    // bigger sensor, cleaner picture at the same delivery size
    let big = NoiseModel.make(p, clipLinear: clip, rangeStops: 17, nativeIso: [800], ei: 800, sensorWidthMm: 56)
    #expect(big.sigma(0.18) < m.sigma(0.18))
    // unknown data is marked
    let generic = NoiseModel.make(p, clipLinear: clip, rangeStops: nil, nativeIso: nil, ei: 800, sensorWidthMm: 28)
    #expect(generic.assumed.contains { $0.contains("dynamic range") } && generic.assumed.contains { $0.contains("native ISO") })
    #expect(m.assumed.allSatisfy { !$0.contains("dynamic range") && !$0.contains("native ISO") })
}

// MARK: .cube

private func cube(_ lines: String) throws -> CubeLUT { try CubeLUT.parse(lines) }
private func fails(_ text: String, _ part: String) {
    do { _ = try CubeLUT.parse(text); Issue.record("accepted: \(text.prefix(60))") }
    catch let e as CubeLUT.Failure { #expect(e.description.contains(part), "\(e.description)") }
    catch { Issue.record("\(error)") }
}

@Test func identityCubeIsIdentity() throws {
    let lut = try CubeLUT.load(lutDir.appending(path: "identity5.cube"))
    #expect(lut.size3 == 5 && lut.title == "identity" && lut.has3D && !lut.has1D)
    for v in [SIMD3<Float>(0, 0, 0), [1, 1, 1], [0.18, 0.5, 0.9], [0.3, 0.7, 0.1], [0.99, 0.01, 0.5]] {
        #expect(simd_length(lut.tetrahedral(v) - v) < 1e-6 && simd_length(lut.trilinear(v) - v) < 1e-6)
    }
}

@Test func tintCubeChangesTheImageAndTetraDiffersFromTrilinearOnlyOffAffine() throws {
    let lut = try CubeLUT.load(lutDir.appending(path: "tint5.cube"))
    let grey = lut.tetrahedral([0.5, 0.5, 0.5])
    #expect(grey.x < 0.35 && grey.z > 0.5)   // red pulled down, blue up: clearly visible
    // affine function: both interpolations are exact
    let affine = try cube("LUT_3D_SIZE 3\n" + (0..<27).map { i -> String in let r = Float(i % 3) / 2, g = Float(i / 3 % 3) / 2, b = Float(i / 9) / 2; return "\(0.5 * r + 0.1) \(0.3 * g + 0.2 * b) \(b)" }.joined(separator: "\n"))
    for v in [SIMD3<Float>(0.3, 0.6, 0.2), [0.9, 0.1, 0.5]] {
        #expect(simd_length(affine.tetrahedral(v) - affine.trilinear(v)) < 1e-6)
    }
    // a nonlinear table: they differ (tetra is not trilinear)
    let curve = try cube("LUT_3D_SIZE 3\n" + (0..<27).map { i -> String in let r = Float(i % 3) / 2, g = Float(i / 3 % 3) / 2, b = Float(i / 9) / 2; return "\(r * g) \(g * b) \(b * r)" }.joined(separator: "\n"))
    #expect(simd_length(curve.tetrahedral([0.3, 0.8, 0.45]) - curve.trilinear([0.3, 0.8, 0.45])) > 1e-4)
    // nodes are exact in both
    #expect(simd_length(curve.tetrahedral([0.5, 1, 0.5]) - curve.trilinear([0.5, 1, 0.5])) < 1e-6)
}

@Test func oneDimensionalShaperAndDomain() throws {
    // 1D table over an explicit input range: y = x² sampled at 5 points of -1...3
    let xs: [Float] = [-1, 0, 1, 2, 3]
    let t = try cube("TITLE \"shaper\"\nLUT_1D_SIZE 5\nLUT_1D_INPUT_RANGE -1 3\n" + xs.map { "\($0 * $0) \($0 * $0) \($0 * $0)" }.joined(separator: "\n"))
    #expect(t.has1D && !t.has3D && t.range1 == SIMD2(-1, 3))
    #expect(abs(t.apply1D([1, 1, 1]).x - 1) < 1e-6 && abs(t.apply1D([1.5, 0, 3]).x - 2.5) < 1e-6)   // linear between 1 and 4
    #expect(abs(t.apply1D([9, 9, 9]).x - 9) < 1e-6 && abs(t.apply1D([-5, 0, 0]).x - 1) < 1e-6)       // clamped to the range
    // DOMAIN_MIN/MAX serves as the 1D range when LUT_1D_INPUT_RANGE is absent
    let d = try cube("LUT_1D_SIZE 2\nDOMAIN_MIN -1 -1 -1\nDOMAIN_MAX 3 3 3\n0 0 0\n1 1 1")
    #expect(d.range1 == SIMD2(-1, 3) && abs(d.apply1D([1, 1, 1]).x - 0.5) < 1e-6)
    // shaper then 3D in one file
    let both = try cube("LUT_1D_SIZE 2\nLUT_3D_SIZE 2\n0 0 0\n0.5 0.5 0.5\n" + [(0, 0, 0), (1, 0, 0), (0, 1, 0), (1, 1, 0), (0, 0, 1), (1, 0, 1), (0, 1, 1), (1, 1, 1)].map { "\($0.0) \($0.1) \($0.2)" }.joined(separator: "\n"))
    #expect(both.summary == "1D 2 + 3D 2" && abs(both.apply([1, 1, 1]).x - 0.5) < 1e-6)
}

@Test func malformedCubeFilesAreRejectedWithAMessage() {
    fails("", "missing")
    fails("TITLE \"x\"\n0 0 0\n", "before LUT")
    fails("LUT_3D_SIZE 2\n0 0 0\n1 1 1\n", "Expected 8 entries, found 2")
    fails("LUT_3D_SIZE 66\n", "must be 2 to 65")
    fails("LUT_3D_SIZE 1\n", "must be 2 to 65")
    fails("LUT_3D_SIZE two\n", "must be")
    fails("LUT_3D_SIZE 2\nBOGUS 1\n", "unknown keyword")
    fails("LUT_3D_SIZE 2\n" + String(repeating: "0 0 nan\n", count: 8), "not a number")
    fails("LUT_3D_SIZE 2\n" + String(repeating: "0 0 inf\n", count: 8), "not a number")
    fails("LUT_3D_SIZE 2\n" + String(repeating: "0 0\n", count: 8), "three numbers")
    fails("LUT_3D_SIZE 2\n" + String(repeating: "0 0 0\n", count: 9), "More entries")
    fails("LUT_3D_SIZE 2\nDOMAIN_MIN 1 1 1\nDOMAIN_MAX 0 0 0\n" + String(repeating: "0 0 0\n", count: 8), "DOMAIN")
    fails("LUT_3D_SIZE 2\nDOMAIN_MIN 0 0\n", "needs 3 numbers")
    fails("LUT_1D_SIZE 2\nLUT_1D_INPUT_RANGE 1 1\n0 0 0\n1 1 1\n", "1D input range")
    fails("LUT_1D_SIZE 20000\n", "must be 2 to")
    fails("LUT_3D_SIZE 2\nLUT_3D_SIZE 2\n", "twice")
    #expect(throws: CubeLUT.Failure.self) { try CubeLUT.load(URL(filePath: "/nonexistent/x.cube")) }
}

@Test func largestCubeSizeParses() throws {
    let n = 65
    var text = "TITLE \"big\"\nLUT_3D_SIZE \(n)\n"
    text.reserveCapacity(n * n * n * 24)
    for b in 0..<n { for g in 0..<n { for r in 0..<n { text += "\(Float(r) / 64) \(Float(g) / 64) \(Float(b) / 64)\n" } } }
    let lut = try CubeLUT.parse(text)
    #expect(lut.size3 == 65 && lut.data3.count == 3 * 65 * 65 * 65)
    #expect(simd_length(lut.tetrahedral([0.31, 0.62, 0.93]) - SIMD3(0.31, 0.62, 0.93)) < 1e-5)
}

@Test func commentsCrlfAndTabsAreFine() throws {
    let lut = try cube("# c\r\nTITLE\t\"t\"\r\nLUT_3D_SIZE\t2\r\n" + (0..<8).map { "\($0 & 1)\t\($0 >> 1 & 1)\t\($0 >> 2 & 1)\r\n" }.joined())
    #expect(lut.title == "t" && simd_length(lut.tetrahedral([0.2, 0.4, 0.6]) - SIMD3(0.2, 0.4, 0.6)) < 1e-6)
}
