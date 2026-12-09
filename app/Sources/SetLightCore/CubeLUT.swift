import Foundation
import simd

// Adobe/IRIDAS .cube reader. Keywords as in the Adobe Cube LUT Specification 1.0 and the owner's parser (desqueeze src/color/engine.js
// parseCube): TITLE, DOMAIN_MIN, DOMAIN_MAX, LUT_1D_SIZE, LUT_3D_SIZE; plus the Resolve keywords LUT_1D_INPUT_RANGE and LUT_3D_INPUT_RANGE.
// Data order: red varies fastest, then green, then blue (1D: one RGB triple per entry).
// A file with both a 1D and a 3D table is read the way OpenColorIO does (1D shaper first, then the 3D table). ASSUMED: the spec allows one
// table per file; only the file's DOMAIN or LUT_1D_INPUT_RANGE then describes the 1D input, and the 3D table sees the 1D output on 0...1.

public struct CubeLUT: Sendable, Equatable {
    public static let maxSize3D = 65
    public static let maxSize1D = 16384
    public static let maxBytes = 64_000_000

    public struct Failure: Error, CustomStringConvertible, Equatable {
        public var description: String
        init(_ s: String) { description = s }
    }

    public var title = ""
    public var size3 = 0, size1 = 0
    public var domainMin = SIMD3<Float>(0, 0, 0), domainMax = SIMD3<Float>(1, 1, 1)
    public var range1 = SIMD2<Float>(0, 1)   // input range of the 1D table (LUT_1D_INPUT_RANGE, else DOMAIN_MIN/MAX x)
    public var data3: [Float] = []           // size3³ RGB triples
    public var data1: [Float] = []           // size1 RGB triples

    public init() {}
    public var has3D: Bool { size3 > 0 }
    public var has1D: Bool { size1 > 0 }
    /// What the UI says about it.
    public var summary: String {
        var parts: [String] = []
        if has1D { parts.append("1D \(size1)") }
        if has3D { parts.append("3D \(size3)") }
        return parts.joined(separator: " + ") + (title.isEmpty ? "" : " \"\(title)\"")
    }

    public static func load(_ url: URL) throws -> CubeLUT {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxBytes else { throw Failure("File is too large (\(size / 1_000_000) MB, limit \(maxBytes / 1_000_000) MB).") }
        guard let data = try? Data(contentsOf: url) else { throw Failure("File cannot be read.") }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw Failure("File is not text.") }
        return try parse(text)
    }

    public static func parse(_ text: String) throws -> CubeLUT {
        guard text.utf8.count <= maxBytes else { throw Failure("File is too large.") }
        var lut = CubeLUT()
        var raw: [Float] = []
        var domainSeen = false
        var haveRange1 = false
        var n = 0
        for (i, line) in text.split(whereSeparator: \.isNewline).enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            let w = t.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            let at = "Line \(i + 1): "
            func numbers(_ count: Int) throws -> [Float] {
                guard w.count == count + 1 else { throw Failure(at + "\(w[0]) needs \(count) numbers.") }
                return try w.dropFirst().map { s in
                    guard let v = Double(s), v.isFinite else { throw Failure(at + "'\(s)' is not a number.") }
                    return Float(v)
                }
            }
            switch w[0] {
            case "TITLE":
                lut.title = String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            case "LUT_1D_SIZE":
                guard lut.size1 == 0, raw.isEmpty else { throw Failure(at + "LUT_1D_SIZE twice or after data.") }
                guard w.count == 2, let s = Int(w[1]), (2...maxSize1D).contains(s) else { throw Failure(at + "LUT_1D_SIZE must be 2 to \(maxSize1D).") }
                lut.size1 = s
            case "LUT_3D_SIZE":
                guard lut.size3 == 0, raw.isEmpty else { throw Failure(at + "LUT_3D_SIZE twice or after data.") }
                guard w.count == 2, let s = Int(w[1]), (2...maxSize3D).contains(s) else { throw Failure(at + "LUT_3D_SIZE must be 2 to \(maxSize3D).") }
                lut.size3 = s
            case "DOMAIN_MIN": lut.domainMin = SIMD3(try numbers(3)); domainSeen = true
            case "DOMAIN_MAX": lut.domainMax = SIMD3(try numbers(3)); domainSeen = true
            case "LUT_1D_INPUT_RANGE": lut.range1 = SIMD2(try numbers(2)); haveRange1 = true
            case "LUT_3D_INPUT_RANGE":
                let r = try numbers(2)
                (lut.domainMin, lut.domainMax) = (SIMD3(repeating: r[0]), SIMD3(repeating: r[1])); domainSeen = true
            default:
                if let c = w[0].unicodeScalars.first, CharacterSet.letters.contains(c) || c == "_" { throw Failure(at + "unknown keyword \(w[0]).") }
                guard lut.size1 > 0 || lut.size3 > 0 else { throw Failure(at + "data before LUT_1D_SIZE or LUT_3D_SIZE.") }
                guard w.count == 3 else { throw Failure(at + "expected three numbers.") }
                var v = [Float](repeating: 0, count: 3)
                for k in 0..<3 {
                    guard let d = Double(w[k]), d.isFinite else { throw Failure(at + "'\(w[k])' is not a number.") }
                    v[k] = Float(d)
                }
                raw += v
                n += 1
                if n > lut.size1 + lut.size3 * lut.size3 * lut.size3 { throw Failure("More entries than the declared sizes allow.") }
            }
        }
        guard lut.size1 > 0 || lut.size3 > 0 else { throw Failure("LUT_1D_SIZE or LUT_3D_SIZE is missing.") }
        let want1 = lut.size1, want3 = lut.size3 * lut.size3 * lut.size3
        guard n == want1 + want3 else { throw Failure("Expected \(want1 + want3) entries, found \(n).") }
        // A 1D table with DOMAIN_MIN/MAX and no LUT_1D_INPUT_RANGE takes its input range from the domain (red channel); the table must be monotonic in range.
        if lut.size1 > 0 && !haveRange1 && domainSeen { lut.range1 = SIMD2(lut.domainMin.x, lut.domainMax.x) }
        if lut.size1 > 0 && !(lut.range1.y > lut.range1.x) { throw Failure("1D input range is not valid.") }
        for k in 0..<3 where !(lut.domainMax[k] > lut.domainMin[k]) { throw Failure("DOMAIN_MIN and DOMAIN_MAX are not valid.") }
        lut.data1 = Array(raw[0..<(3 * want1)])
        lut.data3 = Array(raw[(3 * want1)...])
        return lut
    }

    // MARK: CPU evaluation (reference for the shader and for tests)

    /// 1D table, linear interpolation per channel, input clamped to the range.
    public func apply1D(_ v: SIMD3<Float>) -> SIMD3<Float> {
        guard has1D else { return v }
        var out = SIMD3<Float>(0, 0, 0)
        let s = Float(size1 - 1)
        for k in 0..<3 {
            let q = min(max((v[k] - range1.x) / (range1.y - range1.x), 0), 1) * s
            let i = min(Int(q), size1 - 2), f = q - Float(i)
            out[k] = data1[3 * i + k] * (1 - f) + data1[3 * (i + 1) + k] * f
        }
        return out
    }

    private func node(_ r: Int, _ g: Int, _ b: Int) -> SIMD3<Float> {
        let o = 3 * (r + size3 * (g + size3 * b))
        return SIMD3(data3[o], data3[o + 1], data3[o + 2])
    }

    /// Tetrahedral interpolation (the branch table of OpenColorIO Lut3DOpCPU, as in the owner's engine.js `tetra`).
    public func tetrahedral(_ v: SIMD3<Float>) -> SIMD3<Float> {
        guard has3D else { return v }
        let s = Float(size3 - 1)
        var i = [Int](repeating: 0, count: 3), f = SIMD3<Float>(0, 0, 0)
        for k in 0..<3 {
            let q = min(max((v[k] - domainMin[k]) / (domainMax[k] - domainMin[k]), 0), 1) * s
            i[k] = min(Int(q), size3 - 2)
            f[k] = q - Float(i[k])
        }
        func at(_ a: Int, _ b: Int, _ c: Int) -> SIMD3<Float> { node(i[0] + a, i[1] + b, i[2] + c) }
        let c0 = at(0, 0, 0), c7 = at(1, 1, 1)
        func m(_ p: SIMD3<Float>, _ q: SIMD3<Float>, _ a: Float, _ b: Float, _ g: Float) -> SIMD3<Float> {
            c0 + a * (p - c0) + b * (q - p) + g * (c7 - q)
        }
        let (fr, fg, fb) = (f.x, f.y, f.z)
        if fr >= fg {
            if fg >= fb { return m(at(1, 0, 0), at(1, 1, 0), fr, fg, fb) }
            if fr >= fb { return m(at(1, 0, 0), at(1, 0, 1), fr, fb, fg) }
            return m(at(0, 0, 1), at(1, 0, 1), fb, fr, fg)
        }
        if fb >= fg { return m(at(0, 0, 1), at(0, 1, 1), fb, fg, fr) }
        if fb >= fr { return m(at(0, 1, 0), at(0, 1, 1), fg, fb, fr) }
        return m(at(0, 1, 0), at(1, 1, 0), fg, fr, fb)
    }

    /// Trilinear reference, to compare with `tetrahedral` in tests.
    public func trilinear(_ v: SIMD3<Float>) -> SIMD3<Float> {
        guard has3D else { return v }
        let s = Float(size3 - 1)
        var i = [Int](repeating: 0, count: 3), f = SIMD3<Float>(0, 0, 0)
        for k in 0..<3 {
            let q = min(max((v[k] - domainMin[k]) / (domainMax[k] - domainMin[k]), 0), 1) * s
            i[k] = min(Int(q), size3 - 2)
            f[k] = q - Float(i[k])
        }
        func lerp(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
        let x00 = lerp(node(i[0], i[1], i[2]), node(i[0] + 1, i[1], i[2]), f.x)
        let x10 = lerp(node(i[0], i[1] + 1, i[2]), node(i[0] + 1, i[1] + 1, i[2]), f.x)
        let x01 = lerp(node(i[0], i[1], i[2] + 1), node(i[0] + 1, i[1], i[2] + 1), f.x)
        let x11 = lerp(node(i[0], i[1] + 1, i[2] + 1), node(i[0] + 1, i[1] + 1, i[2] + 1), f.x)
        return lerp(lerp(x00, x10, f.y), lerp(x01, x11, f.y), f.z)
    }

    /// What the shader does: the 1D shaper, then the 3D table.
    public func apply(_ v: SIMD3<Float>) -> SIMD3<Float> { tetrahedral(apply1D(v)) }
}
