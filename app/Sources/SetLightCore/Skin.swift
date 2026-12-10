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

    func joints(_ r: Request) -> Joints? {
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
        var out = solve(local, root: root, extra: extra)
        guard r.walk > 0 || r.march > 0 else { return out }

        // ankle targets, then drop the hips until both are within reach, then two-bone IK
        let leg = legLength
        var legs: [(thigh: Int, calf: Int, foot: Int, target: V3, pitch: Float)] = []
        var drop: Float = 0
        for (side, offset) in [("L", Float(0)), ("R", 0.5)] {
            guard let t = roles["thigh" + side], let c = roles["calf" + side], let f = roles["foot" + side] else { return out }
            var target = out.head[f], pitch: Float = 0
            if r.walk > 0 {
                let g = Self.gait(r.walkCycles + offset, leg: leg)
                // the stride is centred under the hip, wherever the standing foot is
                target.z += r.walk * (out.head[t].z + g.z - target.z)
                target.y += r.walk * g.y
                pitch = r.walk * g.pitch
            }
            target.y += r.march * 0.07 * leg * max(0, sin(2 * .pi * (r.marchCycles + offset)))
            let reach = 0.998 * (simd_distance(rest[t], rest[c]) + simd_distance(rest[c], rest[f]))
            let flat = simd_length(SIMD2(target.x - out.head[t].x, target.z - out.head[t].z))
            drop = max(drop, out.head[t].y - (target.y + max(0, reach * reach - flat * flat).squareRoot()))
            legs.append((t, c, f, target, pitch))
        }
        root.y -= drop
        for i in out.head.indices { out.head[i].y -= drop }
        var set: [Int: simd_quatf] = [:]
        for l in legs {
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
        out = solve(local, root: root, extra: extra, set: set)
        return out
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
        let out = skin
        files.withLock { _ = $0.updateValue(out, forKey: a.folder) }
        return out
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
