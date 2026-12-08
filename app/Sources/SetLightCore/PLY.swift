import Foundation
import simd

/// PLY meshes: ASCII and binary little endian. Everything read from the file is range checked.
enum PLY {
    private struct Property { var name: String; var type: Kind; var count: Kind? }   // count: a list
    private struct Element { var name: String; var count: Int; var properties: [Property] }
    private enum Kind: Int {
        case i8, u8, i16, u16, i32, u32, f32, f64
        init?(_ s: Substring) {
            switch s {
            case "char", "int8": self = .i8
            case "uchar", "uint8": self = .u8
            case "short", "int16": self = .i16
            case "ushort", "uint16": self = .u16
            case "int", "int32": self = .i32
            case "uint", "uint32": self = .u32
            case "float", "float32": self = .f32
            case "double", "float64": self = .f64
            default: return nil
            }
        }
        var size: Int { [1, 1, 2, 2, 4, 4, 4, 8][rawValue] }
    }

    static let pointCloud = "This PLY is a point cloud. Export a mesh (GLB, OBJ, USDZ or PLY mesh)."
    private static let damaged = ImportedModel.Failure("The PLY file is damaged.")

    /// sRGB 0...1 to linear. Float colours are taken as sRGB too (ASSUMED).
    static func linear(_ v: Float) -> Float {
        let c = v.isFinite ? min(max(v, 0), 1) : 0
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func read(_ url: URL, into build: inout ImportedModel.Builder) throws {
        let data = try ImportedModel.read(url)
        guard data.starts(with: Data("ply".utf8)),
              let end = data.prefix(1 << 16).range(of: Data("end_header".utf8)),
              let newline = data[end.upperBound...].firstIndex(of: 10) else { throw damaged }
        var elements: [Element] = []
        var binary: Bool?
        for line in String(decoding: data[..<end.lowerBound], as: UTF8.self).split(whereSeparator: \.isNewline) {
            let w = line.split(whereSeparator: \.isWhitespace)
            switch w.first {
            case "format" where w.count > 1:
                if w[1] == "ascii" { binary = false } else if w[1] == "binary_little_endian" { binary = true }
                else { throw ImportedModel.Failure("Big-endian PLY is not supported. Export ASCII or little endian.") }
            case "element" where w.count == 3:
                guard let n = Int(w[2]), n >= 0, n <= 3 * ImportedModel.maxSource, elements.count < 16 else {
                    throw ImportedModel.Failure("The PLY has too many elements (limit \(ImportedModel.maxSource) triangles).")
                }
                elements.append(Element(name: String(w[1]), count: n, properties: []))
            case "property":
                guard !elements.isEmpty, elements[elements.count - 1].properties.count < 128 else { throw damaged }
                if w.count == 5, w[1] == "list", let c = Kind(w[2]), let t = Kind(w[3]) {
                    elements[elements.count - 1].properties.append(Property(name: String(w[4]), type: t, count: c))
                } else if w.count == 3, let t = Kind(w[1]) {
                    elements[elements.count - 1].properties.append(Property(name: String(w[2]), type: t, count: nil))
                } else { throw damaged }
            default: break
            }
        }
        guard let binary else { throw damaged }
        guard elements.contains(where: { $0.name == "face" && $0.count > 0 }) else { throw ImportedModel.Failure(pointCloud) }

        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], colors: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        try data[(newline + 1)...].withUnsafeBytes { raw in
            var at = 0
            var token = [CChar](repeating: 0, count: 64)
            func next(_ k: Kind) throws -> Double {
                if binary {
                    guard at <= raw.count - k.size else { throw damaged }
                    defer { at += k.size }
                    switch k {
                    case .i8: return Double(raw.loadUnaligned(fromByteOffset: at, as: Int8.self))
                    case .u8: return Double(raw[at])
                    case .i16: return Double(raw.loadUnaligned(fromByteOffset: at, as: Int16.self))
                    case .u16: return Double(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))
                    case .i32: return Double(raw.loadUnaligned(fromByteOffset: at, as: Int32.self))
                    case .u32: return Double(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
                    case .f32: return Double(raw.loadUnaligned(fromByteOffset: at, as: Float.self))
                    case .f64: return raw.loadUnaligned(fromByteOffset: at, as: Double.self)
                    }
                }
                while at < raw.count, raw[at] <= 32 { at += 1 }
                var n = 0
                while at < raw.count, raw[at] > 32, n < 63 { token[n] = CChar(bitPattern: raw[at]); n += 1; at += 1 }
                token[n] = 0
                guard n > 0 else { throw damaged }
                return token.withUnsafeBufferPointer { strtod($0.baseAddress!, nil) }
            }
            for e in elements {
                let names = e.properties.map { $0.count == nil ? $0.name : "" }
                func slot(_ n: String) -> Int? { names.firstIndex(of: n) }
                let isVertex = e.name == "vertex", isFace = e.name == "face"
                let xyz = ["x", "y", "z"].compactMap(slot), nxyz = ["nx", "ny", "nz"].compactMap(slot)
                let rgb = ["red", "green", "blue"].compactMap(slot)
                if isVertex {
                    guard xyz.count == 3 else { throw damaged }
                    // the file cannot hold more records than bytes: never reserve on the header's word alone
                    positions.reserveCapacity(min(e.count, raw.count / 3))
                }
                var values = [Double](repeating: 0, count: e.properties.count)
                if e.properties.isEmpty { continue }
                for _ in 0..<e.count {
                    for (i, p) in e.properties.enumerated() {
                        guard let countType = p.count else { values[i] = try next(p.type); continue }
                        let c = try next(countType)
                        guard c >= 0, c <= 255 else { throw damaged }
                        let wanted = isFace && (p.name == "vertex_indices" || p.name == "vertex_index")
                        var first: UInt32 = 0, last: UInt32 = 0
                        for k in 0..<Int(c) {
                            let v = try next(p.type)
                            guard wanted else { continue }
                            guard v >= 0, v < Double(UInt32.max) else { throw damaged }
                            if k == 0 { first = UInt32(v) } else if k >= 2 { indices += [first, last, UInt32(v)] }   // a fan
                            last = UInt32(v)
                        }
                        guard indices.count <= 3 * ImportedModel.maxSource else {
                            throw ImportedModel.Failure("The model has more than \(ImportedModel.maxSource) triangles.")
                        }
                    }
                    guard isVertex else { continue }
                    positions.append(SIMD3(Float(values[xyz[0]]), Float(values[xyz[1]]), Float(values[xyz[2]])))
                    if nxyz.count == 3 { normals.append(SIMD3(Float(values[nxyz[0]]), Float(values[nxyz[1]]), Float(values[nxyz[2]]))) }
                    if rgb.count == 3 {
                        let c = rgb.map { i -> Float in
                            let t = e.properties[i].type
                            return linear(Float(values[i] / (t == .u8 ? 255 : t == .u16 ? 65535 : 1)))
                        }
                        colors.append(SIMD3(c[0], c[1], c[2]))
                    }
                }
            }
        }
        guard !indices.isEmpty else { throw ImportedModel.Failure(pointCloud) }
        try build.add(positions, normals.isEmpty ? nil : normals, indices, matrix_identity_float4x4,
                      colors.isEmpty ? ImportedModel.grey : SIMD3(repeating: 1), colors: colors.isEmpty ? nil : colors)
    }
}
