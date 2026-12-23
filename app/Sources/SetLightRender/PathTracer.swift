import CoreGraphics
import Foundation
import Metal
import SetLightCore
import simd

/// Layouts match PathShaders.
struct Instance {
    var positions, normals, uvs, colors, indices: UInt64
    var albedo: MTLResourceID
    var model, normal: simd_float4x4
    var color, info, shade, grip: SIMD4<Float>
    var flags: SIMD4<UInt32>
}
struct Trace { var camera: simd_float4x4; var lens, iris, sky, env: SIMD4<Float>; var size, counts: SIMD4<UInt32> }
struct PathProbe { var origin, direction: SIMD4<Float> }

/// Progressive path tracer for stills (PHASE4 F): the raster's meshes and lights, Metal ray tracing, no denoiser.
/// It reuses a private `Renderer` for meshes, textures, camera, exposure, haze and post.
@MainActor
public final class PathTracer {
    /// Tests set this to see the unsupported path.
    public static var disabled = false
    public static func isSupported(_ d: MTLDevice) -> Bool { !disabled && d.supportsRaytracing }
    public static let noiseTarget = 0.02

    public enum Failure: Error, CustomStringConvertible {
        case unsupported
        public var description: String { "this GPU does not support Metal ray tracing: use the raster still" }
    }

    /// A net as two one-sided faces 2 mm apart (as `SceneMeshes.build(grip:)` does for flags). Coplanar duplicates tie at the
    /// same hit distance, and if the ray meets the back-facing one first the shader's pass-through skips the front one.
    static func netFaces(_ g: GripSurface) -> [DrawItem] {
        let u = g.du / 2, v = g.dv / 2
        return [Float(1), -1].map { side in
            let p = g.centre + g.normal * (0.001 * side)
            var face = DrawItem(mesh: Mesh(positions: [p - u - v, p + u - v, p + u + v, p - u + v],
                                           normals: [SIMD3<Float>](repeating: g.normal * side, count: 4), indices: [0, 1, 2, 0, 2, 3]),
                                transform: matrix_identity_float4x4, material: .diffuse(albedo: .zero), views: [.monitor], castsShadow: false)
            face.grip = g.effect
            return face
        }
    }

    /// Luminance cap on indirect contributions, cd/m²: 20 x what lands on middle grey (0.18 after `exposure`; ASSUMED, biased).
    static func fireflyClamp(exposure: Float) -> Float { 20 * 0.18 / max(exposure, 1e-9) }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let trace, resolve, demodulate, atrous, remodulate: MTLComputePipelineState
    /// For pictures a person will look at: denoised, with slightly uneven paint on walls and floors. Set before `start`.
    /// Off by default, so measurements read the raw estimate.
    public var finish = false
    private let renderer: Renderer
    /// The .cube for the LUT view of the traced picture.
    public var lut: CubeLUT? { get { renderer.lut } set { renderer.lut = newValue } }
    private struct Job {
        var input: FrameInput
        var rect: (x: Int, y: Int, w: Int, h: Int)
        var width, height: Int
        var scene: MTLAccelerationStructure
        var primitives: [MTLAccelerationStructure]
        var instances, lights, holes, accum, stats: MTLBuffer
        var bumps, guide: MTLBuffer
        var probes: MTLBuffer?
        var resources: [MTLResource]
        var env: MTLTexture
        var uniforms: Trace
        var target: MTLTexture
        var ies: MTLTexture
        var row = 0, rows = 8
        var perRow = 0.0           // ms of GPU for the costliest row seen lately
        var samples = 0
        var noise = Double.infinity
    }
    private var job: Job?
    private(set) var worstGPUms = 0.0    // longest command buffer since `start`

    public init(device: MTLDevice) throws {
        guard Self.isSupported(device) else { throw Failure.unsupported }
        guard let queue = device.makeCommandQueue() else { throw RendererError.allocation }
        (self.device, self.queue) = (device, queue)
        let library = try device.makeLibrary(source: PathShaders.source, options: nil)
        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            guard let f = library.makeFunction(name: name) else { throw RendererError.allocation }
            return try device.makeComputePipelineState(function: f)
        }
        (trace, resolve) = (try pipeline("pathKernel"), try pipeline("pathResolve"))
        (demodulate, atrous, remodulate) = (try pipeline("pathDemodulate"), try pipeline("pathDenoise"), try pipeline("pathRemodulate"))
        renderer = try Renderer(device: device)
        renderer.gizmos = Gizmos(camera: false, lights: [])
    }

    /// Builds the acceleration structures and clears the accumulation. The monitor's picture, letterboxed in width x height.
    public func start(_ s: SceneDocument, _ c: Catalog, width: Int, height: Int) throws {
        let rect = Renderer.imageRect(s, c, view: .monitor, width: width, height: height)
        var input = renderer.input(s, c, view: .monitor, rect: rect)
        input.falseColor = false
        let aperture = s.camera.focalMm / max(s.camera.tStop, 0.1) / 2000   // thin lens radius, m (T-stop as f-stop, ASSUMED)
        try start(input, rect: rect, width: width, height: height, apertureM: Float(aperture))
    }

    func start(_ input: FrameInput, rect: (x: Int, y: Int, w: Int, h: Int), width: Int, height: Int, apertureM: Float = 0,
               probes: [PathProbe]? = nil) throws {
        job = nil
        worstGPUms = 0
        // haze is composited by the raster's fog pass: render it once so its shadow maps and bounce exist
        if input.haze != nil { _ = try renderer.linear(input, rect: rect, width: width, height: height) }

        // people and textured props are rounded: their low-poly outlines read as CG in a still
        var items = (input.draws ?? renderer.upload(input.items)).flatMap { d in
            guard let maps = d.item.maps, d.item.mesh.indices.count < 600_000 else { return [d] }
            var round = d.item
            round.mesh = d.item.mesh.smoothed()
            // hair and brow cards sit a hair's breadth off the skin: the rounder skin must not poke through
            if maps.alpha, d.item.surface == .matte {
                round.mesh.positions = zip(round.mesh.positions, round.mesh.normals).map { $0 + $1 * 0.0015 }
            }
            return renderer.upload([round])
        }
        // nets are outlines in the raster; here they are surfaces
        for g in input.grips { if case .net = g.effect { items += renderer.upload(Self.netFaces(g)) } }
        // barn doors: only shadow rays meet them, the head's own model is what the camera sees
        let leaves = items.count..<items.count + 2 * input.leaves.count
        for g in input.leaves { items += renderer.upload(Self.netFaces(g)) }

        let white = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let blank = device.makeTexture(descriptor: white), let cb = queue.makeCommandBuffer() else { throw RendererError.allocation }
        let blankID = blank.gpuResourceID
        var resources: [MTLResource] = [blank]
        var table: [Instance] = [], primitives: [MTLAccelerationStructure] = [], descriptors: [MTLAccelerationStructureInstanceDescriptor] = []
        var scratches: [MTLBuffer] = []
        var bumps: [MTLResourceID] = []
        var surfaces: [URL: MTLTexture] = [:]
        /// The roughness map beside an albedo texture, if tools_scripts/surface_maps.py has put one there. 1: ARM, 2: specular.
        func surfaceMap(_ albedo: URL?) -> (MTLTexture, UInt32)? {
            guard let albedo else { return nil }
            let name = albedo.lastPathComponent
            for (from, to, kind) in [("_diff_1k", "_arm_1k", UInt32(1)), ("_color", "_specular", 2)] where name.contains(from) {
                let url = albedo.deletingLastPathComponent().appending(path: name.replacingOccurrences(of: from, with: to))
                if let t = surfaces[url] { return (t, kind) }
                guard FileManager.default.fileExists(atPath: url.path), let t = renderer.texture(url, srgb: false) else { continue }
                surfaces[url] = t
                return (t, kind)
            }
            return nil
        }
        guard let build = cb.makeAccelerationStructureCommandEncoder() else { throw RendererError.allocation }
        func structure(_ d: MTLAccelerationStructureDescriptor) throws -> MTLAccelerationStructure {
            let size = device.accelerationStructureSizes(descriptor: d)
            guard let a = device.makeAccelerationStructure(size: size.accelerationStructureSize),
                  let scratch = device.makeBuffer(length: max(1, size.buildScratchBufferSize), options: .storageModePrivate) else {
                build.endEncoding()
                throw RendererError.allocation
            }
            scratches.append(scratch)
            build.build(accelerationStructure: a, descriptor: d, scratchBuffer: scratch, scratchBufferOffset: 0)
            return a
        }
        for (k, d) in items.enumerated() where (d.item.views.contains(.monitor) || d.item.isCameraRig) && !d.item.mesh.isLines {
            // (the camera rig sits behind the lens: no primary ray reaches it, but shadow and bounce rays do)
            let triangles = MTLAccelerationStructureTriangleGeometryDescriptor()
            triangles.vertexBuffer = d.p
            triangles.vertexStride = MemoryLayout<SIMD3<Float>>.stride
            triangles.vertexFormat = .float3
            triangles.indexBuffer = d.i
            triangles.indexType = .uint32
            triangles.triangleCount = d.item.mesh.indices.count / 3
            let primitive = MTLPrimitiveAccelerationStructureDescriptor()
            primitive.geometryDescriptors = [triangles]
            let built = try structure(primitive)

            var instance = MTLAccelerationStructureInstanceDescriptor()
            let m = d.u.model
            func column(_ c: SIMD4<Float>) -> MTLPackedFloat3 { MTLPackedFloat3Make(c.x, c.y, c.z) }
            instance.transformationMatrix = MTLPackedFloat4x3(columns: (column(m.columns.0), column(m.columns.1), column(m.columns.2), column(m.columns.3)))
            instance.mask = leaves.contains(k) ? 4 : d.item.grip == nil ? 1 : 3   // 1 path rays, 2 grips up to the lamp, 4 barn doors
            instance.options = .opaque
            instance.accelerationStructureIndex = UInt32(primitives.count)
            descriptors.append(instance)
            primitives.append(built)

            let grip: SIMD4<Float> = switch d.item.grip {
            case .flag: [1, d.u.color.x, 0, 0]
            case .board: [2, d.u.color.x, 0, 0]
            case .frame(let t): [3, Float(t), Float(Modifier.GripEffect.direct(t)), Float(Modifier.GripEffect.returned(t))]
            case .net(let t): [4, Float(t), 0, 0]
            default: .zero
            }
            var flags: UInt32 = 0
            if d.item.isShell { flags |= 1 }
            if d.item.isHead { flags |= 2 }
            if d.item.lightId != nil { flags |= 4 }
            var shade = d.u.shade
            shade.w = 0
            let surface = d.albedo == nil ? nil : surfaceMap(d.item.maps?.albedo)
            table.append(Instance(positions: d.p.gpuAddress, normals: d.n.gpuAddress, uvs: (d.uv ?? d.p).gpuAddress,
                                  colors: (d.colors ?? d.p).gpuAddress, indices: d.i.gpuAddress,
                                  albedo: d.albedo.map(\.gpuResourceID) ?? blankID, model: d.u.model, normal: d.u.normal,
                                  color: d.u.color, info: d.u.info, shade: shade, grip: grip, flags: [flags, surface?.1 ?? 0, 0, 0]))
            resources += [d.p, d.n, d.i]
            resources += [d.uv, d.colors].compactMap { $0 }
            if let t = d.albedo { resources.append(t) }
            if let t = d.normalMap { resources.append(t) }
            if let t = surface?.0 { resources.append(t) }
            bumps += [d.normalMap.map(\.gpuResourceID) ?? blankID, surface?.0.gpuResourceID ?? blankID]
        }
        guard !primitives.isEmpty else { build.endEncoding(); throw RendererError.export("nothing to trace") }
        build.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if let e = cb.error { throw RendererError.gpu(e.localizedDescription) }

        // the instance structure needs the primitive ones finished
        guard let cb2 = queue.makeCommandBuffer(), let build2 = cb2.makeAccelerationStructureCommandEncoder(),
              let instanceBuffer = device.makeBuffer(bytes: descriptors, length: descriptors.count * MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride) else { throw RendererError.allocation }
        let top = MTLInstanceAccelerationStructureDescriptor()
        top.instancedAccelerationStructures = primitives
        top.instanceCount = descriptors.count
        top.instanceDescriptorBuffer = instanceBuffer
        let sizes = device.accelerationStructureSizes(descriptor: top)
        guard let scene = device.makeAccelerationStructure(size: sizes.accelerationStructureSize),
              let scratch = device.makeBuffer(length: max(1, sizes.buildScratchBufferSize), options: .storageModePrivate) else {
            build2.endEncoding()
            throw RendererError.allocation
        }
        build2.build(accelerationStructure: scene, descriptor: top, scratchBuffer: scratch, scratchBufferOffset: 0)
        build2.endEncoding()
        cb2.commit()
        cb2.waitUntilCompleted()
        if let e = cb2.error { throw RendererError.gpu(e.localizedDescription) }

        // exactly the raster's lights; boards and frames are real surfaces here
        let source = input.lights.filter { $0.candela > 0 }
        var lights = Renderer.uniforms(source, nets: 0, sigma: Float(input.haze?.sigma ?? 0))
        for i in lights.indices { lights[i].params.w = source[i].castsShadows ? 0 : -1 }   // no 8-map limit here
        if lights.isEmpty { lights = [LightUniforms(shadowVP: matrix_identity_float4x4, pos: .zero, dir: .zero, intensity: .zero, params: .zero, shadow: .zero)] }
        let holes = input.apertures.isEmpty ? [SIMD4<Float>](repeating: .zero, count: 3) : input.apertures

        let w = rect.w, h = rect.h
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        t.usage = [.shaderRead, .shaderWrite]
        t.storageMode = .private
        let envMap = input.environment.flatMap { renderer.environmentTexture($0.map) }
        guard let instances = device.makeBuffer(bytes: table, length: table.count * MemoryLayout<Instance>.stride),
              let lightBuffer = device.makeBuffer(bytes: lights, length: lights.count * MemoryLayout<LightUniforms>.stride),
              let holeBuffer = device.makeBuffer(bytes: holes, length: holes.count * 16),
              let bumpBuffer = device.makeBuffer(bytes: bumps, length: bumps.count * MemoryLayout<MTLResourceID>.stride),
              let accum = device.makeBuffer(length: w * h * 16), let stats = device.makeBuffer(length: w * h * 8),
              let guide = device.makeBuffer(length: w * h * 32),
              let target = device.makeTexture(descriptor: t) else { throw RendererError.allocation }
        memset(accum.contents(), 0, accum.length)
        memset(stats.contents(), 0, stats.length)
        memset(guide.contents(), 0, guide.length)

        let clamp = Self.fireflyClamp(exposure: input.exposure)
        let inverse = input.view.inverse
        let uniforms = Trace(
            camera: inverse,
            lens: [1 / input.proj.columns.0.x, 1 / input.proj.columns.1.y, apertureM, apertureM > 0 ? input.focusM : 1],
            iris: [input.lens.x, input.lens.y, input.lens.z, clamp],
            sky: SIMD4(input.sky / .pi, input.skyFill != nil ? 1 : 0),
            env: [input.environment?.light.scale ?? 0, input.environment?.rotation ?? 0, envMap != nil ? 1 : 0, 0],
            size: [UInt32(w), UInt32(h), 0, probes != nil ? 1 : 0],
            counts: [UInt32(source.count), UInt32(input.apertures.count / 3), UInt32(input.openWindows), finish ? 1 : 0])
        job = Job(input: input, rect: rect, width: width, height: height, scene: scene, primitives: primitives, instances: instances,
                  lights: lightBuffer, holes: holeBuffer, accum: accum, stats: stats, bumps: bumpBuffer, guide: guide,
                  probes: probes.flatMap { device.makeBuffer(bytes: $0, length: $0.count * MemoryLayout<PathProbe>.stride) },
                  resources: resources, env: envMap == nil ? blank : envMap!, uniforms: uniforms, target: target, ies: renderer.iesAtlas(source))
    }

    /// One band of one sample per pixel, sized to about 25 ms of GPU. `samples` counts finished passes over the picture;
    /// `noise` is the relative standard error of the 95th percentile tile (updated every few passes).
    @discardableResult
    public func step() throws -> (samples: Int, noise: Double) {
        guard var j = job else { return (0, .infinity) }
        let rows = min(j.rows, j.rect.h - j.row)
        var u = j.uniforms
        u.size.z = UInt32(j.row)
        guard let cb = queue.makeCommandBuffer(), let e = cb.makeComputeCommandEncoder() else { throw RendererError.allocation }
        e.setComputePipelineState(trace)
        e.setBytes(&u, length: MemoryLayout<Trace>.stride, index: 0)
        e.setAccelerationStructure(j.scene, bufferIndex: 1)
        e.setBuffer(j.instances, offset: 0, index: 2)
        e.setBuffer(j.lights, offset: 0, index: 3)
        e.setBuffer(j.holes, offset: 0, index: 4)
        e.setBuffer(j.accum, offset: 0, index: 5)
        e.setBuffer(j.stats, offset: 0, index: 6)
        e.setBuffer(j.probes ?? j.accum, offset: 0, index: 7)
        e.setTexture(j.env, index: 0)
        e.setTexture(j.ies, index: 6)
        e.setBuffer(j.bumps, offset: 0, index: 8)
        e.setBuffer(j.guide, offset: 0, index: 9)
        e.useResources(j.resources, usage: .read)
        e.useResources(j.primitives, usage: .read)
        e.dispatchThreads(MTLSize(width: j.rect.w, height: rows, depth: 1),
                          threadsPerThreadgroup: MTLSize(width: trace.threadExecutionWidth, height: max(1, min(8, trace.maxTotalThreadsPerThreadgroup / trace.threadExecutionWidth)), depth: 1))
        e.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if let error = cb.error { throw RendererError.gpu(error.localizedDescription) }
        let ms = (cb.gpuEndTime - cb.gpuStartTime) * 1000
        worstGPUms = max(worstGPUms, ms)
        j.row += rows
        // Sized by the costliest rows seen, not the last band: sky above a set is far cheaper than the set below it.
        // The first pass has not seen the whole picture, so it stays small.
        j.perRow = max(j.perRow * 0.995, ms / Double(rows))
        j.rows = max(1, min(j.rows * 2, j.samples == 0 ? 16 : j.rect.h, Int(20 / max(j.perRow, 1e-3))))
        if j.row >= j.rect.h {
            j.row = 0
            j.samples += 1
            if j.samples >= 4, j.samples % 4 == 0 { j.noise = Self.noise(j.accum, j.stats, width: j.rect.w, height: j.rect.h, exposure: j.input.exposure) }
        }
        job = j
        return (j.samples, j.noise)
    }

    /// Relative standard error of each pixel's mean luminance, averaged over 16 x 9 tiles; the 95th percentile tile.
    static func noise(_ accum: MTLBuffer, _ stats: MTLBuffer, width w: Int, height h: Int, exposure: Float) -> Double {
        let a = accum.contents().bindMemory(to: SIMD4<Float>.self, capacity: w * h)
        let s = stats.contents().bindMemory(to: SIMD2<Float>.self, capacity: w * h)
        let floor = 0.018 / Double(max(exposure, 1e-9))   // 10% of middle grey: near-black pixels do not count as noisy (ASSUMED)
        var tiles = [(sum: Double, count: Int)](repeating: (0, 0), count: 144)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x, n = Double(s[i].y)
                guard n > 1 else { continue }
                let mean = Double(0.2126 * a[i].x + 0.7152 * a[i].y + 0.0722 * a[i].z) / n
                let error = (max(0, Double(s[i].x) / n - mean * mean) / (n - 1)).squareRoot()
                let t = y * 9 / h * 16 + x * 16 / w
                tiles[t].sum += error / max(mean, floor)
                tiles[t].count += 1
            }
        }
        let errors = tiles.filter { $0.count > 0 }.map { $0.sum / Double($0.count) }.sorted()
        return errors.isEmpty ? 0 : errors[min(errors.count - 1, Int(0.95 * Double(errors.count)))]
    }

    private func picture<T>(_ format: MTLPixelFormat) throws -> (pixels: [T], width: Int, height: Int) {
        guard let j = job, let cb = queue.makeCommandBuffer(), let e = cb.makeComputeCommandEncoder() else { throw RendererError.allocation }
        let grid = MTLSize(width: j.rect.w, height: j.rect.h, depth: 1)
        let group = MTLSize(width: resolve.threadExecutionWidth, height: 4, depth: 1)
        if finish, j.samples >= 16 {
            let bytes = j.rect.w * j.rect.h * 16
            guard var a = device.makeBuffer(length: bytes, options: .storageModePrivate),
                  var b = device.makeBuffer(length: bytes, options: .storageModePrivate) else { e.endEncoding(); throw RendererError.allocation }
            var size = SIMD2<UInt32>(UInt32(j.rect.w), UInt32(j.rect.h))
            e.setComputePipelineState(demodulate)
            e.setBytes(&size, length: 8, index: 0)
            for (i, buffer) in [j.accum, j.stats, j.guide, a].enumerated() { e.setBuffer(buffer, offset: 0, index: i + 1) }
            e.dispatchThreads(grid, threadsPerThreadgroup: group)
            e.setComputePipelineState(atrous)
            for spacing in [Int32(1), 2, 4, 8] {
                var s = spacing
                e.setBytes(&size, length: 8, index: 0)
                e.setBytes(&s, length: 4, index: 1)
                for (i, buffer) in [j.accum, j.stats, j.guide, a, b].enumerated() { e.setBuffer(buffer, offset: 0, index: i + 2) }
                e.dispatchThreads(grid, threadsPerThreadgroup: group)
                swap(&a, &b)
            }
            e.setComputePipelineState(remodulate)
            for (i, buffer) in [j.accum, j.stats, j.guide, a].enumerated() { e.setBuffer(buffer, offset: 0, index: i) }
        } else {
            e.setComputePipelineState(resolve)
            e.setBuffer(j.accum, offset: 0, index: 0)
            e.setBuffer(j.stats, offset: 0, index: 1)
        }
        e.setTexture(j.target, index: 0)
        e.dispatchThreads(grid, threadsPerThreadgroup: group)
        e.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if let error = cb.error { throw RendererError.gpu(error.localizedDescription) }
        return (try renderer.present(j.target, j.input, rect: j.rect, width: j.width, height: j.height, format: format), j.width, j.height)
    }

    /// Through the raster's post pass (tone map, vignette, haze). Pixels not yet sampled are black.
    public func image() throws -> CGImage {
        let p: (pixels: [UInt8], width: Int, height: Int) = try picture(.rgba8Unorm)
        return try Renderer.cgImage(p.pixels, width: p.width, height: p.height, display: job?.input.display ?? .srgb)
    }

    /// As `Renderer.renderLinear`: exposed, before the tone curve.
    func linear() throws -> [SIMD4<Float>] {
        let p: (pixels: [SIMD4<Float16>], width: Int, height: Int) = try picture(.rgba16Float)
        return p.pixels.map { SIMD4<Float>(Float($0.x), Float($0.y), Float($0.z), Float($0.w)) }
    }

    /// Mean luminance per probe, cd/m².
    func probeLuminance() -> [Double] {
        guard let j = job else { return [] }
        let n = j.rect.w * j.rect.h
        let a = j.accum.contents().bindMemory(to: SIMD4<Float>.self, capacity: n), s = j.stats.contents().bindMemory(to: SIMD2<Float>.self, capacity: n)
        return (0..<n).map { Double(0.2126 * a[$0].x + 0.7152 * a[$0].y + 0.0722 * a[$0].z) / Double(max(s[$0].y, 1)) }
    }

    /// Steps until `cap` samples or the noise target. For headless use and tests.
    @discardableResult
    public func run(cap: Int, noiseTarget: Double = PathTracer.noiseTarget) throws -> (samples: Int, noise: Double) {
        var r = (samples: 0, noise: Double.infinity)
        guard job != nil else { return r }   // `step` answers (0, inf) forever before `start`
        repeat { r = try step() } while r.samples < cap && !(r.noise <= noiseTarget && r.samples >= 16)
        return r
    }
}
