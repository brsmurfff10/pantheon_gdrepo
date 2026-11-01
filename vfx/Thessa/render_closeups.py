"""Renders close-up frames of each station of thessa_kit.blend into closeups/, plus a 2x2 sheet per
station.
    blender -b thessa_kit.blend -P render_closeups.py [-- Cam_EmberJab ...]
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
    "Cam_SparkBolt": (24, 27, 36, 84),
    "Cam_ForkedLightning": (50, 76, 88, 92),
    "Cam_StaticStep": (31, 34, 131, 160),
    "Cam_StormWall": (24, 60, 77, 142),
    "Cam_PylonToss": (32, 45, 50, 90),
    "Cam_Thunderhead": (54, 71, 74, 78),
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
