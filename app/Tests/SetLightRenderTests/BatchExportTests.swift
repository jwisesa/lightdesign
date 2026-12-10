import Foundation
import Testing
@testable import SetLightRender

@Test func batchFilesAreNeverOverwritten() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let name = BatchExport.fileName(2, "INT/EXT: door")
    #expect(name == "03 INT-EXT- door.png")
    let a = try BatchExport.writeNew(in: dir, name: name) { try Data("a".utf8).write(to: $0) }
    let b = try BatchExport.writeNew(in: dir, name: name) { try Data("b".utf8).write(to: $0) }
    #expect(a.lastPathComponent == name && b.lastPathComponent == "03 INT-EXT- door (2).png")
    #expect(try Data(contentsOf: a) == Data("a".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 2)
}
