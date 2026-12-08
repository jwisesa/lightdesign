import Foundation

public enum Colorimetry {
    /// CCT -> linear Rec.709 RGB with luminance 1.
    /// Planckian approximation (Tanner Helland fit, 1000-40000 K) in sRGB, linearised, then normalised to Y = 1.
    public static func rgb(cctK: Double) -> SIMD3<Double> {
        let t = min(40000, max(1000, cctK)) / 100
        let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let b: Double = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307)
        func linear(_ v: Double) -> Double { Self.linear(min(255, max(0, v)) / 255) }
        let lin = SIMD3(linear(r), linear(g), linear(b))
        let y = 0.2126 * lin.x + 0.7152 * lin.y + 0.0722 * lin.z
        return lin / y
    }

    private static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    private static func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    /// ASSUMED, no per-colour photometry: the pure hue is the sRGB one, mixed in linear light with the white
    /// of `white` by saturation; output falls to the hue's Rec.709 luminance (blue far weaker than green).
    /// Returns the colour at luminance 1 and the output relative to white.
    public static func hsi(_ c: HSIColor, white: SIMD3<Double>) -> (rgb: SIMD3<Double>, output: Double) {
        let h = (c.hueDeg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        func channel(_ n: Double) -> Double {
            let k = (n + h).truncatingRemainder(dividingBy: 6)
            return linear(1 - max(0, min(k, 4 - k, 1)))
        }
        let pure = SIMD3(channel(5), channel(3), channel(1))
        let s = min(max(c.saturation, 0), 1)
        let mixed = white * (1 - s) + pure * s
        let y = max(luminance(mixed), 1e-6)
        return (mixed / y, y)
    }

    /// ASSUMED: +100 raises green by 30% against red and blue, -100 lowers it; luminance is kept.
    public static func tinted(_ rgb: SIMD3<Double>, gm: Double) -> SIMD3<Double> {
        let c = rgb * SIMD3(1, 1 + 0.3 * min(max(gm, -100), 100) / 100, 1)
        return c * (luminance(rgb) / max(luminance(c), 1e-6))
    }
}
