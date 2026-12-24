import SetLightCore
import SwiftUI
import simd

struct MonitorView: View {
    let model: AppModel
    @AppStorage("showFrameLines") private var showFrameLines = true
    @AppStorage("showSafeArea") private var showSafeArea = true
    @AppStorage("monitorTitleSafe") private var showTitleSafe = false
    @AppStorage("monitorThirds") private var showThirds = false
    @AppStorage("monitorCross") private var showCross = false
    @AppStorage("monitorMatte") private var showMatte = false
    @AppStorage("monitorZebra") private var zebra = false
    @AppStorage("monitorPeaking") private var peaking = false
    @AppStorage("showDOF") private var showDOF = true

    var body: some View {
        let picture = model.catalog.imageSensor(model.document.camera)
        let aspect = picture.widthMm / picture.heightMm
        let warning = model.catalog.coverageWarning(model.document.camera)
        ZStack {
                Theme.viewportSurround
                MetalView(model: model, kind: .monitor, document: model.filmed, interacting: model.interacting, hidden: model.monitorHidden, loaded: model.modelsLoaded, zebra: zebra, peaking: peaking, lut: model.lutRevision) { view in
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
                    .overlay { photoOverlay }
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
                photoBar
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(6).padding(.top, warning == nil ? 0 : 32)   // under the coverage warning
                ViewThatFits(in: .horizontal) {   // the narrower the monitor, the more of it folds into menus
                    bar(focals: true, ratios: true, titled: true)
                    bar(focals: true, ratios: true, titled: false)
                    bar(focals: true, ratios: false, titled: false)
                    bar(focals: false, ratios: false, titled: false)
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(6)
                if let message = model.rendererError {
                    Text(message).foregroundStyle(Theme.missing).padding()
                }
            }
        .overlay { FocusEdge(on: model.focusedView == .monitor) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { Backdrop.extensions.contains($0.pathExtension.lowercased()) }) else { return false }
            return model.loadPhoto(url)
        }
    }

    @ViewBuilder private var photoOverlay: some View {
        if let photo = model.photo {
            GeometryReader { g in
                Image(decorative: photo, scale: 1).resizable().scaledToFit()
                    .frame(width: g.size.width, height: g.size.height)
                    .opacity(model.photoOpacity)
                    .contentShape(Rectangle())
                    .onTapGesture { p in
                        if let u = PhotoSample.unit(p, view: g.size, image: CGSize(width: photo.width, height: photo.height)) {
                            model.pickPhotoColour(at: u)
                        }
                    }
            }
            .allowsHitTesting(model.photoPick != nil)   // otherwise the camera is dragged through it
        }
    }

    @ViewBuilder private var photoBar: some View {
        @Bindable var model = model
        if model.photo != nil {
            HStack(spacing: 8) {
                Text("Photo")
                Slider(value: $model.photoOpacity, in: 0...1).frame(width: 100).accessibilityLabel("Photo opacity")
                Toggle("Pick Wall Colour", isOn: pickBinding(.wall)).toggleStyle(.button)
                Toggle("Pick Floor Colour", isOn: pickBinding(.floor)).toggleStyle(.button)
                Button("Remove") { model.removePhoto() }
            }
            .controlSize(.small).padding(6).background(.black.opacity(0.75))
        }
    }

    private func pickBinding(_ s: PhotoSurface) -> Binding<Bool> {
        Binding(get: { model.photoPick == s }, set: { model.photoPick = $0 ? s : nil })
    }

    @ViewBuilder private var quickCameras: some View {
        let doc = model.document
        if doc.cameraCount > 1 {
            Picker("Camera", selection: Binding(get: { doc.activeCamera }, set: { model.switchCamera($0) })) {
                ForEach(0..<doc.cameraCount, id: \.self) { Text(SceneDocument.cameraLetter($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            .help("Switch camera (C)")
        }
    }

    private func bar(focals: Bool, ratios: Bool, titled: Bool) -> some View {
        HStack(spacing: 6) {
            quickCameras
            if focals { quickFocals.pickerStyle(.segmented) } else { quickFocals.pickerStyle(.menu) }
            if ratios { quickRatios.pickerStyle(.segmented) } else { quickRatios.pickerStyle(.menu) }
            if titled { FocusNearestButton(model: model).fixedSize() } else { FocusNearestButton(model: model).labelStyle(.iconOnly).fixedSize() }
            tools
            if model.document.isLocked(.camera) { unlock }
        }
        .controlSize(.small)
    }

    @ViewBuilder private var quickFocals: some View {
        if let lens = model.lens {
            let now = model.document.camera.focalMm, quick = lens.quickFocals
            Picker("Focal length", selection: Binding(get: { now }, set: { mm in model.step { model.setFocal(mm) } })) {
                ForEach(quick, id: \.self) { Text(num($0, 0)).tag($0) }
                if !quick.contains(now) { Text(num(now, 0)).tag(now) }   // reached with the wheel or the inspector
            }
            .labelsHidden().fixedSize()
            .disabled(model.document.isLocked(.camera))
            .help("Focal length, mm, from \(lens.title). A small number shows more of the set, a large one less\(lens.focalsAssumed ? ". ASSUMED: generic set" : "")")
        }
    }

    private static let ratios = CameraRig.frameAspects.filter { [2.39, 1.85, 1.78, 0.5625].contains($0.ratio) }

    private var quickRatios: some View {
        let now = model.document.camera.frameLineAspect
        return Picker("Frame ratio", selection: Binding(get: { now }, set: { a in
            model.step { model.document.camera.frameLineAspect = a }
            showFrameLines = true
        })) {
            ForEach(Self.ratios, id: \.ratio) { Text($0.name.replacing(":1", with: "", maxReplacements: $0.name.hasSuffix(":1") ? 1 : 0)).tag(Double?.some($0.ratio)) }
        }
        .labelsHidden().fixedSize()
        .help("Shape of the finished picture: 2.39 wide cinema, 1.85 cinema, 16:9 TV and web, 9:16 phone. More under Assist")
    }

    /// Why a drag or a swipe does nothing here.
    private var unlock: some View {
        Button("Camera Locked", systemImage: "lock.fill") { model.toggleLocked(.camera) }
            .controlSize(.small).fixedSize()
            .help("Dragging and zooming are off. Click to unlock")
    }

    private var tools: some View {
        Menu {
            Picker("Frame line ratio", selection: Binding(get: { model.document.camera.frameLineAspect },
                                                           set: { model.document.camera.frameLineAspect = $0 })) {
                Text("None").tag(Double?.none)
                ForEach(CameraRig.frameAspects, id: \.ratio) { Text($0.name).tag(Double?.some($0.ratio)) }
            }
            Toggle("Frame lines", isOn: $showFrameLines)
            Toggle("Frame matte", isOn: $showMatte)
            Toggle("Action safe 93%", isOn: $showSafeArea)
            Toggle("Title safe 90%", isOn: $showTitleSafe)
            Toggle("Thirds grid", isOn: $showThirds)
            Toggle("Center cross", isOn: $showCross)
            Divider()
            Toggle("False color", isOn: Binding(get: { model.panelDocument.falseColor }, set: { model.document.falseColor = $0 }))
            Toggle("Zebra 95%", isOn: $zebra)
            Toggle("Focus peaking", isOn: $peaking)
            Toggle("Depth of field in third eye", isOn: $showDOF)
        } label: {
            Label("Assist", systemImage: "viewfinder")
        }
        .menuStyle(.button).controlSize(.small).fixedSize()
        .help("Monitor aids. They never appear in exported stills.")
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
                if showMatte {
                    var outside = Path(CGRect(origin: .zero, size: size))
                    outside.addRect(frame)
                    context.fill(outside, with: .color(.black.opacity(0.7)), style: FillStyle(eoFill: true))
                }
                if showFrameLines {
                    context.stroke(Path(frame), with: .color(.white.opacity(0.8)), lineWidth: 1)
                }
            }
            func safe(_ share: Double, _ opacity: Double) {
                let r = frame.insetBy(dx: frame.width * (1 - share) / 2, dy: frame.height * (1 - share) / 2)
                context.stroke(Path(r), with: .color(.white.opacity(opacity)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if showSafeArea { safe(0.93, 0.35) }
            if showTitleSafe { safe(0.90, 0.5) }
            var lines = Path()
            if showThirds {
                for i in [1.0, 2.0] {
                    lines.move(to: CGPoint(x: frame.minX + frame.width * i / 3, y: frame.minY))
                    lines.addLine(to: CGPoint(x: frame.minX + frame.width * i / 3, y: frame.maxY))
                    lines.move(to: CGPoint(x: frame.minX, y: frame.minY + frame.height * i / 3))
                    lines.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + frame.height * i / 3))
                }
            }
            if showCross {
                lines.move(to: CGPoint(x: frame.midX - 12, y: frame.midY)); lines.addLine(to: CGPoint(x: frame.midX + 12, y: frame.midY))
                lines.move(to: CGPoint(x: frame.midX, y: frame.midY - 12)); lines.addLine(to: CGPoint(x: frame.midX, y: frame.midY + 12))
            }
            context.stroke(lines, with: .color(.white.opacity(0.5)), lineWidth: 1)
        }
        .clipped()
        .allowsHitTesting(false)
    }

}

struct FocusNearestButton: View {
    let model: AppModel

    var body: some View {
        Button("Focus Nearest Actor", systemImage: "person.fill.viewfinder") { model.focusNearestActor() }
            .disabled(model.document.nearestFaceDepth(model.catalog) == nil)
            .help("Puts the focus on the face nearest to the camera. Off when no face is in frame")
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
        let readings = Photometry.illuminance(at: face, normal: normal, s, model.catalog, occluded: true)
        let lux = Dictionary(readings, uniquingKeysWith: +)
        let bounce = s.bounce ?? true ? model.bounceLux : 0
        let sky = s.skyFill(normal)
        let total = readings.reduce(bounce + sky) { $0 + $1.1 }
        let stop = total > 0 ? "T" + num(Exposure.incidentTStop(lux: total, shutterS: shutter, iso: camera.iso), 1) : "—"

        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 4) {
                item("Focus", num(camera.focusM), "m")
                item("DOF", "\(near) – \(far)", "m", help: dofHelp)
                item("Face", stop, help: "Incident T-stop from \(num(total, 0)) lx, dome to camera, C = 250 (assumed). Grip and people in the way count, props and walls do not. Bounce, sun and sky are included.")
                item("Bounce", num(bounce, 0), "lx", help: "Room bounce, boards and diffusion frames at the face, dome to camera.")
                if s.room.outdoor != nil || s.sun != nil {
                    let own = Set(s.lights.map(\.id))
                    item("Sun", num(readings.filter { !own.contains($0.0) }.reduce(0) { $0 + $1.1 }, 0), "lx",
                         color: Theme.assumed, help: "ASSUMED sun at the face, dome to camera, behind grip and people.")
                    item("Sky", num(sky, 0), "lx", color: Theme.assumed, help: "ASSUMED sky fill at the face, dome to camera.")
                }
                item("Body", body.map { "\($0.brand) \($0.model)" } ?? "unknown",
                     help: "From data/desqueeze/cameras.json and data/cameras_extended.json")
                item("Mode", sensor?.name ?? "unknown")
                item("Lens", lens?.title ?? "unknown", help: lens?.note ?? "")
                if let squeeze = lens?.squeeze, squeeze != 1 {
                    item("Squeeze", "\(squeeze.formatted())x", help: "Monitor shows the desqueezed picture")
                }
                item("Focal", num(camera.focalMm, 0), "mm")
                item("T", camera.tStop.formatted(), help: lens?.tStopAssumed ?? false ? "Some or all T-stops of this series are ASSUMED" : "")
                item("Shutter", num(camera.shutterAngleDeg, 1), "°",
                     help: "1/\(num(1 / shutter, 0)) s at \(camera.fps.formatted()) fps")
                item("ISO", num(camera.iso, 0))
                Section {
                    ForEach(s.lights) { light in
                        let basis = model.fixture(light.fixtureId).map { Photometry.resolve($0, light, model.catalog.modifiers).basis } ?? .missing
                        item(light.name, num(lux[light.id] ?? 0, 0), "lx", spike: Theme.spike(light.id), color: basis.label == "DATASHEET" ? nil : basis.color,
                             help: "\(basis.explanation). At the face, dome to camera, behind grip and people; props and walls not considered.")
                    }
                } header: {
                    ReadoutKey("Lux, dome to camera")
                        .padding(.top, 6)
                        .help("Each light at the face with the meter dome toward the camera, as the Face stop reads it. The light schedule instead points the meter at each light, so its numbers differ.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .font(.callout)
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
