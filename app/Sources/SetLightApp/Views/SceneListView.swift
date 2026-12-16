import SetLightCore
import SetLightRender
import SwiftUI

/// Every space-separated term must appear somewhere in the text.
func matches(_ query: String, _ text: String) -> Bool {
    query.split(separator: " ").allSatisfy { text.localizedStandardContains($0) }
}

struct SceneListView: View {
    @Bindable var model: AppModel

    var body: some View {
        VSplitView {
            List(selection: $model.selection) {
                ShotSection(model: model)
                TapeSection("Scene") {
                    row(.camera, "video")
                    ForEach(model.panelDocument.cast.map(\.0), id: \.self) { row($0, "figure.stand") }
                    Menu("Add Character") {
                        Button("Mannequin") { model.addCharacter("") }
                        ForEach(model.catalog.people, id: \.[0].id) { outfits in
                            Button(outfits[0].outfit == nil ? outfits[0].name : outfits[0].person) { model.addCharacter(outfits[0].id) }
                        }
                        Divider()
                        Button("Two people talking, standing") { model.arrangeConversation(seated: false) }
                        Button("Two people talking, seated") { model.arrangeConversation(seated: true) }
                    }
                    row(.room, "square.split.bottomrightquarter")
                }
                TapeSection("Scene preset") {
                    Menu(model.scenePreset?.name ?? "Choose scene") {
                        ForEach(model.catalog.scenes) { p in Button(p.name) { model.applyScene(p) } }
                    }
                    .help("Replaces location, cast, camera and lights (designed preset, not measured). Can be undone")
                    if let p = model.scenePreset {
                        Menu(p.setups.first { $0.id == model.panelDocument.setup }?.name ?? "Choose lighting setup") {
                            ForEach(p.setups) { s in Button(s.name) { model.applySetup(s) }.help(s.note) }
                        }
                        .help("Replaces only lights, grip, window light, ISO and T-stop")
                    }
                }
                TapeSection("Location") {
                    Menu(model.catalog.locations.first { $0.id == model.panelDocument.location }?.name ?? "Choose preset") {
                        ForEach(model.catalog.locations) { preset in
                            Button(preset.name) { model.applyLocation(preset) }
                        }
                        Divider()
                        Button("New Location…") { model.showNewLocation = true }
                        let mine = model.catalog.locations.filter { $0.id.hasPrefix("user-") }
                        if !mine.isEmpty {
                            Menu("Delete Saved Location") {
                                ForEach(mine) { preset in Button(preset.name, role: .destructive) { model.deleteLocation(preset.id) } }
                            }
                        }
                    }
                    .help("Replaces the room and furniture; character stays; camera and lights are kept inside the walls")
                }
                TapeSection("Props") {
                    ForEach((model.panelDocument.props ?? []).filter { !$0.isGear }) { prop in
                        row(.prop(prop.id), "chair")
                    }
                    ForEach(Array(model.importing.enumerated()), id: \.offset) { Text("\($0.element) · Loading…").foregroundStyle(.secondary) }
                    Menu("Add Prop") {
                        ForEach(model.catalog.propIds.filter { !$0.hasPrefix(GearItem.prefix) }, id: \.self) { id in
                            Button(model.catalog.propName(id)) { model.addProp(id) }
                        }
                    }
                    .help("Inserts at the room centre")
                }
                TapeSection("Grip") {
                    let gear = (model.panelDocument.props ?? []).filter(\.isGear)
                    if (model.panelDocument.grip ?? []).isEmpty && gear.isEmpty {
                        Text("Frames, flags, boards and gear: Modifiers catalog").foregroundStyle(.secondary)
                    }
                    ForEach(model.panelDocument.grip ?? []) { g in
                        row(.grip(g.id), "rectangle.portrait")
                    }
                    ForEach(gear) { row(.prop($0.id), "shippingbox") }
                    if model.panelDocument.shadowOverflow(model.catalog) > 0 {
                        Label("\(model.panelDocument.shadowOverflow(model.catalog)) emitters without shadows (8 max)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.assumed)
                    }
                }
                Section {
                    if model.panelDocument.lights.isEmpty {
                        Text("Add from the catalog below").foregroundStyle(.secondary)
                    }
                    ForEach(model.panelDocument.lights) { light in
                        row(.light(light.id), "lightbulb")
                    }
                } header: {
                    HStack {
                        TapeLabel("Lights")
                        Spacer()
                        Text("\(model.panelDocument.lights.count)").font(Theme.label(12)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .animation(.easeOut(duration: 0.15), value: [model.panelDocument.lights.count, model.panelDocument.shotCount])
            .contextMenu(forSelectionType: Selection.self) { items in
                if let item = items.first {
                    Button("Rename") { model.renaming = item }
                    switch item {
                    case .light, .prop, .grip, .character, .person:
                        Button("Duplicate") { model.selection = item; model.duplicateSelected() }
                        Button("Delete") { model.selection = item; model.deleteSelected() }
                    default: EmptyView()
                    }
                    Button("Frame") { model.selection = item; model.frameSelected() }
                }
            } primaryAction: { model.renaming = $0.first }
            .frame(minHeight: 140, idealHeight: 260)

            CatalogPane(model: model)
                .frame(minHeight: 200, idealHeight: 600, maxHeight: .infinity)
        }
    }

    private func row(_ item: Selection, _ icon: String) -> some View {
        OutlinerRow(model: model, item: item, icon: icon).tag(item)
    }
}

/// The shots of this set. Click to switch; drag or use the menu to reorder.
private struct ShotSection: View {
    let model: AppModel
    @State private var renaming: Int?
    @State private var draft = ""
    @FocusState private var editing: Bool

    var body: some View {
        let document = model.panelDocument
        TapeSection("Shots") {
            ForEach(0..<document.shotCount, id: \.self) { i in row(i, document) }
                .onMove { from, to in
                    guard let i = from.first else { return }
                    model.editShots { $0.moveShot(from: i, to: to > i ? to - 1 : to) }
                }
            Button("Duplicate Shot") { model.editShots { $0.duplicateShot() } }
                .help("Adds a copy of the current shot: its camera, lights, grip and cast positions. The set is shared")
            Button("Export Shots…") { model.exportShots() }.disabled(model.device == nil)
        }
    }

    @ViewBuilder private func row(_ i: Int, _ document: SceneDocument) -> some View {
        let active = i == document.activeShot
        HStack {
            Image(systemName: active ? "largecircle.fill.circle" : "circle").frame(width: 18).accessibilityHidden(true)
            if renaming == i {
                TextField("Name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onAppear { editing = true }
                    .onSubmit(commit)
                    .onExitCommand { renaming = nil }
                    .onChange(of: editing) { if !editing { commit() } }
            } else {
                Button { model.editShots { $0.selectShot(i) } } label: {
                    Text(document.shotName(i)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .help(active ? document.slate?.notes ?? "Notes: camera inspector, slate" : "Switch to this shot")
        .contextMenu {
            Button("Rename") { (draft, renaming) = (document.shotName(i), i) }
            Button("Duplicate") { model.editShots { $0.selectShot(i); $0.duplicateShot() } }
            Button("Move Up") { model.editShots { $0.moveShot(from: i, to: i - 1) } }.disabled(i == 0)
            Button("Move Down") { model.editShots { $0.moveShot(from: i, to: i + 1) } }.disabled(i == document.shotCount - 1)
            Divider()
            Button("Delete", role: .destructive) { model.editShots { $0.removeShot(i) } }.disabled(document.shotCount == 1)
        }
    }

    private func commit() {
        guard let i = renaming else { return }   // cancelled or already committed
        renaming = nil
        if draft != model.document.shotName(i) { model.editShots { $0.renameShot(i, to: draft) } }
    }
}

private struct OutlinerRow: View {
    let model: AppModel
    let item: Selection
    let icon: String
    @State private var draft = ""
    @FocusState private var editing: Bool

    private func loading(_ p: PropInstance) -> String {
        _ = model.modelsLoaded
        return ImportedModel.path(p.asset).map(ImportedModel.isLoading) == true ? " · Loading…" : ""
    }

    /// An unnamed prop shows its model name.
    private var title: String {
        if case .prop(let id) = item, model.panelDocument.names?[item.key] == nil, let p = model.panelDocument.prop(id) {
            return model.catalog.propName(p.asset) + loading(p)
        }
        if case .grip(let id) = item, model.panelDocument.names?[item.key] == nil, let g = model.panelDocument.gripItem(id) {
            return model.catalog.gripName(g)
        }
        return model.panelDocument.name(of: item)
    }

    var body: some View {
        let hidden = model.panelDocument.isHidden(item)
        HStack {
            if case .light(let id) = item {
                SpikeMark(color: Theme.spike(id)).frame(width: 18)
            } else {
                Image(systemName: icon).frame(width: 18)
            }
            if model.renaming == item {
                TextField("Name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onAppear { draft = title; editing = true }
                    .onSubmit(commit)
                    .onExitCommand { model.renaming = nil }
                    .onChange(of: editing) { if !editing { commit() } }
            } else {
                Text(title).foregroundStyle(hidden ? .secondary : .primary).lineLimit(1)
            }
            Spacer()
            if case .light(let id) = item, let light = model.panelDocument.lights.first(where: { $0.id == id }) {
                let basis = model.fixture(light.fixtureId).map { Photometry.resolve($0, light, model.catalog.modifiers).basis } ?? .missing
                Text("\(num(light.position.y)) m").foregroundStyle(.secondary).monospacedDigit()
                if case .datasheet = basis {} else { Badge(basis: basis) }
            }
            Button { model.toggleHidden(item) } label: {
                Image(systemName: hidden ? "eye.slash" : "eye").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(hidden ? "Show" : "Hide")
            .accessibilityLabel("\(hidden ? "Show" : "Hide") \(title)")
        }
    }

    private func commit() {
        guard model.renaming == item else { return }   // cancelled or already committed
        model.rename(item, to: draft)
        model.renaming = nil
    }
}

/// Fixtures, modifiers, or people and props.
private struct CatalogPane: View {
    let model: AppModel
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Catalog", selection: $tab) {
                Text("Fixtures").tag(0)
                Text("Modifiers").tag(1)
                Text("People, props").tag(2)
            }
            .pickerStyle(.segmented).labelsHidden().padding([.horizontal, .top], 8)
            switch tab {
            case 1: ModifierCatalogView(model: model)
            case 2: PeoplePropsView(model: model)
            default: FixtureCatalogView(model: model)
            }
        }
        .background(Theme.ground)
        .onChange(of: model.searchFocusRequest) { tab = 0 }
    }
}

/// Characters and furniture: drag onto the third eye, double-click or Add.
struct PeoplePropsView: View {
    let model: AppModel
    @State private var picked: String?
    @State private var query = ""

    private static let categories = ["Furniture", "Seating", "Tables", "Storage", "Practicals", "Appliances", "Vehicles", "Street",
                                     "Workshop", "Other", "Built-in box", "Not downloaded (box)"]

    var body: some View {
        let ids = (model.catalog.propIds + model.catalog.scans.map(\.id)).filter { !$0.hasPrefix(GearItem.prefix) && matches(query, "\(model.catalog.propName($0)) \(model.catalog.propCategory($0))") }
        let grouped = Dictionary(grouping: ids) { model.catalog.propCategory($0) }
        VStack(spacing: 0) {
            TextField("Search people and props", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding([.horizontal, .top], 8)
                .onExitCommand { query = "" }
            List(selection: $picked) {
                Section("Character") {
                    if matches(query, "Mannequin") { Label("Mannequin", systemImage: "figure.stand").modifier(Draggable(payload: "char:")) }
                }
                let people = model.catalog.people.filter { matches(query, "\($0[0].name) \($0[0].person) \($0[0].group)") }
                ForEach(["Custom", "Adults", "Professions", "Children"], id: \.self) { group in
                    let shown = people.filter { $0[0].group == group }
                    if !shown.isEmpty {
                        Section("Characters: \(group)") {
                            ForEach(shown, id: \.[0].id) { outfits in
                                let a = outfits[0]
                                let name = a.outfit == nil ? a.name : a.person
                                row("char:\(a.id)", outfits.count > 1 ? "\(name) (\(outfits.count) outfits)" : name) {
                                    var m = Mannequin()
                                    m.characterId = a.id
                                    return SceneMeshes.characterItems(m, model.catalog)
                                }
                            }
                        }
                    }
                }
                // sections of a List are lazy, so only rows scrolled into view render a thumbnail
                ForEach(Self.categories + grouped.keys.filter { !Self.categories.contains($0) }.sorted(), id: \.self) { category in
                    if let items = grouped[category] {
                        Section(category) {
                            ForEach(items, id: \.self) { id in
                                row("prop:\(id)", model.catalog.propName(id)) { SceneMeshes.build(prop: PropInstance(asset: id, position: .zero), model.catalog) }
                            }
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                Button("Add to Scene") { add(ids.first) }
            } primaryAction: { add($0.first) }
            .scrollContentBackground(.hidden)
            .onKeyPress(.return) { add(picked); return .handled }
            HStack {
                Button("Add", systemImage: "plus") { add(picked) }.disabled(picked == nil)
                Text("Drag onto the set").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            .controlSize(.small).padding(8)
        }
    }

    private struct Draggable: ViewModifier {
        let payload: String
        func body(content: Content) -> some View {
            content.lineLimit(1).tag(payload).itemProvider { NSItemProvider(object: payload as NSString) }
        }
    }

    private func row(_ payload: String, _ name: String, items: @escaping @MainActor () -> [DrawItem]) -> some View {
        HStack(spacing: 8) {
            FoamPocket { CatalogThumbnail(key: payload, azimuthDeg: 25, model: model, items: items) }
            Text(name)
        }
        .modifier(Draggable(payload: payload))
    }

    private func add(_ payload: String?) {
        guard let payload else { return }
        if payload.hasPrefix("char:") { model.addCharacter(String(payload.dropFirst(5))) }
        else { model.addProp(String(payload.dropFirst(5))) }
    }
}

struct FixtureCatalogView: View {
    let model: AppModel
    @State private var query = FixtureQuery()
    @State private var picked: String?
    /// Groups the user opened; while searching or filtering, the ones they closed.
    @State private var toggled: Set<String> = []
    @FocusState private var searching: Bool

    var body: some View {
        let fixtures = model.catalog.listed
        let groups = query.groups(fixtures)
        let shown = groups.reduce(0) { $0 + $1.fixtures.count }
        VStack(spacing: 0) {
            HStack {
                TapeLabel("Catalog")
                Spacer()
                Text(query.isFiltering ? "\(shown) of \(fixtures.count) fixtures" : "\(fixtures.count) fixtures")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding([.horizontal, .top], 8)
            TextField("Search fixtures", text: $query.text)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .padding([.horizontal, .top], 8)
                .onSubmit { if let first = groups.first?.fixtures.first { model.addLight(first) } }
                .onExitCommand { query.text = "" }
            filters
            List(selection: $picked) {
                ForEach(groups, id: \.title) { title, items in
                    DisclosureGroup(isExpanded: Binding(
                        get: { query.isFiltering != toggled.contains(title) },
                        set: { if $0 != query.isFiltering { toggled.insert(title) } else { toggled.remove(title) } }
                    )) {
                        ForEach(items) { f in
                            row(f).tag(f.id).itemProvider { NSItemProvider(object: f.id as NSString) }
                        }
                    } label: {
                        Text("\(title.uppercased())  \(Text("\(items.count)").foregroundStyle(.secondary))")
                            .font(Theme.label(13)).tracking(Theme.labelTracking).monospacedDigit()
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                Button("Add to Scene") { add(ids.first) }
            } primaryAction: { ids in
                add(ids.first)
            }
            .scrollContentBackground(.hidden)
            .onKeyPress(.return) {
                add(picked)
                return .handled
            }
            .overlay {
                if groups.isEmpty {
                    ContentUnavailableView {
                        Label("No Fixtures", systemImage: "magnifyingglass")
                    } description: {
                        Text("Nothing matches the search and filters.")
                    } actions: {
                        Button("Clear") { clear() }
                    }
                }
            }
            HStack {
                Button("Add Light", systemImage: "plus") { add(picked) }.disabled(picked == nil)
                Text(picked.flatMap { model.fixture($0)?.model } ?? "Select a fixture above")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
            }
            .help(picked == nil ? "Select a fixture in the list, or double-click one to add it" : "Add the selected fixture")
            .controlSize(.small)
            .padding(8)
        }
        .background(Theme.ground)
        .onChange(of: model.searchFocusRequest) { searching = true }
        .onChange(of: query) { picked = nil }
        .onChange(of: query.grouping) { toggled = [] }
        .onChange(of: query.isFiltering) { toggled = [] }
    }

    private var filters: some View {
        let brands = Set(model.catalog.listed.map(\.brand)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let used = Set(model.catalog.listed.map { FixtureCategory(kind: $0.kind) })
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Picker("Type filter", selection: $query.category) {
                    Text("All types").tag(FixtureCategory?.none)
                    ForEach(FixtureCategory.allCases.filter(used.contains), id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                .labelsHidden()
                Picker("Brand filter", selection: $query.brand) {
                    Text("All brands").tag(String?.none)
                    ForEach(brands, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .labelsHidden()
            }
            HStack {
                Picker("Group", selection: $query.grouping) {
                    ForEach(FixtureQuery.Grouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                Picker("Sort", selection: $query.sort) {
                    ForEach(FixtureQuery.Sort.allCases, id: \.self) { Text("Sort: \($0.rawValue)").tag($0) }
                }
                .labelsHidden()
            }
            Toggle(isOn: $query.onlyPhotometry) { Text("Has photometry").fixedSize() }.toggleStyle(.checkbox)
        }
        .controlSize(.small)
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func clear() {
        var next = FixtureQuery()
        (next.sort, next.grouping) = (query.sort, query.grouping)
        query = next
    }

    private func add(_ id: String?) {
        if let id, let f = model.fixture(id) { model.addLight(f) }
    }

    private func row(_ f: FixtureSpec) -> some View {
        let assumed = FixtureShape.size(f).assumed
        return HStack(spacing: 8) {
            FoamPocket { FixtureThumbnail(fixture: f, model: model) }
            VStack(alignment: .leading, spacing: 3) {
                Text(f.model).lineLimit(1).truncationMode(.middle)
                CCTRangeBar(range: f.cct).frame(width: 64)
            }
            Spacer()
            if (f.photometry ?? []).isEmpty {
                Badge(basis: .missing)
            } else if query.sort == .output {
                Text(FixtureQuery.lux(f).map { "\(num($0, 0)) lx" } ?? "unknown").foregroundStyle(.secondary).monospacedDigit()
                    .help("Datasheet, at 1 m")
            } else if let w = f.watts {
                Text("\(num(w, 0)) W").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .help("\(f.brand) \(f.model) · \(f.kind) · confidence \(f.confidence ?? "unknown")"
              + (assumed.isEmpty ? "" : " · 3D \(assumed.joined(separator: ", ")) assumed"))
    }
}
