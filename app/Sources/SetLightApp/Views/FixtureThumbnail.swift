import AppKit
import SetLightCore
import SetLightRender
import SwiftUI

let thumbnailSize = CGSize(width: 96, height: 72)

/// Renders on first appearance, at 2x, and caches.
@MainActor
private enum Thumbnails {
    /// Bounded: 64 MB is about 600 pictures; an evicted one is drawn again when it scrolls in.
    static let cache = { let c = NSCache<NSString, NSImage>(); c.totalCostLimit = 64 << 20; return c }()
    static let width = Int(thumbnailSize.width) * 2, height = Int(thumbnailSize.height) * 2
    private static var renderer: Renderer?

    static func make(_ key: String, _ model: AppModel, _ render: (Renderer) throws -> CGImage) -> NSImage? {
        if renderer == nil, let device = model.device { renderer = try? Renderer(device: device) }
        guard let renderer, let cg = try? render(renderer) else { return nil }
        return store(NSImage(cgImage: cg, size: thumbnailSize), key)
    }

    static func store(_ image: NSImage, _ key: String) -> NSImage {
        cache.setObject(image, forKey: key as NSString, cost: width * height * 4)
        return image
    }
}

private struct LazyThumbnail: View {
    let key: String
    let make: @MainActor () -> NSImage?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? Thumbnails.cache.object(forKey: key as NSString) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .frame(maxWidth: .infinity).frame(height: thumbnailSize.height)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
        .task(id: key) {
            image = Thumbnails.cache.object(forKey: key as NSString)
            guard image == nil else { return }
            // Rows scrolled past quickly are cancelled here and never render.
            guard (try? await Task.sleep(for: .milliseconds(60))) != nil else { return }
            image = Thumbnails.cache.object(forKey: key as NSString) ?? make()
        }
    }
}

/// A user-supplied `data/fixture_photos/<id>.png` wins over our own 3D model.
struct FixtureThumbnail: View {
    let fixture: FixtureSpec
    let model: AppModel

    var body: some View {
        LazyThumbnail(key: fixture.id) {
            if let url = model.dataDir?.appending(path: "fixture_photos/\(fixture.id).png"), let photo = NSImage(contentsOf: url) {
                return Thumbnails.store(photo, fixture.id)
            }
            return Thumbnails.make(fixture.id, model) { try $0.thumbnail(fixture, width: Thumbnails.width, height: Thumbnails.height) }
        }
    }
}

/// A finish as it looks on the wall: the texture in the colour and reflectance it is shown with.
struct FinishSwatch: View {
    let material: SurfaceMaterial

    var body: some View {
        LazyThumbnail(key: "finish " + material.id) { Self.image(material) }
    }

    @MainActor static func image(_ m: SurfaceMaterial) -> NSImage? {
        let key = "finish " + m.id, w = Thumbnails.width, h = Thumbnails.height
        if let hit = Thumbnails.cache.object(forKey: key as NSString) { return hit }
        let c = Finish(m.id).colour, space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = g.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary
        let picture = m.picture.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
        if let picture { g.draw(picture, in: CGRect(x: 0, y: (h - w) / 2, width: w, height: w)) } else { g.setFillColor(gray: 1, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func encoded(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        for k in 0..<3 {
            let gain = picture == nil ? c[k] : c[k] / m.mean[k]
            let table = (0..<256).map { UInt8(min(255, encoded(linear(Double($0) / 255) * gain) * 255)) }
            for i in stride(from: k, to: w * h * 4, by: 4) { data[i] = table[Int(data[i])] }
        }
        return g.makeImage().map { Thumbnails.store(NSImage(cgImage: $0, size: thumbnailSize), key) }
    }
}

/// Grip and gear, drawn from the same meshes as the set.
struct CatalogThumbnail: View {
    let key: String
    var azimuthDeg = 38.0
    let model: AppModel
    let items: @MainActor () -> [DrawItem]

    var body: some View {
        LazyThumbnail(key: key) {
            Thumbnails.make(key, model) { try $0.thumbnail(items: items(), azimuthDeg: azimuthDeg, width: Thumbnails.width, height: Thumbnails.height) }
        }
    }
}
