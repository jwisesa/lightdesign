import Metal
import SetLightCore
import simd

struct PostUniforms {
    var rect: SIMD4<Float>
    var p: SIMD4<Float>
    var flags: SIMD4<Float>
    var lens: SIMD4<Float> = [0, 0, 1, 0]   // blades (0 = round), rotation rad, bokeh width/height
    var vignette: SIMD4<Float> = .zero      // kx, ky, corner stops, 0 off / 1 cos⁴ / 2 stops
    // Camera colour (ColourView.swift): mode, curve, working -> camera gamut and back (rows), LUT sizes and domains, noise.
    var view: SIMD4<Float> = .zero
    var m0: SIMD4<Float> = .zero, m1: SIMD4<Float> = .zero, m2: SIMD4<Float> = .zero
    var n0: SIMD4<Float> = .zero, n1: SIMD4<Float> = .zero, n2: SIMD4<Float> = .zero
    var lutMin: SIMD4<Float> = .zero, lutMax: SIMD4<Float> = .zero, lut1: SIMD4<Float> = .zero
    var noise: SIMD4<Float> = [0, 0, 1, 0]
}

/// Exposure, depth of field, vignette, tone map and false color as one full-screen pass.
@MainActor
final class PostProcess {
    private let device: MTLDevice
    private let library: MTLLibrary
    private var pipelines: [UInt: MTLRenderPipelineState] = [:]
    private lazy var dummyLUT = LUTTextures.make(device, nil)   // bound when no .cube is loaded

    init(device: MTLDevice, library: MTLLibrary) {
        self.device = device
        self.library = library
    }

    private func pipeline(_ format: MTLPixelFormat, shaped: Bool) -> MTLRenderPipelineState? {
        let key = format.rawValue << 1 | (shaped ? 1 : 0)
        if let p = pipelines[key] { return p }
        let constants = MTLFunctionConstantValues()
        var shaped = shaped
        constants.setConstantValue(&shaped, type: .bool, index: 0)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = try? library.makeFunction(name: "postFragment", constantValues: constants)
        d.colorAttachments[0].pixelFormat = format
        let p = try? device.makeRenderPipelineState(descriptor: d)
        pipelines[key] = p
        return p
    }

    private lazy var scopePipeline: MTLRenderPipelineState? = {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = library.makeFunction(name: "scopeFragment")
        d.colorAttachments[0].pixelFormat = .rgba8Unorm
        return try? device.makeRenderPipelineState(descriptor: d)
    }()

    func encodeScope(_ u: PostUniforms, source: MTLTexture, target: MTLTexture, lut: (t3: MTLTexture, t1: MTLTexture)? = nil, commandBuffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let p = scopePipeline, let e = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = u
        u.rect = [0, 0, Float(target.width), Float(target.height)]
        e.setRenderPipelineState(p)
        e.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: 0)
        e.setFragmentTexture(source, index: 0)
        bindLUT(e, lut)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    private func bindLUT(_ e: MTLRenderCommandEncoder, _ lut: (t3: MTLTexture, t1: MTLTexture)?) {
        guard let t = lut ?? dummyLUT else { return }
        e.setFragmentTexture(t.t3, index: 1)
        e.setFragmentTexture(t.t1, index: 2)
    }

    /// Draws `source` into the viewport `u.rect` of the pass; the rest keeps the clear color (black bars).
    func encode(_ u: PostUniforms, source: MTLTexture, pass: MTLRenderPassDescriptor, lut: (t3: MTLTexture, t1: MTLTexture)? = nil, commandBuffer: MTLCommandBuffer) {
        guard let target = pass.colorAttachments[0].texture, let p = pipeline(target.pixelFormat, shaped: u.lens.x > 2 || u.lens.z != 1),
              let copy = pass.copy() as? MTLRenderPassDescriptor else { return }
        copy.colorAttachments[0].loadAction = .clear
        copy.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        copy.colorAttachments[0].storeAction = .store
        copy.depthAttachment = nil
        copy.stencilAttachment = nil
        guard let e = commandBuffer.makeRenderCommandEncoder(descriptor: copy) else { return }
        var u = u
        if [.bgra8Unorm_srgb, .rgba8Unorm_srgb].contains(target.pixelFormat) { u.flags.w = 0 }
        e.setRenderPipelineState(p)
        e.setViewport(MTLViewport(originX: Double(u.rect.x), originY: Double(u.rect.y),
                                  width: Double(u.rect.z), height: Double(u.rect.w), znear: 0, zfar: 1))
        e.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: 0)
        e.setFragmentTexture(source, index: 0)
        bindLUT(e, lut)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }
}
