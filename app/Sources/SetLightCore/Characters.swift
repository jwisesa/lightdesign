import Foundation
import Synchronization
import simd

/// Textured characters baked by tools_scripts/convert_characters.py (format documented there).
public struct CharacterAsset: Equatable, Sendable, Identifiable {
    public struct Material: Codable, Equatable, Sendable { public var name: String; public var albedo: String; public var normal: String?; public var alpha: Bool; public var skin: Bool? }   // skin nil: by name
    public struct Pose: Codable, Equatable, Sendable {
        public var file: String; public var face: [Double]; public var seatHeight: Double?; public var height: Double
        enum CodingKeys: String, CodingKey { case file, face, seatHeight = "seat_height", height }
        func scaled(_ k: Double) -> Pose { Pose(file: file, face: face.map { $0 * k }, seatHeight: seatHeight.map { $0 * k }, height: height * k) }
    }
    public var id, name, source, license: String
    public var heightM: Double             // standing, as authored
    public var materials: [Material]
    public var poses: [String: Pose]
    public var folder: URL
    public var person: String               // folders sharing it are outfits of one person; default: the id
    public var outfit: String?
    public var skinTone: SkinTone?          // this person's default; the scene's choice wins
    public var fit = 1.0                    // authored mesh -> `heightM`

    /// Picker section, from the Rocketbox id.
    public var group: String {
        id.hasPrefix("Custom_") ? "Custom" : id.contains("_Child_") ? "Children" : id.contains("_Adult_") || id.contains("_Party_") ? "Adults" : "Professions"
    }

    public struct Group: Sendable { public var material: Int; public var mesh: Mesh; public var source: [UInt32] = [] }   // source: file vertex of each

    private struct Manifest: Decodable {
        var id, name, source, license: String
        var heightM: Double
        var materials: [Material]
        var poses: [String: Pose]
        var person, outfit, skinTone: String?
        var standsM: Double?        // custom characters: the height asked for
        enum CodingKeys: String, CodingKey { case id, name, source, license, heightM = "height_m", materials, poses, person, outfit, skinTone = "skin_tone", standsM = "stands_m" }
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
                // MakeHuman's own defaults differ by ethnicity (1.50 m to 1.85 m); start everyone of a sex level.
                // 1.65 m and 1.75 m are ASSUMED casting defaults, not population figures; the inspector sets the real height.
                let level = m.standsM ?? (m.id.hasPrefix("MH_Adult_Female") ? 1.65 : m.id.hasPrefix("MH_Adult_Male") ? 1.75 : m.heightM)
                out.append(CharacterAsset(id: m.id, name: m.name, source: m.source, license: m.license,
                                          heightM: level, materials: m.materials, poses: m.poses.mapValues { $0.scaled(level / m.heightM) }, folder: folder,
                                          // each custom character is its own entry, shown by its name
                                          person: m.id.hasPrefix("Custom_") ? m.id : m.person ?? m.id, outfit: m.id.hasPrefix("Custom_") ? nil : m.outfit,
                                          skinTone: m.skinTone.flatMap { SkinTone(name: $0) }, fit: level / m.heightM))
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
            var source: [UInt32] = []
            mesh.indices = indices.map { i in
                if let j = map[i] { return j }
                let j = UInt32(mesh.positions.count)
                map[i] = j
                source.append(i)
                mesh.positions.append(positions[Int(i)]); mesh.normals.append(normals[Int(i)]); mesh.uvs.append(uvs[Int(i)])
                return j
            }
            groups.append(Group(material: Int(table[2 * g]), mesh: mesh, source: source))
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
    /// ASSUMED limit for a head turn: further looks broken without a skeleton.
    static let maxLookDeg = 45.0

    /// The chosen character, or nil for the mannequin (none chosen, or its files are missing).
    func asset(_ c: Catalog) -> CharacterAsset? {
        characterId.flatMap { id in c.characters.first { $0.id == id } }
    }

    var isSeated: Bool { pose?.hasPrefix("seated") == true }

    /// The pose to draw: the chosen one, or standing / seated when the character has no mesh for it.
    func effectivePose(_ a: CharacterAsset?) -> String {
        let p = pose ?? "standing"
        guard let a, a.poses[p] == nil else { return p }
        return isSeated ? "seated" : "standing"
    }

    /// The pose being blended into, when the character has a mesh for it.
    func nextPose(_ a: CharacterAsset?) -> (name: String, blend: Double)? {
        guard let motion, motion.blend > 0 else { return nil }
        var m = self
        m.pose = motion.next == "standing" ? nil : motion.next
        return (m.effectivePose(a), min(motion.blend, 1))
    }

    /// Height of the underside of the hips above the character's feet, as placed.
    func seatHeight(_ c: Catalog) -> Double {
        let a = asset(c)
        if let h = a?.poses[effectivePose(a)]?.seatHeight { return h * (heightScale ?? 1) }
        return 0.22 * heightM   // mannequin proportion
    }

    /// Where the camera, lights and meter aim.
    func facePoint(_ c: Catalog) -> SIMD3<Double> {
        // mannequin: 0.935 of height is eye/nose level on an 8-head figure, 0.21 lower when seated
        let a = asset(c)
        guard let p = a?.poses[effectivePose(a)] ?? a?.poses["standing"] else {
            return position + SIMD3(0, heightM * (isSeated ? 0.725 : 0.935), 0)
        }
        var f = SIMD3(p.face[0], p.face[1], p.face[2])
        if bend != nil, let a, let bent = bentFace(a, f / a.fit) {   // the skeleton says where the head went
            let q = skeletonPlace(a) * SIMD4(ViewMath.f3(bent), 1)
            return SIMD3(Double(q.x), Double(q.y), Double(q.z))
        }
        if let n = nextPose(a), let q = a?.poses[n.name] { f += (SIMD3(q.face[0], q.face[1], q.face[2]) - f) * n.blend }
        if let turn = lookYawDeg {   // the same neck axis as SceneMeshes.turnHead
            let a = turn * .pi / 180
            f = SIMD3(f.x + 0.10 * sin(a), f.y, f.z - 0.10 + 0.10 * cos(a))
        }
        f *= heightScale ?? 1
        let y = yawDeg * .pi / 180
        return position + SIMD3(f.x * cos(y) + f.z * sin(y), f.y, -f.x * sin(y) + f.z * cos(y))
    }

    /// The face point of the preset, carried along by the bent head. Both in the skeleton's space.
    private func bentFace(_ a: CharacterAsset, _ face: SIMD3<Double>) -> SIMD3<Double>? {
        guard let skin = Skin.load(a), let head = skin.roles["head"],
              let r = SceneMeshes.request(self, a, skin, pose: effectivePose(a), width: Float((heightScale ?? 1) * a.fit * (build ?? 1))),
              let now = skin.joints(r), let was = skin.joints(Skin.Request(from: effectivePose(a), to: effectivePose(a))) else { return nil }
        let p = now.head[head] + now.turn[head].act(was.turn[head].inverse.act(ViewMath.f3(face) - was.head[head]))
        return SIMD3<Double>(p)
    }
}
