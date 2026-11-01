"""Renders close-up frames of each station of liora_kit.blend into closeups/.
    blender -b liora_kit.blend -P render_closeups.py
"""
import os
import sys

import bpy

OUT = os.path.join(os.path.dirname(os.path.abspath(bpy.data.filepath)), "closeups")
sc = bpy.context.scene
sc.render.resolution_x, sc.render.resolution_y = 960, 540
sc.render.resolution_percentage = 100
s = sc.render.image_settings
if hasattr(s, "media_type"):
    s.media_type = "IMAGE"
s.file_format = "PNG"
SHOTS = {
    "Cam_VenomDart": (30, 36, 42, 52),
    "Cam_MendingFlask": (30, 44, 52, 60),
    "Cam_Petrify": (60, 82, 92, 100),
    "Cam_Tumble": (42, 48, 56, 90),
    "Cam_Sanctuary": (60,),
}
only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
for cam, frames in SHOTS.items():
    if only and cam not in only:
        continue
    sc.camera = sc.objects[cam]
    for f in frames:
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, f"{cam}_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
print("DONE")
