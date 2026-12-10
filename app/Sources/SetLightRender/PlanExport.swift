import CoreGraphics
import Foundation
import SetLightCore

public enum PlanExport {
    /// One raster picture through every camera, for the plan's frame pages.
    @MainActor
    public static func frames(_ doc: SceneDocument, _ c: Catalog, _ renderer: Renderer) throws -> [FloorPlan.Frame] {
        try (0..<doc.cameraCount).map { i in
            var one = doc
            one.selectCamera(i)
            one.falseColor = false
            let picture = c.imageSensor(one.camera)
            let h = Int((1600 * picture.heightMm / picture.widthMm).rounded())
            return FloorPlan.Frame(camera: i, image: try renderer.renderImage(one, c, view: .monitor, width: 1600, height: h))
        }
    }

    /// One raster picture per shot and camera, for the shot list.
    @MainActor
    public static func shotFrames(_ doc: SceneDocument, _ c: Catalog, _ renderer: Renderer) throws -> [ShotList.Frame] {
        try (0..<doc.shotCount).flatMap { s in
            let shot = doc.showingShot(s)
            renderer.lut = shot.colour?.lutPath.flatMap { try? CubeLUT.load(URL(fileURLWithPath: $0)) }   // each shot grades with its own
            return try frames(shot, c, renderer).map { ShotList.Frame(shot: s, camera: $0.camera, image: $0.image) }
        }
    }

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
