import Foundation
import Testing
@testable import SetLightCore

@Suite struct ExtendedCatalogTests {
    private static let data = URL(filePath: #filePath).appending(path: "../../../../data").standardized
    private let base = Catalog.load(dataDir: data), all = Catalog.loadExtended(dataDir: data)

    /// Everything a saved scene can refer to is still there, reads the same, and comes first.
    @Test func nothingKnownChangesOrGoesAway() {
        #expect(all.cameras.count > base.cameras.count && all.lenses.count > base.lenses.count)
        for (a, b) in zip(base.cameras, all.cameras) {
            #expect(a.id == b.id && a.modes.map(\.name) == b.modes.map(\.name) && a.modes.map(\.widthMm) == b.modes.map(\.widthMm), "\(a.id)")
        }
        for (a, b) in zip(base.lenses, all.lenses) {
            #expect(a.id == b.id && a.squeeze == b.squeeze && a.isZoom == b.isZoom, "\(a.id)")
            #expect(a.imageCircleMm == nil || a.imageCircleMm == b.imageCircleMm, "\(a.id)")
            for f in a.focalsMm where !a.focalsAssumed {
                #expect(b.focalsMm.contains(f), "\(a.id) \(f)")
                if let t = a.stopsByFocal[f] { #expect(b.stopsByFocal[f] == t, "\(a.id) \(f)") }
            }
        }
        #expect(SceneFile.defaultScene(all).camera == SceneFile.defaultScene(base).camera)
    }

    @Test func everyEntryIsUsable() {
        #expect(Set(all.cameras.map(\.id)).count == all.cameras.count && Set(all.lenses.map(\.id)).count == all.lenses.count)
        #expect(all.issues.filter { $0.file.contains("extended") && !$0.message.contains("not offered") }.isEmpty)
        for c in all.cameras {
            #expect(!c.modes.isEmpty && Set(c.modes.map(\.name)).count == c.modes.count, "\(c.id)")
            #expect(c.modes.allSatisfy { (5...80).contains($0.widthMm) && (2...60).contains($0.heightMm) && $0.maxFps ?? 1 > 0 }, "\(c.id)")
        }
        for l in all.lenses {
            #expect(!l.focalsMm.isEmpty && l.focalsMm == l.focalsMm.sorted(), "\(l.id)")
            for f in l.focalsMm { #expect((0.7...8).contains(l.widest(atMm: f)) && (0.03...10).contains(l.closeFocus(atMm: f) ?? 1), "\(l.id) \(f)") }
        }
    }

    @Test func factsLandWhereTheyBelong() throws {
        let pyxis = try #require(all.cameras.first { $0.id == "bmd-pyxis-6k" })
        #expect(pyxis.baseIso == [400, 3200] && pyxis.mount == "L / EF / PL")
        #expect(all.cameras.first { $0.id == "red-komodo-6k" }?.modes.first { $0.name == "6K 17:9" }?.maxFps == 40)
        #expect(all.cameras.first { $0.id == "arri-alexa35" }?.baseIso == nil)   // not in the sources: unknown
        let s8 = try #require(all.lenses.first { $0.id == "cooke-s8-i" })
        #expect(s8.widest(atMm: 50) == 1.4 && s8.closeFocus(atMm: 50) == 0.5 && s8.mount == "PL / LPL" && !s8.tStopAssumed && s8.imageCircleMm == nil)
        let mk = try #require(all.lenses.first { $0.id == "fujifilm-mk-cine-zooms" })
        #expect(mk.isZoom && mk.closeFocus(atMm: 40) == 0.85 && mk.widest(atMm: 40) == 2.9)
        #expect(all.lenses.first { $0.id == "sony-fe-g-master-g-primes" }?.fStopsOnly == true)
        // the source table repeats T16 as the widest stop of the 25 mm: unknown, not T16
        let s4ff = try #require(all.lenses.first { $0.id == "cooke-s4-i-ff" })
        #expect(s4ff.stopsByFocal[25] == nil && s4ff.tStopAssumed)
    }

    @Test func rentalHouseListsStayOutOfTheRepository() throws {
        let text = try String(contentsOf: Self.data.appending(path: "lenses_extended.json"), encoding: .utf8)
        #expect(!text.contains("keslow") && !text.contains("wikipedia"))
        #expect(try String(contentsOf: Self.data.appending(path: "../.gitignore"), encoding: .utf8).contains("data/local/"))
    }
}
