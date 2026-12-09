# Lens character references for Set Light (monitor image model)

Compiled 2026-12-09 (all "accessed" dates = 2026-12-09). Read-only research; nothing in `app/Sources` or desqueeze-source was touched.

Confidence tags: **MEASURED** (a test/measurement, even informal) / **DATASHEET** (manufacturer or retailer spec sheet states it) / **DESCRIBED** (reviewer/DP/marketing prose) / **NOT FOUND**.
"snippet" after a source id = the claim came from a web-search result summary and the page itself could not be opened (403/PDF without text); treat as lower confidence. "derived" = computed here from geometry, not looked up.

**Honest headline:** almost no cine-lens vignette (stops), distortion (%) or breathing (%) numbers are published. Manufacturers publish blade counts and qualitative claims, and ship per-lens shading/distortion maps (Cooke /i, Zeiss eXtended Data) that are not public. Independent labs (Lens Rentals) measure MTF, not illumination. ShareGrid publishes a projection-room contrast score and prose. Everything quantitative below is small; the rest is a calibrated vocabulary, not data.

---
## 1. Summary table (one row per family)

Columns: blades / bokeh+cat-eye / vignette wide open / distortion / flare / breathing / sharpness falloff. Source ids in [ ] (section 4).

| Family (our ids) | Blades | Bokeh, cat-eye | Vignette WO | Distortion | Flare | Breathing | Sharpness falloff |
|---|---|---|---|---|---|---|---|
| Cooke S4/i (cooke-s4i) | 8 straight, "linear" iris DATASHEET [S2 rot. only, S33 snippet] | octagonal at most stops DESCRIBED [S32 snippet] | NOT FOUND (shading map exists, private) | NOT FOUND numeric; lens has calibrated map [S33] | star effect grows when stopped down DESCRIBED [S32 snippet]; veiling picks up source colour DESCRIBED (S4 FF/i) | "a little" DESCRIBED [S32 snippet] | NOT FOUND |
| Cooke S7/i (cooke-s7i) | 9 linear DATASHEET (retail) [S33]; stays rounder stopped down DESCRIBED [S5] | smooth, rounded; round when stopped down DESCRIBED [S5,S33] | better than S4 on big sensors, unquantified DESCRIBED [S5] | NOT FOUND (map in metadata) | controlled, "pleasing" DESCRIBED [S5] | minimal DESCRIBED [S5] | very little; field score 100-140 vs centre 200 MEASURED(score) [S5]; moderate CA 25/32mm, SA+CA 50/75mm cleaning near T2.8 DESCRIBED [S5] |
| Cooke Panchro/i Classic (cooke-panchro-i-*) | 9 linear DATASHEET (retail) [S33] | NOT FOUND for Classic; original Speed Panchro: cat-eye/"donut" DESCRIBED [S12,S33] | Speed Panchro wide: vignette strong on full frame, warm centre/cool dark corners DESCRIBED [S12] | Speed Panchro wide: gentle barrel DESCRIBED [S12] | Classic: NOT FOUND | NOT FOUND | NOT FOUND |
| Cooke Anamorphic/i, SF (cooke-anamorphic-i-*) | 11 DATASHEET (retail) [S39 snippet] | oval 2:1, varies with focal length DESCRIBED [S8,S39] | NOT FOUND | moderate barrel+pincushion mix, strong on wide DESCRIBED [S8] | SF: larger blue streaks DESCRIBED [S8]; standard: smaller | heavy-moderate on wides, moderate on longer DESCRIBED [S8] | centre sharp; wide corners soften; field curvature deliberately relaxed DESCRIBED [S8]; contrast 0.49-0.73 at T2.3 (see 2) MEASURED(score) |
| ARRI/Zeiss Master Prime (zeiss-master-prime) | >=9 DATASHEET [S30 snippet]; round highlights claimed | soft, pleasing DESCRIBED [S7] | very even to the edges, even at T1.3 DESCRIBED [S7]; "no falloff figure" | "little to none" DESCRIBED [S7,S30] | "barely flares" DESCRIBED [S7] | none: floating group DATASHEET [S30] | holds across T-stops DESCRIBED [S7] |
| ARRI/Zeiss Master Anamorphic (arri-zeiss-master-anamorphic) | 15 DATASHEET [S1] | oval, uniformly lit DATASHEET [S1]; ovals can point at top/bottom in parts of frame DESCRIBED [S9]; blur 40 x 20 vs 35 x 35 (2:1) MEASURED(informal) [S22] | none/“no visible performance drop at corners” DATASHEET claim [S1]; not measured | minimal; least of anamorphics tested DATASHEET/DESCRIBED [S1,S9] | blue streak only when strong light hits front; subtle DESCRIBED [S9,S30]; replaceable flare sets exist [S29] | "virtually none" DATASHEET [S1] | edge to edge DESCRIBED [S9]; contrast 0.53-0.88 at T1.9 MEASURED(score) [S9] |
| Zeiss Supreme (zeiss-supreme-prime) | NOT FOUND (Zeiss page silent) | "elegant", smooth transition DATASHEET prose [S3,S14] | NOT FOUND (private shading data) | NOT FOUND | contained, milky, resists flare DESCRIBED [S14] | NOT FOUND | field 100 (21-50mm), 70 (85mm) WFO vs centre 200 MEASURED(score) [S14]; slight CA 85mm clears ~T5.6 |
| Zeiss CP.3 (zeiss-cp3) | 14 (one retailer says 15) DATASHEET conflict [S38 snippet] | NOT FOUND | NOT FOUND | lines straight, apparent on wide when moving DESCRIBED [S38 snippet] | strong flare resistance DESCRIBED [S38 snippet] | NOT FOUND | field scores 50-140 vs centre 140-200 MEASURED(score) [S15]; CA at 85mm to ~T4 |
| ARRI Signature (arri-signature-prime) | NOT FOUND | trimmed (cat-eye) wide open, round clean by T2.8; smoothest of 3 tested DESCRIBED [S22] | "some vignetting" at 75mm T2 seen via cat-eye, no stop value DESCRIBED [S27] | NOT FOUND | NOT FOUND | none to minimal DESCRIBED [S17,S27] | uniform contrast/resolution DESCRIBED [S17] |
| Leitz Summilux-C / Summicron-C / Thalia | NOT FOUND (Summilux-C datasheet 403) | Thalia: round, consistent DESCRIBED [S16] | NOT FOUND | Thalia: little to none DESCRIBED [S16] | NOT FOUND | NOT FOUND | NOT FOUND |
| Angenieux Optimo zooms (angenieux-optimo-*) | NOT FOUND | rear-anamorphic Optimo: round, not oval DESCRIBED [S20] | NOT FOUND | rear-anamorphic: mild pincushion, concave edges DESCRIBED [S20]; spherical zooms: NOT FOUND | anamorphic zoom: subtle, blue-tinted horizontal streaks DESCRIBED [S20] | anamorphic zoom: very low DESCRIBED [S20]; 24-290 "minimal" marketing [snippet] | field curvature well controlled DESCRIBED [S20]; contrast 0.44-0.57 at max ap. MEASURED(score) |
| Fujinon Premista (fujinon-premista) | 13 DATASHEET [S34 snippet] | NOT FOUND | NOT FOUND (shading map) | NOT FOUND | NOT FOUND | "minimal" DATASHEET prose [S34 snippet] | "high MTF corner to corner" marketing | 
| Atlas Orion 2x (atlas-orion-2x) | 14 DATASHEET/DESCRIBED [S6] | oval at any T, stays oval across most of frame [S6]; 65mm very cat-eye wide open, better at T4 [S42 snippet] | NOT FOUND | barrel, strong on wides; 65/100 minimal; reviewers disagree DESCRIBED [S6,S42 snippet] | standard: strong blue/purple streaks + warm orbs [S6]; Silver Edition: neutral, takes source colour [S42 snippet] | low for anamorphic [S6]; one reviewer ~5% FOV change infinity vs min focus DESCRIBED (number, informal) [S42 snippet] | sharp WFO, fairly sharp edges; contrast 0.40 WFO, 0.56 at T4 (65mm) MEASURED(score) [S6] |
| Atlas Mercury 1.5x (atlas-mercury-1.5x) | NOT FOUND | oval bokeh claimed (maker) DESCRIBED [snippet] | NOT FOUND | "pleasant barrel" (maker) | golden streaks (maker) | strong; 36mm most; 27mm lower DESCRIBED [snippet] | NOT FOUND |
| Hawk V-Lite 2x / 1.3x / Vintage74 (hawk-v-lite-*) | NOT FOUND | oval via "iris shaping" claim; unclear which series DESCRIBED [S41] | NOT FOUND | Vintage74 edges soft/classic wide open DESCRIBED [S10] | Vintage74 flares easily, rainbow/halo [S10]; 2x V-Lite modern coating, flare not quantified | "no breathing" (maker) vs "heavier breathing" (ShareGrid) CONFLICT [S10,S41] | Vintage74 wides: top/bottom focus falloff DESCRIBED; contrast 0.39-0.75 WFO MEASURED(score) [S10] |
| Hawk C-Series 2x (hawk-c-series-2x) | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND |
| Panavision C/E/Primo anamorphic; Auto-Panatar | Primo anamorphic: linear irises DATASHEET [S31 snippet]; others NOT FOUND | oval, near-perfect even to edges (Auto-Panatar) DESCRIBED [S21] | exposure fairly consistent across frame (Auto-Panatar) DESCRIBED [S21] | E series: mild barrel on wides DESCRIBED [snippet]; Auto-Panatar "lovely" unquantified | bold streaks; warm (Auto-Panatar) [S21]; Primo anamorphic: blue, low veiling DATASHEET prose [S31]; classic purplish-blue line [S23] | very low (astigmatic groups) DESCRIBED [S21] | similar or better than most vintage sets DESCRIBED [S21] |
| Panavision Primo 65 (spherical) | NOT FOUND | round, subtle cat-eye toward edges DATASHEET prose [S31 snippet] | even field illumination, no figure | negligible, no figure | multiband cascade flare, not heavy [S31 snippet] | NOT FOUND | NOT FOUND |
| Sigma Cine FF High Speed (sigma-cine-ff-high-speed) | 9, rounded DATASHEET (retail) [S33 snippet] | NOT FOUND | datasheet has chart (not machine-readable); see 5 | datasheet chart only | green flares/ghosts from coatings DESCRIBED [S11] | NOT FOUND | field 50 (20mm) to 140 (50/85mm) WFO vs centre 200 MEASURED(score) [S11]; CA well controlled |
| Canon CN-E (canon-cn-e-primes) | 11 (replaced original 8) DESCRIBED [S19] | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | steep drop WFO DESCRIBED; significant CA at 35/50/85mm [S19] |
| Canon K35 (vintage; not in our table) | 15 DESCRIBED [S13] | bulls-eye/onion rings; circular when stopped down DESCRIBED [S13] | NOT FOUND | NOT FOUND | large flares and ghosts, amber/magenta; 85mm halo wraparound DESCRIBED [S13] | NOT FOUND | centre sharp, soft corners; noticeable falloff DESCRIBED [S13] |
| Tokina Vista (tokina-vista) | 9 on 29mm only DESCRIBED [snippet] | creamy; cat-eye WFO DESCRIBED [S18] | well controlled, little falloff to 46.7mm circle DESCRIBED [S18]; 50mm T1.5 not even wider than T4 DESCRIBED [S43 snippet] | minimal DESCRIBED [S18] | soft, diffused WFO; grows off-axis, edge flare outside the circle [S18] | ~2% at 18mm, <1% at 50-135mm DESCRIBED w/ numbers [S18] | field 35-140 WFO vs centre 140-200 MEASURED(score) [S18] |
| Laowa Nanomorph 1.5x (laowa-nanomorph-lf-1.5x) | NOT FOUND | oval; blue/amber/silver flare options DESCRIBED [snippet] | S35 versions: tight image circle; LF: NOT FOUND | NOT FOUND | blue/amber/silver | constant squeeze, no mumps (maker) | NOT FOUND |
| Laowa Proteus 2x (laowa-proteus-2x) | 10 DATASHEET/DESCRIBED [S36 snippet] | oval, 2x thin/long | wides vignette open-gate only; gone at 2.39:1 DESCRIBED [S36 snippet] | minimal pincushion (zooms) DESCRIBED [S36 snippet] | amber/blue/silver | "low" (maker) | NOT FOUND |
| Sirui Venus / Saturn 1.6x | Saturn 10 DATASHEET [S37 snippet] | oval; Saturn more elongated than Venus at 50/75mm DESCRIBED [S37 snippet] | Saturn: only very light in corners WFO DESCRIBED [S37 snippet] | slight (50mm Venus) | spot flares at 50mm; Saturn neutral coat washes out more [S37 snippet] | Venus 50mm: listed as con; Venus 135mm better than most anamorphics DESCRIBED | NOT FOUND |
| DZOFilm Arcana / Pavo / Vespid | Arcana 14, oval-shaped aperture to mimic 2x look DESCRIBED [S35]; others NOT FOUND | Arcana: see left | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND |
| NiSi Athena | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | negligible DESCRIBED [S44] | NOT FOUND |
| Blazar, Vazen, SLR Magic, Samyang Xeen, Meike, Sirui Jupiter/Nightwalker, Ultra Panatar II | NOT FOUND | NOT FOUND | NOT FOUND | NOT FOUND | SLR Magic prototype uncoated: flare matches source colour DESCRIBED [snippet]; Xeen: warm, less blue transmission MEASURED(relative) [S24] | NOT FOUND | Xeen 35: lowest centre MTF, strong outer-third, large copy variation MEASURED [S28] |

---
## 2. Per-family detail (what each source actually says)

**Cooke S4/i.** Spec sheet [S2] gives T2-T22 range, iris scale rotation 91-96 deg per lens, 30 mm coverage, no blade count, no distortion/shading numbers. Retail listings (search snippet, S33) say 8-leaf linear iris. A third-party review of the older S4 said octagonal highlights at most apertures and a stronger star effect stopped down [S32, snippet]. The 2026 S4 FF/i is a different lens: 9 curved blades, circular wide open with cat-eye toward edges, layered flare coloured by the source (Cooke wording) [S32, snippet].

**Cooke S7/i.** ShareGrid [S5]: iris "more circular when stopped down" than S4/i; sharp corner to corner; projection field scores 100-140 vs centre 200; breathing minimal; moderate CA at 25/32mm, moderate SA+CA at 50/75mm clearing about T2.8. Relative illumination said to beat S4 (no number).

**Cooke Anamorphic/i (SF).** [S8] Contrast scores (0.01-1.00, ShareGrid projection room): 32mm 0.68@T2.3 (opt T5.6 0.77); 50mm 0.49 (opt T5.0 0.51); 75mm 0.73 (opt 0.51 at T5.6); 100mm 0.60 (opt 0.63). Interpretation for rendering: wide-open veiling contrast loss is real but modest; corners soft on wides, CA none noticeable. Oval ratio "2:1" per retail; blade count 11 (retail snippet).

**Zeiss Master Prime / Master Anamorphic / Supreme / CP.3 / Signature.** Master Anamorphic datasheet [S1] (ARRI, 2016): 15 blades, oval uniformly lit highlights, "no visible performance drop at the corners", virtually no breathing, no mumps, T1.9 usable at any focal length; no numeric distortion or illumination. ARRI sells flare sets (replaceable coated front/rear elements) [S29]. A projection test [S9] found blue streaks only when strong light hits the front element. Informal comparison [S22]: Master Anamorphic 40mm bokeh measured about 40 x 20 mm vs 35 x 35 for the spherical Ultra Prime at the same setup; Signature smoothest with trimmed highlights wide open, round by T2.8. Master Prime breathing eliminated by Dual Floating Elements (Zeiss page) [S30]. Supreme/CP.3 share Zeiss eXtended Data (shading + distortion per lens) but values are not published [S3,S4].

**Leitz / Panavision / Angenieux.** Little data (table). Rear-anamorphic Optimo gives round bokeh and pincushion, unlike front-anamorphic oval + barrel [S20]. ASC test [S23]: front anamorph gave oval bokeh; rear-anamorph zoom gave rectangular, near-spherical bokeh with T4.5 max aperture.

**Atlas Orion.** [S6] 14 blades, oval at any T-stop, strong blue/purple plus warm orbs flares, excess distortion and focus falloff noted pre-production by Duclos, contrast 0.40 WFO / 0.56 at T4. Reviewers disagree on distortion (minimal on 65/100mm; heavy barrel on wides) [S42 snippet].

**Vintage / character.** Speed Panchro [S12]: strong vignette on full frame, warm centre cool corners, cat-eye/"whirling" bokeh, built-in glow wide open, low contrast. K35 [S13]: 15 blades, onion/bulls-eye rings, big flares with ghosts, soft corners, CA throughout. Lens Rentals spectrometry [S24]: relative transmission of CN-E (slightly less blue/violet), Xeen (warmer), Sigma (like Canon, slightly more red), Zeiss CP.2/3 (flat, tiny warm tint), Veydra (slightly green), Cine-Xenar (warmer): differences are slight; no percent values published.

**Bokeh physics sources.** Wikipedia Bokeh [S26]: out-of-focus points take the polygon shape of the blades when stopped down; 11-15 blade irises often claimed best; spherical aberration decides uniform vs bright-edged vs bright-centre discs. Wikipedia Vignetting [S25]: optical vignetting responds to aperture, often cured by stopping down 2-3 stops; natural vignetting follows cos^4 and is not cured by stopping down.

---
## 3. Machine-friendly data

Only DATASHEET (and a few MEASURED) values. `confidence` tags as above. Values from search snippets carry `"snippet": true`. All other numbers (see `described`) must not be treated as measurements.

```json
{
  "_meta": {"accessed": "2026-12-09", "note": "Few measured values exist publicly; use `derived` rules for computable behaviour"},
  "by_lens_id": {
    "arri-zeiss-master-anamorphic": {"blades": 15, "highlights": "oval uniformly lit", "breathing": "virtually none (claim)", "mumps": "none (claim)", "confidence": "DATASHEET", "src": "S1"},
    "zeiss-master-prime": {"blades_min": 9, "breathing": "eliminated by dual floating elements (claim)", "confidence": "DATASHEET", "snippet": true, "src": "S30"},
    "zeiss-cp3": {"blades": 14, "blades_alt_retailer": 15, "confidence": "DATASHEET", "snippet": true, "src": "S38"},
    "fujinon-premista": {"blades": 13, "confidence": "DATASHEET", "snippet": true, "src": "S34"},
    "cooke-s4i": {"blades": 8, "straight": true, "confidence": "DATASHEET", "snippet": true, "src": "S33"},
    "cooke-s7i": {"blades": 9, "linear_iris": true, "confidence": "DATASHEET", "snippet": true, "src": "S33"},
    "cooke-panchro-i-classic-s35": {"blades": 9, "linear_iris": true, "confidence": "DATASHEET", "snippet": true, "src": "S33"},
    "cooke-panchro-i-classic-ff": {"blades": 9, "linear_iris": true, "confidence": "DATASHEET", "snippet": true, "src": "S33"},
    "cooke-anamorphic-i-s35": {"blades": 11, "oval_ratio_claim": 2.0, "confidence": "DATASHEET", "snippet": true, "src": "S39"},
    "atlas-orion-2x": {"blades": 14, "confidence": "DATASHEET", "src": "S6"},
    "sigma-cine-ff-high-speed": {"blades": 9, "rounded": true, "confidence": "DATASHEET", "snippet": true, "src": "S33"},
    "laowa-proteus-2x": {"blades": 10, "confidence": "DATASHEET", "snippet": true, "src": "S36"},
    "sirui-saturn-1.6x": {"blades": 10, "confidence": "DATASHEET", "snippet": true, "src": "S37"},
    "dzofilm-arcana-1.5x": {"blades": 14, "oval_aperture_mimics_2x": true, "confidence": "DATASHEET", "snippet": true, "src": "S35"},
    "canon-cn-e-primes": {"blades": 11, "confidence": "DATASHEET", "src": "S19"}
  },
  "measured": {
    "master_anamorphic_40mm_blur_mm": {"h": 20, "v": 40, "spherical_ref_h_v": [35, 35], "setup": "Alexa LF, 40mm anamorphic vs 32mm Ultra Prime, same shot", "confidence": "MEASURED (informal)", "src": "S22"},
    "unnamed_lens_75mm_exposure_loss_infinity_to_6ft_stops": {"value": 0.5, "note": "lens not named in source; T2 and T4 tested", "confidence": "MEASURED (informal)", "src": "S27"},
    "unnamed_10to1_zoom_loss_at_long_end_stops": {"value": 0.67, "confidence": "MEASURED (informal)", "src": "S27"},
    "sharegrid_projection_contrast_0_to_1": {
      "cooke-anamorphic-i-sf": {"32": [0.68, "T2.3", 0.77, "T5.6"], "50": [0.49, "T2.3", 0.51, "T5.0"], "75": [0.73, "T2.3", 0.51, "T5.6"], "100": [0.60, "T2.3", 0.63, "T5.6"]},
      "arri-zeiss-master-anamorphic": {"35": [0.88, "T1.9", 0.89, "T5.6"], "50": [0.53, "T1.9", 0.55, "T5.2"], "75": [0.58, "T1.9", 0.43, "T6.3"], "100": [0.76, "T1.9", 0.65, "T5.6"]},
      "hawk-v-lite-vintage74-2x": {"28": [0.47, "WFO", 0.56, "T4"], "55": [0.75, "WFO", 0.88, "T4"], "80": [0.39, "WFO", 0.49, "T4"], "110": [0.39, "WFO", 0.43, "T4"]},
      "atlas-orion-2x": {"65": [0.40, "T2.0", 0.56, "T4"]},
      "_format": "[contrast at max aperture, its T-stop, contrast at optimum, optimum T]. Scale is ShareGrid's own 0.01-1.00 projection score; not MTF.",
      "confidence": "MEASURED", "src": ["S6", "S8", "S9", "S10"]
    },
    "sharegrid_field_vs_centre_score_wfo": {
      "_note": "centre is 200 everywhere; field score is relative sharpness across the frame, undefined scale, higher is better",
      "sigma-cine-ff-high-speed": {"20": 50, "24": 70, "35": 100, "50": 140, "85": 140},
      "tokina-vista": {"18": 140, "25": 140, "35": 35, "50": 100},
      "zeiss-supreme-prime": {"21-50": 100, "85": 70},
      "confidence": "MEASURED", "src": ["S11", "S14", "S18"]
    }
  },
  "derived": {
    "natural_vignette_cos4": {"15deg": {"rel": 0.87, "stops": -0.20}, "30deg": {"rel": 0.5625, "stops": -0.83}, "formula": "E = cos^4(theta); stops = 4*log2(cos(theta))", "src": ["S25"], "confidence": "DERIVED from sourced law"},
    "polygon_circumradius_over_inradius": {"formula": "1/cos(pi/N)", "N8": 1.082, "N9": 1.064, "N10": 1.051, "N11": 1.041, "N13": 1.029, "N14": 1.026, "N15": 1.022, "note": "straight-blade regular N-gon; tip-to-flat deviation shrinks quickly with N", "confidence": "DERIVED"},
    "anamorphic_oval_ratio": {"front_anamorphic": "squeeze factor (1.3, 1.5, 2.0 ...) in the in-focus-ish limit", "rear_anamorphic": "near 1 (round/rectangular)", "hybrid_designs": "iris-shaped to mimic 2:1 regardless of squeeze (Arcana 1.5x, Hawk 1.3x claims)", "src": ["S22", "S23", "S20", "S35", "S41"], "confidence": "MEASURED(informal)+DESCRIBED"}
  },
  "described": {
    "flare_colour": {
      "arri-zeiss-master-anamorphic": "blue streak, subtle, only on strong front light",
      "cooke-anamorphic-i-sf": "larger blue streaks than standard set, vintage-leaning",
      "atlas-orion-2x": "blue/purple streaks with warm orbs; Silver Edition neutral (takes source colour)",
      "hawk-v-lite-vintage74-2x": "rainbow/halo, flares easily",
      "panavision-primo-anamorphic": "blue streak, low veiling glare",
      "panavision-auto-panatar": "warm, bold, many reflections",
      "laowa-proteus-2x / nanomorph": "amber, blue or silver coating variants",
      "canon-k35 (vintage)": "amber/magenta, large ghosts, halo on 85mm",
      "sigma-cine-ff-high-speed": "green ghosts/flare",
      "zeiss-supreme-prime": "milky, contained, soft",
      "tokina-vista": "soft, diffused wide open, increases off-axis",
      "src": ["S9", "S8", "S6", "S10", "S31", "S21", "S36", "S13", "S11", "S14", "S18"]
    },
    "breathing_numbers": {
      "tokina-vista": {"18mm": "~2%", "50-135mm": "<1%", "src": "S18"},
      "atlas-orion-2x": {"fov_change_infinity_vs_min_focus": "~5% (one reviewer)", "src": "S42"}
    },
    "bokeh_notes": {
      "cooke-s4i": "octagonal at most stops",
      "cooke-s7i / s4-ff-i": "rounder; cat-eye toward edges wide open",
      "signature": "trimmed wide open, round by T2.8",
      "canon-k35": "onion rings, circular at all T-stops (15 blades)",
      "speed-panchro": "donut/cat-eye, swirl-like 'whirling'",
      "tokina-vista": "cat-eye wide open",
      "atlas-orion-65mm": "very cat-eye wide open, better at T4"
    }
  }
}
```

---
## 4. Sources (accessed 2026-12-09; terms: all linked pages are third-party copyrighted; only short paraphrases and numbers used here, no images/footage downloaded)

| Id | Title / page | URL | Notes |
|---|---|---|---|
| S1 | ARRI Master Anamorphic data sheets (hosted by Lens Rentals) | https://www.lensrentals.com/product-assets/78548f60-aafb-44d7-a3b7-56885aea23f3/master-anamorhic-data-sheets-data.pdf | Manufacturer datasheet, 2016. Read via local PDF text extract |
| S2 | Cooke S4/i Specification 110222 | https://cookeoptics.com/wp-content/uploads/2021/11/COOKE_S4i_Specification_110222.pdf | Manufacturer; no blade/falloff data |
| S3 | ZEISS Supreme Prime brochure (Lens Rentals copy) | https://www.lensrentals.com/product-assets/9f34e270-c1bc-4e54-977d-66c5aa20aa44/brochure-zeiss-supreme-prime-lenses.pdf | Manufacturer; qualitative; metadata incl. shading/distortion |
| S4 | ZEISS know-how: Lens illumination | https://www.zeiss.com/photonics-and-optics/en/cinematography/know-how-hub/lens-illumination.html | No numbers |
| S5 | ShareGrid: Cooke S7/i | https://www.sharegrid.com/lens-sets/cooke-s7-i | Rental-house test library, informal DP/tech comments + projection scores |
| S6 | ShareGrid: Atlas Orion | https://www.sharegrid.com/lens-sets/atlas-lens-co-orion-series-anamorphic | same |
| S7 | ShareGrid: ARRI/Zeiss Master Prime | https://www.sharegrid.com/lens-sets/arri-zeiss-master-prime | same |
| S8 | ShareGrid: Cooke Anamorphic/i Special Flare | https://www.sharegrid.com/lens-sets/cooke-anamorphic-i-special-flare | same |
| S9 | ShareGrid: ARRI/Zeiss Master Anamorphic | https://www.sharegrid.com/lens-sets/arri-zeiss-master-anamorphic | same |
| S10 | ShareGrid: Hawk V-Lite Vintage '74 | https://www.sharegrid.com/lens-sets/hawk-v-lite-vintage-74-anamorphic | same |
| S11 | ShareGrid: Sigma FF High Speed | https://www.sharegrid.com/lens-sets/sigma-ff-high-speed | same |
| S12 | ShareGrid: Cooke Speed Panchro | https://www.sharegrid.com/lens-sets/cooke-speed-panchro | same |
| S13 | ShareGrid: Canon K35 (TLS rehouse) | https://www.sharegrid.com/lens-sets/canon-k35-rehoused-by-tls | same |
| S14 | ShareGrid: Zeiss Supreme | https://www.sharegrid.com/lens-sets/zeiss-supreme | same |
| S15 | ShareGrid: Zeiss CP.3 | https://www.sharegrid.com/lens-sets/zeiss-cp-3 | same |
| S16 | ShareGrid: Leitz Thalia | https://www.sharegrid.com/lens-sets/leitz-thalia | same |
| S17 | ShareGrid: ARRI Signature | https://www.sharegrid.com/lens-sets/arri-signature | same |
| S18 | ShareGrid: Tokina Vista | https://www.sharegrid.com/lens-sets/tokina-vista | same; breathing/illumination text of unknown origin (possibly manufacturer) |
| S19 | ShareGrid: Canon CN-E | https://www.sharegrid.com/lens-sets/canon-cn-e | same |
| S20 | ShareGrid: Angenieux Optimo Anamorphic Zoom | https://www.sharegrid.com/lens-sets/angenieux-optimo-anamorphic-zoom | same (44-440 rear anamorphic) |
| S21 | ShareGrid: Panavision Auto-Panatar | https://www.sharegrid.com/lens-sets/panavision-auto-panatar-anamorphic | same |
| S22 | ProVideo Coalition: Three Lenses, a look at bokeh, depth of field and geometry | https://www.provideocoalition.com/three-lenses-a-look-at-bokeh-depth-of-field-and-geometry/ | Informal side-by-side on Alexa LF |
| S23 | ASC: Practical Optics 3, Introduction to Anamorphic | https://theasc.com/blog/the-film-book/practical-optics-3-introduction-to-anamorphic | Front vs rear anamorphic, Primo blue line |
| S24 | Lens Rentals: Looking at Cine Lens Color Shifts Using Spectrometry (2018) | https://www.lensrentals.com/blog/2018/04/looking-at-cine-lens-color-shifts-using-spectrometry/ | Relative spectra only |
| S25 | Wikipedia: Vignetting | https://en.wikipedia.org/wiki/Vignetting | CC BY-SA; cos^4, optical vs natural |
| S26 | Wikipedia: Bokeh | https://en.wikipedia.org/wiki/Bokeh | CC BY-SA |
| S27 | ProVideo Coalition: Focus Ramping, When T-Stops Go Bad | https://www.provideocoalition.com/?p=92115 | Informal tests; one unnamed lens |
| S28 | Lens Rentals: Cine Lens Comparison, 35mm Full-Frame Primes (2017) | https://www.lensrentals.com/blog/2017/08/cine-lens-comparison-35mm-full-frame-primes/ | MTF only; confirms no illumination/distortion/bokeh measurement; author says breathing cannot be benched |
| S29 | ARRI Flare Sets | https://www.arri.com/lenses/flaresets | Manufacturer |
| S30 | Zeiss Master Prime page; Master Anamorphic page | https://www.zeiss.com/consumer-products/int/cinematography/master-prime-lenses.html ; https://www.zeiss.com/consumer-products/int/cinematography/master-anamorphic-lenses.html | Manufacturer; ">=9 leaves" from ARRI brochure via search snippet (afcinema.com brochure) |
| S31 | Panavision: Primo 65, Primo Anamorphic product pages | https://www.panavision.com/camera-and-optics/optics/product-detail/65p-primo-65 ; https://www.panavision.com/products/primo-anamorphic-prime-lenses | Snippet only |
| S32 | Newsshooter / PetaPixel: Cooke S4 FF/i (2026-10) | https://www.newsshooter.com/2026/10/20/cooke-s4-ff-i/ ; https://petapixel.com/2026/10/22/cooke-brings-its-legendary-s4-i-s35-lenses-to-full-frame-cinema-cameras/ | 403 on direct fetch; snippet only |
| S33 | Retail listings (B&H/Adorama) Cooke S4/i, S7/i, Panchro/i, Sigma 14mm | e.g. https://www.adorama.com/coe75.html ; https://www.adorama.com/coke760.html ; https://www.adorama.com/coepcff27m.html ; https://crkphotoimaging.com.au/products/00zsg14t2cl | Retail spec copy, snippet only |
| S34 | Fujifilm Premista pages / AbelCine listing | https://www.fujifilm.com/us/en/business/cine-and-broadcast/cine-lens/premista ; https://abelcine.com/buy/lenses-accessories/fujinon-premista-28-100mm-t29-full-format-zoom-pl-mount | Snippet only |
| S35 | Fstoppers: DZOFilm Arcana review | https://fstoppers.com/originals/dive-anamorphic-world-dzofilm-arcana-series-lenses-903082 | Snippet only |
| S36 | Newsshooter / Digital Camera World: Laowa Proteus reviews | https://www.newsshooter.com/2023/07/02/laowa-proteus-2x-anamorphic-series-review/ ; https://www.digitalcameraworld.com/cameras/lenses/laowa-proteus-2x-26-45mm-and-45-85mm-t2-9-anamorphic-cine-lens-review | Snippet only |
| S37 | DIY Photography / CineD: Sirui Saturn and Venus | https://www.diyphotography.net/the-smallest-full-frame-anamorphic-ever-sirui-saturn-review/ ; https://cined.com/sirui-saturn-50mm-and-75mm-t2-9-1-6x-anamorphic-review-with-sample-footage-shot-on-nikon-z-9 | Snippet only |
| S38 | Wolfcrow: First impressions, Zeiss CP.3 | https://wolfcrow.com/first-impressions-zeiss-cp-3-primes-and-lwz-3-21-100mm-zoom/ | Snippet only |
| S39 | Hot Rod Cameras listing, Cooke Anamorphic/i SF 50mm | https://hotrodcameras.com/collections/cooke/products/cooke-50mm-anamorphic-i-lens-t2-3-sf | Retail; snippet only |
| S41 | Camaleon Rental: Hawk V-Lite 2x vs Vintage 74 | https://www.camaleonrental.com/gb/blog/comparison-guide-hawk-v-lite-2x-vs-vintage-74-13x-anamorphic.html | Snippet only |
| S42 | CVP Atlas Orion review; Wolfcrow Orion experience; other Orion reviews | https://blog.cvp.com/2018/08/16/atlas-orion-anamorphic-lens-review/ ; https://wolfcrow.com/my-experience-with-atlas-orion-anamorphic-lenses/ | Snippet only; 5% breathing number is one reviewer |
| S43 | ProVideo Coalition: Quick look, Tokina Cinema Vista 50mm T1.5 | https://www.provideocoalition.com/quick-look-tokina-cinema-vista-50mm-t1-5/ | Snippet only |
| S44 | Adorama: NiSi Athena optical performance | https://www.adorama.com/alc/nisi-athena-prime-optical-performance | Opened; qualitative |

(Source ids skip S40: Kasson, "Bokeh: can you see cat's eyes", https://blog.kasson.com/the-last-word/bokeh-can-you-see-cats-eyes, returned 403; only a search snippet, which says stopping a Nikon lens to f/2.8 nearly removes the effect. Treated as unverified and not used in tables.)

Terms: no source required login; Cinelenswiki and Leitz Cine pages were empty/404; Cooke S4 FF/i article, Summilux-C data sheet (afcinema) and Kasson returned 403/404 and were skipped, per instructions.

---
## 5. Physical rules we can compute (with grounding)

**(a) Disc = aperture polygon, with cat-eye at the corners.** Out-of-focus points take the shape of the iris opening when stopped down [S26]. A straight-blade iris is a regular N-gon; the tip-to-flat radius ratio is 1/cos(pi/N), table in section 3. N=8 is visibly octagonal; N>=14 is within about 2.6% of a circle, which matches reports of K35 (15) staying circular at all stops [S13] and Master Anamorphic (15) "smooth iris shape" [S1]. Rounded/curved blades (Cooke S4 FF/i, S7/i, CP.2/3 claims) stay circular longer. Cat-eye: off-axis, the entrance pupil is clipped by front and rear element rims; the highlight is the intersection of two circles shifted by roughly (distance between limiting rims) x tan(field angle), and it narrows toward the corner [S25, S22 for Signature]. Stopping down removes it once the iris opening fits inside the lens-shaped overlap, typically 1-3 stops for ordinary designs [S25 says 2-3 stops]; Tokina and Signature are described as cat-eye wide open and cleaner by T2.8-T4 [S18, S22, S42].
Natural vignetting is separate: cos^4 of the field angle, not cured by stopping down [S25]. Examples (derived): 15 deg off-axis = 0.87 (-0.20 stop); 30 deg = 0.56 (-0.83 stop). Real cine lenses are retrofocus designs and deviate from the pure law; no source gives measured stops for any cine lens in our list.

**(b) Anamorphic discs.** Front-anamorphic lenses stretch out-of-focus highlights vertically by about the squeeze factor: informal measurement 40 x 20 vs 35 x 35 mm for a 2x lens [S22]. ASC test: stretch grows with defocus and focus shifts can change the oval/circle appearance [S23]. Rear-anamorphic designs (Optimo anamorphic zooms, ALZ series) give near-round or rectangular discs [S20, S23]. Hybrids (Arcana 1.5x, Hawk 1.3x claims) shape the iris to imitate a 2:1 oval, so oval ratio is not equal to squeeze there [S35, S41]. For lens-specific Cooke/Atlas oval ratio we only have the 2:1 claim (retail), not measurements.

**(c) Flare colour vs coating family** (weak evidence; descriptive only). Modern multi-coated front-anamorphic designs: blue streak (Master Anamorphic [S9], Cooke Anamorphic/i SF [S8], Primo anamorphic [S31], Orion standard [S6]). Vintage coatings: warm/amber, large ghosts (K35 [S13], Auto-Panatar warm [S21], Vintage74 rainbow/halo [S10]). Neutral/"silver"/uncoated variants: flare takes the source colour (Orion Silver [S42], Laowa silver [S36], SLR Magic uncoated prototype [snippet]). Sigma green flare is attributed to greenish coatings [S11]. Mechanism: coating plus elements plus iris interaction per ASC [snippet of S23 related page]; a 2005 Vantage note attributes blue flare to construction and coating. No source ties a given colour to a specific coating recipe.

**(d) F-number where blades show.** No published universal value. Evidence: octagonal at "most settings" for 8 straight blades (S4) [S32]; wide open the iris is fully retracted so the disc is circular (and cat-eye at edges) and polygon shape appears roughly 1 stop down for straight blades [S26 example of 8-blade smooth at f/1.8, polygonal slightly closed]; rounded/many-blade irises stay circular to about T2.8-T4 [S22, S5]. Use as a rule of thumb, not data: shape appears about one stop below max aperture for N<=9 straight, about two stops or never (to T4+) for N>=14 or rounded blades.

---
## 6. What could not be found

- Vignette in stops (corner, wide open, T and focal) for every family: NOT FOUND. Only qualitative: Tokina very little falloff to 46.7 mm circle, Master Prime very even, Saturn very light, Speed Panchro intense on full frame, Sirui Vision 15mm and Zhong Yi 35mm T1 strong (not our lenses).
- Distortion %: NOT FOUND for all cine lenses in the list. Sigma technical specification v2.2 (sigma-imaging.se PDF, 405 on fetch) has a chart not machine-readable here; Fujifilm/Zeiss/Cooke keep distortion in metadata maps.
- Breathing %: only Tokina (18mm ~2%, 50-135mm <1%) and one informal Orion ~5% figure; Master Prime/Anamorphic and Premista are claims without numbers; Lens Rentals says it cannot bench-measure breathing.
- Blade count NOT FOUND: Zeiss Supreme, Master Prime exact, Signature, Leitz (Summilux-C, Summicron-C, Thalia), Angenieux zooms, Hawk series, Panavision primes, Atlas Mercury, Nanomorph, Vespid, Pavo, Blazar, Vazen, SLR Magic, Xeen, NiSi, Meike, Jupiter/Nightwalker, Ultra Panatar, Cooke S4/i official.
- No family has measured cat-eye extent or measured flare colour/size; all flare data is prose.
- Not covered (no or empty source): Hawk C-Series, Hawk V-Plus/65, Leitz Summilux-C/Summicron-C datasheets (403), Sigma datasheet curves, Canon CN-E datasheets, Duclos Lenses pages (search returned no lens-test data), Cinelenswiki (stub pages).
