import Foundation
import Testing
import simd
@testable import SetLightCore

@Test func locksSurviveTheFileShotsAndUnlockClearsTheOldFlag() throws {
    var s = SceneFile.defaultScene(Catalog())
    s.lights = [LightInstance(fixtureId: "x", name: "Key", position: SIMD3(0, 2, 0))]
    let light = Selection.light(s.lights[0].id), prop = Selection.prop(s.addProp("table"))
    if case .prop(let id) = prop { s.updateProp(id) { $0.locked = true } }   // how older files say it
    #expect(s.isLocked(prop) && !s.isLocked(light))
    s.setLocked(light, true)
    s.setLocked(.camera, true)
    s.duplicateShot()
    #expect(s.isLocked(light) && s.isLocked(.camera))
    s = try SceneFile.decode(SceneFile.encode(s))
    #expect(s.isLocked(light) && s.isLocked(.camera) && s.isLocked(prop))
    s.setLocked(prop, true)
    s.setLocked(prop, false)
    #expect(!s.isLocked(prop) && s.props?[0].locked == nil)
    if case .light(let id) = light { s.deleteLight(id) }
    s.setLocked(.camera, false)
    #expect(s.locked == nil)
}

@Test func dockHeightsFollowTheirArguments() {
    let l = DockLayout(CGSize(width: 960, height: 748), slotShown: true, dock: 300, timeline: 0)
    #expect(l.main.height == 448 && l.slot.maxY == 748 && l.sheet.height == 300 && l.scope.height == 300)
}
