import AppKit
import SetLightCore
import simd

/// What the Build tool is in the middle of. Nothing here reaches the scene before the mouse is released.
struct BuildState {
    enum Grab { case floor, corner, wall(Int), opening(Int, offset: Double) }
    struct Corner { var at: SIMD2<Double>, drew: Bool }
    var chain: [Corner] = []                 // corners clicked so far, the last one is where the next wall starts
    var pointer: SetBuild.Snap?              // where the next click lands
    var typed = ""                           // the length being typed
    var press: (grab: Grab, from: SIMD2<Double>, dragging: Bool)?
    var room: Room?                          // the room as it would be on release
    var active: (walls: Set<UUID>, opening: Int?) = ([], nil)   // what shows its measures
    var hovered: UUID?
    var note: String?                        // why the last try did nothing
    var before: (orbit: OrbitState?, tool: GizmoTool, snapping: Bool)?
}

extension AppModel {
    /// Why walls cannot be drawn here, and what to do about it.
    var buildProblem: String? {
        let d = panelDocument
        if d.room.outdoor != nil { return "This location is open ground. Choose an indoor location to build walls." }
        if d.room.invisible == true { return "The walls are hidden around a scan. Turn on Show room walls in the room settings." }
        if d.isLocked(.room) { return "The room is locked." }
        return nil
    }

    func enterBuild(from old: GizmoTool) {
        commitLive()
        pause()
        build = BuildState(before: (document.orbit, old, snapping))
        snapping = true   // straight, round walls unless asked otherwise
        document.orbit = Navigate.frame(Navigate.preset(document.orbit, .top), Picking.bounds(.room, document, catalog)!, aspect: thirdEyeSize.width / max(thirdEyeSize.height, 1))
        (dockTab, library, hoverHandle) = (.library, .set, nil)
        if selectedWall == nil { selection = nil }
    }

    func leaveBuild() {
        commitLive()
        if let b = build.before {
            snapping = b.snapping
            if let orbit = b.orbit { document.orbit = orbit }
        }
        build = BuildState()
        if case .wall = selection { selection = nil }
    }

    func toggleBuild() { tool = tool == .build ? build.before?.tool ?? .move : .build }

    /// One undo step, or a beep and the reason.
    @discardableResult
    func editRoom(orSay why: String = "Locked, or there is no room for that here.", _ change: (inout Room) -> Bool) -> Bool {
        var next = document
        let done = next.editRoom(change)
        build.note = done ? nil : why
        if done { step { document = next } } else { NSSound.beep() }
        return done
    }

    /// For number fields: a drag always starts from the scene it began in, so passing through a small value loses nothing.
    func setRoom(_ change: (inout Room) -> Bool) {
        var next = panelDocument
        if next.editRoom(change) { document.room = next.room }
    }

    var selectedWall: Int? { document.wallIndex(selection) }

    func startEmpty() {
        guard buildProblem == nil else { return NSSound.beep() }
        build.chain = []
        if editRoom(orSay: "A wall is locked.", { $0.clearWalls(); return true }) { selection = nil }
    }

    // MARK: Mouse. `reach`: metres covered by 10 points of the screen.

    private func floor(_ ray: Ray) -> SIMD2<Double>? {
        Gizmo.planeHit(ray, point: .zero, normal: SIMD3(0, 1, 0)).flatMap { abs($0.x) <= 50 && abs($0.z) <= 50 ? SIMD2($0.x, $0.z) : nil }
    }

    private func snapped(_ p: SIMD2<Double>, _ reach: Double, _ on: Bool) -> SetBuild.Snap {
        SetBuild.snap(p, from: build.chain.last?.at, document.room.wallList, corners: build.chain.first.map { [$0.at] } ?? [], reach: reach, on: on)
    }

    func buildHover(_ ray: Ray?, reach: Double, snap on: Bool) {
        let p = ray.flatMap(floor), hit = build.chain.isEmpty ? ray.flatMap { SetBuild.wall(under: $0, document.room, reach: reach) } : nil
        let next = buildProblem == nil ? p.map { snapped($0, reach, on) } : nil
        if build.pointer != next { build.pointer = next }
        let id = hit.map { document.room.wallList[$0.wall].id }
        if build.hovered != id { build.hovered = id }
    }

    func buildDown(_ ray: Ray, reach: Double) {
        (build.room, build.note, build.hovered) = (nil, nil, nil)
        guard buildProblem == nil else { return NSSound.beep() }
        let room = document.room, list = room.wallList
        if build.chain.isEmpty {
            let p = floor(ray)
            if let p, let c = room.corners.filter({ simd_distance($0, p) <= reach }).min(by: { simd_distance($0, p) < simd_distance($1, p) }) {
                build.press = (.corner, c, false)
                return
            }
            if let hit = SetBuild.wall(under: ray, room, reach: reach) {
                let at = p ?? list[hit.wall].middle + list[hit.wall].direction * hit.s
                let opening = room.opening(onWall: hit.wall, at: hit.s, y: hit.y)
                build.press = (opening.map { .opening($0, offset: room.windows![$0].centerM - hit.s) } ?? .wall(hit.wall), at, false)
                return
            }
        }
        if let p = floor(ray) { build.press = (.floor, p, false) }
    }

    func buildDrag(_ ray: Ray, reach: Double, snap on: Bool) {
        guard var press = build.press, build.chain.isEmpty, let p = floor(ray) else { return }
        let room = document.room, list = room.wallList
        if !press.dragging {   // what is dragged is what is selected
            press.dragging = true
            build.press = press
            switch press.grab {
            case .wall(let i): (selection, opening) = (.wall(list[i].id), nil)
            case .opening(let k, _): select(opening: k)
            default: selection = nil
            }
        }
        var next = document, active = Set<UUID>(), opening: Int?, done = false
        switch press.grab {
        case .floor:
            let q = SetBuild.snap(p, list, reach: reach, on: on)
            build.pointer = q
            let walls = SetBuild.rectangle(SetBuild.snap(press.from, list, reach: reach, on: on).point, q.point)
            // too thin: nothing to make on release
            guard !walls.isEmpty else { (build.room, build.active) = (nil, ([], nil)); return }
            done = next.editRoom { $0.addWalls(walls) }
            active = Set(walls.prefix(2).map(\.id))
        case .corner:
            let here = press.from, touching = list.filter { simd_distance($0.a.simd, here) < 1e-3 || simd_distance($0.b.simd, here) < 1e-3 }
            // the far ends of its own walls line up; the corner itself and the walls that move with it do not count
            let far = touching.flatMap { [$0.a.simd, $0.b.simd] }.filter { simd_distance($0, here) > 1e-3 }
            let q = SetBuild.snap(p, list.filter { !touching.contains($0) }, corners: far, reach: reach, on: on)
            build.pointer = q
            done = next.editRoom { $0.moveCorner(here, to: q.point) }
            active = Set(touching.map(\.id))
        case .wall(let i):
            let by = room.pull(ofWall: i, by: p - press.from, reach: reach, on: on)
            build.pointer = nil
            done = next.editRoom { $0.moveWall(i, by: by) }
            if done { active = Set(list.enumerated().filter { next.room.wallList[$0.offset].length != $0.element.length }.map(\.element.id) + [list[i].id]) }
        case .opening(let k, let offset):
            let w = room.windows![k], wall = list[w.wall]
            // over the wall's own face the pointer is on it, else read off the floor
            let hit = SetBuild.wall(under: ray, room, reach: reach).flatMap { $0.wall == w.wall ? $0.s : nil } ?? simd_dot(p - wall.middle, wall.direction)
            build.pointer = nil
            done = next.editRoom { $0.windows![k] = room.slid(w, to: hit + offset, reach: reach, on: on); return true }
            opening = k
        }
        // a wall that would vanish stays at the last place it could be
        if done { (build.room, build.active, build.note) = (next.room, (active, opening), nil) } else if build.room == nil { build.note = "Locked, or there is no room for that here." }
    }

    func buildUp(_ ray: Ray, reach: Double, snap on: Bool) {
        guard let press = build.press else { return }
        build.press = nil
        defer { (build.room, build.active) = (nil, ([], nil)) }
        if press.dragging, build.chain.isEmpty {
            if let room = build.room { step { document.room = room } } else if build.note != nil { NSSound.beep() }
            return
        }
        switch press.grab {
        case .corner: selection = nil; build.chain = [.init(at: press.from, drew: false)]
        case .opening(let k, _): select(opening: k)
        case .wall(let i):
            let id = document.room.wallList[i].id
            if selection == .wall(id), opening == nil {   // a second click starts a wall there
                selection = nil
                build.chain = [.init(at: SetBuild.snap(press.from, [document.room.wallList[i]], reach: reach, on: on).point, drew: false)]
            } else {
                (selection, opening) = (.wall(id), nil)
            }
        case .floor: if let p = floor(ray) { addCorner(snapped(p, reach, on).point, reach: reach) }
        }
    }

    private func select(opening k: Int) {
        selection = .wall(document.room.wallList[document.room.windows![k].wall].id)
        opening = k
    }

    /// Drops the press and its preview.
    func cancelBuildDrag() -> Bool {
        guard build.press != nil else { return false }
        (build.press, build.room, build.active) = (nil, nil, ([], nil))
        return true
    }

    /// The next corner of a chain. The same place twice (a double-click) stops, and so does closing a room.
    func addCorner(_ q: SIMD2<Double>, reach: Double) {
        guard let last = build.chain.last?.at else {
            (selection, build.chain) = (nil, [.init(at: q, drew: false)])
            return
        }
        build.typed = ""
        guard simd_distance(q, last) > max(0.05, reach * 0.4) else { build.chain = []; return }
        let areas = document.room.floorAreas.count, old = document.room.covers(last, q)
        if !old, !editRoom(orSay: "No more than \(Wall.maxCount) walls.", { $0.addWalls([Wall(a: [last.x, last.y], b: [q.x, q.y])]) }) { return }
        build.chain.append(.init(at: q, drew: !old))
        if document.room.floorAreas.count > areas || simd_distance(q, build.chain[0].at) <= 1e-3 { build.chain = [] }
    }

    // MARK: Keys

    /// Before every other shortcut, so that a length being typed never turns the view.
    func buildKey(code: UInt16, characters: String?) -> Bool {
        guard tool == .build, page == .set else { return false }
        if code == 53 {   // Esc: the drag, then the chain, then the selection, then Build itself
            if cancelBuildDrag() { return true }
            if !build.typed.isEmpty { build.typed = ""; return true }
            if !build.chain.isEmpty { build.chain = []; return true }
            if selection != nil { selection = nil; return true }
            tool = build.before?.tool ?? .move
            return true
        }
        guard let last = build.chain.last?.at else { return false }
        switch code {
        case 36, 76:
            if build.typed.isEmpty { build.chain = [] } else if let length = SetBuild.length(build.typed) {
                addCorner(SetBuild.point(from: last, toward: build.pointer?.point ?? last, length: length), reach: 0)
            } else { NSSound.beep() }
        case 51, 117: if build.typed.isEmpty { undo() } else { build.typed.removeLast() }
        default:
            guard let c = characters, c.count == 1, "0123456789.,".contains(c) else { return false }
            if build.typed.count < 7 { build.typed += c }
        }
        return true
    }

    /// Undo while drawing also takes the last corner back.
    func undoCorner() -> Bool {
        guard let last = build.chain.popLast() else { return false }
        build.typed = ""
        return !last.drew   // no wall to undo with it
    }

    // MARK: Openings from the library

    static func openingKind(_ payload: String) -> OpeningKind? {
        payload.hasPrefix("open:") ? OpeningKind.all.first { $0.id == payload.dropFirst(5) } : nil
    }

    /// Shows where a door or window over the set would go; false away from every wall.
    func aimOpening(_ kind: OpeningKind, _ ray: Ray, reach: Double, snap on: Bool) -> Bool {
        var next = document
        guard buildProblem == nil, let hit = SetBuild.wall(under: ray, document.room, reach: reach * 2, standing: true),
              next.editRoom({ $0.addOpening(kind, onWall: hit.wall, at: hit.s, reach: reach, on: on) }) else { (build.room, build.active) = (nil, ([], nil)); return false }
        (build.room, build.active) = (next.room, ([], next.room.windows!.count - 1))
        return true
    }

    func dropOpening(_ kind: OpeningKind, _ ray: Ray, reach: Double, snap on: Bool) {
        guard aimOpening(kind, ray, reach: reach, snap: on), let room = build.room else { return NSSound.beep() }
        (build.room, build.active) = (nil, ([], nil))
        step { document.room = room }
        select(opening: room.windows!.count - 1)
    }

    /// Double-click and +: on the selected wall, as near its middle as is free.
    func addOpening(_ kind: OpeningKind) {
        guard let i = selectedWall, let s = document.room.freeSpot(kind, onWall: i) else { return NSSound.beep() }
        if editRoom({ $0.addOpening(kind, onWall: i, at: s) }) { select(opening: document.room.windows!.count - 1) }
    }

    // MARK: Finishes from the library

    func material(_ payload: String) -> SurfaceMaterial? {
        payload.hasPrefix("finish:") ? catalog.materials.first { $0.id == payload.dropFirst(7) } : nil
    }

    /// Shows the finish on whatever is under the pointer; false when that is nothing.
    func aimFinish(_ m: SurfaceMaterial, _ ray: Ray, reach: Double) -> Bool {
        var next = document
        guard !playing, let place = SetBuild.place(under: ray, document.room, reach: tool == .build ? reach : 0),
              next.editRoom({ $0.setFinish(Finish(m.id), at: place) }) else { live = nil; return false }
        if live?.room != next.room { live = next }
        return true
    }

    func dropFinish(_ m: SurfaceMaterial, _ ray: Ray, reach: Double) {
        live = nil
        guard let place = SetBuild.place(under: ray, document.room, reach: tool == .build ? reach : 0) else { return NSSound.beep() }
        setFinish(Finish(m.id), at: place)
    }

    /// Double-click and +: on the selected wall, else everywhere it is usually used.
    func addFinish(_ m: SurfaceMaterial) {
        if let i = selectedWall, m.use.contains("wall") { return setFinish(Finish(m.id), at: .wall(i, left: document.facing(wall: i))) }
        setFinish(Finish(m.id), at: document.room.outdoor != nil || m.use.first == "floor" ? .floor(nil) : m.use.first == "ceiling" ? .ceiling : .allWalls)
    }

    /// One undo step; what was finished is then selected, so its colour is at hand.
    func setFinish(_ f: Finish?, at place: Room.Place) {
        let wall: UUID? = if case .wall(let i, _) = place { document.room.wallList[i].id } else { nil }
        guard editRoom(orSay: place == .ceiling ? "There is no ceiling here. Turn it on in the room settings." : "The room or a wall is locked.", { $0.setFinish(f, at: place) }) else { return }
        selection = wall.map { .wall($0) } ?? .room
    }
}

extension [Double] {
    var simd: SIMD2<Double> { count == 2 ? SIMD2(self[0], self[1]) : .zero }
}
