"""Vex's full kit as 3D effects, six stations in one scene, for review in Blender's viewport.

    blender -b --factory-startup -P vex_kit.py -- [stills]
Builds vex_kit.blend (smoke cache beside it). With "stills", also renders a few overview frames.

The timeline runs at TIME frames per real second (2x slow motion at 30 fps) and loops every
LOOP frames. Stations (each with Vex and target dummies), left to right, back row then front:
  Starshard (LMB) | Piercing Bolt (RMB) | Prism Ward (Q, counter + reflect)
  Arcane Snare (E) | Astral Barrage (R) | Phase Shift (Space, smoke form)
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

OUT = os.path.dirname(os.path.abspath(__file__))
STILLS = "stills" in sys.argv
TIME = 60  # timeline frames per real second
LOOP = 240
random.seed(11)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "VexKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
for attr, value in (("volumetric_tile_size", "4"), ("volumetric_samples", 32), ("volumetric_end", 120.0)):
    if hasattr(sc.eevee, attr):
        setattr(sc.eevee, attr, value)
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.008, 0.007, 0.018, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

VIOLET = [(1, 1, 1), (0.86, 0.78, 1.0), (0.62, 0.45, 1.0), (0.24, 0.1, 0.5)]
GOLD = [(1, 1, 1), (1.0, 0.93, 0.7), (1.0, 0.76, 0.28), (0.5, 0.26, 0.04)]
CYAN = [(1, 1, 1), (0.8, 0.95, 1.0), (0.45, 0.85, 1.0), (0.08, 0.3, 0.55)]
PINK = [(1, 1, 1), (1.0, 0.82, 0.96), (1.0, 0.45, 0.86), (0.45, 0.06, 0.36)]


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
    ob = bpy.data.objects.new(name, template.data)
    ob.visible_shadow = False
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
    els[1].position, els[1].color = 0.22, (*palette[1], 1)
    els.new(0.5).color = (*palette[2], 1)
    els.new(0.8).color = (*palette[3], 1)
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


def fade_node(nt, value=1.0):
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = value
    return fade.outputs[0]


def mat_rim(name, palette, strength, dark_core=False, opacity=1.0):
    """Glow on the silhouette edges in hard bands; optional dark crystal core."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.surface_render_method = "BLENDED"
    nt = m.node_tree
    nt.nodes.clear()
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.4
    color = band_ramp(nt, math_node(nt, "SUBTRACT", 1.0, lw.outputs["Facing"]), palette)
    glow = map_range(nt, lw.outputs["Facing"], 0.05, 0.6, 0.15, 1.0)
    strength_socket = math_node(nt, "MULTIPLY", math_node(nt, "MULTIPLY", glow, fade_node(nt, opacity)), strength)
    if dark_core:
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bsdf.inputs["Base Color"].default_value = (*[c * 0.25 for c in palette[3]], 1)
        bsdf.inputs["Metallic"].default_value = 0.6
        bsdf.inputs["Roughness"].default_value = 0.15
        em = nt.nodes.new("ShaderNodeEmission")
        nt.links.new(color, em.inputs["Color"])
        nt.links.new(strength_socket, em.inputs["Strength"])
        add = nt.nodes.new("ShaderNodeAddShader")
        nt.links.new(bsdf.outputs[0], add.inputs[0])
        nt.links.new(em.outputs[0], add.inputs[1])
        nt.links.new(add.outputs[0], out.inputs["Surface"])
    else:
        additive(nt, color, strength_socket)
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
    nt.links.new(uv, sep.inputs[0])
    across = math_node(nt, "MULTIPLY", math_node(nt, "ABSOLUTE", math_node(nt, "SUBTRACT", sep.outputs["Y"], 0.5)), 2.0)
    color = band_ramp(nt, across, palette)
    alpha = map_range(nt, across, 0.9, 1.0, 1.0, 0.0)
    if fade_u:
        alpha = math_node(nt, "MULTIPLY", alpha, map_range(nt, sep.outputs["X"], 0.0, 1.0, 1.0, 0.0, smooth=True))
    if flicker:
        noise = nt.nodes.new("ShaderNodeTexNoise")
        noise.inputs["Scale"].default_value = 5.0
        nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["Object"], noise.inputs["Vector"])
        alpha = math_node(nt, "MULTIPLY", alpha, map_range(nt, noise.outputs["Fac"], 0.35, 0.6, 0.4, 1.0))
    alpha = math_node(nt, "MULTIPLY", alpha, fade_node(nt))
    additive(nt, color, math_node(nt, "MULTIPLY", alpha, strength))
    return m


def key_fade(material, pairs):
    socket = material.node_tree.nodes["Fade"].outputs[0]
    for frame, value in pairs:
        socket.default_value = value
        socket.keyframe_insert("default_value", frame=frame)
    ease(material.node_tree, "QUAD", "EASE_OUT")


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


# ======================================================================= template meshes (+Y forward)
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


def star_mesh(points, r_outer, r_inner, thickness):
    """A faceted star: alternating outer/inner points around Z, raised to a ridge at the centre."""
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


def strip_mesh(length, width):
    """Flat lane along +Y from the origin; u along the length, v across."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    pts = ((-width / 2, 0), (width / 2, 0), (width / 2, length), (-width / 2, length))
    f = bm.faces.new([bm.verts.new((x, y, 0)) for x, y in pts])
    for loop, (x, y) in zip(f.loops, pts):
        loop[uvl].uv = (y / length, x / width + 0.5)
    return bm


def torus(name, major, minor, material, segments=64):
    bm = bmesh.new()
    for i in range(segments):
        a = i / segments * math.tau
        centre = Vector((math.cos(a) * major, math.sin(a) * major, 0))
        for j in range(8):
            b = j / 8 * math.tau
            n = Vector((math.cos(a) * math.cos(b), math.sin(a) * math.cos(b), math.sin(b)))
            bm.verts.new(centre + n * minor)
    bm.verts.ensure_lookup_table()
    for i in range(segments):
        for j in range(8):
            a = bm.verts[i * 8 + j]
            b = bm.verts[i * 8 + (j + 1) % 8]
            c = bm.verts[((i + 1) % segments) * 8 + (j + 1) % 8]
            d = bm.verts[((i + 1) % segments) * 8 + j]
            bm.faces.new((a, b, c, d))
    return mesh_object(name, bm, material, smooth=True)


def sphere(name, radius, material, subdivisions=2):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=subdivisions, radius=radius)
    return mesh_object(name, bm, material, smooth=True)


M = {
    "star_core": mat_rim("StarCore", GOLD, 2.6, dark_core=True),
    "star_edge": mat_rim("StarEdge", VIOLET, 3.4),
    "lance_core": mat_rim("LanceCore", CYAN, 2.8, dark_core=True),
    "lance_edge": mat_rim("LanceEdge", CYAN, 3.6),
    "prism": mat_rim("Prism", VIOLET, 3.4),
    "snare": mat_rim("SnareCore", PINK, 3.0),
    "shard": mat_rim("Shard", VIOLET, 3.0),
    "gold_shard": mat_rim("GoldShard", GOLD, 3.0),
    "mote": mat_rim("Mote", VIOLET, 4.0),
    "gold_mote": mat_rim("GoldMote", GOLD, 4.0),
    "ribbon": mat_strip("Ribbon", VIOLET, 2.6, fade_u=True, flicker=True),
    "cyan_ribbon": mat_strip("CyanRibbon", CYAN, 2.6, fade_u=True, flicker=True),
    "spike": mat_strip("Spike", VIOLET, 3.2, fade_u=True),
    "gold_spike": mat_strip("GoldSpike", GOLD, 3.2, fade_u=True),
    "cyan_spike": mat_strip("CyanSpike", CYAN, 3.2, fade_u=True),
}

T = {}
T["star"] = mesh_object("T_Star", star_mesh(4, 0.75, 0.22, 0.22), M["star_core"])
T["star_shell"] = mesh_object("T_StarShell", star_mesh(4, 0.95, 0.3, 0.3), M["star_edge"], smooth=True)
T["gold_star"] = mesh_object("T_GoldStar", star_mesh(5, 1.0, 0.42, 0.3), mat_rim("GoldStarMat", GOLD, 3.4))
T["lance"] = mesh_object("T_Lance", crystal_mesh(3.4, 0.22), M["lance_core"])
T["lance_shell"] = mesh_object("T_LanceShell", crystal_mesh(3.8, 0.3), M["lance_edge"], smooth=True)
bm = crystal_mesh(1.3, 0.32, sides=3, head=0.5, tail=0.5)
T["prism"] = mesh_object("T_Prism", bm, M["prism"])
bm = crystal_mesh(0.9, 0.16, sides=4, head=0.5, tail=0.35)
T["shard"] = mesh_object("T_Shard", bm, M["shard"])
bm = crystal_mesh(0.9, 0.16, sides=4, head=0.5, tail=0.35)
T["gold_shard"] = mesh_object("T_GoldShard", bm, M["gold_shard"])
bm = bmesh.new()
bmesh.ops.create_icosphere(bm, subdivisions=0, radius=0.18)
for v in bm.verts:
    v.co.y *= 1.8
T["mote"] = mesh_object("T_Mote", bm, M["mote"])
bm = bmesh.new()
bmesh.ops.create_icosphere(bm, subdivisions=0, radius=0.18)
for v in bm.verts:
    v.co.y *= 1.8
T["gold_mote"] = mesh_object("T_GoldMote", bm, M["gold_mote"])
T["spike"] = mesh_object("T_Spike", spike_mesh(1.5, 0.34), M["spike"])
T["gold_spike"] = mesh_object("T_GoldSpike", spike_mesh(1.5, 0.34), M["gold_spike"])
T["cyan_spike"] = mesh_object("T_CyanSpike", spike_mesh(1.5, 0.34), M["cyan_spike"])
T["rib_a"] = mesh_object("T_RibA", ribbon_mesh(3.0, 0.55, 0.36, 1.4, 0.0), M["ribbon"])
T["rib_b"] = mesh_object("T_RibB", ribbon_mesh(3.0, 0.55, 0.36, 1.4, math.pi), M["ribbon"])
T["lrib_a"] = mesh_object("T_LRibA", ribbon_mesh(9.0, 0.45, 0.4, 3.0, 0.0), M["cyan_ribbon"])
T["lrib_b"] = mesh_object("T_LRibB", ribbon_mesh(9.0, 0.45, 0.4, 3.0, math.pi), M["cyan_ribbon"])
T["snare_core"] = sphere("T_SnareCore", 0.55, M["snare"])
T["gyro"] = torus("T_Gyro", 0.95, 0.06, mat_rim("GyroMat", PINK, 3.4))
T["shackle"] = torus("T_Shackle", 1.25, 0.09, mat_rim("ShackleMat", PINK, 3.4))
T["ring_violet"] = torus("T_RingViolet", 1.0, 0.07, mat_rim("RingViolet", VIOLET, 3.0))
T["ring_gold"] = torus("T_RingGold", 1.0, 0.06, mat_rim("RingGold", GOLD, 3.0))
T["ring_cyan"] = torus("T_RingCyan", 1.0, 0.07, mat_rim("RingCyan", CYAN, 3.0))
T["ring_pink"] = torus("T_RingPink", 1.0, 0.06, mat_rim("RingPink", PINK, 3.0))


# ======================================================================= shared pieces
def yaw_of(direction):
    return math.atan2(direction.y, direction.x) - math.pi / 2


def cone_dir(direction, degrees, lift=(0.0, 0.25)):
    a = math.atan2(direction.y, direction.x) + math.radians(random.uniform(-degrees, degrees))
    return Vector((math.cos(a), math.sin(a), random.uniform(*lift))).normalized()


def flying_piece(template, name, origin, velocity, f0, life, size, spin=None, gravity=0.0):
    """Flies out, slows (ease out) and shrinks away."""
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


def burst(centre, direction, f0, spikes, shards, spike_t="spike", shard_t="shard", cone=180, speed=(14, 24), scale=1.0):
    for i in range(spikes):
        d = cone_dir(direction, cone, (-0.1, 0.5))
        flying_piece(T[spike_t], f"{spike_t}_{f0}_{i}_{centre.x:.0f}", centre, d * random.uniform(*speed) * scale, f0,
                     random.randint(10, 16), random.uniform(1.0, 1.5) * scale)
    for i in range(shards):
        d = cone_dir(direction, cone, (0.1, 0.7))
        flying_piece(T[shard_t], f"{shard_t}_{f0}_{i}_{centre.x:.0f}", centre, d * random.uniform(6, 11) * scale, f0,
                     random.randint(20, 32), random.uniform(0.6, 0.9) * scale,
                     spin=(random.uniform(-8, 8), random.uniform(-8, 8), 0), gravity=1.0)


def trail_motes(tag, start, end, f0, f1, template="mote", every=1):
    direction = (end - start).normalized()
    for fr in range(f0 + 1, f1, every):
        t = (fr - f0) / max(f1 - f0, 1)
        at = start.lerp(end, t) + Vector((random.uniform(-0.3, 0.3), random.uniform(-0.3, 0.3), random.uniform(-0.25, 0.35)))
        drift = -direction * random.uniform(1, 3) + Vector((random.uniform(-1.2, 1.2), random.uniform(-1.2, 1.2), random.uniform(0.4, 2)))
        flying_piece(T[template], f"{tag}_Trail{fr}", at, drift, fr, random.randint(18, 32), random.uniform(0.5, 0.9),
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
    m.surface_render_method = "BLENDED"
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*base, 1)
    b.inputs["Roughness"].default_value = 0.55
    lw = m.node_tree.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.25
    m.node_tree.links.new(lw.outputs["Fresnel"], b.inputs["Emission Strength"])
    b.inputs["Emission Color"].default_value = (*rim, 1)
    me.materials.append(m)
    ob = link(bpy.data.objects.new(name, me))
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
    cu.materials.append(emissive("LabelMat_" + text, (0.85, 0.82, 1.0), 0.7))
    ob = link(bpy.data.objects.new("Label_" + text, cu))
    ob.location = location
    return ob


VEX_BASE, VEX_RIM = (0.1, 0.06, 0.18), (0.62, 0.45, 1.0)
DUMMY_BASE, DUMMY_RIM = (0.32, 0.12, 0.08), (0.9, 0.4, 0.2)
HAND_Z = 2.4
X_AXIS = Vector((1, 0, 0))


def cast_gather(tag, hand, f0, f1, template="mote", count=12, radius=2.4):
    for i in range(count):
        offset = Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-0.5, 0.8))).normalized() * random.uniform(radius * 0.7, radius)
        start = f0 + random.randint(0, max(1, (f1 - f0) - 6))
        life = max(5, f1 - start - random.randint(0, 3))
        flying_piece(T[template], f"{tag}_Gather{i}", hand + offset, -offset / (life / TIME), start, life, random.uniform(0.6, 1.0))


def lane(tag, origin, direction, length, width, palette, f0, f1):
    m = mat_strip(tag + "_LaneMat", palette, 2.0)
    nt = m.node_tree
    # fill: bright where u < Fill, faint elsewhere
    uv = nt.nodes.new("ShaderNodeTexCoord").outputs["UV"]
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv, sep.inputs[0])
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
    strip_mesh(length, width).to_mesh(ob.data)
    ob.data.materials.append(m)
    ob.visible_shadow = False
    ob.location = Vector((origin.x, origin.y, 0.03)) + direction * 1.0
    ob.rotation_euler = (0, 0, yaw_of(direction))
    for f, v in ((f0, 0.0), (f1, 1.02)):
        fill.outputs[0].default_value = v
        fill.outputs[0].keyframe_insert("default_value", frame=f)
    ease(nt, "LINEAR")
    key_fade(m, ((f0, 0.0), (f0 + 3, 1.0), (f1, 1.0), (f1 + 8, 0.0)))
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
mix.inputs["A"].default_value = (0.075, 0.07, 0.14, 1)
mix.inputs["B"].default_value = (0.12, 0.11, 0.22, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.55
floor_me.materials.append(fm)
moon = link(bpy.data.objects.new("Moon", bpy.data.lights.new("Moon", "SUN")))
moon.data.energy = 2.2
moon.data.color = (0.62, 0.64, 1.0)
moon.rotation_euler = (math.radians(50), 0, math.radians(35))

STATIONS = {
    "Starshard": Vector((-26, 11, 0)),
    "Piercing Bolt": Vector((0, 11, 0)),
    "Prism Ward": Vector((26, 11, 0)),
    "Arcane Snare": Vector((-26, -12, 0)),
    "Astral Barrage": Vector((0, -12, 0)),
    "Phase Shift": Vector((26, -12, 0)),
}
KEYS = {"Starshard": "LMB", "Piercing Bolt": "RMB", "Prism Ward": "Q", "Arcane Snare": "E", "Astral Barrage": "R", "Phase Shift": "SPACE"}
for name, at in STATIONS.items():
    label(f"{KEYS[name]}  {name}", at + Vector((0, 8.5, 0.05)))


# ======================================================================= 1. Starshard (LMB)
def starshard(base, f_cast):
    vex, _ = capsule("Vex_Starshard", base + Vector((-9, 0, 0)), VEX_BASE, VEX_RIM)
    dummy, dmat = capsule("Dummy_Starshard", base + Vector((8, 0, 0)), DUMMY_BASE, DUMMY_RIM)
    hand = base + Vector((-8, 0, HAND_Z))
    cast = round(0.25 * TIME)
    f_rel = f_cast + cast
    distance = 15.2
    f_hit = f_rel + round(distance / 90 * TIME)
    tag = f"SS{f_cast}"
    # cast: a star forms at the hand, motes gathering
    form = empty(tag + "_Form")
    form.location = hand
    key(form, f_cast, scale=0.05, rot=(0, 0, 0))
    key(form, f_rel, scale=0.8, rot=(0, 0, math.radians(180)))
    ease(form, "QUAD", "EASE_IN")
    for t in ("star", "star_shell"):
        p = inst(T[t], f"{tag}_Form_{t}")
        p.parent = form
        p.rotation_euler = (math.radians(90), 0, 0)
        hide_outside(p, f_cast, f_rel - 1)
    cast_gather(tag, hand, f_cast, f_rel, "gold_mote", 10, 2.0)
    # flight: spinning star in its violet shell, twin ribbons, glint trail, a travelling light
    bolt = empty(tag + "_Bolt")
    bolt.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(bolt, f_rel, loc=hand, scale=0.5)
    key(bolt, f_rel + 2, scale=1.0)
    key(bolt, f_hit, loc=hand + X_AXIS * distance, scale=1.0)
    ease(bolt, "LINEAR", paths=["location"])
    ease(bolt, "BACK", "EASE_OUT", paths=["scale"])
    hide_outside(bolt, f_rel, f_hit + 12)
    spin = empty(tag + "_Spin")
    spin.parent = bolt
    key(spin, f_rel, rot=(math.radians(90), 0, 0))
    key(spin, f_hit, rot=(math.radians(90), (f_hit - f_rel) / TIME * 6 * math.tau, 0))
    ease(spin, "LINEAR")
    for t in ("star", "star_shell"):
        p = inst(T[t], f"{tag}_{t}")
        p.parent = spin
        hide_outside(p, f_rel, f_hit)
    for t in ("rib_a", "rib_b"):
        r = inst(T[t], f"{tag}_{t}")
        r.parent = bolt
        r.location = (0, -0.4, 0)
        hide_outside(r, f_rel, f_hit + 4)
    trail_motes(tag, hand, hand + X_AXIS * distance, f_rel, f_hit, "gold_mote")
    lt = light(tag + "_Light", (0.75, 0.6, 1.0), bolt)
    key_light(lt, ((f_rel - 1, 0), (f_rel, 400), (f_hit, 400), (f_hit + 14, 0)))
    # hit: a starburst of gold spikes and violet shards, a ring, the dummy flashes
    hit = hand + X_AXIS * distance
    burst(hit, X_AXIS, f_hit, 9, 5, "gold_spike", "shard", cone=55)
    ring_pulse(T["ring_violet"], tag + "_HitRing", hit, f_hit, 14, 0.3, 2.2, flat=False, rot=(0, math.radians(90), 0))
    flash_dummy(dmat, f_hit)


# ======================================================================= 2. Piercing Bolt (RMB)
def piercing_bolt(base, f_cast):
    capsule("Vex_Bolt", base + Vector((-11, 0, 0)), VEX_BASE, VEX_RIM)
    _, d1 = capsule("Dummy_Bolt1", base + Vector((1, 0.4, 0)), DUMMY_BASE, DUMMY_RIM)
    _, d2 = capsule("Dummy_Bolt2", base + Vector((7, -0.3, 0)), DUMMY_BASE, DUMMY_RIM)
    hand = base + Vector((-10, 0, HAND_Z))
    cast = round(0.5 * TIME)
    f_rel = f_cast + cast
    distance = 24.0
    speed = 160.0
    f_end = f_rel + round(distance / speed * TIME)
    tag = f"PB{f_cast}"
    lane(tag, hand, X_AXIS, 22, 0.7, CYAN, f_cast, f_rel)
    # wind-up: the lance forms at the hand, three rings closing in around it
    form = empty(tag + "_Form")
    form.location = hand
    form.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(form, f_cast, scale=0.05)
    key(form, f_rel, scale=0.9)
    ease(form, "QUAD", "EASE_IN")
    for t in ("lance", "lance_shell"):
        p = inst(T[t], f"{tag}_Form_{t}")
        p.parent = form
        hide_outside(p, f_cast, f_rel - 1)
    for k in range(3):
        ring = inst(T["ring_cyan"], f"{tag}_Charge{k}")
        ring.location = hand + X_AXIS * (0.6 + k * 0.9)
        ring.rotation_euler = (0, math.radians(90), 0)
        s0 = 2.6 - k * 0.4
        key(ring, f_cast + k * 4, scale=(s0, s0, s0))
        key(ring, f_rel, scale=(0.25, 0.25, 0.25))
        ease(ring, "QUAD", "EASE_IN")
        hide_outside(ring, f_cast + k * 4, f_rel)
    cast_gather(tag, hand, f_cast, f_rel, "mote", 14, 2.6)
    # flight: lance with spiral ribbons, very fast, through both dummies
    bolt = empty(tag + "_Bolt")
    bolt.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(bolt, f_rel, loc=hand)
    key(bolt, f_end, loc=hand + X_AXIS * distance)
    ease(bolt, "LINEAR")
    hide_outside(bolt, f_rel, f_end + 16)
    for t in ("lance", "lance_shell"):
        p = inst(T[t], f"{tag}_{t}")
        p.parent = bolt
        hide_outside(p, f_rel, f_end)
    spin = empty(tag + "_RibSpin")
    spin.parent = bolt
    key(spin, f_rel, rot=(0, 0, 0))
    key(spin, f_end + 16, rot=(0, -6 * math.tau * (f_end + 16 - f_rel) / TIME, 0))
    ease(spin, "LINEAR")
    for t in ("lrib_a", "lrib_b"):
        r = inst(T[t], f"{tag}_{t}")
        r.parent = spin
        hide_outside(r, f_rel, f_end + 8)
    # long fading wake left along the path
    wake_m = mat_strip(tag + "_WakeMat", CYAN, 2.4)
    wake = link(bpy.data.objects.new(tag + "_Wake", bpy.data.meshes.new(tag + "_WakeMesh")))
    strip_mesh(1.0, 0.55).to_mesh(wake.data)
    wake.data.materials.append(wake_m)
    wake.visible_shadow = False
    wake.location = hand
    wake.rotation_euler = (math.radians(90), 0, yaw_of(X_AXIS))
    key(wake, f_rel, scale=(1, 0.01, 1))
    key(wake, f_end, scale=(1, distance, 1))
    ease(wake, "LINEAR")
    key_fade(wake_m, ((f_end, 1.0), (f_end + 18, 0.0)))
    hide_outside(wake, f_rel, f_end + 18)
    lt = light(tag + "_Light", (0.5, 0.85, 1.0), bolt)
    key_light(lt, ((f_rel - 1, 0), (f_rel, 700), (f_end, 700), (f_end + 10, 0)))
    for dmat, x in ((d1, 1), (d2, 7)):
        point = Vector((base.x + x, base.y, HAND_Z))
        f_hit = f_rel + round((point.x - hand.x) / speed * TIME)
        ring_pulse(T["ring_cyan"], f"{tag}_Pierce{x}", point, f_hit, 12, 0.4, 2.0, flat=False, rot=(0, math.radians(90), 0))
        burst(point, X_AXIS, f_hit, 6, 3, "cyan_spike", "shard", cone=25, speed=(20, 30))
        flash_dummy(dmat, f_hit)
    burst(hand + X_AXIS * distance, X_AXIS, f_end, 4, 8, "cyan_spike", "shard", cone=35, speed=(6, 12))


# ======================================================================= 3. Prism Ward (Q)
def prism_ward(base, f0):
    vex, vmat = capsule("Vex_Prism", base + Vector((-2, 0, 0)), VEX_BASE, VEX_RIM)
    _, dmat = capsule("Dummy_Prism", base + Vector((9, 0, 0)), DUMMY_BASE, DUMMY_RIM)
    tag = f"PW{f0}"
    duration = round(2.0 * TIME)
    # Vex's own silhouette glows for the whole stance (no shell)
    lw = vmat.node_tree.nodes["Layer Weight"].inputs["Blend"]
    em = vmat.node_tree.nodes["Principled BSDF"].inputs["Emission Color"]
    for f, v in ((f0 - 1, 0.25), (f0 + 4, 0.85), (f0 + duration, 0.85), (f0 + duration + 8, 0.25)):
        lw.default_value = v
        lw.keyframe_insert("default_value", frame=f)
    centre = base + Vector((-2, 0, 0))
    # three prisms orbiting at chest height, facing out
    orbit = empty(tag + "_Orbit")
    orbit.location = centre + Vector((0, 0, 2.2))
    key(orbit, f0, rot=(0, 0, 0), scale=0.2)
    key(orbit, f0 + 6, scale=1.0)
    key(orbit, f0 + duration, rot=(0, 0, math.tau * 1.5), scale=1.0)
    key(orbit, f0 + duration + 8, scale=0.0)
    ease(orbit, "LINEAR", paths=["rotation_euler"])
    ease(orbit, "BACK", "EASE_OUT", paths=["scale"])
    for k in range(3):
        p = inst(T["prism"], f"{tag}_Prism{k}")
        p.parent = orbit
        a = k / 3 * math.tau
        p.location = (math.cos(a) * 1.7, math.sin(a) * 1.7, 0)
        p.rotation_euler = (math.radians(90), 0, a)
        hide_outside(p, f0, f0 + duration + 8)
    ring_pulse(T["ring_violet"], tag + "_Floor", centre + Vector((0, 0, 0.05)), f0, 10, 0.5, 2.4)
    # an attacker's orb flies in, hits the ward, and is reflected back as Vex's
    f_shot = f0 + 30
    f_contact = f_shot + 14
    f_back = f_contact + 12
    attacker_hand = base + Vector((8, 0, HAND_Z))
    contact = centre + Vector((1.6, 0, 2.2))
    orb = sphere(f"{tag}_Orb", 0.35, emissive(f"{tag}_OrbMat", (1.0, 0.45, 0.25), 6.0))
    lib.objects.unlink(orb)
    link(orb)
    key(orb, f_shot, loc=attacker_hand)
    key(orb, f_contact, loc=contact)
    ease(orb, "LINEAR")
    hide_outside(orb, f_shot, f_contact)
    # reflection: prism flash and the orb returning violet
    burst(contact, X_AXIS, f_contact, 8, 6, "spike", "shard", cone=70, speed=(10, 18))
    ring_pulse(T["ring_violet"], tag + "_Reflect", contact, f_contact, 12, 0.3, 2.4, flat=False, rot=(0, math.radians(90), 0))
    back = empty(tag + "_Back")
    back.rotation_euler = (0, 0, yaw_of(X_AXIS))
    key(back, f_contact, loc=contact)
    key(back, f_back, loc=attacker_hand)
    ease(back, "LINEAR")
    hide_outside(back, f_contact, f_back)
    for t in ("star", "star_shell"):
        p = inst(T[t], f"{tag}_Back_{t}")
        p.parent = back
        p.rotation_euler = (math.radians(90), 0, 0)
        hide_outside(p, f_contact, f_back)
    for t in ("rib_a", "rib_b"):
        r = inst(T[t], f"{tag}_Back_{t}")
        r.parent = back
        hide_outside(r, f_contact, f_back)
    burst(attacker_hand, X_AXIS, f_back, 7, 4, "gold_spike", "shard", cone=50)
    flash_dummy(dmat, f_back)


# ======================================================================= 4. Arcane Snare (E)
def arcane_snare(base, f_cast):
    capsule("Vex_Snare", base + Vector((-9, 0, 0)), VEX_BASE, VEX_RIM)
    dummy, dmat = capsule("Dummy_Snare", base + Vector((6, 0, 0)), DUMMY_BASE, DUMMY_RIM)
    hand = base + Vector((-8, 0, HAND_Z))
    cast = round(0.3 * TIME)
    f_rel = f_cast + cast
    distance = 13.2
    f_hit = f_rel + round(distance / 40 * TIME)
    root_time = round(1.2 * TIME)
    tag = f"AS{f_cast}"
    cast_gather(tag, hand, f_cast, f_rel, "mote", 10, 2.0)
    orb = empty(tag + "_Orb")
    key(orb, f_rel, loc=hand, scale=0.3)
    key(orb, f_rel + 5, scale=1.0)
    key(orb, f_hit, loc=hand + X_AXIS * distance, scale=1.0)
    ease(orb, "LINEAR", paths=["location"])
    ease(orb, "BACK", "EASE_OUT", paths=["scale"])
    hide_outside(orb, f_rel, f_hit)
    core = inst(T["snare_core"], tag + "_Core")
    core.parent = orb
    hide_outside(core, f_rel, f_hit)
    for k, axis in enumerate(((1, 0, 0), (0, 1, 0), (0.7, 0.7, 0))):
        g = inst(T["gyro"], f"{tag}_Gyro{k}")
        g.parent = orb
        spins = (f_hit - f_rel) / TIME * (3 + k)
        key(g, f_rel, rot=(0, 0, 0))
        key(g, f_hit, rot=(axis[0] * spins * math.tau, axis[1] * spins * math.tau, axis[2] * spins * math.tau))
        ease(g, "LINEAR")
        hide_outside(g, f_rel, f_hit)
    trail_motes(tag, hand, hand + X_AXIS * distance, f_rel, f_hit, "mote", 2)
    lt = light(tag + "_Light", (1.0, 0.5, 0.9), orb)
    key_light(lt, ((f_rel - 1, 0), (f_rel, 350), (f_hit, 350), (f_hit + 1, 0)))
    # root: a rune circle on the floor and three shackle rings that snap tight around the target
    target = base + Vector((6, 0, 0))
    burst(hand + X_AXIS * distance, X_AXIS, f_hit, 6, 4, "spike", "shard", cone=60)
    flash_dummy(dmat, f_hit)
    rune = inst(T["ring_pink"], tag + "_Rune")
    rune.location = target + Vector((0, 0, 0.05))
    key(rune, f_hit, scale=(0.4, 0.4, 0.5), rot=(0, 0, 0))
    key(rune, f_hit + 8, scale=(2.2, 2.2, 0.5))
    key(rune, f_hit + root_time, rot=(0, 0, math.radians(90)), scale=(2.2, 2.2, 0.5))
    key(rune, f_hit + root_time + 8, scale=(2.6, 2.6, 0.2))
    ease(rune, "BACK", "EASE_OUT", paths=["scale"])
    ease(rune, "LINEAR", paths=["rotation_euler"])
    hide_outside(rune, f_hit, f_hit + root_time + 8)
    for k, h in enumerate((0.8, 2.0, 3.2)):
        s = inst(T["shackle"], f"{tag}_Shackle{k}")
        s.location = target + Vector((0, 0, h))
        key(s, f_hit + k * 2, scale=(1.8, 1.8, 1.8), rot=(0, 0, 0))
        key(s, f_hit + k * 2 + 7, scale=(0.95, 0.95, 0.95))
        key(s, f_hit + root_time, rot=(0, 0, (1 if k % 2 == 0 else -1) * math.radians(120)), scale=(0.95, 0.95, 0.95))
        key(s, f_hit + root_time + 6, scale=(1.6, 1.6, 0.2))
        ease(s, "BACK", "EASE_OUT", paths=["scale"])
        ease(s, "LINEAR", paths=["rotation_euler"])
        hide_outside(s, f_hit + k * 2, f_hit + root_time + 6)
    burst(target + Vector((0, 0, 2)), X_AXIS, f_hit + root_time, 6, 8, "spike", "shard", cone=180, speed=(6, 12))


# ======================================================================= 5. Astral Barrage (R)
def astral_barrage(base, f_cast):
    capsule("Vex_Barrage", base + Vector((-11, -2, 0)), VEX_BASE, VEX_RIM)
    for k, off in enumerate((Vector((-2, 2, 0)), Vector((3, -1, 0)))):
        capsule(f"Dummy_Barrage{k}", base + off, DUMMY_BASE, DUMMY_RIM)
    tag = f"AB{f_cast}"
    radius = 7.0
    f_mark = f_cast + round(0.5 * TIME)
    # the area: an outer gold ring that stays while the barrage lands
    edge = inst(T["ring_gold"], tag + "_Edge")
    edge.location = base + Vector((0, 0, 0.05))
    key(edge, f_mark, scale=(0.3, 0.3, 0.6))
    key(edge, f_mark + 10, scale=(radius, radius, 0.6))
    key(edge, f_mark + 140, scale=(radius, radius, 0.6))
    key(edge, f_mark + 150, scale=(radius * 1.1, radius * 1.1, 0.2))
    ease(edge, "BACK", "EASE_OUT")
    hide_outside(edge, f_mark, f_mark + 150)
    warning = round(0.55 * TIME)
    strikes = [(Vector((math.cos(i / 6 * math.tau), math.sin(i / 6 * math.tau), 0)) * radius * 0.62, i * round(0.16 * TIME)) for i in range(6)]
    strikes.append((Vector((0, 0, 0)), 6 * round(0.16 * TIME) + 6))
    for k, (offset, delay) in enumerate(strikes):
        centre = base + offset
        f_warn = f_mark + delay
        f_land = f_warn + warning
        big = k == len(strikes) - 1
        size = 3.5 if not big else 5.0
        # warning: a ring on the floor that fills in until the star lands
        warn = inst(T["ring_gold"], f"{tag}_Warn{k}")
        warn.location = centre + Vector((0, 0, 0.06))
        key(warn, f_warn, scale=(size * 0.3, size * 0.3, 0.6))
        key(warn, f_land, scale=(size, size, 0.6))
        ease(warn, "QUAD", "EASE_IN")
        hide_outside(warn, f_warn, f_land)
        # a gold star falls from the sky with a long streak behind it
        star = empty(f"{tag}_Fall{k}")
        start = centre + Vector((-5, 6, 26))
        direction = (centre - start).normalized()
        star.rotation_euler = direction.to_track_quat("Y", "Z").to_euler()
        key(star, f_warn, loc=start, scale=0.6)
        key(star, f_land, loc=centre + Vector((0, 0, 0.4)), scale=1.0 if not big else 1.6)
        ease(star, "QUAD", "EASE_IN")
        hide_outside(star, f_warn, f_land)
        s = inst(T["gold_star"], f"{tag}_Star{k}")
        s.parent = star
        s.rotation_euler = (math.radians(90), 0, 0)
        hide_outside(s, f_warn, f_land)
        streak_m = mat_strip(f"{tag}_StreakMat{k}", GOLD, 2.8, fade_u=True)
        streak = link(bpy.data.objects.new(f"{tag}_Streak{k}", bpy.data.meshes.new(f"{tag}_StreakMesh{k}")))
        bm = spike_mesh(7.0, 0.9)
        bm.to_mesh(streak.data)
        bm.free()
        streak.data.materials.append(streak_m)
        streak.visible_shadow = False
        streak.parent = star
        hide_outside(streak, f_warn, f_land)
        # impact: starburst, shockwave ring, shards and a light flash
        scale = 1.0 if not big else 1.6
        burst(centre + Vector((0, 0, 0.5)), Vector((0, 1, 0)), f_land, 10, 6, "gold_spike", "gold_shard", cone=180, speed=(10, 20), scale=scale)
        ring_pulse(T["ring_gold"], f"{tag}_Shock{k}", centre + Vector((0, 0, 0.08)), f_land, 16, 0.5, size * 1.2)
        lt = light(f"{tag}_Flash{k}", (1.0, 0.85, 0.45), None, centre + Vector((0, 0, 1.5)))
        key_light(lt, ((f_land - 1, 0), (f_land, 3000 * scale), (f_land + 14, 0)))


# ======================================================================= 6. Phase Shift (Space)
def phase_shift(base, f0):
    tag = f"PS{f0}"
    duration = round(2.0 * TIME)
    # Vex's path while phased: she keeps moving (WASD), weaving across the station
    path = [Vector((-8, -3, 0)), Vector((-3, 2, 0)), Vector((2, -2, 0)), Vector((7, 2.5, 0))]
    points = [base + p for p in path]
    vex, vmat = capsule("Vex_Phase", points[0], VEX_BASE, VEX_RIM)
    alpha = vmat.node_tree.nodes["Principled BSDF"].inputs["Alpha"]
    f_end = f0 + duration
    for f, v in ((f0 - 1, 1.0), (f0 + 4, 0.0), (f_end - 2, 0.0), (f_end + 6, 1.0)):
        alpha.default_value = v
        alpha.keyframe_insert("default_value", frame=f)
    seg = duration / (len(points) - 1)
    key(vex, f0, loc=points[0] + Vector((0, 0, 0.75)))
    for i, p in enumerate(points[1:], start=1):
        key(vex, round(f0 + seg * i), loc=p + Vector((0, 0, 0.75)))
    ease(vex, "BEZIER", "AUTO", paths=["location"])
    # dissolve and reform bursts
    burst(points[0] + Vector((0, 0, 2)), X_AXIS, f0, 8, 6, "spike", "shard", cone=180, speed=(8, 14))
    ring_pulse(T["ring_violet"], tag + "_Out", points[0] + Vector((0, 0, 0.06)), f0, 14, 0.4, 3.0)
    burst(points[-1] + Vector((0, 0, 2)), X_AXIS, f_end, 8, 6, "spike", "shard", cone=180, speed=(8, 14))
    ring_pulse(T["ring_violet"], tag + "_In", points[-1] + Vector((0, 0, 0.06)), f_end, 14, 0.4, 3.0)
    # glints shed along the way, and a light travelling with her
    for fr in range(f0 + 2, f_end, 3):
        t = (fr - f0) / duration
        idx = min(int(t * (len(points) - 1)), len(points) - 2)
        local = t * (len(points) - 1) - idx
        at = points[idx].lerp(points[idx + 1], local) + Vector((random.uniform(-0.6, 0.6), random.uniform(-0.6, 0.6), random.uniform(0.8, 2.6)))
        flying_piece(T["mote"], f"{tag}_Glint{fr}", at, Vector((random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(1, 2.5))), fr,
                     random.randint(18, 30), random.uniform(0.6, 1.0))
    lt = light(tag + "_Light", (0.7, 0.5, 1.0), vex, (0, 0, 1.5))
    key_light(lt, ((f0 - 1, 0), (f0, 300), (f_end, 300), (f_end + 10, 0)))
    # the smoke body: a simulated smoke plume following her path
    bpy.ops.mesh.primitive_cube_add(size=1, location=base + Vector((0, 0, 3)))
    domain = bpy.context.active_object
    domain.name = "PhaseSmokeDomain"
    domain.scale = (22, 12, 6)
    mod = domain.modifiers.new("Fluid", "FLUID")
    mod.fluid_type = "DOMAIN"
    ds = mod.domain_settings
    ds.domain_type = "GAS"
    ds.resolution_max = 110
    ds.time_scale = 30 / TIME  # slow-motion timeline; keep smoke at real speed relative to it
    ds.use_dissolve_smoke = True
    ds.dissolve_speed = 45
    ds.vorticity = 0.35
    ds.alpha = 0.15
    ds.cache_type = "ALL"
    ds.cache_directory = os.path.join(OUT, "cache_phase")
    ds.cache_frame_start, ds.cache_frame_end = 1, LOOP
    sm = bpy.data.materials.new("PhaseSmoke")
    sm.use_nodes = True
    nt = sm.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    vol.inputs["Color"].default_value = (0.32, 0.2, 0.6, 1)
    vol.inputs["Absorption Color"].default_value = (0.2, 0.08, 0.45, 1)
    vol.inputs["Density"].default_value = 7.0
    attr = nt.nodes.new("ShaderNodeAttribute")
    attr.attribute_name = "density"
    glow = math_node(nt, "MULTIPLY", map_range(nt, attr.outputs["Fac"], 0.02, 0.4, 0.0, 1.0), 0.25)
    vol.inputs["Emission Color"].default_value = (0.62, 0.45, 1.0, 1)
    nt.links.new(glow, vol.inputs["Emission Strength"])
    nt.links.new(vol.outputs[0], out.inputs["Volume"])
    domain.data.materials.append(sm)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.9, location=points[0] + Vector((0, 0, 1.6)))
    flow = bpy.context.active_object
    flow.name = "PhaseSmokeFlow"
    flow.scale = (1, 1, 1.6)
    fmod = flow.modifiers.new("Fluid", "FLUID")
    fmod.fluid_type = "FLOW"
    fs = fmod.flow_settings
    fs.flow_type = "SMOKE"
    fs.flow_behavior = "INFLOW"
    fs.use_initial_velocity = True
    fs.velocity_factor = 0.4
    flow.hide_render = True
    key(flow, f0, loc=points[0] + Vector((0, 0, 1.6)))
    for i, p in enumerate(points[1:], start=1):
        key(flow, round(f0 + seg * i), loc=p + Vector((0, 0, 1.6)))
    ease(flow, "BEZIER", "AUTO", paths=["location"])
    for frame, density in ((f0 - 1, 0.0), (f0, 1.0), (f_end, 1.0), (f_end + 1, 0.0)):
        fs.density = density
        fs.keyframe_insert("density", frame=frame)
    for fc in all_fcurves(flow):
        if fc.data_path.endswith("density"):
            for kp in fc.keyframe_points:
                kp.interpolation = "CONSTANT"
    return domain


# ======================================================================= build all stations
starshard(STATIONS["Starshard"], 10)
starshard(STATIONS["Starshard"], 130)
piercing_bolt(STATIONS["Piercing Bolt"], 20)
prism_ward(STATIONS["Prism Ward"], 20)
arcane_snare(STATIONS["Arcane Snare"], 10)
astral_barrage(STATIONS["Astral Barrage"], 5)
domain = phase_shift(STATIONS["Phase Shift"], 40)

# bloom
ng = bpy.data.node_groups.new("Bloom", "CompositorNodeTree")
ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
rl = ng.nodes.new("CompositorNodeRLayers")
rl.scene = sc
glare = ng.nodes.new("CompositorNodeGlare")
for name, value in (("Type", "Bloom"), ("Threshold", 0.9), ("Size", 0.7), ("Strength", 0.75), ("Quality", "Medium")):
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

with bpy.context.temp_override(object=domain, active_object=domain, selected_objects=[domain], selected_editable_objects=[domain]):
    bpy.ops.fluid.bake_all()
print("BAKED")
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "vex_kit.blend"))
print("SAVED")

if STILLS:
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.resolution_percentage = 60
    for f in (24, 42, 70, 120):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, "stills", f"overview_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
