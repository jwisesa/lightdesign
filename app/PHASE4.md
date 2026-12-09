# Set Light (native): Phase 4 specs

Read PLAN.md, PHASE2.md ("Rules for every phase") and PHASE3.md first. Their rules apply unchanged:

- Zero-warning `swift build`, all tests green, `swift test -c release --filter performance` ≤ **33 ms wall per frame while
  dragging** on the M1 Pro, with each phase adding its own case.
- `schemaVersion` stays 1. Every new scene key is Optional, nil means Phase 3 behaviour, the key is added to both
  `SceneDocument` and `SceneFile.Loose`, and its values are clamped in `SceneFile.clamp`. `v1Golden` and one saved
  Phase 3 scene per feature decode, re-encode `==`, and write no new keys while those keys are nil.
- `Item`/`Light`/`Post`/`Frame` stay byte-identical between `Shaders.swift` and `Renderer.swift`, and both sides change in
  the same commit. Every draggable object has its own draw cache.
- Every number is labelled DATASHEET (source and accessed date), ASSUMED (with a reason), or MISSING (not used). A null in
  data stays null and is never filled in from memory. Accuracy target: ±1 stop against theory.
- No third-party code or Swift package in the app. Apple frameworks only (Metal, MetalPerformanceShaders, CoreText, …).
- Downloads come only from the sources named here, fetched by the scripts named here, md5 or sha256 checked, and logged in
  `data/DOWNLOADS.md`. A **new host** (kenney.nl, github media for Rocketbox, makehumancommunity.org,
  extensions.blender.org) needs the user's yes in chat before its first fetch. The lead asks; agents do not.

Sonnet agents run the phases one at a time in the order of section H. Each phase ships alone. Other agents are editing
`app/` and `data/`, so re-read each file before editing it and find functions by name, not by line number.

User request (translated from Indonesian) → section:

| # | Request | Section |
|---|---|---|
| 1 | Many more sets and assets: furniture, props, vehicles, characters, clothing (swappable outfits) | C, D, G |
| 2 | Grip and supporting grip need thumbnails and 3D, so the set footprint is visible, also on the floor plan | B |
| 3 | Since output is computed, also compute required power, and export an equipment list | A |
| 4 | A truly realistic option for the still grab | F |
| 5 | Fog/haze for volumetric light | E |

---

## A. Power and equipment list

### Decisions
- **Watts** come from `FixtureSpec.watts` (DATASHEET; 314 of 431 fixtures have it). The data does not always say whether
  the number is the rated or the maximum draw, so the hover text says: "`watts` from the fixture data (rated or maximum
  draw, as the source states; see source)". A nil value is MISSING: it counts as 0, and the UI shows how many lights it
  left out. It is never guessed.
- Planning is **at full output** (dimmer ignored), because gaffers plan the truck for 100%. All lights count, hidden ones
  too: a switched-off light is still on the truck.
- `SceneDocument.power: PowerSetting?` (nil = the defaults below, computed but not written):
  ```swift
  public struct PowerSetting: Codable, Equatable, Sendable {
      public var volts = 220.0        // PLN nominal, Indonesia (default; user picks)
      public var circuitAmps = 16.0   // per circuit breaker; ASSUMED 16 A Schuko outlet
      public var powerFactor = 0.9    // ASSUMED typical LED driver with PFC (tungsten is 1.0, so amps read high there)
      public var loadFactor = 0.8     // ASSUMED continuous-load limit (common 80% practice; PUIL 2011 not checked)
      public var supplyVA: Double?    // the location's supply, e.g. a PLN 2200 VA house; nil = not checked
  }
  ```
  Clamp: volts 90...480, circuitAmps 1...400, powerFactor 0.5...1, loadFactor 0.5...1, supplyVA 0...1e7.
- **Amps** (single phase): `I = W / (V · PF)`. VA = `W / PF`.
- **Circuits** (new `SetLightCore/Power.swift`, pure): sort lights by azimuth `atan2(z, x)` around the room centre (ties by
  name, then id), then next-fit into circuits of capacity `circuitAmps · loadFactor`. Neighbours share a circuit, which is
  what a gaffer cabling by area does. A light above the capacity gets a circuit of its own, flagged "exceeds one circuit".
  ponytail: next-fit, at most twice the optimal circuit count; first-fit decreasing if a gaffer asks for fewer circuits.
- **Supply:** if `supplyVA` is set and total VA exceeds it, amber "Supply 2200 VA exceeded: 3600 VA needed. Generator
  ≥ 4.5 kVA (ASSUMED 80% loading)" (generator = total VA / 0.8).
- **Equipment list** (new `SetLightCore/Equipment.swift`, pure): `Equipment.list(_ s, _ c) -> [Line]`, with
  `Line {category, item, qty: Int, wattsEach: Double?, basis: String, note: String}`. Identical items are merged with a
  count. Categories, in order:
  1. Camera: body + sensor mode, lens series + focal length.
  2. Lighting: fixtures by id (brand model, W each, W total, basis).
  3. Modifiers and gels: by id across all lights (gels as sheets).
  4. Stands: light stands by `standId`/kind (ASSUMED map, as the floor plan uses), plus boom arms.
  5. Grip: frames, flags, boards by modifier id with size, plus their support stands (section B `supports`).
  6. Grip gear: `gear:` props by id (section B).
  7. Expendables, all counts ASSUMED and labelled so: sandbags, 1 per stand and 2 per boom; stingers, 1 per light.
  8. Power: "N × 16 A circuits at 220 V", total W, A, VA.
  9. Haze (section E): "1 hazer, model not specified" when `haze` is set.
  10. Art department: props by name and count; character and outfit as "Wardrobe".
- **Writers:** `Equipment.csv(_ lines, _ plan: Power.Plan) -> String`, RFC 4180 (fields quoted when they hold `,` `"` or a
  newline; `"` doubled), UTF-8 with no BOM, header `Category,Item,Qty,Watts each,Watts total,Basis,Notes`, then the power
  summary and one row per circuit ("Circuit 2: Key, Back"). The floor plan gets an extra **"Equipment and power"** page
  (or pages, 25 rows each) by generalising its private `table()` to take headers and column stops. The light rows of
  `FloorPlan.Row` gain `watts`, `amps`, `circuit` fields that are **not** in `cells`, so the existing plan table is
  unchanged.

### UI
- **Light schedule (dock):** three columns after "Lux to light": "W", "A", "Circuit". A footer line: "Total 900 W ·
  4.5 A at 220 V · 1 of 16 A circuit (80%) · PF 0.9 ASSUMED", plus a "Power…" button that opens a popover with volts
  (Picker 220, 230, 240, 120, 100, plus a field), circuit amps (6, 10, 13, 16, 20, 32, plus a field), power factor, load
  factor and supply VA. Amber lines: "2 lights without watts: MISSING, not counted"; the supply warning.
- **Inspector, light, Output section:** "Power 500 W DATASHEET · 2.53 A · circuit 1".
- **File > Export Equipment List…** (⇧⌘L, free in the README table) writes CSV. Headless: `--equipment out.csv`.
- **Floor plan:** one title-block line "Power: 900 W, 4.5 A at 220 V, 1 circuit (ASSUMED PF 0.9, 80% load)", plus the
  equipment page.

### Files
New `SetLightCore/Power.swift` and `SetLightCore/Equipment.swift`; `SetLightCore/{Types,SceneFile,FloorPlan}.swift`;
`SetLightApp/{AppModel,SetLightApp,Headless}.swift`; `SetLightApp/Views/{DockView,InspectorView}.swift`; new
`Tests/SetLightCoreTests/PowerTests.swift`; `README.md`.

### Acceptance
1. Default scene (aputure-nova-ii-1x1 500 W and aputure-storm-400x 400 W, both DATASHEET) at the defaults: 2.525 A and
   2.020 A ±0.001, total 900 W, 4.545 A, 1000 VA, 1 circuit.
2. Synthetic: four 1200 W lights at 220 V, PF 1, 16 A, 0.8 → 5.4545 A each, capacity 12.8 A, circuits [2, 2]. One 3000 W
   light (13.64 A) gets its own circuit, flagged.
3. A fixture with nil watts: MISSING, counted 0, `unknown == 1`, and the CSV row's basis is "MISSING".
4. CSV: a light named `Key, "hard"` round-trips through a minimal RFC 4180 parser in the test. Merged counts: two
   identical fixtures → one line, qty 2.
5. `power` nil is not written; a scene with `power` set round-trips `==`; `volts: 5` clamps to 90.
6. The plan PDF has one extra page with the default scene; `--equipment` writes the same CSV as the app.

**Performance:** `Power.plan` + `Equipment.list` for 60 lights < 2 ms (debug), computed on panel refresh, never per drag frame.

---

## B. Grip footprint, supporting gear, thumbnails

Today a frame, flag or board draws with one C-stand beside it (`SceneMeshes.build(grip:)`), but the floor plan shows only
the grip line, not the stand. Placed supporting gear (apple boxes, sandbags, dolly, track) does not exist, and the modifier
catalog has no pictures.

### Decisions
- **One source of truth for grip stands:** `GripInstance.supports(_ c: Catalog) -> [GripSupport]` in `Modifiers.swift`,
  with `GripSupport {base: SIMD3<Double>, top: SIMD3<Double>, stand: Stand?, kind: StandKind, arm: Bool}`. The rule is
  ASSUMED rigging, and the inspector says so:
  - largest side ≤ 1.9 m (4×4, 6×6, flags): one C-stand at `p + u·(w/2 + 0.1)`, grip head and 40" arm, as today.
  - larger (8×8, 12×12, 20×20): two combo stands at `p ± u·(w/2 + 0.05)`, tops at the frame's side mid-points, no arm.
    (Real 12×12 and 20×20 frames often go on high rollers or overhead; combo is the nearest entry in `stands.json`.)
  - riser top ≤ 0.15 m (a grip lying on the floor): no stand.
  `build(grip:)`, the floor plan and the equipment list all call `supports`. Footprint diameter = `stand.footprint` (DATASHEET
  where `stands.json` has it), else the Phase 1 sizes (C-stand 0.9 m, combo 1.2 m, ASSUMED).
- **Floor plan:** each support is a footprint circle (grey 0.7, as for light stands) plus an arm line when `arm`. Labels
  avoid the circles (`block`).
- **Supporting gear as props.** A gear item is a `PropInstance` whose asset is `"gear:<id>"`. It needs no new scene key,
  and it gets drag, rotate, ⌘D, ⌫, hide, clamping, floor-plan footprint and prop label for free. Old builds draw an unknown
  `gear:` id as the 0.5 m fallback cube.
  - New `data/gear.json`, loaded tolerantly into `Catalog.gear: [GearItem]`:
    `{id, name, kind: applebox|sandbag|track|dolly|tripod|ladder, sizeM: [w, h, d], weightKg?, source_url?, accessed?, status: datasheet|third_party|assumed, note}`.
    `propSize`, `propName` and `propIds` learn the prefix (`Props.swift`).
  - Starting entries, checked by the agent against maker pages before writing. A value not found stays ASSUMED, with the
    note saying so:

    | id | sizeM [w, h, d] | basis to check |
    |---|---|---|
    | applebox-full / -half / -quarter / -pancake | 0.508 × 0.203 / 0.102 / 0.051 / 0.025 × 0.305 | 20×12×8 in nominal (Matthews or MSE product page) |
    | sandbag-15lb, sandbag-25lb | 0.45×0.12×0.25, 0.55×0.14×0.28 | weight from the maker; sizes ASSUMED |
    | track-8ft, track-4ft | 0.70 × 0.08 × 2.438 / 1.219 | section lengths nominal; gauge (rail centres) ASSUMED 0.62 m unless found |
    | dolly-doorway | 0.76 × 0.25 × 1.22 | generic doorway dolly; check one maker, else ASSUMED |
    | tripod | 1.0 × 1.5 × 1.0 | ASSUMED spread and height; no brand |
    | ladder-6ft | 0.55 × 1.83 × 0.90 | ASSUMED A-frame |
  - Mesh `SceneMeshes.gearMesh(kind:size:)`, each ≤ 15 lines from existing `Prim`s: applebox = box (albedo 0.35, ASSUMED
    wood); sandbag = two capsules side by side; track = two rails (cylinder r 0.02 at ±gauge/2) with a sleeper every 0.6 m;
    dolly = deck box + 4 wheels; tripod = 3 legs from an apex at h, plus a head box; ladder = two A-frame rail pairs plus
    rungs every 0.3 m. Casts shadows; ambient-cube bounce like props.
  - Track is laid by duplicating sections (⌘D) end to end with snapping. No length key, no curves.
- **Thumbnails, generalised.** `Renderer.thumbnail(_ f:…)` becomes `thumbnail(items: [DrawItem], azimuthDeg: Double = 38,
  width:height:)` (it frames the items' bounds and keeps today's three lights and exposure). The fixture call builds its
  items exactly as now. New callers:
  - grip: `SceneMeshes.build(grip: GripInstance(modifierId:, position: (0, faceM.h/2 + 0.2, 0), sizeM: faceM), c)`, so the
    picture shows the frame on its stand(s);
  - gear: `build(prop: PropInstance(asset: "gear:<id>", position: .zero), c)`;
  - props and characters (used in section C/D, free here): `build(prop:)` and `characterItems`.
  The app's `FixtureThumbnail` becomes `CatalogThumbnail(key: String, items: @MainActor () -> [DrawItem])` with the same
  lazy 60 ms task and cache. The thumbnail renderer is its own `Renderer` and **drops its texture cache after each
  thumbnail** (new internal `purgeTextures()`), so 2048 px character textures never pile up.

### UI
- **Modifiers catalog:** grip rows (frames, flags, boards, nets) show a 40×30 thumbnail in a `FoamPocket`, as fixtures do.
  A new section "Grip gear" lists `Catalog.gear` with thumbnails and the badge (DATASHEET or ASSUMED). Place, double-click or
  drag (`prop:gear:<id>` payload) adds it at the room centre or at the drop point.
- **Scene list "Grip" section:** gear props are listed under Grip, not under Props (filtered by prefix). The empty text
  becomes "Frames, flags, boards and gear: Modifiers catalog".
- **Inspector, grip:** "Stands: 1 C-stand, footprint 0.70 m DATASHEET" or "2 combo stands … (rigging ASSUMED)".

### Files
`data/gear.json` (new), `SetLightCore/{Modifiers,Props,Catalog,FloorPlan}.swift`, `Geometry/{ModifierShapes,SceneMeshes}.swift`,
`SetLightRender/Thumbnail.swift`, `SetLightRender/Renderer.swift` (`purgeTextures`), `SetLightApp/Views/{FixtureThumbnail,
ModifierCatalogView,SceneListView,InspectorView,ThirdEyeView}.swift`, `Tests/SetLightCoreTests/{GeometryTests,FloorPlanTests}.swift`,
`Tests/SetLightRenderTests/RenderTests.swift`.

### Acceptance
1. `supports`: a 4×4 at yaw 0 → 1 C-stand, base at x = +0.70 ±1 mm, `arm`; a 12×12 → 2 combo stands at x = ±1.85 ±1 mm;
   a grip with its riser below 0.15 m → none. The grip mesh's stand tops equal `top` ±1 mm.
2. The plan SVG has one footprint circle per support inside `<g id="grip-<uuid>">`, radius = footprint/2 at scale ±0.1 pt.
3. `gear:applebox-full` placed: plan footprint = sizeM w×d ±1 mm; equipment list qty 1; an unknown `gear:x` draws the
   0.5 m cube and loads without an issue.
4. Thumbnail: the 4×4 frame thumbnail has > 5% non-background pixels; rendering 50 grip thumbnails grows the
   thumbnail renderer's texture memory by 0 (purged).
5. A Phase 3 scene with grips renders bit-identically for grips ≤ 1.9 m (the C-stand path is unchanged).

**Performance:** a thumbnail ≤ 15 ms at 112×84 (lazy, off the drag path); dragging a 12×12 with 4 shadowed lights ≤ 33 ms.

---

## C. More sets and props (furniture, practicals, vehicles)

### Decisions
- **Same mechanism as PHASE2 A / PHASE3 E:** Poly Haven CC0 via `fetch_polyhaven.py` and `convert_props.py`, fallback boxes,
  bbox plausibility checks that report (never silently rescale), `box:` built-ins, and a `DOWNLOADS.md` row per asset. Every Poly
  Haven id below was read from `api.polyhaven.com/assets?t=models&c=<category>` on 2026-12-09 (furniture, appliances,
  electronics, lighting, and the `hidden_alley` collection). Fallback boxes are the API dimensions reordered as [x, z, y]
  = [w, h, d] in metres, as before.
- **Tabletop and hanging props:** `PropInstance.lift` (already a key; today only imported models honour it) is honoured for
  baked props, gear and fallback boxes too. Apply it in `build(prop:)` for the baked and box branches only: `modelTransform`
  already lifts imports, so must not lift them twice. Page Up/Down raises or lowers a selected prop by 10 cm (Shift 1 cm),
  clamped to 0...room.height − size.y. A preset item may carry `liftM: Double?` (`LocationPreset.Item`, data only). The plan
  is a top view, so nothing changes there.
- **Categories:** `convert_props.py` writes `category` into each manifest from a table (Furniture, Seating, Tables, Storage,
  Practicals, Appliances, Vehicles, Street, Workshop). `PropAsset.category: String?` is decoded optionally; older manifests
  without it show under "Other".
- **Practicals are props, not lights:** lamps, chandeliers and street lamps carry no light. Their inspector note says "Not a
  light: add a fixture for its output." (Practicals that emit light stay out of scope, as in Phase 3.)
- **Extra props** (no preset; fetch and bake): GreenChair_01, Rockingchair_01, mid_century_lounge_chair, Ottoman_01,
  WoodenTable_01, wooden_picnic_table, vintage_day_bed, vintage_cabinet_01, old_bed_frame, gallinera_table, Television_01,
  television_02, CashRegister_01, vintage_microwave, desk_lamp_arm_01, Chandelier_01, hanging_industrial_lamp, ceiling_fan,
  mounted_fluorescent_lights, tool_cart, drill_press_01, portable_generator, old_tyre, barrel_stove, utility_box_02,
  concrete_road_barrier_02, plus every id in the presets below. `classic_laptop` is listed by the API as 0.65×0.49×0.54 m,
  which is implausible for a laptop: fetch it, let the bake flag it, and do not ship it unless the glTF disagrees with the API.
- **Vehicles: the honest picture** (details in G). Poly Haven has one vehicle (`covered_car`, already used). Realistic free
  CC0/MIT cars, motorbikes and buses were **not found** at any official free source. Decision:
  1. **Kenney "Car Kit" (CC0, kenney.nl/assets/car-kit, 45 files, glTF/FBX/OBJ)**: stylised low-poly sedan, van, truck,
     ambulance, police, fire truck and others. New `tools_scripts/fetch_kenney.py` (stdlib; host allowlist `kenney.nl`; the
     same path checks as `fetch_polyhaven.py`; zip extracted into a new empty `data/props_src/kenney-car-kit/`; sha256 of the
     zip and of each extracted file recorded in SOURCE.json, because Kenney publishes no checksums; `License.txt` read and
     copied). `convert_props.py --kenney` bakes the kit's road vehicles that are present (list the zip, do not assume
     names), **scaled uniformly so the length equals an ASSUMED class length**: sedan/taxi/police 4.7 m, hatchback 4.0,
     SUV 4.7, van 5.0, pickup 5.3, ambulance 5.5, box truck 7.0. The manifest note says "stylised model scaled to a typical
     class length (ASSUMED), not a specific vehicle"; the bake reports width and height when they are > 15% off the class
     (1.8 / 1.45 m for a sedan, etc.).
  2. **Built-in box stand-ins** where nothing exists: `box:scooter` [0.70, 1.15, 1.85] (a typical step-through scooter,
     ASSUMED; common on Indonesian sets), used in `alley-night` below.
- **New location presets** (`data/locations.json`). Room sizes, albedos, windows and positions are ASSUMED typical values,
  and each `note` says so. Positions are [x, z] m; yaw in degrees (a prop's front faces +Z); windows are `{wall, centerM,
  sillM, widthM, heightM}`. Every position below was checked against `Catalog.clamped` (turned bbox inside the room). Every
  interior preset with windows gets `skyLuminance` 3000, as in Phase 2.

| id | Room w×d×h, ceiling, albedo wall/floor | Windows | Props: id [w,h,d] at [x,z] yaw (lift) |
|---|---|---|---|
| `living-room` | 5.0×4.0×2.8, yes, 0.65/0.3 | {0, 0, 0.9, 1.6, 1.4} | painted_wooden_sofa [2.45,1.28,0.79] at [0,−1.55]; sofa_02 [1.81,0.71,0.82] at [−2.0,0.2] yaw 90; coffee_table_round_01 [1.30,0.49,1.30] at [0,−0.3]; modern_wooden_cabinet [2.44,0.68,0.52] at [0,1.74] yaw 180; Television_01 [0.60,0.46,0.47] at [0,1.74] yaw 180 lift 0.68; side_table_01 [0.55,0.55,0.45] at [1.6,−1.7]; ceiling_fan [1.46,0.52,1.46] at [0,−0.3] lift 2.23 |
| `hotel-room` | 4.5×6.0×2.7, yes, 0.6/0.25 | {3, −0.6, 0.5, 1.6, 1.8} | GothicBed_01 [1.49,1.53,2.04] at [0.5,−1.95]; painted_wooden_nightstand [0.50,0.62,0.51] at [−0.55,−2.7] and [1.55,−2.7]; sofa_02 at [−1.8,1.6] yaw 90; modern_coffee_table_01 [1.20,0.39,0.60] at [−0.9,1.6] yaw 90; painted_wooden_cabinet_02 [1.00,2.57,0.73] at [1.85,2.5] yaw −90; small_wooden_table_01 [0.92,0.53,0.44] at [2.0,0.2] yaw −90; painted_wooden_chair_02 [0.64,1.26,0.66] at [1.4,0.2] yaw 90 |
| `bar` | 8.0×6.0×3.0, yes, 0.25/0.15 (dark finishes, ASSUMED) | — | box:back_bar_shelf [3.5,2.0,0.4] at [0,−2.8]; box:bar_counter [3.5,1.1,0.6] at [0,−1.7]; bar_chair_round_01 [0.48,0.75,0.49] ×4 at [−1.2,−1.0] [−0.4,−1.0] [0.4,−1.0] [1.2,−1.0]; round_wooden_table_02 [0.8,0.75,0.8] at [−2.4,1.0] and [2.4,1.0]; metal_stool_02 [0.45,0.46,0.47] at [−3.0,1.0] [−1.8,1.0] [1.8,1.0] [3.0,1.0]; sofa_03 [2.73,1.12,0.93] at [0,2.5] yaw 180 |
| `garage` | 7.0×6.0×3.0, yes, 0.45/0.3 (concrete) | {0, −1.0, 1.2, 1.5, 1.0} | rollershutter_door [3.08,2.4,0.3] at [0,2.85] yaw 180; covered_car [1.79,1.41,4.38] at [0.3,0.3]; tool_cart [1.27,0.96,0.75] at [−2.6,−2.5]; drill_press_01 [0.37,0.90,0.60] at [−1.4,−2.6]; steel_frame_shelves_02 [0.59,2.14,0.50] at [3.2,−1.5] yaw −90; portable_generator [0.82,0.58,0.56] at [2.6,1.6]; old_tyre [0.60,0.60,0.165] at [−3.3,1.2] yaw 90; barrel_stove [0.60,0.86,0.60] at [−2.5,0.3]; industrial_storage_cart [1.6,1.38,1.1] at [−2.5,−0.9] |
| `alley-night` | outdoor 6×20×10, floor 0.12. `outdoor` {sunAzimuthDeg 45, sunElevationDeg 30, **sunLux 0, skyLux 1**}: urban night sky glow, ASSUMED. iso 3200, tStop 2.0 | — | box:alley_wall [0.3,6.0,20] at [−2.85,0] and [2.85,0]; metal_trash_can [1.85,0.91,0.56] at [−2.4,−4] yaw 90; utility_box_02 [0.92,1.12,0.43] at [2.45,−6] yaw −90; old_tyre at [−2.3,3]; concrete_road_barrier_02 [1.57,1.11,0.44] at [0,8]; barrel_stove at [2.2,2]; box:scooter at [1.9,4] |
| `tea-house` | 7.0×6.0×3.0, yes, 0.55/0.25 | {3, −1.8, 0.9, 1.6, 1.6}, {3, 1.8, 0.9, 1.6, 1.6} | chinese_tea_table [0.84,0.50,0.84] at [−1.6,0.5]; chinese_armchair [0.85,1.59,0.79] at [−2.45,0.5] yaw 90 and [−0.75,0.5] yaw −90; round_wooden_table_02 at [1.8,0.5]; chinese_stool [0.60,0.63,0.51] at [1.8,−0.35], [1.05,0.95] yaw 90, [2.55,0.95] yaw −90; chinese_screen_panels [1.29,1.60,0.38] at [0,−1.6]; chinese_cabinet [1.26,2.87,0.55] at [−2.0,−2.72]; chinese_console_table [1.72,0.66,0.34] at [1.5,−2.83]; chinese_chandelier [0.88,0.75,0.88] at [−1.6,0.5] lift 2.15 |
| `barbershop` | 4.0×6.0×2.8, yes, 0.7/0.3 | {3, 0, 0.3, 3.0, 2.2} (storefront) | box:barber_counter [3.0,0.9,0.5] at [0,−2.75]; BarberShopChair_01 [0.76,1.49,1.33] at [−0.9,−1.7] and [0.9,−1.7] yaw 180; painted_wooden_bench [1.16,0.89,0.50] at [−1.7,1.4] yaw 90; side_table_tall_01 [0.38,0.76,0.38] at [1.7,2.6] |

  New `box:` ids (each with one size only): back_bar_shelf, bar_counter, alley_wall, barber_counter, scooter. No hospital
  preset: no CC0 hospital bed was found (G).
- **Catalog UI at ~150 props:** `PeoplePropsView` gets a search field (reuse `matches`), sections by category, and
  `CatalogThumbnail` rows (B). Assets not downloaded group under "Not downloaded (box)".

### Files
`data/locations.json`, `data/gear.json` (B), `tools_scripts/{fetch_polyhaven,convert_props}.py`, new `tools_scripts/fetch_kenney.py`,
`data/DOWNLOADS.md`, `SetLightCore/{Props,Catalog}.swift`, `Geometry/SceneMeshes.swift` (lift), `SetLightApp/AppModel.swift`
(Page Up/Down for props), `SetLightApp/Views/{SceneListView,InspectorView}.swift`, `Tests/SetLightCoreTests/LocationTests.swift`, `README.md`.

### Acceptance
1. Every preset loads with and without `data/props`; every fallback box = `fallbackBoxM` ±1 mm; no `box:` id has two sizes;
   clamping moves no listed prop by more than 1 cm; lifted props sit at `lift` ±1 mm and below the ceiling.
2. Every new Poly Haven asset: manifest `license == "CC0-1.0"`, md5s match SOURCE.json, ≤ 6,000 triangles, a DOWNLOADS row.
   Kenney: sha256s match SOURCE.json, `License.txt` says CC0, the manifest note carries the ASSUMED class length.
3. Lift: a baked prop with lift 0.68 draws its lowest vertex at y = 0.68 ±1 mm; an imported model with lift L is unchanged
   from Phase 3 (no double lift).
4. Each preset loads in < 1 s release; `bar` (no window) and `alley-night` (sunLux 0) render with no NaN; dragging a light in
   `tea-house` with 4 shadowed lights ≤ 33 ms.

---

## D. Characters and swappable outfits

### Decisions
- **What "outfit" means here.** Rocketbox (MIT, current source) bakes clothing into each avatar's mesh and texture, so a
  Rocketbox outfit **cannot be swapped** on the same person. Two parts:
  1. **More Rocketbox avatars (MIT), many wardrobes.** The repo (github.com/microsoft/Microsoft-Rocketbox, read 2026-12-09)
     has 115 avatars: Adults (Female_Adult_01–17, Male_Adult_01–21, Female_Party_01–02), Children, and 73 Professions
     (Business, Medical, Police, Construction, Fire, Military, Pilot, Sports, Chef, Delivery, Security, …). Add 12 ids to
     `convert_characters.py` IDS: Business_Female_01, Business_Male_02, Medical_Female_01, Medical_Male_01, Police_Female_01,
     Police_Male_01, Construction_Male_01, Chef_Female_01, Sports_Female_01, Delivery_Male_01, Female_Adult_05, Male_Adult_05
     (confirm each folder exists at fetch time). The files may be Git LFS: fetch from `media.githubusercontent.com`, not
     raw pointers, and check that the FBX header is binary FBX. Same bake, poses and manifest; licence text kept.
  2. **True outfit swap: MakeHuman CC0 people.** MakeHuman's official asset packs are CC0
     (static.makehumancommunity.org/assets/assetpacks.html, read 2026-12-09): "MakeHuman system assets", Skins 01/02,
     Shirts 01, Pants 01, Shoes 01, Suits 01, Dress 01, Skirts 01, Hats 01, Poses 01 (sitting). The CC-BY packs (Shirts 02,
     Pants 02, Shoes 02/03, Dress 02/03, …) are **not used**. People are built in Blender with **MPFB 2** (the MakeHuman
     Blender extension; GPL code, used only as an offline pipeline tool like Blender itself, never linked into or shipped with
     the app). New `tools_scripts/make_people.py` (Blender, offline, `--disable-autoexec`, MPFB enabled from a local path):
     2 persons (adult female, adult male, MPFB defaults) × outfits {casual: t-shirt + jeans + shoes; formal: suit; work:
     long-sleeve shirt + trousers; dress: female only}. It picks the garment files from the CC0 packs, deletes body faces
     under the clothes (MPFB's delete groups), poses standing and seated (reuse `aim()` from `convert_characters.py` with
     MPFB bone names; Poses 01 for seated if it fits), and writes one SLCH folder **per person × outfit** with
     `write_mesh`. Budget: ≤ 40k triangles, textures ≤ 2048 px. SOURCE.json lists every pack, file and sha256, plus the
     MPFB version.
- **Data model: no new scene key.** An outfit is just another character folder. The manifest gains optional `person` and
  `outfit` strings (nil → person = id, single outfit) and per-material `skin: Bool?` (nil → today's ASSUMED "name contains
  head" mask; MakeHuman bodies set `skin: true` on the body and false on garments). `CharacterAsset` gains `person`,
  `outfit`, `Material.skin`. `Mannequin.characterId` keeps naming the folder, so switching outfit = switching `characterId`
  among folders with the same `person`, and old scenes load unchanged. `characterItems` uses `mat.skin ?? mat.name.contains("head")`.
- **GPU memory:** `Renderer.textures` is never evicted ("4 characters ~350 MB"). With 18+ characters, flipping through them
  would grow without bound. After every static rebuild, keep only the textures that current draws reference (one line in
  `input`, after `staticDraws`). ponytail: reload cost on switching back; an LRU if that is noticed.
- **Background people** (several characters in one scene) are not requested and not built. If asked: `person:<id>` props.

### UI
- **Inspector, Character:** "Model" lists one row per person; a new "Outfit" picker appears only when that person has more
  than one outfit. Pose, height scale and position are kept across outfits. The licence and source line names the pack
  (MIT Rocketbox, or CC0 MakeHuman packs).
- **People, props catalog:** character rows get thumbnails (B), one per person, plus an outfit count ("4 outfits").
- **Equipment list:** "Wardrobe: <person>, <outfit>".

### Files
`tools_scripts/convert_characters.py` (IDS), new `tools_scripts/make_people.py`, `data/DOWNLOADS.md`, `SetLightCore/Characters.swift`,
`Geometry/SceneMeshes.swift` (skin flag), `SetLightRender/Renderer.swift` (texture pruning), `SetLightApp/Views/{InspectorView,SceneListView}.swift`,
`Tests/SetLightCoreTests/CoreTests.swift` (character cases), `README.md`.

### Acceptance
1. Two temp manifests with the same `person` group into one model with 2 outfits; an old manifest without `person` is its
   own person; `skin` nil keeps the head mask.
2. A scene saved with an outfit folder id round-trips `==`; switching outfit keeps position, yaw, pose, height scale; the
   face points of a person's outfits agree within 5 mm (manifests).
3. Every new folder: licence MIT (Rocketbox) or CC0 (MakeHuman), SOURCE.json checksums match, ≤ 40k triangles.
4. Texture pruning: cycling through 12 characters leaves the texture cache ≤ the size for one character plus the props in
   the scene.
5. Grey card, shadow and skin tests unchanged; the lead checks one render per new person for faceted shadows or z-fighting
   cloth.

**Performance:** switching outfit < 300 ms release (mesh parse + texture upload, once); dragging a light with a MakeHuman
character and 4 shadowed lights ≤ 33 ms.

---

## E. Haze (volumetric light)

### Decisions
- **Model:** homogeneous haze inside the set, **single scattering**, Henyey–Greenstein phase with g = 0.6 (ASSUMED: forward
  scattering of sub-micron haze droplets; no measured hazer data), albedo 1 (ASSUMED non-absorbing), so σ_s = σ_t = σ.
  Density is set as **visibility** V (Koschmieder, 2% contrast threshold): `σ = 3.912 / V`. Presets: Light 60 m, Medium
  25 m, Heavy 10 m, Fog 4 m, all ASSUMED (hazer output in m³/min does not give a density). Haze is local to the set: rays are
  marched at most 60 m (the shadow-map far plane), and the sun is not attenuated before it reaches the set (ASSUMED).
- `SceneDocument.haze: Haze?` with `visibilityM: Double` (clamp 1...10,000). nil = no haze: no extra pass, and every Phase 3
  scene renders bit-identically.
- **Light reaching surfaces** is attenuated by `exp(−σ·d)` for point and panel lights (d = light to point) and window panels
  (d from the window). It is applied in `lightSurface` and its CPU twin `Photometry.illuminance`, so the light meter, the
  light schedule and the T-stop readout include it. Radiosity bounce is not attenuated (ASSUMED small). `exp(−0·d) = 1`
  exactly, so σ = 0 is bit-identical.
- **Fog pass** (monitor and stills; the third eye stays clear, with a hint "Haze shows in the monitor and stills"): a
  full-screen fragment pass after the scene pass, reading `t.resolve` (rgb = luminance cd/m², a = view depth in metres)
  and writing a second `rgba16Float` target that post then reads. Per pixel:
  - Ray direction from the inverse view-projection; **ray length = alpha depth / dot(dir, camera forward)** (alpha is view
    z, not ray length); march `L = min(length, 60 m)`.
  - 24 uniform steps with per-pixel interleaved-gradient jitter. At each step, sum over lights: `σ · p_HG(cos θ) ·
    I(ω)/d² · V · exp(−σ·d_light)`, then `T *= exp(−σ·Δs)`. I(ω) comes from the same profile code as `lightSurface`
    (factor it out as `intensityToward`); a panel is treated as a point at its centre for haze (ASSUMED; error small beyond
    2× panel size). V = **one** hardware-PCF `sample_compare` tap of the light's shadow map (not PCSS), times `netFactor`,
    times `sunGate` for the sun.
  - Ambient in-scatter (bounce and sky lift the haze in shadow), isotropic and ASSUMED: rooms `σ·M̄/π` (M̄ = mean patch
    exitance from `bounce.M`); outdoors `σ·(L_sky + L_ground)/2` with `L_sky = skyLux/π` and `L_ground = floorAlbedo·(sunLux·sin h + skyLux)/π`.
  - Output `c·T + scattered`, alpha (depth) unchanged, so depth of field still works.
- `Frame` gains `float4 haze` (σ, g, ambient cd/m² per metre, steps) on both sides.
- **Accuracy statement** (inspector help and README): within the ±1 stop target for optical depth σ·d ≤ 1 (paths up to V/4).
  Heavier haze has strong multiple scattering, which single scattering underestimates: label "appearance only, ASSUMED".

### UI
- **Inspector, Room, new section "Atmosphere":** Haze toggle; preset menu (Light, Medium, Heavy, Fog); "Visibility" scrub
  field in m (1...500, step 1); read-outs "σ 0.156 /m · light at 3 m: −0.68 stop" (ASSUMED badge, help text with the model).
- Floor plan title line: "Haze: visibility 25 m (ASSUMED density), light attenuation included". Equipment list: hazer line (A).

### Files
New `SetLightCore/Haze.swift` (struct, σ, transmittance, ambient term), `SetLightCore/{Types,SceneFile,Photometry,FloorPlan}.swift`,
`SetLightRender/{Shaders,Renderer,PostProcess}.swift`, `SetLightApp/Views/{InspectorView,ThirdEyeView}.swift`,
`Tests/SetLightCoreTests/HazeTests.swift`, `Tests/SetLightRenderTests/RenderTests.swift`.

### Acceptance
1. CPU: `Haze(visibilityM: 25).sigma` = 0.15648 ±1e-5. Illuminance from a 10,000 cd spot at 4 m on axis = 625·e^(−0.6259) lx ±0.1%.
2. Transmittance: an 18% card 5 m from the camera, lit by 1000 lx with the light's attenuation removed (light at the card),
   V = 10 m, no lights in the path: centre pixel = 0.18·e^(−1.956) + in-scatter ±3% (in-scatter from the ambient term only,
   computed in the test).
3. In-scatter: an isotropic test light (g forced to 0 through an internal hook) at h = 2 m from a camera ray, σ = 0.01,
   no shadow: the pixel's scattered luminance = σ·I/(4h) ±10%. With g = 0.6, the GPU equals a CPU Simpson integral of the
   same line ±10%.
4. Shaft: bedroom with the sun through the window and V = 25 m: a pixel whose ray crosses the sun shaft is ≥ 1.5× a
   neighbouring pixel whose ray does not.
5. `haze` nil: the default and dining-living renders are bit-identical to Phase 3.
6. Performance: dining-living, V = 25 m, 4 shadowed lights + sun: the fog pass ≤ 4 ms GPU at 1920×1080 (GPU timestamps,
   with versus without), and dragging a light ≤ 33 ms wall.

---

## F. Realistic still: progressive path tracer

### Options considered

| Option | What it adds | What it cannot do | Cost |
|---|---|---|---|
| Raster "high quality": 2× supersample, 64-tap PCSS, finer radiosity patches | cleaner edges and shadows | no colour bleeding, no glossy interreflection, boards and windows stay estimates, 8 shadowed lights max | small |
| Raster + screen-space AO/GI | darker contacts | view-dependent hacks, not physically based, works against the ±1 stop goal | medium |
| Light-map baking | static GI | UV unwrap of every prop and scan, slow, still raster lights | large |
| **Progressive path tracer, Metal ray tracing** | physically based area-light shadows, multi-bounce GI with colour, glossy skin, boards and diffusion frames as real surfaces, no light limit, windows by geometry; also an **independent check of the raster numbers** | not interactive; noise until converged | ~900 lines, own files |

**Decision: path tracer.** Only it gives "truly realistic" without stacking hacks, and it doubles as the reference that the
±1 stop accuracy claim has lacked. M1 supports Metal ray tracing (`device.supportsRaytracing`, compute only, intersection in
software); the option is hidden where unsupported. No denoiser in this phase: it accumulates until a noise target or a
sample cap. (MPSSVGFDenoiser, an Apple framework, is the upgrade if residual noise is visible at the cap.)

### Decisions
- **Files:** new `SetLightRender/PathTracer.swift` (acceleration structures, resources, dispatch, accumulation) and
  `SetLightRender/PathShaders.swift` (MSL, `#include <metal_raytracing>`). To share structs without copies, split
  `Shaders.source` into `Shaders.common` (Light, Net, Aperture, `ggx`, `netFactor`, `sunGate`) + the rest; `Shaders.source =
  common + rest` stays the same string, so the raster library is unchanged; `PathShaders.source = Shaders.common + pt`.
- **API** (`@MainActor`):
  ```swift
  public final class PathTracer {
      public static func isSupported(_ d: MTLDevice) -> Bool
      public init(device: MTLDevice) throws
      public func start(_ s: SceneDocument, _ c: Catalog, width: Int, height: Int) throws  // builds, resets
      public func step() throws -> (samples: Int, noise: Double)   // one sample per pixel; ≤ 50 ms GPU per call (tile if not)
      public func image() throws -> CGImage                       // through PostProcess (tone map, vignette)
      func linear() throws -> [SIMD4<Float>]                      // tests
  }
  ```
- **Scene:** `SceneMeshes.build(s, c)` items with `.monitor` in `views`, no lines, no gizmos. Each item becomes a primitive
  acceleration structure; one instance acceleration structure with the items' transforms. Per instance, a GPU table (Metal
  3 `gpuAddress` / `gpuResourceID`, all resources made resident with `useResource`): positions, normals, uvs, indices,
  albedo colour, albedo texture id, material kind, surface (roughness, F0), grip effect.
- **Lights:** exactly `Photometry.renderLights(s, c)`, so the DATASHEET/ASSUMED basis and colour (gels, HSI, tint) are
  unchanged. Next-event estimation to every light per bounce: spot = disc of radius 0.05 m facing the axis (the raster's
  ASSUMED 0.10 m opening) with the Gaussian or cos^n profile; panel = uniform point on the rectangle, `I0·cos^n/area`;
  sun = cone of 0.265° radius. Grip emitters from the raster are **not** used: boards and frames are physical surfaces.
- **Materials:** Lambert × albedo (texture × colour × vertex colour), plus GGX for `.skin` (F0 0.02) and `.gloss`, as in
  raster (skin wrap omitted: plain diffuse). Normal maps are skipped (ASSUMED minor). Opacity textures (hair cards): stochastic
  alpha, continue the ray. Board: diffuse ρ. Diffusion frame: diffuse transmitter, with probability T scatter cosine-weighted
  to the far side. Net: pass straight through with weight T. Flag: ρ 0.03. Room shells: test the aperture rectangles on hit and
  continue the ray through a window opening (same test as the raster's `discard`).
- **Emission:** camera rays see emissive surfaces (fixture faces, window panes, translights). Indirect rays count
  emission only from items whose output is not already a RenderLight. New `DrawItem.lightId: UUID?`, set in `SceneMeshes`
  on fixture faces, window panes and translights with "Lights the set", so nothing is counted twice.
- **Sky and background:** misses return the HDRI (same rotation and scale as raster), the uniform outdoor sky, or black
  indoors.
- **Integrator:** up to 5 bounces, Russian roulette after 3. Firefly clamp on indirect paths at 20× the luminance that maps to
  middle grey at the current exposure (biased, ASSUMED; the slate says "clamped"). Thin-lens camera with f-stop, focus,
  blade polygon and anamorphic squeeze, so post depth of field is off (`cocInfinityPx = 0`). Accumulate cd/m² in
  `rgba32Float`; alpha = first-hit view depth.
- **Haze:** if `haze` is set, the finished image runs through section E's fog pass (raster shadow maps rendered once for
  it). The fog stays single scattering; the surfaces are path traced.
- **Noise estimate:** relative standard error of the mean luminance over a 16×9 tile grid (95th percentile tile). Stop at
  ≤ 2% (about 0.03 stop) or at the sample cap.

### UI
- **File > Export Still…** first shows a small sheet: Quality "Preview (raster)" | "Realistic (path traced)" (hidden when
  unsupported) and Samples cap 64 / 256 (default) / 1024 (`@AppStorage`). Realistic opens a progress sheet: live preview
  updated every 0.5 s, "128 / 256 samples · noise 3.1% · 0:42", Stop and Save, Cancel. The save panel follows.
- The slate gains "Path traced, N samples, firefly clamp" (JSON `"render":"pathTraced","samples":N`).
- Headless: `--still out.png --realistic 256`.

### Acceptance
1. Grey card (1000 lx, T8, 1/50 s, ISO 800), 256 spp: centre 0.18 within ±1/3 stop; at twice the distance −2.0 ±0.15 stops.
2. Furnace: closed 4×4×3 m room, all surfaces ρ = 0.5, one isotropic 1000 cd point light at the centre: mean wall
   illuminance = Φ/(A(1−ρ)) ±5% (Φ = 4π·1000 lm, A = room surface area). The raster radiosity on the same room is within ±25%
   of the path tracer, and the test prints both.
3. Cross-check: default scene, the face region's mean luminance, path traced versus raster: |log2 ratio| ≤ 1 (the accuracy
   target). The value is printed and recorded in the README.
4. Bedroom sun through the window: lit floor pixel > 20× the unlit one (holes from geometry). Net T 0.5 in front of a card:
   0.5 ±5%. A board ρ 0.8: card on the board axis within ±20% of the raster's board estimate (printed).
5. `supportsRaytracing` false (test hook): the option is hidden and `--realistic` exits with a clear message, code 2.
6. Performance (reported; fails only beyond the limits): furnished dining-living 1920×1080, ms per sample and seconds to
   256 spp (target ≤ 120 s, fail > 300 s on the M1 Pro); no `step()` command buffer over 50 ms of GPU (the UI stays at 33 ms).

---

## G. Asset licences: what is free and what is not (checked 2026-12-09)

| Need | Source | Licence | Verdict |
|---|---|---|---|
| Furniture, appliances, practicals, street and workshop props | Poly Haven (api.polyhaven.com; 522 models, categories read) | CC0 | **Yes**, realistic. Used in C |
| Vehicles, realistic | Poly Haven | CC0 | **Only `covered_car`** (no vehicle category; plus 4 ships) |
| Vehicles, stylised | Kenney Car Kit (kenney.nl/assets/car-kit) | CC0 | **Yes**, low-poly; scaled to ASSUMED class lengths |
| Vehicles, stylised | Quaternius LowPoly Cars (opengameart.org/content/lowpoly-cars) | CC0 | Yes, but redundant with Kenney; not used (one SUV is Patreon-only) |
| Motorbikes, scooters, buses (realistic) | none found at an official free CC0/MIT source | — | **Not obtainable free**; `box:scooter` stand-in |
| Characters, realistic | Microsoft Rocketbox (115 avatars) | MIT | **Yes**; clothing baked in, **no outfit swap** |
| Swappable clothing on one body | MakeHuman official packs (Shirts 01, Pants 01, Shoes 01, Suits 01, Dress 01, Skirts 01, Skins 01/02, system assets) | CC0 | **Yes**, separate garments; built with MPFB 2 (GPL tool, not shipped). Less photoreal than Rocketbox |
| More clothing variety | MakeHuman packs 02/03, Sketchfab, Mixamo, Ready Player Me, Quaternius fantasy outfits | CC-BY / proprietary / stylised fantasy | **Not used**: not CC0/MIT, needs an account, or does not fit a realistic set |
| Hospital bed and medical equipment | none found CC0 | — | Not obtainable free; no hospital preset |

Sketchfab has some CC0 models, but downloads need an account token and per-model licence checks, so it is outside the
approved scripted sources. Licences can change: each fetch script re-reads the source's licence and terms page first, as
the Poly Haven script does.

---

## H. Order of work

| Phase | Section | Depends on | Why this order |
|---|---|---|---|
| P4-1 | A power and equipment | — | Core and UI only, no shaders or data; quick win |
| P4-2 | B grip supports, gear, thumbnails | — | adds `gear:` and the generic thumbnail that C and D reuse |
| P4-3 | C sets and props | B for thumbnails (rows fall back to icons without it) | mostly data and scripts |
| P4-4 | D characters and outfits | B for thumbnails | 4a Rocketbox (small) ships first; 4b MakeHuman ships separately (riskiest pipeline) |
| P4-5 | E haze | — | changes `Frame`; lands before F so F can composite it |
| P4-6 | F path tracer | E optional (haze skipped without it) | largest; own files |

Gate for each phase, besides its own acceptance list: zero-warning build, all tests green, the phase's performance case
≤ 33 ms while dragging, old scenes load and re-encode `==`, honest labels in the inspector and plan, README (Indonesian, in
its style) updated: shortcuts (⇧⌘L, Page Up/Down for props), import and export list, Keterbatasan.

Not in Phase 4: lights that practicals emit, several characters in one scene, curved track, cable lengths and distro
placement, three-phase power, multiple scattering in haze, a denoiser, IES per-angle beams, glass.

## Open risks
- **MakeHuman via MPFB 2 headless** is the least proven step (extension install offline, bone names for posing, delete groups
  on export). If it fails, ship 4a only and report; do not substitute CC-BY packs.
- **Kenney proportions** are toy-like: uniform scaling to a class length leaves width and height off. The bake reports it;
  the vehicles are for blocking, not hero shots.
- **`watts` semantics** differ by brand (rated or maximum draw). Amps can read low for fixtures whose draw exceeds the class
  rating; the hover text says so. PF 0.9 and the 80% rule are ASSUMED; PUIL 2011 was not checked.
- **Haze cost** with many lights: 24 steps × every light. If the 4 ms budget fails, drop to 16 steps while moving (reduced
  frames already render at 75%).
- **Path tracer on M1** is software ray tracing: the 120 s target for 256 spp is an estimate, not a measurement. Resident-set
  size with many textures (all props + character) may approach 1 GB.
- **Rocketbox via Git LFS:** raw URLs may return pointers; total download about 300 MB.
- Poly Haven API dimensions are sometimes wrong (`classic_laptop`, `WoodenChair_01`): the bake check catches them and they
  are reported, never rescaled silently.
