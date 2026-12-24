import CoreGraphics
import CoreText
import Foundation
import simd

/// One drawing instruction in page points, origin top-left. Grey 0 = black, 1 = white.
public indirect enum PlanPrimitive: Sendable {
    case path([CGPoint], closed: Bool, stroke: Double?, fill: Double?, width: Double, dashed: Bool)
    case circle(CGPoint, radius: Double, stroke: Double?, fill: Double?, width: Double)
    case text(String, at: CGPoint, size: Double, grey: Double, bold: Bool)   // `at` is the left end of the baseline
    case group(id: String, [PlanPrimitive])
    case image(CGImage, CGRect)
}

/// The overhead plan and light schedule on A4 landscape. Top of the page is -Z.
public struct FloorPlan: Sendable {
    /// A picture through one camera, rendered by the caller (Core has no renderer).
    public struct Frame: Sendable {
        public var camera: Int; public var image: CGImage
        public init(camera: Int, image: CGImage) { (self.camera, self.image) = (camera, image) }
    }
    public struct Row: Equatable, Sendable {
        public var id: UUID
        public var name, fixture, modifiers, cct, dimmer, height, distance, lux, basis: String
        public var watts = "—", amps = "—", circuit = "—"   // second line of the plan's light table
        public var position = "", aim = "", stop = "—"
        var cells: [String] { [name, fixture, modifiers, cct, dimmer, height, distance, lux, basis] }
    }
    public let size = CGSize(width: 842, height: 595)
    public var pages: [[PlanPrimitive]] = []
    public var rows: [Row] = []
    public var scaleDenominator = 50
    public var pointsPerMetre = 0.0
    public var roomCentre = CGPoint.zero

    static let rowsPerPage = 25, rowsBesidePlan = 8, rowHeight = 13.0, lightRowHeight = 20.0
    private static let headers = ["Light", "Fixture", "Mount / modifier / gels", "CCT", "Dimmer", "Head height", "To face", "Est. lux", "Basis"]
    private static let columns = [30.0, 185, 320, 478, 530, 580, 645, 700, 757, 812]

    static func width(_ s: String, _ size: Double, bold: Bool = false) -> Double {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let a = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(a), nil, nil, nil)
    }

    static func fit(_ s: String, _ w: Double, _ size: Double) -> String {
        guard width(s, size) > w else { return s }
        var t = s
        while !t.isEmpty, width(t + "…", size) > w { t.removeLast() }
        return t + "…"
    }

    /// "5600 K", "5600 K G+20" or "H240 S80".
    static func colourText(_ l: LightInstance, _ f: FixtureSpec?, _ r: Photometry.Resolved?) -> String {
        if let h = r?.hsi { return "H\(Int(h.hueDeg.rounded())) S\(Int((h.saturation * 100).rounded()))" }
        let k = "\(Int((r?.cctK ?? Photometry.cct(l, f)).rounded())) K"
        guard let t = r?.tintGM else { return k }
        return k + (t > 0 ? " G+\(Int(t.rounded()))" : " M+\(Int(-t.rounded()))")
    }

    /// The light schedule alone, one row per visible light. Also drives the app's table,
    /// which lists switched-off lights too so they can be switched back on.
    public static func schedule(_ doc: SceneDocument, _ c: Catalog, includeHidden: Bool = false) -> [Row] {
        let lights = includeHidden ? doc.lights : doc.visibleLights, face = doc.subjectCharacter.facePoint(c)
        func metres(_ v: Double) -> String { String(format: "%.2f m", v) }
        let loads = Dictionary(Power.plan(doc, c).loads.map { ($0.id, $0) }) { a, _ in a }

        return lights.map { l in
            let f = c.fixtures.first { $0.id == l.fixtureId }
            let resolved = f.map { Photometry.resolve($0, l, c.modifiers) }
            let basis = resolved?.basis ?? .missing
            let attached = ((l.modifierIds ?? []) + (l.gelIds ?? [])).map { c.modifier($0)?.name ?? $0 }
            // incident reading with the meter pointed at that light; no occlusion
            var one = doc
            one.lights = [l]
            one.hidden = nil
            (one.room.skyLuminance, one.room.outdoor, one.sun) = (nil, nil, nil)
            let lux = Photometry.illuminance(at: face, normal: l.position - face, one, c).first?.1 ?? 0
            let word = switch basis {
            case .datasheet: "DATASHEET"
            case .assumed: "ASSUMED"
            case .missing: "MISSING"
            }
            var row = Row(id: l.id, name: l.name, fixture: f.map { "\($0.brand) \($0.model)" } ?? l.fixtureId, modifiers: ([f?.mount].compactMap { $0 } + attached).joined(separator: " · "),
                       cct: colourText(l, f, resolved), dimmer: String(format: "%.1f%%", l.dimmer * 100),
                       height: metres(l.position.y), distance: metres(simd_distance(l.position, face)),
                       lux: word == "MISSING" && l.candelaOverride == nil ? "—" : "\(Int(lux.rounded()))", basis: word)
            row.position = String(format: "x %+.2f  z %+.2f m", l.position.x, l.position.z)
            row.aim = String(format: "aim: pan %.0f°  tilt %+.0f°", l.yawDeg, l.tiltDeg)
            if row.lux != "—", lux >= 0.5 {
                let t = Exposure.incidentTStop(lux: lux, shutterS: Exposure.shutterSeconds(angleDeg: doc.camera.shutterAngleDeg, fps: doc.camera.fps), iso: doc.camera.iso)
                row.stop = String(format: "T%.1f (%+.1f)", t, doc.stops(lux: lux))
            }
            if let load = loads[l.id], let w = load.watts {
                (row.watts, row.amps) = (String(format: "%g", w), String(format: "%.2f", load.amps))
                row.circuit = load.circuit.map(String.init) ?? "—"
            }
            return row
        }
    }

    public init(_ doc: SceneDocument, _ c: Catalog, title: String = "Untitled", date: Date = Date(), frames: [Frame] = []) {
        let lights = doc.visibleLights, face = doc.subjectCharacter.facePoint(c)
        func metres(_ v: Double) -> String { String(format: "%.2f m", v) }
        rows = Self.schedule(doc, c)

        // Long schedules go on their own pages, 25 rows each.
        let beside = rows.count <= Self.rowsBesidePlan
        let tableTop = beside ? 595 - 34 - Self.rowHeight - Double(max(rows.count, 1)) * Self.lightRowHeight : 571
        let area = CGRect(x: 30, y: 52, width: 782, height: tableTop - 62)
        let room = doc.room, span = room.boundsSize, centre = room.boundsCentre
        func perMetre(_ d: Int) -> Double { 1000 / Double(d) * 72 / 25.4 }
        scaleDenominator = [50, 100, 200].first {
            span.x * perMetre($0) <= area.width - 80 && span.y * perMetre($0) <= area.height - 40
        } ?? 500
        let k = perMetre(scaleDenominator)
        pointsPerMetre = k
        let mid = CGPoint(x: area.midX, y: area.midY)
        func at(_ x: Double, _ z: Double) -> CGPoint { CGPoint(x: mid.x + (x - centre.x) * k, y: mid.y + (z - centre.y) * k) }
        func at(_ p: SIMD3<Double>) -> CGPoint { at(p.x, p.z) }
        roomCentre = at(0, 0)   // what x and z are measured from: a drawn set's middle can be elsewhere
        /// Corners of a w×d rectangle on the floor, turned by yaw.
        func box(_ p: SIMD3<Double>, _ w: Double, _ d: Double, _ yawDeg: Double, front: Double? = nil) -> [CGPoint] {
            let a = yawDeg * .pi / 180, fw = front ?? w
            return [(-w / 2, -d / 2), (w / 2, -d / 2), (fw / 2, d / 2), (-fw / 2, d / 2)].map { x, z in
                at(p.x + x * cos(a) + z * sin(a), p.z - x * sin(a) + z * cos(a))
            }
        }
        func line(_ p: [CGPoint], _ grey: Double = 0, _ w: Double = 1, dashed: Bool = false) -> PlanPrimitive {
            .path(p, closed: false, stroke: grey, fill: nil, width: w, dashed: dashed)
        }
        func shape(_ p: [CGPoint], stroke: Double = 0, fill: Double? = nil, width: Double = 1) -> PlanPrimitive {
            .path(p, closed: true, stroke: stroke, fill: fill, width: width, dashed: false)
        }

        // Labels avoid symbols and each other: first free spot around the anchor, else the least covered one.
        var taken: [CGRect] = []
        func block(_ p: CGPoint, _ r: Double) { taken.append(CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
        var labels: [PlanPrimitive] = [], propLabels: [PlanPrimitive] = []
        func label(_ texts: [String], near p: CGPoint, gap: Double = 10, size: Double = 8, grey: Double = 0) -> [PlanPrimitive] {
            let w = texts.map { Self.width($0, size) }.max() ?? 0, step = size + 1, h = step * Double(texts.count)
            var best = CGRect.zero, cost = Double.infinity
            search: for extra in [0.0, 12, 26, 42] {
                let g = gap + extra
                // gap 0 (props) tries dead centre first
                for (dx, dy) in (gap == 0 && extra == 0 ? [(-w / 2, -h / 2), (-w / 2, -h * 1.5), (-w / 2, h / 2)] : []) + [(g, -h / 2), (-g - w, -h / 2), (-w / 2, g), (-w / 2, -g - h),
                                 (g * 0.7, g * 0.7), (g * 0.7, -g * 0.7 - h), (-g * 0.7 - w, g * 0.7), (-g * 0.7 - w, -g * 0.7 - h)] {
                    let r = CGRect(x: p.x + dx, y: p.y + dy, width: w, height: h)
                    var overlap = taken.reduce(0.0) { sum, t in
                        let i = t.intersection(r)
                        return sum + (i.isNull ? 0 : i.width * i.height)
                    }
                    let inside = area.insetBy(dx: -20, dy: -6).intersection(r)
                    overlap += 4 * (w * h - (inside.isNull ? 0 : inside.width * inside.height))
                    if overlap < cost { (best, cost) = (r, overlap) }
                    if cost == 0 { break search }
                }
            }
            taken.append(best)
            // white behind the words so lines do not run through them (not for furniture names)
            let halo: [PlanPrimitive] = gap == 0 ? [] : [.path([CGPoint(x: best.minX - 1, y: best.minY), CGPoint(x: best.maxX + 1, y: best.minY),
                                                       CGPoint(x: best.maxX + 1, y: best.maxY), CGPoint(x: best.minX - 1, y: best.maxY)],
                                                      closed: true, stroke: nil, fill: 1, width: 0, dashed: false)]
            return halo + texts.enumerated().map { i, t in
                .text(t, at: CGPoint(x: best.minX, y: best.minY + step * Double(i) + size * 0.85), size: size, grey: grey, bold: false)
            }
        }

        var page: [PlanPrimitive] = []
        if !doc.isHidden(.room), room.outdoor == nil {   // open ground has no walls
            let lo = room.bounds.min
            /// An opening's middle on the wall's line, not on the face it is seen from.
            func onLine(_ w: Window) -> SIMD3<Double> {
                let wall = room.wallList[w.wall], p = wall.middle + wall.direction * w.centerM
                return [p.x, 0, p.y]
            }
            if let walls = room.walls {
                for w in walls {   // a wall taken out is a dashed line
                    page.append(line([at(w.from.x, w.from.y), at(w.to.x, w.to.y)], w.wild == true ? 0.5 : 0, w.wild == true ? 0.75 : 2.5, dashed: w.wild == true))
                }
            } else {
                let w = room.width / 2, d = room.depth / 2
                page.append(shape([at(-w, -d), at(w, -d), at(w, d), at(-w, d)], width: 2.5))
            }
            for win in room.panes {
                let centre = onLine(win), n = room.centre(of: win).inward
                let along = room.along(win.wall)
                let a = at(centre - along * (win.widthM / 2)), b = at(centre + along * (win.widthM / 2))
                page.append(line([a, b], 1, 4))
                for side in [-2.0, 2.0] {
                    page.append(line([CGPoint(x: a.x + n.x * side, y: a.y + n.z * side), CGPoint(x: b.x + n.x * side, y: b.y + n.z * side)], 0, 0.75))
                }
            }
            for door in room.doors {   // a gap in the wall with the leaf as a thin line
                let centre = onLine(door), half = room.along(door.wall) * (door.widthM / 2)
                let ends = [at(centre - half), at(centre + half)]
                page.append(line(ends, 1, 4))
                page.append(line(ends, 0, 0.75, dashed: true))
            }
            for gap in room.gaps {   // an open doorway is only the gap
                let p = onLine(gap), half = room.along(gap.wall) * (gap.widthM / 2)
                page.append(line([at(p - half), at(p + half)], 1, 4))
            }
            // drawn walls: below, once the symbols have their places
            for (text, p) in room.walls != nil ? [] : [(metres(span.x), CGPoint(x: mid.x, y: at(lo.x, lo.y).y - 7)), (metres(span.y), CGPoint(x: at(lo.x, lo.y).x - 20, y: mid.y))] {
                let tw = Self.width(text, 8)
                page.append(.text(text, at: CGPoint(x: p.x - tw / 2, y: p.y + 3), size: 8, grey: 0.35, bold: false))
                taken.append(CGRect(x: p.x - tw / 2, y: p.y - 5, width: tw, height: 10))
            }
        }
        // the mark x and z are measured from
        page.append(line([CGPoint(x: roomCentre.x - 4, y: roomCentre.y), CGPoint(x: roomCentre.x + 4, y: roomCentre.y)], 0.6, 0.5))
        page.append(line([CGPoint(x: roomCentre.x, y: roomCentre.y - 4), CGPoint(x: roomCentre.x, y: roomCentre.y + 4)], 0.6, 0.5))

        // power line, bottom right beside the scale bar; labels keep clear of it
        let power = Power.plan(doc, c), powerWidth = Self.width(power.titleLine, 7)
        taken.append(CGRect(x: 812 - powerWidth, y: area.maxY - 10, width: powerWidth, height: 10))

        for p in doc.visibleProps {
            let s = c.propSize(p)
            page.append(shape(box(p.position, s.x, s.z, p.yawDeg), stroke: 0.6, fill: 0.94, width: 0.75))
        }

        // frames, flags and boards seen from above: a line along their width, a tick on the front face
        for g in doc.visibleGrips {
            let b = g.basis, w = g.size.x / 2, o = g.position
            let ends = [at(o - b.u * w), at(o + b.u * w)]
            let flat = SIMD3(b.normal.x, 0, b.normal.z)
            let front = simd_length(flat) > 1e-6 ? simd_normalize(flat) : SIMD3(0, 0, -1)
            let tick = line([at(o), at(o + front * (7 / k))], 0, 0.75)
            let symbol: [PlanPrimitive] = switch c.modifier(g.modifierId)?.gripEffect {
            case .flag: [line(ends, 0, 4)]
            case .board(let r): [line(ends, r < 0.1 ? 0 : 0.55, 3), tick]
            case .frame: [line(ends, 0, 3), line(ends, 1, 1.4), tick]
            case .net: [line(ends, 0.2, 2.5, dashed: true), tick]
            default: [line(ends, 0.4, 1.2, dashed: true)]
            }
            let stands = g.supports(c).flatMap { s -> [PlanPrimitive] in
                [.circle(at(s.base), radius: s.footprint / 2 * k, stroke: 0.7, fill: nil, width: 0.5)]
                    + (s.arm ? [line([at(g.arm(s.top).0), at(g.arm(s.top).1)], 0.3, 0.75)] : [])
            }
            page.append(.group(id: "grip-\(g.id.uuidString)", stands + symbol))
        }

        // symbols first, so every label can avoid all of them
        for g in doc.visibleGrips {
            block(at(g.position), 6)
            for s in g.supports(c) { block(at(s.base), s.footprint / 2 * k) }
        }
        for l in lights { block(at(l.position), 8) }
        let cameras = doc.isHidden(.camera) ? [] : (0..<doc.cameraCount).map { ($0, doc.rig($0)) }
        for (_, rig) in cameras { block(at(rig.position), 9) }
        for (s, m) in doc.cast where !doc.isHidden(s) { block(at(m.position), 9) }
        if !doc.isHidden(.room), room.outdoor == nil {   // walls too, so no label breaks them
            let w = span.x * k / 2, d = span.y * k / 2
            for wall in room.walls ?? [] {
                for s in stride(from: 0, through: wall.length, by: 0.1) { block(at(wall.from.x + wall.direction.x * s, wall.from.y + wall.direction.y * s), 2) }
            }
            if room.walls == nil {
                for y in [-d, d] { taken.append(CGRect(x: mid.x - w, y: mid.y + y - 2, width: 2 * w, height: 4)) }
                for x in [-w, w] { taken.append(CGRect(x: mid.x + x - 2, y: mid.y - d, width: 4, height: 2 * d)) }
            }
            /// The first free place, else none: a measure never covers another or a symbol.
            func measure(_ text: String, _ size: Double, _ places: [CGPoint]) {
                let tw = Self.width(text, size)
                let boxes = places.map { CGRect(x: $0.x - tw / 2, y: $0.y - size / 2 - 0.5, width: tw, height: size + 1) }
                guard let r = boxes.first(where: { r in !taken.contains { $0.intersects(r) } }) else { return }
                page.append(.text(text, at: CGPoint(x: r.minX, y: r.minY + size * 0.9), size: size, grey: 0.35, bold: false))
                taken.append(r)
            }
            // each drawn wall's length beside it, outside first
            for wall in (room.walls ?? []).sorted(by: { $0.length > $1.length }) {
                let text = metres(wall.length), tw = Self.width(text, 7), n = SIMD2(-wall.direction.y, wall.direction.x)
                let out = simd_dot(n, wall.middle - centre) < 0 ? -n : n, gap = 7 + abs(n.x) * tw / 2
                measure(text, 7, [out, -out].flatMap { side in
                    [0.0, 0.25, -0.25].map { t -> CGPoint in
                        let q = wall.middle + wall.direction * (wall.length * t), p = at(q.x, q.y)
                        return CGPoint(x: p.x + side.x * gap, y: p.y + side.y * gap)
                    }
                })
            }
            // the whole set, further out, unless one wall already says it
            for k in 0..<2 where room.walls?.isEmpty == false && !room.walls!.contains(where: { abs(abs($0.to[k] - $0.from[k]) - span[k]) < 1e-3 && abs($0.length - span[k]) < 1e-3 }) {
                measure(metres(span[k]), 8, [22.0, 34].flatMap { off in
                    [-1.0, 1].map { side in k == 0 ? CGPoint(x: mid.x, y: mid.y + side * (d + off)) : CGPoint(x: mid.x + side * (w + off + 18), y: mid.y) }
                })
            }
        }

        for (s, m) in doc.cast where !doc.isHidden(s) {
            let a = m.yawDeg * .pi / 180, o = at(m.position)
            // posed by hand: arms and legs from above, to scale
            if let l = m.limbs(c) { for limb in l.legs + l.arms { for (a, b) in zip(limb, limb.dropFirst()) { page.append(line([at(SIMD3<Double>(a)), at(SIMD3<Double>(b))], 0.3, 2)) } } }
            page.append(.circle(o, radius: 7, stroke: 0, fill: 1, width: 1.5))
            page.append(line([CGPoint(x: o.x + 7 * sin(a), y: o.y + 7 * cos(a)), CGPoint(x: o.x + 13 * sin(a), y: o.y + 13 * cos(a))], 0, 1.5))
        }

        var dimensions: [(CGPoint, String)] = []
        for l in lights {
            let f = c.fixtures.first { $0.id == l.fixtureId }
            let resolved = f.map { Photometry.resolve($0, l, c.modifiers) }
            let panel = resolved?.kind == .panel
            let beam = resolved?.beamDeg ?? l.beamDegOverride ?? 40
            let p = l.position, o = at(p)
            var g: [PlanPrimitive] = []
            if l.stand != .none {
                let spec = c.stand(for: l)
                var foot = o
                if let spec, spec.isBoom {
                    let riser = SceneMeshes.boomRiser(head: p, yawDeg: l.yawDeg, arm: l.boomArm(spec))
                    foot = at(riser)
                    g.append(line([o, at(riser + (riser - p) * 0.4)], 0.3, 1.5))
                }
                // without data: C-stand 0.9 m, combo 1.2 m (assumed)
                let diameter = spec?.footprint ?? (l.stand == .cStand ? 0.9 : 1.2)
                g.append(.circle(foot, radius: diameter / 2 * k, stroke: 0.7, fill: nil, width: 0.5))
            }
            let wedge = [-0.5, 0.5].map { side -> CGPoint in
                let d = ViewMath.forward(yawDeg: l.yawDeg + side * min(beam, 170), tiltDeg: 0)
                return at(p.x + d.x * 0.8, p.z + d.z * 0.8)
            }
            g.append(line([wedge[0], o, wedge[1]], 0.45, 0.75))
            if !doc.isHidden(doc.subjectSelection) {
                let t = at(face)
                g.append(line([o, t], 0.55, 0.5, dashed: true))
                dimensions.append((CGPoint(x: (o.x + t.x) / 2, y: (o.y + t.y) / 2), metres(hypot(face.x - p.x, face.z - p.z))))
            }
            // symbol: rectangle = panel, trapezoid = spot; fixed paper size
            let m = 1 / k
            g.append(shape(box(p, (panel ? 18 : 8) * m, (panel ? 6 : 12) * m, l.yawDeg, front: panel ? nil : 14 * m), fill: 0.8, width: 1.2))
            page.append(.group(id: "light-\(l.id.uuidString)", g))
        }

        var cameraLabels: [([String], SIMD3<Double>)] = []
        for (i, rig) in cameras {
            let p = rig.position, m = 1 / k
            let half = Optics.horizontalFOVDeg(focalMm: rig.focalMm, sensorWidthMm: c.imageSensor(rig).widthMm) / 2
            let edges = [-half, half].map { a -> CGPoint in
                let f = ViewMath.forward(yawDeg: rig.yawDeg + a, tiltDeg: 0), r = max(rig.focusM, 0.5) / cos(a * .pi / 180)
                return at(p.x + f.x * r, p.z + f.z * r)
            }
            let f = ViewMath.forward(yawDeg: rig.yawDeg, tiltDeg: 0)
            let lensAt = SIMD3(p.x + f.x * 9 * m, 0, p.z + f.z * 9 * m)
            var support: [PlanPrimitive] = []
            switch rig.supportKind {
            case .slider, .motorSlider, .danaDolly:
                let d = ViewMath.forward(yawDeg: rig.yawDeg + 90, tiltDeg: 0)
                support = [line([at(p.x - d.x * 0.6, p.z - d.z * 0.6), at(p.x + d.x * 0.6, p.z + d.z * 0.6)], 0.35, 1.5)]
            case .tripod, .hiHat, .jib:   // leg tips as in the 3D model
                let reach = min(0.55, max(0.22, p.y * 0.4))
                support = [0.0, 120, 240].map { a in
                    let d = ViewMath.forward(yawDeg: rig.yawDeg + a, tiltDeg: 0)
                    return line([at(p), at(p.x + d.x * reach, p.z + d.z * reach)], 0.2, 1)
                }
            case .dolly, .fisher10, .peeWee, .motorDolly:
                let t = CameraShapes.track(doc, c.cameraShape(rig))
                let along = SIMD3<Double>(t.axis), side = SIMD3(along.z, 0, -along.x), mid = SIMD3<Double>(t.centre)
                let half = Double(t.length) / 2
                support = [-0.31, 0.31].map { x in
                    let a = mid + side * x - along * half, b = mid + side * x + along * half
                    return line([at(a), at(b)], 0.35, 1)
                }
                support += stride(from: -half, through: half, by: 0.6).map { z in
                    let a = mid + along * z - side * 0.35, b = mid + along * z + side * 0.35
                    return line([at(a), at(b)], 0.55, 0.75)
                }
            case .handheld, .gimbal, .steadicam, .westernDolly, .skater:
                let d = ViewMath.forward(yawDeg: rig.yawDeg, tiltDeg: 0)
                support = [.circle(at(p.x - d.x * 0.45, p.z - d.z * 0.45), radius: 0.22 * k, stroke: 0.4, fill: nil, width: 0.75)]
            case nil: break
            }
            page.append(.group(id: i == doc.activeCamera ? "camera" : "camera-\(SceneDocument.cameraLetter(i))", support + [
                line([edges[0], at(p), edges[1]], 0.3, 0.75),
                line([edges[0], edges[1]], 0.6, 0.5, dashed: true),
                shape(box(p, 10 * m, 14 * m, rig.yawDeg), fill: 0.2),
                shape(box(lensAt, 7 * m, 4 * m, rig.yawDeg), fill: 0.2),
            ]))
            if !doc.isHidden(doc.subjectSelection) {
                let t = at(face), o = at(p)
                page.append(line([o, t], 0.2, 0.75, dashed: true))
                dimensions.append((CGPoint(x: o.x + (t.x - o.x) * 0.6, y: o.y + (t.y - o.y) * 0.6), "cam \(metres(hypot(face.x - p.x, face.z - p.z)))"))
            }
            cameraLabels.append(([doc.cameraCount > 1 ? "Camera \(SceneDocument.cameraLetter(i))" : doc.name(of: .camera), "h \(metres(p.y)) · \(Int(rig.focalMm.rounded())) mm"]
                + (rig.supportKind.map { [$0.label] } ?? []), p))
        }

        for l in lights { labels += label([l.name, "h \(metres(l.position.y))"], near: at(l.position), gap: 12) }
        for (text, p) in cameraLabels { labels += label(text, near: at(p), gap: 12) }
        for (s, m) in doc.cast where !doc.isHidden(s) { labels += label([doc.name(of: s)], near: at(m.position), gap: 11) }
        for (p, text) in dimensions { labels += label([text], near: p, gap: 3, size: 7, grey: 0.3) }
        for g in doc.visibleGrips {
            labels += label([doc.names?[Selection.grip(g.id).key] ?? c.gripName(g)], near: at(g.position), gap: 8, size: 7, grey: 0.2)
        }
        for p in doc.visibleProps {
            let name = doc.names?[Selection.prop(p.id).key] ?? c.propName(p.asset)
            // two lines when the name is wider than the footprint
            let s = c.propSize(p), a = p.yawDeg * .pi / 180
            let narrow = Self.width(name, 6.5) > (abs(cos(a)) * s.x + abs(sin(a)) * s.z) * k - 4
            propLabels += label(narrow ? name.split(separator: " ").map(String.init) : [name], near: at(p.position), gap: 0, size: 6.5, grey: 0.45)
        }
        page += propLabels + labels

        let day = date.formatted(.iso8601.year().month().day())
        let location = c.locations.first { $0.id == doc.location }?.name ?? "No location preset"
        page.append(.text(Self.fit("Lighting Plan · " + title, 420, 14), at: CGPoint(x: 30, y: 34), size: 14, grey: 0, bold: true))
        let info = "\(location) · \(day) · scale 1:\(scaleDenominator) at A4 · approximate: not for rigging"
        page.append(.text(info, at: CGPoint(x: 812 - Self.width(info, 9), y: 34), size: 9, grey: 0, bold: false))
        page.append(line([CGPoint(x: 30, y: 42), CGPoint(x: 812, y: 42)], 0, 0.75))
        let backings = doc.visibleProps.compactMap { p in p.backdrop?.whiteNits.map { "\(c.propName(p.asset)) \(Int($0)) cd/m²" } }
        if !backings.isEmpty || doc.environment != nil {
            let text = "Backgrounds (luminance ASSUMED): " + (backings + (doc.environment.map { ["HDRI \(URL(filePath: $0.path).lastPathComponent), scaled to the scene sky, sun disc clipped"] } ?? [])).joined(separator: "; ")
            page.append(.text(Self.fit(text, 782, 7), at: CGPoint(x: 30, y: 59), size: 7, grey: 0.2, bold: false))
        }
        if doc.room.invisible == true {
            page.append(.text(Scan.note, at: CGPoint(x: 30, y: 68), size: 7, grey: 0.2, bold: false))
        }
        if let sun = doc.sun {
            let p = sun.position, o = sun.outdoor
            let text = String(format: "Sun %@ UTC%+g, lat %.2f lon %.2f, %@ sky: elevation %.1f°, azimuth %.1f° (NOAA equations); sun %.0f lx, sky %.0f lx, %.0f K ASSUMED (IES model constants unchecked)",
                              sun.local, sun.utcOffsetH, sun.latitude, sun.longitude, sun.sky, p.elevationDeg, p.azimuthDeg, o.sunLux, o.skyLux, o.cctSun ?? 0)
            page.append(.text(Self.fit(text, 782, 7), at: CGPoint(x: 30, y: 50), size: 7, grey: 0.2, bold: false))
        }
        if let haze = doc.haze {
            page.append(.text(haze.planLine, at: CGPoint(x: 30, y: 77), size: 7, grey: 0.2, bold: false))
        }
        let barY = area.maxY - 4
        page.append(line([CGPoint(x: 30, y: barY), CGPoint(x: 30 + k, y: barY)], 0, 2))
        for x in [30, 30 + k] { page.append(line([CGPoint(x: x, y: barY - 4), CGPoint(x: x, y: barY + 4)], 0, 1)) }
        page.append(.text("1 m", at: CGPoint(x: 36 + k, y: barY + 3), size: 8, grey: 0, bold: false))

        page.append(.text(power.titleLine, at: CGPoint(x: 812 - powerWidth, y: barY + 3), size: 7, grey: 0.2, bold: false))

        func table(_ headers: [String], _ columns: [Double], _ rows: ArraySlice<[String]>, top: Double) -> [PlanPrimitive] {
            var out: [PlanPrimitive] = []
            for (i, cells) in ([headers] + rows).enumerated() {
                let y = top + Double(i) * Self.rowHeight
                for (j, cell) in cells.enumerated() where !cell.isEmpty {
                    out.append(.text(Self.fit(cell, columns[j + 1] - columns[j] - 4, 8),
                                     at: CGPoint(x: columns[j], y: y + 9), size: 8, grey: 0, bold: i == 0))
                }
                out.append(line([CGPoint(x: 30, y: y + Self.rowHeight - 0.5), CGPoint(x: 812, y: y + Self.rowHeight - 0.5)], i == 0 ? 0 : 0.8, 0.5))
            }
            return out
        }
        func heading(_ text: String) -> PlanPrimitive {
            .text("\(text) · \(Self.fit(title, 420, 12))", at: CGPoint(x: 30, y: 34), size: 12, grey: 0, bold: true)
        }
        /// Light schedule: two lines a light (second: position, aim, power draw, stop at the subject).
        func lightTable(_ rows: ArraySlice<Row>, top: Double) -> [PlanPrimitive] {
            let x = Self.columns
            var out: [PlanPrimitive] = []
            func put(_ s: String, _ from: Int, _ to: Int, _ y: Double, _ size: Double, bold: Bool = false, grey: Double = 0) {
                out.append(.text(Self.fit(s, x[to] - x[from] - 4, size), at: CGPoint(x: x[from], y: y), size: size, grey: grey, bold: bold))
            }
            for (i, h) in Self.headers.enumerated() { put(h, i, i + 1, top + 9, 8, bold: true) }
            out.append(line([CGPoint(x: 30, y: top + Self.rowHeight - 0.5), CGPoint(x: 812, y: top + Self.rowHeight - 0.5)], 0, 0.5))
            for (i, r) in rows.enumerated() {
                let y = top + Self.rowHeight + Double(i) * Self.lightRowHeight
                // modifiers and gels wrap onto the second line: a gaffer needs all of them
                var first = r.modifiers.split(separator: " "), rest: [Substring] = []
                while first.count > 1, Self.width(first.joined(separator: " "), 8) > x[3] - x[2] - 4 { rest.insert(first.removeLast(), at: 0) }
                var cells = r.cells
                cells[2] = first.joined(separator: " ")
                for (j, cell) in cells.enumerated() { put(cell, j, j + 1, y + 8.5, 8) }
                put(rest.joined(separator: " "), 2, 3, y + 16.5, 8)
                put(r.position, 0, 1, y + 16.5, 7, grey: 0.3)
                put(r.aim, 1, 2, y + 16.5, 7, grey: 0.3)
                put(r.watts == "—" ? "Power: MISSING" : "\(r.watts) W rated · \(r.amps) A · circuit \(r.circuit)", 3, 7, y + 16.5, 7, grey: 0.3)
                put(r.stop, 7, 8, y + 16.5, 7, grey: 0.3)
                out.append(line([CGPoint(x: 30, y: y + Self.lightRowHeight - 0.5), CGPoint(x: 812, y: y + Self.lightRowHeight - 0.5)], 0.8, 0.5))
            }
            return out
        }
        let notes = "ESTIMATED: lux per light at the subject's face, meter aimed at the light, no shadows or bounce; T-stop (± stops vs camera) at its ISO and shutter. "
            + "x right, z down the page, from \(doc.room.walls == nil ? "room centre" : "the cross"); pan 0° = up the page, clockwise."
        let footnote = PlanPrimitive.text(Self.fit(notes, 782, 6.5), at: CGPoint(x: 30, y: 581), size: 6.5, grey: 0.25, bold: false)
        if beside {
            pages = [page + lightTable(rows[...], top: tableTop) + [footnote]]
        } else {
            pages = [page] + stride(from: 0, to: rows.count, by: Self.rowsPerPage).map {
                [heading("Light schedule")] + lightTable(rows[$0 ..< min($0 + Self.rowsPerPage, rows.count)], top: 46) + [footnote]
            }
        }
        func paged(_ name: String, _ headers: [String], _ columns: [Double], _ cells: [[String]]) -> [[PlanPrimitive]] {
            stride(from: 0, to: cells.count, by: Self.rowsPerPage).map {
                [heading(name)] + table(headers, columns, cells[$0 ..< min($0 + Self.rowsPerPage, cells.count)], top: 52)
            }
        }
        pages += paged("Equipment and power", Equipment.headers, [30.0, 125, 395, 425, 480, 535, 605, 812],
                       Equipment.rows(Equipment.list(doc, c), power))
        for frame in frames where frame.camera < doc.cameraCount {
            let rig = doc.rig(frame.camera), image = frame.image
            let scale = min(782 / Double(image.width), 470 / Double(image.height))
            let rect = CGRect(x: 421 - Double(image.width) * scale / 2, y: 48, width: Double(image.width) * scale, height: Double(image.height) * scale)
            let body = c.body(rig).map { "\($0.brand) \($0.model)" } ?? rig.bodyId
            let facts = [
                "\(body) · \(rig.sensorMode) · \(c.lens(rig)?.name ?? rig.lensId)",
                String(format: "Lens %.0f mm · T%g · ISO %.0f · %g° at %g fps · focus %.2f m", rig.focalMm, rig.tStop, rig.iso, rig.shutterAngleDeg, rig.fps, rig.focusM),
                String(format: "Height %.2f m · x %+.2f  z %+.2f m · pan %.0f° tilt %+.0f° · ", rig.position.y, rig.position.x, rig.position.z, rig.yawDeg, rig.pitchDeg)
                    + (rig.supportKind?.label ?? "no support set"),
                "Preview render: exposure and colour ESTIMATED.",
            ]
            pages.append([heading("Camera \(SceneDocument.cameraLetter(frame.camera))"), .image(image, rect)] + facts.enumerated().map { i, t in
                .text(Self.fit(t, 782, 9), at: CGPoint(x: 30, y: rect.maxY + 18 + Double(i) * 13), size: 9, grey: i == 3 ? 0.35 : 0, bold: false)
            })
        }
    }
}
