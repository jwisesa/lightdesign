import SetLightCore
import SetLightRender
import SwiftUI

/// File > Export Still: raster at once, or a path-traced still with a live preview.
struct StillSheet: View {
    @Bindable var model: AppModel
    @AppStorage("stillRealistic") private var realistic = false
    @AppStorage("stillSamples") private var cap = 256
    @State private var preview: CGImage?
    @State private var status = ""
    @State private var samples = 0
    @State private var stop = false
    @State private var work: Task<Void, Never>?

    private var supported: Bool { model.device.map(PathTracer.isSupported) ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export Still").font(.headline)
            if work == nil {
                if supported {
                    Picker("Quality", selection: $realistic) {
                        Text("Preview (raster)").tag(false)
                        Text("Realistic (path traced)").tag(true)
                    }
                    if realistic {
                        Picker("Samples cap", selection: $cap) { ForEach([64, 256, 1024], id: \.self) { Text("\($0)").tag($0) } }
                        Text("Can take minutes. No denoiser; indirect fireflies are clamped.").foregroundStyle(.secondary)
                    }
                }
            } else {
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
                Text(status).monospacedDigit()
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { work?.cancel(); model.showStillSheet = false }.keyboardShortcut(.cancelAction)
                if work == nil {
                    Button("Export") {
                        if realistic && supported { work = Task { await trace() } } else {
                            model.showStillSheet = false
                            DispatchQueue.main.async { model.saveRasterStill() }   // after the sheet is gone
                        }
                    }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Stop and Save") { stop = true }.disabled(samples < 1)
                }
            }
        }
        .padding(20)
        .frame(width: work == nil ? 380 : 760)
        .onDisappear { work?.cancel() }
    }

    private func trace() async {
        guard let device = model.device else { return }
        let document = model.document, catalog = model.catalog
        do {
            status = "Building…"
            try await Task.sleep(for: .milliseconds(50))
            let tracer = try PathTracer(device: device)
            tracer.lut = model.renderer?.lut
            try tracer.start(document, catalog, width: 1920, height: model.stillHeight)
            let began = Date()
            var shown = Date.distantPast
            while true {
                // each call is about 20 ms of GPU; the pause lets the window draw and the buttons answer
                let r = try tracer.step()
                samples = r.samples
                try await Task.sleep(for: .milliseconds(2))
                let done = r.samples >= cap || (r.samples >= 16 && r.noise <= PathTracer.noiseTarget) || (stop && r.samples >= 1)
                if done || Date().timeIntervalSince(shown) >= 0.5 {
                    shown = Date()
                    preview = try tracer.image()
                    let t = Int(shown.timeIntervalSince(began))
                    status = "\(r.samples) / \(cap) samples · noise \(r.noise.isFinite ? String(format: "%.1f%%", r.noise * 100) : "—") · \(t / 60):\(String(format: "%02d", t % 60))"
                }
                if done { break }
            }
            let image = try tracer.image(), taken = samples
            model.showStillSheet = false
            DispatchQueue.main.async { model.saveStill(image, document, samples: taken) }
        } catch is CancellationError {
        } catch {
            model.showStillSheet = false
            model.errorMessage = "Render failed: \(error)"
        }
    }
}
