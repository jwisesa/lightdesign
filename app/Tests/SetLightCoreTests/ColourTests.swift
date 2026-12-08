import Foundation
import simd
import Testing
@testable import SetLightCore

private func fixture(hsi: Bool?, gm: Bool?) -> FixtureSpec {
    var f = FixtureSpec(id: "f", brand: "B", model: "M", kind: "panel", cct: [2700, 6500],
                        photometry: [PhotometryPoint(lux: 1000, distanceM: 1, cct: 5600)])
    (f.hsi, f.gmTint) = (hsi, gm)
    return f
}

private func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

@Test func hsiAndTintOnlyWhereTheDataSaysSo() {
    var l = LightInstance(fixtureId: "f", name: "A", position: [0, 2, 0])
    let plain = Photometry.resolve(fixture(hsi: nil, gm: nil), l)
    l.hsi = HSIColor(hueDeg: 240, saturation: 1)
    l.tintGM = 50
    let unknown = Photometry.resolve(fixture(hsi: nil, gm: nil), l)
    #expect(unknown.rgb == plain.rgb && unknown.candela == plain.candela && unknown.hsi == nil && unknown.tintGM == nil)

    let blue = Photometry.resolve(fixture(hsi: true, gm: true), l)
    #expect(blue.rgb.z > 10 && blue.rgb.x < 1e-9 && abs(luminance(blue.rgb) - 1) < 1e-9)
    #expect(abs(blue.candela / plain.candela - 0.0722) < 1e-9)
    guard case .assumed = blue.basis else { Issue.record("HSI must be ASSUMED"); return }
    #expect(FloorPlan.colourText(l, nil, blue) == "H240 S100")
    l.hsi = HSIColor(hueDeg: 120, saturation: 0)   // no saturation: the CCT white
    let white = Photometry.resolve(fixture(hsi: true, gm: true), l)
    #expect(simd_distance(white.rgb, plain.rgb) < 1e-9 && abs(white.candela - plain.candela) < 1e-6)

    l.hsi = nil
    let green = Photometry.resolve(fixture(hsi: true, gm: true), l)
    #expect(green.rgb.y / green.rgb.x > plain.rgb.y / plain.rgb.x && abs(luminance(green.rgb) - 1) < 1e-9 && green.candela == plain.candela)
    #expect(FloorPlan.colourText(l, nil, green).hasSuffix(" G+50"))
    l.tintGM = -20
    #expect(FloorPlan.colourText(l, nil, Photometry.resolve(fixture(hsi: nil, gm: true), l)).hasSuffix(" M+20"))
}

@Test func colourKeysSaveClampSwapAndStayAbsent() throws {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.lights = [LightInstance(fixtureId: "f", name: "A", position: [0, 2, 0])]
    let old = String(decoding: SceneFile.encode(s), as: UTF8.self)
    #expect(!old.contains("hsi") && !old.contains("tintGM"))
    s.lights[0].hsi = HSIColor(hueDeg: 400, saturation: 2)
    s.lights[0].tintGM = -500
    let loaded = try SceneFile.decode(SceneFile.encode(s)).lights[0]
    #expect(loaded.hsi == HSIColor(hueDeg: 360, saturation: 1) && loaded.tintGM == -100)
    var l = loaded
    let dropped = l.swap(to: fixture(hsi: nil, gm: nil), in: Catalog())
    #expect(l.hsi == nil && l.tintGM == nil && dropped.contains("HSI colour") && dropped.contains("G/M tint"))
}

@Test func catalogReadsColourFields() throws {
    let data = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardizedFileURL
    let c = Catalog.load(dataDir: data)
    let hsi = c.fixtures.filter { $0.hsi == true }, gm = c.fixtures.filter { $0.gmTint == true }
    #expect(!hsi.isEmpty && !gm.isEmpty)
    #expect(hsi.allSatisfy { $0.colorSource?.hsi?.url != nil } && gm.allSatisfy { $0.colorSource?.gmTint?.url != nil })
}
