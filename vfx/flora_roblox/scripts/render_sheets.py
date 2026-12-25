"""Flora kit renders (vertex colours only, flat faces, back faces culled = what Roblox shows):

  blender -b flora_roblox.blend -P scripts/render_sheets.py -- <out_dir> [tile] [Id,Id,...]

  sheet_iso.png      one square tile per asset from the game's angle (ortho, pitched 57 deg down, yaw 35 deg)
  sheet_close.png    one square tile per asset, low front close-up (pitch 12 deg)
  overview_iso.png   the whole grid from the game angle, with labels
  game_view.png      perspective view at game distance (FOV 70, ~33 m = 100 studs) over a mixed vignette
The 1.8 m stand-in (Stage) is moved next to each asset for scale. Nothing here is saved back into the .blend.
"""
import math
import os
import sys
import tempfile

import bpy
import numpy as np
import OpenImageIO as oiio
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out_dir = argv[0] if argv else os.path.join(os.path.dirname(bpy.data.filepath), "render")
assert "myth_gamedev" not in os.path.abspath(out_dir)
tile = int(argv[1]) if len(argv) > 1 else 360
only = argv[2].split(",") if len(argv) > 2 and argv[2] != "all" else None
scene = bpy.context.scene
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGB"
scene.frame_set(1)
cam = scene.camera
lcs = bpy.context.view_layer.layer_collection.children
tmp = tempfile.mkdtemp()
os.makedirs(out_dir, exist_ok=True)
assets = sorted([ob for ob in bpy.data.objects if "flora_id" in ob], key=lambda o: list(bpy.data.objects).index(o))
assets = sorted(assets, key=lambda o: o.get("order", 0))
if only:
    assets = [a for a in assets if a.name in only]
stand = bpy.data.objects["FLORA_StandIn"]
home = (cam.location.copy(), cam.rotation_euler.copy(), cam.data.ortho_scale, cam.data.type)


def rot_for(az_deg, el_deg):
    az, el = math.radians(az_deg), math.radians(el_deg)
    back = Vector((math.sin(az) * math.cos(el), -math.cos(az) * math.cos(el), math.sin(el)))
    return back, (-back).to_track_quat("-Z", "Y")


def shot(path):
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    return np.asarray(oiio.ImageBuf(path).get_pixels(oiio.UINT8))[..., :3]


def save(arr, path):
    buf = oiio.ImageBuf(oiio.ImageSpec(arr.shape[1], arr.shape[0], 3, oiio.UINT8))
    buf.set_pixels(oiio.ROI(), np.ascontiguousarray(arr))
    buf.write(path)


def solo(name):
    for lc in lcs:
        lc.exclude = not (lc.name == f"FLORA_{name}" or lc.name == "FLORA_Stage")


def sheet(tiles, path, cols=8):
    cols = min(cols, len(tiles))
    rows = -(-len(tiles) // cols)
    out = np.full((rows * tile, cols * tile, 3), 20, np.uint8)
    for k, t in enumerate(tiles):
        y, x = divmod(k, cols)
        out[y * tile:(y + 1) * tile, x * tile:(x + 1) * tile] = t
    save(out, path)


cam.data.type = "ORTHO"
scene.render.resolution_x = scene.render.resolution_y = tile
iso_tiles, close_tiles = [], []
for ob in assets:
    solo(ob.name)
    vs = [ob.location + v.co for v in ob.data.vertices]
    lo = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
    hi = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
    ctr = (lo + hi) / 2
    stand.location = Vector((hi.x + 0.45, ctr.y, 0))
    lb = bpy.data.objects.get(f"FLORA_{ob.name}_Label")
    lb_home = (lb.location.copy(), lb.rotation_euler.copy(), lb.data.size)
    for kind, (az, el) in (("iso", (35.0, 57.0)), ("close", (0.0, 12.0))):
        back, q = rot_for(az, el)
        R = q.to_matrix()
        right, up = R @ Vector((1, 0, 0)), R @ Vector((0, 1, 0))
        corners = [Vector((x, y, z)) for x in (lo.x, hi.x) for y in (lo.y, hi.y) for z in (lo.z, hi.z)]
        ex = max(abs((c - ctr).dot(right)) for c in corners)
        ey = max(abs((c - ctr).dot(up)) for c in corners)
        scale = max(2 * ex, 2 * ey) * 1.18 + 0.3
        cam.rotation_euler = q.to_euler()
        cam.location = ctr + back * 200 - up * scale * 0.04
        cam.data.ortho_scale = scale
        lb.rotation_euler = q.to_euler()
        lb.data.size = scale * 0.055
        lb.location = ctr - up * scale * 0.45 + back * 30
        img = shot(os.path.join(tmp, f"{ob.name}_{kind}.png"))
        (iso_tiles if kind == "iso" else close_tiles).append(img)
    lb.location, lb.rotation_euler, lb.data.size = lb_home
    print("TILE", ob.name, flush=True)
tag = "" if not only else "_pick"
sheet(iso_tiles, os.path.join(out_dir, f"sheet_iso{tag}.png"))
sheet(close_tiles, os.path.join(out_dir, f"sheet_close{tag}.png"))
if not only:
    for lc in lcs:
        lc.exclude = False
    stand.location = Vector((-4.0, 0, 0))
    cam.location, cam.rotation_euler, cam.data.ortho_scale, cam.data.type = home
    scene.render.resolution_x, scene.render.resolution_y = 2400, 1400
    pts = [ob.location + v.co for ob in assets for v in ob.data.vertices]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), 0))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), 0))
    back, q = rot_for(0.0, 57.0)
    cam.rotation_euler = q.to_euler()
    cam.location = (lo + hi) / 2 + Vector((0, 0, 3)) + back * 300
    cam.data.ortho_scale = (hi.x - lo.x) * 1.08
    for ob in assets:
        lb = bpy.data.objects.get(f"FLORA_{ob.name}_Label")
        lb.rotation_euler = q.to_euler()
    save(shot(os.path.join(tmp, "overview.png")), os.path.join(out_dir, "overview_iso.png"))
    # game distance: perspective, FOV 70, ~33 m (100 studs) from the focus, pitched 57 deg down
    cam.data.type = "PERSP"
    cam.data.angle = math.radians(70)
    scene.render.resolution_x, scene.render.resolution_y = 1920, 1080
    for name, focus in (("game_view_trees", Vector((40, -4, 0))), ("game_view_trees2", Vector((60, -14, 0))),
                        ("game_view_small", Vector((30, -38, 0)))):
        back, q = rot_for(35.0, 57.0)
        cam.rotation_euler = q.to_euler()
        cam.location = focus + back * 33.0
        save(shot(os.path.join(tmp, name + ".png")), os.path.join(out_dir, name + ".png"))
    cam.location, cam.rotation_euler, cam.data.ortho_scale, cam.data.type = home
print("SHEETS DONE", out_dir)
