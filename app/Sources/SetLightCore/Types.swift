import Foundation
import simd

// MARK: Catalog data (decoded with keyDecodingStrategy = .convertFromSnakeCase)

public struct PhotometryPoint: Codable, Hashable, Sendable {
    public var lux: Double; public var distanceM: Double
    public var modifier: String?      // nil, "none", "reflector", "fresnel spot", ...
    public var cct: Double?; public var beamDeg: Double?

    public init(lux: Double, distanceM: Double, modifier: String? = nil, cct: Double? = nil, beamDeg: Double? = nil) {
        self.lux = lux
        self.distanceM = distanceM
        self.modifier = modifier
        self.cct = cct
        self.beamDeg = beamDeg
    }
}
public struct FixtureSpec: Codable, Hashable, Sendable, Identifiable {
    public var id: String; public var brand: String; public var line: String?; public var model: String
    public var kind: String           // free text from data; mapped with FixtureKind(kindString:)
    public var watts: Double?; public var cct: [Double?]?   // [min, max]; data has nulls
    public var rgb: Bool?; public var photometry: [PhotometryPoint]?
    public var weightKg: Double?       // head with yoke; see data/FIXTURE_FIELDS.md
    public var sizeMm: [Double?]?     // [w, h] or [w, h, d]; data has nulls; unusable -> default + CatalogIssue
    public var mount: String?; public var status: String?; public var sourceUrl: String?
    public var accessed: String?; public var confidence: String?
    // data/FIXTURE_FIELDS.md: true only when an official document states it; nil = unknown, not offered
    public var hsi: Bool?; public var gmTint: Bool?
    public var colorSource: ColorSources?
    public struct ColorSources: Codable, Hashable, Sendable {
        public struct Source: Codable, Hashable, Sendable { public var url: String?; public var accessed: String?; public var page: Int? }
        public var hsi: Source?; public var gmTint: Source?
    }

    public init(id: String, brand: String, line: String? = nil, model: String, kind: String, watts: Double? = nil, cct: [Double?]? = nil, rgb: Bool? = nil, photometry: [PhotometryPoint]? = nil, sizeMm: [Double?]? = nil, mount: String? = nil, status: String? = nil, sourceUrl: String? = nil, accessed: String? = nil, confidence: String? = nil) {
        self.id = id
        self.brand = brand
        self.line = line
        self.model = model
        self.kind = kind
        self.watts = watts
        self.cct = cct
        self.rgb = rgb
        self.photometry = photometry
        self.sizeMm = sizeMm
        self.mount = mount
        self.status = status
        self.sourceUrl = sourceUrl
        self.accessed = accessed
        self.confidence = confidence
    }
}
public enum FixtureKind: String, Codable, Sendable { case spot, panel }  // Phase 1 render kinds
public extension FixtureKind {
    /// panel/mat/tube/softbox-like strings -> .panel, everything else -> .spot
    init(kindString: String) {
        let k = kindString.lowercased()
        self = ["panel", "mat", "tube", "soft", "flex"].contains { k.contains($0) } ? .panel : .spot
    }
}
// data/desqueeze/cameras.json and lenses.json (read-only); mapped from their schema in Catalog.swift.
public struct SensorMode: Codable, Hashable, Sendable {
    public var name: String; public var widthMm: Double; public var heightMm: Double
    public var pxW: Int?; public var pxH: Int?
    public var sourceUrl: String?
    public var flagged: Bool?          // the database's "d" flag; its meaning is not documented there
    public var sizeAssumed: Bool?      // the source marks the sensor area as derived or unverified
    public var maxFps: Double?         // highest rate any codec records in this mode; nil = not known
    public var maxFpsAssumed: Bool?

    public init(name: String, widthMm: Double, heightMm: Double, pxW: Int? = nil, pxH: Int? = nil, sourceUrl: String? = nil, flagged: Bool? = nil) {
        self.name = name
        self.widthMm = widthMm
        self.heightMm = heightMm
        self.pxW = pxW
        self.pxH = pxH
        self.sourceUrl = sourceUrl
        self.flagged = flagged
    }
    public var diagonalMm: Double { (widthMm * widthMm + heightMm * heightMm).squareRoot() }
}
public struct CameraBody: Hashable, Sendable, Identifiable {
    public var id: String; public var brand: String; public var model: String
    public var modes: [SensorMode]          // usable modes only (both sensor dimensions present)
    public var unusableModes: [String]      // dropped mode names; Catalog.load reports each as a CatalogIssue
    public var baseIso: [Double]?           // nil = no source read
    public var mount: String?, dynamicRangeStops: Double?, logCurve: String?   // information only; nil = not known
    public var infoUrl: String?, infoConfidence: String?                       // where those four come from

    public init(id: String, brand: String, model: String, modes: [SensorMode], unusableModes: [String] = [], baseIso: [Double]? = nil) {
        self.id = id
        self.brand = brand
        self.model = model
        self.modes = modes
        self.unusableModes = unusableModes
        self.baseIso = baseIso
    }
}
public struct LensSeries: Hashable, Sendable, Identifiable {
    public var id: String; public var name: String; public var focalsMm: [Double]
    public var tStop: Double; public var fStop: Double?   // widest
    public var closeFocusM: Double?; public var status: String
    public var brand = "Generic"
    public var title: String { name.hasPrefix(brand) ? name : "\(brand) \(name)" }
    public var squeeze = 1.0
    public var imageCircleMm: Double?                     // nil = unknown, no coverage check
    public var format: String?; public var kind: String?; public var note: String?; public var sourceUrl: String?
    public var focalsAssumed = false, tStopAssumed = false
    public var stopsByFocal: [Double: Double] = [:]       // widest T per focal length; empty = `tStop` for all
    public var dataStatus: String?                        // how far the focal and T-stop list was checked
    public func widest(atMm focal: Double) -> Double {
        stopsByFocal[focal] ?? zooms.filter { $0.range.contains(focal) }.compactMap(\.tStop).min() ?? tStop
    }
    public struct Zoom: Hashable, Sendable { public var range: ClosedRange<Double>; public var tStop, closeM: Double? }
    public var zooms: [Zoom] = []
    public var closeByFocal: [Double: Double] = [:]
    public var closeFrom: String?                         // what the close focus is measured from; nil = not stated
    public var mount: String?                             // information only
    public var fStopsOnly = false                         // the maker publishes f-stops: `tStop` holds those, transmission unknown
    public var squeezeUnknown = false                     // anamorphic without a published squeeze, shown as 1x
    /// nil = not known.
    public func closeFocus(atMm focal: Double) -> Double? {
        closeByFocal[focal] ?? zooms.filter { $0.range.contains(focal) }.compactMap(\.closeM).min() ?? closeFocusM
    }
    public var apertureBlades: Int?                       // nil = round
    public var bladeRotationDeg: Double?
    public var character = LensCharacter.generic          // data/lens_character.json; the generic default is ASSUMED and flagged
    public var vignetteCornerStops: Double?               // wide open, negative; nil = natural cos⁴ falloff (ASSUMED thin lens); the catalog sets 0 (none) on spherical lenses without data

    public init(id: String, name: String, focalsMm: [Double], tStop: Double, fStop: Double? = nil, closeFocusM: Double? = nil, status: String,
                brand: String = "Generic", squeeze: Double = 1, imageCircleMm: Double? = nil, format: String? = nil, kind: String? = nil,
                note: String? = nil, sourceUrl: String? = nil, focalsAssumed: Bool = false, tStopAssumed: Bool = false) {
        self.id = id
        self.name = name
        self.focalsMm = focalsMm
        self.tStop = tStop
        self.fStop = fStop
        self.closeFocusM = closeFocusM
        self.status = status
        self.brand = brand
        self.squeeze = squeeze
        self.imageCircleMm = imageCircleMm
        self.format = format
        self.kind = kind
        self.note = note
        self.sourceUrl = sourceUrl
        self.focalsAssumed = focalsAssumed
        self.tStopAssumed = tStopAssumed
    }
}
public struct CatalogIssue: Hashable, Sendable { public var file: String; public var message: String }

public struct Catalog: Sendable {
    public var fixtures: [FixtureSpec]; public var cameras: [CameraBody]; public var lenses: [LensSeries]
    public var issues: [CatalogIssue]  // shown in the UI, never silently dropped
    public var characters: [CharacterAsset] = []   // data/characters; empty = mannequin only
    public var props: [PropAsset] = []             // data/props; missing = fallback boxes
    public var scans: [PropAsset] = []             // data/people_scans: photogrammetry people, placed like props
    public var locations: [LocationPreset] = []    // data/locations.json
    public var scenes: [ScenePreset] = []          // data/scenes.json
    public var modifiers: [Modifier] = []          // data/modifiers.json
    public var stands: [Stand] = []                // data/stands.json
    public var gear: [GearItem] = []               // data/gear.json
    public var cameraShapes: [CameraShape] = []    // data/camera_bodies.json
    public var materials: [SurfaceMaterial] = []   // data/materials.json
    public var colour = ColorData()                // data/color: recording profiles, noise

    public init(fixtures: [FixtureSpec] = [], cameras: [CameraBody] = [], lenses: [LensSeries] = [], issues: [CatalogIssue] = []) {
        self.fixtures = fixtures
        self.cameras = cameras
        self.lenses = lenses
        self.issues = issues
    }
}
// MARK: Scene document (file: *.setlight.json). Fields added after v1 must be Optional.

public struct Room: Codable, Equatable, Sendable {
    public var width = 6.0, depth = 5.0, height = 3.0, hasCeiling = false
    public var wallAlbedo = 0.6, floorAlbedo = 0.3, ceilingAlbedo = 0.8   // assumed
    public var windows: [Window]?
    public var skyLuminance: Double?    // cd/m², assumed overcast; nil = windows dark
    public var cyc: [Int]?              // walls with a floor cove, numbered as Window.wall
    public var cycColor: [Double]?      // linear RGB reflectance of the cyc walls and coves; nil = wallAlbedo
    public var invisible: Bool?         // not drawn, still bounces: the box around an imported scan
    public var outdoor: Outdoor?        // sun and sky over open ground, no walls; nil = a room
    public var daylight: Outdoor?       // a room's computed sun (`sunResolved`); never stored
    public var wallColor: [Double]?     // linear RGB tint picked from a photo; nil = grey. Bounce stays grey
    public var floorColor: [Double]?
    public var wallFinish, floorFinish, ceilingFinish: Finish?   // see Finishes.swift; nil = the plain reflectances above
    public var floorFinishes: [FloorFinish]?   // of single floor areas
    public var walls: [Wall]?           // drawn walls, see Walls.swift; nil = the box above. `width` and `depth` are then their bounds

    public init(width: Double = 6.0, depth: Double = 5.0, height: Double = 3.0, hasCeiling: Bool = false, wallAlbedo: Double = 0.6, floorAlbedo: Double = 0.3, ceilingAlbedo: Double = 0.8) {
        self.width = width
        self.depth = depth
        self.height = height
        self.hasCeiling = hasCeiling
        self.wallAlbedo = wallAlbedo
        self.floorAlbedo = floorAlbedo
        self.ceilingAlbedo = ceilingAlbedo
    }
}
public struct CameraRig: Codable, Equatable, Sendable {
    public var bodyId: String; public var sensorMode: String; public var lensId: String
    public var focalMm = 35.0, position = SIMD3<Double>(0, 1.6, 3.5)   // x, y(up), z
    public var yawDeg = 0.0, pitchDeg = 0.0, rollDeg = 0.0
    public var focusM = 3.5, tStop = 2.8, shutterAngleDeg = 180.0, fps = 24.0, iso = 800.0
    public var frameLineAspect: Double? = 2.39
    public static let frameAspects: [(ratio: Double, name: String)] = [(2.39, "2.39:1"), (2.35, "2.35:1"), (2.0, "2:1"), (1.85, "1.85:1"),
        (1.78, "16:9"), (1.66, "1.66:1"), (1.33, "4:3"), (1.0, "1:1"), (0.8, "4:5"), (0.5625, "9:16")]
    public var support: String?        // CameraSupport; nil = none (scenes from before supports)
    public var trackYawDeg: Double?    // dolly track direction; nil = along the camera's pan
    public var moveSpeedMS: Double?    // average speed for new positions; nil = the rig's own, ASSUMED

    public init(bodyId: String, sensorMode: String, lensId: String, focalMm: Double = 35.0, position: SIMD3<Double> = SIMD3<Double>(0, 1.6, 3.5), yawDeg: Double = 0.0, pitchDeg: Double = 0.0, rollDeg: Double = 0.0, focusM: Double = 3.5, tStop: Double = 2.8, shutterAngleDeg: Double = 180.0, fps: Double = 24.0, iso: Double = 800.0, frameLineAspect: Double? = 2.39) {
        self.bodyId = bodyId
        self.sensorMode = sensorMode
        self.lensId = lensId
        self.focalMm = focalMm
        self.position = position
        self.yawDeg = yawDeg
        self.pitchDeg = pitchDeg
        self.rollDeg = rollDeg
        self.focusM = focusM
        self.tStop = tStop
        self.shutterAngleDeg = shutterAngleDeg
        self.fps = fps
        self.iso = iso
        self.frameLineAspect = frameLineAspect
    }
}
public struct Mannequin: Codable, Equatable, Sendable {
    public var heightM = 1.75, yawDeg = 0.0, albedo = 0.35  // albedo: assumed skin/wardrobe average
    public var position = SIMD3<Double>(0, 0, 0)
    // Optional so older files load. characterId nil = mannequin (which uses heightM and albedo).
    public var characterId: String?
    public var pose: String?            // "standing" (nil) or "seated"
    public var heightScale: Double?     // character only; nil = 1
    public var skinTone: SkinTone?      // characters whose skin is a separate material; nil = as authored
    public var id: UUID?                // `SceneDocument.others` only; nil on the first character
    public var lookYawDeg: Double?      // head turn about the neck, relative to the body
    public var seatProp: UUID?          // sitting on this prop: no stand-in seat is drawn
    public var build: Double?           // width and depth against height; nil = 1 (as modelled)
    public var step: Int?               // set while a keyed move walks them: 1 one leg forward, 2 the other (no skin data)
    public var motion: Motion?          // the same moment for skinned characters; set by `sample(at:)` only

    public var bend: [String: Double]?  // adjustments over the pose, by `PoseControl.body` id; nil = the preset
    public var face: [String: Double]?  // expression and eyes, by `PoseControl.face` and `.eyes` id; nil = neutral
    public var gaze: String?            // the eyes follow the camera or a person (a `Selection.key`); nil = as set in `face`

    public struct Motion: Codable, Equatable, Sendable {
        public var next = "standing", blend = 0.0       // pose being blended into
        public var walkM = 0.0, walk = 0.0              // distance walked (backwards counts down) and gait weight
        public var march = 0.0, marchCycles = 0.0       // stepping round while turning on the spot
        public var easing: Bool?                        // pose or expression changing between keys
        public var gazeNext: String?, gazeBlend: Double?   // the eyes going over to the next key's target ("" = set by hand)
    }

    public init(heightM: Double = 1.75, yawDeg: Double = 0.0, albedo: Double = 0.35, position: SIMD3<Double> = SIMD3<Double>(0, 0, 0)) {
        self.heightM = heightM
        self.yawDeg = yawDeg
        self.albedo = albedo
        self.position = position
    }
}
/// 0 lightest ... 1 darkest; multiplies the skin texture (linear RGB), 0.2 leaves it as authored.
/// The factors are ASSUMED by eye, not measured skin reflectance.
public struct SkinTone: Codable, Equatable, Sendable {
    public var value: Double
    public init(_ value: Double) { self.value = min(max(value, 0), 1) }
    private static let names = ["fair": 0.0, "tan": 0.4, "brown": 0.6, "deep": 0.8, "dark": 1.0]
    public init?(name: String) {
        guard let v = Self.names[name] else { return nil }
        value = v
    }
    /// A number, or the name that scenes saved before the slider hold.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let name = try? c.decode(String.self) { self = Self(name: name) ?? Self(0.2) } else { self.init(try c.decode(Double.self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
    public var factor: SIMD3<Float> {
        let stops: [SIMD3<Float>] = [[1.25, 1.2, 1.18], [1, 1, 1], [0.72, 0.62, 0.54], [0.46, 0.36, 0.29], [0.27, 0.2, 0.16], [0.15, 0.115, 0.1]]
        let x = Float(value) * Float(stops.count - 1), i = min(Int(x), stops.count - 2)
        return stops[i] + (stops[i + 1] - stops[i]) * (x - Float(i))
    }
}
public enum StandKind: String, Codable, Sendable, CaseIterable { case cStand, comboStand, none }

/// Hue in degrees (0 red, 120 green, 240 blue) and saturation 0...1.
public struct HSIColor: Codable, Equatable, Sendable {
    public var hueDeg, saturation: Double
    public init(hueDeg: Double, saturation: Double) { (self.hueDeg, self.saturation) = (hueDeg, saturation) }
}
public struct LightInstance: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID(); public var fixtureId: String; public var name: String
    public var position: SIMD3<Double>  // head centre; y = head height above floor
    public var yawDeg = 0.0, tiltDeg = -20.0, dimmer = 1.0     // dimmer 0...1, linear output
    public var cctK: Double?, beamDegOverride: Double?          // nil -> fixture default / spot-flood setting
    public var candelaOverride: Double?                         // user value, always labelled ASSUMED
    public var stand: StandKind = .cStand, castsShadows = true
    public var modifierIds: [String]?                           // head outward
    public var gelIds: [String]?
    public var standId: String?                                 // nil = first entry of `stand`'s kind
    public var boomArmM: Double?
    public var headWeightKg: Double?                            // typed in where the catalog has no weight
    public var hsi: HSIColor?                                   // set = HSI mode; nil = CCT mode. Intensity is `dimmer`
    public var tintGM: Double?                                  // CCT mode: -100 magenta ... +100 green; nil = none
    public var barnDoors: [Double]?                             // leaf angles, see `doorAngles`; nil = default
    public var iesName: String?, iesText: String?               // an IES LM-63 file embedded in the scene; replaces the fixture's beam shape and peak

    public init(id: UUID = UUID(), fixtureId: String, name: String, position: SIMD3<Double>, yawDeg: Double = 0.0, tiltDeg: Double = -20.0, dimmer: Double = 1.0, cctK: Double? = nil, beamDegOverride: Double? = nil, candelaOverride: Double? = nil, stand: StandKind = .cStand, castsShadows: Bool = true) {
        self.id = id
        self.fixtureId = fixtureId
        self.name = name
        self.position = position
        self.yawDeg = yawDeg
        self.tiltDeg = tiltDeg
        self.dimmer = dimmer
        self.cctK = cctK
        self.beamDegOverride = beamDegOverride
        self.candelaOverride = candelaOverride
        self.stand = stand
        self.castsShadows = castsShadows
    }
}
public struct OrbitState: Codable, Equatable, Sendable {
    public var target = SIMD3<Double>(0, 1, 0), azimuthDeg = 35.0, elevationDeg = 30.0, distanceM = 12.0
    public var ortho: Bool?              // nil = perspective

    public init(target: SIMD3<Double> = SIMD3<Double>(0, 1, 0), azimuthDeg: Double = 35.0, elevationDeg: Double = 30.0, distanceM: Double = 12.0) {
        self.target = target
        self.azimuthDeg = azimuthDeg
        self.elevationDeg = elevationDeg
        self.distanceM = distanceM
    }
}
public struct SceneDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var schemaVersion = SceneDocument.currentVersion
    public var room = Room(); public var camera: CameraRig; public var character = Mannequin()
    public var lights: [LightInstance] = []; public var orbit = OrbitState(); public var falseColor = false
    public var bounce: Bool?            // room bounce; nil = on, so old files still load
    public var hidden: [String]?        // Selection keys
    public var locked: [String]?        // Selection keys: selectable, but not moved, turned or deleted. Shared by all shots
    public var names: [String: String]? // Selection key -> name, for camera, character, room and props
    public var props: [PropInstance]?
    public var location: String?        // LocationPreset id last applied
    public var preset, setup: String?   // ScenePreset and lighting setup ids last applied
    public var slate: Slate?            // production/scene/shot/take for exported stills
    public var grip: [GripInstance]?    // frames, flags, boards
    public var animation: Animation?    // camera and character keys; nil = a static scene
    public var sun: SunSetting?         // sun from date and place; nil = the manual sun
    public var environment: SkyEnvironment?
    public var power: PowerSetting?     // mains for the load plan; nil = PowerSetting()
    public var haze: Haze?              // nil = clear air
    public var colour: ColourSetup?     // recording profile, view mode, LUT and noise of the camera; nil = Scene view
    public var lensSetup: LensSetup?    // lens character on/off and flare amount; nil = automatic (on for characterised lenses)
    public var others: [Mannequin]?     // characters after the first (`character`), each with an id
    public var subject: UUID?           // whom camera, lights and meter aim at; nil = the first character
    public var otherCameras: [CameraRig]?   // the cameras not in `camera`, in A, B, C order without the active one
    public var cameraSlot: Int?             // which letter `camera` is; nil = A
    public var otherShots: [Shot]?          // the shots not on screen, in list order
    public var shotSlot: Int?               // where the one on screen sits in that list; nil = first

    public init(schemaVersion: Int = SceneDocument.currentVersion, room: Room = Room(), camera: CameraRig, character: Mannequin = Mannequin(), lights: [LightInstance] = [], orbit: OrbitState = OrbitState(), falseColor: Bool = false, bounce: Bool? = nil) {
        self.schemaVersion = schemaVersion
        self.room = room
        self.camera = camera
        self.character = character
        self.lights = lights
        self.orbit = orbit
        self.falseColor = falseColor
        self.bounce = bounce
    }
}
// MARK: Several cameras

/// `camera` is always the one looked through, so everything else keeps reading one camera.
public extension SceneDocument {
    var cameraCount: Int { 1 + (otherCameras?.count ?? 0) }
    var activeCamera: Int { min(max(cameraSlot ?? 0, 0), cameraCount - 1) }
    static func cameraLetter(_ i: Int) -> String { String(UnicodeScalar(UInt8(65 + min(max(i, 0), 25)))) }

    private var allCameras: [CameraRig] {
        var all = otherCameras ?? []
        all.insert(camera, at: activeCamera)
        return all
    }
    private mutating func keep(_ all: [CameraRig], active i: Int) {
        var rest = all
        camera = rest.remove(at: i)
        otherCameras = rest.isEmpty ? nil : rest
        cameraSlot = i == 0 ? nil : i
    }

    /// Camera `i` in letter order, without looking through it.
    func rig(_ i: Int) -> CameraRig { allCameras[min(max(i, 0), cameraCount - 1)] }

    mutating func selectCamera(_ i: Int) {
        let all = allCameras
        if all.indices.contains(i) { keep(all, active: i) }
    }
    /// A copy of the current camera, a step to its right, and look through it.
    mutating func addCamera() {
        guard cameraCount < 26 else { return }
        var next = camera
        let a = camera.yawDeg * .pi / 180
        next.position += SIMD3(cos(a), 0, sin(a)) * 0.8   // ASSUMED spacing
        let all = allCameras + [next]
        keep(all, active: all.count - 1)
    }
    mutating func removeCamera() {
        var all = allCameras
        guard all.count > 1 else { return }
        let i = activeCamera
        all.remove(at: i)
        // its keys go with it, and the cameras after it move down a letter
        if var a = animation {
            a.camera = a.camera.compactMap { key in
                var k = key
                let slot = k.cam ?? 0
                if slot == i { return nil }
                if slot > i { k.cam = slot == 1 ? nil : slot - 1 }
                return k
            }
            animation = a.camera.isEmpty && a.character.isEmpty ? nil : a
        }
        keep(all, active: max(i - 1, 0))
    }
}

// MARK: Derived values for UI and renderer

public enum PhotometryBasis: Equatable, Sendable {
    case datasheet(PhotometryPoint)     // shown as DATASHEET (+ fixture confidence)
    case assumed(String)                // reason, shown as ASSUMED
    case missing                        // shown as MISSING; output 0
}
public struct RenderLight: Sendable {
    public var id: UUID; public var kind: FixtureKind
    public var position: SIMD3<Float>; public var direction: SIMD3<Float>  // unit, beam axis
    public var candela: Float; public var beamDeg: Float                   // on-axis, after dimmer
    public var rgb: SIMD3<Float>; public var panelSizeM: SIMD2<Float>      // linear Rec.709 lum 1; panel only
    public var castsShadows: Bool
    public var shadowMap = true         // false: grips hold it back, but it gets none of the 8 shadow maps
    public var exponent: Float = 0      // grid: cos^n profile; 0 = the kind's own
    public var sourceM: Float = 0.10    // diameter of a spot's emitting opening: sets how soft its shadows are
    public var ies: IESProfile?         // measured web: `candela` is then the peak and the profile gives the shape
    public var directional = false      // the sun: parallel light, `candela` holds lux, `position` only places its shadow camera
    // for the sun, `panelSizeM` is (1 if only apertures let it in, aperture count)

    public init(id: UUID, kind: FixtureKind, position: SIMD3<Float>, direction: SIMD3<Float>, candela: Float, beamDeg: Float, rgb: SIMD3<Float>, panelSizeM: SIMD2<Float>, castsShadows: Bool) {
        self.id = id
        self.kind = kind
        self.position = position
        self.direction = direction
        self.candela = candela
        self.beamDeg = beamDeg
        self.rgb = rgb
        self.panelSizeM = panelSizeM
        self.castsShadows = castsShadows
    }
}
public enum ViewKind: String, Codable, Sendable { case monitor, thirdEye }

public struct Mesh: Sendable {
    public var positions: [SIMD3<Float>]; public var normals: [SIMD3<Float>]; public var indices: [UInt32]
    public var isLines = false          // gizmos, frustum, cones, grid
    public var uvs: [SIMD2<Float>] = []   // textured meshes only; v = 0 at the image top
    public var colors: [SIMD3<Float>] = []   // linear vertex colours of imported scans; they multiply the albedo

    /// After `smoothed()`: the last `between.count` vertices each lie between two earlier ones, and `coarse` draws the mesh without them.
    public var between: [SIMD2<UInt32>] = [], coarse: [UInt32] = []

    public init(positions: [SIMD3<Float>], normals: [SIMD3<Float>], indices: [UInt32], isLines: Bool = false) {
        self.positions = positions
        self.normals = normals
        self.indices = indices
        self.isLines = isLines
    }
}
public enum Material: Sendable {      // emissive: panel faces, fixture lenses; overlay: unlit, third eye
    case diffuse(albedo: SIMD3<Float>), emissive(nits: Float, rgb: SIMD3<Float>), overlay(rgb: SIMD3<Float>)
}
public struct SurfaceMaps: Equatable, Sendable {
    public var albedo: URL; public var normal: URL?; public var alpha: Bool
}
/// How a diffuse material reflects. matte: Lambert.
public enum Surface: Equatable, Sendable {
    case matte, skin, gloss(roughness: Float)

    /// Energy-normalised wrap diffuse; CPU twin of the term in the shader.
    public static func wrapped(_ nDotL: Double, _ w: Double) -> Double { max(0, (nDotL + w) / (1 + w)) / (1 + w) }
}

public struct DrawItem {               // not Sendable: built and used on the main actor
    public var isGizmo = false      // beam cone or frustum: the third eye can hide it
    public var isCameraRig = false  // behind the lens: only in the third eye, but it shadows and the path tracer has it
    public var isShell = false      // a room face: window openings are cut out of it
    public var inward: SIMD3<Float>?   // fixed to a wall that is not drawn from outside: gone with it on that side (tested at cubeCentre)
    public var lightId: UUID?       // what this surface emits is already a light: the path tracer does not count it twice
    public var isHead = false       // fixture and modifier bodies: the path tracer's shadow rays pass
    public var grip: Modifier.GripEffect?   // a board, flag or frame face, for the path tracer
    public var mesh: Mesh; public var transform: simd_float4x4; public var material: Material
    public var views: Set<ViewKind>; public var castsShadow: Bool   // gizmos: [.thirdEye]; set, stands: both
    public var receivesBounce: Bool     // room, character
    public var maps: SurfaceMaps?       // textured albedo; the diffuse albedo then multiplies it
    public var image: ModelTexture?     // the same, for an imported model's decoded base colour
    public var imageNormal: ModelTexture?   // its tangent-space normal map
    public var surface: Surface = .matte
    public var cubeCentre: SIMD3<Float>?   // props: where the ambient bounce cube is gathered

    public init(mesh: Mesh, transform: simd_float4x4, material: Material, views: Set<ViewKind>, castsShadow: Bool, receivesBounce: Bool = false) {
        self.mesh = mesh
        self.transform = transform
        self.material = material
        self.views = views
        self.castsShadow = castsShadow
        self.receivesBounce = receivesBounce
    }
}
