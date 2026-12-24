import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct CameraMoveTests {
    let catalog = Catalog.load(dataDir: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../data").standardized)

    /// A move through `stops` metres along x, laid out as "+ Position" does.
    private func move(_ rig: CameraSupport?, _ stops: [SIMD3<Double>], speed: Double? = nil, fps: Double = 24) -> SceneDocument {
        var s = SceneFile.defaultScene(Catalog())
        (s.camera.support, s.camera.moveSpeedMS, s.camera.fps) = (rig?.rawValue, speed, fps)
        for p in stops {
            s.camera.position = p + [0, 1.2, 0]
            s.placePosition(replacing: false, clip: 5)
        }
        return s
    }
    private func times(_ s: SceneDocument) -> [Double] { s.cameraKeys.map(\.t) }

    @Test func timeIsPathOverSpeed() {
        #expect(times(move(.dolly, [[0, 0, 0], [2, 0, 0]])) == [0, 4])
        #expect(times(move(.slider, [[0, 0, 0], [1, 0, 0]])) == [0, 4])
        #expect(times(move(.dolly, [[0, 0, 0], [2, 0, 0]], speed: 1)) == [0, 2])
        #expect(times(move(.tripod, [[0, 0, 0], [0, 0, 0]])) == [0, 2])
        #expect(times(move(.dolly, [[0, 0, 0], [0.01, 0, 0]])) == [0, 0.5])   // never shorter
        let odd = times(move(.steadicam, [[0, 0, 0], [1, 0, 0]], fps: 25))[1]
        #expect(abs(odd * 25 - 21) < 1e-9)   // 0.833 s is 20.8 frames
        #expect(move(.dolly, [[0, 0, 0], [4, 0, 0]]).animation?.durationS == 8)   // the clip grows
        // round a corner the path is longer than the straight line, and the time follows the path
        let bent = move(.dolly, [[0, 0, 0], [2, 0, 0], [2, 0, 2]]), k = bent.cameraKeys
        let path = bent.cameraPath(stepsPerKey: 200).line.suffix(201)
        let length = zip(path, path.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
        #expect(length > 2.01 && abs(k[2].t - k[1].t - length / 0.5) < 0.05)
    }

    @Test func motorStaysWithinItsPeak() throws {
        for (rig, speed) in [(CameraSupport.motorSlider, nil), (.motorSlider, 3), (.motorDolly, nil), (.motorDolly, 9)] as [(CameraSupport, Double?)] {
            let top = try #require(rig.maxSpeedMS)
            let s = move(rig, [[0, 0, 0], [0.5, 0, 0], [0.7, 0, 0.6]], speed: speed)
            // measured on the played move, not from the formula
            let end = s.cameraKeys[2].t, h = 1e-3
            let peak = stride(from: h, to: end - h, by: h).map { t in
                simd_distance(s.sample(at: t - h / 2).camera.position, s.sample(at: t + h / 2).camera.position) / h
            }.max()!
            let last = stride(from: s.cameraKeys[1].t + h, to: end - h, by: h).map { t in
                simd_distance(s.sample(at: t - h / 2).camera.position, s.sample(at: t + h / 2).camera.position) / h
            }.max()!
            #expect(last <= top + 1e-3, "\(rig) \(last)")
            #expect((rig.warning(s)?.contains("peaks") == true) == (peak > top + 1e-3), "\(rig) \(peak)")
        }
        // another camera's keys are not this rig's move
        var s = move(.tripod, [[0, 0, 0], [0, 0, 0]])
        var other = s.cameraKeys[0]
        (other.cam, other.position.x) = (1, 5)
        s.animation?.camera.append(other)
        #expect(CameraSupport.tripod.warning(s) == nil)
    }

    @Test func onlyTheLastPositionIsRetimed() throws {
        var s = move(.dolly, [[0, 0, 0], [2, 0, 0], [3, 0, 0]])
        #expect(times(s) == [0, 4, 6] && s.moveKeys(camera: true, from: 4, to: 1) == 1)
        s.camera.position.x = 5
        s.placePosition(replacing: true, clip: 5)
        #expect(times(s) == [0, 1, 7])
        s.camera.moveSpeedMS = 0.8
        #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    }

    @Test func nearestActorIsInFrameAndInFront() throws {
        var s = SceneFile.defaultScene(catalog)
        let front = s.depth(of: s.character.facePoint(catalog))
        #expect(abs(try #require(s.nearestFaceDepth(catalog)) - front) < 1e-9)
        #expect(abs(s.camera.focusM - front) <= 0.0051)
        let added = s.addCharacter(Mannequin())
        let other = try #require(added)
        func put(_ at: SIMD3<Double>) -> Double? { s.updateCharacter(other) { $0.position = at }; return s.nearestFaceDepth(catalog) }
        #expect(put([0, 0, 3]) == s.nearestFaceDepth(catalog) && abs(put([0, 0, 3])! - front) < 1e-9)   // behind the camera, and closer
        #expect(abs(put([3, 0, 1])! - front) < 1e-9)   // beside it, out of frame
        #expect(put([0.15, 0, 0.6])! < front - 0.8)
        s.hidden = [other.key]
        #expect(abs(s.nearestFaceDepth(catalog)! - front) < 1e-9)
        s.camera.yawDeg += 180
        #expect(s.nearestFaceDepth(catalog) == nil)
        // off centre the lens axis is shorter than the straight line
        s.camera.yawDeg -= 180 + 12
        #expect(try #require(s.nearestFaceDepth(catalog)) < simd_distance(s.camera.position, s.character.facePoint(catalog)) - 0.02)
    }

    @Test func quickFocalsBelongToTheLens() {
        #expect(!catalog.lenses.isEmpty)
        for lens in catalog.lenses {
            let q = lens.quickFocals
            #expect(q.count == min(5, lens.focalsMm.count) && Set(q).isSubset(of: lens.focalsMm) && q == q.sorted(), "\(lens.id) \(q)")
        }
    }
}
