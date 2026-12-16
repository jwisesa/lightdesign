import Foundation
import simd

/// One entry of data/stands.json. A null stays nil; geometry then uses assumed sizes.
public struct Stand: Decodable, Hashable, Sendable, Identifiable {
    public var id, name, kind: String          // kind: cStand, combo, boom
    public var minHeightM, maxHeightM, footprintM, armMinM, armLengthM, maxLoadKg, weightKg: Double?
    public var sourceUrl, accessed, status, note: String?

    /// Leg-tip circle diameter. Assumed when the data has none: combo 1.2 m, others 0.9 m.
    public var footprint: Double { footprintM ?? (kind == "combo" ? 1.2 : 0.9) }
    public var isBoom: Bool { kind == "boom" }
    public func height(_ head: Double) -> Double { min(max(head, minHeightM ?? 0), maxHeightM ?? .infinity) }
    public func outOfRange(_ head: Double) -> Bool { abs(height(head) - head) > 0.001 }
}

public extension Catalog {
    /// The chosen stand; without one, the first entry of the light's old stand kind.
    func stand(for l: LightInstance) -> Stand? {
        guard l.stand != .none else { return nil }
        if let s = stands.first(where: { $0.id == l.standId }) { return s }
        return stands.first { $0.kind == (l.stand == .comboStand ? "combo" : "cStand") }
    }
}

public extension Catalog {
    /// Holds the light at a height its stand can really reach. A boom has no riser of its own, so it borrows the first C-stand's (ASSUMED).
    func clampToStand(_ l: inout LightInstance) {
        guard var s = stand(for: l) else { return }
        if s.isBoom, let c = stands.first(where: { $0.kind == "cStand" }) { (s.minHeightM, s.maxHeightM) = (c.minHeightM, c.maxHeightM) }
        let drop = -Double(FixtureShape.standPoint(fixtures.first { $0.id == l.fixtureId }, tiltDeg: 0).y)
        l.position.y = s.height(l.position.y - drop) + drop
    }
}

public extension LightInstance {
    /// Horizontal boom reach. Assumed 1 m until set; limited by the arm's length.
    func boomArm(_ s: Stand) -> Double { min(max(boomArmM ?? 1, 0.1), s.armLengthM ?? 2) }
}

