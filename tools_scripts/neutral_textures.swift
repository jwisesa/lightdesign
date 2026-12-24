// Grey copies of two surface textures whose own colour is in the way, and the mean linear colour of every one
// (the `mean` in data/materials.json; MaterialTests checks it). Run: swift tools_scripts/neutral_textures.swift data/textures
//   painted_brick: bright blue paint -> its blue channel, in which paint of any strength is even and only the joints are dark
//   smooth_concrete_floor: stained brown -> its luminance, with the contrast halved (exponent 0.5) so it can be lifted to a light screed
import CoreGraphics
import Foundation
import ImageIO

let root = URL(filePath: CommandLine.arguments[1])
func lin(_ b: UInt8) -> Double { let v = Double(b) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
func enc(_ v: Double) -> UInt8 { UInt8((max(0, min(1, v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055)) * 255).rounded()) }
let space = CGColorSpace(name: CGColorSpace.sRGB)!

/// The numbers in the file, as the renderer reads them: no colour matching.
func pixels(_ url: URL) -> (w: Int, h: Int, rgb: [SIMD3<Double>]) {
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
    let w = image.width, h = image.height, grey = image.colorSpace!.model == .monochrome, n = grey ? 1 : 4
    var px = [UInt8](repeating: 0, count: w * h * n)
    let own = image.colorSpace!
    CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * n, space: own,
              bitmapInfo: grey ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (w, h, (0..<w * h).map { i in SIMD3(lin(px[i * n]), lin(px[i * n + (grey ? 0 : 1)]), lin(px[i * n + (grey ? 0 : 2)])) })
}
func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

func neutral(_ id: String, _ value: (SIMD3<Double>) -> Double) {
    let p = pixels(root.appending(path: "\(id)/diffuse.jpg"))
    let v = p.rgb.map(value), top = v.sorted()[v.count * 995 / 1000]
    var out = v.flatMap { x -> [UInt8] in let b = enc(x / top * 0.8); return [b, b, b, 255] }
    let image = CGContext(data: &out, width: p.w, height: p.h, bitsPerComponent: 8, bytesPerRow: p.w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    let to = CGImageDestinationCreateWithURL(root.appending(path: "\(id)/neutral.jpg") as CFURL, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    precondition(CGImageDestinationFinalize(to))
}
neutral("painted_brick") { $0.z }
neutral("smooth_concrete_floor") { luminance($0).squareRoot() }

for id in try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() {
    for name in ["diffuse.jpg", "neutral.jpg"] where FileManager.default.fileExists(atPath: root.appending(path: "\(id)/\(name)").path) {
        let p = pixels(root.appending(path: "\(id)/\(name)")), mean = p.rgb.reduce(.zero, +) / Double(p.rgb.count)
        let y = p.rgb.map(luminance).sorted()
        print(id, name, (0..<3).map { String(format: "%.4f", mean[$0]) }.joined(separator: ", "), String(format: " brightest 1%% is %.2f x the mean", y[y.count * 99 / 100] / luminance(mean)))
    }
}
