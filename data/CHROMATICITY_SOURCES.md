# Chromaticity / spectral sources for a wide-gamut renderer

Research log, 2026-12-10. Nothing here is written into fixture/modifier JSON. No files were downloaded for this task.
Method limits: web search + page fetch only. Fetched PDFs came back as compressed streams, so printed values inside them
were NOT read ("not verified" below). Search-engine summaries are secondary and must be re-checked against the primary page.
No 403/429/SSL block was hit; one fetch (ret.de SkyPanel S60-C sheet) timed out and was not retried.

Column "Usable" = for the renderer today: yes / no / needs permission / unverified.

## 1. LED fixtures

| Item | What is published | URL | Accessed | Licence / terms | Usable |
|---|---|---|---|---|---|
| ARRI SkyPanel (classic, RGBW) | FAQ: six colour modes incl. x,y; says primaries lie on the spectral locus (no coordinates given). Photometrics PDF (already in data/catalogs) is beam data; no emitter xy found in it (text not extracted). No SPD file listed on the S60-C downloads page (GDTF, DMX specs, gel charts only). | https://www.arri.com/en/lighting/led/skypanel/skypanel-faq ; https://www.arri.com/resource/blob/242094/02c92695933016dd0c957f4c24c5e743/arri-skypanel-photometrics-overview-data.pdf ; https://arri.com/en/lighting/led-spotlights/discontinued/s60-c/complete-downloads | 2026-12-10 | ARRI web terms, no data licence stated | no (no emitter xy) |
| ARRI SkyPanel X (RGBACL) | A third-party French data sheet is said to list SPD, SSI, TM-30 (values not read). | https://cst.fr/wp-content/uploads/2024/07/JTL_6_ARRI_SKYPANEL_PR_09.pdf | 2026-12-10 | distributor copy, unclear | unverified |
| ARRI Photometrics app | Data sheets point to an ARRI app for photometrics of all fixtures; contents not inspected. | ARRI data sheets (see above) | 2026-12-10 | app terms | needs permission |
| Aputure NOVA II 1x1 | Data sheet (2 slides) said by search summary to state TM-30 Rf 95 / Rg 100, CRI/TLCI >= 95, 7-diode engine. Values not read from the PDF. Press repeats Rf 95 / Rg 100 for NOVA 9 and STORM 700x (manufacturer claims). No xy or SPD found. | https://mediagear.ee/wp-content/uploads/2026/03/Aputure_NOVA_II_1x1_Data_Sheet_2025-12-08a.pdf (distributor copy) | 2026-12-10 | unclear | no (scalar only) |
| Aputure LS 300d II manual (already in data/catalogs) | Grep for TM-30/CIE/spectrum could not run (no PDF text tool). | docs.aputure.com (see DOWNLOADS.md) | 2026-12-10 | per Aputure | unverified |
| Nanlite / Nanlux | Evoke 150C review reports TM-30 Rf/Rg 96/100 (reviewer measurement) and a spectrum comparison vs Aputure STORM 80c. No official xy/SPD found; catalogues in data/catalogs not text-searched. | https://www.newsshooter.com/2025/10/08/nanlux-evoke-150c-revnanlux-evoke-150c-reviewiew/ | 2026-12-10 | review, copyright NewsShooter | no |
| Godox | No xy/SPD search hit; catalogues in data/catalogs not text-searched. | n/a | 2026-12-10 | n/a | no |
| Astera Titan Tube | Datasheet V4 (PDF dated 2026-02-13) exists; values not readable by my fetch. Mossled lists spectrometer reports for Titan at 3200 K and 5500 K full power (not opened). | https://astera-led.com/goto/titan_tube_datasheet ; https://www.mossled.com/products/titan-tube | 2026-12-10 | manufacturer / retailer, unclear | unverified, worth a manual look |
| Litepanels Astra | Datasheet: CRI 97, TLCI 98. Independent LMU test measured CCT/CRI at 3 m. No SPD/xy. | https://goknight.com/content/documentation/astra-datasheet%20(1).pdf ; https://cinematography.net/2024-LMU-tests/light_measurements.html | 2026-12-10 | per source | no |
| Kino Flo Mimik 120 | Cutsheet and "Photometrics" section on product page; no SPD/xy seen. Five emitters driven from RGB video. | https://kinoflo.com/mimik-120/ | 2026-12-10 | Kino Flo | unverified |
| Kino Flo Celeb IKON 12 | Per-config photometric reports (Chauvet PD Optics lab, LM-63-2002) with CRI 98.3, TLCI 99, TM-30 Rf 96.8 (5600 K bare). Scalars only, different fixture from ours. | https://kinoflo.com/wp-content/uploads/2026/03/CELEB-IKON-12-Bare-Optics-5600K.pdf | 2026-12-10 | Kino Flo | no |
| Independent measurements | LMU 2024 table: measured Rf/Rg, CCT, CRI for several Aputure, Litepanels etc. at 3 m. Scalars. | https://cinematography.net/2024-LMU-tests/light_measurements.html | 2026-12-10 | site copyright, unclear | no (cross-check only) |

Conclusion for LEDs: no manufacturer was found publishing per-emitter CIE xy. Published data is scalar (CCT, CRI, TLCI, TM-30 Rf/Rg).
SPD plots are in some datasheets (Astera, SkyPanel X, Kino Flo reports) as images; using them means digitising, which needs permission.

## 2. Gels

| Item | What is published | URL | Accessed | Licence / terms | Usable |
|---|---|---|---|---|---|
| Lee Filters (Panavision) | Colour-details page: per-filter pages (links not opened; one guessed URL was 404), swatch PDF export needs name+email (not done: no accounts). Spectral curves / xy not visible on the index page. | https://leefilters.com/lighting/colour-details.html | 2026-12-10 | site terms on panavision.com; no data licence | needs permission |
| Rosco (Roscolux, E-Colour) | Swatchbook has SED curves per filter (printed). Colour filter guide PDFs explain SED. No CSV found. Retail pages give one overall transmission % only. | https://emea.rosco.com/sites/default/files/content/resource/2016-10/RoscoUKFilterFacts_nov09.pdf ; https://au.rosco.com/sites/default/files/content/resource/2016-08/RoscoUKColourFilterGuide10.pdf | 2026-12-10 | (c) Rosco | needs permission |
| R package photobiologyFilters (Aphalo) | Spectral transmittance tables, 1 nm, for Lee, Rosco, Formmatt gels (some measured by the author, some digitised from catalogues; the README says data were reprocessed and are not official specs). Lee set cites the Lee colour-details page as origin. Code is GPL >= 2; the README gives no separate data licence. Codes and wavelength range not verified. | https://cran.r-project.org/web/packages/photobiologyFilters/readme/README.html ; https://www.rdocumentation.org/packages/photobiologyFilters/versions/0.4.4/topics/lee ; https://github.com/aphalo/photobiologyFilters | 2026-12-10 | GPL-2+ code; data licence unclear, underlying curves belong to Lee/Rosco | needs permission (best lead; ask author) |

## 3. Cameras (notes only, nothing downloaded)

| Item | What is published | URL | Accessed | Licence / terms | Usable |
|---|---|---|---|---|---|
| ARRI | ARRI states its colour science is released as SMPTE RDD 30:2014 and RDD 31:2014 (purchase/terms via SMPTE). ARRI Wide Gamut 3/4 + LogC3/4 named in the Color FAQ; no sensor spectral sensitivity and no primaries printed on that page. Colour processing white paper (third-party host). | https://www.arri.com/en/learn-help/technology/image-processing ; https://arri.com/en/learn-help/learn-help-camera-system/image-science/color-faq ; https://www.samys.com/images/pdf/ALEXA-Color-Processing-White-Paper.pdf | 2026-12-10 | SMPTE / ARRI | no (sensitivities not public) |
| Open Film Tools (HdM Stuttgart) | Estimated (not manufacturer) spectral response of Alexa and others from measurements. | https://www.hdm-stuttgart.de/open-film-tools/en/publications/Presentation.pdf | 2026-12-10 | not checked | needs permission |
| RED, Sony | Not searched in this pass; their gamut primaries (REDWideGamutRGB, S-Gamut3) are already the kind of data in data/color/gamuts.json. White papers/SDKs not downloaded. | n/a | n/a | n/a | n/a |

## Recommendation

Wide gamut is feasible only in a limited form with public data today.
1. Switch the renderer working space to a wide RGB (e.g. linear Rec.2020 or ACES AP1) first: it is a matrix change and needs no new data. Existing HSI/CCT/gel colours remain in Rec.709 and are converted in; that alone adds no new colours.
2. For fixtures, the only usable published data is scalar. Real saturated emitter colours need per-emitter xy that no manufacturer was found to publish. Best next step: write to ARRI (SkyPanel RGBW primaries) and Astera, or digitise printed SPD plots with permission; or measure with a spectrometer.
3. For gels, photobiologyFilters is the quickest route to spectral curves (compute xy under an illuminant). Needs a licence answer from the author and, ideally, Lee/Rosco consent. Do not ship the data before that.
4. Keep every derived number labelled DERIVED/ASSUMED per project convention.
