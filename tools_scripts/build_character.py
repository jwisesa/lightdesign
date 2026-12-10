"""Bake one custom MakeHuman character from a JSON spec, with make_people.py (see there for the tools and licences).

From the repo root:
  BLENDER_USER_RESOURCES=$PWD/tools/blender_user tools/Blender.app/Contents/MacOS/Blender -b --factory-startup \
      --disable-autoexec --offline-mode --python-exit-code 1 -P tools_scripts/build_character.py -- \
      <spec.json> tools/mhassets <out_characters_dir>

Writes <out>/<spec.id>/ in one rename. On failure prints one "ERROR: ..." line and exits 1.
"""
import json
import os
import re
import shutil
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
import numpy as np

import make_people

LIMIT = 60_000   # custom bakes only: any garment and hair may be combined
# Multipliers for the stored hair and eyebrow texture values, chosen by eye (ASSUMED). None = untouched.
HAIR = {"black": 0.45, "darkbrown": 0.62, "brown": 0.8, "natural": None, "grey": None}
GREY_LIFT = 0.25   # chosen by eye: desaturated dark hair would otherwise stay black
# Face slider -> MPFB targets: (folder, target stem, negative suffix, positive suffix). "l-" stems also apply "r-".
FACE = {
    "noseWidth": [("nose", "nose-scale-horiz")],
    "noseLength": [("nose", "nose-scale-vert")],
    "noseBridge": [("nose", "nose-hump")],
    "mouthWidth": [("mouth", "mouth-scale-horiz")],
    "lips": [("mouth", "mouth-upperlip-volume"), ("mouth", "mouth-lowerlip-volume")],
    "eyeSize": [("eyes", "l-eye-scale")],
    "eyeSpacing": [("eyes", "l-eye-trans", "in", "out")],
    "jawWidth": [("chin", "chin-bones")],
    "chin": [("chin", "chin-prominent")],
    "cheekbones": [("cheek", "l-cheek-bones")],
}
SHAPES = {"faceRound": "head-round", "faceSquare": "head-square", "faceOval": "head-oval"}   # 0...1


def number(d, key, low, high):
    v = d.get(key)
    if isinstance(v, bool) or not isinstance(v, (int, float)) or not low <= v <= high:
        raise ValueError(f"spec {key} must be a number {low}...{high}, got {v!r}")
    return float(v)


def choice(d, key, allowed):
    """Names are matched against what is on disk, so no path can get through."""
    v = d.get(key)
    if not isinstance(v, str) or v not in allowed:
        raise ValueError(f"spec {key}: unknown value {v!r}")
    return v


def face_targets(face):
    import bl_ext.user_default.mpfb as mpfb
    base = os.path.join(os.path.dirname(mpfb.__file__), "data", "targets")
    out = []
    for key, parts in FACE.items():
        v = number(face, key, -1, 1)
        for folder, stem, *ends in parts:
            neg, pos = ends or ("decr", "incr")
            if v:
                for s in [stem] + (["r-" + stem[2:]] if stem.startswith("l-") else []):
                    out.append((os.path.join(base, folder, f"{s}-{pos if v > 0 else neg}.target.gz"), abs(v)))
    for key, stem in SHAPES.items():
        v = number(face, key, 0, 1)
        if v:
            out.append((os.path.join(base, "head", stem + ".target.gz"), v))
    return out


def grey(path):
    img = bpy.data.images.load(path)
    img.colorspace_settings.name = "Non-Color"
    img.alpha_mode = "CHANNEL_PACKED"
    px = np.empty(len(img.pixels), dtype=np.float32)
    img.pixels.foreach_get(px)
    rgba = px.reshape(-1, 4)
    rgba[:, :3] = np.clip(rgba[:, :3] @ np.array([0.2126, 0.7152, 0.0722], np.float32) + GREY_LIFT, 0, 1)[:, None]
    img.pixels.foreach_set(px)
    img.save()
    bpy.data.images.remove(img)


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    if len(args) != 3:
        raise ValueError("usage: -- <spec.json> <mhassets> <out_characters_dir>")
    spec_path, root, out_root = (os.path.abspath(a) for a in args)
    with open(spec_path, encoding="utf-8") as f:
        d = json.load(f)
    cid = d.get("id")
    if not isinstance(cid, str) or not re.fullmatch(r"Custom_[0-9a-f]+", cid):
        raise ValueError(f"spec id must match ^Custom_[0-9a-f]+$, got {cid!r}")
    name = d.get("name")
    if not isinstance(name, str) or not name.strip():
        raise ValueError("spec name must be a non-empty string")

    def folders(kind):
        return os.listdir(os.path.join(root, kind))

    gender, age = number(d, "gender", 0, 1), number(d, "age", 18, 75)
    race = {r: number(d, r, 0, 1) for r in ("asian", "african", "caucasian")}
    if not any(race.values()):
        raise ValueError("spec: asian, african and caucasian are all 0")
    band = "young" if age < 40 else "middleage" if age < 60 else "old"
    colour = choice(d, "hairColor", HAIR)
    garment = choice(d, "outfit", folders("clothes"))

    make_people.setup(root)
    person = {
        "person": name, "gender": gender, "race": race, "tone": None, "hair_dark": HAIR[colour],
        "skin": f"{band}_{max(race, key=race.get)}_{'male' if gender >= 0.5 else 'female'}",
        "hair": choice(d, "hair", folders("hair") + ["none"]),
        "eyebrows": choice(d, "eyebrows", folders("eyebrows")),
        "eyes": choice(d, "eyes", [f[:-6] for f in folders("eyes/materials") if f.endswith(".mhmat")]),
        "shoes": choice(d, "shoes", folders("clothes")),
        # MPFB age macro: 0.1875 = 10 years, 0.5 = 25, 1.0 = 90
        "macro": {"age": 0.5 + (age - 25) * (0.5 / 65 if age >= 25 else 0.3125 / 15),
                  **{k: number(d, k, 0, 1) for k in ("weight", "muscle", "proportions")}},
        "targets": face_targets(d.get("face") or {}),
    }
    if colour == "grey":
        person["recolor"] = grey
    stands = number(d, "heightM", 0.5, 2.5)

    final = os.path.join(out_root, cid)
    tmp, old = (os.path.join(out_root, f".{cid}.{tag}-{os.getpid()}") for tag in ("tmp", "old"))
    try:
        os.makedirs(tmp)
        make_people.bake_character(root, tmp, cid, person, "custom", garment, name, {"stands_m": stands}, LIMIT)
        if os.path.exists(final):
            os.rename(final, old)
        try:
            os.rename(tmp, final)
        except OSError:
            if os.path.exists(old):
                os.rename(old, final)
            raise
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        shutil.rmtree(old, ignore_errors=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print("ERROR: " + " ".join(f"{e}".split() or [type(e).__name__]), file=sys.stderr, flush=True)
        sys.exit(1)
