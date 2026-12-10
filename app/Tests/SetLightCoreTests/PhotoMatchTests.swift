import CoreGraphics
import Foundation
import Testing
import simd
@testable import SetLightCore

/// Projects a known room through a known camera with the renderer's own matrices, then solves it back.
@Test(arguments: [(0.0, 0.0, 0.0), (12.0, -8.0, 0.0), (-20.0, 5.0, 3.0)])
func photoMatchRecoversRoomAndCamera(yaw: Double, pitch: Double, roll: Double) throws {
    let (width, height, depth) = (4.5, 2.8, 6.0), image = CGSize(width: 1600, height: 1200)
    let sensor = SensorMode(name: "t", widthMm: 36, heightMm: 27)
    let rig = CameraRig(bodyId: "b", sensorMode: "t", lensId: "l", focalMm: 24, position: SIMD3(0.4, 1.4, 2.0),
                        yawDeg: yaw, pitchDeg: pitch, rollDeg: roll)
    let m = ViewMath.camera(rig, sensor: sensor, aspect: 4.0 / 3)
    func pixel(_ p: SIMD3<Double>) -> CGPoint {
        let c = m.proj * (m.view * SIMD4(Float(p.x), Float(p.y), Float(p.z), 1))
        return CGPoint(x: Double(c.x / c.w + 1) / 2 * image.width, y: Double(1 - c.y / c.w) / 2 * image.height)
    }
    let w = width / 2, z = -depth / 2
    let points = [SIMD3(-w, 0, z), SIMD3(w, 0, z), SIMD3(w, height, z), SIMD3(-w, height, z), SIMD3(-w, 0, z + 2), SIMD3(w, 0, z + 2)].map(pixel)
    let f = 24.0 / 36 * image.width
    let got = try #require(PhotoMatch.solve(points: points, image: image, focalPx: f, height: height))
    #expect(abs(got.width - width) < 0.01)
    #expect(abs(got.depth - (rig.position.z - z + 1)) < 0.01)
    #expect(abs(got.position.x - rig.position.x) < 0.01 && abs(got.position.y - rig.position.y) < 0.01)
    #expect(abs(got.yawDeg - yaw) < 0.1 && abs(got.pitchDeg - pitch) < 0.1 && abs(got.rollDeg - roll) < 0.1)
    #expect(abs(got.focalMm(image: image, sensorWidthMm: 36, sensorHeightMm: 27) - 24) < 0.01)
    #expect(PhotoMatch.solve(points: Array(repeating: .zero, count: 6), image: image, focalPx: f, height: height) == nil)
}
