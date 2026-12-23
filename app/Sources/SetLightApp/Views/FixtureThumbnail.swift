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
