import Testing
@testable import SetLightCore

@Test func rigWarnsOutsideItsHeightAndTravel() {
    var s = SceneFile.defaultScene(Catalog())
    s.camera.position = [0, 1.5, 2]
    #expect(CameraSupport.tripod.warning(s) == nil)
    #expect(CameraSupport.hiHat.warning(s)?.contains("works at about 0.15 to 0.60") == true)
    s.camera.position.y = 0.3
    #expect(CameraSupport.hiHat.warning(s) == nil)
    #expect(CameraSupport.steadicam.warning(s) != nil)
}
