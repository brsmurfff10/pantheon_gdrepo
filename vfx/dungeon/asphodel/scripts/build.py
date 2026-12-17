"""ASPHODEL DEPTHS (Trials realm 2) -- dungeon kit + hand-designed layouts. Mirrors the Necropolis build.py.

    blender -b --factory-startup -P vfx/dungeon/asphodel/scripts/build.py        (saves asphodel.blend)
    blender -b vfx/dungeon/asphodel/asphodel.blend -P vfx/dungeon/asphodel/scripts/render.py
    python -X utf8 roblox/tools/dungeon_to_roblox.py --realm Asphodel           (glb + Lua layout modules)

Scenes in the .blend:
  KIT             one object per piece, named <pieceId>, laid out on a grid (mesh data named <pieceId> too);
                  custom props: kind, meta (json: cells, col boxes, lights, children, floors, glow).
  Asphodel_A/B/C     the layouts, everything the exporter needs, in collections:
     Pieces     linked duplicates of the kit meshes (prop "piece")
     Gates      GATE_<id> boxes (props gate_id, from, to, piece) + the closed gate visual (prop gate_visual)
     Collision  COL_* boxes (walls, pillars, props)          Floors  FLOOR_* walkable slabs (top = walk height)
     Rooms      ROOM_<id> cube empties = trigger volumes (props room_id, kind, next, gates, boxes) and
                <id>:Center / :Reward / :PS<n> / :MS<n> point empties (prop room, role)
     Nav        NAV mesh (vertices = nodes, edges = walk links)
     Lights     point lights (props range_studs, brightness)  Markers  MK_<name> empties (prop marker)
Hand edits made in Blender after a build (moving a statue, adding a marker, dragging a spawn) are what the exporter
reads, so re-running build.py discards them: change layouts.py for permanent design edits.
"""
import importlib
import json
import math
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import asph_common as nc  # noqa: E402
import asph_kit as kit  # noqa: E402
import asph_layouts as layouts  # noqa: E402

for mod in (nc, kit, layouts):
    importlib.reload(mod)

BLEND = os.path.join(ROOT, "asphodel.blend")

# ================================================================== wipe
for sc in list(bpy.data.scenes)[1:]:
    bpy.data.scenes.remove(sc)
base = bpy.data.scenes[0]
for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for c in list(bpy.data.collections):
    bpy.data.collections.remove(c)
for blk in (bpy.data.meshes, bpy.data.lights, bpy.data.cameras, bpy.data.materials):
    for d in list(blk):
        blk.remove(d)
bpy.data.orphans_purge(do_recursive=True)
base.name = "KIT"


def setup_scene(sc):
    sc.unit_settings.system = "METRIC"
    sc.render.engine = "BLENDER_WORKBENCH"
    sh = sc.display.shading
    sh.light = "FLAT"
    sh.color_type = "VERTEX"
    sh.show_shadows = False
    sh.show_cavity = False
    sc.render.film_transparent = False
    if not bpy.data.worlds:
        bpy.data.worlds.new("World")
    w = bpy.data.worlds[0]
    w.color = (0.004, 0.003, 0.006)
    sc.world = w
    sc.view_settings.view_transform = "Standard"


def coll(sc, name):
    c = bpy.data.collections.new(f"{sc.name}.{name}")
    sc.collection.children.link(c)
    return c


# ================================================================== kit
pieces, meta = kit.build_all()
setup_scene(base)
kc = coll(base, "Kit")
MESH = {}
COLS = 8
for k, (pid, (mb, fade)) in enumerate(pieces.items()):
    me = nc.to_blender_mesh(pid, mb, fade)
    MESH[pid] = me
    ob = bpy.data.objects.new(pid, me)
    ob.location = ((k % COLS) * 30.0, -(k // COLS) * 30.0, 0.0)
    md = dict(meta[pid])
    md["cells"] = list(md["cells"])
    ob["kind"] = md["kind"]
    ob["meta"] = json.dumps({k2: v for k2, v in md.items() if k2 not in ("fade",)})
    kc.objects.link(ob)

# unit cube mesh for boxes
cube = bpy.data.meshes.new("unit_box")
cube.from_pydata([(-0.5, -0.5, -0.5), (0.5, -0.5, -0.5), (0.5, 0.5, -0.5), (-0.5, 0.5, -0.5),
                  (-0.5, -0.5, 0.5), (0.5, -0.5, 0.5), (0.5, 0.5, 0.5), (-0.5, 0.5, 0.5)], [],
                 [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)])


def box_obj(name, c, b, props=None):
    cx, cy, cz, sx, sy, sz, yaw = (list(b) + [0.0])[:7]
    ob = bpy.data.objects.new(name, cube)
    ob.location = (cx, cy, cz)
    ob.scale = (sx, sy, sz)
    ob.rotation_euler = (0, 0, math.radians(yaw))
    ob.display_type = "WIRE"
    ob.hide_render = True
    for k, v in (props or {}).items():
        ob[k] = v
    c.objects.link(ob)
    return ob


def empty(name, c, loc, props=None, disp="PLAIN_AXES", size=1.0, scale=(1, 1, 1), yaw=0.0):
    ob = bpy.data.objects.new(name, None)
    ob.empty_display_type = disp
    ob.empty_display_size = size
    ob.location = loc
    ob.scale = scale
    ob.rotation_euler = (0, 0, math.radians(yaw))
    for k, v in (props or {}).items():
        ob[k] = v
    c.objects.link(ob)
    return ob


# ================================================================== layouts
report = {}
for fn in layouts.LAYOUTS:
    spec = fn()
    plan = layouts.assemble(spec, meta)
    sc = bpy.data.scenes.new(spec["id"])
    setup_scene(sc)
    sc["layout_id"] = spec["id"]
    sc["realm"] = "Asphodel"
    cP, cG, cC, cF, cR, cN, cL, cM = (coll(sc, n) for n in ("Pieces", "Gates", "Collision", "Floors", "Rooms", "Nav", "Lights", "Markers"))
    for k, (pid, x, y, z, yaw, s) in enumerate(plan.pieces):
        ob = bpy.data.objects.new(f"{pid}.{k:05d}", MESH[pid])
        ob.location = (x, y, z)
        ob.rotation_euler = (0, 0, math.radians(yaw))
        ob.scale = (s, s, s)
        ob["piece"] = pid
        cP.objects.link(ob)
    for k, b in enumerate(plan.cols):
        box_obj(f"COL_{k:04d}", cC, b)
    for k, b in enumerate(plan.floors):
        box_obj(f"FLOOR_{k:04d}", cF, list(b) + [0.0])
    for g in plan.gates:
        box_obj(f"GATE_{g['Id']}", cG, g["box"], dict(gate_id=g["Id"], **{"from": g["From"], "to": g["To"]}, piece=g["Piece"]))
        cx, cy, cz, sx, sy, sz, yaw = g["box"]
        vis = bpy.data.objects.new(f"{g['Piece']}.{g['Id']}", MESH[g["Piece"]])
        vis.location = (cx, cy, 0.0)
        vis.rotation_euler = (0, 0, math.radians(yaw))
        vis["gate_visual"] = g["Id"]
        cG.objects.link(vis)
    for r in plan.rooms:
        x0, y0, x1, y1 = r["rect"]
        props = dict(room_id=r["Id"], kind=r["Kind"], next=",".join(r["Next"]), gates=",".join(r["Gates"]),
                     boxes=json.dumps([[round(v, 3) for v in bx] for bx in r["Boxes"]]))
        empty(f"ROOM_{r['Id']}", cR, ((x0 + x1) / 2, (y0 + y1) / 2, layouts.ROOM_H / 2), props, "CUBE", 1.0,
              ((x1 - x0) / 2, (y1 - y0) / 2, layouts.ROOM_H / 2))
        empty(f"{r['Id']}:Center", cR, r["Center"], dict(room=r["Id"], role="Center"), "SPHERE", 0.5)
        if r["RewardSpot"]:
            empty(f"{r['Id']}:Reward", cR, r["RewardSpot"], dict(room=r["Id"], role="Reward"), "CONE", 0.6)
        for k, p in enumerate(r["PlayerSpawns"]):
            empty(f"{r['Id']}:PS{k + 1}", cR, p, dict(room=r["Id"], role="PlayerSpawn", order=k), "SINGLE_ARROW", 1.0)
        for k, p in enumerate(r["MobSpawns"]):
            empty(f"{r['Id']}:MS{k + 1}", cR, p, dict(room=r["Id"], role="MobSpawn", order=k), "CIRCLE", 0.8)
    nm = bpy.data.meshes.new(f"NAV_{spec['id']}")
    nm.from_pydata([(x, y, z + 0.3) for (x, y, z) in plan.nav_nodes], plan.nav_edges, [])
    nav = bpy.data.objects.new("NAV", nm)
    nav.hide_render = True
    cN.objects.link(nav)
    for k, (x, y, z, rng, rgb, br) in enumerate(plan.lights):
        ld = bpy.data.lights.new(f"L_{spec['id']}_{k:04d}", "POINT")
        ld.color = rgb
        ld.energy = 400.0 * br
        ob = bpy.data.objects.new(f"LIGHT_{k:04d}", ld)
        ob.location = (x, y, z)
        ob["range_studs"] = rng
        ob["brightness"] = br
        cL.objects.link(ob)
    for k, (name, x, y, z, yaw) in enumerate(plan.markers):
        empty(f"MK_{name}", cM, (x, y, z), dict(marker=name), "ARROWS", 1.5, yaw=yaw)
    cnt = {}
    for pc in plan.pieces:
        cnt[pc[0]] = cnt.get(pc[0], 0) + 1
    report[spec["id"]] = dict(pieces=len(plan.pieces), cols=len(plan.cols), floors=len(plan.floors), gates=len(plan.gates),
                              lights=len(plan.lights), nav=(len(plan.nav_nodes), len(plan.nav_edges)), warn=plan.warn, counts=cnt,
                              rooms=[(r["Id"], r["Kind"], r["Next"]) for r in plan.rooms])

if bpy.context.window:
    bpy.context.window.scene = base
bpy.ops.wm.save_as_mainfile(filepath=BLEND)
with open(os.path.join(ROOT, "export", "build_report.json"), "w") as f:
    json.dump(dict(kit={k: v["tris"] for k, v in meta.items()}, layouts=report), f, indent=1)
print("BUILD OK", BLEND)
for k, v in report.items():
    print(k, {kk: vv for kk, vv in v.items() if kk not in ("counts", "rooms")})
