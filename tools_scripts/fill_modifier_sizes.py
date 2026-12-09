#!/usr/bin/env python3
"""Fill faceM (metres, width x height) in data/modifiers.json from the nominal size printed in the name.
Only names with an explicit size; nothing is guessed. Round shapes: diameter x diameter."""
import json, re, pathlib
P = pathlib.Path(__file__).resolve().parent.parent / "data/modifiers.json"
L = json.load(open(P))
def m(v, inch): return round(float(v) * (0.0254 if inch else 0.01), 4)
n = 0
for x in L:
    if x["type"] not in ("softbox", "grid") or x.get("faceM"): continue
    name, cat = x["name"], x["category"]
    if x["type"] == "grid" and not re.search(r"Light Box|Octadome|OctaDome|Dome", name): continue
    if re.search(r"airbag|rigid softbox|1/2 stop|Mini III|Dome III|Dome SE|Dome Mini SE|Mini Lantern", name): continue
    inch = bool(re.search(r"\bin\b", name))
    r = re.search(r"(\d+(?:\.\d+)?)\s*x\s*(\d+(?:\.\d+)?)", name)
    if r:
        a, b = float(r[1]), float(r[2])
        face = [m(a, inch), m(b, inch)]
    else:
        r = re.search(r"(?:QR-P|CS-|RP|SB-S-RP|Dome |OctaDome |Octa Dome |Lantern |Para |Rapid |octa |umbrella |box |octabox |softbox |parabolic softbox )(\d+)", name, re.I) \
            or re.search(r"(\d+)\s*(?:cm|in)?\b", name)
        if not r: continue
        d = m(r[1], inch)
        face = [d, d]
    if not 0.1 < max(face) < 4: continue
    x["faceM"] = face
    x["note"] = (x.get("note") or "") + " faceM from the nominal size in the name (face width x height; octa/round = diameter)."
    n += 1
json.dump(L, open(P, "w"), indent=1, ensure_ascii=False)
print("filled", n)
