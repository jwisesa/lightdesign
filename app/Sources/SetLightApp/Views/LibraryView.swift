import SetLightCore
import SwiftUI

/// Every space-separated term must appear somewhere in the text.
func matches(_ query: String, _ text: String) -> Bool {
    query.split(separator: " ").allSatisfy { text.localizedStandardContains($0) }
}

/// One tile of the library. `id` is also what a drag carries (see `AppModel.drop`).
struct LibraryItem: Identifiable, Equatable {
    enum Art: Equatable { case fixture(FixtureSpec), onLight(Modifier, FixtureSpec), gel(Color), grip(GripInstance), prop, person, opening(OpeningKind), finish(SurfaceMaterial), plan(Room) }
    var id: String
    var name: String
    var fact: String
    var type: String
    var brand: String?
    var art: Art
    var text = ""                 // searched besides name, type and brand
    var problem: String?          // why it does nothing yet
    var help = ""
    var drags = true              // a gel or a softbox goes on the selected light instead
    var replaces: Bool { if case .plan = art { true } else { false } }   // a whole room
}

/// What a shelf lists; the tiles are rebuilt only when this changes.
struct LibraryQuery: Equatable {
    var kind = LibraryKind.fixtures
    var text = ""
    var type: String?
    var brand: String?
    var sort = FixtureQuery.Sort.name
    var unsimulated = false
    var lightFixture: String?     // the selected light's: modifiers list what fits it
    var saved: String?            // a set saved again under its old name is new too
    var catalogSize = 0           // a new character or location adds tiles

    private static let people = ["Custom", "Adults", "Professions", "Children"]
    private static let props = ["Furniture", "Seating", "Tables", "Storage", "Practicals", "Appliances", "Vehicles", "Street", "Workshop", "Other", "Built-in box", "Not downloaded (box)"]

    /// The whole shelf, before type, brand and (but for fixtures) text.
    private func all(_ c: Catalog) -> [LibraryItem] {
        switch kind {
        case .fixtures:
            var q = FixtureQuery()
            (q.text, q.sort) = (text, sort)
            return q.groups(c.listed).flatMap { type, fixtures in
                fixtures.map { f in
                    let value = sort == .output ? FixtureQuery.lux(f).map { "\(num($0, 0)) lx at 1 m" } : f.watts.map { "\(num($0, 0)) W" }
                    let assumed = FixtureShape.size(f).assumed
                    return LibraryItem(id: f.id, name: f.model, fact: [value, f.brand].compactMap { $0 }.joined(separator: " · "), type: type, brand: f.brand, art: .fixture(f),
                                       help: "\(f.brand) \(f.model) · \(f.kind) · confidence \(f.confidence ?? "unknown")" + (assumed.isEmpty ? "" : " · 3D \(assumed.joined(separator: ", ")) assumed"))
                }
            }
        case .modifiers:
            let light = lightFixture.flatMap { id in c.fixtures.first { $0.id == id } }
            return c.modifiers.filter { m in m.isForLight && light.map(m.fits) ?? true }.map { m in
                var problem: String?
                if let light, case .notSimulated(let why) = m.support(light) { problem = why }
                let stops = m.transmission.flatMap { $0 > 0 && $0 < 1 ? "\(num(log2($0), 1)) stops" : nil }
                let size = m.faceM.map { "\(num($0[0])) × \(num($0[1])) m" }
                return LibraryItem(id: "mod:\(m.id)", name: m.name, fact: stops ?? m.gridDeg.map { "\(num($0, 0))° grid" } ?? size ?? m.brand ?? " ",
                                   type: Self.title(m.type), brand: m.brand, art: Self.art(m, on: light, c), text: m.category, problem: problem,
                                   help: [m.name, problem.map { "not simulated: \($0)" }, m.note].compactMap { $0 }.joined(separator: " · "), drags: false)
            }
        case .grip:
            return c.modifiers.compactMap { m in
                guard m.isGrip, let sample = GripInstance.sample(m) else { return nil }
                var problem: String?
                if case .inert(let why) = m.gripEffect { problem = why }
                return LibraryItem(id: "mod:\(m.id)", name: m.name, fact: "\(num(sample.size.x)) × \(num(sample.size.y)) m", type: Self.title(m.type), brand: m.brand, art: .grip(sample),
                                   text: m.category, problem: problem, help: [m.name, problem.map { "not simulated: \($0)" }, m.note].compactMap { $0 }.joined(separator: " · "))
            } + c.gear.map { g in
                LibraryItem(id: "prop:\(g.asset)", name: g.name, fact: Self.size(g.size), type: "Gear", art: .prop, text: "grip \(g.kind.rawValue)",
                            help: [g.name, g.note].compactMap { $0 }.joined(separator: " · "))
            }
        case .people:
            return [LibraryItem(id: "char:", name: "Mannequin", fact: "Plain figure", type: "Mannequin", art: .person)] + Self.people.flatMap { group in
                c.people.filter { $0[0].group == group }.map { outfits in
                    let a = outfits[0]
                    return LibraryItem(id: "char:\(a.id)", name: a.outfit == nil ? a.name : a.person, fact: outfits.count > 1 ? "\(outfits.count) outfits" : "\(num(a.heightM)) m",
                                       type: group, art: .person, text: a.name)
                }
            }
        case .set:
            return RoomTemplate.all.map { t in
                LibraryItem(id: "room:\(t.id)", name: t.name, fact: t.fact, type: "Start from", art: .plan(Self.room(t)), help: "\(t.name) · sizes ASSUMED · replaces the walls, doors and windows; finishes, furniture and lights stay", drags: false)
            } + c.locations.filter { $0.pieces != nil }.map { p in
                LibraryItem(id: "saved:\(p.id)", name: p.name, fact: "\(num(p.room.boundsSize.x, 1)) × \(num(p.room.boundsSize.y, 1)) m", type: "My sets", art: .plan(p.room),
                            help: "\(p.name) · replaces the walls and furniture; lights, camera and people stay", drags: false)
            } + OpeningKind.all.map { k in
                LibraryItem(id: "open:\(k.id)", name: k.name, fact: "\(num(k.widthM)) × \(num(k.heightM)) m", type: k.door || k.passage ? "Doors" : "Windows", art: .opening(k),
                            help: "\(k.name) · sizes ASSUMED" + (k.sillM > 0 ? " · sill \(num(k.sillM)) m" : "") + (k.door ? " · closed: lets no light in" : k.passage ? " · an open hole through the wall" : ""))
            }
        case .finishes:
            return (c.materials.filter { $0.folder != nil } + c.materials.filter { $0.folder == nil }).map { m in
                LibraryItem(id: "finish:\(m.id)", name: m.name, fact: "Reflects \(num(m.reflectance * 100, 0))%", type: m.folder == nil ? "Paint" : m.use[0].capitalized + "s", art: .finish(m),
                            text: m.use.joined(separator: " "), help: "\(m.name) · for \(m.use.joined(separator: ", ")) · typical reflectance \(num(m.reflectance)) (\(m.basis == "ASSUMED" ? "ASSUMED" : "published table"))")
            }
        case .props:
            let ids = Dictionary(grouping: (c.propIds + c.scans.map(\.id)).filter { !$0.hasPrefix(GearItem.prefix) }, by: c.propCategory)
            return (Self.props + ids.keys.filter { !Self.props.contains($0) }.sorted()).flatMap { type in
                (ids[type] ?? []).map { LibraryItem(id: "prop:\($0)", name: c.propName($0), fact: Self.size(c.propSize($0)), type: type, art: .prop) }
            }
        }
    }

    private static func room(_ t: RoomTemplate) -> Room {
        var r = Room()
        (r.walls, r.windows) = (t.walls, t.openings)
        return r
    }

    private static func size(_ s: SIMD3<Double>) -> String { "\(num(s.x, 1)) × \(num(s.y, 1))\(s.z < 0.05 ? "" : " × \(num(s.z, 1))") m" }   // a picture is flat, not 0 deep

    private static func title(_ type: String) -> String {
        switch type {
        case "softbox": "Softboxes"
        case "gel": "Gels and diffusion"
        case "grip-less accessory": "Scrims"
        case "flag": "Flags and nets"
        case "board": "Boards"
        case "frame": "Frames"
        case "optic": "Optics"
        case "gobo": "Gobos"
        case "fresnel": "Fresnels"
        default: type.capitalized + "s"
        }
    }

    /// Drawn on the selected light, else on the first fixture it fits.
    private static func art(_ m: Modifier, on light: FixtureSpec?, _ c: Catalog) -> LibraryItem.Art {
        if m.type != "gel" { return (light ?? c.listed.first(where: m.fits)).map { .onLight(m, $0) } ?? .gel(.gray) }
        var rgb = SIMD3(repeating: m.transmission.map { 0.25 + 0.65 * $0 } ?? 0.6)   // neutral density and diffusion: how much comes through
        let white = Colorimetry.rgb(cctK: 5600)
        if let shift = m.miredShift, shift != 0 { rgb = Colorimetry.rgb(cctK: min(max(1e6 / (1e6 / 5600 + shift), 1700), 25000)) / white }
        if let tint = m.gelTint { rgb = Colorimetry.tinted(white, gm: tint) / white }
        rgb /= max(rgb.max(), 1)
        return .gel(Color(.sRGBLinear, red: max(rgb.x, 0), green: max(rgb.y, 0), blue: max(rgb.z, 0)))
    }

    struct Shelf: Equatable, Identifiable { var id: String; var items: [LibraryItem] }
    struct Result: Equatable { var shelves: [Shelf] = [], types: [String] = [], brands: [String] = [], total = 0 }

    func result(_ c: Catalog) -> Result {
        let all = all(c).filter { unsimulated || $0.problem == nil }
        var types: [String] = []
        for i in all where types.last != i.type && !types.contains(i.type) { types.append(i.type) }
        if kind == .modifiers { types.sort() }
        let hits = all.filter { i in
            (type == nil || i.type == type) && (brand == nil || i.brand == brand)
                && (kind == .fixtures || text.isEmpty || matches(text, "\(i.name) \(i.type) \(i.brand ?? "") \(i.text)"))
        }
        let by = Dictionary(grouping: hits, by: \.type)
        return Result(shelves: types.compactMap { t in by[t].map { Shelf(id: t, items: $0) } }, types: types,
                      brands: Set(all.compactMap(\.brand)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }, total: hits.count)
    }
}

/// Everything that can be put on the set, as tiles: drag one onto the third eye, double-click it, or press +.
struct LibraryView: View {
    @Bindable var model: AppModel
    @State private var query = LibraryQuery()
    @State private var found = LibraryQuery.Result()
    @State private var picked: String?
    @State private var columns = 1
    @FocusState private var focus: Field?
    private enum Field { case search, tiles }

    nonisolated static let tile = 116.0, gap = 6.0

    /// The query with what it takes from the scene.
    private var current: LibraryQuery {
        var q = query
        q.kind = model.library
        q.lightFixture = q.kind == .modifiers ? model.selectedFixtureId : nil
        q.catalogSize = model.catalog.characters.count + model.catalog.locations.count
        q.saved = model.catalog.locations.last?.id
        return q
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            if [.modifiers, .set, .finishes].contains(model.library) { hint }
            tiles
        }
        .onChange(of: current, initial: true) { old, new in
            if old.kind != new.kind, query.type != nil || query.brand != nil || !query.text.isEmpty { (query.type, query.brand, query.text) = (nil, nil, "") }
            found = new.result(model.catalog)
            if let picked, !found.shelves.contains(where: { $0.items.contains { $0.id == picked } }) { self.picked = nil }
        }
        .onChange(of: model.searchWanted, initial: true) {
            guard model.searchWanted else { return }
            model.searchWanted = false
            Task { focus = .search }   // after the tab has appeared
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            TextField("Search \(found.total) \(model.library == .grip ? "grip items" : model.library == .set ? "rooms, doors and windows" : model.library.rawValue.lowercased())", text: $query.text)
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .search)
                .onSubmit { if let first = found.shelves.first?.items.first { add(first) } }
                .onKeyPress(.downArrow) { focus = .tiles; if picked == nil { step(1) }; return .handled }
                .onExitCommand { if query.text.isEmpty { focus = .tiles } else { query.text = "" } }
                .help("Return adds the first result, down arrow goes to the tiles (A or ⌘F)")
            Picker("Type", selection: $query.type) {
                Text("All types").tag(String?.none)
                ForEach(found.types, id: \.self) { Text($0).tag(Optional($0)) }
            }
            .labelsHidden().frame(maxWidth: 150)
            if !found.brands.isEmpty {
                Picker("Brand", selection: $query.brand) {
                    Text("All brands").tag(String?.none)
                    ForEach(found.brands, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .labelsHidden().frame(maxWidth: 140)
            }
            if model.library == .fixtures {
                Menu {
                    Picker("Sort by", selection: $query.sort) { ForEach(FixtureQuery.Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline)
                } label: { Image(systemName: "arrow.up.arrow.down") }
                    .fixedSize().help("Sort by \(query.sort.rawValue.lowercased())").accessibilityLabel("Sort")
            } else if model.library == .modifiers || model.library == .grip {
                Menu {
                    Toggle("Show what is not simulated yet", isOn: $query.unsimulated)
                } label: { Image(systemName: "line.3.horizontal.decrease") }
                    .fixedSize().help("Filter").accessibilityLabel("Filter")
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    private var hint: some View {
        Text(model.library == .finishes ? finishHint : model.library == .set ? "Double-click a room to start from it, then drag doors and windows onto its walls. Draw your own walls with Build (B)." : model.selectedFixtureId.flatMap(model.fixture).map { "Fits the selected \($0.brand) \($0.model)" } ?? "Select a light first: these go on a light. Frames, flags and boards are under Grip.")
            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.bottom, 6)
    }

    private var finishHint: String {
        if let i = model.selectedWall { return "Drag onto a wall, floor or ceiling. A double-click covers the selected wall, \(model.panelDocument.name(of: .wall(model.panelDocument.room.wallList[i].id)))." }
        return "Drag onto one wall, floor or ceiling. A double-click covers all walls, the whole floor or the ceiling."
    }

    private var tiles: some View {
        let on = Set(model.library == .modifiers ? model.selectedModifiers.map { "mod:\($0)" } : [])
        let single = found.shelves.count == 1
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tile), spacing: Self.gap)], alignment: .leading, spacing: Self.gap) {
                    ForEach(found.shelves) { shelf in
                        Section {
                            ForEach(shelf.items) { item in
                                LibraryTile(item: item, model: model, picked: picked == item.id, on: on.contains(item.id)) { add(item) }
                                    .id(item.id)
                                    .simultaneousGesture(TapGesture().onEnded { (picked, focus) = (item.id, .tiles) })
                                    .contextMenu { Button(item.drags ? "Add to Set" : item.replaces ? "Use This Set" : "Put On / Take Off") { add(item) } }
                            }
                        } header: {
                            if !single {
                                Text("\(shelf.id.uppercased())  \(Text("\(shelf.items.count)").foregroundStyle(.secondary))")
                                    .font(Theme.label(13)).tracking(Theme.labelTracking).padding(.top, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .onGeometryChange(for: Int.self) { max(1, Int(($0.size.width - 24 + Self.gap) / (Self.tile + Self.gap))) } action: { columns = $0 }
            .focusable()
            .focused($focus, equals: .tiles)
            .focusEffectDisabled()
            .onKeyPress(.return) { items.first { $0.id == picked }.map(add); return .handled }
            .onMoveCommand { move in
                let by = switch move { case .left: -1; case .right: 1; case .up: -columns; default: columns }
                step(by)
                if let picked { proxy.scrollTo(picked) }
            }
        }
        .overlay {
            if found.shelves.isEmpty {
                ContentUnavailableView {
                    Label("Nothing Found", systemImage: "magnifyingglass")
                } description: {
                    Text("Nothing in \(model.library.rawValue.lowercased()) matches the search and filters.")
                } actions: {
                    Button("Clear Search") { (query.text, query.type, query.brand) = ("", nil, nil) }
                }
            }
        }
        .id(model.library)   // each shelf starts at its top
    }

    private var items: [LibraryItem] { found.shelves.flatMap(\.items) }

    // ponytail: up and down count tiles, so the last short row of a type shifts the column by a few
    private func step(_ by: Int) {
        let all = items
        guard !all.isEmpty else { return }
        let i = all.firstIndex { $0.id == picked }.map { $0 + by } ?? 0
        picked = all[min(max(i, 0), all.count - 1)].id
    }

    private func add(_ item: LibraryItem) {
        picked = item.id
        model.add(item.id)
    }
}

private struct LibraryTile: View {
    let item: LibraryItem
    let model: AppModel
    let picked: Bool
    let on: Bool
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            FoamPocket { LibraryArt(item: item, model: model) }
                .overlay(alignment: .topTrailing) {
                    if hovering || picked || on {
                        Button(action: add) {
                            Image(systemName: on ? "checkmark" : "plus").font(.system(size: 12, weight: .bold)).frame(width: 24, height: 24)
                                .foregroundStyle(Theme.tapeInk).background(Theme.tape, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain).padding(4)
                        .help(on ? "On the light: click to take it off" : item.drags ? "Add to the set" : item.replaces ? "Use this set" : "Put on the selected light")
                        .accessibilityLabel(on ? "Take off \(item.name)" : "Add \(item.name)")
                    }
                }
            Text(item.name).font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true).foregroundStyle(item.problem == nil ? .primary : .secondary)
            Text(item.problem == nil ? item.fact : "Not simulated").font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 138)
        .background(Color.white.opacity(picked ? 0.12 : hovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(picked ? Theme.tape : .clear) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(TapGesture(count: 2).onEnded(add))
        .modifier(DragOut(payload: item.drags ? item.id : nil))
        .help(item.help.isEmpty ? item.name : item.help)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityAction(.default, add)
    }
}

private struct DragOut: ViewModifier {
    let payload: String?
    func body(content: Content) -> some View {
        if let payload { content.onDrag { NSItemProvider(object: payload as NSString) } } else { content }
    }
}

private struct LibraryArt: View {
    let item: LibraryItem
    let model: AppModel

    var body: some View {
        switch item.art {
        case .opening(let k): OpeningArt(kind: k)
        case .finish(let m): FinishSwatch(material: m)
        case .plan(let r): PlanArt(room: r)
        case .fixture(let f): FixtureThumbnail(fixture: f, model: model)
        case .gel(let color): RoundedRectangle(cornerRadius: 3).fill(color.gradient).frame(maxWidth: .infinity).frame(height: thumbnailSize.height)
        case .grip(let g): CatalogThumbnail(key: item.id, model: model) { SceneMeshes.build(grip: g, model.catalog) }
        case .onLight(let m, let f):
            CatalogThumbnail(key: "\(item.id) \(f.id)", model: model) {
                var l = LightInstance(fixtureId: f.id, name: "", position: .zero, yawDeg: 180)   // facing the thumbnail's camera
                (l.stand, l.modifierIds) = (StandKind.none, [m.id])
                return SceneMeshes.build(light: l, model.catalog).filter { !$0.isGizmo }
            }
        case .prop:
            CatalogThumbnail(key: item.id, azimuthDeg: 25, model: model) { SceneMeshes.build(prop: PropInstance(asset: String(item.id.dropFirst(5)), position: .zero), model.catalog) }
        case .person:
            CatalogThumbnail(key: item.id, azimuthDeg: 25, model: model) {
                var m = Mannequin()
                m.characterId = item.id == "char:" ? nil : String(item.id.dropFirst(5))
                return SceneMeshes.characterItems(m, model.catalog)
            }
        }
    }
}
