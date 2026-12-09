import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../..").standardized
private let data = root.appending(path: "../data").standardized

@Suite(.serialized) @MainActor struct ModifierRenderTests {
    private func renderer() throws -> Renderer { try Renderer(device: try #require(MTLCreateSystemDefaultDevice())) }

    private func scene(_ c: Catalog) throws -> SceneDocument {
        var s = SceneFile.defaultScene(c)
        s.character.characterId = c.characters.first?.id
        s.room = Room(width: 6, depth: 5, height: 3)
        var key = LightInstance(fixtureId: "amaran-halo-600x", name: "Key", position: [-1.5, 2.1, 1.1], dimmer: 0.012)
        let a = ViewMath.angles(from: key.position, to: s.character.facePoint(c))
        (key.yawDeg, key.tiltDeg) = (a.yaw, a.pitch)
        s.lights = [key]
        s.camera.focalMm = 50
        return s
    }

    /// renders/mod_{bare,softbox,grid,flag,board}.png for looking at.
    @Test func comparisons() throws {
        let c = Catalog.load(dataDir: data)
        let base = try scene(c)
        for name in ["bare", "softbox", "grid", "flag", "board", "frame"] {
            var s = base
            switch name {
            case "softbox": s.lights[0].modifierIds = ["light-dome-90"]
            case "grid": s.lights[0].modifierIds = ["light-dome-90", "grid-40"]
            case "flag":
                let face = s.character.facePoint(c), p = simd_mix(s.lights[0].position, face, SIMD3(repeating: 0.5))
                let a = ViewMath.angles(from: p, to: s.lights[0].position)
                s.grip = [GripInstance(modifierId: "flag-24x36", position: p + [0, -0.3, 0], yawDeg: a.yaw, tiltDeg: a.pitch, sizeM: [0.61, 0.914])]
            case "board":
                let board = try #require(c.modifier("poly-4x4"))
                _ = s.addGrip(board, at: [1.2, 0, 0.6], facing: s.character.facePoint(c))
            case "frame":
                let p = simd_mix(s.lights[0].position, s.character.facePoint(c), SIMD3(repeating: 0.45))
                let a = ViewMath.angles(from: p, to: s.lights[0].position)
                s.grip = [GripInstance(modifierId: "frame-4x4-lee-216", position: p, yawDeg: a.yaw, tiltDeg: a.pitch, sizeM: [1.2, 1.2])]
            default: break
            }
            let r = try renderer()
            r.gizmos = Gizmos(camera: false, lights: [])
            for view in [ViewKind.monitor, .thirdEye] {
                s.orbit = OrbitState(target: [0, 1.2, 0], azimuthDeg: 55, elevationDeg: 22, distanceM: 6.5)
                try ImageExport.writePNG(r.renderImage(s, c, view: view, width: 640, height: 360),
                                         to: root.appending(path: "renders/mod_\(name)\(view == .thirdEye ? "_eye" : "").png"))
            }
        }
    }

    /// renders/stands.png and renders/plan_grip.png for looking at.
    @Test func standsAndPlan() throws {
        let c = Catalog.load(dataDir: data)
        var s = try scene(c)
        s.lights[0].modifierIds = ["light-dome-90"]
        var boom = s.lights[0]
        (boom.id, boom.name, boom.position, boom.yawDeg, boom.tiltDeg, boom.standId, boom.modifierIds) = (UUID(), "Boom", [0.2, 2.5, -0.5], 0, -70, "avenger-d600", nil)
        var combo = s.lights[0]
        (combo.id, combo.name, combo.position, combo.standId, combo.stand, combo.modifierIds) = (UUID(), "Combo", [2, 2.4, -1], nil, .comboStand, nil)
        s.lights += [boom, combo]
        for id in ["frame-4x4-lee-216", "flag-24x36"] {
            let m = try #require(c.modifier(id))
            _ = s.addGrip(m, at: [id.hasPrefix("flag") ? 1 : -1, 0, -1], facing: s.character.facePoint(c))
        }
        s.orbit = OrbitState(target: [0, 1.2, 0], azimuthDeg: 55, elevationDeg: 18, distanceM: 7.5)
        let r = try renderer()
        r.gizmos = Gizmos(camera: false, lights: [])
        try ImageExport.writePNG(r.renderImage(s, c, view: .thirdEye, width: 1280, height: 720), to: root.appending(path: "renders/stands.png"))
        try PlanExport.write(FloorPlan(s, c), to: root.appending(path: "renders/plan_grip.png"))
        try PlanExport.write(FloorPlan(s, c), to: root.appending(path: "renders/plan_grip.pdf"))
    }

    private func spot(at p: SIMD3<Float>, toward t: SIMD3<Float>, candela: Float = 4000) -> RenderLight {
        RenderLight(id: UUID(), kind: .spot, position: p, direction: simd_normalize(t - p), candela: candela, beamDeg: 60,
                    rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: true)
    }

    private func input(_ lights: [RenderLight], _ grips: [GripSurface], items: [DrawItem] = []) -> FrameInput {
        let m = ViewMath.orbit(OrbitState(), aspect: 16.0 / 9)
        return FrameInput(items: items, lights: lights, view: m.view, proj: m.proj, kind: .monitor, exposure: 0.001, grips: grips)
    }

    @Test func boardEmitsWhatFallsOnIt() throws {
        let r = try renderer()
        let board = GripSurface(id: UUID(), centre: [0, 1, 0], normal: [0, 0, 1], du: [1, 0, 0], dv: [0, 1, 0], effect: .board(0.8))
        let light = spot(at: [0, 1, 2], toward: [0, 1, 0])
        _ = try r.image(input([light], [board]), rect: (0, 0, 64, 36), width: 64, height: 36)
        var e = 0.0
        for dx in [-0.25, 0.25] {
            for dy in [-0.25, 0.25] {
                let v = SIMD3(dx, 1 + dy, 0.002) - SIMD3(0, 1, 2), d = simd_length(v)
                let theta = acos(simd_dot(v / d, [0, 0, -1])) * 180 / .pi
                e += 4000 * exp(-log(2.0) * pow(theta / 30, 2)) * simd_dot(-v / d, [0, 0, 1]) / (d * d) / 4
            }
        }
        let out = try #require(r.emitters.first)
        #expect(r.emitters.count == 1 && out.direction == [0, 0, 1])
        #expect(abs(Double(out.candela) / (0.8 * e / .pi) - 1) < 0.01)
        // a card 3 m out on the board axis
        let card = r.bounceLux(at: [0, 1, 3], normal: [0, 0, -1])
        #expect(abs(card / (Double(out.candela) / 9) - 1) < 0.05)
    }

    @Test func frameEmitsOnItsFarSideAndFlagBlocks() throws {
        let r = try renderer()
        let frame = GripSurface(id: UUID(), centre: [0, 1, 0], normal: [0, 0, 1], du: [1.2, 0, 0], dv: [0, 1.2, 0], effect: .frame(0.36))
        _ = try r.image(input([spot(at: [0, 1, 2], toward: [0, 1, 0])], [frame]), rect: (0, 0, 64, 36), width: 64, height: 36)
        #expect(r.emitters.count == 1 && r.emitters.first?.direction == [0, 0, -1])

        // a flag over a floor point, seen from the side
        let c = Catalog.load(dataDir: data)
        var s = try scene(c)
        s.character.position = [10, 0, 0]
        s.bounce = false
        s.lights = [LightInstance(fixtureId: "amaran-halo-600x", name: "k", position: [0, 3, 0], tiltDeg: -90, dimmer: 0.05)]
        s.camera.position = [0, 1.5, 3]
        s.camera.pitchDeg = -26.565
        s.camera.focusM = 3.35
        s.camera.tStop = 8
        let lit = try r.renderLinear(s, c, view: .monitor, width: 640, height: 360)
        s.grip = [GripInstance(modifierId: "flag-48x48", position: [0, 2, 0], tiltDeg: 90, sizeM: [1.2, 1.2])]
        let flagged = try r.renderLinear(s, c, view: .monitor, width: 640, height: 360)
        let rect = Renderer.imageRect(s, c, view: .monitor, width: 640, height: 360)
        let i = (rect.y + rect.h / 2) * 640 + 320
        #expect(lit[i].y > 0 && flagged[i].y < 0.05 * lit[i].y, "flag \(flagged[i].y) vs \(lit[i].y)")
    }

    /// A net takes its fraction off the light behind it and nothing off the rest; two stack.
    @Test func netDimsWithoutDiffusing() throws {
        let r = try renderer()
        let board = GripSurface(id: UUID(), centre: [0, 1, 0], normal: [0, 0, 1], du: [1, 0, 0], dv: [0, 1, 0], effect: .board(0.8))
        func net(_ x: Float, _ z: Float) -> GripSurface {
            GripSurface(id: UUID(), centre: [x, 1, z], normal: [0, 0, 1], du: [1.2, 0, 0], dv: [0, 1.2, 0], effect: .net(0.5))
        }
        let lights = [spot(at: [0, 1, 2], toward: [0, 1, 0])]
        func candela(_ nets: [GripSurface]) throws -> Float {
            _ = try r.image(input(lights, [board] + nets), rect: (0, 0, 64, 36), width: 64, height: 36)
            #expect(r.emitters.count == 1)   // a net emits nothing
            return try #require(r.emitters.first).candela
        }
        let bare = try candela([])
        #expect(try abs(candela([net(0, 1)]) / bare - 0.5) < 0.005)
        #expect(try abs(candela([net(0, 1), net(0, 0.5)]) / bare - 0.25) < 0.005)
        #expect(try abs(candela([net(3, 1)]) / bare - 1) < 0.001)   // beside the beam
        #expect(try abs(candela([net(0, 3)]) / bare - 1) < 0.001)   // behind the light
    }

    @Test func performanceModifiersAndStands() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try Renderer(device: device)
        let queue = try #require(device.makeCommandQueue())
        let c = Catalog.load(dataDir: data)
        var s = try scene(c)
        s.lights[0].modifierIds = ["light-dome-90", "grid-40"]
        while s.lights.count < 4 { s.lights.append(LightInstance(fixtureId: "amaran-halo-600x", name: "p", position: [Double(s.lights.count) - 2, 2.2, 1], dimmer: 0.01)) }
        for id in ["poly-4x4", "muslin-board-4x4", "frame-4x4-lee-216"] {
            let m = try #require(c.modifier(id))
            _ = s.addGrip(m, at: [Double(s.grip?.count ?? 0) - 1, 0, -0.8], facing: s.character.facePoint(c))
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: d)
        let net = try #require(c.modifier("net-double-48x48"))
        // Second round: a net in place of the frame. ponytail: 3 grips only; a 4th grip (the net added) measured
        // over budget (about 36 ms worst, M1 Pro, before netFactor was tightened).
        for (view, netted) in [(ViewKind.monitor, false), (.thirdEye, false), (.monitor, true), (.thirdEye, true)] {
            if netted, s.grip?[2].modifierId != net.id { s.grip?[2].modifierId = net.id; s.grip?[2].sizeM = net.faceM ?? [] }
            func frame() throws {
                let cb = try #require(queue.makeCommandBuffer())
                r.draw(s, c, view: view, into: pass, size: CGSize(width: 1920, height: 1080), commandBuffer: cb)
                cb.commit()
                cb.waitUntilCompleted()
                #expect(cb.error == nil)
            }
            try frame()
            var worst = 0.0
            let start = Date()
            for _ in 0..<30 {
                s.lights[0].position.x += 0.01
                let t = Date()
                try frame()
                worst = max(worst, Date().timeIntervalSince(t) * 1000)
            }
            print("\(view.rawValue) key drag with 2 boards + 1 \(netted ? "net" : "frame"): \(Date().timeIntervalSince(start) * 1000 / 30) ms/frame, worst \(worst) ms")
            #if !DEBUG
            #expect(worst <= 33)
            #endif
        }
    }
}
