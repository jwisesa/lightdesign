import Foundation
import Metal
import SetLightCore
import SetLightRender

@MainActor
enum Headless {
    private struct Failure: Error, CustomStringConvertible { let description: String }

    /// `arguments` excludes the executable path.
    static func run(arguments: [String]) -> Int32 {
        do {
            try execute(arguments)
            return 0
        } catch let error as PathTracer.Failure {
            FileHandle.standardError.write(Data("error: --realistic: \(error)\n".utf8))
            return 2
        } catch {
            FileHandle.standardError.write(Data("error: \(error)\n".utf8))
            return 1
        }
    }

    private static func execute(_ args: [String]) throws {
        var options: [String: String] = [:]
        var i = 0
        while i < args.count {
            let key = args[i]
            guard ["--render", "--write-default-scene", "--view", "--size", "--out", "--data", "--plan", "--still", "--location", "--frames", "--equipment", "--realistic"].contains(key) else {
                throw Failure(description: "unknown argument \(key)")
            }
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { throw Failure(description: "\(key) needs a value") }
            options[key] = args[i + 1]
            i += 2
        }

        guard let dataDir = options["--data"].map({ URL(fileURLWithPath: $0) }) ?? findData() else {
            throw Failure(description: "data folder not found; pass --data <dir>")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dataDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw Failure(description: "no data folder at \(dataDir.path)")
        }
        let catalog = Catalog.load(dataDir: dataDir)
        for issue in catalog.issues {
            FileHandle.standardError.write(Data("catalog: \(issue.file): \(issue.message)\n".utf8))
        }

        if let path = options["--write-default-scene"] {
            let url = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try SceneFile.encode(SceneFile.defaultScene(catalog)).write(to: url)
        }
        guard let scenePath = options["--render"] else { return }
        var scene = try SceneFile.decode(Data(contentsOf: URL(fileURLWithPath: scenePath)))
        if let id = options["--location"] {
            guard let preset = catalog.locations.first(where: { $0.id == id }) else { throw Failure(description: "no location \(id)") }
            scene.apply(preset)
        }
        if let plan = options["--plan"] {
            let title = URL(fileURLWithPath: scenePath).lastPathComponent
            try PlanExport.write(FloorPlan(scene, catalog, title: title), to: URL(fileURLWithPath: plan))
        }
        if let path = options["--equipment"] {
            try Data(Equipment.csv(scene, catalog).utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        if options["--plan"] != nil || options["--equipment"] != nil, options["--out"] == nil, options["--still"] == nil { return }
        guard let view = ViewKind(rawValue: options["--view"] ?? "monitor") else {
            throw Failure(description: "--view must be monitor or thirdEye")
        }
        let size = (options["--size"] ?? "1920x1080").split(separator: "x").compactMap { Int($0) }
        guard size.count == 2, size.allSatisfy({ (1...16384).contains($0) }) else {
            throw Failure(description: "--size must be WIDTHxHEIGHT")
        }
        var frames: ClosedRange<Int>?
        if let text = options["--frames"] {
            let ends = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            guard ends.count == 2, let a = ends[0], let b = ends[1], a >= 0, a <= b, b < 100_000 else {
                throw Failure(description: "--frames must be FIRST-LAST")
            }
            guard scene.animation != nil else { throw Failure(description: "--frames needs a scene with animation") }
            guard options["--out"] != nil else { throw Failure(description: "--frames needs --out <dir>") }
            frames = a...b
        }
        guard options["--out"] != nil || options["--still"] != nil else { throw Failure(description: "--out or --still is required") }
        var realistic: Int?
        if let text = options["--realistic"] {
            guard let n = Int(text), (1...65_536).contains(n), options["--still"] != nil else {
                throw Failure(description: "--realistic needs a sample cap and --still")
            }
            realistic = n
        }
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure(description: "no Metal device") }
        if realistic != nil, !PathTracer.isSupported(device) { throw PathTracer.Failure.unsupported }
        let renderer = try Renderer(device: device)
        if let frames, let out = options["--out"], let fps = scene.animation?.fps {
            let dir = URL(fileURLWithPath: out, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for n in frames {
                let image = try renderer.renderImage(scene.sample(at: Double(n) / fps), catalog, view: view, width: size[0], height: size[1])
                try ImageExport.writePNG(image, to: dir.appendingPathComponent(String(format: "frame_%04d.png", n)))
            }
        } else if let out = options["--out"] {
            let image = try renderer.renderImage(scene, catalog, view: view, width: size[0], height: size[1])
            try ImageExport.writePNG(image, to: URL(fileURLWithPath: out))
        }
        if let still = options["--still"] {
            if let cap = realistic {
                let tracer = try PathTracer(device: device)
                try tracer.start(scene, catalog, width: size[0], height: size[1])
                let began = Date()
                let r = try tracer.run(cap: cap)
                print(String(format: "path traced %d samples, noise %.1f%%, %.1f s", r.samples, r.noise * 100, Date().timeIntervalSince(began)))
                try ImageExport.writeStill(tracer.image(), scene, catalog, to: URL(fileURLWithPath: still), samples: r.samples)
            } else {
                let image = try renderer.renderImage(scene, catalog, view: .monitor, width: size[0], height: size[1])
                try ImageExport.writeStill(image, scene, catalog, to: URL(fileURLWithPath: still))
            }
        }
    }

    /// Search upward from the current directory for data/fixtures.
    private static func findData() -> URL? {
        var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        while true {
            let data = dir.appendingPathComponent("data")
            if FileManager.default.fileExists(atPath: data.appendingPathComponent("fixtures").path) { return data }
            if dir.path == "/" { return nil }
            dir.deleteLastPathComponent()
        }
    }
}
