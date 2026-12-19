"""Review renders for mount_to_roblox.py (headless Blender):

    blender -b --factory-startup -P roblox/tools/mount_review_blender.py -- <review_dir> <out_dir> <id:Name,id:Name,...>

Each review glb (<review_dir>/<Name>.glb) is the mount's baked pack mesh (sRGB COLOR_0, the inverted-hull ink) with
its MountKits clips as glTF animations, rendered flat (Workbench, vertex colours, back faces culled so the hull draws
as the outline) -- what Roblox shows before its own lighting:
  * "game": Pantheon's camera, ~61 deg down, FOV 28 (cropped to the mount: the narrower lens = a crop of the same
    perspective), from three sides;
  * "close": a 3/4 close view (FOV 35, ~18 deg down).
A grey seated stand-in rider (hips at the kit's SeatY over the origin, feet RiderDrop below) is drawn in the game
Idle and close 3/4 Idle views.
  <out_dir>/frames/<id>_<k>.png, montaged by mount_to_roblox.py into <out_dir>/<id>.png; <out_dir>/lineup.png.
"""
import json
import math
import os
import re
import sys

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
REVIEW, OUT = argv[0], argv[1]
PAIRS = [p.split(":") for p in argv[2].split(",") if p]
FRAMES = os.path.join(OUT, "frames")
os.makedirs(FRAMES, exist_ok=True)
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
KITS = os.path.join(REPO, "roblox", "src", "StarterPlayer", "StarterPlayerScripts", "MountKits")
PITCH = 61.0
GAME_DIST = 60.0
# (clip, frame (-1: middle), view, azimuth deg (0 = in front of the mount, 90 = its right side), elevation)
SHOTS = [("Idle", 0, "game", 35, PITCH), ("Run", 4, "game", 95, PITCH), ("Run", 10, "game", 200, PITCH),
         ("Idle", 0, "close", 38, 16), ("Run", 7, "close", 75, 10), ("Idle", 30, "close", 0, 8)]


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
    return sc, cam


def linearise(objs):
    for o in objs:
        if o.type != 'MESH':
            continue
        for a in o.data.color_attributes:
            for d in a.data:
                c = d.color
                d.color = (srgb_to_lin(c[0]), srgb_to_lin(c[1]), srgb_to_lin(c[2]), c[3])
        if o.data.color_attributes:
            o.data.color_attributes.active_color = o.data.color_attributes[0]


def import_glb(path):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before]
    linearise(new)
    return new


def ground(size=300, col=(0.33, 0.30, 0.24)):
    bpy.ops.mesh.primitive_plane_add(size=size, location=(0, 0, -0.01))
    p = bpy.context.active_object
    a = p.data.color_attributes.new("Col", 'FLOAT_COLOR', 'POINT')
    for d in a.data:
        d.color = (*col, 1)
    p.data.color_attributes.active_color = a
    return p


def ring(z, r=0.9, f=0.0):
    bpy.ops.mesh.primitive_torus_add(major_radius=r, minor_radius=0.03, location=(0, -f, z))
    t = bpy.context.active_object
    a = t.data.color_attributes.new("Col", 'FLOAT_COLOR', 'POINT')
    for d in a.data:
        d.color = (1.0, 0.75, 0.1, 1)
    t.data.color_attributes.active_color = a
    return t


RIDER_DROP = 1.45


def rider(seat):
    """a grey stand-in for the seated hero (the Ride pose: hips on the seat at the model origin, thighs forward,
    shins hanging, the feet RIDER_DROP below the seat) to check legs against flanks, decks and hulls."""
    obs = []

    def cap(a, b_, r):
        a, b_ = Vector(a), Vector(b_)
        d = b_ - a
        bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=r, depth=d.length, location=(a + b_) / 2)
        o = bpy.context.active_object
        o.rotation_euler = d.to_track_quat('Z', 'Y').to_euler()
        obs.append(o)
        for p_ in (a, b_):
            bpy.ops.mesh.primitive_uv_sphere_add(segments=10, ring_count=6, radius=r, location=p_)
            obs.append(bpy.context.active_object)
    # the Ride clip's joints (HeroClips Ride frame 0 on the base bodies, FK): hips 0.32 above the seat and 0.18
    # back; knees 1.05 forward and +-0.47 out; ankles +-0.99 out, 1.23 down; toes +-1.08 out (author f = -Y here)
    s = seat
    for x in (-1, 1):
        hip, knee = (x * 0.27, 0.18, s + 0.2), (x * 0.47, -1.05, s - 0.13)
        ank, toe = (x * 0.99, -0.8, s - 1.23), (x * 1.08, -1.13, s - 1.4)
        cap(hip, knee, 0.22)
        cap(knee, ank, 0.17)
        cap(ank, toe, 0.13)
    cap((0, 0.18, s + 0.35), (0, 0.1, s + 1.6), 0.45)                   # torso
    bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, radius=0.42, location=(0, 0.09, s + 2.1))
    obs.append(bpy.context.active_object)
    for o in obs:
        a = o.data.color_attributes.new("Col", 'FLOAT_COLOR', 'POINT')
        for d in a.data:
            d.color = (0.42, 0.5, 0.62, 1)
        o.data.color_attributes.active_color = a
    return obs


def set_action(objs, clip, frame):
    rig = next((o for o in objs if o.type == 'ARMATURE'), None)
    if rig is None:
        return 0
    act = bpy.data.actions.get(clip)
    if act is None:
        act = next((a for a in bpy.data.actions if a.name.startswith(clip)), None)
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
    # the mount faces -Y (Blender): az 0 = camera in front of it (at -Y), 90 = its right side (-X)
    return Vector((-math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))


def aim(cam, target, d, dist):
    cam.location = target + d * dist
    cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()


def bounds(objs):
    lo = Vector((1e9, 1e9, 1e9))
    hi = -lo
    for o in objs:
        if o.type != 'MESH':
            continue
        for c in o.bound_box:
            w = o.matrix_world @ Vector(c)
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
    return lo, hi


def seat_of(name):
    try:
        txt = open(os.path.join(KITS, name + ".lua"), encoding="utf-8").read()
        return float(re.search(r"SeatY = ([\d.]+)", txt).group(1))
    except (OSError, AttributeError):
        return None


def per_mount():
    for mid, name in PAIRS:
        path = os.path.join(REVIEW, name + ".glb")
        if not os.path.exists(path):
            continue
        sc, cam = setup_scene()
        ground()
        objs = import_glb(path)
        lo, hi = bounds(objs)
        size = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        centre = (lo + hi) / 2
        seat = seat_of(name)
        mark = None
        for k, (clip, frame, view, az, el) in enumerate(SHOTS):
            set_action(objs, clip, frame)
            d = view_dir(az, el)
            if mark:
                for o in mark:
                    bpy.data.objects.remove(o)
                mark = None
            if seat and k in (0, 3) and not os.environ.get("NO_RIDER"):
                mark = rider(seat)
            if view == "game":
                cam.data.type = 'PERSP'
                half = max(size, 9.0) * 0.62
                cam.data.angle = 2 * math.atan(half / GAME_DIST)
                sc.render.resolution_x, sc.render.resolution_y = 460, 460
                aim(cam, Vector((centre.x, centre.y, centre.z * 0.7)), d, GAME_DIST)
            else:
                cam.data.type = 'PERSP'
                cam.data.angle = math.radians(35)
                dist = size * 0.62 / math.tan(math.radians(17.5)) + 2
                sc.render.resolution_x, sc.render.resolution_y = 460, 460
                aim(cam, Vector((centre.x, centre.y, centre.z)), d, dist)
            sc.render.filepath = os.path.join(FRAMES, f"{mid}_{k}.png")
            bpy.ops.render.render(write_still=True)
        print(f"[review] {mid}")


def lineup():
    sc, cam = setup_scene()
    ground(600)
    x = 0.0
    for mid, name in PAIRS:
        path = os.path.join(REVIEW, name + ".glb")
        if not os.path.exists(path):
            continue
        objs = import_glb(path)
        set_action(objs, "Idle", 0)
        lo, hi = bounds(objs)
        w = hi.x - lo.x
        for o in objs:
            if o.parent is None:
                o.location.x += x + w / 2 - (lo.x + hi.x) / 2
        x += w + 2.0
    cam.data.type = 'ORTHO'
    cam.data.ortho_scale = x + 2
    sc.render.resolution_x, sc.render.resolution_y = int(min(3600, 60 * (x + 2))), 700
    aim(cam, Vector((x * 0.5 - 1, 0, 2.5)), view_dir(25, PITCH), 200)
    sc.render.filepath = os.path.join(OUT, "lineup.png")
    bpy.ops.render.render(write_still=True)
    print("[review] lineup")


per_mount()
if len(PAIRS) > 1:
    lineup()
