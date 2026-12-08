import AppKit
import Metal
import MetalKit
import Observation
import SetLightCore
import SetLightRender
import simd

enum Selection: Hashable {
    case camera, character, room, light(UUID)
}

enum PendingAction { case new, open }

@MainActor @Observable
final class AppModel {
    let catalog: Catalog
    let dataDir: URL?
    let device: (any MTLDevice)?
    let renderer: Renderer?
    let rendererError: String?

    var document: SceneDocument {
        didSet { if !restoring { history.record(oldValue, document, at: Date.timeIntervalSinceReferenceDate) } }
    }
    private var history = UndoHistory()
    @ObservationIgnored private var restoring = false
    private var savedDocument: SceneDocument
    private(set) var fileURL: URL?
    var selection: Selection? = .camera
    /// Indirect lux at the face, reported by the monitor after each frame.
    var bounceLux = 0.0

    var showInspector = true
    var swapped = false
    var showImporter = false
    var showExporter = false
    var showIssues = false
    var confirmDiscard: PendingAction?
    var errorMessage: String?
    var searchFocusRequest = 0
    var focusedView: ViewKind?
    @ObservationIgnored var viewports: [ViewKind: WeakViewport] = [:]

    init(arguments: [String]) {
        let dir = Self.findDataDir(arguments: arguments)
        let catalog = dir.map { Catalog.load(dataDir: $0) } ?? Catalog()
        self.catalog = catalog
        dataDir = dir
        let scene = SceneFile.defaultScene(catalog)
        document = scene
        savedDocument = scene

        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        var renderer: Renderer?
        var failure: String?
        if let device {
            do { renderer = try Renderer(device: device) } catch { failure = "Renderer failed to start: \(error)" }
        } else {
            failure = "No Metal device."
        }
        self.renderer = renderer
        rendererError = failure
        if dir == nil {
            errorMessage = "No data folder with fixtures/ found. Start in the project folder or pass --data <dir>."
        }
    }

    static func findDataDir(arguments: [String]) -> URL? {
        if let i = arguments.firstIndex(of: "--data"), i + 1 < arguments.count {
            return URL(filePath: arguments[i + 1], directoryHint: .isDirectory)
        }
        var dir = URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
        while true {
            let candidate = dir.appending(path: "data", directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: candidate.appending(path: "fixtures").path) { return candidate }
            if dir.path == "/" { return nil }
            dir = dir.deletingLastPathComponent()
        }
    }

    // MARK: Document

    var title: String { fileURL?.lastPathComponent ?? "Untitled" }

    /// View-only state (orbit, false color) does not count as an edit.
    var hasUnsavedChanges: Bool {
        var a = document, b = savedDocument
        a.orbit = b.orbit
        a.falseColor = b.falseColor
        return a != b
    }

    func request(_ action: PendingAction) {
        if hasUnsavedChanges { confirmDiscard = action } else { perform(action) }
    }

    func perform(_ action: PendingAction) {
        switch action {
        case .new:
            replace(with: SceneFile.defaultScene(catalog), url: nil)
        case .open:
            showImporter = true
        }
    }

    private func replace(with scene: SceneDocument, url: URL?) {
        restoring = true
        document = scene
        restoring = false
        history = UndoHistory()
        savedDocument = scene
        fileURL = url
        selection = .camera
    }

    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let scene = try SceneFile.decode(Data(contentsOf: url))
            replace(with: scene, url: url)
            if !catalog.cameras.isEmpty, catalog.body(scene.camera) == nil {
                errorMessage = "Camera '\(scene.camera.bodyId)' is not in the camera database. The view uses another sensor until you choose a camera."
            }
        } catch {
            errorMessage = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func save() {
        guard let url = fileURL else { showExporter = true; return }
        do {
            try SceneFile.encode(document).write(to: url, options: .atomic)
            savedDocument = document
        } catch {
            errorMessage = "Could not save \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func didExport(to url: URL) {
        fileURL = url
        savedDocument = document
    }

    // MARK: Undo

    /// A drag in progress: all its changes become one undo step.
    func editGesture(_ active: Bool) { history.hold(active) }

    var canUndo: Bool { !history.undo.isEmpty }
    var canRedo: Bool { !history.redo.isEmpty }

    /// While text is being edited, ⌘Z belongs to the field editor.
    func undo(redo: Bool = false) {
        if let text = NSApp.keyWindow?.firstResponder as? NSText, let manager = text.undoManager,
           redo ? manager.canRedo : manager.canUndo {
            if redo { manager.redo() } else { manager.undo() }
            return
        }
        guard let next = redo ? history.redo(from: document) : history.undo(from: document) else { return }
        restoring = true
        document = next
        restoring = false
        if case .light = selection, selectedLight == nil { selection = .camera }
    }

    // MARK: Lookups

    var body: CameraBody? { catalog.body(document.camera) }
    var sensor: SensorMode? { body?.modes.first { $0.name == document.camera.sensorMode } ?? body?.modes.first }
    var lens: LensSeries? { catalog.lens(document.camera) }
    func fixture(_ id: String) -> FixtureSpec? { catalog.fixtures.first { $0.id == id } }
    var selectedLight: LightInstance? {
        guard case .light(let id) = selection else { return nil }
        return document.lights.first { $0.id == id }
    }

    var facePoint: SIMD3<Double> { document.character.facePoint(catalog) }

    // MARK: Edits

    func setBody(_ id: String) {
        guard let body = catalog.cameras.first(where: { $0.id == id }) else { return }
        document.camera.bodyId = id
        if !body.modes.contains(where: { $0.name == document.camera.sensorMode }) {
            document.camera.sensorMode = body.modes.first?.name ?? ""
        }
    }

    func setLens(_ id: String) {
        guard let lens = catalog.lenses.first(where: { $0.id == id }) else { return }
        var camera = document.camera
        camera.lensId = id
        if !lens.focalsMm.contains(camera.focalMm) {
            camera.focalMm = lens.focalsMm.min { abs($0 - camera.focalMm) < abs($1 - camera.focalMm) } ?? camera.focalMm
        }
        camera.tStop = max(camera.tStop, lens.tStop)
        document.camera = camera
    }

    func updateLight(_ id: UUID, _ change: (inout LightInstance) -> Void) {
        guard let i = document.lights.firstIndex(where: { $0.id == id }) else { return }
        change(&document.lights[i])
    }

    func addLight(_ f: FixtureSpec) {
        // Successive lights step around the character so they do not stack.
        let angle = (45 + Double(document.lights.count % 8) * -90 + Double(document.lights.count / 4) * 20) * .pi / 180
        let c = document.character.position
        var light = LightInstance(fixtureId: f.id, name: f.model,
                                  position: SIMD3(c.x + 2 * sin(angle), 2.2, c.z + 2 * cos(angle)))
        Self.aim(&light, at: facePoint)
        document.lights.append(light)
        selection = .light(light.id)
    }

    func deleteSelectedLight() {
        guard case .light(let id) = selection else { return }
        document.lights.removeAll { $0.id == id }
        selection = .camera
    }

    static func aim(_ light: inout LightInstance, at target: SIMD3<Double>) {
        let a = ViewMath.angles(from: light.position, to: target)
        light.yawDeg = a.yaw
        light.tiltDeg = a.pitch
    }

    func aimSelectedLight() {
        guard case .light(let id) = selection else { return }
        let target = facePoint
        updateLight(id) { Self.aim(&$0, at: target) }
    }

    func aimCameraAtCharacter() {
        let a = ViewMath.angles(from: document.camera.position, to: facePoint)
        document.camera.yawDeg = a.yaw
        document.camera.pitchDeg = a.pitch
    }

    func focusOnCharacter() {
        document.camera.focusM = simd_distance(document.camera.position, facePoint)
    }

    // MARK: Keyboard

    func focus(_ kind: ViewKind) {
        guard let view = viewports[kind]?.view else { return }
        view.window?.makeFirstResponder(view)
    }

    /// Unmodified keys. Returns false while text is being edited or a sheet is up.
    func handleKey(code: UInt16, characters: String?, flags: NSEvent.ModifierFlags) -> Bool {
        guard let window = NSApp.keyWindow, window.sheetParent == nil, window.attachedSheet == nil,
              !(window.firstResponder is NSText), flags.subtracting(.shift).isEmpty else { return false }
        if characters?.lowercased() == "f" {
            document.falseColor.toggle()
            return true
        }
        if code == 51 || code == 117, selectedLight != nil {   // delete, forward delete
            deleteSelectedLight()
            return true
        }
        // Arrows nudge the selection on the floor while the third eye has focus.
        let steps: [UInt16: SIMD3<Double>] = [123: [-1, 0, 0], 124: [1, 0, 0], 125: [0, 0, 1], 126: [0, 0, -1]]
        if focusedView == .thirdEye, let step = steps[code] {
            let delta = step * (flags.contains(.shift) ? 0.01 : 0.1)
            switch selection {
            case .camera: document.camera.position += delta
            case .character: document.character.position += delta
            case .light(let id): updateLight(id) { $0.position += delta }
            case .room, nil: return false
            }
            return true
        }
        return false
    }
}

struct WeakViewport {
    weak var view: MTKView?
}
