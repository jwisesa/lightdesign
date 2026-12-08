import simd

public enum Placement {
    /// Where a ray meets the floor, kept inside the room. Nil when it never comes down (horizon, front or side view).
    public static func floorPoint(_ ray: Ray, room: Room) -> SIMD3<Double>? {
        guard ray.direction.y < -1e-3 else { return nil }
        let t = -ray.origin.y / ray.direction.y
        guard t > 0 else { return nil }
        let p = ray.origin + ray.direction * t
        return SIMD3(min(max(p.x, -room.width / 2), room.width / 2), 0, min(max(p.z, -room.depth / 2), room.depth / 2))
    }
}
