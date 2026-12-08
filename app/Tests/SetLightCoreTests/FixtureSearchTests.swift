import SetLightCore
import Testing

private func fixture(_ brand: String, _ model: String, _ kind: String, watts: Double? = nil, lux: Double? = nil) -> FixtureSpec {
    FixtureSpec(id: model, brand: brand, model: model, kind: kind, watts: watts,
                photometry: lux.map { [PhotometryPoint(lux: $0, distanceM: 1)] })
}

private let all = [
    fixture("Aputure", "600d", "cob", watts: 600, lux: 9000),
    fixture("Godox", "TL60", "tube", watts: 18),
    fixture("Nanlux", "Evoke", "fresnel", lux: 20000),
]

private func names(_ q: FixtureQuery) -> [String] { q.groups(all).flatMap(\.fixtures).map(\.model) }

@Test func fixtureSearchAndFilters() {
    var q = FixtureQuery()
    q.text = "aputure 600w"
    #expect(names(q) == ["600d"])
    q.text = "tube godox"
    #expect(names(q) == ["TL60"])
    q.brand = "Aputure"
    #expect(names(q).isEmpty)                    // search and filter combine
    q = FixtureQuery()
    q.onlyPhotometry = true
    #expect(names(q) == ["600d", "Evoke"])
    q.category = .fresnel
    #expect(names(q) == ["Evoke"])
}

@Test func fixtureSortAndGroups() {
    var q = FixtureQuery()
    q.grouping = .brand
    #expect(q.groups(all).map(\.title) == ["Aputure", "Godox", "Nanlux"])
    q.grouping = .category
    #expect(q.groups(all).map(\.title) == ["COB / point source", "Fresnel", "Tube"])
    #expect(FixtureCategory(kind: "PAR") == .par)
    #expect(FixtureCategory(kind: "sparkle") == .other)
    // sort within one group
    let same = [fixture("A", "none", "cob"), fixture("A", "dim", "cob", watts: 10, lux: 1), fixture("A", "bright", "cob", watts: 20, lux: 2)]
    for sort in [FixtureQuery.Sort.watts, .output] {
        q.sort = sort
        #expect(q.groups(same)[0].fixtures.map(\.model) == ["bright", "dim", "none"])   // unknown last
    }
}
