import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let data = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized

/// Grips and barn doors hold light back right up to the lamp, on every light, and the meter reads what the picture shows.
extension RenderTests {
    /// Lights 3 m up pointing at the floor point (0, 0, 0), which is the centre of the picture. No bounce, nobody there.
    private func overhead(_ c: Catalog) -> SceneDocument {
        var s = SceneFile.defaultScene(c)
        s.room = Room(width: 6, depth: 6, height: 4)
        s.character.position = [10, 0, 0]
        s.bounce = false
        s.lights = [LightInstance(fixtureId: "amaran-halo-600x", name: "k", position: [0, 3, 0], tiltDeg: -90, dimmer: 0.05)]
        s.lights[0].stand = .none   // its pole would stand in the beam
        (s.camera.position, s.camera.pitchDeg, s.camera.yawDeg, s.camera.focusM, s.camera.tStop) = ([0, 1.5, 3], -26.565, 0, 3.35, 8)
        return s
    }
    /// Mean luminance of the middle of the picture, and the meter lying on the floor there.
    private func measure(_ s: SceneDocument, _ c: Catalog, _ r: Renderer) throws -> (picture: Double, meter: Double) {
        let px = try r.renderLinear(s, c, view: .monitor, width: 320, height: 180)
        var sum = 0.0
        for y in 86..<94 { for x in 156..<164 { sum += Double(px[y * 320 + x].y) / 64 } }
        let up = SIMD3<Double>(0, 1, 0)
        let lux = Photometry.illuminance(at: .zero, normal: up, s, c, occluded: true).reduce(r.bounceLux(at: .zero, normal: up)) { $0 + $1.1 }
        return (sum, lux)
    }
    private func grip(_ id: String, _ c: Catalog, below: Double, x: Double = 0, size: [Double] = [1.2, 1.2]) throws -> GripInstance {
        try GripInstance(modifierId: #require(c.modifier(id)).id, position: [x, 3 - below, 0], tiltDeg: 90, sizeM: size)
    }

    @Test func meterAgreesWithThePicture() throws {
        let c = Catalog.load(dataDir: data), r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        r.gizmos = Gizmos(camera: false, lights: [])
        let bare = overhead(c), open = try measure(bare, c, r)
        #expect(open.picture > 0 && open.meter > 0)
        var soft = bare
        soft.lights[0].modifierIds = ["light-dome-90"]
        let cases: [(String, SceneDocument, [GripInstance], ClosedRange<Double>)] = [   // expected stops against the same light bare
            ("flag at 18 cm", bare, [try grip("flag-48x48", c, below: 0.18)], -99 ... -8),
            ("flag at 1.5 m", bare, [try grip("flag-48x48", c, below: 1.5)], -99 ... -8),
            ("mirror from behind", bare, [try grip("mirror-board-4x4", c, below: 1.5)], -99 ... -8),
            ("double net", bare, [try grip("net-double-48x48", c, below: 0.5)], -1.1 ... -0.9),
            ("silk", bare, [try grip("silk-4x4", c, below: 1)], -6 ... -1),
            ("light frost", bare, [try grip("frame-4x4-lee-251", c, below: 1)], -2 ... -0.1),
            ("half a softbox", soft, [try grip("flag-48x48", c, below: 0.4, x: 0.6)], -1.4 ... -0.7),
        ]
        for (name, scene, grips, expected) in cases {
            let without = try measure(scene, c, r)
            var s = scene
            s.grip = grips
            let with = try measure(s, c, r)
            let picture = log2(max(with.picture, 1e-9) / without.picture), meter = log2(max(with.meter, 1e-9) / without.meter)
            print("occlusion, \(name): picture \(picture) stops, meter \(meter) stops")
            #expect(expected.contains(picture) && expected.contains(meter), "\(name)")
            #expect(max(picture, -8) - max(meter, -8) < 0.15 && max(meter, -8) - max(picture, -8) < 0.15, "\(name)")
        }
    }

    /// Bounce fades where an object meets the floor; what the lamps send there directly does not.
    @Test func contactDarkensTheBounceOnly() throws {
        let c = Catalog.load(dataDir: data), r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        r.gizmos = Gizmos(camera: false, lights: [])
        func floor(actorAt x: Double, bounce: Bool) throws -> Double {
            var s = overhead(c)
            (s.bounce, s.character.position) = (bounce, [x, 0, -0.0])   // the point measured lies between the shoes
            (s.lights[0].position, s.lights[0].tiltDeg) = ([0, 3, 1.5], -63.4)
            return try measure(s, c, r).picture
        }
        let direct = (near: try floor(actorAt: 0, bounce: false), open: try floor(actorAt: 2, bounce: false))
        let bounced = (near: try floor(actorAt: 0, bounce: true) - direct.near, open: try floor(actorAt: 2, bounce: true) - direct.open)
        print("contact: direct \(direct.near / direct.open), bounce \(bounced.near / bounced.open)")
        #expect(abs(direct.near / direct.open - 1) < 0.02)
        #expect(bounced.open > 0 && bounced.near / bounced.open < 0.9)
    }

    @Test func aFlagHoldsBackTheNinthLight() throws {
        let c = Catalog.load(dataDir: data), r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        r.gizmos = Gizmos(camera: false, lights: [])
        var s = overhead(c)
        let key = s.lights[0]
        s.lights = (0..<8).map { i in   // eight that light nothing here take the eight shadow maps
            var l = key
            (l.id, l.position, l.tiltDeg) = (UUID(), [Double(i) * 0.5 - 2, 3.5, -2.5], 80)
            return l
        } + [key]
        let open = try measure(s, c, r)
        s.grip = [try grip("flag-48x48", c, below: 1.2)]
        let flagged = try measure(s, c, r)
        #expect(open.picture > 0 && flagged.picture < 0.02 * open.picture, "\(flagged.picture) of \(open.picture)")
        #expect(flagged.meter < 0.02 * open.meter)
    }

    /// The path tracer: a flag 18 cm from the lamp, and a light frost against the raster.
    @Test func pathTracedGripsNearTheLamp() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let c = Catalog.load(dataDir: data), t = try PathTracer(device: device)
        func floor(_ s: SceneDocument) throws -> Double {
            try t.start(s, c, width: 160, height: 90)
            try t.run(cap: 128, noiseTarget: 0)
            let px = try t.linear()
            var sum = 0.0
            for y in 42..<48 { for x in 77..<83 { sum += Double(px[y * 160 + x].y) / 36 } }
            return sum
        }
        var s = overhead(c)
        (s.room.wallAlbedo, s.room.ceilingAlbedo, s.room.floorAlbedo) = (0.02, 0.02, 0.2)   // little bounce: the raster scene has none
        let open = try floor(s)
        s.grip = [try grip("flag-48x48", c, below: 0.18)]
        let flagged = try floor(s)
        s.grip = [try grip("frame-4x4-lee-251", c, below: 1, x: 0.25)]
        s.grip![0].position.z = 0.25   // off centre: only the path tracer has the crossbar's shadow
        let frost = log2(try floor(s) / open)
        let r = try Renderer(device: device)
        let raster = try measure(s, c, r).picture
        s.grip = nil
        let rasterFrost = log2(raster / (try measure(s, c, r)).picture)
        print("PT flag at 18 cm \(log2(max(flagged, 1e-9) / open)) stops; frost PT \(frost), raster \(rasterFrost)")
        #expect(flagged < 0.05 * open)
        #expect(abs(frost - rasterFrost) < 0.3)
    }

    /// Doors parallel to the beam leave the centre alone; one closed across it takes light off its own side.
    @Test func barnDoorsCutTheBeam() throws {
        let c = Catalog.load(dataDir: data), r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        r.gizmos = Gizmos(camera: false, lights: [])
        var s = overhead(c)
        let open = try measure(s, c, r)
        let doors = try #require(c.modifiers.first { $0.isBarnDoors })
        s.lights[0].modifierIds = [doors.id]
        let fitted = try measure(s, c, r)
        #expect(abs(log2(fitted.picture / open.picture)) < 0.1 && abs(log2(fitted.meter / open.meter)) < 0.1)
        // closed 30 degrees in, a door cuts off what lies 36 degrees to its side
        let side = SIMD3<Double>(0, 0, -2.2), up = SIMD3<Double>(0, 1, 0)
        func lux(_ d: [Double]?) -> Double { s.lights[0].barnDoors = d; return Photometry.illuminance(at: side, normal: up, s, c, occluded: true)[0].1 }
        let wide = lux([90, 90, 90, 90]), top = lux([-30, 90, 90, 90]), bottom = lux([90, -30, 90, 90])
        #expect(wide > 0 && min(top, bottom) < 0.1 * wide && max(top, bottom) > 0.9 * wide, "\(wide) \(top) \(bottom)")
    }
}
