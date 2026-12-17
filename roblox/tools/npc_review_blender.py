"""Review renders for npc_to_roblox.py (headless Blender):

    blender -b --factory-startup -P roblox/tools/npc_review_blender.py -- <review_dir> <out_dir> <Id,Id,...>

Each review glb (<review_dir>/<NpcId>.glb, written by npc_to_roblox.py) is the NPC's baked pack mesh (sRGB COLOR_0, the
inverted-hull ink) with its NpcKits clips as glTF animations. Rendered flat (Workbench, the vertex colours, back faces
culled so the hull draws as the outline: what Roblox shows before its own lighting) with an orthographic camera at
Pantheon's angle (toon_to_roblox.CAM_DIR: pitch ~61 deg, from the NPC's front):
  <out_dir>/frames/<NpcId>_<k>.png   one per (clip, frame) in SHOTS; npc_to_roblox montages them into <NpcId>.png
  <out_dir>/frames/lineup_<n>.png    every NPC side by side at Idle frame 0, with three Trials mobs for scale/style.
"""
import math
import os
import sys

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
REVIEW, OUT, IDS = argv[0], argv[1], [i for i in argv[2].split(",") if i]
FRAMES = os.path.join(OUT, "frames")
os.makedirs(FRAMES, exist_ok=True)
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
MOB_PACK = os.path.join(REPO, "vfx", "Roblox", "TrialsRealm1Mobs.glb")
CAM = Vector((0.0, -34.0, 62.0)).normalized()        # CAM_DIR (glTF 0, 62, 34) in Blender axes
SHOTS = [("Idle", 0, "game"), ("Idle", 0, "front"), ("Talk", 32, "game"), ("Greet", -1, "game"),
         ("Walk", 8, "game"), ("Cheer", 30, "game")]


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
    sc.render.film_transparent = False
    cam_d = bpy.data.cameras.new("Cam")
    cam_d.type = 'ORTHO'
    cam = bpy.data.objects.new("Cam", cam_d)
    sc.collection.objects.link(cam)
    sc.camera = cam
    return sc, cam


def linearise(objs):
    """The pack's COLOR_0 holds sRGB (Roblox's convention); Blender reads glTF colours as linear: undo that so the
    render shows the colours Roblox will."""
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


def ground(sc, size=200):
    bpy.ops.mesh.primitive_plane_add(size=size, location=(0, 0, -0.01))
    p = bpy.context.active_object
    me = p.data
    a = me.color_attributes.new("Col", 'FLOAT_COLOR', 'POINT')
    for d in a.data:
        d.color = (0.20, 0.19, 0.16, 1)
    me.color_attributes.active_color = a
    return p


def set_action(objs, clip, frame):
    rig = next((o for o in objs if o.type == 'ARMATURE'), None)
    if rig is None:
        return 0
    act = bpy.data.actions.get(clip)
    if act is None:
        act = next((a for a in bpy.data.actions if a.name.startswith(clip + "_") or a.name.startswith(clip + ".")), None)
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


def aim(cam, target, d, dist=60.0):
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


def roles_of(nid):
    """Greet role from the kit (the review glb doesn't know roles)."""
    kit = os.path.join(REPO, "roblox", "src", "StarterPlayer", "StarterPlayerScripts", "NpcKits", nid + ".lua")
    try:
        txt = open(kit, encoding="utf-8").read()
        import re
        m = re.search(r'Greet = "(\w+)"', txt)
        return {"Greet": m.group(1) if m else "Bow"}
    except OSError:
        return {"Greet": "Bow"}


def per_npc():
    for nid in IDS:
        path = os.path.join(REVIEW, nid + ".glb")
        if not os.path.exists(path):
            continue
        sc, cam = setup_scene()
        ground(sc)
        objs = import_glb(path)
        lo, hi = bounds(objs)
        h = max(hi.z - lo.z, 3.0)
        greet = roles_of(nid)["Greet"]
        for k, (clip, frame, view) in enumerate(SHOTS):
            clip = greet if clip == "Greet" else clip
            set_action(objs, clip, frame)
            if view == "game":
                cam.data.ortho_scale = 7.6
                sc.render.resolution_x, sc.render.resolution_y = 300, 340
                aim(cam, Vector((0, 0, h * 0.45)), CAM)
            else:
                cam.data.ortho_scale = h * 0.62
                sc.render.resolution_x, sc.render.resolution_y = 300, 340
                aim(cam, Vector((0, 0, h * 0.66)), Vector((0.30, -1.0, 0.16)).normalized())
            sc.render.filepath = os.path.join(FRAMES, f"{nid}_{k}.png")
            bpy.ops.render.render(write_still=True)
        print(f"[review] {nid}")


def lineup():
    per_row = 12
    rows = [IDS[i:i + per_row] for i in range(0, len(IDS), per_row)]
    for row, ids in enumerate(rows):
        sc, cam = setup_scene()
        ground(sc)
        x = 0.0
        for nid in ids:
            path = os.path.join(REVIEW, nid + ".glb")
            if not os.path.exists(path):
                continue
            objs = import_glb(path)
            set_action(objs, "Idle", 0)
            for o in objs:
                if o.parent is None:
                    o.location.x += x
            x += 4.2
        if row == 0 and os.path.exists(MOB_PACK):          # mobs for style / scale
            objs = import_glb(MOB_PACK)
            keep = {"AnubiteJackal", "MummifiedPriest", "SandWraith"}

            def root_of(o):
                while o.parent is not None:
                    o = o.parent
                return o
            roots = {}
            for o in objs:
                r = root_of(o)
                roots.setdefault(r.name, r)
            kill = set()
            for o in objs:
                base = o.name.split(".")[0]
                if not any(base.startswith(k) for k in keep):
                    kill.add(o.name)
            keep_roots = [r for r in roots.values() if any(r.name.split(".")[0].startswith(k) for k in keep)]
            for r in keep_roots:
                for c in [r] + list(r.children_recursive):
                    kill.discard(c.name)
            for n in kill:
                o = bpy.data.objects.get(n)
                if o is not None:
                    bpy.data.objects.remove(o, do_unlink=True)
            gx = x + 1.5
            for r in keep_roots:
                r.rotation_mode = 'XYZ'
                r.rotation_euler.z += math.pi      # the mob pack is turned half round for Roblox
                r.location.x = gx
                gx += 5.5
            x = gx
        cam.data.ortho_scale = max(x, 10) + 2.0
        sc.render.resolution_x, sc.render.resolution_y = int(min(2600, 120 * (x + 2))), 560
        aim(cam, Vector((x * 0.5 - 2.1, 0, 2.6)), CAM)
        sc.render.filepath = os.path.join(FRAMES, f"lineup_{row + 1}.png")
        bpy.ops.render.render(write_still=True)
        print(f"[review] lineup {row + 1}")


per_npc()
lineup()
