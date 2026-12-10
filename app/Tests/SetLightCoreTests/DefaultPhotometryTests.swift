import Foundation
import Testing
@testable import SetLightCore

@Suite struct DefaultPhotometryTests {
    let catalog = Catalog.load(dataDir: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../data").standardized)

    func resolve(_ id: String) -> Photometry.Resolved? {
        catalog.fixtures.first { $0.id == id }.map { Photometry.resolve($0, LightInstance(fixtureId: id, name: "", position: .zero)) }
    }

    @Test func everyListedFixtureEmitsInItsDefaultConfiguration() {
        #expect(catalog.listed.count > 400)
        let dark = catalog.listed.filter { (resolve($0.id)?.candela ?? 0) <= 0 }.map(\.id)
        #expect(dark.isEmpty, "\(dark)")
    }

    @Test func defaultRowIsThePhysicalDefault() {
        for (id, label) in [("aputure-nova-p300c", "unspecified"), ("arri-l5-c-plus", "Fresnel 46deg"),
                            ("arri-skypanel-s30-c", "Standard Diffusion"), ("arri-skypanel-s60-pro", "Standard Diffusion"),
                            ("arri-m18", "flood"), ("arri-orbiter", "Open Face 60°"), ("nanlite-mixpanel-60", "hard light, normal mode")] {
            let row = resolve(id)?.row
            #expect(row?.hasPrefix("'\(label)'") == true, "\(id): \(row ?? "nil")")
        }
    }
}
