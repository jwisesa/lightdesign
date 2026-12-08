import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct AnimationTests {
    private func rig(_ x: Double, yaw: Double = 0, focal: Double = 35) -> CameraRig {
        CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: focal, position: [x, 1.6, 3], yawDeg: yaw)
    }
    private func scene(_ keys: [CamKey]) -> SceneDocument {
        var s = SceneDocument(camera: rig(9))
        var a = Animation()
        a.camera = keys
        s.animation = a
        return s
    }

    @Test func keysAreExactAndLinearIsLinear() {
        let s = scene([CamKey(t: 0, rig(0), ease: .linear), CamKey(t: 2, rig(2), ease: .linear)])
        #expect(abs(s.sample(at: 1).camera.position.x - 1) <= 1e-9)
        #expect(s.sample(at: -1).camera.position.x == 0 && s.sample(at: 9).camera.position.x == 2)
        // three keys on a bent path: every key time gives the key back exactly
        var bent = rig(1, yaw: 350, focal: 47)
        bent.position.z = 0
        let keys = [CamKey(t: 0, rig(0)), CamKey(t: 1.5, bent), CamKey(t: 4, rig(3, yaw: 12.5, focal: 85))]
        for k in keys { #expect(CamKey(t: k.t, scene(keys).sample(at: k.t).camera, ease: k.ease) == k) }
        #expect(scene(keys).sample(at: 2).camera.position.x.isFinite)
    }

    @Test func shortestArcAndLogFocal() {
        let s = scene([CamKey(t: 0, rig(0, yaw: 350, focal: 25), ease: .linear), CamKey(t: 2, rig(0, yaw: 10, focal: 100))])
        let mid = s.sample(at: 1).camera
        #expect(abs(mid.yawDeg) <= 1e-9)
        #expect(abs(mid.focalMm - 50) <= 1e-9)
    }

    @Test func recordDeleteAndRoundTrip() throws {
        var s = SceneDocument(camera: rig(0))
        #expect(s.sample(at: 3) == s)
        s.recordKey(.camera, at: 1.01)
        s.character.position.x = 1
        s.recordKey(.character, at: 0)
        s.recordKey(.room, at: 0)
        #expect(s.animation?.camera.map(\.t) == [1] && s.animation?.character.count == 1 && s.animation?.frameCount == 120)
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
        #expect(s.hasKey(.camera, at: 1) && !s.hasKey(.camera, at: 2))
        s.deleteKey(.camera, at: 1)
        s.deleteKey(.character, at: 0)
        #expect(s.animation == nil)
    }
}
