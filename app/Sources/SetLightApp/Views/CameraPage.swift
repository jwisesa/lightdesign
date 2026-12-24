import SetLightCore
import SwiftUI
import UniformTypeIdentifiers

/// Body, lens and recording: chosen once a day, so not among the settings used all the time. The monitor beside it is live.
struct CameraPage: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            column("Body", model.body.map { "\($0.brand) \($0.model)" }) { BodyList(model: model) } details: { BodyDetails(model: model) }
            column("Lens", model.lens?.title) { LensList(model: model) } details: { LensDetails(model: model) }
            VStack(spacing: 0) {
                header("Settings", nil)
                form { SettingsSections(model: model) }
            }
            .frame(maxWidth: .infinity)
        }
        .background(Theme.panel)
        .environment(model)
    }

    private func header(_ title: String, _ chosen: String?) -> some View {
        HStack(spacing: 8) {
            TapeLabel(title)
            Text(chosen ?? " ").font(.headline).lineLimit(1).truncationMode(.middle).help(chosen ?? "")
            Spacer(minLength: 0)
            if chosen == nil {
                Button("Back to Set") { model.page = .set }.help("Esc")
            }
        }
        .padding(.horizontal, 12).frame(height: 40)
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View {
        Form { content() }.formStyle(.grouped).scrollContentBackground(.hidden).controlSize(.small)
    }

    private func column(_ title: String, _ chosen: String?, @ViewBuilder list: () -> some View, @ViewBuilder details: () -> some View) -> some View {
        VStack(spacing: 0) {
            header(title, chosen ?? "Not in the database")
            list().frame(maxHeight: .infinity)
            Theme.edge.frame(height: 1)
            form(details).frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) { Theme.edge.frame(width: 1) }
    }
}

// The lists read `panelDocument` and never change during a drag, so 300 rows are not rebuilt per step.
private struct BodyList: View {
    let model: AppModel
    var body: some View {
        SearchList(prompt: "Search \(model.catalog.cameras.count) cameras", selected: model.panelDocument.camera.bodyId, items: model.catalog.cameras.map {
            DropItem(id: $0.id, group: $0.brand, name: $0.model, detail: $0.mount ?? "\($0.modes.count) mode\($0.modes.count == 1 ? "" : "s")")
        }, live: true, choose: model.setBody)
    }
}

private struct LensList: View {
    let model: AppModel
    var body: some View {
        SearchList(prompt: "Search \(model.catalog.lenses.count) lens series", selected: model.panelDocument.camera.lensId, items: model.catalog.lenses.map {
            DropItem(id: $0.id, group: $0.brand, name: $0.name,
                     detail: "\($0.squeeze == 1 ? "" : "\($0.squeeze.formatted())x · ")\($0.fStopsOnly ? "f-stops · " : "")\($0.imageCircleMm.map { "\(num($0, 1)) mm" } ?? "circle unknown")")
        }, live: true, choose: model.setLens)
    }
}

private struct BodyDetails: View {
    let model: AppModel

    var body: some View {
        let camera = model.panelDocument.camera
        let body = model.catalog.body(camera)
        TapeSection("Sensor") {
            if let body {
                Picker("Sensor mode", selection: Binding(get: { camera.sensorMode }, set: { model.document.camera.sensorMode = $0 })) {
                    ForEach(body.modes, id: \.name) { Text($0.name).tag($0.name) }
                }
                let s = model.catalog.sensor(camera)
                LabeledContent("Sensor") { Text("\(num(s.widthMm)) × \(num(s.heightMm)) mm").monospacedDigit() }
                if s.sizeAssumed == true {
                    Text("Sensor area ASSUMED: derived or unverified in the source").font(.caption).foregroundStyle(Theme.assumed)
                }
                if let w = s.pxW, let h = s.pxH {
                    LabeledContent("Resolution") { Text("\(w) × \(h)").monospacedDigit() }
                }
                LabeledContent("Max frame rate") {
                    Text(s.maxFps.map { "\($0.formatted()) fps\(s.maxFpsAssumed == true ? " ASSUMED" : "")" } ?? "unknown")
                        .foregroundStyle(s.maxFpsAssumed == true || camera.fps > s.maxFps ?? .infinity ? Theme.assumed : .primary)
                }
                .help("Highest rate any codec records in this mode; the scene runs at \(camera.fps.formatted()) fps")
                LabeledContent("Mount", value: body.mount ?? "unknown")
                LabeledContent("Base ISO", value: body.baseIso.map { $0.map { num($0, 0) }.joined(separator: " / ") } ?? "unknown")
                LabeledContent("Dynamic range", value: body.dynamicRangeStops.map { "\($0.formatted()) stops" } ?? "unknown")
                    .help("As published; makers measure it differently")
                LabeledContent("Log curve", value: body.logCurve ?? "unknown")
                if body.infoConfidence == "third_party" {
                    Text("Mount, ISO, range and curve from a third-party page").font(.caption).foregroundStyle(.secondary)
                }
                SourceLink(url: body.infoUrl)
                if s.flagged == true {
                    LabeledContent("Database flag", value: "d")
                        .help("This mode carries the database's d flag, which is not explained there. Check the source.")
                }
                SourceLink(url: s.sourceUrl)
            } else {
                Text("Camera '\(camera.bodyId)' is not in the database").foregroundStyle(Theme.missing)
            }
        }
    }
}

private struct LensDetails: View {
    @AppStorage("showSources") private var showSources = false
    @Bindable var model: AppModel

    var body: some View {
        TapeSection("Lens") {
            FocalPicker(model: model)
            StopPicker(model: model)
            if let lens = model.lens {
                if lens.focalsAssumed { assumed("Focal lengths ASSUMED: generic set") }
                if lens.tStopAssumed { assumed("Some or all T-stops of this series ASSUMED") }
                if showSources, let status = lens.dataStatus { Text("Lens data: \(status)").font(.caption).foregroundStyle(.secondary) }
                if lens.fStopsOnly {
                    Text("f-stops, not T-stops: transmission not published").foregroundStyle(Theme.assumed)
                }
                LabeledContent("Squeeze", value: lens.squeezeUnknown ? "unknown, shown as 1x" : "\(lens.squeeze.formatted())x")
                    .foregroundStyle(lens.squeezeUnknown ? Theme.assumed : .primary)
                LabeledContent("Mount", value: lens.mount ?? "unknown")
                LabeledContent("Close focus", value: lens.closeFocus(atMm: model.document.camera.focalMm).map { "\(num($0)) m" } ?? "unknown")
                    .help("Measured from: \(lens.closeFrom ?? "not stated by the source")")
                LabeledContent("Image circle", value: lens.imageCircleMm.map { "\(num($0, 1)) mm" } ?? "unknown")
                    .help(lens.note ?? "")
                if let warning = model.catalog.coverageWarning(model.document.camera) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
                }
                SourceLink(url: lens.sourceUrl)
            } else {
                Text("Lens '\(model.document.camera.lensId)' is not in the database").foregroundStyle(Theme.missing)
            }
        }
        if let lens = model.lens { lensCharacter(lens) }
    }

    @ViewBuilder private func assumed(_ text: String) -> some View {
        if showSources {
            Text(text).foregroundStyle(Theme.assumed)
                .help("The lens database does not state this; it is a placeholder, not a datasheet value")
        }
    }

    @ViewBuilder private func lensCharacter(_ lens: LensSeries) -> some View {
        let c = lens.character, setup = model.document.lensSetup ?? LensSetup()
        let on = setup.enabled ?? c.characterised
        TapeSection("Lens character", folds: true) {
            Toggle("Lens character", isOn: Binding(get: { on }, set: { v in
                var n = model.document.lensSetup ?? LensSetup(); n.enabled = v; model.document.lensSetup = n }))
            if !c.characterised { assumed("Uncharacterised lens: off by default; values ASSUMED") }
            if on {
                let shape = c.rounded > 0.5 ? "rounded" : "straight"
                LabeledContent("Bokeh", value: "\(c.blades) blades, \(shape), \(c.bokehModel.rawValue)\(lens.squeeze > 1 ? " (\(c.bokehModel == .rear ? "round" : "oval") discs)" : "")")
                LabeledContent("Falloff", value: "cos\u{2074} + \(c.opticalVignetteStops ?? lens.vignetteCornerStops != nil ? "optical vignette" : "no optical number")")
                HStack {
                    ResetLabel(title: "Flare") { var n = model.document.lensSetup ?? LensSetup(); n.flare = nil; model.document.lensSetup = n }
                    Slider(value: Binding(get: { setup.flare ?? LensSetup.defaultFlare }, set: { v in
                        var n = model.document.lensSetup ?? LensSetup(); n.flare = v; model.document.lensSetup = n }),
                           in: 0...1, onEditingChanged: model.editGesture) { Text("Flare") }.labelsHidden()
                }
            }
            if showSources { Text(c.evidenceLine).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct SettingsSections: View {
    @Bindable var model: AppModel
    @AppStorage("showFrameLines") private var showFrameLines = true

    var body: some View {
        let doc = model.document
        TapeSection("Cameras") {
            Picker("Camera", selection: Binding(get: { doc.activeCamera }, set: { model.switchCamera($0) })) {
                ForEach(0..<doc.cameraCount, id: \.self) { Text("Camera \(SceneDocument.cameraLetter($0))").tag($0) }
            }
            .help("The one looked through and set here. Each has its own keys (C switches)")
            HStack {
                Button("Add Camera", systemImage: "plus") { model.step { model.document.addCamera() } }
                Button("Remove \(SceneDocument.cameraLetter(doc.activeCamera))", role: .destructive) { model.step { model.document.removeCamera() } }
                    .disabled(doc.cameraCount == 1 || doc.isLocked(.camera))
            }
        }
        TapeSection("Exposure") {
            ShutterRows(model: model)
            ValuePicker(title: "ISO", value: $model.document.camera.iso, values: Exposure.isos) { num($0, 0) }
            Picker("Frame line ratio", selection: $model.document.camera.frameLineAspect) {
                Text("None").tag(Double?.none)
                ForEach(CameraRig.frameAspects, id: \.ratio) { Text($0.name).tag(Double?.some($0.ratio)) }
                if let a = model.document.camera.frameLineAspect, !CameraRig.frameAspects.contains(where: { $0.ratio == a }) {
                    Text("\(num(a)):1").tag(Double?.some(a))
                }
            }
            Toggle("Show frame lines", isOn: $showFrameLines)
        }
        CameraColourSection(model: model)
        TapeSection("Support") {
            Picker("Camera support", selection: Binding(get: { model.document.camera.supportKind }, set: { v in
                model.document.camera.support = v?.rawValue
                model.document.camera.moveSpeedMS = nil   // each rig has its own pace
                model.document.camera.trackYawDeg = v?.usesTrack == true ? model.document.camera.yawDeg : nil
            })) {
                Text("None").tag(CameraSupport?.none)
                ForEach(CameraSupport.allCases, id: \.self) { Text($0.label).tag(CameraSupport?.some($0)) }
            }
            .help("Stands on the set, follows the lens height, casts shadows and appears in the plan and equipment list")
            if let warning = model.document.camera.supportKind?.warning(model.document) {
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
            }
            if model.document.camera.supportKind?.usesTrack == true {
                NumberRow(title: "Track direction", value: Binding(get: { model.document.camera.trackYawDeg ?? model.document.camera.yawDeg },
                                                                   set: { model.document.camera.trackYawDeg = $0 }),
                          unit: "°", range: -180...180, step: 5, digits: 1)
            }
            let shape = model.catalog.cameraShape(model.document.camera)
            Text("Body shape: \(shape.kind.rawValue)\(shape.isAssumedSize ? ", size ASSUMED" : ", \(shape.note?.contains("ASSUMED") == true ? "size partly ASSUMED" : "published size")"). Support sizes ASSUMED.")
                .font(.caption).foregroundStyle(.secondary)
        }
        SlateSection(model: model)
    }
}

private struct SlateSection: View {
    let model: AppModel

    var body: some View {
        TapeSection("Slate") {
            field("Production", \.production)
            field("Scene", \.scene)
            field("Shot", \.shot)
            field("Take", \.take)
        }
    }

    /// An empty field is stored as absent, and so is an empty slate.
    private func field(_ title: String, _ path: WritableKeyPath<Slate, String?>) -> some View {
        TextField(title, text: Binding(
            get: { model.panelDocument.slate?[keyPath: path] ?? "" },
            set: {
                var slate = model.document.slate ?? Slate()
                slate[keyPath: path] = $0.isEmpty ? nil : $0
                model.document.slate = slate == Slate() ? nil : slate
            }))
            .help("Printed on exported stills")
    }
}

/// Recording profile, monitor view, LUT, noise. Data: data/color (curve and gamut status copied from the colour-science project).
private struct CameraColourSection: View {
    let model: AppModel

    var body: some View {
        let doc = model.panelDocument
        let id = doc.camera.bodyId
        let data = model.catalog.colour
        let profiles = data.profiles(id)
        TapeSection("Colour") {
            look(doc)
            if profiles.isEmpty {
                Text("No log data for this camera").foregroundStyle(Theme.missing)
                    .help("Film cameras and bodies without a recording profile in data/color/camera_log.json: Scene view only.")
            } else {
                let current = data.profile(doc.colour?.recording, body: id)
                Picker("Recording", selection: Binding(get: { current?.id ?? "" }, set: { v in
                    var c = model.document.colour ?? ColourSetup(); c.recording = v; model.document.colour = c })) {
                    ForEach(profiles) { Text($0.usable ? $0.title : $0.title + " (no formula)").tag($0.id) }
                }
                let view = data.effectiveView(doc.colour, body: id, lutLoaded: model.lutSummary != nil)
                Picker("View", selection: Binding(get: { doc.colour?.mode ?? .scene }, set: { v in
                    var c = model.document.colour ?? ColourSetup(); c.view = v == .scene ? nil : v.rawValue; model.document.colour = c })) {
                    ForEach(ColourView.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if let current {
                    let tag = current.status == .verified ? "VERIFIED" : current.status.rawValue
                    Text("\(current.curveName) / \(current.gamut?.name ?? "no gamut"): \(tag)")
                        .font(.caption).foregroundStyle(current.status == .verified ? Color.secondary : Theme.assumed)
                        .help(current.curveSource + (current.note.isEmpty ? "" : "\n" + current.note))
                }
                if (doc.colour?.mode ?? .scene) != view {
                    Text(doc.colour?.mode == .rec709 ? "Analytic Rec.709 needs a VERIFIED curve." : doc.colour?.mode == .lut ? "Load a .cube first." : "This profile has no formula.")
                        .font(.caption).foregroundStyle(Theme.missing)
                }
                if view == .log || view == .lut { Text("False colour is off in this view.").font(.caption).foregroundStyle(.secondary) }
                Button(doc.colour?.grade == nil ? "Colour Page…" : "Colour Page… (active)") { model.showColourPage = true }
                    .help("Levels, curves, primaries: applied before the camera pipeline and LUT.")
                HStack {
                    Button("Load LUT…") { pickLUT() }
                    Button("Clear") { model.clearLUT() }.disabled(model.lutSummary == nil && doc.colour?.lutPath == nil)
                }
                if let s = model.lutSummary { Text(s).font(.caption).foregroundStyle(.secondary)
                    Text("Input assumed to be the camera's log and gamut (.cube convention); output shown as is. Tetrahedral interpolation.")
                        .font(.caption2).foregroundStyle(.secondary) }
                if let m = model.lutMessage { Text(m).font(.caption).foregroundStyle(Theme.missing) }
                Toggle("Sensor noise", isOn: Binding(get: { doc.colour?.noise ?? false }, set: { v in
                    var c = model.document.colour ?? ColourSetup(); c.noise = v ? true : nil; model.document.colour = c }))
                if doc.colour?.noise == true, let n = data.noiseModel(body: id, recording: current, ei: doc.camera.iso, sensorWidthMm: model.catalog.sensor(doc.camera).widthMm) {
                    Text("Native ISO \(Int(n.isoBranch)), \(String(format: "%.1f", n.dynamicRangeStops)) stops. ASSUMED: \(n.assumed.joined(separator: "; "))")
                        .font(.caption2).foregroundStyle(Theme.assumed)
                }
            }
        }
    }

    private func set(_ change: (inout ColourSetup) -> Void) {
        var c = model.document.colour ?? ColourSetup()
        change(&c)
        model.document.colour = c
    }

    /// The picture only: lux, foot-candles, stops and false colour do not move.
    @ViewBuilder private func look(_ doc: SceneDocument) -> some View {
        let k = doc.colour?.whiteBalanceK
        Toggle("White balance", isOn: Binding(get: { k != nil }, set: { on in set { $0.whiteBalanceK = on ? 5600 : nil } }))
            .help("Light of this colour looks white. Off shows every light in its own colour, as older scenes do.")
        if let k {
            NumberRow(title: "Balanced for", value: Binding(get: { k }, set: { v in set { $0.whiteBalanceK = v } }), unit: "K", range: ColourSetup.balanceRange, step: 100, digits: 0)
            Menu("Set White Balance") {
                Button("Tungsten, 3200 K") { set { $0.whiteBalanceK = 3200 } }
                Button("Daylight, 5600 K") { set { $0.whiteBalanceK = 5600 } }
                if !doc.lights.isEmpty {
                    Section("Match a Light") {
                        ForEach(doc.lights) { l in
                            let t = Photometry.cct(l, model.catalog.fixtures.first { $0.id == l.fixtureId })
                            Button("\(l.name), \(Int(t)) K") { set { $0.whiteBalanceK = min(max(t, ColourSetup.balanceRange.lowerBound), ColourSetup.balanceRange.upperBound) } }
                        }
                    }
                }
            }
        }
        Picker("Film curve", selection: Binding(get: { doc.colour?.curve == "soft" }, set: { v in set { $0.curve = v ? "soft" : nil } })) {
            Text("Soft").tag(true)
            Text("Contrasty").tag(false)
        }
        .help("Soft: open shadows and gentle highlights, chosen by eye (ASSUMED). Contrasty: the ACES fit older scenes use. Log and LUT views do not use it.")
    }

    private func pickLUT() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        panel.message = "Choose a .cube LUT (1D or 3D, up to 65 points)"
        if panel.runModal() == .OK, let url = panel.url { model.loadLUT(url) }
    }
}
