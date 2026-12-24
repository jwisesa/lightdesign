import simd

public extension Mesh {
    /// Each triangle split in four, the new points bulged to follow the vertex normals (Phong tessellation,
    /// 3/4 strength). Rounds a low-poly silhouette; flat faces with their own normals stay flat. For stills, and people in the live views.
    func smoothed() -> Mesh {
        guard !isLines, normals.count == positions.count else { return self }
        var out = self
        var made: [UInt64: UInt32] = [:]
        let textured = uvs.count == positions.count, coloured = colors.count == positions.count
        func middle(_ a: UInt32, _ b: UInt32) -> UInt32 {
            let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
            if let hit = made[key] { return hit }
            let i = Int(a), j = Int(b)
            let mid = (positions[i] + positions[j]) / 2
            func onPlane(_ v: Int) -> SIMD3<Float> { mid - simd_dot(mid - positions[v], normals[v]) * normals[v] }
            let new = UInt32(out.positions.count)
            // at most 1 cm (ASSUMED): a door or crate whose corner normals are shared would swell into a cushion
            let bulge = ((onPlane(i) + onPlane(j)) / 2 - mid) * 0.75, far = simd_length(bulge)
            out.positions.append(mid + bulge * min(1, 0.01 / max(far, 1e-9)))
            let n = normals[i] + normals[j]
            out.normals.append(simd_length_squared(n) > 0 ? simd_normalize(n) : normals[i])
            if textured { out.uvs.append((uvs[i] + uvs[j]) / 2) }
            if coloured { out.colors.append((colors[i] + colors[j]) / 2) }
            out.between.append(SIMD2(a, b))
            made[key] = new
            return new
        }
        (out.coarse, out.between, out.indices) = (indices, [], [])
        out.indices.reserveCapacity(indices.count * 4)
        for t in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = indices[t], b = indices[t + 1], c = indices[t + 2]
            let ab = middle(a, b), bc = middle(b, c), ca = middle(c, a)
            out.indices += [a, ab, ca, ab, b, bc, ca, bc, c, ab, bc, ca]
        }
        return out
    }
}
