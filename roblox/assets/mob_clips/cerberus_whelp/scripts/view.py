"""Open the GUI on the cerberus_whelp mob kit: camera view (the whole grid), rendered shading, playing on loop.
  blender cerberus_whelp_toon.blend -P scripts/view.py"""
import bpy


def setup():
    scene = bpy.context.scene
    scene.render.resolution_x, scene.render.resolution_y = 1920, 1080
    for win in bpy.context.window_manager.windows:
        for area in win.screen.areas:
            if area.type == "VIEW_3D":
                for space in area.spaces:
                    if space.type == "VIEW_3D":
                        space.shading.type = "RENDERED"
                        space.shading.use_compositor = "ALWAYS"
                        space.overlay.show_overlays = False
                        space.region_3d.view_perspective = "CAMERA"
                with bpy.context.temp_override(window=win, area=area):
                    bpy.ops.view3d.view_center_camera()
        with bpy.context.temp_override(window=win):
            bpy.ops.screen.animation_play()
    return None


bpy.app.timers.register(setup, first_interval=1.0)
