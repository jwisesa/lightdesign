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
    // Lens character (LensCharacter.swift). The defaults are the legacy polygon: all of the n-gon, same radius.
    var bokeh: SIMD4<Float> = [1, 1, 0, 0]
    var cat: SIMD4<Float> = [1, 0, 0, 0]
    var fall: SIMD4<Float> = .zero
    var traits: SIMD4<Float> = .zero      // w: lens character on
    var flare0: SIMD4<Float> = .zero, flare1: SIMD4<Float> = .zero, flare2: SIMD4<Float> = .zero
    // Colour page (ColourGrade.swift): on, table size; primaries matrix rows.
    var grade: SIMD4<Float> = .zero
    var g0: SIMD4<Float> = .zero, g1: SIMD4<Float> = .zero, g2: SIMD4<Float> = .zero
    // Colour page style (ColourGrade.style): lift + saturation, 1/gamma + vectors on, gain + style on, vector hue / sat / lum (R,Y,G,C | B,M).
    var lift: SIMD4<Float> = [0, 0, 0, 1], gam: SIMD4<Float> = [1, 1, 1, 0], gain: SIMD4<Float> = [1, 1, 1, 0]
    var hueA: SIMD4<Float> = .zero, hueB: SIMD4<Float> = .zero, satA: SIMD4<Float> = .zero, satB: SIMD4<Float> = .zero
    var lumA: SIMD4<Float> = .zero, lumB: SIMD4<Float> = .zero
    // Display primaries: x on, y transfer (0 sRGB, 1 BT.2020); linear Rec.709 -> display primaries rows.
    var dispV: SIMD4<Float> = .zero
    var d0: SIMD4<Float> = .zero, d1: SIMD4<Float> = .zero, d2: SIMD4<Float> = .zero
    var look: SIMD4<Float> = [1, 1, 1, 0]   // white balance gain, w soft film curve on (ColourSetup.look)
    var assist: SIMD4<Float> = .zero     // viewing aids, never in a still: x zebra level (0 off), y focus peaking on
}

extension PostUniforms {
    /// nil or sRGB = the shader leaves the encoding alone (what every earlier version did).
    mutating func apply(_ d: DisplayPrimaries?) {
        guard let d, d != .srgb else { return }
        dispV = [1, d.transferIndex, 0, 0]
        let m = d.matrix
        func row(_ r: Int) -> SIMD4<Float> { [Float(m[0][r]), Float(m[1][r]), Float(m[2][r]), 0] }
        (d0, d1, d2) = (row(0), row(1), row(2))
    }
}

extension PostUniforms {
    /// nil = no grade: the shader skips the stage.
    mutating func apply(_ g: GradeBake?) {
        guard let g else { return }
        let q = g.grade
        grade = [1, Float(GradeBake.size), q.styleOn ? 1 : 0, 0]
        func f3(_ a: [Double], _ w: Float) -> SIMD4<Float> { [Float(a[0]), Float(a[1]), Float(a[2]), w] }
        func f4(_ a: [Double], _ o: Int) -> SIMD4<Float> { SIMD4((0..<4).map { o + $0 < 6 ? Float(a[o + $0]) : 0 }) }
        lift = f3(q.lift, Float(q.sat)); gam = f3(q.gamma.map { 1 / $0 }, q.vectorsOn ? 1 : 0); gain = f3(q.gain, 0)
        (hueA, hueB, satA, satB, lumA, lumB) = (f4(q.vecHue, 0), f4(q.vecHue, 4), f4(q.vecSat, 0), f4(q.vecSat, 4), f4(q.vecLum, 0), f4(q.vecLum, 4))
        func row(_ r: Int) -> SIMD4<Float> { [Float(g.matrix[0][r]), Float(g.matrix[1][r]), Float(g.matrix[2][r]), 0] }
        (g0, g1, g2) = (row(0), row(1), row(2))
    }
}

extension PostUniforms {
    /// A lens with character replaces the plain iris and vignette settings.
    mutating func apply(_ f: LensFrame?) {
        guard let f else { return }
        (lens, vignette, bokeh, cat, fall) = (f.lens, f.vignette, f.bokeh, f.cat, f.fall)
        (traits, flare0, flare1, flare2) = (f.traits, f.flare0, f.flare1, f.flare2)
        traits.w = 1
    }
}

/// Exposure, depth of field, vignette, tone map and false color as one full-screen pass.
@MainActor
final class PostProcess {
    private let device: MTLDevice
    private let library: MTLLibrary
    private var pipelines: [UInt: MTLRenderPipelineState] = [:]
    private lazy var dummyLUT = LUTTextures.make(device, nil)   // bound when no .cube is loaded
    private var brightTargets: [String: MTLTexture] = [:]
    private lazy var dummyGrade: MTLTexture? = GradeTexture.make(device, nil)
    private lazy var dummyFlare: MTLBuffer? = device.makeBuffer(length: 16 * 16, options: .storageModePrivate)
    private lazy var flareBuffer: MTLBuffer? = device.makeBuffer(length: 16 * 16, options: .storageModePrivate)
    private lazy var flarePipeline: MTLComputePipelineState? = {
        guard let f = library.makeFunction(name: "flareSources"), let p = try? device.makeComputePipelineState(function: f),
              p.maxTotalThreadsPerThreadgroup >= 1024 else { return nil }
        return p
    }()

    /// Finds the brightest sources in `bright` (see flareSources). Nil when the GPU cannot run the kernel.
    func encodeFlareSources(bright: MTLTexture, commandBuffer cb: MTLCommandBuffer) -> MTLBuffer? {
        guard let p = flarePipeline, let buffer = flareBuffer, let e = cb.makeComputeCommandEncoder() else { return nil }
        e.setComputePipelineState(p)
        e.setTexture(bright, index: 0)
        e.setBuffer(buffer, offset: 0, index: 0)
        e.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1024, height: 1, depth: 1))
        e.endEncoding()
        return buffer
    }

    private lazy var brightPipeline: MTLRenderPipelineState? = {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = library.makeFunction(name: "brightFragment")
        d.colorAttachments[0].pixelFormat = .rgba16Float
        return try? device.makeRenderPipelineState(descriptor: d)
    }()

    /// Half-size mipmapped copy of what `source` holds above `u.cat.z`. Nil when the pipeline or texture cannot be made.
    func encodeBright(_ u: PostUniforms, source: MTLTexture, key: String, commandBuffer cb: MTLCommandBuffer) -> MTLTexture? {
        let w = max(1, (source.width + 1) / 2), h = max(1, (source.height + 1) / 2)
        var target = brightTargets[key]
        if target?.width != w || target?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: true)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            target = device.makeTexture(descriptor: d)
            brightTargets[key] = target
        }
        guard let target, let p = brightPipeline else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].level = 0
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var u = u
        e.setRenderPipelineState(p)
        e.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: 0)
        e.setFragmentTexture(source, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        cb.makeBlitCommandEncoder().map { $0.generateMipmaps(for: target); $0.endEncoding() }
        return target
    }

    init(device: MTLDevice, library: MTLLibrary) {
        self.device = device
        self.library = library
    }

    private func pipeline(_ format: MTLPixelFormat, _ u: PostUniforms, flare: Bool) -> MTLRenderPipelineState? {
        var fx = u.traits.w > 0.5, flare = flare
        let key = UInt(format.rawValue) << 2 | (fx ? 2 : 0) | (flare ? 1 : 0)
        if let p = pipelines[key] { return p }
        let constants = MTLFunctionConstantValues()
        constants.setConstantValue(&fx, type: .bool, index: 1)
        constants.setConstantValue(&flare, type: .bool, index: 25)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = try? library.makeFunction(name: "postFragment", constantValues: constants)
        d.colorAttachments[0].pixelFormat = format
        let p = try? device.makeRenderPipelineState(descriptor: d)
        pipelines[key] = p
        return p
    }

    // MARK: depth of field (see the shader for the passes)

    private struct DOFTargets { var base, near, info, tiles, spread, farBlur, nearBlur, out: MTLTexture }
    private var dofTargets: [String: DOFTargets] = [:]
    private var dofPipelines: [String: MTLRenderPipelineState] = [:]

    private func dofPipeline(_ name: String, _ formats: [MTLPixelFormat]) -> MTLRenderPipelineState? {
        if let p = dofPipelines[name] { return p }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = library.makeFunction(name: name)
        for (i, f) in formats.enumerated() { d.colorAttachments[i].pixelFormat = f }
        let p = try? device.makeRenderPipelineState(descriptor: d)
        dofPipelines[name] = p
        return p
    }

    private func targets(_ w: Int, _ h: Int) -> DOFTargets? {
        let key = "\(w)x\(h)"
        if let t = dofTargets[key] { return t }
        func make(_ w: Int, _ h: Int, mips: Bool = false) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, w), height: max(1, h), mipmapped: mips)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        let hw = (w + 1) / 2, hh = (h + 1) / 2, tw = (hw + 7) / 8, th = (hh + 7) / 8
        guard let base = make(hw, hh, mips: true), let near = make(hw, hh, mips: true), let info = make(hw, hh), let tiles = make(tw, th),
              let spread = make(tw, th), let farBlur = make(hw, hh), let nearBlur = make(hw, hh), let out = make(w, h) else { return nil }
        let t = DOFTargets(base: base, near: near, info: info, tiles: tiles, spread: spread, farBlur: farBlur, nearBlur: nearBlur, out: out)
        // ponytail: one set per source size (still, moving, monitor); a window resize drops them all
        if dofTargets.count >= 4 { dofTargets = [:] }
        dofTargets[key] = t
        return t
    }

    /// `source` (linear rgb, depth in alpha) with depth of field, or `source` itself when the frame has none.
    private func encodeDOF(_ u: PostUniforms, source: MTLTexture, commandBuffer cb: MTLCommandBuffer) -> MTLTexture {
        let soft = u.traits.w > 0.5 && u.traits.x > 0
        guard u.flags.x < 0.5, u.p.y > 0 || soft, let t = targets(source.width, source.height) else { return source }
        var u = u
        func draw(_ name: String, _ to: [MTLTexture], _ from: [MTLTexture]) -> Bool {
            let pass = MTLRenderPassDescriptor()
            for (i, target) in to.enumerated() {
                pass.colorAttachments[i].texture = target
                pass.colorAttachments[i].level = 0
                pass.colorAttachments[i].loadAction = .dontCare
                pass.colorAttachments[i].storeAction = .store
            }
            guard let p = dofPipeline(name, to.map(\.pixelFormat)), let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return false }
            e.setRenderPipelineState(p)
            e.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: 0)
            for (i, texture) in from.enumerated() { e.setFragmentTexture(texture, index: i) }
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            return true
        }
        guard draw("dofSplitFragment", [t.base, t.near, t.info], [source]), let blit = cb.makeBlitCommandEncoder() else { return source }
        blit.generateMipmaps(for: t.base)
        blit.generateMipmaps(for: t.near)
        blit.endEncoding()
        guard draw("dofTileFragment", [t.tiles], [t.info]), draw("dofSpreadFragment", [t.spread], [t.tiles, source]),
              draw("dofGatherFragment", [t.farBlur, t.nearBlur], [source, t.base, t.near, t.info, t.spread]),
              draw("dofCompositeFragment", [t.out], [source, t.farBlur, t.nearBlur]) else { return source }
        return t.out
    }

    private lazy var scopePipeline: MTLRenderPipelineState? = {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = library.makeFunction(name: "scopeFragment")
        d.colorAttachments[0].pixelFormat = .rgba8Unorm
        return try? device.makeRenderPipelineState(descriptor: d)
    }()

    func encodeScope(_ u: PostUniforms, source: MTLTexture, target: MTLTexture, lut: (t3: MTLTexture, t1: MTLTexture)? = nil, grade: MTLTexture? = nil, commandBuffer: MTLCommandBuffer) {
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
        e.setFragmentTexture(grade ?? dummyGrade, index: 4)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    private func bindLUT(_ e: MTLRenderCommandEncoder, _ lut: (t3: MTLTexture, t1: MTLTexture)?) {
        guard let t = lut ?? dummyLUT else { return }
        e.setFragmentTexture(t.t3, index: 1)
        e.setFragmentTexture(t.t1, index: 2)
    }

    /// Draws `source` into the viewport `u.rect` of the pass; the rest keeps the clear color (black bars).
    func encode(_ u: PostUniforms, source: MTLTexture, pass: MTLRenderPassDescriptor, lut: (t3: MTLTexture, t1: MTLTexture)? = nil,
                flare: MTLBuffer? = nil, grade: MTLTexture? = nil, commandBuffer: MTLCommandBuffer) {
        guard let target = pass.colorAttachments[0].texture, let p = pipeline(target.pixelFormat, u, flare: flare != nil),
              let copy = pass.copy() as? MTLRenderPassDescriptor else { return }
        copy.colorAttachments[0].loadAction = .clear
        copy.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        copy.colorAttachments[0].storeAction = .store
        copy.depthAttachment = nil
        copy.stencilAttachment = nil
        let source = encodeDOF(u, source: source, commandBuffer: commandBuffer)
        guard let e = commandBuffer.makeRenderCommandEncoder(descriptor: copy) else { return }
        var u = u
        if [.bgra8Unorm_srgb, .rgba8Unorm_srgb].contains(target.pixelFormat) { u.flags.w = 0 }
        e.setRenderPipelineState(p)
        e.setViewport(MTLViewport(originX: Double(u.rect.x), originY: Double(u.rect.y),
                                  width: Double(u.rect.z), height: Double(u.rect.w), znear: 0, zfar: 1))
        e.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: 0)
        e.setFragmentTexture(source, index: 0)
        bindLUT(e, lut)
        e.setFragmentTexture(grade ?? dummyGrade, index: 4)
        e.setFragmentBuffer(flare ?? dummyFlare, offset: 0, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }
}
