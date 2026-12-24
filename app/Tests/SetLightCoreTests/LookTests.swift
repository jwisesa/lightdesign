import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct LookTests {
    /// The light the camera is balanced for reads neutral at the same luminance; no setting leaves the picture alone; old files load.
    @Test func balanceIsNeutralAndKeepsExposure() throws {
        #expect(ColourSetup().look == SIMD4<Float>(1, 1, 1, 0))
        for k in [2700.0, 3200, 5600, 7500] {
            var c = ColourSetup(); c.whiteBalanceK = k
            let g = c.look, l = Colorimetry.rgb(cctK: k)
            #expect(simd_length(SIMD3(Double(g.x) * l.x, Double(g.y) * l.y, Double(g.z) * l.z) - 1) < 1e-5, "\(k)")
        }
        let old = try JSONDecoder().decode(ColourSetup.self, from: Data(#"{"noise":true}"#.utf8))
        #expect(old.whiteBalanceK == nil && old.curve == nil)
    }

    /// New scenes are balanced with the soft curve; a file without the fields keeps its look; damaged values are pulled in.
    @Test func newScenesOnly() throws {
        var s = SceneFile.newScene(Catalog.load(dataDir: FinishTests.data))
        #expect(s.colour?.whiteBalanceK == 5600 && s.colour?.curve == "soft")
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
        s.colour?.whiteBalanceK = 90000
        s.colour?.curve = "nonsense"
        let back = try SceneFile.decode(SceneFile.encode(s)).colour
        #expect(back?.whiteBalanceK == 15000 && back?.curve == nil)
        s.colour = nil
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour == nil)
    }
}
