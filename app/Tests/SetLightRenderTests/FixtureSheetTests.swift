import CoreGraphics
import CoreText
import Foundation
import Metal
import SetLightCore
import Testing
@testable import SetLightRender

/// Writes renders/fixtures_sheet.png: one head of each form factor, for a visual check.
@MainActor @Test func fixtureSheet() throws {
    let renderer = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
    let w = 400, h = 300, cols = 4
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let sheet = try #require(CGContext(data: nil, width: w * cols, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    for (i, form) in FormFactor.allCases.enumerated() {
        let f = FixtureSpec(id: form.rawValue, brand: "T", model: form == .ring ? "Ring" : form.rawValue,
                            kind: form == .ring ? "other" : form.rawValue)
        #expect(FormFactor(f) == form)
        let x = (i % cols) * w, y = (1 - i / cols) * h
        sheet.draw(try renderer.thumbnail(f, width: w, height: h), in: CGRect(x: x, y: y, width: w, height: h))
        let text = NSAttributedString(string: form.rawValue, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 22, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ])
        sheet.textPosition = CGPoint(x: x + 10, y: y + 10)
        CTLineDraw(CTLineCreateWithAttributedString(text), sheet)
    }
    let out = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../renders/fixtures_sheet.png").standardized
    try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
    try ImageExport.writePNG(try #require(sheet.makeImage()), to: out)
}

/// The Rotolight and Kino Flo entries load from data/ and their thumbnails come from our 3D model.
@MainActor @Test func newBrandThumbnails() throws {
    let dataDir = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized
    let catalog = Catalog.load(dataDir: dataDir)
    let ids = ["rotolight-aeos-2", "rotolight-neo-3", "kinoflo-diva-lite-31-led", "kinoflo-freestyle-31-led", "kinoflo-celeb-450-led-dmx"]
    let fixtures = try ids.map { id in try #require(catalog.fixtures.first { $0.id == id }) }
    #expect(!catalog.issues.contains { $0.file.contains("rotolight") || $0.file.contains("kinoflo") && !$0.message.contains("size") })
    let renderer = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
    let w = 300, h = 200
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let sheet = try #require(CGContext(data: nil, width: w * 5, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    for (i, f) in fixtures.enumerated() { sheet.draw(try renderer.thumbnail(f, width: w, height: h), in: CGRect(x: i * w, y: 0, width: w, height: h)) }
    let out = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../renders/new_brands_sheet.png").standardized
    try ImageExport.writePNG(try #require(sheet.makeImage()), to: out)
}
