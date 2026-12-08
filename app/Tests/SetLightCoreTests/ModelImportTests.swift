import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd
@testable import SetLightCore

private func folder() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "import-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// One triangle, 200 x 100 units, on a node moved 10 units along x.
private func triangle(accessorCount: Int = 3, index: UInt16 = 2, children: String = "[]", uri: String? = nil, x: Float = 200) -> (json: String, bin: Data) {
    var bin = Data()
    for v: Float in [0, 0, 0, x, 0, 0, 0, 100, 0] { withUnsafeBytes(of: v) { bin.append(contentsOf: $0) } }
    for i: UInt16 in [0, 1, index, 0] { withUnsafeBytes(of: i) { bin.append(contentsOf: $0) } }
    let source = uri.map { "\"uri\":\"\($0)\"," } ?? ""
    return ("""
    {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"translation":[10,0,0],"children":\(children)}],
    "meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1,"material":0}]}],
    "materials":[{"pbrMetallicRoughness":{"baseColorFactor":[0.5,0.2,0.1,1]}}],
    "accessors":[{"bufferView":0,"componentType":5126,"count":\(accessorCount),"type":"VEC3"},{"bufferView":1,"componentType":5123,"count":3,"type":"SCALAR"}],
    "bufferViews":[{"buffer":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":8}],
    "buffers":[{\(source)"byteLength":44}]}
    """, bin)
}

private func glb(_ t: (json: String, bin: Data)) -> Data {
    var json = Data(t.json.utf8)
    while json.count % 4 != 0 { json.append(0x20) }
    var out = Data()
    func word(_ v: Int) { withUnsafeBytes(of: UInt32(v)) { out.append(contentsOf: $0) } }
    word(0x4654_6C67); word(2); word(28 + json.count + t.bin.count)
    word(json.count); word(0x4E4F_534A); out.append(json)
    word(t.bin.count); word(0x004E_4942); out.append(t.bin)
    return out
}

@Test func importsGLBGLTFAndOBJ() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let t = triangle()
    try glb(t).write(to: dir.appending(path: "a.glb"))
    try Data(triangle(uri: "a.bin").json.utf8).write(to: dir.appending(path: "b.gltf"))
    try t.bin.write(to: dir.appending(path: "a.bin"))
    try Data(triangle(uri: "data:application/octet-stream;base64,\(t.bin.base64EncodedString())").json.utf8).write(to: dir.appending(path: "c.gltf"))
    try Data("newmtl red\nKd 0.5 0.2 0.1\n".utf8).write(to: dir.appending(path: "m.mtl"))
    try Data("mtllib m.mtl\nv 10 0 0\nv 210 0 0\nv 10 100 0\nusemtl red\nf 1 2 3\n".utf8).write(to: dir.appending(path: "d.obj"))
    for name in ["a.glb", "b.gltf", "c.gltf", "d.obj"] {
        let m = try ImportedModel.load(dir.appending(path: name))
        #expect(m.triangles == 1, "\(name)")
        #expect(simd_distance(m.size, SIMD3(200, 100, 0)) < 1e-3, "\(name)")
        #expect(simd_distance(m.parts[0].albedo, SIMD3(0.5, 0.2, 0.1)) < 1e-3, "\(name)")
        // footprint centred, standing on the floor, unit normals
        #expect(abs(m.parts[0].mesh.positions.map(\.x).min()! + 100) < 1e-3, "\(name)")
        #expect(m.parts[0].mesh.positions.map(\.y).min() == 0, "\(name)")
        #expect(m.parts[0].mesh.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-5 }, "\(name)")
    }
    // USD text, Z-up: stood up, so 100 units of z become height
    try Data("""
    #usda 1.0
    ( upAxis = "Z" )
    def Mesh "t" {
        int[] faceVertexCounts = [3]
        int[] faceVertexIndices = [0, 1, 2]
        point3f[] points = [(0, 0, 0), (200, 0, 0), (0, 0, 100)]
    }
    """.utf8).write(to: dir.appending(path: "e.usda"))
    let usd = try ImportedModel.load(dir.appending(path: "e.usda"))
    #expect(usd.triangles == 1 && simd_distance(usd.size, SIMD3(200, 100, 0)) < 1e-3)
    #expect(usd.parts[0].albedo == ImportedModel.grey)
    #expect(ImportedModel.guessScale(SIMD3(2, 1, 1)) == 1)
    #expect(ImportedModel.guessScale(SIMD3(200, 100, 0)) == 0.01)
    #expect(ImportedModel.guessScale(SIMD3(4500, 100, 0)) == 0.001)
}

@Test func badFilesThrowAndNeverCrash() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    var cases: [(String, Data)] = [
        ("count.glb", glb(triangle(accessorCount: 1_000_000))), ("neg.glb", glb(triangle(accessorCount: -1))),
        ("index.glb", glb(triangle(index: 60000))), ("cycle.glb", glb(triangle(children: "[0]"))),
        ("node.glb", glb(triangle(children: "[7]"))), ("escape.gltf", Data(triangle(uri: "../../etc/hosts").json.utf8)),
        ("empty.glb", Data()), ("empty.obj", Data()), ("junk.gltf", Data("{".utf8)), ("faces.obj", Data("v 0 0 0\nf 1 2 99999999\n".utf8)),
        ("junk.usdz", Data(repeating: 7, count: 4000)), ("model.fbx", Data("x".utf8)), ("nan.glb", glb(triangle(x: .nan))),
    ]
    let good = glb(triangle())
    for n in stride(from: 4, to: good.count, by: 7) { cases.append(("cut\(n).glb", good.prefix(n))) }
    for (name, data) in cases {
        let url = dir.appending(path: name)
        try data.write(to: url)
        #expect(throws: (any Error).self, "\(name)") { try ImportedModel.load(url) }
    }
    let huge = dir.appending(path: "huge.obj")
    FileManager.default.createFile(atPath: huge.path, contents: nil)
    let handle = try FileHandle(forWritingTo: huge)
    try handle.truncate(atOffset: UInt64(ImportedModel.maxBytes + 1))   // sparse
    try handle.close()
    #expect(throws: (any Error).self) { try ImportedModel.load(huge) }
    #expect(throws: (any Error).self) { try ImportedModel.load(dir) }
}

@Test func importedModelIsAProp() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "My Set.glb")
    try glb(triangle()).write(to: url)
    let c = Catalog()
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    let id = try s.importModel(url, at: SIMD3(0.5, 3, 0.25), c)
    let p = try #require(s.prop(id))
    #expect(p.scale == 0.01 && p.position == SIMD3(0.5, 0, 0.25))
    #expect(c.propName(p.asset) == "My Set")
    #expect(simd_distance(c.propSize(p), SIMD3(2, 1, 0.01)) < 1e-6)
    let item = try #require(SceneMeshes.build(prop: p, c).first)
    #expect(item.castsShadow)
    let world = item.mesh.positions.map { item.transform * SIMD4($0, 1) }
    #expect(abs(world.map(\.x).max()! - 1.5) < 1e-5 && abs(world.map(\.y).max()! - 1) < 1e-5)

    // scale gizmo: pulling up by half the height scales by 1.5
    func level(_ y: Double) -> Ray { Ray(origin: SIMD3(0.5, y, 5), direction: SIMD3(0, 0, -1)) }
    let bigger = Gizmo.drag(.scale(1), .prop(id), from: level(1), to: level(1.5), start: s, snap: false, catalog: c)
    #expect(abs(bigger.prop(id)!.scale! - 0.015) < 1e-9)
    let duplicated = s.duplicateProp(id)
    let copy = try #require(duplicated)
    #expect(s.prop(copy)?.scale == 0.01 && s.prop(copy)?.asset == p.asset)
    s.deleteProp(copy)
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    var broken = s
    broken.props![0].scale = -4
    #expect(try SceneFile.decode(SceneFile.encode(broken)).prop(id)?.scale == nil)

    // the file goes away: the scene still loads and draws a 0.5 m box
    try FileManager.default.removeItem(at: url)
    let loaded = try SceneFile.decode(SceneFile.encode(s))
    #expect(c.propSize(loaded.props![0]) == SIMD3(repeating: 0.5))
    #expect(SceneMeshes.build(prop: loaded.props![0], c).count == 1)
}

/// A w x h PNG, left half red, right half green.
private func png(_ w: Int, _ h: Int) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
    c.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
    let out = NSMutableData()
    let d = try #require(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(d, try #require(c.makeImage()), nil)
    #expect(CGImageDestinationFinalize(d))
    return out as Data
}

/// The triangle with TEXCOORD_0 and a textured material.
private func textured(image: String, index: Int = 0) -> Data {
    var t = triangle()
    for v: Float in [0, 0, 1, 0, 0, 1] { withUnsafeBytes(of: v) { t.bin.append(contentsOf: $0) } }
    t.json = t.json
        .replacingOccurrences(of: "\"POSITION\":0", with: "\"POSITION\":0,\"TEXCOORD_0\":2")
        .replacingOccurrences(of: "[0.5,0.2,0.1,1]", with: "[0.5,0.5,0.5,1],\"baseColorTexture\":{\"index\":\(index)}")
        .replacingOccurrences(of: "\"type\":\"SCALAR\"}]", with: "\"type\":\"SCALAR\"},{\"bufferView\":2,\"componentType\":5126,\"count\":3,\"type\":\"VEC2\"}],\"textures\":[{\"source\":0}],\"images\":[\(image)]")
        .replacingOccurrences(of: "\"byteLength\":8}]", with: "\"byteLength\":8},{\"buffer\":0,\"byteOffset\":44,\"byteLength\":24}]")
        .replacingOccurrences(of: "\"byteLength\":44}]", with: "\"byteLength\":68}]")
    return glb(t)
}

@Test func importsBaseColourTexturesWithinLimits() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let image = try png(8192, 2048)
    try image.write(to: dir.appending(path: "wood.png"))
    func load(_ name: String, _ data: Data) throws -> ImportedModel {
        try data.write(to: dir.appending(path: name))
        return try ImportedModel.load(dir.appending(path: name))
    }
    for source in ["{\"uri\":\"wood.png\"}", "{\"uri\":\"data:image/png;base64,\(image.base64EncodedString())\"}"] {
        let part = try load("a.glb", textured(image: source)).parts[0]
        let t = try #require(part.texture)
        #expect(t.image.width == 4096 && t.image.height == 1024)
        #expect(part.mesh.uvs.count == part.mesh.positions.count && part.albedo == SIMD3(repeating: 0.5))
    }
    // unusable textures: the model still loads, plain grey
    try Data(repeating: 9, count: 100).write(to: dir.appending(path: "junk.png"))
    for (source, index) in [("{\"uri\":\"junk.png\"}", 0), ("{\"uri\":\"missing.png\"}", 0), ("{\"uri\":\"../wood.png\"}", 0),
                            ("{\"uri\":\"/etc/hosts\"}", 0), ("{\"bufferView\":99}", 0), ("{\"bufferView\":0}", 0),
                            ("{}", 0), ("{\"uri\":\"wood.png\"}", 7), ("{\"uri\":\"wood.png\"}", -1)] {
        let part = try load("b.glb", textured(image: source, index: index)).parts[0]
        #expect(part.texture == nil && part.albedo == ImportedModel.grey, "\(source) \(index)")
    }
    #expect(ImportedModel.decode(image.prefix(20)) == nil)
    #expect(ImportedModel.decode(try png(17_000, 1)) == nil)   // over the side limit

    try Data("newmtl w\nKd 0.5 0.5 0.5\nmap_Kd -s 1 1 1 wood.png\nnewmtl bad\nKd 0.2 0.3 0.4\nmap_Kd ../wood.png\n".utf8).write(to: dir.appending(path: "m.mtl"))
    let obj = "mtllib m.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nusemtl w\nf 1/1 2/2 3/3\nusemtl bad\nf 1/1 3/3 2/2\n"
    let m = try load("c.obj", Data(obj.utf8))
    let wood = try #require(m.parts.first { $0.texture != nil })
    #expect(wood.albedo == SIMD3(repeating: 0.5))
    // vt (0,0) is the image's bottom-left: v = 1 from the top
    let corner = try #require(wood.mesh.positions.firstIndex { $0.x < 0 && $0.y == 0 })
    #expect(wood.mesh.uvs[corner] == SIMD2(0, 1))
    #expect(m.parts.contains { $0.texture == nil && simd_distance($0.albedo, SIMD3(0.2, 0.3, 0.4)) < 1e-3 })
}
