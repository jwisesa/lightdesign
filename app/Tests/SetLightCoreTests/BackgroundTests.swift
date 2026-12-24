import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Testing
import simd
@testable import SetLightCore

private let data = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("data")

private func png(_ grey: UInt8, width: Int = 8, height: Int = 4) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("grey-\(UUID().uuidString).png")
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let pixels = context.data!.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
    for i in 0..<(context.bytesPerRow * height) { pixels[i] = grey }
    let d = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(d, context.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(d))
    return url
}

@Test func uniformEnvironmentMatchesTheUniformSky() {
    let map = EnvironmentMap(pixels: [SIMD4<Float>](repeating: [1, 1, 1, 1], count: EnvironmentMap.width * EnvironmentMap.height))
    let fill = map.irradiance(rotationDeg: 30, lux: 10_000)
    #expect(abs(fill.lux([0, 1, 0]).y - 10_000) <= 100)
    for n in [SIMD3<Float>(1, 0, 0), [0, 0, -1]] { #expect(abs(fill.lux(n).y - 5_000) <= 50) }
}

/// ImageIO reads Radiance .hdr with values above 1 intact.
@Test func radianceFilesLoad() throws {
    var file = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 4 +X 8\n".utf8)
    for _ in 0..<32 { file.append(contentsOf: [128, 128, 128, 128 + 3]) }   // 0.5 * 2^3 = 4
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("four-\(UUID().uuidString).hdr")
    try file.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let map = try #require(EnvironmentMap.cached(url.path))
    let p = map.pixels[EnvironmentMap.width * 100 + 500]
    #expect(abs(p.x - 4) < 0.1 && abs(p.y - 4) < 0.1, "\(p)")
}

@Test func downloadedSkiesMatchTheirSource() throws {
    struct Source: Decodable { struct File: Decodable { var md5: String; var size: Int }; var license: String; var files: [String: File] }
    let dir = data.appending(path: "hdri")
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !name.hasPrefix(".") {
        let source = try JSONDecoder().decode(Source.self, from: Data(contentsOf: dir.appending(path: "\(name)/SOURCE.json")))
        #expect(source.license == "CC0-1.0")
        for (key, f) in source.files {
            let bytes = try Data(contentsOf: dir.appending(path: "\(name)/\(key)"))
            #expect(bytes.count == f.size && Insecure.MD5.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == f.md5)
            #expect(EnvironmentMap.cached(dir.appending(path: "\(name)/\(key)").path) != nil)
        }
    }
}

@Test func emissiveBackdropLightsTheSet() throws {
    let url = try png(255)
    defer { try? FileManager.default.removeItem(at: url) }
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    let added = s.addBackdrop(url)
    let id = try #require(added)
    #expect(s.prop(id)?.backdrop?.heightM == 2)   // 4 m wide, picture 2:1
    s.updateProp(id) { $0.backdrop?.widthM = 2; $0.backdrop?.heightM = 1; $0.backdrop?.nits = 500 }
    #expect(Photometry.renderLights(s, Catalog()).isEmpty)
    s.updateProp(id) { $0.backdrop?.lightsSet = true }
    let lights = Photometry.renderLights(s, Catalog())
    #expect(lights.count == 1 && abs(lights[0].candela - 1000) <= 1)
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    // exposure in stops: twice the light per stop, kept by save/load, absent from scenes that never set it
    #expect(!String(decoding: try SceneFile.encode(s), as: UTF8.self).contains("exposureStops"))
    var bright = s
    bright.updateProp(id) { $0.backdrop?.exposureStops = 1 }
    #expect(abs(Photometry.renderLights(bright, Catalog())[0].candela - 2000) <= 2)
    #expect(try SceneFile.decode(SceneFile.encode(bright)) == bright)
    bright.updateProp(id) { $0.backdrop?.exposureStops = 99 }
    #expect(try SceneFile.decode(SceneFile.encode(bright)).prop(id)?.backdrop?.exposureStops == 8)
    // outside the room it is not pulled back in, and it opens the windows
    s.room.windows = [Window(wall: 2, centerM: 0, sillM: 1, widthM: 1, heightM: 1)]
    #expect(!s.openWindows)
    let behind = -s.room.depth / 2 - 3
    s.updateProp(id) { $0.position.z = behind }
    let moved = s.prop(id)!
    #expect(s.openWindows && Catalog().clamped(moved, in: s.room) == moved.position)
    var wild = s
    wild.updateProp(id) { $0.backdrop?.widthM = 1e9 }
    wild.room.cycColor = [2, -1, 0.5]
    let back = try SceneFile.decode(SceneFile.encode(wild))
    #expect(back.prop(id)?.backdrop?.widthM == 100 && back.room.cycColor == [1, 0, 0.5])
}

@Test func viewOutsideCoversTheWindow() throws {
    let url = try png(200)
    defer { try? FileManager.default.removeItem(at: url) }
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.room = Room(width: 4, depth: 3.6, height: 2.6, hasCeiling: true)
    let w = Window(wall: 0, centerM: 0.2, sillM: 0.9, widthM: 1, heightM: 1.5)
    s.room.windows = [w]
    let added = s.viewOutside(w, image: url)
    let p = try #require(added.flatMap { s.prop($0) })
    let b = try #require(p.backdrop)
    #expect(p.position.x == -10 && p.position.z == 0.2 && p.yawDeg == 90 && b.nits == Photometry.skyLuminance)
    #expect(b.widthM >= 1 * 7.5 && b.heightM >= 1.5 * 7.5 && abs(b.bottomM + b.heightM / 2 - 1.65) < 1e-9)
}

@Test func cycPaintChangesCycWallsOnly() {
    var r = Room()
    r.cyc = [2]
    let plain = Radiosity.patches(room: r)
    r.cycColor = [0.10, 0.45, 0.12]
    let green = Radiosity.patches(room: r)
    let changed = zip(plain, green).filter { $0.rho != $1.rho }.map(\.1)
    #expect(!changed.isEmpty && changed.allSatisfy { $0.normal == SIMD3(0, 0, 1) && abs($0.rho - 0.3519) < 1e-3 })
}

/// White light on the set comes back in the colour of the wall it met.
@Test func aGreenWallSpillsGreen() throws {
    var r = Room()
    r.cyc = [2]
    r.cycColor = [0.10, 0.45, 0.12]
    let p = Radiosity.patches(room: r)
    let F = Radiosity.formFactors(p, h: Radiosity.patchSize(room: r), closed: r.hasCeiling)
    let light = Radiosity.solve(F: F, colour: p.map(\.colour), Ed: p.map { $0.normal == SIMD3(0, 0, 1) ? SIMD3(repeating: 1000) : .zero })
    let floor = try #require(p.indices.filter { p[$0].normal == SIMD3(0, 1, 0) }.min { p[$0].center.z < p[$1].center.z })
    let back = Radiosity.gather(p: p[floor].center, n: p[floor].normal, patches: p, M: light.M)
    #expect(back.y > 2 * back.x && back.y > 2 * back.z && back.x > 0)
}

/// The mesh both renderers draw: emitted nits for a translight, albedo for a print.
@Test func backdropExposureScalesTheDrawnPicture() throws {
    let url = try png(255)
    defer { try? FileManager.default.removeItem(at: url) }
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    let added = s.addBackdrop(url)
    let id = try #require(added)
    func level() throws -> Float {
        let prop = try #require(s.prop(id))
        let item = try #require(SceneMeshes.build(prop: prop, Catalog()).first)
        return switch item.material {
        case .diffuse(let a): a.x
        case .emissive(let nits, let rgb): nits * rgb.x
        case .overlay: 0
        }
    }
    let print = try level()
    s.updateProp(id) { $0.backdrop?.exposureStops = -1 }
    #expect(try abs(level() - print / 2) < 1e-4)
    s.updateProp(id) { $0.backdrop?.nits = 300 }
    #expect(try abs(level() - 150) < 0.01)
}
