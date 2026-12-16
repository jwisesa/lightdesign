import CoreGraphics
import SetLightCore
import simd

public extension Renderer {
    /// A fixture head from our own 3D model, three-quarter view. Use a Renderer of its own: targets are per view.
    func thumbnail(_ f: FixtureSpec, width: Int, height: Int) throws -> CGImage {
        let items = FixtureShape.parts(f).map { part in
            let material: Material = switch part.role {
            case .body: .diffuse(albedo: SIMD3(repeating: 0.16))
            case .metal: .diffuse(albedo: SIMD3(repeating: 0.42))
            case .face: .emissive(nits: 70, rgb: [1, 0.86, 0.62])
            case .accent: .diffuse(albedo: FixtureShape.accent(f) * 2)
            case .silver: .diffuse(albedo: SIMD3(repeating: 0.7))
            }
            return DrawItem(mesh: part.mesh, transform: matrix_identity_float4x4, material: material, views: [.thirdEye], castsShadow: false)
        }
        return try thumbnail(items: items, azimuthDeg: FormFactor(f) == .bulb ? 68 : 38, width: width, height: height)
    }

    /// Any items framed by their bounds, under three fixed lights. Textures are dropped afterwards.
    func thumbnail(items: [DrawItem], azimuthDeg: Double = 38, width: Int, height: Int) throws -> CGImage {
        defer { purgeTextures() }
        let points = items.flatMap { item in
            item.mesh.positions.map { let p = item.transform * SIMD4($0, 1); return SIMD3(p.x, p.y, p.z) }
        }
        guard let first = points.first else { throw RendererError.allocation }
        let lo = points.reduce(first) { simd_min($0, $1) }, hi = points.reduce(first) { simd_max($0, $1) }
        let centre = (lo + hi) / 2
        let radius = max(0.001, points.map { simd_distance($0, centre) }.max() ?? 1)
        var place = simd_float4x4(diagonal: SIMD4(1 / radius, 1 / radius, 1 / radius, 1))
        place.columns.3 = SIMD4(-centre / radius, 1)
        let items = items.map {
            var i = $0
            (i.transform, i.cubeCentre) = (place * i.transform, nil)
            return i
        }
        func light(_ p: SIMD3<Float>, _ candela: Float) -> RenderLight {
            RenderLight(id: .init(), kind: .spot, position: p, direction: simd_normalize(-p), candela: candela, beamDeg: 120,
                        rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: false)
        }
        let orbit = OrbitState(target: .zero, azimuthDeg: azimuthDeg, elevationDeg: 18, distanceM: 3)
        let m = ViewMath.orbit(orbit, aspect: Double(width) / Double(height))
        let input = FrameInput(items: items, lights: [light([1, 4, 3], 9000), light([5, 1, 0], 4000), light([-4, 2, 2], 2500)],
                               view: m.view, proj: m.proj, kind: .thirdEye,
                               exposure: Float(Exposure.scale(tStop: 4, shutterS: 0.02, iso: 800)))
        return try image(input, rect: (0, 0, width, height), width: width, height: height)
    }
}
