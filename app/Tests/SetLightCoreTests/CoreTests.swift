import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct CoreTests {
    @Test func cameraDropsModesWithoutSensorSize() throws {
        let json = #"{"id":"x","brand":"b","model":"m","base_iso":null,"modes":[{"name":"ok","sensor_w_mm":36,"sensor_h_mm":24,"px_w":null},{"name":"bad","sensor_w_mm":null,"sensor_h_mm":24}]}"#
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let body = try d.decode(CameraBody.self, from: Data(json.utf8))
        #expect(body.modes.map(\.widthMm) == [36])
        #expect(body.unusableModes == ["bad"])
    }

    @Test func realDataDecodes() throws {
        let data = URL(filePath: #filePath).appending(path: "../../../../data").standardized
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        func load<T: Decodable>(_ p: String) throws -> [T] {
            try d.decode([T].self, from: Data(contentsOf: data.appending(path: p)))
        }
        let cameras: [CameraBody] = try load("cameras.json")
        #expect(!cameras.isEmpty)
        for f in ["aputure", "godox", "nanlux"] {
            let fixtures: [FixtureSpec] = try load("fixtures/\(f).json")
            #expect(!fixtures.isEmpty)
        }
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
    try Data(cameras.utf8).write(to: dir.appending(path: "cameras.json"))
    try Data(lenses.utf8).write(to: dir.appending(path: "lenses.json"))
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
        let cams = #"[{"id":"c1","brand":"B","model":"M","modes":[{"name":"x","sensor_w_mm":null,"sensor_h_mm":null}]}]"#
        let dir = try tempDataDir(cameras: cams, fixtures: ["f.json": "[]"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let catalog = Catalog.load(dataDir: dir)
        #expect(catalog.cameras.isEmpty)
        #expect(catalog.issues.count == 1)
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
