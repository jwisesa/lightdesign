import SetLightCore
import SetLightRender
import SwiftUI

/// File > Export Shots: tick shots, choose where and how, then one press renders them all.
struct BatchSheet: View {
    @Bindable var model: AppModel
    @AppStorage("stillRealistic") private var realistic = false
    @AppStorage("stillSamples") private var cap = 256
    @AppStorage("stillWidth") private var width = 1920
    @AppStorage("stillSlate") private var slate = true
    @State private var skipped: Set<Int> = []
    @State private var folder: URL?
    @State private var progress: BatchExport.Progress?
    @State private var summary: BatchExport.Summary?
    @State private var asked = 0
    @State private var began = Date()
    @State private var work: Task<Void, Never>?

    private var supported: Bool { model.device.map(PathTracer.isSupported) ?? false }

    var body: some View {
        let document = model.panelDocument
        let shots = (0..<document.shotCount).filter { !skipped.contains($0) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Export Shots").font(.headline)
            if let summary {
                Text("\(summary.cancelled ? "Cancelled. " : "")\(summary.written.count) of \(asked) files written.")
                if !summary.problems.isEmpty { list(summary.problems) }
            } else if work != nil {
                if let p = progress {
                    ProgressView(value: p.fraction)
                    Text("Shot \(p.index + 1) of \(p.total): \(p.name)\(realistic && supported ? " · \(p.samples) / \(cap) samples" : "")").lineLimit(1)
                    TimelineView(.periodic(from: began, by: 1)) { time in
                        Text(timing(time.date.timeIntervalSince(began), p.fraction))
                    }
                    .monospacedDigit().foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Button("All") { skipped = [] }
                    Button("None") { skipped = Set(0..<document.shotCount) }
                }
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(0..<document.shotCount, id: \.self) { i in
                            Toggle(document.shotName(i), isOn: Binding(
                                get: { !skipped.contains(i) },
                                set: { if $0 { skipped.remove(i) } else { skipped.insert(i) } }))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(220, CGFloat(document.shotCount) * 22))
                HStack {
                    Button("Choose Folder…", action: choose)
                    Text(folder?.path ?? "No folder chosen").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                StillOptions(realistic: $realistic, cap: $cap, width: $width, slate: $slate, supported: supported)
            }
            HStack {
                Spacer()
                if summary != nil {
                    Button("Show in Finder") { if let folder { NSWorkspace.shared.open(folder) } }
                    Button("Done") { model.showBatchSheet = false }.keyboardShortcut(.defaultAction)
                } else if work != nil {
                    Button("Cancel Export", role: .cancel) { work?.cancel() }.keyboardShortcut(.cancelAction)
                } else {
                    Button("Cancel", role: .cancel) { model.showBatchSheet = false }.keyboardShortcut(.cancelAction)
                    Button("Export \(shots.count)") { start(shots) }.keyboardShortcut(.defaultAction)
                        .disabled(shots.isEmpty || folder == nil)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(work != nil && summary == nil)
        .onDisappear { work?.cancel() }
    }

    private func list(_ problems: [String]) -> some View {
        ScrollView {
            Text(problems.joined(separator: "\n")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 200)
    }

    private func timing(_ elapsed: Double, _ fraction: Double) -> String {
        func clock(_ s: Double) -> String { Duration.seconds(Int(s)).formatted(.time(pattern: .hourMinuteSecond)) }
        let left = fraction > 0.01 ? clock(elapsed * (1 - fraction) / fraction) : "—"
        return "Elapsed \(clock(elapsed)) · remaining about \(left)"
    }

    private func choose() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
        panel.prompt = "Choose"
        if panel.runModal() == .OK { folder = panel.url }
    }

    private func start(_ shots: [Int]) {
        guard let device = model.device, let folder else { return }
        let document = model.document, catalog = model.catalog
        let settings = BatchExport.Settings(width: width, samples: realistic && supported ? cap : nil, slate: slate)
        (asked, began) = (shots.count, Date())
        work = Task {
            summary = await BatchExport.run(document, catalog, device: device, shots: shots, folder: folder, settings: settings) { progress = $0 }
        }
    }
}
