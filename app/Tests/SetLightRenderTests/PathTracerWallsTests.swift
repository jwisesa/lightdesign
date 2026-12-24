import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

@MainActor @Suite struct PathTracerWallsTests {
    /// A lamp in one room, the camera over the floor of the next: raster and path tracer on the light that comes through the doorway.
    @Test func doorwayInBothRenderers() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), W = 160, H = 90
        let raster = try Renderer(device: device), tracer = try PathTracer(device: device)
        func floor(_ change: (inout Window) -> Void) throws -> (raster: Double, traced: Double) {
            var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: 35, position: [1.4, 1.4, 2], pitchDeg: -89, focusM: 1.4, tStop: 5.6))
            s.room.hasCeiling = true
            s.room.walls = [([-4, 0], [3, 0]), ([3, 0], [3, 4]), ([3, 4], [-4, 4]), ([-4, 4], [-4, 0]), ([0, 0], [0, 4])].map { Wall(a: $0.0, b: $0.1) }
            var w = Window(wall: 4, centerM: 0, sillM: 0, widthM: 1.2, heightM: 2.1)
            change(&w)
            s.room.windows = [w]
            s.hidden = [Selection.character.key]
            let from = SIMD3(-2.0, 1.9, 2.0), a = ViewMath.angles(from: from, to: [1.4, 0, 2])
            var l = LightInstance(fixtureId: "none", name: "Key", position: from, yawDeg: a.yaw, tiltDeg: a.pitch)
            (l.candelaOverride, l.beamDegOverride) = (4000, 50)
            s.lights = [l]
            func middle(_ px: [SIMD4<Float>]) -> Double {
                var sum = 0.0
                for y in 40..<50 { for x in 72..<88 { sum += Double(px[y * W + x].y) } }
                return sum / 160
            }
            let c = Catalog()
            let live = middle(try raster.renderLinear(s, c, view: .monitor, width: W, height: H))
            try tracer.start(s, c, width: W, height: H)
            try tracer.run(cap: 128, noiseTarget: 0)
            return (live, middle(try tracer.linear()))
        }
        let shut = try floor { $0.door = true }, open = try floor { $0.passage = true }
        print("doorway: shut \(shut), open \(open), \(log2(open.traced / open.raster)) stops")
        #expect(shut.raster < 1e-3 * open.raster && shut.traced < 1e-3 * open.traced)
        #expect(open.raster > 0.01 && abs(log2(open.traced / open.raster)) < 0.25)
    }
}
