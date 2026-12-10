#!/bin/sh
# One-time setup for the Character Builder: downloads MPFB (GPL-3.0) and the CC0 MakeHuman assets from the
# MakeHuman server and checks them. Install Blender (blender.org, 5.3 tested) in /Applications first.
set -eu
cd "$(dirname "$0")"
H=https://files.makehumancommunity.org
get() {   # url file sha256 destination
    mkdir -p tools/download "$4"
    curl -fL --retry 2 -o "tools/download/$2" "$1"
    echo "$3  tools/download/$2" | shasum -a 256 -c -
    unzip -oq "tools/download/$2" -d "$4"
}
get "$H/plugins/mpfb2-20261207.zip" mpfb.zip 1c61c0ff128840aa4b54d0fcd2df9bd0ddd506303437dc400a75d32a651cb97e tools/mpfb_ext
get "$H/asset_packs/makehuman_system_assets/makehuman_system_assets_cc0.zip" assets.zip b542127a8e25547c7c29c19f2d1d2adb9a664c80396ecd694095dbc8028a0107 tools/mhassets
mkdir -p tools/blender_user/extensions/user_default
ln -sfn ../../../mpfb_ext/mpfb tools/blender_user/extensions/user_default/mpfb
[ -x /Applications/Blender.app/Contents/MacOS/Blender ] || echo "NOTE: Blender is not in /Applications yet."
echo "Done. Restart Set Light."
