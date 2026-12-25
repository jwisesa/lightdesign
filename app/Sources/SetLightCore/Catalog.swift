import Foundation

/// Decodes one array element on its own, so a malformed entry costs one issue, not the whole file.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    let error: String?

    init(from decoder: any Decoder) throws {
        do {
            value = try T(from: decoder)
            error = nil
        } catch {
            value = nil
            self.error = String(describing: error)
        }
    }
}

public extension Catalog {
    /// What the catalog list offers: fixtures with published photometry. The rest stay in `fixtures`, so scenes that already use one still load.
    var listed: [FixtureSpec] { fixtures.filter { !($0.photometry ?? []).isEmpty } }
}

/// Fixture files are either a top-level array or {"fixtures": [...]}.
private struct FixtureObject: Decodable {
    let fixtures: [Lossy<FixtureSpec>]
}

private struct RawCamera: Decodable {
    struct Mode: Decodable { var name: String; var w: Int?; var h: Int?; var sw: Double?; var sh: Double?; var d: Int?; var src: String? }
    var id: String; var brand: String; var name: String; var modes: [Mode]

    var body: CameraBody {
        func usable(_ m: Mode) -> Bool { (m.sw ?? 0) > 0 && (m.sh ?? 0) > 0 }
        return CameraBody(id: id, brand: brand, model: name,
                          modes: modes.filter(usable).map {
                              SensorMode(name: $0.name, widthMm: $0.sw!, heightMm: $0.sh!, pxW: $0.w, pxH: $0.h,
                                         sourceUrl: $0.src, flagged: $0.d.map { $0 != 0 })
                          },
                          unusableModes: modes.filter { !usable($0) }.map(\.name))
    }
}

private struct RawLens: Decodable {
    var id: String; var brand: String; var name: String
    var squeeze: Double?; var ic: Double?; var fmt: String?; var kind: String?; var note: String?; var src: String?

    var series: LensSeries {
        let parsed = LensName.parse(name)
        return LensSeries(id: id, name: name, focalsMm: parsed.focalsMm ?? LensSeries.generic.focalsMm,
                          tStop: parsed.tStop ?? LensSeries.generic.tStop, status: "database", brand: brand,
                          squeeze: squeeze.flatMap { $0 > 0 ? $0 : nil } ?? 1, imageCircleMm: ic, format: fmt, kind: kind,
                          note: note, sourceUrl: src, focalsAssumed: parsed.focalsMm == nil, tStopAssumed: parsed.tStop == nil)
    }
}

/// data/desqueeze/lens-focals.json: focal lengths and T-stops per series id.
private struct FocalFile: Decodable {
    struct Series: Decodable {
        struct Lens: Decodable { var f: String?; var t: String? }
        var status: String?; var lenses: [Lens]; var src: [String]?
    }
    var checked: String?; var series: [String: Series]
}

private extension LensSeries {
    /// Both ends of a zoom and the common focal lengths inside it.
    static func stations(_ a: Double, _ b: Double) -> Set<Double> {
        Set([a, b] + [18, 25, 35, 50, 85, 135, 180].filter { $0 > a && $0 < b })
    }

    /// Adds what an extended file knows. A stop or fact already here is kept, so a saved scene reads the same.
    mutating func fill(_ x: ExtendedLens) {
        if focalsAssumed { (focalsMm, stopsByFocal) = ([], [:]) }
        var focals = Set(focalsMm)
        // of two lenses with one focal length, the faster: its close focus belongs to that stop
        for l in x.lenses.sorted(by: { ($0.t ?? 99) < ($1.t ?? 99) }) where l.f > 0 {
            let mm = l.to.map { Self.stations(l.f, max(l.f, $0)) } ?? [l.f]
            focals.formUnion(mm)
            if let to = l.to, to > l.f { zooms.append(Zoom(range: l.f...to, tStop: l.t, closeM: l.close)) }
            for f in mm {
                if stopsByFocal[f] == nil { stopsByFocal[f] = l.t }
                if closeByFocal[f] == nil { closeByFocal[f] = l.close }
            }
        }
        (focalsMm, focalsAssumed) = (focals.sorted(), focals.isEmpty)
        if focals.isEmpty { focalsMm = Self.generic.focalsMm }
        if let widest = stopsByFocal.values.min() { tStop = widest }
        tStopAssumed = focals.isEmpty || focals.contains { stopsByFocal[$0] == nil }
        closeFrom = closeFrom ?? x.closeFrom
        mount = mount ?? x.mounts
        if imageCircleMm == nil { imageCircleMm = x.ic }
    }

    /// A value the file does not give ("?", null) keeps what the series name said, still flagged ASSUMED.
    mutating func apply(_ data: FocalFile.Series, checked: String) {
        var focals: Set<Double> = [], stops: [Double: Double] = [:], unknownStop = false
        for lens in data.lenses {
            let ends = (lens.f ?? "").prefix { "0123456789.-".contains($0) }.split(separator: "-").compactMap { Double($0) }
            guard let a = ends.first, a > 0 else { continue }
            let b = max(ends.last ?? a, a)   // zoom: both ends plus common values inside
            let mm = Self.stations(a, b)
            focals.formUnion(mm)
            let t = (lens.t ?? "").split(separator: "-").compactMap { Double($0) }.filter { $0 > 0 }
            if t.isEmpty { unknownStop = true; continue }
            // A ramping zoom "2.9-3.5": the slower stop at the long end only.
            for f in mm { let stop = f == b && b > a ? t.last! : t.first!; stops[f] = min(stops[f] ?? stop, stop) }
        }
        if !focals.isEmpty { focalsMm = focals.sorted(); focalsAssumed = false }
        if let widest = stops.values.min() { tStop = widest; stopsByFocal = stops; tStopAssumed = unknownStop }
        let status = ["R": "checked against maker", "K": "focal lengths from maker, T-stops not checked",
                      "L": "from web sources, not checked against maker", "P": "partial", "S": "sources disagree"][data.status ?? ""]
        dataStatus = status.map { "\($0) (\(checked))" }
        sourceUrl = data.src?.first ?? sourceUrl
    }
}

/// data/lenses_extended.json and data/local/lenses.json, written by tools_scripts/build_extended_optics.py.
private struct ExtendedLens: Decodable {
    struct Lens: Decodable { var f: Double; var to, t, close: Double? }
    var id, brand, name, kind: String
    var anamorphic: Bool?; var squeeze, ic: Double?; var fmt, mounts, stop, closeFrom, src, read: String?; var unchecked: Bool?
    var lenses: [Lens]

    var series: LensSeries {
        var s = LensSeries(id: id, name: name, focalsMm: [], tStop: LensSeries.generic.tStop, status: "database", brand: brand,
                           squeeze: squeeze.flatMap { $0 > 0 ? $0 : nil } ?? 1, imageCircleMm: ic, format: fmt, kind: kind, sourceUrl: src,
                           focalsAssumed: true, tStopAssumed: true)
        s.fStopsOnly = stop == "F"
        s.squeezeUnknown = anamorphic == true && squeeze == nil
        s.dataStatus = (unchecked == true ? "not checked against maker" : "read from the source page") + (read.map { " (\($0))" } ?? "")
        s.fill(self)
        return s
    }
}
private struct ExtendedLensFile: Decodable { var series: [Lossy<ExtendedLens>] }

/// data/cameras_extended.json, by the same script. Without `name` the entry fills in a body the catalog already has.
private struct ExtendedCamera: Decodable {
    struct Mode: Decodable { var name: String; var w, h: Int?; var sw, sh, fps: Double?; var swU, fpsU: Bool?; var src: String? }
    var id: String; var brand, name, mount, log, src, confidence: String?; var iso: [Double]?; var dr: Double?
    var modes: [Mode]

    func fill(_ b: inout CameraBody) {
        (b.mount, b.logCurve, b.dynamicRangeStops, b.infoUrl, b.infoConfidence) = (mount, log, dr, src, confidence)
        b.baseIso = iso.flatMap { $0.isEmpty ? nil : $0 }
        for m in modes {
            if let i = b.modes.firstIndex(where: { $0.name == m.name }) {
                (b.modes[i].maxFps, b.modes[i].maxFpsAssumed) = (m.fps, m.fpsU)
            } else if let w = m.sw, let h = m.sh, w > 0, h > 0 {
                var s = SensorMode(name: m.name, widthMm: w, heightMm: h, pxW: m.w, pxH: m.h, sourceUrl: m.src)
                (s.sizeAssumed, s.maxFps, s.maxFpsAssumed) = (m.swU, m.fps, m.fpsU)
                b.modes.append(s)
            }
        }
    }
}
private struct ExtendedCameraFile: Decodable {
    struct Omitted: Decodable { var name, reason: String }
    var cameras: [Lossy<ExtendedCamera>]; var omitted: [Omitted]?
}

/// An entry of data/lenses.json: our own generic series.
private struct GenericLens: Decodable {
    var id: String; var name: String; var focalsMm: [Double]; var tStop: Double
    var fStop: Double?; var closeFocusM: Double?; var status: String
    var anamorphicSqueeze: Double?; var apertureBlades: Int?; var bladeRotationDeg: Double?; var vignetteCornerStops: Double?

    var series: LensSeries {
        var s = LensSeries(id: id, name: name, focalsMm: focalsMm, tStop: tStop, fStop: fStop, closeFocusM: closeFocusM, status: status,
                           squeeze: anamorphicSqueeze.flatMap { $0 > 0 ? $0 : nil } ?? 1, focalsAssumed: true, tStopAssumed: true)
        (s.apertureBlades, s.bladeRotationDeg, s.vignetteCornerStops) = (apertureBlades, bladeRotationDeg, vignetteCornerStops)
        return s
    }
}

public extension LensSeries {
    /// A focal range in the name ("24-70mm").
    // ponytail: read from the name, and a series of two zooms spans both; a data flag if that ever matters
    var isZoom: Bool { kind == "zoom" || name.contains(/\d{2,3}-\d{2,3}/) }

    /// Not from any database. Also what scene files written before the lens database refer to.
    static let generic = LensSeries(id: "generic-prime-t2", name: "Generic spherical primes", focalsMm: [18, 25, 35, 50, 85, 135],
                                    tStop: 2, status: "generic", focalsAssumed: true, tStopAssumed: true).withoutSphericalFalloff

    /// PHASE2 F test 4: a spherical catalog lens with no vignette data renders as it did before lens character (0 stops).
    var withoutSphericalFalloff: LensSeries {
        var l = self
        if l.squeeze == 1 && l.vignetteCornerStops == nil { l.vignetteCornerStops = 0 }
        return l
    }
}

/// Focal lengths and T-stop where a series name states them; nil where it does not.
public enum LensName {
    public static func parse(_ name: String) -> (focalsMm: [Double]?, tStop: Double?) {
        var focals: Set<Double> = []
        // Zoom ranges "28-85mm", "(19-45, 28-100)": both ends, plus common values inside the range.
        for m in name.matches(of: /(?:^|[ (])(\d{2,3})-(\d{2,3})(?:mm)?(?=[ ,)]|$)/) {
            guard let a = Double(m.1), let b = Double(m.2), a < b else { continue }
            focals.formUnion([a, b] + [18, 25, 35, 50, 85, 135, 180].filter { $0 > a && $0 < b })
        }
        // Primes "35mm", "50/70mm".
        for m in name.matches(of: /(?:^|[ (])(\d{2,3}(?:\/\d{2,3})*)mm/) {
            focals.formUnion(m.1.split(separator: "/").compactMap { Double($0) })
        }
        let stops = name.matches(of: /(?:^|[ (])T(\d(?:\.\d+)?)/).compactMap { Double($0.1) }
        return (focals.isEmpty ? nil : focals.sorted(), stops.min())
    }
}

public extension Catalog {
    func body(_ rig: CameraRig) -> CameraBody? { cameras.first { $0.id == rig.bodyId } }
    func lens(_ rig: CameraRig) -> LensSeries? { lenses.first { $0.id == rig.lensId } }

    /// The physical sensor area in use. Falls back to full frame, assumed.
    func sensor(_ rig: CameraRig) -> SensorMode {
        let body = body(rig) ?? cameras.first
        return body?.modes.first { $0.name == rig.sensorMode } ?? body?.modes.first
            ?? SensorMode(name: "assumed full frame", widthMm: 36, heightMm: 24)
    }

    /// The desqueezed picture: the sensor with its width multiplied by the lens squeeze. Drives FOV and monitor aspect.
    func imageSensor(_ rig: CameraRig) -> SensorMode {
        var s = sensor(rig)
        s.widthMm *= lens(rig)?.squeeze ?? 1
        return s
    }

    /// Non-nil when the lens image circle does not reach the sensor corners.
    func coverageWarning(_ rig: CameraRig) -> String? {
        let diagonal = sensor(rig).diagonalMm
        guard let circle = lens(rig)?.imageCircleMm, circle < diagonal - 0.1 else { return nil }
        return String(format: "Vignetting: image circle %.1f mm is smaller than the %.1f mm sensor diagonal", circle, diagonal)
    }
}

public extension Catalog {
    /// `load`, then every body and series of the extended files: new ones, and what they add to those already there.
    /// data/local is this Mac's own and not in the repository, so it may be missing.
    static func loadExtended(dataDir: URL) -> Catalog {
        var c = load(dataDir: dataDir)
        // cast members that may not be redistributed; make_dist.sh does not copy data/local
        c.characters += CharacterAsset.load(dir: dataDir.appending(path: "local/characters"), &c.issues)
        func read<T: Decodable>(_ type: T.Type, _ file: String) -> T? {
            let url = dataDir.appending(path: file)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: url)) }
            catch { c.issues.append(CatalogIssue(file: file, message: "\(error)")); return nil }
        }
        let cameraFile = "cameras_extended.json"
        if let file = read(ExtendedCameraFile.self, cameraFile) {
            for entry in file.cameras {
                guard let x = entry.value else { c.issues.append(CatalogIssue(file: cameraFile, message: entry.error ?? "unreadable entry")); continue }
                if let i = c.cameras.firstIndex(where: { $0.id == x.id }) {
                    x.fill(&c.cameras[i])
                } else if let brand = x.brand, let name = x.name {
                    var b = CameraBody(id: x.id, brand: brand, model: name, modes: [])
                    x.fill(&b)
                    if !b.modes.isEmpty { c.cameras.append(b) }
                }
            }
            for (reason, group) in Dictionary(grouping: file.omitted ?? [], by: \.reason).sorted(by: { $0.key < $1.key }) {
                c.issues.append(CatalogIssue(file: cameraFile, message: "\(group.count) cameras not offered, \(reason): \(group.map(\.name).joined(separator: ", "))"))
            }
        }
        for lensFile in ["lenses_extended.json", "local/lenses.json"] {
            for entry in read(ExtendedLensFile.self, lensFile)?.series ?? [] {
                guard let x = entry.value else { c.issues.append(CatalogIssue(file: lensFile, message: entry.error ?? "unreadable entry")); continue }
                if let i = c.lenses.firstIndex(where: { $0.id == x.id }) { c.lenses[i].fill(x) } else { c.lenses.append(x.series.withoutSphericalFalloff) }
            }
        }
        return c
    }

    /// Never throws; bad files/entries become `issues`.
    static func load(dataDir: URL) -> Catalog {
        var issues: [CatalogIssue] = []

        var cameras: [CameraBody] = []
        let cameraFile = "desqueeze/cameras.json"
        for raw in readArray(RawCamera.self, dataDir.appending(path: cameraFile), file: cameraFile, &issues) {
            let body = raw.body
            for name in body.unusableModes {
                issues.append(CatalogIssue(file: cameraFile, message: "\(body.model): mode '\(name)' has no sensor size, dropped"))
            }
            if body.modes.isEmpty {
                issues.append(CatalogIssue(file: cameraFile, message: "\(body.model): no usable sensor mode, body dropped"))
            } else {
                cameras.append(body)
            }
        }

        var fixtures: [FixtureSpec] = []
        let fixtureDir = dataDir.appending(path: "fixtures")
        FixtureShape.meshDir = dataDir.appending(path: "fixture_meshes")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: fixtureDir.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.sorted()
        if names.isEmpty { issues.append(CatalogIssue(file: "fixtures", message: "no fixture files found")) }
        for name in names {
            fixtures += readFixtures(fixtureDir.appending(path: name), file: "fixtures/\(name)", &issues)
        }

        let lensFile = "desqueeze/lenses.json"
        let genericFile = "lenses.json"
        let generic = FileManager.default.fileExists(atPath: dataDir.appending(path: genericFile).path)
            ? readArray(GenericLens.self, dataDir.appending(path: genericFile), file: genericFile, &issues).map(\.series) : []
        var database = readArray(RawLens.self, dataDir.appending(path: lensFile), file: lensFile, &issues).map(\.series)
        let focalFile = "desqueeze/lens-focals.json"
        let focalURL = dataDir.appending(path: focalFile)
        if FileManager.default.fileExists(atPath: focalURL.path) {
            if let file = (try? Data(contentsOf: focalURL)).flatMap({ try? JSONDecoder().decode(FocalFile.self, from: $0) }) {
                for i in database.indices {
                    if let series = file.series[database[i].id] { database[i].apply(series, checked: file.checked ?? "date unknown") }
                }
            } else {
                issues.append(CatalogIssue(file: focalFile, message: "unreadable, focal lengths and T-stops stay ASSUMED"))
            }
        }
        var lenses = [LensSeries.generic] + (generic.filter { $0.id != LensSeries.generic.id } + database).map(\.withoutSphericalFalloff)
        let characterFile = "lens_character.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: characterFile).path) {
            let loaded = LensCharacterFile.load(dataDir.appending(path: characterFile))
            for p in loaded.problems { issues.append(CatalogIssue(file: characterFile, message: p)) }
            for i in lenses.indices { if let c = loaded.byId[lenses[i].id] { lenses[i].character = c } }
        }
        let characters = CharacterAsset.load(dir: dataDir.appending(path: "characters"), &issues)
        var catalog = Catalog(fixtures: fixtures, cameras: cameras, lenses: lenses, issues: issues)
        catalog.characters = characters
        catalog.colour = ColorData.load(dataDir: dataDir, issues: &catalog.issues)
        catalog.props = PropAsset.load(dir: dataDir.appending(path: "props"), &catalog.issues)
        catalog.scans = PropAsset.load(dir: dataDir.appending(path: "people_scans"), &catalog.issues)
        let locationFile = "locations.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: locationFile).path) {
            catalog.locations = readArray(LocationPreset.self, dataDir.appending(path: locationFile), file: locationFile, &catalog.issues)
        }
        let sceneFile = "scenes.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: sceneFile).path) {
            catalog.scenes = readArray(ScenePreset.self, dataDir.appending(path: sceneFile), file: sceneFile, &catalog.issues)
        }
        let materialFile = "materials.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: materialFile).path) {
            catalog.materials = readArray(SurfaceMaterial.self, dataDir.appending(path: materialFile), file: materialFile, &catalog.issues).compactMap { m in
                guard m.mean.count == 3, m.mean.allSatisfy({ $0 > 0 }), (0.01...1).contains(m.reflectance), m.tileM ?? 1 > 0.01 else {
                    catalog.issues.append(CatalogIssue(file: materialFile, message: "\(m.id): mean, reflectance or tile size out of range"))
                    return nil
                }
                var m = m
                m.directory = m.folder.map { dataDir.appending(path: "textures/\($0)") }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
                return m
            }
            SurfaceMaterial.register(catalog.materials)
        }
        let modifierFile = "modifiers.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: modifierFile).path) {
            catalog.modifiers = readArray(Modifier.self, dataDir.appending(path: modifierFile), file: modifierFile, &catalog.issues)
        }
        let standFile = "stands.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: standFile).path) {
            catalog.stands = readArray(Stand.self, dataDir.appending(path: standFile), file: standFile, &catalog.issues)
        }
        let bodyFile = "camera_bodies.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: bodyFile).path) {
            catalog.cameraShapes = readArray(CameraShape.self, dataDir.appending(path: bodyFile), file: bodyFile, &catalog.issues)
        }
        let gearFile = "gear.json"
        if FileManager.default.fileExists(atPath: dataDir.appending(path: gearFile).path) {
            catalog.gear = readArray(GearItem.self, dataDir.appending(path: gearFile), file: gearFile, &catalog.issues)
        }
        return catalog
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    private static func readArray<T: Decodable>(_ type: T.Type, _ url: URL, file: String, _ issues: inout [CatalogIssue]) -> [T] {
        guard let data = try? Data(contentsOf: url) else {
            issues.append(CatalogIssue(file: file, message: "file not found or unreadable"))
            return []
        }
        guard let items = try? decoder.decode([Lossy<T>].self, from: data) else {
            issues.append(CatalogIssue(file: file, message: "not a JSON array"))
            return []
        }
        return collect(items, file: file, &issues)
    }

    private static func readFixtures(_ url: URL, file: String, _ issues: inout [CatalogIssue]) -> [FixtureSpec] {
        guard let data = try? Data(contentsOf: url) else {
            issues.append(CatalogIssue(file: file, message: "file not found or unreadable"))
            return []
        }
        let items: [Lossy<FixtureSpec>]
        if let list = try? decoder.decode([Lossy<FixtureSpec>].self, from: data) {
            items = list
        } else if let object = try? decoder.decode(FixtureObject.self, from: data) {
            items = object.fixtures
        } else {
            issues.append(CatalogIssue(file: file, message: "neither a JSON array nor {\"fixtures\": [...]}"))
            return []
        }
        return collect(items, file: file, &issues)
    }

    private static func collect<T: Decodable>(_ items: [Lossy<T>], file: String, _ issues: inout [CatalogIssue]) -> [T] {
        var out: [T] = []
        for (i, item) in items.enumerated() {
            if let value = item.value {
                out.append(value)
            } else {
                issues.append(CatalogIssue(file: file, message: "entry \(i) skipped: \(item.error ?? "unknown error")"))
            }
        }
        return out
    }
}
