import Foundation
import Testing
import simd
@testable import SetLightCore

@Suite struct ColourGradeTests {
    @Test func levelsMath() {
        var l = Levels()
        #expect(l.apply(0.3) == 0.3)
        l.inBlack = 0.2; l.inWhite = 0.6
        #expect(l.apply(0.2) == 0 && l.apply(0.6) == 1)
        #expect(l.apply(0.1) == 0 && l.apply(0.9) == 1)          // clipped
        #expect(abs(l.apply(0.4) - 0.5) < 1e-12)                  // midpoint, gamma 1
        l.gamma = 2                                               // t^(1/2): mids brighten
        #expect(abs(l.apply(0.4) - 0.5.squareRoot()) < 1e-12)
        l = Levels(); l.outBlack = 0.1; l.outWhite = 0.9
        #expect(abs(l.apply(0) - 0.1) < 1e-12 && abs(l.apply(1) - 0.9) < 1e-12)
        var bad = Levels(); bad.inBlack = 0.9; bad.inWhite = 0.1; bad.gamma = .nan; bad.clamp()
        #expect(bad.inWhite > bad.inBlack && bad.gamma == 1)
    }

    @Test func curvesAreMonotoneWithFixedEnds() {
        let pts = [CurvePoint(0, 0), CurvePoint(0.25, 0.05), CurvePoint(0.5, 0.5), CurvePoint(0.75, 0.97), CurvePoint(1, 1)]
        #expect(MonotoneCurve.eval(pts, 0) == 0 && MonotoneCurve.eval(pts, 1) == 1)
        for p in pts { #expect(abs(MonotoneCurve.eval(pts, p.x) - p.y) < 1e-12) }   // passes through its points
        var prev = -1.0
        for i in 0...1000 {
            let y = MonotoneCurve.eval(pts, Double(i) / 1000)
            #expect(y >= prev - 1e-12 && y >= 0 && y <= 1)   // monotone, no overshoot
            prev = y
        }
        // steep step: still no overshoot
        let steep = [CurvePoint(0, 0), CurvePoint(0.49, 0), CurvePoint(0.51, 1), CurvePoint(1, 1)]
        for i in 0...1000 { let y = MonotoneCurve.eval(steep, Double(i) / 1000); #expect(y >= -1e-12 && y <= 1 + 1e-12) }
        #expect(MonotoneCurve.eval(MonotoneCurve.identity, 0.37) == 0.37)
        // cleaning pins the ends and sorts
        let c = MonotoneCurve.clean([CurvePoint(0.9, 0.9), CurvePoint(0.2, 0.1), CurvePoint(0.5, 0.5)])
        #expect(c.first?.x == 0 && c.last?.x == 1 && zip(c, c.dropFirst()).allSatisfy { $0.x < $1.x })
        #expect(MonotoneCurve.clean([]) == MonotoneCurve.identity)
    }

    @Test func primariesMatrixRoundTrip() {
        for g in Gamut.gradeSpaces {
            let to = Gamut.rec709.matrix(to: g), back = g.matrix(to: .rec709)
            let id = back * to
            for c in 0..<3 { for r in 0..<3 { #expect(abs(id[c][r] - (c == r ? 1 : 0)) < 1e-9, "\(g.name)") } }
            // the working white (1,1,1) stays white in every space
            let w = to * SIMD3(1, 1, 1)
            #expect(abs(w.x - w.y) < 1e-3 && abs(w.y - w.z) < 1e-3, "\(g.name) \(w)")
        }
        var g = ColourGrade()
        #expect(g.primariesMatrix == matrix_identity_double3x3)
        g.space = Gamut.ap1.id; g.mix = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        #expect(g.clamped().space == Gamut.rec709.id)           // identity mix: space is irrelevant
        g.mix = [1.2, -0.1, -0.1, 0, 1, 0, 0, 0, 1]
        let m = g.primariesMatrix                                  // a mix with unit row sums keeps neutral grey neutral
        let grey = m * SIMD3(0.18, 0.18, 0.18)
        #expect(abs(grey.y - 0.18) < 1e-6 && abs(grey.x - 0.18) < 1e-3)
    }

    @Test func identityBakesToNothing() {
        #expect(GradeBake.make(nil) == nil && GradeBake.make(ColourGrade()) == nil)
        var g = ColourGrade(); g.mix = ColourGrade.identityMix; g.space = Gamut.ap0.id
        #expect(GradeBake.make(g) == nil)                         // only a space chosen, nothing mixed
        let b = GradeBake(ColourGrade()), n = GradeBake.size
        for i in 0..<n { for c in 0..<3 { #expect(abs(Double(b.table[i * 3 + c]) - Double(i) / Double(n - 1)) < 1e-6) } }
        g = ColourGrade(); g.master.inBlack = 0.3
        #expect(GradeBake.make(g) != nil)
    }

    @Test func savesFromOlderVersionsStillLoad() throws {
        let cat = Catalog()
        var s = SceneFile.defaultScene(cat)
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour?.grade == nil)
        // an older colour block without a grade key
        s.colour = ColourSetup(recording: "slog3/sgamut3", view: "log", noise: true)
        let old = SceneFile.encode(s)
        #expect(!String(decoding: old, as: UTF8.self).contains("grade"))
        #expect(try SceneFile.decode(old).colour == s.colour)
        // round trip
        var g = ColourGrade()
        g.master.gamma = 1.4; g.curveRed = [CurvePoint(0, 0), CurvePoint(0.5, 0.3), CurvePoint(1, 1)]; g.space = Gamut.rec2020.id; g.mix = [1, 0.1, 0, 0, 1, 0, 0, 0, 1]
        s.colour?.grade = g
        #expect(try SceneFile.decode(SceneFile.encode(s)).colour?.grade == g)
        // a partial grade (keys missing) fills with defaults; wild values are clamped; an identity grade is dropped
        #expect(String(decoding: SceneFile.encode(s), as: UTF8.self).contains("curveRed"))
        let partial = #"{"grade":{"master":{"gamma":99,"inBlack":-4},"space":"nonsense","mix":[1,2]}}"#
        let dict = try JSONSerialization.jsonObject(with: SceneFile.encode(s)) as! [String: Any]
        var d2 = dict
        d2["colour"] = try JSONSerialization.jsonObject(with: Data(partial.utf8))
        let loaded = try SceneFile.decode(JSONSerialization.data(withJSONObject: d2))
        let lg = try #require(loaded.colour?.grade)
        #expect(lg.master.gamma == 10 && lg.master.inBlack == 0 && lg.space == Gamut.rec709.id && lg.mix == ColourGrade.identityMix)
        d2["colour"] = ["grade": [String: Any]()]
        #expect(try SceneFile.decode(JSONSerialization.data(withJSONObject: d2)).colour?.grade == nil)
    }
}
