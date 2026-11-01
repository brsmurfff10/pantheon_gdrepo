"""Run with:  blender korrin_kit.blend --python show_in_viewport.py
Switches the 3D viewport to the overview camera with rendered shading (bloom on) and plays the
timeline on a loop."""
import bpy


def setup():
    win = bpy.context.window_manager.windows[0]
    sc = win.scene
    sc.camera = sc.objects["Cam_Overview"]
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
