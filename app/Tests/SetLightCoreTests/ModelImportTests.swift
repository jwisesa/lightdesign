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
private func triangle(accessorCount: Int = 3, index: UInt16 = 2, children: String = "[]", uri: String? = nil, x: Float = 200, unit: Float = 1) -> (json: String, bin: Data) {
    var bin = Data()
    for v: Float in [0, 0, 0, x, 0, 0, 0, 100, 0].map({ $0 * unit }) { withUnsafeBytes(of: v) { bin.append(contentsOf: $0) } }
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
    try glb(triangle(unit: 0.01)).write(to: url)   // native metres: 2 x 1 m
    let c = Catalog()
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    let id = try s.importModel(url, at: SIMD3(0.5, 3, 0.25), c)
    let p = try #require(s.prop(id))
    #expect(p.scale == 1 && p.position == SIMD3(0.5, 0, 0.25))
    #expect(c.propName(p.asset) == "My Set")
    #expect(simd_distance(c.propSize(p), SIMD3(2, 1, 0.01)) < 1e-6)
    let item = try #require(SceneMeshes.build(prop: p, c).first)
    #expect(item.castsShadow)
    let world = item.mesh.positions.map { item.transform * SIMD4($0, 1) }
    #expect(abs(world.map(\.x).max()! - 1.5) < 1e-5 && abs(world.map(\.y).max()! - 1) < 1e-5)

    // scale gizmo: pulling up by half the height scales by 1.5
    func level(_ y: Double) -> Ray { Ray(origin: SIMD3(0.5, y, 5), direction: SIMD3(0, 0, -1)) }
    let bigger = Gizmo.drag(.scale(1), .prop(id), from: level(1), to: level(1.5), start: s, snap: false, catalog: c)
    #expect(abs(bigger.prop(id)!.scale! - 1.5) < 1e-9)
    let duplicated = s.duplicateProp(id)
    let copy = try #require(duplicated)
    #expect(s.prop(copy)?.scale == 1 && s.prop(copy)?.asset == p.asset)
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

// MARK: glTF details: sparse accessors, strips and fans, hierarchy, materials

private func floats(_ v: [Float]) -> Data { var d = Data(); for x in v { withUnsafeBytes(of: x) { d.append(contentsOf: $0) } }; return d }
private func u16(_ v: [UInt16]) -> Data { var d = Data(); for x in v { withUnsafeBytes(of: x) { d.append(contentsOf: $0) } }; return d }

@Test func gltfSparseStripFanHierarchyAndMaterials() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    func load(_ name: String, _ t: (json: String, bin: Data)) throws -> ImportedModel {
        try glb(t).write(to: dir.appending(path: name))
        return try ImportedModel.load(dir.appending(path: name))
    }
    // Sparse: no buffer view (all zero), then vertices 1 and 2 are set. Triangle (0,0,0) (4,0,0) (0,2,0).
    var bin = floats([4, 0, 0, 0, 2, 0])
    let idxAt = bin.count
    bin += u16([1, 2])
    let sparse: (json: String, bin: Data) = ("""
    {"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],
    "meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],
    "accessors":[{"componentType":5126,"count":3,"type":"VEC3","sparse":{"count":2,"indices":{"bufferView":1,"componentType":5123},"values":{"bufferView":0}}}],
    "bufferViews":[{"buffer":0,"byteLength":24},{"buffer":0,"byteOffset":\(idxAt),"byteLength":4}],"buffers":[{"byteLength":\(bin.count)}]}
    """, bin)
    let m = try load("sparse.glb", sparse)
    #expect(m.triangles == 1 && simd_distance(m.size, SIMD3(4, 2, 0)) < 1e-6)
    // sparse index past the accessor, and a sparse region outside its buffer
    #expect(throws: (any Error).self) { try load("s2.glb", (sparse.json.replacingOccurrences(of: "\"count\":3,\"type\"", with: "\"count\":2,\"type\""), bin)) }
    #expect(throws: (any Error).self) { try load("s3.glb", (sparse.json.replacingOccurrences(of: "\"byteLength\":4}", with: "\"byteLength\":400}"), bin)) }

    // One strip of 4 vertices = 2 triangles, one fan of 4 = 2 triangles; a second material and a node chain
    // (parent scale 2 and a 90 degree turn about z with a non unit quaternion, child 1 m up).
    let v: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0]
    let two = floats(v) + u16([0, 1, 2, 3])
    func tree(mode: Int) -> (json: String, bin: Data) {
        ("""
        {"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],
        "nodes":[{"children":[1],"scale":[2,2,2],"rotation":[0,0,0.7071068,0.7071068]},{"mesh":0,"translation":[0,1,0]}],
        "meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1,"mode":\(mode),"material":0}]}],
        "materials":[{"extensions":{"KHR_materials_pbrSpecularGlossiness":{"diffuseFactor":[0.4,0.3,0.2,1]}}}],
        "accessors":[{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3"},{"bufferView":1,"componentType":5123,"count":4,"type":"SCALAR"}],
        "bufferViews":[{"buffer":0,"byteLength":48},{"buffer":0,"byteOffset":48,"byteLength":8}],"buffers":[{"byteLength":56}]}
        """, two)
    }
    for mode in [5, 6] {
        let t = try load("m\(mode).glb", tree(mode: mode))
        #expect(t.triangles == 2, "mode \(mode)")
        // unit square scaled 2 and turned 90 degrees about z: still 2 x 2, and the 0.4 0.3 0.2 diffuse colour is read
        #expect(simd_distance(t.size, SIMD3(2, 2, 0)) < 1e-4, "mode \(mode)")
        #expect(simd_distance(t.parts[0].albedo, SIMD3(0.4, 0.3, 0.2)) < 1e-4)
    }
    // lowest point stays at y = 0 whatever the parent did; a zero quaternion and a bad material index are damaged files
    #expect(throws: (any Error).self) { try load("q.glb", (tree(mode: 4).json.replacingOccurrences(of: "[0,0,0.7071068,0.7071068]", with: "[0,0,0,0]"), two)) }
    #expect(throws: (any Error).self) { try load("mat.glb", (tree(mode: 4).json.replacingOccurrences(of: "\"material\":0", with: "\"material\":5"), two)) }
    // a strip or fan with too few indices is not a model
    #expect(throws: (any Error).self) { try load("short.glb", (tree(mode: 5).json.replacingOccurrences(of: "\"count\":4,\"type\":\"SCALAR\"", with: "\"count\":2,\"type\":\"SCALAR\""), two)) }
}

@Test func meshesAndMaterialsStayApart() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    // two meshes on two nodes, two materials, 1 m apart, shared buffer
    let bin = floats([0, 0, 0, 1, 0, 0, 0, 1, 0])
    let json = """
    {"asset":{"version":"2.0"},"scenes":[{"nodes":[0,1]}],
    "nodes":[{"mesh":0},{"mesh":1,"translation":[3,0,0]}],
    "meshes":[{"primitives":[{"attributes":{"POSITION":0},"material":0}]},{"primitives":[{"attributes":{"POSITION":0},"material":1}]}],
    "materials":[{"pbrMetallicRoughness":{"baseColorFactor":[0.8,0.1,0.1,1]}},{"pbrMetallicRoughness":{"baseColorFactor":[0.1,0.1,0.8,1]}}],
    "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],
    "bufferViews":[{"buffer":0,"byteLength":36}],"buffers":[{"byteLength":36}]}
    """
    try glb((json, bin)).write(to: dir.appending(path: "two.glb"))
    let m = try ImportedModel.load(dir.appending(path: "two.glb"))
    #expect(m.parts.count == 2 && m.triangles == 2 && simd_distance(m.size, SIMD3(4, 1, 0)) < 1e-6)
    #expect(Set(m.parts.map { $0.albedo.x > 0.5 }) == [true, false])
}

@Test func hostileFilesDoNotCrash() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    var cases: [(String, Data)] = [
        // only degenerate triangles, only NaN, infinities, a lone vertex, no faces
        ("flat.obj", Data("v 1 1 1\nv 1 1 1\nv 1 1 1\nf 1 2 3\n".utf8)),
        ("big.obj", Data("v 1e30 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8)),
        ("nofaces.obj", Data("v 0 0 0\nv 1 0 0\n".utf8)),
        ("zero.glb", glb(("{\"asset\":{\"version\":\"2.0\"},\"scenes\":[{\"nodes\":[]}]}", Data()))),
        ("noscene.gltf", Data("{\"asset\":{\"version\":\"2.0\"},\"meshes\":[{\"primitives\":[]}]}".utf8)),
        ("deep.gltf", Data("[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[".utf8)),
        ("stride.glb", glb((triangle().json.replacingOccurrences(of: "\"byteLength\":36}", with: "\"byteLength\":36,\"byteStride\":9999999999999}"), triangle().bin))),
        ("offset.glb", glb((triangle().json.replacingOccurrences(of: "\"byteLength\":36}", with: "\"byteLength\":36,\"byteOffset\":9223372036854775807}"), triangle().bin))),
        ("ctype.glb", glb((triangle().json.replacingOccurrences(of: "\"componentType\":5126", with: "\"componentType\":1"), triangle().bin))),
        ("mode.glb", glb((triangle().json.replacingOccurrences(of: "\"material\":0", with: "\"material\":0,\"mode\":99"), triangle().bin))),
    ]
    // header lies about every length
    var lie = glb(triangle())
    lie.replaceSubrange(12..<16, with: Data([0xFF, 0xFF, 0xFF, 0x7F]))
    cases.append(("lie.glb", lie))
    for (name, data) in cases {
        let url = dir.appending(path: name)
        try data.write(to: url)
        #expect(throws: (any Error).self, "\(name)") { try ImportedModel.load(url) }
    }
}

/// Model I/O accepts these OBJ lines (nan reads as a number or is dropped): either way no crash, and what loads is finite.
@Test func oddObjNumbersLoadFiniteOrThrow() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let cases = [
        "v nan 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n", "v inf 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n",
        "v 0 0 0\nv 1 0 0\nv 0 1 0\nf -1 -2 -3\nf 0 0 0\nf -9 -9 -9\n",
    ]
    for (i, text) in cases.enumerated() {
        let url = dir.appending(path: "o\(i).obj")
        try Data(text.utf8).write(to: url)
        if let m = try? ImportedModel.load(url) {
            #expect(m.parts.allSatisfy { $0.mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } }, "\(i)")
            #expect(m.size.x.isFinite && m.size.y.isFinite && m.size.z.isFinite, "\(i)")
        }
    }
}

@Test func userScaleOverridesTheGuess() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "a.glb")
    try glb(triangle()).write(to: url)   // 200 units wide, but glTF is metres: no guess
    let obj = dir.appending(path: "a.obj")
    try Data("newmtl red\nKd 0.5 0.2 0.1\n".utf8).write(to: dir.appending(path: "m.mtl"))
    try Data("mtllib m.mtl\nv 10 0 0\nv 210 0 0\nv 10 100 0\nusemtl red\nf 1 2 3\n".utf8).write(to: obj)
    let c = Catalog()
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    let a = try s.importModel(url, scale: 0.001, c)
    #expect(s.prop(a)?.scale == 0.001)
    let g = try s.importModel(url, c)
    #expect(s.prop(g)?.scale == 1)       // 200-unit GLB stays metres
    let o1 = try s.importModel(obj, c)
    #expect(s.prop(o1)?.scale == 0.01)   // OBJ still gets the guess
    let o2 = try s.importModel(obj, scale: 0.5, c)
    #expect(s.prop(o2)?.scale == 0.5)
    for bad in [0.0, -2, .nan, .infinity] {
        let b = try s.importModel(url, scale: bad, c)
        #expect(s.prop(b)?.scale == 1, "\(bad)")
        let o = try s.importModel(obj, scale: bad, c)
        #expect(s.prop(o)?.scale == 0.01, "obj \(bad)")
    }
}
