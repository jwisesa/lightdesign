#!/usr/bin/env python3
"""Put the roughness maps the path tracer reads beside the albedo textures.
Props: Poly Haven *_arm_1k.jpg (AO, roughness, metal) from data/props_src -> data/props/<id>/*_arm_1k.png.
People: Rocketbox *_specular.tga -> data/characters/<id>/*_specular.png, fetched (MIT, pinned commit) when not on disk.
Safe to re-run. Needs macOS sips and curl."""
import glob, os, re, subprocess, tempfile
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'data')

def png(src, dst):
    subprocess.run(['sips', '-s', 'format', 'png', src, '--out', dst], check=True, capture_output=True)

props = 0
for diff in glob.glob(f'{root}/props/*/*_diff_1k.png'):
    folder, name = os.path.split(diff)
    stem = name.replace('_diff_1k.png', '_arm_1k')
    dst = f'{folder}/{stem}.png'
    src = glob.glob(f'{root}/props_src/{os.path.basename(folder)}/textures/{stem}.jpg')
    if src and not os.path.exists(dst):
        png(src[0], dst); props += 1

urls = {}
for m in re.finditer(r'(https://raw\.githubusercontent\.com/microsoft/Microsoft-Rocketbox/\S+?)/Export/(\w+)\.fbx', open(f'{root}/DOWNLOADS.md').read()):
    urls[m[2]] = m[1]
people, missing = 0, []
for color in glob.glob(f'{root}/characters/*/*_color.png'):
    folder, name = os.path.split(color)
    who = os.path.basename(folder)
    if who.startswith('MH_') or not re.search(r'_(head|body)_color', name): continue
    stem = name.replace('_color.png', '_specular')
    dst = f'{folder}/{stem}.png'
    if os.path.exists(dst): continue
    local = f'{root}/characters_src/{who}/{stem}.tga'
    with tempfile.TemporaryDirectory() as tmp:
        if not os.path.exists(local):
            if who not in urls: missing.append(f'{who}: no source url'); continue
            local = f'{tmp}/{stem}.tga'
            r = subprocess.run(['curl', '-sfL', '--max-time', '120', '-o', local, f'{urls[who]}/Textures/{stem}.tga'])
            if r.returncode: missing.append(f'{who}: {stem}.tga not available'); continue
        png(local, dst); people += 1
print(f'{props} prop maps, {people} people maps added'); print('\n'.join(missing))
