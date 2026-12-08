import Foundation
import Testing
import simd
@testable import SetLightCore

private func utc(_ text: String) -> Date {
    var s = SunSetting()
    s.local = text
    return s.utc
}

@Test func noaaPositions() {
    // lat, lon, UTC, elevation, refracted, azimuth, declination
    let table: [(Double, Double, String, Double, Double, Double, Double)] = [
        (-6.2088, 106.8456, "2026-12-21T05:00", 72.623, 72.628, 187.275, -23.436),
        (51.5074, -0.1278, "2026-06-21T12:00", 61.927, 61.936, 178.862, 23.438),
        (51.5074, -0.1278, "2026-12-21T09:00", 5.456, 5.606, 139.645, -23.437),
        (34.0522, -118.2437, "2026-03-20T22:00", 45.990, 46.006, 225.898, 0.121),
        (69.6492, 18.9553, "2026-06-21T23:00", 3.120, 3.343, 3.192, 23.437),
        (-33.8688, 151.2093, "2026-09-23T02:00", 56.038, 56.049, 354.488, -0.030),
    ]
    for (lat, lon, time, e, refracted, az, decl) in table {
        let p = Sun.position(utc: utc(time), lat: lat, lon: lon)
        #expect(abs(p.trueElevationDeg - e) < 0.05 && abs(p.elevationDeg - refracted) < 0.05, "\(time) \(p)")
        #expect(abs(p.azimuthDeg - az) < 0.05 && abs(p.declinationDeg - decl) < 0.05, "\(time) \(p)")
    }
    var london = SunSetting()
    (london.local, london.latitude, london.longitude) = ("2026-06-21T12:00", 51.5074, -0.1278)
    #expect(simd_distance(london.outdoor.toSun, [0.0093, 0.8824, 0.4704]) < 0.001)
    london.utcOffsetH = 1
    london.local = "2026-06-21T13:00"
    #expect(simd_distance(london.outdoor.toSun, [0.0093, 0.8824, 0.4704]) < 0.001)
}

@Test func daylightIlluminance() {
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 0.005 * b }
    #expect(near(Sun.airMass(elevationDeg: 30), 1.9943))
    for (h, klx) in [(10.0, 39.45), (30, 83.87), (45, 94.77), (60, 100.06), (90, 103.36)] {
        #expect(near(Sun.illuminance(elevationDeg: h, sky: "clear").sunLux, klx * 1000), "\(h)")
    }
    #expect(near(Sun.illuminance(elevationDeg: 30, sky: "clear").skyLux, 11_760))
    #expect(near(Sun.illuminance(elevationDeg: 90, sky: "clear").skyLux, 16_300))
    #expect(near(Sun.illuminance(elevationDeg: 30, sky: "partly").sunLux, 25_860))
    #expect(near(Sun.illuminance(elevationDeg: 30, sky: "partly").skyLux, 22_800))
    #expect(near(Sun.illuminance(elevationDeg: 30, sky: "overcast").skyLux, 10_800))
    #expect(Sun.illuminance(elevationDeg: 30, sky: "overcast").sunLux == 0)
    #expect(Sun.illuminance(elevationDeg: -3, sky: "clear") == (0, 400))
    #expect(Sun.illuminance(elevationDeg: -7, sky: "clear") == (0, 0))
    #expect(Sun.cct(elevationDeg: 10) == 3500 && Sun.cct(elevationDeg: 70) == 5500)
}

private func bedroom() -> Room {
    var r = Room(width: 4, depth: 3.6, height: 2.6, hasCeiling: true)
    r.windows = [Window(wall: 0, centerM: 0.2, sillM: 0.9, widthM: 1, heightM: 1.5)]
    return r
}

@Test func sunThroughApertures() {
    let r = bedroom(), to = simd_normalize(SIMD3<Double>(-1, 1, 0))
    #expect(r.apertures.count == 1)
    #expect(r.sunlit([-0.5, 0, 0.2], toSun: to))
    #expect(!r.sunlit([0.5, 0, 0.2], toSun: to))
    #expect(!r.sunlit([-0.5, 0, 1.0], toSun: to))
    var open = r
    open.hasCeiling = false
    #expect(open.apertures.count == 2 && open.sunlit([0.5, 0, 0.2], toSun: [0, 1, 0]))
}

@Test func sunSceneSavesAndResolves() throws {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.room = bedroom()
    #expect(s.sunResolved == s)
    #expect(!String(decoding: SceneFile.encode(s), as: UTF8.self).contains("\"sun\""))
    s.sun = SunSetting()
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    let lit = s.sunResolved
    #expect(lit.sunResolved == lit)
    #expect(lit.room.skyLuminance == s.sun!.outdoor.skyLux / .pi && lit.room.daylight != nil)
    // the sun and one window
    #expect(Photometry.renderLights(s, Catalog()).count == 2)
    var wild = s
    (wild.sun!.latitude, wild.sun!.sky, wild.sun!.local) = (400, "green", "never")
    let back = try SceneFile.decode(SceneFile.encode(wild)).sun
    #expect(back?.latitude == 90 && back?.sky == "clear" && back?.local == SunSetting().local)
}
