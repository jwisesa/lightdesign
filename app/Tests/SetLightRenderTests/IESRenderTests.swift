import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

private let renders = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("renders")
private let sensor = SensorMode(name: "test", widthMm: 36, heightMm: 20.25)
private let W = 640, H = 360

/// Synthetic LM-63 text (type C). Hand-written for the tests; nothing here ships as data.
private func ies(v: [Double], h: [Double], _ cd: (Double, Double) -> Double) -> String {
    var s = "IESNA:LM-63-2002\n[TEST] synthetic\nTILT=NONE\n1 -1 1 \(v.count) \(h.count) 1 2 0.1 0.1 0.1\n1 1 100\n"
    s += v.map { String($0) }.joined(separator: " ") + "\n" + h.map { String($0) }.joined(separator: " ") + "\n"
    for hh in h { s += v.map { String(cd($0, hh)) }.joined(separator: " ") + "\n" }
    return s
}
private func steps(_ a: Double, _ b: Double, _ s: Double) -> [Double] { stride(from: a, through: b, by: s).map { $0 } }
/// Full strength toward C0 (the fixture's right), 10 percent toward C180, 55 percent at C90 and C270.
private let oneSided = ies(v: steps(0, 180, 5), h: steps(0, 360, 15)) { g, c in
    1000 * exp(-pow(g / 40, 2)) * (cos(c * .pi / 180) > 1e-4 ? 1 : (cos(c * .pi / 180) < -1e-4 ? 0.1 : 0.55))
}
private func gaussian(beam: Double) -> String {
    ies(v: steps(0, 180, 0.5), h: [0]) { g, _ in g > 1.5 * beam ? 0 : 1000 * exp(-log(2) * pow(g / (beam / 2), 2)) }
}

private func makeWall() -> DrawItem {
    let c = SIMD3<Float>(0, 1.5, 0), u = SIMD3<Float>(3, 0, 0), v = SIMD3<Float>(0, 1.5, 0), n = SIMD3<Float>(0, 0, 1)
    return DrawItem(mesh: Mesh(positions: [c - u - v, c + u - v, c + u + v, c - u + v], normals: [n, n, n, n], indices: [0, 1, 2, 0, 2, 3]),
                    transform: matrix_identity_float4x4, material: .diffuse(albedo: SIMD3(repeating: 0.5)), views: [.monitor, .thirdEye], castsShadow: false)
}

private func light(_ at: SIMD3<Float> = [0, 1.5, 3], text: String?, candela: Float = 1000, beam: Float = 40) -> RenderLight {
    var l = RenderLight(id: UUID(), kind: .spot, position: at, direction: simd_normalize(SIMD3<Float>(0, 1.5, 0) - at), candela: candela, beamDeg: beam,
                        rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: false)
    if let text, let p = try? IESProfile(parsing: text, name: "t") { l.ies = p; l.candela = p.peakCd; l.beamDeg = p.beamDeg }
    return l
}

@MainActor private func frame(_ lights: [RenderLight]) -> FrameInput {
    let cam = CameraRig(bodyId: "", sensorMode: "", lensId: "", focalMm: 50, position: [0, 1.5, 6], focusM: 6)
    let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
    return FrameInput(items: [makeWall()], lights: lights, view: m.view, proj: m.proj, kind: .monitor,
                      exposure: Float(Exposure.scale(tStop: 4, shutterS: 0.02, iso: 800)))
}
@MainActor private func linear(_ r: Renderer, _ f: FrameInput, png: String? = nil) throws -> [SIMD4<Float>] {
    let rect = (x: 0, y: 0, w: W, h: H)
    if let png { try ImageExport.writePNG(r.image(f, rect: rect, width: W, height: H), to: renders.appendingPathComponent("\(png).png")) }
    return try r.linear(f, rect: rect, width: W, height: H)
}
private func mean(_ px: [SIMD4<Float>], x: Int, y: Int = H / 2, r: Int = 4) -> Double {
    var s = 0.0
    for j in (y - r)...(y + r) { for i in (x - r)...(x + r) { s += Double(px[j * W + i].y) } }
    return s / Double((2 * r + 1) * (2 * r + 1))
}

extension RenderTests {
    private func makeRenderer() throws -> Renderer { try Renderer(device: try #require(MTLCreateSystemDefaultDevice())) }
    @Test func iesOneSidedWallWasherIsBrightOnTheRight() throws {
        let r = try makeRenderer()
        let px = try linear(r, frame([light(text: oneSided)]), png: "ies_one_sided")
        let right = mean(px, x: W / 2 + 120), left = mean(px, x: W / 2 - 120)
        print("IES one-sided: right \(right) left \(left) ratio \(right / left)")
        #expect(abs(right / left - 10) < 0.6)   // 1.0 vs 0.1 at the same angle, same distance
        let plain = try linear(r, frame([light(text: nil)]))
        #expect(abs(mean(plain, x: W / 2 + 120) / mean(plain, x: W / 2 - 120) - 1) < 0.02)   // without IES the wall is symmetric
    }

    @Test func iesSymmetricFileMatchesTheAnalyticSpotWithinOnePercent() throws {
        let r = try makeRenderer()
        let a = try linear(r, frame([light(text: nil, candela: 1000, beam: 40)]), png: "ies_sym_spot")
        let b = try linear(r, frame([light(text: gaussian(beam: 40))]), png: "ies_sym_ies")
        var worst = 0.0, n = 0
        for x in stride(from: 40, to: W - 40, by: 8) {
            let u = mean(a, x: x), v = mean(b, x: x)
            guard u > 0.3 * mean(a, x: W / 2) else { continue }   // inside the beam; the tails are tiny
            worst = max(worst, abs(v / u - 1)); n += 1
        }
        print("IES symmetric vs spot: worst relative difference \(worst) over \(n) samples")
        #expect(n > 10 && worst < 0.01)
    }

    @Test func iesFrameTimeWithOneAndEightLights() throws {
        let r = try makeRenderer()
        func ms(_ ls: [RenderLight]) throws -> Double {
            let f = frame(ls)
            _ = try linear(r, f)
            let t0 = CFAbsoluteTimeGetCurrent()
            for _ in 0..<20 { _ = try linear(r, f) }
            return (CFAbsoluteTimeGetCurrent() - t0) * 1000 / 20
        }
        let spread: (Int, String?) -> [RenderLight] = { n, t in (0..<n).map { light([Float($0) - Float(n) / 2, 1.5, 3], text: t) } }
        let none1 = try ms(spread(1, nil)), one = try ms(spread(1, oneSided)), none8 = try ms(spread(8, nil)), eight = try ms(spread(8, oneSided))
        print("IES frame ms (wall clock incl. readback, 640x360): 1 plain \(none1), 1 IES \(one), 8 plain \(none8), 8 IES \(eight)")
        #expect(eight < 100)   // interactive
    }

    @Test func iesInThePathTracerKeepsTheBrightSide() throws {
        let t = try PathTracer(device: try #require(MTLCreateSystemDefaultDevice()))
        var f = frame([light(text: oneSided)])
        f.exposure = Float(Exposure.scale(tStop: 4, shutterS: 0.02, iso: 800))
        try t.start(f, rect: (x: 0, y: 0, w: W, h: H), width: W, height: H)
        try t.run(cap: 32, noiseTarget: 0)
        try ImageExport.writePNG(t.image(), to: renders.appendingPathComponent("ies_one_sided_pt.png"))
        let px = try t.linear()
        let right = mean(px, x: W / 2 + 120), left = mean(px, x: W / 2 - 120)
        print("IES path tracer: ratio \(right / left)")
        #expect(abs(right / left - 10) < 1.5)
    }
}
