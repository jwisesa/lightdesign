"""Bake Renderpeople rigged samples (FBX, A-pose) into app characters, with the writers of convert_characters.py.

  tools/Blender.app/Contents/MacOS/Blender -b --factory-startup --disable-autoexec --offline-mode \
      --python-exit-code 1 -P tools_scripts/convert_renderpeople.py -- data/local/renderpeople/rigged data/local/characters

Renderpeople's licence does not allow passing the 3D data on: input and output stay in data/local/ (not in git or dist).
<src>/<name>/ holds rp_<name>_yup_a.fbx and tex/.
"""
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
import numpy as np

import convert_characters as cc

PEOPLE = {"eric_rigged_001": ("RP_Adult_Male_eric", "Eric (Renderpeople)"),
          "carla_rigged_001": ("RP_Adult_Female_carla", "Carla (Renderpeople)"),
          "claudia_rigged_002": ("RP_Adult_Female_claudia", "Claudia (Renderpeople)")}
# Renderpeople bone -> the Rocketbox name the converter poses by (without the "Bip01 " prefix)
BONES = {"hip": "Pelvis", "spine_01": "Spine", "neck": "Neck", "head": "Head", "eye_l": "LEye", "eye_r": "REye",
         "jaw": "MJaw", "eyelid_l": "LEyeBlinkTop", "eyelid_r": "REyeBlinkTop", "eyebrow_l": "LInnerEyebrow",
         "eyebrow_r": "RInnerEyebrow", "mouth_l": "LMouthCorner", "mouth_r": "RMouthCorner"}
for side, s in (("l", "L"), ("r", "R")):
    for bone, to in (("upperarm", "UpperArm"), ("lowerarm", "Forearm"), ("hand", "Hand"), ("middle_01", "Finger2"),
                     ("upperleg", "Thigh"), ("lowerleg", "Calf"), ("foot", "Foot")):
        BONES[f"{bone}_{side}"] = f"{s} {to}"
TEXTURE = 4096   # one atlas holds the whole person, face included
NORMAL_STRENGTH = 0.4


def soften(path):
    """Full strength the scanned normals shade in lumps in the app's renderer (strength chosen by eye)."""
    img = bpy.data.images.load(path)
    img.colorspace_settings.name = "Non-Color"
    px = np.empty(len(img.pixels), dtype=np.float32)
    img.pixels.foreach_get(px)
    rgba = px.reshape(-1, 4)
    rgba[:, :2] = 0.5 + (rgba[:, :2] - 0.5) * NORMAL_STRENGTH
    img.pixels.foreach_set(px)
    img.save()
    bpy.data.images.remove(img)


def convert(src_root, out_root, name):
    cid, title = PEOPLE[name]
    src, out = os.path.join(src_root, name), os.path.join(out_root, cid)
    os.makedirs(out, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=os.path.join(src, f"rp_{name}_yup_a.fbx"), use_anim=False)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    obj = next(o for o in bpy.data.objects if o.type == "MESH")
    for old, new in BONES.items():
        arm.data.bones[old].name = "Bip01 " + new   # the vertex groups follow

    # one material for skin, hair and clothes: the skin shading suits all of it; "scan" keeps the skin tone choice off the clothes
    materials = [{"name": "scan", "albedo": "albedo.png", "normal": "normal.png", "alpha": False, "skin": True}]
    for suffix, dst in (("dif", "albedo.png"), ("norm", "normal.png")):
        cc.convert_texture(os.path.join(src, "tex", f"rp_{name}_{suffix}.jpg"), os.path.join(out, dst), TEXTURE)
    soften(os.path.join(out, "normal.png"))

    poses, states, standing_src = {}, {}, None
    for pose in cc.POSES:
        verts, groups, face, seat, height, verts_src, origin = cc.bake(arm, obj, "Bip01", pose)
        states[pose] = cc.pose_state(arm, origin)
        if pose == "standing":
            standing_src = verts_src
        cc.write_mesh(os.path.join(out, pose + ".mesh"), verts, groups)
        poses[pose] = {"file": pose + ".mesh", "face": [round(x, 4) for x in face],
                       "seat_height": None if seat is None else round(seat, 4), "height": round(height, 4)}
        print(f"BAKED {cid} {pose}: {len(verts)} verts, height {height:.3f}, seat {seat}")

    roles = {"pelvis": "Bip01 Pelvis", "neck": "Bip01 Neck", "head": "Bip01 Head"}
    for s in "LR":
        for role, bone in (("thigh", "Thigh"), ("calf", "Calf"), ("foot", "Foot"), ("upperArm", "UpperArm"), ("forearm", "Forearm")):
            roles[role + s] = f"Bip01 {s} {bone}"
    roles.update({k: f"Bip01 {v}" for k, v in cc.FACE_BONES.items() if arm.data.bones.get(f"Bip01 {v}")})
    cc.write_skin(os.path.join(out, "skin.bin"), arm, [obj], standing_src, states, roles)

    with open(os.path.join(out, "manifest.json"), "w") as f:
        json.dump({"id": cid, "name": title, "source": "https://renderpeople.com/free-3d-people/",
                   "license": "Renderpeople free models, local use only", "height_m": poses["standing"]["height"],
                   # the same ASSUMED casting heights the app gives its other adults
                   "stands_m": 1.75 if "_Male_" in cid else 1.65,
                   "materials": materials, "poses": poses}, f, indent=2)


args = sys.argv[sys.argv.index("--") + 1:]
for person in args[2:] or PEOPLE:
    convert(os.path.abspath(args[0]), os.path.abspath(args[1]), person)
