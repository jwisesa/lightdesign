import Foundation
import simd

/// One entry of data/stands.json. A null stays nil; geometry then uses assumed sizes.
public struct Stand: Decodable, Hashable, Sendable, Identifiable {
    public var id, name, kind: String          // kind: cStand, combo, boom
    public var minHeightM, maxHeightM, footprintM, armLengthM, maxLoadKg, weightKg: Double?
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

public extension LightInstance {
    /// Horizontal boom reach. Assumed 1 m until set; limited by the arm's length.
    func boomArm(_ s: Stand) -> Double { min(max(boomArmM ?? 1, 0.1), s.armLengthM ?? 2) }
}
