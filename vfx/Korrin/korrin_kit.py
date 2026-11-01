"""Korrin the Emberfist's kit as stylised (anime / cartoon) 3D effects, six stations in one scene,
for review in Blender's viewport. Same toon language as Liora's kit (hard colour bands, ink-outlined
cel shapes, flickering ribbons, streak bursts); the shared helpers are copied from liora_kit.py.

    blender -b --factory-startup -P korrin_kit.py -- [stills]
Builds korrin_kit.blend. With "stills", also renders a few overview frames into stills/.

The timeline runs at TIME frames per real second (2x slow motion at 30 fps) and loops every LOOP
frames. Stations, back row then front:
  Ember Jab (LMB) | Searing Haymaker (RMB) | Blaze Rush (SPACE)
  Kindling Guard (Q) | Cinder Chain (E) | Eruption (R)
Scorch (the mark his abilities apply and consume) shows as a flame over the target's head and an
ember ring at its feet; stuns show as outlined gold stars circling the head.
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
random.seed(9)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "KorrinKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.016, 0.012, 0.011, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

# band palettes: white core -> light tint -> main -> dark edge
FIRE = [(1, 1, 0.9), (1.0, 0.82, 0.3), (1.0, 0.42, 0.05), (0.5, 0.07, 0.02)]
EMBER = [(1, 0.95, 0.75), (1.0, 0.7, 0.25), (0.95, 0.32, 0.04), (0.4, 0.06, 0.02)]
SUN = [(1, 1, 1), (1.0, 0.95, 0.7), (1.0, 0.8, 0.25), (0.55, 0.32, 0.04)]
SOOT = [(0.62, 0.52, 0.45), (0.45, 0.37, 0.32), (0.3, 0.25, 0.22), (0.14, 0.12, 0.11)]
# flame bands (core -> tip), for the opaque outlined fire shapes
FLAME = [(1.0, 0.97, 0.72), (1.0, 0.78, 0.18), (1.0, 0.4, 0.04), (0.62, 0.08, 0.02)]
# toon palettes for lit, outlined shapes (shadow, mid, light)
SMOKE_T = ((0.07, 0.06, 0.06), (0.19, 0.16, 0.15), (0.36, 0.31, 0.29))
BASALT_T = ((0.07, 0.05, 0.05), (0.17, 0.13, 0.12), (0.32, 0.25, 0.22))
IRON_T = ((0.1, 0.08, 0.08), (0.28, 0.24, 0.23), (0.62, 0.52, 0.46))
STAR_T = ((0.85, 0.45, 0.04), (1.0, 0.8, 0.15), (1.0, 0.97, 0.6))
INK = (0.02, 0.02, 0.02)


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



# ======================================================================= Korrin's materials and meshes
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


def fist_mesh():
    """A chunky cartoon fist punching along +Y: a rounded block, four knuckles and a thumb."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Diagonal((1.0, 0.85, 0.8, 1)))
    bmesh.ops.bevel(bm, geom=bm.edges[:], offset=0.2, segments=3, profile=0.5, affect="EDGES")
    for i in range(4):
        for v in icosphere(bm, 1, 0.17):
            v.co += Vector((-0.36 + i * 0.24, 0.4, 0.16))
    for v in icosphere(bm, 1, 0.2):
        v.co = Vector((v.co.x * 0.9, v.co.y * 1.6, v.co.z)) + Vector((-0.5, 0.18, -0.12))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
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


def link_mesh():
    bm = torus_bm(0.22, 0.065, 16, 6)
    for v in bm.verts:
        v.co.y *= 1.7
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])  # outward, so the ink hull inflates
    return bm


# ======================================================================= templates
ICE = [(1, 1, 1), (0.7, 0.85, 1.0), (0.3, 0.55, 1.0), (0.05, 0.15, 0.4)]
M = {
    "ember": mat_rim("Ember", EMBER, 4.5),
    "ember_spike": mat_strip("EmberSpike", FIRE, 3.2, fade_u=True),
    "thrust": mat_strip("Thrust", FIRE, 2.6, fade_u=True),
    "speed_line": mat_strip("FireLine", EMBER, 2.2, fade_u=True),
    "crack": mat_strip("Crack", FIRE, 2.6, fade_u=True),
    "flame": mat_flame("Flame", FLAME),
    "fist": mat_flame("FistFlame", FLAME, 1.7),
    "impact": emissive("ImpactFlash", (1.0, 0.96, 0.85), 6.0),
    "enemy": mat_rim("EnemyOrb", ICE, 3.0),
}
T = {}
for i in range(3):
    T[f"flame{i}"] = mesh_object(f"T_Flame{i}", flame_mesh(i + 1, curl=(0.25, 0.4, 0.15)[i]), M["flame"], smooth=True, outline=0.05)
T["fist"] = mesh_object("T_Fist", fist_mesh(), M["fist"], smooth=True, outline=0.06)
bm = bmesh.new()
icosphere(bm, 1, 0.16)
T["ember"] = mesh_object("T_Ember", bm, M["ember"], smooth=True)
T["ember_spike"] = mesh_object("T_EmberSpike", spike_mesh(1.5, 0.36), M["ember_spike"])
T["thrust"] = mesh_object("T_Thrust", spike_mesh(3.4, 1.1), M["thrust"])
T["speed_line"] = mesh_object("T_FireLine", spike_mesh(2.6, 0.22), M["speed_line"])
for name, seed in (("smoke", 4), ("smoke2", 11)):
    T[name] = mesh_object("T_" + name, cloud_mesh(seed), mat_toon("Toon_" + name, SMOKE_T), smooth=True, outline=0.09)
basalt = mat_toon("Basalt", BASALT_T)
T["rock"] = mesh_object("T_Rock", crystal_mesh(0.7, 0.22, sides=4, head=0.45, tail=0.35), basalt, outline=0.05)
T["impact"] = mesh_object("T_Impact", star_mesh(8, 1.2, 0.38, 0.02), M["impact"])
T["star"] = mesh_object("T_Star", star_mesh(5, 0.42, 0.19, 0.12), mat_toon("StarToon", STAR_T), outline=0.045)
iron = mat_toon("Iron", IRON_T)
T["link"] = mesh_object("T_Link", link_mesh(), iron, smooth=True, outline=0.03)
T["hook"] = mesh_object("T_Hook", crystal_mesh(1.1, 0.26, sides=4, head=0.55, tail=0.15), iron, outline=0.04)
for i in range(3):
    T[f"crack{i}"] = mesh_object(f"T_Crack{i}", crack_mesh(i), M["crack"])
for name, palette, strength in (("ring_fire", FIRE, 3.0), ("ring_ember", EMBER, 3.0), ("ring_soot", SOOT, 1.2)):
    T[name] = mesh_object("T_" + name, torus_bm(1.0, 0.07), mat_rim(name, palette, strength), smooth=True)
bm = bmesh.new()
icosphere(bm, 2, 0.45)
T["enemy_orb"] = mesh_object("T_EnemyOrb", bm, M["enemy"], smooth=True)
bm = bmesh.new()
icosphere(bm, 1, 0.16)
T["enemy_mote"] = mesh_object("T_EnemyMote", bm, M["enemy"], smooth=True)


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


def scorch(tag, ground, f0, f1, consumed):
    """Scorch on the target standing at ground: a flame flickering over its head, an ember ring at its
    feet, embers rising off it. Consumed, it bursts in a flash; otherwise it gutters out."""
    head = ground + Vector((0, 0, 5.2))
    fl = inst(T["flame0"], tag + "_Mark")
    fl.location = head
    key(fl, f0 - 1, scale=0.0)
    key(fl, f0, scale=0.2)
    key(fl, f0 + 6, scale=0.85)
    key(fl, f0 + 9, scale=0.7)
    for i, f in enumerate(range(f0 + 15, f1 - 5, 7)):
        key(fl, f, scale=(0.7 * (1 + 0.08 * math.sin(i * 2.1)), 0.7, 0.7 * (1 + 0.14 * math.cos(i * 1.7))))
    key(fl, f1, scale=1.3 if consumed else 0.0)
    if consumed:
        key(fl, f1 + 3, scale=0.0)
    ease(fl, "QUAD", "EASE_OUT")
    hide_outside(fl, f0, f1 + 3)
    ring = inst(T["ring_ember"], tag + "_MarkRing")
    ring.location = ground + Vector((0, 0, 0.06))
    key(ring, f0 - 1, rot=(0, 0, 0), scale=(0, 0, 0.6))
    key(ring, f0 + 8, scale=(1.4, 1.4, 0.6))
    key(ring, f1, rot=(0, 0, (f1 - f0) / TIME * 2), scale=(1.4, 1.4, 0.6))
    key(ring, f1 + 5, scale=(2.6, 2.6, 0.2) if consumed else (0, 0, 0.6))
    ease(ring, "QUAD", "EASE_OUT")
    hide_outside(ring, f0, f1 + 5)
    for fr in range(f0 + 4, f1, 6):
        a = random.uniform(0, math.tau)
        at = ground + Vector((math.cos(a) * 0.9, math.sin(a) * 0.9, random.uniform(0.6, 4.0)))
        flying_piece(T["ember"], f"{tag}_Rise{fr}", at, Vector((0, 0, 2.6)), fr, 24, random.uniform(0.6, 1.0))
    if consumed:
        impact_flash(tag + "_Consume", head + Vector((0, 0, -0.6)), f1, 1.1)
        burst(tag + "C", head + Vector((0, 0, -1.2)), X_AXIS, f1, 10, "ember_spike", speed=(10, 16), lift=(-0.2, 0.8))


def stun_stars(tag, ground, f0, f1):
    """Cartoon stun: outlined gold stars circling the head."""
    spin = empty(tag + "_Stun")
    spin.location = ground + Vector((0, 0, 5.0))
    turns = (f1 - f0) / TIME * 1.6
    key(spin, f0, rot=(0, 0, 0), scale=0.0)
    key(spin, f0 + 5, scale=1.2)
    key(spin, f0 + 8, scale=1.0)
    key(spin, f1 - 4, rot=(0, 0, turns * math.tau), scale=1.0)
    key(spin, f1, scale=0.0)
    ease(spin, "LINEAR", paths=["rotation"])
    ease(spin, "QUAD", "EASE_OUT", paths=["scale"])
    for i in range(3):
        a = i / 3 * math.tau
        st = inst(T["star"], f"{tag}_Star{i}")
        st.parent = spin
        st.location = (math.cos(a) * 1.0, math.sin(a) * 1.0, 0.18 * math.sin(a * 2))
        st.rotation_euler = (math.radians(35), 0, a)
        hide_outside(st, f0, f1)


def hit_spark(tag, contact, direction, f, size=1.0, sparks=8):
    """The basic punch impact: an impact star, ember streaks thrown on through, a flash of light."""
    impact_flash(tag + "_Impact", contact, f, 1.1 * size)
    burst(tag, contact, direction, f, sparks, "ember_spike", cone=60, speed=(12, 20), size=(0.8 * size, 1.2 * size))
    burst(tag + "E", contact, direction, f, sparks // 2, "ember", cone=90, speed=(5, 10), size=(0.7, 1.1), life=(14, 22))
    pop_light(tag + "_Light", contact, f, 500 * size)


def jab(tag, hand, contact, f):
    """A quick straight: a flaming fist snapping out under a thrust smear, sparks on contact."""
    fist = inst(T["fist"], tag + "_Fist")
    fist.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(fist, f - 4, loc=hand, scale=0.35)
    key(fist, f, loc=contact - X_AXIS * 0.5, scale=1.0)
    key(fist, f + 3, loc=contact - X_AXIS * 0.7, scale=0.0)
    ease(fist, "QUAD", "EASE_OUT")
    hide_outside(fist, f - 4, f + 3)
    flying_piece(T["thrust"], tag + "_Thrust", hand + X_AXIS * 0.6, X_AXIS * 24, f - 3, 8, 1.5)
    ring_pulse(T["ring_fire"], tag + "_Ring", contact, f, 9, 0.2, 1.5, flat=False, rot=SHOCK_ROT)
    for k in range(2):
        off = Vector((0, random.uniform(-0.6, 0.6), random.uniform(-0.4, 0.5)))
        flying_piece(T["speed_line"], f"{tag}_Line{k}", hand + off, X_AXIS * 18, f - 3 + k, 7, 0.8)
    hit_spark(tag, contact, X_AXIS, f)


def uppercut(tag, chest, contact, f_start, f_hit, dummy, dummy_mat, scorch_until):
    """The third hit: embers gather into a low fist, which rises under a vertical crescent; the target
    is popped up and Scorched."""
    low = chest + X_AXIS * 0.6 + Vector((0, 0, -1.0))
    cast_gather(tag, low, f_start, f_hit - 3, "ember", 10, 1.8)
    fist = inst(T["fist"], tag + "_Fist")
    key(fist, f_start, loc=low, rot=(0, 0, yaw_of(X_AXIS)), scale=0.3)
    key(fist, f_hit - 4, loc=low, rot=(0, 0, yaw_of(X_AXIS)), scale=0.7)
    key(fist, f_hit, loc=contact, rot=(math.radians(55), 0, yaw_of(X_AXIS)), scale=1.0)
    key(fist, f_hit + 4, loc=contact + Vector((0, 0, 1.2)), scale=0.0)
    ease(fist, "QUAD", "EASE_OUT")
    hide_outside(fist, f_start, f_hit + 4)
    double_swoosh(tag, chest, (math.radians(90), 0, 0), 2.4, -60, 85, 1.3, f_hit - 4, f_hit + 2)
    impact_flash(tag + "_Impact", contact, f_hit, 1.6)
    burst(tag, contact, X_AXIS, f_hit, 12, "ember_spike", cone=70, speed=(12, 22), lift=(0.5, 1.6))
    burst(tag + "E", contact, X_AXIS, f_hit, 8, "ember", cone=120, speed=(6, 12), lift=(0.4, 1.4), life=(16, 26))
    pop_light(tag + "_Light", contact, f_hit, 900, 16)
    flash_dummy(dummy_mat, f_hit)
    rest = Vector(dummy.location)
    key(dummy, f_hit - 1, loc=rest)
    key(dummy, f_hit + 7, loc=rest + Vector((0.4, 0, 1.1)))
    key(dummy, f_hit + 18, loc=rest)
    ease(dummy, "QUAD", "EASE_OUT")
    scorch(tag + "S", rest - Vector((0, 0, 0.75)), f_hit + 2, scorch_until, consumed=False)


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
mix.inputs["A"].default_value = (0.08, 0.07, 0.065, 1)
mix.inputs["B"].default_value = (0.12, 0.1, 0.09, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.6
floor_me.materials.append(fm)
sun = link(bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN")))
sun.data.energy = 3.0
sun.data.color = (1.0, 0.95, 0.88)
sun.rotation_euler = (math.radians(45), 0, math.radians(35))

STATIONS = {
    "Ember Jab": Vector((-26, 11, 0)),
    "Searing Haymaker": Vector((0, 11, 0)),
    "Blaze Rush": Vector((26, 11, 0)),
    "Kindling Guard": Vector((-26, -12, 0)),
    "Cinder Chain": Vector((0, -12, 0)),
    "Eruption": Vector((26, -12, 0)),
}
KEYS = {"Ember Jab": "LMB", "Searing Haymaker": "RMB", "Blaze Rush": "SPACE", "Kindling Guard": "Q", "Cinder Chain": "E", "Eruption": "R"}
for name, at in STATIONS.items():
    label(f"{KEYS[name]}  {name}", at + Vector((0, 8.5, 0.05)))

KORRIN_BASE, KORRIN_RIM = (0.26, 0.1, 0.06), (1.0, 0.55, 0.15)
DUMMY_BASE, DUMMY_RIM = (0.08, 0.12, 0.25), (0.4, 0.65, 1.0)
HAND_Z = 2.4
X_AXIS = Vector((1, 0, 0))
SHOCK_ROT = (0, math.radians(55), 0)  # a ring facing +X, leaned back toward the camera


def korrin(name, at):
    ob, _ = capsule(name, at, KORRIN_BASE, KORRIN_RIM)
    return ob


def dummy(name, at):
    return capsule(name, at, DUMMY_BASE, DUMMY_RIM)


def hold(ob, frame):
    key(ob, frame, loc=Vector(ob.location), rot=Vector(ob.rotation_euler), scale=Vector(ob.scale))


# ======================================================================= 1. Ember Jab (LMB)
def ember_jab(base):
    k = korrin("Korrin_Jab", base + Vector((-2.6, 0, 0)))
    d, dm = dummy("Dummy_Jab", base + Vector((2.6, 0, 0)))
    rest = Vector(k.location)
    hand = base + Vector((-1.6, 0, HAND_Z))
    face = base + Vector((1.85, 0, HAND_Z))
    hold(k, 1)
    hold(d, 1)
    for f in (24, 52):  # jab, jab: he snaps forward and back with each one
        key(k, f - 4, loc=rest)
        key(k, f, loc=rest + X_AXIS * 0.45)
        key(k, f + 8, loc=rest)
        jab(f"LJ{f}", hand, face, f)
        flash_dummy(dm, f)
        key(d, f - 1, loc=Vector(d.location))
        key(d, f + 2, loc=Vector(d.location) + X_AXIS * 0.25)
        key(d, f + 8, loc=Vector(d.location))
    # the uppercut: he dips, then rises into it
    f_up, f_hit = 70, 87
    key(k, f_up, loc=rest, scale=1.0)
    key(k, f_hit - 4, loc=rest + Vector((0.2, 0, -0.35)), scale=(1.1, 1.1, 0.85))
    key(k, f_hit + 2, loc=rest + Vector((0.6, 0, 0.5)), scale=(0.92, 0.92, 1.15))
    key(k, f_hit + 14, loc=rest, scale=1.0)
    ease(k, "QUAD", "EASE_OUT")
    uppercut("LJU", base + Vector((-2.2, 0, 2.0)), face + Vector((0, 0, 0.8)), f_up, f_hit, d, dm, f_hit + 140)


# ======================================================================= 2. Searing Haymaker (RMB)
def haymaker(base, f_cast, scorched, tag):
    """A 0.45s wind-up (fist drawn back, flames licking it, embers gathering), then a giant flaming
    fist and a horizontal crescent. Against a Scorched target: Scorch bursts and stars circle it."""
    f_hit = f_cast + round(0.45 * TIME)
    k = bpy.data.objects["Korrin_Haymaker"]
    d = bpy.data.objects["Dummy_Haymaker"]
    dm = d.data.materials[0]
    rest_k = Vector(k.location)
    rest_d = Vector(k.location) + X_AXIS * 5.6
    back = base + Vector((-4.4, 0.6, HAND_Z + 0.3))
    face = base + Vector((1.6, 0, HAND_Z))
    # wind-up: he rears back, the fist swells behind him in flame
    key(k, f_cast, loc=rest_k, rot=(0, 0, 0))
    key(k, f_hit - 4, loc=rest_k - X_AXIS * 0.4, rot=(0, math.radians(-14), 0))
    key(k, f_hit, loc=rest_k + X_AXIS * 0.9, rot=(0, math.radians(16), 0))
    key(k, f_hit + 20, loc=rest_k, rot=(0, 0, 0))
    ease(k, "QUAD", "EASE_OUT")
    fist = inst(T["fist"], tag + "_Fist")
    key(fist, f_cast, loc=back, rot=(0, 0, yaw_of(X_AXIS)), scale=0.2)
    key(fist, f_hit - 3, loc=back - X_AXIS * 0.4, scale=1.0)
    key(fist, f_hit, loc=face - X_AXIS * 0.6, scale=1.2)
    ease(fist, "BACK", "EASE_OUT")
    hide_outside(fist, f_cast, f_hit)
    for i in range(3):
        fl = inst(T[f"flame{i}"], f"{tag}_Lick{i}")
        fl.parent = fist
        fl.location = (-0.4 + i * 0.4, -0.35, 0.2)
        fl.rotation_euler = (math.radians(-30), 0, math.radians(90))
        for j, f in enumerate(range(f_cast, f_hit + 1, 4)):
            key(fl, f, scale=0.55 + 0.18 * math.sin(j * 1.9 + i))
        hide_outside(fl, f_cast, f_hit)
    cast_gather(tag, back, f_cast, f_hit - 3, "ember", 16, 2.6)
    lt = light(tag + "_Charge", (1.0, 0.5, 0.15), location=back)
    key_light(lt, ((f_cast, 0), (f_hit - 1, 500), (f_hit, 0)))
    # the punch: a giant fist flies on through, a crescent sweeps round, the impact frame
    flying_piece(T["fist"], tag + "_Ghost", face - X_AXIS * 0.6, X_AXIS * 30, f_hit, 9, 2.2)
    double_swoosh(tag, base + Vector((-3.6, 0, HAND_Z)), (0, 0, 0), 3.4, -75, 35, 1.7, f_hit - 3, f_hit + 2)
    for kk in range(3):
        flying_piece(T["thrust"], f"{tag}_Thrust{kk}", face + Vector((0, random.uniform(-0.8, 0.8), random.uniform(-0.6, 0.6))), X_AXIS * 30, f_hit + kk, 9, 1.4)
    impact_flash(tag + "_Impact", face, f_hit, 2.3)
    burst(tag, face, X_AXIS, f_hit, 14, "ember_spike", cone=50, speed=(16, 28), size=(1.1, 1.6))
    burst(tag + "E", face, X_AXIS, f_hit, 8, "ember", cone=80, speed=(8, 14), life=(16, 26))
    ring_pulse(T["ring_fire"], tag + "_Ring", face, f_hit, 14, 0.4, 3.2, flat=False, rot=SHOCK_ROT)
    ring_pulse(T["ring_soot"], tag + "_Floor", Vector((face.x, face.y, 0.06)), f_hit, 20, 0.5, 4.0)
    for i in range(4):
        poof(T["smoke" if i % 2 else "smoke2"], f"{tag}_Smoke{i}", face + X_AXIS * (1.5 + i * 0.6) + Vector((0, random.uniform(-1, 1), random.uniform(-1.2, 0.6))),
             f_hit + 1 + i, 30, random.uniform(0.8, 1.2), (2.0, random.uniform(-1, 1), 1.0))
    pop_light(tag + "_Light", face, f_hit, 1600, 18)
    flash_dummy(dm, f_hit)
    key(d, f_hit - 1, loc=rest_d, rot=(0, 0, 0))
    key(d, f_hit + 6, loc=rest_d + X_AXIS * 1.3, rot=(0, math.radians(18), 0))
    key(d, f_hit + 40, loc=rest_d + X_AXIS * 1.3, rot=(0, math.radians(10), 0))
    key(d, f_hit + 60, loc=rest_d, rot=(0, 0, 0))
    ease(d, "QUAD", "EASE_OUT")
    if scorched:
        scorch(tag + "S", Vector((rest_d.x, rest_d.y, 0)), 2, f_hit, consumed=True)
        stun_stars(tag, Vector((rest_d.x + 1.3, rest_d.y, 0)), f_hit + 3, f_hit + 3 + round(0.6 * TIME))


# ======================================================================= 3. Blaze Rush (SPACE)
def blaze_rush(base, f0):
    """A charge in a streak of fire: a smoky, fiery push-off, flames bursting up along the path, a fire
    ribbon behind him; the next jab skips to the uppercut."""
    start = base + Vector((-9, 0, 0))
    end = base + Vector((1.0, 0, 0))
    f_end = f0 + 15
    k = korrin("Korrin_Rush", start)
    d, dm = dummy("Dummy_Rush", base + Vector((3.8, 0, 0)))
    rest = Vector(k.location)
    hold(d, 1)
    key(k, 1, loc=rest, rot=(0, 0, 0), scale=1.0)
    key(k, f0 - 3, loc=rest - X_AXIS * 0.3, rot=(0, math.radians(-8), 0), scale=(1.05, 1.05, 0.9))
    key(k, f0 + 2, rot=(0, math.radians(22), 0), scale=(1.15, 1.0, 0.9))
    key(k, f_end, loc=rest + X_AXIS * 10, rot=(0, math.radians(14), 0), scale=(1.1, 1.0, 0.92))
    key(k, f_end + 6, loc=rest + X_AXIS * 10, rot=(0, 0, 0), scale=1.0)
    # the uppercut out of the rush
    f_hit = f_end + 12
    key(k, f_hit - 4, loc=rest + X_AXIS * 10.2 + Vector((0, 0, -0.35)), scale=(1.1, 1.1, 0.85))
    key(k, f_hit + 2, loc=rest + X_AXIS * 10.6 + Vector((0, 0, 0.5)), scale=(0.92, 0.92, 1.15))
    key(k, f_hit + 14, loc=rest + X_AXIS * 10, scale=1.0)
    key(k, 200, loc=rest + X_AXIS * 10, rot=(0, 0, 0), scale=1.0)
    key(k, 224, loc=rest, rot=(0, 0, 0), scale=1.0)
    ease(k, "QUAD", "EASE_OUT")
    # push-off: a ring of smoke, flames bursting up, embers kicked back
    for i in range(8):
        a = i / 8 * math.tau
        out = Vector((math.cos(a), math.sin(a), 0))
        poof(T["smoke" if i % 2 else "smoke2"], f"BR_Pop{i}", Vector((start.x, start.y, 0.5)) + out * 0.9, f0 + (i % 3), 30,
             random.uniform(0.8, 1.15), out * 1.6 - X_AXIS * 1.2 + Vector((0, 0, 0.8)))
    for i in range(3):
        flame_pop(f"BR_Burst{i}", start + Vector((-0.4, (i - 1) * 0.8, 0)), f0 + i, 20, 1.3, yaw=math.pi, variant=i)
    burst("BR", Vector((start.x, start.y, 1.0)), -X_AXIS, f0, 10, "ember_spike", cone=60, speed=(10, 18))
    ring_pulse(T["ring_fire"], "BR_Ring", Vector((start.x, start.y, 0.06)), f0, 16, 0.5, 3.0)
    # along the path: flames licking up behind him, curling back; fire lines streaming off him
    for i, fr in enumerate(range(f0 + 2, f_end + 1, 2)):
        at = start.lerp(end, (fr - f0) / (f_end - f0)) + Vector((0, random.uniform(-0.6, 0.6), 0))
        flame_pop(f"BR_Path{i}", at, fr, 24, random.uniform(0.8, 1.15), yaw=math.pi)
    for fr in range(f0 + 1, f_end):
        at = start.lerp(end, (fr - f0) / (f_end - f0)) + Vector((0, random.uniform(-0.9, 0.9), random.uniform(0.6, 3.2)))
        flying_piece(T["speed_line"], f"BR_Line{fr}", at, X_AXIS * 8, fr, 9, random.uniform(0.9, 1.3))
    for h, wob in ((1.3, 0.35), (3.0, -0.3)):
        pts = [start.lerp(end, i / 30) + Vector((0, math.sin(i / 30 * math.pi * 2) * wob, h)) for i in range(31)]
        arc = link(bpy.data.objects.new(f"BR_Ribbon{h}", bpy.data.meshes.new(f"BR_RibbonMesh{h}")))
        path_ribbon(pts, 0.7, twist=1.0).to_mesh(arc.data)
        m = mat_arc(f"BR_RibbonMat{h}", FIRE, 2.8, tail=0.5)
        arc.data.materials.append(m)
        arc.visible_shadow = False
        key_value(m, "Head", ((f0, 0.0), (f_end, 1.0), (f_end + 10, 1.5)))
        hide_outside(arc, f0, f_end + 10)
    # the empowered fist glows until the uppercut lands
    hand = end + Vector((0.9, 0, HAND_Z))
    glow = inst(T["flame1"], "BR_Ready")
    glow.location = hand
    glow.rotation_euler = (0, math.radians(-90), 0)
    key(glow, f_end - 1, scale=0.0)
    key(glow, f_end + 3, scale=0.8)
    key(glow, f_hit - 4, scale=0.65)
    key(glow, f_hit - 3, scale=0.0)
    ease(glow, "QUAD", "EASE_OUT")
    hide_outside(glow, f_end, f_hit - 3)
    uppercut("BRU", end + Vector((0.4, 0, 2.0)), base + Vector((3.05, 0, HAND_Z + 0.8)), f_end + 2, f_hit, d, dm, f_hit + 120)
    lt = light("BR_Light", (1.0, 0.5, 0.15), k)
    key_light(lt, ((f0 - 1, 0), (f0, 400), (f_end, 400), (f_end + 12, 0)))


# ======================================================================= 4. Kindling Guard (Q)
def kindling_guard(base, f0):
    """A 0.8s counter stance: a ring of fire at his feet and flames circling him. An attack lands on it:
    the guard flares, he lunges at the attacker and Scorches and stuns them."""
    f1 = f0 + round(0.8 * TIME)
    k = korrin("Korrin_Guard", base + Vector((-4, 0, 0)))
    attacker = base + Vector((7, 0, 0))
    d, dm = dummy("Dummy_Guard", attacker)
    rest, rest_d = Vector(k.location), Vector(d.location)
    feet = base + Vector((-4, 0, 0))
    hold(d, 1)
    # the attack: an enemy orb fired at him
    f_fire, f_block = f0 + 8, f0 + 22
    contact = feet + Vector((1.7, 0, HAND_Z))
    orb = inst(T["enemy_orb"], "KG_EnemyOrb")
    key(orb, f_fire, loc=attacker + Vector((-1.2, 0, HAND_Z)), scale=0.8)
    key(orb, f_block, loc=contact, scale=1.0)
    ease(orb, "LINEAR")
    hide_outside(orb, f_fire, f_block)
    trail("KGO", "enemy_mote", attacker + Vector((-1.2, 0, HAND_Z)), contact, f_fire, f_block, size=(0.6, 1.0), life=(12, 18))
    # the stance: fire ring and orbiting flames, until the counter
    f_counter = f_block + 3
    ring = inst(T["ring_fire"], "KG_Ring")
    ring.location = feet + Vector((0, 0, 0.06))
    key(ring, f0 - 1, scale=(0, 0, 0.6))
    key(ring, f0 + 6, scale=(2.3, 2.3, 0.6))
    key(ring, f_block, scale=(2.3, 2.3, 0.6))
    key(ring, f_block + 3, scale=(3.0, 3.0, 0.6))
    key(ring, f_counter + 4, scale=(0, 0, 0.6))
    ease(ring, "QUAD", "EASE_OUT")
    hide_outside(ring, f0, f_counter + 4)
    orbit = empty("KG_Orbit")
    orbit.location = feet
    key(orbit, f0, rot=(0, 0, 0))
    key(orbit, f_counter + 4, rot=(0, 0, math.tau * 0.9))
    ease(orbit, "LINEAR")
    for i in range(6):
        a = i / 6 * math.tau
        fl = inst(T[f"flame{i % 3}"], f"KG_Flame{i}")
        fl.parent = orbit
        fl.location = (math.cos(a) * 1.9, math.sin(a) * 1.9, 0)
        fl.rotation_euler = (0, 0, a + math.pi / 2)
        key(fl, f0 - 1, scale=0.0)
        key(fl, f0 + 4 + i % 3, scale=(1.0, 1.0, 1.5))
        key(fl, f0 + 10, scale=(0.9, 0.9, 1.2))
        key(fl, f_block, scale=(0.9, 0.9, 1.2))
        key(fl, f_block + 3, scale=(1.2, 1.2, 2.0))
        key(fl, f_counter + 4, scale=0.0)
        ease(fl, "QUAD", "EASE_OUT")
        hide_outside(fl, f0, f_counter + 4)
    for fr in range(f0 + 2, f_block, 3):
        a = random.uniform(0, math.tau)
        flying_piece(T["ember"], f"KG_Rise{fr}", feet + Vector((math.cos(a) * 1.6, math.sin(a) * 1.6, 0.3)), Vector((0, 0, 3)), fr, 22, 0.8)
    key(k, 1, loc=rest, rot=(0, 0, 0), scale=1.0)
    key(k, f0, loc=rest, scale=1.0)
    key(k, f0 + 5, loc=rest + Vector((0, 0, -0.3)), scale=(1.1, 1.1, 0.88))  # crouches into the guard
    key(k, f_block, loc=rest + Vector((0, 0, -0.3)), scale=(1.1, 1.1, 0.88))
    # the block
    impact_flash("KG_Block", contact, f_block, 1.5)
    burst("KGB", contact, X_AXIS, f_block, 10, "ember_spike", cone=60, speed=(10, 18))
    burst("KGO", contact, X_AXIS, f_block, 8, "enemy_mote", cone=90, speed=(6, 12), life=(12, 18))
    ring_pulse(T["ring_fire"], "KG_BlockRing", contact, f_block, 12, 0.3, 2.4, flat=False, rot=SHOCK_ROT)
    pop_light("KG_BlockLight", contact, f_block, 900)
    # the counter: he lunges to the attacker in a fiery streak and punches
    f_arrive = f_counter + 8
    reach = rest_d - X_AXIS * 2.2
    key(k, f_counter, loc=rest, scale=1.0)
    key(k, f_arrive, loc=Vector((reach.x, reach.y, rest.z)), scale=(1.15, 1.0, 0.9))
    key(k, f_arrive + 6, scale=1.0)
    key(k, 200, loc=Vector((reach.x, reach.y, rest.z)), scale=1.0)
    key(k, 225, loc=rest, scale=1.0)
    ease(k, "QUAD", "EASE_OUT")
    for i, fr in enumerate(range(f_counter + 1, f_arrive, 2)):
        at = feet.lerp(Vector((reach.x, reach.y, 0)), (fr - f_counter) / (f_arrive - f_counter))
        flame_pop(f"KG_Path{i}", at, fr, 20, 0.8, yaw=math.pi)
    for fr in range(f_counter, f_arrive):
        at = feet.lerp(Vector((reach.x, reach.y, 0)), (fr - f_counter) / (f_arrive - f_counter)) + Vector((0, random.uniform(-0.8, 0.8), random.uniform(0.8, 3.2)))
        flying_piece(T["speed_line"], f"KG_Line{fr}", at, X_AXIS * 8, fr, 9, 1.1)
    face = rest_d - X_AXIS * 0.8
    face = Vector((face.x, face.y, HAND_Z))
    double_swoosh("KGC", Vector((reach.x, reach.y, HAND_Z)), (0, 0, 0), 2.6, -70, 40, 1.4, f_arrive - 2, f_arrive + 2)
    hit_spark("KGC", face, X_AXIS, f_arrive + 1, 1.4, 12)
    flash_dummy(dm, f_arrive + 1)
    key(d, f_arrive, loc=rest_d, rot=(0, 0, 0))
    key(d, f_arrive + 6, loc=rest_d + X_AXIS * 0.6, rot=(0, math.radians(12), 0))
    key(d, f_arrive + 30, loc=rest_d, rot=(0, 0, 0))
    ease(d, "QUAD", "EASE_OUT")
    scorch("KGS", Vector((rest_d.x, rest_d.y, 0)), f_arrive + 3, 220, consumed=False)
    stun_stars("KG", Vector((rest_d.x, rest_d.y, 0)), f_arrive + 3, f_arrive + 3 + round(0.4 * TIME))


# ======================================================================= 5. Cinder Chain (E)
def cinder_chain(base, f_cast):
    """He whirls a hooked chain overhead, throws it in a trail of embers, and drags the target back
    to his feet, Scorched, through a scrape of smoke and flame."""
    k = korrin("Korrin_Chain", base + Vector((-8, 0, 0)))
    d, dm = dummy("Dummy_Chain", base + Vector((6, 0, 0)))
    rest_d = Vector(d.location)
    hold(k, 1)
    hold(d, 1)
    hand = base + Vector((-7.0, 0, HAND_Z))
    f_rel = f_cast + 15
    hit = base + Vector((5.2, 0, HAND_Z))
    distance = (hit - hand).length
    f_hit = f_rel + max(round(distance / 70 * TIME), 10)
    pull = 11.4  # the target ends up 2.6 in front of him
    f_pulled = f_hit + round(0.3 * TIME)
    # wind-up: the hook whirls over his head
    whirl = empty("CC_Whirl")
    whirl.location = base + Vector((-8, 0, 5.4))
    key(whirl, f_cast, rot=(0, 0, 0))
    key(whirl, f_rel, rot=(0, 0, math.tau * 1.5))
    ease(whirl, "QUAD", "EASE_IN")
    spun = inst(T["hook"], "CC_Spun")
    spun.parent = whirl
    spun.location = (1.3, 0, 0)
    hide_outside(spun, f_cast, f_rel - 1)
    for i in range(3):
        ln = inst(T["link"], f"CC_SpunLink{i}")
        ln.parent = whirl
        ln.location = (0.35 + i * 0.32, 0, 0)
        ln.rotation_euler = (0, math.pi / 2 * (i % 2), math.pi / 2)
        hide_outside(ln, f_cast, f_rel - 1)
    swoosh("CC_Whirl", whirl.location, (0, 0, 0), 1.3, 0, 330, 0.5, f_cast + 4, f_rel, EMBER, 2.6, tail=0.5)
    # the throw: the hook flies out, links paying out behind it
    hook = inst(T["hook"], "CC_Hook")
    key(hook, f_rel, loc=hand, rot=(0, 0, yaw_of(X_AXIS)), scale=1.1)
    key(hook, f_hit, loc=hit)
    key(hook, f_pulled, loc=hit - X_AXIS * pull)
    key(hook, f_pulled + 4, scale=0.0)
    ease(hook, "LINEAR")
    hide_outside(hook, f_rel, f_pulled + 4)
    spacing = 0.42
    n = int(distance / spacing)
    for i in range(n):
        p = hand + X_AXIS * (i * spacing + 0.3)
        f_show = f_rel + round((i * spacing) / distance * (f_hit - f_rel))
        gone = (p.x - hand.x) / pull
        f_gone = f_hit + round(min(gone, 1.0) * (f_pulled - f_hit))
        ln = inst(T["link"], f"CC_Link{i}")
        ln.rotation_euler = (0, math.pi / 2 * (i % 2), yaw_of(X_AXIS))
        key(ln, f_hit, loc=p)
        key(ln, f_gone, loc=Vector((hand.x, p.y, p.z)) if gone <= 1 else p - X_AXIS * pull)
        ease(ln, "LINEAR")
        hide_outside(ln, f_show, max(f_gone, f_show))
    trail("CCT", "ember", hand, hit, f_rel, f_hit, size=(0.6, 1.0), life=(14, 22))
    for fr in range(f_rel, f_hit):
        at = hand.lerp(hit, (fr - f_rel) / (f_hit - f_rel)) + Vector((0, random.uniform(-0.4, 0.4), random.uniform(-0.3, 0.4)))
        flying_piece(T["speed_line"], f"CC_Line{fr}", at, X_AXIS * 10, fr, 8, 0.9)
    # the catch, and the drag back
    hit_spark("CCH", hit, X_AXIS, f_hit, 1.2, 10)
    flash_dummy(dm, f_hit)
    key(d, f_hit, loc=rest_d, rot=(0, 0, 0))
    key(d, f_hit + 3, rot=(0, math.radians(-14), 0))
    key(d, f_pulled, loc=rest_d - X_AXIS * pull, rot=(0, math.radians(-8), 0))
    key(d, f_pulled + 8, rot=(0, 0, 0))
    key(d, 196, loc=rest_d - X_AXIS * pull)
    key(d, 222, loc=rest_d)
    ease(d, "QUAD", "EASE_OUT")
    ease(d, "LINEAR", paths=["location"])
    for i, fr in enumerate(range(f_hit + 1, f_pulled, 2)):
        x = rest_d.x - pull * (fr - f_hit) / (f_pulled - f_hit)
        at = Vector((x, rest_d.y, 0.4))
        poof(T["smoke" if i % 2 else "smoke2"], f"CC_Drag{i}", at + Vector((0.6, random.uniform(-0.5, 0.5), 0)), fr, 24, random.uniform(0.5, 0.75), (1.0, random.uniform(-0.6, 0.6), 0.6))
        flame_pop(f"CC_Scrape{i}", Vector((x + 0.5, rest_d.y + random.uniform(-0.6, 0.6), 0)), fr, 16, 0.6, yaw=0.0)
    landing = Vector((rest_d.x - pull, rest_d.y, 0))
    ring_pulse(T["ring_soot"], "CC_Land", landing + Vector((0, 0, 0.06)), f_pulled, 16, 0.5, 2.8)
    scorch("CCS", landing, f_pulled, 225, consumed=False)


# ======================================================================= 6. Eruption (R)
def eruption(base, f_cast):
    """A 0.5s wind-up (he rises, fists raised in flame, lava cracks spreading round his feet), then a
    slam: an impact frame, a fire shockwave, pillars of flame bursting from the ground in two rings,
    rock and smoke. Scorched targets in reach: Scorch bursts and they're stunned."""
    f_slam = f_cast + round(0.5 * TIME)
    k = korrin("Korrin_Eruption", base)
    rest = Vector(k.location)
    targets = []
    for name, off, scorched in (("A", (4.6, 2.2), True), ("B", (-3.4, -4.0), True), ("C", (-5.2, 2.4), False)):
        d, dm = dummy("Dummy_Eruption" + name, base + Vector((off[0], off[1], 0)))
        hold(d, 1)
        targets.append((name, d, dm, base + Vector((off[0], off[1], 0)), scorched))
        if scorched:
            scorch("ERS" + name, base + Vector((off[0], off[1], 0)), 4 + len(targets) * 3, f_slam + 3, consumed=True)
    key(k, 1, loc=rest, scale=1.0)
    key(k, f_cast, loc=rest, scale=1.0)
    key(k, f_slam - 6, loc=rest + Vector((0, 0, 1.2)), scale=(0.9, 0.9, 1.15))
    key(k, f_slam, loc=rest + Vector((0, 0, -0.5)), scale=(1.25, 1.25, 0.72))
    key(k, f_slam + 12, loc=rest, scale=1.0)
    ease(k, "QUAD", "EASE_OUT")
    # wind-up: twin flaming fists raised, embers drawn up off the floor, cracks spreading
    for side in (-1, 1):
        fist = inst(T["fist"], f"ER_Fist{side}")
        up = base + Vector((0, side * 0.9, 6.4))
        key(fist, f_cast, loc=base + Vector((0.6, side * 0.9, 3.0)), rot=(math.radians(-90), 0, 0), scale=0.3)
        key(fist, f_slam - 6, loc=up, scale=1.0)
        key(fist, f_slam, loc=base + Vector((0.4, side * 0.9, 1.0)), rot=(math.radians(90), 0, 0), scale=1.3)
        key(fist, f_slam + 2, scale=0.0)
        ease(fist, "QUAD", "EASE_IN")
        hide_outside(fist, f_cast, f_slam + 2)
    cast_gather("ERG", base + Vector((0, 0, 4.5)), f_cast, f_slam - 4, "ember", 20, 4.0)
    for i in range(9):
        a = i / 9 * math.tau + random.uniform(-0.2, 0.2)
        cr = inst(T[f"crack{i % 3}"], f"ER_Crack{i}")
        cr.location = base + Vector((math.cos(a) * 0.8, math.sin(a) * 0.8, 0.04))
        cr.rotation_euler = (0, 0, a - math.pi / 2)
        length = random.uniform(1.3, 2.0)
        key(cr, f_cast + i, scale=(1, 0.0, 1))
        key(cr, f_slam, scale=(1, length * 0.7, 1))
        key(cr, f_slam + 3, scale=(1.3, length, 1))
        key(cr, f_slam + 50, scale=(1.3, length, 1))
        key(cr, f_slam + 70, scale=(0.0, length, 1))
        ease(cr, "QUAD", "EASE_OUT")
        hide_outside(cr, f_cast + i, f_slam + 70)
    lt = light("ER_Charge", (1.0, 0.45, 0.12), location=base + Vector((0, 0, 1.0)))
    key_light(lt, ((f_cast, 0), (f_slam - 1, 700), (f_slam, 3000), (f_slam + 30, 0)))
    # the slam
    impact_flash("ER_Impact", base + Vector((0, 0, 1.2)), f_slam, 2.8)
    ring_pulse(T["ring_fire"], "ER_Wave", base + Vector((0, 0, 0.1)), f_slam, 20, 0.6, 8.5)
    ring_pulse(T["ring_soot"], "ER_Wave2", base + Vector((0, 0, 0.08)), f_slam + 3, 26, 0.6, 7.0)
    for ring_r, count, delay, height in ((2.6, 7, 0, 2.2), (5.2, 11, 4, 1.7)):
        for i in range(count):
            a = i / count * math.tau + random.uniform(-0.15, 0.15) + ring_r
            at = base + Vector((math.cos(a) * ring_r, math.sin(a) * ring_r, 0))
            flame_pop(f"ER_Pillar{ring_r}_{i}", at, f_slam + delay + random.randint(0, 2), random.randint(22, 30), height * random.uniform(0.85, 1.15), yaw=a + math.pi / 2)
    burst("ERU", base + Vector((0, 0, 0.5)), X_AXIS, f_slam, 16, "ember_spike", cone=180, speed=(14, 24), lift=(0.2, 1.0))
    debris("ERR", base + Vector((0, 0, 0.3)), X_AXIS, f_slam, 14, "rock", cone=180, speed=(5, 10), size=(0.8, 1.3), up=(6, 11))
    for i in range(10):
        a = i / 10 * math.tau
        out = Vector((math.cos(a), math.sin(a), 0))
        poof(T["smoke" if i % 2 else "smoke2"], f"ER_Smoke{i}", base + out * 4.2 + Vector((0, 0, 0.6)), f_slam + 4 + i % 3, 40,
             random.uniform(1.0, 1.4), out * 1.6 + Vector((0, 0, 1.4)))
    for name, d, dm, ground, scorched in targets:
        flash_dummy(dm, f_slam + 3)
        rest_d = Vector(d.location)
        away = Vector((ground.x - base.x, ground.y - base.y, 0)).normalized()
        key(d, f_slam + 2, loc=rest_d, rot=(0, 0, 0))
        key(d, f_slam + 9, loc=rest_d + away * 0.8 + Vector((0, 0, 0.9)), rot=(-away.y * 0.4, away.x * 0.4, 0))
        key(d, f_slam + 18, loc=rest_d + away * 0.8, rot=(-away.y * 0.25, away.x * 0.25, 0))
        key(d, f_slam + 70, loc=rest_d, rot=(0, 0, 0))
        ease(d, "QUAD", "EASE_OUT")
        if scorched:
            stun_stars("ER" + name, ground + away * 0.8, f_slam + 5, f_slam + 5 + round(0.8 * TIME))


# ======================================================================= build all stations
ember_jab(STATIONS["Ember Jab"])
s = STATIONS["Searing Haymaker"]
korrin("Korrin_Haymaker", s + Vector((-4.6, 0, 0)))
dummy("Dummy_Haymaker", s + Vector((1.0, 0, 0)))
haymaker(s, 30, True, "HM1")
haymaker(s, 150, False, "HM2")
blaze_rush(STATIONS["Blaze Rush"], 30)
kindling_guard(STATIONS["Kindling Guard"], 20)
cinder_chain(STATIONS["Cinder Chain"], 30)
eruption(STATIONS["Eruption"], 40)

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

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "korrin_kit.blend"))
print("SAVED")

if STILLS:
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.resolution_percentage = 60
    for f in (28, 58, 70, 90):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, "stills", f"overview_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
