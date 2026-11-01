"""Renders a looping MP4 of each station of mammon_kit.blend into previews/ at real speed (every other
frame of the 60-per-second timeline, played at 30 fps).
    blender -b mammon_kit.blend -P render_previews.py [-- Cam_Cleave ...]
"""
import os
import sys

import bpy

OUT = os.path.join(os.path.dirname(os.path.abspath(bpy.data.filepath)), "previews")
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
sc.render.resolution_x, sc.render.resolution_y = 960, 540
sc.render.resolution_percentage = 100
sc.frame_start, sc.frame_step = 1, 2
s = sc.render.image_settings
if hasattr(s, "media_type"):
    s.media_type = "VIDEO"
s.file_format = "FFMPEG"
sc.render.ffmpeg.format = "MPEG4"
sc.render.ffmpeg.codec = "H264"
sc.render.ffmpeg.constant_rate_factor = "HIGH"
CAMS = ("Cam_Cleave", "Cam_PotionThrow", "Cam_Dash", "Cam_GoldenForm", "Cam_OilSlick", "Cam_FlameBurst", "Cam_Overview")
only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
for cam in CAMS:
    if only and cam not in only:
        continue
    sc.camera = sc.objects[cam]
    sc.render.filepath = os.path.join(OUT, cam.replace("Cam_", "") + "_")
    bpy.ops.render.render(animation=True)
    print("RENDERED", cam)
print("DONE")
