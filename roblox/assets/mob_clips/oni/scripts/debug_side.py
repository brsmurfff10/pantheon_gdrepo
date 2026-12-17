"""Review aid: the same 12 frames of a shot from the mob's side (and front), perspective-free ortho, so poses can be
checked without the top-down foreshortening.  blender -b oni_extra.blend -P scripts/debug_side.py -- <out_dir> Shot[,Shot] [side|front]"""
import json
import math
import os
import sys
import tempfile

import bpy
import numpy as np
import OpenImageIO as oiio
from mathutils import Euler, Vector

argv = sys.argv[sys.argv.index("--") + 1:]
out_dir, only = argv[0], argv[1].split(",")
view = argv[2] if len(argv) > 2 else "side"
scene = bpy.context.scene
SHOTS = json.loads(scene["shots"])
PFX = scene["pfx"]
cam = scene.camera
W, H = 400, 400
scene.render.resolution_x, scene.render.resolution_y = W, H
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGB"
scene.render.use_stamp = True
for _a in dir(scene.render):
    if _a.startswith("use_stamp_") and _a not in ("use_stamp_frame", "use_stamp_labels"):
        try:
            setattr(scene.render, _a, False)
        except (AttributeError, TypeError):
            pass
scene.render.use_stamp_labels = False
scene.render.use_stamp_frame = True
lcs = bpy.context.view_layer.layer_collection.children
stations = [lc.name[len(PFX) + 1:] for lc in lcs if lc.name.startswith(PFX + "_") and lc.name != f"{PFX}_Stage"]
YAW = math.radians(-35)
tmp = tempfile.mkdtemp()
for o in bpy.data.objects:                                     # labels hide the feet in side views
    if o.type == "FONT" or "Label" in o.name:
        o.hide_render = True
for name in only:
    look, ortho, frames, station = SHOTS[name]
    for n in stations:
        lcs[f"{PFX}_{n}"].exclude = n != station
    rig = bpy.data.objects[f"{PFX}_{station}_Rig"]
    base = rig.matrix_world.translation.copy()
    fwd = Vector((math.cos(YAW), math.sin(YAW), 0))
    left = Vector((-math.sin(YAW), math.cos(YAW), 0))
    d = -left if view == "side" else fwd                     # side: camera on the mob's right, looking at its right side
    cam.data.ortho_scale = 3.6
    tgt = base + Vector((0, 0, 1.2)) + fwd * 0.5
    cam.location = tgt + d * 30 + Vector((0, 0, 0))
    cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
    tiles = []
    for f in frames:
        scene.frame_set(f)
        scene.render.filepath = os.path.join(tmp, f"{name}_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
        tiles.append(np.asarray(oiio.ImageBuf(scene.render.filepath).get_pixels(oiio.UINT8))[..., :3])
    cols = 6
    rows = -(-len(tiles) // cols)
    sheet = np.zeros((rows * H, cols * W, 3), np.uint8)
    for k, t in enumerate(tiles):
        rr, c = divmod(k, cols)
        sheet[rr * H:(rr + 1) * H, c * W:(c + 1) * W] = t[:H, :W]
    path = os.path.join(out_dir, f"debug_{view}_{name}.png")
    buf = oiio.ImageBuf(oiio.ImageSpec(sheet.shape[1], sheet.shape[0], 3, oiio.UINT8))
    buf.set_pixels(oiio.ROI(), sheet)
    buf.write(path)
    print("sheet", path)
