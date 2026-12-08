import Foundation
import simd

public enum Photometry {
    /// Assumed CCT when neither the light nor the fixture gives one.
    static let defaultCct = 5600.0
    /// Assumed panel size when the fixture gives no usable size.
    static let defaultPanelM: Float = 0.3
    /// Modifiers whose datasheet points are used for candela (lowercased; nil counts as "none").
    static let usableModifiers: Set<String> = ["", "none", "bare", "reflector"]

    /// Assumed overcast sky seen through a window, cd/m²: E = πL is about 9,400 lx horizontal.
    public static let skyLuminance = 3000.0
    static let skyCct = 6500.0   // assumed

    /// One panel per window, I0 = L·A. Basis: assumed overcast sky luminance.
    static func windowLights(_ s: SceneDocument) -> [RenderLight] {
        guard let L = s.room.skyLuminance, L > 0, !s.isHidden(.room) else { return [] }
        let c = Colorimetry.rgb(cctK: skyCct)
        return s.room.panes.enumerated().map { i, w in
            let at = s.room.centre(of: w)
            // a stable id per window slot
            return RenderLight(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))!, kind: .panel,
                               position: ViewMath.f3(at.position + at.inward * 0.01), direction: ViewMath.f3(at.inward),
                               candela: Float(L * w.widthM * w.heightM), beamDeg: 110, rgb: SIMD3(Float(c.x), Float(c.y), Float(c.z)),
                               panelSizeM: SIMD2(Float(w.widthM), Float(w.heightM)), castsShadows: true)
        }
    }

    static func beamDefault(_ kind: FixtureKind) -> Double { kind == .panel ? 110 : 40 }

    /// The light's CCT, else 5600 K clamped to the fixture's range.
    static func cct(_ l: LightInstance, _ f: FixtureSpec?) -> Double {
        if let k = l.cctK { return k }
        let range = (f?.cct ?? []).compactMap { $0 }
        guard let lo = range.min(), let hi = range.max() else { return defaultCct }
        return min(hi, max(lo, defaultCct))
    }

    /// Candela = lux·d² from the usable point with the closest CCT. Never invents photometry.
    public static func resolve(_ f: FixtureSpec, _ l: LightInstance) -> (candela: Double, beamDeg: Double, basis: PhotometryBasis) {
        let kind = FixtureKind(kindString: f.kind)
        let beamFallback = beamDefault(kind)
        let want = cct(l, f)
        let usable = (f.photometry ?? []).filter {
            usableModifiers.contains(($0.modifier ?? "").lowercased()) && $0.lux > 0 && $0.distanceM > 0
        }
        func gap(_ p: PhotometryPoint) -> Double { p.cct.map { abs($0 - want) } ?? .infinity }
        guard let p = usable.min(by: { gap($0) < gap($1) }) else {
            if let o = l.candelaOverride { return (o, l.beamDegOverride ?? beamFallback, .assumed("user-entered candela")) }
            return (0, l.beamDegOverride ?? beamFallback, .missing)
        }
        let candela = l.candelaOverride ?? p.lux * p.distanceM * p.distanceM
        let beam = l.beamDegOverride ?? p.beamDeg ?? beamFallback
        let basis: PhotometryBasis
        if l.candelaOverride != nil {
            basis = .assumed("user-entered candela")
        } else if l.beamDegOverride == nil && p.beamDeg == nil {
            basis = .assumed("beam angle not in datasheet")
        } else {
            basis = .datasheet(p)
        }
        return (candela, beam, basis)
    }

    public static func renderLights(_ s: SceneDocument, _ c: Catalog) -> [RenderLight] {
        s.visibleLights.map { l -> RenderLight in
            let f = c.fixtures.first { $0.id == l.fixtureId }
            let kind = FixtureKind(kindString: f?.kind ?? "")
            let r: (candela: Double, beamDeg: Double, basis: PhotometryBasis) = f.map { resolve($0, l) }
                ?? (l.candelaOverride ?? 0, l.beamDegOverride ?? beamDefault(kind), .missing)
            let rgb = Colorimetry.rgb(cctK: cct(l, f))
            let dir = ViewMath.forward(yawDeg: l.yawDeg, tiltDeg: l.tiltDeg)
            return RenderLight(
                id: l.id, kind: kind,
                position: ViewMath.f3(l.position), direction: ViewMath.f3(dir),
                candela: Float(r.candela * min(1, max(0, l.dimmer))), beamDeg: Float(r.beamDeg),
                rgb: SIMD3(Float(rgb.x), Float(rgb.y), Float(rgb.z)),
                panelSizeM: panelSize(f, kind), castsShadows: l.castsShadows)
        } + windowLights(s)   // after the lights, so they take shadow slots last
    }

    static func panelSize(_ f: FixtureSpec?, _ kind: FixtureKind) -> SIMD2<Float> {
        guard kind == .panel else { return SIMD2(0, 0) }
        guard let dims = f?.sizeMm, dims.count >= 2, let w = dims[0], let h = dims[1], w > 0, h > 0 else {
            return SIMD2(defaultPanelM, defaultPanelM)
        }
        return SIMD2(Float(w / 1000), Float(h / 1000))
    }

    /// Illuminance (lux) from each light at a point with a surface normal. No occlusion.
    /// Spot: Gaussian beam profile, zero beyond 1.5·beam. Panel: Lambertian cos falloff.
    public static func illuminance(at point: SIMD3<Double>, normal: SIMD3<Double>, _ s: SceneDocument, _ c: Catalog) -> [(UUID, Double)] {
        let n = simd_normalize(normal)
        return renderLights(s, c).map { (rl) -> (UUID, Double) in
            let lp = SIMD3<Double>(Double(rl.position.x), Double(rl.position.y), Double(rl.position.z))
            let v = point - lp
            let d = simd_length(v)
            guard d > 1e-9, rl.candela > 0 else { return (rl.id, 0) }
            let fromLight = v / d
            let cosAxis = simd_dot(SIMD3<Double>(Double(rl.direction.x), Double(rl.direction.y), Double(rl.direction.z)), fromLight)
            let profile: Double
            switch rl.kind {
            case .spot:
                let beam = max(Double(rl.beamDeg), 1e-6)
                let theta = acos(min(1, max(-1, cosAxis))) * 180 / .pi
                profile = theta > 1.5 * beam ? 0 : exp(-log(2.0) * pow(theta / (beam / 2), 2))
            case .panel:
                profile = max(0, cosAxis)
            }
            let cosSurface = max(0, simd_dot(n, -fromLight))
            return (rl.id, Double(rl.candela) * profile * cosSurface / (d * d))
        }
    }
}
