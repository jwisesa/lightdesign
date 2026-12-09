import CryptoKit
import Foundation
import Testing
import simd
@testable import SetLightCore

private let data = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("data")
private let catalog = Catalog.load(dataDir: data)

private func scene(_ id: String) throws -> SceneDocument {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.apply(try #require(catalog.locations.first { $0.id == id }))
    return s
}

@Test func presetsLoadWithAndWithoutFiles() throws {
    #expect(catalog.locations.map(\.id) == ["bedroom", "dining-living", "office", "studio-cyc", "outdoor",
                                              "cafe", "kitchen", "car-interior", "rooftop", "street", "warehouse", "classroom", "corridor",
                                              "living-room", "hotel-room", "bar", "garage", "alley-night", "tea-house", "barbershop"])
    var bare = catalog
    bare.props = []
    for preset in catalog.locations {
        let s = try scene(preset.id)
        #expect(s.props?.count == preset.props.count)
        for (p, item) in zip(s.props ?? [], preset.props) {
            let box = SceneMeshes.build(prop: p, bare)
            #expect(box.count == 1)
            var q = p
            q.yawDeg = 0
            let points = SceneMeshes.build(prop: q, bare)[0].mesh.positions
            let size = points.reduce(points[0], simd_max) - points.reduce(points[0], simd_min)
            #expect(simd_reduce_max(simd_abs(size - SIMD3<Float>(SIMD3(item.fallbackBoxM[0], item.fallbackBoxM[1], item.fallbackBoxM[2])))) < 0.001)
            // inside the room as laid out
            #expect(simd_distance(catalog.clamped(p, in: s.room), p.position) < 0.02, "\(preset.id) \(p.asset)")
        }
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
        #expect(!SceneMeshes.build(s, bare).isEmpty)
    }
}

/// PHASE3 E1: a built-in box has one size, and no listed prop is moved by the room clamp.
@Test func builtInBoxesAndPositionsFit() throws {
    let items = catalog.locations.flatMap(\.props)
    for (id, all) in Dictionary(grouping: items.filter { $0.asset.hasPrefix("box:") }, by: \.asset) {
        #expect(Set(all.map(\.fallbackBoxM)).count == 1, "\(id)")
        #expect(catalog.prop(id) == nil)
    }
    var bare = catalog
    bare.props = []
    for preset in catalog.locations {
        let s = try scene(preset.id)
        for p in s.props ?? [] {
            for c in [catalog, bare] { #expect(simd_distance(c.clamped(p, in: s.room), p.position) <= 0.01, "\(preset.id) \(p.asset)") }
        }
    }
}

@Test func carActorFitsUnderRoof() throws {
    var s = try scene("car-interior")
    #expect(s.character.pose == "seated")
    #expect(try SceneFile.decode(SceneFile.encode(s)).character == s.character)
    for a in catalog.characters {
        #expect(s.character.position.y + (try #require(a.poses["seated"])).height < s.room.height, "\(a.id)")
    }
    s.apply(try #require(catalog.locations.first { $0.id == "office" }))
    #expect(s.character.position.y == 0)
}

@Test func bakedPropsAreSound() throws {
    for a in catalog.props {   // none on a clean checkout
        #expect(a.license == "CC0-1.0")
        let groups = try #require(a.groups())
        #expect(groups.reduce(0) { $0 + $1.mesh.indices.count / 3 } <= 6000)
        let points = groups.flatMap(\.mesh.positions)
        let lo = points.reduce(points[0], simd_min), hi = points.reduce(points[0], simd_max)
        #expect(abs(lo.y) < 0.001 && simd_reduce_max(simd_abs((hi - lo) - SIMD3<Float>(a.bboxM))) < 0.002)
        struct Source: Decodable { struct File: Decodable { var md5: String; var size: Int }; var files: [String: File] }
        let source = try JSONDecoder().decode(Source.self, from: Data(contentsOf: a.folder.appending(path: "SOURCE.json")))
        let src = data.appending(path: "props_src/\(a.id)")
        guard FileManager.default.fileExists(atPath: src.path) else { continue }
        for (key, file) in source.files {
            let bytes = try Data(contentsOf: src.appending(path: key))
            #expect(bytes.count == file.size)
            #expect(Insecure.MD5.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == file.md5)
        }
    }
}

@Test func windowEmitsAndLetsLightOut() throws {
    var s = try scene("bedroom")
    let lights = Photometry.renderLights(s, catalog)
    #expect(lights.count == 1)
    #expect(abs(lights[0].candela - 4500) <= 4.5)
    let patches = Radiosity.patches(room: s.room)
    let open = patches.filter { $0.rho == 0 }
    #expect(!open.isEmpty)
    #expect(open.allSatisfy { abs($0.center.x + 2) < 1e-4 && abs($0.center.z - 0.2) <= 0.5 && $0.center.y >= 0.9 && $0.center.y <= 2.4 })
    s.room.skyLuminance = nil
    #expect(Photometry.renderLights(s, catalog).isEmpty)
    #expect(Radiosity.patches(room: s.room).allSatisfy { $0.rho > 0 })
}

@Test func ambientCubeInUniformRoom() {
    let room = Room(hasCeiling: true)
    let patches = Radiosity.patches(room: room)
    let cube = Radiosity.ambientCube(at: [0.4, 1, -0.3], patches: patches, M: patches.map { _ in SIMD3(repeating: 100) })
    #expect(cube.count == 6)
    for e in cube { #expect(abs(e.x - 100) <= 2) }
}

@Test func cameraStaysInsideNewRoom() throws {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: "", position: [9, 8, 9]))
    s.apply(try #require(catalog.locations.first { $0.id == "bedroom" }))
    let p = s.camera.position
    #expect(abs(p.x) < s.room.width / 2 && abs(p.z) < s.room.depth / 2 && p.y < s.room.height)
    let aim = ViewMath.angles(from: p, to: s.character.position + [0, s.character.heightM * 0.935, 0])
    #expect(s.camera.yawDeg == aim.yaw && s.camera.pitchDeg == aim.pitch)
}

@Test func propEditing() throws {
    var s = try scene("office")
    let id = try #require(s.props?.first?.id)   
    let start = s, size = catalog.propSize(s.props![0].asset)
    func down(_ x: Double) -> Ray { Ray(origin: [x, 5, -0.85], direction: [0, -1, 0]) }
    s = Gizmo.drag(.floor, .prop(id), from: down(1.25), to: down(99), start: start, snap: false, catalog: catalog)
    #expect(abs(s.prop(id)!.position.x - (s.room.width / 2 - size.x / 2)) < 1e-9)
    #expect(s.prop(id)!.position.y == 0)
    #expect(Gizmo.handles(.move, .prop(id)).contains(.axis(1)) == false)

    let made = s.duplicateProp(id)
    let copy = try #require(made)
    #expect(copy != id && s.props?.count == 6)
    s.toggleHidden(.prop(copy))
    #expect(s.visibleProps.count == 5)
    s.deleteProp(copy)
    #expect(s.props?.count == 5 && s.hidden == nil)

    // a click on the prop picks it; the third eye looks straight down at the stool
    var cyc = try scene("studio-cyc")
    cyc.character.position = [-3, 0, 0]
    cyc.orbit = Navigate.preset(OrbitState(target: [0.8, 0, -0.8], distanceM: 6), .top)
    let size2 = CGSize(width: 800, height: 600)
    #expect(Picking.pick(CGPoint(x: 400, y: 300), size: size2, cyc, catalog) == .prop(cyc.props![0].id))

    // applying another preset keeps camera (but for its ISO), lights and character
    cyc.camera.position = [0, 1.6, 1]   // inside both rooms
    let before = cyc
    cyc.apply(try #require(catalog.locations.first { $0.id == "bedroom" }))
    var expected = before.camera
    expected.iso = 100
    #expect(cyc.camera == expected && cyc.lights == before.lights && cyc.character == before.character)
    #expect(cyc.room.cyc == nil && cyc.location == "bedroom")
}

@Test func outdoorSunSkyAndGround() throws {
    var s = try scene("outdoor")
    #expect(s.camera.iso == 100 && s.camera.tStop == 22)
    #expect(Radiosity.patches(room: s.room).allSatisfy { $0.normal == SIMD3(0, 1, 0) })
    s.room.outdoor?.sunElevationDeg = 30
    let up = Photometry.illuminance(at: [0, 1, 0], normal: [0, 1, 0], s, Catalog())
    #expect(up.count == 1 && abs(up[0].1 - 40_000) < 1)   // 80 000 * sin 30
    let far = Photometry.illuminance(at: [8, 0, -8], normal: [0, 1, 0], s, Catalog())
    #expect(abs(far[0].1 - up[0].1) < 1e-6)               // no falloff
    #expect(s.room.outdoor?.skyFill([0, 1, 0]) == 12_000 && s.room.outdoor?.skyFill([1, 0, 0]) == 6_000)
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    var wild = s
    wild.room.outdoor?.sunLux = 1e30
    #expect(try SceneFile.decode(SceneFile.encode(wild)).room.outdoor?.sunLux == 130_000)
    s.apply(try #require(catalog.locations.first { $0.id == "bedroom" }))
    #expect(s.room.outdoor == nil && s.camera.tStop == 2.8)
}

/// PHASE4 C1, C3: lifted props sit at `lift`, under the ceiling; Page Up and Down stay in the room.
@Test func liftedPropsAndRaising() throws {
    var bare = catalog
    bare.props = []
    var seen = 0
    for preset in catalog.locations {
        let s = try scene(preset.id)
        for p in s.props ?? [] {
            guard let lift = p.lift else { continue }
            seen += 1
            for c in [catalog, bare] {
                let items = SceneMeshes.build(prop: p, c)
                let ys = items.flatMap { $0.mesh.positions.map(\.y) }
                #expect(abs(Double(try #require(ys.min())) - lift) < 0.001, "\(preset.id) \(p.asset)")
                #expect(Double(try #require(ys.max())) <= s.room.height + 0.001, "\(preset.id) \(p.asset)")
            }
        }
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    }
    #expect(seen > 5)
    let room = Room(hasCeiling: true)
    var p = PropInstance(asset: "gear:applebox-full", position: .zero)
    #expect(catalog.raised(p, by: -0.1, in: room) == nil)
    #expect(catalog.raised(p, by: 0.1, in: room) == 0.1)
    #expect(catalog.raised(p, by: 99, in: room) == room.height - catalog.propSize(p).y)
    p.lift = 0.5   // gear is lifted too
    let low = SceneMeshes.build(prop: p, catalog)[0].mesh.positions.map(\.y).min()
    #expect(abs(Double(low ?? 0) - 0.5) < 0.001)
}
