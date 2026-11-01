"""Liora's kit as stylised (anime / cartoon) 3D effects, five stations in one scene, for review in
Blender's viewport. Built in the same toon language as Vex's kit (hard colour bands, flickering
ribbon trails, streak bursts), plus outlined cartoon smoke and dust.

    blender -b --factory-startup -P liora_kit.py -- [stills]
Builds liora_kit.blend. With "stills", also renders a few overview frames into stills/.
(The first, plain version of the kit, which LioraMeshes.lua was exported from, is liora_kit_v1.py.)

The timeline runs at TIME frames per real second (2x slow motion at 30 fps) and loops every LOOP
frames. Stations, back row then front:
  Venom Dart (LMB) | Mending Flask (RMB, three charges) | Petrify (E)
  Tumble (R) | Sanctuary (Space)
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
random.seed(5)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "LioraKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.01, 0.014, 0.016, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

# band palettes: white core -> light tint -> main -> dark edge
TOXIC = [(1, 1, 1), (0.86, 1.0, 0.55), (0.5, 0.95, 0.12), (0.12, 0.4, 0.04)]
VENOM = [(1, 1, 1), (0.92, 0.72, 1.0), (0.62, 0.28, 0.92), (0.24, 0.05, 0.4)]
HEAL = [(1, 1, 1), (0.75, 1.0, 0.85), (0.3, 0.95, 0.55), (0.05, 0.4, 0.2)]
GLASS = [(0.85, 1.0, 0.95), (0.6, 0.95, 0.85), (0.35, 0.7, 0.65), (0.12, 0.3, 0.3)]
STONE = [(1, 1, 1), (0.88, 0.88, 0.9), (0.62, 0.62, 0.66), (0.3, 0.3, 0.33)]
MINT = [(1, 1, 1), (0.82, 1.0, 0.92), (0.45, 0.95, 0.75), (0.1, 0.4, 0.3)]
SUN = [(1, 1, 1), (1.0, 0.95, 0.7), (1.0, 0.8, 0.25), (0.55, 0.32, 0.04)]
DUSTY = [(1.0, 0.95, 0.85), (0.9, 0.8, 0.62), (0.7, 0.58, 0.4), (0.4, 0.3, 0.2)]
# toon palettes for lit, outlined shapes (shadow, mid, light)
DUST_T = ((0.36, 0.25, 0.15), (0.64, 0.5, 0.34), (0.88, 0.79, 0.62))
STONE_T = ((0.17, 0.17, 0.2), (0.34, 0.34, 0.38), (0.56, 0.56, 0.6))
TOX_T = ((0.07, 0.28, 0.03), (0.28, 0.66, 0.07), (0.58, 0.92, 0.22))
PURPLE_T = ((0.14, 0.03, 0.24), (0.36, 0.12, 0.56), (0.6, 0.38, 0.84))
HEAL_T = ((0.06, 0.4, 0.2), (0.25, 0.8, 0.45), (0.65, 1.0, 0.78))
CORK_T = ((0.25, 0.14, 0.06), (0.5, 0.32, 0.16), (0.72, 0.52, 0.3))
INK = (0.02, 0.025, 0.03)
# deeper bands where white would bloom the shape away
ORB = [(0.75, 1.0, 0.45), (0.55, 0.95, 0.15), (0.34, 0.8, 0.08), (0.1, 0.35, 0.03)]
LIQUID = [(0.85, 1.0, 0.9), (0.4, 1.0, 0.62), (0.15, 0.8, 0.4), (0.03, 0.35, 0.15)]
LANE = [(0.8, 0.8, 0.85), (0.55, 0.55, 0.6), (0.35, 0.35, 0.4), (0.15, 0.15, 0.18)]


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


def arrow_mesh():
    """Stone arrow along +Y: hexagonal shaft, chunky faceted broadhead, three vanes."""
    bm = bmesh.new()
    lathe(bm, [(0.075, -1.35), (0.085, -1.2), (0.085, 0.95), (0.1, 1.0)], 6)
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(-math.pi / 2, 3, "X"))
    t = bm.verts.new((0, 1.85, 0))
    ring = [bm.verts.new(p) for p in ((0.38, 1.25, 0), (0, 1.15, 0.16), (-0.38, 1.25, 0), (0, 1.15, -0.16))]
    b = bm.verts.new((0, 0.98, 0))
    for i in range(4):
        j = (i + 1) % 4
        bm.faces.new((t, ring[i], ring[j]))
        bm.faces.new((b, ring[j], ring[i]))
    for k in range(3):
        a = k / 3 * math.tau + math.pi / 2
        d = Vector((math.cos(a), 0, math.sin(a)))
        w = Vector((math.cos(a + math.pi / 2), 0, math.sin(a + math.pi / 2))) * 0.02
        pts = [Vector((0, -1.3, 0)) + d * 0.06, Vector((0, -1.38, 0)) + d * 0.34, Vector((0, -0.88, 0)) + d * 0.26, Vector((0, -0.68, 0)) + d * 0.06]
        front = [bm.verts.new(p + w) for p in pts]
        back = [bm.verts.new(p - w) for p in pts]
        bm.faces.new(front)
        bm.faces.new(list(reversed(back)))
        for i in range(4):
            j = (i + 1) % 4
            bm.faces.new((front[i], back[i], back[j], front[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def flask_meshes():
    bulb = [(math.sin(t) * 0.42, 0.42 - math.cos(t) * 0.42) for t in (i / 12 * math.pi * 0.86 for i in range(13))]
    neck = [(0.13, 0.86), (0.12, 1.04), (0.16, 1.08), (0.16, 1.12), (0.12, 1.13)]
    glass = bmesh.new()
    lathe(glass, [(0.0, 0.0)] + bulb[1:] + neck, 20, cap_bottom=False)
    level = 0.56
    pts = [(math.sin(t) * 0.37, 0.42 - math.cos(t) * 0.37) for t in (i / 12 * math.pi for i in range(13))]
    liquid = [(0.0, 0.05)] + [(r, z + 0.05) for r, z in pts[1:] if z + 0.05 < level]
    liquid.append((math.sqrt(max(0.37**2 - (level - 0.05 - 0.42) ** 2, 0)), level))
    liq = bmesh.new()
    lathe(liq, liquid, 20, cap_bottom=False)
    cork = bmesh.new()
    lathe(cork, [(0.1, 1.02), (0.13, 1.22), (0.11, 1.27)], 10)
    return glass, liq, cork


# ======================================================================= templates
M = {
    "orb": mat_rim("Orb", ORB, 2.4),
    "orb_shell": mat_rim("OrbShell", VENOM, 2.6, opacity=0.85),
    "tox_mote": mat_rim("ToxMote", TOXIC, 4.0),
    "venom_mote": mat_rim("VenomMote", VENOM, 4.0),
    "tox_ribbon": mat_strip("ToxRibbon", TOXIC, 2.8, fade_u=True, flicker=True),
    "venom_ribbon": mat_strip("VenomRibbon", VENOM, 2.6, fade_u=True, flicker=True),
    "tox_spike": mat_strip("ToxSpike", TOXIC, 3.2, fade_u=True),
    "heal": mat_rim("Heal", HEAL, 3.4),
    "liquid": mat_rim("Liquid", LIQUID, 2.2),
    "heal_spike": mat_strip("HealSpike", HEAL, 3.2, fade_u=True),
    "sparkle": mat_rim("Sparkle", SUN, 4.5),
    "heal_sparkle": mat_rim("HealSparkle", HEAL, 4.5),
    "glass": mat_rim("Glass", GLASS, 0.9, opacity=0.6),
    "speed_line": mat_strip("SpeedLine", STONE, 2.0, fade_u=True),
    "stone_ribbon": mat_strip("StoneRibbon", STONE, 2.0, fade_u=True, flicker=True),
    "stone_mote": mat_rim("StoneMote", STONE, 2.5),
    "mint_ribbon": mat_strip("HasteRibbon", MINT, 2.6, fade_u=True, flicker=True),
    "dust_line": mat_strip("DustLine", DUSTY, 1.6, fade_u=True),
    "impact": emissive("ImpactFlash", (1.0, 1.0, 0.95), 6.0),
}

T = {}
bm = bmesh.new()
icosphere(bm, 2, 0.45)
T["orb"] = mesh_object("T_Orb", bm, M["orb"], smooth=True)
bm = bmesh.new()
lumpy(icosphere(bm, 3, 0.8), 0.16, 3.0, 1)
T["orb_shell"] = mesh_object("T_OrbShell", bm, M["orb_shell"], smooth=True)
bm = bmesh.new()
icosphere(bm, 1, 0.2)
T["tox_mote"] = mesh_object("T_ToxMote", bm, M["tox_mote"], smooth=True)
bm = bmesh.new()
icosphere(bm, 1, 0.18)
T["venom_mote"] = mesh_object("T_VenomMote", bm, M["venom_mote"], smooth=True)
T["drop"] = mesh_object("T_Drop", drop_mesh(0.42, 0.13), M["tox_mote"], smooth=True)
T["heal_drop"] = mesh_object("T_HealDrop", drop_mesh(0.42, 0.13), M["heal"], smooth=True)
T["tox_rib_a"] = mesh_object("T_ToxRibA", ribbon_mesh(4.5, 0.7, 0.6, 1.5, 0.0), M["tox_ribbon"])
T["tox_rib_b"] = mesh_object("T_ToxRibB", ribbon_mesh(4.5, 0.7, 0.6, 1.5, math.pi), M["venom_ribbon"])
T["tox_smear"] = mesh_object("T_ToxSmear", spike_mesh(3.6, 0.9), M["tox_spike"])
T["tox_spike"] = mesh_object("T_ToxSpike", spike_mesh(1.5, 0.36), M["tox_spike"])
T["heal_spike"] = mesh_object("T_HealSpike", spike_mesh(1.4, 0.32), M["heal_spike"])
T["speed_line"] = mesh_object("T_SpeedLine", spike_mesh(2.6, 0.22), M["speed_line"])
T["dust_line"] = mesh_object("T_DustLine", spike_mesh(2.2, 0.3), M["dust_line"])
T["sparkle"] = mesh_object("T_Sparkle", star_mesh(4, 0.5, 0.09, 0.05), M["sparkle"])
T["heal_sparkle"] = mesh_object("T_HealSparkle", star_mesh(4, 0.45, 0.08, 0.05), M["heal_sparkle"])
T["plus"] = mesh_object("T_Plus", plus_mesh(0.9, 0.22), mat_toon("PlusToon", HEAL_T), outline=0.07)
g, l_, c_ = flask_meshes()
T["flask_glass"] = mesh_object("T_FlaskGlass", g, M["glass"], smooth=True)
T["flask_liquid"] = mesh_object("T_FlaskLiquid", l_, mat_toon("LiquidToon", HEAL_T), smooth=True, outline=0.035)
T["flask_cork"] = mesh_object("T_FlaskCork", c_, mat_toon("Cork", CORK_T), outline=0.04)
T["glass_shard"] = mesh_object("T_GlassShard", crystal_mesh(0.55, 0.1, sides=3, head=0.5, tail=0.4), M["glass"])
stone = mat_toon("Stone", STONE_T)
T["arrow"] = mesh_object("T_Arrow", arrow_mesh(), stone, outline=0.05)
T["rock"] = mesh_object("T_Rock", crystal_mesh(0.7, 0.2, sides=4, head=0.45, tail=0.35), stone, outline=0.05)
T["stone_rib_a"] = mesh_object("T_StoneRibA", ribbon_mesh(4.0, 0.4, 0.28, 1.2, 0.0), M["stone_ribbon"])
T["stone_rib_b"] = mesh_object("T_StoneRibB", ribbon_mesh(4.0, 0.4, 0.28, 1.2, math.pi), M["stone_ribbon"])
T["stone_mote"] = mesh_object("T_StoneMote", crystal_mesh(0.3, 0.08, sides=4, head=0.5, tail=0.5), M["stone_mote"])
for name, palette, seed in (("dust", DUST_T, 3), ("stone_dust", STONE_T, 8), ("tox_cloud", TOX_T, 13), ("venom_cloud", PURPLE_T, 21)):
    T[name] = mesh_object("T_Cloud_" + name, cloud_mesh(seed), mat_toon("Toon_" + name, palette), smooth=True, outline=0.09)
T["impact"] = mesh_object("T_Impact", star_mesh(8, 1.2, 0.38, 0.02), M["impact"])
T["haste_a"] = mesh_object("T_HasteA", ribbon_mesh(2.4, 1.0, 0.22, 0.6, 0.0), M["mint_ribbon"])
T["haste_b"] = mesh_object("T_HasteB", ribbon_mesh(2.4, 1.0, 0.22, 0.6, math.pi), M["mint_ribbon"])
for name, palette in (("ring_tox", TOXIC), ("ring_heal", HEAL), ("ring_stone", STONE), ("ring_dust", DUSTY)):
    T[name] = mesh_object("T_" + name, torus_bm(1.0, 0.07), mat_rim(name, palette, 3.0), smooth=True)

# Sanctuary keeps the approved bubble: a faint shell, a glowing honeycomb and a ring on the floor.
YELLOW = (1.0, 0.82, 0.25)


def plain(name, color, emission, alpha):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*color, 1)
    p.inputs["Emission Color"].default_value = (*color, 1)
    p.inputs["Emission Strength"].default_value = emission
    p.inputs["Alpha"].default_value = alpha
    if alpha < 1:
        m.surface_render_method = "BLENDED"
    return m


bm = bmesh.new()
icosphere(bm, 3, 1.0)
T["bubble"] = mesh_object("T_Bubble", bm, plain("Bubble", YELLOW, 1.2, 0.18), smooth=True)
src = bmesh.new()
icosphere(src, 2, 1.0)
bm = bmesh.new()
for v in src.verts:
    centres = [f.calc_center_median().normalized() * 1.02 for f in v.link_faces]
    n = v.co.normalized()
    ref = (centres[0] - n * centres[0].dot(n)).normalized()
    side = n.cross(ref)
    centres.sort(key=lambda p: math.atan2(p.dot(side), p.dot(ref)))
    mid = n * 1.02
    outer = [bm.verts.new(mid + (p - mid) * 0.86) for p in centres]
    inner = [bm.verts.new(mid + (p - mid) * 0.62) for p in centres]
    for i in range(len(outer)):
        j = (i + 1) % len(outer)
        bm.faces.new((outer[i], outer[j], inner[j], inner[i]))
src.free()
T["bubble_cells"] = mesh_object("T_BubbleCells", bm, plain("BubbleCells", YELLOW, 4.0, 0.8))
T["bubble_ring"] = mesh_object("T_BubbleRing", torus_bm(1.0, 0.06, 48, 6), plain("BubbleRing", YELLOW, 3.0, 1.0), smooth=True)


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
    cu.materials.append(emissive("LabelMat_" + text, (0.85, 1.0, 0.92), 0.7))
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
mix.inputs["A"].default_value = (0.06, 0.08, 0.08, 1)
mix.inputs["B"].default_value = (0.1, 0.13, 0.12, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.6
floor_me.materials.append(fm)
sun = link(bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN")))
sun.data.energy = 3.0
sun.data.color = (1.0, 0.97, 0.9)
sun.rotation_euler = (math.radians(45), 0, math.radians(35))

STATIONS = {
    "Venom Dart": Vector((-26, 11, 0)),
    "Mending Flask": Vector((0, 11, 0)),
    "Petrify": Vector((26, 11, 0)),
    "Tumble": Vector((-13, -12, 0)),
    "Sanctuary": Vector((13, -12, 0)),
}
KEYS = {"Venom Dart": "LMB", "Mending Flask": "RMB", "Petrify": "E", "Tumble": "R", "Sanctuary": "SPACE"}
for name, at in STATIONS.items():
    label(f"{KEYS[name]}  {name}", at + Vector((0, 8.5, 0.05)))

LIORA_BASE, LIORA_RIM = (0.1, 0.2, 0.16), (0.55, 1.0, 0.8)
DUMMY_BASE, DUMMY_RIM = (0.32, 0.12, 0.08), (0.9, 0.4, 0.2)
ALLY_BASE, ALLY_RIM = (0.08, 0.12, 0.25), (0.4, 0.7, 1.0)
STONE_BASE, STONE_RIM = (0.42, 0.42, 0.45), (0.85, 0.85, 0.9)
HAND_Z = 2.4
X_AXIS = Vector((1, 0, 0))


# ======================================================================= 1. Venom Dart (LMB)
def venom_dart(base, f_cast, dummy_mat):
    hand = base + Vector((-8, 0, HAND_Z))
    f_rel = f_cast + round(0.3 * TIME)
    distance = 15.2
    f_hit = f_rel + max(round(distance / 80 * TIME), 10)
    hit = hand + X_AXIS * distance
    tag = f"VD{f_cast}"
    # cast: the orb swells in her hand, toxic motes spiralling in
    form = empty(tag + "_Form")
    form.location = hand
    key(form, f_cast, scale=0.05, rot=(0, 0, 0))
    key(form, f_rel, scale=0.9, rot=(1.5, 2.0, 0))
    ease(form, "BACK", "EASE_IN")
    for t in ("orb", "orb_shell"):
        p = inst(T[t], f"{tag}_Form_{t}")
        p.parent = form
        hide_outside(p, f_cast, f_rel - 1)
    cast_gather(tag, hand, f_cast, f_rel, "tox_mote", 12, 2.2)
    # flight: wobbling orb, twin ribbons (green and venom purple), bubbles and drips shed behind
    bolt = empty(tag + "_Bolt")
    bolt.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(bolt, f_rel, loc=hand, scale=0.5)
    key(bolt, f_rel + 2, scale=1.0)
    key(bolt, f_hit, loc=hit, scale=1.0)
    ease(bolt, "LINEAR", paths=["location"])
    ease(bolt, "BACK", "EASE_OUT", paths=["scale"])
    hide_outside(bolt, f_rel, f_hit + 6)
    wob = empty(tag + "_Wobble")
    wob.parent = bolt
    for i, f in enumerate(range(f_rel, f_hit + 1, 2)):
        s = 1 + 0.14 * math.sin(i * 2.1)
        key(wob, f, rot=(i * 0.7, i * 0.9, i * 0.4), scale=(s, 1 / s, s))
    for t in ("orb", "orb_shell"):
        p = inst(T[t], f"{tag}_{t}")
        p.parent = wob if t == "orb_shell" else bolt
        hide_outside(p, f_rel, f_hit)
    for t in ("tox_rib_a", "tox_rib_b"):
        r = inst(T[t], f"{tag}_{t}")
        r.parent = bolt
        r.location = (0, -0.3, 0)
        hide_outside(r, f_rel, f_hit + 3)
    smear = inst(T["tox_smear"], tag + "_Smear")
    smear.parent = bolt
    smear.location = (0, -0.2, 0)
    hide_outside(smear, f_rel, f_hit)
    trail(tag + "B", "tox_mote", hand, hit, f_rel, f_hit, size=(1.0, 1.7), jitter=0.5)
    trail(tag + "P", "venom_mote", hand, hit, f_rel, f_hit, size=(0.9, 1.5), jitter=0.5)
    for i, fr in enumerate(range(f_rel + 1, f_hit, 2)):
        at = hand.lerp(hit, (fr - f_rel) / (f_hit - f_rel))
        lobbed(T["drop"], f"{tag}_Drip{i}", at, Vector((random.uniform(-2, 0), random.uniform(-1.5, 1.5), 1.5)), fr, 22, random.uniform(0.9, 1.3))
    lt = light(tag + "_Light", (0.5, 1.0, 0.3), bolt)
    key_light(lt, ((f_rel - 1, 0), (f_rel, 300), (f_hit, 300), (f_hit + 14, 0)))
    # hit: an impact flash, a splash of streaks and flung drips, a ring, and puffs of toxic gas
    impact_flash(tag + "_Impact", hit, f_hit, 1.3)
    burst(tag, hit, -X_AXIS, f_hit, 10, "tox_spike", cone=75, speed=(12, 20))
    debris(tag + "D", hit, -X_AXIS, f_hit, 10, "drop", cone=100, speed=(4, 9), size=(1.0, 1.5))
    ring_pulse(T["ring_tox"], tag + "_Ring", hit, f_hit, 14, 0.3, 2.4, flat=False, rot=(0, math.radians(90), 0))
    for i in range(5):
        cloud = "tox_cloud" if i % 2 == 0 else "venom_cloud"
        at = hit + Vector((random.uniform(-0.6, 0.6), random.uniform(-0.8, 0.8), random.uniform(-0.6, 0.4)))
        poof(T[cloud], f"{tag}_Gas{i}", at, f_hit + i * 2, 34, random.uniform(0.9, 1.3), (random.uniform(-1, 1), random.uniform(-1, 1), 1.4))
    flash_dummy(dummy_mat, f_hit)
    # the poison: bubbles rising off the target for a while
    dummy_top = base + Vector((8, 0, 3.4))
    for i, fr in enumerate(range(f_hit + 6, f_hit + 100, 5)):
        at = dummy_top + Vector((random.uniform(-0.7, 0.7), random.uniform(-0.7, 0.7), random.uniform(-1.5, 0.5)))
        flying_piece(T["tox_mote" if i % 3 else "venom_mote"], f"{tag}_Poison{i}", at, Vector((0, 0, 1.6)), fr, 28, random.uniform(0.7, 1.1))


# ======================================================================= 2. Mending Flask (RMB)
def mending_flask(base, f_throw, landing, n):
    hand = base + Vector((-8, 0, HAND_Z))
    f_land = f_throw + round(0.45 * TIME)
    tag = f"MF{n}"
    peak = 4.5
    steps = 28
    path = []
    for i in range(steps + 1):
        t = i / steps
        p = hand.lerp(landing, t)
        p.z = hand.z + (landing.z - hand.z) * t + peak * 4 * t * (1 - t)
        path.append(p)
    # the flask: corked glass and glowing liquid, tumbling end over end along the arc
    heading = (landing - hand).normalized()
    pivot = empty(tag + "_Flask")
    for i, p in enumerate(path):
        f = f_throw + round(i / steps * (f_land - f_throw))
        key(pivot, f, loc=p, rot=(-i / steps * math.tau * 1.75, 0, yaw_of(heading)), scale=1.6)
    ease(pivot, "LINEAR")
    hide_outside(pivot, f_throw, f_land)
    for t in ("flask_glass", "flask_liquid", "flask_cork"):
        piece = inst(T[t], f"{tag}_{t}")
        piece.parent = pivot
        piece.location = (0, 0, -0.6)
        hide_outside(piece, f_throw, f_land)
    # the swoosh following it, sparkles and drops shed along the way
    arc = link(bpy.data.objects.new(tag + "_Arc", bpy.data.meshes.new(tag + "_ArcMesh")))
    path_ribbon(path, 0.6, twist=1.2).to_mesh(arc.data)
    m = mat_arc(tag + "_ArcMat", HEAL, 2.8, tail=0.4)
    arc.data.materials.append(m)
    arc.visible_shadow = False
    key_value(m, "Head", ((f_throw, 0.0), (f_land, 1.0), (f_land + 8, 1.4)))
    hide_outside(arc, f_throw, f_land + 8)
    for i, fr in enumerate(range(f_throw + 1, f_land, 2)):
        at = path[round((fr - f_throw) / (f_land - f_throw) * steps)]
        flying_piece(T["sparkle" if i % 2 else "heal_sparkle"], f"{tag}_Spark{i}", at + Vector((random.uniform(-0.4, 0.4), random.uniform(-0.4, 0.4), 0)),
                     Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(0, 1))), fr, random.randint(14, 22), random.uniform(0.5, 0.9), spin=(0, 0, 3))
        if i % 2 == 0:
            lobbed(T["heal_drop"], f"{tag}_Drop{i}", at, Vector((random.uniform(-1, 1), random.uniform(-1, 1), 0)), fr, 18, 0.9)
    lt = light(tag + "_Light", (0.4, 1.0, 0.6), pivot)
    key_light(lt, ((f_throw - 1, 0), (f_throw, 40), (f_land, 40), (f_land + 1, 0)))
    # landing: the flask bursts into a crown of splash and glass, a ring to the heal radius, and +
    # signs and sparkles rise from the healed ally
    ground = Vector((landing.x, landing.y, 0.3))
    impact_flash(tag + "_Impact", ground + Vector((0, 0, 0.5)), f_land, 1.4)
    debris(tag + "S", ground, X_AXIS, f_land, 14, "heal_drop", speed=(2, 6), up=(6, 11), size=(1.0, 1.6))
    debris(tag + "G", ground, X_AXIS, f_land, 8, "glass_shard", speed=(3, 7), up=(4, 8), size=(1.2, 1.8))
    burst(tag, ground, X_AXIS, f_land, 8, "heal_spike", speed=(10, 16), lift=(0.3, 0.9))
    ring_pulse(T["ring_heal"], tag + "_Ring", ground + Vector((0, 0, -0.25)), f_land, 18, 0.4, 4.0)
    lt2 = light(tag + "_Splash", (0.4, 1.0, 0.6), location=ground + Vector((0, 0, 1.5)))
    key_light(lt2, ((f_land - 1, 0), (f_land, 1200), (f_land + 20, 0)))
    ally = base + Vector((6, 0, 0))
    for i in range(4):
        at = ally + Vector((random.uniform(-0.9, 0.9), random.uniform(-0.6, 0.6), 1.6 + random.uniform(0, 1.4)))
        p = inst(T["plus"], f"{tag}_Plus{i}")
        p.rotation_euler = (math.radians(-38), 0, 0)  # leans back to face the camera
        f0 = f_land + 4 + i * 4
        key(p, f0 - 1, scale=0.0)
        key(p, f0, loc=at, scale=0.3)
        key(p, f0 + 5, scale=1.5)
        key(p, f0 + 9, scale=1.25)
        key(p, f0 + 34, loc=at + Vector((0, 0, 2.6)), scale=0.0)
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f0, f0 + 34)
    for i in range(8):
        a = i / 8 * math.tau
        flying_piece(T["heal_sparkle"], f"{tag}_Rise{i}", ally + Vector((math.cos(a) * 1.2, math.sin(a) * 1.2, 0.3)), Vector((0, 0, 3.2)), f_land + 2 + i, 30, 0.8, spin=(0, 0, 4))


# ======================================================================= 3. Petrify (E)
def petrify(base, f_cast, dummy_mat):
    hand = base + Vector((-8, 0, HAND_Z))
    f_rel = f_cast + TIME  # 1s cast
    distance = 15.2
    f_hit = f_rel + max(round(distance / 65 * TIME), 12)
    hit = hand + X_AXIS * distance
    tag = "PT"
    lane(tag, base + Vector((-8, 0, 0)), X_AXIS, 18, 2.2, LANE, f_cast, f_rel)
    # cast: the arrow is nocked in front of her and drawn back; grit gathers into it
    nock = inst(T["arrow"], tag + "_Nocked")
    nock.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(nock, f_cast, loc=hand + X_AXIS * 2.6, scale=0.2)
    key(nock, f_cast + 12, scale=1.15)
    key(nock, f_rel, loc=hand + X_AXIS * 1.2, scale=1.15)
    ease(nock, "QUAD", "EASE_OUT")
    hide_outside(nock, f_cast, f_rel - 1)
    cast_gather(tag, hand + X_AXIS * 1.6, f_cast, f_rel, "stone_mote", 18, 2.6)
    # flight: spinning on its shaft, speed lines and twin grey ribbons behind, grit and dust shed
    start = hand + X_AXIS * 1.2
    bolt = empty(tag + "_Bolt")
    bolt.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(bolt, f_rel, loc=start, scale=1.15)
    key(bolt, f_hit, loc=hit, scale=1.15)
    ease(bolt, "LINEAR")
    hide_outside(bolt, f_rel, f_hit + 4)
    spin = inst(T["arrow"], tag + "_Arrow")
    spin.parent = bolt
    key(spin, f_rel, rot=(0, 0, 0))
    key(spin, f_hit, rot=(0, math.tau * 2, 0))
    ease(spin, "LINEAR")
    hide_outside(spin, f_rel, f_hit)
    for t in ("stone_rib_a", "stone_rib_b"):
        r = inst(T[t], f"{tag}_{t}")
        r.parent = bolt
        r.location = (0, -1.2, 0)
        hide_outside(r, f_rel, f_hit + 2)
    for fr in range(f_rel, f_hit):
        at = start.lerp(hit, (fr - f_rel) / (f_hit - f_rel))
        for k in range(2):
            off = Vector((0, random.uniform(-0.7, 0.7), random.uniform(-0.5, 0.6)))
            flying_piece(T["speed_line"], f"{tag}_Line{fr}_{k}", at + off - X_AXIS * 1.0, X_AXIS * 6, fr, 8, random.uniform(0.7, 1.2))
    trail(tag + "M", "stone_mote", hand, hit, f_rel, f_hit, size=(0.8, 1.3))
    for i, fr in enumerate(range(f_rel + 2, f_hit, 3)):
        at = start.lerp(hit, (fr - f_rel) / (f_hit - f_rel))
        poof(T["stone_dust"], f"{tag}_Wake{i}", at - X_AXIS * 1.5, fr, 22, random.uniform(0.35, 0.55), (random.uniform(-1.5, -0.5), random.uniform(-0.4, 0.4), 0.5))
    # hit: impact flash, the arrow shatters into rock, stone dust billows, the target turns to stone
    impact_flash(tag + "_Impact", hit, f_hit, 1.6)
    burst(tag, hit, -X_AXIS, f_hit, 10, "speed_line", cone=80, speed=(14, 22))
    debris(tag + "R", hit, -X_AXIS, f_hit, 9, "rock", cone=110, speed=(4, 9), size=(0.9, 1.4))
    ring_pulse(T["ring_stone"], tag + "_Ring", hit, f_hit, 14, 0.3, 2.6, flat=False, rot=(0, math.radians(90), 0))
    for i in range(6):
        a = i / 6 * math.tau
        at = base + Vector((8 + math.cos(a) * 0.9, math.sin(a) * 0.9, 0.6 + (i % 3) * 1.2))
        poof(T["stone_dust"], f"{tag}_Dust{i}", at, f_hit + i, 40, random.uniform(0.9, 1.3), (math.cos(a) * 1.6, math.sin(a) * 1.6, 0.8))
    b = dummy_mat.node_tree.nodes["Principled BSDF"]
    for f, base_c, rim in ((f_hit - 1, DUMMY_BASE, DUMMY_RIM), (f_hit + 2, STONE_BASE, STONE_RIM), (f_hit + 130, STONE_BASE, STONE_RIM), (f_hit + 133, DUMMY_BASE, DUMMY_RIM)):
        b.inputs["Base Color"].default_value = (*base_c, 1)
        b.inputs["Emission Color"].default_value = (*rim, 1)
        b.inputs["Base Color"].keyframe_insert("default_value", frame=f)
        b.inputs["Emission Color"].keyframe_insert("default_value", frame=f)
    # the stone flaking off when it ends
    f_end = f_hit + 131
    debris(tag + "End", base + Vector((8, 0, 2.2)), X_AXIS, f_end, 8, "rock", speed=(3, 6), size=(0.7, 1.0))
    for i in range(3):
        poof(T["stone_dust"], f"{tag}_EndDust{i}", base + Vector((8 + random.uniform(-0.6, 0.6), random.uniform(-0.6, 0.6), 1 + i)), f_end + i, 30, 0.9, (0, 0, 0.8))


# ======================================================================= 4. Tumble (R)
def tumble(base, f0):
    start = base + Vector((-6, 0, 0))
    end = start + X_AXIS * 10
    f_end = f0 + round(0.3 * TIME) + 2
    liora, _ = capsule("Liora_Tumble", start, LIORA_BASE, LIORA_RIM)
    rest = Vector(liora.location)
    key(liora, 1, loc=rest, rot=(0, 0, 0), scale=1.0)
    key(liora, f0, loc=rest, rot=(0, 0, 0), scale=1.0)
    key(liora, f0 + 3, loc=rest + X_AXIS * 0.6 + Vector((0, 0, -0.4)), rot=(0, math.radians(40), 0), scale=(1.1, 1.1, 0.75))  # tucks in
    key(liora, f_end - 3, loc=rest + X_AXIS * 9.4 + Vector((0, 0, -0.4)), rot=(0, math.tau, 0), scale=(1.1, 1.1, 0.75))
    key(liora, f_end, loc=rest + X_AXIS * 10, rot=(0, math.tau, 0), scale=1.0)
    key(liora, 214, loc=rest + X_AXIS * 10, rot=(0, math.tau, 0), scale=1.0)
    key(liora, 224, loc=rest, rot=(0, 0, 0), scale=1.0)
    ease(liora, "QUAD", "EASE_OUT")
    # the pop of dust where she pushes off: a ring of outlined puffs, pebbles and a dust ring
    for i in range(8):
        a = i / 8 * math.tau
        out = Vector((math.cos(a), math.sin(a), 0))
        poof(T["dust"], f"TB_Pop{i}", Vector((start.x, start.y, 0.45)) + out * 0.9, f0 + (i % 3), 32, random.uniform(0.85, 1.25), out * 1.8 - X_AXIS * 1.2 + Vector((0, 0, 0.7)))
    for i in range(4):
        poof(T["dust"], f"TB_Back{i}", Vector((start.x, start.y, 0.6)) - X_AXIS * (0.6 + i * 0.5), f0 + 1 + i, 36, 1.3 - i * 0.15, (-1.2, random.uniform(-0.6, 0.6), 1.0))
    debris("TBP", Vector((start.x, start.y, 0.2)), -X_AXIS, f0, 6, "rock", cone=120, speed=(2, 5), size=(0.35, 0.55), up=(3, 6))
    ring_pulse(T["ring_dust"], "TB_Ring", Vector((start.x, start.y, 0.06)), f0, 16, 0.5, 3.0)
    # dust lines streaming off the roll, and small puffs along the path
    for fr in range(f0 + 2, f_end):
        at = start.lerp(end, (fr - f0) / (f_end - f0)) + Vector((0, random.uniform(-0.8, 0.8), random.uniform(0.3, 1.6)))
        flying_piece(T["dust_line"], f"TB_Line{fr}", at, X_AXIS * 5, fr, 9, random.uniform(0.8, 1.2))
    for i, fr in enumerate(range(f0 + 4, f_end, 3)):
        at = Vector((0, 0, 0.35)) + start.lerp(end, (fr - f0) / (f_end - f0))
        poof(T["dust"], f"TB_Path{i}", at, fr, 24, 0.55, (-0.8, random.uniform(-0.5, 0.5), 0.4))
    # the haste afterwards: mint wind swooshes circling her for 2s
    for k, t in enumerate(("haste_a", "haste_b")):
        sw = inst(T[t], f"TB_{t}")
        sw.location = end + Vector((0, 0, 1.0 + k * 1.4))
        key(sw, f_end, rot=(math.radians(90), 0, 0), scale=0.0)
        key(sw, f_end + 4, scale=1.0)
        key(sw, f_end + 2 * TIME, rot=(math.radians(90), math.tau * 4 * (1 if k == 0 else -1), 0), scale=1.0)
        key(sw, f_end + 2 * TIME + 6, scale=0.0)
        ease(sw, "LINEAR")
        hide_outside(sw, f_end, f_end + 2 * TIME + 6)


# ======================================================================= 5. Sanctuary (Space)
def sanctuary(base, f0, f1):
    capsule("Liora_Sanctuary", base, LIORA_BASE, LIORA_RIM)
    centre = base + Vector((0, 0, 2.2))
    shell = inst(T["bubble"], "SN_Bubble")
    cells = inst(T["bubble_cells"], "SN_Cells")
    ring = inst(T["bubble_ring"], "SN_Ring")
    for ob in (shell, cells):
        ob.location = centre
        key(ob, f0 - 1, scale=0.0)
        key(ob, f0 + 8, scale=3.5)
        key(ob, f0 + 14, scale=3.2)
        for f in range(f0 + 30, f1, 30):
            key(ob, f, scale=3.2 * (1.03 if (f // 30) % 2 else 1.0))
        key(ob, f1, scale=3.2)
        key(ob, f1 + 5, scale=3.8)
        ease(ob, "QUAD", "EASE_OUT")
        hide_outside(ob, f0, f1 + 5)
    key(cells, f0, rot=(0.3, 0, 0))
    key(cells, f1, rot=(0.3, 0, math.tau / 3))
    ring.location = base + Vector((0, 0, 0.06))
    key(ring, f0 - 1, scale=0.0, rot=(0, 0, 0))
    key(ring, f0 + 10, scale=2.8)
    key(ring, f1, scale=2.8, rot=(0, 0, -math.tau / 2))
    key(ring, f1 + 5, scale=3.6)
    ease(ring, "QUAD", "EASE_OUT")
    hide_outside(ring, f0, f1 + 5)
    # it pops: sparkles flung out from the shell
    for i in range(14):
        d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.3, 1))).normalized()
        flying_piece(T["sparkle"], f"SN_Pop{i}", centre + d * 3.2, d * random.uniform(4, 7), f1 + 2, random.randint(14, 22), random.uniform(0.7, 1.1), spin=(0, 0, 4))


# ======================================================================= build all stations
s = STATIONS["Venom Dart"]
capsule("Liora_Venom", s + Vector((-9, 0, 0)), LIORA_BASE, LIORA_RIM)
_, venom_dummy = capsule("Dummy_Venom", s + Vector((8, 0, 0)), DUMMY_BASE, DUMMY_RIM)
venom_dart(s, 10, venom_dummy)
venom_dart(s, 130, venom_dummy)

s = STATIONS["Mending Flask"]
capsule("Liora_Flask", s + Vector((-9, 0, 0)), LIORA_BASE, LIORA_RIM)
capsule("Ally_Flask", s + Vector((6, 0, 0)), ALLY_BASE, ALLY_RIM)
for n, (f, offset) in enumerate(((20, (6, 0)), (50, (5, 2.5)), (80, (5, -2.5)))):  # the three charges
    mending_flask(s, f, s + Vector((offset[0], offset[1], 0.3)), n)

s = STATIONS["Petrify"]
capsule("Liora_Petrify", s + Vector((-9, 0, 0)), LIORA_BASE, LIORA_RIM)
_, stone_dummy = capsule("Dummy_Petrify", s + Vector((8, 0, 0)), DUMMY_BASE, DUMMY_RIM)
petrify(s, 15, stone_dummy)

tumble(STATIONS["Tumble"], 40)
sanctuary(STATIONS["Sanctuary"], 20, 200)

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
    camera("Cam_" + name.replace(" ", ""), at + Vector((0, -20, 22)), at + Vector((0, -1, 1)), 30)
sc.camera = overview

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "liora_kit.blend"))
print("SAVED")

if STILLS:
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.resolution_percentage = 60
    for f in (27, 40, 48, 70, 96):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, "stills", f"overview_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
