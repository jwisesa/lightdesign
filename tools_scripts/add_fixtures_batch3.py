#!/usr/bin/env python3
"""Idempotent: add Astera AX1/AX2/AX3/AX5/AX7/AX9/AX10 and Rotolight Titan X1 (2026-12-10).
Run from repo root. Values copied from the official pages named in source_url; nothing derived."""
import json
D = "2026-12-10"
def P(lux, d, cct): return {"lux": lux, "distance_m": d, "modifier": None, "cct": cct, "beam_deg": None}
def A(id, model, line, kind, w, size, ph, slug, note, cct=None):
    return dict(id=id, brand="Astera", line=line, model=model, kind=kind, watts=w, cct=cct, rgb=None,
        photometry=ph, size_mm=size, mount=None, status="current",
        source_url=f"https://astera-led.com/products/{slug}/specs/", accessed=D,
        confidence="datasheet" if ph else "missing",
        source_note="Official specs web page. " + note + " All values are 'typical' per the page. CCT range not printed (null); CRI/TLCI is one combined row on the page. DATASHEET.",
        hsi=None, gm_tint=None)
NEW = {"astera": [
 A("astera-ax1-pixeltube","AX1 PixelTube","AX","tube",28,[1035,43,43],
   [P(254,1,3200),P(255,1,4000),P(253,1,5500)],"ax1-pixeltube",
   "Total LED power 28 W (draw 16 W; watts = total). 43 x 1035 mm, 1 kg. 723/725/717 lm at 3200/4000/5500K. CRI/TLCI <=88. Beam 120 deg, field 180 deg."),
 A("astera-ax2-pixelbar-50","AX2 PixelBar 50 cm","AX","tube",80,[500,165,65],
   [P(8995,1,2700),P(11060,1,3200),P(11010,1,5500)],"ax2-pixelbar",
   "AX2-50: total LED power 80 W (draw 40 W), 500 x 165 x 65 mm without hook, 4.5 kg. 1800/2230/2265 lm. CRI/TLCI >=96. Beam 21 deg, field 42 deg."),
 A("astera-ax2-pixelbar-100","AX2 PixelBar 100 cm","AX","tube",160,[1000,165,65],
   [P(17995,1,2700),P(22125,1,3200),P(22025,1,5500)],"ax2-pixelbar",
   "AX2-100: total LED power 160 W (draw 80 W), 1000 x 165 x 65 mm without hook, 7.4 kg. 3600/4460/4530 lm. CRI/TLCI >=96. Beam 21 deg, field 42 deg."),
 A("astera-ax3-light","AX3 Light","AX","other",15,[120,59,114],
   [P(1300,2,3200)],"ax3-lightdrop",
   "Lux is printed at 2 m only (3200K), stored at 2 m. 15 W total, 430 lm, 120 x 59 x 114 mm with bracket, 0.68 kg. CRI/TLCI <=88. Beam 13 deg, field 22 deg."),
 A("astera-ax5-triplepar","AX5 TriplePAR","AX","other",45,[148.1,193.6,213.5],
   [P(4800,2,3200),P(5151,2,5500)],"ax5-triplepar",
   "Lux printed at 2 m only, stored at 2 m. 45 W total, 1080/1413 lm at 3200/5500K, 3.4 kg, 148.1 x 193.6 x 213.5 mm with bracket. CRI/TLCI <=92. Beam 13 deg, field 26 deg."),
 A("astera-ax7-spotlite","AX7 SpotLite","AX","other",60,[279,253,296],
   [P(6250,2,None)],"ax7-spotlite",
   "Emittance printed at 2 m only, no CCT stated for it (cct null), stored at 2 m. 60 W total, 1675 lm, 6.10 kg, 279 x 253 x 296 mm. CRI/TLCI not listed. Beam 13 deg."),
 A("astera-ax9-powerpar","AX9 PowerPAR","AX","other",105,[175,222,256],
   [P(41755,1,2700),P(47078,1,3200),P(44355,1,5500)],"ax9-powerpar",
   "Total LED power 105 W (draw 70 W). 2844/3214/3047 lm. 5.66 kg, 175 x 222 x 256 mm. CRI/TLCI >=96. Beam 13 deg, field 25 deg."),
 A("astera-ax10-spotmax","AX10 SpotMax","AX","other",135,[279,296,253],
   [P(10350,2,4000)],"ax10-spotmax",
   "Lux printed at 2 m only (4000K), stored at 2 m. 135 W total, 3350 lm, 7.98 kg, 279 x 296 x 253 mm. CRI/TLCI >=92. Beam 13 deg."),
], "rotolight": [
 dict(id="rotolight-titan-x1",brand="Rotolight",line="Titan",model="Titan X1",kind="panel",watts=None,cct=[3000,10000],rgb=True,
  photometry=[],size_mm=None,mount=None,status="current",source_url="https://rotolight.com/pages/titanx1",accessed=D,confidence="missing",
  source_note="MISSING photometry on purpose: the product page prints no lux, beam, watts or size; those are only in a 'Full Tech Specs' PDF hosted on dropbox.com that was not downloaded. From the page: CCT 3000-10000K, TLCI 99 (headline stat), CRI no number, modes CCT/HSI/RGBW/XY/Filter. Hidden from the catalogue until photometry is added.",
  hsi=True,gm_tint=None,color_source={"hsi":{"url":"https://rotolight.com/pages/titanx1","accessed":D}})]}
for b, items in NEW.items():
    p = f"data/fixtures/{b}.json"; d = json.load(open(p)); have = {f["id"] for f in d}
    d += [x for x in items if x["id"] not in have]
    json.dump(d, open(p, "w"), indent=1, ensure_ascii=False); open(p, "a").write("\n")
