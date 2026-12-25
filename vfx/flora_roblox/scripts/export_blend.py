"""Blender side of the Flora export: dumps every asset mesh (objects with a flora_id) to plain data.
Run by roblox/tools/flora_to_roblox.py (or by hand):

    blender -b vfx/flora_roblox/flora_roblox.blend -P vfx/flora_roblox/scripts/export_blend.py -- <out_dir>

Writes <out_dir>/flora.npz (per asset: <id>__P positions, 3 per triangle, asset-local Blender metres with the pivot
at the ground centre; <id>__C linear colours per corner) and <out_dir>/flora.json (kind, biomes, trunk radius m,
tris, order). Mesh data is read as-is (object transforms / wind-sway drivers are ignored).
"""
import json
import os
import sys

import bpy
import numpy as np

out = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "export")
assert "myth_gamedev" not in os.path.abspath(out)
os.makedirs(out, exist_ok=True)
arrays, meta = {}, {}
for ob in bpy.data.objects:
    if ob.type != "MESH" or "flora_id" not in ob:
        continue
    aid = ob["flora_id"]
    me = ob.data
    me.calc_loop_triangles()
    col = me.color_attributes.get("Col")
    cols = np.zeros((len(me.loops), 4), dtype=np.float32)
    col.data.foreach_get("color", cols.ravel())
    vco = np.zeros((len(me.vertices), 3), dtype=np.float32)
    me.vertices.foreach_get("co", vco.ravel())
    tl = np.zeros((len(me.loop_triangles), 3), dtype=np.int32)
    me.loop_triangles.foreach_get("loops", tl.ravel())
    lv = np.zeros(len(me.loops), dtype=np.int32)
    me.loops.foreach_get("vertex_index", lv)
    arrays[f"{aid}__P"] = vco[lv[tl.ravel()]]
    arrays[f"{aid}__C"] = cols[tl.ravel(), :3]
    meta[aid] = dict(kind=ob["kind"], biomes=[b for b in ob["biomes"].split(",") if b], trunk=float(ob.get("trunk", 0.0)),
                     tris=len(tl), order=int(ob.get("order", 0)))
np.savez_compressed(os.path.join(out, "flora.npz"), **arrays)
json.dump(meta, open(os.path.join(out, "flora.json"), "w"), indent=1)
print(f"flora: {len(meta)} assets, {sum(m['tris'] for m in meta.values())} tris")
print("EXPORT OK")
