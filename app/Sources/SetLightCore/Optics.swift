import Foundation

public enum Optics {
    /// hFOV = 2·atan(squeeze·sensorWidth / 2f)
    public static func horizontalFOVDeg(focalMm: Double, sensorWidthMm: Double, squeeze: Double = 1) -> Double {
        2 * atan(squeeze * sensorWidthMm / (2 * focalMm)) * 180 / .pi
    }

    /// Falloff for the picture's x and y in -1...1: light × 1/(1+t)² (cos⁴) or × 2^(stops·t), t = kx·x² + ky·y².
    /// `picture` is the desqueezed sensor.
    public static func vignette(focalMm: Double, picture: SensorMode, cornerStops: Double?) -> (kx: Double, ky: Double, stops: Double?) {
        let w = picture.widthMm / 2, h = picture.heightMm / 2
        if let stops = cornerStops { return (w * w / (w * w + h * h), h * h / (w * w + h * h), stops) }
        return (pow(w / focalMm, 2), pow(h / focalMm, 2), nil)
    }

    /// Thin-lens hyperfocal DOF. Far is infinite when the hyperfocal distance is at or inside the focus distance.
    public static func dof(focalMm: Double, fStop: Double, focusM: Double, cocMm: Double) -> (nearM: Double, farM: Double) {
        guard fStop > 0, cocMm > 0, focalMm > 0, focusM > 0 else { return (focusM, focusM) }   // degenerate input: no depth of field
        let f = focalMm, s = focusM * 1000
        let h = f * f / (fStop * cocMm) + f          // hyperfocal, mm
        let near = s * (h - f) / (h + s - 2 * f)
        let far = h > s ? s * (h - f) / (h - s) : Double.infinity
        return (near / 1000, far / 1000)
    }

    /// Blur circle diameter on the sensor, converted to image pixels. Uses tStop as the f-stop (assumed).
    public static func cocPixels(depthM: Double, camera: CameraRig, sensor: SensorMode, imageWidthPx: Int) -> Double {
        let f = camera.focalMm, s = camera.focusM * 1000, d = depthM * 1000, n = camera.tStop
        guard d > 0, s > f, n > 0 else { return 0 }   // degenerate input: treated as sharp
        let cocMm = f * f * abs(d - s) / (n * d * (s - f))
        return cocMm / sensor.widthMm * Double(imageWidthPx)
    }
}
