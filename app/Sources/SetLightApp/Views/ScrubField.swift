import AppKit
import SetLightCore
import SwiftUI

/// A number you drag left or right to change (⇧ fine, ⌥ coarse), or click to type.
struct ScrubField: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var digits = 2
    var width = 72.0
    /// Standard values only: dragging steps through them, typing picks the nearest.
    var choices: [Double]? = nil
    var format: ((Double) -> String)? = nil   // shown text, when it is not the plain number

    /// For `editGesture`: one drag is one undo step.
    @Environment(AppModel.self) private var model
    @Environment(\.isEnabled) private var enabled
    @State private var typing = false
    @State private var raw = 0.0       // unrounded, so slow fine drags still accumulate
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if typing {
                TextField(title, value: Binding(get: { value }, set: { v in
                    set(choices?.min { abs($0 - v) < abs($1 - v) } ?? v)
                }),
                          format: .number.precision(.fractionLength(0...digits)))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .onAppear { focused = true }
                    .onSubmit { typing = false }
                    .onExitCommand { typing = false }
                    .onChange(of: focused) { _, on in if !on { typing = false } }
            } else {
                Text(format?(value) ?? value.formatted(.number.precision(.fractionLength(0...digits))))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                    .overlay { if enabled { ScrubSurface(title: title, begin: begin, move: move, end: { model.editGesture(false) }, click: { typing = true }) } }
                    .opacity(enabled ? 1 : 0.5)
                    .help(enabled ? "Drag to adjust (⇧ fine, ⌥ coarse). Click to type." : "Locked. Press L to unlock")
                    .accessibilityElement()
                    .accessibilityLabel(title)
                    .accessibilityValue(format?(value) ?? value.formatted())
                    .accessibilityAdjustableAction { direction in
                        if let choices { raw = index(value) + (direction == .increment ? 1 : -1); pick(choices) }
                        else { set(value + (direction == .increment ? step : -step)) }
                    }
                    .accessibilityAction { typing = true }
            }
        }
        .monospacedDigit()
        .frame(width: width)
    }

    private func index(_ v: Double) -> Double {
        Double(choices?.indices.min { abs(choices![$0] - v) < abs(choices![$1] - v) } ?? 0)
    }

    private func pick(_ choices: [Double]) {
        set(choices[min(max(Int(raw.rounded()), 0), choices.count - 1)])
    }

    private func begin() {
        model.editGesture(true)
        raw = choices == nil ? value : index(value)
    }

    private func move(_ points: Double, _ flags: NSEvent.ModifierFlags) {
        if let choices, !choices.isEmpty {
            raw = Scrub.value(raw, points: points, step: 0.5, range: 0...Double(choices.count - 1))   // 8 points per value
            return pick(choices)
        }
        raw = Scrub.value(raw, points: points, step: step, range: range,
                          fine: flags.contains(.shift), coarse: flags.contains(.option))
        let scale = pow(10, Double(digits))
        set((raw * scale).rounded() / scale)
    }

    private func set(_ v: Double) {
        let next = min(max(v, range.lowerBound), range.upperBound)
        if next != value { value = next }
    }
}

/// The mouse side of a ScrubField, in AppKit: rows, forms and scroll views cannot take the drag away,
/// and a test can drive it (SwiftUI gestures ignore synthetic events).
struct ScrubSurface: NSViewRepresentable {
    let title: String
    let begin: () -> Void
    let move: (Double, NSEvent.ModifierFlags) -> Void
    let end: () -> Void
    let click: () -> Void

    func makeNSView(context: Context) -> ScrubView { ScrubView() }
    func updateNSView(_ view: ScrubView, context: Context) { view.surface = self }
}

final class ScrubView: NSView {
    var surface: ScrubSurface?
    private var start = 0.0, last = 0.0, dragging = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    override func mouseDown(with event: NSEvent) {
        (start, dragging) = (event.locationInWindow.x, false)
    }
    override func mouseDragged(with event: NSEvent) {
        let x = event.locationInWindow.x
        if dragging {
            surface?.move(x - last, event.modifierFlags)
        } else if abs(x - start) >= 3 {
            dragging = true
            surface?.begin()
        } else {
            return
        }
        last = x
    }
    override func mouseUp(with event: NSEvent) {
        if dragging { finish() } else { surface?.click() }
    }
    /// A view removed mid-drag must not leave the undo step held.
    override func viewWillMove(toWindow window: NSWindow?) {
        if window == nil, dragging { finish() }
    }
    private func finish() {
        dragging = false
        surface?.end()
    }
}
