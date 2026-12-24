import Metal
import SetLightCore
import simd

/// What the indirect light depends on. Camera, orbit and exposure are absent on purpose.
struct BounceKey: Equatable {
    var room: Room
    var character: Mannequin
    var others: [Mannequin]?
    var lights: [LightInstance]
    var fixtures: [FixtureSpec]
    var characters: [CharacterAsset] = []
    var props: [PropInstance] = []
    var hidden: [String]? = nil
    var grips: [GripInstance] = []
    var loading = 0              // imported models still being read: their size is not yet known
    var environment: SkyEnvironment? = nil
    var haze: Haze? = nil
}

struct GPUPatch { var center, normal, du, dv: SIMD4<Float> }   // center.w: area

/// Owns the patches, form factors, exitance and the two kernels.
@MainActor
final class Bounce {
    private static let perFrame = 8, total = 100
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let gather, gatherBetween: MTLComputePipelineState
    private let library: MTLLibrary
    private var directPipelines: [Int: MTLComputePipelineState] = [:]   // by nets (1) and haze (2), made on use

    private(set) var patches: [Radiosity.Patch] = []
    private(set) var M: [SIMD3<Float>] = []
    private(set) var indirect: MTLBuffer?   // one float3 per receiver vertex, receivers in draw order
    private(set) var converged = true
    private var geometry: (room: Room, F: [Float])?   // albedos cleared
    private var patchBuffer: MTLBuffer?
    private(set) var Ed: [SIMD3<Float>] = []
    private var key: BounceKey?
    private var iterations = 0

    init(device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary) throws {
        self.device = device
        self.queue = queue
        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            guard let f = library.makeFunction(name: name) else { throw RendererError.allocation }
            return try device.makeComputePipelineState(function: f)
        }
        self.library = library
        gather = try pipeline("gatherIndirect")
        gatherBetween = try pipeline("gatherBetween")
        directPipelines[0] = try device.makeComputePipelineState(function: Renderer.function(library, "patchDirect", nets: false))
    }

    func disable() { converged = true }

    /// What the form factors depend on: the room without its finishes, and of its openings only those cut through a wall.
    private static func shape(_ room: Room) -> Room {
        var shape = room.bare
        (shape.floorAlbedo, shape.wallAlbedo, shape.ceilingAlbedo) = (0, 0, 0)
        let gaps = room.gaps
        (shape.windows, shape.skyLuminance, shape.cyc, shape.cycColor, shape.wallColor, shape.floorColor) = (gaps.isEmpty ? nil : gaps, nil, nil, nil, nil, nil)
        if shape.outdoor != nil { shape.outdoor = Outdoor() }   // ground-only geometry, whatever the sun does
        shape.daylight = nil
        return shape
    }

    /// The frame's nets, set by the renderer before any pass.
    var nets: MTLBuffer?
    var ies: MTLTexture?   // atlas for the lights in `lights`, bound at 6
    var hasNets = false
    var hasHaze = false

    private var direct: MTLComputePipelineState? {
        let key = (hasNets ? 1 : 0) + (hasHaze ? 2 : 0)
        if directPipelines[key] == nil, let f = try? Renderer.function(library, "patchDirect", nets: hasNets, haze: hasHaze) {
            directPipelines[key] = try? device.makeComputePipelineState(function: f)
        }
        return directPipelines[key]
    }
    var apertures: MTLBuffer?
    /// Flags, boards and frames standing in the way of the bounce, set by the renderer before `update`.
    var blockers: [Radiosity.Blocker] = []

    /// Lux (rgb) on each patch from `lights`, with the surfaces' own shading function and shadow maps.
    /// `encodeShadows` runs first in the same command buffer. Waits for the result.
    func directLux(_ gpu: [GPUPatch], lights: MTLBuffer, lightCount: Int, maps: MTLTexture,
                   encodeShadows: (MTLCommandBuffer) -> Bool) -> [SIMD3<Float>]? {
        let n = gpu.count
        guard n > 0, let patches = device.makeBuffer(bytes: gpu, length: n * MemoryLayout<GPUPatch>.stride),
              let out = device.makeBuffer(length: n * 16), let cb = queue.makeCommandBuffer(),
              let direct, encodeShadows(cb), let e = cb.makeComputeCommandEncoder() else { return nil }
        var count = UInt32(lightCount)
        e.setBuffer(patches, offset: 0, index: 0)
        e.setBuffer(out, offset: 0, index: 1)
        e.setBytes(&count, length: 4, index: 2)
        e.setBuffer(lights, offset: 0, index: 4)
        e.setBuffer(nets, offset: 0, index: 7)
        e.setBuffer(apertures, offset: 0, index: 8)
        e.setTexture(maps, index: 0)
        e.setTexture(ies, index: 6)
        dispatch(e, direct, n)
        e.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        guard cb.error == nil else { return nil }
        return Array(UnsafeBufferPointer(start: out.contents().bindMemory(to: SIMD3<Float>.self, capacity: n), count: n))
    }

    /// Brings `indirect` up to date. `encodeShadows` fills `maps` and returns false on failure.
    /// A nil `key` always recomputes. `full` solves to convergence (stills); otherwise 8 iterations per call.
    /// Returns true if the shadow maps were rendered.
    @discardableResult
    func update(room: Room, key newKey: BounceKey?, draws: [Draw], lights: MTLBuffer, lightCount: Int,
                maps: MTLTexture, full: Bool, hold: Bool = false, skyFill: SkyFill? = nil, encodeShadows: (MTLCommandBuffer) -> Bool) -> Bool {
        // Hold the last solution while dragging, as long as it still lines up: same room shell, same vertices.
        let vertexCount = draws.reduce(0) { $0 + ($1.item.receivesBounce ? $1.item.mesh.positions.count : 0) }
        if hold, let indirect, indirect.length == max(1, vertexCount) * 16, geometry?.room == Self.shape(room) {
            converged = true
            return false
        }
        let dirty = newKey == nil || newKey != key || indirect == nil
        if !dirty && converged { return false }

        var cold = M.isEmpty
        if dirty {
            let shape = Self.shape(room)
            let new = Radiosity.patches(room: room)
            if geometry?.room != shape {
                geometry = (shape, Radiosity.formFactors(new, h: Radiosity.patchSize(room: room), closed: room.isSealed, blockers: room.wallBlockers))
                cold = true
            }
            patches = new
            let gpu = new.map { GPUPatch(center: SIMD4($0.center, $0.area), normal: SIMD4($0.normal, 0), du: SIMD4($0.du, 0), dv: SIMD4($0.dv, 0)) }
            patchBuffer = device.makeBuffer(bytes: gpu, length: gpu.count * MemoryLayout<GPUPatch>.stride)
        }
        guard let F = geometry?.F, let patchBuffer else { return false }
        let n = patches.count
        var shadowed = false

        if dirty {
            let gpu = patches.map { GPUPatch(center: SIMD4($0.center, $0.area), normal: SIMD4($0.normal, 0), du: SIMD4($0.du, 0), dv: SIMD4($0.dv, 0)) }
            guard let e = directLux(gpu, lights: lights, lightCount: lightCount, maps: maps, encodeShadows: encodeShadows) else { return false }
            let sky = Renderer.sky(room)
            Ed = zip(patches, e).map { $1 + (skyFill?.lux($0.normal) ?? sky * (1 + $0.normal.y) / 2) }
            iterations = 0
            shadowed = true
        }

        let budget = full || cold ? Self.total - iterations : min(Self.perFrame, Self.total - iterations)
        let s = Radiosity.solve(F: F, colour: patches.map(\.colour), Ed: Ed, warm: cold ? nil : M, maxIter: budget)
        M = s.M
        iterations += s.iterations
        converged = s.converged || iterations >= Self.total

        // A fresh buffer each time: frames still in flight keep reading the old one.
        let receivers = draws.filter { $0.item.receivesBounce }
        let vertices = receivers.reduce(0) { $0 + $1.item.mesh.positions.count }
        guard let out = device.makeBuffer(length: max(1, vertices) * 16), let cb = queue.makeCommandBuffer(),
              let e = cb.makeComputeCommandEncoder() else { return shadowed }
        var count = UInt32(n), offset = 0
        var held = UInt32(blockers.count)
        let packed = blockers.isEmpty ? [SIMD4<Float>](repeating: .zero, count: 3)
            : blockers.flatMap { [SIMD4($0.centre, $0.pass), SIMD4($0.du, 0), SIMD4($0.dv, 0)] }
        e.setBytes(&held, length: 4, index: 8)
        e.setBuffer(device.makeBuffer(bytes: packed, length: packed.count * 16), offset: 0, index: 7)
        e.setBuffer(patchBuffer, offset: 0, index: 0)
        e.setBytes(&count, length: 4, index: 2)
        e.setBuffer(M.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }, offset: 0, index: 6)
        for d in receivers {
            var u = d.u
            e.setBuffer(d.p, offset: 0, index: 3)
            e.setBuffer(d.n, offset: 0, index: 4)
            e.setBytes(&u, length: MemoryLayout<ItemUniforms>.stride, index: 5)
            e.setBuffer(out, offset: offset * 16, index: 1)
            // one SIMD group per vertex: whole groups, so no lane reads past the vertices
            let w = gather.threadExecutionWidth
            e.setComputePipelineState(gather)
            var own = UInt32(d.item.mesh.positions.count - d.item.mesh.between.count)
            e.dispatchThreads(MTLSize(width: Int(own) * w, height: 1, depth: 1),
                              threadsPerThreadgroup: MTLSize(width: w, height: 1, depth: 1))
            if let ends = d.between {
                e.setBuffer(ends, offset: 0, index: 0)
                e.setBytes(&own, length: 4, index: 2)
                dispatch(e, gatherBetween, d.item.mesh.between.count)
                e.setBuffer(patchBuffer, offset: 0, index: 0)
                e.setBytes(&count, length: 4, index: 2)
            }
            offset += d.item.mesh.positions.count
        }
        e.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if cb.error == nil {
            indirect = out
            key = newKey
        }
        return shadowed
    }

    private func dispatch(_ e: MTLComputeCommandEncoder, _ p: MTLComputePipelineState, _ count: Int) {
        e.setComputePipelineState(p)
        e.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                          threadsPerThreadgroup: MTLSize(width: min(count, p.threadExecutionWidth), height: 1, depth: 1))
    }
}
