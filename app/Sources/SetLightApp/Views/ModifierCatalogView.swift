import SetLightCore
import SwiftUI

/// How far to trust a catalog value. Amber is anything not read from a maker's datasheet.
struct ConfidenceBadge: View {
    let modifier: Modifier
    @AppStorage("showSources") private var showSources = false
    var body: some View {
        if showSources {
            Text(modifier.confidenceLabel)
                .font(Theme.label(11)).tracking(0.8)
                .foregroundStyle(modifier.confidence == "datasheet" ? Color.secondary : Theme.assumed)
                .help(modifier.note ?? "Confidence of this catalog entry")
        }
    }
}

/// Frames, flags and boards go on the set; everything else goes on the selected light.
struct ModifierCatalogView: View {
    let model: AppModel
    @State private var query = ""
    @State private var type: String?
    @State private var onlyWorking = true
    @State private var picked: String?
    @AppStorage("showSources") private var showSources = false

    private var fixture: FixtureSpec? { model.selectedLight.flatMap { model.fixture($0.fixtureId) } }

    private func problem(_ m: Modifier) -> String? {
        if m.isGrip { if case .inert(let why) = m.gripEffect { return why }; return nil }
        guard m.isForLight else { return "material only: not yet simulated" }
        guard let fixture else { return nil }
        if case .notSimulated(let why) = m.support(fixture) { return why }
        return nil
    }

    var body: some View {
        let fixture = fixture
        // with a light selected, only what fits it; grips always
        let offered = model.catalog.modifiers.filter { m in
            m.isGrip || fixture == nil || (m.isForLight && m.fits(fixture!))
        }
        let shown = offered.filter {
            (type == nil || $0.type == type) && matches(query, "\($0.brand ?? "") \($0.name) \($0.type) \($0.category)")
                && (!onlyWorking || problem($0) == nil)
        }
        let groups = Dictionary(grouping: shown, by: \.type).sorted { $0.key < $1.key }
        let gear = type == nil ? model.catalog.gear.filter { matches(query, "\($0.name) \($0.kind.rawValue) grip gear") } : []
        VStack(spacing: 0) {
            Text(fixture.map { "Fits \($0.brand) \($0.model), plus grip" } ?? "All. Select a light to see what fits it.")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 8)
            TextField("Search modifiers", text: $query).textFieldStyle(.roundedBorder).padding([.horizontal, .top], 8)
                .onExitCommand { query = "" }
            VStack(alignment: .leading, spacing: 4) {
                Picker("Type filter", selection: $type) {
                    Text("All types").tag(String?.none)
                    ForEach(Set(offered.map(\.type)).sorted(), id: \.self) { Text($0.capitalized).tag(Optional($0)) }
                }
                .labelsHidden()
                Toggle("Simulated only", isOn: $onlyWorking).toggleStyle(.checkbox)
                    .help("Off also lists what the renderer cannot yet simulate")
            }
            .controlSize(.small).padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            List(selection: $picked) {
                ForEach(groups, id: \.key) { title, items in
                    Section("\(title.capitalized)  \(items.count)") {
                        ForEach(items) { m in
                            row(m).tag(m.id).itemProvider { m.isGrip ? NSItemProvider(object: "mod:\(m.id)" as NSString) : nil }
                        }
                    }
                }
                if !gear.isEmpty {
                    Section("Grip gear  \(gear.count)") {
                        ForEach(gear) { g in
                            gearRow(g).tag(g.asset).itemProvider { NSItemProvider(object: "prop:\(g.asset)" as NSString) }
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                Button("Use") { use(ids.first) }
            } primaryAction: { use($0.first) }
            .scrollContentBackground(.hidden)
            .onKeyPress(.return) { use(picked); return .handled }
            .overlay { if shown.isEmpty && gear.isEmpty { ContentUnavailableView("No Modifiers", systemImage: "magnifyingglass") } }
            HStack {
                Button(picked.flatMap(model.catalog.modifier)?.isGrip == false ? "Put On / Off" : "Place", systemImage: "plus") { use(picked) }
                    .disabled(!canUse(picked))
                Text("Drag frames, flags, boards and gear onto the set").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            .controlSize(.small).padding(8)
        }
    }

    private func canUse(_ id: String?) -> Bool {
        if id.flatMap(model.catalog.gearItem) != nil { return true }
        guard let m = id.flatMap(model.catalog.modifier) else { return false }
        return m.isGrip || (fixture != nil && m.isForLight && problem(m) == nil)
    }

    private func use(_ id: String?) {
        if let g = id.flatMap(model.catalog.gearItem) { return model.addProp(g.asset) }
        guard canUse(id), let m = id.flatMap(model.catalog.modifier) else { return }
        if m.isGrip { model.addGrip(m) } else { model.toggleModifier(m) }
    }

    private func gearRow(_ g: GearItem) -> some View {
        HStack(spacing: 6) {
            FoamPocket {
                CatalogThumbnail(key: g.asset, model: model) { SceneMeshes.build(prop: PropInstance(asset: g.asset, position: .zero), model.catalog) }
            }
            Text(g.name).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if showSources {
                Text(g.statusLabel).font(Theme.label(11)).tracking(0.8)
                    .foregroundStyle(g.status == "datasheet" ? Color.secondary : Theme.assumed)
            }
        }
        .help([g.name, g.note].compactMap { $0 }.joined(separator: " · "))
    }

    private func row(_ m: Modifier) -> some View {
        let why = problem(m)
        let on = model.selectedLight.map { (($0.modifierIds ?? []) + ($0.gelIds ?? [])).contains(m.id) } ?? false
        return HStack(spacing: 6) {
            if on { Image(systemName: "checkmark") }
            if m.isGrip, let sample = GripInstance.sample(m) {
                FoamPocket {
                    CatalogThumbnail(key: "mod:\(m.id)", model: model) { SceneMeshes.build(grip: sample, model.catalog) }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name).lineLimit(3).fixedSize(horizontal: false, vertical: true).foregroundStyle(why == nil ? .primary : .secondary)
                if why != nil { Text("Not simulated").font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer()
            ConfidenceBadge(modifier: m)
        }
        .help([m.name, m.category, why, m.note].compactMap { $0 }.joined(separator: " · "))
    }
}
