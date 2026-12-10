import Foundation
import Testing
import simd
@testable import SetLightCore

/// Real manufacturer IES files in data/ies_samples (sources in data/DOWNLOADS.md). Checks the parser against numbers
/// computed here straight from the raw file text, independent of IESProfile.
@Suite struct IESRealFileTests {
    struct Raw { var type: Int, lumens: Double, v: [Double], h: [Double], cd: [Double] }

    static func dir(_ d: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("data/ies_samples/\(d)")
    }
    static func load(_ d: String) throws -> (text: String, raw: Raw) {
        let u = dir(d)
        let f = try FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil).first { $0.pathExtension.lowercased() == "ies" }!
        let text = try String(contentsOf: f, encoding: .isoLatin1)
        let lines = text.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        let t = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("TILT") }!
        let n = lines[(t + 1)...].joined(separator: " ").split(whereSeparator: { " ,\t".contains($0) }).compactMap { Double($0) }
        let nv = Int(n[3]), nh = Int(n[4])
        return (text, Raw(type: Int(n[5]), lumens: n[1], v: Array(n[13..<13 + nv]), h: Array(n[13 + nv..<13 + nv + nh]),
                          cd: Array(n[13 + nv + nh..<13 + nv + nh + nv * nh])))
    }
    /// Luminous flux by trapezoid integration of the raw table over the sphere.
    static func flux(_ r: Raw) -> Double {
        func trap(_ x: [Double], _ y: [Double]) -> Double { zip(zip(x, x.dropFirst()), zip(y, y.dropFirst())).reduce(0) { $0 + ($1.0.1 - $1.0.0) * ($1.1.0 + $1.1.1) / 2 } }
        let rad = Double.pi / 180
        var perH: [Double] = []
        for hi in 0..<r.h.count {
            let row = Array(r.cd[hi * r.v.count..<(hi + 1) * r.v.count])
            let w = r.type == 1 ? r.v.map { sin($0 * rad) } : r.v.map { cos($0 * rad) }   // C: sin(gamma); B: cos(V) (dOmega = cosV dH dV)
            perH.append(trap(r.v.map { $0 * rad }, zip(row, w).map { $0 * $1 }))
        }
        return trap(r.h.map { $0 * rad }, perH)
    }

    @Test(arguments: ["flexfire_amber", "flexfire_blue", "focus_gy6", "focus_mr11"])
    func peakAndLumens(_ d: String) throws {
        let (text, raw) = try Self.load(d)
        let p = try IESProfile(parsing: text, name: d)
        #expect(abs(Double(p.peakCd) - raw.cd.max()!) < 1e-3 * raw.cd.max()!)      // multiplier, ballast, factor are all 1 in these files
        #expect(p.lumens == Float(raw.lumens))
        let f = Self.flux(raw)
        #expect(abs(f - raw.lumens) / raw.lumens < 0.10, "integrated \(f) lm vs header \(raw.lumens)")
        #expect(p.type == (raw.type == 1 ? .c : .b))
    }

    /// Beam angle (50% of peak) computed from the raw table along the axis, compared with the parser's resampled value.
    @Test(arguments: ["flexfire_amber", "flexfire_blue"])
    func beamAngleMatchesRawTable(_ d: String) throws {
        let (text, raw) = try Self.load(d)
        let p = try IESProfile(parsing: text, name: d)
        let peak = raw.cd.max()!
        // full angle at 50% of peak, per tabulated azimuth (C rows; for type B the single H=0 row), averaged like the parser does
        func half(_ vs: [Double], _ rs: [Double]) -> Double {
            for i in 1..<vs.count where rs[i] < 0.5 * peak { return vs[i - 1] + (vs[i] - vs[i - 1]) * (rs[i - 1] - 0.5 * peak) / (rs[i - 1] - rs[i]) }
            return vs.last!
        }
        func rowAt(_ hi: Int) -> [Double] { Array(raw.cd[hi * raw.v.count..<(hi + 1) * raw.v.count]) }
        if raw.type == 1 {
            let rows = (0..<raw.h.count - 1).map { half(raw.v, rowAt($0)) }   // 0, 90, 180, 270 (360 repeats 0)
            let mean = 2 * rows.reduce(0, +) / Double(rows.count)
            #expect(abs(Double(p.beamDeg) - mean) < 3, "beam \(p.beamDeg) vs raw \(mean)")
        }   // type B files here (MR11, GY6) are lopsided in H, so a per-row beam angle does not match the parser's azimuth mean: not compared
    }

    /// Sign and axis mapping: the parser's lookup in a given world direction must equal the raw table cell for that direction.
    @Test func typeBHorizontalAnglePositiveIsRight() throws {
        let (text, raw) = try Self.load("focus_mr11")
        let p = try IESProfile(parsing: text, name: "mr11")
        let (r, u) = IESProfile.frame(axis: [0, 0, 1])   // axis +Z looking down it, up +Y; frame gives right = cross(axis, up)
        let axis: SIMD3<Float> = [0, 0, 1], peak = Float(raw.cd.max()!)
        func rawAt(_ h: Double, _ v: Double) -> Float {
            let hi = raw.h.firstIndex(of: h)!, vi = raw.v.firstIndex(of: v)!
            return Float(raw.cd[hi * raw.v.count + vi]) / peak
        }
        for (h, v) in [(10.0, 0.0), (-10.0, 0.0), (30.0, 0.0), (-30.0, 0.0), (0.0, 20.0), (0.0, -20.0), (25.0, -25.0)] {
            let hr = Float(h * .pi / 180), vr = Float(v * .pi / 180)
            // B system: H about the up axis (positive = toward `right`), V elevation toward `up`
            let w = simd_normalize(axis * cos(hr) * cos(vr) + r * sin(hr) * cos(vr) + u * sin(vr))
            #expect(abs(p.relative(towards: w, axis: axis, right: r, up: u) - rawAt(h, v)) < 0.03, "H=\(h) V=\(v)")
        }
    }

    @Test func typeCAzimuthAndGamma() throws {
        let (text, raw) = try Self.load("flexfire_amber")
        let p = try IESProfile(parsing: text, name: "amber")
        let (r, u) = IESProfile.frame(axis: [0, 0, 1])
        let peak = Float(raw.cd.max()!)
        func rawAt(_ c: Double, _ g: Double) -> Float { Float(raw.cd[raw.h.firstIndex(of: c)! * raw.v.count + raw.v.firstIndex(of: g)!]) / peak }
        for (c, g) in [(0.0, 30.0), (90.0, 30.0), (180.0, 60.0), (270.0, 60.0), (0.0, 85.0), (90.0, 85.0)] {
            let cr = Float(c * .pi / 180), gr = Float(g * .pi / 180)
            let w = [0, 0, 1] * cos(gr) + (r * cos(cr) + u * sin(cr)) * sin(gr)   // C0 = right, C90 = up
            #expect(abs(p.relative(towards: w, axis: [0, 0, 1], right: r, up: u) - rawAt(c, g)) < 0.02, "C=\(c) gamma=\(g)")
        }
    }
}
