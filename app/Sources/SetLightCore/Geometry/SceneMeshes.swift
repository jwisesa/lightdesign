import Foundation
import simd

// Scene geometry for both views. Units: metres. Lines (gizmos) are thirdEye-only.
// ponytail: fixed tessellation, no LOD. Fixture heads are in FixtureShapes.swift.
public enum SceneMeshes {
    private static let both: Set<ViewKind> = [.monitor, .thirdEye], eye: Set<ViewKind> = [.thirdEye]

    private static func item(_ m: Mesh, _ mat: Material, _ views: Set<ViewKind>, shadow: Bool, bounce: Bool = false) -> DrawItem {
        DrawItem(mesh: m, transform: matrix_identity_float4x4, material: mat, views: views, castsShadow: shadow, receivesBounce: bounce)
    }

    public static func build(_ s: SceneDocument, _ c: Catalog) -> [DrawItem] {
        build(static: s, c) + s.visibleProps.flatMap { build(prop: $0, c) } + s.visibleLights.flatMap { build(light: $0, c) }
            + s.visibleGrips.flatMap { build(grip: $0, c) }
    }

    /// Everything that does not depend on a light: room, character, camera gizmos, grid.
    /// `characters`: false when the caller builds and caches them itself.
    public static func build(static s: SceneDocument, _ c: Catalog, characters: Bool = true) -> [DrawItem] {
        let paint = s.room.cycColor.flatMap { $0.count == 3 ? V3(Float($0[0]), Float($0[1]), Float($0[2])) : nil }
        func painted(_ wall: Int) -> V3? { s.room.cyc?.contains(wall) == true ? paint : nil }
        func tint(_ c: [Double]?, _ albedo: Double) -> V3? { s.room.tinted(c, albedo: albedo).map { V3(Float($0.x), Float($0.y), Float($0.z)) } }
        let wallTint = tint(s.room.wallColor, s.room.wallAlbedo)
        let walls = !s.isHidden(.room) && s.room.invisible != true
        var items = (walls ? roomSurfaces(s.room) : []).map { surface in
            var colour = surface.colour ?? V3(repeating: surface.rho)
            let m = surface.finish.flatMap { f in c.materials.first { $0.id == f.material } }, maps = m?.maps
            if maps != nil, let mean = m?.mean { colour /= V3(Float(mean[0]), Float(mean[1]), Float(mean[2])) }   // times the picture this is the finish's colour
            var it = item(surface.mesh, .diffuse(albedo: colour), both, shadow: false, bounce: true)
            it.isShell = true
            it.maps = maps
            if let r = m?.roughness { it.surface = .gloss(roughness: Float(r)) }
            return it
        }
        for (sel, m) in characters ? s.posedCast(c) : [] where !s.isHidden(sel) { items += characterItems(m, c) }
        if walls {
            // after the room faces and the character, which tests find by index
            items += (s.room.cyc ?? []).map {
                item(coveMesh(s.room, wall: $0), .diffuse(albedo: painted($0) ?? s.room.finish(wall: $0, left: true).map { V3($0.colour) } ?? wallTint ?? V3(repeating: Float(s.room.wallAlbedo))), both, shadow: false, bounce: true)
            }
            // door finish: reflectance ASSUMED
            items += s.room.doors.flatMap { w in
                s.room.sides(of: w).map { item(windowMesh(s.room, w, $0), .diffuse(albedo: V3(repeating: 0.3)), both, shadow: false) }
            }
            if let L = s.room.skyLuminance, L > 0, !s.openWindows {
                let rgb = f3(Colorimetry.rgb(cctK: s.room.daylight?.cctSky ?? Photometry.skyCct))
                items += s.room.panes.enumerated().map { n, w in
                    var it = item(windowMesh(s.room, w), .emissive(nits: Float(L), rgb: rgb), both, shadow: false)
                    it.lightId = Photometry.windowId(n)
                    return it
                }
            }
        }
        if walls, s.openWindows || (s.room.skyLuminance ?? 0) > 0 {   // a dark window is no window
            // painted wood, reflectance ASSUMED. For the eye only: neither the window's light nor the sun is held back by it
            items += s.room.panes.map { w in
                var it = item(windowFrame(s.room, w), .diffuse(albedo: V3(repeating: 0.6)), both, shadow: false)
                it.isHead = true
                let at = s.room.centre(of: w)
                (it.inward, it.cubeCentre) = (f3(at.inward), f3(at.position + at.inward * 0.1))
                return it
            }
        }
        if c.body(s.camera) != nil, !s.isHidden(.camera) {
            let shape = c.cameraShape(s.camera)
            let g = cameraGizmos(s.camera, sensor: c.imageSensor(s.camera), shape: shape)
            // on a support the rig stands on the set and casts shadows; without one it is a marker, as before
            let real = s.camera.supportKind != nil
            for (mesh, albedo) in [(g.body, Float(0.08))] + CameraShapes.support(s, shape) {
                var it = item(mesh, .diffuse(albedo: V3(repeating: albedo)), eye, shadow: real)
                it.isCameraRig = real
                items.append(it)
            }
            var frustum = item(g.frustum, .overlay(rgb: V3(repeating: 0.8)), eye, shadow: false)
            frustum.isGizmo = true
            items.append(frustum)
        }
        // the cameras not looked through: body and support only, as markers
        if !s.isHidden(.camera) {
            for rig in s.otherCameras ?? [] where c.body(rig) != nil {
                var other = s
                other.camera = rig
                let shape = c.cameraShape(rig)
                let body = cameraGizmos(rig, sensor: c.imageSensor(rig), shape: shape).body
                for (mesh, albedo) in [(body, Float(0.08))] + CameraShapes.support(other, shape) {
                    items.append(item(mesh, .diffuse(albedo: V3(repeating: albedo)), eye, shadow: false))
                }
            }
        }
        items.append(item(floorGrid(s.room), .overlay(rgb: V3(repeating: 0.35)), eye, shadow: false))
        return items
    }

    /// One light's stand, head and beam cone.
    public static func build(light l: LightInstance, _ c: Catalog) -> [DrawItem] {
        var items: [DrawItem] = []
        func add(_ m: Mesh, _ mat: Material, _ views: Set<ViewKind>, shadow: Bool) {
            var it = item(m, mat, views, shadow: shadow)
            it.isHead = !shadow
            if case .emissive = mat { it.lightId = l.id }
            items.append(it)
        }
        let fixture = c.fixtures.first { $0.id == l.fixtureId }
        let kind = FixtureKind(kindString: fixture?.kind ?? "spot")
        let p = f3(l.position)
        let f = lightForward(yawDeg: l.yawDeg, tiltDeg: l.tiltDeg)
        let resolved = fixture.map { Photometry.resolve($0, l, c.modifiers) }
        let rgb = f3(resolved?.rgb ?? Colorimetry.rgb(cctK: Photometry.cct(l, nil)))

        // Heads. They do not cast shadows: a head at the light origin would occlude its own light.
        // lens glow is a visual cue, not photometry; dark when the fixture has no output
        let on = (resolved?.candela ?? 0) > 0
        let lens = Material.emissive(nits: on && l.dimmer > 0 ? 60 : 0, rgb: rgb)
        let yaw = Float(l.yawDeg) * .pi / 180
        let right = V3(cos(yaw), 0, sin(yaw))
        let attached = (l.modifierIds ?? []).compactMap(c.modifier)
        // a softbox face sits at the light origin, so the head moves back behind it
        let setBack = softboxDepth(attached)
        let place = Prim.affine(x: right, y: simd_cross(right, f), z: f, origin: p - f * setBack)
        let headFront = FixtureShape.size(fixture).m.z / 2
        if l.stand != .none {   // under the head, which a softbox pushes back
            let top = p - f * setBack
            let spec = c.stand(for: l)
            let m: Mesh
            let sp = FixtureShape.standPoint(fixture, tiltDeg: Float(l.tiltDeg))
            let foot = top + right * sp.x + simd_cross(right, f) * sp.y + f * sp.z
            if let spec, spec.isBoom {
                m = boomMesh(spec, head: foot, yawDeg: l.yawDeg, arm: Float(l.boomArm(spec)))
            } else {
                m = standMesh(l.stand, headHeightM: Double(max(foot.y, 0.2)), spec: spec)
                    .transformed(by: Prim.translation(V3(foot.x, 0, foot.z)))
            }
            add(m, .diffuse(albedo: V3(repeating: 0.2)), both, shadow: true)
        }
        for part in modifierParts(attached, headRadius: min(FixtureShape.size(fixture).m.x, FixtureShape.size(fixture).m.y) * 0.5,
                                  headFront: headFront) {
            let mat: Material = switch part.role {
            case .body: .diffuse(albedo: V3(repeating: 0.04))
            case .metal: .diffuse(albedo: V3(repeating: 0.1))
            case .face: lens
            case .accent: .diffuse(albedo: FixtureShape.accent(fixture))
            case .silver: .diffuse(albedo: V3(repeating: 0.45))
            }
            add(part.mesh.transformed(by: Prim.affine(x: right, y: simd_cross(right, f), z: f, origin: p)), mat, both, shadow: false)
        }
        for part in FixtureShape.parts(fixture, tiltDeg: Float(l.tiltDeg)) {
            let mat: Material = switch part.role {
            // black powder coat and dark metal (ASSUMED albedos)
            case .body: .diffuse(albedo: V3(repeating: 0.04))
            case .metal: .diffuse(albedo: V3(repeating: 0.1))
            case .face: lens
            case .accent: .diffuse(albedo: FixtureShape.accent(fixture))
            case .silver: .diffuse(albedo: V3(repeating: 0.45))
            }
            add(part.mesh.transformed(by: place), mat, both, shadow: false)
        }

        // Beam gizmo to the 50% angle, third eye only.
        let beam = Float(beamDeg(l, fixture, kind: resolved?.kind ?? kind, modifiers: c.modifiers))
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
    static func roomParts(_ r: Room) -> [(Mesh, Float)] { roomSurfaces(r).map { ($0.mesh, $0.rho) } }

    /// The bounce's own faces, one mesh each for the floor (part 0), every wall (1 + its number) and the ceiling (-1).
    /// A part with several finishes has a mesh for each.
    static func roomSurfaces(_ r: Room) -> [(mesh: Mesh, rho: Float, part: Int, colour: V3?, finish: Finish?)] {
        struct Key: Hashable { var part: Int, finish: Finish? }
        var keys: [Key] = [], groups: [Key: [Radiosity.Face]] = [:]
        for f in Radiosity.faces(r) {
            let k = Key(part: f.part, finish: f.finish)
            if groups[k] == nil { keys.append(k) }
            groups[k, default: []].append(f)
        }
        return keys.map { k in
            let mine = groups[k]!
            return (mine.count == 1 ? mesh(of: mine[0]) : .merged(mine.map(mesh)), mine[0].rho, k.part, mine[0].colour, k.finish)
        }
    }

    private static func mesh(of f: Radiosity.Face) -> Mesh {
        var pos: [V3] = [], idx: [UInt32] = []
        for j in 0...f.nv {
            let u = f.u + f.skew * (Float(j) / Float(f.nv))
            for i in 0...f.nu { pos.append(f.origin + u * (Float(i) / Float(f.nu)) + f.v * (Float(j) / Float(f.nv))) }
        }
        // half the skew: a triangle has no u at one end
        let flip = simd_dot(simd_cross(f.u + f.skew / 2, f.v), f.normal) < 0, row = UInt32(f.nu + 1)
        for j in 0..<f.nv {
            for i in 0..<f.nu {
                let a = UInt32(j) * row + UInt32(i), b = a + 1, c = a + row + 1, d = a + row
                idx += flip ? [a, c, b, a, d, c] : [a, b, c, a, c, d]
            }
        }
        var out = Mesh(positions: pos, normals: [V3](repeating: f.normal, count: pos.count), indices: idx)
        if let tile = f.finish.flatMap({ SurfaceMaterial.of($0.material)?.tileM }) {
            // laid out from the set's origin and from the floor up, so it runs on from one face to the next
            let along = simd_cross(V3(0, 1, 0), f.normal), k = 1 / Float(tile)
            out.uvs = pos.map { abs(f.normal.y) > 0.5 ? SIMD2($0.x, $0.z) * k : SIMD2(simd_dot($0, along), -$0.y) * k }
        }
        return out
    }

    /// Floor grid at 1 m over the room footprint.
    static func floorGrid(_ r: Room) -> Mesh {
        let b = r.bounds, lo = SIMD2<Float>(b.min), hi = SIMD2<Float>(b.max), y: Float = 0.002
        var segs: [(V3, V3)] = []
        for x in stride(from: ceil(lo.x), through: hi.x, by: 1) { segs.append((V3(x, y, lo.y), V3(x, y, hi.y))) }
        for z in stride(from: ceil(lo.y), through: hi.y, by: 1) { segs.append((V3(lo.x, y, z), V3(hi.x, y, z))) }
        return Prim.lines(segs)
    }

    // MARK: Window and cove

    /// A quad 5 mm inside its wall.
    static func windowMesh(_ r: Room, _ w: Window, _ side: (position: SIMD3<Double>, inward: SIMD3<Double>)? = nil) -> Mesh {
        let at = side ?? r.centre(of: w), n = f3(at.inward)
        let p = f3(at.position) + n * 0.005
        let u = f3(r.along(w.wall)) * Float(w.widthM / 2), v = V3(0, Float(w.heightM / 2), 0)
        let flip = simd_dot(simd_cross(u, v), n) < 0
        return Mesh(positions: [p - u - v, p + u - v, p + u + v, p - u + v], normals: [n, n, n, n],
                    indices: flip ? [0, 2, 1, 0, 3, 2] : [0, 1, 2, 0, 2, 3])
    }

    /// Casing round the opening, a sash in three above 1.3 m wide and a rail above 1.2 m high. Sizes ASSUMED.
    static func windowFrame(_ r: Room, _ w: Window) -> Mesh {
        let at = r.centre(of: w), n = f3(at.inward), p = f3(at.position)
        let W = Float(w.widthM), H = Float(w.heightM)
        // the bars are symmetric, so either way along the wall will do
        let side = simd_cross(V3(0, 1, 0), n), turn = Prim.affine(x: side, y: V3(0, 1, 0), z: n, origin: .zero)
        func bar(_ x: Float, _ y: Float, _ wide: Float, _ high: Float, _ deep: Float) -> Mesh {
            Prim.box(size: V3(wide, high, deep)).transformed(by: Prim.translation(p + side * x + V3(0, y, 0) + n * (deep / 2)) * turn)
        }
        let rim = min(0.06, W / 6, H / 6), thin = rim * 0.6
        var bars = [bar(-W / 2, 0, rim, H + rim, 0.05), bar(W / 2, 0, rim, H + rim, 0.05),
                    bar(0, H / 2, W - rim, rim, 0.05), bar(0, -H / 2, W - rim, rim, 0.05)]
        if W > 1.3 { bars += [-W / 6, W / 6].map { bar($0, 0, thin, H - rim, 0.03) } }
        if H > 1.2 { bars.append(bar(0, H * 0.2, W - rim, thin, 0.025)) }
        return .merged(bars)
    }

    /// Quarter-round sweep from floor to wall, radius 0.6 m (assumed), mitred where two coves meet. Visual only.
    static func coveMesh(_ r: Room, wall: Int) -> Mesh {
        let size = r.boundsSize, H = r.wallList.indices.contains(wall) ? r.height(ofWall: wall) : r.height
        let radius = Float(min(0.6, min(size.x, size.y) / 2, H))
        /// Every wall face with floor before it: start and end, the way along it and into the room.
        let faces = r.shell.pieces.filter { !$0.wild }.flatMap { p -> [(wall: Int, area: Int, a: SIMD2<Double>, b: SIMD2<Double>, d: SIMD2<Double>, n: SIMD2<Double>)] in
            [(p.areas.0, p.left0, p.left1, 1.0), (p.areas.1, p.right0, p.right1, -1.0)].compactMap { k, a, b, s in
                guard let k, simd_distance(a, b) > 1e-3 else { return nil }
                let d = r.wallList[p.wall].direction
                return (p.wall, k, a, b, d, SIMD2(-d.y, d.x) * s)
            }
        }
        let coves = Set(r.cyc ?? [])
        /// How much sooner the sweep ends per metre it stands off the wall, where the next wall round has a cove too.
        func mitre(_ f: (wall: Int, area: Int, a: SIMD2<Double>, b: SIMD2<Double>, d: SIMD2<Double>, n: SIMD2<Double>), _ corner: SIMD2<Double>, _ away: SIMD2<Double>) -> Float {
            for g in faces where g.wall != f.wall && g.area == f.area && coves.contains(g.wall) {
                guard let out = simd_distance(g.a, corner) < 1e-3 ? g.d : simd_distance(g.b, corner) < 1e-3 ? -g.d : nil else { continue }
                let c = simd_dot(away, out)
                return Float((max(1 + c, 0) / max(1 - c, 1e-3)).squareRoot() * (simd_dot(out, f.n) < 0 ? -1 : 1))
            }
            return 0
        }
        return .merged(faces.filter { $0.wall == wall }.map { f in
            let long = Float(simd_distance(f.a, f.b)), low = mitre(f, f.a, f.d), high = mitre(f, f.b, -f.d)
            let arcs = 8, spans = max(1, Int((long / 0.4).rounded()))
            let foot = V3(Float(f.a.x), 0, Float(f.a.y)), d = V3(Float(f.d.x), 0, Float(f.d.y)), inward = V3(Float(f.n.x), 0, Float(f.n.y))
            var pos: [V3] = [], nrm: [V3] = [], idx: [UInt32] = []
            for i in 0...spans {
                for k in 0...arcs {
                    let a = Float(k) / Float(arcs) * .pi / 2
                    let inset: Float = radius * (1 - sin(a)), y: Float = radius * (1 - cos(a))
                    let from = low * inset, to = long - high * inset
                    let n = inward * sin(a) + V3(0, cos(a), 0)
                    pos.append(foot + d * (from + (to - from) * Float(i) / Float(spans)) + inward * inset + V3(0, y, 0) + n * 0.002)   // clear of the floor and wall it covers
                    nrm.append(n)
                }
            }
            let row = UInt32(arcs + 1)
            for i in 0..<spans {
                for k in 0..<arcs {
                    let a = UInt32(i) * row + UInt32(k)
                    idx += [a, a + row, a + row + 1, a, a + row + 1, a + 1]
                }
            }
            return Mesh(positions: pos, normals: nrm, indices: idx)
        })
    }

    // MARK: Props

    static func placement(_ p: PropInstance) -> simd_float4x4 {
        placement(Mannequin(yawDeg: p.yawDeg, position: p.position))
    }

    /// Model units to world for an imported model. The turned model is centred on the position with its
    /// lowest point on the floor, then lifted.
    static func modelTransform(_ p: PropInstance, _ model: ImportedModel, path: String) -> simd_float4x4 {
        let s = Float(p.scale ?? 1)
        var m = placement(p)
        if let lift = p.lift { m = m * Prim.translation(V3(0, Float(lift), 0)) }
        m = m * simd_float4x4(diagonal: SIMD4(s, s, s, 1))
        if let q = p.rotation {
            let b = model.bounds(turned: q, path: path)
            m = m * Prim.translation(V3(Float(-(b.min.x + b.max.x) / 2), Float(-b.min.y), Float(-(b.min.z + b.max.z) / 2)))
                * simd_float4x4(simd_quatf(vector: SIMD4<Float>(q.vector)))
        }
        return m
    }

    /// The bounding box as a mesh: picking, framing, and the stand-in when the files are missing.
    static func propBox(_ p: PropInstance, _ c: Catalog) -> Mesh {
        let size = f3(c.propSize(p))
        // a lifted scan's box follows it
        let lift = Float(p.lift ?? 0)
        return Prim.box(size: size).transformed(by: placement(p) * Prim.translation(V3(0, Float(p.backdrop?.bottomM ?? 0) + lift + size.y / 2, 0)))
    }

    /// One piece of furniture. Bounce reaches it through an ambient cube, not per vertex.
    public static func build(prop p: PropInstance, _ c: Catalog) -> [DrawItem] {
        let centre = f3(p.position) + V3(0, Float(c.propSize(p).y / 2 + (p.lift ?? 0)), 0)
        var items: [DrawItem]
        // imports are lifted by modelTransform, the box by propBox
        let lifted = Prim.translation(V3(0, Float(p.lift ?? 0), 0)) * placement(p)
        if let b = p.backdrop {
            return [backdropItem(p, b)]
        } else if let g = c.gearItem(p.asset) {
            // ASSUMED albedos: wood, black fabric, bare metal
            let albedo: Float = switch g.kind { case .applebox: 0.35; case .sandbag: 0.05; case .track, .tripod: 0.2; case .dolly: 0.1; case .ladder: 0.4 }
            items = [item(gearMesh(kind: g.kind, size: f3(g.size)).transformed(by: lifted), .diffuse(albedo: V3(repeating: albedo)), both, shadow: true)]
        } else if let a = c.prop(p.asset), let groups = a.groups() {
            items = groups.map { g in
                let mat = a.materials[g.material]
                var i = item(g.mesh.transformed(by: lifted), .diffuse(albedo: V3(repeating: 1)), both, shadow: true)
                i.maps = SurfaceMaps(albedo: a.folder.appending(path: mat.albedo), normal: mat.normal.map { a.folder.appending(path: $0) },
                                     alpha: mat.alpha)
                return i
            }
        } else if let path = ImportedModel.path(p.asset), let model = ImportedModel.cached(path) {
            // placed by the item's transform: a drag does not rewrite the vertices
            let place = modelTransform(p, model, path: path)
            items = model.parts.map { part in
                // emissive factor: glows (no light is cast on the set); a textured part stays lit, since one surface has one material
                var mat = Material.diffuse(albedo: part.albedo)
                if let e = part.emissive, part.texture == nil { mat = .emissive(nits: ImportedModel.emissiveNits, rgb: e) }
                var i = item(part.mesh, mat, both, shadow: model.proxy == nil)
                i.transform = place
                i.image = part.texture
                i.imageNormal = part.normal
                return i
            }
            if let proxy = model.proxy {   // seen by no view, only by the shadow passes
                var i = item(proxy, .diffuse(albedo: V3(repeating: 0.5)), [], shadow: true)
                i.transform = place
                items.append(i)
            }
        } else {
            items = [item(propBox(p, c), .diffuse(albedo: V3(repeating: 0.25)), both, shadow: true)]   // assumed grey
        }
        for i in items.indices { items[i].cubeCentre = centre }
        return items
    }

    // MARK: Grip gear

    /// Standing on the floor, centred, inside `size` (w, h, d).
    static func gearMesh(kind: GearItem.Kind, size s: V3) -> Mesh {
        let w = s.x, h = s.y, d = s.z
        func box(_ size: V3, _ at: V3) -> Mesh { Prim.box(size: size).transformed(by: Prim.translation(at)) }
        func rod(_ a: V3, _ b: V3, _ r: Float) -> Mesh { Prim.cylinder(from: a, to: b, radius: r) }
        let sides: [Float] = [-1, 1]
        switch kind {
        case .applebox:
            return box(s, V3(0, h / 2, 0))
        case .sandbag:
            let r = min(h / 2, d / 4)
            return .merged(sides.map { Prim.capsule(from: V3(-w / 2 + r, r, $0 * (d / 2 - r)), to: V3(w / 2 - r, r, $0 * (d / 2 - r)), radius: r) })
        case .track:
            let gauge: Float = 0.62   // ASSUMED rail centres
            let rails = sides.map { rod(V3($0 * gauge / 2, h - 0.02, -d / 2), V3($0 * gauge / 2, h - 0.02, d / 2), 0.02) }
            let count = max(1, Int(((d - 0.06) / 0.6).rounded(.up)))
            return .merged(rails + (0...count).map { box(V3(w, h - 0.04, 0.06), V3(0, (h - 0.04) / 2, -d / 2 + 0.03 + (d - 0.06) * Float($0) / Float(count))) })
        case .dolly:
            let r = (h - 0.06) / 2
            let wheels = sides.flatMap { x in sides.map { z in rod(V3(x * w / 2, r, z * (d / 2 - r)), V3(x * (w / 2 - 0.06), r, z * (d / 2 - r)), r) } }
            return .merged([box(V3(w, 0.06, d), V3(0, h - 0.03, 0))] + wheels)
        case .tripod:
            let apex = V3(0, h - 0.1, 0)
            let legs = (0..<3).map { k -> Mesh in
                let a = Float(k) * 2 * .pi / 3
                return rod(V3(sin(a) * w / 2, 0, cos(a) * d / 2), apex, 0.018)
            }
            return .merged(legs + [box(V3(0.12, 0.1, 0.12), V3(0, h - 0.05, 0))])
        case .ladder:
            let x = w / 2 - 0.02
            let rails = sides.flatMap { sx in sides.map { sz in rod(V3(sx * x, 0, sz * (d / 2 - 0.02)), V3(sx * x, h - 0.02, 0), 0.02) } }
            let rungs = stride(from: Float(0.3), to: h - 0.1, by: 0.3).map { y in
                let z = (d / 2 - 0.02) * (1 - y / (h - 0.02))
                return rod(V3(-x, y, z), V3(x, y, z), 0.015)
            }
            return .merged(rails + rungs)
        }
    }

    private static func backdropItem(_ p: PropInstance, _ b: Backdrop) -> DrawItem {
        let w = Float(b.widthM / 2), lo = Float(b.bottomM), hi = Float(b.bottomM + b.heightM)
        var mesh = Mesh(positions: [V3(-w, lo, 0), V3(w, lo, 0), V3(w, hi, 0), V3(-w, hi, 0)], normals: [V3](repeating: V3(0, 0, 1), count: 4),
                        indices: [0, 1, 2, 0, 2, 3])
        mesh.uvs = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
        let image = Backdrop.path(p.asset).flatMap(BackdropImage.cached)
        let white = V3(repeating: image == nil ? 0.18 : 1)   // a missing file is a grey sheet
        // a translight casts no shadow, or it would black out the sun behind the window it hangs outside
        var i = item(mesh, b.whiteNits.map { .emissive(nits: Float($0), rgb: white) } ?? .diffuse(albedo: white * Float(b.gain)), both, shadow: b.nits == nil)
        i.transform = placement(p)
        i.image = image?.texture
        if b.nits != nil, b.lightsSet == true { i.lightId = p.id }
        if b.nits == nil { i.cubeCentre = f3(p.position) + V3(0, (lo + hi) / 2, 0) }
        return i
    }

    // MARK: Character

    /// The textured character (plus a plain seat when seated on nothing), else the mannequin.
    public static func characterItems(_ m: Mannequin, _ c: Catalog) -> [DrawItem] {
        let a = m.asset(c)
        var pose = m.effectivePose(a)
        let skin = a.flatMap(Skin.load)
        if skin == nil, m.step != nil, a?.poses["walk"] != nil { pose = "walk" }
        guard let a, let baked = a.groups(pose: pose) else {
            var items = [item(mannequinMesh(m), .diffuse(albedo: V3(repeating: Float(m.albedo))), both, shadow: true, bounce: true)]
            if m.isSeated, m.seatProp == nil { items.append(standInSeat(m, height: Float(m.seatHeight(c)), scale: Float(m.heightM / 1.75))) }
            return items
        }
        let s = Float((m.heightScale ?? 1) * a.fit), w = s * Float(m.build ?? 1)
        let place = placement(m) * simd_float4x4(diagonal: SIMD4(w, s, w, 1))
        let face = a.poses[pose].map { V3(Float($0.face[0]), Float($0.face[1]), Float($0.face[2])) }
        // a skinned character leaves its baked meshes only to walk, change pose or turn the head
        var groups = baked, skinned = false
        if let skin, let request = request(m, a, skin, pose: pose, width: w), request != Skin.Request(from: pose, to: pose), let bent = skin.groups(a, request) {
            (groups, skinned) = (bent, true)
        }
        var items = groups.map { g in
            let mat = a.materials[g.material]
            // the eye textures read blood red at exposure: pulled towards brown-grey (chosen by eye, ASSUMED)
        let tone = mat.name == "eyes" ? SIMD3<Float>(0.85, 1.1, 1.1) : mat.skin == true && mat.name != "scan" ? (m.skinTone ?? a.skinTone)?.factor : nil   // "scan": skin and clothes in one
            var mesh = g.mesh
            if skin == nil, m.step == 2 {   // the other leg: the walking mesh seen in a mirror
                mesh.positions = mesh.positions.map { SIMD3(-$0.x, $0.y, $0.z) }
                mesh.normals = mesh.normals.map { SIMD3(-$0.x, $0.y, $0.z) }
                for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) { mesh.indices.swapAt(t + 1, t + 2) }
            }
            if !skinned, let face, let turn = m.lookYawDeg, turn != 0 { mesh = turnHead(mesh, face: face, yawDeg: Float(turn)) }
            var i = item(mesh.transformed(by: place), .diffuse(albedo: tone ?? V3(repeating: 1)), both, shadow: true, bounce: true)
            i.maps = SurfaceMaps(albedo: a.folder.appending(path: mat.albedo), normal: mat.normal.map { a.folder.appending(path: $0) },
                                 alpha: mat.alpha)
            // ASSUMED mask unless the manifest says: "head" materials are skin; body textures mix skin and cloth. Hair cards stay matte.
            // eyes are wet: a sharp highlight is what makes them look alive
            i.surface = mat.name == "eyes" ? .gloss(roughness: 0.08)
                : mat.skin ?? mat.name.contains("head") ? .skin : mat.alpha ? .matte : .gloss(roughness: 0.6)
            return i
        }
        if m.isSeated, m.seatProp == nil, let h = a.poses[pose]?.seatHeight.map({ Float($0) * s }), h > 0 {
            items.append(standInSeat(m, height: h, scale: s))
        }
        return items
    }

    /// What the skeleton is asked for. A plain request of one pose is that pose's baked mesh.
    static func request(_ m: Mannequin, _ a: CharacterAsset, _ skin: Skin, pose: String, width: Float) -> Skin.Request? {
        var r = Skin.Request(from: pose, to: pose, lookDeg: Float(m.lookYawDeg ?? 0))
        if let next = m.nextPose(a), next.name != pose { (r.to, r.blend) = (next.name, Float(next.blend)) }
        if let motion = m.motion {
            if motion.walk > 0, !m.isSeated {
                // the stride is in the mesh's own units, so the distance is too: planted feet then stay put
                let cycle = Skin.cycleLegs * skin.legLength * width
                (r.walk, r.walkCycles) = (Float(motion.walk) * (1 - r.blend), Float(motion.walkM) / cycle)
                if r.from == "walk" { r.from = "standing" }
                if r.to == "walk" { r.to = "standing" }
            }
            (r.march, r.marchCycles) = (Float(motion.march), Float(motion.marchCycles))
        }
        guard skin.poses[r.from] != nil, skin.poses[r.to] != nil else { return nil }
        (r.bend, r.face) = ((m.bend ?? [:]).mapValues(Float.init), (m.face ?? [:]).mapValues(Float.init))
        return r
    }

    private static func standInSeat(_ m: Mannequin, height h: Float, scale s: Float) -> DrawItem {
        let seat = Prim.box(size: V3(0.36 * s, h, 0.32 * s)).transformed(by: placement(m) * Prim.translation(V3(0, h / 2, -0.04 * s)))
        return item(seat, .diffuse(albedo: V3(repeating: 0.12)), both, shadow: true, bounce: true)
    }

    // ponytail: the meshes have no skeleton, so a head turn is a soft vertex rotation above the neck (yaw only; long hair
    // and a hand held at face height can shear). Neck position below the face point is ASSUMED. Skinned meshes would fix it.
    static func turnHead(_ mesh: Mesh, face: V3, yawDeg: Float) -> Mesh {
        var out = mesh
        let pivot = V3(face.x, face.y - 0.13, face.z - 0.10)
        func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
        for i in out.positions.indices {
            let p = out.positions[i] - pivot
            let w = smooth(-0.05, 0.05, p.y) * (1 - smooth(0.18, 0.26, (p.x * p.x + p.z * p.z).squareRoot()))
            guard w > 0 else { continue }
            let a = yawDeg * .pi / 180 * w, c = cos(a), s = sin(a)
            func turn(_ v: V3) -> V3 { V3(v.x * c + v.z * s, v.y, -v.x * s + v.z * c) }
            out.positions[i] = pivot + turn(p)
            out.normals[i] = turn(out.normals[i])
        }
        return out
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
        let pose = m.pose ?? "standing"
        // seated: hips drop by 0.21 of the height, thighs forward
        let drop: Float = m.isSeated ? 0.21 : 0
        var parts: [Mesh] = [
            Prim.sphere(center: P(0, 0.9375, 0), radius: 0.0625 * H),       // head, top at H
            Prim.capsule(from: P(0, 0.79, 0), to: P(0, 0.855, 0), radius: 0.032 * H),  // neck
            Prim.capsule(from: P(-0.10, 0.765, 0), to: P(0.10, 0.765, 0), radius: 0.033 * H),   // shoulders
            Prim.capsule(from: P(0, 0.52, 0), to: P(0, 0.72, 0), radius: 0.085 * H),   // torso
            Prim.capsule(from: P(0, 0.46, 0), to: P(0, 0.52, 0), radius: 0.09 * H),    // pelvis
        ]
        if drop > 0 { parts = parts.map { $0.transformed(by: Prim.translation(P(0, -drop, 0))) } }
        for side: Float in [-1, 1] {
            let shoulder = P(side * 0.11, 0.78 - drop, 0)
            var elbow = P(side * 0.14, 0.58 - drop, 0), wrist = P(side * 0.16, 0.45 - drop, 0.02)
            // the right hand (side -1) gestures or points
            if side < 0, pose == "talk" || pose == "seated_talk" { wrist = P(side * 0.12, 0.66 - drop, 0.15) }
            if side < 0, pose == "point" { (elbow, wrist) = (P(side * 0.12, 0.77, 0.19), P(side * 0.12, 0.77, 0.34)) }
            if m.isSeated, wrist.y < P(0, 0.5 - drop, 0).y { wrist = P(side * 0.09, 0.32, 0.17) }
            parts += [
                Prim.capsule(from: shoulder, to: elbow, radius: 0.03 * H),
                Prim.capsule(from: elbow, to: wrist, radius: 0.025 * H),
                Prim.sphere(center: wrist + P(side * 0.005, -0.02, 0), radius: 0.035 * H),                  // hand
            ]
            let stride: Float = pose == "walk" ? side * 0.12 : 0
            let hip = P(side * 0.07, 0.48 - drop, 0)
            let knee = m.isSeated ? P(side * 0.07, 0.27, 0.22) : P(side * 0.07, 0.27, stride / 2)
            let ankle = m.isSeated ? P(side * 0.07, 0.04, 0.22) : P(side * 0.07, 0.04, stride)
            let toe = ankle + P(0, -0.02, 0.12)
            parts += [
                Prim.capsule(from: hip, to: knee, radius: 0.05 * H),
                Prim.capsule(from: knee, to: ankle, radius: 0.035 * H),
                Prim.capsule(from: ankle, to: toe, radius: 0.03 * H),
            ]
        }
        let raw = Mesh.merged(parts)
        let minY = raw.positions.map { $0.y }.min() ?? 0, maxY = raw.positions.map { $0.y }.max() ?? H
        let s = m.isSeated ? 1 : H / (maxY - minY)
        // Uniform scale and lift so the figure spans exactly [0, heightM].
        let norm = simd_float4x4(columns: (SIMD4(s, 0, 0, 0), SIMD4(0, s, 0, 0), SIMD4(0, 0, s, 0), SIMD4(0, -minY * s, 0, 1)))
        return raw.transformed(by: placement(m) * norm)
    }

    // MARK: Stands

    /// C-stand: turtle base, legs joining at three heights, three telescoping risers. Combo: braced legs, two risers.
    /// Base at the origin; the top is at headHeightM, held inside the stand's own range. Tube sizes ASSUMED. Empty mesh for .none.
    static func standMesh(_ kind: StandKind, headHeightM: Double, spec: Stand? = nil) -> Mesh {
        guard kind != .none else { return Mesh(positions: [], normals: [], indices: []) }
        let combo = spec?.isCombo ?? (kind == .comboStand)
        let H = Float(spec?.height(headHeightM) ?? headHeightM)
        let foot = Float(spec?.footprint ?? (combo ? 1.2 : 0.9)) / 2
        let minH = min(Float(spec?.minHeightM ?? (combo ? 1.4 : 1.34)), H)
        let wheel: Float = spec?.kind == "lowBoy" || spec?.kind == "roller" ? 0.05 : 0
        let hubY = min(combo ? 0.55 : 0.10, H * 0.4) + wheel
        var parts: [Mesh] = []
        func rod(_ a: V3, _ b: V3, _ r: Float) { parts.append(Prim.cylinder(from: a, to: b, radius: r)) }
        for k in 0..<3 {
            let a = Float(k) * 2 * .pi / 3 + .pi / 2, out = V3(cos(a), 0, sin(a))
            // turtle base: each leg plugs in a little higher than the last
            let y = combo ? hubY : min(hubY + Float(2 - k) * 0.045, H * 0.8)
            let tip = out * (wheel > 0 ? foot - wheel : foot) + V3(0, wheel * 2, 0), hub = V3(0, y, 0)
            if wheel > 0 {   // caster: the tyre's outer edge sits on the footprint circle
                let side = V3(-out.z, 0, out.x) * 0.018, axle = tip - V3(0, wheel, 0)
                parts.append(Prim.cylinder(from: axle - side, to: axle + side, radius: wheel))
            }
            if combo {
                rod(tip, hub, 0.0125)
                rod(tip + (hub - tip) * 0.5, V3(0, hubY * 0.42, 0), 0.008)   // brace to the sliding collar
            } else {
                let knee = out * (foot * 0.42) + V3(0, y, 0)
                rod(hub, knee, 0.0125)
                rod(knee, tip, 0.0125)
            }
        }
        // Telescoping risers: each one is as long as the closed stand allows.
        let radii: [Float] = combo ? [0.0175, 0.0145] : [0.0175, 0.0145, 0.0115]
        let bottom = combo ? hubY * 0.3 : min(0.06, H * 0.2)
        let closed = max(minH - bottom, 0.05)
        let step = (H - bottom - closed) / Float(max(radii.count - 1, 1))
        var y0 = bottom
        for (i, r) in radii.enumerated() {
            let last = i == radii.count - 1
            let y1 = last ? H : min(bottom + closed + step * Float(i), H)
            rod(V3(0, y0, 0), V3(0, y1, 0), r)
            if !last {   // lock collar and T-handle
                rod(V3(0, y1 - 0.035, 0), V3(0, y1, 0), r + 0.006)
                rod(V3(0, y1 - 0.018, 0), V3(r + 0.045, y1 - 0.018, 0), 0.004)
                rod(V3(r + 0.045, y1 - 0.018, -0.022), V3(r + 0.045, y1 - 0.018, 0.022), 0.005)
            }
            y0 = max(y1 - 0.12, bottom)
        }
        return Mesh.merged(parts)
    }

    /// Where a boom's riser tops out: the arm's length behind the head.
    static func boomRiser(head: SIMD3<Double>, yawDeg: Double, arm: Double) -> SIMD3<Double> {
        head - ViewMath.forward(yawDeg: yawDeg, tiltDeg: 0) * arm
    }

    /// World space: C-stand style base and riser, grip head, a level two-section arm to the head and a counterweight behind.
    /// The arm is drawn at its real length: reach plus 40% for the weight side, held between the arm's closed and open length.
    static func boomMesh(_ spec: Stand, head: V3, yawDeg: Double, arm: Float) -> Mesh {
        let back = -lightForward(yawDeg: yawDeg, tiltDeg: 0)
        let y = max(Float(spec.height(Double(head.y))), 0.2)
        let top = V3(head.x, y, head.z) + back * arm
        let length = min(max(arm * 1.4, Float(spec.armMinM ?? 0)), max(Float(spec.armLengthM ?? 2), arm))
        let tip = V3(head.x, y, head.z), end = tip + back * length
        var base = spec
        (base.kind, base.minHeightM, base.maxHeightM) = ("cStand", nil, nil)
        return .merged([
            standMesh(.cStand, headHeightM: Double(y), spec: base).transformed(by: Prim.translation(V3(top.x, 0, top.z))),
            Prim.cylinder(from: top - V3(0, 0.03, 0), to: top + V3(0, 0.03, 0), radius: 0.035),   // grip head
            Prim.cylinder(from: end, to: tip + back * (length * 0.45), radius: 0.016),
            Prim.cylinder(from: tip + back * (length * 0.5), to: tip, radius: 0.012),
            Prim.sphere(center: end, radius: 0.08),
        ])
    }

    // MARK: Fixtures

    /// Beam axis from yaw and tilt, shared with Photometry.renderLights via ViewMath.forward.
    static func lightForward(yawDeg: Double, tiltDeg: Double) -> V3 {
        f3(ViewMath.forward(yawDeg: yawDeg, tiltDeg: tiltDeg))
    }

    /// 50% beam angle: override, then the photometry resolve, then the kind default (spot 40, panel 110).
    static func beamDeg(_ l: LightInstance, _ f: FixtureSpec?, kind: FixtureKind, modifiers: [Modifier] = []) -> Double {
        if let o = l.beamDegOverride { return o }
        if let f {
            let b = Photometry.resolve(f, l, modifiers).beamDeg
            if b > 0 { return b }
        }
        return kind == .panel ? 110 : 40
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

    /// Body, lens and matte box, plus the frustum to the focus distance. Half-width is focusM * sensorW / (2 * focal),
    /// which equals focusM * tan(hFOV/2) with hFOV = 2 atan(sensorW / 2f).
    static func cameraGizmos(_ rig: CameraRig, sensor: SensorMode, shape: CameraShape? = nil) -> (body: Mesh, frustum: Mesh) {
        let (fwd, right, up) = cameraBasis(rig)
        let p = f3(rig.position)
        let hw = Float(rig.focusM * sensor.widthMm / (2 * rig.focalMm))
        let hh = Float(rig.focusM * sensor.heightMm / (2 * rig.focalMm))
        let c = p + fwd * Float(rig.focusM)
        let k = [c + right * hw + up * hh, c - right * hw + up * hh, c - right * hw - up * hh, c + right * hw - up * hh]
        var segs: [(V3, V3)] = k.map { (p, $0) }
        for i in 0..<4 { segs.append((k[i], k[(i + 1) % 4])) }
        return (CameraShapes.body(rig, shape ?? CameraShape(id: rig.bodyId)), Prim.lines(segs))
    }

    static func f3(_ d: SIMD3<Double>) -> V3 { V3(Float(d.x), Float(d.y), Float(d.z)) }
}
