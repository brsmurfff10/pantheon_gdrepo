"""Blender side of the dungeon export: dumps the kit meshes and every layout scene of the .blend to plain data.
Run by roblox/tools/dungeon_to_roblox.py (or by hand):

    blender -b vfx/dungeon/necropolis/necropolis.blend -P vfx/dungeon/necropolis/scripts/export_blend.py -- <out_dir>

Writes <out_dir>/kit.npz (per piece: <id>__P positions (3 per triangle, piece-local Blender metres), <id>__C linear
colours per corner), <out_dir>/kit.json (piece metadata) and <out_dir>/<LayoutId>.json (everything in Blender metres,
z up; the converter maps to Roblox studs). Everything is read from the scene objects, so edits made in Blender after
build.py (moved props, extra markers, dragged spawns, resized collision boxes) are exported as they are.
"""
import json
import math
import os
import sys

import bpy
import numpy as np

out = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "export")
os.makedirs(out, exist_ok=True)
dg = bpy.context.evaluated_depsgraph_get()


# Objects are never parented by build.py, and the world matrix is stale for objects of scenes that were never
# evaluated (every non-active scene in background mode), so read the plain transform channels.
def yaw_of(ob):
    e = ob.rotation_euler
    if abs(e.x) > 1e-3 or abs(e.y) > 1e-3:
        print(f"WARN {ob.name}: only yaw (z) rotation is exported, x/y rotation ignored")
    return math.degrees(e.z) % 360.0


def box_of(ob):
    loc, sc = ob.location, ob.scale
    return [loc.x, loc.y, loc.z, abs(sc.x), abs(sc.y), abs(sc.z), yaw_of(ob)]


# ------------------------------------------------------------------ kit
kit = bpy.data.scenes["KIT"]
arrays, meta = {}, {}
for ob in kit.objects:
    if ob.type != "MESH" or "meta" not in ob:
        continue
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
    P = vco[lv[tl.ravel()]]
    C = cols[tl.ravel(), :3]
    arrays[f"{me.name}__P"] = P
    arrays[f"{me.name}__C"] = C
    md = json.loads(ob["meta"])
    md["tris"] = len(tl)
    meta[me.name] = md
np.savez_compressed(os.path.join(out, "kit.npz"), **arrays)
json.dump(meta, open(os.path.join(out, "kit.json"), "w"), indent=1)
print(f"kit: {len(meta)} pieces")

# ------------------------------------------------------------------ layouts
for sc in bpy.data.scenes:
    if "layout_id" not in sc:
        continue
    lid = sc["layout_id"]
    L = dict(Id=lid, Realm=sc.get("realm", "Necropolis"), pieces=[], cols=[], floors=[], gates=[], rooms={}, nav=None, lights=[], markers=[])

    def objs(name):
        c = bpy.data.collections.get(f"{sc.name}.{name}")
        return list(c.all_objects) if c else []
    for ob in objs("Pieces"):
        pid = ob.get("piece") or (ob.data.name if ob.type == "MESH" else None)
        if not pid:
            continue
        loc = ob.location
        s = ob.scale
        L["pieces"].append([pid, loc.x, loc.y, loc.z, yaw_of(ob), float(s.x)])
    for ob in objs("Collision"):
        if ob.type == "MESH":
            L["cols"].append(box_of(ob))
    for ob in objs("Floors"):
        if ob.type == "MESH":
            L["floors"].append(box_of(ob)[:6])
    for ob in objs("Gates"):
        if "gate_id" in ob:
            L["gates"].append(dict(Id=ob["gate_id"], box=box_of(ob), From=ob["from"], To=ob["to"], Piece=ob["piece"]))
    subs = {}
    for ob in objs("Rooms"):
        if "room_id" in ob:
            loc = ob.location
            s = ob.scale * ob.empty_display_size
            L["rooms"][ob["room_id"]] = dict(Id=ob["room_id"], Kind=ob["kind"], Min=[loc.x - s.x, loc.y - s.y, loc.z - s.z],
                                             Max=[loc.x + s.x, loc.y + s.y, loc.z + s.z],
                                             Next=[x for x in ob.get("next", "").split(",") if x],
                                             Gates=[x for x in ob.get("gates", "").split(",") if x],
                                             Boxes=json.loads(ob.get("boxes", "[]")), order=len(L["rooms"]))
        elif "room" in ob:
            subs.setdefault(ob["room"], []).append((ob.get("role"), ob.get("order", 0), list(ob.location)))
    for rid, lst in subs.items():
        r = L["rooms"].get(rid)
        if r is None:
            print(f"WARN spawn/centre empty for unknown room {rid}")
            continue
        for role, order, p in sorted(lst, key=lambda t: (t[0] or "", t[1])):
            if role == "Center":
                r["Center"] = p
            elif role == "Reward":
                r["RewardSpot"] = p
            elif role == "PlayerSpawn":
                r.setdefault("PlayerSpawns", []).append(p)
            elif role == "MobSpawn":
                r.setdefault("MobSpawns", []).append(p)
    for ob in objs("Nav"):
        if ob.type == "MESH":
            o = ob.location
            L["nav"] = dict(nodes=[[v.co.x + o.x, v.co.y + o.y, v.co.z + o.z] for v in ob.data.vertices], edges=[list(e.vertices) for e in ob.data.edges])
    for ob in objs("Lights"):
        if ob.type == "LIGHT":
            loc = ob.location
            L["lights"].append([loc.x, loc.y, loc.z, float(ob.get("range_studs", 30)), *[float(c) for c in ob.data.color],
                                float(ob.get("brightness", 1.5))])
    for ob in objs("Markers"):
        name = ob.get("marker")
        if name:
            loc = ob.location
            L["markers"].append([name, loc.x, loc.y, loc.z, yaw_of(ob)])
    json.dump(L, open(os.path.join(out, f"{lid}.json"), "w"))
    print(f"layout {lid}: {len(L['pieces'])} pieces, {len(L['cols'])} collision, {len(L['rooms'])} rooms, {len(L['gates'])} gates")
print("EXPORT OK")
