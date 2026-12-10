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
    /// RGBA, premultiplied; the alpha is coverage (glTF MASK is baked to 0 or 1 at import). Otherwise opaque.
    public let hasAlpha: Bool
    init(_ image: CGImage, hasAlpha: Bool = false) { (self.image, self.hasAlpha) = (image, hasAlpha) }
}

/// A user's own set or prop: GLB/glTF (parsed here), OBJ and USD(Z) (Model I/O). It is a PropInstance whose
/// asset is "file:<absolute path>"; the scene stores the path only. Geometry, base colour
/// factors, vertex colours and base colour textures. A texture that cannot be read leaves grey. PLY is parsed here too.
// ponytail: base colour (with MASK/BLEND alpha as coverage), normal map and emissive factor only; no roughness,
// metallic, occlusion or transmission, no wrap modes (always repeat). KHR_texture_transform is baked into the UVs.
public struct ImportedModel: Sendable {
    public struct Part: Sendable {
        public var albedo: SIMD3<Float>; public var mesh: Mesh; public var texture: ModelTexture?
        public var normal: ModelTexture? = nil       // tangent space, +Y up; needs `texture` (same UVs)
        public var emissive: SIMD3<Float>? = nil     // linear factor times KHR_materials_emissive_strength; nil: not emissive
    }
    public var parts: [Part]          // file units, footprint centred on the origin, lowest point at y = 0
    public var size: SIMD3<Double>    // file units
    public var unitsAreMetres = false // glTF/GLB: metres by spec, so no unit guess (OBJ, PLY, USD: guessed)
    public var proxy: Mesh? = nil     // above `proxyTriangles`: what the shadow passes draw instead
    public var triangles: Int { parts.reduce(0) { $0 + $1.mesh.indices.count / 3 } }

    public struct Failure: LocalizedError {
        public var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    public static let prefix = "file:"
    public static let extensions = ["glb", "gltf", "obj", "usdz", "usd", "usda", "usdc", "ply"]
    static let maxBytes = 1 << 30
    static let maxTriangles = 500_000        // drawn
    static let maxSource = 5_000_000         // in the file; above `maxTriangles` it is decimated
    static let proxyTriangles = 100_000
    static let maxImageBytes = 32 << 20, maxImagePixels = 40_000_000, maxImageSide = 16_384
    static let textureSide = 4096, maxTextures = 32
    static let textureBytes = 256 << 20   // all of a model's textures on the GPU, mipmaps included
    static let grey = SIMD3<Float>(repeating: 0.35)   // assumed, where the file gives no colour
    /// Nits for an emissive factor of 1 (ASSUMED: glTF gives no photometric unit).
    public static let emissiveNits: Float = 100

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
        if isLoading(path) { return nil }
        if let hit = cache.withLock({ $0[path] }), hit.stamp == stamp { return hit.model }
        let model = try? load(URL(filePath: path))
        cache.withLock { $0[path] = (stamp, model) }
        return model
    }

    private static let pending = Mutex<[String: Int]>([:])
    public static func isLoading(_ path: String) -> Bool { pending.withLock { $0[path] != nil } }
    public static var loadingCount: Int { pending.withLock { $0.count } }

    /// Parses and decimates off the calling thread. Until it is done `cached` gives nil for the path.
    public static func preload(_ path: String) -> Task<ImportedModel, any Error> {
        pending.withLock { $0[path, default: 0] += 1 }
        return Task.detached(priority: .userInitiated) {
            defer { pending.withLock { if let n = $0[path] { $0[path] = n > 1 ? n - 1 : nil } } }
            let a = try? FileManager.default.attributesOfItem(atPath: path)
            let stamp = "\(a?[.modificationDate] ?? "") \(a?[.size] ?? "")"
            if let hit = cache.withLock({ $0[path] }), hit.stamp == stamp, let m = hit.model { return m }
            let result = Result { try load(URL(filePath: path)) }
            cache.withLock { $0[path] = (stamp, try? result.get()) }
            return try result.get()
        }
    }

    // MARK: Load

    public static func load(_ url: URL) throws -> ImportedModel {
        let ext = url.pathExtension.lowercased()
        guard extensions.contains(ext) else { throw Failure("Unsupported file type .\(ext). Use GLB, glTF, OBJ, USDZ or PLY.") }
        var build = Builder()
        if ext == "glb" || ext == "gltf" {
            try GLTF.read(url, into: &build)
            var model = try build.finish()
            model.unitsAreMetres = true
            return model
        } else if ext == "ply" {
            try PLY.read(url, into: &build)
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
    static func decode(_ data: Data, alpha: AlphaMode = .opaque) -> ModelTexture? {
        guard data.count <= maxImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?, type == "public.png" || type == "public.jpeg",
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= maxImageSide, h <= maxImageSide, w * h <= maxImagePixels,
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: textureSide,
              ] as CFDictionary) else { return nil }
        return redraw(small, width: small.width, height: small.height, alpha: alpha)
    }

    /// glTF alphaMode. `factor` is baseColorFactor's alpha; MASK compares texture alpha times factor with `cutoff`.
    enum AlphaMode: Hashable {
        case opaque, mask(cutoff: Float, factor: Float), blend(factor: Float)
    }

    /// One known layout whatever the source was; see-through texels land on mid grey.
    static func redraw(_ image: CGImage, width: Int, height: Int, alpha: AlphaMode = .opaque) -> ModelTexture? {
        let keep = alpha != .opaque
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: (keep ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        if !keep {
            context.setFillColor(gray: 0.5, alpha: 1)
            context.fill(all)
        }
        context.interpolationQuality = .high
        context.draw(image, in: all)
        if keep, let base = context.data {
            let row = context.bytesPerRow
            let px = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width {
                    let q = px + y * row + x * 4
                    let a = Float(q[3]) / 255
                    switch alpha {
                    case .mask(let cutoff, let factor):
                        // straight colour back, so the cut edge has no dark fringe; coverage becomes 0 or 1
                        if a * factor >= cutoff {
                            if q[3] > 0 && q[3] < 255 { for k in 0..<3 { q[k] = UInt8(min(255, Int(q[k]) * 255 / Int(q[3]))) } }
                            q[3] = 255
                        } else { (q[0], q[1], q[2], q[3]) = (0, 0, 0, 0) }
                    case .blend(let factor):
                        for k in 0..<4 { q[k] = UInt8(Float(q[k]) * min(max(factor, 0), 1)) }   // premultiplied: all four scale
                    case .opaque: break
                    }
                }
            }
        }
        return context.makeImage().map { ModelTexture($0, hasAlpha: keep) }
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
        let usd = url.pathExtension.lowercased().hasPrefix("usd")
        if usd { asset.loadTextures() }
        var decoded: [ObjectIdentifier: ModelTexture?] = [:]
        func usdTexture(_ material: MDLMaterial?) -> ModelTexture? {
            guard usd, let p = material?.property(with: .baseColor), p.type == .texture, let t = p.textureSamplerValue?.texture else { return nil }
            if let hit = decoded[ObjectIdentifier(t)] { return hit }
            let w = Int(t.dimensions.x), h = Int(t.dimensions.y)
            var out: ModelTexture?
            if w > 0, h > 0, w <= maxImageSide, h <= maxImageSide, w * h <= maxImagePixels,
               let image = t.imageFromTexture()?.takeUnretainedValue() {
                let k = min(1, Double(textureSide) / Double(max(w, h)))
                out = build.keep(redraw(image, width: max(1, Int(Double(w) * k)), height: max(1, Int(Double(h) * k))))
            }
            decoded[ObjectIdentifier(t)] = out
            return out
        }
        // Z-up files (common in USD) are stood up
        let up = asset.upAxis.z > 0.5 ? simd_float4x4(simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])) : matrix_identity_float4x4
        for case let m as MDLMesh in asset.childObjects(of: MDLMesh.self) {
            guard m.vertexCount > 0, m.vertexCount <= 3 * maxSource,
                  let p = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else {
                if m.vertexCount > 3 * maxSource { throw Failure("The model has too many vertices.") }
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
            // OBJ "v x y z r g b": sRGB (ASSUMED), as MeshLab and scanning apps write it
            let colors = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributeColor, as: .float3)
                .map { vectors($0).map { SIMD3(PLY.linear($0.x), PLY.linear($0.y), PLY.linear($0.z)) } }
            // OBJ counts v from the bottom of the image
            let uvs = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributeTextureCoordinate, as: .float2).map { d in
                (0..<m.vertexCount).map {
                    let at = d.dataStart + $0 * d.stride
                    return SIMD2(at.loadUnaligned(as: Float.self), 1 - at.loadUnaligned(fromByteOffset: 4, as: Float.self))
                }
            }
            let world = up * MDLTransform.globalTransform(with: m, atTime: 0)
            for case let s as MDLSubmesh in m.submeshes ?? [] where s.geometryType == .triangles {
                guard s.indexCount <= 3 * maxSource else { throw Failure("The model has more than \(maxSource) triangles.") }
                let map = s.indexBuffer(asIndexType: .uInt32).map()
                let indices = (0..<s.indexCount).map { map.bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
                var albedo = grey
                // Model I/O reports black for "no material", so exact black reads as unknown
                if let c = s.material?.property(with: .baseColor), c.type == .float3, c.float3Value != .zero { albedo = c.float3Value }
                var texture = uvs == nil ? nil : usdTexture(s.material)
                if texture != nil || (colors != nil && albedo == grey) { albedo = SIMD3(repeating: 1) }
                if let own = s.material.flatMap({ mtl[$0.name] }) {
                    texture = uvs == nil ? nil : own.texture
                    // exporters often write Kd 0 0 0 or leave it out beside a map: the map is then used as is
                    if let c = own.color, c != .zero { albedo = c } else if texture != nil { albedo = SIMD3(repeating: 1) }
                }
                try build.add(positions, normals, indices, world, albedo, uvs: uvs, texture: texture, colors: colors)
            }
        }
    }

    /// Collects triangles in world space, one part per colour.
    struct Builder {
        private struct Key: Hashable { var color: SIMD3<Float>; var texture: UUID?; var normal: UUID?; var emissive: SIMD3<Float>? }
        private var parts: [Key: Mesh] = [:]
        private var order: [Key] = []
        private var triangles = 0
        private var textures: [UUID: ModelTexture] = [:]

        /// Decodes while the model is under its texture budget.
        mutating func texture(_ data: () -> Data?, alpha: AlphaMode = .opaque) -> ModelTexture? {
            guard textures.count < maxTextures else { return nil }
            return keep(data().flatMap { decode($0, alpha: alpha) })
        }

        mutating func keep(_ t: ModelTexture?) -> ModelTexture? {
            guard textures.count < maxTextures, let t else { return nil }
            textures[t.id] = t
            return t
        }

        /// `normals` nil or of the wrong length: flat normals are made.
        mutating func add(_ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>]?, _ indices: [UInt32],
                          _ world: simd_float4x4, _ albedo: SIMD3<Float>,
                          uvs: [SIMD2<Float>]? = nil, texture: ModelTexture? = nil, colors: [SIMD3<Float>]? = nil,
                          normal: ModelTexture? = nil, emissive: SIMD3<Float>? = nil) throws {
            let count = indices.count / 3 * 3
            triangles += count / 3
            guard triangles <= maxSource else { throw Failure("The model has more than \(maxSource) triangles.") }
            guard indices.allSatisfy({ $0 < positions.count }) else { throw Failure("The model has an index out of range.") }
            let moved = positions.map { p in let q = world * SIMD4(p, 1); return SIMD3(q.x, q.y, q.z) }
            guard moved.allSatisfy({ simd_reduce_max(simd_abs($0)) < 1e7 }) else { throw Failure("The model has invalid coordinates.") }
            // assumed range: a surface is never perfectly black or white
            // textured parts: the factor multiplies the image, so it also caps the texture's albedo
            let color = albedo.x.isFinite && albedo.y.isFinite && albedo.z.isFinite
                ? simd_clamp(albedo, SIMD3(repeating: 0.02), SIMD3(repeating: 0.9)) : grey
            let usable = uvs?.count == positions.count ? texture : nil
            let emit = emissive.flatMap { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && simd_reduce_max($0) > 0 ? simd_min($0, SIMD3(repeating: 1e4)) : nil }
            let key = Key(color: color, texture: usable?.id, normal: usable == nil ? nil : normal?.id, emissive: emit)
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
            let tint: [SIMD3<Float>]? = colors?.count == positions.count
                ? colors!.map { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite ? simd_clamp($0, .zero, SIMD3(repeating: 1)) : SIMD3(repeating: 1) } : nil
            // a part where only some pieces are coloured: the others are white
            if tint != nil, mesh.colors.count < mesh.positions.count {
                mesh.colors += Array(repeating: SIMD3(repeating: 1), count: mesh.positions.count - mesh.colors.count)
            }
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
                mesh.colors += tint ?? []
            } else {
                for i in stride(from: 0, to: count, by: 3) {
                    let a = moved[Int(indices[i])], b = moved[Int(indices[i + 1])], c = moved[Int(indices[i + 2])]
                    let n = simd_cross(b - a, c - a), l = simd_length(n)
                    mesh.positions += [a, b, c]
                    if !safe.isEmpty { mesh.uvs += (0..<3).map { safe[Int(indices[i + $0])] } }
                    if let tint { mesh.colors += (0..<3).map { tint[Int(indices[i + $0])] } }
                    mesh.normals += Array(repeating: l > 0 ? n / l : SIMD3(0, 1, 0), count: 3)
                    mesh.indices += [0, 1, 2].map { base + UInt32(i + $0) }
                }
            }
            if !mesh.colors.isEmpty, mesh.colors.count < mesh.positions.count {
                mesh.colors += Array(repeating: SIMD3(repeating: 1), count: mesh.positions.count - mesh.colors.count)
            }
            parts[key] = mesh
        }

        /// One common factor, so that all textures fit the GPU budget.
        private func shrinkTextures(_ parts: inout [Part]) {
            let all = Dictionary(parts.flatMap { [$0.texture, $0.normal].compactMap { $0 }.map { ($0.id, $0) } }, uniquingKeysWith: { a, _ in a })
            let bytes = all.values.reduce(0) { $0 + $1.image.width * $1.image.height * 4 * 4 / 3 }
            guard bytes > textureBytes else { return }
            let k = (Double(textureBytes) / Double(bytes)).squareRoot()
            let small = all.mapValues { t in
                redraw(t.image, width: max(1, Int(Double(t.image.width) * k)), height: max(1, Int(Double(t.image.height) * k)),
                       alpha: t.hasAlpha ? .blend(factor: 1) : .opaque)   // already baked: factor 1 keeps coverage
            }
            for i in parts.indices {
                if let t = parts[i].texture { parts[i].texture = small[t.id] ?? nil }
                if let t = parts[i].normal { parts[i].normal = small[t.id] ?? nil }
            }
        }

        func finish() throws -> ImportedModel {
            var out = order.compactMap { k in parts[k].map { Part(albedo: k.color, mesh: $0, texture: k.texture.flatMap { textures[$0] }, normal: k.normal.flatMap { textures[$0] }, emissive: k.emissive) } }.filter { !$0.mesh.indices.isEmpty }
            guard let first = out.first?.mesh.positions.first else { throw Failure("No triangles found. The file may be damaged.") }
            var lo = first, hi = first
            for part in out { for p in part.mesh.positions { lo = simd_min(lo, p); hi = simd_max(hi, p) } }
            guard simd_reduce_max(hi - lo) > 0 else { throw Failure("The model has no size.") }
            let origin = SIMD3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2)
            if triangles > maxTriangles {
                guard !out.contains(where: { $0.texture != nil }) else {
                    throw Failure("The model has \(triangles) triangles with textures (limit \(maxTriangles)): export at a lower detail level.")
                }
                let small = Decimate.cluster(out.map(\.mesh), to: maxTriangles).meshes
                for i in out.indices { out[i].mesh = small[i] }
                out.removeAll { $0.mesh.indices.isEmpty }
                guard !out.isEmpty else { throw Failure("The model could not be simplified. Export at a lower detail level.") }
            }
            for i in out.indices { out[i].mesh.positions = out[i].mesh.positions.map { $0 - origin } }
            shrinkTextures(&out)
            var model = ImportedModel(parts: out, size: SIMD3<Double>(hi - lo))
            if model.triangles > proxyTriangles {
                let all = Decimate.cluster(out.map(\.mesh), to: proxyTriangles).meshes
                var one = Mesh(positions: [], normals: [], indices: [])
                for m in all {
                    let base = UInt32(one.positions.count)
                    one.positions += m.positions; one.normals += m.normals
                    one.indices += m.indices.map { base + $0 }
                }
                model.proxy = one
            }
            return model
        }
    }
}

/// The static-mesh part of glTF 2.0. Everything read from the file is range checked.
private enum GLTF {
    struct File: Decodable {
        struct Buffer: Decodable { var uri: String?; var byteLength: Int }
        struct Present: Decodable {}   // an extension object whose content is not read
        struct ViewExtensions: Decodable { var EXT_meshopt_compression: Present? }
        struct View: Decodable { var buffer: Int; var byteOffset: Int?; var byteLength: Int; var byteStride: Int?; var extensions: ViewExtensions? }
        struct Sparse: Decodable {
            struct Indices: Decodable { var bufferView: Int; var byteOffset: Int?; var componentType: Int }
            struct Values: Decodable { var bufferView: Int; var byteOffset: Int? }
            var count: Int; var indices: Indices; var values: Values
        }
        struct Accessor: Decodable { var bufferView: Int?; var byteOffset: Int?; var componentType: Int; var normalized: Bool?; var count: Int; var type: String; var sparse: Sparse? }
        struct Texture: Decodable { var source: Int? }
        struct Image: Decodable { var uri: String?; var bufferView: Int? }
        struct PrimitiveExtensions: Decodable { var KHR_draco_mesh_compression: Present? }
        struct Primitive: Decodable { var attributes: [String: Int]; var indices: Int?; var material: Int?; var mode: Int?; var extensions: PrimitiveExtensions? }
        struct MeshDef: Decodable { var primitives: [Primitive] }
        struct Node: Decodable { var mesh: Int?; var children: [Int]?; var matrix, translation, rotation, scale: [Float]? }
        struct Scene: Decodable { var nodes: [Int]? }
        struct Material: Decodable {
            struct Transform: Decodable, Equatable { var offset: [Float]?; var rotation: Float?; var scale: [Float]?; var texCoord: Int? }
            struct InfoExtensions: Decodable { var KHR_texture_transform: Transform? }
            struct Info: Decodable { var index: Int; var texCoord: Int?; var extensions: InfoExtensions? }
            struct PBR: Decodable { var baseColorFactor: [Float]?; var baseColorTexture: Info? }
            struct SpecGloss: Decodable { var diffuseFactor: [Float]? }
            struct Strength: Decodable { var emissiveStrength: Float? }
            struct Extensions: Decodable {
                var KHR_materials_pbrSpecularGlossiness: SpecGloss?
                var KHR_materials_emissive_strength: Strength?
            }
            var pbrMetallicRoughness: PBR?
            var normalTexture: Info?
            var emissiveFactor: [Float]?
            var alphaMode: String?
            var alphaCutoff: Float?
            var extensions: Extensions?
        }
        var buffers: [Buffer]?; var bufferViews: [View]?; var accessors: [Accessor]?; var meshes: [MeshDef]?
        var nodes: [Node]?; var scenes: [Scene]?; var scene: Int?; var materials: [Material]?
        var extensionsRequired, extensionsUsed: [String]?; var textures: [Texture]?; var images: [Image]?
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
                chunks[type] = data[(data.startIndex + offset + 8)..<(data.startIndex + offset + 8 + length)]   // a slice: no copy of a big binary chunk
                offset += 8 + length
            }
            guard let j = chunks[0x4E4F_534A] else { throw damaged }
            json = j
            binary = chunks[0x004E_4942]
        }
        let file: File
        do { file = try JSONDecoder().decode(File.self, from: json) } catch { throw damaged }
        // required extensions this reader handles; the rest are refused rather than drawn wrong
        let known: Set = ["KHR_mesh_quantization", "KHR_texture_transform", "KHR_materials_emissive_strength", "KHR_materials_pbrSpecularGlossiness",
                          "KHR_materials_transmission"]
        if let need = file.extensionsRequired?.first(where: { !known.contains($0) }) {
            let how = need.contains("draco") || need.contains("meshopt") || need.contains("compression")
                ? "Export it without mesh compression (Blender: untick Compression; gltf-transform: decompress or `gltf-transform copy`)." : "Export it without that extension."
            throw ImportedModel.Failure("This glTF needs \(need), which is not supported. \(how)")
        }
        // optional compression is refused too: its plain accessors are only a fallback, usually empty
        if file.meshes?.contains(where: { $0.primitives.contains { $0.extensions?.KHR_draco_mesh_compression != nil } }) == true {
            throw ImportedModel.Failure("This glTF is Draco-compressed (KHR_draco_mesh_compression), which is not supported. Export it without mesh compression.")
        }
        if file.bufferViews?.contains(where: { $0.extensions?.EXT_meshopt_compression != nil }) == true {
            throw ImportedModel.Failure("This glTF uses meshopt compression (EXT_meshopt_compression), which is not supported. Export it without mesh compression.")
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

        /// start + length inside `total` bytes, without overflow.
        func region(_ start: Int?, _ more: Int?, _ length: Int, in total: Int) throws -> Int {
            let (at, over) = (start ?? 0).addingReportingOverflow(more ?? 0)
            guard !over, at >= 0, length >= 0, at <= total, length <= total - at else { throw damaged }
            return at
        }

        /// Elements of an accessor, `n` components each. No buffer view: zeros (sparse accessors start from there).
        func elements<T>(_ index: Int, _ n: Int, types: [Int: Int], _ value: (UnsafeRawBufferPointer, Int, Int) -> T) throws -> [T] {
            let a = try at(file.accessors, index)
            guard let size = types[a.componentType], a.count >= 0, a.count <= 3 * ImportedModel.maxSource else { throw damaged }
            let element = size * n
            var out: [T]
            if let v = a.bufferView {
                let view = try at(file.bufferViews, v)
                let bytes = try buffer(view.buffer)
                let stride = view.byteStride ?? element
                let start = try region(view.byteOffset, nil, view.byteLength, in: bytes.count)
                guard stride >= element, stride <= 1024 else { throw damaged }
                let inner = try region(nil, a.byteOffset, 0, in: view.byteLength)
                guard a.count == 0 || (a.count - 1) * stride + element <= view.byteLength - inner else { throw damaged }
                out = bytes.withUnsafeBytes { raw in (0..<a.count).map { value(raw, start + inner + $0 * stride, a.componentType) } }
            } else {
                let zero = [UInt8](repeating: 0, count: max(element, 1))
                out = zero.withUnsafeBytes { raw in (0..<a.count).map { _ in value(raw, 0, a.componentType) } }
            }
            if let s = a.sparse {
                guard s.count >= 0, s.count <= a.count, let width = [5121: 1, 5123: 2, 5125: 4][s.indices.componentType] else { throw damaged }
                let iv = try at(file.bufferViews, s.indices.bufferView), vv = try at(file.bufferViews, s.values.bufferView)
                let ib = try buffer(iv.buffer), vb = try buffer(vv.buffer)
                _ = try region(iv.byteOffset, nil, iv.byteLength, in: ib.count)
                _ = try region(vv.byteOffset, nil, vv.byteLength, in: vb.count)
                let iStart = try region(iv.byteOffset, s.indices.byteOffset, s.count * width, in: ib.count)
                let vStart = try region(vv.byteOffset, s.values.byteOffset, s.count * element, in: vb.count)
                _ = try region(nil, s.indices.byteOffset, s.count * width, in: iv.byteLength)
                _ = try region(nil, s.values.byteOffset, s.count * element, in: vv.byteLength)
                let slots: [Int] = ib.withUnsafeBytes { raw in
                    (0..<s.count).map { k in
                        let o = iStart + k * width
                        return width == 1 ? Int(raw[o]) : width == 2 ? Int(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                            : Int(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))
                    }
                }
                guard slots.allSatisfy({ $0 < a.count }) else { throw damaged }
                vb.withUnsafeBytes { raw in for (k, slot) in slots.enumerated() { out[slot] = value(raw, vStart + k * element, a.componentType) } }
            }
            return out
        }
        let widths = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5126: 4]
        /// One component as a float; integers are divided to -1...1 or 0...1 when the accessor says normalized
        /// (KHR_mesh_quantization: otherwise the integer itself, the node transform scales it back).
        func component(_ raw: UnsafeRawBufferPointer, _ o: Int, _ type: Int, _ normalized: Bool) -> Float {
            switch type {
            case 5120: let v = Float(Int8(bitPattern: raw[o])); return normalized ? max(v / 127, -1) : v
            case 5121: let v = Float(raw[o]); return normalized ? v / 255 : v
            case 5122: let v = Float(raw.loadUnaligned(fromByteOffset: o, as: Int16.self)); return normalized ? max(v / 32767, -1) : v
            case 5123: let v = Float(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self)); return normalized ? v / 65535 : v
            default: return raw.loadUnaligned(fromByteOffset: o, as: Float.self)
            }
        }
        func vectors(_ index: Int) throws -> [SIMD3<Float>] {
            let a = try at(file.accessors, index)
            guard a.type == "VEC3" else { throw damaged }
            let norm = a.normalized == true
            return try elements(index, 3, types: widths) { raw, o, type in
                let w = widths[type] ?? 4
                return SIMD3(component(raw, o, type, norm), component(raw, o + w, type, norm), component(raw, o + 2 * w, type, norm))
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
        struct DecodeKey: Hashable { var source: Int; var mode: ImportedModel.AlphaMode }
        var decoded: [DecodeKey: ModelTexture?] = [:]
        /// KHR_texture_transform: scale, then rotate (counter-clockwise in UV space), then offset.
        func transform(_ uv: SIMD2<Float>, _ t: File.Material.Transform) -> SIMD2<Float> {
            let o = t.offset?.count == 2 ? SIMD2(t.offset![0], t.offset![1]) : .zero
            let k = t.scale?.count == 2 ? SIMD2(t.scale![0], t.scale![1]) : SIMD2(1, 1)
            let r = t.rotation ?? 0, c = cos(r), s = sin(r)
            let m = uv * k
            return SIMD2(c * m.x + s * m.y, -s * m.x + c * m.y) + o
        }

        /// TEXCOORD_n as floats or normalised integers; nil if unreadable.
        func coordinates(_ index: Int) -> [SIMD2<Float>]? {
            guard let a = try? at(file.accessors, index), a.type == "VEC2" else { return nil }
            // core spec: integer UVs are normalized (older files may omit the flag); with KHR_mesh_quantization the flag decides
            let quant = file.extensionsUsed?.contains("KHR_mesh_quantization") == true
            let norm = a.normalized == true || (!quant && (a.componentType == 5121 || a.componentType == 5123))
            return try? elements(index, 2, types: widths) { raw, o, type -> SIMD2<Float> in
                let w = widths[type] ?? 4
                return SIMD2(component(raw, o, type, norm), component(raw, o + w, type, norm))
            }
        }

        /// COLOR_0, already linear: float or normalised integer, 3 or 4 components.
        func vertexColors(_ index: Int) -> [SIMD3<Float>]? {
            guard let type = try? at(file.accessors, index).type, type == "VEC3" || type == "VEC4" else { return nil }
            return try? elements(index, type == "VEC3" ? 3 : 4, types: [5121: 1, 5123: 2, 5126: 4]) { raw, o, kind -> SIMD3<Float> in
                switch kind {
                case 5121: SIMD3(Float(raw[o]), Float(raw[o + 1]), Float(raw[o + 2])) / 255
                case 5123: SIMD3(Float(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self)),
                                 Float(raw.loadUnaligned(fromByteOffset: o + 2, as: UInt16.self)),
                                 Float(raw.loadUnaligned(fromByteOffset: o + 4, as: UInt16.self))) / 65535
                default: SIMD3(raw.loadUnaligned(fromByteOffset: o, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self),
                               raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self))
                }
            }
        }

        func mesh(_ i: Int, _ world: simd_float4x4) throws {
            for p in try at(file.meshes, i).primitives where [4, 5, 6].contains(p.mode ?? 4) {   // triangles, strips and fans
                guard let pos = p.attributes["POSITION"] else { continue }
                let positions = try vectors(pos)
                let normals = try p.attributes["NORMAL"].map(vectors)
                var indices: [UInt32] = try p.indices.map {
                    try elements($0, 1, types: [5121: 1, 5123: 2, 5125: 4]) { raw, o, type in
                        type == 5121 ? UInt32(raw[o]) : type == 5123 ? UInt32(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                            : raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)
                    }
                } ?? (0..<UInt32(positions.count)).map { $0 }
                if p.mode == 5 || p.mode == 6 {
                    let k = indices, fan = p.mode == 6
                    indices = k.count < 3 ? [] : (0..<(k.count - 2)).flatMap { i -> [UInt32] in
                        fan ? [k[0], k[i + 1], k[i + 2]] : i % 2 == 0 ? [k[i], k[i + 1], k[i + 2]] : [k[i + 1], k[i], k[i + 2]]
                    }
                }
                let colors = p.attributes["COLOR_0"].flatMap(vertexColors)
                var albedo = colors == nil ? ImportedModel.grey : SIMD3<Float>(repeating: 1)
                var uvs: [SIMD2<Float>]?, texture: ModelTexture?, normalMap: ModelTexture?, emissive: SIMD3<Float>?
                if let m = p.material {
                    let material = try at(file.materials, m)
                    let pbr = material.pbrMetallicRoughness
                    // KHR_materials_pbrSpecularGlossiness: its diffuse colour is the base colour (no texture)
                    let c = pbr?.baseColorFactor ?? material.extensions?.KHR_materials_pbrSpecularGlossiness?.diffuseFactor ?? [1, 1, 1]
                    let factorAlpha = c.count >= 4 && c[3].isFinite ? min(max(c[3], 0), 1) : 1
                    let mode: ImportedModel.AlphaMode = switch material.alphaMode {
                    case "MASK": .mask(cutoff: material.alphaCutoff.flatMap { $0.isFinite ? $0 : nil } ?? 0.5, factor: factorAlpha)
                    case "BLEND": .blend(factor: factorAlpha)
                    default: .opaque
                    }
                    // MASK without a picture is all or nothing; BLEND without one stays opaque (there is no UV to carry coverage)
                    if case .mask(let cutoff, let factor) = mode, pbr?.baseColorTexture == nil, factor < cutoff { continue }
                    if let info = pbr?.baseColorTexture {
                        let t = info.extensions?.KHR_texture_transform
                        uvs = p.attributes["TEXCOORD_\(t?.texCoord ?? info.texCoord ?? 0)"].flatMap(coordinates)
                        if uvs?.count == positions.count, let source = (try? at(file.textures, info.index))?.source {
                            let key = DecodeKey(source: source, mode: mode)
                            texture = decoded[key] ?? build.texture({ imageData(source) }, alpha: mode)
                            decoded[key] = texture
                            if let t, texture != nil { uvs = uvs.map { $0.map { transform($0, t) } } }
                        }
                        // the normal map shares the UV set and its transform; if it does not, it is left out
                        if texture != nil, let n = material.normalTexture, n.texCoord == info.texCoord,
                           n.extensions?.KHR_texture_transform == t, let source = (try? at(file.textures, n.index))?.source {
                            let key = DecodeKey(source: source, mode: .opaque)
                            normalMap = decoded[key] ?? build.texture { imageData(source) }
                            decoded[key] = normalMap
                        }
                    }
                    // a texture that cannot be used leaves grey, not the bare factor
                    if pbr?.baseColorTexture == nil || texture != nil, c.count >= 3 { albedo = SIMD3(c[0], c[1], c[2]) }
                    if let e = material.emissiveFactor, e.count == 3 {
                        let strength = material.extensions?.KHR_materials_emissive_strength?.emissiveStrength ?? 1
                        emissive = SIMD3(e[0], e[1], e[2]) * (strength.isFinite && strength >= 0 ? strength : 1)
                    }
                }
                try build.add(positions, normals, indices, world, albedo, uvs: uvs, texture: texture, colors: colors, normal: normalMap, emissive: emissive)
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
                    let q = simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3])
                    guard q.length > 0, q.length.isFinite else { throw damaged }
                    local = simd_float4x4(simd_normalize(q))   // not every exporter writes a unit quaternion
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
