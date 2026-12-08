import AppKit
import SwiftUI
import Testing
import simd
@testable import SetLightApp
@testable import SetLightCore

final class FakeDrag: NSObject, NSDraggingInfo {
    let pb: NSPasteboard; var at: NSPoint; let window: NSWindow; let mask: NSDragOperation; let src: Any?
    init(_ pb: NSPasteboard, _ at: NSPoint, _ w: NSWindow, _ mask: NSDragOperation, _ src: Any?) { (self.pb, self.at, window, self.mask, self.src) = (pb, at, w, mask, src) }
    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { mask }
    var draggingLocation: NSPoint { at }
    var draggedImageLocation: NSPoint { at }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pb }
    var draggingSource: Any? { src }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}

@MainActor private func makeModel() -> AppModel {
    let data = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../data").standardized.path
    return AppModel(arguments: ["--data", data])
}

/// A window far off screen: nothing appears on the user's display.
@MainActor private func host(_ view: some View, width: Double = 1600, height: Double = 1000) async throws -> NSWindow {
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
    w.contentView = NSHostingView(rootView: view)
    w.orderFrontRegardless()
    try await Task.sleep(for: .seconds(1.5))
    return w
}

@MainActor private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }

@MainActor @Suite(.serialized) struct InteractionTests {
    /// The real pasteboard writer of a catalog row into the real SwiftUI drop destination.
    @Test func catalogRowDropsOnTheThirdEye() async throws {
        let model = makeModel()
        let w = try await host(ContentView(model: model))
        defer { w.orderOut(nil) }
        let all = views(w.contentView!)
        let cat = try #require(all.compactMap { $0 as? NSOutlineView }.last)
        cat.expandItem(cat.item(atRow: 0))
        try await Task.sleep(for: .seconds(0.5))
        let writer = try #require(cat.dataSource?.outlineView?(cat, pasteboardWriterForItem: cat.item(atRow: 1)!))
        // what the list lets a drag inside the app do: the drop must propose one of these
        let allowed = (cat as NSDraggingSource).draggingSession(NSDraggingSession(), sourceOperationMaskFor: .withinApplication)
        let eye = try #require(all.compactMap { $0 as? ViewportView }.first { $0.kind == .thirdEye })
        let dest = try #require(all.first { "\(type(of: $0))" == "_PlatformDraggingDestinationView" })
        let at = eye.convert(NSPoint(x: eye.bounds.midX, y: eye.bounds.midY), to: nil)
        func drop(_ object: any NSPasteboardWriting) async throws {
            let pb = NSPasteboard(name: .init("setlight-test-\(UUID())"))
            defer { pb.releaseGlobally() }
            pb.clearContents()
            pb.writeObjects([object])
            let info = FakeDrag(pb, at, w, allowed, cat)
            _ = dest.draggingEntered(info)
            #expect(!dest.draggingUpdated(info).intersection(allowed).isEmpty)
            #expect(dest.performDragOperation(info))
            dest.draggingExited(info)
            try await Task.sleep(for: .seconds(0.5))
        }
        let lights = model.document.lights.count
        try await drop(writer)
        #expect(model.document.lights.count == lights + 1)
        let props = model.document.props?.count ?? 0
        let asset = try #require(model.catalog.propIds.first)
        try await drop("prop:\(asset)" as NSString)
        #expect(model.document.props?.count == props + 1 && model.selectedProp?.asset == asset)
        let before = model.document.character.position
        try await drop("char:" as NSString)
        #expect(model.selection == .character && model.document.character.position != before)
        model.undo()
        #expect(model.document.character.position == before)
    }
}
