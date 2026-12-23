import MetalKit
import SetLightCore
import SetLightRender
import SwiftUI
import simd

/// MTKView that redraws only on demand and reports mouse input in top-left-origin points.
final class ViewportView: MTKView, MTKViewDelegate {
    var model: AppModel?
    var kind: ViewKind = .monitor
    var scene3D: SceneDocument?
    var gizmos = Gizmos.all
    var interacting = false
    var zebra = false, peaking = false
    /// What the picture was last asked for, so that an unrelated SwiftUI update does not redraw it.
    var shownFor: MetalView.Look?
    var redraws = 0   // for the tests
    /// Mouse input for the third eye: button 0 left, 1 right, 2 other.
    var onDown: ((CGPoint, Int, NSEvent.ModifierFlags) -> Void)?
    var onDrag: ((CGSize, CGPoint, NSEvent.ModifierFlags) -> Void)?
    /// Returns a context menu to show, if any.
    var onUp: ((CGPoint) -> NSMenu?)?
    /// delta, precise, position, flags, and whether this event starts a gesture (a wheel: every event).
    var onScroll: ((CGSize, Bool, CGPoint, NSEvent.ModifierFlags, Bool) -> Void)?
    var onZoom: ((Double, CGPoint, Bool) -> Void)?
    /// Pointer moving with no button down; nil when it leaves.
    var onHover: ((CGPoint?) -> Void)?
    private var last = CGPoint.zero
    /// The button that owns the gesture. Others are ignored until it is up, so every onDown gets its onUp.
    private var pressed: Int?
    private lazy var queue = device?.makeCommandQueue()

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        setFocused(true)
        return true
    }
    override func resignFirstResponder() -> Bool {
        setFocused(false)
        return true
    }
    private func setFocused(_ on: Bool) {
        // Deferred: responder changes can happen during a SwiftUI view update.
        let kind = kind
        Task { [weak model] in
            if on { model?.focusedView = kind } else if model?.focusedView == kind { model?.focusedView = nil }
        }
    }

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
    }
    private func down(_ event: NSEvent, _ button: Int) {
        if pressed == button { finish() }   // its mouse-up never arrived
        guard pressed == nil else { return }
        pressed = button
        window?.makeFirstResponder(self)
        last = point(event)
        onDown?(last, button, event.modifierFlags)
    }
    private func dragged(_ event: NSEvent, _ button: Int) {
        guard pressed == button else { return }
        let p = point(event)
        onDrag?(CGSize(width: p.x - last.x, height: p.y - last.y), p, event.modifierFlags)
        last = p
    }
    private func up(_ event: NSEvent, _ button: Int) {
        guard pressed == button else { return }
        pressed = nil
        if let menu = onUp?(point(event)) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
    private func finish() {
        guard pressed != nil else { return }
        pressed = nil
        _ = onUp?(last)
    }
    /// Hidden or removed mid-drag: end the gesture. Deferred, as this can happen during a SwiftUI view update.
    override func viewDidHide() {
        super.viewDidHide()
        if pressed != nil { Task { finish() } }
    }
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil, pressed != nil { Task { finish() } }
    }
    override func mouseDown(with event: NSEvent) { down(event, 0) }
    override func rightMouseDown(with event: NSEvent) { down(event, 1) }
    override func otherMouseDown(with event: NSEvent) { down(event, 2) }
    override func mouseDragged(with event: NSEvent) { dragged(event, 0) }
    override func rightMouseDragged(with event: NSEvent) { dragged(event, 1) }
    override func otherMouseDragged(with event: NSEvent) { dragged(event, 2) }
    override func mouseUp(with event: NSEvent) { up(event, 0) }
    override func rightMouseUp(with event: NSEvent) { up(event, 1) }
    override func otherMouseUp(with event: NSEvent) { up(event, 2) }
    override func scrollWheel(with event: NSEvent) {
        guard let onScroll else { return super.scrollWheel(with: event) }
        guard event.momentumPhase.isEmpty else { return }   // no drift after the fingers lift
        // A trackpad scroll has a gesture phase; a wheel has none, even one whose driver sends pixel deltas. ⌘ forces zoom.
        let swipe = event.hasPreciseScrollingDeltas && !event.phase.isEmpty && !event.modifierFlags.contains(.command)
        let lines = event.hasPreciseScrollingDeltas && !swipe ? 0.1 : 1.0
        onScroll(CGSize(width: event.scrollingDeltaX * lines, height: event.scrollingDeltaY * lines), swipe,
                 point(event), event.modifierFlags, event.phase.isEmpty || event.phase.contains(.began))
    }
    override func magnify(with event: NSEvent) { onZoom?(event.magnification, point(event), event.phase.contains(.began)) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { onHover?(point(event)) }
    override func mouseExited(with event: NSEvent) { onHover?(nil) }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { needsDisplay = true }

    func draw(in view: MTKView) {
        guard let model, let scene3D, let renderer = model.renderer,
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = queue?.makeCommandBuffer() else { return }
        if kind == .monitor, let layer = layer as? CAMetalLayer {   // the monitor picture is encoded for the chosen display primaries (default sRGB)
            let name = switch scene3D.colour?.displayPrimaries ?? .srgb { case .srgb: CGColorSpace.sRGB; case .p3: CGColorSpace.displayP3; case .rec2020: CGColorSpace.itur_2020 }
            if layer.colorspace?.name as String? != name as String { layer.colorspace = CGColorSpace(name: name) }
        }
        renderer.gizmos = gizmos
        renderer.zebraLevel = zebra && kind == .monitor ? 0.95 : 0
        renderer.peaking = peaking && kind == .monitor
        renderer.deferBounce = interacting
        renderer.draw(scene3D, model.catalog, view: kind, into: pass, size: drawableSize, commandBuffer: buffer)
        buffer.present(drawable)
        buffer.commit()
        if kind == .monitor { model.scheduleScope() }
        let converged = renderer.bounceConverged
        var lux: Double?
        if kind == .monitor || model.monitorHidden {
            let face = scene3D.subjectCharacter.facePoint(model.catalog)
            let toCamera = scene3D.camera.position - face
            lux = scene3D.bounce ?? true
                ? renderer.bounceLux(at: face, normal: simd_length(toCamera) > 0 ? toCamera : SIMD3(0, 0, 1)) : 0
        }
        // Deferred: needsDisplay set inside draw is dropped, and observed state must not change mid-update.
        DispatchQueue.main.async { [weak self] in
            if let lux, self?.model?.bounceLux != lux { self?.model?.bounceLux = lux }
            if !converged { self?.needsDisplay = true }
        }
    }
}

struct MetalView: NSViewRepresentable {
    let model: AppModel
    let kind: ViewKind
    /// Passed by value so SwiftUI calls `updateNSView` whenever the scene changes.
    let document: SceneDocument
    var interacting = false
    var gizmos = Gizmos.all
    /// Hidden keeps the view and its state but neither draws nor takes events.
    var hidden = false
    var loaded = 0   // changes when an imported file arrives
    var zebra = false, peaking = false   // monitor aids
    var lut = 0   // changes with the LUT in the renderer
    var configure: (ViewportView) -> Void = { _ in }

    func makeNSView(context: Context) -> ViewportView {
        let view = ViewportView(frame: .zero, device: model.device)
        view.model = model
        view.kind = kind
        view.delegate = view
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        model.viewports[kind] = WeakViewport(view: view)
        return view
    }

    /// Everything that changes the picture.
    struct Look: Equatable {
        var document: SceneDocument, gizmos: Gizmos, interacting, hidden, zebra, peaking: Bool, loaded, lut: Int
    }

    func updateNSView(_ view: ViewportView, context: Context) {
        view.scene3D = document
        view.gizmos = gizmos
        view.interacting = interacting
        (view.zebra, view.peaking) = (zebra, peaking)
        configure(view)
        view.isHidden = hidden
        var look = Look(document: document, gizmos: gizmos, interacting: interacting, hidden: hidden, zebra: zebra, peaking: peaking, loaded: loaded, lut: lut)
        if kind == .monitor { look.document.orbit = OrbitState() }
        if view.shownFor != look {
            view.shownFor = look
            view.redraws += 1
            view.needsDisplay = true
        }
    }
}

/// Thin tape-white line on the viewport that has keyboard focus.
struct FocusEdge: View {
    let on: Bool
    var body: some View {
        Rectangle().strokeBorder(on ? Theme.tape : .clear, lineWidth: 1).allowsHitTesting(false)
    }
}
