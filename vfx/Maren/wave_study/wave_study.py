"""Five design directions for Maren's wave (RMB Undertow), animated, rendered one by one.

    blender -b --factory-startup -P wave_study.py

Each wave opens on a wind-up (her cast, 0.33 s): a ring of water swirls in and closes up where it
will erupt, drops and glints are drawn in, a mound of water swells and squashes down, coiled. Then
it bursts (impact stars, a crown of jets, speed lines shooting out ahead, a shock ring of foam) and
the wave erupts with an overshoot, leaving a wake of foam as it goes.
With RMB's timing: it bursts up 2 studs in front of the caster and races out
to about 15 studs over 0.35 s; then it crashes: the crest topples forward, falling faster and faster,
and slams down 0.1 s later in white impact flashes; a wall of foam billows bursts up out of it and
rolls forward with spray jets and drops, the water sinks away into the foam, and a carpet of foam
spreads over the floor and fizzles out over about 0.7 s. The
timeline runs 60 frames per game second at 30 fps, so it plays at half speed (as the Maren kit does).

Writes wave_study.blend (one collection per iteration; only one is shown at a time) and, in renders/,
for each iteration a close-up (hero_N.png) and the real game camera's view at true scale (game_N.png:
the arena camera is about 67 studs away at a 40 degree vertical field of view; the 1920x1080 render is
cropped to its central 960x540, so the wave is the size it would be on a 1080p screen).

    1  Claw Curl       a classic curling breaker, cel bands up its height, white foam lip with claw fingers
    2  Energy Slash    a glowing crescent blade of water, speed lines trailing, sparkles
    3  Layered Surge   three stacked crests, darker behind, billowing foam caps, foam at the foot
    4  Bold Cartoon    a chunky two-tone wave, a scalloped foam cap, bubbles on its face, thick ink
    5  Glass Tsunami   translucent glassy water, bright rim, light lines inside, a white foam lip

Blender axes: +Y is the wave's travel (Roblox -Z), Z up. The wave is an arc 8 studs from the caster.
"""
import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wave_kit import *  # noqa: E402,F401,F403  (builds on the kit's scene and helpers)

stage()
builders = [claw_curl, energy_slash, layered_surge, bold_cartoon, glass_tsunami]
for b in builders:
    b()
for coll in [c for c in sc.collection.children if c.name[0].isdigit()]:
    n = int(coll.name[0])
    foam = mat_toon(f"CrashFoam{n}", (0.62, 0.8, 0.92), (1, 1, 1))
    flash = mat_flat(f"CrashFlash{n}", (1, 1, 1), 3.0)
    water = mat_toon(f"WindWater{n}", (0.05, 0.3, 0.65), (0.18, 0.58, 0.92), (0.65, 0.93, 1.0))
    if n == 2:
        rig_and_crash(coll, n, foam, bpy.data.materials["Drop2"], flash, water, True)
    elif n == 5:
        rig_and_crash(coll, n, foam, bpy.data.materials["Drop5"], flash, water, False)
    else:
        rig_and_crash(coll, n, foam, mat_toon(f"CrashDrop{n}", (0.4, 0.75, 0.95), (0.85, 0.97, 1.0)), flash, water, False)
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP

# bloom (the compositor's glare), as the Maren kit uses
ng = bpy.data.node_groups.new("Bloom", "CompositorNodeTree")
ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
rl = ng.nodes.new("CompositorNodeRLayers")
rl.scene = sc
glare = ng.nodes.new("CompositorNodeGlare")
for name, value in (("Type", "Bloom"), ("Threshold", 0.9), ("Size", 0.6), ("Strength", 0.45), ("Quality", "Medium")):
    if name in glare.inputs:
        glare.inputs[name].default_value = value
go = ng.nodes.new("NodeGroupOutput")
ng.links.new(rl.outputs["Image"], glare.inputs["Image"])
ng.links.new(glare.outputs["Image"], go.inputs[0])
sc.compositing_node_group = ng

centre = Vector((0, RADIUS, 1.3))
# from beyond the right end, a little in front: looking along the wave, the curl in profile
hero = camera("Cam_Hero", Vector((13.7, 3.9, 3.4)), Vector((2.0, 7.9, 1.4)), 34)
front = camera("Cam_Front", centre + Vector((-2.0, 14, 4.5)), centre, 38)
# the arena camera: 59 up and 32.3 back (Roblox +Z, Blender -Y) from the focus, 40 degrees vertical
focus = Vector((0, RADIUS * 0.6, 0))
game = camera("Cam_Game", focus + Vector((0, -32.3, 59)), focus, angle_y=40)
sc.camera = hero
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "wave_study.blend"))
print("SAVED")

s = sc.render.image_settings
if hasattr(s, "media_type"):
    s.media_type = "IMAGE"
s.file_format = "PNG"
iterations = [c for c in sc.collection.children if c.name[0].isdigit()]
crash_cam = camera("Cam_Crash", Vector((9, -4, 9)), Vector((0, 13, 1.2)), 30)
start_cam = camera("Cam_Start", Vector((8, -9, 7)), Vector((0, 3.5, 0.8)), 30)
for coll in iterations:
    n = coll.name[0]
    for other in iterations:
        other.hide_render = other is not coll
    sc.camera = crash_cam
    sc.render.resolution_x, sc.render.resolution_y = 640, 360
    sc.camera = start_cam
    for f in (6, 12, 17, RELEASE - 1, RELEASE + 1, RELEASE + 3, RELEASE + 6, RELEASE + 11):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(RENDERS, f"start_{n}_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    sc.camera = crash_cam
    for f in (TRAVEL_END, TRAVEL_END + 3, TRAVEL_END + 5, SLAM, SLAM + 3, SLAM + 7, SLAM + 14, SLAM + 28):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(RENDERS, f"crash_{n}_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
sc.frame_set(RELEASE + 11)  # mid-travel, where the rig leaves the wave as built
for coll in iterations:
    n = coll.name[0]
    for other in iterations:
        other.hide_render = other is not coll
    for cam, res, name in ((hero, (1280, 720), "hero"), (front, (1280, 720), "front"), (game, (1920, 1080), "game")):
        sc.camera = cam
        sc.render.resolution_x, sc.render.resolution_y = res
        sc.render.filepath = os.path.join(RENDERS, f"{name}_{n}.png")
        bpy.ops.render.render(write_still=True)
    print("RENDERED", coll.name)
# saved with only the first iteration shown: tick another's collection in the outliner to look at it
for c in iterations:
    c.hide_render = c is not iterations[0]
    c.hide_viewport = c is not iterations[0]
sc.camera = hero
sc.frame_set(1)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "wave_study.blend"))
