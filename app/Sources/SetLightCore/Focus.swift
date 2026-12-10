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
}
