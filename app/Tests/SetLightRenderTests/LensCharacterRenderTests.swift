import CoreGraphics
import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let renders = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("renders")
private let dataDir = renders.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")

/// The night street used for lens comparisons: the Alley at night preset, the character mid-ground, and small bright practicals
/// (emissive backdrops, 60 000 cd/m² ASSUMED, the order of a bare bulb or lit sign) spread over the far end and the frame edges.
@MainActor func lensNightScene(_ c: Catalog, lens: String, focal: Double = 85, tStop: Double? = nil, mode: String = "4.6K 16:9") -> SceneDocument {
    var s = SceneFile.defaultScene(c)
    if let p = c.locations.first(where: { $0.id == "alley-night" }) { s.apply(p) }
    s.camera.bodyId = "arri-alexa35"
    s.camera.sensorMode = mode
    s.camera.lensId = lens
    s.camera.focalMm = focal
    s.camera.position = [0, 1.5, 9]
    (s.camera.yawDeg, s.camera.pitchDeg) = (0, 0)
    s.camera.focusM = 3.8
    s.camera.iso = 3200
    s.camera.tStop = tStop ?? c.lens(s.camera).map { $0.widest(atMm: focal) } ?? 2
    s.character.position = [0, 0, 5.2]
    s.lights = []
    s.room.outdoor?.skyLux = 0.1   // a dark far end, so only the practicals are bright
    var props = s.props ?? []
    // a coarse grid with fixed jitter: far end, heights 0.4...3.8 m
    var seed: UInt32 = 7
    func rnd() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(seed >> 8) / Double(1 << 24) }
    for row in 0..<5 {
        for col in 0..<7 {
            var p = PropInstance(asset: "image:/none/practical.png", position: [-2.9 + Double(col) * 0.97 + rnd() * 0.3, 0, -9.5 + rnd()])
            var b = Backdrop()
            (b.widthM, b.heightM, b.bottomM, b.nits) = (0.012, 0.012, Double(row) * 0.8 + rnd() * 0.25, 60_000)
            p.backdrop = b
            props.append(p)
        }
    }
    s.props = props
    return s
}

@Suite(.serialized) @MainActor struct LensCharacterRenderTests {
    @Test func writeComparisonScenes() throws {
        let c = Catalog.load(dataDir: dataDir)
        let dir = renders.appendingPathComponent("lens", isDirectory: true)
        for (name, lens, mode) in [("s4i", "cooke-s4i", "4.6K 16:9"), ("orion", "atlas-orion-2x", "4.6K 3:2 Open Gate"), ("generic", "generic-prime-t2", "4.6K 16:9")] {
            let s = lensNightScene(c, lens: lens, mode: mode)
            try SceneFile.encode(s).write(to: dir.appendingPathComponent("night_\(name).json"))
        }
    }
}

extension LensCharacterRenderTests {
    /// GPU time of the monitor frame of the night street at 1920x1080, with the lens character off and on.
    @Test func monitorFrameTime() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = Catalog.load(dataDir: dataDir)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        var report: [String] = []
        for (name, lens, enabled, flare) in [("legacy, character off", "cooke-s4i", false, 0.0), ("character on, flare 0", "cooke-s4i", true, 0),
                                              ("character on, flare 0.5", "cooke-s4i", true, 0.5), ("orion 2x on, flare 0.5", "atlas-orion-2x", true, 0.5)] {
            var s = lensNightScene(c, lens: lens, mode: lens.hasPrefix("atlas") ? "4.6K 3:2 Open Gate" : "4.6K 16:9")
            s.lensSetup = LensSetup(enabled: enabled, flare: flare)
            var gpu = 0.0, worst = 0.0
            func frame() throws {
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: .monitor, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
                gpu += cb.gpuEndTime - cb.gpuStartTime
            }
            for _ in 0..<5 { try frame() }
            gpu = 0
            let start = Date()
            for _ in 0..<40 { let t = Date(); try frame(); worst = max(worst, Date().timeIntervalSince(t) * 1000) }
            let wall = Date().timeIntervalSince(start) * 1000 / 40
            report.append(String(format: "%@: %.2f ms GPU, %.2f ms wall, worst %.1f ms", name, gpu * 1000 / 40, wall, worst))
            #expect(wall <= 33)
        }
        print("MONITOR 1920x1080 night street:\n" + report.joined(separator: "\n"))
    }
}

// MARK: Bokeh from the lens character

private let ffSensor = SensorMode(name: "ff", widthMm: 36, heightMm: 24)

extension LensCharacterRenderTests {
    struct Shot { var px: [SIMD4<Float>]; var w: Int; var h: Int }

    /// An emissive wall 4 m away, optionally with a 3 px highlight `offset` px from the centre, through the real scene lens path
    /// (character, bokeh, falloff) with `character` on the lens. Exposure is fixed so the numbers compare across shots.
    static func lensShot(_ r: Renderer, character: LensCharacter, squeeze: Double = 1, focal: Double = 100, focus: Double = 1.2, tStop: Double = 2,
                         offset: SIMD2<Int>? = SIMD2(0, 0), flare: Double = 0, nits: Float = 2000) throws -> Shot {
        var lens = LensSeries(id: "l", name: "l", focalsMm: [focal], tStop: 2, status: "test", squeeze: squeeze)
        lens.character = character
        var c = Catalog(cameras: [CameraBody(id: "ff", brand: "T", model: "T", modes: [ffSensor], unusableModes: [])])
        c.lenses = [lens]
        let cam = CameraRig(bodyId: "ff", sensorMode: "ff", lensId: "l", focalMm: focal, position: [0, 0, 0], focusM: focus, tStop: tStop, shutterAngleDeg: 180, fps: 25, iso: 800)
        let picture = c.imageSensor(cam), aspect = picture.widthMm / picture.heightMm
        let w = Int(600 * squeeze), h = Int((Double(w) / aspect).rounded())
        func wall(_ half: Float, nits: Float, at p: SIMD3<Float>) -> DrawItem {
            var q = DrawItem(mesh: Mesh(positions: [p + [-half, -half, 0], p + [half, -half, 0], p + [half, half, 0], p + [-half, half, 0]], normals: [[0, 0, 1], [0, 0, 1], [0, 0, 1], [0, 0, 1]], indices: [0, 1, 2, 0, 2, 3]),
                             transform: matrix_identity_float4x4, material: .emissive(nits: nits, rgb: [1, 1, 1]), views: [.monitor, .thirdEye], castsShadow: false)
            q.material = .emissive(nits: nits, rgb: [1, 1, 1])
            return q
        }
        let m = ViewMath.camera(cam, sensor: picture, aspect: aspect)
        let metresPerPx = Float(4 * picture.widthMm / focal) / Float(w)
        let items = offset.map { o in
            [wall(20, nits: 0, at: [0, 0, -4]), wall(1.5 * metresPerPx, nits: nits, at: [Float(o.x) * metresPerPx, -Float(o.y) * metresPerPx, -3.999])]
        } ?? [wall(20, nits: 100, at: [0, 0, -4])]
        var s = SceneDocument(camera: cam)
        s.lights = []
        s.lensSetup = LensSetup(enabled: true, flare: flare)
        let real = r.input(s, c, view: .monitor, rect: (0, 0, w, h))
        var input = FrameInput(items: items, lights: [], view: m.view, proj: m.proj, kind: .monitor, exposure: 0.01)
        (input.lens, input.vignette, input.fx, input.cocInfinityPx, input.focusM) = (real.lens, real.vignette, real.fx, real.cocInfinityPx, real.focusM)
        return Shot(px: try r.linear(input, rect: (0, 0, w, h), width: w, height: h), w: w, h: h)
    }

    /// Mean of 9 shots with the highlight moved by whole pixels around `centre`: shape, not sampling noise.
    static func spot(_ r: Renderer, _ character: LensCharacter, squeeze: Double = 1, centre: SIMD2<Int> = .zero, tStop: Double = 2, focal: Double = 100) throws -> (px: [Float], w: Int, h: Int, lit: [SIMD2<Double>]) {
        var acc: [Float] = [], w = 0, h = 0
        for i in -1...1 {
            for j in -1...1 {
                let o = centre &+ SIMD2(i * 5, j * 5)
                let shot = try lensShot(r, character: character, squeeze: squeeze, focal: focal, tStop: tStop, offset: o)
                (w, h) = (shot.w, shot.h)
                if acc.isEmpty { acc = [Float](repeating: 0, count: shot.px.count) }
                for y in 0..<h { for x in 0..<w {
                    let sx = x + (o.x - centre.x), sy = y + (o.y - centre.y)
                    if sx >= 0, sx < w, sy >= 0, sy < h { acc[y * w + x] += shot.px[sy * w + sx].y }
                } }
            }
        }
        let floor = 0.2 * acc.max()!
        let plateau = acc.filter { $0 > floor }.sorted()
        let half = 0.5 * plateau[plateau.count / 2]
        let lit = acc.indices.filter { acc[$0] > half }.map { SIMD2(Double($0 % w), Double($0 / w)) }
        return (acc, w, h, lit)
    }

    /// Farthest lit pixel over the most distant and the nearest sector, from the centroid.
    static func radiusRatio(_ lit: [SIMD2<Double>]) -> Double {
        let centre = lit.reduce(SIMD2<Double>.zero, +) / Double(lit.count)
        var radius = [Double](repeating: 0, count: 60)
        for p in lit { let d = p - centre; let k = Int((atan2(d.y, d.x) + .pi) / (2 * .pi) * 60) % 60; radius[k] = max(radius[k], simd_length(d)) }
        return radius.max()! / radius.min()!
    }

    static func character(blades: Int, rounded: Double = 0, catEye: Double = 0) -> LensCharacter {
        var c = LensCharacter()
        (c.blades, c.rounded, c.wideOpenShape, c.catEye, c.evidence) = (blades, rounded, 1, catEye, ["blades": .datasheet])
        return c
    }

    @Test func discFollowsTheBladeCount() throws {
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        var ratios: [Int: Double] = [:]
        for n in [5, 8, 14] {
            ratios[n] = Self.radiusRatio(try Self.spot(r, Self.character(blades: n)).lit)
            print("bokeh \(n) straight blades: max/min radius \(ratios[n]!), polygon theory \(1 / cos(.pi / Double(n)))")
        }
        // the vertices are softened by the prefiltered highlight gather (2-4 px), so the measured ratios sit under the polygon theory
        #expect(ratios[5]! > 1.09 && ratios[5]! > ratios[8]! && ratios[8]! > ratios[14]! - 0.02)
        #expect(ratios[5]! - ratios[14]! > 0.045)   // the pentagon is not the 14-gon
        #expect(ratios[14]! < 1.09)
        // rounded blades are closer to a circle than straight ones
        let rounded = Self.radiusRatio(try Self.spot(r, Self.character(blades: 5, rounded: 0.8)).lit)
        #expect(rounded < ratios[5]! - 0.03)
    }

    @Test func discBrightnessIsConserved() throws {
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        let c = Self.character(blades: 8)
        let sharp = try Self.lensShot(r, character: c, focus: 4, offset: SIMD2(10, 5)), blurred = try Self.lensShot(r, character: c, focus: 1.2, offset: SIMD2(10, 5))
        func total(_ s: Shot) -> Double { s.px.reduce(0.0) { $0 + Double($1.y) } }
        let ratio = total(blurred) / total(sharp)
        print("energy of the defocused point over the focused one: \(ratio)")
        #expect(abs(ratio - 1) < 0.05)
        // and with an oval front-anamorphic disc
        var front = c
        front.bokehModel = .front
        let sharp2 = try Self.lensShot(r, character: front, squeeze: 2, focus: 4, offset: SIMD2(10, 5)), blurred2 = try Self.lensShot(r, character: front, squeeze: 2, focus: 1.2, offset: SIMD2(10, 5))
        #expect(abs(total(blurred2) / total(sharp2) - 1) < 0.05)
    }

    @Test func ovalsFollowTheModel() throws {
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        func tall(_ model: BokehModel, squeeze: Double, hybrid: Double? = nil) throws -> Double {
            var c = Self.character(blades: 14)
            (c.bokehModel, c.ovalRatio) = (model, hybrid)
            let lit = try Self.spot(r, c, squeeze: squeeze).lit
            let xs = lit.map(\.x), ys = lit.map(\.y)
            return (ys.max()! - ys.min()! + 1) / (xs.max()! - xs.min()! + 1)
        }
        let front = try tall(.front, squeeze: 2), front15 = try tall(.front, squeeze: 1.5), rear = try tall(.rear, squeeze: 2), hybrid = try tall(.hybrid, squeeze: 1.5, hybrid: 2), sph = try tall(.front, squeeze: 1)
        print("oval height/width: front 2x \(front), front 1.5x \(front15), rear 2x \(rear), hybrid 1.5x->2 \(hybrid), spherical \(sph)")
        #expect(abs(front - 2) < 0.2 && abs(front15 - 1.5) < 0.15)   // oval ratio = squeeze, taller than wide
        #expect(abs(rear - 1) < 0.1 && abs(sph - 1) < 0.1)
        #expect(abs(hybrid - 2) < 0.2)
    }

    @Test func catEyeClipsTheCornersAndClearsStoppedDown() throws {
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        let c = Self.character(blades: 14, catEye: 1)
        // thickness along and across the radial direction, for a highlight near the corner
        func shape(_ offset: SIMD2<Int>, _ stop: Double) throws -> (radial: Double, tangent: Double, area: Int) {
            let s = try Self.spot(r, c, centre: offset, tStop: stop, focal: 100)
            let centre = SIMD2(Double(s.w / 2) + Double(offset.x), Double(s.h / 2) + Double(offset.y))
            let e = offset == .zero ? SIMD2(1.0, 0) : simd_normalize(SIMD2(Double(offset.x), Double(offset.y)))
            let rad = s.lit.map { simd_dot($0 - centre, e) }, tan = s.lit.map { simd_dot($0 - centre, SIMD2(-e.y, e.x)) }
            return (rad.max()! - rad.min()!, tan.max()! - tan.min()!, s.lit.count)
        }
        let corner = SIMD2(230, 120)   // rn about 0.9 of the half-diagonal of a 600 x 400 frame
        let open = try shape(corner, 2), down = try shape(corner, 5.6), middle = try shape(.zero, 2)
        print("cat-eye corner T2: radial/tangential \(open.radial / open.tangent), T5.6: \(down.radial / down.tangent), centre T2: \(middle.radial / middle.tangent); areas \(open.area) \(down.area)")
        #expect(open.radial / open.tangent < 0.75)       // a lens-shaped highlight, thin along the radius
        #expect(abs(down.radial / down.tangent - 1) < 0.1)   // gone 3 stops down
        #expect(abs(middle.radial / middle.tangent - 1) < 0.1)
    }

    @Test func flareNeedsASourceAndStreaksStayHorizontal() throws {
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        var c = Self.character(blades: 14)
        (c.bokehModel, c.streak) = (.front, 1)
        func lum(_ s: Shot, _ x: Int, _ y: Int) -> Float { s.px[y * s.w + x].y }
        // no source: flare 1 equals flare 0 exactly
        let dark0 = try Self.lensShot(r, character: c, squeeze: 2, offset: nil, flare: 0), dark1 = try Self.lensShot(r, character: c, squeeze: 2, offset: nil, flare: 1)
        #expect(dark0.px == dark1.px)
        // one source: the streak lights the row of the source far from it, not the row above it; flare 0 adds nothing
        let on = try Self.lensShot(r, character: c, squeeze: 2, focus: 4, offset: SIMD2(-100, 0), flare: 1, nits: 2e6), off = try Self.lensShot(r, character: c, squeeze: 2, focus: 4, offset: SIMD2(-100, 0), flare: 0, nits: 2e6)
        let x = on.w / 2 + 100, y = on.h / 2
        let along = lum(on, x, y) - lum(off, x, y), above = lum(on, x, y - 25) - lum(off, x, y - 25)
        print("streak 200 px from the source: on its row \(along), 25 rows above \(above)")
        #expect(along > 0 && along > 20 * max(above, 1e-6))
        // ghosts mirror through the centre: some added light on the far side
        var far: Float = 0
        for xx in (on.w / 2 + 20)..<(on.w - 20) { far = max(far, lum(on, xx, y + 20) - lum(off, xx, y + 20)) }
        #expect(far > 0)
    }
}
