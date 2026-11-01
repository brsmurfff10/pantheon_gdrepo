"""Maren the Tidecaller's kit as stylised (anime / cartoon) 3D effects, six stations in one scene, for
review in Blender's viewport. Same toon language as the other kits (hard colour bands, ink-outlined cel
shapes, streak bursts, impact frames); the shared helpers are copied from korrin_kit.py. Water is
cartoon water: solid toon bands from deep blue to a white foam lip, with an ink outline.

    blender -b --factory-startup -P maren_kit.py -- [stills]
Builds maren_kit.blend. With "stills", also renders a few overview frames into stills/.

The timeline runs at TIME frames per real second (2x slow motion at 30 fps) and loops every LOOP
frames. Stations, back row then front:
  Tide Orb (LMB) | Undertow (RMB) | Surf (SPACE)
  Riptide Bubble (Q) | Whirlpool (E) | High Tide (R)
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
LOOP = 240
random.seed(21)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "MarenKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.008, 0.014, 0.02, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

# band palettes: white core -> light tint -> main -> dark edge
WATER = [(1, 1, 1), (0.75, 0.97, 1.0), (0.25, 0.75, 0.95), (0.05, 0.25, 0.55)]
DEEP = [(0.8, 0.95, 1.0), (0.4, 0.75, 0.95), (0.1, 0.4, 0.75), (0.02, 0.12, 0.35)]
HEAL_W = [(1, 1, 1), (0.8, 1.0, 0.92), (0.35, 0.95, 0.75), (0.05, 0.4, 0.3)]
SUN = [(1, 1, 1), (1.0, 0.97, 0.8), (0.9, 0.95, 1.0), (0.4, 0.6, 0.8)]
EMBER_RED = [(1, 0.9, 0.8), (1.0, 0.55, 0.35), (0.9, 0.2, 0.1), (0.35, 0.04, 0.02)]
LANE = [(0.5, 0.7, 0.8), (0.3, 0.5, 0.65), (0.15, 0.32, 0.5), (0.05, 0.1, 0.25)]
# water bands from the bottom up (deep, main, light, foam), for the outlined water shapes
WAVE_BANDS = [(0.04, 0.22, 0.5), (0.12, 0.5, 0.82), (0.45, 0.85, 1.0), (0.95, 1.0, 1.0)]
# toon palettes for lit, outlined shapes (shadow, mid, light)
WATER_T = ((0.05, 0.3, 0.6), (0.15, 0.6, 0.88), (0.6, 0.93, 1.0))
FOAM_T = ((0.5, 0.72, 0.85), (0.84, 0.95, 1.0), (1.0, 1.0, 1.0))
HEAL_T = ((0.06, 0.4, 0.3), (0.25, 0.85, 0.65), (0.7, 1.0, 0.9))
INK = (0.01, 0.03, 0.06)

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




# ======================================================================= Maren's materials and meshes
def mat_wave(name, bands=WAVE_BANDS, strength=1.0):
    """Cartoon water: hard bands up the shape (its own height), deep blue at the bottom to a white foam
    lip at the top, unlit so the ink outline frames it."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["Generated"], sep.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*bands[0], 1)
    els[1].position, els[1].color = 0.3, (*bands[1], 1)
    els.new(0.62).color = (*bands[2], 1)
    els.new(0.84).color = (*bands[3], 1)
    nt.links.new(sep.outputs["Z"], ramp.inputs["Fac"])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


# A breaking wave's cross-section (d outward, z up): a back slope rising to a crest whose lip curls
# forward over a concave face.
CREST = [(-0.7, 0.0), (0.6, 0.0), (0.5, 0.6), (0.55, 1.1), (0.75, 1.45), (0.95, 1.55), (0.8, 1.75), (0.4, 1.85), (0.0, 1.7), (-0.4, 1.3), (-0.65, 0.7)]


def wave_mesh(radius, arc_deg, height, steps, width=1.0, closed=False, end_taper=0.0):
    """A wave crest swept round an arc of `arc_deg` degrees centred on +Y (or a whole ring), `radius`
    studs out, curling outward; an open arc tapers away at both ends."""
    bm = bmesh.new()
    half = math.radians(arc_deg) / 2
    rings = []
    count = steps if closed else steps + 1
    for i in range(count):
        s = i / steps
        a = math.pi / 2 - half + 2 * half * s
        taper = 1.0 if closed else end_taper + (1 - end_taper) * math.sin(math.pi * s) ** 0.5
        ring = []
        for d, z in CREST:
            r = radius + d * width * (0.4 + 0.6 * taper)
            ring.append(bm.verts.new((math.cos(a) * r, math.sin(a) * r, z / 1.85 * height * taper + 0.01)))
        rings.append(ring)
    n = len(CREST)
    for i in range(len(rings) - (0 if closed else 1)):
        r0, r1 = rings[i], rings[(i + 1) % len(rings)]
        for j in range(n):
            k = (j + 1) % n
            bm.faces.new((r0[j], r0[k], r1[k], r1[j]))
    if end_taper and not closed:
        bm.faces.new(rings[0])
        bm.faces.new(list(reversed(rings[-1])))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def spiral_points(r0, r1, turns, phase, steps=48):
    return [Vector((math.cos(phase + turns * math.tau * t) * (r0 + (r1 - r0) * t), math.sin(phase + turns * math.tau * t) * (r0 + (r1 - r0) * t), 0)) for t in (i / steps for i in range(steps + 1))]


def plus_mesh(size, thickness):
    """A chunky + sign standing up (in XZ), for heals."""
    bm = bmesh.new()
    for sx, sz in ((size, size * 0.34), (size * 0.34, size)):
        bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Diagonal((sx, thickness, sz, 1)))
    return bm


def drop_mesh(length, radius):
    """A teardrop: round head at +Y, pointed tail behind."""
    bm = bmesh.new()
    profile = [(0.0, -length)] + [(math.sin(t) * radius * (0.35 + 0.65 * t / math.pi) ** 0.6, -length + (length + radius) * (1 - math.cos(t)) / 2) for t in (i / 10 * math.pi for i in range(1, 10))] + [(0.0, radius)]
    lathe(bm, profile, 10, cap_bottom=False, cap_top=False)
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(-math.pi / 2, 3, "X"))
    return bm


# ======================================================================= templates
M = {
    "bubble": mat_rim("Bubble", WATER, 2.2, opacity=0.75),
    "mote": mat_rim("Mote", WATER, 3.2),
    "heal_mote": mat_rim("HealMote", HEAL_W, 3.6),
    "spray": mat_strip("Spray", WATER, 3.0, fade_u=True),
    "glint": emissive("Glint", (1, 1, 1), 5.0),
    "impact": emissive("ImpactFlash", (0.9, 0.98, 1.0), 6.0),
    "dome": mat_rim("Dome", WATER, 1.4, opacity=0.45),
    "spiral": mat_strip("Spiral", WATER, 2.4, fade_u=True, flicker=True),
    "swirl": mat_strip("Swirl", WATER, 2.6, fade_u=True, flicker=True),
    "wave": mat_wave("Wave"),
    "enemy": mat_rim("EnemyShot", EMBER_RED, 3.0),
}
T = {}
bm = bmesh.new()
icosphere(bm, 3, 0.5)
T["bubble"] = mesh_object("T_Bubble", bm, M["bubble"], smooth=True)
bm = bmesh.new()
icosphere(bm, 1, 0.09)
T["glint"] = mesh_object("T_Glint", bm, M["glint"], smooth=True)
bm = bmesh.new()
icosphere(bm, 1, 0.14)
T["mote"] = mesh_object("T_Mote", bm, M["mote"], smooth=True)
bm = bmesh.new()
icosphere(bm, 1, 0.14)
T["heal_mote"] = mesh_object("T_HealMote", bm, M["heal_mote"], smooth=True)
water = mat_toon("WaterToon", WATER_T)
T["drop"] = mesh_object("T_Drop", drop_mesh(0.42, 0.14), water, smooth=True, outline=0.035)
T["spray"] = mesh_object("T_Spray", spike_mesh(1.4, 0.32), M["spray"])
for name, seed in (("foam", 5), ("foam2", 9)):
    T[name] = mesh_object("T_" + name, cloud_mesh(seed), mat_toon("Toon_" + name, FOAM_T), smooth=True, outline=0.09)
T["wave_arc"] = mesh_object("T_WaveArc", wave_mesh(3.0, 80, 1.6, 40), M["wave"], smooth=True, outline=0.05)
T["wave_small"] = mesh_object("T_WaveSmall", wave_mesh(1.1, 80, 1.3, 24, width=0.8), M["wave"], smooth=True, outline=0.04)
T["wave_ring"] = mesh_object("T_WaveRing", wave_mesh(4.0, 360, 1.4, 72, width=0.32, closed=True), M["wave"], smooth=True, outline=0.04)
bm = bmesh.new()
lathe(bm, [(0.95, 0.0), (0.7, 0.4), (0.5, 1.5), (0.45, 2.8), (0.65, 3.3), (0.35, 3.7), (0.0, 3.8)], 14, cap_top=False)
T["column"] = mesh_object("T_Column", bm, M["wave"], smooth=True, outline=0.05)
T["plus"] = mesh_object("T_Plus", plus_mesh(0.9, 0.22), mat_toon("PlusToon", HEAL_T), outline=0.07)
T["impact"] = mesh_object("T_Impact", star_mesh(8, 1.2, 0.38, 0.02), M["impact"])
bm = bmesh.new()
icosphere(bm, 3, 1.0)
T["dome"] = mesh_object("T_Dome", bm, M["dome"], smooth=True)
bm = bmesh.new()
icosphere(bm, 2, 0.4)
T["enemy_shot"] = mesh_object("T_EnemyShot", bm, M["enemy"], smooth=True)
for k in range(3):
    T[f"spiral{k}"] = mesh_object(f"T_Spiral{k}", path_ribbon(spiral_points(4.3, 0.3, 1.1, k / 3 * math.tau), 0.55), M["spiral"])
T["swirl_a"] = mesh_object("T_SwirlA", ribbon_mesh(2.4, 1.0, 0.24, 0.6, 0.0), M["swirl"])
T["swirl_b"] = mesh_object("T_SwirlB", ribbon_mesh(2.4, 1.0, 0.24, 0.6, math.pi), M["swirl"])
for name, palette in (("ring_w", WATER), ("ring_heal", HEAL_W), ("ring_deep", DEEP)):
    T[name] = mesh_object("T_" + name, torus_bm(1.0, 0.07), mat_rim(name, palette, 3.0), smooth=True)
T["smudge"] = mesh_object("T_Smudge", cloud_mesh(13, 0.4), mat_toon("Smudge", ((0.12, 0.05, 0.16), (0.28, 0.12, 0.34), (0.45, 0.25, 0.5))), smooth=True, outline=0.06)

def crown_mesh(spikes=12, layers=6, thickness=0.08):
    """A crown splash: a wall of water flaring up and out into a ring of spikes, as when something drops
    into water. Unit radius at the base, spike tips at z = 1."""
    bm = bmesh.new()
    seg = spikes * 2
    grid = []
    for j in range(layers + 1):
        t = j / layers
        row = []
        for i in range(seg):
            a = i / seg * math.tau
            tip = i % 2 == 0
            z = t * (1.0 if tip else 0.45)
            r = 1.0 + t * t * (0.6 if tip else 0.4)
            row.append(bm.verts.new((math.cos(a) * r, math.sin(a) * r, z)))
        grid.append(row)
    for lower, upper in zip(grid, grid[1:]):
        for i in range(seg):
            k = (i + 1) % seg
            bm.faces.new((lower[i], lower[k], upper[k], upper[i]))
    bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=thickness)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def tube_mesh(points, r0, r1, sides=8):
    """A rope of water along a list of points, tapering from r0 to r1, capped at both ends."""
    bm = bmesh.new()
    rings = []
    n = len(points)
    for i, p in enumerate(points):
        d = (points[min(i + 1, n - 1)] - points[max(i - 1, 0)]).normalized()
        u = d.cross(Vector((0, 0, 1)))
        u = u.normalized() if u.length > 1e-3 else Vector((1, 0, 0))
        v = d.cross(u)
        r = r0 + (r1 - r0) * i / (n - 1)
        rings.append([bm.verts.new(p + (u * math.cos(a) + v * math.sin(a)) * r) for a in (j / sides * math.tau for j in range(sides))])
    for lower, upper in zip(rings, rings[1:]):
        for j in range(sides):
            k = (j + 1) % sides
            bm.faces.new((lower[j], lower[k], upper[k], upper[j]))
    bm.faces.new(rings[0])
    bm.faces.new(list(reversed(rings[-1])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def helix_points(r0, r1, height, turns, phase, steps=40):
    return [Vector((math.cos(phase + turns * math.tau * t) * (r0 + (r1 - r0) * t), math.sin(phase + turns * math.tau * t) * (r0 + (r1 - r0) * t), height * t)) for t in (i / steps for i in range(steps + 1))]


R_POOL = 4.6


def basin_z(r):
    """The whirlpool's inner face, sloping up from the eye to the rim."""
    return 0.05 + 1.0 * (min(r, R_POOL) / R_POOL) ** 1.8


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


def lumpy_torus(major, minor, seed, segments=72, sides=10):
    """A thick, lumpy roll of foam round a circle."""
    bm = torus_bm(major, minor, segments, sides)
    off = Vector((seed * 1.3, seed * 2.1, seed * 0.7))
    for v in bm.verts:
        a = math.atan2(v.co.y, v.co.x)
        centre = Vector((math.cos(a) * major, math.sin(a) * major, 0))
        v.co += (v.co - centre).normalized() * minor * 0.45 * noise.noise(v.co * 1.4 + off)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def mat_vortex(name, palette):
    """Cel-shaded water that darkens in hard steps toward the eye (by distance from the object's
    centre, out to R_POOL)."""
    m = mat_toon(name, palette)
    nt = m.node_tree
    ramp = next(n for n in nt.nodes if n.type == "VALTORGB")
    em = next(n for n in nt.nodes if n.type == "EMISSION")
    length = nt.nodes.new("ShaderNodeVectorMath")
    length.operation = "LENGTH"
    nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["Object"], length.inputs[0])
    depth = nt.nodes.new("ShaderNodeValToRGB")
    depth.color_ramp.interpolation = "CONSTANT"
    els = depth.color_ramp.elements
    els[0].position, els[0].color = 0.0, (0.1, 0.13, 0.3, 1)
    els[1].position, els[1].color = 0.22, (0.32, 0.42, 0.62, 1)
    els.new(0.5).color = (0.68, 0.78, 0.9, 1)
    els.new(0.78).color = (1, 1, 1, 1)
    nt.links.new(math_node(nt, "DIVIDE", length.outputs["Value"], R_POOL), depth.inputs["Fac"])
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0
    a_in = next(s for s in mix.inputs if s.name == "A" and s.type == "RGBA")
    b_in = next(s for s in mix.inputs if s.name == "B" and s.type == "RGBA")
    nt.links.new(ramp.outputs["Color"], a_in)
    nt.links.new(depth.outputs["Color"], b_in)
    nt.links.new(next(s for s in mix.outputs if s.type == "RGBA"), em.inputs["Color"])
    return m


def mat_caustic(name):
    """Wet ground: a shimmering web of caustic light lines over a faint tint, fading out at the disc's
    edge (a unit disc, scaled up)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.surface_render_method = "BLENDED"
    nt = m.node_tree
    nt.nodes.clear()
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.name = "Caustic"
    vor.voronoi_dimensions = "4D"
    vor.feature = "DISTANCE_TO_EDGE"
    vor.inputs["Scale"].default_value = 4.5
    nt.links.new(co, vor.inputs["Vector"])
    lines = map_range(nt, vor.outputs["Distance"], 0.0, 0.05, 1.0, 0.0)
    length = nt.nodes.new("ShaderNodeVectorMath")
    length.operation = "LENGTH"
    nt.links.new(co, length.inputs[0])
    edge = map_range(nt, length.outputs["Value"], 0.7, 1.0, 1.0, 0.0, smooth=True)
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = 1.0
    alpha = math_node(nt, "MULTIPLY", math_node(nt, "MULTIPLY", math_node(nt, "ADD", 0.18, math_node(nt, "MULTIPLY", lines, 0.82)), edge), fade.outputs[0])
    rgb = nt.nodes.new("ShaderNodeRGB")
    rgb.outputs[0].default_value = (0.45, 0.88, 1.0, 1)
    additive(nt, rgb.outputs[0], math_node(nt, "MULTIPLY", alpha, 1.8))
    return m


T["crown"] = mesh_object("T_Crown", crown_mesh(), M["wave"], smooth=True, outline=0.04)
bm = wave_mesh(6.0, 42, 1.7, 22, width=0.75)
bmesh.ops.translate(bm, verts=bm.verts, vec=(0, -6.0, 0))
T["petal"] = mesh_object("T_Petal", bm, M["wave"], smooth=True, outline=0.05)
T["barrel"] = mesh_object("T_Barrel", wave_mesh(3.0, 90, 4.4, 44, width=1.8, end_taper=0.6), M["wave"], smooth=True, outline=0.06)
bm = drop_mesh(1.7, 0.55)
for v in bm.verts:
    v.co.z *= 0.28
T["board"] = mesh_object("T_Board", bm, water, smooth=True, outline=0.04)
bm = bmesh.new()
icosphere(bm, 3, 1.0)
T["orb_w"] = mesh_object("T_OrbWater", bm, water, smooth=True, outline=0.05)
for k in range(3):
    T[f"rope{k}"] = mesh_object(f"T_Rope{k}", tube_mesh(helix_points(1.8, 0.25, 7.0, 1.2, k / 3 * math.tau), 0.26, 0.12), water, smooth=True, outline=0.04)
foam_toon = mat_toon("FoamToon", FOAM_T)
bm = bmesh.new()
profile = [(r, basin_z(r)) for r in (0.35, 0.8, 1.4, 2.0, 2.6, 3.2, 3.8, 4.3, 4.55)] + [(4.8, 1.12), (4.98, 0.75), (5.05, 0.0)]
lathe(bm, profile, 64, cap_bottom=True, cap_top=False)
T["basin"] = mesh_object("T_Basin", bm, mat_vortex("Vortex", WATER_T), smooth=True, outline=0.05)
for k in range(4):
    pts = []
    for i in range(41):
        t = i / 40
        r = 4.3 - 3.8 * t
        a = k / 4 * math.tau + 1.15 * math.tau * t
        pts.append(Vector((math.cos(a) * r, math.sin(a) * r, basin_z(r) + 0.14)))
    T[f"vortex_arm{k}"] = mesh_object(f"T_VortexArm{k}", tube_mesh(pts, 0.26, 0.06), foam_toon, smooth=True, outline=0.03)
bm = lumpy_torus(4.75, 0.42, 3)
bmesh.ops.translate(bm, verts=bm.verts, vec=(0, 0, 1.05))
T["rim_foam"] = mesh_object("T_RimFoam", bm, foam_toon, smooth=True, outline=0.06)
for k in range(3):
    T[f"billow_w{k}"] = mesh_object(f"T_BillowW{k}", billow_mesh(31 + k), foam_toon, smooth=True, outline=0.07)
    T[f"billow_b{k}"] = mesh_object(f"T_BillowB{k}", billow_mesh(41 + k), water, smooth=True, outline=0.07)
T["jet"] = mesh_object("T_Jet", drop_mesh(2.6, 0.42), water, smooth=True, outline=0.04)
bm = bmesh.new()
icosphere(bm, 2, 1.0)
T["core"] = mesh_object("T_Core", bm, emissive("HotCore", (1, 1, 1), 6.0), smooth=True)
bm = bmesh.new()
bmesh.ops.create_circle(bm, cap_ends=True, segments=64, radius=1.0)
T["wet"] = mesh_object("T_Wet", bm, mat_caustic("Caustic"))
bm = bmesh.new()
bmesh.ops.create_circle(bm, cap_ends=True, segments=64, radius=1.0)
T["wet2"] = mesh_object("T_Wet2", bm, mat_caustic("Caustic2"))

# Undertow's breaker, in short straight segments laid side by side along the wave front (so the front
# can widen as it travels without the crest itself growing): the CREST profile (curling toward +Y)
# extruded across X from -0.5 to 0.5, capped.
def crest_segment_mesh(height, depth, steps=10, bend=0.18):
    """Tapered at both ends (so neighbouring segments overlap into one rolling crest) and bent back a
    little toward its ends, following the curve of the front."""
    bm = bmesh.new()
    rows = []
    for i in range(steps + 1):
        x = -0.5 + i / steps
        taper = 0.3 + 0.7 * math.sin(math.pi * (x + 0.5)) ** 0.6
        back = -bend * (2 * x) ** 2
        rows.append([bm.verts.new((x, d * depth * (0.5 + 0.5 * taper) + back, z / 1.85 * height * taper + 0.01)) for d, z in CREST])
    n = len(CREST)
    for a, b in zip(rows, rows[1:]):
        for j in range(n):
            k = (j + 1) % n
            bm.faces.new((a[j], a[k], b[k], b[j]))
    bm.faces.new(rows[0])
    bm.faces.new(list(reversed(rows[-1])))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def hemisphere_mesh(radius, squash=0.85, rings=10, segments=40):
    """An upper half sphere (a dome), open at the bottom."""
    bm = bmesh.new()
    grid = []
    for i in range(rings + 1):
        phi = i / rings * math.pi / 2
        z, r = math.sin(phi) * radius * squash, math.cos(phi) * radius
        if i == rings:
            grid.append([bm.verts.new((0, 0, z))])
            break
        grid.append([bm.verts.new((math.cos(a) * r, math.sin(a) * r, z)) for a in (j / segments * math.tau for j in range(segments))])
    for lower, upper in zip(grid, grid[1:]):
        for j in range(segments):
            k = (j + 1) % segments
            if len(upper) == 1:
                bm.faces.new((lower[j], lower[k], upper[0]))
            else:
                bm.faces.new((lower[j], lower[k], upper[k], upper[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def dome_stream_points(radius, squash, phase, turns=0.85, steps=36):
    """A current winding up the dome's surface from its foot to near its top."""
    pts = []
    for i in range(steps + 1):
        t = i / steps
        phi = t * math.pi / 2 * 0.92
        a = phase + turns * math.tau * t
        r = math.cos(phi) * radius * 1.03
        pts.append(Vector((math.cos(a) * r, math.sin(a) * r, math.sin(phi) * radius * squash * 1.03 + 0.05)))
    return pts


DOME_SQUASH = 0.85
T["crest"] = mesh_object("T_Crest", crest_segment_mesh(3.0, 1.3), M["wave"], smooth=True, outline=0.05)
T["surge"] = mesh_object("T_Surge", crest_segment_mesh(0.45, 2.0, bend=0.1), water, smooth=True, outline=0.035)
T["dome_shell"] = mesh_object("T_DomeShell", hemisphere_mesh(1.0, DOME_SQUASH), mat_rim("DomeShell", WATER, 1.3, opacity=0.55), smooth=True)
for k in range(3):
    T[f"dome_stream{k}"] = mesh_object(f"T_DomeStream{k}", tube_mesh(dome_stream_points(1.0, DOME_SQUASH, k / 3 * math.tau), 0.085, 0.03), water, smooth=True, outline=0.02)
T["dome_foam"] = mesh_object("T_DomeFoam", lumpy_torus(1.0, 0.16, 7, segments=56, sides=8), foam_toon, smooth=True, outline=0.03)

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
    cu.materials.append(emissive("LabelMat_" + text, (0.85, 0.95, 1.0), 0.7))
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



# ======================================================================= Maren's shared pieces
def pop_light(name, at, f, energy, life=12, color=(0.55, 0.85, 1.0)):
    lt = light(name, color, location=at)
    key_light(lt, ((f - 1, 0), (f, energy), (f + life, 0)))
    return lt


def crown_splash(tag, at, f, size=1.0, life=20, axis=None, drops=True):
    """A crown of water bursting up (or back along `axis`) and flaring out, drops flung from its spike
    tips, then sinking away."""
    c = inst(T["crown"], tag + "_Crown")
    c.location = at
    up = Vector(axis).normalized() if axis is not None else Vector((0, 0, 1))
    spin = random.uniform(0, math.tau)
    turn = up.to_track_quat("Z", "Y").to_matrix() @ Matrix.Rotation(spin, 3, "Z")
    c.rotation_euler = turn.to_euler()
    key(c, f - 1, scale=0.0)
    key(c, f, scale=(0.45 * size, 0.45 * size, 0.2 * size))
    key(c, f + 5, scale=(1.1 * size, 1.1 * size, 1.35 * size))
    key(c, f + round(life * 0.6), scale=(1.5 * size, 1.5 * size, 1.0 * size))
    key(c, f + life, scale=(1.75 * size, 1.75 * size, 0.0))
    ease(c, "QUAD", "EASE_OUT")
    hide_outside(c, f, f + life)
    if drops:
        for i in range(6):
            a = spin + (i * 2 + random.uniform(-0.3, 0.3)) / 12 * math.tau
            out = turn @ Vector((math.cos(a), math.sin(a), 0))
            tip = Vector(at) + out * 1.4 * size + up * 1.3 * size
            lobbed(T["drop"], f"{tag}_Tip{i}", tip, out * random.uniform(2.5, 4.5) * size + up * random.uniform(4, 6), f + 4, random.randint(20, 28), random.uniform(1.0, 1.3) * min(size, 1.6))
    return c


def splash(tag, at, direction, f, size=1.0, dummy_mat=None):
    """Water striking something: an impact frame, a crown of drops thrown up, spray streaks, a ring of
    water, and foam."""
    impact_flash(tag + "_Impact", at, f, 1.0 * size)
    debris(tag + "D", at, direction, f, round(10 * size), "drop", cone=120, speed=(3, 7), up=(4, 8), size=(0.9 * size, 1.4 * size))
    burst(tag, at, direction, f, round(7 * size), "spray", cone=70, speed=(10, 18), size=(0.8 * size, 1.2 * size))
    crown_splash(tag, at, f, 0.55 * size, life=16, axis=-direction, drops=False)
    for i in range(3):
        poof(T["foam" if i % 2 else "foam2"], f"{tag}_Foam{i}", at + Vector((random.uniform(-0.6, 0.6), random.uniform(-0.6, 0.6), random.uniform(-0.4, 0.4))), f + i, 24, 0.5 * size, (0, 0, 0.8))
    pop_light(tag + "_Light", at, f, 400 * size)
    if dummy_mat:
        flash_dummy(dummy_mat, f)


def heal_burst(tag, ground, f):
    """A heal landing on an ally: a soft splash, + signs and sparkles rising, a green ring at the feet."""
    centre = ground + Vector((0, 0, 2.0))
    debris(tag + "D", centre, X_AXIS, f, 6, "drop", speed=(2, 4), up=(3, 6), size=(0.8, 1.1))
    ring_pulse(T["ring_heal"], tag + "_Ring", ground + Vector((0, 0, 0.06)), f, 18, 0.4, 2.6)
    for i in range(3):
        at = ground + Vector((random.uniform(-0.8, 0.8), random.uniform(-0.5, 0.5), 1.8 + random.uniform(0, 1.2)))
        p = inst(T["plus"], f"{tag}_Plus{i}")
        p.rotation_euler = (math.radians(-38), 0, 0)
        f0 = f + 2 + i * 4
        key(p, f0 - 1, scale=0.0)
        key(p, f0, loc=at, scale=0.3)
        key(p, f0 + 5, scale=1.3)
        key(p, f0 + 9, scale=1.1)
        key(p, f0 + 30, loc=at + Vector((0, 0, 2.4)), scale=0.0)
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f0, f0 + 30)
    for i in range(8):
        a = i / 8 * math.tau
        flying_piece(T["heal_mote"], f"{tag}_Rise{i}", ground + Vector((math.cos(a) * 1.1, math.sin(a) * 1.1, 0.3)), Vector((0, 0, 3)), f + 2 + i, 26, 0.8)


def bubble_shot(tag, a, b, f0, f1):
    """The Tide Orb: a wobbling bubble with a white glint, bubbles and drips shed behind it."""
    mover = empty(tag + "_Shot")
    key(mover, f0, loc=a, scale=0.5)
    key(mover, f0 + 2, scale=1.0)
    key(mover, f1, loc=b)
    ease(mover, "LINEAR", paths=["location"])
    ease(mover, "BACK", "EASE_OUT", paths=["scale"])
    hide_outside(mover, f0, f1)
    wob = empty(tag + "_Wobble")
    wob.parent = mover
    for i, f in enumerate(range(f0, f1 + 1, 2)):
        s = 1 + 0.15 * math.sin(i * 2.3)
        key(wob, f, rot=(i * 0.5, i * 0.7, 0), scale=(s, 1 / s, s))
    body = inst(T["bubble"], tag + "_Bubble")
    body.parent = wob
    body.scale = (1.4, 1.4, 1.4)
    glint = inst(T["glint"], tag + "_Glint")
    glint.parent = mover
    glint.location = (-0.22, -0.2, 0.32)
    for p in (body, glint):
        hide_outside(p, f0, f1)
    trail(tag + "B", "mote", a, b, f0, f1, size=(0.7, 1.2), jitter=0.4)
    for i, fr in enumerate(range(f0 + 1, f1, 2)):
        at = a.lerp(b, (fr - f0) / max(f1 - f0, 1))
        lobbed(T["drop"], f"{tag}_Drip{i}", at, Vector((random.uniform(-1.5, 0), random.uniform(-1, 1), 1.5)), fr, 18, 0.8)
    lt = light(tag + "_Light", (0.5, 0.85, 1.0), mover)
    key_light(lt, ((f0 - 1, 0), (f0, 150), (f1, 150), (f1 + 1, 0)))


def stun_bubbles(tag, ground, f0, f1):
    """Stunned: three bubbles circling the head."""
    spin = empty(tag + "_Stun")
    spin.location = ground + Vector((0, 0, 5.0))
    key(spin, f0, rot=(0, 0, 0), scale=0.0)
    key(spin, f0 + 5, scale=1.2)
    key(spin, f0 + 8, scale=1.0)
    key(spin, f1 - 4, rot=(0, 0, (f1 - f0) / TIME * math.tau * 1.4), scale=1.0)
    key(spin, f1, scale=0.0)
    ease(spin, "LINEAR", paths=["rotation"])
    ease(spin, "QUAD", "EASE_OUT", paths=["scale"])
    for i in range(3):
        a = i / 3 * math.tau
        b = inst(T["bubble"], f"{tag}_StunBubble{i}")
        b.parent = spin
        b.location = (math.cos(a), math.sin(a), 0.15 * math.sin(a * 2))
        b.scale = (0.7, 0.7, 0.7)
        hide_outside(b, f0, f1)


# ======================================================================= the floor, lights, stations
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=60)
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
mix.inputs["A"].default_value = (0.05, 0.07, 0.08, 1)
mix.inputs["B"].default_value = (0.08, 0.1, 0.12, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.6
floor_me.materials.append(fm)
sun = link(bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN")))
sun.data.energy = 3.0
sun.data.color = (0.95, 0.97, 1.0)
sun.rotation_euler = (math.radians(45), 0, math.radians(35))

STATIONS = {
    "Tide Orb": Vector((-26, 11, 0)),
    "Undertow": Vector((0, 11, 0)),
    "Surf": Vector((26, 11, 0)),
    "Riptide Bubble": Vector((-26, -12, 0)),
    "Whirlpool": Vector((0, -12, 0)),
    "High Tide": Vector((26, -12, 0)),
}
KEYS = {"Tide Orb": "LMB", "Undertow": "RMB", "Surf": "SPACE", "Riptide Bubble": "Q", "Whirlpool": "E", "High Tide": "R"}
for name, at in STATIONS.items():
    label(f"{KEYS[name]}  {name}", at + Vector((0, 8.5, 0.05)))

MAREN_BASE, MAREN_RIM = (0.06, 0.18, 0.28), (0.5, 0.9, 1.0)
DUMMY_BASE, DUMMY_RIM = (0.32, 0.12, 0.08), (0.95, 0.45, 0.25)
ALLY_BASE, ALLY_RIM = (0.08, 0.25, 0.14), (0.5, 1.0, 0.65)
HAND_Z = 2.4
X_AXIS = Vector((1, 0, 0))


def maren(name, at):
    ob, _ = capsule(name, at, MAREN_BASE, MAREN_RIM)
    return ob


def dummy(name, at):
    return capsule(name, at, DUMMY_BASE, DUMMY_RIM)


def ally(name, at):
    return capsule(name, at, ALLY_BASE, ALLY_RIM)


def hold(ob, frame):
    key(ob, frame, loc=Vector(ob.location), rot=Vector(ob.rotation_euler), scale=Vector(ob.scale))


# ======================================================================= 1. Tide Orb (LMB)
def tide_orb(base):
    """A bubble that heals the first ally it reaches, or splashes the first enemy for damage."""
    maren("Maren_Orb", base + Vector((-8, 0, 0)))
    _, dm = dummy("Dummy_Orb", base + Vector((7, -2.5, 0)))
    ally("Ally_Orb", base + Vector((6, 3.0, 0)))
    hand = base + Vector((-7.0, 0, HAND_Z))
    enemy = base + Vector((6.2, -2.3, HAND_Z))
    friend = base + Vector((5.2, 2.8, HAND_Z))
    for k, (f, target, heals) in enumerate(((20, enemy, False), (50, friend, True), (82, enemy, False))):
        f_hit = f + 16
        impact_flash(f"TO{k}_Muzzle", hand + X_AXIS * 0.4, f, 0.5)
        bubble_shot(f"TO{k}", hand, target, f, f_hit)
        if heals:
            heal_burst(f"TO{k}H", Vector((target.x, target.y, 0)), f_hit)
            debris(f"TO{k}P", target, X_AXIS, f_hit, 6, "mote", speed=(3, 6), up=(2, 4), size=(0.7, 1.0))
        else:
            splash(f"TO{k}S", target, (target - hand).normalized(), f_hit, 1.0, dm)


# ======================================================================= 2. Undertow (RMB)
UNDERTOW_RANGE = 15.0
UNDERTOW_ANGLE = 70.0
UNDERTOW_SEGMENTS = 9


def undertow(base):
    """A 0.5s cast drawing a ball of water into her hands, then a curling breaker rises at her feet and
    races out across the 70 degree cone to 15 studs: a solid crest with a foam lip and spray thrown off
    it, a low surge of water following behind. It drives the enemies back before it and heals the
    allies it washes over, then crashes at full reach in foam, crowns and drops."""
    origin = base + Vector((-8, 0, 0))
    maren("Maren_Undertow", origin)
    hand = origin + Vector((0.9, 0, HAND_Z))
    _, dm_near = dummy("Dummy_UndertowA", base + Vector((-1.5, -1.6, 0)))
    _, dm_far = dummy("Dummy_UndertowB", base + Vector((3.5, 2.6, 0)))
    ally("Ally_Undertow", base + Vector((-3.0, 3.2, 0)))
    f_cast, f_rel = 20, 50
    travel, crash = 21, 10
    # the cast: water drawn into a ball in her hands, a small wave spinning round it
    cast_gather("UT", hand, f_cast, f_rel, "mote", 16, 2.4)
    ball = inst(T["orb_w"], "UT_Ball")
    key(ball, f_cast, loc=hand, scale=0.05)
    for s, f in enumerate(range(f_cast + 3, f_rel, 3)):
        size = 0.15 + 0.4 * (f - f_cast) / (f_rel - f_cast)
        wob = 0.08 * math.sin(s * 2.1)
        key(ball, f, loc=hand, scale=(size * (1 + wob), size * (1 - wob), size))
    key(ball, f_rel, loc=hand + X_AXIS * 0.8, scale=0.0)
    ease(ball, "QUAD", "EASE_OUT")
    hide_outside(ball, f_cast, f_rel)
    swirl = inst(T["wave_small"], "UT_Gather")
    swirl.location = hand + Vector((0, 0, -0.55))
    key(swirl, f_cast, rot=(0, 0, 0), scale=0.2)
    key(swirl, f_rel, rot=(0, 0, math.tau * 1.5), scale=0.75)
    ease(swirl, "QUAD", "EASE_IN")
    hide_outside(swirl, f_cast, f_rel)
    impact_flash("UT_Release", hand + X_AXIS * 0.8, f_rel, 1.4)
    pop_light("UT_Light", origin + X_AXIS * 4 + Vector((0, 0, 1.5)), f_rel + 2, 700, 22)

    def reach(t):
        return 1.2 + (UNDERTOW_RANGE - 1.2) * (1 - (1 - t) ** 1.6)

    step = math.radians(UNDERTOW_ANGLE / UNDERTOW_SEGMENTS)
    for i in range(UNDERTOW_SEGMENTS):
        a = math.radians(-UNDERTOW_ANGLE / 2) + step * (i + 0.5)
        d = Matrix.Rotation(a, 3, "Z") @ X_AXIS
        yaw = yaw_of(d)
        crest = inst(T["crest"], f"UT_Crest{i}")
        surge = inst(T["surge"], f"UT_Surge{i}")
        lip = inst(T["billow_w" + str(i % 3)], f"UT_Lip{i}")
        stagger = abs(i - (UNDERTOW_SEGMENTS - 1) / 2) * 0.5  # the middle leads, the flanks trail a little
        for f in range(f_rel, f_rel + travel + 1, 2):
            t = (f - f_rel) / travel
            r = reach(min(t * (1 + 0.02 * stagger), 1)) - stagger * 0.3
            width = r * step * 1.7
            rise = min(t / 0.15, 1)
            tall = 1.0 - 0.25 * (stagger / 2) ** 2  # the middle of the front stands tallest
            h = (1 - (1 - rise) ** 2) * tall
            key(crest, f, loc=origin + d * r + Vector((0, 0, 0.02)), rot=(0, 0, yaw), scale=(width, 1, max(h, 0.02)))
            rs = max(r - 1.9, 0.5)
            key(surge, f, loc=origin + d * rs + Vector((0, 0, 0.01)), rot=(0, 0, yaw), scale=(rs * step * 1.8, 1, max(h, 0.02)))
            key(lip, f, loc=origin + d * (r + 0.5) + Vector((0, 0, 2.9 * h)), rot=(0, 0, yaw + t * 2), scale=0.38 * h + 0.01)
        f_end = f_rel + travel
        r_end = reach(1) - stagger * 0.3
        # the crash: the crest topples forward and sinks, the surge drains away
        key(crest, f_end + crash, loc=origin + d * (r_end + 1.2), rot=(math.radians(-40), 0, yaw), scale=(r_end * step * 1.75, 1.1, 0.0))
        key(surge, f_end + crash + 6, loc=origin + d * (r_end - 0.6), rot=(0, 0, yaw), scale=((r_end - 1.9) * step * 1.85, 1, 0.0))
        key(lip, f_end + 4, scale=0.0)
        for ob, last in ((crest, f_end + crash), (surge, f_end + crash + 6), (lip, f_end + 4)):
            ease(ob, "QUAD", "EASE_OUT")
            hide_outside(ob, f_rel, last)
        # spray off the lip as it runs, drops flung forward
        for f in range(f_rel + 3, f_end, 3):
            t = (f - f_rel) / travel
            at = origin + d * (reach(t) + 0.6) + Vector((0, 0, 2.4))
            flying_piece(T["spray"], f"UT_Spray{i}_{f}", at, d * random.uniform(8, 14) + Vector((0, 0, random.uniform(3, 6))), f, 10, random.uniform(0.9, 1.3))
            if f % 6 == 0:
                lobbed(T["drop"], f"UT_Drip{i}_{f}", at, d * random.uniform(4, 7) + Vector((0, 0, random.uniform(3, 5))), f, 22, 1.1)
        # the crash at full reach
        front = origin + d * (r_end + 0.8)
        for k in range(2):
            poof(T["foam" if (i + k) % 2 else "foam2"], f"UT_CrashFoam{i}{k}", front + Vector((random.uniform(-0.6, 0.6), random.uniform(-0.6, 0.6), 0.6)), f_end + 2 + k * 2, 30, random.uniform(0.9, 1.2), d * 1.6 + Vector((0, 0, 0.8)))
        debris(f"UTC{i}", front + Vector((0, 0, 1.2)), d, f_end + 3, 3, "drop", cone=40, speed=(3, 6), up=(4, 7))
        if i % 4 == 0:
            crown_splash(f"UTCrown{i}", front, f_end + 4, 1.0, life=20)
    # the enemies are driven back before the wave; the ally it washes over is healed
    for name, dm in (("Dummy_UndertowA", dm_near), ("Dummy_UndertowB", dm_far)):
        d_ob = bpy.data.objects[name]
        rest = Vector(d_ob.location)
        dist = (Vector((rest.x, rest.y, 0)) - Vector((origin.x, origin.y, 0))).length
        t_hit = 1 - (1 - min((dist - 1.2) / (UNDERTOW_RANGE - 1.2), 1)) ** (1 / 1.6)
        f_hit = f_rel + round(t_hit * travel)
        away = (Vector((rest.x, rest.y, 0)) - Vector((origin.x, origin.y, 0))).normalized()
        flash_dummy(dm, f_hit)
        key(d_ob, 1, loc=rest)
        key(d_ob, f_hit, loc=rest)
        key(d_ob, f_hit + 8, loc=rest + away * 4 + Vector((0, 0, 0.5)))
        key(d_ob, f_hit + 14, loc=rest + away * 4)
        key(d_ob, 200, loc=rest + away * 4)
        key(d_ob, 225, loc=rest)
        ease(d_ob, "QUAD", "EASE_OUT")
        splash(f"UTH_{name}", rest + Vector((0, 0, 1.6)), away, f_hit, 0.9)
    ally_at = base + Vector((-3.0, 3.2, 0))
    dist = (ally_at - origin).length
    t_hit = 1 - (1 - min((dist - 1.2) / (UNDERTOW_RANGE - 1.2), 1)) ** (1 / 1.6)
    heal_burst("UTHeal", ally_at, f_rel + round(t_hit * travel))

# ======================================================================= 3. Surf (SPACE)
def surf(base):
    """She drops onto a board of water and a great wave rises behind her, curling over her head and
    driving her forward (spray off the lip, foam churning at its foot, a V of wake spreading behind).
    It crashes as she lands; then, hasted, she glides on, skating on a stream of water that trails
    behind her."""
    start = base + Vector((-9, 0, 0))
    end = base + Vector((3, 0, 0))
    m = maren("Maren_Surf", start)
    rest = Vector(m.location)
    lift = Vector((0, 0, 0.45))
    f0, f_end = 30, 48
    key(m, 1, loc=rest, rot=(0, 0, 0), scale=1.0)
    key(m, f0, loc=rest, rot=(0, 0, 0), scale=(1.1, 1.1, 0.88))
    key(m, f0 + 4, loc=rest + lift, rot=(0, math.radians(16), 0), scale=1.0)
    key(m, f_end - 2, loc=rest + X_AXIS * 11.4 + lift, rot=(0, math.radians(16), 0))
    key(m, f_end, loc=rest + X_AXIS * 12, rot=(0, 0, 0), scale=(1.1, 1.1, 0.88))
    key(m, f_end + 5, scale=1.0)
    ease(m, "QUAD", "EASE_OUT")
    ground = lambda f: start.lerp(end, min(max((f - f0) / (f_end - f0), 0), 1))
    # the board under her feet
    board = inst(T["board"], "SU_Board")
    board.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(board, f0 - 1, loc=start + Vector((0, 0, 0.25)), scale=0.0)
    key(board, f0 + 4, loc=start + Vector((0, 0, 0.4)), scale=1.2)
    key(board, f_end - 2, loc=end - X_AXIS * 0.6 + Vector((0, 0, 0.4)), scale=1.2)
    key(board, f_end + 4, loc=end + Vector((0, 0, 0.15)), scale=0.0)
    ease(board, "LINEAR", paths=["location"])
    hide_outside(board, f0, f_end + 4)
    # the barrel wave behind her, its lip curling forward over her head; it crashes as she lands
    barrel = inst(T["barrel"], "SU_Barrel")
    barrel.rotation_euler = (0, 0, yaw_of(X_AXIS))
    behind = X_AXIS * 5.0
    key(barrel, f0 - 1, loc=start - behind, scale=(0.8, 0.8, 0.0))
    key(barrel, f0 + 6, loc=start - behind + X_AXIS * 0.8, scale=(1.0, 1.0, 1.1))
    key(barrel, f0 + 8, scale=(1.0, 1.0, 1.0))
    key(barrel, f_end - 2, loc=end - behind - X_AXIS * 0.4, scale=(1.0, 1.0, 1.0))
    key(barrel, f_end + 3, loc=end - behind + X_AXIS * 1.6, scale=(1.08, 1.08, 0.55))
    key(barrel, f_end + 10, loc=end - behind + X_AXIS * 2.4, scale=(1.12, 1.12, 0.0))
    ease(barrel, "QUAD", "EASE_OUT")
    hide_outside(barrel, f0, f_end + 10)
    for fr in range(f0 + 2, f_end + 1):
        g = ground(fr)
        # spray streaming off the lip, drops flung forward from it
        for s in (-1, 1):
            at = g + Vector((0.4, s * random.uniform(0.6, 2.2), random.uniform(3.6, 4.4)))
            flying_piece(T["spray"], f"SU_Lip{fr}{s}", at, Vector((random.uniform(3, 7), s * random.uniform(1, 3), random.uniform(-1, 2))), fr, 12, random.uniform(0.8, 1.2))
        for s in (-1, 1):  # the V of wake spreading out behind
            poof(T["foam2" if (s + fr) % 2 else "foam"], f"SU_Wake{fr}{s}", g + Vector((-2.4, s * 2.4, 0.12)), fr, 34, random.uniform(0.85, 1.05), (-1.0, s * 2.6, 0))
        if fr % 2 == 0:
            lobbed(T["drop"], f"SU_Drip{fr}", g + Vector((0.6, random.uniform(-1.6, 1.6), 3.9)), Vector((random.uniform(4, 8), random.uniform(-1, 1), 2)), fr, 22, 1.0)
            # foam churning at the wave's foot
            poof(T["foam" if fr % 4 else "foam2"], f"SU_Churn{fr}", g + Vector((-1.4, random.uniform(-1.8, 1.8), 0.35)), fr, 22, random.uniform(0.9, 1.2), (-1.5, 0, 0.6))
    crown_splash("SUC", end + X_AXIS * 1.2, f_end + 2, 1.4)
    splash("SUS", end + X_AXIS * 1.0 + Vector((0, 0, 1.6)), X_AXIS, f_end + 2, 0.8)
    for i in range(6):
        a = random.uniform(-1.2, 1.2)
        poof(T["foam" if i % 2 else "foam2"], f"SU_Crash{i}", end + Vector((1.8 + random.uniform(0, 1.5), a * 1.6, 0.4)), f_end + 3 + i, 30, random.uniform(0.9, 1.2), (1.4, a, 0.6))
    pop_light("SU_Light", end + Vector((1, 0, 2)), f_end + 2, 900, 16)
    # hasted: she glides on round a loop back to the start, skating on a stream of water
    f_haste = f_end + 6
    f_stop = f_haste + 90
    centre, rx, ry = base + Vector((-3, 0, 0)), 6.0, 3.6
    path = lambda t: centre + Vector((math.cos(-math.pi * t) * rx, math.sin(-math.pi * t) * ry, 0))
    for fr in range(f_haste, f_stop + 1, 3):
        t = (fr - f_haste) / (f_stop - f_haste)
        p = path(t)
        tangent = (path(min(t + 0.01, 1)) - path(max(t - 0.01, 0))).normalized()
        lean = tangent * 0.28
        key(m, fr, loc=p + Vector((0, 0, rest.z)), rot=(-lean.y, lean.x, 0))
    key(m, f_stop + 6, loc=start + Vector((0, 0, rest.z)) - X_AXIS * 0.3, rot=(0, 0, 0), scale=(1.06, 1.06, 0.92))
    key(m, f_stop + 12, scale=1.0)
    ease(m, "LINEAR", paths=["location", "rotation"])
    for fr in range(f_haste, f_stop):
        t = (fr - f_haste) / (f_stop - f_haste)
        p = path(t)
        tangent = (path(min(t + 0.01, 1)) - path(max(t - 0.01, 0))).normalized()
        side = tangent.cross(Vector((0, 0, 1)))
        # the stream under her: flat streaks of water laid along her path, thinning away
        sl = inst(T["drop"], f"SU_Stream{fr}")
        sl.location = p + Vector((0, 0, 0.1))
        sl.rotation_euler = (0, 0, yaw_of(-tangent))
        key(sl, fr - 1, scale=0.0)
        key(sl, fr, scale=(2.4, 2.6, 0.35))
        key(sl, fr + 28, scale=(0.2, 1.6, 0.1))
        key(sl, fr + 30, scale=0.0)
        ease(sl, "QUAD", "EASE_IN")
        hide_outside(sl, fr, fr + 30)
        # water streaming back off her shoulders
        if fr % 2 == 0:
            for s in (-1, 1):
                at = p + side * s * 0.7 + Vector((0, 0, random.uniform(2.4, 3.6)))
                flying_piece(T["spray"], f"SU_Streamer{fr}{s}", at, -tangent * random.uniform(5, 8) + side * s * 0.8 + Vector((0, 0, 0.4)), fr, 14, random.uniform(0.9, 1.2))
        if fr % 12 == 0:
            crown_splash(f"SUF{fr}", p - tangent * 0.4, fr, 0.5, life=14, drops=False)
            debris(f"SUF{fr}", p + Vector((0, 0, 0.3)), -tangent, fr, 4, "drop", cone=60, speed=(2, 4), up=(3, 5), size=(0.8, 1.0))



# ======================================================================= 4. Riptide Bubble (Q)
RIPTIDE_RADIUS = 4.0


def riptide_bubble(base):
    """Cast at the cursor: a geyser bursts out of the ground there and falls back into a dome of water,
    currents winding up its sides, a thick ring of foam round its foot, bubbles rising inside. Enemy
    shots striking it burst in crowns of water on its surface and are swallowed. When it ends it
    bursts from within: billows, a crown, drops raining down."""
    maren("Maren_Bubble", base + Vector((-9, 0, 0)))
    dummy("Dummy_Bubble", base + Vector((9, 0, 0)))
    centre = base + Vector((-1, 0, 0))
    R = RIPTIDE_RADIUS
    hand = base + Vector((-8.1, 0, HAND_Z))
    f_cast, f_up, f_end = 10, 15, 220
    # the cast: she points; a streak of water shoots to the spot
    impact_flash("RB_Cast", hand, f_cast, 0.8)
    flying_piece(T["spray"], "RB_Shot", hand, (centre + Vector((0, 0, 0.5)) - hand) / (5 / TIME), f_cast, 5, 1.4)
    # the geyser, collapsing into the dome
    geyser = inst(T["column"], "RB_Geyser")
    geyser.location = centre
    key(geyser, f_up - 1, scale=(0.9, 0.9, 0.0))
    key(geyser, f_up + 5, scale=(1.1, 1.1, 1.7))
    key(geyser, f_up + 13, scale=(1.6, 1.6, 0.0))
    ease(geyser, "QUAD", "EASE_OUT")
    hide_outside(geyser, f_up, f_up + 13)
    crown_splash("RBUp", centre, f_up, 1.4, life=18)
    pop_light("RB_UpLight", centre + Vector((0, 0, 2)), f_up, 900, 16)
    # the dome: shell, currents (turning), foam ring
    dome = empty("RB_Dome")
    dome.location = centre
    key(dome, f_up + 4, scale=(0.1 * R, 0.1 * R, 0.0))
    key(dome, f_up + 11, scale=(1.12 * R, 1.12 * R, 1.25 * R))
    key(dome, f_up + 16, scale=(R, R, R))
    hits = (55, 95, 135)
    for h in hits:
        key(dome, h - 1, scale=(R, R, R))
        key(dome, h + 2, scale=(R * 0.95, R * 1.04, R * 1.06))
        key(dome, h + 8, scale=(R, R, R))
    key(dome, f_end, scale=(R, R, R))
    key(dome, f_end + 4, scale=(1.15 * R, 1.15 * R, 1.2 * R))
    key(dome, f_end + 6, scale=0.0)
    ease(dome, "QUAD", "EASE_OUT")
    spin = empty("RB_Spin")
    spin.parent = dome
    key(spin, f_up, rot=(0, 0, 0))
    key(spin, f_end + 6, rot=(0, 0, (f_end - f_up) / TIME * math.tau * 0.35))
    ease(spin, "LINEAR")
    shell = inst(T["dome_shell"], "RB_Shell")
    shell.parent = dome
    for k in range(3):
        stream = inst(T[f"dome_stream{k}"], f"RB_Stream{k}")
        stream.parent = spin
        hide_outside(stream, f_up + 4, f_end + 6)
    foam_ring = inst(T["dome_foam"], "RB_Foam")
    foam_ring.parent = spin
    for ob in (shell, foam_ring):
        hide_outside(ob, f_up + 4, f_end + 6)
    for i in range(3):
        g = inst(T["glint"], f"RB_Glint{i}")
        g.parent = dome
        a = math.radians(125 + i * 13)
        g.location = (math.cos(a) * 0.55, -0.62, math.sin(a) * 0.55 * DOME_SQUASH + 0.25)
        g.scale = (1.4, 1.4, 1.4)
        hide_outside(g, f_up + 8, f_end + 4)
    # bubbles rising inside
    for fr in range(f_up + 12, f_end, 6):
        a = random.uniform(0, math.tau)
        at = centre + Vector((math.cos(a) * R * 0.55, math.sin(a) * R * 0.55, 0.3))
        flying_piece(T["mote"], f"RB_Rise{fr}", at, Vector((0, 0, random.uniform(2, 3.2))), fr, 30, random.uniform(0.9, 1.3))
    # enemy shots striking it: a crown of water bursts out of the surface where each lands
    src = base + Vector((9, 0, HAND_Z))
    for k, h in enumerate(hits):
        contact = centre + Vector((R * 0.96, 0, HAND_Z * 0.85))
        shot = inst(T["enemy_shot"], f"RB_Shot{k}")
        key(shot, h - 14, loc=src, scale=0.8)
        key(shot, h, loc=contact, scale=1.0)
        key(shot, h + 4, loc=contact - X_AXIS * 0.6, scale=0.0)
        ease(shot, "LINEAR")
        hide_outside(shot, h - 14, h + 4)
        crown_splash(f"RBHit{k}", contact, h, 0.55, life=16, axis=X_AXIS)
        impact_flash(f"RB_HitFlash{k}", contact, h, 1.2)
        debris(f"RBH{k}", contact, X_AXIS, h, 6, "drop", cone=70, speed=(3, 6), up=(3, 6))
        pop_light(f"RB_Hit{k}", contact, h, 400)
    # the burst
    top = centre + Vector((0, 0, R * DOME_SQUASH * 0.6))
    impact_flash("RB_Burst", top, f_end + 4, 2.6)
    crown_splash("RBEnd", centre, f_end + 4, R * 0.45, life=22)
    for i in range(10):
        a = i / 10 * math.tau
        out = Vector((math.cos(a), math.sin(a), 0))
        billow(f"RB_Billow{i}", T[f"billow_{'w' if i % 2 else 'b'}{i % 3}"], centre + Vector((0, 0, 1.0)), centre + out * R * 0.9 + Vector((0, 0, 0.6 + (i % 3) * 0.8)), f_end + 4, 7, 26, random.uniform(0.7, 0.95), out * 1.2 + Vector((0, 0, 0.6)))
    debris("RBE", top, X_AXIS, f_end + 4, 16, "drop", speed=(4, 8), up=(5, 9))
    burst("RBE", top, X_AXIS, f_end + 4, 10, "spray", cone=180, speed=(10, 16), lift=(0, 1))

# ======================================================================= 5. Whirlpool (E)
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


def whirlpool(base):
    """A vortex of water opens in the ground and spins up over 0.75s (a basin darkening to its eye,
    thick foam arms winding in, a rolling foam rim, debris spiralling down). It drags the enemies to
    its centre, collapses to a point with suction lines rushing in, then erupts: a white-hot flash,
    a column of billowing water and foam mushrooming up, jets of water, a ring of foam billows rolling
    out along the ground. The enemies are thrown up and land stunned for 1.2s while the water rains
    back down."""
    maren("Maren_Pool", base + Vector((-8, 0, 0)))
    c = base + Vector((2.5, 0, 0))
    up = lambda z: Vector((0, 0, z))
    dms = []
    for name, off in (("A", (3.6, 2.0)), ("B", (-2.6, -2.8))):
        d, dm = dummy("Dummy_Pool" + name, c + Vector((off[0], off[1], 0)))
        hold(d, 1)
        dms.append((d, dm))
    f0 = 20
    f_pull = f0 + round(0.75 * TIME)
    f_boom = f_pull + 16
    f_stun = f_boom + round(1.2 * TIME)
    # the vortex
    pool = empty("WP_Pool")
    pool.location = c + up(0.02)
    key(pool, f0, scale=(0.15, 0.15, 0.0))
    key(pool, f0 + 9, scale=(1.08, 1.08, 1.25))
    key(pool, f0 + 14, scale=(1.0, 1.0, 1.0))
    key(pool, f_pull + 4, scale=(1.0, 1.0, 1.0))
    key(pool, f_boom - 1, scale=(0.2, 0.2, 0.5))
    ease(pool, "QUAD", "EASE_OUT", paths=["scale"])
    for fr in range(f0, f_boom + 1, 2):  # spinning faster and faster
        t = (fr - f0) / (f_boom - f0)
        key(pool, fr, rot=(0, 0, -math.tau * 3.2 * t * t))
    ease(pool, "LINEAR", paths=["rotation"])
    for name in ["basin", "rim_foam"] + [f"vortex_arm{k}" for k in range(4)]:
        p = inst(T[name], "WP_" + name)
        p.parent = pool
        hide_outside(p, f0, f_boom - 1)
    # foam, bubbles and drops drawn round and down into the eye
    for i in range(18):
        f_in = f0 + 4 + i * 2
        life = random.randint(22, 34)
        r0, a0 = random.uniform(3.4, 4.6), random.uniform(0, math.tau)
        template = ("foam", "foam2", "mote", "drop")[i % 4]
        ob = inst(T[template], f"WP_Swirl{i}")
        size = {"foam": 0.5, "foam2": 0.5, "mote": 1.1, "drop": 1.2}[template]
        key(ob, f_in - 1, scale=0.0)
        for s in range(7):
            t = s / 6
            r = r0 * (1 - t) + 0.3 * t
            a = a0 - 1.4 * math.tau * t
            key(ob, f_in + round(life * t), loc=c + Vector((math.cos(a) * r, math.sin(a) * r, basin_z(r) + 0.35)), rot=(0, 0, a), scale=size * (1 - t ** 3))
        ease(ob, "LINEAR")
        hide_outside(ob, f_in, f_in + life)
    lt = light("WP_Glow", (0.4, 0.8, 1.0), location=c + up(1.5))
    key_light(lt, ((f0, 0), (f0 + 10, 300), (f_boom - 1, 700), (f_boom, 0)))
    # the collapse: suction lines rushing in to the centre
    for i in range(18):
        a = i / 18 * math.tau + random.uniform(-0.1, 0.1)
        fr = f_pull + 3 + random.randint(0, 9)
        life = random.randint(7, 10)
        start = c + Vector((math.cos(a), math.sin(a), 0)) * random.uniform(5.5, 7.5) + up(random.uniform(0.5, 2.8))
        flying_piece(T["spray"], f"WP_Suck{i}", start, (c + up(1.4) - start) / (life / TIME), fr, life, random.uniform(1.3, 1.8))
    # the pull, then the enemies thrown up by the blast, landing stunned
    for k, (d, dm) in enumerate(dms):
        rest = Vector(d.location)
        rel = rest - Vector((c.x, c.y, rest.z))
        r0, a0 = rel.length, math.atan2(rel.y, rel.x)
        key(d, f_pull, loc=rest, rot=(0, 0, 0))
        steps = 6
        span = f_boom - 2 - f_pull
        for s in range(1, steps + 1):
            t = s / steps
            r = r0 * (1 - t) + 1.0 * t
            a = a0 - math.radians(170) * t
            lean = 0.35 * math.sin(math.pi * t)
            at = Vector((c.x + math.cos(a) * r, c.y + math.sin(a) * r, rest.z + 0.4 * math.sin(math.pi * t)))
            fr = f_pull + round(t * span)
            key(d, fr, loc=at, rot=(-math.sin(a) * lean, math.cos(a) * lean, -math.tau * 0.8 * t))
            if s < steps:
                flying_piece(T["spray"], f"WP_Drag{k}{s}", at + up(1.2), Vector((-math.sin(a), math.cos(a), 0.3)) * 6, fr, 12, 1.1)
                poof(T["foam"], f"WP_DragFoam{k}{s}", Vector((at.x, at.y, 0.5)), fr, 20, 0.6)
        held = Vector(d.location)
        away = Vector((held.x - c.x, held.y - c.y, 0)).normalized()
        key(d, f_boom, loc=held)
        for s in range(2, 23, 2):  # a real arc: up 4 studs and out
            t = s / 22
            key(d, f_boom + s, loc=held + away * 3.4 * t + up(16 * t * (1 - t)))
        key(d, f_boom + 9, rot=(-away.y * 1.1, away.x * 1.1, -math.tau * 0.8 - 1.0))
        key(d, f_boom + 22, rot=(-away.y * 0.2, away.x * 0.2, -math.tau * 0.8 - 1.6))
        key(d, f_boom + 27, rot=(0, 0, -math.tau * 0.8 - 1.6))
        landed = held + away * 3.4
        key(d, 205, loc=landed, rot=(0, 0, -math.tau * 0.8 - 1.6))
        key(d, 230, loc=rest, rot=(0, 0, -math.tau))
        ease(d, "QUAD", "EASE_OUT")
        ease(d, "LINEAR", paths=["location"])
        flash_dummy(dm, f_pull)
        stun_bubbles(f"WP{k}", Vector((landed.x, landed.y, 0)), f_boom + 20, f_stun)
        poof(T["foam2"], f"WP_Land{k}", Vector((landed.x, landed.y, 0.4)), f_boom + 22, 24, 1.0, (0, 0, 0.6))
    # the blast: a white-hot core and impact frames
    core = inst(T["core"], "WP_Core")
    core.location = c + up(1.8)
    key(core, f_boom - 6, scale=0.0)
    key(core, f_boom - 1, scale=0.45)
    key(core, f_boom + 2, scale=2.8)
    key(core, f_boom + 5, scale=3.5)
    key(core, f_boom + 8, scale=0.0)
    ease(core, "QUAD", "EASE_OUT")
    hide_outside(core, f_boom - 6, f_boom + 8)
    impact_flash("WP_Boom", c + up(2.2), f_boom, 4.8)
    impact_flash("WP_Boom2", c + up(4.0), f_boom + 3, 3.4)
    # a column of billowing water and foam, mushrooming at the top
    for i in range(18):
        t = i / 17
        a = random.uniform(0, math.tau)
        spread = (0.6 + 1.6 * t * t) * random.uniform(0.6, 1.0)
        end = c + Vector((math.cos(a) * spread, math.sin(a) * spread, 1.2 + 8.0 * t))
        tpl = T[f"billow_{'w' if t > 0.55 or i % 3 == 0 else 'b'}{i % 3}"]
        billow(f"WP_Col{i}", tpl, c + up(1.0), end, f_boom + round(t * 5), 6 + round(5 * t), random.randint(48, 62), (1.2 + 1.1 * t) * random.uniform(0.9, 1.1), (math.cos(a) * 0.8, math.sin(a) * 0.8, 1.5))
    for i in range(7):
        a = i / 7 * math.tau + random.uniform(-0.2, 0.2)
        end = c + Vector((math.cos(a) * 3.0, math.sin(a) * 3.0, 9.0 + random.uniform(-0.6, 0.6)))
        billow(f"WP_Cap{i}", T[f"billow_w{i % 3}"], c + up(6.0), end, f_boom + 5, 10, random.randint(46, 56), random.uniform(1.6, 2.0), (math.cos(a) * 1.6, math.sin(a) * 1.6, 1.0))
    # the ground shock: rings of billows rolling out along the floor
    for rank, (count, reach, f1, tag, size) in enumerate(((26, 6.6, f_boom + 1, "w", 1.25), (16, 4.2, f_boom + 3, "b", 1.05))):
        for i in range(count):
            a = (i + random.uniform(-0.35, 0.35)) / count * math.tau
            d = Vector((math.cos(a), math.sin(a), 0))
            r = reach + random.uniform(-0.7, 0.7)
            billow(f"WP_Ring{rank}{i}", T[f"billow_{tag}{i % 3}"], c + d * 1.0 + up(0.5), c + d * r + up(random.uniform(0.5, 1.2)), f1 + random.randint(0, 2), random.randint(8, 12), random.randint(24, 36), size * random.uniform(0.8, 1.3), d * 1.4 + up(0.4))
    # jets of water and spray streaks thrown out, drops lobbed high
    for i in range(16):
        flying_piece(T["jet"], f"WP_Jet{i}", c + up(1.5), cone_dir(X_AXIS, 180, (0.25, 1.4)) * random.uniform(24, 34), f_boom + random.randint(0, 2), random.randint(14, 20), random.uniform(1.0, 1.4))
    burst("WPB", c + up(2.0), X_AXIS, f_boom, 22, "spray", cone=180, speed=(20, 32), lift=(-0.1, 1.0), size=(1.4, 2.0))
    debris("WPB", c + up(3.0), X_AXIS, f_boom + 2, 26, "drop", speed=(6, 12), up=(8, 14), size=(1.0, 1.6), life=(30, 42))
    pop_light("WP_Pop", c + up(3.0), f_boom, 3500, 22)
    lt = light("WP_Column", (0.5, 0.85, 1.0), location=c + up(5.0))
    key_light(lt, ((f_boom, 0), (f_boom + 4, 900), (f_boom + 50, 0)))
    # the water rains back down; the ground left shimmering wet
    for i in range(20):
        a, r = random.uniform(0, math.tau), random.uniform(0.5, 5.5)
        land = c + Vector((math.cos(a) * r, math.sin(a) * r, 0.1))
        flying_piece(T["drop"], f"WP_Rain{i}", land + up(9), up(-540 / 14), f_boom + 20 + random.randint(0, 24), 14, 1.2)
    wet = inst(T["wet2"], "WP_Wet")
    wet.location = c + up(0.04)
    key(wet, f_boom + 1, scale=(1.5, 1.5, 1.0))
    key(wet, f_boom + 12, scale=(6.8, 6.8, 1.0))
    ease(wet, "QUAD", "EASE_OUT")
    wm = T["wet2"].data.materials[0]
    key_value(wm, "Fade", ((f_boom + 1, 0.0), (f_boom + 6, 1.0), (f_boom + 50, 0.7), (f_boom + 100, 0.0)), "QUAD")
    w = wm.node_tree.nodes["Caustic"].inputs["W"]
    for f, v in ((f_boom, 0.0), (f_boom + 100, 2.0)):
        w.default_value = v
        w.keyframe_insert("default_value", frame=f)
    hide_outside(wet, f_boom + 1, f_boom + 100)


# ======================================================================= 6. High Tide (R)
def high_tide(base):
    """Three ropes of water spiral up round her into a great orb overhead, swelling; she brings it down
    on herself and it explodes: a crown of water, a flower of breaking waves curling outward, a
    shock of spray. Geysers burst under the enemies and fling them back; the ground is left
    shimmering wet; the water thrown up rains back down, and a cleansing shower washes the ally's
    ailment away."""
    m = maren("Maren_Tide", base)
    _, a_mat = ally("Ally_Tide", base + Vector((4.0, 3.0, 0)))
    dms = []
    for name, off in (("A", (-5.5, -3.0)), ("B", (6.0, -4.0))):
        d, dm = dummy("Dummy_Tide" + name, base + Vector((off[0], off[1], 0)))
        hold(d, 1)
        dms.append((d, dm, off))
    f0, f_burst = 34, 64
    rest = Vector(m.location)
    hold(m, 1)
    key(m, f0, loc=rest, scale=1.0)
    key(m, f_burst - 7, loc=rest + Vector((0, 0, 0.9)), scale=(0.9, 0.9, 1.14))
    key(m, f_burst, loc=rest, scale=(1.18, 1.18, 0.8))
    key(m, f_burst + 6, scale=1.0)
    ease(m, "QUAD", "EASE_OUT")
    # the ropes of water spiralling up into the orb
    ropes = empty("HT_Ropes")
    ropes.location = base + Vector((0, 0, 0.05))
    key(ropes, f0, rot=(0, 0, 0), scale=(1.0, 1.0, 0.0))
    key(ropes, f0 + 12, scale=(1.0, 1.0, 1.0))
    key(ropes, f_burst - 9, rot=(0, 0, math.tau * 1.2), scale=(1.0, 1.0, 1.0))
    key(ropes, f_burst - 5, scale=(0.0, 0.0, 1.0))
    ease(ropes, "QUAD", "EASE_OUT")
    for k in range(3):
        r = inst(T[f"rope{k}"], f"HT_Rope{k}")
        r.parent = ropes
        hide_outside(r, f0, f_burst - 5)
    orb_at = base + Vector((0, 0, 7.4))
    orb = inst(T["orb_w"], "HT_Orb")
    key(orb, f0 + 6, loc=orb_at, scale=0.0)
    for s, fr in enumerate(range(f0 + 8, f_burst - 6, 3)):
        size = 0.4 + 1.1 * (fr - f0) / (f_burst - f0)
        wob = 0.07 * math.sin(s * 2.1)
        key(orb, fr, loc=orb_at, scale=(size * (1 + wob), size * (1 - wob), size * (1 - wob)))
    key(orb, f_burst - 5, loc=orb_at + Vector((0, 0, 0.5)), scale=(1.45, 1.45, 1.45))
    key(orb, f_burst - 1, loc=base + Vector((0, 0, 2.0)), scale=(1.1, 1.1, 1.8))
    key(orb, f_burst, loc=base + Vector((0, 0, 1.0)), scale=(1.9, 1.9, 0.7))
    ease(orb, "QUAD", "EASE_IN", paths=["location"])
    ease(orb, "QUAD", "EASE_OUT", paths=["scale"])
    hide_outside(orb, f0 + 6, f_burst)
    g = inst(T["glint"], "HT_OrbGlint")
    g.parent = orb
    g.location = (-0.38, -0.55, 0.5)
    g.scale = (2.0, 2.0, 2.0)
    hide_outside(g, f0 + 6, f_burst - 1)
    cast_gather("HT", orb_at, f0 + 6, f_burst - 6, "mote", 20, 3.2)
    lt = light("HT_OrbLight", (0.45, 0.85, 1.0), orb)
    key_light(lt, ((f0 + 5, 0), (f0 + 8, 200), (f_burst - 6, 700), (f_burst, 700), (f_burst + 1, 0)))
    # the ally's ailment: a dark smudge over them
    smudge = inst(T["smudge"], "HT_Ailment")
    smudge.location = base + Vector((4.0, 3.0, 5.0))
    f_clean = f_burst + 12
    key(smudge, 1, scale=1.0)
    for f in range(10, f_clean, 8):
        key(smudge, f, scale=(1.0 + 0.08 * math.sin(f), 1.0, 1.0 - 0.06 * math.sin(f)))
    key(smudge, f_clean, scale=1.0)
    key(smudge, f_clean + 8, loc=base + Vector((4.0, 3.0, 3.0)), scale=(0.5, 0.5, 1.6))
    key(smudge, f_clean + 14, loc=base + Vector((4.0, 3.0, 1.0)), scale=0.0)
    ease(smudge, "QUAD", "EASE_IN")
    hide_outside(smudge, 1, f_clean + 14)
    # the explosion
    impact_flash("HT_Impact", base + Vector((0, 0, 2.5)), f_burst, 3.4)
    crown_splash("HTC", base, f_burst, 2.6, life=26)
    for rank, (count, f1, reach, size) in enumerate(((8, f_burst, 7.6, 1.0), (8, f_burst + 5, 5.4, 0.75))):
        for k in range(count):  # a flower of breaking waves racing outward, curling over as they go
            rz = (k + 0.5 * rank) / count * math.tau
            out = Vector((-math.sin(rz), math.cos(rz), 0))
            p = inst(T["petal"], f"HT_Petal{rank}{k}")
            p.rotation_euler = (0, 0, rz)
            key(p, f1, loc=base + out * 1.0 + Vector((0, 0, 0.02)), scale=(0.35 * size, 0.6 * size, 0.3 * size))
            key(p, f1 + 7, loc=base + out * reach * 0.55 + Vector((0, 0, 0.02)), scale=(0.75 * size, 1.0 * size, 1.5 * size))
            key(p, f1 + 15, loc=base + out * reach * 0.9 + Vector((0, 0, 0.02)), scale=(1.0 * size, 1.0 * size, 1.15 * size))
            key(p, f1 + 22, loc=base + out * reach + Vector((0, 0, 0.02)), scale=(1.1 * size, 0.9 * size, 0.0))
            ease(p, "QUAD", "EASE_OUT")
            hide_outside(p, f1, f1 + 22)
    shock = inst(T["dome"], "HT_Shock")
    shock.location = base
    key(shock, f_burst, scale=(1.0, 1.0, 0.6))
    key(shock, f_burst + 10, scale=(8.0, 8.0, 2.6))
    key(shock, f_burst + 13, scale=(8.6, 8.6, 0.0))
    ease(shock, "QUAD", "EASE_OUT")
    hide_outside(shock, f_burst, f_burst + 13)
    burst("HT", base + Vector((0, 0, 1.2)), X_AXIS, f_burst, 22, "spray", cone=180, speed=(18, 28), lift=(0.1, 1.2))
    pop_light("HT_Light", base + Vector((0, 0, 3)), f_burst, 3000, 22)
    # the ground left shimmering wet over the whole circle
    wet = inst(T["wet"], "HT_Wet")
    wet.location = base + Vector((0, 0, 0.04))
    key(wet, f_burst + 2, scale=(2.0, 2.0, 1.0))
    key(wet, f_burst + 14, scale=(8.6, 8.6, 1.0))
    ease(wet, "QUAD", "EASE_OUT")
    wm = T["wet"].data.materials[0]
    key_value(wm, "Fade", ((f_burst + 2, 0.0), (f_burst + 8, 1.0), (f_burst + 60, 0.7), (f_burst + 110, 0.0)), "QUAD")
    w = wm.node_tree.nodes["Caustic"].inputs["W"]
    for f, v in ((f_burst, 0.0), (f_burst + 110, 2.2)):
        w.default_value = v
        w.keyframe_insert("default_value", frame=f)
    hide_outside(wet, f_burst + 2, f_burst + 110)
    # geysers under the enemies fling them back; smaller ones burst round the edge
    spots = [(Vector((off[0], off[1], 0)), True) for _, _, off in dms]
    for i in range(5):
        a = math.radians(30 + i * 72)
        spots.append((Vector((math.cos(a) * 7.4, math.sin(a) * 7.4, 0)), False))
    for k, (off, under) in enumerate(spots):
        f_g = f_burst + 9 + (0 if under else random.randint(2, 7))
        size = 0.75 if under else 0.5
        gy = inst(T["column"], f"HT_Geyser{k}")
        gy.location = base + off
        key(gy, f_g - 1, scale=(size, size, 0.0))
        key(gy, f_g + 4, scale=(size * 1.1, size * 1.1, size * 1.6))
        key(gy, f_g + 14, scale=(size, size, size * 1.3))
        key(gy, f_g + 22, scale=(size * 0.4, size * 0.4, 0.0))
        ease(gy, "QUAD", "EASE_OUT")
        hide_outside(gy, f_g, f_g + 22)
        crown_splash(f"HTG{k}", base + off, f_g, size * 1.3, life=18)
    for d, dm, off in dms:
        rest_d = Vector(d.location)
        away = Vector((off[0], off[1], 0)).normalized()
        f_hit = f_burst + 9
        flash_dummy(dm, f_hit)
        key(d, f_hit, loc=rest_d, rot=(0, 0, 0))
        key(d, f_hit + 7, loc=rest_d + away * 1.6 + Vector((0, 0, 2.4)), rot=(-away.y * 0.7, away.x * 0.7, 0))
        key(d, f_hit + 16, loc=rest_d + away * 3.0, rot=(-away.y * 0.2, away.x * 0.2, 0))
        key(d, f_hit + 22, loc=rest_d + away * 3.0, rot=(0, 0, 0))
        key(d, 200, loc=rest_d + away * 3.0)
        key(d, 225, loc=rest_d)
        ease(d, "QUAD", "EASE_OUT")
    # the water thrown up rains back down across the circle
    for i in range(26):
        a, r = random.uniform(0, math.tau), random.uniform(1.5, 8)
        land = base + Vector((math.cos(a) * r, math.sin(a) * r, 0.1))
        fr = f_burst + 14 + random.randint(0, 22)
        flying_piece(T["drop"], f"HT_Rain{i}", land + Vector((0, 0, 9)), Vector((0, 0, -540 / 14)), fr, 14, 1.2)
    # the cleansing shower over the ally, washing the ailment down and away
    ground = base + Vector((4.0, 3.0, 0))
    for i, fr in enumerate(range(f_clean - 4, f_clean + 14)):
        at = ground + Vector((random.uniform(-0.8, 0.8), random.uniform(-0.8, 0.8), 9.0))
        flying_piece(T["spray"], f"HT_Shower{i}", at, Vector((0, 0, -40)), fr, 12, random.uniform(1.0, 1.4))
    crown_splash("HTS", ground, f_clean + 8, 0.9, life=18)
    for i in range(3):
        lobbed(T["smudge"], f"HT_Drip{i}", ground + Vector((random.uniform(-0.6, 0.6), random.uniform(-0.6, 0.6), 4.2)), Vector((random.uniform(-1, 1), random.uniform(-1, 1), 0)), f_clean + 6, 16, 0.5)
    heal_burst("HTH", ground, f_clean + 14)
    for i in range(12):
        a = i / 12 * math.tau
        flying_piece(T["glint"], f"HT_Clean{i}", ground + Vector((0, 0, 3.0)), Vector((math.cos(a) * 5, math.sin(a) * 5, random.uniform(0, 3))), f_clean + 14, 16, 2.2)


# ======================================================================= build all stations
tide_orb(STATIONS["Tide Orb"])
undertow(STATIONS["Undertow"])
surf(STATIONS["Surf"])
riptide_bubble(STATIONS["Riptide Bubble"])
whirlpool(STATIONS["Whirlpool"])
high_tide(STATIONS["High Tide"])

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
    camera("Cam_" + name.replace(" ", ""), at + Vector((0, -20, 22)), at + Vector((0, 0, 1.5)), 40)
sc.camera = overview

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "maren_kit.blend"))
print("SAVED")

if STILLS:
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.resolution_percentage = 60
    for f in (36, 64, 80):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, "stills", f"overview_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
