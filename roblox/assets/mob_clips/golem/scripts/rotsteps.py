"""List per-frame bone rotation steps above a threshold in a glb's clips:  python rotsteps.py <glb> [deg] [clip,...]"""
import sys
import numpy as np
import glb_check as g
js, b = g.load(sys.argv[1])
th = float(sys.argv[2]) if len(sys.argv) > 2 else 30
only = sys.argv[3].split(",") if len(sys.argv) > 3 else None
for nm, ch in g.anims(js, b).items():
    if only and nm not in only:
        continue
    out = []
    for k, (t, v) in ch.items():
        if k[1] != "rotation":
            continue
        ang = np.degrees(2 * np.arccos(np.abs((v[1:] * v[:-1]).sum(1)).clip(0, 1)))
        out += ["%s %d>%d %.0f" % (k[0], i, i + 1, a) for i, a in enumerate(ang) if a > th]
    print(nm, out)
