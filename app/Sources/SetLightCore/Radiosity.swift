import Accelerate
import Foundation
import simd

/// Diffuse radiosity on the room (BOUNCE.md). Only drawn walls stand between its surfaces; a box has nothing in the way.
public enum Radiosity {
    public struct Patch: Sendable {
        public var center, normal, du, dv: SIMD3<Float>   // du, dv: full cell edges
        public var area, rho: Float
        public var colour: SIMD3<Float>   // reflectance per channel; rho is its luminance
        public init(center: SIMD3<Float>, normal: SIMD3<Float>, du: SIMD3<Float>, dv: SIMD3<Float>, rho: Float, colour: SIMD3<Float>? = nil) {
            self.colour = colour ?? SIMD3(repeating: rho)
            (self.center, self.normal, self.du, self.dv, self.rho) = (center, normal, du, dv, rho)
            area = simd_length(simd_cross(du, dv))
        }
    }

    /// A parallelogram, or with `skew` (how much longer u is at the far end of v) a trapezoid. part: 0 floor, 1 + wall, -1 ceiling.
    struct Face {
        var origin, u, v, normal: SIMD3<Float>; var nu, nv: Int; var rho: Float; var colour: SIMD3<Float>?
        var part = 0, skew = SIMD3<Float>.zero, finish: Finish?
    }

    /// h = max(0.30, sqrt(A_room / 1500)); A_room is the whole box, ceiling included.
    public static func patchSize(room r: Room) -> Float {
        Float(max(0.30, (r.surfaceM2 / 1500).squareRoot()))
    }

    /// Floor, the walls in order (-x, +x, -z, +z in a box), then the ceiling if present.
    static func faces(_ r: Room) -> [Face] {
        let w = Float(r.width), d = Float(r.depth), H = Float(r.height), h = patchSize(room: r)
        let x = w / 2, z = d / 2, wall = Float(r.wallAlbedo)
        func face(_ o: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, _ n: SIMD3<Float>, _ rho: Float, _ colour: SIMD3<Float>?,
                  _ part: Int, _ skew: SIMD3<Float> = .zero, _ finish: Finish? = nil) -> Face {
            var (rho, colour, finish) = (rho, colour, finish)
            if part > 0, r.isCycPainted(part - 1) { finish = nil }
            if let f = finish { let c = f.colour; (rho, colour) = (Float(Finish.luminance(c)), SIMD3<Float>(c)) }
            return Face(origin: o, u: u, v: v, normal: n, nu: max(1, Int((max(simd_length(u), simd_length(u + skew)) / h).rounded())),
                 nv: max(1, Int((simd_length(v) / h).rounded())), rho: rho, colour: colour, part: part, skew: skew, finish: finish)
        }
        func tint(_ c: [Double]?, _ albedo: Double) -> SIMD3<Float>? { r.tinted(c, albedo: albedo).map { SIMD3<Float>($0) } }
        let wallTint = tint(r.wallColor, r.wallAlbedo)
        func paint(_ i: Int) -> SIMD3<Float>? {
            guard let k = r.cycColor, k.count == 3, r.cyc?.contains(i) == true else { return wallTint }
            return SIMD3(Float(k[0]), Float(k[1]), Float(k[2]))
        }
        func side(_ i: Int) -> Float {
            guard let k = r.cycColor, k.count == 3, r.cyc?.contains(i) == true else { return wall }
            return Float(0.2126 * k[0] + 0.7152 * k[1] + 0.0722 * k[2])
        }
        let floorTint = tint(r.floorColor, r.floorAlbedo)
        if r.outdoor == nil, r.walls != nil || !r.gaps.isEmpty {
            return r.shellFaces { o, u, v, n, part, skew, finish in
                part == 0 ? face(o, u, v, n, Float(r.floorAlbedo), floorTint, 0, skew, finish)
                    : part < 0 ? face(o, u, v, n, Float(r.ceilingAlbedo), nil, part, skew, finish)
                    : face(o, u, v, n, side(part - 1), paint(part - 1), part, skew, finish)
            }
        }
        var out = [
            face([-x, 0, -z], [w, 0, 0], [0, 0, d], [0, 1, 0], Float(r.floorAlbedo), floorTint, 0, .zero, r.floorFinish),
            face([-x, 0, -z], [0, 0, d], [0, H, 0], [1, 0, 0], side(0), paint(0), 1, .zero, r.wallFinish),
            face([x, 0, -z], [0, 0, d], [0, H, 0], [-1, 0, 0], side(1), paint(1), 2, .zero, r.wallFinish),
            face([-x, 0, -z], [w, 0, 0], [0, H, 0], [0, 0, 1], side(2), paint(2), 3, .zero, r.wallFinish),
            face([-x, 0, z], [w, 0, 0], [0, H, 0], [0, 0, -1], side(3), paint(3), 4, .zero, r.wallFinish),
        ]
        if r.outdoor != nil { return [out[0]] }   // ground only
        if r.hasCeiling { out.append(face([-x, H, -z], [w, 0, 0], [0, 0, d], [0, -1, 0], Float(r.ceilingAlbedo), nil, -1, .zero, r.ceilingFinish)) }
        return out
    }

    public static func patches(room: Room) -> [Patch] {
        let isOpen = room.isOpen
        return faces(room).flatMap { f -> [Patch] in
            let row = f.v / Float(f.nv)
            return (0..<f.nv).flatMap { j in
                let du = (f.u + f.skew * ((Float(j) + 0.5) / Float(f.nv))) / Float(f.nu)
                return (0..<f.nu).map { i in
                    let c = f.origin + du * (Float(i) + 0.5) + row * (Float(j) + 0.5)
                    let dv = (f.v + f.skew * ((Float(i) + 0.5) / Float(f.nu))) / Float(f.nv)
                    // light leaves through an open window
                    let open = f.part > 0 && isOpen(f.part - 1, c)
                    return Patch(center: c, normal: f.normal, du: du, dv: dv, rho: open ? 0 : f.rho, colour: open ? nil : f.colour)
                }
            }
        }
    }

    private struct Out: @unchecked Sendable { let p: UnsafeMutablePointer<Float> }

    /// Dense row-major N×N: F[i*N+j] is the fraction of light leaving i that reaches j.
    /// Symmetrised (A_i F_ij = A_j F_ji); a closed room then has each row divided by its sum.
    /// `blockers` stand between patches (see `Room.wallBlockers`).
    public static func formFactors(_ patches: [Patch], h: Float, closed: Bool, blockers: [Blocker] = []) -> [Float] {
        let n = patches.count
        guard n > 0 else { return [] }
        func samples(_ s: Int) -> [SIMD3<Float>] {
            patches.flatMap { p in
                (0..<s * s).map { k in
                    p.center + p.du * ((Float(k % s) + 0.5) / Float(s) - 0.5) + p.dv * ((Float(k / s) + 0.5) / Float(s) - 0.5)
                }
            }
        }
        let coarse = samples(2), fine = samples(6), edge = samples(16)
        var F = [Float](repeating: 0, count: n * n)
        F.withUnsafeMutableBufferPointer { buf in
            let out = Out(p: buf.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: n) { i in
                let a = patches[i]
                for j in (i + 1)..<n {
                    let b = patches[j]
                    let between = b.center - a.center
                    // coplanar
                    if simd_dot(a.normal, b.normal) > 0.999 && abs(simd_dot(a.normal, between)) < 1e-4 { continue }
                    let r2c = simd_length_squared(between)
                    // Perpendicular patches sharing an edge have centres < h apart. Their integrand is singular:
                    // 6×6 overshoots by 0.022, which breaks the row sums and the analytic 0.2000, so they get 16×16.
                    let touching = r2c < h * h, near = r2c < 2.25 * h * h
                    let s = touching ? 256 : near ? 36 : 4
                    let dAa = a.area / Float(s), dAb = b.area / Float(s)
                    var sum: Float = 0
                    (touching ? edge : near ? fine : coarse).withUnsafeBufferPointer { pts in
                        for k in (i * s)..<(i * s + s) {
                            for l in (j * s)..<(j * s + s) {
                                let d = pts[l] - pts[k]
                                let cosines = max(0, simd_dot(a.normal, d)) * max(0, -simd_dot(b.normal, d))
                                if cosines == 0 { continue }
                                let r2 = simd_length_squared(d)
                                // mean of the two directions' clamps = reciprocity
                                sum += cosines / r2 * 0.5 * (1 / max(r2, dAb / .pi) + 1 / max(r2, dAa / .pi))
                            }
                        }
                    }
                    if !blockers.isEmpty, sum > 0 {
                        var seen: Float = 0
                        for k in 0..<4 { seen += seenThrough(blockers, coarse[i * 4 + k] + a.normal * 1e-3, coarse[j * 4 + k] + b.normal * 1e-3) }
                        sum *= seen / 4
                    }
                    let G = sum * dAa * dAb / .pi
                    out.p[i * n + j] = G / a.area
                    out.p[j * n + i] = G / b.area
                }
            }
        }
        if closed {
            F.withUnsafeMutableBufferPointer { buf in
                for i in 0..<n {
                    let row = buf.baseAddress! + i * n
                    var sum: Float = 0
                    vDSP_sve(row, 1, &sum, vDSP_Length(n))
                    if sum > 0 { vDSP_vsdiv(row, 1, &sum, row, 1, vDSP_Length(n)) }
                }
            }
        }
        return F
    }

    public struct Solution: Sendable {
        public var M: [SIMD3<Float>]      // exitance, lm/m²
        public var Eind: [SIMD3<Float>]   // F·M, with M = rho·(Ed + Eind)
        public var iterations: Int
        public var converged: Bool
    }

    /// Jacobi: M = rho·(Ed + F·M). Stops when max|ΔM| < 1e-3·max(M) and Σ|ΔM| < 1e-3·ΣM. The second condition is
    /// needed for small bright sources: the first alone stops while 1.8% of the total flux is still missing.
    public static func solve(F: [Float], rho: [Float], Ed: [SIMD3<Float>], warm: [SIMD3<Float>]? = nil, maxIter: Int = 100) -> Solution {
        solve(F: F, colour: rho.map { SIMD3(repeating: $0) }, Ed: Ed, warm: warm, maxIter: maxIter)
    }

    /// The same with a reflectance per channel: a red wall reddens what stands beside it.
    public static func solve(F: [Float], colour rho: [SIMD3<Float>], Ed: [SIMD3<Float>], warm: [SIMD3<Float>]? = nil, maxIter: Int = 100) -> Solution {
        let n = rho.count
        precondition(F.count == n * n && Ed.count == n)
        var M = warm?.count == n ? warm! : (0..<n).map { rho[$0] * Ed[$0] }
        var Eind = [SIMD3<Float>](repeating: .zero, count: n)
        var iterations = 0, converged = n == 0
        while !converged && iterations < maxIter {
            // SIMD3 has a stride of 4 floats, so M is an N×4 matrix.
            F.withUnsafeBufferPointer { f in
                M.withUnsafeBytes { m in
                    Eind.withUnsafeMutableBytes { e in
                        vDSP_mmul(f.baseAddress!, 1, m.baseAddress!.assumingMemoryBound(to: Float.self), 1,
                                  e.baseAddress!.assumingMemoryBound(to: Float.self), 1, vDSP_Length(n), 4, vDSP_Length(n))
                    }
                }
            }
            var delta: Float = 0, top: Float = 0, change: Float = 0, sum: Float = 0
            for i in 0..<n {
                let next = rho[i] * (Ed[i] + Eind[i])
                delta = max(delta, simd_reduce_max(simd_abs(next - M[i])))
                top = max(top, simd_reduce_max(next))
                change += simd_reduce_add(simd_abs(next - M[i]))
                sum += simd_reduce_add(next)
                M[i] = next
            }
            iterations += 1
            converged = delta <= 1e-3 * top && change <= 1e-3 * sum
        }
        return Solution(M: M, Eind: Eind, iterations: iterations, converged: converged)
    }

    /// Indirect illuminance on the six axis directions at a point: +x, -x, +y, -y, +z, -z.
    public static func ambientCube(at p: SIMD3<Float>, patches: [Patch], M: [SIMD3<Float>], blockers: [Blocker] = []) -> [SIMD3<Float>] {
        let axes: [SIMD3<Float>] = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]
        return axes.map { gather(p: p, n: $0, patches: patches, M: M, blockers: blockers) }
    }

    /// A flag, board or frame between a surface and the room: it takes away the bounce coming from behind it
    /// (negative fill). `du`, `dv` are the full edges; `pass` is the fraction that gets through.
    public struct Blocker: Sendable, Equatable {
        public var centre, du, dv: SIMD3<Float>
        public var pass: Float
        public init(centre: SIMD3<Float>, du: SIMD3<Float>, dv: SIMD3<Float>, pass: Float) {
            (self.centre, self.du, self.dv, self.pass) = (centre, du, dv, pass)
        }
        public func through(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            let n = simd_cross(du, dv), d = b - a, down = simd_dot(n, d)
            if abs(down) < 1e-9 { return 1 }
            let t = simd_dot(n, centre - a) / down
            if t <= 0 || t >= 1 { return 1 }
            let q = a + d * t - centre
            let inside = abs(simd_dot(q, du)) <= simd_length_squared(du) / 2 && abs(simd_dot(q, dv)) <= simd_length_squared(dv) / 2
            return inside ? pass : 1
        }
    }

    /// Callers start 1 mm off both surfaces, so neither meets a blocker it lies against.
    private static func seenThrough(_ blockers: [Blocker], _ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        var t: Float = 1
        for o in blockers { t *= o.through(a, b); if t == 0 { break } }
        return t
    }

    /// Indirect illuminance at a point. CPU twin of the `gatherIndirect` kernel.
    public static func gather(p: SIMD3<Float>, n: SIMD3<Float>, patches: [Patch], M: [SIMD3<Float>], blockers: [Blocker] = []) -> SIMD3<Float> {
        var sum = SIMD3<Float>.zero
        for (patch, m) in zip(patches, M) {
            func term(_ x: SIMD3<Float>, _ area: Float) -> Float {
                let d = x - p
                let r2 = max(simd_length_squared(d), 1e-8)
                return max(0, simd_dot(n, d)) * max(0, -simd_dot(patch.normal, d)) * area / (.pi * r2 * r2)
            }
            var k: Float = 0
            if simd_length_squared(patch.center - p) < 4 * patch.area {
                for i in 0..<4 {
                    for j in 0..<4 {
                        k += term(patch.center + patch.du * ((Float(i) + 0.5) / 4 - 0.5) + patch.dv * ((Float(j) + 0.5) / 4 - 0.5), patch.area / 16)
                    }
                }
            } else {
                k = term(patch.center, patch.area)
            }
            if !blockers.isEmpty, k > 0 {
                var seen: Float = 0
                for a in [Float(-0.25), 0.25] {
                    for b in [Float(-0.25), 0.25] {
                        let x = patch.center + patch.du * a + patch.dv * b
                        seen += seenThrough(blockers, p + n * 1e-3, x + patch.normal * 1e-3)
                    }
                }
                k *= seen / 4
            }
            sum += m * k
        }
        return sum
    }
}
