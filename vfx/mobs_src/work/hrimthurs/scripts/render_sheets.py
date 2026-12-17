"""Contact sheets for a mob kit: one PNG per shot (only that station's collection on), 12 frames, from the game's
zoomed-out top-down camera angle (50 deg pitch, ortho), frame numbers stamped. The shot list lives in the .blend
(scene["shots"], written by build.py): name -> [look-at xyz, ortho scale, frames, station].

  blender -b <mob>_toon.blend -P scripts/render_sheets.py -- <out_dir> [size] [Shot,Shot,...]
"""
import json
import os
import sys
import tempfile

import bpy
import numpy as np
import OpenImageIO as oiio
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out_dir = argv[0] if argv else os.path.join(os.path.dirname(bpy.data.filepath), "render")
size = int(argv[1]) if len(argv) > 1 else 480
only = argv[2].split(",") if len(argv) > 2 else None
toward_cam = Vector((0, -0.6427876, 0.7660444))
scene = bpy.context.scene
SHOTS = json.loads(scene["shots"])
PFX = scene["pfx"]
cam = scene.camera
W, H = size, size * 9 // 16
scene.render.resolution_x, scene.render.resolution_y = W, H
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGB"
r = scene.render
r.use_stamp = True
for attr in dir(r):
    if attr.startswith("use_stamp_") and attr not in ("use_stamp_frame", "use_stamp_labels"):
        try:
            setattr(r, attr, False)
        except (AttributeError, TypeError):
            pass
r.use_stamp_frame = True
r.use_stamp_labels = False
r.stamp_font_size = 11
lcs = bpy.context.view_layer.layer_collection.children
stations = [lc.name[len(PFX) + 1:] for lc in lcs if lc.name.startswith(PFX + "_") and lc.name != f"{PFX}_Stage"]
tmp = tempfile.mkdtemp()
os.makedirs(out_dir, exist_ok=True)
for name, (look, ortho, frames, station) in SHOTS.items():
    if only and name not in only:
        continue
    for n in stations:
        lcs[f"{PFX}_{n}"].exclude = n != station
    cam.data.ortho_scale = ortho
    cam.location = Vector(look) + toward_cam * 120
    tiles = []
    for f in frames:
        scene.frame_set(f)
        scene.render.filepath = os.path.join(tmp, f"{name}_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
        tiles.append(np.asarray(oiio.ImageBuf(scene.render.filepath).get_pixels(oiio.UINT8))[..., :3])
    cols = 4
    rows = -(-len(tiles) // cols)
    sheet = np.zeros((rows * H, cols * W, 3), np.uint8)
    for k, t in enumerate(tiles):
        rr, c = divmod(k, cols)
        sheet[rr * H:(rr + 1) * H, c * W:(c + 1) * W] = t[:H, :W]
    path = os.path.join(out_dir, f"sheet_{name}.png")
    buf = oiio.ImageBuf(oiio.ImageSpec(sheet.shape[1], sheet.shape[0], 3, oiio.UINT8))
    buf.set_pixels(oiio.ROI(), sheet)
    buf.write(path)
    print("sheet", path, "frames", frames)
