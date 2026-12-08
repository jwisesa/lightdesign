import SetLightCore
import SwiftUI
import UniformTypeIdentifiers

struct SceneJSON: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }   // encode failed: write nothing
        return FileWrapper(regularFileWithContents: data)
    }
}

struct ContentView: View {
    @Bindable var model: AppModel

    private var exportName: String {
        guard let name = model.fileURL?.lastPathComponent else { return "Untitled.setlight" }
        return (name as NSString).deletingPathExtension
    }

    private var monitor: some View {
        VStack(spacing: 0) {
            MonitorView(model: model)
            Timeline(model: model)
        }
    }

    var body: some View {
        NavigationSplitView {
            SceneListView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 340)
        } detail: {
            VSplitView {
                if model.swapped {
                    ThirdEyeView(model: model).frame(minHeight: 200, idealHeight: 640, maxHeight: .infinity)
                    monitor.frame(minHeight: 260, idealHeight: 480, maxHeight: .infinity)
                } else {
                    monitor.frame(minHeight: 260, idealHeight: 700, maxHeight: .infinity)
                    ThirdEyeView(model: model).frame(minHeight: 200, idealHeight: 420, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 480)
            .inspector(isPresented: $model.showInspector) {
                InspectorView(model: model).inspectorColumnWidth(min: 260, ideal: 280, max: 380)
            }
        }
        .navigationTitle(model.title)
        .navigationSubtitle(model.hasUnsavedChanges ? "Edited" : "")
        .toolbar {
            ToolbarItemGroup {
                Picker("Tool", selection: $model.tool) {
                    ForEach(GizmoTool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Select (Q), Move (W), Rotate (E), Scale (R: character, room and imported models)")
                Toggle(isOn: $model.snapping) { Label("Snap", systemImage: "grid") }
                    .help("Snap 0.10 m, 15°, 0.05 (⇧Tab); hold ⌘ while dragging to invert")
                if !model.catalog.issues.isEmpty {
                    Button { model.showIssues = true } label: {
                        Label("\(model.catalog.issues.count) catalog issues", systemImage: "exclamationmark.triangle")
                    }
                    .help("\(model.catalog.issues.count) catalog issues")
                }
                Button { model.exportPlan() } label: { Label("Export Floor Plan", systemImage: "map") }
                    .help("Export floor plan and light schedule (⇧⌘E)")
                Button { model.exportStill() } label: { Label("Export Still", systemImage: "camera") }
                    .help("Export still with slate (⌥⌘E)").disabled(model.device == nil)
                Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .help("Undo (⌘Z)").disabled(!model.canUndo)
                Button { model.undo(redo: true) } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .help("Redo (⇧⌘Z)").disabled(!model.canRedo)
                Toggle(isOn: $model.document.falseColor) { Label("False Color", systemImage: "circle.lefthalf.filled") }
                    .help("False color (X)")
                Button { model.swapped.toggle() } label: { Label("Swap Views", systemImage: "arrow.up.arrow.down") }
                    .help("Swap monitor and third eye (⌥⌘X)")
                Button { model.showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                    .help("Inspector (⌥⌘I)")
            }
        }
        .fileImporter(isPresented: $model.showImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): model.open(url)
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $model.showExporter, document: SceneJSON(data: SceneFile.encode(model.document)),
                      contentType: .json, defaultFilename: exportName) { result in
            switch result {
            case .success(let url): model.didExport(to: url)
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: Binding(
            get: { model.confirmDiscard != nil }, set: { if !$0 { model.confirmDiscard = nil } }
        ), presenting: model.confirmDiscard) { action in
            Button("Discard Changes", role: .destructive) { model.perform(action) }
        }
        .alert("Set Light", isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
        )) {} message: { Text(model.errorMessage ?? "") }
        .sheet(isPresented: $model.showIssues) { IssuesView(issues: model.catalog.issues) }
    }
}

struct IssuesView: View {
    let issues: [CatalogIssue]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let groups = Dictionary(grouping: issues, by: \.file).sorted { $0.key < $1.key }
        VStack(spacing: 0) {
            List {
                ForEach(groups, id: \.key) { file, items in
                    Section("\(file) (\(items.count))") {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, issue in
                            Text(issue.message).textSelection(.enabled)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 620, height: 440)
    }
}

struct SettingsView: View {
    let model: AppModel
    @AppStorage("showFrameLines") private var frameLines = true
    @AppStorage("showSafeArea") private var safeArea = true

    var body: some View {
        Form {
            Toggle("Frame lines", isOn: $frameLines)
            Toggle("90% safe area", isOn: $safeArea)
            LabeledContent("Data folder") {
                Text(model.dataDir?.standardizedFileURL.path ?? "not found").textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
