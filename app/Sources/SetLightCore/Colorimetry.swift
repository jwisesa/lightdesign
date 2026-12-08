import Foundation

public enum Colorimetry {
    /// CCT -> linear Rec.709 RGB with luminance 1.
    /// Planckian approximation (Tanner Helland fit, 1000-40000 K) in sRGB, linearised, then normalised to Y = 1.
    public static func rgb(cctK: Double) -> SIMD3<Double> {
        let t = min(40000, max(1000, cctK)) / 100
        let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let b: Double = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307)
        func linear(_ v: Double) -> Double {
            let c = min(255, max(0, v)) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let lin = SIMD3(linear(r), linear(g), linear(b))
        let y = 0.2126 * lin.x + 0.7152 * lin.y + 0.0722 * lin.z
        return lin / y
    }
}
