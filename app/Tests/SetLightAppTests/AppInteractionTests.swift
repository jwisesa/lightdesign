import AppKit
import SwiftUI
import Testing
import simd
@testable import SetLightApp
@testable import SetLightCore

final class FakeDrag: NSObject, NSDraggingInfo {
    let pb: NSPasteboard; var at: NSPoint; let window: NSWindow; let mask: NSDragOperation; let src: Any?
    init(_ pb: NSPasteboard, _ at: NSPoint, _ w: NSWindow, _ mask: NSDragOperation, _ src: Any?) { (self.pb, self.at, window, self.mask, self.src) = (pb, at, w, mask, src) }
    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { mask }
    var draggingLocation: NSPoint { at }
    var draggedImageLocation: NSPoint { at }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pb }
    var draggingSource: Any? { src }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}

@MainActor private func makeModel() -> AppModel {
    let data = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized.path
    return AppModel(arguments: ["--data", data])
}

/// A window far off screen: nothing appears on the user's display.
@MainActor private func host(_ view: some View, width: Double = 1600, height: Double = 1000) async throws -> NSWindow {
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
    w.contentView = NSHostingView(rootView: view)
    w.orderFrontRegardless()
    try await Task.sleep(for: .seconds(1.5))
    return w
}

@MainActor private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }

@MainActor @Suite(.serialized) struct InteractionTests {
    /// The real pasteboard writer of a catalog row into the real SwiftUI drop destination.
    @Test func catalogRowDropsOnTheThirdEye() async throws {
        let model = makeModel()
        let w = try await host(ContentView(model: model))
        defer { w.orderOut(nil) }
        let all = views(w.contentView!)
        let cat = try #require(all.compactMap { $0 as? NSOutlineView }.last)
        cat.expandItem(cat.item(atRow: 0))
        try await Task.sleep(for: .seconds(0.5))
        let writer = try #require(cat.dataSource?.outlineView?(cat, pasteboardWriterForItem: cat.item(atRow: 1)!))
        // what the list lets a drag inside the app do: the drop must propose one of these
        let allowed = (cat as NSDraggingSource).draggingSession(NSDraggingSession(), sourceOperationMaskFor: .withinApplication)
        let eye = try #require(all.compactMap { $0 as? ViewportView }.first { $0.kind == .thirdEye })
        let dest = try #require(all.first { "\(type(of: $0))" == "_PlatformDraggingDestinationView" })
        let at = eye.convert(NSPoint(x: eye.bounds.midX, y: eye.bounds.midY), to: nil)
        func drop(_ object: any NSPasteboardWriting) async throws {
            let pb = NSPasteboard(name: .init("setlight-test-\(UUID())"))
            defer { pb.releaseGlobally() }
            pb.clearContents()
            pb.writeObjects([object])
            let info = FakeDrag(pb, at, w, allowed, cat)
            _ = dest.draggingEntered(info)
            #expect(!dest.draggingUpdated(info).intersection(allowed).isEmpty)
            #expect(dest.performDragOperation(info))
            dest.draggingExited(info)
            try await Task.sleep(for: .seconds(0.5))
        }
        let lights = model.document.lights.count
        try await drop(writer)
        #expect(model.document.lights.count == lights + 1)
        let props = model.document.props?.count ?? 0
        let asset = try #require(model.catalog.propIds.first)
        try await drop("prop:\(asset)" as NSString)
        #expect(model.document.props?.count == props + 1 && model.selectedProp?.asset == asset)
        let before = model.document
        try await drop("char:" as NSString)
        #expect(model.document.cast.count == before.cast.count + 1 && model.selection == model.document.cast.last?.0)
        model.undo()
        #expect(model.document.cast.count == before.cast.count && model.document.character == before.character && model.document.others == before.others)
    }

    /// The third eye's own mouse handlers: nothing reaches the document until release, then one undo step.
    @Test func gizmoDragCommitsOnReleaseAsOneStep() async throws {
        let model = makeModel()
        let id = try #require(model.document.lights.first?.id)
        model.selection = .light(id)
        let w = try await host(ThirdEyeView(model: model), width: 1100, height: 800)
        defer { w.orderOut(nil) }
        let eye = try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first)
        let size = eye.bounds.size
        let before = model.document
        let m = ViewMath.orbit(before.orbit, aspect: size.width / size.height)
        let o = before.lights[0].position
        let length = 80 * ViewMath.metresPerPoint(at: o, view: m.view, proj: m.proj, size: size)
        let tip = try #require(ViewMath.project(o + SIMD3(length, 0, 0), view: m.view, proj: m.proj, size: size))
        eye.onDown?(tip, 0, [])
        for i in 1...5 { eye.onDrag?(CGSize(width: 8, height: 0), CGPoint(x: tip.x + Double(i) * 8, y: tip.y), []) }
        #expect(model.document == before && model.interacting)
        #expect(model.shown.lights[0].position != o)
        _ = eye.onUp?(CGPoint(x: tip.x + 40, y: tip.y))
        #expect(model.live == nil && !model.interacting && model.document.lights[0].position != o)
        model.undo()
        #expect(model.document == before && !model.canUndo)
    }

    /// Every numeric field is reachable by the mouse (nothing covers it), drags, and is one undo step.
    /// Opening the Colour page used to trap: its number fields need AppModel from the environment.
    @Test func colourPageHostsOnItsOwn() async throws {
        let w = try await host(ColourPageView(model: makeModel()), width: 520, height: 700)
        w.orderOut(nil)
    }

    @Test func numberFieldsDrag() async throws {
        let model = makeModel()
        model.document.recordKey(.camera, at: 0)   // the timeline then has a Length field
        let light = try #require(model.document.lights.first)
        let cases: [(Selection, AnyView, Double, [String])] = [
            (.light(light.id), AnyView(InspectorView(model: model)), 2400, ["Dimmer percent", "X", "Head height", "Z", "Pan", "Tilt"]),
            (.camera, AnyView(InspectorView(model: model)), 2400, ["Focal length", "T-stop", "Focus distance", "Shutter angle", "Frame rate", "ISO", "Pan", "Roll"]),
            (.character, AnyView(InspectorView(model: model)), 2400, ["Pan", "X", "Z"]),
            (.light(light.id), AnyView(LightSchedule(model: model)), 250, ["\(light.name) dimmer percent", "\(light.name) CCT", "\(light.name) head height"]),
            (.camera, AnyView(Timeline(model: model)), 60, ["Length"]),
        ]
        for (selection, view, height, titles) in cases {
            model.selection = selection
            let w = try await host(view, width: height == 60 ? 900 : height == 250 ? 700 : 320, height: height)
            defer { w.orderOut(nil); w.contentView = nil }
            for title in titles {
                let field = try #require(views(w.contentView!).compactMap { $0 as? ScrubView }.first { $0.surface?.title == title }, "no field \(title)")
                let from = field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
                #expect(w.contentView!.hitTest(from) === field, "\(title) is covered")
                func event(_ type: NSEvent.EventType, _ dx: Double) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: NSPoint(x: from.x + dx, y: from.y), modifierFlags: [], timestamp: 0,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                func drag(_ direction: Double) async throws {
                    field.mouseDown(with: event(.leftMouseDown, 0))
                    for i in 1...5 {
                        field.mouseDragged(with: event(.leftMouseDragged, direction * Double(i) * 12))
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    field.mouseUp(with: event(.leftMouseUp, direction * 60))
                }
                var before = model.document
                try await drag(-1)
                if model.document == before { before = model.document; try await drag(1) }   // already at the low end
                #expect(model.document != before, "\(title) did not change")
                model.undo()
                var after = model.document
                (after.orbit, after.falseColor) = (before.orbit, before.falseColor)
                #expect(after == before, "\(title) is not one undo step")
            }
        }
    }

    /// On E, dragging a ring's knob in the third eye pans and tilts lights and camera, also from the top and front views.
    @Test func ringsPanAndTilt() async throws {
        let model = makeModel()
        model.tool = .rotate
        let w = try await host(ThirdEyeView(model: model), width: 1100, height: 800)
        defer { w.orderOut(nil) }
        let eye = try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first)
        let size = eye.bounds.size
        let light = try #require(model.document.lights.first?.id)
        let home = model.document.orbit
        for orbit in [home, Navigate.preset(home, .top), Navigate.preset(home, .front)] {
            model.document.orbit = orbit
            for selection in [Selection.camera, .light(light)] {
                model.selection = selection
                for ring in 0...1 {
                    let doc = model.document
                    let m = ViewMath.orbit(doc.orbit, aspect: size.width / size.height)
                    let o = try #require(Gizmo.origin(selection, doc))
                    let length = 80 * ViewMath.metresPerPoint(at: o, view: m.view, proj: m.proj, size: size)
                    let knob = try #require(Gizmo.knob(ring, selection, doc, length: length))
                    let from = try #require(ViewMath.project(knob, view: m.view, proj: m.proj, size: size))
                    try await Task.sleep(for: .milliseconds(100))   // handlers follow the selection
                    func angles() -> [Double] {
                        let d = model.document
                        if selection == .camera { return [d.camera.yawDeg, d.camera.pitchDeg] }
                        return [d.lights[0].yawDeg, d.lights[0].tiltDeg]
                    }
                    let before = angles()
                    eye.onDown?(from, 0, [])
                    // two directions: along an edge-on ring only one of them moves it
                    let to = CGPoint(x: from.x + 25, y: from.y + 25)
                    eye.onDrag?(CGSize(width: 25, height: 25), to, [])
                    let grabbed = model.activeHandle
                    _ = eye.onUp?(to)
                    // knobs can sit on top of each other end on; then the other ring is the one grabbed
                    guard case .ring(let got) = grabbed else { Issue.record("no ring under the knob \(ring)"); continue }
                    #expect(angles() != before || got != ring, "ring \(ring) did not turn")
                    if angles() != before { model.undo() }
                }
            }
        }
    }

    /// Dragging an object slides it; a locked prop and Esc leave it where it was.
    @Test func bodyDragMovesTheObject() async throws {
        let model = makeModel()
        model.tool = .select
        model.selection = nil
        let id = try #require(model.document.lights.first?.id)
        model.updateLight(id) { $0.position.y = 2.4 }
        model.step {}
        let w = try await host(ThirdEyeView(model: model), width: 1100, height: 800)
        defer { w.orderOut(nil) }
        let eye = try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first)
        let size = eye.bounds.size
        func screen(_ p: SIMD3<Double>) throws -> CGPoint {
            let m = ViewMath.orbit(model.shown.orbit, aspect: size.width / size.height)
            return try #require(ViewMath.project(p, view: m.view, proj: m.proj, size: size))
        }
        func drag(_ from: CGPoint, _ button: Int = 0, _ flags: NSEvent.ModifierFlags = []) -> CGPoint {
            let to = CGPoint(x: from.x + 100, y: from.y)
            eye.onDown?(from, button, flags)
            eye.onDrag?(CGSize(width: 100, height: 0), to, flags)
            return to
        }
        let before = model.document
        let head = before.lights[0].position
        var to = drag(try screen(head))
        #expect(model.selection == .light(id) && model.document == before && model.interacting)
        _ = eye.onUp?(to)
        let moved = model.document.lights[0].position
        let at = try screen(moved)
        #expect(hypot(at.x - to.x, at.y - to.y) < 1 && abs(moved.y - head.y) < 1e-9, "\(at) \(to) \(head) \(moved)")
        model.undo()
        #expect(model.document == before)
        // Esc
        try await Task.sleep(for: .milliseconds(200))
        model.selection = nil
        to = drag(try screen(head))
        _ = model.handleKey(code: 53, characters: nil, flags: [])   // needs a key window; else cancel by hand below
        if model.interacting { #expect(model.cancelDrag()) }
        _ = eye.onUp?(to)
        #expect(model.document == before)
        // a locked prop orbits
        model.addProp("table", at: SIMD3(1.5, 0, 1.5))
        guard case .prop(let prop) = model.selection else { Issue.record("no prop"); return }
        model.updateProp(prop) { $0.locked = true }
        model.document.lights = []
        model.selection = nil
        try await Task.sleep(for: .milliseconds(200))
        let placed = try #require(model.document.prop(prop))
        let box = try #require(Picking.bounds(.prop(prop), model.document, model.catalog))
        let centre = try screen((box.min + box.max) / 2)
        #expect(Picking.pick(centre, size: size, model.document, model.catalog) == .prop(prop))
        let orbit = model.document.orbit
        to = drag(centre)
        _ = eye.onUp?(to)
        #expect(model.document.prop(prop) == placed && model.document.orbit != orbit)
        // Ctrl-click is a right click: it opens the menu
        eye.onDown?(centre, 0, .control)
        #expect(eye.onUp?(centre) != nil)
    }

    @Test func arrowsFollowTheViewAndMonitorEditsTheCamera() async throws {
        let model = makeModel()
        model.document.orbit.azimuthDeg = 100
        model.selection = .camera
        var from = model.document.camera.position
        #expect(model.nudge(code: 126, shift: false))
        #expect(simd_distance(model.document.camera.position, from + SIMD3(-0.1, 0, 0)) < 1e-12)
        from = model.document.camera.position
        #expect(model.nudge(code: 116, shift: true) && abs(model.document.camera.position.y - from.y - 0.01) < 1e-12)
        model.selection = .character
        #expect(!model.nudge(code: 116, shift: false))

        let w = try await host(MonitorView(model: model), width: 800, height: 500)
        defer { w.orderOut(nil) }
        let monitor = try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first)
        model.step {}
        let before = model.document
        monitor.onDown?(.zero, 0, [])
        monitor.onDrag?(.zero, CGPoint(x: 100, y: 50), [])
        #expect(model.document == before)
        _ = monitor.onUp?(CGPoint(x: 100, y: 50))
        #expect(abs(model.document.camera.yawDeg - before.camera.yawDeg - 10) < 1e-9)
        #expect(abs(model.document.camera.pitchDeg - before.camera.pitchDeg + 5) < 1e-9)
        model.undo()
        #expect(model.document == before)
        let focal = before.camera.focalMm
        monitor.onScroll?(CGSize(width: 0, height: 1), false, .zero, [], true)
        if focal < model.lens?.focalsMm.max() ?? focal { #expect(model.document.camera.focalMm > focal) }
        model.undo()
        #expect(model.document.camera.focalMm == focal)

        model.frameAll()
        let start = model.document.orbit
        try await Task.sleep(for: .seconds(0.6))
        #expect(model.document.orbit != start && model.liveOrbit == nil)
    }

    @Test func swapFixtureKeepsTheRigAndReportsWhatWentIsOneStep() throws {
        let model = makeModel()
        let id = try #require(model.document.lights.first?.id)
        model.selection = .light(id)
        let old = try #require(model.selectedLight.flatMap { model.fixture($0.fixtureId) })
        // a fixture and a modifier that fits the old one but not the new one
        let pair = try #require(model.catalog.modifiers.lazy.compactMap { m -> (Modifier, FixtureSpec)? in
            guard m.isForLight, m.type != "gel", m.fits(old), m.support(old) == .datasheet || m.support(old) == .derived else { return nil }
            return model.catalog.fixtures.first { !m.fits($0) }.map { (m, $0) }
        }.first)
        model.updateLight(id) { $0.modifierIds = [pair.0.id]; $0.candelaOverride = 100 }
        model.step {}   // end the coalescing window
        let before = try #require(model.selectedLight)
        model.swapFixture(pair.1)
        let after = try #require(model.selectedLight)
        #expect(after.fixtureId == pair.1.id && after.modifierIds == nil && after.candelaOverride == nil)
        #expect(after.position == before.position && after.yawDeg == before.yawDeg && after.tiltDeg == before.tiltDeg)
        #expect(after.name == before.name && after.dimmer == before.dimmer)
        #expect(model.swapNote?.dropped.contains(pair.0.name) == true)
        model.undo()
        #expect(model.selectedLight == before)
    }

    /// Panels read a snapshot while a slider or number is held, so they are not rebuilt on every step.
    @Test func panelsHoldStillDuringADrag() throws {
        let model = makeModel()
        let before = model.document
        model.editGesture(true)
        model.document.camera.iso += 100
        #expect(model.panelDocument == before && model.document != before)
        model.editGesture(false)
        #expect(model.panelDocument == model.document)
    }

    /// Real events through both viewports: a second button pressed mid-drag, and a mouse-up that never arrives.
    @Test func aSecondMouseButtonDoesNotFreezeThePanels() async throws {
        let model = makeModel()
        let w = try await host(ContentView(model: model))
        defer { w.orderOut(nil) }
        for kind in [ViewKind.thirdEye, .monitor] {
            let view = try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first { $0.kind == kind })
            var at = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: view.convert(at, to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            if kind == .thirdEye {   // start on something that a left drag moves, so the drag holds the panels
                search: for x in stride(from: 20, to: view.bounds.width, by: 20) {
                    for y in stride(from: 20, to: view.bounds.height, by: 20) {
                        at = NSPoint(x: x, y: y)
                        view.mouseDown(with: event(.leftMouseDown))
                        at.x += 10
                        view.mouseDragged(with: event(.leftMouseDragged))
                        if model.interacting { break search }
                        view.mouseUp(with: event(.leftMouseUp))
                    }
                }
            } else {
                view.mouseDown(with: event(.leftMouseDown))
            }
            #expect(model.interacting, "\(kind)")
            view.rightMouseDown(with: event(.rightMouseDown))
            view.rightMouseUp(with: event(.rightMouseUp))
            #expect(model.interacting, "\(kind): the left button is still down")
            view.mouseUp(with: event(.leftMouseUp))
            #expect(!model.interacting, "\(kind)")
            model.setBody("sony-venice1")
            #expect(model.panelDocument.camera.bodyId == "sony-venice1")
            model.setBody("arri-alexa35")
        }
        // New Scene during a drag
        model.monitorDown(.zero)
        model.perform(.new)
        #expect(!model.interacting && model.monitorDrag == nil)
        model.setBody("sony-venice1")
        #expect(model.panelDocument.camera.bodyId == "sony-venice1")
    }

    @Test func aNewCameraBringsItsBaseISOUnlessOneWasSet() throws {
        let model = makeModel()
        model.setBody("bmd-pyxis-6k")
        #expect(model.document.camera.iso == 400)
        model.setBody("arri-alexa35")   // no base ISO in the data
        #expect(model.document.camera.iso == 800)
        model.document.camera.iso = 1600
        model.setBody("bmd-pyxis-6k")
        #expect(model.document.camera.iso == 1600)
    }

    @Test func meterReadsAndMiddleGreyApplies() throws {
        let model = makeModel()
        let r = model.meterReading()
        #expect(r.total > 0 && r.point == model.facePoint)
        let shutter = model.shutterSeconds, c = model.document.camera
        // at the metered stop an 18% grey leaves the camera at 0.18
        let t = Exposure.incidentTStop(lux: r.total, shutterS: shutter, iso: c.iso)
        #expect(abs(Exposure.scale(tStop: t, shutterS: shutter, iso: c.iso) * 0.18 * r.total / .pi - 0.18) < 1e-9)
        let iso = Exposure.middleGreyISO(lux: r.total, tStop: c.tStop, shutterS: shutter)
        #expect(abs(Exposure.incidentTStop(lux: r.total, shutterS: shutter, iso: iso) - c.tStop) < 1e-9)
        let grey = try #require(model.middleGrey(lux: r.total))
        #expect(Exposure.tStops.contains(grey.tStop) && Exposure.isos.contains(grey.iso))
        let size = CGSize(width: 1100, height: 800)
        let m = ViewMath.orbit(model.document.orbit, aspect: size.width / size.height)
        let floor = SIMD3<Double>(1.5, 0, 1.5)
        let at = try #require(ViewMath.project(floor, view: m.view, proj: m.proj, size: size))
        let hit = try #require(Picking.point(at, size: size, model.document, model.catalog))
        #expect(simd_distance(hit, floor) < 0.05)
    }
}
