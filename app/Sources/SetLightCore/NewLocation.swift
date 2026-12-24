import CoreGraphics
import Foundation
import simd

public extension LocationPreset {
    /// A bare room from the user's own measurements. Openings are fitted onto their walls.
    static func custom(name: String, room: Room) -> LocationPreset {
        var r = room
        let openings = (r.windows ?? []).map(r.fitted)
        (r.windows, r.skyLuminance, r.cyc, r.cycColor, r.outdoor, r.daylight, r.invisible) = (nil, nil, nil, nil, nil, nil, nil)
        return LocationPreset(id: "user-" + UUID().uuidString.lowercased(), name: name,
                              note: "Your measurements. Reflectances and colours are estimates.",
                              room: r, windows: openings, props: [], actor: [0, 0])
    }
}

public extension SceneDocument {
    /// Walls, openings, finishes, furniture, cyc, sky and sun, to load again later. Lights, camera and people are not in it.
    func savedSet(name: String) -> LocationPreset {
        var p = LocationPreset(id: "user-" + UUID().uuidString.lowercased(), name: name, note: "Your saved set.", room: room, windows: room.windows ?? [], props: [])
        p.room.daylight = nil
        (p.pieces, p.sun, p.environment) = (props ?? [], sun, environment)
        let keys = Set((props ?? []).map { Selection.prop($0.id).key } + room.wallList.map { Selection.wall($0.id).key })
        p.names = names?.filter { keys.contains($0.key) }
        return p
    }
}

/// The user's saved locations and sets, one JSON array outside the data folder.
public enum UserLocations {
    public static let url = URL.applicationSupportDirectory.appending(path: "SetLight/locations.json")

    /// Empty when there is no file. Throws on an unreadable one.
    public static func load(_ url: URL = url) throws -> [LocationPreset] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([LocationPreset].self, from: Data(contentsOf: url)).map {
            var scene = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
            var p = $0
            // through the limits together: a dropped wall takes its openings along
            scene.room = p.room
            scene.room.windows = p.windows
            scene.props = p.pieces?.map { var q = $0; if let s = q.scale, !PropInstance.scaleRange.contains(s) { q.scale = nil }; return q }
            (scene.sun, scene.environment) = (p.sun, p.environment)
            SceneFile.clamp(&scene)
            (p.pieces, p.sun, p.environment) = (scene.props, scene.sun, scene.environment)
            p.windows = scene.room.windows ?? []
            scene.room.windows = $0.room.windows
            p.room = scene.room
            if p.pieces == nil { p.windows = p.windows.map(p.room.fitted) }
            return p
        }
    }

    /// Adds `preset`, replacing one of the same name. A file that cannot be read is left alone.
    @discardableResult
    public static func save(_ preset: LocationPreset, to url: URL = url) throws -> [LocationPreset] {
        let all = try load(url).filter { $0.name != preset.name } + [preset]
        try write(all, to: url)
        return all
    }

    public static func delete(_ id: String, from url: URL = url) throws {
        try write(load(url).filter { $0.id != id }, to: url)
    }

    private static func write(_ all: [LocationPreset], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(all).write(to: url, options: .atomic)
    }
}

/// The eyedropper over the reference photo.
public enum PhotoSample {
    /// 0...1 position in a picture shown aspect-fit and centred in `view`; nil in the bars.
    public static func unit(_ p: CGPoint, view: CGSize, image: CGSize) -> CGPoint? {
        guard view.width > 0, view.height > 0, image.width > 0, image.height > 0 else { return nil }
        let k = min(view.width / image.width, view.height / image.height)
        let w = image.width * k, h = image.height * k
        let u = CGPoint(x: (p.x - (view.width - w) / 2) / w, y: (p.y - (view.height - h) / 2) / h)
        return (0...1).contains(u.x) && (0...1).contains(u.y) ? u : nil
    }

    /// Mean linear sRGB of a patch up to 5 x 5 px around a 0...1 position (origin top left).
    public static func colour(_ image: CGImage, at u: CGPoint) -> SIMD3<Double>? {
        let patch = CGRect(x: Int(u.x * Double(image.width)) - 2, y: Int(u.y * Double(image.height)) - 2, width: 5, height: 5)
        var px = [UInt8](repeating: 0, count: 4)
        guard let crop = image.cropping(to: patch), let space = CGColorSpace(name: CGColorSpace.sRGB),
              px.withUnsafeMutableBytes({ raw -> Bool in
                  guard let c = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                  c.interpolationQuality = .medium
                  c.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                  return true
              }) else { return nil }
        let l = px.prefix(3).map { b -> Double in
            let v = Double(b) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return SIMD3(l[0], l[1], l[2])
    }
}
