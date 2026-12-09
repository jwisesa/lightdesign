import Foundation
import Testing
import simd
@testable import SetLightCore

private let dataDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")

@Suite struct LensPhysicsTests {
    private func area(blades n: Int, polygon w: Double, steps: Int = 20000) -> Double {
        let h = 2 * Double.pi / Double(steps)
        return (0..<steps).reduce(0.0) { acc, i in let r = Aperture.radius(theta: (Double(i) + 0.5) * h, blades: n, polygon: w); return acc + 0.5 * r * r * h }
    }

    @Test func irisKeepsTheAreaOfACircle() {
        for n in [3, 5, 8, 9, 14, 15] {
            for w in [0.0, 0.3, 0.6, 1.0] {
                #expect(abs(area(blades: n, polygon: w) - .pi) < 0.003 * .pi, "\(n) blades, polygon \(w)")
            }
        }
    }

    @Test func irisHasOneVertexPerBlade() {
        for n in [5, 8, 9, 14] {
            let steps = 3600
            let r = (0..<steps).map { Aperture.radius(theta: Double($0) * 2 * .pi / Double(steps), blades: n, polygon: 1) }
            let peaks = (0..<steps).filter { r[$0] > r[($0 + steps - 1) % steps] && r[$0] >= r[($0 + 1) % steps] && r[$0] > 0.5 * (r.max()! + r.min()!) }.count
            #expect(peaks == n, "\(n)")
            // tip to flat is 1/cos(pi/N) (LENS_REFERENCES section 3)
            #expect(abs(r.max()! / r.min()! - 1 / cos(.pi / Double(n))) < 1e-3)
        }
    }

    @Test func roundedBladesSitBetweenTheCircleAndThePolygon() {
        func ratio(_ w: Double) -> Double {
            let r = (0..<720).map { Aperture.radius(theta: Double($0) * .pi / 360, blades: 6, polygon: w) }
            return r.max()! / r.min()!
        }
        #expect(ratio(0) == 1)
        #expect(ratio(0.25) > 1 && ratio(0.25) < ratio(0.5) && ratio(0.5) < ratio(1))
        // the rotation turns the vertices
        #expect(abs(Aperture.radius(theta: 0, blades: 6, polygon: 1, rotation: 0) - Aperture.radius(theta: 0.3, blades: 6, polygon: 1, rotation: 0.3)) < 1e-9)
        // blades show about 1 stop down for straight N <= 9, later for rounded or many blades
        #expect(Aperture.visibility(stopsDown: 1, blades: 8, rounded: 0, wideOpen: nil) == 1)
        #expect(Aperture.visibility(stopsDown: 0, blades: 8, rounded: 0, wideOpen: nil) == 0.6)
        #expect(Aperture.visibility(stopsDown: 0, blades: 14, rounded: 0, wideOpen: nil) == 0)
        #expect(Aperture.visibility(stopsDown: 1, blades: 14, rounded: 0, wideOpen: nil) < 1 && Aperture.visibility(stopsDown: 2, blades: 14, rounded: 0, wideOpen: nil) == 1)
    }

    @Test func ovalRatioFollowsTheSqueezeOnlyForFrontAnamorphics() {
        for q in [1.3, 1.5, 1.8, 2.0] { #expect(Aperture.ovalRatio(squeeze: q, model: .front, hybridRatio: nil) == q) }
        #expect(Aperture.ovalRatio(squeeze: 2, model: .rear, hybridRatio: nil) == 1)
        #expect(Aperture.ovalRatio(squeeze: 1.5, model: .hybrid, hybridRatio: 2) == 2)
        #expect(Aperture.ovalRatio(squeeze: 1, model: .front, hybridRatio: nil) == 1)
    }

    @Test func naturalFalloffIsCosFourth() {
        #expect(abs(Falloff.cos4(angleDeg: 15) - 0.8705) < 1e-3 && abs(Falloff.cos4(angleDeg: 15) - 0.87) < 0.005)   // LENS_REFERENCES: 0.87
        #expect(abs(Falloff.cos4(angleDeg: 30) - 0.5625) < 1e-9 && abs(Falloff.cos4(angleDeg: 30) - 0.56) < 0.005)
        // the picture's x of tan(theta) = x·w/2f gives the same: 1/(1+t)² = cos⁴
        let t = pow(tan(15 * Double.pi / 180), 2)
        #expect(abs(1 / pow(1 + t, 2) - Falloff.cos4(angleDeg: 15)) < 1e-12)
        #expect(abs(Falloff.naturalStops(kx: t, ky: 0, x: 1, y: 0) - 4 * log2(cos(15 * Double.pi / 180))) < 1e-9)
        // the optical part clears with the stop, the natural part does not exist in this function
        #expect(Falloff.opticalClearance(stopsDown: 0, clearStops: 3) == 1 && Falloff.opticalClearance(stopsDown: 3, clearStops: 3) == 0)
        #expect(Falloff.exponent(smoothness: 1) == 2 && Falloff.exponent(smoothness: 0) == 6)
    }

    @Test func catEyeGeometry() {
        let e = SIMD2<Double>(1, 0)
        // centre of the frame: the whole pupil
        #expect(CatEye.contains([0.95, 0], e: e, rn: 0, catEye: 1, stopsDown: 0) && CatEye.contains([0, 0.95], e: e, rn: 0, catEye: 1, stopsDown: 0))
        // corner, wide open: thinned along the radial direction, full along the tangent
        #expect(!CatEye.contains([0.8, 0], e: e, rn: 1, catEye: 1, stopsDown: 0))
        #expect(CatEye.contains([0.3, 0], e: e, rn: 1, catEye: 1, stopsDown: 0) && CatEye.contains([0, 0.8], e: e, rn: 1, catEye: 1, stopsDown: 0))
        // area by sampling: about 39% of the disc at the corner, all of it two stops down, in between at one stop
        func share(_ stops: Double) -> Double {
            var inside = 0, total = 0
            for i in -100...100 { for j in -100...100 {
                let u = SIMD2(Double(i), Double(j)) / 100
                guard simd_length(u * CatEye.pupilScale(stopsDown: stops)) <= CatEye.pupilScale(stopsDown: stops) else { continue }
                total += 1
                if CatEye.contains(u * CatEye.pupilScale(stopsDown: stops) / CatEye.pupilScale(stopsDown: stops), e: e, rn: 1, catEye: 1, stopsDown: stops) { inside += 1 }
            } }
            return Double(inside) / Double(total)
        }
        #expect(abs(share(0) - 0.391) < 0.01)   // two unit circles 1 apart: 1.228 / pi
        #expect(share(1) > share(0) && share(1) < 0.99)
        #expect(share(2.05) > 0.99)
        #expect(abs(CatEye.clearsAtStops(rn: 1, catEye: 1) - 2) < 1e-9)   // within the "2-3 stops" of LENS_REFERENCES (Wikipedia, Vignetting)
        #expect(CatEye.clearsAtStops(rn: 0.5, catEye: 1) < CatEye.clearsAtStops(rn: 1, catEye: 1))
        #expect(CatEye.clearsAtStops(rn: 1, catEye: 0.3) < 1)
    }

    @Test func ghostsLieOnTheLineThroughTheCentre() {
        let s = SIMD2<Double>(0.4, -0.2)
        for k in Flare.ghostScales {
            let g = Flare.ghostPosition(source: s, scale: k)
            #expect(abs(g.x * s.y - g.y * s.x) < 1e-12)   // collinear with the centre
        }
        let mirrored = Flare.ghostPosition(source: s, scale: -0.45)
        #expect(simd_dot(mirrored, s) < 0 && abs(simd_length(mirrored) - 0.45 * simd_length(s)) < 1e-12)
        #expect(Flare.ghostPosition(source: .zero, scale: -1) == .zero)
    }
}

@Suite struct LensCharacterDataTests {
    private var catalog: Catalog { Catalog.load(dataDir: dataDir) }

    @Test func familiesComeFromTheResearchTable() throws {
        let c = catalog
        func lens(_ id: String) throws -> LensCharacter { try #require(c.lenses.first { $0.id == id }).character }
        #expect(try lens("cooke-s4i").blades == 8 && lens("cooke-s4i").evidence("blades") == .datasheet)
        #expect(try lens("cooke-s7i").blades == 9 && lens("cooke-panchro-i-classic-ff").blades == 9)
        #expect(try lens("cooke-anamorphic-i-s35").blades == 11 && lens("atlas-orion-2x").blades == 14 && lens("zeiss-cp3").blades == 14)
        #expect(try lens("arri-zeiss-master-anamorphic").blades == 15 && lens("fujinon-premista").blades == 13)
        #expect(try lens("sigma-cine-ff-high-speed").blades == 9 && lens("laowa-proteus-2x").blades == 10 && lens("sirui-saturn-1.6x").blades == 10)
        #expect(try lens("dzofilm-arcana-1.5x").blades == 14 && lens("canon-cn-e-primes").blades == 11)
        #expect(try lens("angenieux-optimo-anamorphic-2x").bokehModel == .rear)
        #expect(try lens("dzofilm-arcana-1.5x").bokehModel == .hybrid && lens("dzofilm-arcana-1.5x").ovalRatio == 2)
        #expect(try lens("atlas-orion-2x").breathingPct(atMm: 65) == 5 && lens("tokina-vista").breathingPct(atMm: 18) == 2)
        #expect(try lens("tokina-vista").breathingPct(atMm: 35)! > 0.7 && lens("tokina-vista").breathingPct(atMm: 35)! < 2)
        #expect(try lens("cooke-s4i").distortionK1 == 0, "no distortion number exists")
        for l in c.lenses where l.character.characterised { #expect(!l.character.note.isEmpty, "\(l.id) needs a source note") }
    }

    @Test func unknownLensesAreUncharacterisedAndFlagged() throws {
        let c = catalog
        let g = try #require(c.lenses.first { $0.id == "generic-prime-t2" })
        #expect(!g.character.characterised && g.character.blades == 9 && g.character.rounded == 0.7)
        #expect(g.character.evidenceLine.contains("Blades: 9 ASSUMED") && g.character.evidenceLine.contains("ASSUMED:"))
        #expect(try #require(c.lenses.first { $0.id == "cooke-s4i" }).character.evidenceLine.hasPrefix("Blades: 8 DATASHEET; flare DESCRIBED") == false)   // flare is ASSUMED for the S4/i
        #expect(c.lenses.filter { !$0.character.characterised }.count > 10)
        // the missing or broken file leaves everything uncharacterised
        #expect(LensCharacterFile.load(URL(fileURLWithPath: "/nonexistent/lens_character.json")).byId.isEmpty)
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("lc-bad.json")
        try Data("{\"by_lens_id\": 3}".utf8).write(to: bad)
        #expect(LensCharacterFile.load(bad).byId.isEmpty && !LensCharacterFile.load(bad).problems.isEmpty)
    }

    @Test func fieldsAreClampedAndUnknownFieldsDefault() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lc-odd.json")
        try Data("{\"by_lens_id\": {\"x\": {\"blades\": 99, \"rounded\": 5, \"future_field\": 1, \"evidence\": {\"blades\": \"datasheet\", \"nonsense\": \"MAYBE\"}}}}".utf8).write(to: url)
        let c = try #require(LensCharacterFile.load(url).byId["x"])
        #expect(c.blades == 24 && c.rounded == 1 && c.veil == LensCharacter.generic.veil && c.characterised)
        #expect(c.evidence == ["blades": .datasheet])
    }

    @Test func sceneFilesRoundTripAndOldOnesLoad() throws {
        let c = catalog
        var s = SceneFile.defaultScene(c)
        #expect(s.lensSetup == nil)
        let old = try SceneFile.decode(SceneFile.encode(s))
        #expect(old.lensSetup == nil)
        s.lensSetup = LensSetup(enabled: false, flare: 0.25, blades: 6)
        let back = try SceneFile.decode(SceneFile.encode(s))
        #expect(back.lensSetup == s.lensSetup)
        s.lensSetup = LensSetup(enabled: nil, flare: 7, blades: 99)
        let wild = try SceneFile.decode(SceneFile.encode(s))
        #expect(wild.lensSetup == LensSetup(enabled: nil, flare: 1, blades: 24))
    }

    private func frame(_ id: String, focal: Double = 50, focus: Double = 3, tStop: Double? = nil, setup: LensSetup? = nil) -> LensFrame? {
        let c = catalog
        let lens = c.lenses.first { $0.id == id }!
        var cam = CameraRig(bodyId: "arri-alexa35", sensorMode: "4.6K 16:9", lensId: id, focalMm: focal, focusM: focus, tStop: tStop ?? lens.widest(atMm: focal))
        cam.lensId = id
        return LensFrame.build(character: lens.character, lens: lens, camera: cam, picture: c.imageSensor(cam), setup: setup, widthPx: 1920)
    }

    @Test func theMasterSwitchFollowsTheData() throws {
        #expect(frame("generic-prime-t2") == nil)                                   // uncharacterised: automatic = off
        #expect(frame("cooke-s4i") != nil && frame("atlas-orion-2x") != nil)         // data-backed: on
        #expect(frame("cooke-s4i", setup: LensSetup(enabled: false)) == nil)
        #expect(frame("generic-prime-t2", setup: LensSetup(enabled: true)) != nil)
        #expect(frame("cooke-s4i", setup: LensSetup(flare: 0))?.flareOn == false)
        let a = try #require(frame("cooke-s4i")), b = try #require(frame("atlas-orion-2x"))
        #expect(a.lens.x == 8 && b.lens.x == 14 && a != b)   // an S4/i and an Orion look different
        // only anamorphics streak
        #expect(frame("cooke-s4i")!.flare0.w == 0 && frame("atlas-orion-2x")!.flare0.w > 0)
        // oval ratio reaches the shader as 1/ratio of the width
        #expect(abs(Double(b.lens.z) - 0.5) < 1e-6 && Double(a.lens.z) == 1)
        let rear = try #require(frame("angenieux-optimo-anamorphic-2x")), hybrid = try #require(frame("dzofilm-arcana-1.5x"))
        #expect(rear.lens.z == 1 && abs(Double(hybrid.lens.z) - 0.5) < 1e-6)
    }

    @Test func fallOffSplitsNaturalFromOptical() throws {
        let open = try #require(frame("cooke-s4i", tStop: 2)), down = try #require(frame("cooke-s4i", tStop: 8))
        #expect(open.fall == down.fall && open.fall.w == 1)           // the natural term does not depend on the stop
        #expect(open.vignette.w == 3 && open.vignette.z == 0)         // no optical number exists for this lens: none invented
        var lens = try #require(catalog.lenses.first { $0.id == "cooke-s4i" })
        lens.vignetteCornerStops = -1.5
        let cam = CameraRig(bodyId: "arri-alexa35", sensorMode: "4.6K 16:9", lensId: lens.id, focalMm: 50, tStop: 2)
        func optical(_ t: Double) -> Float {
            var c = cam; c.tStop = t
            return LensFrame.build(character: lens.character, lens: lens, camera: c, picture: catalog.imageSensor(c), setup: nil, widthPx: 1920)!.vignette.z
        }
        #expect(optical(2) == -1.5 && optical(2 * pow(2, 0.5)) > -1.5 && optical(2 * pow(2, 1.5)) == 0)   // gone 3 stops down
    }

    @Test func breathingNeedsANumber() throws {
        func fov(_ id: String, focal: Double, focus: Double) -> Double { frame(id, focal: focal, focus: focus)!.focalMm }
        #expect(fov("cooke-s4i", focal: 50, focus: 0.9) == 50)                      // no number: none
        #expect(fov("tokina-vista", focal: 18, focus: 100) > 17.99)                 // infinity: unchanged
        let near = fov("tokina-vista", focal: 18, focus: 0.9)
        #expect(abs(near / 18 - 0.98) < 0.002)                                          // about 2% at the closest focus
        #expect(fov("atlas-orion-2x", focal: 50, focus: 0.9) / 50 < 0.96)
    }
}
