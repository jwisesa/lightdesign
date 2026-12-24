import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct SavedSetTests {
    let c = Catalog.load(dataDir: FinishTests.data)

    @Test func templates() throws {
        #expect(RoomTemplate.all.map(\.id) == ["rectangle", "l", "corridor", "two", "flat2", "flat3"])
        for t in RoomTemplate.all {
            var s = SceneFile.defaultScene(c)
            _ = s.room.setFinish(Finish("stucco"), at: .allWalls)
            let camera = s.camera
            let done = s.apply(t)
            #expect(done)
            let r = s.room
            #expect(r.floorAreas.count == (t.id == "two" ? 2 : t.id.hasPrefix("flat") ? 0 : 1), "\(t.id)")
            #expect(r.wallFinish == Finish("stucco") && r.contains(.zero))
            // the subject has room to stand, and nothing changes on the way through a file
            #expect(r.wallList.allSatisfy { simd_distance(SetBuild.nearest(.zero, on: $0), .zero) > 0.8 }, "\(t.id)")
            #expect((r.windows ?? []).map(r.fitted) == r.windows ?? [])
            #expect(try SceneFile.decode(SceneFile.encode(s)).room == r)
            #expect(t.id.hasPrefix("flat") ? s.camera == camera : r.contains(s.camera.position), "\(t.id)")
        }
        var s = SceneFile.defaultScene(c)
        s.setLocked(.wall(s.room.wallList[0].id), true)
        let before = s
        let done = s.apply(RoomTemplate.all[0])
        #expect(!done && s == before)
    }

    @Test func aSetComesBackWhole() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "set-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var s = SceneFile.defaultScene(c)
        let done = s.apply(RoomTemplate.all[3])
        #expect(done)
        _ = s.room.setFinish(Finish("brick-red"), at: .wall(6, left: true))
        _ = s.room.setFinish(Finish("marble"), at: .floor([3, 0]))
        #expect(s.room.walls?[6].leftFinish != nil && s.room.floorFinishes != nil)
        (s.room.cyc, s.room.cycColor, s.room.skyLuminance) = ([0], [0.1, 0.45, 0.12], 1234)
        var chair = PropInstance(asset: c.propIds[0], position: [1.5, 0, 0.5], yawDeg: 33, scale: 1.4)
        (chair.lift, chair.align) = (0.3, [0, 0.6, 0, 0.8])
        s.props = [chair]
        s.names = [Selection.prop(chair.id).key: "Her chair", Selection.camera.key: "A cam"]
        s.sun = SunSetting()
        let saved = s.savedSet(name: "Flat 12")
        try UserLocations.save(saved, to: url)
        let back = try #require(UserLocations.load(url).first)
        #expect(back == saved && back.names?.count == 1)

        var other = SceneFile.defaultScene(c)
        let lights = other.lights
        other.apply(back)
        #expect(other.room == s.room && other.props == s.props && other.sun == s.sun && other.names?[Selection.prop(chair.id).key] == "Her chair")
        #expect(other.lights.map(\.id) == lights.map(\.id) && other.name(of: .camera) == "Camera")
        // over itself: nothing doubles, nothing is lost
        other.apply(back)
        #expect(other.room == s.room && other.props == s.props)
        // the same name replaces
        #expect(try UserLocations.save(s.savedSet(name: "Flat 12"), to: url).count == 1)
    }
}
