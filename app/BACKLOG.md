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

Camera colour pipeline (done, see README "Warna kamera"):
- [done] Log curves and gamuts per camera, Log / Rec.709 / LUT views on monitor and Export Still, .cube 1D/3D, simple ISO-dependent noise.
- [open] Canon Log 2, S-Log2, D-Log M, Z-Log2: no public formula in the source, views disabled.
- [open] Check native ISO lists (Alexa 35, Venice, FX3 are user-stated; venice2-6k in data/cameras.json lists 500/2500, probably a Venice 1 value) and noise constants against measurements.
- [open] ACES 2.0 Output Transform (not ported), 10-bit quantisation, UI only checked through headless renders.

- [done] Lens character: blade-count bokeh (straight/rounded, oval front/rear/hybrid), cat-eye, cos^4 plus optical
  vignette, flare (veil, ghosts, anamorphic streaks), per-lens data in `data/lens_character.json` with evidence tags.
- Lens character, not done: measured MTF/shading maps, per-lens ghost positions from a ray trace, real distortion
  numbers (k1 = 0 everywhere), more measured blade counts (most are DESCRIBED or ASSUMED), edge profile (onion rings)
  for aspherical lenses, flare beyond 6 sources, bokeh vertices are softened by the half-res highlight gather.

- Colour page, second part: [done] per-vector hue/sat/lum, master saturation, lift/gamma/gain, display primaries (sRGB / Display P3 / Rec.2020).
  [open] check the BT.2020 transfer function for display use (BT.1886 viewers), wide-gamut content beyond Rec.709 (tone map still clips), UI only checked through headless renders.

- [done] Ketahanan file scene: `SceneFile.clamp` kini juga menjepit kamera (fokus, T-stop, fps, ISO, shutter, yaw/pitch/roll, posisi), karakter, orbit, albedo ruang, posisi/yaw/tilt lampu dan grip; angka tak hingga kembali ke bawaan. Batas = batas kewarasan (ASSUMED). Tes: `SceneRobustnessTests`.
- [done] DOF: batas near/far `Optics.dof` dicek konsisten dengan lingkaran blur `cocPixels` (tes `dofLimitsMatchBlurCircle`); input tak valid (f-stop/CoC/fokus <= 0) tidak lagi menghasilkan NaN atau tak hingga, mengembalikan jarak fokus.
- [open] Gamut lebar sungguhan (konten di luar Rec.709): ditunda. Renderer bekerja di primer Rec.709 dan data warna lampu/gel (HSI, gel) semuanya dalam Rec.709, jadi P3/Rec.2020 hanya mengubah nilai kode, bukan menambah warna. Perlu ruang kerja lebar dan data chromaticity LED/gel yang terbit; tidak ada angka yang dikarang.

- [done] Impor model diperkuat: accessor sparse, triangle strip/fan, quaternion tidak unit, `KHR_materials_pbrSpecularGlossiness`, region buffer dicek tanpa overflow, chunk GLB tidak disalin (hemat memori), skala impor bisa ditimpa (`importModel(scale:)`). Tes: `ModelImportTests` (sparse, strip/fan, hierarki, multi-mesh, file bermusuhan).
- [done] 8 model CC0 Poly Haven di `data/models/` dan katalog prop (pintu, jendela rolling, meja, lemari, lampu kerja, bangku, kotak perkakas).
- [done] glTF: KHR_mesh_quantization, KHR_texture_transform, alpha MASK/BLEND, normal map, emissive (+strength). Tes: `ModelImportGLTFTests` (fixture sintetis), render `GLTFMaterialRenderTests` (alpha mask dan normal map; set `GLTF2_OUT` untuk lokasi PNG). Belum: roughness/metallic/occlusion, transmission, tekstur emisif, tekstur alpha/normal tanpa tekstur warna dasar.
- [open] Tidak ada mobil CC0 baru selain `covered_car`; Khronos glTF-Sample-Assets dan Kenney belum dicek lisensinya satu per satu, jadi tidak dipakai. Draco/meshopt ditolak dengan pesan jelas (belum didekode). Picker skala di dialog impor belum ada (hanya API dan gizmo). UI impor tidak dicek tangan.
- [done] guessScale: glTF/GLB dianggap meter oleh spesifikasi (`ImportedModel.unitsAreMetres`), skala 1 tanpa tebakan; tebakan cm/mm hanya untuk OBJ, PLY, USD.

- [done] Path tracer ditinjau terhadap raster (kode saja). Bug nyata: net hanya meredam dari satu sisi karena dua muka net sebidang (hit seri, muka yang menghadap pergi mengalahkan muka depan); kini dua muka berjarak 2 mm (`PathTracer.netFaces`). `run(cap:)` tidak lagi berputar tanpa akhir sebelum `start`. Tes baru: `PathTracerMathTests` (layout struct vs MSL, clamp firefly, estimasi noise, harapan kartu abu dari rumus bersama, geometri net, net dari dua sisi di GPU RT).
- [open] Selisih path tracer vs raster yang disengaja atau belum diselesaikan: normal map tidak dipakai; false colour selalu mati di still realistis; bounce di dalam ruang tidak diredam haze; sinar NaN dibuang jadi nol tetapi tetap dihitung sebagai sample (sedikit lebih gelap); T-stop dipakai sebagai f-stop untuk DOF (ASSUMED).
- [open] Checklist verifikasi pemilik di Mac dengan Metal ray tracing (Apple M1 Pro sudah cukup: tes dijalankan di sini dan lulus; Mac tanpa RT hanya perlu cek pesan penolakan). Semua perintah dari folder `app/`:
  1. `swift build -c release`
  2. Tes GPU: `swift test --filter "pathTraced|pathTracerUnsupported|iesInThePathTracer"` (jangan `swift test` penuh: menggantung di SetLightRenderTests). Harus lulus semua; `pathTracerPerformance` hanya menegakkan batas di build release.
  3. Tes tanpa GPU RT: `swift test --filter "pathTracerStructLayouts|pathTracerSunCone|fireflyClamp|greyCardExpectation|netFaces|noiseEstimate"`.
  4. Still realistis: `.build/release/SetLightApp --data ../data --write-default-scene scene.json` lalu `.build/release/SetLightApp --data ../data --render scene.json --still still.png --realistic 64` (kode keluar 0, slate "Path traced, 64 samples"); ulangi dengan `--realistic 256`.
  5. Bandingkan mata dengan raster: `--render scene.json --still raster.png` pada scene yang sama; cek wajah, bayangan lembut, board/frame, net dari kedua sisi, jendela dengan matahari.
  6. Scene dengan haze, LUT (`--lut file.cube --view-mode lut`), dan grade: pastikan hasil still realistis sama arah dengan raster.
  7. Performa dining-living 1920x1080: README mencatat 194 detik untuk 256 sample dengan noise 6,6% (target 120 detik belum tercapai); ukur ulang di mesin Anda.
  8. Mac tanpa RT: `--realistic 8` harus keluar dengan kode 2 dan pesan "this GPU does not support Metal ray tracing"; tes `realisticWithoutRayTracingExitsWithCode2` memaksanya.

- [done] Langit path tracer disamakan dengan raster: cahaya langit hanya dari setengah bola atas (sinar ke bawah tanpa lantai tidak mendapat cahaya langit). Keputusan pemilik 2026-12-10. Tes PathTracer lulus (14).

Masukan pemilik setelah pemakaian GUI pertama (2026-12-10). Masukan ini berjumlah 8.

1. [done, UI belum dicek tangan] Banyak karakter: tambah, pilih, geser, putar, duplikat, hapus, beri nama; model/tinggi/kulit/pose per karakter; tampil di denah, bayangan, oklusi, path tracer, export; fokus/metering memakai "subject" pilihan (default yang pertama). Menaruh karakter kedua tidak boleh menimpa yang pertama.
2. [done, UI belum dicek tangan] Karakter didekatkan ke kursi/bangku/sofa: tawarkan duduk (dan berdiri lagi), posisi/tinggi/arah mengikuti kursi.
3. [done, UI belum dicek tangan] Selain opsi lokasi, perlu opsi scene dan beberapa lighting setup default per scene (`data/scenes.json`)
   - [done] Ditemukan: sebagian fixture di katalog tidak mengeluarkan cahaya tanpa modifier karena baris fotometrinya berlabel "unspecified", "Fresnel ...", "Standard Diffusion" dll. (mis. Nova P300c, L5-C, SkyPanel S30-C); `Photometry.resolve` hanya memakai baris bare/reflector. Diperbaiki: tanpa baris bare/reflector dipakai baris konfigurasi bawaan (`Photometry.baseRows`), nama barisnya tampil di inspector.
4. [done sebagian] Pan karakter ("Facing") dibuat mudah ditemukan: knob PAN di mode E, [ ] 15°, keterangan di inspector. Nama kolom "Pan (hadap)" (disetujui pemilik).
5. [done, dicek lewat render headless; belum di GUI] Bokeh blurnya jelek banget. Pass DOF ditulis ulang (lapisan depan/belakang terpisah, linear HDR). Batas yang tersisa: di tepi foreground yang buram, latar di baliknya ditebak (sedikit pucat); foreground tidak menutupi sebagian disc bokeh seperti path tracer.
6. [done, UI belum dicek tangan] Foto di background perlu bisa diatur terang gelapnya. "Exposure" (stop, -8...8) per backdrop di inspector; JSON `backdrop.exposureStops`.
7. [done] Preset pose (bicara, duduk bicara, menunjuk, jalan, condong) dan "dua orang mengobrol" dengan kepala saling menoleh. Pose = mesh statis yang di-bake (`tools_scripts/add_poses.py`); toleh kepala = deformasi verteks sederhana, bukan skeleton.
8. [done, UI belum dicek tangan] Bentuk kamera representatif (`data/camera_bodies.json`), plus tripod, dolly + track, atau handheld/shoulder sesuai pilihan user. Belum: slider/jib; banyak ukuran bodi belum ditemukan (ASSUMED).

## 2026-12-11

- [done] Shot list per proyek, batch export, shot list PDF/CSV, animatic MP4, lokasi baru dari ukuran/foto, gerak karakter dengan rangka, rapikan toolbar dan animasi UI.
- [open] Belum dicek tangan di GUI: toolbar dan menu Export, toast "Saved", sheet Animatic/New Location/Export Shots, animasi (dock, depth of field, fade), section lipat, builder, seret timeline.
- [open] Animatic: raster saja, hanya shot aktif, tanpa slate dan suara.
- [open] Gerak: prosedural; karakter hasil builder lama mungkin belum punya skin.bin; belum ada tangga, putar di tempat yang rumit, atau interaksi benda.
- [open] Ruang bentuk L; foto acuan tidak disimpan di scene.
- [open] Peringatan "NSTableView reentrancy" di log, belum direproduksi.
- [open] Tes `bigScanLoadsOffTheMainThread` gagal karena ambang waktu; `IESRealFileTests` gagal di clone baru (file IES tidak boleh disebarkan).
