import Foundation
import simd

/// How the monitor and Export Still show the picture. Stored as text in the scene so unknown future values still load.
public enum ColourView: String, CaseIterable, Sendable {
    case scene   // the renderer's own look (tone map), the default
    case log     // the camera's log code values in the camera gamut, as recorded
    case rec709  // log decode + gamut matrix + the app's tone map (analytic, verified curves only)
    case lut     // log code values through the loaded .cube

    public var label: String {
        switch self {
        case .scene: "Scene"
        case .log: "Log"
        case .rec709: "Rec.709 (analytic)"
        case .lut: "Rec.709 LUT"
        }
    }
    /// Shader constant.
    public var gpuIndex: Float { Float(ColourView.allCases.firstIndex(of: self)!) }
}

/// Per scene, optional so older files load. nil everywhere = Scene view, the camera's default recording profile, no noise.
public struct ColourSetup: Codable, Equatable, Sendable {
    public var recording: String?   // RecordingProfile.id; nil = the camera's default
    public var view: String?        // ColourView.rawValue; nil = scene
    public var lutPath: String?     // the .cube the user loaded; the file stays where it is (never in data/)
    public var noise: Bool?         // sensor noise model on; nil = off
    public var grade: ColourGrade?  // Colour page: levels, curves, primaries (before the LUT); nil = none
    public var display: String?     // DisplayPrimaries.rawValue of the output encoding; nil = sRGB (what older scenes got)
    public var whiteBalanceK: Double?  // the light that reads neutral; nil = no balance (what older scenes got)
    public var curve: String?          // "soft" = the softer film curve; nil = the ACES fit (what older scenes got)
    public init(recording: String? = nil, view: String? = nil, lutPath: String? = nil, noise: Bool? = nil, grade: ColourGrade? = nil, display: String? = nil) {
        (self.recording, self.view, self.lutPath, self.noise, self.grade, self.display) = (recording, view, lutPath, noise, grade, display)
    }
    public static let balanceRange = 2000.0...15000
    /// Per-channel gain of the camera's white balance (von Kries in linear Rec.709), and 1 in w for the soft curve.
    /// Light at the balance point keeps its luminance, so exposure on a key at that CCT does not move.
    public var look: SIMD4<Float> {
        var g = SIMD3<Double>(repeating: 1)
        if let k = whiteBalanceK, k.isFinite { g = 1 / simd_max(Colorimetry.rgb(cctK: min(max(k, Self.balanceRange.lowerBound), Self.balanceRange.upperBound)), SIMD3(repeating: 0.02)) }
        return SIMD4(Float(g.x), Float(g.y), Float(g.z), curve == "soft" ? 1 : 0)
    }
    public var displayPrimaries: DisplayPrimaries { DisplayPrimaries(stored: display) }
    public var mode: ColourView { view.flatMap(ColourView.init(rawValue:)) ?? .scene }
}

public struct CameraColour: Sendable {
    public var profiles: [RecordingProfile]
    public var dynamicRangeStops: Double?   // datasheet or third-party claim, see rangeConfidence
    public var nativeIso: [Double]?
    public var rangeConfidence: String?
}

/// data/color/: curves.json (status labels), gamuts.json, camera_log.json (profiles per camera id), noise.json.
public struct ColorData: Sendable {
    public var cameras: [String: CameraColour] = [:]
    public var gamuts: [String: Gamut] = [:]
    public var noise = NoiseParameters()
    public var noiseOverrides: [String: NoiseOverride] = [:]
    public init() {}

    /// Profiles of a body in the catalog's order; empty = no log data for this body.
    public func profiles(_ bodyId: String) -> [RecordingProfile] { cameras[bodyId]?.profiles ?? [] }

    /// The camera's native log: the first profile that has a formula and a gamut.
    public func defaultProfile(_ bodyId: String) -> RecordingProfile? { profiles(bodyId).first { $0.usable } }

    public func profile(_ id: String?, body bodyId: String) -> RecordingProfile? {
        if let id, let p = profiles(bodyId).first(where: { $0.id == id }) { return p }
        return defaultProfile(bodyId)
    }

    /// The view that can actually be shown for this setup: log needs a usable profile, rec709 a VERIFIED one, lut a loaded cube.
    public func effectiveView(_ setup: ColourSetup?, body bodyId: String, lutLoaded: Bool) -> ColourView {
        let want = setup?.mode ?? .scene
        guard want != .scene, let p = profile(setup?.recording, body: bodyId), p.usable else { return .scene }
        switch want {
        case .log: return .log
        case .rec709: return p.status == .verified ? .rec709 : .scene
        case .lut: return lutLoaded ? .lut : .scene
        case .scene: return .scene
        }
    }

    /// Noise for a body at `ei` with the given recording. nil when the camera has no log data (film cameras: grain is not modelled).
    public func noiseModel(body bodyId: String, recording: RecordingProfile?, ei: Double, sensorWidthMm: Double) -> NoiseModel? {
        guard let cam = cameras[bodyId], let curve = recording?.curve ?? defaultProfile(bodyId)?.curve else { return nil }
        var model = NoiseModel.make(noise, clipLinear: curve.clipLinear, rangeStops: cam.dynamicRangeStops,
                                    nativeIso: noiseOverrides[bodyId]?.nativeIso ?? cam.nativeIso, ei: ei, sensorWidthMm: sensorWidthMm)
        if let o = noiseOverrides[bodyId] { model.assumed.append("native ISO from: \(o.source)") }
        return model
    }

    // MARK: Loading

    private struct CurvesFile: Decodable { struct C: Decodable { var name: String; var status: String; var formula: Bool; var source: String }; var curves: [String: C] }
    private struct GamutsFile: Decodable { struct G: Decodable { var name: String; var primaries: [[Double]]; var white: [Double]; var status: String }; var gamuts: [String: G] }
    private struct CameraFile: Decodable {
        struct P: Decodable { var id: String; var menu: String; var curve: String; var gamut: String?; var cameraDataStatus: String; var note: String }
        struct C: Decodable { var profiles: [P]; var dynamicRangeStops: Double?; var nativeIso: [Double]?; var rangeConfidence: String? }
        var cameras: [String: C]
    }
    private struct NoiseFile: Decodable {
        var generic: NoiseParameters
        var overrides: [String: NoiseOverride]?
    }

    /// Never throws; problems go to `issues`, a missing folder just means no camera has log data.
    public static func load(dataDir: URL, issues: inout [CatalogIssue]) -> ColorData {
        var out = ColorData()
        let dir = dataDir.appending(path: "color")
        func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
            let url = dir.appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: url)) }
            catch { issues.append(CatalogIssue(file: "color/\(name)", message: "\(error)")); return nil }
        }
        if let n = read(NoiseFile.self, "noise.json") { out.noise = n.generic; out.noiseOverrides = n.overrides ?? [:] }
        guard let curves = read(CurvesFile.self, "curves.json"), let gamuts = read(GamutsFile.self, "gamuts.json"),
              let cams = read(CameraFile.self, "camera_log.json") else { return out }
        func status(_ s: String) -> ColorStatus { ColorStatus(rawValue: s) ?? .unverified }
        var table: [String: Gamut] = [:]
        for (id, g) in gamuts.gamuts where g.primaries.count == 3 && g.primaries.allSatisfy({ $0.count == 2 }) && g.white.count == 2 {
            table[id] = Gamut(id: id, name: g.name, primaries: g.primaries.map { SIMD2($0[0], $0[1]) }, white: SIMD2(g.white[0], g.white[1]), status: status(g.status))
        }
        out.gamuts = table
        for (bodyId, cam) in cams.cameras {
            var profiles: [RecordingProfile] = []
            for p in cam.profiles {
                let info = curves.curves[p.curve]
                let curve = info?.formula == true ? LogCurve(rawValue: p.curve) : nil
                let gamut = p.gamut.flatMap { table[$0] }
                let st = status(info?.status ?? "UNVERIFIED").and(gamut?.status ?? .unverified)
                profiles.append(RecordingProfile(id: "\(p.curve)/\(p.gamut ?? "none")", menu: p.menu, curveId: p.curve, gamutId: p.gamut, curve: curve, gamut: gamut,
                                                 curveName: info?.name ?? p.curve, status: st, cameraDataStatus: status(p.cameraDataStatus),
                                                 note: p.note, curveSource: info?.source ?? ""))
            }
            // Only cameras with at least one usable profile count as having log data.
            if profiles.contains(where: \.usable) {
                out.cameras[bodyId] = CameraColour(profiles: profiles, dynamicRangeStops: cam.dynamicRangeStops, nativeIso: cam.nativeIso, rangeConfidence: cam.rangeConfidence)
            }
        }
        return out
    }
}
