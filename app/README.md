# Set Light (native)

Aplikasi macOS (Swift + Metal) untuk merencanakan pencahayaan dan kamera. Butuh macOS 15 atau lebih baru dan toolchain Swift 6.

## Build dan jalankan

Dari folder `app/`:

```sh
./make_app.sh
open build/SetLight.app --args --data "$PWD/../data"
```

`make_app.sh` menjalankan `swift build -c release`, membungkus hasilnya menjadi `build/SetLight.app`, dan menandatanganinya secara ad-hoc.

Tanpa `--data`, aplikasi mencari folder `data/` yang berisi `fixtures/` mulai dari direktori kerja ke atas. Aplikasi yang dibuka lewat `open` biasanya tidak menemukannya, jadi berikan `--data`. Folder yang sedang dipakai tertulis di Settings.

Tes: `swift test -c release`. Tes render butuh GPU Metal dan menulis gambar ke `app/renders/`.

## Area jendela

- **Kolom kiri:** menu Shot dan Set (preset scene, setup lampu, lokasi, "Two People Talking", import), kolom filter, lalu daftar layer: Lights, Grip, People, Props, Camera and room. Tiap baris punya gembok dan mata; "+" di judul membuka library yang sesuai. Menyeret baris ke third eye menambah satu lagi benda yang sama. Di bawahnya pengaturan benda yang dipilih: lampu mulai dari dimmer dan warna, lalu pan, tilt, tinggi; grip, prop, dan karakter mulai dari posisi dan yaw. Garis di antara keduanya bisa diseret.
- **Lock (L):** benda terkunci tetap bisa dipilih, tetapi tidak bisa digeser, diputar, diarahkan, atau dihapus; seretan jadi orbit. Berlaku di semua shot, disimpan di scene (`locked`), dan bisa di-undo. Dimmer, warna, dan modifier lampu tetap bisa diubah.
- **Library (dock bawah):** Fixtures, Modifiers, Grip (termasuk grip gear), People, Props; dengan kolom cari, tipe, merek, dan gambar. Seret ke third eye, klik dua kali, Return, atau "+". Modifier dan gel dipasang pada (atau dilepas dari) lampu yang dipilih. Yang belum disimulasikan disembunyikan sampai dinyalakan di menu filter. Maksimum 32 orang; satu bisa dijadikan "Subject" (sasaran kamera dan meter). Karakter yang berdiri dekat kursi mendapat tawaran "Sit". Tepi atas dock bisa diseret (klik dua kali: tinggi semula).
- **Third eye (tampilan besar):** set dilihat dari luar. Pilih, geser, putar, dan ubah skala objek di sini. E: yaw, tilt, dan roll. Menu "View": dari kamera, ortho, cone, bingkai depth of field, timeline. "Meter": lux, foot-candle, T-stop di wajah atau titik yang diklik, tombol middle grey (C = 250, ASSUMED), dan rasio key:fill (key = sumber langsung terkuat di titik itu). Tombol "Fixture" di pengaturan lampu mengganti jenis lampu.
- **Build (B):** gambar set sendiri. Seret di lantai = ruang kotak; klik demi klik = rantai dinding (klik titik awal menutup ruang, klik dua kali atau Esc berhenti). Ketik panjang (3,5 atau 3.5) lalu Return untuk ukuran pasti. Seret dinding atau sudut untuk mengubahnya; sambungannya ikut. Pintu dan jendela ada di library, tab Set (ukurannya ASSUMED): seret ke dinding. ⌘ membalik snap, ⌫ menghapus, L mengunci. Ukuran dinding terpilih ada di kolom kiri.
- **Monitor:** gambar dari kamera film. Tombol cepat: sampai lima focal length dari seri lensa terpasang, rasio frame 2.39, 1.85, 16:9, 9:16 (jadi menu bila monitor sempit), dan "Focus Nearest Actor" (wajah terdekat di dalam frame line; dinding dan prop yang menghalangi tidak dihitung). Bisa di dock, float, disembunyikan, atau ditukar dengan third eye.
- **Lights (dock bawah):** dimmer, CCT, tinggi, lux, watt, ampere, nomor sirkuit, dan label dasar angka tiap lampu. Ikon mata mematikan atau menyalakan lampu.
- **Scopes (dock bawah, juga di halaman kamera):** waveform luminance, fokus, depth of field, perkiraan T-stop di wajah, dan lux tiap lampu. Light schedule mengarahkan dome meter ke lampu, readout mengarahkannya ke kamera, jadi angkanya berbeda.
- **Timeline:** keyframe kamera dan karakter. **"+ Position"** menyusun gerak kamera: tekan pertama = titik awal, tekan berikutnya = posisi baru, lalu seret kamera ke sana. Durasi = panjang jalur / kecepatan rig, dibulatkan ke frame, minimal 0,5 s. Kecepatan rata-rata ASSUMED dan bisa diubah di sebelah tombol: dolly dan jib 0,5 m/s, slider 0,25, gimbal dan Steadicam 1,2, handheld 1,0, tanpa rig 0,5; tripod dan hi-hat 2 s (hanya pan/tilt). Rig bermotor diperlambat bila puncaknya melewati batas motor. Waktu hanya dihitung ulang selama posisi itu sedang ditempatkan; key yang digeser sendiri di timeline tidak diubah.
- **Halaman Camera (⇧⌘C):** body dan mode sensor, seri lensa, shutter, recording, LUT, support, slate, dan tambah atau hapus kamera, di samping monitor yang tetap hidup. Di halaman Set, kamera hanya menampilkan fokal, T-stop, ISO, fokus, posisi, dan shutter.

## Shot, export, dan gerak

- **Shots (menu Shot):** beberapa shot dalam satu proyek, masing-masing dengan kamera, lampu, dan posisi orangnya sendiri. Set dipakai bersama.
- **Export (toolbar atau menu File):** still, banyak shot sekaligus (batch), animatic MP4 (⇧: shot aktif, kamera aktif, lebar 1280 atau 1920), floor plan, shot list (PDF berisi frame, rigging, dan setting tiap shot per kamera; atau CSV), dan daftar alat. Setelah tersimpan muncul "Saved · Show in Finder".
- **Gerak karakter:** karakter berjalan di antara dua key posisi (kaki menapak), berpindah pose dengan halus, dan menoleh. Gerakannya prosedural, bukan motion capture (ASSUMED). Karakter tanpa `skin.bin` tetap meluncur seperti dulu; `tools_scripts/add_skin.py` menambahkannya.
- **Location > New Location…:** ruang dari ukuran sendiri (pintu, jendela), disimpan sebagai preset. "From Photo" hanya menaruh foto acuan di atas monitor dan mengambil warna; geometri tidak direkonstruksi, dan hanya ruang kotak.
- **Match Room to Photo (New Location > From Photo):** klik 6 titik pada satu foto (4 sudut dinding jauh, 1 titik di tiap garis lantai samping), isi tinggi plafon. Aplikasi menghitung lebar dan jarak ruang, tinggi dan arah kamera, lalu menaruh foto di atas monitor untuk dicek. Perkiraan: foto tidak boleh di-crop, distorsi lensa diabaikan, panjang fokus dari EXIF (kalau tidak ada, 24 mm ASSUMED), perabot dan jendela tidak dibaca.
- Section dengan panah di inspector bisa dilipat.

Tanpa jendela, tambahan opsi: `--shot-list daftar.pdf|.csv`, `--animatic film.mp4 [--width 1280]`, `--batch <folder>`.

## Shortcut

Shortcut tanpa Command tidak berlaku saat sedang mengetik di kolom teks.

| Tombol | Fungsi |
|---|---|
| ⌘N / ⌘O | Scene baru / buka |
| ⌘S / ⇧⌘S | Simpan / simpan sebagai |
| ⇧⌘I | Import model |
| ⇧⌘E / ⌥⌘E | Export floor plan / still |
| ⇧⌘L | Export daftar alat (CSV) |
| ⌥⇧⌘E | Export banyak shot |
| C | Ganti kamera A/B/C |
| ⌘Z / ⇧⌘Z | Undo / redo |
| ⌘1 / ⌘2 | Fokus ke monitor / third eye |
| ⌥⌘X | Tukar monitor dan third eye |
| ⇧⌘M | Tampilkan atau sembunyikan monitor |
| ⌘3 / ⌘4 / ⌘5 | Dock: Library / Lights / Scopes |
| ⇧⌘C | Halaman Camera (Esc kembali) |
| ⌘F atau A | Cari di library |
| L / H | Kunci / sembunyikan pilihan |
| T | Tampilkan atau sembunyikan timeline |
| ⌘D | Duplikat lampu, prop, atau grip |
| ⇧⌘A | Arahkan lampu ke karakter |
| Q / W / E / R | Tool Select / Move / Rotate / Scale |
| B | Build: gambar dinding dari atas (B atau Done untuk selesai) |
| ⇧Tab | Snap; tahan ⌘ saat menyeret untuk membaliknya |
| F / ⇧F atau Home | Frame pilihan / frame semua |
| X | False color |
| [ / ] | Putar karakter, prop, atau grip 15° |
| K | Rekam key (kamera atau karakter terpilih) |
| Space | Play / pause bila ada animasi; tahan dan seret di third eye untuk pan |
| ⌫ | Hapus key di playhead; kalau tidak ada, hapus lampu, prop, atau grip terpilih |
| Esc | Batalkan seretan gizmo atau objek, atau hapus pilihan |
| 1 / 3 / 7 / 5 | Third eye: depan / samping / atas / ortho |
| Panah (⇧) | Third eye: geser pilihan 10 cm (1 cm) relatif terhadap arah pandang, dibulatkan ke sumbu dunia |
| Page Up / Page Down (⇧) | Third eye: naik / turunkan lampu, kamera, grip, atau prop 10 cm (1 cm). Prop tertahan di antara lantai dan plafon |

Mouse dan trackpad di third eye:

| Input | Fungsi |
|---|---|
| Klik | Pilih; klik ruang kosong menghapus pilihan |
| Seret objek | Geser di bidang datar setinggi titik yang dipegang (tool apa pun; ⌘ membalik snap). Benda terkunci tidak ikut: seretan jadi orbit |
| Seret handle gizmo | Gerak / putar / skala terbatas; ⌥ pada gizmo Move menyalin lampu, prop, atau grip |
| Seret ruang kosong, tombol tengah, ⌥-seret kiri | Orbit mengelilingi titik di bawah pointer |
| Seret kanan, ⇧ atau ⌥ tombol tengah, Space-seret | Pan |
| ⌥-seret kanan, Ctrl + tombol tengah | Dolly ke titik di bawah pointer (atas = maju) |
| Klik kanan atau Ctrl-klik | Menu |
| Roda, pinch | Zoom ke titik di bawah pointer |
| Geser dua jari (Magic Mouse juga) | Orbit; ⇧ untuk pan. Bisa ditukar di Settings > Navigation, juga kecepatan orbit |

Monitor (kamera film, bisa di-undo): seret untuk pan/tilt (0,1° per poin); ⌥-seret untuk dolly; roda atau pinch untuk ganti focal length (lensa zoom per 1 mm). Kolom angka bisa diseret (⇧ halus, ⌥ kasar) atau diklik untuk diketik.

## Import dan export

- **Scene:** file JSON. Tidak ada autosave.
- **Import model:** GLB, glTF, OBJ, USDZ, USD, USDA, USDC, PLY (ASCII atau binary little endian), lewat ⇧⌘I atau seret file ke third eye. File maksimal 1 GB. Sampai 500.000 segitiga dipakai apa adanya; 500.000 sampai 5 juta disederhanakan otomatis bila tanpa tekstur, dan ditolak bila bertekstur; di atas 5 juta ditolak. Point cloud dan Gaussian splat ditolak; FBX, LAS, E57, SPZ tidak didukung. Scene hanya menyimpan path absolut file, jadi file yang dipindah tidak ditemukan. Yang dibaca: geometri, warna dasar, tekstur warna dasar (sisi maksimal 4096, total 256 MB di GPU), dan warna per vertex. glTF: transform node (quaternion yang tidak unit dinormalkan), banyak mesh dan material, buffer tertanam atau eksternal, accessor sparse (juga tanpa buffer view = nol), triangle strip dan fan, warna dasar dari `pbrMetallicRoughness` atau `KHR_materials_pbrSpecularGlossiness.diffuseFactor`. Skala satuan ke meter: glTF/GLB selalu meter (spesifikasi, tanpa tebakan); format lain ditebak dari ukuran terbesar (>2000 jadi mm, >20 jadi cm, selain itu meter); `SceneDocument.importModel(_:scale:)` memberi skala sendiri (meter per satuan file), nilai tidak valid kembali ke 1 (glTF/GLB) atau tebakan (lainnya), dan di aplikasi skala bisa diubah dengan gizmo. Juga dibaca (glTF): `KHR_mesh_quantization` (posisi, normal, UV bertipe byte/short, dinormalisasi atau tidak), `KHR_texture_transform` (offset, scale, rotation dipanggang ke UV; hanya untuk tekstur warna dasar), `alphaMode` MASK (cutoff dipanggang ke alpha tekstur, juga memotong bayangan) dan BLEND (alpha jadi coverage dithering, bukan transparansi sungguhan; tanpa tekstur tetap opak), normal map (hanya bila ada tekstur warna dasar dengan UV dan transform yang sama; `normalTexture.scale` diabaikan), `emissiveFactor` x `KHR_materials_emissive_strength` (bagian tanpa tekstur dirender sebagai emisif, 1,0 = 100 nit, ASSUMED; tidak menerangi set; tekstur emisif diabaikan). Path tracer mengabaikan alpha dan normal map. Diabaikan tanpa pesan: roughness, metallic, occlusion, `KHR_materials_transmission` (kaca tampil sebagai permukaan opak). Ditolak dengan pesan jelas: Draco (`KHR_draco_mesh_compression`), `EXT_meshopt_compression` (decoder meshopt tidak ditulis: tanpa encoder referensi di sini hasilnya tidak bisa diverifikasi), dan ekstensi wajib lain yang tidak dikenal; ekspor ulang tanpa kompresi. OBJ tidak punya sumbu atas: pakai `upAxis` prop bila file z-up.

Model CC0 tambahan di `data/models/<id>/` (8 dari Poly Haven, LICENSE dan SOURCE.json di tiap folder, log di `data/DOWNLOADS.md`): Castle door, Roller shutter window, Industrial table, Vintage hutch, Caged work light, Wooden stool, Long wooden table, Metal toolbox. Ukuran katalog = bounding box model (tanpa skala, tidak ada yang ASSUMED); di-bake ke `data/props` lewat `tools_scripts/convert_props.py -- data/models data/props` (butuh Blender lokal).
- **Still:** PNG lebar 1920 dengan slate, raster atau path traced.
- **Floor plan:** PDF, SVG, atau PNG, dengan light schedule, satu baris daya, dan halaman "Equipment and power" (PNG hanya halaman pertama).
- **Daftar alat:** File > Export Equipment List… (⇧⌘L) menulis CSV (RFC 4180, UTF-8): kamera, lampu, modifier dan gel, stand, grip, expendable, daya per sirkuit, hazer (bila haze dinyalakan), dan art department.
- **Tanpa jendela:** jalankan `.build/release/SetLightApp` dengan `--render scene.json` dan `--out gambar.png`, `--still still.png`, `--plan denah.pdf`, atau `--equipment alat.csv`. Opsi lain: `--realistic <sample>` (bersama `--still`), `--view monitor|thirdEye`, `--size 1920x1080`, `--location <id>`, `--frames 0-119` (butuh animasi, `--out` menjadi folder), `--data <folder>`. `--write-default-scene scene.json` menulis scene bawaan.

## Daya

Dihitung pada output penuh (dimmer diabaikan) dan lampu yang dimatikan tetap dihitung. Tombol "Power…" di light schedule: tegangan (default 220 V), ampere sirkuit (16 A), power factor (0,9), batas beban (0,8), dan daya terpasang lokasi dalam VA (0 = tidak dicek). Selain tegangan dan daya lokasi yang Anda isi, semua default itu ASSUMED; PUIL 2011 belum dicek.

- Watt dari data fixture (rated atau maksimum, sesuai sumbernya). Tanpa watt berarti MISSING: tidak ditebak dan tidak dihitung, dan UI menyebut jumlahnya.
- Sirkuit diisi berurutan mengelilingi pusat ruangan, jadi lampu bertetangga berbagi sirkuit. Jumlah sirkuit tidak selalu paling hemat (maksimal dua kali optimum). Lampu yang melebihi satu sirkuit ditandai.
- Di daftar alat, jumlah sandbag (1 per stand, 2 per boom) dan stinger (1 per lampu) ASSUMED.
- Ini perkiraan untuk perencanaan, bukan perhitungan instalasi listrik.

## Haze (asap tipis)

Pilih Room, lalu di inspector bagian "Atmosphere" nyalakan "Haze". Preset: Light 60 m, Medium 25 m, Heavy 10 m, Fog 4 m (jarak pandang; semua ASSUMED, keluaran hazer dalam m³/menit tidak memberi kepadatan). Kolom "Visibility" 1 sampai 500 m. σ = 3,912 / jarak pandang (Koschmieder).

- Haze tampil di monitor dan still. Third eye tetap jernih.
- Cahaya yang sampai ke permukaan diredupkan `exp(−σ·d)`, juga di light meter, light schedule, dan T-stop. Matahari tidak diredupkan sebelum masuk set; bounce ruangan tidak diredupkan di perjalanan (ASSUMED).
- Model: haze merata, satu kali hamburan, Henyey–Greenstein g = 0,6, tanpa penyerapan, cahaya sekitar isotropik. Semuanya ASSUMED. Dalam ±1 stop hanya untuk jalur sampai V/4; haze tebal sebenarnya menghambur berkali-kali, jadi di luar itu hanya untuk tampilan (ASSUMED).
- Hamburan dihitung pada sepertiga resolusi, jadi tepi sorot cahaya lunak sekitar 3 piksel dan bisa tampak berbintik halus. Panel dianggap titik di pusatnya.
- Terukur di M1 Pro, dining-living dengan matahari, jendela, dan 4 lampu, 1920×1080: pass haze sekitar 3,6 ms GPU.
- Denah menulis jarak pandang; daftar alat menambah 1 hazer (model tidak ditentukan, dayanya tidak ikut hitungan sirkuit).

## Still realistis (path tracer)

File > Export Still… (⌥⌘E) menanyakan kualitas: "Preview (raster)" seperti biasa, atau "Realistic (path traced)" dengan batas 64, 256 (default), atau 1024 sample. Pilihan Realistic hanya muncul bila GPU mendukung Metal ray tracing. Lembar progres menampilkan pratinjau, jumlah sample, noise, dan waktu, dengan tombol "Stop and Save" dan "Cancel". Slate menulis "Path traced, N samples, firefly clamp". Tanpa jendela: `--render scene.json --still still.png --realistic 256` (keluar dengan kode 2 bila tidak didukung).

- Memakai mesh, material, dan lampu yang sama dengan raster. Bedanya: bayangan area sebenarnya, pantulan sampai 5 kali dengan warna, board dan frame diffusion sebagai permukaan sungguhan, tanpa batas 8 bayangan. Depth of field dari lensa tipis (T-stop dipakai sebagai f-stop, ASSUMED).
- Tidak ada denoiser, jadi di sample rendah ada butiran, terutama di bayangan dan ruangan yang diterangi jendela. Berhenti di batas sample, atau lebih awal bila noise ≤ 2% (minimal 16 sample). Noise = galat standar relatif rata-rata per tile, persentil ke-95.
- Pantulan tidak langsung dipotong pada 20× luminans middle grey agar tidak ada titik terang liar (sedikit bias, ASSUMED).
- Disederhanakan: normal map dan efek wrap kulit tidak dipakai, matahari piringan 0,265°, lampu spot piringan berjari-jari 5 cm (ASSUMED). Haze memakai pass haze raster (satu kali hamburan).

Terukur di M1 Pro (tes otomatis):

| Cek | Hasil |
|---|---|
| Kartu abu 18%, 1000 lx | 0,1794 (−0,005 stop); jarak dua kali −2,00 stop |
| Ruang tertutup ρ 0,5 (teori 314,2 lx) | path tracer 309,3 lx (−1,5%, batas 5 pantulan), radiosity raster 313,8 lx |
| Wajah scene bawaan, path tracer vs raster | −0,09 stop |
| Board ρ 0,8, path tracer vs perkiraan raster | −0,05 stop |
| Dining-living 1920×1080 | sekitar 0,76 detik per sample; 256 sample selesai dalam 194 detik, noise masih 6,6% (target 120 detik belum tercapai; batas gagal 300 detik) |

Angka-angka ini membandingkan dua simulasi dan teori, bukan pengukuran di set nyata.

## Grip dan grip gear

- **Stand di bawah grip** (rigging ASSUMED): sisi terbesar sampai 1,9 m memakai satu C-stand dengan grip head dan arm 40 inci; yang lebih besar (8×8 ke atas) memakai dua combo stand di kiri dan kanan; grip yang rebah di lantai (tinggi tengah di bawah 0,15 m) tanpa stand. Stand ini ikut masuk daftar alat dan hitungan sandbag. Di set nyata frame 12×12 atau 20×20 sering memakai high roller atau digantung.
- **Footprint** tampil di denah sebagai lingkaran. `stands.json` belum punya angka footprint, jadi C-stand 0,9 m dan combo 1,2 m ASSUMED.
- **Grip gear** diperlakukan seperti prop (geser, putar, ⌘D, ⌫, sembunyikan, footprint di denah) dan tampil di bagian "Grip" daftar scene. Track disusun dengan menduplikasi seksi lalu menyambungnya; tidak ada track lengkung. Semua ukuran di `gear.json` ASSUMED: belum dicek ke halaman pabrik, dan beratnya tidak diisi.

## Folder data (`data/`)

| Isi | Keterangan |
|---|---|
| `fixtures/` | fixture per merek |
| `modifiers.json`, `stands.json`, `locations.json` | modifier dan grip, stand, preset lokasi |
| `gear.json` | grip gear: ukuran w, h, d dan status tiap item |
| `desqueeze/`, `cameras.json`, `lenses.json` | database kamera dan lensa |
| `characters/` | 17 avatar Microsoft Rocketbox (MIT) dan 32 outfit MakeHuman (CC0) hasil konversi, tidak masuk git; tanpa ini dipakai mannequin |
| `props/` | furnitur Poly Haven (CC0) hasil konversi, tidak masuk git; tanpa ini dipakai kotak pengganti |
| `fixture_photos/<id>.png` | opsional, foto sendiri untuk thumbnail katalog |

### Fixture baru dan bentuk per model (2026-12-09)

Ditambah dari datasheet resmi: Kino Flo Image L80 dan L40 (lux 0,5 sampai 5 m, spec sheet 3110118, discontinued) dan Rotolight Titan X2 (baris "No Diffusion" 3200/4000/5600K pada 1, 3, 5, 7, 9 m; watt dan dimensi luar tidak tertulis, jadi null). Dilewati: Kino Flo Select 20/30 (halaman resmi hanya memuat dimensi kit, bukan fixture, dan tabel fotometri tidak terbaca), Mini Flo (tidak ada datasheet yang ditemukan), Titan X1 (tidak ada datasheet yang dibaca). LEDP120/260: sumber resmi tetap hanya manual varian "C"; tidak ditemukan halaman resmi varian non-C, jadi angka dibiarkan dan catatannya tetap.

Bentuk 3D 15 model populer punya detail sendiri (sirip pendarat, kotak ballast terpisah, lebar yoke, louver) lewat tabel `ModelDetail.byId` di `FixtureShapes.swift`; model lain memakai 8 bentuk generik seperti biasa. Semua proporsi dan ukuran di tabel itu ASSUMED (dinilai dari foto produk) kecuali ukuran yang datang dari `size_mm`.

### Status fotometri fixture (2026-12-10)

512 fixture: 487 punya angka (431 DATASHEET, 56 third_party dari listing pengecer yang menyalin spesifikasi; tag ada di `source_note`), 25 masih tanpa lux/kandela (MISSING dengan alasan di `source_note`, disembunyikan dari katalog). Pass 2026-12-10 menambah 61 fixture dari halaman atau datasheet resmi: Creamsource (11, 4 tanpa angka: Vortex4, Vortex8, Micro, SpaceX), Litepanels (14), Fiilex (6), Lupo (24), Zhiyun (6). Sisa sebelum pass itu: amaran SM5c (strip pixel, tidak ada angka output); Godox MG6KR, TL30, M1, CL10, LC500R, LT1, LEDM32, RING72, RING48 (tidak ada angka, atau tanpa jarak ukur, atau jarak saling bertentangan); Nanlite FS-150/200/300 (tabel hanya untuk varian B/C yang sudah ada), 600DSA, 1200DSA, Halo19 (hanya watt dan lumen), lumo, pico, wand; Rotolight Anova PRO 3 (batas saling bertentangan). Angka bertanda `<` atau `>` di manual (mis. FL60/100/150, LED170II) disimpan sebagai batas dan ditulis demikian. Transmission modifier: 248 masih null; satu-satunya angka terbit yang tersisa hanya berupa batas ("Y > 85", LEE 252/420/452) sehingga tetap null; sisanya aksesori yang efeknya sudah ada di baris fotometri fixture atau bukan filter. Alasan tiap baris ada di `note` modifiers.json.

Skrip pengunduh dan konversi ada di `tools_scripts/`; cara menjalankannya tertulis di awal tiap file. Daftar unduhan ada di `data/DOWNLOADS.md`.

## Preset lokasi dan prop

Preset tambahan: Living room, Hotel room, Bar, Garage, Alley at night, Tea house, Barbershop. Beberapa preset juga memindahkan karakter agar tidak berdiri di dalam prop. Prop di plafon, dinding, atau di atas meja (kipas, lampu gantung, TV, cermin, jam) sudah diberi tinggi; ubah dengan Page Up / Page Down. Lampu hias adalah prop biasa, **bukan sumber cahaya**: tambahkan fixture untuk cahayanya. Bar tidak punya jendela dan Alley hanya punya cahaya langit malam 1 lux (ASSUMED), jadi gelap tanpa lampu. Kendaraan hanya Covered car; skuter berupa kotak pengganti. Kit mobil Kenney belum ada: server kenney.nl menolak unduhan lewat script (HTTP 403). Bila ingin dipakai, unduh sendiri dari kenney.nl/assets/car-kit (CC0); proses bake-nya belum ditulis.

## Karakter

Library, bagian People, menampilkan karakter dengan thumbnail, dikelompokkan Adults, Professions, dan Children; picker "Model" di inspector memakai kelompok yang sama. Pakaian Rocketbox menyatu dengan avatarnya, jadi **tidak bisa ganti baju** pada orang yang sama: pilih avatar lain. Ganti baju ada pada delapan orang MakeHuman (aset CC0), di kelompok Adults: perempuan dan laki-laki **Southeast Asian**, **East Asian**, **African**, dan **Caucasian** (perempuan: casual, formal, sport, summer; laki-laki: casual, formal, jacket, work). Pilih di picker "Outfit"; posisi, arah, dan pose tetap. Semuanya dewasa muda. Wajah Southeast Asian adalah campuran preset MakeHuman yang diatur dengan mata, dan warna kulit default-nya "brown". Tampilannya kurang realistis dibanding Rocketbox; saat duduk, rok pada outfit formal tidak jatuh seperti kain asli. Semua orang MakeHuman juga punya slider **Skin tone** (0 paling terang, 1 paling gelap; 0,2 = tekstur asli; default Southeast Asian 0,6). Tombol "Default skin tone" mengembalikannya. Hanya warna kulit yang berubah (faktor perkiraan, bukan reflektansi terukur); bentuk wajah dan rambut tetap. Kulit lebih gelap memantulkan lebih sedikit cahaya, jadi terlihat juga di exposure frame. Avatar Rocketbox tidak punya picker ini karena kulit dan bajunya satu tekstur.

Membuat ulang datanya: lihat catatan di awal `tools_scripts/make_people.py` (Blender headless + MPFB 2; MPFB berlisensi GPL, hanya alat offline di `tools/`, tidak ikut aplikasi). Police_Male_05 ada di `data/characters_extra/` dan tidak dipakai: saat duduk tingginya tidak muat di bawah atap preset Car interior. Tekstur karakter yang tidak tampil dibuang dari memori GPU, dan dimuat lagi bila dipilih kembali.

## Scan 3D (hasil photogrammetry atau LiDAR)

Pilih model impor, bagian "Scan" di inspector:

1. **Up axis:** bila scan rebah, pilih sumbu file yang menghadap atas.
2. **Level floor:** klik tombolnya, lalu klik lantai scan di third eye.
3. **Align wall:** klik dinding scan; scan diputar sejajar sumbu ruangan.
4. **Set scale:** klik dua titik yang jarak aslinya diketahui, ketik jaraknya, Apply scale.
5. **Fit room to scan:** ruangan menjadi kotak tak terlihat seukuran scan dan scan dikunci. Bounce hanya perkiraan dari kotak itu (ASSUMED); permukaan scan sendiri tidak memantulkan cahaya.
6. **Lock** (gembok di daftar layer, atau L): klik tetap memilih, seret memutar pandangan.

## Warna lampu (HSI dan tint)

Hanya muncul bila data fixture menyatakannya (`hsi`, `gm_tint` di `data/FIXTURE_FIELDS.md`); kosong berarti belum diketahui, bukan pasti tidak bisa. Di inspector bagian Output: "Colour mode" CCT atau HSI (hue dan saturation; intensity adalah dimmer), dan di mode CCT "Tint G/M" (+ hijau, - magenta). Semua bisa diseret, di-undo, disimpan, dan tampil di light schedule. Warna dan output warna jenuh ASSUMED: tidak ada fotometri per warna.

## Matahari (tanggal dan tempat)

Pilih Room, lalu di inspector bagian "Sun" nyalakan "From date and place": tanggal, jam (seret, langkah 5 menit), lintang, bujur, selisih UTC (ketik sendiri, termasuk daylight saving), arah utara, dan jenis langit. Posisi matahari memakai persamaan NOAA. Lux (model IES RP-21) dan CCT berlabel ASSUMED. Di ruangan, matahari hanya masuk lewat jendela dan langit-langit terbuka; panah N di lantai third eye menunjukkan utara. Preset Rooftop dan Street memakai tanggal dan tempat contoh.

## Latar belakang

- **Backdrop:** File > Add Backdrop… atau seret gambar ke third eye. Tanpa "Emissive" ia cetakan yang diterangi set; dengan "Emissive" ia translight/LED wall (default 300 cd/m², ASSUMED), dan "Lights the set" membuatnya ikut menerangi. Gizmo Scale mengubah lebar dan tinggi bersamaan. "Exposure" (stop) menerangkan atau menggelapkan fotonya, termasuk cahaya yang ia pancarkan; di atas 0 pada cetakan sudah lebih terang dari cetakan nyata. Boleh berdiri di luar ruangan.
- **Pemandangan jendela:** pilih Room, "Window N: View Outside…". Jendela jadi tembus pandang bila ada backdrop di luar ruangan atau HDRI.
- **Environment (HDRI):** `.hdr` atau `.exr` equirectangular, di inspector Room. Kecerahan disesuaikan ke langit scene dan cakram matahari dipotong (ASSUMED). Tiga langit CC0 Poly Haven: `python3 -I tools_scripts/fetch_polyhaven.py --hdri data/hdri`.
- **Warna cyc:** putih, abu 18%, chroma green, chroma blue, hitam. Selain abu 18% semuanya ASSUMED.

## Warna kamera (log, gamut, LUT, noise)

Inspector kamera, bagian "Colour". Rumusnya diport dari proyek colour-science milik pemilik (`desqueeze-source`, hanya dibaca): `engine.js`, `lutgen.js`, dan catatan verifikasi di `docs/research/`. Data ada di `data/color/` (dibuat oleh `tools_scripts/build_color_data.py`): `curves.json` (status tiap kurva), `gamuts.json`, `camera_log.json` (profil rekaman per id kamera app), `noise.json`.

- **Recording:** profil kurva log + gamut per kamera. Default: profil pertama yang punya rumus (log aslinya). 66 kamera di database, 15 kamera film tanpa data log (Cineon tidak dipakai); Canon Log 2, S-Log2, D-Log M, Z-Log2 tidak punya rumus di sumber, jadi tampil "(no formula)" dan tidak dihitung, tidak ditebak.
- **Kurva VERIFIED** (dibaca di dokumen pabrikan): LogC3, LogC4, Log3G10, V-Log, S-Log3, Canon Log (asli), Apple Log, F-Log, F-Log2, N-Log, D-Log, KineLOG3 (konvensi putih 1,0 sendiri UNVERIFIED), BMD Film Gen 5. **UNVERIFIED:** Canon Log 3 dan gamut Canon Cinema Gamut (hanya dari colour-science). Label ini tampil di inspector dan di slate still.
- **Ruang kerja renderer:** linear Rec.709/sRGB primaries, D65 (sesuai `RenderLight.rgb`), 0,18 = abu 18%. Matriks ke gamut kamera diturunkan dari primaries dengan adaptasi Bradford (bukan matriks resmi vendor; selisih dengan matriks ARRI sekitar 4e-3, diuji).
- **View:** Scene (default, tidak berubah); Log (kode log kamera di gamut kamera, dipotong 0 sampai 1 seperti rekaman, tampak datar); Rec.709 (analytic) = decode log + matriks gamut + tone map app, hanya untuk kurva VERIFIED; Rec.709 LUT = kode log melalui `.cube` yang dimuat. Monitor dan Export Still (raster dan path traced) memakainya; denah/PDF tidak.
- **LUT:** `.cube` 1D dan 3D (TITLE, DOMAIN_MIN/MAX, LUT_3D_SIZE sampai 65, LUT_1D_SIZE, LUT_1D_INPUT_RANGE). File 1D+3D dibaca seperti OpenColorIO (shaper 1D dulu; ASSUMED). Interpolasi 3D **tetrahedral** (tabel cabang OCIO; di catatan desqueeze tetrahedral tidak selalu lebih baik dari trilinear, tapi lebih umum di alat finishing). Input diasumsikan kode log dan gamut kamera (konvensi .cube), output ditampilkan apa adanya tanpa transform tampilan (ASSUMED). File yang rusak ditolak dengan pesan di inspector, tidak crash. File LUT tidak disalin dan tidak masuk git; scene hanya menyimpan path.
- **Scopes (dock bawah, juga di halaman kamera):** judul waveform menyebut encoding (scene, kode log kurva X, output LUT). Angka Face/T-stop tetap scene (incident). **False color:** hidup di Scene dan Rec.709 (analytic); mati di Log dan LUT (tidak terdefinisi pada kode log).
- **Noise (opsional, "Sensor noise", default mati):** varians = read² + shot relatif terhadap titik clip kurva log (kode 1,0). Read noise = clip / 2^DR (DR dari `data/cameras.json`, bila ada), shot noise Poisson dengan full well dari luas sensor per piksel 1920 lebar (1500 e-/µm², ASSUMED). Di atas ISO native, noise naik satu stop per stop ISO (ASSUMED). ISO native ganda dari `data/cameras.json`, dengan koreksi di `noise.json` (Alexa 35 800, Venice 500/2500, FX3 800/4000 dari permintaan pengguna; datasheet belum dicek ulang). Tanpa data: DR 13 dan ISO 800 ASSUMED, dan tertulis di inspector. Kurang cahaya satu stop menaikkan noise. Tanpa fixed pattern, tanpa kontrol grain lama (aplikasi native tidak punya).
- **Batas:** warna per kamera hanya gamut + kurva log; tanpa sensitivitas spektral buatan. Tidak ada kuantisasi 10 bit. ACES 2.0 Output Transform tidak diport (24 KB JavaScript dengan tabel hull, tidak kecil); Rec.709 analytic memakai tone map app.
- **CLI:** `--view-mode scene|log|rec709|lut`, `--lut file.cube`, `--recording kurva/gamut` (mis. `slog3/sgamut3`), `--noise on|off`. Contoh LUT uji: `app/Tests/luts/`.


### Halaman Warna (level, kurva, primer)

Inspector kamera > Colour > "Halaman Warna…" membuka sheet dengan tiga tab, disimpan di scene (`colour.grade`; scene lama tanpa kunci ini tetap terbuka, nilai dipotong ke rentang saat dimuat, pengaturan identitas tidak ditulis).

- **Urutan:** level (master lalu R/G/B), kurva (master lalu R/G/B), primer, lalu pipeline kamera (noise, gamut kamera, log, LUT atau tone map). Jadi grade selalu sebelum LUT. Level dan kurva dihitung pada nilai sRGB-encoded dari sinyal linear Rec.709 setelah exposure, lensa, dan flare; keduanya di-bake jadi satu tabel 1D 1024 sampel per kanal yang dibaca shader. Di atas 1,0 tabel diteruskan dengan kemiringan 1. Primer: matriks 3x3 di cahaya linear.
- **Level:** input hitam/putih, gamma, output hitam/putih, per kanal dan master. **Kurva:** titik bisa diseret (klik di kurva menambah, klik dua kali menghapus), spline monoton Fritsch-Carlson, tombol reset.
- **Gaya (tab "Gaya", "Vektor", "Layar"):** setelah level dan kurva, sebelum primer (jadi sebelum LUT), pada nilai sRGB-encoded. *Gaya:* saturasi master (luma Rec.709) dan lift/gamma/gain per R,G,B (definisi sendiri: `v = c*gain + lift*(1-c)`, lalu `v^(1/gamma)`). *Vektor:* enam vektor R,Y,G,C,B,M, masing-masing hue (±30° pada 1), saturasi, luminans; bobot segitiga di sekitar sudut hue (0, 60, ... 300°, jumlah bobot 1), abu-abu tidak berubah. Semua nol/netral = tahap dilewati (gambar sama persis dengan versi sebelumnya; diuji pixel demi pixel terhadap commit sebelumnya). Negatif dipotong 0. Tiap tab punya tombol reset.
- **Layar (primer keluaran):** sRGB (bawaan, tidak ditulis di scene), Display P3, Rec.2020. Matriks dari `Gamut.matrix` (Bradford). Transfer: sRGB (IEC 61966-2-1), Display P3 memakai kurva sRGB (definisi Apple), Rec.2020 memakai fungsi BT.2020 Tabel 4 (1,099 E^0,45 - 0,099; nilai 10 bit). UNVERIFIED: BT.2020 itu fungsi sisi kamera; viewer yang memakai gamma 2,4 (BT.1886) akan menampilkannya agak lain, dan bahwa profil `itur_2020` ColorSync memakai kurva yang sama adalah ASSUMED. Berlaku untuk monitor dan Export Still (raster dan path traced; PNG diberi profil warna yang sesuai). Tampilan Log dan LUT, waveform, denah/PDF, dan third eye tetap sRGB. Warna di dalam gamut Rec.709 tampak sama; yang berubah nilai kode dan profilnya (tone map tetap memotong di Rec.709). Disimpan di `colour.display` (`"p3"` / `"rec2020"`; kunci tidak ada = sRGB; nilai tak dikenal jadi sRGB). CLI: `--display srgb|p3|rec2020`.
- **Primer:** ruang grading Rec.709, Rec.2020, DCI-P3 D65 / Display P3 (primer sama), DCI-P3 (putih DCI), ACES AP1, AP0. Angka xy dari standar (BT.2020, SMPTE RP 431-2 / EG 432-1, ACES S-2014-004), tertulis di `ColourGrade.swift`. Mixer kanal 3x3 dikerjakan di ruang itu dengan adaptasi Bradford. 
- **CLI:** isi `colour.grade` di JSON scene lalu `SetLightApp --data ../data --render scene.json --out x.png`. Grade identitas melewati tahap ini sama sekali (gambar sama persis).
- Belum: kurva hue-vs-hue/sat/lum yang bebas (hanya 6 vektor), grade pada tampilan third eye, grade pada export linear (EXR/float tetap mentah).

## Karakter lensa (bokeh, falloff, flare)

Panel kamera punya bagian **Lens character** (saklar, slider Flare, ringkasan bokeh, baris bukti). Bawaan: aktif untuk lensa yang punya data di `data/lens_character.json`, mati untuk lensa generik. Sumber dan tingkat bukti ada di `app/research/LENS_REFERENCES.md`; setiap angka diberi tag MEASURED / DATASHEET / DESCRIBED / ASSUMED.

- **Fisika (berlaku untuk semua lensa):** bentuk bokeh mengikuti jumlah bilah diafragma (poligon, bilah lurus atau melengkung), anamorphic depan menghasilkan oval dengan rasio sama dengan squeeze (rear: bulat, hybrid: rasio tersendiri), cat-eye di sudut yang hilang setelah diafragma ditutup sekitar 2 stop, falloff alami cos^4 (tidak hilang saat diafragma ditutup), energi cakram bokeh tetap.
- **Berbasis data:** jumlah bilah, bokeh model, vignette optik, arah streak (biru/netral/amber), breathing (hanya bila ada angka, mis. Tokina 18 mm sekitar 2%), tiap lensa membawa catatan sumber. Distorsi k1 = 0 karena tidak ada angkanya.
- **ASSUMED:** lensa tanpa data memakai 9 bilah melengkung dan ditandai "uncharacterised"; besar veil, ghost dan panjang streak ditala dengan mata (perkiraan, bukan hasil ukur); aturan kapan bilah mulai terlihat saat bukaan lebar.
- **Flare:** veiling glare, ghost berbentuk iris dan terpantul lewat titik tengah, streak horizontal (anamorphic saja, panjang naik dengan kecerahan). Maksimal 6 sumber terang, dideteksi dari frame HDR. Slider Flare 0 = mati; tanpa sumber terang tidak ada flare.
- **Batas:** tidak ada MTF atau peta shading terukur; flare adalah perkiraan; ghost memakai posisi tetap, bukan jejak sinar. CLI: `--lens-character on|off|auto`, `--flare 0..1`, `--blades N`.

## IES per sudut (file fotometri LM-63)

Satu lampu bisa memakai file `.ies` (Inspector, bagian fotometri, tombol "IES file"). Isi file ditanam di dalam scene, jadi scene tetap bisa dibuka tanpa file aslinya. Tabel kandela menggantikan bentuk beam dan puncak kandela lampu; angka di dalam file adalah milik pembuatnya dan tidak dicek di sini.

Didukung:
- Header 1986, 1991, 1995 dan 2002; `TILT=NONE`; `TILT=INCLUDE` dibaca lalu dilewati; pemisah spasi atau koma.
- Tipe fotometri C, B dan A. Simetri tipe C dibuka otomatis: satu sudut horizontal (simetri putar), 0-90 (kuadran), 0-180, 90-270 dan 0-360. File 0-90 vertikal hanya menyinari separuh bawah.
- Pengali kandela, ballast factor dan photometric factor dikalikan ke kandela. Lumen hanya dicatat; kandela tidak diskalakan dari lumen.
- Tekstur sudut 180 x 181 (2 derajat x 1 derajat), bilinear, dipakai di raster, haze, bounce, path tracer dan meter lux. File yang simetris putar memakai jalur cepat tanpa hitung azimut.
- Sampai 16 lampu ber-IES sekaligus; lampu ke-17 dan seterusnya memakai beam biasa.

Orientasi: sumbu beam = nadir (gamma 0). Dilihat dari belakang lampu searah beam, C0 menunjuk ke kanan lampu, C90 ke atas, C180 ke kiri (berlawanan arah jarum jam). "Atas" adalah sumbu Y dunia (Z jika lampu hampir tegak lurus), sama seperti panel dan kamera bayangan. Memutar lampu (yaw, tilt) memutar pola. Tidak ada roll.

Tidak didukung atau perkiraan:
- Tipe A dan B memakai konvensi umum (H positif ke kanan); tanda H belum dicek dengan file asli, jadi DIASUMSIKAN.
- Modifier (diffusion, grid, reflektor) tidak mengubah kandela lampu ber-IES; hanya warna gel yang dipakai.
- Bayangan memakai satu peta per lampu (maks 75 derajat setengah sudut); spill IES yang lebih lebar tidak berbayang.
- Lampu ber-IES diperlakukan sebagai sumber titik (spot), bukan sumber luas dengan data bukaan cahaya (ukuran/satuan luminous opening dibaca lalu diabaikan).
- Tilt eksternal (`TILT=namafile`) tidak dibaca. File tidak valid diabaikan dan beam bawaan lampu dipakai.

## Keterbatasan

- **Scan:** penyederhanaan memakai pengelompokan vertex, jadi bagian tipis dan tepi tajam melunak; bayangan model di atas 100.000 segitiga memakai versi lebih kasar. Level floor kurang teliti pada mesh yang jarang dan bergelombang. Picking pada scan memakai kotaknya. Saat impor model besar, namanya tampil "Loading…" di daftar scene.
- **Latar:** warna cyc tidak memantul sebagai warna (hanya luminansnya); backdrop yang menerangi set memakai satu sumber dari rata-rata gambar; di ruangan HDRI hanya latar, tidak menambah cahaya.
- **Matahari lewat jendela:** dinding tidak membuat bayangan; hanya lubang jendela yang membatasi, dengan tepi tajam. Langit dianggap seragam.
- **Preset lokasi:** ukuran ruang, reflektansi, jendela, dan posisi semuanya ASSUMED. Prop `box:` (counter, kursi mobil, fasad, dsb.) selalu berupa kotak. Car interior hanya kotak pengganti kabin; karakter bawaan tetap berdiri dan menembus atap (atur sendiri ke pose duduk), dan lampu bawaan bisa membuatnya terlalu terang.

- **Akurasi:** targetnya ±1 stop terhadap perhitungan teori. Belum pernah dibandingkan dengan pengukuran light meter di set nyata. Jangan pakai angkanya sebagai pengganti metering.
- **Label ASSUMED** berarti angkanya asumsi, bukan datasheet atau pengukuran. Alasannya ada di catatan item. MISSING berarti data tidak ada dan tidak dipakai. Angka kamera dan lensa perlu dicek ke spesifikasi pabrik.
- **UI sebagian besar belum diuji.** Tes otomatis mencakup logika inti dan renderer, bukan interaksi jendela.
- **Modifier:** belum semua disimulasikan. Antara lain barn door, snoot, gobo, lantern, umbrella, grid tanpa sudut yang diketahui, reflektor perak/emas/cermin, material diffusion lepas (pakai versi frame-nya), dan item yang datanya hanya berlaku untuk fixture tertentu bila dipasang di fixture lain.
- **Nilai asumsi modifier:** softbox tanpa data T 0,5; grid bersudut tanpa data T 0,9; silk T 0,36 (meminjam LEE 216); net single 0,707 dan double 0,5; UltraBounce dan griffolyn putih 0,8; muslin unbleached 0,5.
- **Haze:** satu kali hamburan saja, kepadatan ASSUMED, belum dibandingkan dengan foto atau meter di set berasap.
- **Net** hanya meredupkan cahaya langsung. Bounce ruangan dan pandangan kamera yang menembus net tidak diredupkan, dan warna kain tidak dimodelkan.
- **Bayangan:** maksimal 8 sumber berbayangan di raster (path tracer tanpa batas).
- **Path tracer:** lambat (hitungan menit), tanpa denoiser, tanpa kaca; lembar progres dan alurnya belum dicoba di jendela.
- **Saat menyeret:** bounce ruangan dan cahaya board memakai hasil terakhir, dihitung ulang setelah dilepas; panel samping diperbarui setelah dilepas. Saat slider atau kolom angka diseret, daftar scene, readout kamera, library, dan bagian lampu "Modifiers and gels" juga baru diperbarui setelah dilepas.
- **Performa:** batas 33 ms per frame saat menyeret diuji di M1 Pro; scene yang lebih berat bisa lebih lambat.
- **Resolusi saat bergerak:** selama lampu, prop, grip, atau matahari diseret (dan saat playback), scene dirender pada 75% resolusi lalu diperbesar, jadi tepi dan bayangan sedikit lebih lembut. Frame pertama setelah berhenti kembali ke resolusi penuh. Still dan export selalu resolusi penuh.

- **Ketahanan file scene:** saat dibuka, `SceneFile.clamp` menjepit nilai kamera (fokus 0,05 m ke atas, T-stop 0,1-128, fps, ISO, shutter 1-360, pitch +-90), karakter, orbit, albedo ruang, serta posisi dan sudut lampu/grip ke rentang yang masuk akal (ASSUMED, bukan angka pabrikan). Nilai yang tidak hingga diganti nilai bawaan. Scene normal tidak berubah.
- **DOF:** `Optics.dof` (batas near/far, termasuk CoC 0,025 mm ASSUMED di UI) cocok dengan rumus lingkaran blur renderer (dites). Input tidak valid (f-stop, CoC, fokus <= 0) dianggap tanpa kedalaman medan, bukan NaN.


## Scene preset dan setup lampu

Sidebar "Scene preset": pilih scene (lokasi, pemain, kamera), lalu "setup lampu". Mengganti setup hanya mengganti lampu, grip (frame, flag, board), cahaya jendela, ISO, dan T-stop; pemain dan kamera tetap. Semuanya bisa di-undo. Tanpa jendela: `.build/release/SetLightApp --data ../data --scene interview --setup rembrandt --out gambar.png` (juga mencetak pembacaan meter di wajah subjek).

Data di `data/scenes.json`. Ini preset rancangan, bukan hasil ukur. `lux` per lampu adalah level yang dituju dari lampu itu sendiri di titik arahnya (wajah bila `aim` kosong), tanpa halangan; dimmer dihitung dari fotometri fixture.

## Bentuk kamera dan penyangga

Halaman Camera, bagian "Support": None (bawaan, juga untuk scene lama), Tripod, Dolly + track, atau Handheld / shoulder. Tinggi penyangga mengikuti "Lens height". Dolly punya "Track direction"; track memanjang mencakup semua keyframe kamera. Penyangga tampil di third eye, denah, daftar alat (CSV), bayangan, dan path tracer. Di JSON scene: `camera.support` (`tripod`, `dolly`, `handheld`) dan `camera.trackYawDeg`.

Bentuk bodi (cinema, mirrorless, camcorder, film) dan ukurannya ada di `data/camera_bodies.json`, dengan sumber per bodi. `sizeMm: null` berarti memakai ukuran bawaan kelasnya (ASSUMED). Lensa, matte box, handle, dan ukuran penyangga semuanya ASSUMED.
