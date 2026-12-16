import Foundation

/// What goes on the truck. Everything in the scene counts, switched off or not.
public enum Equipment {
    public struct Line: Equatable, Sendable {
        public var category, item: String
        public var qty: Int
        public var wattsEach: Double?
        public var basis, note: String
    }

    public static let headers = ["Category", "Item", "Qty", "Watts each", "Watts total", "Basis", "Notes"]

    public static func list(_ s: SceneDocument, _ c: Catalog) -> [Line] {
        var out: [Line] = []
        /// Identical items become one line with a count.
        func add(_ category: String, _ item: String, _ qty: Int = 1, watts: Double? = nil, basis: String = "", note: String = "") {
            if let i = out.firstIndex(where: { $0.category == category && $0.item == item && $0.basis == basis && $0.note == note && $0.wattsEach == watts }) {
                out[i].qty += qty
            } else if qty > 0 {
                out.append(Line(category: category, item: item, qty: qty, wattsEach: watts, basis: basis, note: note))
            }
        }
        func label(_ status: String?) -> String { (status ?? "assumed").replacingOccurrences(of: "_", with: " ").uppercased() }

        for i in 0..<s.cameraCount {
            var one = s
            one.selectCamera(i)
            if let body = c.body(one.camera) {
                add("Camera", "\(body.brand) \(body.model), \(one.camera.sensorMode)")
            }
            if let lens = c.lens(one.camera) {
                add("Camera", "\(lens.name.hasPrefix(lens.brand) ? lens.name : "\(lens.brand) \(lens.name)"), \(Int(one.camera.focalMm.rounded())) mm", basis: lens.focalsAssumed ? "ASSUMED" : "")
            }
            switch one.camera.supportKind {
            case .tripod: add("Camera support", "Tripod with fluid head", basis: "ASSUMED", note: String(format: "lens at %.2f m", one.camera.position.y))
            case .westernDolly: add("Camera support", "Western dolly with column and head", basis: "ASSUMED")
            case .skater: add("Camera support", "Skater dolly with head", basis: "ASSUMED")
            case .danaDolly: add("Camera support", "Dana dolly with 8 ft pipe, two stands and head", basis: "ASSUMED")
            case .motorSlider: add("Camera support", "Motorized slider with controller and head", basis: "ASSUMED")
            case .dolly, .fisher10, .peeWee, .motorDolly:
                let shape = c.cameraShape(one.camera)
                let name = switch one.camera.supportKind {
                case .fisher10: "J.L. Fisher 10 dolly with head"
                case .peeWee: "Chapman Super PeeWee III+ dolly with head"
                case .motorDolly: "Motorized dolly with controller, column and head"
                default: "Doorway dolly with column and head"
                }
                add("Camera support", name, basis: "ASSUMED",
                    note: String(format: "lens at %.2f m%@", one.camera.position.y, CameraShapes.mount(one.camera, shape).y < 0.42 ? ", too low for the dolly" : ""))
                add("Camera support", "Dolly track 8 ft", Int((CameraShapes.track(one, shape).length / 2.438 - 0.01).rounded(.up)), basis: "ASSUMED")
            case .handheld: add("Camera support", "Shoulder rig with handgrips", basis: "ASSUMED")
            case .hiHat: add("Camera support", "Hi-hat with head", basis: "ASSUMED")
            case .slider: add("Camera support", "Slider 1.2 m with head and end stands", basis: "ASSUMED")
            case .jib: add("Camera support", "Jib arm with tripod, head and counterweights", basis: "ASSUMED")
            case .gimbal: add("Camera support", "Handheld gimbal stabiliser", basis: "ASSUMED")
            case .steadicam: add("Camera support", "Steadicam with vest, arm and sled", basis: "ASSUMED")
            case nil: break
            }
        }
        for l in s.lights {
            let f = c.fixtures.first { $0.id == l.fixtureId }
            add("Lighting", f.map { "\($0.brand) \($0.model)" } ?? l.fixtureId, watts: f?.watts,
                basis: f?.watts == nil ? "MISSING" : "DATASHEET", note: f?.watts == nil ? "no wattage in the data" : "rated or maximum draw, see source")
        }
        for l in s.lights {
            for id in (l.modifierIds ?? []) + (l.gelIds ?? []) {
                let m = c.modifier(id)
                add("Modifiers and gels", m?.name ?? id, basis: m?.confidenceLabel ?? "MISSING", note: m?.type == "gel" ? "sheets" : "")
            }
        }
        var stands = 0, booms = 0
        for l in s.lights where l.stand != .none {
            let spec = c.stand(for: l)
            if spec?.isBoom == true { booms += 1 } else { stands += 1 }
            // without a chosen stand the first of its kind is taken (ASSUMED, as the floor plan does)
            add("Stands", spec?.name ?? (l.stand == .cStand ? "C-stand" : "Combo stand"),
                basis: l.standId == spec?.id && spec != nil ? label(spec?.status) : "ASSUMED", note: spec?.isBoom == true ? "with boom arm" : "light stand")
        }
        for g in s.grip ?? [] {
            add("Grip", String(format: "%@ (%.2f × %.2f m)", c.gripName(g), g.size.x, g.size.y), basis: c.modifier(g.modifierId)?.confidenceLabel ?? "MISSING")
            for support in g.supports(c) {
                stands += 1
                add("Grip", support.stand?.name ?? (support.kind == .comboStand ? "Combo stand" : "C-stand"),
                    basis: "ASSUMED", note: support.arm ? "grip stand with head and arm" : "grip stand")
            }
        }
        for prop in s.props ?? [] where prop.isGear {
            let g = c.gearItem(prop.asset)
            add("Grip gear", g?.name ?? prop.asset, basis: g?.statusLabel ?? "MISSING")
        }
        add("Expendables", "Sandbag", stands + 2 * booms, basis: "ASSUMED", note: "1 per stand, 2 per boom")
        add("Expendables", "Stinger (extension cable)", s.lights.count, basis: "ASSUMED", note: "1 per light")
        let p = Power.plan(s, c)
        if !s.lights.isEmpty {
            add("Power", String(format: "%g A circuits at %g V", p.setting.circuitAmps, p.setting.volts), p.circuits.count, basis: "ASSUMED",
                note: String(format: "total %.0f W, %.2f A, %.0f VA", p.watts, p.amps, p.va))
        }
        if s.haze != nil { add("Haze", "Hazer", basis: "ASSUMED", note: "model not specified; its power is not in the load plan") }
        for prop in s.props ?? [] where !prop.isGear { add("Art department", c.propName(prop.asset)) }
        for who in s.cast.compactMap({ $0.1.asset(c) }) { add("Art department", "Wardrobe: " + (who.outfit.map { "\(who.person), \($0)" } ?? who.name)) }
        return out
    }

    /// The table both the CSV and the plan page show: the lines, the power summary, one row per circuit.
    public static func rows(_ lines: [Line], _ plan: Power.Plan) -> [[String]] {
        func w(_ v: Double?) -> String { v.map { String(format: "%g", $0) } ?? "" }
        var out = lines.map { l in
            [l.category, l.item, "\(l.qty)", w(l.wattsEach), w(l.wattsEach.map { $0 * Double(l.qty) }), l.basis, l.note]
        }
        let warnings = [plan.missingWarning, plan.supplyWarning].compactMap { $0 }.joined(separator: " ")
        out.append(["Power summary", plan.summary, "", "", w(plan.watts), "ASSUMED", warnings])
        out += plan.circuits.enumerated().map { i, k in
            ["Circuit", "Circuit \(i + 1): \(k.names.joined(separator: ", "))", "", "", w(k.watts), "ASSUMED",
             String(format: "%.2f A", k.amps) + (k.exceeds ? ", exceeds one circuit" : "")]
        }
        return out
    }

    /// RFC 4180, UTF-8 without BOM.
    public static func csv(_ lines: [Line], _ plan: Power.Plan) -> String {
        func field(_ s: String) -> String {
            s.unicodeScalars.contains { ",\"\r\n".unicodeScalars.contains($0) } ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        return ([headers] + rows(lines, plan)).map { $0.map(field).joined(separator: ",") + "\r\n" }.joined()
    }

    /// The file the app and `--equipment` write.
    public static func csv(_ s: SceneDocument, _ c: Catalog) -> String { csv(list(s, c), Power.plan(s, c)) }
}
