import AppKit
import SwiftUI
import Testing
import simd
@testable import SetLightApp
@testable import SetLightCore

@MainActor @Suite(.serialized) struct PoseToolTests {
    private func model() -> AppModel {
        AppModel(arguments: ["--data", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized.path])
    }

    /// The real third eye, off screen: a dot dragged is one undo step, and nothing but the pose changes.
    @Test func draggingADotPosesInOneUndo() async throws {
        let model = model()
        guard model.catalog.characters.contains(where: { $0.id == "Male_Adult_01" && Skin.load($0) != nil }) else { return }
        model.document.character.characterId = "Male_Adult_01"
        model.selection = .camera
        model.document.orbit = Navigate.preset(model.document.orbit, .front)
        model.tool = .pose
        #expect(model.selection == .character)   // the tool finds somebody
        _ = NSApplication.shared
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1400, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: ThirdEyeView(model: model))
        w.orderFrontRegardless()
        defer { w.orderOut(nil) }
        try await Task.sleep(for: .seconds(1))
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        let eye = try #require(views(w.contentView!).compactMap { $0 as? ViewportView }.first { $0.kind == .thirdEye })
        func at(_ h: PoseHandle) throws -> CGPoint {
            let m = ViewMath.orbit(model.shown.orbit, aspect: eye.bounds.width / eye.bounds.height)
            let p = try #require(model.shown.character.poseHandles(model.catalog).first { $0.handle == h }).at
            return try #require(ViewMath.project(p, view: m.view, proj: m.proj, size: eye.bounds.size))
        }
        func drag(_ h: PoseHandle, _ dx: Double, _ dy: Double) throws {
            let from = try at(h)
            eye.onDown?(from, 0, [])
            for i in 1...10 { eye.onDrag?(CGSize(width: dx / 10, height: dy / 10), CGPoint(x: from.x + dx * Double(i) / 10, y: from.y + dy * Double(i) / 10), []) }
        }
        let before = model.document
        let start = try at(.handL)
        try drag(.handL, 25, -40)
        #expect(model.document == before && model.live != nil)   // nothing is written until the release
        let now = try at(.handL)
        #expect(hypot(now.x - start.x - 25, now.y - start.y + 40) < 3, "\(start) \(now)")   // the hand is under the pointer
        _ = eye.onUp?(now)
        #expect(model.document.character.bend?["handLY"] ?? 0 > 5 && model.document.character.position == before.character.position)
        model.undo()
        #expect(model.document.character == before.character)

        try drag(.head, 40, 30)
        _ = eye.onUp?(.zero)
        #expect(model.document.character.lookYawDeg == 16 && model.document.character.bend == ["headNod": 12])   // to the right on screen, and down
        try drag(.footR, -30, -30)
        #expect(model.cancelDrag() && model.document.character.bend == ["headNod": 12] && model.live == nil)
        _ = eye.onUp?(.zero)

        // a change on a keyed character says so until it is keyed
        #expect(!model.unkeyed && model.recordKey() && !model.unkeyed)
        model.document.updateCharacter(.character) { $0.setExpression(["smile": 80]) }
        #expect(model.unkeyed && model.recordKey() && !model.unkeyed)
        model.toggleLocked(.character)
        let locked = model.document
        try drag(.handL, 25, -40)
        _ = eye.onUp?(.zero)
        #expect(model.document.character == locked.character)
    }

    @Test func savedPoseGoesToAnotherPerson() throws {
        let model = model(), url = FileManager.default.temporaryDirectory.appending(path: "poses-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        model.selection = .character
        model.document.updateCharacter(.character) { ($0.pose, $0.bend) = ("talk", ["chestLean": 12]) }
        model.savePose("Leaning in", to: url)
        let added = model.document.addCharacter(Mannequin())
        let other = try #require(added)
        let saved = try #require(model.poses.first { $0.name == "Leaning in" })
        model.applyPose(saved, to: other)
        #expect(model.document.who(other)?.pose == "talk" && model.document.who(other)?.bend == ["chestLean": 12])
        model.undo()
        #expect(model.document.who(other)?.bend == nil)
        model.look(other, at: Selection.camera.key)
        #expect(model.document.who(other)?.gaze == "camera")
        model.deletePose("Leaning in", to: url)
        #expect(model.poses.isEmpty)
    }
}
