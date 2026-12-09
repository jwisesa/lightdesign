import SetLightCore
import SetLightRender
import SwiftUI

/// The centre column: large view, bottom dock, timeline. Both viewports are fixed siblings here and only
/// their frames change, so docking, floating, hiding and swapping never rebuild a Metal view.
struct Stage: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Panel frame while its header is dragged, and the frame it started from.
    @State private var drag: (from: CGRect, now: CGRect)?

    var body: some View {
        GeometryReader { geo in
            let swapped = model.swapped, hidden = model.monitorHidden
            let state = model.dock
            let layout = DockLayout(geo.size, slotShown: !state.floating && !hidden)
            let parked = state.floating ? layout.floating(state.size, corner: state.corner, aspect: aspect) : layout.slot
            // hidden and docked there is no slot: the hidden view waits at its floating spot
            let inset = drag?.now ?? (parked.width > 0 ? parked : layout.floating(state.size, corner: state.corner, aspect: aspect))
            let overDock = drag.map { $0.now.minY + DockLayout.header / 2 > layout.main.maxY } ?? false

            ZStack(alignment: .topLeading) {
                Theme.panel
                LightSchedule(model: model).placed(layout.sheet)
                ScopeColumn(model: model).placed(layout.scope)
                Timeline(model: model)
                    .placed(CGRect(x: 0, y: layout.slot.maxY, width: geo.size.width, height: DockLayout.timelineHeight))

                pane("Third eye", isInset: swapped, area: geo.size, layout: layout) { ThirdEyeView(model: model) }
                    .placed(swapped ? inset : layout.main)
                    .zIndex(swapped ? 2 : 0)
                pane("Monitor", isInset: !swapped, area: geo.size, layout: layout) { MonitorView(model: model) }
                    .placed(swapped ? layout.main : inset)
                    .opacity(hidden ? 0 : 1)
                    .allowsHitTesting(!hidden)
                    .accessibilityHidden(hidden)
                    .zIndex(swapped ? 0 : 2)

                if overDock {
                    Rectangle().strokeBorder(Theme.tape, lineWidth: 2)
                        .placed(DockLayout(geo.size, slotShown: true).slot)
                        .allowsHitTesting(false)
                        .zIndex(3)
                }
                if hidden {
                    Button("Show Monitor") { model.toggleMonitor() }
                        .help("Show monitor (⇧⌘M)")
                        .padding(.trailing, 12).padding(.bottom, 30)
                        .frame(width: layout.main.width, height: layout.main.height, alignment: .bottomTrailing)
                        .zIndex(3)
                }
            }
            .coordinateSpace(.named("stage"))
        }
        .clipped()
    }

    private func pane(_ title: String, isInset: Bool, area: CGSize, layout: DockLayout,
                      @ViewBuilder content: () -> some View) -> some View {
        let floating = isInset && (model.dock.floating || drag != nil)
        return VStack(spacing: 0) {
            if isInset { header(title, area: area, layout: layout) }
            content().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .background(Theme.viewportSurround)
        .overlay { Rectangle().strokeBorder(floating ? Theme.edge : .clear).allowsHitTesting(false) }
        .shadow(color: .black.opacity(floating ? 0.6 : 0), radius: floating ? 14 : 0, y: floating ? 8 : 0)
    }

    private func header(_ title: String, area: CGSize, layout: DockLayout) -> some View {
        HStack(spacing: 4) {
            TapeLabel(title).lineLimit(1)
            Spacer(minLength: 4)
            if model.dock.floating {
                ForEach(MonitorDock.Size.allCases, id: \.self) { size in
                    Button(size.rawValue) { model.dock.size = size }
                        .fontWeight(model.dock.size == size ? .bold : .regular)
                        .foregroundStyle(model.dock.size == size ? Theme.tape : .secondary)
                        .accessibilityAddTraits(model.dock.size == size ? .isSelected : [])
                }
            }
            Button(model.dock.floating ? "Dock" : "Float") { model.dock.floating.toggle() }
            if !model.swapped {
                Button { model.toggleMonitor() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Hide monitor")
                    .help("Hide monitor (⇧⌘M)")
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 8)
        .frame(height: DockLayout.header)
        .background(Theme.panel)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .named("stage"))
            .onChanged { value in
                let from = drag?.from ?? {
                    if model.dock.floating { return layout.floating(model.dock.size, corner: model.dock.corner, aspect: aspect) }
                    // pulled out of the dock: the panel jumps under the pointer
                    var r = layout.floating(model.dock.size, corner: model.dock.corner, aspect: aspect)
                    r.origin = CGPoint(x: value.startLocation.x - r.width / 2, y: value.startLocation.y - DockLayout.header / 2)
                    return r
                }()
                var now = from.offsetBy(dx: value.translation.width, dy: value.translation.height)
                now.origin.x = min(max(now.minX, 0), max(0, area.width - now.width))
                now.origin.y = min(max(now.minY, 0), max(0, area.height - now.height))
                drag = (from, now)
            }
            .onEnded { _ in
                guard let end = drag?.now else { return }
                withAnimation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.26)) {
                    if end.minY + DockLayout.header / 2 > layout.main.maxY {
                        model.dock.floating = false
                    } else {
                        model.dock.floating = true
                        model.dock.corner = .nearest(CGPoint(x: end.midX, y: end.midY), in: layout.main.size)
                    }
                    drag = nil
                }
            })
    }

    private var aspect: Double {
        if model.swapped { return 16.0 / 9 }
        let picture = model.catalog.imageSensor(model.panelDocument.camera)
        return picture.widthMm / picture.heightMm
    }
}

private extension View {
    /// Real layout (not an offset), so AppKit views and their hit areas move with it.
    func placed(_ r: CGRect) -> some View {
        frame(width: max(0, r.width), height: max(0, r.height))
            .padding(.leading, max(0, r.minX))
            .padding(.top, max(0, r.minY))
    }
}

struct LightSchedule: View {
    let model: AppModel
    private static let widths = [58.0, 62, 56, 76, 72]

    var body: some View {
        let rows = FloorPlan.schedule(model.panelDocument, model.catalog, includeHidden: true)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TapeLabel("Light schedule")
                Spacer()
                ReadoutKey("\(rows.count)")
            }
            .padding(.horizontal, 12).padding(.top, 8)
            if rows.isEmpty {
                Text("No lights").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12)
                Spacer()
            } else {
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical]) {
                        VStack(spacing: 0) {
                            line(eye: Color.clear, name: label("Light"),
                                 cells: ["Dimmer %", "CCT K", "Height m", "Lux to light", "Basis"].map { AnyView(label($0)) })
                                .foregroundStyle(.secondary)
                                .help("Lux to light: at the face, meter dome pointed at that light, occlusion not considered. The monitor readout holds the dome toward the camera, so its numbers differ.")
                            ForEach(rows, id: \.id) { row($0) }
                        }
                        .frame(width: max(geo.size.width, 500))
                        .frame(minHeight: geo.size.height, alignment: .top)
                    }
                }
            }
        }
        .background(Theme.panel)
        .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
        .environment(model)   // for ScrubField's one-drag-one-undo
    }

    private func label(_ s: String) -> some View { Text(s.uppercased()).font(Theme.label(11)) }

    /// The same fields and limits as the inspector; one drag is one undo step.
    @ViewBuilder private func row(_ r: FloorPlan.Row) -> some View {
        if let light = model.panelDocument.lights.first(where: { $0.id == r.id }) {
            let selected = model.selection == .light(r.id), on = !model.panelDocument.isHidden(.light(r.id))
            let flag: Color? = selected ? nil : r.basis == "MISSING" ? Theme.missing : r.basis == "ASSUMED" ? Theme.assumed : nil
            let fixture = model.fixture(light.fixtureId)
            line(eye: Button { model.toggleHidden(.light(r.id)) } label: { Image(systemName: on ? "eye" : "eye.slash") }
                    .buttonStyle(.plain)
                    .help(on ? "Switch off" : "Switch on")
                    .accessibilityLabel("\(light.name) \(on ? "on" : "off")"),
                 name: HStack(spacing: 6) {
                    SpikeMark(color: Theme.spike(r.id), size: 10)
                    Button(r.name) { model.selection = .light(r.id) }
                        .buttonStyle(.plain).lineLimit(1)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                 },
                 cells: [
                    field(light, "dimmer percent", 0, { $0.dimmer * 100 }, { $0.dimmer = $1 / 100 }, 0...100, 1, 1),
                    field(light, "CCT", 1, { Photometry.cct($0, fixture) }, { $0.cctK = $1 }, Photometry.cctRange(fixture), 100, 0),
                    field(light, "head height", 2, { $0.position.y }, { $0.position.y = $1 }, 0...20, 0.05, 2),
                    AnyView(Text(on ? r.lux : "off")),
                    AnyView(Text(r.basis).font(Theme.label(12)).foregroundStyle(flag ?? (selected ? Theme.tapeInk : .secondary))),
                 ])
                .foregroundStyle(selected ? Theme.tapeInk : on ? Color.primary : .secondary)
                .background(selected ? Theme.tape : .clear)
                .contentShape(Rectangle())
                .onTapGesture { model.selection = .light(r.id) }
                .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
                .help("\(r.fixture) \(r.modifiers)\nCCT is the light's own; with gels it becomes \(r.cct).")
        }
    }

    private func field(_ light: LightInstance, _ title: String, _ i: Int, _ value: @escaping (LightInstance) -> Double,
                       _ set: @escaping (inout LightInstance, Double) -> Void,
                       _ range: ClosedRange<Double>, _ step: Double, _ digits: Int) -> AnyView {
        AnyView(ScheduleField(model: model, light: light, title: "\(light.name) \(title)", value: value, set: set,
                              range: range, step: step, digits: digits, width: Self.widths[i])
            .foregroundStyle(model.selection == .light(light.id) ? Theme.tapeInk : .primary))
    }

    private func line(eye: some View, name: some View, cells: [AnyView]) -> some View {
        HStack(spacing: 8) {
            eye.frame(width: 18)
            name.frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(zip(Self.widths, cells).enumerated()), id: \.offset) { _, cell in
                cell.1.lineLimit(1).frame(width: cell.0, alignment: .trailing)
            }
        }
        .font(.callout).monospacedDigit()
        .padding(.horizontal, 12)
        .frame(height: 26)
    }
}

/// Reads the live value in its own body: a drag redraws the numbers, not the whole schedule.
private struct ScheduleField: View {
    let model: AppModel
    let light: LightInstance
    let title: String
    let value: (LightInstance) -> Double
    let set: (inout LightInstance, Double) -> Void
    let range: ClosedRange<Double>
    let step: Double
    let digits: Int
    let width: Double

    var body: some View {
        let current = value(model.document.lights.first { $0.id == light.id } ?? light)
        ScrubField(title: title, value: Binding(get: { current }, set: { v in model.updateLight(light.id) { set(&$0, v) } }),
                   range: range, step: step, digits: digits, width: width)
    }
}

struct ScopeColumn: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TapeLabel("Waveform").padding(.horizontal, 12).padding(.top, 8)
            ZStack {
                Theme.viewportSurround
                if model.monitorHidden {
                    Text("Monitor hidden").font(.caption).foregroundStyle(.secondary)
                } else if let image = Self.image(model.waveform) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.none)
                }
            }
            .frame(height: 72)
            .overlay { Rectangle().strokeBorder(Theme.edge) }
            .padding(.horizontal, 12)
            .accessibilityElement()
            .accessibilityLabel("Luminance waveform of the monitor picture")
            CameraReadout(model: model)
        }
        .background(Theme.panel)
        .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
        .overlay(alignment: .leading) { Theme.edge.frame(width: 1) }
    }

    /// Tape-white dots, brighter where more pixels share a level.
    private static func image(_ bins: [Int]) -> CGImage? {
        let w = Renderer.scopeSize.width, h = AppModel.waveformLevels
        guard bins.count == w * h else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for (i, n) in bins.enumerated() where n > 0 {
            let a = min(255, 50 + n * 25)   // premultiplied
            px.replaceSubrange(i * 4 ..< i * 4 + 4, with: [UInt8(235 * a / 255), UInt8(231 * a / 255), UInt8(220 * a / 255), UInt8(a)])
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
