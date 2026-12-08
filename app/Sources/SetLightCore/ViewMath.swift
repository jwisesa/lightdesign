import Foundation
import simd

public enum ViewMath {
    static let nearZ: Float = 0.05, farZ: Float = 500

    /// Shared aim convention for cameras and fixtures: yaw 0 looks down -Z, positive yaw turns toward +X,
    /// negative tilt/pitch looks down. Unit vector.
    public static func forward(yawDeg: Double, tiltDeg: Double) -> SIMD3<Double> {
        let y = yawDeg * .pi / 180, t = tiltDeg * .pi / 180
        return SIMD3(sin(y) * cos(t), sin(t), -cos(y) * cos(t))
    }

    /// Inverse of `forward`: yaw and tilt that aim from one point at another.
    public static func angles(from: SIMD3<Double>, to: SIMD3<Double>) -> (yaw: Double, pitch: Double) {
        let d = to - from
        return (atan2(d.x, -d.z) * 180 / .pi, atan2(d.y, hypot(d.x, d.z)) * 180 / .pi)
    }

    public static func camera(_ rig: CameraRig, sensor: SensorMode, aspect: Double) -> (view: simd_float4x4, proj: simd_float4x4) {
        let halfTanH = tan(Optics.horizontalFOVDeg(focalMm: rig.focalMm, sensorWidthMm: sensor.widthMm) * .pi / 360)
        let proj = perspective(fovy: Float(2 * atan(halfTanH / aspect)), aspect: Float(aspect), near: nearZ, far: farZ)
        let rot = simd_quatf(angle: Float(-rig.yawDeg * .pi / 180), axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: Float(rig.pitchDeg * .pi / 180), axis: SIMD3(1, 0, 0))
            * simd_quatf(angle: Float(rig.rollDeg * .pi / 180), axis: SIMD3(0, 0, 1))
        var world = simd_float4x4(rot)
        world.columns.3 = SIMD4(f3(rig.position), 1)
        return (simd_inverse(world), proj)
    }

    public static func orbit(_ o: OrbitState, aspect: Double) -> (view: simd_float4x4, proj: simd_float4x4) {
        let az = o.azimuthDeg * .pi / 180, el = o.elevationDeg * .pi / 180
        let offset = SIMD3<Double>(sin(az) * cos(el), sin(el), cos(az) * cos(el)) * o.distanceM
        // Up is the derivative of the offset by elevation, so straight down (90) is still defined.
        let up = SIMD3<Double>(-sin(az) * sin(el), cos(el), -cos(az) * sin(el))
        let view = lookAt(eye: f3(o.target + offset), center: f3(o.target), up: f3(up))
        let proj = o.ortho == true
            ? orthographic(halfHeight: Float(o.distanceM * tan(Navigate.halfFovY)), aspect: Float(aspect), range: farZ)
            : perspective(fovy: Float(2 * Navigate.halfFovY), aspect: Float(aspect), near: nearZ, far: farZ)
        return (view, proj)
    }

    /// Returns nil when the point is behind the camera or outside the depth range. Off-screen points are returned.
    public static func project(_ p: SIMD3<Double>, view: simd_float4x4, proj: simd_float4x4, size: CGSize) -> CGPoint? {
        let clip = proj * view * SIMD4(f3(p), 1)
        guard clip.w > 0 else { return nil }
        let ndc = SIMD3(clip.x, clip.y, clip.z) / clip.w
        guard ndc.z >= 0, ndc.z <= 1 else { return nil }
        return CGPoint(x: (Double(ndc.x) + 1) / 2 * size.width, y: (1 - Double(ndc.y)) / 2 * size.height)
    }

    public static func f3(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }

    /// Right-handed, Metal depth range 0...1.
    static func perspective(fovy: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let ys = 1 / tan(fovy / 2), xs = ys / aspect, zs = far / (near - far)
        return simd_float4x4(columns: (SIMD4(xs, 0, 0, 0), SIMD4(0, ys, 0, 0), SIMD4(0, 0, zs, -1), SIMD4(0, 0, zs * near, 0)))
    }

    /// Depth runs from -range (behind the eye) to +range, so zooming in never clips the set.
    static func orthographic(halfHeight h: Float, aspect: Float, range: Float) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(1 / (h * aspect), 0, 0, 0), SIMD4(0, 1 / h, 0, 0),
                                SIMD4(0, 0, -0.5 / range, 0), SIMD4(0, 0, 0.5, 1)))
    }

    static func lookAt(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)
        return simd_float4x4(columns: (
            SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0), SIMD4(s.z, u.z, -f.z, 0),
            SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
    }
}
