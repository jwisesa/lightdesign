import Foundation
import simd
import Testing
@testable import SetLightCore

@Suite struct ModifierShapeTests {
    static func mod(_ json: String) throws -> Modifier { try JSONDecoder().decode(Modifier.self, from: Data(json.utf8)) }
    static func extent(_ meshes: [Mesh]) -> V3 {
        let p = meshes.flatMap(\.positions)
        return V3(p.map(\.x).max()! - p.map(\.x).min()!, p.map(\.y).max()! - p.map(\.y).min()!, p.map(\.z).max()! - p.map(\.z).min()!)
    }
    static func parts(_ json: String, r: Float = 0.1) throws -> [Mesh] {
        SceneMeshes.modifierParts([try mod(json)], headRadius: r, headFront: 0.05).map(\.mesh)
    }

    @Test func beautyDishIsFaceWideAndShallow() throws {
        let e = Self.extent(try Self.parts(#"{"id":"b","name":"Beauty dish","type":"reflector","category":"beauty_dish","faceM":[0.55,0.55]}"#))
        #expect(abs(e.x - 0.55) < 0.55 * 0.02 && abs(e.y - 0.55) < 0.55 * 0.02)
        #expect(e.z > 0.2 * 0.55 * 0.9 - 0.02)   // dish depth 0.2 D (ASSUMED)
    }

    @Test func domeIsAHemisphere() throws {
        let e = Self.extent(try Self.parts(#"{"id":"d","name":"Dome","type":"diffuser","category":"dome_diffuser","faceM":[0.4,0.4]}"#))
        #expect(abs(e.x - 0.4) < 0.008 && abs(e.z - 0.2) < 0.004)
    }

    @Test func scrimsMatchTheFaceAndHalfIsHalf() throws {
        let single = Self.extent(try Self.parts(#"{"id":"s","name":"Single scrim","type":"gobo","category":"scrim","faceM":[0.3,0.3]}"#))
        #expect(abs(single.x - 0.3) < 0.006 && abs(single.y - 0.3) < 0.006)
        let double = Self.extent(try Self.parts(#"{"id":"s2","name":"Double scrim","type":"gobo","category":"scrim","faceM":[0.3,0.3]}"#))
        #expect(double.z > single.z)
        let half = Self.extent(try Self.parts(#"{"id":"h","name":"Half single scrim","type":"gobo","category":"scrim","faceM":[0.3,0.3]}"#))
        #expect(abs(half.x - 0.3) < 0.006 && abs(half.y - 0.15) < 0.006)
    }

    @Test func gripFramesKeepTheirSizeExactly() throws {
        let c = Catalog(), json = #"{"id":"g","name":"G","type":"frame","category":"butterfly","faceM":[1,1],"transmission":0.5}"#
        var cat = c
        cat.modifiers = [try Self.mod(json)]
        for size in [[3.66, 3.66], [1.2, 1.8], [0.3, 0.45], [0.1, 0.6]] {
            let g = GripInstance(modifierId: "g", position: [0, 0.1, 0], sizeM: size)   // on the floor: no stands
            let items = SceneMeshes.build(grip: g, cat)
            #expect(!items.isEmpty)
            let e = Self.extent(items.map(\.mesh))
            #expect(abs(Double(e.x) - size[0]) < size[0] * 0.02 && abs(Double(e.y) - size[1]) < size[1] * 0.02, "\(size) -> \(e)")
        }
    }
}
