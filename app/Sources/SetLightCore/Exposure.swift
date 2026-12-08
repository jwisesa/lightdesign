import Foundation

public enum Exposure {
    /// C in N² = E·t·S / C. Flat-diffuser constant, assumed.
    static let calibration = 250.0

    public static func shutterSeconds(angleDeg: Double, fps: Double) -> Double {
        angleDeg / 360 / fps
    }

    /// k = π·t·S / (C·T²): scene luminance (cd/m²) to linear output.
    public static func scale(tStop: Double, shutterS: Double, iso: Double) -> Double {
        .pi * shutterS * iso / (calibration * tStop * tStop)
    }

    /// N = sqrt(E·t·S / C)
    public static func incidentTStop(lux: Double, shutterS: Double, iso: Double) -> Double {
        (lux * shutterS * iso / calibration).squareRoot()
    }
}
