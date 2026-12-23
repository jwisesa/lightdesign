import AppKit
import SwiftUI
import Testing
@testable import SetLightApp
@testable import SetLightCore

/// Locks, the library, playback and redraws, in windows that are never ordered in.
@MainActor @Suite(.serialized) struct LayoutTests {
    private func makeModel() -> AppModel {
        let data = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized.path
        return AppModel(arguments: ["--data", data])
    }

    private func host(_ view: some View, _ width: Double, _ height: Double) async throws -> NSWindow {
        _ = NSApplication.shared
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: view)
        try await settle(w, 5)
        return w
    }

    private func settle(_ w: NSWindow, _ n: Int = 2) async throws {
        for _ in 0..<n { w.contentView!.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(200)) }
    }

    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }

    @Test func lockedLightStaysWhereItIs() async throws {
        let model = makeModel()
        let id = try #require(model.document.lights.first?.id)
        model.selection = .light(id)
        model.toggleLocked(.light(id))
        let locked = model.document
        _ = model.nudge(code: 124, shift: false)
        model.aimSelectedLight()
        model.deleteSelected()
        #expect(model.document == locked)

        // the same drag that moves an unlocked light (see gizmoDragCommitsOnReleaseAsOneStep) turns the view
        let w = try await host(ThirdEyeView(model: model), 1100, 800)
        let eye = try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first), size = eye.bounds.size
        let m = ViewMath.orbit(locked.orbit, aspect: size.width / size.height)
        let at = try #require(ViewMath.project(locked.lights[0].position, view: m.view, proj: m.proj, size: size))
        eye.onDown?(at, 0, [])
        for i in 1...5 { eye.onDrag?(CGSize(width: 8, height: 0), CGPoint(x: at.x + Double(i) * 8, y: at.y), []) }
        _ = eye.onUp?(CGPoint(x: at.x + 40, y: at.y))
        #expect(model.document.lights == locked.lights && model.document.orbit != locked.orbit)

        model.undo()
        #expect(!model.document.isLocked(.light(id)))
        model.deleteSelected()
        #expect(!model.document.lights.contains { $0.id == id })
    }

    @Test func lockedFieldsCannotBeDragged() async throws {
        let model = makeModel()
        let id = try #require(model.document.lights.first?.id)
        model.selection = .light(id)
        let w = try await host(InspectorView(model: model), 320, 2400)
        func titles() -> [String] { views(w.contentView!).compactMap { ($0 as? ScrubView)?.surface?.title } }
        #expect(titles().contains("Pan") && titles().contains("Dimmer percent"))
        model.toggleLocked(.light(id))
        try await settle(w)
        #expect(!titles().contains("Pan") && titles().contains("Dimmer percent"))   // the dimmer is not locked
    }

    @Test func libraryAddsAndTakesOff() throws {
        let model = makeModel()
        for kind in LibraryKind.allCases {
            var q = LibraryQuery()
            q.kind = kind
            let r = q.result(model.catalog)
            #expect(r.total > 0 && r.total == r.shelves.reduce(0) { $0 + $1.items.count }, "\(kind) is empty")
            let ids = r.shelves.flatMap(\.items).map(\.id)
            #expect(Set(ids).count == ids.count, "\(kind) lists something twice")
        }
        var q = LibraryQuery()
        let lights = model.document.lights.count
        model.add(try #require(q.result(model.catalog).shelves.first?.items.first).id)
        #expect(model.document.lights.count == lights + 1)
        // what a modifier tile offers for the selected light goes on it, and off again
        (q.kind, q.lightFixture) = (.modifiers, model.selectedFixtureId)
        let mod = try #require(q.result(model.catalog).shelves.first?.items.first).id
        model.add(mod)
        #expect(model.selectedModifiers == [String(mod.dropFirst(4))])
        model.add(mod)
        #expect(model.selectedModifiers.isEmpty)
        // a layer dragged onto the set carries the same thing
        #expect(model.payload(try #require(model.selection)) == model.selectedLight?.fixtureId)
    }

    @Test func monitorRedrawsOnlyForWhatItShows() async throws {
        let model = makeModel()
        let w = try await host(ContentView(model: model), 1280, 800)
        let ports = views(w.contentView!).compactMap { $0 as? ViewportView }
        let monitor = try #require(ports.first { $0.kind == .monitor }), eye = try #require(ports.first { $0.kind == .thirdEye })
        func drawn(_ change: () -> Void) async throws -> (monitor: Bool, eye: Bool) {
            try await settle(w)
            let (a, b) = (monitor.redraws, eye.redraws)
            change()
            try await settle(w)
            return (monitor.redraws > a, eye.redraws > b)
        }
        var orbit = model.document.orbit
        orbit.azimuthDeg += 5
        let orbited = try await drawn { model.navigate(orbit, held: false) }
        #expect(!orbited.monitor && orbited.eye)
        let tab = try await drawn { model.dockTab = model.dockTab == .lights ? .scopes : .lights }
        #expect(!tab.monitor && !tab.eye)
        let dimmed = try await drawn { model.document.lights[0].dimmer = 0.33 }
        #expect(dimmed.monitor && dimmed.eye)
        // the camera page keeps the same Metal views, and does not draw the third eye
        model.page = .camera
        try await settle(w, 4)
        let now = views(w.contentView!).compactMap { $0 as? ViewportView }
        #expect(now.contains { $0 === monitor } && now.contains { $0 === eye } && eye.isHidden && !monitor.isHidden)
        model.page = .set
    }

    @Test func playbackLeavesThePanelsAlone() async throws {
        let model = makeModel()
        model.document.recordKey(.camera, at: 0)
        model.document.camera.position.x += 1
        model.document.recordKey(.camera, at: 2)
        model.seek(0)
        let before = model.document
        model.togglePlay()
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.playing && model.document == before && model.shown.camera.position.x > before.camera.position.x)
        model.pause()
        #expect(model.live == nil && model.document.camera.position.x > before.camera.position.x)
    }
}
