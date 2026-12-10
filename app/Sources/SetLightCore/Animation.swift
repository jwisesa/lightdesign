import Foundation
import simd

// Camera and character keyframes. Pure: `sample(at:)` turns a document into the document at that time.

public enum Ease: String, Codable, Sendable, CaseIterable { case linear, smooth }

public struct CamKey: Codable, Equatable, Sendable {
    public var t: Double
    public var position: SIMD3<Double>
    public var yawDeg, pitchDeg, rollDeg, focalMm, focusM: Double
    public var ease: Ease            // of the segment that starts here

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

    public init(t: Double, _ m: Mannequin) { (self.t, position, yawDeg, who) = (t, m.position, m.yawDeg, m.id) }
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
        if let (i, j, linear) = Interpolate.segment(a.camera.map(\.t), t) {
            let k = a.camera[i], n = a.camera[j]
            let u = k.ease == .smooth ? linear * linear * (3 - 2 * linear) : linear
            if i == j || u == 0 {
                (s.camera.position, s.camera.yawDeg, s.camera.pitchDeg, s.camera.rollDeg, s.camera.focalMm, s.camera.focusM)
                    = (k.position, k.yawDeg, k.pitchDeg, k.rollDeg, k.focalMm, k.focusM)
            } else {
                s.camera.position = Interpolate.spline(i > 0 ? a.camera[i - 1].position : nil, k.position, n.position,
                                                       j + 1 < a.camera.count ? a.camera[j + 1].position : nil, u)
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
                if i == j || u == 0 {
                    (who.position, who.yawDeg) = (k.position, k.yawDeg)
                } else {
                    who.position = Interpolate.spline(i > 0 ? keys[i - 1].position : nil, k.position, n.position,
                                                      j + 1 < keys.count ? keys[j + 1].position : nil, u)
                    who.yawDeg = Interpolate.angle(k.yawDeg, n.yawDeg, u)
                }
            }
        }
        return s
    }

    /// The camera path for the third eye: points along it, and where the keys are.
    func cameraPath(stepsPerKey: Int = 24) -> (line: [SIMD3<Double>], keys: [SIMD3<Double>]) {
        guard let keys = animation?.camera, let first = keys.first else { return ([], []) }
        var line = [first.position]
        for (a, b) in zip(keys, keys.dropFirst()) {
            for i in 1...stepsPerKey { line.append(sample(at: a.t + (b.t - a.t) * Double(i) / Double(stepsPerKey)).camera.position) }
        }
        return (line, keys.map(\.position))
    }

    private static let keyTolerance = 1e-6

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
            let old = a.camera.first { abs($0.t - t) < Self.keyTolerance }
            a.camera.removeAll { abs($0.t - t) < Self.keyTolerance }
            a.camera.append(CamKey(t: t, camera, ease: old?.ease ?? .smooth))
        }
        animation = a.sanitised
    }

    func hasKey(_ s: Selection, at time: Double) -> Bool {
        guard let a = animation else { return false }
        let t = a.snapped(time)
        if s == .camera { return a.camera.contains { abs($0.t - t) < Self.keyTolerance } }
        guard let who = who(s) else { return false }
        return a.character.contains { $0.who == who.id && abs($0.t - t) < Self.keyTolerance }
    }

    /// Removes the key under the playhead. An animation with no keys left is dropped.
    mutating func deleteKey(_ s: Selection, at time: Double) {
        guard hasKey(s, at: time), var a = animation else { return }
        let t = a.snapped(time), id = who(s)?.id
        if s == .camera { a.camera.removeAll { abs($0.t - t) < Self.keyTolerance } }
        else { a.character.removeAll { $0.who == id && abs($0.t - t) < Self.keyTolerance } }
        animation = a.camera.isEmpty && a.character.isEmpty ? nil : a
    }
}
