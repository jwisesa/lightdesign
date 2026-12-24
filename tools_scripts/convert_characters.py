"""Bake the Microsoft Rocketbox FBX characters into static posed meshes for the Swift app.

Run from the repo root (offline, no autoexec):
  tools/Blender.app/Contents/MacOS/Blender -b --factory-startup --disable-autoexec --offline-mode \
      --python-exit-code 1 -P tools_scripts/convert_characters.py -- data/characters_src data/characters

Output per character, in <out>/<id>/:
  manifest.json   name, source, license, height, materials, poses (face point, seat height)
  <pose>.mesh (see POSES)   little-endian:
      4s "SLCH", u32 version=1, u32 vertexCount, u32 groupCount,
      groupCount x (u32 materialIndex, u32 indexCount),
      f32 positions[3*v], f32 normals[3*v], f32 uvs[2*v] (v=0 at the image top),
      u32 indices[sum indexCount]
      Metres, Y up, character faces +Z, feet on y = 0, centred on the pelvis (standing).
  skin.bin        skeleton and linear-blend weights for the vertices of standing.mesh, little-endian:
      4s "SKIN", u32 version=1, u32 headerBytes, u32 vertexCount, JSON header
      {joints: [{parent, head}] (parents first, rest pose), roles: {name: joint, see FACE_BONES}, poses: {pose: {root, q}}},
      f32 restPositions[3*v], f32 restNormals[3*v], u8 joints[4*v], f32 weights[4*v]
      A vertex in a pose is sum w * (q * (rest - head) + posedHead); q is the joint's world turn from rest.
  *.png           albedo (sRGB) and normal maps, at most 2048 px
"""
import array
import json
import os
import struct
import sys

import bpy
from mathutils import Matrix, Vector

IDS = ["Male_Adult_01", "Female_Adult_01", "Female_Child_01", "Business_Male_01"]
LICENSE = ("Microsoft Rocketbox Avatar Library, Copyright (c) Microsoft Corporation. MIT License: use, copy, modify "
           "and distribute permitted provided the copyright and permission notice are kept; provided \"as is\", "
           "without warranty of any kind.")
SOURCE = "https://github.com/microsoft/Microsoft-Rocketbox"

# Bone directions in Blender world space (Z up, character faces -Y, its left is +X).
# s = +1 for the left side, -1 for the right. (bone, child that marks its direction, target direction)
ARMS_STANDING = [("UpperArm", "Forearm", lambda s: (0.13 * s, 0.03, -1)),
                 ("Forearm", "Hand", lambda s: (0.04 * s, -0.16, -1)),
                 ("Hand", "Finger2", lambda s: (-0.03 * s, -0.12, -1))]
ARMS_SEATED = [("UpperArm", "Forearm", lambda s: (0.12 * s, -0.10, -1)),
               ("Forearm", "Hand", lambda s: (-0.12 * s, -1, -0.52)),
               ("Hand", "Finger2", lambda s: (-0.08 * s, -1, -0.18))]
LEGS_SEATED = [("Thigh", "Calf", lambda s: (0.10 * s, -1, 0.0)),
               ("Calf", "Foot", lambda s: (0.01 * s, 0.04, -1))]
# Pose presets (ASSUMED by eye, not motion capture). The right side (s = -1) gestures and points.
SPINE_LEAN = [("Spine", "Neck", lambda s: (0.0, -0.38, 1))]
LEGS_WALK = [("Thigh", "Calf", lambda s: (0.02 * s, -0.36 * s, -1)),
             ("Calf", "Foot", lambda s: (0.01 * s, -0.08 if s > 0 else 0.6, -1))]
ARMS_WALK = [("UpperArm", "Forearm", lambda s: (0.12 * s, 0.30 * s, -1)),
             ("Forearm", "Hand", lambda s: (0.05 * s, 0.30 * s - 0.22, -1)),
             ("Hand", "Finger2", lambda s: (0.0, 0.25 * s - 0.2, -1))]
ARMS_LEAN = [("UpperArm", "Forearm", lambda s: (0.14 * s, -0.45, -1)),
             ("Forearm", "Hand", lambda s: (-0.18 * s, -1, -0.25)),
             ("Hand", "Finger2", lambda s: (-0.15 * s, -1, -0.15))]


# Role in skin.bin -> face bone, without the "Bip01 " prefix. Every Rocketbox head has them, the children's too.
FACE_BONES = {"jaw": "MJaw", "lipTop": "MUpperLip", "lipBottom": "MBottomLip", "browMid": "MMiddleEyebrow",
              **{role + s: s + bone for s in "LR" for role, bone in (
                  ("eye", "Eye"), ("lidTop", "EyeBlinkTop"), ("lidBottom", "EyeBlinkBottom"), ("browIn", "InnerEyebrow"),
                  ("browOut", "OuterEyebrow"), ("mouth", "MouthCorner"), ("mouthTop", "Upperlip"), ("mouthBottom", "MouthBottom"),
                  ("fold", "Caninus"), ("cheek", "Cheek"))}}


def right_arm(rest, upper, fore, hand):
    """`rest` for the left arm; the right arm takes these targets instead."""
    right = {"UpperArm": upper, "Forearm": fore, "Hand": hand}
    return [(b, c, lambda s, t=t, v=right[b]: t(s) if s > 0 else v) for b, c, t in rest]


TALK = ((-0.20, -0.12, -1), (0.12, -0.90, 0.28), (0.10, -1, 0.30))
POSES = {
    "standing": ARMS_STANDING,
    "seated": LEGS_SEATED + ARMS_SEATED,
    "talk": right_arm(ARMS_STANDING, *TALK),
    "seated_talk": LEGS_SEATED + right_arm(ARMS_SEATED, *TALK),
    "point": right_arm(ARMS_STANDING, (-0.15, -1, -0.10), (-0.05, -1, 0.02), (-0.03, -1, 0.0)),
    "walk": LEGS_WALK + ARMS_WALK,
    "lean": SPINE_LEAN + ARMS_LEAN,
}


def aim(arm, bone, child, target):
    """Rotate a pose bone about its head so that bone -> child points along `target` (world)."""
    bpy.context.view_layer.update()
    pb, pc = arm.pose.bones[bone], arm.pose.bones[child]
    to_arm = arm.matrix_world.to_3x3().normalized().inverted()
    now = (pc.head - pb.head).normalized()
    rot = now.rotation_difference((to_arm @ Vector(target)).normalized()).to_matrix().to_4x4()
    pivot = Matrix.Translation(pb.head)
    pb.matrix = pivot @ rot @ pivot.inverted() @ pb.matrix


def bone_world(arm, name):
    return arm.matrix_world @ arm.pose.bones[name].head


def convert_texture(src, dst, limit=2048):
    img = bpy.data.images.load(src)
    img.colorspace_settings.name = "Non-Color"   # keep the stored bytes
    img.alpha_mode = "CHANNEL_PACKED"
    w, h = img.size
    if max(w, h) > limit:
        k = limit / max(w, h)
        img.scale(round(w * k), round(h * k))
    img.file_format = "PNG"
    img.filepath_raw = dst
    img.save()
    bpy.data.images.remove(img)


def to_app(v):
    return (v.x, v.z, -v.y)


def bone_order(arm):
    """Bones with every parent before its children."""
    out = []

    def walk(b):
        out.append(b)
        for c in b.children:
            walk(c)
    for b in arm.data.bones:
        if b.parent is None:
            walk(b)
    return out


def pose_state(arm, origin):
    """Each joint's world turn from rest (app axes) and the root's place, for the pose the armature is in."""
    bones = bone_order(arm)
    turns = []
    for b in bones:
        now = (arm.matrix_world @ arm.pose.bones[b.name].matrix).to_3x3().normalized().to_quaternion()
        rest = (arm.matrix_world @ b.matrix_local).to_3x3().normalized().to_quaternion()
        q = now @ rest.inverted()
        turns.append([round(c, 7) for c in (q.x, q.z, -q.y, q.w)])
    head = to_app(arm.matrix_world @ arm.pose.bones[bones[0].name].head)
    return {"root": [head[k] - origin[k] for k in range(3)], "q": turns}


def write_skin(path, arm, objs, src, states, roles):
    """`src`: (part, vertex, loop) of every vertex of standing.mesh; `objs` the parts; `roles` name -> bone name."""
    bones = bone_order(arm)
    index = {b.name: i for i, b in enumerate(bones)}
    if sum(b.parent is None for b in bones) != 1 or len(bones) > 256:
        raise RuntimeError(f"{path}: {len(bones)} bones, or more than one root")
    for pb in arm.pose.bones:
        pb.matrix_basis.identity()
    bpy.context.view_layer.update()
    graph = bpy.context.evaluated_depsgraph_get()
    parts = []
    for obj in objs:
        ev = obj.evaluated_get(graph)
        world = ev.matrix_world.copy()
        parts.append((ev, ev.to_mesh(), world, world.to_3x3().inverted().transposed(), [g.name for g in obj.vertex_groups]))
    positions, normals, joints, weights = array.array("f"), array.array("f"), array.array("B"), array.array("f")
    for part, vi, loop in src:
        _, me, world, nmat, names = parts[part]
        positions.extend(to_app(world @ me.vertices[vi].co))
        normals.extend(to_app((nmat @ Vector(me.corner_normals[loop].vector)).normalized()))
        w = sorted(((g.weight, index[names[g.group]]) for g in me.vertices[vi].groups
                    if g.weight > 0 and names[g.group] in index and bones[index[names[g.group]]].use_deform), reverse=True)[:4]
        total = sum(x for x, _ in w)
        w = [(x / total, j) for x, j in w] if total else [(1.0, 0)]   # unweighted vertices ride the root, which never turns
        w += [(0.0, 0)] * (4 - len(w))
        joints.extend(j for _, j in w)
        weights.extend(x for x, _ in w)
    for ev, *_ in parts:
        ev.to_mesh_clear()
    header = json.dumps({"joints": [{"parent": index[b.parent.name] if b.parent else -1,
                                     "head": list(to_app(arm.matrix_world @ b.head_local))} for b in bones],
                         "roles": {k: index[v] for k, v in roles.items()}, "poses": states}).encode()
    with open(path, "wb") as f:
        f.write(struct.pack("<4sIII", b"SKIN", 1, len(header), len(src)))
        f.write(header)
        for a in (positions, normals, joints, weights):
            a.tofile(f)


def bake(arm, obj, prefix, pose):
    for pb in arm.pose.bones:
        pb.matrix_basis.identity()
    for side, s in (("L", 1), ("R", -1)):
        name = lambda b: f"{prefix} {side} {b}"
        for bone, child, target in POSES[pose]:
            if bone != "Spine":
                aim(arm, name(bone), name(child), target(s))
            elif side == "L":   # one spine, without a side in its names
                aim(arm, f"{prefix} Spine", f"{prefix} Neck", target(s))
    bpy.context.view_layer.update()

    ev = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    me = ev.to_mesh()
    me.calc_loop_triangles()
    world = ev.matrix_world
    nmat = world.to_3x3().inverted().transposed()
    uvs = me.uv_layers.active.data
    corner_n = me.corner_normals
    pts = [world @ v.co for v in me.vertices]

    pelvis = bone_world(arm, f"{prefix} Pelvis")
    floor = min(p.z for p in pts)
    # Blender (x, y, z) -> app (x, z, -y): a proper rotation, so winding and normals carry over.
    def app(p):
        return (p.x - pelvis.x, p.z - floor, -(p.y - pelvis.y))

    verts, index, groups, src = [], {}, {}, []
    for tri in me.loop_triangles:
        out = groups.setdefault(tri.material_index, [])
        for loop, vi in zip(tri.loops, tri.vertices):
            n = (nmat @ Vector(corner_n[loop].vector)).normalized()
            uv = uvs[loop].uv
            key = (vi, round(n.x, 3), round(n.y, 3), round(n.z, 3), round(uv.x, 5), round(uv.y, 5))
            i = index.get(key)
            if i is None:
                i = index[key] = len(verts)
                verts.append((app(pts[vi]), (n.x, n.z, -n.y), (uv.x, 1 - uv.y)))
                src.append((0, vi, loop))
            out.append(i)

    eyes = (bone_world(arm, f"{prefix} LEye") + bone_world(arm, f"{prefix} REye")) / 2
    face = app(eyes + Vector((0, -0.02, 0)))   # 2 cm in front of the eye joints (assumed)
    seat = None
    if pose.startswith("seated"):
        hips = [bone_world(arm, f"{prefix} {s} Thigh") for s in "LR"]
        under = [p.z for p in pts for h in hips if (p.x - h.x) ** 2 + (p.y - h.y) ** 2 < 0.07 ** 2]
        seat = min(under) - floor
    height = max(p.z for p in pts) - floor
    ev.to_mesh_clear()
    return verts, groups, face, seat, height, src, (pelvis.x, floor, -pelvis.y)


def write_mesh(path, verts, groups):
    order = sorted(groups)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sIII", b"SLCH", 1, len(verts), len(order)))
        for m in order:
            f.write(struct.pack("<II", m, len(groups[m])))
        for k in range(3):
            array.array("f", [x for v in verts for x in v[k]]).tofile(f)
        array.array("I", [i for m in order for i in groups[m]]).tofile(f)


def convert(src_root, out_root, cid):
    src, out = os.path.join(src_root, cid), os.path.join(out_root, cid)
    os.makedirs(out, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=os.path.join(src, cid + ".fbx"), use_anim=False)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    obj = next(o for o in bpy.data.objects if o.type == "MESH")
    prefix = arm.name.split()[0]   # "Bip01" or "Bip02"

    files = os.listdir(src)
    materials = []
    for mat in obj.data.materials:
        stem = mat.name            # e.g. m002_body, m002_opacity
        entry = {"name": stem, "albedo": None, "normal": None, "alpha": stem.endswith("opacity")}
        for slot, suffix in (("albedo", "_color.tga"), ("normal", "_normal.tga")):
            if stem + suffix in files:
                entry[slot] = stem + suffix[:-4] + ".png"
                convert_texture(os.path.join(src, stem + suffix), os.path.join(out, entry[slot]))
        if entry["albedo"] is None:
            raise RuntimeError(f"{cid}: no color texture for material {stem}")
        materials.append(entry)

    poses, standing_height = {}, None
    states, standing_src = {}, None
    for pose in POSES:
        verts, groups, face, seat, height, src, origin = bake(arm, obj, prefix, pose)
        states[pose] = pose_state(arm, origin)
        if pose == "standing":
            standing_src = src
        write_mesh(os.path.join(out, pose + ".mesh"), verts, groups)
        poses[pose] = {"file": pose + ".mesh", "face": [round(x, 4) for x in face],
                       "seat_height": None if seat is None else round(seat, 4), "height": round(height, 4)}
        standing_height = standing_height or round(height, 4)
        print(f"BAKED {cid} {pose}: {len(verts)} verts, height {height:.3f}, face {face}, seat {seat}")

    roles = {"pelvis": f"{prefix} Pelvis", "neck": f"{prefix} Neck", "head": f"{prefix} Head"}
    for s in "LR":
        for role, bone in (("thigh", "Thigh"), ("calf", "Calf"), ("foot", "Foot"), ("upperArm", "UpperArm"), ("forearm", "Forearm")):
            roles[role + s] = f"{prefix} {s} {bone}"
    roles.update({role: f"{prefix} {bone}" for role, bone in FACE_BONES.items()})
    write_skin(os.path.join(out, "skin.bin"), arm, [obj], standing_src, states, roles)

    with open(os.path.join(out, "manifest.json"), "w") as f:
        json.dump({"id": cid, "name": cid.replace("_", " "), "source": SOURCE, "license": "MIT",
                   "license_note": LICENSE, "height_m": standing_height, "materials": materials, "poses": poses}, f, indent=2)


if __name__ == "__main__":   # convert_props.py imports the writers
    args = sys.argv[sys.argv.index("--") + 1:]
    for cid in args[2:] or IDS:   # extra ids: fetch_rocketbox.py
        convert(os.path.abspath(args[0]), os.path.abspath(args[1]), cid)
