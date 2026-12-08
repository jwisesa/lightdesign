import SetLightCore
import SetLightRender
import SwiftUI
import UniformTypeIdentifiers
import simd

struct ThirdEyeView: View {
    @Bindable var model: AppModel
    @State private var drop = DropPreview()
    @AppStorage("allGizmos") private var allGizmos = false

    private var gizmos: Gizmos {
        if allGizmos { return .all }
        if case .light(let id) = model.selection { return Gizmos(camera: false, lights: [id]) }
        return Gizmos(camera: model.selection == .camera, lights: [])
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let compact = size.width < 600   // in the dock or floating: picture only
            ZStack(alignment: .topLeading) {
                MetalView(model: model, kind: .thirdEye, document: model.document, gizmos: gizmos) { view in
                    view.onDown = { down($0, $1, $2, size) }
                    view.onDrag = { dragged($0, $1, $2, size) }
                    view.onUp = { up($0, size) }
                    view.onScroll = { scroll($0, precise: $1, $2, $3, size) }
                    view.onZoom = { model.document.orbit = Navigate.zoom(model.document.orbit, by: $0, at: $1, size: size) }
                }
                .accessibilityLabel("Third eye. Arrow keys move the selection.")
                cameraPath(size)
                labels(size)
                gizmo(size)
                dropMarker(size)
            }
            .onDrop(of: [.fileURL, .plainText], delegate: FixtureDrop(model: model, preview: $drop) {
                Placement.floorPoint(ray($0, size), room: model.document.room)
            })
            .overlay(alignment: .bottomLeading) {
                Text("Drag or two-finger orbit · right, ⇧ middle, Space-drag or ⇧ two-finger pan · wheel or pinch zoom · F frame · ⇧F all · [ ] turn prop or grip · K key · Space play · 1/3/7/5 views")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(6).allowsHitTesting(false)
                    .opacity(compact ? 0 : 1)
            }
            .overlay(alignment: .topLeading) { if !compact { viewControls } }
            .overlay { FocusEdge(on: model.focusedView == .thirdEye) }
            .onChange(of: size, initial: true) { model.thirdEyeSize = size }
        }
        .clipped()
    }

    private var viewControls: some View {
        HStack(spacing: 8) {
            ForEach(ViewPreset.allCases, id: \.self) { preset in
                Button(preset.rawValue) { model.document.orbit = Navigate.preset(model.document.orbit, preset) }
            }
            Toggle("Ortho", isOn: Binding(get: { model.document.orbit.ortho == true },
                                          set: { model.document.orbit.ortho = $0 ? true : nil }))
                .toggleStyle(.checkbox)
            Button("From Camera") { model.document.orbit = Navigate.fromCamera(model.document.orbit, model.document.camera) }
                .help("Move this view to the film camera")
            Toggle("All cones", isOn: $allGizmos)
                .toggleStyle(.checkbox)
                .help("Off: beam cone or camera frustum for the selection only")
        }
        .controlSize(.small)
        .padding(3)
        .background(Theme.ground.opacity(0.92), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
        .padding(8)
    }

    private func matrices(_ size: CGSize) -> (view: simd_float4x4, proj: simd_float4x4) {
        ViewMath.orbit(model.document.orbit, aspect: size.width / max(size.height, 1))
    }

    private func screen(_ p: SIMD3<Double>, _ size: CGSize) -> CGPoint? {
        let m = matrices(size)
        return ViewMath.project(p, view: m.view, proj: m.proj, size: size)
    }

    private func ray(_ p: CGPoint, _ size: CGSize) -> Ray {
        let m = matrices(size)
        return ViewMath.ray(p, view: m.view, proj: m.proj, size: size)
    }

    /// Screen polylines of the current tool's handles, about 80 pt long at any distance.
    private func handleLines(_ size: CGSize) -> [(GizmoHandle, [CGPoint])] {
        guard let selection = model.selection, !model.document.isHidden(selection),
              let origin = Gizmo.origin(selection, model.document) else { return [] }
        let m = matrices(size)
        let length = 80 * ViewMath.metresPerPoint(at: origin, view: m.view, proj: m.proj, size: size)
        if model.tool == .scale, selection.isProp, model.selectedProp?.isImport != true { return [] }   // furniture is real size
        return Gizmo.handles(model.tool, selection).map { handle in
            (handle, Gizmo.outline(handle, selection, model.document, length: length).compactMap { screen($0, size) })
        }
    }

    private func gizmo(_ size: CGSize) -> some View {
        let lines = handleLines(size)
        let active = model.activeHandle
        return Canvas { context, _ in
            for (handle, points) in lines where points.count > 1 {
                let axis: Int = switch handle {
                case .axis(let i), .scale(let i): i
                case .ring(let i): [1, 0, 2][i]
                case .floor: 1
                }
                let color = handle == active ? Color.yellow : [Color.red, .green, .blue][axis]
                var path = Path()
                path.addLines(points)
                if handle == .floor { context.fill(path, with: .color(color.opacity(0.35))) }
                context.stroke(path, with: .color(color), lineWidth: 2)
                if let end = points.last {
                    let tip = CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)
                    if case .axis = handle { context.fill(Path(ellipseIn: tip), with: .color(color)) }
                    if case .scale = handle { context.fill(Path(tip), with: .color(color)) }
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// The keyed camera move, with a dot per key.
    private func cameraPath(_ size: CGSize) -> some View {
        let path = model.document.isHidden(.camera) ? (line: [], keys: []) : model.document.cameraPath()
        return Canvas { context, _ in
            var line = Path()
            line.addLines(path.line.compactMap { screen($0, size) })
            context.stroke(line, with: .color(Theme.tape.opacity(0.8)), lineWidth: 1.5)
            for p in path.keys.compactMap({ screen($0, size) }) {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(Theme.tape))
            }
        }
        .allowsHitTesting(false)
    }

    private func labels(_ size: CGSize) -> some View {
        let s = model.document
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(s.visibleLights) { light in
                label("\(light.name)  \(num(light.position.y)) m", at: light.position, size,
                      selected: model.selection == .light(light.id), spike: Theme.spike(light.id))
            }
            ForEach(s.visibleGrips) { g in
                label("\(s.names?[Selection.grip(g.id).key] ?? model.catalog.gripName(g))  \(num(g.position.y)) m", at: g.position, size,
                      selected: model.selection == .grip(g.id), spike: nil)
            }
            if !s.isHidden(.camera) {
                label("\(s.name(of: .camera))  \(num(s.camera.position.y)) m", at: s.camera.position, size,
                      selected: model.selection == .camera, spike: nil)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func label(_ text: String, at p: SIMD3<Double>, _ size: CGSize, selected: Bool, spike: Color?) -> some View {
        if let point = screen(p, size) {
            HStack(spacing: 4) {
                if let spike { SpikeMark(color: spike, size: 10) }
                Text(text).font(.caption).monospacedDigit()
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .foregroundStyle(selected ? Theme.tapeInk : .white)
            .background(selected ? Theme.tape : .black.opacity(0.82), in: RoundedRectangle(cornerRadius: 3))
            .fixedSize()
            .position(x: point.x, y: point.y - 16)
        }
    }

    /// Footprint, riser to head height and name where a dragged fixture would land.
    private func dropMarker(_ size: CGSize) -> some View {
        Canvas { context, _ in
            guard let at = drop.floor, let name = drop.name else { return }
            var ring = Path()
            ring.addLines((0..<32).compactMap { i -> CGPoint? in
                let a = Double(i) / 32 * 2 * .pi
                return screen(at + SIMD3(cos(a), 0, sin(a)) * 0.45, size)
            })
            ring.closeSubpath()
            context.fill(ring, with: .color(.accentColor.opacity(0.3)))
            context.stroke(ring, with: .color(.accentColor), lineWidth: 2)
            if let foot = screen(at, size), let head = screen(at + SIMD3(0, 2.2, 0), size) {
                var riser = Path()
                riser.addLines([foot, head])
                context.stroke(riser, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                context.draw(Text(name).font(.caption).foregroundStyle(.white), at: CGPoint(x: head.x, y: head.y - 10))
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Mouse

    private func down(_ p: CGPoint, _ button: Int, _ flags: NSEvent.ModifierFlags, _ size: CGSize) {
        var mode = Press.Mode.pending
        model.pause()
        let space = model.spaceDown
        if space { model.spacePanned = true }
        var duplicate = false
        if button == 0, !space, let selection = model.selection, let handle = Gizmo.hit(p, handles: handleLines(size)) {
            model.editGesture(true)
            switch selection {
            case .light, .prop, .grip: duplicate = flags.contains(.option) && model.tool == .move
            default: break
            }
            model.activeHandle = handle
            mode = .gizmo(handle, selection, from: ray(p, size), start: model.document)
        } else if button == 1 || (button == 0 && space) {
            mode = .pan
        } else if button == 2 {
            mode = flags.contains(.shift) ? .pan : .orbit
        }
        model.press = Press(mode: mode, start: p, button: button, duplicate: duplicate)
    }

    private func dragged(_ delta: CGSize, _ p: CGPoint, _ flags: NSEvent.ModifierFlags, _ size: CGSize) {
        guard var press = model.press else { return }
        let moved = hypot(p.x - press.start.x, p.y - press.start.y) > 3
        if case .pending = press.mode, moved {
            press.mode = .orbit
            model.press = press
        }
        // Option-drag on the move gizmo drags a copy.
        if press.duplicate, moved, case .gizmo(let handle, .prop(let id), let from, _) = press.mode,
           let copy = model.document.duplicateProp(id) {
            model.selection = .prop(copy)
            if let origin = Gizmo.origin(.prop(id), model.document) { model.document.updateProp(copy) { $0.position = origin } }
            press.mode = .gizmo(handle, .prop(copy), from: from, start: model.document)
            press.duplicate = false
            model.press = press
        }
        if press.duplicate, moved, case .gizmo(let handle, .light(let id), let from, _) = press.mode,
           let copy = model.document.duplicateLight(id) {
            model.selection = .light(copy)
            // The copy starts where the source is, so it follows the pointer exactly.
            let origin = Gizmo.origin(.light(id), model.document)
            model.updateLight(copy) { if let origin { $0.position = origin } }
            press.mode = .gizmo(handle, .light(copy), from: from, start: model.document)
            press.duplicate = false
            model.press = press
        }
        if press.duplicate, moved, case .gizmo(let handle, .grip(let id), let from, _) = press.mode,
           let copy = model.document.duplicateGrip(id) {
            model.selection = .grip(copy)
            if let origin = Gizmo.origin(.grip(id), model.document) { model.document.updateGrip(copy) { $0.position = origin } }
            press.mode = .gizmo(handle, .grip(copy), from: from, start: model.document)
            press.duplicate = false
            model.press = press
        }
        if press.duplicate { return }
        switch press.mode {
        case .gizmo(let handle, let selection, let from, let start):
            var next = Gizmo.drag(handle, selection, from: from, to: ray(p, size), start: start,
                                  snap: model.snapping != flags.contains(.command), catalog: model.catalog)
            (next.orbit, next.falseColor) = (model.document.orbit, model.document.falseColor)
            model.document = next
        case .orbit:
            model.document.orbit = Navigate.orbit(model.document.orbit, dx: delta.width, dy: delta.height)
        case .pan:
            model.document.orbit = Navigate.pan(model.document.orbit, dx: delta.width, dy: delta.height, size: size)
        case .pending, .done: break
        }
    }

    private func up(_ p: CGPoint, _ size: CGSize) -> NSMenu? {
        guard let press = model.press else { return nil }
        model.press = nil
        let clicked = hypot(p.x - press.start.x, p.y - press.start.y) <= 3
        switch press.mode {
        case .gizmo:
            model.editGesture(false)
            model.activeHandle = nil
        case .pending where press.button == 0:
            model.selection = Picking.pick(p, size: size, model.document, model.catalog)
        case .pan where press.button == 1 && clicked:
            return menu(Picking.pick(p, size: size, model.document, model.catalog))
        default: break
        }
        return nil
    }

    private func menu(_ hit: Selection?) -> NSMenu {
        if let hit { model.selection = hit }
        let menu = NSMenu()
        if hit != nil {
            if model.canDuplicate {
                menu.addItem(ClosureItem("Duplicate") { model.duplicateSelected() })
                menu.addItem(ClosureItem("Delete") { model.deleteSelected() })
            }
            menu.addItem(ClosureItem("Frame Selection") { model.frameSelected() })
        }
        menu.addItem(ClosureItem("Frame All") { model.frameAll() })
        return menu
    }

    /// Trackpad two-finger scroll orbits (shift pans); a wheel zooms at the cursor.
    private func scroll(_ delta: CGSize, precise: Bool, _ p: CGPoint, _ flags: NSEvent.ModifierFlags, _ size: CGSize) {
        let orbit = model.document.orbit
        if !precise {
            model.document.orbit = Navigate.zoom(orbit, by: (delta.height + delta.width) * 0.08, at: p, size: size)
        } else if flags.contains(.shift) {
            model.document.orbit = Navigate.pan(orbit, dx: delta.width, dy: delta.height, size: size)
        } else {
            model.document.orbit = Navigate.orbit(orbit, dx: delta.width, dy: delta.height)
        }
    }
}

private struct DropPreview {
    var name: String?
    var floor: SIMD3<Double>?
}

/// A catalog row dragged onto the third eye. The payload is a fixture id, or "mod:" and a grip id; other text is ignored.
private struct FixtureDrop: DropDelegate {
    let model: AppModel
    @Binding var preview: DropPreview
    let floor: (CGPoint) -> SIMD3<Double>?

    private enum Item { case fixture(FixtureSpec), grip(Modifier) }

    private func item(_ info: DropInfo, _ done: @escaping @MainActor (Item) -> Void) {
        guard let provider = info.itemProviders(for: [.plainText]).first else { return }
        let model = model
        _ = provider.loadObject(ofClass: NSString.self) { text, _ in
            guard let id = text as? String else { return }
            Task { @MainActor in
                if id.hasPrefix("mod:") {
                    if let m = model.catalog.modifier(String(id.dropFirst(4))), m.isGrip { done(.grip(m)) }
                } else if let f = model.fixture(id) {
                    done(.fixture(f))
                }
            }
        }
    }

    // itemProviders(for:) also hands back a plain-text row drag, so ask each provider what it holds.
    private func files(_ info: DropInfo) -> [NSItemProvider] {
        info.itemProviders(for: [.fileURL]).filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    }

    func dropEntered(info: DropInfo) {
        preview = DropPreview(floor: floor(info.location))
        let preview = $preview
        item(info) {
            switch $0 {
            case .fixture(let f): preview.wrappedValue.name = f.model
            case .grip(let m): preview.wrappedValue.name = m.name
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        preview.floor = floor(info.location)
        // A List only allows .move for drags inside the app; proposing .copy there refuses the drop.
        let isFile = !files(info).isEmpty
        return DropProposal(operation: isFile ? .copy : preview.floor == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { preview = DropPreview() }

    func performDrop(info: DropInfo) -> Bool {
        preview = DropPreview()
        let model = model
        let dropped = files(info)
        if !dropped.isEmpty {   // a model file lands where it is dropped, else at the room centre
            let at = floor(info.location) ?? .zero
            for provider in dropped {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.importModel(url, at: at) } }
                }
            }
            return true
        }
        guard let at = floor(info.location) else { return false }
        item(info) {
            switch $0 {
            case .fixture(let f): model.placeLight(f, at: at)
            case .grip(let m): model.addGrip(m, at: at)
            }
        }
        return true
    }
}

private final class ClosureItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
