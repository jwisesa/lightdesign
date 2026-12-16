import simd
import Testing
@testable import SetLightCore

@Suite struct FixtureShapeTests {
    static func spec(_ kind: String, _ model: String = "X", line: String? = nil, size: [Double?]? = nil) -> FixtureSpec {
        FixtureSpec(id: model, brand: "T", line: line, model: model, kind: kind, sizeMm: size)
    }

    @Test func formFactorMapping() {
        for (kind, form) in [("cob", FormFactor.cob), ("fresnel", .fresnel), ("panel", .panel), ("mat", .mat),
                             ("tube", .tube), ("par", .par), ("bulb", .bulb)] {
            #expect(FormFactor(Self.spec(kind)) == form)
        }
        #expect(FormFactor(Self.spec("other", "Halo16")) == .ring)
        #expect(FormFactor(Self.spec("other", "LR150")) == .ring)
        #expect(FormFactor(Self.spec("other", "QuikSpot", line: "Spots")) == .par)
        #expect(FormFactor(Self.spec("other", "M1", size: [145, 70, 15])) == .panel)
        #expect(FormFactor(Self.spec("other", "Orbiter")) == .cob)
    }

    @Test func sizesComeFromDataAndAssumptionsAreNamed() {
        let cob = FixtureShape.size(Self.spec("cob", size: [239, 253, 424]))
        #expect(cob.m == SIMD3<Float>(0.239, 0.253, 0.424) && cob.assumed.isEmpty)
        // Long side first or last, a tube still lies along X.
        #expect(FixtureShape.size(Self.spec("tube", size: [47, 47, 1200])).m.x == 1.2)
        #expect(FixtureShape.size(Self.spec("bulb", size: [114.6, 91.8, 91.8])).m.z == Float(0.1146))
        #expect(FixtureShape.size(Self.spec("mat", size: [660, 340, nil])).assumed == ["depth"])
        #expect(FixtureShape.size(Self.spec("panel")).assumed == ["width", "height", "depth"])
    }

    @Test func meshesAreWellFormedAndNearTheStatedSize() {
        for kind in ["cob", "fresnel", "panel", "mat", "tube", "par", "bulb", "other"] {
            let f = Self.spec(kind, kind == "other" ? "Ring" : "X")
            let parts = FixtureShape.parts(f)
            #expect(parts.contains { $0.role == .face }, "\(kind) has no emitting face")
            for part in parts {
                #expect(part.mesh.indices.allSatisfy { Int($0) < part.mesh.positions.count })
                #expect(part.mesh.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-3 }, "\(kind) normals")
            }
            let p = parts.flatMap(\.mesh.positions), s = FixtureShape.size(f).m
            let span = p.reduce(p[0]) { simd_max($0, $1) } - p.reduce(p[0]) { simd_min($0, $1) }
            // Barn doors, yokes and braces stick out, never by more than twice the body.
            let big = s.max()
            #expect(span.max() >= big * 0.9 && span.max() <= big * 2, "\(kind) span \(span) size \(s)")
        }
    }

    @Test func yokedHeadsFillTheDatasheetBox() {
        for kind in ["cob", "fresnel", "open face", "par", "panel"] {
            let s = SIMD3<Float>(0.239, 0.253, 0.424)
            let p = FixtureShape.yoked(nil, kind, size: s, tiltDeg: 0).parts.dropLast().flatMap(\.mesh.positions)
            let span = p.reduce(p[0]) { simd_max($0, $1) } - p.reduce(p[0]) { simd_min($0, $1) }
            #expect(simd_reduce_max(simd_abs(span - s)) < 0.001, "\(kind) \(span)")
        }
    }

    @Test func dropRayToFloor() throws {
        let room = Room()   // 6 x 5 m
        let p = try #require(Placement.floorPoint(Ray(origin: [0, 2, 2], direction: [0.5, -1, -1]), room: room))
        #expect(simd_distance(p, [1, 0, 0]) < 1e-9)
        let clamped = try #require(Placement.floorPoint(Ray(origin: [0, 1, 0], direction: [10, -1, 0]), room: room))
        #expect(clamped.x == 3 && clamped.y == 0)
        #expect(Placement.floorPoint(Ray(origin: [0, 2, 0], direction: [0, 0, -1]), room: room) == nil)
        #expect(Placement.floorPoint(Ray(origin: [0, 2, 0], direction: [0, 1, -1]), room: room) == nil)
    }
}
