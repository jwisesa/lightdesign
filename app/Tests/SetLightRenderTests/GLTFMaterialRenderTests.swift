import CoreGraphics
import Foundation
import ImageIO
import Metal
import SetLightCore
import Testing
import simd
@testable import SetLightRender

// Synthetic glTF quads through the real import and draw path: alpha MASK and a tangent-space normal map.
// Pictures go to $GLTF2_OUT, else app/renders/.

private let outDir = ProcessInfo.processInfo.environment["GLTF2_OUT"].map { URL(fileURLWithPath: $0) }
    ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("renders")
private let sensor = SensorMode(name: "test", widthMm: 36, heightMm: 20.25)
private let W = 640, H = 360

private func png(_ side: Int, _ paint: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) throws -> Data {
    var px = [UInt8](repeating: 0, count: side * side * 4)
    for y in 0..<side { for x in 0..<side {
        let c = paint(x, y), i = (y * side + x) * 4
        let a = Int(c.3)   // premultiplied
        (px[i], px[i + 1], px[i + 2], px[i + 3]) = (UInt8(Int(c.0) * a / 255), UInt8(Int(c.1) * a / 255), UInt8(Int(c.2) * a / 255), c.3)
    } }
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let image = try px.withUnsafeMutableBytes { raw -> CGImage in
        let ctx = try #require(CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(ctx.makeImage())
    }
    let out = NSMutableData()
    let d = try #require(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(d, image, nil)
    #expect(CGImageDestinationFinalize(d))
    return out as Data
}

/// A 1.2 m square standing on the floor, facing +z, UV 0...1, with the material JSON and one image per entry of `images`
/// (texture i = image i).
private func quadModel(_ material: String, images: [Data]) -> Data {
    var bin = Data()
    func add<T>(_ v: [T]) { v.withUnsafeBufferPointer { bin.append(Data(buffer: $0)) } }
    add([Float](arrayLiteral: -0.6, 0, 0, 0.6, 0, 0, 0.6, 1.2, 0, -0.6, 1.2, 0))
    add([Float](arrayLiteral: 0, 0, 1, 0, 1, 1, 0, 1))
    add([Float](arrayLiteral: 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1))
    add([UInt16](arrayLiteral: 0, 1, 2, 0, 2, 3))
    var views = ["{\"buffer\":0,\"byteLength\":48}", "{\"buffer\":0,\"byteOffset\":48,\"byteLength\":32}",
                 "{\"buffer\":0,\"byteOffset\":80,\"byteLength\":48}", "{\"buffer\":0,\"byteOffset\":128,\"byteLength\":12}"]
    var imageJSON: [String] = []
    for (i, data) in images.enumerated() {
        while bin.count % 4 != 0 { bin.append(0) }
        views.append("{\"buffer\":0,\"byteOffset\":\(bin.count),\"byteLength\":\(data.count)}")
        imageJSON.append("{\"bufferView\":\(4 + i),\"mimeType\":\"image/png\"}")
        bin += data
    }
    while bin.count % 4 != 0 { bin.append(0) }
    let textures = images.indices.map { "{\"source\":\($0)}" }.joined(separator: ",")
    var json = Data("""
    {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],
    "meshes":[{"primitives":[{"attributes":{"POSITION":0,"TEXCOORD_0":1,"NORMAL":2},"indices":3,"material":0}]}],
    "materials":[\(material)],"textures":[\(textures)],"images":[\(imageJSON.joined(separator: ","))],
    "accessors":[{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3"},{"bufferView":1,"componentType":5126,"count":4,"type":"VEC2"},
                 {"bufferView":2,"componentType":5126,"count":4,"type":"VEC3"},{"bufferView":3,"componentType":5123,"count":6,"type":"SCALAR"}],
    "bufferViews":[\(views.joined(separator: ","))],"buffers":[{"byteLength":\(bin.count)}]}
    """.utf8)
    while json.count % 4 != 0 { json.append(0x20) }
    var out = Data()
    func word(_ v: Int) { withUnsafeBytes(of: UInt32(v)) { out.append(contentsOf: $0) } }
    word(0x4654_6C67); word(2); word(28 + json.count + bin.count)
    word(json.count); word(0x4E4F_534A); out.append(json)
    word(bin.count); word(0x004E_4942); out.append(bin)
    return out
}

@MainActor private func shot(_ r: Renderer, _ file: URL, light: SIMD3<Float>, name: String, wall: Bool) throws -> [SIMD4<Float>] {
    let c = Catalog()
    var items = SceneMeshes.build(prop: PropInstance(asset: ImportedModel.prefix + file.path, position: .zero), c)
    #expect(!items.isEmpty && items.allSatisfy { $0.image != nil })
    if wall {   // a plain wall 0.4 m behind: the cut-out shadow falls on it
        let n = SIMD3<Float>(0, 0, 1)
        items.append(DrawItem(mesh: Mesh(positions: [[-1.5, 0, -0.4], [1.5, 0, -0.4], [1.5, 2.4, -0.4], [-1.5, 2.4, -0.4]], normals: [n, n, n, n],
                                         indices: [0, 1, 2, 0, 2, 3]),
                              transform: matrix_identity_float4x4, material: .diffuse(albedo: SIMD3(repeating: 0.5)),
                              views: [.monitor, .thirdEye], castsShadow: true))
    }
    let cam = CameraRig(bodyId: "cam", sensorMode: "test", lensId: "", focalMm: 35, position: [0, 0.6, 2.6], pitchDeg: 0,
                        focusM: 2.6, tStop: 4, shutterAngleDeg: 180, fps: 25, iso: 800)
    let m = ViewMath.camera(cam, sensor: sensor, aspect: Double(W) / Double(H))
    let aim = SIMD3<Float>(0, 0.6, 0)
    let lamp = RenderLight(id: UUID(), kind: .spot, position: light, direction: simd_normalize(aim - light), candela: 4000, beamDeg: 70,
                           rgb: [1, 1, 1], panelSizeM: .zero, castsShadows: true)
    let input = FrameInput(items: items, lights: [lamp], view: m.view, proj: m.proj, kind: .monitor,
                           exposure: Float(Exposure.scale(tStop: cam.tStop, shutterS: Exposure.shutterSeconds(angleDeg: 180, fps: 25), iso: cam.iso)),
                           cocInfinityPx: 0, focusM: Float(cam.focusM))
    let rect = (x: 0, y: 0, w: W, h: H)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    try ImageExport.writePNG(r.image(input, rect: rect, width: W, height: H), to: outDir.appendingPathComponent("\(name).png"))
    return try r.linear(input, rect: rect, width: W, height: H)
}

private func write(_ data: Data) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "gltf2r-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appending(path: "q.glb")
    try data.write(to: url)
    return url
}

@Suite(.serialized) @MainActor struct GLTFMaterialRenderTests {
    private func luma(_ p: [SIMD4<Float>]) -> [Float] { p.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z } }

    /// Foliage-like leaf discs on transparent: MASK cuts holes in the surface and its shadow; OPAQUE does not.
    @Test func alphaMaskCutsHolesAndShadow() throws {
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        let leaves = try png(256) { x, y in
            let dx = Double(x % 64) - 32, dy = Double(y % 64) - 32
            return dx * dx + dy * dy < 22 * 22 ? (60, 170, 50, 255) : (0, 0, 0, 0)
        }
        let masked = try write(quadModel("{\"alphaMode\":\"MASK\",\"alphaCutoff\":0.5,\"doubleSided\":true,\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}", images: [leaves]))
        let opaque = try write(quadModel("{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}", images: [leaves]))
        let a = luma(try shot(r, masked, light: [1.6, 1.8, 2.2], name: "gltf_alpha_mask", wall: true))
        let b = luma(try shot(r, opaque, light: [1.6, 1.8, 2.2], name: "gltf_alpha_opaque", wall: true))
        // the quad covers the middle of the frame: in the masked picture the wall shows between the discs
        var brighter = 0, total = 0
        for y in (H / 2 - 60)..<(H / 2 + 60) { for x in (W / 2 - 60)..<(W / 2 + 60) { total += 1; if a[y * W + x] > b[y * W + x] * 1.5 { brighter += 1 } } }
        print("alpha mask: \(brighter) of \(total) centre pixels see through to the wall")
        #expect(brighter > total / 8)
    }

    /// Vertical ridges in the normal map, light at a grazing angle from the side: stripes appear.
    @Test func normalMapShadesTheSurface() throws {
        let r = try Renderer(device: try #require(MTLCreateSystemDefaultDevice()))
        let base = try png(64) { _, _ in (200, 200, 200, 255) }
        let normals = try png(256) { x, _ in
            // height = 0.05 sin(2 pi 8 u): n = (-dh/du * k, 0, 1) normalised
            let slope = -0.05 * 2 * Double.pi * 8 * cos(2 * Double.pi * 8 * Double(x) / 256) * 0.5
            let l = (slope * slope + 1).squareRoot()
            return (UInt8((slope / l * 0.5 + 0.5) * 255), 128, UInt8((1 / l * 0.5 + 0.5) * 255), 255)
        }
        let flat = try write(quadModel("{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}", images: [base]))
        let bumpy = try write(quadModel("{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}},\"normalTexture\":{\"index\":1}}", images: [base, normals]))
        let f = luma(try shot(r, flat, light: [2.6, 0.7, 0.9], name: "gltf_normal_flat", wall: false))
        let n = luma(try shot(r, bumpy, light: [2.6, 0.7, 0.9], name: "gltf_normal_map", wall: false))
        func spread(_ v: [Float]) -> Float {
            var row = [Float]()
            for x in (W / 2 - 120)..<(W / 2 + 120) { row.append(v[(H / 2) * W + x]) }
            let mean = row.reduce(0, +) / Float(row.count)
            return (row.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(row.count)).squareRoot() / max(mean, 1e-6)
        }
        print("normal map: relative luminance spread flat \(spread(f)), mapped \(spread(n))")
        #expect(spread(n) > spread(f) * 3 + 0.05)
    }
}
