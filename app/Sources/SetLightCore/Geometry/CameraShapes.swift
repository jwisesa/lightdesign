import Foundation
import simd

/// One entry of data/camera_bodies.json: the body class and its published width, height and length (along the lens).
public struct CameraShape: Decodable, Hashable, Sendable {
    public enum Kind: String, Decodable, Sendable { case cinema, mirrorless, camcorder, film }
    public var id: String
    public var kind: Kind
    public var sizeMm: [Double]?        // nil = not published, the class default is ASSUMED
    public var source, note: String?

    private enum CodingKeys: String, CodingKey { case id, kind = "class", sizeMm, source, note }

    public init(id: String, kind: Kind = .cinema, sizeMm: [Double]? = nil) { (self.id, self.kind, self.sizeMm) = (id, kind, sizeMm) }

    public var isAssumedSize: Bool { sizeMm?.count != 3 || !(sizeMm ?? []).allSatisfy { $0 > 10 && $0 < 1000 } }

    /// Width, height, length in metres. Class defaults are ASSUMED.
    public var size: SIMD3<Float> {
        if !isAssumedSize, let s = sizeMm { return SIMD3(Float(s[0]), Float(s[1]), Float(s[2])) / 1000 }
        return switch kind {
        case .cinema: [0.15, 0.15, 0.20]
        case .mirrorless: [0.135, 0.095, 0.08]
        case .camcorder: [0.15, 0.15, 0.22]
        case .film: [0.18, 0.25, 0.35]
        }
    }

    /// Lens barrel length and radius, ASSUMED per class.
    var lens: (length: Float, radius: Float) {
        switch kind {
        case .mirrorless: (0.08, 0.036)
        case .camcorder: (0.14, 0.048)
        case .cinema, .film: (0.16, 0.055)
        }
    }
}

public enum CameraSupport: String, CaseIterable, Sendable {
    case tripod, dolly, handheld
    public var label: String { switch self { case .tripod: "Tripod"; case .dolly: "Dolly + track"; case .handheld: "Handheld / shoulder" } }
}

public extension CameraRig {
    var supportKind: CameraSupport? { support.flatMap(CameraSupport.init) }
}

public extension Catalog {
    func cameraShape(_ rig: CameraRig) -> CameraShape { cameraShapes.first { $0.id == rig.bodyId } ?? CameraShape(id: rig.bodyId) }
}

/// Procedural camera and support. The entrance pupil is `rig.position`; everything of the camera sits behind it,
/// so the camera never sees itself. Proportions of lens, matte box, handles and supports are ASSUMED.
enum CameraShapes {
    /// The lens front, behind the pupil.
    static let front: Float = 0.02

    private static func box(_ size: V3, _ at: V3) -> Mesh { Prim.box(size: size).transformed(by: Prim.translation(at)) }
    private static func rod(_ a: V3, _ b: V3, _ r: Float) -> Mesh { Prim.cylinder(from: a, to: b, radius: r) }

    /// Body, lens and matte box in camera space: x right, y up, z forward.
    static func local(_ shape: CameraShape) -> Mesh {
        let s = shape.size, w = s.x, h = s.y, d = s.z, lens = shape.lens
        let back = -front - lens.length, z = back - d / 2          // body front and centre
        let r = min(lens.radius, h / 2)
        var parts = [box(s, V3(0, 0, z)), rod(V3(0, 0, back), V3(0, 0, -front), r)]
        func matteBox() {
            parts += [box(V3(0.15, 0.12, 0.06), V3(0, 0, -front - 0.03)),
                      box(V3(0.15, 0.006, 0.07), V3(0, 0.085, -front - 0.04))]   // top flag
        }
        func handle(_ length: Float) {
            let y = h / 2 + 0.05
            parts += [rod(V3(0, h / 2, z + length / 2), V3(0, y, z + length / 2), 0.01), rod(V3(0, h / 2, z - length / 2), V3(0, y, z - length / 2), 0.01),
                      rod(V3(0, y, z + length / 2), V3(0, y, z - length / 2), 0.014)]
        }
        switch shape.kind {
        case .cinema:
            matteBox()
            handle(d * 0.7)
            parts += [box(V3(w * 0.75, h * 0.7, 0.07), V3(0, 0, back - d - 0.035)),                                   // battery
                      rod(V3(-w / 2 - 0.035, h * 0.2, z + d * 0.3), V3(-w / 2 - 0.035, h * 0.2, z - d * 0.4), 0.028)]  // viewfinder
        case .mirrorless:
            parts += [box(V3(w * 0.32, h * 0.2, d * 0.7), V3(0, h * 0.6, z)),                                         // viewfinder hump
                      box(V3(w * 0.22, h * 0.9, 0.035), V3(w * 0.38, -h * 0.03, back + 0.015))]                       // hand grip
        case .camcorder:
            handle(d * 0.85)
            parts += [rod(V3(0, 0, -front - 0.05), V3(0, 0, -front), r * 1.25),                                        // hood
                      rod(V3(-w * 0.35, h / 2 + 0.05, back + 0.1), V3(-w * 0.35, h / 2 + 0.05, back - 0.06), 0.015),  // microphone
                      rod(V3(-w / 2 - 0.03, h * 0.25, z - d * 0.2), V3(-w / 2 - 0.03, h * 0.25, z - d * 0.6), 0.03),  // eyepiece
                      box(V3(w * 0.6, h * 0.5, 0.06), V3(0, -h * 0.1, back - d - 0.03))]
        case .film:
            matteBox()
            // coaxial magazine on top
            let y = h / 2 + 0.11
            parts += [rod(V3(-0.05, y, z - d * 0.15), V3(0.05, y, z - d * 0.15), 0.12), box(V3(0.09, 0.08, 0.12), V3(0, h / 2 + 0.02, z - d * 0.15)),
                      rod(V3(-w / 2 - 0.04, h * 0.2, z + d * 0.2), V3(-w / 2 - 0.04, h * 0.2, z - d * 0.5), 0.032)]
        }
        return .merged(parts)
    }

    static func body(_ rig: CameraRig, _ shape: CameraShape) -> Mesh {
        let (fwd, right, up) = SceneMeshes.cameraBasis(rig)
        // right, up, forward is a mirrored frame: flip the winding back
        var m = local(shape).transformed(by: Prim.affine(x: right, y: up, z: fwd, origin: SceneMeshes.f3(rig.position)))
        for i in stride(from: 0, to: m.indices.count - 2, by: 3) { m.indices.swapAt(i + 1, i + 2) }
        return m
    }

    /// Where the support meets the camera: under the middle of the body.
    static func mount(_ rig: CameraRig, _ shape: CameraShape) -> V3 {
        let (fwd, _, up) = SceneMeshes.cameraBasis(rig)
        return SceneMeshes.f3(rig.position) - fwd * (front + shape.lens.length + shape.size.z / 2) - up * (shape.size.y / 2)
    }

    /// The track: unit direction, centre on the floor and length. It covers every camera key, so a move stays on it.
    static func track(_ doc: SceneDocument, _ shape: CameraShape) -> (axis: V3, centre: V3, length: Float) {
        let axis = SceneMeshes.lightForward(yawDeg: doc.camera.trackYawDeg ?? doc.camera.yawDeg, tiltDeg: 0)
        var rigs = [doc.camera]
        rigs += (doc.animation?.camera ?? []).map { k in
            var r = doc.camera
            (r.position, r.yawDeg, r.pitchDeg) = (k.position, k.yawDeg, k.pitchDeg)
            return r
        }
        // the rails stay where the first key puts them
        var base = mount(rigs.count > 1 ? rigs[1] : rigs[0], shape)
        base.y = 0
        let along = rigs.map { simd_dot(mount($0, shape) - base, axis) }
        let lo = along.min()!, hi = along.max()!
        let length = max(2.438, hi - lo + 1.4)   // 8 ft (ASSUMED, as data/gear.json)
        return (axis, base + axis * ((lo + hi) / 2), length)
    }

    /// Stands, rails and the operator, in world space. Each mesh with its albedo.
    static func support(_ doc: SceneDocument, _ shape: CameraShape) -> [(Mesh, Float)] {
        guard let kind = doc.camera.supportKind else { return [] }
        let rig = doc.camera, top = mount(rig, shape)
        let fwd = SceneMeshes.lightForward(yawDeg: rig.yawDeg, tiltDeg: 0), right = simd_cross(fwd, V3(0, 1, 0))
        let yaw = atan2(fwd.x, fwd.z)
        let apex = V3(top.x, max(0.02, top.y - 0.09), top.z)
        let head: [Mesh] = [box(V3(0.11, max(0.02, top.y - apex.y), 0.11), (top + apex) / 2),
                            rod(apex + V3(0, 0.03, 0), apex - fwd * 0.38 - right * 0.1 - V3(0, 0.08, 0), 0.012)]   // pan handle
        switch kind {
        case .tripod:
            var legs: [Mesh] = []
            let reach = min(0.55, max(0.22, apex.y * 0.4))
            for k in 0..<3 {
                let a = yaw + Float(k) * 2 * .pi / 3
                let foot = V3(apex.x + sin(a) * reach, 0, apex.z + cos(a) * reach)
                legs.append(rod(foot, apex, 0.022))
                legs.append(rod(simd_mix(foot, apex, V3(repeating: 0.2)), V3(apex.x, apex.y * 0.2, apex.z), 0.008))   // spreader
            }
            return [(.merged(head), 0.1), (.merged(legs), 0.2)]
        case .dolly:
            let t = track(doc, shape)
            let side = V3(t.axis.z, 0, -t.axis.x)
            func place(_ at: V3) -> simd_float4x4 { Prim.affine(x: side, y: V3(0, 1, 0), z: t.axis, origin: at) }
            let rails = SceneMeshes.gearMesh(kind: .track, size: V3(0.7, 0.08, t.length)).transformed(by: place(t.centre))
            let under = V3(top.x, 0, top.z)
            let seat = t.centre + t.axis * simd_dot(under - t.centre, t.axis)
            let platform = SceneMeshes.gearMesh(kind: .dolly, size: V3(0.76, 0.25, 1.22)).transformed(by: place(seat + V3(0, 0.08, 0)))
            var column = head
            if apex.y > 0.33 { column.append(rod(V3(seat.x, 0.33, seat.z), apex, 0.05)) }
            return [(rails, 0.2), (platform, 0.1), (.merged(column), 0.15)]
        case .handheld:
            let s = shape.size
            let (f, r, up) = SceneMeshes.cameraBasis(rig)
            let p = SceneMeshes.f3(rig.position), grips = front + shape.lens.length + 0.03
            var parts: [Mesh] = [rod(top - f * (s.z * 0.45) - up * 0.02, top - f * (s.z * 0.1) - up * 0.02, 0.045)]   // shoulder pad
            for side: Float in [-1, 1] {
                let hold = p - f * grips + r * (side * (s.x / 2 + 0.05)) - up * (s.y / 2 + 0.08)
                parts += [rod(hold, hold + up * 0.09, 0.018), rod(hold + up * 0.09, top + f * (s.z * 0.3), 0.007)]
            }
            var out: [(Mesh, Float)] = [(.merged(parts), 0.08)]
            if rig.position.y >= 1 {   // an operator, lens at about eye level; kneeling is not modelled
                var m = Mannequin()
                m.heightM = min(2, max(1.4, rig.position.y / 0.93))
                m.yawDeg = Double(yaw) * 180 / .pi
                let at = top - fwd * 0.1 - right * 0.16
                m.position = SIMD3(Double(at.x), 0, Double(at.z))
                out.append((SceneMeshes.mannequinMesh(m), 0.12))
            }
            return out
        }
    }
}
