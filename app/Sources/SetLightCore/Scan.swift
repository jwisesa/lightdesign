import Foundation
import Synchronization
import simd

/// Lining an imported scan up with the room: level floor, align wall, set scale, fit room.
public enum Scan {
    public static let patchRadiusM = 0.25, patchAngleDeg = 25.0
    public static let note = "Bounce is estimated from a box the size of the scan; the scan itself does not reflect light (ASSUMED approximation)."

    public struct Hit: Equatable, Sendable { public var point, normal: SIMD3<Double> }   // world; normal faces the ray

    private static func scene(_ p: PropInstance) -> (model: ImportedModel, toWorld: simd_float4x4)? {
        guard let path = ImportedModel.path(p.asset), let m = ImportedModel.cached(path) else { return nil }
        return (m, SceneMeshes.modelTransform(p, m, path: path))
    }

    private static func apply(_ m: simd_float4x4, _ v: SIMD3<Float>) -> SIMD3<Float> {
        let q = m * SIMD4(v, 1)
        return SIMD3(q.x, q.y, q.z)
    }

    /// The nearest triangle of the model under the ray.
    // ponytail: a linear scan, a few ms for 500k triangles; add a BVH if picking has to follow the mouse.
    public static func hit(_ ray: Ray, _ p: PropInstance) -> Hit? {
        guard let (model, m) = scene(p) else { return nil }
        let inverse = m.inverse
        let o = apply(inverse, SIMD3<Float>(ray.origin))
        let d4 = inverse * SIMD4(SIMD3<Float>(ray.direction), 0)
        let d = SIMD3(d4.x, d4.y, d4.z)
        var best = Float.infinity
        var face: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)?
        for part in model.parts {
            let v = part.mesh.positions, i = part.mesh.indices
            for t in stride(from: 0, to: i.count - 2, by: 3) {
                let a = v[Int(i[t])], e1 = v[Int(i[t + 1])] - a, e2 = v[Int(i[t + 2])] - a
                let h = simd_cross(d, e2), det = simd_dot(e1, h)
                if det == 0 { continue }
                let s = o - a, u = simd_dot(s, h) / det
                if u < 0 || u > 1 { continue }
                let q = simd_cross(s, e1), w = simd_dot(d, q) / det
                if w < 0 || u + w > 1 { continue }
                let at = simd_dot(e2, q) / det
                if at > 0, at < best { best = at; face = (a, a + e1, a + e2) }
            }
        }
        guard let face else { return nil }
        let a = apply(m, face.0)
        var n = SIMD3<Double>(simd_cross(apply(m, face.1) - a, apply(m, face.2) - a))
        guard simd_length(n) > 0 else { return nil }
        n = simd_normalize(n)
        if simd_dot(n, ray.direction) > 0 { n = -n }
        // `best` is in units of the world direction, whatever the model's scale
        return Hit(point: ray.origin + ray.direction * Double(best), normal: n)
    }

    /// Area-weighted normal and mean point of the triangles around the hit that face nearly the same way.
    /// The one triangle clicked is noisy in a real scan, so the angle test is repeated about the mean found:
    /// first a wide 60 degrees (a perpendicular wall stays out), then `patchAngleDeg` twice.
    public static func plane(_ h: Hit, _ p: PropInstance) -> Hit {
        guard let (model, m) = scene(p) else { return h }
        let centre = SIMD3<Float>(h.point)
        let radius = Float(patchRadiusM)
        var near: [(normal: SIMD3<Float>, mid: SIMD3<Float>)] = []   // normal length = twice the area
        for part in model.parts {
            let v = part.mesh.positions, i = part.mesh.indices
            for t in stride(from: 0, to: i.count - 2, by: 3) {
                let a = apply(m, v[Int(i[t])]), b = apply(m, v[Int(i[t + 1])]), c = apply(m, v[Int(i[t + 2])])
                let mid = (a + b + c) / 3
                if simd_distance(mid, centre) <= radius { near.append((simd_cross(b - a, c - a), mid)) }
            }
        }
        var out = h
        for angle in [60, patchAngleDeg, patchAngleDeg] {
            let facing = SIMD3<Float>(out.normal), limit = Float(cos(angle * .pi / 180))
            var normal = SIMD3<Float>.zero, point = SIMD3<Float>.zero, area: Float = 0
            for t in near {
                let size = simd_length(t.normal)
                if size <= 0 { continue }
                let d = simd_dot(t.normal, facing) / size
                if abs(d) < limit { continue }
                normal += d < 0 ? -t.normal : t.normal
                point += t.mid * size
                area += size
            }
            guard area > 0, simd_length(normal) > 0 else { return out }
            out = Hit(point: SIMD3<Double>(point / area), normal: simd_normalize(SIMD3<Double>(normal)))
        }
        return out
    }

    /// Turns the scan so the picked surface is level and puts it on the floor.
    public static func levelFloor(_ h: Hit, _ p: inout PropInstance) {
        guard let (model, m) = scene(p), let path = ImportedModel.path(p.asset) else { return }
        let fit = plane(h, p)
        let inModel = apply(m.inverse, SIMD3<Float>(fit.point))
        // the rotation is applied before the yaw, so undo the yaw on the normal
        let local = simd_quatd(angle: -p.yawDeg * .pi / 180, axis: [0, 1, 0]).act(fit.normal)
        let turn = simd_quatd(from: simd_normalize(local), to: [0, 1, 0])
        let old = p.align.map { simd_quatd(ix: $0[0], iy: $0[1], iz: $0[2], r: $0[3]) } ?? simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        let q = simd_normalize(turn * old)
        p.align = [q.imag.x, q.imag.y, q.imag.z, q.real]
        p.lift = nil
        p.lift = -Double(apply(SceneMeshes.modelTransform(p, model, path: path), inModel).y) + p.position.y
    }

    /// Turns the scan about the vertical so the picked wall faces along X or Z.
    public static func alignWall(_ h: Hit, _ p: inout PropInstance) {
        let n = plane(h, p).normal
        guard hypot(n.x, n.z) > 0.1 else { return }   // a floor has no heading
        let heading = atan2(n.x, n.z) * 180 / .pi
        let turn = (heading / 90).rounded() * 90 - heading
        p.yawDeg = (p.yawDeg + turn).remainder(dividingBy: 360)
    }

    /// The two picked points are really `realM` apart.
    public static func setScale(_ a: SIMD3<Double>, _ b: SIMD3<Double>, realM: Double, _ p: inout PropInstance) {
        let measured = simd_distance(a, b)
        guard measured > 1e-6, realM > 0, realM.isFinite else { return }
        let old = p.scale ?? 1
        let new = min(max(old * (realM / measured), PropInstance.scaleRange.lowerBound), PropInstance.scaleRange.upperBound)
        p.scale = new
        if let l = p.lift { p.lift = l * (new / old) }
    }
}

public extension SceneDocument {
    /// The room becomes an unseen box the size of the scan, for bounce; the scan is centred in it and locked.
    mutating func fitRoom(toScan id: UUID, _ c: Catalog) {
        guard let p = prop(id), p.isImport else { return }
        let size = c.propSize(p)
        room.width = min(max(size.x, 1), 50)
        room.depth = min(max(size.z, 1), 50)
        room.height = min(max(size.y + min(p.lift ?? 0, 0), 1), 20)
        (room.walls, room.windows, room.skyLuminance, room.cyc, room.outdoor, room.invisible) = (nil, nil, nil, nil, nil, true)
        updateProp(id) { $0.position = .zero; $0.locked = true }
    }
}

extension ImportedModel {
    private static let turned = Mutex<[String: Bounds]>([:])

    /// Bounds of the model turned by `q`, file units.
    func bounds(turned q: simd_quatd, path: String) -> Bounds {
        let key = "\(path) \(q.vector) \(size) \(triangles)"
        if let hit = Self.turned.withLock({ $0[key] }) { return hit }
        let m = simd_float3x3(simd_quatf(vector: SIMD4<Float>(q.vector)))
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for part in parts { for v in part.mesh.positions { let r = m * v; lo = simd_min(lo, r); hi = simd_max(hi, r) } }
        let out = Bounds(min: SIMD3<Double>(lo), max: SIMD3<Double>(hi))
        Self.turned.withLock { if $0.count > 64 { $0 = [:] }; $0[key] = out }
        return out
    }
}
