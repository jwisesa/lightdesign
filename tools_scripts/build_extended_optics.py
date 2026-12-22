#!/usr/bin/env python3
"""Merges the camera and lens tables the app did not load into one schema. No network. Run:

  python3 -I tools_scripts/build_extended_optics.py <color-cameras.json> <folder with lens_research*.json>

Writes data/cameras_extended.json and data/lenses_extended.json (committed) and data/local/lenses.json (gitignored:
sets read from a rental house's or other third-party compilation, or not checked against the maker).
An entry whose id is already in data/desqueeze fills that entry in; any other id is a new body or series.
Joins are the explicit tables below. Unknown values are null; no value is estimated here.
"""
import json
import os
import re
import sys
from urllib.parse import urlparse

DATA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data")


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


# MARK: cameras

# data/cameras.json id -> color-cameras.json id, for bodies that data/desqueeze/cameras.json does not have
SAME_BODY = {
    "panasonic-lumix-gh7": "panasonic-gh7", "panasonic-lumix-gh6": "panasonic-gh6", "panasonic-lumix-gh5s": "panasonic-gh5s",
    "panasonic-lumix-s5-ii": "panasonic-s5m2", "panasonic-lumix-s5-iix": "panasonic-s5m2x", "panasonic-lumix-s1h": "panasonic-s1h",
    "panasonic-lumix-bs1h": "panasonic-bs1h", "panasonic-lumix-s9": "panasonic-s9", "panasonic-varicam-35": "panasonic-varicam-35",
    "panasonic-varicam-lt": "panasonic-varicam-lt", "panasonic-au-eva1": "panasonic-eva1",
    "z-cam-e2-m4-mark-ii": "zcam-e2-m4-mk2", "z-cam-e2-s6-mark-ii": "zcam-e2-s6-mk2", "z-cam-e2-f6-mark-ii": "zcam-e2-f6-mk2",
    "z-cam-e2": "zcam-e2-m4", "z-cam-e2-f8": "zcam-e2-f8", "z-cam-e2c": "zcam-e2c",
    "dji-ronin-4d-6k": "dji-ronin-4d-x9-6k", "dji-ronin-4d-8k": "dji-ronin-4d-x9-8k",
    "dji-inspire-3-x9-8k-air": "dji-inspire3-x9-8k-air", "dji-osmo-pocket-3": "dji-osmo-pocket-3",
}
# Sensor sizes color-cameras.json gives in its text fields only: width, height, whether it marks them unverified
SENSOR_TEXT = {
    "panasonic-s1": (35.6, 23.8, True), "panasonic-s5": (35.6, 23.8, True), "panasonic-s9": (36, 24, True),
    "panasonic-bs1h": (35.6, 23.8, True), "panasonic-gh5s": (17.3, 13.0, False),
    "zcam-e2-m4-mk2": (19.0, 13.0, False), "zcam-e2-f6-pro": (37.09, 24.75, True),
}
FULL_SENSOR = "Full sensor (stills figure, not a recording mode)"
MODE_NAMES = {"Sensor": FULL_SENSOR, "Sensor (stills)": FULL_SENSOR, "Full sensor": FULL_SENSOR, "AMIRA page sensor area": "Sensor area 3.2K"}


def max_fps(records):
    """Highest frame rate any record states, and whether that rests only on unverified records."""
    best = {}
    for r in records:
        rates = [r.get("maxFps"), r.get("modeMaxFps")]
        for x in r.get("rec") or []:
            rates += [x.get("maxFps")] + list(x.get("fps") or [])
        rates = [f for f in rates if isinstance(f, (int, float))]
        if rates:
            unverified = r.get("v") == "U"
            best[unverified] = max(rates + [best.get(unverified, 0)])
    if not best:
        return {}
    top = max(best.values())
    return {"fps": top, "fpsU": True} if best.get(False) != top else {"fps": top}


def cameras(colour_path):
    base = {c["id"]: c for c in load(os.path.join(DATA, "desqueeze/cameras.json"))}
    old = {c["id"]: c for c in load(os.path.join(DATA, "cameras.json"))}
    colour = {c["id"]: c for c in load(colour_path)["cameras"]}
    # the app's own explicit table: data/cameras.json id -> data/desqueeze id
    swift = open(os.path.join(DATA, "../app/Sources/SetLightCore/LegacyCameras.swift"), encoding="utf-8").read()
    legacy = dict(re.findall(r'^\s+"([^"]+)": \("([^"]+)",', swift, re.M))
    assert legacy and all(k in old and v in base for k, v in legacy.items())
    assert all(k in old and v in colour for k, v in SAME_BODY.items())
    out, omitted = [], []

    def facts(sources):
        joined = {}
        mounts = []
        for s in sources:
            for m in (s["mount"] or "").split(" / "):
                if m and m not in mounts:
                    mounts.append(m)
            for key, field in (("iso", "base_iso"), ("dr", "dynamic_range_stops"), ("log", "log_curve"), ("src", "source_url"), ("confidence", "confidence")):
                if joined.get(key) is None and s[field] is not None:
                    joined[key] = s[field]
        joined["mount"] = " / ".join(mounts) or None
        return {k: joined.get(k) for k in ("mount", "iso", "dr", "log", "src", "confidence")}

    for cid in base:
        sources = [old[k] for k, v in legacy.items() if v == cid]
        records = {r["mode"]: r for r in colour[cid]["modeRec"]}
        modes = []
        for m in base[cid]["modes"]:
            fps = max_fps([records[m["name"]]] if m["name"] in records else [])
            if fps:
                modes.append({"name": m["name"], **fps})
        out.append({"id": cid, **facts(sources), "modes": modes})

    taken = set(SAME_BODY.values())
    new = [(k, old[k], colour.get(SAME_BODY.get(k))) for k in old if k not in legacy]
    new += [(k, None, c) for k, c in colour.items() if k not in base and k not in taken]
    for cid, o, c in new:
        brand, name = (o["brand"], o["model"]) if o else (c["brand"], c["name"])
        records = {r["mode"]: r for r in c["modeRec"]} if c else {}
        modes = []
        for m in c["modes"] if c else []:
            if m.get("sw") and m.get("sh"):
                size_unverified = "U" in (m.get("v"), m.get("swV"))
                fps = max_fps([m] + ([records[m["name"]]] if m["name"] in records else []))
                modes.append({"name": m["name"], "w": m["w"], "h": m["h"], "sw": m["sw"], "sh": m["sh"],
                              **({"swU": True} if size_unverified else {}), **fps, "src": m.get("src")})
        for m in o["modes"] if o else []:
            w, h = m["sensor_w_mm"], m["sensor_h_mm"]
            if w and h and not any(abs(w - x["sw"]) < 0.15 and abs(h - x["sh"]) < 0.15 for x in modes):
                modes.append({"name": MODE_NAMES.get(m["name"], m["name"]), "w": m["px_w"], "h": m["px_h"], "sw": w, "sh": h, "src": o["source_url"]})
        if not modes and c and c["id"] in SENSOR_TEXT:
            w, h, unverified = SENSOR_TEXT[c["id"]]
            src = (c.get("sensor") or {}).get("src") or c["modes"][0].get("src")
            modes.append({"name": FULL_SENSOR, "w": None, "h": None, "sw": w, "sh": h, **({"swU": True} if unverified else {}), "src": src})
        if modes:
            out.append({"id": cid, "brand": brand, "name": name, **facts([o] if o else []), "modes": modes})
        else:
            omitted.append({"id": cid, "name": f"{brand} {name}", "reason": "no source gives a sensor size in mm"})
    return {"cameras": out, "omitted": omitted}


# MARK: lenses

# (research file, brand, series) -> id in data/desqueeze/lenses.json, or an id shared by sets that are the same product
JOIN = {
    (1, "ZEISS", "Compact Prime CP.3 / CP.3 XD"): "zeiss-cp3",
    (1, "ZEISS", "Supreme Prime"): "zeiss-supreme-prime",
    (1, "ARRI/ZEISS", "Master Prime"): "zeiss-master-prime",
    (1, "ARRI", "Signature Prime"): "arri-signature-prime",
    (1, "Cooke", "S4/i"): "cooke-s4i",
    (1, "Cooke", "S7/i FF"): "cooke-s7i",
    (1, "Cooke", "Panchro/i Classic FF"): "cooke-panchro-i-classic-ff",
    (1, "Leitz (Leica)", "Summilux-C"): "leitz-summilux-c",
    (1, "Sigma", "FF High Speed Prime Line"): "sigma-cine-ff-high-speed",
    (1, "Canon", "CN-E Prime (EF)"): "canon-cn-e-primes",
    (1, "Fujifilm (Fujinon)", "Premista"): "fujinon-premista",
    (1, "Fujifilm (Fujinon)", "Cabrio ZK / XK"): "fujinon-cabrio",
    (2, "DZOFILM", "Vespid Prime (1st gen)"): "dzofilm-vespid",
    (2, "DZOFILM", "Arles Prime"): "dzofilm-arles",
    (2, "Blazar", "Remus 1.5x anamorphic"): "blazar-remus-1.5x",
    (2, "Leitz", "Summicron-C"): "leitz-summicron-c",
    (2, "Leitz", "Thalia 65"): "leica-thalia",
    (2, "Cooke", "Anamorphic/i FF 1.8x"): "cooke-anamorphic-i-ff-plus",
    (2, "Atlas Lens Co.", "Orion 2x anamorphic"): "atlas-orion-2x",
    (2, "Atlas Lens Co.", "Mercury 1.5x anamorphic"): "atlas-mercury-1.5x",
    (2, "Angenieux", "Optimo Style / compact"): "angenieux-optimo-style",
    (3, "Angenieux", "Optimo Style"): "angenieux-optimo-style",
    (3, "Angenieux", "Type EZ (FF/VV)"): "angenieux-ez-ff",
    (3, "Angenieux", "Type EZ (S35)"): "angenieux-ez-s35",
    (3, "Angenieux", "Optimo Anamorphic A2S"): "angenieux-optimo-anamorphic-2x",
    (3, "Angenieux", "Anamorphic Zooms (legacy)"): "angenieux-optimo-anamorphic-2x",
    (3, "Cooke", "Anamorphic/i S35"): "cooke-anamorphic-i-s35",
    (3, "Cooke", "Panchro/i Classic S35"): "cooke-panchro-i-classic-s35",
    (3, "Hawk", "V-Lite 2x"): "hawk-v-lite-2x",
    (3, "Hawk", "V-Lite 55mm Macro"): "hawk-v-lite-2x",
    (3, "Hawk", "V-Plus 2x"): "hawk-v-plus-2x",
    (3, "Hawk", "C-Series 2x"): "hawk-c-series-2x",
    (3, "Hawk", "V-Lite Vintage 74 2x"): "hawk-v-lite-vintage74-2x",
    (3, "Tokina", "Cinema Vista Prime T1.5"): "tokina-vista",
    (3, "Samyang", "XEEN CF"): "samyang-xeen-cf",
    (3, "Fujinon", "ZK / XK Cine Zooms"): "fujinon-cabrio",
    (3, "Panavision", "Cabrio Zooms (Panavision)"): "fujinon-cabrio",
    (3, "ARRI", "Master Anamorphic"): "arri-zeiss-master-anamorphic",
    (3, "ARRI", "Alura Zooms"): "arri-alura-zooms",
    (3, "Panavision", "Alura Zooms (Panavision)"): "arri-alura-zooms",
    (3, "Laowa", "Proteus 2x"): "laowa-proteus-2x",
    (3, "Laowa", "Ranger Zooms"): "laowa-ranger-ff-zooms",
    (3, "Atlas", "Orion 2x Anamorphic"): "atlas-orion-2x",
    (3, "DZO", "Pavo 2x Anamorphic"): "dzofilm-pavo-2x",
    (3, "DZO", "Arles VistaVision Primes"): "dzofilm-arles",
}
# Sets that list the same zoom with different rear groups: each group has its own image circle, so its own series
SPLIT = {
    "Optimo Ultra 12x": {46.3: "angenieux-optimo-ultra-12x-ff", 31.1: "angenieux-optimo-ultra-12x-s35", 34.6: ("angenieux-optimo-ultra-12x-u35", "Optimo Ultra 12x (U35 config)")},
    "Optimo Ultra Compact": {46.3: ("angenieux-optimo-ultra-compact-ff", "Optimo Ultra Compact (FF/VV config)"), 34.6: ("angenieux-optimo-ultra-compact-u35", "Optimo Ultra Compact (U35 config)")},
}
# Image circle where the maker's page states one for the whole set (the smaller figure of "at least"). Not listed = unknown.
CIRCLE = {
    "Optimo (legacy S35 zooms)": 31.4, "Optimo Prime": 46.31, "FF Classic Prime Line": 43.3, "Aizu Prime Line": 46.3,
    "FF Zoom Line 24-35 T2.2": 43.3, "Cine Lenses": 43.3, "Argus T1 FF": 43.3, "Argus T1 S35": 31.5, "Zero-D VV Cine": 46.3,
    "Technovision 1.5x": 43.3, "Evolution 2x": 31.1, "XEEN Meister": 43.2,
}
BRANDS = {"DZOFILM": "DZOFilm", "DZO": "DZOFilm", "ZEISS": "Zeiss", "ARRI/ZEISS": "ARRI/Zeiss", "Atlas Lens Co.": "Atlas", "Fujifilm (Fujinon)": "Fujifilm",
          "Fujinon": "Fujifilm", "Leitz (Leica)": "Leitz", "Hawk": "Vantage", "Fuji": "Fujifilm", "Panavision (Zeiss Super Speed MKII)": "Zeiss"}
NOT_THE_MAKER = {"www.keslowcamera.com", "en.wikipedia.org"}
# On panavision.com but another maker's lenses, so a rental listing
RENTED = {"Alura Zooms (Panavision)", "Cabrio Zooms (Panavision)", "Large Format Zooms (Panavision)", "Super Speed MKII"}


# Mounts the research files describe in a sentence
MOUNTS = {
    "Compact Prime CP.3 / CP.3 XD": ["PL", "EF", "F", "E", "MFT"], "Supreme Prime": ["PL"], "Master Prime": ["PL"], "Signature Prime": ["LPL"],
    "S4/i": ["PL"], "S7/i FF": ["PL", "LPL"], "Panchro/i Classic FF": ["PL"], "Summilux-C": ["PL"], "Leitz Prime": ["PL", "LPL"],
    "FF High Speed Prime Line": ["PL", "EF", "E"], "CN-E Prime (EF)": ["EF"], "Optimo 28-76 (legacy)": ["PL"], "Premista": ["PL"], "Cabrio ZK / XK": ["PL"],
}
RENTED_BRAND = {"Alura Zooms (Panavision)": "ARRI", "Cabrio Zooms (Panavision)": "Fujifilm"}


def slug(*parts):
    return re.sub(r"[^a-z0-9.]+", "-", " ".join(parts).lower()).strip("-")


def lens_row(l):
    focal = l["focal_mm"]
    lo, hi = focal if isinstance(focal, list) else (focal, l.get("focal_max"))
    t = l["t_max"]
    if t is not None and l.get("t_min") and t >= l["t_min"]:
        t = None   # the source table's widest and narrowest stop collapsed into one: the widest is not known
    return {k: v for k, v in {"f": lo, "to": hi, "t": t, "close": l.get("min_focus_m")}.items() if v is not None}


def lenses(folder):
    known = {l["id"] for l in load(os.path.join(DATA, "desqueeze/lenses.json"))}
    public, local, seen, joined = {}, {}, 0, set()
    for n, name in ((1, "lens_research.json"), (2, "lens_research2.json"), (3, "lens_research3.json")):
        for s in load(os.path.join(folder, name))["sets"]:
            seen += 1
            host = urlparse(s["source_url"]).netloc
            assert host, s["series"]
            unchecked = s.get("verified") is False
            out = local if host in NOT_THE_MAKER or s["series"] in RENTED or unchecked else public
            key = (n, s["brand"], s["series"])
            brand = RENTED_BRAND.get(s["series"]) or BRANDS.get(s["brand"], s["brand"])
            circles = [l.get("image_circle_mm") for l in s["lenses"]]
            groups = {}
            for l in s["lenses"]:
                split = SPLIT.get(s["series"], {}).get(l.get("image_circle_mm"))
                groups.setdefault(split, []).append(l)
            for split, rows in groups.items():
                title = s["series"]
                circle = CIRCLE.get(title) or (min(circles) if all(circles) else None)
                if split:
                    circle = rows[0]["image_circle_mm"]
                    sid, title = split if isinstance(split, tuple) else (split, title)
                else:
                    sid = JOIN.get(key) or slug(brand, title)
                if key in JOIN:
                    joined.add(key)
                title = re.sub(r" \((Panavision|1st gen)\)$", "", title)
                if s["brand"] == "Hawk":
                    title = "Hawk " + title   # as data/desqueeze names them
                m = re.search(r"\b(1\.\d+|2)x\b", title)
                squeeze = s.get("squeeze") or (float(m[1]) if m else None)
                anamorphic = s["type"] == "anamorphic" or squeeze is not None
                refs = {l.get("focus_ref") for l in rows}
                mounts = s.get("mounts")
                if isinstance(mounts, str):
                    mounts = MOUNTS[s["series"]]
                row = {
                    "id": sid, "brand": brand, "name": title, "kind": s["type"], "anamorphic": anamorphic,
                    "squeeze": squeeze if anamorphic else 1, "ic": circle, "fmt": s.get("cov"),
                    "mounts": " / ".join(mounts) if mounts else None,
                    "stop": s.get("stop") or "T", "closeFrom": refs.pop() if len(refs) == 1 and refs != {"unknown"} else None,
                    "src": s["source_url"], "read": s["retrieved"], "unchecked": unchecked,
                    "lenses": [lens_row(l) for l in rows],
                }
                if sid in out:   # the same product in two research files: the first one's facts, both lists of lenses
                    first = out[sid]
                    if first["mounts"] and row["mounts"]:
                        first["mounts"] = " / ".join(dict.fromkeys((first["mounts"] + " / " + row["mounts"]).split(" / ")))
                    for k, v in row.items():
                        if first[k] is None:
                            first[k] = v
                    have = {(r["f"], r.get("to")) for r in first["lenses"]}
                    first["lenses"] += [r for r in row["lenses"] if (r["f"], r.get("to")) not in have]
                else:
                    out[sid] = row
    assert joined == set(JOIN), set(JOIN) - joined
    print(f"{seen} research sets: {len(public)} public entries ({len(public.keys() & known)} fill in a known series), "
          f"{len(local)} local entries ({len(local.keys() & (known | public.keys()))} fill in a known or public series)")
    return list(public.values()), list(local.values())


def write(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        # one entry per line: a readable diff
        def rows(v):
            return "[\n" + ",\n".join(json.dumps(x, ensure_ascii=False) for x in v) + "\n]"
        f.write("{\n" + ",\n".join(f'"{k}": {rows(v) if isinstance(v, list) else json.dumps(v)}' for k, v in value.items()) + "\n}\n")


if __name__ == "__main__":
    cams = cameras(sys.argv[1])
    new = [c for c in cams["cameras"] if "name" in c]
    print(f"cameras: {len(cams['cameras']) - len(new)} filled in, {len(new)} new, {len(cams['omitted'])} omitted")
    write(os.path.join(DATA, "cameras_extended.json"), cams)
    public, local = lenses(sys.argv[2])
    for entries in (public, local):
        assert len({e["id"] for e in entries}) == len(entries)
        assert all(0 < l["f"] <= l.get("to", 9999) and l.get("t", 1) < 12 and 0 < l.get("close", 1) < 10 for e in entries for l in e["lenses"])
    assert not any("keslow" in e["src"] for e in public)
    write(os.path.join(DATA, "lenses_extended.json"), {"series": public})
    write(os.path.join(DATA, "local/lenses.json"), {"series": local})
