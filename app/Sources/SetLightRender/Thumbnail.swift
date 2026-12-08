import CoreGraphics
import SetLightCore
import simd

public extension Renderer {
    /// A fixture head from our own 3D model, three-quarter view. Use a Renderer of its own: targets are per view.
    func thumbnail(_ f: FixtureSpec, width: Int, height: Int) throws -> CGImage {
        let parts = FixtureShape.parts(f)
        let points = parts.flatMap(\.mesh.positions)
        let lo = points.reduce(points[0]) { simd_min($0, $1) }, hi = points.reduce(points[0]) { simd_max($0, $1) }
        let centre = (lo + hi) / 2
        let radius = max(0.001, points.map { simd_distance($0, centre) }.max() ?? 1)
        var place = simd_float4x4(diagonal: SIMD4(1 / radius, 1 / radius, 1 / radius, 1))
        place.columns.3 = SIMD4(-centre / radius, 1)
        let items = parts.map { part in
            let material: Material = switch part.role {
            case .body: .diffuse(albedo: SIMD3(repeating: 0.16))
            case .metal: .diffuse(albedo: SIMD3(repeating: 0.42))
            case .face: .emissive(nits: 70, rgb: [1, 0.86, 0.62])
            }
            return DrawItem(mesh: part.mesh, transform: place, material: material, views: [.thirdEye], castsShadow: false)
        }
        func light(_ p: SIMD3<Float>, _ candela: Float) -> RenderLight {
            RenderLight(id: .init(), kind: .spot, position: p, direction: simd_normalize(-p), candela: candela, beamDeg: 120,
                        rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: false)
        }
        let orbit = OrbitState(target: .zero, azimuthDeg: FormFactor(f) == .bulb ? 68 : 38, elevationDeg: 18, distanceM: 3)
        let m = ViewMath.orbit(orbit, aspect: Double(width) / Double(height))
        let input = FrameInput(items: items, lights: [light([1, 4, 3], 9000), light([5, 1, 0], 4000), light([-4, 2, 2], 2500)],
                               view: m.view, proj: m.proj, kind: .thirdEye,
                               exposure: Float(Exposure.scale(tStop: 4, shutterS: 0.02, iso: 800)))
        return try image(input, rect: (0, 0, width, height), width: width, height: height)
    }
}
