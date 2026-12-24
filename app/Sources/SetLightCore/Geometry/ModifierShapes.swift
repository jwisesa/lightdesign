import Foundation
import simd

// Modifier and grip meshes. Light-attached parts use the head frame: +Z along the beam, origin at the light.
extension SceneMeshes {
    /// How far the box reaches behind its face; 0 without a softbox of known size.
    static func softboxDepth(_ mods: [Modifier]) -> Float {
        guard let m = mods.first(where: { $0.type == "softbox" }), let face = m.faceM else { return 0 }
        return Float(depthFactor(m.category) * max(face[0], face[1]))
    }

    /// Box depth over face size. ASSUMED from typical products (rect/strip ~0.55, octa/parabolic ~0.5, umbrella dish ~0.3); not datasheet.
    static func depthFactor(_ category: String) -> Double {
        if category.contains("octa") || category.contains("parabolic") { return 0.5 }
        return category == "umbrella" ? 0.3 : 0.55
    }

    static func modifierParts(_ mods: [Modifier], headRadius r: Float, headFront: Float) -> [(mesh: Mesh, role: FixtureShape.Role)] {
        var out: [(mesh: Mesh, role: FixtureShape.Role)] = []
        let depth = softboxDepth(mods)
        var front = depth > 0 ? Float(0.004) : headFront   // where the next element starts
        var half = SIMD2<Float>(r, r)
        /// Open shell between two polygons, lit from both sides.
        func shell(_ a: [V3], _ b: [V3], _ role: FixtureShape.Role) {
            for i in a.indices {
                let j = (i + 1) % a.count
                var n = simd_cross(a[j] - a[i], b[i] - a[i])
                n = simd_length(n) > 1e-9 ? simd_normalize(n) : V3(0, 0, 1)
                for side: Float in [1, -1] {
                    let o = n * (0.002 * side)
                    out.append((Prim.quad(a[i] + o, a[j] + o, b[j] + o, b[i] + o, normal: n * side), role))
                }
            }
        }
        func ring(_ w: Float, _ h: Float, _ z: Float, _ n: Int) -> [V3] {
            n == 4 ? [V3(-w, -h, z), V3(w, -h, z), V3(w, h, z), V3(-w, h, z)]
                   : (0..<n).map { let a = Float($0) / Float(n) * 2 * .pi; return V3(w * cos(a), h * sin(a), z) }
        }
        for m in mods {
            let face = m.faceM.map { SIMD2(Float($0[0]), Float($0[1])) / 2 }
            // data categories that have their own shape win over the type
            let kind = ["beauty_dish", "dome_diffuser", "scrim"].contains(m.category) ? m.category : m.type
            switch kind {
            case "beauty_dish":
                // shallow paraboloid dish, depth ASSUMED 0.2 x diameter; plate ASSUMED 0.3 x diameter at 60% of the depth
                let f = face ?? SIMD2(r * 3, r * 3), d = 0.4 * f.x
                let rings = (0...5).map { k -> [V3] in
                    let rho = max(r / f.x, Float(k) / 5)
                    return ring(f.x * rho, f.x * rho, front + d * rho * rho, 16)
                }
                for k in 0..<5 { shell(rings[k], rings[k + 1], .metal) }
                let pz = front + d * 0.6, pr = f.x * 0.3
                shell(ring(pr, pr, pz, 16), ring(pr, pr, pz + 0.004, 16), .metal)
                out.append((Prim.revolveFace(ring(pr, pr, pz + 0.004, 16)), .metal))
                out.append((Prim.cylinder(from: V3(0, 0, front), to: V3(0, 0, pz), radius: 0.006), .metal))
                front += d
                half = SIMD2(f.x, f.x)
            case "dome_diffuser":
                // hemisphere over the front; radius from faceM else the head (ASSUMED 1.1 x head radius)
                let R = face?.x ?? r * 1.1
                let rings = (0...6).map { k -> [V3] in
                    let a = Float(k) / 6 * .pi / 2
                    return ring(R * cos(a), R * cos(a), front + R * sin(a), 16)
                }
                for k in 0..<6 { shell(rings[k], rings[k + 1], .face) }
                front += R
                half = SIMD2(R, R)
            case "scrim":
                // round wire mesh at the front (holder ahead of the lens): ring and cross wires; double = second layer turned 45 degrees,
                // half = upper half disc only. ASSUMED wire 1.5 mm, ring tube 4 mm.
                let R = face?.x ?? r * 0.95, tr: Float = 0.004, wr: Float = 0.0015, z = front + 0.004
                let tag = (m.id + " " + m.name).lowercased()
                let isHalf = tag.contains("half"), isDouble = tag.contains("double")
                let Ri = R - tr
                let n = 24, steps = isHalf ? n / 2 : n
                for i in 0..<steps {
                    let a0 = Float(i) / Float(n) * 2 * .pi, a1 = Float(i + 1) / Float(n) * 2 * .pi
                    out.append((Prim.cylinder(from: V3(Ri * cos(a0), Ri * sin(a0), z), to: V3(Ri * cos(a1), Ri * sin(a1), z), radius: tr), .metal))
                }
                func wires(_ rot: Float, _ dz: Float) {
                    for k in 0..<2 {
                        let a = rot + Float(k) * .pi / 2, d = V3(cos(a), sin(a), 0)
                        let from = d * (Ri * (isHalf && d.y > 0.5 ? 0 : -1)), to = d * Ri
                        out.append((Prim.cylinder(from: from + V3(0, 0, z + dz), to: to + V3(0, 0, z + dz), radius: wr), .metal))
                    }
                }
                wires(0, 0)
                if isDouble { wires(.pi / 4, 0.006) }
                half = SIMD2(R, R)
            case "softbox":
                let f = face ?? SIMD2(r * 1.6, r * 1.6)
                let octa = m.category.contains("octa")
                let sides = octa ? 8 : m.category.contains("parabolic") ? 16 : 4
                if m.category == "lantern" {
                    out.append((Prim.sphere(center: V3(0, 0, -f.x), radius: f.x), .face))
                } else if m.category == "umbrella" {   // paraboloid dish: z = -depth (1 - rho^2)
                    let rings = (0...5).map { k -> [V3] in
                        let rho = max(Float(k) / 5, 0.04)
                        return ring(f.x * rho, f.y * rho, -depth * (1 - rho * rho), 16)
                    }
                    for k in 0..<5 { shell(rings[k], rings[k + 1], .body) }
                    out.append((Prim.revolveFace(ring(f.x * 0.98, f.y * 0.98, 0.002, 16)), .face))
                    out.append((Prim.cylinder(from: V3(0, 0, -depth), to: V3(0, 0, -depth - f.x * 0.6), radius: 0.006), .metal))
                    front = 0.004
                } else {
                    // an N-gon's size is across the flats; the ring takes the corner radius
                    let k: Float = octa ? 1 / cos(.pi / 8) : sides == 16 ? 1 / cos(.pi / 16) : 1
                    let f = octa || sides == 16 ? f * k : f
                    let back = face == nil ? front + f.x : 0.002
                    shell(ring(r, r, face == nil ? front : -depth, sides), ring(f.x, f.y, back, sides), .body)
                    out.append((Prim.revolveFace(ring(f.x * 0.98, f.y * 0.98, back, sides)), .face))
                    front = back + 0.002
                }
                half = f
            case "grid":
                if let f = face { half = f }   // a grid with its own size (fabric grid on a softbox) overrides the parent's
                let n = 6, t: Float = 0.003, deep = min(half.x, half.y) * 0.18
                for i in 0...n {
                    let k = Float(i) / Float(n) * 2 - 1
                    out.append((Prim.box(size: [t, half.y * 2, deep]).transformed(by: Prim.translation(V3(k * half.x, 0, front + deep / 2))), .body))
                    out.append((Prim.box(size: [half.x * 2, t, deep]).transformed(by: Prim.translation(V3(0, k * half.y, front + deep / 2))), .body))
                }
                front += deep
            case "fresnel", "optic", "projection", "snoot", "gobo":
                let long: Float = m.type == "projection" ? r * 3 : m.type == "snoot" ? r * 2.4 : r
                let end: Float = m.type == "snoot" ? r * 0.35 : r
                shell(ring(r, r, front, 16), ring(end, end, front + long, 16), .metal)
                front += long
                half = SIMD2(end, end)
            case "reflector":
                shell(ring(r * 0.7, r * 0.7, front, 16), ring(r * 1.4, r * 1.4, front + r, 16), .metal)
                front += r
                half = SIMD2(r * 1.4, r * 1.4)
            case "flag":   // barn doors: two flaps
                for side: Float in [-1, 1] {
                    out.append((Prim.box(size: [r * 2, 0.004, r]).transformed(by: Prim.translation(V3(0, side * r * 1.2, front + r / 2))), .body))
                }
            default:       // diffuser: a flat disc
                out.append((Prim.revolveFace(ring(half.x, half.y, front + 0.004, 16)), .face))
                front += 0.006
            }
        }
        return out
    }

    /// A frame, flag or board on its stands: two faces 2 mm apart and an edge.
    public static func build(grip g: GripInstance, _ c: Catalog) -> [DrawItem] {
        let m = c.modifier(g.modifierId), effect = m?.standingEffect ?? .inert("not in the catalog")
        let b = g.basis, s = g.size
        let n = f3(b.normal), u = f3(b.u * (s.x / 2)), v = f3(b.v * (s.y / 2)), p = f3(g.position)
        func face(_ side: Float) -> Mesh {
            let o = p + n * (0.001 * side)
            return Prim.quad(o - u - v, o + u - v, o + u + v, o - u + v, normal: n * side)
        }
        // the faces take the room's bounce; their shadow comes from the quads the shader gets (GripSurface.net), not the maps
        func item(_ mesh: Mesh, _ albedo: Float, bounce: Bool = false) -> DrawItem {
            DrawItem(mesh: mesh, transform: matrix_identity_float4x4, material: .diffuse(albedo: V3(repeating: albedo)),
                     views: [.monitor, .thirdEye], castsShadow: false, receivesBounce: bounce)
        }
        let mirror = m?.type == "board" && m?.reflectance == nil
        let cloth = mirror ? 0.2 : m?.reflectance ?? Modifier.blackCloth   // a mirror's grey is a stand-in: its reflection is not simulated
        let albedo: (front: Float, back: Float)
        switch effect {
        case .flag: albedo = (Float(cloth), Float(cloth))
        case .board(let r): albedo = (Float(r), Float(m?.back ?? r))
        case .frame(let t): albedo = (Float(Modifier.GripEffect.returned(t)), Float(Modifier.GripEffect.returned(t)))
        case .net, .inert: albedo = (0.05, 0.05)
        }
        let black: Bool = switch effect { case .flag: !mirror; case .board(let r): r < 0.1; default: false }
        var items: [DrawItem]
        switch effect {
        // outline only, so it hides nothing
        case .net, .inert: items = []
        default: items = [item(face(1), albedo.front, bounce: true), item(face(-1), albedo.back, bounce: true)]
        }
        for i in items.indices { items[i].grip = effect }
        // Tube frame, extents exactly the grip size: thin flags get a thin rod, big frames a heavier tube.
        // Tube radii and the 6 cm corner collars are ASSUMED. Butterflies (and anything >= 6 ft) get a cross stiffener.
        // Black cloth is sewn round a wire or tied over its frame: a thin black edge (ASSUMED 8 mm).
        let thin = min(s.x, s.y) <= 0.3 || black, big = max(s.x, s.y) >= 1.8
        let rad: Float = black ? 0.004 : thin ? 0.003 : big ? 0.016 : 0.012, jr = thin ? rad : rad * 1.35
        let ui = u - simd_normalize(u) * jr, vi = v - simd_normalize(v) * jr
        let corners = [p - ui - vi, p + ui - vi, p + ui + vi, p - ui + vi]
        var frame = (0..<4).map { Prim.cylinder(from: corners[$0], to: corners[($0 + 1) % 4], radius: rad) }
        if !thin {
            for (k, c0) in corners.enumerated() {
                let toward = [corners[(k + 1) % 4], corners[(k + 3) % 4]]
                for t in toward { frame.append(Prim.cylinder(from: c0, to: c0 + simd_normalize(t - c0) * min(0.06, simd_length(t - c0) / 2), radius: jr)) }
            }
            if m?.category == "butterfly" || big {
                frame.append(Prim.cylinder(from: p - ui, to: p + ui, radius: rad * 0.6))
                frame.append(Prim.cylinder(from: p - vi, to: p + vi, radius: rad * 0.6))
            }
        }
        if black {
            items.append(item(.merged(frame), Float(cloth)))
            frame = []
        }
        let side = f3(g.level)
        for support in g.supports(c) {
            let top = f3(support.top)
            // not clamped: the stand must meet the grip wherever it is
            var free = support.stand
            free?.minHeightM = nil
            free?.maxHeightM = nil
            frame.append(standMesh(support.kind, headHeightM: Double(top.y), spec: free)
                .transformed(by: Prim.translation(V3(top.x, 0, top.z))))
            frame.append(Prim.sphere(center: top, radius: 0.04))
            if support.arm {
                let arm = g.arm(support.top)
                frame.append(Prim.cylinder(from: f3(arm.0), to: f3(arm.1), radius: 0.008))
            } else {   // clamp to the frame's side
                let edge = p + side * (simd_dot(top - p, side) > 0 ? Float(s.x / 2) : -Float(s.x / 2))
                frame.append(Prim.cylinder(from: top, to: edge, radius: 0.012))
            }
        }
        if !frame.isEmpty {
            var tubes = item(.merged(frame), 0.2)
            tubes.castsShadow = true
            items.append(tubes)
        }
        return items
    }
}

extension Prim {
    /// A flat polygon facing +Z.
    static func revolveFace(_ rim: [V3]) -> Mesh {
        let c = rim.reduce(V3.zero, +) / Float(rim.count)
        var idx: [UInt32] = []
        for i in rim.indices { idx += [0, UInt32(i + 1), UInt32((i + 1) % rim.count + 1)] }
        return Mesh(positions: [c] + rim, normals: [V3](repeating: V3(0, 0, 1), count: rim.count + 1), indices: idx)
    }
}
