"""Nyx's Umbral Dagger as a fully 3D effect, rendered to video for review.

Run headless:  blender -b --factory-startup -P build_dagger.py -- <mode>
  mode = stills  : bake smoke, render a few frames from each camera (quick composition check)
  mode = video   : bake smoke if needed, render the three review videos

Timeline runs at TIME frames per real second (4x slow motion at 30 fps); the real-time video renders
every 4th frame. Layout: Nyx stands at the origin and throws along +X. Throw 1 hits a dummy; throw 2
flies to max range (40 studs) and breaks up.
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

MODE = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "stills"
OUT = os.path.dirname(os.path.abspath(__file__))
TIME = 120  # timeline frames per real second
random.seed(7)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "NyxDagger3D"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, 300
sc.render.resolution_x, sc.render.resolution_y = 1280, 720
sc.view_settings.view_transform = "Standard"  # AgX bleaches saturated glows to white
sc.view_settings.look = "None"
sc.eevee.taa_render_samples = 24
for attr, value in (("volumetric_tile_size", "4"), ("volumetric_samples", 48), ("volumetric_end", 60.0)):
    if hasattr(sc.eevee, attr):
        setattr(sc.eevee, attr, value)

world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.006, 0.005, 0.014, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

MINT = (0.25, 1.0, 0.7)
MINT_DEEP = (0.03, 0.42, 0.33)


# ---------------------------------------------------------------- helpers: animation
def all_fcurves(ob_or_data):
    ad = ob_or_data.animation_data
    if not ad or not ad.action:
        return []
    act = ad.action
    try:
        return list(act.fcurves)
    except AttributeError:
        return [fc for layer in act.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]


def ease(ob_or_data, interpolation="QUAD", easing="EASE_OUT", paths=None):
    for fc in all_fcurves(ob_or_data):
        if paths and not any(fc.data_path.startswith(p) for p in paths):
            continue
        for kp in fc.keyframe_points:
            kp.interpolation = interpolation
            kp.easing = easing


def key(ob, frame, loc=None, rot=None, scale=None):
    if loc is not None:
        ob.location = loc
        ob.keyframe_insert("location", frame=frame)
    if rot is not None:
        ob.rotation_euler = rot
        ob.keyframe_insert("rotation_euler", frame=frame)
    if scale is not None:
        ob.scale = scale if isinstance(scale, (tuple, Vector)) else (scale, scale, scale)
        ob.keyframe_insert("scale", frame=frame)


def hide_outside(ob, first, last):
    """Visibility keyed so the object exists only on [first, last]."""
    for f, hidden in ((first - 1, True), (first, False), (last, False), (last + 1, True)):
        ob.hide_render = hidden
        ob.hide_viewport = hidden
        ob.keyframe_insert("hide_render", frame=f)
        ob.keyframe_insert("hide_viewport", frame=f)


def inst(template, name):
    ob = bpy.data.objects.new(name, template.data)
    ob.visible_shadow = False  # glowing effect pieces cast no shadows
    sc.collection.objects.link(ob)
    return ob


def yaw_of(direction):
    """Rotation about Z that turns the templates' +Y forward onto `direction`."""
    return math.atan2(direction.y, direction.x) - math.pi / 2


# ---------------------------------------------------------------- materials
def node(nt, kind, **inputs):
    n = nt.nodes.new(kind)
    for k, v in inputs.items():
        n.inputs[k].default_value = v
    return n


def additive_output(nt, color_socket, strength_socket):
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(color_socket, em.inputs["Color"])
    nt.links.new(strength_socket, em.inputs["Strength"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])


def band_ramp(nt, fac_socket):
    """Hard bands: white core -> pale mint -> mint -> deep mint (0 = centre, 1 = edge)."""
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (1, 1, 1, 1)
    els[1].position, els[1].color = 0.22, (0.75, 1.0, 0.9, 1)
    els.new(0.5).color = (*MINT, 1)
    els.new(0.8).color = (*MINT_DEEP, 1)
    nt.links.new(fac_socket, ramp.inputs["Fac"])
    return ramp.outputs["Color"]


def math_node(nt, op, a, b=None):
    n = nt.nodes.new("ShaderNodeMath")
    n.operation = op
    for i, v in enumerate((a, b)):
        if v is None:
            continue
        if isinstance(v, bpy.types.NodeSocket):
            nt.links.new(v, n.inputs[i])
        else:
            n.inputs[i].default_value = v
    return n.outputs[0]


def map_range(nt, value, a, b, c, d, smooth=False):
    n = nt.nodes.new("ShaderNodeMapRange")
    n.interpolation_type = "SMOOTHSTEP" if smooth else "LINEAR"
    nt.links.new(value, n.inputs["Value"])
    for k, v in zip(("From Min", "From Max", "To Min", "To Max"), (a, b, c, d)):
        n.inputs[k].default_value = v
    return n.outputs["Result"]


def mat_strip(name, strength, fade_along_u=False, flicker=False):
    """For UV strips (ribbons, streaks, slash): bands across V, optional fade toward u = 1."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.surface_render_method = "BLENDED"
    m.use_backface_culling = False
    nt = m.node_tree
    nt.nodes.clear()
    uv = nt.nodes.new("ShaderNodeTexCoord").outputs["UV"]
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv, sep.inputs[0])
    across = math_node(nt, "MULTIPLY", math_node(nt, "ABSOLUTE", math_node(nt, "SUBTRACT", sep.outputs["Y"], 0.5)), 2.0)
    color = band_ramp(nt, across)
    alpha = map_range(nt, across, 0.9, 1.0, 1.0, 0.0)
    if fade_along_u:
        alpha = math_node(nt, "MULTIPLY", alpha, map_range(nt, sep.outputs["X"], 0.0, 1.0, 1.0, 0.0, smooth=True))
    if flicker:
        noise = nt.nodes.new("ShaderNodeTexNoise")
        noise.inputs["Scale"].default_value = 5.0
        noise.inputs["Detail"].default_value = 2.0
        nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["Object"], noise.inputs["Vector"])
        alpha = math_node(nt, "MULTIPLY", alpha, map_range(nt, noise.outputs["Fac"], 0.35, 0.6, 0.4, 1.0))
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = 1.0
    alpha = math_node(nt, "MULTIPLY", alpha, fade.outputs[0])
    additive_output(nt, color, math_node(nt, "MULTIPLY", alpha, strength))
    return m


def mat_rim(name, strength, dark_core=False, opacity=1.0):
    """Glow on the silhouette edges (hard bands by facing); optional dark metallic core."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.surface_render_method = "BLENDED"
    nt = m.node_tree
    nt.nodes.clear()
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.4
    edge = math_node(nt, "SUBTRACT", 1.0, lw.outputs["Facing"])  # 1 facing the camera, 0 at edges
    color = band_ramp(nt, edge)
    glow = map_range(nt, lw.outputs["Facing"], 0.05, 0.6, 0.15, 1.0)
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = opacity
    strength_socket = math_node(nt, "MULTIPLY", math_node(nt, "MULTIPLY", glow, fade.outputs[0]), strength)
    if dark_core:
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bsdf = node(nt, "ShaderNodeBsdfPrincipled", **{"Base Color": (0.035, 0.02, 0.06, 1), "Metallic": 0.85, "Roughness": 0.22})
        em = nt.nodes.new("ShaderNodeEmission")
        nt.links.new(color, em.inputs["Color"])
        nt.links.new(strength_socket, em.inputs["Strength"])
        add = nt.nodes.new("ShaderNodeAddShader")
        nt.links.new(bsdf.outputs[0], add.inputs[0])
        nt.links.new(em.outputs[0], add.inputs[1])
        nt.links.new(add.outputs[0], out.inputs["Surface"])
    else:
        additive_output(nt, color, strength_socket)
    return m


def fade_socket(material):
    return material.node_tree.nodes["Fade"].outputs[0]


def key_fade(material, pairs, interpolation="QUAD"):
    socket = fade_socket(material)
    for frame, value in pairs:
        socket.default_value = value
        socket.keyframe_insert("default_value", frame=frame)
    ease(material.node_tree, interpolation, "EASE_OUT")


def mat_telegraph(name):
    """Floor lane: bands across V, faint everywhere, bright where u < Fill (u = 0 at the caster)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.surface_render_method = "BLENDED"
    nt = m.node_tree
    nt.nodes.clear()
    uv = nt.nodes.new("ShaderNodeTexCoord").outputs["UV"]
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv, sep.inputs[0])
    across = math_node(nt, "MULTIPLY", math_node(nt, "ABSOLUTE", math_node(nt, "SUBTRACT", sep.outputs["Y"], 0.5)), 2.0)
    color = band_ramp(nt, map_range(nt, across, 0.0, 1.0, 0.25, 1.0))
    fill = nt.nodes.new("ShaderNodeValue")
    fill.name = "Fill"
    filled = math_node(nt, "LESS_THAN", sep.outputs["X"], fill.outputs[0])
    alpha = math_node(nt, "ADD", 0.22, math_node(nt, "MULTIPLY", filled, 0.78))
    alpha = math_node(nt, "MULTIPLY", alpha, map_range(nt, across, 0.85, 1.0, 1.0, 0.0))
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = 1.0
    alpha = math_node(nt, "MULTIPLY", alpha, fade.outputs[0])
    additive_output(nt, color, math_node(nt, "MULTIPLY", alpha, 2.2))
    return m


MAT = {
    "blade": mat_rim("Blade", 2.2, dark_core=True),
    "edge": mat_rim("BladeEdge", 3.2),
    "ribbon": mat_strip("Ribbon", 2.6, fade_along_u=True, flicker=True),
    "spike": mat_strip("Spike", 3.2, fade_along_u=True),
    "shard": mat_rim("Shard", 3.0),
}


# ---------------------------------------------------------------- template meshes (+Y forward, +Z up)
def mesh_object(name, bm, material, smooth=False):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material)
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(name, me)
    lib.objects.link(ob)
    return ob


BLADE_SCALE = 1.5  # bold silhouettes that read from the zoomed-out game camera
PROFILE = [(w * BLADE_SCALE, y * BLADE_SCALE) for w, y in ((0.0, 0.0), (0.16, 0.35), (0.22, 0.9), (0.2, 1.4), (0.1, 1.85), (0.0, 2.2))]  # (half width, y)


def blade_rows(bm, widen=1.0, thick=0.07):
    rows = []
    for hw, y in PROFILE:
        z = thick * BLADE_SCALE if 0 < y < PROFILE[-1][1] else 0
        rows.append([bm.verts.new(v) for v in ((-hw * widen, y, 0), (0, y, z), (hw * widen, y, 0), (0, y, -z))])
    for a, b in zip(rows, rows[1:]):
        for k in range(4):
            bm.faces.new((a[k], a[(k + 1) % 4], b[(k + 1) % 4], b[k]))


bm = bmesh.new()
blade_rows(bm)
guard = bmesh.ops.create_cube(bm, size=1.0)["verts"]
bmesh.ops.scale(bm, vec=(0.62 * BLADE_SCALE, 0.12, 0.16), verts=guard)
grip = bmesh.ops.create_cone(bm, cap_ends=True, segments=8, radius1=0.09, radius2=0.11, depth=0.9)["verts"]
bmesh.ops.rotate(bm, cent=(0, 0, 0), matrix=Matrix.Rotation(math.radians(90), 3, "X"), verts=grip)
bmesh.ops.translate(bm, vec=(0, -0.52, 0), verts=grip)
pommel = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=0.15)["verts"]
bmesh.ops.translate(bm, vec=(0, -1.05, 0), verts=pommel)
bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-4)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
T_BLADE = mesh_object("T_Blade", bm, MAT["blade"])

bm = bmesh.new()
blade_rows(bm, widen=1.25, thick=0.11)
bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-4)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
T_EDGE = mesh_object("T_BladeEdge", bm, MAT["edge"], smooth=True)

bm = bmesh.new()
tip, tail = bm.verts.new((0, 1.0, 0)), bm.verts.new((0, -0.5, 0))
mid = [bm.verts.new((math.cos(a) * r, 0.07, math.sin(a) * r)) for a, r in ((0, 0.22), (1.7, 0.15), (3.3, 0.25), (4.8, 0.13))]
for i in range(4):
    bm.faces.new((tip, mid[i], mid[(i + 1) % 4]))
    bm.faces.new((tail, mid[(i + 1) % 4], mid[i]))
bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
T_SHARD = mesh_object("T_Shard", bm, MAT["shard"])

bm = bmesh.new()
bmesh.ops.create_icosphere(bm, subdivisions=0, radius=0.2)
for v in bm.verts:
    v.co.y *= 1.8  # stretched glint, points along its travel
T_MOTE = mesh_object("T_Mote", bm, mat_rim("Mote", 4.0))

# Crossed streak cards: u = 0 at the head (origin), u = 1 at the tail (-Y).
bm = bmesh.new()
uvl = bm.loops.layers.uv.new("UVMap")
for rot in (0, math.pi / 2):
    R = Matrix.Rotation(rot, 3, "Y")
    vs = [bm.verts.new(R @ Vector(p)) for p in ((-0.17, 0, 0), (0.17, 0, 0), (0, -1.5, 0))]
    f = bm.faces.new(vs)
    for loop, c in zip(f.loops, ((0, 0), (0, 1), (1, 0.5))):
        loop[uvl].uv = c
T_SPIKE = mesh_object("T_Spike", bm, MAT["spike"])


def ribbon(name, length, radius, width, turns, phase):
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    prev = None
    steps = 72
    for i in range(steps + 1):
        s = i / steps
        ang = phase + s * turns * math.tau
        r = radius * (0.55 + 0.7 * s)
        wid = width * (1 - s) ** 0.5 + 0.01
        centre = Vector((math.cos(ang) * r, -s * length, math.sin(ang) * r))
        radial = Vector((math.cos(ang), 0, math.sin(ang)))
        a, b = bm.verts.new(centre - radial * wid / 2), bm.verts.new(centre + radial * wid / 2)
        if prev:
            f = bm.faces.new((prev[0], prev[1], b, a))
            for loop, c in zip(f.loops, ((prev[2], 0), (prev[2], 1), (s, 1), (s, 0))):
                loop[uvl].uv = c
        prev = (a, b, s)
    return mesh_object(name, bm, MAT["ribbon"])


T_RIB_A = ribbon("T_RibbonA", 7.5, 0.8, 0.55, 1.7, 0.0)
T_RIB_B = ribbon("T_RibbonB", 7.5, 0.8, 0.55, 1.7, math.pi)
T_RIB_C = ribbon("T_RibbonC", 4.5, 0.42, 0.28, 2.4, math.pi / 2)


def slash_mesh(name):
    """A fanged crescent (arc bulging toward +Y), fangs on the inner edge, slightly thick."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    steps, span, prev = 44, math.radians(115), None
    for i in range(steps + 1):
        s = i / steps
        a = -span / 2 + s * span + math.pi / 2
        taper = math.sin(math.pi * s) ** 0.7
        tooth = abs(((s * 9) % 1) - 0.5) * 2
        inner = 1.0 - (0.16 + 0.24 * (1 - tooth)) * taper
        o = bm.verts.new((math.cos(a), math.sin(a), 0))
        n = bm.verts.new((math.cos(a) * inner, math.sin(a) * inner, 0))
        if prev:
            f = bm.faces.new((prev[0], prev[1], n, o))
            for loop, c in zip(f.loops, ((prev[2], 1), (prev[2], 0), (s, 0), (s, 1))):
                loop[uvl].uv = c
        prev = (o, n, s)
    return bm


# ---------------------------------------------------------------- set dressing
def capsule(name, location, height, radius, base_color, rim):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=16, v_segments=10, radius=radius)
    for v in bm.verts:
        if v.co.z > 0:
            v.co.z += height - 2 * radius
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    m = bpy.data.materials.new(name + "Mat")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*base_color, 1)
    bsdf.inputs["Roughness"].default_value = 0.6
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.25
    nt.links.new(lw.outputs["Fresnel"], bsdf.inputs["Emission Strength"])
    bsdf.inputs["Emission Color"].default_value = (*rim, 1)
    me.materials.append(m)
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    ob.location = location
    ob.location.z += radius
    return ob, m


floor_me = bpy.data.meshes.new("Floor")
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=60)
bm.to_mesh(floor_me)
bm.free()
floor = bpy.data.objects.new("Floor", floor_me)
sc.collection.objects.link(floor)
floor.location = (14, 0, 0)
fm = bpy.data.materials.new("FloorMat")
fm.use_nodes = True
nt = fm.node_tree
bsdf = nt.nodes["Principled BSDF"]
vor = nt.nodes.new("ShaderNodeTexVoronoi")
vor.inputs["Scale"].default_value = 0.35
noise = nt.nodes.new("ShaderNodeTexNoise")
noise.inputs["Scale"].default_value = 2.0
mix = nt.nodes.new("ShaderNodeMix")
mix.data_type = "RGBA"
mix.inputs["A"].default_value = (0.075, 0.07, 0.14, 1)
mix.inputs["B"].default_value = (0.12, 0.11, 0.22, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.55
floor_me.materials.append(fm)

caster, _ = capsule("Nyx", (0, 0, 0), 4.6, 0.75, (0.05, 0.04, 0.09), (0.2, 0.9, 0.65))
dummy, dummy_mat = capsule("Dummy", (17.6, 0, 0), 4.6, 0.85, (0.32, 0.12, 0.08), (0.9, 0.4, 0.2))

moon = bpy.data.objects.new("Moon", bpy.data.lights.new("Moon", "SUN"))
sc.collection.objects.link(moon)
moon.data.energy = 2.2
moon.data.color = (0.6, 0.62, 1.0)
moon.rotation_euler = (math.radians(50), 0, math.radians(35))

HAND_Z = 2.6
HAND = Vector((0.9, 0.0, HAND_Z))
SPEED = 100.0  # studs per second, as in game


# ---------------------------------------------------------------- the effect
def throw(f0, direction, distance, ending):
    """One dagger: throw burst, flight with blade/afterimages/ribbons/light, then hit or break-up."""
    direction = direction.normalized()
    yaw = yaw_of(direction)
    start = HAND + direction * 0.4
    end = start + direction * distance
    f_end = f0 + round(distance / SPEED * TIME)
    tag = f"T{f0}"

    # Bolt: the moving frame everything rides on
    bolt = bpy.data.objects.new(tag + "_Bolt", None)
    sc.collection.objects.link(bolt)
    bolt.rotation_euler = (0, 0, yaw)
    key(bolt, f0, loc=start, scale=0.35)
    key(bolt, f0 + 4, scale=1.0)
    key(bolt, f_end, loc=end, scale=1.0)
    ease(bolt, "LINEAR", paths=["location"])
    ease(bolt, "BACK", "EASE_OUT", paths=["scale"])
    hide_outside(bolt, f0, f_end + 30)

    spin = bpy.data.objects.new(tag + "_Spin", None)
    sc.collection.objects.link(spin)
    spin.parent = bolt
    key(spin, f0, rot=(0, 0, 0))
    key(spin, f_end, rot=(0, (f_end - f0) / TIME * 7 * math.tau, 0))  # rolls 7 times a second
    ease(spin, "LINEAR")
    for template in (T_BLADE, T_EDGE):
        part = inst(template, tag + "_" + template.name[2:])
        part.parent = spin
        hide_outside(part, f0, f_end)

    # Afterimages: copies of the blade lagging behind along the path, each fainter.
    for k, (lag, opacity) in enumerate(((3, 0.55), (6, 0.32), (9, 0.16))):
        ghost_mat = mat_rim(f"{tag}_Ghost{k}", 6.0, opacity=opacity)
        ghost = bpy.data.objects.new(f"{tag}_Ghost{k}", T_EDGE.data.copy())
        ghost.visible_shadow = False
        ghost.data.materials[0] = ghost_mat
        sc.collection.objects.link(ghost)
        ghost.rotation_euler = (0, 0, yaw)
        key(ghost, f0 + lag, loc=start)
        key(ghost, f_end + lag, loc=end)
        ease(ghost, "LINEAR")
        key_fade(ghost_mat, ((f_end, opacity), (f_end + lag + 4, 0.0)))
        hide_outside(ghost, f0 + lag, f_end + lag + 4)

    # Corkscrew energy ribbons wrapping the flight, spinning the other way to the blade.
    rib_spin = bpy.data.objects.new(tag + "_RibSpin", None)
    sc.collection.objects.link(rib_spin)
    rib_spin.parent = bolt
    rib_spin.location = (0, 0.6, 0)
    key(rib_spin, f0, rot=(0, 0, 0), scale=(1, 0.15, 1))
    key(rib_spin, f0 + 8, scale=(1, 1, 1))
    key(rib_spin, f_end, rot=(0, -(f_end - f0) / TIME * 5 * math.tau, 0))
    ease(rib_spin, "LINEAR", paths=["rotation_euler"])
    ease(rib_spin, "QUAD", "EASE_OUT", paths=["scale"])
    for template in (T_RIB_A, T_RIB_B, T_RIB_C):
        rib = inst(template, tag + "_" + template.name[2:])
        rib.parent = rib_spin
        hide_outside(rib, f0, f_end + 14)
    # Ribbons wind in tight and thin away after the flight ends
    key(rib_spin, f_end, scale=(1, 1, 1))
    key(rib_spin, f_end + 14, scale=(0.35, 0.25, 0.35), rot=(0, -(f_end - f0 + 14) / TIME * 5 * math.tau, 0))
    ease(rib_spin, "QUAD", "EASE_OUT", paths=["scale"])

    light = bpy.data.objects.new(tag + "_Light", bpy.data.lights.new(tag + "_Light", "POINT"))
    sc.collection.objects.link(light)
    light.parent = bolt
    light.data.color = MINT
    light.data.shadow_soft_size = 0.6
    for f, energy in ((f0 - 1, 0), (f0, 600), (f_end, 600), (f_end + 16, 0)):
        light.data.energy = energy
        light.data.keyframe_insert("energy", frame=f)
    ease(light.data, "QUAD", "EASE_OUT")

    # Particle trail: glints and sparks shed along the path, drifting back and fading.
    for fr in range(f0 + 1, f_end):
        t = (fr - f0) / max(f_end - f0, 1)
        at = start.lerp(end, t) + Vector((random.uniform(-0.35, 0.35), random.uniform(-0.35, 0.35), random.uniform(-0.3, 0.4)))
        drift = -direction * random.uniform(1.5, 4) + Vector((random.uniform(-1.5, 1.5), random.uniform(-1.5, 1.5), random.uniform(0.5, 2.2)))
        flying_piece(T_MOTE, f"{tag}_Trail{fr}", at, drift, fr, random.randint(22, 40), random.uniform(0.45, 0.9),
                     spin=(random.uniform(-5, 5), random.uniform(-5, 5), 0))
        if fr % 2 == 0:
            flying_piece(T_SPIKE, f"{tag}_TrailSpark{fr}", at, -direction * random.uniform(5, 9) + Vector((0, 0, random.uniform(0, 1.5))), fr,
                         random.randint(10, 16), random.uniform(0.5, 0.8))

    burst(start, direction, f0)
    if ending == "hit":
        impact(end, direction, f_end)
    else:
        break_up(end, direction, f_end)
    return f_end


def flying_piece(template, name, origin, velocity, f0, life, size, spin=None, gravity=0.0):
    """A piece that flies out, slows (ease out) and shrinks away."""
    ob = inst(template, name)
    direction = velocity.normalized() if velocity.length > 0 else Vector((0, 1, 0))
    rot = direction.to_track_quat("Y", "Z").to_euler()
    end = origin + velocity * (life / TIME) + Vector((0, 0, -gravity))
    end.z = max(end.z, 0.15)
    spin = spin or (0, 0, 0)
    key(ob, f0 - 1, scale=0.0)
    key(ob, f0, loc=origin, rot=rot, scale=size * 0.6)
    key(ob, f0 + max(2, life // 6), scale=size)
    key(ob, f0 + life, loc=end, rot=(rot.x + spin[0], rot.y + spin[1], rot.z + spin[2]), scale=0.0)
    ease(ob, "QUAD", "EASE_OUT")
    for fc in all_fcurves(ob):
        if fc.data_path == "scale":
            fc.keyframe_points[0].interpolation = "CONSTANT"
    hide_outside(ob, f0, f0 + life)
    return ob


def cone_dir(direction, degrees, lift=(0.0, 0.25)):
    a = math.atan2(direction.y, direction.x) + math.radians(random.uniform(-degrees, degrees))
    return Vector((math.cos(a), math.sin(a), random.uniform(*lift))).normalized()


def burst(origin, direction, f0):
    """Throw burst at the hand: a fan of streaks, a few shards and a gust of shadow smoke."""
    for i in range(8):
        d = cone_dir(direction, 38, (-0.05, 0.3))
        flying_piece(T_SPIKE, f"B{f0}_Spike{i}", origin, d * random.uniform(14, 24), f0, random.randint(12, 18), random.uniform(1.1, 1.8))
    for i in range(4):
        d = cone_dir(direction, 70, (0.0, 0.5))
        flying_piece(T_SHARD, f"B{f0}_Shard{i}", origin, d * random.uniform(5, 9), f0, random.randint(20, 30), random.uniform(0.5, 0.8),
                     spin=(random.uniform(-6, 6), random.uniform(-6, 6), 0))


def impact(point, direction, f0):
    """Small directional hit: a fanged slash across the target, shards and streaks continuing on."""
    m = mat_strip(f"I{f0}_SlashMat", 9.0, flicker=True)
    ob = bpy.data.objects.new(f"I{f0}_Slash", bpy.data.meshes.new(f"I{f0}_SlashMesh"))
    ob.visible_shadow = False
    slash_mesh("").to_mesh(ob.data)
    ob.data.materials.append(m)
    sc.collection.objects.link(ob)
    yaw = yaw_of(direction)
    ob.location = point - direction * 0.6
    # lies almost flat so the crescent reads from the top-down camera, and sweeps across the target
    key(ob, f0, rot=(math.radians(12), 0, yaw - math.radians(40)), scale=1.0)
    key(ob, f0 + 10, scale=2.4)
    key(ob, f0 + 34, rot=(math.radians(12), 0, yaw + math.radians(25)), scale=2.8)
    ease(ob, "QUAD", "EASE_OUT")
    key_fade(m, ((f0, 0.0), (f0 + 3, 1.0), (f0 + 12, 1.0), (f0 + 34, 0.0)))
    hide_outside(ob, f0, f0 + 34)
    for i in range(6):
        d = cone_dir(direction, 28, (0.0, 0.35))
        flying_piece(T_SPIKE, f"I{f0}_Spike{i}", point, d * random.uniform(16, 26), f0, random.randint(12, 18), random.uniform(1.0, 1.5))
    for i in range(5):
        d = cone_dir(direction, 45, (0.1, 0.6))
        flying_piece(T_SHARD, f"I{f0}_Shard{i}", point, d * random.uniform(8, 14), f0, random.randint(24, 36), random.uniform(0.5, 0.75),
                     spin=(random.uniform(-8, 8), random.uniform(-8, 8), 0), gravity=1.2)
    # the target flinches away from the hit and recovers
    tilt_axis = Vector((-direction.y, direction.x, 0))
    for f, angle in ((f0 - 1, 0.0), (f0 + 3, 0.22), (f0 + 26, 0.0)):
        dummy.rotation_euler = (tilt_axis.x * angle, tilt_axis.y * angle, 0)
        dummy.keyframe_insert("rotation_euler", frame=f)
    ease(dummy, "QUAD", "EASE_OUT", paths=["rotation_euler"])
    # shadow wound: motes burst off the target's body around the hit
    for i in range(12):
        d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.2, 1))).normalized()
        flying_piece(T_MOTE, f"I{f0}_Wound{i}", point + d * 0.4, (d + direction * 0.6) * random.uniform(4, 9), f0 + random.randint(0, 3),
                     random.randint(22, 34), random.uniform(0.6, 1.0), spin=(random.uniform(-6, 6), 0, random.uniform(-6, 6)))
    # the dummy flashes with the hit
    em = dummy_mat.node_tree.nodes["Principled BSDF"].inputs["Emission Strength"]
    lw = dummy_mat.node_tree.nodes["Layer Weight"]
    for f, v in ((f0 - 1, 0.25), (f0, 1.0), (f0 + 3, 1.0), (f0 + 20, 0.25)):
        lw.inputs["Blend"].default_value = v
        lw.inputs["Blend"].keyframe_insert("default_value", frame=f)


def break_up(point, direction, f0):
    """End of range: the blade shatters into slivers that drift on, slow and glitter away."""
    for i in range(10):
        d = cone_dir(direction, 30, (-0.1, 0.3))
        flying_piece(T_SHARD, f"X{f0}_Shard{i}", point, d * random.uniform(5, 12), f0, random.randint(36, 56), random.uniform(0.35, 0.7),
                     spin=(random.uniform(-7, 7), random.uniform(-7, 7), random.uniform(-3, 3)), gravity=0.4)
    for i in range(7):
        d = cone_dir(direction, 22, (-0.05, 0.2))
        flying_piece(T_SPIKE, f"X{f0}_Spike{i}", point, d * random.uniform(6, 12), f0, random.randint(16, 26), random.uniform(0.6, 1.1))


def strip_mesh(name, length, width, head):
    """Flat lane on the floor from the origin along +Y, ending in an arrow head; u along the length."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    body = length - head
    quad = ((-width / 2, 0), (width / 2, 0), (width / 2, body), (-width / 2, body))
    f = bm.faces.new([bm.verts.new((x, y, 0)) for x, y in quad])
    for loop, (x, y) in zip(f.loops, quad):
        loop[uvl].uv = (y / length, x / width + 0.5)
    tri = ((-width, body), (width, body), (0, length))
    f = bm.faces.new([bm.verts.new((x, y, 0)) for x, y in tri])
    for loop, (x, y) in zip(f.loops, tri):
        loop[uvl].uv = (y / length, x / (2 * width) + 0.5)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return me


def cast(f_start, f_release, direction):
    """Wind-up shown to everyone: an arrow on the floor fills toward the aim, a ring closes in at
    Nyx's feet, shadow motes stream into her hand and the blade forms there."""
    direction = direction.normalized()
    yaw = yaw_of(direction)
    tag = f"C{f_start}"
    # Floor arrow: faint lane, bright fill advancing from Nyx to the tip over the cast.
    m = mat_telegraph(tag + "_Lane")
    lane = bpy.data.objects.new(tag + "_Lane", strip_mesh(tag + "_LaneMesh", 9.0, 1.1, 1.4))
    lane.data.materials.append(m)
    lane.visible_shadow = False
    sc.collection.objects.link(lane)
    lane.location = Vector((0, 0, 0.03)) + direction * 1.0
    lane.rotation_euler = (0, 0, yaw)
    fill = m.node_tree.nodes["Fill"].outputs[0]
    for f, v in ((f_start, 0.0), (f_release, 1.05)):
        fill.default_value = v
        fill.keyframe_insert("default_value", frame=f)
    ease(m.node_tree, "LINEAR")
    key_fade(m, ((f_start, 0.0), (f_start + 3, 1.0), (f_release, 1.0), (f_release + 10, 0.0)))
    hide_outside(lane, f_start, f_release + 10)
    # Ring at the feet closing in as the cast completes.
    ring_mat = mat_rim(tag + "_RingMat", 3.0)
    bpy.ops.mesh.primitive_torus_add(major_radius=1.0, minor_radius=0.07, major_segments=48, minor_segments=6, location=(0, 0, 0.08))
    ring = bpy.context.active_object
    ring.name = tag + "_Ring"
    ring.data.materials.append(ring_mat)
    ring.visible_shadow = False
    key(ring, f_start, scale=(2.6, 2.6, 1))
    key(ring, f_release, scale=(1.1, 1.1, 1))
    ease(ring, "QUAD", "EASE_IN")
    key_fade(ring_mat, ((f_start, 0.0), (f_start + 3, 1.0), (f_release, 1.0), (f_release + 6, 0.0)))
    hide_outside(ring, f_start, f_release + 6)
    # Shadow motes converging on the hand.
    for i in range(14):
        offset = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.6, 0.8))).normalized() * random.uniform(1.8, 2.8)
        f0 = f_start + random.randint(0, CAST_FRAMES - 8)
        life = max(6, f_release - f0 - random.randint(0, 4))
        flying_piece(T_MOTE, f"{tag}_In{i}", HAND + offset, -offset / (life / TIME), f0, life, random.uniform(0.6, 1.0))
    # The blade forms in the hand (grows in), then is replaced by the thrown dagger.
    form = bpy.data.objects.new(tag + "_Form", None)
    sc.collection.objects.link(form)
    form.location = HAND
    form.rotation_euler = (0, 0, yaw)
    key(form, f_start, scale=0.05)
    key(form, f_release, scale=0.75)
    ease(form, "QUAD", "EASE_IN")
    for template in (T_BLADE, T_EDGE):
        piece = inst(template, tag + "_Form" + template.name[2:])
        piece.parent = form
        hide_outside(piece, f_start, f_release - 1)


DIR1 = Vector((1, 0, 0))
DIR2 = Vector((math.cos(math.radians(-24)), math.sin(math.radians(-24)), 0))
CAST_FRAMES = round(0.2 * TIME)  # Umbral Dagger's cast time
THROWS = [(44, DIR1, 16.5, "hit"), (168, DIR2, 40.0, "break")]  # release frames
for f0, d, dist, ending in THROWS:
    cast(f0 - CAST_FRAMES, f0, d)
    throw(f0, d, dist, ending)


# ---------------------------------------------------------------- shadow smoke (simulated)
def smoke():
    dom_size = Vector((24, 10, 6))
    bpy.ops.mesh.primitive_cube_add(size=1, location=(9.0, -1.0, 3.0))
    domain = bpy.context.active_object
    domain.name = "SmokeDomain"
    domain.scale = dom_size
    mod = domain.modifiers.new("Fluid", "FLUID")
    mod.fluid_type = "DOMAIN"
    ds = mod.domain_settings
    ds.domain_type = "GAS"
    ds.resolution_max = 128
    ds.time_scale = 30 / TIME  # the timeline is slow motion; keep the smoke at real speed relative to it
    ds.use_dissolve_smoke = True
    ds.dissolve_speed = 70
    ds.vorticity = 0.25
    ds.cache_type = "ALL"
    ds.cache_directory = os.path.join(OUT, "smoke_cache")
    ds.cache_frame_start = 1
    ds.cache_frame_end = sc.frame_end
    ds.alpha = -0.15  # buoyancy: shadow smoke barely rises
    m = bpy.data.materials.new("ShadowSmoke")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    # Shadow smoke: deep violet with a faint inner glow so it reads on the dark floor
    vol.inputs["Color"].default_value = (0.22, 0.12, 0.4, 1)
    vol.inputs["Density"].default_value = 10.0
    vol.inputs["Absorption Color"].default_value = (0.05, 0.01, 0.12, 1)
    vol.inputs["Emission Strength"].default_value = 0.0  # emission is not scaled by density: it would fill the whole domain
    nt.links.new(vol.outputs[0], out.inputs["Volume"])
    domain.data.materials.append(m)

    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.65, location=HAND + DIR1 * 0.6)
    flow = bpy.context.active_object
    flow.name = "SmokeFlow"
    fmod = flow.modifiers.new("Fluid", "FLUID")
    fmod.fluid_type = "FLOW"
    fs = fmod.flow_settings
    fs.flow_type = "SMOKE"
    fs.flow_behavior = "INFLOW"
    fs.use_initial_velocity = True
    fs.velocity_factor = 0.0
    fs.smoke_color = (0.05, 0.03, 0.1)
    flow.hide_render = True
    for f0, d, _, _ in THROWS:
        v = d * 9 + Vector((0, 0, 1.5))
        for frame, density in ((f0 - 1, 0.0), (f0, 1.0), (f0 + 16, 1.0), (f0 + 17, 0.0)):
            fs.density = density
            fs.keyframe_insert("density", frame=frame)
            fs.velocity_coord = v
            fs.keyframe_insert("velocity_coord", frame=frame)
    for fc in all_fcurves(flow):
        for kp in fc.keyframe_points:
            kp.interpolation = "CONSTANT"
    # Hit puff off the target, pushed in the throw direction
    hit_frame = THROWS[0][0] + round(THROWS[0][2] / SPEED * TIME)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.55, location=HAND + DIR1 * 16.5)
    hit_flow = bpy.context.active_object
    hit_flow.name = "SmokeHitFlow"
    hm = hit_flow.modifiers.new("Fluid", "FLUID")
    hm.fluid_type = "FLOW"
    hs = hm.flow_settings
    hs.flow_type = "SMOKE"
    hs.flow_behavior = "INFLOW"
    hs.use_initial_velocity = True
    hs.velocity_coord = DIR1 * 5 + Vector((0, 0, 2))
    hit_flow.hide_render = True
    for frame, density in ((hit_frame - 1, 0.0), (hit_frame, 1.0), (hit_frame + 8, 1.0), (hit_frame + 9, 0.0)):
        hs.density = density
        hs.keyframe_insert("density", frame=frame)
    for fc in all_fcurves(hit_flow):
        for kp in fc.keyframe_points:
            kp.interpolation = "CONSTANT"
    return domain


domain = smoke()
cache_marker = os.path.join(OUT, "smoke_cache", "data")
if not os.path.isdir(cache_marker) or not os.listdir(cache_marker):
    with bpy.context.temp_override(object=domain, active_object=domain, selected_objects=[domain], selected_editable_objects=[domain]):
        bpy.ops.fluid.bake_all()
    print("SMOKE BAKED")


# ---------------------------------------------------------------- bloom + cameras
def bloom():
    if hasattr(sc, "compositing_node_group"):
        ng = bpy.data.node_groups.new("Bloom", "CompositorNodeTree")
        ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
        rl = ng.nodes.new("CompositorNodeRLayers")
        rl.scene = sc
        glare = ng.nodes.new("CompositorNodeGlare")
        for name, value in (("Type", "Bloom"), ("Threshold", 0.9), ("Size", 0.75), ("Strength", 0.8), ("Quality", "High")):
            if name in glare.inputs:
                glare.inputs[name].default_value = value
        out = ng.nodes.new("NodeGroupOutput")
        ng.links.new(rl.outputs["Image"], glare.inputs["Image"])
        ng.links.new(glare.outputs["Image"], out.inputs[0])
        sc.compositing_node_group = ng
    else:
        sc.use_nodes = True
        tree = sc.node_tree
        rl = tree.nodes.new("CompositorNodeRLayers")
        glare = tree.nodes.new("CompositorNodeGlare")
        glare.glare_type = "BLOOM"
        comp = tree.nodes.new("CompositorNodeComposite")
        tree.links.new(rl.outputs["Image"], glare.inputs["Image"])
        tree.links.new(glare.outputs["Image"], comp.inputs["Image"])


bloom()


def camera(name, location, target, lens):
    cam = bpy.data.objects.new(name, bpy.data.cameras.new(name))
    sc.collection.objects.link(cam)
    cam.location = Vector(location)
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = lens
    return cam


CAMS = {
    "game": camera("GameCam", (19, -30, 30), (19, -7.5, 0), 20),
    "close": camera("CloseCam", (8, -12, 6), (11, 0, 2.2), 28),
}


def use_video_output(path):
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "VIDEO"
    s.file_format = "FFMPEG"
    sc.render.ffmpeg.format = "MPEG4"
    sc.render.ffmpeg.codec = "H264"
    sc.render.ffmpeg.constant_rate_factor = "HIGH"
    sc.render.filepath = path


def use_png_output(path):
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.filepath = path


bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "nyx_dagger3d.blend"))

if MODE == "stills":
    for cam_name in ("game", "close"):
        sc.camera = CAMS[cam_name]
        for f in (26, 36, 46, 52, 62, 70, 196, 222):
            sc.frame_set(f)
            use_png_output(os.path.join(OUT, "stills", f"{cam_name}_{f:03d}.png"))
            bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
else:
    sc.frame_step = 1
    for cam_name in ("game", "close"):
        sc.camera = CAMS[cam_name]
        use_video_output(os.path.join(OUT, f"nyx_dagger_{cam_name}_slowmo.mp4"))
        bpy.ops.render.render(animation=True)
    sc.camera = CAMS["game"]
    sc.frame_step = 4  # every 4th slow-motion frame at 30 fps = real speed
    use_video_output(os.path.join(OUT, "nyx_dagger_game_realtime.mp4"))
    bpy.ops.render.render(animation=True)
    print("VIDEOS DONE")
