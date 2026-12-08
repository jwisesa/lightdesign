import Foundation

/// Decodes one array element on its own, so a malformed entry costs one issue, not the whole file.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    let error: String?

    init(from decoder: any Decoder) throws {
        do {
            value = try T(from: decoder)
            error = nil
        } catch {
            value = nil
            self.error = String(describing: error)
        }
    }
}

/// Fixture files are either a top-level array or {"fixtures": [...]}.
private struct FixtureObject: Decodable {
    let fixtures: [Lossy<FixtureSpec>]
}

public extension Catalog {
    /// Never throws; bad files/entries become `issues`.
    static func load(dataDir: URL) -> Catalog {
        var issues: [CatalogIssue] = []

        var cameras: [CameraBody] = []
        for body in readArray(CameraBody.self, dataDir.appending(path: "cameras.json"), file: "cameras.json", &issues) {
            if body.modes.isEmpty {
                issues.append(CatalogIssue(file: "cameras.json", message: "\(body.model): no usable sensor mode, body dropped"))
                continue
            }
            cameras.append(body)
            for name in body.unusableModes {
                issues.append(CatalogIssue(file: "cameras.json", message: "\(body.model): mode '\(name)' has no sensor size, dropped"))
            }
        }

        var fixtures: [FixtureSpec] = []
        let fixtureDir = dataDir.appending(path: "fixtures")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: fixtureDir.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.sorted()
        if names.isEmpty { issues.append(CatalogIssue(file: "fixtures", message: "no fixture files found")) }
        for name in names {
            fixtures += readFixtures(fixtureDir.appending(path: name), file: "fixtures/\(name)", &issues)
        }

        let lenses = readArray(LensSeries.self, dataDir.appending(path: "lenses.json"), file: "lenses.json", &issues)
        let characters = CharacterAsset.load(dir: dataDir.appending(path: "characters"), &issues)
        var catalog = Catalog(fixtures: fixtures, cameras: cameras, lenses: lenses, issues: issues)
        catalog.characters = characters
        return catalog
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    private static func readArray<T: Decodable>(_ type: T.Type, _ url: URL, file: String, _ issues: inout [CatalogIssue]) -> [T] {
        guard let data = try? Data(contentsOf: url) else {
            issues.append(CatalogIssue(file: file, message: "file not found or unreadable"))
            return []
        }
        guard let items = try? decoder.decode([Lossy<T>].self, from: data) else {
            issues.append(CatalogIssue(file: file, message: "not a JSON array"))
            return []
        }
        return collect(items, file: file, &issues)
    }

    private static func readFixtures(_ url: URL, file: String, _ issues: inout [CatalogIssue]) -> [FixtureSpec] {
        guard let data = try? Data(contentsOf: url) else {
            issues.append(CatalogIssue(file: file, message: "file not found or unreadable"))
            return []
        }
        let items: [Lossy<FixtureSpec>]
        if let list = try? decoder.decode([Lossy<FixtureSpec>].self, from: data) {
            items = list
        } else if let object = try? decoder.decode(FixtureObject.self, from: data) {
            items = object.fixtures
        } else {
            issues.append(CatalogIssue(file: file, message: "neither a JSON array nor {\"fixtures\": [...]}"))
            return []
        }
        return collect(items, file: file, &issues)
    }

    private static func collect<T: Decodable>(_ items: [Lossy<T>], file: String, _ issues: inout [CatalogIssue]) -> [T] {
        var out: [T] = []
        for (i, item) in items.enumerated() {
            if let value = item.value {
                out.append(value)
            } else {
                issues.append(CatalogIssue(file: file, message: "entry \(i) skipped: \(item.error ?? "unknown error")"))
            }
        }
        return out
    }
}
