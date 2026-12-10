#!/usr/bin/env python3
"""2026-12-10 Lee category/flag pass. Idempotent. No transmission numbers are touched.
241-243 are fluorescent correction filters, not green gels: gel_cc (existing category; code only reads net/flag).
275 is a black scrim that goes in a frame, so frameOnly. 271-273 are type board (already excluded from isForLight): no change.
Cosmetic/combo (184-191, 217, 720, 749, 774, 775) already diffusion_material + frameOnly; 207/208 already gel_cc."""
import json
P = 'data/modifiers.json'
D = json.load(open(P)); by = {e['id']: e for e in D}
for c in ('241', '242', '243'):
    by['lee-' + c]['category'] = 'gel_cc'
by['lee-275']['frameOnly'] = True
json.dump(D, open(P, 'w'), indent=1, ensure_ascii=False); open(P, 'a').write('\n')
