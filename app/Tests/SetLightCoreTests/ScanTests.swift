import CoreGraphics
import Foundation
import simd
import Testing
@testable import SetLightCore

private func temp(_ name: String, _ data: Data) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "scan-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appending(path: name)
    try data.write(to: url)
    return url
}

private typealias Vertex = (p: SIMD3<Float>, c: SIMD3<UInt8>)

private func ply(_ v: [Vertex], _ faces: [[Int32]], binary: Bool, colors: Bool, extra: String = "") -> Data {
    var head = "ply\nformat \(binary ? "binary_little_endian" : "ascii") 1.0\ncomment test\nelement vertex \(v.count)\n"
    head += "property float x\nproperty float y\nproperty float z\n" + extra
    if colors { head += "property uchar red\nproperty uchar green\nproperty uchar blue\n" }
    head += "element face \(faces.count)\nproperty list uchar int vertex_indices\nend_header\n"
    var d = Data(head.utf8)
    func raw<T>(_ x: T) { withUnsafeBytes(of: x) { d.append(contentsOf: $0) } }
    for q in v {
        if binary {
            raw(q.p.x); raw(q.p.y); raw(q.p.z)
            if colors { raw(q.c.x); raw(q.c.y); raw(q.c.z) }
        } else {
            d.append(Data("\(q.p.x) \(q.p.y) \(q.p.z)\(colors ? " \(q.c.x) \(q.c.y) \(q.c.z)" : "")\n".utf8))
        }
    }
    for f in faces {
        if binary { raw(UInt8(f.count)); f.forEach { raw($0) } }
        else { d.append(Data("\(f.count) \(f.map(String.init).joined(separator: " "))\n".utf8)) }
    }
    return d
}

private let quad: [Vertex] = [([0, 0, 0], [255, 0, 0]), ([1, 0, 0], [0, 128, 0]), ([1, 1, 0], [0, 0, 64]), ([0, 1, 0], [10, 20, 30])]

@Test func readsPLYMeshes() throws {
    for binary in [false, true] {
        for colors in [false, true] {
            for (faces, n) in [([[0, 1, 2]] as [[Int32]], 1), ([[0, 1, 2, 3]], 2)] {
                let m = try ImportedModel.load(temp("a.ply", ply(quad, faces, binary: binary, colors: colors)))
                #expect(m.triangles == n && m.size.x == 1 && m.size.y == 1)
                let mesh = m.parts[0].mesh
                #expect(mesh.colors.isEmpty == !colors)
                guard colors else { continue }
                // sRGB bytes come out linear
                for (i, p) in mesh.positions.enumerated() {
                    let v = try #require(quad.first { simd_distance($0.p - SIMD3(0.5, 0, 0), p) < 1e-5 })
                    let want = SIMD3(PLY.linear(Float(v.c.x) / 255), PLY.linear(Float(v.c.y) / 255), PLY.linear(Float(v.c.z) / 255))
                    #expect(simd_reduce_max(abs(mesh.colors[i] - want)) <= 1 / 255)
                }
            }
        }
    }
    #expect(abs(PLY.linear(128.0 / 255) - 0.2158605) < 1e-5)
}

@Test func refusesPointCloudsAndBadPLY() throws {
    let splat = ply(quad, [], binary: true, colors: false, extra: "")
    let named = Data("ply\nformat ascii 1.0\nelement vertex 1\nproperty float x\nproperty float y\nproperty float z\nproperty float f_dc_0\nend_header\n0 0 0 1\n".utf8)
    for data in [splat, named] {
        #expect { try ImportedModel.load(temp("p.ply", data)) } throws: { $0.localizedDescription == PLY.pointCloud }
    }
    let good = ply(quad, [[0, 1, 2, 3]], binary: true, colors: true)
    var bad = [ply(quad, [[0, 1, 9]], binary: true, colors: false), ply(quad, [[0, 1, -1]], binary: false, colors: false), Data("ply\n".utf8),
               Data("ply\nformat ascii 1.0\nelement vertex 999999999999\nend_header\n".utf8),
               Data("ply\nformat binary_big_endian 1.0\nelement face 1\nend_header\n".utf8)]
    bad += stride(from: 4, to: good.count, by: 5).map { good.prefix($0) }
    for data in bad { #expect(throws: (any Error).self) { try ImportedModel.load(temp("b.ply", data)) } }
}

/// n x n quads in the XZ plane, 2n² triangles.
private func grid(_ n: Int, size: Float, _ height: (Float, Float) -> Float = { _, _ in 0 }) -> (v: [SIMD3<Float>], i: [UInt32]) {
    var v: [SIMD3<Float>] = [], i: [UInt32] = []
    for z in 0...n {
        for x in 0...n {
            let p = SIMD2(Float(x), Float(z)) / Float(n) * size - size / 2
            v.append(SIMD3(p.x, height(p.x, p.y), p.y))
        }
    }
    for z in 0..<n {
        for x in 0..<n {
            let a = UInt32(z * (n + 1) + x), b = a + UInt32(n + 1)
            i += [a, b, a + 1, a + 1, b, b + 1]
        }
    }
    return (v, i)
}

@Test func decimatesBigScansAndMakesAShadowProxy() throws {
    let g = grid(708, size: 10) { x, z in sin(x) * cos(z) }   // 1,002,528 triangles
    var b = ImportedModel.Builder()
    try b.add(g.v, nil, g.i, matrix_identity_float4x4, ImportedModel.grey)
    let m = try b.finish()
    #expect(m.triangles <= 500_000 && m.triangles > 250_000)
    let cell = Double(Decimate.cluster([Mesh(positions: g.v, normals: g.v.map { _ in [0, 1, 0] }, indices: g.i)], to: 500_000).cellM)
    #expect(cell > 0 && cell < 0.2)
    let all = m.parts.flatMap(\.mesh.positions)
    #expect(abs(Double(all.map(\.x).max()! - all.map(\.x).min()!) - 10) <= 2 * cell)
    #expect(abs(m.size.x - 10) < 1e-4 && abs(m.size.z - 10) < 1e-4)
    let proxy = try #require(m.proxy)
    #expect(proxy.indices.count / 3 <= 100_000 && proxy.indices.count / 3 > 40_000)

    // textured and too big: refused, with the count
    var t = ImportedModel.Builder()
    let c = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
    let big = grid(548, size: 10)   // 600,608
    let texture = t.keep(ModelTexture(c))
    try t.add(big.v, nil, big.i, matrix_identity_float4x4, SIMD3(repeating: 0.5), uvs: big.v.map { SIMD2($0.x, $0.z) }, texture: texture)
    #expect { try t.finish() } throws: { $0.localizedDescription.contains("600608") && $0.localizedDescription.contains("lower detail") }
}

@Test func levelsTheFloorAndAlignsAWall() throws {
    // a floor tilted 7 degrees with 5 mm of noise, 2.5 cm triangles (coarser meshes fit less closely: 0.46 degrees at 5 cm), and a 2 m wall turned 23 degrees about the vertical
    var seed: UInt64 = 7
    func noise() -> Float {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Float(seed >> 40) / Float(1 << 24) * 0.01 - 0.005
    }
    let floor = grid(160, size: 4) { _, _ in noise() }
    var positions = floor.v, indices = floor.i
    let wall = grid(40, size: 2)
    let stand = simd_quatf(angle: 23 * .pi / 180, axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
    indices += wall.i.map { $0 + UInt32(positions.count) }
    positions += wall.v.map { stand.act($0) + SIMD3(0, 1, -2.2) }
    let tilt = simd_quatf(angle: 7 * .pi / 180, axis: simd_normalize(SIMD3(1, 0, 0.4)))
    let moved = positions.map { tilt.act($0) }
    let url = try temp("room.ply", ply(moved.map { ($0, [0, 0, 0]) },
                                       stride(from: 0, to: indices.count, by: 3).map { [Int32(indices[$0]), Int32(indices[$0 + 1]), Int32(indices[$0 + 2])] },
                                       binary: true, colors: false))
    let c = Catalog()
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    let id = try s.importModel(url, c)
    var p = try #require(s.prop(id))
    let model = try #require(ImportedModel.cached(url.path))
    func world(_ q: PropInstance, _ v: SIMD3<Float>) -> SIMD3<Double> {
        // file coordinates to world: the loader moved the footprint to the origin
        let lo = moved.reduce(moved[0], simd_min), hi = moved.reduce(moved[0], simd_max)
        let r = SceneMeshes.modelTransform(q, model, path: url.path) * SIMD4(v - SIMD3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2), 1)
        return SIMD3(Double(r.x), Double(r.y), Double(r.z))
    }
    func down(_ q: PropInstance, _ local: SIMD3<Float>) throws -> Scan.Hit {
        let at = world(q, tilt.act(local))
        return try #require(Scan.hit(Ray(origin: at + SIMD3(0, 1, 0), direction: SIMD3(0, -1, 0)), q))
    }
    Scan.levelFloor(try down(p, SIMD3(0.5, 0, 0.5)), &p)
    // the true floor plane, not the fitted one
    let o = world(p, tilt.act(SIMD3(0, 0, 0))), x = world(p, tilt.act(SIMD3(1, 0, 0))), z = world(p, tilt.act(SIMD3(0, 0, 1)))
    let n = simd_normalize(simd_cross(z - o, x - o))
    #expect(acos(min(1, abs(n.y))) * 180 / .pi < 0.2)
    #expect(abs(world(p, tilt.act(SIMD3(0.5, 0, 0.5))).y) <= 0.005)

    let face = world(p, tilt.act(SIMD3(0, 1, -2.2)))
    let out = simd_normalize(world(p, tilt.act(stand.act(SIMD3(0, 1, 0)) + SIMD3(0, 1, -2.2))) - face)
    let hit = try #require(Scan.hit(Ray(origin: face + out, direction: -out), p))
    Scan.alignWall(hit, &p)
    let after = simd_normalize(world(p, tilt.act(stand.act(SIMD3(0, 1, 0)) + SIMD3(0, 1, -2.2))) - world(p, tilt.act(SIMD3(0, 1, -2.2))))
    #expect(acos(min(1, max(abs(after.x), abs(after.z)))) * 180 / .pi < 0.2)

    s.updateProp(id) { $0 = p }
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    s.fitRoom(toScan: id, c)
    let size = c.propSize(s.prop(id)!)
    #expect(s.room.invisible == true && s.prop(id)?.locked == true && abs(s.room.width - size.x) < 1e-9)
    #expect(SceneMeshes.build(static: s, c).allSatisfy { !$0.isShell })
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
}

@Test func setsScaleFromTwoPoints() {
    var p = PropInstance(asset: "file:/x.glb", position: .zero, scale: 1)
    Scan.setScale([0, 0, 0], [2, 0, 0], realM: 4, &p)
    #expect(abs(p.scale! - 2) < 1e-9)
    Scan.setScale([1, 1, 1], [1, 1, 1], realM: 4, &p)
    #expect(abs(p.scale! - 2) < 1e-9)
}

@Test func alignmentKeysAreClampedAndAbsentByDefault() throws {
    let c = Catalog()
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    let url = try temp("t.ply", ply(quad, [[0, 1, 2, 3]], binary: false, colors: false))
    let id = try s.importModel(url, c)
    let text = String(decoding: SceneFile.encode(s), as: UTF8.self)
    for key in ["upAxis", "\"align\"", "\"lift\"", "invisible"] { #expect(!text.contains(key), "\(key)") }
    // with no new key the transform is the Phase 2 one, exactly
    let p = try #require(s.prop(id))
    let old = SceneMeshes.placement(p) * simd_float4x4(diagonal: SIMD4(1, 1, 1, 1))
    #expect(SceneMeshes.build(prop: p, c)[0].transform == old)
    s.updateProp(id) { $0.upAxis = "up"; $0.align = [0, 0, 0, 0]; $0.lift = 1e9 }
    let loaded = try #require(try SceneFile.decode(SceneFile.encode(s)).prop(id))
    #expect(loaded.upAxis == nil && loaded.align == nil && loaded.lift == 1000)
    s.updateProp(id) { $0.upAxis = "+z"; $0.align = nil; $0.lift = nil }
    #expect(simd_distance(c.propSize(s.prop(id)!), SIMD3(1, 0.01, 1)) < 1e-6)   // laid flat
}

@Test func readsVertexColoursFromOBJ() throws {
    let obj = "v 0 0 0 1 0 0\nv 1 0 0 1 0 0\nv 0 1 0 1 0 0\nf 1 2 3\n"
    let m = try ImportedModel.load(temp("c.obj", Data(obj.utf8)))
    let colors = m.parts[0].mesh.colors
    #expect(colors.count == m.parts[0].mesh.positions.count && colors.allSatisfy { $0.x > 0.99 && $0.y < 0.01 })
}

@MainActor @Test func bigScanLoadsOffTheMainThread() async throws {
    let g = grid(1000, size: 20)   // 2,000,000 triangles
    var d = Data("ply\nformat binary_little_endian 1.0\nelement vertex \(g.v.count)\nproperty float x\nproperty float y\nproperty float z\nelement face \(g.i.count / 3)\nproperty list uchar int vertex_indices\nend_header\n".utf8)
    for v in g.v { for x in [v.x, v.y, v.z] { withUnsafeBytes(of: x) { d.append(contentsOf: $0) } } }
    for t in stride(from: 0, to: g.i.count, by: 3) {
        d.append(3)
        for k in 0..<3 { withUnsafeBytes(of: g.i[t + k]) { d.append(contentsOf: $0) } }
    }
    let url = try temp("big.ply", d)
    let clock = ContinuousClock(), start = clock.now
    let task = ImportedModel.preload(url.path)
    #expect(ImportedModel.isLoading(url.path) && ImportedModel.cached(url.path) == nil)
    var worst = Duration.zero, last = clock.now
    while ImportedModel.isLoading(url.path) {
        try await Task.sleep(for: .milliseconds(10))
        worst = max(worst, clock.now - last)
        last = clock.now
    }
    let m = try await task.value
    let total = clock.now - start
    print("2M PLY: \(total), worst main-actor gap \(worst)")
    #expect(m.triangles <= 500_000 && ImportedModel.cached(url.path) != nil)
    #expect(total <= .seconds(10) && worst <= .milliseconds(100))
}
