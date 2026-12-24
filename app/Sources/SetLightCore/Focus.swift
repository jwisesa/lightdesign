import Foundation
import simd

// Focus helpers. Distances are depth along the lens axis, as the renderer's blur uses them.

public extension SceneDocument {
    /// Depth of a point in front of the camera, metres (negative: behind it).
    func depth(of p: SIMD3<Double>) -> Double {
        simd_dot(p - camera.position, ViewMath.forward(yawDeg: camera.yawDeg, tiltDeg: camera.pitchDeg))
    }

    /// Near and far limits of sharpness. The f-stop is scaled from the lens's T/f pair, else equals the T-stop;
    /// circle of confusion = sensor diagonal / 1500 (both ASSUMED).
    func depthOfField(_ c: Catalog) -> (nearM: Double, farM: Double) {
        let ratio = c.lens(camera).flatMap { lens in lens.fStop.map { $0 / lens.tStop } }
        return Optics.dof(focalMm: camera.focalMm, fStop: camera.tStop * (ratio ?? 1), focusM: camera.focusM,
                          cocMm: c.sensor(camera).diagonalMm / 1500)
    }

    /// Focus so that all of `points` share the depth of field as evenly as a lens can: the harmonic mean of
    /// the nearest and farthest depth. nil when none is in front of the camera.
    func focusDistance(for points: [SIMD3<Double>]) -> Double? {
        let d = points.map(depth).filter { $0 > 0.05 }
        guard let near = d.min(), let far = d.max() else { return nil }
        return 2 * near * far / (near + far)
    }

    /// Depth of the nearest visible character whose face is inside the frame lines (the whole picture without them).
    /// Walls and props in the way are not considered. nil when no face is in frame.
    func nearestFaceDepth(_ c: Catalog) -> Double? {
        let sensor = c.imageSensor(camera), aspect = sensor.widthMm / sensor.heightMm
        let m = ViewMath.camera(camera, sensor: sensor, aspect: aspect), lines = camera.frameLineAspect ?? aspect
        let half = SIMD2(min(1, lines / aspect), min(1, aspect / lines)) / 2
        return cast.filter { !isHidden($0.0) }.compactMap { _, who in
            let face = who.facePoint(c)
            guard let p = ViewMath.project(face, view: m.view, proj: m.proj, size: CGSize(width: 1, height: 1)),
                  abs(p.x - 0.5) <= half.x, abs(p.y - 0.5) <= half.y else { return nil }
            return depth(of: face)
        }.min()
    }
}

public extension LensSeries {
    /// Up to five focal lengths of this set for quick buttons, wide to long: the ones nearest to the common five.
    var quickFocals: [Double] {
        var left = focalsMm
        return [35.0, 50, 25, 85, 18].compactMap { want in
            left.indices.min { abs(left[$0] - want) < abs(left[$1] - want) }.map { left.remove(at: $0) }
        }.sorted()
    }
}
