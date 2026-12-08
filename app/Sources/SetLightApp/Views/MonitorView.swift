import SetLightCore
import SwiftUI
import simd

struct MonitorView: View {
    let model: AppModel
    @AppStorage("showFrameLines") private var showFrameLines = true
    @AppStorage("showSafeArea") private var showSafeArea = true

    var body: some View {
        let sensor = model.sensor
        let aspect = sensor.map { $0.widthMm / $0.heightMm } ?? 16.0 / 9.0
        VStack(spacing: 0) {
            ZStack {
                Theme.viewportSurround
                MetalView(model: model, kind: .monitor, document: model.document)
                    .overlay { guides(imageAspect: aspect) }
                    .aspectRatio(aspect, contentMode: .fit)
                    .accessibilityLabel("Camera monitor")
                if let message = model.rendererError {
                    Text(message).foregroundStyle(Theme.missing).padding()
                }
            }
            .overlay { FocusEdge(on: model.focusedView == .monitor) }
            strip
        }
    }

    private func guides(imageAspect: Double) -> some View {
        let frameAspect = model.document.camera.frameLineAspect
        return Canvas { context, size in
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
        .allowsHitTesting(false)
    }

    private var strip: some View {
        let s = model.document
        let camera = s.camera
        let shutter = Exposure.shutterSeconds(angleDeg: camera.shutterAngleDeg, fps: camera.fps)

        // Depth of field. f-stop scales from the lens's widest T/f pair, else equals the T-stop (assumed).
        var near = "—", far = "—"
        var dofHelp = "Needs a sensor mode"
        if let sensor = model.sensor {
            let ratio = model.lens.flatMap { lens in lens.fStop.map { $0 / lens.tStop } }
            let fStop = camera.tStop * (ratio ?? 1)
            let coc = hypot(sensor.widthMm, sensor.heightMm) / 1500
            let d = Optics.dof(focalMm: camera.focalMm, fStop: fStop, focusM: camera.focusM, cocMm: coc)
            near = num(d.nearM)
            far = num(d.farM)
            dofHelp = "Thin lens, f/\(num(fStop, 1))\(ratio == nil ? " (assumed equal to T-stop)" : ""), circle of confusion \(num(coc, 3)) mm = diagonal/1500 (assumed)"
        }

        // Incident meter at the face, dome toward the camera.
        let face = model.facePoint
        let toCamera = camera.position - face
        let normal = simd_length(toCamera) > 0 ? simd_normalize(toCamera) : SIMD3(0, 0, 1)
        let readings = Photometry.illuminance(at: face, normal: normal, s, model.catalog)
        let lux = Dictionary(readings, uniquingKeysWith: +)
        let bounce = s.bounce ?? true ? model.bounceLux : 0
        let total = readings.reduce(bounce) { $0 + $1.1 }
        let stop = total > 0 ? "T" + num(Exposure.incidentTStop(lux: total, shutterS: shutter, iso: camera.iso), 1) : "—"

        return VStack(alignment: .leading, spacing: 2) {
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    item("Body", model.body.map { "\($0.brand) \($0.model)" } ?? "unknown",
                         help: "Confidence: \(model.body?.confidence ?? "unknown")")
                    item("Mode", model.sensor?.name ?? "unknown")
                    item("Lens", model.lens?.name ?? "unknown", help: "Status: \(model.lens?.status ?? "unknown")")
                    item("Focal", num(camera.focalMm, 0), "mm")
                    item("T", camera.tStop.formatted())
                    item("Shutter", num(camera.shutterAngleDeg, 1), "°",
                         help: "1/\(num(1 / shutter, 0)) s at \(camera.fps.formatted()) fps")
                    item("ISO", num(camera.iso, 0))
                }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    item("Focus", num(camera.focusM), "m")
                    item("DOF", "\(near) – \(far)", "m", help: dofHelp)
                    item("Face", stop, help: "Incident T-stop from \(num(total, 0)) lx, dome to camera, C = 250 (assumed). Direct light ignores occlusion; bounce is included.")
                    item("Bounce", num(bounce, 0), "lx", help: "Room bounce at the face, dome to camera.")
                    ForEach(s.lights) { light in
                        let basis = model.fixture(light.fixtureId).map { Photometry.resolve($0, light).basis } ?? .missing
                        item(light.name, num(lux[light.id] ?? 0, 0), "lx", color: basis.label == "DATASHEET" ? nil : basis.color,
                             help: "\(basis.explanation). At the face, occlusion not considered.")
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.strip)
    }

    private func item(_ label: String, _ value: String, _ unit: String = "", color: Color? = nil, help: String = "") -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().foregroundStyle(color ?? .primary)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .fixedSize()
        .help(help)
        .accessibilityElement(children: .combine)
    }
}
