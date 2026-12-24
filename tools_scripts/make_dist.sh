#!/bin/sh
# Builds dist/SetLight/: the app, the data it reads and the character-builder scripts, to hand to someone else.
# Left out on purpose: manufacturer PDFs (data/catalogs), unlicensed IES samples, raw sources and Blender.
set -eu
cd "$(dirname "$0")/.."
sh app/make_app.sh >/dev/null
D=dist/SetLight
rm -rf "$D"
mkdir -p "$D/data" "$D/tools_scripts"
cp -Rc app/build/SetLight.app "$D/"
for f in data/*.json data/*.md data/color data/fixtures data/characters data/props data/models data/desqueeze data/textures; do cp -Rc "$f" "$D/data/"; done
cp tools_scripts/build_character.py tools_scripts/make_people.py tools_scripts/convert_characters.py "$D/tools_scripts/"
cp tools_scripts/dist/* "$D/"
chmod +x "$D/setup_builder.command"
du -sh "$D"
