import Foundation

public enum FixtureCategory: String, CaseIterable, Sendable {
    case cob = "COB / point source", fresnel = "Fresnel", panel = "Panel", mat = "Mat", tube = "Tube"
    case par = "PAR", bulb = "Bulb / practical", other = "Other"

    public init(kind: String) {
        let k = kind.lowercased()
        self = switch true {
        case k.contains("fresnel"): .fresnel
        case k.contains("cob") || k.contains("point"): .cob
        case k.contains("panel"): .panel
        case k.contains("mat") || k.contains("flex"): .mat
        case k.contains("tube"): .tube
        case k == "par" || k.hasPrefix("par ") || k.hasSuffix(" par"): .par
        case k.contains("bulb") || k.contains("practical"): .bulb
        default: .other
        }
    }
}

public struct FixtureQuery: Equatable, Sendable {
    public enum Sort: String, CaseIterable, Sendable { case name = "Name", brand = "Brand", type = "Type", watts = "Wattage", output = "Output at 1 m" }
    public enum Grouping: String, CaseIterable, Sendable { case category = "By type", brand = "By brand" }

    public var text = ""
    public var category: FixtureCategory?
    public var brand: String?
    public var onlyPhotometry = false
    public var sort = Sort.name
    public var grouping = Grouping.category
    public init() {}

    public var isFiltering: Bool { !text.isEmpty || category != nil || brand != nil || onlyPhotometry }

    /// Datasheet lux at 1 m (equal to candela), nil when unknown.
    public static func lux(_ f: FixtureSpec) -> Double? {
        let cd = Photometry.resolve(f, LightInstance(fixtureId: f.id, name: "", position: .zero)).candela
        return cd > 0 ? cd : nil
    }

    /// Every word must appear in brand, line, model, type or wattage ("600" and "600W").
    public func matches(_ f: FixtureSpec) -> Bool {
        if let category, FixtureCategory(kind: f.kind) != category { return false }
        if let brand, f.brand != brand { return false }
        if onlyPhotometry, Self.lux(f) == nil { return false }
        let watts = f.watts.map { "\(String(format: "%g", $0))W" } ?? ""
        let haystack = [f.brand, f.line ?? "", f.model, f.kind, FixtureCategory(kind: f.kind).rawValue, watts].joined(separator: " ")
        return text.split(separator: " ").allSatisfy { haystack.localizedStandardContains($0) }
    }

    /// Matching fixtures in groups, each sorted. Brightest and most powerful first; unknown values last.
    public func groups(_ fixtures: [FixtureSpec]) -> [(title: String, fixtures: [FixtureSpec])] {
        let order = FixtureCategory.allCases
        let keyed = fixtures.filter(matches).map { f in
            (f: f, category: order.firstIndex(of: FixtureCategory(kind: f.kind))!,
             number: sort == .watts ? f.watts : sort == .output ? Self.lux(f) : nil)
        }
        let sorted = keyed.sorted { a, b in
            switch sort {
            case .watts, .output:
                if a.number != b.number { return (a.number ?? -1) > (b.number ?? -1) }
            case .brand:
                if a.f.brand != b.f.brand { return a.f.brand.localizedStandardCompare(b.f.brand) == .orderedAscending }
            case .type:
                if a.category != b.category { return a.category < b.category }
            case .name: break
            }
            return a.f.model.localizedStandardCompare(b.f.model) == .orderedAscending
        }.map(\.f)
        switch grouping {
        case .category:
            let d = Dictionary(grouping: sorted) { FixtureCategory(kind: $0.kind) }
            return order.compactMap { c in d[c].map { (c.rawValue, $0) } }
        case .brand:
            return Dictionary(grouping: sorted, by: \.brand).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .map { ($0.key, $0.value) }
        }
    }
}
