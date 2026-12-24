import Foundation
import Metal
import simd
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
            guard ["--render", "--write-default-scene", "--view", "--size", "--out", "--data", "--plan", "--still", "--location", "--frames", "--equipment", "--realistic", "--view-mode", "--white-balance", "--curve", "--display", "--lut", "--recording", "--noise", "--lens-character", "--flare", "--blades", "--scene", "--setup", "--batch", "--width", "--info-bar", "--shot-list", "--animatic"].contains(key) else {
                throw Failure(description: "unknown argument \(key)")
            }
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { throw Failure(description: "\(key) needs a value") }
            options[key] = args[i + 1]
            i += 2
        }

        guard let dataDir = options["--data"].map({ URL(fileURLWithPath: $0) }) ?? AppModel.findDataDir(arguments: []) else {
            throw Failure(description: "data folder not found; pass --data <dir>")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dataDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw Failure(description: "no data folder at \(dataDir.path)")
        }
        let catalog = Catalog.loadExtended(dataDir: dataDir)
        for issue in catalog.issues {
            FileHandle.standardError.write(Data("catalog: \(issue.file): \(issue.message)\n".utf8))
        }

        if let path = options["--write-default-scene"] {
            let url = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try SceneFile.encode(SceneFile.newScene(catalog)).write(to: url)
        }
        // --scene <id> [--setup <id>] works on the default scene, or on top of a --render file
        let scenePath = options["--render"]
        guard scenePath != nil || options["--scene"] != nil || options["--setup"] != nil else { return }
        var scene = try scenePath.map { try SceneFile.decode(Data(contentsOf: URL(fileURLWithPath: $0))) } ?? SceneFile.newScene(catalog)
        if let id = options["--location"] {
            guard let preset = catalog.locations.first(where: { $0.id == id }) else { throw Failure(description: "no location \(id)") }
            scene.apply(preset)
        }
        if let id = options["--scene"] {
            guard let preset = catalog.scenes.first(where: { $0.id == id }) else { throw Failure(description: "no scene \(id); have \(catalog.scenes.map(\.id).joined(separator: ", "))") }
            scene.apply(preset, catalog)
        }
        if let id = options["--setup"] {
            guard let preset = catalog.scenes.first(where: { $0.id == scene.preset }) else { throw Failure(description: "--setup needs --scene") }
            guard let setup = preset.setups.first(where: { $0.id == id }) else { throw Failure(description: "no setup \(id); have \(preset.setups.map(\.id).joined(separator: ", "))") }
            scene.apply(setup, of: preset, catalog)
        }
        if let plan = options["--plan"] {
            let title = scenePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? catalog.scenes.first { $0.id == scene.preset }?.name ?? "scene"
            let url = URL(fileURLWithPath: plan)
            var frames: [FloorPlan.Frame] = []
            if url.pathExtension.lowercased() != "png" {
                if let device = MTLCreateSystemDefaultDevice() {
                    frames = try PlanExport.frames(scene, catalog, Renderer(device: device))
                } else {
                    FileHandle.standardError.write(Data("note: no Metal device; the plan has no camera frames\n".utf8))
                }
            }
            try PlanExport.write(FloorPlan(scene, catalog, title: title, frames: frames), to: url)
        }
        if let path = options["--shot-list"] {
            let url = URL(fileURLWithPath: path)
            if url.pathExtension.lowercased() == "csv" {
                try Data(ShotList.csv(scene, catalog).utf8).write(to: url, options: .atomic)
            } else {
                guard let device = MTLCreateSystemDefaultDevice() else { throw Failure(description: "no Metal device") }
                let frames = try PlanExport.shotFrames(scene, catalog, Renderer(device: device))
                try PlanExport.write(ShotList.plan(scene, catalog, title: url.deletingPathExtension().lastPathComponent, frames: frames), to: url)
            }
        }
        if let path = options["--equipment"] {
            try Data(Equipment.csv(scene, catalog).utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        if options["--plan"] != nil || options["--equipment"] != nil || options["--shot-list"] != nil, options["--out"] == nil, options["--still"] == nil, options["--batch"] == nil { return }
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
        guard options["--out"] != nil || options["--still"] != nil || options["--batch"] != nil || options["--animatic"] != nil else { throw Failure(description: "--out, --still, --batch or --animatic is required") }
        let infoBar = options["--info-bar"] ?? "on"
        guard ["on", "off"].contains(infoBar) else { throw Failure(description: "--info-bar must be on or off") }
        var realistic: Int?
        if let text = options["--realistic"] {
            guard let n = Int(text), (1...65_536).contains(n), options["--still"] != nil || options["--batch"] != nil else {
                throw Failure(description: "--realistic needs a sample cap and --still or --batch")
            }
            realistic = n
        }
        // Camera colour: --view-mode scene|log|rec709|lut, --lut file.cube, --recording curve/gamut (e.g. slog3/sgamut3), --noise on|off
        var colour = scene.colour ?? ColourSetup()
        if let m = options["--view-mode"] {
            guard ColourView(rawValue: m) != nil else { throw Failure(description: "--view-mode must be scene, log, rec709 or lut") }
            colour.view = m
        }
        if let r = options["--recording"] { colour.recording = r }
        if let n = options["--noise"] {
            guard ["on", "off"].contains(n) else { throw Failure(description: "--noise must be on or off") }
            colour.noise = n == "on"
        }
        if let d = options["--display"] {
            guard DisplayPrimaries(rawValue: d) != nil else { throw Failure(description: "--display must be srgb, p3 or rec2020") }
            colour.display = d == DisplayPrimaries.srgb.rawValue ? nil : d
        }
        // --white-balance K, --curve soft|aces
        if let w = options["--white-balance"] {
            guard let k = Double(w), (2000...15000).contains(k) else { throw Failure(description: "--white-balance must be 2000...15000") }
            colour.whiteBalanceK = k
        }
        if let c = options["--curve"] {
            guard ["soft", "aces"].contains(c) else { throw Failure(description: "--curve must be soft or aces") }
            colour.curve = c == "soft" ? c : nil
        }
        if let l = options["--lut"] { colour.lutPath = l }
        // Lens character: --lens-character on|off|auto, --flare 0...1, --blades N (comparison renders: straight blades, always shown)
        var lensSetup = scene.lensSetup ?? LensSetup()
        if let m = options["--lens-character"] {
            guard ["on", "off", "auto"].contains(m) else { throw Failure(description: "--lens-character must be on, off or auto") }
            lensSetup.enabled = m == "auto" ? nil : m == "on"
        }
        if let f = options["--flare"] {
            guard let v = Double(f), (0...1).contains(v) else { throw Failure(description: "--flare must be 0...1") }
            lensSetup.flare = v
        }
        if let b = options["--blades"] {
            guard let v = Int(b), (3...24).contains(v) else { throw Failure(description: "--blades must be 3...24") }
            lensSetup.blades = v
            if options["--lens-character"] == nil { lensSetup.enabled = true }
        }
        if lensSetup != LensSetup() { scene.lensSetup = lensSetup }
        var cube: CubeLUT?
        if let path = colour.lutPath, colour.mode == .lut || options["--lut"] != nil {
            do { cube = try CubeLUT.load(URL(fileURLWithPath: path)) }
            catch { throw Failure(description: "LUT \(path): \(error)") }
        }
        if colour.mode == .lut, cube == nil { throw Failure(description: "--view-mode lut needs --lut file.cube") }
        if colour != ColourSetup() { scene.colour = colour }
        if let b = catalog.cameras.first(where: { $0.id == scene.camera.bodyId }), colour.mode != .scene,
           catalog.colour.effectiveView(colour, body: b.id, lutLoaded: cube != nil) == .scene {
            FileHandle.standardError.write(Data("note: \(b.brand) \(b.model) cannot show \(colour.mode.label) with this recording (no log data, no formula, UNVERIFIED curve or no LUT); rendering Scene\n".utf8))
        }
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure(description: "no Metal device") }
        if realistic != nil, !PathTracer.isSupported(device) { throw PathTracer.Failure.unsupported }
        let renderer = try Renderer(device: device)
        renderer.lut = cube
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
            if options["--scene"] != nil { print(faceMeter(scene, catalog, renderer)) }
        }
        // --animatic <file.mp4>: the timeline as a movie, --width wide
        if let path = options["--animatic"] {
            guard let width = Int(options["--width"] ?? "1280"), (64...3840).contains(width) else { throw Failure(description: "--width must be 64...3840") }
            var done: Result<Void, any Error>?
            Task {
                do { try await Animatic.write(scene, catalog, device: device, lut: cube, width: width, to: URL(fileURLWithPath: path)); done = .success(()) }
                catch { done = .failure(error) }
            }
            while done == nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            try done!.get()
        }
        // --batch <dir>: every shot of the scene to its own file
        if let dir = options["--batch"] {
            guard let width = Int(options["--width"] ?? "1920"), (64...16384).contains(width) else { throw Failure(description: "--width must be 64...16384") }
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let settings = BatchExport.Settings(width: width, samples: realistic, slate: infoBar == "on")
            var result: BatchExport.Summary?
            Task { result = await BatchExport.run(scene, catalog, device: device, shots: Array(0..<scene.shotCount), folder: folder, settings: settings) }
            while result == nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            for url in result!.written { print(url.path) }
            if !result!.problems.isEmpty { throw Failure(description: result!.problems.joined(separator: "\n")) }
        }
        if let still = options["--still"] {
            if let cap = realistic {
                let tracer = try PathTracer(device: device)
                tracer.finish = true
                tracer.lut = cube
                try tracer.start(scene, catalog, width: size[0], height: size[1])
                let began = Date()
                let r = try tracer.run(cap: cap)
                print(String(format: "path traced %d samples, noise %.1f%%, %.1f s", r.samples, r.noise * 100, Date().timeIntervalSince(began)))
                try ImageExport.writeStill(tracer.image(), scene, catalog, to: URL(fileURLWithPath: still), samples: r.samples, slate: infoBar == "on")
            } else {
                let image = try renderer.renderImage(scene, catalog, view: .monitor, width: size[0], height: size[1])
                try ImageExport.writeStill(image, scene, catalog, to: URL(fileURLWithPath: still), slate: infoBar == "on")
            }
        }
    }

    /// The light meter at the subject's face, dome to the camera (as the app's readout: direct behind grips and people, plus bounce and sky).
    private static func faceMeter(_ s: SceneDocument, _ c: Catalog, _ renderer: Renderer) -> String {
        let point = s.subjectCharacter.facePoint(c), normal = simd_normalize(s.camera.position - point)
        let bounce = s.bounce ?? true ? renderer.bounceLux(at: point, normal: normal) : 0
        let lux = Photometry.illuminance(at: point, normal: normal, s, c, occluded: true).reduce(bounce + s.skyFill(normal)) { $0 + $1.1 }
        return String(format: "face %.1f lx, %+.2f stop", lux, s.stops(lux: lux))
    }

    /// Search upward from the current directory for data/fixtures.
}
