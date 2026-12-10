import SetLightCore
import SwiftUI
import simd

struct MonitorView: View {
    let model: AppModel
    @AppStorage("showFrameLines") private var showFrameLines = true
    @AppStorage("showSafeArea") private var showSafeArea = true

    var body: some View {
        let picture = model.catalog.imageSensor(model.document.camera)
        let aspect = picture.widthMm / picture.heightMm
        let warning = model.catalog.coverageWarning(model.document.camera)
        ZStack {
                Theme.viewportSurround
                MetalView(model: model, kind: .monitor, document: model.shown, interacting: model.interacting, hidden: model.monitorHidden, loaded: model.modelsLoaded) { view in
                    view.onDown = { p, button, _ in if button == 0 { model.monitorDown(p) } }
                    view.onDrag = { _, p, flags in model.monitorDragged(p, option: flags.contains(.option)) }
                    view.onUp = { _ in model.monitorUp(); return nil }
                    // one focal step per wheel notch, 20 pt of swipe or 0.15 of pinch (ASSUMED feel)
                    view.onScroll = { delta, precise, _, _, _ in
                        model.stepFocal(precise ? delta.height / 20 : Double(delta.height.sign == .minus ? -1 : delta.height == 0 ? 0 : 1))
                    }
                    view.onZoom = { amount, _, _ in model.stepFocal(amount / 0.15) }
                }
                    .overlay { guides(imageAspect: aspect) }
                    .aspectRatio(aspect, contentMode: .fit)
                    .accessibilityLabel("Camera monitor")
                ZStack {
                    if let warning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(Theme.assumed)
                            .padding(6).background(.black.opacity(0.75))
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: warning)   // opacity only: safe with Reduce Motion
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                if let message = model.rendererError {
                    Text(message).foregroundStyle(Theme.missing).padding()
                }
            }
        .overlay { FocusEdge(on: model.focusedView == .monitor) }
    }

    private func guides(imageAspect: Double) -> some View {
        let frameAspect = model.document.camera.frameLineAspect
        let camera = model.document.camera
        let sensor = model.catalog.sensor(camera)
        let circle = model.catalog.coverageWarning(camera) == nil ? nil : model.lens?.imageCircleMm
        return Canvas { context, size in
            if let circle {   // edge of the lens image circle on the desqueezed picture
                let w = size.width * circle / sensor.widthMm, h = size.height * circle / sensor.heightMm
                context.stroke(Path(ellipseIn: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)),
                               with: .color(Theme.assumed), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
            }
            var frame = CGRect(origin: .zero, size: size)
            if let a = frameAspect, a > 0 {
                let w = min(size.width, size.height * a), h = w / a
                frame = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
                if showFrameLines {
                    context.stroke(Path(frame), with: .color(.white.opacity(0.8)), lineWidth: 1)
                }
            }
            if showSafeArea {
                let safe = frame.insetBy(dx: frame.width * 0.05, dy: frame.height * 0.05)
                context.stroke(Path(safe), with: .color(.white.opacity(0.35)),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }

}

/// Camera, depth of field and face exposure, under the waveform.
struct CameraReadout: View {
    let model: AppModel

    var body: some View {
        let s = model.panelDocument
        let camera = s.camera
        let shutter = Exposure.shutterSeconds(angleDeg: camera.shutterAngleDeg, fps: camera.fps)

        // Depth of field. f-stop scales from the lens's widest T/f pair, else equals the T-stop (assumed).
        var near = "—", far = "—"
        var dofHelp = "Needs a sensor mode"
        let body = model.catalog.body(camera), lens = model.catalog.lens(camera)
        let sensor = body?.modes.first { $0.name == camera.sensorMode } ?? body?.modes.first
        if let sensor {
            let ratio = lens.flatMap { lens in lens.fStop.map { $0 / lens.tStop } }
            let fStop = camera.tStop * (ratio ?? 1)
            let coc = sensor.diagonalMm / 1500
            let d = Optics.dof(focalMm: camera.focalMm, fStop: fStop, focusM: camera.focusM, cocMm: coc)
            near = num(d.nearM)
            far = num(d.farM)
            dofHelp = "Thin lens, f/\(num(fStop, 1))\(ratio == nil ? " (assumed equal to T-stop)" : ""), circle of confusion \(num(coc, 3)) mm = diagonal/1500 (assumed)"
        }

        // Incident meter at the face, dome toward the camera.
        let face = s.subjectCharacter.facePoint(model.catalog)
        let toCamera = camera.position - face
        let normal = simd_length(toCamera) > 0 ? simd_normalize(toCamera) : SIMD3(0, 0, 1)
        let readings = Photometry.illuminance(at: face, normal: normal, s, model.catalog)
        let lux = Dictionary(readings, uniquingKeysWith: +)
        let bounce = s.bounce ?? true ? model.bounceLux : 0
        let sky = s.skyFill(normal)
        let total = readings.reduce(bounce + sky) { $0 + $1.1 }
        let stop = total > 0 ? "T" + num(Exposure.incidentTStop(lux: total, shutterS: shutter, iso: camera.iso), 1) : "—"

        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                item("Focus", num(camera.focusM), "m")
                item("DOF", "\(near) – \(far)", "m", help: dofHelp)
                item("Face", stop, help: "Incident T-stop from \(num(total, 0)) lx, dome to camera, C = 250 (assumed). Direct light ignores occlusion; bounce, sun and sky are included.")
                item("Bounce", num(bounce, 0), "lx", help: "Room bounce at the face, dome to camera.")
                if s.room.outdoor != nil || s.sun != nil {
                    let own = Set(s.lights.map(\.id))
                    item("Sun", num(readings.filter { !own.contains($0.0) }.reduce(0) { $0 + $1.1 }, 0), "lx",
                         color: Theme.assumed, help: "ASSUMED sun at the face, dome to camera, occlusion not considered.")
                    item("Sky", num(sky, 0), "lx", color: Theme.assumed, help: "ASSUMED sky fill at the face, dome to camera.")
                }
                item("Body", body.map { "\($0.brand) \($0.model)" } ?? "unknown",
                     help: "From data/desqueeze/cameras.json")
                item("Mode", sensor?.name ?? "unknown")
                item("Lens", lens.map { "\($0.brand) \($0.name)" } ?? "unknown", help: lens?.note ?? "")
                if let squeeze = lens?.squeeze, squeeze != 1 {
                    item("Squeeze", "\(squeeze.formatted())x", help: "Monitor shows the desqueezed picture")
                }
                item("Focal", num(camera.focalMm, 0), "mm")
                item("T", camera.tStop.formatted(), help: lens?.tStopAssumed ?? false ? "Some or all T-stops of this series are ASSUMED" : "")
                item("Shutter", num(camera.shutterAngleDeg, 1), "°",
                     help: "1/\(num(1 / shutter, 0)) s at \(camera.fps.formatted()) fps")
                item("ISO", num(camera.iso, 0))
                ReadoutKey("Lux, dome to camera")
                    .padding(.top, 4)
                    .help("Each light at the face with the meter dome toward the camera, as the Face stop reads it. The light schedule instead points the meter at each light, so its numbers differ.")
                ForEach(s.lights) { light in
                    let basis = model.fixture(light.fixtureId).map { Photometry.resolve($0, light, model.catalog.modifiers).basis } ?? .missing
                    item(light.name, num(lux[light.id] ?? 0, 0), "lx", spike: Theme.spike(light.id), color: basis.label == "DATASHEET" ? nil : basis.color,
                         help: "\(basis.explanation). At the face, dome to camera, occlusion not considered.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .font(.caption)
    }

    private func item(_ label: String, _ value: String, _ unit: String = "", spike: Color? = nil, color: Color? = nil, help: String = "") -> some View {
        HStack(spacing: 4) {
            if let spike { SpikeMark(color: spike, size: 10) }
            ReadoutKey(label)
            Text(value).monospacedDigit().foregroundStyle(color ?? .primary)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .help(value + (help.isEmpty ? "" : "\n" + help))
        .accessibilityElement(children: .combine)
    }
}
