import CoreGraphics
import Foundation
import ImageIO
import ModelIO
import Synchronization
import simd

/// A decoded base colour image: sRGB, opaque, at most `ImportedModel.textureSide` pixels a side.
public final class ModelTexture: Sendable {
    public let id = UUID()
    public let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// A user's own set or prop: GLB/glTF (parsed here), OBJ and USD(Z) (Model I/O). It is a PropInstance whose
/// asset is "file:<absolute path>"; the scene stores the path only. Geometry, base colour
/// factors and (GLB/glTF, OBJ+MTL) base colour textures. A texture that cannot be read leaves grey.
// ponytail: opaque base colour only (no alpha, normal or roughness maps, no USD textures, no texture
// transforms or wrap modes: always repeat); synchronous load on the main thread.
public struct ImportedModel: Sendable {
    public struct Part: Sendable { public var albedo: SIMD3<Float>; public var mesh: Mesh; public var texture: ModelTexture? }
    public var parts: [Part]          // file units, footprint centred on the origin, lowest point at y = 0
    public var size: SIMD3<Double>    // file units
    public var triangles: Int { parts.reduce(0) { $0 + $1.mesh.indices.count / 3 } }

    public struct Failure: LocalizedError {
        public var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    public static let prefix = "file:"
    public static let extensions = ["glb", "gltf", "obj", "usdz", "usd", "usda", "usdc"]
    static let maxBytes = 200 << 20
    static let maxTriangles = 300_000
    static let maxImageBytes = 32 << 20, maxImagePixels = 40_000_000, maxImageSide = 16_384
    static let textureSide = 1024, maxTextures = 32   // at most about 180 MB on the GPU
    static let grey = SIMD3<Float>(repeating: 0.35)   // assumed, where the file gives no colour

    public static func path(_ asset: String) -> String? { asset.hasPrefix(prefix) ? String(asset.dropFirst(prefix.count)) : nil }

    /// Metres per file unit, guessed from the largest extent: over 2000 millimetres, over 20 centimetres, else metres.
    public static func guessScale(_ size: SIMD3<Double>) -> Double {
        let e = size.max()
        return e > 2000 ? 0.001 : e > 20 ? 0.01 : 1
    }

    // MARK: Cache

    private static let cache = Mutex<[String: (stamp: String, model: ImportedModel?)]>([:])

    /// nil when the file is missing or unreadable. Read once per file version.
    public static func cached(_ path: String) -> ImportedModel? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let stamp = "\(a[.modificationDate] ?? "") \(a[.size] ?? "")"
        if let hit = cache.withLock({ $0[path] }), hit.stamp == stamp { return hit.model }
        let model = try? load(URL(filePath: path))
        cache.withLock { $0[path] = (stamp, model) }
        return model
    }

    // MARK: Load

    public static func load(_ url: URL) throws -> ImportedModel {
        let ext = url.pathExtension.lowercased()
        guard extensions.contains(ext) else { throw Failure("Unsupported file type .\(ext). Use GLB, glTF, OBJ or USDZ.") }
        var build = Builder()
        if ext == "glb" || ext == "gltf" {
            try GLTF.read(url, into: &build)
        } else {
            _ = try read(url)   // size and regular-file check
            try modelIO(url, into: &build)
        }
        return try build.finish()
    }

    /// A regular file within the size limit.
    static func read(_ url: URL) throws -> Data {
        let v = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard v.isRegularFile == true else { throw Failure("\(url.lastPathComponent) is not a file.") }
        guard (v.fileSize ?? .max) <= maxBytes else { throw Failure("\(url.lastPathComponent) is over \(maxBytes >> 20) MB.") }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// PNG or JPEG only, size checked from the header before any pixel is decoded, then scaled down. nil if unusable.
    static func decode(_ data: Data) -> ModelTexture? {
        guard data.count <= maxImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?, type == "public.png" || type == "public.jpeg",
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= maxImageSide, h <= maxImageSide, w * h <= maxImagePixels,
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: textureSide,
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: small.width, height: small.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // one known layout whatever the file was; see-through texels land on mid grey
        let all = CGRect(x: 0, y: 0, width: small.width, height: small.height)
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(all)
        context.draw(small, in: all)
        return context.makeImage().map(ModelTexture.init)
    }

    /// A file named by the model: relative, inside the model's folder.
    static func sibling(_ name: String, of url: URL) -> URL? {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains(":"), !name.split(separator: "/").contains("..") else { return nil }
        return url.deletingLastPathComponent().appending(path: name)
    }

    /// Kd and map_Kd per material of an OBJ's MTL files, read here so paths are checked.
    private static func materials(obj url: URL, into build: inout Builder) -> [String: (color: SIMD3<Float>?, texture: ModelTexture?)] {
        func lines(_ file: URL) -> [(key: String, value: String)] {
            guard let data = try? read(file) else { return [] }
            return data.split(whereSeparator: { $0 == 10 || $0 == 13 }).compactMap { raw in
                // only the keywords that matter, so a huge OBJ is not turned into strings
                let line = raw.drop { $0 == 32 || $0 == 9 }
                guard let first = line.first, "mnK".utf8.contains(first), line.count < 4096 else { return nil }
                let words = String(decoding: line, as: UTF8.self).split(maxSplits: 1, whereSeparator: \.isWhitespace)
                return words.count == 2 ? (String(words[0]), words[1].trimmingCharacters(in: .whitespaces)) : nil
            }
        }
        var out: [String: (color: SIMD3<Float>?, texture: ModelTexture?)] = [:]
        var loaded: [URL: ModelTexture?] = [:]
        for library in lines(url).filter({ $0.key == "mtllib" }).prefix(8) {
            guard let file = sibling(library.value, of: url) else { continue }
            var name: String?
            for (key, value) in lines(file) {
                if key == "newmtl" {
                    name = value
                    out[value] = (nil, nil)
                } else if let name, key == "Kd" {
                    let c = value.split(whereSeparator: \.isWhitespace).compactMap { Float($0) }
                    if c.count >= 3 { out[name]?.color = SIMD3(c[0], c[1], c[2]) }
                } else if let name, key == "map_Kd" {
                    // options come first ("-s 1 1 1 wood.png"): then the file is the last word
                    let path = value.hasPrefix("-") ? String(value.split(whereSeparator: \.isWhitespace).last ?? "") : value
                    guard let image = sibling(path.replacingOccurrences(of: "\\", with: "/"), of: file) else { continue }
                    let texture = loaded[image] ?? build.texture { try? read(image) }
                    loaded[image] = texture
                    out[name]?.texture = texture
                }
            }
        }
        return out
    }

    private static func modelIO(_ url: URL, into build: inout Builder) throws {
        let mtl = url.pathExtension.lowercased() == "obj" ? materials(obj: url, into: &build) : [:]
        let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil, preserveTopology: false, error: nil)
        // Z-up files (common in USD) are stood up
        let up = asset.upAxis.z > 0.5 ? simd_float4x4(simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])) : matrix_identity_float4x4
        for case let m as MDLMesh in asset.childObjects(of: MDLMesh.self) {
            guard m.vertexCount > 0, m.vertexCount <= 3 * maxTriangles,
                  let p = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else {
                if m.vertexCount > 3 * maxTriangles { throw Failure("The model has too many vertices.") }
                continue
            }
            let n = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal, as: .float3)
            func vectors(_ d: MDLVertexAttributeData) -> [SIMD3<Float>] {
                (0..<m.vertexCount).map {
                    let at = d.dataStart + $0 * d.stride
                    return SIMD3(at.loadUnaligned(as: Float.self), at.loadUnaligned(fromByteOffset: 4, as: Float.self),
                                 at.loadUnaligned(fromByteOffset: 8, as: Float.self))
                }
            }
            let positions = vectors(p), normals = n.map(vectors)
            // OBJ counts v from the bottom of the image
            let uvs = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributeTextureCoordinate, as: .float2).map { d in
                (0..<m.vertexCount).map {
                    let at = d.dataStart + $0 * d.stride
                    return SIMD2(at.loadUnaligned(as: Float.self), 1 - at.loadUnaligned(fromByteOffset: 4, as: Float.self))
                }
            }
            let world = up * MDLTransform.globalTransform(with: m, atTime: 0)
            for case let s as MDLSubmesh in m.submeshes ?? [] where s.geometryType == .triangles {
                guard s.indexCount <= 3 * maxTriangles else { throw Failure("The model has more than \(maxTriangles) triangles.") }
                let map = s.indexBuffer(asIndexType: .uInt32).map()
                let indices = (0..<s.indexCount).map { map.bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
                var albedo = grey
                // Model I/O reports black for "no material", so exact black reads as unknown
                if let c = s.material?.property(with: .baseColor), c.type == .float3, c.float3Value != .zero { albedo = c.float3Value }
                var texture: ModelTexture?
                if let own = s.material.flatMap({ mtl[$0.name] }) {
                    texture = uvs == nil ? nil : own.texture
                    // exporters often write Kd 0 0 0 or leave it out beside a map: the map is then used as is
                    if let c = own.color, c != .zero { albedo = c } else if texture != nil { albedo = SIMD3(repeating: 1) }
                }
                try build.add(positions, normals, indices, world, albedo, uvs: uvs, texture: texture)
            }
        }
    }

    /// Collects triangles in world space, one part per colour.
    struct Builder {
        private struct Key: Hashable { var color: SIMD3<Float>; var texture: UUID? }
        private var parts: [Key: Mesh] = [:]
        private var order: [Key] = []
        private var triangles = 0
        private var textures: [UUID: ModelTexture] = [:]

        /// Decodes while the model is under its texture budget.
        mutating func texture(_ data: () -> Data?) -> ModelTexture? {
            guard textures.count < maxTextures, let t = data().flatMap(decode) else { return nil }
            textures[t.id] = t
            return t
        }

        /// `normals` nil or of the wrong length: flat normals are made.
        mutating func add(_ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>]?, _ indices: [UInt32],
                          _ world: simd_float4x4, _ albedo: SIMD3<Float>,
                          uvs: [SIMD2<Float>]? = nil, texture: ModelTexture? = nil) throws {
            let count = indices.count / 3 * 3
            triangles += count / 3
            guard triangles <= maxTriangles else { throw Failure("The model has more than \(maxTriangles) triangles.") }
            guard indices.allSatisfy({ $0 < positions.count }) else { throw Failure("The model has an index out of range.") }
            let moved = positions.map { p in let q = world * SIMD4(p, 1); return SIMD3(q.x, q.y, q.z) }
            guard moved.allSatisfy({ simd_reduce_max(simd_abs($0)) < 1e7 }) else { throw Failure("The model has invalid coordinates.") }
            // assumed range: a surface is never perfectly black or white
            // textured parts: the factor multiplies the image, so it also caps the texture's albedo
            let color = albedo.x.isFinite && albedo.y.isFinite && albedo.z.isFinite
                ? simd_clamp(albedo, SIMD3(repeating: 0.02), SIMD3(repeating: 0.9)) : grey
            let usable = uvs?.count == positions.count ? texture : nil
            let key = Key(color: color, texture: usable?.id)
            let safe: [SIMD2<Float>] = usable == nil ? [] : uvs!.map { $0.x.isFinite && $0.y.isFinite && abs($0.x) < 1e4 && abs($0.y) < 1e4 ? $0 : .zero }
            var mesh: Mesh
            if let m = parts[key] {
                mesh = m
                parts[key] = nil   // so appending does not copy
            } else {
                mesh = Mesh(positions: [], normals: [], indices: [])
                order.append(key)
            }
            let base = UInt32(mesh.positions.count)
            if let normals, normals.count == positions.count {
                let r = simd_float3x3(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z),
                                      SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                                      SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
                let turn = abs(r.determinant) > 1e-20 ? r.inverse.transpose : r
                mesh.positions += moved
                mesh.normals += normals.map {
                    let n = turn * $0, l = simd_length(n)
                    return l > 0 && l.isFinite ? n / l : SIMD3(0, 1, 0)
                }
                mesh.indices += indices.prefix(count).map { base + $0 }
                mesh.uvs += safe
            } else {
                for i in stride(from: 0, to: count, by: 3) {
                    let a = moved[Int(indices[i])], b = moved[Int(indices[i + 1])], c = moved[Int(indices[i + 2])]
                    let n = simd_cross(b - a, c - a), l = simd_length(n)
                    mesh.positions += [a, b, c]
                    if !safe.isEmpty { mesh.uvs += (0..<3).map { safe[Int(indices[i + $0])] } }
                    mesh.normals += Array(repeating: l > 0 ? n / l : SIMD3(0, 1, 0), count: 3)
                    mesh.indices += [0, 1, 2].map { base + UInt32(i + $0) }
                }
            }
            parts[key] = mesh
        }

        func finish() throws -> ImportedModel {
            var out = order.compactMap { k in parts[k].map { Part(albedo: k.color, mesh: $0, texture: k.texture.flatMap { textures[$0] }) } }.filter { !$0.mesh.indices.isEmpty }
            guard let first = out.first?.mesh.positions.first else { throw Failure("No triangles found. The file may be damaged.") }
            var lo = first, hi = first
            for part in out { for p in part.mesh.positions { lo = simd_min(lo, p); hi = simd_max(hi, p) } }
            guard simd_reduce_max(hi - lo) > 0 else { throw Failure("The model has no size.") }
            let origin = SIMD3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2)
            for i in out.indices { out[i].mesh.positions = out[i].mesh.positions.map { $0 - origin } }
            return ImportedModel(parts: out, size: SIMD3<Double>(hi - lo))
        }
    }
}

/// The static-mesh part of glTF 2.0. Everything read from the file is range checked.
private enum GLTF {
    struct File: Decodable {
        struct Buffer: Decodable { var uri: String?; var byteLength: Int }
        struct View: Decodable { var buffer: Int; var byteOffset: Int?; var byteLength: Int; var byteStride: Int? }
        struct Accessor: Decodable { var bufferView: Int?; var byteOffset: Int?; var componentType: Int; var count: Int; var type: String }
        struct Texture: Decodable { var source: Int? }
        struct Image: Decodable { var uri: String?; var bufferView: Int? }
        struct Primitive: Decodable { var attributes: [String: Int]; var indices: Int?; var material: Int?; var mode: Int? }
        struct MeshDef: Decodable { var primitives: [Primitive] }
        struct Node: Decodable { var mesh: Int?; var children: [Int]?; var matrix, translation, rotation, scale: [Float]? }
        struct Scene: Decodable { var nodes: [Int]? }
        struct Material: Decodable {
            struct Info: Decodable { var index: Int; var texCoord: Int? }
            struct PBR: Decodable { var baseColorFactor: [Float]?; var baseColorTexture: Info? }
            var pbrMetallicRoughness: PBR?
        }
        var buffers: [Buffer]?; var bufferViews: [View]?; var accessors: [Accessor]?; var meshes: [MeshDef]?
        var nodes: [Node]?; var scenes: [Scene]?; var scene: Int?; var materials: [Material]?
        var extensionsRequired: [String]?; var textures: [Texture]?; var images: [Image]?
    }

    private static let damaged = ImportedModel.Failure("The glTF file is damaged.")

    private static func at<T>(_ list: [T]?, _ i: Int) throws -> T {
        guard let list, list.indices.contains(i) else { throw damaged }
        return list[i]
    }

    static func read(_ url: URL, into build: inout ImportedModel.Builder) throws {
        let data = try ImportedModel.read(url)
        var json = data, binary: Data?
        if url.pathExtension.lowercased() == "glb" {
            func word(_ at: Int) throws -> Int {
                guard at >= 0, at <= data.count - 4 else { throw damaged }
                return data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
            }
            guard try word(0) == 0x4654_6C67, try word(4) == 2 else { throw ImportedModel.Failure("Not a glTF 2 binary file.") }
            var offset = 12
            var chunks: [Int: Data] = [:]
            while offset <= data.count - 8 {
                let length = try word(offset), type = try word(offset + 4)
                guard length <= data.count - offset - 8 else { throw damaged }
                chunks[type] = Data(data.dropFirst(offset + 8).prefix(length))
                offset += 8 + length
            }
            guard let j = chunks[0x4E4F_534A] else { throw damaged }
            json = j
            binary = chunks[0x004E_4942]
        }
        let file: File
        do { file = try JSONDecoder().decode(File.self, from: json) } catch { throw damaged }
        if let need = file.extensionsRequired?.first(where: { $0.contains("compression") || $0.contains("quantization") }) {
            throw ImportedModel.Failure("This glTF needs \(need), which is not supported. Export it uncompressed.")
        }

        var loaded: [Int: Data] = [:]
        var external = 0
        func buffer(_ i: Int) throws -> Data {
            if let d = loaded[i] { return d }
            let b = try at(file.buffers, i)
            let d: Data
            if let uri = b.uri {
                if uri.hasPrefix("data:") {
                    guard let comma = uri.firstIndex(of: ","), let bytes = Data(base64Encoded: String(uri[uri.index(after: comma)...])) else { throw damaged }
                    d = bytes
                } else {
                    // only files beside the model
                    guard let file = uri.removingPercentEncoding.flatMap({ ImportedModel.sibling($0, of: url) }) else { throw damaged }
                    d = try ImportedModel.read(file)
                    external += d.count
                    guard external <= ImportedModel.maxBytes else { throw ImportedModel.Failure("The model's buffers are too large.") }
                }
            } else {
                guard i == 0, let binary else { throw damaged }
                d = binary
            }
            loaded[i] = d
            return d
        }

        /// Elements of an accessor, `n` components each.
        func elements<T>(_ index: Int, _ n: Int, types: [Int: Int], _ value: (UnsafeRawBufferPointer, Int, Int) -> T) throws -> [T] {
            let a = try at(file.accessors, index)
            guard let size = types[a.componentType], let v = a.bufferView else { throw damaged }
            let view = try at(file.bufferViews, v)
            let bytes = try buffer(view.buffer)
            let element = size * n, stride = view.byteStride ?? element
            let start = view.byteOffset ?? 0, inner = a.byteOffset ?? 0
            guard a.count >= 0, a.count <= 3 * ImportedModel.maxTriangles, start >= 0, start <= bytes.count,
                  view.byteLength >= 0, view.byteLength <= bytes.count - start, stride >= element, stride <= 1024,
                  inner >= 0, inner <= view.byteLength,
                  a.count == 0 || (a.count - 1) * stride + element <= view.byteLength - inner else { throw damaged }
            return bytes.withUnsafeBytes { raw in (0..<a.count).map { value(raw, start + inner + $0 * stride, a.componentType) } }
        }
        func vectors(_ index: Int) throws -> [SIMD3<Float>] {
            guard try at(file.accessors, index).type == "VEC3" else { throw damaged }
            return try elements(index, 3, types: [5126: 4]) { raw, o, _ in
                SIMD3(raw.loadUnaligned(fromByteOffset: o, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self),
                      raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self))
            }
        }

        /// The bytes of an image: a buffer view, a data URI or a file beside the model. nil if anything is off.
        func imageData(_ i: Int) -> Data? {
            guard let image = try? at(file.images, i) else { return nil }
            if let v = image.bufferView {
                guard let view = try? at(file.bufferViews, v), let bytes = try? buffer(view.buffer) else { return nil }
                let start = view.byteOffset ?? 0
                guard start >= 0, start <= bytes.count, view.byteLength >= 0, view.byteLength <= bytes.count - start,
                      view.byteLength <= ImportedModel.maxImageBytes else { return nil }
                return Data(bytes.dropFirst(start).prefix(view.byteLength))
            }
            guard let uri = image.uri else { return nil }
            if uri.hasPrefix("data:") {
                guard uri.utf8.count <= ImportedModel.maxImageBytes * 2, let comma = uri.firstIndex(of: ",") else { return nil }
                return Data(base64Encoded: String(uri[uri.index(after: comma)...]))
            }
            guard let path = uri.removingPercentEncoding.flatMap({ ImportedModel.sibling($0, of: url) }) else { return nil }
            return try? ImportedModel.read(path)
        }
        var decoded: [Int: ModelTexture?] = [:]

        /// TEXCOORD_n as floats or normalised integers; nil if unreadable.
        func coordinates(_ index: Int) -> [SIMD2<Float>]? {
            guard (try? at(file.accessors, index).type) == "VEC2" else { return nil }
            return try? elements(index, 2, types: [5121: 1, 5123: 2, 5126: 4]) { raw, o, type -> SIMD2<Float> in
                switch type {
                case 5121: SIMD2(Float(raw[o]), Float(raw[o + 1])) / 255
                case 5123: SIMD2(Float(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self)),
                                 Float(raw.loadUnaligned(fromByteOffset: o + 2, as: UInt16.self))) / 65535
                default: SIMD2(raw.loadUnaligned(fromByteOffset: o, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self))
                }
            }
        }

        func mesh(_ i: Int, _ world: simd_float4x4) throws {
            for p in try at(file.meshes, i).primitives where p.mode ?? 4 == 4 {   // triangle lists only
                guard let pos = p.attributes["POSITION"] else { continue }
                let positions = try vectors(pos)
                let normals = try p.attributes["NORMAL"].map(vectors)
                let indices: [UInt32] = try p.indices.map {
                    try elements($0, 1, types: [5121: 1, 5123: 2, 5125: 4]) { raw, o, type in
                        type == 5121 ? UInt32(raw[o]) : type == 5123 ? UInt32(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                            : raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)
                    }
                } ?? (0..<UInt32(positions.count)).map { $0 }
                var albedo = ImportedModel.grey
                var uvs: [SIMD2<Float>]?, texture: ModelTexture?
                if let m = p.material {
                    let pbr = try at(file.materials, m).pbrMetallicRoughness
                    let c = pbr?.baseColorFactor ?? [1, 1, 1]
                    if let info = pbr?.baseColorTexture {
                        uvs = p.attributes["TEXCOORD_\(info.texCoord ?? 0)"].flatMap(coordinates)
                        if uvs?.count == positions.count, let source = (try? at(file.textures, info.index))?.source {
                            texture = decoded[source] ?? build.texture { imageData(source) }
                            decoded[source] = texture
                        }
                    }
                    // a texture that cannot be used leaves grey, not the bare factor
                    if pbr?.baseColorTexture == nil || texture != nil, c.count >= 3 { albedo = SIMD3(c[0], c[1], c[2]) }
                }
                try build.add(positions, normals, indices, world, albedo, uvs: uvs, texture: texture)
            }
        }

        var seen: Set<Int> = []   // a node has one parent: this also stops cycles
        func node(_ i: Int, _ parent: simd_float4x4, depth: Int) throws {
            guard depth < 128, seen.insert(i).inserted else { throw damaged }
            let n = try at(file.nodes, i)
            var local = matrix_identity_float4x4
            if let m = n.matrix {
                guard m.count == 16 else { throw damaged }
                local = simd_float4x4(columns: (SIMD4(m[0..<4]), SIMD4(m[4..<8]), SIMD4(m[8..<12]), SIMD4(m[12..<16])))
            } else {
                if let r = n.rotation {
                    guard r.count == 4 else { throw damaged }
                    local = simd_float4x4(simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3]))
                }
                if let s = n.scale {
                    guard s.count == 3 else { throw damaged }
                    local = local * simd_float4x4(diagonal: SIMD4(s[0], s[1], s[2], 1))
                }
                if let t = n.translation {
                    guard t.count == 3 else { throw damaged }
                    local.columns.3 = SIMD4(t[0], t[1], t[2], 1)
                }
            }
            let world = parent * local
            if let m = n.mesh { try mesh(m, world) }
            for child in n.children ?? [] { try node(child, world, depth: depth + 1) }
        }

        if let scenes = file.scenes, !scenes.isEmpty {
            for root in try at(scenes, file.scene ?? 0).nodes ?? [] { try node(root, matrix_identity_float4x4, depth: 0) }
        } else {
            for i in (file.meshes ?? []).indices { try mesh(i, matrix_identity_float4x4) }
        }
    }
}
