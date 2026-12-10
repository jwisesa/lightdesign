import SetLightCore
import SwiftUI

/// Makes a cast member from sliders. Baking takes a Blender run, so nothing previews until "Create".
struct CharacterBuilderView: View {
    @Bindable var model: AppModel
    @State private var spec = CharacterSpec()

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Person") {
                    TextField("Name", text: $spec.name)
                    Picker("Gender", selection: Binding(get: { spec.gender }, set: { g in
                        spec.gender = g
                        (spec.outfit, spec.hair) = g == 0 ? ("female_casualsuit01", "ponytail01") : ("male_casualsuit04", "short01")
                    })) { Text("Woman").tag(0.0); Text("Man").tag(1.0) }
                    slider("Age", $spec.age, 18...75, step: 1) { "\(Int($0)) years" }
                    slider("Height", $spec.heightM, 1.4...2.1, step: 0.01) { String(format: "%.2f m", $0) }
                    slider("Weight", $spec.weight, 0...1)
                    slider("Muscle", $spec.muscle, 0...1)
                    slider("Proportions", $spec.proportions, 0...1)
                }
                Section("Heritage (mix)") {
                    slider("Asian", $spec.asian, 0...1)
                    slider("African", $spec.african, 0...1)
                    slider("Caucasian", $spec.caucasian, 0...1)
                }
                Section("Face") {
                    ForEach(CharacterSpec.faceKeys, id: \.key) { key, name in
                        slider(name, Binding(get: { spec.face[key] ?? 0 }, set: { spec.face[key] = $0 }),
                               ["faceRound", "faceSquare", "faceOval"].contains(key) ? 0...1 : -1...1)
                    }
                }
                Section("Hair and wardrobe") {
                    choice("Hair", $spec.hair, "hair", extra: ["none"])
                    Picker("Hair colour", selection: $spec.hairColor) {
                        ForEach(["black", "darkbrown", "brown", "natural", "grey"], id: \.self) { Text($0 == "darkbrown" ? "Dark brown" : $0.capitalized).tag($0) }
                    }
                    choice("Eyebrows", $spec.eyebrows, "eyebrows")
                    choice("Eyes", $spec.eyes, "eyes")
                    choice("Outfit", $spec.outfit, "clothes", prefix: spec.gender == 0 ? "female_" : "male_")
                    choice("Shoes", $spec.shoes, "clothes", prefix: "shoes")
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if let dataDir = model.dataDir, !CharacterSpec.available(dataDir: dataDir) {
                    Text("Needs Blender and the MakeHuman assets in tools/.").font(.caption).foregroundStyle(.secondary)
                } else if model.building {
                    ProgressView().controlSize(.small)
                    Text("Building in Blender…").font(.caption)
                }
                Spacer()
                Button("Cancel") { model.builderSpec = nil }.keyboardShortcut(.cancelAction).disabled(model.building)
                Button("Create Character") { model.build(spec) }.keyboardShortcut(.defaultAction)
                    .disabled(model.building || !(model.dataDir.map { CharacterSpec.available(dataDir: $0) } ?? false)
                              || spec.name.trimmingCharacters(in: .whitespaces).isEmpty || spec.asian + spec.african + spec.caucasian == 0)
            }
            .padding(12)
        }
        .frame(width: 460, height: 640)
        .interactiveDismissDisabled(model.building)
        .onAppear { spec = model.builderSpec ?? CharacterSpec() }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double = 0.05,
                        _ text: @escaping (Double) -> String = { String(format: "%.2f", $0) }) -> some View {
        LabeledContent(title) {
            HStack {
                // rounded here, not with `step:`, which draws a tick per step
                Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range) { Text(title) }
                    .labelsHidden().frame(width: 200)
                Text(text(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
            }
        }
    }

    private func choice(_ title: String, _ value: Binding<String>, _ kind: String, prefix: String = "", extra: [String] = []) -> some View {
        let names = extra + (model.dataDir.map { CharacterSpec.assets(kind, dataDir: $0) } ?? []).filter { $0.hasPrefix(prefix) }
        return Picker(title, selection: value) {
            ForEach(names, id: \.self) { Text($0.replacingOccurrences(of: prefix, with: prefix == "shoes" ? "Shoes " : "").replacingOccurrences(of: "_", with: " ").capitalized).tag($0) }
        }
    }
}
