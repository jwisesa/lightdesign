"""Build MakeHuman people in swappable outfits with MPFB 2, baked into the SLCH folders of convert_characters.py.

MPFB (GPL-3.0) and the CC0 "MakeHuman system assets" pack stay under tools/ (gitignored); nothing of MPFB is
shipped. Unpack them to tools/mpfb_ext/ and tools/mhassets/, link tools/mpfb_ext/mpfb to
tools/blender_user/extensions/user_default/mpfb, then from the repo root:

  BLENDER_USER_RESOURCES="$PWD/tools/blender_user" tools/Blender.app/Contents/MacOS/Blender -b --factory-startup \
      --disable-autoexec --offline-mode --python-exit-code 1 -P tools_scripts/make_people.py -- tools/mhassets data/characters

BLENDER_USER_RESOURCES keeps the user's own Blender preferences untouched.
"""
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addon_utils
import bpy
import numpy as np
from mathutils import Vector

from convert_characters import POSES, aim, bone_world, convert_texture, pose_state, write_mesh, write_skin

PACK_URL = "https://files.makehumancommunity.org/asset_packs/makehuman_system_assets/makehuman_system_assets_cc0.zip"
LICENSE = ("MakeHuman system assets (body, skin, hair, eyes, clothes), released as CC0 1.0 by their authors. "
           "Built with MPFB 2, which is a tool only and is not included.")
LIMIT = 40_000
# One pair of shoes per person, so that the face stays at one height across outfits.
WOMEN = {"casual": "female_casualsuit01", "formal": "female_elegantsuit01",
         "sport": "female_sportsuit01", "summer": "female_casualsuit02"}
MEN = {"casual": "male_casualsuit04", "formal": "male_elegantsuit01",
       "jacket": "male_casualsuit05", "work": "male_worksuit01"}
# Folder key -> person. Race weights, tones and hair darkening are chosen by eye (ASSUMED), not from measurements.
SEA = {"asian": 0.8, "african": 0.1, "caucasian": 0.1}
BLACK = 0.45   # multiplies the stored hair and eyebrow texture values


def person(name, gender, race, skin, hair, outfits, tone=None, hair_dark=None):
    return {"person": name, "gender": gender, "race": race, "skin": skin, "hair": hair, "shoes": "shoes04",
            "outfits": outfits, "tone": tone, "hair_dark": hair_dark}


PEOPLE = {
    "Female": person("East Asian woman", 0.0, {"asian": 1.0}, "young_asian_female", "ponytail01", WOMEN, None, BLACK),
    "Male": person("East Asian man", 1.0, {"asian": 1.0}, "young_asian_male", "short02", MEN, None, BLACK),
    "Female_sea": person("Southeast Asian woman", 0.0, SEA, "young_asian_female", "long01", WOMEN, "brown", BLACK),
    "Male_sea": person("Southeast Asian man", 1.0, SEA, "young_asian_male", "short04", MEN, "brown", BLACK),
    "Female_african": person("African woman", 0.0, {"african": 1.0}, "young_african_female", "ponytail01", WOMEN, None, BLACK),
    "Male_african": person("African man", 1.0, {"african": 1.0}, "young_african_male", "afro01", MEN, None, BLACK),
    "Female_caucasian": person("Caucasian woman", 0.0, {"caucasian": 1.0}, "young_caucasian_female", "long01", WOMEN),
    "Male_caucasian": person("Caucasian man", 1.0, {"caucasian": 1.0}, "young_caucasian_male", "short01", MEN),
}
# game_engine rig: our chain names (convert_characters.py) -> its bone names
BONES = {"UpperArm": "upperarm", "Forearm": "lowerarm", "Hand": "hand", "Finger2": "middle_01",
         "Thigh": "thigh", "Calf": "calf", "Foot": "foot", "Spine": "spine_01", "Neck": "neck_01"}


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def mhmat(path):
    """Texture paths of a .mhmat, after checking that it declares CC0."""
    text = open(path, encoding="utf-8").read()
    if "CC0" not in text:
        raise RuntimeError(f"{path}: does not say CC0")
    found = {}
    for line in text.splitlines():
        key, _, value = line.partition(" ")
        if key in ("diffuseTexture", "normalmapTexture"):
            file = os.path.normpath(os.path.join(os.path.dirname(path), value.strip()))
            if os.path.dirname(file) != os.path.dirname(path):
                raise RuntimeError(f"{path}: texture outside its folder")
            found[key] = file
    return found


def asset(root, kind, name):
    path = os.path.join(root, kind, name, name + ".mhclo")
    if "CC0" not in open(path, encoding="utf-8").read(4000):
        raise RuntimeError(f"{path}: does not say CC0")
    return path


def darken(path, factor):
    img = bpy.data.images.load(path)
    img.colorspace_settings.name = "Non-Color"
    img.alpha_mode = "CHANNEL_PACKED"
    px = np.empty(len(img.pixels), dtype=np.float32)
    img.pixels.foreach_get(px)
    px.reshape(-1, 4)[:, :3] *= factor
    img.pixels.foreach_set(px)
    img.save()
    bpy.data.images.remove(img)


def build(root, out_root, sex, spec, outfit, garment):
    bake_character(root, os.path.join(out_root, f"MH_Adult_{sex}_{outfit}"), f"MH_Adult_{sex}_{outfit}", spec, outfit, garment,
                   f"{spec['person']}, {outfit}")


def bake_character(root, out, cid, spec, outfit, garment, title, extra=None, limit=LIMIT):
    """One person into the folder `out`. Optional spec keys: macro, targets [(path, weight)], eyes, eyebrows,
    recolor(path); "hair" may be "none"; `extra` is added to the manifest."""
    from bl_ext.user_default.mpfb.services.humanservice import HumanService
    from bl_ext.user_default.mpfb.services.targetservice import TargetService

    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    macro = TargetService.get_default_macro_info_dict()
    macro["gender"] = spec["gender"]
    macro["race"] = {r: spec["race"].get(r, 0.0) for r in ("asian", "caucasian", "african")}
    macro.update(spec.get("macro", {}))
    body = HumanService.create_human(macro_detail_dict=macro)
    for path, weight in spec.get("targets", ()):   # before the rig and clothes, which fit to the shape
        TargetService.load_target(body, path, weight=weight)
    arm = HumanService.add_builtin_rig(body, "game_engine")

    skin = os.path.join(root, "skins", spec["skin"], spec["skin"] + ".mhmat")
    eye_mat = os.path.join(root, "eyes", "materials", spec.get("eyes", "brown") + ".mhmat")
    used = [skin, eye_mat]
    parts = [("body", body, mhmat(skin), False, True)]   # name, object, textures, alpha, skin
    for name, kind, kind_name, atype, alpha in (("eyes", "eyes", "low-poly", "Eyes", True),
                                                ("hair", "hair", spec["hair"], "Hair", True),
                                                ("outfit", "clothes", garment, "Clothes", False),
                                                ("shoes", "clothes", spec["shoes"], "Clothes", False),
                                                ("eyebrows", "eyebrows", spec.get("eyebrows", "eyebrow001"), "Eyebrows", True)):
        if name == "hair" and kind_name == "none":
            continue
        path = asset(root, kind, kind_name)
        obj = HumanService.add_mhclo_asset(path, body, asset_type=atype, subdiv_levels=0, material_type="NONE")
        mat = eye_mat if name == "eyes" else os.path.splitext(path)[0] + ".mhmat"
        used += [path, os.path.splitext(path)[0] + ".obj"] + ([] if name == "eyes" else [mat])
        parts.append((name, obj, mhmat(mat), alpha, False))

    os.makedirs(out, exist_ok=True)
    materials = []
    for name, _, tex, alpha, is_skin in parts:
        entry = {"name": name, "albedo": name + ".png", "normal": None, "alpha": alpha, "skin": is_skin}
        convert_texture(tex["diffuseTexture"], os.path.join(out, entry["albedo"]))
        used.append(tex["diffuseTexture"])
        if spec["hair_dark"] and name in ("hair", "eyebrows"):
            darken(os.path.join(out, entry["albedo"]), spec["hair_dark"])
        if "recolor" in spec and name in ("hair", "eyebrows"):
            spec["recolor"](os.path.join(out, entry["albedo"]))
        if "normalmapTexture" in tex:
            entry["normal"] = name + "_normal.png"
            convert_texture(tex["normalmapTexture"], os.path.join(out, entry["normal"]))
            used.append(tex["normalmapTexture"])
        materials.append(entry)

    poses, states, standing_src = {}, {}, None
    for pose in POSES:
        for pb in arm.pose.bones:
            pb.matrix_basis.identity()
        for side, s in (("l", 1), ("r", -1)):
            for bone, child, target in POSES[pose]:
                if bone != "Spine":
                    aim(arm, f"{BONES[bone]}_{side}", f"{BONES[child]}_{side}", target(s))
                elif side == "l":
                    aim(arm, BONES[bone], BONES[child], target(s))
        bpy.context.view_layer.update()
        poses[pose], src, origin = bake(arm, parts, os.path.join(out, pose + ".mesh"), pose, limit)
        states[pose] = pose_state(arm, origin)
        if pose == "standing":
            standing_src = src
    roles = {"pelvis": "pelvis", "neck": "neck_01", "head": "head"}
    for s in "LR":
        for role, bone in (("thigh", "thigh"), ("calf", "calf"), ("foot", "foot"), ("upperArm", "upperarm"), ("forearm", "lowerarm")):
            roles[role + s] = f"{bone}_{s.lower()}"
    write_skin(os.path.join(out, "skin.bin"), arm, [part[1] for part in parts], standing_src, states, roles)

    with open(os.path.join(out, "manifest.json"), "w") as f:
        json.dump({"id": cid, "name": title, "person": spec["person"], "outfit": outfit,
                   **({"skin_tone": spec["tone"]} if spec["tone"] else {}),
                   "source": "https://static.makehumancommunity.org/assets/assetpacks/makehuman_system_assets.html",
                   "license": "CC0-1.0", "license_note": LICENSE, "height_m": poses["standing"]["height"],
                   "materials": materials, "poses": poses, **(extra or {})}, f, indent=2)
    with open(os.path.join(out, "SOURCE.json"), "w") as f:
        json.dump({"id": cid, "license": "CC0-1.0", "pack": "makehuman_system_assets", "pack_url": PACK_URL,
                   "mpfb_version": "2.0.18 (nightly mpfb2-20261207)",
                   "files": {os.path.relpath(p, root): {"sha256": sha256(p), "size": os.path.getsize(p)} for p in used}}, f, indent=2)


def bake(arm, parts, path, pose, limit=LIMIT):
    """All parts into one mesh, one group per material, as convert_characters.bake does for one object."""
    graph = bpy.context.evaluated_depsgraph_get()
    meshes = []
    for _, obj, _, _, _ in parts:
        ev = obj.evaluated_get(graph)   # applies the helper and under-clothes masks, then the armature
        me = ev.to_mesh()
        me.calc_loop_triangles()
        meshes.append((ev, me, [ev.matrix_world @ v.co for v in me.vertices]))
    floor = min(p.z for _, _, pts in meshes for p in pts)
    top = max(p.z for _, _, pts in meshes for p in pts)
    pelvis = bone_world(arm, "pelvis")

    def app(p):
        return (p.x - pelvis.x, p.z - floor, -(p.y - pelvis.y))

    verts, index, groups, src = [], {}, {}, []
    for part, (ev, me, pts) in enumerate(meshes):
        nmat = ev.matrix_world.to_3x3().inverted().transposed()
        uvs = me.uv_layers.active.data
        out = groups.setdefault(part, [])
        for tri in me.loop_triangles:
            for loop, vi in zip(tri.loops, tri.vertices):
                n = (nmat @ Vector(me.corner_normals[loop].vector)).normalized()
                uv = uvs[loop].uv
                key = (part, vi, round(n.x, 3), round(n.y, 3), round(n.z, 3), round(uv.x, 5), round(uv.y, 5))
                i = index.get(key)
                if i is None:
                    i = index[key] = len(verts)
                    verts.append((app(pts[vi]), (n.x, n.z, -n.y), (uv.x, 1 - uv.y)))
                    src.append((part, vi, loop))
                out.append(i)

    eyes = meshes[1][2]   # parts[1], whether or not there is hair
    face = app(Vector((sum(p.x for p in eyes) / len(eyes), min(p.y for p in eyes),
                       sum(p.z for p in eyes) / len(eyes))))   # front of the eyeballs
    seat = None
    if pose.startswith("seated"):
        hips = [bone_world(arm, f"thigh_{s}") for s in "lr"]
        under = [p.z for _, _, pts in meshes for p in pts for h in hips if (p.x - h.x) ** 2 + (p.y - h.y) ** 2 < 0.07 ** 2]
        seat = round(min(under) - floor, 4)
    triangles = sum(len(g) for g in groups.values()) // 3
    print(f"BAKED {path}: {triangles} tris, height {top - floor:.3f}, face {face}, seat {seat}, "
          f"per part {[len(groups[i]) // 3 for i in range(len(parts))]}")
    if triangles > limit:
        raise RuntimeError(f"{path}: over {limit} triangles")
    write_mesh(path, verts, groups)
    for ev, _, _ in meshes:
        ev.to_mesh_clear()
    return ({"file": os.path.basename(path), "face": [round(x, 4) for x in face], "seat_height": seat, "height": round(top - floor, 4)},
            src, (pelvis.x, floor, -pelvis.y))


def setup(root):
    """Enable MPFB and check that the asset pack is CC0."""
    addon_utils.enable("bl_ext.user_default.mpfb", default_set=True, handle_error=None)
    for key, entry in json.load(open(os.path.join(root, "packs", "makehuman_system_assets.json"))).items():
        if entry["license"] != "CC0":
            raise RuntimeError(f"pack entry {key} is not CC0")


if __name__ == "__main__":   # build_character.py imports bake_character
    args = sys.argv[sys.argv.index("--") + 1:]
    root_dir = os.path.abspath(args[0])
    setup(root_dir)
    for sex_name, person_spec in PEOPLE.items():
        for outfit_name, garment_name in person_spec["outfits"].items():
            build(root_dir, os.path.abspath(args[1]), sex_name, person_spec, outfit_name, garment_name)
