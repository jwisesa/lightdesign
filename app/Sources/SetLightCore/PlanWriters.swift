import CoreGraphics
import CoreText
import Foundation
import ImageIO

public enum PlanWriters {
    /// Escapes & < > " ' and drops control characters XML cannot carry.
    static func escape(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                if (ch.value >= 0x20 && ch.value != 0xFFFE && ch.value != 0xFFFF) || ch == "\t" || ch == "\n" { out.unicodeScalars.append(ch) }
            }
        }
        return out
    }

    /// One document; further schedule pages are stacked below the first.
    public static func svg(_ plan: FloorPlan) -> String {
        let w = Int(plan.size.width), h = Int(plan.size.height) * plan.pages.count
        func n(_ v: Double) -> String { String(format: "%.2f", v) }
        func grey(_ g: Double?) -> String {
            guard let g else { return "none" }
            let v = Int((g * 255).rounded())
            return "rgb(\(v),\(v),\(v))"
        }
        func element(_ p: PlanPrimitive) -> String {
            switch p {
            case let .path(points, closed, stroke, fill, width, dashed):
                let list = points.map { "\(n($0.x)),\(n($0.y))" }.joined(separator: " ")
                return "<\(closed ? "polygon" : "polyline") points=\"\(list)\" fill=\"\(grey(fill))\" stroke=\"\(grey(stroke))\" stroke-width=\"\(n(width))\"\(dashed ? " stroke-dasharray=\"3 2\"" : "")/>"
            case let .circle(c, r, stroke, fill, width):
                return "<circle cx=\"\(n(c.x))\" cy=\"\(n(c.y))\" r=\"\(n(r))\" fill=\"\(grey(fill))\" stroke=\"\(grey(stroke))\" stroke-width=\"\(n(width))\"/>"
            case let .text(s, at, size, g, bold):
                return "<text x=\"\(n(at.x))\" y=\"\(n(at.y))\" font-size=\"\(n(size))\" fill=\"\(grey(g))\"\(bold ? " font-weight=\"bold\"" : "")>\(escape(s))</text>"
            case let .image(image, r):
                let png = NSMutableData()
                if let d = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(d, image, nil)
                    CGImageDestinationFinalize(d)
                }
                return "<image x=\"\(n(r.minX))\" y=\"\(n(r.minY))\" width=\"\(n(r.width))\" height=\"\(n(r.height))\" href=\"data:image/png;base64,\((png as Data).base64EncodedString())\"/>"
            case let .group(id, children):
                return "<g id=\"\(escape(id))\">\(children.map(element).joined())</g>"
            }
        }
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(w)pt\" height=\"\(h)pt\" viewBox=\"0 0 \(w) \(h)\" font-family=\"Helvetica, Arial, sans-serif\">\n<rect width=\"\(w)\" height=\"\(h)\" fill=\"white\"/>\n"
        for (i, page) in plan.pages.enumerated() {
            out += "<g transform=\"translate(0 \(i * Int(plan.size.height)))\">\n" + page.map(element).joined(separator: "\n") + "\n</g>\n"
        }
        return out + "</svg>\n"
    }

    public static func pdf(_ plan: FloorPlan) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: plan.size)
        guard let consumer = CGDataConsumer(data: data), let g = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for page in plan.pages.indices {
            g.beginPDFPage(nil)
            draw(plan, page: page, g)
            g.endPDFPage()
        }
        g.closePDF()
        return data as Data
    }

    /// One page into a context with the usual bottom-left origin.
    public static func draw(_ plan: FloorPlan, page: Int, _ g: CGContext) {
        let height = plan.size.height
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: height - p.y) }
        g.setFillColor(gray: 1, alpha: 1)
        g.fill(CGRect(origin: .zero, size: plan.size))
        func paint(_ stroke: Double?, _ fill: Double?, _ width: Double) {
            if let fill { g.setFillColor(gray: fill, alpha: 1) }
            if let stroke { g.setStrokeColor(gray: stroke, alpha: 1) }
            g.setLineWidth(width)
            g.drawPath(using: stroke == nil ? .fill : fill == nil ? .stroke : .fillStroke)
        }
        func element(_ p: PlanPrimitive) {
            switch p {
            case let .path(points, closed, stroke, fill, width, dashed):
                g.addLines(between: points.map(flip))
                if closed { g.closePath() }
                g.setLineDash(phase: 0, lengths: dashed ? [3, 2] : [])
                paint(stroke, fill, width)
                g.setLineDash(phase: 0, lengths: [])
            case let .circle(c, r, stroke, fill, width):
                let o = flip(c)
                g.addEllipse(in: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r))
                paint(stroke, fill, width)
            case let .text(s, at, size, grey, bold):
                let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
                let text = NSAttributedString(string: s, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: grey, alpha: 1),
                ])
                g.textPosition = flip(at)
                CTLineDraw(CTLineCreateWithAttributedString(text), g)
            case let .image(image, r):
                g.draw(image, in: CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height))
            case let .group(_, children):
                children.forEach(element)
            }
        }
        plan.pages[page].forEach(element)
    }
}
