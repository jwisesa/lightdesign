#!/usr/bin/env python3
"""Fetch 10 photogrammetry people from HSRD-100 (Digital Reality Lab, CC BY 4.0) into data/people_scans/, listed with the props.
One pose per person, LOD1 (100k triangles). About 750 MB to download. Safe to re-run; needs macOS sips.
https://huggingface.co/datasets/digitalrealitylab/HSRD-100"""
import array, hashlib, json, math, os, struct, subprocess, sys, tempfile, urllib.request, zipfile
API = 'https://huggingface.co/api/datasets/digitalrealitylab/HSRD-100/tree/main/'
RAW = 'https://huggingface.co/datasets/digitalrealitylab/HSRD-100/resolve/main/'
PICK = [('HSR0015-Body-023', 'Woman, striped top'), ('HSR0023-Body-017', 'Man, blue sweater'), ('HSR0027', 'Woman, striped hoodie', 3),
        ('HSR0028-Body-010', 'Woman, grey coat'), ('HSR0040', 'Man, arms crossed', 2), ('HSR0042-Body-002', 'Man, green jacket'),
        ('HSR0081', 'Woman, floral shirt', 3), ('HSR0102', 'Woman, purple shirt', 3), ('HSR0112', 'Woman, grey cardigan', 3), ('HSR0161', 'Man, black hoodie', 0)]
out_root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'data', 'people_scans')

def bake(obj, path):
    """OBJ (Z up) -> SLCH mesh, Y up, facing +Z, feet at y = 0, footprint centred, smooth normals. Returns the bbox."""
    V, VT, F = [], [], []
    for l in open(obj):
        p = l.split()
        if not p: continue
        if p[0] == 'v':
            x, y, z = map(float, p[1:4]); V.append((-x, z, y))
        elif p[0] == 'vt': VT.append((float(p[1]), 1 - float(p[2])))
        elif p[0] == 'f':
            F.append([(int(c.split('/')[0]) - 1, int(c.split('/')[1]) - 1) for c in p[1:4]])
    lo = [min(v[i] for v in V) for i in range(3)]; hi = [max(v[i] for v in V) for i in range(3)]
    off = ((lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2)
    weld = {}; idx = [weld.setdefault(v, len(weld)) for v in V]
    N = [[0.0] * 3 for _ in weld]
    for f in F:
        a, b, c = (V[v] for v, _ in f)
        u = [b[i] - a[i] for i in range(3)]; w = [c[i] - a[i] for i in range(3)]
        n = (u[1]*w[2]-u[2]*w[1], u[2]*w[0]-u[0]*w[2], u[0]*w[1]-u[1]*w[0])
        for v, _ in f:
            for i in range(3): N[idx[v]][i] += n[i]
    ids, verts, tris = {}, [], array.array('I')
    for f in F:
        for k in f:
            if k not in ids: ids[k] = len(verts); verts.append(k)
            tris.append(ids[k])
    pos, nor, uv = array.array('f'), array.array('f'), array.array('f')
    for v, t in verts:
        pos.extend(V[v][i] - off[i] for i in range(3))
        n = N[idx[v]]; L = math.sqrt(sum(x * x for x in n)) or 1
        nor.extend(x / L for x in n); uv.extend(VT[t])
    with open(path, 'wb') as f:
        f.write(struct.pack('<4sIIIII', b'SLCH', 1, len(verts), 1, 0, len(tris)))
        for a in (pos, nor, uv, tris): a.tofile(f)
    return [round(hi[i] - lo[i], 4) for i in range(3)]

for pick in PICK:
    person = pick[0].split('-')[0]
    poses = sorted(d['path'].split('/')[-1] for d in json.load(urllib.request.urlopen(API + 'data/' + person)) if 'Body' in d['path'])
    pose = pick[0] if len(pick) == 2 else poses[pick[2]]
    out = os.path.join(out_root, 'person_' + person.lower())
    if os.path.exists(f'{out}/manifest.json'): continue
    scans = json.load(urllib.request.urlopen(f'{API}data/{person}/{pose}/scans'))
    f = next(s for s in scans if s['path'].endswith('-Scan-LOD1.zip'))
    os.makedirs(out, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        data = urllib.request.urlopen(RAW + f['path']).read()
        if hashlib.sha256(data).hexdigest() != f['lfs']['oid']: sys.exit(f'{pose}: checksum mismatch')
        open(f'{tmp}/scan.zip', 'wb').write(data)
        with zipfile.ZipFile(f'{tmp}/scan.zip') as z:   # only the two members we want, under names we choose
            names = z.namelist()
            open(f'{tmp}/scan.obj', 'wb').write(z.read(next(n for n in names if n.endswith('.obj'))))
            open(f'{tmp}/diffuse.png', 'wb').write(z.read(next(n for n in names if n.endswith('_diffuse.png'))))
        bbox = bake(f'{tmp}/scan.obj', f'{out}/standing.mesh')
        subprocess.run(['sips', '-Z', '4096', f'{tmp}/diffuse.png', '--out', f'{out}/diffuse.png'], check=True, capture_output=True)
    json.dump({'source': RAW + f['path'], 'sha256': f['lfs']['oid'], 'license': 'CC-BY-4.0',
               'credit': 'HSRD-100 by Digital Reality Lab, CC BY 4.0, modified (reoriented, normals added, texture resized)'},
              open(f'{out}/SOURCE.json', 'w'), indent=1)
    json.dump({'id': os.path.basename(out), 'name': pick[1], 'source': 'https://huggingface.co/datasets/digitalrealitylab/HSRD-100',
               'license': 'CC-BY-4.0, Digital Reality Lab', 'license_url': 'https://creativecommons.org/licenses/by/4.0/', 'bbox_m': bbox,
               'materials': [{'name': 'scan', 'albedo': 'diffuse.png', 'normal': None, 'alpha': False}], 'category': 'People (photo scans)'},
              open(f'{out}/manifest.json', 'w'), indent=1)
    print(pose, pick[1], bbox, flush=True)
