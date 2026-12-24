import AppKit
import SetLightCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A SwiftPM executable has no app bundle.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        NSApplication.shared.activate()
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors are called on the main thread.
            let code = event.keyCode, key = event.charactersIgnoringModifiers
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            let handled = MainActor.assumeIsolated { self?.model?.handleKey(code: code, characters: key, flags: flags) ?? false }
            return handled ? nil : event
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            if event.keyCode == 49 { MainActor.assumeIsolated { self?.model?.spaceReleased() } }
            return event
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnsavedChanges else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit without saving?"
        alert.informativeText = "Changes to \(model.title) will be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

struct SetLightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(arguments: Array(CommandLine.arguments.dropFirst()))

    var body: some Scene {
        Window("Set Light", id: "main") {
            ContentView(model: model)
                .preferredColorScheme(.dark)
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1800, height: 1100)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Scene") { model.request(.new) }.keyboardShortcut("n")
                Button("Open…") { model.request(.open) }.keyboardShortcut("o")
                Divider()
                Button("Import Model…") { model.chooseModel() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Add Backdrop…") { model.chooseBackdrop() }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }.keyboardShortcut("s")
                Button("Save As…") { model.showExporter = true }.keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Export Floor Plan…") { model.exportPlan() }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Export Shot List…") { model.exportShotList() }
                Button("Export Equipment List…") { model.exportEquipment() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Export Still…") { model.exportStill() }.keyboardShortcut("e", modifiers: [.command, .option])
                Button("Export Animatic…") { model.showAnimaticSheet = true }.disabled(model.device == nil || model.document.animation == nil)
                Button("Export Shots…") { model.exportShots() }.keyboardShortcut("e", modifiers: [.command, .option, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                // Never disabled: text fields need the shortcut even when the scene has no history.
                Button("Undo") { model.undo() }.keyboardShortcut("z")
                Button("Redo") { model.undo(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Focus Monitor") { model.focus(.monitor) }.keyboardShortcut("1")
                Button("Focus Third Eye") { model.focus(.thirdEye) }.keyboardShortcut("2")
                Button("Swap Views") { model.swapped.toggle() }.keyboardShortcut("x", modifiers: [.command, .option])
                Button(model.monitorHidden ? "Show Monitor" : "Hide Monitor") { model.toggleMonitor() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Button(model.dock.floating ? "Dock Monitor" : "Float Monitor") {
                    model.dock.floating.toggle()
                    model.dock.hidden = false
                }
                // X, F and ⌫ are handled by the key monitor so they never steal typing from text fields.
                Button("Toggle False Color (X)") { model.document.falseColor.toggle() }
                Divider()
                Button("Library") { model.show(.library) }.keyboardShortcut("3")
                Button("Light Schedule") { model.show(.lights) }.keyboardShortcut("4")
                Button("Scopes") { model.show(.scopes) }.keyboardShortcut("5")
                Button(model.showTimeline ? "Hide Timeline (T)" : "Show Timeline (T)") { model.showTimeline.toggle() }
                Button(model.page == .camera ? "Back to Set" : "Camera Page") { model.page = model.page == .camera ? .set : .camera }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Divider()
            }
            CommandMenu("Scene") {
                Button(model.tool == .build ? "Stop Building (B)" : "Build Walls (B)") { model.page = .set; model.toggleBuild() }
                Button(model.tool == .pose ? "Stop Posing (P)" : "Pose Characters (P)") { model.togglePosing() }
                Button("Search Library (A)") { model.findInLibrary() }.keyboardShortcut("f")
                Button("Aim Light at Character") { model.aimSelectedLight() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(model.selectedLight == nil || model.selectionLocked)
                Button("Duplicate") { model.duplicateSelected() }.keyboardShortcut("d")
                    .disabled(!model.canDuplicate)
                Button(model.selectionLocked ? "Unlock (L)" : "Lock (L)") { if let s = model.selection { model.toggleLocked(s) } }.disabled(model.selection == nil)
                Button("Hide or Show (H)") { if let s = model.selection { model.toggleHidden(s) } }.disabled(model.selection == nil)
                Button("Frame Selection (F)") { model.frameSelected() }
                Button("Frame All (⇧F)") { model.frameAll() }
                Divider()
                Button("Play or Pause (Space)") { model.togglePlay() }.disabled(model.document.animation == nil)
                Button("Record Key (K)") { _ = model.recordKey() }
                    .disabled(model.selection != .camera && model.selection?.isCharacter != true)
                Divider()
                Button("Delete (⌫)") { model.deleteSelected() }.disabled(!model.canDelete || model.selectionLocked)
            }
        }

        Settings { SettingsView(model: model) }
    }
}
