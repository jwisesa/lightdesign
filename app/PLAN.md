# Set Light (native) — Phase 1 plan

Native macOS previz app for film lighting and camera planning. Swift Package (SwiftPM), SwiftUI shell,
MetalKit views. No third-party dependencies, no downloads. Target: Apple M1 Pro 16 GB, macOS 26,
Xcode 27.2 toolchain (Swift 6.4), built and tested from the CLI.

```
cd app
swift build                       # zero warnings, Swift 6 language mode
swift test                        # all checks below
swift run SetLightApp             # interactive app
swift run SetLightApp --render <scene.json> --view monitor|thirdEye --size 1920x1080 --out <png> [--data ../data]
swift run SetLightApp --write-default-scene <scene.json>
```

## Decisions fixed for Phase 1

- **Shaders as a Swift string**, compiled at runtime (`device.makeLibrary(source:options:)`): CLI `swift build`
  may not compile `.metal` resources (unverified). A test compiles the library, so shader errors fail `swift test`.
- **Units**: metres, degrees, kelvin, lux, candela; renderer in luminance (cd/m²), diffuse `L = albedo·E/π`.
- **Exposure** comes from the incident-meter equation `N² = E·t·S / C`, with C = 250 (assumed, a common
  flat-diffuser constant). The scale from scene luminance to linear output is
  `k = π · t · S / (C · T²)`. Middle grey (an 18% card at the metered stop) lands on 0.18 linear.
  T-stop drives exposure. Depth of field uses the f-stop, taken as equal to the T-stop when the lens gives no f-stop (assumed).
- **FOV**: `hFOV = 2·atan(sensorWidth / 2f)`; monitor shows the sensor mode's aspect, letterboxed, frame lines inside.
- **Depth of field**: thin-lens blur circle per pixel from depth; acceptable circle = sensor diagonal / 1500 (assumed).
- **Spot beam**: the datasheet beam angle is the full angle where intensity falls to 50%.
  The profile is Gaussian, `I(θ) = I0·exp(-ln2·(θ/(β/2))²)`, cut to 0 beyond 1.5·β (assumed shape).
- **Soft panel**: Lambertian rectangle. `I0 = E·d²` on axis. It is sampled as 4×4 point emitters of I0/16 · cosθ.
  One shadow map from the panel centre, with the shadow filter widened by panel size (approximate).
- **Missing photometry is never invented.** No usable `photometry` entry → status MISSING and the light outputs 0.
  The user can type a candela value. It is stored as `candelaOverride` and always shown as ASSUMED.
- **Shadows**: one 2048² depth map per light, in a texture array. Up to 8 shadowed lights; extra lights get none.
- **Swift 6 concurrency**: `Renderer` and the app model are `@MainActor`. Core types are `Sendable` values.
- Out of scope: realistic characters, IES, modifiers, path tracing, animation. (Undo and overhead plan export came later.)

## Override: cameras (replaces the original seed-camera idea)

`data/cameras.json` already exists (109 researched cameras). **Never overwrite or edit it.** Schema:
`{id,brand,model,mount,modes:[{name,sensor_w_mm,sensor_h_mm,px_w,px_h}],base_iso,dynamic_range_stops,log_curve,status,source_url,accessed,confidence}`,
many values null. Nullable fields are Optional. Modes without sensor size are unusable: decoding moves their names to
`CameraBody.unusableModes`, and `Catalog.load` reports each as a `CatalogIssue`. A body with no usable mode is
dropped with an issue, so every `catalog.cameras` entry has at least one mode.
`SceneFile.defaultScene` must handle a null `base_iso` (keep ISO 800, assumed).
Real fixture data also uses modifier "bare" and has nulls inside `cct` and `size_mm`.

## File tree and ownership

L = lead (writes first, alone), A/B/C/D = work packages. No file has two owners.

```
app/
  PLAN.md                                   L
  Package.swift                             L
  Sources/
    SetLightCore/
      Types.swift                           L   shared contract (below)
      Catalog.swift                         A   load data/*.json, tolerant decoding, issues list
      Photometry.swift                      A   resolve output, CCT, render lights, illuminance meter
      Optics.swift                          A   FOV, DOF, CoC in pixels
      Exposure.swift                        A   shutter, exposure scale, incident stop
      Colorimetry.swift                     A   CCT -> linear Rec.709 RGB (luminance 1)
      ViewMath.swift                        A   view/projection matrices, orbit camera, project()
      SceneFile.swift                       A   save/load/default scene, schema version
      Geometry/Primitives.swift             D   box, cylinder, cone, sphere, capsule, grid, lines
      Geometry/SceneMeshes.swift            D   room, mannequin, stands, fixture heads, camera body, gizmos
    SetLightRender/
      Renderer.swift                        B   (L writes compiling stub with final public API)
      Shaders.swift                         B   MSL source string
      ShadowMaps.swift                      B
      PostProcess.swift                     B   DOF, exposure, tone map, false color
      ImageExport.swift                     B   CGImage -> PNG (ImageIO)
    SetLightApp/
      Main.swift                            L   `--render` / `--write-default-scene` -> Headless, else app
      Headless.swift                        B
      SetLightApp.swift                     C   App, window, commands, activation policy
      AppModel.swift                        C   @Observable state, catalog, document, selection
      Theme.swift                           C
      Views/{ContentView,MetalView,MonitorView,ThirdEyeView,InspectorView,SceneListView}.swift   C
  Tests/
    SetLightCoreTests/CoreTests.swift       A
    SetLightCoreTests/GeometryTests.swift   D
    SetLightRenderTests/RenderTests.swift   B
  renders/                                  output of the PNG checks (gitignored)
data/
  cameras.json                              --  EXISTS (109 researched bodies); read-only, never edit
  lenses.json                               A   generic prime set, status "generic"
  fixtures/{aputure,nanlux,godox}.json      other agents; read-only for this app
```

## Order

1. **L** writes `Package.swift`, `Types.swift`, `Main.swift`, and a compiling stub (trivial return, never traps) for every
   function in the table below, inside the owner's file. Ownership of that file then passes to the owner. `swift build` passes.
2. **A, B, C, D run in parallel.** Each touches only its own files. Each runs `swift build` and its own tests before handing back.
3. **L** integrates, runs the full `swift test`, renders the PNGs and checks them visually, then launches the app.

### Package.swift (L)

```swift
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "SetLight",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SetLightCore"),
        .target(name: "SetLightRender", dependencies: ["SetLightCore"]),
        .executableTarget(name: "SetLightApp", dependencies: ["SetLightCore", "SetLightRender"]),
        .testTarget(name: "SetLightCoreTests", dependencies: ["SetLightCore"]),
        .testTarget(name: "SetLightRenderTests", dependencies: ["SetLightRender", "SetLightCore"]),
    ]
)
```

## Shared contract — `Sources/SetLightCore/Types.swift` (L)

```swift
import Foundation
import simd
// L also writes an explicit `public init` per struct with the defaults shown: synthesized memberwise
// inits are internal and other modules could not build these values. Omitted here for length.

// MARK: Catalog data (decoded with keyDecodingStrategy = .convertFromSnakeCase)

public struct PhotometryPoint: Codable, Hashable, Sendable {
    public var lux: Double; public var distanceM: Double
    public var modifier: String?      // nil, "none", "reflector", "fresnel spot", ...
    public var cct: Double?; public var beamDeg: Double?
}
public struct FixtureSpec: Codable, Hashable, Sendable, Identifiable {
    public var id: String; public var brand: String; public var line: String?; public var model: String
    public var kind: String           // free text from data; mapped with FixtureKind(kindString:)
    public var watts: Double?; public var cct: [Double?]?   // [min, max]; data has nulls
    public var rgb: Bool?; public var photometry: [PhotometryPoint]?
    public var sizeMm: [Double?]?     // [w, h] or [w, h, d]; data has nulls; unusable -> default + CatalogIssue
    public var mount: String?; public var status: String?; public var sourceUrl: String?
    public var accessed: String?; public var confidence: String?
}
public enum FixtureKind: String, Codable, Sendable { case spot, panel }  // Phase 1 render kinds
public extension FixtureKind {
    /// panel/mat/tube/softbox-like strings -> .panel, everything else -> .spot
    init(kindString: String) {
        let k = kindString.lowercased()
        self = ["panel", "mat", "tube", "soft", "flex"].contains { k.contains($0) } ? .panel : .spot
    }
}
// data/cameras.json (read-only). With .convertFromSnakeCase, sensor_w_mm arrives as "sensorWMm".
public struct SensorMode: Codable, Hashable, Sendable {
    public var name: String; public var widthMm: Double; public var heightMm: Double
    public var pxW: Int?; public var pxH: Int?
    enum CodingKeys: String, CodingKey { case name, widthMm = "sensorWMm", heightMm = "sensorHMm", pxW, pxH }
}
public struct CameraBody: Codable, Hashable, Sendable, Identifiable {
    public var id: String; public var brand: String; public var model: String; public var mount: String?
    public var modes: [SensorMode]          // usable modes only (both sensor dimensions present)
    public var unusableModes: [String]      // dropped mode names; Catalog.load reports each as a CatalogIssue
    public var baseIso: [Double]?; public var dynamicRangeStops: Double?; public var logCurve: String?
    public var status: String?; public var sourceUrl: String?; public var accessed: String?; public var confidence: String?
}
public extension CameraBody {
    init(from decoder: any Decoder) throws {
        struct RawMode: Decodable { var name: String; var sensorWMm: Double?; var sensorHMm: Double?; var pxW: Int?; var pxH: Int? }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decode([RawMode].self, forKey: .modes)
        self.init(
            id: try c.decode(String.self, forKey: .id), brand: try c.decode(String.self, forKey: .brand),
            model: try c.decode(String.self, forKey: .model), mount: try c.decodeIfPresent(String.self, forKey: .mount),
            modes: raw.compactMap { m in
                guard let w = m.sensorWMm, let h = m.sensorHMm else { return nil }
                return SensorMode(name: m.name, widthMm: w, heightMm: h, pxW: m.pxW, pxH: m.pxH)
            },
            unusableModes: raw.filter { $0.sensorWMm == nil || $0.sensorHMm == nil }.map(\.name),
            baseIso: try c.decodeIfPresent([Double].self, forKey: .baseIso),
            dynamicRangeStops: try c.decodeIfPresent(Double.self, forKey: .dynamicRangeStops),
            logCurve: try c.decodeIfPresent(String.self, forKey: .logCurve),
            status: try c.decodeIfPresent(String.self, forKey: .status),
            sourceUrl: try c.decodeIfPresent(String.self, forKey: .sourceUrl),
            accessed: try c.decodeIfPresent(String.self, forKey: .accessed),
            confidence: try c.decodeIfPresent(String.self, forKey: .confidence))
    }
}
public struct LensSeries: Codable, Hashable, Sendable, Identifiable {
    public var id: String; public var name: String; public var focalsMm: [Double]
    public var tStop: Double; public var fStop: Double?   // widest
    public var closeFocusM: Double?; public var status: String
}
public struct CatalogIssue: Hashable, Sendable { public var file: String; public var message: String }

public struct Catalog: Sendable {
    public var fixtures: [FixtureSpec]; public var cameras: [CameraBody]; public var lenses: [LensSeries]
    public var issues: [CatalogIssue]  // shown in the UI, never silently dropped
}
// MARK: Scene document (file: *.setlight.json). Fields added after v1 must be Optional.

public struct Room: Codable, Equatable, Sendable {
    public var width = 6.0, depth = 5.0, height = 3.0, hasCeiling = false
    public var wallAlbedo = 0.6, floorAlbedo = 0.3, ceilingAlbedo = 0.8   // assumed
}
public struct CameraRig: Codable, Equatable, Sendable {
    public var bodyId: String; public var sensorMode: String; public var lensId: String
    public var focalMm = 35.0, position = SIMD3<Double>(0, 1.6, 3.5)   // x, y(up), z
    public var yawDeg = 0.0, pitchDeg = 0.0, rollDeg = 0.0
    public var focusM = 3.5, tStop = 2.8, shutterAngleDeg = 180.0, fps = 24.0, iso = 800.0
    public var frameLineAspect: Double? = 2.39
}
public struct Mannequin: Codable, Equatable, Sendable {
    public var heightM = 1.75, yawDeg = 0.0, albedo = 0.35  // albedo: assumed skin/wardrobe average
    public var position = SIMD3<Double>(0, 0, 0)
}
public enum StandKind: String, Codable, Sendable, CaseIterable { case cStand, comboStand, none }

public struct LightInstance: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID(); public var fixtureId: String; public var name: String
    public var position: SIMD3<Double>  // head centre; y = head height above floor
    public var yawDeg = 0.0, tiltDeg = -20.0, dimmer = 1.0     // dimmer 0...1, linear output
    public var cctK: Double?, beamDegOverride: Double?          // nil -> fixture default / spot-flood setting
    public var candelaOverride: Double?                         // user value, always labelled ASSUMED
    public var stand: StandKind = .cStand, castsShadows = true
}
public struct OrbitState: Codable, Equatable, Sendable {
    public var target = SIMD3<Double>(0, 1, 0), azimuthDeg = 35.0, elevationDeg = 30.0, distanceM = 12.0
}
public struct SceneDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var schemaVersion = SceneDocument.currentVersion
    public var room = Room(); public var camera: CameraRig; public var character = Mannequin()
    public var lights: [LightInstance] = []; public var orbit = OrbitState(); public var falseColor = false
}
// MARK: Derived values for UI and renderer

public enum PhotometryBasis: Equatable, Sendable {
    case datasheet(PhotometryPoint)     // shown as DATASHEET (+ fixture confidence)
    case assumed(String)                // reason, shown as ASSUMED
    case missing                        // shown as MISSING; output 0
}
public struct RenderLight: Sendable {
    public var id: UUID; public var kind: FixtureKind
    public var position: SIMD3<Float>; public var direction: SIMD3<Float>  // unit, beam axis
    public var candela: Float; public var beamDeg: Float                   // on-axis, after dimmer
    public var rgb: SIMD3<Float>; public var panelSizeM: SIMD2<Float>      // linear Rec.709 lum 1; panel only
    public var castsShadows: Bool
}
public enum ViewKind: String, Codable, Sendable { case monitor, thirdEye }

public struct Mesh: Sendable {
    public var positions: [SIMD3<Float>]; public var normals: [SIMD3<Float>]; public var indices: [UInt32]
    public var isLines = false          // gizmos, frustum, cones, grid
}
public enum Material: Sendable {      // emissive: panel faces, fixture lenses; overlay: unlit, third eye
    case diffuse(albedo: SIMD3<Float>), emissive(nits: Float, rgb: SIMD3<Float>), overlay(rgb: SIMD3<Float>)
}
public struct DrawItem {               // not Sendable: built and used on the main actor
    public var mesh: Mesh; public var transform: simd_float4x4; public var material: Material
    public var views: Set<ViewKind>; public var castsShadow: Bool   // gizmos: [.thirdEye]; set, stands: both
}
```

### Cross-package functions (L stubs them, owner implements)

| Owner | Signature |
|---|---|
| A | `Catalog.load(dataDir: URL) -> Catalog` (never throws; bad files/entries become `issues`) |
| A | `Photometry.resolve(_ f: FixtureSpec, _ l: LightInstance) -> (candela: Double, beamDeg: Double, basis: PhotometryBasis)` |
| A | `Photometry.renderLights(_ s: SceneDocument, _ c: Catalog) -> [RenderLight]` |
| A | `Photometry.illuminance(at: SIMD3<Double>, normal: SIMD3<Double>, _ s: SceneDocument, _ c: Catalog) -> [(UUID, Double)]` (no occlusion) |
| A | `Optics.horizontalFOVDeg(focalMm:sensorWidthMm:)`, `Optics.dof(focalMm:fStop:focusM:cocMm:) -> (nearM: Double, farM: Double)`, `Optics.cocPixels(depthM:camera:sensor:imageWidthPx:) -> Double` |
| A | `Exposure.shutterSeconds(angleDeg:fps:)`, `Exposure.scale(tStop:shutterS:iso:) -> Double`, `Exposure.incidentTStop(lux:shutterS:iso:) -> Double` |
| A | `Colorimetry.rgb(cctK:) -> SIMD3<Double>` |
| A | `ViewMath.camera(_ rig: CameraRig, sensor: SensorMode, aspect: Double) -> (view: simd_float4x4, proj: simd_float4x4)`, `ViewMath.orbit(_ o: OrbitState, aspect: Double) -> (view, proj)`, `ViewMath.project(_ p: SIMD3<Double>, view:proj:size:) -> CGPoint?` |
| A | `SceneFile.encode(_:) -> Data`, `SceneFile.decode(_:) throws -> SceneDocument`, `SceneFile.defaultScene(_ c: Catalog) -> SceneDocument` |
| D | `SceneMeshes.build(_ s: SceneDocument, _ c: Catalog) -> [DrawItem]` |
| B | `@MainActor final class Renderer { init(device: MTLDevice) throws; func draw(_ s: SceneDocument, _ c: Catalog, view: ViewKind, into: MTLRenderPassDescriptor, size: CGSize, commandBuffer: MTLCommandBuffer); func renderImage(_ s:, _ c:, view:, width: Int, height: Int) throws -> CGImage; func renderLinear(...) throws -> [SIMD4<Float>] }` |
| B | `Headless.run(arguments: [String]) -> Int32` |

## Work packages

### WP-A — Core maths and data (Haiku)
Files: the A rows in the tree, plus `data/lenses.json`. `data/cameras.json` is read-only.
- Fixture files may be a top-level array or `{"fixtures": [...]}`. Decode each entry on its own,
  so one bad entry yields one `CatalogIssue` and the rest still load.
- Resolve rule: use the photometry point whose modifier is nil/"none"/"bare"/"reflector" and whose cct is closest
  to the requested one. Candela is `I = lux·d²`. A point with no beam → kind default
  (spot 40°, panel 110°), marked `.assumed("beam angle not in datasheet")`. No points → `.missing`.
- Cameras: load `data/cameras.json` as is (see Override). Lenses: one generic prime set 18/25/35/50/85/135 at T2.0.

Checks (`swift test --filter SetLightCoreTests`):
1. `horizontalFOVDeg(35, 36.7)` = 55.33° ±0.01.
2. `dof(50, 2.8, 3.0, 0.025)` gives near 2.771 m and far 3.270 m, each ±0.005.
3. A fixture at 3000 lx @ 3 m resolves to 27000 cd. `illuminance` 2 m away on the beam axis: 6750 lx with the
   surface facing the light, 3375 lx with the surface normal tilted 60° from it.
4. `incidentTStop(lux: 1000, shutterS: 1/50, iso: 800)` = 8.0 ±0.01. At that stop,
   `scale · 0.18·1000/π` = 0.18 ±0.001.
5. `Catalog.load` on the real `../data` returns at least 1 fixture, if the files exist. Every fixture without photometry
   resolves `.missing` with candela 0. An inline JSON string with one malformed entry loads the
   other entries and reports exactly one issue.
6. `SceneFile` round trip is `==`. A v1 file with the optional keys removed still decodes.
7. `Colorimetry`: red/blue ratio at 3200 K > ratio at 5600 K, and luminance = 1 ±0.01 for both.

### WP-D — Procedural geometry (Haiku)
Files: `Geometry/*`, `GeometryTests.swift`.
- Room: floor, 4 walls and an optional ceiling, with normals facing inward.
- Mannequin: capsules and spheres proportioned from height (8-head figure).
- Stands: C-stand (3 legs, ~0.9 m footprint, 2 risers), combo stand (~1.2 m footprint). The riser always
  ends at the head's yoke, so the stand height follows the light height.
- Fixture heads: spot is a cylinder with an emissive front; panel is a box sized from `sizeMm`.
  When `sizeMm` is missing, use 300×300 mm, marked assumed in the inspector.
- Gizmos (`.thirdEye` only, lines): camera body + true-FOV frustum to the focus distance, light cones to the
  50% beam angle, floor grid at 1 m.

Checks (`swift test --filter GeometryTests`):
1. Stand top = head height ±1 mm for heights 0.5 m, 2.0 m and 3.5 m.
2. Mannequin bounding box height = `heightM` ±1%.
3. All triangle meshes: index count divisible by 3, normals unit length, no NaN.
4. The frustum's far-edge half-width matches `focusM·tan(hFOV/2)` ±1 mm.

### WP-B — Metal renderer and headless render (Sonnet)
Files: `SetLightRender/*`, `Headless.swift`, `RenderTests.swift`.
- Pipeline: shadow pass per shadowed light → forward pass into `rgba16Float` + `depth32Float` (Lambert, cd/m²)
  → post: exposure `k`, depth of field (gather, radius from per-pixel `cocPixels`, max 32 px), filmic tone map
  (0.18 → ~0.46 display), optional false color. Third eye: fixed exposure, no depth of field.
- `renderLinear` returns the HDR buffer after exposure, before tone mapping (for tests).
- Headless: parse the flags, load the catalog and scene, render, write the PNG, and return a non-zero exit code on any error.

Checks (`swift test --filter SetLightRenderTests`; each also writes `app/renders/*.png`):
1. The shader library compiles.
2. **Grey card:** an 18% card faces a spot that gives 1000 lx. The camera is at T8, 180° at 25 fps (1/50 s), ISO 800.
   The centre pixel's linear value = 0.18 within ±1/3 stop (0.143–0.227).
3. **Inverse square:** the same card at twice the distance reads −2.0 ±0.15 stops.
4. **Shadow:** a box blocks the light. The shadowed floor pixel is < 5% of the lit floor pixel.
5. **Depth of field:** an edge target at twice the focus distance has a 10–90% edge width within ±30% of `cocPixels`.
   At the focus distance, the edge width is ≤ 2 px.
6. **Performance:** 100 frames at 1920×1080 with 4 shadowed lights. The test prints the average frame time
   and fails above 33 ms. The target is ≤ 16 ms on the M1 Pro (still to be measured).
7. **Visual review (L):** `--write-default-scene renders/default.setlight.json`, then `--render` it to
   `renders/monitor.png` (room, mannequin, soft key, hard back light, blur off the focus plane) and
   `renders/thirdeye.png` (stands, cones, frustum, grid).

### WP-C — SwiftUI app and interaction (Sonnet)
Files: `SetLightApp.swift`, `AppModel.swift`, `Theme.swift`, `Views/*`.
- At launch, call `NSApplication.shared.setActivationPolicy(.regular)` and `activate()`. This is needed because a SwiftPM executable has no app bundle.
- Data folder: the `--data` flag, otherwise search upward from the current directory for `data/fixtures`.
- **Layout** (`NavigationSplitView`): sidebar = scene outline (Camera, Character, Room, Lights) + fixture catalog
  by brand with search; centre = `VSplitView`, monitor (letterboxed, sensor aspect) over third eye, swappable;
  right = inspector (⌥⌘I).
- **Monitor overlays** (SwiftUI over the MTKView): frame lines, 90% safe area; bottom strip with body, mode, lens,
  focal length, T-stop, shutter, ISO, focus, near/far DOF, incident stop at the face; lux per light.
- **Third eye**: input, gizmos, views and snapping follow section 3 of REFERENCE.md (maths in `Interaction.swift`).
  Labels via `ViewMath.project`: name + head height ("2.40 m"), lens height.
- **Inspector**: `Form`, `.formStyle(.grouped)`, every number with unit and stepper. Light: fixture, status badge,
  source link, accessed + confidence, dimmer, CCT (clamped to range), beam, stand, "Aim at character";
  "Assumed candela" field only when MISSING.
- **Commands**: ⌘N, ⌘O, ⌘S, ⇧⌘S (`fileImporter`/`fileExporter`, `.setlight.json`), ⌫ deletes the selected light,
  ⌘1 and ⌘2 focus the monitor or third eye, X toggles false color, F frames the selection.
- Catalog issues appear in a sheet opened from a warning button in the toolbar. They are never hidden.

Checks:
1. `swift build` with no warnings.
2. L runs `swift run SetLightApp` and screenshots the window: both views render; moving a light in the third eye
   moves it in the monitor; one T-stop change shifts the false color band by one stop; save, quit, reopen gives
   the same scene; a fixture with no photometry shows MISSING and lights nothing.

## UI direction

The reference is professional native tools (DaVinci Resolve, Final Cut, Logic, Capture One), not a web dashboard.
- **Controls**: stock AppKit/SwiftUI throughout (`Form`, `Picker`, `Stepper`, `Slider`, `Toggle`, toolbar,
  sidebar, Settings scene). Window chrome, menus and keyboard handling follow macOS conventions.
- **Color**: dark appearance forced. Surfaces in neutral greys only, no tinted backgrounds, no gradients,
  no glass blobs, no glow, no drop shadows on panels. Colour carries meaning only: system accent for
  selection; amber ASSUMED, red MISSING, neutral DATASHEET; third-eye lights drawn in their CCT colour.
- **Type**: SF Pro at system sizes. `.monospacedDigit()` on every number. Units in secondary colour.
  Labels are terse and use set terminology (T-stop, shutter angle, CCT, head height, throw).
- **Density**: compact controls (`.controlSize(.small)` in the inspector). No cards, no rounded tiles, no
  empty hero areas, no emoji, SF Symbols only. The image is the hero: viewports take at least 70% of the window.
- **Honesty in the UI**: every derived number can show where it came from (hover help names the datasheet
  row or the assumption). The picker shows each camera's `confidence`; null values show as unknown.

## Phase 2+ (not now)
Modifiers (softbox, grid, diffusion frames, flags, bounce boards), more fixtures as data lands, a realistic character
(USDZ via Model I/O or a glTF loader written in-house), IES, floor plan export (SVG/PDF), path-traced stills
(Metal ray tracing, which is compute-only on M1), log curves and `.cube` LUTs, camera and character motion.
