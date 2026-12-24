"""Add skin.bin to the characters of data/characters that have none, or a Rocketbox one from before the face roles.
No other file is written.

  BLENDER_USER_RESOURCES="$PWD/tools/blender_user" tools/Blender.app/Contents/MacOS/Blender -b --factory-startup \
      --disable-autoexec --offline-mode --python-exit-code 1 -P tools_scripts/add_skin.py -- \
      data/characters_src tools/mhassets data/characters <tmp> [ids...]

Each character is baked again into <tmp> (no textures), its standing.mesh must come out byte for byte as the one
installed, and only then is skin.bin copied over.
"""
import filecmp
import json
import os
import shutil
import struct
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import convert_characters
import make_people

args = sys.argv[sys.argv.index("--") + 1:]
src, assets, out, tmp = (os.path.abspath(a) for a in args[:4])
for module in (convert_characters, make_people):
    module.convert_texture = lambda *a, **k: None
make_people.darken = lambda *a: None


def current(cid):
    path = os.path.join(out, cid, "skin.bin")
    if not os.path.exists(path):
        return False
    with open(path, "rb") as f:
        roles = json.loads(f.read(struct.unpack("<4sIII", f.read(16))[2]))["roles"]
    return cid.startswith(("MH_", "Custom_")) or "jaw" in roles


def wanted(cid):
    return (os.path.exists(os.path.join(out, cid, "standing.mesh")) and not current(cid)
            and (not args[4:] or cid in args[4:]))


def install(cid):
    new, old = os.path.join(tmp, cid), os.path.join(out, cid)
    if filecmp.cmp(os.path.join(new, "standing.mesh"), os.path.join(old, "standing.mesh"), shallow=False):
        shutil.copyfile(os.path.join(new, "skin.bin"), os.path.join(old, "skin.bin.new"))
        os.rename(os.path.join(old, "skin.bin.new"), os.path.join(old, "skin.bin"))
        print("ADDED", cid)
    else:
        print("SKIPPED (standing.mesh differs):", cid)
    shutil.rmtree(new)


for sex, spec in make_people.PEOPLE.items():   # before the FBX imports, which reset Blender and drop MPFB
    for outfit, garment in spec["outfits"].items():
        cid = f"MH_Adult_{sex}_{outfit}"
        if wanted(cid):
            make_people.setup(assets)
            make_people.build(assets, tmp, sex, spec, outfit, garment)
            install(cid)
for cid in sorted(os.listdir(src)):
    if wanted(cid):
        convert_characters.convert(src, tmp, cid)
        install(cid)
