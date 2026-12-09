import Foundation
import Synchronization
import simd

/// Textured characters baked by tools_scripts/convert_characters.py (format documented there).
public struct CharacterAsset: Equatable, Sendable, Identifiable {
    public struct Material: Codable, Equatable, Sendable { public var name: String; public var albedo: String; public var normal: String?; public var alpha: Bool; public var skin: Bool? }   // skin nil: by name
    public struct Pose: Codable, Equatable, Sendable {
        public var file: String; public var face: [Double]; public var seatHeight: Double?; public var height: Double
        enum CodingKeys: String, CodingKey { case file, face, seatHeight = "seat_height", height }
    }
    public var id, name, source, license: String
    public var heightM: Double             // standing, as authored
    public var materials: [Material]
    public var poses: [String: Pose]
    public var folder: URL
    public var person: String               // folders sharing it are outfits of one person; default: the id
    public var outfit: String?
    public var skinTone: SkinTone?          // this person's default; the scene's choice wins

    /// Picker section, from the Rocketbox id.
    public var group: String {
        id.contains("_Child_") ? "Children" : id.contains("_Adult_") || id.contains("_Party_") ? "Adults" : "Professions"
    }

    public struct Group: Sendable { public var material: Int; public var mesh: Mesh }

    private struct Manifest: Decodable {
        var id, name, source, license: String
        var heightM: Double
        var materials: [Material]
        var poses: [String: Pose]
        var person, outfit, skinTone: String?
        enum CodingKeys: String, CodingKey { case id, name, source, license, heightM = "height_m", materials, poses, person, outfit, skinTone = "skin_tone" }
    }

    /// Every <dir>/<id>/manifest.json whose files all exist. A missing folder is not an issue: the mannequin is used.
    static func load(dir: URL, _ issues: inout [CatalogIssue]) -> [CharacterAsset] {
        let fm = FileManager.default
        var out: [CharacterAsset] = []
        for name in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() {
            let folder = dir.appending(path: name, directoryHint: .isDirectory)
            guard let data = try? Data(contentsOf: folder.appending(path: "manifest.json")) else { continue }
            do {
                let decoder = JSONDecoder()
                let m = try decoder.decode(Manifest.self, from: data)
                let files = m.materials.flatMap { [$0.albedo, $0.normal].compactMap { $0 } } + m.poses.values.map(\.file)
                guard m.poses["standing"] != nil, m.heightM > 0, m.poses.values.allSatisfy({ $0.face.count == 3 }),
                      files.allSatisfy({ !$0.contains("/") && fm.fileExists(atPath: folder.appending(path: $0).path) }) else {
                    issues.append(CatalogIssue(file: "characters/\(name)", message: "incomplete character, skipped"))
                    continue
                }
                out.append(CharacterAsset(id: m.id, name: m.name, source: m.source, license: m.license,
                                          heightM: m.heightM, materials: m.materials, poses: m.poses, folder: folder,
                                          person: m.person ?? m.id, outfit: m.outfit,
                                          skinTone: m.skinTone.flatMap { SkinTone(name: $0) }))
            } catch {
                issues.append(CatalogIssue(file: "characters/\(name)", message: "bad manifest: \(error)"))
            }
        }
        return out
    }

    private static let cache = Mutex<[URL: [Group]]>([:])

    /// One mesh per material, unscaled. nil if the file is missing or malformed.
    public func groups(pose: String) -> [Group]? {
        guard let p = poses[pose] ?? poses["standing"] else { return nil }
        return Self.groups(at: folder.appending(path: p.file), materials: materials.count)
    }

    /// Cached load of one SLCH mesh file, shared with PropAsset.
    static func groups(at url: URL, materials: Int) -> [Group]? {
        if let hit = cache.withLock({ $0[url] }) { return hit }
        guard let data = try? Data(contentsOf: url), let groups = parse(data),
              groups.allSatisfy({ $0.material < materials }) else { return nil }
        cache.withLock { $0[url] = groups }
        return groups
    }

    static func parse(_ data: Data) -> [Group]? {
        var at = 0
        func read<T: BitwiseCopyable>(_ count: Int, _: T.Type) -> [T]? {
            let size = count * MemoryLayout<T>.stride
            guard count >= 0, size <= data.count - at else { return nil }
            let out = [T](unsafeUninitializedCapacity: count) { buf, n in
                _ = data.copyBytes(to: UnsafeMutableRawBufferPointer(buf), from: data.startIndex + at ..< data.startIndex + at + size)
                n = count
            }
            at += size
            return out
        }
        guard let h = read(4, UInt32.self), h[0] == 0x4843_4C53, h[1] == 1, h[2] < 1_000_000, h[3] < 64,
              let table = read(Int(h[3]) * 2, UInt32.self) else { return nil }
        let n = Int(h[2])
        guard let p = read(n * 3, Float.self), let nr = read(n * 3, Float.self), let uv = read(n * 2, Float.self) else { return nil }
        let positions = (0..<n).map { SIMD3<Float>(p[3 * $0], p[3 * $0 + 1], p[3 * $0 + 2]) }
        let normals = (0..<n).map { SIMD3<Float>(nr[3 * $0], nr[3 * $0 + 1], nr[3 * $0 + 2]) }
        let uvs = (0..<n).map { SIMD2<Float>(uv[2 * $0], uv[2 * $0 + 1]) }
        var groups: [Group] = []
        for g in 0..<Int(h[3]) {
            guard let indices = read(Int(table[2 * g + 1]), UInt32.self), indices.count % 3 == 0,
                  indices.allSatisfy({ $0 < h[2] }) else { return nil }
            // compact to this group's vertices, so shared ones are not gathered or drawn twice
            var map: [UInt32: UInt32] = [:]
            var mesh = Mesh(positions: [], normals: [], indices: [])
            mesh.indices = indices.map { i in
                if let j = map[i] { return j }
                let j = UInt32(mesh.positions.count)
                map[i] = j
                mesh.positions.append(positions[Int(i)]); mesh.normals.append(normals[Int(i)]); mesh.uvs.append(uvs[Int(i)])
                return j
            }
            groups.append(Group(material: Int(table[2 * g]), mesh: mesh))
        }
        return at == data.count ? groups : nil
    }
}

public extension Catalog {
    /// One entry per person, each with its outfits, in folder order.
    var people: [[CharacterAsset]] {
        var order: [String] = []
        let by = Dictionary(grouping: characters, by: \.person)
        for a in characters where !order.contains(a.person) { order.append(a.person) }
        return order.compactMap { by[$0] }
    }
}

public extension Mannequin {
    /// The chosen character, or nil for the mannequin (none chosen, or its files are missing).
    func asset(_ c: Catalog) -> CharacterAsset? {
        characterId.flatMap { id in c.characters.first { $0.id == id } }
    }

    /// Where the camera, lights and meter aim.
    func facePoint(_ c: Catalog) -> SIMD3<Double> {
        // mannequin: 0.935 of height is eye/nose level on an 8-head figure
        guard let a = asset(c), let p = a.poses[pose ?? "standing"] ?? a.poses["standing"] else {
            return position + SIMD3(0, heightM * 0.935, 0)
        }
        let f = SIMD3(p.face[0], p.face[1], p.face[2]) * (heightScale ?? 1)
        let y = yawDeg * .pi / 180
        return position + SIMD3(f.x * cos(y) + f.z * sin(y), f.y, -f.x * sin(y) + f.z * cos(y))
    }
}
