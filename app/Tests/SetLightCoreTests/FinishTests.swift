import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd
@testable import SetLightCore

@Suite struct FinishTests {
    static let data = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardizedFileURL
    let c = Catalog.load(dataDir: data)

    private func twoRooms() -> Room {
        var r = Room(width: 6, depth: 4, height: 2.8, hasCeiling: true)
        r.walls = SetBuild.rectangle([-3, -2], [3, 2]) + [Wall(a: [0, -2], b: [0, 2])]
        return r
    }

    @Test func tableIsSound() throws {
        #expect(c.materials.count >= 25 && Set(c.materials.map(\.id)).count == c.materials.count)
        #expect(!c.issues.contains { $0.file == "materials.json" })
        var folders = Set<String>()
        for m in c.materials {
            #expect(!m.use.isEmpty && Set(m.use).isSubset(of: ["wall", "floor", "ceiling"]) && ["DATASHEET", "ASSUMED"].contains(m.basis))
            #expect((m.basis == "DATASHEET") == (m.sourceUrl != nil), "\(m.id)")
            #expect(abs(Finish.luminance(Finish(m.id).colour) - m.reflectance) < 0.01, "\(m.id): the colour gives the reflectance")
            guard let folder = m.folder else { continue }
            folders.insert(folder)
            // the mean is that of the picture's own numbers
            let picture = try #require(m.picture)
            let image = try #require(CGImageSourceCreateWithURL(picture as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            let grey = image.colorSpace!.model == .monochrome, n = grey ? 1 : 4
            var px = [UInt8](repeating: 0, count: image.width * image.height * n)
            CGContext(data: &px, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * n, space: image.colorSpace!,
                      bitmapInfo: grey ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let linear = (0..<256).map { b -> Double in let v = Double(b) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            for k in 0..<3 {
                var sum = 0.0
                for i in stride(from: grey ? 0 : k, to: px.count, by: n) { sum += linear[Int(px[i])] }
                #expect(abs(sum / Double(image.width * image.height) - m.mean[k]) < 0.003, "\(m.id) channel \(k)")
            }
            #expect(m.tileM != nil && FileManager.default.fileExists(atPath: m.directory!.appending(path: "nor_gl.jpg").path))
        }
        // every downloaded set is offered
        #expect(folders == Set(try FileManager.default.contentsOfDirectory(atPath: Self.data.appending(path: "textures").path).filter { !$0.hasPrefix(".") }))
    }

    /// The bounce, the picture and the stated reflectance are one number.
    @Test func oneNumber() throws {
        var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
        s.room.hasCeiling = true
        for (f, place) in [(Finish("brick-red"), Room.Place.allWalls), (Finish("brick-painted", tint: [0.1, 0.4, 0.3], reflectance: 0.4), .floor(nil)), (Finish("ceiling-tile"), .ceiling)] {
            #expect(s.room.setFinish(f, at: place) && s.room.finish(at: place) == f)
        }
        let items = SceneMeshes.build(static: s, c).filter(\.isShell), surfaces = SceneMeshes.roomSurfaces(s.room)
        #expect(items.count == 6 && surfaces.map(\.part) == [0, 1, 2, 3, 4, -1])
        for (item, surface) in zip(items, surfaces) {
            let f = try #require(surface.finish)
            let m = try #require(c.materials.first { $0.id == f.material })
            guard case .diffuse(let albedo) = item.material else { Issue.record("not diffuse"); continue }
            #expect(item.maps?.albedo == m.picture && item.mesh.uvs.count == item.mesh.positions.count)
            let shown = SIMD3<Double>(albedo) * SIMD3(m.mean[0], m.mean[1], m.mean[2])
            #expect(abs(Finish.luminance(shown) - (f.reflectance ?? m.reflectance)) < 1e-3)
            #expect(abs(Double(surface.rho) - (f.reflectance ?? m.reflectance)) < 1e-3)
        }
        // metres: a wall 6 m long holds 6 pictures of 1 m
        let u = items[3].mesh.uvs.map(\.x), v = items[3].mesh.uvs.map(\.y)
        #expect(abs(u.max()! - u.min()! - 6) < 1e-3 && abs(v.max()! - v.min()! - 3) < 1e-3 && v.max() == 0)
        #expect(Radiosity.patches(room: s.room).map(\.center) == Radiosity.patches(room: Room(hasCeiling: true)).map(\.center))
    }

    @Test func sidesAndAreas() throws {
        let bare = twoRooms()
        var r = bare
        #expect(r.hasTwoSides(wall: 4) && !r.hasTwoSides(wall: 0))
        #expect(r.setFinish(Finish("brick-red"), at: .wall(4, left: true)) && r.setFinish(Finish("parquet"), at: .floor([-1, 0])))
        #expect(r.finish(wall: 4, left: false) == nil && r.walls?[4].rightFinish == nil)
        #expect(r.finish(at: .floor([-2.5, 1])) == Finish("parquet") && r.finish(at: .floor([1, 0])) == nil)
        #expect(r.setFinish(Finish("marble"), at: .floor([-2, 1])) && r.floorFinishes?.count == 1)
        // the two floors and the two sides are separate surfaces of the same part
        let parts = SceneMeshes.roomSurfaces(r)
        #expect(parts.filter { $0.part == 0 }.count == 2 && parts.filter { $0.part == 5 }.count == 2)
        // seen from +x, the wall's right or left as it lies
        let ray = Ray(origin: [2.5, 1.5, 0.5], direction: [-1, 0, 0])
        guard case .wall(4, let left) = try #require(SetBuild.place(under: ray, r, reach: 0)) else { Issue.record("missed the partition"); return }
        #expect(left == (simd_dot(SIMD2(1, 0), SIMD2(-r.wallList[4].direction.y, r.wallList[4].direction.x)) > 0))
        #expect(SetBuild.place(under: Ray(origin: [1, 1, 0], direction: [0, 1, 0]), r, reach: 0) == .ceiling)
        #expect(SetBuild.place(under: Ray(origin: [1, 1, 0], direction: [0, -1, 0]), r, reach: 0) == .floor([1, 0]))
        // all walls: nothing keeps its own
        #expect(r.setFinish(Finish("stucco"), at: .allWalls) && r.finish(wall: 4, left: true) == Finish("stucco"))
        #expect(r.bare == bare)
        // both sides of an outer wall, whichever way it was drawn
        #expect(r.setFinish(Finish("plywood"), at: .wall(0, left: false)) && r.walls?[0].leftFinish == Finish("plywood"))
    }

    @Test func savesAndSurvivesNonsense() throws {
        var s = SceneFile.defaultScene(c)
        let plain = String(decoding: try SceneFile.encode(s), as: UTF8.self)
        #expect(!plain.contains("inish"))
        #expect(s.room.setFinish(Finish("wood-dark"), at: .wall(2, left: true)) && s.room.setFinish(Finish("paint-sage", tint: [0.2, 0.3, 0.2]), at: .floor(nil)))
        #expect(try SceneFile.decode(SceneFile.encode(s)).room == s.room)
        s.room.wallFinish = Finish("from a later version", tint: [9, -1, 0.5], reflectance: 40)
        s.room.floorFinishes = [FloorFinish(at: [1], finish: Finish("parquet"))]
        let back = try SceneFile.decode(SceneFile.encode(s)).room
        #expect(back.wallFinish == Finish("from a later version", tint: [1, 0, 0.5], reflectance: 0.9) && back.floorFinishes?.isEmpty == true)
        #expect(SceneMeshes.build(static: s, c).contains { $0.isShell && $0.maps == nil })
    }
}
