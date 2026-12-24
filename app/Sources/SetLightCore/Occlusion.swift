import Foundation
import simd

/// What stands between a point and a light, for the meter. The quads are the shader's own (`netFactor` is the twin of `quads`),
/// so meter and picture agree on flags, nets, frames, boards and barn doors.
/// ponytail: people are spheres along head and body (ASSUMED radii); ceilings, props and stands do not block the meter.
public struct Occluders: Sendable {
    public var quads: [[SIMD4<Float>]] = []
    public var people: [SIMD4<Float>] = []   // centre, radius

    public init(quads: [[SIMD4<Float>]] = [], people: [SIMD4<Float>] = []) { (self.quads, self.people) = (quads, people) }
    /// `lights`: what `Photometry.renderLights` gives, when the caller has it.
    public init(_ s: SceneDocument, _ c: Catalog, lights: [RenderLight]? = nil) {
        quads = (s.gripSurfaces(c) + s.leafSurfaces(c)).compactMap(\.net) + s.wallQuads(lights ?? Photometry.renderLights(s, c))
        people = s.cast.filter { !s.isHidden($0.0) }.flatMap { Self.spheres($0.1, c) }
    }

    static func spheres(_ m: Mannequin, _ c: Catalog) -> [SIMD4<Float>] {
        let face = ViewMath.f3(m.facePoint(c)), a = Float(m.yawDeg) * .pi / 180, foot = ViewMath.f3(m.position)
        let head = face - SIMD3(sin(a), 0, cos(a)) * 0.09
        let neck = head - SIMD3(0, 0.38, 0), low = SIMD3(foot.x, foot.y + 0.2, foot.z)
        if let l = m.limbs(c) {   // posed by hand: along the trunk, arms and legs as they are
            func along(_ line: [SIMD3<Float>], _ r: Float) -> [SIMD4<Float>] {
                zip(line, line.dropFirst()).flatMap { a, b in
                    let n = max(1, Int(simd_distance(a, b) / (r * 1.4)))
                    return (0...n).map { SIMD4(a + (b - a) * (Float($0) / Float(n)), r) }
                }
            }
            let shoulders = (l.arms[0][0] + l.arms[1][0]) / 2
            return [SIMD4(head, 0.11)] + along([shoulders, l.hips], 0.17) + l.arms.flatMap { along($0, 0.05) } + l.legs.flatMap { along($0, 0.08) }
        }
        let n = max(1, Int((neck.y - low.y) / 0.12))
        return [SIMD4(head, 0.11)] + (0...n).map { SIMD4(neck + (low - neck) * (Float($0) / Float(n)), 0.17) }
    }

    /// 0 when a person is between `p` and `q`. The one standing right at `p` (the face the meter is held to) does not count.
    func clear(_ p: SIMD3<Float>, _ q: SIMD3<Float>) -> Bool {
        let d = q - p, dd = max(simd_length_squared(d), 1e-9)
        return !people.contains { s in
            let o = SIMD3(s.x, s.y, s.z) - p
            guard simd_length(o) > s.w + 0.03 else { return false }
            return simd_length(o - d * min(max(simd_dot(o, d) / dd, 0), 1)) < s.w
        }
    }

    /// Fraction of `l` that passes the quads on its way to `p`. Twin of `netFactor`.
    public func passed(_ p: SIMD3<Float>, _ l: RenderLight) -> Float {
        // 1.0001: pieces that cover a source between them add up to 1 less a rounding error, and dark must be dark
        var t: Float = 1, walls = SIMD2<Float>.zero, group: Float = 0
        let axis = simd_normalize(l.direction), ray = l.directional ? -axis * simd_length(l.position - p) : l.position - p
        var (right, up) = l.sourceAxes
        let panel = l.kind == .panel && !l.directional, size = l.sourceSize
        (right, up) = (right * (panel ? l.panelSizeM.x : size), up * (panel ? l.panelSizeM.y : size))
        for q in quads {
            func xyz(_ v: SIMD4<Float>) -> SIMD3<Float> { SIMD3(v.x, v.y, v.z) }
            let n = xyz(q[1]), c = xyz(q[0]) - p, rn = simd_dot(ray, n), s = simd_dot(c, n) / rn
            guard s > 1e-4, s < 1 else { continue }
            let h = ray * s - c, a = right - ray * (simd_dot(right, n) / rn), b = up - ray * (simd_dot(up, n) / rn)
            func cover(_ axis: SIMD4<Float>) -> Float {
                let e = xyz(axis), at = simd_dot(h, e), w = max(s * (abs(simd_dot(a, e)) + abs(simd_dot(b, e))), 0.002)
                return min(max((min(at + w / 2, axis.w) - max(at - w / 2, -axis.w)) / w, 0), 1)
            }
            let held = (1 - q[0].w) * cover(q[2]) * cover(q[3])
            if q[1].w != group { (t, walls, group) = (t * (1 - min(walls.max() * 1.0001, 1)), .zero, q[1].w) }
            if group == 0 { t *= 1 - held } else { walls[rn > 0 ? 0 : 1] += held }
        }
        return t * (1 - min(walls.max() * 1.0001, 1))
    }
}

public extension RenderLight {
    /// Width and height axes of the source face, as the shaders have them.
    var sourceAxes: (right: SIMD3<Float>, up: SIMD3<Float>) {
        let f = simd_normalize(direction), up: SIMD3<Float> = abs(f.y) > 0.99 ? [0, 0, 1] : [0, 1, 0]
        let right = simd_normalize(simd_cross(f, up))
        return (right, simd_cross(right, f))
    }
    /// How wide the source is, for soft edges: panel or softbox face, a spot's reflector mouth or lens,
    /// the sun 0.53 degrees across as seen from its shadow camera.
    var sourceSize: Float {
        directional ? 2 * tan(0.265 * .pi / 180) * Photometry.sunStandOffM : kind == .panel ? max(panelSizeM.x, panelSizeM.y) : sourceM
    }

    /// Lux at `p` on a surface facing `n`. Panels are 4x4 emitters, as in the picture.
    func lux(at p: SIMD3<Double>, normal n: SIMD3<Double>, sigma: Double = 0, behind o: Occluders? = nil) -> Double {
        let o = castsShadows ? o : nil, eye = ViewMath.f3(p), axis = simd_normalize(SIMD3<Double>(direction))
        if directional {
            let cosine = -simd_dot(n, axis)
            guard cosine > 0, o?.clear(eye, eye - ViewMath.f3(axis) * 30) ?? true else { return 0 }
            return Double(candela) * cosine * Double(o?.passed(eye, self) ?? 1)
        }
        guard candela > 0 else { return 0 }
        let (right, up) = sourceAxes, side = kind == .panel ? 4 : 1
        var sum = 0.0
        for i in 0..<side {
            for j in 0..<side {
                let at = side == 1 ? position : position + right * (((Float(i) + 0.5) / 4 - 0.5) * panelSizeM.x) + up * (((Float(j) + 0.5) / 4 - 0.5) * panelSizeM.y)
                let v = p - SIMD3<Double>(at), d = simd_length(v)
                guard d > 1e-6, o?.clear(eye, at) ?? true else { continue }
                let w = v / d, cosAxis = simd_dot(axis, w)
                let profile: Double
                if let ies {
                    let (r, u) = IESProfile.frame(axis: direction)
                    profile = Double(ies.relative(towards: ViewMath.f3(w), axis: ViewMath.f3(axis), right: r, up: u))
                } else if exponent > 0 {
                    profile = pow(max(0, cosAxis), Double(exponent))
                } else if kind == .panel {
                    profile = max(0, cosAxis)
                } else {
                    let beam = max(Double(beamDeg), 1e-6), theta = acos(min(1, max(-1, cosAxis))) * 180 / .pi
                    profile = theta > 1.5 * beam ? 0 : exp(-log(2.0) * pow(theta / (beam / 2), 2))
                }
                sum += profile * max(0, -simd_dot(n, w)) / (d * d) * exp(-sigma * d)
            }
        }
        return sum > 0 ? Double(candela) * sum / Double(side * side) * Double(o?.passed(eye, self) ?? 1) : 0
    }
}
