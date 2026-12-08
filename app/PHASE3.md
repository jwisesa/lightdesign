# Set Light (native): Phase 3 specs

Read PLAN.md, PHASE2.md ("Rules for every phase" apply unchanged: zero-warning build, all tests green,
`swift test -c release --filter performance` ≤ 33 ms wall per frame while dragging on the M1 Pro, `schemaVersion` stays 1,
every new scene key Optional and added to `SceneDocument` and `SceneFile.Loose`, the `v1Golden` test re-run,
`Item`/`Light`/`Post`/`FrameUniforms` byte-identical between `Shaders.swift` and `Renderer.swift`, per-object draw caches,
DATASHEET/ASSUMED/MISSING on every number, no third-party code). Sonnet agents run the phases one at a time in the
order of section F. Each phase ships on its own; dependencies are named.

Line numbers below were read on 2026-12-09 while another agent was editing `ThirdEyeView`, `MetalView` and `AppModel`.
If they moved, find the function by name.

User feedback driving section A: "3D controls feel different from usual apps."

---

## A. Navigation and manipulation

### A1. What other apps do (checked 2026-12-09)

| | Orbit | Pan | Zoom | Move object | Frame | Source |
|---|---|---|---|---|---|---|
| Blender | MMB drag; trackpad 2-finger | Shift-MMB; Shift 2-finger | wheel, Ctrl-MMB, pinch, Ctrl 2-finger | G, gizmo | Numpad `.`, Home | Navigation rst in blender-doc 4.3 (sources.debian.org). Options "Orbit Around Selection", "Zoom to Mouse Position" and "Auto Depth" (depth under the pointer drives orbit/pan/zoom). Trackpad rows: Blender default keymap; the Input manual page refused the fetch (403), so not re-read |
| Maya | Option+LMB | Option+MMB | Option+RMB (dolly) | W tool | F / A | help.autodesk.com Maya 2022 camera hotkeys |
| Unreal | Alt+LMB around the focused object | MMB | wheel | W gizmo | F | dev.epicgames.com "Viewport controls" |
| Cinema 4D | Alt+LMB, or hold 3 + drag | Alt+MMB, or 1 + drag | Alt+RMB, or 2 + drag | E tool | H / S / O | help.maxon.net navigation prefs. Only the 1/2/3 keys are confirmed by Maxon; the Alt mapping comes from third-party sources that disagree |
| SketchUp | assignable: a 2-finger swipe does Orbit, Pan **or** Zoom; Shift/Ctrl give the other two | (see Orbit) | pinch | Move tool | Zoom Extents | help.sketchup.com/en/trackpad-controls |
| set.a.light 3D | right drag | middle drag, Space+drag | wheel | **drag the object: it slides on the floor**; hold H for height; arrows nudge 5 mm (Shift 1 mm, Ctrl 10 cm); PgUp/PgDn | F (all if none selected) | elixxier.com/en/docs/set-a-light-3d: navigation, transform-tools. Alt+drag copies but "needs a handle". Monitor: right drag pans/tilts the photo camera, wheel changes focal length |
| KaveLight | drag, MMB, 2-finger | right drag, Space, modified 2-finger | wheel, pinch | gizmo | F, modified F | REFERENCE.md §1 "Viewport input" (from its in-app hint bar) |
| Shot Designer | not documented publicly (hollywoodcamerawork.com manual page has no controls) | | | | | |

The common ground: **dragging an object moves it** (previz tools), **orbit and zoom happen around what is under the pointer**
(Blender Auto Depth plus Zoom to Mouse Position, SketchUp, Unreal's focus), **F frames**, a **trackpad 2-finger swipe
orbits, Shift pans, pinch zooms**, and **Option plus a mouse button** navigates (Maya).

### A2. What the app does now

| Input | Now | Where |
|---|---|---|
| Left drag on empty space | orbit after 3 pt | `ThirdEyeView.swift:197-225` (`down`, `dragged`: `.pending` becomes `.orbit`) |
| **Left drag on an object** | **orbits; the object stays put.** It can only be moved with a gizmo handle | same |
| Left click | select (`Picking.pick` on mouse up); empty space clears | `ThirdEyeView.swift:276-277` |
| Right drag / right click | pan / context menu | `ThirdEyeView.swift:211-212, 278-279` |
| Ctrl-click | arrives as button 0: it does not open the menu | `MetalView.swift:60` |
| Middle / Shift-middle drag | orbit / pan | `ThirdEyeView.swift:213-214` |
| Option + mouse | nothing, except Option-drag on the Move gizmo duplicates | `ThirdEyeView.swift:206` |
| Trackpad 2-finger (also Magic Mouse) | orbit; Shift pans; momentum events included, so the view drifts after lifting | `ThirdEyeView.swift:300-309` |
| Wheel / pinch | zoom toward the cursor | `ThirdEyeView.swift:28, 303` |
| Orbit pivot | always `orbit.target`, which only pan and frame move: the scene swings around an unseen point | `Interaction.swift:123-128` |
| Zoom anchor | a plane through `orbit.target` facing the view, not the surface under the cursor; minimum distance 1 m | `Interaction.swift:142-151` |
| Frame (F, ⇧F, Home) | instant jump | `Interaction.swift:154-161`, `AppModel.swift:428-434` |
| Gizmo | hit within 8 pt; no hover highlight; active handle turns yellow | `Interaction.swift:443-461`, `ThirdEyeView.swift:98-121` |
| Pointer feedback | none: no cursor change, no `mouseMoved` | `MetalView.swift` (no tracking area) |
| Arrow keys | nudge along **world** X/Z, 10 cm (Shift 1 cm), whatever the view direction | `AppModel.swift:648-660` |
| Height keys | none | |
| Monitor (film camera view) | takes no mouse input | `MonitorView.swift` |

### A3. Decided default scheme (Mac, trackpad and mouse)

One scheme. It already contains the Blender mouse map (MMB orbit, Shift-MMB pan, wheel) and gains Maya's Option map
below, so **no Blender/Maya preset is built**. Unreal's RMB-fly with WASD is left out: it clashes with Q/W/E/R.

**Third eye, pointer**

| Input | Action |
|---|---|
| Click | select what is under the pointer; empty space clears (unchanged) |
| **Drag on an object** (camera, character, light, prop, grip; not the room, not a locked prop) | **slides it on a horizontal plane through the grabbed point**, so the grabbed point stays under the pointer. Any tool, including Select. One undo step; Esc restores. ⌘ held inverts snapping (0.10 m) |
| Drag on a gizmo handle | constrained move/rotate/scale (unchanged), Option = drag a copy (unchanged) |
| Drag on empty space, middle drag, Option+left drag (anywhere except a handle) | orbit **around the surface point under the pointer at mouse-down** |
| Right drag, Shift+middle drag, Option+middle drag, Space+drag | pan |
| Option+right drag, Ctrl+middle drag | dolly toward the point under the pointer (drag up = in) |
| Right click without a drag, Ctrl-click | context menu (Ctrl-click is treated as button 1) |
| Wheel (non-precise) | zoom toward the surface point under the pointer |
| Trackpad 2-finger swipe / Magic Mouse swipe | orbit around the point under the pointer; Shift+swipe pans. Momentum (inertia) events are ignored |
| Pinch | zoom toward the surface point under the pointer |
| Hover | handle under the pointer brightens; pointer is `openHand` over a draggable object, `closedHand` while dragging one, arrow elsewhere |

**Settings > Navigation** (`@AppStorage`, not saved in scenes): "Trackpad swipe: Orbit (default) | Pan". With Pan, the swipe
pans and Shift+swipe orbits (the SketchUp idea, cut to the one choice that matters). "Orbit speed" 0.5x...2x, default 1
(0.4°/pt as now).

**Keys** (all third-eye only, ignored while typing, as now)

| Key | Action |
|---|---|
| Arrows | nudge on the floor **relative to the view**: ↑ moves away from the viewer along the view direction projected on the floor, snapped to the nearest world axis so values stay round. 10 cm, Shift 1 cm |
| Page Up / Page Down | raise / lower the selected light, camera or grip by 10 cm (Shift 1 cm). Props and character stay on the floor |
| F / ⇧F / Home | frame selection / all, now animated over 200 ms ease-out (instant when Reduce Motion is on) |
| Q W E R, 1 3 7 5, X, [ ], K, Space, ⌫, Esc | unchanged |

**Monitor (film camera view)**: drag pans/tilts the film camera (0.1°/pt, one undo step); wheel or pinch steps to the
next/previous focal length of the current lens series (a zoom lens moves continuously in 1 mm steps). Option+drag
dollies the camera along its view axis. This is an edit of the camera, so it is undoable, unlike third-eye navigation.

### A4. Implementation

- **Pointer depth.** `Renderer.depth(at: CGPoint, view: .thirdEye) -> Float?`: blit one texel of the last third-eye
  depth texture into a 4-byte shared buffer and wait (keep that depth texture `.private`, never memoryless). Returns nil
  for far (1.0). `ViewMath.unproject(p, depth:, view:, proj:, size:) -> SIMD3<Double>`. The anchor for orbit, zoom
  and dolly is: depth hit, else the floor plane (y = 0) if in front, else `orbit.target`. Computed once at mouse-down
  or at the first event of a scroll/pinch gesture (`event.phase == .began`; a wheel uses every event).
- **Orbit about a pivot** (`Interaction.swift`): `Navigate.orbit(_ o:, dx:, dy:, pivot: SIMD3<Double>?)`. Compute the eye,
  rotate eye and target together about the pivot (yaw about world +Y, pitch about the view's right axis), and read
  azimuth, elevation and target back. The distance does not change. Clamp the pitch so elevation stays in −5...90.
  With pivot nil it behaves as today.
- **Zoom/dolly about an anchor:** generalise `Navigate.zoom` to `anchor: SIMD3<Double>`: eye and target both move
  toward the anchor by the same factor (the formula at `Interaction.swift:148` already does this for a plane point).
  Minimum distance 0.3 m (was 1 m).
- **Body drag:** add `GizmoHandle.body` and `Picking.hit(_:size:_:_:) -> (Selection, point: SIMD3<Double>)?` (`pick` calls
  it). `Press.Mode.gizmo` gains `grab: SIMD3<Double>`. `Gizmo.drag(.body …)` is `.floor` with the plane through `grab`
  instead of the origin. Lights, camera and grips keep their height; props stay clamped in the room (existing).
- **Input routing** lives in one pure function so it can be tested: `ViewportInput.mode(button:, flags:, onHandle:,
  onObject:, swipeSetting:) -> Press.Mode` in `SetLightCore/Interaction.swift` (move `Press.Mode` into Core, with
  `Selection` and `GizmoHandle` it needs nothing from the app). `ThirdEyeView.down` becomes one call to it.
- **Hover:** `ViewportView` adds an `NSTrackingArea` (`.mouseMoved`, `.activeInKeyWindow`, `.inVisibleRect`) and
  `onHover(CGPoint)`. The third eye stores `hoverHandle` (Canvas colour at 1.0 opacity vs 0.75) and sets the cursor.
  Picking on hover runs at most once per displayed frame. Gizmo hit radius 8 → 10 pt.
- **Momentum:** in `scrollWheel`, return early when `event.momentumPhase != []` for orbit and pan (a wheel has no phases).
- **Frame animation:** `AppModel.frame` animates `document.orbit` with a 60 Hz main-actor task over 200 ms,
  cancelled by any input. Not an undo step.
- **Hint bar** (`ThirdEyeView.swift:40`) and the README shortcut table: rewrite for the scheme above.
- Files: `SetLightCore/Interaction.swift`, `SetLightApp/{AppModel,SetLightApp}.swift`,
  `SetLightApp/Views/{ThirdEyeView,MetalView,MonitorView}.swift`, `SetLightRender/Renderer.swift` (depth texel),
  `Tests/SetLightCoreTests/InteractionTests.swift`, `Tests/SetLightAppTests/AppInteractionTests.swift`, `README.md`.

### A5. Acceptance
1. `ViewportInput.mode` table test: every row of the A3 pointer table maps to the stated mode, Ctrl-click included.
2. Orbit about a pivot: after `orbit(dx: 40, dy: −25, pivot: P)` the pivot projects to the same screen point ±0.5 pt;
   with pivot nil the result equals today's `orbit` to 1e-12.
3. Zoom about an anchor: the anchor's screen point is unchanged ±0.5 pt after zooming in 5 steps and out 5 steps,
   and the distance is back to the start ±1e-9.
4. Body drag of a light grabbed at its head (y = 2.4): the pointer moves 100 pt; the head's new screen point is
   within 1 pt of the pointer, y is unchanged to 1e-9, one undo step, Esc leaves the document `==` the start.
5. Dragging on a locked prop orbits; the prop's position is unchanged.
6. Arrows: with the view azimuth at 100°, ↑ moves the selection along −X (nearest axis to the floor-projected view
   direction) by exactly 0.10 m.
7. Depth readback: `depth(at:)` on the floor at the view centre unprojects within 2 cm of the CPU ray–floor hit.
   It takes ≤ 2 ms (performance test).
8. Performance: body-dragging a light in the furnished `dining-living` with 4 shadowed lights ≤ 33 ms per frame.
9. By hand (L, not agents): each row of A3 on a MacBook trackpad and a 3-button mouse.

---

## B. Imported 3D scans of real locations

### Decisions
- **Formats:** GLB/glTF, OBJ (+MTL), USDZ/USD (exist), plus **PLY** (new, parsed in-house: ASCII and
  binary_little_endian; `vertex` x y z, optional nx ny nz, red green blue [alpha] as uchar or float; `face`
  vertex_indices or vertex_index as a uchar/int list, polygons fan-triangulated). A PLY with no faces (point cloud or
  Gaussian splat, e.g. `f_dc_0` properties) is refused: "This PLY is a point cloud. Export a mesh (GLB, OBJ, USDZ or PLY mesh)."
  FBX, LAS, E57 and SPZ are not supported (no free reader; Polycam and Scaniverse both also export GLB/OBJ/USDZ:
  learn.poly.cam "What File Types Can Polycam Export", Scaniverse community forum, checked 2026-12-09).
- **Size limits:** file ≤ 1 GB (was 200 MB). Triangles: ≤ 500,000 render as they are. 500k–5M: untextured or vertex-coloured
  meshes are decimated to ≤ 500k by **vertex clustering** (uniform grid; binary-search the cell size; a merged vertex
  takes the mean position, normal and colour). **Textured meshes above 500k are refused** with the count and "export at
  a lower detail level": clustering smears UV seams. Above 5M: refused.
- **Shadow proxy:** every imported model above 100k triangles also gets a clustered ≤ 100k proxy that is drawn only in
  the shadow passes.
- **Loading off the main thread:** `ImportedModel.preload(path) async` runs the parse and decimation in a detached task.
  Until done, `cached` returns nil (the 0.5 m fallback cube shows, as for a missing file) and the scene list row shows
  "Loading…". Completion invalidates that prop's `propDraws` entry. Scene open preloads every `file:` asset.
- **Textures:** base colour only, as now. USDZ/USD textures are added (`asset.loadTextures()`, then each material's
  `baseColor` texture sampler → `MDLTexture.imageFromTexture()`). `textureSide` rises from 1024 to 4096; all of a
  model's textures are downscaled by one common factor so that together they stay ≤ 256 MB on the GPU.
- **Vertex colours:** `Mesh.colors: [SIMD3<Float>] = []` (linear), filled from glTF `COLOR_0` (float or normalised
  ubyte/ushort, vec3/vec4), PLY red/green/blue (sRGB uchar → linear), and OBJ `v x y z r g b` lines. The vertex shader
  multiplies the albedo by it. One extra vertex buffer; the `Item` flag `hasColors` lives in an existing padding slot or
  grows the struct on both sides.
- **Alignment** (new optional `PropInstance` keys): `upAxis: String?` ("+y" "+z" "-z" "+x" "-x" "-y"; nil = auto, as
  today), `align: [Double]?` (unit quaternion x y z w applied after the up axis), `lift: Double?` (metres added after
  the lowest point is put on y = 0), `locked: Bool?`. Inspector section "Scan" for imported props:
  1. **Up axis** picker.
  2. **Level floor**: the next click in the third eye on the model takes the hit triangle; fit a plane to all
     triangles within 0.25 m whose normal is within 25° of it (area-weighted normal, area-weighted mean point); set
     `align` so that normal becomes +Y and `lift` so the plane lies at y = 0. CPU ray against the model's triangles
     (≤ 500k; done once per click).
  3. **Align wall**: click a wall; turn `yawDeg` so its horizontal normal points along the nearest ±X/±Z.
  4. **Set scale**: click two points, then type the real distance; `scale` × real/measured. LiDAR exports are metric,
     so the default stays `guessScale`.
  5. **Fit room to scan**: room width/depth/height = the scan's bounding box, and the box room becomes invisible
     (`Room.invisible: Bool?`: not drawn in either view, still used by radiosity). Inspector note: "Bounce is
     estimated from a box the size of the scan; the scan itself does not reflect light (ASSUMED approximation)."
  6. **Lock** (`locked`): click selects, drag orbits; set automatically by Fit room to scan.
- Files: `SetLightCore/{ModelImport,Props,Types,SceneFile,Interaction}.swift`, new `SetLightCore/PLY.swift`
  and `SetLightCore/Decimate.swift`, `SetLightRender/{Renderer,Shaders}.swift`, `SetLightApp/{AppModel}.swift`,
  `SetLightApp/Views/{ThirdEyeView,InspectorView,SceneListView}.swift`, `Tests/SetLightCoreTests/ModelImportTests.swift`.

### Acceptance
1. PLY: inline ASCII and binary files (one triangle, one quad, with and without colours) load with the right
   triangle count and colours ±1/255; a faces-free PLY and a splat PLY are refused with the message above.
2. Decimation: a 1M-triangle synthetic grid decimates to ≤ 500k, and its bounding box stays within 1 cell of the
   original. A textured 600k mesh is refused. The shadow proxy has ≤ 100k triangles.
3. Level floor: a synthetic floor tilted 7° with ±5 mm noise and a 2 m wall: after the click, the fitted normal is within
   0.2° of +Y and the plane lies at y = 0 ±5 mm. Align wall puts that wall's normal within 0.2° of an axis.
4. Set scale: two points 2.00 model units apart, real 4.0 m → `scale` doubles ±1e-9.
5. A 2M-triangle untextured PLY imports in ≤ 10 s release, and the main thread never blocks > 100 ms (sample
   `RunLoop` latency during the load).
6. Performance: a 500k-triangle textured model + 4 shadowed lights, dragging a light ≤ 33 ms per frame.
7. v1Golden still decodes and re-encodes `==`; a Phase 2 scene with a `file:` prop and no new keys renders bit-identically.

---

## C. Backgrounds

### Decisions
- **Backdrop** = an image on a plane. `PropInstance.asset = "image:<absolute path>"` (like `file:`), plus
  `backdrop: Backdrop?` with `widthM, heightM, bottomM` (height of the lower edge) and `nits: Double?`.
  - `nits` nil: a **printed backing**, lit by the set: diffuse, albedo = the image (sRGB → linear), ambient-cube bounce like props.
  - `nits` set: a **translight / LED wall**: emissive, luminance = nits × pixel (linear, white pixel = nits).
    Default 300 cd/m², ASSUMED ("backlit translight; varies with lamps"). Toggle "Lights the set" (`lightsSet: Bool?`)
    appends one panel `RenderLight` with I0 = mean luminance × area and the image's mean colour, shadows on (one of
    the 8 slots), basis ASSUMED "Lambertian emitter", exactly as windows do (`Photometry.swift:13-28`).
  - Images: anything ImageIO reads; longest side downscaled to 4096. Aspect is kept by default (height from width).
  - Backdrops are exempt from the room clamp (they may stand outside a window); |x|, |z| ≤ 100 m. Move and rotate
    gizmos as props; the Scale handle scales width and height together.
- **Window view**: window inspector button "View Outside…" picks an image and creates an emissive backdrop 8 m outside
  that wall, centred on the window, sized to cover the window as seen from the room centre ×1.5, nits = the window's
  sky luminance. No separate mechanism.
- **Open windows**: when the scene has an environment or any backdrop whose centre is outside the room, window panes are
  not drawn and room fragments inside window rectangles are discarded in the fragment shader using the aperture
  buffer from section D. Otherwise windows draw as now, so old scenes render bit-identically.
- **Environment (HDRI)**: `SceneDocument.environment: Environment?` with `path`, `rotationDeg`, `skyFill: Bool?`
  (nil = on). Equirectangular `.hdr` or `.exr` loaded with ImageIO as float. If ImageIO cannot read Radiance `.hdr` on
  macOS 15, write an RGBE reader (new-style RLE) in `Environment.swift`, ≤ 80 lines. Downscale to 1024×512.
  - Scale: the upper hemisphere's horizontal irradiance equals `Outdoor.skyLux` outdoors, or π × `skyLuminance` in
    rooms. The sun disc is excluded: pixels above 20× the upper-hemisphere median are clamped to that value (ASSUMED
    threshold); the sun stays the analytic sun of section D.
  - Background: a full-screen pass after the opaque pass where depth = 1, sampling by view ray, in both views.
  - Sky fill (outdoors, `skyFill` on): 9 spherical-harmonic irradiance coefficients (Ramamoorthi–Hanrahan) computed
    on the CPU, replacing the uniform `skyFill(n) = skyLux·(1+n.y)/2` in the shader. `FrameUniforms` gains
    `float4 sh[9]` on both sides.
  - Downloads (approved, Poly Haven CC0, add to `fetch_polyhaven.py` as `--hdri`, log in `data/DOWNLOADS.md`, files in
    `data/hdri/`, gitignored): `kloofendal_43d_clear_puresky`, `kloofendal_48d_partly_cloudy_puresky`,
    `kloofendal_overcast_puresky`, 1k `.hdr` each (1.17–1.44 MB per the API, 2026-12-09). Same User-Agent and md5 checks
    as Phase 2 A.
- **Cyc colours**: `Room.cycColor: [Double]?` (linear RGB reflectance) applies to the cyc walls and coves. Swatches:
  white paint 0.85 (as now), 18% grey 0.18 (by definition), chroma green (0.10, 0.45, 0.12), chroma blue
  (0.05, 0.12, 0.50), black 0.03. All but 18% grey are ASSUMED: no measured paint data; the note says to check with a
  swatch. Radiosity is scalar per patch, so those walls bounce with the colour's Rec.709 luminance; inspector note:
  "Colour spill from the cyc is not simulated." (ponytail ceiling: make `rho` RGB in `Radiosity.solve` when spill matters.)
- Files: `SetLightCore/{Props,Types,SceneFile,Photometry,Radiosity}.swift`, new `SetLightCore/Environment.swift`,
  `Geometry/SceneMeshes.swift`, `SetLightRender/{Renderer,Shaders,Bounce}.swift`,
  `SetLightApp/Views/{InspectorView,SceneListView,ThirdEyeView}.swift`, `SetLightApp/AppModel.swift`,
  `tools_scripts/fetch_polyhaven.py`, `data/DOWNLOADS.md`, `Tests/SetLightCoreTests/LocationTests.swift`,
  `Tests/SetLightRenderTests/RenderTests.swift`.

### Acceptance
1. A uniform white environment scaled to skyLux 10,000: SH irradiance on an up normal 10,000 lx ±1%, on a horizontal
   normal 5,000 lx ±1% (matches the old uniform model).
2. Emissive backdrop 2×1 m, nits 500, all-white image, Lights the set: one extra RenderLight of 1000 cd ±0.1%.
3. A printed backing with an 18% grey image under 1000 lx at T8, 1/50 s, ISO 800 reads 0.18 linear within ±1/3 stop
   (the grey-card test).
4. Bedroom with a backdrop outside its window: the monitor pixel through the window shows the backdrop; with the backdrop
   removed the render is bit-identical to Phase 2.
5. Each downloaded HDRI's md5 matches SOURCE.json.
6. Performance: environment + 2 backdrops + 4 shadowed lights, dragging a light ≤ 33 ms per frame.

---

## D. The sun from date, time and place

### Decisions
- `SceneDocument.sun: SunSetting?` with `local: String` ("2026-06-21T12:00", wall-clock time), `utcOffsetH: Double`
  (typed by the user, daylight saving included; no time-zone database), `latitude`, `longitude` (degrees, east and
  north positive), `northDeg` (scene azimuth of true north in the `Outdoor` convention; default 180 = north is −Z,
  away from the default camera), `sky: String` ("clear" | "partly" | "overcast"). nil = today's manual sun.
- **Position: NOAA solar calculator equations** (the NOAA Global Monitoring Laboratory spreadsheet: Julian century,
  geometric mean longitude and anomaly, equation of centre, apparent longitude, obliquity correction, declination,
  equation of time, true solar time, hour angle, zenith, azimuth, then NOAA's refraction correction). Lighting uses
  the refracted elevation. New `SetLightCore/Sun.swift`, `Sun.position(utc: Date, lat:, lon:) -> (elevationDeg,
  azimuthDeg, declinationDeg, eqOfTimeMin)`, azimuth clockwise from north.
- **Scene direction:** `Outdoor.sunAzimuthDeg = northDeg − noaaAzimuth` (with north at −Z and +X east, clockwise from
  above is decreasing scene azimuth). `toSun` (`Props.swift:26-29`) is unchanged.
- **Illuminance by elevation h** (degrees, h > 0). Air mass m = 1 / (sin h + 0.50572·(h + 6.07995)^−1.6364)
  (Kasten–Young 1989). Direct normal E_dn = 127.5 klx · exp(−c·m), c = 0.21 clear, 0.80 partly, overcast no
  direct sun. Horizontal sky: clear 0.8 + 15.5·(sin h)^0.5 klx, partly 0.3 + 45.0·sin h, overcast 0.3 + 21.0·sin h.
  These are the IES daylight availability model (IES RP-21-1984; c = 0.210 for clear sky is confirmed in the NBS
  report nvlpubs.nist.gov/nistpubs/Legacy/IR/nbsir84-2859.pdf). The other constants are as commonly quoted and not yet
  checked against RP-21 itself, so they are shown as ASSUMED with that reason. Below 0°: no direct sun;
  sky falls linearly to 0 at −6° (ASSUMED civil twilight). `sunLux = E_dn`, `skyLux = sky`.
- **Colour temperature (ASSUMED, no dataset found; label says so):** direct sun 2000 K at 0°, 3000 K at 5°, 4000 K at 15°,
  5000 K at 30°, 5500 K at 45° and above, linear between. Sky 7500 K clear, 6500 K partly and overcast.
  Replaces the constant `Outdoor.sunCct` only when `sun` is set.
- **Outdoors:** `sun` drives `Outdoor`'s four values (computed, not stored; the 1...90 elevation clamp in
  `SceneFile.swift:40` applies only to stored manual values). Shadows as now (`Photometry.swift:34-43`).
- **Interiors through windows:** when `sun` is set in a room, `sunLights` also returns the directional sun for rooms. It
  is gated by **apertures**, not by wall shadows (walls cast none): a point is sunlit only if the ray toward the sun
  leaves the room box through a window rectangle, or through the open top when `hasCeiling` is false. Props and
  character still shadow it through the normal sun shadow map (`sunShadowRadius` already covers the room).
  - Aperture contract (used again by section C): `struct Aperture { float4 origin; float4 u; float4 v; }` (a rectangle
    on the room box, one per window plus the open ceiling), at most 9, in a separate fragment buffer; the count goes
    in `FrameUniforms.info.w` (unused today). CPU twin `Room.sunlit(_ p: SIMD3<Double>, toSun:) -> Bool` in `Sun.swift`.
  - Radiosity: the direct term of each patch from the sun uses `sunlit` at the patch centre.
  - Window sky luminance: when `sun` is set, `skyLuminance` = skyLux / π (uniform sky, ASSUMED) instead of the stored value.
- **UI:** inspector section "Sun" (room or outdoor selected): date picker, time scrub field (5-minute steps, dragging it
  is a gesture: bounce deferred, one undo step), latitude, longitude, UTC offset, north, sky picker, and read-outs of
  elevation, azimuth, sun lux, sky lux and CCT, each with its basis. A north arrow on the third-eye floor.
- Files: new `SetLightCore/Sun.swift`, `SetLightCore/{Props,Types,SceneFile,Photometry,Radiosity}.swift`,
  `SetLightRender/{Renderer,Shaders,Bounce}.swift`, `SetLightApp/Views/{InspectorView,ThirdEyeView}.swift`,
  `Tests/SetLightCoreTests/SunTests.swift`, `Tests/SetLightRenderTests/RenderTests.swift`.

### Test vectors (UTC). Computed 2026-12-09 with a Python transcription of the NOAA equations, cross-checked against the
Astronomical Almanac low-precision formula (agreement ≤ 0.015°). Tolerance in the test: ±0.05°.

| Place | lat, lon | UTC | elevation (no refraction) | refracted | azimuth | declination |
|---|---|---|---|---|---|---|
| Jakarta | −6.2088, 106.8456 | 2026-12-21 05:00 | 72.623 | 72.628 | 187.275 | −23.436 |
| London | 51.5074, −0.1278 | 2026-06-21 12:00 | 61.927 | 61.936 | 178.862 | 23.438 |
| London | 51.5074, −0.1278 | 2026-12-21 09:00 | 5.456 | 5.606 | 139.645 | −23.437 |
| Los Angeles | 34.0522, −118.2437 | 2026-03-20 22:00 | 45.990 | 46.006 | 225.898 | 0.121 |
| Tromsø | 69.6492, 18.9553 | 2026-06-21 23:00 | 3.120 | 3.343 | 3.192 | 23.437 |
| Sydney | −33.8688, 151.2093 | 2026-09-23 02:00 | 56.038 | 56.049 | 354.488 | −0.030 |

Also: London 2026-06-21 12:00 with northDeg 180 → `toSun` = (0.0093, 0.8824, 0.4704) ±0.001.

Illuminance (klx): Kasten–Young m at 30° = 1.9943. Clear: E_dn at 10/30/45/60/90° = 39.45 / 83.87 / 94.77 / 100.06 / 103.36;
sky at 30° = 11.76, at 90° = 16.30. Partly at 30°: E_dn 25.86, sky 22.80. Overcast sky at 30° = 10.80. Tolerance ±0.5%.

### Acceptance
1. The table above, the `toSun` vector and the illuminance values.
2. Aperture test, bedroom (4.0 × 3.6 × 2.6, ceiling, window on wall 0, centre 0.2, sill 0.9, 1.0 × 1.5),
   toSun = normalize(−1, 1, 0): floor point (−0.5, 0, 0.2) sunlit; (0.5, 0, 0.2) not (ray meets the wall at y 2.5);
   (−0.5, 0, 1.0) not (z outside the window). The GPU render agrees: lit floor pixel > 20× the unlit one.
3. `sun` nil: every Phase 2 scene renders bit-identically. A scene with `sun` saved and reopened is `==`.
4. Performance: bedroom with sun through the window + 4 shadowed lights, scrubbing time ≤ 33 ms per frame.

---

## E. More location presets

Same mechanism and rules as PHASE2 A (`data/locations.json`, Poly Haven CC0 via `fetch_polyhaven.py` and
`convert_props.py`, fallback boxes, bbox plausibility checks, `DOWNLOADS.md` log). New: an asset id starting with
`box:` is a **built-in box** that is never downloaded; the fetch script skips it and it always draws its `fallbackBoxM`.
Each `box:` id appears with one size only (the size lookup takes the first match). All ids below exist in
`https://api.polyhaven.com/assets?t=models` (checked 2026-12-09); fallback boxes are the API dimensions as [w, h, d] m.
Room sizes, albedos, windows and positions are ASSUMED typical values, and each `note` says so. Positions are [x, z] m,
yaw in degrees (prop front faces +Z; where a row says "facing", set the yaw that does that), windows `{wall, centerM, sillM, widthM, heightM}`.

| id | Room w×d×h, ceiling, albedo wall/floor | Windows | Props |
|---|---|---|---|
| `cafe` | 8.0×6.0×3.2, yes, 0.5/0.2 | {3, −2.0, 0.4, 3.0, 2.4}, {3, 2.0, 0.4, 3.0, 2.4} (storefront) | box:cafe_counter [3.0,1.05,0.7] at [−1.5,−2.6]; CoffeeCart_01 [2.17,1.72,1.07] at [2.6,−2.4]; bar_chair_round_01 [0.48,0.75,0.49] ×3 at [−2.4,−1.9] [−1.5,−1.9] [−0.6,−1.9]; round_wooden_table_02 [0.8,0.75,0.8] ×3 at [−2.5,0.8] [0,1.2] [2.5,0.8]; gallinera_chair [0.58,1.03,0.6] ×6, two per table at x ± 0.65, each facing its table |
| `kitchen` | 4.5×3.6×2.6, yes, 0.6/0.3 | {2, 0, 1.0, 1.2, 1.0} (over the counter) | box:kitchen_counter [2.4,0.9,0.6] at [0,−1.5]; box:kitchen_counter_return [0.6,0.9,1.8] at [−1.95,−0.3]; electric_stove [0.5,0.86,0.65] at [1.55,−1.47]; box:fridge [0.7,1.8,0.7] at [1.85,0.4] yaw −90; round_wooden_table_02 at [0.3,0.9]; painted_wooden_chair_01 [0.43,0.96,0.54] at [−0.35,0.9] and [0.95,0.9], facing the table |
| `car-interior` | 1.45×2.6×1.25, yes, 0.3/0.15. Note: "Box stand-in for a sedan cabin, not a specific car. Windows are open (glass not simulated); no body outside." | {2, 0, 0.75, 1.3, 0.45} windscreen; {3, 0, 0.8, 1.1, 0.35} rear; {0, −0.5, 0.8, 0.8, 0.4}, {0, 0.55, 0.8, 0.8, 0.4}, {1, −0.5, 0.8, 0.8, 0.4}, {1, 0.55, 0.8, 0.8, 0.4} sides | box:car_dashboard [1.45,0.75,0.45] at [0,−1.07]; box:car_front_seat [0.5,0.95,0.55] at [−0.36,−0.2] and [0.36,−0.2]; box:car_rear_bench [1.3,0.9,0.55] at [0,0.9] |
| `rooftop` | outdoor 14×14×8, floor 0.25 | — | box:parapet_x [14,1.1,0.25] at [0,−6.87] and [0,6.87]; box:parapet_z [0.25,1.1,14] at [−6.87,0] and [6.87,0]; exterior_aircon_unit [1.8,0.93,0.37] at [−4,−6.4] and [−1.8,−6.4]; outdoor_table_chair_set_01 [0.78,0.86,1.83] at [2,1]; plastic_monobloc_chair_01 [0.64,0.88,0.63] at [−2,2] yaw 30 |
| `street` | outdoor 16×30×10, floor 0.12 (asphalt) | — | box:facade [16,9,0.5] at [0,−14.7]; box:sidewalk [16,0.15,3.0] at [0,−12.9]; street_lamp_01 [0.7,3.87,0.39] at [−5,−11.6] and [5,−11.6]; fire_hydrant [0.87,0.8,0.32] at [2,−11.8]; metal_trash_can [1.85,0.91,0.56] at [−2.5,−13.8]; utility_box_01 [0.52,1.12,0.43] at [7,−13.9]; modular_street_seating [4.34,0.95,0.77] at [1.5,−13.9]; covered_car [1.79,1.41,4.38] at [−3,−9] yaw 90; concrete_road_barrier [1.55,0.84,0.64] at [5,−6] yaw 90 |
| `warehouse` | 16×24×7, yes, 0.4/0.3 (concrete) | {0, −6, 5.0, 3.0, 1.5}, {0, 0, 5.0, 3.0, 1.5}, {0, 6, 5.0, 3.0, 1.5}, same three on wall 1 (clerestory) | steel_frame_shelves_03 [2.35,2.31,0.72] at [−5,−8] [−5,−4] [5,−8] [5,−4]; worn_metal_rack [0.92,1.9,0.6] at [−7.5,4] [−7.5,6] yaw 90; barrel_03 [0.63,0.93,0.64] at [2,3] [2.7,3.2] [2.3,3.8]; plastic_crate_02 [0.51,0.25,0.41] at [−1,4] [−0.4,4.1]; hand_truck [0.59,1.4,0.69] at [−1,2]; industrial_storage_cart [1.6,1.38,1.1] at [−3,5]; rollershutter_door [3.08,2.4,0.3] at [0,−11.85]; cardboard_box_01 [0.39,0.34,0.52] at [3.5,−1] [3.9,−1] [3.7,−0.5] |
| `classroom` | 8.0×7.0×3.0, yes, 0.65/0.3 | {0, −2.2, 0.9, 1.6, 1.6}, {0, 0, 0.9, 1.6, 1.6}, {0, 2.2, 0.9, 1.6, 1.6} | SchoolDesk_01 [0.71,0.88,0.55] ×6 at x ∈ {−1.8, 0, 1.8}, z ∈ {0, 1.6}; SchoolChair_01 [0.57,1.01,0.68] ×6 at each desk's z + 0.55, facing −Z (the board); metal_office_desk at [0,−2.6], its seat side toward −Z; projector_screen [1.09,1.8,0.92] at [2.5,−3.0]; wooden_display_shelves_01 [1.08,1.56,0.37] at [3.8,2.5] yaw −90 |
| `corridor` | 2.0×12.0×2.7, yes, 0.6/0.25 | {2, 0, 0.9, 1.2, 1.5} (end wall) | side_table_tall_01 [0.38,0.76,0.38] at [0.75,−2]; wooden_bookshelf_worn [1.37,2.06,0.58] at [−0.7,3] yaw 90 |

- Rooftop and street get `sun` defaults once D has landed: 2026-06-21 15:00, UTC offset 0, latitude 51.5, longitude
  −0.13, north 180, clear, with the note "example date and place, ASSUMED". Until then they use `outdoor` as the
  existing outdoor preset does. Every interior preset gets `skyLuminance` 3000 (as Phase 2).
- SchoolDesk_01 is 0.88 m high per the API. If the bake's bbox check flags it, report it; do not rescale.
- Files: `data/locations.json`, `tools_scripts/fetch_polyhaven.py` (skip `box:`), `data/DOWNLOADS.md`,
  `SetLightCore/Props.swift` (only if `box:` needs a code change), `Tests/SetLightCoreTests/LocationTests.swift`.

### Acceptance
1. Every preset loads with and without `data/props`; every fallback box equals `fallbackBoxM` ±1 mm; no `box:` id
   appears with two sizes; clamping moves no listed prop by more than 1 cm (every position fits as written).
2. Every new downloaded asset: manifest `license == "CC0-1.0"`, md5 matches SOURCE.json, ≤ 6,000 triangles, and a row
   in `data/DOWNLOADS.md` with page, file count, bytes and date.
3. Each preset loads in < 1 s release (cold radiosity included); `warehouse` dragging a light with 4 shadowed lights ≤ 33 ms.

---

## F. Order of work

| Phase | Section | Depends on | Why this order |
|---|---|---|---|
| P3-1 | A navigation and manipulation | — | the user's complaint; touches no data or shaders except the depth texel |
| P3-2 | E location presets | — | mostly data; quick to show |
| P3-3 | D sun | — | defines the aperture buffer |
| P3-4 | C backgrounds | D's aperture buffer (add it per the D contract if D is skipped) | |
| P3-5 | B scan import | — | largest; shader vertex-colour change lands after D and C to avoid struct churn |

Gate for each phase, besides its own acceptance list:
- `swift build` zero warnings, `swift test` green, `swift test -c release --filter performance` with the phase's new
  case ≤ 33 ms per frame while dragging on the M1 Pro.
- **Old scenes load:** `v1Golden` and one saved Phase 2 scene per feature (props, grip, animation, outdoor, `file:` import)
  decode, re-encode `==` and write no new keys while those keys are nil. Every new value is clamped in `SceneFile` restore.
- **Honest labels:** every new number shows DATASHEET, ASSUMED (with its reason) or MISSING in the inspector and the
  plan export. No new third-party code or package; Poly Haven assets only, fetched by the existing script and logged.
- README (Indonesian, matching its style): update the shortcut table, mouse line, import limits and Keterbatasan.

Not in Phase 3: multi-select, RoomPlan walls from scans, FBX/LAS/E57/splat import, glass transmission, coloured
radiosity, practical lamps that carry lights, controller input.
