"""Builds data/color/*.json from the owner's colour-science project (read only):
  python3 -I tools_scripts/build_color_data.py /Users/jaluwisesa/desqueeze-source
Reads <src>/color/catalog.json (curve and gamut verification flags, camera recording profiles) and
<src>/src/color/engine.js (primaries). Writes curves.json, gamuts.json, camera_log.json.
Nothing is written to <src>. The curve formulas themselves are ported by hand to
app/Sources/SetLightCore/ColorCurves.swift and the Metal shader; this file only carries their labels.
"""
import json, re, sys, os

src = sys.argv[1]
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out = os.path.join(root, "data", "color")
cat = json.load(open(os.path.join(src, "color/catalog.json")))
engine = open(os.path.join(src, "src/color/engine.js")).read()

# curves implemented in Swift and Metal (ids as in the catalog)
IMPLEMENTED = ["logc3", "logc4", "log3g10", "vlog", "slog3", "clog", "clog3", "applelog", "flog", "flog2", "flog2c",
               "nlog", "dlog", "kinelog3", "bmdfilm5"]
NAMES = {"logc3": "ARRI LogC3 (EI 800)", "logc4": "ARRI LogC4", "log3g10": "RED Log3G10", "vlog": "Panasonic V-Log",
         "slog3": "Sony S-Log3", "clog": "Canon Log", "clog2": "Canon Log 2", "clog3": "Canon Log 3", "applelog": "Apple Log",
         "flog": "Fujifilm F-Log", "flog2": "Fujifilm F-Log2", "flog2c": "Fujifilm F-Log2 C", "nlog": "Nikon N-Log",
         "dlog": "DJI D-Log", "dlogm": "DJI D-Log M", "kinelog3": "Kinefinity KineLOG3", "bmdfilm5": "Blackmagic Film Gen 5",
         "slog2": "Sony S-Log2", "zlog2": "Z CAM Z-Log2", "bmdfilm": "Blackmagic Film (Gen 4 or older)"}
STATUS = {"V": "VERIFIED", "U": "UNVERIFIED", "planning-only": "PLANNING-ONLY"}

curves = {}
for cid, c in cat["curves"].items():
    if cid not in NAMES:
        continue
    curves[cid] = {"name": NAMES[cid], "status": STATUS[c["v"]], "formula": cid in IMPLEMENTED, "source": c["src"]}
# the catalog says V for Canon Log (original) only; Canon Log 3 is colour-science only (see engine.js)

# gamuts: primaries and white from engine.js
gam = {}
for m in re.finditer(r'(\w+): G\("([^"]+)", (\[\[.*?\]\]|P3P|R2020), (D65|D60|DCI|D55|\[[\d., ]+\]), (\d)', engine):
    key, name, prim, white, v = m.groups()
    prim = {"P3P": "[[.68, .32], [.265, .69], [.15, .06]]", "R2020": "[[.708, .292], [.17, .797], [.131, .046]]"}.get(prim, prim)
    white = {"D65": [.3127, .3290], "D60": [.32168, .33767], "DCI": [.314, .351], "D55": [.33243, .34744]}.get(white) or json.loads(white.replace(" .", " 0.").replace("[.", "[0."))
    gam[key] = {"name": name, "primaries": json.loads(prim.replace("[.", "[0.").replace(" .", " 0.").replace("-.", "-0.")), "white": white,
                "status": "VERIFIED" if v == "1" else "UNVERIFIED"}
alias = {"fgamut-c": "fgamutc", "sgamut": "sgamut3"}
for k in ["rec709", "rec2020", "ap0", "awg3", "awg4", "rwg", "vgamut", "sgamut3", "sgcine", "cinegamut", "bmdwg5", "dgamut", "kinewg", "fgamut", "fgamutc"]:
    assert k in gam, k
gam = {k: v for k, v in gam.items() if k in ["rec709", "rec2020", "ap0", "awg3", "awg4", "rwg", "vgamut", "sgamut3", "sgcine", "cinegamut", "bmdwg5", "dgamut", "kinewg", "fgamut", "fgamutc"]}
for k, v in gam.items():
    v["source"] = "desqueeze color/catalog.json flag and src/color/engine.js primaries"

# our cameras: the app loads data/desqueeze/cameras.json; ids equal the colour catalog ids
ours = json.load(open(os.path.join(root, "data/desqueeze/cameras.json")))
bycat = {c["id"]: c for c in cat["cameras"]}
cams, without = {}, []
for o in ours:
    c = bycat.get(o["id"])
    if not c:
        without.append({"id": o["id"], "reason": "no entry in the colour catalog"})
        continue
    profs, seen = [], set()
    for p in c["colorProfiles"]:
        if p["kind"] != "log" or not p.get("curve"):
            continue
        g = alias.get(p.get("gamut"), p.get("gamut"))
        key = (p["curve"], g)
        if key in seen:
            continue
        seen.add(key)
        profs.append({"id": p["id"], "menu": p["menuName"], "curve": p["curve"], "gamut": g, "cameraDataStatus": STATUS.get(p["v"], p["v"]),
                      "note": p.get("note") or ""})
    if not profs:
        without.append({"id": o["id"], "reason": "catalog lists no log recording profile (film camera or no data)"})
        continue
    cams[o["id"]] = {"profiles": profs}

# dynamic range and base ISO of the previous database (data/cameras.json), mapped by LegacyCameras.swift
legacy = {}
for m in re.finditer(r'"([\w-]+)": \("([\w-]+)"', open(os.path.join(root, "app/Sources/SetLightCore/LegacyCameras.swift")).read()):
    legacy[m.group(1)] = m.group(2)
for o in json.load(open(os.path.join(root, "data/cameras.json"))):
    nid = legacy.get(o["id"], o["id"])
    if nid in cams:
        cams[nid]["legacyId"] = o["id"]
        cams[nid]["dynamicRangeStops"] = o.get("dynamic_range_stops")
        cams[nid]["nativeIso"] = o.get("base_iso")
        cams[nid]["rangeConfidence"] = o.get("confidence")
        cams[nid]["rangeSource"] = o.get("source_url")

note = ("Built by tools_scripts/build_color_data.py from the owner's colour-science project (read only). status: VERIFIED = formula/primaries read in the "
        "manufacturer document (see source); UNVERIFIED = not checked; PLANNING-ONLY = no public formula. Camera profile ids and names are those of the catalog.")
json.dump({"_note": note, "curves": curves}, open(os.path.join(out, "curves.json"), "w"), indent=1)
json.dump({"_note": note, "gamuts": gam}, open(os.path.join(out, "gamuts.json"), "w"), indent=1)
json.dump({"_note": note, "cameras": cams, "withoutLogData": without}, open(os.path.join(out, "camera_log.json"), "w"), indent=1)
print(len(cams), "cameras with log profiles;", len(without), "without")
for w in without: print("  without:", w)
