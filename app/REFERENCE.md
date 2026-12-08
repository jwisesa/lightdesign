# Functional reference: KaveLight vs Set Light (native)

Accessed 2026-12-08. Public pages and demo media only; the app was not installed or run.
Tags: [T] site or article text, [V] seen in demo footage or screenshots (a few sampled frames, not every second),
[?] inferred. Use this for function only. Do not copy their wording, branding or visual design.

Sources: kavelight.com (home, /faq, /ai, /pricing, /accessibility);
digitalproduction.com/2026/11/03/kavelight-build-sets-keep-your-fingers/.

## 1. Observed features

**Platform** [T] Mac, Apple silicon, macOS 15+. Paid with trial; offline up to 14 days. Trial length and prices
differ between the site and the article, so none are recorded here.

**Workflow** [T] Build the space, light it, frame the shot. Or give an AI a reference frame, floor plan or scout photos.

**Window** [V]
- Full-window 3D viewport with floating panels: scene list (left), inspector (right), movable Camera Monitor.
- Top bar: select/move/rotate/scale, Snap, Atmosphere, view mode (3D, Overhead, Frames), Add Light / Prop / Asset /
  Model / Camera. Labels vary between recordings (older ones say Build / Monitor / Frames).
- Status area: grid scale, fps, m/ft, See-Through toggle, +/-, dismissible shortcut hints that change with selection.

**Scene list** [V] Search; groups Sets, Environment, Lights, Props, Models (figures), Cameras; add button per group;
eye (visibility) per row; nested children (a lamp prop with its light).

**Build** [V]/[T]
- Floor first, then walls added from edge handles; ceiling, window, curtains, translight backdrop [V].
- Position, rotation, scale, dimensions as numeric fields; searchable material swatches, incl. 18% grey [V].
- Furniture/prop catalogue with search, categories, thumbnails [T].
- Import USDZ, FBX, OBJ, glTF, Collada by drag and drop; Polycam/RoomPlan floor-plan scans become editable
  walls, doors and windows; a raw scan arrives as one mesh [T].

**Light** [V]/[T]
- Large real-fixture menu grouped by type (tungsten, HMI, LED panel...) plus a generic/custom fixture [V].
- Inspector: position; tilt/pan/roll; fixture; CCT (locked when the fixture is fixed, gel instead); output;
  spot/flood spread; barn doors; readout of beam width, lux at throw and lux on subject [V].
- 4x4 bounce board, large diffusion frame (named gel) [V]. Sun and sky; sun path over a shoot window [V]/[T].
- Haze with visible beams [T]. Practical lamps that carry lights [V].

**Camera** [V]/[T]
- Searchable body picker with sensor size, resolution, format count and an "approx." badge [V].
- Buttons: look through, frame subject. Lens presets plus numeric focal length, angle of view readout [V].
- Auto or manual exposure with EV; chips for aperture, shutter, ISO, ND; white balance [V].
- Autofocus tracking a figure; DOF range and hyperfocal readout [V].
- Monitor: progressive path trace with sample count, LUT button, still-capture button [V].
- False colour and waveform [T]. Several cameras [?] (an Add Camera button exists).

**Cast** [V]/[T] Named performers, wardrobe pickers, thumbnail pose library, save/mirror/reset pose, eye line.

**Overhead** [V] 2D plot on white: wall dimensions, fixture symbols with names and head height, subject, camera,
diffusion and bounce with labels, aim lines. Selected light gets a ring plus editable pan, tilt, height tags.

**Outputs** [T] Overhead plan for the crew, camera frames, shot list, community project sharing.
**Input** Game controller: truck, dolly, boom, pan, tilt, light output/warmth, next/previous item, undo [V].
**AI connector (MCP)** [T] Read scene, view camera, meter a face, place/aim/dim fixtures, frame, build rooms.
One undo step per change; delete and save need approval.

**Viewport input** (from the in-app hint bar) [V] Orbit: drag, middle drag, two-finger. Pan: right drag, Space,
modified two-finger. Zoom: scroll, pinch. F frames selection, a modified F frames all. Arrows pan/tilt a selected
light; modified arrows raise the stem or truck it (modifier glyphs not legible enough to confirm).

**Not observed:** Frames mode and shot-list layout; export formats (PDF/PNG/other) and options; file format;
snap increments; duplicate, copy/paste, multi-select, grouping, locking; top/front/side orthographic views
(only the overhead plot); menu bar; preferences; waveform UI; path-tracer settings; full shortcut list.
No public docs, manual, changelog or tutorial page was found. The one YouTube result had no readable description.

## 2. Gap table (ours = app/Sources today)

| Area | Reference | Set Light native | Gap / priority |
|---|---|---|---|
| Transform gizmos | move/rotate/scale tools | floor drag, shift-drag height, arrows | P0 |
| Picking | any object | lights and camera only, by 18 pt distance | P0 |
| Frame selected / all | F, modified F | none; F is false colour | P0 |
| Trackpad/mouse nav | orbit, pan, zoom by many inputs | drag orbit, option-drag pan, scroll/pinch zoom | P0 |
| Duplicate | not observed | none | P0 |
| Outliner | search, eyes, groups | fixed list, delete only | P0 |
| Undo/redo | yes | yes | keep one step per gesture |
| Snap | toggle | none | P1 |
| Overhead / ortho views | overhead plot, editable | orbit only (elevation max 89) | P1 views, P1 plan export |
| Still / plan export | frames, plots, shot list | CLI `--render` PNG only | P1 |
| Waveform | yes | false colour only | P1 |
| ND, white balance | yes | none | P1 |
| Units | m and ft | m | P2 |
| Bounce board, diffusion, flags, barn doors | yes | room bounce only | P2 |
| Set building | walls, openings, materials | one box room, 3 reflectances | P2 |
| Props, model/scan import | yes | none | P2 |
| Cast | many, wardrobe, poses | mannequin/characters, standing or seated, one | P2 |
| Multiple cameras / shots | likely / Frames | one camera | P2 |
| Sun and sky, haze | yes | none | P3 |
| Monitor renderer | path traced | raster + radiosity | P3 |
| Controller, AI connector, LUT | yes | none | P3 |
| Photometry provenance | "approx." badge on cameras | DATASHEET/ASSUMED/MISSING + source | ours is stronger; keep |

## 3. 3D-app interaction spec

Conventions below come from general knowledge of Blender, Unreal and Cinema 4D (not re-checked online).
W/E/R tools follow Unreal/Maya; Blender users also expect G/R/S, which is left out to keep one scheme.
All unmodified keys are ignored while a text field or sheet has focus (`handleKey` already does this).

### P0
1. **Selection.** Click picks the nearest hit mesh or icon for camera, lights, character; click empty space or Esc
   clears. A drag over 3 pt is never a click. Outliner, viewport and inspector share one selection.
   - Check: click the character's torso selects Character; click floor clears; orbiting does not change selection.
2. **Tools.** Q select, W move, E rotate, R scale; toolbar segment shows the active one.
   Move: X/Y/Z arrows plus floor-plane square, constant screen size. Rotate: lights and camera pan/tilt (camera
   also roll), character yaw. Scale: character height and room dimensions only; disabled for lights and camera
   (real fixtures do not scale). Esc during a drag restores the start value.
   - Check: dragging X leaves Y and Z unchanged to 1e-9; one drag = one undo step; Esc leaves no undo entry.
3. **Navigation.** Orbit: drag empty space, middle drag, option-left drag. Pan: right drag, shift-middle drag,
   shift two-finger scroll, Space-drag. Zoom: pinch, mouse wheel, toward the cursor. Trackpad two-finger scroll
   orbits (tell it from a wheel by `hasPreciseScrollingDeltas`; a Magic Mouse reports precise too).
   This replaces today's option-drag pan and scroll-to-zoom; update the on-screen hint.
   - Check: each row works with a trackpad and a 3-button mouse; right click without a drag still opens a menu.
4. **Frame.** F frames the selection, shift-F (and Home) frames all. Move false colour to a new key (proposal:
   X) and update menu, tooltip and PLAN.md.
   - Check: after F the selection's centre projects to the view centre within 2 pt and its bounds fit.
5. **Duplicate / delete.** Cmd-D copies the selected light (new UUID, numbered name, 0.3 m offset) and selects it.
   Option-drag on the move gizmo duplicates. Delete key removes. Camera/character/room cannot be duplicated yet.
   - Check: copy equals source except id, name, position; one Cmd-Z removes it.
6. **Outliner.** Rows for camera, character, room, each light: rename in place, eye toggle (hidden light emits
   nothing), context menu Duplicate/Delete/Frame. New scene keys are Optional so old files load.
   - Check: hide then show restores the same render; a v1 file without the keys decodes.
7. **Undo.** Every edit above, including rename and visibility, is undoable; navigation never is.
   - Check: orbit then Cmd-Z reverts the last edit and keeps the view.

### P1
8. **Views.** Number keys, only while the third eye has focus
   (Cmd-1/2 stay as view focus): `1` front, `3` side, `7` top, `5` perspective/ortho toggle (Blender numpad
   meaning, mirrored on the number row), plus a visible segmented control. Top is true orthographic straight down.
   - Check: in top view two points at different heights with equal X/Z project to the same pixel.
9. **Snapping.** Toolbar toggle (shift-Tab); move 0.10 m, rotate 15 deg, scale 0.05; holding Cmd inverts it.
   - Check: with snap on, resulting values are exact multiples; off, they are continuous.
10. **Overhead plan export.** Top ortho drawn as vectors to PDF/PNG: room dimensions, labelled lights with head
    height and aim line, camera with field of view, scale bar. Include each fixture's photometry status.
    - Check: a 6 m wall measures 6 m against the scale bar; every light name appears once.
11. **Stills and readouts.** Export monitor PNG from the app; look-through button; aim/focus buttons already exist.
    - Check: exported PNG matches `--render` for the same scene and size.

### P2
12. Multi-select (shift/Cmd-click), group move, copy/paste, lock, local/world gizmo space, m/ft display.
    - Check: group move keeps relative offsets; unit switch changes no stored value.
13. Saved cameras/shots, props and model import, bounce/diffusion/flag objects, each using the same gizmos and
    outliner rows.
    - Check: a new object type needs no new interaction code beyond its transform limits.

### Not recommended now
Controller input, AI connector, community sharing, free scaling of fixtures.
