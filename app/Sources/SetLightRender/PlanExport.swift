import CoreGraphics
import Foundation
import SetLightCore

public enum PlanExport {
    /// Vector PDF or SVG by extension, or a 2x PNG of the first page when the file name ends in .png.
    public static func write(_ plan: FloorPlan, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch url.pathExtension.lowercased() {
        case "svg":
            try Data(PlanWriters.svg(plan).utf8).write(to: url, options: .atomic)
        case "png":
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let g = CGContext(data: nil, width: Int(plan.size.width) * 2, height: Int(plan.size.height) * 2, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw RendererError.allocation }
            g.scaleBy(x: 2, y: 2)
            PlanWriters.draw(plan, page: 0, g)
            guard let image = g.makeImage() else { throw RendererError.allocation }
            try ImageExport.writePNG(image, to: url)
        default:
            try PlanWriters.pdf(plan).write(to: url, options: .atomic)
        }
    }
}
