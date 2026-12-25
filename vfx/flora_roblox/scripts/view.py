"""Open the kit in the GUI looking through the game-angle camera, rendered shading, wind sway playing.

  blender vfx/flora_roblox/flora_roblox.blend -P vfx/flora_roblox/scripts/view.py
"""
import bpy

scene = bpy.context.scene
scene.frame_set(1)
for win in bpy.context.window_manager.windows:
    for area in win.screen.areas:
        if area.type == "VIEW_3D":
            for sp in area.spaces:
                if sp.type == "VIEW_3D":
                    sp.shading.type = "RENDERED"
                    sp.region_3d.view_perspective = "CAMERA"
            with bpy.context.temp_override(window=win, area=area):
                bpy.ops.screen.animation_play()
            break
