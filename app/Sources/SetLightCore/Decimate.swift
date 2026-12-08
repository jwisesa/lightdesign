import simd

/// Vertex clustering on a uniform grid: all vertices in a cell become their mean.
// ponytail: no quadric error metric, so thin parts and sharp edges soften; swap in QEM if scans look poor.
enum Decimate {
    /// The meshes with at most `limit` triangles in all, clustered with one common cell size (the smallest
    /// found by bisection). Untextured only: uvs are dropped.
    static func cluster(_ meshes: [Mesh], to limit: Int) -> (meshes: [Mesh], cellM: Float) {
        guard let first = meshes.lazy.compactMap(\.positions.first).first else { return (meshes, 0) }
        var lo = first, hi = first
        for m in meshes { for p in m.positions { lo = simd_min(lo, p); hi = simd_max(hi, p) } }
        let extent = max(simd_reduce_max(hi - lo), 1e-6)
        func keys(_ m: Mesh, _ cell: Float) -> [UInt64] {
            m.positions.map { p in
                let q = SIMD3<UInt32>((p - lo) / cell, rounding: .down)
                return UInt64(q.x) | UInt64(q.y) << 21 | UInt64(q.z) << 42
            }
        }
        func survivors(_ cell: Float) -> Int {
            var n = 0
            for m in meshes {
                let k = keys(m, cell)
                for i in stride(from: 0, to: m.indices.count - 2, by: 3) {
                    let a = k[Int(m.indices[i])], b = k[Int(m.indices[i + 1])], c = k[Int(m.indices[i + 2])]
                    if a != b && b != c && a != c { n += 1 }
                }
            }
            return n
        }
        var small = extent / 100_000, large = extent
        for _ in 0..<12 {
            let mid = (small * large).squareRoot()
            if survivors(mid) > limit { small = mid } else { large = mid }
        }
        let out = meshes.map { m -> Mesh in
            let k = keys(m, large)
            var slot: [UInt64: UInt32] = [:]
            var map = [UInt32](repeating: 0, count: k.count)
            var sum: [SIMD3<Float>] = [], normal: [SIMD3<Float>] = [], color: [SIMD3<Float>] = [], count: [Float] = []
            let coloured = m.colors.count == m.positions.count
            for i in m.positions.indices {
                let j: UInt32
                if let s = slot[k[i]] {
                    j = s
                } else {
                    j = UInt32(sum.count)
                    slot[k[i]] = j
                    sum.append(.zero); normal.append(.zero); count.append(0)
                    if coloured { color.append(.zero) }
                }
                map[i] = j
                sum[Int(j)] += m.positions[i]; normal[Int(j)] += m.normals[i]; count[Int(j)] += 1
                if coloured { color[Int(j)] += m.colors[i] }
            }
            var indices: [UInt32] = []
            for i in stride(from: 0, to: m.indices.count - 2, by: 3) {
                let a = map[Int(m.indices[i])], b = map[Int(m.indices[i + 1])], c = map[Int(m.indices[i + 2])]
                if a != b && b != c && a != c { indices += [a, b, c] }
            }
            var r = Mesh(positions: zip(sum, count).map { $0 / $1 },
                         normals: normal.map { let l = simd_length($0); return l > 1e-6 ? $0 / l : SIMD3(0, 1, 0) }, indices: indices)
            r.colors = zip(color, count).map { $0 / $1 }
            return r
        }
        return (out, large)
    }
}
