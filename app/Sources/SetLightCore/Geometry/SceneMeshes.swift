import Foundation
import simd

// Scene geometry for both views. Units: metres. Lines (gizmos) are thirdEye-only.
// ponytail: fixed tessellation, fixed head sizes (spot can 0.22 m long, 160 mm dia); no LOD.
public enum SceneMeshes {
    private static let both: Set<ViewKind> = [.monitor, .thirdEye], eye: Set<ViewKind> = [.thirdEye]

    private static func item(_ m: Mesh, _ mat: Material, _ views: Set<ViewKind>, shadow: Bool, bounce: Bool = false) -> DrawItem {
        DrawItem(mesh: m, transform: matrix_identity_float4x4, material: mat, views: views, castsShadow: shadow, receivesBounce: bounce)
    }

    public static func build(_ s: SceneDocument, _ c: Catalog) -> [DrawItem] {
        build(static: s, c) + s.lights.flatMap { build(light: $0, c) }
    }

    /// Everything that does not depend on a light: room, character, camera gizmos, grid.
    public static func build(static s: SceneDocument, _ c: Catalog) -> [DrawItem] {
        var items = roomParts(s.room).map { item($0.0, .diffuse(albedo: V3(repeating: $0.1)), both, shadow: false, bounce: true) }
        items += characterItems(s.character, c)
        if let body = c.cameras.first(where: { $0.id == s.camera.bodyId }),
           let mode = body.modes.first(where: { $0.name == s.camera.sensorMode }) {
            let g = cameraGizmos(s.camera, sensor: mode)
            items.append(item(g.body, .diffuse(albedo: V3(repeating: 0.08)), eye, shadow: false))
            var frustum = item(g.frustum, .overlay(rgb: V3(repeating: 0.8)), eye, shadow: false)
            frustum.isGizmo = true
            items.append(frustum)
        }
        items.append(item(floorGrid(s.room), .overlay(rgb: V3(repeating: 0.35)), eye, shadow: false))
        return items
    }

    /// One light's stand, head and beam cone.
    public static func build(light l: LightInstance, _ c: Catalog) -> [DrawItem] {
        var items: [DrawItem] = []
        func add(_ m: Mesh, _ mat: Material, _ views: Set<ViewKind>, shadow: Bool) {
            items.append(item(m, mat, views, shadow: shadow))
        }
        let fixture = c.fixtures.first { $0.id == l.fixtureId }
        let kind = FixtureKind(kindString: fixture?.kind ?? "spot")
        let p = f3(l.position)
        let f = lightForward(yawDeg: l.yawDeg, tiltDeg: l.tiltDeg)
        let rgb = f3(Colorimetry.rgb(cctK: Photometry.cct(l, fixture)))

        if l.stand != .none {
            let m = standMesh(l.stand, headHeightM: l.position.y).transformed(by: Prim.translation(V3(p.x, 0, p.z)))
            add(m, .diffuse(albedo: V3(repeating: 0.2)), both, shadow: true)
        }

        // Heads. They do not cast shadows: a head at the light origin would occlude its own light.
        // lens glow is a visual cue, not photometry; dark when the fixture has no output
        let on = fixture.map { Photometry.resolve($0, l).candela > 0 } ?? false
        let lens = Material.emissive(nits: on && l.dimmer > 0 ? 60 : 0, rgb: rgb)
        let body = Material.diffuse(albedo: V3(repeating: 0.12))
        if kind == .spot {
            let a = p - f * 0.11, b = p + f * 0.11
            add(Prim.cylinder(from: a, to: b, radius: 0.08), body, both, shadow: false)
            add(Prim.cylinder(from: b, to: b + f * 0.006, radius: 0.07), lens, both, shadow: false)
        } else {
            let (w, h, d) = panelSizeM(fixture)
            let fr = Prim.frame(origin: p, dir: f)
            add(Prim.box(size: V3(w, d, h)).transformed(by: fr), body, both, shadow: false)
            let face = Prim.quad(V3(-w/2, d/2 + 0.001, -h/2), V3(w/2, d/2 + 0.001, -h/2),
                                 V3(w/2, d/2 + 0.001, h/2), V3(-w/2, d/2 + 0.001, h/2),
                                 normal: V3(0, 1, 0)).transformed(by: fr)
            add(face, lens, both, shadow: false)
        }

        // Beam gizmo to the 50% angle, third eye only.
        let beam = Float(beamDeg(l, fixture, kind: kind))
        if beam > 0 {
            add(Prim.lines(coneSegments(origin: p, forward: f, halfAngleDeg: beam / 2, length: 3)),
                .overlay(rgb: rgb), eye, shadow: false)
            items[items.count - 1].isGizmo = true
        }
        return items
    }

    // MARK: Room

    /// Floor, walls and optional ceiling with normals facing into the room, paired with their albedo.
    /// Vertices sit on the radiosity patch grid, so bounce light varies across each face.
    static func roomParts(_ r: Room) -> [(Mesh, Float)] {
        Radiosity.faces(r).map { f in
            var pos: [V3] = [], idx: [UInt32] = []
            for j in 0...f.nv {
                for i in 0...f.nu { pos.append(f.origin + f.u * (Float(i) / Float(f.nu)) + f.v * (Float(j) / Float(f.nv))) }
            }
            let flip = simd_dot(simd_cross(f.u, f.v), f.normal) < 0, row = UInt32(f.nu + 1)
            for j in 0..<f.nv {
                for i in 0..<f.nu {
                    let a = UInt32(j) * row + UInt32(i), b = a + 1, c = a + row + 1, d = a + row
                    idx += flip ? [a, c, b, a, d, c] : [a, b, c, a, c, d]
                }
            }
            return (Mesh(positions: pos, normals: [V3](repeating: f.normal, count: pos.count), indices: idx), f.rho)
        }
    }

    /// Floor grid at 1 m over the room footprint.
    static func floorGrid(_ r: Room) -> Mesh {
        let w = Float(r.width) / 2, d = Float(r.depth) / 2, y: Float = 0.002
        var segs: [(V3, V3)] = []
        for x in stride(from: ceil(-w), through: w, by: 1) { segs.append((V3(x, y, -d), V3(x, y, d))) }
        for z in stride(from: ceil(-d), through: d, by: 1) { segs.append((V3(-w, y, z), V3(w, y, z))) }
        return Prim.lines(segs)
    }

    // MARK: Character

    /// The textured character (plus a plain seat when seated), else the mannequin.
    static func characterItems(_ m: Mannequin, _ c: Catalog) -> [DrawItem] {
        let pose = m.pose ?? "standing"
        guard let a = m.asset(c), let groups = a.groups(pose: pose) else {
            return [item(mannequinMesh(m), .diffuse(albedo: V3(repeating: Float(m.albedo))), both, shadow: true, bounce: true)]
        }
        let s = Float(m.heightScale ?? 1)
        let place = placement(m) * simd_float4x4(diagonal: SIMD4(s, s, s, 1))
        var items = groups.map { g in
            let mat = a.materials[g.material]
            var i = item(g.mesh.transformed(by: place), .diffuse(albedo: V3(repeating: 1)), both, shadow: true, bounce: true)
            i.maps = SurfaceMaps(albedo: a.folder.appending(path: mat.albedo), normal: mat.normal.map { a.folder.appending(path: $0) },
                                 alpha: mat.alpha)
            return i
        }
        if let h = a.poses[pose]?.seatHeight.map({ Float($0) * s }), h > 0 {
            let seat = Prim.box(size: V3(0.36 * s, h, 0.32 * s)).transformed(by: placement(m) * Prim.translation(V3(0, h / 2, -0.04 * s)))
            items.append(item(seat, .diffuse(albedo: V3(repeating: 0.12)), both, shadow: true, bounce: true))
        }
        return items
    }

    static func placement(_ m: Mannequin) -> simd_float4x4 {
        let yaw = Float(m.yawDeg) * .pi / 180
        let rot = simd_float4x4(columns: (SIMD4(cos(yaw), 0, -sin(yaw), 0), SIMD4(0, 1, 0, 0), SIMD4(sin(yaw), 0, cos(yaw), 0), SIMD4(0, 0, 0, 1)))
        return Prim.translation(f3(m.position)) * rot
    }

    // MARK: Mannequin

    /// 8-head figure built from capsules and spheres, scaled so its feet sit at y=0 and its top is exactly heightM.
    static func mannequinMesh(_ m: Mannequin) -> Mesh {
        let H = Float(m.heightM)
        func P(_ x: Float, _ y: Float, _ z: Float) -> V3 { V3(x, y, z) * H }
        var parts: [Mesh] = [
            Prim.sphere(center: P(0, 0.9375, 0), radius: 0.0625 * H),       // head, top at H
            Prim.capsule(from: P(0, 0.79, 0), to: P(0, 0.855, 0), radius: 0.032 * H),  // neck
            Prim.capsule(from: P(-0.10, 0.765, 0), to: P(0.10, 0.765, 0), radius: 0.033 * H),   // shoulders
            Prim.capsule(from: P(0, 0.52, 0), to: P(0, 0.72, 0), radius: 0.085 * H),   // torso
            Prim.capsule(from: P(0, 0.46, 0), to: P(0, 0.52, 0), radius: 0.09 * H),    // pelvis
        ]
        for side: Float in [-1, 1] {
            let shoulder = P(side * 0.11, 0.78, 0), elbow = P(side * 0.14, 0.58, 0), wrist = P(side * 0.16, 0.45, 0.02)
            parts += [
                Prim.capsule(from: shoulder, to: elbow, radius: 0.03 * H),
                Prim.capsule(from: elbow, to: wrist, radius: 0.025 * H),
                Prim.sphere(center: P(side * 0.165, 0.43, 0.02), radius: 0.035 * H),                  // hand
            ]
            let hip = P(side * 0.07, 0.48, 0), knee = P(side * 0.07, 0.27, 0), ankle = P(side * 0.07, 0.04, 0), toe = P(side * 0.07, 0.02, 0.12)
            parts += [
                Prim.capsule(from: hip, to: knee, radius: 0.05 * H),
                Prim.capsule(from: knee, to: ankle, radius: 0.035 * H),
                Prim.capsule(from: ankle, to: toe, radius: 0.03 * H),
            ]
        }
        let raw = Mesh.merged(parts)
        let minY = raw.positions.map { $0.y }.min() ?? 0, maxY = raw.positions.map { $0.y }.max() ?? H
        let s = H / (maxY - minY)
        // Uniform scale and lift so the figure spans exactly [0, heightM].
        let norm = simd_float4x4(columns: (SIMD4(s, 0, 0, 0), SIMD4(0, s, 0, 0), SIMD4(0, 0, s, 0), SIMD4(0, -minY * s, 0, 1)))
        return raw.transformed(by: placement(m) * norm)
    }

    // MARK: Stands

    /// C-stand (0.9 m footprint, two risers) or combo stand (1.2 m footprint, one riser), base at origin.
    /// The top of the riser is at headHeightM. Empty mesh for .none.
    static func standMesh(_ kind: StandKind, headHeightM: Double) -> Mesh {
        let H = Float(headHeightM)
        let foot: Float
        switch kind {
        case .cStand: foot = 0.45
        case .comboStand: foot = 0.6
        case .none: return Mesh(positions: [], normals: [], indices: [])
        }
        let hub = V3(0, 0.12, 0)
        var parts: [Mesh] = (0..<3).map { k in
            let a = Float(k) * 2 * .pi / 3 + .pi / 2
            return Prim.cylinder(from: V3(foot * cos(a), 0, foot * sin(a)), to: hub, radius: 0.015)
        }
        if kind == .cStand {
            let split = hub.y + (H - hub.y) * 0.5
            parts.append(Prim.cylinder(from: hub, to: V3(0, split, 0), radius: 0.02))
            parts.append(Prim.cylinder(from: V3(0, split, 0), to: V3(0, H, 0), radius: 0.016))
        } else {
            parts.append(Prim.cylinder(from: hub, to: V3(0, H, 0), radius: 0.025))
        }
        return Mesh.merged(parts)
    }

    // MARK: Fixtures

    /// Beam axis from yaw and tilt, shared with Photometry.renderLights via ViewMath.forward.
    static func lightForward(yawDeg: Double, tiltDeg: Double) -> V3 {
        f3(ViewMath.forward(yawDeg: yawDeg, tiltDeg: tiltDeg))
    }

    /// 50% beam angle: override, then the photometry resolve, then the kind default (spot 40, panel 110).
    static func beamDeg(_ l: LightInstance, _ f: FixtureSpec?, kind: FixtureKind) -> Double {
        if let o = l.beamDegOverride { return o }
        if let f {
            let b = Photometry.resolve(f, l).beamDeg
            if b > 0 { return b }
        }
        return kind == .panel ? 110 : 40
    }

    /// Panel size in metres from sizeMm; missing or invalid values use 300 x 300 mm (depth 100 mm), assumed.
    static func panelSizeM(_ f: FixtureSpec?) -> (w: Float, h: Float, d: Float) {
        let s = f?.sizeMm ?? []
        func dim(_ i: Int, _ def: Double) -> Float {
            if i < s.count, let v = s[i], v > 0 { return Float(v / 1000) }
            return Float(def / 1000)
        }
        return (dim(0, 300), dim(1, 300), dim(2, 100))
    }

    /// Cone generator lines and far rim circle to the given half angle.
    static func coneSegments(origin p: V3, forward f: V3, halfAngleDeg: Float, length L: Float) -> [(V3, V3)] {
        let fr = Prim.frame(origin: p, dir: f)
        let x = fr.columns.0.xyz3, z = fr.columns.2.xyz3
        let c = p + f * L, R = L * tan(halfAngleDeg * .pi / 180)
        let n = 32
        let rim = (0..<n).map { i -> V3 in
            let a = Float(i) / Float(n) * 2 * .pi
            return c + (x * cos(a) + z * sin(a)) * R
        }
        var segs: [(V3, V3)] = (0..<n).map { (rim[$0], rim[($0 + 1) % n]) }
        for i in 0..<4 {
            let a = Float(i) * .pi / 2
            segs.append((p, c + (x * cos(a) + z * sin(a)) * R))
        }
        return segs
    }

    // MARK: Camera

    /// Camera forward from ViewMath.forward; right and up from roll about the view axis.
    static func cameraBasis(_ rig: CameraRig) -> (fwd: V3, right: V3, up: V3) {
        let fwd = lightForward(yawDeg: rig.yawDeg, tiltDeg: rig.pitchDeg)
        let r = Float(rig.rollDeg) * .pi / 180
        let right0 = simd_normalize(simd_cross(fwd, V3(0, 1, 0)))
        let up0 = simd_cross(right0, fwd)
        return (fwd, right0 * cos(r) + up0 * sin(r), up0 * cos(r) - right0 * sin(r))
    }

    /// Body and lens, plus the frustum to the focus distance. Half-width is focusM * sensorW / (2 * focal),
    /// which equals focusM * tan(hFOV/2) with hFOV = 2 atan(sensorW / 2f).
    static func cameraGizmos(_ rig: CameraRig, sensor: SensorMode) -> (body: Mesh, frustum: Mesh) {
        let (fwd, right, up) = cameraBasis(rig)
        let p = f3(rig.position)
        let body = Prim.box(size: V3(0.12, 0.09, 0.1))
            .transformed(by: Prim.affine(x: right, y: up, z: fwd, origin: p - fwd * 0.05))
        let lens = Prim.cylinder(from: p, to: p + fwd * 0.12, radius: 0.035)
        let hw = Float(rig.focusM * sensor.widthMm / (2 * rig.focalMm))
        let hh = Float(rig.focusM * sensor.heightMm / (2 * rig.focalMm))
        let c = p + fwd * Float(rig.focusM)
        let k = [c + right * hw + up * hh, c - right * hw + up * hh, c - right * hw - up * hh, c + right * hw - up * hh]
        var segs: [(V3, V3)] = k.map { (p, $0) }
        for i in 0..<4 { segs.append((k[i], k[(i + 1) % 4])) }
        return (Mesh.merged([body, lens]), Prim.lines(segs))
    }

    static func f3(_ d: SIMD3<Double>) -> V3 { V3(Float(d.x), Float(d.y), Float(d.z)) }
}
