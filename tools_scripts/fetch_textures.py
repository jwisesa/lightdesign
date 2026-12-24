"""Download CC0 1k surface textures into data/textures/<id>/ for the set builder. Stdlib only.

  SSL_CERT_FILE=/etc/ssl/cert.pem python3 -I tools_scripts/fetch_textures.py data/textures
"""
import datetime, hashlib, io, json, os, sys, urllib.parse, urllib.request, zipfile

POLY = ["beige_wall_001", "white_stucco", "red_brick_03", "painted_brick", "concrete_wall_008",
        "decrepit_wallpaper", "plywood", "laminate_floor_02", "herringbone_parquet", "dark_wooden_planks",
        "smooth_concrete_floor", "terracotta_floor_tiles", "floor_tiles_06", "linoleum_brown", "asphalt_02"]
ACG = ["Tiles107", "Carpet016", "OfficeCeiling001"]
AGENT = "SetLightLite-asset-fetch/1.0"
HOSTS = ("api.polyhaven.com", "dl.polyhaven.org", "ambientcg.com", "acg-download.struffelproductions.com")
LIMIT = 40 * 1024 * 1024


def get(url):
    u = urllib.parse.urlsplit(url)
    if u.scheme != "https" or u.hostname not in HOSTS:
        raise SystemExit(f"refusing url {url}")
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": AGENT}), timeout=180) as r:
        final = urllib.parse.urlsplit(r.url).hostname
        if final not in HOSTS:
            raise SystemExit(f"refusing redirect to {final}")
        data = r.read(LIMIT + 1)
    if len(data) > LIMIT:
        raise SystemExit(f"{url}: larger than expected")
    return data


def write(folder, asset, page, licence_url, files):
    os.makedirs(folder)   # must be new
    for name, (data, _) in files.items():
        with open(os.path.join(folder, name), "xb") as fh:
            fh.write(data)
    with open(os.path.join(folder, "SOURCE.json"), "x") as fh:
        json.dump({"id": asset, "page": page, "license": "CC0-1.0", "license_url": licence_url,
                   "accessed": datetime.date.today().isoformat(),
                   "files": {n: {"url": u, "size": len(d), "sha256": hashlib.sha256(d).hexdigest()} for n, (d, u) in files.items()}}, fh, indent=2)
    print(f"ok {asset} {sum(len(d) for d, _ in files.values())}")


out = sys.argv[1]
for asset in POLY:
    folder = os.path.join(out, asset)
    if os.path.exists(folder):
        continue
    api = json.loads(get(f"https://api.polyhaven.com/files/{asset}"))
    files = {}
    for key, name in (("Diffuse", "diffuse"), ("nor_gl", "nor_gl"), ("arm", "arm")):
        f = api[key]["1k"]["jpg"]
        data = get(f["url"])
        if len(data) != int(f["size"]) or hashlib.md5(data).hexdigest() != f["md5"]:
            raise SystemExit(f"{asset}/{name}: md5 or size mismatch, not written")
        files[f"{name}.jpg"] = (data, f["url"])
    write(folder, asset, f"https://polyhaven.com/a/{asset}", "https://polyhaven.com/license", files)
for asset in ACG:
    folder = os.path.join(out, asset)
    if os.path.exists(folder):
        continue
    url = f"https://ambientcg.com/get?file={asset}_1K-JPG.zip"
    z = zipfile.ZipFile(io.BytesIO(get(url)))
    files = {}
    # roughness stays its own map; fixed member names, so nothing in the zip chooses a path
    for suffix, name in (("Color", "diffuse"), ("NormalGL", "nor_gl"), ("Roughness", "rough")):
        member = f"{asset}_1K-JPG_{suffix}.jpg"
        if z.getinfo(member).file_size > LIMIT:
            raise SystemExit(f"{asset}/{member}: larger than expected")
        files[f"{name}.jpg"] = (z.read(member), url)
    write(folder, asset, f"https://ambientcg.com/view?id={asset}", "https://docs.ambientcg.com/license/", files)
