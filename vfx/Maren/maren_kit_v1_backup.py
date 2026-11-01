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


def wave_mesh(radius, arc_deg, height, steps, width=1.0, closed=False):
    """A wave crest swept round an arc of `arc_deg` degrees centred on +Y (or a whole ring), `radius`
    studs out, curling outward; an open arc tapers away at both ends."""
    bm = bmesh.new()
    half = math.radians(arc_deg) / 2
    rings = []
    count = steps if closed else steps + 1
    for i in range(count):
        s = i / steps
        a = math.pi / 2 - half + 2 * half * s
        taper = 1.0 if closed else math.sin(math.pi * s) ** 0.5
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


def splash(tag, at, direction, f, size=1.0, dummy_mat=None):
    """Water striking something: an impact frame, a crown of drops thrown up, spray streaks, a ring of
    water, and foam."""
    impact_flash(tag + "_Impact", at, f, 1.0 * size)
    debris(tag + "D", at, direction, f, round(10 * size), "drop", cone=120, speed=(3, 7), up=(4, 8), size=(0.9 * size, 1.4 * size))
    burst(tag, at, direction, f, round(7 * size), "spray", cone=70, speed=(10, 18), size=(0.8 * size, 1.2 * size))
    ring_pulse(T["ring_w"], tag + "_Ring", at, f, 14, 0.3, 2.2 * size, flat=False, rot=(0, math.radians(55), 0))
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
def undertow(base):
    """A 0.5s cast drawing water into her hands, then a curling wave sweeps out across the cone: it
    pushes the enemy back and heals the ally it washes over."""
    m = maren("Maren_Undertow", base + Vector((-8, 0, 0)))
    origin = base + Vector((-8, 0, 0))
    hand = origin + Vector((0.9, 0, HAND_Z))
    _, dm = dummy("Dummy_Undertow", base + Vector((-1.5, -1.6, 0)))
    ally("Ally_Undertow", base + Vector((-2.5, 2.4, 0)))
    f_cast, f_rel = 20, 50
    cast_gather("UT", hand, f_cast, f_rel, "mote", 16, 2.4)
    swirl = inst(T["wave_small"], "UT_Gather")
    swirl.location = hand + Vector((0, 0, -0.6))
    key(swirl, f_cast, rot=(0, 0, 0), scale=0.2)
    key(swirl, f_rel, rot=(0, 0, math.tau * 1.5), scale=0.9)
    ease(swirl, "QUAD", "EASE_IN")
    hide_outside(swirl, f_cast, f_rel)
    # the wave: a crest arc sweeping out from her, rising then breaking
    wave = inst(T["wave_arc"], "UT_Wave")
    wave.location = origin + Vector((0, 0, 0.02))
    wave.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(wave, f_rel, scale=(0.3, 0.3, 0.4))
    key(wave, f_rel + 8, scale=(1.6, 1.6, 1.25))
    key(wave, f_rel + 18, scale=(2.6, 2.6, 0.9))
    key(wave, f_rel + 24, scale=(2.9, 2.9, 0.0))
    ease(wave, "QUAD", "EASE_OUT")
    hide_outside(wave, f_rel, f_rel + 24)
    for i in range(6):
        a = math.radians(-30 + i * 12)
        d = Matrix.Rotation(a, 3, "Z") @ X_AXIS
        at = origin + d * random.uniform(4, 7) + Vector((0, 0, 0.6))
        poof(T["foam" if i % 2 else "foam2"], f"UT_Foam{i}", at, f_rel + 8 + i, 26, random.uniform(0.7, 1.0), d * 1.5 + Vector((0, 0, 0.6)))
    burst("UT", origin + X_AXIS * 2 + Vector((0, 0, 1)), X_AXIS, f_rel + 4, 12, "spray", cone=35, speed=(14, 22), lift=(0.2, 0.7))
    pop_light("UT_Light", origin + X_AXIS * 4 + Vector((0, 0, 1.5)), f_rel + 6, 600, 18)
    # the enemy is pushed back, the ally healed
    f_wash = f_rel + 10
    flash_dummy(dm, f_wash)
    d = bpy.data.objects["Dummy_Undertow"]
    rest = Vector(d.location)
    key(d, 1, loc=rest)
    key(d, f_wash, loc=rest)
    key(d, f_wash + 10, loc=rest + Vector((2.2, -0.6, 0)))
    key(d, 200, loc=rest + Vector((2.2, -0.6, 0)))
    key(d, 225, loc=rest)
    ease(d, "QUAD", "EASE_OUT")
    debris("UTD", rest + Vector((0, 0, 1.5)), X_AXIS, f_wash, 8, "drop", speed=(3, 6), up=(4, 7))
    heal_burst("UTH", base + Vector((-2.5, 2.4, 0)), f_wash + 2)
    key(m, 1, loc=Vector(m.location))


# ======================================================================= 3. Surf (SPACE)
def surf(base):
    """She rides a wave forward in a spray of foam, then moves faster for a while, water swirling
    round her."""
    start = base + Vector((-9, 0, 0))
    end = base + Vector((3, 0, 0))
    m = maren("Maren_Surf", start)
    rest = Vector(m.location)
    f0, f_end = 30, 48
    key(m, 1, loc=rest, rot=(0, 0, 0))
    key(m, f0, loc=rest, rot=(0, 0, 0))
    key(m, f0 + 3, loc=rest + Vector((0, 0, 0.6)), rot=(0, math.radians(12), 0))
    key(m, f_end - 2, loc=rest + X_AXIS * 11.6 + Vector((0, 0, 0.6)), rot=(0, math.radians(12), 0))
    key(m, f_end, loc=rest + X_AXIS * 12, rot=(0, 0, 0))
    key(m, 200, loc=rest + X_AXIS * 12, rot=(0, 0, 0))
    key(m, 224, loc=rest, rot=(0, 0, 0))
    ease(m, "QUAD", "EASE_OUT")
    # the wave she rides, travelling with her
    ride = inst(T["wave_small"], "SU_Wave")
    ride.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(ride, f0 - 1, loc=start + Vector((-0.6, 0, 0)), scale=0.0)
    key(ride, f0 + 3, loc=start + Vector((-0.3, 0, 0)), scale=(1.4, 1.4, 1.4))
    key(ride, f_end - 2, loc=end - X_AXIS * 0.6, scale=(1.4, 1.4, 1.4))
    key(ride, f_end + 6, loc=end + X_AXIS * 0.8, scale=(1.8, 1.8, 0.0))
    ease(ride, "LINEAR")
    hide_outside(ride, f0, f_end + 6)
    for fr in range(f0 + 1, f_end + 1):
        at = start.lerp(end, (fr - f0) / (f_end - f0)) + Vector((-0.8, random.uniform(-0.8, 0.8), random.uniform(0.3, 1.4)))
        flying_piece(T["spray"], f"SU_Spray{fr}", at, -X_AXIS * 8 + Vector((0, 0, 3)), fr, 10, random.uniform(0.8, 1.2))
    for i, fr in enumerate(range(f0 + 2, f_end + 1, 3)):
        at = start.lerp(end, (fr - f0) / (f_end - f0)) + Vector((-1.2, random.uniform(-0.5, 0.5), 0.4))
        poof(T["foam" if i % 2 else "foam2"], f"SU_Foam{i}", at, fr, 26, random.uniform(0.6, 0.85), (-1.2, random.uniform(-0.6, 0.6), 0.5))
    splash("SUS", end + X_AXIS * 0.8 + Vector((0, 0, 0.6)), X_AXIS, f_end, 0.9)
    # moving faster: water swirling round her
    for k, t in enumerate(("swirl_a", "swirl_b")):
        sw = inst(T[t], f"SU_{t}")
        sw.location = end + Vector((0, 0, 1.0 + k * 1.4))
        key(sw, f_end, rot=(math.radians(90), 0, 0), scale=0.0)
        key(sw, f_end + 4, scale=1.0)
        key(sw, f_end + 90, rot=(math.radians(90), math.tau * 3 * (1 if k == 0 else -1), 0), scale=1.0)
        key(sw, f_end + 96, scale=0.0)
        ease(sw, "LINEAR")
        hide_outside(sw, f_end, f_end + 96)


# ======================================================================= 4. Riptide Bubble (Q)
def riptide_bubble(base):
    """A big bubble of water set down in front of her: enemy shots striking it are swallowed in a
    ripple. (It lasts 5s in play; here it pops early to fit the loop.)"""
    maren("Maren_Bubble", base + Vector((-7, 0, 0)))
    dummy("Dummy_Bubble", base + Vector((8, 0, 0)))
    centre = base + Vector((-2, 0, 0.2))
    r = 3.2
    f0, f1 = 15, 220
    dome = inst(T["dome"], "RB_Dome")
    dome.location = centre
    key(dome, f0 - 1, scale=0.0)
    key(dome, f0 + 6, scale=r * 1.12)
    key(dome, f0 + 10, scale=r)
    hits = (55, 95, 135)
    for h in hits:
        key(dome, h - 1, scale=r)
        key(dome, h + 2, scale=(r * 0.92, r * 1.06, r * 1.04))
        key(dome, h + 7, scale=r)
    key(dome, f1, scale=r)
    key(dome, f1 + 4, scale=r * 1.15)
    key(dome, f1 + 6, scale=0.0)
    ease(dome, "QUAD", "EASE_OUT")
    hide_outside(dome, f0, f1 + 6)
    for i in range(3):
        g = inst(T["glint"], f"RB_Glint{i}")
        g.parent = dome
        g.location = (-0.45 + i * 0.12, -0.55, 0.6 - i * 0.12)
        hide_outside(g, f0, f1 + 4)
    splash("RBP", centre + Vector((0, 0, 0.3)), X_AXIS, f0, 0.9)
    ring_pulse(T["ring_w"], "RB_Base", Vector((centre.x, centre.y, 0.06)), f0, 18, 0.5, r + 0.6)
    for fr in range(f0 + 10, f1, 8):
        a = random.uniform(0, math.tau)
        at = centre + Vector((math.cos(a) * r * 0.8, math.sin(a) * r * 0.8, random.uniform(0, 1)))
        flying_piece(T["mote"], f"RB_Rise{fr}", at, Vector((0, 0, 2)), fr, 26, 0.7)
    for k, h in enumerate(hits):
        src = base + Vector((7, 0, HAND_Z))
        contact = centre + Vector((r, 0, HAND_Z - centre.z))
        shot = inst(T["enemy_shot"], f"RB_Shot{k}")
        key(shot, h - 14, loc=src, scale=0.8)
        key(shot, h, loc=contact, scale=1.0)
        ease(shot, "LINEAR")
        hide_outside(shot, h - 14, h)
        ring_pulse(T["ring_w"], f"RB_Ripple{k}", contact, h, 16, 0.3, 2.4, flat=False, rot=(0, math.radians(90), 0))
        ring_pulse(T["ring_deep"], f"RB_Ripple2{k}", contact, h + 3, 16, 0.3, 1.6, flat=False, rot=(0, math.radians(90), 0))
        debris(f"RBH{k}", contact, -X_AXIS, h, 6, "mote", speed=(2, 4), up=(1, 3), size=(0.7, 1.1))
        pop_light(f"RB_Hit{k}", contact, h, 300)
    debris("RBE", centre + Vector((0, 0, 1)), X_AXIS, f1 + 4, 14, "drop", speed=(4, 8), up=(4, 8))
    burst("RBE", centre + Vector((0, 0, 1)), X_AXIS, f1 + 4, 10, "spray", cone=180, speed=(10, 16), lift=(0, 1))


# ======================================================================= 5. Whirlpool (E)
def whirlpool(base):
    """A whirlpool gathers for 0.75s (spiral arms forming, a rising rim, bubbles drawn in), then sucks
    the enemies to its centre where a spout erupts, and they're stunned for 1.2s."""
    maren("Maren_Pool", base + Vector((-8, 0, 0)))
    c = base + Vector((2.5, 0, 0))
    dms = []
    for name, off in (("A", (3.6, 2.0)), ("B", (-2.6, -2.8))):
        d, dm = dummy("Dummy_Pool" + name, c + Vector((off[0], off[1], 0)))
        hold(d, 1)
        dms.append((d, dm))
    f0, f_pull = 20, 20 + round(0.75 * TIME)
    pool = empty("WP_Pool")
    pool.location = c + Vector((0, 0, 0.04))
    key(pool, f0, rot=(0, 0, 0), scale=0.0)
    key(pool, f0 + 12, scale=1.0)
    key(pool, f_pull + 20, rot=(0, 0, -math.tau * 2.2), scale=0.4)
    key(pool, f_pull + 30, scale=0.0)
    ease(pool, "QUAD", "EASE_OUT", paths=["scale"])
    ease(pool, "QUAD", "EASE_IN", paths=["rotation"])
    for k in range(3):
        s = inst(T[f"spiral{k}"], f"WP_Arm{k}")
        s.parent = pool
        hide_outside(s, f0, f_pull + 30)
    rim = inst(T["wave_ring"], "WP_Rim")
    rim.location = c + Vector((0, 0, 0.02))
    key(rim, f0, rot=(0, 0, 0), scale=(1.1, 1.1, 0.0))
    key(rim, f_pull, rot=(0, 0, -math.tau), scale=(1.05, 1.05, 0.6))
    key(rim, f_pull + 10, scale=(0.4, 0.4, 0.9))
    key(rim, f_pull + 16, scale=(0.1, 0.1, 0.0))
    ease(rim, "QUAD", "EASE_IN")
    hide_outside(rim, f0, f_pull + 16)
    cast_gather("WP", c + Vector((0, 0, 0.6)), f0, f_pull, "mote", 22, 4.4)
    for i in range(8):
        a = i / 8 * math.tau
        at = c + Vector((math.cos(a) * 4.2, math.sin(a) * 4.2, 0.4))
        poof(T["foam" if i % 2 else "foam2"], f"WP_Foam{i}", at, f0 + 4 + i * 3, 40, 0.6, (-math.cos(a) * 3, -math.sin(a) * 3, 0.2))
    ring_pulse(T["ring_deep"], "WP_Edge", c + Vector((0, 0, 0.05)), f0, f_pull - f0, 4.6, 4.4)
    # the pull, the spout, the stun
    for k, (d, dm) in enumerate(dms):
        rest = Vector(d.location)
        to = Vector((c.x, c.y, rest.z)) + (rest - Vector((c.x, c.y, rest.z))).normalized() * 1.0
        key(d, f_pull, loc=rest, rot=(0, 0, 0))
        key(d, f_pull + 10, loc=to, rot=(0, 0, math.tau * 0.5))
        key(d, f_pull + 10 + round(1.2 * TIME), loc=to, rot=(0, 0, math.tau * 0.5))
        key(d, 228, loc=rest, rot=(0, 0, 0))
        ease(d, "QUAD", "EASE_IN")
        flash_dummy(dm, f_pull + 10)
        stun_bubbles(f"WP{k}", Vector((to.x, to.y, 0)), f_pull + 11, f_pull + 11 + round(1.2 * TIME))
    spout = inst(T["column"], "WP_Spout")
    spout.location = c
    key(spout, f_pull + 8, scale=(0.6, 0.6, 0.0))
    key(spout, f_pull + 14, scale=(1.2, 1.2, 1.3))
    key(spout, f_pull + 24, scale=(1.0, 1.0, 1.0))
    key(spout, f_pull + 34, scale=(0.4, 0.4, 0.0))
    ease(spout, "QUAD", "EASE_OUT")
    hide_outside(spout, f_pull + 8, f_pull + 34)
    impact_flash("WP_Impact", c + Vector((0, 0, 2.0)), f_pull + 10, 2.2)
    debris("WPD", c + Vector((0, 0, 3.5)), X_AXIS, f_pull + 14, 16, "drop", speed=(3, 7), up=(5, 9), size=(1.0, 1.5))
    burst("WP", c + Vector((0, 0, 1.0)), X_AXIS, f_pull + 10, 12, "spray", cone=180, speed=(12, 20), lift=(0.4, 1.2))
    pop_light("WP_Light", c + Vector((0, 0, 2)), f_pull + 10, 1000, 18)


# ======================================================================= 6. High Tide (R)
def high_tide(base):
    """Water rises round her, then bursts: a spout erupts, a great ring of wave rolls out across the
    circle knocking enemies back, and the ally inside is washed clean of an ailment."""
    m = maren("Maren_Tide", base)
    _, a_mat = ally("Ally_Tide", base + Vector((4.0, 3.0, 0)))
    dms = []
    for name, off in (("A", (-5.5, -3.0)), ("B", (6.0, -4.0))):
        d, dm = dummy("Dummy_Tide" + name, base + Vector((off[0], off[1], 0)))
        hold(d, 1)
        dms.append((d, dm, off))
    f0, f_burst = 40, 64
    hold(m, 1)
    key(m, f0, loc=Vector(m.location), scale=1.0)
    key(m, f_burst - 2, loc=Vector(m.location) + Vector((0, 0, 0.8)), scale=(0.92, 0.92, 1.12))
    key(m, f_burst + 4, loc=Vector(m.location), scale=1.0)
    ease(m, "QUAD", "EASE_OUT")
    rise = inst(T["wave_small"], "HT_Rise")
    rise.location = base + Vector((0, 0, 0.02))
    key(rise, f0, rot=(0, 0, 0), scale=(0.8, 0.8, 0.0))
    key(rise, f_burst, rot=(0, 0, math.tau * 1.5), scale=(1.3, 1.3, 1.4))
    ease(rise, "QUAD", "EASE_IN")
    hide_outside(rise, f0, f_burst)
    cast_gather("HT", base + Vector((0, 0, 1.5)), f0, f_burst, "mote", 18, 3.5)
    # the ally's ailment: a dark smudge over them, washed away by the tide
    smudge = inst(T["smudge"], "HT_Ailment")
    smudge.location = base + Vector((4.0, 3.0, 5.0))
    key(smudge, 1, scale=1.0)
    for f in range(10, 70, 8):
        key(smudge, f, scale=(1.0 + 0.08 * math.sin(f), 1.0, 1.0 - 0.06 * math.sin(f)))
    key(smudge, 70, scale=1.0)
    key(smudge, 73, scale=1.4)
    key(smudge, 76, scale=0.0)
    ease(smudge, "QUAD", "EASE_OUT")
    hide_outside(smudge, 1, 76)
    # the burst
    spout = inst(T["column"], "HT_Spout")
    spout.location = base
    key(spout, f_burst - 1, scale=(1.0, 1.0, 0.0))
    key(spout, f_burst + 6, scale=(1.6, 1.6, 1.6))
    key(spout, f_burst + 18, scale=(1.3, 1.3, 1.2))
    key(spout, f_burst + 30, scale=(0.5, 0.5, 0.0))
    ease(spout, "QUAD", "EASE_OUT")
    hide_outside(spout, f_burst, f_burst + 30)
    impact_flash("HT_Impact", base + Vector((0, 0, 2.5)), f_burst, 3.0)
    for k, delay in enumerate((0, 6)):
        ring = inst(T["wave_ring"], f"HT_Wave{k}")
        ring.location = base + Vector((0, 0, 0.02))
        key(ring, f_burst + delay, scale=(0.15, 0.15, 0.5))
        key(ring, f_burst + delay + 10, scale=(1.4, 1.4, 1.3))
        key(ring, f_burst + delay + 24, scale=(2.4, 2.4, 0.0))
        ease(ring, "QUAD", "EASE_OUT")
        hide_outside(ring, f_burst + delay, f_burst + delay + 24)
    ring_pulse(T["ring_w"], "HT_Edge", base + Vector((0, 0, 0.06)), f_burst, 24, 0.5, 10.0)
    burst("HT", base + Vector((0, 0, 1.0)), X_AXIS, f_burst, 18, "spray", cone=180, speed=(16, 26), lift=(0.2, 1.0))
    debris("HTD", base + Vector((0, 0, 3.0)), X_AXIS, f_burst + 4, 18, "drop", speed=(4, 9), up=(6, 10), size=(1.0, 1.6))
    for i in range(10):
        a = i / 10 * math.tau
        out = Vector((math.cos(a), math.sin(a), 0))
        poof(T["foam" if i % 2 else "foam2"], f"HT_Foam{i}", base + out * 6.5 + Vector((0, 0, 0.6)), f_burst + 12 + i % 3, 34, random.uniform(0.9, 1.3), out * 1.6 + Vector((0, 0, 0.8)))
    pop_light("HT_Light", base + Vector((0, 0, 3)), f_burst, 2500, 22)
    # enemies knocked back, the ally cleansed
    for d, dm, off in dms:
        rest = Vector(d.location)
        away = Vector((off[0], off[1], 0)).normalized()
        f_hit = f_burst + 8
        flash_dummy(dm, f_hit)
        key(d, f_hit, loc=rest, rot=(0, 0, 0))
        key(d, f_hit + 8, loc=rest + away * 2.6 + Vector((0, 0, 0.6)), rot=(-away.y * 0.4, away.x * 0.4, 0))
        key(d, f_hit + 16, loc=rest + away * 2.8, rot=(0, 0, 0))
        key(d, 200, loc=rest + away * 2.8)
        key(d, 225, loc=rest)
        ease(d, "QUAD", "EASE_OUT")
    ground = base + Vector((4.0, 3.0, 0))
    heal_burst("HTC", ground, 72)
    for i in range(12):
        a = i / 12 * math.tau
        flying_piece(T["glint"], f"HT_Clean{i}", ground + Vector((0, 0, 4.5)), Vector((math.cos(a) * 5, math.sin(a) * 5, random.uniform(0, 3))), 72, 16, 2.2)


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
