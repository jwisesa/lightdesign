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
