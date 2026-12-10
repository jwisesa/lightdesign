import Foundation
import Testing
@testable import SetLightCore

private func scene() -> SceneDocument {
    var s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l"))
    s.lights = [LightInstance(fixtureId: "f", name: "Key", position: [1, 2, 3])]
    s.slate = Slate(production: "P")
    return s
}

@Test func shotsKeepTheirOwnLightsAndOrder() {
    var s = scene()
    s.duplicateShot()
    #expect(s.shotCount == 2 && s.activeShot == 1)
    #expect((0..<2).map { s.shotName($0) } == ["Shot 1", "Shot 2"])
    s.lights = []
    s.slate?.production = "Q"
    s.selectShot(0)
    #expect(s.lights.count == 1 && s.slate?.production == "Q")
    s.moveShot(from: 0, to: 1)
    #expect(s.activeShot == 1 && s.shotName(0) == "Shot 2" && s.lights.count == 1)
    s.renameShot(0, to: "Wide")
    #expect(s.shotName(0) == "Wide" && s.showingShot(0).lights.isEmpty)
    s.removeShot(1)   // the one on screen
    #expect(s.shotCount == 1 && s.shotName(0) == "Wide" && s.lights.isEmpty && s.otherShots == nil)
    s.removeShot(0)   // the last one stays
    #expect(s.shotCount == 1)
}

@Test func shotsRoundTripAndAreClamped() throws {
    var s = scene()
    s.duplicateShot()
    s.otherShots?[0].lights[0].dimmer = 9
    s.otherShots?[0].camera.focalMm = 1e9
    let back = try SceneFile.decode(SceneFile.encode(s))
    #expect(back.shotCount == 2 && back.activeShot == 1)
    #expect(back.otherShots?[0].lights[0].dimmer == 1)
    #expect(back.otherShots?[0].camera.focalMm == 2000)
    // a file from before shots has one
    let one = scene()
    let old = try SceneFile.decode(SceneFile.encode(one))
    #expect(old.shotCount == 1 && old == one)
}
