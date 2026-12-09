import Foundation
import Testing
import simd
@testable import SetLightCore

private let data = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("data")
private let catalog = Catalog.load(dataDir: data)

private func scene(_ lights: [LightInstance]) -> SceneDocument {
    var s = SceneDocument(camera: CameraRig(bodyId: "", sensorMode: "", lensId: ""))
    s.lights = lights
    return s
}
private func light(_ fixture: String, _ name: String, x: Double = 1, z: Double = 0) -> LightInstance {
    LightInstance(fixtureId: fixture, name: name, position: [x, 2, z])
}

/// Minimal RFC 4180 reader.
private func parse(_ text: String) -> [[String]] {
    var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
    var i = text.unicodeScalars.makeIterator(), pending: Unicode.Scalar?
    while let ch = pending ?? i.next() {
        pending = nil
        if quoted {
            if ch != "\"" { field.unicodeScalars.append(ch); continue }
            let next = i.next()
            if next == "\"" { field += "\"" } else { quoted = false; pending = next }
        } else if ch == "\"" { quoted = true }
        else if ch == "," { row.append(field); field = "" }
        else if ch == "\n" { row.append(field); rows.append(row); (row, field) = ([], "") }
        else if ch != "\r" { field.unicodeScalars.append(ch) }
    }
    return rows
}

@Test func defaultSceneDrawsNineHundredWatts() throws {
    let p = Power.plan(SceneFile.defaultScene(catalog), catalog)
    #expect(abs(p.loads[0].amps - 2.525) <= 0.001 && abs(p.loads[1].amps - 2.020) <= 0.001)
    #expect(p.watts == 900 && abs(p.amps - 4.545) <= 0.001 && abs(p.va - 1000) <= 0.001)
    #expect(p.circuits.count == 1 && p.unknown == 0 && p.supplyWarning == nil)
    #expect(p.summary == "Total 900 W · 4.5 A at 220 V · 1 of 16 A circuit (80%) · PF 0.9 ASSUMED")
    #expect(p.titleLine == "Power: 900 W, 4.5 A at 220 V, 1 circuit (ASSUMED PF 0.9, 80% load)")
}

@Test func circuitsFillByNeighbourAndFlagAnOversizedLight() {
    let c = Catalog(fixtures: [FixtureSpec(id: "k12", brand: "T", model: "12", kind: "spot", watts: 1200),
                               FixtureSpec(id: "k30", brand: "T", model: "30", kind: "spot", watts: 3000)])
    var s = scene((0..<4).map { light("k12", "L\($0)", x: cos(Double($0)), z: sin(Double($0))) })
    s.power = PowerSetting()
    s.power!.powerFactor = 1
    var p = Power.plan(s, c)
    #expect(p.loads.allSatisfy { abs($0.amps - 5.4545) < 0.0001 })
    #expect(p.circuits.map(\.names) == [["L0", "L1"], ["L2", "L3"]] && !p.circuits.contains(where: \.exceeds))
    s.lights.append(light("k30", "Big", x: -1, z: -0.1))
    s.power!.supplyVA = 2200
    p = Power.plan(s, c)
    let big = p.circuits.filter(\.exceeds)
    #expect(big.count == 1 && big[0].names == ["Big"] && abs(big[0].amps - 13.636) < 0.001)
    #expect(p.supplyWarning == "Supply 2200 VA exceeded: 7800 VA needed. Generator ≥ 9.8 kVA (ASSUMED 80% loading)")
}

@Test func missingWattsAreNotGuessed() {
    let c = Catalog(fixtures: [FixtureSpec(id: "none-w", brand: "T", model: "N", kind: "spot")])
    let s = scene([light("none-w", "A")])
    let p = Power.plan(s, c)
    #expect(p.unknown == 1 && p.watts == 0 && p.circuits.isEmpty && p.loads[0].circuit == nil)
    #expect(p.missingWarning == "1 light without watts: MISSING, not counted")
    let row = parse(Equipment.csv(s, c)).first { $0[0] == "Lighting" }
    #expect(row?[5] == "MISSING" && row?[3] == "")
}

@Test func equipmentCsvRoundTripsAndMerges() {
    let s = scene([light("aputure-storm-400x", "Key, \"hard\""), light("aputure-storm-400x", "Back\nline")])
    let rows = parse(Equipment.csv(s, catalog))
    #expect(rows[0] == Equipment.headers && rows.allSatisfy { $0.count == 7 })
    #expect(rows.contains { $0[1].contains("Key, \"hard\"") && $0[1].contains("Back\nline") })
    let lights = rows.filter { $0[0] == "Lighting" }
    #expect(lights.count == 1 && lights[0][2] == "2" && lights[0][3] == "400" && lights[0][4] == "800")
    let lines = Equipment.list(s, catalog)
    #expect(lines.first { $0.item == "Sandbag" }?.qty == 2 && lines.first { $0.item.hasPrefix("Stinger") }?.qty == 2)
}

@Test func powerSettingIsOptionalAndClamped() throws {
    var s = SceneFile.defaultScene(catalog)
    #expect(!String(decoding: SceneFile.encode(s), as: UTF8.self).contains("\"power\""))
    s.power = PowerSetting()
    (s.power!.volts, s.power!.supplyVA) = (230, 2200)
    #expect(try SceneFile.decode(SceneFile.encode(s)) == s)
    s.power!.volts = 5
    #expect(try SceneFile.decode(SceneFile.encode(s)).power?.volts == 90)
}

@Test func performancePowerAndEquipmentForSixtyLights() {
    let s = scene((0..<60).map { light("aputure-storm-400x", "L\($0)", x: cos(Double($0)), z: sin(Double($0))) })
    var best = Double.infinity
    for _ in 0..<20 {
        let t = Date()
        _ = Power.plan(s, catalog)
        _ = Equipment.list(s, catalog)
        best = min(best, -t.timeIntervalSinceNow * 1000)
    }
    print("power + equipment, 60 lights: \(best) ms")
    #expect(best < 2)
}
