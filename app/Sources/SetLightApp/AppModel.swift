import AppKit
import Metal
import MetalKit
import Observation
import SetLightCore
import SetLightRender
import UniformTypeIdentifiers
import simd

/// A mouse press in the third eye, from down to up.
struct Press {
    enum Mode { case pending, orbit, pan, dolly, gizmo(GizmoHandle, Selection, from: Ray, start: SceneDocument), pose(PoseHandle, Selection, at: SIMD3<Double>, start: SceneDocument), build, done }
    var mode: Mode
    var start: CGPoint
    var button: Int
    var duplicate = false   // option-drag: copy once the pointer really moves
    var pivot: SIMD3<Double>? = nil   // what was under the pointer at mouse-down: orbit and dolly about it
    var grab: (selection: Selection, point: SIMD3<Double>)? = nil   // a draggable object under the pointer
}

enum PendingAction { case new, open }
enum PhotoSurface { case wall, floor }
/// Working on the set, or choosing the camera, lens and recording settings.
enum Page: String, CaseIterable { case set = "Set", camera = "Camera" }
enum DockTab: String, CaseIterable { case library = "Library", lights = "Lights", scopes = "Scopes" }
enum LibraryKind: String, CaseIterable { case fixtures = "Fixtures", modifiers = "Modifiers", grip = "Grip", people = "People", props = "Props", set = "Set", finishes = "Finishes" }

@MainActor @Observable
final class AppModel {
    private(set) var catalog: Catalog       // reloaded after a character is built
    let dataDir: URL?
    let device: (any MTLDevice)?
    let renderer: Renderer?
    let rendererError: String?

    var document: SceneDocument {
        didSet {
            if !restoring {
                if isPlacing, document.camera != oldValue.camera {   // the new position follows the camera, in the same undo step
                    var next = document
                    next.placePosition(replacing: true, clip: placing!.clip)
                    restoring = true
                    document = next
                    restoring = false
                    playhead = next.cameraKeys.last!.t
                }
                history.record(oldValue, document, at: Date.timeIntervalSinceReferenceDate)
                updateUndoState()
            }
        }
    }
    /// A viewport drag in progress, or the pose being played. Only the two viewports read it (`shown`, `filmed`), so the
    /// panels and toolbar are not rebuilt on every mouse event or frame. Committed to `document` on release or pause.
    var live: SceneDocument?
    var liveOrbit: OrbitState?
    var shown: SceneDocument {
        var s = live ?? document
        if live != nil, isPlacing { s.placePosition(replacing: true, clip: placing!.clip) }
        if let liveOrbit { s.orbit = liveOrbit }
        return s
    }
    /// What the monitor shows: it has no use for the third eye's orbit, which changes with every scroll.
    var filmed: SceneDocument { live ?? document }
    /// A drag is held (viewport, slider or number field): bounce light waits for the release.
    private(set) var interacting = false
    /// The scene as it was when a slider or number drag started. Panels that need not follow the drag read
    /// `panelDocument`: while this is set they do not observe `document`, so they are not rebuilt per step.
    private var held: SceneDocument?
    var panelDocument: SceneDocument { held ?? document }
    @ObservationIgnored private var orbitCommit: Task<Void, Never>?
    @ObservationIgnored private var history = UndoHistory()
    @ObservationIgnored private var restoring = false
    private var savedDocument: SceneDocument
    private(set) var fileURL: URL?
    var selection: Selection? = .camera { didSet { if selection != oldValue { opening = nil } } }
    /// The door or window picked in the selected wall, an index into `room.windows`.
    var opening: Int?
    /// Indirect lux at the face, reported by the monitor after each frame.
    var bounceLux = 0.0

    var page = Page.set
    var dockTab = DockTab.library
    var library = LibraryKind.fixtures
    var showTimeline = UserDefaults.standard.object(forKey: "showTimeline") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTimeline, forKey: "showTimeline") }
    }
    var swapped = false
    /// Where the monitor sits: remembered across launches, not part of the scene.
    var dock = UserDefaults.standard.data(forKey: "monitorDock").flatMap { try? JSONDecoder().decode(MonitorDock.self, from: $0) } ?? MonitorDock() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(dock), forKey: "monitorDock") }
    }
    /// Swapped, the monitor is the large view and cannot be hidden; nor on the camera page.
    var monitorHidden: Bool { dock.hidden && !swapped && page == .set }
    /// Waveform counts of the last monitor frame, `Renderer.scopeSize.width` columns.
    private(set) var waveform: [Int] = []
    nonisolated static let waveformLevels = 64
    @ObservationIgnored private var scopePending = false
    var showImporter = false
    var showExporter = false
    var showIssues = false
    var confirmDiscard: PendingAction?
    var errorMessage: String?
    var lutSummary: String?     // the loaded .cube, for the camera inspector
    var lutMessage: String?     // why the last .cube was refused
    private(set) var lutRevision = 0   // the renderer's LUT changed: the monitor must redraw
    func setLUT(_ cube: CubeLUT?) { renderer?.lut = cube; lutRevision += 1 }
    var searchWanted = false   // the library takes the keyboard when it next appears
    var tool = GizmoTool.move {
        didSet {
            if tool == .build, oldValue != .build { enterBuild(from: oldValue) }
            if tool != .build, oldValue == .build { leaveBuild() }
            if tool == .pose { beginPosing() } else { (poseHandle, hoverPose) = (nil, nil) }
        }
    }
    var build = BuildState()
    var snapping = false
    var renaming: Selection?
    var activeHandle: GizmoHandle?
    var hoverHandle: GizmoHandle?
    var poseHandle: PoseHandle?   // dragged with the Pose tool
    var hoverPose: PoseHandle?
    var poses = (try? UserPoses.load()) ?? []   // the user's own, for any scene
    @ObservationIgnored var hoverTime = 0.0
    @ObservationIgnored var hoverObject = false
    @ObservationIgnored var scrollAnchor: SIMD3<Double>?   // of the swipe or pinch in progress
    @ObservationIgnored var monitorDrag: (start: CGPoint, document: SceneDocument)?
    @ObservationIgnored var focalScroll = 0.0
    @ObservationIgnored private var framing: Task<Void, Never>?
    @ObservationIgnored var press: Press?
    @ObservationIgnored var spaceDown = false
    @ObservationIgnored var spacePanned = false   // Space was held to pan, so releasing it does not play
    /// View state, never saved: where the timeline is.
    private(set) var playhead = 0.0
    private(set) var playing = false
    /// The camera position "+ Position" just added: which camera, how many positions with it, and the clip length before it.
    /// Until the playhead leaves it or it is retimed, moving the camera moves it and times it again.
    private(set) var placing: (camera: Int, count: Int, clip: Double)?
    var isPlacing: Bool {
        guard let placing, placing.camera == document.activeCamera, !playing else { return false }
        let keys = document.cameraKeys
        return keys.count == placing.count && abs(keys[keys.count - 1].t - playhead) < 1e-6
    }
    @ObservationIgnored private var playback: Task<Void, Never>?
    @ObservationIgnored var thirdEyeSize = CGSize(width: 16, height: 9)
    var focusedView: ViewKind?
    @ObservationIgnored var viewports: [ViewKind: WeakViewport] = [:]

    init(arguments: [String]) {
        let dir = Self.findDataDir(arguments: arguments)
        var catalog = dir.map { Catalog.loadExtended(dataDir: $0) } ?? Catalog()
        do { catalog.locations += try UserLocations.load() }
        catch { errorMessage = "Saved locations are unreadable (\(UserLocations.url.path)): \(error.localizedDescription)" }
        self.catalog = catalog
        dataDir = dir
        let scene = SceneFile.newScene(catalog)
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

    nonisolated static func findDataDir(arguments: [String]) -> URL? {
        if let i = arguments.firstIndex(of: "--data"), i + 1 < arguments.count {
            return URL(filePath: arguments[i + 1], directoryHint: .isDirectory)
        }
        // from the working folder, then from the app's own folder (a double-clicked .app starts in "/")
        for start in [URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory), Bundle.main.bundleURL] {
            var dir = start
            while true {
                let candidate = dir.appending(path: "data", directoryHint: .isDirectory)
                if FileManager.default.fileExists(atPath: candidate.appending(path: "fixtures").path) { return candidate }
                if dir.path == "/" { break }
                dir = dir.deletingLastPathComponent()
            }
        }
        return nil
    }

    // MARK: Document

    var title: String { fileURL?.lastPathComponent ?? "Untitled" }

    /// View-only state (orbit, false color, the playhead's pose) does not count as an edit.
    var hasUnsavedChanges: Bool { differsFromSaved(document) }
    func differsFromSaved(_ scene: SceneDocument) -> Bool {
        // keyed poses compare at time 0, wherever the playhead has put them
        var a = scene.sample(at: 0), b = savedDocument.sample(at: 0)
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
            replace(with: SceneFile.newScene(catalog), url: nil)
        case .open:
            showImporter = true
        }
    }

    private func replace(with scene: SceneDocument, url: URL?) {
        pause()
        (playhead, placing) = (0, nil)
        if tool == .build {   // the old scene's view is not this one's
            build.before?.orbit = nil
            toggleBuild()
        }
        (press, monitorDrag, activeHandle) = (nil, nil, nil)   // a drag in progress was of the old scene
        editGesture(false)
        restoring = true
        document = scene
        restoring = false
        history = UndoHistory()
        updateUndoState()
        (live, liveOrbit) = (nil, nil)
        savedDocument = scene
        fileURL = url
        selection = .camera
        seek(0)
    }

    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let scene = try SceneFile.decode(Data(contentsOf: url))
            // marked as loading before the first frame, so that no big file is read on the main thread
            for path in Set((scene.props ?? []).compactMap({ ImportedModel.path($0.asset) })) {
                let task = ImportedModel.preload(path)
                Task { _ = try? await task.value; modelsLoaded += 1 }
            }
            replace(with: scene, url: url)
            if !catalog.cameras.isEmpty, catalog.body(scene.camera) == nil {
                errorMessage = "Camera '\(scene.camera.bodyId)' is not in the camera database. The view uses another sensor until you choose a camera."
            } else if !catalog.lenses.isEmpty, catalog.lens(scene.camera) == nil {
                errorMessage = "Lens '\(scene.camera.lensId)' is not in the lens database. The view shows \(num(scene.camera.focalMm, 0)) mm without squeeze until you choose a lens."
            }
        } catch {
            errorMessage = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func save() {
        guard let url = fileURL else { showExporter = true; return }
        // encode is empty only if a number is not finite: never write that over the file
        let data = SceneFile.encode(document)
        guard !data.isEmpty else { errorMessage = "Could not save \(url.lastPathComponent): the scene holds an invalid number."; return }
        do {
            try data.write(to: url, options: .atomic)
            savedDocument = document
        } catch {
            errorMessage = "Could not save \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func didExport(to url: URL) {
        fileURL = url
        savedDocument = document
    }

    // MARK: Animation

    /// Moves the playhead and poses the camera and character there. Never an undo step.
    func seek(_ t: Double) {
        guard let a = document.animation else { playhead = 0; return }
        if abs(a.snapped(t) - playhead) > 1e-6 { placing = nil }
        playhead = a.snapped(t)
        let posed = document.sample(at: playhead)
        if playing { live = posed; return }   // the panels stay still until it stops
        guard posed != document else { return }
        restoring = true
        document = posed
        restoring = false
    }

    func pause() {
        guard playing else { return }
        playback?.cancel()
        playback = nil
        playing = false
        live = nil
        seek(playhead)
    }

    /// Plays in real time from the playhead, or from the start when it sits at the end. Slow frames are skipped.
    func togglePlay() {
        if playing { return pause() }
        guard let a = document.animation else { return }
        let from = playhead >= a.durationS - 0.5 / a.fps ? 0 : playhead
        let began = ContinuousClock.now
        (playing, placing) = (true, nil)
        playback = Task { [weak self] in
            while !Task.isCancelled, let self, let a = self.document.animation {
                let passed = ContinuousClock.now - began
                let t = from + Double(passed.components.seconds) + Double(passed.components.attoseconds) * 1e-18
                self.seek(t)
                if t >= a.durationS { break }
                try? await Task.sleep(for: .seconds(1 / a.fps))
            }
            if !Task.isCancelled { self?.pause() }
        }
    }

    /// K: a key for the selected camera or character at the playhead.
    func recordKey() -> Bool {
        guard let s = selection, s == .camera || s.isCharacter else { return false }
        pause()
        step { document.recordKey(s, at: playhead) }
        return true
    }

    /// "+ Position": the first press keys the start of the camera's move, every other one adds a position after the last
    /// and goes there. A camera that was already moved is keyed where it stands.
    func addPosition() {
        guard !document.isLocked(.camera) else { return NSSound.beep() }
        commitLive()
        pause()
        selection = .camera
        guard let last = document.cameraKeys.last else {
            step { document.recordKey(.camera, at: 0) }
            return seek(0)
        }
        if document.sample(at: playhead).camera == document.camera { seek(last.t) }
        placing = nil
        let clip = document.animation?.durationS ?? 0
        step { document.placePosition(replacing: false, clip: clip) }
        let keys = document.cameraKeys
        seek(keys.last?.t ?? 0)
        placing = (document.activeCamera, keys.count, clip)
    }

    /// Looks through another camera, posed where its own keys have it at the playhead.
    func switchCamera(_ i: Int) {
        pause()
        placing = nil
        document.selectCamera(i)
        seek(playhead)
    }

    /// Dragging a key on the timeline. Returns where it ended up.
    func moveKeys(camera: Bool, from: Double, to: Double) -> Double {
        pause()
        placing = nil
        var result = from
        step { result = document.moveKeys(camera: camera, from: from, to: to) }
        seek(playhead)
        return result
    }

    /// Not shorter than the last key.
    func setDuration(_ seconds: Double) {
        guard var a = document.animation, seconds.isFinite else { return }
        pause()
        placing = nil
        a.durationS = max(seconds, a.camera.last?.t ?? 0, a.character.last?.t ?? 0)
        step { document.animation = a.sanitised }
        seek(playhead)
    }

    private var cameraKeyAtPlayhead: Int? {
        document.animation?.camera.firstIndex { ($0.cam ?? 0) == document.activeCamera && abs($0.t - playhead) < 1e-6 }
    }
    var easeAtPlayhead: Ease? { cameraKeyAtPlayhead.flatMap { document.animation?.camera[$0].ease } }
    func setEase(_ ease: Ease) {
        guard let i = cameraKeyAtPlayhead else { return }
        step { document.animation?.camera[i].ease = ease }
    }

    func spaceReleased() {
        if spaceDown && !spacePanned { togglePlay() }
        (spaceDown, spacePanned) = (false, false)
    }

    // MARK: Shots

    /// One undo step. Leaves from the start of the shot's animation, so the stored pose is not wherever the playhead was.
    func editShots(_ change: (inout SceneDocument) -> Void) {
        commitLive()
        pause()
        seek(0)
        step { change(&document) }
        playhead = 0
        seek(0)
        dropStaleSelection()
        (meterPoint, swapNote) = (nil, nil)
    }

    // MARK: Undo

    /// A drag in progress: all its changes become one undo step.
    func editGesture(_ active: Bool) {
        history.hold(active)
        interacting = active
        held = active ? document : nil
        updateUndoState()
    }

    // stored, and written only on change: the toolbar must not rebuild on every edit
    private(set) var canUndo = false
    private(set) var canRedo = false
    private func updateUndoState() {
        if canUndo != !history.undo.isEmpty { canUndo.toggle() }
        if canRedo != !history.redo.isEmpty { canRedo.toggle() }
    }

    /// Puts the dragged scene and view into the document.
    func commitLive() {
        framing?.cancel()
        orbitCommit?.cancel()
        if !playing, let next = live { live = nil; document = next }
        if let o = liveOrbit { liveOrbit = nil; document.orbit = o }
    }

    /// Orbit, pan and zoom. Scrolling has no end event, so it commits after a pause.
    func navigate(_ orbit: OrbitState, held: Bool) {
        framing?.cancel()
        liveOrbit = orbit
        orbitCommit?.cancel()
        guard !held else { return }
        orbitCommit = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { self?.commitLive() }
        }
    }

    /// While text is being edited, ⌘Z belongs to the field editor.
    func undo(redo: Bool = false) {
        if let text = NSApp.keyWindow?.firstResponder as? NSText, let manager = text.undoManager,
           redo ? manager.canRedo : manager.canUndo {
            if redo { manager.redo() } else { manager.undo() }
            return
        }
        if tool == .build, redo { build.chain = [] } else if tool == .build, undoCorner() { return }
        guard let next = redo ? history.redo(from: document) : history.undo(from: document) else { return }
        restoring = true
        document = next
        restoring = false
        if let p = placing {   // the playhead stays on the position being placed, or goes back to the one before
            playhead = document.cameraKeys.last?.t ?? 0
            if document.cameraKeys.count != p.count { placing = nil }
        }
        updateUndoState()
        dropStaleSelection()
    }

    private func dropStaleSelection() {
        opening = nil
        if case .wall = selection, selectedWall == nil { selection = nil }
        if case .light = selection, selectedLight == nil { selection = .camera }
        if case .prop = selection, selectedProp == nil { selection = .camera }
        if case .grip = selection, selectedGrip == nil { selection = .camera }
        if case .person = selection, selectedCharacter == nil { selection = .camera }
    }

    /// One discrete edit, one undo step, never merged with a neighbour.
    func step(_ change: () -> Void) {
        if interacting { return change() }   // inside a drag: part of that drag's one step
        history.hold(true)
        change()
        history.hold(false)
        updateUndoState()
    }

    /// Esc during a gizmo drag: back to the start, with no undo entry.
    func cancelDrag() -> Bool {
        switch press?.mode {
        case .gizmo, .pose: break
        default: return false
        }
        press?.mode = .done
        (activeHandle, poseHandle) = (nil, nil)
        live = nil
        interacting = false
        held = nil
        defer { updateUndoState() }
        if var before = history.cancel() {
            (before.orbit, before.falseColor) = (document.orbit, document.falseColor)
            restoring = true
            document = before
            restoring = false
            dropStaleSelection()
        }
        return true
    }

    /// Lights, props and grips can be copied and removed.
    var canDelete: Bool { canDuplicate || selectedWall != nil }
    var canDuplicate: Bool { selectedLight != nil || selectedProp != nil || selectedGrip != nil || selectedCharacter != nil }

    var selectedCharacter: Mannequin? { selection.flatMap { document.who($0) } }

    // MARK: Characters

    /// A new character: on the dropped floor point, else 0.8 m to the right of the subject in the camera's view. One undo step.
    func addCharacter(_ id: String, at floor: SIMD3<Double>? = nil) {
        step {
            var m = Mannequin()
            m.characterId = id.isEmpty ? nil : id
            let yaw = document.camera.yawDeg * .pi / 180, subject = document.subjectCharacter
            m.position = floor ?? SIMD3(subject.position.x + 0.8 * cos(yaw), 0, subject.position.z + 0.8 * sin(yaw))
            if let s = document.addCharacter(m) { selection = s }
        }
    }

    // MARK: Sitting

    /// "character|prop" pairs the user said no to.
    var declinedSeats: Set<String> = []

    var seatOffer: (who: Selection, seat: Seat)? {
        guard !interacting, let s = selection, !shown.isHidden(s), !shown.isLocked(s), let seat = shown.seatOffer(s, catalog),
              !declinedSeats.contains("\(s.key)|\(seat.prop)") else { return nil }
        return (s, seat)
    }

    func sit(_ s: Selection, on seat: Seat) { step { document.sit(s, on: seat, catalog) } }
    func standUp(_ s: Selection) {
        // do not offer the same seat straight back
        if let prop = document.who(s)?.seatProp { declinedSeats.insert("\(s.key)|\(prop)") }
        step { document.standUp(s) }
    }

    func arrangeConversation(seated: Bool) {
        step {
            let s = selection.flatMap { document.who($0) == nil ? nil : $0 } ?? document.subjectSelection
            // a second person of someone else than the first, else the mannequin
            let used = document.who(s)?.asset(catalog)?.person
            var partner = Mannequin()
            partner.characterId = catalog.people.first { $0[0].person != used && $0[0].group == "Adults" }?[0].id
            document.arrangeConversation(s, partner: partner, seated: seated)
            selection = s
        }
    }

    func duplicateSelected() {
        step {
            switch selection {
            case .light(let id): if let copy = document.duplicateLight(id) { selection = .light(copy) }
            case .prop(let id):
                if let copy = document.duplicateProp(id) {
                    document.updateProp(copy) { $0.position = catalog.clamped($0, in: document.room) }
                    selection = .prop(copy)
                }
            case .grip(let id): if let copy = document.duplicateGrip(id) { selection = .grip(copy) }
            case .character, .person: if let copy = selection.flatMap({ document.duplicateCharacter($0) }) { selection = copy }
            default: break
            }
        }
    }

    // MARK: Modifiers and grip

    var selectedGrip: GripInstance? {
        guard case .grip(let id) = selection else { return nil }
        return document.gripItem(id)
    }

    /// Facing the character; without a drop point, a step to its camera-right. One undo step.
    func addGrip(_ m: Modifier, at floor: SIMD3<Double>? = nil) {
        let spot = floor ?? document.subjectCharacter.position + SIMD3(1.3 + 0.2 * Double(document.grip?.count ?? 0), 0, 0.4)
        let target = facePoint
        step { if let id = document.addGrip(m, at: spot, facing: target) { selection = .grip(id) } }
    }

    func toggleModifier(_ m: Modifier) {
        guard case .light(let id) = selection else { return }
        step { updateLight(id) { $0.toggle(m, in: catalog) } }
    }

    // MARK: Location and props

    var selectedProp: PropInstance? {
        guard case .prop(let id) = selection else { return nil }
        return document.prop(id)
    }

    func applyLocation(_ preset: LocationPreset) {
        step { document.apply(preset) }
        dropStaleSelection()
    }

    var showNewLocation = false

    /// Takes a saved location off the list; scenes already built from it keep their room.
    func deleteLocation(_ id: String) {
        do {
            try UserLocations.delete(id)
            catalog.locations.removeAll { $0.id == id }
        } catch { errorMessage = "The location was not deleted: \(error.localizedDescription)" }
    }
    // The reference photo is a view aid: not saved with the scene, not in stills.
    private(set) var photo: CGImage?
    var photoOpacity = 0.5
    var photoPick: PhotoSurface?

    func applyTemplate(_ t: RoomTemplate) {
        if let problem = buildProblem { errorMessage = problem; return }
        build.chain = []
        var next = document
        guard next.apply(t) else { errorMessage = "A wall is locked. Unlock it to change the room."; return }
        step { document = next }
        dropStaleSelection()
        frameAll()
    }

    /// The whole set but its lights, camera and people, for this and any other scene. The same name replaces the older one.
    func saveSet(name: String, to url: URL = UserLocations.url) {
        let preset = document.savedSet(name: name)
        do { catalog.locations = catalog.locations.filter { !$0.id.hasPrefix("user-") } + (try UserLocations.save(preset, to: url)) }
        catch { errorMessage = "Set not saved: \(error.localizedDescription)" }
    }

    /// Saves the room as a named preset and applies it (one undo step).
    func createLocation(name: String, room: Room) {
        let preset = LocationPreset.custom(name: name, room: room)
        do { try UserLocations.save(preset) }
        catch { errorMessage = "Location not saved: \(error.localizedDescription)"; return }
        catalog.locations.removeAll { $0.id.hasPrefix("user-") && $0.name == name }
        catalog.locations.append(preset)
        applyLocation(preset)
    }

    /// A room matched to a photo: saved like any location, with the active camera where the photo was taken.
    func createLocation(name: String, match: PhotoMatch, photo url: URL, size: CGSize) {
        createLocation(name: name, room: match.room)
        guard catalog.locations.contains(where: { $0.name == name }) else { return }   // not saved; already reported
        let picture = catalog.imageSensor(document.camera)
        step {
            document.camera.position = match.position
            (document.camera.yawDeg, document.camera.pitchDeg, document.camera.rollDeg) = (match.yawDeg, match.pitchDeg, match.rollDeg)
            document.camera.focalMm = match.focalMm(image: size, sensorWidthMm: picture.widthMm, sensorHeightMm: picture.heightMm)
        }
        loadPhoto(url)
    }

    @discardableResult
    func loadPhoto(_ url: URL) -> Bool {
        guard let image = referencePhoto(url) else { errorMessage = "Could not read the picture \(url.lastPathComponent)."; return false }
        (photo, photoPick) = (image, nil)
        return true
    }

    func removePhoto() { (photo, photoPick) = (nil, nil) }

    func choosePhoto() -> Bool { pick(Backdrop.extensions).map { loadPhoto($0) } ?? false }

    /// The colour at `unit` becomes the picked surface's tint and reflectance (the photo's lighting is in it).
    func pickPhotoColour(at unit: CGPoint) {
        guard let photo, let surface = photoPick, let c = PhotoSample.colour(photo, at: unit) else { return }
        let albedo = min(max(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z, 0.03), 0.9)
        step {
            switch surface {
            case .wall: (document.room.wallColor, document.room.wallAlbedo) = ([c.x, c.y, c.z], albedo)
            case .floor: (document.room.floorColor, document.room.floorAlbedo) = ([c.x, c.y, c.z], albedo)
            }
        }
        photoPick = nil
    }

    /// The scene preset last applied, if any.
    var scenePreset: ScenePreset? { catalog.scenes.first { $0.id == panelDocument.preset } }

    func applyScene(_ preset: ScenePreset) {
        step { document.apply(preset, catalog) }
        dropStaleSelection()
    }

    func applySetup(_ setup: ScenePreset.Setup) {
        guard let preset = scenePreset else { return }
        step { document.apply(setup, of: preset, catalog) }
        dropStaleSelection()
    }

    /// At the room centre, or on the dropped floor point.
    func addProp(_ asset: String, at floor: SIMD3<Double>? = nil) {
        step {
            let id = document.addProp(asset)
            if let floor { updateProp(id) { $0.position = floor } }
            selection = .prop(id)
        }
    }

    // MARK: Catalog drag and drop

    /// Row payloads: a fixture id, or "mod:", "prop:", "char:", "open:", "finish:", "room:" or "saved:" and an id. Anything else is ignored.
    func dropName(_ payload: String) -> String? {
        let (kind, id) = Self.split(payload)
        switch kind {
        case "mod": return catalog.modifier(id).flatMap { $0.isGrip ? $0.name : nil }
        case "prop": return catalog.propIds.contains(id) ? catalog.propName(id) : nil
        case "open": return Self.openingKind(payload)?.name
        case "finish": return material(payload)?.name
        case "room": return RoomTemplate.all.first { $0.id == id }?.name
        case "saved": return catalog.locations.first { $0.id == id }?.name
        case "char": return id.isEmpty ? "Mannequin" : catalog.characters.first { $0.id == id }?.name
        default: return fixture(id)?.model
        }
    }

    func drop(_ payload: String, at floor: SIMD3<Double>) {
        guard dropName(payload) != nil else { return }
        let (kind, id) = Self.split(payload)
        switch kind {
        case "mod": if let m = catalog.modifier(id) { addGrip(m, at: floor) }
        case "prop": addProp(id, at: floor)
        case "char": addCharacter(id, at: floor)
        case "room", "saved": add(payload)
        case "open", "finish": break   // not things that stand on the floor: `dropOpening`, `dropFinish`
        default: if let f = fixture(id) { placeLight(f, at: floor) }
        }
    }

    /// The library's double-click, + and Return: at the usual place. A light modifier goes on or off the selected light.
    func add(_ payload: String) {
        let (kind, id) = Self.split(payload)
        switch kind {
        case "mod":
            guard let m = catalog.modifier(id) else { return }
            if m.isGrip { addGrip(m) } else if let f = selectedFixtureId.flatMap(fixture), m.isForLight, m.fits(f) { toggleModifier(m) } else { NSSound.beep() }
        case "prop":   // beside the subject, not on top of them
            let yaw = document.camera.yawDeg * .pi / 180, p = document.subjectCharacter.position
            addProp(id, at: SIMD3(p.x + 1.2 * cos(yaw), 0, p.z + 1.2 * sin(yaw)))
        case "char": addCharacter(id)
        case "open": if let kind = Self.openingKind(payload) { addOpening(kind) }
        case "finish": if let m = material(payload) { addFinish(m) }
        case "room": if let t = RoomTemplate.all.first(where: { $0.id == id }) { applyTemplate(t) }
        case "saved": if let p = catalog.locations.first(where: { $0.id == id }) { applyLocation(p) }
        default: if let f = fixture(id) { step { addLight(f) } }
        }
    }

    /// What dragging a layer onto the set adds: another of the same.
    func payload(_ s: Selection) -> String? {
        let d = panelDocument
        let p: String? = switch s {
        case .light(let id): d.lights.first { $0.id == id }?.fixtureId
        case .grip(let id): d.gripItem(id).map { "mod:\($0.modifierId)" }
        case .prop(let id): d.prop(id).map { "prop:\($0.asset)" }
        case .character, .person: d.who(s).map { "char:\($0.characterId ?? "")" }
        case .camera, .room, .wall: nil
        }
        return p.flatMap { dropName($0) == nil ? nil : $0 }
    }

    // read from the snapshot, so a drag does not rebuild the library
    private var heldLight: LightInstance? {
        guard case .light(let id) = selection else { return nil }
        return panelDocument.lights.first { $0.id == id }
    }
    var selectedFixtureId: String? { heldLight?.fixtureId }
    var selectedModifiers: [String] { (heldLight?.modifierIds ?? []) + (heldLight?.gelIds ?? []) }

    private static func split(_ payload: String) -> (String, String) {
        for kind in ["mod", "prop", "char", "open", "finish", "room", "saved"] where payload.hasPrefix(kind + ":") { return (kind, String(payload.dropFirst(kind.count + 1))) }
        return ("", payload)
    }

    /// File > Import Model, or a file dropped on the third eye. One undo step; a bad file only shows an error.
    func importModel(_ url: URL, at floor: SIMD3<Double> = .zero) {
        let scoped = url.startAccessingSecurityScopedResource()
        let done = { if scoped { url.stopAccessingSecurityScopedResource() } }
        if Backdrop.extensions.contains(url.pathExtension.lowercased()) { addBackdrop(url, at: floor); return done() }
        let task = ImportedModel.preload(url.standardizedFileURL.path)
        importing.append(url.lastPathComponent)
        Task {
            defer {
                done()
                if let i = importing.firstIndex(of: url.lastPathComponent) { importing.remove(at: i) }
                modelsLoaded += 1
            }
            do {
                let read = try await task.value
                var next = document
                let id = try next.addModel(url, read, at: floor, catalog)
                step { document = next }
                selection = .prop(id)
            } catch {
                errorMessage = "Could not import \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    // MARK: Scan alignment (PHASE3 B): the next third-eye clicks on the selected import

    enum ScanTool { case floor, wall, scale }
    var scanTool: ScanTool? { didSet { scanPoints = [] } }
    var scanPoints: [SIMD3<Double>] = []
    var scanDistanceM = 1.0
    var importing: [String] = []
    var modelsLoaded = 0   // read by the viewports so they redraw when a file arrives

    func scanClick(_ ray: Ray) {
        guard let tool = scanTool, case .prop(let id) = selection, let p = document.prop(id), p.isImport,
              let hit = Scan.hit(ray, p) else { return }
        switch tool {
        case .floor: step { updateProp(id) { Scan.levelFloor(hit, &$0) } }
        case .wall: step { updateProp(id) { Scan.alignWall(hit, &$0) } }
        case .scale:
            if scanPoints.count >= 2 { scanPoints = [] }
            scanPoints.append(hit.point)
            if scanPoints.count == 2 { scanDistanceM = simd_distance(scanPoints[0], scanPoints[1]) }
            return
        }
        scanTool = nil
    }

    func applyScanScale(_ id: UUID) {
        guard scanPoints.count == 2 else { return }
        let (a, b, real) = (scanPoints[0], scanPoints[1], scanDistanceM)
        step { updateProp(id) { Scan.setScale(a, b, realM: real, &$0) } }
        scanTool = nil
    }

    func addBackdrop(_ url: URL, at floor: SIMD3<Double>? = nil, window: Window? = nil) {
        var next = document
        guard let id = window.map({ next.viewOutside($0, image: url) }) ?? next.addBackdrop(url, at: floor == .zero ? nil : floor) else {
            errorMessage = "Could not read the picture \(url.lastPathComponent)."
            return
        }
        step { document = next }
        selection = .prop(id)
    }

    private func pick(_ extensions: [String]) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        return panel.runModal() == .OK ? panel.url : nil
    }

    func chooseBackdrop(window: Window? = nil) {
        if let url = pick(Backdrop.extensions) { addBackdrop(url, window: window) }
    }

    func chooseEnvironment() {
        guard let url = pick(["hdr", "exr"]) else { return }
        guard EnvironmentMap.cached(url.path) != nil else { errorMessage = "Could not read \(url.lastPathComponent)."; return }
        step { document.environment = SkyEnvironment(path: url.standardizedFileURL.path) }
    }

    func chooseModel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImportedModel.extensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { importModel(url) }
    }

    /// Any change to a prop keeps it on the floor and inside the room.
    func updateProp(_ id: UUID, _ change: (inout PropInstance) -> Void) {
        let room = document.room
        document.updateProp(id) { change(&$0); $0.position = catalog.clamped($0, in: room) }
    }

    func toggleHidden(_ s: Selection) { step { document.toggleHidden(s) } }
    func toggleLocked(_ s: Selection) {
        var s = s
        if case .wall = s, document.isLocked(.room) { s = .room }   // it is the room's lock that holds the wall
        step { document.setLocked(s, !document.isLocked(s)) }
    }
    var selectionLocked: Bool { selection.map(document.isLocked) ?? false }
    /// For keys and commands that would move, turn or delete the selection: a locked one only beeps.
    private func refusedByLock() -> Bool {
        if selectionLocked { NSSound.beep() }
        return selectionLocked
    }
    func rename(_ s: Selection, to name: String) { step { document.rename(s, to: name) } }

    // MARK: View (never undoable)

    /// 200 ms ease-out, instant with Reduce Motion. Any input stops it where it is.
    private func frame(_ box: Bounds) {
        commitLive()
        let from = document.orbit
        let to = Navigate.frame(from, box, aspect: thirdEyeSize.width / max(thirdEyeSize.height, 1))
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { document.orbit = to; return }
        framing = Task { [weak self] in
            for i in 1...12 {
                try? await Task.sleep(for: .seconds(1.0 / 60))
                guard !Task.isCancelled, let self else { return }
                let k = 1 - pow(1 - Double(i) / 12, 3)
                var o = to
                o.target = from.target + (to.target - from.target) * k
                o.distanceM = from.distanceM + (to.distanceM - from.distanceM) * k
                if i < 12 { self.liveOrbit = o } else { self.liveOrbit = nil; self.document.orbit = to }
            }
        }
    }
    func frameSelected() {
        if let selection, let box = Picking.bounds(selection, document, catalog) { frame(box) } else { frameAll() }
    }
    func frameAll() { frame(Picking.allBounds(document, catalog)) }

    // MARK: Export

    private func save(as name: String, types: [UTType], _ write: (URL) throws -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = types
        panel.showsContentTypes = types.count > 1   // format pop-up
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try write(url); saved = url } catch { errorMessage = "Export failed: \(error)" }
    }

    /// The last exported file, shown briefly.
    var saved: URL?
    var showAnimaticSheet = false

    private var baseName: String { fileURL.map { ($0.lastPathComponent as NSString).deletingPathExtension } ?? "Untitled" }

    var showStillSheet = false
    var showBatchSheet = false
    @ObservationIgnored var loadedLUT: String?   // path of the .cube the renderer holds
    var builderSpec: CharacterSpec?     // the character builder sheet, when open
    private(set) var building = false

    func openBuilder() {
        let asset = document.who(selection ?? .character)?.characterId.flatMap { id in catalog.characters.first { $0.id == id } }
        var spec = asset.flatMap { CharacterSpec.load(folder: $0.folder) } ?? CharacterSpec()
        if asset?.id.hasPrefix("MH_Adult_Male") == true, spec.id == "Custom_0" {
            (spec.gender, spec.heightM, spec.hair, spec.outfit) = (1, 1.75, "short01", "male_casualsuit04")
        }
        builderSpec = spec
    }

    /// Bakes `spec` as a new character (older scenes keep the one they used) and casts it.
    func build(_ spec: CharacterSpec) {
        guard let dataDir, !building else { return }
        var named = spec
        named.id = "Custom_" + String(UUID().uuidString.prefix(8)).lowercased()
        let spec = named
        building = true
        let cast = selection ?? .character
        Task {
            let result = await Task.detached { () -> Result<Catalog, any Error> in
                Result { try spec.bake(dataDir: dataDir); return Catalog.loadExtended(dataDir: dataDir) }
            }.value
            building = false
            switch result {
            case .success(let new):
                let mine = catalog.locations.filter { $0.id.hasPrefix("user-") }
                catalog = new
                catalog.locations += mine
                step { document.updateCharacter(cast) { ($0.characterId, $0.heightScale, $0.skinTone) = (spec.id, nil, nil) } }
                builderSpec = nil
            case .failure(let error):
                errorMessage = error.localizedDescription
                builderSpec = nil
            }
        }
    }

    var showColourPage = false   // Halaman Warna (level, kurva, primer)
    func exportStill() { if device != nil { showStillSheet = true } }

    func exportShots() {
        guard device != nil else { return }
        commitLive()
        pause()
        showBatchSheet = true
    }

    /// Same code path as `--still`, plus the slate bar.
    func saveRasterStill(width: Int = 1920, slate: Bool = true) {
        guard let device else { return }
        save(as: "Still.png", types: [.png]) { url in
            let still = try Renderer(device: device)
            still.lut = renderer?.lut   // the monitor's LUT, so the still matches
            let height = BatchExport.height(document, catalog, width: width)
            let image = try still.renderImage(document, catalog, view: .monitor, width: width, height: height)
            try ImageExport.writeStill(image, document, catalog, to: url, slate: slate)
        }
    }

    /// A path-traced picture, slated with the scene it was traced from.
    func saveStill(_ image: CGImage, _ traced: SceneDocument, samples: Int, slate: Bool = true) {
        save(as: "Still.png", types: [.png]) { try ImageExport.writeStill(image, traced, catalog, to: $0, samples: samples, slate: slate) }
    }

    func exportPlan() {
        save(as: "Plan.pdf", types: [.pdf, .svg, .png]) { url in
            var frames: [FloorPlan.Frame] = []
            if let device, url.pathExtension.lowercased() != "png" {   // the PNG is the first page only
                let camera = try Renderer(device: device)
                camera.lut = renderer?.lut
                frames = try PlanExport.frames(document, catalog, camera)
            }
            try PlanExport.write(FloorPlan(document, catalog, title: baseName, frames: frames), to: url)
        }
    }

    func exportShotList() {
        save(as: "Shot List.pdf", types: [.pdf, .commaSeparatedText]) { url in
            if url.pathExtension.lowercased() == "csv" {
                try Data(ShotList.csv(document, catalog).utf8).write(to: url, options: .atomic)
                return
            }
            var frames: [ShotList.Frame] = []
            if let device {
                let camera = try Renderer(device: device)
                frames = try PlanExport.shotFrames(document, catalog, camera)
            }
            try PlanExport.write(ShotList.plan(document, catalog, title: baseName, frames: frames), to: url)
        }
    }

    func exportEquipment() {
        save(as: "Equipment.csv", types: [.commaSeparatedText]) {
            try Data(Equipment.csv(document, catalog).utf8).write(to: $0, options: .atomic)
        }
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

    var facePoint: SIMD3<Double> { document.subjectCharacter.facePoint(catalog) }

    // MARK: Edits

    func setBody(_ id: String) {
        guard let body = catalog.cameras.first(where: { $0.id == id }) else { return }
        var camera = document.camera
        // an ISO still at the old body's default moves to the new one's; 800 stands in for an unknown base ISO, ASSUMED
        if camera.iso == self.body?.baseIso?.first ?? 800 { camera.iso = body.baseIso?.first ?? 800 }
        camera.bodyId = id
        if !body.modes.contains(where: { $0.name == camera.sensorMode }) {
            camera.sensorMode = body.modes.first?.name ?? ""
        }
        document.camera = camera
    }

    func setLens(_ id: String) {
        guard let lens = catalog.lenses.first(where: { $0.id == id }) else { return }
        var camera = document.camera
        camera.lensId = id
        if !lens.focalsMm.contains(camera.focalMm) {
            camera.focalMm = lens.focalsMm.min { abs($0 - camera.focalMm) < abs($1 - camera.focalMm) } ?? camera.focalMm
        }
        camera.tStop = max(camera.tStop, lens.widest(atMm: camera.focalMm))
        camera.focusM = max(camera.focusM, lens.closeFocus(atMm: camera.focalMm) ?? 0)
        document.camera = camera
    }

    func updateLight(_ id: UUID, _ change: (inout LightInstance) -> Void) {
        guard let i = document.lights.firstIndex(where: { $0.id == id }) else { return }
        var l = document.lights[i]
        change(&l)
        // only an edit of the height or the stand is held to the stand's range, so older scenes open as saved
        let old = document.lights[i]
        if l.position.y != old.position.y || l.standId != old.standId || l.stand != old.stand { catalog.clampToStand(&l) }
        document.lights[i] = l
    }

    func addLight(_ f: FixtureSpec) {
        // Successive lights step around the character so they do not stack.
        let angle = (45 + Double(document.lights.count % 8) * -90 + Double(document.lights.count / 4) * 20) * .pi / 180
        let c = document.subjectCharacter.position
        var light = LightInstance(fixtureId: f.id, name: f.model,
                                  position: SIMD3(c.x + 2 * sin(angle), 2.2, c.z + 2 * cos(angle)))
        Self.aim(&light, at: facePoint)
        document.lights.append(light)
        selection = .light(light.id)
    }

    /// A catalog drop: head over the floor point at the usual height, aimed at the face. One undo step.
    func placeLight(_ f: FixtureSpec, at floor: SIMD3<Double>) {
        step {
            var light = LightInstance(fixtureId: f.id, name: f.model, position: SIMD3(floor.x, 2.2, floor.z))
            Self.aim(&light, at: facePoint)
            document.lights.append(light)
            selection = .light(light.id)
        }
    }

    func deleteSelected() {
        if refusedByLock() { return }
        switch selection {
        case .light(let id): step { document.deleteLight(id) }
        case .prop(let id): step { document.deleteProp(id) }
        case .grip(let id): step { document.deleteGrip(id) }
        case .character, .person:
            var gone = false
            step { gone = selection.map { document.deleteCharacter($0) } ?? false }
            if !gone { return }   // the scene keeps one character
        case .wall:
            guard let i = selectedWall else { return }
            if let k = opening {   // the wall stays selected
                editRoom { $0.removeOpening(k); return true }
                opening = nil
                return
            }
            if editRoom({ $0.removeWall(i); return true }) { selection = nil }
            return
        default: return
        }
        selection = .camera
    }

    /// What the last swap had to remove, shown in the inspector of that light.
    var swapNote: (light: UUID, dropped: [String])?

    /// The selected light becomes another fixture. One undo step.
    func swapFixture(_ f: FixtureSpec) {
        guard let light = selectedLight, light.fixtureId != f.id else { return }
        var dropped: [String] = []
        step { updateLight(light.id) { dropped = $0.swap(to: f, in: catalog) } }
        swapNote = dropped.isEmpty ? nil : (light.id, dropped)
    }

    // MARK: Light meter (view state, not saved with the scene)

    enum MeterAim: Hashable { case camera, up, light(UUID) }
    var meterOn = false
    var meterPoint: SIMD3<Double>?   // nil = the character's face
    var meterAim = MeterAim.camera
    var placingMeter = false

    struct MeterReading {
        var point: SIMD3<Double>
        var lights: [(name: String, lux: Double)]
        var bounce = 0.0, total = 0.0          // bounce: the room only; boards and frames are in `lights`
        var key: (name: String, lux: Double)?   // the strongest source
    }

    /// Incident meter: every source, board and frame behind the grips and people in its way, plus estimated room bounce and sky.
    func meterReading() -> MeterReading {
        let doc = shown, point = meterPoint ?? doc.subjectCharacter.facePoint(catalog)
        var toward = doc.camera.position - point
        if meterAim == .up { toward = SIMD3(0, 1, 0) }
        if case .light(let id) = meterAim, let l = doc.lights.first(where: { $0.id == id }) { toward = l.position - point }
        let normal = simd_length(toward) > 0 ? simd_normalize(toward) : SIMD3(0, 0, 1)
        let grips = renderer?.gripLux(at: point, normal: normal) ?? []
        let direct = Photometry.illuminance(at: point, normal: normal, doc, catalog, occluded: true) + grips
        let bounce = doc.bounce ?? true ? max((renderer?.bounceLux(at: point, normal: normal) ?? 0) - grips.reduce(0) { $0 + $1.1 }, 0) : 0
        let sky = doc.skyFill(normal)
        let own = doc.lights.compactMap { l in direct.first { $0.0 == l.id }.map { (name: l.name, lux: $0.1) } }
        let key = direct.max { $0.1 < $1.1 }.map { top in
            (name: doc.lights.first { $0.id == top.0 }?.name ?? doc.gripItem(top.0).map(catalog.gripName) ?? "Sun or window", lux: top.1)
        }
        let off = grips.compactMap { g in doc.gripItem(g.0).map { (name: catalog.gripName($0), lux: g.1) } }
        return MeterReading(point: point, lights: own + off, bounce: bounce, total: direct.reduce(bounce + sky) { $0 + $1.1 }, key: key)
    }

    var shutterSeconds: Double { Exposure.shutterSeconds(angleDeg: document.camera.shutterAngleDeg, fps: document.camera.fps) }

    /// Middle grey: the marked T-stop (not wider than the lens) or ISO that puts 18% grey there at this reading.
    func middleGrey(lux: Double) -> (tStop: Double, iso: Double)? {
        guard lux > 0 else { return nil }
        let widest = lens?.widest(atMm: document.camera.focalMm) ?? 0
        let t = Exposure.incidentTStop(lux: lux, shutterS: shutterSeconds, iso: document.camera.iso)
        let iso = Exposure.middleGreyISO(lux: lux, tStop: document.camera.tStop, shutterS: shutterSeconds)
        return (Exposure.nearest(t, in: Exposure.tStops.filter { $0 >= widest }), Exposure.nearest(iso, in: Exposure.isos))
    }

    static func aim(_ light: inout LightInstance, at target: SIMD3<Double>) {
        let a = ViewMath.angles(from: light.position, to: target)
        light.yawDeg = a.yaw
        light.tiltDeg = a.pitch
    }

    func aimSelectedLight() {
        guard case .light(let id) = selection, !refusedByLock() else { return }
        let target = facePoint
        updateLight(id) { Self.aim(&$0, at: target) }
    }

    func aimCameraAtCharacter() {
        guard !document.isLocked(.camera) else { return NSSound.beep() }
        let a = ViewMath.angles(from: document.camera.position, to: facePoint)
        document.camera.yawDeg = a.yaw
        document.camera.pitchDeg = a.pitch
    }

    /// One undo step. Does nothing when no face is in frame.
    func focusNearestActor() {
        guard let d = document.nearestFaceDepth(catalog) else { return NSSound.beep() }
        step { document.camera.focusM = (d * 100).rounded() / 100 }
    }

    /// Pulls focus to one point, or between several. One undo step.
    func focus(on points: [SIMD3<Double>]) {
        guard let d = document.focusDistance(for: points) else { return }
        step { document.camera.focusM = (d * 100).rounded() / 100 }
    }

    var characterFaces: [SIMD3<Double>] {
        document.cast.filter { !document.isHidden($0.0) }.map { $0.1.facePoint(catalog) }
    }

    /// Where "focus on this" aims: a face, else the middle of the thing.
    func focusPoint(_ s: Selection) -> SIMD3<Double>? {
        if let who = document.who(s) { return who.facePoint(catalog) }
        if case .prop(let id) = s, let p = document.prop(id) { return p.position + SIMD3(0, catalog.propSize(p).y / 2, 0) }
        if s == .camera || s == .room { return nil }
        return Gizmo.origin(s, document)
    }

    // MARK: Monitor panel

    func toggleMonitor() {
        if swapped {   // the monitor is the large view: put it back, then hide it
            swapped = false
            dock.hidden = true
        } else {
            dock.hidden.toggle()
        }
        if dock.hidden, focusedView == .monitor { focus(.thirdEye) }
    }

    /// At most ten reads a second, and always one after the last frame.
    func scheduleScope() {
        guard !scopePending, page == .camera || dockTab == .scopes else { return }   // nobody is looking
        scopePending = true
        Task { [self] in
            try? await Task.sleep(for: .milliseconds(100))
            scopePending = false
            renderer?.readScope { [weak self] bytes in
                let (w, h) = Renderer.scopeSize
                let bins = Waveform.bins(rgba: bytes, width: w, height: h, levels: AppModel.waveformLevels)
                Task { @MainActor in self?.waveform = bins }
            }
        }
    }

    // MARK: Keyboard

    func show(_ tab: DockTab) { (page, dockTab) = (.set, tab) }
    /// Opens the library, on one of its shelves if given, with the cursor in its search field.
    func findInLibrary(_ kind: LibraryKind? = nil) {
        show(.library)
        if let kind { library = kind }
        searchWanted = true
    }

    func focus(_ kind: ViewKind) {
        if kind == .thirdEye { page = .set }
        if kind == .monitor, monitorHidden {
            dock.hidden = false
            // the view is unhidden on the next update
            Task { if let view = viewports[kind]?.view { view.window?.makeFirstResponder(view) } }
            return
        }
        guard let view = viewports[kind]?.view else { return }
        view.window?.makeFirstResponder(view)
    }

    /// Unmodified keys. Returns false while text is being edited, a sheet is up, or another window has the keys:
    /// an open or save panel, an alert (Esc must reach it) or Settings, where ⌫ would delete the selected light.
    func handleKey(code: UInt16, characters: String?, flags: NSEvent.ModifierFlags) -> Bool {
        guard let window = NSApp.keyWindow, viewports.values.contains(where: { $0.view?.window === window }),
              window.sheetParent == nil, window.attachedSheet == nil,
              !(window.firstResponder is NSText) else { return false }
        if code == 53, cancelDrag() { return true }   // Esc, even with a modifier held
        if framing != nil { commitLive(); framing = nil }
        if flags.subtracting(.shift).isEmpty, buildKey(code: code, characters: characters) { return true }
        guard flags.subtracting(.shift).isEmpty else { return false }
        let shift = flags.contains(.shift), inThirdEye = focusedView == .thirdEye && page == .set
        // the set is out of sight on the camera page: only what shows there answers
        if page == .camera, ![49, 53].contains(code), !["x", "c", "a"].contains(characters?.lowercased()) { return false }
        switch code {
        case 53 where page == .camera: page = .set; return true
        case 53:   // Esc clears the selection
            guard selection != nil, focusedView != nil else { return false }
            selection = nil
            return true
        case 48 where shift: snapping.toggle(); return true   // shift-Tab
        case 115: frameAll(); return true                     // Home
        case 49 where inThirdEye || document.animation != nil: spaceDown = true; return true   // tap plays, hold pans
        case 51, 117:
            if let s = selection, document.hasKey(s, at: playhead) {   // the key under the playhead
                pause()
                step { document.deleteKey(s, at: playhead) }
                if document.animation == nil { playhead = 0 }
                return true
            }
            guard canDelete else { return false }
            deleteSelected()
            return true
        default: break
        }
        switch characters?.lowercased() {
        case "[", "]":
            if refusedByLock() { return true }
            let turn = characters == "[" ? -15.0 : 15
            if let prop = selectedProp {
                updateProp(prop.id) { $0.yawDeg = ($0.yawDeg + turn).remainder(dividingBy: 360) }
            } else if let g = selectedGrip {
                document.updateGrip(g.id) { $0.turn(to: ($0.yawDeg + turn).remainder(dividingBy: 360)) }
            } else if let s = selection, selectedCharacter != nil {
                document.updateCharacter(s) { $0.yawDeg = ($0.yawDeg + turn).remainder(dividingBy: 360) }
            } else {
                return false
            }
        case "l", "h":
            guard let s = selection else { return false }
            if characters?.lowercased() == "l" { toggleLocked(s) } else { toggleHidden(s) }
        case "a": findInLibrary()
        case "t": showTimeline.toggle()
        case "k": return recordKey()
        case "c" where document.cameraCount > 1:
            switchCamera((document.activeCamera + 1) % document.cameraCount)
        case "q": tool = .select
        case "w": tool = .move
        case "e": tool = .rotate
        case "r": tool = .scale
        case "p": togglePosing()
        case "b": toggleBuild()
        case "f": if shift { frameAll() } else { frameSelected() }
        case "x": document.falseColor.toggle()
        case "1" where inThirdEye: document.orbit = Navigate.preset(document.orbit, .front)
        case "3" where inThirdEye: document.orbit = Navigate.preset(document.orbit, .side)
        case "7" where inThirdEye: document.orbit = Navigate.preset(document.orbit, .top)
        case "5" where inThirdEye: document.orbit.ortho = document.orbit.ortho == true ? nil : true
        default:
            return inThirdEye && nudge(code: code, shift: shift)
        }
        return true
    }

    /// Arrows move the selection on the floor, relative to the view but along a world axis so values stay round.
    /// Page Up and Down raise and lower lights, the camera, grips and props. 10 cm, Shift 1 cm.
    func nudge(code: UInt16, shift: Bool) -> Bool {
        guard [116, 121, 123, 124, 125, 126].contains(code) else { return false }
        if refusedByLock() { return true }
        let a = shown.orbit.azimuthDeg * .pi / 180
        let x = -sin(a), z = -cos(a)   // the view direction on the floor
        let away: SIMD3<Double> = abs(x) > abs(z) ? [x < 0 ? -1 : 1, 0, 0] : [0, 0, z < 0 ? -1 : 1]
        let right = SIMD3(-away.z, 0, away.x)
        let direction: SIMD3<Double>
        switch code {
        case 123: direction = -right
        case 124: direction = right
        case 125: direction = -away
        case 126: direction = away
        case 116: direction = [0, 1, 0]    // Page Up
        case 121: direction = [0, -1, 0]   // Page Down
        default: return false
        }
        let delta = direction * (shift ? 0.01 : 0.1)
        func moved(_ p: SIMD3<Double>) -> SIMD3<Double> {
            var q = p + delta
            if delta.y != 0 { q.y = max(0, q.y) }
            return q
        }
        switch selection {
        case .camera: document.camera.position = moved(document.camera.position)
        case .character, .person:
            guard delta.y == 0, let s = selection, let m = selectedCharacter else { return false }
            document.moveCharacter(s, to: m.position + delta)
        case .light(let id): updateLight(id) { $0.position = moved($0.position) }
        case .prop(let id):
            let room = document.room, catalog = catalog
            updateProp(id) {
                if delta.y == 0 { $0.position += delta } else if $0.backdrop == nil { $0.lift = catalog.raised($0, by: delta.y, in: room) }
            }
        case .grip(let id): document.updateGrip(id) { $0.position = moved($0.position) }
        default: return false
        }
        return true
    }

    // MARK: Monitor (film camera) input: edits of the camera, so undoable

    func monitorDown(_ p: CGPoint) {
        guard !document.isLocked(.camera) else { return }
        commitLive()
        pause()
        editGesture(true)
        monitorDrag = (p, document)
    }

    /// Drag pans and tilts 0.1° per point; with Option it dollies along the view axis, 1 cm per point (ASSUMED feel), up is in.
    func monitorDragged(_ p: CGPoint, option: Bool) {
        guard let drag = monitorDrag else { return }
        let dx = p.x - drag.start.x, dy = p.y - drag.start.y
        var next = drag.document
        (next.orbit, next.falseColor) = (document.orbit, document.falseColor)
        let c = drag.document.camera
        if option {
            next.camera.position += ViewMath.forward(yawDeg: c.yawDeg, tiltDeg: c.pitchDeg) * (-dy * 0.01)
            next.camera.position.y = max(0, next.camera.position.y)
        } else {
            next.camera.yawDeg = (c.yawDeg + dx * 0.1).remainder(dividingBy: 360)
            next.camera.pitchDeg = min(max(c.pitchDeg - dy * 0.1, -90), 90)
        }
        live = next
    }

    func monitorUp() {
        guard monitorDrag != nil else { return }
        monitorDrag = nil
        commitLive()
        editGesture(false)
    }

    /// Wheel or pinch on the monitor: `amount` in focal steps, whole steps are taken. Zooms move in 1 mm steps.
    func stepFocal(_ amount: Double) {
        guard !document.isLocked(.camera) else { return }
        focalScroll += amount
        let steps = Int(focalScroll)
        guard steps != 0, let lens, let low = lens.focalsMm.min(), let high = lens.focalsMm.max() else { return }
        focalScroll -= Double(steps)
        let camera = document.camera
        if lens.isZoom {
            setFocal(min(max(camera.focalMm.rounded() + Double(steps), low), high))
        } else {
            let focals = lens.focalsMm.sorted()
            let now = focals.indices.min { abs(focals[$0] - camera.focalMm) < abs(focals[$1] - camera.focalMm) } ?? 0
            setFocal(focals[min(max(now + steps, 0), focals.count - 1)])
        }
    }

    /// The T-stop follows when the lens is not that fast at the new focal length.
    func setFocal(_ mm: Double) {
        var camera = document.camera
        camera.focalMm = mm
        camera.tStop = max(camera.tStop, lens?.widest(atMm: mm) ?? 0)
        if camera != document.camera { document.camera = camera }
    }
}

struct WeakViewport {
    weak var view: MTKView?
}
