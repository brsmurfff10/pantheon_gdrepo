"""Mammon's kit as stylised (anime / cartoon) 3D effects, six stations in one scene, for review in
Blender's viewport. Same toon language as the other kits (hard colour bands, ink-outlined cel shapes,
streak bursts, impact frames); the shared helpers are copied from korrin_kit.py, the billow from
maren_kit.py. Mammon is the demon of greed: gold is his signature (coins thrown off his hits, gilded
smears, a golden shell), with alchemy (potions, oil) and hellfire.

    blender -b --factory-startup -P mammon_kit.py -- [stills]
Builds mammon_kit.blend. With "stills", also renders a few overview frames into stills/.
(mammon_kit.py is assembled from parts/ by build.sh.)

The timeline runs at TIME frames per real second (2x slow motion at 30 fps) and loops every LOOP
frames. Stations, back row then front:
  Cleave (LMB) | Potion Throw (RMB) | Dash (SPACE)
  Golden Form (Q) | Oil Slick (E) | Flame Burst (R)
Status marks: Toxin (green bubbles circling the head, a green ring at the feet), Slow (blue chevrons
sinking over the head), Oiled (a black drop over the head, oil dripping off the body, dark chevrons),
Burning (flames clinging to the body, a tick of embers every second).
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector, noise

OUT = os.path.dirname(os.path.abspath(__file__))
STILLS = "stills" in sys.argv
TIME = 60  # timeline frames per real second
LOOP = 380
random.seed(13)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "MammonKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.016, 0.012, 0.014, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

# band palettes: white core -> light tint -> main -> dark edge
FIRE = [(1, 1, 0.9), (1.0, 0.82, 0.3), (1.0, 0.42, 0.05), (0.5, 0.07, 0.02)]
EMBER = [(1, 0.95, 0.75), (1.0, 0.7, 0.25), (0.95, 0.32, 0.04), (0.4, 0.06, 0.02)]
GOLD = [(1, 1, 0.92), (1.0, 0.93, 0.55), (1.0, 0.72, 0.12), (0.55, 0.3, 0.02)]
CRIMSON = [(1, 0.92, 0.88), (1.0, 0.45, 0.35), (0.85, 0.08, 0.12), (0.35, 0.02, 0.05)]
POISON = [(0.92, 1, 0.82), (0.62, 1.0, 0.35), (0.2, 0.75, 0.1), (0.05, 0.25, 0.04)]
ICE = [(1, 1, 1), (0.7, 0.88, 1.0), (0.3, 0.6, 1.0), (0.05, 0.18, 0.45)]
OILGLOW = [(0.9, 0.85, 1.0), (0.6, 0.45, 0.9), (0.3, 0.15, 0.55), (0.08, 0.03, 0.15)]
SOOT = [(0.62, 0.52, 0.45), (0.45, 0.37, 0.32), (0.3, 0.25, 0.22), (0.14, 0.12, 0.11)]
# flame bands (core -> tip) for the opaque outlined fire shapes: hellfire, gold at the heart, crimson at the tips
HELLFLAME = [(1.0, 0.97, 0.72), (1.0, 0.8, 0.2), (0.98, 0.32, 0.06), (0.55, 0.04, 0.06)]
# toon palettes for lit, outlined shapes (shadow, mid, light)
SMOKE_T = ((0.07, 0.05, 0.06), (0.19, 0.15, 0.16), (0.36, 0.3, 0.31))
DUST_T = ((0.22, 0.17, 0.13), (0.42, 0.35, 0.28), (0.62, 0.55, 0.46))
GOLD_T = ((0.45, 0.22, 0.02), (0.92, 0.62, 0.1), (1.0, 0.93, 0.55))
EXPLO_T = ((0.5, 0.05, 0.04), (1.0, 0.38, 0.07), (1.0, 0.86, 0.35))
FIRE_T = ((0.55, 0.04, 0.05), (1.0, 0.42, 0.08), (1.0, 0.9, 0.42))
POISON_T = ((0.05, 0.2, 0.05), (0.24, 0.66, 0.14), (0.64, 1.0, 0.36))
FROST_T = ((0.05, 0.18, 0.48), (0.22, 0.56, 1.0), (0.75, 0.94, 1.0))
GLASS_T = ((0.4, 0.55, 0.65), (0.72, 0.88, 0.95), (1.0, 1.0, 1.0))
HEAL_T = ((0.15, 0.5, 0.15), (0.45, 0.95, 0.4), (0.9, 1.0, 0.8))
OIL_DARK, OIL_MID = (0.0015, 0.001, 0.0025), (0.008, 0.005, 0.014)  # linear: about 0.03 and 0.1 on screen
INK = (0.02, 0.015, 0.02)
GOLD_LIGHT = (1.0, 0.75, 0.3)

# ======================================================================= animation helpers
def all_fcurves(owner):
    ad = owner.animation_data
    if not ad or not ad.action:
        return []
    act = ad.action
    try:
        return list(act.fcurves)
    except AttributeError:
        return [fc for layer in act.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]


def ease(owner, interpolation="QUAD", easing="EASE_OUT", paths=None):
    for fc in all_fcurves(owner):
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
    for f, hidden in ((first - 1, True), (first, False), (last, False), (last + 1, True)):
        ob.hide_render = hidden
        ob.hide_viewport = hidden
        ob.keyframe_insert("hide_render", frame=f)
        ob.keyframe_insert("hide_viewport", frame=f)


def link(ob):
    sc.collection.objects.link(ob)
    return ob


def inst(template, name):
    """An instance sharing the template's mesh, with its outline modifier if it has one."""
    ob = bpy.data.objects.new(name, template.data)
    ob.visible_shadow = False
    for m in template.modifiers:
        copy = ob.modifiers.new(m.name, m.type)
        for attr in ("thickness", "offset", "use_flip_normals", "use_rim", "material_offset", "use_even_offset"):
            setattr(copy, attr, getattr(m, attr))
    return link(ob)


def empty(name):
    return link(bpy.data.objects.new(name, None))


# ======================================================================= materials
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


def band_ramp(nt, fac, palette):
    """Hard colour bands: white core -> light tint -> main -> dark (fac 0 = core, 1 = edge)."""
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*palette[0], 1)
    els[1].position, els[1].color = 0.1, (*palette[1], 1)
    els.new(0.32).color = (*palette[2], 1)
    els.new(0.75).color = (*palette[3], 1)
    nt.links.new(fac, ramp.inputs["Fac"])
    return ramp.outputs["Color"]


def additive(nt, color, strength):
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(color, em.inputs["Color"])
    nt.links.new(strength, em.inputs["Strength"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])


def mat_rim(name, palette, strength, opacity=1.0):
    """Glow banded from the silhouette inward: white core, coloured rims."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.surface_render_method = "BLENDED"
    nt = m.node_tree
    nt.nodes.clear()
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.4
    color = band_ramp(nt, math_node(nt, "SUBTRACT", 1.0, lw.outputs["Facing"]), palette)
    glow = map_range(nt, lw.outputs["Facing"], 0.05, 0.6, 0.15, 1.0)
    additive(nt, color, math_node(nt, "MULTIPLY", math_node(nt, "MULTIPLY", glow, opacity), strength))
    return m


def mat_strip(name, palette, strength, fade_u=False, flicker=False):
    """UV strips (ribbons, streaks, lanes): bands across V, optional fade toward u = 1."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.surface_render_method = "BLENDED"
    m.use_backface_culling = False
    nt = m.node_tree
    nt.nodes.clear()
    uv = nt.nodes.new("ShaderNodeTexCoord").outputs["UV"]
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    sep.name = "UVSplit"
    nt.links.new(uv, sep.inputs[0])
    across = math_node(nt, "MULTIPLY", math_node(nt, "ABSOLUTE", math_node(nt, "SUBTRACT", sep.outputs["Y"], 0.5)), 2.0)
    color = band_ramp(nt, across, palette)
    alpha = map_range(nt, across, 0.9, 1.0, 1.0, 0.0)
    if fade_u:
        alpha = math_node(nt, "MULTIPLY", alpha, map_range(nt, sep.outputs["X"], 0.0, 1.0, 1.0, 0.0, smooth=True))
    if flicker:
        tex = nt.nodes.new("ShaderNodeTexNoise")
        tex.inputs["Scale"].default_value = 5.0
        nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["Object"], tex.inputs["Vector"])
        alpha = math_node(nt, "MULTIPLY", alpha, map_range(nt, tex.outputs["Fac"], 0.35, 0.6, 0.4, 1.0))
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = 1.0
    alpha = math_node(nt, "MULTIPLY", alpha, fade.outputs[0])
    additive(nt, color, math_node(nt, "MULTIPLY", alpha, strength))
    return m


def mat_arc(name, palette, strength, tail=0.35):
    """A strip shown only in a window behind a moving head (u from Head - tail to Head): a swoosh
    that follows something along a path."""
    m = mat_strip(name, palette, strength, flicker=True)
    nt = m.node_tree
    u = nt.nodes["UVSplit"].outputs["X"]
    head = nt.nodes.new("ShaderNodeValue")
    head.name = "Head"
    behind = math_node(nt, "SUBTRACT", head.outputs[0], u)  # 0 at the head, grows toward the tail
    inside = math_node(nt, "GREATER_THAN", behind, 0.0)
    window = math_node(nt, "MAXIMUM", math_node(nt, "MULTIPLY", inside, math_node(nt, "SUBTRACT", 1.0, math_node(nt, "DIVIDE", behind, tail))), 0.0)
    fade = nt.nodes["Fade"].outputs[0]
    target = [l for l in nt.links if l.from_socket == fade][0].to_socket
    nt.links.new(math_node(nt, "MULTIPLY", fade, window), target)
    return m


def mat_toon(name, palette):
    """Cel-shaded: three hard light bands from the sun (an ink outline is added per mesh)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
    diffuse.inputs["Color"].default_value = (1, 1, 1, 1)
    to_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diffuse.outputs[0], to_rgb.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*palette[0], 1)
    els[1].position, els[1].color = 0.35, (*palette[1], 1)
    els.new(0.8).color = (*palette[2], 1)
    nt.links.new(to_rgb.outputs["Color"], ramp.inputs["Fac"])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def mat_ink():
    m = bpy.data.materials.get("Ink")
    if m:
        return m
    m = bpy.data.materials.new("Ink")
    m.use_nodes = True
    m.use_backface_culling = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*INK, 1)
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def emissive(name, color, strength):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def key_value(material, node_name, pairs, interpolation="LINEAR"):
    socket = material.node_tree.nodes[node_name].outputs[0]
    for frame, value in pairs:
        socket.default_value = value
        socket.keyframe_insert("default_value", frame=frame)
    ease(material.node_tree, interpolation)


# ======================================================================= template meshes (+Y forward)
def mesh_object(name, bm, material, smooth=False, outline=0.0):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material)
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(name, me)
    lib.objects.link(ob)
    if outline:  # inverted hull: a slightly larger, inside-out copy in ink, seen only at the edges
        me.materials.append(mat_ink())
        sol = ob.modifiers.new("Outline", "SOLIDIFY")
        sol.thickness = outline
        sol.offset = 1.0
        sol.use_flip_normals = True
        sol.use_rim = False
        sol.material_offset = 1
        sol.use_even_offset = True
    return ob


def icosphere(bm, subdivisions, radius):
    return bmesh.ops.create_icosphere(bm, subdivisions=subdivisions, radius=radius)["verts"]


def lumpy(verts, amount, frequency, seed, squash=1.0):
    offset = Vector((seed * 3.1, seed * 1.7, seed * 2.3))
    for v in verts:
        v.co += v.co.normalized() * amount * noise.noise(v.co * frequency + offset)
        v.co.z *= squash


def cloud_mesh(seed, radius=0.6):
    """A cartoon puff: three overlapping lumpy balls, flattened a little."""
    bm = bmesh.new()
    for i, (x, y, z, r) in enumerate(((0, 0, 0, 1.0), (0.55, 0.15, -0.1, 0.72), (-0.5, -0.1, -0.12, 0.68))):
        verts = icosphere(bm, 2, radius * r)
        lumpy(verts, radius * r * 0.18, 2.4, seed + i)
        for v in verts:
            v.co += Vector((x, y, z)) * radius
            v.co.z *= 0.8
    return bm


def lathe(bm, profile, segments, cap_bottom=True, cap_top=True):
    """Revolves (radius, z) points about Z."""
    rings = []
    for r, z in profile:
        rings.append([bm.verts.new((math.cos(a) * r, math.sin(a) * r, z)) for a in (i / segments * math.tau for i in range(segments))])
    for lower, upper in zip(rings, rings[1:]):
        for i in range(segments):
            j = (i + 1) % segments
            bm.faces.new((lower[i], lower[j], upper[j], upper[i]))
    if cap_bottom:
        bm.faces.new(list(reversed(rings[0])))
    if cap_top:
        bm.faces.new(rings[-1])
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])


def star_mesh(points, r_outer, r_inner, thickness):
    """A faceted star around Z, raised to a ridge at the centre."""
    bm = bmesh.new()
    top = bm.verts.new((0, 0, thickness))
    bottom = bm.verts.new((0, 0, -thickness))
    ring = []
    for i in range(points * 2):
        a = i / (points * 2) * math.tau
        r = r_outer if i % 2 == 0 else r_inner
        ring.append(bm.verts.new((math.cos(a) * r, math.sin(a) * r, 0)))
    for i in range(len(ring)):
        bm.faces.new((top, ring[i], ring[(i + 1) % len(ring)]))
        bm.faces.new((bottom, ring[(i + 1) % len(ring)], ring[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def crystal_mesh(length, radius, sides=6, head=0.35, tail=0.25):
    """Elongated crystal along +Y: pointed head, faceted body, short pointed tail."""
    bm = bmesh.new()
    tip = bm.verts.new((0, length * (1 - tail), 0))
    back = bm.verts.new((0, -length * tail, 0))
    r1 = [bm.verts.new((math.cos(i / sides * math.tau) * radius, length * (1 - tail - head), math.sin(i / sides * math.tau) * radius)) for i in range(sides)]
    r2 = [bm.verts.new((math.cos(i / sides * math.tau) * radius * 0.8, 0, math.sin(i / sides * math.tau) * radius * 0.8)) for i in range(sides)]
    for i in range(sides):
        j = (i + 1) % sides
        bm.faces.new((tip, r1[i], r1[j]))
        bm.faces.new((r1[i], r2[i], r2[j], r1[j]))
        bm.faces.new((back, r2[j], r2[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def spike_mesh(length, width):
    """Crossed streak cards: u = 0 at the head (origin), u = 1 at the tail (-Y)."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    for rot in (0, math.pi / 2):
        R = Matrix.Rotation(rot, 3, "Y")
        vs = [bm.verts.new(R @ Vector(p)) for p in ((-width / 2, 0, 0), (width / 2, 0, 0), (0, -length, 0))]
        f = bm.faces.new(vs)
        for loop, c in zip(f.loops, ((0, 0), (0, 1), (1, 0.5))):
            loop[uvl].uv = c
    return bm


def ribbon_mesh(length, radius, width, turns, phase, steps=64):
    """A helical ribbon trailing back along -Y, widening as it spirals out."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    prev = None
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
    return bm


def path_ribbon(points, width, twist=0.0):
    """A strip along a list of points (u = 0 at the first, 1 at the last), its width laid across the
    path horizontally so the top-down camera sees it face on, twisting `twist` radians along it."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    lengths = [0.0]
    for a, b in zip(points, points[1:]):
        lengths.append(lengths[-1] + (b - a).length)
    prev = None
    for i, p in enumerate(points):
        d = (points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]).normalized()
        side = Matrix.Rotation(twist * i / len(points), 3, d) @ d.cross(Vector((0, 0, 1))).normalized()
        s = lengths[i] / lengths[-1]
        a, b = bm.verts.new(p - side * width / 2), bm.verts.new(p + side * width / 2)
        if prev:
            f = bm.faces.new((prev[0], prev[1], b, a))
            for loop, c in zip(f.loops, ((prev[2], 0), (prev[2], 1), (s, 1), (s, 0))):
                loop[uvl].uv = c
        prev = (a, b, s)
    return bm


def torus_bm(major, minor, segments=64, sides=8):
    bm = bmesh.new()
    grid = []
    for i in range(segments):
        a = i / segments * math.tau
        centre = Vector((math.cos(a) * major, math.sin(a) * major, 0))
        grid.append([bm.verts.new(centre + Vector((math.cos(a) * math.cos(b), math.sin(a) * math.cos(b), math.sin(b))) * minor) for b in (j / sides * math.tau for j in range(sides))])
    for i in range(segments):
        for j in range(sides):
            bm.faces.new((grid[i][j], grid[i][(j + 1) % sides], grid[(i + 1) % segments][(j + 1) % sides], grid[(i + 1) % segments][j]))
    return bm

def mat_flame(name, palette, strength=1.5):
    """Opaque cartoon fire in hard bands: a hot core where it faces the camera low down, dark red at
    the silhouette and the tip. Opaque so an ink outline can sit around it."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["Generated"], sep.inputs[0])
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.35
    edge = math_node(nt, "MULTIPLY", math_node(nt, "SUBTRACT", 1.0, lw.outputs["Facing"]), 0.8)
    fac = math_node(nt, "SUBTRACT", math_node(nt, "ADD", edge, math_node(nt, "MULTIPLY", sep.outputs["Z"], 0.5)), 0.12)
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*palette[0], 1)
    els[1].position, els[1].color = 0.25, (*palette[1], 1)
    els.new(0.5).color = (*palette[2], 1)
    els.new(0.8).color = (*palette[3], 1)
    nt.links.new(fac, ramp.inputs["Fac"])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def flame_mesh(seed, height=1.6, radius=0.45, curl=0.32, segments=12, rings=14):
    """A cartoon flame tongue standing on its base: a fat teardrop drawn up into a point that curls
    toward +X."""
    bm = bmesh.new()
    profile = []
    for i in range(rings + 1):
        t = i / rings
        profile.append((radius * math.sin(min(t * 2.2, 1) * math.pi / 2) ** 0.7 * (1 - t) ** 1.3, t * height))
    lathe(bm, profile, segments, cap_bottom=False, cap_top=False)
    off = Vector((seed * 2.3, seed * 1.1, seed * 3.7))
    for v in bm.verts:
        k = v.co.z / height
        v.co.x += curl * height * k * k + 0.14 * radius * noise.noise(v.co * 2.5 + off)
        v.co.y += 0.14 * radius * noise.noise(v.co * 2.5 + off + Vector((5, 0, 0)))
    return bm


def crescent_mesh(radius, a0, a1, width, steps=40):
    """A smear crescent in the XY plane sweeping from angle a0 to a1 (radians from +X), thickest in
    the middle: u runs along the sweep, v across it."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    prev = None
    for i in range(steps + 1):
        s = i / steps
        a = a0 + (a1 - a0) * s
        w = width * math.sin(math.pi * s) ** 0.6 + 0.02
        d = Vector((math.cos(a), math.sin(a), 0))
        inner, outer = bm.verts.new(d * (radius - w * 0.35)), bm.verts.new(d * (radius + w * 0.65))
        if prev:
            f = bm.faces.new((prev[0], prev[1], outer, inner))
            for loop, c in zip(f.loops, ((prev[2], 0), (prev[2], 1), (s, 1), (s, 0))):
                loop[uvl].uv = c
        prev = (inner, outer, s)
    return bm


def crack_mesh(seed, length=3.2):
    """A jagged lava crack lying on the floor, running out from the origin along +Y."""
    rnd = random.Random(seed)
    pts = [Vector((rnd.uniform(-0.3, 0.3) if i else 0, i * length / 7, 0)) for i in range(8)]
    return path_ribbon(pts, 0.3)


# ======================================================================= Mammon's materials and meshes
def mat_toon_vc(name, shadow=0.55, highlight=1.3):
    """Cel-shaded like mat_toon, but the colour comes from the mesh's "Col" attribute (one object can
    carry several colours, e.g. a potion's liquid and its cork, under one ink outline)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
    to_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diffuse.outputs[0], to_rgb.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (shadow, shadow, shadow, 1)
    els[1].position, els[1].color = 0.35, (1, 1, 1, 1)
    els.new(0.8).color = (highlight, highlight, highlight, 1)
    nt.links.new(to_rgb.outputs["Color"], ramp.inputs["Fac"])
    col = nt.nodes.new("ShaderNodeAttribute")
    col.attribute_name = "Col"
    mul = nt.nodes.new("ShaderNodeMix")
    mul.data_type = "RGBA"
    mul.blend_type = "MULTIPLY"
    mul.inputs["Factor"].default_value = 1.0
    nt.links.new(col.outputs["Color"], mul.inputs[6])  # the RGBA A / B / Result sockets
    nt.links.new(ramp.outputs["Color"], mul.inputs[7])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(mul.outputs[2], em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def mat_oil(name):
    """Black oil: near-black cel bands (a violet tint in the lit one) and a hard white specular hotspot."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
    to_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diffuse.outputs[0], to_rgb.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*OIL_DARK, 1)
    els[1].position, els[1].color = 0.35, (*OIL_MID, 1)
    nt.links.new(to_rgb.outputs["Color"], ramp.inputs["Fac"])
    try:
        glossy = nt.nodes.new("ShaderNodeBsdfGlossy")
    except RuntimeError:
        glossy = nt.nodes.new("ShaderNodeBsdfAnisotropic")
    glossy.inputs["Roughness"].default_value = 0.12
    spec_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(glossy.outputs[0], spec_rgb.inputs[0])
    bw = nt.nodes.new("ShaderNodeRGBToBW")
    nt.links.new(spec_rgb.outputs["Color"], bw.inputs[0])
    spec = math_node(nt, "GREATER_THAN", bw.outputs[0], 0.3)
    color = ramp.outputs["Color"]
    for mask, tint in ((spec, (0.85, 0.82, 1.0)),):
        add = nt.nodes.new("ShaderNodeMix")
        add.data_type = "RGBA"
        add.blend_type = "ADD"
        nt.links.new(mask, add.inputs["Factor"])
        nt.links.new(color, add.inputs[6])
        add.inputs[7].default_value = (*tint, 1)
        color = add.outputs[2]
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(color, em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def mat_ghost(name, palette, strength):
    """mat_rim with a Fade value (keyed per afterimage)."""
    m = mat_rim(name, palette, strength)
    nt = m.node_tree
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = 1.0
    em = next(n for n in nt.nodes if n.type == "EMISSION")
    old = em.inputs["Strength"].links[0]
    prior = old.from_socket
    nt.links.remove(old)
    nt.links.new(math_node(nt, "MULTIPLY", prior, fade.outputs[0]), em.inputs["Strength"])
    return m


def mat_blade(name, palette, strength=1.6):
    """A slash blade's energy, unlit, in hard bands across it: white-hot along the cutting (outer) edge,
    through gold, to dark crimson along the inner edge (UV v: 0 inner, 1 outer)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["UV"], sep.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*palette[0], 1)
    els[1].position, els[1].color = 0.14, (*palette[1], 1)
    els.new(0.42).color = (*palette[2], 1)
    els.new(0.8).color = (*palette[3], 1)
    nt.links.new(math_node(nt, "SUBTRACT", 1.0, sep.outputs["Y"]), ramp.inputs["Fac"])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def blade_mesh(radius, a0, a1, width, thickness, steps=40):
    """A solid slash crescent in the XY plane from angle a0 to a1 (radians from +X): wedge-shaped in
    section (thick along its inner edge, sharp along the outer), fattest mid-sweep, pointed at both
    ends. UV: u along the sweep, v 0 along the inner edge to 1 along the outer."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    rings = []
    for i in range(steps + 1):
        s = i / steps
        a = a0 + (a1 - a0) * s
        k = math.sin(math.pi * s) ** 0.7
        w, t = width * k + 0.01, thickness * k + 0.005
        d = Vector((math.cos(a), math.sin(a), 0))
        inner = d * (radius - w * 0.4)
        rings.append((s, [bm.verts.new(inner + Vector((0, 0, t / 2))), bm.verts.new(d * (radius + w * 0.6)), bm.verts.new(inner - Vector((0, 0, t / 2)))]))
    vs = (0.0, 1.0, 0.0)  # v of the top-inner, outer and bottom-inner points
    for (s0, r0), (s1, r1) in zip(rings, rings[1:]):
        for j in range(3):
            k = (j + 1) % 3
            f = bm.faces.new((r0[j], r0[k], r1[k], r1[j]))
            for loop, c in zip(f.loops, ((s0, vs[j]), (s0, vs[k]), (s1, vs[k]), (s1, vs[j]))):
                loop[uvl].uv = c
    bm.faces.new(list(reversed(rings[0][1])))
    bm.faces.new(rings[-1][1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def billow_mesh(seed, radius=1.0):
    """An anime explosion billow: a cauliflower of lumpy balls clustered on a big one."""
    bm = bmesh.new()
    rng = random.Random(seed)
    for i in range(5):
        r = radius * (1.0 if i == 0 else rng.uniform(0.5, 0.72))
        offset = Vector((0, 0, 0)) if i == 0 else Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.4, 0.8))).normalized() * radius * 0.6
        verts = icosphere(bm, 2, r)
        lumpy(verts, r * 0.14, 2.2, seed * 7 + i)
        for v in verts:
            v.co += offset
    return bm


def bar(bm, a, b, thickness):
    """A square-section bar from a to b."""
    a, b = Vector(a), Vector(b)
    d = b - a
    rot = d.normalized().to_track_quat("X", "Z").to_matrix().to_4x4()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation((a + b) / 2) @ rot @ Matrix.Diagonal((d.length + thickness, thickness, thickness, 1)))


def capsule_bm(height, radius, origin_at_feet=False):
    """The stand-in characters' capsule shape (centred like capsule()'s, or standing on its origin)."""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=16, v_segments=10, radius=radius)
    for v in bm.verts:
        if v.co.z > 0:
            v.co.z += height - 2 * radius
        if origin_at_feet:
            v.co.z += radius
    return bm


def coin_mesh():
    """A fat gold coin lying flat: a disc with a raised rim."""
    bm = bmesh.new()
    lathe(bm, [(0.0, -0.035), (0.24, -0.035), (0.26, 0.0), (0.24, 0.035), (0.17, 0.035), (0.16, 0.02), (0.0, 0.02)], 18, cap_bottom=False, cap_top=False)
    return bm


def potion_mesh(liquid):
    """A round-bottomed flask filled with `liquid`, its cork in brown, standing on its origin."""
    bm = bmesh.new()
    lathe(bm, [(0.0, 0.0), (0.2, 0.02), (0.33, 0.12), (0.38, 0.28), (0.35, 0.44), (0.24, 0.56), (0.12, 0.62), (0.1, 0.72), (0.13, 0.76), (0.0, 0.76)], 16, cap_bottom=False, cap_top=False)
    flask = set(bm.verts)
    lathe(bm, [(0.0, 0.75), (0.105, 0.75), (0.115, 0.9), (0.0, 0.92)], 10, cap_bottom=False, cap_top=False)
    layer = bm.loops.layers.color.new("Col")
    for f in bm.faces:
        c = f.calc_center_median()
        if not any(v in flask for v in f.verts):
            col = (0.42, 0.26, 0.13)  # the cork
        elif 0.14 < c.z < 0.42 and c.x < -0.1 and c.y < -0.1:
            col = (1, 1, 1)  # a white shine streak down the flask's front-left
        else:
            col = liquid
        for loop in f.loops:
            loop[layer] = (*col, 1)
    return bm


def teardrop_mesh(radius=0.15, stretch=1.9):
    """A drop: round head, drawn into a point behind it (along -Y)."""
    bm = bmesh.new()
    verts = icosphere(bm, 2, radius)
    for v in verts:
        t = max(-v.co.y / radius, 0)  # 0 at the middle, 1 at the back
        v.co.x *= 1 - 0.85 * t ** 1.4
        v.co.z *= 1 - 0.85 * t ** 1.4
        v.co.y = v.co.y * (1 + (stretch - 1) * t) if v.co.y < 0 else v.co.y
    return bm


def puddle_mesh(seed, radius=1.0, thickness=0.07):
    """A splat on the floor: a flat blob with a wobbling edge."""
    bm = bmesh.new()
    verts = icosphere(bm, 3, radius)
    off = Vector((seed * 2.7, seed * 1.3, 0))
    for v in verts:
        flat = Vector((v.co.x, v.co.y, 0))
        a = math.atan2(v.co.y, v.co.x)
        k = 1 + 0.22 * noise.noise(Vector((math.cos(a) * 1.6, math.sin(a) * 1.6, 0)) + off)
        v.co = Vector((flat.x * k, flat.y * k, max(v.co.z, -0.2 * radius) * thickness / radius + thickness * 0.5))
    return bm


def chevron_mesh():
    """A downward chevron (the Slow mark), in the XZ plane."""
    bm = bmesh.new()
    bar(bm, (0, 0, 0), (-0.42, 0, 0.32), 0.16)
    bar(bm, (0, 0, 0), (0.42, 0, 0.32), 0.16)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    return bm


def plus_mesh():
    bm = bmesh.new()
    bar(bm, (-0.3, 0, 0), (0.3, 0, 0), 0.2)
    bar(bm, (0, 0, -0.3), (0, 0, 0.3), 0.2)
    return bm


# ======================================================================= templates
M = {
    "gold": mat_rim("GoldGlow", GOLD, 4.0),
    "gold_spike": mat_strip("GoldSpike", GOLD, 3.2, fade_u=True),
    "gold_line": mat_strip("GoldLine", GOLD, 2.4, fade_u=True),
    "gold_crack": mat_strip("GoldCrack", GOLD, 3.6, fade_u=True),
    "ember": mat_rim("Ember", EMBER, 4.5),
    "ember_spike": mat_strip("EmberSpike", FIRE, 3.2, fade_u=True),
    "flame": mat_flame("HellFlame", HELLFLAME),
    "impact": emissive("ImpactFlash", (1.0, 0.97, 0.88), 6.0),
    "glint": emissive("Glint", (1.0, 0.98, 0.9), 5.0),
    "ghost": mat_ghost("Afterimage", GOLD, 1.1),
    "oil": mat_oil("Oil"),
    "potion": mat_toon_vc("PotionToon"),
}
T = {}
for i in range(3):
    T[f"flame{i}"] = mesh_object(f"T_Flame{i}", flame_mesh(i + 1, curl=(0.25, 0.4, 0.15)[i]), M["flame"], smooth=True, outline=0.05)
bm = bmesh.new()
icosphere(bm, 1, 0.16)
T["ember"] = mesh_object("T_Ember", bm, M["ember"], smooth=True)
T["ember_spike"] = mesh_object("T_EmberSpike", spike_mesh(1.5, 0.36), M["ember_spike"])
T["gold_spike"] = mesh_object("T_GoldSpike", spike_mesh(1.6, 0.38), M["gold_spike"])
T["gold_line"] = mesh_object("T_GoldLine", spike_mesh(2.8, 0.2), M["gold_line"])
T["impact"] = mesh_object("T_Impact", star_mesh(8, 1.2, 0.38, 0.02), M["impact"])
T["glint"] = mesh_object("T_Glint", star_mesh(4, 0.6, 0.11, 0.01), M["glint"])
gold = mat_toon("GoldToon", GOLD_T)
T["coin"] = mesh_object("T_Coin", coin_mesh(), gold, smooth=False, outline=0.022)
T["horn"] = mesh_object("T_Horn", crystal_mesh(0.75, 0.15, sides=6, head=0.7, tail=0.05), gold, outline=0.03)
T["gold_shard"] = mesh_object("T_GoldShard", crystal_mesh(0.6, 0.17, sides=3, head=0.5, tail=0.35), gold, outline=0.035)
T["shard"] = mesh_object("T_Shard", crystal_mesh(0.42, 0.1, sides=3, head=0.5, tail=0.35), mat_toon("GlassToon", GLASS_T), outline=0.02)
T["gold_shell"] = mesh_object("T_GoldShell", capsule_bm(4.55, 0.84, origin_at_feet=True), gold, smooth=True, outline=0.07)
T["gold_aura"] = mesh_object("T_GoldAura", capsule_bm(5.1, 1.15, origin_at_feet=True), mat_rim("GoldAura", GOLD, 0.6), smooth=True)
T["blade"] = mesh_object("T_Blade", blade_mesh(2.8, math.radians(-88), math.radians(88), 1.5, 0.5), mat_blade("Blade", [(1, 1, 0.94), (1.0, 0.86, 0.35), (0.95, 0.22, 0.12), (0.45, 0.02, 0.06)]), smooth=True, outline=0.06)
T["ghost"] = mesh_object("T_Ghost", capsule_bm(4.4, 0.78), M["ghost"], smooth=True)
for i in range(3):
    T[f"gold_crack{i}"] = mesh_object(f"T_GoldCrack{i}", crack_mesh(i + 5, 1.6), M["gold_crack"])
for name, palette, seed in (("dust", DUST_T, 4), ("smoke", SMOKE_T, 7), ("smoke2", SMOKE_T, 11)):
    T[name] = mesh_object("T_" + name, cloud_mesh(seed), mat_toon("Toon_" + name, palette), smooth=True, outline=0.08)
for tag, palette in (("explo", EXPLO_T), ("fire", FIRE_T), ("gold", GOLD_T)):
    toon = mat_toon(f"Billow_{tag}", palette)
    for k in range(3):
        T[f"billow_{tag}{k}"] = mesh_object(f"T_Billow_{tag}{k}", billow_mesh(21 + k * 5 + len(tag)), toon, smooth=True, outline=0.07)
gas = mat_toon("GasToon", POISON_T)
for k in range(3):
    T[f"gas{k}"] = mesh_object(f"T_Gas{k}", cloud_mesh(30 + k, 0.75), gas, smooth=True, outline=0.08)
bm = bmesh.new()
icosphere(bm, 2, 0.16)
T["bubble"] = mesh_object("T_Bubble", bm, gas, smooth=True, outline=0.025)
for kind, liquid in (("red", (0.95, 0.12, 0.12)), ("green", (0.32, 0.95, 0.2)), ("blue", (0.2, 0.55, 1.0))):
    T[f"potion_{kind}"] = mesh_object(f"T_Potion_{kind}", potion_mesh(liquid), M["potion"], smooth=True, outline=0.035)
for kind, palette in (("red", EXPLO_T), ("green", POISON_T), ("blue", FROST_T)):
    T[f"drop_{kind}"] = mesh_object(f"T_Drop_{kind}", teardrop_mesh(0.13), mat_toon(f"Drop_{kind}", palette), smooth=True, outline=0.025)
T["goo"] = mesh_object("T_Goo", puddle_mesh(3, 1.0, 0.09), mat_toon("GooToon", FROST_T), smooth=True, outline=0.04)
T["drop_oil"] = mesh_object("T_Drop_oil", teardrop_mesh(0.14), M["oil"], smooth=True, outline=0.02)
T["oil_icon"] = mesh_object("T_OilIcon", teardrop_mesh(0.3, 2.0), M["oil"], smooth=True, outline=0.04)
bm = bmesh.new()
verts = icosphere(bm, 2, 0.4)
lumpy(verts, 0.06, 3.0, 5)
T["oil_glob"] = mesh_object("T_OilGlob", bm, M["oil"], smooth=True, outline=0.04)
for k in range(3):
    T[f"oil_puddle{k}"] = mesh_object(f"T_OilPuddle{k}", puddle_mesh(k + 1, 1.0, 0.08), M["oil"], smooth=True, outline=0.05)
T["chevron_blue"] = mesh_object("T_ChevronBlue", chevron_mesh(), mat_toon("ChevronBlue", FROST_T), outline=0.035)
T["chevron_oil"] = mesh_object("T_ChevronOil", chevron_mesh(), mat_toon("ChevronOil", ((0.04, 0.02, 0.06), (0.2, 0.1, 0.32), (0.5, 0.35, 0.75))), outline=0.035)
T["plus"] = mesh_object("T_Plus", plus_mesh(), mat_toon("HealToon", HEAL_T), outline=0.035)
for name, palette, strength in (("ring_gold", GOLD, 3.0), ("ring_fire", FIRE, 3.0), ("ring_soot", SOOT, 1.2),
                                ("ring_poison", POISON, 2.4), ("ring_frost", ICE, 2.4), ("ring_oil", OILGLOW, 2.4)):
    T[name] = mesh_object("T_" + name, torus_bm(1.0, 0.07), mat_rim(name, palette, strength), smooth=True)


# ======================================================================= shared pieces
def yaw_of(direction):
    return math.atan2(direction.y, direction.x) - math.pi / 2


def cone_dir(direction, degrees, lift=(0.0, 0.25)):
    a = math.atan2(direction.y, direction.x) + math.radians(random.uniform(-degrees, degrees))
    return Vector((math.cos(a), math.sin(a), random.uniform(*lift))).normalized()


def flying_piece(template, name, origin, velocity, f0, life, size, spin=None, gravity=0.0):
    """Flies out along velocity (pointing that way), slows and shrinks away; gravity drops it."""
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
    hide_outside(ob, f0, f0 + life)
    return ob


def lobbed(template, name, origin, velocity, f0, life, size, gravity=22.0):
    """Thrown and falling back under gravity (a true arc), pointing along its motion."""
    ob = inst(template, name)
    steps = 6
    key(ob, f0 - 1, scale=0.0)
    for i in range(steps + 1):
        t = i / steps * life / TIME
        p = origin + velocity * t + Vector((0, 0, -0.5 * gravity * t * t))
        p.z = max(p.z, 0.1)
        v = velocity + Vector((0, 0, -gravity * t))
        rot = v.normalized().to_track_quat("Y", "Z").to_euler() if v.length > 0.01 else (0, 0, 0)
        s = size if i < steps * 0.6 else size * (1 - (i - steps * 0.6) / (steps * 0.4))
        key(ob, f0 + round(i / steps * life), loc=p, rot=rot, scale=max(s, 0.0))
    ease(ob, "LINEAR")
    hide_outside(ob, f0, f0 + life)
    return ob


def poof(template, name, at, f0, life, size, drift=(0, 0, 0)):
    """A cartoon puff: pops in with an overshoot, holds, then shrinks away while drifting."""
    ob = inst(template, name)
    spin = random.uniform(0, math.tau)
    key(ob, f0 - 1, scale=0.0)
    key(ob, f0, loc=at, rot=(0, 0, spin), scale=size * 0.3)
    key(ob, f0 + 5, scale=size * 1.18)
    key(ob, f0 + 9, scale=size)
    key(ob, f0 + life, loc=Vector(at) + Vector(drift), rot=(0, 0, spin + random.uniform(-0.6, 0.6)), scale=0.0)
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f0, f0 + life)
    return ob


def impact_flash(name, at, f0, size):
    """The anime impact frame: a jagged white star that snaps open for a few frames, facing the
    camera."""
    ob = inst(T["impact"], name)
    ob.location = at
    ob.rotation_euler = (math.radians(42), 0, random.uniform(0, math.tau))
    key(ob, f0 - 1, scale=0.0)
    key(ob, f0, scale=size * 0.4)
    key(ob, f0 + 2, scale=size)
    key(ob, f0 + 6, scale=size * 1.1)
    key(ob, f0 + 8, scale=0.0)
    ease(ob, "LINEAR")
    hide_outside(ob, f0, f0 + 8)
    return ob


def ring_pulse(template, name, centre, f0, life, r0, r1, flat=True, rot=None):
    ob = inst(template, name)
    ob.location = centre
    if rot:
        ob.rotation_euler = rot
    z = 1 if not flat else 0.6
    key(ob, f0, scale=(r0, r0, z))
    key(ob, f0 + life, scale=(r1, r1, z * 0.3))
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f0, f0 + life)
    return ob


def burst(tag, centre, direction, f0, count, template, cone=180, speed=(14, 24), size=(1.0, 1.5), lift=(-0.1, 0.5), life=(10, 16)):
    """Streaks thrown out from centre (in a cone around direction) that slow and shrink away."""
    for i in range(count):
        d = cone_dir(direction, cone, lift)
        flying_piece(T[template], f"{tag}_{template}{i}", centre, d * random.uniform(*speed), f0, random.randint(*life), random.uniform(*size))


def debris(tag, centre, direction, f0, count, template, cone=180, speed=(6, 11), size=(0.6, 0.9), gravity=22.0, up=(4, 9), life=(22, 34)):
    """Pieces lobbed out from centre that fall back under gravity."""
    for i in range(count):
        v = cone_dir(direction, cone, (0, 0)) * random.uniform(*speed) + Vector((0, 0, random.uniform(*up)))
        lobbed(T[template], f"{tag}_{template}{i}", centre, v, f0, random.randint(*life), random.uniform(*size), gravity)


def trail(tag, template, start, end, f0, f1, every=1, drift_up=(0.4, 2.0), size=(0.5, 0.9), life=(18, 32), jitter=0.3):
    """Pieces shed along a flight from start to end, drifting back and up."""
    direction = (end - start).normalized()
    for fr in range(f0 + 1, f1, every):
        t = (fr - f0) / max(f1 - f0, 1)
        at = start.lerp(end, t) + Vector((random.uniform(-jitter, jitter), random.uniform(-jitter, jitter), random.uniform(-jitter, jitter)))
        drift = -direction * random.uniform(1, 3) + Vector((random.uniform(-1.2, 1.2), random.uniform(-1.2, 1.2), random.uniform(*drift_up)))
        flying_piece(T[template], f"{tag}_{template}{fr}", at, drift, fr, random.randint(*life), random.uniform(*size),
                     spin=(random.uniform(-5, 5), random.uniform(-5, 5), 0))


def light(name, color, parent=None, location=(0, 0, 0)):
    ob = link(bpy.data.objects.new(name, bpy.data.lights.new(name, "POINT")))
    ob.data.color = color
    ob.data.shadow_soft_size = 0.6
    if parent:
        ob.parent = parent
    ob.location = location
    return ob


def key_light(lt, pairs):
    for frame, energy in pairs:
        lt.data.energy = energy
        lt.data.keyframe_insert("energy", frame=frame)
    ease(lt.data, "QUAD", "EASE_OUT")


def capsule(name, location, base, rim, height=4.4, radius=0.75):
    """A stand-in character: lit body with a coloured rim and an ink outline."""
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
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*base, 1)
    b.inputs["Roughness"].default_value = 0.55
    lw = m.node_tree.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.25
    m.node_tree.links.new(lw.outputs["Fresnel"], b.inputs["Emission Strength"])
    b.inputs["Emission Color"].default_value = (*rim, 1)
    me.materials.append(m)
    me.materials.append(mat_ink())
    ob = link(bpy.data.objects.new(name, me))
    sol = ob.modifiers.new("Outline", "SOLIDIFY")
    sol.thickness, sol.offset, sol.use_flip_normals, sol.use_rim, sol.material_offset = 0.05, 1.0, True, False, 1
    ob.location = Vector(location) + Vector((0, 0, radius))
    return ob, m


def flash_dummy(material, f0):
    lw = material.node_tree.nodes["Layer Weight"].inputs["Blend"]
    for f, v in ((f0 - 1, 0.25), (f0, 1.0), (f0 + 3, 1.0), (f0 + 20, 0.25)):
        lw.default_value = v
        lw.keyframe_insert("default_value", frame=f)


def label(text, location):
    cu = bpy.data.curves.new("Label_" + text, "FONT")
    cu.body = text
    cu.size = 1.3
    cu.align_x = "CENTER"
    cu.materials.append(emissive("LabelMat_" + text, (1.0, 0.88, 0.75), 0.7))
    ob = link(bpy.data.objects.new("Label_" + text, cu))
    ob.location = location
    return ob


def cast_gather(tag, hand, f0, f1, template, count=12, radius=2.4):
    for i in range(count):
        offset = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.5, 0.8))).normalized() * random.uniform(radius * 0.7, radius)
        start = f0 + random.randint(0, max(1, (f1 - f0) - 6))
        life = max(5, f1 - start - random.randint(0, 3))
        flying_piece(T[template], f"{tag}_Gather{i}", hand + offset, -offset / (life / TIME), start, life, random.uniform(0.6, 1.0))


def lane(tag, origin, direction, length, width, palette, f0, f1):
    """The floor lane a telegraphed cast shows, filling over the cast."""
    m = mat_strip(tag + "_LaneMat", palette, 0.9)
    nt = m.node_tree
    sep = nt.nodes["UVSplit"]
    fill = nt.nodes.new("ShaderNodeValue")
    fill.name = "Fill"
    filled = math_node(nt, "LESS_THAN", sep.outputs["X"], fill.outputs[0])
    level = math_node(nt, "ADD", 0.2, math_node(nt, "MULTIPLY", filled, 0.8))
    em = next(n for n in nt.nodes if n.type == "EMISSION")
    strength_link = em.inputs["Strength"].links[0]
    prior = strength_link.from_socket
    nt.links.remove(strength_link)
    nt.links.new(math_node(nt, "MULTIPLY", prior, level), em.inputs["Strength"])
    ob = link(bpy.data.objects.new(tag + "_Lane", bpy.data.meshes.new(tag + "_LaneMesh")))
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    pts = ((-width / 2, 0), (width / 2, 0), (width / 2, length), (-width / 2, length))
    f = bm.faces.new([bm.verts.new((x, y, 0)) for x, y in pts])
    for loop, (x, y) in zip(f.loops, pts):
        loop[uvl].uv = (y / length, x / width + 0.5)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.materials.append(m)
    ob.visible_shadow = False
    ob.location = Vector((origin.x, origin.y, 0.03)) + direction * 1.0
    ob.rotation_euler = (0, 0, yaw_of(direction))
    key_value(m, "Fill", ((f0, 0.0), (f1, 1.02)))
    key_value(m, "Fade", ((f0, 0.0), (f0 + 3, 1.0), (f1, 1.0), (f1 + 8, 0.0)), "QUAD")
    hide_outside(ob, f0, f1 + 8)


# ======================================================================= Korrin's shared pieces
def pop_light(name, at, f, energy, life=12, color=(1.0, 0.55, 0.2)):
    lt = light(name, color, location=at)
    key_light(lt, ((f - 1, 0), (f, energy), (f + life, 0)))
    return lt


def swoosh(tag, centre, rot, radius, a0, a1, width, f0, f1, palette=FIRE, strength=3.0, tail=0.6):
    """An anime smear: a crescent that wipes on behind a moving head from a0 to a1, then trails off."""
    ob = link(bpy.data.objects.new(tag, bpy.data.meshes.new(tag + "Mesh")))
    crescent_mesh(radius, math.radians(a0), math.radians(a1), width).to_mesh(ob.data)
    m = mat_arc(tag + "Mat", palette, strength, tail=tail)
    ob.data.materials.append(m)
    ob.visible_shadow = False
    ob.location = centre
    ob.rotation_euler = rot
    key_value(m, "Head", ((f0, 0.0), (f1, 1.0), (f1 + 6, 1.0 + tail)))
    hide_outside(ob, f0, f1 + 6)
    return ob


def double_swoosh(tag, centre, rot, radius, a0, a1, width, f0, f1):
    """A fire smear with a hotter, thinner one just inside it, a frame behind."""
    swoosh(tag + "_Swoosh", centre, rot, radius, a0, a1, width, f0, f1)
    swoosh(tag + "_SwooshCore", centre, rot, radius * 0.86, a0, a1, width * 0.5, f0 + 1, f1 + 1, EMBER, 3.6, tail=0.45)


def flame_pop(name, at, f0, life, height, yaw=0.0, variant=None):
    """A flame tongue that shoots up out of the floor with an overshoot and gutters away."""
    ob = inst(T[f"flame{variant if variant is not None else random.randrange(3)}"], name)
    ob.location = at
    ob.rotation_euler = (0, 0, yaw)
    key(ob, f0 - 1, scale=0.0)
    key(ob, f0, scale=(height * 0.5, height * 0.5, height * 0.2))
    key(ob, f0 + 4, scale=(height * 0.9, height * 0.9, height * 1.25))
    key(ob, f0 + 8, scale=height)
    key(ob, f0 + life, scale=(height * 0.2, height * 0.2, 0.0))
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f0, f0 + life)
    return ob


# ======================================================================= Mammon's shared pieces
def billow(tag, template, start, end, f, rise, life, size, drift=(0, 0, 0)):
    """An explosion billow: hurled from start to end, swelling fast with an overshoot, hanging, then
    drifting on and shrinking away."""
    ob = inst(template, tag)
    spin = random.uniform(0, math.tau)
    key(ob, f - 1, scale=0.0)
    key(ob, f, loc=start, rot=(0, 0, spin), scale=size * 0.25)
    key(ob, f + rise, loc=end, scale=size * 1.15)
    key(ob, f + rise + 5, scale=size)
    key(ob, f + round(life * 0.7), scale=size * 0.85)
    key(ob, f + life, loc=Vector(end) + Vector(drift), rot=(random.uniform(-0.4, 0.4), random.uniform(-0.4, 0.4), spin + random.uniform(-1, 1)), scale=0.0)
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f, f + life)
    return ob


def arc_flight(ob, start, end, f0, life, spin=(0, 0, 0), gravity=22.0, steps=8, size=1.0):
    """Keys `ob` thrown from start to land on end after `life` frames (a true arc), tumbling."""
    t_total = life / TIME
    v = (end - start) / t_total + Vector((0, 0, 0.5 * gravity * t_total))
    key(ob, f0 - 1, scale=0.0)
    for i in range(steps + 1):
        t = i / steps * t_total
        p = start + v * t + Vector((0, 0, -0.5 * gravity * t * t))
        key(ob, f0 + round(i / steps * life), loc=p, rot=(spin[0] * t, spin[1] * t, spin[2] * t), scale=size)
    ease(ob, "LINEAR")
    hide_outside(ob, f0, f0 + life)
    return ob


def coins(tag, at, direction, f, count, cone=180, speed=(3, 7), up=(6, 10), size=(1.5, 1.9)):
    """Gold coins flung up off a hit, tumbling down again: Mammon's signature."""
    debris(tag, at, direction, f, count, "coin", cone=cone, speed=speed, size=size, up=up, life=(26, 36))


def glint(name, at, f, size=0.6, life=8):
    """A four-point sparkle that winks on and off, facing the camera."""
    ob = inst(T["glint"], name)
    ob.location = at
    ob.rotation_euler = (math.radians(42), 0, random.uniform(-0.3, 0.3))
    key(ob, f - 1, scale=0.0)
    key(ob, f + life // 2, scale=size)
    key(ob, f + life, scale=0.0)
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f, f + life)
    return ob


def linger(template, name, at, f0, life, size, drift=(0, 0, 0)):
    """A cloud that puffs out, hangs at full size drifting slowly, and shrinks away at the end."""
    ob = inst(template, name)
    spin = random.uniform(0, math.tau)
    key(ob, f0 - 1, scale=0.0)
    key(ob, f0, loc=at, rot=(0, 0, spin), scale=size * 0.3)
    key(ob, f0 + 6, scale=size * 1.15)
    key(ob, f0 + 11, scale=size)
    key(ob, f0 + round(life * 0.75), loc=Vector(at) + Vector(drift) * 0.75, rot=(0, 0, spin + 0.5), scale=size * 1.05)
    key(ob, f0 + life, loc=Vector(at) + Vector(drift), scale=0.0)
    ease(ob, "SINE", "EASE_IN_OUT")
    hide_outside(ob, f0, f0 + life)
    return ob


def slash(tag, centre, f, sign):
    """The solid blade of a cleave: it snaps in already swinging, sweeps through, and thins away."""
    ob = inst(T["blade"], tag)
    ob.location = centre
    tilt = math.radians(10 * sign)
    yaw0, yaw1 = math.radians(-45 * sign), math.radians(18 * sign)
    key(ob, f - 4, rot=(tilt, 0, yaw0), scale=(0.75, 0.75, 0.7))
    key(ob, f, rot=(tilt, 0, yaw1 * 0.5), scale=1.0)
    key(ob, f + 3, rot=(tilt, 0, yaw1), scale=(1.08, 1.08, 0.6))
    key(ob, f + 6, rot=(tilt, 0, yaw1 * 1.15), scale=(1.12, 1.12, 0.15))
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f - 4, f + 6)
    return ob


def ring_mark(tag, template, ground, f0, f1, r=1.4, spin=1.5):
    """A status ring turning slowly round the feet."""
    ring = inst(T[template], tag + "_MarkRing")
    ring.location = ground + Vector((0, 0, 0.06))
    key(ring, f0 - 1, rot=(0, 0, 0), scale=(0, 0, 0.6))
    key(ring, f0 + 8, scale=(r, r, 0.6))
    key(ring, f1 - 6, rot=(0, 0, (f1 - f0) / TIME * spin), scale=(r, r, 0.6))
    key(ring, f1, scale=(0, 0, 0.6))
    ease(ring, "QUAD", "EASE_OUT")
    hide_outside(ring, f0, f1)
    return ring


def slow_mark(tag, ground, f0, f1, chevron="chevron_blue", ring="ring_frost"):
    """Slow: chevrons sinking over the head, one after another, and a ring at the feet."""
    period = 30
    top = ground + Vector((0, 0, 6.1))
    for k in range(2):
        for n, start in enumerate(range(f0 + k * 15, f1 - period + 1, period)):
            ch = inst(T[chevron], f"{tag}_Chevron{k}_{n}")
            ch.rotation_euler = (math.radians(-35), 0, 0)
            key(ch, start - 1, scale=0.0)
            key(ch, start, loc=top, scale=0.3)
            key(ch, start + 6, scale=1.0)
            key(ch, start + period - 6, loc=top - Vector((0, 0, 0.9)), scale=1.0)
            key(ch, start + period, loc=top - Vector((0, 0, 1.1)), scale=0.0)
            ease(ch, "SINE", "EASE_IN_OUT")
            hide_outside(ch, start, start + period)
    ring_mark(tag, ring, ground, f0, f1)


def toxin_mark(tag, ground, f0, f1):
    """Toxin: green bubbles circling the head, more bubbling up off the body, a green ring at the feet."""
    spin = empty(tag + "_Toxin")
    spin.location = ground + Vector((0, 0, 5.3))
    key(spin, f0, rot=(0, 0, 0), scale=0.0)
    key(spin, f0 + 6, scale=1.2)
    key(spin, f0 + 9, scale=1.0)
    key(spin, f1 - 5, rot=(0, 0, (f1 - f0) / TIME * 1.4 * math.tau), scale=1.0)
    key(spin, f1, scale=0.0)
    ease(spin, "LINEAR", paths=["rotation"])
    ease(spin, "QUAD", "EASE_OUT", paths=["scale"])
    for i in range(3):
        a = i / 3 * math.tau
        b = inst(T["bubble"], f"{tag}_Orbit{i}")
        b.parent = spin
        b.location = (math.cos(a) * 0.85, math.sin(a) * 0.85, 0.2 * math.sin(a * 2))
        b.scale = (1.5 - i * 0.25,) * 3
        hide_outside(b, f0, f1)
    for fr in range(f0 + 3, f1 - 10, 7):
        a = random.uniform(0, math.tau)
        at = ground + Vector((math.cos(a) * 0.8, math.sin(a) * 0.8, random.uniform(0.8, 3.8)))
        flying_piece(T["bubble"], f"{tag}_Rise{fr}", at, Vector((random.uniform(-0.4, 0.4), random.uniform(-0.4, 0.4), 2.2)), fr, 22, random.uniform(0.6, 1.1))
    ring_mark(tag, "ring_poison", ground, f0, f1)


def oiled_mark(tag, ground, f0, f1, ignited=False):
    """Oiled: a black drop bobbing over the head, oil dripping off the body, dark chevrons (slowed).
    Ignited, the drop bursts in a flash at f1."""
    icon = inst(T["oil_icon"], tag + "_Icon")
    icon.rotation_euler = (math.radians(-90), 0, 0)  # round end down, point up
    top = ground + Vector((0, 0, 5.5))
    key(icon, f0 - 1, scale=0.0)
    key(icon, f0, loc=top, scale=0.3)
    key(icon, f0 + 6, scale=1.15)
    key(icon, f0 + 9, scale=1.0)
    for i, f in enumerate(range(f0 + 15, f1 - 4, 15)):
        key(icon, f, loc=top + Vector((0, 0, 0.15 if i % 2 else -0.1)))
    key(icon, f1, loc=top, scale=1.4 if ignited else 0.0)
    if ignited:
        key(icon, f1 + 3, scale=0.0)
    ease(icon, "SINE", "EASE_IN_OUT")
    hide_outside(icon, f0, f1 + 3)
    for fr in range(f0 + 2, f1 - 8, 6):
        a = random.uniform(0, math.tau)
        at = ground + Vector((math.cos(a) * 0.7, math.sin(a) * 0.7, random.uniform(1.0, 4.0)))
        flying_piece(T["drop_oil"], f"{tag}_Drip{fr}", at, Vector((0, 0, -6.0)), fr, 16, random.uniform(1.1, 1.6))
    # the coat: glossy black globs stuck over the body
    for k in range(5):
        a = -math.pi / 2 + (k - 2) * 0.55
        g = inst(T["oil_glob"], f"{tag}_Coat{k}")
        g.location = ground + Vector((math.cos(a) * 0.68, math.sin(a) * 0.68, 0.7 + (k % 3) * 1.25))
        g.rotation_euler = (0, 0, a)
        key(g, f0 - 1, scale=0.0)
        key(g, f0 + 3, scale=(0.75, 0.45, 0.95))
        key(g, f0 + 6, scale=(0.6, 0.35, 0.8))
        key(g, f1, scale=(0.6, 0.35, 0.8))
        key(g, f1 + 2, scale=0.0)
        ease(g, "QUAD", "EASE_OUT")
        hide_outside(g, f0, f1 + 2)
    slow_mark(tag + "S", ground, f0, f1, chevron="chevron_oil", ring="ring_oil")


def burning(tag, ground, f0, f1):
    """Burning: flames clinging round the body, flickering, embers rising; a tick every second."""
    for k in range(4):
        a = k / 4 * math.tau + 0.4
        at = ground + Vector((math.cos(a) * 0.62, math.sin(a) * 0.62, 0.3 + (k % 2) * 1.5))
        fl = inst(T[f"flame{k % 3}"], f"{tag}_Flame{k}")
        fl.location = at
        fl.rotation_euler = (0, 0, a + math.pi / 2)
        h = 2.1 if k % 2 == 0 else 1.6
        key(fl, f0 - 1, scale=0.0)
        key(fl, f0 + 4, scale=(h * 0.9, h * 0.9, h * 1.3))
        for i, f in enumerate(range(f0 + 9, f1 - 6, 5)):
            wob = 1 + 0.16 * math.sin(i * 2.3 + k)
            key(fl, f, scale=(h * (2 - wob) * 0.9, h * 0.9, h * wob))
        key(fl, f1, scale=(h * 0.2, h * 0.2, 0.0))
        ease(fl, "QUAD", "EASE_OUT")
        hide_outside(fl, f0, f1)
    for fr in range(f0 + 2, f1 - 10, 5):
        a = random.uniform(0, math.tau)
        at = ground + Vector((math.cos(a) * 0.7, math.sin(a) * 0.7, random.uniform(1.5, 4.5)))
        flying_piece(T["ember"], f"{tag}_Rise{fr}", at, Vector((0, 0, 3.2)), fr, 22, random.uniform(0.6, 1.0))
    for n, f in enumerate(range(f0 + 60, f1 - 5, 60)):  # 2 damage a second
        chest = ground + Vector((0, 0, 2.6))
        impact_flash(f"{tag}_Tick{n}", chest + Vector((0, -0.4, 0)), f, 0.55)
        burst(f"{tag}T{n}", chest, FORWARD, f, 6, "ember_spike", speed=(8, 13), size=(0.6, 0.9), lift=(-0.2, 0.8))
        pop_light(f"{tag}_TickLight{n}", chest, f, 300)


def explosion(tag, at, f, radius, palette="explo", count=9, energy=1500, color=(1.0, 0.5, 0.2)):
    """An anime explosion: impact frame, a hot core billow mushrooming up, billows hurled out in a
    ring, a fire shockwave, embers, smoke left hanging."""
    impact_flash(tag + "_Impact", at + Vector((0, 0, 0.9)), f, radius * 0.55)
    billow(f"{tag}_Core", T[f"billow_{palette}0"], at + Vector((0, 0, 0.5)), at + Vector((0, 0, 1.4 + radius * 0.25)), f, 5, 24, radius * 0.5, (0, 0, 1.2))
    for i in range(count):
        a = i / count * math.tau + random.uniform(-0.25, 0.25)
        out = Vector((math.cos(a), math.sin(a), 0))
        end = at + out * radius * random.uniform(0.5, 0.85) + Vector((0, 0, random.uniform(0.5, 1.6)))
        billow(f"{tag}_Billow{i}", T[f"billow_{palette}{i % 3}"], at + Vector((0, 0, 0.6)), end, f + random.randint(0, 2), random.randint(5, 8),
               random.randint(24, 34), radius * random.uniform(0.3, 0.42), out * 0.8 + Vector((0, 0, 0.9)))
    ring_pulse(T["ring_fire"], tag + "_Wave", at + Vector((0, 0, 0.1)), f, 16, 0.4, radius * 1.3)
    burst(tag, at + Vector((0, 0, 0.8)), FORWARD, f, 12, "ember_spike", cone=180, speed=(12, 20), lift=(0.1, 0.9))
    for i in range(5):
        a = i / 5 * math.tau + 0.3
        out = Vector((math.cos(a), math.sin(a), 0))
        poof(T["smoke" if i % 2 else "smoke2"], f"{tag}_Smoke{i}", at + out * radius * 0.6 + Vector((0, 0, 0.8)), f + 10 + i % 3, 34,
             random.uniform(0.8, 1.1) * radius / 2.5, out * 1.0 + Vector((0, 0, 1.3)))
    pop_light(tag + "_Light", at + Vector((0, 0, 1.0)), f, energy, 18, color)


def knock(d, dm, f, away, distance=0.6, lift=0.5):
    """The dummy reacts to a hit: a flash, knocked back and up a little, settling."""
    flash_dummy(dm, f)
    rest = Vector(d.location)
    key(d, f - 1, loc=rest, rot=(0, 0, 0))
    key(d, f + 6, loc=rest + away * distance + Vector((0, 0, lift)), rot=(-away.y * 0.3, away.x * 0.3, 0))
    key(d, f + 16, loc=rest + away * distance * 0.6, rot=(0, 0, 0))
    key(d, f + 40, loc=rest)
    ease(d, "QUAD", "EASE_OUT")


# ======================================================================= the floor, lights, stations
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=200)
floor_me = bpy.data.meshes.new("Floor")
bm.to_mesh(floor_me)
bm.free()
floor = link(bpy.data.objects.new("Floor", floor_me))
fm = bpy.data.materials.new("FloorMat")
fm.use_nodes = True
nt = fm.node_tree
bsdf = nt.nodes["Principled BSDF"]
vor = nt.nodes.new("ShaderNodeTexVoronoi")
vor.inputs["Scale"].default_value = 0.3
mix = nt.nodes.new("ShaderNodeMix")
mix.data_type = "RGBA"
mix.inputs["A"].default_value = (0.075, 0.065, 0.07, 1)
mix.inputs["B"].default_value = (0.11, 0.095, 0.1, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.6
floor_me.materials.append(fm)
sun = link(bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN")))
sun.data.energy = 3.0
sun.data.color = (1.0, 0.95, 0.9)
sun.rotation_euler = (math.radians(45), 0, math.radians(35))

STATIONS = {
    "Cleave": Vector((-26, 11, 0)),
    "Potion Throw": Vector((0, 11, 0)),
    "Dash": Vector((26, 11, 0)),
    "Golden Form": Vector((-26, -12, 0)),
    "Oil Slick": Vector((0, -12, 0)),
    "Flame Burst": Vector((26, -12, 0)),
}
KEYS = {"Cleave": "LMB", "Potion Throw": "RMB", "Dash": "SPACE", "Golden Form": "Q", "Oil Slick": "E", "Flame Burst": "R"}
for name, at in STATIONS.items():
    label(f"{KEYS[name]}  {name}", at + Vector((0, 8.5, 0.05)))

MAMMON_BASE, MAMMON_RIM = (0.24, 0.03, 0.05), (1.0, 0.68, 0.18)
DUMMY_BASE, DUMMY_RIM = (0.08, 0.12, 0.25), (0.4, 0.65, 1.0)
HIP_Z = 2.2
FORWARD = Vector((1, 0, 0))


def mammon(name, at):
    """The stand-in: a crimson-black capsule with a gold rim and two gold horns."""
    ob, mat = capsule(name, at, MAMMON_BASE, MAMMON_RIM)
    mat.node_tree.nodes["Principled BSDF"].inputs["Emission Color"].default_value = (*(c * 0.55 for c in MAMMON_RIM), 1)
    for side in (-1, 1):
        horn = inst(T["horn"], f"{name}_Horn{side}")
        horn.parent = ob
        horn.location = (side * 0.42, 0, 3.05)
        horn.rotation_euler = Vector((side * 0.6, 0, 1)).normalized().to_track_quat("Y", "Z").to_euler()
    return ob


def dummy(name, at):
    return capsule(name, at, DUMMY_BASE, DUMMY_RIM)


def hold(ob, frame):
    key(ob, frame, loc=Vector(ob.location), rot=Vector(ob.rotation_euler), scale=Vector(ob.scale))


# ======================================================================= 1. Cleave (LMB)
def cleave_station(base):
    """A short dash forward (0.12 s) into a horizontal cleave: a crimson smear with a gold core, an
    impact frame, gold sparks and coins flung off the hit. One attack, every 0.5 s."""
    m = mammon("Mammon_Cleave", base + Vector((-4.4, 0, 0)))
    d, dm = dummy("Dummy_Cleave", base + Vector((2.6, 0, 0)))
    rest = Vector(m.location)
    hold(m, 1)
    hold(d, 1)
    for i, f in enumerate((30, 60, 90, 120)):  # 0.5 s apart
        f_go = f - 7
        reach = rest + FORWARD * 3.0
        key(m, f_go, loc=rest, scale=1.0)
        key(m, f_go + 2, scale=(1.18, 0.9, 0.88))
        key(m, f, loc=reach, scale=(0.9, 1.08, 1.06))
        key(m, f + 4, loc=reach + FORWARD * 0.25, scale=1.0)
        key(m, f + 22, loc=rest)
        ease(m, "QUAD", "EASE_OUT")
        feet = Vector((rest.x, rest.y, 0.3))
        poof(T["dust"], f"CL_Dust{i}", feet - FORWARD * 0.5, f_go, 16, 0.55, (-1.4, 0, 0.5))
        for k in range(3):
            off = Vector((0, random.uniform(-0.9, 0.9), random.uniform(0.8, 3.4)))
            flying_piece(T["gold_line"], f"CL_Line{i}_{k}", feet + off + FORWARD * 1.2, FORWARD * 22, f_go + k, 7, 0.8)
        centre = Vector((reach.x, reach.y, HIP_Z))
        a0, a1 = (-95, 80) if i % 2 == 0 else (95, -80)  # alternating swings
        tilt = math.radians(8 if i % 2 == 0 else -8)
        slash(f"CL_Blade{i}", centre, f, 1 if i % 2 == 0 else -1)
        swoosh(f"CL_Smear{i}", centre - Vector((0, 0, 0.1)), (tilt, 0, 0), 3.0, a0, a1, 2.0, f - 3, f + 2, palette=CRIMSON, strength=2.2, tail=0.8)
        contact = Vector((d.location.x - 0.9, d.location.y, HIP_Z))
        impact_flash(f"CL_Impact{i}", contact, f, 1.25)
        burst(f"CL{i}", contact, FORWARD, f, 9, "gold_spike", cone=55, speed=(12, 20))
        burst(f"CL{i}e", contact, FORWARD, f, 4, "ember", cone=90, speed=(5, 10), size=(0.7, 1.0), life=(14, 22))
        coins(f"CL{i}c", contact, FORWARD, f, 4, cone=70, speed=(3, 6))
        pop_light(f"CL_Light{i}", contact, f, 550, color=GOLD_LIGHT)
        knock(d, dm, f, FORWARD, 0.35, 0.1)


# ======================================================================= 2. Potion Throw (RMB)
ORDER = ("red", "green", "blue")
LIQUID_LIGHT = {"red": (1.0, 0.35, 0.25), "green": (0.5, 1.0, 0.35), "blue": (0.4, 0.7, 1.0)}


def potion_selector(tag, head, f0, final, step=8):
    """The pick above his head: red, green and blue flasks in a row, the lit one swelling up with a gold
    ring behind it, the pick hopping along every `step` frames until it lands on `final`. Returns the
    throw frame and where the chosen flask sits."""
    slots = {kind: head + Vector(((i - 1) * 1.25, 0, 0.25 if i == 1 else 0.0)) for i, kind in enumerate(ORDER)}
    steps = next(s for s in range(4, 9) if ORDER[s % 3] == final)
    f_throw = f0 + 4 + steps * step
    flasks = {}
    for kind in ORDER:
        p = inst(T[f"potion_{kind}"], f"{tag}_Pick_{kind}")
        p.location = slots[kind]
        key(p, f0 - 1, scale=0.0)
        key(p, f0 + 3, scale=1.0)
        flasks[kind] = p
    ring = inst(T["ring_gold"], f"{tag}_PickRing")
    ring.rotation_euler = (math.radians(70), 0, 0)
    for s in range(steps + 1):
        fs = f0 + 4 + s * step
        lit = ORDER[s % 3]
        for kind, p in flasks.items():
            on = kind == lit
            size = 1.7 if on else 1.0
            key(p, fs, loc=slots[kind] + Vector((0, 0, 0.3 if on else 0.0)), scale=size * (1.2 if on else 1.0))
            key(p, fs + 3, scale=size)
        key(ring, fs, loc=slots[lit] + Vector((0, 0.3, 0.85)), scale=0.95)
        key(ring, fs + 3, scale=0.8)
        glint(f"{tag}_Tick{s}", slots[lit] + Vector((0.35, -0.3, 1.0)), fs, 0.45, 6)
    for kind, p in flasks.items():
        key(p, f_throw, scale=1.7 if kind == final else 1.0)
        key(p, f_throw + 1, scale=0.0 if kind == final else 1.0)
        key(p, f_throw + 5, scale=0.0)
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f0, f_throw + 5)
    key(ring, f_throw + 2, scale=0.0)
    ease(ring, "CONSTANT", paths=["location"])
    hide_outside(ring, f0 + 4, f_throw + 2)
    return f_throw, slots[final] + Vector((0, 0, 0.3))


def shatter(tag, at, f, kind):
    """The flask breaking: glass shards, a splash of its liquid, a flash in its colour."""
    debris(tag + "G", at, FORWARD, f, 9, "shard", cone=180, speed=(4, 8), size=(1.4, 1.9), up=(5, 8), life=(18, 26))
    debris(tag + "L", at, FORWARD, f, 9, f"drop_{kind}", cone=180, speed=(3, 7), size=(0.8, 1.3), up=(5, 9), life=(18, 28))
    glint(tag + "_Glint", at + Vector((0, -0.3, 0.6)), f, 1.0, 7)


def potion_station(base):
    """Cast: the pick cycles over his head; let go and the lit flask is lobbed. Red explodes, green
    breaks into a lingering cloud of poison gas (Toxin), blue splashes sticky goo (a 20% Slow)."""
    m = mammon("Mammon_Potion", base + Vector((-5.6, 0, 0)))
    rest = Vector(m.location)
    hold(m, 1)
    head = base + Vector((-5.6, 0, 5.2))
    targets = {"red": base + Vector((1.6, 4.6, 0)), "green": base + Vector((5.6, 0.6, 0)), "blue": base + Vector((1.6, -4.4, 0))}
    dummies = {kind: dummy(f"Dummy_Potion_{kind}", at) for kind, at in targets.items()}
    for d, dm in dummies.values():
        hold(d, 1)
    for n, (kind, f_cast) in enumerate((("red", 20), ("green", 135), ("blue", 250))):
        tag = f"PT{n}"
        f_throw, start = potion_selector(tag, head, f_cast, kind)
        # the throw: he winds back and slings it
        key(m, f_throw - 6, loc=rest, rot=(0, 0, 0))
        key(m, f_throw - 2, loc=rest - FORWARD * 0.3, rot=(0, math.radians(-12), 0))
        key(m, f_throw + 3, loc=rest + FORWARD * 0.4, rot=(0, math.radians(14), 0))
        key(m, f_throw + 16, loc=rest, rot=(0, 0, 0))
        ease(m, "QUAD", "EASE_OUT")
        ground = targets[kind]
        land = ground + Vector((-0.6, 0, 0.4))
        life = 27  # 0.45 s in the air
        flask = inst(T[f"potion_{kind}"], f"{tag}_Thrown")
        arc_flight(flask, start, land, f_throw, life, spin=(9, 3, 4), size=1.5)
        for fr in range(f_throw + 2, f_throw + life, 3):  # a few drops shed in flight
            t = (fr - f_throw) / life
            at = start.lerp(land, t) + Vector((0, 0, 4 * 2.3 * t * (1 - t)))
            flying_piece(T[f"drop_{kind}"], f"{tag}_Shed{fr}", at, Vector((0, 0, -3)), fr, 10, 0.7)
        f = f_throw + life
        shatter(tag, land, f, kind)
        d, dm = dummies[kind]
        away = Vector((ground.x - land.x, ground.y - land.y, 0)).normalized()
        until = min(f + 150, LOOP - 4)
        if kind == "red":
            explosion(tag + "X", land - Vector((0, 0, 0.4)), f, 2.6)
            knock(d, dm, f + 1, away, 0.9, 0.7)
        elif kind == "green":
            for i in range(12):
                a = i / 12 * math.tau + random.uniform(-0.3, 0.3)
                r = random.uniform(0.4, 2.3)
                at = land + Vector((math.cos(a) * r, math.sin(a) * r, random.uniform(0.0, 1.2)))
                life_g = random.randint(80, 110)
                linger(T[f"gas{i % 3}"], f"{tag}_Gas{i}", at, f + i % 4, life_g, random.uniform(0.9, 1.4),
                     (math.cos(a) * 0.9, math.sin(a) * 0.9, random.uniform(0.6, 1.4)))
            for fr in range(f + 4, f + 90, 4):
                a = random.uniform(0, math.tau)
                at = land + Vector((math.cos(a) * random.uniform(0, 2.0), math.sin(a) * random.uniform(0, 2.0), 0.3))
                flying_piece(T["bubble"], f"{tag}_Bub{fr}", at, Vector((0, 0, random.uniform(1.6, 2.6))), fr, 20, random.uniform(0.7, 1.2))
            ring_pulse(T["ring_poison"], tag + "_Wave", land + Vector((0, 0, 0.1)), f, 14, 0.3, 3.0)
            pop_light(tag + "_Light", land, f, 700, 20, LIQUID_LIGHT[kind])
            flash_dummy(dm, f + 2)
            toxin_mark(tag + "T", ground, f + 4, until)
        else:
            goo = inst(T["goo"], f"{tag}_Goo")
            goo.location = land - Vector((0, 0, 0.36))
            key(goo, f - 1, scale=0.0)
            key(goo, f, scale=(0.3, 0.3, 1))
            key(goo, f + 4, scale=(2.3, 2.3, 1.2))
            key(goo, f + 9, scale=(2.0, 2.0, 1))
            key(goo, min(f + 110, LOOP - 2), scale=(1.8, 1.8, 0.6))
            key(goo, min(f + 125, LOOP), scale=0.0)
            ease(goo, "QUAD", "EASE_OUT")
            hide_outside(goo, f, min(f + 125, LOOP))
            for i in range(4):
                a = i / 4 * math.tau + 0.5
                small = inst(T["goo"], f"{tag}_GooBit{i}")
                small.location = land + Vector((math.cos(a) * 2.3, math.sin(a) * 2.3, -0.36))
                key(small, f + 3, scale=0.0)
                key(small, f + 8, scale=(0.5, 0.5, 1))
                key(small, min(f + 115, LOOP), scale=0.0)
                ease(small, "QUAD", "EASE_OUT")
                hide_outside(small, f + 3, min(f + 115, LOOP))
            ring_pulse(T["ring_frost"], tag + "_Wave", land + Vector((0, 0, 0.1)), f, 14, 0.3, 3.0)
            for k in range(4):
                glint(f"{tag}_Sparkle{k}", land + Vector((random.uniform(-1.5, 1.5), random.uniform(-1.5, 1.5), random.uniform(0.3, 1.5))), f + 2 + k * 3, 0.5)
            pop_light(tag + "_Light", land, f, 700, 20, LIQUID_LIGHT[kind])
            flash_dummy(dm, f + 2)
            slow_mark(tag + "S", ground, f + 4, until)


# ======================================================================= 3. Dash (SPACE)
def ghost_at(name, at, f, life=12):
    """A gold afterimage of him left on the spot, fading."""
    ob = inst(T["ghost"], name)
    ob.location = at
    mat = M["ghost"].copy()
    ob.material_slots[0].link = "OBJECT"
    ob.material_slots[0].material = mat
    key_value(mat, "Fade", ((f, 0.6), (f + life, 0.0)), "QUAD")
    hide_outside(ob, f, f + life)


def dash_station(base):
    """A short, fast dash (0.2 s) along the held movement keys, or toward the cursor: gold afterimages
    strung along the path, a gold streak on the floor, coins spilling out behind him, dust kicked up
    at both ends."""
    m = mammon("Mammon_Dash", base + Vector((-5.5, -2.5, 0)))
    a = Vector(m.location)
    path = [a, a + Vector((8.0, 0, 0)), a + Vector((3.2, 5.0, 0)), a]
    hold(m, 1)
    for n, (p, q, f0) in enumerate(zip(path, path[1:], (40, 140, 240))):
        f1 = f0 + 12
        d = (q - p).normalized()
        key(m, f0 - 1, loc=p, scale=1.0)
        key(m, f0 + 1, scale=(1.12, 1.12, 0.86))
        key(m, f1, loc=q, scale=(0.9, 0.9, 1.12))
        key(m, f1 + 6, scale=1.0)
        ease(m, "QUAD", "EASE_OUT")
        for k, fr in enumerate(range(f0 + 1, f1 + 1, 3)):
            ghost_at(f"DA{n}_Ghost{k}", p.lerp(q, (fr - f0) / (f1 - f0)), fr)
        ob = link(bpy.data.objects.new(f"DA{n}_Streak", bpy.data.meshes.new(f"DA{n}_StreakMesh")))
        pts = [Vector((p.x, p.y, 0.04)).lerp(Vector((q.x, q.y, 0.04)), i / 12) for i in range(13)]
        path_ribbon(pts, 0.55).to_mesh(ob.data)
        mat = mat_strip(f"DA{n}_StreakMat", GOLD, 1.2, fade_u=False)
        ob.data.materials.append(mat)
        ob.visible_shadow = False
        key_value(mat, "Fade", ((f0, 0.0), (f0 + 3, 1.0), (f1 + 4, 0.8), (f1 + 24, 0.0)), "QUAD")
        hide_outside(ob, f0, f1 + 24)
        for k in range(5):  # coins spilling out behind him
            t = (k + 0.5) / 5
            at = p.lerp(q, t) + Vector((0, 0, 1.5))
            v = -d * random.uniform(1, 3) + Vector((random.uniform(-1.5, 1.5), random.uniform(-1.5, 1.5), random.uniform(4, 7)))
            lobbed(T["coin"], f"DA{n}_Coin{k}", at, v, f0 + round(t * 12), random.randint(26, 34), random.uniform(0.9, 1.2))
        for k in range(4):
            off = Vector((-d.y, d.x, 0)) * random.uniform(-0.9, 0.9) + Vector((0, 0, random.uniform(0.6, 3.6)))
            flying_piece(T["gold_line"], f"DA{n}_Line{k}", Vector((p.x, p.y, 0)) + off, d * 30, f0 + k, 8, 0.9)
        foot_p, foot_q = Vector((p.x, p.y, 0.3)), Vector((q.x, q.y, 0.3))
        for k in range(3):
            side = Vector((-d.y, d.x, 0)) * (k - 1) * 0.6
            poof(T["dust"], f"DA{n}_Kick{k}", foot_p - d * 0.4 + side, f0 + k, 18, 0.5, -d * 1.5 + Vector((0, 0, 0.5)))
            poof(T["dust"], f"DA{n}_Skid{k}", foot_q + d * 0.6 + side, f1 + k, 20, 0.6, d * 1.6 + Vector((0, 0, 0.6)))
        impact_flash(f"DA{n}_Pop", Vector((p.x, p.y, HIP_Z)), f0, 0.8)


# ======================================================================= 4. Golden Form (Q)
def golden_station(base, f_cast=30):
    """He turns to solid gold (no damage taken, can't move) and heals 10 over 2 s: a gold shell rises
    up him from the feet, glints run over it, heal pluses float up, coins orbit him. Then the shell
    cracks with light and bursts: gold shards, coins, gold billows and a shockwave hitting nearby
    enemies."""
    m = mammon("Mammon_Golden", base)
    rest = Vector(m.location)
    hold(m, 1)
    f_on = f_cast + 9
    f_end = f_cast + 120  # 2 s
    shell = inst(T["gold_shell"], "GF_Shell")
    shell.location = base
    key(shell, f_cast - 1, scale=(1.05, 1.05, 0.0))
    key(shell, f_on, scale=(1.05, 1.05, 1.0))
    key(shell, f_on + 3, scale=(1.1, 1.1, 1.04))
    key(shell, f_on + 7, scale=1.0)
    for i, f in enumerate(range(f_end - 20, f_end, 4)):  # trembling as it gives way
        key(shell, f, rot=(0, 0, 0.03 * (1 if i % 2 else -1)), scale=1.0 + 0.012 * i)
    key(shell, f_end, scale=1.1)
    ease(shell, "QUAD", "EASE_OUT")
    hide_outside(shell, f_cast, f_end)
    aura = inst(T["gold_aura"], "GF_Aura")
    aura.location = base - Vector((0, 0, 0.2))
    key(aura, f_on - 1, scale=0.0)
    key(aura, f_on + 4, scale=1.08)
    for i, f in enumerate(range(f_on + 14, f_end, 14)):
        key(aura, f, scale=1.0 if i % 2 else 1.06)
    key(aura, f_end, scale=1.2)
    ease(aura, "SINE", "EASE_IN_OUT")
    hide_outside(aura, f_on, f_end)
    # the gilding: a ring sweeping up him, a flash and sparks when it closes over his head
    ring = inst(T["ring_gold"], "GF_Sweep")
    key(ring, f_cast, loc=base + Vector((0, 0, 0.1)), scale=(1.3, 1.3, 0.8))
    key(ring, f_on, loc=base + Vector((0, 0, 4.7)), scale=(0.6, 0.6, 0.8))
    ease(ring, "QUAD", "EASE_IN")
    hide_outside(ring, f_cast, f_on)
    impact_flash("GF_Seal", base + Vector((0, -0.5, 4.2)), f_on, 1.1)
    burst("GFS", base + Vector((0, 0, 3.6)), FORWARD, f_on, 10, "gold_spike", cone=180, speed=(8, 14), lift=(0.0, 1.0))
    pop_light("GF_SealLight", base + Vector((0, 0, 3.5)), f_on, 700, 14, GOLD_LIGHT)
    # glints running over the gold
    for k, f in enumerate(range(f_on + 6, f_end - 10, 7)):
        a = random.uniform(-math.pi * 0.95, -math.pi * 0.05)  # on the camera's side
        at = base + Vector((math.cos(a) * 0.95, math.sin(a) * 0.95, random.uniform(0.8, 4.4)))
        glint(f"GF_Glint{k}", at, f, random.uniform(0.45, 0.75))
    # healing: +2 five times over the 2 s
    for k in range(5):
        f = f_on + 6 + k * 22
        p = inst(T["plus"], f"GF_Heal{k}")
        side = (k % 2 * 2 - 1) * random.uniform(0.6, 1.1)
        p.rotation_euler = (math.radians(-35), 0, 0)
        key(p, f - 1, scale=0.0)
        key(p, f, loc=base + Vector((side, -0.9, 2.4)), scale=0.4)
        key(p, f + 5, scale=1.15)
        key(p, f + 9, scale=1.0)
        key(p, f + 30, loc=base + Vector((side * 1.2, -0.9, 5.6)), scale=0.0)
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f, f + 30)
    # greed: coins orbiting him
    orbit = empty("GF_Orbit")
    orbit.location = base + Vector((0, 0, 2.4))
    key(orbit, f_on, rot=(0, 0, 0), scale=0.0)
    key(orbit, f_on + 8, scale=1.0)
    key(orbit, f_end - 2, rot=(0, 0, 1.6 * math.tau), scale=1.0)
    key(orbit, f_end, scale=1.3)
    ease(orbit, "LINEAR", paths=["rotation"])
    ease(orbit, "QUAD", "EASE_OUT", paths=["scale"])
    for i in range(6):
        a = i / 6 * math.tau
        c = inst(T["coin"], f"GF_OrbitCoin{i}")
        c.parent = orbit
        c.location = (math.cos(a) * 1.75, math.sin(a) * 1.75, 0.35 * math.sin(a * 2))
        c.rotation_euler = (math.radians(70), 0, a + math.pi / 2)
        c.scale = (1.3, 1.3, 1.3)
        hide_outside(c, f_on, f_end)
    # it gives way: cracks of light spreading over it
    for i in range(7):
        a = -math.pi * 0.15 - i / 6 * math.pi * 0.7
        cr = inst(T[f"gold_crack{i % 3}"], f"GF_Crack{i}")
        cr.location = base + Vector((math.cos(a) * 0.9, math.sin(a) * 0.9, 0.6 + (i % 3) * 1.1))
        cr.rotation_euler = (math.pi / 2, 0, a - math.pi / 2)
        f0 = f_end - 22 + i * 2
        key(cr, f0, scale=(1, 0.0, 1))
        key(cr, f_end, scale=(1.3, 1.0 + (i % 2) * 0.4, 1))
        ease(cr, "QUAD", "EASE_OUT")
        hide_outside(cr, f0, f_end)
    lt = light("GF_Glow", GOLD_LIGHT, location=base + Vector((0, -1.5, 2.5)))
    key_light(lt, ((f_on, 0), (f_on + 6, 250), (f_end - 22, 250), (f_end - 1, 900), (f_end, 3200), (f_end + 30, 0)))
    # the burst
    centre = base + Vector((0, 0, 2.2))
    impact_flash("GF_Burst", centre + Vector((0, -0.8, 0)), f_end, 3.0)
    debris("GFD", centre, FORWARD, f_end, 18, "gold_shard", cone=180, speed=(7, 13), size=(0.8, 1.4), up=(5, 10), life=(24, 34))
    coins("GFC", centre, FORWARD, f_end, 16, speed=(5, 10), up=(7, 12))
    burst("GFB", centre, FORWARD, f_end, 18, "gold_spike", cone=180, speed=(14, 24), lift=(-0.1, 0.9))
    for i in range(10):
        a = i / 10 * math.tau + random.uniform(-0.2, 0.2)
        out = Vector((math.cos(a), math.sin(a), 0))
        billow(f"GF_Billow{i}", T[f"billow_gold{i % 3}"], base + Vector((0, 0, 1.0)), base + out * random.uniform(2.6, 3.8) + Vector((0, 0, random.uniform(0.5, 1.8))),
               f_end + random.randint(0, 2), random.randint(6, 9), random.randint(26, 34), random.uniform(0.9, 1.2), out * 1.2 + Vector((0, 0, 0.8)))
    ring_pulse(T["ring_gold"], "GF_Wave", base + Vector((0, 0, 0.1)), f_end, 18, 0.6, 6.2)
    ring_pulse(T["ring_soot"], "GF_Wave2", base + Vector((0, 0, 0.08)), f_end + 3, 24, 0.6, 5.0)
    key(m, f_end - 1, scale=1.0)
    key(m, f_end + 3, scale=(1.15, 1.15, 0.85))
    key(m, f_end + 12, scale=1.0)
    ease(m, "QUAD", "EASE_OUT")
    for name, off in (("A", (3.4, 1.4)), ("B", (-3.0, -2.6))):
        ground = base + Vector((off[0], off[1], 0))
        d, dm = dummy("Dummy_Golden" + name, ground)
        hold(d, 1)
        away = Vector((off[0], off[1], 0)).normalized()
        knock(d, dm, f_end + 3, away, 1.0, 0.8)
        coins(f"GFH{name}", ground + Vector((0, 0, 2.2)), away, f_end + 3, 3, cone=60)


# ======================================================================= 5. Oil Slick (E)
def oil_station(base, f_cast=30):
    """A glob of black oil lobbed to the target point splats into a glossy puddle (violet sheen) with
    splatters round it. An enemy wading in gets coated (Oiled: 3 s, 20% slower)."""
    m = mammon("Mammon_Oil", base + Vector((-6.0, 0, 0)))
    rest = Vector(m.location)
    hold(m, 1)
    target = base + Vector((2.0, 0, 0))
    hand = base + Vector((-5.4, 0, 3.4))
    life = 24
    f_land = f_cast + life
    key(m, f_cast - 5, loc=rest, rot=(0, 0, 0))
    key(m, f_cast - 1, loc=rest - FORWARD * 0.3, rot=(0, math.radians(-12), 0))
    key(m, f_cast + 4, loc=rest + FORWARD * 0.4, rot=(0, math.radians(14), 0))
    key(m, f_cast + 18, loc=rest, rot=(0, 0, 0))
    ease(m, "QUAD", "EASE_OUT")
    glob = inst(T["oil_glob"], "OS_Glob")
    arc_flight(glob, hand, target + Vector((0, 0, 0.3)), f_cast, life, spin=(5, 2, 0), size=1.6)
    for fr in range(f_cast + 2, f_land, 3):
        t = (fr - f_cast) / life
        at = hand.lerp(target, t) + Vector((0, 0, 4 * 2.6 * t * (1 - t)))
        flying_piece(T["drop_oil"], f"OS_Shed{fr}", at, Vector((0, 0, -4)), fr, 10, 0.8)
    f_gone = LOOP - 10
    for k, (off, size) in enumerate((((0, 0), 2.9), ((2.5, 1.6), 0.7), ((-2.3, -1.7), 0.6), ((1.2, -2.6), 0.5), ((-1.6, 2.4), 0.45))):
        p = inst(T[f"oil_puddle{k % 3}"], f"OS_Puddle{k}")
        p.location = target + Vector((off[0], off[1], 0.02 + k * 0.005))
        p.rotation_euler = (0, 0, random.uniform(0, math.tau))
        f0 = f_land + (0 if k == 0 else 3 + k)
        key(p, f0 - 1, scale=0.0)
        key(p, f0, scale=(size * 0.3, size * 0.3, 1))
        key(p, f0 + 4, scale=(size * 1.2, size * 1.2, 1.4))
        key(p, f0 + 10, scale=(size, size, 1))
        key(p, f_gone - 30, scale=(size, size, 1))
        key(p, f_gone, scale=(0.0, 0.0, 1))
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f0, f_gone)
    debris("OSS", target + Vector((0, 0, 0.3)), FORWARD, f_land, 14, "drop_oil", cone=180, speed=(4, 9), size=(0.9, 1.5), up=(4, 7), life=(16, 24))
    ring_pulse(T["ring_oil"], "OS_Wave", target + Vector((0, 0, 0.1)), f_land, 14, 0.4, 3.6)
    impact_flash("OS_Splat", target + Vector((0, -0.4, 0.5)), f_land, 0.6)
    for k, f in enumerate(range(f_land + 12, f_gone - 30, 16)):  # the oil's sheen catching the light
        a = random.uniform(0, math.tau)
        glint(f"OS_Sheen{k}", target + Vector((math.cos(a) * random.uniform(0.4, 2.2), math.sin(a) * random.uniform(0.4, 2.2), 0.25)), f, 0.5)
    # an enemy walks into it, slows, and is coated
    d, dm = dummy("Dummy_Oil", base + Vector((2.0, 7.0, 0)))
    start = Vector(d.location)
    edge = start + Vector((0, -4.2, 0))
    stop = start + Vector((0, -6.0, 0))
    key(d, 1, loc=start)
    key(d, 100, loc=start)
    key(d, 122, loc=edge)
    key(d, 150, loc=stop)
    ease(d, "LINEAR")
    f_coat = 123
    debris("OSW", Vector((edge.x, edge.y, 0.3)), FORWARD, f_coat, 8, "drop_oil", cone=180, speed=(2, 5), size=(0.7, 1.1), up=(3, 6), life=(14, 20))
    flash_dummy(dm, f_coat)
    oiled_mark("OSO", Vector((stop.x, stop.y, 0)), 151, min(151 + 180, LOOP - 4))


# ======================================================================= 6. Flame Burst (R)
def flame_station(base, f_cast=40):
    """A 0.35 s wind-up (hellfire gathers into him, the ring of the blast fills on the floor), then a
    circular hellfire explosion: impact frame, a fireball mushrooming, billows rolling out, two rings
    of flame tongues, a shockwave. An Oiled enemy in it ignites: a burst of flame, then Burning for
    5 s (2 a second)."""
    m = mammon("Mammon_Flame", base)
    rest = Vector(m.location)
    f_boom = f_cast + 21
    radius = 5.5
    oiled_ground = base + Vector((3.8, 1.6, 0))
    plain_ground = base + Vector((-3.4, -2.4, 0))
    a, am = dummy("Dummy_FlameOiled", oiled_ground)
    b, bm_ = dummy("Dummy_FlamePlain", plain_ground)
    hold(a, 1)
    hold(b, 1)
    oiled_mark("FBO", oiled_ground, 4, f_boom + 2, ignited=True)
    key(m, 1, loc=rest, scale=1.0)
    key(m, f_cast, loc=rest, scale=1.0)
    key(m, f_boom - 4, loc=rest + Vector((0, 0, 0.8)), scale=(0.9, 0.9, 1.12))
    key(m, f_boom, loc=rest + Vector((0, 0, -0.3)), scale=(1.2, 1.2, 0.8))
    key(m, f_boom + 14, loc=rest, scale=1.0)
    ease(m, "QUAD", "EASE_OUT")
    cast_gather("FBG", base + Vector((0, 0, 2.6)), f_cast, f_boom - 2, "ember", 22, 4.2)
    tel = inst(T["ring_fire"], "FB_Telegraph")
    tel.location = base + Vector((0, 0, 0.06))
    key(tel, f_cast, scale=(0.4, 0.4, 0.5))
    key(tel, f_boom, scale=(radius, radius, 0.5))
    ease(tel, "QUAD", "EASE_OUT")
    hide_outside(tel, f_cast, f_boom)
    lt = light("FB_Charge", (1.0, 0.45, 0.15), location=base + Vector((0, 0, 1.2)))
    key_light(lt, ((f_cast, 0), (f_boom - 1, 600), (f_boom, 3400), (f_boom + 34, 0)))
    # the blast
    explosion("FBX", base, f_boom, 4.4, palette="fire", count=12, energy=2600)
    for ring_r, count, delay, height in ((2.4, 8, 0, 2.3), (4.8, 13, 4, 1.8)):
        for i in range(count):
            ang = i / count * math.tau + random.uniform(-0.15, 0.15) + ring_r
            at = base + Vector((math.cos(ang) * ring_r, math.sin(ang) * ring_r, 0))
            flame_pop(f"FB_Pillar{ring_r}_{i}", at, f_boom + delay + random.randint(0, 2), random.randint(22, 30), height * random.uniform(0.85, 1.15), yaw=ang + math.pi / 2)
    ring_pulse(T["ring_soot"], "FB_Wave2", base + Vector((0, 0, 0.08)), f_boom + 3, 26, 0.6, radius + 0.8)
    coins("FBC", base + Vector((0, 0, 1.2)), FORWARD, f_boom, 6, speed=(4, 8))
    # the plain enemy: just hit
    knock(b, bm_, f_boom + 3, (plain_ground - base).normalized(), 0.9, 0.8)
    # the oiled enemy: ignites
    f_ign = f_boom + 3
    knock(a, am, f_ign, (oiled_ground - base).normalized(), 0.5, 0.4)
    impact_flash("FB_Ignite", oiled_ground + Vector((0, -0.6, 2.6)), f_ign, 1.6)
    for i in range(6):
        ang = i / 6 * math.tau
        flame_pop(f"FB_Ignite{i}", oiled_ground + Vector((math.cos(ang) * 0.9, math.sin(ang) * 0.9, 0)), f_ign + i % 2, 18, 2.6, yaw=ang + math.pi / 2)
    burst("FBI", oiled_ground + Vector((0, 0, 2.4)), FORWARD, f_ign, 12, "ember_spike", cone=180, speed=(12, 20), lift=(0.2, 1.2))
    pop_light("FB_IgniteLight", oiled_ground + Vector((0, 0, 2.0)), f_ign, 1800, 20)
    burning("FBB", oiled_ground, f_ign + 8, min(f_ign + 8 + 300, LOOP - 2))


# ======================================================================= build all stations
cleave_station(STATIONS["Cleave"])
potion_station(STATIONS["Potion Throw"])
dash_station(STATIONS["Dash"])
golden_station(STATIONS["Golden Form"])
oil_station(STATIONS["Oil Slick"])
flame_station(STATIONS["Flame Burst"])

# bloom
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


def camera(name, location, target, lens):
    cam = link(bpy.data.objects.new(name, bpy.data.cameras.new(name)))
    cam.location = Vector(location)
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = lens
    return cam


overview = camera("Cam_Overview", (0, -52, 60), (0, -1, 0), 26)
for name, at in STATIONS.items():
    camera("Cam_" + name.replace(" ", ""), at + Vector((0, -20, 20)), at + Vector((0, 1.6, 1.4)), 36)
# the game camera (59 up, 32.3 back, 40 degree vertical field of view) over the Flame Burst
game = camera("Cam_Game", STATIONS["Flame Burst"] + Vector((0, -32.3, 59)), STATIONS["Flame Burst"], 30)
game.data.sensor_fit = "VERTICAL"
game.data.angle_y = math.radians(40)
sc.camera = overview

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "mammon_kit.blend"))
print("SAVED")

if STILLS:
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.resolution_percentage = 60
    for f in (30, 66, 100, 150):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, "stills", f"overview_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
