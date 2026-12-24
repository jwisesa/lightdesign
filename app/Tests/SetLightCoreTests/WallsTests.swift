import Foundation
import Testing
import simd
@testable import SetLightCore

/// FNV-1a over the bits of every number of a room's meshes and patches.
private func fingerprint(_ r: Room) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    func add(_ v: Float) { h = (h ^ UInt64(v.bitPattern)) &* 0x100000001b3 }
    func add(_ v: SIMD3<Float>) { add(v.x); add(v.y); add(v.z) }
    for (m, rho) in SceneMeshes.roomParts(r) { m.positions.forEach(add); m.normals.forEach(add); m.indices.forEach { add(Float($0)) }; add(rho) }
    for p in Radiosity.patches(room: r) { add(p.center); add(p.normal); add(p.du); add(p.dv); add(p.area); add(p.rho); add(p.colour) }
    return h
}

private func painted() -> Room {
    var r = Room(width: 7.3, depth: 4.1, height: 2.7, hasCeiling: true)
    (r.cyc, r.cycColor, r.wallColor, r.floorColor) = ([2, 0], [0.1, 0.45, 0.12], [0.5, 0.4, 0.3], [0.2, 0.3, 0.4])
    r.skyLuminance = 3000
    r.windows = [Window(wall: 1, centerM: 0.4, sillM: 0.9, widthM: 1.5, heightM: 1.3), Window(wall: 3, centerM: -1, sillM: 0, widthM: 0.9, heightM: 2.1)]
    r.windows![1].door = true
    return r
}


/// A closed chain of walls through these x, z corners.
private func ring(_ p: [[Double]]) -> [Wall] { p.indices.map { Wall(a: p[$0], b: p[($0 + 1) % p.count]) } }
private func room(_ walls: [Wall], ceiling: Bool = true) -> Room { var r = Room(hasCeiling: ceiling); r.walls = walls; return r }
private let L = ring([[0, 0], [6, 0], [6, 3], [3, 3], [3, 7], [0, 7]])   // 18 + 12 m²
/// 4 x 4 m and 3 x 4 m either side of x = 0, the partition last.
private func twoRooms(_ opening: ((inout Window) -> Void)? = nil) -> Room {
    var r = room(ring([[-4, 0], [3, 0], [3, 4], [-4, 4]]) + [Wall(a: [0, 0], b: [0, 4])])
    if let opening { var w = Window(wall: 4, centerM: 0, sillM: 0, widthM: 1, heightM: 2.1); opening(&w); r.windows = [w] }
    return r
}
private func scene(_ r: Room, lamp: SIMD3<Double>, toward: SIMD3<Double>) -> SceneDocument {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.room = r
    s.character.position = [40, 0, 40]   // out of the way
    let a = ViewMath.angles(from: lamp, to: toward)
    var l = LightInstance(fixtureId: "none", name: "Key", position: lamp, yawDeg: a.yaw, tiltDeg: a.pitch)
    (l.candelaOverride, l.beamDegOverride) = (10_000, 60)
    s.lights = [l]
    return s
}
private func meter(_ s: SceneDocument, _ p: SIMD3<Double>, _ n: SIMD3<Double> = [0, 1, 0]) -> Double {
    Photometry.illuminance(at: p, normal: n, s, Catalog(), occluded: true).reduce(0) { $0 + $1.1 }
}
private func factors(_ r: Room, closed: Bool) -> (patches: [Radiosity.Patch], F: [Float]) {
    let p = Radiosity.patches(room: r)
    return (p, Radiosity.formFactors(p, h: Radiosity.patchSize(room: r), closed: closed, blockers: r.wallBlockers))
}

@Suite struct WallsTests {
    /// The numbers are from the commit before drawn walls: the box has not moved by a bit.
    @Test func boxIsUntouched() throws {
        #expect(fingerprint(Room()) == 2427020816375261746 && fingerprint(painted()) == 14424660156680442255)
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.room = painted()
        let file = SceneFile.encode(s), back = try SceneFile.decode(file)
        #expect(back == s && SceneFile.encode(back) == file && !String(decoding: file, as: UTF8.self).contains("walls"))
        #expect(s.room.wallQuads(lights: [[0, 1, 0], [3.6, 2, 2]]).isEmpty && s.room.wallBlockers.isEmpty)
    }

    @Test func boxAsFourWalls() {
        let box = painted()
        var drawn = box
        drawn.walls = box.wallList
        let a = Radiosity.patches(room: box), b = Radiosity.patches(room: drawn)
        #expect(a.count == b.count && zip(a, b).allSatisfy {
            simd_distance($0.center, $1.center) < 1e-5 && $0.normal == $1.normal && simd_distance($0.du, $1.du) < 1e-5 && simd_distance($0.dv, $1.dv) < 1e-5 && $0.colour == $1.colour
        })
        let coves = [0, 2].map { (SceneMeshes.coveMesh(box, wall: $0), SceneMeshes.coveMesh(drawn, wall: $0)) }
        #expect(coves.allSatisfy { $0.positions.count > 0 && $0.positions == $1.positions })
        #expect(drawn.isSealed && drawn.wallQuads(lights: [[1, 1, 1]]).isEmpty && drawn.apertures.count == box.apertures.count)
        for lamp in [SIMD3(1, 2, 1), SIMD3(6, 1.5, 0.4)] {   // inside, and outside the window
            let s = scene(box, lamp: lamp, toward: [0, 0.5, 0.4]), t = scene(drawn, lamp: lamp, toward: [0, 0.5, 0.4])
            for p in [SIMD3(0.0, 0, 0), SIMD3(2, 0, 0.4), SIMD3(-2, 0, 1)] { #expect(abs(meter(s, p) - meter(t, p)) < 1e-3) }
        }
    }

    @Test func areas() {
        #expect(abs(room(L).floorAreaM2 - 30) < 1e-9 && room(L).floorAreas.count == 1)
        #expect(abs(room(Array(L.reversed()).map { Wall(a: $0.b, b: $0.a) }).floorAreaM2 - 30) < 1e-9)
        let two = twoRooms()
        #expect(two.floorAreas.count == 2 && abs(two.floorAreaM2 - (28 - 4 * 0.1)) < 1e-9)
        let open = room(Array(ring([[0, 0], [6, 0], [6, 3], [0, 3]]).prefix(3)))
        #expect(open.floorAreas.isEmpty && !open.isRoofed && open.floorAreaM2 == 18)
        #expect(!Radiosity.faces(open).contains { $0.normal.y < 0 })
        // slanted: a triangle's floor and ceiling are exact too, patch by patch
        let wedge = room(ring([[0, 0], [5, 1], [1, 4]]))
        let up = Radiosity.patches(room: wedge).filter { $0.normal.y > 0.5 }.reduce(0) { $0 + $1.area }
        #expect(abs(wedge.floorAreaM2 - 9.5) < 1e-9 && abs(up - 9.5) < 1e-3)
        // a closet standing free in a room: its floor and the floor round it, nothing twice; and one flat adds no area
        let island = room(ring([[0, 0], [8, 0], [8, 8], [0, 8]]) + ring([[3, 3], [5, 3], [5, 5], [3, 5]]))
        #expect(island.floorAreas.count == 2 && abs(island.floorAreaM2 - (64 - 2.1 * 2.1 + 1.9 * 1.9)) < 1e-9)
        #expect(room(L + [Wall(a: [1, 1], b: [2, 1])]).floorAreas.count == 1)
        // walls that cross make four rooms
        #expect(room(ring([[0, 0], [8, 0], [8, 8], [0, 8]]) + [Wall(a: [4, 0], b: [4, 8]), Wall(a: [0, 4], b: [8, 4])]).floorAreas.count == 4)
        #expect(!room(L).contains([5, 0, 5]) && room(L).contains([1, 0, 5]))
    }

    /// Every surface of a shell faces a room, and the shell is closed: as much area looks each way.
    @Test func facesCloseUp() {
        for r in [room(L), twoRooms(), twoRooms { $0.passage = true }] {
            let sum = Radiosity.patches(room: r).reduce(SIMD3<Float>.zero) { $0 + $1.normal * $1.area }
            #expect(simd_length(sum) < 1e-2, "\(sum)")
        }
        // the doorway: two jambs, a head and the floor between the rooms
        let cut = twoRooms { $0.passage = true }
        #expect(cut.isSealed && !Radiosity.patches(room: cut).contains { abs($0.center.x) < 0.06 && abs($0.normal.x) > 0.9 && abs($0.center.z - 2) < 0.4 && $0.center.y < 2 })
        // the same doorway in a plain box leads outside
        var box = Room(hasCeiling: true)
        box.windows = [Window(wall: 2, centerM: 0, sillM: 0, widthM: 1, heightM: 2)]
        box.windows![0].passage = true
        #expect(!box.isSealed && box.apertures.count == 1 && SceneMeshes.roomSurfaces(box).map(\.part) == [0, 1, 2, 3, 4, -1])
    }

    @Test func formFactorsOfAnL() {
        let r = room(L), (p, raw) = factors(r, closed: false), n = p.count, F = factors(r, closed: true).F
        let sums = (0..<n).map { raw[$0 * n..<($0 + 1) * n].reduce(0, +) }
        print("L: \(n) patches, raw row sums \(sums.min()!) ... \(sums.max()!), mean \(sums.reduce(0, +) / Float(n))")
        #expect(sums.min()! > 0.9 && sums.max()! < 1.1)
        #expect((0..<n).allSatisfy { abs(F[$0 * n..<($0 + 1) * n].reduce(0, +) - 1) < 1e-4 })
        // the far end walls of the two arms do not see each other round the corner
        let east = p.indices.filter { p[$0].center.x > 5.99 }, south = p.indices.filter { p[$0].center.z > 6.99 }
        #expect(!east.isEmpty && !south.isEmpty && east.allSatisfy { i in south.allSatisfy { F[i * n + $0] == 0 } })
    }

    @Test func lampBehindTheDoor() {
        let lamp = SIMD3(-2.0, 1.5, 2.0), at = SIMD3(1.5, 0.0, 2.0)
        #expect(meter(scene(twoRooms { $0.door = true }, lamp: lamp, toward: at), at) == 0)
        #expect(meter(scene(twoRooms(), lamp: lamp, toward: at), at) == 0)
        let free = meter(scene(Room(width: 8, depth: 8), lamp: lamp, toward: at), at)
        let open = scene(twoRooms { $0.passage = true }, lamp: lamp, toward: at)
        #expect(free > 100 && abs(meter(open, at) - free) < 1e-3 && meter(open, [1.5, 0, 3.6]) == 0)
        #expect(meter(scene(twoRooms { _ in }, lamp: lamp, toward: at), at) > 0)   // a window between rooms is glass
        var wild = twoRooms()
        wild.walls![4].wild = true
        #expect(meter(scene(wild, lamp: lamp, toward: at), at) == meter(open, at))
        // no light through the seams beside or over the doorway, and next to none through the corners of a closet
        var worst = 0.0
        for side in [0.0, 0.3, 0.6] {
            var s = scene(twoRooms { $0.door = true }, lamp: [-0.4, 1.9, 2 + side], toward: [1, 0.5, 2])
            for z in stride(from: 0.1, through: 3.9, by: 0.1) { #expect(meter(s, [0.5, 0, z]) == 0) }
            s.room = room(ring([[0, 0], [8, 0], [8, 8], [0, 8]]) + ring([[3, 3], [5, 3], [5, 5], [3, 5]]))
            s.lights[0].position = [3.3, 1, 3.3 + side]
            let bare = meter(scene(Room(width: 20, depth: 20), lamp: s.lights[0].position, toward: [1, 0.5, 2]), [2.5, 0.5, 3.3 + side], [1, 0, 0])
            for k in stride(from: 0.2, through: 7.8, by: 0.05) { let m = max(meter(s, [2.5, 0.5, k], [1, 0, 0]), meter(s, [k, 0.5, 2.5], [0, 0, 1])); worst = max(worst, m / bare) }
        }
        print("closet corners: \(worst) of the open light")
        #expect(worst < 2e-3)   // nine stops down: the footprint on each wall is a flat estimate
    }

    @Test func lampOutsideTheWindow() {
        var r = Room(hasCeiling: true)
        let lamp = SIMD3(5.0, 2.0, 0.0), at = SIMD3(1.5, 0.0, 0.0)
        #expect(meter(scene(r, lamp: lamp, toward: at), at) == 0)
        r.windows = [Window(wall: 1, centerM: 0, sillM: 0.8, widthM: 1.4, heightM: 1.2)]
        #expect(meter(scene(r, lamp: lamp, toward: at), at) > 100)
        r.windows![0].door = true
        #expect(meter(scene(r, lamp: lamp, toward: at), at) == 0)
    }

    @Test func removingAWall() {
        var r = painted()
        let keep = r.centre(of: r.windows![1])
        r.removeWall(1)
        #expect(r.wallList.count == 3 && r.windows?.count == 1 && r.windows?[0].wall == 2 && r.cyc == [1, 0])
        #expect(simd_distance(r.centre(of: r.windows![0]).position, keep.position) < 1e-9 && r.centre(of: r.windows![0]).inward == keep.inward)
        #expect(r.floorAreas.isEmpty && abs(r.width - 7.3) < 1e-9)
        r.removeWall(9)
        #expect(r.wallList.count == 3)
    }

    @Test func hostileFiles() throws {
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        let good = Wall(a: [0, 0], b: [4, 0], heightM: 99, thicknessM: 0)
        s.room.walls = [Wall(a: [0], b: [1, 1]), good, Wall(a: [1, 1], b: [1, 1]), good, Wall(a: [0, 0], b: [0, 900]), Wall(a: [4, 0], b: [4, 3])]
        s.room.windows = [Window(wall: 0, centerM: 0, sillM: 0, widthM: 1, heightM: 1), Window(wall: 5, centerM: 0, sillM: 0, widthM: 1, heightM: 1), Window(wall: -3, centerM: 0, sillM: 0, widthM: 1, heightM: 1)]
        s.room.cyc = [0, 1, 77]
        let r = try SceneFile.decode(SceneFile.encode(s)).room
        #expect(r.walls?.count == 3 && Set(r.walls!.map(\.id)).count == 3 && r.walls![0].heightM == 20 && r.walls![0].thicknessM == 0.02)
        #expect(r.windows?.map(\.wall) == [2] && r.cyc == [0] && r.width == 4 && r.depth == 3)
        _ = SceneMeshes.roomParts(r)
        // no wall left, and 500 that all cross
        s.room.walls = [Wall(a: [], b: [])]
        #expect(try SceneFile.decode(SceneFile.encode(s)).room.walls == [])
        s.room.walls = (0..<500).map { let a = Double($0) * 0.05; return Wall(a: [40 * cos(a), 40 * sin(a)], b: [-40 * cos(a + 0.3), -40 * sin(a + 0.3)]) }
        let start = Date(), wild = try SceneFile.decode(SceneFile.encode(s)).room
        #expect(wild.walls?.count == 64 && Radiosity.patches(room: wild).count < 4000)
        print("64 crossing walls: \(Date().timeIntervalSince(start) * 1000) ms")
        // saved, the walls survive a round trip
        s.room = twoRooms { $0.passage = true }
        let once = try SceneFile.decode(SceneFile.encode(s))
        #expect(once.room.walls == s.room.walls && once.room.windows == s.room.windows && once.room.width == 7 && SceneFile.encode(once) == SceneFile.encode(s))
    }

    /// On the plan a doorway in a partition is a gap on the wall's own line, and x, z are read from the cross.
    @Test func planOfTwoRooms() {
        let plan = FloorPlan(scene(twoRooms { $0.passage = true }, lamp: [2, 2, 1], toward: [1, 1, 2]), Catalog())
        let white = plan.pages[0].contains {
            guard case let .path(p, _, stroke, _, width, _) = $0, stroke == 1, width == 4, p.count == 2 else { return false }
            return abs(p[0].x - plan.roomCentre.x) < 0.01 && abs(p[1].x - plan.roomCentre.x) < 0.01 && abs(abs(p[0].y - p[1].y) - plan.pointsPerMetre) < 0.01
        }
        #expect(white)
    }

    @Test func bounceTime() {
        for (name, r) in [("L", room(L)), ("two rooms, doorway", twoRooms { $0.passage = true })] {
            let p = Radiosity.patches(room: r), start = Date()
            _ = factors(r, closed: true)
            print("\(name): \(p.count) patches, \(r.wallBlockers.count) blockers, form factors \(Date().timeIntervalSince(start) * 1000) ms")
        }
    }
}
