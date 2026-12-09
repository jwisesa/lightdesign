#!/usr/bin/env python3
"""Add butterfly frames, fresnel scrims and beauty dishes to data/modifiers.json (idempotent).
Everything comes from search-result extracts of maker/retailer pages (official pages were mostly 403/429/404 or unreadable): confidence third_party unless noted.
Missing published numbers stay null with a reason in note."""
import json, pathlib
P = pathlib.Path(__file__).resolve().parent.parent / "data/modifiers.json"
L = json.load(open(P)); have = {m["id"] for m in L}; new = []
D = "2026-12-10"
def add(i, n, typ, cat, fits, face, t, url, conf, note, **kw):
    if i in have: return
    new.append({"id": i, "name": n, "type": typ, "category": cat, "fits": fits, "faceM": face, "transmission": t, "gridDeg": None,
      "beamDeg": None, "miredShift": None, "datasheetNames": [], "source_url": url, "accessed": D, "status": "current",
      "confidence": conf, "note": note, **kw})
FT = "https://www.filmtools.com/"
AD = "https://www.adorama.com/matthews-12-x-12-ft-gridcloth-lite-scrim-butterfly-fabric/p/mt309016"
# butterfly: Matthews overhead fabric actual size (retailer text: 6x6 about 5'8", 8x8 about 7'8"); 12x12 and 20x20: "slightly smaller than nominal", no figure
act = {"6x6": 5*0.3048+8*0.0254, "8x8": 7*0.3048+8*0.0254}
nom = {"6x6": 1.8288, "8x8": 2.4384, "12x12": 3.6576, "20x20": 6.096}
for s in nom:
    a = act.get(s); f = round(a if a else nom[s], 3)
    add(f"butterfly-{s}-matthews", f"{s} ft butterfly/overhead (Matthews), fabric opening", "frame", "butterfly", "any", [f, f], None,
        "https://www.bestbuy.com/product/matthews-6x6-silent-grid-cloth-butterfly-overhead-fabric/JJ89LQVW3W", "third_party" if a else "assumed",
        (f"Fabric about {a/0.3048:.2f} ft ({'5ft 8in' if s=='6x6' else '7ft 8in'}) per retailer text for Matthews; nominal {s}. " if a else
         f"Maker figure not found: Matthews text says only 'slightly smaller than nominal'; nominal {s} used (ASSUMED, overstates). ") +
        "Frame only, no cloth transmission: pick a cloth entry. Frame outer tube dimensions not published in the pages read.")
CL = [("china-silk", "White China Silk", 1.0, FT+"6x6chsiwhcat.html"), ("silk-artificial", "White Artificial Silk", 1.6, FT+"6x6wharsims3.html"),
      ("gridcloth", "Gridcloth", 2.6, FT+"6x6grms30.html")]
f6 = round(act["6x6"], 3)
for slug, nm, st, url in CL:
    add(f"butterfly-6x6-{slug}-matthews", f"6x6 butterfly, Matthews {nm}", "frame", "butterfly", "any", [f6, f6], round(2**-st, 3), url, "third_party",
        f"Matthews approximate loss {st} stop, Filmtools listing; transmission 2^-{st}. Fabric about 5ft 8in for nominal 6x6. Diffusing.")
# scrims (fresnel accessories). Sizes from listing titles; stops from dealer text ('single about 1 stop', 'double twice the single'), conflicting in places.
SRC = "https://www.adorama.com/l/Photography/Lighting-and-Studio/Light-Modifiers-and-Reflectors/Mole-hyphen-Richardson~Fabric-Scrims?startAt=25"
SZ = [("arri", "ARRI", ["3", "5", "6-5/8", "7-3/4", "9"]), ("mole", "Mole-Richardson", ["3", "4-7/16", "5-1/8", "6-5/8", "7-3/16"])]
for b, bn, szs in SZ:
    for z in szs:
        zid = z.replace("/", "-")
        for k, nm, t in (("single", "full single", 0.5), ("double", "full double", 0.25), ("half-single", "half single", None), ("half-double", "half double", None)):
            note = {"single": "Dealers state about 1 stop (not a maker datasheet).", "double": "Dealers state twice the single's reduction, about 2 stops; one dealer line says 1 stop for a 6-1/4in Teenie double, so conflicting.",
                    "half-single": "Covers half the lens: no whole-beam transmission exists; maker publishes no figure.", "half-double": "Covers half the lens: no whole-beam transmission exists; dealers say twice the half single, no maker figure."}[k]
            add(f"scrim-{b}-{k}-{zid}", f'{bn} {z}" {nm} scrim', "grip-less accessory", "scrim", [f'{bn} fresnel {z}" scrim holder'], None, t,
                SRC if b == "mole" else "https://www.adorama.com/ar531352.html", "third_party", f"Diameter {z} in from dealer product titles. {note} Graduated scrims: no listing found.", brand=bn)
# beauty dishes (diameter = published front diameter)
BD = [("elinchrom-softlite-70", "Elinchrom Softlite Beauty Dish Reflector 70 cm", 0.70, ["Elinchrom"], "https://www.elinchrom.com/discover/educational/the-softlite-white-beauty-dish/", "datasheet", "70 cm (27.6 in) on Elinchrom's own page; listed 82 deg coverage. No light loss published."),
      ("elinchrom-softlite-44", "Elinchrom Softlite Beauty Dish Reflector 44 cm", 0.44, ["Elinchrom"], "https://www.elinchrom.co.uk/wp-content/uploads/2023_09_20_Elinchrom_ProductChart_web.pdf", "third_party", "44 cm per Elinchrom UK 2023 product chart (seen via search extract; PDF later 404). Coverage not confirmed."),
      ("profoto-softlight-white", "Profoto Softlight Reflector White", 0.525, ["Profoto"], "https://profoto.com/de/products/light-shaping-tools/beauty-dishes/softlight-reflector-white/techspecs", "third_party", "Front diameter 52.5 cm, 65 deg spread, from search extract of Profoto techspecs (page itself unreadable by fetch)."),
      ("profoto-beauty-dish-white", "Profoto Beauty Dish White", 0.60, ["Profoto"], "https://profoto.com/au/products/light-shaping-tools/beauty-dishes/profoto-beauty-dish-white/techspecs", "third_party", "60 cm front diameter from search extract of Profoto techspecs (page unreadable by fetch)."),
      ("chimera-octa2-beauty-24", 'Chimera Octa 2 collapsible beauty dish 24"', 0.61, ["Chimera"], "https://chimeralighting.com/cdn/shop/files/Octa_Tech_Bulletin.pdf", "third_party", "24 in (61 cm) from search extract of Chimera's tech bulletin (PDF text not readable)."),
      ("chimera-octa30-beauty", 'Chimera Octa 30 collapsible beauty dish 30"', 0.762, ["Chimera"], "https://www.adorama.com/chimera-octa-30-collapsible-beauty-dish-white/p/cm6015", "third_party", "30 in (76 cm) front diameter, retailer listing."),
      ("godox-bdr-w55", "Godox BDR-W55 Beauty Dish", 0.54, ["Bowens"], "https://www.adorama.com/gobdrw55.html", "third_party", "Retailers list 54 cm (21.3 in); some say 55 cm. godox.com page returned 404.")]
for i, n, d, fits, url, conf, note in BD:
    add(i, n, "softbox", "beauty_dish", fits, [d, d], None, url, conf, note + " Transmission null: no published figure.")
json.dump(L + new, open(P, "w"), indent=1, ensure_ascii=False)
# upgrade assumed softbox sizes with official Aputure numbers
L2 = json.load(open(P)); n = 0
for m in L2:
    if m["id"] in ("aputure-light-dome-mini-iii", "aputure-light-dome-iii") and m["confidence"] == "assumed":
        m["confidence"] = "datasheet"; m["source_url"] = "https://aputure.com/en-US/products/" + m["id"].replace("aputure-", "")
        m["note"] = (m.get("note") or "") + f" Diameter confirmed by Aputure page ({'58' if 'mini' in m['id'] else '89'} cm); light loss not published for the shell."; n += 1
json.dump(L2, open(P, "w"), indent=1, ensure_ascii=False)
print("added", len(new), "upgraded", n)
