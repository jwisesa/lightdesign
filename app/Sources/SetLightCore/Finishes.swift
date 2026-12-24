import Foundation
import simd
import Synchronization

/// What a wall, floor or ceiling is made of or painted with. One reflectance serves the picture, the bounce and the meter.
public struct Finish: Codable, Hashable, Sendable {
    public var material: String        // SurfaceMaterial.id; one this version does not know shows as plain paint
    public var tint: [Double]?         // linear RGB, only its hue counts; nil = the material's own colour
    public var reflectance: Double?    // nil = the material's typical one
    public init(_ material: String, tint: [Double]? = nil, reflectance: Double? = nil) { (self.material, self.tint, self.reflectance) = (material, tint, reflectance) }
    public static let reflectances = 0.02...0.9

    var sanitised: Finish {
        var f = self
        f.tint = tint.flatMap { $0.count == 3 && $0.allSatisfy(\.isFinite) ? $0.map { min(max($0, 0), 1) } : nil }
        f.reflectance = reflectance.flatMap { $0.isFinite ? min(max($0, Self.reflectances.lowerBound), Self.reflectances.upperBound) : nil }
        return f
    }

    /// Mean colour of the finished surface, linear. A strong tint cannot reach a high reflectance: no channel goes past 1.
    public var colour: SIMD3<Double> {
        let m = SurfaceMaterial.of(material), rho = reflectance ?? m?.reflectance ?? 0.5
        return Room().tinted(tint ?? m?.colour ?? m?.mean, albedo: rho) ?? SIMD3(repeating: rho)
    }
    static func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
}

/// The finish of one floor area: the closed area `at` is in.
public struct FloorFinish: Codable, Hashable, Sendable {
    public var at: [Double]            // x, z in metres
    public var finish: Finish
}

/// data/materials.json. Tile sizes are ASSUMED (from counting courses, boards and tiles in the picture).
public struct SurfaceMaterial: Codable, Equatable, Sendable, Identifiable {
    public var id, name: String
    public var use: [String]           // wall, floor, ceiling: where it is offered
    public var reflectance: Double     // typical, not measured
    public var basis: String           // DATASHEET (a published table, `sourceUrl`) or ASSUMED
    public var sourceUrl: String?
    public var mean: [Double]          // mean linear colour of the texture; of a paint, its colour
    public var colour: [Double]?       // hue to show instead of the texture's own, ASSUMED: lifting a dark picture oversaturates it
    public var paint: Bool?            // the user picks the colour
    public var folder: String?         // in data/textures; nil = plain paint
    public var albedo: String?         // nil = diffuse.jpg
    public var tileM: Double?          // width of the picture on the wall
    public var roughness: Double?      // ASSUMED, for sets without an ARM map that shine
    public var directory: URL?         // resolved by Catalog.load

    public var picture: URL? { directory?.appending(path: albedo ?? "diffuse.jpg") }
    var maps: SurfaceMaps? { picture.map { SurfaceMaps(albedo: $0, normal: directory?.appending(path: "nor_gl.jpg"), alpha: false) } }

    /// The table `Catalog.load` read last: the bounce asks for reflectances without having a catalog.
    private static let store = Mutex<[String: SurfaceMaterial]>([:])
    static func register(_ list: [SurfaceMaterial]) { store.withLock { $0 = Dictionary(list.map { ($0.id, $0) }) { a, _ in a } } }
    static func of(_ id: String) -> SurfaceMaterial? { store.withLock { $0[id] } }
}

public extension Room {
    /// Every place a finish can go.
    enum Place: Hashable, Sendable { case allWalls, wall(Int, left: Bool), floor(SIMD2<Double>?), ceiling }

    /// Of one side of a wall (left or right looking from a to b); nil = the old plain walls.
    func finish(wall i: Int, left: Bool) -> Finish? {
        guard let walls, walls.indices.contains(i) else { return wallFinish }
        return (left ? walls[i].leftFinish : walls[i].rightFinish) ?? wallFinish
    }
    func finish(floorArea k: Int?) -> Finish? {
        guard let k, let own = floorFinishes?.last(where: { shell.area(at: $0.at.simd2) == k }) else { return floorFinish }
        return own.finish
    }
    func finish(at place: Place) -> Finish? {
        switch place {
        case .allWalls: wallFinish
        case .wall(let i, let left): finish(wall: i, left: left)
        case .floor(let p): finish(floorArea: p.flatMap { shell.area(at: $0) })
        case .ceiling: ceilingFinish
        }
    }

    /// Outside the room an outer wall is not seen, so both its sides take the finish. False when nothing is there to finish.
    mutating func setFinish(_ f: Finish?, at place: Place) -> Bool {
        switch place {
        case .allWalls:
            guard outdoor == nil else { return false }
            wallFinish = f
            for i in (walls ?? []).indices { (walls![i].leftFinish, walls![i].rightFinish) = (nil, nil) }
        case .wall(let i, let left):
            guard outdoor == nil, wallList.indices.contains(i) else { return false }
            let both = !hasTwoSides(wall: i)
            return updateWall(i) { w in
                if both || left { w.leftFinish = f }
                if both || !left { w.rightFinish = f }
            }
        case .floor(let p):
            guard let p, let k = shell.area(at: p), shell.areas.count > 1 else { (floorFinish, floorFinishes) = (f, nil); return true }
            var list = (floorFinishes ?? []).filter { shell.area(at: $0.at.simd2).map { $0 != k } ?? false }
            if let f { list.append(FloorFinish(at: [p.x, p.y], finish: f)) }
            floorFinishes = list.isEmpty ? nil : list
        case .ceiling:
            guard isRoofed else { return false }
            ceilingFinish = f
        }
        return true
    }

    /// Does wall `i` show a cyc's paint instead of its finish?
    func isCycPainted(_ i: Int) -> Bool { cycColor?.count == 3 && cyc?.contains(i) == true }

    /// The room without anything that only colours it.
    var bare: Room {
        var r = self
        (r.wallFinish, r.floorFinish, r.ceilingFinish, r.floorFinishes) = (nil, nil, nil, nil)
        for i in (r.walls ?? []).indices { (r.walls![i].leftFinish, r.walls![i].rightFinish) = (nil, nil) }
        return r
    }

    internal mutating func sanitiseFinishes() {
        (wallFinish, floorFinish, ceilingFinish) = (wallFinish?.sanitised, floorFinish?.sanitised, ceilingFinish?.sanitised)
        floorFinishes = floorFinishes.map { $0.prefix(Wall.maxCount).filter { $0.at.count == 2 && $0.at.allSatisfy(\.isFinite) }.map { FloorFinish(at: $0.at, finish: $0.finish.sanitised) } }
    }
}

public extension SetBuild {
    /// What a finish dropped here goes on: the wall side, the floor area or the ceiling in front.
    static func place(under ray: Ray, _ room: Room, reach: Double) -> Room.Place? {
        guard room.outdoor == nil else { return .floor(nil) }
        if let hit = wall(under: ray, room, reach: reach, standing: true) {
            let w = room.wallList[hit.wall], n = SIMD2(-w.direction.y, w.direction.x)
            if hit.y != nil { return .wall(hit.wall, left: simd_dot(SIMD2(ray.direction.x, ray.direction.z), n) < 0) }
            // seen from above: the side the pointer is on
            return Gizmo.planeHit(ray, point: .zero, normal: SIMD3(0, 1, 0)).map { .wall(hit.wall, left: simd_dot(SIMD2($0.x, $0.z) - w.middle, n) > 0) }
        }
        if ray.direction.y > 0 {
            return Gizmo.planeHit(ray, point: SIMD3(0, room.height, 0), normal: SIMD3(0, 1, 0)).flatMap { room.isRoofed && room.contains($0) ? .ceiling : nil }
        }
        return Gizmo.planeHit(ray, point: .zero, normal: SIMD3(0, 1, 0)).flatMap { room.contains($0) ? .floor(SIMD2($0.x, $0.z)) : nil }
    }
}

public extension Room {
    /// A partition: each side has its own finish.
    func hasTwoSides(wall i: Int) -> Bool { shell.pieces.contains { $0.wall == i && !$0.isOuter } }
}

public extension SceneDocument {
    /// Is it the left side of wall `i` that the third eye looks at?
    func facing(wall i: Int) -> Bool {
        let w = room.wallList[i], az = orbit.azimuthDeg * .pi / 180, out = orbit.distanceM * cos(orbit.elevationDeg * .pi / 180)
        return simd_dot(SIMD2(orbit.target.x + sin(az) * out, orbit.target.z + cos(az) * out) - w.middle, SIMD2(-w.direction.y, w.direction.x)) >= 0
    }
}

private extension [Double] {
    var simd2: SIMD2<Double> { count == 2 ? SIMD2(self[0], self[1]) : .zero }
}
