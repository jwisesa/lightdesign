# Backlog (user requests, not yet built)

Next, as soon as the camera/lens + 3D interaction work is committed:

- [done] Fixture shapes: each fixture's 3D model matches or closely approximates the real form factor
  (COB head with yoke and reflector, fresnel, panel with barn doors, flexible mat on frame, tube,
  PAR, bulb/practical), sized from `size_mm`, assumed sizes labelled.
- [done] Catalog list shows a thumbnail of each fixture, rendered from our own 3D model.
  Do not copy manufacturer product photos (not free-licensed). Optionally load a user-supplied
  image from `data/fixture_photos/<id>.png` when present.
- [done] Drag and drop a fixture from the catalog onto the third-eye view to place it on the set
  (keep "Add Light" and double-click as keyboard-accessible alternatives). Drag not yet checked by hand.

Then: PHASE2.md A to G.

Also requested:
- Every kind of lighting modifier (data/modifiers.json, then PHASE2.md section C).
- UI/UX exploration in design/ (distinct, on theme, no generic AI look), then apply the chosen direction.
