import Foundation
import simd

// Drawing and editing the set on its plan. Points are x, z in metres. No UI types.

/// What the library's Set shelf puts in a wall. Every size is ASSUMED (common sizes, no source).
public struct OpeningKind: Sendable, Identifiable, Equatable {
    public var id, name: String
    public var widthM, heightM, sillM: Double
    public var door = false, passage = false
    public static let all = [
        OpeningKind(id: "door", name: "Door", widthM: 0.80, heightM: 2.05, sillM: 0, door: true),
        OpeningKind(id: "double-door", name: "Double Door", widthM: 1.60, heightM: 2.05, sillM: 0, door: true),
        OpeningKind(id: "doorway", name: "Doorway", widthM: 0.90, heightM: 2.10, sillM: 0, passage: true),
        OpeningKind(id: "window", name: "Window", widthM: 1.20, heightM: 1.20, sillM: 0.90),
        // the sill is not given anywhere; 0.30 keeps it off the floor and under a 2.40 m ceiling
        OpeningKind(id: "tall-window", name: "Tall Window", widthM: 1.80, heightM: 2.10, sillM: 0.30),
    ]
    func window(wall: Int, at s: Double) -> Window {
        var w = Window(wall: wall, centerM: s, sillM: sillM, widthM: widthM, heightM: heightM)
        (w.door, w.passage) = (door ? true : nil, passage ? true : nil)
        return w
    }
}

/// A plan to start from, on the library's Set shelf. Every size is ASSUMED. The middle of the floor stays free for the subject.
public struct RoomTemplate: Sendable, Identifiable, Equatable {
    public var id, name, fact: String
    public var walls: [Wall]
    public var openings: [Window] = []

    private init(_ id: String, _ name: String, _ fact: String, _ corners: [[Double]], closed: Bool = true, more: [Wall] = []) {
        (self.id, self.name, self.fact) = (id, name, fact)
        walls = (0..<corners.count - (closed ? 0 : 1)).map { Wall(a: corners[$0], b: corners[($0 + 1) % corners.count]) } + more
    }
    /// New walls each time, so two uses share no id.
    public static var all: [RoomTemplate] {
        var two = RoomTemplate("two", "Two Rooms", "5 + 3 × 4 m, doorway", [[-2.5, -2], [2.5, -2], [5.5, -2], [5.5, 2], [2.5, 2], [-2.5, 2]], more: [Wall(a: [2.5, -2], b: [2.5, 2])])
        two.openings = [OpeningKind.all.first { $0.id == "doorway" }!.window(wall: 6, at: 0.6)]
        return [
            RoomTemplate("rectangle", "Room", "5 × 4 m", [[-2.5, -2], [2.5, -2], [2.5, 2], [-2.5, 2]]),
            RoomTemplate("l", "L-Shaped Room", "6 × 5 m, corner cut", [[-3, -2.5], [3, -2.5], [3, 0.8], [0.8, 0.8], [0.8, 2.5], [-3, 2.5]]),
            RoomTemplate("corridor", "Corridor", "2 × 8 m", [[-1, -4], [1, -4], [1, 4], [-1, 4]]),
            two,
            RoomTemplate("flat2", "Two-Wall Set", "4 × 3 m, open", [[-2, 1.5], [-2, -1.5], [2, -1.5]], closed: false),
            RoomTemplate("flat3", "Three-Wall Set", "4 × 3 m, open", [[-2, 1.5], [-2, -1.5], [2, -1.5], [2, 1.5]], closed: false),
        ]
    }
}

public extension Window {
    var title: String { passage == true ? "Doorway" : door == true ? "Door" : "Window" }
}

public enum SetBuild {
    public static let maxOpenings = 32
    static let joinM = 1e-3, minWallM = 0.05

    /// "3.5" or "3,5" metres; nil when it is no length a wall can have.
    public static func length(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= minWallM && $0 <= 100 ? $0 : nil }
    }

    /// Float noise off, far below what joins two corners.
    static func tidy(_ p: SIMD2<Double>) -> SIMD2<Double> { (p * 1e6).rounded(.toNearestOrAwayFromZero) / 1e6 }

    static func nearest(_ p: SIMD2<Double>, on w: Wall) -> SIMD2<Double> {
        let d = w.direction, s = simd_dot(p - w.from, d)
        return s <= 0 ? w.from : s >= w.length ? w.to : w.from + d * s
    }
    static func touches(_ p: SIMD2<Double>, _ w: Wall) -> Bool { simd_distance(nearest(p, on: w), p) <= joinM }
    static func parallel(_ a: Wall, _ b: Wall) -> Bool { abs(a.direction.x * b.direction.y - a.direction.y * b.direction.x) < 1e-3 }

    public struct Snap: Equatable, Sendable {
        public var point: SIMD2<Double>
        /// Dashed lines to the corners it lines up with.
        public var guides: [[SIMD2<Double>]] = []
    }

    /// Where a point under the pointer lands: a corner, a wall, in line with a corner, else 0.10 m steps; from `start`, along 15° steps.
    /// A corner is copied to the bit. `corners`: more to catch, which hold with snapping off too (the corner that closes a chain).
    public static func snap(_ p: SIMD2<Double>, from start: SIMD2<Double>? = nil, _ walls: [Wall], corners extra: [SIMD2<Double>] = [], reach: Double, on: Bool) -> Snap {
        func close(_ list: [SIMD2<Double>]) -> SIMD2<Double>? {
            list.filter { simd_distance($0, p) <= reach && (start == nil || simd_distance($0, start!) > joinM) }.min { simd_distance($0, p) < simd_distance($1, p) }
        }
        guard on else { return Snap(point: close(extra) ?? (p * 1000).rounded(.toNearestOrAwayFromZero) / 1000) }
        let corners = extra + walls.flatMap { [$0.from, $0.to] }
        if let c = close(corners) { return Snap(point: c) }

        /// The best place on a line through `o`: in line with a corner, else whole steps from `o`.
        func along(_ o: SIMD2<Double>, _ d: SIMD2<Double>, _ s: Double) -> Snap {
            var best: (off: Double, point: SIMD2<Double>, corner: SIMD2<Double>)?
            for c in corners where simd_distance(c, o) > joinM {
                for k in 0..<2 where abs(d[k]) > 0.05 {
                    let t = (c[k] - o[k]) / d[k]
                    var q = tidy(o + d * t)
                    q[k] = c[k]
                    if abs(t - s) <= reach, abs(t - s) < best?.off ?? .infinity { best = (abs(t - s), q, c) }
                }
            }
            if let best { return Snap(point: best.point, guides: [[best.corner, best.point]]) }
            return Snap(point: tidy(o + d * Gizmo.snap(s, Gizmo.moveStep)))
        }

        if let start {
            let v = p - start, turn = (atan2(v.y, v.x) * 180 / .pi / Gizmo.angleStep).rounded(), a = turn * Gizmo.angleStep * .pi / 180
            let square: [SIMD2<Double>] = [[1, 0], [0, 1], [-1, 0], [0, -1]]
            let d = turn.remainder(dividingBy: 6) == 0 ? square[(Int(turn / 6) % 4 + 4) % 4] : SIMD2(cos(a), sin(a))
            let s = simd_dot(v, d)
            var hit: (off: Double, point: SIMD2<Double>)?
            for w in walls {
                let k = d.x * w.direction.y - d.y * w.direction.x, o = w.from - start
                guard abs(k) > 1e-3 else { continue }
                let t = (o.x * w.direction.y - o.y * w.direction.x) / k, q = start + d * t
                if t > joinM, abs(t - s) <= reach, touches(q, w), abs(t - s) < hit?.off ?? .infinity { hit = (abs(t - s), tidy(q)) }
            }
            return hit.map { Snap(point: $0.point) } ?? along(start, d, s)
        }
        if let w = walls.filter({ simd_distance(nearest(p, on: $0), p) <= reach }).min(by: { simd_distance(nearest(p, on: $0), p) < simd_distance(nearest(p, on: $1), p) }) {
            let s = along(w.from, w.direction, simd_dot(p - w.from, w.direction))
            return touches(s.point, w) ? s : Snap(point: tidy(nearest(p, on: w)))
        }
        var out = Snap(point: tidy(SIMD2(Gizmo.snap(p.x, Gizmo.moveStep), Gizmo.snap(p.y, Gizmo.moveStep))))
        for k in 0..<2 {
            if let c = corners.filter({ abs($0[k] - p[k]) <= reach }).min(by: { abs($0[k] - p[k]) < abs($1[k] - p[k]) }) {
                out.point[k] = c[k]
                out.guides.append([c, c])
            }
        }
        out.guides = out.guides.map { [$0[0], out.point] }
        return out
    }

    /// Exactly `length` from `start` toward `p`.
    public static func point(from start: SIMD2<Double>, toward p: SIMD2<Double>, length: Double) -> SIMD2<Double> {
        let d = p - start, n = simd_length(d)
        return tidy(start + (n > 1e-6 ? d / n : [1, 0]) * length)
    }

    /// Four walls round the rectangle between two opposite corners; none when it is thinner than 0.30 m.
    public static func rectangle(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> [Wall] {
        let lo = simd_min(p, q), hi = simd_max(p, q)
        guard hi.x - lo.x >= 0.3, hi.y - lo.y >= 0.3 else { return [] }
        let c: [[Double]] = [[lo.x, lo.y], [hi.x, lo.y], [hi.x, hi.y], [lo.x, hi.y]]
        return (0..<4).map { Wall(a: c[$0], b: c[($0 + 1) % 4]) }
    }

    /// The wall under the pointer and where along it, from its middle. A wall seen from inside is hit on its face,
    /// any wall at its foot (`reach` metres off the line): the near walls of a set are not drawn, so their faces do not count.
    public static func wall(under ray: Ray, _ room: Room, reach: Double, standing: Bool = false) -> (wall: Int, s: Double, y: Double?)? {
        var best: (t: Double, wall: Int, s: Double, y: Double?)?
        func offer(_ t: Double, _ i: Int, _ s: Double, _ y: Double?) { if t < best?.t ?? .infinity { best = (t, i, s, y) } }
        let floor = Gizmo.planeHit(ray, point: .zero, normal: SIMD3(0, 1, 0))
        var foot = reach
        for (i, w) in room.wallList.enumerated() where !(standing && w.wild == true) {
            if let f = floor {
                let p = SIMD2(f.x, f.z), off = simd_distance(nearest(p, on: w), p)
                if off <= foot {   // the nearest foot, taken a little in front of a face behind it
                    if best?.y == nil { best = nil }
                    foot = off
                    offer(simd_distance(f, ray.origin) - reach, i, simd_dot(nearest(p, on: w) - w.middle, w.direction), nil)
                }
            }
            guard w.wild != true else { continue }
            let n = SIMD3(-w.direction.y, 0, w.direction.x), m = SIMD3(w.middle.x, 0, w.middle.y)
            guard let hit = Gizmo.planeHit(ray, point: m, normal: n), hit.y >= 0, hit.y <= room.height(ofWall: i) else { continue }
            let s = simd_dot(SIMD2(hit.x, hit.z) - w.middle, w.direction)
            let faces = room.sides(of: Window(wall: i, centerM: s, sillM: 0, widthM: 0.1, heightM: 0.1))
            if abs(s) <= w.length / 2, faces.contains(where: { simd_dot($0.inward, ray.direction) < -0.02 }) { offer(simd_distance(hit, ray.origin), i, s, hit.y) }
        }
        return best.map { ($0.wall, $0.s, $0.y) }
    }
}

public extension Room {
    /// Corners of the walls, each once.
    var corners: [SIMD2<Double>] {
        wallList.flatMap { [$0.from, $0.to] }.reduce(into: []) { list, p in if !list.contains(where: { simd_distance($0, p) <= SetBuild.joinM }) { list.append(p) } }
    }

    func openings(onWall i: Int) -> [Int] { (windows ?? []).indices.filter { windows![$0].wall == i } }
    /// The opening at `s` along wall `i`, and at height `y` when that is known.
    func opening(onWall i: Int, at s: Double, y: Double?, reach: Double = 0) -> Int? {
        openings(onWall: i).last { k in
            let w = windows![k]
            return abs(w.centerM - s) <= w.widthM / 2 + reach && (y == nil || (y! >= w.sillM && y! <= w.sillM + w.heightM))
        }
    }
    /// From the wall's `a` end to the opening, and from the opening to its `b` end.
    func distances(of w: Window) -> (a: Double, b: Double) {
        let half = (wallList[w.wall].length - w.widthM) / 2
        return (half + w.centerM, half - w.centerM)
    }

    /// Is there wall already all the way between two points?
    func covers(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> Bool { wallList.contains { SetBuild.touches(p, $0) && SetBuild.touches(q, $0) } }

    /// Adds walls after the ones there are; a plain room becomes one of drawn walls. What an old wall already covers is left out.
    mutating func addWalls(_ new: [Wall]) -> Bool {
        let more = new.filter { $0.length >= SetBuild.minWallM && !covers($0.from, $0.to) }, list = wallList + more
        guard !more.isEmpty, list.count <= Wall.maxCount, more.allSatisfy({ ($0.a + $0.b).allSatisfy { $0.isFinite && abs($0) <= 50 } }) else { return false }
        walls = list
        matchSize()
        return true
    }

    /// An empty floor of the size it was.
    mutating func clearWalls() { (walls, windows, cyc) = ([], nil, nil) }

    /// Every wall end at a corner goes with it, and what stands on a wall follows that wall. False, and nothing changed, if a wall would vanish.
    private mutating func moveCorners(_ first: [(from: SIMD2<Double>, to: SIMD2<Double>)]) -> Bool {
        let before = wallList
        var list = before, moves = first
        for _ in 0...list.count where !moves.isEmpty {
            let old = list
            func moved(_ p: SIMD2<Double>) -> SIMD2<Double>? { moves.first { simd_distance($0.from, p) <= SetBuild.joinM }?.to }
            for i in list.indices {
                if let q = moved(old[i].from) { list[i].a = [q.x, q.y] }
                if let q = moved(old[i].to) { list[i].b = [q.x, q.y] }
            }
            var next: [(from: SIMD2<Double>, to: SIMD2<Double>)] = []
            for j in list.indices where list[j] != old[j] && list[j].length >= SetBuild.minWallM {
                for (k, w) in old.enumerated() where k != j {
                    for p in [w.from, w.to] where moved(p) == nil && SetBuild.touches(p, old[j]) && !SetBuild.touches(p, list[j]) {
                        next.append((p, SetBuild.tidy(SetBuild.nearest(p, on: list[j]))))
                    }
                }
            }
            moves = next
        }
        guard zip(before, list).allSatisfy({ $0 == $1 || ($1.length >= SetBuild.minWallM && ($1.a + $1.b).allSatisfy { $0.isFinite && abs($0) <= 50 }) }) else { return false }
        walls = list
        // an opening keeps its distance from the corner that stayed
        for k in (windows ?? []).indices {
            let i = windows![k].wall
            guard before.indices.contains(i), before[i] != list[i] else { continue }
            let grown = (list[i].length - before[i].length) / 2
            if before[i].a == list[i].a { windows![k].centerM -= grown } else if before[i].b == list[i].b { windows![k].centerM += grown }
            windows![k] = fitted(windows![k])
        }
        matchSize()
        return true
    }

    mutating func moveCorner(_ p: SIMD2<Double>, to q: SIMD2<Double>) -> Bool { moveCorners([(p, q)]) }

    /// Walls in one straight run with wall `i`: they move as one.
    private func run(of i: Int) -> [Int] {
        let list = wallList
        var out = [i], k = 0
        while k < out.count {
            let w = list[out[k]]
            for (j, o) in list.enumerated() where !out.contains(j) && SetBuild.parallel(w, o)
                && (SetBuild.touches(o.from, w) || SetBuild.touches(o.to, w) || SetBuild.touches(w.from, o)) { out.append(j) }
            k += 1
        }
        return out
    }

    /// Neighbours stay attached: they grow or shrink.
    mutating func moveWall(_ i: Int, by v: SIMD2<Double>) -> Bool {
        let list = wallList
        guard list.indices.contains(i) else { return false }
        return moveCorners(run(of: i).flatMap { [list[$0].from, list[$0].to] }.map { ($0, SetBuild.tidy($0 + v)) })
    }

    /// Nothing touches it: a flat on its own, which moves any way.
    func isFree(wall i: Int) -> Bool {
        let list = wallList, w = list[i]
        return !list.enumerated().contains { j, o in j != i && [o.from, o.to].contains { SetBuild.touches($0, w) } || j != i && [w.from, w.to].contains { SetBuild.touches($0, o) } }
    }

    /// How far a wall goes for a pull of `v`: square to itself unless it is free, in line with a corner or in 0.10 m steps.
    func pull(ofWall i: Int, by v: SIMD2<Double>, reach: Double, on: Bool) -> SIMD2<Double> {
        let list = wallList, w = list[i]
        if isFree(wall: i) {
            var others = list
            others.remove(at: i)
            return SetBuild.snap(w.from + v, others, reach: reach, on: on).point - w.from
        }
        let n = SIMD2(-w.direction.y, w.direction.x), s = simd_dot(v, n), here = simd_dot(w.from, n)
        guard on else { return n * s }
        let moving = Set(run(of: i))
        let lines = list.enumerated().filter { !moving.contains($0.offset) }.flatMap { [$0.element.from, $0.element.to] }.map { simd_dot($0, n) - here }
            .filter { abs($0) > SetBuild.joinM }
        if let t = lines.min(by: { abs($0 - s) < abs($1 - s) }), abs(t - s) <= reach { return n * t }
        return n * (Gizmo.snap(here + s, Gizmo.moveStep) - here)
    }

    /// The `b` end moves out or in and takes the wall attached there along, so a rectangle stays one.
    mutating func setLength(ofWall i: Int, _ length: Double) -> Bool {
        let list = wallList
        guard list.indices.contains(i), length.isFinite, length >= SetBuild.minWallM else { return false }
        let w = list[i], by = w.direction * (length - w.length)
        var ends = [w.to]
        for (k, o) in list.enumerated() where k != i && SetBuild.touches(w.to, o) && !SetBuild.parallel(o, w) { ends += [o.from, o.to] }
        return moveCorners(ends.filter { simd_distance($0, w.from) > SetBuild.joinM }.map { ($0, SetBuild.tidy($0 + by)) })
    }

    /// `w` with its middle at `s`: the wall's middle and 0.10 m steps from the nearer corner catch it, and it stays on the wall.
    func slid(_ w: Window, to s: Double, reach: Double, on: Bool) -> Window {
        var w = w
        w.centerM = s
        guard on else { return fitted(w) }
        if abs(s) <= reach { w.centerM = 0; return fitted(w) }
        let half = (wallList[w.wall].length - w.widthM) / 2
        w.centerM = s < 0 ? Gizmo.snap(half + s, Gizmo.moveStep) - half : half - Gizmo.snap(half - s, Gizmo.moveStep)
        return fitted(w)
    }

    /// False when the set holds all the openings it can.
    mutating func addOpening(_ kind: OpeningKind, onWall i: Int, at s: Double, reach: Double = 0, on: Bool = false) -> Bool {
        guard wallList.indices.contains(i), (windows ?? []).count < SetBuild.maxOpenings else { return false }
        windows = (windows ?? []) + [slid(kind.window(wall: i, at: s), to: s, reach: reach, on: on)]
        return true
    }

    /// The free place on the wall nearest its middle, nil when it is full.
    func freeSpot(_ kind: OpeningKind, onWall i: Int) -> Double? {
        let length = wallList[i].length, taken = openings(onWall: i).map { windows![$0] }
        let reach = (length - kind.widthM) / 2
        guard reach >= 0 else { return nil }
        return stride(from: 0, through: reach, by: 0.05).flatMap { [$0, -$0] }.first { s in
            !taken.contains { abs($0.centerM - s) < ($0.widthM + kind.widthM) / 2 }
        }
    }

    mutating func removeOpening(_ k: Int) {
        guard windows?.indices.contains(k) == true else { return }
        windows!.remove(at: k)
        if windows!.isEmpty { windows = nil }
    }

    /// The change to one wall's height, thickness and so on. Its openings are kept on it.
    mutating func updateWall(_ i: Int, _ change: (inout Wall) -> Void) -> Bool {
        var list = wallList
        guard list.indices.contains(i) else { return false }
        change(&list[i])
        walls = list
        for k in openings(onWall: i) { windows![k] = fitted(windows![k]) }
        matchSize()
        return true
    }
}

public extension SceneDocument {
    func wallIndex(_ s: Selection?) -> Int? {
        guard case .wall(let id) = s else { return nil }
        return room.wallList.firstIndex { $0.id == id }
    }

    /// Every edit of the walls goes through here. False, and nothing changed, when `change` says so,
    /// the room is locked, or a locked wall or an opening in one would not stay as it is.
    mutating func editRoom(_ change: (inout Room) -> Bool) -> Bool {
        var next = room
        guard !isLocked(.room), change(&next) else { return false }
        func state(_ r: Room, _ id: UUID) -> (Wall, [Window])? {
            let list = r.wallList
            return list.firstIndex { $0.id == id }.map { i in (list[i], r.openings(onWall: i).map { var w = r.windows![$0]; w.wall = 0; return w }) }
        }
        for w in room.wallList where isLocked(.wall(w.id)) {
            guard let a = state(room, w.id), let b = state(next, w.id), a == b else { return false }
        }
        let gone = Set(room.wallList.map(\.id)).subtracting(next.wallList.map(\.id))
        room = next
        for id in gone { forget(.wall(id)) }
        return true
    }
}
