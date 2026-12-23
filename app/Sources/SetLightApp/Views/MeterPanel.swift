import SetLightCore
import SwiftUI

/// The incident light meter and middle-grey help, over the third eye.
struct MeterPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        _ = model.bounceLux   // redraw when the bounce solution changes
        let r = model.meterReading()
        let camera = model.document.camera
        let t = Exposure.incidentTStop(lux: r.total, shutterS: model.shutterSeconds, iso: camera.iso)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                TapeLabel("Light meter")
                Spacer()
                Button { model.meterOn = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel("Close light meter")
            }
            HStack {
                Button("At Face") { model.meterPoint = nil; model.placingMeter = false }
                Button(model.placingMeter ? "Click the set…" : "Place at Click") { model.placingMeter.toggle() }
            }
            Picker("Dome toward", selection: $model.meterAim) {
                Text("Camera").tag(AppModel.MeterAim.camera)
                Text("Up").tag(AppModel.MeterAim.up)
                ForEach(model.document.lights) { Text($0.name).tag(AppModel.MeterAim.light($0.id)) }
            }
            Text("\(num(r.total, 0)) lx  ·  \(num(r.total / 10.7639, 1)) fc").font(.title3).monospacedDigit()
            Text(r.total > 0 ? "T\(num(t, 1)) at ISO \(num(camera.iso, 0)), 1/\(num(1 / model.shutterSeconds, 0)) s" : "No light").monospacedDigit()
            ForEach(r.lights.indices, id: \.self) { i in
                Text("\(r.lights[i].name): \(num(r.lights[i].lux, 0)) lx").foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Text("Bounce: \(num(r.bounce, 0)) lx").foregroundStyle(.secondary).monospacedDigit()
            if let key = r.key, let ratio = Exposure.keyFillRatio(total: r.total, key: key.lux) {
                Text("Key:fill \(num(ratio, 1)):1  ·  \(num(log2(ratio), 1)) stops").monospacedDigit()
                    .help("Key = the strongest direct source here (\(key.name)). Ratio = (key + fill) : fill, where fill is all other light at this point.")
                Text("Key: \(key.name)").foregroundStyle(.secondary).lineLimit(1)
            }
            if let grey = model.middleGrey(lux: r.total) {
                Divider()
                Text("18% grey at middle grey (now \(stops(r.total))):")
                HStack {
                    Button("Set T\(grey.tStop.formatted())") { model.step { model.document.camera.tStop = grey.tStop } }
                    Button("Set ISO \(num(grey.iso, 0))") { model.step { model.document.camera.iso = grey.iso } }
                }
                .help("Nearest marked setting; the lens and ISO range may not reach it")
            }
            if UserDefaults.standard.bool(forKey: "showSources") { Text("ASSUMED C = 250. Grip, barn doors and people block; walls and props do not. Bounce is estimated.")
                .font(.caption2).foregroundStyle(Theme.assumed).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.caption)
        .controlSize(.small)
        .padding(8)
        .frame(width: 230)
        .background(Theme.ground.opacity(0.94), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
    }

    /// How far the current settings are from middle grey at this reading.
    private func stops(_ lux: Double) -> String {
        let c = model.document.camera
        let over = log2(Exposure.scale(tStop: c.tStop, shutterS: model.shutterSeconds, iso: c.iso) * lux / .pi)
        return String(format: "%+.1f stops", over)
    }
}
