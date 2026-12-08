import AppKit
import SetLightCore
import SetLightRender
import SwiftUI

/// Renders on first appearance and caches. A user-supplied `data/fixture_photos/<id>.png` wins.
@MainActor
private enum Thumbnails {
    static var cache: [String: NSImage] = [:]   // ponytail: never evicted; ~450 small images are ~20 MB
    private static var renderer: Renderer?

    static func make(_ f: FixtureSpec, _ model: AppModel) -> NSImage? {
        if let url = model.dataDir?.appending(path: "fixture_photos/\(f.id).png"), let photo = NSImage(contentsOf: url) {
            cache[f.id] = photo
            return photo
        }
        if renderer == nil, let device = model.device { renderer = try? Renderer(device: device) }
        guard let cg = try? renderer?.thumbnail(f, width: 112, height: 84) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: 40, height: 30))
        cache[f.id] = image
        return image
    }
}

struct FixtureThumbnail: View {
    let fixture: FixtureSpec
    let model: AppModel
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? Thumbnails.cache[fixture.id] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .frame(width: 40, height: 30)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
        .task(id: fixture.id) {
            image = Thumbnails.cache[fixture.id]
            guard image == nil else { return }
            // Rows scrolled past quickly are cancelled here and never render.
            guard (try? await Task.sleep(for: .milliseconds(60))) != nil else { return }
            image = Thumbnails.cache[fixture.id] ?? Thumbnails.make(fixture, model)
        }
    }
}
