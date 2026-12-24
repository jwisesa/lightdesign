import CoreGraphics
import Foundation
import simd

// Selection, picking, gizmo and navigation maths for the third eye. No UI types.

public enum Selection: Hashable, Sendable {
    case camera, character, person(UUID), room, light(UUID), prop(UUID), grip(UUID), wall(UUID)

    public var isProp: Bool { if case .prop = self { true } else { false } }
    /// The first character or one of the others.
    public var isCharacter: Bool { switch self { case .character, .person: true; default: false } }

    /// Key into the document's `hidden`, `locked` and `names`.
    public var key: String {
        switch self {
        case .camera: "camera"
        case .character: "character"
        case .room: "room"
        case .person(let id), .light(let id), .prop(let id), .grip(let id), .wall(let id): id.uuidString
        }
    }
}

public extension SceneDocument {
    /// A hidden wall is one taken out for the shot (`Wall.wild`).
    func isHidden(_ s: Selection) -> Bool {
        if case .wall = s { return wallIndex(s).map { room.wallList[$0].wild == true } ?? false }
        return hidden?.contains(s.key) ?? false
    }
    var visibleLights: [LightInstance] { lights.filter { !isHidden(.light($0.id)) } }

    mutating func toggleHidden(_ s: Selection) {
        if case .wall = s {
            if let i = wallIndex(s) { _ = room.updateWall(i) { $0.wild = $0.wild == true ? nil : true } }
            return
        }
        var set = hidden ?? []
        if let i = set.firstIndex(of: s.key) { set.remove(at: i) } else { set.append(s.key) }
        hidden = set.isEmpty ? nil : set
    }

    /// Older files lock a prop on the prop itself.
    func isLocked(_ s: Selection) -> Bool {
        if locked?.contains(s.key) == true { return true }
        if case .wall = s { return locked?.contains(Selection.room.key) == true }   // the room's lock holds its walls
        if case .prop(let id) = s { return prop(id)?.locked == true }
        return false
    }

    mutating func setLocked(_ s: Selection, _ on: Bool) {
        var keys = (locked ?? []).filter { $0 != s.key }
        if on { keys.append(s.key) } else if case .prop(let id) = s, prop(id)?.locked != nil { updateProp(id) { $0.locked = nil } }
        locked = keys.isEmpty ? nil : keys
    }

    func name(of s: Selection) -> String {
        switch s {
        case .light(let id): lights.first { $0.id == id }?.name ?? "Light"
        case .camera: names?[s.key] ?? "Camera"
        case .character: names?[s.key] ?? "Character"
        case .person(let id): names?[s.key] ?? "Character \((others?.firstIndex { $0.id == id } ?? 0) + 2)"
        case .room: names?[s.key] ?? "Room"
        case .prop: names?[s.key] ?? "Prop"
        case .grip: names?[s.key] ?? "Grip"
        case .wall: names?[s.key] ?? "Wall \((wallIndex(s) ?? 0) + 1)"
        }
    }

    /// Blank names are ignored.
    mutating func rename(_ s: Selection, to text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != self.name(of: s) else { return }
        if case .light(let id) = s {
            if let i = lights.firstIndex(where: { $0.id == id }) { lights[i].name = name }
        } else {
            names = (names ?? [:]).merging([s.key: name]) { _, new in new }
        }
    }

    /// Copy with a new id, the next free number in the name, 0.3 m to the side. Returns the new id.
    mutating func duplicateLight(_ id: UUID) -> UUID? {
        guard let i = lights.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = lights[i]
        copy.id = UUID()
        let stem = copy.name.replacing(/\s\d+$/, with: "")
        var n = 2
        while lights.contains(where: { $0.name == "\(stem) \(n)" }) { n += 1 }
        copy.name = "\(stem) \(n)"
        copy.position.x += 0.3
        lights.insert(copy, at: i + 1)
        if isHidden(.light(id)) { toggleHidden(.light(copy.id)) }
        return copy.id
    }

    mutating func deleteLight(_ id: UUID) {
        forget(.light(id))
        lights.removeAll { $0.id == id }
    }
}

public struct Ray: Sendable {
    public var origin, direction: SIMD3<Double>
    public init(origin: SIMD3<Double>, direction: SIMD3<Double>) {
        self.origin = origin
        self.direction = simd_normalize(direction)
    }
}

public extension ViewMath {
    /// World ray under a point (top-left origin), from the inverse view-projection (Metal clip depth 0...1).
    static func ray(_ p: CGPoint, view: simd_float4x4, proj: simd_float4x4, size: CGSize) -> Ray {
        let inverse = (proj * view).inverse
        let x = Float(p.x / size.width * 2 - 1), y = Float(1 - p.y / size.height * 2)
        func world(_ z: Float) -> SIMD3<Double> {
            let v = inverse * SIMD4<Float>(x, y, z, 1)
            return SIMD3(Double(v.x / v.w), Double(v.y / v.w), Double(v.z / v.w))
        }
        // Mid depth, not the far plane: float precision.
        let a = world(0), b = world(0.5)
        return Ray(origin: a, direction: b - a)
    }

    /// World point under `p` at a Metal clip depth (0...1).
    static func unproject(_ p: CGPoint, depth: Float, view: simd_float4x4, proj: simd_float4x4, size: CGSize) -> SIMD3<Double> {
        let x = Float(p.x / size.width * 2 - 1), y = Float(1 - p.y / size.height * 2)
        let v = (proj * view).inverse * SIMD4<Float>(x, y, depth, 1)
        return SIMD3(Double(v.x / v.w), Double(v.y / v.w), Double(v.z / v.w))
    }

    /// World metres covered by one screen point at `p`.
    static func metresPerPoint(at p: SIMD3<Double>, view: simd_float4x4, proj: simd_float4x4, size: CGSize) -> Double {
        let w = (proj * view * SIMD4(f3(p), 1)).w   // depth for perspective, 1 for orthographic
        return 2 * Double(abs(w)) / (Double(abs(proj.columns.1.y)) * max(size.height, 1))
    }
}

// MARK: Navigation

public enum ViewPreset: String, CaseIterable, Sendable { case top = "Top", front = "Front", side = "Side" }

public enum Navigate {
    static let halfFovY = 20.0 * .pi / 180

    public static func preset(_ o: OrbitState, _ p: ViewPreset) -> OrbitState {
        var o = o
        (o.azimuthDeg, o.elevationDeg) = switch p {
        case .top: (0, 90)
        case .front: (0, 0)
        case .side: (90, 0)
        }
        o.ortho = true
        return o
    }

    /// With a pivot, eye and target turn together about it, so it stays where it is on screen.
    public static func orbit(_ o: OrbitState, dx: Double, dy: Double, pivot: SIMD3<Double>? = nil) -> OrbitState {
        var next = o
        next.azimuthDeg -= dx * 0.4
        next.elevationDeg = min(max(o.elevationDeg + dy * 0.4, -5), 90)
        guard let pivot else { return next }
        let az = o.azimuthDeg * .pi / 180
        let yaw = simd_quatd(angle: (next.azimuthDeg - o.azimuthDeg) * .pi / 180, axis: SIMD3(0, 1, 0))
        let pitch = simd_quatd(angle: -(next.elevationDeg - o.elevationDeg) * .pi / 180, axis: SIMD3(cos(az), 0, -sin(az)))
        next.target = pivot + yaw.act(pitch.act(o.target - pivot))
        return next
    }

    /// Eye and target move toward `anchor` by the same factor, so it stays where it is on screen. Positive zooms in.
    public static func zoom(_ o: OrbitState, by amount: Double, anchor: SIMD3<Double>) -> OrbitState {
        var next = o
        next.distanceM = min(max(o.distanceM * exp(-amount), minDistanceM), 200)
        next.target = anchor + (o.target - anchor) * (next.distanceM / o.distanceM)
        return next
    }
    static let minDistanceM = 0.3

    /// The scene follows the pointer.
    public static func pan(_ o: OrbitState, dx: Double, dy: Double, size: CGSize) -> OrbitState {
        let m = ViewMath.orbit(o, aspect: size.width / max(size.height, 1))
        let v = m.view
        let right = SIMD3(Double(v.columns.0.x), Double(v.columns.1.x), Double(v.columns.2.x))
        let up = SIMD3(Double(v.columns.0.y), Double(v.columns.1.y), Double(v.columns.2.y))
        var o = o
        o.target += (-dx * right + dy * up) * ViewMath.metresPerPoint(at: o.target, view: m.view, proj: m.proj, size: size)
        return o
    }

    /// Positive amount zooms in; what is under `p` stays under it.
    public static func zoom(_ o: OrbitState, by amount: Double, at p: CGPoint, size: CGSize) -> OrbitState {
        let m = ViewMath.orbit(o, aspect: size.width / max(size.height, 1))
        let forward = -SIMD3(Double(m.view.columns.0.z), Double(m.view.columns.1.z), Double(m.view.columns.2.z))
        let hit = Gizmo.planeHit(ViewMath.ray(p, view: m.view, proj: m.proj, size: size), point: o.target, normal: forward)
        return zoom(o, by: amount, anchor: hit ?? o.target)
    }

    /// Centre the box and fit its bounding sphere.
    public static func frame(_ o: OrbitState, _ box: Bounds, aspect: Double) -> OrbitState {
        var o = o
        o.target = (box.min + box.max) / 2
        let radius = max(simd_length(box.max - box.min) / 2, 0.25)
        let half = min(halfFovY, atan(tan(halfFovY) * aspect))
        o.distanceM = min(max(radius / sin(half), 1), 200)
        return o
    }

    /// Third eye placed at the film camera, looking the same way (perspective, its own field of view).
    public static func fromCamera(_ o: OrbitState, _ rig: CameraRig) -> OrbitState {
        let f = ViewMath.forward(yawDeg: rig.yawDeg, tiltDeg: rig.pitchDeg)
        var o = o
        o.distanceM = max(rig.focusM, 1)
        o.target = rig.position + f * o.distanceM
        o.azimuthDeg = atan2(-f.x, -f.z) * 180 / .pi
        o.elevationDeg = asin(min(max(-f.y, -1), 1)) * 180 / .pi
        o.ortho = nil
        return o
    }
}

// MARK: Picking and bounds

public struct Bounds: Equatable, Sendable {
    public var min, max: SIMD3<Double>
    public init(min: SIMD3<Double>, max: SIMD3<Double>) { (self.min, self.max) = (min, max) }
    func union(_ o: Bounds) -> Bounds { Bounds(min: simd_min(min, o.min), max: simd_max(max, o.max)) }
}

public enum Picking {
    private static func meshes(_ s: Selection, _ doc: SceneDocument, _ c: Catalog) -> [Mesh] {
        switch s {
        case .camera: [CameraShapes.body(doc.camera, c.cameraShape(doc.camera))] + CameraShapes.support(doc, c.cameraShape(doc.camera)).map(\.0)
        case .character, .person: doc.posedCast(c).first { $0.0 == s }.map { SceneMeshes.characterItems($0.1, c).map(\.mesh) } ?? []
        case .light(let id):
            doc.lights.first { $0.id == id }.map { SceneMeshes.build(light: $0, c).filter { !$0.isGizmo }.map(\.mesh) } ?? []
        case .room, .wall: []
        case .prop(let id): doc.prop(id).map { [SceneMeshes.propBox($0, c)] } ?? []   // oriented bounding box
        case .grip(let id): doc.gripItem(id).map { SceneMeshes.build(grip: $0, c).map(\.mesh) } ?? []
        }
    }

    private static func objects(_ doc: SceneDocument) -> [Selection] {
        ([.camera] + doc.cast.map(\.0) + doc.lights.map { Selection.light($0.id) } + (doc.props ?? []).map { Selection.prop($0.id) }
            + (doc.grip ?? []).map { Selection.grip($0.id) }).filter { !doc.isHidden($0) }
    }

    /// Slab test of a ray against the mesh's box: most meshes are nowhere near the pointer.
    private static func near(_ ray: Ray, _ mesh: Mesh) -> Bool {
        guard var lo = mesh.positions.first else { return false }
        var hi = lo
        for p in mesh.positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        var enter = 0.0, leave = Double.infinity
        for i in 0..<3 {
            let o = ray.origin[i], d = ray.direction[i], a = Double(lo[i]) - 1e-4, b = Double(hi[i]) + 1e-4
            if abs(d) < 1e-12 { if o < a || o > b { return false }; continue }
            let t = ((a - o) / d, (b - o) / d)
            enter = Swift.max(enter, Swift.min(t.0, t.1))
            leave = Swift.min(leave, Swift.max(t.0, t.1))
        }
        return enter <= leave
    }

    /// Nearest triangle of `mesh` along the ray.
    private static func hit(_ ray: Ray, _ mesh: Mesh) -> Double? {
        guard !mesh.isLines, near(ray, mesh) else { return nil }
        var best = Double.infinity
        for i in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            func v(_ k: Int) -> SIMD3<Double> { SIMD3<Double>(mesh.positions[Int(mesh.indices[i + k])]) }
            if let t = hit(ray, v(0), v(1), v(2)), t < best { best = t }
        }
        return best.isFinite ? best : nil
    }

    /// Möller–Trumbore, both sides. Distance along the ray, or nil.
    static func hit(_ ray: Ray, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Double? {
        let e1 = b - a, e2 = c - a, p = simd_cross(ray.direction, e2), det = simd_dot(e1, p)
        guard abs(det) > 1e-12 else { return nil }
        let s = ray.origin - a, u = simd_dot(s, p) / det
        guard u >= 0, u <= 1 else { return nil }
        let q = simd_cross(s, e1), v = simd_dot(ray.direction, q) / det
        guard v >= 0, u + v <= 1 else { return nil }
        let t = simd_dot(e2, q) / det
        return t > 0 ? t : nil
    }

    /// Nearest mesh or icon (camera and light heads, 14 pt) under `p`. The room is never picked: floor and walls clear.
    public static func pick(_ p: CGPoint, size: CGSize, _ doc: SceneDocument, _ c: Catalog) -> Selection? {
        hit(p, size: size, doc, c)?.selection
    }

    /// `pick` plus the world point grabbed, on the ray under `p`.
    public static func hit(_ p: CGPoint, size: CGSize, _ doc: SceneDocument, _ c: Catalog) -> (selection: Selection, point: SIMD3<Double>)? {
        let m = ViewMath.orbit(doc.orbit, aspect: size.width / max(size.height, 1))
        let ray = ViewMath.ray(p, view: m.view, proj: m.proj, size: size)
        var best: (Selection, Double)?
        var heads: [Selection: Double] = [:]   // depth of each icon under `p`
        func offer(_ s: Selection, _ t: Double) { if t < best?.1 ?? .infinity { best = (s, t) } }
        for s in objects(doc) {
            if let at = Gizmo.origin(s, doc), !s.isCharacter, !s.isProp,
               let q = ViewMath.project(at, view: m.view, proj: m.proj, size: size), hypot(q.x - p.x, q.y - p.y) < 14 {
                heads[s] = simd_dot(at - ray.origin, ray.direction)
                offer(s, heads[s]!)
            }
            for mesh in meshes(s, doc, c) { if let t = hit(ray, mesh) { offer(s, t) } }
        }
        // grabbed by the icon: take the head's own depth, not the mesh face in front of it
        return best.map { ($0.0, ray.origin + ray.direction * (heads[$0.0] ?? $0.1)) }
    }

    /// The surface point under `p`: the nearest object or room floor, wall or ceiling behind it.
    public static func point(_ p: CGPoint, size: CGSize, _ doc: SceneDocument, _ c: Catalog) -> SIMD3<Double>? {
        let m = ViewMath.orbit(doc.orbit, aspect: size.width / max(size.height, 1))
        let ray = ViewMath.ray(p, view: m.view, proj: m.proj, size: size)
        var best = Double.infinity
        for s in objects(doc) where s != .camera {
            for mesh in meshes(s, doc, c) { if let t = hit(ray, mesh) { best = min(best, t) } }
        }
        if best.isFinite { return ray.origin + ray.direction * best }
        return Placement.floorPoint(ray, room: doc.room)
    }

    public static func bounds(_ s: Selection, _ doc: SceneDocument, _ c: Catalog) -> Bounds? {
        if s == .room {
            let r = doc.room, b = r.bounds
            return Bounds(min: SIMD3(b.min.x, 0, b.min.y), max: SIMD3(b.max.x, r.height, b.max.y))
        }
        if case .wall = s {
            guard let i = doc.wallIndex(s) else { return nil }
            let w = doc.room.wallList[i], lo = simd_min(w.from, w.to), hi = simd_max(w.from, w.to)
            return Bounds(min: SIMD3(lo.x, 0, lo.y), max: SIMD3(hi.x, doc.room.height(ofWall: i), hi.y))
        }
        let points = meshes(s, doc, c).flatMap(\.positions).map { SIMD3<Double>($0) }
        guard let first = points.first else { return nil }
        return points.reduce(Bounds(min: first, max: first)) { $0.union(Bounds(min: $1, max: $1)) }
    }

    public static func allBounds(_ doc: SceneDocument, _ c: Catalog) -> Bounds {
        objects(doc).compactMap { bounds($0, doc, c) }.reduce(bounds(.room, doc, c)!) { $0.union($1) }
    }
}

// MARK: Gizmos

public enum GizmoTool: String, CaseIterable, Sendable { case select = "Select", move = "Move", rotate = "Rotate", scale = "Scale", pose = "Pose", build = "Build" }

/// axis and scale: 0 X, 1 Y, 2 Z. ring: 0 pan, 1 tilt, 2 roll. floor: the horizontal plane square.
/// body: the object itself, grabbed at that world point; it slides on the horizontal plane through it.
public enum GizmoHandle: Hashable, Sendable { case axis(Int), floor, ring(Int), scale(Int), body(SIMD3<Double>) }

/// What a mouse press means. `empty` selects on click and orbits on drag; `body` selects or slides the object.
public enum ViewportInput {
    public enum Mode: Equatable, Sendable { case handle, body, empty, orbit, pan, dolly }

    /// Ctrl-click is a right click. button: 0 left, 1 right, 2 other.
    public static func button(_ button: Int, control: Bool) -> Int { button == 0 && control ? 1 : button }

    public static func mode(button raw: Int, shift: Bool = false, option: Bool = false, control: Bool = false, space: Bool = false,
                            onHandle: Bool = false, onObject: Bool = false) -> Mode {
        switch button(raw, control: control) {
        case 0: space ? .pan : onHandle ? .handle : option ? .empty : onObject ? .body : .empty
        case 1: option ? .dolly : .pan
        default: control ? .dolly : shift || option ? .pan : .orbit
        }
    }

    /// Two-finger swipe: Shift gives the other of the two.
    public static func swipePans(setting pans: Bool, shift: Bool) -> Bool { pans != shift }
}

public enum Gizmo {
    public static let moveStep = 0.10, angleStep = 15.0, scaleStep = 0.05

    /// Exact multiples: divides by the whole number of steps per unit when the step is below 1.
    public static func snap(_ v: Double, _ step: Double) -> Double {
        guard step < 1 else { return (v / step).rounded() * step }
        let n = (1 / step).rounded()
        return (v * n).rounded() / n
    }

    /// Distance along the axis line (unit `axis` through `origin`) of its point closest to the ray; nil when parallel.
    public static func axisParameter(_ ray: Ray, origin: SIMD3<Double>, axis: SIMD3<Double>) -> Double? {
        let b = simd_dot(axis, ray.direction), denom = 1 - b * b
        guard denom > 1e-4 else { return nil }
        let w = origin - ray.origin
        return (b * simd_dot(ray.direction, w) - simd_dot(axis, w)) / denom
    }

    /// Ray-plane intersection; nil when the plane is seen edge on or is behind the ray.
    public static func planeHit(_ ray: Ray, point: SIMD3<Double>, normal: SIMD3<Double>) -> SIMD3<Double>? {
        let d = simd_dot(ray.direction, normal)
        guard abs(d) > 0.02 * simd_length(normal) else { return nil }
        let t = simd_dot(point - ray.origin, normal) / d
        return t > 0 ? ray.origin + ray.direction * t : nil
    }

    public static func origin(_ s: Selection, _ doc: SceneDocument) -> SIMD3<Double>? {
        switch s {
        case .camera: doc.camera.position
        case .character, .person: doc.who(s)?.position
        case .light(let id): doc.lights.first { $0.id == id }?.position
        case .room: SIMD3(doc.room.boundsCentre.x, 0, doc.room.boundsCentre.y)
        case .prop(let id): doc.prop(id)?.position
        case .grip(let id): doc.gripItem(id)?.position
        case .wall: nil   // moved in Build, not by handles
        }
    }

    /// Where the rings sit and turn about.
    public static func hinge(_ s: Selection, _ doc: SceneDocument) -> SIMD3<Double>? {
        if case .grip(let id) = s { return doc.gripItem(id)?.hinge }
        return origin(s, doc)
    }

    /// Lights and camera never scale; the room never moves or turns.
    public static func handles(_ tool: GizmoTool, _ s: Selection) -> [GizmoHandle] {
        switch (tool, s) {
        case (.move, .camera), (.move, .character), (.move, .person), (.move, .light), (.move, .grip): [.axis(0), .axis(1), .axis(2), .floor]
        case (.rotate, .camera), (.rotate, .grip): [.ring(0), .ring(1), .ring(2)]
        case (.rotate, .light): [.ring(0), .ring(1)]
        case (.rotate, .character), (.rotate, .person), (.rotate, .prop): [.ring(0)]
        case (.move, .prop): [.axis(0), .axis(2), .floor]
        case (.scale, .character), (.scale, .person), (.scale, .prop): [.scale(1)]   // props: imported models only
        case (.scale, .room): [.scale(0), .scale(1), .scale(2)]
        default: []
        }
    }

    private static func unit(_ i: Int) -> SIMD3<Double> {
        var v = SIMD3<Double>.zero
        v[i] = 1
        return v
    }

    /// The line a handle moves along, or the axis a ring turns about (positive turn raises the angle).
    public static func direction(_ h: GizmoHandle, _ s: Selection, _ doc: SceneDocument) -> SIMD3<Double> {
        switch h {
        case .axis(let i), .scale(let i): return unit(i)
        case .floor, .body: return unit(1)
        case .ring(let i):
            if s.isCharacter || s.isProp { return unit(1) }   // character and prop yaw is a plain turn about +Y
            var yaw = doc.camera.yawDeg, tilt = doc.camera.pitchDeg
            if case .light(let id) = s, let l = doc.lights.first(where: { $0.id == id }) { (yaw, tilt) = (l.yawDeg, l.tiltDeg) }
            if case .grip(let id) = s, let g = doc.gripItem(id) { (yaw, tilt) = (g.yawDeg, g.tiltDeg) }
            let a = yaw * .pi / 180
            switch i {
            case 0: return -unit(1)                                // aim yaw 0 is -Z, positive turns to +X
            case 1: return SIMD3(cos(a), 0, sin(a))                // the right vector
            default: return -ViewMath.forward(yawDeg: yaw, tiltDeg: tilt)
            }
        }
    }

    /// World polyline for drawing and hit testing; `length` is the on-screen gizmo size in metres.
    public static func outline(_ h: GizmoHandle, _ s: Selection, _ doc: SceneDocument, length: Double) -> [SIMD3<Double>] {
        let ring = if case .ring = h { true } else { false }
        guard let o = ring ? hinge(s, doc) : origin(s, doc) else { return [] }
        let d = direction(h, s, doc)
        switch h {
        case .body: return []
        case .axis, .scale: return [o, o + d * length]
        case .floor:
            return [(0.15, 0.15), (0.4, 0.15), (0.4, 0.4), (0.15, 0.4), (0.15, 0.15)].map { o + SIMD3($0.0, 0, $0.1) * length }
        case .ring:
            let u = simd_normalize(simd_cross(d, abs(d.y) < 0.9 ? unit(1) : unit(0))), v = simd_cross(d, u)
            return (0...48).map { i in
                let a = Double(i) / 48 * 2 * .pi
                return o + (u * cos(a) + v * sin(a)) * (length * 0.8)
            }
        }
    }

    private static func wrap(_ deg: Double) -> Double { deg - 360 * (deg / 360).rounded() }

    /// Where a ring's knob sits: on the ring, in the direction the light or camera points.
    public static func knob(_ i: Int, _ s: Selection, _ doc: SceneDocument, length: Double) -> SIMD3<Double>? {
        let aim: (yaw: Double, tilt: Double)
        switch s {
        case .camera: aim = (doc.camera.yawDeg, doc.camera.pitchDeg)
        case .light(let id): guard let l = doc.lights.first(where: { $0.id == id }) else { return nil }; aim = (l.yawDeg, l.tiltDeg)
        case .character, .person:
            // a character faces +Z at yaw 0, the aim convention faces -Z; pan only
            guard i == 0, let m = doc.who(s) else { return nil }
            aim = (180 - m.yawDeg, 0)
        case .grip(let id): guard let g = doc.gripItem(id) else { return nil }; aim = (g.yawDeg, g.tiltDeg)
        default: return nil
        }
        guard let o = hinge(s, doc), i < 2 else { return nil }
        return o + ViewMath.forward(yawDeg: aim.yaw, tiltDeg: i == 0 ? 0 : aim.tilt) * (length * 0.8)
    }

    /// The document after dragging `h` from one ray to another, computed from the document at drag start.
    public static func drag(_ h: GizmoHandle, _ s: Selection, from a: Ray, to b: Ray, start: SceneDocument, snap on: Bool,
                            radius: Double = 1, catalog: Catalog = Catalog()) -> SceneDocument {
        let ring = if case .ring = h { true } else { false }
        guard let o = ring ? hinge(s, start) : origin(s, start) else { return start }
        let d = direction(h, s, start)
        var doc = start
        func snapped(_ v: Double, _ step: Double) -> Double { on ? snap(v, step) : v }

        func setPosition(_ change: (inout SIMD3<Double>) -> Void) {
            var p = o
            change(&p)
            switch s {
            case .camera: p.y = max(0, p.y); doc.camera.position = p
            case .character, .person: doc.moveCharacter(s, to: p)
            case .light(let id):
                p.y = max(0, p.y)
                if let i = doc.lights.firstIndex(where: { $0.id == id }) { doc.lights[i].position = p; if p.y != o.y { catalog.clampToStand(&doc.lights[i]) } }
            case .room, .wall: break
            case .grip(let id):
                p.y = max(0, p.y)
                doc.updateGrip(id) { $0.position = p }
            case .prop(let id):
                doc.updateProp(id) { $0.position = p; $0.position = catalog.clamped($0, in: start.room) }
            }
        }

        switch h {
        case .axis(let i):
            guard let t0 = axisParameter(a, origin: o, axis: d), let t1 = axisParameter(b, origin: o, axis: d) else { return start }
            setPosition { $0[i] = snapped(o[i] + t1 - t0, moveStep) }
        case .floor, .body:
            let through = if case .body(let grab) = h { grab } else { o }
            guard let p0 = planeHit(a, point: through, normal: d), let p1 = planeHit(b, point: through, normal: d) else { return start }
            setPosition {
                $0.x = snapped(o.x + p1.x - p0.x, moveStep)
                $0.z = snapped(o.z + p1.z - p0.z, moveStep)
            }
        case .ring(let i):
            let turn: Double
            if abs(simd_dot(a.direction, d)) < 0.25 {
                // Ring seen edge on (pan from the front, tilt from the top): drag along it, one radius = one radian.
                guard let p0 = planeHit(a, point: o, normal: a.direction), let p1 = planeHit(b, point: o, normal: a.direction) else { return start }
                turn = simd_dot(p1 - p0, simd_normalize(simd_cross(a.direction, d))) / max(radius, 1e-3) * 180 / .pi
            } else {
                guard let p0 = planeHit(a, point: o, normal: d), let p1 = planeHit(b, point: o, normal: d) else { return start }
                let u = p0 - o, v = p1 - o
                turn = atan2(simd_dot(simd_cross(u, v), d), simd_dot(u, v)) * 180 / .pi
            }
            func turned(_ value: Double) -> Double {
                let next = snapped(wrap(value + turn), angleStep)
                return i == 1 ? min(max(wrap(value + turn), -90), 90).rounded(toStep: on ? angleStep : nil) : next
            }
            switch s {
            case .camera:
                if i == 0 { doc.camera.yawDeg = turned(start.camera.yawDeg) }
                if i == 1 { doc.camera.pitchDeg = turned(start.camera.pitchDeg) }
                if i == 2 { doc.camera.rollDeg = turned(start.camera.rollDeg) }
            case .character, .person: doc.updateCharacter(s) { $0.yawDeg = turned(start.who(s)?.yawDeg ?? 0) }
            case .light(let id):
                if let k = doc.lights.firstIndex(where: { $0.id == id }) {
                    if i == 0 { doc.lights[k].yawDeg = turned(start.lights[k].yawDeg) }
                    if i == 1 { doc.lights[k].tiltDeg = turned(start.lights[k].tiltDeg) }
                }
            case .room, .wall: break
            case .prop(let id): doc.updateProp(id) { $0.yawDeg = turned(start.prop(id)?.yawDeg ?? 0) }
            case .grip(let id):
                if let g = start.gripItem(id) {
                    if i == 0 { doc.updateGrip(id) { $0.turn(to: turned(g.yawDeg)) } }
                    if i == 1 { doc.updateGrip(id) { $0.tiltDeg = turned(g.tiltDeg) } }
                    if i == 2 { doc.updateGrip(id) { $0.rollDeg = turned(g.rollDeg ?? 0) } }
                }
            }
        case .scale(let i):
            guard let t0 = axisParameter(a, origin: o, axis: d), let t1 = axisParameter(b, origin: o, axis: d) else { return start }
            let delta = t1 - t0
            func scaled(_ v: Double, _ range: ClosedRange<Double>) -> Double {
                min(max(snapped(v, scaleStep), range.lowerBound), range.upperBound)
            }
            if case .prop(let id) = s, let prop = start.prop(id), let b = prop.backdrop {
                // width and height together
                let factor = max(snapped(1 + delta / max(b.heightM, 0.5), scaleStep), scaleStep)
                let k = min(max(factor, 0.1 / min(b.widthM, b.heightM)), 100 / max(b.widthM, b.heightM))
                doc.updateProp(id) { $0.backdrop?.widthM = b.widthM * k; $0.backdrop?.heightM = b.heightM * k }
            } else if case .prop(let id) = s, let prop = start.prop(id), prop.isImport {
                // uniform; the handle's pull is read against the model's height
                let factor = max(snapped(1 + delta / max(catalog.propSize(prop).y, 0.5), scaleStep), scaleStep)
                let next = min(max((prop.scale ?? 1) * factor, PropInstance.scaleRange.lowerBound), PropInstance.scaleRange.upperBound)
                doc.updateProp(id) { $0.scale = next; $0.position = catalog.clamped($0, in: start.room) }
            } else if s == .room {
                // The room is centred, so a wall dragged by delta changes width or depth by twice that. Drawn walls are not a box to stretch.
                if i == 0, start.room.walls == nil { doc.room.width = scaled(start.room.width + 2 * delta, 1...50) }
                if i == 1 { doc.room.height = scaled(start.room.height + delta, 1...20) }
                if i == 2, start.room.walls == nil { doc.room.depth = scaled(start.room.depth + 2 * delta, 1...50) }
            } else if let m = start.who(s) {
                if m.characterId == nil {
                    doc.updateCharacter(s) { $0.heightM = scaled(m.heightM + delta, 0.5...2.5) }
                } else {
                    doc.updateCharacter(s) { $0.heightScale = scaled((m.heightScale ?? 1) + delta / 1.75, 0.5...1.5) }
                }
            }
        }
        return doc
    }

    /// The handle within 10 pt of `p`. Handles seen end on (under 10 pt long) are ignored.
    public static func hit(_ p: CGPoint, handles: [(GizmoHandle, [CGPoint])]) -> GizmoHandle? {
        var best: (GizmoHandle, Double)?
        for (h, line) in handles {
            guard let first = line.first, line.contains(where: { hypot($0.x - first.x, $0.y - first.y) >= 10 }) else { continue }
            var distance = Double.infinity
            for (a, b) in zip(line, line.dropFirst()) {
                let ab = SIMD2(Double(b.x - a.x), Double(b.y - a.y)), ap = SIMD2(Double(p.x - a.x), Double(p.y - a.y))
                let t = min(max(simd_dot(ap, ab) / max(simd_dot(ab, ab), 1e-9), 0), 1)
                distance = min(distance, simd_length(ap - ab * t))
            }
            if h == .floor {
                let path = CGMutablePath()
                path.addLines(between: line)
                if path.contains(p) { distance = 0 }
            }
            if distance < 10, distance < best?.1 ?? .infinity { best = (h, distance) }
        }
        return best?.0
    }
}

private extension Double {
    func rounded(toStep step: Double?) -> Double { step.map { Gizmo.snap(self, $0) } ?? self }
}
