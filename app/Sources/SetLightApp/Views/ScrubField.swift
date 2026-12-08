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

    /// For `editGesture`: one drag is one undo step.
    @Environment(AppModel.self) private var model
    @State private var typing = false
    @State private var lastX: CGFloat?
    @State private var raw = 0.0       // unrounded, so slow fine drags still accumulate
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if typing {
                TextField(title, value: Binding(get: { value }, set: { set($0) }),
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
                Text(value.formatted(.number.precision(.fractionLength(0...digits))))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(scrub)
                    .help("Drag to adjust (⇧ fine, ⌥ coarse). Click to type.")
                    .accessibilityElement()
                    .accessibilityLabel(title)
                    .accessibilityValue(value.formatted())
                    .accessibilityAdjustableAction { set(value + ($0 == .increment ? step : -step)) }
                    .accessibilityAction { typing = true }
            }
        }
        .monospacedDigit()
        .frame(width: width)
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { g in
                guard let last = lastX else {
                    if abs(g.translation.width) >= 3 {
                        model.editGesture(true)
                        lastX = g.location.x
                        raw = value
                    }
                    return
                }
                let flags = NSEvent.modifierFlags
                raw = Scrub.value(raw, points: g.location.x - last, step: step, range: range,
                                  fine: flags.contains(.shift), coarse: flags.contains(.option))
                lastX = g.location.x
                let scale = pow(10, Double(digits))
                set((raw * scale).rounded() / scale)
            }
            .onEnded { _ in
                if lastX == nil { typing = true } else { model.editGesture(false) }
                lastX = nil
            }
    }

    private func set(_ v: Double) {
        let next = min(max(v, range.lowerBound), range.upperBound)
        if next != value { value = next }
    }
}
