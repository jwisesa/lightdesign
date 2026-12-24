import Foundation
import simd

public enum SceneFile {
    public static func encode(_ s: SceneDocument) -> Data {
        var s = s
        s.room.matchSize()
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
        var scene = SceneDocument(
            schemaVersion: version, room: loose.room ?? Room(), camera: loose.camera,
            character: loose.character ?? Mannequin(), lights: loose.lights ?? [],
            orbit: loose.orbit ?? OrbitState(), falseColor: loose.falseColor ?? false, bounce: loose.bounce)
        (scene.hidden, scene.locked, scene.names, scene.props, scene.location) = (loose.hidden, loose.locked, loose.names, loose.props, loose.location)
        (scene.slate, scene.grip) = (loose.slate, loose.grip)
        (scene.preset, scene.setup) = (loose.preset, loose.setup)
        scene.animation = loose.animation
        scene.sun = loose.sun
        scene.environment = loose.environment
        scene.power = loose.power
        scene.haze = loose.haze
        scene.colour = loose.colour
        scene.lensSetup = loose.lensSetup
        (scene.others, scene.subject) = (loose.others, loose.subject)
        (scene.otherCameras, scene.cameraSlot) = (loose.otherCameras, loose.cameraSlot)
        sanitise(&scene)
        // every other shot goes through the same limits, as if it were the one on screen
        let shots = loose.otherShots?.prefix(SceneDocument.maxShots - 1).map { shot in
            var one = scene
            one.shot = shot
            sanitise(&one)
            return one.shot
        }
        if let shots, !shots.isEmpty { (scene.otherShots, scene.shotSlot) = (shots, loose.shotSlot) }
        return scene
    }

    private static func sanitise(_ scene: inout SceneDocument) {
        scene.animation = scene.animation?.sanitised
        for i in (scene.props ?? []).indices {
            if let s = scene.props![i].scale { scene.props![i].scale = PropInstance.scaleRange.contains(s) ? s : nil }
        }
        clamp(&scene)
        migrate(&scene.camera)
        // the other cameras go through the same limits and migration, one at a time
        scene.otherCameras = scene.otherCameras.map { rigs in
            rigs.prefix(25).map { rig in
                var one = SceneDocument(camera: rig)
                clamp(&one)
                migrate(&one.camera)
                return one.camera
            }
        }
    }

    /// A damaged or hand-edited file: numbers that would trap an Int conversion (plan, slate, bounce patches)
    /// or break the light model are pulled into the inspector's ranges.
    static func clamp(_ s: inout SceneDocument) {
        func c(_ v: inout Double, _ r: ClosedRange<Double>) { v = min(max(v, r.lowerBound), r.upperBound) }
        c(&s.room.width, 1...50); c(&s.room.depth, 1...50); c(&s.room.height, 1...20)
        c(&s.camera.focalMm, 1...2000)
        // Ranges are sanity limits (assumed), wide enough for any real use; non-finite numbers fall back to the default.
        func f(_ v: inout Double, _ r: ClosedRange<Double>, _ d: Double) { v = v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : d }
        func p3(_ v: inout SIMD3<Double>, _ lim: Double, _ d: SIMD3<Double>) { for k in 0..<3 { f(&v[k], -lim...lim, d[k]) } }
        f(&s.room.wallAlbedo, 0...1, 0.6); f(&s.room.floorAlbedo, 0...1, 0.3); f(&s.room.ceilingAlbedo, 0...1, 0.8)
        let r = s.camera
        f(&s.camera.focusM, 0.05...100_000, 3.5); f(&s.camera.tStop, 0.1...128, 2.8); f(&s.camera.shutterAngleDeg, 1...360, 180)
        f(&s.camera.fps, 1...1000, 24); f(&s.camera.iso, 1...1_000_000, 800)
        f(&s.camera.yawDeg, -3600...3600, 0); f(&s.camera.pitchDeg, -90...90, 0); f(&s.camera.rollDeg, -3600...3600, 0)
        if let a = s.camera.frameLineAspect { s.camera.frameLineAspect = a.isFinite && a >= 0.1 && a <= 10 ? a : nil }
        p3(&s.camera.position, 1000, r.position)
        if s.camera.supportKind == nil { s.camera.support = nil }
        if let v = s.camera.moveSpeedMS { s.camera.moveSpeedMS = v.isFinite ? min(max(v, 0.05), 10) : nil }
        if let a = s.camera.trackYawDeg { s.camera.trackYawDeg = a.isFinite ? min(max(a, -3600), 3600) : nil }
        func person(_ m: inout Mannequin) {
            f(&m.heightM, 0.3...3, 1.75); f(&m.albedo, 0...1, 0.35); f(&m.yawDeg, -3600...3600, 0)
            if let h = m.heightScale { m.heightScale = h.isFinite ? min(max(h, 0.3), 3) : nil }
            if let b = m.build { m.build = b.isFinite ? min(max(b, 0.7), 1.4) : nil }
            if let a = m.lookYawDeg { m.lookYawDeg = a.isFinite ? min(max(a, -Mannequin.maxLookDeg), Mannequin.maxLookDeg) : nil }
            p3(&m.position, 1000, .zero)
            m.sanitisePose()
            m.motion = nil   // a playhead moment, recomputed from the keys
        }
        person(&s.character)
        for i in (s.animation?.character ?? []).indices { s.animation!.character[i].sanitisePose() }
        s.character.id = nil
        if var o = s.others {
            var seen = Set<UUID>()
            o = Array(o.prefix(SceneDocument.maxOthers))
            for i in o.indices {
                person(&o[i])
                if o[i].id.map({ !seen.insert($0).inserted }) ?? true { o[i].id = UUID(); seen.insert(o[i].id!) }
            }
            s.others = o.isEmpty ? nil : o
        }
        if let id = s.subject, s.others?.contains(where: { $0.id == id }) != true { s.subject = nil }
        f(&s.orbit.distanceM, 0.1...10_000, 12); f(&s.orbit.elevationDeg, -90...90, 30); f(&s.orbit.azimuthDeg, -3600...3600, 35)
        p3(&s.orbit.target, 1000, [0, 1, 0])
        for i in (s.grip ?? []).indices {
            p3(&s.grip![i].position, 1000, .zero); f(&s.grip![i].yawDeg, -3600...3600, 0); f(&s.grip![i].tiltDeg, -3600...3600, 0)
            if let r = s.grip![i].rollDeg { s.grip![i].rollDeg = r.isFinite ? min(max(r, -3600), 3600) : nil }
            if s.grip![i].sizeM.contains(where: { !$0.isFinite }) { s.grip![i].sizeM = [1, 1] }
        }
        s.room.daylight = nil
        if let k = s.room.cycColor { s.room.cycColor = k.count == 3 ? k.map { min(max($0, 0), 1) } : nil }
        // tints and openings: sanity limits only, so a window larger than a resized room keeps loading as written
        func tint(_ k: [Double]?) -> [Double]? { k.flatMap { $0.count == 3 ? $0.map { min(max($0, 0), 1) } : nil } }
        (s.room.wallColor, s.room.floorColor) = (tint(s.room.wallColor), tint(s.room.floorColor))
        s.room.windows = s.room.windows.map { list in
            list.prefix(32).map { w in
                var w = w
                f(&w.centerM, -50...50, 0); f(&w.sillM, -20...20, 0); f(&w.widthM, 0...50, 0); f(&w.heightM, 0...20, 0)
                return w
            }
        }
        s.room.sanitiseWalls()
        s.room.sanitiseFinishes()
        if s.environment != nil { c(&s.environment!.rotationDeg, -360...360) }
        if let g = s.colour?.grade { s.colour?.grade = g.isIdentity ? nil : g.clamped() }
        if let k = s.colour?.whiteBalanceK { s.colour?.whiteBalanceK = k.isFinite ? min(max(k, ColourSetup.balanceRange.lowerBound), ColourSetup.balanceRange.upperBound) : nil }
        if let v = s.colour?.curve, v != "soft" { s.colour?.curve = nil }
        if let d = s.colour?.display { s.colour?.display = DisplayPrimaries(stored: d) == .srgb ? nil : d }   // unknown or default: not stored
        if var l = s.lensSetup {
            l.flare = l.flare.map { $0.isFinite ? min(max($0, 0), 1) : LensSetup.defaultFlare }
            l.blades = l.blades.map { min(max($0, 3), 24) }
            s.lensSetup = l
        }
        s.props = s.props?.map { p in
            var p = p
            if let u = p.upAxis, !PropInstance.upAxes.contains(u) { p.upAxis = nil }
            if let q = p.align {
                let n = q.count == 4 ? q.reduce(0) { $0 + $1 * $1 }.squareRoot() : 0
                p.align = n > 1e-9 && n.isFinite ? (abs(n - 1) > 1e-9 ? q.map { $0 / n } : q) : nil
            }
            if let l = p.lift { c(&p.lift!, -1000...1000); if !l.isFinite { p.lift = nil } }
            return p
        }
        for i in (s.props ?? []).indices where s.props![i].backdrop != nil {
            var b = s.props![i].backdrop!
            c(&b.widthM, 0.005...100); c(&b.heightM, 0.005...100)   // 5 mm: a small bright practical; c(&b.bottomM, -50...50)
            if b.nits != nil { c(&b.nits!, 0...100_000) }
            if let e = b.exposureStops { b.exposureStops = e.isFinite && e != 0 ? min(max(e, Backdrop.exposureRange.lowerBound), Backdrop.exposureRange.upperBound) : nil }
            s.props![i].backdrop = b
        }
        if s.room.outdoor != nil { (s.room.outdoor!.cctSun, s.room.outdoor!.cctSky) = (nil, nil) }
        if s.sun != nil {
            c(&s.sun!.utcOffsetH, -14...14); c(&s.sun!.latitude, -90...90)
            c(&s.sun!.longitude, -180...180); c(&s.sun!.northDeg, -360...360)
            if !SunSetting.skies.contains(s.sun!.sky) { s.sun!.sky = "clear" }
            if s.sun!.wallClock == nil { s.sun!.local = SunSetting().local }
        }
        if s.room.outdoor != nil {
            c(&s.room.outdoor!.sunAzimuthDeg, -360...360); c(&s.room.outdoor!.sunElevationDeg, 1...90)
            c(&s.room.outdoor!.sunLux, 0...130_000); c(&s.room.outdoor!.skyLux, 0...50_000)
        }
        if s.power != nil {
            c(&s.power!.volts, 90...480); c(&s.power!.circuitAmps, 1...400)
            c(&s.power!.powerFactor, 0.5...1); c(&s.power!.loadFactor, 0.5...1)
            if s.power!.supplyVA != nil { c(&s.power!.supplyVA!, 0...1e7) }
        }
        if s.haze != nil { c(&s.haze!.visibilityM, Haze.range) }
        for i in s.lights.indices {
            f(&s.lights[i].dimmer, 0...1, 1); p3(&s.lights[i].position, 1000, [0, 1.5, 0])
            f(&s.lights[i].yawDeg, -3600...3600, 0); f(&s.lights[i].tiltDeg, -3600...3600, -20)
            if let k = s.lights[i].cctK { s.lights[i].cctK = min(max(k, 1000), 40000) }   // Colorimetry's range
            if let h = s.lights[i].hsi { s.lights[i].hsi = HSIColor(hueDeg: min(max(h.hueDeg, 0), 360), saturation: min(max(h.saturation, 0), 1)) }
            if let d = s.lights[i].barnDoors { s.lights[i].barnDoors = d.count == 4 ? d.map { min(max($0, -45), 90) } : nil }
            if let t = s.lights[i].tintGM { s.lights[i].tintGM = min(max(t, -100), 100) }
            if let cd = s.lights[i].candelaOverride { s.lights[i].candelaOverride = min(max(cd, 0), 1e8) }
            if let t = s.lights[i].iesText, t.utf8.count > 4_000_000 || IESCache.profile(t, name: "") == nil { s.lights[i].iesText = nil; s.lights[i].iesName = nil }   // unreadable or absurd: drop
        }
        for i in (s.animation?.camera ?? []).indices { c(&s.animation!.camera[i].focalMm, 1...2000) }
    }

    /// Camera ids and mode names from the database used before data/desqueeze. Unknown ids are kept as written.
    static func migrate(_ rig: inout CameraRig) {
        guard let old = LegacyCameras.table[rig.bodyId] else { return }
        rig.bodyId = old.id
        rig.sensorMode = old.modes[rig.sensorMode] ?? rig.sensorMode
    }

    /// What the app starts from: the default scene, balanced for daylight, with the soft curve. A file without these keeps the look it was saved with.
    public static func newScene(_ c: Catalog) -> SceneDocument {
        var scene = defaultScene(c), colour = ColourSetup()
        (colour.whiteBalanceK, colour.curve) = (5600, "soft")
        scene.colour = colour
        return scene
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
            rig.tStop = max(lens.widest(atMm: rig.focalMm), 2.8)
        }
        var character = Mannequin(position: SIMD3(0, 0, -0.5))
        // A textured adult when the data folder has one, else the mannequin.
        character.characterId = (c.characters.first { $0.id == "Male_Adult_01" } ?? c.characters.first)?.id
        let face = character.facePoint(c)
        rig.position = SIMD3(0, 1.55, 2.1)
        let framing = ViewMath.angles(from: rig.position, to: SIMD3(0, face.y - 0.2, -0.5))
        (rig.yawDeg, rig.pitchDeg) = (framing.yaw, framing.pitch)
        rig.focusM = (simd_dot(face - rig.position, ViewMath.forward(yawDeg: rig.yawDeg, tiltDeg: rig.pitchDeg)) * 100).rounded() / 100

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
        var otherCameras: [CameraRig]?
        var cameraSlot: Int?
        var character: Mannequin?
        var lights: [LightInstance]?
        var orbit: OrbitState?
        var falseColor: Bool?
        var bounce: Bool?
        var hidden: [String]?
        var locked: [String]?
        var names: [String: String]?
        var props: [PropInstance]?
        var location: String?
        var preset: String?
        var setup: String?
        var slate: Slate?
        var grip: [GripInstance]?
        var animation: Animation?
        var sun: SunSetting?
        var environment: SkyEnvironment?
        var power: PowerSetting?
        var haze: Haze?
        var colour: ColourSetup?
        var lensSetup: LensSetup?
        var others: [Mannequin]?
        var subject: UUID?
        var otherShots: [Shot]?
        var shotSlot: Int?
    }
}

/// Undo and redo as whole-document snapshots. Orbit and false color are view state and never undone.
public struct UndoHistory: Sendable {
    public private(set) var undo: [SceneDocument] = []
    public private(set) var redo: [SceneDocument] = []
    private var lastEdit = -Double.infinity
    private var held = false, recorded = false
    private var redoBeforeHold: [SceneDocument] = []
    public init() {}

    /// While held, every change belongs to the same step however long it takes.
    public mutating func hold(_ on: Bool) {
        (held, recorded) = (on, false)
        lastEdit = -.infinity
        if on { redoBeforeHold = redo }
    }

    /// Abandons the held step: returns the document from before it (nil if nothing changed) and leaves no entry.
    public mutating func cancel() -> SceneDocument? {
        guard held else { return nil }
        let before = recorded ? undo.popLast() : nil
        if before != nil { redo = redoBeforeHold }
        hold(false)
        return before
    }

    private static func same(_ a: SceneDocument, _ b: SceneDocument) -> Bool {
        var a = a
        (a.orbit, a.falseColor) = (b.orbit, b.falseColor)
        return a == b
    }

    // ponytail: edits closer than 0.4 s are one step (drags, sliders, key repeat); gesture begin/end if that merges too much.
    public mutating func record(_ old: SceneDocument, _ new: SceneDocument, at time: Double) {
        guard !Self.same(old, new) else { return }
        if held ? !recorded : time - lastEdit > 0.4 { undo.append(old) }
        recorded = held
        if undo.count > 200 { undo.removeFirst() }
        lastEdit = time
        redo = []
    }

    public mutating func undo(from current: SceneDocument) -> SceneDocument? { step(current, \.undo, \.redo) }
    public mutating func redo(from current: SceneDocument) -> SceneDocument? { step(current, \.redo, \.undo) }

    private mutating func step(_ current: SceneDocument, _ from: WritableKeyPath<Self, [SceneDocument]>,
                               _ to: WritableKeyPath<Self, [SceneDocument]>) -> SceneDocument? {
        guard var next = self[keyPath: from].popLast() else { return nil }
        self[keyPath: to].append(current)
        lastEdit = -.infinity
        (next.orbit, next.falseColor) = (current.orbit, current.falseColor)
        return next
    }
}

/// Value change for a horizontal drag: one step per 4 points; fine is a tenth, coarse is tenfold.
public enum Scrub {
    public static func value(_ v: Double, points: Double, step: Double, range: ClosedRange<Double>,
                             fine: Bool = false, coarse: Bool = false) -> Double {
        let factor = fine ? 0.1 : coarse ? 10 : 1
        return min(max(v + points / 4 * step * factor, range.lowerBound), range.upperBound)
    }
}
