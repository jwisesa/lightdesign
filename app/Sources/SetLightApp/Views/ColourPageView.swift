import SetLightCore
import SwiftUI

/// Halaman Warna: level, kurva, primer, gaya (saturasi, lift/gamma/gain), vektor warna, primer layar. Dijalankan sebelum pipeline warna kamera (dan LUT); urutan dan ruang kerjanya ada di ColourGrade.swift.
struct ColourPageView: View {
    @Bindable var model: AppModel
    @State private var tab = 0
    @State private var channel = 0   // 0 master, 1 R, 2 G, 3 B
    @State fileprivate var vector = 0    // 0...5 = R, Y, G, C, B, M

    fileprivate var grade: Binding<ColourGrade> {
        Binding(get: { model.document.colour?.grade ?? ColourGrade() }, set: { v in
            var c = model.document.colour ?? ColourSetup()
            c.grade = v.isIdentity ? nil : v.clamped()
            model.document.colour = c
        })
    }
    private static let channels = ["Master", "R", "G", "B"]
    fileprivate static let vectors = ["Merah", "Kuning", "Hijau", "Cyan", "Biru", "Magenta"]
    fileprivate var display: Binding<String> {
        Binding(get: { model.document.colour?.displayPrimaries.rawValue ?? DisplayPrimaries.srgb.rawValue }, set: { v in
            var c = model.document.colour ?? ColourSetup()
            c.display = v == DisplayPrimaries.srgb.rawValue ? nil : v
            model.document.colour = c
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Warna").font(.headline)
                Spacer()
                Button("Reset semua") { grade.wrappedValue = ColourGrade(); display.wrappedValue = DisplayPrimaries.srgb.rawValue }
                    .disabled(grade.wrappedValue.isIdentity && display.wrappedValue == DisplayPrimaries.srgb.rawValue)
            }
            Picker("", selection: $tab) {
                Text("Level").tag(0); Text("Kurva").tag(1); Text("Primer").tag(2); Text("Gaya").tag(3); Text("Vektor").tag(4); Text("Layar").tag(5)
            }.pickerStyle(.segmented).labelsHidden()
            if tab < 2 {
                Picker("Kanal", selection: $channel) { ForEach(0..<4, id: \.self) { Text(Self.channels[$0]).tag($0) } }
                    .pickerStyle(.segmented)
            }
            switch tab {
            case 0: levels
            case 1: curves
            case 2: primaries
            case 3: style
            case 4: vectors
            default: displayPage
            }
            Text("Urutan: level, kurva, gaya dan vektor, primer, lalu pipeline kamera (noise, gamut, log, LUT). Level, kurva, gaya, dan vektor bekerja pada nilai sRGB-encoded dari sinyal linear Rec.709; primer pada cahaya linear. Layar = encoding keluaran akhir. Pengaturan identitas = gambar tidak berubah.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Selesai") { model.showColourPage = false }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 480)
        .environment(model)   // sheets do not inherit it; ScrubField needs it (crashed without)
    }

    // MARK: Level

    private func levelsBinding(_ c: Int) -> Binding<Levels> {
        Binding(get: { let g = grade.wrappedValue; return [g.master, g.red, g.green, g.blue][c] }, set: { v in
            var g = grade.wrappedValue
            switch c { case 0: g.master = v; case 1: g.red = v; case 2: g.green = v; default: g.blue = v }
            grade.wrappedValue = g
        })
    }

    private var levels: some View {
        let l = levelsBinding(channel)
        return VStack(alignment: .leading, spacing: 6) {
            row("Input hitam", l.inBlack, 0...0.98)
            row("Gamma (tengah)", l.gamma, 0.1...10, digits: 2)
            row("Input putih", l.inWhite, 0.01...1)
            row("Output hitam", l.outBlack, 0...1)
            row("Output putih", l.outWhite, 0...1)
            Button("Reset level \(Self.channels[channel])") { l.wrappedValue = Levels() }
        }
    }

    fileprivate func row(_ title: String, _ b: Binding<Double>, _ r: ClosedRange<Double>, digits: Int = 3) -> some View {
        HStack { Text(title); Spacer(); ScrubField(title: title, value: b, range: r, step: 0.005, digits: digits) }
    }

    // MARK: Kurva

    private func curveBinding(_ c: Int) -> Binding<[CurvePoint]> {
        Binding(get: { let g = grade.wrappedValue; return [g.curveMaster, g.curveRed, g.curveGreen, g.curveBlue][c] }, set: { v in
            var g = grade.wrappedValue
            switch c { case 0: g.curveMaster = v; case 1: g.curveRed = v; case 2: g.curveGreen = v; default: g.curveBlue = v }
            grade.wrappedValue = g
        })
    }

    private var curves: some View {
        VStack(alignment: .leading, spacing: 6) {
            CurveEditor(points: curveBinding(channel), tint: [Color.primary, .red, .green, .blue][channel])
                .frame(width: 280, height: 280).frame(maxWidth: .infinity)
            Text("Seret titik; klik di kurva menambah titik; klik dua kali menghapus (ujung tetap). Spline monoton, tanpa overshoot.")
                .font(.caption2).foregroundStyle(.secondary)
            Button("Reset kurva \(Self.channels[channel])") { curveBinding(channel).wrappedValue = MonotoneCurve.identity }
        }
    }

    // MARK: Primer

    private var primaries: some View {
        let g = grade.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            Picker("Ruang grading", selection: Binding(get: { g.space }, set: { v in var n = grade.wrappedValue; n.space = v; grade.wrappedValue = n })) {
                ForEach(Gamut.gradeSpaces, id: \.id) { Text($0.name).tag($0.id) }
            }
            let w = g.gamut.white
            Text(String(format: "Putih xy %.5f, %.5f. Primer xy: ", w.x, w.y) + g.gamut.primaries.map { String(format: "(%.4f, %.4f)", $0.x, $0.y) }.joined(separator: " "))
                .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Mixer kanal 3x3 (baris = keluaran R, G, B) dikerjakan di ruang ini; adaptasi putih Bradford. Hanya aktif bila mixer bukan identitas.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(horizontalSpacing: 6, verticalSpacing: 4) {
                ForEach(0..<3, id: \.self) { r in
                    GridRow {
                        Text(["R", "G", "B"][r] + " keluar").frame(width: 70, alignment: .leading)
                        ForEach(0..<3, id: \.self) { c in
                            ScrubField(title: "mix", value: Binding(get: { grade.wrappedValue.mix[r * 3 + c] }, set: { v in
                                var n = grade.wrappedValue; n.mix[r * 3 + c] = v; grade.wrappedValue = n }), range: -2...2, step: 0.01)
                        }
                    }
                }
            }
            Button("Reset primer") { var n = grade.wrappedValue; (n.mix, n.space) = (ColourGrade.identityMix, Gamut.rec709.id); grade.wrappedValue = n }
        }
    }
}

extension ColourPageView {
    // MARK: Gaya (saturasi master, lift / gamma / gain)

    private func rgbRow(_ title: String, _ key: WritableKeyPath<ColourGrade, [Double]>, _ r: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 70, alignment: .leading)
            ForEach(0..<3, id: \.self) { i in
                ScrubField(title: title, value: Binding(get: { grade.wrappedValue[keyPath: key][i] }, set: { v in
                    var n = grade.wrappedValue; n[keyPath: key][i] = v; grade.wrappedValue = n }), range: r, step: 0.005, digits: 3)
            }
        }
    }

    var style: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Saturasi master", Binding(get: { grade.wrappedValue.sat }, set: { v in var n = grade.wrappedValue; n.sat = v; grade.wrappedValue = n }), 0...2, digits: 2)
            HStack { Text("").frame(width: 70); Text("R").frame(maxWidth: .infinity); Text("G").frame(maxWidth: .infinity); Text("B").frame(maxWidth: .infinity) }
                .font(.caption).foregroundStyle(.secondary)
            rgbRow("Lift", \.lift, -0.5...0.5)
            rgbRow("Gamma", \.gamma, 0.2...5)
            rgbRow("Gain", \.gain, 0...4)
            Text("Lift menaikkan hitam, gain mengatur putih, gamma > 1 mencerahkan tengah (definisi sendiri, tertulis di ColourGrade.swift). Saturasi memakai luma Rec.709.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Reset gaya") {
                var n = grade.wrappedValue
                (n.sat, n.lift, n.gamma, n.gain) = (1, [0, 0, 0], [1, 1, 1], [1, 1, 1])
                grade.wrappedValue = n
            }
        }
    }

    // MARK: Vektor warna (hue / saturasi / luminans per primer)

    private func vecRow(_ title: String, _ key: WritableKeyPath<ColourGrade, [Double]>) -> some View {
        row(title, Binding(get: { grade.wrappedValue[keyPath: key][vector] }, set: { v in
            var n = grade.wrappedValue; n[keyPath: key][vector] = v; grade.wrappedValue = n }), -1...1, digits: 2)
    }

    var vectors: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Vektor", selection: $vector) { ForEach(0..<6, id: \.self) { Text(Self.vectors[$0]).tag($0) } }.pickerStyle(.segmented)
            vecRow("Hue (±30°)", \.vecHue)
            vecRow("Saturasi", \.vecSat)
            vecRow("Luminans", \.vecLum)
            Text("Tiap piksel memakai bobot segitiga di sekitar sudut hue vektor (0, 60, ... 300°; bobot menjumlah 1). Abu-abu tidak berubah.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Reset \(Self.vectors[vector])") {
                    var n = grade.wrappedValue; (n.vecHue[vector], n.vecSat[vector], n.vecLum[vector]) = (0, 0, 0); grade.wrappedValue = n
                }
                Button("Reset semua vektor") {
                    var n = grade.wrappedValue
                    (n.vecHue, n.vecSat, n.vecLum) = ([Double](repeating: 0, count: 6), [Double](repeating: 0, count: 6), [Double](repeating: 0, count: 6))
                    grade.wrappedValue = n
                }
            }
        }
    }

    // MARK: Layar

    var displayPage: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Primer layar", selection: display) { ForEach(DisplayPrimaries.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) } }
            Text("Encoding keluaran monitor dan Export Still (PNG diberi profil warna yang sesuai). Bawaan sRGB: gambar sama persis seperti sebelumnya. Warna di dalam gamut Rec.709 tampak sama; yang berubah nilai kodenya dan profilnya. Tampilan Log dan LUT tidak diubah (bukan sinyal tampilan); denah/PDF tetap sRGB.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Reset layar") { display.wrappedValue = DisplayPrimaries.srgb.rawValue }.disabled(display.wrappedValue == DisplayPrimaries.srgb.rawValue)
        }
    }
}

/// Draggable monotone-spline curve on 0...1. First and last point keep x = 0 and 1.
private struct CurveEditor: View {
    @Binding var points: [CurvePoint]
    var tint: Color
    @State private var dragging: Int?

    var body: some View {
        GeometryReader { geo in
            let s = geo.size
            ZStack {
                Canvas { ctx, size in
                    var grid = Path()
                    for i in 1..<4 {
                        let f = CGFloat(i) / 4
                        grid.move(to: CGPoint(x: f * size.width, y: 0)); grid.addLine(to: CGPoint(x: f * size.width, y: size.height))
                        grid.move(to: CGPoint(x: 0, y: f * size.height)); grid.addLine(to: CGPoint(x: size.width, y: f * size.height))
                    }
                    ctx.stroke(grid, with: .color(.secondary.opacity(0.25)), lineWidth: 1)
                    var diag = Path(); diag.move(to: CGPoint(x: 0, y: size.height)); diag.addLine(to: CGPoint(x: size.width, y: 0))
                    ctx.stroke(diag, with: .color(.secondary.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    var curve = Path()
                    for i in 0...128 {
                        let x = Double(i) / 128, y = MonotoneCurve.eval(points, x)
                        let p = CGPoint(x: x * size.width, y: (1 - y) * size.height)
                        i == 0 ? curve.move(to: p) : curve.addLine(to: p)
                    }
                    ctx.stroke(curve, with: .color(tint), lineWidth: 2)
                    for p in points {
                        let c = CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(tint))
                    }
                }
            }
            .background(Color.black.opacity(0.15))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let x = min(max(v.location.x / s.width, 0), 1), y = min(max(1 - v.location.y / s.height, 0), 1)
                if dragging == nil {
                    if let i = points.indices.min(by: { dist(pt(points[$0], s), v.startLocation) < dist(pt(points[$1], s), v.startLocation) }),
                       dist(pt(points[i], s), v.startLocation) < 12 { dragging = i }
                    else {
                        let sx = min(max(v.startLocation.x / s.width, 0.01), 0.99)
                        points.append(CurvePoint(sx, MonotoneCurve.eval(points, sx)))
                        points.sort { $0.x < $1.x }
                        dragging = points.firstIndex { $0.x == sx }
                    }
                }
                guard let i = dragging, points.indices.contains(i) else { return }
                let last = points.count - 1
                let lo = i == 0 ? 0 : points[i - 1].x + 0.01, hi = i == last ? 1 : points[i + 1].x - 0.01
                points[i] = CurvePoint(i == 0 ? 0 : i == last ? 1 : min(max(x, lo), hi), y)
            }.onEnded { _ in dragging = nil })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { v in
                guard let i = points.indices.min(by: { dist(pt(points[$0], s), v.location) < dist(pt(points[$1], s), v.location) }),
                      dist(pt(points[i], s), v.location) < 12, i != 0, i != points.count - 1 else { return }
                points.remove(at: i)
            })
        }
    }
    private func pt(_ p: CurvePoint, _ s: CGSize) -> CGPoint { CGPoint(x: p.x * s.width, y: (1 - p.y) * s.height) }
    private func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
}
