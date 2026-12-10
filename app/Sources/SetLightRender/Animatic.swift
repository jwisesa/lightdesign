import AVFoundation
import CoreGraphics
import Metal
import SetLightCore

/// The current shot's timeline as an H.264 movie, through the active camera. Raster pictures, one per frame.
@MainActor
public enum Animatic {
    public struct Failure: Error, CustomStringConvertible { public let description: String }

    /// Cancel the task to stop; a cancelled or failed export leaves nothing at `url`.
    public static func write(_ scene: SceneDocument, _ c: Catalog, device: any MTLDevice, lut: CubeLUT?, width: Int,
                             to url: URL, progress: (Double) -> Void = { _ in }) async throws {
        guard let animation = scene.animation else { throw Failure(description: "this shot has no keys") }
        let picture = c.imageSensor(scene.camera)
        let width = width / 2 * 2, height = Int((Double(width) * picture.heightMm / picture.widthMm / 2).rounded()) * 2   // H.264 wants even sides
        let renderer = try Renderer(device: device)
        renderer.lut = lut
        let part = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).partial.mp4")
        let writer = try AVAssetWriter(outputURL: part, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        defer { try? FileManager.default.removeItem(at: part) }
        guard writer.startWriting() else { throw writer.error ?? Failure(description: "the movie could not be started") }
        writer.startSession(atSourceTime: .zero)
        do {
            let scale = CMTimeScale((animation.fps * 1000).rounded())
            for n in 0..<animation.frameCount {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
                try autoreleasepool {
                    let frame = scene.sample(at: Double(n) / animation.fps)
                    let image = try renderer.renderImage(frame, c, view: .monitor, width: width, height: height)
                    var buffer: CVPixelBuffer?
                    guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                          let buffer else { throw Failure(description: "out of memory for frames") }
                    CVPixelBufferLockBaseAddress(buffer, [])
                    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                                  space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                    else { throw Failure(description: "the frame format is not supported") }
                    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                    guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n * 1000), timescale: scale))
                    else { throw writer.error ?? Failure(description: "a frame was refused") }
                }
                progress(Double(n + 1) / Double(animation.frameCount))
                await Task.yield()
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        // the save panel has already confirmed replacing
        _ = try FileManager.default.replaceItemAt(url, withItemAt: part)
    }
}
