import Foundation

/// data/color/noise.json "generic": every number here is ASSUMED (no measurements), see the file's notes.
public struct NoiseParameters: Codable, Sendable, Equatable {
    public var electronsPerUm2 = 1500.0        // full-well electrons per um² of sensor area at the native ISO (ASSUMED)
    public var referenceWidthPx = 1920.0       // noise is for a picture this many pixels wide (the delivery size), not the sensor's own pixels
    public var defaultDynamicRangeStops = 13.0 // used when the camera data has none (ASSUMED)
    public var defaultNativeIso = 800.0        // used when the camera data has none (ASSUMED)
    public init() {}
}

/// Native ISO list and where it came from, for cameras where the database is wrong or silent.
public struct NoiseOverride: Codable, Sendable, Equatable {
    public var nativeIso: [Double]
    public var source: String
}

/// Sensor noise relative to the recording's clip point. Physically: variance = read² + shot, in units of the clip level.
///  - the clip point is the log curve's code 1.0 (`clipLinear`, scene-linear where 18% grey = 0.18);
///  - read noise is the clip level divided by the dynamic range (SNR = 1 at the floor), at the native ISO;
///  - shot noise is Poisson on a full well of `fullWell` electrons at clip;
///  - above the native ISO of the branch in use (the highest native ISO not above the setting), the usable full well falls and the read
///    noise rises in proportion (one stop of dynamic range per stop of ISO, ASSUMED). Below it nothing changes (ASSUMED).
/// The picture the camera makes is c = k(EI) · photons, so in c units the clip level is constant and a stop of underexposure moves the signal a
/// stop closer to the read-noise floor. No fixed pattern, no colour-dependent gain, no spectral sensitivity (not modelled).
public struct NoiseModel: Sendable, Equatable {
    public var clipLinear: Double        // scene-linear value at code 1.0
    public var readRel: Double           // read noise sigma / clip, at this ISO
    public var fullWell: Double          // electrons at clip, usable at this ISO, per picture pixel
    public var isoBranch: Double         // native ISO in use
    public var dynamicRangeStops: Double
    public var assumed: [String]         // which inputs are ASSUMED rather than from the camera data

    /// Noise sigma in scene-linear units for a signal of `x` (negative counts as 0).
    public func sigma(_ x: Double) -> Double {
        let s = max(x, 0) / clipLinear
        return (readRel * readRel + s / fullWell).squareRoot() * clipLinear
    }

    /// Signal-to-noise ratio of a signal `x`.
    public func snr(_ x: Double) -> Double { x / max(sigma(x), 1e-30) }

    public static func make(_ p: NoiseParameters, clipLinear: Double, rangeStops: Double?, nativeIso: [Double]?, ei: Double, sensorWidthMm: Double) -> NoiseModel {
        var assumed: [String] = ["full well from sensor area x \(Int(p.electronsPerUm2)) e-/um²"]
        let dr = rangeStops ?? { assumed.append("dynamic range \(p.defaultDynamicRangeStops) stops"); return p.defaultDynamicRangeStops }()
        let natives = (nativeIso?.isEmpty == false ? nativeIso! : nil)?.sorted()
        if natives == nil { assumed.append("native ISO \(Int(p.defaultNativeIso))") }
        let list = natives ?? [p.defaultNativeIso]
        let branch = list.last { $0 <= ei } ?? list[0]
        let k = max(ei / branch, 1)
        let pitchUm = sensorWidthMm * 1000 / p.referenceWidthPx
        let well = max(pitchUm * pitchUm * p.electronsPerUm2, 1)
        return NoiseModel(clipLinear: clipLinear, readRel: exp2(-dr) * k, fullWell: well / k, isoBranch: branch, dynamicRangeStops: dr, assumed: assumed)
    }
}
