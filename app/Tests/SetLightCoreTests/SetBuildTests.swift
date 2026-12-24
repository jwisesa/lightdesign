import Foundation
import Testing
import simd
@testable import SetLightCore

private func scene(_ walls: [Wall]? = nil) -> SceneDocument {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.room.walls = walls
    return s
}
private func window(_ wall: Int, _ s: Double) -> Window { Window(wall: wall, centerM: s, sillM: 0.9, widthM: 1.2, heightM: 1.2) }
/// Each wall meets the next at a right angle, and opposite walls are equal.
private func isRectangle(_ r: Room) -> Bool {
    let w = r.wallList
    return w.count == 4 && r.corners.count == 4 && r.floorAreas.count == 1
        && w.allSatisfy { a in w.filter { SetBuild.parallel(a, $0) }.count == 2 && w.filter { SetBuild.parallel(a, $0) }.allSatisfy { abs($0.length - a.length) < 1e-9 } }
        && w.contains { abs(simd_dot($0.direction, w[0].direction)) < 1e-9 }
}

@Suite struct SetBuildTests {
    @Test func lengthsTakeBothDecimalMarks() {
        #expect(SetBuild.length("3.5") == 3.5 && SetBuild.length("3,5") == 3.5 && SetBuild.length("4") == 4)
        for bad in ["", ".", "0", "3,5,1", "-2", "1e9", "nan", "inf"] { #expect(SetBuild.length(bad) == nil, "\(bad)") }
        #expect(SetBuild.point(from: [1, 2], toward: [5, 2], length: 3.55) == [4.55, 2])
        #expect(abs(simd_distance(SetBuild.point(from: [1, 2], toward: [5, 6], length: 3.5), [1, 2]) - 3.5) < 1e-5)
    }

    @Test func snapping() {
        let walls = SetBuild.rectangle([0.123456789, 0], [6, 4])
        func snap(_ p: SIMD2<Double>, _ from: SIMD2<Double>? = nil, on: Bool = true, corners: [SIMD2<Double>] = []) -> SIMD2<Double> {
            SetBuild.snap(p, from: from, walls, corners: corners, reach: 0.2, on: on).point
        }
        #expect(snap([0.2, 0.1]) == [0.123456789, 0])                       // a corner, to the bit
        #expect(snap([2.03, 0.12]) == [2.023457, 0])                        // on the wall, whole steps from its end
        #expect(snap([9.04, 9.06]) == [9, 9.1])                             // the grid
        #expect(snap([9.04, 3.9]) == [9, 4])                                // in line with a corner
        #expect(!SetBuild.snap([9.04, 3.9], walls, reach: 0.2, on: true).guides.isEmpty)
        #expect(snap([12.31, 9.2], [9, 9]) == [12.3, 9])                    // 15° steps, 0.10 m long
        let slant = snap([10.4, 10.2], [9, 9]) - [9, 9]
        #expect(abs(atan2(slant.y, slant.x) * 180 / .pi - 45) < 1e-3 && abs(simd_length(slant) * 10 - (simd_length(slant) * 10).rounded()) < 1e-4)
        #expect(snap([3.02, 0.13], [3, 2]) == [3, 0])                       // out to the wall
        #expect(snap([9.0431, 9.0662], on: false) == [9.043, 9.066])        // off: as it is, to a millimetre
        #expect(snap([9.1, 9.1], [12, 9], on: false, corners: [[9, 9]]) == [9, 9])   // but a chain still closes
    }

    /// Corner by corner, the pointer never quite on the first corner.
    @Test func aChainCloses() {
        var s = scene([])
        var chain = [SetBuild.snap([0.03, -0.02], [], reach: 0.2, on: true).point]
        for p: SIMD2<Double> in [[4.02, 0.1], [4.1, 3.04], [0.05, 3.1], [0.08, 0.07]] {
            let q = SetBuild.snap(p, from: chain.last, s.room.wallList, corners: [chain[0]], reach: 0.2, on: true).point
            let last = chain.last!
            #expect(s.editRoom { $0.addWalls([Wall(a: [last.x, last.y], b: [q.x, q.y])]) })
            chain.append(q)
        }
        #expect(chain.last == chain.first && isRectangle(s.room) && abs(s.room.floorAreaM2 - 12) < 1e-9)
        // tracing a wall that is there adds none
        #expect(!s.editRoom { $0.addWalls([Wall(a: [1, 0], b: [3, 0])]) } && s.room.walls?.count == 4)
    }

    @Test func aRectangleStaysOne() {
        var s = scene()   // the plain box, 6 x 5
        s.room.windows = [window(2, 1)]
        let far = s.room.distances(of: s.room.windows![0])
        for (i, length) in [(2, 7.35), (0, 3.2), (1, 4.4), (3, 5)] {
            #expect(s.editRoom { $0.setLength(ofWall: i, length) })
            #expect(isRectangle(s.room) && abs(s.room.wallList[i].length - length) < 1e-6, "wall \(i)")
        }
        #expect(abs(s.room.width - 5) < 1e-6 && abs(s.room.depth - 4.4) < 1e-6)
        #expect(abs(s.room.distances(of: s.room.windows![0]).a - far.a) < 1e-6)   // measured from the corner that stayed
        let by = s.room.pull(ofWall: 1, by: [0.52, 0.9], reach: 0.05, on: true)
        #expect(by.y == 0 && s.editRoom { $0.moveWall(1, by: by) } && isRectangle(s.room))
        let before = s.room
        #expect(!s.editRoom { $0.moveWall(1, by: [-(before.width), 0]) } && s.room == before)   // onto the opposite wall: nothing happens
        // a corner takes both its walls along
        let c = s.room.corners[0]
        #expect(s.editRoom { $0.moveCorner(c, to: c - [1, 1]) } && s.room.corners.count == 4 && s.room.floorAreas.count == 1)
    }

    /// Two rooms: the partition stands on the outer walls, and follows them and its own pull.
    @Test func whatStandsOnAWallFollowsIt() {
        var s = scene(SetBuild.rectangle([0, 0], [6, 4]) + [Wall(a: [3, 0], b: [3, 4])])
        #expect(s.room.floorAreas.count == 2)
        #expect(s.editRoom { $0.moveWall(2, by: [0, 1.5]) } && s.room.floorAreas.count == 2 && s.room.wallList[4].length == 5.5)
        #expect(s.editRoom { $0.moveWall(4, by: [1, 0]) } && s.room.floorAreas.count == 2 && s.room.wallList[4].a == [4, 0])
        // its own length takes the outer wall along
        #expect(s.editRoom { $0.setLength(ofWall: 4, 5) } && s.room.floorAreas.count == 2 && s.room.boundsSize == [6, 5])
        // two walls in one line move as one
        var t = scene([Wall(a: [0, 0], b: [2, 0]), Wall(a: [2, 0], b: [5, 0]), Wall(a: [5, 0], b: [5, 3]), Wall(a: [5, 3], b: [0, 3]), Wall(a: [0, 3], b: [0, 0])])
        #expect(t.editRoom { $0.moveWall(0, by: [0, -1]) } && t.room.wallList[1].a == [2, -1] && t.room.wallList[1].b == [5, -1])
    }

    @Test func anOpeningStaysOnItsWall() {
        var s = scene()
        let door = OpeningKind.all[0]
        #expect(s.editRoom { $0.addOpening(door, onWall: 2, at: 99, reach: 0.1, on: true) })
        #expect(s.room.distances(of: s.room.windows![0]).b == 0 && s.room.doors.count == 1)
        for x in stride(from: -9.0, through: 9, by: 0.37) {
            let w = s.room.slid(s.room.windows![0], to: x, reach: 0.1, on: true), d = s.room.distances(of: w)
            #expect(d.a >= -1e-9 && d.b >= -1e-9 && w.widthM == door.widthM)
            let near = min(d.a, d.b)
            #expect(w.centerM == 0 || abs(near * 10 - (near * 10).rounded()) < 1e-6)
        }
        // the wall gets shorter than where it was, then than the door itself
        #expect(s.editRoom { $0.setLength(ofWall: 2, 2) } && s.room.distances(of: s.room.windows![0]).b >= 0)
        #expect(s.editRoom { $0.setLength(ofWall: 2, 0.5) } && s.room.windows![0].widthM == 0.5)
        // free places, until the wall is full
        var t = scene([Wall(a: [0, 0], b: [3, 0])])
        while let at = t.room.freeSpot(door, onWall: 0) { #expect(t.editRoom { $0.addOpening(door, onWall: 0, at: at) }) }
        let spans = t.room.windows!.map { ($0.centerM - 0.4, $0.centerM + 0.4) }.sorted { $0.0 < $1.0 }
        #expect(spans.count >= 2 && zip(spans, spans.dropFirst()).allSatisfy { $0.1 <= $1.0 + 1e-9 })
        while (s.room.windows ?? []).count < SetBuild.maxOpenings { #expect(s.editRoom { $0.addOpening(door, onWall: 1, at: 0) }) }
        #expect(!s.editRoom { $0.addOpening(door, onWall: 1, at: 0) })
    }

    @Test func locksRefuse() throws {
        var s = scene()
        s.room.windows = [window(0, 0)]
        let left = Selection.wall(s.room.wallList[0].id)
        s.setLocked(.room, true)
        let locked = s
        #expect(s.isLocked(left) && !s.editRoom { $0.moveWall(1, by: [1, 0]) } && !s.editRoom { $0.addWalls(SetBuild.rectangle([9, 9], [12, 12])) } && s == locked)
        s.setLocked(.room, false)
        s.setLocked(left, true)
        #expect(s.editRoom { $0.moveWall(1, by: [1, 0]) })   // the wall across from it
        let room = s.room
        #expect(!s.editRoom { $0.moveWall(2, by: [0, -1]) } && !s.editRoom { $0.removeWall(0); return true } && !s.editRoom { $0.removeOpening(0); return true } && s.room == room)
        #expect(s.editRoom { $0.removeWall(3); return true } && s.isLocked(left))
        let back = try SceneFile.decode(SceneFile.encode(s))
        #expect(back.isLocked(left) && back.room == s.room)
        // a wall gone takes its name and lock with it; hiding one takes it out for the shot
        s.setLocked(left, false)
        s.rename(left, to: "Fourth wall")
        s.toggleHidden(left)
        #expect(s.name(of: left) == "Fourth wall" && s.isHidden(left) && s.room.wallList[0].wild == true)
        #expect(s.editRoom { $0.removeWall(0); return true } && s.names == nil && s.room.windows?.isEmpty != false)
    }

    @Test func wallsUnderThePointer() {
        let s = scene(), r = s.room
        // from above, at the line only
        #expect(SetBuild.wall(under: Ray(origin: [-2.95, 10, 1], direction: [0, -1, 0]), r, reach: 0.1)?.wall == 0)
        #expect(SetBuild.wall(under: Ray(origin: [-2, 10, 1], direction: [0, -1, 0]), r, reach: 0.1) == nil)
        // from the front at an angle: through the near wall, which is not drawn, onto the face of the far one
        let hit = SetBuild.wall(under: Ray(origin: [1, 3, 9], direction: [0, -0.15, -1]), r, reach: 0.1)
        #expect(hit?.wall == 2 && abs((hit?.s ?? 9) - 1) < 1e-9 && (hit?.y ?? 0) > 1)
    }

    /// Every wall is on the plan, with its length where there is room for it, and no two texts of the walls overlap.
    @Test func planHasEveryWall() {
        var s = scene(SetBuild.rectangle([0, 0], [6.2, 4.1]) + SetBuild.rectangle([6.2, 0], [9, 4.1]) + [Wall(a: [3, 0], b: [3, 1.55]), Wall(a: [3, 2.5], b: [3, 4.1], wild: true)])
        s.character.position = [1, 0, 1]
        let plan = FloorPlan(s, Catalog()), k = plan.pointsPerMetre, o = plan.roomCentre
        var lines: [[CGPoint]] = [], texts: [String] = []
        for p in plan.pages[0] {
            if case .path(let q, false, _, _, _, _) = p, q.count == 2 { lines.append(q) }
            if case .text(let t, _, _, _, _) = p { texts.append(t) }
        }
        for w in s.room.wallList {
            #expect(lines.contains { abs($0[0].x - o.x - w.a[0] * k) < 0.01 && abs($0[0].y - o.y - w.a[1] * k) < 0.01 && abs($0[1].x - o.x - w.b[0] * k) < 0.01 && abs($0[1].y - o.y - w.b[1] * k) < 0.01 })
            #expect(texts.contains(String(format: "%.2f m", w.length)), "\(w.length)")
        }
        #expect(texts.contains("9.00 m"))   // no single wall is that long
    }
}
