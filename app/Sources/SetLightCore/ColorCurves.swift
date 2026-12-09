import Foundation
import simd

// Camera log curves and RGB gamut matrices, ported from the owner's colour-science code (read only):
// src/color/engine.js (curves, matrices), docs/research/curve-math-*.md (which curves are verified).
// Scene-linear convention: 0.18 is 18% grey, 1.0 is a 100% white reflector. The renderer's working space is
// linear Rec.709 / sRGB primaries (RenderLight.rgb is "linear Rec.709"), white D65.
// Each curve's verification status lives in data/color/curves.json (VERIFIED / UNVERIFIED); this file has only the maths.
// The same formulas are in the Metal shader (Shaders.swift, `logEncode`); ColorGPUTests compares the two.

public enum LogCurve: String, CaseIterable, Sendable, Codable {
    case logc3, logc4, log3g10, vlog, slog3, clog, clog3, applelog, flog, flog2, flog2c, nlog, dlog, kinelog3, bmdfilm5

    /// Index used by the shader's switch; keep in step with `logEncode` in Shaders.swift.
    public var gpuIndex: Int { Self.allCases.firstIndex(of: self)! + 1 }

    public func encode(_ x: Double) -> Double {
        switch self {
        case .logc3:
            return x > 0.010591 ? 0.24719 * log10(5.555556 * x + 0.052272) + 0.385537 : 5.367655 * x + 0.092809
        case .logc4:
            let k = Self.c4
            return x >= k.t ? (log2(k.a * x + 64) - 6) / 14 * k.b + k.c : (x - k.t) / k.s
        case .log3g10:
            let v = x + 0.01
            return v < 0 ? v * 15.1927 : 0.224282 * log10(v * 155.975327 + 1)
        case .vlog:
            return x < 0.01 ? 5.6 * x + 0.125 : 0.241514 * log10(x + 0.00873) + 0.598206
        case .slog3:
            return x >= 0.01125 ? (420 + log10((x + 0.01) / 0.19) * 261.5) / 1023
                                : (x * (171.2102946929 - 95) / 0.01125 + 95) / 1023
        case .clog:   // input is reflection; the white paper's x is the D-range ratio, reflection / 0.9
            let d = max(x / 0.9, -0.0452664)   // the log argument stays positive below the documented range
            return (64 + 876 * (0.529136 * log10(10.1596 * d + 1) + 0.0730597)) / 1023
        case .clog3:
            if x > 0.014 { return 0.36726845 * log10(14.98325 * x + 1) + 0.12240537 }
            if x < -0.014 { return -0.36726845 * log10(-14.98325 * x + 1) + 0.12783901 }
            return 1.9754798 * x + 0.12512219
        case .applelog:
            let k = Self.apple
            if x >= k.rt { return k.g * log2(x + k.b) + k.d }
            return x >= k.r0 ? k.c * (x - k.r0) * (x - k.r0) : 0
        case .flog:
            return x >= 0.00089 ? 0.344676 * log10(0.555556 * x + 0.009468) + 0.790453 : 8.735631 * x + 0.092864
        case .flog2, .flog2c:
            return x >= 0.000889 ? 0.245281 * log10(5.555556 * x + 0.064829) + 0.384316 : 8.799461 * x + 0.092864
        case .nlog:
            return (x < 0.328 ? 650 * cbrt(x + 0.0075) : 150 * log(x) + 619) / 1023
        case .dlog:
            return x <= 0.0078 ? 6.025 * x + 0.0929 : log10(x * 0.9892 + 0.0108) * 0.256663 + 0.584555
        case .kinelog3:
            let k = Self.kine
            return x >= k.cut ? log10(k.a * x + 1) * k.b * k.c + k.d : (x - k.cut) / k.s
        case .bmdfilm5:
            return x < 0.005 ? 8.283605932402494 * x + 0.09246575342465753
                             : 0.08692876065491224 * log(x + 0.005494072432257808) + 0.5300133392291939
        }
    }

    public func decode(_ y: Double) -> Double {
        switch self {
        case .logc3:
            return y > 0.149658 ? (pow(10, (y - 0.385537) / 0.24719) - 0.052272) / 5.555556 : (y - 0.092809) / 5.367655
        case .logc4:
            let k = Self.c4
            return y >= 0 ? (exp2(14 * (y - k.c) / k.b + 6) - 64) / k.a : y * k.s + k.t
        case .log3g10:
            return y < 0 ? y / 15.1927 - 0.01 : (pow(10, y / 0.224282) - 1) / 155.975327 - 0.01
        case .vlog:
            return y < 0.181 ? (y - 0.125) / 5.6 : pow(10, (y - 0.598206) / 0.241514) - 0.00873
        case .slog3:
            return y >= 171.2102946929 / 1023 ? pow(10, (y * 1023 - 420) / 261.5) * 0.19 - 0.01
                                              : (y * 1023 - 95) * 0.01125 / (171.2102946929 - 95)
        case .clog:
            return 0.9 * (pow(10, ((y * 1023 - 64) / 876 - 0.0730597) / 0.529136) - 1) / 10.1596
        case .clog3:
            let hi = 0.12512219 + 1.9754798 * 0.014, lo = 0.12512219 - 1.9754798 * 0.014
            if y > hi { return (pow(10, (y - 0.12240537) / 0.36726845) - 1) / 14.98325 }
            if y < lo { return -(pow(10, (0.12783901 - y) / 0.36726845) - 1) / 14.98325 }
            return (y - 0.12512219) / 1.9754798
        case .applelog:
            let k = Self.apple
            let pt = k.c * (k.rt - k.r0) * (k.rt - k.r0)
            if y >= pt { return exp2((y - k.d) / k.g) - k.b }
            return y >= 0 ? (y / k.c).squareRoot() + k.r0 : k.r0
        case .flog:
            return y >= 0.100537775223865 ? (pow(10, (y - 0.790453) / 0.344676) - 0.009468) / 0.555556 : (y - 0.092864) / 8.735631
        case .flog2, .flog2c:
            return y >= 0.100686685370811 ? (pow(10, (y - 0.384316) / 0.245281) - 0.064829) / 5.555556 : (y - 0.092864) / 8.799461
        case .nlog:
            let c = y * 1023
            return c < 452 ? pow(c / 650, 3) - 0.0075 : exp((c - 619) / 150)
        case .dlog:
            return y <= 6.025 * 0.0078 + 0.0929 ? (y - 0.0929) / 6.025 : (pow(10, (y - 0.584555) / 0.256663) - 0.0108) / 0.9892
        case .kinelog3:
            let k = Self.kine
            return y >= 0 ? (pow(10, (y - k.d) / k.b / k.c) - 1) / k.a : y * k.s + k.cut
        case .bmdfilm5:
            let cut = 8.283605932402494 * 0.005 + 0.09246575342465753
            return y < cut ? (y - 0.09246575342465753) / 8.283605932402494 : exp((y - 0.5300133392291939) / 0.08692876065491224) - 0.005494072432257808
        }
    }

    /// Scene-linear value at code 1.0: where the recording clips.
    public var clipLinear: Double { decode(1) }

    private static let c4: (a: Double, b: Double, c: Double, s: Double, t: Double) = {
        let a = (exp2(18.0) - 16) / 117.45, b = (1023 - 95) / 1023.0, c = 95 / 1023.0
        let s = (7 * log(2.0) * exp2(7 - 14 * c / b)) / (a * b)
        let t = (exp2(14 * (-c / b) + 6) - 64) / a
        return (a, b, c, s, t)
    }()
    private static let apple = (r0: -0.05641088, rt: 0.01, c: 47.28711236, b: 0.00964052, g: 0.08550479, d: 0.69336945)
    private static let kine = (a: 66.64, b: 0.296, c: 0.907136, d: 0.092864, cut: -0.008239, s: 0.017178)
}

public enum ColorStatus: String, Sendable, Codable {
    case verified = "VERIFIED", unverified = "UNVERIFIED", planningOnly = "PLANNING-ONLY"
    /// The weaker of two.
    func and(_ o: ColorStatus) -> ColorStatus {
        if self == .planningOnly || o == .planningOnly { return .planningOnly }
        return self == .verified && o == .verified ? .verified : .unverified
    }
}

public struct Gamut: Sendable, Equatable {
    public var id: String, name: String
    public var primaries: [SIMD2<Double>]   // R, G, B xy
    public var white: SIMD2<Double>
    public var status: ColorStatus

    public init(id: String, name: String, primaries: [SIMD2<Double>], white: SIMD2<Double>, status: ColorStatus = .verified) {
        (self.id, self.name, self.primaries, self.white, self.status) = (id, name, primaries, white, status)
    }

    public static let d65 = SIMD2(0.3127, 0.3290)
    /// The renderer's working space.
    public static let rec709 = Gamut(id: "rec709", name: "Rec.709", primaries: [SIMD2(0.64, 0.33), SIMD2(0.30, 0.60), SIMD2(0.15, 0.06)], white: d65)

    static func xyz(_ w: SIMD2<Double>) -> SIMD3<Double> { SIMD3(w.x / w.y, 1, (1 - w.x - w.y) / w.y) }

    /// Bradford chromatic adaptation between two white points (xy).
    static func adaptation(from w1: SIMD2<Double>, to w2: SIMD2<Double>) -> simd_double3x3 {
        let br = simd_double3x3(rows: [SIMD3(0.8951, 0.2664, -0.1614), SIMD3(-0.7502, 1.7135, 0.0367), SIMD3(0.0389, -0.0685, 1.0296)])
        let s = br * xyz(w1), d = br * xyz(w2)
        return br.inverse * simd_double3x3(diagonal: d / s) * br
    }

    /// RGB -> XYZ (D65): primaries scaled to the white, adapted to D65 when the gamut's white differs.
    public var toXYZ: simd_double3x3 {
        let cols = primaries.map { Gamut.xyz($0) }
        let m = simd_double3x3(columns: (cols[0], cols[1], cols[2]))
        let s = m.inverse * Gamut.xyz(white)
        let scaled = simd_double3x3(columns: (m.columns.0 * s.x, m.columns.1 * s.y, m.columns.2 * s.z))
        return Gamut.adaptation(from: white, to: Gamut.d65) * scaled
    }

    /// Linear RGB of `self` -> linear RGB of `other`, derived from the primaries (not the vendors' own published matrices, which
    /// carry their own adaptation: for ARRI that is up to 4e-3 different; GamutTests compares).
    public func matrix(to other: Gamut) -> simd_double3x3 { other.toXYZ.inverse * toXYZ }
}

/// What the camera records: a log curve in a gamut.
public struct RecordingProfile: Sendable, Equatable, Identifiable {
    public var id: String                  // "curve/gamut", stored in the scene
    public var menu: String                // the camera's own menu name
    public var curveId: String, gamutId: String?
    public var curve: LogCurve?            // nil = the curve has no formula in the source: no log or Rec.709 view
    public var gamut: Gamut?
    public var curveName: String
    public var status: ColorStatus         // the weaker of curve and gamut
    public var cameraDataStatus: ColorStatus
    public var note: String
    public var curveSource: String

    /// Log and Rec.709 views need a formula and a gamut.
    public var usable: Bool { curve != nil && gamut != nil }
    public var title: String { curveName + (gamut.map { " / " + $0.name } ?? "") }
}
