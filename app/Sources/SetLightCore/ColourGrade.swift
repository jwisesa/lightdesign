import Foundation
import simd

// Colour page: levels, curves and primaries, applied before the camera colour pipeline (and so before a LUT).
//
// Grading order and the stage each step runs in (the final pass, scene-linear Rec.709 working space in, after exposure, lens and flare):
//   1. levels (master, then channel) and 2. curves (master, then channel): per-channel 1D functions, evaluated on the sRGB-encoded value
//      of the working-space signal (so 0.18 sits near the middle of the curve, not at the bottom). Baked together into one 1024-sample
//      table per channel (`GradeBake.table`); the shader only samples it. Above 1.0 (encoded) the table's last value plus the excess
//      continues with slope 1, so highlights are not clipped by the grade.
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

    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        func get<T: Decodable>(_ k: Keys, _ def: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? def }
        master = try get(.master, Levels()); red = try get(.red, Levels()); green = try get(.green, Levels()); blue = try get(.blue, Levels())
        curveMaster = try get(.curveMaster, MonotoneCurve.identity); curveRed = try get(.curveRed, MonotoneCurve.identity)
        curveGreen = try get(.curveGreen, MonotoneCurve.identity); curveBlue = try get(.curveBlue, MonotoneCurve.identity)
        space = try get(.space, Gamut.rec709.id); mix = try get(.mix, ColourGrade.identityMix)
    }
    enum Keys: String, CodingKey { case master, red, green, blue, curveMaster, curveRed, curveGreen, curveBlue, space, mix }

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
    public init(_ grade: ColourGrade) {
        let g = grade.clamped(), n = GradeBake.size
        var t = [Float](); t.reserveCapacity(n * 3)
        for i in 0..<n { for c in 0..<3 { t.append(Float(g.channel(c, Double(i) / Double(n - 1)))) } }
        (table, matrix) = (t, g.primariesMatrix)
    }
    /// nil for no grade or an identity one: the stage is then skipped, which keeps the picture unchanged bit for bit.
    public static func make(_ grade: ColourGrade?) -> GradeBake? {
        guard let g = grade?.clamped(), g != ColourGrade() else { return nil }
        return GradeBake(g)
    }
}
