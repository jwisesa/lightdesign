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
