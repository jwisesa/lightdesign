import Foundation

/// Checks a grip would make by eye before powering up a light.
public enum RigCheck {
    /// The head, taken as half its datasheet height either side of its centre, against the room's ceiling.
    public static func ceiling(_ room: Room, _ light: LightInstance, _ fixture: FixtureSpec?) -> String? {
        guard room.hasCeiling else { return nil }
        let top = light.position.y + Double(FixtureShape.size(fixture).m.y) / 2
        guard top > room.height else { return nil }
        return String(format: "Head goes %.0f cm through the %.2f m ceiling. Lower it or use a shorter rig.", ((top - room.height) * 100).rounded(.up), room.height)
    }

    /// Weight needed behind the grip head to hold a boomed head level: head kg x reach / rear arm.
    /// Rear arm 0.5 m ASSUMED; the arm's own weight is not counted.
    public static func counterweight(headKg: Double?, reachM: Double) -> String {
        guard let kg = headKg, kg > 0 else { return "Boom needs a counterweight and sandbagged legs. Enter the head weight for an estimate." }
        return String(format: "Counterweight about %.1f kg at 0.5 m behind the grip head (ASSUMED rear arm, arm weight not counted). Sandbag the legs, heaviest leg under the boom.", kg * reachM / 0.5)
    }
}
