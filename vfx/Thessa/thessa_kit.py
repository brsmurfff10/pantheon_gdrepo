"""Thessa the Stormwright's kit as stylised (anime / cartoon) 3D effects, six stations in one scene, for
review in Blender's viewport. Same toon language as Liora's and Korrin's kits (hard colour bands,
ink-outlined cel shapes, streak bursts, impact frames); the shared helpers are copied from
korrin_kit.py. Lightning is jagged glowing ribbons whose shape flickers between variants every couple
of frames.

    blender -b --factory-startup -P thessa_kit.py -- [stills]
Builds thessa_kit.blend. With "stills", also renders a few overview frames into stills/.

The timeline runs at TIME frames per real second (2x slow motion at 30 fps) and loops every LOOP
frames. Stations, back row then front:
  Spark Bolt (LMB) | Forked Lightning (RMB) | Static Step (SPACE)
  Storm Wall (Q) | Pylon Toss (E) | Thunderhead (R)
Rods (planted by Static Step and Pylon Toss, lasting 7s) are dark iron pylons with a glowing crystal
tip, a crackle of small arcs round it and a ring of light at the base.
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
random.seed(13)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "ThessaKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.008, 0.01, 0.018, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

# band palettes: white core -> light tint -> main -> dark edge
ELECTRIC = [(1, 1, 1), (0.78, 0.95, 1.0), (0.3, 0.7, 1.0), (0.08, 0.16, 0.6)]
VIOLET = [(1, 1, 1), (0.88, 0.82, 1.0), (0.58, 0.46, 1.0), (0.18, 0.08, 0.5)]
SPARK_P = [(1, 1, 1), (0.95, 1.0, 1.0), (0.55, 0.85, 1.0), (0.15, 0.3, 0.75)]
EMBER_RED = [(1, 0.9, 0.8), (1.0, 0.55, 0.35), (0.9, 0.2, 0.1), (0.35, 0.04, 0.02)]
LANE = [(0.5, 0.62, 0.8), (0.32, 0.45, 0.68), (0.18, 0.28, 0.52), (0.06, 0.1, 0.28)]
# toon palettes for lit, outlined shapes (shadow, mid, light)
STEEL_T = ((0.06, 0.07, 0.1), (0.18, 0.21, 0.28), (0.4, 0.46, 0.58))
STORM_T = ((0.05, 0.06, 0.1), (0.14, 0.16, 0.26), (0.3, 0.33, 0.48))
INK = (0.015, 0.02, 0.035)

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




# ======================================================================= Thessa's materials and meshes
VIEW = Vector((0, -0.6, 0.8)).normalized()  # roughly toward the cameras: bolts are laid flat to it


def side_of(d):
    s = d.cross(VIEW)
    if s.length < 1e-4:
        s = d.cross(Vector((1, 0, 0)))
    return s.normalized()


def jag_points(a, b, segments, amp, rnd):
    """A lightning path from a to b: evenly spaced points kicked sideways at random, ends pinned."""
    d = b - a
    dn = d.normalized()
    s1 = side_of(dn)
    s2 = dn.cross(s1).normalized()
    pts = [a.copy()]
    for i in range(1, segments):
        kick = amp * (1 - abs(2 * i / segments - 1) * 0.3)
        pts.append(a + d * (i / segments) + s1 * rnd.uniform(-kick, kick) + s2 * rnd.uniform(-kick, kick) * 0.4)
    pts.append(b.copy())
    return pts


def bolt_bm(points, width, taper=0.3):
    """A ribbon through the points, laid flat toward the cameras and narrowing by `taper` toward the end
    (u along it, v across it, so the strip bands put a white-hot core down its middle)."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    lengths = [0.0]
    for p, q in zip(points, points[1:]):
        lengths.append(lengths[-1] + (q - p).length)
    prev = None
    for i, p in enumerate(points):
        d = (points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]).normalized()
        s = lengths[i] / lengths[-1]
        w = width * (1 - taper * s) + 0.01
        side = side_of(d)
        a, b = bm.verts.new(p - side * w / 2), bm.verts.new(p + side * w / 2)
        if prev:
            f = bm.faces.new((prev[0], prev[1], b, a))
            for loop, c in zip(f.loops, ((prev[2], 0), (prev[2], 1), (s, 1), (s, 0))):
                loop[uvl].uv = c
        prev = (a, b, s)
    return bm


def rod_shaft_bm():
    bm = bmesh.new()
    lathe(bm, [(0.0, 0.0), (0.45, 0.0), (0.45, 0.12), (0.22, 0.2), (0.12, 0.32), (0.12, 2.75), (0.19, 2.85), (0.0, 2.9)], 10)
    return bm


# ======================================================================= templates
M = {
    "bolt": mat_strip("Bolt", ELECTRIC, 3.6),
    "bolt_v": mat_strip("BoltViolet", VIOLET, 3.4),
    "zap": mat_strip("Zap", SPARK_P, 3.4, fade_u=True),
    "mote": mat_rim("Mote", SPARK_P, 4.5),
    "orb": mat_rim("Orb", ELECTRIC, 3.0),
    "orb_shell": mat_rim("OrbShell", VIOLET, 2.4, opacity=0.8),
    "tip": mat_rim("RodTip", ELECTRIC, 3.2),
    "dome": mat_rim("Dome", ELECTRIC, 1.6, opacity=0.35),
    "impact": emissive("ImpactFlash", (0.92, 0.97, 1.0), 6.0),
    "enemy": mat_rim("EnemyShot", EMBER_RED, 3.0),
    "glow_floor": mat_strip("FloorGlow", ELECTRIC, 1.4, flicker=True),
}
T = {}
rnd_t = random.Random(3)
for k in range(3):
    T[f"dart{k}"] = mesh_object(f"T_Dart{k}", bolt_bm(jag_points(Vector((0, 0, 0)), Vector((0, -2.6, 0)), 7, 0.28, rnd_t), 0.55, taper=0.8), M["bolt"])
    T[f"big_dart{k}"] = mesh_object(f"T_BigDart{k}", bolt_bm(jag_points(Vector((0, 0, 0)), Vector((0, -4.5, 0)), 9, 0.5, rnd_t), 0.9, taper=0.8), M["bolt"])
    T[f"crackle{k}"] = mesh_object(f"T_Crackle{k}", bolt_bm(jag_points(Vector((0, 0, 0)), Vector((0, -1.0, 0)), 4, 0.18, rnd_t), 0.18, taper=0.6), M["bolt"])
T["zap"] = mesh_object("T_Zap", spike_mesh(1.4, 0.3), M["zap"])
bm = bmesh.new()
icosphere(bm, 1, 0.14)
T["mote"] = mesh_object("T_Mote", bm, M["mote"], smooth=True)
bm = bmesh.new()
icosphere(bm, 2, 0.45)
T["orb"] = mesh_object("T_Orb", bm, M["orb"], smooth=True)
bm = bmesh.new()
lumpy(icosphere(bm, 3, 0.8), 0.16, 3.0, 2)
T["orb_shell"] = mesh_object("T_OrbShell", bm, M["orb_shell"], smooth=True)
steel = mat_toon("Steel", STEEL_T)
T["rod_shaft"] = mesh_object("T_RodShaft", rod_shaft_bm(), steel, smooth=True, outline=0.04)
bm = torus_bm(0.24, 0.055, 24, 6)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])  # outward, so the ink hull inflates
T["rod_coil"] = mesh_object("T_RodCoil", bm, steel, smooth=True, outline=0.03)
bm = crystal_mesh(0.9, 0.2, sides=6, head=0.5, tail=0.25)
bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(-math.pi / 2, 3, "X"))  # point it up
T["rod_tip"] = mesh_object("T_RodTip", bm, M["tip"], smooth=False)
T["storm"] = mesh_object("T_Storm", cloud_mesh(7), mat_toon("StormToon", STORM_T), smooth=True, outline=0.09)
T["impact"] = mesh_object("T_Impact", star_mesh(8, 1.2, 0.38, 0.02), M["impact"])
bm = bmesh.new()
icosphere(bm, 3, 1.0)
T["dome"] = mesh_object("T_Dome", bm, M["dome"], smooth=True)
bm = bmesh.new()
icosphere(bm, 2, 0.4)
T["enemy_shot"] = mesh_object("T_EnemyShot", bm, M["enemy"], smooth=True)
for name, palette in (("ring_e", ELECTRIC), ("ring_v", VIOLET)):
    T[name] = mesh_object("T_" + name, torus_bm(1.0, 0.07), mat_rim(name, palette, 3.0), smooth=True)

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
    cu.materials.append(emissive("LabelMat_" + text, (0.85, 0.93, 1.0), 0.7))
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



# ======================================================================= Thessa's shared pieces
def pop_light(name, at, f, energy, life=12, color=(0.55, 0.8, 1.0)):
    lt = light(name, color, location=at)
    key_light(lt, ((f - 1, 0), (f, energy), (f + life, 0)))
    return lt


def flicker(obs, f0, f1, every=2):
    """Shows one of `obs` at a time, cycling every `every` frames from f0 to f1: lightning re-forming."""
    for k, ob in enumerate(obs):
        shown = None
        for fr in range(f0 - 1, f1 + 2):
            vis = f0 <= fr <= f1 and ((fr - f0) // every) % len(obs) == k
            if vis != shown:
                ob.hide_render = not vis
                ob.hide_viewport = not vis
                ob.keyframe_insert("hide_render", frame=fr)
                ob.keyframe_insert("hide_viewport", frame=fr)
                shown = vis


def bolt(tag, a, b, f0, f1, width=0.45, segments=10, amp=0.45, mat="bolt", variants=3, every=2, taper=0.3):
    """A lightning bolt from a to b (world positions) from frame f0 to f1, flickering between shapes."""
    rnd = random.Random(random.random())
    obs = []
    for k in range(variants):
        me = bpy.data.meshes.new(f"{tag}_{k}")
        bolt_bm(jag_points(Vector(a), Vector(b), segments, amp, rnd), width, taper).to_mesh(me)
        me.materials.append(M[mat])
        ob = link(bpy.data.objects.new(f"{tag}_{k}", me))
        ob.visible_shadow = False
        obs.append(ob)
    flicker(obs, f0, f1, every)
    return obs


def crackles(tag, centre, f0, count, speed=(6, 12), life=(8, 14), size=(0.8, 1.3), up=0.3):
    """Little broken arcs flung out of centre."""
    for i in range(count):
        d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.2, 1) + up)).normalized()
        flying_piece(T[f"crackle{i % 3}"], f"{tag}_Crackle{i}", centre, d * random.uniform(*speed), f0, random.randint(*life), random.uniform(*size),
                     spin=(random.uniform(-8, 8), random.uniform(-8, 8), random.uniform(-8, 8)))


def zap_hit(tag, at, direction, f, size=1.0, dummy_mat=None):
    """A bolt striking: the impact frame, sparks thrown on through, broken arcs, a flash of light."""
    impact_flash(tag + "_Impact", at, f, 1.1 * size)
    burst(tag, at, direction, f, round(8 * size), "zap", cone=70, speed=(12, 22), size=(0.8 * size, 1.2 * size))
    crackles(tag, at, f, round(4 * size))
    pop_light(tag + "_Light", at, f, 600 * size)
    if dummy_mat:
        flash_dummy(dummy_mat, f)


def dart(tag, a, b, f0, f1, big=False):
    """A lightning shot flying from a to b: a glowing head and a flickering jagged tail."""
    mover = empty(tag + "_Shot")
    mover.rotation_euler = (0, 0, yaw_of((b - a).normalized()))
    key(mover, f0, loc=a, scale=0.6)
    key(mover, f0 + 1, scale=1.3 if big else 1.0)
    key(mover, f1, loc=b)
    ease(mover, "LINEAR")
    hide_outside(mover, f0, f1)
    head = inst(T["orb"], tag + "_Head")
    head.parent = mover
    head.scale = (0.9, 0.9, 0.9) if big else (0.55, 0.55, 0.55)
    hide_outside(head, f0, f1)
    if big:
        shell = inst(T["orb_shell"], tag + "_Shell")
        shell.parent = mover
        shell.scale = (0.9, 0.9, 0.9)
        hide_outside(shell, f0, f1)
    tails = []
    for k in range(3):
        t = inst(T[f"{'big_dart' if big else 'dart'}{k}"], f"{tag}_Tail{k}")
        t.parent = mover
        tails.append(t)
    flicker(tails, f0, f1, every=1)
    lt = light(tag + "_Light", (0.55, 0.8, 1.0), mover)
    key_light(lt, ((f0 - 1, 0), (f0, 500 if big else 200), (f1, 500 if big else 200), (f1 + 1, 0)))


def rod(tag, at, f0, f1=None):
    """A lightning rod planted at `at` (on the floor) at frame f0: it snaps up out of the floor with a
    flash, its crystal tip crackles while it stands, and (with f1) it sinks away at f1."""
    end = f1 if f1 is not None else LOOP + 10
    pivot = empty(tag + "_Rod")
    pivot.location = at
    key(pivot, f0 - 1, scale=0.0)
    key(pivot, f0, scale=(0.6, 0.6, 1.5))
    key(pivot, f0 + 4, scale=(1.15, 1.15, 0.85))
    key(pivot, f0 + 8, scale=1.0)
    if f1 is not None:
        key(pivot, f1, scale=1.0)
        key(pivot, f1 + 4, scale=(0.0, 0.0, 1.5))
    ease(pivot, "QUAD", "EASE_OUT")
    parts = [inst(T["rod_shaft"], tag + "_Shaft"), inst(T["rod_coil"], tag + "_Coil1"), inst(T["rod_coil"], tag + "_Coil2"), inst(T["rod_tip"], tag + "_Tip")]
    for p, z in zip(parts, (0, 1.3, 2.1, 2.85)):
        p.parent = pivot
        p.location = (0, 0, z)
        hide_outside(p, f0, end + 4)
    ring = inst(T["ring_e"], tag + "_Base")
    ring.location = Vector(at) + Vector((0, 0, 0.05))
    key(ring, f0, scale=(0.3, 0.3, 0.4))
    key(ring, f0 + 6, scale=(1.1, 1.1, 0.4))
    ease(ring, "QUAD", "EASE_OUT")
    hide_outside(ring, f0, end)
    tip = Vector(at) + Vector((0, 0, 3.3))
    impact_flash(tag + "_Plant", Vector(at) + Vector((0, 0, 1.2)), f0, 1.0)
    burst(tag + "P", Vector(at) + Vector((0, 0, 0.3)), X_AXIS, f0, 8, "zap", cone=180, speed=(10, 16), lift=(0.4, 1.2))
    ring_pulse(T["ring_e"], tag + "_PlantRing", Vector(at) + Vector((0, 0, 0.06)), f0, 14, 0.4, 3.0)
    for i, fr in enumerate(range(f0 + 10, min(end, LOOP), 14)):
        d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.6, 0.6))).normalized()
        bolt(f"{tag}_Arc{i}", tip, tip + d * random.uniform(0.7, 1.2), fr, fr + 3, width=0.14, segments=4, amp=0.18, variants=2, every=1)
    lt = light(tag + "_Glow", (0.5, 0.8, 1.0), location=tip)
    key_light(lt, ((f0 - 1, 0), (f0, 300), (f0 + 10, 60), (end, 60), (end + 1, 0)))
    return tip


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
mix.inputs["A"].default_value = (0.05, 0.06, 0.08, 1)
mix.inputs["B"].default_value = (0.08, 0.09, 0.12, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.6
floor_me.materials.append(fm)
sun = link(bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN")))
sun.data.energy = 3.0
sun.data.color = (0.92, 0.95, 1.0)
sun.rotation_euler = (math.radians(45), 0, math.radians(35))

STATIONS = {
    "Spark Bolt": Vector((-26, 11, 0)),
    "Forked Lightning": Vector((0, 11, 0)),
    "Static Step": Vector((26, 11, 0)),
    "Storm Wall": Vector((-26, -12, 0)),
    "Pylon Toss": Vector((0, -12, 0)),
    "Thunderhead": Vector((26, -12, 0)),
}
KEYS = {"Spark Bolt": "LMB", "Forked Lightning": "RMB", "Static Step": "SPACE", "Storm Wall": "Q", "Pylon Toss": "E", "Thunderhead": "R"}
for name, at in STATIONS.items():
    label(f"{KEYS[name]}  {name}", at + Vector((0, 8.5, 0.05)))

THESSA_BASE, THESSA_RIM = (0.1, 0.12, 0.26), (0.55, 0.82, 1.0)
DUMMY_BASE, DUMMY_RIM = (0.32, 0.12, 0.08), (0.95, 0.45, 0.25)
HAND_Z = 2.4
X_AXIS = Vector((1, 0, 0))


def thessa(name, at):
    ob, _ = capsule(name, at, THESSA_BASE, THESSA_RIM)
    return ob


def dummy(name, at):
    return capsule(name, at, DUMMY_BASE, DUMMY_RIM)


# ======================================================================= 1. Spark Bolt (LMB)
def spark_bolt(base):
    """Three quick, light shots, then a short pause before the next three."""
    thessa("Thessa_Spark", base + Vector((-8, 0, 0)))
    _, dm = dummy("Dummy_Spark", base + Vector((8, 0, 0)))
    hand = base + Vector((-7.1, 0, HAND_Z))
    hit = base + Vector((7.2, 0, HAND_Z))
    for c, combo in enumerate((20, 80)):
        for i in range(3):
            f = combo + i * 9
            offset = Vector((0, (i - 1) * 0.3, (1 - i) * 0.15))
            tag = f"SB{c}_{i}"
            impact_flash(tag + "_Muzzle", hand + X_AXIS * 0.4, f, 0.45)
            dart(tag, hand + offset, hit + offset * 0.5, f, f + 7)
            zap_hit(tag + "H", hit + offset * 0.5, -X_AXIS, f + 7, 0.7, dm)


# ======================================================================= 2. Forked Lightning (RMB)
def forked_lightning(base):
    """A 1s cast: a storm orb swells in her hand under crackling arcs while the lane fills; then a heavy
    bolt that bursts on the target and forks into three behind it."""
    thessa("Thessa_Fork", base + Vector((-8, 0, 0)))
    _, dm = dummy("Dummy_Fork", base + Vector((4, 0, 0)))
    hand = base + Vector((-7.0, 0, HAND_Z))
    f_cast, f_rel = 20, 20 + TIME
    lane("FL", base + Vector((-8, 0, 0)), X_AXIS, 18, 2.6, LANE, f_cast, f_rel)
    form = empty("FL_Form")
    form.location = hand
    key(form, f_cast, scale=0.1, rot=(0, 0, 0))
    key(form, f_rel, scale=1.0, rot=(1.6, 2.2, 0))
    ease(form, "BACK", "EASE_IN")
    for t in ("orb", "orb_shell"):
        p = inst(T[t], f"FL_Form_{t}")
        p.parent = form
        hide_outside(p, f_cast, f_rel - 1)
    cast_gather("FL", hand, f_cast, f_rel, "mote", 18, 2.6)
    for i, fr in enumerate(range(f_cast + 4, f_rel, 5)):
        d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.5, 1))).normalized()
        reach = 0.6 + 1.0 * (fr - f_cast) / TIME
        bolt(f"FL_Charge{i}", hand, hand + d * reach, fr, fr + 3, width=0.16, segments=4, amp=0.2, mat="bolt_v", variants=2, every=1)
    lt = light("FL_Charge", (0.6, 0.75, 1.0), location=hand)
    key_light(lt, ((f_cast, 0), (f_rel - 1, 500), (f_rel, 0)))
    # the heavy bolt
    hit = base + Vector((3.2, 0, HAND_Z))
    f_hit = f_rel + 8
    impact_flash("FL_Muzzle", hand + X_AXIS * 0.6, f_rel, 1.0)
    dart("FL_Bolt", hand, hit, f_rel, f_hit, big=True)
    zap_hit("FLH", hit, X_AXIS, f_hit, 1.6, dm)
    ring_pulse(T["ring_v"], "FL_Ring", hit, f_hit, 14, 0.4, 3.0, flat=False, rot=(0, math.radians(55), 0))
    # it forks: three bolts fanning out behind the target
    for k, a in enumerate((-28, 0, 28)):
        d = Matrix.Rotation(math.radians(a), 3, "Z") @ X_AXIS
        end = hit + d * 9 + Vector((0, 0, -0.6))
        bolt(f"FL_Fork{k}", hit, end, f_hit + 1, f_hit + 12, width=0.5, segments=10, amp=0.5, mat="bolt_v")
        zap_hit(f"FLF{k}", end, d, f_hit + 6, 0.6)


# ======================================================================= 3. Static Step (SPACE)
def static_step(base):
    """A blink that leaves a rod where she stood; recast within 3s, she snaps back and leaves another
    where she recast."""
    a = base + Vector((-6, 0, 0))
    b = base + Vector((6, 0, 0))
    t = thessa("Thessa_Step", a)
    za = Vector(t.location).z
    f_go, f_back = 30, 130  # 1.7s apart, inside the 3s recast window
    key(t, 1, loc=Vector((a.x, a.y, za)))
    key(t, f_go - 1, loc=Vector((a.x, a.y, za)))
    key(t, f_go, loc=Vector((b.x, b.y, za)))
    key(t, f_back - 1, loc=Vector((b.x, b.y, za)))
    key(t, f_back, loc=Vector((a.x, a.y, za)))
    ease(t, "CONSTANT")
    for f, src, dst, tag in ((f_go, a, b, "SS1"), (f_back, b, a, "SS2")):
        for at, n in ((src, "Out"), (dst, "In")):
            centre = at + Vector((0, 0, 2.0))
            impact_flash(f"{tag}_{n}", centre, f, 1.3)
            burst(f"{tag}{n}", centre, X_AXIS, f, 10, "zap", cone=180, speed=(10, 18), lift=(-0.3, 1.0))
            crackles(f"{tag}{n}", centre, f, 5)
            ring_pulse(T["ring_e"], f"{tag}_{n}Ring", at + Vector((0, 0, 0.06)), f, 14, 0.5, 3.0)
            pop_light(f"{tag}_{n}Light", centre, f, 800)
        # the streak she leaves along the blink
        bolt(f"{tag}_Streak", src + Vector((0, 0, 2.0)), dst + Vector((0, 0, 2.0)), f, f + 6, width=0.7, segments=14, amp=0.6, every=1)
        rod(f"{tag}R", Vector((src.x, src.y, 0)), f + 1)
    label("recast", b + Vector((0, 3.5, 0.05)))


# ======================================================================= 4. Storm Wall (Q)
def storm_wall(base):
    """A wall of lightning raised in front of her for 2s: crackling posts and rails over a glowing seam
    in the floor. An enemy shot breaks against it. Then it bursts apart into sparks. (Laid out facing
    the camera: she aims along +Y, so the wall runs along X.)"""
    thessa("Thessa_Wall", base + Vector((0, -6, 0)))
    _, dm = dummy("Dummy_Wall", base + Vector((1.5, 6, 0)))
    Y_AXIS = Vector((0, 1, 0))
    cy = base.y - 2.5
    f0, f1 = 20, 20 + 2 * TIME
    half, top = 4.6, 4.2
    seam = link(bpy.data.objects.new("SW_Seam", bpy.data.meshes.new("SW_SeamMesh")))
    path_ribbon([Vector((base.x + x, cy, 0.05)) for x in (-half - 0.4, 0, half + 0.4)], 1.0).to_mesh(seam.data)
    m = mat_strip("SW_SeamMat", ELECTRIC, 1.3, flicker=True)
    seam.data.materials.append(m)
    seam.visible_shadow = False
    key_value(m, "Fade", ((f0 - 1, 0.0), (f0 + 3, 1.0), (f1, 1.0), (f1 + 10, 0.0)), "QUAD")
    hide_outside(seam, f0, f1 + 10)
    for i in range(7):
        x = base.x - half + i * (2 * half / 6)
        g = f0 + abs(i - 3)  # it rises from the middle outward
        bolt(f"SW_Post{i}", Vector((x, cy, 0.1)), Vector((x + random.uniform(-0.3, 0.3), cy, top)), g, f1, width=0.32, segments=8, amp=0.35)
        burst(f"SW_Rise{i}", Vector((x, cy, 0.2)), Y_AXIS, g, 3, "zap", cone=180, speed=(8, 12), lift=(1.2, 2.0))
    for j, h in enumerate((1.0, 2.3, 3.6)):
        bolt(f"SW_Rail{j}", Vector((base.x - half - 0.2, cy, h)), Vector((base.x + half + 0.2, cy, h)), f0 + 4, f1, width=0.24, segments=16, amp=0.3)
    for fr in range(f0 + 2, f1, 3):
        at = Vector((base.x + random.uniform(-half, half), cy + random.uniform(-0.3, 0.3), random.uniform(0.2, 1.0)))
        flying_piece(T["mote"], f"SW_Mote{fr}", at, Vector((0, 0, random.uniform(2.5, 4))), fr, 20, random.uniform(0.6, 1.0))
    lt = light("SW_Light", (0.55, 0.8, 1.0), location=Vector((base.x, cy, 2.0)))
    key_light(lt, ((f0 - 1, 0), (f0 + 2, 700), (f1, 450), (f1 + 6, 0)))
    # an enemy shot breaks against it
    f_fire, f_block = f0 + 40, f0 + 56
    src = base + Vector((1.5, 4.8, HAND_Z))
    contact = Vector((base.x + 1.0, cy + 0.4, HAND_Z))
    shot = inst(T["enemy_shot"], "SW_EnemyShot")
    key(shot, f_fire, loc=src, scale=0.8)
    key(shot, f_block, loc=contact, scale=1.0)
    ease(shot, "LINEAR")
    hide_outside(shot, f_fire, f_block)
    zap_hit("SWB", contact, Y_AXIS, f_block, 1.3)
    for k in range(4):
        d = Vector((random.uniform(-1, 1), random.uniform(0.2, 1), random.uniform(-0.5, 0.8))).normalized()
        bolt(f"SW_Lash{k}", contact, contact + d * random.uniform(1.4, 2.2), f_block, f_block + 5, width=0.2, segments=5, amp=0.25, variants=2, every=1)
    # it bursts apart
    for i in range(16):
        at = Vector((base.x + random.uniform(-half, half), cy, random.uniform(0.3, top)))
        flying_piece(T["mote"], f"SW_End{i}", at, Vector((random.uniform(-2, 2), random.uniform(-2, 2), random.uniform(2, 5))), f1 + 1, random.randint(14, 22), random.uniform(0.7, 1.1))
    for i in range(3):
        crackles(f"SWE{i}", Vector((base.x + (i - 1) * 3, cy, 2.0)), f1 + 1, 3, up=0.6)


# ======================================================================= 5. Pylon Toss (E)
def pylon_toss(base):
    """She throws a rod: it tumbles along an arc trailing sparks and plants itself with a flash."""
    thessa("Thessa_Toss", base + Vector((-8, 0, 0)))
    hand = base + Vector((-7.0, 0, HAND_Z + 0.4))
    landing = base + Vector((4, 0, 0))
    f0, f_land = 20, 44
    steps = 24
    path = []
    for i in range(steps + 1):
        s = i / steps
        p = hand.lerp(landing + Vector((0, 0, 1.4)), s)
        p.z += 5.0 * 4 * s * (1 - s)
        path.append(p)
    flight = empty("PT_Flight")
    for i, p in enumerate(path):
        key(flight, f0 + round(i / steps * (f_land - f0)), loc=p, rot=(0, -i / steps * math.tau * 1.25, 0))
    ease(flight, "LINEAR")
    for p, z in zip((inst(T["rod_shaft"], "PT_FShaft"), inst(T["rod_coil"], "PT_FCoil"), inst(T["rod_tip"], "PT_FTip")), (-1.4, 0.0, 1.45)):
        p.parent = flight
        p.location = (0, 0, z)
        hide_outside(p, f0, f_land - 1)
    arc = link(bpy.data.objects.new("PT_Arc", bpy.data.meshes.new("PT_ArcMesh")))
    path_ribbon(path, 0.5, twist=1.0).to_mesh(arc.data)
    m = mat_arc("PT_ArcMat", ELECTRIC, 2.8, tail=0.45)
    arc.data.materials.append(m)
    arc.visible_shadow = False
    key_value(m, "Head", ((f0, 0.0), (f_land, 1.0), (f_land + 8, 1.45)))
    hide_outside(arc, f0, f_land + 8)
    trail("PTM", "mote", hand, landing + Vector((0, 0, 2)), f0, f_land, every=2, size=(0.6, 1.0))
    tip = rod("PTR", Vector((landing.x, landing.y, 0)), f_land)
    for i in range(5):
        a = i / 5 * math.tau
        poof(T["storm"], f"PT_Dust{i}", Vector((landing.x, landing.y, 0.4)) + Vector((math.cos(a), math.sin(a), 0)) * 0.9, f_land, 26, 0.55, (math.cos(a) * 1.4, math.sin(a) * 1.4, 0.6))


# ======================================================================= 6. Thunderhead (R)
def thunderhead(base):
    """Rods already stand on the field. She calls the storm: storm clouds roll in over every rod and
    lightning strikes each one, exploding in a dome of light that throws arcs and sparks out."""
    t = thessa("Thessa_Storm", base + Vector((-9, -5, 0)))
    spots = [Vector((-4.5, 3.0, 0)), Vector((5.0, 2.0, 0)), Vector((0.5, -4.5, 0))]
    tips = []
    for i, s in enumerate(spots):
        tips.append(rod(f"TH{i}R", base + s, 6 + i * 4, 72 + i * 2))
    dms = []
    for name, off in (("A", (6.8, 3.6)), ("B", (2.2, -5.2))):
        _, dm = dummy("Dummy_Storm" + name, base + Vector((off[0], off[1], 0)))
        dms.append(dm)
    # the call: a bolt from her raised hand into the sky
    f_call = 50
    hand = Vector(t.location) + Vector((0, 0, 2.6))
    bolt("TH_Call", hand, hand + Vector((0.5, 0, 14)), f_call, f_call + 6, width=0.6, segments=12, amp=0.6, every=1)
    impact_flash("TH_CallFlash", hand, f_call, 1.2)
    crackles("THC", hand, f_call, 5, up=1.0)
    for i, s in enumerate(spots):
        sky = base + s + Vector((0, 0, 13))
        for k in range(3):
            off = Vector((random.uniform(-1.5, 1.5), random.uniform(-1.5, 1.5), random.uniform(-0.5, 0.5)))
            poof(T["storm"], f"TH_Cloud{i}_{k}", sky + off, f_call + 4 + k * 2, 60, random.uniform(1.6, 2.2), (0, 0, 0.5))
    # each rod is struck and explodes
    for i, (s, tip) in enumerate(zip(spots, tips)):
        f = 70 + i * 2
        ground = base + s
        sky = ground + Vector((0, 0, 13))
        bolt(f"TH_Strike{i}", sky, tip, f, f + 8, width=1.1, segments=16, amp=0.9, every=1, taper=0.1)
        bolt(f"TH_StrikeB{i}", sky + Vector((1, 0.5, 0)), tip, f + 1, f + 6, width=0.45, segments=12, amp=1.1, mat="bolt_v", every=1)
        centre = ground + Vector((0, 0, 1.6))
        impact_flash(f"TH_Boom{i}", centre, f + 2, 2.6)
        dome = inst(T["dome"], f"TH_Dome{i}")
        dome.location = centre
        key(dome, f + 1, scale=0.2)
        key(dome, f + 7, scale=2.4)
        key(dome, f + 12, scale=2.7)
        key(dome, f + 14, scale=0.0)
        ease(dome, "QUAD", "EASE_OUT")
        hide_outside(dome, f + 1, f + 14)
        ring_pulse(T["ring_e"], f"TH_Ring{i}", ground + Vector((0, 0, 0.08)), f + 2, 18, 0.5, 5.0)
        ring_pulse(T["ring_v"], f"TH_Ring2{i}", ground + Vector((0, 0, 0.06)), f + 4, 22, 0.5, 4.0)
        burst(f"THB{i}", centre, X_AXIS, f + 2, 16, "zap", cone=180, speed=(14, 24), lift=(-0.2, 1.0))
        crackles(f"THX{i}", centre, f + 2, 8)
        for k in range(5):
            d = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.3, 0.6))).normalized()
            bolt(f"TH_Lash{i}_{k}", centre, centre + d * random.uniform(2.2, 3.4), f + 2, f + 8, width=0.24, segments=6, amp=0.35, variants=2, every=1)
        pop_light(f"TH_Light{i}", centre, f + 2, 2500, 18)
    for dm in dms:
        flash_dummy(dm, 74)


# ======================================================================= build all stations
spark_bolt(STATIONS["Spark Bolt"])
forked_lightning(STATIONS["Forked Lightning"])
static_step(STATIONS["Static Step"])
storm_wall(STATIONS["Storm Wall"])
pylon_toss(STATIONS["Pylon Toss"])
thunderhead(STATIONS["Thunderhead"])

# bloom
ng = bpy.data.node_groups.new("Bloom", "CompositorNodeTree")
ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
rl = ng.nodes.new("CompositorNodeRLayers")
rl.scene = sc
glare = ng.nodes.new("CompositorNodeGlare")
for name, value in (("Type", "Bloom"), ("Threshold", 0.9), ("Size", 0.6), ("Strength", 0.5), ("Quality", "Medium")):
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

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "thessa_kit.blend"))
print("SAVED")

if STILLS:
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.resolution_percentage = 60
    for f in (27, 76, 100):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, "stills", f"overview_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
