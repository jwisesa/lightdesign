import Foundation
import simd

public enum SceneFile {
    public static func encode(_ s: SceneDocument) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? e.encode(s)) ?? Data()   // only fails on non-finite numbers
    }

    /// Top level is loose so fields added after v1 can be absent (they must be Optional or have defaults).
    public static func decode(_ data: Data) throws -> SceneDocument {
        let loose = try JSONDecoder().decode(Loose.self, from: data)
        let version = loose.schemaVersion ?? SceneDocument.currentVersion
        guard version <= SceneDocument.currentVersion else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "schema \(version) is newer than \(SceneDocument.currentVersion)"))
        }
        return SceneDocument(
            schemaVersion: version, room: loose.room ?? Room(), camera: loose.camera,
            character: loose.character ?? Mannequin(), lights: loose.lights ?? [],
            orbit: loose.orbit ?? OrbitState(), falseColor: loose.falseColor ?? false, bounce: loose.bounce)
    }

    /// A medium close-up inside the room: soft panel key camera left, hard back light camera right.
    public static func defaultScene(_ c: Catalog) -> SceneDocument {
        var rig = CameraRig(bodyId: "", sensorMode: "", lensId: "")
        if let body = c.cameras.first,
           let mode = body.modes.first(where: { abs($0.widthMm / $0.heightMm - 16.0 / 9) < 0.05 }) ?? body.modes.first {
            rig.bodyId = body.id
            rig.sensorMode = mode.name
            rig.iso = body.baseIso?.first ?? 800   // null base_iso: ISO 800, assumed
        }
        if let lens = c.lenses.first {
            rig.lensId = lens.id
            rig.focalMm = lens.focalsMm.contains(50) ? 50 : (lens.focalsMm.first ?? 50)
            rig.tStop = max(lens.tStop, 2.8)
        }
        let character = Mannequin(position: SIMD3(0, 0, -0.5))
        let face = SIMD3<Double>(0, character.heightM * 0.93, -0.5)
        rig.position = SIMD3(0, 1.55, 2.1)
        let framing = ViewMath.angles(from: rig.position, to: SIMD3(0, 1.42, -0.5))
        (rig.yawDeg, rig.pitchDeg) = (framing.yaw, framing.pitch)
        rig.focusM = (simd_distance(rig.position, face) * 100).rounded() / 100

        var scene = SceneDocument(camera: rig, character: character, orbit: OrbitState(distanceM: 11))
        // Only fixtures with usable datasheet photometry; preferred model first, else any of the same kind.
        func light(_ preferred: String, _ kind: FixtureKind, _ name: String, at p: SIMD3<Double>, dimmer: Double) -> LightInstance? {
            let usable = c.fixtures.filter {
                Photometry.resolve($0, LightInstance(fixtureId: $0.id, name: "", position: p)).candela > 0
            }
            guard let f = usable.first(where: { $0.id == preferred })
                    ?? usable.first(where: { FixtureKind(kindString: $0.kind) == kind }) ?? usable.first else { return nil }
            let a = ViewMath.angles(from: p, to: face)
            return LightInstance(fixtureId: f.id, name: name, position: p, yawDeg: a.yaw, tiltDeg: a.pitch, dimmer: dimmer)
        }
        scene.lights = [
            light("aputure-nova-ii-1x1", .panel, "Key", at: SIMD3(-1.3, 2.1, 0.7), dimmer: 0.006),
            light("aputure-storm-400x", .spot, "Back", at: SIMD3(1.4, 2.5, -2.0), dimmer: 0.07),
        ].compactMap { $0 }
        return scene
    }

    private struct Loose: Decodable {
        var schemaVersion: Int?
        var room: Room?
        var camera: CameraRig
        var character: Mannequin?
        var lights: [LightInstance]?
        var orbit: OrbitState?
        var falseColor: Bool?
        var bounce: Bool?
    }
}
