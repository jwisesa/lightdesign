import Foundation
import ImageIO
import simd

/// A rectangular room and the camera that took one photo of it, from six clicked points.
/// The picture is taken as uncropped (principal point in the middle) with no lens distortion.
public struct PhotoMatch: Sendable {
    /// What to click, in order. "Far wall" is the wall facing the camera.
    public static let prompts = [
        "Far wall: bottom-left corner (on the floor)",
        "Far wall: bottom-right corner (on the floor)",
        "Far wall: top-right corner (at the ceiling)",
        "Far wall: top-left corner (at the ceiling)",
        "Left wall: another point where it meets the floor, nearer the camera",
        "Right wall: another point where it meets the floor, nearer the camera",
    ]
    public var width, depth, height: Double            // metres
    public var position: SIMD3<Double>                 // room coordinates, floor centre origin
    public var yawDeg, pitchDeg, rollDeg: Double
    public var focalPx: Double

    public var room: Room { Room(width: width, depth: depth, height: height, hasCeiling: true) }

    /// The focal length that frames the same picture on a sensor, fitted inside it.
    public func focalMm(image: CGSize, sensorWidthMm: Double, sensorHeightMm: Double) -> Double {
        let wide = image.width / image.height >= sensorWidthMm / sensorHeightMm
        return focalPx * (wide ? sensorWidthMm / image.width : sensorHeightMm / image.height)
    }

    /// 35 mm equivalent focal length in pixels (matched on the diagonal).
    public static func focalPx(equivalentMm: Double, image: CGSize) -> Double {
        equivalentMm * hypot(image.width, image.height) / hypot(36, 24)
    }

    /// The lens the photo itself records, if it does.
    public static func equivalentMm(_ url: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let mm = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.doubleValue, mm > 0 else { return nil }
        return mm
    }

    /// `points` in image pixels (origin top left), in the order of `prompts`; `height` is floor to ceiling.
    /// nil when the points cannot be a room seen this way.
    public static func solve(points: [CGPoint], image: CGSize, focalPx f: Double, height: Double) -> PhotoMatch? {
        guard points.count == prompts.count, f > 0, height > 0 else { return nil }
        let p = points.map { SIMD3(Double($0.x - image.width / 2), Double($0.y - image.height / 2), 1) }
        let rays = p.map { SIMD3($0.x / f, $0.y / f, 1) }   // camera space: x right, y down, z forward
        // vanishing points as homogeneous crosses, so parallel lines need no special case
        func direction(_ v: SIMD3<Double>) -> SIMD3<Double>? {
            let d = SIMD3(v.x / f, v.y / f, v.z), n = simd_length(d)
            return n > 1e-9 ? d / n : nil
        }
        guard var up = direction(simd_cross(simd_cross(p[0], p[3]), simd_cross(p[1], p[2]))),
              var ahead = direction(simd_cross(simd_cross(p[0], p[4]), simd_cross(p[1], p[5]))) else { return nil }
        if up.y > 0 { up = -up }
        if ahead.z < 0 { ahead = -ahead }
        let level = ahead - up * simd_dot(ahead, up)
        guard simd_length(level) > 0.3 else { return nil }
        ahead = simd_normalize(level)
        let right = simd_cross(ahead, up)
        // the far wall on the plane ahead · X = 1, then scaled by the known height
        let hit = rays.prefix(4).map { ray -> SIMD3<Double>? in
            let k = simd_dot(ahead, ray)
            return k > 1e-6 ? ray / k : nil
        }.compactMap { $0 }
        guard hit.count == 4 else { return nil }
        let (a, b, c, d) = (hit[0], hit[1], hit[2], hit[3])
        let tall = (simd_dot(up, d - a) + simd_dot(up, c - b)) / 2
        let wide = (simd_dot(right, b - a) + simd_dot(right, c - d)) / 2
        guard tall > 1e-6, wide > 1e-6 else { return nil }
        let k = height / tall
        let eye = -(simd_dot(up, a) + simd_dot(up, b)) / 2 * k          // camera above the floor
        let across = -simd_dot(right, a + b + c + d) / 4 * k            // camera right of the wall's middle
        let away = k                                                     // camera to the far wall
        guard eye > 0, eye < height * 1.5 else { return nil }
        let depth = away + 1                                             // ASSUMED: 1 m of room behind the camera
        // camera axes in room coordinates (x right, y up, z toward the camera side)
        func world(_ v: SIMD3<Double>) -> SIMD3<Double> { SIMD3(simd_dot(v, right), simd_dot(v, up), -simd_dot(v, ahead)) }
        let forward = world(SIMD3(0, 0, 1)), side = world(SIMD3(1, 0, 0))
        let yaw = atan2(forward.x, -forward.z), pitch = asin(min(max(forward.y, -1), 1))
        // roll about the view axis, against the unrolled right and up of this yaw and pitch
        let right0 = SIMD3(cos(yaw), 0, sin(yaw)), up0 = simd_cross(right0, ViewMath.forward(yawDeg: yaw * 180 / .pi, tiltDeg: pitch * 180 / .pi))
        let roll = atan2(simd_dot(side, up0), simd_dot(side, right0))
        return PhotoMatch(width: wide * k, depth: depth, height: height, position: SIMD3(across, eye, -depth / 2 + away),
                          yawDeg: yaw * 180 / .pi, pitchDeg: pitch * 180 / .pi, rollDeg: roll * 180 / .pi, focalPx: f)
    }
}
