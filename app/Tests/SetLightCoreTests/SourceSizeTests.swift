import Testing
@testable import SetLightCore

@Test func shadowSourceFollowsTheFixture() {
    func spec(_ kind: String, _ size: [Double?]?) -> FixtureSpec { FixtureSpec(id: "x", brand: "T", model: "X", kind: kind, sizeMm: size) }
    let small = Photometry.sourceDiameterM(spec("fresnel", [150, 160, 200]), beamDeg: 30)
    let large = Photometry.sourceDiameterM(spec("open face", [505, 724, 524]), beamDeg: 30)
    #expect(small > 0.09 && small < 0.16 && large > 0.3)
    #expect(Photometry.sourceDiameterM(spec("cob", [239, 253, 424]), beamDeg: 120) == 0.03)
    #expect(Photometry.sourceDiameterM(spec("cob", nil), beamDeg: 40) == 0.10)
    #expect(Photometry.sourceDiameterM(nil, beamDeg: 40) == 0.10)
}
