"""Download the listed Poly Haven models (CC0 assets) into data/props_src/<id>/. Stdlib only.

  SSL_CERT_FILE=/etc/ssl/cert.pem python3 -I tools_scripts/fetch_polyhaven.py data/props_src   # env only if python.org certs are missing

API terms (https://github.com/Poly-Haven/Public-API/blob/master/ToS.md, read 2026-12-08) permit this use;
they ask for a User-Agent naming the software. Only the ids below are fetched.
"""
import datetime
import hashlib
import json
import os
import sys
import urllib.parse
import urllib.request

IDS = ["GothicBed_01", "ClassicNightstand_01", "painted_wooden_cabinet", "ArmChair_01",
       "dining_table", "dining_chair_02", "Sofa_01", "CoffeeTable_01", "Shelf_01",
       "metal_office_desk", "modern_arm_chair_01", "WoodenChair_01", "steel_frame_shelves_01", "drawer_cabinet",
       "metal_stool_01",
       "CoffeeCart_01", "bar_chair_round_01", "round_wooden_table_02", "gallinera_chair", "electric_stove",
       "painted_wooden_chair_01", "exterior_aircon_unit", "outdoor_table_chair_set_01", "plastic_monobloc_chair_01", "street_lamp_01",
       "fire_hydrant", "metal_trash_can", "utility_box_01", "modular_street_seating", "covered_car",
       "concrete_road_barrier", "steel_frame_shelves_03", "worn_metal_rack", "barrel_03", "plastic_crate_02",
       "hand_truck", "industrial_storage_cart", "rollershutter_door", "cardboard_box_01", "SchoolDesk_01",
       "SchoolChair_01", "projector_screen", "wooden_display_shelves_01", "side_table_tall_01", "wooden_bookshelf_worn",
       "BarberShopChair_01", "ClassicConsole_01", "GothicCommode_01", "GreenChair_01",
       "Ottoman_01", "Rockingchair_01", "mid_century_lounge_chair", "modern_coffee_table_01",
       "coffee_table_round_01", "sofa_02", "sofa_03", "chinese_sofa",
       "painted_wooden_bench", "painted_wooden_sofa", "painted_wooden_table", "painted_wooden_stool",
       "painted_wooden_nightstand", "painted_wooden_shelves", "side_table_01", "small_wooden_table_01",
       "vintage_day_bed", "vintage_wooden_drawer_01", "wooden_table_02", "wooden_picnic_table",
       "round_wooden_table_01", "metal_stool_02", "metal_stool_03", "folding_wooden_stool",
       "chinese_screen_panels", "hanging_industrial_lamp", "modern_ceiling_lamp_01", "industrial_wall_lamp",
       "industrial_wall_sconce", "industrial_pipe_lamp", "desk_lamp_arm_01", "vintage_oil_lamp",
       "lantern_chandelier_01", "chinese_chandelier", "security_light", "street_lamp_02",
       "mounted_fluorescent_lights", "wooden_lantern_01", "Television_01", "television_02",
       "ceiling_fan", "vintage_microwave", "classic_laptop", "wall_clock",
       "standing_chalkboard_01", "hanging_picture_frame_01", "hanging_picture_frame_02", "fancy_picture_frame_01",
       "ornate_mirror_01", "potted_plant_04", "WetFloorSign_01", "wheelchair_01",
       "wooden_ladder", "tool_cart", "korean_fire_extinguisher_01", "old_tyre",
       "wooden_crate_01", "trashbag", "vintage_grandfather_clock_01", "boombox",
       "scandinavian_masonry_heater", "throw_pillows_01",
       "modern_wooden_cabinet", "painted_wooden_cabinet_02", "painted_wooden_chair_02", "drill_press_01", "steel_frame_shelves_02", "portable_generator", "barrel_stove",
       "utility_box_02", "concrete_road_barrier_02", "chinese_tea_table", "chinese_armchair", "chinese_stool", "chinese_cabinet", "chinese_console_table"]
AGENT = "SetLightLite-asset-fetch/1.0"
HOSTS = {"api.polyhaven.com", "dl.polyhaven.org"}
LIMIT = 200 * 1024 * 1024
HDRIS = ["kloofendal_43d_clear_puresky", "kloofendal_48d_partly_cloudy_puresky", "kloofendal_overcast_puresky"]


def get(url, limit):
    u = urllib.parse.urlsplit(url)
    if u.scheme != "https" or u.hostname not in HOSTS:
        raise SystemExit(f"refusing url {url}")
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": AGENT}), timeout=120) as r:
        if urllib.parse.urlsplit(r.url).hostname not in HOSTS:
            raise SystemExit(f"refusing redirect to {r.url}")
        data = r.read(limit + 1)
    if len(data) > limit:
        raise SystemExit(f"{url}: larger than expected")
    return data


def safe(key):
    parts = key.split("/")
    if os.path.isabs(key) or "\\" in key or any(p in ("", ".", "..") for p in parts):
        raise SystemExit(f"refusing path {key!r}")
    return parts


def hdri(out):
    """--hdri data/hdri: the 1k .hdr of each sky in HDRIS."""
    for asset in HDRIS:
        folder = os.path.join(out, asset)
        if os.path.exists(folder):
            continue
        api = f"https://api.polyhaven.com/files/{asset}"
        f = json.loads(get(api, 4 * 1024 * 1024))["hdri"]["1k"]["hdr"]
        if int(f["size"]) > 8 * 1024 * 1024:
            raise SystemExit(f"{asset}: larger than expected")
        data = get(f["url"], int(f["size"]))
        if len(data) != int(f["size"]) or hashlib.md5(data).hexdigest() != f["md5"]:
            raise SystemExit(f"{asset}: md5 or size mismatch, not written")
        os.makedirs(folder)
        key = f"{asset}_1k.hdr"
        with open(os.path.join(folder, key), "xb") as fh:
            fh.write(data)
        with open(os.path.join(folder, "SOURCE.json"), "x") as fh:
            json.dump({"id": asset, "page": f"https://polyhaven.com/a/{asset}", "api": api,
                       "files": {key: {x: f[x] for x in ("url", "md5", "size")}}, "license": "CC0-1.0",
                       "license_url": "https://polyhaven.com/license", "accessed": datetime.date.today().isoformat()}, fh, indent=2)
        print(f"ok {asset} {len(data)}")


def main(out):
    plan, total = [], 0
    for asset in IDS:
        # `box:` ids are built-in boxes, never downloaded; an existing folder was fetched before
        if asset.startswith("box:") or os.path.exists(os.path.join(out, asset)):
            continue
        api = f"https://api.polyhaven.com/files/{asset}"
        main_file = json.loads(get(api, 4 * 1024 * 1024))["gltf"]["1k"]["gltf"]
        files = {f"{asset}_1k.gltf": main_file, **main_file["include"]}
        files = {k: {x: v[x] for x in ("url", "md5", "size")} for k, v in files.items()}
        for key, f in files.items():
            safe(key)
            total += int(f["size"])
        plan.append((asset, api, files))
    print(f"total {total} bytes ({total / 1e6:.1f} MB), {sum(len(p[2]) for p in plan)} files")
    if total > LIMIT:
        raise SystemExit("over 200 MB, aborting")
    for asset, api, files in plan:
        folder = os.path.join(out, asset)
        os.makedirs(folder)   # must be new
        for key, f in files.items():
            data = get(f["url"], int(f["size"]))
            if len(data) != int(f["size"]) or hashlib.md5(data).hexdigest() != f["md5"]:
                raise SystemExit(f"{asset}/{key}: md5 or size mismatch, not written")
            path = os.path.join(folder, *safe(key))
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "xb") as fh:
                fh.write(data)
        with open(os.path.join(folder, "SOURCE.json"), "x") as fh:
            json.dump({"id": asset, "page": f"https://polyhaven.com/a/{asset}", "api": api, "files": files,
                       "license": "CC0-1.0", "license_url": "https://polyhaven.com/license",
                       "accessed": datetime.date.today().isoformat()}, fh, indent=2)
        print(f"ok {asset}")


if sys.argv[1] == "--hdri":
    hdri(sys.argv[2])
else:
    main(sys.argv[1])
