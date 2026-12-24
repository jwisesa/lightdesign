import Foundation
import simd

/// Sun from date, time and place. nil in a scene = the manual sun.
public struct SunSetting: Codable, Equatable, Sendable {
    public var local = "2026-06-21T12:00"            // wall-clock time
    public var utcOffsetH = 0.0                      // daylight saving included; no time-zone database
    public var latitude = 51.5, longitude = -0.13    // north and east positive; example place, ASSUMED
    public var northDeg = 180.0                      // scene azimuth of true north; 180 = -Z
    public var sky = "clear"                         // clear, partly, overcast
    public static let skies = ["clear", "partly", "overcast"]
    public init() {}

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "GMT")!
        return c
    }
    /// The wall-clock time read as if it were GMT (for date pickers and scrubbing); nil if malformed.
    public var wallClock: Date? {
        let f = local.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        guard f.count == 5, (1900...2200).contains(f[0]), (1...12).contains(f[1]), (1...31).contains(f[2]),
              (0...23).contains(f[3]), (0...59).contains(f[4]) else { return nil }
        return Self.calendar.date(from: DateComponents(year: f[0], month: f[1], day: f[2], hour: f[3], minute: f[4]))
    }
    public mutating func setWallClock(_ date: Date) {
        let c = Self.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        local = String(format: "%04d-%02d-%02dT%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!)
    }
    public var utc: Date { (wallClock ?? SunSetting().wallClock!).addingTimeInterval(-utcOffsetH * 3600) }
    public var position: Sun.Position { Sun.position(utc: utc, lat: latitude, lon: longitude) }

    /// The computed sun and sky, in the manual sun's terms.
    public var outdoor: Outdoor {
        let p = position, e = Sun.illuminance(elevationDeg: p.elevationDeg, sky: sky)
        var o = Outdoor()
        o.sunAzimuthDeg = northDeg - p.azimuthDeg
        o.sunElevationDeg = p.elevationDeg
        (o.sunLux, o.skyLux) = (e.sunLux, e.skyLux)
        o.cctSun = Sun.cct(elevationDeg: p.elevationDeg)
        o.cctSky = sky == "clear" ? 7500 : 6500   // ASSUMED
        return o
    }
}

public enum Sun {
    public struct Position: Sendable {
        public var elevationDeg: Double      // refracted
        public var trueElevationDeg, azimuthDeg, declinationDeg, eqOfTimeMin: Double   // azimuth clockwise from north
    }

    /// NOAA Global Monitoring Laboratory solar calculator equations.
    public static func position(utc: Date, lat: Double, lon: Double) -> Position {
        func rad(_ d: Double) -> Double { d * .pi / 180 }
        func deg(_ r: Double) -> Double { r * 180 / .pi }
        let unix = utc.timeIntervalSince1970
        let T = (unix / 86400 + 2440587.5 - 2451545) / 36525
        let L0 = (280.46646 + T * (36000.76983 + T * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let M = rad(357.52911 + T * (35999.05029 - 0.0001537 * T))
        let e = 0.016708634 - T * (0.000042037 + 0.0000001267 * T)
        let C = sin(M) * (1.914602 - T * (0.004817 + 0.000014 * T)) + sin(2 * M) * (0.019993 - 0.000101 * T) + sin(3 * M) * 0.000289
        let node = rad(125.04 - 1934.136 * T)
        let apparent = rad(L0 + C - 0.00569 - 0.00478 * sin(node))
        let obliquity = rad(23 + (26 + (21.448 - T * (46.815 + T * (0.00059 - T * 0.001813))) / 60) / 60 + 0.00256 * cos(node))
        let decl = asin(sin(obliquity) * sin(apparent))
        let y = pow(tan(obliquity / 2), 2), l = rad(L0)
        let series = y * sin(2 * l) - 2 * e * sin(M) + 4 * e * y * sin(M) * cos(2 * l)
        let eqt = 4 * deg(series - 0.5 * y * y * sin(4 * l) - 1.25 * e * e * sin(2 * M))
        var minutes = (unix / 60).truncatingRemainder(dividingBy: 1440)
        if minutes < 0 { minutes += 1440 }
        var solar = (minutes + eqt + 4 * lon).truncatingRemainder(dividingBy: 1440)
        if solar < 0 { solar += 1440 }
        let hour = solar / 4 - 180, phi = rad(lat)
        func clamp(_ v: Double) -> Double { min(1, max(-1, v)) }
        let zenith = acos(clamp(sin(phi) * sin(decl) + cos(phi) * cos(decl) * cos(rad(hour))))
        let denominator = cos(phi) * sin(zenith)
        let a = abs(denominator) > 1e-9 ? deg(acos(clamp((sin(phi) * cos(zenith) - sin(decl)) / denominator))) : 0
        let azimuth = (hour > 0 ? a + 180 : 540 - a).truncatingRemainder(dividingBy: 360)
        let h = 90 - deg(zenith), t = tan(rad(h))
        // NOAA atmospheric refraction, arc seconds
        let refraction: Double
        if h > 85 { refraction = 0 }
        else if h > 5 { refraction = 58.1 / t - 0.07 / pow(t, 3) + 0.000086 / pow(t, 5) }
        else if h > -0.575 { refraction = 1735 + h * (-518.2 + h * (103.4 + h * (-12.79 + h * 0.711))) }
        else { refraction = -20.772 / t }
        return Position(elevationDeg: h + refraction / 3600, trueElevationDeg: h, azimuthDeg: azimuth, declinationDeg: deg(decl), eqOfTimeMin: eqt)
    }

    /// Kasten-Young 1989.
    public static func airMass(elevationDeg h: Double) -> Double {
        1 / (sin(h * .pi / 180) + 0.50572 * pow(h + 6.07995, -1.6364))
    }

    /// IES daylight availability (RP-21-1984). c = 0.210 for clear sky is confirmed (NBSIR 84-2859); the other
    /// constants are as commonly quoted, not checked against RP-21: ASSUMED. Twilight to -6 degrees: ASSUMED.
    public static func illuminance(elevationDeg h: Double, sky: String) -> (sunLux: Double, skyLux: Double) {
        let s = max(0, sin(h * .pi / 180))
        let skyLux = switch sky {
        case "partly": 300 + 45_000 * s
        case "overcast": 300 + 21_000 * s
        default: 800 + 15_500 * s.squareRoot()
        }
        guard h > 0 else { return (0, skyLux * max(0, 1 + h / 6)) }
        let c: Double? = sky == "overcast" ? nil : sky == "partly" ? 0.80 : 0.21
        return (c.map { 127_500 * exp(-$0 * airMass(elevationDeg: h)) } ?? 0, skyLux)
    }

    /// ASSUMED: no dataset found. Linear between these points.
    public static func cct(elevationDeg h: Double) -> Double {
        let table = [(0.0, 2000.0), (5, 3000), (15, 4000), (30, 5000), (45, 5500)]
        guard h > 0 else { return 2000 }
        for (a, b) in zip(table, table.dropFirst()) where h <= b.0 { return a.1 + (b.1 - a.1) * (h - a.0) / (b.0 - a.0) }
        return 5500
    }
}

public extension Room {
    /// Rectangles round the room that let the sun in: the windows first (8 at most), open doorways, missing walls and an open top.
    var apertures: [(origin: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>)] {
        var out = panes.prefix(8).map { w -> (origin: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>) in
            hole(w)
        }
        var top = height
        if walls != nil || !gaps.isEmpty {
            out += gaps.filter { !isInterior($0) }.map(hole)
            let outer = shell.pieces.filter(\.isOuter)
            if !isRoofed { top = outer.map { height(ofWall: $0.wall) }.max() ?? height }
            for p in outer {   // a wall taken out, and the gap over a low one
                let from = p.wild ? 0 : height(ofWall: p.wall), w = wallList[p.wall], d = w.direction
                guard top - from > 1e-3 else { continue }
                let a = w.middle + d * p.s0, u = d * (p.s1 - p.s0)
                out.append((SIMD3(a.x, from, a.y), SIMD3(u.x, 0, u.y), SIMD3(0, top - from, 0)))
            }
        }
        if !isRoofed { let b = bounds, s = b.max - b.min; out.append((SIMD3(b.min.x, top, b.min.y), SIMD3(s.x, 0, 0), SIMD3(0, 0, s.y))) }
        return out
    }

    private func hole(_ w: Window) -> (origin: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>) {
        let along = along(w.wall), up = SIMD3<Double>(0, w.heightM, 0)
        return (centre(of: w).position - along * (w.widthM / 2) - up / 2, along * w.widthM, up)
    }

    /// Does the ray from `p` toward the sun leave the room through an aperture? CPU twin of `sunGate`.
    func sunlit(_ p: SIMD3<Double>, toSun d: SIMD3<Double>) -> Bool {
        apertures.contains { a in
            let n = simd_cross(a.u, a.v), along = simd_dot(n, d)
            guard abs(along) > 1e-9 else { return false }
            let t = simd_dot(a.origin - p, n) / along
            guard t > 1e-4 else { return false }
            let q = p + d * t - a.origin
            let x = simd_dot(q, a.u) / simd_length_squared(a.u), y = simd_dot(q, a.v) / simd_length_squared(a.v)
            return x >= 0 && x <= 1 && y >= 0 && y <= 1
        }
    }
}

public extension SceneDocument {
    /// The scene as lit: with `sun` set, the four sun values, the colour temperatures and the window sky come
    /// from date and place. Never stored; the same document is returned without `sun`.
    var sunResolved: SceneDocument {
        guard let sun else { return self }
        var s = self
        let o = sun.outdoor
        if s.room.outdoor != nil {
            s.room.outdoor = o
        } else {
            s.room.daylight = o
            if !s.room.panes.isEmpty { s.room.skyLuminance = o.skyLux / .pi }   // uniform sky, ASSUMED
        }
        return s
    }
}
