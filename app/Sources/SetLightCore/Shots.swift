import Foundation

/// Everything that differs between the shots of one set. Room, props, location, sun, haze and power are shared.
public struct Shot: Codable, Equatable, Sendable {
    public var camera: CameraRig
    public var otherCameras: [CameraRig]?
    public var cameraSlot: Int?
    public var character = Mannequin()
    public var others: [Mannequin]?
    public var subject: UUID?
    public var lights: [LightInstance] = []
    public var grip: [GripInstance]?
    public var hidden: [String]?
    public var names: [String: String]?
    public var animation: Animation?
    public var slate: Slate?            // `shot` is the shot's name, `notes` its notes
    public var setup: String?
    public var colour: ColourSetup?
    public var lensSetup: LensSetup?
}

/// As with cameras: the document's own fields are always the active shot, so everything else keeps reading one scene.
public extension SceneDocument {
    static let maxShots = 200
    var shotCount: Int { 1 + (otherShots?.count ?? 0) }
    var activeShot: Int { min(max(shotSlot ?? 0, 0), shotCount - 1) }

    internal var shot: Shot {
        get {
            Shot(camera: camera, otherCameras: otherCameras, cameraSlot: cameraSlot, character: character, others: others,
                 subject: subject, lights: lights, grip: grip, hidden: hidden, names: names, animation: animation,
                 slate: slate, setup: setup, colour: colour, lensSetup: lensSetup)
        }
        set {
            let s = newValue
            (camera, otherCameras, cameraSlot) = (s.camera, s.otherCameras, s.cameraSlot)
            (character, others, subject) = (s.character, s.others, s.subject)
            (lights, grip, hidden, names) = (s.lights, s.grip, s.hidden, s.names)
            (animation, slate, setup, colour, lensSetup) = (s.animation, s.slate, s.setup, s.colour, s.lensSetup)
        }
    }

    private var allShots: [Shot] {
        var all = otherShots ?? []
        all.insert(shot, at: activeShot)
        return all
    }

    /// Makes `all[i]` the document. Prop and room names and the production belong to the set, so they come along.
    private mutating func keep(_ all: [Shot], active i: Int) {
        let propIds = Set((props ?? []).map(\.id.uuidString))
        let shared = propIds.union(["room"])
        let setNames = (names ?? [:]).filter { shared.contains($0.key) }
        let production = slate?.production
        var rest = all
        shot = rest.remove(at: i)
        otherShots = rest.isEmpty ? nil : rest
        shotSlot = i == 0 ? nil : i

        let merged = (names ?? [:]).filter { !shared.contains($0.key) }.merging(setNames) { _, new in new }
        names = merged.isEmpty ? nil : merged
        var s = slate ?? Slate()
        s.production = production
        slate = s == Slate() ? nil : s
        // a seat whose prop was removed while another shot was open
        func unseat(_ m: inout Mannequin) { if let p = m.seatProp, !propIds.contains(p.uuidString) { m.seatProp = nil } }
        unseat(&character)
        for j in (others ?? []).indices { unseat(&others![j]) }
    }

    func shotName(_ i: Int) -> String {
        let all = allShots
        let name = all.indices.contains(i) ? all[i].slate?.shot : nil
        return name.flatMap { $0.isEmpty ? nil : $0 } ?? "Shot \(i + 1)"
    }

    /// The scene as shot `i` has it.
    func showingShot(_ i: Int) -> SceneDocument {
        var s = self
        s.selectShot(i)
        return s
    }

    mutating func selectShot(_ i: Int) {
        let all = allShots
        if i != activeShot, all.indices.contains(i) { keep(all, active: i) }
    }

    /// A copy of the current shot, placed after it, and switch to it.
    mutating func duplicateShot() {
        guard shotCount < Self.maxShots else { return }
        renameShot(activeShot, to: shotName(activeShot))   // pinned, so reordering does not rename it
        let used = Set((0..<shotCount).map { shotName($0) })
        var n = shotCount + 1
        while used.contains("Shot \(n)") { n += 1 }
        var all = allShots
        let at = activeShot + 1
        var next = shot
        next.slate?.shot = "Shot \(n)"
        all.insert(next, at: at)
        keep(all, active: at)
    }

    mutating func removeShot(_ i: Int) {
        guard shotCount > 1, (0..<shotCount).contains(i) else { return }
        // leave it first, so `keep` still carries the set's names over
        if i == activeShot { selectShot(i == 0 ? 1 : i - 1) }
        var all = allShots
        let active = activeShot
        all.remove(at: i)
        keep(all, active: i < active ? active - 1 : active)
    }

    mutating func moveShot(from: Int, to: Int) {
        let all = allShots
        guard all.indices.contains(from), all.indices.contains(to), from != to else { return }
        var order = Array(all.indices)
        order.insert(order.remove(at: from), at: to)
        keep(order.map { all[$0] }, active: order.firstIndex(of: activeShot)!)
    }

    /// An empty name goes back to "Shot N".
    mutating func renameShot(_ i: Int, to text: String) {
        var all = allShots
        guard all.indices.contains(i) else { return }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = all[i].slate ?? Slate()
        s.shot = name.isEmpty ? nil : name
        all[i].slate = s == Slate() ? nil : s
        keep(all, active: activeShot)
    }
}
