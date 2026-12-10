import Foundation

/// A user's own cast member. tools_scripts/build_character.py bakes it with Blender into data/characters/<id>/.
public struct CharacterSpec: Codable, Equatable, Sendable {
    public var id = "Custom_0"
    public var name = "New cast member"
    public var gender = 0.0                     // 0 female, 1 male
    public var age = 30.0
    public var weight = 0.5, muscle = 0.5, proportions = 0.5
    public var heightM = 1.65
    public var asian = 1.0, african = 0.0, caucasian = 0.0
    public var face: [String: Double] = Dictionary(uniqueKeysWithValues: faceKeys.map { ($0.key, 0) })
    public var hair = "ponytail01", hairColor = "black", eyebrows = "eyebrow001", eyes = "brown"
    public var outfit = "female_casualsuit01", shoes = "shoes04"
    public init() {}

    public static let faceKeys: [(key: String, name: String)] = [
        ("faceRound", "Round face"), ("faceSquare", "Square face"), ("faceOval", "Oval face"), ("jawWidth", "Jaw width"),
        ("chin", "Chin"), ("cheekbones", "Cheekbones"), ("eyeSize", "Eye size"), ("eyeSpacing", "Eye spacing"),
        ("noseWidth", "Nose width"), ("noseLength", "Nose length"), ("noseBridge", "Nose bridge"),
        ("mouthWidth", "Mouth width"), ("lips", "Lips")]

    /// The spec a baked character was made from, if it was made here.
    public static func load(folder: URL) -> CharacterSpec? {
        (try? Data(contentsOf: folder.appending(path: "spec.json"))).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    /// The repo folder holding tools/ and tools_scripts/, beside data/.
    private static func root(_ dataDir: URL) -> URL { dataDir.absoluteURL.standardizedFileURL.deletingLastPathComponent() }
    /// The copy in tools/ if there is one, else the installed app.
    private static func blender(_ dataDir: URL) -> URL {
        let own = root(dataDir).appending(path: "tools/Blender.app/Contents/MacOS/Blender")
        return FileManager.default.isExecutableFile(atPath: own.path) ? own : URL(filePath: "/Applications/Blender.app/Contents/MacOS/Blender")
    }

    public static func available(dataDir: URL) -> Bool {
        FileManager.default.isExecutableFile(atPath: blender(dataDir).path)
            && ["tools_scripts/build_character.py", "tools/mhassets/hair", "tools/mpfb_ext/mpfb"].allSatisfy {
                FileManager.default.fileExists(atPath: root(dataDir).appending(path: $0).path) }
    }

    /// Names to choose from: folders of one MakeHuman asset kind (file stems for eyes).
    public static func assets(_ kind: String, dataDir: URL) -> [String] {
        let dir = root(dataDir).appending(path: "tools/mhassets").appending(path: kind == "eyes" ? "eyes/materials" : kind)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return (kind == "eyes" ? names.filter { $0.hasSuffix(".mhmat") }.map { String($0.dropLast(6)) } : names.filter { !$0.hasPrefix(".") }).sorted()
    }

    public struct Failure: LocalizedError { public let errorDescription: String? }

    /// Blocks until Blender is done: call off the main actor.
    public func bake(dataDir: URL) throws {
        let root = Self.root(dataDir), fm = FileManager.default
        let json = fm.temporaryDirectory.appending(path: "\(id).json")
        let encoded = try JSONEncoder().encode(self)
        try encoded.write(to: json)
        defer { try? fm.removeItem(at: json) }
        let characters = dataDir.appending(path: "characters").absoluteURL.standardizedFileURL
        let p = Process(), pipe = Pipe()
        p.executableURL = Self.blender(dataDir)
        p.arguments = ["-b", "--factory-startup", "--disable-autoexec", "--offline-mode", "--python-exit-code", "1",
                       "-P", "tools_scripts/build_character.py", "--", json.path, "tools/mhassets", characters.path]
        p.currentDirectoryURL = root
        p.environment = ProcessInfo.processInfo.environment.merging(["BLENDER_USER_RESOURCES": root.appending(path: "tools/blender_user").path]) { $1 }
        (p.standardOutput, p.standardError) = (pipe, pipe)
        try p.run()
        let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let line = log.split(separator: "\n").last { $0.hasPrefix("ERROR: ") }
            throw Failure(errorDescription: line.map { String($0.dropFirst(7)) } ?? "Blender could not build the character.")
        }
        try encoded.write(to: characters.appending(path: id).appending(path: "spec.json"))
    }
}
