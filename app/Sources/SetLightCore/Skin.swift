import Foundation
import Synchronization
import simd

/// Skeleton and linear-blend weights of a character's standing mesh (skin.bin, written by
/// tools_scripts/convert_characters.py), plus the procedural walk, pose blend and head turn.
/// All angles and gait figures here are ASSUMED by eye, not motion capture.
struct Skin: Sendable {
    typealias V3 = SIMD3<Float>
    struct Pose: Sendable { var root: V3; var turns: [simd_quatf] }
    /// What to draw: `from` blended `blend` of the way to `to`, then the gait and the head turn.
    struct Request: Hashable, Sendable {
        var from, to: String
        var blend: Float = 0
        var walk: Float = 0, walkCycles: Float = 0   // walk weight; cycles = distance / cycle length
        var march: Float = 0, marchCycles: Float = 0 // stepping on the spot while turning
        var lookDeg: Float = 0
        var bend: [String: Float] = [:], face: [String: Float] = [:]   // slider values, see PoseControl
    }
    /// Where every joint is: its world turn from rest and its head.
    struct Joints { var turn: [simd_quatf]; var head: [V3] }

    var parents: [Int], rest: [V3], roles: [String: Int], poses: [String: Pose]
    var positions: [V3], normals: [V3], joints: [SIMD4<UInt8>], weights: [SIMD4<Float>]

    static let cycleLegs: Float = 1.4   // two steps, in leg lengths (about 0.6 m a step)
    static let stance: Float = 0.6      // share of the cycle a foot is on the floor

    private struct Header: Decodable {
        struct Joint: Decodable { var parent: Int; var head: [Float] }
        struct Pose: Decodable { var root: [Float]; var q: [[Float]] }
        var joints: [Joint]; var roles: [String: Int]; var poses: [String: Pose]
    }

    static let needed = ["neck", "head"] + ["thigh", "calf", "foot", "upperArm", "forearm"].flatMap { [$0 + "L", $0 + "R"] }

    static func parse(_ data: Data) -> Skin? {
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
        guard let h = read(4, UInt32.self), h[0] == 0x4E49_4B53, h[1] == 1, h[3] < 1_000_000,
              let json = read(Int(h[2]), UInt8.self), let head = try? JSONDecoder().decode(Header.self, from: Data(json)) else { return nil }
        let n = Int(h[3]), count = head.joints.count
        guard count > 0, count <= 256,
              head.joints.enumerated().allSatisfy({ i, j in j.head.count == 3 && (i == 0 ? j.parent == -1 : (0..<i).contains(j.parent)) }),
              needed.allSatisfy({ head.roles[$0] != nil }), head.roles.values.allSatisfy({ (0..<count).contains($0) }),
              head.poses["standing"] != nil,
              head.poses.values.allSatisfy({ $0.root.count == 3 && $0.q.count == count && $0.q.allSatisfy { $0.count == 4 } }),
              let p = read(n * 3, Float.self), let nr = read(n * 3, Float.self),
              let j = read(n * 4, UInt8.self), let w = read(n * 4, Float.self), at == data.count,
              j.allSatisfy({ Int($0) < count }) else { return nil }
        return Skin(
            parents: head.joints.map(\.parent), rest: head.joints.map { V3($0.head[0], $0.head[1], $0.head[2]) }, roles: head.roles,
            poses: head.poses.mapValues { Pose(root: V3($0.root[0], $0.root[1], $0.root[2]), turns: $0.q.map { simd_quatf(ix: $0[0], iy: $0[1], iz: $0[2], r: $0[3]) }) },
            positions: (0..<n).map { V3(p[3 * $0], p[3 * $0 + 1], p[3 * $0 + 2]) },
            normals: (0..<n).map { V3(nr[3 * $0], nr[3 * $0 + 1], nr[3 * $0 + 2]) },
            joints: (0..<n).map { SIMD4(j[4 * $0], j[4 * $0 + 1], j[4 * $0 + 2], j[4 * $0 + 3]) },
            weights: (0..<n).map { SIMD4(w[4 * $0], w[4 * $0 + 1], w[4 * $0 + 2], w[4 * $0 + 3]) })
    }

    // MARK: Skeleton

    /// Forward kinematics. `local`: turn relative to the parent; `extra` turns a joint and its subtree in world axes;
    /// `set` fixes a joint's world turn.
    private func solve(_ local: [simd_quatf], root: V3, extra: [Int: simd_quatf], set: [Int: simd_quatf] = [:]) -> Joints {
        var out = Joints(turn: local, head: rest)
        for i in local.indices {
            let p = parents[i]
            var q = p < 0 ? local[i] : out.turn[p] * local[i]
            if let e = extra[i] { q = e * q }
            out.turn[i] = set[i] ?? q
            out.head[i] = p < 0 ? root : out.head[p] + out.turn[p].act(rest[i] - rest[p])
        }
        return out
    }

    private func locals(_ p: Pose) -> [simd_quatf] {
        p.turns.indices.map { parents[$0] < 0 ? p.turns[$0] : p.turns[parents[$0]].inverse * p.turns[$0] }
    }

    var legLength: Float {
        guard let t = roles["thighL"], let c = roles["calfL"], let f = roles["footL"] else { return 0.85 }
        return simd_distance(rest[t], rest[c]) + simd_distance(rest[c], rest[f])
    }

    /// Where a foot is against its standing place at `phase` of the cycle: forward, up, and the toe-down angle.
    static func gait(_ phase: Float, leg: Float) -> (z: Float, y: Float, pitch: Float) {
        let p = phase - phase.rounded(.down), half = stance * cycleLegs * leg / 2
        let off = 0.2 as Float   // heel lifts over the last part of the stance
        if p < stance {
            let heel = max(0, (p - (stance - off)) / off)
            // the foot goes back exactly as fast as the body goes forward, so it stays put on the floor
            return (half - p * cycleLegs * leg, 0.07 * leg * heel * heel, 0.5 * heel * heel)
        }
        let t = (p - stance) / (1 - stance), s = t * t * (3 - 2 * t)
        return (-half + 2 * half * s, 0.07 * leg * (1 - t) * (1 - t) + 0.08 * leg * sin(.pi * t), 0.5 * (1 - t) * (1 - t) - 0.15 * sin(.pi * t))
    }

    /// A pose before its limbs are placed: `plain` as the preset has it, `out` with the body bent.
    private struct Stage { var local: [simd_quatf]; var root: V3; var extra: [Int: simd_quatf]; var plain, out: Joints }

    func joints(_ r: Request) -> Joints? {
        guard var s = stage(r) else { return nil }
        place(&s, r)
        if !r.face.isEmpty { express(&s.out, r.face) }
        return s.out
    }

    private func stage(_ r: Request) -> Stage? {
        guard let from = poses[r.from], let to = poses[r.to] else { return nil }
        var local = locals(from), root = from.root
        if r.blend > 0, r.from != r.to {
            let other = locals(to)
            for i in local.indices { local[i] = simd_slerp(local[i], other[i], r.blend) }
            root = simd_mix(root, to.root, V3(repeating: r.blend))
        }
        var extra: [Int: simd_quatf] = [:]
        let x = V3(1, 0, 0), y = V3(0, 1, 0), look = r.lookDeg * .pi / 180
        if look != 0, let neck = roles["neck"], let head = roles["head"] {
            extra[neck] = simd_quatf(angle: 0.4 * look, axis: y)
            extra[head] = simd_quatf(angle: 0.6 * look, axis: y)
        }
        if r.walk > 0 {
            // each arm swings against its own side's leg (+ about x is backwards for a hanging arm)
            let swing = 0.32 * r.walk * cos(2 * .pi * (r.walkCycles - 0.05))
            for (side, sign) in [("L", Float(1)), ("R", -1)] {
                if let a = roles["upperArm" + side] { extra[a] = simd_quatf(angle: sign * swing, axis: x) }
                if let f = roles["forearm" + side] { extra[f] = simd_quatf(angle: -0.2 * r.walk, axis: x) }
            }
        }
        let plain = solve(local, root: root, extra: extra)
        guard !r.bend.isEmpty || r.face["open"] != nil else { return Stage(local: local, root: root, extra: extra, plain: plain, out: plain) }
        turnBody(&local, r)
        root.y -= (r.bend["crouch"] ?? 0) / 100 * legLength
        return Stage(local: local, root: root, extra: extra, plain: plain, out: solve(local, root: root, extra: extra))
    }

    /// Legs and arms: the gait, then feet kept on the floor and hands where they were put.
    private func place(_ stage: inout Stage, _ r: Request) {
        let bent = !r.bend.isEmpty, x = V3(1, 0, 0)
        guard bent || r.walk > 0 || r.march > 0 else { return }
        var out = stage.out, root = stage.root
        let plain = stage.plain

        // ankle targets, then drop the hips until both are within reach, then two-bone IK
        let leg = legLength
        var legs: [(thigh: Int, calf: Int, foot: Int, target: V3, pitch: Float)] = []
        var drop: Float = 0
        for (side, offset) in [("L", Float(0)), ("R", 0.5)] {
            guard let t = roles["thigh" + side], let c = roles["calf" + side], let f = roles["foot" + side] else { return }
            var target = plain.head[f], pitch: Float = 0
            if r.walk > 0 {
                let g = Self.gait(r.walkCycles + offset, leg: leg)
                // the stride is centred under the hip, wherever the standing foot is
                target.z += r.walk * (plain.head[t].z + g.z - target.z)
                target.y += r.walk * g.y
                pitch = r.walk * g.pitch
            }
            target.y += r.march * 0.07 * leg * max(0, sin(2 * .pi * (r.marchCycles + offset)))
            let reach = 0.998 * (simd_distance(rest[t], rest[c]) + simd_distance(rest[c], rest[f]))
            var give: Float = 1   // a raised foot stops at its reach; one on the floor pulls the hips down
            if bent {
                target += self.offset(r, "foot" + side) * (1 - r.walk)
                target = footLimit(target, hip: out.head[t], side: side, floor: plain.head[f].y)
                give = 1 - Self.smooth(0, 0.15 * leg, target.y - plain.head[f].y)
            }
            let flat = simd_length(SIMD2(target.x - out.head[t].x, target.z - out.head[t].z))
            drop = max(drop, give * (out.head[t].y - (target.y + max(0, reach * reach - flat * flat).squareRoot())))
            legs.append((t, c, f, target, pitch))
        }
        if bent {
            // crouch and lunge stop where a fully folded leg still fits above the floor (or where the preset already sits lower)
            for l in legs { drop = min(drop, out.head[l.thigh].y - min(plain.head[l.thigh].y, plain.head[l.foot].y + 1.05 * Self.folded * leg)) }
        }
        root.y -= drop
        for i in out.head.indices { out.head[i].y -= drop }
        if bent {
            for (i, side) in ["L", "R"].enumerated() { legs[i].target = footLimit(legs[i].target, hip: out.head[legs[i].thigh], side: side, floor: plain.head[legs[i].foot].y) }
        }
        var set: [Int: simd_quatf] = [:]
        for (l, side) in zip(legs, ["L", "R"]) {
            if bent {
                let lift = l.target.y - plain.head[l.foot].y, outward: Float = side == "L" ? 1 : -1
                // a knee points forward; with the leg out in front it points up
                let u = simd_normalize(l.target - out.head[l.thigh]), pole = V3(0.12 * outward, u.z, 1 - abs(u.z))
                bendLimb((l.thigh, l.calf, l.foot), to: l.target, pole: pole, swing: -outward * (r.bend["knee" + side] ?? 0), from: plain, out, &set)
                // flat on the floor; in the air it hangs from the shin
                let hang = set[l.calf]! * plain.turn[l.calf].inverse * plain.turn[l.foot]
                set[l.foot] = simd_quatf(angle: l.pitch, axis: x) * simd_slerp(plain.turn[l.foot], hang, Self.smooth(0, 0.3 * leg, lift))
                continue
            }
            let a = simd_distance(rest[l.thigh], rest[l.calf]), b = simd_distance(rest[l.calf], rest[l.foot])
            let hip = out.head[l.thigh], to = l.target - hip
            let d = min(max(simd_length(to), abs(a - b) + 1e-4), a + b - 1e-4), u = simd_normalize(to)
            let pole = simd_normalize(V3(0, 0, 1) - u * u.z)   // knees point forward
            let c = min(max((a * a + d * d - b * b) / (2 * a * d), -1), 1)
            let knee = hip + (u * c + pole * (1 - c * c).squareRoot()) * a
            func aim(_ joint: Int, _ child: Int, _ at: V3) -> simd_quatf {
                simd_quatf(from: simd_normalize(out.turn[joint].act(rest[child] - rest[joint])), to: simd_normalize(at)) * out.turn[joint]
            }
            set[l.thigh] = aim(l.thigh, l.calf, knee - hip)
            set[l.calf] = aim(l.calf, l.foot, hip + u * d - knee)
            set[l.foot] = simd_quatf(angle: l.pitch, axis: x) * out.turn[l.foot]
        }
        if bent { reach(&stage, r, root: root, &set) }
        stage.out = solve(stage.local, root: root, extra: stage.extra, set: set)
    }

    // MARK: Posing by hand

    /// Joint with this handle.
    func joint(_ h: PoseHandle) -> Int? {
        switch h {
        case .head: roles["head"]
        case .chest: spine.last
        case .hips: roles["pelvis"]
        case .handL, .handR: hand(String(h.rawValue.suffix(1)))
        case .footL, .footR: roles[h.rawValue]
        }
    }

    /// The end of the forearm: its child with the fingers.
    private func hand(_ side: String) -> Int? {
        guard let f = roles["forearm" + side] else { return nil }
        return parents.indices.filter { parents[$0] == f }.max { a, b in parents.count { $0 == a } < parents.count { $0 == b } }
    }

    /// Chest joints, lowest first: between the legs' common parent and the neck.
    private var spine: [Int] {
        var legs = Set<Int>(), out: [Int] = []
        var i = roles["thighL"].map { parents[$0] } ?? -1
        while i >= 0 { legs.insert(i); i = parents[i] }
        i = roles["neck"].map { parents[$0] } ?? -1
        while i >= 0, !legs.contains(i) { out.insert(i, at: 0); i = parents[i] }
        return out
    }

    var headScale: Float {
        guard let l = roles["eyeL"], let r = roles["eyeR"] else { return 1 }
        return simd_distance(rest[l], rest[r]) / 0.064   // against an adult's
    }

    static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }

    /// Turn, lean and tilt of hips, chest and head, each in its parent's own axes.
    private func turnBody(_ local: inout [simd_quatf], _ r: Request) {
        func turn(_ part: String, _ share: Float, lean: String = "Lean") -> simd_quatf {
            func a(_ k: String) -> Float { (r.bend[part + k] ?? 0) * share * .pi / 180 }
            return simd_quatf(angle: a("Turn"), axis: V3(0, 1, 0)) * simd_quatf(angle: a(lean), axis: V3(1, 0, 0)) * simd_quatf(angle: -a("Tilt"), axis: V3(0, 0, 1))
        }
        if let p = roles["pelvis"] { local[p] = turn("hips", 1) * local[p] }
        for i in spine { local[i] = turn("chest", 1 / Float(spine.count)) * local[i] }
        if let neck = roles["neck"], let head = roles["head"] {
            let old = local[neck]
            local[neck] = turn("head", 0.4, lean: "Nod") * old
            local[head] = turn("head", 0.6, lean: "Nod") * local[head]
            // on some skeletons the shoulders hang from the neck: a nod must not lift them
            for i in local.indices where parents[i] == neck && i != head { local[i] = local[neck].inverse * old * local[i] }
        }
        if let jaw = roles["jaw"], let open = r.face["open"] {
            local[jaw] = simd_quatf(angle: open / 100 * Self.jawOpen, axis: V3(1, 0, 0)) * local[jaw]
        }
        // arms hang: a bow does not swing them backwards
        let bow = ((r.bend["hipsLean"] ?? 0) + (r.bend["chestLean"] ?? 0)) * 0.85 * .pi / 180
        for side in ["L", "R"] {
            if bow != 0, let u = roles["upperArm" + side] { local[u] = simd_quatf(angle: -bow, axis: V3(1, 0, 0)) * local[u] }
            if let h = hand(side), let f = roles["forearm" + side], let a = r.bend["wrist" + side] {
                local[h] = simd_quatf(angle: a * .pi / 180, axis: simd_normalize(rest[h] - rest[f])) * local[h]
            }
        }
    }

    private func armLength(_ side: String) -> Float {
        guard let u = roles["upperArm" + side], let f = roles["forearm" + side], let h = hand(side) else { return 0.55 }
        return simd_distance(rest[u], rest[f]) + simd_distance(rest[f], rest[h])
    }

    /// The offset sliders of a hand or foot, metres; x of the right side is mirrored.
    private func offset(_ r: Request, _ limb: String) -> V3 {
        let side = String(limb.suffix(1)), k = (limb.hasPrefix("foot") ? legLength : armLength(side)) / 100
        return V3((r.bend[limb + "X"] ?? 0) * (side == "L" ? 1 : -1), r.bend[limb + "Y"] ?? 0, r.bend[limb + "Z"] ?? 0) * k
    }

    /// The slider values (as fractions) that bring a hand or foot nearest to `p`, a point in the skeleton's space.
    func offset(_ limb: String, at p: V3, _ r: Request) -> V3? {
        let side = String(limb.suffix(1)), mirror = V3(side == "L" ? 1 : -1, 1, 1)
        guard let s = stage(r) else { return nil }
        if limb.hasPrefix("foot") {
            guard let t = roles["thigh" + side], let f = roles[limb] else { return nil }
            return (footLimit(p, hip: s.out.head[t], side: side, floor: s.plain.head[f].y) - s.plain.head[f]) / legLength * mirror
        }
        guard let u = roles["upperArm" + side], let h = hand(side), let top = spine.last else { return nil }
        return s.out.turn[top].inverse.act(handLimit(p, s.out, shoulder: u, top: top, side: side) - s.out.head[h]) / armLength(side) * mirror
    }

    /// Where a foot can be: not below the floor, not folded flat, not far across or behind.
    private func footLimit(_ p: V3, hip: V3, side: String, floor: Float) -> V3 {
        let leg = legLength, s: Float = side == "L" ? 1 : -1
        var v = p - hip
        v.x = s * min(max(s * v.x, -0.35 * leg), 0.75 * leg)
        v.z = max(v.z, -0.6 * leg)
        v.y = min(max(v.y, floor - hip.y), 0.25 * leg)
        let d = simd_length(v), limit = min(max(d, 0.42 * leg), max(0.998 * leg, abs(floor - hip.y)))
        if d > 1e-4 { v *= limit / d }
        return hip + V3(v.x, max(v.y, floor - hip.y), v.z)
    }

    /// Where a hand can be: within reach, not folded flat, not far behind, and outside the chest and head.
    private func handLimit(_ p: V3, _ j: Joints, shoulder: Int, top: Int, side: String) -> V3 {
        let arm = armLength(side), s: Float = side == "L" ? 1 : -1, chest = j.turn[top]
        let half = simd_length(SIMD2(rest[shoulder].x - rest[top].x, 0))
        let centre = chest.inverse.act(j.head[top] - j.head[shoulder])   // spine, seen from the shoulder
        var v = chest.inverse.act(p - j.head[shoulder])
        for _ in 0..<2 {
            v.x = s * max(s * v.x, -(half + 0.3 * arm))
            v.z = max(v.z, -0.12 * arm - 0.4 * arm * Self.smooth(0.1 * arm, -0.7 * arm, v.y))
            // an upright ellipse for the trunk, a ball for the head (ASSUMED sizes against the shoulders)
            let q = SIMD2((v.x - centre.x) / (1.02 * half), (v.z - centre.z - 0.02) / (0.95 * half)), near = simd_length(q)
            if v.y < 0.05 * arm, near < 1 {
                let out = near > 0.05 ? q / near : SIMD2(s, 0)
                (v.x, v.z) = (centre.x + out.x * 1.02 * half, centre.z + 0.02 + out.y * 0.95 * half)
            }
            if let head = roles["head"] {
                let ball = chest.inverse.act(j.head[head] + j.turn[head].act(V3(0, 0.08, 0.02) * headScale) - j.head[shoulder]), away = v - ball
                let d = simd_length(away), radius = 0.17 * headScale   // to the wrist
                if d < radius { v = ball + (d > 1e-3 ? away / d : V3(s, 0, 0)) * radius }
            }
            let d = simd_length(v)
            if d > 1e-4 { v *= min(max(d, 0.3 * arm), 0.998 * arm) / d }
        }
        return j.head[shoulder] + chest.act(v)
    }

    /// How far out of the trunk a point is (1 = on it), seen from the top chest joint. An upright ellipse, ASSUMED against the shoulders.
    private func trunk(_ p: V3, _ half: Float) -> Float { simd_length(SIMD2(p.x, (p.z - 0.02) / 0.93) / (1.02 * abs(half))) }

    /// Hands to their offsets, elbows down, back and out.
    private func reach(_ stage: inout Stage, _ r: Request, root: V3, _ set: inout [Int: simd_quatf]) {
        guard let top = spine.last else { return }
        for side in ["L", "R"] {
            guard let u = roles["upperArm" + side], let f = roles["forearm" + side], let h = hand(side) else { continue }
            let move = offset(r, "hand" + side), swing = r.bend["elbow" + side] ?? 0, s: Float = side == "L" ? 1 : -1
            guard move != .zero || swing != 0 else { continue }
            var out = solve(stage.local, root: root, extra: stage.extra)
            let chest = out.turn[top], target = handLimit(out.head[h] + chest.act(move), out, shoulder: u, top: top, side: side)
            // the collar bone helps a raised arm
            let v = chest.inverse.act(target - out.head[u]), before = chest.inverse.act(out.head[h] - out.head[u])
            let lift = Self.smooth(-0.3, 1, v.y / simd_length(v)) - Self.smooth(-0.3, 1, before.y / simd_length(before))
            let collar = parents[u]
            if collar != top, lift > 0 {
                stage.local[collar] = simd_quatf(angle: s * 0.45 * lift, axis: V3(0, 0, 1)) * stage.local[collar]
                out = solve(stage.local, root: root, extra: stage.extra)
            }
            let up = simd_normalize(v).y
            let pole = chest.act(V3(0.55 * s, -0.8, -0.55 * Self.smooth(0.9, -0.6, up) + 0.35 * Self.smooth(0.5, 1, up)))
            func bend(_ more: Float) -> Bool {   // true when the elbow is clear of the ribs
                bendLimb((u, f, h), to: target, pole: pole, swing: s * (swing + more), from: out, out, &set)
                let elbow = out.head[u] + (set[u]! * out.turn[u].inverse).act(out.head[f] - out.head[u])
                return trunk(chest.inverse.act(elbow - out.head[top]), rest[u].x - rest[top].x) > 1.1
            }
            // an elbow that would be in the ribs swings out just until it is not; found finely, so a moving arm does not pop
            if !bend(0), let clear = stride(from: Float(10), through: 90, by: 10).first(where: bend) {
                var (low, high) = (clear - 10, clear)
                for _ in 0..<6 { let m = (low + high) / 2; if bend(m) { high = m } else { low = m } }
                _ = bend(high * Self.smooth(0.02, 0.3, simd_distance(target, out.head[h]) / armLength(side)))
            }
        }
    }

    private static let folded: Float = 0.3   // hip to ankle or shoulder to wrist at its shortest, in limb lengths (ASSUMED)

    /// Two-bone IK. The middle joint starts on the side `from` has it and moves over to `pole` as the end moves away;
    /// it stays a hinge, and the upper bone takes the twist.
    private func bendLimb(_ l: (Int, Int, Int), to target: V3, pole: V3, swing: Float, from: Joints, _ now: Joints, _ set: inout [Int: simd_quatf]) {
        let a = simd_distance(rest[l.0], rest[l.1]), b = simd_distance(rest[l.1], rest[l.2]), whole = a + b
        func across(_ v: V3, _ u: V3) -> V3 { let w = v - u * simd_dot(v, u); return simd_length(w) > 1e-5 ? simd_normalize(w) : simd_normalize(simd_cross(u, abs(u.x) < 0.9 ? V3(1, 0, 0) : V3(0, 0, 1))) }
        func frame(_ u: V3, _ n: V3) -> simd_quatf { simd_quatf(simd_float3x3(u, n, simd_cross(u, n))) }
        let old = from.head[l.2] - from.head[l.0], u0 = simd_normalize(old), mid = from.head[l.1] - from.head[l.0]
        let bow = simd_length(mid - u0 * simd_dot(mid, u0)) / whole
        let to = target - now.head[l.0], u = simd_normalize(to), d = min(max(simd_length(to), abs(a - b) + 1e-4, min(Self.folded * whole, simd_length(old))), whole * 0.9995)   // never folded flat
        // a straight limb has no side of its own
        let p0 = across(simd_mix(across(pole, u0), across(mid, u0), V3(repeating: Self.smooth(0.01, 0.04, bow))), u0)
        let moved = Self.smooth(0.02, 0.4, simd_distance(to, old) / whole)
        let carried = simd_dot(u0, u) > -0.999 ? simd_quatf(from: u0, to: u).act(p0) : across(pole, u)
        var side = across(simd_mix(across(carried, u), across(pole, u), V3(repeating: moved)), u)
        side = simd_quatf(angle: swing * .pi / 180, axis: u).act(side)
        let c = min(max((a * a + d * d - b * b) / (2 * a * d), -1), 1), joint = (u * c + side * (1 - c * c).squareRoot()) * a
        let n0 = simd_cross(u0, p0), n = simd_cross(u, side)
        func hinge(_ i: Int, _ was: V3, _ goes: V3) -> simd_quatf {
            frame(simd_normalize(goes), across(n, simd_normalize(goes))) * frame(simd_normalize(was), across(n0, simd_normalize(was))).inverse * from.turn[i]
        }
        // the shoulder skin tears under the whole twist: half of it is left to the elbow
        let swung = simd_quatf(from: simd_normalize(mid), to: simd_normalize(joint)) * from.turn[l.0]
        set[l.0] = simd_dot(simd_normalize(mid), simd_normalize(joint)) > -0.99 ? simd_slerp(swung, hinge(l.0, mid, joint), 0.4) : hinge(l.0, mid, joint)
        set[l.1] = hinge(l.1, from.head[l.2] - from.head[l.1], u * d - joint)
    }

    // MARK: Expression

    private static let jawOpen: Float = 0.17   // radians; wider shows that these heads are black inside

    /// Moves the face joints. Distances are for an adult head and scale with it; all chosen by eye on renders.
    private func express(_ j: inout Joints, _ face: [String: Float]) {
        guard let head = roles["head"], roles["eyeL"] != nil else { return }
        let h = j.turn[head], k = headScale * 0.001   // millimetres
        func f(_ id: String) -> Float { (face[id] ?? 0) / 100 }
        func move(_ role: String, _ x: Float, _ y: Float, _ z: Float) { if let i = roles[role] { j.head[i] += h.act(V3(x, y, z) * k) } }
        let brows = f("brows"), frown = f("frown"), open = f("open"), smile = f("smile"), blink = f("blink")
        let yaw = (face["eyesX"] ?? 0) * .pi / 180, up = (face["eyesY"] ?? 0) * .pi / 180
        move("browMid", 0, 5 * brows - 4 * max(frown, 0) - 3 * min(frown, 0), 0)
        for (side, s) in [("L", Float(1)), ("R", -1)] {
            move("browIn" + side, -s * 2.5 * max(frown, 0), 6 * brows - 5.5 * frown, 0)
            move("browOut" + side, 0, 6 * brows + 2 * frown, 0)
            guard let eye = roles["eye" + side] else { continue }
            let eyeball = j.head[eye]
            j.turn[eye] = h * simd_quatf(angle: yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: -up, axis: V3(1, 0, 0)) * h.inverse * j.turn[eye]
            // lids slide over the eyeball; the upper one follows the eye up and down
            for (lid, shut, wide, follow) in [("lidTop", Float(0.88), Float(0.16), Float(0.5)), ("lidBottom", -0.22, -0.05, 0.25)] {
                guard let i = roles[lid + side] else { continue }
                let q = h * simd_quatf(angle: (blink > 0 ? shut : wide) * blink - follow * up * (1 - max(blink, 0)), axis: V3(1, 0, 0)) * h.inverse
                j.head[i] = eyeball + q.act(j.head[i] - eyeball)
                j.turn[i] = q * j.turn[i]
            }
            // blended skin sinks as it turns: a shut lid would show the eyeball through it
            move("eye" + side, 0, 0, -3 * Self.smooth(0.5, 0.85, blink))
            let happy = max(smile, 0), low = max(-smile, 0)
            move("mouth" + side, s * (8 * happy + 1 * low - 2 * open), 9.5 * happy - 5 * low, -5 * happy)
            move("mouthTop" + side, s * 3 * happy, 2.5 * happy - 1 * low, -1 * happy)
            move("mouthBottom" + side, s * 3 * happy, 2 * happy - 1.5 * low, -1 * happy)
            move("fold" + side, s * 3 * happy, 4 * happy - 1 * low, 1 * happy)
            move("cheek" + side, s * 1.5 * happy, 5 * happy, 2 * happy)
        }
    }

    // MARK: Mesh

    /// Linear blend skinning of the vertices `source` of the standing mesh, into `mesh`'s positions and normals.
    func deform(_ mesh: inout Mesh, source: [UInt32], by j: Joints) {
        let matrices: [simd_float4x4] = j.turn.indices.map { i in
            var m = simd_float4x4(j.turn[i])
            m.columns.3 = SIMD4(j.head[i] - j.turn[i].act(rest[i]), 1)
            return m
        }
        let n = source.count, chunk = 2048
        guard mesh.positions.count == n, mesh.normals.count == n else { return }
        matrices.withUnsafeBufferPointer { matrices in
        positions.withUnsafeBufferPointer { positions in
        normals.withUnsafeBufferPointer { normals in
        joints.withUnsafeBufferPointer { joints in
        weights.withUnsafeBufferPointer { weights in
        source.withUnsafeBufferPointer { source in
        mesh.positions.withUnsafeMutableBufferPointer { outP in
        mesh.normals.withUnsafeMutableBufferPointer { outN in
            // each chunk writes its own range
            nonisolated(unsafe) let (m, p, nr, jt, w, src, op, on) = (matrices, positions, normals, joints, weights, source, outP, outN)
            DispatchQueue.concurrentPerform(iterations: (n + chunk - 1) / chunk) { k in
                for i in k * chunk ..< min(n, (k + 1) * chunk) {
                    let v = Int(src[i]), b = jt[v], f = w[v]
                    var s = m[Int(b.x)] * f.x
                    if f.y > 0 { s += m[Int(b.y)] * f.y }
                    if f.z > 0 { s += m[Int(b.z)] * f.z }
                    if f.w > 0 { s += m[Int(b.w)] * f.w }
                    let q = s * SIMD4(p[v], 1), d = s * SIMD4(nr[v], 0)
                    op[i] = V3(q.x, q.y, q.z)
                    on[i] = simd_normalize(V3(d.x, d.y, d.z))
                }
            }
        }}}}}}}}
    }

    // MARK: Cache

    private static let files = Mutex<[URL: Skin?]>([:])
    private struct Key: Hashable { var folder: URL; var request: Request }
    private static let posed = Mutex<[Key: [CharacterAsset.Group]]>([:])

    /// nil for a character baked without skin data, or whose skin does not fit its standing mesh.
    static func load(_ a: CharacterAsset) -> Skin? {
        if let hit = files.withLock({ $0[a.folder] }) { return hit }
        var skin = (try? Data(contentsOf: a.folder.appending(path: "skin.bin"))).flatMap(parse)
        if let s = skin, a.groups(pose: "standing")?.allSatisfy({ $0.source.allSatisfy { Int($0) < s.positions.count } }) != true { skin = nil }
        skin?.addEyes(a)
        let out = skin
        files.withLock { _ = $0.updateValue(out, forKey: a.folder) }
        return out
    }

    /// MakeHuman heads have no face joints, but the eyeballs are a mesh of their own: each gets a joint at its middle.
    private mutating func addEyes(_ a: CharacterAsset) {
        guard roles["eyeL"] == nil, let head = roles["head"], parents.count < 254, let m = a.materials.firstIndex(where: { $0.name == "eyes" }),
              let ball = a.groups(pose: "standing")?.first(where: { $0.material == m }) else { return }
        for (role, s) in [("eyeL", Float(1)), ("eyeR", -1)] {
            let v = ball.source.map(Int.init).filter { positions[$0].x * s > 0 }
            guard let first = v.first else { return }
            let lo = v.reduce(positions[first]) { simd_min($0, positions[$1]) }, hi = v.reduce(positions[first]) { simd_max($0, positions[$1]) }
            let i = parents.count
            parents.append(head)
            rest.append((lo + hi) / 2)
            roles[role] = i
            for k in poses.keys { poses[k]!.turns.append(poses[k]!.turns[head]) }
            for k in v { (joints[k], weights[k]) = (SIMD4(UInt8(i), 0, 0, 0), SIMD4(1, 0, 0, 0)) }
        }
    }

    /// The standing groups bent into `request`, in the character's own space.
    func groups(_ a: CharacterAsset, _ request: Request) -> [CharacterAsset.Group]? {
        let key = Key(folder: a.folder, request: request)
        if let hit = Self.posed.withLock({ $0[key] }) { return hit }
        guard var groups = a.groups(pose: "standing"), let j = joints(request) else { return nil }
        for i in groups.indices { deform(&groups[i].mesh, source: groups[i].source, by: j) }
        // between poses (standing to seated) the feet are held to the floor
        if request.blend > 0, request.walk == 0, request.march == 0 {
            let floor = groups.flatMap { $0.mesh.positions.map(\.y) }.min() ?? 0
            for i in groups.indices { for v in groups[i].mesh.positions.indices { groups[i].mesh.positions[v].y -= floor } }
        }
        let out = groups
        // ponytail: cleared when full, so a paused frame is skinned once; an LRU if crowds ever repeat poses
        Self.posed.withLock { if $0.count >= 16 { $0 = [:] }; $0[key] = out }
        return out
    }
}
