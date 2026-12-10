#!/usr/bin/env python3
"""2026-12-10 Lee/Aputure re-check. Idempotent. Values read from official colour pages (daylight Y, tungsten Y or None if dash)."""
import json, re
P = 'data/modifiers.json'
SLUG = {'184':'cosmetic-peach','186':'cosmetic-silver-rose','187':'cosmetic-rouge','188':'cosmetic-highlight',
 '189':'cosmetic-silver-moss','191':'cosmetic-aqua-blue','217':'blue-diffusion','705':'lily-frost',
 '717':'shanklin-frost','718':'half-shanklin-frost','720':'durham-daylight-frost','749':'hampshire-rose',
 '774':'soft-amber-key-1','791':'moroccan-frost'}
Y = {'184':(58.6,60),'186':(59.7,60.1),'187':(58.8,58.3),'188':(66.3,65.7),'189':(71.7,69.4),'191':(65.8,64.2),
 '217':(36,None),'705':(38.5,37.9),'717':(37.6,32),'718':(56.3,51.2),'720':(32.3,None),'749':(74,76.8),'774':(70.6,62.8),'791':(57.2,62)}
D = json.load(open(P)); by = {e['id']: e for e in D}
for c,(d,t) in Y.items():
    e = by['lee-'+c]; old = e['transmission']
    if e['source_url'].endswith('/'+SLUG[c]+'/'): continue
    e['transmission'] = round(d/100, 4)
    e['transmissionTungsten'] = None if t is None else round(t/100, 4)
    e['source_url'] = f'https://leefilters.com/colour/{c}-{SLUG[c]}/'
    e['note'] = (f"Corrected on 2026-12-10: colour page prints Transmission Y {d} (Source C daylight)"
      + (f" and {t} (tungsten)" if t is not None else "; tungsten Y not printed") +
      f". Old value {old} came from the Diffusion Index (LDI) table, whose Y% column is undefined on the page and inconsistent with the printed stops. Frames and fixtures; not an on-set beam-centre measurement.")
    e['accessed'] = '2026-12-10'
# 221/224: colour pages re-read, match (Y 42/42; 22.6/22). Record only.
for c,s in (('221','Y 42 daylight and tungsten'),('224','Y 22.6 daylight, 22 tungsten')):
    e = by['lee-'+c]
    if 'Rechecked 2026-12-10' not in e['note']:
        e['note'] += f" Rechecked 2026-12-10: colour page prints {s}; matches. Older 0.316/0.219 came from the LDI table, not used."
        e['accessed'] = '2026-12-10'
e = by['aputure-light-dome-se']
if 'resolved 2026-12-10' not in e['note']:
    e['note'] = e['note'].replace('conflict not resolved, faceM unchanged.', 'conflict resolved 2026-12-10: both official pages print built 85.0 x 85.0 x 45.0 cm (outer shell) and front fabric diffusion diameter 82.0 cm; faceM = 0.82 front diffusion, correct.')
    e['confidence'] = 'datasheet'
json.dump(D, open(P,'w'), indent=1, ensure_ascii=False); open(P,'a').write('\n')
