#!/usr/bin/env python3
"""Add sourced nets/scrims, cutters/flags, cucoloris to data/modifiers.json (idempotent: existing ids skipped).
Source: Filmtools product pages (Matthews Studio Equipment), read 2026-12-10. Stop loss as printed; transmission = 2**-stops (third_party)."""
import json, pathlib
P = pathlib.Path(__file__).resolve().parent.parent / "data/modifiers.json"
L = json.load(open(P)); have = {m["id"] for m in L}
FT = "https://www.filmtools.com/"; IN = 0.0254
CHAMBER = "Matthews/Filmtools: tested in a black chamber, incandescent source, fabric 2/3 of the way to the meter. "
def ent(i, n, typ, cat, face, t, url, conf, note, refl=None):
    e = {"id": i, "name": n, "type": typ, "category": cat, "fits": "any", "faceM": face, "transmission": t,
      "gridDeg": None, "beamDeg": None, "miredShift": None, "datasheetNames": [], "source_url": url, "accessed": "2026-12-10",
      "status": "current", "confidence": conf, "brand": "Matthews", "note": note}
    if refl is not None: e["reflectance"] = refl
    return e
new = []
def add(e):
    if e["id"] not in have: new.append(e)
sq = lambda ft: [round(ft*0.3, 3)]*2
# overhead fabrics: (id, name, category, stops, size ft, url, extra note)
FAB = [("net-single-white-mse-12x12","12x12 ft Single Scrim (net), white","net",0.5,12,FT+"12x12siscwhc.html",""),
 ("net-double-white-mse-12x12","12x12 ft Double Scrim (net), white","net",1.0,12,FT+"12x12doscwhc.html",""),
 ("net-double-black-mse-6x6-ft","6x6 ft Double Scrim (net), black, Filmtools page","net",1.0,6,FT+"matthews-studio-equipment-butterfly-overhead-fabric-black-double-scrim-various.html","The page prints one figure for the black scrim listing without separating single from double; the existing MSE-based entry net-double-mse-6x6 (0.435) is kept and disagrees. "),
 ("gridcloth-lite-mse-12x12","12x12 ft Lite Gridcloth (Matthews)","diffusion_frame",2.0,12,FT+"12x12grlicat.html",""),
 ("gridcloth-silent-mse-12x12","12x12 ft Silent Gridcloth (Matthews)","diffusion_frame",2.6,12,FT+"12x12sigrcat.html",""),
 ("gridcloth-silent-lite-mse-12x12","12x12 ft Silent Lite Gridcloth (Matthews)","diffusion_frame",2.0,12,FT+"12x12sigrlic.html","")]
for i,n,cat,st,s,u,x in FAB:
    t = round(2**-st, 3)
    add(ent(i, n, "frame", cat, sq(s), t, u, "third_party",
      f"Filmtools prints approximate light loss {st} stop(s). {CHAMBER}transmission = 2^-{st} = {t}. {x}Overhead measures about 5'8\" for a '6x6'; frame size nominal. Black/white/lavender per-cloth nets: only the colours above had a readable page; no lavender page or stop value found."))
add(ent("gridcloth-quarter-mse-12x12","12x12 ft 1/4 Gridcloth (Matthews)","frame","diffusion_frame",sq(12),None,FT+"12x12gr1cat3.html","third_party",
  "Filmtools page contradicts itself: description 'Approximate light loss is 0.25 Stops', specification table 'Light Loss 0.8 Stop'. Transmission left null; no consistent published figure."))
add(ent("solid-duvetyne-mse-6x6","6x6 ft Solid (black duvetyne, Matthews 309083)","frame","flag",sq(6),0.0,FT+"6x6soms30.html","third_party",
  "Filmtools: opaque black duvetyne, '100% total light loss'. Overhead measures about 5'8\"; frame size nominal."))
add(ent("silver-lame-mse-12x12","12x12 ft Silver Lame (Matthews 309104)","board","bounce",sq(12),None,FT+"12x12lasicat.html","third_party",
  "Filmtools spec table: Approx. Light Loss N/A; use 'medium soft reflector with warming effect'. No reflectance published, so reflectance stays null (rendered inert).",None))
# flags / cutters: (id, name, w_in, h_in, url, note)
FL = [("flag-mse-12x18","12x18 in flag (Matthews 169042)",12,18,FT+"matthews-studio-equipment-12-x-18-flag-169042.html","Solid black fabric, rectangular."),
 ("flag-mse-18x24","18x24 in flag (Matthews 169059)",18,24,FT+"18x24flag.html","Solid black fabric, rectangular."),
 ("flag-meataxe-mse-24x48","24x48 in Meat Axe flag (Matthews 169030)",24,48,FT+"24x48meataxe.html","16 oz duvetyne on steel frame."),
 ("cutter-mse-18x48","18x48 in cutter (Matthews 169004)",18,48,FT+"matthews-framecutter18x48.html","Solid cloth; single horizontally angled support arm."),
 ("cutter-mse-48x48","48x48 in cutter flag (Matthews 169027)",48,48,FT+"48x48cutter.html","Solid cutter frame."),
 ("floppy-mse-24x72","24x72 in floppy cutter (Matthews 169029)",24,72,FT+"24x72-matthews-floppy-cutter-169029.html","Solid black; opens on the 72 in side only (size is closed)."),
 ("floppy-mse-48x48","48x48 in floppy cutter (Matthews 169028)",48,48,FT+"48flopcuttop.html","Closed size; opens to 48x96 in (top and bottom hinge versions)."),
 ("hotflag-mse-24x72","24x72 in Hot Flag, heat resistant (Matthews 169613)",24,72,FT+"matthews-hot-flag-24x72-169613.html","Heat-resistant fabric, continuous heat 1800 F (982 C) as printed.")]
for i,n,w,h,u,x in FL:
    add(ent(i, n, "flag", "flag", [round(w*IN,3), round(h*IN,3)], 0.0, u, "third_party",
      f"{x} Size from the Filmtools listing title. Solid flag: transmission 0 by definition of a solid flag; no opacity figure published. Net/finger/dot versions of these sizes not found as Matthews listings (single/double scrims exist only as a 12x18 scrim, 1/2 stop, in Filmtools search extract)."))
for i,n,w,h,u,x in [("cucoloris-wood-mse-18x24","18x24 in wood cucoloris (Matthews 189093)",18,24,FT+"msecucoloris.html","Wood."),
  ("cucoloris-wood-mse-24x36","24x36 in wood cucoloris (Matthews 189094)",24,36,FT+"mse-189094-24x36-wood-cucoloris.html","Wood, 3.75 lb."),
  ("cucoloris-celo-mse-18x24","18x24 in Celo cucoloris (Matthews 199101)",18,24,FT+"18x24cecumse.html","Celo: subtler pattern than wood per Filmtools.")]:
    add(ent(i, n, "gobo", "gobo", [round(w*IN,3), round(h*IN,3)], None, u, "third_party",
      f"{x} Pattern open area not published; transmission null and the app draws it inert (shadow pattern depends on light and background distance)."))
L += new
json.dump(L, open(P, "w"), indent=1, ensure_ascii=False)
print("added", len(new), "total", len(L))
