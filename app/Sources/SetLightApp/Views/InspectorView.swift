import SetLightCore
import SwiftUI
import UniformTypeIdentifiers
import simd

/// Label, scrubbable number, unit. Values are clamped to `range`.
struct NumberRow: View {
    let title: String
    @Binding var value: Double
    var unit = ""
    var range: ClosedRange<Double> = -100...100
    var step = 0.05
    var digits = 2
    var reset: Double? = nil        // double-click the label to go back to this

    var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                ScrubField(title: title, value: $value, range: range, step: step, digits: digits)
                Text(unit).foregroundStyle(.secondary).frame(width: 24, alignment: .leading)
            }
        } label: {
            ResetLabel(title: title, reset: reset.map { v in { value = v } })
        }
    }
}

/// A setting's name; double-click puts the default back.
struct ResetLabel: View {
    let title: String
    let reset: (() -> Void)?

    var body: some View {
        Text(title)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { reset?() }
            .help(reset == nil ? "" : "Double-click to reset")
            .accessibilityActions { if let reset { Button("Reset", action: reset) } }
    }
}

/// Standard values only; a value from an older file stays selectable. The number drags through them.
private struct ValuePicker: View {
    let title: String
    @Binding var value: Double
    let values: [Double]
    let label: (Double) -> String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                ScrubField(title: title, value: $value, range: 0...1_000_000, step: 1, digits: 3, width: 56, choices: values.sorted())
                Picker(title, selection: $value) {
                    ForEach(Set(values + [value]).sorted(), id: \.self) { Text(label($0)).tag($0) }
                }
                .labelsHidden()
            }
        }
    }
}

private struct SourceRows: View {
    let url: String?
    let accessed: String?
    let confidence: String?

    @AppStorage("showSources") private var showSources = false

    var body: some View {
        if showSources {
            LabeledContent("Confidence", value: confidence ?? "unknown")
            LabeledContent("Accessed", value: accessed ?? "unknown")
            SourceLink(url: url)
        }
    }
}

struct InspectorView: View {
    @Bindable var model: AppModel
    @AppStorage("showSources") private var showSources = false

    var body: some View {
        Form {
            switch model.selection {
            case .camera: CameraSections(model: model)
            case .character, .person:
                if let s = model.selection, model.document.who(s) != nil { characterSections(s).id(s) }
            case .room: room
            case .light(let id):
                if let light = model.selectedLight {
                    LightSections(model: model, light: binding(for: light)).id(id)
                }
            case .prop:
                if let p = model.selectedProp { propSections(p).id(p.id) }
            case .grip:
                if let g = model.selectedGrip { gripSections(g).id(g.id) }
            case nil:
                Text("No selection").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .controlSize(.small)
        .environment(model)
    }

    /// Looks the light up by id, so a deleted light can never be an out-of-range index.
    private func binding(for light: LightInstance) -> Binding<LightInstance> {
        Binding(
            get: { model.document.lights.first { $0.id == light.id } ?? light },
            set: { new in model.updateLight(light.id) { $0 = new } })
    }

    @ViewBuilder private func characterSections(_ s: Selection) -> some View {
        // looks the character up each time, so a deleted one is never written back
        let m = Binding<Mannequin>(get: { model.document.who(s) ?? model.document.character },
                                   set: { new in model.document.updateCharacter(s) { $0 = new } })
        TapeSection("Character") {
            let who = m.wrappedValue
            let asset = who.asset(model.catalog)
            // one row per person: the tag is the outfit in use, else the person's first
            let people = model.catalog.people.map { outfits in outfits.first { $0.id == asset?.id } ?? outfits[0] }
            Picker("Model", selection: m.characterId) {
                Text("Mannequin").tag(String?.none)
                ForEach(["Custom", "Adults", "Professions", "Children"], id: \.self) { group in
                    Section(group) {
                        ForEach(people.filter { $0.group == group }) { Text($0.outfit == nil ? $0.name : $0.person).tag(String?.some($0.id)) }
                    }
                }
                if let id = who.characterId, asset == nil {
                    Text("\(id) (files missing)").tag(String?.some(id))
                }
            }
            Button(asset?.id.hasPrefix("Custom_") == true ? "Edit as New Character…" : "Character Builder…") { model.openBuilder() }
            if let asset, let outfits = model.catalog.people.first(where: { $0.contains { $0.id == asset.id } }), outfits.count > 1 {
                Picker("Outfit", selection: m.characterId) {
                    ForEach(outfits) { Text($0.outfit ?? $0.name).tag(String?.some($0.id)) }
                }
            }
            if let asset, !asset.materials.contains(where: { $0.skin == true }) {
                Text("Skin tone can be changed on the Asian, African and Caucasian people; this model's skin and clothes share one texture.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let asset, asset.materials.contains(where: { $0.skin == true }) {
                HStack(spacing: 6) {
                    ForEach([("Fair", 0.0), ("Light", 0.2), ("Tan", 0.4), ("Brown", 0.6), ("Deep", 0.8), ("Dark", 1.0)], id: \.0) { name, v in
                        let f = SkinTone(v).factor
                        Button { m.wrappedValue.skinTone = SkinTone(v) } label: {
                            // a swatch: an assumed light skin base times the factor the render applies
                            Circle().fill(Color(.sRGBLinear, red: Double(min(0.55 * f.x, 1)), green: Double(min(0.34 * f.y, 1)), blue: Double(min(0.25 * f.z, 1))))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain).help(name).accessibilityLabel(name)
                    }
                }
                NumberRow(title: "Skin tone", value: Binding(get: { (m.wrappedValue.skinTone ?? asset.skinTone)?.value ?? 0.2 },
                                                              set: { m.wrappedValue.skinTone = SkinTone($0) }),
                          range: 0...1, step: 0.01, reset: m.wrappedValue.skinTone == nil ? nil : asset.skinTone?.value)
                    .help("0 lightest, 1 darkest")
                if who.skinTone != nil {
                    Button("Default skin tone") { m.wrappedValue.skinTone = nil }
                }
            }
            // a pose the model has no mesh for is not offered
            Picker("Pose", selection: Binding(get: { who.effectivePose(asset) },
                                              set: { new in
                                                  if !new.hasPrefix("seated"), who.seatProp != nil { model.standUp(s) }
                                                  model.document.updateCharacter(s) { $0.pose = new == "standing" ? nil : new }
                                                  // picking a seated pose next to a free chair means sitting on that chair
                                                  if new.hasPrefix("seated"), let seat = model.document.seatOffer(s, model.catalog) { model.sit(s, on: seat) }
                                              })) {
                ForEach(Pose.all.filter { asset == nil ? $0.id != "lean" : asset?.poses[$0.id] != nil }, id: \.id) { Text($0.name).tag($0.id) }
            }
            if who.seatProp != nil {
                Button("Stand up") { model.standUp(s) }
            } else if let seat = model.document.seatOffer(s, model.catalog) {
                Button("Sit on the seat next to them") { model.sit(s, on: seat) }
            }
            if let asset {
                NumberRow(title: "Height", value: Binding(get: { asset.heightM * (m.wrappedValue.heightScale ?? 1) },
                                                          set: { m.wrappedValue.heightScale = $0 / asset.heightM }),
                          unit: "m", range: (asset.heightM * 0.5)...(asset.heightM * 1.5), step: 0.01, reset: asset.heightM)
                    .help("Standing, with hair and shoes")
                NumberRow(title: "Build", value: Binding(get: { m.wrappedValue.build ?? 1 }, set: { m.wrappedValue.build = $0 == 1 ? nil : $0 }),
                          range: 0.8...1.3, step: 0.01, reset: 1)
                    .help("Slimmer to heavier: width and depth only")
                LabeledContent("Source") {
                    Text("\(asset.source.contains("makehuman") ? "MakeHuman" : "Microsoft Rocketbox"), \(asset.license)").help(asset.source)
                }
            } else {
                NumberRow(title: "Height", value: m.heightM, unit: "m", range: 0.5...2.5, step: 0.01)
                NumberRow(title: "Albedo", value: m.albedo, range: 0.02...0.95, step: 0.01, reset: 0.45)
                    .help("Assumed skin and wardrobe average")
            }
            NumberRow(title: "Pan", value: m.yawDeg, unit: "°", range: -180...180, step: 5, digits: 1, reset: 0)
            Text("Pan is where the character faces: press E and drag the ring or PAN knob, or [ ] for 15° steps").font(.caption).foregroundStyle(.secondary)
            if asset != nil {
                NumberRow(title: "Head turn", value: Binding(get: { m.wrappedValue.lookYawDeg ?? 0 },
                                                              set: { m.wrappedValue.lookYawDeg = $0 == 0 ? nil : $0 }),
                          unit: "°", range: -Mannequin.maxLookDeg...Mannequin.maxLookDeg, step: 5, digits: 0, reset: 0)
            }
            Toggle("Subject (camera and meter)", isOn: Binding(get: { model.document.subjectSelection == s },
                                                               set: { model.document.setSubject($0 ? s : .character) }))
        }
        TapeSection("Position") {
            NumberRow(title: "X", value: Binding(get: { m.wrappedValue.position.x }, set: { model.document.moveCharacter(s, to: SIMD3($0, m.wrappedValue.position.y, m.wrappedValue.position.z)) }), unit: "m")
            NumberRow(title: "Z", value: Binding(get: { m.wrappedValue.position.z }, set: { model.document.moveCharacter(s, to: SIMD3(m.wrappedValue.position.x, m.wrappedValue.position.y, $0)) }), unit: "m")
        }
    }

    private func sun(_ path: WritableKeyPath<Outdoor, Double>) -> Binding<Double> {
        Binding(get: { (model.document.room.outdoor ?? Outdoor())[keyPath: path] },
                set: { model.document.room.outdoor?[keyPath: path] = $0 })
    }

    private func field(_ p: PropInstance, _ path: WritableKeyPath<PropInstance, Double>) -> Binding<Double> {
        Binding(get: { model.document.prop(p.id)?[keyPath: path] ?? p[keyPath: path] },
                set: { v in model.updateProp(p.id) { $0[keyPath: path] = v } })
    }

    @ViewBuilder private func scanSection(_ p: PropInstance) -> some View {
        TapeSection("Scan") {
            Picker("Up axis", selection: Binding(get: { model.document.prop(p.id)?.upAxis ?? "" },
                                                 set: { v in model.step { model.updateProp(p.id) { $0.upAxis = v.isEmpty ? nil : v; $0.align = nil; $0.lift = nil } } })) {
                Text("Auto").tag("")
                ForEach(PropInstance.upAxes, id: \.self) { Text($0.uppercased()).tag($0) }
            }
            .help("Which axis of the file points up. Changing it clears the floor levelling")
            scanButton("Level floor", .floor, "Then click the scan's floor in the third eye")
            scanButton("Align wall", .wall, "Then click a wall of the scan")
            scanButton("Set scale", .scale, "Then click two points whose real distance you know")
            if model.scanTool == .scale {
                if model.scanPoints.count == 2 {
                    NumberRow(title: "Real distance", value: Binding(get: { model.scanDistanceM }, set: { model.scanDistanceM = $0 }),
                              range: 0.001...1000, step: 0.01, digits: 3)
                    Button("Apply scale") { model.applyScanScale(p.id) }
                } else {
                    Text("\(model.scanPoints.count) of 2 points").foregroundStyle(.secondary)
                }
            }
            Button("Fit room to scan") { model.step { model.document.fitRoom(toScan: p.id, model.catalog) } }
                .help("Room becomes an unseen box the size of the scan and the scan is locked")
            if model.document.room.invisible == true {
                Label(Scan.note, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
                Button("Show room walls") { model.step { model.document.room.invisible = nil } }
            }
        }
    }

    private func scanButton(_ title: String, _ tool: AppModel.ScanTool, _ help: String) -> some View {
        Button(model.scanTool == tool ? "Click the scan… (\(title))" : title) { model.scanTool = model.scanTool == tool ? nil : tool }
            .help(help)
    }

    @ViewBuilder private func propSections(_ p: PropInstance) -> some View {
        TapeSection("Prop") {
            LabeledContent("Model", value: model.catalog.propName(p.asset))
            if let gear = model.catalog.gearItem(p.asset) {
                LabeledContent("Confidence") {
                    Text(gear.statusLabel).foregroundStyle(gear.status == "datasheet" ? Color.secondary : Theme.assumed)
                }
                if let note = gear.note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            if model.catalog.propCategory(p.asset) == "Practicals" {
                Text("Not a light: add a fixture for its output.").font(.caption).foregroundStyle(.secondary)
            }
            if let lift = p.lift, p.backdrop == nil, !p.isImport {
                LabeledContent("Above floor") { Text("\(num(lift)) m").monospacedDigit() }.help("Page Up and Down in the third eye")
            }
            Toggle("Locked", isOn: Binding(get: { model.document.prop(p.id)?.locked == true },
                                           set: { v in model.step { model.updateProp(p.id) { $0.locked = v ? true : nil } } }))
                .help("Click still selects; dragging it orbits the view")
            let size = model.catalog.propSize(p)
            if let path = Backdrop.path(p.asset), BackdropImage.cached(path) == nil {
                Label("Picture missing or unreadable: grey sheet.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
            }
            LabeledContent("Size w × h × d") { Text("\(num(size.x)) × \(num(size.y)) × \(num(size.z)) m").monospacedDigit() }
            if let path = ImportedModel.path(p.asset) {
                LabeledContent("File") { Text(URL(filePath: path).lastPathComponent).lineLimit(1).truncationMode(.middle).help(path) }
                if ImportedModel.cached(path) == nil {
                    Label("File missing or unreadable: plain box.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
                } else {
                    let scale = Binding(get: { model.document.prop(p.id)?.scale ?? 1 },
                                        set: { v in model.updateProp(p.id) { $0.scale = v } })
                    Picker("File units", selection: scale) {
                        let units: [(String, Double)] = [("metres", 1), ("centimetres", 0.01), ("millimetres", 0.001), ("inches", 0.0254)]
                        ForEach(units, id: \.1) { Text($0.0).tag($0.1) }
                        if !units.contains(where: { $0.1 == scale.wrappedValue }) { Text("custom").tag(scale.wrappedValue) }
                    }
                    .help("Guessed from the size on import")
                    NumberRow(title: "Unit scale", value: scale, range: PropInstance.scaleRange, step: 0.001, digits: 4)
                        .help("Metres per file unit")
                }
            } else if let a = model.catalog.prop(p.asset) {
                LabeledContent("Source", value: "Poly Haven")
                LabeledContent("Licence", value: a.license)
                if let url = URL(string: a.source), url.scheme == "https" { Link("Model page", destination: url) }
            } else if p.backdrop == nil {
                Text("Model files not downloaded: plain box, size assumed.").foregroundStyle(.secondary)
            }
        }
        if p.backdrop != nil { backdropSection(p) }
        if p.isImport { scanSection(p) }
        TapeSection("Position") {
            NumberRow(title: "X", value: field(p, \.position.x), unit: "m", range: -100...100)
            NumberRow(title: "Z", value: field(p, \.position.z), unit: "m", range: -100...100)
            NumberRow(title: "Yaw", value: field(p, \.yawDeg), unit: "°", range: -180...180, step: 15, digits: 1, reset: 0)
        }
        Section {
            Button("Delete Prop", role: .destructive) { model.deleteSelected() }
        }
    }

    private func backdropValue<T>(_ p: PropInstance, _ path: WritableKeyPath<Backdrop, T>) -> Binding<T> {
        Binding(get: { (model.document.prop(p.id)?.backdrop ?? Backdrop())[keyPath: path] },
                set: { v in model.updateProp(p.id) { $0.backdrop?[keyPath: path] = v } })
    }

    @ViewBuilder private func backdropSection(_ p: PropInstance) -> some View {
        let b = p.backdrop ?? Backdrop()
        TapeSection("Backdrop") {
            NumberRow(title: "Width", value: Binding(get: { b.widthM }, set: { v in
                model.updateProp(p.id) {   // the picture keeps its shape
                    guard let old = $0.backdrop else { return }
                    $0.backdrop?.widthM = v
                    $0.backdrop?.heightM = old.heightM * v / old.widthM
                }
            }), unit: "m", range: 0.1...100, step: 0.1)
            NumberRow(title: "Height", value: backdropValue(p, \.heightM), unit: "m", range: 0.1...100, step: 0.1)
            NumberRow(title: "Bottom", value: backdropValue(p, \.bottomM), unit: "m", range: -50...50, step: 0.1)
            NumberRow(title: "Exposure", value: Binding(get: { b.exposureStops ?? 0 }, set: { v in
                model.updateProp(p.id) { $0.backdrop?.exposureStops = v == 0 ? nil : v }
            }), unit: "stops", range: Backdrop.exposureRange, step: 0.1, digits: 1, reset: 0)
                .help("Brightness of the picture. Above 0 on a print is brighter than a real print can be")
            Toggle("Emissive (translight / LED)", isOn: Binding(get: { b.nits != nil }, set: { on in
                model.step { model.updateProp(p.id) { $0.backdrop?.nits = on ? Backdrop.defaultNits : nil } }
            }))
            if b.nits != nil {
                NumberRow(title: "White", value: Binding(get: { b.nits ?? 0 }, set: { v in model.updateProp(p.id) { $0.backdrop?.nits = v } }),
                          unit: "cd/m²", range: 0...100_000, step: 10, digits: 0)
                    .help("ASSUMED: a backlit translight varies with its lamps")
                Toggle("Lights the set", isOn: Binding(get: { b.lightsSet == true }, set: { on in
                    model.step { model.updateProp(p.id) { $0.backdrop?.lightsSet = on ? true : nil } }
                }))
                .help("ASSUMED Lambertian emitter, one soft source from the mean picture")
            } else {
                Text("Printed backing, lit by the set.").foregroundStyle(.secondary)
            }
        }
    }

    private func gripField(_ g: GripInstance, _ path: WritableKeyPath<GripInstance, Double>) -> Binding<Double> {
        Binding(get: { model.document.gripItem(g.id)?[keyPath: path] ?? g[keyPath: path] },
                set: { v in model.document.updateGrip(g.id) { if path == \.yawDeg { $0.turn(to: v) } else { $0[keyPath: path] = v } } })
    }

    private func standText(_ g: GripInstance) -> String {
        let all = g.supports(model.catalog)
        guard let first = all.first else { return "None: lying on the floor (rigging ASSUMED)" }
        let name = first.kind == .comboStand ? "combo stand" : "C-stand"
        return "\(all.count) \(name)\(all.count > 1 ? "s" : ""), footprint \(num(first.footprint)) m \(first.footprintIsDatasheet ? "DATASHEET" : "ASSUMED") (rigging ASSUMED)"
    }

    @ViewBuilder private func gripSections(_ g: GripInstance) -> some View {
        let m = model.catalog.modifier(g.modifierId)
        TapeSection("Grip") {
            LabeledContent("Item", value: model.catalog.gripName(g))
            LabeledContent("Stands") { Text(standText(g)).help("Which stands hold it is ASSUMED rigging") }
            LabeledContent("Size w × h") { Text("\(num(g.size.x)) × \(num(g.size.y)) m").monospacedDigit() }
            if let m {
                LabeledContent("Confidence") { ConfidenceBadge(modifier: m) }
                if m.name.localizedCaseInsensitiveContains("floppy") {
                    Toggle("Second leaf open", isOn: Binding(get: { g.isOpen(m) }, set: { on in
                        model.step { model.document.updateGrip(g.id) { $0.setOpen(on, m) } }
                    }))
                }
                switch m.gripEffect {
                case .flag: Text("Blocks light.").foregroundStyle(.secondary)
                case .board(let r):
                    Text("Blocks light. Reflects \(num(r)) of what reaches its front and \(num(m.back)) on its back, diffusely.").foregroundStyle(.secondary)
                case .frame(let t):
                    let hard = Modifier.GripEffect.direct(t)
                    Text("Passes \(num(t)) of the light: \(num(hard)) straight on, \(num(t - hard)) diffused (split ASSUMED).").foregroundStyle(.secondary)
                case .net(let t):
                    Text("Passes \(num(t)) of the direct light through, not diffused. Does not dim room bounce, and the camera sees through it unchanged.").foregroundStyle(.secondary)
                case .inert(let why):
                    Label(m.standingEffect == .flag ? "Blocks light; its reflection is not simulated: \(why)" : "No effect on light: \(why)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
                }
                if let note = m.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                SourceRows(url: m.sourceUrl, accessed: m.accessed, confidence: m.confidence)
            } else {
                Text("'\(g.modifierId)' is not in the catalog").foregroundStyle(Theme.missing)
            }
        }
        TapeSection("Position") {
            NumberRow(title: "X", value: gripField(g, \.position.x), unit: "m")
            NumberRow(title: "Centre height", value: gripField(g, \.position.y), unit: "m", range: 0...20)
            NumberRow(title: "Z", value: gripField(g, \.position.z), unit: "m")
            NumberRow(title: "Yaw", value: gripField(g, \.yawDeg), unit: "°", range: -180...180, step: 5, digits: 1, reset: 0)
            NumberRow(title: "Tilt", value: gripField(g, \.tiltDeg), unit: "°", range: -90...90, step: 5, digits: 1, reset: 0)
            NumberRow(title: "Roll", value: Binding(get: { model.document.gripItem(g.id)?.rollDeg ?? 0 },
                                                    set: { v in model.document.updateGrip(g.id) { $0.rollDeg = v == 0 ? nil : v } }),
                      unit: "°", range: -180...180, step: 5, digits: 1, reset: 0)
                .help("Spins it in its own plane, as at the grip head")
        }
        Section {
            Button("Delete", role: .destructive) { model.deleteSelected() }
        }
    }

    private func sunValue<T>(_ path: WritableKeyPath<SunSetting, T>) -> Binding<T> {
        Binding(get: { (model.document.sun ?? SunSetting())[keyPath: path] },
                set: { model.document.sun?[keyPath: path] = $0 })
    }

    @ViewBuilder private var sunSection: some View {
        TapeSection("Sun") {
            Toggle("From date and place", isOn: Binding(get: { model.document.sun != nil },
                                                         set: { model.document.sun = $0 ? SunSetting() : nil }))
            if let sun = model.document.sun {
                let gmt = TimeZone(identifier: "GMT")!
                DatePicker("Date", selection: Binding(get: { sun.wallClock ?? Date() },
                                                      set: { d in model.document.sun?.setWallClock(d) }), displayedComponents: .date)
                    .environment(\.timeZone, gmt)
                    .environment(\.calendar, { var c = Calendar(identifier: .gregorian); c.timeZone = gmt; return c }())
                LabeledContent("Time") {
                    // minutes after midnight, in 5 minute steps
                    ScrubField(title: "Time", value: Binding(get: {
                        let t = (sun.wallClock ?? Date()).timeIntervalSince1970
                        return (t - (t / 86400).rounded(.down) * 86400) / 60
                    }, set: { m in
                        let t = (sun.wallClock ?? Date()).timeIntervalSince1970
                        model.document.sun?.setWallClock(Date(timeIntervalSince1970: (t / 86400).rounded(.down) * 86400 + (m / 5).rounded() * 300))
                    }), range: 0...1435, step: 5, digits: 0, format: { String(format: "%02d:%02d", Int($0) / 60, Int($0) % 60) })
                }
                NumberRow(title: "Latitude", value: sunValue(\.latitude), unit: "°", range: -90...90, step: 0.5)
                NumberRow(title: "Longitude", value: sunValue(\.longitude), unit: "°", range: -180...180, step: 0.5)
                NumberRow(title: "UTC offset", value: sunValue(\.utcOffsetH), unit: "h", range: -14...14, step: 0.25)
                    .help("Typed by you, daylight saving included. There is no time zone database.")
                NumberRow(title: "North", value: sunValue(\.northDeg), unit: "°", range: -360...360, step: 5, digits: 0)
                    .help("Scene azimuth of true north; 180 is -Z, away from the default camera")
                Picker("Sky", selection: sunValue(\.sky)) { ForEach(SunSetting.skies, id: \.self) { Text($0.capitalized).tag($0) } }
                let p = sun.position, o = sun.outdoor
                LabeledContent("Elevation", value: String(format: "%.1f°", p.elevationDeg)).help("NOAA solar equations, with refraction")
                LabeledContent("Azimuth", value: String(format: "%.1f°", p.azimuthDeg)).help("NOAA solar equations, clockwise from north")
                LabeledContent("Sun", value: String(format: "%.0f lx · ASSUMED", o.sunLux))
                    .help("IES RP-21 model: constants as commonly quoted, only clear-sky c checked")
                LabeledContent("Sky light", value: String(format: "%.0f lx · ASSUMED", o.skyLux))
                    .help("IES RP-21 model, constants not checked; twilight to -6° assumed")
                LabeledContent("Sun CCT", value: String(format: "%.0f K · ASSUMED", o.cctSun ?? 0)).help("No dataset found")
                if model.document.room.outdoor == nil {
                    Text("The sun enters only through windows and an open ceiling. Window sky is sky lux / π (ASSUMED uniform).")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var environmentSection: some View {
        TapeSection("Environment (HDRI)") {
            if let e = model.document.environment {
                LabeledContent("File") { Text(URL(filePath: e.path).lastPathComponent).lineLimit(1).truncationMode(.middle).help(e.path) }
                if EnvironmentMap.cached(e.path) == nil {
                    Label("File missing or unreadable.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
                }
                NumberRow(title: "Rotation", value: Binding(get: { model.document.environment?.rotationDeg ?? 0 },
                                                            set: { model.document.environment?.rotationDeg = $0 }),
                          unit: "°", range: -360...360, step: 5, digits: 0)
                if model.document.room.outdoor != nil {
                    Toggle("Sky fill from picture", isOn: Binding(get: { model.document.environment?.skyFill != false },
                                                                  set: { model.document.environment?.skyFill = $0 ? nil : false }))
                }
                Text("Brightness is scaled to the scene sky; the sun disc is clipped (ASSUMED threshold).").foregroundStyle(.secondary)
            }
            Button("Choose .hdr or .exr…") { model.chooseEnvironment() }
            if model.document.environment != nil { Button("Remove") { model.step { model.document.environment = nil } } }
        }
    }

    @ViewBuilder private var atmosphereSection: some View {
        TapeSection("Atmosphere") {
            Toggle("Haze", isOn: Binding(get: { model.document.haze != nil },
                                         set: { on in model.step { model.document.haze = on ? Haze(visibilityM: 25) : nil } }))
            if let haze = model.document.haze {
                Menu("Preset") {
                    ForEach(Haze.presets, id: \.name) { p in
                        Button("\(p.name) (\(Int(p.visibilityM)) m)") { model.step { model.document.haze = Haze(visibilityM: p.visibilityM) } }
                    }
                }
                NumberRow(title: "Visibility", value: Binding(get: { model.document.haze?.visibilityM ?? 25 },
                                                              set: { model.document.haze?.visibilityM = $0 }),
                          unit: "m", range: 1...500, step: 1, digits: 0)
                LabeledContent("ASSUMED", value: String(format: "σ %.3f /m · light at 3 m: −%.2f stop", haze.sigma, -haze.stops(3)))
                    .help("Even haze, single scattering, Henyey–Greenstein g 0.6, no absorption. Visibility V gives σ = 3.912 / V (Koschmieder). Preset densities, g and the ambient term are ASSUMED. Within ±1 stop only for paths up to V/4; heavier haze scatters many times: appearance only, ASSUMED.")
                Text("Shows in the monitor and stills. Meter and schedule lux include the attenuation.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var room: some View {
        if let preset = model.catalog.locations.first(where: { $0.id == model.document.location }) {
            TapeSection("Location (assumed)") {
                Text(preset.note).foregroundStyle(.secondary)
            }
        }
        sunSection
        if !model.document.room.panes.isEmpty, model.document.sun == nil {
            TapeSection("Windows (assumed overcast sky)") {
                Toggle("Daylight", isOn: Binding(get: { model.document.room.skyLuminance != nil },
                                                 set: { model.document.room.skyLuminance = $0 ? Photometry.skyLuminance : nil }))
                if model.document.room.skyLuminance != nil {
                    NumberRow(title: "Sky", value: Binding(get: { model.document.room.skyLuminance ?? 0 },
                                                           set: { model.document.room.skyLuminance = $0 }),
                              unit: "cd/m²", range: 0...20000, step: 100, digits: 0)
                        .help("ASSUMED overcast sky luminance at 6500 K. No direct sun: turn on Sun above for that.")
                }
            }
        }
        if !model.document.room.panes.isEmpty, model.document.room.outdoor == nil {
            TapeSection("View outside") {
                ForEach(Array(model.document.room.panes.enumerated()), id: \.offset) { i, w in
                    Button("Window \(i + 1): View Outside…") { model.chooseBackdrop(window: w) }
                }
            }
        }
        environmentSection
        atmosphereSection
        if model.document.room.cyc != nil {
            TapeSection("Cyc") {
                Picker("Paint", selection: Binding(get: { model.document.room.cycColor ?? [] },
                                                    set: { v in model.step { model.document.room.cycColor = v.isEmpty ? nil : v } })) {
                    let swatches: [(String, [Double])] = [("White paint (as walls)", []), ("18% grey", [0.18, 0.18, 0.18]),
                        ("Chroma green, ASSUMED", [0.10, 0.45, 0.12]), ("Chroma blue, ASSUMED", [0.05, 0.12, 0.50]), ("Black, ASSUMED", [0.03, 0.03, 0.03])]
                    ForEach(swatches, id: \.0) { Text($0.0).tag($0.1) }
                    if let k = model.document.room.cycColor, !swatches.contains(where: { $0.1 == k }) { Text("custom").tag(k) }
                }
                Text("Paint values other than 18% grey are ASSUMED: no measured data, check with a swatch. Colour spill from the cyc is not simulated. The cove is visual only: bounce treats the room as a box.")
                    .foregroundStyle(.secondary)
            }
        }
        if model.document.room.outdoor != nil, model.document.sun == nil {
            TapeSection("Sun and sky (ASSUMED)") {
                NumberRow(title: "Sun azimuth", value: sun(\.sunAzimuthDeg), unit: "°", range: -180...180, step: 5, digits: 0)
                    .help("0 comes from +z, behind the default camera; positive turns toward +x")
                NumberRow(title: "Sun elevation", value: sun(\.sunElevationDeg), unit: "°", range: 1...90, step: 1, digits: 0)
                NumberRow(title: "Sun", value: sun(\.sunLux), unit: "lx", range: 0...130_000, step: 1000, digits: 0)
                    .help("ASSUMED illuminance facing the sun, 5500 K")
                NumberRow(title: "Sky", value: sun(\.skyLux), unit: "lx", range: 0...50_000, step: 500, digits: 0)
                    .help("ASSUMED sky fill on level ground, 7500 K. Nothing blocks the sky.")
            }
        }
        TapeSection("Room") {
            NumberRow(title: "Width", value: $model.document.room.width, unit: "m", range: 1...50)
            NumberRow(title: "Depth", value: $model.document.room.depth, unit: "m", range: 1...50)
            NumberRow(title: "Height", value: $model.document.room.height, unit: "m", range: 1...20)
            Toggle("Ceiling", isOn: $model.document.room.hasCeiling)
            Toggle("Bounce", isOn: Binding(get: { model.document.bounce ?? true }, set: { model.document.bounce = $0 }))
                .help("Diffuse light reflected by floor, walls and ceiling")
        }
        TapeSection("Reflectance (assumed)", folds: true) {
            NumberRow(title: "Walls", value: $model.document.room.wallAlbedo, range: 0...0.95, step: 0.05, reset: Room().wallAlbedo)
            NumberRow(title: "Floor", value: $model.document.room.floorAlbedo, range: 0...0.95, step: 0.05, reset: Room().floorAlbedo)
            NumberRow(title: "Ceiling", value: $model.document.room.ceilingAlbedo, range: 0...0.95, step: 0.05, reset: Room().ceilingAlbedo)
            if model.document.room.wallColor != nil || model.document.room.floorColor != nil {
                Button("Remove Picked Colours") { model.step { (model.document.room.wallColor, model.document.room.floorColor) = (nil, nil) } }
            }
        }
    }
}

private struct CameraSections: View {
    @AppStorage("showSources") private var showSources = false
    @Bindable var model: AppModel

    /// Third-stop T-stop markings.
    private static let angles = [11.25, 22.5, 45, 72, 90, 120, 144, 172.8, 180, 270, 360]
    private static let rates = [23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 96, 100, 120]

    private var rig: Binding<CameraRig> { $model.document.camera }

    var body: some View {
        CameraBodySection(model: model)
        CameraColourSection(model: model)
        TapeSection("Lens") {
            LabeledContent("Series") {
                SearchDropDown(title: model.lens.map { "\($0.brand) \($0.name)" } ?? "Choose…", prompt: "Search \(model.catalog.lenses.count) lens series",
                               selected: model.document.camera.lensId,
                               items: { model.catalog.lenses.map {
                                   DropItem(id: $0.id, group: $0.brand, name: $0.name,
                                            detail: "\($0.squeeze == 1 ? "" : "\($0.squeeze.formatted())x · ")\($0.fStopsOnly ? "f-stops · " : "")\($0.imageCircleMm.map { "\(num($0, 1)) mm" } ?? "circle unknown")")
                               } }, choose: model.setLens)
            }
            if let lens = model.lens {
                ValuePicker(title: "Focal length", value: rig.focalMm, values: lens.focalsMm) { "\(num($0, 0)) mm" }
                .onChange(of: model.document.camera.focalMm) { _, focal in
                    let widest = lens.widest(atMm: focal)
                    if model.document.camera.tStop < widest { model.document.camera.tStop = widest }
                }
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
            }
            ValuePicker(title: model.lens?.fStopsOnly == true ? "f-stop" : "T-stop", value: rig.tStop, values: stopChoices) { "\(model.lens?.fStopsOnly == true ? "f/" : "T")\($0.formatted())" }
            focusSlider
            focusButtons
        }
        if let lens = model.lens { lensCharacter(lens) }
        TapeSection("Exposure") {
            ValuePicker(title: "Shutter angle", value: rig.shutterAngleDeg, values: Self.angles) { "\($0.formatted())°" }
            ValuePicker(title: "Frame rate", value: rig.fps, values: Self.rates) { "\($0.formatted()) fps" }
            ValuePicker(title: "ISO", value: rig.iso, values: Exposure.isos) { num($0, 0) }
            Picker("Frame lines", selection: rig.frameLineAspect) {
                Text("None").tag(Double?.none)
                ForEach(CameraRig.frameAspects, id: \.ratio) { Text($0.name).tag(Double?.some($0.ratio)) }
                if let a = model.document.camera.frameLineAspect, !CameraRig.frameAspects.contains(where: { $0.ratio == a }) {
                    Text("\(num(a)):1").tag(Double?.some(a))
                }
            }
        }
        TapeSection("Position") {
            NumberRow(title: "X", value: rig.position.x, unit: "m")
            NumberRow(title: "Lens height", value: rig.position.y, unit: "m", range: 0...20, reset: 1.6)
            NumberRow(title: "Z", value: rig.position.z, unit: "m")
            NumberRow(title: "Pan", value: rig.yawDeg, unit: "°", range: -180...180, step: 1, digits: 1, reset: 0)
            NumberRow(title: "Tilt", value: rig.pitchDeg, unit: "°", range: -90...90, step: 1, digits: 1, reset: 0)
            NumberRow(title: "Roll", value: rig.rollDeg, unit: "°", range: -180...180, step: 1, digits: 1, reset: 0)
            Button("Aim at Character") { model.aimCameraAtCharacter() }
        }
        TapeSection("Support") {
            Picker("Camera support", selection: Binding(get: { model.document.camera.supportKind }, set: { v in
                model.document.camera.support = v?.rawValue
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

    @ViewBuilder private func assumed(_ text: String) -> some View {
        if showSources {
            Text(text).foregroundStyle(Theme.assumed)
                .help("The lens database does not state this; it is a placeholder, not a datasheet value")
        }
    }

    private var stopChoices: [Double] {
        let widest = model.lens?.widest(atMm: model.document.camera.focalMm) ?? 0
        return (Exposure.tStops.filter { $0 >= widest } + [widest]).filter { $0 > 0 }
    }

    /// Logarithmic, so close focus gets most of the travel.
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

    @ViewBuilder private var focusButtons: some View {
        let doc = model.document
        LabeledContent("Focus on") {
            HStack {
                Menu("Choose…") {
                    ForEach(doc.cast, id: \.0) { s, who in
                        Button(doc.name(of: s)) { model.focus(on: [who.facePoint(model.catalog)]) }
                    }
                    if doc.cast.count > 1 { Button("All characters") { model.focus(on: model.characterFaces) } }
                    let props = (doc.props ?? []).filter { !doc.isHidden(.prop($0.id)) }
                    if !props.isEmpty {
                        Divider()
                        ForEach(props) { p in
                            Button(doc.name(of: .prop(p.id))) { if let at = model.focusPoint(.prop(p.id)) { model.focus(on: [at]) } }
                        }
                    }
                }
                .fixedSize()
                Button("Key Focus", systemImage: "diamond") { model.step { model.document.recordKey(.camera, at: model.playhead) } }
                    .help("Keys this camera, focus included, at the playhead: two keys with different focus make a pull")
            }
        }
        let limit = doc.depthOfField(model.catalog)
        if doc.cast.count > 1 {
            ForEach(doc.cast, id: \.0) { s, who in
                let d = doc.depth(of: who.facePoint(model.catalog)), sharp = d >= limit.nearM && d <= limit.farM
                LabeledContent(doc.name(of: s)) {
                    Text("\(num(d)) m · \(sharp ? "sharp" : "soft")").monospacedDigit().foregroundStyle(sharp ? .green : .secondary)
                }
            }
        }
    }

    private var focusSlider: some View {
        let near = max(model.lens?.closeFocus(atMm: model.document.camera.focalMm) ?? 0.3, 0.05), far = 30.0
        let position = Binding(
            get: { log(min(max(model.document.camera.focusM, near), far)) },
            set: { model.document.camera.focusM = (exp($0) * 100).rounded() / 100 })
        return LabeledContent("Focus") {
            HStack {
                Slider(value: position, in: log(near)...log(far), onEditingChanged: model.editGesture) { Text("Focus") }
                    .labelsHidden()
                    .accessibilityValue("\(num(model.document.camera.focusM)) metres")
                ScrubField(title: "Focus distance", value: $model.document.camera.focusM, range: near...1000, step: 0.05, width: 52)
                Text("m").foregroundStyle(.secondary)
            }
        }
    }
}

struct DropItem: Identifiable {
    let id: String, group: String, name: String, detail: String
}

// Never dragged: like LightIdentity, these read `panelDocument` and are skipped during a drag.
private struct CameraBodySection: View {
    let model: AppModel

    var body: some View {
        let camera = model.panelDocument.camera
        let body = model.catalog.body(camera)
        TapeSection("Camera") {
            LabeledContent("Body") {
                SearchDropDown(title: body.map { "\($0.brand) \($0.model)" } ?? "Choose…", prompt: "Search \(model.catalog.cameras.count) cameras",
                               selected: camera.bodyId,
                               items: { model.catalog.cameras.map {
                                   DropItem(id: $0.id, group: $0.brand, name: $0.model, detail: "\($0.mount.map { "\($0) · " } ?? "")\($0.modes.count) mode\($0.modes.count == 1 ? "" : "s")")
                               } }, choose: model.setBody)
            }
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

private struct SlateSection: View {
    let model: AppModel

    var body: some View {
        TapeSection("Slate", folds: true) {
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

/// A drop-down with a search field: items grouped (by brand) in a popover.
private struct SearchDropDown: View {
    let title: String
    let prompt: String
    let selected: String
    let items: () -> [DropItem]   // built only while the popover is open, not on every drag step
    let choose: (String) -> Void
    @State private var open = false
    @State private var query = ""
    @State private var picked: String?
    @FocusState private var searching: Bool

    var body: some View {
        Button {
            (query, picked, open) = ("", nil, true)
        } label: {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
        }
        .help(title)
        .popover(isPresented: $open, arrowEdge: .leading) { list }
    }

    private var list: some View {
        let hits = items().filter { matches(query, "\($0.group) \($0.name) \($0.detail)") }
        let groups = Dictionary(grouping: hits, by: \.group).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        return VStack(spacing: 0) {
            TextField(prompt, text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .padding(8)
                .onSubmit { pick(picked ?? groups.first?.value.first?.id) }
            ScrollViewReader { proxy in
                List(selection: $picked) {
                    ForEach(groups, id: \.key) { group, rows in
                        Section(group) {
                            ForEach(rows) { item in
                                HStack {
                                    Text(item.name).lineLimit(1).help(item.name)
                                    if item.id == selected { Image(systemName: "checkmark") }
                                    Spacer()
                                    Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                .tag(item.id)
                            }
                        }
                    }
                }
                .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { pick($0.first) }
                .onKeyPress(.return) {
                    pick(picked)
                    return .handled
                }
                .onAppear { proxy.scrollTo(selected, anchor: .center) }
            }
        }
        .frame(width: 380, height: 420)
        .onAppear { searching = true }
        .onChange(of: query) { picked = nil }
    }

    private func pick(_ id: String?) {
        guard let id else { return }
        choose(id)
        open = false
    }
}

private struct SourceLink: View {
    let url: String?
    @AppStorage("showSources") private var showSources = false

    var body: some View {
        if showSources {
            LabeledContent("Source") {
                if let url, let link = URL(string: url), link.scheme == "https" || link.scheme == "http" {
                    Link(link.host() ?? url, destination: link).help(url)
                } else {
                    Text("unknown")
                }
            }
        }
    }
}

private struct LightSections: View {
    let model: AppModel
    @Binding var light: LightInstance
    @AppStorage("showSources") private var showSources = false

    var body: some View {
        let fixture = model.fixture(light.fixtureId)
        let resolved = fixture.map { Photometry.resolve($0, light, model.catalog.modifiers) }

        LightIdentity(model: model, id: light.id)
        TapeSection("Output") {
            LabeledContent {
                HStack {
                    Slider(value: $light.dimmer, in: 0...1, onEditingChanged: model.editGesture) { Text("Dimmer") }.labelsHidden()
                    ScrubField(title: "Dimmer percent", value: Binding(get: { light.dimmer * 100 }, set: { light.dimmer = $0 / 100 }),
                               range: 0...100, step: 1, digits: 1, width: 48)
                    Text("%").foregroundStyle(.secondary)
                }
            } label: {
                ResetLabel(title: "Dimmer") { light.dimmer = 1 }
            }
            if let fixture {
                colour(fixture)
                beam(resolved?.beamDeg ?? 0)
                if let resolved, !resolved.steps.isEmpty {
                    LabeledContent("Resulting CCT") { Text("\(num(resolved.cctK, 0)) K").monospacedDigit() }
                }
                if FixtureKind(kindString: fixture.kind) == .panel, resolved?.steps.isEmpty != false { panelSize(fixture) }
            }
            Toggle("Casts shadows", isOn: $light.castsShadows)
                .help("Up to 8 lights are shadowed")
            if let load = Power.plan(model.panelDocument, model.catalog).loads.first(where: { $0.id == light.id }) {
                LabeledContent("Power") {
                    Text(load.watts.map { "\(num($0, 0)) W DATASHEET · \(num(load.amps)) A · circuit \(load.circuit ?? 0)" } ?? "MISSING, not counted")
                        .foregroundStyle(load.watts == nil ? Theme.missing : .primary).monospacedDigit()
                }
                .help(Power.wattsHelp)
            }
        }
        LightModifiers(model: model, id: light.id)
        TapeSection("Rigging") {
            standRows
            NumberRow(title: "X", value: $light.position.x, unit: "m")
            NumberRow(title: "Head height", value: $light.position.y, unit: "m", range: 0...20)
            NumberRow(title: "Z", value: $light.position.z, unit: "m")
            NumberRow(title: "Pan", value: $light.yawDeg, unit: "°", range: -180...180, step: 5, digits: 1, reset: 0)
            NumberRow(title: "Tilt", value: $light.tiltDeg, unit: "°", range: -90...90, step: 5, digits: 1, reset: -20)
            LabeledContent("Throw to face") {
                Text("\(num(simd_distance(light.position, model.facePoint))) \(Text("m").foregroundStyle(.secondary))")
                    .monospacedDigit()
            }
            if let warning = RigCheck.ceiling(model.document.room, light, model.catalog.fixtures.first { $0.id == light.fixtureId }) {
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
            }
            Button("Aim at Character") { model.aimSelectedLight() }
        }
        Section {
            Button("Delete Light", role: .destructive) { model.deleteSelected() }
        }
    }

    @ViewBuilder private var standRows: some View {
        let stand = model.catalog.stand(for: light)
        Picker("Stand", selection: Binding(get: { stand?.id ?? "" }, set: { id in
            let s = model.catalog.stands.first { $0.id == id }
            light.standId = s?.id
            light.stand = s.map { $0.isCombo ? .comboStand : .cStand } ?? .none
        })) {
            Text("None").tag("")
            ForEach(model.catalog.stands) { Text($0.name).tag($0.id) }
        }
        if let stand {
            if stand.outOfRange(light.position.y) {
                Label("Head height out of range for \(stand.name)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.assumed)
            }
            LabeledContent("Height range") {
                Text("\(stand.minHeightM.map { num($0) } ?? "unknown") to \(stand.maxHeightM.map { num($0) } ?? "unknown") m").monospacedDigit()
            }
            LabeledContent("Footprint") {
                Text("\(num(stand.footprint)) m\(stand.footprintM == nil ? " assumed" : "")").monospacedDigit()
                    .foregroundStyle(stand.footprintM == nil ? Theme.assumed : .primary)
            }
            if stand.isBoom {
                NumberRow(title: "Boom reach", value: Binding(get: { light.boomArm(stand) }, set: { light.boomArmM = $0 }),
                          unit: "m", range: 0.1...(stand.armLengthM ?? 2))
            }
            LabeledContent("Max load", value: stand.maxLoadKg.map { "\(num($0, 1)) kg" } ?? "unknown")
            let listed = model.catalog.fixtures.first { $0.id == light.fixtureId }?.weightKg
            if let listed {
                LabeledContent("Head weight", value: "\(num(listed, 2)) kg")
            } else {
                NumberRow(title: "Head weight", value: Binding(get: { light.headWeightKg ?? 0 }, set: { light.headWeightKg = $0 > 0 ? $0 : nil }),
                          unit: "kg", range: 0...200, step: 0.1)
                    .help("Not in the catalog. Enter it from the maker's spec sheet to check the stand's load; 0 = unknown.")
            }
            if let warning = stand.overload(listed ?? light.headWeightKg) {
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
            }
            if stand.isBoom {
                Label(RigCheck.counterweight(headKg: listed ?? light.headWeightKg, reachM: light.boomArm(stand)), systemImage: "scalemass")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Confidence") {
                Text((stand.status ?? "assumed").replacingOccurrences(of: "_", with: " ").uppercased())
                    .foregroundStyle(stand.status == "datasheet" ? Color.secondary : Theme.assumed)
                    .help(stand.note ?? "")
            }
            SourceLink(url: stand.sourceUrl)
        }
    }

    /// CCT, plus HSI and G/M tint where the fixture data states them.
    @ViewBuilder private func colour(_ f: FixtureSpec) -> some View {
        if f.hsi == true {
            Picker("Colour mode", selection: Binding(
                get: { light.hsi != nil },
                set: { light.hsi = $0 ? HSIColor(hueDeg: 0, saturation: 1) : nil })) {
                Text("CCT").tag(false)
                Text("HSI").tag(true)
            }
            .pickerStyle(.segmented)
            .help(f.colorSource?.hsi?.url ?? "")
        }
        // the colour the render uses for this light, gels included
        let applied = Photometry.resolve(f, light, model.catalog.modifiers).rgb
        LabeledContent("Light colour") {
            RoundedRectangle(cornerRadius: 4).fill(swatch(applied)).frame(width: 90, height: 18)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.4)))
        }
        .help("On screen, brightness normalised")
        if f.hsi == true, light.hsi != nil {
            NumberRow(title: "Hue", value: Binding(get: { light.hsi?.hueDeg ?? 0 }, set: { light.hsi?.hueDeg = $0 }),
                      unit: "°", range: 0...360, step: 1, digits: 0, reset: 0)
            ramp((0...12).map { Colorimetry.hsi(HSIColor(hueDeg: Double($0) * 30, saturation: 1), white: Colorimetry.rgb(cctK: 6500)).rgb })
            NumberRow(title: "Saturation", value: Binding(get: { (light.hsi?.saturation ?? 0) * 100 }, set: { light.hsi?.saturation = $0 / 100 }),
                      unit: "%", range: 0...100, step: 1, digits: 0, reset: 0)
            NumberRow(title: "Intensity", value: Binding(get: { light.dimmer * 100 }, set: { light.dimmer = $0 / 100 }),
                      unit: "%", range: 0...100, step: 1, digits: 1, reset: 100)
                .help("The same value as Dimmer")
            if showSources {
                Label("Colour and output of HSI are ASSUMED: no per-colour photometry.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.assumed)
            }
        } else {
            cct(f)
            if f.gmTint == true {
                NumberRow(title: "Tint G/M", value: Binding(get: { light.tintGM ?? 0 }, set: { light.tintGM = $0 == 0 ? nil : $0 }),
                          range: -100...100, step: 1, digits: 0, reset: 0)
                    .help("+ green, - magenta. Strength ASSUMED. " + (f.colorSource?.gmTint?.url ?? ""))
                ramp([-100.0, -50, 0, 50, 100].map { Colorimetry.tinted(Colorimetry.rgb(cctK: light.cctK ?? 5600), gm: $0) })
            }
        }
    }

    /// Linear Rec.709 light colour as a screen colour, brightest channel at full.
    private func swatch(_ rgb: SIMD3<Double>) -> Color {
        let c = rgb / max(rgb.max(), 1e-6)
        return Color(.sRGBLinear, red: max(c.x, 0), green: max(c.y, 0), blue: max(c.z, 0))
    }

    /// The colours across a slider's range, low on the left.
    private func ramp(_ stops: [SIMD3<Double>]) -> some View {
        LinearGradient(colors: stops.map(swatch), startPoint: .leading, endPoint: .trailing)
            .frame(height: 8).clipShape(Capsule())
    }

    @ViewBuilder private func cct(_ f: FixtureSpec) -> some View {
        let ends = f.cct ?? []
        let low = ends.first.flatMap { $0 }, high = ends.count > 1 ? ends[1] : nil
        let range = Photometry.cctRange(f)
        let note = "Fixture range: \(low.map { num($0, 0) } ?? "unknown") to \(high.map { num($0, 0) } ?? "unknown") K"
        Toggle("Set CCT", isOn: Binding(
            get: { light.cctK != nil },
            set: { light.cctK = $0 ? min(max(5600, range.lowerBound), range.upperBound) : nil }))
            .help(note + ". Off uses the fixture default.")
        if light.cctK != nil {
            NumberRow(title: "CCT", value: Binding(get: { light.cctK ?? 5600 }, set: { light.cctK = $0 }),
                      unit: "K", range: range, step: 100, digits: 0, reset: min(max(5600, range.lowerBound), range.upperBound))
                .help(note)
            ramp((0...8).map { Colorimetry.rgb(cctK: range.lowerBound + (range.upperBound - range.lowerBound) * Double($0) / 8) })
        }
    }

    @ViewBuilder private func beam(_ resolved: Double) -> some View {
        Toggle("Override beam", isOn: Binding(
            get: { light.beamDegOverride != nil },
            set: { light.beamDegOverride = $0 ? (resolved > 0 ? resolved : 40) : nil }))
        if light.beamDegOverride != nil {
            NumberRow(title: "Beam", value: Binding(get: { light.beamDegOverride ?? 40 }, set: { light.beamDegOverride = $0 }),
                      unit: "°", range: 1...170, step: 1, digits: 1)
        } else {
            LabeledContent("Beam") {
                Text("\(num(resolved, 0))°").monospacedDigit()
            }
            .help("Full angle at 50% intensity")
        }
    }

    private func panelSize(_ f: FixtureSpec) -> some View {
        let size = (f.sizeMm ?? []).prefix(2).compactMap { $0 }
        return LabeledContent("Panel size") {
            if size.count == 2 {
                Text("\(num(size[0], 0)) × \(num(size[1], 0)) mm").monospacedDigit()
            } else {
                Text("300 × 300 mm assumed").foregroundStyle(Theme.assumed)
            }
        }
    }
}

// The next two sections hold nothing that is dragged (but for the candela field, which reads the live value
// itself). Their inputs never change during a drag and they read `panelDocument`, so SwiftUI skips them.
private struct LightIdentity: View {
    let model: AppModel
    let id: UUID

    var body: some View {
        if let held = model.panelDocument.lights.first(where: { $0.id == id }) { section(held) }
    }

    @ViewBuilder private func section(_ held: LightInstance) -> some View {
        let fixture = model.fixture(held.fixtureId)
        let resolved = fixture.map { Photometry.resolve($0, held, model.catalog.modifiers) }
        let basis = resolved?.basis ?? .missing

        TapeSection("Light") {
            HStack(spacing: 8) {
                SpikeMark(color: Theme.spike(held.id), size: 18)
                Text(held.name.uppercased()).font(Theme.label(24)).lineLimit(1)
            }
            TextField("Name", text: Binding(get: { held.name }, set: { v in model.updateLight(id) { $0.name = v } })).textFieldStyle(.roundedBorder)
            LabeledContent("Fixture") {
                Text(fixture.map { "\($0.brand) \($0.model)" } ?? "Not in catalog: \(held.fixtureId)")
            }
            LabeledContent("Swap fixture") {
                SearchDropDown(title: "Choose…", prompt: "Search \(model.catalog.listed.count) fixtures", selected: held.fixtureId,
                               items: { model.catalog.listed.map { DropItem(id: $0.id, group: $0.brand, name: $0.model, detail: $0.kind) } }) { id in
                    if let f = model.fixture(id) { model.swapFixture(f) }
                }
                .help("Another fixture here: position, aim, name and dimmer stay")
            }
            if let note = model.swapNote, note.light == held.id {
                Label("Removed, does not fit: \(note.dropped.joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.assumed)
            }
            LabeledContent("Photometry") { Badge(basis: basis) }
            if let row = resolved?.row, held.iesText == nil {
                Text("Datasheet row \(row)").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let resolved {
                LabeledContent("Intensity") {
                    Text("\(num(resolved.candela, 0)) \(Text("cd").foregroundStyle(.secondary))").monospacedDigit()
                }
                .help(resolved.steps.isEmpty ? basis.explanation : resolved.steps.joined(separator: "\n"))
            }
            if let fixture {
                if held.candelaOverride != nil || isMissing(fixture, held) { assumedCandela }
                SourceRows(url: fixture.sourceUrl, accessed: fixture.accessed, confidence: fixture.confidence)
            }
            iesRows(held)
        }
    }

    /// IES LM-63 photometric web: replaces the fixture's beam shape and peak with the file's own.
    @ViewBuilder private func iesRows(_ held: LightInstance) -> some View {
        let profile = held.iesText.flatMap { IESCache.profile($0, name: held.iesName ?? "IES") }
        LabeledContent("IES file") {
            HStack {
                Button(profile == nil ? "Load..." : "Replace...") { pickIES() }
                if held.iesText != nil { Button("Remove") { model.updateLight(id) { $0.iesName = nil; $0.iesText = nil } } }
            }
        }
        .help("IES LM-63 (types A, B, C). The file's candela table gives the beam shape and the peak; fixture modifiers do not change it.")
        if let p = profile {
            Text("\(p.name): peak \(num(Double(p.peakCd), 0)) cd, beam \(num(Double(p.beamDeg), 0))°, field \(num(Double(p.fieldDeg), 0))°, \(p.axisymmetric ? "rotationally symmetric" : "asymmetric: C0 is the fixture's right as seen from behind"). Values are the file maker's, not checked here.")
                .font(.caption).foregroundStyle(.secondary)
        } else if held.iesText != nil {
            Text("This IES file could not be read; the fixture's own beam is used.").font(.caption).foregroundStyle(Theme.assumed)
        }
    }

    private func pickIES() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ies") ?? .plainText]
        panel.message = "Choose an IES (LM-63) photometric file"
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .isoLatin1) else { return }
        model.updateLight(id) { $0.iesName = url.deletingPathExtension().lastPathComponent; $0.iesText = text }
    }

    private func isMissing(_ f: FixtureSpec, _ light: LightInstance) -> Bool {
        var plain = light
        plain.candelaOverride = nil
        return Photometry.resolve(f, plain, model.catalog.modifiers).basis == .missing
    }

    private var assumedCandela: some View {
        LabeledContent("Assumed candela") {
            HStack(spacing: 4) {
                CandelaField(model: model, id: id)
                Text("cd").foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(Theme.assumed)
        .help("Your own value. Always labelled ASSUMED.")
    }
}

private struct CandelaField: View {
    let model: AppModel
    let id: UUID

    var body: some View {
        let value = model.document.lights.first { $0.id == id }?.candelaOverride ?? 0
        // 0 means none. The step grows with the value so both 50 cd and 500 000 cd are reachable.
        ScrubField(title: "Assumed candela",
                   value: Binding(get: { value }, set: { v in model.updateLight(id) { $0.candelaOverride = v > 0 ? v : nil } }),
                   range: 0...100_000_000, step: max(10, value * 0.02), digits: 0)
    }
}

private struct LightModifiers: View {
    let model: AppModel
    let id: UUID

    var body: some View {
        if let held = model.panelDocument.lights.first(where: { $0.id == id }), let f = model.fixture(held.fixtureId) {
            modifierSection(held, f, Photometry.resolve(f, held, model.catalog.modifiers).steps)
        }
    }

    /// Only what fits this mount and can be simulated is offered; the rest is in the catalog, marked.
    private func modifierSection(_ held: LightInstance, _ f: FixtureSpec, _ steps: [String]) -> some View {
        let on = (held.modifierIds ?? []) + (held.gelIds ?? [])
        let offered = model.catalog.modifiers.filter {
            guard $0.isForLight, $0.fits(f), !on.contains($0.id) else { return false }
            if case .notSimulated = $0.support(f) { return false }
            return true
        }
        return TapeSection("Modifiers and gels") {
            ForEach(on, id: \.self) { id in
                let m = model.catalog.modifier(id)
                HStack {
                    Text(m?.name ?? id).lineLimit(1).help(m?.note ?? "")
                    Spacer()
                    if let m { ConfidenceBadge(modifier: m) } else { Text("MISSING").foregroundStyle(Theme.missing) }
                    Button {
                        model.updateLight(held.id) { light in
                            light.modifierIds?.removeAll { $0 == id }
                            light.gelIds?.removeAll { $0 == id }
                            if light.modifierIds?.isEmpty == true { light.modifierIds = nil }
                            if light.gelIds?.isEmpty == true { light.gelIds = nil }
                        }
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(m?.name ?? id)")
                }
            }
            if on.contains(where: { model.catalog.modifier($0)?.isBarnDoors == true }) {
                ForEach(Array(["Top door", "Bottom door", "Left door", "Right door"].enumerated()), id: \.offset) { i, title in
                    NumberRow(title: title, value: Binding(get: { (model.document.lights.first { $0.id == held.id } ?? held).doorAngles[i] },
                                                           set: { v in model.updateLight(held.id) { l in var d = l.doorAngles; d[i] = v; l.barnDoors = d } }),
                              unit: "°", range: -45...90, step: 5, digits: 0, reset: 30)
                        .help("Opening from the beam axis: 0 is parallel to it, below 0 closes in")
                }
            }
            ForEach(steps, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            LabeledContent("Add") {
                SearchDropDown(title: "\(offered.count) fit", prompt: "Search modifiers and gels", selected: "",
                               items: { offered.map {
                                   DropItem(id: $0.id, group: $0.type.capitalized, name: $0.name, detail: $0.confidenceLabel)
                               } }) { id in
                    if let m = model.catalog.modifier(id) { model.toggleModifier(m) }
                }
            }
        }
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
        .task(id: doc.colour?.lutPath) { model.syncLUT() }
    }

    private func pickLUT() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        panel.message = "Choose a .cube LUT (1D or 3D, up to 65 points)"
        if panel.runModal() == .OK, let url = panel.url { model.loadLUT(url) }
    }
}
