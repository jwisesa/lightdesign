import Foundation
import simd

// Posing by hand: adjustments over a pose preset, expressions and where the eyes look.
// Everything is a small dictionary of slider values, so it saves, blends between keys and clamps the same way.
// Ranges, presets and joint limits are ASSUMED by eye, not anatomy tables or motion capture.

/// One slider of a pose or an expression. 0 is always "as the preset has it".
public struct PoseControl: Identifiable, Sendable {
    public var id, name, group: String
    public var range: ClosedRange<Double>
    public var unit = "°"
    public var help = ""

    /// Limb offsets are in limb lengths (a saved pose fits a child too): x away from the body, y up, z forward.
    public static let body: [PoseControl] = [
        PoseControl(id: "headNod", name: "Head nod", group: "Head and body", range: -35...40, help: "Up to down"),
        PoseControl(id: "headTilt", name: "Head tilt", group: "Head and body", range: -30...30),
        PoseControl(id: "chestTurn", name: "Chest turn", group: "Head and body", range: -40...40),
        PoseControl(id: "chestLean", name: "Chest lean", group: "Head and body", range: -20...45, help: "Back to forward"),
        PoseControl(id: "chestTilt", name: "Chest tilt", group: "Head and body", range: -25...25),
        PoseControl(id: "hipsTurn", name: "Hips turn", group: "Head and body", range: -35...35, help: "The feet stay where they are"),
        PoseControl(id: "hipsLean", name: "Hips lean", group: "Head and body", range: -15...35, help: "Back to forward: a bow from the hips"),
        PoseControl(id: "hipsTilt", name: "Hips tilt", group: "Head and body", range: -12...12),
        PoseControl(id: "crouch", name: "Crouch", group: "Head and body", range: 0...50, unit: "%", help: "Lowers the hips; the knees bend"),
    ] + ["L", "R"].flatMap { s in
        let side = s == "L" ? "Left" : "Right"
        return [
            PoseControl(id: "hand\(s)X", name: "Hand out", group: "\(side) arm", range: -200...200, unit: "%", help: "Across the body to away from it, in arm lengths"),
            PoseControl(id: "hand\(s)Y", name: "Hand up", group: "\(side) arm", range: -200...200, unit: "%", help: "Down to up, in arm lengths"),
            PoseControl(id: "hand\(s)Z", name: "Hand forward", group: "\(side) arm", range: -200...200, unit: "%", help: "Back to forward, in arm lengths"),
            PoseControl(id: "elbow\(s)", name: "Elbow out", group: "\(side) arm", range: -40...70, help: "Swings the elbow while the hand stays"),
            PoseControl(id: "wrist\(s)", name: "Turn palm", group: "\(side) arm", range: -60...60),
            PoseControl(id: "foot\(s)X", name: "Foot out", group: "\(side) leg", range: -100...100, unit: "%", help: "Across to away, in leg lengths"),
            PoseControl(id: "foot\(s)Y", name: "Foot up", group: "\(side) leg", range: 0...100, unit: "%", help: "Off the floor, in leg lengths"),
            PoseControl(id: "foot\(s)Z", name: "Foot forward", group: "\(side) leg", range: -100...150, unit: "%", help: "Back to forward, in leg lengths"),
            PoseControl(id: "knee\(s)", name: "Knee out", group: "\(side) leg", range: -20...45, help: "Swings the knee while the foot stays"),
        ]
    }
    public static let groups = ["Head and body", "Left arm", "Right arm", "Left leg", "Right leg"]

    public static let face: [PoseControl] = [
        PoseControl(id: "brows", name: "Brows", group: "Face", range: -100...100, unit: "%", help: "Low to raised"),
        PoseControl(id: "frown", name: "Frown", group: "Face", range: -100...100, unit: "%", help: "Worried (inner ends up) to angry (inner ends down)"),
        PoseControl(id: "blink", name: "Eyelids", group: "Face", range: -100...100, unit: "%", help: "Wide open to closed"),
        PoseControl(id: "open", name: "Mouth open", group: "Face", range: 0...100, unit: "%"),
        PoseControl(id: "smile", name: "Smile", group: "Face", range: -100...100, unit: "%", help: "Corners down to a smile"),
    ]
    public static let eyes: [PoseControl] = [
        PoseControl(id: "eyesX", name: "Eyes sideways", group: "Eyes", range: -35...35, help: "To their right to their left"),
        PoseControl(id: "eyesY", name: "Eyes up", group: "Eyes", range: -25...25, help: "Down to up"),
    ]

    /// Known sliders inside their ranges, zeros dropped; nil when nothing is left.
    static func clamped(_ values: [String: Double]?, _ controls: [PoseControl]) -> [String: Double]? {
        guard let values else { return nil }
        var out: [String: Double] = [:]
        for c in controls {
            if let v = values[c.id], v.isFinite, v != 0 { out[c.id] = min(max(v, c.range.lowerBound), c.range.upperBound) }
        }
        return out.isEmpty ? nil : out
    }

    static func mix(_ a: [String: Double], _ b: [String: Double], _ u: Double) -> [String: Double] {
        a.merging(b) { x, _ in x }.reduce(into: [:]) { out, e in
            let x = a[e.key] ?? 0, v = x + ((b[e.key] ?? 0) - x) * u
            if v != 0 { out[e.key] = v }
        }
    }
}

/// An expression preset. ASSUMED by eye on the Rocketbox faces, kept small so that no face tears.
public enum Expression {
    public static let all: [(id: String, name: String, face: [String: Double])] = [
        ("neutral", "Neutral", [:]),
        ("smile", "Smile", ["smile": 80, "blink": 9, "brows": 12]),
        ("sad", "Sad", ["smile": -70, "frown": -80, "blink": 16, "brows": -5]),
        ("angry", "Angry", ["frown": 100, "brows": -35, "blink": 11, "smile": -45]),
        ("surprised", "Surprised", ["brows": 100, "blink": -80, "open": 55]),
        ("scared", "Scared", ["brows": 60, "frown": -90, "blink": -90, "open": 22, "smile": -45]),
    ]
    /// The preset `face` equals, eyes aside; nil when the sliders were moved.
    public static func id(_ face: [String: Double]?) -> String? {
        let f = (face ?? [:]).filter { !$0.key.hasPrefix("eyes") }
        return all.first { $0.face == f }?.id
    }
}

public extension Mannequin {
    /// One slider of `bend` or `face`; zero is not stored.
    subscript(control id: String) -> Double {
        get { bend?[id] ?? face?[id] ?? 0 }
        set {
            if PoseControl.body.contains(where: { $0.id == id }) {
                bend = PoseControl.clamped((bend ?? [:]).merging([id: newValue]) { $1 }, PoseControl.body)
            } else {
                face = PoseControl.clamped((face ?? [:]).merging([id: newValue]) { $1 }, PoseControl.face + PoseControl.eyes)
            }
        }
    }

    mutating func setExpression(_ values: [String: Double]) {
        let eyes = (face ?? [:]).filter { $0.key.hasPrefix("eyes") }
        face = PoseControl.clamped(values.merging(eyes) { $1 }, PoseControl.face + PoseControl.eyes)
    }

    /// The preset pose again, looking ahead. The expression stays.
    mutating func resetPose() { (bend, lookYawDeg) = (nil, nil) }

    mutating func sanitisePose() {
        (bend, face) = (PoseControl.clamped(bend, PoseControl.body), PoseControl.clamped(face, PoseControl.face + PoseControl.eyes))
    }
}

// MARK: Handles in the third eye

/// What can be dragged on a character. Hands and feet move; the rest turn.
public enum PoseHandle: String, CaseIterable, Sendable {
    case head, chest, hips, handL, handR, footL, footR
    public var moves: Bool { rawValue.hasPrefix("hand") || rawValue.hasPrefix("foot") }
    public var name: String {
        switch self {
        case .head: "Head"; case .chest: "Chest"; case .hips: "Hips"
        case .handL: "Left hand"; case .handR: "Right hand"; case .footL: "Left foot"; case .footR: "Right foot"
        }
    }
    /// The sliders a sideways and a downwards drag change.
    var turns: (String, String) { self == .chest ? ("chestTurn", "chestLean") : ("hipsTurn", "hipsLean") }
}

public extension Mannequin {
    /// The skeleton this character can be posed with; nil for the mannequin and models baked without one.
    internal func skeleton(_ c: Catalog) -> (asset: CharacterAsset, skin: Skin)? {
        asset(c).flatMap { a in Skin.load(a).map { (a, $0) } }
    }
    func canPose(_ c: Catalog) -> Bool { skeleton(c) != nil }
    func canExpress(_ c: Catalog) -> Bool { skeleton(c)?.skin.roles["jaw"] != nil }
    func canMoveEyes(_ c: Catalog) -> Bool { skeleton(c)?.skin.roles["eyeL"] != nil }

    /// From the skeleton's own space to the set.
    internal func skeletonPlace(_ a: CharacterAsset) -> simd_float4x4 {
        let s = Float((heightScale ?? 1) * a.fit), w = s * Float(build ?? 1)
        return SceneMeshes.placement(self) * simd_float4x4(diagonal: SIMD4(w, s, w, 1))
    }

    internal func jointsNow(_ c: Catalog) -> (asset: CharacterAsset, skin: Skin, request: Skin.Request, joints: Skin.Joints)? {
        guard let (a, skin) = skeleton(c) else { return nil }
        let s = Float((heightScale ?? 1) * a.fit)
        guard let r = SceneMeshes.request(self, a, skin, pose: effectivePose(a), width: s * Float(build ?? 1)), let j = skin.joints(r) else { return nil }
        return (a, skin, r, j)
    }

    /// Where the handles are, world.
    func poseHandles(_ c: Catalog) -> [(handle: PoseHandle, at: SIMD3<Double>)] {
        guard let (a, skin, _, j) = jointsNow(c) else { return [] }
        let place = skeletonPlace(a)
        func world(_ p: SIMD3<Float>) -> SIMD3<Double> { let q = place * SIMD4(p, 1); return SIMD3(Double(q.x), Double(q.y), Double(q.z)) }
        return PoseHandle.allCases.compactMap { h in
            guard let i = skin.joint(h) else { return nil }
            // the head's own joint is in the neck: the handle sits on the crown
            return (h, world(h == .head ? j.head[i] + j.turn[i].act(SIMD3(0, 0.2 * skin.headScale, 0)) : j.head[i]))
        }
    }

    /// Arms, legs (joint to joint) and the hips of a character posed by hand, world; nil for a plain preset.
    internal func limbs(_ c: Catalog) -> (arms: [[SIMD3<Float>]], legs: [[SIMD3<Float>]], hips: SIMD3<Float>)? {
        guard bend != nil, let (a, skin, _, j) = jointsNow(c), let hips = skin.roles["pelvis"] else { return nil }
        let place = skeletonPlace(a)
        func world(_ i: Int) -> SIMD3<Float> { let q = place * SIMD4(j.head[i], 1); return SIMD3(q.x, q.y, q.z) }
        func chain(_ names: [String], _ end: PoseHandle) -> [SIMD3<Float>] { (names.compactMap { skin.roles[$0] } + [skin.joint(end)].compactMap { $0 }).map(world) }
        return ([chain(["upperArmL", "forearmL"], .handL), chain(["upperArmR", "forearmR"], .handR)],
                [chain(["thighL", "calfL"], .footL), chain(["thighR", "calfR"], .footR)], world(hips))
    }

    /// Puts a hand or foot at a world point, as far as the joints allow.
    mutating func reach(_ h: PoseHandle, to p: SIMD3<Double>, _ c: Catalog) {
        guard h.moves, let (a, skin, r, _) = jointsNow(c) else { return }
        let q = skeletonPlace(a).inverse * SIMD4(ViewMath.f3(p), 1)
        guard let v = skin.offset(h.rawValue, at: SIMD3(q.x, q.y, q.z), r) else { return }
        for (axis, value) in zip(["X", "Y", "Z"], [v.x, v.y, v.z]) { self[control: h.rawValue + axis] = Double((value * 1000).rounded() / 10) }
    }

    /// A drag of the head, chest or hips: sideways turns, up and down leans. Degrees.
    mutating func turn(_ h: PoseHandle, yaw: Double, lean: Double, from start: Mannequin) {
        if h == .head {
            let a = min(max((start.lookYawDeg ?? 0) + yaw, -Self.maxLookDeg), Self.maxLookDeg)
            lookYawDeg = a == 0 ? nil : a.rounded()
            self[control: "headNod"] = (start[control: "headNod"] + lean).rounded()
        } else {
            self[control: h.turns.0] = (start[control: h.turns.0] + yaw).rounded()
            self[control: h.turns.1] = (start[control: h.turns.1] + lean).rounded()
        }
    }
}

// MARK: Eyes

public extension SceneDocument {
    /// The point `who` looks at: the camera, or another person's face; nil when the eyes are set by hand.
    func gazePoint(_ gaze: String?, _ c: Catalog) -> SIMD3<Double>? {
        guard let gaze else { return nil }
        if gaze == Selection.camera.key { return camera.position }
        return cast.first { $0.0.key == gaze }?.1.facePoint(c)
    }

    /// Everyone as they are drawn: eyes on their target, as far as eyes turn.
    /// ponytail: both eyes turn alike, so they do not converge on something near; per-eye angles if close-ups show it.
    func posedCast(_ c: Catalog) -> [(Selection, Mannequin)] {
        cast.map { s, m in
            guard m.gaze != nil || m.motion?.gazeNext != nil else { return (s, m) }
            var out = m
            let from = eyeAngles(m, m.gaze, c), blend = m.motion?.gazeBlend ?? 0
            var to = from
            if let next = m.motion?.gazeNext {
                var n = m
                n.gaze = next.isEmpty ? nil : next
                to = eyeAngles(n, n.gaze, c)
            }
            out[control: "eyesX"] = from.x + (to.x - from.x) * blend
            out[control: "eyesY"] = from.y + (to.y - from.y) * blend
            out.gaze = nil
            out.motion?.gazeNext = nil
            out.motion?.gazeBlend = nil
            return (s, out)
        }
    }

    private func eyeAngles(_ m: Mannequin, _ gaze: String?, _ c: Catalog) -> SIMD2<Double> {
        guard let p = gazePoint(gaze, c), let d = m.eyeline(to: p, c) else { return SIMD2(m[control: "eyesX"], m[control: "eyesY"]) }
        return d
    }

    /// Whether the eyes alone reach what this person is told to look at.
    func gazeInReach(_ s: Selection, _ c: Catalog) -> Bool {
        guard let m = who(s), let p = gazePoint(m.gaze, c), let d = m.eyeline(to: p, c) else { return true }
        return zip(PoseControl.eyes, [d.x, d.y]).allSatisfy { $0.range.contains($1) }
    }
}

public extension Mannequin {
    /// Eye angles (sideways, up) that look at a world point from the head as it is; not limited.
    internal func eyeline(to p: SIMD3<Double>, _ c: Catalog) -> SIMD2<Double>? {
        guard let (a, skin, _, j) = jointsNow(c), let l = skin.roles["eyeL"], let r = skin.roles["eyeR"], let head = skin.roles["head"] else { return nil }
        let q = skeletonPlace(a).inverse * SIMD4(ViewMath.f3(p), 1)
        let d = j.turn[head].inverse.act(SIMD3(q.x, q.y, q.z) - (j.head[l] + j.head[r]) / 2)
        return SIMD2(Double(atan2(d.x, d.z)), Double(atan2(d.y, simd_length(SIMD2(d.x, d.z))))) * 180 / .pi
    }

    /// Turns the head to a world point, as far as the neck goes.
    mutating func turnHead(to p: SIMD3<Double>, _ c: Catalog) {
        // the neck carries the head along, so a second look corrects the first
        (lookYawDeg, self[control: "headNod"]) = (nil, 0)
        for _ in 0..<3 {
            guard let (a, skin, _, j) = jointsNow(c), let head = skin.roles["head"] else { return }
            let q = skeletonPlace(a).inverse * SIMD4(ViewMath.f3(p), 1), v = SIMD3(q.x, q.y, q.z) - (j.head[head] + j.turn[head].act(SIMD3(0, 0.1, 0.08)))
            let d = j.turn[head].inverse.act(v)
            let yaw = Double(atan2(d.x, d.z)) * 180 / .pi, up = Double(atan2(d.y, simd_length(SIMD2(d.x, d.z)))) * 180 / .pi
            let look = min(max((lookYawDeg ?? 0) + yaw, -Self.maxLookDeg), Self.maxLookDeg).rounded()
            lookYawDeg = look == 0 ? nil : look
            self[control: "headNod"] = (self[control: "headNod"] - up).rounded()
        }
    }
}

// MARK: Saved poses

/// A pose kept by name for any scene and any person: a preset and the adjustments over it.
public struct SavedPose: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var pose: String?
    public var bend: [String: Double]?
    public var lookYawDeg: Double?
    public var id: String { name }

    public init(name: String, _ m: Mannequin) { (self.name, pose, bend, lookYawDeg) = (name, m.pose, m.bend, m.lookYawDeg) }

    public func apply(to m: inout Mannequin) {
        (m.pose, m.bend, m.lookYawDeg) = (pose, PoseControl.clamped(bend, PoseControl.body), lookYawDeg.map { min(max($0, -Mannequin.maxLookDeg), Mannequin.maxLookDeg) })
    }
}

/// The user's poses, one JSON array beside the saved sets.
public enum UserPoses {
    public static let url = URL.applicationSupportDirectory.appending(path: "SetLight/poses.json")

    public static func load(_ url: URL = url) throws -> [SavedPose] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([SavedPose].self, from: Data(contentsOf: url))
    }

    /// Adds `pose`, or takes the one called `removing` off. The same name replaces. An unreadable file is left alone.
    @discardableResult
    public static func save(_ pose: SavedPose?, removing: String? = nil, to url: URL = url) throws -> [SavedPose] {
        let all = try load(url).filter { $0.name != pose?.name && $0.name != removing } + (pose.map { [$0] } ?? [])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(all).write(to: url, options: .atomic)
        return all
    }
}
