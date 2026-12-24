import Foundation
import Testing
@testable import SetLightApp
@testable import SetLightCore

@MainActor @Suite(.serialized) struct CameraMoveAppTests {
    @Test func addPositionThenMoveTheCamera() throws {
        let model = AppModel(arguments: ["--data", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized.path])
        func times() -> [Double] { model.document.cameraKeys.map(\.t) }
        model.document.camera.support = "dolly"
        let x = model.document.camera.position.x
        model.addPosition()
        #expect(times() == [0] && !model.isPlacing)
        model.addPosition()
        #expect(times() == [0, 0.5] && model.playhead == 0.5 && model.isPlacing)
        model.step { model.document.camera.position.x = x + 2 }
        #expect(times() == [0, 4] && model.playhead == 4 && model.document.cameraKeys[1].position.x == x + 2)
        // a viewport drag shows the new time before it is let go
        model.live = model.document
        model.live?.camera.position.x = x + 3
        #expect(model.shown.cameraKeys[1].t == 6 && times() == [0, 4])
        model.commitLive()
        #expect(times() == [0, 6] && model.document.animation?.durationS == 6)
        model.step { model.document.camera.position.x = x + 2 }
        #expect(times() == [0, 4] && model.document.animation?.durationS == 5)

        // one undo takes back the camera and its time together
        model.undo()
        #expect(times() == [0, 6] && model.playhead == 6 && model.isPlacing)
        model.undo(redo: true)
        #expect(times() == [0, 4] && model.playhead == 4)

        // retimed by hand: moving the camera there again leaves the time alone
        #expect(model.moveKeys(camera: true, from: 4, to: 1) == 1)
        model.seek(1)
        model.document.camera.position.x = x + 4
        #expect(times() == [0, 1] && !model.isPlacing)
        model.seek(1)
        // the next position starts from the last one, wherever the playhead is, and leaves the others alone
        model.seek(0.5)
        model.addPosition()
        #expect(times() == [0, 1, 1.5] && model.document.camera.position.x == x + 2)
        model.step { model.document.camera.position.x = x + 3 }
        #expect(times() == [0, 1, 3])
        // moved first, added after: keyed where it stands
        model.seek(0)
        model.document.camera.position.x = x + 5
        model.addPosition()
        #expect(times() == [0, 1, 3, 7] && model.document.cameraKeys[3].position.x == x + 5)
        model.undo()
        #expect(times() == [0, 1, 3] && !model.isPlacing && model.playhead == 3)
    }

    @Test func nearestFocusAndFocalButtons() throws {
        let model = AppModel(arguments: ["--data", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized.path])
        model.document.camera.focusM = 9
        model.focusNearestActor()
        #expect(abs(model.document.camera.focusM - model.document.depth(of: model.facePoint)) <= 0.0051)
        for mm in try #require(model.lens).quickFocals {
            model.document.camera.tStop = 0.5
            model.setFocal(mm)
            #expect(model.document.camera.focalMm == mm && model.document.camera.tStop == model.lens!.widest(atMm: mm))
        }
    }
}
