import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct HazeTests {
    private func scene() -> SceneDocument {
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.lights = [LightInstance(fixtureId: "none", name: "L", position: [0, 4, 0], tiltDeg: -90, candelaOverride: 10_000)]
        return s
    }

    @Test func densityAndAttenuatedIlluminance() throws {
        #expect(abs(Haze(visibilityM: 25).sigma - 0.15648) <= 1e-5)
        var s = scene()
        s.haze = Haze(visibilityM: 25)
        let e = try #require(Photometry.illuminance(at: .zero, normal: [0, 1, 0], s, Catalog()).first).1
        let expected = 625 * exp(-0.6259)
        #expect(abs(e - expected) <= 0.001 * expected, "\(e) \(expected)")
        #expect(abs(Haze(visibilityM: 25).stops(3) + 0.677) < 0.001)
    }

    @Test func optionalKeyClampPlanAndEquipment() throws {
        var s = scene()
        #expect(!String(decoding: SceneFile.encode(s), as: UTF8.self).contains("haze"))
        #expect(!Equipment.list(s, Catalog()).contains { $0.item == "Hazer" })
        s.haze = Haze(visibilityM: 25)
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
        let hazer = try #require(Equipment.list(s, Catalog()).first { $0.item == "Hazer" })
        #expect(hazer.qty == 1 && hazer.note.contains("model not specified"))
        let page = try #require(FloorPlan(s, Catalog()).pages.first)
        #expect(page.contains { if case let .text(t, _, _, _, _) = $0 { t == "Haze: visibility 25 m (ASSUMED density), light attenuation included" } else { false } })
        s.haze = Haze(visibilityM: 0)
        #expect(try SceneFile.decode(SceneFile.encode(s)).haze?.visibilityM == 1)
    }
}
