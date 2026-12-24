import Foundation
import simd

// Procedural meshes. Everything is baked into world space; DrawItem.transform stays identity.
typealias V3 = SIMD3<Float>

extension simd_float4 {
    var xyz3: V3 { V3(x, y, z) }
}

extension Mesh {
    static func merged(_ parts: [Mesh]) -> Mesh {
        var p: [V3] = [], n: [V3] = [], i: [UInt32] = []
        for part in parts {
            let base = UInt32(p.count)
            p += part.positions; n += part.normals; i += part.indices.map { $0 + base }
        }
        var out = Mesh(positions: p, normals: n, indices: i, isLines: parts.first?.isLines ?? false)
        out.uvs = parts.flatMap(\.uvs)
        return out
    }

    func transformed(by m: simd_float4x4) -> Mesh {
        let r = simd_float3x3(m.columns.0.xyz3, m.columns.1.xyz3, m.columns.2.xyz3)
        var out = Mesh(positions: positions.map { (m * SIMD4($0, 1)).xyz3 },
                    normals: normals.map { simd_normalize(r * $0) },
                    indices: indices, isLines: isLines)
        out.uvs = uvs
        return out
    }
}

enum Prim {
    static func translation(_ t: V3) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t, 1)))
    }

    /// Orthonormal frame: local X, Y, Z mapped to the given axes, placed at `origin`.
    static func affine(x: V3, y: V3, z: V3, origin o: V3) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(o, 1)))
    }

    /// Local +Y mapped to `dir` (normalised here), placed at `origin`.
    static func frame(origin o: V3, dir d: V3) -> simd_float4x4 {
        let y = simd_normalize(d)
        let helper: V3 = abs(y.x) < 0.9 ? V3(1, 0, 0) : V3(0, 0, 1)
        let x = simd_normalize(simd_cross(helper, y))
        return affine(x: x, y: y, z: simd_cross(x, y), origin: o)
    }

    /// Quad with an explicit normal. Winding is fixed so the triangle normal agrees with `n`.
    static func quad(_ p0: V3, _ p1: V3, _ p2: V3, _ p3: V3, normal n: V3) -> Mesh {
        let flip = simd_dot(simd_cross(p1 - p0, p2 - p0), n) < 0
        return Mesh(positions: [p0, p1, p2, p3], normals: [V3](repeating: n, count: 4),
                    indices: flip ? [0, 2, 1, 0, 3, 2] : [0, 1, 2, 0, 2, 3])
    }

    /// Axis-aligned box centred on the origin, `size` = full extents along local X, Y, Z.
    static func box(size: V3) -> Mesh {
        let h = size / 2
        var parts: [Mesh] = []
        for k in 0..<3 {
            let u = (k + 1) % 3, v = (k + 2) % 3
            for s: Float in [-1, 1] {
                var n = V3.zero; n[k] = s
                var c = V3.zero; c[k] = s * h[k]
                var eu = V3.zero; eu[u] = h[u]
                var ev = V3.zero; ev[v] = h[v]
                parts.append(quad(c - eu - ev, c + eu - ev, c + eu + ev, c - eu + ev, normal: n))
            }
        }
        return .merged(parts)
    }

    /// Surface of revolution about +Y. Rings run top to bottom; each ring is (radius, height, normal radial, normal Y).
    static func revolve(_ rings: [(r: Float, y: Float, nr: Float, ny: Float)], segments: Int = 24) -> Mesh {
        var pos: [V3] = [], nor: [V3] = [], idx: [UInt32] = []
        for ring in rings {
            for j in 0...segments {
                let a = Float(j) / Float(segments) * 2 * .pi
                let c = cos(a), s = sin(a)
                pos.append(V3(ring.r * c, ring.y, ring.r * s))
                nor.append(V3(ring.nr * c, ring.ny, ring.nr * s))
            }
        }
        for k in 0..<(rings.count - 1) {
            for j in 0..<segments {
                let a = UInt32(k * (segments + 1) + j), b = UInt32((k + 1) * (segments + 1) + j)
                idx += [a, a + 1, b, a + 1, b + 1, b]
            }
        }
        return Mesh(positions: pos, normals: nor, indices: idx)
    }

    /// Cylinder from y=0 to y=length along +Y, with flat caps.
    static func cylinderY(radius r: Float, length L: Float) -> Mesh {
        revolve([(0, L, 0, 1), (r, L, 0, 1), (r, L, 1, 0), (r, 0, 1, 0), (r, 0, 0, -1), (0, 0, 0, -1)])
    }

    /// Capsule along +Y from y=0 to y=length, hemispherical ends. length 0 gives a sphere.
    static func capsuleY(radius r: Float, length L: Float, arcSteps: Int = 8) -> Mesh {
        var rings: [(r: Float, y: Float, nr: Float, ny: Float)] = []
        for i in 0...arcSteps {                       // top cap, pole to equator
            let t = Float(i) / Float(arcSteps) * (.pi / 2)
            rings.append((r * sin(t), L + r * cos(t), sin(t), cos(t)))
        }
        for i in 0...arcSteps {                       // bottom cap, equator to pole
            let t = .pi / 2 + Float(i) / Float(arcSteps) * (.pi / 2)
            rings.append((r * sin(t), r * cos(t), sin(t), cos(t)))
        }
        return revolve(rings)
    }

    static func cylinder(from a: V3, to b: V3, radius r: Float) -> Mesh {
        let d = b - a, L = simd_length(d)
        let dir = L > 1e-6 ? d : V3(0, 1, 0)
        return cylinderY(radius: r, length: L).transformed(by: frame(origin: a, dir: dir))
    }

    static func capsule(from a: V3, to b: V3, radius r: Float) -> Mesh {
        let d = b - a, L = simd_length(d)
        let dir = L > 1e-6 ? d : V3(0, 1, 0)
        return capsuleY(radius: r, length: L).transformed(by: frame(origin: a, dir: dir))
    }

    static func sphere(center c: V3, radius r: Float) -> Mesh {
        capsuleY(radius: r, length: 0).transformed(by: translation(c))
    }

    /// Line list; each pair is one segment.
    static func lines(_ segs: [(V3, V3)]) -> Mesh {
        var pos: [V3] = [], idx: [UInt32] = []
        for (a, b) in segs {
            idx += [UInt32(pos.count), UInt32(pos.count + 1)]
            pos += [a, b]
        }
        return Mesh(positions: pos, normals: [V3](repeating: V3(0, 1, 0), count: pos.count), indices: idx, isLines: true)
    }
}
