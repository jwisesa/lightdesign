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
        let picture = model.catalog.imageSensor(model.document.camera)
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

    var body: some View {
        let rows = FloorPlan.schedule(model.document, model.catalog)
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
                            line(["Light", "Dimmer", "CCT", "Height", "Lux to light", "Basis"].map { Text($0.uppercased()).font(Theme.label(11)) })
                                .foregroundStyle(.secondary)
                                .help("Lux to light: at the face, meter dome pointed at that light, occlusion not considered. The monitor readout holds the dome toward the camera, so its numbers differ.")
                            ForEach(rows, id: \.id) { row($0) }
                        }
                        .frame(width: max(geo.size.width, 450))
                        .frame(minHeight: geo.size.height, alignment: .top)
                    }
                }
            }
        }
        .background(Theme.panel)
        .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
    }

    private func row(_ r: FloorPlan.Row) -> some View {
        let selected = model.selection == .light(r.id)
        let flag: Color? = selected ? nil : r.basis == "MISSING" ? Theme.missing : r.basis == "ASSUMED" ? Theme.assumed : nil
        return Button { model.selection = .light(r.id) } label: {
            line([Text(r.name), Text(r.dimmer), Text(r.cct), Text(r.height), Text(r.lux),
                  Text(r.basis).font(Theme.label(12)).foregroundStyle(flag ?? (selected ? Theme.tapeInk : .secondary))],
                 spike: Theme.spike(r.id))
                .foregroundStyle(selected ? Theme.tapeInk : .primary)
                .background(selected ? Theme.tape : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
        .help("\(r.fixture) \(r.modifiers)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func line(_ cells: [Text], spike: Color? = nil) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                if let spike { SpikeMark(color: spike, size: 10) }
                cells[0].lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(zip([52.0, 54, 52, 70, 72], cells.dropFirst()).enumerated()), id: \.offset) { _, cell in
                cell.1.lineLimit(1).frame(width: cell.0, alignment: .trailing)
            }
        }
        .font(.callout).monospacedDigit()
        .padding(.horizontal, 12)
        .frame(height: 26)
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
