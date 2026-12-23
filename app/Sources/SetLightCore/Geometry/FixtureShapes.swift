import Foundation
import Synchronization
import simd

// Procedural fixture heads. Local frame: +X right, +Y up, +Z along the beam; centred on the origin.
// ponytail: one generic shape per form factor; per-model meshes if a specific unit must be recognised.
public enum FormFactor: String, CaseIterable, Sendable {
    case cob, fresnel, panel, mat, tube, par, bulb, ring

    public init(_ f: FixtureSpec) {
        switch FixtureCategory(kind: f.kind) {
        case .cob: self = .cob
        case .fresnel: self = .fresnel
        case .panel: self = .panel
        case .mat: self = .mat
        case .tube: self = .tube
        case .par: self = .par
        case .bulb: self = .bulb
        case .other:
            // "other" in the data mixes spots, rings and slabs; sorted by name, line, then thickness.
            let name = f.model.lowercased(), s = f.sizeMm?.compactMap { $0 } ?? []
            if name.contains("ring") || name.contains("halo") || name.range(of: #"^lr\d"#, options: .regularExpression) != nil {
                self = .ring
            } else if f.line == "Spots" || f.model.contains("PAR") {
                self = .par
            } else if s.count == 3, s[2] < 0.5 * min(s[0], s[1]) {
                self = .panel
            } else {
                self = .cob
            }
        }
    }

    /// Used when `size_mm` has no value: width, height, depth in mm. Assumed, not measured.
    var assumedMm: SIMD3<Double> {
        switch self {
        case .cob: [220, 260, 320]
        case .fresnel: [260, 300, 260]
        case .panel: [300, 300, 100]
        case .mat: [600, 600, 25]
        case .tube: [600, 45, 45]
        case .par: [200, 220, 180]
        case .bulb: [70, 70, 120]
        case .ring: [450, 450, 45]
        }
    }
}

/// Per-model extras on top of the generic form factor, keyed by fixture id. Everything here is ASSUMED
/// (proportions judged from product photos, not datasheet drawings) unless a comment says otherwise.
struct ModelDetail {
    var sizeMm: SIMD3<Double>? = nil     // only used where size_mm in the data is missing
    var ballastMm: SIMD3<Double>? = nil  // separate power/ballast box hanging behind the head, on a cable
    var fins = 0                         // cooling fins (rear of a COB body, back ribs on a panel)
    var yokeScale: Float = 1             // yoke half width relative to the default
    var louver = false                   // honeycomb louver over a panel face

    static let byId: [String: ModelDetail] = [
        "aputure-ls-600d-pro": .init(ballastMm: [330, 170, 120], fins: 6),
        "aputure-ls-300d-ii": .init(ballastMm: [260, 130, 90], fins: 5),
        "aputure-ls-300x": .init(ballastMm: [260, 130, 90], fins: 5),
        "aputure-ls-c120d-ii": .init(fins: 4),
        "aputure-nova-p300c": .init(fins: 5, yokeScale: 1.05),
        "aputure-nova-p600c": .init(sizeMm: [900, 480, 170], fins: 7, yokeScale: 1.05),   // size ASSUMED
        "aputure-storm-1000c": .init(fins: 8, yokeScale: 1.1),
        "aputure-storm-400x": .init(fins: 6),
        "nanlite-forza-60b-ii": .init(fins: 4),
        "nanlite-forza-300b-ii": .init(fins: 6),
        "nanlite-forza-500b-ii": .init(fins: 7),
        "arri-skypanel-s60-pro": .init(sizeMm: [620, 290, 130], fins: 4),                  // size ASSUMED
        "arri-l5-c-plus": .init(sizeMm: [200, 250, 260]),                                  // size ASSUMED
        "kinoflo-image-l80-led-dmx": .init(yokeScale: 0.6, louver: true),
        "kinoflo-celeb-450-led-dmx": .init(sizeMm: [1145, 360, 130], yokeScale: 0.6, louver: true),   // depth ASSUMED
    ]
    static func of(_ f: FixtureSpec?) -> ModelDetail { f.flatMap { byId[$0.id] } ?? ModelDetail() }
}

public enum FixtureShape {
    public enum Role: Sendable { case body, metal, face, accent, silver }

    /// `data/fixture_meshes`, set by Catalog.load. `<fixture id>.obj` there replaces the procedural head.
    /// Set by every `Catalog.load`, which can run on several threads at once.
    private static let meshDirStore = Mutex<URL?>(nil)
    static var meshDir: URL? {
        get { meshDirStore.withLock { $0 } }
        set { meshDirStore.withLock { $0 = newValue } }
    }

    /// OBJ with `v`, triangular `f` and `g face` for the emitting part, already in the head frame in metres.
    static func meshParts(_ obj: String) -> [(mesh: Mesh, role: Role)] {
        var v: [V3] = [], out: [(mesh: Mesh, role: Role)] = []
        var m = Mesh(positions: [], normals: [], indices: []), role = Role.body
        func flush() {
            if !m.indices.isEmpty { out.append((m, role)) }
            m = Mesh(positions: [], normals: [], indices: [])
        }
        for line in obj.split(whereSeparator: \.isNewline) {
            let t = line.split(separator: " ")
            switch t.first {
            case "v":
                let p = t.dropFirst().compactMap { Float($0) }
                guard p.count == 3, p.allSatisfy(\.isFinite) else { return [] }
                v.append(V3(p[0], p[1], p[2]))
            case "g":
                flush(); role = t.count > 1 && t[1] == "face" ? .face : .body
            case "f":
                let i = t.dropFirst().compactMap { Int($0) }
                guard i.count == 3, i.allSatisfy({ $0 >= 1 && $0 <= v.count }) else { return [] }
                let a = v[i[0] - 1], b = v[i[1] - 1], c = v[i[2] - 1], cr = simd_cross(b - a, c - a)
                guard simd_length_squared(cr) > 1e-20 else { continue }
                let n = simd_normalize(cr), k = UInt32(m.positions.count)
                m.positions += [a, b, c]; m.normals += [n, n, n]; m.indices += [k, k + 1, k + 2]
            default: break
            }
        }
        flush()
        return out
    }

    /// Head size in metres (x width, y height, z depth). `assumed` names the dimensions not taken from `size_mm`.
    public static func size(_ f: FixtureSpec?) -> (m: SIMD3<Float>, assumed: [String]) {
        let form = f.map(FormFactor.init) ?? .cob
        let raw: [Double?] = (f?.sizeMm ?? []).map { ($0 ?? 0) > 0 ? $0 : nil }
        var v: [Double?] = (0..<3).map { $0 < raw.count ? raw[$0] : nil }
        // Datasheets disagree on the order for long bodies, so the longest side is the long axis.
        let known = v.compactMap { $0 }.sorted(by: >)
        if known.count == 3 {
            switch form {
            case .tube: v = [known[0], known[1], known[2]]
            case .bulb, .fresnel: v = [known[1], known[2], known[0]]
            default: break
            }
        }
        let def = ModelDetail.of(f).sizeMm ?? form.assumedMm
        let m = SIMD3<Float>((0..<3).map { Float((v[$0] ?? def[$0]) / 1000) })
        return (m, zip(["width", "height", "depth"], v).filter { $0.1 == nil }.map(\.0))
    }

    /// Rear cover and tilt knobs, linear albedo. ASSUMED from each maker's house colour.
    public static func accent(_ f: FixtureSpec?) -> SIMD3<Float> {
        switch f?.brand {
        case "Aputure", "amaran": [0.30, 0.012, 0.012]
        case "ARRI": [0.025, 0.075, 0.20]
        default: [0.07, 0.07, 0.075]
        }
    }

    /// Where the stand enters the head, in the head frame. Heads without a yoke keep the stand at the origin.
    static func standPoint(_ f: FixtureSpec?, tiltDeg: Float) -> V3 { build(f, tiltDeg: tiltDeg).stand }

    public static func parts(_ f: FixtureSpec?, tiltDeg: Float = 0) -> [(mesh: Mesh, role: Role)] { build(f, tiltDeg: tiltDeg).parts }

    /// Head and yoke drawn at any convenient size, then fitted so their bounds are exactly `size(f)`.
    /// The stand pin, barn doors and ballast are added outside that box. All proportions are ASSUMED.
    static func yoked(_ f: FixtureSpec?, _ kind: String, size s: V3, tiltDeg: Float) -> (parts: [(mesh: Mesh, role: Role)], stand: V3) {
        var out: [(mesh: Mesh, role: Role)] = []
        func add(_ m: Mesh, _ r: Role) { out.append((m, r)) }
        func box(_ size: V3, _ at: V3, _ r: Role) { add(Prim.box(size: size).transformed(by: Prim.translation(at)), r) }
        func rod(_ a: V3, _ b: V3, _ radius: Float, _ r: Role) { add(Prim.cylinder(from: a, to: b, radius: radius), r) }
        func disc(_ r: Float, _ z: Float, _ role: Role) { rod([0, 0, z - 0.002], [0, 0, z], r, role) }
        func cone(_ r0: Float, _ z0: Float, _ r1: Float, _ z1: Float, _ role: Role) {
            let n = simd_normalize(SIMD2<Float>(z1 - z0, r0 - r1))
            for side: Float in [1, -1] {
                let k: Float = side > 0 ? 1 : 0.97
                let m = Prim.revolve([(r1 * k, z1, n.x * side, n.y * side), (r0 * k, z0, n.x * side, n.y * side)])
                add(m.transformed(by: Prim.affine(x: [1, 0, 0], y: [0, 0, 1], z: [0, 1, 0], origin: .zero)), role)
            }
        }
        func bar(_ x: Float, _ a: SIMD2<Float>, _ b: SIMD2<Float>, width: Float) {   // flat bar in a YZ plane, a and b are (z, y)
            let v = b - a, L = simd_length(v), dir = V3(0, v.y, v.x) / L
            add(Prim.box(size: [0.012, width, L + width * 0.6])
                .transformed(by: Prim.affine(x: [1, 0, 0], y: simd_cross(dir, [1, 0, 0]), z: dir, origin: [x, (a.y + b.y) / 2, (a.x + b.x) / 2])), .body)
        }
        var pz: Float = 0, ax: Float = 0.11, bottom: Float = -0.21, elbow: Float = 0
        var headParts = 0
        /// Tilt knobs on the head, then the U yoke, which stays plumb.
        func yoke(knob: Float, inner: Float) {
            for side: Float in [-1, 1] {
                rod([side * inner, 0, pz], [side * (ax - 0.003), 0, pz], knob, .body)
                rod([side * (ax - 0.003), 0, pz], [side * (ax + 0.006), 0, pz], knob * 0.75, .accent)
            }
            headParts = out.count
            let zb = pz + elbow
            for side: Float in [-1, 1] {
                bar(side * (ax + 0.012), [pz, -knob * 0.7], [zb, bottom * 0.42], width: 0.028)
                bar(side * (ax + 0.012), [zb, bottom * 0.42], [zb, bottom], width: 0.028)
            }
            box([2 * ax + 0.036, 0.014, 0.038], [0, bottom, zb], .body)
            box([0.070, 0.028, 0.055], [0, bottom - 0.018, zb], .body)
            rod([ax + 0.018, 0, pz], [ax + 0.034, 0, pz], 0.012, .body)               // brake handle
            bar(ax + 0.034, [pz, 0.006], [pz, bottom * 0.45], width: 0.015)
        }
        switch kind {
        case "cob":
            box([0.172, 0.150, 0.180], [0, 0, -0.094], .body)
            box([0.176, 0.026, 0.198], [0, 0.084, -0.101], .body)
            for i in 0..<9 {
                let y = -0.062 + Float(i) * 0.011
                for side: Float in [-1, 1] { box([0.006, 0.004, 0.158], [side * 0.088, y, -0.092], .metal) }
            }
            box([0.168, 0.150, 0.022], [0, 0.004, -0.194], .accent)
            rod([0, -0.028, -0.200], [0, -0.028, -0.212], 0.019, .silver)
            rod([0, 0, -0.004], [0, 0, 0.012], 0.080, .body)
            cone(0.090, 0.004, 0.090, 0.022, .silver)
            disc(0.090, 0.008, .silver)
            rod([0, 0, 0.012], [0, 0, 0.058], 0.052, .body)
            cone(0.052, 0.050, 0.063, 0.085, .body)
            cone(0.063, 0.085, 0.090, 0.212, .body)
            cone(0.091, 0.206, 0.091, 0.212, .silver)
            disc(0.046, 0.060, .face)
            pz = -0.072; ax = 0.108; bottom = -0.212; elbow = -0.066
            yoke(knob: 0.041, inner: 0.086)
        case "fresnel":
            rod([0, 0, -0.150], [0, 0, 0.110], 0.120, .body)
            box([0.090, 0.028, 0.190], [0, 0.126, -0.030], .body)                     // top vent housing
            for i in 0..<5 { rod([0, 0, -0.135 + Float(i) * 0.026], [0, 0, -0.127 + Float(i) * 0.026], 0.126, .metal) }
            rod([0, 0, -0.172], [0, 0, -0.150], 0.108, .accent)
            cone(0.132, 0.100, 0.132, 0.165, .metal)
            disc(0.124, 0.140, .face)
            for k: Float in [0.75, 0.5, 0.25] { cone(0.124 * k, 0.141, 0.124 * (k - 0.04), 0.145, .metal) }
            ax = 0.150; bottom = -0.215
            yoke(knob: 0.038, inner: 0.116)
        case "open face":
            rod([0, 0, -0.170], [0, 0, 0.130], 0.150, .accent)
            for i in 0..<6 { rod([0, 0, -0.150 + Float(i) * 0.040], [0, 0, -0.138 + Float(i) * 0.040], 0.160, .body) }
            box([0.130, 0.110, 0.070], [0, -0.030, -0.200], .body)                    // rear connector box
            cone(0.168, 0.120, 0.168, 0.185, .body)
            disc(0.158, 0.160, .face)
            rod([0, 0, 0.158], [0, 0, 0.172], 0.030, .silver)                         // lamp cap
            ax = 0.188; bottom = -0.245
            yoke(knob: 0.045, inner: 0.150)
        case "par":
            cone(0.060, -0.090, 0.098, -0.018, .body)
            disc(0.060, -0.088, .accent)
            cone(0.098, -0.018, 0.098, 0.090, .body)
            cone(0.104, 0.072, 0.104, 0.090, .metal)
            disc(0.095, 0.068, .metal)
            for i in 0..<7 {
                let a = Float(i) * .pi / 3
                let p: V3 = i == 6 ? [0, 0, 0] : [cos(a) * 0.058, sin(a) * 0.058, 0]
                rod(p + [0, 0, 0.068], p + [0, 0, 0.072], 0.024, .face)
            }
            pz = -0.010; ax = 0.116; bottom = -0.140
            yoke(knob: 0.026, inner: 0.092)
        default:   // panel: built at its own width and height, so the fit hardly stretches it
            let w = s.x * 0.88, h = s.y * 0.82, t = max(0.02, s.z * 0.5)
            box([w, h, t], [0, 0, 0], .body)
            box([w * 0.55, h * 0.6, t * 0.6], [0, 0, -t * 0.8], .body)                // driver housing
            for i in 0..<max(ModelDetail.of(f).fins, 5) {
                let n = max(ModelDetail.of(f).fins, 5)
                box([w * 0.5, h * 0.012, t * 0.2], [0, (Float(i) / Float(n - 1) - 0.5) * h * 0.5, -t * 1.18], .metal)
            }
            box([w * 0.2, h * 0.08, t * 0.1], [0, -h * 0.36, -t * 0.54], .accent)
            add(Prim.quad([-w * 0.46, -h * 0.45, t / 2 + 0.001], [w * 0.46, -h * 0.45, t / 2 + 0.001],
                          [w * 0.46, h * 0.45, t / 2 + 0.001], [-w * 0.46, h * 0.45, t / 2 + 0.001], normal: [0, 0, 1]), .face)
            if ModelDetail.of(f).louver {
                let z = t / 2 + 0.004
                for i in 1..<12 { box([w * 0.9, 0.002, 0.008], [0, (Float(i) / 12 - 0.5) * h * 0.86, z], .metal) }
                for i in 1..<40 { box([0.002, h * 0.86, 0.008], [(Float(i) / 40 - 0.5) * w * 0.9, 0, z], .metal) }
            }
            ax = w / 2 + 0.022; bottom = -h / 2 - 0.045
            yoke(knob: min(0.030, h * 0.12), inner: w / 2)
        }
        let p = out.flatMap(\.mesh.positions)
        let lo = p.reduce(p[0]) { simd_min($0, $1) }, hi = p.reduce(p[0]) { simd_max($0, $1) }
        let k = s / (hi - lo), mid = (lo + hi) / 2
        for i in out.indices {
            out[i].mesh.positions = out[i].mesh.positions.map { ($0 - mid) * k }
            out[i].mesh.normals = out[i].mesh.normals.map { simd_normalize($0 / k) }
        }
        let pivot = (V3(0, 0, pz) - mid) * k
        var pinTop = (V3(0, bottom, pz + elbow) - mid) * k
        pinTop.y = -s.y / 2
        out.append((Prim.cylinder(from: pinTop, to: pinTop - V3(0, 0.065, 0), radius: 0.008), .silver))   // 5/8 in baby pin
        let level = Self.level(tiltDeg, pivot: pivot)
        for i in headParts..<out.count { out[i].mesh = out[i].mesh.transformed(by: level) }
        let foot = level * SIMD4(pinTop - V3(0, 0.04, 0), 1)
        return (out, V3(foot.x, foot.y, foot.z))
    }

    /// Keeps a yoke plumb while its head tilts: rotation about the tilt axis, in the head frame.
    static func level(_ tiltDeg: Float, pivot: V3) -> simd_float4x4 {
        let t = tiltDeg * .pi / 180
        let y = V3(0, cos(t), sin(t)), z = V3(0, -sin(t), cos(t))
        return Prim.affine(x: [1, 0, 0], y: y, z: z, origin: pivot - y * pivot.y - z * pivot.z)
    }

    static func build(_ f: FixtureSpec?, tiltDeg: Float) -> (parts: [(mesh: Mesh, role: Role)], stand: V3) {
        if let f, let url = meshDir?.appending(path: "\(f.id).obj"), let text = try? String(contentsOf: url, encoding: .utf8) {
            let parts = meshParts(text)
            if !parts.isEmpty { return (parts, .zero) }
        }
        let form = f.map(FormFactor.init) ?? .cob
        let det = ModelDetail.of(f)
        let s = size(f).m, w = s.x, h = s.y, d = s.z
        var out: [(mesh: Mesh, role: Role)] = []
        func add(_ m: Mesh, _ r: Role) { out.append((m, r)) }
        func box(_ size: V3, _ at: V3, _ r: Role) { add(Prim.box(size: size).transformed(by: Prim.translation(at)), r) }
        func rod(_ a: V3, _ b: V3, _ radius: Float, _ r: Role) { add(Prim.cylinder(from: a, to: b, radius: radius), r) }
        /// Hollow cone along +Z from radius r0 at z0 to r1 at z1, with an inner wall so it is lit from inside too.
        func cone(_ r0: Float, _ z0: Float, _ r1: Float, _ z1: Float, _ role: Role) {
            let n = simd_normalize(SIMD2<Float>(z1 - z0, r0 - r1))
            for side: Float in [1, -1] {
                let k: Float = side > 0 ? 1 : 0.97
                let m = Prim.revolve([(r1 * k, z1, n.x * side, n.y * side), (r0 * k, z0, n.x * side, n.y * side)])
                add(m.transformed(by: Prim.affine(x: [1, 0, 0], y: [0, 0, 1], z: [0, 1, 0], origin: .zero)), role)
            }
        }
        func disc(_ r: Float, _ z: Float, _ role: Role) { rod([0, 0, z - 0.002], [0, 0, z], r, role) }
        /// Four flaps hinged on the front edges, opened outwards.
        func barnDoors(halfW: Float, halfH: Float, z: Float, length L: Float) {
            let c = cos(Float.pi / 4), t: Float = 0.004
            let edges: [(along: V3, out: V3, half: Float, reach: Float)] = [
                ([1, 0, 0], [0, 1, 0], halfW, halfH), ([1, 0, 0], [0, -1, 0], halfW, halfH),
                ([0, 1, 0], [1, 0, 0], halfH, halfW), ([0, 1, 0], [-1, 0, 0], halfH, halfW),
            ]
            for e in edges {
                let dir = e.out * c + V3(0, 0, c)
                let at = e.out * e.reach + V3(0, 0, z) + dir * (L / 2)
                add(Prim.box(size: [2 * e.half, t, L])
                    .transformed(by: Prim.affine(x: e.along, y: simd_cross(dir, e.along), z: dir, origin: at)), .body)
            }
        }

        /// Ballast box below and behind the head, joined by a cable.
        func ballast() {
            guard let b = det.ballastMm else { return }
            let bs = V3(Float(b.x), Float(b.y), Float(b.z)) / 1000, at = V3(0, -h / 2 - bs.y / 2 - 0.03, -d / 2 - bs.z / 2 - 0.02)
            box(bs, at, .body)
            rod([0, -h / 2 + 0.02, -d * 0.3], [0, at.y + bs.y / 2, at.z], 0.006, .metal)
        }
        var kind: String? = switch form {
            case .cob: "cob"
            case .fresnel: "fresnel"
            case .par: "par"
            case .panel: "panel"
            default: nil
        }
        if f?.kind == "open face" { kind = "open face" }
        if let kind {
            var head = yoked(f, kind, size: size(f).m, tiltDeg: tiltDeg)
            let extra = out.count
            switch kind {
            case "cob": ballast()
            case "fresnel", "open face": barnDoors(halfW: min(w, h) * 0.33, halfH: min(w, h) * 0.33, z: d / 2, length: min(w, h) * 0.38)
            case "panel": barnDoors(halfW: w * 0.44, halfH: h * 0.41, z: d / 2, length: min(w, h) * 0.35)
            default: break
            }
            head.parts += out[extra...]
            return head
        }
        switch form {
        case .cob, .fresnel, .panel: break
        case .mat:
            let t = max(0.008, min(w, h) * 0.018), x = w / 2 - t, y = h / 2 - t
            box([w - 6 * t, h - 6 * t, min(d, 0.02)], .zero, .face)
            let c: [V3] = [[-x, -y, 0], [x, -y, 0], [x, y, 0], [-x, y, 0]]
            for i in 0..<4 {
                rod(c[i], c[(i + 1) % 4], t, .metal)
                rod(c[i], [0, 0, -w * 0.12], t * 0.7, .metal)                       // rear X brace
                box([t * 4, t * 4, t * 1.5], c[i] * 0.94, .body)                    // corner pockets
            }
            rod([0, 0, -w * 0.12], [0, 0, -w * 0.12 - 4 * t], t * 1.8, .metal)
        case .tube:
            let r = min(h, d) / 2, cap = min(w * 0.06, 0.05), x = w / 2
            rod([-x + cap, 0, 0], [x - cap, 0, 0], r * 0.92, .face)
            for side: Float in [-1, 1] { rod([side * (x - cap), 0, 0], [side * x, 0, 0], r, .metal) }
            box([w - 2 * cap, r * 0.9, r * 0.7], [0, 0, -r * 0.8], .body)           // rear spine
        case .par: break
        case .bulb:
            let r = min(w, h) / 2, base = r * 0.48
            rod([0, 0, -d / 2], [0, 0, -d / 2 + d * 0.06], base * 0.5, .body)       // contact
            rod([0, 0, -d * 0.44], [0, 0, -d * 0.22], base, .metal)                 // screw base
            for i in 0..<4 { let z = -d * 0.41 + Float(i) * d * 0.05; rod([0, 0, z], [0, 0, z + d * 0.02], base * 1.12, .metal) }
            let globe = d / 2 - r
            cone(base, -d * 0.22, r * 0.9, globe - r * 0.4, .body)
            add(Prim.sphere(center: [0, 0, globe], radius: r), .face)
        case .ring:
            let outer = min(w, h) / 2, tube = outer * 0.16, major = outer - tube, n = 32
            for i in 0..<n {
                let a = Float(i) / Float(n) * 2 * .pi, b = Float(i + 1) / Float(n) * 2 * .pi
                let p = V3(cos(a), sin(a), 0) * major, q = V3(cos(b), sin(b), 0) * major
                add(Prim.capsule(from: p, to: q, radius: tube), .face)
                add(Prim.capsule(from: p - [0, 0, tube * 0.6], to: q - [0, 0, tube * 0.6], radius: tube), .body)
            }
            rod([0, -outer, -tube * 0.6], [0, -outer * 1.25, -tube * 0.6], tube * 0.5, .metal)
        }
        return (out, .zero)
    }
}
