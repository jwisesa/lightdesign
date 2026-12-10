import Foundation
import simd

// Scene presets (data/scenes.json): location + blocking + camera, each with named lighting setups.
// Positions, levels and exposure are design choices, not measurements.

public struct ScenePreset: Decodable, Equatable, Sendable, Identifiable {
    public struct Person: Decodable, Equatable, Sendable {
        public var model: String?
        public var position: [Double]          // x, z
        public var yawDeg: Double
        public var pose: String?
        public var lookYawDeg: Double?
        public var sit: Bool?                  // sit on the seat prop at `position`
    }
    public struct Camera: Decodable, Equatable, Sendable {
        public var position, aim: [Double]
        public var focalMm, tStop, iso: Double
    }
    public struct Light: Decodable, Equatable, Sendable {
        public var fixture, name: String
        public var position: [Double]
        public var aim: [Double]?              // nil = the subject's face
        public var lux: Double                 // wanted from this light alone at the aim point, facing the light, unoccluded
        public var cct: Double?
        public var hsi: [Double]?              // hue deg, saturation 0...1
        public var modifiers: [String]?
        public var stand: Bool?                // false = rigged or sitting on something: no stand drawn
    }
    public struct Grip: Decodable, Equatable, Sendable {
        public var modifier: String
        public var position: [Double]
        public var aim: [Double]?
    }
    public struct Setup: Decodable, Equatable, Sendable, Identifiable {
        public var id, name, note: String
        public var iso, tStop: Double?         // nil = the scene's camera
        public var sky: Double?                // window luminance cd/m²; nil = the location's, 0 = dark
        public var lowKey: Bool?               // the face is meant to sit under middle grey
        public var lights: [Light]
        public var grips: [Grip]?
    }
    public var id, name, note, location: String
    public var cast: [Person]                  // the first is the subject
    public var camera: Camera
    public var setups: [Setup]
}

private func v3(_ a: [Double]) -> SIMD3<Double>? { a.count == 3 ? SIMD3(a[0], a[1], a[2]) : nil }

public extension SceneDocument {
    /// Location, cast, camera and the first setup. Lights, grips, characters and keys are replaced.
    mutating func apply(_ p: ScenePreset, _ c: Catalog) {
        guard let location = c.locations.first(where: { $0.id == p.location }), !p.cast.isEmpty else { return }
        animation = nil
        for (s, _) in cast { forget(s) }
        (others, subject, character) = (nil, nil, Mannequin())
        apply(location)
        for (i, who) in p.cast.enumerated() where who.position.count == 2 {
            var m = Mannequin(yawDeg: who.yawDeg, position: SIMD3(who.position[0], 0, who.position[1]))
            m.characterId = c.characters.first { $0.id == who.model }?.id
            (m.pose, m.lookYawDeg) = (who.pose, who.lookYawDeg)
            let s: Selection
            if i == 0 { character = m; s = .character } else if let added = addCharacter(m) { s = added } else { continue }
            if who.sit == true, let seat = visibleProps.compactMap({ c.seat($0, near: m.position) }).min(by: { $0.distance < $1.distance })?.seat {
                let yaw = m.yawDeg
                sit(s, on: seat, c)
                updateCharacter(s) { ($0.pose, $0.yawDeg) = (who.pose ?? "seated", yaw) }
            }
        }
        if let at = v3(p.camera.position), let aim = v3(p.camera.aim) {
            camera.position = at
            (camera.yawDeg, camera.pitchDeg) = ViewMath.angles(from: at, to: aim)
            camera.rollDeg = 0
        }
        camera.focalMm = c.lens(camera)?.focalsMm.min { abs($0 - p.camera.focalMm) < abs($1 - p.camera.focalMm) } ?? p.camera.focalMm
        camera.focusM = simd_distance(camera.position, subjectCharacter.facePoint(c))
        preset = p.id
        if let first = p.setups.first { apply(first, of: p, c) }
    }

    /// Only lights, grips, window light and ISO / T-stop change: blocking and camera stay.
    mutating func apply(_ setup: ScenePreset.Setup, of p: ScenePreset, _ c: Catalog) {
        for l in lights { forget(.light(l.id)) }
        for g in grip ?? [] { forget(.grip(g.id)) }
        (camera.iso, camera.tStop) = (setup.iso ?? p.camera.iso, setup.tStop ?? p.camera.tStop)
        if let location = c.locations.first(where: { $0.id == p.location }), !location.windows.isEmpty {
            room.skyLuminance = setup.sky ?? Photometry.skyLuminance
        }
        let face = subjectCharacter.facePoint(c)
        lights = setup.lights.compactMap { d in
            guard let f = c.fixtures.first(where: { $0.id == d.fixture }), let at = v3(d.position) else { return nil }
            var l = LightInstance(fixtureId: f.id, name: d.name, position: at)
            let aim = d.aim.flatMap(v3) ?? face
            (l.yawDeg, l.tiltDeg) = ViewMath.angles(from: at, to: aim)
            (l.cctK, l.modifierIds) = (d.cct, d.modifiers)
            if d.stand == false { l.stand = StandKind.none }
            if let h = d.hsi, h.count == 2 { l.hsi = HSIColor(hueDeg: h[0], saturation: h[1]) }
            let full = Self.lux(of: l, at: aim, c)
            l.dimmer = full > 0 ? min(d.lux / full, 1) : 0
            return l
        }
        let grips = (setup.grips ?? []).compactMap { d -> GripInstance? in
            guard let face0 = c.modifier(d.modifier)?.faceM, let at = v3(d.position) else { return nil }
            let a = ViewMath.angles(from: at, to: d.aim.flatMap(v3) ?? face)
            return GripInstance(modifierId: d.modifier, position: at, yawDeg: a.yaw, tiltDeg: a.pitch, sizeM: face0)
        }
        grip = grips.isEmpty ? nil : grips
        self.setup = setup.id
    }

    /// Direct lux of one light at `point`, on a surface facing it.
    static func lux(of l: LightInstance, at point: SIMD3<Double>, _ c: Catalog) -> Double {
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.lights = [l]
        return Photometry.illuminance(at: point, normal: l.position - point, s, c).first { $0.0 == l.id }?.1 ?? 0
    }

    /// Stops over (+) or under (-) middle grey for an incident reading of `lux` with this camera.
    func stops(lux: Double) -> Double {
        let shutter = Exposure.shutterSeconds(angleDeg: camera.shutterAngleDeg, fps: camera.fps)
        return 2 * log2(Exposure.incidentTStop(lux: lux, shutterS: shutter, iso: camera.iso) / camera.tStop)
    }
}
