import Metal
import SetLightCore
import simd

/// One 2048² depth slice per shadowed light.
@MainActor
final class ShadowMaps {
    static let size = 2048
    static let maxLights = 8
    private let device: MTLDevice
    let pipeline: MTLRenderPipelineState
    let cutoutPipeline: MTLRenderPipelineState
    private(set) var texture: MTLTexture

    init(device: MTLDevice, library: MTLLibrary) throws {
        self.device = device
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "shadowVertex")
        d.depthAttachmentPixelFormat = .depth32Float
        pipeline = try device.makeRenderPipelineState(descriptor: d)
        d.vertexFunction = library.makeFunction(name: "cutoutVertex")
        d.fragmentFunction = library.makeFunction(name: "cutoutFragment")
        cutoutPipeline = try device.makeRenderPipelineState(descriptor: d)
        texture = try Self.makeTexture(device, slices: 1)
    }

    private static func makeTexture(_ device: MTLDevice, slices: Int) throws -> MTLTexture {
        let t = MTLTextureDescriptor()
        t.textureType = .type2DArray
        t.pixelFormat = .depth32Float
        t.width = size
        t.height = size
        t.arrayLength = slices
        t.usage = [.renderTarget, .shaderRead]
        t.storageMode = .private
        guard let tex = device.makeTexture(descriptor: t) else { throw RendererError.allocation }
        return tex
    }

    /// True when the maps are new, so empty.
    func reserve(_ slices: Int) -> Bool {
        guard slices > texture.arrayLength, let t = try? Self.makeTexture(device, slices: slices) else { return false }
        texture = t
        return true
    }

    /// Half field of view of a light's shadow camera.
    /// ponytail: one map per light, capped at 75°; wider spill is unshadowed. Use cube maps if that shows.
    static func halfFov(_ l: RenderLight) -> Float {
        // the sun's narrow, distant camera is close to orthographic
        l.directional ? l.beamDeg * 1.5 * .pi / 180 : l.kind == .panel ? 75 * .pi / 180 : min(75, max(5, 1.5 * l.beamDeg)) * .pi / 180
    }

    static func viewProjection(_ l: RenderLight) -> simd_float4x4 {
        let f = simd_normalize(l.direction)
        let up: SIMD3<Float> = abs(f.y) > 0.99 ? [0, 0, 1] : [0, 1, 0]
        let r = simd_normalize(simd_cross(f, up)), u = simd_cross(r, f), p = l.position
        let view = simd_float4x4(rows: [
            SIMD4(r, -simd_dot(r, p)), SIMD4(u, -simd_dot(u, p)), SIMD4(-f, simd_dot(f, p)), [0, 0, 0, 1],
        ])
        // near plane clears the fixture's own housing
        let near: Float = 0.25, far: Float = 60, s = 1 / tan(halfFov(l))
        let proj = simd_float4x4(rows: [
            [s, 0, 0, 0], [0, s, 0, 0], [0, 0, far / (near - far), near * far / (near - far)], [0, 0, -1, 0],
        ])
        return proj * view
    }
}
