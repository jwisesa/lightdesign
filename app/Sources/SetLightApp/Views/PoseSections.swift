import SetLightCore
import SwiftUI

/// Pose, expression, eyes and keys of one character.
struct PoseSections: View {
    let model: AppModel
    let s: Selection
    @State private var saving = false
    @State private var name = ""

    private var who: Mannequin { model.document.who(s) ?? model.document.character }

    private func rows(_ controls: [PoseControl]) -> some View {
        ForEach(controls) { c in
            NumberRow(title: c.name, field: "\(c.group) \(c.name)",
                      value: Binding(get: { model.document.who(s)?[control: c.id] ?? 0 }, set: { v in model.document.updateCharacter(s) { $0[control: c.id] = v } }),
                      unit: c.unit, range: c.range, step: 1, digits: 0, reset: 0, slider: true)
                .help(c.help)
        }
    }

    var body: some View {
        let who = who, asset = who.asset(model.catalog)
        Group {
            pose(who, asset)
            if asset != nil {
                if who.canExpress(model.catalog) { expression(who) } else {
                    TapeSection("Expression") {
                        Text("This model has no face bones, so the face cannot change. For expressions choose a Microsoft Rocketbox person under Model, such as Female Adult 01. Body, head and eyes work here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if who.canMoveEyes(model.catalog) { eyes(who) }
            }
        }
        .disabled(model.document.isLocked(s))
        TapeSection("Animate") { KeyRow(model: model) }
    }

    @ViewBuilder private func pose(_ who: Mannequin, _ asset: CharacterAsset?) -> some View {
        TapeSection("Pose") {
            // a pose the model has no mesh for is not offered
            Picker("Start from", selection: Binding(get: { who.effectivePose(asset) }, set: { model.setPose($0, for: s) })) {
                ForEach(Pose.all.filter { asset == nil ? $0.id != "lean" : asset?.poses[$0.id] != nil }, id: \.id) { Text($0.name).tag($0.id) }
            }
            if who.seatProp != nil {
                Button("Stand up") { model.standUp(s) }
            } else if let seat = model.document.seatOffer(s, model.catalog) {
                Button("Sit on the seat next to them") { model.sit(s, on: seat) }
            }
            if who.canPose(model.catalog) {
                HStack {
                    Toggle("Drag to Pose (P)", isOn: Binding(get: { model.tool == .pose }, set: { _ in model.togglePosing() })).toggleStyle(.button)
                        .help("Shows dots on the hands, feet, head, chest and hips in the third eye")
                    Spacer()
                    Button("Reset Pose") { model.step { model.document.updateCharacter(s) { $0.resetPose() } } }
                        .disabled(who.bend == nil && who.lookYawDeg == nil)
                        .help("Back to the pose it started from. The expression stays")
                }
                NumberRow(title: "Head turn", value: Binding(get: { model.document.who(s)?.lookYawDeg ?? 0 },
                                                              set: { v in model.document.updateCharacter(s) { $0.lookYawDeg = v == 0 ? nil : v } }),
                          unit: "°", range: -Mannequin.maxLookDeg...Mannequin.maxLookDeg, step: 5, digits: 0, reset: 0, slider: true)
                ForEach(PoseControl.groups, id: \.self) { group in
                    let controls = PoseControl.body.filter { $0.group == group }
                    DisclosureGroup {
                        rows(controls)
                    } label: {
                        HStack {
                            Text(group)
                            if controls.contains(where: { who[control: $0.id] != 0 }) { Text("changed").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                HStack {
                    Menu("My Poses") {
                        ForEach(model.poses) { p in Button(p.name) { model.applyPose(p, to: s) } }
                        if !model.poses.isEmpty {
                            Divider()
                            Menu("Delete") { ForEach(model.poses) { p in Button(p.name, role: .destructive) { model.deletePose(p.name) } } }
                        }
                    }
                    .disabled(model.poses.isEmpty)
                    .help(model.poses.isEmpty ? "Poses you save appear here, for any person in any scene" : "Your saved poses")
                    Button("Save Pose…") { (name, saving) = ("", true) }
                }
                Text("Joint limits are ASSUMED by eye. For blocking and eyelines, not finished animation.").font(.caption).foregroundStyle(Theme.assumed)
            } else {
                Text(asset == nil ? "The mannequin is one solid shape: presets only. Choose a person under Model to pose hands, feet and head."
                                  : "This model's files have no skeleton: presets only.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .alert("Save Pose", isPresented: $saving) {
            TextField("Name", text: $name)
            Button("Save") { model.savePose(name.trimmingCharacters(in: .whitespaces)) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Body and head, without the expression. Use it on any person in any scene. A pose of the same name is replaced.")
        }
    }

    private func expression(_ who: Mannequin) -> some View {
        TapeSection("Expression") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(Expression.all, id: \.id) { e in
                    Toggle(isOn: Binding(get: { Expression.id(who.face) == e.id },
                                         set: { _ in model.step { model.document.updateCharacter(s) { $0.setExpression(e.face) } } })) {
                        Text(e.name).frame(maxWidth: .infinity)
                    }
                    .toggleStyle(.button)
                }
            }
            rows(PoseControl.face)
            Text("Expressions are ASSUMED by eye. They read in a medium shot, less so in a tight close-up.").font(.caption).foregroundStyle(Theme.assumed)
        }
    }

    private func eyes(_ who: Mannequin) -> some View {
        TapeSection("Eyes") {
            Picker("Look at", selection: Binding(get: { who.gaze ?? "" }, set: { model.look(s, at: $0.isEmpty ? nil : $0) })) {
                Text("Free").tag("")
                Text("Camera").tag(Selection.camera.key)
                ForEach(model.document.cast.map(\.0).filter { $0 != s }, id: \.self) { Text(model.document.name(of: $0)).tag($0.key) }
            }
            .help("The eyes follow the camera or the person when either moves")
            if who.gaze == nil { rows(PoseControl.eyes) } else {
                if !model.document.gazeInReach(s, model.catalog) {
                    Label("Too far round for the eyes alone.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
                }
                Button("Turn Head There Too") {
                    guard let p = model.document.gazePoint(who.gaze, model.catalog) else { return }
                    model.step { model.document.updateCharacter(s) { $0.turnHead(to: p, model.catalog) } }
                }
                .help("Turns the head once, as far as the neck goes. It does not follow afterwards")
            }
        }
    }
}

/// Key the character where the playhead is. Its own view: the playhead moves every frame while playing.
struct KeyRow: View {
    let model: AppModel

    var body: some View {
        let keyed = model.selection.map { model.document.hasKey($0, at: model.playhead) } ?? false
        HStack {
            Button(keyed ? "Update Key at \(num(model.playhead)) s" : "Add Key at \(num(model.playhead)) s", systemImage: "diamond.fill") { _ = model.recordKey() }
                .help("Keeps position, pose, expression and eyes at the playhead (K)")
            Spacer()
            Button(model.playing ? "Pause" : "Play", systemImage: model.playing ? "pause.fill" : "play.fill") { model.togglePlay() }
                .disabled(model.document.animation == nil)
        }
        if model.unkeyed {
            Label("Changed since the last key. Moving the playhead drops the change.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed)
        }
        Text("Pose, add a key, move the playhead in the timeline, change the pose, add another key. Play eases from one to the next.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

/// In the third eye, while a change is not keyed yet.
struct KeyPrompt: View {
    let model: AppModel

    var body: some View {
        if model.unkeyed {
            HStack(spacing: 8) {
                Text("Not keyed yet").font(.callout)
                Button(model.selection.map { model.document.hasKey($0, at: model.playhead) } == true ? "Update Key (K)" : "Add Key at \(num(model.playhead)) s (K)") { _ = model.recordKey() }
            }
            .controlSize(.small)
            .padding(6)
            .background(Theme.ground.opacity(0.95), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
        }
    }
}

/// What the Pose tool does, or why it cannot.
struct PoseHint: View {
    let model: AppModel

    private var text: String {
        let doc = model.panelDocument
        guard let s = model.selection, let m = doc.who(s) else { return "Click a person to pose." }
        if doc.isLocked(s) { return "\(doc.name(of: s)) is locked. Press L to unlock." }
        if doc.isHidden(s) { return "\(doc.name(of: s)) is hidden. Press H to show." }
        if m.asset(model.catalog) == nil { return "The mannequin cannot be posed. Choose a person under Model in the left column." }
        if !m.canPose(model.catalog) { return "This model has no skeleton: only the pose presets work." }
        return "Drag a round dot to move a hand or foot; the elbow or knee follows. Drag a square to turn the head, chest or hips. Hands move across the view, so orbit to push them forward or back."
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading)
            Button("Done") { model.tool = .move }.help("Back to moving things (P)")
        }
        .controlSize(.small)
        .padding(8)
        .background(Theme.ground.opacity(0.95), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
    }
}
