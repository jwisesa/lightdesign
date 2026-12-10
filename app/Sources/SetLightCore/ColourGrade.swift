import Foundation
import simd

// Colour page: levels, curves and primaries, applied before the camera colour pipeline (and so before a LUT).
//
// Grading order and the stage each step runs in (the final pass, scene-linear Rec.709 working space in, after exposure, lens and flare):
//   1. levels (master, then channel) and 2. curves (master, then channel): per-channel 1D functions, evaluated on the sRGB-encoded value
//      of the working-space signal (so 0.18 sits near the middle of the curve, not at the bottom). Baked together into one 1024-sample
//      table per channel (`GradeBake.table`); the shader only samples it. Above 1.0 (encoded) the table's last value plus the excess
//      continues with slope 1, so highlights are not clipped by the grade.
//   2b. "style" on the table output, still in the sRGB-encoded domain (own definitions, not a standard):
//      3-way: v = c*gain + lift*(1-c), then v^(1/gamma), per channel (lift raises blacks, white maps to gain, gamma > 1 brightens mids);
//      master saturation: v = Y + (v-Y)*sat with Y the Rec.709 luma (ITU-R BT.709 coefficients 0.2126, 0.7152, 0.0722);
//      six colour vectors R,Y,G,C,B,M (hue angles 0,60,...,300 degrees in the plane perpendicular to the grey axis): each pixel's hue gets a
//      triangular weight (1 at the vector, 0 at +-60 degrees, weights sum to 1) used to shift hue (+-30 degrees at 1), scale chroma (1+sat)
//      and scale luminance (1+lum, weighted by how saturated the pixel is, so greys never change).
//   3. primaries: a 3x3 channel mix in linear light, expressed in the chosen grading gamut (`space`): M = to709 * mix * from709.
//   then the existing pipeline: noise, camera gamut, log encode, LUT / tone map. Identity = the stage is switched off, bit for bit.
// Levels and curves are not defined for negative or HDR-linear input beyond the rule above; negatives are clamped to 0 when a grade is on.

public extension Gamut {
    // Published primaries and white points (CIE xy), no derived or invented numbers:
    //  Rec.2020: ITU-R BT.2020. DCI-P3: SMPTE RP 431-2 primaries, white D65 for "D65" (SMPTE EG 432-1) and the DCI white 0.314, 0.351 (RP 431-2).
    //  Display P3 is the P3 primaries with white D65 (Apple's definition), same xy as P3 D65; they differ only in transfer function, which this stage does not use.
    //  ACES AP0 (SMPTE ST 2065-1) and AP1 (S-2014-004 / TB-2014-004), white 0.32168, 0.33767.
    static let rec2020 = Gamut(id: "rec2020", name: "Rec.2020", primaries: [SIMD2(0.708, 0.292), SIMD2(0.170, 0.797), SIMD2(0.131, 0.046)], white: d65)
    static let p3D65 = Gamut(id: "p3d65", name: "DCI-P3 D65 / Display P3", primaries: [SIMD2(0.680, 0.320), SIMD2(0.265, 0.690), SIMD2(0.150, 0.060)], white: d65)
    static let p3DCI = Gamut(id: "p3dci", name: "DCI-P3 (white DCI)", primaries: [SIMD2(0.680, 0.320), SIMD2(0.265, 0.690), SIMD2(0.150, 0.060)], white: SIMD2(0.314, 0.351))
    static let aces = SIMD2(0.32168, 0.33767)
    static let ap0 = Gamut(id: "ap0", name: "ACES AP0", primaries: [SIMD2(0.7347, 0.2653), SIMD2(0.0, 1.0), SIMD2(0.0001, -0.0770)], white: aces)
    static let ap1 = Gamut(id: "ap1", name: "ACES AP1", primaries: [SIMD2(0.713, 0.293), SIMD2(0.165, 0.830), SIMD2(0.128, 0.044)], white: aces)
    /// The grading spaces the Colour page offers, the working space first.
    static let gradeSpaces: [Gamut] = [.rec709, .rec2020, .p3D65, .p3DCI, .ap1, .ap0]
}

/// Output encoding of the monitor and Export Still. sRGB is the default and is what every scene made before this option produced.
/// Gamut matrices come from `Gamut.matrix` (Bradford, D65 in all three). Transfer functions:
///  sRGB: IEC 61966-2-1 piecewise. Display P3: same sRGB transfer function (Apple's Display P3 = DCI-P3 primaries, D65 white, sRGB curve).
///  Rec.2020: ITU-R BT.2020-2 Table 4 opto-electronic function (E' = 4.5 E below 0.018, else 1.099 E^0.45 - 0.099; the 10-bit values).
///  That function is the camera-side OETF; viewers that use a pure 2.4 power (BT.1886) will show it somewhat different (not modelled, UNVERIFIED for display use).
public enum DisplayPrimaries: String, CaseIterable, Sendable {
    case srgb, p3, rec2020
    public var label: String {
        switch self { case .srgb: "sRGB"; case .p3: "Display P3"; case .rec2020: "Rec.2020 (BT.2020 OETF)" }
    }
    public var gamut: Gamut { switch self { case .srgb: .rec709; case .p3: .p3D65; case .rec2020: .rec2020 } }
    /// Linear working Rec.709 -> linear display primaries.
    public var matrix: simd_double3x3 { Gamut.rec709.matrix(to: gamut) }
    /// Shader constant: 0 sRGB curve, 1 BT.2020 curve.
    public var transferIndex: Float { self == .rec2020 ? 1 : 0 }
    /// Display-linear -> encoded code value (CPU reference of the shader).
    public func encode(_ x: Double) -> Double {
        let v = max(x, 0)
        if self == .rec2020 { return v < 0.018 ? 4.5 * v : 1.099 * pow(v, 0.45) - 0.099 }
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
    /// A stored string -> the choice; nil and unknown values mean sRGB.
    public init(stored: String?) { self = stored.flatMap(DisplayPrimaries.init(rawValue:)) ?? .srgb }
}

public struct CurvePoint: Codable, Equatable, Sendable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { (self.x, self.y) = (x, y) }
}

/// Photoshop-style levels of one channel (values 0...1, gamma 1 = neutral, above 1 brightens the mids).
public struct Levels: Codable, Equatable, Sendable {
    public var inBlack = 0.0, inWhite = 1.0, gamma = 1.0, outBlack = 0.0, outWhite = 1.0
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        inBlack = try c.decodeIfPresent(Double.self, forKey: .inBlack) ?? 0
        inWhite = try c.decodeIfPresent(Double.self, forKey: .inWhite) ?? 1
        gamma = try c.decodeIfPresent(Double.self, forKey: .gamma) ?? 1
        outBlack = try c.decodeIfPresent(Double.self, forKey: .outBlack) ?? 0
        outWhite = try c.decodeIfPresent(Double.self, forKey: .outWhite) ?? 1
    }
    enum Keys: String, CodingKey { case inBlack, inWhite, gamma, outBlack, outWhite }

    public func apply(_ v: Double) -> Double {
        let t = min(max((v - inBlack) / (inWhite - inBlack), 0), 1)
        return outBlack + pow(t, 1 / gamma) * (outWhite - outBlack)
    }
    mutating func clamp() {
        func f(_ v: Double, _ d: Double) -> Double { v.isFinite ? v : d }
        inBlack = min(max(f(inBlack, 0), 0), 0.98)
        inWhite = min(max(f(inWhite, 1), inBlack + 0.01), 1)
        gamma = min(max(f(gamma, 1), 0.1), 10)
        outBlack = min(max(f(outBlack, 0), 0), 1)
        outWhite = min(max(f(outWhite, 1), 0), 1)
    }
}

/// Monotone cubic Hermite spline through the points (Fritsch-Carlson): no overshoot between points, flat outside the first and last.
public enum MonotoneCurve {
    public static let identity = [CurvePoint(0, 0), CurvePoint(1, 1)]

    public static func eval(_ pts: [CurvePoint], _ x: Double) -> Double {
        guard let first = pts.first, let last = pts.last else { return x }
        if x <= first.x { return first.y }
        if x >= last.x { return last.y }
        let n = pts.count
        var d = [Double](repeating: 0, count: n - 1), m = [Double](repeating: 0, count: n)
        for i in 0..<n - 1 { d[i] = (pts[i + 1].y - pts[i].y) / max(pts[i + 1].x - pts[i].x, 1e-9) }
        m[0] = d[0]; m[n - 1] = d[n - 2]
        for i in 1..<n - 1 { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
        for i in 0..<n - 1 {
            if d[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
            let a = m[i] / d[i], b = m[i + 1] / d[i], s = a * a + b * b
            if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        var i = 0
        while i < n - 2, x > pts[i + 1].x { i += 1 }
        let h = pts[i + 1].x - pts[i].x, t = (x - pts[i].x) / h, t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * pts[i].y + (t3 - 2 * t2 + t) * h * m[i] + (-2 * t3 + 3 * t2) * pts[i + 1].y + (t3 - t2) * h * m[i + 1]
    }

    /// Sorted, inside 0...1, first x pinned to 0 and last to 1, at least 0.005 apart; fewer than two points = identity.
    static func clean(_ pts: [CurvePoint]) -> [CurvePoint] {
        var p = pts.filter { $0.x.isFinite && $0.y.isFinite }.map { CurvePoint(min(max($0.x, 0), 1), min(max($0.y, 0), 1)) }.sorted { $0.x < $1.x }
        guard p.count >= 2 else { return identity }
        p[0].x = 0; p[p.count - 1].x = 1
        var out = [p[0]]
        for q in p.dropFirst().dropLast() where q.x - out.last!.x >= 0.005 && 1 - q.x >= 0.005 { out.append(q) }
        out.append(p[p.count - 1])
        return out
    }
}

/// Everything on the Colour page. Stored in `ColourSetup.grade`; nil or `isIdentity` = no grade.
public struct ColourGrade: Codable, Equatable, Sendable {
    public var master = Levels(), red = Levels(), green = Levels(), blue = Levels()
    public var curveMaster = MonotoneCurve.identity, curveRed = MonotoneCurve.identity, curveGreen = MonotoneCurve.identity, curveBlue = MonotoneCurve.identity
    public var space = Gamut.rec709.id                  // the gamut the channel mix works in (Gamut.gradeSpaces ids)
    public var mix: [Double] = ColourGrade.identityMix  // 3x3 row-major: output R, G, B rows
    public static let identityMix: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    // style (after levels and curves): master saturation 0...2, 3-way per channel R,G,B, six colour vectors R,Y,G,C,B,M
    public var sat = 1.0
    public var lift = [0.0, 0, 0], gamma = [1.0, 1, 1], gain = [1.0, 1, 1]
    public var vecHue = [Double](repeating: 0, count: 6), vecSat = [Double](repeating: 0, count: 6), vecLum = [Double](repeating: 0, count: 6)

    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        func get<T: Decodable>(_ k: Keys, _ def: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? def }
        master = try get(.master, Levels()); red = try get(.red, Levels()); green = try get(.green, Levels()); blue = try get(.blue, Levels())
        curveMaster = try get(.curveMaster, MonotoneCurve.identity); curveRed = try get(.curveRed, MonotoneCurve.identity)
        curveGreen = try get(.curveGreen, MonotoneCurve.identity); curveBlue = try get(.curveBlue, MonotoneCurve.identity)
        space = try get(.space, Gamut.rec709.id); mix = try get(.mix, ColourGrade.identityMix)
        sat = try get(.sat, 1.0); lift = try get(.lift, [0.0, 0, 0]); gamma = try get(.gamma, [1.0, 1, 1]); gain = try get(.gain, [1.0, 1, 1])
        vecHue = try get(.vecHue, [Double](repeating: 0, count: 6)); vecSat = try get(.vecSat, [Double](repeating: 0, count: 6))
        vecLum = try get(.vecLum, [Double](repeating: 0, count: 6))
    }
    enum Keys: String, CodingKey { case master, red, green, blue, curveMaster, curveRed, curveGreen, curveBlue, space, mix, sat, lift, gamma, gain, vecHue, vecSat, vecLum }

    public var isIdentity: Bool { self.clamped() == ColourGrade() }
    public var gamut: Gamut { Gamut.gradeSpaces.first { $0.id == space } ?? .rec709 }

    /// Values pulled into their ranges; unknown space -> Rec.709; a mix that is not nine finite numbers -> identity.
    public func clamped() -> ColourGrade {
        var g = self
        g.master.clamp(); g.red.clamp(); g.green.clamp(); g.blue.clamp()
        g.curveMaster = MonotoneCurve.clean(g.curveMaster); g.curveRed = MonotoneCurve.clean(g.curveRed)
        g.curveGreen = MonotoneCurve.clean(g.curveGreen); g.curveBlue = MonotoneCurve.clean(g.curveBlue)
        if !Gamut.gradeSpaces.contains(where: { $0.id == g.space }) { g.space = Gamut.rec709.id }
        g.mix = g.mix.count == 9 && g.mix.allSatisfy(\.isFinite) ? g.mix.map { min(max($0, -2), 2) } : ColourGrade.identityMix
        func arr(_ a: [Double], _ n: Int, _ def: Double, _ r: ClosedRange<Double>) -> [Double] {
            a.count == n && a.allSatisfy(\.isFinite) ? a.map { min(max($0, r.lowerBound), r.upperBound) } : [Double](repeating: def, count: n)
        }
        g.sat = g.sat.isFinite ? min(max(g.sat, 0), 2) : 1
        g.lift = arr(g.lift, 3, 0, -0.5...0.5); g.gamma = arr(g.gamma, 3, 1, 0.2...5); g.gain = arr(g.gain, 3, 1, 0...4)
        g.vecHue = arr(g.vecHue, 6, 0, -1...1); g.vecSat = arr(g.vecSat, 6, 0, -1...1); g.vecLum = arr(g.vecLum, 6, 0, -1...1)
        // the space only matters when the mix does something
        if g.mix == ColourGrade.identityMix { g.space = Gamut.rec709.id }
        return g
    }

    /// One channel through levels (master, then channel) and curves (master, then channel), on the encoded value 0...1.
    public func channel(_ c: Int, _ v: Double) -> Double {
        let lv = [red, green, blue][c], cv = [curveRed, curveGreen, curveBlue][c]
        let a = MonotoneCurve.eval(cv, MonotoneCurve.eval(curveMaster, lv.apply(master.apply(v))))
        return min(max(a, 0), 1)
    }

    public var vectorsOn: Bool { vecHue.contains { $0 != 0 } || vecSat.contains { $0 != 0 } || vecLum.contains { $0 != 0 } }
    public var styleOn: Bool { sat != 1 || lift != [0, 0, 0] || gamma != [1, 1, 1] || gain != [1, 1, 1] || vectorsOn }

    /// CPU reference of the shader's style stage (3-way, saturation, colour vectors), on an encoded RGB value. Call on a clamped grade.
    public func style(_ c: SIMD3<Double>) -> SIMD3<Double> {
        guard styleOn else { return c }
        var v = SIMD3<Double>(repeating: 0)
        for k in 0..<3 { v[k] = pow(max(c[k] * gain[k] + lift[k] * (1 - c[k]), 0), 1 / gamma[k]) }
        let y = 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z
        v = SIMD3(repeating: y) + (v - SIMD3(repeating: y)) * sat
        guard vectorsOn else { return simd_max(v, .zero) }   // negatives are clamped, as for the rest of the grade
        let m = (v.x + v.y + v.z) / 3, a = v.x - 0.5 * (v.y + v.z), b = 0.8660254037844386 * (v.y - v.z)
        let chroma = (a * a + b * b).squareRoot(), mx = max(v.x, v.y, v.z)
        let s = min(max(chroma / max(mx, 1e-4), 0), 1)
        var hue = atan2(b, a) * 180 / .pi
        if hue < 0 { hue += 360 }
        var theta = 0.0, f = 1.0, lum = 0.0
        for k in 0..<6 {
            var d = abs(hue - 60 * Double(k)); if d > 180 { d = 360 - d }
            let w = max(0, 1 - d / 60)
            theta += w * vecHue[k]; f += w * vecSat[k]; lum += w * vecLum[k]
        }
        theta *= 30 * .pi / 180
        let a2 = f * (a * cos(theta) - b * sin(theta)), b2 = f * (a * sin(theta) + b * cos(theta)), d = b2 / 0.8660254037844386
        let l = 1 + s * lum
        return simd_max(SIMD3(m + a2 * 2 / 3, m - a2 / 3 + d / 2, m - a2 / 3 - d / 2) * l, .zero)
    }

    /// Linear working Rec.709 -> graded, for the primaries step.
    public var primariesMatrix: simd_double3x3 {
        guard mix != ColourGrade.identityMix else { return matrix_identity_double3x3 }
        let a = simd_double3x3(rows: [SIMD3(mix[0], mix[1], mix[2]), SIMD3(mix[3], mix[4], mix[5]), SIMD3(mix[6], mix[7], mix[8])])
        let to = Gamut.rec709.matrix(to: gamut)
        return to.inverse * a * to
    }
}

/// The baked form the final pass samples.
public struct GradeBake: Equatable, Sendable {
    public static let size = 1024
    public var table: [Float]            // size x (r, g, b)
    public var matrix: simd_double3x3    // linear working -> graded
    public var grade: ColourGrade        // clamped; the shader reads the style fields from it
    public init(_ grade: ColourGrade) {
        let g = grade.clamped(), n = GradeBake.size
        var t = [Float](); t.reserveCapacity(n * 3)
        for i in 0..<n { for c in 0..<3 { t.append(Float(g.channel(c, Double(i) / Double(n - 1)))) } }
        (table, matrix) = (t, g.primariesMatrix)
        self.grade = g
    }
    /// nil for no grade or an identity one: the stage is then skipped, which keeps the picture unchanged bit for bit.
    public static func make(_ grade: ColourGrade?) -> GradeBake? {
        guard let g = grade?.clamped(), g != ColourGrade() else { return nil }
        return GradeBake(g)
    }
}

/// A grading wheel: a puck inside the unit circle (red at 0°, green 120°, blue 240°) plus a master level,
/// standing for the three per-channel numbers of lift, gamma or gain. `ratio` is for gamma and gain, which
/// multiply: their channels differ by stops, lift's by offsets. `reach` is the difference a puck on the rim makes.
public struct GradeWheel: Sendable {
    public var ratio: Bool, reach: Double
    public init(ratio: Bool, reach: Double) { (self.ratio, self.reach) = (ratio, reach) }
    private static let angle = [0.0, 2 * .pi / 3, 4 * .pi / 3]

    public func split(_ rgb: [Double]) -> (puck: SIMD2<Double>, master: Double) {
        let v = ratio ? rgb.map { log2(max($0, 1e-3)) } : rgb
        let mean = (v[0] + v[1] + v[2]) / 3
        var p = SIMD2<Double>.zero
        for i in 0..<3 { p += SIMD2(cos(Self.angle[i]), sin(Self.angle[i])) * ((v[i] - mean) * 2 / (3 * reach)) }
        return (p, ratio ? pow(2, mean) : mean)
    }

    public func rgb(puck: SIMD2<Double>, master: Double) -> [Double] {
        let p = puck / max(1, simd_length(puck))
        return Self.angle.map { a in
            let c = (p.x * cos(a) + p.y * sin(a)) * reach
            return ratio ? max(master, 0) * pow(2, c) : master + c
        }
    }
}
