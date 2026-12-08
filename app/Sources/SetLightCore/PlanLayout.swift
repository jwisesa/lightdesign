import CoreGraphics
import Foundation
import simd

/// The overhead plan as plain vectors, in page points with the origin top-left. Top of the page is -Z.
public struct PlanLayout: Sendable {
    public enum Style: Sendable { case wall, thin, aim, light, subject }
    public struct Line: Sendable { public var points: [CGPoint]; public var style: Style }
    public struct Label: Sendable { public var text: String; public var at: CGPoint }

    public var size: CGSize
    public var pointsPerMetre: Double
    public var lines: [Line] = []
    public var labels: [Label] = []
    public var scaleBarM = 1.0

    /// A4 landscape.
    public init(_ doc: SceneDocument, _ c: Catalog, size: CGSize = CGSize(width: 842, height: 595)) {
        self.size = size
        let lights = doc.visibleLights
        var lo = SIMD2(-doc.room.width / 2, -doc.room.depth / 2), hi = -lo
        for p in lights.map(\.position) + [doc.camera.position, doc.character.position] {
            lo = simd_min(lo, SIMD2(p.x, p.z))
            hi = simd_max(hi, SIMD2(p.x, p.z))
        }
        let margin = 70.0, span = hi - lo
        let scale = min((size.width - 2 * margin) / span.x, (size.height - 2 * margin) / span.y)
        pointsPerMetre = scale
        let offset = SIMD2(size.width - span.x * scale, size.height - span.y * scale) / 2
        func at(_ x: Double, _ z: Double) -> CGPoint {
            CGPoint(x: offset.x + (x - lo.x) * scale, y: offset.y + (z - lo.y) * scale)
        }
        func ring(_ x: Double, _ z: Double, _ r: Double) -> [CGPoint] {
            let c = at(x, z)
            return (0...24).map { CGPoint(x: c.x + r * cos(Double($0) / 12 * .pi), y: c.y + r * sin(Double($0) / 12 * .pi)) }
        }
        func metres(_ v: Double) -> String { String(format: "%.2f m", v) }

        let w = doc.room.width / 2, d = doc.room.depth / 2
        if !doc.isHidden(.room) {
            lines.append(Line(points: [at(-w, -d), at(w, -d), at(w, d), at(-w, d), at(-w, -d)], style: .wall))
            labels.append(Label(text: metres(doc.room.width), at: CGPoint(x: at(0, -d).x - 18, y: at(0, -d).y - 16)))
            labels.append(Label(text: metres(doc.room.depth), at: CGPoint(x: at(-w, 0).x - 46, y: at(-w, 0).y - 6)))
        }

        if !doc.isHidden(.character) {
            let p = doc.character.position
            lines.append(Line(points: ring(p.x, p.z, 8), style: .subject))
            labels.append(Label(text: doc.name(of: .character), at: CGPoint(x: at(p.x, p.z).x + 11, y: at(p.x, p.z).y - 6)))
        }

        for l in lights {
            let p = l.position, f = ViewMath.forward(yawDeg: l.yawDeg, tiltDeg: 0)
            lines.append(Line(points: ring(p.x, p.z, 6), style: .light))
            lines.append(Line(points: [at(p.x, p.z), at(p.x + f.x * 0.8, p.z + f.z * 0.8)], style: .aim))
            let status = switch c.fixtures.first(where: { $0.id == l.fixtureId }).map({ Photometry.resolve($0, l).basis }) ?? .missing {
            case .datasheet: "DATASHEET"
            case .assumed: "ASSUMED"
            case .missing: "MISSING"
            }
            labels.append(Label(text: "\(l.name) · h \(metres(p.y)) · \(status)", at: CGPoint(x: at(p.x, p.z).x + 9, y: at(p.x, p.z).y - 6)))
        }

        if !doc.isHidden(.camera) {
            let rig = doc.camera, p = rig.position
            let half = Optics.horizontalFOVDeg(focalMm: rig.focalMm, sensorWidthMm: c.imageSensor(rig).widthMm) / 2
            let reach = max(rig.focusM, 0.5)
            let edges = [-half, half].map { a -> CGPoint in
                let f = ViewMath.forward(yawDeg: rig.yawDeg + a, tiltDeg: 0), r = reach / cos(a * .pi / 180)
                return at(p.x + f.x * r, p.z + f.z * r)
            }
            lines.append(Line(points: [edges[0], at(p.x, p.z), edges[1]], style: .thin))
            lines.append(Line(points: ring(p.x, p.z, 5), style: .wall))
            labels.append(Label(text: "\(doc.name(of: .camera)) · h \(metres(p.y)) · \(Int(rig.focalMm.rounded())) mm · \(Int((2 * half).rounded()))°",
                                at: CGPoint(x: at(p.x, p.z).x + 9, y: at(p.x, p.z).y + 4)))
        }

        let y = size.height - 28
        let bar = [CGPoint(x: 30, y: y), CGPoint(x: 30 + scaleBarM * scale, y: y)]
        lines.append(Line(points: bar, style: .wall))
        for end in bar { lines.append(Line(points: [CGPoint(x: end.x, y: y - 4), CGPoint(x: end.x, y: y + 4)], style: .wall)) }
        labels.append(Label(text: metres(scaleBarM), at: CGPoint(x: bar[1].x + 6, y: y - 6)))
    }
}
