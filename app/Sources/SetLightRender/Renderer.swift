import CoreGraphics
import Foundation
import Metal
import MetalKit
import SetLightCore
import simd

public enum RendererError: Error { case allocation, gpu(String), export(String) }

private struct SHUniforms { var a = SIMD4<Float>(), b = SIMD4<Float>(), c = SIMD4<Float>(), d = SIMD4<Float>(), e = SIMD4<Float>(), f = SIMD4<Float>(), g = SIMD4<Float>(), h = SIMD4<Float>(), i = SIMD4<Float>() }
private struct FrameUniforms { var view, viewProj: simd_float4x4; var eye, info, sky: SIMD4<Float>; var sh = SHUniforms(); var haze: SIMD4<Float> = .zero }
private struct FogUniforms { var inverse: simd_float4x4; var tint: SIMD4<Float> }
private struct BackUniforms { var inverse: simd_float4x4; var eye, p: SIMD4<Float> }
/// Indirect lux on +x, -x, +y, -y, +z, -z.
struct AmbientCube { var px, nx, py, ny, pz, nz: SIMD4<Float> }
struct ItemUniforms { var model, normal: simd_float4x4; var color, info: SIMD4<Float>; var shade: SIMD4<Float> = .zero; var cube = AmbientCube(px: .zero, nx: .zero, py: .zero, ny: .zero, pz: .zero, nz: .zero); var glow: SIMD4<Float> = .zero }
struct LightUniforms { var shadowVP: simd_float4x4; var pos, dir, intensity, params, shadow: SIMD4<Float>; var iesR = SIMD4<Float>(0, 0, 0, -1), iesU = SIMD4<Float>.zero }

/// A mesh uploaded for drawing.
struct Draw {
    var item: DrawItem; var p, n, i: MTLBuffer; var u: ItemUniforms
    var uv: MTLBuffer? = nil; var colors: MTLBuffer? = nil; var albedo: MTLTexture? = nil; var normalMap: MTLTexture? = nil
    var surface: MTLTexture? = nil   // roughness and metal, or how much each texel shines; u.glow.w says which
    var rounded = false              // its mesh is `smoothed`: shadows and occlusion draw the plain one inside it
    var coarse: MTLBuffer? = nil, between: MTLBuffer? = nil
    /// Indices for the passes that only need the shape.
    var hull: (buffer: MTLBuffer, count: Int) { coarse.map { ($0, item.mesh.coarse.count) } ?? (i, item.mesh.indices.count) }
    var glow: (id: UUID, normal: SIMD3<Float>)? = nil   // a frame face: drawn with the luminance leaving it
}

/// Everything the passes need; tests build it directly.
struct FrameInput {
    var items: [DrawItem] = []
    var draws: [Draw]? = nil   // already uploaded `items`
    var lights: [RenderLight]
    var view: simd_float4x4
    var proj: simd_float4x4
    var kind: ViewKind
    var exposure: Float
    var cocInfinityPx: Float = 0   // blur diameter at infinity; 0 = no depth of field
    var focusM: Float = 1
    var falseColor = false
    var lens: SIMD4<Float> = [0, 0, 1, 0]   // as PostUniforms; the default is a round, spherical lens
    var vignette: SIMD4<Float> = .zero      // none
    var room: Room? = nil             // nil = no bounce
    var bounceKey: BounceKey? = nil   // nil = recompute every frame
    var grips: [GripSurface] = []     // boards and frames re-emit the light that reaches them
    var leaves: [GripSurface] = []    // barn doors: they only hold light back
    var walls: [[SIMD4<Float>]] = []  // walls between a light and the set, see Room.wallQuads. The path tracer meets the walls themselves
    var people: [SIMD4<Float>] = []   // for the meter, see Occluders
    var sky: SIMD3<Float> = .zero     // outdoor sky: lux on level ground, per channel
    var apertures: [SIMD4<Float>] = []   // origin, u, v per rectangle that lets the sun into a room
    var openWindows = 0                  // this many leading apertures are cut out of the room faces
    var environment: (map: EnvironmentMap, light: SkyFill, rotation: Float)? = nil
    var skyFill: SkyFill? = nil          // environment irradiance instead of the uniform sky
    var haze: Haze? = nil
    var hazeG = Float(Haze.g)            // tests set 0
    var hazeAmbient: SIMD3<Float>? = nil // outdoor cd/m² all round; nil = the room's mean bounce
    var colour: ColourFrame? = nil       // camera colour pipeline of the monitor and stills; nil = Scene look, no noise
    var look: SIMD4<Float> = [1, 1, 1, 0]   // ColourSetup.look: white balance gain, soft curve
    var display: DisplayPrimaries? = nil // output encoding of the monitor and stills; nil = sRGB
    var grade: GradeBake? = nil          // Colour page: levels, curves, primaries; nil = none
    var fx: LensFrame? = nil             // lens character (bokeh shape, cat-eye, falloff, flare); nil = the plain lens
}

/// Which third-eye beam cones and camera frustum to draw.
public struct Gizmos: Equatable, Sendable {
    public var camera: Bool
    public var lights: Set<UUID>?   // nil = every light
    public init(camera: Bool, lights: Set<UUID>?) { self.camera = camera; self.lights = lights }
    public static let all = Gizmos(camera: true, lights: nil)
}

@MainActor
public final class Renderer {
    public var gizmos = Gizmos.all
    /// Zebra level (0 off) and focus peaking, for the on-screen monitor only.
    public var zebraLevel: Float = 0, peaking = false
    /// Set while the user drags: keep the last bounce and board light instead of solving them again each frame
    /// (both wait for the GPU on the main thread). The first frame with this off brings them up to date.
    public var deferBounce = false
    /// The .cube behind the LUT view (parsed by the caller; nil = none loaded). Uploaded to the GPU on first use after a change.
    public var lut: CubeLUT? { didSet { lutGPU = nil; lutDirty = true } }
    private var lutGPU: (t3: MTLTexture, t1: MTLTexture)?
    private var lutDirty = false
    private var gradeCache: (bake: GradeBake, texture: MTLTexture)?
    private var lastGrade: MTLTexture?
    private func gradeTexture(_ b: GradeBake?) -> MTLTexture? {
        guard let b else { return nil }
        if gradeCache?.bake != b, let t = GradeTexture.make(device, b) { gradeCache = (b, t) }
        return gradeCache?.texture
    }
    private func lutTextures() -> (t3: MTLTexture, t1: MTLTexture)? {
        if lutDirty { lutGPU = lut.flatMap { LUTTextures.make(device, $0) }; lutDirty = false }
        return lutGPU
    }
    private let device: MTLDevice
    /// The app's views draw with it too: shadow maps outlive a frame, and Metal orders their use within one queue only.
    public let queue: MTLCommandQueue
    private var scenePipelines: [Int: MTLRenderPipelineState] = [:]   // by nets (1), scenery (2), haze (4) and cuts (8), made on use
    private let library: MTLLibrary
    private let sceneDescriptor: MTLRenderPipelineDescriptor
    private var textures: [URL: MTLTexture] = [:]   // trimmed to what is drawn after each static rebuild
    private var modelTextures: [UUID: MTLTexture] = [:]
    private let backPipeline: MTLRenderPipelineState
    private var fogPipelines: [String: MTLRenderPipelineState] = [:]
    private var fogTargets: [String: MTLTexture] = [:]
    var fogEnabled = true   // the cost test renders with and without
    private var lastScene: (frame: FrameUniforms, lights: MTLBuffer, nets: MTLBuffer, holes: MTLBuffer)?
    private let backDepth: MTLDepthStencilState
    private var envTexture: (id: UUID, texture: MTLTexture)?
    private let depthState: MTLDepthStencilState
    private let shadows: ShadowMaps
    private let occlusion: AmbientOcclusion
    private let tileResolve: MTLRenderPipelineState?   // nil: the plain resolve
    private var surfaces: [URL: (texture: MTLTexture, kind: Float)?] = [:]   // by albedo; nil = the asset has none
    private var netCount = 0
    private let post: PostProcess
    private var targets: [String: (msaa: MTLTexture, resolve: MTLTexture, depth: MTLTexture, resolvedDepth: MTLTexture?)] = [:]   // per view, full and reduced
    private var lastDepth: MTLTexture?   // third eye, last frame shown
    private static let samples = 4
    private var lastMonitor: (u: PostUniforms, source: MTLTexture)?   // what the waveform needs to re-read the last monitor frame
    /// While the lit scene changes from one frame to the next (a light, prop, grip or the sun dragged, playback), the
    /// scene pass renders at this scale of the picture and post-processing scales it up. The first frame after the
    /// change stops is full resolution again: `bounceConverged` stays false until then, so the view redraws by itself.
    /// Stills and exports are always full resolution. Measured on an M1 Pro: the 1080p monitor scene pass with four
    /// shadowed lights and soft board emitters is about 28 ms of GPU time at full size.
    static let movingScale = 0.75
    private var lastKey: [ViewKind: BounceKey] = [:]
    private var reduced = false   // the last frame drawn was a reduced moving frame
    public nonisolated static let scopeSize = (width: 192, height: 108)
    let bounce: Bounce
    // Building and uploading meshes is the main CPU cost; a light drag rebuilds only that light.
    private struct StaticKey: Equatable { var open: Bool; var room: Room; var camera: CameraRig; var fixtures: [FixtureSpec]; var characters: [CharacterAsset]; var props: [PropAsset]; var hidden: [String]?; var animation: Animation? }
    private var staticDraws: (key: StaticKey, draws: [Draw])?
    private var castDraws: [(who: Mannequin, draws: [Draw])] = []   // a walker re-uploads only itself
    private var lightDraws: [UUID: (light: LightInstance, draws: [Draw])] = [:]
    private var propDraws: [UUID: (prop: PropInstance, loading: Bool, draws: [Draw])] = [:]
    private var gripDraws: [UUID: (grip: GripInstance, draws: [Draw])] = [:]
    private var iesCache: (key: [UInt64], texture: MTLTexture)?
    private var iesTexture: MTLTexture?   // the atlas of the frame being drawn
    private typealias LitFace = (grip: GripSurface, side: Float, lux: SIMD3<Float>)
    private var gripLight: (key: BounceKey, faces: [LitFace], emitters: [RenderLight])?
    private var litFaces: [LitFace] = []
    private var occluders = Occluders()
    private var drawnShadows: [Float: simd_float4x4] = [:]   // slice -> matrix, of the casters below
    private var casters: [(p: MTLBuffer, cut: MTLTexture?, model: simd_float4x4)] = []
    private(set) var emitters: [RenderLight] = []        // boards and frames, from the last frame drawn
    private(set) var staticBuilds = 0, propBuilds = 0   // for tests

    /// False while bounce light is still iterating: draw again.
    public var bounceConverged: Bool { bounce.converged && !reduced }

    /// Indirect lux on a surface at `at` facing `normal`, from the last frame drawn.
    public func bounceLux(at p: SIMD3<Double>, normal n: SIMD3<Double>) -> Double {
        let e = Radiosity.gather(p: SIMD3<Float>(p), n: simd_normalize(SIMD3<Float>(n)), patches: bounce.patches, M: bounce.M,
                                 blockers: bounce.blockers)
        // light off boards and through frames counts as indirect too
        return Double(simd_dot(e, [0.2126, 0.7152, 0.0722])) + gripLux(at: p, normal: n).reduce(0) { $0 + $1.1 }
    }

    /// The part of `bounceLux` that comes off each board or through each frame, by grip id.
    public func gripLux(at p: SIMD3<Double>, normal n: SIMD3<Double>) -> [(UUID, Double)] {
        let n = simd_normalize(n)
        return emitters.map { ($0.id, $0.lux(at: p, normal: n, behind: occluders)) }
    }

    public init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw RendererError.allocation }
        self.queue = queue
        let library = try Self.library(device)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "sceneVertex")
        d.colorAttachments[0].pixelFormat = .rgba16Float
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = Self.samples
        self.library = library
        sceneDescriptor = d.copy() as! MTLRenderPipelineDescriptor
        d.fragmentFunction = try Self.function(library, "sceneFragment", nets: false)
        scenePipelines[8] = try device.makeRenderPipelineState(descriptor: d)
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual
        ds.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: ds) else { throw RendererError.allocation }
        self.depthState = depthState
        d.vertexFunction = library.makeFunction(name: "backVertex")
        d.fragmentFunction = library.makeFunction(name: "backFragment")
        backPipeline = try device.makeRenderPipelineState(descriptor: d)
        ds.isDepthWriteEnabled = false
        guard let backDepth = device.makeDepthStencilState(descriptor: ds) else { throw RendererError.allocation }
        self.backDepth = backDepth
        shadows = try ShadowMaps(device: device, library: library)
        occlusion = try AmbientOcclusion(device: device, library: library, depthState: depthState)
        let tile = MTLTileRenderPipelineDescriptor()
        tile.rasterSampleCount = Self.samples
        tile.colorAttachments[0].pixelFormat = .rgba16Float
        tile.threadgroupSizeMatchesTileSize = true
        if device.supportsFamily(.apple4), let f = library.makeFunction(name: "resolveTile") {
            tile.tileFunction = f
            tileResolve = try device.makeRenderPipelineState(tileDescriptor: tile, options: [], reflection: nil)
        } else {
            tileResolve = nil
        }
        post = PostProcess(device: device, library: library)
        bounce = try Bounce(device: device, queue: queue, library: library)
    }

    static func function(_ library: MTLLibrary, _ name: String, nets: Bool, scenery: Bool = false, haze: Bool = false, cuts: Bool = true) throws -> any MTLFunction {
        let v = MTLFunctionConstantValues()
        var on = nets
        v.setConstantValue(&on, type: .bool, index: 5)
        var more = scenery
        v.setConstantValue(&more, type: .bool, index: 6)
        var air = haze
        v.setConstantValue(&air, type: .bool, index: 7)
        var holes = cuts
        v.setConstantValue(&holes, type: .bool, index: 8)
        return try library.makeFunction(name: name, constantValues: v)
    }

    private func scenePipeline(nets: Bool, scenery: Bool, haze: Bool, cuts: Bool) -> MTLRenderPipelineState? {
        let key = (nets ? 1 : 0) + (scenery ? 2 : 0) + (haze ? 4 : 0) + (cuts ? 8 : 0)
        if let p = scenePipelines[key] { return p }
        sceneDescriptor.fragmentFunction = try? Self.function(library, "sceneFragment", nets: nets, scenery: scenery, haze: haze, cuts: cuts)
        scenePipelines[key] = try? device.makeRenderPipelineState(descriptor: sceneDescriptor)
        return scenePipelines[key]
    }

    private func fogPipeline(_ name: String, nets: Bool) -> MTLRenderPipelineState? {
        let key = name + (nets ? "-nets" : "")
        if let p = fogPipelines[key] { return p }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = try? Self.function(library, name, nets: nets)
        d.colorAttachments[0].pixelFormat = .rgba16Float
        fogPipelines[key] = try? device.makeRenderPipelineState(descriptor: d)
        return fogPipelines[key]
    }

    static func library(_ device: MTLDevice) throws -> MTLLibrary {
        let o = MTLCompileOptions()
        if device.supportsShaderBarycentricCoordinates { o.preprocessorMacros = ["HAS_BARYCENTRIC": NSNumber(value: 1)] }
        return try device.makeLibrary(source: Shaders.source, options: o)
    }

    /// Reads a small neutral copy of the last monitor frame (RGBA8, `scopeSize`). Renders no scene.
    /// `done` runs on a Metal thread; nothing happens before the first monitor frame.
    public func readScope(_ done: @escaping @Sendable ([UInt8]) -> Void) {
        let (w, h) = Self.scopeSize
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        // a new texture each time, so a read still in flight is never overwritten
        guard let (u, source) = lastMonitor, let target = device.makeTexture(descriptor: d), let cb = queue.makeCommandBuffer() else { return }
        nonisolated(unsafe) let read = target   // only the completion handler touches it again
        post.encodeScope(u, source: source, target: target, lut: lutTextures(), grade: lastGrade, commandBuffer: cb)
        cb.addCompletedHandler { @Sendable _ in
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            read.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            done(bytes)
        }
        cb.commit()
    }

    /// Clip depth under `p` (view points, view of `size`) in the last third-eye frame; nil for background.
    /// One texel, waited for: used once per gesture, not per frame.
    public func depth(at p: CGPoint, size: CGSize) -> Float? {
        guard let t = lastDepth, p.x >= 0, p.y >= 0, p.x < size.width, p.y < size.height,
              let out = device.makeBuffer(length: 4, options: .storageModeShared),
              let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return nil }
        let at = MTLOrigin(x: min(Int(p.x / size.width * Double(t.width)), t.width - 1),
                           y: min(Int(p.y / size.height * Double(t.height)), t.height - 1), z: 0)
        blit.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: at, sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                  to: out, destinationOffset: 0, destinationBytesPerRow: 4, destinationBytesPerImage: 4)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        let d = out.contents().load(as: Float.self)
        return cb.error == nil && d < 1 ? d : nil
    }

    public func draw(_ s: SceneDocument, _ c: Catalog, view: ViewKind, into: MTLRenderPassDescriptor,
                     size: CGSize, commandBuffer: MTLCommandBuffer) {
        let rect = Self.imageRect(s, c, view: view, width: Int(size.width), height: Int(size.height))
        encode(input(s, c, view: view, rect: rect), rect: rect, into: into, linear: false, commandBuffer: commandBuffer)
    }

    public func renderImage(_ s: SceneDocument, _ c: Catalog, view: ViewKind, width: Int, height: Int) throws -> CGImage {
        let rect = Self.imageRect(s, c, view: view, width: width, height: height)
        return try image(input(s, c, view: view, rect: rect), rect: rect, width: width, height: height)
    }

    /// HDR after exposure and depth of field, before tone mapping. Row-major, top row first.
    public func renderLinear(_ s: SceneDocument, _ c: Catalog, view: ViewKind, width: Int, height: Int) throws -> [SIMD4<Float>] {
        let rect = Self.imageRect(s, c, view: view, width: width, height: height)
        return try linear(input(s, c, view: view, rect: rect), rect: rect, width: width, height: height)
    }

    // MARK: Scene -> frame input

    /// The monitor is letterboxed to the desqueezed sensor aspect; the third eye fills the target.
    /// Sensor sizes are rounded to 0.01 mm, so a "16:9" one is not exactly 16:9: bars of under 0.5% are that rounding, and are filled.
    static func imageRect(_ s: SceneDocument, _ c: Catalog, view: ViewKind, width: Int, height: Int) -> (x: Int, y: Int, w: Int, h: Int) {
        let width = max(1, width), height = max(1, height)
        guard view == .monitor else { return (0, 0, width, height) }
        let m = c.imageSensor(s.camera), aspect = m.widthMm / m.heightMm
        var w = width, h = Int((Double(width) / aspect).rounded())
        if h > height { h = height; w = Int((Double(height) * aspect).rounded()) }
        if Double(width - w) < 0.005 * Double(width), Double(height - h) < 0.005 * Double(height) { (w, h) = (width, height) }
        w = max(1, min(w, width)); h = max(1, min(h, height))
        return ((width - w) / 2, (height - h) / 2, w, h)
    }

    func input(_ s: SceneDocument, _ c: Catalog, view: ViewKind, rect: (x: Int, y: Int, w: Int, h: Int)) -> FrameInput {
        let aspect = Double(rect.w) / Double(rect.h)
        let s = s.sunResolved
        var shell = s.room
        if shell.outdoor != nil { shell.outdoor = Outdoor() }   // dragging the sun rebuilds no geometry
        if let d = shell.daylight { shell.daylight = Outdoor(); shell.daylight?.cctSky = d.cctSky }
        let key = StaticKey(open: s.openWindows, room: shell, camera: s.camera, fixtures: c.fixtures, characters: c.characters, props: c.props, hidden: s.hidden, animation: s.animation)
        if staticDraws?.key.props != c.props { propDraws = [:] }
        if staticDraws?.key.fixtures != c.fixtures { lightDraws = [:] }
        if staticDraws?.key.characters != c.characters { castDraws = [] }
        var rebuilt = staticDraws?.key != key
        if rebuilt {
            staticDraws = (key, upload(SceneMeshes.build(static: s, c, characters: false)))
            staticBuilds += 1
        }
        var draws = (staticDraws?.draws ?? []).filter { !$0.item.isGizmo || gizmos.camera }
        var cast: [(who: Mannequin, draws: [Draw])] = []
        for (sel, who) in s.posedCast(c) where !s.isHidden(sel) {
            let entry = castDraws.first { $0.who == who } ?? {
                let items = SceneMeshes.characterItems(who, c)
                // a walker is rebuilt every frame: it keeps the plain mesh
                let still = who.motion == nil
                return (who, upload(still ? items.map { $0.maps == nil ? $0 : Self.rounded($0) } : items))
            }()
            cast.append(entry)
            draws += entry.draws
        }
        if cast.map(\.who.characterId) != castDraws.map(\.who.characterId) { rebuilt = true }   // drops textures nobody wears
        castDraws = cast
        var kept: [UUID: (light: LightInstance, draws: [Draw])] = [:]
        for l in s.visibleLights {
            let entry = lightDraws[l.id].flatMap { $0.light == l ? $0 : nil } ?? (light: l, draws: upload(SceneMeshes.build(light: l, c)))
            kept[l.id] = entry
            let cone = gizmos.lights?.contains(l.id) ?? true
            draws += entry.draws.filter { !$0.item.isGizmo || cone }
        }
        lightDraws = kept
        var keptProps: [UUID: (prop: PropInstance, loading: Bool, draws: [Draw])] = [:]
        for p in s.visibleProps {
            let loading = ImportedModel.path(p.asset).map(ImportedModel.isLoading) ?? false
            if let entry = propDraws[p.id], entry.prop == p, entry.loading == loading {
                keptProps[p.id] = entry
            } else {
                keptProps[p.id] = (p, loading, upload(SceneMeshes.build(prop: p, c)))
                propBuilds += 1
            }
            draws += keptProps[p.id]?.draws ?? []
        }
        propDraws = keptProps
        var keptGrips: [UUID: (grip: GripInstance, draws: [Draw])] = [:]
        for g in s.visibleGrips {
            let entry = gripDraws[g.id].flatMap { $0.grip == g ? $0 : nil } ?? {
                var up = upload(SceneMeshes.build(grip: g, c))
                if case .frame = c.modifier(g.modifierId)?.gripEffect {
                    for i in up.indices.prefix(2) { up[i].glow = (g.id, up[i].item.mesh.normals[0]) }
                }
                return (grip: g, draws: up)
            }()
            keptGrips[g.id] = entry
            draws += entry.draws
        }
        gripDraws = keptGrips
        // ponytail: switching back reloads from disk; an LRU if that is noticed
        if rebuilt {
            let used = Set(draws.compactMap(\.item.maps).flatMap { [$0.albedo, $0.normal].compactMap { $0 } })
            textures = textures.filter { used.contains($0.key) }
            surfaces = surfaces.filter { used.contains($0.key) }
        }
        let lights = Photometry.renderLights(s, c)
        let room = (s.bounce ?? true) && !s.isHidden(.room) ? s.room : nil
        let bounceKey = BounceKey(room: s.room, character: s.character, others: s.others, lights: s.visibleLights, fixtures: c.fixtures,
                                  characters: c.characters, props: s.visibleProps, hidden: s.hidden, grips: s.visibleGrips, loading: ImportedModel.loadingCount, environment: s.environment, haze: s.haze)
        let grips = s.gripSurfaces(c)
        let sky = Self.sky(s.room)
        let apertures = s.room.outdoor != nil ? [] : s.room.apertures.flatMap {
            [SIMD4(ViewMath.f3($0.origin), 0), SIMD4(ViewMath.f3($0.u), 0), SIMD4(ViewMath.f3($0.v), 0)]
        }
        let env = s.environmentLight.map { (map: $0.map, light: $0.light, rotation: Float((s.environment?.rotationDeg ?? 0) * .pi / 180)) }
        let fill = s.room.outdoor != nil && s.environment?.skyFill != false ? env?.light : nil
        let open = s.openWindows ? min(s.room.panes.count, 8) : 0
        func complete(_ f: FrameInput) -> FrameInput {
            var f = f
            (f.openWindows, f.environment, f.skyFill) = (open, env, fill)
            f.haze = s.haze
            (f.leaves, f.walls, f.people) = (s.leafSurfaces(c), s.wallQuads(lights), Occluders(s, c, lights: []).people)
            if view == .monitor { f.colour = ColourFrame.make(s, c, lutLoaded: lut != nil); f.grade = GradeBake.make(s.colour?.grade); f.display = s.colour?.displayPrimaries; f.look = s.colour?.look ?? [1, 1, 1, 0] }
            f.hazeAmbient = s.room.outdoor.map { ViewMath.f3(Haze.outdoorAmbient($0, floorAlbedo: s.room.floorAlbedo)) }
            return f
        }
        if view == .thirdEye {
            let m = ViewMath.orbit(s.orbit, aspect: aspect)
            // fixed viewing exposure: T4, 1/50 s, ISO 800; T22, ISO 100 under the sun
            let sunny = s.room.outdoor.map { $0.sunLux + $0.skyLux > 1000 } ?? false   // not a night exterior
            let sunInRoom = s.room.daylight != nil   // T8, ISO 400, so the sun patch does not clip
            return complete(FrameInput(draws: draws, lights: lights, view: m.view, proj: m.proj, kind: view,
                              exposure: Float(Exposure.scale(tStop: sunny ? 22 : sunInRoom ? 8 : 4, shutterS: 0.02, iso: sunny ? 100 : sunInRoom ? 400 : 800)), room: room, bounceKey: bounceKey, grips: grips, sky: sky, apertures: apertures))
        }
        let mode = c.imageSensor(s.camera), cam = s.camera
        let glass = c.lens(cam)
        let fx = glass.flatMap { LensFrame.build(character: $0.character, lens: $0, camera: cam, picture: mode, setup: s.lensSetup, widthPx: rect.w) }
        var seen = cam
        if let fx { seen.focalMm = fx.focalMm }   // focus breathing changes the view, not the depth of field
        let m = ViewMath.camera(seen, sensor: mode, aspect: aspect)
        let shutter = Exposure.shutterSeconds(angleDeg: cam.shutterAngleDeg, fps: cam.fps)
        // thin lens: coc(d) = coc(infinity) * |1 - focus/d|
        let coc = Optics.cocPixels(depthM: 1e7, camera: cam, sensor: mode, imageWidthPx: rect.w)
        let v = Optics.vignette(focalMm: cam.focalMm, picture: mode, cornerStops: glass.map(\.vignetteCornerStops) ?? 0)   // unknown lens id: no falloff
        return complete(FrameInput(draws: draws, lights: lights, view: m.view, proj: m.proj, kind: view,
                          exposure: Float(Exposure.scale(tStop: cam.tStop, shutterS: shutter, iso: cam.iso)),
                          cocInfinityPx: coc.isFinite ? Float(coc) : 0, focusM: Float(cam.focusM), falseColor: s.falseColor,
                          lens: [Float(glass?.apertureBlades ?? 0), Float((glass?.bladeRotationDeg ?? 0) * .pi / 180), Float(1 / (glass?.squeeze ?? 1)), 0],
                          vignette: [Float(v.kx), Float(v.ky), Float(v.stops ?? 0), v.stops == nil ? 1 : v.stops == 0 ? 0 : 2],
                          room: room, bounceKey: bounceKey, grips: grips, sky: sky, apertures: apertures, fx: fx))
    }

    /// A person or prop with its low-poly outline rounded.
    static func rounded(_ item: DrawItem) -> DrawItem {
        var round = item
        round.mesh = item.mesh.smoothed()
        // hair and brow cards sit a hair's breadth off the skin: the rounder skin must not poke through
        if item.maps?.alpha == true, item.surface == .matte {
            round.mesh.positions = zip(round.mesh.positions, round.mesh.normals).map { $0 + $1 * 0.0015 }
        }
        return round
    }

    static func sky(_ r: Room) -> SIMD3<Float> {
        guard let o = r.outdoor else { return .zero }
        let c = Colorimetry.rgb(cctK: o.cctSky ?? Outdoor.skyCct)
        return SIMD3(Float(c.x), Float(c.y), Float(c.z)) * Float(o.skyLux)
    }

    func upload(_ items: [DrawItem]) -> [Draw] {
        preload(items)
        return items.compactMap { item -> Draw? in
            let mesh = item.mesh
            guard !mesh.indices.isEmpty, !mesh.positions.isEmpty,
                  let p = buffer(mesh.positions),
                  let n = buffer(mesh.normals.count == mesh.positions.count ? mesh.normals : mesh.positions.map { _ in [0, 1, 0] }),
                  let i = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * 4) else { return nil }
            let color: SIMD3<Float>, type: Float
            switch item.material {
            case .diffuse(let a): color = a; type = 0
            case .emissive(let nits, let rgb): color = rgb * nits; type = 1
            case .overlay(let rgb): color = rgb; type = 2
            }
            let m = item.transform
            let normal = abs(m.determinant) > 1e-12 ? m.inverse.transpose : m
            var d = Draw(item: item, p: p, n: n, i: i, u: ItemUniforms(model: m, normal: normal, color: SIMD4(color, 1), info: [type, 0, 0, 0]))
            // roughness and F0 are ASSUMED; F0 0.028 is IOR 1.4
            switch item.surface {
            case .matte: break
            case .skin: d.u.shade = [0.6, 0.02, 1, 0]
            case .gloss(let roughness): d.u.shade = [roughness, 0.028, 0, 0]
            }
            if item.isShell { d.u.shade.w = 1 }
            if !mesh.between.isEmpty { (d.rounded, d.coarse, d.between) = (true, buffer(mesh.coarse), buffer(mesh.between)) }
            if mesh.colors.count == mesh.positions.count, let c = buffer(mesh.colors) { (d.colors, d.u.color.w) = (c, 2) }
            // an unreadable texture leaves the surface plain grey rather than white
            if let maps = item.maps {
                if mesh.uvs.count == mesh.positions.count, let albedo = texture(maps.albedo, srgb: true), let uv = buffer(mesh.uvs) {
                    d.uv = uv
                    d.albedo = albedo
                    d.normalMap = maps.normal.flatMap { texture($0, srgb: false) }
                    d.u.info.z = maps.alpha ? 2 : 1
                    d.u.info.w = d.normalMap == nil ? 0 : 1
                    if let s = surfaces[maps.albedo] ?? nil { (d.surface, d.u.glow.w) = (s.texture, s.kind) }
                } else {
                    d.u.color = [0.18, 0.18, 0.18, 1]
                }
            }
            if let t = item.image {
                if mesh.uvs.count == mesh.positions.count, let albedo = texture(t), let uv = buffer(mesh.uvs) {
                    (d.uv, d.albedo, d.u.info.z) = (uv, albedo, t.hasAlpha ? 2 : 1)   // 2: opacity cuts the surface and its shadow
                    d.normalMap = item.imageNormal.flatMap { texture($0, srgb: false) }
                    d.u.info.w = d.normalMap == nil ? 0 : 1
                } else {
                    d.u.color = [0.18, 0.18, 0.18, 1]
                }
            }
            return d
        }
    }

    /// For the thumbnail renderer, so 2048 px character textures never pile up.
    func purgeTextures() { (textures, modelTextures, surfaces) = ([:], [:], [:]) }
    var cachedTextureCount: Int { textures.count + modelTextures.count }

    func environmentTexture(_ map: EnvironmentMap) -> MTLTexture? {
        if let t = envTexture, t.id == map.id { return t.texture }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: EnvironmentMap.width, height: EnvironmentMap.height, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        map.pixels.withUnsafeBytes {
            t.replace(region: MTLRegionMake2D(0, 0, d.width, d.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: d.width * 16)
        }
        envTexture = (map.id, t)
        return t
    }

    // ponytail: kept for the renderer's life; a model file edited many times leaves its old textures behind
    private func texture(_ t: ModelTexture, srgb: Bool = true) -> MTLTexture? {
        // a normal map is data, not colour: the same image id may be read both ways
        let key = srgb ? t.id : UUID(uuid: { var u = t.id.uuid; u.0 ^= 0xFF; return u }())
        if let hit = modelTextures[key] { return hit }
        let made = try? MTKTextureLoader(device: device).newTexture(cgImage: t.image, options: [
            .SRGB: true, .generateMipmaps: true,
            .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue,
        ])
        // The loader ignores .SRGB for a CGImage: read the texels as sRGB through a view.
        let decoded = switch (srgb, made?.pixelFormat) {
        case (true, .rgba8Unorm): made?.makeTextureView(pixelFormat: .rgba8Unorm_srgb)
        case (true, .bgra8Unorm): made?.makeTextureView(pixelFormat: .bgra8Unorm_srgb)
        default: made
        }
        modelTextures[key] = decoded
        return decoded
    }

    func texture(_ url: URL, srgb: Bool) -> MTLTexture? {
        if let t = textures[url] { return t }
        let t = Self.load(url, srgb: srgb, device: device)
        textures[url] = t
        return t
    }

    private nonisolated static func load(_ url: URL, srgb: Bool, device: any MTLDevice) -> MTLTexture? {
        let t = try? MTKTextureLoader(device: device).newTexture(URL: url, options: [
            .SRGB: srgb, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft,
            .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue,
        ])
        guard let t, t.pixelFormat == .r8Unorm || t.pixelFormat == .r8Unorm_srgb else { return t }
        // a grey picture has one channel, which would show red
        return t.makeTextureView(pixelFormat: t.pixelFormat, textureType: t.textureType, levels: 0..<t.mipmapLevelCount, slices: 0..<1,
                                 swizzle: MTLTextureSwizzleChannels(red: .red, green: .red, blue: .red, alpha: .one))
    }

    /// The map beside an albedo texture that says how it reflects, if tools_scripts/surface_maps.py has put one there.
    /// 1: Poly Haven's ARM (occlusion, roughness, metal), 2: Rocketbox's specular.
    private static func surfaceMap(_ albedo: URL) -> (url: URL, kind: Float)? {
        let name = albedo.lastPathComponent
        for (from, to, kind) in [("_diff_1k", "_arm_1k", Float(1)), ("_color", "_specular", 2), ("diffuse.jpg", "arm.jpg", 1), ("neutral.jpg", "arm.jpg", 1)] where name.contains(from) {
            let url = albedo.deletingLastPathComponent().appending(path: name.replacingOccurrences(of: from, with: to))
            if FileManager.default.fileExists(atPath: url.path) { return (url, kind) }
        }
        return nil
    }

    /// Decoding the PNGs is most of a preset's first frame, so the ones not yet loaded are decoded side by side.
    private func preload(_ items: [DrawItem]) {
        var wanted: [URL: Bool] = [:]   // url -> sRGB
        var gloss: [(albedo: URL, url: URL, kind: Float)] = []
        for maps in items.compactMap(\.maps) {
            wanted[maps.albedo] = true
            if let n = maps.normal { wanted[n] = false }
            if surfaces[maps.albedo] == nil {
                surfaces[maps.albedo] = .some(nil)
                if let s = Self.surfaceMap(maps.albedo) { gloss.append((maps.albedo, s.url, s.kind)) }
            }
        }
        let missing = wanted.filter { textures[$0.key] == nil }.map { (url: $0.key, srgb: $0.value) } + gloss.map { (url: $0.url, srgb: false) }
        guard missing.count > 0 else { return }
        nonisolated(unsafe) var loaded = [MTLTexture?](repeating: nil, count: missing.count)
        loaded.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer   // each iteration writes its own element
            let device = device
            DispatchQueue.concurrentPerform(iterations: missing.count) { i in
                out[i] = Self.load(missing[i].url, srgb: missing[i].srgb, device: device)
            }
        }
        let plain = missing.count - gloss.count
        for (m, t) in zip(missing, loaded).prefix(plain) { textures[m.url] = t }
        for (g, t) in zip(gloss, loaded.dropFirst(plain)) { surfaces[g.albedo] = t.map { ($0, g.kind) } }
    }

    private func buffer<T: BitwiseCopyable>(_ v: [T]) -> MTLBuffer? {
        device.makeBuffer(bytes: v, length: v.count * MemoryLayout<T>.stride)
    }

    // MARK: Offscreen

    func image(_ input: FrameInput, rect: (x: Int, y: Int, w: Int, h: Int), width: Int, height: Int) throws -> CGImage {
        let bytes: [UInt8] = try offscreen(input, rect: rect, width: width, height: height, format: .rgba8Unorm, linear: false)
        return try Self.cgImage(bytes, width: width, height: height, display: input.display ?? .srgb)
    }

    /// Tagged with the output encoding's colour space, so a P3 or Rec.2020 picture is read back correctly.
    /// Rec.2020 uses ColorSync's ITU-R 2020 space; that its curve is the BT.2020 one used in the shader is ASSUMED.
    static func cgImage(_ bytes: [UInt8], width: Int, height: Int, display: DisplayPrimaries = .srgb) throws -> CGImage {
        let name = switch display { case .srgb: CGColorSpace.sRGB; case .p3: CGColorSpace.displayP3; case .rec2020: CGColorSpace.itur_2020 }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: name),
              let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw RendererError.allocation }
        return img
    }

    func linear(_ input: FrameInput, rect: (x: Int, y: Int, w: Int, h: Int), width: Int, height: Int) throws -> [SIMD4<Float>] {
        let half: [SIMD4<Float16>] = try offscreen(input, rect: rect, width: width, height: height, format: .rgba16Float, linear: true)
        return half.map { SIMD4<Float>(Float($0.x), Float($0.y), Float($0.z), Float($0.w)) }
    }

    private func offscreen<T>(_ input: FrameInput, rect: (x: Int, y: Int, w: Int, h: Int), width: Int, height: Int,
                              format: MTLPixelFormat, linear: Bool) throws -> [T] {
        try readBack(width: width, height: height, format: format) { pass, cb in
            encode(input, rect: rect, into: pass, linear: linear, full: true, commandBuffer: cb)
        }
    }

    private func readBack<T>(width: Int, height: Int, format: MTLPixelFormat,
                             _ body: (MTLRenderPassDescriptor, MTLCommandBuffer) -> Void) throws -> [T] {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: d), let cb = queue.makeCommandBuffer() else { throw RendererError.allocation }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        body(pass, cb)
        cb.commit()
        cb.waitUntilCompleted()
        if let e = cb.error { throw RendererError.gpu(e.localizedDescription) }
        let rowBytes = width * (format == .rgba16Float ? 8 : 4)
        let count = rowBytes * height / MemoryLayout<T>.stride
        return [T](unsafeUninitializedCapacity: count) { buf, n in
            tex.getBytes(buf.baseAddress!, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            n = count
        }
    }

    // MARK: A finished linear picture (the path tracer's)

    /// `source` (rgb cd/m², a view depth) through haze and post, as bytes of `format`.
    /// With haze, `input` must have been rendered once by this renderer, which leaves the shadow maps and bounce behind.
    func present<T>(_ source: MTLTexture, _ input: FrameInput, rect: (x: Int, y: Int, w: Int, h: Int), width: Int, height: Int,
                    format: MTLPixelFormat) throws -> [T] {
        try readBack(width: width, height: height, format: format) { pass, cb in
            var shown = source
            if let haze = input.haze, let last = lastScene,
               let low = fogTarget("pt-low", (source.width + 2) / 3, (source.height + 2) / 3), let out = fogTarget("pt", source.width, source.height),
               encodeFog(haze, input, frame: last.frame, lights: last.lights, nets: last.nets, holes: last.holes,
                         source: source, low: low, target: out, commandBuffer: cb) {
                shown = out
            }
            var u = PostUniforms(rect: [Float(rect.x), Float(rect.y), Float(rect.w), Float(rect.h)], p: [input.exposure, 0, input.focusM, 0],
                                 flags: [0, input.falseColor ? 1 : 0, format == .rgba16Float ? 1 : 0, 1], lens: input.lens, vignette: input.vignette)
            u.apply(input.colour, lut: lut)
            u.apply(input.grade)
            u.apply(input.display)
            u.look = input.look
            u.apply(input.fx)
            // lens flare, as the monitor does: without it an exported path-traced still loses part of the lens character
            var flare: MTLBuffer?
            if input.fx?.flareOn == true, input.exposure > 0 {
                var f = u
                f.cat.z = 1.5 / input.exposure
                if let bright = post.encodeBright(f, source: shown, key: "pt", commandBuffer: cb) {
                    flare = post.encodeFlareSources(bright: bright, commandBuffer: cb)
                    u = f
                }
            }
            post.encode(u, source: shown, pass: pass, lut: lutTextures(), flare: flare, grade: gradeTexture(input.grade), commandBuffer: cb)
        }
    }

    // MARK: Passes

    private func sceneTargets(_ kind: ViewKind, _ w: Int, _ h: Int, reduced: Bool) -> (msaa: MTLTexture, resolve: MTLTexture, depth: MTLTexture, resolvedDepth: MTLTexture?)? {
        let key = kind.rawValue + (reduced ? "-moving" : "")
        if let t = targets[key], t.resolve.width == w, t.resolve.height == h { return t }
        func make(_ format: MTLPixelFormat, samples: Int, usage: MTLTextureUsage, storage: MTLStorageMode) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples }
            d.usage = usage
            d.storageMode = storage
            return device.makeTexture(descriptor: d)
        }
        guard let msaa = make(.rgba16Float, samples: Self.samples, usage: .renderTarget, storage: .memoryless),
              let resolve = make(.rgba16Float, samples: 1, usage: [.renderTarget, .shaderRead], storage: .private),
              let depth = make(.depth32Float, samples: Self.samples, usage: .renderTarget, storage: .memoryless)
        else { return nil }
        let resolved = kind == .thirdEye ? make(.depth32Float, samples: 1, usage: .renderTarget, storage: .private) : nil
        targets[key] = (msaa, resolve, depth, resolved)
        return targets[key]
    }

    private func encode(_ input: FrameInput, rect: (x: Int, y: Int, w: Int, h: Int), into: MTLRenderPassDescriptor,
                        linear: Bool, full: Bool = false, commandBuffer cb: MTLCommandBuffer) {
        // a frame whose lit scene differs from this view's last one is a moving frame (never a still)
        let moving = !full && input.bounceKey != nil && lastKey[input.kind].map { $0 != input.bounceKey } == true
        if !full, let key = input.bounceKey { lastKey[input.kind] = key }
        reduced = moving
        let scale = moving ? Self.movingScale : 1
        guard let t = sceneTargets(input.kind, max(1, Int((Double(rect.w) * scale).rounded())),
                                   max(1, Int((Double(rect.h) * scale).rounded())), reduced: moving) else { return }

        let from = input.view.inverse.columns.3
        let draws = (input.draws ?? upload(input.items)).filter { d in
            guard let n = d.item.inward, let at = d.item.cubeCentre else { return true }
            return simd_dot(SIMD3(from.x, from.y, from.z) - at, n) > 0
        }

        let source = input.lights.filter { $0.candela > 0 }
        // size the maps first: growing them later would lose what is already rendered
        let bouncing = input.grips.reduce(0) { sum, g in switch g.effect { case .board, .frame: sum + 2; default: sum } }
        if shadows.reserve(max(1, min(ShadowMaps.maxLights, source.filter(\.castsShadows).count + bouncing))) { drawnShadows = [:] }
        // maps drawn for an earlier frame still hold while nothing that casts has moved
        let now = draws.filter { $0.item.castsShadow && !$0.item.mesh.isLines }.map { (p: $0.p, cut: $0.u.info.z > 1.5 ? $0.albedo : nil, model: $0.u.model) }
        if now.count != casters.count || !zip(now, casters).allSatisfy({ $0.p === $1.p && $0.cut === $1.cut && $0.model == $1.model }) {
            (casters, drawnShadows) = (now, [:])
        }
        let nets = (input.grips + input.leaves).compactMap(\.net) + input.walls
        occluders = Occluders(quads: nets, people: input.people)
        let packed = nets.isEmpty ? [SIMD4<Float>](repeating: .zero, count: 4) : nets.flatMap { $0 }   // the binding must exist
        guard let netBuffer = device.makeBuffer(bytes: packed, length: packed.count * 16) else { return }
        bounce.nets = netBuffer
        let holes = input.apertures.isEmpty ? [SIMD4<Float>](repeating: .zero, count: 3) : input.apertures
        guard let apertureBuffer = device.makeBuffer(bytes: holes, length: holes.count * 16) else { return }
        bounce.apertures = apertureBuffer
        netCount = nets.count
        bounce.hasNets = netCount > 0
        bounce.hasHaze = input.haze != nil
        emitters = gripEmitters(input, source, draws, full: full)
        let atlas = iesAtlas(source + emitters)
        iesTexture = atlas
        bounce.ies = atlas
        var lights = Self.uniforms(source + emitters, nets: netCount, sigma: Float(input.haze?.sigma ?? 0))
        var lightCount = lights.count
        if lights.isEmpty {   // the binding must exist even when the count is 0
            lights = [LightUniforms(shadowVP: matrix_identity_float4x4, pos: .zero, dir: .zero, intensity: .zero, params: .zero, shadow: .zero)]
        }
        guard var lightBuffer = device.makeBuffer(bytes: lights, length: lights.count * MemoryLayout<LightUniforms>.stride) else { return }

        bounce.blockers = input.grips.compactMap { g in
            let pass: Double
            switch g.effect {
            case .flag, .board: pass = 0
            case .frame(let t), .net(let t): pass = t
            case .inert: return nil
            }
            return Radiosity.Blocker(centre: g.centre, du: g.du, dv: g.dv, pass: Float(pass))
        } + (input.room?.wallBlockers ?? [])
        var shadowed = false
        if let room = input.room {
            shadowed = bounce.update(room: room, key: input.bounceKey, draws: draws, lights: lightBuffer, lightCount: lightCount,
                                     maps: shadows.texture, full: full, hold: deferBounce && !full, skyFill: input.skyFill) { encodeShadows(lights, draws, $0) }
            // a white board also returns the light of the room. Added after the solve, so it is not bounced again (small)
            if bounce.M.count == bounce.patches.count, litFaces.contains(where: { if case .board = $0.grip.effect { true } else { false } }) {
                emitters = roomLitEmitters()
                let all = Self.uniforms(source + emitters, nets: netCount, sigma: Float(input.haze?.sigma ?? 0))
                if !all.isEmpty, let more = device.makeBuffer(bytes: all, length: all.count * MemoryLayout<LightUniforms>.stride) {
                    (lights, lightCount, lightBuffer) = (all, all.count, more)
                }
            }
        } else {
            bounce.disable()
        }
        // The bounce pass has already finished rendering these maps.
        if !shadowed, !encodeShadows(lights, draws, cb) { return }

        let third = input.kind == .thirdEye
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = t.msaa
        pass.colorAttachments[0].resolveTexture = t.resolve
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        // monitor alpha is depth (far); third eye background is a neutral grey
        pass.colorAttachments[0].clearColor = third ? MTLClearColor(red: 0.018, green: 0.018, blue: 0.018, alpha: 1)
                                                    : MTLClearColor(red: Double(input.sky.x) / .pi, green: Double(input.sky.y) / .pi, blue: Double(input.sky.z) / .pi, alpha: 1000)
        pass.depthAttachment.texture = t.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        if let resolved = t.resolvedDepth, !full {   // kept for `depth(at:)`
            pass.depthAttachment.resolveTexture = resolved
            pass.depthAttachment.storeAction = .multisampleResolve
            lastDepth = resolved
        }
        let inv = input.view.inverse
        var frame = FrameUniforms(view: input.view, viewProj: input.proj * input.view, eye: inv.columns.3,
                                  info: [Float(lightCount), third ? 1 : 0, input.exposure, Float(input.openWindows)], sky: SIMD4(input.sky, 0))
        if let fill = input.skyFill {
            let v = fill.sh.map { SIMD4($0, 0) }
            frame.sh = SHUniforms(a: v[0], b: v[1], c: v[2], d: v[3], e: v[4], f: v[5], g: v[6], h: v[7], i: v[8])
            frame.sky.w = 1
        }
        let indirect = input.room == nil ? nil : bounce.indirect
        var open: MTLTexture?
        if third || indirect != nil || input.skyFill != nil || input.sky != .zero {
            open = occlusion.encode(draws, frame: &frame, frameLength: MemoryLayout<FrameUniforms>.stride, view: input.view, proj: input.proj, kind: input.kind,
                                    width: t.resolve.width, height: t.resolve.height, commandBuffer: cb)
        }
        let scenery = input.openWindows > 0 || input.skyFill != nil
        guard let cutting = scenePipeline(nets: netCount > 0, scenery: scenery, haze: input.haze != nil, cuts: true),
              let solid = scenePipeline(nets: netCount > 0, scenery: scenery, haze: input.haze != nil, cuts: false),
              let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        e.setDepthStencilState(depthState)
        e.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 2)
        e.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 2)
        e.setFragmentBuffer(lightBuffer, offset: 0, index: 4)
        e.setFragmentBuffer(netBuffer, offset: 0, index: 10)
        e.setFragmentBuffer(apertureBuffer, offset: 0, index: 11)
        e.setFragmentTexture(shadows.texture, index: 0)
        e.setFragmentTexture(atlas, index: 6)
        e.setFragmentTexture(open ?? occlusion.none, index: 4)
        var next = 0   // receivers are packed in draw order
        var cubes: [SIMD3<Float>: AmbientCube] = [:]
        // whole surfaces first, then what may be cut open, the room behind it all last: hidden pixels are then not shaded
        var order: [[(d: Draw, offset: Int?)]] = [[], [], []]
        for d in draws {
            var offset: Int?
            if d.item.receivesBounce { offset = next; next += d.item.mesh.positions.count }
            guard d.item.views.contains(input.kind) else { continue }
            order[d.item.isShell ? 2 : d.u.info.x < 1.5 && d.u.info.z == 1 ? 0 : 1].append((d, offset))
        }
        for (k, (d, offset)) in order.enumerated().flatMap({ k, list in list.map { (k, $0) } }) {
            e.setRenderPipelineState(k == 0 ? solid : cutting)
            var u = d.u
            if let face = d.glow {   // a lit frame shows its own luminance
                if let l = emitters.first(where: { $0.id == face.id && simd_dot($0.direction, face.normal) > 0 }) {
                    u.glow = SIMD4(l.rgb * (l.candela / (l.panelSizeM.x * l.panelSizeM.y)), u.glow.w)
                }
            }
            if input.room != nil, let centre = d.item.cubeCentre, bounce.M.count == bounce.patches.count, !bounce.M.isEmpty {
                let cube = cubes[centre] ?? {
                    let e = Radiosity.ambientCube(at: centre, patches: bounce.patches, M: bounce.M, blockers: bounce.blockers).map { SIMD4($0, 0) }
                    return AmbientCube(px: e[0], nx: e[1], py: e[2], ny: e[3], pz: e[4], nz: e[5])
                }()
                cubes[centre] = cube
                u.cube = cube
                u.info.y = 2
                e.setVertexBuffer(d.p, offset: 0, index: 5)
            } else if let indirect, let offset, (offset + d.item.mesh.positions.count) * 16 <= indirect.length {
                u.info.y = 1
                e.setVertexBuffer(indirect, offset: offset * 16, index: 5)
            } else {
                e.setVertexBuffer(d.p, offset: 0, index: 5)   // unread, but must be bound
            }
            e.setVertexBuffer(d.p, offset: 0, index: 0)
            e.setVertexBuffer(d.n, offset: 0, index: 1)
            e.setVertexBuffer(d.colors ?? d.p, offset: 0, index: 4)   // read only when coloured
            e.setVertexBuffer(d.uv ?? d.p, offset: 0, index: 6)   // read only when textured
            e.setFragmentTexture(d.albedo, index: 1)
            e.setFragmentTexture(d.normalMap, index: 2)
            e.setFragmentTexture(d.surface, index: 3)
            e.setFragmentBuffer(d.i, offset: 0, index: 7)
            e.setFragmentBuffer(d.p, offset: 0, index: 8)
            e.setFragmentBuffer(d.n, offset: 0, index: 9)
            e.setVertexBytes(&u, length: MemoryLayout<ItemUniforms>.stride, index: 3)
            e.setFragmentBytes(&u, length: MemoryLayout<ItemUniforms>.stride, index: 3)
            e.drawIndexedPrimitives(type: d.item.mesh.isLines ? .line : .triangle, indexCount: d.item.mesh.indices.count,
                                    indexType: .uint32, indexBuffer: d.i, indexBufferOffset: 0)
        }
        if let env = input.environment, let texture = environmentTexture(env.map) {
            var u = BackUniforms(inverse: frame.viewProj.inverse, eye: inv.columns.3,
                                 p: [env.light.scale, env.rotation, third ? 1 : 0, input.exposure])
            e.setRenderPipelineState(backPipeline)
            e.setDepthStencilState(backDepth)
            e.setFragmentBytes(&u, length: MemoryLayout<BackUniforms>.stride, index: 0)
            e.setFragmentTexture(texture, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        if !third, let tileResolve {   // up to 2.5 ms, and the third eye has no exposure to blow a window out
            var exposure = input.exposure
            e.setRenderPipelineState(tileResolve)
            e.setTileBytes(&exposure, length: 4, index: 0)
            e.dispatchThreadsPerTile(MTLSize(width: e.tileWidth, height: e.tileHeight, depth: 1))
        }
        e.endEncoding()

        lastScene = (frame, lightBuffer, netBuffer, apertureBuffer)
        // Haze goes into a second target that post then reads. The third eye stays clear.
        var shown = t.resolve
        if !third, fogEnabled, let haze = input.haze {
            let key = input.kind.rawValue + (moving ? "-moving" : ""), w = t.resolve.width, h = t.resolve.height
            if let low = fogTarget(key + "-low", (w + 2) / 3, (h + 2) / 3), let out = fogTarget(key, w, h),
               encodeFog(haze, input, frame: frame, lights: lightBuffer, nets: netBuffer, holes: apertureBuffer,
                         source: t.resolve, low: low, target: out, commandBuffer: cb) {
                shown = out
            }
        }

        var uniforms = PostUniforms(rect: [Float(rect.x), Float(rect.y), Float(rect.w), Float(rect.h)],
                                 p: [input.exposure, input.cocInfinityPx * Float(scale), input.focusM, moving ? Float(scale) : 0],
                                 flags: [third ? 1 : 0, input.falseColor ? 1 : 0, linear ? 1 : 0, 1],
                                 lens: input.lens, vignette: input.vignette)
        uniforms.apply(input.colour, lut: lut)
        uniforms.apply(input.grade)
        uniforms.apply(input.display)
        uniforms.look = input.look
        uniforms.apply(input.fx)
        let gradeTex = gradeTexture(input.grade)
        if input.kind == .monitor { lastMonitor = (uniforms, shown); lastGrade = gradeTex }
        if !third { uniforms.assist = [zebraLevel, peaking ? 1 : 0, 0, 0] }
        var bright: MTLTexture?
        if input.fx?.flareOn == true, !third, input.exposure > 0 {   // sources above 1.5 x clip, for the flare (see brightFragment)
            uniforms.cat.z = 1.5 / input.exposure
            bright = post.encodeBright(uniforms, source: shown, key: input.kind.rawValue + (moving ? "-moving" : ""), commandBuffer: cb)
        }
        var flare: MTLBuffer?
        if let bright {   // no source above the threshold: the buffer says 0 sources and the layer adds nothing
            flare = post.encodeFlareSources(bright: bright, commandBuffer: cb)
        }
        post.encode(uniforms, source: shown, pass: into, lut: lutTextures(), flare: flare, grade: gradeTex, commandBuffer: cb)
    }

    private func fogTarget(_ key: String, _ w: Int, _ h: Int) -> MTLTexture? {
        if let t = fogTargets[key], t.width == w, t.height == h { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        fogTargets[key] = device.makeTexture(descriptor: d)
        return fogTargets[key]
    }

    private func encodeFog(_ haze: Haze, _ input: FrameInput, frame: FrameUniforms, lights: MTLBuffer, nets: MTLBuffer, holes: MTLBuffer,
                           source: MTLTexture, low: MTLTexture, target: MTLTexture, commandBuffer cb: MTLCommandBuffer) -> Bool {
        // ambient in-scatter: outdoors sky and ground, in a room the mean bounce exitance / π (ASSUMED isotropic)
        var ambient = input.hazeAmbient ?? .zero
        if input.hazeAmbient == nil, input.room != nil, bounce.M.count == bounce.patches.count {
            let area = bounce.patches.reduce(Float(0)) { $0 + $1.area }
            if area > 0 { ambient = zip(bounce.patches, bounce.M).reduce(SIMD3<Float>.zero) { $0 + $1.1 * $1.0.area } / (area * .pi) }
        }
        let y = simd_dot(ambient, [0.2126, 0.7152, 0.0722])
        var frame = frame
        let sigma = Float(haze.sigma)
        frame.haze = [sigma, input.hazeG, sigma * y, Float(Haze.steps)]
        var fog = FogUniforms(inverse: frame.viewProj.inverse, tint: SIMD4(y > 0 ? ambient / y : .zero, 0))
        guard let march = fogPipeline("fogScatter", nets: netCount > 0), let blend = fogPipeline("fogFragment", nets: false) else { return false }
        for (pipeline, out) in [(march, low), (blend, target)] {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = out
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return false }
            e.setRenderPipelineState(pipeline)
            e.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 2)
            e.setFragmentBytes(&fog, length: MemoryLayout<FogUniforms>.stride, index: 3)
            e.setFragmentTexture(source, index: 1)
            if out === low {
                e.setFragmentBuffer(lights, offset: 0, index: 4)
                e.setFragmentBuffer(nets, offset: 0, index: 10)
                e.setFragmentBuffer(holes, offset: 0, index: 11)
                e.setFragmentTexture(shadows.texture, index: 0)
                e.setFragmentTexture(iesTexture, index: 6)
            } else {
                e.setFragmentTexture(low, index: 2)
            }
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        return true
    }

    static let maxIES = 16

    static func uniforms(_ list: [RenderLight], nets: Int, sigma: Float) -> [LightUniforms] {
        var slices = 0, webs = 0
        return list.map { l in
            var slice: Float = -1
            if l.castsShadows && l.shadowMap && slices < ShadowMaps.maxLights { slice = Float(slices); slices += 1 }
            let beam = max(1, l.beamDeg) * .pi / 180
            let panel = l.kind == .panel
            // ponytail: one number for both axes, so a strip's shadow map softens as much across as along
            let size = l.sourceSize
            var out = LightUniforms(
                shadowVP: ShadowMaps.viewProjection(l),
                pos: SIMD4(l.position, l.directional ? 2 : panel ? 1 : 0),
                dir: SIMD4(simd_normalize(l.direction), cos(min(.pi, 1.5 * beam))),
                intensity: SIMD4(l.rgb * l.candela, l.directional ? 0 : sigma),
                params: [beam / 2, l.panelSizeM.x, l.panelSizeM.y, slice],
                shadow: [size, tan(ShadowMaps.halfFov(l)), l.exponent, l.castsShadows ? Float(nets) : 0])
            if let web = l.ies, !l.directional, webs < Self.maxIES {   // slot = order among the IES lights, as `iesAtlas` packs them
                let (r, u) = IESProfile.frame(axis: l.direction)
                out.iesR = SIMD4(r, Float(webs)); out.iesU = SIMD4(u, web.axisymmetric ? 1 : 0)
                webs += 1
            }
            return out
        }
    }

    /// One r32Float slice per IES light, in the order `uniforms` numbers them. Always at least one slice, so the binding exists.
    func iesAtlas(_ list: [RenderLight]) -> MTLTexture {
        let webs = Array(list.filter { $0.ies != nil && !$0.directional }.prefix(Self.maxIES).compactMap(\.ies))
        let key = webs.map(\.id)
        if let c = iesCache, c.key == key { return c.texture }
        let d = MTLTextureDescriptor()
        d.textureType = .type2DArray; d.pixelFormat = .r32Float
        d.width = IESProfile.width; d.height = IESProfile.height; d.arrayLength = max(1, webs.count)
        d.usage = .shaderRead; d.storageMode = .shared
        let t = device.makeTexture(descriptor: d)!
        var zero = [Float](repeating: 0, count: IESProfile.width * IESProfile.height)
        for i in 0..<max(1, webs.count) {
            let g = i < webs.count ? webs[i].grid : zero
            g.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, d.width, d.height), mipmapLevel: 0, slice: i, withBytes: $0.baseAddress!, bytesPerRow: d.width * 4, bytesPerImage: 0) }
        }
        zero = []
        iesCache = (key, t)
        return t
    }

    /// What the boards and frames re-emit, from the direct light on 2x2 points of each face.
    /// Solved in this frame, twice when there are several, so a book light (board through frame) works.
    private func gripEmitters(_ input: FrameInput, _ source: [RenderLight], _ draws: [Draw], full: Bool) -> [RenderLight] {
        let active = input.grips.filter { switch $0.effect { case .board, .frame: true; default: false } }
        guard !active.isEmpty, !source.isEmpty else { (gripLight, litFaces) = (nil, []); return [] }
        if let cached = gripLight, cached.key == input.bounceKey || deferBounce && !full { litFaces = cached.faces; return cached.emitters }
        // both faces of every grip; samples sit 2 mm off the face so a grip never shadows its own input
        let sides: [(grip: GripSurface, side: Float)] = active.flatMap { [($0, Float(1)), ($0, Float(-1))] }
        let patches = sides.map { g, side in
            GPUPatch(center: SIMD4(g.centre + g.normal * (0.002 * side), simd_length(g.du) * simd_length(g.dv)),
                     normal: SIMD4(g.normal * side, 0), du: SIMD4(g.du, 0), dv: SIMD4(g.dv, 0))
        }
        let sigma = Float(input.haze?.sigma ?? 0)
        bounce.ies = iesAtlas(source)
        let u = Self.uniforms(source, nets: netCount, sigma: sigma)
        guard let buffer = device.makeBuffer(bytes: u, length: u.count * MemoryLayout<LightUniforms>.stride),
              let e = bounce.directLux(patches, lights: buffer, lightCount: u.count, maps: shadows.texture,
                                       encodeShadows: { encodeShadows(u, draws, $0) }) else { return [] }
        litFaces = zip(sides, e).map { s, lux in
            (s.grip, s.side, lux + (input.skyFill?.lux(s.grip.normal * s.side) ?? input.sky * (1 + s.side * s.grip.normal.y) / 2))
        }
        var out = litFaces.compactMap { $0.grip.emitter(eLux: $0.lux, from: $0.side) }
        if active.count > 1 {
            // what the grips give each other, from the same formula on the CPU: a second trip to the GPU costs more than the sum
            // ponytail: people and grips hold it back here, furniture between a board and a frame does not
            let first = out
            litFaces = litFaces.map { g, side, lux in
                var lux = lux
                for l in first where l.id != g.id {
                    for k in 0..<4 {
                        let p = g.centre + g.normal * (0.002 * side) + g.du * (k & 1 == 0 ? -0.25 : 0.25) + g.dv * (k & 2 == 0 ? -0.25 : 0.25)
                        lux += l.rgb * Float(l.lux(at: SIMD3<Double>(p), normal: SIMD3<Double>(g.normal * side), sigma: Double(sigma), behind: occluders) / 4)
                    }
                }
                return (g, side, lux)
            }
            out = litFaces.compactMap { $0.grip.emitter(eLux: $0.lux, from: $0.side) }
        }
        if let key = input.bounceKey { gripLight = (key, litFaces, out) }
        return out
    }

    /// The emitters with the room's bounce on the boards added. A face without direct light is a new, weak source: it gets no
    /// shadow map, and the others keep theirs; under a tenth of the brightest it is left out, as every light costs time.
    private func roomLitEmitters() -> [RenderLight] {
        let all: [RenderLight] = litFaces.compactMap { g, side, lux in
            var room = SIMD3<Float>.zero
            if case .board = g.effect {
                room = Radiosity.gather(p: g.centre + g.normal * (0.002 * side), n: g.normal * side, patches: bounce.patches, M: bounce.M, blockers: bounce.blockers)
            }
            var l = g.emitter(eLux: lux + room, from: side)
            l?.shadowMap = g.emitter(eLux: lux, from: side) != nil
            return l
        }
        let floor = 0.1 * (all.map(\.candela).max() ?? 0)
        return all.filter { $0.shadowMap || $0.candela > floor }
    }

    private func encodeShadows(_ lights: [LightUniforms], _ draws: [Draw], _ cb: MTLCommandBuffer) -> Bool {
        // The grip and bounce passes ask for the same maps several times a frame: draw each slice once.
        for l in lights where l.params.w >= 0 && drawnShadows[l.params.w] != l.shadowVP {
            drawnShadows[l.params.w] = l.shadowVP
            let pass = MTLRenderPassDescriptor()
            pass.depthAttachment.texture = shadows.texture
            pass.depthAttachment.slice = Int(l.params.w)
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .store
            guard let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return false }
            e.setDepthStencilState(depthState)
            e.setDepthBias(1, slopeScale: 2, clamp: 0.01)
            var vp = l.shadowVP
            e.setVertexBytes(&vp, length: MemoryLayout<simd_float4x4>.stride, index: 2)
            for d in draws where d.item.castsShadow && !d.item.mesh.isLines {
                var u = d.u
                // hair cards cut their shadow by opacity
                if u.info.z > 1.5, let uv = d.uv {
                    e.setRenderPipelineState(shadows.cutoutPipeline)
                    e.setVertexBuffer(uv, offset: 0, index: 6)
                    e.setFragmentTexture(d.albedo, index: 1)
                } else {
                    e.setRenderPipelineState(shadows.pipeline)
                }
                e.setVertexBuffer(d.p, offset: 0, index: 0)
                e.setVertexBytes(&u, length: MemoryLayout<ItemUniforms>.stride, index: 3)
                e.drawIndexedPrimitives(type: .triangle, indexCount: d.hull.count, indexType: .uint32,
                                        indexBuffer: d.hull.buffer, indexBufferOffset: 0)
            }
            e.endEncoding()
        }
        return true
    }
}
