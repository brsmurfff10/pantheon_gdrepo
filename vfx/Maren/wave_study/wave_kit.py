"""The building blocks of Maren's wave studies, shared by wave_study.py (five directions side by side)
and bold_wave.py (the Bold Cartoon direction worked up): importing this clears Blender to an empty
scene set up for EEVEE and provides the materials, the wave's cross-section and sweep, the small
pieces (drops, puffs, stars), the five study waves, the stage, cameras, and the animation: the
wind-up, the rig carrying the wave out, its wake, the topple and the crash.

Blender axes: +Y is the wave's travel (Roblox -Z), Z up. The wave is built as an arc 8 studs from
the caster; the rig carries it out from 2 studs to about 15 (see TRAVEL).
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Vector, noise

OUT = os.path.dirname(os.path.abspath(__file__))
RENDERS = os.path.join(OUT, "renders")
os.makedirs(RENDERS, exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "WaveStudy"
sc.render.engine = "BLENDER_EEVEE"
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 32
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.02, 0.022, 0.035, 1)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.6
sc.world = world

INK = (0.01, 0.025, 0.06)
RADIUS = 8.0  # the crest's distance from the caster
ARC = 70.0  # degrees of arc
HEIGHT = 3.0  # crest height in studs


# ======================================================================= node helpers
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


def vec_node(nt, op, a, b):
    """Vector maths on colours (as vectors); b may be a socket, a 3-tuple or (for SCALE) a number."""
    n = nt.nodes.new("ShaderNodeVectorMath")
    n.operation = op
    nt.links.new(a, n.inputs[0]) if isinstance(a, bpy.types.NodeSocket) else setattr(n.inputs[0], "default_value", a)
    if op == "SCALE":
        if isinstance(b, bpy.types.NodeSocket):
            nt.links.new(b, n.inputs["Scale"])
        else:
            n.inputs["Scale"].default_value = b
    elif isinstance(b, bpy.types.NodeSocket):
        nt.links.new(b, n.inputs[1])
    else:
        n.inputs[1].default_value = b
    return n.outputs["Vector"]


def constant_ramp(nt, fac, stops):
    """Hard bands: stops is [(position, colour)], the first at 0."""
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = stops[0][0], (*stops[0][1], 1)
    els[1].position, els[1].color = stops[1][0], (*stops[1][1], 1)
    for pos, col in stops[2:]:
        els.new(pos).color = (*col, 1)
    nt.links.new(fac, ramp.inputs["Fac"])
    return ramp.outputs["Color"]


def attribute(nt, name):
    a = nt.nodes.new("ShaderNodeAttribute")
    a.attribute_name = name
    return a.outputs["Fac"]


def toon_light(nt, shadow=0.7):
    """1 where the sun lights the surface, `shadow` where it does not (one hard step)."""
    diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
    to_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diffuse.outputs[0], to_rgb.inputs[0])
    bw = nt.nodes.new("ShaderNodeRGBToBW")
    nt.links.new(to_rgb.outputs["Color"], bw.inputs[0])
    lit = math_node(nt, "GREATER_THAN", bw.outputs[0], 0.12)
    return math_node(nt, "ADD", shadow, math_node(nt, "MULTIPLY", lit, 1 - shadow))


def rim(nt, width=0.5):
    """1 in a hard band at the silhouette (anime rim light), else 0."""
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.3
    return math_node(nt, "GREATER_THAN", lw.outputs["Facing"], 1 - width * 0.5)


def output_emission(nt, color, strength=1.0):
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(color, em.inputs["Color"])
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return out, em


def new_material(name, blended=False):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    if blended:
        m.surface_render_method = "BLENDED"
    m.node_tree.nodes.clear()
    return m


def mat_banded_water(name, stops, side_dark=0.2, rim_add=0.25, shadow=0.72, scallops=0, scallop_depth=0.0):
    """Cel water: hard bands along the 'band' attribute (0 at the foot, 1 at the lip), the concave
    face ('side' = 1) a step darker, a hard sun step and a bright rim at the silhouette. With
    scallops, the bands' edges are pushed down in that many rounded lobes along the arc."""
    m = new_material(name)
    nt = m.node_tree
    band = attribute(nt, "band")
    if scallops:
        lobes = math_node(nt, "ABSOLUTE", math_node(nt, "SINE", math_node(nt, "MULTIPLY", attribute(nt, "arc"), math.pi * scallops)))
        band = math_node(nt, "ADD", band, math_node(nt, "MULTIPLY", math_node(nt, "POWER", lobes, 0.5), scallop_depth))
    color = constant_ramp(nt, band, stops)
    color = vec_node(nt, "SCALE", color, math_node(nt, "SUBTRACT", 1.0, math_node(nt, "MULTIPLY", attribute(nt, "side"), side_dark)))
    color = vec_node(nt, "SCALE", color, toon_light(nt, shadow))
    if rim_add:
        color = vec_node(nt, "ADD", color, vec_node(nt, "SCALE", (1, 1, 1), math_node(nt, "MULTIPLY", rim(nt), rim_add)))
    output_emission(nt, color)
    return m


def mat_toon(name, shadow_col, lit_col, highlight=None):
    m = new_material(name)
    nt = m.node_tree
    diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
    to_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diffuse.outputs[0], to_rgb.inputs[0])
    stops = [(0.0, shadow_col), (0.12, lit_col)]
    if highlight:
        stops.append((0.75, highlight))
    output_emission(nt, constant_ramp(nt, to_rgb.outputs["Color"], stops))
    return m


def mat_flat(name, color, strength=1.0):
    m = new_material(name)
    output_emission(m.node_tree, m.node_tree.nodes.new("ShaderNodeRGB").outputs[0])
    nt = m.node_tree
    rgb = next(n for n in nt.nodes if n.type == "RGB")
    rgb.outputs[0].default_value = (*color, 1)
    next(n for n in nt.nodes if n.type == "EMISSION").inputs["Strength"].default_value = strength
    return m


def mat_glow(name, core, edge, strength, falloff=0.6):
    """Additive glow banded from the silhouette in: white-hot core where it faces you, `edge` at the rim."""
    m = new_material(name, blended=True)
    m.use_backface_culling = False
    nt = m.node_tree
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = falloff
    facing = lw.outputs["Facing"]
    color = constant_ramp(nt, facing, [(0.0, core), (0.35, edge), (0.75, tuple(c * 0.6 for c in edge))])
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(color, em.inputs["Color"])
    nt.links.new(math_node(nt, "MULTIPLY", math_node(nt, "SUBTRACT", 1.0, math_node(nt, "MULTIPLY", facing, 0.7)), strength), em.inputs["Strength"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    return m


def mat_halo(name, color, strength):
    """A soft additive halo for an inflated shell: brightest where the shell faces you, fading out at
    its silhouette, so it reads as glow round the body inside."""
    m = new_material(name, blended=True)
    nt = m.node_tree
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.5
    soft = math_node(nt, "POWER", math_node(nt, "SUBTRACT", 1.0, lw.outputs["Facing"]), 2.0)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    nt.links.new(math_node(nt, "MULTIPLY", soft, strength), em.inputs["Strength"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    return m


def mat_glass(name):
    """Translucent water: a deep tint where it faces you, brightening to a white-cyan rim; light lines
    (Voronoi cell edges) running through it; an opaque white foam lip above band 0.62."""
    m = new_material(name, blended=True)
    m.use_backface_culling = True
    nt = m.node_tree
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.35
    fres = lw.outputs["Fresnel"]
    tint = constant_ramp(nt, fres, [(0.0, (0.02, 0.2, 0.4)), (0.4, (0.06, 0.45, 0.75)), (0.7, (0.4, 0.85, 1.0)), (0.9, (0.9, 1, 1))])
    # light lines: the edges of Voronoi cells in object space, stretched up the wave
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = (0.9, 0.9, 0.45)
    nt.links.new(tc.outputs["Object"], mapping.inputs["Vector"])
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.feature = "DISTANCE_TO_EDGE"
    vor.inputs["Scale"].default_value = 1.3
    nt.links.new(mapping.outputs["Vector"], vor.inputs["Vector"])
    lines = math_node(nt, "LESS_THAN", vor.outputs["Distance"], 0.025)
    band = attribute(nt, "band")
    foam = math_node(nt, "GREATER_THAN", band, 0.62)
    color = vec_node(nt, "ADD", tint, vec_node(nt, "SCALE", (0.5, 0.85, 1.0), math_node(nt, "MULTIPLY", lines, 0.45)))
    alpha = math_node(nt, "ADD", 0.25, math_node(nt, "MULTIPLY", fres, 0.6))
    alpha = math_node(nt, "MINIMUM", math_node(nt, "ADD", alpha, math_node(nt, "MULTIPLY", lines, 0.4)), 1.0)
    # the foam lip: opaque white with a hard sun step
    lit = toon_light(nt, 0.8)
    foam_col = vec_node(nt, "SCALE", (1, 1, 1), lit)
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    nt.links.new(foam, mix.inputs["Factor"])
    nt.links.new(color, mix.inputs[6])
    nt.links.new(foam_col, mix.inputs[7])
    alpha = math_node(nt, "MAXIMUM", alpha, foam)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(mix.outputs[2], em.inputs["Color"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    ms = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(alpha, ms.inputs["Fac"])
    nt.links.new(tr.outputs[0], ms.inputs[1])
    nt.links.new(em.outputs[0], ms.inputs[2])
    nt.links.new(ms.outputs[0], out.inputs["Surface"])
    return m


def mat_ink():
    m = bpy.data.materials.get("Ink")
    if m:
        return m
    m = new_material("Ink")
    m.use_backface_culling = True
    out, em = output_emission(m.node_tree, m.node_tree.nodes.new("ShaderNodeRGB").outputs[0])
    next(n for n in m.node_tree.nodes if n.type == "RGB").outputs[0].default_value = (*INK, 1)
    return m


# ======================================================================= objects
current = None  # the iteration's collection


def obj(name, bm, material, outline=0.0, smooth=True):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material)
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(name, me)
    current.objects.link(ob)
    if outline:  # inverted hull in ink: only its rim shows round the body
        me.materials.append(mat_ink())
        sol = ob.modifiers.new("Outline", "SOLIDIFY")
        sol.thickness = outline
        sol.offset = 1.0
        sol.use_flip_normals = True
        sol.use_rim = False
        sol.material_offset = 1
        sol.use_even_offset = False  # even thickness spikes out at the profile's sharp corners
    return ob


def halo(source, name, material, push):
    """A shell round `source` pushed out `push` studs along its normals, drawn in a halo material."""
    ob = bpy.data.objects.new(name, source.data.copy())
    ob.data.materials.clear()
    ob.data.materials.append(material)
    ob.location, ob.rotation_euler, ob.scale = source.location, source.rotation_euler, source.scale
    d = ob.modifiers.new("Push", "DISPLACE")
    d.strength = push
    d.mid_level = 0.0
    current.objects.link(ob)
    ob.visible_shadow = False
    return ob


# ======================================================================= the wave's cross-section
def arc_height(s, seed=0, wobble=0.07):
    """The crest's height at `s` along the arc (0 to 1): full along most of it, rolling down over the
    last fifth at each end to an open barrel 0.42 as tall (whose end shows the curl's profile)."""
    def smooth(t):
        t = min(max(t, 0.0), 1.0)
        return t * t * (3 - 2 * t)

    plateau = smooth(s / 0.2) * smooth((1 - s) / 0.2)
    return HEIGHT * (0.42 + 0.58 * plateau) * (1 + wobble * math.sin(s * 19 + seed))


def curl_centerline(h, curl_deg, rise_lean=0.55, n=44):
    """The middle of the water sheet in (d forward, z up), from the foot (u = 0) up the back, over the
    crest and curling forward and down into the lip (u = 1): a big curl, 0.4 * h across, over a hollow."""
    foot, top = Vector((-0.9 * h, 0.0)), Vector((0.05 * h, h))
    ctrl = Vector((-rise_lean * h, 0.85 * h))
    r0 = 0.4 * h
    centre = Vector((top.x, top.y - r0))
    pts = []
    for i in range(n + 1):
        u = i / n
        if u <= 0.5:
            v = u / 0.5
            p = foot * (1 - v) ** 2 + ctrl * 2 * v * (1 - v) + top * v * v
        else:
            v = (u - 0.5) / 0.5
            a = math.pi / 2 - v * math.radians(curl_deg)
            r = r0 * (1 - 0.55 * v)
            p = centre + Vector((math.cos(a), math.sin(a))) * r
        pts.append(p)
    return pts


def sheet_section(h, curl_deg=200, thick=0.3, tip=0.03, rise_lean=0.55):
    """A closed outline round the water sheet: the back surface from the foot up and over to the lip,
    then the concave front face back down. Returns [(d, z, band, side)]."""
    c = curl_centerline(h, curl_deg, rise_lean)
    n = len(c) - 1
    outer, inner = [], []
    for i, p in enumerate(c):
        u = i / n
        t = (c[min(i + 1, n)] - c[max(i - 1, 0)]).normalized()
        normal = Vector((-t.y, t.x))  # to the left of travel: the back / top surface
        w = h * (thick * 1.4 * (1 - u) ** 1.8 + tip)
        o, q = p + normal * w / 2, p - normal * w / 2
        if i == 0:
            o.y = q.y = 0.0
        outer.append((o.x, max(o.y, 0.0), u, 0.0))
        inner.append((q.x, max(q.y, 0.0), u, 1.0))
    return outer + list(reversed(inner))


def sweep(name, section_at, material, outline, steps=48, radius=RADIUS, arc=ARC, wobble=0.07, seed=0):
    """The section swept round the arc: section_at(height, s) gives the outline at arc_height(s); both
    ends are capped, showing the section."""
    bm = bmesh.new()
    band = bm.verts.layers.float.new("band")
    side = bm.verts.layers.float.new("side")
    along = bm.verts.layers.float.new("arc")
    half = math.radians(arc) / 2
    rings = []
    for i in range(steps + 1):
        s = i / steps
        a = math.pi / 2 - half + 2 * half * s
        h = arc_height(s, seed, wobble)
        out = Vector((math.cos(a), math.sin(a), 0))
        ring = []
        for d, z, b, sd in section_at(h, s):
            v = bm.verts.new(out * (radius + d) + Vector((0, 0, z + 0.01)))
            v[band], v[side], v[along] = b, sd, s
            ring.append(v)
        rings.append(ring)
    m = len(rings[0])
    for r0, r1 in zip(rings, rings[1:]):
        for j in range(m):
            k = (j + 1) % m
            bm.faces.new((r0[j], r0[k], r1[k], r1[j]))
    bm.faces.new(rings[0])
    bm.faces.new(list(reversed(rings[-1])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return obj(name, bm, material, outline)


def lip_frames(curl_deg, steps, radius=RADIUS, arc=ARC, seed=0, extra=0.0, rise_lean=0.55):
    """Per arc sample: (s, the lip's tip, its forward-down heading, the arc's tangent, height, outward)."""
    half = math.radians(arc) / 2
    for i in range(1, steps):
        s = i / steps
        a = math.pi / 2 - half + 2 * half * s
        h = arc_height(s, seed)
        c = curl_centerline(h, curl_deg + extra, rise_lean)
        tip, before = c[-1], c[-3]
        heading = (tip - before).normalized()
        out = Vector((math.cos(a), math.sin(a), 0))
        tangent = Vector((-math.sin(a), math.cos(a), 0))
        world_tip = out * (radius + tip.x) + Vector((0, 0, tip.y))
        world_heading = (out * heading.x + Vector((0, 0, heading.y))).normalized()
        yield s, world_tip, world_heading, tangent, h, out


# ======================================================================= small pieces
def tube(bm, points, r0, r1, sides=7):
    """A tapering tube along points (pointed at the end when r1 is 0)."""
    rings = []
    for i, p in enumerate(points):
        t = (points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]).normalized()
        a = t.orthogonal().normalized()
        b = t.cross(a)
        r = r0 + (r1 - r0) * i / (len(points) - 1)
        rings.append([bm.verts.new(p + (a * math.cos(k / sides * math.tau) + b * math.sin(k / sides * math.tau)) * max(r, 0.002)) for k in range(sides)])
    for ra, rb in zip(rings, rings[1:]):
        for k in range(sides):
            bm.faces.new((ra[k], ra[(k + 1) % sides], rb[(k + 1) % sides], rb[k]))
    bm.faces.new(list(reversed(rings[0])))
    tip = bm.verts.new(points[-1] + (points[-1] - points[-2]).normalized() * r1)
    for k in range(sides):
        bm.faces.new((rings[-1][k], rings[-1][(k + 1) % sides], tip))


def drop_bm(bm, at, direction, length, radius):
    """A teardrop pointing along `direction`."""
    d = direction.normalized()
    pts = [at - d * length * 0.5 + d * length * i / 6 for i in range(7)]
    rings = []
    a = d.orthogonal().normalized()
    b = d.cross(a)
    for i, p in enumerate(pts):
        u = i / 6
        r = radius * (math.sin(math.pi * min(u * 1.6, 1.0)) if u < 0.62 else (1 - u) / 0.38 * 0.95) if u > 0 else 0.0
        rings.append([bm.verts.new(p + (a * math.cos(k / 8 * math.tau) + b * math.sin(k / 8 * math.tau)) * max(r, 0.001)) for k in range(8)])
    for ra, rb in zip(rings, rings[1:]):
        for k in range(8):
            bm.faces.new((ra[k], ra[(k + 1) % 8], rb[(k + 1) % 8], rb[k]))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)


def puff_bm(bm, at, radius, seed, squash=0.85):
    """A cartoon cloud puff: three lumpy balls."""
    for i, (x, y, z, r) in enumerate(((0, 0, 0, 1.0), (0.55, 0.15, -0.1, 0.72), (-0.5, -0.1, -0.12, 0.68))):
        verts = bmesh.ops.create_icosphere(bm, subdivisions=2, radius=radius * r)["verts"]
        off = Vector((seed * 3.1 + i, seed * 1.7, seed * 2.3))
        for v in verts:
            v.co += v.co.normalized() * radius * r * 0.18 * noise.noise(v.co * 2.4 / max(radius, 0.1) + off)
            v.co = Vector((v.co.x + x * radius, v.co.y + y * radius, (v.co.z + z * radius) * squash)) + at


def star_bm(bm, at, facing, size, points=4, inner=0.18):
    """A flat anime sparkle facing `facing`."""
    f = facing.normalized()
    a = f.orthogonal().normalized()
    b = f.cross(a)
    centre = bm.verts.new(at)
    ring = []
    for k in range(points * 2):
        r = size if k % 2 == 0 else size * inner
        ang = k / (points * 2) * math.tau
        ring.append(bm.verts.new(at + (a * math.cos(ang) + b * math.sin(ang)) * r))
    for k in range(points * 2):
        bm.faces.new((centre, ring[k], ring[(k + 1) % (points * 2)]))


def spray(name, material, outline, count, seed, spread=1.0, size=1.0):
    """Drops thrown up and forward off the lip."""
    rnd = random.Random(seed)
    bm = bmesh.new()
    frames = list(lip_frames(200, 40))
    for _ in range(count):
        s, tip, heading, tangent, h, out = rnd.choice(frames)
        direction = (out * rnd.uniform(0.3, 1.0) + Vector((0, 0, rnd.uniform(0.4, 1.2))) + tangent * rnd.uniform(-0.3, 0.3)).normalized()
        at = tip + Vector((0, 0, h * 0.25)) + direction * rnd.uniform(0.3, 1.6) * spread
        drop_bm(bm, at, direction, rnd.uniform(0.35, 0.7) * size, rnd.uniform(0.09, 0.16) * size)
    return obj(name, bm, material, outline)


# ======================================================================= the stage
def stage():
    global current
    current = bpy.data.collections.new("Stage")
    sc.collection.children.link(current)
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=80)
    floor_mat = new_material("Floor")
    nt = floor_mat.node_tree
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfDiffuse")
    # the arena's slate checker, dark and a little violet
    tc = nt.nodes.new("ShaderNodeTexCoord")
    checker = nt.nodes.new("ShaderNodeTexChecker")
    checker.inputs["Scale"].default_value = 80 / 8
    checker.inputs["Color1"].default_value = (0.05, 0.05, 0.075, 1)
    checker.inputs["Color2"].default_value = (0.065, 0.065, 0.095, 1)
    nt.links.new(tc.outputs["UV"], checker.inputs["Vector"])
    nt.links.new(checker.outputs["Color"], bsdf.inputs["Color"])
    nt.links.new(bsdf.outputs[0], out.inputs["Surface"])
    me = bpy.data.meshes.new("Floor")
    bm.loops.layers.uv.new("UVMap")
    uvl = bm.loops.layers.uv.active
    for f in bm.faces:
        for loop in f.loops:
            loop[uvl].uv = ((loop.vert.co.x + 40) / 80, (loop.vert.co.y + 40) / 80)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(floor_mat)
    floor = bpy.data.objects.new("Floor", me)
    current.objects.link(floor)
    # the caster: a capsule for scale (Roblox characters are about 5 studs tall)
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=16, radius1=0.9, radius2=0.9, depth=3.2)
    for v in bm.verts:
        v.co.z += 2.5
    obj("Caster", bm, mat_toon("CasterMat", (0.1, 0.25, 0.4), (0.25, 0.55, 0.8)), 0.05, smooth=False)
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.data.energy = 3.0
    sun.data.angle = math.radians(3)
    sun.rotation_euler = (math.radians(32), math.radians(-18), math.radians(-35))
    current.objects.link(sun)


def camera(name, location, target, lens=None, angle_y=None):
    cam = bpy.data.objects.new(name, bpy.data.cameras.new(name))
    sc.collection.objects.link(cam)
    cam.location = Vector(location)
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
    if angle_y:
        cam.data.sensor_fit = "VERTICAL"
        cam.data.angle_y = math.radians(angle_y)
    else:
        cam.data.lens = lens
    cam.data.clip_end = 500
    return cam


# ======================================================================= the five waves
def iteration(n, label):
    global current
    current = bpy.data.collections.new(f"{n} {label}")
    sc.collection.children.link(current)
    return current


def claw_curl():
    """1: the classic breaker: bands deep to foam up its height, the concave face a step darker, ink,
    claw fingers of foam off the lip, a spray of drops."""
    iteration(1, "Claw Curl")
    stops = [(0.0, (0.02, 0.16, 0.42)), (0.26, (0.05, 0.42, 0.8)), (0.46, (0.3, 0.8, 0.99)), (0.64, (0.96, 1.0, 1.0))]
    sweep("Wave1", lambda h, s: sheet_section(h, 175, 0.3), mat_banded_water("Water1", stops, side_dark=0.45), 0.07)
    foam = mat_toon("Foam1", (0.62, 0.8, 0.92), (1, 1, 1))
    bm = bmesh.new()
    rnd = random.Random(1)
    for s, tip, heading, tangent, h, out in lip_frames(175, 30):
        for k in (-1, 0, 1):
            d = (heading + tangent * k * 0.45 + Vector((0, 0, -0.25))).normalized()
            pts = [tip]
            for j in range(1, 5):
                d = (d + Vector((0, 0, -0.18)) - out * 0.05).normalized()  # curling down and back, like a claw
                pts.append(pts[-1] + d * h * 0.07 * rnd.uniform(0.8, 1.2))
            tube(bm, pts, h * 0.045, 0.0)
    obj("Claws1", bm, foam, 0.04)
    spray("Spray1", mat_toon("Drop1", (0.4, 0.75, 0.95), (0.85, 0.97, 1.0)), 0.03, 45, 1)


def energy_slash():
    """2: a crescent blade of water flung flat along the arc (a sword slash, readable from above):
    pointed at both ends, a glowing white core cooling to cyan at its edges, a soft halo, an echo of
    it trailing behind, speed lines and sparkles."""
    iteration(2, "Energy Slash")

    def crescent(name, radius, arc, width, thick, lift, tilt, material):
        bm = bmesh.new()
        half = math.radians(arc) / 2
        steps, sides = 60, 14
        rings = []
        for i in range(steps + 1):
            s = i / steps
            a = math.pi / 2 - half + 2 * half * s
            body = math.sin(math.pi * s) ** 0.9  # pointed ends
            out = Vector((math.cos(a), math.sin(a), 0))
            ring = []
            for k in range(sides):
                t = k / sides * math.tau
                # a lens across: wide outward, thin up and down, its outer edge sharpened
                d = math.cos(t) * width * body * (1.0 if math.cos(t) < 0 else 0.6)
                z = math.sin(t) * thick * body * (1 - 0.5 * max(math.cos(t), 0))
                p = out * (radius + d) + Vector((0, 0, lift + z + d * math.tan(math.radians(tilt))))
                ring.append(bm.verts.new(p))
            rings.append(ring)
        for r0, r1 in zip(rings, rings[1:]):
            for k in range(sides):
                bm.faces.new((r0[k], r0[(k + 1) % sides], r1[(k + 1) % sides], r1[k]))
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        return obj(name, bm, material, 0.0)

    blade = mat_glow("Blade2", (1, 1, 1), (0.15, 0.7, 1.0), 1.15, 0.45)
    body = crescent("Wave2", RADIUS, 120, 1.5, 0.35, 1.4, 14, blade)
    halo(body, "Halo2", mat_halo("HaloMat2", (0.2, 0.65, 1.0), 0.8), 0.35)
    crescent("Echo2", RADIUS - 1.6, 100, 0.8, 0.18, 1.2, 10, mat_glow("Echo2", (0.7, 0.95, 1), (0.1, 0.5, 0.9), 0.6, 0.45))
    # speed lines: thin glowing strips along the arc behind the blade, at different heights
    lines = mat_glow("Lines2", (1, 1, 1), (0.4, 0.85, 1.0), 1.2, 0.3)
    bm = bmesh.new()
    rnd = random.Random(2)
    for k in range(10):
        r = RADIUS - rnd.uniform(1.0, 4.0)
        z = rnd.uniform(0.6, 2.2)
        half = math.radians(120 * rnd.uniform(0.2, 0.4))
        centre = math.pi / 2 + math.radians(rnd.uniform(-35, 35))
        pts = [Vector((math.cos(centre - half + 2 * half * i / 12) * r, math.sin(centre - half + 2 * half * i / 12) * r, z)) for i in range(13)]
        width = rnd.uniform(0.04, 0.08)
        rows = []
        for i, p in enumerate(pts):
            w = width * math.sin(math.pi * i / 12)
            rows.append((bm.verts.new(p + Vector((0, 0, w))), bm.verts.new(p - Vector((0, 0, w)))))
        for (a0, b0), (a1, b1) in zip(rows, rows[1:]):
            bm.faces.new((a0, a1, b1, b0))
    obj("Lines2", bm, lines, 0.0)
    # drops shed off the blade's outer edge, and a few sparkles
    bm = bmesh.new()
    for _ in range(30):
        a = math.pi / 2 + math.radians(rnd.uniform(-55, 55))
        out = Vector((math.cos(a), math.sin(a), 0))
        at = out * (RADIUS + rnd.uniform(0.6, 2.0)) + Vector((0, 0, rnd.uniform(0.8, 2.4)))
        drop_bm(bm, at, out + Vector((0, 0, rnd.uniform(-0.2, 0.4))), rnd.uniform(0.3, 0.6), rnd.uniform(0.07, 0.13))
    obj("Drops2", bm, mat_glow("Drop2", (1, 1, 1), (0.3, 0.8, 1.0), 1.0, 0.4), 0.0)
    bm = bmesh.new()
    cam_dir = Vector((0.8, 0.9, 0.5))
    for _ in range(7):
        a = math.pi / 2 + math.radians(rnd.uniform(-50, 50))
        at = Vector((math.cos(a), math.sin(a), 0)) * (RADIUS + rnd.uniform(-0.5, 1.5)) + Vector((0, 0, rnd.uniform(1.4, 2.8)))
        star_bm(bm, at, cam_dir, rnd.uniform(0.25, 0.45))
    obj("Sparkles2", bm, mat_flat("Sparkle2", (1, 1, 1), 2.0), 0.0, smooth=False)


def layered_surge():
    """3: three crests stacked, darker and taller behind, each capped with billowing foam; foam
    churning at the foot."""
    iteration(3, "Layered Surge")
    layers = (
        (-1.4, 1.25, [(0.0, (0.02, 0.12, 0.35)), (0.35, (0.05, 0.3, 0.62)), (0.7, (0.2, 0.58, 0.88))]),
        (-0.6, 1.0, [(0.0, (0.03, 0.2, 0.5)), (0.3, (0.08, 0.45, 0.8)), (0.65, (0.35, 0.8, 0.98))]),
        (0.3, 0.7, [(0.0, (0.06, 0.32, 0.65)), (0.3, (0.2, 0.62, 0.92)), (0.62, (0.55, 0.92, 1.0))]),
    )
    foam = mat_toon("Foam3", (0.6, 0.78, 0.9), (1, 1, 1))
    bm_foam = bmesh.new()
    rnd = random.Random(3)
    for k, (shift, scale, stops) in enumerate(layers):
        mat = mat_banded_water(f"Water3_{k}", stops, rim_add=0.2)

        def section(h, s, scale=scale):
            return sheet_section(h * scale, 150, 0.32)

        sweep(f"Wave3_{k}", section, mat, 0.06, radius=RADIUS + shift, seed=k * 2)
        for s, tip, heading, tangent, h, out in lip_frames(150, 22, radius=RADIUS + shift, seed=k * 2):
            hh = h * scale
            crest = out * (RADIUS + shift + 0.1 * hh) + Vector((0, 0, hh * 0.98))
            puff_bm(bm_foam, crest + tangent * rnd.uniform(-0.2, 0.2), hh * rnd.uniform(0.16, 0.24), rnd.random() * 10)
    for i in range(26):
        a = math.pi / 2 + math.radians(rnd.uniform(-ARC / 2 * 0.9, ARC / 2 * 0.9))
        out = Vector((math.cos(a), math.sin(a), 0))
        puff_bm(bm_foam, out * (RADIUS + rnd.uniform(0.3, 1.2)) + Vector((0, 0, 0.2)), rnd.uniform(0.35, 0.6), rnd.random() * 10, squash=0.6)
    obj("Foam3", bm_foam, foam, 0.05)
    spray("Spray3", mat_toon("Drop3", (0.4, 0.75, 0.95), (0.85, 0.97, 1.0)), 0.03, 30, 3)


def bold_cartoon():
    """4: a fat rounded wave in two flat tones (deep body, light top) with a thick ink line, a white
    foam cap scalloped along its lower edge (a band of its own material), bubbles dotted on its face."""
    iteration(4, "Bold Cartoon")
    # two flat tones and a white cap over the crest, its lower edge in rounded scallops
    stops = [(0.0, (0.05, 0.36, 0.8)), (0.3, (0.3, 0.75, 1.0)), (0.62, (0.97, 1.0, 1.0))]
    water = mat_banded_water("Water4", stops, side_dark=0.12, rim_add=0.0, shadow=0.85, scallops=9, scallop_depth=0.16)
    sweep("Wave4", lambda h, s: sheet_section(h, 120, 0.42, tip=0.12, rise_lean=0.7), water, 0.12, wobble=0.04)
    # bubbles on the face: white rings and dots
    rnd = random.Random(4)
    bm = bmesh.new()
    for s, tip, heading, tangent, h, out in lip_frames(120, 26, rise_lean=0.7):
        for _ in range(2):
            z = rnd.uniform(0.15, 0.55) * h
            at = out * (RADIUS + 0.05 * h + (0.2 - 0.3 * z / h) * h) + Vector((0, 0, z)) + tangent * rnd.uniform(-0.3, 0.3)
            verts = bmesh.ops.create_icosphere(bm, subdivisions=2, radius=rnd.uniform(0.07, 0.16))["verts"]
            for v in verts:
                v.co = Vector((v.co.x, v.co.y, v.co.z)) + at + out * 0.25
    obj("Bubbles4", bm, mat_flat("Bubble4", (0.92, 0.98, 1.0)), 0.025)
    spray("Spray4", mat_toon("Drop4", (0.55, 0.85, 1.0), (1, 1, 1)), 0.05, 26, 4, size=1.3)


def glass_tsunami():
    """5: translucent glassy water: a deep tint looking into it, brightening to a white-cyan rim, light
    lines running through it, an opaque white foam lip, glowing drops."""
    iteration(5, "Glass Tsunami")
    sweep("Wave5", lambda h, s: sheet_section(h, 175, 0.3), mat_glass("Glass5"), 0.0)
    spray("Spray5", mat_glow("Drop5", (1, 1, 1), (0.4, 0.85, 1.0), 1.2, 0.4), 0.0, 45, 5)


# ======================================================================= animation
# RMB's timing (MarenFx: UNDERTOW_TRAVEL 0.35 s, UNDERTOW_CRASH 0.17 s) on the Maren kit's timeline:
# 60 frames per game second, played at 30 fps, so the viewport shows it at half speed.
TIME = 60
# The wind-up (her cast) runs from frame 1 to RELEASE, when the wave erupts.
RELEASE = 21
RISE_END, TRAVEL_END, LOOP = RELEASE + 9, RELEASE + 21, RELEASE + 90
GRAVITY = 22.0


def fcurves(owner):
    ad = owner.animation_data
    if not ad or not ad.action:
        return []
    act = ad.action
    try:
        return list(act.fcurves)
    except AttributeError:
        return [fc for layer in act.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]


def interpolate(ob, path, interpolation, indices=None):
    for fc in fcurves(ob):
        if fc.data_path == path and (indices is None or fc.array_index in indices):
            for kp in fc.keyframe_points:
                kp.interpolation = interpolation


def shown_between(ob, first, last):
    for f, hidden in ((first - 1, True), (first, False), (last, False), (last + 1, True)):
        ob.hide_render = ob.hide_viewport = hidden
        ob.keyframe_insert("hide_render", frame=f)
        ob.keyframe_insert("hide_viewport", frame=f)


# The crash, in frames (60 per game second): the crest topples forward from TRAVEL_END, falling
# faster and faster, and slams onto the floor at SLAM; the water sinks away into the foam it throws up
# by GONE. The foam wall, spray jets and foam carpet play out after the slam.
SLAM = TRAVEL_END + 6
GONE = SLAM + 5

# Where the rig carries the wave: (frame, forward offset, spread). The wave is built 8 studs out; it
# starts 2 studs out (0.75 * 8 - 6), its crest reaching about 14.6 out as it starts to fall and 15.8
# when it is gone, the arc spreading as it goes (still pressing forward as it topples).
# (It lunges off the mark, a little faster for the first few frames.)
TRAVEL = ((RELEASE, -6.0, 0.75), (RELEASE + 5, -2.3, 0.9), (RELEASE + 11, 0.0, 1.0), (TRAVEL_END, 5.0, 1.2), (SLAM, 6.0, 1.23), (GONE, 6.4, 1.25))
# its height: bursting up with an overshoot, holding through the fall, sinking into the foam
# (Erupting: shooting up past full height, dipping under it, settling.)
HEIGHT_KEYS = ((RELEASE, 0.02), (RELEASE + 3, 1.4), (RELEASE + 6, 0.9), (RISE_END, 1.0), (SLAM, 1.0), (GONE, 0.03))
# the topple: (shape key, degrees forward, the frame it is fully reached); each is reached faster
# than the last, so the fall accelerates
TOPPLE = (("Fall1", 25, TRAVEL_END + 3), ("Fall2", 60, TRAVEL_END + 5), ("Fall3", 100, SLAM))
PIVOT = RADIUS + 0.25 * HEIGHT  # the wave's foot, at the front of its face, that it falls over


def carried(p, frame):
    """Where the rig puts a point built at `p` at `frame` (interpolating TRAVEL linearly)."""
    for (f0, y0, s0), (f1, y1, s1) in zip(TRAVEL, TRAVEL[1:]):
        if f0 <= frame <= f1:
            u = (frame - f0) / (f1 - f0)
            y, k = y0 + (y1 - y0) * u, s0 + (s1 - s0) * u
            return Vector((p.x * k, p.y * k + y, p.z))
    raise ValueError(frame)


def ease(ob, path, interpolation, easing):
    for fc in fcurves(ob):
        if fc.data_path == path:
            for kp in fc.keyframe_points:
                kp.interpolation = interpolation
                kp.easing = easing


def key_scale(ob, pairs):
    for f, k in pairs:
        ob.scale = (k, k, k)
        ob.keyframe_insert("scale", frame=f)


def lobbed(ob, start, velocity, f0, f1):
    """Keys `ob` flying from `start` under gravity from frame f0 to f1, pointing along its motion,
    stopping on the floor."""
    for f in range(f0, f1 + 1, 2):
        t = (f - f0) / TIME
        v = velocity + Vector((0, 0, -GRAVITY * t))
        p = start + velocity * t + Vector((0, 0, -0.5 * GRAVITY * t * t))
        p.z = max(p.z, 0.12)
        ob.location = p
        ob.rotation_euler = v.to_track_quat("Z", "Y").to_euler()
        ob.keyframe_insert("location", frame=f)
        ob.keyframe_insert("rotation_euler", frame=f)
    interpolate(ob, "location", "LINEAR")


def add_topple(ob):
    """Shape keys folding the wave forward: each point swings outward on an arc as long as its height,
    hinged at the floor beneath it (so the foot stays down and the crest comes over and down, rather
    than the whole wave tipping like a lid), flattened onto the floor where it would pass through it."""
    me = ob.data
    if me.shape_keys is None:
        ob.shape_key_add(name="Basis", from_mix=False)
    base = [v.co.copy() for v in me.vertices]
    for name, degrees, _ in TOPPLE:
        key = ob.shape_key_add(name=name, from_mix=False)
        t = math.radians(degrees)
        for i, co in enumerate(base):
            flat = Vector((co.x, co.y, 0))
            r = flat.length
            out = flat / r if r > 1e-6 else Vector((0, 1, 0))
            d = r - PIVOT
            # swing forward by t, the higher parts falling farthest
            nd = d + co.z * math.sin(t)
            nz = co.z * math.cos(t)
            # what reaches the floor is splashed flat along it, a little thick
            nz = max(nz, 0.05 + 0.04 * max(-nz, 0) ** 0.5)
            key.data[i].co = out * (PIVOT + nd) + Vector((0, 0, nz))
    prev = None
    for name, _, f in TOPPLE:
        kb = me.shape_keys.key_blocks[name]
        start = prev[1] if prev else TRAVEL_END
        kb.value = 0.0
        kb.keyframe_insert("value", frame=start)
        kb.value = 1.0
        kb.keyframe_insert("value", frame=f)
        if prev:
            pk = me.shape_keys.key_blocks[prev[0]]
            pk.value = 1.0
            pk.keyframe_insert("value", frame=start)
            pk.value = 0.0
            pk.keyframe_insert("value", frame=f)
        prev = (name, f)
    for fc in fcurves(me.shape_keys):
        for kp in fc.keyframe_points:
            kp.interpolation = "LINEAR"


def on_arc(rnd, spread=0.46):
    a = math.pi / 2 + math.radians(rnd.uniform(-ARC * spread, ARC * spread))
    return Vector((math.cos(a), math.sin(a), 0))


LAUNCH = Vector((0, 2.6, 0))  # where the wave erupts, just ahead of the caster (its crest starts 2 studs out)


def lumpy_ring_bm(bm, major, minor, seed, segments=40, sides=8):
    """A rolling ring of water lying on the floor (a lumpy torus about Z)."""
    rings = []
    for i in range(segments):
        a = i / segments * math.tau
        centre = Vector((math.cos(a), math.sin(a), 0)) * major
        out = Vector((math.cos(a), math.sin(a), 0))
        rings.append([bm.verts.new(centre + (out * math.cos(b) + Vector((0, 0, 1)) * math.sin(b) * 0.75) * minor * (1 + 0.35 * noise.noise(Vector((a * 2.0, b, seed)))) + Vector((0, 0, minor * 0.6)))
                      for b in (k / sides * math.tau for k in range(sides))])
    for i in range(segments):
        r0, r1 = rings[i], rings[(i + 1) % segments]
        for k in range(sides):
            bm.faces.new((r0[k], r0[(k + 1) % sides], r1[(k + 1) % sides], r1[k]))


def round_drop(bm, radius):
    """A round droplet (in place of a pointed one, where pointed drops would read as spikes)."""
    bmesh.ops.create_icosphere(bm, subdivisions=2, radius=radius)


def wind_up(slot, n, water_mat, drop_mat, flash_mat, foam_mat, glowing, spikes=True):
    """Before the wave: water gathers where it will erupt (a ring of water swirling in and closing up,
    drops and glints drawn in to it, a mound of water swelling up and squashing down, coiled). At
    RELEASE it bursts: impact stars, a crown of jets thrown up, speed lines shooting out along the
    floor the way the wave goes, a shock ring of foam."""
    global current
    rnd = random.Random(n * 13)
    ink = 0.0 if glowing else 0.04

    # the swirling ring: closing from 3.4 studs to 1, turning faster and faster
    bm = bmesh.new()
    lumpy_ring_bm(bm, 1.0, 0.22, n)
    ring = obj(f"Wind{n}_Ring", bm, drop_mat if glowing else water_mat, ink)
    ring.parent = slot
    ring.location = LAUNCH
    for f, k, turn in ((1, 3.4, 0.0), (8, 2.6, 1.2), (14, 1.6, 3.0), (RELEASE - 1, 0.9, 5.5)):
        ring.scale = (k, k, 1.0 + 0.15 * (3.4 - k))
        ring.rotation_euler = (0, 0, turn)
        ring.keyframe_insert("scale", frame=f)
        ring.keyframe_insert("rotation_euler", frame=f)
    ease(ring, "scale", "QUAD", "EASE_IN")
    ease(ring, "rotation_euler", "QUAD", "EASE_IN")
    shown_between(ring, 1, RELEASE - 1)

    # the mound: swelling up out of the floor, then squashing down wide just before it bursts
    bm = bmesh.new()
    verts = bmesh.ops.create_uvsphere(bm, u_segments=24, v_segments=12, radius=1.0)["verts"]
    bmesh.ops.delete(bm, geom=[v for v in verts if v.co.z < -0.05], context="VERTS")
    mound = obj(f"Wind{n}_Mound", bm, drop_mat if glowing else water_mat, ink)
    mound.parent = slot
    mound.location = LAUNCH
    for f, (w, h) in ((3, (0.3, 0.1)), (10, (1.1, 1.4)), (15, (1.35, 2.0)), (RELEASE - 3, (2.0, 0.8)), (RELEASE - 1, (2.2, 0.55))):
        mound.scale = (w, w, h)
        mound.keyframe_insert("scale", frame=f)
    ease(mound, "scale", "QUAD", "EASE_OUT")
    shown_between(mound, 3, RELEASE - 1)

    # drops and glints drawn in from all round, faster as they near it
    for i in range(14):
        a = rnd.uniform(0, math.tau)
        start = LAUNCH + Vector((math.cos(a), math.sin(a), 0)) * rnd.uniform(3.5, 5.0) + Vector((0, 0, rnd.uniform(0.3, 2.2)))
        f0 = rnd.randint(2, 11)
        bm = bmesh.new()
        if i % 3 == 0:
            star_bm(bm, Vector(), Vector((0, -1.0, 0.85)), 0.35)
            piece = obj(f"Wind{n}_Glint{i}", bm, flash_mat, 0.0, smooth=False)
        elif spikes:
            drop_bm(bm, Vector(), (LAUNCH + Vector((0, 0, 0.6)) - start), rnd.uniform(0.5, 0.75), rnd.uniform(0.1, 0.15))
            piece = obj(f"Wind{n}_Drop{i}", bm, drop_mat, ink * 0.75)
        else:
            round_drop(bm, rnd.uniform(0.12, 0.18))
            piece = obj(f"Wind{n}_Drop{i}", bm, drop_mat, ink * 0.75)
        piece.parent = slot
        piece.location = start
        piece.keyframe_insert("location", frame=f0)
        piece.location = LAUNCH + Vector((0, 0, 0.6))
        piece.keyframe_insert("location", frame=RELEASE - 2)
        ease(piece, "location", "CUBIC", "EASE_IN")
        key_scale(piece, ((f0, 0.3), (f0 + 3, 1.0), (RELEASE - 2, 0.4)))
        shown_between(piece, f0, RELEASE - 2)

    # the release: impact stars where it bursts
    for i in range(3):
        bm = bmesh.new()
        star_bm(bm, Vector(), Vector((0, -1.0, 0.85)), 1.0, points=6 - (i % 2) * 2, inner=0.25)
        star = obj(f"Wind{n}_Burst{i}", bm, flash_mat, 0.0, smooth=False)
        star.parent = slot
        star.location = LAUNCH + Vector((rnd.uniform(-1.2, 1.2), rnd.uniform(-0.3, 0.6), rnd.uniform(0.8, 1.8)))
        star.rotation_euler = (0, 0, rnd.uniform(0, 1))
        f0 = RELEASE - 1 + i
        key_scale(star, ((f0, 0.4), (f0 + 2, rnd.uniform(2.2, 3.0)), (f0 + 5, 0.001)))
        shown_between(star, f0, f0 + 5)

    # a crown of jets thrown up round it, splaying outward
    for i in range(10 if spikes else 0):
        a = i / 10 * math.tau + rnd.uniform(-0.2, 0.2)
        out = Vector((math.cos(a), math.sin(a), 0))
        bm = bmesh.new()
        drop_bm(bm, Vector(), Vector((0, 0, 1)), rnd.uniform(1.2, 1.9), rnd.uniform(0.13, 0.18))
        jet = obj(f"Wind{n}_Jet{i}", bm, drop_mat, ink * 0.75)
        jet.parent = slot
        f0 = RELEASE + rnd.randint(0, 1)
        lobbed(jet, LAUNCH + out * 1.2 + Vector((0, 0, 0.3)), out * rnd.uniform(4, 7) + Vector((0, 0, rnd.uniform(11, 15))), f0, f0 + 34)
        shown_between(jet, f0, f0 + 34)

    # speed lines: long thin streaks shooting out along the floor ahead, the way the wave goes
    for i in range(9):
        a = math.pi / 2 + math.radians(rnd.uniform(-ARC * 0.5, ARC * 0.5))
        out = Vector((math.cos(a), math.sin(a), 0))
        bm = bmesh.new()
        drop_bm(bm, Vector(), Vector((0, 1, 0)), rnd.uniform(2.5, 4.0), rnd.uniform(0.06, 0.1))
        line = obj(f"Wind{n}_Line{i}", bm, flash_mat, 0.0)
        line.parent = slot
        line.rotation_euler = (0, 0, a - math.pi / 2)
        f0 = RELEASE + rnd.randint(0, 2)
        line.location = LAUNCH + out * 0.5 + Vector((0, 0, rnd.uniform(0.15, 0.9)))
        line.keyframe_insert("location", frame=f0)
        line.location = LAUNCH + out * rnd.uniform(9, 12) + Vector((0, 0, line.location.z))
        line.keyframe_insert("location", frame=f0 + 9)
        ease(line, "location", "QUAD", "EASE_OUT")
        line.scale = (1, 0.4, 1)
        line.keyframe_insert("scale", frame=f0)
        line.scale = (1, 1.4, 1)
        line.keyframe_insert("scale", frame=f0 + 3)
        line.scale = (0.2, 0.3, 0.2)
        line.keyframe_insert("scale", frame=f0 + 9)
        shown_between(line, f0, f0 + 9)

    # a shock ring of foam bursting out along the floor
    for i in range(12):
        a = i / 12 * math.tau + rnd.uniform(-0.15, 0.15)
        out = Vector((math.cos(a), math.sin(a), 0))
        bm = bmesh.new()
        puff_bm(bm, Vector(), rnd.uniform(0.45, 0.7), rnd.random() * 10, squash=0.6)
        puff = obj(f"Wind{n}_Shock{i}", bm, drop_mat if glowing else foam_mat, ink)
        puff.parent = slot
        f0 = RELEASE
        puff.location = LAUNCH + out * 0.8 + Vector((0, 0, 0.2))
        puff.keyframe_insert("location", frame=f0)
        puff.location = LAUNCH + out * rnd.uniform(2.6, 3.4) + Vector((0, 0, 0.35))
        puff.keyframe_insert("location", frame=f0 + 10)
        ease(puff, "location", "EXPO", "EASE_OUT")
        key_scale(puff, ((f0, 0.3), (f0 + 4, 1.2), (f0 + 18, 0.001)))
        shown_between(puff, f0, f0 + 18)


def wake(slot, n, foam_mat, drop_mat, glowing):
    """While it travels: foam left churning on the floor behind its foot, fading away."""
    rnd = random.Random(n * 17)
    for f0 in range(RELEASE + 3, TRAVEL_END, 2):
        for _ in range(2):
            a = math.pi / 2 + math.radians(rnd.uniform(-ARC * 0.4, ARC * 0.4))
            out = Vector((math.cos(a), math.sin(a), 0))
            at = carried(out * (RADIUS - 0.8 * HEIGHT), f0) + Vector((0, 0, 0.08))
            bm = bmesh.new()
            puff_bm(bm, Vector(), rnd.uniform(0.4, 0.65), rnd.random() * 10, squash=0.35)
            patch = obj(f"Wake{n}_{f0}_{_}", bm, drop_mat if glowing else foam_mat, 0.0 if glowing else 0.03)
            patch.parent = slot
            patch.location = at
            patch.rotation_euler = (0, 0, rnd.uniform(0, math.tau))
            key_scale(patch, ((f0, 0.3), (f0 + 3, 1.0), (f0 + 16, 0.001)))
            shown_between(patch, f0, f0 + 16)


def rig_and_crash(coll, n, foam_mat, drop_mat, flash_mat, water_mat, glowing, spikes=True):
    """Parents the wave to an animated rig (rise, travel) under a still Slot empty, topples it with
    shape keys, and stages the crash: white impact flashes where it lands, a wall of foam billows
    bursting up and rolling forward (glowing sparkles for the glowing waves), tall spray jets and
    drops, then a carpet of foam spreading over the floor and fizzling away."""
    global current
    current = coll
    members = list(coll.objects)
    slot = bpy.data.objects.new(f"Slot{n}", None)
    coll.objects.link(slot)
    rig = bpy.data.objects.new(f"Rig{n}", None)
    coll.objects.link(rig)
    rig.parent = slot
    for ob in members:
        ob.parent = rig
        add_topple(ob)
        shown_between(ob, RELEASE, GONE)
    for f, y, k in TRAVEL:
        rig.location = (0, y, 0)
        rig.keyframe_insert("location", index=1, frame=f)
        rig.scale.x = rig.scale.y = k
        rig.keyframe_insert("scale", index=0, frame=f)
        rig.keyframe_insert("scale", index=1, frame=f)
    for f, z in HEIGHT_KEYS:
        rig.scale.z = z
        rig.keyframe_insert("scale", index=2, frame=f)
    interpolate(rig, "location", "LINEAR")
    interpolate(rig, "scale", "LINEAR")
    wind_up(slot, n, water_mat, drop_mat, flash_mat, foam_mat, glowing, spikes)
    wake(slot, n, foam_mat, drop_mat, glowing)

    rnd = random.Random(n * 7)
    land = PIVOT + HEIGHT * 0.8  # where the lip comes down

    # the impact: white stars flashing along the line where it lands, for a few frames
    for i in range(5):
        out = on_arc(rnd, 0.38)
        at = carried(out * land, SLAM) + Vector((0, 0, 1.2))
        bm = bmesh.new()
        star_bm(bm, Vector(), Vector((0, -1.0, 0.85)), 1.0, points=6, inner=0.28)
        star = obj(f"Crash{n}_Flash{i}", bm, flash_mat, 0.0, smooth=False)
        star.parent = slot
        star.location = at
        star.rotation_euler = (0, 0, rnd.uniform(0, 1))
        f0 = SLAM - 1 + i % 2
        key_scale(star, ((f0, 0.5), (f0 + 2, rnd.uniform(2.6, 3.4)), (f0 + 6, 0.001)))
        shown_between(star, f0, f0 + 5)

    # the foam wall: two rows of billows bursting up along the line and rolling forward, the back
    # row taller; they swell past full size, hang, then shrink away drifting up
    for row, (count, reach, rise, size) in enumerate(((13, 1.2, 1.4, 1.0), (10, 2.6, 2.8, 1.3))):
        for i in range(count):
            along = (i + rnd.uniform(-0.3, 0.3)) / (count - 1)
            a = math.pi / 2 + math.radians(-ARC * 0.44 + ARC * 0.88 * along)
            out = Vector((math.cos(a), math.sin(a), 0))
            middle = math.sin(math.pi * min(max(along, 0), 1)) ** 0.7  # 1 in the middle, 0 at the ends
            f0 = SLAM - 1 + rnd.randint(0, 2) + row
            base = carried(out * (land - 0.6), SLAM)
            bm = bmesh.new()
            if glowing:
                star_bm(bm, Vector(), Vector((0, -1.0, 0.85)), 0.55)
                piece = obj(f"Crash{n}_Wall{row}_{i}", bm, flash_mat, 0.0, smooth=False)
            else:
                puff_bm(bm, Vector(), size * (0.55 + 0.6 * middle) * rnd.uniform(0.75, 1.3), rnd.random() * 10)
                piece = obj(f"Crash{n}_Wall{row}_{i}", bm, foam_mat, 0.05)
            piece.parent = slot
            piece.rotation_euler = (0, 0, rnd.uniform(0, math.tau))
            piece.location = base + Vector((0, 0, 0.3))
            piece.keyframe_insert("location", frame=f0)
            piece.location = base + out * reach + Vector((0, 0, rise * (0.45 + 0.75 * middle) * rnd.uniform(0.75, 1.25)))
            piece.keyframe_insert("location", frame=f0 + 8)
            piece.location = base + out * (reach + 1.2) + Vector((0, 0, rise + 0.9))
            piece.keyframe_insert("location", frame=f0 + 34)
            ease(piece, "location", "EXPO", "EASE_OUT")
            last = f0 + 34 - rnd.randint(0, 8)
            key_scale(piece, ((f0, 0.2), (f0 + 5, 1.25), (f0 + 10, 1.0), (last - 12, 0.9), (last, 0.001)))
            shown_between(piece, f0, last)

    # spray jets: tall thin streaks shot up and forward out of the wall, and drops flung off it (round
    # ones, without the jets, when spikes is off)
    for i in range(10 if spikes else 0):
        out = on_arc(rnd)
        bm = bmesh.new()
        drop_bm(bm, Vector(), Vector((0, 0, 1)), rnd.uniform(1.4, 2.2), rnd.uniform(0.12, 0.17))
        jet = obj(f"Crash{n}_Jet{i}", bm, drop_mat, 0.0 if glowing else 0.03)
        jet.parent = slot
        f0 = SLAM + rnd.randint(0, 2)
        start = carried(out * land, SLAM) + Vector((0, 0, 0.6))
        lobbed(jet, start, out * rnd.uniform(3, 6) + Vector((0, 0, rnd.uniform(13, 18))), f0, f0 + 40)
        shown_between(jet, f0, f0 + 40)
    for i in range(16):
        out = on_arc(rnd)
        bm = bmesh.new()
        if spikes:
            drop_bm(bm, Vector(), Vector((0, 0, 1)), rnd.uniform(0.5, 0.8), rnd.uniform(0.12, 0.18))
        else:
            round_drop(bm, rnd.uniform(0.14, 0.22))
        drop = obj(f"Crash{n}_Drop{i}", bm, drop_mat, 0.0 if glowing else 0.03)
        drop.parent = slot
        f0 = SLAM + rnd.randint(0, 3)
        start = carried(out * land, SLAM) + Vector((0, 0, rnd.uniform(0.8, 2.0)))
        lobbed(drop, start, out * rnd.uniform(6, 11) + Vector((0, 0, rnd.uniform(5, 9))), f0, f0 + 30)
        shown_between(drop, f0, f0 + 30)

    # the foam carpet: low flat patches spreading out over the floor, lingering, then fizzling
    for i in range(12):
        out = on_arc(rnd, 0.5)
        f0 = SLAM + 2 + rnd.randint(0, 3)
        base = carried(out * (land + rnd.uniform(-0.5, 1.5)), SLAM)
        bm = bmesh.new()
        puff_bm(bm, Vector(), rnd.uniform(0.8, 1.2), rnd.random() * 10, squash=0.32)
        patch = obj(f"Crash{n}_Carpet{i}", bm, drop_mat if glowing else foam_mat, 0.0 if glowing else 0.04)
        patch.parent = slot
        patch.rotation_euler = (0, 0, rnd.uniform(0, math.tau))
        patch.location = base + Vector((0, 0, 0.08))
        patch.keyframe_insert("location", frame=f0)
        patch.location = base + out * rnd.uniform(2.0, 3.5) + Vector((0, 0, 0.08))
        patch.keyframe_insert("location", frame=f0 + 30)
        ease(patch, "location", "EXPO", "EASE_OUT")
        last = SLAM + 40 + rnd.randint(-4, 6)
        key_scale(patch, ((f0, 0.2), (f0 + 8, 1.35), (last - 10, 1.1), (last, 0.001)))
        shown_between(patch, f0, last)


