import Foundation
import simd
import Testing
@testable import SetLightCore

@Suite struct GeometryTests {
    static let sensor = SensorMode(name: "test", widthMm: 36.7, heightMm: 20.6)
    static let catalog = Catalog(
        fixtures: [
            FixtureSpec(id: "spot", brand: "T", model: "Spot", kind: "fresnel spot",
                        photometry: [PhotometryPoint(lux: 3000, distanceM: 3, beamDeg: 30)]),
            FixtureSpec(id: "panel", brand: "T", model: "Panel", kind: "LED panel", sizeMm: [600, nil, nil]),
        ],
        cameras: [CameraBody(id: "body", brand: "T", model: "Cam", modes: [sensor], unusableModes: [])])

    static func scene() -> SceneDocument {
        var s = SceneDocument(camera: CameraRig(bodyId: "body", sensorMode: "test", lensId: "l", focalMm: 35, focusM: 3.5))
        s.room = Room(hasCeiling: true)
        s.lights = [
            LightInstance(fixtureId: "spot", name: "key", position: SIMD3(2, 2.4, 1), stand: .cStand),
            LightInstance(fixtureId: "panel", name: "fill", position: SIMD3(-2, 1.2, 0.5), stand: .comboStand),
            LightInstance(fixtureId: "spot", name: "none", position: SIMD3(0, 3.5, -2), stand: .none),
        ]
        return s
    }

    // Check 1: stand top = head height +/- 1 mm.
    @Test func standTopMatchesHeadHeight() {
        for h in [0.5, 2.0, 3.5] {
            for kind in [StandKind.cStand, .comboStand] {
                let top = SceneMeshes.standMesh(kind, headHeightM: h).positions.map { $0.y }.max() ?? .nan
                #expect(abs(Double(top) - h) < 0.001, "kind \(kind) height \(h) top \(top)")
            }
        }
    }

    private static let stands = Catalog.load(dataDir: URL(filePath: #filePath).appending(path: "../../../../data").standardized).stands

    @Test func standsFollowTheData() throws {
        #expect(Self.stands.count == 8)
        for s in Self.stands where !s.isBoom {
            let kind: StandKind = s.kind == "combo" ? .comboStand : .cStand
            for h in [0.5, 2.0, 3.5, 4.0] {
                let p = SceneMeshes.standMesh(kind, headHeightM: h, spec: s).positions
                #expect(abs(Double(p.map(\.y).max()!) - s.height(h)) < 0.001, "\(s.id) \(h)")
                // leg tips lie on the footprint circle (rod radius aside)
                let reach = p.map { (Double($0.x * $0.x + $0.z * $0.z)).squareRoot() }.max()!
                #expect(abs(2 * reach - s.footprint) < 0.035, "\(s.id) footprint \(2 * reach)")
            }
        }
        let c33 = try #require(Self.stands.first { $0.id == "avenger-a2033f" })
        #expect(c33.outOfRange(4) && c33.height(4) == 3.28 && !c33.outOfRange(2))
    }

    @Test func boomReachesBackFromTheHead() throws {
        #expect(simd_distance(SceneMeshes.boomRiser(head: [0, 2.5, 0], yawDeg: 0, arm: 1), [0, 2.5, 1]) < 0.001)
        let boom = try #require(Self.stands.first { $0.isBoom })
        let z = SceneMeshes.boomMesh(boom, head: [0, 2.5, 0], yawDeg: 0, arm: 1).positions.map(\.z)
        #expect(z.max()! > 1.4 && z.min()! > -0.1)
    }

    @Test func lightHeightIsHeldToTheStandsRange() {
        var c = Catalog()
        c.stands = Self.stands
        var l = LightInstance(fixtureId: "x", name: "x", position: [0, 9, 0])   // unknown fixture: a yoked COB
        l.standId = "avenger-a2033f"
        let drop = -Double(FixtureShape.standPoint(nil, tiltDeg: 0).y)
        c.clampToStand(&l)
        #expect(abs(l.position.y - (3.28 + drop)) < 1e-6)
        l.position.y = 0.1; c.clampToStand(&l)
        #expect(abs(l.position.y - (1.34 + drop)) < 1e-6)
        l.stand = .none; l.position.y = 9; c.clampToStand(&l)
        #expect(l.position.y == 9)
    }

    @Test func overloadNeedsBothNumbersAndAnExcess() throws {
        let baby = try #require(Self.stands.first { $0.kind == "baby" })
        #expect(baby.overload(5.15) == "Too heavy: 5.2 kg on a stand rated 4.0 kg" || baby.overload(5.15) == "Too heavy: 5.1 kg on a stand rated 4.0 kg")
        #expect(baby.overload(3.95) == nil && baby.overload(nil) == nil)
    }

    @Test func oldComboFileDrawsACombo() throws {
        var c = Catalog()
        c.stands = Self.stands
        let l = LightInstance(fixtureId: "x", name: "x", position: [0, 2, 0], stand: .comboStand)
        #expect(c.stand(for: l)?.kind == "combo")
        let t = Date()
        _ = SceneMeshes.build(light: l, c)
        #expect(Date().timeIntervalSince(t) < 0.05)
        _ = SceneMeshes.standMesh(.cStand, headHeightM: 2, spec: c.stands.first)
    }

    // Check 2: mannequin bounding box height = heightM +/- 1%.
    @Test func mannequinHeightMatches() {
        for h in [1.75, 1.5] {
            let ys = SceneMeshes.mannequinMesh(Mannequin(heightM: h)).positions.map { $0.y }
            let span = Double((ys.max() ?? 0) - (ys.min() ?? 0))
            #expect(abs(span - h) / h < 0.01, "height \(h) span \(span)")
            #expect(abs(Double(ys.min() ?? 1)) < 0.001, "feet not on the floor")
        }
    }

    // Check 3: every mesh has valid index counts, unit normals and finite values.
    @Test func allMeshesAreWellFormed() {
        let items = SceneMeshes.build(Self.scene(), Self.catalog)
        #expect(!items.isEmpty)
        for item in items {
            let m = item.mesh
            #expect(m.indices.count % (m.isLines ? 2 : 3) == 0, "index count")
            #expect(m.normals.count == m.positions.count, "normal count")
            #expect(m.indices.allSatisfy { Int($0) < m.positions.count }, "index range")
            for p in m.positions { #expect(p.x.isFinite && p.y.isFinite && p.z.isFinite, "NaN position") }
            for n in m.normals {
                #expect(n.x.isFinite && n.y.isFinite && n.z.isFinite, "NaN normal")
                #expect(abs(simd_length(n) - 1) < 1e-4, "normal not unit: \(simd_length(n))")
            }
        }
    }

    // Room normals face into the room (checked on the room surfaces directly).
    @Test func roomNormalsFaceInward() {
        let room = Room(hasCeiling: true)
        let centre = SIMD3<Float>(0, Float(room.height) / 2, 0)
        for (mesh, _) in SceneMeshes.roomParts(room) {
            for (p, n) in zip(mesh.positions, mesh.normals) {
                #expect(simd_dot(n, centre - p) >= -1e-5, "normal points out of the room")
            }
        }
    }

    // Check 4: frustum far-edge half-width = focusM * tan(hFOV/2) +/- 1 mm.
    // Camera at yaw 0, pitch 0, roll 0: right is +X, so the offset from the camera's x is the half-width.
    @Test func frustumFarEdgeHalfWidth() {
        let rig = CameraRig(bodyId: "body", sensorMode: "test", lensId: "l", focalMm: 35, position: SIMD3(0, 1.6, 3.5), focusM: 3.5)
        let g = SceneMeshes.cameraGizmos(rig, sensor: Self.sensor)
        let hFOV = 2 * atan(Self.sensor.widthMm / (2 * rig.focalMm))
        let expected = 3.5 * tan(hFOV / 2)
        let far = g.frustum.positions.filter { abs(Double($0.z) - (3.5 - 3.5)) < 1e-4 }
        #expect(far.count >= 4, "far edge vertices not found")
        for v in far {
            #expect(abs(abs(Double(v.x) - 0) - expected) < 0.001, "half-width \(v.x) vs \(expected)")
        }
    }
}

@Test func gripSupportsFollowTheSizeRule() throws {
    let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("data")
    let c = Catalog.load(dataDir: data)
    func grip(_ side: Double, y: Double = 2) -> GripInstance { GripInstance(modifierId: "x", position: [0, y, 0], sizeM: [side, side]) }
    let small = grip(1.2).supports(c)
    #expect(small.count == 1 && small[0].arm && small[0].kind == .cStand && abs(small[0].base.x - 0.7) < 0.001 && small[0].base.y == 0)
    let big = grip(3.6, y: 2.4).supports(c)
    #expect(big.map { ($0.base.x * 1000).rounded() }.sorted() == [-1850, 1850] && big.allSatisfy { !$0.arm && $0.kind == .comboStand })
    #expect(grip(1.2, y: 0.14).supports(c).isEmpty)
    for g in [grip(1.2), grip(3.6, y: 2.4)] {
        let stands = try #require(SceneMeshes.build(grip: g, c).last).mesh.positions
        for s in g.supports(c) {
            // the riser ends under a 4 cm grip head centred on `top`
            let near = stands.filter { abs($0.x - Float(s.top.x)) < 0.03 && abs($0.z) < 0.05 }   // clear of the frame tube
            #expect(abs((near.map(\.y).max() ?? 0) - 0.04 - Float(s.top.y)) < 0.001)
        }
    }
}

@Test func gearIsAPropWithItsOwnMeshAndFootprint() throws {
    let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("data")
    let c = Catalog.load(dataDir: data)
    #expect(c.gear.count == 11 && !c.issues.contains { $0.file == "gear.json" })
    for g in c.gear {
        let mesh = try #require(SceneMeshes.build(prop: PropInstance(asset: g.asset, position: .zero), c).first).mesh
        let lo = mesh.positions.reduce(SIMD3<Float>(repeating: 99)) { simd_min($0, $1) }
        let hi = mesh.positions.reduce(SIMD3<Float>(repeating: -99)) { simd_max($0, $1) }
        let size = SIMD3<Float>(Float(g.size.x), Float(g.size.y), Float(g.size.z))
        #expect(lo.y > -0.02 && hi.y < size.y + 0.02 && hi.x - lo.x < size.x + 0.04 && hi.z - lo.z < size.z + 0.04, "\(g.id) \(lo) \(hi)")
        #expect(hi.y - lo.y > size.y * 0.9, "\(g.id)")
    }
    var s = SceneFile.defaultScene(c)
    _ = s.addProp("gear:applebox-full")
    #expect(c.propSize("gear:applebox-full") == [0.508, 0.203, 0.305])
    #expect(Equipment.list(s, c).filter { $0.category == "Grip gear" }.map(\.qty) == [1])
    #expect(!Equipment.list(s, c).contains { $0.category == "Art department" && $0.item.contains("Apple") })
    _ = s.addProp("gear:x")
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s && c.propSize("gear:x") == SIMD3(repeating: 0.5))
    #expect(SceneMeshes.build(prop: s.props![1], c).count == 1)
}
