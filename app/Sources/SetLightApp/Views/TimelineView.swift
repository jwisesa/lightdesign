import SetLightCore
import SwiftUI

/// The strip under the monitor: transport, then a camera and a character lane (design/DECISION.md, timeline slot).
/// Named `Timeline` because SwiftUI already has a `TimelineView`.
struct Timeline: View {
    @Bindable var model: AppModel

    private static let ruler = 14.0, names = 70.0
    @State private var held: (camera: Bool, t: Double)?
    @State private var dragStarted = false
    @GestureState private var dragging = false   // also resets when the gesture is cancelled, which onEnded misses

    var body: some View {
        let animation = model.document.animation
        let shown = animation ?? SetLightCore.Animation(fps: min(max(model.document.camera.fps, 1), 240))
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Button { model.togglePlay() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill") }
                        .disabled(animation == nil)
                        .accessibilityLabel(model.playing ? "Pause" : "Play")
                        .help("Play or pause (Space)")
                    Text("\(num(model.playhead)) s").monospacedDigit().lineLimit(1)
                }
                HStack(spacing: 6) {
                    AddPositionButton(model: model)
                    pace
                }
            }
            .controlSize(.small)
            .frame(width: 196, alignment: .leading)

            lanes(shown)

            VStack(alignment: .trailing, spacing: 3) {
                if animation != nil {
                    HStack(spacing: 4) {
                        ReadoutKey("Length")
                        ScrubField(title: "Length", value: Binding(get: { shown.durationS }, set: { model.setDuration($0) }),
                                   range: 0.1...600, step: 0.1, width: 44)
                        Text("s").foregroundStyle(.secondary)
                    }
                    .help("Clip length, \(num(shown.fps, 0)) fps, \(shown.frameCount) frames")
                    if let ease = model.easeAtPlayhead {
                        Picker("Ease", selection: Binding(get: { ease }, set: { model.setEase($0) })) {
                            ForEach(Ease.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }
                        .labelsHidden().frame(width: 90)
                        .help("Camera move from this key to the next")
                    }
                } else {
                    let person = model.selection?.isCharacter == true
                    Button(person ? "Add Character Key" : "Add Camera Key", systemImage: "diamond") { if !person { model.selection = .camera }; _ = model.recordKey() }
                        .help("Starts the animation here. K keys the selected camera or character")
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .frame(height: 60)
        .background(Theme.panel)
        .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
        .environment(model)   // for ScrubField's one-drag-one-undo
    }

    /// The speed new positions are timed with.
    @ViewBuilder private var pace: some View {
        let camera = model.document.camera, rig = camera.supportKind?.label ?? "No rig chosen"
        if let speed = camera.moveSpeed {
            HStack(spacing: 4) {
                ScrubField(title: "Move speed", value: Binding(get: { speed }, set: { model.document.camera.moveSpeedMS = $0 }),
                           range: 0.05...(camera.supportKind?.maxSpeedMS.map { $0 / 1.5 } ?? 5), step: 0.05, width: 40)
                Text("m/s").foregroundStyle(camera.moveSpeedMS == nil ? Theme.assumed : .secondary)
            }
            .help("\(rig): average speed of a new camera move\(camera.moveSpeedMS == nil ? ", ASSUMED" : ""). Drag or click the number to change it")
        } else {
            Text("2 s, pan/tilt").foregroundStyle(Theme.assumed).lineLimit(1)
                .help("\(rig): it only pans and tilts, so a new position takes 2 s (ASSUMED). Choose another support on the Camera page to travel")
        }
    }

    private func endDrag() {
        if let h = held {
            model.editGesture(false)
            model.seek(h.t)
        }
        (held, dragStarted) = (nil, false)
    }

    private func lanes(_ a: SetLightCore.Animation) -> some View {
        let tracks: [(name: String, times: [Double])] = [("Cam \(SceneDocument.cameraLetter(model.document.activeCamera))", model.document.cameraKeys.map(\.t)), ("Characters", a.character.map(\.t))]
        let playhead = model.playhead   // read here so the canvas redraws with it
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Color.clear.frame(height: Self.ruler)
                ForEach(tracks, id: \.name) { ReadoutKey($0.name).frame(height: 18) }
            }
            .frame(width: Self.names, alignment: .leading)
            GeometryReader { geo in
                // half a key of room at both ends
                let inset = 6.0, width = max(1, geo.size.width - 2 * inset)
                let x = { (t: Double) in inset + width * min(max(t / a.durationS, 0), 1) }
                Canvas { context, size in
                    // a tick per frame, or per second when frames would run together
                    let step = width / (a.durationS * a.fps) >= 3 ? 1 / a.fps : 1
                    if width / (a.durationS / step) >= 2 {
                        for i in 0...Int((a.durationS / step).rounded(.down)) {
                            context.fill(Path(CGRect(x: x(Double(i) * step), y: 4, width: 1, height: Self.ruler - 4)), with: .color(Theme.edge))
                        }
                    }
                    for (row, track) in tracks.enumerated() {
                        let lane = CGRect(x: 0, y: Self.ruler + 2 + Double(row) * 20, width: size.width, height: 18)
                        context.fill(Path(lane), with: .color(Theme.ground))
                        context.stroke(Path(lane.insetBy(dx: 0.5, dy: 0.5)), with: .color(Theme.edge))
                        for t in track.times {
                            var key = Path()
                            key.addLines([CGPoint(x: x(t), y: lane.midY - 5), CGPoint(x: x(t) + 5, y: lane.midY),
                                          CGPoint(x: x(t), y: lane.midY + 5), CGPoint(x: x(t) - 5, y: lane.midY)])
                            key.closeSubpath()
                            context.fill(key, with: .color(.primary))
                        }
                    }
                    let at = x(playhead)
                    context.fill(Path(CGRect(x: at - 0.5, y: 0, width: 1, height: size.height)), with: .color(Theme.tape))
                    var cap = Path()
                    cap.addLines([CGPoint(x: at - 3.5, y: 0), CGPoint(x: at + 3.5, y: 0), CGPoint(x: at, y: 7)])
                    cap.closeSubpath()
                    context.fill(cap, with: .color(Theme.tape))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($dragging) { _, on, _ in on = true }.onChanged { v in
                    model.pause()
                    let t = (v.location.x - inset) / width * a.durationS
                    if !dragStarted {   // pressing on a diamond picks it up; anywhere else scrubs
                        dragStarted = true
                        let row = Int((v.startLocation.y - Self.ruler - 2) / 20)
                        if v.startLocation.y > Self.ruler, row == 0 || row == 1,
                           let key = tracks[row].times.min(by: { abs(x($0) - v.startLocation.x) < abs(x($1) - v.startLocation.x) }),
                           abs(x(key) - v.startLocation.x) < 7 {
                            held = (row == 0, key)
                            model.editGesture(true)
                        }
                    }
                    if let h = held {
                        if abs(v.translation.width) > 2 { held = (h.camera, model.moveKeys(camera: h.camera, from: h.t, to: t)) }
                    } else {
                        model.seek(t)
                    }
                })
                .onChange(of: dragging) { if !dragging { endDrag() } }
                .onDisappear(perform: endDrag)
                .help("Drag a key to retime it; drag elsewhere to scrub")
                .accessibilityElement()
                .accessibilityLabel("Timeline")
                .accessibilityValue("\(num(playhead)) seconds")
                .accessibilityAdjustableAction { model.seek(model.playhead + ($0 == .increment ? 1 : -1) / a.fps) }
            }
            .frame(height: Self.ruler + 40)
        }
    }
}

struct AddPositionButton: View {
    let model: AppModel

    var body: some View {
        Button("Position", systemImage: "plus") { model.addPosition() }
            .disabled(model.document.isLocked(.camera))
            .accessibilityLabel("Add camera position")
            .help(model.document.cameraKeys.isEmpty ? "Sets where the camera move starts" : "Adds the next stop of the camera move. Then drag the camera there: the time follows from the distance")
    }
}

/// In the third eye, while a camera move is being laid out: what to do next, how long the move takes, what the rig cannot do.
struct MovePrompt: View {
    let model: AppModel

    var body: some View {
        let first = model.selection == .camera && model.document.cameraKeys.count == 1
        if first || model.isPlacing {
            let doc = model.shown, keys = doc.cameraKeys
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if model.isPlacing, keys.count > 1 {
                        let far = Interpolate.arc(keys.map(\.position), keys.count - 2, 1), seconds = keys[keys.count - 1].t - keys[keys.count - 2].t
                        Text(far < 0.005 ? "Position \(keys.count): drag the camera to where it should go" : "Position \(keys.count): \(num(far)) m in \(num(seconds)) s").monospacedDigit()
                        Button("Play", systemImage: "play.fill") { model.seek(0); model.togglePlay() }.disabled(far < 0.005 && keys.count == 2)
                    } else {
                        Text("Start is set. Add a position, then drag the camera there")
                    }
                    AddPositionButton(model: model)
                }
                if let warning = doc.camera.supportKind?.warning(doc) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 460, alignment: .leading)
                }
            }
            .font(.callout)
            .controlSize(.small)
            .padding(8)
            .background(Theme.ground.opacity(0.95), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
        }
    }
}
