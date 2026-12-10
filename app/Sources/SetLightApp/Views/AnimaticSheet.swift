import SetLightCore
import SetLightRender
import SwiftUI
import UniformTypeIdentifiers

/// File > Export Animatic: the timeline of this shot as a movie.
struct AnimaticSheet: View {
    @Bindable var model: AppModel
    @AppStorage("animaticWidth") private var width = 1280
    @State private var fraction: Double?
    @State private var work: Task<Void, Never>?

    var body: some View {
        let animation = model.document.animation
        VStack(alignment: .leading, spacing: 12) {
            Text("Export Animatic").font(.headline)
            if let fraction {
                ProgressView(value: fraction)
                Text("\(Int(fraction * 100))%").monospacedDigit().foregroundStyle(.secondary)
            } else if let animation {
                Text("\(model.document.shotName(model.document.activeShot)) · camera \(SceneDocument.cameraLetter(model.document.activeCamera)) · \(num(animation.durationS, 1)) s at \(num(animation.fps, 0)) fps")
                Picker("Width", selection: $width) { ForEach([1280, 1920], id: \.self) { Text("\($0) px").tag($0) } }
                    .pickerStyle(.segmented)
                Text("Preview render: exposure and colour are ESTIMATED.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { work?.cancel(); model.showAnimaticSheet = false }.keyboardShortcut(.cancelAction)
                Button("Export…", action: start).keyboardShortcut(.defaultAction).disabled(work != nil || animation == nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onDisappear { work?.cancel() }
    }

    private func start() {
        guard let device = model.device else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Animatic.mp4"
        panel.allowedContentTypes = [.mpeg4Movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let document = model.document, catalog = model.catalog, lut = model.renderer?.lut, width = width
        fraction = 0
        work = Task {
            do {
                try await Animatic.write(document, catalog, device: device, lut: lut, width: width, to: url) { fraction = $0 }
                model.saved = url
                model.showAnimaticSheet = false
            } catch is CancellationError {
            } catch {
                model.showAnimaticSheet = false
                model.errorMessage = "Export failed: \(error)"
            }
        }
    }
}
