import SetLightCore
import SetLightRender
import SwiftUI

/// The centre: large view, bottom dock, timeline; or the monitor beside the camera page. Both viewports are fixed
/// siblings here and only their frames change, so docking, floating, hiding, swapping and the camera page never
/// rebuild a Metal view.
struct Stage: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Panel frame while its header is dragged, and the frame it started from.
    @State private var drag: (from: CGRect, now: CGRect)?
    @AppStorage("dockHeight") private var dockHeight = 300.0

    var body: some View {
        GeometryReader { geo in
            let swapped = model.swapped, hidden = model.monitorHidden
            let state = model.dock
            let timeline = model.showTimeline ? DockLayout.timelineHeight : 0
            let dock = min(max(dockHeight, 200), max(200, geo.size.height - timeline - 240))   // the large view keeps 240
            let layout = DockLayout(geo.size, slotShown: !state.floating && !hidden, dock: dock, timeline: timeline)
            let onCameraPage = model.page == .camera
            let columns = min(max(geo.size.width * 0.62, 860), 1080)
            let picture = CGRect(x: 0, y: 0, width: max(0, geo.size.width - columns), height: min((geo.size.width - columns) / aspect, geo.size.height * 0.6))
            let parked = state.floating ? layout.floating(state.size, corner: state.corner, aspect: aspect) : layout.slot
            // hidden and docked there is no slot: the hidden view waits at its floating spot
            let inset = drag?.now ?? (parked.width > 0 ? parked : layout.floating(state.size, corner: state.corner, aspect: aspect))
            let overDock = drag.map { $0.now.minY + DockLayout.header / 2 > layout.main.maxY } ?? false

            ZStack(alignment: .topLeading) {
                Theme.panel
                DockPanel(model: model).placed(layout.sheet.union(layout.scope))
                    .opacity(onCameraPage ? 0 : 1).allowsHitTesting(!onCameraPage).accessibilityHidden(onCameraPage)
                if onCameraPage {
                    ScopeColumn(model: model).placed(CGRect(x: 0, y: picture.maxY, width: picture.width, height: geo.size.height - picture.maxY))
                    CameraPage(model: model).placed(CGRect(x: picture.width, y: 0, width: columns, height: geo.size.height))
                } else {
                    if model.showTimeline {
                        Timeline(model: model).placed(CGRect(x: 0, y: layout.slot.maxY, width: geo.size.width, height: timeline))
                    }
                    resizer(total: geo.size.height - timeline).placed(CGRect(x: 0, y: layout.main.maxY - 4, width: geo.size.width, height: 8)).zIndex(1)
                }

                pane("Third eye", isInset: swapped && !onCameraPage, area: geo.size, layout: layout) { ThirdEyeView(model: model) }
                    .placed(swapped ? inset : layout.main)
                    .opacity(onCameraPage ? 0 : 1).allowsHitTesting(!onCameraPage).accessibilityHidden(onCameraPage)
                    .zIndex(swapped ? 2 : 0)
                pane("Monitor", isInset: !swapped && !onCameraPage, area: geo.size, layout: layout) { MonitorView(model: model) }
                    .placed(onCameraPage ? picture : swapped ? layout.main : inset)
                    .opacity(hidden ? 0 : 1)
                    .allowsHitTesting(!hidden)
                    .accessibilityHidden(hidden)
                    .zIndex(swapped ? 0 : 2)

                if overDock {
                    Rectangle().strokeBorder(Theme.tape, lineWidth: 2)
                        .placed(DockLayout(geo.size, slotShown: true, dock: dock, timeline: timeline).slot)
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

    /// The dock's upper edge: drag it for a bigger library or a bigger set; double-click for the usual height.
    private func resizer(total: Double) -> some View {
        Color.clear.contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("stage")).onChanged { dockHeight = min(max(total - $0.location.y, 200), max(200, total - 240)) })
            .onTapGesture(count: 2) { dockHeight = 300 }
            .help("Drag to resize")
            .accessibilityHidden(true)
    }

    private var glide: SwiftUI.Animation? { reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.26) }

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
            Button(model.dock.floating ? "Dock" : "Float") { withAnimation(glide) { model.dock.floating.toggle() } }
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
                withAnimation(glide) {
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

/// The dock beside the monitor: library, light schedule or scopes.
struct DockPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Array(DockTab.allCases.enumerated()), id: \.element) { i, tab in
                    Button { model.dockTab = tab } label: {
                        Group {
                            if model.dockTab == tab { TapeLabel(tab.rawValue) } else {
                                Text(tab.rawValue.uppercased()).font(Theme.label(12)).tracking(Theme.labelTracking).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 2)
                            }
                        }
                        .fixedSize().frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(tab.rawValue) (⌘\(i + 3))")
                    .accessibilityAddTraits(model.dockTab == tab ? .isSelected : [])
                }
                Spacer(minLength: 8)
                if model.dockTab == .library {
                    Picker("Shelf", selection: $model.library) { ForEach(LibraryKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            .padding(.horizontal, 12).frame(height: 38)
            ZStack {
                // stays mounted, so its search and scroll position survive a look at the other tabs
                LibraryView(model: model).opacity(model.dockTab == .library ? 1 : 0).allowsHitTesting(model.dockTab == .library).accessibilityHidden(model.dockTab != .library)
                switch model.dockTab {
                case .library: EmptyView()
                case .lights: LightSchedule(model: model)
                case .scopes: ScopeColumn(model: model, wide: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.panel)
        .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
        .overlay(alignment: .leading) { Theme.edge.frame(width: 1) }
    }
}

struct LightSchedule: View {
    let model: AppModel
    private static let widths = [58.0, 62, 56, 76, 44, 44, 50, 72]
    @State private var showPower = false

    var body: some View {
        let rows = FloorPlan.schedule(model.panelDocument, model.catalog, includeHidden: true)
        VStack(alignment: .leading, spacing: 6) {
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No lights on this set yet.").font(.callout).foregroundStyle(.secondary)
                    Button("Find a Fixture") { model.findInLibrary(.fixtures) }.help("Search the catalog (⌘F)")
                }
                .padding(.horizontal, 12)
                Spacer(minLength: 0)
            } else {
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical]) {
                        VStack(spacing: 0) {
                            line(eye: Color.clear, name: label("Light"),
                                 cells: ["Dimmer %", "CCT K", "Height m", "Lux to light", "W", "A", "Circuit", "Basis"].map { AnyView(label($0)) })
                                .foregroundStyle(.secondary)
                                .help("Lux to light: at the face, meter dome pointed at that light, occlusion not considered. The monitor readout holds the dome toward the camera, so its numbers differ.")
                            ForEach(rows, id: \.id) { row($0).transition(.opacity) }
                        }
                        .animation(.easeOut(duration: 0.15), value: rows.map(\.id))
                        .frame(width: max(geo.size.width, 660))
                        .frame(minHeight: geo.size.height, alignment: .top)
                    }
                }
                footer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel)
        .environment(model)   // for ScrubField's one-drag-one-undo
    }

    private var footer: some View {
        let plan = Power.plan(model.panelDocument, model.catalog)
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.summary).foregroundStyle(.secondary).help("At full output, switched-off lights included. \(Power.wattsHelp)")
                ForEach([plan.missingWarning, plan.supplyWarning].compactMap { $0 }, id: \.self) { Text($0).foregroundStyle(Theme.assumed) }
                if plan.circuits.contains(where: \.exceeds) { Text("A light exceeds one circuit").foregroundStyle(Theme.assumed) }
            }
            .font(.caption).monospacedDigit()
            Spacer()
            Button("Power…") { showPower = true }.controlSize(.small)
                .popover(isPresented: $showPower) { PowerForm(model: model) }
        }
        .padding(.horizontal, 12).padding(.bottom, 6)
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
                    AnyView(field(light, "head height", 2, { $0.position.y }, { $0.position.y = $1 }, 0...20, 0.05, 2)
                        .disabled(model.panelDocument.isLocked(.light(r.id)))),
                    AnyView(Text(on ? r.lux : "off")),
                    AnyView(Text(r.watts).help(Power.wattsHelp)),
                    AnyView(Text(r.amps)),
                    AnyView(Text(r.circuit)),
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

/// The location's mains. Back at the defaults, nothing is written to the scene.
private struct PowerForm: View {
    let model: AppModel

    private func value(_ path: WritableKeyPath<PowerSetting, Double>) -> Binding<Double> {
        Binding(get: { (model.document.power ?? PowerSetting())[keyPath: path] }, set: { v in set { $0[keyPath: path] = v } })
    }
    private func set(_ change: (inout PowerSetting) -> Void) {
        var p = model.document.power ?? PowerSetting()
        change(&p)
        model.document.power = p == PowerSetting() ? nil : p
    }
    private func row(_ title: String, _ v: Binding<Double>, _ choices: [Double], _ range: ClosedRange<Double>, _ step: Double, _ digits: Int) -> some View {
        LabeledContent(title) {
            HStack {
                if !choices.isEmpty {
                    Picker(title, selection: v) {
                        ForEach(Set(choices + [v.wrappedValue]).sorted(), id: \.self) { Text(num($0, 0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                ScrubField(title: title, value: v, range: range, step: step, digits: digits, width: 70)
            }
        }
    }

    var body: some View {
        Form {
            row("Volts", value(\.volts), [220, 230, 240, 120, 100], 90...480, 1, 0)
            row("Circuit A", value(\.circuitAmps), [6, 10, 13, 16, 20, 32], 1...400, 1, 0)
            row("Power factor (ASSUMED)", value(\.powerFactor), [], 0.5...1, 0.01, 2)
            row("Load factor (ASSUMED)", value(\.loadFactor), [], 0.5...1, 0.01, 2)
            row("Supply VA (0 = not checked)", Binding(get: { model.document.power?.supplyVA ?? 0 },
                                                      set: { v in set { $0.supplyVA = v > 0 ? v : nil } }), [], 0...1e7, 100, 0)
        }
        .padding(12).frame(width: 320)
        .environment(model)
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
    var wide = false   // in the dock: picture and numbers side by side

    /// Which encoding the scope shows: scene (display) or the recorded log codes.
    static func scopeTitle(_ model: AppModel) -> String {
        let d = model.panelDocument
        let v = model.catalog.colour.effectiveView(d.colour, body: d.camera.bodyId, lutLoaded: model.lutSummary != nil)
        guard v != .scene, let p = model.catalog.colour.profile(d.colour?.recording, body: d.camera.bodyId) else { return "Waveform · scene" }
        return v == .log ? "Waveform · \(p.curveName) codes" : v == .lut ? "Waveform · LUT output" : "Waveform · Rec.709 (scene)"
    }

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        layout {
            waveform.frame(maxWidth: wide ? 420 : .infinity)
            CameraReadout(model: model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel)
        .onAppear { model.scheduleScope() }   // not read while nobody was looking
    }

    private var waveform: some View {
        VStack(alignment: .leading, spacing: 6) {
            ReadoutKey(Self.scopeTitle(model))
            ZStack {
                Theme.viewportSurround
                if model.monitorHidden {
                    Text("Monitor hidden").font(.caption).foregroundStyle(.secondary)
                } else if let image = Self.image(model.waveform) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.none)
                }
            }
            .frame(minHeight: 72, maxHeight: wide ? .infinity : 160)
            .overlay { Rectangle().strokeBorder(Theme.edge) }
            .accessibilityElement()
            .accessibilityLabel("Luminance waveform of the monitor picture")
        }
        .padding(.horizontal, 12).padding(.top, wide ? 0 : 10).padding(.bottom, wide ? 12 : 0)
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
