import SetLightCore
import SetLightRender
import SwiftUI
import simd

struct ThirdEyeView: View {
    let model: AppModel
    /// Object being dragged and its offset from the cursor's floor hit.
    @State private var drag: (target: Selection, offset: SIMD3<Double>)?
    @AppStorage("allGizmos") private var allGizmos = false

    private var gizmos: Gizmos {
        if allGizmos { return .all }
        if case .light(let id) = model.selection { return Gizmos(camera: false, lights: [id]) }
        return Gizmos(camera: model.selection == .camera, lights: [])
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                MetalView(model: model, kind: .thirdEye, document: model.document, gizmos: gizmos) { view in
                    view.onDown = { down($0, size) }
                    view.onDrag = { delta, p, flags in dragged(delta, p, flags, size) }
                    view.onScroll = { zoom($0) }
                }
                .accessibilityLabel("Third eye. Arrow keys move the selection.")
                labels(size)
            }
            .overlay(alignment: .bottomLeading) {
                Text("Drag orbit · ⌥ drag pan · scroll zoom · drag object to move · ⇧ drag height")
                    .font(.caption).foregroundStyle(.secondary).padding(6).allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                Toggle("All cones", isOn: $allGizmos)
                    .toggleStyle(.checkbox).controlSize(.small).padding(8)
                    .help("Off: beam cone or camera frustum for the selection only")
            }
            .overlay { FocusEdge(on: model.focusedView == .thirdEye) }
        }
        .clipped()
    }

    private func matrices(_ size: CGSize) -> (view: simd_float4x4, proj: simd_float4x4) {
        ViewMath.orbit(model.document.orbit, aspect: size.width / max(size.height, 1))
    }

    private func screen(_ p: SIMD3<Double>, _ size: CGSize) -> CGPoint? {
        let m = matrices(size)
        return ViewMath.project(p, view: m.view, proj: m.proj, size: size)
    }

    private func position(of target: Selection) -> SIMD3<Double>? {
        switch target {
        case .camera: model.document.camera.position
        case .light(let id): model.document.lights.first { $0.id == id }?.position
        case .character, .room: nil
        }
    }

    private func labels(_ size: CGSize) -> some View {
        let s = model.document
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(s.lights) { light in
                label("\(light.name)  \(num(light.position.y)) m", at: light.position, size,
                      selected: model.selection == .light(light.id), swatch: cctColor(light.cctK ?? 5600))
            }
            label("Camera  \(num(s.camera.position.y)) m", at: s.camera.position, size,
                  selected: model.selection == .camera, swatch: nil)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func label(_ text: String, at p: SIMD3<Double>, _ size: CGSize, selected: Bool, swatch: Color?) -> some View {
        if let point = screen(p, size) {
            HStack(spacing: 4) {
                if let swatch { Circle().fill(swatch).frame(width: 6, height: 6) }
                Text(text).font(.caption).monospacedDigit()
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(selected ? Color.accentColor : Color.black.opacity(0.6))
            .fixedSize()
            .position(x: point.x, y: point.y - 16)
        }
    }

    /// World ray under a point, from the inverse view-projection (Metal clip depth 0...1).
    private func ray(_ p: CGPoint, _ size: CGSize) -> (origin: SIMD3<Double>, direction: SIMD3<Double>) {
        let m = matrices(size)
        let inverse = (m.proj * m.view).inverse
        let x = Float(p.x / size.width * 2 - 1), y = Float(1 - p.y / size.height * 2)
        func world(_ z: Float) -> SIMD3<Double> {
            let v = inverse * SIMD4<Float>(x, y, z, 1)
            return SIMD3<Double>(Double(v.x / v.w), Double(v.y / v.w), Double(v.z / v.w))
        }
        let a = world(0), b = world(1)
        return (a, simd_normalize(b - a))
    }

    /// Hit on the horizontal plane at `height`, so a dragged head stays under the cursor.
    private func hit(_ p: CGPoint, height: Double, _ size: CGSize) -> SIMD3<Double>? {
        let r = ray(p, size)
        guard abs(r.direction.y) > 0.02 else { return nil }
        let t = (height - r.origin.y) / r.direction.y
        return t > 0 ? r.origin + r.direction * t : nil
    }

    private func down(_ p: CGPoint, _ size: CGSize) {
        let targets = model.document.lights.map { Selection.light($0.id) } + [.camera]
        let nearest = targets.compactMap { target -> (Selection, Double)? in
            guard let world = position(of: target), let s = screen(world, size) else { return nil }
            return (target, hypot(s.x - p.x, s.y - p.y))
        }
        .min { $0.1 < $1.1 }
        drag = nil
        guard let (target, distance) = nearest, distance < 18, let world = position(of: target) else { return }
        model.selection = target
        let floor = hit(p, height: world.y, size)
        drag = (target, floor.map { world - $0 } ?? .zero)
    }

    private func dragged(_ delta: CGSize, _ p: CGPoint, _ flags: NSEvent.ModifierFlags, _ size: CGSize) {
        let m = matrices(size)
        // Metres per screen point at the orbit target.
        let scale = 2 * model.document.orbit.distanceM / (Double(abs(m.proj.columns.1.y)) * max(size.height, 1))
        if let drag, let current = position(of: drag.target) {
            var next = current
            if flags.contains(.shift) {
                next.y = max(0, current.y - delta.height * scale)
            } else if let floor = hit(p, height: current.y, size) {
                next.x = floor.x + drag.offset.x
                next.z = floor.z + drag.offset.z
            }
            switch drag.target {
            case .camera: model.document.camera.position = next
            case .light(let id): model.updateLight(id) { $0.position = next }
            case .character, .room: break
            }
        } else if flags.contains(.option) {
            let v = m.view
            let right = SIMD3<Double>(Double(v.columns.0.x), Double(v.columns.1.x), Double(v.columns.2.x))
            let up = SIMD3<Double>(Double(v.columns.0.y), Double(v.columns.1.y), Double(v.columns.2.y))
            model.document.orbit.target += (-delta.width * right + delta.height * up) * scale
        } else {
            model.document.orbit.azimuthDeg -= delta.width * 0.4
            model.document.orbit.elevationDeg = min(max(model.document.orbit.elevationDeg + delta.height * 0.4, -5), 89)
        }
    }

    private func zoom(_ amount: Double) {
        let d = model.document.orbit.distanceM * exp(-amount)
        model.document.orbit.distanceM = min(max(d, 1), 60)
    }
}
