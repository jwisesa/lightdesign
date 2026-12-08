import Foundation
import Testing
import simd
@testable import SetLightCore

private let catalog = Catalog()
private let size = CGSize(width: 1200, height: 800)

private func scene() -> (SceneDocument, UUID) {
    var s = SceneFile.defaultScene(catalog)
    let light = LightInstance(fixtureId: "f", name: "Key", position: SIMD3(1, 2, 0.5), yawDeg: 20, tiltDeg: -30, dimmer: 0.4)
    s.lights = [light]
    return (s, light.id)
}

/// A ray from a fixed eye through a world point.
private func ray(through p: SIMD3<Double>, from eye: SIMD3<Double> = SIMD3(4, 5, 6)) -> Ray { Ray(origin: eye, direction: p - eye) }

private func screen(_ p: SIMD3<Double>, _ o: OrbitState) throws -> CGPoint {
    let m = ViewMath.orbit(o, aspect: 1.5)
    return try #require(ViewMath.project(p, view: m.view, proj: m.proj, size: size))
}

@Suite struct GizmoTests {
    @Test func rayAxisParameter() throws {
        let o = SIMD3<Double>(1, 2, 3), x = SIMD3<Double>(1, 0, 0)
        let t = try #require(Gizmo.axisParameter(ray(through: o + x * 2.5), origin: o, axis: x))
        #expect(abs(t - 2.5) < 1e-9)
        // A ray that misses the line still gives the closest point on it.
        let skew = Ray(origin: SIMD3(4, 9, 3), direction: SIMD3(0, 0, 1))
        #expect(abs(try #require(Gizmo.axisParameter(skew, origin: o, axis: x)) - 3) < 1e-9)
        #expect(Gizmo.axisParameter(Ray(origin: .zero, direction: x), origin: o, axis: x) == nil)
        #expect(Gizmo.planeHit(Ray(origin: .zero, direction: x), point: o, normal: SIMD3(0, 1, 0)) == nil)
    }

    @Test func axisDragMovesOneComponentAndSnaps() {
        let (s, id) = scene()
        let o = s.lights[0].position, x = SIMD3<Double>(1, 0, 0)
        let from = ray(through: o + x * 0.2), to = ray(through: o + x * 0.937)
        let free = Gizmo.drag(.axis(0), .light(id), from: from, to: to, start: s, snap: false).lights[0].position
        #expect(abs(free.x - (o.x + 0.737)) < 1e-9)
        #expect(abs(free.y - o.y) < 1e-9 && abs(free.z - o.z) < 1e-9)
        let snapped = Gizmo.drag(.axis(0), .light(id), from: from, to: to, start: s, snap: true).lights[0].position
        #expect(snapped.x == 17.0 / 10)
        let floor = Gizmo.drag(.floor, .light(id), from: ray(through: o), to: ray(through: o + SIMD3(0.5, 0, -0.25)), start: s, snap: false)
        #expect(simd_distance(floor.lights[0].position, o + SIMD3(0.5, 0, -0.25)) < 1e-9)
    }

    @Test func ringTurnsTheAimTheSameWay() {
        let (s, id) = scene()
        let o = s.lights[0].position
        func turn(_ ring: Int, yaw: Double, tilt: Double) -> LightInstance {
            let a = o + ViewMath.forward(yawDeg: 20, tiltDeg: ring == 1 ? -30 : 0)
            let b = o + ViewMath.forward(yawDeg: yaw, tiltDeg: ring == 1 ? tilt : 0)
            let eye = ring == 1 ? SIMD3<Double>(9, 6, 2) : SIMD3(2, 9, 3)
            return Gizmo.drag(.ring(ring), .light(id), from: ray(through: a, from: eye), to: ray(through: b, from: eye),
                              start: s, snap: false).lights[0]
        }
        #expect(abs(turn(0, yaw: 65, tilt: 0).yawDeg - 65) < 1e-6)
        #expect(abs(turn(1, yaw: 20, tilt: 10).tiltDeg - 10) < 1e-6)
        let snapped = Gizmo.drag(.ring(0), .light(id), from: ray(through: o + SIMD3(1, 0, 0), from: SIMD3(2, 9, 3)),
                                 to: ray(through: o + SIMD3(1, 0, 0.4), from: SIMD3(2, 9, 3)), start: s, snap: true)
        #expect(snapped.lights[0].yawDeg == 45)   // 20 + 21.8, to the nearest 15
    }

    @Test func scaleOnlyCharacterAndRoom() {
        let (s, id) = scene()
        #expect(Gizmo.handles(.scale, .light(id)).isEmpty && Gizmo.handles(.scale, .camera).isEmpty)
        let wide = Gizmo.drag(.scale(0), .room, from: ray(through: .zero), to: ray(through: SIMD3(0.51, 0, 0)), start: s, snap: true)
        #expect(wide.room.width == 7 && wide.room.depth == s.room.depth)
    }

    @Test func handleHitIgnoresEndOnAxes() {
        let handles: [(GizmoHandle, [CGPoint])] = [(.axis(1), [CGPoint(x: 50, y: 50), CGPoint(x: 51, y: 50)]),
                                                   (.axis(0), [CGPoint(x: 50, y: 50), CGPoint(x: 130, y: 50)])]
        #expect(Gizmo.hit(CGPoint(x: 50, y: 52), handles: handles) == .axis(0))
        #expect(Gizmo.hit(CGPoint(x: 90, y: 70), handles: handles) == nil)
    }
}

@Suite struct NavigationTests {
    @Test func topViewIsTrueOrthographic() throws {
        let o = Navigate.preset(OrbitState(), .top)
        let a = try screen(SIMD3(1, 0, -1), o), b = try screen(SIMD3(1, 2.8, -1), o)
        #expect(hypot(a.x - b.x, a.y - b.y) < 0.01)
        let right = try screen(SIMD3(2, 0, -1), o)
        #expect(right.x > a.x && abs(right.y - a.y) < 0.01)   // +X right, -Z up
    }

    @Test func frameCentresAndFits() throws {
        let (s, id) = scene()
        for ortho in [Bool?.none, true] {
            var start = OrbitState()
            start.ortho = ortho
            let box = try #require(Picking.bounds(.light(id), s, catalog))
            let o = Navigate.frame(start, box, aspect: 1.5)
            let centre = try screen((box.min + box.max) / 2, o)
            #expect(hypot(centre.x - 600, centre.y - 400) < 2)
            for corner in [box.min, box.max] {
                #expect(CGRect(origin: .zero, size: size).contains(try screen(corner, o)))
            }
        }
    }

    @Test func zoomKeepsThePointUnderTheCursor() throws {
        let o = OrbitState(), p = CGPoint(x: 900, y: 250)
        let m = ViewMath.orbit(o, aspect: 1.5)
        let forward = o.target - ViewMath.ray(CGPoint(x: 600, y: 400), view: m.view, proj: m.proj, size: size).origin
        let hit = try #require(Gizmo.planeHit(ViewMath.ray(p, view: m.view, proj: m.proj, size: size), point: o.target, normal: forward))
        let after = try screen(hit, Navigate.zoom(o, by: 0.5, at: p, size: size))
        #expect(hypot(after.x - p.x, after.y - p.y) < 0.5)
    }

    @Test func pointerTable() {
        typealias V = ViewportInput
        #expect(V.mode(button: 0) == .empty)
        #expect(V.mode(button: 0, onObject: true) == .body)
        #expect(V.mode(button: 0, onHandle: true, onObject: true) == .handle)
        #expect(V.mode(button: 0, option: true, onHandle: true) == .handle)
        #expect(V.mode(button: 0, option: true, onObject: true) == .empty)   // click selects, drag orbits
        #expect(V.mode(button: 2) == .orbit)
        #expect(V.mode(button: 1) == .pan && V.mode(button: 2, shift: true) == .pan)
        #expect(V.mode(button: 2, option: true) == .pan && V.mode(button: 0, space: true, onObject: true) == .pan)
        #expect(V.mode(button: 1, option: true) == .dolly && V.mode(button: 2, control: true) == .dolly)
        #expect(V.button(0, control: true) == 1 && V.mode(button: 0, control: true, onObject: true) == .pan)
        #expect(V.swipePans(setting: false, shift: true) && !V.swipePans(setting: true, shift: true))
    }

    @Test func orbitAndZoomKeepThePivotOnScreen() throws {
        let pivot = SIMD3<Double>(1.2, 0.4, -0.7)
        for ortho in [Bool?.none, true] {
            var o = OrbitState()
            o.ortho = ortho
            let before = try screen(pivot, o)
            let turned = Navigate.orbit(o, dx: 40, dy: -25, pivot: pivot)
            let after = try screen(pivot, turned)
            #expect(hypot(after.x - before.x, after.y - before.y) < 0.5 && turned.distanceM == o.distanceM)
            var z = o
            for amount in Array(repeating: 0.2, count: 5) + Array(repeating: -0.2, count: 5) {
                z = Navigate.zoom(z, by: amount, anchor: pivot)
                let at = try screen(pivot, z)
                #expect(hypot(at.x - before.x, at.y - before.y) < 0.5)
            }
            #expect(abs(z.distanceM - o.distanceM) < 1e-9)
        }
        let o = OrbitState(), plain = Navigate.orbit(o, dx: 40, dy: -25, pivot: nil)
        #expect(abs(plain.azimuthDeg - (o.azimuthDeg - 16)) < 1e-12 && abs(plain.elevationDeg - (o.elevationDeg - 10)) < 1e-12)
        #expect(plain.target == o.target && plain.distanceM == o.distanceM)
    }

    @Test func clickPicksCharacterAndFloorClears() throws {
        var (s, _) = scene()
        s.lights = []
        s.orbit = Navigate.preset(s.orbit, .front)
        let torso = s.character.position + SIMD3(0, 1.2, 0)
        #expect(Picking.pick(try screen(torso, s.orbit), size: size, s, catalog) == .character)
        #expect(Picking.pick(CGPoint(x: 30, y: 780), size: size, s, catalog) == nil)
        s.toggleHidden(.character)
        #expect(Picking.pick(try screen(torso, s.orbit), size: size, s, catalog) == nil)
    }
}

@Suite struct OutlinerTests {
    @Test func duplicateCopiesAllButIdNamePosition() throws {
        var (s, id) = scene()
        let source = s.lights[0]
        let made = s.duplicateLight(id)
        let copyID = try #require(made)
        var copy = s.lights[1]
        #expect(copy.id == copyID && copyID != id && copy.name == "Key 2")
        #expect(abs(simd_distance(copy.position, source.position) - 0.3) < 1e-9)
        (copy.id, copy.name, copy.position) = (source.id, source.name, source.position)
        #expect(copy == source)
        _ = s.duplicateLight(copyID)
        #expect(s.lights.map(\.name).sorted() == ["Key", "Key 2", "Key 3"])
    }

    @Test func hiddenAndNamesRoundTripAndOldFilesLoad() throws {
        var (s, id) = scene()
        let original = s
        s.toggleHidden(.light(id))
        #expect(s.visibleLights.isEmpty)
        #expect(Photometry.renderLights(s, catalog).isEmpty)
        s.toggleHidden(.light(id))
        #expect(s == original)
        s.toggleHidden(.room)
        s.rename(.camera, to: "A cam")
        s.orbit = Navigate.preset(s.orbit, .side)
        let back = try SceneFile.decode(SceneFile.encode(s))
        #expect(back == s && back.name(of: .camera) == "A cam")
        let old = try SceneFile.decode(SceneFile.encode(original))
        #expect(old.hidden == nil && old.names == nil && old.orbit.ortho == nil)
    }

    @Test func cancelledDragLeavesNoUndoEntryAndKeepsRedo() {
        let (a, _) = scene()
        var b = a; b.camera.position.x = 1
        var c = a; c.camera.position.x = 2
        var h = UndoHistory()
        h.record(a, b, at: 0)
        _ = h.undo(from: b)          // redo holds b
        h.hold(true)
        h.record(a, c, at: 1)
        #expect(h.cancel() == a)
        #expect(h.undo.isEmpty && h.redo == [b])
    }
}
