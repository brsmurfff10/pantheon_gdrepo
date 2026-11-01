"""Renders close-up frames of each station of mammon_kit.blend into closeups/, then tiles them four to
a sheet (closeups/sheet_<Station>_<n>.png).
    blender -b mammon_kit.blend -P render_closeups.py [-- Cam_Cleave ...]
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
    "Cam_Cleave": (26, 29, 31, 36),
    "Cam_PotionThrow": (44, 86, 100, 106, 186, 206, 245, 300, 323, 330, 345),
    "Cam_Dash": (44, 50, 54, 64),
    "Cam_GoldenForm": (35, 80, 145, 151, 156, 166),
    "Cam_OilSlick": (44, 57, 66, 190),
    "Cam_FlameBurst": (52, 62, 66, 76, 150),
    "Cam_Game": (62, 70, 150),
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
