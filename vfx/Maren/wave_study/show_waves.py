"""Run with:  blender wave_study.blend --python show_waves.py
Lays the five waves out side by side (16 studs apart, 1 to 5 from left to right, each labelled),
hides the stand-in caster, and switches the 3D viewport to rendered shading with bloom, looking at
them all through Cam_All, playing the timeline on a loop (half speed: 60 frames per game second at
30 fps). Nothing is saved."""
import bpy
from mathutils import Vector

SPACING = 16.0


def layout():
    sc = bpy.context.scene
    waves = sorted((c for c in sc.collection.children if c.name[0].isdigit()), key=lambda c: c.name)
    label_mat = bpy.data.materials.new("LabelMat")
    nt = label_mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (0.85, 0.92, 1.0, 1)
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    for i, coll in enumerate(waves):
        coll.hide_render = coll.hide_viewport = False
        shift = Vector(((i - (len(waves) - 1) / 2) * SPACING, 0, 0))
        # only the top of each wave's hierarchy (its Slot, which carries the animated rig and crash)
        for ob in coll.objects:
            if ob.parent is None:
                ob.location += shift
        cu = bpy.data.curves.new("Label" + coll.name, "FONT")
        cu.body = coll.name
        cu.size = 1.4
        cu.align_x = "CENTER"
        cu.materials.append(label_mat)
        label = bpy.data.objects.new("Label" + coll.name, cu)
        label.location = shift + Vector((0, -1.5, 0.05))
        sc.collection.objects.link(label)
    caster = sc.objects.get("Caster")
    if caster:
        caster.hide_viewport = caster.hide_render = True
    centre = Vector((0, 8, 1.0))
    cam = bpy.data.objects.new("Cam_All", bpy.data.cameras.new("Cam_All"))
    sc.collection.objects.link(cam)
    cam.location = centre + Vector((0, -44, 34))
    cam.rotation_euler = (centre - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 20
    cam.data.clip_end = 500
    sc.camera = cam
    sc.render.resolution_x, sc.render.resolution_y = 1920, 1080
    sc.frame_current = 1


def setup():
    win = bpy.context.window_manager.windows[0]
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


layout()
bpy.app.timers.register(setup, first_interval=1.5)
