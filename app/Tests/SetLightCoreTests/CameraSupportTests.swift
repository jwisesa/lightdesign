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

@Test func liftAndMotorLimits() {
    var s = SceneFile.defaultScene(Catalog())
    s.camera.position = [0, 1.0, 2]
    var a = Animation()
    a.camera = [CamKey(t: 0, s.camera, ease: .linear)]
    s.camera.position.y = 1.6
    a.camera.append(CamKey(t: 4, s.camera, ease: .linear))
    s.animation = a
    #expect(CameraSupport.fisher10.warning(s) == nil)
    #expect(CameraSupport.dolly.warning(s)?.contains("cannot go up or down") == true)
    s.camera.position = [0, 1.0, 2]
    s.animation?.camera[1].position = [4, 1.0, 2]
    #expect(CameraSupport.motorDolly.warning(s) == nil)
    s.animation?.camera[1].t = 1
    #expect(CameraSupport.motorDolly.warning(s)?.contains("4.0 m/s") == true)
}
