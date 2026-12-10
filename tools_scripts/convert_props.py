"""Bake the Poly Haven glTF models (fetch_polyhaven.py) into static meshes for the Swift app.

Run from the repo root (offline, no autoexec):
  tools/Blender.app/Contents/MacOS/Blender -b --factory-startup --disable-autoexec --offline-mode \
      --python-exit-code 1 -P tools_scripts/convert_props.py -- data/props_src data/props

Output per prop, in <out>/<id>/: manifest.json, standing.mesh (SLCH, see convert_characters.py),
diffuse and normal PNGs (<= 1024 px), SOURCE.json.
WoodenChair_01 is downloaded but not baked: it is 2.27 m tall, both in the glTF and as published.
 Metres, Y up, front +Z, footprint centred, bottom at y = 0.
"""
import hashlib
import json
import os
import shutil
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
from mathutils import Vector

from convert_characters import convert_texture, write_mesh

LIMIT = 6000
# Explicit corrections, written into the manifest. Only where the glTF disagrees with the dimensions
# api.polyhaven.com/info/<id> publishes for the same asset (read 2026-12-08).
SCALE = {"steel_frame_shelves_01": (0.1, "glTF is 21.4 m tall; published dimension is 2.14 m")}
# Quarter turn about Y for a model whose front is +X, so that the app's front (+Z) is its front.
TURN = {"wooden_display_shelves_01"}
NAMES = {"GothicBed_01": "Bed", "ClassicNightstand_01": "Nightstand", "painted_wooden_cabinet": "Wooden cabinet",
         "ArmChair_01": "Armchair", "dining_table": "Dining table", "dining_chair_02": "Dining chair",
         "Sofa_01": "Sofa", "CoffeeTable_01": "Coffee table", "Shelf_01": "Shelf", "metal_office_desk": "Office desk",
         "modern_arm_chair_01": "Modern armchair", "steel_frame_shelves_01": "Steel shelves", "drawer_cabinet": "Drawer cabinet", "metal_stool_01": "Metal stool",
         "CoffeeCart_01": "Coffee cart", "bar_chair_round_01": "Bar stool", "round_wooden_table_02": "Round table",
         "gallinera_chair": "Cafe chair", "electric_stove": "Electric stove", "painted_wooden_chair_01": "Painted chair",
         "exterior_aircon_unit": "Aircon unit", "outdoor_table_chair_set_01": "Outdoor table set", "plastic_monobloc_chair_01": "Plastic chair",
         "street_lamp_01": "Street lamp", "fire_hydrant": "Fire hydrant", "metal_trash_can": "Trash can",
         "utility_box_01": "Utility box", "modular_street_seating": "Street seating", "covered_car": "Covered car",
         "concrete_road_barrier": "Road barrier", "steel_frame_shelves_03": "Warehouse shelves", "worn_metal_rack": "Metal rack",
         "barrel_03": "Barrel", "plastic_crate_02": "Plastic crate", "hand_truck": "Hand truck",
         "industrial_storage_cart": "Storage cart", "rollershutter_door": "Roller shutter", "cardboard_box_01": "Cardboard box",
         "SchoolDesk_01": "School desk", "SchoolChair_01": "School chair", "projector_screen": "Projector screen",
         "wooden_display_shelves_01": "Display shelves", "side_table_tall_01": "Side table", "wooden_bookshelf_worn": "Bookshelf",
         "BarberShopChair_01": "Barber chair", "ClassicConsole_01": "Console table", "GothicCommode_01": "Commode",
         "GreenChair_01": "Green chair", "Ottoman_01": "Ottoman", "Rockingchair_01": "Rocking chair",
         "mid_century_lounge_chair": "Lounge chair", "modern_coffee_table_01": "Modern coffee table", "coffee_table_round_01": "Round coffee table",
         "sofa_02": "Sofa 2", "sofa_03": "Sofa 3", "chinese_sofa": "Chinese sofa",
         "painted_wooden_bench": "Wooden bench", "painted_wooden_sofa": "Wooden sofa", "painted_wooden_table": "Painted table",
         "painted_wooden_stool": "Painted stool", "painted_wooden_nightstand": "Painted nightstand", "painted_wooden_shelves": "Painted shelves",
         "side_table_01": "Side table 2", "small_wooden_table_01": "Small table", "vintage_day_bed": "Day bed",
         "vintage_wooden_drawer_01": "Vintage drawers", "wooden_table_02": "Wooden table", "wooden_picnic_table": "Picnic table",
         "round_wooden_table_01": "Large round table", "metal_stool_02": "Metal stool 2", "metal_stool_03": "Metal bar stool",
         "folding_wooden_stool": "Folding stool", "chinese_screen_panels": "Folding screen", "hanging_industrial_lamp": "Hanging industrial lamp",
         "modern_ceiling_lamp_01": "Ceiling lamp", "industrial_wall_lamp": "Wall lamp", "industrial_wall_sconce": "Wall sconce",
         "industrial_pipe_lamp": "Pipe table lamp", "desk_lamp_arm_01": "Desk lamp", "vintage_oil_lamp": "Oil lamp",
         "lantern_chandelier_01": "Lantern chandelier", "chinese_chandelier": "Chinese chandelier", "security_light": "Security light",
         "street_lamp_02": "Wall street lamp", "mounted_fluorescent_lights": "Fluorescent fitting", "wooden_lantern_01": "Wooden lantern",
         "Television_01": "Television (CRT)", "television_02": "Small television", "ceiling_fan": "Ceiling fan",
         "vintage_microwave": "Microwave", "wall_clock": "Wall clock",
         "standing_chalkboard_01": "Chalkboard", "hanging_picture_frame_01": "Picture frame (portrait)", "hanging_picture_frame_02": "Picture frame (landscape)",
         "fancy_picture_frame_01": "Fancy picture frame", "ornate_mirror_01": "Mirror", "potted_plant_04": "Potted succulent",
         "WetFloorSign_01": "Wet floor sign", "wheelchair_01": "Wheelchair", "wooden_ladder": "Step ladder",
         "tool_cart": "Tool cart", "korean_fire_extinguisher_01": "Fire extinguisher", "old_tyre": "Tyre",
         "wooden_crate_01": "Wooden crate", "trashbag": "Trash bag", "vintage_grandfather_clock_01": "Grandfather clock",
         "boombox": "Boombox", "scandinavian_masonry_heater": "Masonry heater", "throw_pillows_01": "Throw pillows",
         "modern_wooden_cabinet": "Modern cabinet", "painted_wooden_cabinet_02": "Tall wooden cabinet", "painted_wooden_chair_02": "Painted chair 2",
         "drill_press_01": "Drill press", "steel_frame_shelves_02": "Narrow steel shelves", "portable_generator": "Portable generator",
         "barrel_stove": "Barrel stove", "utility_box_02": "Utility box 2", "concrete_road_barrier_02": "Tall road barrier",
         "chinese_tea_table": "Tea table", "chinese_armchair": "Chinese armchair", "chinese_stool": "Chinese stool",
         "chinese_cabinet": "Chinese cabinet", "chinese_console_table": "Chinese console table",
         # data/models (second source, same Poly Haven licence): bake with `-- data/models data/props`
         "large_castle_door": "Castle door", "rollershutter_window_02": "Roller shutter window", "industrial_coffee_table": "Industrial table",
         "vintage_cabinet_01": "Vintage hutch", "caged_hanging_light": "Caged work light", "wooden_stool_01": "Wooden stool",
         "WoodenTable_01": "Long wooden table", "metal_toolbox": "Metal toolbox"}
# classic_laptop is not baked: 0.65 x 0.54 x 0.49 m, in the glTF as in the API, is not a laptop.
# Catalog sections. Anything not listed shows under "Other".
CATEGORIES = {
    "Seating": "wooden_stool_01 ArmChair_01 dining_chair_02 Sofa_01 modern_arm_chair_01 metal_stool_01 bar_chair_round_01 gallinera_chair "
               "painted_wooden_chair_01 painted_wooden_chair_02 plastic_monobloc_chair_01 SchoolChair_01 BarberShopChair_01 GreenChair_01 "
               "Ottoman_01 Rockingchair_01 mid_century_lounge_chair sofa_02 sofa_03 chinese_sofa painted_wooden_bench painted_wooden_sofa "
               "painted_wooden_stool metal_stool_02 metal_stool_03 folding_wooden_stool wheelchair_01 chinese_armchair chinese_stool",
    "Tables": "industrial_coffee_table WoodenTable_01 dining_table CoffeeTable_01 metal_office_desk round_wooden_table_02 outdoor_table_chair_set_01 SchoolDesk_01 ClassicConsole_01 "
              "modern_coffee_table_01 coffee_table_round_01 painted_wooden_table side_table_01 side_table_tall_01 small_wooden_table_01 "
              "wooden_table_02 wooden_picnic_table round_wooden_table_01 chinese_tea_table chinese_console_table",
    "Storage": "vintage_cabinet_01 metal_toolbox painted_wooden_cabinet ClassicNightstand_01 Shelf_01 steel_frame_shelves_01 drawer_cabinet steel_frame_shelves_03 worn_metal_rack "
               "plastic_crate_02 cardboard_box_01 wooden_display_shelves_01 wooden_bookshelf_worn GothicCommode_01 painted_wooden_nightstand "
               "painted_wooden_shelves vintage_wooden_drawer_01 wooden_crate_01 modern_wooden_cabinet painted_wooden_cabinet_02 "
               "steel_frame_shelves_02 chinese_cabinet",
    "Furniture": "GothicBed_01 vintage_day_bed chinese_screen_panels fancy_picture_frame_01 hanging_picture_frame_01 hanging_picture_frame_02 "
                 "ornate_mirror_01 potted_plant_04 throw_pillows_01 vintage_grandfather_clock_01 wall_clock",
    "Practicals": "hanging_industrial_lamp modern_ceiling_lamp_01 industrial_wall_lamp industrial_wall_sconce industrial_pipe_lamp desk_lamp_arm_01 "
                  "vintage_oil_lamp lantern_chandelier_01 chinese_chandelier security_light street_lamp_01 street_lamp_02 mounted_fluorescent_lights "
                  "wooden_lantern_01 caged_hanging_light",
    "Appliances": "electric_stove exterior_aircon_unit CoffeeCart_01 Television_01 television_02 ceiling_fan vintage_microwave boombox "
                  "projector_screen scandinavian_masonry_heater",
    "Vehicles": "covered_car",
    "Street": "fire_hydrant metal_trash_can utility_box_01 utility_box_02 modular_street_seating concrete_road_barrier concrete_road_barrier_02 "
              "barrel_03 WetFloorSign_01 trashbag standing_chalkboard_01",
    "Workshop": "large_castle_door rollershutter_window_02 hand_truck industrial_storage_cart rollershutter_door wooden_ladder tool_cart korean_fire_extinguisher_01 old_tyre drill_press_01 "
                "portable_generator barrel_stove",
}
CATEGORY = {i: c for c, ids in CATEGORIES.items() for i in ids.split()}


def verify(src, source):
    """Every downloaded file still matches its md5, and the glTF refers to nothing else."""
    for key, f in source["files"].items():
        with open(os.path.join(src, key), "rb") as fh:
            if hashlib.md5(fh.read()).hexdigest() != f["md5"]:
                raise RuntimeError(f"{src}/{key}: md5 mismatch")
    gltf = json.load(open(os.path.join(src, source["id"] + "_1k.gltf")))
    for entry in gltf.get("buffers", []) + gltf.get("images", []):
        if entry.get("uri") not in source["files"]:
            raise RuntimeError(f"{src}: glTF refers to unlisted {entry.get('uri', '')[:80]!r}")
    return gltf


def convert(src_root, out_root, cid):
    src, out = os.path.join(src_root, cid), os.path.join(out_root, cid)
    source = json.load(open(os.path.join(src, "SOURCE.json")))
    gltf = verify(src, source)
    os.makedirs(out, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.join(src, cid + "_1k.gltf"))
    objects = [o for o in bpy.data.objects if o.type == "MESH"]

    def triangles(o):
        me = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
        me.calc_loop_triangles()
        return len(me.loop_triangles)

    total = sum(triangles(o) for o in objects)
    ratio = LIMIT / total
    while total > LIMIT:
        for o in objects:
            mod = o.modifiers.get("d") or o.modifiers.new("d", "DECIMATE")
            mod.ratio, mod.use_collapse_triangulate = ratio, True
        bpy.context.view_layer.update()
        if sum(triangles(o) for o in objects) <= LIMIT:
            break
        ratio *= 0.9
        if ratio < 0.001:
            raise RuntimeError(f"{cid}: cannot reach {LIMIT} triangles")

    names = [m["name"] for m in gltf["materials"]]
    materials = []
    for m in gltf["materials"]:
        def image(ref):
            return None if ref is None else gltf["images"][gltf["textures"][ref["index"]]["source"]]["uri"]
        entry = {"name": m["name"], "albedo": None, "normal": None, "alpha": False}
        for slot, uri in (("albedo", image(m["pbrMetallicRoughness"].get("baseColorTexture"))),
                          ("normal", image(m.get("normalTexture")))):
            if uri:
                entry[slot] = os.path.splitext(os.path.basename(uri))[0] + ".png"
                convert_texture(os.path.join(src, uri), os.path.join(out, entry[slot]), 1024)
        if entry["albedo"] is None:   # flat colour material: a 4 px swatch of its baseColorFactor
            f = m["pbrMetallicRoughness"].get("baseColorFactor", [1, 1, 1, 1])
            entry["albedo"] = f"flat_{len(materials)}.png"
            swatch = bpy.data.images.new("flat", 4, 4, alpha=False)
            srgb = [12.92 * v if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055 for v in f[:3]]
            swatch.pixels = (srgb + [1]) * 16
            swatch.filepath_raw, swatch.file_format = os.path.join(out, entry["albedo"]), "PNG"
            swatch.save()
        materials.append(entry)

    verts, index, groups = [], {}, {}
    for oi, o in enumerate(objects):
        ev = o.evaluated_get(bpy.context.evaluated_depsgraph_get())
        me = ev.to_mesh()
        me.calc_loop_triangles()
        world = ev.matrix_world
        nmat = world.to_3x3().inverted().transposed()
        flip = world.determinant() < 0
        uvs = me.uv_layers.active.data
        for tri in me.loop_triangles:
            name = me.materials[tri.material_index].name   # Blender may add .001
            mat = names.index(name if name in names else name.rsplit(".", 1)[0])
            out_ix = groups.setdefault(mat, [])
            corners = list(zip(tri.loops, tri.vertices))
            for loop, vi in (corners[::-1] if flip else corners):
                p = world @ me.vertices[vi].co
                n = (nmat @ Vector(me.corner_normals[loop].vector)).normalized()
                uv = uvs[loop].uv
                key = (oi, vi, round(n.x, 3), round(n.y, 3), round(n.z, 3), round(uv.x, 5), round(uv.y, 5))
                i = index.get(key)
                if i is None:
                    i = index[key] = len(verts)
                    # Blender (x, y, z) -> app (x, z, -y), which is the glTF frame again
                    verts.append(((p.x, p.z, -p.y), (n.x, n.z, -n.y), (uv.x, 1 - uv.y)))
                out_ix.append(i)
        ev.to_mesh_clear()

    if cid in TURN:   # (x, y, z) -> (-z, y, x): +X ends up at +Z
        verts = [((-p[2], p[1], p[0]), (-n[2], n[1], n[0]), uv) for p, n, uv in verts]
    lo = [min(v[0][k] for v in verts) for k in range(3)]
    hi = [max(v[0][k] for v in verts) for k in range(3)]
    shift = ((lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2)
    verts = [((v[0][0] - shift[0], v[0][1] - shift[1], v[0][2] - shift[2]), v[1], v[2]) for v in verts]
    k, note = SCALE.get(cid, (1, None))
    verts = [(tuple(x * k for x in v[0]), v[1], v[2]) for v in verts]
    size = [round((hi[i] - lo[i]) * k, 4) for i in range(3)]
    write_mesh(os.path.join(out, "standing.mesh"), verts, groups)
    with open(os.path.join(out, "manifest.json"), "w") as f:
        json.dump({"id": cid, "name": NAMES.get(cid, cid), "source": source["page"], "license": source["license"],
                   "license_url": source["license_url"], "bbox_m": size, "materials": materials,
                   **({"scale": k, "scale_note": note} if note else {})}, f, indent=2)
    shutil.copyfile(os.path.join(src, "SOURCE.json"), os.path.join(out, "SOURCE.json"))
    count = sum(len(g) for g in groups.values()) // 3
    print(f"BAKED {cid}: {total} -> {count} tris, bbox w {size[0]} h {size[1]} d {size[2]}")
    if cid == "GothicBed_01" and not 1.9 <= max(size[0], size[2]) <= 2.4:
        print(f"FLAG {cid}: bed length {max(size[0], size[2])} m outside 1.9-2.4")
    if cid == "dining_table" and not 0.70 <= size[1] <= 0.80:
        print(f"FLAG {cid}: table height {size[1]} m outside 0.70-0.80")


args = sys.argv[sys.argv.index("--") + 1:]
for cid in NAMES:
    path = os.path.join(args[1], cid, "manifest.json")
    if not os.path.exists(path):   # baked before: delete the folder to bake again
        convert(os.path.abspath(args[0]), os.path.abspath(args[1]), cid)
    if cid in CATEGORY:
        with open(path) as f:
            manifest = json.load(f)
        if manifest.get("category") != CATEGORY[cid]:
            with open(path, "w") as f:
                json.dump({**manifest, "category": CATEGORY[cid]}, f, indent=2)
