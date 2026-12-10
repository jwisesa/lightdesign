#!/usr/bin/env python3
"""2026-12-10 second Lee pass. Idempotent. Every lee-* not covered by fix_lee_checks.py was compared with its colour page."""
import json
P = 'data/modifiers.json'
D = json.load(open(P)); by = {e['id']: e for e in D}
DONE1 = set('184 186 187 188 189 191 217 705 717 718 720 749 774 791 221 224'.split())
FIX = {  # code: (slug, Y daylight %, Y tungsten % or None, printed stop text)
 '225': ('neutral-density-frost', 25, 25, 'Stop 2'),
 '775': ('soft-amber-key-2', 58.4, 63.9, 'Stop 1 daylight, Stop 2/3 tungsten'),
}
UNREACHABLE = {'216'}  # colour page slugs 216-white-diffusion and 216-full-white-diffusion return 404
for c, (slug, d, t, stop) in FIX.items():
    e = by['lee-' + c]
    if e['source_url'].endswith('/' + slug + '/'): continue
    old = e['transmission']
    e['transmission'] = round(d / 100, 4)
    e['transmissionTungsten'] = round(t / 100, 4)
    e['source_url'] = f'https://leefilters.com/colour/{c}-{slug}/'
    e['note'] = (f"Corrected on 2026-12-10, old value {old}: colour page prints Transmission Y {d} (daylight) and {t} (tungsten), printed {stop}. "
      "Old value came from the Diffusion Index (LDI) table. Frames and fixtures; not an on-set beam-centre measurement."
      + (" Printed Y 58.4 and Stop 1 daylight disagree (2^-1 = 0.5); Y kept as printed." if c == '775' else ""))
    e['accessed'] = '2026-12-10'
for e in by.values():
    if not e['id'].startswith('lee-'): continue
    c = e['code']
    if c in DONE1 or c in FIX: continue
    if c in UNREACHABLE:
        if 'Recheck attempted 2026-12-10' not in e['note']:
            e['note'] += ' Recheck attempted 2026-12-10: leefilters.com/colour/216-white-diffusion/ and /216-full-white-diffusion/ returned 404; value unchanged.'
        continue
    if 'Rechecked 2026-12-10' not in e.get('note', ''):
        e['note'] = (e.get('note', '') + ' Rechecked 2026-12-10: colour page printed values match.').strip()
    if c in ('207', '208') and 'ND stop' not in e['note']:
        e['note'] += ' Page text says "reduces light %d stop(s)" but printed Y differs from 2^-stop; Y kept.' % (1 if c == '207' else 2)
json.dump(D, open(P, 'w'), indent=1, ensure_ascii=False); open(P, 'a').write('\n')
