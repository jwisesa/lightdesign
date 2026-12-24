import Foundation
import simd

// Several characters, sitting on a seat prop, and the two-people arrangement.

/// A pose preset. The ids are keys of a character manifest's `poses`; tools_scripts/bake_poses.py makes the new ones.
public enum Pose {
    public static let all: [(id: String, name: String)] = [
        ("standing", "Standing"), ("talk", "Talking"), ("point", "Pointing"), ("walk", "Walking"), ("lean", "Leaning forward"),
        ("seated", "Seated"), ("seated_talk", "Seated, talking"),
    ]
}

public extension SceneDocument {
    static let maxOthers = 31   // sanity limit (assumed)

    /// Every character with its selection, the first one first.
    var cast: [(Selection, Mannequin)] {
        [(.character, character)] + (others ?? []).compactMap { m in m.id.map { (.person($0), m) } }
    }

    func who(_ s: Selection) -> Mannequin? {
        switch s {
        case .character: character
        case .person(let id): others?.first { $0.id == id }
        default: nil
        }
    }

    mutating func updateCharacter(_ s: Selection, _ change: (inout Mannequin) -> Void) {
        switch s {
        case .character: change(&character)
        case .person(let id):
            if let i = others?.firstIndex(where: { $0.id == id }) { change(&others![i]) }
        default: break
        }
    }

    /// A move by hand: whoever sat on a prop gets up.
    mutating func moveCharacter(_ s: Selection, to p: SIMD3<Double>) {
        guard who(s)?.position != p else { return }
        var p = p
        if who(s)?.seatProp != nil {
            updateCharacter(s) { ($0.pose, $0.seatProp) = (nil, nil) }
            p.y = 0
        }
        updateCharacter(s) { ($0.position, $0.step, $0.motion) = (p, nil, nil) }
    }

    /// Whom camera, lights and meter aim at.
    var subjectSelection: Selection { subject.flatMap { who(.person($0)) == nil ? nil : .person($0) } ?? .character }
    var subjectCharacter: Mannequin { who(subjectSelection) ?? character }
    mutating func setSubject(_ s: Selection) {
        if case .person(let id) = s { subject = id } else { subject = nil }
    }

    /// Adds a character and returns its selection; nil at the limit.
    mutating func addCharacter(_ m: Mannequin) -> Selection? {
        guard (others?.count ?? 0) < Self.maxOthers else { return nil }
        var m = m
        let id = UUID()
        (m.id, m.seatProp) = (id, nil)
        others = (others ?? []) + [m]
        return .person(id)
    }

    /// Copy 0.6 m to the side, standing up if it sat on a prop.
    mutating func duplicateCharacter(_ s: Selection) -> Selection? {
        guard var m = who(s) else { return nil }
        if m.seatProp != nil { (m.pose, m.seatProp, m.position.y) = (nil, nil, 0) }
        m.position.x += 0.6
        guard let copy = addCharacter(m) else { return nil }
        if let name = names?[s.key] { names?[copy.key] = name + " copy" }
        return copy
    }

    /// The scene keeps at least one character. Deleting the first promotes the next, with its name, keys and flags.
    @discardableResult
    mutating func deleteCharacter(_ s: Selection) -> Bool {
        guard var rest = others, !rest.isEmpty, who(s) != nil else { return false }
        if s == .character {
            var next = rest.removeFirst()
            let id = next.id!, old = Selection.person(id)
            next.id = nil
            let (name, hid, fixed) = (names?[old.key], isHidden(old), isLocked(old))
            forget(.character); forget(old)
            if hid { toggleHidden(.character) }
            if fixed { setLocked(.character, true) }
            if let name { names = (names ?? [:]).merging([Selection.character.key: name]) { _, new in new } }
            character = next
            if subject == id { subject = nil }
            animation?.character.removeAll { $0.who == nil }
            for i in (animation?.character ?? []).indices where animation!.character[i].who == id { animation!.character[i].who = nil }
        } else if case .person(let id) = s {
            rest.removeAll { $0.id == id }
            forget(s)
            if subject == id { subject = nil }
            animation?.character.removeAll { $0.who == id }
        }
        // eyes on whoever left look ahead again; whoever became the first is found under that key
        let was = s == .character ? others?.first?.id.map { Selection.person($0).key } : nil
        func follow(_ g: String?) -> String? { g == s.key ? nil : g != nil && g == was ? Selection.character.key : g }
        character.gaze = follow(character.gaze)
        for i in rest.indices { rest[i].gaze = follow(rest[i].gaze) }
        for i in (animation?.character ?? []).indices { animation!.character[i].gaze = follow(animation!.character[i].gaze) }
        if animation?.camera.isEmpty == true, animation?.character.isEmpty == true { animation = nil }
        others = rest.isEmpty ? nil : rest
        return true
    }

    // MARK: Two people

    /// Two characters facing each other, 1.1 m apart (conversation distance, ASSUMED), across the camera's view,
    /// each body opened 20° to the camera with the head turned back to the partner. Uses `s` and one other
    /// (the next one, or a new one built from `partner`). Returns the partner's selection.
    @discardableResult
    mutating func arrangeConversation(_ s: Selection, partner: Mannequin, seated: Bool) -> Selection? {
        guard let a = who(s) else { return nil }
        guard let other = cast.first(where: { $0.0 != s })?.0 ?? addCharacter(partner) else { return nil }
        let yaw = camera.yawDeg * .pi / 180
        let right = SIMD3(cos(yaw), 0, sin(yaw))
        let mid = SIMD3(a.position.x, 0, a.position.z)
        for (sel, side, pose) in [(s, -1.0, seated ? "seated_talk" : "talk"), (other, 1.0, seated ? "seated" : "standing")] {
            let p = mid + right * (side * 0.55)
            let toPartner = atan2(-side * right.x, -side * right.z) * 180 / .pi
            let toCamera = atan2(camera.position.x - p.x, camera.position.z - p.z) * 180 / .pi
            let open = (toCamera - toPartner).remainder(dividingBy: 360) > 0 ? 20.0 : -20.0
            updateCharacter(sel) {
                ($0.position, $0.pose, $0.seatProp) = (p, pose, nil)
                $0.yawDeg = (toPartner + open).remainder(dividingBy: 360)
                $0.lookYawDeg = -open
            }
        }
        return other
    }
}

// MARK: Seats

public struct Seat: Equatable, Sendable {
    public var prop: UUID
    public var position: SIMD3<Double>   // top of the seat under the sitter, world
    public var yawDeg: Double?           // away from the backrest; nil without one (a stool)
    public var measured: Bool            // false: height is ASSUMED
}

public extension Catalog {
    func isSeat(_ asset: String) -> Bool {
        if ImportedModel.path(asset) != nil || Backdrop.path(asset) != nil { return false }
        if propCategory(asset) == "Seating" { return true }
        let id = asset.lowercased()
        return ["stool", "chair", "sofa", "bench", "front_seat"].contains { id.contains($0) }
    }

    /// The seat of `p` nearest to `near`, and how far `near` is from the prop's footprint.
    /// Height: the largest up-facing area 0.25...0.9 m above the floor of the model; without a mesh 0.45 m, ASSUMED.
    func seat(_ p: PropInstance, near: SIMD3<Double>) -> (seat: Seat, distance: Double)? {
        guard isSeat(p.asset) else { return nil }
        let size = propSize(p), a = p.yawDeg * .pi / 180
        let d = near - p.position
        let local = SIMD2(d.x * cos(a) - d.z * sin(a), d.x * sin(a) + d.z * cos(a))
        let distance = simd_length(simd_max(SIMD2(abs(local.x), abs(local.y)) - SIMD2(size.x, size.z) / 2, .zero))
        var top = min(0.45, size.y), centre = SIMD2<Double>.zero, half = SIMD2(size.x, size.z) / 2
        var front: Double?, measured = false
        if let groups = prop(p.asset)?.groups() {
            var bins: [Int: (area: Double, sum: SIMD2<Double>, lo: SIMD2<Double>, hi: SIMD2<Double>)] = [:]
            var tris: [(c: SIMD3<Double>, area: Double)] = []
            for g in groups {
                let m = g.mesh
                for i in stride(from: 0, to: m.indices.count - 2, by: 3) {
                    let v = (0..<3).map { SIMD3<Double>(m.positions[Int(m.indices[i + $0])]) }
                    let n = simd_cross(v[1] - v[0], v[2] - v[0]), area = simd_length(n) / 2
                    guard area > 0 else { continue }
                    let c = (v[0] + v[1] + v[2]) / 3
                    tris.append((c, area))
                    let up = (0..<3).reduce(Float(0)) { $0 + m.normals[Int(m.indices[i + $1])].y } / 3
                    guard up > 0.8, c.y > 0.25, c.y < 0.9 else { continue }
                    let k = Int((c.y / 0.03).rounded()), flat = SIMD2(c.x, c.z)
                    var b = bins[k] ?? (0, .zero, flat, flat)
                    b = (b.area + area, b.sum + flat * area, simd_min(b.lo, flat), simd_max(b.hi, flat))
                    bins[k] = b
                }
            }
            if let (k, b) = bins.max(by: { $0.value.area < $1.value.area }) {
                (top, centre, half, measured) = (Double(k) * 0.03, b.sum / b.area, (b.hi - b.lo) / 2, true)
                // a backrest is geometry well above the seat, off to one side
                var w = 0.0, sum = SIMD2<Double>.zero
                for t in tris where t.c.y > top + 0.2 { w += t.area; sum += SIMD2(t.c.x, t.c.z) * t.area }
                if w > 0 {
                    let off = sum / w - centre
                    if simd_length(off) > 0.08 {
                        front = abs(off.x) > abs(off.y) ? (off.x > 0 ? -90 : 90) : (off.y > 0 ? 180 : 0)
                    }
                }
            }
        }
        // on a wide seat, sit where the character was put (0.25 m of room each side, ASSUMED)
        let free = max(half.x - 0.25, 0)
        let x = min(max(local.x, centre.x - free), centre.x + free), z = centre.y
        let world = p.position + SIMD3(x * cos(a) + z * sin(a), (p.lift ?? 0) + top, -x * sin(a) + z * cos(a))
        return (Seat(prop: p.id, position: world, yawDeg: front.map { (p.yawDeg + $0).remainder(dividingBy: 360) }, measured: measured), distance)
    }
}

public extension SceneDocument {
    static let seatOfferM = 0.5   // how near a seat's footprint counts (assumed)

    /// The free seat to offer a character that is not on one yet (standing, or in a seated pose on the stand-in box).
    func seatOffer(_ s: Selection, _ c: Catalog) -> Seat? {
        guard let m = who(s), m.seatProp == nil else { return nil }
        return visibleProps.compactMap { c.seat($0, near: m.position) }
            .filter { $0.distance <= Self.seatOfferM }.min { $0.distance < $1.distance }?.seat
    }

    // ponytail: the sitter does not follow a seat that is moved afterwards; sit again.
    mutating func sit(_ s: Selection, on seat: Seat, _ c: Catalog) {
        updateCharacter(s) { m in
            (m.pose, m.seatProp) = (m.pose == "talk" || m.pose == "seated_talk" ? "seated_talk" : "seated", seat.prop)
            if let yaw = seat.yawDeg { m.yawDeg = yaw }
            m.position = SIMD3(seat.position.x, seat.position.y - m.seatHeight(c), seat.position.z)
        }
    }

    /// Back on the floor, half a metre in front of where they sat (assumed).
    mutating func standUp(_ s: Selection) {
        updateCharacter(s) { m in
            if m.seatProp != nil {
                let a = m.yawDeg * .pi / 180
                m.position += SIMD3(sin(a), 0, cos(a)) * 0.5
                m.position.y = 0
            }
            (m.pose, m.seatProp) = (nil, nil)
        }
    }
}
