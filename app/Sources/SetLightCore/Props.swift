import Foundation
import simd

/// A piece of furniture in the scene. It stands on the floor, so position.y stays 0.
public struct PropInstance: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID(); public var asset: String
    public var position: SIMD3<Double>; public var yawDeg: Double
    public var scale: Double?   // imported models: metres per file unit; nil = 1
    public var locked: Bool?    // click selects, drag orbits; nil = movable
    public var backdrop: Backdrop?   // for "image:" assets
    // alignment of imported scans; all nil = as the file reads
    public var upAxis: String?       // which axis of the file points up: "+y" "+z" "-z" "+x" "-x" "-y"
    public var align: [Double]?      // unit quaternion x y z w, applied after the up axis
    public var lift: Double?         // metres, added after the lowest point is put on the floor
    public init(id: UUID = UUID(), asset: String, position: SIMD3<Double>, yawDeg: Double = 0, scale: Double? = nil) {
        (self.id, self.asset, self.position, self.yawDeg, self.scale) = (id, asset, position, yawDeg, scale)
    }
    public static let scaleRange = 1e-5...1e3
    public static let upAxes = ["+y", "+z", "-z", "+x", "-x", "-y"]
    /// Turns the model as read into the upright, levelled one. nil when there is nothing to turn.
    public var rotation: simd_quatd? {
        let up: simd_quatd? = switch upAxis {
        case "+z": simd_quatd(angle: -.pi / 2, axis: [1, 0, 0])
        case "-z": simd_quatd(angle: .pi / 2, axis: [1, 0, 0])
        case "+x": simd_quatd(angle: .pi / 2, axis: [0, 0, 1])
        case "-x": simd_quatd(angle: -.pi / 2, axis: [0, 0, 1])
        case "-y": simd_quatd(angle: .pi, axis: [1, 0, 0])
        default: nil
        }
        guard let a = align, a.count == 4 else { return up }
        let q = simd_quatd(ix: a[0], iy: a[1], iz: a[2], r: a[3])
        return up.map { q * $0 } ?? q
    }
    public var isImport: Bool { ImportedModel.path(asset) != nil }
}

/// One entry of data/gear.json: apple boxes, sandbags, track. Placed as a prop whose asset is "gear:<id>".
public struct GearItem: Decodable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Decodable, Sendable { case applebox, sandbag, track, dolly, tripod, ladder }
    public var id, name: String
    public var kind: Kind
    public var sizeM: [Double]                 // w, h, d
    public var weightKg: Double?
    public var sourceUrl, accessed, note: String?
    public var status: String                  // datasheet, third_party, assumed
    public var size: SIMD3<Double> {
        sizeM.count == 3 && sizeM.allSatisfy({ $0 > 0 && $0 < 20 }) ? SIMD3(sizeM[0], sizeM[1], sizeM[2]) : SIMD3(repeating: 0.5)
    }
    public var statusLabel: String { status.replacingOccurrences(of: "_", with: " ").uppercased() }
    public static let prefix = "gear:"
    public var asset: String { Self.prefix + id }
}

public extension PropInstance {
    var isGear: Bool { asset.hasPrefix(GearItem.prefix) }
}

/// Open ground under a sun and a uniform sky. All defaults are ASSUMED clear-day values, not measurements.
public struct Outdoor: Codable, Equatable, Sendable {
    public var sunAzimuthDeg = 45.0     // 0 = from +z (behind the default camera), positive toward +x
    public var sunElevationDeg = 45.0
    public var sunLux = 80_000.0        // on a surface facing the sun
    public var skyLux = 12_000.0        // sky alone on level ground
    public static let sunCct = 5500.0, skyCct = 7500.0   // assumed
    public var cctSun, cctSky: Double?  // set only from `SunSetting`; nil = the constants
    public init() {}

    /// Unit vector from the ground toward the sun.
    public var toSun: SIMD3<Double> {
        let a = sunAzimuthDeg * .pi / 180, e = sunElevationDeg * .pi / 180
        return SIMD3(sin(a) * cos(e), sin(e), cos(a) * cos(e))
    }
    /// Sky fill on a surface with unit normal `n`, lux. Nothing blocks the sky (assumed).
    public func skyFill(_ n: SIMD3<Double>) -> Double { skyLux * (1 + n.y) / 2 }
}

/// An opening in a wall. wall: index into `Room.wallList`, in a plain room 0 -x, 1 +x, 2 -z, 3 +z.
/// centerM: along the wall from its middle, toward its `b` end (+z or +x).
public struct Window: Codable, Equatable, Sendable {
    public var wall: Int; public var centerM, sillM, widthM, heightM: Double
    public var door: Bool?   // a closed door: drawn on the wall, lets no light in
    public var passage: Bool?   // an open doorway: cut through the wall
    public init(wall: Int, centerM: Double, sillM: Double, widthM: Double, heightM: Double) {
        (self.wall, self.centerM, self.sillM, self.widthM, self.heightM) = (wall, centerM, sillM, widthM, heightM)
    }
}

public struct LocationPreset: Codable, Equatable, Sendable, Identifiable {
    public struct Item: Codable, Equatable, Sendable {
        public var asset, name: String; public var position: [Double]; public var yawDeg: Double; public var fallbackBoxM: [Double]
        public var liftM: Double?   // height above the floor, for ceiling, wall and tabletop items
    }
    public var id, name, note: String
    public var iso, tStop: Double?   // assumed exposure for the preset's daylight
    public var room: Room; public var windows: [Window]; public var props: [Item]
    public var sun: SunSetting?
    public struct Seat: Codable, Equatable, Sendable { public var position: [Double]; public var yawDeg: Double }
    public var seat: Seat?           // the actor is seated here; position is x, y, z (y < 0 sinks the feet)
    public var actor: [Double]?      // x, z: where the actor stands, when the room centre is taken
    // A set saved whole (`SceneDocument.savedSet`): `room` is then used as it is, and `props` is empty.
    public var pieces: [PropInstance]?
    public var names: [String: String]?
    public var environment: SkyEnvironment?

    init(id: String, name: String, note: String, room: Room, windows: [Window], props: [Item], actor: [Double]? = nil) {
        (self.id, self.name, self.note, self.room, self.windows, self.props, self.actor) = (id, name, note, room, windows, props, actor)
    }
}

/// Furniture baked by tools_scripts/convert_props.py: data/props/<id>/.
public struct PropAsset: Equatable, Sendable, Identifiable {
    public var id, name, source, license, licenseUrl: String
    public var bboxM: SIMD3<Double>
    public var materials: [CharacterAsset.Material]
    public var folder: URL
    public var category: String?

    private struct Manifest: Decodable {
        var id, name, source, license, licenseUrl: String
        var bboxM: [Double]
        var materials: [CharacterAsset.Material]
        var category: String?
        enum CodingKeys: String, CodingKey { case id, name, source, license, licenseUrl = "license_url", bboxM = "bbox_m", materials, category }
    }

    /// Every complete <dir>/<id>/. A missing folder is not an issue: the fallback box is used.
    static func load(dir: URL, _ issues: inout [CatalogIssue]) -> [PropAsset] {
        let fm = FileManager.default
        var out: [PropAsset] = []
        for name in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() {
            let folder = dir.appending(path: name, directoryHint: .isDirectory)
            guard let data = try? Data(contentsOf: folder.appending(path: "manifest.json")) else { continue }
            do {
                let m = try JSONDecoder().decode(Manifest.self, from: data)
                let files = m.materials.flatMap { [$0.albedo, $0.normal].compactMap { $0 } } + ["standing.mesh"]
                guard m.bboxM.count == 3, m.bboxM.allSatisfy({ $0 > 0 && $0 < 20 }),
                      files.allSatisfy({ !$0.contains("/") && fm.fileExists(atPath: folder.appending(path: $0).path) }) else {
                    issues.append(CatalogIssue(file: "props/\(name)", message: "incomplete prop, fallback box used"))
                    continue
                }
                out.append(PropAsset(id: m.id, name: m.name, source: m.source, license: m.license, licenseUrl: m.licenseUrl,
                                     bboxM: SIMD3(m.bboxM[0], m.bboxM[1], m.bboxM[2]), materials: m.materials, folder: folder, category: m.category))
            } catch {
                issues.append(CatalogIssue(file: "props/\(name)", message: "bad manifest: \(error)"))
            }
        }
        return out
    }

    /// One mesh per material. nil if the file is missing or malformed.
    public func groups() -> [CharacterAsset.Group]? {
        CharacterAsset.groups(at: folder.appending(path: "standing.mesh"), materials: materials.count)
    }
}

public extension Catalog {
    private func presetItem(_ asset: String) -> LocationPreset.Item? {
        locations.lazy.flatMap(\.props).first { $0.asset == asset }
    }
    func prop(_ asset: String) -> PropAsset? { props.first { $0.id == asset } ?? scans.first { $0.id == asset } }
    /// nil for anything but a known "gear:<id>".
    func gearItem(_ asset: String) -> GearItem? {
        asset.hasPrefix(GearItem.prefix) ? gear.first { $0.asset == asset } : nil
    }
    func propName(_ asset: String) -> String {
        if let path = ImportedModel.path(asset) ?? Backdrop.path(asset) { return URL(filePath: path).deletingPathExtension().lastPathComponent }
        if let g = gearItem(asset) { return g.name }
        return prop(asset)?.name ?? presetItem(asset)?.name ?? asset
    }
    /// As placed: an imported model is scaled; a missing one is the plain 0.5 m cube.
    func propSize(_ p: PropInstance) -> SIMD3<Double> {
        if let b = p.backdrop { return SIMD3(b.widthM, b.heightM, 0.02) }
        guard let path = ImportedModel.path(p.asset), let m = ImportedModel.cached(path) else { return propSize(p.asset) }
        let size = p.rotation.map { let b = m.bounds(turned: $0, path: path); return b.max - b.min } ?? m.size
        return simd_max(size * (p.scale ?? 1), SIMD3(repeating: 0.01))
    }
    /// Width, height, depth: the baked mesh, else the preset's fallback box, else a 0.5 m cube.
    func propSize(_ asset: String) -> SIMD3<Double> {
        if let g = gearItem(asset) { return g.size }
        if let a = prop(asset) { return a.bboxM }
        guard let b = presetItem(asset)?.fallbackBoxM, b.count == 3, b.allSatisfy({ $0 > 0 }) else { return SIMD3(repeating: 0.5) }
        return SIMD3(b[0], b[1], b[2])
    }
    /// Everything that can be inserted, downloaded or not.
    var propIds: [String] {
        Set(props.map(\.id) + locations.flatMap { $0.props.map(\.asset) } + gear.map(\.asset)).sorted { propName($0) < propName($1) }
    }

    /// Catalog section of a prop id.
    func propCategory(_ asset: String) -> String {
        if asset.hasPrefix("box:") { return "Built-in box" }
        guard let a = prop(asset) else { return "Not downloaded (box)" }
        return a.category ?? "Other"
    }

    /// The `lift` after Page Up or Down: between the floor and the ceiling. nil on the floor.
    /// An imported scan is only moved: its lift is an alignment and may be negative.
    func raised(_ p: PropInstance, by dy: Double, in room: Room) -> Double? {
        let v = (p.lift ?? 0) + dy
        if p.isImport { return v }
        let top = max(0, room.height - propSize(p).y)
        let held = min(max(v, 0), top)
        return held < 1e-9 ? nil : held
    }

    /// On the floor, with the turned bounding box inside the room.
    func clamped(_ p: PropInstance, in room: Room) -> SIMD3<Double> {
        // a backdrop may stand outside a window
        if p.backdrop != nil { return SIMD3(min(max(p.position.x, -100), 100), 0, min(max(p.position.z, -100), 100)) }
        let size = propSize(p), a = p.yawDeg * .pi / 180
        let x = (abs(cos(a)) * size.x + abs(sin(a)) * size.z) / 2, z = (abs(sin(a)) * size.x + abs(cos(a)) * size.z) / 2
        let half = room.boundsSize / 2, mid = room.boundsCentre
        let mx = max(0, half.x - x), mz = max(0, half.y - z)
        // an imported set may be bigger than the room: that axis stays free, or it could not be moved
        let free = p.isImport
        return SIMD3(free && x >= half.x ? p.position.x : min(max(p.position.x, mid.x - mx), mid.x + mx), 0,
                     free && z >= half.y ? p.position.z : min(max(p.position.z, mid.y - mz), mid.y + mz))
    }
}

public extension SceneDocument {
    var visibleProps: [PropInstance] { (props ?? []).filter { !isHidden(.prop($0.id)) } }

    func prop(_ id: UUID) -> PropInstance? { props?.first { $0.id == id } }

    mutating func updateProp(_ id: UUID, _ change: (inout PropInstance) -> Void) {
        guard let i = props?.firstIndex(where: { $0.id == id }) else { return }
        change(&props![i])
    }

    /// Replaces the room and furniture; camera (but for its ISO), lights and character stay.
    /// The camera and lights outside the new walls or ceiling are pulled inside and re-aimed at the face.
    mutating func apply(_ l: LocationPreset) {
        for p in props ?? [] { forget(.prop(p.id)) }
        // leaving full sun: its stopped-down iris would leave a room black
        if room.outdoor != nil { camera.tStop = 2.8 }
        for w in room.wallList { forget(.wall(w.id)) }
        room = l.room
        room.windows = l.windows.isEmpty ? nil : l.windows
        if l.pieces == nil { room.skyLuminance = room.panes.isEmpty ? nil : Photometry.skyLuminance }
        props = l.props.compactMap {
            guard $0.position.count == 2 else { return nil }
            var p = PropInstance(asset: $0.asset, position: SIMD3($0.position[0], 0, $0.position[1]), yawDeg: $0.yawDeg)
            p.lift = $0.liftM
            return p
        }
        if let pieces = l.pieces {
            (props, environment) = (pieces, l.environment)
            if let own = l.names { names = (names ?? [:]).merging(own) { $1 } }
        }
        (location, sun) = (l.id, l.sun)
        (preset, setup) = (nil, nil)
        if let iso = l.iso { camera.iso = iso }
        if let t = l.tStop { camera.tStop = t }
        // the furniture is replaced: nobody stays on a removed seat
        for (s, m) in cast where m.seatProp != nil { standUp(s) }
        if character.position.y < 0 { character.position.y = 0 }   // leaving a sunk seat
        if let a = l.actor, a.count == 2 { character.position = SIMD3(a[0], 0, a[1]) }
        if let s = l.seat, s.position.count == 3 {
            character.position = SIMD3(s.position[0], s.position[1], s.position[2])
            (character.yawDeg, character.pose) = (s.yawDeg, "seated")
        }
        keepInside()
    }

    /// Swaps the walls and their openings for a template's. Finishes, ceiling and furniture stay. False when the room or a wall is locked.
    mutating func apply(_ t: RoomTemplate) -> Bool {
        guard editRoom({ r in
            r.clearWalls()
            (r.walls, r.windows) = (t.walls, t.openings.isEmpty ? nil : t.openings)
            (r.floorFinish, r.floorFinishes) = (r.floorFinish ?? r.floorFinishes?.first?.finish, nil)
            r.matchSize()
            return true
        }) else { return false }
        if !room.floorAreas.isEmpty { keepInside() }   // a camera shoots a flat from outside
        return true
    }

    private mutating func keepInside() {
        let margin = 0.2   // assumed clearance for a light head or the camera
        let half = room.boundsSize / 2, mid = room.boundsCentre
        let x = max(0, half.x - margin), z = max(0, half.y - margin), top = max(0, room.height - margin)
        // eye level of the mannequin proportion: near enough for characters, which need the catalog
        let who = subjectCharacter
        let face = who.position + SIMD3(0, who.heightM * (who.isSeated ? 0.72 : 0.935), 0)
        func inside(_ p: SIMD3<Double>) -> SIMD3<Double> { SIMD3(min(max(p.x, mid.x - x), mid.x + x), min(p.y, top), min(max(p.z, mid.y - z), mid.y + z)) }
        let c = inside(camera.position)
        if c != camera.position {
            let a = ViewMath.angles(from: c, to: face)
            (camera.position, camera.yawDeg, camera.pitchDeg) = (c, a.yaw, a.pitch)
        }
        for i in (grip ?? []).indices { grip![i].position = inside(grip![i].position) }
        for i in lights.indices {
            let q = inside(lights[i].position)
            guard q != lights[i].position else { continue }
            let a = ViewMath.angles(from: q, to: face)
            (lights[i].position, lights[i].yawDeg, lights[i].tiltDeg) = (q, a.yaw, a.pitch)
        }
    }

    /// Drops the hidden and locked flags and custom name of a removed object.
    mutating func forget(_ s: Selection) {
        if isHidden(s) { toggleHidden(s) }
        setLocked(s, false)
        names?[s.key] = nil
        if names?.isEmpty == true { names = nil }
    }

    mutating func addProp(_ asset: String) -> UUID {
        let p = PropInstance(asset: asset, position: .zero)
        props = (props ?? []) + [p]
        return p.id
    }

    /// Reads the file (throws on a bad one) and adds it with a guessed unit scale. Returns the new id.
    mutating func importModel(_ url: URL, at floor: SIMD3<Double> = .zero, scale: Double? = nil, _ c: Catalog) throws -> UUID {
        try addModel(url, ImportedModel.load(url), at: floor, scale: scale, c)
    }

    /// The same for a file already read.
    /// `scale` (metres per file unit) overrides the default; a bad value (<= 0, not finite) falls back to it. The default is 1 for glTF/GLB (metres by spec), else the guess.
    mutating func addModel(_ url: URL, _ model: ImportedModel, at floor: SIMD3<Double> = .zero, scale: Double? = nil, _ c: Catalog) throws -> UUID {
        var p = PropInstance(asset: ImportedModel.prefix + url.standardizedFileURL.path, position: SIMD3(floor.x, 0, floor.z),
                             scale: scale.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? (model.unitsAreMetres ? 1 : ImportedModel.guessScale(model.size)))
        p.position = c.clamped(p, in: room)
        props = (props ?? []) + [p]
        return p.id
    }

    /// Copy with a new id, 0.3 m to the side. Returns the new id.
    mutating func duplicateProp(_ id: UUID) -> UUID? {
        guard let i = props?.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = props![i]
        (copy.id, copy.locked) = (UUID(), nil)   // a copy is there to be moved
        copy.position.x += 0.3
        props!.insert(copy, at: i + 1)
        if let name = names?[Selection.prop(id).key] { names?[Selection.prop(copy.id).key] = name }
        if isHidden(.prop(id)) { toggleHidden(.prop(copy.id)) }
        return copy.id
    }

    mutating func deleteProp(_ id: UUID) {
        for (s, m) in cast where m.seatProp == id { updateCharacter(s) { $0.seatProp = nil } }   // the stand-in seat returns
        forget(.prop(id))
        props?.removeAll { $0.id == id }
        if props?.isEmpty == true { props = nil }
    }
}

public extension Room {
    /// Windows that fit the numbering; others are ignored.
    var panes: [Window] { placed.filter { $0.door != true && !isGap($0) } }
    var doors: [Window] { placed.filter { $0.door == true && $0.passage != true } }
    /// Cut through the wall: open doorways, and windows from one room to another, which have no sky behind them.
    var gaps: [Window] { placed.filter(isGap) }
    private func isGap(_ w: Window) -> Bool { w.passage == true || (w.door != true && isInterior(w)) }
    private var placed: [Window] {
        guard let windows, !windows.isEmpty else { return [] }
        let list = wallList
        return windows.filter { list.indices.contains($0.wall) && list[$0.wall].wild != true && $0.widthM > 0 && $0.heightM > 0 }
    }

    /// A picked tint (linear RGB) at the reflectance `albedo`: the slider sets how bright, the tint only the hue. nil = grey.
    func tinted(_ tint: [Double]?, albedo: Double) -> SIMD3<Double>? {
        guard let t = tint, t.count == 3 else { return nil }
        let y = 0.2126 * t[0] + 0.7152 * t[1] + 0.0722 * t[2]
        return y > 0 ? simd_min(SIMD3(t[0], t[1], t[2]) * (albedo / y), SIMD3(repeating: 1)) : nil
    }

    /// The opening cut down and moved to lie wholly on its wall.
    func fitted(_ w: Window) -> Window {
        var w = w
        func c(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : lo }
        let list = wallList
        guard !list.isEmpty else { return w }
        w.wall = min(max(w.wall, 0), list.count - 1)
        let length = list[w.wall].length, height = height(ofWall: w.wall)
        w.widthM = c(w.widthM, 0.1, length)
        w.heightM = c(w.heightM, 0.1, height)
        w.centerM = w.centerM.isFinite ? c(w.centerM, -(length - w.widthM) / 2, (length - w.widthM) / 2) : 0
        w.sillM = c(w.sillM, 0, height - w.heightM)
        return w
    }

    /// World centre of a window and the wall's inward normal.
    func centre(of w: Window) -> (position: SIMD3<Double>, inward: SIMD3<Double>) {
        sides(of: w).first ?? (SIMD3(0, w.sillM + w.heightM / 2, 0), SIMD3(0, 0, 1))
    }

    /// The windows light leaves through, as a test for a point of a wall. Made once for many points.
    internal var isOpen: (_ wall: Int, _ p: SIMD3<Float>) -> Bool {
        let lit = (skyLuminance ?? 0) > 0 ? panes : [], list = lit.isEmpty ? [] : wallList
        return { wall, p in
            lit.contains {
                $0.wall == wall && abs(simd_dot(SIMD2(Double(p.x), Double(p.z)) - list[wall].middle, list[wall].direction) - $0.centerM) <= $0.widthM / 2
                    && Double(p.y) >= $0.sillM && Double(p.y) <= $0.sillM + $0.heightM
            }
        }
    }
}
