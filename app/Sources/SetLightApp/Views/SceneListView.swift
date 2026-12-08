import SetLightCore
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
                Section("Scene") {
                    row(.camera, "video")
                    row(.character, "figure.stand")
                    row(.room, "square.split.bottomrightquarter")
                }
                Section("Lights") {
                    if model.document.lights.isEmpty {
                        Text("Add from the catalog below").foregroundStyle(.secondary)
                    }
                    ForEach(model.document.lights) { light in
                        row(.light(light.id), "lightbulb")
                    }
                }
            }
            .contextMenu(forSelectionType: Selection.self) { items in
                if let item = items.first {
                    Button("Rename") { model.renaming = item }
                    if case .light = item {
                        Button("Duplicate") { model.selection = item; model.duplicateSelected() }
                        Button("Delete") { model.selection = item; model.deleteSelectedLight() }
                    }
                    Button("Frame") { model.selection = item; model.frameSelected() }
                }
            } primaryAction: { model.renaming = $0.first }
            .frame(minHeight: 140, idealHeight: 260)

            FixtureCatalogView(model: model)
                .frame(minHeight: 200, idealHeight: 600, maxHeight: .infinity)
        }
    }

    private func row(_ item: Selection, _ icon: String) -> some View {
        OutlinerRow(model: model, item: item, icon: icon).tag(item)
    }
}

private struct OutlinerRow: View {
    let model: AppModel
    let item: Selection
    let icon: String
    @State private var draft = ""
    @FocusState private var editing: Bool

    var body: some View {
        let hidden = model.document.isHidden(item)
        HStack {
            Image(systemName: icon).frame(width: 18)
            if model.renaming == item {
                TextField("Name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onAppear { draft = model.document.name(of: item); editing = true }
                    .onSubmit(commit)
                    .onExitCommand { model.renaming = nil }
                    .onChange(of: editing) { if !editing { commit() } }
            } else {
                Text(model.document.name(of: item)).foregroundStyle(hidden ? .secondary : .primary).lineLimit(1)
            }
            Spacer()
            if case .light(let id) = item, let light = model.document.lights.first(where: { $0.id == id }) {
                let basis = model.fixture(light.fixtureId).map { Photometry.resolve($0, light).basis } ?? .missing
                if case .datasheet = basis {} else { Badge(basis: basis) }
            }
            Button { model.toggleHidden(item) } label: {
                Image(systemName: hidden ? "eye.slash" : "eye").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(hidden ? "Show" : "Hide")
            .accessibilityLabel("\(hidden ? "Show" : "Hide") \(model.document.name(of: item))")
        }
    }

    private func commit() {
        guard model.renaming == item else { return }   // cancelled or already committed
        model.rename(item, to: draft)
        model.renaming = nil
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
        let fixtures = model.catalog.fixtures
        let groups = query.groups(fixtures)
        let shown = groups.reduce(0) { $0 + $1.fixtures.count }
        VStack(spacing: 0) {
            TextField("Search fixtures", text: $query.text)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .padding([.horizontal, .top], 8)
                .onSubmit { if let first = groups.first?.fixtures.first { model.addLight(first) } }
                .onExitCommand { query.text = "" }
            filters
            Text(query.isFiltering ? "\(shown) of \(fixtures.count) fixtures" : "\(fixtures.count) fixtures")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.bottom, 4)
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
                        Text("\(title)  \(Text("\(items.count)").foregroundStyle(.secondary))").monospacedDigit()
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                Button("Add to Scene") { add(ids.first) }
            } primaryAction: { ids in
                add(ids.first)
            }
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
        .onChange(of: model.searchFocusRequest) { searching = true }
        .onChange(of: query) { picked = nil }
        .onChange(of: query.grouping) { toggled = [] }
        .onChange(of: query.isFiltering) { toggled = [] }
    }

    private var filters: some View {
        let brands = Set(model.catalog.fixtures.map(\.brand)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let used = Set(model.catalog.fixtures.map { FixtureCategory(kind: $0.kind) })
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
        return HStack {
            FixtureThumbnail(fixture: f, model: model)
            Text(f.model).lineLimit(1).truncationMode(.middle)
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
