import Foundation
import simd

/// One straight wall. On the outer edge of the floor its line is the finished inside face; with floor on both sides
/// (a partition) or on neither the thickness is centred on it. Walls meet where their ends share a position (1 mm).
public struct Wall: Codable, Hashable, Sendable, Identifiable {
    public var id = UUID()
    public var a, b: [Double]       // x, z in metres
    public var heightM: Double?     // nil = the room's
    public var thicknessM: Double?  // nil = 0.10, ASSUMED
    public var wild: Bool?          // taken out for the shot: neither seen nor in the light's way, but still closes the floor
    public var leftFinish, rightFinish: Finish?   // of each side looking from a to b; nil = the room's (Finishes.swift)
    public init(id: UUID = UUID(), a: [Double], b: [Double], heightM: Double? = nil, thicknessM: Double? = nil, wild: Bool? = nil) {
        (self.id, self.a, self.b, self.heightM, self.thicknessM, self.wild) = (id, a, b, heightM, thicknessM, wild)
    }
    public static let maxCount = 64
    static let thickness = 0.10
    var from: SIMD2<Double> { a.count == 2 ? SIMD2(a[0], a[1]) : .zero }
    var to: SIMD2<Double> { b.count == 2 ? SIMD2(b[0], b[1]) : .zero }
    /// Window.centerM and every `s` below are metres from here toward `b`.
    public var middle: SIMD2<Double> { (from + to) / 2 }
    public var length: Double { simd_distance(from, to) }
    public var direction: SIMD2<Double> { length > 0 ? (to - from) / length : SIMD2(1, 0) }

    /// Inside the limits a file may hold, nil when it is no wall at all.
    fileprivate var sanitised: Wall? {
        guard a.count == 2, b.count == 2, (a + b).allSatisfy({ $0.isFinite && abs($0) <= 50 }), length >= 0.05 else { return nil }
        func c(_ v: Double?, _ r: ClosedRange<Double>) -> Double? { v.flatMap { $0.isFinite ? min(max($0, r.lowerBound), r.upperBound) : nil } }
        var w = self
        (w.heightM, w.thicknessM) = (c(heightM, 0.3...20), c(thicknessM, 0.02...1))
        (w.leftFinish, w.rightFinish) = (leftFinish?.sanitised, rightFinish?.sanitised)
        return w
    }
}

private func left(_ d: SIMD2<Double>) -> SIMD2<Double> { SIMD2(-d.y, d.x) }
private func det(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x * b.y - a.y * b.x }
private func up(_ p: SIMD2<Double>, _ y: Double = 0) -> SIMD3<Float> { SIMD3(Float(p.x), Float(y), Float(p.y)) }

/// The walls cut where they meet, the floor areas they close and where their faces run. Openings are not in it.
struct RoomShell: Sendable {
    /// A wall between two junctions. `areas`: the floor on its left and right (looking from a to b).
    struct Piece: Sendable {
        var wall: Int, wild: Bool
        var s0, s1: Double
        var areas: (Int?, Int?)
        var offsets = (0.0, 0.0)                        // line to face, left and right
        var left0, left1, right0, right1: SIMD2<Double>  // where each face starts and ends, mitred
        var caps: [(from: SIMD2<Double>, to: SIMD2<Double>, normal: SIMD2<Double>)] = []
        var isOuter: Bool { (areas.0 == nil) != (areas.1 == nil) }
    }
    /// Floor between two edges, z0 to z1.
    struct Trapezoid: Sendable { var z0, z1, l0, l1, r0, r1: Double; var area: Int? }

    var pieces: [Piece] = []
    /// Corner points of each closed area, along the wall lines. Empty when nothing closes: the floor is then the bounds.
    var areas: [[SIMD2<Double>]] = []
    var floor: [Trapezoid] = []
    var lo, hi: SIMD2<Double>
    var floorArea: Double { floor.reduce(0) { $0 + ($1.r0 - $1.l0 + $1.r1 - $1.l1) / 2 * ($1.z1 - $1.z0) } }

    /// `size` is the floor when there are no walls at all.
    init(_ walls: [Wall], size: SIMD2<Double>) {
        (lo, hi) = (-size / 2, size / 2)
        if let first = walls.first {
            (lo, hi) = walls.reduce((first.from, first.from)) { (simd_min($0.0, simd_min($1.from, $1.to)), simd_max($0.1, simd_max($1.from, $1.to))) }
            for k in 0..<2 where hi[k] - lo[k] < 1 { let m = (lo[k] + hi[k]) / 2; (lo[k], hi[k]) = (m - 0.5, m + 0.5) }   // a single flat stands on something
        }
        var nodes: [SIMD2<Double>] = []
        func node(_ p: SIMD2<Double>) -> Int {
            if let i = nodes.firstIndex(where: { simd_distance($0, p) <= 1e-3 }) { return i }
            nodes.append(p)
            return nodes.count - 1
        }
        var ends: [(from: Int, to: Int)] = []
        func split(meeting: Bool) {
            (nodes, ends, pieces) = ([], [], [])
            var seen = Set<[Int]>()
            for (i, w) in walls.enumerated() where pieces.count <= 256 || !meeting {
                let p = w.from, d = w.direction, L = w.length
                var cuts = [(0.0, w.from), (L, w.to)]
                for (j, o) in walls.enumerated() where meeting && j != i {
                    for q in [o.from, o.to] {
                        let s = simd_dot(q - p, d)
                        if s > 1e-3, s < L - 1e-3, abs(det(d, q - p)) <= 1e-3 { cuts.append((s, q)) }
                    }
                    let k = det(d, o.direction)
                    guard abs(k) > 1e-6 else { continue }
                    let s = det(o.from - p, o.direction) / k, t = det(o.from - p, d) / k
                    if s > 1e-3, s < L - 1e-3, t > 1e-3, t < o.length - 1e-3 { cuts.append((s, p + d * s)) }
                }
                cuts.sort { $0.0 < $1.0 }
                for (u, v) in zip(cuts, cuts.dropFirst()) {
                    let a = node(u.1), b = node(v.1)
                    // two walls on the same line: the first one stands
                    guard a != b, seen.insert([min(a, b), max(a, b)]).inserted else { continue }
                    ends.append((a, b))
                    pieces.append(Piece(wall: i, wild: w.wild == true, s0: u.0 - L / 2, s1: v.0 - L / 2, areas: (nil, nil),
                                        left0: .zero, left1: .zero, right0: .zero, right1: .zero))
                }
            }
        }
        split(meeting: true)
        let sane = pieces.count <= 256   // a file of 64 walls all crossing would close thousands of areas
        if !sane { split(meeting: false) }

        // half-edges: 2k runs along piece k, 2k + 1 back. Each has an area on its left
        func from(_ h: Int) -> Int { h % 2 == 0 ? ends[h / 2].from : ends[h / 2].to }
        func heading(_ h: Int) -> SIMD2<Double> { simd_normalize(nodes[from(h ^ 1)] - nodes[from(h)]) }
        var out = [[Int]](repeating: [], count: nodes.count)
        for h in 0..<2 * pieces.count { out[from(h)].append(h) }
        for i in out.indices { out[i].sort { let a = heading($0), b = heading($1); return atan2(a.y, a.x) < atan2(b.y, b.x) } }
        var area = [Int?](repeating: nil, count: 2 * pieces.count)
        if sane { close(nodes, out, from, &area) }
        if areas.isEmpty {
            for h in area.indices {
                let d = heading(h), p = (nodes[from(h)] + nodes[from(h ^ 1)]) / 2 + left(d) * 0.002
                area[h] = p.x > lo.x && p.x < hi.x && p.y > lo.y && p.y < hi.y ? 0 : nil
            }
        }
        for k in pieces.indices {
            pieces[k].areas = (area[2 * k], area[2 * k + 1])
            let t = walls[pieces[k].wall].thicknessM ?? Wall.thickness
            pieces[k].offsets = pieces[k].wild ? (0, 0) : !pieces[k].isOuter ? (t / 2, t / 2) : area[2 * k] != nil ? (0, t) : (t, 0)
        }

        // where faces meet at each junction
        var edges: [(area: Int?, a: SIMD2<Double>, b: SIMD2<Double>)] = []
        func offset(_ h: Int, left: Bool) -> Double { let o = pieces[h / 2].offsets; return (h % 2 == 0) == left ? o.0 : o.1 }
        func set(_ h: Int, left: Bool, _ p: SIMD2<Double>) {
            switch (h % 2 == 0, left) {
            case (true, true): pieces[h / 2].left0 = p
            case (true, false): pieces[h / 2].right0 = p
            case (false, true): pieces[h / 2].right1 = p
            case (false, false): pieces[h / 2].left1 = p
            }
        }
        for (n, list) in out.enumerated() {
            let standing = list.filter { !pieces[$0 / 2].wild }
            for (i, h) in list.enumerated() {
                let g = list[(i + 1) % list.count]     // the next wall round: the corner between them is left of h, right of g
                let d = heading(h), e = heading(g), o = offset(h, left: true), q = offset(g, left: false)
                var p = nodes[n] + left(d) * o, r = nodes[n] - left(e) * q
                let k = det(d, e)
                if o == 0, q == 0 { (p, r) = (nodes[n], nodes[n]) } else if abs(k) > 0.05 {
                    let m = p + d * (det(r - p, e) / k)
                    if simd_distance(m, nodes[n]) <= 10 * max(o, q) { (p, r) = (m, m) }
                }
                set(h, left: true, p)
                set(g, left: false, r)
                if simd_distance(p, r) > 1e-6 {
                    edges.append((area[h], p, r))
                    // one wall running on into a thinner one, or into one with floor on its other side
                    if standing.count > 1, h != g, !pieces[h / 2].wild, !pieces[g / 2].wild {
                        o > q ? pieces[h / 2].caps.append((p, r, -d)) : pieces[g / 2].caps.append((p, r, -e))
                    }
                }
            }
            if standing.count == 1, let h = standing.first {
                let k = pieces[h / 2], (l, r) = h % 2 == 0 ? (k.left0, k.right0) : (k.right1, k.left1)
                if simd_distance(l, r) > 1e-6 { pieces[h / 2].caps.append((l, r, -heading(h))) }
            }
        }
        for p in pieces { edges += [(p.areas.0, p.left0, p.left1), (p.areas.1, p.right0, p.right1)] }
        if areas.isEmpty {
            // ponytail: the floor of an open set runs under its walls; trimming needs the closed outline it lacks
            floor = [Trapezoid(z0: lo.y, z1: hi.y, l0: lo.x, l1: lo.x, r0: hi.x, r1: hi.x)]
        } else {
            for k in areas.indices { floor += Self.slabs(edges.filter { $0.area == k }.map { ($0.a, $0.b) }).map { var t = $0; t.area = k; return t } }
        }
    }

    /// Walks round every closed area with it on the left.
    private mutating func close(_ nodes: [SIMD2<Double>], _ out: [[Int]], _ from: (Int) -> Int, _ area: inout [Int?]) {
        // which walls hang together
        var part = Array(nodes.indices), changed = true
        while changed {
            changed = false
            for h in area.indices where part[from(h)] > part[from(h ^ 1)] { part[from(h)] = part[from(h ^ 1)]; changed = true }
        }
        var done = [Bool](repeating: false, count: area.count), outlines: [[Int]] = [], owner: [Int] = []
        for start in area.indices where !done[start] {
            var loop: [Int] = [], h = start
            while !done[h] {
                done[h] = true
                loop.append(h)
                let next = out[from(h ^ 1)], i = next.firstIndex(of: h ^ 1)!
                h = next[(i + next.count - 1) % next.count]
            }
            let points = loop.map { nodes[from($0)] }
            if Self.area(points) > 1e-3 {
                for h in loop { area[h] = areas.count }
                areas.append(points)
                owner.append(part[from(start)])
            } else { outlines.append(loop) }
        }
        // the outside of walls that stand free within an area belongs to that area
        for loop in outlines {
            let p = nodes[from(loop[0])], own = part[from(loop[0])]
            let around = areas.indices.filter { owner[$0] != own && Self.contains(areas[$0], p) }
            let k = around.min { Self.area(areas[$0]) < Self.area(areas[$1]) }
            for h in loop { area[h] = k }
        }
    }

    static func area(_ p: [SIMD2<Double>]) -> Double { p.indices.reduce(0) { $0 + det(p[$1], p[($1 + 1) % p.count]) } / 2 }

    private static func contains(_ loop: [SIMD2<Double>], _ p: SIMD2<Double>) -> Bool {
        loop.indices.reduce(false) { inside, i in
            let a = loop[i], b = loop[(i + 1) % loop.count]
            return (a.y > p.y) != (b.y > p.y) && p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) ? !inside : inside
        }
    }

    /// The closed area this x, z is in.
    func area(at p: SIMD2<Double>) -> Int? { areas.firstIndex { Self.contains($0, p) } }

    /// Cut at every corner's z, each strip is trapezoids between pairs of edges. Holes come out by themselves.
    private static func slabs(_ edges: [(SIMD2<Double>, SIMD2<Double>)]) -> [Trapezoid] {
        var levels: [Double] = []
        for z in edges.flatMap({ [$0.0.y, $0.1.y] }).sorted() where z - (levels.last ?? -.infinity) > 1e-6 { levels.append(z) }
        return zip(levels, levels.dropFirst()).flatMap { z0, z1 -> [Trapezoid] in
            let z = (z0 + z1) / 2
            let cut = edges.filter { min($0.0.y, $0.1.y) < z && max($0.0.y, $0.1.y) > z }.map { a, b -> (l: Double, m: Double, r: Double) in
                func x(_ at: Double) -> Double { a.x == b.x ? a.x : a.x + (b.x - a.x) * (at - a.y) / (b.y - a.y) }
                return (x(z0), x(z), x(z1))
            }.sorted { $0.m < $1.m }
            return stride(from: 0, to: cut.count - 1, by: 2).compactMap { i in
                let l = cut[i], r = cut[i + 1]
                return r.m - l.m > 1e-6 ? Trapezoid(z0: z0, z1: z1, l0: l.l, l1: l.r, r0: max(l.l, r.l), r1: max(l.r, r.r)) : nil
            }
        }
    }

    // Asked for several times a frame; it depends on nothing but the walls.
    private struct Key: Hashable { var walls: [Wall]; var size: SIMD2<Double> }
    nonisolated(unsafe) private static var store: [Key: RoomShell] = [:]
    private static let lock = NSLock()
    static func of(_ r: Room) -> RoomShell {
        lock.lock(); defer { lock.unlock() }
        let key = Key(walls: r.wallList, size: SIMD2(r.width, r.depth))
        if let hit = store[key] { return hit }
        if store.count >= 16 { store = [:] }
        let made = RoomShell(key.walls, size: key.size)
        store[key] = made
        return made
    }
}

public extension Room {
    /// The walls; for a plain room the four of the box, numbered 0 -x, 1 +x, 2 -z, 3 +z and running toward +z and +x.
    var wallList: [Wall] {
        if let walls { return walls }
        let x = width / 2, z = depth / 2
        return [([-x, -z], [-x, z]), ([x, -z], [x, z]), ([-x, -z], [x, -z]), ([-x, z], [x, z])].enumerated().map { i, e in
            Wall(id: UUID(uuidString: String(format: "00000000-0000-0000-0002-%012d", i))!, a: e.0, b: e.1)
        }
    }
    internal var shell: RoomShell { .of(self) }

    /// The rectangle round the floor, x and z. A plain room is centred on the origin; drawn walls need not be.
    var bounds: (min: SIMD2<Double>, max: SIMD2<Double>) {
        guard walls != nil else { return (SIMD2(-width, -depth) / 2, SIMD2(width, depth) / 2) }
        let s = shell
        return (s.lo, s.hi)
    }
    var boundsCentre: SIMD2<Double> { let b = bounds; return (b.min + b.max) / 2 }
    var boundsSize: SIMD2<Double> { let b = bounds; return b.max - b.min }
    /// Corners of each closed floor area along the wall lines; empty when the walls close nothing.
    var floorAreas: [[SIMD2<Double>]] { shell.areas }
    /// m², up to the faces of the walls.
    var floorAreaM2: Double { walls == nil ? width * depth : shell.floorArea }
    /// A ceiling hangs only over closed areas.
    var isRoofed: Bool { hasCeiling && (walls == nil || !shell.areas.isEmpty) }

    /// Is there floor at this x, z?
    func contains(_ p: SIMD3<Double>) -> Bool {
        let b = bounds
        guard p.x >= b.min.x, p.x <= b.max.x, p.z >= b.min.y, p.z <= b.max.y else { return false }
        return walls == nil || shell.floor.contains { t in
            guard p.z >= t.z0, p.z <= t.z1 else { return false }
            let k = (p.z - t.z0) / (t.z1 - t.z0)
            return p.x >= t.l0 + (t.l1 - t.l0) * k && p.x <= t.r0 + (t.r1 - t.r0) * k
        }
    }

    func height(ofWall i: Int) -> Double {
        let h = wallList[i].heightM ?? height
        return isRoofed ? min(h, height) : h
    }

    /// Takes a wall out with its openings; the others keep theirs. A plain room becomes one of drawn walls.
    mutating func removeWall(_ i: Int) {
        var list = wallList
        guard list.indices.contains(i) else { return }
        list.remove(at: i)
        walls = list
        renumber { $0 == i ? nil : $0 > i ? $0 - 1 : $0 }
        matchSize()
    }

    private mutating func renumber(_ new: (Int) -> Int?) {
        windows = windows?.compactMap { w in new(w.wall).map { var w = w; w.wall = $0; return w } }
        cyc = cyc?.compactMap(new)
    }

    /// Width and depth follow the walls, for whatever reads only those (older versions).
    internal mutating func matchSize() { if walls != nil { let s = boundsSize; (width, depth) = (s.x, s.y) } }

    /// Drops what is no wall from a damaged file, and the openings that were in it.
    internal mutating func sanitiseWalls() {
        guard let list = walls else { return }
        var kept: [Wall] = [], new: [Int: Int] = [:], ids = Set<UUID>()
        for (i, w) in list.enumerated() where kept.count < Wall.maxCount {
            guard var w = w.sanitised else { continue }
            if !ids.insert(w.id).inserted { w.id = UUID(); ids.insert(w.id) }
            new[i] = kept.count
            kept.append(w)
        }
        walls = kept
        renumber { new[$0] }
        matchSize()
    }

    // MARK: Openings

    /// The stretch of wall an opening's middle is in.
    internal func piece(of w: Window) -> RoomShell.Piece? {
        let list = shell.pieces.filter { $0.wall == w.wall }
        return list.first { w.centerM >= $0.s0 && w.centerM <= $0.s1 } ?? list.first
    }
    /// In a wall with floor on both sides, or on neither.
    internal func isInterior(_ w: Window) -> Bool { walls != nil && piece(of: w)?.isOuter == false }

    /// Each face of an opening: its centre, and the normal into the room there. One in an outer wall, two in a partition.
    internal func sides(of w: Window) -> [(position: SIMD3<Double>, inward: SIMD3<Double>)] {
        let list = wallList
        guard list.indices.contains(w.wall), let p = piece(of: w) else { return [] }
        let at = list[w.wall].middle + list[w.wall].direction * w.centerM, n = left(list[w.wall].direction), y = w.sillM + w.heightM / 2
        func side(_ s: Double, _ o: Double) -> (position: SIMD3<Double>, inward: SIMD3<Double>) {
            let q = at + n * (s * o)
            return (SIMD3(q.x, y, q.y), SIMD3(n.x * s, 0, n.y * s))
        }
        let both = [side(1, p.offsets.0), side(-1, p.offsets.1)]
        return !p.isOuter ? both : p.areas.0 != nil ? [both[0]] : [both[1]]
    }

    /// Horizontal unit vector along a wall.
    internal func along(_ wall: Int) -> SIMD3<Double> {
        let list = wallList
        guard list.indices.contains(wall) else { return SIMD3(1, 0, 0) }
        return SIMD3(list[wall].direction.x, 0, list[wall].direction.y)
    }

    // MARK: Faces and blockers

    /// What is left of a wall between s0 and s1 once `holes` are cut out: s, then y.
    private static func solid(_ s0: Double, _ s1: Double, _ H: Double, _ holes: [Window]) -> [(s: (Double, Double), y: (Double, Double))] {
        let holes = holes.map { (l: max(s0, $0.centerM - $0.widthM / 2), r: min(s1, $0.centerM + $0.widthM / 2), b: max(0, $0.sillM), t: min(H, $0.sillM + $0.heightM)) }
            .filter { $0.r - $0.l > 1e-4 && $0.t - $0.b > 1e-4 }
        let cuts = ([s0, s1] + holes.flatMap { [$0.l, $0.r] }).sorted()
        return zip(cuts, cuts.dropFirst()).flatMap { l, r -> [(s: (Double, Double), y: (Double, Double))] in
            guard r - l > 1e-4 else { return [] }
            var y = 0.0, out: [(s: (Double, Double), y: (Double, Double))] = []
            for h in holes.filter({ $0.l <= l + 1e-6 && $0.r >= r - 1e-6 }).sorted(by: { $0.b < $1.b }) {
                if h.b - y > 1e-4 { out.append(((l, r), (y, h.b))) }
                y = max(y, h.t)
            }
            if H - y > 1e-4 { out.append(((l, r), (y, H))) }
            return out
        }
    }

    /// The surfaces of a room of drawn walls, or of a box with doorways, as `Radiosity.faces` has them for the box.
    internal func shellFaces(_ face: (_ o: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, _ n: SIMD3<Float>, _ part: Int, _ skew: SIMD3<Float>, _ finish: Finish?) -> Radiosity.Face) -> [Radiosity.Face] {
        let shell = shell, list = wallList, gaps = gaps
        func ground(_ y: Double, _ n: SIMD3<Float>, _ part: Int) -> [Radiosity.Face] {
            shell.floor.map { t in
                face(up(SIMD2(t.l0, t.z0), y), up(SIMD2(t.r0 - t.l0, 0)), up(SIMD2(t.l1 - t.l0, t.z1 - t.z0)), n, part, up(SIMD2(t.r1 - t.l1 - t.r0 + t.l0, 0)),
                     part == 0 ? finish(floorArea: t.area) : ceilingFinish)
            }
        }
        var sills: [Radiosity.Face] = [], sides: [[Radiosity.Face]] = Array(repeating: [], count: list.count)
        for p in shell.pieces where !p.wild {
            let w = list[p.wall], H = height(ofWall: p.wall), d = w.direction, n = left(d), holes = gaps.filter { $0.wall == p.wall }
            let edge = finish(wall: p.wall, left: !p.isOuter || p.areas.0 != nil)   // ends, tops and openings go with one side
            func add(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ y: (Double, Double), _ n: SIMD2<Double>, _ finish: Finish?) {
                sides[p.wall].append(face(up(a, y.0), up(b - a), SIMD3(0, Float(y.1 - y.0), 0), up(n), 1 + p.wall, .zero, finish))
            }
            for (k, a, b, inward, left) in [(p.areas.0, p.left0, p.left1, n, true), (p.areas.1, p.right0, p.right1, -n, false)] where k != nil || !p.isOuter {
                let s0 = simd_dot(a - w.middle, d), s1 = simd_dot(b - w.middle, d)
                guard s1 - s0 > 1e-4 else { continue }
                for r in Self.solid(s0, s1, H, holes) {
                    // the ends as they are, so a room of four walls has the numbers of the box
                    add(r.s.0 == s0 ? a : a + d * (r.s.0 - s0), r.s.1 == s1 ? b : a + d * (r.s.1 - s0), r.y, inward, finish(wall: p.wall, left: left))
                }
            }
            for c in p.caps { add(c.from, c.to, (0, H), c.normal, edge) }
            // the thickness of the wall round an opening
            let depth = -n * (p.offsets.0 + p.offsets.1)
            func at(_ s: Double) -> SIMD2<Double> { w.middle + d * s + n * p.offsets.0 }
            for h in holes {
                let l = max(p.s0, h.centerM - h.widthM / 2), r = min(p.s1, h.centerM + h.widthM / 2), y = (max(0, h.sillM), min(H, h.sillM + h.heightM))
                guard r - l > 1e-4, y.1 - y.0 > 1e-4 else { continue }
                if l > p.s0 { add(at(l), at(l) + depth, y, d, edge) }
                if r < p.s1 { add(at(r), at(r) + depth, y, -d, edge) }
                let across = up(d * (r - l))
                if y.1 < H { sides[p.wall].append(face(up(at(l), y.1), across, up(depth), SIMD3(0, -1, 0), 1 + p.wall, .zero, edge)) }
                if y.0 > 0 {
                    sides[p.wall].append(face(up(at(l), y.0), across, up(depth), SIMD3(0, 1, 0), 1 + p.wall, .zero, edge))
                } else if !p.isOuter, !shell.areas.isEmpty {
                    sills.append(face(up(at(l)), across, up(depth), SIMD3(0, 1, 0), 0, .zero, finish(floorArea: p.areas.0 ?? p.areas.1)))
                }
            }
            // a partition seen from above
            if !p.isOuter, !isRoofed || H < height {
                let span = p.s1 - p.s0
                for r in Self.solid(p.s0, p.s1, H, holes) where r.y.1 == H {
                    let f = (r.s.0 - p.s0) / span, g = (r.s.1 - p.s0) / span
                    let a = p.left0 + (p.left1 - p.left0) * f, b = p.left0 + (p.left1 - p.left0) * g
                    let c = p.right0 + (p.right1 - p.right0) * f, e = p.right0 + (p.right1 - p.right0) * g
                    sides[p.wall].append(face(up(a, H), up(b - a), up(c - a), SIMD3(0, 1, 0), 1 + p.wall, up(e - c - b + a), edge))
                }
            }
        }
        return ground(0, SIMD3(0, 1, 0), 0) + sills + sides.flatMap { $0 } + (isRoofed ? ground(height, SIMD3(0, -1, 0), -1) : [])
    }

    /// All the surface there is, wall faces and floor and ceiling, which sizes the bounce patches.
    internal var surfaceM2: Double {
        guard walls != nil else { return 2 * (width * depth + width * height + depth * height) }
        let s = shell
        return 2 * s.floorArea + s.pieces.reduce(0) { $0 + ($1.s1 - $1.s0) * height(ofWall: $1.wall) * ($1.isOuter ? 1 : 2) }
    }

    /// No way out for the light: every ray from the floor ends on a surface.
    var isSealed: Bool {
        guard isRoofed else { return false }
        if walls == nil, gaps.isEmpty { return true }
        return !gaps.contains { !isInterior($0) } && shell.pieces.allSatisfy { !$0.isOuter || (!$0.wild && height(ofWall: $0.wall) >= height) }
    }

    /// Walls that stand in light's way, as the shaders' nets (`GripSurface.net`) with a group in the normal's w; see `netFactor`.
    /// An outer wall is one only if floor or one of `lights` lies behind it: with every lamp inside, a box has none.
    /// `sky`: light also comes down over the walls.
    func wallQuads(lights: [SIMD3<Float>] = [], sky: Bool = false) -> [[SIMD4<Float>]] {
        let shell = shell, list = wallList, open = gaps + panes.prefix(8)   // 8: as the path tracer and the sun have it
        var behind = lights.map { SIMD2(Double($0.x), Double($0.z)) } + shell.areas.flatMap { $0 }
        if sky || shell.areas.isEmpty { behind += [shell.lo, shell.hi, SIMD2(shell.lo.x, shell.hi.y), SIMD2(shell.hi.x, shell.lo.y)] }
        let sizes = shell.areas.map(RoomShell.area)
        var out: [(group: Int, quad: [SIMD4<Float>])] = []
        for p in shell.pieces where !p.wild {
            let w = list[p.wall], d = w.direction
            var n = left(d), s = (p.s0, p.s1), line = w.middle
            if p.isOuter {
                if p.areas.0 == nil { n = -n }   // into the room
                guard behind.contains(where: { simd_dot($0 - line, n) < -1e-3 }) else { continue }
                // 2 mm behind the face, so what lies on the wall or at its foot is in front of it
                let t = p.offsets.0 + p.offsets.1, k = 0.002 / t
                let (a, b) = p.areas.0 == nil ? (p.left0, p.left1) : (p.right0, p.right1)
                s.0 += (simd_dot(a - line, d) - p.s0) * k
                s.1 += (simd_dot(b - line, d) - p.s1) * k
                line -= n * 0.002
            }
            // Walls round one area share a group. Its normals point into it, so light crossing out of a corner adds up over both walls.
            // A partition goes with the smaller of its areas; a wall within one area stands for itself.
            // ponytail: two such free walls meeting in a corner leak a little there in a soft source's penumbra
            var group = 1 + shell.areas.count + p.wall
            if p.isOuter { group = 1 + (p.areas.0 ?? p.areas.1!) } else if let a = p.areas.0, let b = p.areas.1, a != b {
                group = 1 + (sizes[a] <= sizes[b] ? a : b)
                if group == 1 + b { n = -n }
            }
            for r in Self.solid(s.0, s.1, height(ofWall: p.wall), open.filter { $0.wall == p.wall }) {
                out.append((group, [SIMD4(up(line + d * ((r.s.0 + r.s.1) / 2), (r.y.0 + r.y.1) / 2), 0), SIMD4(up(n), Float(group)),
                                    SIMD4(up(d), Float(r.s.1 - r.s.0) / 2), SIMD4(0, 1, 0, Float(r.y.1 - r.y.0) / 2)]))
            }
        }
        return out.sorted { $0.group < $1.group }.map(\.quad)
    }

    /// The walls between one part of the floor and another, for the bounce. None in a box.
    var wallBlockers: [Radiosity.Blocker] {
        guard walls != nil, outdoor == nil else { return [] }
        return wallQuads().map { q in
            func edge(_ v: SIMD4<Float>) -> SIMD3<Float> { SIMD3(v.x, v.y, v.z) * (2 * v.w) }
            return Radiosity.Blocker(centre: SIMD3(q[0].x, q[0].y, q[0].z), du: edge(q[2]), dv: edge(q[3]), pass: 0)
        }
    }
}

extension SceneDocument {
    /// The walls between these lights and the set.
    public func wallQuads(_ lights: [RenderLight]) -> [[SIMD4<Float>]] {
        guard !isHidden(.room), room.invisible != true, room.outdoor == nil else { return [] }
        // boards and frames send light on from where they stand
        let at = lights.filter { !$0.directional && $0.candela > 0 }.map(\.position) + visibleGrips.map { ViewMath.f3($0.position) }
        return room.wallQuads(lights: at, sky: !room.isRoofed && lights.contains(where: \.directional))
    }
}
