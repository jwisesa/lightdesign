import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SetLightCore
import UniformTypeIdentifiers

public enum ImageExport {
    public static let slateHeight = 120

    public static func writePNG(_ image: CGImage, to url: URL, description: String? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RendererError.export(url.path)
        }
        let properties = description.map {
            [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: $0, kCGImagePropertyPNGSoftware: "Set Light"]] as CFDictionary
        }
        CGImageDestinationAddImage(d, image, properties)
        guard CGImageDestinationFinalize(d) else { throw RendererError.export(url.path) }
    }

    /// The picture with a slate bar below it, and the same facts as JSON in the PNG Description.
    public static func writeStill(_ picture: CGImage, _ doc: SceneDocument, _ c: Catalog, to url: URL, date: Date = Date(), samples: Int? = nil) throws {
        let info = SlateInfo(doc, c, date: date, samples: samples)
        let w = picture.width, h = picture.height + slateHeight
        guard let space = picture.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw RendererError.allocation }
        g.setFillColor(gray: 0.06, alpha: 1)
        g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        g.draw(picture, in: CGRect(x: 0, y: slateHeight, width: picture.width, height: picture.height))
        // shrink the text on narrow pictures
        let size = min(22, max(8, Double(w) / 80))
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        for (i, text) in info.lines.enumerated() {
            let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                              NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.92, alpha: 1)] as [NSAttributedString.Key: Any]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            g.textPosition = CGPoint(x: 24, y: Double(slateHeight) - 32 - Double(i) * 36)
            CTLineDraw(CTLineCreateTruncatedLine(line, Double(w) - 48, .end, ellipsis) ?? line, g)
        }
        guard let image = g.makeImage() else { throw RendererError.allocation }
        try writePNG(image, to: url, description: info.json)
    }
}
