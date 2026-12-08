# Set Light Lite

Browser previz tool for film lighting and camera planning (a lite take on KaveLight). One self-contained `index.html`; three.js r128 loads from cdnjs. No build step.

Run it: `python3 -m http.server 8000` in this folder, open http://localhost:8000.

## Layout of index.html
- Data tables near the top of the script: `CAMS` (sensor width, dynamic range), `LENS` (focal lengths, widest T-stop, image circle), `PRE` (fixtures), `MODS` (gels, diffusion, grids), `WALLS`/`FLOORS`, `PROPS`, `LOC` (location presets), `SHOT` (shot sizes).
- `st` is the whole scene state. `snap()`/`restore()` serialize it for autosave, saved scenes, file export and undo.
- `render()` runs on `dirty`: updates lights from `st`, renders to a half-float target with a depth texture, then a full-screen shader does depth of field, filmic tone map, bloom, grain, vignette and false color. A 128x72 readback feeds the waveform and exposure readout (neutral look, no grain).
- Fixture brightness: `lux` (candela at 1 m from the manufacturer; a pair is spot/flood) or, for generic fixtures, `W*lm*be/solid angle`. IES files override peak and beam.
- Bounce boards are estimated: light reaching the board is re-emitted as a soft spot aimed at the actor.

## Conventions
- Every fixture `n` note says where the number came from. Mark assumed values as assumed; do not present guesses as measurements.
- Keep `snap()` backward compatible: scenes saved by older versions must still load (values are clamped in `restore()`).
- Camera and lens numbers are approximate and need checking against manufacturer specs.
- Optional artifact features (`claude.use('db')`, `'downloads'`, `'user'`) are guarded; the page must work with them absent (plain browser).

## Roadmap
1. ~~Stands, C-stands, grip visuals~~ (done: assumed sizes)
2. Import GLB/glTF/OBJ sets and props; real people/vehicle models
3. Kino Flo, Astera, Rotolight fixtures from datasheets
4. Per-angle IES lookup shader (asymmetric beams)
5. Per-camera color and noise behavior
6. Path-traced preview (three-gpu-pathtracer, WebGPU)
7. Move to a build (Vite + TypeScript), split data into JSON files
