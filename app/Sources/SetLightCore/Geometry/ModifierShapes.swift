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
            switch m.type {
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
        let m = c.modifier(g.modifierId), effect = m?.gripEffect ?? .inert("not in the catalog")
        let b = g.basis, s = g.size
        let n = f3(b.normal), u = f3(b.u * (s.x / 2)), v = f3(b.v * (s.y / 2)), p = f3(g.position)
        func face(_ side: Float) -> Mesh {
            let o = p + n * (0.001 * side)
            return Prim.quad(o - u - v, o + u - v, o + u + v, o - u + v, normal: n * side)
        }
        func item(_ mesh: Mesh, _ albedo: Float, shadow: Bool) -> DrawItem {
            DrawItem(mesh: mesh, transform: matrix_identity_float4x4, material: .diffuse(albedo: V3(repeating: albedo)),
                     views: [.monitor, .thirdEye], castsShadow: shadow)
        }
        let albedo: (front: Float, back: Float), shadow: Bool
        switch effect {
        case .flag: (albedo, shadow) = ((Float(m?.reflectance ?? 0.03), Float(m?.reflectance ?? 0.03)), true)
        case .board(let r): (albedo, shadow) = ((Float(r), r < 0.1 ? Float(r) : 0.5), true)
        case .frame(let t): (albedo, shadow) = ((Float(t), Float(t)), true)
        case .net, .inert: (albedo, shadow) = ((0.05, 0.05), false)
        }
        var items: [DrawItem]
        switch effect {
        // outline only, so it hides nothing; a net dims light in the shader, not in the shadow map
        case .net, .inert: items = []
        default: items = [item(face(1), albedo.front, shadow: shadow), item(face(-1), albedo.back, shadow: shadow)]
        }
        for i in items.indices { items[i].grip = effect }
        let corners = [p - u - v, p + u - v, p + u + v, p - u + v]
        var frame = (0..<4).map { Prim.cylinder(from: corners[$0], to: corners[($0 + 1) % 4], radius: 0.012) }
        let side = f3(b.u)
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
                frame.append(Prim.cylinder(from: top, to: top - side * Float(GripInstance.armLength), radius: 0.008))
            } else {   // clamp to the frame's side
                let edge = p + side * (simd_dot(top - p, side) > 0 ? Float(s.x / 2) : -Float(s.x / 2))
                frame.append(Prim.cylinder(from: top, to: edge, radius: 0.012))
            }
        }
        items.append(item(.merged(frame), 0.2, shadow: false))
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
