"""Renders reference frames of three stations from vex_kit.blend through their close-up cameras.
    blender -b vex_kit.blend -P render_compare.py
"""
import os

import bpy

OUT = os.path.join(os.path.dirname(os.path.abspath(bpy.data.filepath)), "compare")
sc = bpy.context.scene
sc.render.resolution_x, sc.render.resolution_y = 960, 540
s = sc.render.image_settings
if hasattr(s, "media_type"):
    s.media_type = "IMAGE"
s.file_format = "PNG"
SHOTS = {
    "Cam_PiercingBolt": (40, 52, 56),   # wind-up, release, flight
    "Cam_ArcaneSnare": (24, 34, 60),    # cast, flight, rooted
    "Cam_PrismWard": (40, 64, 70),      # stance, reflect, return
}
for cam, frames in SHOTS.items():
    sc.camera = sc.objects[cam]
    for f in frames:
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, f"{cam}_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
print("DONE")
