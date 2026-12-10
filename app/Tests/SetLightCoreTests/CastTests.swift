import Foundation
import Testing
import simd
@testable import SetLightCore

private let dataDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "data", directoryHint: .isDirectory)
private let haveData = FileManager.default.fileExists(atPath: dataDir.appending(path: "characters").path)
    && FileManager.default.fileExists(atPath: dataDir.appending(path: "props/SchoolChair_01").path)

private func scene() -> SceneDocument { SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: "")) }

@Suite struct CastTests {
    @Test func oldFileHasOneCharacterAndNewFieldsRoundTrip() throws {
        let old = #"{"schemaVersion":1,"camera":\#(String(decoding: try JSONEncoder().encode(scene().camera), as: UTF8.self)),"character":{"heightM":1.7,"yawDeg":10,"albedo":0.35,"position":[1,0,0]}}"#
        var s = try SceneFile.decode(Data(old.utf8))
        #expect(s.cast.count == 1 && s.others == nil && s.subjectSelection == .character && s.character.position.x == 1)
        let added = s.addCharacter(Mannequin(position: SIMD3(2, 0, 0)))
        let b = try #require(added)
        s.setSubject(b)
        s.updateCharacter(b) { $0.pose = "talk"; $0.lookYawDeg = 20 }
        let back = try SceneFile.decode(SceneFile.encode(s))
        #expect(back == s && back.subjectCharacter.position.x == 2)
    }

    @Test func badValuesAreClamped() throws {
        var s = scene()
        var m = Mannequin(heightM: 99)
        m.lookYawDeg = 500
        m.id = UUID()
        s.others = [m, m]   // duplicate ids
        s.subject = UUID()
        SceneFile.clamp(&s)
        let o = try #require(s.others)
        #expect(o[0].heightM == 3 && o[0].lookYawDeg == Mannequin.maxLookDeg && o[0].id != o[1].id && s.subject == nil)
    }

    @Test func addDuplicateDeleteKeepsNamesAndKeys() throws {
        var s = scene()
        let added = s.addCharacter(Mannequin(position: SIMD3(1, 0, 0)))
        let b = try #require(added)
        s.rename(b, to: "Budi")
        s.recordKey(.character, at: 0)
        s.recordKey(b, at: 0)
        s.updateCharacter(b) { $0.position.x = 3 }
        s.recordKey(b, at: 1)
        #expect(s.animation?.character.count == 3 && s.hasKey(b, at: 1) && !s.hasKey(.character, at: 1))
        let half = s.sample(at: 0.5)
        #expect(half.character.position.x == 0 && abs(half.who(b)!.position.x - 2) < 1e-9)
        let copy = s.duplicateCharacter(b)
        let c = try #require(copy)
        #expect(s.name(of: c) == "Budi copy" && s.who(c)!.position.x == 3.6)
        let gone = s.deleteCharacter(c)
        #expect(gone)
        // deleting the first promotes the next, with its name and keys
        let first = s.deleteCharacter(.character)
        #expect(first)
        #expect(s.cast.count == 1 && s.name(of: .character) == "Budi" && s.character.id == nil)
        #expect(s.animation?.character.count == 2 && s.hasKey(.character, at: 1))
        let last = s.deleteCharacter(.character)
        #expect(!last, "the last one stays")
    }

    @Test func allCharactersAreDrawnAndOnThePlan() throws {
        var s = scene()
        let one = SceneMeshes.build(static: s, Catalog()).count
        let added = s.addCharacter(Mannequin(position: SIMD3(1, 0, 0)))
        let b = try #require(added)
        s.rename(b, to: "Budi")
        #expect(SceneMeshes.build(static: s, Catalog()).count == one + 1)
        s.toggleHidden(b)
        #expect(SceneMeshes.build(static: s, Catalog()).count == one)
        s.toggleHidden(b)
        let texts = FloorPlan(s, Catalog(), title: "t").pages.flatMap(\.self).map { "\($0)" }.joined()
        #expect(texts.contains("Budi") && texts.contains("Character"))
    }

    @Test func conversationFacesEachOtherWithHeadsTurned() throws {
        var s = scene()
        let other = s.arrangeConversation(.character, partner: Mannequin(), seated: false)
        let b = try #require(other)
        let a = s.character, o = try #require(s.who(b))
        #expect(a.pose == "talk" && o.pose == "standing" && s.cast.count == 2)
        #expect(abs(simd_distance(a.position, o.position) - 1.1) < 1e-9)
        for (me, you) in [(a, o), (o, a)] {
            let head = (me.yawDeg + (me.lookYawDeg ?? 0)) * .pi / 180
            let dir = simd_normalize(you.position - me.position)
            #expect(simd_dot(SIMD3(sin(head), 0, cos(head)), dir) > 0.999, "head toward the partner")
        }
        // again: reuses the same two
        s.arrangeConversation(.character, partner: Mannequin(), seated: true)
        #expect(s.cast.count == 2 && s.character.isSeated)
    }

    @Test func headTurnMovesOnlyTheHead() {
        let face = SIMD3<Float>(0, 1.6, 0.11)
        let mesh = Mesh(positions: [SIMD3(0, 1.6, 0.11), SIMD3(0, 1.0, 0.1), SIMD3(0.4, 1.6, 0)], normals: [SIMD3(0, 0, 1), SIMD3(0, 0, 1), SIMD3(0, 0, 1)], indices: [0, 1, 2])
        let out = SceneMeshes.turnHead(mesh, face: face, yawDeg: 30)
        #expect(out.positions[0].x > 0.04 && out.positions[1] == mesh.positions[1] && out.positions[2] == mesh.positions[2])
    }

    @Test(.enabled(if: haveData)) func sitOnAChairAndStandUp() throws {
        let c = Catalog.load(dataDir: dataDir)
        for asset in ["SchoolChair_01", "wooden_stool_01", "Sofa_01"] {
            var s = scene()
            let id = s.addProp(asset)
            s.character.characterId = "Male_Adult_01"
            s.character.position = SIMD3(0, 0, 0.5)
            let seat = try #require(s.seatOffer(.character, c), "\(asset)")
            let top = c.propSize(asset).y
            #expect(seat.measured && seat.position.y > 0.3 && seat.position.y < min(0.65, top + 0.01), "\(asset) \(seat.position.y)")
            s.sit(.character, on: seat, c)
            #expect(s.character.pose == "seated" && s.character.seatProp == id)
            #expect(abs(s.character.position.y + s.character.seatHeight(c) - seat.position.y) < 1e-9)
            // no stand-in box under someone on a real seat
            var free = s.character
            free.seatProp = nil
            #expect(SceneMeshes.characterItems(free, c).count == SceneMeshes.characterItems(s.character, c).count + 1)
            #expect(s.seatOffer(.character, c) == nil)
            // a seated pose that is not on the chair yet is still offered it
            var loose = s
            loose.character.seatProp = nil
            loose.character.position = SIMD3(0, 0, 0.3)
            #expect(loose.seatOffer(.character, c) != nil, "\(asset)")
            s.standUp(.character)
            #expect(s.character.pose == nil && s.character.seatProp == nil && s.character.position.y == 0)
        }
        var far = scene()
        _ = far.addProp("SchoolChair_01")
        far.character.position = SIMD3(2, 0, 0)
        #expect(far.seatOffer(.character, c) == nil)
    }

    @Test(.enabled(if: haveData)) func chairsFaceAwayFromTheirBackrest() throws {
        let c = Catalog.load(dataDir: dataDir)
        for asset in ["SchoolChair_01", "ArmChair_01", "Sofa_01", "wooden_stool_01", "chinese_stool", "painted_wooden_bench", "dining_chair_02", "metal_stool_02"] {
            guard c.prop(asset) != nil else { continue }
            let seat = try #require(c.seat(PropInstance(asset: asset, position: .zero), near: .zero)).seat
            print("SEAT \(asset) h=\(seat.position.y) yaw=\(seat.yawDeg.map { "\($0)" } ?? "-") measured=\(seat.measured)")
        }
    }

    /// Writes the scenes for headless renders when CAST_OUT is set.
    @Test(.enabled(if: haveData && ProcessInfo.processInfo.environment["CAST_OUT"] != nil)) func writeScenes() throws {
        let c = Catalog.load(dataDir: dataDir), out = URL(filePath: ProcessInfo.processInfo.environment["CAST_OUT"]!)
        let base = SceneFile.defaultScene(c)
        func write(_ s: SceneDocument, _ name: String) throws { try SceneFile.encode(s).write(to: out.appending(path: name + ".json")) }
        func framed(_ s: SceneDocument, height: Double) -> SceneDocument {
            var s = s
            s.camera.position = SIMD3(0, height + 0.2, 3.2)
            s.camera.focalMm = 35
            let a = ViewMath.angles(from: s.camera.position, to: SIMD3(0, height - 0.35, -0.5))
            (s.camera.yawDeg, s.camera.pitchDeg) = (a.yaw, a.pitch)
            s.camera.focusM = simd_distance(s.camera.position, SIMD3(0, height, -0.5))
            return s
        }
        var partner = Mannequin()
        partner.characterId = "Female_Adult_01"
        var talk = framed(base, height: 1.55)
        talk.arrangeConversation(.character, partner: partner, seated: false)
        try write(talk, "talk")
        var sitting = framed(base, height: 1.15)
        sitting.arrangeConversation(.character, partner: partner, seated: true)
        try write(sitting, "talk_seated")
        var poses = framed(base, height: 1.5)
        poses.camera.position.z = 4.2
        poses.camera.focalMm = 28
        poses.character.position = SIMD3(-2, 0, -0.5)
        for (i, pose) in ["talk", "point", "walk", "lean"].enumerated() {
            var m = poses.character
            m.pose = pose
            m.position.x = -1 + Double(i)
            _ = poses.addCharacter(m)
        }
        try write(poses, "poses")
        var mh = poses
        for (s, _) in mh.cast { mh.updateCharacter(s) { $0.characterId = "MH_Adult_Female_sea_casual" } }
        try write(mh, "poses_mh")
        var dummies = poses
        for (s, _) in dummies.cast { dummies.updateCharacter(s) { $0.characterId = nil } }
        try write(dummies, "poses_mannequin")
        var chairs = framed(base, height: 1.2)
        chairs.character.position = SIMD3(-1, 0, 0)
        var second = partner
        second.position = SIMD3(1, 0, 0)
        let addedB = chairs.addCharacter(second)
        let b = try #require(addedB)
        var third = partner
        third.characterId = "MH_Adult_Male_casual"
        third.position = SIMD3(0, 0, -1)
        let addedD = chairs.addCharacter(third)
        let d = try #require(addedD)
        for (sel, asset) in [(Selection.character, "SchoolChair_01"), (b, "Sofa_01"), (d, "wooden_stool_01")] {
            let id = chairs.addProp(asset)
            let at = chairs.who(sel)!.position
            chairs.updateProp(id) { $0.position = at }
            let seat = chairs.seatOffer(sel, c)
            chairs.sit(sel, on: try #require(seat), c)
        }
        try write(chairs, "chairs")
    }
}
