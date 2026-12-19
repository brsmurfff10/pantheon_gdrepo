"""Review renders for creature_to_roblox.py (headless Blender), the mount_review_blender.py setup for small creatures:

    blender -b --factory-startup -P roblox/tools/creature_review_blender.py -- <review_cfg.json>

cfg: {"review": dir of <Name>.glb, "out": dir, "items": [{"id", "name", "clips", "fly", "kind", "act" (frame), "tint"
      ([r, g, b] multiplied into the vertex colours, as MeshPart.Color does at runtime, or null), "hover" (studs the
      companion flies at)}], "lineups": [{"file", "ids"}]}

Each review glb is the baked pack mesh (sRGB COLOR_0, the inverted-hull ink) with its kit clips, rendered flat
(Workbench, vertex colours, back faces culled so the hull draws as the outline) -- what Roblox shows before lighting:
  0 game: Idle   1 game: moving   -- Pantheon's camera (~61 deg down, FOV 28) cropped to the creature (zoomed in);
  2 game: true scale              -- the same camera cropped to 13 studs (~ what a 1080p screen shows in 460 px)
                                     beside a 5-stud hero marker (fliers at their hover height);
  3 close 3/4: Idle  4 close: moving  5 close: Act (companions)  6 close: front
-> <out>/frames/<id>_<k>.png (montaged by creature_to_roblox.py into <out>/<id>.png) and the lineups.
"""
import json
import math
import os
import sys

import bpy
from mathutils import Vector

cfg = json.load(open(sys.argv[sys.argv.index("--") + 1], encoding="utf-8"))
REVIEW, OUT = cfg["review"], cfg["out"]
FRAMES = os.path.join(OUT, "frames")
os.makedirs(FRAMES, exist_ok=True)
PITCH = 61.0
GAME_DIST = 60.0
TRUE_CROP = 13.0


def srgb_to_lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def setup_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = 'BLENDER_WORKBENCH'
    sh = sc.display.shading
    sh.light = 'FLAT'
    sh.color_type = 'VERTEX'
    sh.show_backface_culling = True
    sc.view_settings.view_transform = 'Standard'
    sc.world = bpy.data.worlds.new("W")
    sc.world.color = (0.30, 0.29, 0.26)
    cam_d = bpy.data.cameras.new("Cam")
    cam = bpy.data.objects.new("Cam", cam_d)
    sc.collection.objects.link(cam)
    sc.camera = cam
    sc.render.resolution_x, sc.render.resolution_y = 460, 460
    return sc, cam


def linearise(objs, tint=None):
    for o in objs:
        if o.type != 'MESH':
            continue
        for a in o.data.color_attributes:
            for d in a.data:
                c = d.color
                rgb = [c[0], c[1], c[2]]
                if tint:
                    # MeshPart.Color multiplies the vertex colours; the ink (near black) stays ink
                    rgb = [rgb[i] * tint[i] for i in range(3)]
                d.color = (srgb_to_lin(rgb[0]), srgb_to_lin(rgb[1]), srgb_to_lin(rgb[2]), c[3])
        if o.data.color_attributes:
            o.data.color_attributes.active_color = o.data.color_attributes[0]


def import_glb(path, tint=None):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before]
    linearise(new, tint)
    return new


def coloured(obj, col):
    a = obj.data.color_attributes.new("Col", 'FLOAT_COLOR', 'POINT')
    for d in a.data:
        d.color = (*col, 1)
    obj.data.color_attributes.active_color = a


def ground(size=300, col=(0.33, 0.30, 0.24)):
    bpy.ops.mesh.primitive_plane_add(size=size, location=(0, 0, -0.01))
    p = bpy.context.active_object
    coloured(p, col)
    return p


def hero_marker(x):
    bpy.ops.mesh.primitive_cylinder_add(radius=0.7, depth=5.0, location=(x, 0, 2.5), vertices=16)
    c = bpy.context.active_object
    coloured(c, (0.16, 0.18, 0.24))
    return c


def set_action(objs, clip, frame):
    rig = next((o for o in objs if o.type == 'ARMATURE'), None)
    if rig is None:
        return 0
    act = bpy.data.actions.get(clip) or next((a for a in bpy.data.actions if a.name.startswith(clip)), None)
    if act is None:
        return 0
    rig.animation_data_create()
    ad = rig.animation_data
    for t in list(ad.nla_tracks):
        ad.nla_tracks.remove(t)
    ad.action = act
    if hasattr(ad, "action_slot") and len(act.slots):
        ad.action_slot = act.slots[0]
    end = int(act.frame_range[1])
    f = end // 2 if frame < 0 else min(frame, end)
    bpy.context.scene.frame_set(f)
    return f


def view_dir(az, el):
    a, e = math.radians(az), math.radians(el)
    return Vector((-math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))


def aim(cam, target, d, dist):
    cam.location = target + d * dist
    cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()


def bounds(objs):
    lo = Vector((1e9, 1e9, 1e9))
    hi = -lo
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    for o in objs:
        if o.type != 'MESH':
            continue
        ev = o.evaluated_get(dg)
        me = ev.to_mesh()
        for v in me.vertices:
            w = o.matrix_world @ v.co
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
        ev.to_mesh_clear()
    return lo, hi


def move_clip(it):
    for c in ("Run", "Fly", "Flee"):
        if c in it["clips"]:
            return c
    return "Idle"


def lift(objs, z):
    for o in objs:
        if o.parent is None:
            o.location.z += z


def per_item(it):
    path = os.path.join(REVIEW, it["name"] + ".glb")
    if not os.path.exists(path):
        return
    sc, cam = setup_scene()
    ground()
    objs = import_glb(path, it.get("tint"))
    set_action(objs, "Idle", 0)
    lo, hi = bounds(objs)
    size = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
    centre = (lo + hi) / 2
    mv = move_clip(it)
    act = "Act" if "Act" in it["clips"] else None
    shots = [("Idle", 40, "game", 35, PITCH), (mv, 3, "game", 95, PITCH), ("Idle", 40, "true", 30, PITCH),
             ("Idle", 40, "close", 38, 16), (mv, 2, "close", 75, 10)]
    shots.append((act, it.get("act", 0), "close", 30, 14) if act else None)
    shots.append(("Idle", 70, "close", 0, 8))
    marker = None
    for k, shot in enumerate(shots):
        if shot is None:
            continue
        clip, frame, view, az, el = shot
        set_action(objs, clip, frame)
        d = view_dir(az, el)
        cam.data.type = 'PERSP'
        hover = it.get("hover", 0.0)
        if view == "true":
            if marker is None:
                marker = hero_marker(-2.8)
            lift(objs, hover)
            cam.data.angle = 2 * math.atan(TRUE_CROP * 0.5 / GAME_DIST)
            aim(cam, Vector((-1.2, 0, 1.6 + hover * 0.4)), d, GAME_DIST)
        else:
            if marker is not None:
                bpy.data.objects.remove(marker)
                marker = None
                lift(objs, -hover)
            if view == "game":
                half = max(size, 2.2) * 0.62
                cam.data.angle = 2 * math.atan(half / GAME_DIST)
                aim(cam, Vector((centre.x, centre.y, centre.z * 0.7)), d, GAME_DIST)
            else:
                cam.data.angle = math.radians(35)
                dist = size * 0.62 / math.tan(math.radians(17.5)) + 0.4
                aim(cam, Vector((centre.x, centre.y, centre.z)), d, dist)
        sc.render.filepath = os.path.join(FRAMES, f"{it['id']}_{k}.png")
        bpy.ops.render.render(write_still=True)
    print(f"[review] {it['id']}")


def lineup(spec, items):
    by = {i["id"]: i for i in items}
    ids = [i for i in spec["ids"] if i in by]
    if not ids:
        return
    sc, cam = setup_scene()
    ground(600)
    x = 0.0
    hero = hero_marker(-1.2)
    x = 0.6
    top = 5.0
    for cid in ids:
        it = by[cid]
        path = os.path.join(REVIEW, it["name"] + ".glb")
        objs = import_glb(path, it.get("tint"))
        set_action(objs, "Idle", 40)
        lo, hi = bounds(objs)
        w = hi.x - lo.x
        for o in objs:
            if o.parent is None:
                o.location.x += x + w / 2 - (lo.x + hi.x) / 2
        top = max(top, hi.z)
        x += w + 0.6
    cam.data.type = 'ORTHO'
    span = x + 2.4
    cam.data.ortho_scale = span
    sc.render.resolution_x = int(min(3600, 150 * span))
    sc.render.resolution_y = int(sc.render.resolution_x * min(0.7, (top + 2.5) / span * 1.3))
    aim(cam, Vector((x * 0.5 - 1.2, 0, top * 0.45)), view_dir(14, 18), 200)
    sc.render.filepath = os.path.join(OUT, spec["file"])
    bpy.ops.render.render(write_still=True)
    print(f"[review] {spec['file']}")


for it in cfg["items"]:
    per_item(it)
for spec in cfg.get("lineups", []):
    if len(spec["ids"]) > 1:
        lineup(spec, cfg["items"])
