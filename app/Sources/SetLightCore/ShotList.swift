import CoreGraphics
import Foundation

/// The shot list: every shot of the project through every one of its cameras, with how each camera is rigged and set.
public enum ShotList {
    public struct Frame: Sendable {
        public var shot, camera: Int; public var image: CGImage
        public init(shot: Int, camera: Int, image: CGImage) { (self.shot, self.camera, self.image) = (shot, camera, image) }
    }

    /// One camera of one shot, as text. The PDF and the CSV both print this.
    struct Entry {
        var shot, camera: Int
        var name, cam, body, sensor, lens, focal, tStop, iso, shutter, fps, focus, dof, frameLines: String
        var support, height, position, pan, tilt, roll, move, subject, notes: String
        var lights: [FloorPlan.Row]
    }

    static let csvHeaders = ["Shot", "Camera", "Body", "Sensor mode", "Lens", "Focal", "T-stop", "ISO", "Shutter", "FPS", "Focus", "Depth of field",
                             "Frame lines", "Support", "Lens height", "Position x/z", "Pan", "Tilt", "Roll", "Camera move", "Cast", "Lights", "Notes"]

    static func entries(_ doc: SceneDocument, _ c: Catalog) -> [Entry] {
        func m(_ v: Double) -> String { v.isFinite ? String(format: "%.2f m", v) : "∞" }
        func deg(_ v: Double) -> String { String(format: "%+.0f°", v) }
        return (0..<doc.shotCount).flatMap { s -> [Entry] in
            let shot = doc.showingShot(s)
            let lights = FloorPlan.schedule(shot, c)
            return (0..<shot.cameraCount).map { i in
                var one = shot
                one.selectCamera(i)
                let r = one.camera, limit = one.depthOfField(c), keys = one.cameraKeys
                var support = r.supportKind?.label ?? "Not set"
                if r.supportKind?.usesTrack == true { support += String(format: " (track %.1f m)", CameraShapes.track(one, c.cameraShape(r)).length) }
                let move = keys.count > 1 ? String(format: "%d keys over %.1f s", keys.count, (keys.last?.t ?? 0) - (keys.first?.t ?? 0)) : "Static"
                return Entry(
                    shot: s, camera: i, name: doc.shotName(s), cam: SceneDocument.cameraLetter(i),
                    body: c.body(r).map { "\($0.brand) \($0.model)" } ?? r.bodyId, sensor: r.sensorMode, lens: c.lens(r)?.name ?? r.lensId,
                    focal: String(format: "%.0f mm", r.focalMm), tStop: String(format: "T%g", r.tStop), iso: String(format: "%.0f", r.iso),
                    shutter: String(format: "%g° (1/%.0f s)", r.shutterAngleDeg, r.fps * 360 / r.shutterAngleDeg), fps: String(format: "%g", r.fps),
                    focus: m(r.focusM), dof: "\(m(limit.nearM)) to \(m(limit.farM))",
                    frameLines: r.frameLineAspect.map { a in CameraRig.frameAspects.first { $0.ratio == a }?.name ?? String(format: "%.2f:1", a) } ?? "None",
                    support: support, height: m(r.position.y), position: String(format: "%+.2f / %+.2f m", r.position.x, r.position.z),
                    pan: deg(r.yawDeg), tilt: deg(r.pitchDeg), roll: deg(r.rollDeg), move: move,
                    subject: one.cast.map { one.name(of: $0.0) }.joined(separator: ", "), notes: one.slate?.notes ?? "", lights: lights)
            }
        }
    }

    public static func csv(_ doc: SceneDocument, _ c: Catalog) -> String {
        func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = entries(doc, c).map { e in
            [e.name, e.cam, e.body, e.sensor, e.lens, e.focal, e.tStop, e.iso, e.shutter, e.fps, e.focus, e.dof, e.frameLines, e.support,
             e.height, e.position, e.pan, e.tilt, e.roll, e.move, e.subject,
             e.lights.map { "\($0.name): \($0.fixture) \($0.dimmer) \($0.cct)" }.joined(separator: "; "), e.notes]
        }
        return ([csvHeaders] + rows).map { $0.map(quoted).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// A4 landscape: an overview table, then one page per shot and camera.
    public static func plan(_ doc: SceneDocument, _ c: Catalog, title: String, frames: [Frame]) -> FloorPlan {
        let all = entries(doc, c)
        func text(_ s: String, _ x: Double, _ y: Double, _ w: Double, _ size: Double = 8, bold: Bool = false, grey: Double = 0) -> PlanPrimitive {
            .text(FloorPlan.fit(s, w, size), at: CGPoint(x: x, y: y), size: size, grey: grey, bold: bold)
        }
        func rule(_ y: Double, _ grey: Double = 0.8) -> PlanPrimitive {
            .path([CGPoint(x: 30, y: y), CGPoint(x: 812, y: y)], closed: false, stroke: grey, fill: nil, width: 0.5, dashed: false)
        }
        let columns = [30.0, 150, 185, 350, 400, 440, 480, 530, 640, 700, 812]
        let headers = ["Shot", "Cam", "Lens", "Focal", "T", "ISO", "Focus", "Support", "Height", "Camera move"]
        var pages: [[PlanPrimitive]] = stride(from: 0, to: all.count, by: 36).map { start in
            var page = [text("Shot list · \(title)", 30, 34, 600, 12, bold: true)]
            let rows = all[start ..< min(start + 36, all.count)].map {
                [$0.name, $0.cam, $0.lens, $0.focal, $0.tStop, $0.iso, $0.focus, $0.support, $0.height, $0.move]
            }
            for (i, cells) in ([headers] + rows).enumerated() {
                let y = 52 + Double(i) * 14
                for (j, cell) in cells.enumerated() { page.append(text(cell, columns[j], y + 9, columns[j + 1] - columns[j] - 4, bold: i == 0)) }
                page.append(rule(y + 13.5, i == 0 ? 0 : 0.8))
            }
            return page
        }
        for e in all {
            var page = [text("\(e.name) · Camera \(e.cam) · \(title)", 30, 34, 782, 12, bold: true)]
            var bottom = 48.0
            if let image = frames.first(where: { $0.shot == e.shot && $0.camera == e.camera })?.image {
                let scale = min(520 / Double(image.width), 300 / Double(image.height))
                let rect = CGRect(x: 30, y: 48, width: Double(image.width) * scale, height: Double(image.height) * scale)
                page.append(.image(image, rect))
                bottom = rect.maxY
            }
            func block(_ heading: String, _ rows: [(String, String)], x: Double, y: Double, w: Double) {
                page.append(text(heading, x, y, w, 9, bold: true))
                for (i, row) in rows.enumerated() {
                    page.append(text(row.0, x, y + 14 + Double(i) * 12, 66, grey: 0.35))
                    page.append(text(row.1, x + 68, y + 14 + Double(i) * 12, w - 68))
                }
            }
            block("Camera and lens", [("Body", e.body), ("Sensor mode", e.sensor), ("Lens", e.lens), ("Focal", e.focal), ("Aperture", e.tStop),
                                      ("ISO", e.iso), ("Shutter", e.shutter), ("Frame rate", e.fps), ("Focus", e.focus),
                                      ("Depth of field", e.dof), ("Frame lines", e.frameLines)], x: 566, y: 56, w: 246)
            block("Rigging", [("Support", e.support), ("Lens height", e.height), ("Position x/z", e.position), ("Pan", e.pan),
                              ("Tilt", e.tilt), ("Roll", e.roll), ("Move", e.move)], x: 566, y: 208, w: 246)
            var y = max(bottom + 18, 330)
            page.append(text("Cast: \(e.subject)" + (e.notes.isEmpty ? "" : "   Notes: \(e.notes)"), 30, y, 782))
            y += 18
            page.append(text("Lights", 30, y, 100, 9, bold: true))
            for (head, x) in [("Name", 30.0), ("Fixture", 124), ("Mount / modifier / gels", 298), ("Dimmer", 492), ("CCT", 540), ("Height", 618), ("To face", 672), ("Est. lux", 726)] {
                page.append(text(head, x, y + 13, 90, grey: 0.35))
            }
            page.append(rule(y + 16))
            y += 14
            let shown = e.lights.prefix(max(0, Int((560 - y - 14) / 12)))
            for (i, l) in shown.enumerated() {
                let ly = y + 14 + Double(i) * 12
                for (cell, x, w) in [(l.name, 30.0, 90.0), (l.fixture, 124, 170), (l.modifiers, 298, 190), (l.dimmer, 492, 44),
                                     (l.cct, 540, 74), (l.height, 618, 50), (l.distance, 672, 50), (l.lux, 726, 86)] {
                    page.append(text(cell, x, ly, w))
                }
            }
            if shown.count < e.lights.count {
                page.append(text("+ \(e.lights.count - shown.count) more: see the lighting plan", 30, y + 14 + Double(shown.count) * 12, 400, grey: 0.35))
            }
            page.append(text("Preview render. Exposure, colour, lux and depth of field are ESTIMATED; supports are ASSUMED.", 30, 576, 782, 7, grey: 0.35))
            pages.append(page)
        }
        return FloorPlan(pages: pages)
    }
}

extension FloorPlan {
    init(pages: [[PlanPrimitive]]) { self.pages = pages }
}
