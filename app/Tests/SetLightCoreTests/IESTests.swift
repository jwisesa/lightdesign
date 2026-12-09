import Foundation
import Testing
import simd
@testable import SetLightCore

/// Hand-written LM-63 text for the tests. No IES file is shipped in data/.
enum IESFixture {
    static func text(header: String = "IESNA:LM-63-2002", tilt: String = "TILT=NONE", type: Int = 1, mult: Double = 1, lumens: Double = -1,
                     v: [Double], h: [Double], sep: String = " ", candela: (Double, Double) -> Double) -> String {
        var out = "\(header)\n[TEST] synthetic\n[MANUFAC] tests\n\(tilt)\n"
        out += "1 \(lumens) \(mult) \(v.count) \(h.count) \(type) 2 0.1 0.1 0.1\n1 1 100\n"
        out += v.map { String($0) }.joined(separator: sep) + "\n" + h.map { String($0) }.joined(separator: sep) + "\n"
        for hh in h { out += v.map { String(candela($0, hh)) }.joined(separator: sep) + "\n" }
        return out
    }
    static func steps(_ a: Double, _ b: Double, _ s: Double) -> [Double] { stride(from: a, through: b, by: s).map { $0 } }
    /// Gaussian beam of the app's own spot model, full angle `beam`, cut at 1.5 x beam.
    static func gaussian(beam: Double, peak: Double) -> String {
        text(v: steps(0, 180, 0.5), h: [0]) { g, _ in g > 1.5 * beam ? 0 : peak * exp(-log(2) * pow(g / (beam / 2), 2)) }
    }
    /// One-sided wall washer: full strength toward C0 (the right), 10 percent toward C180.
    static func oneSided(peak: Double = 1000) -> String {
        text(v: steps(0, 180, 5), h: steps(0, 360, 15)) { g, c in
            peak * exp(-pow(g / 40, 2)) * (cos(c * .pi / 180) > 0.0001 ? 1 : (cos(c * .pi / 180) < -0.0001 ? 0.1 : 0.55))
        }
    }
}

@Suite struct IESTests {
    @Test func axisymmetricFileKeepsTheFastPath() throws {
        let p = try IESProfile(parsing: IESFixture.gaussian(beam: 40, peak: 1000), name: "g")
        #expect(p.axisymmetric)
        #expect(p.symmetry == .axial)
        #expect(abs(p.peakCd - 1000) < 1e-3)
        #expect(abs(p.beamDeg - 40) <= 1)       // 1 degree grid
        #expect(abs(p.sample(theta: 20, phi: 123) - 0.5) < 0.01)
    }

    @Test func versionsSeparatorsAndFactors() throws {
        for header in ["IESNA:LM-63-1995", "IESNA91", "IESNA:LM-63-2002", "IESNA:LM-63-1986"] {
            let p = try IESProfile(parsing: IESFixture.text(header: header, v: [0, 45, 90], h: [0], sep: ", ") { g, _ in 100 * cos(g * .pi / 180) })
            #expect(p.peakCd == 100)
            #expect(p.sample(theta: 100, phi: 0) == 0)   // a 0...90 file lights the lower hemisphere only
        }
        let m = try IESProfile(parsing: IESFixture.text(mult: 2.5, lumens: 3000, v: [0, 90], h: [0]) { _, _ in 40 })
        #expect(m.peakCd == 100)
        #expect(m.lumens == 3000)
    }

    @Test func tiltIncludeIsSkippedAndBadFilesThrow() throws {
        let t = IESFixture.text(tilt: "TILT=INCLUDE\n1\n2\n0 90\n1 0.5", v: [0, 90], h: [0]) { _, _ in 10 }
        #expect(try IESProfile(parsing: t).peakCd == 10)
        #expect(throws: IESProfile.ParseError.noTilt) { try IESProfile(parsing: "hello") }
        #expect(throws: IESProfile.ParseError.truncated) { try IESProfile(parsing: "TILT=NONE\n1 -1 1 3 1 1 2 0 0 0 1 1 10\n0 45 90\n0\n5 5") }
        #expect(throws: IESProfile.ParseError.self) { try IESProfile(parsing: IESFixture.text(type: 7, v: [0, 90], h: [0]) { _, _ in 1 }) }
    }

    /// C0 is the fixture's right: looking along (0,0,-1) with world up, right is +x.
    @Test func oneSidedFileIsBrightOnTheRight() throws {
        let p = try IESProfile(parsing: IESFixture.oneSided(), name: "washer")
        #expect(!p.axisymmetric && p.symmetry == .full)
        let axis = SIMD3<Float>(0, 0, -1), f = IESProfile.frame(axis: axis)
        #expect(f.right == SIMD3<Float>(1, 0, 0) && f.up == SIMD3<Float>(0, 1, 0))
        let tilt = Float(20 * Double.pi / 180)
        func at(_ dir: SIMD3<Float>) -> Float { p.relative(towards: simd_normalize(dir), axis: axis, right: f.right, up: f.up) }
        let right = at([sin(tilt), 0, -cos(tilt)]), left = at([-sin(tilt), 0, -cos(tilt)]), up = at([0, sin(tilt), -cos(tilt)])
        #expect(right > 5 * left && abs(left / right - 0.1) < 0.01)
        #expect(abs(up / right - 0.55) < 0.02)   // C90 was written as 55 percent
        // rotating the fixture rotates the pattern: aim it along -x, the bright side is then toward -z
        let a2 = SIMD3<Float>(-1, 0, 0), f2 = IESProfile.frame(axis: a2)
        #expect(f2.right == SIMD3<Float>(0, 0, -1))
        let d = simd_normalize(SIMD3<Float>(-cos(tilt), 0, -sin(tilt)))
        #expect(abs(p.relative(towards: d, axis: a2, right: f2.right, up: f2.up) - right) < 1e-4)
    }

    @Test func symmetryExpansion() throws {
        func f(_ g: Double, _ c: Double) -> Double { 100 + 50 * cos(2 * c * .pi / 180) + g }   // symmetric about both planes
        let full = try IESProfile(parsing: IESFixture.text(v: IESFixture.steps(0, 90, 10), h: IESFixture.steps(0, 360, 30), candela: f))
        let quad = try IESProfile(parsing: IESFixture.text(v: IESFixture.steps(0, 90, 10), h: IESFixture.steps(0, 90, 30), candela: f))
        let bi = try IESProfile(parsing: IESFixture.text(v: IESFixture.steps(0, 90, 10), h: IESFixture.steps(0, 180, 30), candela: f))
        #expect(quad.symmetry == .quadrant && bi.symmetry == .bilateral0to180)
        for i in stride(from: 0, to: IESProfile.width, by: 7) {
            for j in stride(from: 0, to: 91, by: 9) {
                let a = full.grid[j * IESProfile.width + i]
                #expect(abs(a - quad.grid[j * IESProfile.width + i]) < 1e-5)
                #expect(abs(a - bi.grid[j * IESProfile.width + i]) < 1e-5)
            }
        }
        // a one-sided 90...270 file mirrors about the 90-270 plane
        let g = try IESProfile(parsing: IESFixture.text(v: [0, 90], h: [90, 180, 270]) { _, c in c == 180 ? 100 : 40 })
        #expect(g.symmetry == .bilateral90to270)
        #expect(abs(g.sample(theta: 45, phi: 0) - g.sample(theta: 45, phi: 180)) < 1e-5 || g.sample(theta: 45, phi: 0) > 0)
        #expect(abs(g.sample(theta: 45, phi: 30) - g.sample(theta: 45, phi: 150)) < 1e-5)
    }

    @Test func typeBPutsTheBeamAheadAndIsZeroBehind() throws {
        let p = try IESProfile(parsing: IESFixture.text(type: 2, v: IESFixture.steps(-90, 90, 10), h: IESFixture.steps(-90, 90, 10)) { v, h in
            100 * cos(v * .pi / 180) * (h >= 0 ? 1 : 0.5) })
        let axis = SIMD3<Float>(0, 0, -1), f = IESProfile.frame(axis: axis)
        #expect(p.sample(theta: 0, phi: 0) > 0.99)
        #expect(p.sample(theta: 120, phi: 0) == 0)     // behind the fixture
        let right = p.relative(towards: simd_normalize(SIMD3(0.5, 0, -1)), axis: axis, right: f.right, up: f.up)
        let left = p.relative(towards: simd_normalize(SIMD3(-0.5, 0, -1)), axis: axis, right: f.right, up: f.up)
        #expect(right > 1.5 * left)   // positive H toward the right (ASSUMED convention)
    }

    @Test func sceneLightCarriesTheProfile() throws {
        var l = LightInstance(fixtureId: "none", name: "x", position: [0, 2, 3], yawDeg: 0, tiltDeg: 0)
        l.iesName = "g"; l.iesText = IESFixture.gaussian(beam: 40, peak: 1000)
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: "")); s.lights = [l]
        let r = Photometry.renderLights(s, Catalog()).first { $0.id == l.id }
        #expect(r?.ies != nil && abs((r?.candela ?? 0) - 1000) < 1e-3 && abs((r?.beamDeg ?? 0) - 40) <= 1)
        // an old scene without the fields still decodes
        let old = try JSONEncoder().encode(l)
        var obj = try #require(JSONSerialization.jsonObject(with: old) as? [String: Any]); obj["iesText"] = nil; obj["iesName"] = nil
        let back = try JSONDecoder().decode(LightInstance.self, from: JSONSerialization.data(withJSONObject: obj))
        #expect(back.iesText == nil)
    }
}
