import Foundation
import simd
import Testing
@testable import SetLightCore

@Suite struct ModifierTests {
    static let data = URL(filePath: #filePath).appending(path: "../../../../data").standardized
    static let catalog = Catalog.load(dataDir: data)

    private func fixture(_ id: String) throws -> FixtureSpec { try #require(Self.catalog.fixtures.first { $0.id == id }) }
    private func resolve(_ f: FixtureSpec, mods: [String]? = nil, gels: [String]? = nil, cct: Double? = nil) -> Photometry.Resolved {
        var l = LightInstance(fixtureId: f.id, name: "t", position: .zero, cctK: cct)
        (l.modifierIds, l.gelIds) = (mods, gels)
        return Photometry.resolve(f, l, Self.catalog.modifiers)
    }

    @Test func everyEntryLoads() {
        #expect(Self.catalog.modifiers.count == 465)
        #expect(!Self.catalog.issues.contains { $0.file == "modifiers.json" })
        #expect(Set(Self.catalog.modifiers.map(\.id)).count == 465)
    }

    @Test func datasheetRowsWin() throws {
        let halo = try fixture("amaran-halo-600x")
        let dome = resolve(halo, mods: ["light-dome-90"])
        #expect(dome.candela == 30300 && dome.kind == .panel && dome.panelSizeM == SIMD2(0.9, 0.9))
        if case .datasheet = dome.basis {} else { Issue.record("not DATASHEET: \(dome.basis)") }
        #expect(resolve(halo).candela == 32500)
        let mat = try fixture("aputure-infinimat-1x2")
        let airbag = resolve(mat, mods: ["aputure-airbag-1-stop"])
        #expect(airbag.candela == 2426)
        if case .datasheet = airbag.basis {} else { Issue.record("not DATASHEET") }
    }

    @Test func derivedSoftboxAndGrid() {
        let spot = FixtureSpec(id: "s", brand: "T", model: "S", kind: "spot",
                               photometry: [PhotometryPoint(lux: 10000, distanceM: 1, beamDeg: 40)], mount: "Bowens")
        #expect(abs(Photometry.spotFlux(candela: 10000, beamDeg: 40) / 5354.9 - 1) < 0.005)
        let box = resolve(spot, mods: ["softbox-generic-60x90"])
        #expect(abs(box.candela / 852.3 - 1) < 0.01 && box.kind == .panel && box.panelSizeM == SIMD2(0.6, 0.9))
        if case .assumed = box.basis {} else { Issue.record("not ASSUMED") }
        let both = resolve(spot, mods: ["softbox-generic-60x90", "grid-40"])
        #expect(abs(both.exponent - 11.14) < 0.01 && both.steps.count == 2)
        #expect(abs(pow(cos(20 * Double.pi / 180), both.exponent) - 0.5) < 0.005)
        #expect(abs(both.candela - box.candela * 0.9) < 1e-9)
    }

    @Test func gels() throws {
        let spot = FixtureSpec(id: "s", brand: "T", model: "S", kind: "spot", photometry: [PhotometryPoint(lux: 1000, distanceM: 1, beamDeg: 40)])
        let cto = resolve(spot, gels: ["lee-204"], cct: 5600)
        #expect(abs(cto.cctK - 2965) <= 1)
        #expect(cto.candela == 1000 * 0.554)
        // LEE's 3200 -> 5700 K is 1e6/5700 - 1e6/3200 = -137.06 mired; rounded to -137.1 it gave 5701.3 K
        #expect(abs(resolve(spot, gels: ["lee-201"], cct: 3200).cctK - 5700) <= 1)
    }

    @Test func compatibility() throws {
        let dome = try #require(Self.catalog.modifier("light-dome-90"))
        let bulb = FixtureSpec(id: "b", brand: "T", model: "B", kind: "bulb", mount: "E26/E27")
        #expect(!dome.fits(bulb))
        #expect(dome.fits(try fixture("amaran-halo-600x")))
        // nothing is offered as simulated without a number behind it
        for m in Self.catalog.modifiers where m.isForLight && m.type == "softbox" && m.transmission == nil {
            if case .derived = m.support(bulb) { Issue.record("\(m.id) derived without transmission") }
        }
    }

    @Test func savesStayCompatible() throws {
        var s = SceneFile.defaultScene(Self.catalog)
        #expect(!String(decoding: SceneFile.encode(s), as: UTF8.self).contains("grip"))
        let board = try #require(Self.catalog.modifier("poly-4x4"))
        let added = s.addGrip(board, at: [1, 0, 1], facing: [0, 1.6, 0])
        let id = try #require(added)
        let grid = try #require(Self.catalog.modifier("grid-40")), box = try #require(Self.catalog.modifier("softbox-generic-60x90"))
        s.lights[0].toggle(grid, in: Self.catalog)
        s.lights[0].toggle(box, in: Self.catalog)
        #expect(s.lights[0].modifierIds == ["softbox-generic-60x90", "grid-40"])
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
        let duplicated = s.duplicateGrip(id)
        let copy = try #require(duplicated)
        s.deleteGrip(id)
        s.deleteGrip(copy)
        #expect(s.grip == nil)
    }

    @Test func gripsOnThePlanAndInTheScene() throws {
        var s = SceneFile.defaultScene(Self.catalog)
        let flag = try #require(Self.catalog.modifier("flag-48x48"))
        let added = s.addGrip(flag, at: [1, 0, 1], facing: [0, 1.6, 0])
        let id = try #require(added)
        #expect(PlanWriters.svg(FloorPlan(s, Self.catalog)).contains("grip-\(id.uuidString)"))
        #expect(Picking.bounds(.grip(id), s, Self.catalog) != nil)
        s.lights[0].gelIds = ["lee-204"]
        #expect(FloorPlan(s, Self.catalog).rows[0].modifiers.contains("204"))
        #expect(s.shadowOverflow(Self.catalog) == 0)
    }
}
