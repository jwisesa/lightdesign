#!/usr/bin/env python3
"""Add sourced Lee diffusion Y% rows, Aputure dome diffusers, Sun-Bounce board sizes to data/modifiers.json.
Idempotent: existing ids skipped. Sources read 2026-12-10 (see data/DOWNLOADS.md)."""
import json, pathlib
P = pathlib.Path(__file__).resolve().parent.parent / "data/modifiers.json"
L = json.load(open(P)); have = {m["id"] for m in L}; new = []
def add(e):
    if e["id"] not in have: new.append(e)
base = {"fits": "any", "gridDeg": None, "beamDeg": None, "miredShift": None, "datasheetNames": [], "accessed": "2026-12-10", "status": "current"}
# Lee diffusion index: (code, name, Y fraction, stops as printed)
LEE = [("184","Cosmetic Peach",0.328,"1"),("186","Cosmetic Silver Rose",0.308,"2/3"),("187","Cosmetic Rouge",0.328,"1"),
 ("188","Cosmetic Highlight",0.327,"2/3"),("189","Cosmetic Silver Moss",0.347,"2/3"),("191","Cosmetic Aqua Blue",0.318,"2/3"),
 ("217","Blue Diffusion",0.317,"1 1/2"),("705","Lily Frost",0.217,"1 1/3"),("717","Shanklin Frost",0.225,"1 2/3"),
 ("718","Half Shanklin Frost",0.27,"3/4"),("720","Durham Daylight Frost",0.209,"1 2/3"),("749","Hampshire Rose",0.318,"1/2"),
 ("774","Soft Amber Key 1",0.348,"2/3"),("775","Soft Amber Key 2",0.363,"1"),("791","Moroccan Frost",0.322,"1"),
 ("225","Neutral Density Frost",0.326,"2")]
for c, n, y, st in LEE:
    add({**base, "id": f"lee-{c}", "name": f"LEE {c} {n}", "type": "gel", "category": "diffusion_material", "faceM": None,
      "transmission": y, "source_url": "https://leefilters.com/lighting/diffusion-index-ldi/", "confidence": "datasheet",
      "brand": "LEE", "code": c, "transmissionTungsten": None, "frameOnly": True,
      "note": f"Lee Diffusion Index page prints Y {y} and light loss {st} stop(s); transmission = Y as printed (source illuminant not stated on the page). Frames and fixtures; not an on-set beam-centre measurement."})
# Aputure Light Dome Mini SE (help.aputure.com): front cloth 1.5 stop, baffle stop not printed -> transmission null
add({**base, "id": "aputure-light-dome-mini-se", "name": "Aputure Light Dome Mini SE", "type": "softbox", "category": "dome_diffuser",
  "fits": ["Bowens"], "faceM": [0.445, 0.445], "transmission": None, "source_url": "https://help.aputure.com/en/modifiers/light-dome-mini-se",
  "confidence": "datasheet", "brand": "Aputure",
  "note": "Aputure help page: 1.5 Stop Front Diffusion Cloth diameter 44.5 cm, inner baffle diffusion diameter 55.0 cm, built size 58.0 x 34.0 x 21.5 cm (depth not labelled on the page; 21.5 cm likely), 0.73 kg. faceM = front cloth diameter. Inner baffle stop value not printed, so total transmission left null (no number invented)."})
# Sun-Bounce Sun-Bouncer frames: sunbounce-shop.com/c/sun-bouncer. Fabric reflectance not printed -> null.
SB = [("micro-mini",0.6,0.9,"2 x 3 ft"),("mini",0.9,1.25,"3 x 4 ft"),("pro",1.3,1.9,"4 x 6 ft"),("big",1.8,2.45,"6 x 8 ft")]
for k, w, h, ft in SB:
    add({**base, "id": f"sunbounce-sun-bouncer-{k}", "name": f"Sun-Bounce Sun-Bouncer {k.replace('-', ' ').title()} ({ft})", "type": "board",
      "category": "bounce", "faceM": [w, h], "transmission": None, "reflectance": None,
      "source_url": "https://www.sunbounce-shop.com/c/sun-bouncer", "confidence": "third_party", "brand": "Sun-Bounce",
      "note": f"Size {int(w*100)} x {int(h*100)} cm ({ft}) from the manufacturer's shop category page (frame size, 4:3). Fabric reflectance not printed on the pages read: reflectance null, rendered inert."})
# Assumed entries: only note appended where a published number was found but cannot replace the assumed transmission
APP = {"aputure-light-dome-150": " Aputure help page (2026-12-10): built 150 cm diameter x 80 cm deep, two front diffusion panels of 1.5 and 2.5 stops; which one applies is not stated, so the assumed T stays.",
 "aputure-light-dome-se": " Aputure help page (2026-12-10) prints 85 cm diameter x 45 cm deep (product page above says 82.0 cm); conflict not resolved, faceM unchanged. Front diffusion 1.5 and 2.5 stops, inner baffle 1.5 stops."}
for m in L:
    if m["id"] in APP and APP[m["id"]] not in m["note"]: m["note"] += APP[m["id"]]; new.append(None)
new = [e for e in new if e]; L += new
json.dump(L, open(P, "w"), indent=1, ensure_ascii=False)
print("added", len(new), "total", len(L))
