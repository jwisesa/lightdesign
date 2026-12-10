import CoreGraphics
import Foundation
import Testing
import simd
@testable import SetLightCore

private let data = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("data")
private let catalog = Catalog.load(dataDir: data)

private func flatten(_ p: [PlanPrimitive]) -> [PlanPrimitive] {
    p.flatMap { if case let .group(_, c) = $0 { return flatten(c) } else { return [$0] } }
}
private func texts(_ plan: FloorPlan) -> [String] {
    plan.pages.flatMap(flatten).compactMap { if case let .text(s, _, _, _, _) = $0 { return s } else { return nil } }
}

private final class Ids: NSObject, XMLParserDelegate {
    var ids: [String] = []
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if e == "g", let id = a["id"] { ids.append(id) }
    }
}

@Test func planSvgAndPdfAreSound() throws {
    var s = SceneFile.defaultScene(catalog)
    s.lights[0].name = "A&B <key>"
    let plan = FloorPlan(s, catalog)
    let svg = PlanWriters.svg(plan)
    let parser = XMLParser(data: Data(svg.utf8)), ids = Ids()
    parser.delegate = ids
    #expect(parser.parse())
    #expect(ids.ids.sorted() == (s.lights.map { "light-\($0.id.uuidString)" } + ["camera"]).sorted())
    #expect(svg.contains("A&amp;B &lt;key&gt;") && !svg.contains("<key>"))
    let provider = try #require(CGDataProvider(data: PlanWriters.pdf(plan) as CFData))
    let pdf = try #require(CGPDFDocument(provider))
    #expect(pdf.numberOfPages == 2)   // the plan and "Equipment and power"
    #expect(pdf.page(at: 1)?.getBoxRect(.mediaBox).size == CGSize(width: 842, height: 595))
}

@Test func planDistancesAndScale() throws {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.lights = [LightInstance(fixtureId: "none", name: "L", position: [3, 1.75 * 0.935, 4])]
    let plan = FloorPlan(s, catalog)
    #expect(plan.rows[0].distance == "5.00 m" && plan.rows[0].basis == "MISSING")
    #expect(texts(plan).filter { $0 == "5.00 m" }.count >= 2)   // at least the dimension label and the room depth
    s.lights[0].position = [1, 2, 0]
    let at1 = FloorPlan(s, catalog)
    #expect(at1.scaleDenominator == 50)
    // the light symbol is the last closed shape of its group
    guard case let .group(_, g) = try #require(at1.pages[0].first { if case .group(let id, _) = $0 { return id.hasPrefix("light") } else { return false } }),
          case let .path(points, _, _, _, _, _) = try #require(g.last) else { Issue.record("no symbol"); return }
    let x = points.map(\.x).reduce(0, +) / Double(points.count)
    #expect(abs(x - at1.roomCentre.x - 56.69) <= 0.1)
}

@Test func longSchedulePaginates() {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.lights = (0..<30).map { LightInstance(fixtureId: "none", name: "L\($0)", position: [0, 2, 0]) }
    #expect(FloorPlan(s, catalog).pages.count == 4)   // plan, two schedule pages, equipment
}

@Test func switchingLocationKeepsLightsInside() throws {
    var s = SceneFile.defaultScene(catalog)
    s.lights[0].position = [0, 1, 0.5]   // inside every preset, the car cabin included
    s.lights.append(LightInstance(fixtureId: "x", name: "far", position: [4.8, 4.5, -3.8]))
    let inside = s.lights[0]
    for preset in catalog.locations {
        var t = s
        t.apply(preset)
        for l in t.lights {
            #expect(abs(l.position.x) <= t.room.width / 2 - 0.19 && abs(l.position.z) <= t.room.depth / 2 - 0.19, "\(preset.id)")
            #expect(l.position.y <= t.room.height - 0.19)
        }
        #expect(t.lights[0] == inside)   // already inside: untouched
        #expect(t.camera.iso == preset.iso)
    }
}

@Test func slateRoundTripsAndDescribesTheShot() throws {
    var s = SceneFile.defaultScene(catalog)
    #expect(SlateInfo(s, catalog).json.contains("\"tStop\":2.8"))
    #expect(!String(decoding: SceneFile.encode(s), as: UTF8.self).contains("slate"))
    s.slate = Slate(production: "P", take: "3")
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
}

@Test func scheduleKeepsSwitchedOffLightsForTheApp() {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.lights = [LightInstance(fixtureId: "none", name: "A", position: SIMD3(1, 2, 1), candelaOverride: 100)]
    s.toggleHidden(.light(s.lights[0].id))
    #expect(FloorPlan.schedule(s, Catalog()).isEmpty)
    let row = FloorPlan.schedule(s, Catalog(), includeHidden: true)
    #expect(row.count == 1 && row[0].lux != "0")
}

@Test func planShowsGripStandsAndGearFootprints() throws {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.grip = [GripInstance(modifierId: "frame-4x4", position: [-1, 1.4, 0], sizeM: [1.2, 1.2]),
              GripInstance(modifierId: "frame-12x12", position: [0, 2.4, -1], sizeM: [3.6, 3.6])]
    s.props = [PropInstance(asset: "gear:applebox-full", position: [1, 0, 1])]
    let plan = FloorPlan(s, catalog), k = plan.pointsPerMetre
    for (g, count) in zip(s.grip!, [1, 2]) {
        let group = try #require(plan.pages[0].compactMap { p -> [PlanPrimitive]? in
            if case let .group(id, children) = p, id == "grip-\(g.id.uuidString)" { return children } else { return nil }
        }.first)
        let radii = group.compactMap { if case let .circle(_, r, _, _, _) = $0 { return r } else { return nil } }
        #expect(radii.count == count)
        #expect(zip(radii, g.supports(catalog)).allSatisfy { abs($0 - $1.footprint / 2 * k) < 0.1 })
    }
    let boxes = plan.pages[0].compactMap { p -> [CGPoint]? in
        if case let .path(points, true, _, fill, _, _) = p, fill == 0.94 { return points } else { return nil }
    }
    #expect(boxes.count == 1)
    let xs = boxes[0].map(\.x), ys = boxes[0].map(\.y)
    #expect(abs((xs.max()! - xs.min()!) / k - 0.508) < 0.001 && abs((ys.max()! - ys.min()!) / k - 0.305) < 0.001)
}

@Test func everyCameraGetsASymbolAndAFramePage() throws {
    var s = SceneFile.defaultScene(catalog)
    s.addCamera()
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let g = try #require(CGContext(data: nil, width: 16, height: 9, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(g.makeImage())
    let plan = FloorPlan(s, catalog, frames: (0..<2).map { .init(camera: $0, image: image) })
    #expect(plan.pages.count == FloorPlan(s, catalog).pages.count + 2)
    #expect(texts(plan).contains("Camera A") && texts(plan).contains("Camera B"))
    #expect(PlanWriters.svg(plan).contains("camera-A"))
}
