"""Renders close-up frames of each station of maren_kit.blend into closeups/, plus a 2x2 sheet per
station.
    blender -b maren_kit.blend -P render_closeups.py [-- Cam_EmberJab ...]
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
    "Cam_TideOrb": (28, 36, 60, 70),
    "Cam_Undertow": (40, 56, 64, 76),
    "Cam_Surf": (38, 46, 52, 100),
    "Cam_RiptideBubble": (20, 34, 96, 226),
    "Cam_Whirlpool": (50, 79, 85, 100),
    "Cam_HighTide": (54, 66, 72, 84),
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
