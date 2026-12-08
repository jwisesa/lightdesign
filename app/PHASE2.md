# Set Light (native): Phase 2 specs

Read PLAN.md and BOUNCE.md first. Sonnet agents run these one at a time, in order A to G. Each agent touches only the files listed in its phase, then hands back to the next.

## Rules for every phase

- **Gate before handing back:** `swift build` with zero warnings, `swift test` all green, and `swift test -c release --filter performance`. The moving case must stay **≤ 33 ms wall per frame on the M1 Pro**. Each phase adds its own case to `RenderTests.performance()`.
- **Saves stay compatible:** `schemaVersion` stays 1. Every new scene key is Optional, and nil means Phase 1 behaviour. Add each key to both `SceneDocument` and `SceneFile.Loose`. Phase A adds `v1Golden` to CoreTests: an inline string copy of today's `renders/default.setlight.json`. It must decode, and re-encode `==` with no new keys written while they are nil. Every later phase re-runs it.
- **Honest numbers:** every value is labelled DATASHEET (source_url and accessed date), ASSUMED (with a reason), or MISSING (the value is not used). Do not invent photometry. A null in data stays null.
- **Shader structs:** `Item`, `Light` and `Post` in `Shaders.swift` must match the Swift structs in `Renderer.swift`, byte for byte. When a struct grows, both sides change in the same commit.
- **Caching:** never key `staticDraws` on anything that changes during a drag. Each draggable object gets its own cache, as `lightDraws` does.
- **Downloads:** the user has approved downloads from official free-licence sources. Only Poly Haven, in phase A, is needed.

## A. Location presets with furniture

**Decision: furniture comes from Poly Haven CC0 models, baked with the existing Blender pipeline.** Each prop also has a procedural box fallback (data only), used when its folder is missing, the same way the mannequin stands in for missing characters. Tests and a clean checkout need no downloads. All ids below were checked against `https://api.polyhaven.com/assets?t=models&c=furniture` (2026-12-08).

| Preset | Room (w×d×h m, ceiling) | Props (Poly Haven id × count) |
|---|---|---|
| `bedroom` | 4.0×3.6×2.6, ceiling | GothicBed_01, ClassicNightstand_01 ×2, painted_wooden_cabinet, ArmChair_01 |
| `dining-living` | 7.0×4.5×2.7, ceiling | dining_table, dining_chair_02 ×4, Sofa_01, CoffeeTable_01, Shelf_01 |
| `office` | 5.0×4.0×2.8, ceiling | metal_office_desk, modern_arm_chair_01, WoodenChair_01, steel_frame_shelves_01, drawer_cabinet |
| `studio-cyc` | 10×8×5, no ceiling | metal_stool_01. Cyc on the back and left walls; albedo 0.85 (assumed, painted white) |

Room sizes and albedos are ASSUMED typical values; say so in `note`. Each preset except the cyc gets one window with daylight.

**Download** (new `tools_scripts/fetch_polyhaven.py`, Python stdlib only):
1. For each id, GET `https://api.polyhaven.com/files/<id>`. Take `gltf["1k"]["gltf"]` (url, size, md5) and every entry of its `include` map. Include keys are relative paths (`textures/Sofa_01_diff_1k.jpg`, `Sofa_01.bin`); the `.bin` URL can point into the 4k folder, so use it as given.
2. Reject any key that is absolute or contains `..`. Print the total size and abort above 200 MB.
3. Download into `data/props_src/<id>/` (a new, empty directory per asset). Verify each file's md5 and size; delete it on mismatch.
4. Send `User-Agent: SetLightLite-asset-fetch/1.0`, as the Poly Haven Public-API README asks. Before running, re-read that README (github.com/Poly-Haven/Public-API) and polyhaven.com/license and keep to their terms. Fetch only the listed ids; no crawling.
5. Write `data/props_src/<id>/SOURCE.json`: id, `https://polyhaven.com/a/<id>`, the API url, each file's url/md5/size, `"license": "CC0-1.0"`, `"license_url": "https://polyhaven.com/license"`, and the accessed date.

**Bake** (new `tools_scripts/convert_props.py`, modelled on `convert_characters.py`, with its flags `-b --factory-startup --disable-autoexec --offline-mode`):
- Import the glTF and apply transforms: metres, Y up, front facing +Z, footprint centre at x = z = 0, bottom at y = 0. Decimate to **≤ 6,000 triangles per prop**.
- Write the SLCH mesh format (`standing.mesh`) and the `_diff_` (albedo) and `_nor_gl_` (normal) PNGs at ≤ 1024 px. The shader expects +Y-up normal maps.
- Write `data/props/<id>/manifest.json` (id, name, source, license, license_url, `bbox_m: [w,h,d]`, materials) and copy SOURCE.json beside it.
- Flag implausible bboxes (bed outside 1.9–2.4 m long, table top outside 0.70–0.80 m high, seat outside 0.40–0.50 m). Report them; never rescale silently.

**Data model:**
- `data/locations.json`: `[{id, name, note, room: Room, windows: [Window], props: [{asset, position:[x,z], yawDeg, fallbackBoxM:[w,h,d]}]}]`. `Catalog.locations` loads it. `Catalog.props: [PropAsset]` loads `data/props/*/manifest.json` by generalising `CharacterAsset.parse` (not a copy).
- New optional keys: `SceneDocument.props: [PropInstance]?` with `PropInstance {id: UUID, asset: String, position: SIMD3<Double>, yawDeg}`; `SceneDocument.location: String?`; `Room.windows: [Window]?` with `Window {wall: 0...3, centerM, sillM, widthM, heightM}`; `Room.skyLuminance: Double?` (cd/m², nil = windows dark); `Room.cyc: [Int]?` (cove walls, radius 0.6 m, assumed).
- Applying a preset replaces `room` and `props` and keeps the camera, lights and character.

**Daylight (cheap path):**
- `Photometry.renderLights` appends one panel `RenderLight` per window: `I0 = L·A`, 6500 K (assumed), shadows on (one of the 8 slots), basis ASSUMED "overcast sky luminance". Default L = 3000 cd/m² (assumed; about 9,400 lx overcast horizontal, since E = πL).
- Wall patches whose centres fall inside a window get ρ = 0, so light escapes as it does through an open ceiling. The window draws as an emissive quad (nits = L).
- No sun: it needs an orthographic shadow map. Add it when asked.

**Cyc:** the cove is a visual mesh only. Radiosity still treats the room as a box; the inspector notes this approximation.

**Furniture editing** (`AppModel`, `ThirdEyeView`):
- New `Selection.prop(UUID)`, and a sidebar "Props" catalog that inserts at the room centre. Click picks a prop (ray against its oriented bbox).
- Drag moves it on the floor (reuse `hit()`, y stays 0), clamped inside the room. `[` and `]` rotate by 15°. ⌫ deletes (generalise `deleteSelectedLight`).
- The inspector shows the asset name, licence, source link, and position and yaw steppers.

**Props and bounce:** props cast shadows. They receive bounce through an **ambient cube**: 6 `Radiosity.gather` values at the bbox centre (±x, ±y, ±z), passed as `float4 cube[6]` in `Item` and blended by normal in the vertex shader. Room and character keep per-vertex gather.

**Files:** `data/locations.json`, `data/props/*`, the two scripts; `SetLightCore/{Types,SceneFile,Catalog,Characters,Photometry,Radiosity}.swift` and new `SetLightCore/Props.swift`; `Geometry/SceneMeshes.swift` (`build(prop:)`, window quad, cove); `SetLightRender/{Renderer,Bounce,Shaders}.swift` (`propDraws[id]` cache, `BounceKey` gains props and windows); `SetLightApp/{AppModel,Views/ThirdEyeView,Views/SceneListView,Views/InspectorView}.swift`; `Tests/SetLightCoreTests/LocationTests.swift`.

**Acceptance:**
1. Every preset loads with or without `data/props`. A missing prop draws its fallback box, with bbox = `fallbackBoxM` ±1 mm.
2. With the props baked: every manifest has `license == "CC0-1.0"`, SOURCE.json md5s match the files on disk, and each mesh has ≤ 6,000 triangles.
3. Bedroom window 1.0×1.5 m with L = 3000: one extra RenderLight of 4500 cd ±0.1%, and the patches inside it have ρ = 0. With L = nil the render is bit-identical to having no window.
4. Moving a prop 1 m rebuilds only its `propDraws` entry; assert that the static cache is not rebuilt. A prop dragged to x = 99 clamps to `room.width/2 − bbox/2`.
5. In a closed room with uniform M = 100 lx, the ambient cube reads 100 lx ±2% on all 6 faces (the BOUNCE test 3 setup).

**Performance:** dragging a prop in the furnished `dining-living` with 4 shadowed lights ≤ 33 ms. Preset load (cold form factors and solve) < 1 s in release.
**Risks:** Poly Haven scale or pivots may be off (the bbox checks catch this); decimation can show texture seams; each 1k texture costs about 4 MB of GPU memory, and `Item` grows by 96 bytes; API terms may change, so re-read them before fetching.

## B. Floor plan export and still grab

**Files:**
- New `SetLightCore/FloorPlan.swift`: pure layout from (SceneDocument, Catalog) to `[PlanPrimitive]` (line, polyline, circle, rect, text, arc; grey stroke/fill and width). New `SetLightCore/PlanWriters.swift`: `svg(_:) -> String`, and `pdf(_:) -> Data` via `CGContext(consumer:mediaBox:)` and CoreText.
- `SetLightRender/ImageExport.swift` (slate). `SetLightApp/{Headless,SetLightApp,AppModel}.swift`: File > Export Floor Plan… (⇧⌘E) and Export Still… (⌥⌘E); headless `--plan <out.svg|out.pdf>` and `--still <out.png>`. `Tests/SetLightCoreTests/FloorPlanTests.swift`.

**Plan content:**
- A4 landscape (842×595 pt) at 1:50, or 1:100 if the room does not fit, with the scale printed in the title block.
- Walls with windows (double line), and prop footprints from bbox with names. Character: a circle with a nose tick for yaw.
- Camera: body and FOV wedge to the focus distance, labelled with lens height and focal length.
- Each light: head symbol (rectangle = panel, trapezoid = spot), 50%-beam wedge, name and head height ("2.40 m"), stand footprint circle, and a light-to-face dimension line labelled with the horizontal distance.
- A 1 m scale bar, and a title block (file name, location, date, "approximate: not for rigging").
- **Light schedule:** name, fixture, mount/modifier/gels (blank until C), CCT, dimmer %, head height, 3D distance to face, lux at face, basis (DATASHEET/ASSUMED/MISSING).
- Escape every user string for XML (`& < > " '`).

**Still grab:** `renderImage` at the requested size plus a 120 px slate bar below it (CoreText). The bar shows production, scene/shot/take, date, body, mode, lens, focal length, T-stop, shutter angle and fps, ISO, focus, and each light's name and CCT. New optional key `SceneDocument.slate: Slate?` with `Slate {production, scene, shot, take, notes: String?}`. The same text goes into `kCGImagePropertyPNGDictionary[kCGImagePropertyPNGDescription]` as a JSON string, with `Software = "Set Light"`.

**Acceptance:**
1. `XMLParser` parses the SVG with no error. The default scene has exactly one `<g id="light-<uuid>">` per light and one camera group.
2. Character at the origin with heightM 1.75 (face y 1.636) and a light at (3, 1.636, 4): the schedule shows **5.00 m**, and the dimension label shows a horizontal "5.00 m".
3. At 1:50, a light at x = +1.0 m sits 20.0 mm (56.69 pt ±0.1) right of the room-centre mark.
4. The PDF opens with `CGPDFDocument`: 1 page, mediaBox 842×595. A light named `A&B <key>` appears escaped in the SVG.
5. `--still` at 1920×1080 writes a 1920×1200 PNG. Read back with `CGImageSource`, its Description contains `"tStop":2.8` (default scene).

**Performance:** each export < 500 ms; the drag path is untouched.
**Risks:** CoreText metrics differ between PDF and SVG (≤ 1 mm accepted). Long schedules paginate at 25 rows.

## C. Lighting modifiers

**Data:** new `data/modifiers.json`, loaded tolerantly into `Catalog.modifiers`. Each entry: `{id, name, type: softbox|grid|gel|frame|flag|board, fits: [mount substrings]|"any", faceM?, transmission?, gridDeg?, miredShift?, datasheetNames: [String], source_url, accessed, status}`.
- **Gels:** Lee numbers, with Y% transmission as published on the leefilters.com product pages. `miredShift` follows the published conversion: 201 Full CTB (3200→5700 K) = −137.06, 204 Full CTO (6500→3200 K) = +158.65 (two decimals: at 0.1 mired, 3200 K + CTB lands on 5701.3 K), plus 202/203 (½, ¼ CTB) and 205/206 (½, ¼ CTO). Diffusion, for frames only: 216 Full White, 250 Half, 251 Quarter, 129 Heavy Frost. A null transmission makes the gel unselectable; never fill one in from memory.
- **Softboxes** (fit `"Bowens"` and `"Aputure Mount"`): Aputure Light Dome 60 and 90, with `datasheetNames` matching the fixture rows ("Light Dome 90"); one generic 60×90 cm rectbox, T 0.5, ASSUMED ("1 stop, typical double diffusion").
- **Grid 40°:** on-axis T 0.9, ASSUMED (cites the aputure-mt-pro 45° grid row: 142/159 = 0.89).
- **Frames, flags and boards** (`fits: "any"`, nominal sizes): frames 4×4 ft = 1.2 m, 6×6 = 1.8 m, 8×8 = 2.4 m, 12×12 = 3.6 m; flags 24×36 in and 48×48 in; boards white poly ρ 0.8 and muslin ρ 0.6 (both ASSUMED), black ρ 0.03.

**Scene keys (optional):**
- `LightInstance.modifierIds: [String]?`, head outward (e.g. `["light-dome-90", "grid-40"]`), and `LightInstance.gelIds: [String]?`.
- `SceneDocument.grip: [GripInstance]?` with `GripInstance {id, modifierId, position, yawDeg, tiltDeg, sizeM:[w,h]}`. Grips are placed objects, not attached to a light.
- The inspector lists only modifiers whose `fits` matches `fixture.mount`.

**Resolve chain** (`Photometry.resolve`, which returns its steps for the hover help):
1. If a datasheet row's modifier matches one of the modifier's `datasheetNames` (case-insensitive), use it → DATASHEET.
2. Otherwise derive the value. Any derived step makes the basis ASSUMED, and every step is listed:    - softbox: a panel of `faceM` with `I0 = T·Φ_bare/π`, where `Φ_bare = 2π·I0_bare·∫₀^1.5β exp(−ln2(θ/(β/2))²) sinθ dθ` (Simpson, 2000 steps, as in BOUNCE test 9);    - grid: profile `cos^n θ` with `n = ln0.5/ln cos(gridDeg/2)`, and on-axis × T;    - gels: candela × Y, and CCT = `1e6/(1e6/K + Σshift)`.
3. The panel shader takes n as a new `Light.params2.x`; n = 1 is today's Lambertian.

**Boards and frames are emitters fed by light:**
- Append each grip's 2×2 sample points as extra patches in the `patchDirect` dispatch (same kernel, same shadows).
- From the returned E_avg, a board emits `I0 = ρ·E_avg·A/π` along its normal and a frame emits `I0 = T·E_avg·A/π` on its far side. Each becomes a panel `RenderLight` on the next frame, converging the way bounce does.
- Frames and flags cast shadows. Frame samples sit 2 mm toward the source, so a frame never shadows its own input.
- Boards count against the 8 shadow slots and are assigned last.

**Files:** `data/modifiers.json`; `SetLightCore/{Types,Catalog,Photometry,SceneFile}.swift` and new `SetLightCore/Modifiers.swift`; `Geometry/SceneMeshes.swift` (softbox frustum, grid, frame/flag/board quads on a stand); `SetLightRender/{Renderer,Bounce,Shaders}.swift`; `InspectorView.swift`; `FloorPlan.swift` (modifier and gel columns, grip symbols); `Tests/SetLightCoreTests/ModifierTests.swift` and RenderTests.

**Acceptance:**
1. amaran-halo-600x + Light Dome 90 → 30300 cd, panel, DATASHEET; with no modifier → 32500 cd. aputure-infinimat-1x2 with "airbag + 1 stop" → 2426 cd.
2. Generic spot (10000 cd, β 40°) with the generic rectbox (T 0.5): Φ_bare = 5354.9 lm ±0.5%, I0 = 852.3 cd ±1%, panel 0.6×0.9, basis ASSUMED. Adding the 40° grid: n = 11.14 ±0.01, and the intensity at 20° = 0.5 × on-axis ±1%.
3. 5600 K + Full CTO → 2965 K ±1; 3200 K + Full CTB → 5700 K ±1; candela × the fetched Y, exactly.
4. A 1×1 m white board (ρ 0.8) facing a spot 2 m away: I0 = 0.8·E_avg/π ±1%, with E_avg from CPU `illuminance` at the same 4 points. A card 3 m out on the board axis reads I0/9 ±5%.
5. A 4×4 frame with 216 in front of a spot: the 10–90% edge width of its shadow on a card is > 10× the bare spot's. A 48×48 flag: the shadowed floor pixel is < 5% of the lit one.
6. A fixture with mount `"E26/E27"` is not offered the Light Dome.

**Performance:** 4 lights + 2 boards + 1 frame while dragging the key ≤ 33 ms. Board output lags one frame during a drag (accepted).
**Risks:** datasheet rows may disagree with derived values (rows win; hover shows both); panel specular under cos^n waits for E; more than 8 shadowed emitters silently lose shadows, so show a warning badge.

## D. Stands

**Data:** new `data/stands.json`: `{id, name, kind: cStand|combo|boom, minHeightM, maxHeightM, footprintM, armLengthM?, maxLoadKg?, weightKg?, source_url, accessed, status, note}`. Fill it from manufacturer spec pages; candidates to verify are the Avenger A2033F C-Stand 33, Matthews 40" C-stand, Avenger A5036 combo, Avenger D600 Mini Boom and Matthews Mini Boom. A value that cannot be found stays null, and the geometry then uses the Phase 1 sizes (C-stand 0.9 m footprint, combo 1.2 m), labelled ASSUMED.

**Scene keys:** `LightInstance.standId: String?` (nil maps the old `stand` enum to the first entry of that kind), and `LightInstance.boomArmM: Double?`.

**Geometry** (`SceneMeshes.standMesh`):
- C-stand: turtle base with 3 legs (one raised, the sliding leg), risers up to the head, and a grip head plus 40" arm (1.016 m) when a grip is attached.
- Combo: 3-leg base. Boom: the riser top is at the head minus the horizontal arm vector along yaw, with a counterweight at −0.4 × the arm.
- A head outside [min, max] draws at the clamp, and the inspector shows amber "out of range for <stand>". The plan footprint comes from data.

**Files:** `data/stands.json`, `SetLightCore/{Types,Catalog,SceneFile}.swift`, `Geometry/SceneMeshes.swift`, `FloorPlan.swift`, `InspectorView.swift`, `GeometryTests.swift`.

**Acceptance:**
1. Stand top = head height ±1 mm at 0.5, 2.0 and 3.5 m, for heads in range. Footprint bbox = `footprintM` ±1 cm.
2. Boom with arm 1.0 m, head at (0, 2.5, 0), yaw 0: riser top at (0, 2.5, +1.0) ±1 mm, opposite the beam.
3. A 4.0 m head on a 3.28 m-max stand is flagged, and the mesh top = 3.28. An old file with `"stand":"comboStand"` draws a combo stand.

**Performance:** one stand rebuild < 0.5 ms (debug), inside the per-light cache.
**Risks:** spec pages may quote heights with or without the arm; record which in `note`.

## E. Skin shading and soft shadows (fixes faceted temple shadows)

**Cause** (right temple in `renders/char_Male_Adult_01.png`): shadows test against the flat low-poly triangles while shading uses smooth normals. This is the shadow terminator problem.

**Fix 1, terminator:** before the shadow lookup, apply Hanika's "Hacking the shadow terminator" (*Ray Tracing Gems II*, 2021): `p' = Σ bᵢ·(p − ((p − vᵢ)·nᵢ) nᵢ)`.
- Barycentrics come from `[[barycentric_coord]]`; the triangle's 3 positions and normals come via `[[primitive_id]]` from the index, position and normal buffers bound in the fragment stage.
- Check `device.supportsShaderBarycentricCoordinates` at init (expected true on M1; assert it in a test). If false, fall back to a normal offset of `texel·(1 + 3·(1 − N·L))`.

**Fix 2, PCSS for all lights:**
- Source size: panel = panel size, softbox = face size, spot = 0.10 m (ASSUMED reflector opening).
- Blocker search: 16 taps of raw depth via `maps.sample`, linearised with near 0.25 and far 60. Penumbra `w = size·(d_r − d_b)/d_b`.
- Filter: 32 Vogel taps with the existing per-pixel spin, replacing the fixed radius in `shadowFactor`.

**Skin:**
- New `DrawItem.surface: Surface?` (`.matte` default, `.skin`, `.gloss(roughness)`) and `Item.shade: float4` (roughness, F0, wrap on, 0).
- Skin applies to character materials whose name contains `head` (ASSUMED mask; body textures mix skin and cloth). Bodies get `.gloss(0.6)`.
- Specular: GGX with Smith G, roughness 0.6 and F0 0.02 for skin (gloss surfaces keep F0 0.028), all ASSUMED. No skin specular on dark texels (painted hair and brows; luminance mask 0.04 to 0.16, ASSUMED). Diffuse × (1 − F0). Panel sub-emitters widen roughness: `α' = min(1, α + r_src/(2d))`.
- Subsurface: energy-normalised wrap diffuse `max(0, (N·L + w)/(1 + w))/(1 + w)` per channel, w = (0.08, 0.04, 0.02) (ASSUMED). The shadow factor also uses the wrap.

**Files:** `SetLightCore/Types.swift`, `Geometry/SceneMeshes.swift`, `SetLightRender/{Shaders,Renderer,ShadowMaps}.swift`, RenderTests.

**Acceptance:**
1. Terminator: a smooth-normal icosphere (subdivision 1, 80 triangles) lit at 70° from the view. Over 0.05 < N·L < 0.4, mean |rendered − analytic smooth Lambert| < 3% of peak. Record the before-fix value to show it fails today (`renders/terminator_{before,after}.png`).
2. PCSS: a 0.3 m panel 2.0 m above the floor with an occluder edge 1.0 m below it has a geometric penumbra of 0.30 m. 10–90% width = 0.24 m ±25%; a spot (0.10 m) gives 0.08 m ±25%.
3. Skin card ρ 0.35 at normal incidence, light coaxial with the camera: specular/diffuse = 0.498 ±5% (D = 1/πα², α = 0.2025). At 60° off the mirror direction, skin = Lambert ±3%. A CPU integral of the wrap term under uniform light = Lambert ±1%.
4. Grey card, shadow (< 5%) and bounce tests are unchanged. The lead checks `char_*.png` for no faceted temple edge.

**Performance:** PCSS + GGX add ≤ 4 ms GPU at 1080p with 4 shadowed lights; the moving case stays ≤ 33 ms.
**Risks:** `primitive_id` needs index buffers bound in the fragment stage; PCSS bleeds light where blockers overlap; the skin mask is a guess per asset.

## F. Lens character

**Data:** `LensSeries` gets optional `apertureBlades: Int?` (nil = round), `bladeRotationDeg?`, `anamorphicSqueeze: Double?` (nil = 1), and `vignetteCornerStops: Double?` (wide open; nil = natural cos⁴ falloff, ASSUMED thin lens; on load, spherical lenses without data get 0 = none, so test 4 holds. cos⁴ therefore applies to anamorphics without data and to a lens left nil in code, as in test 3). Add `generic-anamorphic-2x` (40/50/75/100 mm, T2.8, 2.0×, status "generic") to `data/lenses.json`.

**Optics:** `hFOV = 2·atan(squeeze·w/2f)`; the desqueezed aspect is squeeze × sensor aspect, applied before frame lines. Horizontal CoC = vertical CoC / squeeze, giving ovals taller than wide (ASSUMED rear-anamorphic behaviour).

**Post:** the DOF gather keeps samples inside a rotated n-gon (weight 0 outside) and scales sample x by 1/squeeze. Vignette multiplies by `cos⁴(atan(r_mm/f))`, or by `2^(stops·(r/r_corner)²)` when data gives stops. It applies after DOF and before false color; the incident-stop readout is unaffected.

**Files:** `SetLightCore/{Types,Optics,ViewMath}.swift`, `data/lenses.json`, `SetLightRender/{Shaders,PostProcess,Renderer}.swift`, `MonitorView.swift` (squeeze in the strip), Core and Render tests.

**Acceptance:**
1. `horizontalFOVDeg(50, 24.9, squeeze 2)` = 52.95° ±0.01.
2. Out-of-focus point highlight: max/min radius of the thresholded spot = 1.155 ±0.05 with 6 blades, 1.00 ±0.05 round; anamorphic height/width = 2.0 ±10%.
3. Uniform wall, 35 mm lens on 36 mm full frame: corner/centre = −0.93 stops ±0.1; with `vignetteCornerStops` −1.5 it reads −1.5 ±0.1.
4. Spherical lenses with nil fields render bit-identical to before (golden).

**Performance:** ≤ +1 ms on the DOF pass.
**Risks:** no cat's-eye bokeh at the frame edges, and the vignette does not change when stopping down; add both when asked.

## G. Camera and character movement keyframes

**Data:** `SceneDocument.animation: Animation?` with `Animation {fps, durationS, camera: [CamKey], character: [CharKey]}`, `CamKey {t, position, yawDeg, pitchDeg, rollDeg, focalMm, focusM, ease: linear|smooth}` and `CharKey {t, position, yawDeg}`. nil means a static scene.

**Interpolation** (new `SetLightCore/Animation.swift`, pure): centripetal Catmull-Rom for position, shortest arc for angles, log-space lerp for focal length and focus; `smooth` applies smoothstep to the segment parameter. `sample(at t) -> SceneDocument`, clamped to the end keys.

**UI:** a timeline strip under the monitor with scrubber and play/pause (Space). K records a key for the selected camera or character at the playhead; ⌫ deletes the key under it. The third eye draws the camera path as overlay lines with key dots. Headless `--frames a-b --out dir/` writes `dir/frame_%04d.png`.

**Files:** `SetLightCore/{Types,SceneFile}.swift`, new `SetLightCore/Animation.swift`, new `SetLightApp/Views/TimelineView.swift`, `AppModel.swift`, `ContentView.swift`, `ThirdEyeView.swift`, `Headless.swift`, `Geometry/SceneMeshes.swift` (path gizmo), `Tests/SetLightCoreTests/AnimationTests.swift`.

**Acceptance:**
1. Samples at key times equal the keys exactly. Two linear keys, (0,1.6,3) at 0 s and (2,1.6,3) at 2 s, give x = 1.000 ±1e-9 at 1 s.
2. Yaw 350° → 10° crosses 0° at the midpoint, not 180°. Focal length 25 → 100 mm reads 50 mm at the midpoint.
3. 24 fps over 5 s = 120 frames from `--frames 0-119`; frame 0 is bit-identical to a static render of the first key.
4. Round trip is `==` with animation, and the v1 golden is unchanged.

**Performance:** each playback or scrub frame ≤ 33 ms, including the bounce update when the character moves (8 Jacobi iterations; bounce may lag during playback, which is accepted).
**Risks:** no shutter-angle motion blur yet; lights are not keyable; `hasUnsavedChanges` must ignore the playhead.
