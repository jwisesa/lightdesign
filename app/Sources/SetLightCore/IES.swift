import Foundation
import simd

/// IES LM-63 photometric web (1986, 1991, 1995, 2002 files).
///
/// Orientation convention (the same one the lighting shaders use):
///   axis  = the beam axis (the direction the fixture points; photometric nadir for type C, forward for types A and B)
///   up    = world +Y, or +Z when the axis is within 8 degrees of vertical (the same frame as panels and shadow cameras)
///   right = normalize(cross(axis, up)): to the right of someone standing behind the fixture, looking along the beam
/// Type C: gamma (vertical angle) is measured from the axis; C = atan2(dot(w, up), dot(w, right)), so C0 points right,
///   C90 points up, C180 left, C270 down, counter-clockwise as seen from behind the fixture.
/// Types B and A: H and V are measured from the axis; positive H is to the right (B: rotation about up, V = elevation
///   in that plane; A: rotation about right, H = angle in that plane). ASSUMED from common implementations: no real type A/B
///   file was available to check which way the sign of H goes.
/// Rotating the fixture (yaw, tilt) rotates the whole pattern, since the frame is built from the axis.
public struct IESProfile: Sendable, Equatable {
    public enum PhotometricType: Int, Sendable { case c = 1, b = 2, a = 3 }
    public enum Symmetry: Sendable, Equatable { case axial, quadrant, bilateral0to180, bilateral90to270, full, other }

    /// Resampled web: `width` azimuths (2 degrees apart, wrapping) by `height` polar angles (1 degree, 0...180), relative to `peak`.
    public static let width = 180, height = 181

    public var name: String
    public var type: PhotometricType
    public var symmetry: Symmetry
    public var peakCd: Float          // largest tabulated candela x multiplier x ballast x photometric factor
    public var lumens: Float?         // as written in the file; nil for absolute photometry (-1). Informational
    public var beamDeg: Float         // full angle where I >= 50% of peak (mean over azimuth)
    public var fieldDeg: Float        // same at 10%
    public var axisymmetric: Bool     // every azimuth equal: the shader skips the azimuth work
    public var grid: [Float]          // row j = polar angle j degrees, column i = azimuth 2i degrees; 0...1
    public var notes: [String]
    public var id: UInt64             // content hash, for texture caching

    public enum ParseError: Error, Equatable { case noTilt, truncated, invalid(String) }

    // MARK: parsing

    public init(parsing text: String, name: String = "IES") throws {
        let lines = text.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let tiltAt = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("TILT") }) else { throw ParseError.noTilt }
        var notes: [String] = []
        let head = lines.first?.uppercased() ?? ""
        notes.append(head.contains("2002") ? "LM-63-2002" : head.contains("1995") ? "LM-63-1995" : head.contains("IESNA91") || head.contains("1991") ? "LM-63-1991" : "LM-63-1986 (no version line)")
        let cursor = tiltAt + 1
        func numbers(from start: Int) -> [Double] {
            lines[start...].joined(separator: " ").split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" }).compactMap { Double($0) }
        }
        var tokens = numbers(from: cursor)
        let tilt = lines[tiltAt].split(separator: "=", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        if tilt == "INCLUDE" {   // lamp-to-luminaire geometry, pair count, angles, factors: parsed past, not applied
            guard tokens.count >= 2, tokens[1] >= 0, tokens.count >= 2 + Int(tokens[1]) * 2 else { throw ParseError.truncated }
            tokens.removeFirst(2 + Int(tokens[1]) * 2)
            notes.append("TILT=INCLUDE ignored (only matters for tilting lamps)")
        } else if tilt != "NONE" {
            notes.append("TILT=\(tilt) file not available: treated as NONE")
        }
        guard tokens.count >= 13 else { throw ParseError.truncated }
        let nLamps = tokens[0], lumens = tokens[1], mult = tokens[2]
        let nV = Int(tokens[3]), nH = Int(tokens[4]), typeRaw = Int(tokens[5]), units = Int(tokens[6])
        let ballast = tokens[10], factor = tokens[11]
        _ = (nLamps, units)   // units only describe the luminous opening, which this app does not use
        guard let type = PhotometricType(rawValue: typeRaw) else { throw ParseError.invalid("photometric type \(typeRaw)") }
        guard nV >= 1, nH >= 1, nV <= 2000, nH <= 2000 else { throw ParseError.invalid("angle counts \(nV) x \(nH)") }
        guard tokens.count >= 13 + nV + nH + nV * nH else { throw ParseError.truncated }
        let vAngles = Array(tokens[13..<13 + nV]), hAngles = Array(tokens[13 + nV..<13 + nV + nH])
        let table = Array(tokens[13 + nV + nH..<13 + nV + nH + nV * nH])
        guard vAngles == vAngles.sorted(), hAngles == hAngles.sorted() else { throw ParseError.invalid("angles not ascending") }
        guard table.allSatisfy({ $0 >= 0 && $0.isFinite }) else { throw ParseError.invalid("negative candela") }
        let scale = (mult > 0 ? mult : 1) * (ballast > 0 ? ballast : 1) * (factor > 0 ? factor : 1)
        let rawPeak = table.max() ?? 0
        guard rawPeak > 0 else { throw ParseError.invalid("all candela values are zero") }
        let web = Web(type: type, v: vAngles, h: hAngles, cd: table)
        var grid = [Float](repeating: 0, count: Self.width * Self.height)
        for j in 0..<Self.height {
            let theta = Double(j) * .pi / 180
            for i in 0..<Self.width {
                let phi = Double(i) * 2 * .pi / 180
                let d = SIMD3(sin(theta) * cos(phi), sin(theta) * sin(phi), cos(theta))
                grid[j * Self.width + i] = Float(web.candela(towards: d) / rawPeak)
            }
        }
        self.name = name
        self.type = type
        self.symmetry = Self.symmetry(h: hAngles, type: type)
        self.peakCd = Float(rawPeak * scale)
        self.lumens = lumens > 0 ? Float(lumens) : nil
        self.grid = grid
        self.notes = notes
        self.axisymmetric = Self.isAxisymmetric(grid)
        (self.beamDeg, self.fieldDeg) = Self.angles(grid)
        var h = Hasher64(); for x in table { h.add(x) }; for x in vAngles + hAngles { h.add(x) }; h.add(scale); h.add(Double(typeRaw))
        self.id = h.value
    }

    private static func symmetry(h: [Double], type: PhotometricType) -> Symmetry {
        guard h.count > 1 else { return .axial }
        let lo = h.first!, hi = h.last!
        if type == .c {
            if lo == 0 && hi == 90 { return .quadrant }
            if lo == 0 && hi == 180 { return .bilateral0to180 }
            if lo == 90 && hi == 270 { return .bilateral90to270 }
            if lo == 0 && hi == 360 { return .full }
            return .other
        }
        return (lo == -90 && hi == 90) ? .full : .other
    }

    private static func isAxisymmetric(_ g: [Float]) -> Bool {
        for j in 0..<height {
            let row = g[j * width..<(j + 1) * width]
            if (row.max() ?? 0) - (row.min() ?? 0) > 1e-3 { return false }
        }
        return true
    }

    private static func angles(_ g: [Float]) -> (Float, Float) {
        func full(_ level: Float) -> Float {
            var sum: Float = 0
            for i in 0..<width {
                var last = 0
                for j in 0..<height where g[j * width + i] >= level { last = j }
                sum += Float(last)
            }
            return 2 * sum / Float(width)
        }
        return (full(0.5), full(0.1))
    }

    // MARK: sampling

    /// I(w) / peak for a unit direction from the light, given its frame. The CPU twin of the shader's lookup.
    public func relative(towards w: SIMD3<Float>, axis: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) -> Float {
        let z = simd_dot(w, axis)
        let theta = acos(min(1, max(-1, z))) * 180 / .pi
        var phi: Float = 0
        if !axisymmetric {
            phi = atan2(simd_dot(w, up), simd_dot(w, right)) * 180 / .pi
            if phi < 0 { phi += 360 }
        }
        return sample(theta: theta, phi: phi)
    }

    /// Bilinear, wrapping in azimuth, clamped in polar angle, with texel centres as the GPU sampler places them.
    public func sample(theta: Float, phi: Float) -> Float {
        let fy = min(max(theta, 0), Float(Self.height - 1))
        let j0 = Int(fy), j1 = min(j0 + 1, Self.height - 1), ty = fy - Float(j0)
        let fx = phi / 2
        let i0 = Int(floor(fx)), tx = fx - floor(fx)
        let a = ((i0 % Self.width) + Self.width) % Self.width, b = (a + 1) % Self.width
        func g(_ j: Int, _ i: Int) -> Float { grid[j * Self.width + i] }
        let top = g(j0, a) * (1 - tx) + g(j0, b) * tx, bottom = g(j1, a) * (1 - tx) + g(j1, b) * tx
        return top * (1 - ty) + bottom * ty
    }

    /// The light's frame, as the shaders and shadow cameras build it.
    public static func frame(axis: SIMD3<Float>) -> (right: SIMD3<Float>, up: SIMD3<Float>) {
        let a = simd_normalize(axis)
        let up: SIMD3<Float> = abs(a.y) > 0.99 ? [0, 0, 1] : [0, 1, 0]
        let r = simd_normalize(simd_cross(a, up))
        return (r, simd_cross(r, a))
    }

    // MARK: the tabulated web

    struct Web {
        var type: PhotometricType; var v: [Double]; var h: [Double]; var cd: [Double]

        /// `d` in (right, up, axis) coordinates.
        func candela(towards d: SIMD3<Double>) -> Double {
            let deg = 180 / Double.pi
            switch type {
            case .c:
                let gamma = acos(min(1, max(-1, d.z))) * deg
                var c = atan2(d.y, d.x) * deg
                if c < 0 { c += 360 }
                guard let cc = foldC(c), let g = inRange(gamma, v) else { return 0 }
                return bilinear(cc, g)
            case .b, .a:
                guard d.z > 0 else { return 0 }
                var hh: Double, vv: Double
                if type == .b { hh = atan2(d.x, d.z) * deg; vv = asin(min(1, max(-1, d.y))) * deg }
                else { hh = asin(min(1, max(-1, d.x))) * deg; vv = atan2(d.y, d.z) * deg }
                if h.count == 1 { hh = h[0] } else if h.first! >= 0 { hh = abs(hh) } else if h.last! <= 0 { hh = -abs(hh) }
                if v.count > 1 { if v.first! >= 0 { vv = abs(vv) } else if v.last! <= 0 { vv = -abs(vv) } } else { vv = v[0] }
                guard let hc = inRange(hh, h), let vc = inRange(vv, v) else { return 0 }
                return bilinear(hc, vc)
            }
        }

        func inRange(_ a: Double, _ axis: [Double]) -> Double? {
            guard let lo = axis.first, let hi = axis.last else { return nil }
            if axis.count == 1 { return lo }
            return a >= lo - 1e-6 && a <= hi + 1e-6 ? min(max(a, lo), hi) : nil
        }

        /// Maps an azimuth in 0..<360 into the stored range using the table's symmetry; nil = outside what the file covers.
        func foldC(_ c: Double) -> Double? {
            guard h.count > 1, let lo = h.first, let hi = h.last else { return h.first ?? 0 }
            if lo == 0 && hi == 90 { var x = c; if x > 180 { x = 360 - x }; if x > 90 { x = 180 - x }; return x }
            if lo == 0 && hi == 180 { return c > 180 ? 360 - c : c }
            if lo == 90 && hi == 270 { return c < 90 ? 180 - c : (c > 270 ? 540 - c : c) }
            // 0...360 and odd ranges: used as written, zero where the file has no data
            return c >= lo && c <= hi ? c : nil
        }

        func bilinear(_ hv: Double, _ vv: Double) -> Double {
            func locate(_ axis: [Double], _ x: Double) -> (Int, Int, Double) {
                if axis.count == 1 { return (0, 0, 0) }
                var i = 0
                while i < axis.count - 2 && x > axis[i + 1] { i += 1 }
                let span = axis[i + 1] - axis[i]
                return (i, i + 1, span > 0 ? min(max((x - axis[i]) / span, 0), 1) : 0)
            }
            let (h0, h1, th) = locate(h, hv), (v0, v1, tv) = locate(v, vv)
            func at(_ hi: Int, _ vi: Int) -> Double { cd[hi * v.count + vi] }
            let a = at(h0, v0) * (1 - tv) + at(h0, v1) * tv, b = at(h1, v0) * (1 - tv) + at(h1, v1) * tv
            return a * (1 - th) + b * th
        }
    }
}

private struct Hasher64 {
    var value: UInt64 = 0xcbf29ce484222325
    mutating func add(_ d: Double) { for b in withUnsafeBytes(of: d.bitPattern.littleEndian, Array.init) { value = (value ^ UInt64(b)) &* 0x100000001b3 } }
}

/// Parsed profiles by file text, so a scene with the same file on eight lights parses once.
public enum IESCache {
    nonisolated(unsafe) private static var store: [Int: IESProfile?] = [:]
    private static let lock = NSLock()
    public static func profile(_ text: String, name: String) -> IESProfile? {
        lock.lock(); defer { lock.unlock() }
        var h = Hasher(); h.combine(text); h.combine(name)
        let key = h.finalize()
        if let hit = store[key] { return hit }
        let p = try? IESProfile(parsing: text, name: name)
        store[key] = .some(p)
        return p
    }
}
