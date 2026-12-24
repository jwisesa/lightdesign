import Foundation
import simd

// Camera and character keyframes. Pure: `sample(at:)` turns a document into the document at that time.

public enum Ease: String, Codable, Sendable, CaseIterable { case linear, smooth }

public struct CamKey: Codable, Equatable, Sendable {
    public var t: Double
    public var position: SIMD3<Double>
    public var yawDeg, pitchDeg, rollDeg, focalMm, focusM: Double
    public var ease: Ease            // of the segment that starts here
    public var cam: Int?             // which camera (slot); nil = A. Each camera has its own move.

    public init(t: Double, _ rig: CameraRig, ease: Ease = .smooth) {
        self.t = t
        (position, yawDeg, pitchDeg, rollDeg, focalMm, focusM) = (rig.position, rig.yawDeg, rig.pitchDeg, rig.rollDeg, rig.focalMm, rig.focusM)
        self.ease = ease
    }
}

public struct CharKey: Codable, Equatable, Sendable {
    public var t: Double
    public var position: SIMD3<Double>
    public var yawDeg: Double
    public var who: UUID?            // nil = the first character
    public var pose: String?         // held from this key on; nil (older files) leaves the pose alone
    public var lookYawDeg: Double?   // head turn, eased to the next key
    // adjustments, expression and gaze target; nil (older files) leaves them alone, empty is none. Eased to the next key.
    public var bend, face: [String: Double]?
    public var gaze: String?

    public init(t: Double, _ m: Mannequin) {
        (self.t, position, yawDeg, who) = (t, m.position, m.yawDeg, m.id)
        (pose, lookYawDeg) = (m.pose ?? "standing", m.lookYawDeg)
        (bend, face, gaze) = (m.bend ?? [:], m.face ?? [:], m.gaze)
    }

    mutating func sanitisePose() {
        if bend != nil { bend = PoseControl.clamped(bend, PoseControl.body) ?? [:] }
        if face != nil { face = PoseControl.clamped(face, PoseControl.face + PoseControl.eyes) ?? [:] }
    }
}

public struct Animation: Codable, Equatable, Sendable {
    public var fps: Double
    public var durationS: Double
    public var camera: [CamKey] = []        // sorted by t
    public var character: [CharKey] = []    // sorted by t

    public init(fps: Double = 24, durationS: Double = 5) { (self.fps, self.durationS) = (fps, durationS) }

    public var frameCount: Int { max(1, Int((fps * durationS).rounded())) }

    /// `t` on the frame grid, inside the clip.
    public func snapped(_ t: Double) -> Double { min(max((t * fps).rounded() / fps, 0), durationS) }

    /// A file may hold anything: keep the numbers usable and the keys in order.
    public var sanitised: Animation {
        var a = self
        a.fps = fps.isFinite ? min(max(fps, 1), 240) : 24
        a.durationS = durationS.isFinite ? min(max(durationS, 0.1), 3600) : 5
        a.camera.sort { $0.t < $1.t }
        a.character.sort { $0.t < $1.t }
        return a
    }
}

public enum Interpolate {
    /// The segment holding `t`: key indices and the fraction between them. Clamped to the end keys.
    static func segment(_ times: [Double], _ t: Double) -> (i: Int, j: Int, u: Double)? {
        guard let first = times.first, let last = times.last else { return nil }
        if t <= first { return (0, 0, 0) }
        if t >= last { return (times.count - 1, times.count - 1, 0) }
        let j = times.firstIndex { $0 > t } ?? times.count - 1, i = j - 1
        return (i, j, (t - times[i]) / (times[j] - times[i]))
    }

    /// Centripetal Catmull-Rom from p1 (u = 0) to p2 (u = 1). Missing neighbours are mirrored.
    static func spline(_ before: SIMD3<Double>?, _ p1: SIMD3<Double>, _ p2: SIMD3<Double>, _ after: SIMD3<Double>?, _ u: Double) -> SIMD3<Double> {
        guard p1 != p2 else { return p1 }   // a hold stays still
        let p0 = before.flatMap { $0 == p1 ? nil : $0 } ?? 2 * p1 - p2
        let p3 = after.flatMap { $0 == p2 ? nil : $0 } ?? 2 * p2 - p1
        let t1 = simd_distance(p0, p1).squareRoot()
        let t2 = t1 + simd_distance(p1, p2).squareRoot()
        let t3 = t2 + simd_distance(p2, p3).squareRoot()
        let t = t1 + (t2 - t1) * u
        func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ ta: Double, _ tb: Double) -> SIMD3<Double> { a + (b - a) * ((t - ta) / (tb - ta)) }
        let a1 = mix(p0, p1, 0, t1), a2 = mix(p1, p2, t1, t2), a3 = mix(p2, p3, t2, t3)
        let b1 = mix(a1, a2, 0, t2), b2 = mix(a2, a3, t1, t3)
        return mix(b1, b2, t1, t2)
    }

    /// Length of the path from key `i` towards the next, up to fraction `u`.
    public static func arc(_ p: [SIMD3<Double>], _ i: Int, _ u: Double) -> Double {
        var last = p[i], total = 0.0
        for step in 1...16 {
            let at = spline(i > 0 ? p[i - 1] : nil, p[i], p[i + 1], i + 2 < p.count ? p[i + 2] : nil, u * Double(step) / 16)
            total += simd_distance(last, at)
            last = at
        }
        return total
    }

    /// The fastest moment of the camera between key `i` and the next, m/s: a smooth ease peaks at 1.5x the average.
    static func peakSpeed(_ keys: [CamKey], _ i: Int) -> Double {
        func at(_ x: Double) -> SIMD3<Double> {
            spline(i > 0 ? keys[i - 1].position : nil, keys[i].position, keys[i + 1].position,
                   i + 2 < keys.count ? keys[i + 2].position : nil, keys[i].ease == .smooth ? x * x * (3 - 2 * x) : x)
        }
        let h = 1e-3, fastest = (1..<64).map { simd_distance(at(Double($0) / 64 - h), at(Double($0) / 64 + h)) / (2 * h) }.max() ?? 0
        return fastest / max(keys[i + 1].t - keys[i].t, 0.001)
    }

    /// Shortest arc, in -180...180.
    static func angle(_ a: Double, _ b: Double, _ u: Double) -> Double {
        (a + (b - a).remainder(dividingBy: 360) * u).remainder(dividingBy: 360)
    }

    /// Equal ratios in equal times.
    static func ratio(_ a: Double, _ b: Double, _ u: Double) -> Double {
        a > 0 && b > 0 ? exp(log(a) + (log(b) - log(a)) * u) : a + (b - a) * u
    }
}

public extension SceneDocument {
    /// The camera and character posed for time `t`. Without keys the document is returned unchanged.
    func sample(at t: Double) -> SceneDocument {
        guard let a = animation else { return self }
        var s = self
        let keys = cameraKeys
        if let (i, j, linear) = Interpolate.segment(keys.map(\.t), t) {
            let k = keys[i], n = keys[j]
            let u = k.ease == .smooth ? linear * linear * (3 - 2 * linear) : linear
            if i == j || u == 0 {
                (s.camera.position, s.camera.yawDeg, s.camera.pitchDeg, s.camera.rollDeg, s.camera.focalMm, s.camera.focusM)
                    = (k.position, k.yawDeg, k.pitchDeg, k.rollDeg, k.focalMm, k.focusM)
            } else {
                s.camera.position = Interpolate.spline(i > 0 ? keys[i - 1].position : nil, k.position, n.position,
                                                       j + 1 < keys.count ? keys[j + 1].position : nil, u)
                s.camera.yawDeg = Interpolate.angle(k.yawDeg, n.yawDeg, u)
                s.camera.pitchDeg = Interpolate.angle(k.pitchDeg, n.pitchDeg, u)
                s.camera.rollDeg = Interpolate.angle(k.rollDeg, n.rollDeg, u)
                s.camera.focalMm = Interpolate.ratio(k.focalMm, n.focalMm, u)
                s.camera.focusM = Interpolate.ratio(k.focusM, n.focusM, u)
            }
        }
        for (sel, m) in cast {
            let keys = a.character.filter { $0.who == m.id }
            guard let (i, j, u) = Interpolate.segment(keys.map(\.t), t) else { continue }
            let k = keys[i], n = keys[j]
            s.updateCharacter(sel) { who in
                (who.step, who.motion) = (nil, nil)
                let held = who.pose
                if let pose = k.pose {
                    who.pose = pose == "standing" ? nil : pose
                    let from = k.lookYawDeg ?? 0, look = from + ((n.lookYawDeg ?? 0) - from) * u
                    who.lookYawDeg = look == 0 ? nil : look
                }
                let eased = u * u * (3 - 2 * u)
                if let from = k.bend {
                    // a new preset blends in just before its key: its adjustments come with it
                    let blend = (k.pose ?? "standing") == (n.pose ?? "standing") ? eased : i == j ? 0 : Self.motion(keys, i, j, u, t: t, held: held)?.blend ?? 0
                    let bend = PoseControl.mix(from, n.bend ?? [:], blend)
                    who.bend = bend.isEmpty ? nil : bend
                }
                if let from = k.face {
                    let face = PoseControl.mix(from, n.face ?? [:], eased)
                    (who.face, who.gaze) = (face.isEmpty ? nil : face, k.gaze)
                }
                if i != j { who.motion = Self.motion(keys, i, j, u, t: t, held: held) }
                if i == j || u == 0 {
                    (who.position, who.yawDeg) = (k.position, k.yawDeg)
                } else {
                    who.position = Interpolate.spline(i > 0 ? keys[i - 1].position : nil, k.position, n.position,
                                                      j + 1 < keys.count ? keys[j + 1].position : nil, u)
                    who.yawDeg = Interpolate.angle(k.yawDeg, n.yawDeg, u)
                    // walking between two marks: legs change every 0.35 m (ASSUMED half stride)
                    if who.pose == nil || who.pose == "walk", simd_distance(k.position, n.position) > 0.2 {
                        let phase = Int(simd_distance(k.position, who.position) / 0.35) % 4
                        who.step = phase == 0 ? 1 : phase == 2 ? 2 : nil
                        who.pose = nil
                    }
                }
            }
        }
        return s
    }

    private static func walks(_ k: CharKey, _ n: CharKey, held: String?) -> Bool {
        let pose = k.pose ?? held ?? "standing"
        return (pose == "standing" || pose == "walk") && simd_distance(k.position, n.position) > 0.2
    }

    /// Gait, turn on the spot and pose blend at `t`, between keys `i` and `j` of one character.
    /// Timings (0.6 s pose blend, 0.35 m to get into stride, a step per 90 degrees) are ASSUMED.
    private static func motion(_ keys: [CharKey], _ i: Int, _ j: Int, _ u: Double, t: Double, held: String?) -> Mannequin.Motion? {
        func smooth(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
        let k = keys[i], n = keys[j]
        var m = Mannequin.Motion()
        let walking = walks(k, n, held: held)
        if walking {
            let path = keys.map(\.position)
            var before = 0.0, run = 0.0, after = 0.0
            for s in 0..<i {
                guard walks(keys[s], keys[s + 1], held: held) else { run = 0; continue }
                let length = Interpolate.arc(path, s, 1)
                run += length
                before += length * direction(keys[s], keys[s + 1])
            }
            var s = i + 1
            while s + 1 < keys.count, walks(keys[s], keys[s + 1], held: held) {
                after += Interpolate.arc(path, s, 1)
                s += 1
            }
            let here = Interpolate.arc(path, i, u), whole = Interpolate.arc(path, i, 1)
            m.walkM = before + here * direction(k, n)
            m.walk = smooth(min(run + here, whole - here + after) / 0.35)
        } else {
            let turn = abs((n.yawDeg - k.yawDeg).remainder(dividingBy: 360))
            if turn > 20, !(k.pose ?? held ?? "standing").hasPrefix("seated") {
                m.march = smooth(min(u, 1 - u) * 6)
                m.marchCycles = u * max(1, (turn / 90).rounded())
            }
        }
        let from = k.pose ?? held ?? "standing"
        if let next = n.pose, next != from, !(walking && Set([from, next]) == ["standing", "walk"]) {
            let length = min(0.6, n.t - k.t)
            let blend = smooth((t - (n.t - length)) / length)
            if blend > 0 { (m.next, m.blend) = (next, blend) }
        }
        if (k.bend ?? [:]) != (n.bend ?? [:]) || (k.face ?? [:]) != (n.face ?? [:]) { m.easing = true }
        if k.face != nil, k.gaze != n.gaze {   // eyes jump: a glance takes 0.25 s
            let length = min(0.25, n.t - k.t), blend = smooth((t - (n.t - length)) / length)
            if blend > 0 { (m.gazeNext, m.gazeBlend) = (n.gaze ?? "", blend) }
        }
        return m == Mannequin.Motion() ? nil : m
    }

    /// -1 when the move goes against the way they face (walking backwards).
    private static func direction(_ k: CharKey, _ n: CharKey) -> Double {
        let yaw = (k.yawDeg + (n.yawDeg - k.yawDeg).remainder(dividingBy: 360) / 2) * .pi / 180
        let d = n.position - k.position
        return d.x * sin(yaw) + d.z * cos(yaw) < -0.2 * simd_length(d) ? -1 : 1
    }

    /// The camera path for the third eye: points along it, and where the keys are.
    func cameraPath(stepsPerKey: Int = 24) -> (line: [SIMD3<Double>], keys: [SIMD3<Double>]) {
        let keys = cameraKeys
        guard let first = keys.first else { return ([], []) }
        var line = [first.position]
        for (a, b) in zip(keys, keys.dropFirst()) {
            for i in 1...stepsPerKey { line.append(sample(at: a.t + (b.t - a.t) * Double(i) / Double(stepsPerKey)).camera.position) }
        }
        return (line, keys.map(\.position))
    }

    private static let keyTolerance = 1e-6

    /// The keys of the camera looked through.
    var cameraKeys: [CamKey] { (animation?.camera ?? []).filter { ($0.cam ?? 0) == activeCamera } }

    /// Slides the keys of one timeline lane from one time to another. A key already there stays: the move stops short.
    @discardableResult
    mutating func moveKeys(camera isCamera: Bool, from: Double, to: Double) -> Double {
        guard var a = animation else { return from }
        let old = a.snapped(from), new = a.snapped(to)
        func at(_ x: Double, _ y: Double) -> Bool { abs(x - y) < Self.keyTolerance }
        if at(old, new) { return old }
        if isCamera {
            let slot = activeCamera
            guard !a.camera.contains(where: { ($0.cam ?? 0) == slot && at($0.t, new) }) else { return old }
            for i in a.camera.indices where (a.camera[i].cam ?? 0) == slot && at(a.camera[i].t, old) { a.camera[i].t = new }
        } else {
            let moving = Set(a.character.filter { at($0.t, old) }.map(\.who))
            guard !a.character.contains(where: { at($0.t, new) && moving.contains($0.who) }) else { return old }
            for i in a.character.indices where at(a.character[i].t, old) { a.character[i].t = new }
        }
        animation = a.sanitised
        return new
    }

    /// Keys the camera or a character as it stands now, replacing a key at the same time. Makes the animation if needed.
    mutating func recordKey(_ s: Selection, at time: Double) {
        let who = who(s)
        guard s == .camera || who != nil else { return }
        var a = animation ?? Animation(fps: min(max(camera.fps, 1), 240))
        let t = a.snapped(time)
        if let who {
            a.character.removeAll { $0.who == who.id && abs($0.t - t) < Self.keyTolerance }
            a.character.append(CharKey(t: t, who))
        } else {
            let slot = activeCamera
            func here(_ k: CamKey) -> Bool { (k.cam ?? 0) == slot && abs(k.t - t) < Self.keyTolerance }
            var key = CamKey(t: t, camera, ease: a.camera.first(where: here)?.ease ?? .smooth)
            key.cam = slot == 0 ? nil : slot
            a.camera.removeAll(where: here)
            a.camera.append(key)
        }
        animation = a.sanitised
    }

    /// Keys the camera as it stands as the last position of its move, timed from the one before by the path between them
    /// and the rig's speed. `replacing` moves the last position instead of adding one. The clip is `clip` seconds, or
    /// longer if the move needs it.
    mutating func placePosition(replacing: Bool, clip: Double) {
        var a = animation ?? Animation(fps: min(max(camera.fps, 1), 240))
        var keys = cameraKeys
        let old = replacing ? keys.popLast() : nil
        var key = CamKey(t: 0, camera, ease: old?.ease ?? .smooth)
        key.cam = activeCamera == 0 ? nil : activeCamera
        keys.append(key)
        let n = keys.count - 1
        if n > 0 {
            var seconds = 2.0   // a pan or tilt on a tripod, ASSUMED
            if let speed = camera.moveSpeed { seconds = max(0.5, Interpolate.arc(keys.map(\.position), n - 1, 1) / speed) }
            keys[n].t = keys[n - 1].t + seconds
            let top = camera.supportKind?.maxSpeedMS
            if let top { seconds *= max(1, Interpolate.peakSpeed(keys, n - 1) / top) }
            // whole frames; with a motor rounded up, so rounding never passes its limit
            let least = (0.5 * a.fps - 1e-6).rounded(.up)
            let frames = max(least, top == nil ? (seconds * a.fps).rounded() : (seconds * a.fps - 1e-6).rounded(.up))
            keys[n].t = ((keys[n - 1].t * a.fps).rounded() + frames) / a.fps
        }
        a.camera = a.camera.filter { ($0.cam ?? 0) != activeCamera } + keys
        a.durationS = max(clip, keys[n].t)
        animation = a.sanitised
    }

    func hasKey(_ s: Selection, at time: Double) -> Bool {
        guard let a = animation else { return false }
        let t = a.snapped(time)
        if s == .camera { return cameraKeys.contains { abs($0.t - t) < Self.keyTolerance } }
        guard let who = who(s) else { return false }
        return a.character.contains { $0.who == who.id && abs($0.t - t) < Self.keyTolerance }
    }

    /// Removes the key under the playhead. An animation with no keys left is dropped.
    mutating func deleteKey(_ s: Selection, at time: Double) {
        guard hasKey(s, at: time), var a = animation else { return }
        let t = a.snapped(time), id = who(s)?.id
        let slot = activeCamera
        if s == .camera { a.camera.removeAll { ($0.cam ?? 0) == slot && abs($0.t - t) < Self.keyTolerance } }
        else { a.character.removeAll { $0.who == id && abs($0.t - t) < Self.keyTolerance } }
        animation = a.camera.isEmpty && a.character.isEmpty ? nil : a
    }
}
