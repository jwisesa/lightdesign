import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct CoreTests {
    @Test func realDataDecodes() throws {
        let data = URL(filePath: #filePath).appending(path: "../../../../data").standardized
        let catalog = Catalog.load(dataDir: data)
        #expect(catalog.cameras.count == 66)
        #expect(catalog.lenses.count == 56)   // 54 series + the generic set
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        for f in ["aputure", "godox", "nanlux"] {
            let fixtures = try d.decode([FixtureSpec].self, from: Data(contentsOf: data.appending(path: "fixtures/\(f).json")))
            #expect(!fixtures.isEmpty)
        }
        // fixtures without published photometry stay loadable for old scenes but are not offered
        #expect(catalog.listed.count < catalog.fixtures.count)
        #expect(catalog.listed.allSatisfy { !($0.photometry ?? []).isEmpty })
        #expect(catalog.fixtures.count - catalog.listed.count == catalog.fixtures.filter { ($0.photometry ?? []).isEmpty }.count)
    }
}

// MARK: WP-A checks

private func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }

private func dataDirectory() -> URL {
    URL(filePath: #filePath).appending(path: "../../../../data").standardized
}

/// Writes a throwaway data folder under the system temp directory and returns its URL.
private func tempDataDir(cameras: String = "[]", lenses: String = "[]", fixtures: [String: String]) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let fx = dir.appending(path: "fixtures")
    try FileManager.default.createDirectory(at: fx, withIntermediateDirectories: true)
    let db = dir.appending(path: "desqueeze")
    try FileManager.default.createDirectory(at: db, withIntermediateDirectories: true)
    try Data(cameras.utf8).write(to: db.appending(path: "cameras.json"))
    try Data(lenses.utf8).write(to: db.appending(path: "lenses.json"))
    for (name, text) in fixtures { try Data(text.utf8).write(to: fx.appending(path: name)) }
    return dir
}

@Suite struct OpticsCheckTests {
    // Check 1
    @Test func horizontalFOV() {
        #expect(near(Optics.horizontalFOVDeg(focalMm: 35, sensorWidthMm: 36.7), 55.33, 0.01))
    }

    // Check 2
    @Test func dofAt50mm() {
        let r = Optics.dof(focalMm: 50, fStop: 2.8, focusM: 3.0, cocMm: 0.025)
        #expect(near(r.nearM, 2.771, 0.005))
        #expect(near(r.farM, 3.270, 0.005))
    }

    // The DOF limits and the blur-circle formula must agree: the blur at the near and far limit is the circle of confusion.
    @Test func dofLimitsMatchBlurCircle() {
        let coc = 0.025, width = 36.0, px = 3600
        let sensor = SensorMode(name: "s", widthMm: width, heightMm: 24)
        for (f, n, s) in [(50.0, 2.8, 3.0), (85.0, 1.4, 2.0), (24.0, 4.0, 1.5)] {
            let r = Optics.dof(focalMm: f, fStop: n, focusM: s, cocMm: coc)
            let rig = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: f, focusM: s, tStop: n)
            let want = coc / width * Double(px)
            #expect(near(Optics.cocPixels(depthM: r.nearM, camera: rig, sensor: sensor, imageWidthPx: px), want, 1e-6))
            #expect(near(Optics.cocPixels(depthM: r.farM, camera: rig, sensor: sensor, imageWidthPx: px), want, 1e-6))
        }
        let bad = Optics.dof(focalMm: 50, fStop: 0, focusM: 3, cocMm: 0.025)
        #expect(bad.nearM == 3 && bad.farM == 3)
    }

    // Plan: CoC in pixels is the blur diameter on the sensor scaled to image width.
    @Test func cocIsZeroAtFocusDistance() {
        let rig = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: 50, focusM: 3.0, tStop: 2.8)
        let sensor = SensorMode(name: "s", widthMm: 36, heightMm: 24)
        #expect(Optics.cocPixels(depthM: 3.0, camera: rig, sensor: sensor, imageWidthPx: 1920) == 0)
        #expect(Optics.cocPixels(depthM: 6.0, camera: rig, sensor: sensor, imageWidthPx: 1920) > 0)
    }
}

@Suite struct ExposureCheckTests {
    // Check 4
    @Test func incidentStopAndMiddleGrey() {
        let stop = Exposure.incidentTStop(lux: 1000, shutterS: 1.0 / 50, iso: 800)
        #expect(near(stop, 8.0, 0.01))
        let scale = Exposure.scale(tStop: stop, shutterS: 1.0 / 50, iso: 800)
        #expect(near(scale * 0.18 * 1000 / .pi, 0.18, 0.001))
    }

    @Test func shutterFromAngle() {
        #expect(near(Exposure.shutterSeconds(angleDeg: 180, fps: 24), 1.0 / 48, 1e-12))
    }
}

@Suite struct PhotometryCheckTests {
    static let spot = FixtureSpec(
        id: "t", brand: "B", model: "M", kind: "spot",
        photometry: [PhotometryPoint(lux: 3000, distanceM: 3, modifier: nil, cct: 5600, beamDeg: 40)])

    // Check 3, resolve part
    @Test func candelaIsLuxTimesDistanceSquared() {
        let light = LightInstance(fixtureId: "t", name: "K", position: SIMD3(0, 0, 0))
        let r = Photometry.resolve(Self.spot, light)
        #expect(r.candela == 27000)
        #expect(r.beamDeg == 40)
        #expect(r.basis == .datasheet(Self.spot.photometry![0]))
    }

    // Check 3, illuminance part: light at origin aimed down -Z, the test point is 2 m on the beam axis.
    @Test func illuminanceOnAxisAndTilted() {
        let light = LightInstance(fixtureId: "t", name: "K", position: SIMD3(0, 0, 0), yawDeg: 0, tiltDeg: 0)
        let scene = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""), lights: [light])
        let catalog = Catalog(fixtures: [Self.spot])
        let point = SIMD3<Double>(0, 0, -2)

        let facing = Photometry.illuminance(at: point, normal: SIMD3(0, 0, 1), scene, catalog)
        #expect(near(facing.first?.1 ?? -1, 6750, 0.01))

        let tilted = Photometry.illuminance(at: point, normal: SIMD3(sin(Double.pi / 3), 0, cos(Double.pi / 3)), scene, catalog)
        #expect(near(tilted.first?.1 ?? -1, 3375, 0.01))
    }

    // Check 5, real data: fixtures without photometry are MISSING with 0 candela.
    @Test func realDataLoadsAndMissingPhotometryIsZero() {
        let catalog = Catalog.load(dataDir: dataDirectory())
        #expect(!catalog.fixtures.isEmpty)
        #expect(!catalog.cameras.isEmpty)
        #expect(catalog.cameras.allSatisfy { !$0.modes.isEmpty })
        let light = { (id: String) in LightInstance(fixtureId: id, name: "x", position: SIMD3(0, 0, 0)) }
        for f in catalog.fixtures where (f.photometry ?? []).isEmpty {
            let r = Photometry.resolve(f, light(f.id))
            #expect(r.basis == .missing)
            #expect(r.candela == 0)
        }
    }

    // Check 5, inline: one malformed entry loads the others and reports exactly one issue.
    @Test func malformedFixtureEntryIsSkippedWithOneIssue() throws {
        let good = #"{"id":"a","brand":"B","model":"M","kind":"spot"}"#
        let good2 = #"{"id":"c","brand":"B","model":"M","kind":"spot"}"#
        let bad = #"{"id":"x","brand":"B"}"#   // no model or kind
        let dir = try tempDataDir(fixtures: ["x.json": "[\(good),\(bad),\(good2)]"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let catalog = Catalog.load(dataDir: dir)
        #expect(catalog.fixtures.map(\.id) == ["a", "c"])
        #expect(catalog.issues.count == 1)
    }

    @Test func cameraWithNoUsableModeIsDroppedWithIssue() throws {
        let cams = #"[{"id":"c1","brand":"B","name":"M","modes":[{"name":"x","sw":null,"sh":null}]}]"#
        let dir = try tempDataDir(cameras: cams, fixtures: ["f.json": "[]"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let catalog = Catalog.load(dataDir: dir)
        #expect(catalog.cameras.isEmpty)
        #expect(catalog.issues.count == 2)   // the mode, then the body
    }
}

@Suite struct SceneFileCheckTests {
    // Check 6
    @Test func roundTripIsEqual() throws {
        var scene = SceneFile.defaultScene(Catalog())
        scene.lights = [LightInstance(fixtureId: "f", name: "Key", position: SIMD3(1, 2, 3), yawDeg: 10, tiltDeg: -30,
                                      dimmer: 0.5, cctK: 3200, candelaOverride: 5000)]
        let back = try SceneFile.decode(SceneFile.encode(scene))
        #expect(back == scene)
    }

    /// Every field a scene can hold survives a save and a load.
    @Test func everyFieldRoundTrips() throws {
        var s = SceneFile.defaultScene(Catalog())
        s.room.windows = [Window(wall: 1, centerM: 0.5, sillM: 0.9, widthM: 1.2, heightM: 1.4)]
        (s.room.skyLuminance, s.room.cyc, s.room.hasCeiling) = (2500, [2, 0], true)
        (s.camera.lensId, s.camera.focalMm, s.camera.tStop, s.camera.rollDeg, s.camera.frameLineAspect) = ("lens", 85, 1.4, 3, nil)
        (s.character.characterId, s.character.pose, s.character.heightScale) = ("Female_Adult_01", "seated", 1.1)
        var l = LightInstance(fixtureId: "f", name: "Key", position: [1, 2, 3], cctK: 3200, beamDegOverride: 20, candelaOverride: 100,
                              stand: .comboStand, castsShadows: false)
        (l.modifierIds, l.gelIds, l.standId, l.boomArmM) = (["softbox"], ["lee-201"], "combo-1", 1.2)
        s.lights = [l]
        s.orbit.ortho = true
        (s.falseColor, s.bounce) = (true, false)
        let prop = PropInstance(asset: "file:/tmp/set.glb", position: [1, 0, 1], yawDeg: 30, scale: 0.01)
        s.props = [prop, PropInstance(asset: "chair", position: [0, 0, 1])]
        (s.hidden, s.names, s.location) = ([Selection.prop(prop.id).key], [Selection.camera.key: "A cam"], "dining-living")
        s.slate = Slate(production: "P", scene: "12", shot: "A", take: "3", notes: "dusk")
        s.grip = [GripInstance(modifierId: "poly-4x4", position: [2, 1, 0], yawDeg: 10, tiltDeg: 5, sizeM: [1.2, 1.2])]
        s.recordKey(.camera, at: 0)
        s.camera.position.x += 1
        s.recordKey(.camera, at: 2)
        s.recordKey(.character, at: 1)
        s.animation?.camera[0].ease = .linear
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    }

    /// A damaged or hand-edited file must not crash the plan, the slate or the bounce solver.
    @Test func hostileNumbersAreClamped() throws {
        var s = SceneFile.defaultScene(Catalog())
        s.lights = [LightInstance(fixtureId: "f", name: "Key", position: [1, 2, 3], dimmer: 50, cctK: 1e300, candelaOverride: 1e300)]
        (s.room.width, s.room.depth, s.room.height) = (1e300, -4, 0)
        s.camera.focalMm = 1e300
        let back = try SceneFile.decode(SceneFile.encode(s))
        #expect(back.room.width == 50 && back.room.depth == 1 && back.room.height == 1)
        #expect(back.lights[0].dimmer == 1 && back.lights[0].cctK == 40000 && back.lights[0].candelaOverride == 1e8)
        #expect(back.camera.focalMm == 2000)
        _ = Radiosity.patches(room: back.room)
        _ = FloorPlan(back, Catalog())
        _ = SlateInfo(back, Catalog())
    }

    @Test func v1WithOptionalKeysRemovedDecodes() throws {
        var scene = SceneFile.defaultScene(Catalog())
        scene.lights = [LightInstance(fixtureId: "f", name: "Key", position: SIMD3(1, 2, 3), cctK: 3200, candelaOverride: 5000)]
        var obj = try #require(JSONSerialization.jsonObject(with: SceneFile.encode(scene)) as? [String: Any])
        for key in ["falseColor", "orbit", "character", "room", "schemaVersion"] { obj[key] = nil }
        var camera = try #require(obj["camera"] as? [String: Any])
        camera["frameLineAspect"] = nil
        obj["camera"] = camera
        var lights = try #require(obj["lights"] as? [[String: Any]])
        for key in ["cctK", "beamDegOverride", "candelaOverride"] { lights[0][key] = nil }
        obj["lights"] = lights

        let decoded = try SceneFile.decode(JSONSerialization.data(withJSONObject: obj))
        #expect(decoded.schemaVersion == 1)
        #expect(decoded.falseColor == false)
        #expect(decoded.camera.frameLineAspect == nil)
        #expect(decoded.lights.count == 1)
        #expect(decoded.lights[0].cctK == nil)
        #expect(decoded.lights[0].candelaOverride == nil)
    }

    @Test func defaultSceneHandlesNullBaseIso() {
        let body = CameraBody(id: "c", brand: "B", model: "M",
                              modes: [SensorMode(name: "m", widthMm: 36, heightMm: 24)], unusableModes: [], baseIso: nil)
        let lens = LensSeries(id: "l", name: "L", focalsMm: [35], tStop: 2, status: "generic")
        let scene = SceneFile.defaultScene(Catalog(cameras: [body], lenses: [lens]))
        #expect(scene.camera.iso == 800)
        #expect(scene.camera.sensorMode == "m")
    }
}

@Suite struct ColorimetryCheckTests {
    static func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    // Check 7
    @Test func warmHasMoreRedThanBlueAndUnitLuminance() {
        let warm = Colorimetry.rgb(cctK: 3200)
        let cool = Colorimetry.rgb(cctK: 5600)
        #expect(warm.x / warm.z > cool.x / cool.z)
        #expect(near(Self.luminance(warm), 1, 0.01))
        #expect(near(Self.luminance(cool), 1, 0.01))
    }
}

@Suite struct ViewMathCheckTests {
    static let size = CGSize(width: 1920, height: 1080)

    @Test func orbitTargetProjectsToCentre() throws {
        let o = OrbitState()
        let (view, proj) = ViewMath.orbit(o, aspect: 16.0 / 9.0)
        let p = try #require(ViewMath.project(o.target, view: view, proj: proj, size: Self.size))
        #expect(near(Double(p.x), 960, 0.5))
        #expect(near(Double(p.y), 540, 0.5))
    }

    @Test func cameraLookingAlongSharedForwardProjectsToCentre() throws {
        let rig = CameraRig(bodyId: "", sensorMode: "", lensId: "", position: SIMD3(0, 1.6, 3.5), yawDeg: 30, pitchDeg: 10)
        let sensor = SensorMode(name: "s", widthMm: 36, heightMm: 24)
        let (view, proj) = ViewMath.camera(rig, sensor: sensor, aspect: 16.0 / 9.0)
        let fwd = ViewMath.forward(yawDeg: rig.yawDeg, tiltDeg: rig.pitchDeg)
        let p = try #require(ViewMath.project(rig.position + 5 * fwd, view: view, proj: proj, size: Self.size))
        #expect(near(Double(p.x), 960, 0.5))
        #expect(near(Double(p.y), 540, 0.5))
    }
}

@Test func undoHistorySteps() {
    var h = UndoHistory()
    let a = SceneFile.defaultScene(Catalog())
    var b = a; b.camera.iso = 1600
    var c = b; c.camera.iso = 3200
    var view = a; view.falseColor = true
    h.record(a, view, at: 0)
    #expect(h.undo.isEmpty)          // view state is not an edit
    h.record(a, b, at: 1)
    h.record(b, c, at: 1.1)          // coalesced with the edit above
    #expect(h.undo.count == 1)
    #expect(h.undo(from: c) == a)
    #expect(h.redo(from: a) == c)
    #expect(h.redo(from: c) == nil)
}

@Test func scrubStepsAndOneUndoPerDrag() {
    #expect(Scrub.value(1, points: 8, step: 0.5, range: 0...10) == 2)
    #expect(Scrub.value(1, points: 8, step: 0.5, range: 0...10, fine: true) == 1.1)
    #expect(Scrub.value(1, points: 8, step: 0.5, range: 0...10, coarse: true) == 10)
    var h = UndoHistory()
    let a = SceneFile.defaultScene(Catalog())
    var b = a; b.camera.position.x = 1
    var c = b; c.camera.position.x = 2
    h.hold(true)
    h.record(a, b, at: 0)
    h.record(b, c, at: 5)
    h.hold(false)
    #expect(h.undo == [a])
}

@Suite struct DesqueezeTests {
    static let data = URL(filePath: #filePath).appending(path: "../../../../data").standardized

    @Test func namesStateFocalsAndStopsOrNothing() {
        #expect(LensName.parse("Remus 1.5x (45/65/85/100mm)").focalsMm == [45, 65, 85, 100])
        #expect(LensName.parse("Remus 35mm T1.6 1.5x") == (focalsMm: [35], tStop: 1.6))
        #expect(LensName.parse("1.8x FF (50mm T2.1, 85mm T2.8)") == (focalsMm: [50, 85], tStop: 2.1))
        #expect(LensName.parse("Jupiter 28-85mm T3.2 FF zoom") == (focalsMm: [28, 35, 50, 85], tStop: 3.2))
        #expect(LensName.parse("Premista zooms (19-45, 28-100, 80-250)").focalsMm?.last == 250)
        for name in ["Type EZ-1 / EZ-2 (FF rear group)", "Optimo Ultra 12x (S35 config)", "Hawk V-Lite Vintage74 2x", "S4/i"] {
            #expect(LensName.parse(name) == (focalsMm: nil, tStop: nil), "\(name)")
        }
    }

    @Test func squeezeWidensThePictureAndCoverageWarns() {
        let c = Catalog.load(dataDir: Self.data)
        var rig = CameraRig(bodyId: "arri-alexa-mini-lf", sensorMode: "4.5K LF 3:2 Open Gate", lensId: "cooke-anamorphic-i-s35")
        #expect(c.sensor(rig).widthMm == 36.7)
        #expect(c.imageSensor(rig).widthMm == 73.4)
        let tanSqueezed = tan(Optics.horizontalFOVDeg(focalMm: 50, sensorWidthMm: c.imageSensor(rig).widthMm) * .pi / 360)
        #expect(abs(tanSqueezed - 2 * 36.7 / 100) < 1e-12)
        #expect(c.coverageWarning(rig) != nil)            // 31.1 mm circle, 44.7 mm diagonal
        rig.lensId = "arri-signature-prime"               // 46.3 mm
        #expect(c.coverageWarning(rig) == nil)
        rig.lensId = LensSeries.generic.id
        #expect(c.coverageWarning(rig) == nil)
        #expect(c.imageSensor(rig).widthMm == 36.7)
    }

    @Test func oldCameraAndLensIdsStillResolve() throws {
        let c = Catalog.load(dataDir: Self.data)
        for (old, new) in LegacyCameras.table {
            let body = try #require(c.cameras.first { $0.id == new.id }, "\(old)")
            for mode in new.modes.values { #expect(body.modes.contains { $0.name == mode }, "\(old) \(mode)") }
        }
        var scene = SceneFile.defaultScene(c)
        (scene.camera.bodyId, scene.camera.sensorMode, scene.camera.lensId) = ("arri-alexa-35", "4.6K 16:9", "generic-prime-t2")
        let back = try SceneFile.decode(SceneFile.encode(scene))
        #expect(back.camera.bodyId == "arri-alexa35")
        #expect(c.sensor(back.camera).name == "4.6K 16:9")
        #expect(c.lens(back.camera) != nil)
    }
}

/// Written by the phase 1 app. Later keys are Optional and must stay absent while nil.
@Test func v1Golden() throws {
    let golden = """
    {
      "camera" : {
        "bodyId" : "arri-alexa35",
        "focalMm" : 50,
        "focusM" : 2.6,
        "fps" : 24,
        "frameLineAspect" : 2.39,
        "iso" : 800,
        "lensId" : "generic-prime-t2",
        "pitchDeg" : -2.8624052261117505,
        "position" : [
          0,
          1.55,
          2.1
        ],
        "rollDeg" : 0,
        "sensorMode" : "4.6K 16:9",
        "shutterAngleDeg" : 180,
        "tStop" : 2.8,
        "yawDeg" : 0
      },
      "character" : {
        "albedo" : 0.35,
        "heightM" : 1.75,
        "position" : [
          0,
          0,
          -0.5
        ],
        "yawDeg" : 0
      },
      "falseColor" : false,
      "lights" : [
        {
          "castsShadows" : true,
          "dimmer" : 0.006,
          "fixtureId" : "aputure-nova-ii-1x1",
          "id" : "F35602EC-361A-47A3-9E55-7E8FBC4A7660",
          "name" : "Key",
          "position" : [
            -1.3,
            2.1,
            0.7
          ],
          "stand" : "cStand",
          "tiltDeg" : -14.953139317842355,
          "yawDeg" : 47.290610042638534
        },
        {
          "castsShadows" : true,
          "dimmer" : 0.07,
          "fixtureId" : "aputure-storm-400x",
          "id" : "47686BD3-589B-477A-935E-D57D30A37FA4",
          "name" : "Back",
          "position" : [
            1.4,
            2.5,
            -2
          ],
          "stand" : "cStand",
          "tiltDeg" : -23.0366763341492,
          "yawDeg" : -136.97493401088198
        }
      ],
      "orbit" : {
        "azimuthDeg" : 35,
        "distanceM" : 11,
        "elevationDeg" : 30,
        "target" : [
          0,
          1,
          0
        ]
      },
      "room" : {
        "ceilingAlbedo" : 0.8,
        "depth" : 5,
        "floorAlbedo" : 0.3,
        "hasCeiling" : false,
        "height" : 3,
        "wallAlbedo" : 0.6,
        "width" : 6
      },
      "schemaVersion" : 1
    }
    """
    let scene = try SceneFile.decode(Data(golden.utf8))
    #expect(scene.props == nil && scene.location == nil && scene.room.windows == nil)
    let again = String(decoding: SceneFile.encode(scene), as: UTF8.self)
    for (a, b) in zip(again.split(separator: "\n"), golden.split(separator: "\n")) where a != b { print("golden differs: \(a) | \(b)") }
    #expect(again == golden)
}

@Suite struct LensCharacterTests {
    @Test func anamorphicFOVAndGenericLens() {
        #expect(abs(Optics.horizontalFOVDeg(focalMm: 50, sensorWidthMm: 24.9, squeeze: 2) - 52.95) <= 0.01)
        let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized
        let c = Catalog.load(dataDir: data)
        let a = c.lenses.first { $0.id == "generic-anamorphic-2x" }
        #expect(a?.squeeze == 2 && a?.focalsMm == [40, 50, 75, 100] && a?.tStop == 2.8 && a?.status == "generic")
        #expect(c.lenses.first == LensSeries.generic && c.lenses.filter { $0.id == LensSeries.generic.id }.count == 1)
    }

    @Test func focalLengthsAndStopsFromTheDatabase() throws {
        let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized
        let c = Catalog.load(dataDir: data)
        let s4 = try #require(c.lenses.first { $0.id == "cooke-s4i" })
        #expect(s4.focalsMm.first == 12 && s4.focalsMm.last == 300 && !s4.focalsAssumed && !s4.tStopAssumed)
        #expect(s4.widest(atMm: 50) == 2 && s4.widest(atMm: 300) == 2.8 && s4.tStop == 2)
    }
}

@Test func keyFillRatioIsKeyPlusFillOverFill() {
    #expect(Exposure.keyFillRatio(total: 400, key: 300) == 4)
    #expect(Exposure.keyFillRatio(total: 400, key: 0) == nil)
    #expect(Exposure.keyFillRatio(total: 400, key: 400) == nil)
}

@Suite struct SceneRobustnessTests {
    @Test func wildCameraCharacterOrbitLightValuesAreClamped() throws {
        var d = SceneDocument(camera: CameraRig(bodyId: "x", sensorMode: "y", lensId: "z"))
        d.camera.focusM = 0; d.camera.tStop = 0; d.camera.fps = 0; d.camera.iso = -5; d.camera.shutterAngleDeg = 9999
        d.camera.pitchDeg = 500; d.camera.position = [1e12, 0, 0]; d.camera.frameLineAspect = 0
        d.character.heightM = 0; d.character.albedo = 7; d.orbit.distanceM = 0; d.orbit.elevationDeg = 400
        d.room.wallAlbedo = 3
        var l = LightInstance(fixtureId: "a", name: "L", position: [0, 1, 0]); l.yawDeg = 1e9; l.position.x = 5e8
        d.lights = [l]
        let out = try SceneFile.decode(SceneFile.encode(d))
        #expect(out.camera.focusM >= 0.05 && out.camera.tStop >= 0.1 && out.camera.fps >= 1 && out.camera.iso >= 1)
        #expect(out.camera.shutterAngleDeg <= 360 && out.camera.pitchDeg == 90 && out.camera.position.x == 1000)
        #expect(out.camera.frameLineAspect == nil && out.character.heightM >= 0.3 && out.character.albedo == 1)
        #expect(out.orbit.distanceM >= 0.1 && out.orbit.elevationDeg == 90 && out.room.wallAlbedo == 1)
        #expect(abs(out.lights[0].yawDeg) <= 3600 && out.lights[0].position.x == 1000)
        // sane values pass through unchanged
        let ok = SceneFile.defaultScene(Catalog())
        #expect(try SceneFile.decode(SceneFile.encode(ok)) == ok)
    }
}
