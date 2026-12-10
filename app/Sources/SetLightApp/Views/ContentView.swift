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

    var body: some View {
        NavigationSplitView {
            SceneListView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 340)
        } detail: {
            Stage(model: model)
                .frame(minWidth: 600, minHeight: 560)
            .inspector(isPresented: $model.showInspector) {
                InspectorView(model: model).inspectorColumnWidth(min: 260, ideal: 280, max: 380)
            }
        }
        .overlay(alignment: .bottom) { SavedToast(model: model) }
        .navigationTitle(model.title)
        .modifier(EditedSubtitle(model: model))
        .toolbar {
            ToolbarItemGroup {
                Picker("Tool", selection: $model.tool) {
                    ForEach(GizmoTool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Select (Q), Move (W), Rotate (E), Scale (R: character, room and imported models)")
                Toggle(isOn: $model.snapping) { Label("Snap", systemImage: "grid") }
                    .help("Snap 0.10 m, 15°, 0.05 (⇧Tab); hold ⌘ while dragging to invert")
            }
            ToolbarItemGroup {
                if !model.catalog.issues.isEmpty {
                    Button { model.showIssues = true } label: {
                        Label("\(model.catalog.issues.count) catalog issues", systemImage: "exclamationmark.triangle")
                    }
                    .help("\(model.catalog.issues.count) catalog issues")
                }
                Menu {
                    Button("Still…") { model.exportStill() }.disabled(model.device == nil)
                    Button("Shots…") { model.exportShots() }.disabled(model.device == nil)
                    Button("Animatic Video…") { model.showAnimaticSheet = true }.disabled(model.device == nil || model.document.animation == nil)
                    Divider()
                    Button("Floor Plan…") { model.exportPlan() }
                    Button("Shot List…") { model.exportShotList() }
                    Button("Equipment List…") { model.exportEquipment() }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export stills, video, plan and lists")
            }
            ToolbarItemGroup {
                Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .help("Undo (⌘Z)").disabled(!model.canUndo)
                Button { model.undo(redo: true) } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .help("Redo (⇧⌘Z)").disabled(!model.canRedo)
                FalseColorToggle(model: model)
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
        .fileExporter(isPresented: $model.showExporter, document: SceneJSON(data: model.showExporter ? SceneFile.encode(model.document) : Data()),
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
        .sheet(isPresented: $model.showNewLocation) { NewLocationSheet(model: model) }
        .sheet(isPresented: $model.showAnimaticSheet) { AnimaticSheet(model: model) }
        .sheet(isPresented: $model.showIssues) { IssuesView(issues: model.catalog.issues) }
        .sheet(isPresented: $model.showStillSheet) { StillSheet(model: model) }
        .sheet(isPresented: $model.showBatchSheet) { BatchSheet(model: model) }
        .sheet(isPresented: $model.showColourPage) { ColourPageView(model: model) }
        .sheet(isPresented: Binding(get: { model.builderSpec != nil }, set: { if !$0 { model.builderSpec = nil } })) { CharacterBuilderView(model: model) }
    }
}

// Their own bodies, so that editing the document does not rebuild the whole window and toolbar.
private struct EditedSubtitle: ViewModifier {
    let model: AppModel
    func body(content: Content) -> some View { content.navigationSubtitle(model.differsFromSaved(model.panelDocument) ? "Edited" : "") }
}

private struct FalseColorToggle: View {
    @Bindable var model: AppModel
    var body: some View {
        Toggle(isOn: Binding(get: { model.panelDocument.falseColor }, set: { model.document.falseColor = $0 })) { Label("False Color", systemImage: "circle.lefthalf.filled") }
            .help("False color (X)")
    }
}

/// Says that an export landed, then leaves the way it came.
private struct SavedToast: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let url = model.saved {
                HStack(spacing: 10) {
                    Text("Saved \(url.lastPathComponent)").lineLimit(1).truncationMode(.middle)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.edge))
                .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                .padding(.bottom, 16)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                .task(id: url) {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { model.saved = nil }
                }
            }
        }
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: model.saved)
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
    @AppStorage("showSources") private var showSources = false
    @AppStorage("swipePans") private var swipePans = false
    @AppStorage("orbitSpeed") private var orbitSpeed = 1.0

    var body: some View {
        Form {
            Section("Navigation") {
                Picker("Trackpad swipe", selection: $swipePans) {
                    Text("Orbit").tag(false)
                    Text("Pan").tag(true)
                }
                .help("Shift while swiping does the other one")
                Slider(value: $orbitSpeed, in: 0.5...2, step: 0.25) { Text("Orbit speed \(orbitSpeed.formatted())x") }
            }
            Toggle("Show data sources and confidence", isOn: $showSources)
                .help("Datasheet or assumed labels, source links and access dates")
            Toggle("Frame lines", isOn: $frameLines)
            Toggle("93% action safe area", isOn: $safeArea)
            LabeledContent("Data folder") {
                Text(model.dataDir?.standardizedFileURL.path ?? "not found").textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
