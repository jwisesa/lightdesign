import Foundation
import simd

/// The location's mains. nil in a scene = these defaults.
public struct PowerSetting: Codable, Equatable, Sendable {
    public var volts = 220.0        // PLN nominal, Indonesia (default; user picks)
    public var circuitAmps = 16.0   // per circuit breaker; ASSUMED 16 A Schuko outlet
    public var powerFactor = 0.9    // ASSUMED typical LED driver with PFC (tungsten is 1.0, so amps read high there)
    public var loadFactor = 0.8     // ASSUMED continuous-load limit (common 80% practice; PUIL 2011 not checked)
    public var supplyVA: Double?    // the location's supply, e.g. a PLN 2200 VA house; nil = not checked
    public init() {}

    private enum Keys: String, CodingKey { case volts, circuitAmps, powerFactor, loadFactor, supplyVA }
    public init(from decoder: any Decoder) throws {   // a hand-written file may name only some of them
        let c = try decoder.container(keyedBy: Keys.self)
        func read(_ k: Keys, _ v: inout Double) throws { v = try c.decodeIfPresent(Double.self, forKey: k) ?? v }
        try read(.volts, &volts); try read(.circuitAmps, &circuitAmps)
        try read(.powerFactor, &powerFactor); try read(.loadFactor, &loadFactor)
        supplyVA = try c.decodeIfPresent(Double.self, forKey: .supplyVA)
    }
}

/// Load at full output: dimmers are ignored and switched-off lights count, they are still on the truck.
public enum Power {
    public static let wattsHelp = "`watts` from the fixture data (rated or maximum draw, as the source states; see source)"

    public struct Load: Equatable, Sendable {
        public var id: UUID; public var name: String
        public var watts: Double?           // nil = MISSING, never guessed
        public var amps: Double             // 0 when MISSING
        public var circuit: Int?            // 1-based; nil when MISSING
    }
    public struct Circuit: Equatable, Sendable {
        public var names: [String]
        public var watts = 0.0, amps = 0.0
        public var exceeds = false          // one light alone above the capacity
    }
    public struct Plan: Equatable, Sendable {
        public var setting: PowerSetting
        public var loads: [Load]            // in document order
        public var circuits: [Circuit]
        public var watts, amps, va: Double
        public var unknown: Int             // lights without watts

        private var circuitWord: String { circuits.count == 1 ? "circuit" : "circuits" }
        public var summary: String {
            String(format: "Total %.0f W · %.1f A at %g V · %d of %g A %@ (%.0f%%) · PF %g ASSUMED",
                   watts, amps, setting.volts, circuits.count, setting.circuitAmps, circuitWord, setting.loadFactor * 100, setting.powerFactor)
        }
        public var titleLine: String {
            String(format: "Power: %.0f W, %.1f A at %g V, %d %@ (ASSUMED PF %g, %.0f%% load)",
                   watts, amps, setting.volts, circuits.count, circuitWord, setting.powerFactor, setting.loadFactor * 100)
        }
        public var missingWarning: String? {
            unknown == 0 ? nil : "\(unknown) light\(unknown == 1 ? "" : "s") without watts: MISSING, not counted"
        }
        public var supplyWarning: String? {
            guard let supply = setting.supplyVA, va > supply else { return nil }
            return String(format: "Supply %.0f VA exceeded: %.0f VA needed. Generator ≥ %.1f kVA (ASSUMED 80%% loading)", supply, va, va / 0.8 / 1000)
        }
    }

    public static func plan(_ s: SceneDocument, _ c: Catalog) -> Plan {
        let set = s.power ?? PowerSetting()
        var loads = s.lights.map { l -> Load in
            let w = c.fixtures.first { $0.id == l.fixtureId }?.watts
            return Load(id: l.id, name: l.name, watts: w, amps: (w ?? 0) / (set.volts * set.powerFactor), circuit: nil)
        }
        // Neighbours around the room centre share a circuit, as a gaffer cables by area.
        func azimuth(_ i: Int) -> Double { atan2(s.lights[i].position.z, s.lights[i].position.x) }
        let order = loads.indices.filter { loads[$0].watts != nil }.sorted {
            (azimuth($0), loads[$0].name, loads[$0].id.uuidString) < (azimuth($1), loads[$1].name, loads[$1].id.uuidString)
        }
        // ponytail: next-fit, at most twice the optimal circuit count; first-fit decreasing if a gaffer asks for fewer circuits
        let capacity = set.circuitAmps * set.loadFactor
        var circuits: [Circuit] = []
        for i in order {
            let a = loads[i].amps
            if circuits.last.map({ $0.exceeds || $0.amps + a > capacity + 1e-9 }) ?? true { circuits.append(Circuit(names: [])) }
            let n = circuits.count - 1
            circuits[n].names.append(loads[i].name)
            circuits[n].watts += loads[i].watts!
            circuits[n].amps += a
            circuits[n].exceeds = a > capacity
            loads[i].circuit = n + 1
        }
        let watts = loads.reduce(0) { $0 + ($1.watts ?? 0) }
        return Plan(setting: set, loads: loads, circuits: circuits, watts: watts, amps: loads.reduce(0) { $0 + $1.amps },
                    va: watts / set.powerFactor, unknown: loads.filter { $0.watts == nil }.count)
    }
}
