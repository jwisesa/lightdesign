import SetLightCore
import SwiftUI

/// The one working column: shot and set, what is on the set, and the settings of what is selected.
struct SetColumn: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { ShotMenu(model: model); SetMenu(model: model) }
                .padding(.horizontal, 10).padding(.vertical, 6)
            GeometryReader { geo in
                VSplitView {
                    LayersView(model: model).frame(minHeight: 160, idealHeight: geo.size.height * 0.45, maxHeight: .infinity)
                    VStack(spacing: 0) {
                        InspectorHeader(model: model)
                        InspectorView(model: model)
                    }
                    .frame(minHeight: 220, idealHeight: geo.size.height * 0.55, maxHeight: .infinity)
                }
            }
        }
        .background(Theme.ground)
    }
}

/// The shots of this set: switch, copy, rename, reorder, delete.
private struct ShotMenu: View {
    let model: AppModel
    @State private var renaming = false
    @State private var draft = ""

    var body: some View {
        let d = model.panelDocument, i = d.activeShot
        Menu {
            Picker("Shot", selection: Binding(get: { i }, set: { n in model.editShots { $0.selectShot(n) } })) {
                ForEach(0..<d.shotCount, id: \.self) { Text(d.shotName($0)).tag($0) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Duplicate Shot") { model.editShots { $0.duplicateShot() } }
            Button("Rename Shot…") { (draft, renaming) = (d.shotName(i), true) }
            Button("Move Earlier") { model.editShots { $0.moveShot(from: i, to: i - 1) } }.disabled(i == 0)
            Button("Move Later") { model.editShots { $0.moveShot(from: i, to: i + 1) } }.disabled(i == d.shotCount - 1)
            Button("Delete Shot", role: .destructive) { model.editShots { $0.removeShot(i) } }.disabled(d.shotCount == 1)
            Divider()
            Button("Export Shots…") { model.exportShots() }.disabled(model.device == nil)
        } label: {
            Label(d.shotName(i), systemImage: "film.stack").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(WideMenu())
        .help("Shots. Each has its own camera, lights, grip and cast positions; the set and its locks are shared")
        .alert("Rename Shot", isPresented: $renaming) {
            TextField("Name", text: $draft)
            Button("Rename") { if draft != model.document.shotName(i) { model.editShots { $0.renameShot(i, to: draft) } } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Scene presets, lighting setups and locations: what replaces a lot at once.
private struct SetMenu: View {
    let model: AppModel
    @State private var saving = false
    @State private var name = ""

    var body: some View {
        let d = model.panelDocument, scene = model.scenePreset
        let location = model.catalog.locations.first { $0.id == d.location }?.name
        let current = model.catalog.locations.first { $0.id == d.location && $0.pieces != nil }
        Menu {
            Menu("Scene") { ForEach(model.catalog.scenes) { p in Button(p.name) { model.applyScene(p) } } }
                .help("Replaces location, cast, camera and lights (designed preset, not measured). Can be undone")
            if let scene {
                Menu("Lighting Setup") { ForEach(scene.setups) { s in Button(s.name) { model.applySetup(s) }.help(s.note) } }
                    .help("Replaces only lights, grip, window light, ISO and T-stop")
            }
            Menu("Location") {
                ForEach(model.catalog.locations.filter { $0.pieces == nil }) { preset in Button(preset.name) { model.applyLocation(preset) } }
                Divider()
                Button("New Location…") { model.showNewLocation = true }
                let mine = model.catalog.locations.filter { $0.id.hasPrefix("user-") }
                if !mine.isEmpty {
                    Menu("Delete Saved Location or Set") {
                        ForEach(mine) { preset in Button(preset.name, role: .destructive) { model.deleteLocation(preset.id) } }
                    }
                }
            }
            .help("Replaces the room and furniture; character stays; camera and lights are kept inside the walls")
            Divider()
            Button("Save This Set…") { (name, saving) = (current?.name ?? "", true) }
            let sets = model.catalog.locations.filter { $0.pieces != nil }
            if !sets.isEmpty { Menu("My Sets") { ForEach(sets) { p in Button(p.name) { model.applyLocation(p) } } } }
            Divider()
            Button("Room Settings") { model.selection = .room }
            Button("Two People Talking, Standing") { model.arrangeConversation(seated: false) }
            Button("Two People Talking, Seated") { model.arrangeConversation(seated: true) }
            Divider()
            Button("Import Model…") { model.chooseModel() }
            Button("Add Backdrop…") { model.chooseBackdrop() }
        } label: {
            Label(scene?.name ?? location ?? "Set", systemImage: "house").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(WideMenu())
        .help("Scene presets, lighting setups, locations and your saved sets")
        .alert("Save This Set", isPresented: $saving) {
            TextField("Name", text: $name)
            Button("Save") { model.saveSet(name: name.trimmingCharacters(in: .whitespaces)) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Walls, doors, windows, finishes, furniture, cyc and sky. Lights, camera and people are not saved with it. A set of the same name is replaced.")
        }
    }
}

/// Half the column each: a system menu button keeps to its text.
private struct WideMenu: ViewModifier {
    func body(content: Content) -> some View {
        content.menuStyle(.button).buttonStyle(.plain).labelStyle(.titleAndIcon)
            .padding(.leading, 10).padding(.trailing, 24).frame(maxWidth: .infinity).frame(height: 28)
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary).padding(.trailing, 9).allowsHitTesting(false).accessibilityHidden(true)
            }
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Everything on the set, by kind. Each row can be locked and hidden; dragging one onto the set adds another of the same.
private struct LayersView: View {
    @Bindable var model: AppModel
    @State private var filter = ""
    @AppStorage("closedLayers") private var closedLayers = ""   // titles, one per line

    var body: some View {
        let d = model.panelDocument
        let props = (d.props ?? []).filter { !$0.isGear }, gear = (d.props ?? []).filter(\.isGear)
        let grips = (d.grip ?? []).map { Selection.grip($0.id) } + gear.map { Selection.prop($0.id) }
        VStack(spacing: 0) {
            TextField("Filter layers", text: $filter).textFieldStyle(.roundedBorder).onExitCommand { filter = "" }
                .padding(.horizontal, 10).padding(.bottom, 6)
            List(selection: $model.selection) {
                section("Lights", d.lights.map { .light($0.id) }, .fixtures)
                section("Grip", grips, .grip, warning: overflow(d))
                section("People", d.cast.map(\.0), .people)
                section("Props", props.map { .prop($0.id) }, .props, loading: model.importing)
                section("Camera and room", [.camera, .room] + walls(d), nil)
            }
            .environment(\.defaultMinListRowHeight, 28)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: Selection.self) { items in if let item = items.first { menu(item) } } primaryAction: { model.renaming = $0.first }
        }
    }

    /// A plain room's four are listed while building only.
    private func walls(_ d: SceneDocument) -> [Selection] {
        guard d.room.walls != nil || model.tool == .build, d.room.outdoor == nil, d.room.invisible != true else { return [] }
        return d.room.wallList.map { .wall($0.id) }
    }

    private func closed(_ title: String) -> Binding<Bool> {
        Binding(get: { closedLayers.split(separator: "\n").contains { $0 == title } },
                set: { closedLayers = (closedLayers.split(separator: "\n").map(String.init).filter { $0 != title } + ($0 ? [title] : [])).joined(separator: "\n") })
    }

    private func overflow(_ d: SceneDocument) -> String? {
        let n = d.shadowOverflow(model.catalog)
        return n > 0 ? "\(n) emitters without shadows (8 max)" : nil
    }

    @ViewBuilder private func section(_ title: String, _ all: [Selection], _ shelf: LibraryKind?, warning: String? = nil, loading: [String] = []) -> some View {
        let rows = filter.isEmpty ? all : all.filter { matches(filter, model.layerName($0)) }
        if filter.isEmpty || !rows.isEmpty {
            // headers are plain rows: a List's own section headers waste 40 pt each
            FoldHeader(title: title, closed: closed(title), count: all.count, add: shelf.map { kind in { model.findInLibrary(kind) } })
                .selectionDisabled()
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)).listRowSeparator(.hidden)
            if !closed(title).wrappedValue || !filter.isEmpty {
                ForEach(rows, id: \.self) { item in
                    LayerRow(model: model, item: item).tag(item)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)).listRowSeparator(.hidden)
                        .itemProvider { model.payload(item).map { NSItemProvider(object: $0 as NSString) } }
                }
                ForEach(Array(loading.enumerated()), id: \.offset) { Text("\($0.element) · Loading…").foregroundStyle(.secondary) }
                if let warning { Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.assumed) }
            }
        }
    }

    @ViewBuilder private func menu(_ item: Selection) -> some View {
        let d = model.panelDocument, locked = d.isLocked(item)
        Button(locked ? "Unlock" : "Lock") { model.toggleLocked(item) }
        Button(d.isHidden(item) ? "Show" : "Hide") { model.toggleHidden(item) }
        Button("Frame") { model.selection = item; model.frameSelected() }
        Button("Rename") { model.renaming = item }
        if item != .camera, item != .room {
            Divider()
            if !item.isWall { Button("Duplicate") { model.selection = item; model.duplicateSelected() } }
            Button("Delete") { model.selection = item; model.deleteSelected() }.disabled(locked)
        }
    }
}

extension AppModel {
    /// An unnamed prop or grip shows its model name.
    func layerName(_ s: Selection) -> String {
        let d = panelDocument
        if d.names?[s.key] == nil {
            if case .prop(let id) = s, let p = d.prop(id) {
                _ = modelsLoaded
                return catalog.propName(p.asset) + (ImportedModel.path(p.asset).map(ImportedModel.isLoading) == true ? " · Loading…" : "")
            }
            if case .grip(let id) = s, let g = d.gripItem(id) { return catalog.gripName(g) }
        }
        return d.name(of: s)
    }

    func symbol(_ s: Selection) -> String {
        switch s {
        case .camera: "video"
        case .character, .person: "figure.stand"
        case .room: "square.split.bottomrightquarter"
        case .light: "lightbulb"
        case .grip: "rectangle.portrait"
        case .wall: "square.split.2x1"
        case .prop(let id): panelDocument.prop(id)?.isGear == true ? "shippingbox" : "chair"
        }
    }
}

/// A light's spike mark, or what kind of thing it is.
private struct LayerIcon: View {
    let model: AppModel
    let item: Selection
    var body: some View {
        Group {
            if case .light(let id) = item { SpikeMark(color: Theme.spike(id)) } else { Image(systemName: model.symbol(item)).foregroundStyle(.secondary) }
        }
        .frame(width: 20)
    }
}

/// 24 pt square, so it is not missed.
private struct IconButton: View {
    let title: String
    let symbol: String
    var strong = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).foregroundStyle(strong ? AnyShapeStyle(Theme.tape) : AnyShapeStyle(.secondary)).opacity(strong ? 1 : 0.55)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

/// Lock and eye, the same in the layers and above the settings.
private struct LayerButtons: View {
    let model: AppModel
    let item: Selection
    var body: some View {
        let d = model.panelDocument, locked = d.isLocked(item), hidden = d.isHidden(item)
        HStack(spacing: 0) {
            IconButton(title: locked ? "Unlock (L)" : "Lock: cannot be moved, turned or deleted (L)", symbol: locked ? "lock.fill" : "lock.open", strong: locked) { model.toggleLocked(item) }
            IconButton(title: hidden ? item.isWall ? "Put back in (H)" : "Show (H)" : item.isWall ? "Take out for the shot (H)" : item.isLight ? "Switch off (H)" : "Hide (H)", symbol: hidden ? "eye.slash" : "eye", strong: hidden) { model.toggleHidden(item) }
        }
    }
}

private extension Selection {
    var isLight: Bool { if case .light = self { true } else { false } }
    var isWall: Bool { if case .wall = self { true } else { false } }
}

private struct LayerRow: View {
    let model: AppModel
    let item: Selection
    @State private var draft = ""
    @FocusState private var editing: Bool

    var body: some View {
        let d = model.panelDocument, name = model.layerName(item)
        HStack(spacing: 6) {
            LayerIcon(model: model, item: item)
            if model.renaming == item {
                TextField("Name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onAppear { draft = name; editing = true }
                    .onSubmit(commit)
                    .onExitCommand { model.renaming = nil }
                    .onChange(of: editing) { if !editing { commit() } }
            } else {
                Text(name).foregroundStyle(d.isHidden(item) ? .secondary : .primary).lineLimit(1).truncationMode(.middle).help(name)
            }
            Spacer(minLength: 4)
            if case .light(let id) = item, let light = d.lights.first(where: { $0.id == id }) {
                let basis = model.fixture(light.fixtureId).map { Photometry.resolve($0, light, model.catalog.modifiers).basis } ?? .missing
                if case .datasheet = basis {} else { Badge(basis: basis) }
            }
            LayerButtons(model: model, item: item)
        }
        .frame(height: 28)
    }

    private func commit() {
        guard model.renaming == item else { return }   // cancelled or already committed
        model.rename(item, to: draft)
        model.renaming = nil
    }
}

/// What the settings below belong to, and what can be done with it. Always in the same place.
private struct InspectorHeader: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            if let s = model.selection {
                LayerIcon(model: model, item: s)
                Text(model.layerName(s)).font(.headline).lineLimit(1).truncationMode(.middle).help(model.layerName(s))
                Spacer(minLength: 4)
                if model.panelDocument.isLocked(s) {
                    Button("Unlock") { model.toggleLocked(s) }.controlSize(.small).help("Locked: position and rotation cannot change (L)")
                }
                if s != .camera, s != .room {
                    if !s.isWall { IconButton(title: "Duplicate (⌘D)", symbol: "plus.square.on.square") { model.duplicateSelected() } }
                    if !model.panelDocument.isLocked(s) { IconButton(title: "Delete (⌫)", symbol: "trash") { model.deleteSelected() } }
                }
                LayerButtons(model: model, item: s)
            } else {
                Text("Nothing selected").font(.headline).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.leading, 12).padding(.trailing, 14).frame(height: 36)
        .background(Theme.panel)
        .overlay(alignment: .top) { Theme.edge.frame(height: 1) }
        .overlay(alignment: .bottom) { Theme.edge.frame(height: 1) }
    }
}
