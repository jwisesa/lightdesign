# Phase 1.5: room bounce (indirect light)

Problem: only direct light is rendered, so shadow sides are black. Goal: multi-bounce diffuse light from
floor, walls and ceiling. Floor, walls, ceiling and the character all receive it. The method must
conserve energy, match analytic values in tests, and keep interaction under 33 ms on an M1 Pro.

## Method choice

| Method | Verdict |
|---|---|
| Reflective shadow maps / virtual point lights | Rejected. One bounce only, so it fails the integrating-sphere check: at ρ = 0.5, one bounce gives half the true indirect. Clamping the point lights loses energy, and the result flickers while dragging. |
| Irradiance probes with Metal ray tracing | Not now. M1 has no ray-tracing hardware, so the intersector runs in compute (speed unverified). Noise makes every check statistical. Keep it for path-traced stills later. |
| Screen-space | Rejected. Walls behind the camera never bounce, it is not energy-correct, and it fails every check below. |
| **Radiosity on the parametric room** | **Chosen.** Deterministic and multi-bounce, with exact closed-form checks. The room is a box, so form factors depend only on geometry and are computed once per room change. Moving a light only changes the right-hand side (the direct light). |

## Algorithm

1. **Patches.** Split floor, the 4 walls and the ceiling (if `hasCeiling`) into square cells of side
   `h = max(0.30, sqrt(A_room / 1500))` m. The default room (126 m²) gives about 1400 patches.
   Patch i has area A_i, centre x_i, inward normal n_i and albedo ρ_i (face albedo).
   With no ceiling there are no ceiling patches, so light escapes through the opening.
2. **Form factors** (CPU, once per room change). F_ij is the fraction of light leaving patch i that reaches patch j:
   ```
   F_ij = (1/A_i) Σ_a∈i Σ_b∈j  cosθ_a · cosθ_b · ΔA_a · ΔA_b / (π · max(r_ab², ΔA_b/π))
   ```
   - Sub-points: s×s per patch, with s = 2, or s = 6 when the patches share an edge or r_ij < 1.5h.
   - Coplanar patches: F_ij = 0.
   - Reciprocity: G = (A_i F_ij + A_j F_ji)/2, then F_ij = G/A_i.
   - Closed room only: divide each row by its sum. Test 2 bounds that correction to ≤ 2%.
   - Store F as a dense N×N float matrix: 1400² × 4 B ≈ 8 MB.
3. **Direct light on patches** (GPU, whenever lights or occluders change).
   - New compute kernel `patchDirect`: calls the existing `illuminance()` function, shadow maps included,
     at 2×2 points per patch and averages them → E_d,i (RGB, lux). Direct light on the patches is then exactly
     what the shader draws, character shadows included.
   - Commit, `waitUntilCompleted`, and read the result back (shared buffer).
4. **Solve** (CPU, `vDSP_mmul` from Accelerate, a system framework). Exitance M (lm/m², RGB):
   ```
   M = ρ ⊙ (E_d + F·M)        Jacobi: M⁽ᵏ⁺¹⁾ = ρ ⊙ (E_d + F·M⁽ᵏ⁾)
   ```
   - Start each solve from the last frame's M (warm start).
   - While a light is being dragged: at most 8 iterations per frame.
   - After that: keep iterating on later frames until max|ΔM| < 1e-3·max(M), at most 100 iterations in total.
     `Bounce.converged == false` asks the view to redraw.
   - Cold solve (load, room change): run to convergence.
   - An indirect-only patch value, E_ind,i = (F·M)_i, falls out of the same product.
5. **Gather at receivers** (GPU kernel `gatherIndirect`, one thread per receiver vertex). Receivers are the
   room meshes (tessellated on the patch grid), the character and props.
   ```
   E_ind(p, n) = Σ_j M_j · A_j · max(0, n·ω) · max(0, n_j·(−ω)) / (π · r²),   ω = (x_j − p)/r
   ```
   If r² < 4·A_j, split patch j into 4×4 sub-patches inside the kernel, which removes the 1/r² spike near walls.
   Output is one float3 per vertex into a single `indirect` buffer; each draw keeps an offset into it.
   Workload: about 15k vertices × 1400 patches ≈ 21M terms, estimated 1–3 ms on the GPU (unverified).
6. **Shading.** The vertex shader passes `indirect[vid]` (buffer 5), interpolated; non-receivers get 0. The fragment becomes
   ```
   L = ρ · (E_direct + E_ind) / π
   ```
   The third eye uses the same values. Emissive and overlay items are unchanged.
7. **When work runs.**
   - Form factors: only when the room changes.
   - `patchDirect` + solve + gather: when lights, character or props change.
   - Camera moves, orbit, exposure and false color reuse the cached `indirect` buffer.
8. **Meter.** The inspector reads "bounce xx lx" at the face (CPU gather at the face point, normal toward the camera),
   next to the direct lux per light. The incident stop uses direct + bounce.

Known limits:
- Character and props do not block or reflect bounce between room surfaces. The character is about 0.7 m² against 126 m² of room.
- Stands and fixture heads receive no bounce. No glossy bounce. Albedo is grey per face; RGB albedo later is a type change only.

## Fix for the 38 ms light drag (do first)

Root cause, `Renderer.input()`:
- The mesh cache key is the whole `SceneDocument` (minus orbit and false color).
- Any light edit therefore re-runs `SceneMeshes.build` for every item and `upload`s every buffer with `makeBuffer`.
- The perf test's own comment confirms it: "geometry is rebuilt every frame".

Fix:
1. Split the cache:
   - `staticDraws`, keyed by (room, character, camera, `fixtures`);
   - `lightDraws[id]`, keyed by that `LightInstance` value.
   `Photometry.renderLights` is cheap and runs every frame. Only the dragged light's stand, head and cone are rebuilt.
   This needs `SceneMeshes` to expose `build(static:)` and `build(light:)`, keeping `build` as their concatenation.
2. Measure in release as well (`swift test -c release`). Debug Swift array code is several times slower (unverified factor).
3. Turn the perf test's `print` into `#expect(moving <= 33)`.

Estimated drag budget after the fix (all unverified, to be measured):
mesh rebuild for one light (< 1 ms) + shadow passes + `patchDirect` and its wait (~3 ms) + 8 Jacobi iterations (~1 ms each at N = 1400)
+ gather (~2 ms) + main pass and post (current GPU time) ≤ 33 ms.

## Files

| File | Change |
|---|---|
| `Sources/SetLightCore/Radiosity.swift` (new) | `patches(room:)`, `patchSize(room:)`, `formFactors(_:)`, `solve(F:rho:Ed:warm:maxIter:)`, CPU `gather(p:n:patches:M:)` as the test reference |
| `Sources/SetLightCore/Types.swift` | `DrawItem.receivesBounce: Bool`; `SceneDocument.bounce: Bool?` (nil = on, so old files still load) |
| `Sources/SetLightCore/Geometry/SceneMeshes.swift` | Room faces tessellated on the patch grid; `build(static:)` / `build(light:)` split; receiver flags |
| `Sources/SetLightRender/Bounce.swift` (new) | Owns patch buffers, F, M, both kernels, dirty and convergence state |
| `Sources/SetLightRender/Shaders.swift` | Kernels `patchDirect` and `gatherIndirect`; `indirect` at buffer(5); fragment adds `E_ind` |
| `Sources/SetLightRender/Renderer.swift` | Split cache; run `Bounce` between the shadow and main passes; bind offsets |
| `Sources/SetLightApp/Views/MetalView.swift`, `InspectorView.swift`, `AppModel.swift` | Redraw while not converged; a "Bounce" toggle; bounce lux readout |
| `Tests/SetLightCoreTests/RadiosityTests.swift` (new), `Tests/SetLightRenderTests/RenderTests.swift` | Checks below |

## Acceptance tests

CPU tests (`swift test --filter RadiosityTests`, no Metal needed):
1. **Form factors.** Two parallel coaxial 1×1 m squares 1 m apart: F = 0.1998 ±1.5%.
   Two perpendicular 1×1 m squares sharing an edge: F = 0.2000 ±3%.
2. **Closed 6×5×3 m room.** Every row sum Σ_j F_ij = 1 ±0.02 before normalisation.
   After symmetrisation, |A_i F_ij − A_j F_ji| ≤ 1e-6.
3. **Integrating sphere.** Closed room, all ρ = 0.5, E_d = 100 lx on every patch:
   - every M_i = ρE/(1−ρ) = 100 lx ±1%;
   - E_ind at the room centre = 100 lx ±2% for each of ±x, ±y, ±z;
   - with ρ = 0.8, every M_i = 400 lx ±1%.
4. **Energy.** Closed room, ρ = 0.5, E_d = 1000 lx on a 2×2 m floor area only, so Φ_d = 4000 lm.
   Total indirect flux Σ A_i E_ind,i = ρΦ_d/(1−ρ) = 4000 lm ±1%.
5. **Open room.** Same as test 4 with no ceiling: total indirect flux is strictly < 4000 lm.
   With every ρ = 0, M ≡ 0.
6. **Point gather.** Floor patches M = 100 lx, all other patches 0. Receiver at (0, 1, 0) with normal −y in the 6×5 room:
   E = 90.0 lx ±1%. Expected value: point-to-rectangle form factor, 4 corners with A = 3, B = 2.5:
   ```
   F = 4·(1/2π)[A/√(1+A²)·atan(B/√(1+A²)) + B/√(1+B²)·atan(A/√(1+B²))] = 0.9001
   ```
7. **Warm start.** Change E_d by 1%; 8 iterations from the previous M bring max|ΔM| below 1e-3·max(M).
8. **Speed (release).** Form factors for the default room < 200 ms; one Jacobi iteration < 2 ms.

GPU tests (`swift test --filter SetLightRenderTests`, each also writes a PNG to `renders/`):
9. **Direct energy.** Spot with I0 = 10000 cd and β = 40°, 2 m above the floor in the closed room, pointing down.
   Σ A_i E_d,i = Φ = 2π·I0·∫₀^60° exp(−ln2·(θ/20°)²)·sinθ dθ ±3%. The cut-off is 60° (shader: 1.5 × the full beam angle).
   The test computes Φ by Simpson quadrature with 2000 steps.
10. **Grey card.**
    - All albedos 0: the existing check is unchanged (0.18 ±1/3 stop).
    - Walls 0.6 in a closed room: the card reads 0.18·(1000 + E_ind)/1000 ±5%, with E_ind from the CPU `gather` at the card.
11. **Shadow side.** Default scene, key light on the character's front.
    - Bounce off: the back pixel is 0.
    - Bounce on: the back pixel is > 0 and matches the CPU `gather` for that vertex ±5%.
    - The PNGs `renders/bounce_off.png` and `renders/bounce_on.png` are compared visually by the lead.
12. **Interaction (release).** Over a 30-frame light drag, monitor and third eye each stay ≤ 33 ms wall per frame.
    Bounce converges within 10 frames after the drag stops.
