"""Maren's wave (RMB Undertow) in the chosen Bold Cartoon style, worked up with its particles.

    blender -b --factory-startup -P bold_wave.py

Built on wave_kit.py (the wave study's pieces and its animation: the wind-up, the rig carrying the
wave out, the topple and the crash), with the timeline at 60 frames per game second played at
30 fps (half speed).

    the wave     a fat curl in hard cel bands, deep blue at its foot to a white cap scalloped along its
                 lower edge, wavy shine dashes along its back, a thick ink outline, bubbles on its face
    travelling   foam blobs flung up off the lip, star glints twinkling on the cap, bubbles rising off
                 its back and popping, speed lines streaking behind it, a wake of foam
    crash        (the kit's: topple, impact stars, a wall of foam, round drops, a carpet of foam) and
                 cartoon splash petals bursting up along where it lands, ripple rings racing out over
                 the floor, speed lines flung out, blue puddles left behind and drying away

Writes bold_wave.blend, and frames from a three-quarter view and the game camera in renders_bold/.
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wave_kit as kit  # noqa: E402
from wave_kit import (  # noqa: E402
    ARC, GONE, HEIGHT, PIVOT, RADIUS, RELEASE, SLAM, TRAVEL_END, LOOP,
    attribute, camera, carried, constant_ramp, drop_bm, ease, iteration, key_scale, lip_frames,
    lobbed, lumpy_ring_bm, mat_flat, mat_toon, math_node, new_material, obj, on_arc, output_emission,
    puff_bm, rig_and_crash, sc, sheet_section, shown_between, stage, star_bm, sweep, toon_light,
    vec_node,
)

OUT = os.path.dirname(os.path.abspath(__file__))
RENDERS = os.path.join(OUT, "renders_bold")
os.makedirs(RENDERS, exist_ok=True)
sc.name = "BoldWave"

CURL, THICK, TIP, LEAN = 150, 0.42, 0.12, 0.7  # the wave's cross-section (see kit.sheet_section)
OUTLINE = 0.13
TOWARD_CAMERA = Vector((0, -1.0, 0.85))  # the way flat sparkles face (back and above, as the game camera)


# ======================================================================= materials
def mat_bold(name):
    """The wave: hard bands up its height (deep, mid, light blue, then a white cap over the crest whose
    lower edge scallops in 9 lobes along the arc), the hollow face a step darker, one hard sun step,
    and two wavy rows of white shine dashes along its back."""
    m = new_material(name)
    nt = m.node_tree
    band = attribute(nt, "band")
    along = attribute(nt, "arc")
    side = attribute(nt, "side")
    lobes = math_node(nt, "POWER", math_node(nt, "ABSOLUTE", math_node(nt, "SINE", math_node(nt, "MULTIPLY", along, math.pi * 9))), 0.5)
    capped = math_node(nt, "ADD", band, math_node(nt, "MULTIPLY", lobes, 0.14))
    # (the white starts on the back, below the crest, so it shows from behind as the game camera sees it)
    color = constant_ramp(nt, capped, [(0.0, (0.02, 0.2, 0.58)), (0.18, (0.05, 0.42, 0.9)), (0.33, (0.25, 0.7, 1.0)), (0.47, (0.97, 1.0, 1.0))])

    def dashes(level, frequency, phase):
        wavy = math_node(nt, "SUBTRACT", math_node(nt, "SUBTRACT", band, level), math_node(nt, "MULTIPLY", math_node(nt, "SINE", math_node(nt, "ADD", math_node(nt, "MULTIPLY", along, 55.0), phase)), 0.018))
        on_line = math_node(nt, "LESS_THAN", math_node(nt, "ABSOLUTE", wavy), 0.011)
        broken = math_node(nt, "GREATER_THAN", math_node(nt, "SINE", math_node(nt, "ADD", math_node(nt, "MULTIPLY", along, frequency), phase)), 0.15)
        return math_node(nt, "MULTIPLY", on_line, broken)

    shine = math_node(nt, "MULTIPLY", math_node(nt, "MAXIMUM", dashes(0.12, 23.0, 0.5), dashes(0.25, 31.0, 2.0)), math_node(nt, "SUBTRACT", 1.0, side))
    color = vec_node(nt, "ADD", color, vec_node(nt, "SCALE", vec_node(nt, "SUBTRACT", (1, 1, 1), color), shine))
    color = vec_node(nt, "SCALE", color, math_node(nt, "SUBTRACT", 1.0, math_node(nt, "MULTIPLY", side, 0.15)))
    color = vec_node(nt, "SCALE", color, toon_light(nt, 0.82))
    output_emission(nt, color)
    return m


def mat_petal(name):
    """A splash petal: blue at its root to a white tip, in hard steps up the object (its own height)."""
    m = new_material(name)
    nt = m.node_tree
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["Generated"], sep.inputs[0])
    color = constant_ramp(nt, sep.outputs["Z"], [(0.0, (0.05, 0.42, 0.9)), (0.45, (0.3, 0.75, 1.0)), (0.75, (0.97, 1.0, 1.0))])
    color = vec_node(nt, "SCALE", color, toon_light(nt, 0.85))
    output_emission(nt, color)
    return m


# ======================================================================= the wave
def build_wave():
    """The wave and the bubbles dotted on its face (both carried and toppled by the kit's rig)."""
    sweep("Wave", lambda h, s: sheet_section(h, CURL, THICK, tip=TIP, rise_lean=LEAN), mat_bold("Water"), OUTLINE)
    rnd = random.Random(4)
    bm = bmesh.new()
    for s, tip, heading, tangent, h, out in lip_frames(CURL, 22, rise_lean=LEAN):
        z = rnd.uniform(0.15, 0.5) * h
        at = out * (RADIUS + 0.3 + (0.2 - 0.3 * z / h) * h) + Vector((0, 0, z)) + tangent * rnd.uniform(-0.3, 0.3)
        for v in bmesh.ops.create_icosphere(bm, subdivisions=2, radius=rnd.uniform(0.07, 0.15))["verts"]:
            v.co += at
    obj("FaceBubbles", bm, mat_flat("FaceBubble", (0.92, 0.98, 1.0)), 0.025)


# ======================================================================= particles
def blob(name, radius, material, outline):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=2, radius=radius)
    return obj(name, bm, material, outline)


def travel_fx(slot, foam_mat, bubble_mat, flash_mat):
    """While it travels: foam blobs flung up off the lip, glints on the cap, bubbles rising off its
    back, speed lines streaking behind it."""
    rnd = random.Random(11)
    lips = list(lip_frames(CURL, 30, rise_lean=LEAN))

    # foam blobs off the lip: thrown forward and up with the wave, falling behind it
    for f0 in range(RELEASE + 4, TRAVEL_END + 1):
        for k in range(2):
            s, tip, heading, tangent, h, out = rnd.choice(lips)
            piece = blob(f"Lip_{f0}_{k}", rnd.uniform(0.16, 0.3), foam_mat, 0.04)
            piece.parent = slot
            v = out * rnd.uniform(16, 28) + Vector((0, 0, rnd.uniform(5, 9))) + tangent * rnd.uniform(-2.5, 2.5)
            lobbed(piece, carried(tip + Vector((0, 0, 0.15)), f0), v, f0, f0 + 12)
            key_scale(piece, ((f0, 0.4), (f0 + 3, 1.0), (f0 + 12, 0.001)))
            shown_between(piece, f0, f0 + 12)

    # glints twinkling on the cap, riding along with it
    for f0 in range(RELEASE + 6, TRAVEL_END - 1, 2):
        s, tip, heading, tangent, h, out = rnd.choice(lips)
        top = out * (RADIUS + 0.05 * h) + Vector((0, 0, h + 0.2))
        bm = bmesh.new()
        star_bm(bm, Vector(), TOWARD_CAMERA, 1.0)
        glint = obj(f"Glint_{f0}", bm, flash_mat, 0.0, smooth=False)
        glint.parent = slot
        glint.location = carried(top, f0)
        glint.keyframe_insert("location", frame=f0)
        glint.location = carried(top, f0 + 6)
        glint.keyframe_insert("location", frame=f0 + 6)
        kit.interpolate(glint, "location", "LINEAR")
        key_scale(glint, ((f0, 0.001), (f0 + 2, rnd.uniform(0.5, 0.75)), (f0 + 6, 0.001)))
        shown_between(glint, f0, f0 + 6)

    # bubbles rising off its back, left behind as it goes, popping
    for f0 in range(RELEASE + 5, TRAVEL_END + 4, 2):
        for k in range(2):
            s, tip, heading, tangent, h, out = rnd.choice(lips)
            at = carried(out * (RADIUS - rnd.uniform(0.3, 0.9) * h) + Vector((0, 0, rnd.uniform(0.3, 0.9) * h)), min(f0, TRAVEL_END))
            bubble = blob(f"Bubble_{f0}_{k}", rnd.uniform(0.14, 0.26), bubble_mat, 0.03)
            bubble.parent = slot
            life = rnd.randint(12, 18)
            bubble.location = at
            bubble.keyframe_insert("location", frame=f0)
            bubble.location = at + Vector((0, 0, rnd.uniform(1.2, 2.0))) + tangent * rnd.uniform(-0.6, 0.6)
            bubble.keyframe_insert("location", frame=f0 + life)
            ease(bubble, "location", "SINE", "EASE_OUT")
            key_scale(bubble, ((f0, 0.3), (f0 + 3, 1.0), (f0 + life - 2, 1.0), (f0 + life, 1.5)))
            shown_between(bubble, f0, f0 + life)

    # speed lines streaking along behind it, slower than it, fading
    for f0 in range(RELEASE + 6, TRAVEL_END, 3):
        for k in range(2):
            out = on_arc(rnd, 0.42)
            bm = bmesh.new()
            length = rnd.uniform(2.2, 3.5)
            drop_bm(bm, Vector(), out, length, rnd.uniform(0.05, 0.08))
            line = obj(f"Speed_{f0}_{k}", bm, flash_mat, 0.0)
            line.parent = slot
            at = carried(out * (RADIUS - 0.9 * HEIGHT - rnd.uniform(0.5, 2.0)), f0) + Vector((0, 0, rnd.uniform(0.3, 1.6)))
            line.location = at
            line.keyframe_insert("location", frame=f0)
            line.location = at + out * 3.0
            line.keyframe_insert("location", frame=f0 + 7)
            key_scale(line, ((f0, 0.3), (f0 + 2, 1.0), (f0 + 7, 0.001)))
            shown_between(line, f0, f0 + 7)


def crash_fx(slot, water_mat, flash_mat, ring_mat):
    """On top of the kit's crash: splash petals bursting up along where it lands, ripple rings racing
    out over the floor, speed lines flung out, puddles left behind."""
    rnd = random.Random(23)
    land = PIVOT + HEIGHT * 0.8  # where the lip comes down (as the kit's crash)
    petal_mat = mat_petal("Petal")

    # splash petals: fat drops standing up out of the floor, splaying outward as they grow, falling away
    for i in range(14):
        along = (i + rnd.uniform(-0.3, 0.3)) / 13
        a = math.pi / 2 + math.radians(-ARC * 0.45 + ARC * 0.9 * along)
        out = Vector((math.cos(a), math.sin(a), 0))
        middle = math.sin(math.pi * min(max(along, 0), 1)) ** 0.6
        length = (1.6 + 1.6 * middle) * rnd.uniform(0.8, 1.15)
        bm = bmesh.new()
        drop_bm(bm, Vector((0, 0, length * 0.5)), Vector((0, 0, 1)), length, length * 0.16)
        petal = obj(f"Petal{i}", bm, petal_mat, 0.06)
        petal.parent = slot
        petal.location = carried(out * (land + rnd.uniform(-0.4, 0.6)), SLAM)
        tilt = rnd.uniform(0.25, 0.45)
        f0 = SLAM + rnd.randint(0, 2)
        for f, lean in ((f0, tilt * 0.5), (f0 + 6, tilt), (f0 + 16, tilt * 2.2)):
            petal.rotation_euler = (-lean, 0, a - math.pi / 2)  # leaning outward, away from the caster
            petal.keyframe_insert("rotation_euler", frame=f)
        for f, (w, h) in ((f0, (0.4, 0.05)), (f0 + 3, (0.85, 1.15)), (f0 + 6, (1.0, 1.0)), (f0 + 12, (0.9, 0.75)), (f0 + 17, (0.3, 0.001))):
            petal.scale = (w, w, h)
            petal.keyframe_insert("scale", frame=f)
        shown_between(petal, f0, f0 + 17)

    # ripple rings racing out over the floor from three points along the landing line
    for i, along in enumerate((-0.3, 0.0, 0.3)):
        a = math.pi / 2 + math.radians(ARC * along)
        out = Vector((math.cos(a), math.sin(a), 0))
        for k in range(1):
            bm = bmesh.new()
            lumpy_ring_bm(bm, 1.0, 0.045, i * 2 + k, segments=48, sides=6)
            ring = obj(f"Ripple{i}_{k}", bm, ring_mat, 0.0)
            ring.parent = slot
            ring.location = carried(out * land, SLAM) + Vector((0, 0, 0.02))
            f0 = SLAM + 1 + k * 5
            for f, r, z in ((f0, 0.5, 1.0), (f0 + 8, 2.3, 0.7), (f0 + 16, 3.3, 0.3)):
                ring.scale = (r, r, z)
                ring.keyframe_insert("scale", frame=f)
            ease(ring, "scale", "QUAD", "EASE_OUT")
            shown_between(ring, f0, f0 + 15)

    # speed lines flung out along the floor from the impact
    for i in range(12):
        out = on_arc(rnd, 0.55)
        bm = bmesh.new()
        drop_bm(bm, Vector(), out, rnd.uniform(2.5, 4.0), rnd.uniform(0.06, 0.09))
        line = obj(f"CrashLine{i}", bm, flash_mat, 0.0)
        line.parent = slot
        at = carried(out * land, SLAM) + Vector((0, 0, rnd.uniform(0.2, 0.8)))
        f0 = SLAM + rnd.randint(0, 1)
        line.location = at
        line.keyframe_insert("location", frame=f0)
        line.location = at + out * rnd.uniform(6, 9)
        line.keyframe_insert("location", frame=f0 + 8)
        ease(line, "location", "QUAD", "EASE_OUT")
        key_scale(line, ((f0, 0.5), (f0 + 2, 1.2), (f0 + 8, 0.001)))
        shown_between(line, f0, f0 + 8)

    # puddles: flat blue splats spreading where it landed, drying away
    for i in range(8):
        out = on_arc(rnd, 0.45)
        bm = bmesh.new()
        puff_bm(bm, Vector(), rnd.uniform(0.9, 1.4), rnd.random() * 10, squash=0.12)
        puddle = obj(f"Puddle{i}", bm, water_mat, 0.04)
        puddle.parent = slot
        puddle.location = carried(out * (land + rnd.uniform(0.0, 2.5)), SLAM) + Vector((0, 0, 0.03))
        puddle.rotation_euler = (0, 0, rnd.uniform(0, math.tau))
        f0 = SLAM + 3 + rnd.randint(0, 3)
        last = SLAM + 52 + rnd.randint(-6, 6)
        key_scale(puddle, ((f0, 0.2), (f0 + 7, 1.25), (last - 14, 1.1), (last, 0.001)))
        shown_between(puddle, f0, last)


# ======================================================================= build
stage()
wave = iteration(1, "Bold Wave")
build_wave()
foam = mat_toon("Foam", (0.62, 0.8, 0.92), (1, 1, 1))
drop = mat_toon("Drop", (0.18, 0.55, 0.95), (0.55, 0.88, 1.0), (1, 1, 1))
flash = mat_flat("Flash", (1, 1, 1), 3.0)
water = mat_toon("WaterToon", (0.05, 0.3, 0.68), (0.15, 0.55, 0.95), (0.6, 0.92, 1.0))
bubble = mat_toon("Bubble", (0.45, 0.78, 1.0), (0.82, 0.96, 1.0), (1, 1, 1))
rig_and_crash(wave, 1, foam, drop, flash, water, False, spikes=False)  # no jets; round drops
slot = bpy.data.objects["Slot1"]
kit.current = wave
travel_fx(slot, foam, bubble, flash)
crash_fx(slot, water, flash, mat_flat("Ripple", (0.7, 0.9, 1.0), 1.0))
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

# a three-quarter view over the whole run (from behind and to the left, above), and the game camera:
# 59 up and 32.3 back from the focus at a 40 degree vertical field of view
show = camera("Cam_Show", Vector((-13, -9, 13)), Vector((0, 8.5, 1.0)), 30)
focus = Vector((0, 9.0, 0))
game = camera("Cam_Game", focus + Vector((0, -32.3, 59)), focus, angle_y=40)
sc.camera = show
sc.frame_set(1)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "bold_wave.blend"))
print("SAVED")

s = sc.render.image_settings
if hasattr(s, "media_type"):
    s.media_type = "IMAGE"
s.file_format = "PNG"
sc.render.resolution_x, sc.render.resolution_y = 960, 540
for f in (6, 14, RELEASE - 1, RELEASE + 2, RELEASE + 6, RELEASE + 12, TRAVEL_END - 2, TRAVEL_END + 3,
          SLAM, SLAM + 3, SLAM + 8, SLAM + 16, SLAM + 28, SLAM + 44):
    sc.frame_set(f)
    sc.render.filepath = os.path.join(RENDERS, f"show_{f:03d}.png")
    bpy.ops.render.render(write_still=True)
sc.camera = game
sc.render.resolution_x, sc.render.resolution_y = 1920, 1080
for f in (RELEASE - 1, RELEASE + 12, SLAM + 3, SLAM + 16):
    sc.frame_set(f)
    sc.render.filepath = os.path.join(RENDERS, f"game_{f:03d}.png")
    bpy.ops.render.render(write_still=True)
print("RENDERED")
sc.camera = show
sc.frame_set(1)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "bold_wave.blend"))
