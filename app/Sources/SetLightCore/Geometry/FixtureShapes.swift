import Foundation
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
    nonisolated(unsafe) static var meshDir: URL?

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

    /// Where the stand enters the head, in the head frame. Generic shapes keep the stand at the origin.
    static func standPoint(_ f: FixtureSpec?, tiltDeg: Float) -> V3 {
        guard f?.id == "aputure-storm-400x" else { return .zero }
        let p = level(tiltDeg) * SIMD4<Float>(0, -0.285, -0.130, 1)
        return V3(p.x, p.y, p.z)
    }

    /// Keeps a yoke plumb while its head tilts: rotation about the 400x tilt axis, in the head frame.
    static func level(_ tiltDeg: Float) -> simd_float4x4 {
        let t = tiltDeg * .pi / 180, pivot = V3(0, 0, -0.072)
        let y = V3(0, cos(t), sin(t)), z = V3(0, -sin(t), cos(t))
        return Prim.affine(x: [1, 0, 0], y: y, z: z, origin: pivot - z * pivot.z)
    }

    public static func parts(_ f: FixtureSpec?, tiltDeg: Float = 0) -> [(mesh: Mesh, role: Role)] {
        if let f, let url = meshDir?.appending(path: "\(f.id).obj"), let text = try? String(contentsOf: url, encoding: .utf8) {
            let parts = meshParts(text)
            if !parts.isEmpty { return parts }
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
        /// U-shaped yoke: side arms to the pivot, crossbar and spigot underneath.
        func yoke(halfWidth x0: Float, bottom y: Float, z: Float) {
            let x = x0 * det.yokeScale
            let t = max(0.006, min(w, h) * 0.04)
            for side: Float in [-1, 1] {
                box([t, -y, t * 2.5], [side * (x - t / 2), y / 2, z], .metal)
                rod([side * (x - t), 0, z], [side * (x + t / 2), 0, z], t * 1.8, .metal)
            }
            box([2 * x, t, t * 2.5], [0, y + t / 2, z], .metal)
            rod([0, y, z], [0, y - t * 3, z], t * 1.2, .metal)
        }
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

        /// Round cooling fins stacked along the rear of a body of radius r.
        func finStack(radius r: Float, from z0: Float, to z1: Float) {
            for i in 0..<det.fins { let z = z0 + (z1 - z0) * Float(i) / Float(max(det.fins - 1, 1)); rod([0, 0, z], [0, 0, z + 0.004], r * 1.14, .metal) }
        }
        /// Ballast box below and behind the head, joined by a cable.
        func ballast() {
            guard let b = det.ballastMm else { return }
            let bs = V3(Float(b.x), Float(b.y), Float(b.z)) / 1000, at = V3(0, -h / 2 - bs.y / 2 - 0.03, -d / 2 - bs.z / 2 - 0.02)
            box(bs, at, .body)
            rod([0, -h / 2 + 0.02, -d * 0.3], [0, at.y + bs.y / 2, at.z], 0.006, .metal)
        }
        if f?.id == "aputure-storm-400x" { storm400x(); return out }
        /// STORM 400x. Overall size from the datasheet; every proportion ASSUMED, read off Aputure's side and rear product photos.
        func storm400x() {
            func bar(_ x: Float, _ a: SIMD2<Float>, _ b: SIMD2<Float>, width: Float, _ r: Role) {   // flat bar in a YZ plane, a and b are (z, y)
                let v = b - a, L = simd_length(v), dir = V3(0, v.y, v.x) / L
                add(Prim.box(size: [0.012, width, L + width * 0.6])
                    .transformed(by: Prim.affine(x: [1, 0, 0], y: simd_cross(dir, [1, 0, 0]), z: dir, origin: [x, (a.y + b.y) / 2, (a.x + b.x) / 2])), r)
            }
            box([0.172, 0.150, 0.180], [0, 0, -0.094], .body)                       // housing
            box([0.176, 0.026, 0.198], [0, 0.084, -0.101], .body)                   // top hood / handle
            for i in 0..<9 {                                                        // side fins
                let y = -0.062 + Float(i) * 0.011
                for side: Float in [-1, 1] { box([0.006, 0.004, 0.158], [side * 0.088, y, -0.092], .metal) }
            }
            box([0.168, 0.150, 0.022], [0, 0.004, -0.194], .accent)                 // red rear cover
            box([0.110, 0.040, 0.003], [0, 0.048, -0.206], .body)                   // rating label
            rod([0, -0.028, -0.200], [0, -0.028, -0.220], 0.019, .silver)           // head cable socket
            rod([0, -0.028, -0.218], [0, -0.028, -0.224], 0.021, .accent)
            rod([0, 0, -0.004], [0, 0, 0.012], 0.080, .body)                        // mount base
            cone(0.090, 0.004, 0.090, 0.022, .silver)                               // ProLock ring
            disc(0.090, 0.008, .silver)
            for a in [Float.pi / 2, -.pi / 6, -.pi * 5 / 6] {                       // ring lugs
                rod([cos(a) * 0.088, sin(a) * 0.088, 0.013], [cos(a) * 0.102, sin(a) * 0.102, 0.013], 0.009, .silver)
            }
            rod([0, 0, 0.012], [0, 0, 0.058], 0.052, .body)                         // reflector neck
            cone(0.052, 0.050, 0.063, 0.085, .body)                                 // Hyper reflector: short flare,
            cone(0.063, 0.085, 0.090, 0.212, .body)                                 // then the long bell
            cone(0.091, 0.206, 0.091, 0.212, .silver)                               // front rim
            disc(0.046, 0.060, .face)
            let pz: Float = -0.072, ax: Float = 0.108
            for side: Float in [-1, 1] {
                rod([side * 0.086, 0, pz], [side * 0.105, 0, pz], 0.041, .body)     // tilt disc
                rod([side * 0.105, 0, pz], [side * 0.114, 0, pz], 0.031, .accent)   // red cap
            }
            let yokeStart = out.count
            for side: Float in [-1, 1] {
                bar(side * (ax + 0.010), [pz, -0.030], [-0.128, -0.090], width: 0.030, .body)
                bar(side * (ax + 0.010), [-0.128, -0.090], [-0.138, -0.205], width: 0.030, .body)
            }
            box([0.228, 0.014, 0.038], [0, -0.212, -0.138], .body)                  // yoke crossbar
            box([0.074, 0.032, 0.058], [0, -0.226, -0.130], .body)                  // pin block
            rod([0, -0.242, -0.130], [0, -0.310, -0.130], 0.014, .silver)           // junior pin
            box([0.030, 0.020, 0.008], [0.026, -0.272, -0.130], .body)              // pin lock
            rod([0.114, 0, pz], [0.134, 0, pz], 0.013, .body)                       // brake handle
            bar(0.134, [pz, 0.006], [pz, -0.098], width: 0.016, .body)
            for i in yokeStart..<out.count { out[i].mesh = out[i].mesh.transformed(by: level(tiltDeg)) }
        }
        switch form {
        case .cob:
            let r = min(w, h) * 0.34, back = -d / 2, neck = d * 0.18
            rod([0, 0, back], [0, 0, neck], r, .body)
            rod([0, 0, back - 0.004], [0, 0, back + d * 0.06], r * 1.08, .metal)   // rear cap
            box([r * 0.9, r * 0.35, d * 0.35], [0, r, -d * 0.18], .metal)          // ballast ridge
            let mouth = min(w, h) * 0.5
            cone(r * 0.75, neck, mouth, d / 2, .metal)                              // reflector
            disc(r * 0.6, neck + 0.004, .face)
            finStack(radius: r, from: back + d * 0.08, to: -d * 0.05)
            ballast()
            yoke(halfWidth: w / 2, bottom: -h / 2, z: -d * 0.12)
        case .fresnel:
            let r = min(w, h) * 0.38
            rod([0, 0, -d / 2], [0, 0, d * 0.3], r, .body)
            for i in 0..<4 { rod([0, 0, -d * 0.4 + Float(i) * d * 0.1], [0, 0, -d * 0.37 + Float(i) * d * 0.1], r * 1.1, .metal) }
            cone(r * 1.12, d * 0.3, r * 1.12, d / 2, .metal)                        // lens ring
            disc(r * 0.95, d * 0.42, .face)
            for k: Float in [0.66, 0.33] { cone(r * k, d * 0.425, r * (k - 0.05), d * 0.435, .metal) }   // lens steps
            barnDoors(halfW: r * 0.85, halfH: r * 0.85, z: d / 2, length: r * 1.1)
            yoke(halfWidth: w / 2, bottom: -h / 2, z: -d * 0.05)
        case .panel:
            box([w, h, d], .zero, .body)
            add(Prim.quad([-w * 0.45, -h * 0.43, d / 2 + 0.001], [w * 0.45, -h * 0.43, d / 2 + 0.001],
                          [w * 0.45, h * 0.43, d / 2 + 0.001], [-w * 0.45, h * 0.43, d / 2 + 0.001], normal: [0, 0, 1]), .face)
            barnDoors(halfW: w / 2, halfH: h / 2, z: d / 2, length: min(w, h) * 0.35)
            for i in 0..<det.fins { box([w * 0.8, h * 0.012, d * 0.3], [0, (Float(i) / Float(max(det.fins - 1, 1)) - 0.5) * h * 0.7, -d / 2 - d * 0.15], .metal) }
            if det.louver {   // honeycomb as a coarse grid of thin slats
                let z = d / 2 + 0.004
                for i in 1..<12 { box([w * 0.9, 0.002, 0.008], [0, (Float(i) / 12 - 0.5) * h * 0.86, z], .metal) }
                for i in 1..<40 { box([0.002, h * 0.86, 0.008], [(Float(i) / 40 - 0.5) * w * 0.9, 0, z], .metal) }
            }
            yoke(halfWidth: w / 2 + 0.015, bottom: -h / 2 - 0.04, z: 0)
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
        case .par:
            let r = min(w, h) * 0.46
            cone(r * 0.6, -d / 2, r, -d * 0.1, .body)
            disc(r * 0.6, -d / 2 + 0.002, .metal)
            cone(r, -d * 0.1, r, d / 2, .body)
            cone(r * 1.06, d * 0.4, r * 1.06, d / 2, .metal)                        // front bezel
            disc(r * 0.97, d * 0.38, .metal)
            for i in 0..<7 {   // LED cells
                let a = Float(i) * .pi / 3
                let p: V3 = i == 6 ? [0, 0, 0] : [cos(a) * r * 0.6, sin(a) * r * 0.6, 0]
                rod(p + [0, 0, d * 0.38], p + [0, 0, d * 0.4], r * 0.24, .face)
            }
            yoke(halfWidth: w / 2, bottom: -h / 2, z: -d * 0.05)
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
        return out
    }
}
