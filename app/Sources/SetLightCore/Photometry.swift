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

    static func windowId(_ i: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))! }

    /// One panel per window, I0 = L·A. Basis: assumed overcast sky luminance.
    static func windowLights(_ s: SceneDocument) -> [RenderLight] {
        guard let L = s.room.skyLuminance, L > 0, !s.isHidden(.room) else { return [] }
        let c = Colorimetry.rgb(cctK: s.room.daylight?.cctSky ?? skyCct)
        return s.room.panes.enumerated().map { i, w in
            let at = s.room.centre(of: w)
            // a stable id per window slot
            return RenderLight(id: windowId(i), kind: .panel,
                               position: ViewMath.f3(at.position + at.inward * 0.01), direction: ViewMath.f3(at.inward),
                               candela: Float(L * w.widthM * w.heightM), beamDeg: 110, rgb: SIMD3(Float(c.x), Float(c.y), Float(c.z)),
                               panelSizeM: SIMD2(Float(w.widthM), Float(w.heightM)), castsShadows: true)
        }
    }

    /// A translight that lights the set: one panel, I0 = mean luminance x area. Basis: ASSUMED Lambertian emitter.
    static func backdropLights(_ s: SceneDocument) -> [RenderLight] {
        s.visibleProps.compactMap { p in
            guard let b = p.backdrop, b.lightsSet == true, let nits = b.whiteNits, nits > 0,
                  let image = Backdrop.path(p.asset).flatMap(BackdropImage.cached) else { return nil }
            let y = simd_dot(image.mean, SIMD3(0.2126, 0.7152, 0.0722))
            guard y > 0 else { return nil }
            let a = p.yawDeg * .pi / 180, n = SIMD3(sin(a), 0, cos(a))
            return RenderLight(id: p.id, kind: .panel,
                               position: ViewMath.f3(p.position + SIMD3(0, b.bottomM + b.heightM / 2, 0) + n * 0.02), direction: ViewMath.f3(n),
                               candela: Float(nits * y * b.widthM * b.heightM), beamDeg: 110, rgb: ViewMath.f3(image.mean / y),
                               panelSizeM: SIMD2(Float(b.widthM), Float(b.heightM)), castsShadows: true)
        }
    }

    /// How far back the sun's shadow camera stands, and the ground radius its map covers.
    public static let sunStandOffM: Float = 40
    public static func sunShadowRadius(_ r: Room) -> Float { Float(min(12, max(2, simd_length(r.boundsSize) / 2))) }

    static func sunLights(_ s: SceneDocument) -> [RenderLight] {
        // indoors only a computed sun shines, and only through the apertures
        guard let o = s.room.outdoor ?? s.room.daylight, o.sunLux > 0 else { return [] }
        let gated = s.room.outdoor == nil && !s.isHidden(.room)
        let c = Colorimetry.rgb(cctK: o.cctSun ?? Outdoor.sunCct), to = ViewMath.f3(o.toSun), mid = s.room.boundsCentre
        var sun = RenderLight(id: UUID(uuidString: "00000000-0000-0000-0001-000000000000")!, kind: .spot,
                              position: SIMD3(Float(mid.x), 1, Float(mid.y)) + to * sunStandOffM, direction: -to, candela: Float(o.sunLux),
                              // beam only sizes the shadow camera
                              beamDeg: atan(sunShadowRadius(s.room) / sunStandOffM) * 180 / .pi / 1.5,
                              rgb: SIMD3(Float(c.x), Float(c.y), Float(c.z)), panelSizeM: gated ? SIMD2(1, Float(s.room.apertures.count)) : .zero, castsShadows: true)
        sun.directional = true
        return [sun]
    }

    /// ASSUMED: what a snoot leaves of the beam; no maker figure in the data.
    static let snootDeg = 20.0
    static func beamDefault(_ kind: FixtureKind) -> Double { kind == .panel ? 110 : 40 }

    /// What a CCT control accepts for this fixture; an unknown end is 1000 or 20000 K.
    public static func cctRange(_ f: FixtureSpec?) -> ClosedRange<Double> {
        let ends = f?.cct ?? []
        let lower = ends.first.flatMap { $0 } ?? 1000
        return lower...max((ends.count > 1 ? ends[1] : nil) ?? 20_000, lower)
    }

    /// The light's CCT, else 5600 K clamped to the fixture's range.
    public static func cct(_ l: LightInstance, _ f: FixtureSpec?) -> Double {
        if let k = l.cctK { return k }
        let range = (f?.cct ?? []).compactMap { $0 }
        guard let lo = range.min(), let hi = range.max() else { return defaultCct }
        return min(hi, max(lo, defaultCct))
    }

    /// Everything about a light once its fixture, modifiers and gels are applied.
    public struct Resolved: Sendable {
        public var candela, beamDeg: Double
        public var basis: PhotometryBasis
        public var steps: [String] = []          // what the modifiers did, for hover help
        public var kind: FixtureKind
        public var panelSizeM: SIMD2<Float>
        public var exponent = 0.0                // cos^n from a grid; 0 = the kind's own profile
        public var cctK: Double
        public var rgb = SIMD3<Double>(repeating: 1)   // linear, luminance 1
        public var hsi: HSIColor?; public var tintGM: Double?   // as applied: nil when the fixture does not offer it
        public var row: String?                  // which datasheet row the candela starts from
    }

    /// The datasheet rows of the fixture as it comes: the bare or reflector rows, else the rows of the one label
    /// that best matches its default configuration (`defaultRank`). Rows are never made up or converted.
    static func baseRows(_ f: FixtureSpec) -> [PhotometryPoint] {
        let rows = (f.photometry ?? []).filter { $0.lux > 0 && $0.distanceM > 0 }
        let plain = rows.filter { usableModifiers.contains(($0.modifier ?? "").lowercased()) }
        if !plain.isEmpty { return plain }
        guard let best = rows.map({ $0.modifier ?? "" }).min(by: { defaultRank($0) < defaultRank($1) }) else { return [] }
        return rows.filter { $0.modifier == best }
    }

    /// Lower is closer to the default: no boost mode; then (0) open or unstated native optic, (1) standard diffusion,
    /// (2) the flood end of a lens, (3) a supplied reflector or hard face, (4) any other accessory; then the widest.
    // ponytail: read from the row labels; a "default" flag in the fixture data if a label ever misleads
    static func defaultRank(_ label: String) -> (Int, Int, Int) {
        let l = label.lowercased()
        func has(_ words: String...) -> Bool { words.contains { l.contains($0) } }
        let boost = has("boost", "hiout", "max lux") ? 1 : 0
        let width = l.firstMatch(of: /(\d+)\s*(?:deg|°)/).flatMap { Int($0.1) } ?? 0
        let tier: Int
        if l == "soft" || l == "hard" || has("bare", "naked", "no modifier", "no diffus", "open face", "native", "unspecified", "not stated",
                                           "none stated", "daylight", "tungsten", "light body", "lower bound") { tier = 0 }
        else if has("standard diffus", "soft light") || l == "diffuser" || l == "dome" || l == "with diffuser" { tier = 1 }
        else if has("flood", "wide") || l.hasPrefix("fresnel ") { tier = 2 }
        else if has("reflector", "hard light", "medium") { tier = 3 }
        else { tier = 4 }
        return (boost, tier, -width)
    }

    /// Candela = lux·d² from the usable point with the closest CCT. Never invents photometry.
    /// A datasheet row measured with a modifier wins; anything derived is ASSUMED and listed in `steps`.
    public static func resolve(_ f: FixtureSpec, _ l: LightInstance, _ modifiers: [Modifier] = []) -> Resolved {
        var kind = FixtureKind(kindString: f.kind)
        var size = panelSize(f, kind)
        let source = cct(l, f)
        let chain = (l.modifierIds ?? []).compactMap { id in modifiers.first { $0.id == id } }
        let gels = (l.gelIds ?? []).compactMap { id in modifiers.first { $0.id == id && $0.type == "gel" } }
        func gap(_ p: PhotometryPoint) -> Double { p.cct.map { abs($0 - source) } ?? .infinity }
        func face(_ m: Modifier) {
            guard m.type == "softbox" else { return }
            kind = .panel
            if let s = m.faceM { size = SIMD2(Float(s[0]), Float(s[1])) }
        }

        var steps: [String] = []
        var derived = false
        var covered = 0
        var point: PhotometryPoint?
        var beam: Double?
        // the outermost modifier with a measured row covers everything inside it
        for (i, m) in chain.enumerated().reversed() {
            if let p = m.rows(f).min(by: { gap($0) < gap($1) }) {
                point = p
                covered = i + 1
                chain[0...i].forEach(face)
                beam = p.beamDeg ?? m.beamDegByFixture?[f.id] ?? m.beamDeg
                steps.append("\(m.name): datasheet row, \(Int(p.lux)) lx at \(p.distanceM) m")
                break
            }
        }
        var row = point.map { "'\($0.modifier ?? "")' (attached modifier)" }
        if point == nil {
            // equal CCT distance: the dimmer row
            point = baseRows(f).min { (gap($0), $0.lux) < (gap($1), $1.lux) }
            beam = point?.beamDeg
            row = point.map { p in
                let label = p.modifier ?? ""
                return usableModifiers.contains(label.lowercased()) ? (label.isEmpty ? "unlabelled" : "'\(label)'")
                    : "'\(label)' (default configuration, no bare or reflector row)"
            }
        }
        if let p = point { row = row.map { "\($0): \(Int(p.lux)) lx at \(String(format: "%g", p.distanceM)) m" } }
        let beamFallback = beamDefault(kind)
        var candela = point.map { $0.lux * $0.distanceM * $0.distanceM } ?? 0
        var beamDeg = l.beamDegOverride ?? beam ?? beamFallback
        var exponent = 0.0
        /// Diffusion clipped to the light: the flux it passes, spread wider. The centre is the maker's on-fixture ratio, or else
        /// the hard part of the beam plus an even spread of the rest.
        func diffuse(_ g: Modifier, _ t: Double) {
            guard kind == .spot else { candela *= t; return }   // already an even spread
            let flux = exponent > 0 ? 2 * .pi * candela / (exponent + 1) : spotFlux(candela: candela, beamDeg: beamDeg)
            let hard = Modifier.GripEffect.direct(t)
            candela = min(g.transmissionAtSource.map { $0 * candela } ?? hard * candela + (t - hard) * flux / .pi, candela)
            exponent = 0
            var (lo, hi) = (min(beamDeg, 110), 110.0)
            if spotFlux(candela: candela, beamDeg: hi) <= t * flux {
                let d = sourceDiameterM(f, beamDeg: min(beamDeg, 99))
                (kind, size, candela, beamDeg) = (.panel, SIMD2(d, d), t * flux / .pi, beamDefault(.panel))
                return
            }
            for _ in 0..<20 {
                let mid = (lo + hi) / 2
                if spotFlux(candela: candela, beamDeg: mid) < t * flux { lo = mid } else { hi = mid }
            }
            beamDeg = hi
        }

        for m in chain.dropFirst(covered) {
            if m.type == "softbox", let t = m.transmission, m.faceM != nil {
                let flux = kind == .panel ? .pi * candela : spotFlux(candela: candela, beamDeg: beamDeg)
                candela = t * flux / .pi
                face(m)
                beamDeg = beamDefault(.panel)
                derived = true
                steps.append("\(m.name): T \(t) of \(Int(flux)) lm, spread over the face (derived)")
            } else if let (g, t) = m.grid, g > 0, g < 180 {
                candela *= t
                // a grid wider than a spot's own beam only costs light
                if kind == .panel || g < beamDeg {
                    exponent = log(0.5) / log(cos(g / 2 * .pi / 180))
                    beamDeg = g
                }
                derived = true
                steps.append("\(m.name): on-axis x \(t), cos^n \(Int(g)) deg (\(m.gridDeg == nil ? "ASSUMED, no published angle" : "derived"))")
            } else if m.category == "scrim", let t = m.transmission {
                candela *= t
                derived = true
                steps.append("\(m.name): x \(t), beam shape unchanged")
            } else if m.isBarnDoors {
                derived = true
                steps.append("\(m.name): leaves cut the beam (leaf size and hinge ASSUMED)")
            } else if m.type == "snoot" {
                kind = .spot
                (beamDeg, exponent) = (min(beamDeg, snootDeg), 0)
                derived = true
                steps.append("\(m.name): beam held to \(Int(beamDeg)) deg (ASSUMED), centre unchanged")
            } else {
                derived = true
                steps.append("\(m.name): not yet simulated")
            }
        }
        var colour = source, tint: [Double] = []
        for g in gels {
            guard let y = g.transmission else {
                steps.append("\(g.name): no published transmission, ignored")
                derived = true
                continue
            }
            if g.isDiffusionGel {
                diffuse(g, y)
                derived = true
                steps.append("\(g.name): on the light, T \(y)\(g.transmissionAtSource.map { ", centre x \($0)" } ?? ""), beam \(Int(beamDeg)) deg (spread ASSUMED)")
                continue
            }
            candela *= y
            if let t = g.gelTint { tint.append(t) }
            if let shift = g.miredShift { colour = 1e6 / max(1e6 / colour + shift, 1) }
            derived = true
            steps.append("\(g.name): x \(y)" + (g.miredShift.map { ", \($0) mired" } ?? "") + " (\(g.confidenceLabel.lowercased()))")
        }

        // colour modes only where the data says the fixture has them
        var rgb = tint.reduce(Colorimetry.rgb(cctK: colour)) { Colorimetry.tinted($0, gm: $1) }
        var applied: (hsi: HSIColor?, tint: Double?) = (nil, nil)
        var output = 1.0
        if f.hsi == true, let h = l.hsi {
            // gels only dim in HSI mode: their colour is not applied to the hue
            let mix = Colorimetry.hsi(h, white: rgb)
            (rgb, output, applied.hsi) = (mix.rgb, mix.output, h)
            derived = true
            steps.append("HSI \(Int(h.hueDeg))° \(Int((h.saturation * 100).rounded()))%: output x \(String(format: "%.2f", output)) (ASSUMED, no per-colour photometry)")
        } else if f.gmTint == true, let t = l.tintGM, t != 0 {
            (rgb, applied.tint) = (Colorimetry.tinted(rgb, gm: t), t)
            derived = true
            steps.append("G/M tint \(Int(t)): colour ASSUMED, output unchanged")
        }
        candela *= output

        let basis: PhotometryBasis
        if let o = l.candelaOverride {
            candela = o * output
            basis = .assumed("user-entered candela")
        } else if point == nil {
            basis = .missing
        } else if derived {
            basis = .assumed(steps.joined(separator: "; "))
        } else if kind == .spot && l.beamDegOverride == nil && beam == nil {
            basis = .assumed("beam angle not in datasheet")
        } else if chain.isEmpty && l.beamDegOverride == nil && beam == nil {
            basis = .assumed("beam angle not in datasheet")
        } else {
            basis = .datasheet(point!)
        }
        return Resolved(candela: candela, beamDeg: beamDeg, basis: basis, steps: steps, kind: kind,
                        panelSizeM: size, exponent: exponent, cctK: colour, rgb: rgb, hsi: applied.hsi, tintGM: applied.tint, row: l.candelaOverride == nil ? row : nil)
    }

    /// Lumens of the spot model, 2π·I0·∫₀^1.5β exp(−ln2(θ/(β/2))²) sinθ dθ (Simpson).
    static func spotFlux(candela: Double, beamDeg: Double) -> Double {
        let half = max(beamDeg, 1e-3) * .pi / 360, top = min(.pi, 3 * half), n = 2000, h = top / Double(n)
        func f(_ t: Double) -> Double { exp(-log(2.0) * pow(t / half, 2)) * sin(t) }
        var sum = f(0) + f(top)
        for i in 1..<n { sum += Double(i % 2 == 1 ? 4 : 2) * f(Double(i) * h) }
        return 2 * .pi * candela * sum * h / 3
    }

    public static func renderLights(_ s: SceneDocument, _ c: Catalog) -> [RenderLight] {
        let s = s.sunResolved
        // the sun first, so it never loses its shadow slot
        return sunLights(s) + s.visibleLights.map { l -> RenderLight in
            let f = c.fixtures.first { $0.id == l.fixtureId }
            let r = f.map { resolve($0, l, c.modifiers) }
                ?? Resolved(candela: l.candelaOverride ?? 0, beamDeg: l.beamDegOverride ?? beamDefault(.spot), basis: .missing,
                            kind: .spot, panelSizeM: .zero, cctK: cct(l, nil))
            let rgb = f == nil ? Colorimetry.rgb(cctK: r.cctK) : r.rgb
            let dir = ViewMath.forward(yawDeg: l.yawDeg, tiltDeg: l.tiltDeg)
            var out = RenderLight(
                id: l.id, kind: r.kind,
                position: ViewMath.f3(l.position), direction: ViewMath.f3(dir),
                candela: Float(r.candela * min(1, max(0, l.dimmer))), beamDeg: Float(r.beamDeg),
                rgb: SIMD3(Float(rgb.x), Float(rgb.y), Float(rgb.z)),
                panelSizeM: r.panelSizeM, castsShadows: l.castsShadows)
            out.exponent = Float(r.exponent)
            // diffusion clipped on glows across the whole opening, not just the chip behind it
            let diffused = (l.gelIds ?? []).contains { c.modifier($0)?.isDiffusionGel == true }
            out.sourceM = sourceDiameterM(f, beamDeg: diffused ? min(r.beamDeg, 99) : r.beamDeg)
            if let text = l.iesText, let ies = IESCache.profile(text, name: l.iesName ?? "IES") {
                // the file's own shape and peak (MEASURED by whoever made it); an entered candela rescales the peak
                out.ies = ies
                out.candela = Float((l.candelaOverride ?? Double(ies.peakCd)) * min(1, max(0, l.dimmer)))
                out.beamDeg = ies.beamDeg
                if ies.beamDeg > 0 { out.kind = .spot }
            }
            return out
        } + windowLights(s) + backdropLights(s)   // after the lights, so they take shadow slots last
    }

    /// Diameter of the opening a spot shines from: the reflector mouth or front lens. The fractions of the head's
    /// front are ASSUMED; a COB running bare (beam 100 degrees or more) is its chip, ASSUMED 3 cm.
    static func sourceDiameterM(_ f: FixtureSpec?, beamDeg: Double) -> Float {
        guard let f else { return 0.10 }
        let form = FormFactor(f)
        if form == .cob, beamDeg >= 100 { return 0.03 }
        let size = FixtureShape.size(f)
        guard !size.assumed.contains("width"), !size.assumed.contains("height") else { return 0.10 }
        let front = min(size.m.x, size.m.y)
        return switch form {
        case .bulb: front
        case .cob: front * 0.65
        default: front * 0.75
        }
    }

    static func panelSize(_ f: FixtureSpec?, _ kind: FixtureKind) -> SIMD2<Float> {
        guard kind == .panel else { return SIMD2(0, 0) }
        guard let dims = f?.sizeMm, dims.count >= 2, let w = dims[0], let h = dims[1], w > 0, h > 0 else {
            return SIMD2(defaultPanelM, defaultPanelM)
        }
        return SIMD2(Float(w / 1000), Float(h / 1000))
    }

    /// Illuminance (lux) from each light at a point with a surface normal; `occluded`: behind whatever grips, barn doors
    /// and people stand in the way, as a meter on the set reads it. A frame's diffused light is a source of its own: see `Renderer.gripLux`.
    /// Spot: Gaussian beam profile, zero beyond 1.5·beam. Panel: Lambertian cos falloff. The sun is not attenuated by haze
    /// before it reaches the set (ASSUMED).
    public static func illuminance(at point: SIMD3<Double>, normal: SIMD3<Double>, _ s: SceneDocument, _ c: Catalog, occluded: Bool = false) -> [(UUID, Double)] {
        let lights = renderLights(s, c)
        let n = simd_normalize(normal), o = occluded ? Occluders(s, c, lights: lights) : nil
        return lights.map { l in
            if l.directional, l.panelSizeM.x > 0, !s.room.sunlit(point, toSun: -simd_normalize(SIMD3<Double>(l.direction))) { return (l.id, 0) }
            return (l.id, l.lux(at: point, normal: n, sigma: s.haze?.sigma ?? 0, behind: o))
        }
    }
}
