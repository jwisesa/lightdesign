"""Copy pose meshes that data/characters does not have yet from a fresh bake. Existing files are left alone.

  Blender ... -P tools_scripts/convert_characters.py -- data/characters_src <tmp> <ids...>
  Blender ... -P tools_scripts/make_people.py -- tools/mhassets <tmp>
  python3 tools_scripts/add_poses.py <tmp> data/characters
"""
import json
import os
import shutil
import sys

fresh, out = sys.argv[1:3]
for cid in sorted(os.listdir(out)):
    new_path, old_path = os.path.join(fresh, cid, "manifest.json"), os.path.join(out, cid, "manifest.json")
    if not (os.path.exists(new_path) and os.path.exists(old_path)):
        print("skipped (not in the fresh bake):", cid)
        continue
    with open(new_path) as a, open(old_path) as b:
        new, old = json.load(a), json.load(b)
    # same source and baker: the standing mesh must come out as before, else the new poses would not match
    old_size, new_size = (os.path.getsize(os.path.join(d, cid, "standing.mesh")) for d in (out, fresh))
    if old_size != new_size or abs(old["poses"]["standing"]["height"] - new["poses"]["standing"]["height"]) > 0.001:
        print("skipped (standing differs):", cid)
        continue
    added = [p for p in new["poses"] if p not in old["poses"]]
    for pose in added:
        shutil.copyfile(os.path.join(fresh, cid, new["poses"][pose]["file"]), os.path.join(out, cid, new["poses"][pose]["file"]))
        old["poses"][pose] = new["poses"][pose]
    with open(old_path + ".new", "w") as f:
        json.dump(old, f, indent=2)
    os.replace(old_path + ".new", old_path)   # a running app never reads half a manifest
    print(cid, "+", added)
