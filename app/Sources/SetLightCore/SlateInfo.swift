import Foundation

public struct Slate: Codable, Equatable, Sendable {
    public var production, scene, shot, take, notes: String?
    public init(production: String? = nil, scene: String? = nil, shot: String? = nil, take: String? = nil, notes: String? = nil) {
        (self.production, self.scene, self.shot, self.take, self.notes) = (production, scene, shot, take, notes)
    }
}

/// What the slate bar of an exported still says.
public struct SlateInfo: Encodable, Sendable {
    public struct Light: Encodable, Sendable { public var name: String; public var cct: Int; public var colour: String? = nil }   // colour: HSI or tint
    public var production, scene, shot, take, notes: String?
    public var date, body, mode, lens: String
    public var focalMm, tStop, shutterAngleDeg, fps, iso, focusM: Double
    public var lights: [Light]
    public var render: String?      // "pathTraced" for a realistic still; nil keeps the old JSON
    public var samples: Int?

    public init(_ doc: SceneDocument, _ c: Catalog, date: Date = Date(), samples: Int? = nil) {
        (render, self.samples) = (samples.map { _ in "pathTraced" }, samples)
        let s = doc.slate, rig = doc.camera
        (production, scene, shot, take, notes) = (s?.production, s?.scene, s?.shot, s?.take, s?.notes)
        self.date = date.formatted(.iso8601.year().month().day())
        let b = c.body(rig)
        body = b.map { "\($0.brand) \($0.model)" } ?? rig.bodyId
        mode = rig.sensorMode
        lens = c.lens(rig).map { $0.name } ?? rig.lensId
        (focalMm, tStop, shutterAngleDeg, fps, iso, focusM) = (rig.focalMm, rig.tStop, rig.shutterAngleDeg, rig.fps, rig.iso, rig.focusM)
        lights = doc.visibleLights.map { l in
            let f = c.fixtures.first { $0.id == l.fixtureId }
            let r = f.map { Photometry.resolve($0, l, c.modifiers) }
            let k = r?.cctK ?? Photometry.cct(l, f)
            let special = r?.hsi != nil || r?.tintGM != nil
            return Light(name: l.name, cct: Int(k.rounded()), colour: special ? FloorPlan.colourText(l, f, r) : nil)
        }
    }

    public var json: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public var lines: [String] {
        func n(_ v: Double) -> String { v.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX"))) }
        func or(_ s: String?) -> String { s.flatMap { $0.isEmpty ? nil : $0 } ?? "—" }
        return [
            "\(samples.map { "Path traced, \($0) samples, firefly clamp   " } ?? "")\(or(production))   Scene \(or(scene))   Shot \(or(shot))   Take \(or(take))   \(date)" + (notes.map { "   \($0)" } ?? ""),
            "\(body) · \(mode) · \(lens) · \(n(focalMm)) mm · T\(n(tStop)) · \(n(shutterAngleDeg))° · \(n(fps)) fps · ISO \(n(iso)) · focus \(n(focusM)) m",
            lights.isEmpty ? "No lights" : lights.map { "\($0.name) \($0.colour ?? "\($0.cct) K")" }.joined(separator: "   "),
        ]
    }
}
