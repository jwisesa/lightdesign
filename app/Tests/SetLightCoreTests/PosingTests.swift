import Foundation
import Testing
import simd
@testable import SetLightCore

private let dataDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "data", directoryHint: .isDirectory)
private let haveSkins = FileManager.default.fileExists(atPath: dataDir.appending(path: "characters/Male_Adult_01/skin.bin").path)
private let catalog = Catalog.load(dataDir: dataDir)

@Suite struct PosingTests {
    private func scene(_ id: String = "Male_Adult_01") -> SceneDocument {
        var s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l", position: [0, 1.6, 3]))
        s.character.characterId = id
        return s
    }

    @Test func filesStayCompatibleAndClamped() throws {
        var s = scene()
        let plain = String(decoding: SceneFile.encode(s), as: UTF8.self)
        #expect(!plain.contains("bend") && !plain.contains("\"face\"") && !plain.contains("gaze"))   // nothing new in a scene that uses nothing new
        (s.character.bend, s.character.face, s.character.gaze) = (["headNod": 900, "nonsense": 1, "crouch": 20, "handLX": 0], ["smile": -50], "camera")
        s.recordKey(.character, at: 1)
        let back = try SceneFile.decode(SceneFile.encode(s))
        #expect(back.character.bend == ["headNod": 40, "crouch": 20] && back.character.face == ["smile": -50] && back.character.gaze == "camera")
        #expect(back.animation?.character[0].bend == ["headNod": 40, "crouch": 20])
        // a key from before poses were adjustable leaves the pose alone
        s.animation!.character[0].bend = nil
        s.animation!.character[0].face = nil
        #expect(s.sample(at: 1).character.bend == s.character.bend && s.sample(at: 1).character.face == ["smile": -50])
    }

    @Test func keysEasePoseExpressionAndGlance() {
        var s = scene()
        s.recordKey(.character, at: 0)
        s.character.bend = ["handLY": 80]
        s.character.setExpression(["smile": 80])
        s.character.gaze = "camera"
        s.recordKey(.character, at: 2)
        let mid = s.sample(at: 1).character, early = s.sample(at: 0.2).character, end = s.sample(at: 2).character
        #expect(abs(mid[control: "handLY"] - 40) < 1e-9 && abs(mid[control: "smile"] - 40) < 1e-9 && mid.motion?.easing == true)
        #expect(early[control: "handLY"] < 8 && early[control: "handLY"] > 0)   // eased, not linear
        #expect(end.bend == ["handLY": 80] && end.gaze == "camera" && end.motion == nil && s.sample(at: 0).character.bend == nil)
        let glance = s.sample(at: 1.9).character.motion
        #expect(glance?.gazeNext == "camera" && (glance?.gazeBlend ?? 0) > 0.4 && mid.motion?.gazeNext == nil)
    }

    @Test func gazeFollowsWhoeverBecomesFirst() {
        var s = scene()
        let a = s.addCharacter(Mannequin())!, b = s.addCharacter(Mannequin())!
        s.updateCharacter(a) { $0.gaze = Selection.character.key }
        s.updateCharacter(b) { $0.gaze = a.key }
        s.deleteCharacter(.character)
        #expect(s.character.gaze == nil && s.who(b)?.gaze == Selection.character.key)
    }

    @Test func savedPoses() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "poses-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var m = Mannequin()
        (m.pose, m.bend, m.lookYawDeg) = ("seated", ["chestLean": 10], 20)
        try UserPoses.save(SavedPose(name: "Tired", m), to: url)
        try UserPoses.save(SavedPose(name: "Tired", m), to: url)
        var other = Mannequin()
        try #require(UserPoses.load(url).first).apply(to: &other)
        #expect(try UserPoses.load(url).count == 1 && other.pose == "seated" && other.bend == m.bend && other.lookYawDeg == 20)
        #expect(try UserPoses.save(nil, removing: "Tired", to: url).isEmpty)
    }

    /// Whatever the sliders say: bones keep their length, elbows and knees never fold flat, feet stay above the floor, nothing is NaN.
    @Test(.enabled(if: haveSkins)) func limitsHoldForAnySliders() throws {
        var random = SystemRandomNumberGenerator()
        for id in ["Male_Adult_01", "Female_Child_01", "MH_Adult_Female_casual"] {
            let a = try #require(catalog.characters.first { $0.id == id }), skin = try #require(Skin.load(a))
            for n in 0..<300 {
                var r = Skin.Request(from: n % 3 == 0 ? "seated" : "standing", to: n % 3 == 0 ? "seated" : "standing")
                for c in PoseControl.body where Bool.random(using: &random) { r.bend[c.id] = Float(Double.random(in: c.range, using: &random)) }
                let j = try #require(skin.joints(r))
                for i in skin.parents.indices where skin.parents[i] >= 0 {
                    let p = skin.parents[i], was = simd_distance(skin.rest[i], skin.rest[p]), now = simd_distance(j.head[i], j.head[p])
                    #expect(abs(was - now) < 0.002, "\(id) joint \(i): \(was) \(now) \(r.bend)")
                }
                for (upper, mid, end) in [("upperArm", "forearm", PoseHandle.handL), ("thigh", "calf", .footL)] {
                    let u = skin.roles[upper + "L"]!, m = skin.roles[mid + "L"]!, e = skin.joint(end)!
                    let bend = acos(min(max(simd_dot(simd_normalize(j.head[m] - j.head[u]), simd_normalize(j.head[e] - j.head[m])), -1), 1)) * 180 / .pi
                    #expect(bend < 152, "\(id) \(mid) folded \(bend) \(r.bend)")
                }
                for f in ["footL", "footR"] { #expect(j.head[skin.roles[f]!].y > 0.02, "\(id) \(f) \(r.bend)") }
            }
        }
    }

    /// Recorded from a random run: a low seat, a crouch and a foot tucked back left no room for the folded leg, so the foot went through the floor.
    @Test(.enabled(if: haveSkins), arguments: ["standing", "seated"]) func foldedLegsStayAboveTheFloor(pose: String) throws {
        for id in ["Male_Adult_01", "Female_Child_01", "MH_Adult_Female_casual"] {
            let a = try #require(catalog.characters.first { $0.id == id }), skin = try #require(Skin.load(a))
            for crouch: Float in [35.05072, 50] {
                for back: Float in stride(from: -100, through: 0, by: 2) {
                    var r = Skin.Request(from: pose, to: pose)
                    r.bend = ["crouch": crouch, "footLX": 35.275074, "footLY": 43.19468, "footRZ": back - 0.587193, "kneeR": 1.2437462]
                    let j = try #require(skin.joints(r))
                    for f in ["footL", "footR"] { #expect(j.head[skin.roles[f]!].y > 0.02, "\(id) \(f) \(j.head[skin.roles[f]!].y) hips \(j.head[skin.roles["pelvis"]!].y) \(r.bend)") }
                }
            }
        }
    }

    /// An arm that crosses the chest moves smoothly: the elbow never pops from one frame to the next.
    @Test(.enabled(if: haveSkins)) func elbowsDoNotPop() throws {
        for id in ["Male_Adult_01", "MH_Adult_Female_casual"] {
            let a = try #require(catalog.characters.first { $0.id == id }), skin = try #require(Skin.load(a))
            for end: [String: Float] in [["handLX": -70, "handLY": 50, "handLZ": 35], ["handLX": 20, "handLY": 190], ["handLX": -45, "handLY": 25, "handLZ": -45]] {
                var last: SIMD3<Float>?, worst: Float = 0
                for n in 0...200 {
                    var r = Skin.Request(from: "standing", to: "standing")
                    r.bend = end.mapValues { $0 * Float(n) / 200 }
                    let elbow = try #require(skin.joints(r)).head[skin.roles["forearmL"]!]
                    if let last { worst = max(worst, simd_distance(last, elbow)) }
                    last = elbow
                }
                #expect(worst < 0.02, "\(id) \(end): \(worst) m in half a percent")
            }
        }
    }

    @Test(.enabled(if: haveSkins)) func handlesReachAndFeetStay() throws {
        for id in ["Male_Adult_01", "MH_Adult_Male_formal"] {
            var m = scene(id).character
            (m.position, m.yawDeg, m.heightScale, m.build) = ([1, 0, -2], 70, 0.9, 1.1)
            func at(_ m: Mannequin, _ h: PoseHandle) -> SIMD3<Double> { m.poseHandles(catalog).first { $0.handle == h }!.at }
            let start = m, a = 70 * Double.pi / 180
            let target = at(m, .handL) + SIMD3(sin(a) * 0.3, 0.4, cos(a) * 0.3)   // up and in front
            m.reach(.handL, to: target, catalog)
            #expect(simd_distance(at(m, .handL), target) < 0.01, "\(id): \(at(m, .handL)) \(target)")
            m.reach(.handL, to: target + SIMD3(0, 9, 0), catalog)
            let high = at(m, .handL)
            m.reach(.handL, to: high, catalog)   // what is stored is what is reached: no dead travel on the way back
            #expect(simd_distance(at(m, .handL), high) < 0.02)
            m = start
            for (id, v) in [("crouch", 30.0), ("hipsTurn", 25), ("hipsLean", 20)] { m[control: id] = v }
            #expect(simd_distance(at(m, .footL), at(start, .footL)) < 0.01 && at(m, .head).y < at(start, .head).y - 0.2)
            #expect(m.facePoint(catalog).y < start.facePoint(catalog).y - 0.2)
            // a slider at nothing is the preset: no jump when a drag starts
            var tiny = start
            tiny[control: "elbowL"] = 0.01
            for h in PoseHandle.allCases { #expect(simd_distance(at(tiny, h), at(start, h)) < 0.005, "\(id) \(h)") }
        }
    }

    @Test(.enabled(if: haveSkins)) func eyesAimAndHeadTurns() throws {
        for id in ["Male_Adult_01", "MH_Adult_Female_casual"] {
            var s = scene(id)
            s.camera.position = [0.6, 1.8, 2]
            s.character.gaze = "camera"
            let drawn = s.posedCast(catalog)[0].1
            #expect(drawn.gaze == nil && drawn[control: "eyesX"] > 8 && drawn[control: "eyesX"] < 25 && s.gazeInReach(.character, catalog))
            s.camera.position = [3, 1.6, 0.5]
            #expect(!s.gazeInReach(.character, catalog) && s.posedCast(catalog)[0].1[control: "eyesX"] == 35)
            s.camera.position = [1.2, 1.2, 2]
            s.character.turnHead(to: s.camera.position, catalog)
            let left = try #require(s.character.eyeline(to: s.camera.position, catalog))
            #expect(abs(left.x) < 4 && abs(left.y) < 5, "\(id): \(left)")
        }
        #expect(scene("Female_Child_01").character.canExpress(catalog) && !scene("MH_Adult_Female_casual").character.canExpress(catalog) && !Mannequin().canPose(catalog))
    }

    @Test(.enabled(if: haveSkins)) func meterAndPlanSeeThePose() {
        var s = scene()
        let before = Occluders(s, catalog, lights: []).people.count
        s.character.bend = ["handLX": 90, "handLY": 95]
        let hand = s.character.poseHandles(catalog).first { $0.handle == .handL }!.at
        #expect(Occluders(s, catalog, lights: []).people.contains { simd_distance(SIMD3<Double>(SIMD3($0.x, $0.y, $0.z)), hand) < 0.06 } && before > 5)
    }
}
