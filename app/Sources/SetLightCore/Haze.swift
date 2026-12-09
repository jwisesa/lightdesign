import Foundation
import simd

/// Homogeneous haze in the set, single scattering (PHASE4 E). Albedo 1, so scattering = extinction = σ. All ASSUMED.
public struct Haze: Codable, Equatable, Sendable {
    public var visibilityM: Double
    public init(visibilityM: Double) { self.visibilityM = visibilityM }

    public static let range = 1.0...10_000.0
    public static let g = 0.6          // Henyey–Greenstein, ASSUMED forward scattering
    public static let steps = 24
    public static let presets: [(name: String, visibilityM: Double)] = [("Light", 60), ("Medium", 25), ("Heavy", 10), ("Fog", 4)]

    /// Koschmieder, 2% contrast threshold.
    public var sigma: Double { 3.912 / visibilityM }
    public func transmittance(_ distanceM: Double) -> Double { exp(-sigma * distanceM) }
    /// Light lost over a distance, in stops (negative).
    public func stops(_ distanceM: Double) -> Double { -sigma * distanceM / log(2.0) }

    public var planLine: String { String(format: "Haze: visibility %g m (ASSUMED density), light attenuation included", visibilityM) }

    /// What outdoor haze sees all round, cd/m² per channel: mean of sky and sunlit ground luminance. ASSUMED isotropic.
    public static func outdoorAmbient(_ o: Outdoor, floorAlbedo: Double) -> SIMD3<Double> {
        let sky = Colorimetry.rgb(cctK: o.cctSky ?? Outdoor.skyCct) * o.skyLux
        let sun = Colorimetry.rgb(cctK: o.cctSun ?? Outdoor.sunCct) * (o.sunLux * sin(o.sunElevationDeg * .pi / 180))
        return (sky + floorAlbedo * (sun + sky)) / (2 * .pi)
    }
}
