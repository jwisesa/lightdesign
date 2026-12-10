import Foundation
import simd

/// One entry of data/modifiers.json. A null in the data stays nil and is never filled in.
public struct Modifier: Decodable, Hashable, Sendable, Identifiable {
    public var id, name, type, category: String
    public var fits: [String]?          // nil = "any"; otherwise mount substrings
    public var faceM: [Double]?
    public var transmission, gridDeg, beamDeg, miredShift, reflectance: Double?
    public var datasheetNames: [String]
    public var fixtureIds: [String]?
    public var beamDegByFixture: [String: Double]?
    public var frameOnly: Bool?
    public var brand, sourceUrl, accessed, note: String?
    public var confidence: String       // datasheet, third_party, assumed

    private enum Keys: String, CodingKey {
        case id, name, type, category, fits, faceM, transmission, gridDeg, beamDeg, miredShift, reflectance
        case datasheetNames, fixtureIds, beamDegByFixture, frameOnly, brand, sourceUrl, accessed, note, confidence
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func opt<T: Decodable>(_ k: Keys) throws -> T? { try c.decodeIfPresent(T.self, forKey: k) }
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        type = try c.decode(String.self, forKey: .type)
        category = try opt(.category) ?? type
        if (try? c.decode(String.self, forKey: .fits)) == "any" { fits = nil } else { fits = try opt(.fits) ?? [] }
        faceM = try opt(.faceM)
        if let f = faceM, f.count != 2 || !f.allSatisfy({ $0 > 0 && $0 < 20 }) { faceM = nil }
        transmission = try opt(.transmission); gridDeg = try opt(.gridDeg); beamDeg = try opt(.beamDeg)
        miredShift = try opt(.miredShift); reflectance = try opt(.reflectance)
        datasheetNames = try opt(.datasheetNames) ?? []
        fixtureIds = try opt(.fixtureIds); beamDegByFixture = try opt(.beamDegByFixture); frameOnly = try opt(.frameOnly)
        brand = try opt(.brand); sourceUrl = try opt(.sourceUrl); accessed = try opt(.accessed); note = try opt(.note)
        confidence = try opt(.confidence) ?? "assumed"
    }
}

public extension Modifier {
    /// A free-standing frame, flag or board that can be placed on the set.
    var isGrip: Bool { ["frame", "flag", "board"].contains(type) && fits == nil && faceM != nil }
    /// Goes on a light (head or gel holder).
    var isForLight: Bool { !["frame", "board"].contains(type) && !isGrip && frameOnly != true }

    func fits(_ f: FixtureSpec) -> Bool {
        guard let fits else { return true }
        if fixtureIds?.contains(f.id) == true { return true }
        let mount = f.mount?.lowercased() ?? ""
        return fits.contains { mount.contains($0.lowercased()) }
    }

    /// Photometry rows of `f` measured with this modifier.
    func rows(_ f: FixtureSpec) -> [PhotometryPoint] {
        let names = Set(datasheetNames.map { $0.lowercased() })
        return (f.photometry ?? []).filter { names.contains(($0.modifier ?? "").lowercased()) && $0.lux > 0 && $0.distanceM > 0 }
    }

    enum Support: Equatable, Sendable { case datasheet, derived, notSimulated(String) }

    /// What the renderer can honestly do with this on a given fixture.
    func support(_ f: FixtureSpec) -> Support {
        if !rows(f).isEmpty { return .datasheet }
        switch type {
        case "gel": return transmission == nil ? .notSimulated("no published transmission") : .derived
        case "softbox": return faceM != nil && transmission != nil ? .derived : .notSimulated("no datasheet row and no face size and transmission")
        case "grid": return gridDeg != nil && transmission != nil ? .derived : .notSimulated("no datasheet row and no grid angle and transmission")
        default: return .notSimulated("\(type) without a datasheet row is not yet simulated")
        }
    }

    enum GripEffect: Equatable, Sendable {
        case flag                   // blocks light
        case board(Double)          // reflectance
        case frame(Double)          // transmission, diffusing
        case net(Double)            // transmission, light keeps its direction
        case inert(String)          // drawn only; the reason
    }

    var gripEffect: GripEffect {
        switch type {
        case "board": reflectance.map { .board($0) } ?? .inert("no reflectance value")
        case "flag", "frame":
            if category == "flag" { .flag }
            else if let t = transmission, t > 0 { category == "net" ? .net(t) : .frame(t) }
            else { .inert("no transmission value") }
        default: .inert("not a frame, flag or board")
        }
    }

    var confidenceLabel: String { confidence.replacingOccurrences(of: "_", with: " ").uppercased() }
}

/// A frame, flag or board standing on the set. `yawDeg` and `tiltDeg` aim its front face, like a light.
public struct GripInstance: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID(); public var modifierId: String
    public var position: SIMD3<Double>; public var yawDeg, tiltDeg: Double
    public var sizeM: [Double]
    public init(id: UUID = UUID(), modifierId: String, position: SIMD3<Double>, yawDeg: Double = 0, tiltDeg: Double = 0, sizeM: [Double]) {
        (self.id, self.modifierId, self.position, self.yawDeg, self.tiltDeg, self.sizeM) = (id, modifierId, position, yawDeg, tiltDeg, sizeM)
    }
    public var size: SIMD2<Double> {
        sizeM.count == 2 && sizeM.allSatisfy({ $0 > 0 }) ? SIMD2(sizeM[0], sizeM[1]) : SIMD2(1, 1)
    }
    /// Front normal, width axis, height axis.
    public var basis: (normal: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>) {
        let n = ViewMath.forward(yawDeg: yawDeg, tiltDeg: tiltDeg), a = yawDeg * .pi / 180
        let u = SIMD3(cos(a), 0, sin(a))
        return (n, u, simd_cross(u, n))
    }
}

/// One stand under a frame, flag or board.
public struct GripSupport: Equatable, Sendable {
    public var base, top: SIMD3<Double>
    public var stand: Stand?
    public var kind: StandKind
    public var arm: Bool                    // grip head and 40" arm toward the grip
    /// Leg-tip circle diameter; without data C-stand 0.9 m, combo 1.2 m (ASSUMED).
    public var footprint: Double { stand?.footprint ?? (kind == .comboStand ? 1.2 : 0.9) }
    public var footprintIsDatasheet: Bool { stand?.footprintM != nil && stand?.status == "datasheet" }
}

public extension GripInstance {
    static let armLength = 1.016

    /// How far along the width axis the one C-stand holds this grip; nil on two stands or flat on the floor.
    var armOffset: Double? { position.y > 0.15 && max(size.x, size.y) <= 1.9 ? size.x / 2 + 0.1 : nil }
    /// What the grip swings around: the stand's head, or its own centre without a single stand.
    var hinge: SIMD3<Double> { armOffset.map { position + basis.u * $0 } ?? position }

    /// Pans about the hinge, so the stand stays where it stands.
    mutating func turn(to yaw: Double) {
        let pivot = hinge
        yawDeg = yaw
        if let d = armOffset { position = pivot - basis.u * d }
    }
    /// The one rule for what holds a grip up (ASSUMED rigging), used by the mesh, the plan and the equipment list.
    func supports(_ c: Catalog) -> [GripSupport] {
        let u = basis.u
        guard position.y > 0.15 else { return [] }   // lying on the floor
        let big = max(size.x, size.y) > 1.9          // 8×8 and up: a combo on each side
        let kind: StandKind = big ? .comboStand : .cStand
        let stand = c.stands.first { $0.kind == (big ? "combo" : "cStand") }
        let offsets = big ? [-(size.x / 2 + 0.05), size.x / 2 + 0.05] : [size.x / 2 + 0.1]
        return offsets.map { d in
            let top = position + u * d
            return GripSupport(base: SIMD3(top.x, 0, top.z), top: top, stand: stand, kind: kind, arm: !big)
        }
    }
}

/// A grip as the renderer needs it.
public struct GripSurface: Sendable {
    public var id: UUID
    public var centre, normal, du, dv: SIMD3<Float>   // du, dv: full width and height
    public var effect: Modifier.GripEffect
    public init(id: UUID, centre: SIMD3<Float>, normal: SIMD3<Float>, du: SIMD3<Float>, dv: SIMD3<Float>, effect: Modifier.GripEffect) {
        (self.id, self.centre, self.normal, self.du, self.dv, self.effect) = (id, centre, normal, du, dv, effect)
    }

    /// What the shader needs to dim light through a net: centre and transmission, normal, then each unit axis with its half size.
    public var net: [SIMD4<Float>]? {
        guard case .net(let t) = effect else { return nil }
        let w = simd_length(du), h = simd_length(dv)
        return [SIMD4(centre, Float(t)), SIMD4(normal, 0), SIMD4(du / w, w / 2), SIMD4(dv / h, h / 2)]
    }

    /// The panel a board or frame becomes once `eLux` (rgb) falls on the face looking along `from`.
    /// A board re-emits ρ·E·A/π on that side, a frame T·E·A/π on the far side.
    public func emitter(eLux: SIMD3<Float>, from side: Float) -> RenderLight? {
        let k: Float, out: Float
        switch effect {
        case .board(let r): guard side > 0 else { return nil }; (k, out) = (Float(r), side)
        case .frame(let t): (k, out) = (Float(t), -side)
        default: return nil
        }
        let lum = simd_dot(eLux, [0.2126, 0.7152, 0.0722])
        guard lum > 1e-3 else { return nil }
        let area = simd_length(du) * simd_length(dv)
        return RenderLight(id: id, kind: .panel, position: centre + normal * (0.01 * out), direction: normal * out,
                           candela: k * lum * area / .pi, beamDeg: 110, rgb: eLux / lum,
                           panelSizeM: SIMD2(simd_length(du), simd_length(dv)), castsShadows: true)
    }
}

public extension GripInstance {
    /// As pictured in the catalog: front toward +z, bottom edge 0.2 m up.
    static func sample(_ m: Modifier) -> GripInstance? {
        m.faceM.map { GripInstance(modifierId: m.id, position: SIMD3(0, $0[1] / 2 + 0.2, 0), yawDeg: 180, sizeM: $0) }
    }
}

public extension Catalog {
    func modifier(_ id: String) -> Modifier? { modifiers.first { $0.id == id } }
    func gripName(_ g: GripInstance) -> String { modifier(g.modifierId)?.name ?? g.modifierId }
}

public extension SceneDocument {
    var visibleGrips: [GripInstance] { (grip ?? []).filter { !isHidden(.grip($0.id)) } }
    func gripItem(_ id: UUID) -> GripInstance? { grip?.first { $0.id == id } }

    mutating func updateGrip(_ id: UUID, _ change: (inout GripInstance) -> Void) {
        guard let i = grip?.firstIndex(where: { $0.id == id }) else { return }
        change(&grip![i])
    }

    /// Over the floor point, facing `target`. Returns nil for a modifier that cannot be placed.
    mutating func addGrip(_ m: Modifier, at floor: SIMD3<Double>, facing target: SIMD3<Double>) -> UUID? {
        guard m.isGrip, let f = m.faceM else { return nil }
        let p = SIMD3(floor.x, max(f[1] / 2 + 0.2, 1.4), floor.z)   // assumed starting height
        let g = GripInstance(modifierId: m.id, position: p, yawDeg: ViewMath.angles(from: p, to: target).yaw, sizeM: f)
        grip = (grip ?? []) + [g]
        return g.id
    }

    mutating func duplicateGrip(_ id: UUID) -> UUID? {
        guard let i = grip?.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = grip![i]
        copy.id = UUID()
        copy.position.x += 0.3
        grip!.insert(copy, at: i + 1)
        if let name = names?[Selection.grip(id).key] { names?[Selection.grip(copy.id).key] = name }
        if isHidden(.grip(id)) { toggleHidden(.grip(copy.id)) }
        return copy.id
    }

    mutating func deleteGrip(_ id: UUID) {
        if isHidden(.grip(id)) { toggleHidden(.grip(id)) }
        names?[Selection.grip(id).key] = nil
        if names?.isEmpty == true { names = nil }
        grip?.removeAll { $0.id == id }
        if grip?.isEmpty == true { grip = nil }
    }

    func gripSurfaces(_ c: Catalog) -> [GripSurface] {
        visibleGrips.map { g in
            let b = g.basis, s = g.size
            return GripSurface(id: g.id, centre: ViewMath.f3(g.position), normal: ViewMath.f3(b.normal),
                               du: ViewMath.f3(b.u * s.x), dv: ViewMath.f3(b.v * s.y),
                               effect: c.modifier(g.modifierId)?.gripEffect ?? .inert("not in the catalog"))
        }
    }

    /// More than 8 shadowed emitters (lights, windows, boards, frames): the rest render without shadows.
    func shadowOverflow(_ c: Catalog) -> Int {
        let direct = Photometry.renderLights(self, c).filter { $0.castsShadows && $0.candela > 0 }.count
        let bouncing = gripSurfaces(c).filter { switch $0.effect { case .board, .frame: true; default: false } }.count
        return max(0, direct + bouncing - 8)
    }
}

public extension LightInstance {
    /// Put a modifier or gel on, or take it off. One front attachment and one grid at a time; gels stack.
    mutating func toggle(_ m: Modifier, in c: Catalog) {
        if m.type == "gel" {
            var g = gelIds ?? []
            if let i = g.firstIndex(of: m.id) { g.remove(at: i) } else { g.append(m.id) }
            gelIds = g.isEmpty ? nil : g
            return
        }
        var list = modifierIds ?? []
        if let i = list.firstIndex(of: m.id) {
            list.remove(at: i)
        } else {
            let grid = m.type == "grid"
            list.removeAll { (c.modifier($0)?.type == "grid") == grid }
            // head outward: the grid is always last
            if grid { list.append(m.id) } else { list.insert(m.id, at: 0) }
        }
        modifierIds = list.isEmpty ? nil : list
    }
}

public extension LightInstance {
    /// Another fixture on the same head: position, aim, name, dimmer and stand stay; CCT is brought into range.
    /// Returns what had to go, in words, so the UI can say so.
    mutating func swap(to f: FixtureSpec, in c: Catalog) -> [String] {
        var dropped: [String] = []
        let old = c.fixtures.first { $0.id == fixtureId }
        fixtureId = f.id
        func fitting(_ ids: [String]?) -> [String]? {
            let kept = (ids ?? []).filter { id in
                guard let m = c.modifier(id) else { return true }   // unknown to the catalog: leave it, as loading does
                var ok = m.isForLight && m.fits(f)
                if case .notSimulated = m.support(f), m.type != "gel" { ok = false }
                if !ok { dropped.append(m.name) }
                return ok
            }
            return kept.isEmpty ? nil : kept
        }
        modifierIds = fitting(modifierIds)
        gelIds = fitting(gelIds)
        if let k = cctK {
            let range = Photometry.cctRange(f)
            cctK = min(max(k, range.lowerBound), range.upperBound)
            if cctK != k { dropped.append("CCT \(Int(k)) K (now \(Int(cctK!)) K)") }
        }
        if hsi != nil, f.hsi != true { hsi = nil; dropped.append("HSI colour") }
        if tintGM != nil, f.gmTint != true { tintGM = nil; dropped.append("G/M tint") }
        if candelaOverride != nil { candelaOverride = nil; dropped.append("assumed candela") }
        if beamDegOverride != nil, old.map({ FixtureKind(kindString: $0.kind) }) != FixtureKind(kindString: f.kind) {
            beamDegOverride = nil
            dropped.append("beam override")
        }
        return dropped
    }
}
