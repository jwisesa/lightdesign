import SetLightCore
import SetLightRender
import SwiftUI
import UniformTypeIdentifiers
import simd

struct ThirdEyeView: View {
    @Bindable var model: AppModel
    @State private var drop = DropPreview()
    @AppStorage("allGizmos") private var allGizmos = false
    @AppStorage("showDOF") private var showDOF = true
    @AppStorage("swipePans") private var swipePans = false
    @AppStorage("orbitSpeed") private var orbitSpeed = 1.0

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
                MetalView(model: model, kind: .thirdEye, document: model.shown, interacting: model.interacting, gizmos: gizmos, hidden: model.page == .camera, loaded: model.modelsLoaded) { view in
                    view.onDown = { down($0, $1, $2, size) }
                    view.onDrag = { dragged($0, $1, $2, size) }
                    view.onUp = { up($0, size) }
                    view.onScroll = { scroll($0, precise: $1, $2, $3, fresh: $4, size) }
                    view.onZoom = { amount, p, fresh in
                        model.navigate(Navigate.zoom(model.shown.orbit, by: amount, anchor: scrollAnchor(p, fresh, size)), held: false)
                    }
                    view.onHover = { hover($0, size) }
                }
                .accessibilityLabel("Third eye. Arrow keys move the selection.")
                northArrow(size)
                if model.tool != .build {
                    cameraPath(size)
                    depthPlanes(size)
                    labels(size)
                    gizmo(size)
                    poseDots(size)
                }
                BuildOverlay(model: model, size: size)
                dropMarker(size)
                meterMarker(size)
            }
            .overlay(alignment: .bottomTrailing) { if model.meterOn { MeterPanel(model: model).padding(.trailing, 8).padding(.bottom, 28) } }
            .onDrop(of: [.fileURL, .plainText], delegate: FixtureDrop(model: model, preview: $drop, ray: { ray($0, size) }, reach: reach(size)))
            .overlay(alignment: .bottomLeading) {
                Text("Drag object to move · drag empty, ⌥, middle or two-finger orbit · right, Space or ⇧ two-finger pan · wheel or pinch zoom · ⌥ right dolly · F frame · ⇧F all · PgUp/Dn height · [ ] turn · K key · 1/3/7/5 views")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(6).allowsHitTesting(false)
                    .opacity(compact || model.tool == .build || model.tool == .pose ? 0 : 1)
            }
            .overlay(alignment: .topLeading) {
                if !compact {
                    VStack(alignment: .leading, spacing: 0) {
                        viewControls
                        if model.tool == .build { BuildHint(model: model).padding(.leading, 8) }
                        if model.tool == .pose { PoseHint(model: model).padding(.leading, 8) }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) { seatPrompt; if !compact { KeyPrompt(model: model); MovePrompt(model: model) } }.padding(.bottom, 32)
            }
            .overlay(alignment: .topTrailing) {
                if !compact, model.document.haze != nil {
                    Text("Haze shows in the monitor and stills").font(.caption).foregroundStyle(.secondary).padding(6).allowsHitTesting(false)
                }
            }
            .overlay { FocusEdge(on: model.focusedView == .thirdEye) }
            .onChange(of: size, initial: true) { model.thirdEyeSize = size }
        }
        .clipped()
    }

    /// Non-modal: shown while the selected character stands next to a free seat.
    @ViewBuilder private var seatPrompt: some View {
        if let offer = model.seatOffer {
            let name = model.shown.names?[Selection.prop(offer.seat.prop).key]
                ?? model.shown.prop(offer.seat.prop).map { model.catalog.propName($0.asset) } ?? "seat"
            HStack(spacing: 8) {
                Text("Sit on \(name)?").font(.callout)
                if !offer.seat.measured { Text("seat height ASSUMED").font(.caption).foregroundStyle(Theme.assumed) }
                Button("Sit") { model.sit(offer.who, on: offer.seat) }
                Button("Not now") { model.declinedSeats.insert("\(offer.who.key)|\(offer.seat.prop)") }
            }
            .controlSize(.small)
            .padding(6)
            .background(Theme.ground.opacity(0.95), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
        }
    }

    private var viewControls: some View {
        HStack(spacing: 8) {
            Picker("Tool", selection: $model.tool) {
                Text("Select").tag(GizmoTool.select)
                Text("Move").tag(GizmoTool.move)
                Text("Rotate").tag(GizmoTool.rotate)
                Text("Scale").tag(GizmoTool.scale)
                Text("Pose").tag(GizmoTool.pose)
                Text("Build").tag(GizmoTool.build)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Select (Q), Move (W), Rotate: yaw, tilt, roll (E), Scale: character, room and imported models (R), Pose: hands, feet, head and body (P), Build: walls, doors and windows (B)")
            Toggle("Snap", isOn: $model.snapping).toggleStyle(.button)
                .help("Snap 0.10 m, 15°, 0.05 (⇧Tab); hold ⌘ while dragging to invert")
            Divider().frame(height: 16)
            ForEach(ViewPreset.allCases, id: \.self) { preset in
                Button(preset.rawValue) { model.document.orbit = Navigate.preset(model.document.orbit, preset) }
            }
            Button("Frame") { model.frameSelected() }.help("Frame the selection (F)")
            Menu("View") {
                Button("From Camera") { model.document.orbit = Navigate.fromCamera(model.document.orbit, model.document.camera) }
                Button("Frame All (⇧F)") { model.frameAll() }
                Divider()
                Toggle("Orthographic (5)", isOn: Binding(get: { model.document.orbit.ortho == true },
                                                     set: { model.document.orbit.ortho = $0 ? true : nil }))
                Toggle("Cones of All Lights", isOn: $allGizmos)
                Toggle("Depth of Field Frames", isOn: $showDOF)
                Toggle("Timeline (T)", isOn: $model.showTimeline)
            }
            .fixedSize()
            Toggle("Meter", isOn: $model.meterOn).toggleStyle(.button).help("Incident light meter")
        }
        .controlSize(.small)
        .padding(3)
        .background(Theme.ground.opacity(0.92), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
        .padding(8)
    }

    private func matrices(_ size: CGSize) -> (view: simd_float4x4, proj: simd_float4x4) {
        ViewMath.orbit(model.shown.orbit, aspect: size.width / max(size.height, 1))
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
        let doc = model.shown
        guard let selection = model.selection, !doc.isHidden(selection), !doc.isLocked(selection),
              let origin = Gizmo.origin(selection, doc) else { return [] }
        if selection == .room, doc.room.walls != nil { return [] }   // drawn walls are not a box to stretch
        let m = matrices(size)
        let length = 80 * ViewMath.metresPerPoint(at: origin, view: m.view, proj: m.proj, size: size)
        if model.tool == .scale, selection.isProp, model.selectedProp?.isImport != true, model.selectedProp?.backdrop == nil { return [] }   // furniture is real size
        let turns = aimsWhileMoving(selection) ? Gizmo.handles(.rotate, selection) : []
        return (Gizmo.handles(model.tool, selection) + turns).map { handle in
            let reach = turns.contains(handle) ? length * Self.aimReach : length
            return (handle, Gizmo.outline(handle, selection, doc, length: reach).compactMap { screen($0, size) })
        }
    }

    private static let aimReach = 1.4   // ASSUMED, by eye

    /// Lights, flags and frames can be panned and tilted without leaving Move.
    private func aimsWhileMoving(_ s: Selection) -> Bool {
        guard model.tool == .move else { return false }
        return switch s { case .light, .grip: true; default: false }
    }

    private func ringRadius(_ s: Selection, _ doc: SceneDocument, _ size: CGSize) -> Double {
        let m = matrices(size)
        return Gizmo.origin(s, doc).map { 64 * ViewMath.metresPerPoint(at: $0, view: m.view, proj: m.proj, size: size) } ?? 1
    }

    /// PAN and TILT knobs with their angles, where the light or camera points.
    private func knobs(_ size: CGSize) -> [(name: String, at: CGPoint, ring: Int)] {
        guard let s = model.selection, model.tool == .rotate || aimsWhileMoving(s), !model.shown.isHidden(s), !model.shown.isLocked(s) else { return [] }
        let doc = model.shown, length = ringRadius(s, doc, size) / 0.8 * (aimsWhileMoving(s) ? Self.aimReach : 1)
        let angles: (Double, Double)? = switch s {
        case .camera: (doc.camera.yawDeg, doc.camera.pitchDeg)
        case .light(let id): doc.lights.first { $0.id == id }.map { ($0.yawDeg, $0.tiltDeg) }
        case .character, .person: doc.who(s).map { ($0.yawDeg, 0) }
        case .grip(let id): doc.gripItem(id).map { ($0.yawDeg, $0.tiltDeg) }
        default: nil
        }
        guard let angles else { return [] }
        let names = [("PAN \(num(angles.0, 0))°", 0)] + (s.isCharacter ? [] : [("TILT \(num(angles.1, 0))°", 1)])
        return names.compactMap { name, ring in
            Gizmo.knob(ring, s, doc, length: length).flatMap { screen($0, size) }.map { (name, $0, ring) }
        }
    }

    private func gizmo(_ size: CGSize) -> some View {
        let lines = handleLines(size)
        let active = model.activeHandle, hover = model.hoverHandle
        let knobs = knobs(size)
        return Canvas { context, _ in
            for (handle, points) in lines where points.count > 1 {
                let axis: Int = switch handle {
                case .axis(let i), .scale(let i): i
                case .ring(let i): [1, 0, 2][i]
                case .floor, .body: 1
                }
                let color = handle == active ? Color.yellow : [Color.red, .green, .blue][axis].opacity(handle == hover ? 1 : 0.75)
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
            for knob in knobs {
                let color = active == .ring(knob.ring) ? Color.yellow
                    : (knob.ring == 0 ? Color.green : .red).opacity(hover == .ring(knob.ring) ? 1 : 0.75)
                context.fill(Path(ellipseIn: CGRect(x: knob.at.x - 6, y: knob.at.y - 6, width: 12, height: 12)), with: .color(color))
                context.draw(Text(knob.name).font(.caption.bold()).foregroundStyle(color), at: CGPoint(x: knob.at.x, y: knob.at.y + (knob.ring == 0 ? -14 : 14)))
            }
        }
        .allowsHitTesting(false)
    }

    /// The Pose tool's handles on the selected character: round ones move, square ones turn.
    private func handles(_ size: CGSize) -> [(handle: PoseHandle, at: CGPoint, world: SIMD3<Double>)] {
        let doc = model.shown
        guard model.tool == .pose, let s = model.selection, !doc.isHidden(s), !doc.isLocked(s), let m = doc.who(s) else { return [] }
        return m.poseHandles(model.catalog).compactMap { h in screen(h.at, size).map { (h.handle, $0, h.at) } }
    }

    private func handle(at p: CGPoint, _ size: CGSize) -> (handle: PoseHandle, at: CGPoint, world: SIMD3<Double>)? {
        handles(size).map { ($0, hypot($0.at.x - p.x, $0.at.y - p.y)) }.filter { $0.1 < 14 }.min { $0.1 < $1.1 }?.0
    }

    private func poseDots(_ size: CGSize) -> some View {
        let dots = handles(size), active = model.poseHandle, hover = model.hoverPose
        return Canvas { context, _ in
            for d in dots {
                let on = d.handle == (active ?? hover), r = on ? 8.0 : 6.0, box = CGRect(x: d.at.x - r, y: d.at.y - r, width: 2 * r, height: 2 * r)
                let shape = d.handle.moves ? Path(ellipseIn: box) : Path(roundedRect: box.insetBy(dx: 1, dy: 1), cornerRadius: 2)
                context.fill(shape, with: .color(on ? .yellow : d.handle.moves ? Theme.tape : .cyan))
                context.stroke(shape, with: .color(.black.opacity(0.8)), lineWidth: 1.5)
            }
            if let d = dots.first(where: { $0.handle == (active ?? hover) }) {
                let text = context.resolve(Text(d.handle.name).font(.caption.bold()).foregroundStyle(Theme.tapeInk)), w = text.measure(in: size)
                let box = CGRect(x: d.at.x + 14, y: d.at.y - w.height / 2 - 1, width: w.width + 8, height: w.height + 2)
                context.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(.yellow))
                context.draw(text, at: CGPoint(x: box.midX, y: box.midY))
            }
        }
        .allowsHitTesting(false)
    }

    /// A hand or foot follows the pointer across the view; the head, chest and hips turn 0.4° a point (ASSUMED feel).
    private func pose(_ h: PoseHandle, _ s: Selection, _ at: SIMD3<Double>, _ start: SceneDocument, from: CGPoint, to p: CGPoint, _ size: CGSize) {
        var next = start
        let view = ray(CGPoint(x: size.width / 2, y: size.height / 2), size).direction, catalog = model.catalog
        if h.moves {
            guard let a = Gizmo.planeHit(ray(from, size), point: at, normal: view), let b = Gizmo.planeHit(ray(p, size), point: at, normal: view) else { return }
            next.updateCharacter(s) { $0.reach(h, to: at + b - a, catalog) }
        } else if let m = start.who(s) {
            // seen from behind, the side facing you goes the other way
            let yaw = m.yawDeg * .pi / 180, side: Double = sin(yaw) * view.x + cos(yaw) * view.z <= 0 ? 1 : -1
            next.updateCharacter(s) { $0.turn(h, yaw: (p.x - from.x) * 0.4 * side, lean: (p.y - from.y) * 0.4, from: m) }
        }
        (next.orbit, next.falseColor) = (model.document.orbit, model.document.falseColor)
        model.live = next
    }

    /// True north on the floor, while the sun comes from date and place.
    private func northArrow(_ size: CGSize) -> some View {
        let s = model.shown
        return Canvas { context, _ in
            guard let sun = s.sun else { return }
            let a = sun.northDeg * .pi / 180, north = SIMD3(sin(a), 0, cos(a)), side = SIMD3(cos(a), 0, -sin(a))
            let tail = SIMD3(s.room.bounds.min.x + 0.7, 0.01, s.room.bounds.max.y - 0.7), tip = tail + north * 0.5
            var path = Path()
            for (from, to) in [(tail - north * 0.5, tip), (tip, tip - north * 0.18 + side * 0.12), (tip, tip - north * 0.18 - side * 0.12)] {
                if let p = screen(from, size), let q = screen(to, size) { path.move(to: p); path.addLine(to: q) }
            }
            context.stroke(path, with: .color(Theme.tape), lineWidth: 2)
            if let p = screen(tip + north * 0.2, size) { context.draw(Text("N").font(.caption.bold()).foregroundStyle(Theme.tape), at: p) }
        }
        .allowsHitTesting(false)
    }

    /// What the lens holds sharp: frames across the view at the near limit, the focus and the far limit.
    private func depthPlanes(_ size: CGSize) -> some View {
        let doc = model.shown
        // a picked focus glides; a drag or playback already moves it
        let glide: SwiftUI.Animation? = model.interacting || model.playing ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
        return Gliding(value: doc.camera.focusM) { focus in
            var at = doc
            at.camera.focusM = focus
            let planes = focusFrames(at, size)   // projected here: the Canvas closure is off the main actor
            return Canvas { context, _ in
                for plane in planes {
                    var path = Path()
                    path.addLines(plane.corners + [plane.corners[0]])
                    context.stroke(path, with: .color(plane.color), style: StrokeStyle(lineWidth: 1.5, dash: plane.dash))
                    context.draw(Text(plane.label).font(.caption2.bold()).foregroundStyle(plane.color), at: plane.corners[3], anchor: .bottomLeading)
                }
            }
        }
        .animation(glide, value: doc.camera.focusM)
        .allowsHitTesting(false)
    }

    private struct FocusFrame {
        var corners: [CGPoint], color: Color, label: String, dash: [CGFloat]
    }

    private func focusFrames(_ doc: SceneDocument, _ size: CGSize) -> [FocusFrame] {
        guard showDOF, !doc.isHidden(.camera) else { return [] }
        let sensor = model.catalog.imageSensor(doc.camera), limit = doc.depthOfField(model.catalog)
        let forward = ViewMath.forward(yawDeg: doc.camera.yawDeg, tiltDeg: doc.camera.pitchDeg)
        let a = doc.camera.yawDeg * .pi / 180, right = SIMD3(cos(a), 0, sin(a)), up = simd_cross(right, forward)
        var out: [FocusFrame] = []
        func add(_ d: Double, _ color: Color, _ name: String, _ dash: [CGFloat]) {
            guard d.isFinite, d > 0, d < 100 else { return }
            let k = d / doc.camera.focalMm / 2
            let c: SIMD3<Double> = doc.camera.position + forward * d
            let x: SIMD3<Double> = right * (sensor.widthMm * k), y: SIMD3<Double> = up * (sensor.heightMm * k)
            let world: [SIMD3<Double>] = [c - x - y, c + x - y, c + x + y, c - x + y]
            let corners = world.compactMap { screen($0, size) }
            if corners.count == 4 { out.append(FocusFrame(corners: corners, color: color, label: "\(name) \(num(d)) m", dash: dash)) }
        }
        add(limit.nearM, .white.opacity(0.7), "Near", [4, 4])
        add(doc.camera.focusM, .yellow, "Focus", [])
        add(limit.farM, .white.opacity(0.7), "Far", [4, 4])
        // shallow focus: the three labels would lie on top of each other
        if out.count == 3, abs(out[0].corners[3].y - out[1].corners[3].y) < 12 || abs(out[2].corners[3].y - out[1].corners[3].y) < 12 {
            out[1].label += "  (\(num(limit.nearM)) – \(num(limit.farM)))"
            (out[0].label, out[2].label) = ("", "")
        }
        return out
    }

    /// The keyed camera move, with a dot per key.
    private func cameraPath(_ size: CGSize) -> some View {
        let path = model.shown.isHidden(.camera) ? (line: [], keys: []) : model.shown.cameraPath()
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
        let s = model.shown
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(s.visibleLights) { light in
                label("\(light.name)  \(num(light.position.y)) m", at: light.position, size,
                      selected: model.selection == .light(light.id), locked: s.isLocked(.light(light.id)), spike: Theme.spike(light.id))
            }
            ForEach(s.visibleGrips) { g in
                label("\(s.names?[Selection.grip(g.id).key] ?? model.catalog.gripName(g))  \(num(g.position.y)) m", at: g.position, size,
                      selected: model.selection == .grip(g.id), locked: s.isLocked(.grip(g.id)), spike: nil)
            }
            // names, once there is more than one to tell apart
            if s.others != nil {
                ForEach(s.cast.map(\.0).filter { !s.isHidden($0) }, id: \.self) { who in
                    if let m = s.who(who) {
                        label(s.name(of: who) + (who == s.subjectSelection ? " (subject)" : ""), at: m.facePoint(model.catalog) + SIMD3(0, 0.25, 0), size,
                              selected: model.selection == who, locked: s.isLocked(who), spike: nil)
                    }
                }
            }
            if !s.isHidden(.camera) {
                label("\(s.name(of: .camera))  \(num(s.camera.position.y)) m", at: s.camera.position, size,
                      selected: model.selection == .camera, locked: s.isLocked(.camera), spike: nil)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func label(_ text: String, at p: SIMD3<Double>, _ size: CGSize, selected: Bool, locked: Bool, spike: Color?) -> some View {
        if let point = screen(p, size) {
            HStack(spacing: 4) {
                if let spike { SpikeMark(color: spike, size: 10) }
                if locked { Image(systemName: "lock.fill").font(.caption2) }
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

    @ViewBuilder private func meterMarker(_ size: CGSize) -> some View {
        if model.meterOn, let at = screen(model.meterPoint ?? model.shown.subjectCharacter.facePoint(model.catalog), size) {
            Image(systemName: "scope").font(.title2).foregroundStyle(.yellow)
                .position(x: at.x, y: at.y).allowsHitTesting(false)
        }
    }

    // MARK: Mouse

    /// Metres on the floor under 10 points of the screen: how near counts as on it.
    private func reach(_ size: CGSize) -> Double {
        let m = matrices(size)
        return 10 * ViewMath.metresPerPoint(at: model.shown.orbit.target, view: m.view, proj: m.proj, size: size)
    }

    /// What a gesture turns about: the surface drawn under `p`, else the floor there, else the orbit target.
    private func anchor(_ p: CGPoint, _ size: CGSize) -> SIMD3<Double> {
        let m = matrices(size), target = model.shown.orbit.target
        if let d = model.renderer?.depth(at: p, size: size) {
            return ViewMath.unproject(p, depth: d, view: m.view, proj: m.proj, size: size)
        }
        // a floor point out toward the horizon would fling the view (100 m cut-off, ASSUMED)
        if let hit = Gizmo.planeHit(ray(p, size), point: .zero, normal: SIMD3(0, 1, 0)), simd_distance(hit, target) < 100 { return hit }
        return target
    }

    private func draggable(_ p: CGPoint, _ size: CGSize) -> (selection: Selection, point: SIMD3<Double>)? {
        guard let hit = Picking.hit(p, size: size, model.shown, model.catalog) else { return nil }
        return model.shown.isLocked(hit.selection) ? nil : hit
    }

    private func down(_ p: CGPoint, _ raw: Int, _ flags: NSEvent.ModifierFlags, _ size: CGSize) {
        model.commitLive()   // a scroll orbit still pending
        model.pause()
        let button = ViewportInput.button(raw, control: flags.contains(.control))
        if model.scanTool != nil, button == 0 {
            if case .prop(let id) = model.selection, model.document.prop(id)?.isImport == true {
                let m = ViewMath.orbit(model.document.orbit, aspect: size.width / max(size.height, 1))
                model.scanClick(ViewMath.ray(p, view: m.view, proj: m.proj, size: size))
                model.press = Press(mode: .done, start: p, button: button)
                return
            }
            model.scanTool = nil
        }
        if model.placingMeter, button == 0 {
            model.placingMeter = false
            if let hit = Picking.point(p, size: size, model.document, model.catalog) { model.meterPoint = hit }
            model.press = Press(mode: .done, start: p, button: button)
            return
        }
        let space = model.spaceDown
        if space { model.spacePanned = true }
        if model.tool == .build, button == 0, !space, !flags.contains(.option) {   // ⌥ still orbits
            model.press = Press(mode: .build, start: p, button: button)
            model.buildDown(ray(p, size), reach: reach(size))
            return
        }
        if button == 0, !space, !flags.contains(.option), let hit = handle(at: p, size), let s = model.selection {
            model.editGesture(true)
            model.poseHandle = hit.handle
            model.press = Press(mode: .pose(hit.handle, s, at: hit.world, start: model.document), start: p, button: button)
            NSCursor.closedHand.set()
            return
        }
        let handle = model.selection == nil ? nil : Gizmo.hit(p, handles: handleLines(size))
        // while posing, a miss beside a dot must not slide the person away: it orbits
        let grab = raw == 0 && handle == nil && model.tool != .build && model.tool != .pose ? draggable(p, size) : nil
        let input = ViewportInput.mode(button: raw, shift: flags.contains(.shift), option: flags.contains(.option),
                                       control: flags.contains(.control), space: space, onHandle: handle != nil, onObject: grab != nil)
        var press = Press(mode: .pending, start: p, button: button)
        switch input {
        case .handle:
            if let selection = model.selection, let handle {
                model.editGesture(true)
                switch selection {
                case .light, .prop, .grip: press.duplicate = flags.contains(.option) && model.tool == .move
                default: break
                }
                model.activeHandle = handle
                press.mode = .gizmo(handle, selection, from: ray(p, size), start: model.document)
            }
        case .body: press.grab = grab
        case .empty: break
        case .orbit: press.mode = .orbit
        case .pan: press.mode = .pan
        case .dolly: press.mode = .dolly
        }
        if input != .handle, input != .pan { press.pivot = anchor(p, size) }
        model.press = press
    }

    private func dragged(_ delta: CGSize, _ p: CGPoint, _ flags: NSEvent.ModifierFlags, _ size: CGSize) {
        guard var press = model.press else { return }
        let moved = hypot(p.x - press.start.x, p.y - press.start.y) > 3
        if case .pending = press.mode, moved {
            if let grab = press.grab {   // slide the object itself
                model.selection = grab.selection
                model.editGesture(true)
                model.activeHandle = .body(grab.point)
                press.mode = .gizmo(.body(grab.point), grab.selection, from: ray(press.start, size), start: model.document)
                NSCursor.closedHand.set()
            } else {
                press.mode = .orbit
            }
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
                                  snap: model.snapping != flags.contains(.command), radius: ringRadius(selection, start, size), catalog: model.catalog)
            (next.orbit, next.falseColor) = (model.document.orbit, model.document.falseColor)
            model.live = next
        case .orbit:
            model.navigate(Navigate.orbit(model.shown.orbit, dx: delta.width * orbitSpeed, dy: delta.height * orbitSpeed, pivot: press.pivot), held: true)
        case .dolly:   // drag up is in; 1% per point (ASSUMED feel)
            model.navigate(Navigate.zoom(model.shown.orbit, by: -delta.height * 0.01, anchor: press.pivot ?? model.shown.orbit.target), held: true)
        case .pan:
            model.navigate(Navigate.pan(model.shown.orbit, dx: delta.width, dy: delta.height, size: size), held: true)
        case .build:
            if moved || model.build.press?.dragging == true { model.buildDrag(ray(p, size), reach: reach(size), snap: model.snapping != flags.contains(.command)) }
        case .pose(let h, let s, let at, let start): if moved || model.live != nil { pose(h, s, at, start, from: press.start, to: p, size) }
        case .pending, .done: break
        }
    }

    private func up(_ p: CGPoint, _ size: CGSize) -> NSMenu? {
        guard let press = model.press else { return nil }
        model.press = nil
        model.commitLive()
        let clicked = hypot(p.x - press.start.x, p.y - press.start.y) <= 3
        switch press.mode {
        case .gizmo:
            model.commitLive()   // while the gesture is still held: one undo step
            model.editGesture(false)
            model.activeHandle = nil
            NSCursor.arrow.set()
        case .pose:
            model.commitLive()
            model.editGesture(false)
            model.poseHandle = nil
            NSCursor.arrow.set()
        case .build: model.buildUp(ray(p, size), reach: reach(size), snap: model.snapping != NSEvent.modifierFlags.contains(.command))
        case .pending where press.button == 0 && model.tool != .build:
            model.selection = Picking.pick(p, size: size, model.document, model.catalog)
        case .pan where press.button == 1 && clicked:
            if model.tool == .build {
                return menu(SetBuild.wall(under: ray(p, size), model.document.room, reach: reach(size)).map { .wall(model.document.room.wallList[$0.wall].id) })
            }
            return menu(Picking.pick(p, size: size, model.document, model.catalog))
        default: break
        }
        return nil
    }

    private func menu(_ hit: Selection?) -> NSMenu {
        if let hit { model.selection = hit }
        let menu = NSMenu()
        if hit != nil {
            if let hit { menu.addItem(ClosureItem(model.document.isLocked(hit) ? "Unlock" : "Lock") { model.toggleLocked(hit) }) }
            if model.canDelete {
                if model.canDuplicate { menu.addItem(ClosureItem("Duplicate") { model.duplicateSelected() }) }
                if !model.selectionLocked { menu.addItem(ClosureItem("Delete") { model.deleteSelected() }) }
            }
            if let hit, let at = model.focusPoint(hit) { menu.addItem(ClosureItem("Focus Camera Here") { model.focus(on: [at]) }) }
            menu.addItem(ClosureItem("Frame Selection") { model.frameSelected() })
        }
        menu.addItem(ClosureItem("Frame All") { model.frameAll() })
        return menu
    }

    private func scrollAnchor(_ p: CGPoint, _ fresh: Bool, _ size: CGSize) -> SIMD3<Double> {
        if !fresh, let a = model.scrollAnchor { return a }
        let a = anchor(p, size)
        model.scrollAnchor = a
        return a
    }

    /// Trackpad two-finger swipe orbits or pans (the setting; Shift gives the other); a wheel zooms at the pointer.
    private func scroll(_ delta: CGSize, precise: Bool, _ p: CGPoint, _ flags: NSEvent.ModifierFlags, fresh: Bool, _ size: CGSize) {
        let orbit = model.shown.orbit
        let next = if !precise {
            Navigate.zoom(orbit, by: (delta.height + delta.width) * 0.08, anchor: scrollAnchor(p, true, size))
        } else if ViewportInput.swipePans(setting: swipePans, shift: flags.contains(.shift)) {
            Navigate.pan(orbit, dx: delta.width, dy: delta.height, size: size)
        } else {
            Navigate.orbit(orbit, dx: delta.width * orbitSpeed, dy: delta.height * orbitSpeed, pivot: scrollAnchor(p, fresh, size))
        }
        model.navigate(next, held: false)
    }

    /// Brightens the handle under the pointer; an open hand over what can be dragged.
    private func hover(_ p: CGPoint?, _ size: CGSize) {
        guard model.press == nil else { return }
        if model.tool == .build {
            let now = ProcessInfo.processInfo.systemUptime
            guard p == nil || now - model.hoverTime >= 1.0 / 60 else { return }
            model.hoverTime = now
            model.buildHover(p.map { ray($0, size) }, reach: reach(size), snap: model.snapping != NSEvent.modifierFlags.contains(.command))
            (p == nil ? NSCursor.arrow : model.build.hovered != nil ? .openHand : .crosshair).set()
            return
        }
        guard let p else {
            if model.hoverHandle != nil { model.hoverHandle = nil }
            if model.hoverPose != nil { model.hoverPose = nil }
            NSCursor.arrow.set()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - model.hoverTime >= 1.0 / 60 {   // pick at most once a frame
            model.hoverTime = now
            let handle = model.selection == nil ? nil : Gizmo.hit(p, handles: handleLines(size))
            if model.hoverHandle != handle { model.hoverHandle = handle }
            let dot = self.handle(at: p, size)?.handle
            if model.hoverPose != dot { model.hoverPose = dot }
            model.hoverObject = dot != nil || (model.tool != .pose && handle == nil && draggable(p, size) != nil)
        }
        (model.hoverObject ? NSCursor.openHand : .arrow).set()
    }
}

private struct DropPreview {
    var name: String?
    var floor: SIMD3<Double>?
    var opening: OpeningKind?   // goes on a wall instead
    var finish: SurfaceMaterial?   // covers a wall, floor or ceiling instead
}

/// A catalog row (payload: see `AppModel.drop`) or a model file dragged onto the third eye.
private struct FixtureDrop: DropDelegate {
    let model: AppModel
    @Binding var preview: DropPreview
    let ray: (CGPoint) -> Ray
    let reach: Double

    private func floor(_ p: CGPoint) -> SIMD3<Double>? { Placement.floorPoint(ray(p), room: model.document.room) }
    private var snap: Bool { model.snapping || model.tool != .build ? !NSEvent.modifierFlags.contains(.command) : NSEvent.modifierFlags.contains(.command) }

    private func item(_ info: DropInfo, _ done: @escaping @MainActor (String) -> Void) {
        guard let provider = info.itemProviders(for: [.plainText]).first else { return }
        _ = provider.loadObject(ofClass: NSString.self) { text, _ in
            guard let id = text as? String else { return }
            Task { @MainActor in done(id) }
        }
    }

    // itemProviders(for:) also hands back a plain-text row drag, so ask each provider what it holds.
    private func files(_ info: DropInfo) -> [NSItemProvider] {
        info.itemProviders(for: [.fileURL]).filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    }

    func dropEntered(info: DropInfo) {
        preview = DropPreview(floor: floor(info.location))
        let preview = $preview, model = model
        item(info) {
            preview.wrappedValue.opening = AppModel.openingKind($0)
            preview.wrappedValue.finish = model.material($0)
            preview.wrappedValue.name = model.dropName($0)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if let kind = preview.opening {
            preview.floor = nil
            return DropProposal(operation: model.aimOpening(kind, ray(info.location), reach: reach, snap: snap) ? .move : .forbidden)
        }
        if let m = preview.finish {
            preview.floor = nil
            return DropProposal(operation: model.aimFinish(m, ray(info.location), reach: reach) ? .move : .forbidden)
        }
        preview.floor = floor(info.location)
        // A List only allows .move for drags inside the app; proposing .copy there refuses the drop.
        let isFile = !files(info).isEmpty
        return DropProposal(operation: isFile ? .copy : preview.floor == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) {
        if preview.finish != nil { model.live = nil }
        preview = DropPreview()
        (model.build.room, model.build.active) = (nil, ([], nil))
    }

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
        let ray = ray(info.location), at = floor(info.location), reach = reach, snap = snap
        item(info) {
            if let kind = AppModel.openingKind($0) { model.dropOpening(kind, ray, reach: reach, snap: snap) }
            else if let m = model.material($0) { model.dropFinish(m, ray, reach: reach) } else if let at { model.drop($0, at: at) }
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

/// Redraws its content at every in-between value, which a Canvas does not do by itself.
private struct Gliding<Content: View>: View, @preconcurrency Animatable {
    var value: Double
    let content: @MainActor (Double) -> Content
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { content(value) }
}
