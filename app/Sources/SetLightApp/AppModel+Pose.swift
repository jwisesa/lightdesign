import SetLightCore
import SwiftUI

/// Posing, saved poses and character keys.
extension AppModel {
    /// The Pose tool needs somebody: the selected character, else the subject, else whoever has a skeleton.
    func beginPosing() {
        guard selectedCharacter == nil else { return }
        let all = [document.subjectSelection] + document.cast.map(\.0)
        selection = all.first { !document.isHidden($0) && document.who($0)?.canPose(catalog) == true } ?? document.subjectSelection
    }

    func togglePosing() { (page, tool) = (.set, tool == .pose ? .move : .pose) }

    /// A preset. A seated one beside a free chair sits on that chair; any other stands up first.
    func setPose(_ id: String, for s: Selection) {
        step {
            if !document.isLocked(s), !id.hasPrefix("seated"), document.who(s)?.seatProp != nil { standUp(s) }
            document.updateCharacter(s) { $0.pose = id == "standing" ? nil : id }
            if !document.isLocked(s), id.hasPrefix("seated"), let seat = document.seatOffer(s, catalog) { sit(s, on: seat) }
        }
    }

    /// Eyes on the camera or a person (a `Selection.key`), or free, starting from where they look now.
    func look(_ s: Selection, at gaze: String?) {
        let now = document.posedCast(catalog).first { $0.0 == s }?.1
        step {
            document.updateCharacter(s) {
                $0.gaze = gaze
                guard gaze == nil, let now else { return }
                for c in PoseControl.eyes { $0[control: c.id] = now[control: c.id].rounded() }
            }
        }
    }

    func applyPose(_ p: SavedPose, to s: Selection) {
        step {
            setPose(p.pose ?? "standing", for: s)
            document.updateCharacter(s) { p.apply(to: &$0) }
        }
    }

    /// Keeps the selected character's pose for every scene, or takes one away.
    func savePose(_ name: String, to url: URL = UserPoses.url) {
        guard let m = selectedCharacter else { return }
        do { poses = try UserPoses.save(SavedPose(name: name, m), to: url) } catch { errorMessage = "Pose not saved: \(error.localizedDescription)" }
    }

    func deletePose(_ name: String, to url: URL = UserPoses.url) {
        do { poses = try UserPoses.save(nil, removing: name, to: url) } catch { errorMessage = "Pose not deleted: \(error.localizedDescription)" }
    }

    /// The selected character is keyed, but not as it stands now: moving the playhead would drop the change.
    var unkeyed: Bool {
        guard !playing, let s = selection, let now = selectedCharacter, document.animation?.character.contains(where: { $0.who == now.id }) == true else { return false }
        return document.sample(at: playhead).who(s) != now
    }
}
