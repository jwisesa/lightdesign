import Foundation
import Testing
import simd
@testable import SetLightCore

private let dataDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "data", directoryHint: .isDirectory)
private let haveCharacters = FileManager.default.fileExists(atPath: dataDir.appending(path: "characters").path)

@Suite struct CharacterTests {
    /// One triangle in the documented format.
    private func sample() -> Data {
        var d = Data()
        for v: UInt32 in [0x4843_4C53, 1, 3, 1, 0, 3] { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        let floats: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0] + [0, 0, 1, 0, 0, 1, 0, 0, 1] + [0, 0, 1, 0, 0, 1]
        for v in floats { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        for v: UInt32 in [0, 1, 2] { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        return d
    }

    @Test func loaderReadsAndRejects() throws {
        let g = try #require(CharacterAsset.parse(sample()))
        #expect(g.count == 1 && g[0].mesh.positions.count == 3 && g[0].mesh.uvs.count == 3)
        #expect(CharacterAsset.parse(sample().dropLast(1)) == nil)   // truncated
        var bad = sample()
        bad[bad.count - 4] = 9                                       // index out of range
        #expect(CharacterAsset.parse(bad) == nil)
        // a missing folder falls back to the mannequin
        var m = Mannequin()
        m.characterId = "nobody"
        #expect(SceneMeshes.characterItems(m, Catalog()).count == 1)
        #expect(m.facePoint(Catalog()) == Mannequin().facePoint(Catalog()))
    }

    @Test func oldCharacterStillDecodes() throws {
        let old = #"{"heightM":1.7,"yawDeg":0,"albedo":0.35,"position":[0,0,0]}"#
        #expect(try JSONDecoder().decode(Mannequin.self, from: Data(old.utf8)).characterId == nil)
    }

    /// PHASE4 D1: a shared `person` groups into one model; without it a folder is its own person.
    @Test func outfitsGroupByPerson() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "people-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (id, extra) in [("a", #","person":"Ana","outfit":"casual""#), ("b", #","person":"Ana","outfit":"formal""#), ("c", "")] {
            let folder = dir.appending(path: "characters/\(id)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try sample().write(to: folder.appending(path: "s.mesh"))
            try Data().write(to: folder.appending(path: "t.png"))
            let skin = id == "c" ? "" : #","skin":true"#
            let manifest = #"{"id":"\#(id)","name":"\#(id)","source":"x","license":"CC0","height_m":1.7,"materials":[{"name":"body","albedo":"t.png","alpha":false\#(skin)}],"poses":{"standing":{"file":"s.mesh","face":[0,1.6,0],"height":1.7}}\#(extra)}"#
            try Data(manifest.utf8).write(to: folder.appending(path: "manifest.json"))
        }
        let c = Catalog.load(dataDir: dir)
        #expect(c.people.map { $0.map(\.id) } == [["a", "b"], ["c"]])
        #expect(c.characters.map(\.person) == ["Ana", "Ana", "c"])
        #expect(c.characters.map { $0.materials[0].skin } == [true, true, nil])
        // skin tone multiplies skin materials only
        var m = Mannequin()
        for (id, expected) in [("a", SkinTone(1).factor), ("c", SIMD3<Float>(repeating: 1))] {
            (m.characterId, m.skinTone) = (id, SkinTone(1))
            guard case .diffuse(let colour) = SceneMeshes.characterItems(m, c)[0].material else { Issue.record("not diffuse"); continue }
            #expect(colour == expected)
        }
    }

    @Test func skinToneScale() throws {
        #expect(SkinTone(0.2).factor == SIMD3<Float>(repeating: 1))
        let named = try JSONDecoder().decode([SkinTone].self, from: Data(#"["brown",0.5,7]"#.utf8))
        #expect(named.map(\.value) == [0.6, 0.5, 1])
    }

    /// PHASE4 D2, D3: each MakeHuman person's outfits keep the face and height, stay CC0 and within budget.
    @Test(.enabled(if: haveCharacters)) func makeHumanOutfitsAgree() throws {
        let people = Catalog.load(dataDir: dataDir).people.filter { $0[0].id.hasPrefix("MH_") }
        #expect(people.map(\.count) == [Int](repeating: 4, count: 8))
        for outfits in people {
            for a in outfits {
                #expect(a.license == "CC0-1.0" && a.materials.map { $0.skin } == [true, false, false, false, false, false], "\(a.id)")
                for pose in ["standing", "seated"] {
                    let face = try #require(a.poses[pose]).face, first = try #require(outfits[0].poses[pose]).face
                    #expect(zip(face, first).allSatisfy { abs($0 - $1) < 0.005 }, "\(a.id) \(pose)")
                    let triangles = try #require(a.groups(pose: pose)).reduce(0) { $0 + $1.mesh.indices.count / 3 }
                    #expect(triangles <= 40_000, "\(a.id) \(pose): \(triangles)")
                }
            }
        }
    }

    @Test(.enabled(if: haveCharacters)) func heightsMatchManifest() throws {
        let c = Catalog.load(dataDir: dataDir)
        #expect(c.characters.count == 49)   // 17 Rocketbox + 8 MakeHuman people x 4 outfits
        for a in c.characters {
            for pose in ["standing", "seated"] {
                for scale in [1.0, 0.9] {
                    var m = Mannequin(position: [1, 0, -1])
                    (m.characterId, m.pose, m.heightScale) = (a.id, pose, scale)
                    let items = SceneMeshes.characterItems(m, c)
                    #expect(items.contains { $0.maps == nil } == (pose == "seated"), "\(a.id): seat only when seated")
                    let ys = items.filter { $0.maps != nil }.flatMap { $0.mesh.positions.map(\.y) }
                    let low = Double(try #require(ys.min())), high = Double(try #require(ys.max()))
                    #expect(abs(low) < 0.005, "\(a.id) \(pose): feet at \(low)")
                    #expect(abs(high - (a.poses[pose]?.height ?? 0) * scale) < 0.005, "\(a.id) \(pose): top \(high)")
                    let face = m.facePoint(c).y
                    #expect(face < high && face > high - 0.2 * scale, "\(a.id) \(pose): face \(face), top \(high)")
                }
            }
            #expect(a.heightM > 1.2 && a.heightM < 2.0)
        }
    }
}
