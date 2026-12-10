import Foundation
import Testing
import simd
@testable import SetLightCore

/// Colour page: saturation, 3-way, six colour vectors, and the output display primaries (CPU side).
@Suite struct ColourStyleTests {
    static let colours: [SIMD3<Double>] = [[0, 0, 0], [0.5, 0.5, 0.5], [0.9, 0.1, 0.1], [0.8, 0.8, 0.1], [0.1, 0.7, 0.2], [0.1, 0.7, 0.7], [0.2, 0.2, 0.9], [0.8, 0.2, 0.8], [0.4, 0.3, 0.2]]

    @Test func identityStyleIsANoOp() {
        let g = ColourGrade()
        #expect(!g.styleOn && !g.vectorsOn && g.isIdentity && GradeBake.make(g) == nil)
        for c in Self.colours { #expect(g.style(c) == c) }
        var h = ColourGrade(); h.sat = 1.0001
        #expect(h.styleOn && !h.isIdentity)
    }

    @Test func saturationAndThreeWay() {
        var g = ColourGrade(); g.sat = 0
        for c in Self.colours {
            let o = g.style(c), y = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
            #expect(simd_length(o - SIMD3(repeating: y)) < 1e-12)           // sat 0 = Rec.709 luma grey
        }
        g = ColourGrade(); g.lift = [0.1, 0.1, 0.1]
        #expect(abs(g.style([0, 0, 0]).x - 0.1) < 1e-12 && abs(g.style([1, 1, 1]).x - 1) < 1e-12)   // lift raises black, white stays
        g = ColourGrade(); g.gain = [2, 1, 0.5]
        #expect(simd_length(g.style([0.2, 0.2, 0.2]) - [0.4, 0.2, 0.1]) < 1e-12)
        g = ColourGrade(); g.gamma = [2, 2, 2]
        #expect(abs(g.style([0.25, 0.25, 0.25]).x - 0.5) < 1e-12)           // gamma 2: mids brighten, v^(1/2)
        g.gamma = [1, 1, 1]; g.gain = [1, 1, 1]; g.lift = [0, 0, 0]
        #expect(g.style([0.3, 0.4, 0.5]) == [0.3, 0.4, 0.5])
    }

    @Test func vectorsMoveTheirOwnHueAndLeaveGreyAlone() {
        var g = ColourGrade(); g.vecHue[0] = 1                              // red vector, +30 degrees: toward yellow
        let red = g.style([0.9, 0.1, 0.1])
        #expect(red.y > 0.1 + 0.2 && red.x > red.y)                          // green came up, still red-ish
        #expect(simd_length(g.style([0.5, 0.5, 0.5]) - [0.5, 0.5, 0.5]) < 1e-12)
        #expect(simd_length(g.style([0.1, 0.7, 0.2]) - [0.1, 0.7, 0.2]) < 1e-12)   // green is 120 degrees away: weight 0
        g = ColourGrade(); g.vecSat[4] = -1                                  // blue vector fully desaturated
        let blue = g.style([0.2, 0.2, 0.9]), r = g.style([0.9, 0.1, 0.1])
        #expect(abs(blue.x - blue.z) < 1e-12 && abs(blue.x - 1.3 / 3) < 1e-12)   // pure blue hue -> mean grey
        #expect(simd_length(r - [0.9, 0.1, 0.1]) < 1e-12)
        g = ColourGrade(); g.vecLum[2] = -1                                  // green vector to black
        #expect(simd_length(g.style([0, 0.8, 0])) < 1e-12)
        #expect(simd_length(g.style([0.5, 0.5, 0.5]) - [0.5, 0.5, 0.5]) < 1e-12)
    }

    @Test func clampAndRoundTrip() throws {
        var g = ColourGrade()
        g.sat = 9; g.lift = [9, -9, .nan]; g.gamma = [0, 99, 1]; g.vecHue = [3, 0, 0, 0, 0, 0]; g.vecSat = [1, 2]   // wrong length
        let c = g.clamped()
        #expect(c.sat == 2 && c.lift == [0, 0, 0] && c.gamma == [0.2, 5, 1] && c.vecHue[0] == 1 && c.vecSat == [Double](repeating: 0, count: 6))
        var h = ColourGrade(); h.sat = 1.4; h.lift = [0.02, 0, -0.03]; h.gain = [1.1, 1, 0.9]; h.vecHue[3] = 0.4; h.vecLum[5] = -0.25
        #expect(try JSONDecoder().decode(ColourGrade.self, from: JSONEncoder().encode(h)) == h)
        // a grade saved before these keys existed
        let old = Data(#"{"master":{"gamma":1.4},"space":"rec709"}"#.utf8)
        let o = try JSONDecoder().decode(ColourGrade.self, from: old)
        #expect(o.sat == 1 && o.lift == [0, 0, 0] && !o.styleOn && o.master.gamma == 1.4)
    }

    @Test func displayDefaultsAndBackwardCompatibility() throws {
        let cat = Catalog()
        var s = SceneFile.defaultScene(cat)
        s.colour = ColourSetup(recording: "slog3/sgamut3", view: "log")
        #expect(!String(decoding: SceneFile.encode(s), as: UTF8.self).contains("display"))   // default is not written
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour?.displayPrimaries == .srgb)
        s.colour?.display = "p3"
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour?.display == "p3")
        s.colour?.display = "rec2020"
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour?.displayPrimaries == .rec2020)
        s.colour?.display = "nonsense"
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour?.display == nil)           // unknown -> sRGB, dropped on load
        s.colour?.display = "srgb"
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour?.display == nil)
        #expect(DisplayPrimaries(stored: nil) == .srgb && DisplayPrimaries(stored: "x") == .srgb)
    }

    @Test func displayMatricesAndTransfer() {
        for d in DisplayPrimaries.allCases {
            let back = d.gamut.matrix(to: .rec709) * d.matrix
            for c in 0..<3 { for r in 0..<3 { #expect(abs(back[c][r] - (c == r ? 1 : 0)) < 1e-9, "\(d)") } }
            let w = d.matrix * SIMD3<Double>(1, 1, 1)
            #expect(abs(w.x - 1) < 1e-3 && abs(w.y - 1) < 1e-3 && abs(w.z - 1) < 1e-3, "\(d) white \(w)")   // D65 in all three
            #expect(abs(d.encode(1) - 1) < 1e-12 && d.encode(0) == 0)
        }
        let id = DisplayPrimaries.srgb.matrix
        for c in 0..<3 { for r in 0..<3 { #expect(abs(id[c][r] - (c == r ? 1 : 0)) < 1e-12) } }
        // sRGB: IEC 61966-2-1 values: 0.0031308 -> 0.04045, 0.5 -> 0.7354
        #expect(abs(DisplayPrimaries.srgb.encode(0.0031308) - 0.04045) < 1e-5 && abs(DisplayPrimaries.srgb.encode(0.5) - 0.735357) < 1e-5)
        #expect(DisplayPrimaries.p3.encode(0.3) == DisplayPrimaries.srgb.encode(0.3))      // Display P3 uses the sRGB curve
        // BT.2020: continuous at 0.018 (0.0810 linear segment, 0.0812 power segment), 0.5 -> 1.099 * 0.5^0.45 - 0.099
        #expect(abs(DisplayPrimaries.rec2020.encode(0.018) - 4.5 * 0.018) < 5e-4)
        #expect(abs(DisplayPrimaries.rec2020.encode(0.5) - (1.099 * pow(0.5, 0.45) - 0.099)) < 1e-12)
        // pure Rec.709 red is inside P3 and Rec.2020: positive components, green and blue small but nonzero
        let p3 = DisplayPrimaries.p3.matrix * SIMD3<Double>(1, 0, 0)
        #expect(p3.x < 1 && p3.x > 0.8 && p3.y > 0 && p3.z >= 0)
    }
}
