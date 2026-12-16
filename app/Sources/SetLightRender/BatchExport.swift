import CoreGraphics
import Foundation
import Metal
import SetLightCore

/// Renders several shots of a scene to PNG files, one after another. A shot that fails does not stop the rest.
@MainActor
public enum BatchExport {
    public static let widths = [1920, 3840, 5760]

    public struct Settings: Sendable {
        public var width: Int
        public var samples: Int?    // path-traced sample cap; nil = raster
        public var slate: Bool      // info bar and PNG metadata
        public init(width: Int = 1920, samples: Int? = nil, slate: Bool = true) {
            (self.width, self.samples, self.slate) = (width, samples, slate)
        }
    }

    public struct Progress: Sendable {
        public var index, total: Int    // 0-based position in the batch
        public var name: String
        public var samples: Int
        public var part: Double         // of the current shot, 0...1
        public var fraction: Double { (Double(index) + part) / Double(max(total, 1)) }
    }

    public struct Summary: Sendable {
        public var written: [URL] = []
        public var problems: [String] = []   // "name: what went wrong", failed shots and missing models
        public var cancelled = false
        public init() {}
    }

    /// Height at the desqueezed aspect.
    public static func height(_ s: SceneDocument, _ c: Catalog, width: Int) -> Int {
        let picture = c.imageSensor(s.camera)
        return max(1, Int((Double(width) * picture.heightMm / picture.widthMm).rounded()))
    }

    /// "03 Name.png", without anything a file system would refuse.
    nonisolated static func fileName(_ index: Int, _ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let clean = name.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return String(format: "%02d ", index + 1) + String(clean.prefix(60)) + ".png"
    }

    /// Writes beside the destination first, then moves: no half-written file, and an existing file is never replaced.
    nonisolated static func writeNew(in folder: URL, name: String, _ write: (URL) throws -> Void) throws -> URL {
        let files = FileManager.default
        // writePNG makes missing folders; a vanished destination (unplugged drive) must fail instead
        guard files.fileExists(atPath: folder.path) else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: folder.path]) }
        let part = folder.appendingPathComponent(".\(UUID().uuidString).partial.png")
        defer { try? files.removeItem(at: part) }
        try write(part)
        let stem = (name as NSString).deletingPathExtension
        var url = folder.appendingPathComponent(name), n = 2
        while files.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(stem) (\(n)).png")
            n += 1
        }
        try files.moveItem(at: part, to: url)   // throws, never overwrites
        return url
    }

    /// Each shot is rendered at the start of its animation. Cancel the task to stop after the current step.
    public static func run(_ scene: SceneDocument, _ c: Catalog, device: any MTLDevice, shots: [Int], folder: URL,
                           settings: Settings, progress: (Progress) -> Void = { _ in }) async -> Summary {
        // idle sleep and App Nap off until the last file is written
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Exporting shots")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var summary = Summary()
        for (n, i) in shots.enumerated() {
            let shot = scene.showingShot(i).sample(at: 0), name = scene.shotName(i)
            var now = Progress(index: n, total: shots.count, name: name, samples: 0, part: 0)
            progress(now)
            do {
                try await Task.sleep(for: .milliseconds(20))   // let the window draw
                for path in Set((shot.props ?? []).compactMap({ ImportedModel.path($0.asset) })) {
                    do { _ = try await ImportedModel.preload(path).value }
                    catch { summary.problems.append("\(name): model \(URL(fileURLWithPath: path).lastPathComponent) is missing from the picture (\(error.localizedDescription))") }
                }
                var cube: CubeLUT?
                if shot.colour?.mode == .lut, let path = shot.colour?.lutPath { cube = try CubeLUT.load(URL(fileURLWithPath: path)) }
                let width = settings.width, height = height(shot, c, width: width)
                let image: CGImage
                var taken: Int?
                // a fresh renderer per shot: nothing piles up across a long batch
                if let cap = settings.samples {
                    let tracer = try PathTracer(device: device)
                    tracer.finish = true
                    tracer.lut = cube
                    try autoreleasepool { try tracer.start(shot, c, width: width, height: height) }
                    while true {
                        try Task.checkCancellation()
                        let r = try autoreleasepool { try tracer.step() }
                        if r.samples != now.samples {
                            (now.samples, now.part) = (r.samples, min(1, Double(r.samples) / Double(cap)))
                            progress(now)
                        }
                        if r.samples >= cap || (r.samples >= 16 && r.noise <= PathTracer.noiseTarget) { break }
                        try await Task.sleep(for: .milliseconds(2))
                    }
                    image = try autoreleasepool { try tracer.image() }
                    taken = now.samples
                } else {
                    let renderer = try Renderer(device: device)
                    renderer.lut = cube
                    image = try autoreleasepool { try renderer.renderImage(shot, c, view: .monitor, width: width, height: height) }
                }
                try Task.checkCancellation()
                let url = try autoreleasepool {
                    try writeNew(in: folder, name: fileName(i, name)) {
                        try ImageExport.writeStill(image, shot, c, to: $0, samples: taken, slate: settings.slate)
                    }
                }
                summary.written.append(url)
            } catch is CancellationError {
                summary.cancelled = true
                break
            } catch {
                summary.problems.append("\(name): not exported (\(error))")
            }
        }
        return summary
    }
}
