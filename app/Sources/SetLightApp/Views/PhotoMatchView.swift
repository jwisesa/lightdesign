import SetLightCore
import SwiftUI

/// Six clicks on one photo of a room give its size and where the photo was taken from.
struct PhotoMatchView: View {
    let model: AppModel
    let url: URL
    let image: CGImage
    var done: () -> Void
    var back: () -> Void
    @State private var points: [CGPoint] = []   // image pixels
    @State private var name = ""
    @State private var height = 2.8
    @State private var lens: Double
    private let recorded: Bool

    init(model: AppModel, url: URL, image: CGImage, done: @escaping () -> Void, back: @escaping () -> Void) {
        (self.model, self.url, self.image, self.done, self.back) = (model, url, image, done, back)
        let mm = PhotoMatch.equivalentMm(url)
        recorded = mm != nil
        _lens = State(initialValue: mm ?? 24)
    }

    private var size: CGSize { CGSize(width: image.width, height: image.height) }
    private var match: PhotoMatch? {
        PhotoMatch.solve(points: points, image: size, focalPx: PhotoMatch.focalPx(equivalentMm: lens, image: size), height: height)
    }

    var body: some View {
        let match = match, step = points.count, total = PhotoMatch.prompts.count
        VStack(alignment: .leading, spacing: 8) {
            Text(step < total ? "\(step + 1) of \(total) · \(PhotoMatch.prompts[step])"
                 : match == nil ? "These points do not make a room. Undo and click them in the order asked." : "Done. Check the size, then create the room.")
                .font(.headline)
                .foregroundStyle(step == total && match == nil ? Theme.missing : Color.primary)
            picture
            HStack(spacing: 16) {
                Button("Undo Point") { points.removeLast() }.disabled(points.isEmpty)
                Button("Start Over") { points = [] }.disabled(points.isEmpty)
                Spacer()
                if let match {
                    Text("Room \(num(match.width)) × \(num(match.depth)) × \(num(match.height)) m · camera \(num(match.position.y)) m high")
                        .monospacedDigit()
                }
            }
            Form {
                NumberRow(title: "Ceiling height (measured or guessed)", value: $height, unit: "m", range: 1...20)
                NumberRow(title: recorded ? "Lens, 35 mm equivalent (from the photo)" : "Lens, 35 mm equivalent (ASSUMED, not in the photo)",
                          value: $lens, unit: "mm", range: 8...200, step: 1)
                TextField("Name", text: $name)
            }
            .formStyle(.columns)
            Text("Estimate. Use an uncropped photo with the whole far wall in view. Depth is the distance to that wall plus 1 m behind the camera. Furniture and windows are not read; add windows with New Location afterwards.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Back", action: back)
                Spacer()
                Button("Cancel", role: .cancel, action: done).keyboardShortcut(.cancelAction)
                Button("Create and Save") {
                    guard let match else { return }
                    model.createLocation(name: name.trimmingCharacters(in: .whitespaces), match: match, photo: url, size: size)
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(match == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Replaces the room and furniture, puts the camera where the photo was taken and lays the photo over the monitor")
            }
        }
        .padding(16)
    }

    private var picture: some View {
        GeometryReader { g in
            let k = min(g.size.width / size.width, g.size.height / size.height)
            let corner = CGPoint(x: (g.size.width - size.width * k) / 2, y: (g.size.height - size.height * k) / 2)
            let shown = points.map { CGPoint(x: corner.x + $0.x * k, y: corner.y + $0.y * k) }
            ZStack {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                Canvas { context, _ in
                    var path = Path()
                    for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 0), (0, 4), (1, 5)] where b < shown.count && a < shown.count {
                        path.move(to: shown[a])
                        path.addLine(to: shown[b])
                    }
                    context.stroke(path, with: .color(Theme.tape), lineWidth: 1.5)
                    for (i, p) in shown.enumerated() {
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.yellow))
                        context.draw(Text("\(i + 1)").font(.caption.bold()).foregroundStyle(.yellow), at: CGPoint(x: p.x + 10, y: p.y - 10))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { p in
                guard points.count < PhotoMatch.prompts.count, let u = PhotoSample.unit(p, view: g.size, image: size) else { return }
                points.append(CGPoint(x: u.x * size.width, y: u.y * size.height))
            }
            .accessibilityLabel("Room photo. Click the points named above.")
        }
        .background(Theme.viewportSurround)
    }
}
