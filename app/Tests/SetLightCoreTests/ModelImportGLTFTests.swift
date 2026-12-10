import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd
@testable import SetLightCore

// Synthetic glTF fixtures for alpha, normal maps, emissive, texture transform, quantization and refused compression.

private func bytes<T>(_ v: [T]) -> Data { v.withUnsafeBufferPointer { Data(buffer: $0) } }

private func glb(_ json: String, _ bin: Data) -> Data {
    var j = Data(json.utf8)
    while j.count % 4 != 0 { j.append(0x20) }
    var out = Data()
    func word(_ v: Int) { withUnsafeBytes(of: UInt32(v)) { out.append(contentsOf: $0) } }
    word(0x4654_6C67); word(2); word(28 + j.count + bin.count)
    word(j.count); word(0x4E4F_534A); out.append(j)
    word(bin.count); word(0x004E_4942); out.append(bin)
    return out
}

/// A 2 x 1 PNG: left texel opaque red, right texel fully transparent (straight alpha 0).
private func alphaPNG() throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let c = try #require(CGContext(data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    let out = NSMutableData()
    let d = try #require(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(d, try #require(c.makeImage()), nil)
    #expect(CGImageDestinationFinalize(d))
    return out as Data
}

/// RGBA of every texel, premultiplied.
private func texels(_ t: ModelTexture) throws -> [UInt8] {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    var px = [UInt8](repeating: 0, count: t.image.width * t.image.height * 4)
    let ok = px.withUnsafeMutableBytes { raw -> Bool in
        guard let c = CGContext(data: raw.baseAddress, width: t.image.width, height: t.image.height, bitsPerComponent: 8,
                                bytesPerRow: t.image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.draw(t.image, in: CGRect(x: 0, y: 0, width: t.image.width, height: t.image.height))
        return true
    }
    #expect(ok)
    return px
}

/// One triangle (200 x 100) with TEXCOORD_0 (0,0) (1,0) (0,1), one image, one texture. `material` is the material's JSON.
private func textured(_ material: String, top: String = "", png: Data) -> Data {
    var bin = bytes([Float](arrayLiteral: 0, 0, 0, 200, 0, 0, 0, 100, 0)) + bytes([UInt16](arrayLiteral: 0, 1, 2, 0)) + bytes([Float](arrayLiteral: 0, 0, 1, 0, 0, 1))
    let imageStart = bin.count
    bin += png
    while bin.count % 4 != 0 { bin.append(0) }
    return glb("""
    {"asset":{"version":"2.0"},\(top)"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],
    "meshes":[{"primitives":[{"attributes":{"POSITION":0,"TEXCOORD_0":2},"indices":1,"material":0}]}],
    "materials":[\(material)],
    "textures":[{"source":0},{"source":0}],"images":[{"bufferView":3,"mimeType":"image/png"}],
    "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},{"bufferView":1,"componentType":5123,"count":3,"type":"SCALAR"},
                 {"bufferView":2,"componentType":5126,"count":3,"type":"VEC2"}],
    "bufferViews":[{"buffer":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":8},{"buffer":0,"byteOffset":44,"byteLength":24},
                   {"buffer":0,"byteOffset":\(imageStart),"byteLength":\(png.count)}],
    "buffers":[{"byteLength":\(bin.count)}]}
    """, bin)
}

private func load(_ data: Data, _ name: String = "m.glb") throws -> ImportedModel {
    let dir = FileManager.default.temporaryDirectory.appending(path: "gltf2-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try data.write(to: dir.appending(path: name))
    return try ImportedModel.load(dir.appending(path: name))
}

private func message(_ data: Data) -> String {
    do { _ = try load(data); return "" } catch { return error.localizedDescription }
}

@Test func maskCutoffBakesCoverageAndBlendKeepsIt() throws {
    let png = try alphaPNG()
    let mask = try load(textured("""
    {"alphaMode":"MASK","alphaCutoff":0.5,"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}
    """, png: png))
    let t = try #require(mask.parts[0].texture)
    #expect(t.hasAlpha)
    let m = try texels(t)
    #expect(m[3] == 255 && m[0] == 255 && m[2] == 0, "\(m)")   // opaque texel: straight red (its green is the decoder's own 38), coverage 1
    #expect(m[7] == 0)                                   // transparent texel: coverage 0

    // factor alpha 0.4 under a 0.5 cutoff: the opaque texel now falls below it too
    let low = try load(textured("""
    {"alphaMode":"MASK","pbrMetallicRoughness":{"baseColorFactor":[1,1,1,0.4],"baseColorTexture":{"index":0}}}
    """, png: png))
    #expect(try texels(#require(low.parts[0].texture))[3] == 0)

    let blend = try load(textured("""
    {"alphaMode":"BLEND","pbrMetallicRoughness":{"baseColorFactor":[1,1,1,0.5],"baseColorTexture":{"index":0}}}
    """, png: png))
    let b = try texels(#require(blend.parts[0].texture))
    #expect(blend.parts[0].texture?.hasAlpha == true && abs(Int(b[3]) - 128) <= 1)

    // OPAQUE ignores the picture's alpha
    let opaque = try load(textured("{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}", png: png))
    #expect(opaque.parts[0].texture?.hasAlpha == false)
    let o = try texels(#require(opaque.parts[0].texture))
    #expect(Array(o.prefix(3)) == Array(m.prefix(3)), "opaque \(o)")   // same colour as the opaque path
}

@Test func maskWithoutATextureIsAllOrNothing() throws {
    func tri(_ material: String) -> Data {
        let bin = bytes([Float](arrayLiteral: 0, 0, 0, 1, 0, 0, 0, 1, 0))
        return glb("""
        {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],
        "meshes":[{"primitives":[{"attributes":{"POSITION":0},"material":0}]}],"materials":[\(material)],
        "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteLength":36}],"buffers":[{"byteLength":36}]}
        """, bin)
    }
    #expect(try load(tri("{\"alphaMode\":\"MASK\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[1,1,1,0.9]}}")).triangles == 1)
    #expect(message(tri("{\"alphaMode\":\"MASK\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[1,1,1,0.1]}}")).contains("No triangles"))
    // BLEND without a picture stays an opaque surface
    #expect(try load(tri("{\"alphaMode\":\"BLEND\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[1,1,1,0.1]}}")).triangles == 1)
}

@Test func normalMapNeedsTheSameUVsAndEmissiveReadsStrength() throws {
    let png = try alphaPNG()
    let both = try load(textured("""
    {"pbrMetallicRoughness":{"baseColorTexture":{"index":0}},"normalTexture":{"index":1},"emissiveFactor":[1,0.5,0],
     "extensions":{"KHR_materials_emissive_strength":{"emissiveStrength":4}}}
    """, top: "\"extensionsUsed\":[\"KHR_materials_emissive_strength\"],", png: png))
    #expect(both.parts[0].normal != nil)
    #expect(both.parts[0].normal?.hasAlpha == false)
    #expect(both.parts[0].emissive == SIMD3(4, 2, 0))
    // a different texture transform on the normal map: left out rather than drawn skewed
    let skew = try load(textured("""
    {"pbrMetallicRoughness":{"baseColorTexture":{"index":0}},
     "normalTexture":{"index":1,"extensions":{"KHR_texture_transform":{"scale":[2,2]}}}}
    """, png: png))
    #expect(skew.parts[0].normal == nil && skew.parts[0].emissive == nil)
    // no base colour texture: nothing to share UVs with
    let alone = try load(textured("{\"normalTexture\":{\"index\":1}}", png: png))
    #expect(alone.parts[0].normal == nil && alone.parts[0].texture == nil)
}

@Test func textureTransformIsBakedIntoUVs() throws {
    func uvs(_ t: String) throws -> [SIMD2<Float>] {
        try load(textured("""
        {"pbrMetallicRoughness":{"baseColorTexture":{"index":0,"extensions":{"KHR_texture_transform":\(t)}}}}
        """, top: "\"extensionsRequired\":[\"KHR_texture_transform\"],", png: try alphaPNG())).parts[0].mesh.uvs
    }
    // source UVs: (0,0) (1,0) (0,1)
    let a = try uvs("{\"offset\":[0.5,0.25],\"scale\":[2,4]}")
    #expect(simd_distance(a[0], [0.5, 0.25]) < 1e-6 && simd_distance(a[1], [2.5, 0.25]) < 1e-6 && simd_distance(a[2], [0.5, 4.25]) < 1e-6)
    // rotation pi/2: (1,0) -> (0,-1), (0,1) -> (1,0), as the extension's matrix gives
    let r = try uvs("{\"rotation\":1.5707964}")
    #expect(simd_distance(r[1], [0, -1]) < 1e-5 && simd_distance(r[2], [1, 0]) < 1e-5)
    // malformed arrays are ignored, not a crash
    let bad = try uvs("{\"offset\":[1],\"scale\":[1,2,3]}")
    #expect(simd_distance(bad[1], [1, 0]) < 1e-6)
}

@Test func quantizedAttributesLoad() throws {
    // positions: int16, 8-byte stride; normals: int8 normalized, 4-byte stride; uvs: uint16 normalized
    var pos = Data()
    for v: [Int16] in [[0, 0, 0, 0], [200, 0, 0, 0], [0, 100, 0, 0]] { pos += bytes(v) }
    let nrm = Data([0, 0, 127, 0, 0, 0, 127, 0, 0, 0, 127, 0].map { UInt8(bitPattern: Int8($0)) })
    let uv = bytes([UInt16](arrayLiteral: 0, 0, 65535, 0, 0, 65535))
    let bin = pos + nrm + uv + bytes([UInt16](arrayLiteral: 0, 1, 2, 0))
    let json = """
    {"asset":{"version":"2.0"},"extensionsUsed":["KHR_mesh_quantization"],"extensionsRequired":["KHR_mesh_quantization"],
    "scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"scale":[0.5,0.5,0.5]}],
    "meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2},"indices":3}]}],
    "accessors":[{"bufferView":0,"componentType":5122,"count":3,"type":"VEC3"},{"bufferView":1,"componentType":5120,"normalized":true,"count":3,"type":"VEC3"},
                 {"bufferView":2,"componentType":5123,"normalized":true,"count":3,"type":"VEC2"},{"bufferView":3,"componentType":5123,"count":3,"type":"SCALAR"}],
    "bufferViews":[{"buffer":0,"byteLength":24,"byteStride":8},{"buffer":0,"byteOffset":24,"byteLength":12,"byteStride":4},
                   {"buffer":0,"byteOffset":36,"byteLength":12},{"buffer":0,"byteOffset":48,"byteLength":8}],
    "buffers":[{"byteLength":\(bin.count)}]}
    """
    let m = try load(glb(json, bin))
    #expect(simd_distance(m.size, SIMD3(100, 50, 0)) < 1e-4)   // the node scale dequantizes
    #expect(m.parts[0].mesh.normals.allSatisfy { simd_distance($0, [0, 0, 1]) < 1e-5 })

    // normalized int16 positions (-1...1) on a node that scales them back
    var npos = Data()
    for v: [Int16] in [[0, 0, 0, 0], [32767, 0, 0, 0], [0, 32767, 0, 0]] { npos += bytes(v) }
    let json2 = json.replacingOccurrences(of: "\"componentType\":5122", with: "\"componentType\":5122,\"normalized\":true")
        .replacingOccurrences(of: "[0.5,0.5,0.5]", with: "[200,200,200]")
    let m2 = try load(glb(json2, npos + bin.dropFirst(24)))
    #expect(simd_distance(m2.size, SIMD3(200, 200, 0)) < 1e-2)
}

@Test func compressionIsRefusedWithAClearMessage() throws {
    let bin = bytes([Float](arrayLiteral: 0, 0, 0, 1, 0, 0, 0, 1, 0))
    func file(top: String = "", view: String = "", prim: String = "") -> Data {
        glb("""
        {"asset":{"version":"2.0"},\(top)"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],
        "meshes":[{"primitives":[{"attributes":{"POSITION":0}\(prim)}]}],
        "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],
        "bufferViews":[{"buffer":0,"byteLength":36\(view)}],"buffers":[{"byteLength":36}]}
        """, bin)
    }
    #expect(try load(file()).triangles == 1)
    let draco = message(file(top: "\"extensionsRequired\":[\"KHR_draco_mesh_compression\"],"))
    #expect(draco.contains("KHR_draco_mesh_compression") && draco.contains("without mesh compression"))
    #expect(message(file(prim: ",\"extensions\":{\"KHR_draco_mesh_compression\":{\"bufferView\":0,\"attributes\":{\"POSITION\":0}}}")).contains("Draco"))
    #expect(message(file(top: "\"extensionsRequired\":[\"EXT_meshopt_compression\"],")).contains("EXT_meshopt_compression"))
    #expect(message(file(view: ",\"extensions\":{\"EXT_meshopt_compression\":{\"buffer\":0,\"byteLength\":4,\"byteStride\":12,\"count\":3,\"mode\":\"ATTRIBUTES\"}}")).contains("meshopt"))
    #expect(message(file(top: "\"extensionsRequired\":[\"KHR_texture_basisu\"],")).contains("KHR_texture_basisu"))
    // transmission is accepted (drawn as an opaque surface)
    #expect(try load(file(top: "\"extensionsRequired\":[\"KHR_materials_transmission\"],")).triangles == 1)
}

@Test func hostileMaterialsDoNotCrash() throws {
    let png = try alphaPNG()
    for material in [
        "{\"alphaMode\":7}", "{\"alphaMode\":\"MASK\",\"alphaCutoff\":1e38,\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}",
        "{\"alphaMode\":\"MASK\",\"alphaCutoff\":-5,\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}",
        "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}},\"normalTexture\":{\"index\":99}}",
        "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}},\"normalTexture\":{\"index\":-1}}",
        "{\"emissiveFactor\":[1,2],\"extensions\":{\"KHR_materials_emissive_strength\":{\"emissiveStrength\":-3}}}",
        "{\"emissiveFactor\":[1e38,1e38,1e38],\"extensions\":{\"KHR_materials_emissive_strength\":{\"emissiveStrength\":1e38}}}",
        "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0,\"texCoord\":9,\"extensions\":{\"KHR_texture_transform\":{\"texCoord\":-1,\"rotation\":1e38,\"scale\":[1e38,0]}}}}}",
    ] {
        // either loads (finite) or throws; never traps
        if let m = try? load(textured(material, png: png)) {
            #expect(m.parts.allSatisfy { $0.mesh.uvs.allSatisfy { $0.x.isFinite && $0.y.isFinite } }, "\(material)")
        }
    }
    // an accessor with an integer type no attribute may use, and a stride smaller than the element
    let bin = bytes([Float](arrayLiteral: 0, 0, 0, 1, 0, 0, 0, 1, 0))
    for (c, stride) in [(5124, ""), (5122, ",\"byteStride\":2")] {
        let json = """
        {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],
        "accessors":[{"bufferView":0,"componentType":\(c),"normalized":true,"count":3,"type":"VEC3"}],
        "bufferViews":[{"buffer":0,"byteLength":36\(stride)}],"buffers":[{"byteLength":36}]}
        """
        #expect(throws: (any Error).self) { try load(glb(json, bin)) }
    }
}
