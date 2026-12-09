import Foundation

public enum Exposure {
    /// C in N² = E·t·S / C. Flat-diffuser constant, assumed.
    static let calibration = 250.0

    public static func shutterSeconds(angleDeg: Double, fps: Double) -> Double {
        angleDeg / 360 / fps
    }

    /// Third-stop T-stop markings and ISO settings offered by the camera controls.
    public static let tStops = [0.95, 1, 1.1, 1.2, 1.4, 1.6, 1.8, 2, 2.2, 2.5, 2.8, 3.2, 3.5, 4, 4.5, 5, 5.6, 6.3, 7.1, 8, 9, 10, 11, 13, 14, 16, 18, 20, 22]
    public static let isos: [Double] = [100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10_000, 12_800, 16_000, 20_000, 25_600]

    /// The setting nearest in stops.
    public static func nearest(_ v: Double, in list: [Double]) -> Double {
        list.min { abs(log2($0 / v)) < abs(log2($1 / v)) } ?? v
    }

    /// ISO that puts an 18% grey, lit by `lux`, at middle grey (linear 0.18, before the tone curve).
    public static func middleGreyISO(lux: Double, tStop: Double, shutterS: Double) -> Double {
        calibration * tStop * tStop / (lux * shutterS)
    }

    /// k = π·t·S / (C·T²): scene luminance (cd/m²) to linear output.
    public static func scale(tStop: Double, shutterS: Double, iso: Double) -> Double {
        .pi * shutterS * iso / (calibration * tStop * tStop)
    }

    /// N = sqrt(E·t·S / C)
    public static func incidentTStop(lux: Double, shutterS: Double, iso: Double) -> Double {
        (lux * shutterS * iso / calibration).squareRoot()
    }

    /// Lighting ratio (key + fill) : fill. nil when there is no key or no fill to compare.
    public static func keyFillRatio(total: Double, key: Double) -> Double? {
        let fill = total - key
        guard key > 0, fill > total * 1e-3 else { return nil }
        return total / fill
    }
}
