import SetLightCore
import SwiftUI

/// Neutral greys only; colour carries meaning.
enum Theme {
    static let viewportSurround = Color(white: 0.07)
    static let strip = Color(white: 0.11)
    static let assumed = Color.orange
    static let missing = Color.red
}

/// Number with a fixed number of decimals, locale aware.
func num(_ v: Double, _ digits: Int = 2) -> String {
    v.isFinite ? v.formatted(.number.precision(.fractionLength(digits))) : "∞"
}

func cctColor(_ kelvin: Double) -> Color {
    let c = Colorimetry.rgb(cctK: kelvin)
    let peak = max(c.x, c.y, c.z, 1e-6)
    return Color(.sRGBLinear, red: c.x / peak, green: c.y / peak, blue: c.z / peak)
}

extension PhotometryBasis {
    var label: String {
        switch self {
        case .datasheet: "DATASHEET"
        case .assumed: "ASSUMED"
        case .missing: "MISSING"
        }
    }
    var color: Color {
        switch self {
        case .datasheet: .secondary
        case .assumed: Theme.assumed
        case .missing: Theme.missing
        }
    }
    var explanation: String {
        switch self {
        case .datasheet(let p):
            let extras = [p.modifier ?? "no modifier",
                          p.cct.map { "\(num($0, 0)) K" } ?? "CCT not stated",
                          p.beamDeg.map { "beam \(num($0, 0))°" } ?? "beam not stated"]
            return "Datasheet row: \(num(p.lux, 0)) lx at \(num(p.distanceM)) m, \(extras.joined(separator: ", "))"
        case .assumed(let reason): return "Assumed: \(reason)"
        case .missing: return "No usable photometry. This light outputs nothing."
        }
    }
}

struct Badge: View {
    let basis: PhotometryBasis
    var body: some View {
        Text(basis.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(basis.color)
            .help(basis.explanation)
    }
}
