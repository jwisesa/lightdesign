import Metal
import SetLightCore
import simd

/// What the camera colour pipeline asks of the final pass for one frame: view mode, the recording curve and gamut, the noise model.
struct ColourFrame: Equatable {
    var mode: ColourView
    var curve: LogCurve
    var toCamera: simd_double3x3      // working space (linear Rec.709) -> camera gamut
    var noise: NoiseModel?            // nil = noise off
    var seed: Float = 0

    /// The frame for the monitor or Export Still of `s`, or nil for the plain Scene view (nothing changes, noise off).
    /// `lutLoaded`: a .cube is available. Noise alone (Scene view) needs only a camera with log data to take its clip level from.
    static func make(_ s: SceneDocument, _ c: Catalog, lutLoaded: Bool) -> ColourFrame? {
        let body = s.camera.bodyId
        let mode = c.colour.effectiveView(s.colour, body: body, lutLoaded: lutLoaded)
        let profile = c.colour.profile(s.colour?.recording, body: body)
        var noise: NoiseModel?
        if s.colour?.noise == true {
            noise = c.colour.noiseModel(body: body, recording: profile, ei: s.camera.iso, sensorWidthMm: c.sensor(s.camera).widthMm)
        }
        guard mode != .scene || noise != nil else { return nil }
        guard let curve = profile?.curve, let gamut = profile?.gamut else { return nil }
        return ColourFrame(mode: mode, curve: curve, toCamera: Gamut.rec709.matrix(to: gamut), noise: noise)
    }
}

extension PostUniforms {
    /// Colour pipeline settings. False colour exists in Scene and analytic Rec.709 only; elsewhere it is switched off here.
    mutating func apply(_ colour: ColourFrame?, lut: CubeLUT?) {
        guard let colour else { return }
        view = [colour.mode.gpuIndex, Float(colour.curve.gpuIndex), colour.noise == nil ? 0 : 1, colour.seed]
        if colour.mode == .log || colour.mode == .lut { flags.y = 0 }
        func row(_ m: simd_double3x3, _ r: Int) -> SIMD4<Float> { [Float(m[0][r]), Float(m[1][r]), Float(m[2][r]), 0] }
        let inv = colour.toCamera.inverse
        (m0, m1, m2) = (row(colour.toCamera, 0), row(colour.toCamera, 1), row(colour.toCamera, 2))
        (n0, n1, n2) = (row(inv, 0), row(inv, 1), row(inv, 2))
        if let n = colour.noise {
            noise = [Float(n.readRel), Float(1 / n.fullWell), Float(n.clipLinear), 0]
        }
        if colour.mode == .lut, let lut {
            lutMin = [lut.domainMin.x, lut.domainMin.y, lut.domainMin.z, Float(lut.size3)]
            lutMax = [lut.domainMax.x, lut.domainMax.y, lut.domainMax.z, Float(lut.size1)]
            lut1 = [lut.range1.x, lut.range1.y, 0, 0]
        }
    }
}

enum LUTTextures {
    /// RGB32F textures for the shader: 3D (x red, y green, z blue, as the .cube lists it) and 1D. An absent table is a 1x1x1 dummy.
    static func make(_ device: MTLDevice, _ lut: CubeLUT?) -> (t3: MTLTexture, t1: MTLTexture)? {
        func texture(_ type: MTLTextureType, _ w: Int, _ h: Int, _ d: Int) -> MTLTexture? {
            let desc = MTLTextureDescriptor()
            (desc.textureType, desc.pixelFormat, desc.width, desc.height, desc.depth) = (type, .rgba32Float, w, h, d)
            desc.usage = .shaderRead
            desc.storageMode = .shared
            return device.makeTexture(descriptor: desc)
        }
        func rgba(_ rgb: [Float]) -> [Float] {
            var out = [Float](); out.reserveCapacity(rgb.count / 3 * 4)
            for i in stride(from: 0, to: rgb.count, by: 3) { out += [rgb[i], rgb[i + 1], rgb[i + 2], 1] }
            return out
        }
        let n3 = max(lut?.size3 ?? 0, 1), n1 = max(lut?.size1 ?? 0, 1)
        guard let t3 = texture(.type3D, n3, n3, n3), let t1 = texture(.type1D, n1, 1, 1) else { return nil }
        let d3 = lut?.has3D == true ? rgba(lut!.data3) : [0, 0, 0, 1], d1 = lut?.has1D == true ? rgba(lut!.data1) : [0, 0, 0, 1]
        d3.withUnsafeBytes { t3.replace(region: MTLRegionMake3D(0, 0, 0, n3, n3, n3), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: n3 * 16, bytesPerImage: n3 * n3 * 16) }
        d1.withUnsafeBytes { t1.replace(region: MTLRegionMake1D(0, n1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n1 * 16) }
        return (t3, t1)
    }
}

enum GradeTexture {
    /// The baked levels + curves table as a 1D RGBA32F texture (GradeBake.size samples). nil bake = 1-sample dummy.
    static func make(_ device: MTLDevice, _ bake: GradeBake?) -> MTLTexture? {
        let n = bake == nil ? 1 : GradeBake.size
        let d = MTLTextureDescriptor()
        (d.textureType, d.pixelFormat, d.width, d.usage, d.storageMode) = (.type1D, .rgba32Float, n, .shaderRead, .shared)
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var rgba = [Float](repeating: 0, count: n * 4)
        if let bake { for i in 0..<n { rgba[i * 4] = bake.table[i * 3]; rgba[i * 4 + 1] = bake.table[i * 3 + 1]; rgba[i * 4 + 2] = bake.table[i * 3 + 2]; rgba[i * 4 + 3] = 1 } }
        rgba.withUnsafeBytes { t.replace(region: MTLRegionMake1D(0, n), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 16) }
        return t
    }
}
