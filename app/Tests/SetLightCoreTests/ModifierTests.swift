import Foundation
import simd
import Testing
@testable import SetLightCore

@Suite struct ModifierTests {
    static let data = URL(filePath: #filePath).appending(path: "../../../../data").standardized
    static let catalog = Catalog.load(dataDir: data)

    private func fixture(_ id: String) throws -> FixtureSpec { try #require(Self.catalog.fixtures.first { $0.id == id }) }
    private func resolve(_ f: FixtureSpec, mods: [String]? = nil, gels: [String]? = nil, cct: Double? = nil) -> Photometry.Resolved {
        var l = LightInstance(fixtureId: f.id, name: "t", position: .zero, cctK: cct)
        (l.modifierIds, l.gelIds) = (mods, gels)
        return Photometry.resolve(f, l, Self.catalog.modifiers)
    }

    @Test func everyEntryLoads() {
        #expect(Self.catalog.modifiers.count == 665)
        #expect(!Self.catalog.issues.contains { $0.file == "modifiers.json" })
        #expect(Set(Self.catalog.modifiers.map(\.id)).count == 665)
    }

    @Test func datasheetRowsWin() throws {
        let halo = try fixture("amaran-halo-600x")
        let dome = resolve(halo, mods: ["light-dome-90"])
        #expect(dome.candela == 30300 && dome.kind == .panel && dome.panelSizeM == SIMD2(0.9, 0.9))
        if case .datasheet = dome.basis {} else { Issue.record("not DATASHEET: \(dome.basis)") }
        #expect(resolve(halo).candela == 32500)
        let mat = try fixture("aputure-infinimat-1x2")
        let airbag = resolve(mat, mods: ["aputure-airbag-1-stop"])
        #expect(airbag.candela == 2426)
        if case .datasheet = airbag.basis {} else { Issue.record("not DATASHEET") }
    }

    @Test func derivedSoftboxAndGrid() {
        let spot = FixtureSpec(id: "s", brand: "T", model: "S", kind: "spot",
                               photometry: [PhotometryPoint(lux: 10000, distanceM: 1, beamDeg: 40)], mount: "Bowens")
        #expect(abs(Photometry.spotFlux(candela: 10000, beamDeg: 40) / 5354.9 - 1) < 0.005)
        let box = resolve(spot, mods: ["softbox-generic-60x90"])
        #expect(abs(box.candela / 852.3 - 1) < 0.01 && box.kind == .panel && box.panelSizeM == SIMD2(0.6, 0.9))
        if case .assumed = box.basis {} else { Issue.record("not ASSUMED") }
        let both = resolve(spot, mods: ["softbox-generic-60x90", "grid-40"])
        #expect(abs(both.exponent - 11.14) < 0.01 && both.steps.count == 2)
        #expect(abs(pow(cos(20 * Double.pi / 180), both.exponent) - 0.5) < 0.005)
        #expect(abs(both.candela - box.candela * 0.9) < 1e-9)
    }

    @Test func gels() throws {
        let spot = FixtureSpec(id: "s", brand: "T", model: "S", kind: "spot", photometry: [PhotometryPoint(lux: 1000, distanceM: 1, beamDeg: 40)])
        let cto = resolve(spot, gels: ["lee-204"], cct: 5600)
        #expect(abs(cto.cctK - 2965) <= 1)
        #expect(cto.candela == 1000 * 0.554)
        // LEE's 3200 -> 5700 K is 1e6/5700 - 1e6/3200 = -137.06 mired; rounded to -137.1 it gave 5701.3 K
        #expect(abs(resolve(spot, gels: ["lee-201"], cct: 3200).cctK - 5700) <= 1)
    }

    @Test func compatibility() throws {
        let dome = try #require(Self.catalog.modifier("light-dome-90"))
        let bulb = FixtureSpec(id: "b", brand: "T", model: "B", kind: "bulb", mount: "E26/E27")
        #expect(!dome.fits(bulb))
        #expect(dome.fits(try fixture("amaran-halo-600x")))
        // nothing is offered as simulated without a number behind it
        for m in Self.catalog.modifiers where m.isForLight && m.type == "softbox" && m.transmission == nil {
            if case .derived = m.support(bulb) { Issue.record("\(m.id) derived without transmission") }
        }
    }

    @Test func netsAndSilks() throws {
        for m in Self.catalog.modifiers where m.category == "net" && m.faceM != nil && !m.id.hasSuffix("-mse-6x6") && m.confidence != "third_party" {
            let t = m.id.contains("single") ? 0.707 : 0.5
            #expect(m.gripEffect == .net(t) && m.confidence == "assumed", "\(m.id)")
        }
        // Matthews scrims: transmission 2^-stops from the printed light loss, third_party
        for (id, t) in [("net-single-mse-6x6", 0.5), ("net-double-mse-6x6", 0.5)] {
            let m = try #require(Self.catalog.modifier(id))
            #expect(m.gripEffect == .net(t) && m.confidence == "third_party", "\(id)")
        }
        // Rosco Cinegel: printed percent at 3 ft, datasheet
        let rolux = try #require(Self.catalog.modifier("frame-6x6-rosco-3000"))
        #expect(rolux.gripEffect == .frame(0.24) && rolux.confidence == "datasheet")
        for m in Self.catalog.modifiers where m.category == "silk" {
            #expect(m.gripEffect == .frame(0.36) && m.confidence == "assumed" && m.note?.contains("ASSUMED") == true, "\(m.id)")
        }
        // an empty frame has no fabric to simulate
        for m in Self.catalog.modifiers where m.category == "frame_size" {
            if case .inert = m.gripEffect {} else { Issue.record("\(m.id)") }
        }
    }

    @Test func assumedBoardsBoxesAndGrids() throws {
        for (id, rho) in [("ultrabounce-4x4", 0.8), ("muslin-unbleached-4x4", 0.5), ("griff-4x4", 0.8)] {
            #expect(Self.catalog.modifier(id)?.gripEffect == .board(rho))
        }
        if case .inert = try #require(Self.catalog.modifier("mirror-board-4x4")).gripEffect {} else { Issue.record("specular board simulated") }

        let spot = FixtureSpec(id: "s", brand: "T", model: "S", kind: "spot",
                               photometry: [PhotometryPoint(lux: 10000, distanceM: 1, beamDeg: 40)], mount: "Bowens")
        let box = resolve(spot, mods: ["nanlite-sb-o-rp120-octa"])
        #expect(box.kind == .panel && box.panelSizeM == SIMD2(1.2, 1.2))
        #expect(abs(box.candela - 0.5 * Photometry.spotFlux(candela: 10000, beamDeg: 40) / .pi) < 1e-9)
        if case .assumed = box.basis {} else { Issue.record("not ASSUMED") }
        var grid = try #require(Self.catalog.modifier("aputure-30-grid"))
        grid.datasheetNames = []
        let l = { var l = LightInstance(fixtureId: "s", name: "t", position: .zero); l.modifierIds = [grid.id]; return l }()
        let gridded = Photometry.resolve(spot, l, [grid])
        #expect(gridded.candela == 9000 && abs(pow(cos(15 * Double.pi / 180), gridded.exponent) - 0.5) < 1e-9)
        // a value added by assumption says so
        for m in Self.catalog.modifiers where m.note?.contains("ASSUMED") == true { #expect(m.confidence == "assumed", "\(m.id)") }
        // no face size, no angle: still not simulated
        for id in ["aputure-light-dome-mini-iii", "aputure-grid-light-dome-se", "umbrella-silver-bounce-32", "godox-cs-65t"] {
            let m = try #require(Self.catalog.modifier(id))
            if case .notSimulated = m.support(spot) {} else { Issue.record("\(id) simulated") }
        }
    }

    @Test func savesStayCompatible() throws {
        var s = SceneFile.defaultScene(Self.catalog)
        #expect(!String(decoding: SceneFile.encode(s), as: UTF8.self).contains("grip"))
        let board = try #require(Self.catalog.modifier("poly-4x4"))
        let added = s.addGrip(board, at: [1, 0, 1], facing: [0, 1.6, 0])
        let id = try #require(added)
        let grid = try #require(Self.catalog.modifier("grid-40")), box = try #require(Self.catalog.modifier("softbox-generic-60x90"))
        s.lights[0].toggle(grid, in: Self.catalog)
        s.lights[0].toggle(box, in: Self.catalog)
        #expect(s.lights[0].modifierIds == ["softbox-generic-60x90", "grid-40"])
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
        let duplicated = s.duplicateGrip(id)
        let copy = try #require(duplicated)
        s.deleteGrip(id)
        s.deleteGrip(copy)
        #expect(s.grip == nil)
    }

    @Test func gripsOnThePlanAndInTheScene() throws {
        var s = SceneFile.defaultScene(Self.catalog)
        let flag = try #require(Self.catalog.modifier("flag-48x48"))
        let added = s.addGrip(flag, at: [1, 0, 1], facing: [0, 1.6, 0])
        let id = try #require(added)
        #expect(PlanWriters.svg(FloorPlan(s, Self.catalog)).contains("grip-\(id.uuidString)"))
        #expect(Picking.bounds(.grip(id), s, Self.catalog) != nil)
        s.lights[0].gelIds = ["lee-204"]
        #expect(FloorPlan(s, Self.catalog).rows[0].modifiers.contains("204"))
        #expect(s.shadowOverflow(Self.catalog) == 0)
    }
}

@Test func blackSolidTakesAwayBounce() {
    let patch = Radiosity.Patch(center: [2, 1, 0], normal: [-1, 0, 0], du: [0, 0, 1], dv: [0, 1, 0], rho: 0.5)
    let flag = Radiosity.Blocker(centre: [1, 1, 0], du: [0, 0, 2], dv: [0, 2, 0], pass: 0)
    let open = Radiosity.gather(p: [0, 1, 0], n: [1, 0, 0], patches: [patch], M: [.one])
    #expect(open.x > 0)
    #expect(Radiosity.gather(p: [0, 1, 0], n: [1, 0, 0], patches: [patch], M: [.one], blockers: [flag]).x == 0)
    // beside the line of sight it changes nothing
    var aside = flag; aside.centre = [1, 5, 0]
    #expect(Radiosity.gather(p: [0, 1, 0], n: [1, 0, 0], patches: [patch], M: [.one], blockers: [aside]) == open)
}

@Test func flagPansAboutItsStand() {
    var g = GripInstance(modifierId: "x", position: [0, 1.4, 0], yawDeg: 0, sizeM: [1, 1])
    let hinge = g.hinge
    g.turn(to: 90)
    #expect(simd_length(g.hinge - hinge) < 1e-9)
    #expect(simd_length(g.position - [0, 1.4, 0]) > 0.5)
}

@Test func gradeWheelRoundTrips() {
    for wheel in [GradeWheel(ratio: false, reach: 0.2), GradeWheel(ratio: true, reach: 1)] {
        let puck = SIMD2(0.3, -0.5), rgb = wheel.rgb(puck: puck, master: 1.2)
        let back = wheel.split(rgb)
        #expect(simd_length(back.puck - puck) < 1e-9 && abs(back.master - 1.2) < 1e-9)
    }
    // red at 0° raises red over the others
    let red = GradeWheel(ratio: false, reach: 0.2).rgb(puck: [1, 0], master: 0)
    #expect(red[0] > 0 && red[1] < 0 && red[2] < 0)
}

@Test func camerasKeepTheirLettersAndSurviveSaving() throws {
    var s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l"))
    s.addCamera()
    s.camera.focalMm = 85
    s.selectCamera(0)
    #expect(s.cameraCount == 2 && s.activeCamera == 0 && s.camera.focalMm == 35)
    let back = try SceneFile.decode(JSONEncoder().encode(s))
    #expect(back.otherCameras?.first?.focalMm == 85)
    s.selectCamera(1)
    #expect(s.camera.focalMm == 85)
    s.removeCamera()
    #expect(s.cameraCount == 1 && s.camera.focalMm == 35 && s.otherCameras == nil)
}

@Test func keysSlideAndWalkersStep() {
    var s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l"))
    s.recordKey(.character, at: 0)
    s.character.position.x = 2
    s.recordKey(.character, at: 2)
    #expect(s.sample(at: 0.05).character.step == 1)
    #expect(s.sample(at: 2).character.step == nil)
    #expect(s.moveKeys(camera: false, from: 2, to: 3) == 3)
    #expect(s.animation?.character.map(\.t) == [0, 3])
    #expect(s.moveKeys(camera: false, from: 3, to: 0) == 3)   // would land on another key
}

@Test func eachCameraHasItsOwnKeys() {
    var s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l"))
    s.recordKey(.camera, at: 0)
    s.addCamera()
    #expect(s.cameraKeys.isEmpty)
    s.camera.focusM = 9
    s.recordKey(.camera, at: 0)
    s.selectCamera(0)
    #expect(s.cameraKeys.count == 1 && s.sample(at: 0).camera.focusM == 3.5)
    s.selectCamera(1)
    #expect(s.sample(at: 0).camera.focusM == 9)
    s.removeCamera()
    #expect(s.cameraKeys.count == 1 && s.animation?.camera.count == 1)
}

@Test func focusSplitsTwoSubjects() throws {
    let s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l", position: [0, 1.5, 0]))
    let d = try #require(s.focusDistance(for: [[0, 1.5, -2], [0, 1.5, -6]]))
    #expect(abs(d - 3) < 1e-6)
    #expect(s.focusDistance(for: [[0, 1.5, 2]]) == nil)
}

@Test func characterSpecSurvivesSaving() throws {
    var s = CharacterSpec(); s.face["chin"] = -0.5
    #expect(try JSONDecoder().decode(CharacterSpec.self, from: JSONEncoder().encode(s)) == s)
    #expect(Set(s.face.keys) == Set(CharacterSpec.faceKeys.map(\.key)))
}

@Test func shotListHasEveryShotAndCamera() {
    var s = SceneDocument(camera: CameraRig(bodyId: "b", sensorMode: "m", lensId: "l"))
    s.addCamera()
    s.duplicateShot()
    let csv = ShotList.csv(s, Catalog())
    #expect(csv.components(separatedBy: "\r\n").count == 6)   // header, 2 shots x 2 cameras, trailing newline
}

/// Roll turns the cloth, not its stand; opening a floppy keeps the edge it hangs from; scenes without either still load.
@Test func rollFloppyAndDoors() throws {
    var g = GripInstance(modifierId: "flag-24x72", position: [0, 2, 0], yawDeg: 30, tiltDeg: 10, sizeM: [0.6, 1.8])
    let stand = g.level
    g.rollDeg = 90
    #expect(simd_length(g.level - stand) < 1e-9 && abs(simd_dot(g.basis.u, stand)) < 1e-9)
    #expect(simd_length(simd_cross(g.basis.u, g.basis.v) - simd_cross(stand, simd_cross(stand, g.basis.normal))) < 1e-9)
    let old = Data(#"{"id":"\#(g.id.uuidString)","modifierId":"flag-24x72","position":[0,2,0],"yawDeg":0,"tiltDeg":0,"sizeM":[0.6,1.8]}"#.utf8)
    #expect(try JSONDecoder().decode(GripInstance.self, from: old).rollDeg == nil)

    let c = Catalog.load(dataDir: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized)
    let floppy = try #require(c.modifier("floppy-mse-48x48"))
    var f = GripInstance(modifierId: floppy.id, position: [0, 2, 0], sizeM: floppy.faceM ?? [])
    let closed = f, top = f.position.y + f.size.y / 2
    f.setOpen(true, floppy)
    #expect(f.isOpen(floppy) && f.size.y == 2 * closed.size.y && abs(f.position.y + f.size.y / 2 - top) < 1e-9)
    f.setOpen(false, floppy)
    #expect(f == closed)
}

/// Diffusion clipped to a light never makes it brighter in the middle, nor its shadows harder; green gels tint and dim.
@Test func gelsOnTheLight() throws {
    let c = Catalog.load(dataDir: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized)
    func light(_ gels: [String]) throws -> RenderLight {
        var s = SceneFile.defaultScene(c)
        s.lights = [LightInstance(fixtureId: "amaran-halo-600x", name: "k", position: [0, 2, 0])]
        s.lights[0].gelIds = gels
        return try #require(Photometry.renderLights(s, c).first { $0.id == s.lights[0].id })
    }
    let bare = try light([]), soft = try light(["lee-216"]), green = try light(["lee-244"])
    #expect(soft.candela < bare.candela && soft.sourceSize >= bare.sourceSize)
    #expect(green.candela < bare.candela && green.rgb.y / green.rgb.x > bare.rgb.y / bare.rgb.x)
}
