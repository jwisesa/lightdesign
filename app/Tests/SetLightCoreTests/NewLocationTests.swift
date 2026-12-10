import CoreGraphics
import Foundation
import Testing
@testable import SetLightCore

@Test func newLocationSavesAppliesAndRoundTrips() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "setlight-\(UUID().uuidString)/locations.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var room = Room(width: 3, depth: 4, height: 2.5)
    var door = Window(wall: 1, centerM: 9, sillM: 0, widthM: 0.9, heightM: 5)
    door.door = true
    room.windows = [door]
    room.wallColor = [0.4, 0.2, 0.1]
    try UserLocations.save(.custom(name: "Flat", room: room), to: url)
    let saved = try UserLocations.save(.custom(name: "Flat", room: room), to: url)
    #expect(saved.count == 1)
    let preset = try #require(try UserLocations.load(url).first)
    #expect(preset.windows[0].heightM == 2.5 && abs(preset.windows[0].centerM - 1.55) < 1e-9)

    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.apply(preset)
    #expect(s.room.doors.count == 1 && s.room.panes.isEmpty && s.room.skyLuminance == nil)
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)

    // a damaged file is reported and never overwritten
    try Data("nope".utf8).write(to: url)
    #expect(throws: (any Error).self) { try UserLocations.save(preset, to: url) }
    #expect(try Data(contentsOf: url) == Data("nope".utf8))
}

@Test func photoSamplePointSkipsTheBars() {
    let view = CGSize(width: 200, height: 100), image = CGSize(width: 100, height: 100)
    #expect(PhotoSample.unit(CGPoint(x: 100, y: 25), view: view, image: image) == CGPoint(x: 0.5, y: 0.25))
    #expect(PhotoSample.unit(CGPoint(x: 10, y: 50), view: view, image: image) == nil)
}

@Test func savedLocationCanBeDeleted() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/locations.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let a = LocationPreset.custom(name: "A", room: Room(width: 4, depth: 5, height: 3))
    try UserLocations.save(a, to: url)
    try UserLocations.delete(a.id, from: url)
    #expect(try UserLocations.load(url).isEmpty)
}
