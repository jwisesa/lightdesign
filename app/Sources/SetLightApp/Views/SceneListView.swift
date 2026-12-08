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
    @State private var query = ""
    @State private var picked: String?
    @State private var expanded: Set<String> = []
    @FocusState private var searching: Bool

    private var groups: [(brand: String, fixtures: [FixtureSpec])] {
        let hits = model.catalog.fixtures.filter {
            matches(query, "\($0.brand) \($0.line ?? "") \($0.model) \($0.kind)")
        }
        return Dictionary(grouping: hits, by: \.brand)
            .map { ($0.key, $0.value.sorted { $0.model.localizedStandardCompare($1.model) == .orderedAscending }) }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        let groups = groups
        VStack(spacing: 0) {
            TextField("Search \(model.catalog.fixtures.count) fixtures", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .padding(8)
                .onSubmit { if let first = groups.first?.fixtures.first { model.addLight(first) } }
                .onExitCommand { query = "" }
            List(selection: $picked) {
                ForEach(groups, id: \.brand) { brand, fixtures in
                    DisclosureGroup(isExpanded: Binding(
                        get: { !query.isEmpty || expanded.contains(brand) },
                        set: { if $0 { expanded.insert(brand) } else { expanded.remove(brand) } }
                    )) {
                        ForEach(fixtures) { row($0).tag($0.id) }
                    } label: {
                        Text("\(brand)  \(Text("\(fixtures.count)").foregroundStyle(.secondary))").monospacedDigit()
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
                if groups.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query) }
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
            } else if let w = f.watts {
                Text("\(num(w, 0)) W").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .help("\(f.brand) \(f.model) · \(f.kind) · confidence \(f.confidence ?? "unknown")")
    }
}
