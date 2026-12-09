#!/usr/bin/env python3
"""Add film-grip fabrics to data/modifiers.json (idempotent: existing ids are skipped).
Rosco: Filter Facts 'Transmission loss for diffusion materials' (frame 3 ft in front of the source, light 10 ft from subject, beam centre).
Matthews: stop losses printed by retailers (Filmtools), citing Matthews black-chamber tests: third_party. transmission = 2**-stops."""
import json, pathlib
P = pathlib.Path(__file__).resolve().parent.parent / "data/modifiers.json"
L = json.load(open(P)); have = {m["id"] for m in L}
FACE = {"6x6": 1.8, "8x8": 2.4, "12x12": 3.6, "20x20": 6.0}
RURL = "https://www.rosco.com/sites/default/files/content/resource/2016-09/FilterFacts09.pdf"
# code, name, at source %, at 3 ft %  (printed percent; the printed stop figure of 3015 at 3 ft, -1.8s, disagrees with 59% and is ignored)
ROSCO = [("3006","Tough Spun",17,22),("3007","Light Tough Spun",34,39),("3022","Quarter Tough Spun",39,48),
 ("3008","Tough Frost",18,26),("3009","Light Tough Frost",36,48),("3010","Opal Tough Frost",42,51),("3040","Powder Frost",59,68),("3020","Light Opal",68,84),
 ("3026","Tough White Diffusion",9,18),("3027","Tough 1/2 White Diffusion",17,34),("3028","Tough 1/4 White Diffusion",26,45),
 ("3000","Tough Rolux",13,24),("3001","Light Tough Rolux",21,34),
 ("3030","Grid Cloth",3,6),("3032","Light Grid Cloth",10,18),("3034","Quarter Grid Cloth",14,24),
 ("3060","Silent Grid Cloth",2,5),("3062","Silent Light Grid Cloth",3,7),("3064","Quarter Silent Grid Cloth",22,34),
 ("3011","Tough Silk",36,51),("3015","Light Tough Silk",42,59),
 ("3002","Soft Frost",13,21),("3004","Half Soft Frost",26,51),("3014","Hilite",39,59)]
FT = "https://www.filmtools.com/"
# slug, name, category, kind(type), stops, sizes, url, note
MAT = [("china-silk-white","White China Silk","diffusion_frame",1.0,["6x6","12x12","20x20"],FT+"6x6chsiwhcat.html"),
 ("silk-quarter-white","White 1/4 Stop Silk","diffusion_frame",0.6,["6x6","12x12"],FT+"6x61whsims30.html"),
 ("silk-artificial-white","White Artificial Silk","diffusion_frame",1.6,["6x6","12x12","20x20"],FT+"6x6wharsims3.html"),
 ("gridcloth-mse","Gridcloth","diffusion_frame",2.6,["6x6","8x8","12x12"],FT+"6x6grms30.html"),
 ("net-single-mse","Single Scrim (net), black","net",1.0,["6x6"],FT+"6x6siscblmse.html"),
 ("net-double-mse","Double Scrim (net), black","net",1.2,["6x6"],"https://www.msegrip.com/products/6x6-double-scrim-black")]
new = []
def base(i, n, cat, face, t, url, conf, note):
    return {"id": i, "name": n, "type": "frame", "category": cat, "fits": "any", "faceM": [face, face], "transmission": t,
      "gridDeg": None, "beamDeg": None, "miredShift": None, "datasheetNames": [], "source_url": url, "accessed": "2026-12-09",
      "status": "current", "confidence": conf, "note": note}
for code, nm, src, ft3 in ROSCO:
    for s in FACE:
        i = f"frame-{s}-rosco-{code}"
        if i in have: continue
        new.append(base(i, f"{s.replace('x','x')} ft frame, Rosco Cinegel {code} {nm}", "diffusion_frame", FACE[s], ft3/100, RURL, "datasheet",
          f"Rosco Filter Facts: {ft3}% with the cloth on a frame 3 ft in front of the source (light 10 ft from subject, beam centre); {src}% with the cloth at the source. Rosco's own field measurement, not a densitometer value. Frame size nominal (Cinegel fabrics listed for 6x6, 8x8, 12x12, 20x20 grip frames). Diffusing: direction not kept."))
for slug, nm, cat, stops, sizes, url in MAT:
    for s in sizes:
        i = f"{slug}-{s}"
        if i in have: continue
        t = round(2 ** -stops, 3)
        new.append(base(i, f"{s} ft {nm} (Matthews)", cat, FACE[s], t, url, "third_party",
          f"Matthews approximate light loss {stops} stop(s), as printed on a retailer listing (Filmtools; MSE for the double scrim, read from a search extract because the MSE page answered HTTP 429) citing Matthews' black-chamber test, incandescent source, fabric 2/3 of the way to the meter. transmission = 2^-{stops} = {t}. Overhead fabric measures about 5'8\" for a '6x6'; frame size nominal."))
L += new
json.dump(L, open(P, "w"), indent=1, ensure_ascii=False)
print("added", len(new))
