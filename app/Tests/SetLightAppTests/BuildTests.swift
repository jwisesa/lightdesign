import AppKit
import SwiftUI
import Testing
import simd
@testable import SetLightApp
@testable import SetLightCore

/// The Build tool through the third eye's own mouse handlers, in a window that is never ordered in.
@MainActor @Suite(.serialized) struct BuildTests {
    private struct Rig {
        let model: AppModel, window: NSWindow, eye: ViewportView
        @MainActor func screen(_ x: Double, _ z: Double) -> CGPoint {
            let size = eye.bounds.size, m = ViewMath.orbit(model.shown.orbit, aspect: size.width / size.height)
            return ViewMath.project(SIMD3(x, 0, z), view: m.view, proj: m.proj, size: size)!
        }
        @MainActor func click(_ x: Double, _ z: Double) {
            let p = screen(x, z)
            eye.onDown?(p, 0, [])
            _ = eye.onUp?(p)
        }
        @MainActor func drag(_ a: SIMD2<Double>, _ b: SIMD2<Double>, release: Bool = true) {
            let p = screen(a.x, a.y), q = screen(b.x, b.y)
            eye.onDown?(p, 0, [])
            for i in 1...6 { eye.onDrag?(.zero, CGPoint(x: p.x + (q.x - p.x) * Double(i) / 6, y: p.y + (q.y - p.y) * Double(i) / 6), []) }
            if release { _ = eye.onUp?(q) }
        }
    }

    private func rig() async throws -> Rig {
        let data = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized.path
        let model = AppModel(arguments: ["--data", data])
        _ = NSApplication.shared
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1100, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: ThirdEyeView(model: model))
        for _ in 0..<5 { w.contentView!.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(200)) }
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        return Rig(model: model, window: w, eye: try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first))
    }

    @Test func enteringAndLeavingKeepsTheView() async throws {
        let r = try await rig(), m = r.model
        let orbit = m.document.orbit, snapping = m.snapping
        m.toggleBuild()
        #expect(m.tool == .build && m.document.orbit.ortho == true && m.document.orbit.elevationDeg == 90 && m.snapping && !m.canUndo)
        m.document.orbit.elevationDeg = 40   // turning the view does not end it
        #expect(m.tool == .build)
        m.toggleBuild()
        #expect(m.tool == .move && m.document.orbit == orbit && m.snapping == snapping && !m.canUndo)
    }

    @Test func oneGestureIsOneUndo() async throws {
        let r = try await rig(), m = r.model
        m.toggleBuild()
        m.startEmpty()
        m.document.orbit.distanceM = 20
        let empty = m.document.room
        #expect(empty.walls == [])
        try await Task.sleep(for: .milliseconds(300))
        let drawn = r.eye.redraws
        r.drag([-2, -1.5], [2, 1.5], release: false)
        #expect(m.document.room == empty && m.build.room?.wallList.count == 4 && !m.interacting)
        try await Task.sleep(for: .milliseconds(100))
        #expect(r.eye.redraws == drawn)   // only the overlay moved: no frame, so no bounce
        _ = r.eye.onUp?(r.screen(2, 1.5))
        let room = m.document.room
        #expect(room.walls?.count == 4 && room.boundsSize == [4, 3])

        func undoes(_ before: Room, _ name: String) { m.undo(); #expect(m.document.room == before, "\(name)"); m.undo(redo: true) }
        undoes(empty, "room")
        r.drag([2, 0.4], [3, 0.4])   // a wall
        #expect(m.document.room.boundsSize == [5, 3] && m.document.room.floorAreas.count == 1)
        undoes(room, "wall")
        let wide = m.document.room
        r.drag([-2, -1.5], [-3, -2])   // a corner
        #expect(m.document.room.corners.contains([-3, -2]) && m.document.room.floorAreas.count == 1)
        undoes(wide, "corner")
        m.undo()

        // a window from the library, then along its wall, then away
        let above = Ray(origin: [0.4, 9, -1.5], direction: [0, -1, 0]), kind = try #require(OpeningKind.all.first { $0.id == "window" })
        #expect(m.aimOpening(kind, above, reach: 0.1, snap: true) && m.document.room == wide)
        m.dropOpening(kind, above, reach: 0.1, snap: true)
        #expect(m.document.room.windows?.count == 1 && m.opening == 0 && m.selectedWall != nil)
        undoes(wide, "drop")
        let placed = m.document.room, at = placed.wallList[placed.windows![0].wall].middle.x + placed.windows![0].centerM
        r.drag([at, -1.5], [at + 0.7, -1.5])
        #expect(m.document.room.windows![0].centerM != placed.windows![0].centerM && m.document.room.walls == placed.walls)
        undoes(placed, "slide")
        r.click(at + 0.7, -1.5)
        m.deleteSelected()
        #expect(m.document.room.windows == nil && m.document.room.walls?.count == 4 && m.selectedWall != nil)   // the opening, not the wall
        m.deleteSelected()
        #expect(m.document.room.walls?.count == 3 && m.selection == nil)
        // Esc in a drag leaves nothing
        let left = m.document.room
        r.drag([-2, 0.3], [-4, 0.3], release: false)
        #expect(m.build.room != nil && m.buildKey(code: 53, characters: nil))
        _ = r.eye.onUp?(r.screen(-4, 0.3))
        #expect(m.document.room == left && m.build.room == nil)
    }

    @Test func clicksAndTypedLengthsDrawAChain() async throws {
        let r = try await rig(), m = r.model
        m.toggleBuild()
        m.startEmpty()
        m.document.orbit.distanceM = 20
        #expect(!m.buildKey(code: 18, characters: "1"))   // nothing being drawn: 1 is still the front view
        r.click(-2, -2)
        let orbit = m.document.orbit
        r.eye.onHover?(r.screen(1, -1.95))
        for c in ["3", ",", "5"] { #expect(m.buildKey(code: 20, characters: c)) }
        #expect(m.document.orbit == orbit && m.build.typed == "3,5")
        #expect(m.buildKey(code: 36, characters: "\r"))
        #expect(m.document.room.walls?.count == 1 && m.document.room.wallList[0].b == [1.5, -2])
        try await Task.sleep(for: .milliseconds(30))
        r.click(1.5, 1)
        m.undo()   // takes the corner back too
        #expect(m.document.room.walls?.count == 1 && m.build.chain.count == 2)
        r.click(1.5, 1)
        r.click(-2, 1)
        r.click(-1.95, -1.96)   // near the first corner
        #expect(m.document.room.walls?.count == 4 && m.document.room.floorAreas.count == 1 && m.build.chain.isEmpty)
        // a wall across: from a corner click, a double-click stops
        r.click(4, 0)
        r.click(5, 0)
        r.click(5, 0)
        #expect(m.document.room.walls?.count == 5 && m.build.chain.isEmpty)
        // select, then from the same wall into the room
        r.click(0, -2)
        #expect(m.selectedWall == 0)
        r.click(0, -2)
        r.click(0, 1)
        #expect(m.document.room.floorAreas.count == 2 && m.build.chain.isEmpty)   // closing an area ends it
    }

    @Test func aLockedRoomRefuses() async throws {
        let r = try await rig(), m = r.model
        m.toggleBuild()
        m.toggleLocked(.room)
        let before = m.document
        r.drag([-1, -1], [1, 1])
        r.click(0, 0)
        r.drag([3, 0], [4, 0])
        m.startEmpty()
        m.selection = .wall(before.room.wallList[0].id)
        m.deleteSelected()
        #expect(m.document == before && m.build.chain.isEmpty && m.buildProblem != nil)
        m.toggleLocked(.wall(before.room.wallList[0].id))   // unlocking a wall of a locked room unlocks the room
        #expect(m.buildProblem == nil)
    }

    @Test func wallFieldsEditTheRoom() async throws {
        let r = try await rig(), m = r.model
        m.tool = .build
        let wall = m.document.room.wallList[2]
        m.selection = .wall(wall.id)
        m.add("open:door")
        m.add("open:window")
        #expect(m.document.room.windows?.count == 2)
        let before = m.document.room
        // one number drag, down through a wall too short for its door and back up
        m.editGesture(true)
        for v in [5, 2, 0.5, 4.0] { m.setRoom { $0.setLength(ofWall: 2, v) } }
        m.editGesture(false)
        #expect(m.document.room.wallList[2].length == 4 && m.document.room.windows!.map(\.widthM) == before.windows!.map(\.widthM) && m.document.room.floorAreas.count == 1)
        m.undo()
        #expect(m.document.room == before)
    }

    @Test func finishesFromTheLibrary() async throws {
        let r = try await rig(), m = r.model
        let plain = m.document.room
        let brick = try #require(m.material("finish:brick-red")), ray = Ray(origin: [0, 1.6, 0], direction: [0, 0, -1])
        #expect(m.aimFinish(brick, ray, reach: 0.1) && m.live?.room != plain && m.document.room == plain)   // seen before it is dropped
        m.dropFinish(brick, ray, reach: 0.1)
        #expect(m.live == nil && m.selectedWall == 2 && m.document.room.finish(wall: 2, left: true) == Finish("brick-red") && m.document.room.finish(wall: 0, left: true) == nil)
        m.add("finish:paint-sage")   // on the selected wall
        #expect(m.document.room.finish(wall: 2, left: true) == Finish("paint-sage"))
        m.undo()
        m.undo()
        #expect(m.document.room == plain)
        m.selection = nil
        m.add("finish:brick-painted")
        m.add("finish:parquet")
        #expect(m.document.room.wallFinish == Finish("brick-painted") && m.document.room.floorFinish == Finish("parquet") && m.selection == .room)
        m.toggleLocked(.room)
        m.add("finish:marble")
        #expect(m.document.room.floorFinish == Finish("parquet"))
    }

    @Test func roomsAndSavedSetsFromTheLibrary() async throws {
        let r = try await rig(), m = r.model
        let url = FileManager.default.temporaryDirectory.appending(path: "sets-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let plain = m.document.room, lights = m.document.lights.map(\.id)
        m.add("room:l")
        #expect(m.document.room.wallList.count == 6 && m.document.lights.map(\.id) == lights)
        m.add("finish:stucco")
        let made = m.document.room
        m.saveSet(name: "Mine", to: url)
        let id = try #require(m.catalog.locations.last?.id)
        #expect(m.dropName("saved:" + id) == "Mine")
        m.undo()
        m.undo()
        #expect(m.document.room == plain)
        m.add("saved:" + id)
        #expect(m.document.room == made && m.document.lights.map(\.id) == lights)
        m.toggleLocked(.room)
        m.add("room:rectangle")
        #expect(m.document.room == made && m.errorMessage != nil)
    }
}
