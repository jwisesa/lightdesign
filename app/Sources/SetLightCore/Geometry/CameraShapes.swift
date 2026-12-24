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
    case tripod, hiHat, slider, motorSlider, dolly, fisher10, peeWee, motorDolly, danaDolly, westernDolly, skater, jib, gimbal, steadicam, handheld
    public var label: String {
        switch self {
        case .tripod: "Tripod"
        case .hiHat: "Hi-hat"
        case .slider: "Slider"
        case .dolly: "Doorway dolly + track"
        case .fisher10: "Fisher 10 (lift) + track"
        case .peeWee: "Super PeeWee III+ (lift) + track"
        case .motorDolly: "Motorized dolly + track"
        case .danaDolly: "Dana dolly"
        case .westernDolly: "Western dolly"
        case .skater: "Skater dolly"
        case .motorSlider: "Motorized slider"
        case .jib: "Jib arm"
        case .gimbal: "Gimbal"
        case .steadicam: "Steadicam"
        case .handheld: "Handheld / shoulder"
        }
    }

    /// Lens heights the rig can work at, m. Typical values, ASSUMED: no maker's model is implied.
    public var lensHeightM: ClosedRange<Double> {
        switch self {
        case .tripod: 0.6...2.0
        case .hiHat: 0.15...0.6
        case .slider: 0.2...1.9
        case .dolly, .motorDolly, .westernDolly: 0.6...1.9
        // published camera mount range (0.35-1.59 m, 0.75-1.51 m) plus head and camera to the lens, 0.25 m ASSUMED
        case .fisher10: 0.6...1.84
        case .peeWee: 1.0...1.76
        case .danaDolly: 0.3...2.0
        case .skater: 0.1...0.6
        case .motorSlider: 0.2...1.9
        case .jib: 0.3...3.0
        case .gimbal: 0.4...2.1
        case .steadicam: 0.6...2.0
        case .handheld: 0.4...2.0
        }
    }

    /// Longest straight move between two camera keys, m (ASSUMED typical). nil: not limited by the rig.
    public var travelM: Double? {
        switch self {
        case .tripod, .hiHat: 0.05
        case .slider, .motorSlider: 1.0
        case .danaDolly: 2.2   // on 8 ft pipe, less the carriage (ASSUMED)
        case .jib: 3.0
        case .dolly, .fisher10, .peeWee, .motorDolly, .westernDolly, .skater, .gimbal, .steadicam, .handheld: nil
        }
    }

    /// How far the rig can raise or lower the lens during a take, m. nil: not limited by the rig.
    public var riseM: Double? {
        switch self {
        case .fisher10: 1.19   // beam travel, spec sheet as listed by rental houses
        case .peeWee: 0.77     // boom travel, chapman-leonard.com, 90 degree position
        case .dolly, .motorDolly, .danaDolly, .westernDolly, .skater, .slider, .motorSlider: 0.05
        case .tripod, .hiHat, .jib, .gimbal, .steadicam, .handheld: nil
        }
    }

    /// Top speed of the motor, m/s. ASSUMED typical: no maker's figure was found.
    public var maxSpeedMS: Double? {
        switch self {
        case .motorSlider: 0.5
        case .motorDolly: 1.5
        default: nil
        }
    }

    /// Average speed "+ Position" times a move with, m/s. ASSUMED, a comfortable pace; `CameraRig.moveSpeedMS` overrides it.
    /// nil: the rig only pans and tilts.
    public var averageSpeedMS: Double? {
        switch self {
        case .tripod, .hiHat: nil
        case .slider, .motorSlider: 0.25
        case .dolly, .fisher10, .peeWee, .motorDolly, .danaDolly, .westernDolly, .skater, .jib: 0.5
        case .gimbal, .steadicam: 1.2
        case .handheld: 1.0
        }
    }

    public var usesTrack: Bool { [.dolly, .fisher10, .peeWee, .motorDolly].contains(self) }

    /// What a grip would object to before the take. nil when the shot is within the rig's range.
    public func warning(_ doc: SceneDocument) -> String? {
        let moves = doc.cameraKeys   // this camera's own: another one stands on its own rig
        let keys = [doc.camera.position] + moves.map(\.position)
        let r = lensHeightM
        if let y = keys.map(\.y).first(where: { !r.contains($0) }) {
            return String(format: "Lens at %.2f m. %@ works at about %.2f to %.2f m.", y, label, r.lowerBound, r.upperBound)
        }
        let ys = keys.map(\.y), rise = ys.max()! - ys.min()!
        if let most = riseM, rise > most {
            return most < 0.1 ? String(format: "The lens changes height by %.2f m, but a %@ cannot go up or down during the take.", rise, label)
                : String(format: "The lens rises %.2f m. %@ lifts about %.2f m.", rise, label, most)
        }
        if let top = maxSpeedMS, let v = moves.indices.dropLast().map({ Interpolate.peakSpeed(moves, $0) }).max(), v > top + 1e-6 {
            return String(format: "The move peaks at about %.1f m/s. %@ does about %.1f m/s (ASSUMED). Give it more time.", v, label, top)
        }
        guard let limit = travelM else { return nil }
        let far = keys.flatMap { a in keys.map { simd_distance(a, $0) } }.max() ?? 0
        guard far > limit else { return nil }
        return limit < 0.1 ? String(format: "The camera moves %.2f m, but a %@ only pans and tilts.", far, label.lowercased())
            : String(format: "The move is %.2f m. %@ covers about %.1f m.", far, label, limit)
    }
}

public extension CameraRig {
    var supportKind: CameraSupport? { support.flatMap(CameraSupport.init) }
    /// Average speed of a new camera move, m/s; nil on a rig that only pans and tilts. 0.5 without a rig (ASSUMED, as a dolly).
    var moveSpeed: Double? {
        guard let kind = supportKind else { return moveSpeedMS ?? 0.5 }
        return kind.averageSpeedMS.map { moveSpeedMS ?? $0 }
    }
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
        func legs(at apex: V3, spread: Float = 0.4) -> Mesh {
            var parts: [Mesh] = []
            let reach = min(0.55, max(0.22, apex.y * spread))
            for k in 0..<3 {
                let a = yaw + Float(k) * 2 * .pi / 3
                let foot = V3(apex.x + sin(a) * reach, 0, apex.z + cos(a) * reach)
                parts.append(rod(foot, apex, 0.022))
                parts.append(rod(simd_mix(foot, apex, V3(repeating: 0.2)), V3(apex.x, apex.y * 0.2, apex.z), 0.008))   // spreader
            }
            return .merged(parts)
        }
        /// An operator behind the camera; below standing height, only braced legs.
        func operatorMesh(back: Float) -> Mesh {
            let at = top - fwd * back
            guard rig.position.y >= 1 else {
                let hip = V3(at.x, max(0.1, top.y * 0.8), at.z)
                return .merged([-1, 1].map { rod(V3(at.x, 0, at.z) + right * ($0 * 0.18), hip, 0.06) })
            }
            var m = Mannequin()
            m.heightM = min(2, max(1.4, rig.position.y / 0.93))
            m.yawDeg = Double(yaw) * 180 / .pi
            m.position = SIMD3(Double(at.x), 0, Double(at.z))
            return SceneMeshes.mannequinMesh(m)
        }
        switch kind {
        case .tripod:
            return [(.merged(head), 0.1), (legs(at: apex), 0.2)]
        case .hiHat:
            // a plate on three short legs; anything higher stands on boxes
            let plate = min(apex.y, 0.16)
            var parts = [legs(at: V3(apex.x, plate, apex.z), spread: 1.4)]
            if apex.y > plate + 0.02 { parts.append(box(V3(0.3, apex.y - plate, 0.3), V3(apex.x, (apex.y + plate) / 2, apex.z))) }
            return [(.merged(head), 0.1), (.merged(parts), 0.25)]
        case .slider, .motorSlider, .danaDolly:
            let y = max(0.03, apex.y - 0.03), c = V3(apex.x, y, apex.z), half: Float = kind == .danaDolly ? 1.22 : 0.6
            let gauge: Float = kind == .danaDolly ? 0.15 : 0.05
            var rails: [Mesh] = [-1, 1].map { rod(c - right * half + fwd * ($0 * gauge), c + right * half + fwd * ($0 * gauge), kind == .danaDolly ? 0.021 : 0.012) }
            if kind == .motorSlider {
                let m = c + right * (half + 0.07)
                rails += [rod(m - fwd * 0.05, m + fwd * 0.05, 0.04)]
            }
            for end: Float in [-1, 1] {
                let e = c + right * (end * half)
                rails += [rod(e - fwd * 0.07, e + fwd * 0.07, 0.02), rod(V3(e.x, 0, e.z), e, 0.016)]
            }
            return [(.merged(head), 0.1), (.merged(rails), 0.2)]
        case .jib:
            let pivot = V3(top.x, min(max(apex.y, 0.3), 1.2), top.z) - fwd * 1.6
            let rear = pivot - (apex - pivot) * 0.35
            let low = V3(rear.x, max(0.15, rear.y), rear.z)
            let arm: [Mesh] = [rod(low, apex, 0.03), box(V3(0.22, 0.22, 0.22), low)]
            return [(.merged(head + arm), 0.12), (legs(at: pivot), 0.2)]
        case .gimbal:
            let grip = top - V3(0, 0.06, 0), w = shape.size.x / 2 + 0.07
            var parts: [Mesh] = [rod(grip - right * w, grip + right * w, 0.012)]
            for side: Float in [-1, 1] {
                let h = grip + right * (side * w)
                parts.append(rod(h - V3(0, 0.07, 0), h + V3(0, 0.08, 0), 0.02))
                if rig.position.y >= 1 { parts.append(rod(h, top - fwd * 0.42 + right * (side * 0.2) - V3(0, 0.18, 0), 0.03)) }   // the operator's arm
            }
            return [(.merged(parts), 0.08), (operatorMesh(back: 0.45), 0.12)]
        case .steadicam:
            let foot = V3(top.x, max(0.08, top.y - 0.6), top.z), vest = V3(top.x, max(0.1, top.y - 0.35), top.z)
            let parts: [Mesh] = [rod(top, foot, 0.016), box(V3(0.18, 0.1, 0.12), foot),
                                 rod(vest, vest - fwd * 0.2 + right * 0.12, 0.022), rod(vest - fwd * 0.2 + right * 0.12, vest - fwd * 0.38, 0.022)]
            return [(.merged(parts), 0.08), (operatorMesh(back: 0.48), 0.12)]
        case .westernDolly, .skater:
            let western = kind == .westernDolly
            let r: Float = western ? 0.13 : 0.035, deck = min(apex.y, western ? 0.33 : 0.1)
            let w: Float = western ? 0.7 : 0.3, d: Float = western ? 1.1 : 0.35
            let under = V3(top.x, 0, top.z)
            var parts: [Mesh] = [Prim.box(size: V3(w, 0.04, d)).transformed(by: Prim.affine(x: right, y: V3(0, 1, 0), z: fwd, origin: under + V3(0, deck - 0.02, 0)))]
            for x: Float in [-1, 1] {
                for z: Float in [-1, 1] {
                    let hub = under + right * (x * w / 2) + fwd * (z * (d / 2 - r)) + V3(0, r, 0)
                    parts.append(rod(hub, hub + right * (x * (western ? 0.08 : 0.03)), r))
                }
            }
            var column = head
            if apex.y > deck + 0.02 { column.append(rod(V3(top.x, deck, top.z), apex, western ? 0.05 : 0.025)) }
            return [(.merged(parts), 0.12), (.merged(column), 0.15)]
        case .fisher10, .peeWee:
            let t = track(doc, shape)
            let side = V3(t.axis.z, 0, -t.axis.x)
            func place(_ at: V3) -> simd_float4x4 { Prim.affine(x: side, y: V3(0, 1, 0), z: t.axis, origin: at) }
            let rails = SceneMeshes.gearMesh(kind: .track, size: V3(0.7, 0.08, t.length)).transformed(by: place(t.centre))
            let under = V3(top.x, 0, top.z)
            let big = kind == .fisher10
            let length: Float = big ? 1.41 : 1.0, width: Float = big ? 0.67 : 0.52   // Fisher: published; PeeWee ASSUMED
            let onTrack = t.centre + t.axis * simd_dot(under - t.centre, t.axis)
            let seat = onTrack - t.axis * (length * 0.35)
            let deck: Float = min(apex.y, big ? 0.55 : 0.48)
            var chassis: [Mesh] = [box(V3(width, deck - 0.14, length), V3(0, (deck + 0.14) / 2, 0)).transformed(by: place(seat))]
            for x: Float in [-1, 1] {
                for z: Float in [-1, 1] {
                    let hub = seat + side * (x * 0.31) + t.axis * (z * length * 0.38) + V3(0, 0.17, 0)
                    chassis.append(rod(hub, hub + side * (x * 0.07), 0.09))
                }
            }
            let pivot = seat - t.axis * (length * 0.3) + V3(0, deck, 0)
            var arm = head
            arm += [rod(pivot, apex, big ? 0.07 : 0.055),
                    rod(seat - t.axis * (length / 2) + V3(0, deck, 0), seat - t.axis * (length / 2 + 0.05) + V3(0, min(deck + 0.45, apex.y + 0.1), 0), 0.02)]   // push bar
            return [(rails, 0.2), (.merged(chassis), big ? 0.12 : 0.08), (.merged(arm), 0.15)]
        case .dolly, .motorDolly:
            let t = track(doc, shape)
            let side = V3(t.axis.z, 0, -t.axis.x)
            func place(_ at: V3) -> simd_float4x4 { Prim.affine(x: side, y: V3(0, 1, 0), z: t.axis, origin: at) }
            let rails = SceneMeshes.gearMesh(kind: .track, size: V3(0.7, 0.08, t.length)).transformed(by: place(t.centre))
            let under = V3(top.x, 0, top.z)
            let seat = t.centre + t.axis * simd_dot(under - t.centre, t.axis)
            let platform = SceneMeshes.gearMesh(kind: .dolly, size: V3(0.76, 0.25, 1.22)).transformed(by: place(seat + V3(0, 0.08, 0)))
            var column = head
            if kind == .motorDolly { column.append(box(V3(0.28, 0.16, 0.22), V3(0, 0.41, -0.45)).transformed(by: place(seat))) }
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
