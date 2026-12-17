"""Review renders for the Asphodel Depths kit and layouts (Workbench, flat vertex colours = the baked toon look).

    blender -b vfx/dungeon/asphodel/asphodel.blend -P vfx/dungeon/asphodel/scripts/render.py [-- kit plan cam]
    python vfx/dungeon/asphodel/scripts/compose.py          (labels, kit contact sheet)

Writes render/kit/<piece>.png, render/plan_<layout>_raw.png, render/cam_<layout>_<spot>.png and render/render_info.json.
Game camera: 55 deg pitch, 24 m (72 studs) from the focus, 70 deg vertical FOV (Roblox default), looking north.
A 2 m (6 stud) cyan capsule stands in for a champion.
"""
import json
import math
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "render")
sys.path.insert(0, HERE)
import asph_common as nc  # noqa: E402

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else ["kit", "plan", "cam"]
os.makedirs(os.path.join(OUT, "kit"), exist_ok=True)
info = {}
if os.path.exists(os.path.join(OUT, "render_info.json")):
    info = json.load(open(os.path.join(OUT, "render_info.json")))

PITCH = 55.0
DIST = 20.0


def standin():
    me = bpy.data.meshes.get("standin")
    if me is None:
        mb = nc.MB()
        mb.lathe([(0.0, 0.0), (0.3, 0.05), (0.4, 0.3), (0.4, 1.5), (0.3, 1.85), (0.0, 2.0)], 10, lambda k, j, p: (60, 220, 235), flag=0)
        mb.cbox(0, 0.35, 1.45, 0.3, 0.25, 0.15, (255, 255, 255))
        me = nc.to_blender_mesh("standin", mb)
    return me


def put_standin(sc, x, y, name="STANDIN"):
    ob = bpy.data.objects.get(name)
    if ob is None:
        ob = bpy.data.objects.new(name, standin())
    for c in list(ob.users_collection):
        c.objects.unlink(ob)
    sc.collection.objects.link(ob)
    ob.location = (x, y, 0)
    return ob


def camera(sc, name="CAM"):
    cam = bpy.data.objects.get(name)
    if cam is None:
        cam = bpy.data.objects.new(name, bpy.data.cameras.new(name))
    for c in list(cam.users_collection):
        c.objects.unlink(cam)
    sc.collection.objects.link(cam)
    sc.camera = cam
    return cam


def game_cam(sc, tx, ty, tz=1.0, dist=DIST, pitch=PITCH, fov=70.0, yaw=0.0):
    cam = camera(sc)
    cam.data.type = "PERSP"
    cam.data.sensor_fit = "VERTICAL"
    cam.data.angle_y = math.radians(fov)
    cam.data.clip_end = 2000
    p = math.radians(pitch)
    a = math.radians(yaw)
    back = dist * math.cos(p)
    cam.location = (tx + back * math.sin(a), ty - back * math.cos(a), tz + dist * math.sin(p))
    cam.rotation_euler = (math.radians(90 - pitch), 0, a)
    return cam


def render(sc, path, w, h):
    sc.render.resolution_x, sc.render.resolution_y = w, h
    sc.render.resolution_percentage = 100
    sc.render.filepath = path
    sc.render.image_settings.file_format = "PNG"
    with bpy.context.temp_override(scene=sc):
        bpy.ops.render.render(write_still=True, scene=sc.name)


# ------------------------------------------------------------------ kit tiles
if "kit" in args:
    sc = bpy.data.scenes["KIT"]
    kit_info = {}
    for ob in sc.objects:
        if ob.type != "MESH" or ob.name.startswith(("STANDIN", "CAM")):
            continue
        md = json.loads(ob["meta"])
        bb = [ob.matrix_world @ __import__("mathutils").Vector(c) for c in ob.bound_box]
        xs, ys, zs = [v.x for v in bb], [v.y for v in bb], [v.z for v in bb]
        cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
        ext = max(max(xs) - min(xs), max(ys) - min(ys), (max(zs) - min(zs)) * 1.3, 2.0)
        sx = max(xs) + 1.0
        put_standin(sc, sx, cy)
        game_cam(sc, cx + 0.5, cy, (max(zs) + min(zs)) * 0.35, dist=ext * 1.25 + 3.0, pitch=50.0, fov=40.0, yaw=160.0)
        render(sc, os.path.join(OUT, "kit", f"{ob.name}.png"), 480, 400)
        kit_info[ob.name] = dict(tris=md["tris"], kind=md["kind"], cells=md["cells"])
    info["kit"] = kit_info

# ------------------------------------------------------------------ plans
if "plan" in args:
    info.setdefault("plan", {})
    for sc in bpy.data.scenes:
        if "layout_id" not in sc:
            continue
        xs, ys = [], []
        for ob in sc.collection.children[f"{sc.name}.Floors"].objects:
            xs += [ob.location.x - ob.scale.x / 2, ob.location.x + ob.scale.x / 2]
            ys += [ob.location.y - ob.scale.y / 2, ob.location.y + ob.scale.y / 2]
        x0, x1, y0, y1 = min(xs) - 6, max(xs) + 6, min(ys) - 6, max(ys) + 6
        PPM = 4.0
        w, h = int((x1 - x0) * PPM), int((y1 - y0) * PPM)
        cam = camera(sc)
        cam.data.type = "ORTHO"
        cam.data.ortho_scale = max(x1 - x0, y1 - y0)
        cam.data.sensor_fit = "AUTO"
        cam.data.clip_end = 500
        cam.location = ((x0 + x1) / 2, (y0 + y1) / 2, 100)
        cam.rotation_euler = (0, 0, 0)
        st = bpy.data.objects.get("STANDIN")
        if st and sc.name in [c.name for c in st.users_scene]:
            sc.collection.objects.unlink(st)
        render(sc, os.path.join(OUT, f"plan_{sc.name}_raw.png"), w, h)
        rooms = []
        for ob in sc.collection.children[f"{sc.name}.Rooms"].objects:
            if ob.get("role") == "Center":
                rooms.append((ob["room"], ob.location.x, ob.location.y))
        gates = []
        for ob in sc.collection.children[f"{sc.name}.Gates"].objects:
            if "gate_id" in ob:
                gates.append((ob["gate_id"], ob.location.x, ob.location.y))
        kinds = {ob["room_id"]: ob["kind"] for ob in sc.collection.children[f"{sc.name}.Rooms"].objects if "room_id" in ob}
        info["plan"][sc.name] = dict(x0=x0, y0=y0, x1=x1, y1=y1, ppm=PPM, w=w, h=h, rooms=rooms, gates=gates, kinds=kinds)

# ------------------------------------------------------------------ game camera spots
if "cam" in args:
    info.setdefault("cam", {})
    for sc in bpy.data.scenes:
        if "layout_id" not in sc:
            continue
        centres = {}
        for ob in sc.collection.children[f"{sc.name}.Rooms"].objects:
            if ob.get("role") == "Center" and ob["room"] not in centres:
                centres[ob["room"]] = (ob.location.x, ob.location.y)
            if ob.get("role") == "Reward":            # open floor (the centre can be a pit)
                centres[ob["room"]] = (ob.location.x - 1.5, ob.location.y + 1.5)
        kinds = {ob["room_id"]: ob["kind"] for ob in sc.collection.children[f"{sc.name}.Rooms"].objects if "room_id" in ob}
        spots = []
        for rid in ("R0", "R1", "R1a", "F1", "R2", "R2b", "R3", "R4", "R5", "R6", "R6a", "R7", "Boss", "C3a", "C10"):
            if rid in centres:
                spots.append(rid)
        shots = []
        for rid in spots:
            x, y = centres[rid]
            if kinds.get(rid) == "Boss":
                y -= 9.0
            put_standin(sc, x + 1.5, y - 1.5)
            game_cam(sc, x + 1.5, y - 1.5, 1.0)
            p = os.path.join(OUT, f"cam_{sc.name}_{rid}.png")
            render(sc, p, 1280, 720)
            shots.append(rid)
        info["cam"][sc.name] = shots

json.dump(info, open(os.path.join(OUT, "render_info.json"), "w"), indent=1)
print("RENDER OK")
