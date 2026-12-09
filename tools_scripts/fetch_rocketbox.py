"""Download Microsoft Rocketbox avatars (MIT) into new folders data/characters_src/<id>/. Stdlib only.

  SSL_CERT_FILE=/etc/ssl/cert.pem python3 -I tools_scripts/fetch_rocketbox.py data/characters_src

Only the body FBX and the color/normal TGAs. Each file is checked against its git blob sha1 and size.
"""
import hashlib
import json
import os
import re
import sys
import urllib.parse
import urllib.request

# One avatar per outfit; each is a different person (the library has no swappable wardrobe).
IDS = ["Female_Adult_02", "Female_Adult_05", "Male_Adult_05", "Male_Adult_08", "Female_Party_01",
       "Business_Female_01", "Business_Male_04", "Medical_Female_01", "Medical_Male_01",
       "Police_Male_05", "Delivery_Male_01", "Sports_Female_02", "Sports_Male_01", "Male_Child_01"]
REPO = "microsoft/Microsoft-Rocketbox"
LIMIT = 1500 * 1000 * 1000


def get(url, limit):
    if urllib.parse.urlsplit(url).hostname not in ("api.github.com", "raw.githubusercontent.com"):
        raise SystemExit(f"refusing url {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "SetLightLite-asset-fetch/1.0"})
    with urllib.request.urlopen(req, timeout=300) as r:
        data = r.read(limit + 1)
    if len(data) > limit:
        raise SystemExit(f"{url}: larger than expected")
    return data


def main(out):
    commit = json.loads(get(f"https://api.github.com/repos/{REPO}/commits/master", 4 << 20))["sha"]
    tree = json.loads(get(f"https://api.github.com/repos/{REPO}/git/trees/{commit}?recursive=1", 64 << 20))
    assert not tree["truncated"]
    plan = {}
    for cid in IDS:
        if os.path.exists(os.path.join(out, cid)):
            continue
        want = re.compile(rf"Assets/Avatars/[^/]+/{cid}/(Export/{cid}\.fbx|Textures/\w+_(color|normal)\.tga)")
        plan[cid] = [e for e in tree["tree"] if e["type"] == "blob" and want.fullmatch(e["path"])]
        assert any(e["path"].endswith(".fbx") for e in plan[cid]), cid
    total = sum(e["size"] for files in plan.values() for e in files)
    print(f"commit {commit}, total {total} bytes")
    if total > LIMIT:
        raise SystemExit("over limit, aborting")
    for cid, files in plan.items():
        folder = os.path.join(out, cid)
        os.makedirs(folder)   # must be new
        record = {}
        for e in files:
            url = f"https://raw.githubusercontent.com/{REPO}/{commit}/{e['path']}"
            data = get(url, e["size"])
            if len(data) != e["size"] or hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest() != e["sha"]:
                raise SystemExit(f"{url}: sha1 or size mismatch, not written")
            name = os.path.basename(e["path"])
            with open(os.path.join(folder, name), "xb") as f:
                f.write(data)
            record[name] = {"url": url, "git_sha1": e["sha"], "size": e["size"]}
        with open(os.path.join(folder, "SOURCE.json"), "x") as f:
            json.dump({"id": cid, "commit": commit, "license": "MIT",
                       "license_url": f"https://github.com/{REPO}/blob/{commit}/LICENSE.md", "files": record}, f, indent=2)
        print(f"ok {cid} {len(files)} files {sum(e['size'] for e in files)} bytes", flush=True)


main(sys.argv[1])
