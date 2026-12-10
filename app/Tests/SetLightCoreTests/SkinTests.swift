import Foundation
import Testing
import simd
@testable import SetLightCore

private let dataDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "data", directoryHint: .isDirectory)
private let haveSkins = FileManager.default.fileExists(atPath: dataDir.appending(path: "characters/Male_Adult_01/skin.bin").path)

@Suite struct SkinTests {
    @Test func plantedFootStaysPut() {
        let leg: Float = 0.85
        // body forward by one cycle length per unit phase, so stance foot + body must not move
        let world = stride(from: Float(0), to: Skin.stance, by: 0.02).map { Skin.gait($0, leg: leg).z + $0 * Skin.cycleLegs * leg }
        #expect(world.max()! - world.min()! < 1e-5)
        #expect(abs(Skin.gait(0.999, leg: leg).z - Skin.gait(0, leg: leg).z) < 0.01 && Skin.parse(Data("SKIN".utf8)) == nil)
    }

    @Test func keyedMovesCarryDistanceAndPoseBlend() {
        var s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l"))
        s.recordKey(.character, at: 0)
        s.character.position.z = 2
        s.recordKey(.character, at: 2)
        s.character.pose = "seated"
        s.recordKey(.character, at: 4)
        let a = s.sample(at: 1).character.motion, b = s.sample(at: 1.5).character.motion
        #expect(abs((a?.walkM ?? 0) - 1) < 0.01 && abs((b?.walkM ?? 0) - 1.5) < 0.01 && a?.walk == 1)
        #expect(s.sample(at: 3).character.motion == nil)   // standing still, before the 0.6 s blend
        let m = s.sample(at: 3.7).character.motion
        #expect(m?.next == "seated" && abs((m?.blend ?? 0) - 0.5) < 0.01)
        #expect(s.sample(at: 4).character.motion == nil && s.sample(at: 4).character.pose == "seated")
    }

    /// The skeleton reproduces Blender's own posed meshes, and a walking ankle stays on its spot.
    @Test(.enabled(if: haveSkins)) func skinMatchesBakedPoses() throws {
        let c = Catalog.load(dataDir: dataDir)
        for id in ["Male_Adult_01", "MH_Adult_Female_casual"] {
            let a = try #require(c.characters.first { $0.id == id }), skin = try #require(Skin.load(a))
            func bounds(_ g: [CharacterAsset.Group]) -> (SIMD3<Float>, SIMD3<Float>) {
                let p = g.flatMap(\.mesh.positions)
                return (p.reduce(p[0], simd_min), p.reduce(p[0], simd_max))
            }
            for pose in a.poses.keys {
                let baked = try #require(a.groups(pose: pose))
                // groups() are the authored size, as the skeleton is
                let bent = try #require(skin.groups(a, Skin.Request(from: pose, to: pose)))
                let (lo, hi) = bounds(baked), (l, h) = bounds(bent)
                #expect(simd_distance(lo, l) < 0.01 && simd_distance(hi, h) < 0.01, "\(id) \(pose): \(l) \(h) against \(lo) \(hi)")
                if pose == "standing" {
                    let worst = zip(baked, bent).flatMap { zip($0.mesh.positions, $1.mesh.positions).map { simd_distance($0, $1) } }.max()!
                    #expect(worst < 0.005, "\(id): \(worst)")
                }
            }
            let foot = try #require(skin.roles["footL"]), cycle = Skin.cycleLegs * skin.legLength
            let planted = try stride(from: Float(2), to: 2.4, by: 0.05).map { phase in
                let j = try #require(skin.joints(Skin.Request(from: "standing", to: "standing", walk: 1, walkCycles: phase)))
                return j.head[foot].z + phase * cycle
            }
            #expect(planted.max()! - planted.min()! < 0.01, "\(id): \(planted)")
        }
    }
}
