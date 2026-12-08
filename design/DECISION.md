# UI direction: decision and implementation spec

Mockups (open in a browser; self-contained, 1440×900, no network):

- `a-road-case.html`: **A. Road Case** (recommended)
- `b-plot.html`: **B. Plot**
- `c-gel-book.html`: **C. Gel Book**

The viewport pictures are the app's own renders (`app/renders/monitor.png`, `thirdeye.png`), inlined as JPEG.
Fixture names, wattages, CCT ranges and DATASHEET/MISSING states come from `data/fixtures/*.json` and the default
scene. Lux, stops and depth of field are worked by hand from those values and are illustrative only.
The fixture thumbnails are placeholder line drawings. BACKLOG asks for thumbnails rendered from our own 3D models.

Method note: the impeccable workflow's PRODUCT.md, concept roll and decision page were skipped. They need files
outside `design/`. The directions come from the film-set world below, checked against PLAN.md "UI direction" and
REFERENCE.md.

## The three directions

### A. Road Case
- **World:** the grip and electric truck. Black cases with aluminium edges. White camera tape labels written in caps.
  Foam inserts cut to the shape of each unit. Coloured spike tape marks on a stage floor.
- **Layout:** today's structure. Sidebar has the scene outline, then the catalog in case drawers. The centre has the
  monitor, a camera report strip, the timeline slot (Phase G) and the third eye. The inspector is on the right.
- **Type:** SF Pro for UI and numbers (tabular). DIN Condensed Bold, in caps, only on tape labels, section heads and
  readout keys. Both fonts ship with macOS.
- **Colour:** warm-neutral blacks. The viewport surround is pure neutral. Tape white `#EBE7DC` marks headers and the
  selection. Each light gets one spike-tape colour as its identity everywhere. Amber means ASSUMED and red means
  MISSING; no spike colour uses either.
- **Signatures:** torn-tape section heads; a foam pocket behind each catalog thumbnail; a spike-tape T mark per light
  in the outline, the readout and the third-eye labels.
- **Risk:** tape labels can tip into costume if they spread. Keep them to section heads only, never on buttons or values.

### B. Plot
- **World:** the gaffer's light plot and instrument schedule, printed as a whiteprint: violet-blue line on pale paper,
  with a title block.
- **Layout:** monitor and a top-view plan sit side by side. Below them is a lighting schedule: every light in one
  table, with editable cells. The inspector is a drawing title block. The left column is a symbol library.
- **Type:** Avenir Next Condensed caps for captions; SF Pro for values.
- **Colour:** light paper ground. The monitor sits in an 18% grey mat so the picture is judged against neutral grey.
  Line colour is `#2E3A8F`, with red pencil for MISSING.
- **Signatures:** the schedule table, unit numbers in circles, plan dimension strings and a scale bar.
- **Risk:** a light window around a picture you are exposing. Even with the grey mat, eyes adapt to the paper and the
  image reads darker than it is. It also breaks PLAN.md's forced dark appearance. The schedule needs new table
  editing, which is a behaviour change.

### C. Gel Book
- **World:** the Lee/Rosco swatch book. Colour is the material of light.
- **Layout:** the third eye fills the window. The monitor floats top right. Lights are swatch cards in a left rail,
  and the selected card opens into the inspector. The catalog is a swatch strip under a slim timeline.
- **Type:** SF Pro, with Helvetica Neue Condensed Bold for the swatch numerals.
- **Colour:** neutral near-black. Each light card carries its CCT colour. Each catalog chip carries its datasheet CCT
  range as a gradient bar. That bar is honest and data-driven, and it is the best single idea across the three.
- **Risk:** the floating monitor is small and covers the set. The inline inspector moves content as selection
  changes. Both mean new window and layout behaviour.

## Comparison

| | A. Road Case | B. Plot | C. Gel Book |
|---|---|---|---|
| Neutral surround for judging exposure | yes | grey mat inside a light window (weak) | yes |
| Image share at 1800×1100 default | ≈70% width, unchanged | ≈62% (schedule takes height) | ≈80%, but the monitor is small |
| Character from the film-set world | strong, contained in labels | strong, whole window | strong, colour-led |
| Fits today's SwiftUI structure | same views, restyled | needs a new schedule table and plan view | needs floating panes and an inline inspector |
| Behaviour change needed | none | table editing, plan as default third eye | floating monitor, inline inspector |
| Provenance (DATASHEET/ASSUMED/MISSING) | kept, colours reserved | kept, red pencil | kept; MISSING drawn as a hatched swatch |
| Cost for one Sonnet pass | small: about 6 files, view code only | large | large |

**Recommendation: A. Road Case.** It is the only direction a Sonnet agent can apply without touching behaviour. It
keeps the image on neutral black. It gives the app a voice from the set without turning controls into props.

Two ideas are taken from the other directions:

- **From C, the CCT range bar.** Each catalog row gets a 3 pt bar showing the fixture's datasheet CCT range, drawn
  with the existing `cctColor`. A fixture with no `cct` gets no bar. This uses data the app already has.
- **From B, the schedule.** Logged as a later feature, not part of this pass: a "Lights" table tab in the lower pane
  once Phase G's timeline exists. B also shows the timeline and schedule can share one strip.

Not applied from the mockup (stock-control limits; behaviour stays as it is):

- **Fixture type chips.** The type and brand filters stay as Pickers.
- **Catalog grid.** The 3-column foam grid becomes List rows with a foam pocket at the left edge. This keeps List
  selection, Return to add and double-click.
- **Tape-white list selection.** Try `.tint(Theme.tape)` on the sidebar List. If macOS keeps the system accent,
  leave it.

## Motion

House rule: this is a tool used all day, so nothing moves unless a state change would otherwise be missed.
Keyboard actions never animate. Labels and gizmos in the third eye track the scene 1:1, with no smoothing.

| # | Where | Today | Purpose | Frequency | Motion (exact) |
|---|---|---|---|---|---|
| 1 | `MonitorView` coverage warning banner | appears and vanishes instantly when lens or sensor changes | state indication | occasional | `.transition(.opacity)` + `.animation(.easeOut(duration: 0.15), value: warning)`. Opacity only, so it stays the same under Reduce Motion. |
| 2 | Photometry `Badge` (DATASHEET ↔ ASSUMED ↔ MISSING) when an assumed candela is typed or cleared | text swaps | state indication | occasional | `.contentTransition(.opacity)` + `.animation(.easeOut(duration: 0.12), value: basis.label)` |
| 3 | `TapeButtonStyle`, only if a custom button style is added (the spec adds none) | n/a | feedback | tens/day | `scaleEffect(configuration.isPressed ? 0.97 : 1)` with `.animation(.easeOut(duration: 0.10), value: configuration.isPressed)`. Stock buttons keep AppKit feedback. |
| 4 | Later, BACKLOG: fixture dropped onto the third eye | n/a | spatial consistency (where it landed) | occasional | Spike-colour ring at the drop point: scale 0.85→1.0 and opacity 0→1 over 0.18 s `easeOut`, then opacity →0 over 0.14 s. Reduce Motion: opacity only. |
| 5 | Later, Phase G: timeline playhead | n/a | n/a | continuous | Driven by the playback clock, `linear`, no easing. Scrubbing follows the pointer 1:1. A recorded key (K) appears with no animation. |

Deferred, because each needs a behaviour decision first:

- **Smooth Frame Selection (F, ⇧F, menu Frame).** Glide the orbit to the target with a critically damped spring
  (`.spring(response: 0.22, dampingFraction: 1.0)`). Any orbit, pan or zoom input cancels it at once. Instant under
  Reduce Motion. It helps orientation, like Blender's smooth view, but F is a keyboard action. Ask the user first.

Rejected:

- **Inspector content swap on selection change:** tens to hundreds of times a day, so it must be instant.
- **Q/W/E/R tool switch, X false colour, ⌘1/⌘2 focus, ⌥⌘X swap views:** keyboard actions.
- **Outliner rows on add, duplicate or delete:** undo would replay them. The third eye already shows the change.
- **Staggered catalog entrance:** decoration on a list that is read and searched.
- **Easing on third-eye labels and gizmos:** they must stay glued to the geometry.

## SwiftUI implementation spec (direction A)

### Scope and rules
- Change only how things look. Do not change any model property, binding, gesture, key handling, command, file format
  or test. `AppModel.swift`, `SetLightApp.swift`, `ContentView.swift`, `Headless.swift`, `Main.swift`, SetLightCore and
  SetLightRender stay untouched.
- Files touched: `Theme.swift`, `Views/SceneListView.swift`, `Views/InspectorView.swift`, `Views/MonitorView.swift`,
  `Views/ThirdEyeView.swift`, `Views/MetalView.swift` (only `FocusEdge`).
- Keep stock controls (`Form`, `Picker`, `Toggle`, `Slider`, `ScrubField`, `List`, `DisclosureGroup`, toolbar).
- Gate: `swift build` with zero warnings, then `swift test` all green. Then run the app and screenshot it next to
  `design/a-road-case.html`.

### Tokens (`Theme.swift`; replace the enum body, keep `assumed`/`missing` names)
```swift
enum Theme {
    // surfaces (dark appearance is already forced)
    static let viewportSurround = Color(white: 0.043)              // #0B0B0B, neutral, never tinted
    static let ground  = Color(red: 0.071, green: 0.071, blue: 0.067) // #121211
    static let panel   = Color(red: 0.098, green: 0.098, blue: 0.094) // #191918  monitor strip, timeline
    static let panel2  = Color(red: 0.122, green: 0.122, blue: 0.114) // #1F1F1D  drawer headers
    static let edge    = Color(red: 0.173, green: 0.173, blue: 0.161) // #2C2C29  1 px rules
    static let pocket  = Color(white: 0.047)                       // #0C0C0C  foam pocket
    static let strip   = panel                                     // keep the old name for callers
    // tape
    static let tape    = Color(red: 0.922, green: 0.906, blue: 0.863) // #EBE7DC
    static let tapeInk = Color(red: 0.102, green: 0.102, blue: 0.094) // #1A1A18
    // meaning (unchanged roles)
    static let assumed = Color(red: 0.949, green: 0.647, blue: 0.086) // #F2A516
    static let missing = Color(red: 1.0,   green: 0.325, blue: 0.251) // #FF5340
    // light identity: spike tape. Never amber or red.
    static let spikes: [Color] = [
        Color(red: 0.239, green: 0.545, blue: 1.0),   // #3D8BFF blue
        Color(red: 1.0,   green: 0.310, blue: 0.604), // #FF4F9A pink
        Color(red: 0.247, green: 0.769, blue: 0.478), // #3FC47A green
        Color(red: 0.702, green: 0.549, blue: 1.0),   // #B38CFF violet
        Color(red: 0.161, green: 0.788, blue: 0.839), // #29C9D6 cyan
    ]
    /// Stable across launches and saves (UUID bytes, not hashValue). Two lights may share a colour.
    static func spike(_ id: UUID) -> Color { spikes[Int(id.uuid.0) % spikes.count] }

    // type
    static func label(_ size: CGFloat = 12) -> Font {
        NSFont(name: "DINCondensed-Bold", size: size) != nil
            ? .custom("DINCondensed-Bold", size: size)
            : .system(size: size - 1, weight: .bold).width(.condensed)
    }
    static let labelTracking: CGFloat = 0.9   // ≈ .08em at 12 pt
}
```
`Theme.swift` must `import AppKit` for `NSFont`. Numbers keep `.monospacedDigit()` everywhere. Never use the DIN
face for values, buttons or field text.

### Components (all in `Theme.swift`)
1. **`TapeShape: Shape`.** A rectangle whose right end is torn: points `(0,0) → (w,0) → (w−3, 0.30h) → (w, 0.55h) →
   (w−2, h) → (0, h) → (2, 0.60h)`, closed.
2. **`TapeLabel(_ title: String)`.** `Text(title.uppercased())`, styled as:
   - `.font(Theme.label(12))`, `.tracking(Theme.labelTracking)`, `.foregroundStyle(Theme.tapeInk)`
   - `.padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)`. The extra top padding corrects DIN Condensed's
     high baseline.
   - `.background(TapeShape().fill(Theme.tape).shadow(color: .black.opacity(0.35), radius: 0, y: 1))`
   - `.rotationEffect(.degrees(-0.6))`, `.accessibilityAddTraits(.isHeader)`
3. **`SpikeMark(color: Color, size: CGFloat = 14)`.** A T shape drawn with two `Rectangle`s in a `ZStack(alignment: .top)`:
   - bar: `size × size*0.28`, offset `y: size*0.14`
   - stem: `size*0.28 × size*0.86`, offset `y: size*0.14`
   - `.frame(width: size, height: size)`, `.accessibilityHidden(true)`
4. **`FoamPocket(symbol: String)`.**
   - `RoundedRectangle(cornerRadius: 6)` filled with `Theme.pocket.shadow(.inner(color: .black.opacity(0.9), radius: 2.5, y: 1.5))`
   - overlay: `Image(systemName: symbol).font(.system(size: 15, weight: .light)).foregroundStyle(Color(white: 0.74))`
   - `.frame(width: 40, height: 30)`
   - Later, swap the symbol for the rendered thumbnail `Image` (BACKLOG) with the same frame.
5. **`FixtureCategory.symbol`** (in `Theme.swift`, as a view-side extension):

   | Category | SF Symbol |
   |---|---|
   | cob | `light.cylindrical.ceiling` |
   | fresnel | `circle.circle` |
   | panel | `rectangle.split.3x3` |
   | mat | `square.grid.3x3` |
   | tube | `capsule` |
   | par | `circle.dashed` |
   | bulb | `lightbulb` |
   | other | `light.max` |

   Check each name compiles on macOS 15 (`Image(systemName:)` fails silently). If one is missing, swap in another.
6. **`CCTRangeBar(range: [Double?]?)`.**
   - `low`/`high` read the same way `LightSections.cct` already does.
   - If either end is nil, render `EmptyView()`.
   - Otherwise draw a `LinearGradient` of `cctColor` at 5 evenly spaced kelvin stops from low to high, height 3,
     corner radius 1.5.
   - A single CCT (low == high) is a solid fill.
   - `.help("\(low) to \(high) K, datasheet")`
7. **`Badge`** (restyle, same API): `.font(Theme.label(12)).tracking(0.8)`. Add motion #2.
8. **`ReadoutKey(_ text: String)`.** `Text(text.uppercased()).font(Theme.label(11)).tracking(0.9).foregroundStyle(Color(white: 0.52))` (#858585, 4.7:1 on the strip).

### Per-file changes
- **`MetalView.swift` / `FocusEdge`.** Change the stroke to `Theme.tape`. Keep width 1.
- **`SceneListView.swift`:**
  - **Section headers.** `Section { … } header: { TapeLabel("Scene") }` and `TapeLabel("Lights")`. Put the light count
    trailing in `Theme.label(12)` secondary.
  - **Outliner light rows.** Replace `Image(systemName: "lightbulb")` with `SpikeMark(color: Theme.spike(id))`.
    Before the badge, add a trailing `Text("\(num(light.position.y)) m")`, secondary, `.monospacedDigit()`. Keep the
    eye button, rename, context menu and `primaryAction` exactly as they are.
  - **Catalog header.** Add `TapeLabel("Catalog")` above the search field, with the fixture count text moved to its
    trailing side (same string).
  - **DisclosureGroup labels.** Brand or group title in `Theme.label(13)` caps with tracking 0.9; the count stays
    secondary.
  - **Catalog `row(_:)`.** An `HStack(spacing: 8)` holding:
    - `FoamPocket(symbol: FixtureCategory(kind: f.kind).symbol)`
    - a `VStack(alignment: .leading, spacing: 3)` with `Text(f.model)` and `CCTRangeBar(range: f.cct)` (width 64)
    - `Spacer()`, then the existing trailing badge, lux or W text, unchanged
    - `.help` stays the same. Row height comes out at about 38 pt; that's fine.
  - **Sidebar List.** Add `.scrollContentBackground(.hidden)` and `.background(Theme.ground)`. Try `.tint(Theme.tape)`
    (see "Not applied").
- **`InspectorView.swift`:**
  - **Section headers.** Every `Section("X")` becomes `Section { … } header: { TapeLabel("X") }`. The titles are
    Character, Position, Room, Reflectance (assumed), Camera, Lens, Exposure, Light, Output, Rigging.
  - **`LightSections` "Light" section.** Before the name `TextField`, add a row:
    `HStack { SpikeMark(color: Theme.spike(light.id), size: 18); Text(light.name.uppercased()).font(Theme.label(24)) }`.
    The TextField stays as it is, for renaming.
  - **Form background.** `.scrollContentBackground(.hidden).background(Theme.panel)`.
- **`MonitorView.swift`:**
  - `item(...)`: the label `Text` becomes `ReadoutKey(label)`; value and unit are unchanged.
  - For per-light items, prefix `SpikeMark(color: Theme.spike(light.id), size: 10)`.
  - The strip background stays `Theme.strip`; add a 1 px `Theme.edge` top divider (`.overlay(alignment: .top)`).
  - The surround stays `Theme.viewportSurround`.
  - Add motion #1 to the coverage warning.
- **`ThirdEyeView.swift`:**
  - **`label(...)`.** Selected labels get `Theme.tape` background and `Theme.tapeInk` text. Others get
    `.black.opacity(0.82)` and a 3 pt corner radius. For lights, replace the CCT `Circle` swatch with
    `SpikeMark(color: Theme.spike(light.id), size: 10)`; the camera label gets none. CCT stays visible in the
    inspector and in the cone colour the renderer draws.
  - **`viewControls`.** Wrap the existing HStack in `.padding(3).background(Theme.ground.opacity(0.92), in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))`.
    The controls themselves stay stock.
  - Gizmo colours are unchanged: red, green and blue axes, yellow active.
- **`ContentView.swift`:** no change.

### Timeline slot (for Phase G, not now)
When `TimelineView.swift` lands, use these values (see the mockup):
- 60 pt tall on `Theme.panel`; 96 pt transport cell holding play and the time in `.monospacedDigit()`.
- Ruler ticks at each frame in `Theme.edge`.
- Lane `Theme.ground` with a 1 px `Theme.edge` stroke and lane name in `ReadoutKey`.
- Keys are 10 pt diamonds in `.primary`.
- Playhead is 1 pt `Theme.tape` with a 7 pt triangle cap.
- Motion as in row 5.

### Acceptance
1. `swift build`: zero warnings. `swift test`: all green. No test file edited.
2. **Behaviour checklist, unchanged:**
   - outliner rename, hide, context menu
   - catalog search, filters, Return and double-click to add
   - inspector edits, with one drag = one undo step
   - third-eye picking, gizmos, navigation
   - every menu command and shortcut
3. Light identity is stable. A light keeps its spike colour after save, quit and reopen, and after another light is
   deleted.
4. Fallback works. With `DINCondensed-Bold` missing (test by renaming the lookup), labels render in condensed SF and
   nothing clips.
5. Meaning colours are reserved. Amber appears only for ASSUMED and red only for MISSING. No spike colour is amber or
   red.
6. Contrast is at least 4.5:1:
   - `Theme.tapeInk` on `Theme.tape`
   - secondary text on `Theme.panel`
   - `ReadoutKey` grey `#858585` on `#191918` (about 4.7:1)
7. At the default 1800×1100 window, monitor plus third eye take at least 70% of the window width (PLAN.md).
