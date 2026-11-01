"""Prism Slash flipbook, step 1 (in Blender): render every frame of PS_Slash on a transparent background.

    blender -b <myth_gamedev>/vfx/prism_slash_toon/prism_slash_toon.blend -P render_frames.py

Saves frames/PS_<f>.npy (straight-alpha RGBA, view transform applied) + frames/meta.json, for
make_flipbook.py. Renders as half-float EXR so the bloom (which lands where alpha is 0) survives: glow is
turned into partial alpha, alpha = max(alpha, brightest channel), so it reads right over a dark arena.
"""
import json
import os

import bpy
import numpy as np
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "frames")
os.makedirs(OUT, exist_ok=True)
RES = 1024

scene = bpy.context.scene
for c in bpy.data.collections:
    if not c.name.startswith("PS_"):
        c.hide_render = True
scene.render.film_transparent = True
scene.render.resolution_x = scene.render.resolution_y = RES
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "OPEN_EXR"
scene.render.image_settings.color_depth = "16"
scene.render.image_settings.color_mode = "RGBA"
vt = scene.view_settings.view_transform
print("[flipbook] view transform", vt, "look", scene.view_settings.look, "exposure", scene.view_settings.exposure)


def to_display(x):
    x = x * (2.0 ** scene.view_settings.exposure)
    if vt == "Standard":
        x = np.clip(x, 0, 1)
        return np.where(x <= 0.0031308, 12.92 * x, 1.055 * np.power(x, 1 / 2.4) - 0.055)
    # AgX / Filmic: a soft shoulder instead of a hard clip, close enough for 256 px frames
    return np.power(np.clip(x / (1 + x * 0.35), 0, 1), 1 / 2.2)


cam = scene.camera
meta = {"frames": [], "ortho_scale": cam.data.ortho_scale, "res": RES,
        "pivot_uv": list(world_to_camera_view(scene, cam, Vector((0.0, 0.0, 2.0))))[:2]}
for f in range(scene.frame_start, scene.frame_end + 1):
    scene.frame_set(f)
    path = os.path.join(OUT, f"PS_{f:03d}.exr")
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    im = bpy.data.images.load(path)
    px = np.array(im.pixels[:], dtype=np.float32).reshape(RES, RES, 4)[::-1]   # top row first
    bpy.data.images.remove(im)
    os.remove(path)
    prem, a = px[..., :3], px[..., 3]
    a2 = np.clip(np.maximum(a, prem.max(axis=2)), 0, 1)
    straight = prem / np.maximum(a2, 1e-4)[..., None]
    rgba = np.concatenate([to_display(straight), a2[..., None]], axis=2)
    np.save(os.path.join(OUT, f"PS_{f:03d}.npy"), (rgba * 255 + 0.5).astype(np.uint8))
    meta["frames"].append(f)
    print("[flipbook] frame", f)
json.dump(meta, open(os.path.join(OUT, "meta.json"), "w"), indent=1)
print("[flipbook] done", meta)
