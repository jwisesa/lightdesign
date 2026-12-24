import simd

public enum Placement {
    /// Where a ray meets the floor, kept inside the room. Nil when it never comes down (horizon, front or side view).
    public static func floorPoint(_ ray: Ray, room: Room) -> SIMD3<Double>? {
        guard ray.direction.y < -1e-3 else { return nil }
        let t = -ray.origin.y / ray.direction.y
        guard t > 0 else { return nil }
        let p = ray.origin + ray.direction * t
        let b = room.bounds
        return SIMD3(min(max(p.x, b.min.x), b.max.x), 0, min(max(p.z, b.min.y), b.max.y))
    }
}
