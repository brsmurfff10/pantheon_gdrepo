"""Run with:  blender mammon_kit.blend --python show_in_viewport.py [-- Cam_FlameBurst]
Switches the 3D viewport to a camera (the overview unless one is named) with rendered shading (bloom
on) and plays the timeline on a loop (2x slow motion: 60 frames per game second at 30 fps)."""
import sys

import bpy

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
CAMERA = ARGS[0] if ARGS else "Cam_Overview"


def setup():
    win = bpy.context.window_manager.windows[0]
    sc = win.scene
    sc.camera = sc.objects[CAMERA]
    sc.frame_current = 1
    for area in win.screen.areas:
        if area.type == "VIEW_3D":
            space = area.spaces.active
            space.shading.type = "RENDERED"
            space.shading.use_compositor = "ALWAYS"
            space.overlay.show_overlays = False
            space.region_3d.view_perspective = "CAMERA"
            region = next(r for r in area.regions if r.type == "WINDOW")
            with bpy.context.temp_override(window=win, area=area, region=region):
                bpy.ops.view3d.view_center_camera()
                bpy.ops.screen.animation_play()
            break
    return None  # run once


bpy.app.timers.register(setup, first_interval=1.5)
