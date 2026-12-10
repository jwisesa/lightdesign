import Foundation
import Testing
@testable import SetLightCore

@Suite struct CameraRigTests {
    let catalog = Catalog.load(dataDir: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../data").standardized)

    @Test func everyBodyHasAShapeAndStaysBehindTheLens() {
        for body in catalog.cameras {
            #expect(catalog.cameraShapes.contains { $0.id == body.id }, "\(body.id)")
        }
        for shape in catalog.cameraShapes {
            #expect(CameraShapes.local(shape).positions.allSatisfy { $0.z <= -CameraShapes.front + 1e-5 }, "\(shape.id)")
        }
    }

    @Test func supportReachesTheFloorFollowsHeightAndRoundTrips() throws {
        var s = SceneFile.defaultScene(catalog)
        let old = Equipment.csv(s, catalog)
        #expect(!old.contains("Camera support"))
        for kind in CameraSupport.allCases {
            for y in [0.8, 1.6, 2.2] {
                s.camera.support = kind.rawValue
                s.camera.position.y = y
                let all = CameraShapes.support(s, catalog.cameraShape(s.camera)).flatMap { $0.0.positions }
                #expect(all.allSatisfy { $0.y > -0.05 && $0.y < Float(y) + 0.2 }, "\(kind) \(y)")
                if kind != .handheld || y >= 1 { #expect(all.map(\.y).min()! < 0.05, "\(kind) \(y)") }
            }
            #expect(Equipment.csv(s, catalog).contains("Camera support"))
            #expect(try SceneFile.decode(SceneFile.encode(s)).camera.support == kind.rawValue)
        }
        s.camera.support = "crane-of-the-future"
        #expect(try SceneFile.decode(SceneFile.encode(s)).camera.support == nil)
    }
}
