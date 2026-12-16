import Testing
@testable import SetLightCore

@Test func fixtureMeshOBJ() {
    let parts = FixtureShape.meshParts("v 0 0 0\nv 1 0 0\nv 0 1 0\ng body\nf 1 2 3\ng face\nf 3 2 1\nf 1 1 1\n")
    #expect(parts.map(\.role) == [.body, .face])
    #expect(parts.map { $0.mesh.indices.count } == [3, 3])   // the degenerate triangle is dropped
    #expect(parts.first?.mesh.normals.first == [0, 0, 1])
    #expect(FixtureShape.meshParts("v 0 0 0\nf 1 2 3\n").isEmpty)   // out-of-range index: fall back to the procedural head
}
