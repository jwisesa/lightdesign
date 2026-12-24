import SetLightCore
import SwiftUI
import simd

/// The plan over the third eye while building: walls, openings, what is being drawn, and measures. Its own view, so a
/// moving pointer redraws neither the set nor the panels.
struct BuildOverlay: View {
    let model: AppModel
    let size: CGSize

    private struct Line { var points: [CGPoint], color: Color, width = 1.5, dash: [CGFloat] = [] }
    private struct Mark { var text: String, at: CGPoint, strong = false }

    var body: some View {
        let (lines, dots, marks) = drawing
        Canvas { context, _ in
            for l in lines {
                var path = Path()
                path.addLines(l.points)
                context.stroke(path, with: .color(l.color), style: StrokeStyle(lineWidth: l.width, lineCap: .round, lineJoin: .round, dash: l.dash))
            }
            for d in dots {
                let r = CGRect(x: d.x - 4, y: d.y - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: r), with: .color(Theme.tape))
                context.stroke(Path(ellipseIn: r), with: .color(.black.opacity(0.7)), lineWidth: 1)
            }
            for m in marks {
                let text = context.resolve(Text(m.text).font(.callout.monospacedDigit().bold()).foregroundStyle(m.strong ? Theme.tapeInk : .white))
                let s = text.measure(in: CGSize(width: 300, height: 40)), box = CGRect(x: m.at.x - s.width / 2 - 5, y: m.at.y - s.height / 2 - 1, width: s.width + 10, height: s.height + 2)
                context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(m.strong ? Theme.tape : .black.opacity(0.82)))
                context.draw(text, at: m.at)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var drawing: (lines: [Line], dots: [CGPoint], marks: [Mark]) {
        let doc = model.shown, build = model.build, room = build.room ?? doc.room, building = model.tool == .build
        let picked = model.selection.flatMap { s in room.wallList.firstIndex { .wall($0.id) == s } }
        guard building || build.room != nil || picked != nil, room.outdoor == nil, room.invisible != true else { return ([], [], []) }
        let m = ViewMath.orbit(doc.orbit, aspect: size.width / max(size.height, 1))
        func at(_ p: SIMD2<Double>, _ y: Double = 0) -> CGPoint? { ViewMath.project(SIMD3(p.x, y, p.y), view: m.view, proj: m.proj, size: size) }
        var lines: [Line] = [], dots: [CGPoint] = [], marks: [Mark] = []
        func add(_ p: [CGPoint?], _ color: Color, _ width: Double = 1.5, _ dash: [CGFloat] = []) {
            let q = p.compactMap { $0 }
            if q.count == p.count { lines.append(Line(points: q, color: color, width: width, dash: dash)) }
        }
        /// Beside the middle of a line, on the side away from the middle of the set.
        func measure(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ text: String, _ off: Double = 18, strong: Bool = false) {
            guard let a = at(p), let b = at(q), let c = at(room.boundsCentre) else { return }
            var n = SIMD2(Double(a.y - b.y), Double(b.x - a.x))
            n = simd_length(n) > 1 ? simd_normalize(n) : SIMD2(0, -1)
            let mid = SIMD2(Double(a.x + b.x), Double(a.y + b.y)) / 2
            if simd_dot(n, mid - SIMD2(Double(c.x), Double(c.y))) < 0 { n = -n }
            let half = Double(text.count) * 4 + 5   // about the label's half width
            let k = off + abs(n.x) * half - abs(n.x) * 8
            marks.append(Mark(text: text, at: CGPoint(x: mid.x + n.x * k, y: mid.y + n.y * k), strong: strong))
        }

        let list = room.wallList, changing = build.active
        for (i, w) in list.enumerated() {
            let p = w.a.simd, q = w.b.simd, on = i == picked || changing.walls.contains(w.id), H = room.height(ofWall: i)
            guard building || on || build.room != nil else { continue }
            let color = on ? Theme.tape : Color.white.opacity(w.id == build.hovered ? 0.95 : 0.55)
            add([at(p), at(q)], color, on ? 4 : w.id == build.hovered ? 3 : 1.5, w.wild == true ? [6, 5] : [])
            if on { add([at(p), at(p, H), at(q, H), at(q)], color.opacity(0.7), 1.5) }
            if on, changing.opening == nil, i != picked || model.opening == nil { measure(p, q, "\(num(w.length)) m", strong: i == picked) }
        }
        for (k, w) in (room.windows ?? []).enumerated() where list.indices.contains(w.wall) {
            let wall = list[w.wall], on = k == changing.opening || (changing.opening == nil && k == model.opening && picked == w.wall)
            guard building || on else { continue }
            func along(_ s: Double) -> SIMD2<Double> { wall.middle + wall.direction * s }
            let l = along(w.centerM - w.widthM / 2), r = along(w.centerM + w.widthM / 2), y = (w.sillM, w.sillM + w.heightM)
            let color = on ? Theme.spikes[4] : Theme.spikes[4].opacity(0.6)
            add([at(l, y.0), at(r, y.0), at(r, y.1), at(l, y.1), at(l, y.0)], color, on ? 5 : 3)
            if on {
                let d = room.distances(of: w)
                if d.a > 0.005 { measure(wall.a.simd, l, num(d.a)) }
                if d.b > 0.005 { measure(r, wall.b.simd, num(d.b)) }
            }
        }
        if let i = picked, changing.walls.isEmpty, changing.opening == nil {   // the names the settings use
            let d = list[i].direction * 0.18
            for (name, p) in [("A", list[i].a.simd - d), ("B", list[i].b.simd + d)] { if let p = at(p) { marks.append(Mark(text: name, at: p, strong: true)) } }
        }
        guard building else { return (lines, dots, marks) }
        dots += room.corners.compactMap { at($0) }
        if let pointer = build.pointer {
            for g in pointer.guides { add([at(g[0]), at(g[1])], Theme.spikes[1].opacity(0.9), 1, [4, 4]) }
            if let last = build.chain.last?.at {
                let length = SetBuild.length(build.typed), end = length.map { SetBuild.point(from: last, toward: pointer.point, length: $0) } ?? pointer.point
                add([at(last), at(end)], Theme.tape, 4)
                measure(last, end, build.typed.isEmpty ? "\(num(simd_distance(last, end))) m" : "\(build.typed)▏m", strong: !build.typed.isEmpty)
            }
            if let p = at(pointer.point) {
                add([CGPoint(x: p.x - 9, y: p.y), CGPoint(x: p.x + 9, y: p.y)], Theme.tape)
                add([CGPoint(x: p.x, y: p.y - 9), CGPoint(x: p.x, y: p.y + 9)], Theme.tape)
            }
        }
        dots += build.chain.compactMap { at($0.at) }
        return (lines, dots, marks)
    }
}

/// One line that says what to do next, and the way out.
struct BuildHint: View {
    let model: AppModel

    private var text: String {
        let build = model.build
        if let problem = model.buildProblem { return problem }
        if let note = build.note { return note }
        if !build.typed.isEmpty { return "\(build.typed) m: press Return for a wall exactly this long" }
        if !build.chain.isEmpty { return "Click the next corner, or type a length and press Return. Click the first corner to close the room. Esc stops." }
        if let press = build.press, press.dragging, case .floor = press.grab { return "Release to make the room" }
        if model.opening != nil { return "Drag the opening along its wall. ⌫ removes it. Sizes are in the left column." }
        if model.selectedWall != nil { return "Drag the wall to move it, ⌫ removes it, L locks it. Click it again to start a new wall there. Sizes are in the left column." }
        return "Drag on the floor to make a room, or click corner by corner. Drag walls and corners to change them. Doors and windows are in the library below."
    }

    var body: some View {
        let problem = model.buildProblem != nil
        HStack(spacing: 10) {
            Text(text).font(.callout).foregroundStyle(problem || model.build.note != nil ? Theme.assumed : .primary)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading)
            if model.panelDocument.isLocked(.room) {
                Button("Unlock Room") { model.toggleLocked(.room) }
            } else if !problem, !model.panelDocument.room.wallList.isEmpty {
                Button("Clear Walls") { model.startEmpty() }.help("Takes every wall, door and window away, to start on an empty floor. ⌘Z brings them back")
            }
            Button("Done") { model.toggleBuild() }.help("Back to where the view was (B)")
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.ground.opacity(0.95), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
    }
}

/// The settings of one wall and what is in it.
struct WallSections: View {
    let model: AppModel
    let index: Int

    var body: some View {
        let room = model.document.room, list = room.wallList
        if list.indices.contains(index) {
            let w = list[index], locked = model.document.isLocked(.wall(w.id))
            TapeSection("Wall") {
                Group {
                    NumberRow(title: "Length", value: Binding(get: { w.length }, set: { v in model.setRoom { $0.setLength(ofWall: index, v) } }), unit: "m", range: 0.1...100)
                        .help("End B moves, with the wall attached to it, so a rectangular room stays rectangular")
                    NumberRow(title: "Height", value: Binding(get: { room.height(ofWall: index) }, set: { v in update { $0.heightM = v == room.height ? nil : v } }),
                              unit: "m", range: 0.3...20, reset: room.height)
                        .help("The room's height unless set. Under a ceiling a wall is never taller than the room")
                    NumberRow(title: "Thickness", value: Binding(get: { w.thicknessM ?? 0.10 }, set: { v in update { $0.thicknessM = v == 0.10 ? nil : v } }),
                              unit: "m", range: 0.02...1, step: 0.01, reset: 0.10)
                        .help("0.10 m is ASSUMED. Outer walls grow outward: the floor keeps its size")
                }
                .disabled(locked)
                Toggle("Wild (taken out for the shot)", isOn: Binding(get: { w.wild == true }, set: { _ in model.toggleHidden(.wall(w.id)) }))
                    .help("Neither seen nor in the light's way; it stays on the plan as a dashed line")
            }
            TapeSection("Finish") {
                let seen = model.panelDocument.facing(wall: index)
                if room.hasTwoSides(wall: index) {
                    FinishRows(model: model, title: "Side facing you", place: .wall(index, left: seen))
                    FinishRows(model: model, title: "Other side", place: .wall(index, left: !seen))
                } else { FinishRows(model: model, title: "Finish", place: .wall(index, left: seen)) }
                if room.isCycPainted(index) { Text("This wall is part of the cyc and shows the cyc's paint. Change that in the room settings.").foregroundStyle(Theme.assumed) }
                let f = room.finish(wall: index, left: seen)
                Button("Apply to All Walls") { model.setFinish(f, at: .allWalls) }.disabled(f == nil)
            }
            .disabled(locked)
            ForEach(room.openings(onWall: index), id: \.self) { k in opening(k, on: w).disabled(locked) }
            TapeSection("Add to this wall") {
                ForEach(OpeningKind.all) { kind in
                    Button("\(kind.name), \(num(kind.widthM)) × \(num(kind.heightM)) m") { model.addOpening(kind) }
                }
                Text("Sizes are ASSUMED. Or drag one from the library onto a wall.").foregroundStyle(.secondary)
            }
            .disabled(locked)
        }
    }

    private func update(_ change: (inout Wall) -> Void) { model.setRoom { $0.updateWall(index, change) } }

    /// Safe while a removed row is still on screen.
    private func value(_ k: Int, _ get: @escaping (Room, SetLightCore.Window) -> Double, _ set: @escaping (inout SetLightCore.Window, Room, Double) -> Void) -> Binding<Double> {
        Binding(get: {
            let r = model.document.room
            return r.windows?.indices.contains(k) == true && r.wallList.indices.contains(r.windows![k].wall) ? get(r, r.windows![k]) : 0
        }, set: { v in
            model.setRoom { r in
                guard r.windows?.indices.contains(k) == true else { return false }
                var w = r.windows![k]
                set(&w, r, v)
                r.windows![k] = r.fitted(w)
                return true
            }
        })
    }

    private func opening(_ k: Int, on wall: Wall) -> some View {
        let w = model.document.room.windows![k]
        return TapeSection(w.title) {
            NumberRow(title: "Width", field: "\(w.title) \(k + 1) width", value: value(k, { $1.widthM }, { $0.widthM = $2 }), unit: "m", range: 0.1...50)
            NumberRow(title: "Height", field: "\(w.title) \(k + 1) height", value: value(k, { $1.heightM }, { $0.heightM = $2 }), unit: "m", range: 0.1...20)
            NumberRow(title: "Sill", field: "\(w.title) \(k + 1) sill", value: value(k, { $1.sillM }, { $0.sillM = $2 }), unit: "m", range: 0...20)
                .help("Height of its lower edge above the floor")
            NumberRow(title: "From corner A", field: "\(w.title) \(k + 1) from corner A",
                      value: value(k, { $0.distances(of: $1).a }, { w, r, v in w.centerM += v - r.distances(of: w).a }), unit: "m", range: 0...100, step: 0.1)
            NumberRow(title: "From corner B", field: "\(w.title) \(k + 1) from corner B",
                      value: value(k, { $0.distances(of: $1).b }, { w, r, v in w.centerM -= v - r.distances(of: w).b }), unit: "m", range: 0...100, step: 0.1)
            Button("Remove \(w.title)", role: .destructive) { model.opening = nil; model.editRoom { $0.removeOpening(k); return true } }
        }
    }
}

/// Choose a finish, and for a paint its colour.
struct FinishRows: View {
    let model: AppModel
    let title: String
    let place: Room.Place

    var body: some View {
        let room = model.document.room, f = room.finish(at: place), m = f.flatMap { f in model.catalog.materials.first { $0.id == f.material } }
        let use = switch place { case .ceiling: "ceiling"; case .floor: "floor"; default: "wall" }
        let all = model.catalog.materials.filter { $0.use.contains(use) }
        LabeledContent(title) {
            Menu {
                Section("Paint") { ForEach(all.filter { $0.folder == nil }, content: choice) }
                Section("Material") { ForEach(all.filter { $0.folder != nil }, content: choice) }
                Divider()
                Button("None (plain grey)") { model.setFinish(nil, at: place) }
            } label: {
                if let m { Label { Text(m.name) } icon: { icon(m) } } else { Text(f == nil ? "None" : "Unknown finish") }
            }
            .labelStyle(.titleAndIcon)
            .accessibilityLabel("\(title) finish")
        }
        if let f {
            if m?.paint == true {
                ColorPicker("Colour", selection: Binding(get: { let c = f.colour; return Color(.sRGBLinear, red: c.x, green: c.y, blue: c.z) }, set: { set(f, $0) }), supportsOpacity: false)
                    .help("How light the colour is sets how much light the surface gives back")
            }
            NumberRow(title: f.reflectance == nil ? "Reflectance (typical)" : "Reflectance", field: "\(title) reflectance", value: Binding(get: { f.reflectance ?? m?.reflectance ?? 0.5 }, set: { v in change { $0.reflectance = v == m?.reflectance ? nil : v } }),
                      range: Finish.reflectances, step: 0.05, reset: m?.reflectance)
                .help("How much of the light that falls on it comes back. " + (m.map { "\(num($0.reflectance)) is typical for \($0.name.lowercased()) (\($0.basis == "ASSUMED" ? "ASSUMED" : "published table")), not measured on your set" } ?? "This finish is not in the library"))
        }
    }

    private func icon(_ m: SurfaceMaterial) -> Image {
        guard let picture = FinishSwatch.image(m) else { return Image(systemName: "square") }
        return Image(nsImage: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in picture.draw(in: r, from: NSRect(x: 12, y: 0, width: 72, height: 72), operation: .copy, fraction: 1); return true })
    }

    private func choice(_ m: SurfaceMaterial) -> some View {
        Button { model.setFinish(Finish(m.id), at: place) } label: { Label { Text(m.name) } icon: { icon(m) } }.labelStyle(.titleAndIcon)
    }

    private func change(_ edit: (inout Finish) -> Void) {
        guard var f = model.document.room.finish(at: place) else { return }
        edit(&f)
        model.setRoom { $0.setFinish(f, at: place) }
    }

    private func set(_ f: Finish, _ colour: Color) {
        let c = colour.resolve(in: EnvironmentValues())
        let rgb = [c.linearRed, c.linearGreen, c.linearBlue].map { min(max(Double($0), 0.002), 1) }
        change { ($0.tint, $0.reflectance) = (rgb, min(max(0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2], Finish.reflectances.lowerBound), Finish.reflectances.upperBound)) }
    }
}

/// A room from above, to fit.
struct PlanArt: View {
    let room: Room
    var body: some View {
        Canvas { context, size in
            let b = room.bounds, span = room.boundsSize, k = min((size.width - 20) / span.x, (size.height - 14) / span.y), mid = (b.min + b.max) / 2
            func at(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: size.width / 2 + (p.x - mid.x) * k, y: size.height / 2 + (p.y - mid.y) * k) }
            func line(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ color: Color, _ width: Double) {
                var path = Path()
                path.addLines([at(p), at(q)])
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: width > 3 ? .butt : .square))
            }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.16)))
            for area in room.floorAreas {
                var path = Path()
                path.addLines(area.map(at))
                context.fill(path, with: .color(Color(white: 0.34)))
            }
            let list = room.wallList
            if room.outdoor == nil { for w in list where w.wild != true { line(w.a.simd, w.b.simd, Theme.tape, 3) } }
            for w in room.windows ?? [] where list.indices.contains(w.wall) {
                let wall = list[w.wall], d = wall.direction * (w.widthM / 2), c = wall.middle + wall.direction * w.centerM
                line(c - d, c + d, w.passage == true || w.door == true ? Color(white: 0.34) : Theme.spikes[4], 4)
            }
        }
        .frame(maxWidth: .infinity).frame(height: thumbnailSize.height).clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}

/// An opening drawn to scale in a piece of wall.
struct OpeningArt: View {
    let kind: OpeningKind
    var body: some View {
        Canvas { context, size in
            let k = size.height / 2.7, ground = size.height - 4
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: ground)), with: .color(Color(white: 0.42)))
            context.fill(Path(CGRect(x: 0, y: ground, width: size.width, height: 4)), with: .color(Color(white: 0.25)))
            let r = CGRect(x: (size.width - kind.widthM * k) / 2, y: ground - (kind.sillM + kind.heightM) * k, width: kind.widthM * k, height: kind.heightM * k)
            context.fill(Path(r), with: .color(kind.passage ? .black : kind.door ? Color(red: 0.36, green: 0.27, blue: 0.2) : Color(red: 0.62, green: 0.76, blue: 0.88)))
            var bars = Path(r)
            if !kind.passage, kind.widthM > 1 { bars.move(to: CGPoint(x: r.midX, y: r.minY)); bars.addLine(to: CGPoint(x: r.midX, y: r.maxY)) }
            if !kind.passage, !kind.door { bars.move(to: CGPoint(x: r.minX, y: r.midY)); bars.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }
            context.stroke(bars, with: .color(Theme.tape), lineWidth: 1.5)
        }
        .frame(maxWidth: .infinity).frame(height: thumbnailSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
