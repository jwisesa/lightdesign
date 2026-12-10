import Foundation
import SetLightCore
import SetLightRender

extension AppModel {
    /// Reads a .cube for the LUT view. A malformed file leaves the previous LUT alone and says why in the inspector.
    func loadLUT(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let cube = try CubeLUT.load(url)
            renderer?.lut = cube
            loadedLUT = url.path
            lutSummary = cube.summary
            lutMessage = nil
            var c = document.colour ?? ColourSetup()
            c.lutPath = url.path
            document.colour = c
        } catch {
            lutMessage = "\(url.lastPathComponent): \(error)"
        }
    }

    func clearLUT() {
        renderer?.lut = nil
        lutSummary = nil
        lutMessage = nil
        guard var c = document.colour else { return }
        c.lutPath = nil
        if c.mode == .lut { c.view = nil }
        document.colour = c
    }

    /// After a scene opens: load the LUT its file names, if it still exists.
    func syncLUT() {
        guard let path = document.colour?.lutPath else {
            if renderer?.lut != nil { renderer?.lut = nil; lutSummary = nil }
            return
        }
        if loadedLUT == path, renderer?.lut != nil { return }
        do {
            let cube = try CubeLUT.load(URL(fileURLWithPath: path))
            renderer?.lut = cube
            loadedLUT = path
            lutSummary = cube.summary
            lutMessage = nil
        } catch {
            // never show another shot's LUT under this one's name
            renderer?.lut = nil
            (loadedLUT, lutSummary) = (nil, nil)
            lutMessage = "\(URL(fileURLWithPath: path).lastPathComponent): \(error)"
        }
    }
}
