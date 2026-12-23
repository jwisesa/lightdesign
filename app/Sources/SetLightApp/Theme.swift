import AppKit
import SetLightCore
import SwiftUI

/// Road case: warm-neutral blacks and tape white. Amber is ASSUMED and red is MISSING, nothing else.
enum Theme {
    // surfaces (dark appearance is already forced)
    static let viewportSurround = Color(white: 0.043)                 // neutral, never tinted
    static let ground = Color(red: 0.071, green: 0.071, blue: 0.067)
    static let panel = Color(red: 0.098, green: 0.098, blue: 0.094)
    static let edge = Color(red: 0.173, green: 0.173, blue: 0.161)
    static let pocket = Color(white: 0.047)
    static let strip = panel
    // tape
    static let tape = Color(red: 0.922, green: 0.906, blue: 0.863)
    static let tapeInk = Color(red: 0.102, green: 0.102, blue: 0.094)
    // meaning
    static let assumed = Color(red: 0.949, green: 0.647, blue: 0.086)
    static let missing = Color(red: 1.0, green: 0.325, blue: 0.251)
    // light identity: spike tape. Never amber or red.
    static let spikes: [Color] = [
        Color(red: 0.239, green: 0.545, blue: 1.0),    // blue
        Color(red: 1.0, green: 0.310, blue: 0.604),    // pink
        Color(red: 0.247, green: 0.769, blue: 0.478),  // green
        Color(red: 0.702, green: 0.549, blue: 1.0),    // violet
        Color(red: 0.161, green: 0.788, blue: 0.839),  // cyan
    ]
    /// Stable across launches and saves (UUID bytes, not hashValue). Two lights may share a colour.
    static func spike(_ id: UUID) -> Color { spikes[Int(id.uuid.0) % spikes.count] }

    // type: labels only, never values, buttons or field text
    static func label(_ size: CGFloat = 12) -> Font {
        NSFont(name: "DINCondensed-Bold", size: size) != nil
            ? .custom("DINCondensed-Bold", size: size)
            : .system(size: size - 1, weight: .bold).width(.condensed)
    }
    static let labelTracking: CGFloat = 0.9
}

/// A strip of tape with a torn right end.
private struct TapeShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        p.addLines([CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: w - 3, y: 0.3 * h), CGPoint(x: w, y: 0.55 * h),
                    CGPoint(x: w - 2, y: h), CGPoint(x: 0, y: h), CGPoint(x: 2, y: 0.6 * h)])
        p.closeSubpath()
        return p
    }
}

struct TapeLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased())
            .font(Theme.label(12))
            .tracking(Theme.labelTracking)
            .foregroundStyle(Theme.tapeInk)
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
            .background(TapeShape().fill(Theme.tape).shadow(color: .black.opacity(0.35), radius: 0, y: 1))
            .rotationEffect(.degrees(-0.6))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A form or list section headed by a tape label. A `folds` section closes on its header and stays closed.
struct TapeSection<Content: View>: View {
    let title: String
    let folds: Bool
    @ViewBuilder let content: Content
    @AppStorage private var closed: Bool
    init(_ title: String, folds: Bool = false, startsClosed: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.folds = folds
        self.content = content()
        _closed = AppStorage(wrappedValue: startsClosed, "fold.\(title)")
    }
    var body: some View {
        Section {
            if !(folds && closed) { content }
        } header: {
            if folds {
                FoldHeader(title: title, closed: $closed)
            } else {
                TapeLabel(title)
            }
        }
    }
}

/// Tape label with a chevron: click to fold.
struct FoldHeader: View {
    let title: String
    @Binding var closed: Bool
    var count: Int?
    var add: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Button { closed.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.caption.bold()).rotationEffect(.degrees(closed ? 0 : 90)).foregroundStyle(.secondary).frame(width: 12)
                    TapeLabel(title)
                    if let count { Text("\(count)").font(Theme.label(12)).foregroundStyle(.secondary).monospacedDigit() }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(closed ? "Collapsed" : "Expanded")
            if let add {
                Button(action: add) { Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Add from the library").accessibilityLabel("Add to \(title)")
            }
        }
    }
}

/// The T mark that identifies a light everywhere.
struct SpikeMark: View {
    let color: Color
    var size: CGFloat = 14
    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().frame(width: size, height: size * 0.28)
            Rectangle().frame(width: size * 0.28, height: size * 0.86)
        }
        .foregroundStyle(color)
        .offset(y: size * 0.14)
        .frame(width: size, height: size, alignment: .top)
        .accessibilityHidden(true)
    }
}

/// A cut-out in the foam insert, holding a fixture thumbnail.
struct FoamPocket<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content
            .padding(2)
            .background(Theme.pocket.shadow(.inner(color: .black.opacity(0.9), radius: 2.5, y: 1.5)),
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
    }
}

/// The fixture's datasheet CCT range. Nothing unless both ends are stated.
struct CCTRangeBar: View {
    let range: [Double?]?
    var body: some View {
        let ends = range ?? []
        if let low = ends.first.flatMap({ $0 }), ends.count > 1, let high = ends[1] {
            LinearGradient(colors: (0..<5).map { cctColor(low + (high - low) * Double($0) / 4) },
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 3)
                .clipShape(.rect(cornerRadius: 1.5))
                .help("\(num(low, 0)) to \(num(high, 0)) K, datasheet")
        }
    }
}

struct ReadoutKey: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(Theme.label(11)).tracking(0.9).foregroundStyle(Color(white: 0.52))
    }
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
    @AppStorage("showSources") private var showSources = false
    var body: some View {
        if showSources || basis.label == "MISSING" { text }
    }
    private var text: some View {
        Text(basis.label)
            .font(Theme.label(12))
            .tracking(0.8)
            .foregroundStyle(basis.color)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.12), value: basis.label)   // opacity only: safe with Reduce Motion
            .help(basis.explanation)
    }
}
