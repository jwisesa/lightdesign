import Testing
@testable import SetLightCore

@Test func headThroughTheCeilingIsFlagged() {
    var light = LightInstance(fixtureId: "x", name: "Key", position: [0, 2.95, 0])
    #expect(RigCheck.ceiling(Room(height: 3, hasCeiling: true), light, nil) != nil)
    #expect(RigCheck.ceiling(Room(height: 3, hasCeiling: false), light, nil) == nil)
    light.position.y = 1.5
    #expect(RigCheck.ceiling(Room(height: 3, hasCeiling: true), light, nil) == nil)
}

@Test func counterweightBalancesTheHead() {
    #expect(RigCheck.counterweight(headKg: 4, reachM: 1).contains("about 8.0 kg"))
    #expect(RigCheck.counterweight(headKg: nil, reachM: 1).contains("Enter the head weight"))
}
