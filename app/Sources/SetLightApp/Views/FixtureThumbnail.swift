import AppKit
import SetLightCore
import SetLightRender
import SwiftUI

/// Renders on first appearance and caches.
@MainActor
private enum Thumbnails {
    static var cache: [String: NSImage] = [:]   // ponytail: never evicted; ~600 small images are ~25 MB
    private static var renderer: Renderer?

    static func make(_ key: String, _ model: AppModel, _ render: (Renderer) throws -> CGImage) -> NSImage? {
        if renderer == nil, let device = model.device { renderer = try? Renderer(device: device) }
        guard let renderer, let cg = try? render(renderer) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: 40, height: 30))
        cache[key] = image
        return image
    }
}

private struct LazyThumbnail: View {
    let key: String
    let make: @MainActor () -> NSImage?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? Thumbnails.cache[key] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .frame(width: 40, height: 30)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
        .task(id: key) {
            image = Thumbnails.cache[key]
            guard image == nil else { return }
            // Rows scrolled past quickly are cancelled here and never render.
            guard (try? await Task.sleep(for: .milliseconds(60))) != nil else { return }
            image = Thumbnails.cache[key] ?? make()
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
                Thumbnails.cache[fixture.id] = photo
                return photo
            }
            return Thumbnails.make(fixture.id, model) { try $0.thumbnail(fixture, width: 112, height: 84) }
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
            Thumbnails.make(key, model) { try $0.thumbnail(items: items(), azimuthDeg: azimuthDeg, width: 112, height: 84) }
        }
    }
}
