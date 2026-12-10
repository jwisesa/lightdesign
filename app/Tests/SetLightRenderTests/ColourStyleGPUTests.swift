import Foundation
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

@MainActor extension ColourGPUTests {
    private static let styleProbes: [SIMD3<Float>] = [[0, 0, 0], [0.01, 0.02, 0.03], [0.05, 0.18, 0.4], [0.18, 0.18, 0.18], [0.5, 0.2, 0.7], [0.9, 0.9, 0.9],
                                                       [0.99, 0.5, 0.01], [0.6, 0.05, 0.05], [0.05, 0.4, 0.1], [0.4, 0.35, 0.02], [0.05, 0.3, 0.3], [0.2, 0.05, 0.4]]
    private func enc(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }
    private func dec(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    @Test func styleOnTheGPUMatchesTheCPUReference() throws {
        var g = ColourGrade()
        g.sat = 1.3; g.lift = [0.02, 0, -0.02]; g.gamma = [1.2, 1, 0.9]; g.gain = [1.1, 1, 0.95]
        g.vecHue = [0.5, -0.4, 0.3, 0, 0.8, -0.6]; g.vecSat = [-0.3, 0.5, 0, 0.4, -0.5, 0.2]; g.vecLum = [0.2, 0, -0.3, 0.1, 0, 0.4]
        let bake = try #require(GradeBake.make(g))
        let want: [SIMD3<Float>] = Self.styleProbes.map { p in
            let e = SIMD3((0..<3).map { enc(Double(p[$0])) })
            let o = bake.grade.style(SIMD3((0..<3).map { bake.grade.channel($0, e[$0]) }))   // identity levels and curves: the table is the identity
            return SIMD3(Float(dec(o.x)), Float(dec(o.y)), Float(dec(o.z)))
        }
        let f = frame(.scene, .logc3)
        let expect = try run(want, width: want.count, height: 1, f)
        let got = try run(Self.styleProbes, width: want.count, height: 1, f, grade: bake)
        for (a, b) in zip(got, expect) { #expect(simd_length(a - b) < 6e-3, "gpu \(a) cpu \(b)") }
        let plain = try run(Self.styleProbes, width: want.count, height: 1, f)
        #expect(zip(got, plain).contains { simd_length($0 - $1) > 0.05 })
    }

    @Test func onlyAVectorChangedLeavesOtherHuesAndGreys() throws {
        var g = ColourGrade(); g.vecHue[4] = 1; g.vecSat[4] = 0.5   // blue vector
        let bake = try #require(GradeBake.make(g))
        let f = frame(.scene, .logc3)
        let got = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f, grade: bake)
        let plain = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f)
        for i in [0, 3, 5] { #expect(simd_length(got[i] - plain[i]) < 4e-3, "grey \(i)") }   // black, 18 % grey, near white: no chroma, untouched
        #expect(simd_length(got[7] - plain[7]) < 4e-3)                                         // red is 120 degrees from blue
        #expect(simd_length(got[11] - plain[11]) > 0.02)                                       // the blue-violet probe moved
    }

    @Test func srgbDisplayIsIdenticalToNoDisplay() throws {
        let f = frame(.scene, .logc3)
        let a = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f)
        let b = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f, display: .srgb)
        #expect(a == b)   // exactly: the stage is not entered
    }

    @Test(arguments: [DisplayPrimaries.p3, .rec2020])
    func displayEncodingOnTheGPUMatchesTheCPUReference(_ d: DisplayPrimaries) throws {
        let f = frame(.scene, .logc3)
        let base = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f)   // sRGB signal of the tone-mapped picture
        let got = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f, display: d)
        for (s, o) in zip(base, got) {
            let lin = SIMD3<Double>(dec(Double(s.x)), dec(Double(s.y)), dec(Double(s.z)))
            let m = d.matrix * lin
            let want = SIMD3(d.encode(m.x), d.encode(m.y), d.encode(m.z))
            #expect(abs(Double(o.x) - want.x) < 2e-3 && abs(Double(o.y) - want.y) < 2e-3 && abs(Double(o.z) - want.z) < 2e-3, "\(d) \(s) gpu \(o) cpu \(want)")
        }
        #expect(zip(base, got).contains { simd_length($0 - $1) > 0.01 })   // the code values really moved
        // a grey stays grey in every encoding
        #expect(abs(got[3].x - got[3].y) < 2e-3 && abs(got[3].y - got[3].z) < 2e-3)
    }

    @Test func displayRoundTripsBackToSRGBWithinAnEightBitStep() throws {
        // Display P3 codes -> decode -> inverse matrix -> sRGB codes: the picture is the same colours
        let f = frame(.scene, .logc3)
        let base = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f)
        let p3 = try run(Self.styleProbes, width: Self.styleProbes.count, height: 1, f, display: .p3)
        for (s, o) in zip(base, p3) {
            let lin = DisplayPrimaries.p3.gamut.matrix(to: .rec709) * SIMD3<Double>(dec(Double(o.x)), dec(Double(o.y)), dec(Double(o.z)))
            let back = SIMD3(enc(lin.x), enc(lin.y), enc(lin.z))
            #expect(abs(back.x - Double(s.x)) < 1.5 / 255 && abs(back.y - Double(s.y)) < 1.5 / 255 && abs(back.z - Double(s.z)) < 1.5 / 255)
        }
    }
}
