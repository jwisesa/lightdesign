import Foundation
import simd

// Lens character: what the glass does to the picture beyond focal length and T-stop.
// Physics where it can be computed (iris polygon, oval ratio, cos⁴, cat-eye geometry, ghost positions),
// evidence from app/research/LENS_REFERENCES.md where it exists (blade counts, qualitative flare colour),
// otherwise ASSUMED defaults that say so. Every field has an `Evidence` tag; nothing here is a measurement of a
// particular lens unless the tag says MEASURED.

public enum Evidence: String, Codable, Sendable, Hashable, CaseIterable {
    case measured = "MEASURED", datasheet = "DATASHEET", described = "DESCRIBED", assumed = "ASSUMED"
}

/// Where the out-of-focus disc of an anamorphic lens gets its oval from.
public enum BokehModel: String, Codable, Sendable, Hashable {
    case front    // front anamorphic: the disc is `squeeze` times taller than wide
    case rear     // rear anamorphic (zooms): round discs
    case hybrid   // iris shaped to imitate an oval of `ovalRatio`
}

public struct BreathingPoint: Hashable, Sendable { public var focalMm: Double; public var pct: Double }

public struct LensCharacter: Hashable, Sendable {
    public var family = "Uncharacterised"
    public var note = ""
    /// Per field group: "blades", "bokeh", "cateye", "falloff", "veil", "ghosts", "streaks", "softness", "ca", "distortion", "breathing".
    /// A group that is missing is ASSUMED.
    public var evidence: [String: Evidence] = [:]

    // Bokeh
    public var blades = 9, rounded = 0.7             // rounded: 0 straight blades ... 1 circle
    public var rotationDeg = 0.0
    public var wideOpenShape: Double?                // share of the polygon that shows at the widest stop; nil = rule of thumb
    public var bokehModel = BokehModel.front
    public var ovalRatio: Double?                    // hybrid only
    public var edgeProfile = 0.0                     // -1 soft edge ... +1 bright rim (onion rings)
    public var catEye = 1.0                          // 1: a corner disc is half as thick as a centre disc wide open and clears about 2 stops down
    // Falloff
    public var naturalVignette = true
    public var opticalVignetteStops: Double?         // corner, wide open (negative); nil = the lens series' `vignetteCornerStops`
    public var vignetteSmoothness = 1.0              // 1: quadratic from the centre (existing behaviour); 0: flat, then a steep edge
    public var opticalClearStops = 3.0               // the optical part has gone this many stops below the widest
    // Flare, amounts relative to the family-typical 1.0
    public var veil = 0.25
    public var ghosts = 2, ghostIntensity = 1.0
    public var ghostTint = SIMD3<Double>(1, 1, 1), ghostSpread = 0.0   // spread: 0 one tint, 1 a hue per ghost
    public var streak = 0.35, streakColour = Self.blue, streakLength = 1.0
    // Other traits
    public var cornerSoftness = 0.0                  // blur radius at the corner, share of the image width
    public var lateralCA = 0.0                       // red/blue shift at the corner, share of the image width
    public var distortionK1 = 0.0                    // r' = r(1 + k1 r²), r = 1 at the half-diagonal; + pincushion, - barrel
    public var breathing: [BreathingPoint] = []      // FOV change from infinity to the closest focus, per focal length

    public static let blue = SIMD3<Double>(0.35, 0.55, 1.0), amber = SIMD3<Double>(1.0, 0.62, 0.25), neutral = SIMD3<Double>(1, 1, 1)
    public static let generic = LensCharacter()
    public init() {}

    public func evidence(_ key: String) -> Evidence { evidence[key] ?? .assumed }
    /// At least one group rests on something other than a default.
    public var characterised: Bool { evidence.values.contains { $0 != .assumed } }

    /// FOV change in percent between infinity and the closest focus at `focalMm`; nil without a number.
    public func breathingPct(atMm f: Double) -> Double? {
        guard let first = breathing.first else { return nil }
        guard let last = breathing.last, breathing.count > 1 else { return first.pct }
        if f <= first.focalMm { return first.pct }
        if f >= last.focalMm { return last.pct }
        for (a, b) in zip(breathing, breathing.dropFirst()) where f <= b.focalMm {
            return a.pct + (b.pct - a.pct) * (f - a.focalMm) / (b.focalMm - a.focalMm)
        }
        return last.pct
    }

    /// One line for the inspector: the blade count and flare tags, and what is a guess.
    public var evidenceLine: String {
        let blades = "Blades: \(blades) \(evidence("blades").rawValue)"
        let flare = ["veil", "ghosts", "streaks"].map { evidence($0) }.min { rank($0) < rank($1) } ?? .assumed
        let guessed = Self.groups.filter { evidence($0) == .assumed }
        return "\(blades); flare \(flare.rawValue)" + (guessed.isEmpty ? "" : "; ASSUMED: " + guessed.joined(separator: ", "))
    }
    private func rank(_ e: Evidence) -> Int { Evidence.allCases.firstIndex(of: e) ?? 3 }
    public static let groups = ["blades", "bokeh", "cateye", "falloff", "veil", "ghosts", "streaks", "softness"]
}

/// The scene's lens character settings. Absent in older scene files.
public struct LensSetup: Codable, Equatable, Sendable {
    public var enabled: Bool?      // nil: on when the lens is characterised (has data beyond defaults)
    public var flare: Double?      // 0...1, nil = `defaultFlare`
    public var blades: Int?        // comparison renders: replaces the blade count
    public static let defaultFlare = 0.5   // conservative: half of the family-typical amount
    public init(enabled: Bool? = nil, flare: Double? = nil, blades: Int? = nil) { (self.enabled, self.flare, self.blades) = (enabled, flare, blades) }
}

// MARK: - Maths

public enum Aperture {
    /// Iris outline as a radius at `theta` (vertex of the polygon at `rotation`), scaled so the opening has the area of a unit circle.
    /// `polygon` 0...1 blends the circle (0) into the straight-blade regular polygon (1).
    public static func radius(theta: Double, blades n: Int, polygon: Double, rotation: Double = 0) -> Double {
        guard n > 2, polygon > 0 else { return 1 }
        let side = 2 * Double.pi / Double(n)
        let from = theta - rotation
        let local = from - side * floor(from / side) - side / 2
        let poly = cos(side / 2) / cos(local)       // circumradius 1
        return areaScale(blades: n, polygon: polygon) * (polygon * poly + 1 - polygon)
    }

    /// The factor that keeps the opening's area at π whatever the shape: a polygon of the same T-stop passes the same light.
    public static func areaScale(blades n: Int, polygon w: Double) -> Double {
        guard n > 2, w > 0 else { return 1 }
        let a = Double.pi / Double(n), N = Double(n)
        let p2 = N * cos(a) * cos(a) * 2 * tan(a)                  // ∫ P² dθ
        let p1 = N * cos(a) * 2 * log(1 / cos(a) + tan(a))          // ∫ P dθ
        let twice = w * w * p2 + 2 * w * (1 - w) * p1 + (1 - w) * (1 - w) * 2 * Double.pi   // 2 × area / n²
        return (2 * Double.pi / twice).squareRoot()
    }

    /// Share of the polygon that shows at `stopsDown` below the widest stop: the open iris is clipped by the barrel, so wide open the disc
    /// is mostly round. Rule of thumb (LENS_REFERENCES 5d), ASSUMED: straight blades with N ≤ 9 are polygonal about 1 stop down,
    /// rounded blades or N ≥ 14 about 2 stops (or never).
    public static func visibility(stopsDown: Double, blades n: Int, rounded: Double, wideOpen: Double?) -> Double {
        let many = n >= 14 || rounded >= 0.5
        let floor = wideOpen ?? (many ? 0 : 0.6)
        let full = many ? 2.0 : 1.0
        let t = min(max(stopsDown / full, 0), 1)
        return floor + (1 - floor) * t * t * (3 - 2 * t)
    }

    /// Polygon weight in `radius`: straight blades only, and only as far as the iris shows.
    public static func polygonWeight(_ c: LensCharacter, stopsDown: Double) -> Double {
        (1 - c.rounded) * visibility(stopsDown: stopsDown, blades: c.blades, rounded: c.rounded, wideOpen: c.wideOpenShape)
    }

    /// Height/width of an out-of-focus disc on the desqueezed picture.
    public static func ovalRatio(squeeze: Double, model: BokehModel, hybridRatio: Double?) -> Double {
        guard squeeze > 1.0001 else { return 1 }
        switch model {
        case .front: return squeeze
        case .rear: return 1
        case .hybrid: return hybridRatio ?? 2
        }
    }
}

public enum CatEye {
    /// Corner displacement of the two clipping rims, in widest-pupil radii, at `rn` (0 centre ... 1 half-diagonal).
    public static func displacement(rn: Double, catEye: Double) -> Double { 0.5 * catEye * rn }
    /// Pupil radius, widest = 1: the area halves per stop.
    public static func pupilScale(stopsDown: Double) -> Double { pow(2, -max(stopsDown, 0) / 2) }

    /// Inside the highlight of a point at radial direction `e` (unit), for a point `u` from its centre in pupil radii:
    /// the pupil (radius 1) cut by two rims of radius `1/Ra` centred ±δ/Ra along `e`.
    public static func contains(_ u: SIMD2<Double>, e: SIMD2<Double>, rn: Double, catEye: Double, stopsDown: Double) -> Bool {
        let ra = pupilScale(stopsDown: stopsDown), d = displacement(rn: rn, catEye: catEye) / ra, rb = 1 / ra
        return simd_length(u) <= 1 && simd_length(u - d * e) <= rb && simd_length(u + d * e) <= rb
    }

    /// Stops below the widest at which a highlight at `rn` is no longer clipped: pupil + displacement fit inside the rim.
    public static func clearsAtStops(rn: Double, catEye: Double) -> Double {
        let ra = 1 - displacement(rn: rn, catEye: catEye)
        return ra >= 1 ? 0 : -2 * log2(max(ra, 1e-6))
    }
}

public enum Falloff {
    /// cos⁴ of the field angle: natural vignetting, not cured by stopping down.
    public static func cos4(angleDeg: Double) -> Double { pow(cos(angleDeg * .pi / 180), 4) }
    /// Stops of natural falloff at x,y in -1...1 of the picture: -4·log2(sqrt(1 + kx x² + ky y²)); kx = (w/2f)² … (see `Optics.vignette`).
    public static func naturalStops(kx: Double, ky: Double, x: Double, y: Double) -> Double { -2 * log2(1 + kx * x * x + ky * y * y) }
    /// Share of the optical part still present `stopsDown` below the widest stop.
    public static func opticalClearance(stopsDown: Double, clearStops: Double) -> Double { max(0, 1 - max(stopsDown, 0) / max(clearStops, 0.01)) }
    /// Exponent of the radial profile of the optical part: 2 at smoothness 1 (the old quadratic), up to 6 at 0.
    public static func exponent(smoothness: Double) -> Double { 2 + 4 * (1 - min(max(smoothness, 0), 1)) }
}

public enum Flare {
    /// Ghost k lies on the line through the source and the image centre at `scale` times the source's offset (negative: the far side).
    public static let ghostScales: [Double] = [-0.45, -1.35, 0.7, -2.4]
    public static let ghostRadii: [Double] = [0.035, 0.06, 0.025, 0.09]   // share of the image width, ASSUMED
    public static func ghostPosition(source: SIMD2<Double>, scale: Double) -> SIMD2<Double> { source * scale }
}

// MARK: - Per-frame settings

/// What the final pass needs for one frame of one lens, already in shader units.
public struct LensFrame: Equatable, Sendable {
    public var lens: SIMD4<Float>        // blades, rotation rad, disc width/height, 0
    public var bokeh: SIMD4<Float>       // polygon weight, area scale, edge profile, 0
    public var cat: SIMD4<Float>         // pupil scale, corner displacement, 0, 0
    public var vignette: SIMD4<Float>    // optical kx, ky, stops (after clearance), mode 3
    public var fall: SIMD4<Float>        // natural kx, ky, optical exponent, natural on
    public var traits: SIMD4<Float>      // corner blur px, CA px, k1, 0
    public var flare0: SIMD4<Float>      // veil, ghosts, ghost intensity, streak
    public var flare1: SIMD4<Float>      // ghost tint rgb, spread
    public var flare2: SIMD4<Float>      // streak rgb, streak length
    public var focalMm: Double           // after breathing
    public var flareOn: Bool

    public static func build(character c: LensCharacter, lens: LensSeries, camera: CameraRig, picture: SensorMode, setup: LensSetup?, widthPx: Int) -> LensFrame? {
        guard setup?.enabled ?? c.characterised else { return nil }
        var c = c
        if let b = setup?.blades { (c.blades, c.rounded, c.wideOpenShape, c.catEye) = (min(max(b, 3), 24), 0, 1, 0) }   // a comparison: straight blades, always shown, no cat-eye
        let f = camera.focalMm, widest = lens.widest(atMm: f)
        let stopsDown = max(0, 2 * log2(camera.tStop / widest))
        let polygon = Aperture.polygonWeight(c, stopsDown: stopsDown)
        let oval = Aperture.ovalRatio(squeeze: lens.squeeze, model: c.bokehModel, hybridRatio: c.ovalRatio)
        let w = picture.widthMm / 2, h = picture.heightMm / 2
        let optical = (c.opticalVignetteStops ?? lens.vignetteCornerStops ?? 0) * Falloff.opticalClearance(stopsDown: stopsDown, clearStops: c.opticalClearStops)
        let flare = min(max(setup?.flare ?? LensSetup.defaultFlare, 0), 1)
        let width = Double(widthPx)
        // breathing: the FOV widens toward the closest focus as 1/(s - f), scaled to the family number at the closest focus
        var focal = f
        if let pct = c.breathingPct(atMm: f), pct != 0 {
            let near = (lens.closeFocus(atMm: f) ?? 0.9) * 1000, s = camera.focusM * 1000
            if s > f, near > f { focal = f * (1 - pct / 100 * min((1 / (s - f)) / (1 / (near - f)), 1)) }
        }
        let streak = lens.squeeze > 1.0001 ? c.streak : 0
        return LensFrame(
            lens: [Float(c.blades), Float(c.rotationDeg * .pi / 180), Float(1 / oval), 0],
            bokeh: [Float(polygon), Float(Aperture.areaScale(blades: c.blades, polygon: polygon)), Float(c.edgeProfile), 0],
            cat: [Float(CatEye.pupilScale(stopsDown: stopsDown)), Float(0.5 * c.catEye), 0, 0],
            vignette: [Float(w * w / (w * w + h * h)), Float(h * h / (w * w + h * h)), Float(optical), 3],
            fall: [Float(pow(w / f, 2)), Float(pow(h / f, 2)), Float(Falloff.exponent(smoothness: c.vignetteSmoothness)), c.naturalVignette ? 1 : 0],
            traits: [Float(c.cornerSoftness * width), Float(c.lateralCA * width), Float(c.distortionK1), 0],
            flare0: [Float(c.veil * flare), Float(c.ghosts), Float(c.ghostIntensity * flare), Float(streak * flare)],
            flare1: [Float(c.ghostTint.x), Float(c.ghostTint.y), Float(c.ghostTint.z), Float(c.ghostSpread)],
            flare2: [Float(c.streakColour.x), Float(c.streakColour.y), Float(c.streakColour.z), Float(c.streakLength)],
            focalMm: focal, flareOn: flare > 0)
    }
}

// MARK: - data/lens_character.json

private struct RawCharacter: Decodable {
    var family: String?; var note: String?; var evidence: [String: String]?
    var blades: Int?; var rounded: Double?; var rotationDeg: Double?; var wideOpenShape: Double?
    var bokehModel: String?; var ovalRatio: Double?; var edgeProfile: Double?; var catEye: Double?
    var naturalVignette: Bool?; var opticalVignetteStops: Double?; var vignetteSmoothness: Double?; var opticalClearStops: Double?
    var veil: Double?; var ghosts: Int?; var ghostIntensity: Double?; var ghostTint: [Double]?; var ghostSpread: Double?
    var streak: Double?; var streakColour: [Double]?; var streakLength: Double?
    var cornerSoftness: Double?; var lateralCA: Double?; var distortionK1: Double?; var breathing: [[Double]]?

    var character: LensCharacter {
        var c = LensCharacter()
        c.family = family ?? c.family; c.note = note ?? ""
        c.evidence = (evidence ?? [:]).compactMapValues { Evidence(rawValue: $0.uppercased()) }
        c.blades = min(max(blades ?? c.blades, 3), 24); c.rounded = min(max(rounded ?? c.rounded, 0), 1)
        c.rotationDeg = rotationDeg ?? 0; c.wideOpenShape = wideOpenShape.map { min(max($0, 0), 1) }
        c.bokehModel = bokehModel.flatMap(BokehModel.init(rawValue:)) ?? .front
        c.ovalRatio = ovalRatio.flatMap { $0 >= 1 ? $0 : nil }
        c.edgeProfile = min(max(edgeProfile ?? 0, -1), 1); c.catEye = min(max(catEye ?? c.catEye, 0), 3)
        c.naturalVignette = naturalVignette ?? true; c.opticalVignetteStops = opticalVignetteStops.map { min($0, 0) }
        c.vignetteSmoothness = vignetteSmoothness ?? 1; c.opticalClearStops = max(opticalClearStops ?? 3, 0.1)
        c.veil = min(max(veil ?? c.veil, 0), 3); c.ghosts = min(max(ghosts ?? c.ghosts, 0), Flare.ghostScales.count)
        c.ghostIntensity = min(max(ghostIntensity ?? 1, 0), 5); c.ghostSpread = min(max(ghostSpread ?? 0, 0), 1)
        func rgb(_ a: [Double]?) -> SIMD3<Double>? { a.flatMap { $0.count == 3 ? SIMD3($0[0], $0[1], $0[2]) : nil } }
        c.ghostTint = rgb(ghostTint) ?? c.ghostTint; c.streakColour = rgb(streakColour) ?? c.streakColour
        c.streak = min(max(streak ?? c.streak, 0), 3); c.streakLength = min(max(streakLength ?? 1, 0.1), 3)
        c.cornerSoftness = min(max(cornerSoftness ?? 0, 0), 0.01); c.lateralCA = min(max(lateralCA ?? 0, 0), 0.005)
        c.distortionK1 = min(max(distortionK1 ?? 0, -0.5), 0.5)
        c.breathing = (breathing ?? []).compactMap { $0.count == 2 ? BreathingPoint(focalMm: $0[0], pct: $0[1]) : nil }.sorted { $0.focalMm < $1.focalMm }
        return c
    }
}

public enum LensCharacterFile {
    /// `{"by_lens_id": {id: {...}}}`; anything unreadable leaves the lens uncharacterised. Returns the problems.
    public static func load(_ url: URL) -> (byId: [String: LensCharacter], problems: [String]) {
        guard let data = try? Data(contentsOf: url) else { return ([:], []) }
        struct File: Decodable { var by_lens_id: [String: RawCharacter] }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return ([:], ["unreadable, lenses stay uncharacterised"]) }
        return (file.by_lens_id.mapValues(\.character), [])
    }
}
