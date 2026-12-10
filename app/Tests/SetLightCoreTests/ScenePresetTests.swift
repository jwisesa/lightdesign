import Foundation
import Testing
import simd
@testable import SetLightCore

private let data = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("data")
private let catalog = Catalog.load(dataDir: data)

@Test func scenePresetsLoadAndReferenceExistingIds() throws {
    #expect(catalog.scenes.map(\.id) == ["interview", "meja-kafe", "walk-and-talk", "gang-malam", "potret"])
    #expect(!catalog.issues.contains { $0.file == "scenes.json" })
    let listed = Set(catalog.listed.map(\.id))
    for p in catalog.scenes {
        #expect(catalog.locations.contains { $0.id == p.location }, "\(p.id)")
        #expect(p.setups.count >= 3)
        #expect(Set(p.setups.map(\.id)).count == p.setups.count)
        for who in p.cast {
            #expect(who.position.count == 2)
            if !catalog.characters.isEmpty { #expect(catalog.characters.contains { $0.id == who.model }, "\(p.id)") }
        }
        for s in p.setups {
            for l in s.lights {
                #expect(listed.contains(l.fixture), "\(p.id) \(l.fixture)")
                for m in l.modifiers ?? [] { #expect(catalog.modifier(m) != nil, "\(m)") }
            }
            for g in s.grips ?? [] { #expect(catalog.modifier(g.modifier)?.isGrip == true, "\(g.modifier)") }
        }
    }
}

/// Every setup builds all its lights and grips, each light reaches its wanted level without exceeding full output.
@Test func everySetupDeliversItsLevels() throws {
    var start = SceneFile.defaultScene(catalog)
    for p in catalog.scenes {
        start.apply(p, catalog)
        #expect(start.cast.count == p.cast.count)
        for s in p.setups {
            var scene = start
            scene.apply(s, of: p, catalog)
            #expect(scene.lights.count == s.lights.count)
            #expect(scene.grip?.count == s.grips?.count)
            let face = scene.subjectCharacter.facePoint(catalog)
            for (l, d) in zip(scene.lights, s.lights) {
                let aim = d.aim.map { SIMD3($0[0], $0[1], $0[2]) } ?? face
                let lux = SceneDocument.lux(of: l, at: aim, catalog)
                #expect(abs(lux - d.lux) < d.lux * 0.01, "\(p.id)/\(s.id) \(d.name): \(lux) of \(d.lux)")
            }
            #expect(try SceneFile.decode(SceneFile.encode(scene)) == scene, "\(p.id)/\(s.id)")
        }
    }
}

@Test func switchingSetupKeepsBlockingAndCameraAndUndoes() throws {
    let p = try #require(catalog.scenes.first)
    var scene = SceneFile.defaultScene(catalog)
    scene.apply(p, catalog)
    #expect((scene.preset, scene.setup) == (p.id, p.setups[0].id))
    var history = UndoHistory()
    var next = scene
    next.apply(p.setups[2], of: p, catalog)   // the low key: other lights, grip and window light
    history.record(scene, next, at: 0)
    #expect(next.lights.map(\.fixtureId) != scene.lights.map(\.fixtureId))
    #expect((next.character, next.others, next.props, next.camera.position) == (scene.character, scene.others, scene.props, scene.camera.position) as (Mannequin, [Mannequin]?, [PropInstance]?, SIMD3<Double>))
    #expect((next.camera.yawDeg, next.camera.pitchDeg, next.camera.focalMm, next.camera.focusM) == (scene.camera.yawDeg, scene.camera.pitchDeg, scene.camera.focalMm, scene.camera.focusM))
    #expect(history.undo(from: next) == scene)
    // a plain location preset is no longer this scene
    next.apply(try #require(catalog.locations.first { $0.id == p.location }))
    #expect(next.preset == nil && next.setup == nil)
}
