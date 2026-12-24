import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import simd

/// A picture on a plane: a lit printed backing (`nits` nil) or a translight / LED wall.
public struct Backdrop: Codable, Equatable, Sendable {
    public var widthM = 4.0, heightM = 2.5, bottomM = 0.0
    public var nits: Double?        // luminance of a white pixel; nil = diffuse print
    public var lightsSet: Bool?     // an emissive one also lights the set
    public var exposureStops: Double?   // brightens or darkens the picture; nil = 0, as written in older scenes
    public static let exposureRange = -8.0...8.0
    /// Multiplier on the picture: emitted luminance, or the albedo of a print (above 1 is not a real print).
    public var gain: Double { pow(2, exposureStops ?? 0) }
    /// Luminance of a white pixel with the exposure applied; nil for a print.
    public var whiteNits: Double? { nits.map { $0 * gain } }
    public static let defaultNits = 300.0   // ASSUMED: backlit translight, varies with its lamps
    public static let prefix = "image:"
    public static let extensions = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "exr", "hdr"]
    public init() {}
    public static func path(_ asset: String) -> String? { asset.hasPrefix(prefix) ? String(asset.dropFirst(prefix.count)) : nil }
}

/// An equirectangular .hdr or .exr around the set.
public struct SkyEnvironment: Codable, Equatable, Sendable {
    public var path: String
    public var rotationDeg = 0.0
    public var skyFill: Bool?       // nil = on
    public init(path: String) { self.path = path }
}

/// Read once per file version.
private final class FileCache<Value: Sendable>: Sendable {
    private let store = Mutex<[String: (stamp: String, value: Value?)]>([:])
    func get(_ path: String, _ load: (URL) -> Value?) -> Value? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), a[.type] as? FileAttributeType != .typeDirectory else { return nil }
        let stamp = "\(a[.modificationDate] ?? "") \(a[.size] ?? "")"
        if let hit = store.withLock({ $0[path] }), hit.stamp == stamp { return hit.value }
        let value = load(URL(filePath: path))
        store.withLock { $0[path] = (stamp, value) }
        return value
    }
}

/// Size checked from the header before any pixel is decoded.
private func imageSource(_ url: URL) -> (CGImageSource, width: Int, height: Int)? {
    guard let v = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
          v.isRegularFile == true, (v.fileSize ?? .max) <= 200 << 20,
          let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
          w > 0, h > 0, w <= 32_768, h <= 32_768, w * h <= 200_000_000 else { return nil }
    return (source, w, h)
}

/// A photo to match a set against by eye: upright, at most 2048 px. nil for an unreadable file.
public func referencePhoto(_ url: URL) -> CGImage? {
    guard let (source, _, _) = imageSource(url) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2048,
        kCGImageSourceCreateThumbnailWithTransform: true,
    ] as CFDictionary)
}

public struct BackdropImage: Sendable {
    public var texture: ModelTexture
    public var mean: SIMD3<Double>   // linear RGB over the picture
    public var aspect: Double        // width / height
    private static let cache = FileCache<BackdropImage>()
    public static let side = 4096

    public static func cached(_ path: String) -> BackdropImage? { cache.get(path, load) }

    static func load(_ url: URL) -> BackdropImage? {
        guard let (source, _, _) = imageSource(url),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: small.width, height: small.height, bitsPerComponent: 8, bytesPerRow: small.width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: small.width, height: small.height)
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(all)
        context.draw(small, in: all)
        guard let image = context.makeImage(), let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: small.width * small.height * 4)
        let linear = (0..<256).map { i -> Double in
            let v = Double(i) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        var sum = SIMD3<Double>.zero
        for i in 0..<(small.width * small.height) {
            sum += SIMD3(linear[Int(bytes[4 * i])], linear[Int(bytes[4 * i + 1])], linear[Int(bytes[4 * i + 2])])
        }
        return BackdropImage(texture: ModelTexture(image), mean: sum / Double(small.width * small.height),
                             aspect: Double(small.width) / Double(small.height))
    }
}

/// A decoded environment: linear radiance, sun clipped, in file units.
public struct EnvironmentMap: Sendable {
    public static let width = 1024, height = 512
    public let id = UUID()
    public var pixels: [SIMD4<Float>]          // top row = up
    var small: [SIMD3<Float>]                  // upper half at 128 x 32, for the spherical harmonics
    private static let cache = FileCache<EnvironmentMap>()
    static let smallW = 128, smallH = 32
    /// Pixels over 20 times the upper hemisphere's median are the sun disc, which is analytic (ASSUMED threshold).
    static let clip: Float = 20
    static let luma = SIMD3<Float>(0.2126, 0.7152, 0.0722)

    public static func cached(_ path: String) -> EnvironmentMap? { cache.get(path, load) }

    static func load(_ url: URL) -> EnvironmentMap? {
        guard ["hdr", "exr"].contains(url.pathExtension.lowercased()), let (source, _, _) = imageSource(url),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 32,
                                          bytesPerRow: width * 16, space: space, bitmapInfo: info) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? EnvironmentMap(pixels: pixels) : nil
    }

    init(pixels input: [SIMD4<Float>]) {
        var pixels = input.map { p -> SIMD4<Float> in
            func finite(_ v: Float) -> Float { v.isFinite ? min(max(v, 0), 1e6) : 0 }
            return SIMD4(finite(p.x), finite(p.y), finite(p.z), 1)
        }
        let w = Self.width, h = Self.height
        func y(_ p: SIMD4<Float>) -> Float { simd_dot(SIMD3(p.x, p.y, p.z), Self.luma) }
        let upper = pixels[0..<(w * h / 2)].map(y).sorted()
        let top = Self.clip * upper[upper.count / 2]
        if top > 0 {
            for i in pixels.indices where y(pixels[i]) > top {
                let k = top / y(pixels[i])
                pixels[i] = SIMD4(pixels[i].x * k, pixels[i].y * k, pixels[i].z * k, 1)
            }
        }
        self.pixels = pixels
        let sw = Self.smallW, sh = Self.smallH, bx = w / sw, by = h / 2 / sh
        small = (0..<sw * sh).map { i in
            var sum = SIMD3<Float>.zero
            for dy in 0..<by {
                for dx in 0..<bx {
                    let p = pixels[(i / sw * by + dy) * w + i % sw * bx + dx]
                    sum += SIMD3(p.x, p.y, p.z)
                }
            }
            return sum / Float(bx * by)
        }
    }

    static func basis(_ n: SIMD3<Float>) -> [Float] {
        [0.282095, 0.488603 * n.y, 0.488603 * n.z, 0.488603 * n.x, 1.092548 * n.x * n.y, 1.092548 * n.y * n.z,
         0.315392 * (3 * n.z * n.z - 1), 1.092548 * n.x * n.z, 0.546274 * (n.x * n.x - n.y * n.y)]
    }

    /// Irradiance coefficients (Ramamoorthi-Hanrahan) of the upper hemisphere, scaled so level ground gets `lux`.
    /// The ground below is the set's own business, so the lower half of the picture lights nothing.
    public func irradiance(rotationDeg: Double, lux: Double) -> SkyFill {
        let sw = Self.smallW, sh = Self.smallH
        var c = [SIMD3<Float>](repeating: .zero, count: 9)
        var level: Float = 0
        let rot = Float(rotationDeg * .pi / 180)
        for j in 0..<sh {
            // exact solid angle and cosine integral of this band
            let a = Float(j) / Float(2 * sh) * .pi, b = Float(j + 1) / Float(2 * sh) * .pi
            let solid = (cos(a) - cos(b)) * 2 * .pi / Float(sw), cosine = (sin(b) * sin(b) - sin(a) * sin(a)) / 2 * 2 * .pi / Float(sw)
            let theta = (a + b) / 2
            for i in 0..<sw {
                let az = -2 * .pi * (Float(i) + 0.5) / Float(sw) - rot
                let d = SIMD3(sin(theta) * sin(az), cos(theta), sin(theta) * cos(az))
                let l = small[j * sw + i]
                let basis = Self.basis(d)
                for k in 0..<9 { c[k] += l * (basis[k] * solid) }
                level += simd_dot(l, Self.luma) * cosine
            }
        }
        let scale = level > 0 ? Float(lux) / level : 0
        let band: [Float] = [.pi, 2 * .pi / 3, 2 * .pi / 3, 2 * .pi / 3, .pi / 4, .pi / 4, .pi / 4, .pi / 4, .pi / 4]
        return SkyFill(sh: (0..<9).map { c[$0] * (band[$0] * scale) }, scale: scale)
    }
}

public struct SkyFill: Sendable {
    public var sh: [SIMD3<Float>]   // lux
    public var scale: Float         // cd/m² per file unit
    /// Lux on a surface with unit normal `n`. CPU twin of the shader's.
    public func lux(_ n: SIMD3<Float>) -> SIMD3<Float> {
        let b = EnvironmentMap.basis(n)
        return simd_max(zip(sh, b).reduce(SIMD3<Float>.zero) { $0 + $1.0 * $1.1 }, .zero)
    }
}

public extension SceneDocument {
    /// The environment scaled to this (sun resolved) scene: sky lux outdoors, π × window sky luminance indoors.
    var environmentLight: (map: EnvironmentMap, light: SkyFill)? {
        guard let environment, let map = EnvironmentMap.cached(environment.path) else { return nil }
        // a room without a window sky: the default overcast luminance (ASSUMED)
        let lux = room.outdoor?.skyLux ?? .pi * (room.skyLuminance ?? Photometry.skyLuminance)
        return (map, map.irradiance(rotationDeg: environment.rotationDeg, lux: lux))
    }

    /// Sky fill on a surface with unit normal `n`, lux; zero in a room.
    func skyFill(_ n: SIMD3<Double>) -> Double {
        let s = sunResolved
        guard let o = s.room.outdoor else { return 0 }
        if s.environment?.skyFill != false, let e = s.environmentLight {
            return Double(simd_dot(e.light.lux(ViewMath.f3(n)), EnvironmentMap.luma))
        }
        return o.skyFill(n)
    }

    func isOutside(_ p: PropInstance) -> Bool { !room.contains(p.position) }

    /// Windows are see-through when there is something to see.
    var openWindows: Bool {
        room.outdoor == nil && !room.panes.isEmpty && (environment != nil || visibleProps.contains { $0.backdrop != nil && isOutside($0) })
    }

    /// Adds a printed backing sized from the picture. Returns the new id, nil for an unreadable image.
    mutating func addBackdrop(_ url: URL, at floor: SIMD3<Double>? = nil) -> UUID? {
        let path = url.standardizedFileURL.path
        guard let image = BackdropImage.cached(path) else { return nil }
        var b = Backdrop()
        b.heightM = b.widthM / image.aspect
        var p = PropInstance(asset: Backdrop.prefix + path, position: floor ?? SIMD3(room.boundsCentre.x, 0, room.bounds.min.y + 0.1))
        p.backdrop = b
        props = (props ?? []) + [p]
        return p.id
    }

    /// A translight 8 m outside the window's wall, 1.5 times what the window shows from the room centre.
    mutating func viewOutside(_ w: Window, image url: URL) -> UUID? {
        let at = room.centre(of: w)
        let mid = room.boundsCentre
        let wall = abs(simd_dot(at.position - SIMD3(mid.x, 0, mid.y), at.inward))   // room centre to wall
        let beyond = at.position - at.inward * 8
        guard let id = addBackdrop(url, at: SIMD3(beyond.x, 0, beyond.z)),
              let image = BackdropImage.cached(url.standardizedFileURL.path) else { return nil }
        let cover = (wall + 8) / max(wall, 0.5) * 1.5
        let width = max(w.widthM * cover, w.heightM * cover * image.aspect)
        let nits = sunResolved.room.skyLuminance ?? Photometry.skyLuminance
        updateProp(id) { p in
            p.yawDeg = atan2(at.inward.x, at.inward.z) * 180 / .pi
            p.backdrop = Backdrop()
            p.backdrop?.widthM = min(width, 100)
            p.backdrop?.heightM = min(width / image.aspect, 100)
            p.backdrop?.bottomM = at.position.y - min(width / image.aspect, 100) / 2
            p.backdrop?.nits = nits
        }
        return id
    }
}
