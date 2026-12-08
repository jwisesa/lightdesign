import CoreGraphics
import CoreText
import Foundation
import SetLightCore

public enum PlanExport {
    /// Vector PDF, or a 2x PNG when the file name ends in .png.
    public static func write(_ plan: PlanLayout, to url: URL) throws {
        var box = CGRect(origin: .zero, size: plan.size)
        if url.pathExtension.lowercased() == "png" {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let g = CGContext(data: nil, width: Int(box.width) * 2, height: Int(box.height) * 2, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw RendererError.allocation }
            g.scaleBy(x: 2, y: 2)
            draw(plan, g)
            guard let image = g.makeImage() else { throw RendererError.allocation }
            try ImageExport.writePNG(image, to: url)
        } else {
            guard let g = CGContext(url as CFURL, mediaBox: &box, nil) else { throw RendererError.export(url.path) }
            g.beginPDFPage(nil)
            draw(plan, g)
            g.endPDFPage()
            g.closePDF()
        }
    }

    private static func draw(_ plan: PlanLayout, _ g: CGContext) {
        let height = plan.size.height
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: height - p.y) }
        g.setFillColor(gray: 1, alpha: 1)
        g.fill(CGRect(origin: .zero, size: plan.size))
        for line in plan.lines {
            let (gray, width): (CGFloat, CGFloat) = switch line.style {
            case .wall: (0, 2)
            case .thin: (0.45, 0.75)
            case .aim: (0.2, 1)
            case .light: (0, 1.5)
            case .subject: (0.3, 1.5)
            }
            g.setStrokeColor(gray: gray, alpha: 1)
            g.setLineWidth(width)
            g.addLines(between: line.points.map(flip))
            g.strokePath()
        }
        let font = CTFontCreateWithName("Helvetica" as CFString, 9, nil)
        for label in plan.labels {
            let text = NSAttributedString(string: label.text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            g.textPosition = flip(CGPoint(x: label.at.x, y: label.at.y + 9))
            CTLineDraw(CTLineCreateWithAttributedString(text), g)
        }
    }
}
