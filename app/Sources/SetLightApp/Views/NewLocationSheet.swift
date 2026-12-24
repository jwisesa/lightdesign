import SetLightCore
import SwiftUI
import UniformTypeIdentifiers

struct NewLocationSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var fromPhoto = false
    @State private var name = ""
    @State private var room: Room
    @State private var matching: (url: URL, image: CGImage)?

    /// Starts from the room on screen, so a room matched against a photo can be saved as it is.
    init(model: AppModel) {
        self.model = model
        var r = model.document.room
        if r.outdoor != nil || r.invisible == true { r = Room() }
        _room = State(initialValue: r)
    }

    var body: some View {
        if let matching {
            PhotoMatchView(model: model, url: matching.url, image: matching.image, done: { dismiss() }, back: { self.matching = nil })
                .frame(width: 960, height: 760)
        } else {
            form
        }
    }

    private var form: some View {
        VStack(spacing: 0) {
            Picker("Source", selection: $fromPhoto) {
                Text("From Measurements").tag(false)
                Text("From Photo").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().padding(12)
            if fromPhoto { photo } else { measurements }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if !fromPhoto {
                    Button("Create and Save") {
                        model.createLocation(name: trimmed, room: room)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
                    .help("Replaces the room and furniture. A saved location with the same name is replaced")
                }
            }
            .padding(12)
        }
        .frame(width: 520, height: 620)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private var photo: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo").font(.largeTitle).accessibilityHidden(true)
            Text("Drop a photo of the location here")
            Button("Match Room to Photo…", action: match).buttonStyle(.borderedProminent)
            Text("Click six points on the photo: the app works out the room size and where the photo was taken from.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            Divider().padding(.vertical, 8)
            Button("Only Lay Photo Over Monitor…") { if model.choosePhoto() { dismiss() } }
            Text("Match the walls and camera by eye, and pick wall and floor colours from it. Nothing is measured.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, model.loadPhoto(url) else { return false }
            dismiss()
            return true
        }
    }

    private func match() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Backdrop.extensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = referencePhoto(url) else { model.errorMessage = "Could not read the picture \(url.lastPathComponent)."; return }
        matching = (url, image)
    }

    private var measurements: some View {
        Form {
            TextField("Name", text: $name)
            Section("Size") {
                Group {
                    NumberRow(title: "Width", value: $room.width, unit: "m", range: 1...50)
                    NumberRow(title: "Depth", value: $room.depth, unit: "m", range: 1...50)
                }
                .disabled(room.walls != nil)   // they follow the drawn walls
                NumberRow(title: "Height", value: $room.height, unit: "m", range: 1...20)
            }
            Section("Finish (reflectance, estimated)") {
                NumberRow(title: "Walls", value: $room.wallAlbedo, range: 0...0.95, step: 0.05)
                NumberRow(title: "Floor", value: $room.floorAlbedo, range: 0...0.95, step: 0.05)
                Toggle("Has ceiling", isOn: $room.hasCeiling)
                if room.hasCeiling { NumberRow(title: "Ceiling", value: $room.ceilingAlbedo, range: 0...0.95, step: 0.05) }
            }
            ForEach(Array((room.windows ?? []).indices), id: \.self) { i in
                Section(opening(i).wrappedValue.door == true ? "Door" : "Window") {
                    Picker("Wall", selection: opening(i).wall) {
                        if let walls = room.walls {
                            ForEach(walls.indices, id: \.self) { Text("Wall \($0 + 1)").tag($0) }
                        } else {
                            Text("Left").tag(0); Text("Right").tag(1); Text("Far").tag(2); Text("Near").tag(3)
                        }
                    }
                    NumberRow(title: "From wall centre", value: opening(i).centerM, unit: "m", range: -25...25)
                    NumberRow(title: "Width", value: opening(i).widthM, unit: "m", range: 0.1...50)
                    NumberRow(title: "Height", value: opening(i).heightM, unit: "m", range: 0.1...20)
                    NumberRow(title: "Sill height", value: opening(i).sillM, unit: "m", range: 0...20)
                    Button("Remove", role: .destructive) { room.windows?.remove(at: i) }
                }
            }
            Section {
                Button("Add Window") { add(SetLightCore.Window(wall: 0, centerM: 0, sillM: 0.9, widthM: 1.2, heightM: 1.2)) }
                Button("Add Door") {
                    var door = SetLightCore.Window(wall: 1, centerM: 0, sillM: 0, widthM: 0.9, heightM: 2.1)
                    door.door = true
                    add(door)
                }
                Text("Left and right are as seen facing the far wall. Positive offsets go toward the near wall (side walls) or the right (far and near walls). Doors are closed; for daylight through a doorway add a window with sill 0. Openings are trimmed to fit their wall. Rooms are rectangular.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func add(_ w: SetLightCore.Window) { room.windows = (room.windows ?? []) + [w] }

    /// Safe while a removed row is still on screen.
    private func opening(_ i: Int) -> Binding<SetLightCore.Window> {
        Binding(get: { room.windows.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? SetLightCore.Window(wall: 0, centerM: 0, sillM: 0, widthM: 1, heightM: 1) },
                set: { v in if room.windows?.indices.contains(i) == true { room.windows?[i] = v } })
    }
}
