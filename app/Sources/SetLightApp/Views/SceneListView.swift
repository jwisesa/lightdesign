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
                    Label("Camera", systemImage: "video").tag(Selection.camera)
                    Label("Character", systemImage: "figure.stand").tag(Selection.character)
                    Label("Room", systemImage: "square.split.bottomrightquarter").tag(Selection.room)
                }
                Section("Lights") {
                    if model.document.lights.isEmpty {
                        Text("Add from the catalog below").foregroundStyle(.secondary)
                    }
                    ForEach(model.document.lights) { light in
                        LightRow(light: light, fixture: model.fixture(light.fixtureId))
                            .tag(Selection.light(light.id))
                            .contextMenu {
                                Button("Delete") {
                                    model.selection = .light(light.id)
                                    model.deleteSelectedLight()
                                }
                            }
                    }
                }
            }
            .frame(minHeight: 140, idealHeight: 260)

            FixtureCatalogView(model: model)
                .frame(minHeight: 200, idealHeight: 600, maxHeight: .infinity)
        }
    }
}

private struct LightRow: View {
    let light: LightInstance
    let fixture: FixtureSpec?

    var body: some View {
        let basis = fixture.map { Photometry.resolve($0, light).basis } ?? .missing
        HStack {
            Label(light.name, systemImage: "lightbulb")
            Spacer()
            if case .datasheet = basis {} else { Badge(basis: basis) }
        }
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
                        ForEach(items) { row($0).tag($0.id) }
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
        HStack {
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
        .help("\(f.brand) \(f.model) · \(f.kind) · confidence \(f.confidence ?? "unknown")")
    }
}
