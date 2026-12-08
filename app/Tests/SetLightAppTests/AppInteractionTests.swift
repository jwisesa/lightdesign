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
        let before = model.document.character.position
        try await drop("char:" as NSString)
        #expect(model.selection == .character && model.document.character.position != before)
        model.undo()
        #expect(model.document.character.position == before)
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
    @Test func numberFieldsDrag() async throws {
        let model = makeModel()
        model.document.recordKey(.camera, at: 0)   // the timeline then has a Length field
        let light = try #require(model.document.lights.first)
        let cases: [(Selection, AnyView, Double, [String])] = [
            (.light(light.id), AnyView(InspectorView(model: model)), 2400, ["Dimmer percent", "X", "Head height", "Z", "Pan", "Tilt"]),
            (.camera, AnyView(InspectorView(model: model)), 2400, ["Focal length", "T-stop", "Focus distance", "Shutter angle", "Frame rate", "ISO", "Pan", "Roll"]),
            (.character, AnyView(InspectorView(model: model)), 2400, ["Facing", "X", "Z"]),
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
