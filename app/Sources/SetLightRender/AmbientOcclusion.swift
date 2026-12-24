import Metal
import SetLightCore
import simd

/// How much of the room or sky a surface point still sees past the furniture, people and stands near it (GTAO, Jimenez 2016),
/// at half the picture's size. It dims the indirect term only: direct light has shadow maps, and the meter reads neither.
/// Room faces hold nothing back here: the radiosity solution already knows them.
@MainActor
final class AmbientOcclusion {
    private struct Uniforms { var view: simd_float4x4; var p: SIMD4<Float>; var size: SIMD4<UInt32> }
    static let radius: Float = 0.7   // m, ASSUMED: past this an object no longer darkens what is beside it
    private let device: MTLDevice
    private let prepass: MTLRenderPipelineState
    private let trace, blur: MTLComputePipelineState
    private let depthState: MTLDepthStencilState
    private struct Targets { var surface, depth, raw, out: MTLTexture }
    private var targets: [String: Targets] = [:]
    /// Bound when a frame has no indirect light: open everywhere.
    let none: MTLTexture

    init(device: MTLDevice, library: MTLLibrary, depthState: MTLDepthStencilState) throws {
        (self.device, self.depthState) = (device, depthState)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "sceneVertex")
        d.fragmentFunction = library.makeFunction(name: "surfaceFragment")
        d.colorAttachments[0].pixelFormat = .rgba16Float
        d.depthAttachmentPixelFormat = .depth32Float
        prepass = try device.makeRenderPipelineState(descriptor: d)
        guard let t = library.makeFunction(name: "aoTrace"), let b = library.makeFunction(name: "aoBlur") else { throw RendererError.allocation }
        (trace, blur) = (try device.makeComputePipelineState(function: t), try device.makeComputePipelineState(function: b))
        let one = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: 1, height: 1, mipmapped: false)
        guard let none = device.makeTexture(descriptor: one) else { throw RendererError.allocation }
        var open: [Float16] = [1, 1]
        none.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &open, bytesPerRow: 4)
        self.none = none
    }

    private func targets(_ w: Int, _ h: Int) -> Targets? {
        let key = "\(w)x\(h)"
        if let t = targets[key] { return t }
        func make(_ f: MTLPixelFormat, _ usage: MTLTextureUsage, _ storage: MTLStorageMode = .private) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            (d.usage, d.storageMode) = (usage, storage)
            return device.makeTexture(descriptor: d)
        }
        guard let surface = make(.rgba16Float, [.renderTarget, .shaderRead]), let depth = make(.depth32Float, .renderTarget, .memoryless),
              let raw = make(.rg16Float, [.shaderRead, .shaderWrite]), let out = make(.rg16Float, [.shaderRead, .shaderWrite]) else { return nil }
        if targets.count >= 4 { targets = [:] }   // both views, still and moving; a window resize drops them all
        targets[key] = Targets(surface: surface, depth: depth, raw: raw, out: out)
        return targets[key]
    }

    /// `width`, `height`: the scene target's. The result holds visibility and view depth.
    func encode(_ draws: [Draw], frame: UnsafeRawPointer, frameLength: Int, view: simd_float4x4, proj: simd_float4x4, kind: ViewKind,
                width: Int, height: Int, commandBuffer cb: MTLCommandBuffer) -> MTLTexture? {
        let w = max(1, (width + 1) / 2), h = max(1, (height + 1) / 2)
        guard let t = targets(w, h) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = t.surface
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = t.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        e.setRenderPipelineState(prepass)
        e.setDepthStencilState(depthState)
        e.setVertexBytes(frame, length: frameLength, index: 2)
        e.setFragmentBytes(frame, length: frameLength, index: 2)
        for d in draws where d.u.info.x < 0.5 && !d.item.mesh.isLines && d.item.views.contains(kind) {
            var u = d.u
            u.info.y = 0
            u.glow.w = d.item.castsShadow ? 1 : -1   // -1: takes occlusion, gives none
            e.setVertexBuffer(d.p, offset: 0, index: 0)
            e.setVertexBuffer(d.n, offset: 0, index: 1)
            e.setVertexBuffer(d.colors ?? d.p, offset: 0, index: 4)
            e.setVertexBuffer(d.p, offset: 0, index: 5)
            e.setVertexBuffer(d.uv ?? d.p, offset: 0, index: 6)
            e.setVertexBytes(&u, length: MemoryLayout<ItemUniforms>.stride, index: 3)
            e.setFragmentBytes(&u, length: MemoryLayout<ItemUniforms>.stride, index: 3)
            e.setFragmentTexture(d.albedo, index: 1)
            e.drawIndexedPrimitives(type: .triangle, indexCount: d.hull.count, indexType: .uint32, indexBuffer: d.hull.buffer, indexBufferOffset: 0)
        }
        e.endEncoding()

        guard let c = cb.makeComputeCommandEncoder() else { return nil }
        // p: view-space half extents per metre of depth (or fixed, for a parallel view), radius
        var u = Uniforms(view: view, p: [1 / proj.columns.0.x, 1 / proj.columns.1.y, Self.radius, proj.columns.3.w], size: [UInt32(w), UInt32(h), 0, 0])
        for (pipeline, from, to) in [(trace, t.surface, t.raw), (blur, t.raw, t.out)] {
            c.setComputePipelineState(pipeline)
            c.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            c.setTexture(from, index: 0)
            c.setTexture(to, index: 1)
            c.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        c.endEncoding()
        return t.out
    }
}
