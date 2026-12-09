import Foundation
import SetLightCore
import SetLightRender
import Testing
@testable import SetLightApp

/// PHASE4 F5: without ray tracing `--realistic` exits with code 2.
@Test @MainActor func realisticWithoutRayTracingExitsWithCode2() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let scene = folder.appendingPathComponent("s.json"), still = folder.appendingPathComponent("s.png")
    try SceneFile.encode(SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))).write(to: scene)
    PathTracer.disabled = true
    defer { PathTracer.disabled = false }
    let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("data")
    #expect(Headless.run(arguments: ["--render", scene.path, "--still", still.path, "--realistic", "8", "--data", data.path]) == 2)
    #expect(!FileManager.default.fileExists(atPath: still.path))
}
