"""Liora's effect meshes, laid out for review and exported for Roblox.

    blender -b --factory-startup -P liora_kit.py -- [stills]
Builds liora_kit.blend and LioraMeshes.lua (Roblox axes: Blender (x, y, z) -> Roblox (x, z, -y),
so the templates' +Y forward becomes Roblox's -Z LookVector). Every mesh is centred on its bounding
box (Roblox MeshParts are), and the centre it was moved from is exported as O, so pieces modelled
together (the flask's glass, liquid and cork) can be put back together in game.
With "stills", also renders preview.png.

  Venom Dart (LMB)       Orb, OrbShell (lumpy toxic bubble), Droplet (flung drips)
  Mending Flask (RMB)    FlaskGlass, FlaskLiquid, FlaskCork, GlassShard
  Sanctuary (Space)      Bubble (smooth shell), BubbleCells (honeycomb panels over it)
  Petrify (E)            Arrow (stone shaft, broadhead and fletching), Rubble (chunks)
  Tumble (R)             Puff (a dust cloud)
  shared                 Ring (flat torus for ground rings)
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
random.seed(7)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "LioraKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.02, 0.022, 0.03, 1)
sc.world = world


# ======================================================================= mesh helpers
def icosphere(bm, subdivisions, radius):
    return bmesh.ops.create_icosphere(bm, subdivisions=subdivisions, radius=radius)["verts"]


def lathe(bm, profile, segments, cap_bottom=True, cap_top=True):
    """Revolves (radius, z) points about Z. A radius of 0 at either end closes it to a point."""
    rings = []
    for r, z in profile:
        ring = [bm.verts.new((math.cos(a) * r, math.sin(a) * r, z)) for a in (i / segments * math.tau for i in range(segments))]
        rings.append(ring)
    for lower, upper in zip(rings, rings[1:]):
        for i in range(segments):
            j = (i + 1) % segments
            bm.faces.new((lower[i], lower[j], upper[j], upper[i]))
    if cap_bottom:
        bm.faces.new(list(reversed(rings[0])))
    if cap_top:
        bm.faces.new(rings[-1])
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)


def lumpy(verts, amount, frequency, seed, squash=1.0):
    offset = Vector((seed * 3.1, seed * 1.7, seed * 2.3))
    for v in verts:
        n = v.co.normalized()
        v.co += n * amount * noise.noise(v.co * frequency + offset)
        v.co.z *= squash


def finish(name, bm, smooth=False):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    return ob


# ======================================================================= Venom Dart
def orb():
    bm = bmesh.new()
    icosphere(bm, 2, 0.34)
    core = finish("T_Orb", bm, smooth=True)
    bm = bmesh.new()
    lumpy(icosphere(bm, 3, 0.58), 0.1, 3.2, 1)
    shell = finish("T_OrbShell", bm, smooth=True)
    # a drip: round head at +Y, tapering to a point behind (it flies head first)
    bm = bmesh.new()
    profile = [(0.0, -0.32)] + [(math.sin(t) * 0.11 * (0.35 + 0.65 * t / math.pi) ** 0.6, -0.32 + 0.42 * (1 - math.cos(t)) / 2) for t in (i / 10 * math.pi for i in range(1, 10))] + [(0.0, 0.1)]
    lathe(bm, profile, 10, cap_bottom=False, cap_top=False)
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(-math.pi / 2, 3, "X"))  # head to +Y
    drop = finish("T_Droplet", bm, smooth=True)
    return core, shell, drop


# ======================================================================= Mending Flask
def flask():
    # round-bottomed bulb (r 0.42), shoulder into a narrow neck and a flared lip
    bulb = [(math.sin(t) * 0.42, 0.42 - math.cos(t) * 0.42) for t in (i / 12 * math.pi * 0.86 for i in range(13))]
    neck = [(0.13, 0.86), (0.12, 1.04), (0.16, 1.08), (0.16, 1.12), (0.12, 1.13)]
    bm = bmesh.new()
    lathe(bm, [(0.0, 0.0)] + bulb[1:] + neck, 20, cap_bottom=False)
    glass = finish("T_FlaskGlass", bm, smooth=True)
    # liquid: the bulb filled to 70% with a flat surface
    level = 0.56
    pts = [(math.sin(t) * 0.385, 0.42 - math.cos(t) * 0.385) for t in (i / 12 * math.pi for i in range(13))]
    liquid = [(0.0, 0.035)] + [(r, z + 0.035) for r, z in pts[1:] if z + 0.035 < level]
    top_r = math.sqrt(max(0.385**2 - (level - 0.035 - 0.42) ** 2, 0))
    liquid.append((top_r, level))
    bm = bmesh.new()
    lathe(bm, liquid, 20, cap_bottom=False)
    liq = finish("T_FlaskLiquid", bm, smooth=True)
    bm = bmesh.new()
    lathe(bm, [(0.1, 1.02), (0.115, 1.2), (0.1, 1.24)], 12)
    cork = finish("T_FlaskCork", bm)
    # a curved, thin glass shard
    bm = bmesh.new()
    a, b, c = bm.verts.new((-0.12, 0, -0.1)), bm.verts.new((0.14, 0, -0.06)), bm.verts.new((0.0, 0, 0.2))
    a2, b2, c2 = (bm.verts.new(v.co + Vector((0, 0.025, 0))) for v in (a, b, c))
    for f in ((a, b, c), (c2, b2, a2), (a, a2, b2, b), (b, b2, c2, c), (c, c2, a2, a)):
        bm.faces.new(f)
    shard = finish("T_GlassShard", bm)
    return glass, liq, cork, shard


# ======================================================================= Sanctuary
def bubble():
    bm = bmesh.new()
    icosphere(bm, 3, 1.0)
    shell = finish("T_Bubble", bm, smooth=True)
    # honeycomb: the dual of an icosphere (one hexagon per vertex, 12 pentagons), each cell inset
    src = bmesh.new()
    icosphere(src, 2, 1.0)
    src.verts.ensure_lookup_table()
    bm = bmesh.new()
    for v in src.verts:
        centres = [f.calc_center_median().normalized() * 1.02 for f in v.link_faces]
        n = v.co.normalized()
        ref = (centres[0] - n * centres[0].dot(n)).normalized()
        side = n.cross(ref)
        centres.sort(key=lambda p: math.atan2(p.dot(side), p.dot(ref)))
        mid = v.co.normalized() * 1.02
        outer = [bm.verts.new(mid + (p - mid) * 0.86) for p in centres]
        inner = [bm.verts.new(mid + (p - mid) * 0.62) for p in centres]
        k = len(outer)
        for i in range(k):  # a frame around each cell; the cell itself stays open
            j = (i + 1) % k
            bm.faces.new((outer[i], outer[j], inner[j], inner[i]))
    src.free()
    cells = finish("T_BubbleCells", bm)
    return shell, cells


# ======================================================================= Petrify
def arrow():
    bm = bmesh.new()
    # shaft: hexagonal, from the nock to the head
    lathe(bm, [(0.055, -1.35), (0.06, -1.2), (0.06, 0.95), (0.075, 1.0)], 6)
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(-math.pi / 2, 3, "X"))  # along +Y
    # broadhead: a flat faceted diamond, wide and thick enough to read from the top-down camera
    tip, base, back = Vector((0, 1.75, 0)), 1.0, 1.05
    ring = [Vector((0.3, 1.28, 0)), Vector((0, 1.2, 0.11)), Vector((-0.3, 1.28, 0)), Vector((0, 1.2, -0.11))]
    t = bm.verts.new(tip)
    r = [bm.verts.new(p) for p in ring]
    b = bm.verts.new((0, back, 0))
    for i in range(4):
        j = (i + 1) % 4
        bm.faces.new((t, r[i], r[j]))
        bm.faces.new((b, r[j], r[i]))
    # three fletching vanes, 120 degrees apart
    for k in range(3):
        a = k / 3 * math.tau + math.pi / 2
        d = Vector((math.cos(a), 0, math.sin(a)))
        w = Vector((math.cos(a + math.pi / 2), 0, math.sin(a + math.pi / 2))) * 0.012
        pts = [Vector((0, -1.3, 0)) + d * 0.05, Vector((0, -1.32, 0)) + d * 0.26, Vector((0, -0.9, 0)) + d * 0.2, Vector((0, -0.7, 0)) + d * 0.05]
        front = [bm.verts.new(p + w) for p in pts]
        backs = [bm.verts.new(p - w) for p in pts]
        bm.faces.new(front)
        bm.faces.new(list(reversed(backs)))
        for i in range(4):
            j = (i + 1) % 4
            bm.faces.new((front[i], backs[i], backs[j], front[j]))
    bmesh.ops.triangulate(bm, faces=bm.faces)
    arr = finish("T_Arrow", bm)
    bm = bmesh.new()
    verts = icosphere(bm, 1, 0.22)
    for v in verts:
        v.co = Vector((v.co.x * (0.8 + random.random() * 0.5), v.co.y * (0.8 + random.random() * 0.5), v.co.z * (0.6 + random.random() * 0.4)))
    rubble = finish("T_Rubble", bm)
    return arr, rubble


# ======================================================================= Tumble
def puff():
    bm = bmesh.new()
    lumpy(icosphere(bm, 2, 0.5), 0.16, 2.6, 4, squash=0.62)
    return finish("T_Puff", bm, smooth=True)


def ring():
    bm = bmesh.new()
    major, minor, seg, sides = 1.0, 0.06, 48, 6
    grid = []
    for i in range(seg):
        a = i / seg * math.tau
        centre = Vector((math.cos(a) * major, math.sin(a) * major, 0))
        out = Vector((math.cos(a), math.sin(a), 0))
        grid.append([bm.verts.new(centre + out * math.cos(b) * minor + Vector((0, 0, math.sin(b) * minor * 0.5))) for b in (j / sides * math.tau for j in range(sides))])
    for i in range(seg):
        for j in range(sides):
            bm.faces.new((grid[i][j], grid[(i + 1) % seg][j], grid[(i + 1) % seg][(j + 1) % sides], grid[i][(j + 1) % sides]))
    return finish("T_Ring", bm, smooth=True)


# ======================================================================= materials and layout
def material(name, color, emission=0.0, alpha=1.0, metallic=0.0, roughness=0.5, transmission=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*color, 1)
    p.inputs["Roughness"].default_value = roughness
    p.inputs["Metallic"].default_value = metallic
    p.inputs["Alpha"].default_value = alpha
    if transmission:
        p.inputs["Transmission Weight"].default_value = transmission
    if emission:
        p.inputs["Emission Color"].default_value = (*color, 1)
        p.inputs["Emission Strength"].default_value = emission
    if alpha < 1:
        m.surface_render_method = "BLENDED"
    return m


def assign(ob, mat):
    """Per-object material, so copies sharing a mesh can differ."""
    if not ob.data.materials:
        ob.data.materials.append(mat)
    ob.material_slots[0].link = "OBJECT"
    ob.material_slots[0].material = mat


def place(ob, mat, location, rotation=(0, 0, 0), scale=1.0):
    assign(ob, mat)
    ob.location = location
    ob.rotation_euler = rotation
    ob.scale = (scale, scale, scale)
    return ob


TOXIC = (0.45, 0.95, 0.12)
TOXIC_DARK = (0.12, 0.45, 0.04)
HEAL = (0.35, 1.0, 0.55)
YELLOW = (1.0, 0.82, 0.25)
STONE = (0.42, 0.42, 0.45)
DUST = (0.62, 0.55, 0.45)

core, shell, drop = orb()
glass, liq, cork, gshard = flask()
bub, cells = bubble()
arr, rubble = arrow()
pf = puff()
rg = ring()
TEMPLATES = {
    "Orb": core, "OrbShell": shell, "Droplet": drop,
    "FlaskGlass": glass, "FlaskLiquid": liq, "FlaskCork": cork, "GlassShard": gshard,
    "Bubble": bub, "BubbleCells": cells,
    "Arrow": arr, "Rubble": rubble,
    "Puff": pf, "Ring": rg,
}

# ======================================================================= preview animation
# Each station loops over LOOP frames (shown at 30 fps, so 3s; flights play at half speed).
LOOP = 90
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP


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


def visible(ob, first, last):
    """Shown only from frame first to last."""
    for f, hidden in ((1, first > 1), (first, False), (last + 1, True)):
        if f > LOOP:
            continue
        ob.hide_viewport = ob.hide_render = hidden
        ob.keyframe_insert("hide_viewport", frame=f)
        ob.keyframe_insert("hide_render", frame=f)


def copy(template, name, mat):
    ob = bpy.data.objects.new(name, template.data)
    sc.collection.objects.link(ob)
    assign(ob, mat)
    return ob


def holder(name):
    ob = bpy.data.objects.new(name, None)
    sc.collection.objects.link(ob)
    return ob


def label(text, location):
    cu = bpy.data.curves.new(text, "FONT")
    cu.body = text
    cu.align_x = "CENTER"
    cu.size = 0.55
    ob = bpy.data.objects.new("Label_" + text, cu)
    ob.location = location
    ob.rotation_euler = (math.radians(52), 0, 0)
    ob.data.materials.append(material("M_Label", (0.9, 0.9, 0.95), emission=1.5))
    sc.collection.objects.link(ob)


def fling_set(template, name, mat, origin, f0, life, count, speed, lift, size, spin=True):
    """count copies thrown from origin at f0, falling and shrinking out over life frames."""
    for i in range(count):
        a = i / count * math.tau + random.random() * 0.5
        v = Vector((math.cos(a), math.sin(a), 0)) * speed * (0.6 + random.random() * 0.6)
        ob = copy(template, f"{name}{i}", mat)
        end = Vector(origin) + v + Vector((0, 0, lift * random.random() - 0.3))
        mid = Vector(origin) + v * 0.6 + Vector((0, 0, lift))
        key(ob, f0, loc=origin, rot=(0, 0, a), scale=size)
        key(ob, f0 + life // 2, loc=mid, scale=size)
        key(ob, f0 + life, loc=end, rot=((random.random() * 8) if spin else 0, (random.random() * 8) if spin else 0, a), scale=0.0)
        visible(ob, f0, f0 + life)


def ring_pulse(name, mat, centre, f0, life, r0, r1):
    ob = copy(rg, name, mat)
    key(ob, f0, loc=centre, scale=r0)
    key(ob, f0 + life, scale=(r1, r1, r1 * 0.4))
    visible(ob, f0, f0 + life)


Y0, Y1 = -4.5, 4.5  # flights run away from the camera

# --- Venom Dart: the orb flies, wobbling and dripping, then splats
orb_mat = material("M_Orb", (0.8, 1.0, 0.4), emission=6)
shell_mat = material("M_OrbShell", TOXIC, emission=2.5, alpha=0.45)
drip_mat = material("M_Drip", TOXIC, emission=3)
rig = holder("OrbFlight")
core.parent = shell.parent = rig
place(core, orb_mat, (0, 0, 0), scale=1.6)
place(shell, shell_mat, (0, 0, 0), scale=1.6)
key(rig, 1, loc=(-9, Y0, 1.2))
key(rig, 45, loc=(-9, Y1, 1.2))
key(shell, 1, rot=(0, 0, 0))
key(shell, 45, rot=(6, 9, 4))
for f in range(1, 46, 4):
    key(shell, f, scale=1.6 * (1 + 0.1 * math.sin(f * 1.3)))
visible(core, 1, 45)
visible(shell, 1, 45)
for i in range(5):
    d = copy(drop, f"Drip{i}", drip_mat)
    d.parent = rig
    d.location = (random.uniform(-0.3, 0.3), -0.9 - i * 0.5, -0.15 * i)
    d.scale = (1.6 - i * 0.2,) * 3
    visible(d, 1, 45)
fling_set(drop, "Splat", drip_mat, (-9, Y1, 1.2), 46, 18, 10, 2.6, 1.0, 1.6, spin=False)
ring_pulse("SplatRing", material("M_ToxicRing", TOXIC, emission=4), (-9, Y1, 0.06), 46, 14, 0.3, 2.0)
label("LMB Venom Dart", (-9, -6.5, 0.1))

# --- Mending Flask: thrown in an arc, tumbling, and shatters on the floor
glass_mat = material("M_Glass", (0.85, 1.0, 0.92), alpha=0.3, roughness=0.05)
liquid_mat = material("M_Liquid", HEAL, emission=3)
pivot = holder("FlaskFlight")
for ob, m in ((glass, glass_mat), (liq, liquid_mat), (cork, material("M_Cork", (0.45, 0.3, 0.16), roughness=0.9))):
    ob.parent = pivot
    place(ob, m, (0, 0, -0.56 * 1.6), scale=1.6)
    visible(ob, 1, 40)
for f in range(1, 41, 3):
    t = (f - 1) / 39
    key(pivot, f, loc=(-4.5, Y0 + (Y1 - Y0) * t, 1.0 + 4.0 * 4 * t * (1 - t)), rot=(-t * math.tau * 2.5, 0, 0))
landing = (-4.5, Y1, 0.4)
fling_set(gshard, "Shard", glass_mat, landing, 41, 20, 8, 2.8, 1.2, 2.5)
fling_set(drop, "Heal", liquid_mat, landing, 41, 16, 12, 2.4, 1.4, 1.8, spin=False)
ring_pulse("HealRing", material("M_HealRing", HEAL, emission=4), (-4.5, Y1, 0.06), 41, 16, 0.4, 4.0)
label("RMB Mending Flask", (-4.5, -6.5, 0.1))

# --- Sanctuary: the bubble breathes while its honeycomb turns
place(bub, material("M_Bubble", YELLOW, emission=1.2, alpha=0.18), (1.5, 0, 2.2), scale=2.2)
place(cells, material("M_Cells", YELLOW, emission=4, alpha=0.8), (1.5, 0, 2.2), scale=2.2)
place(rg, material("M_Ring", YELLOW, emission=3), (1.5, 0, 0.05), scale=2.0)
for f, s_ in ((1, 2.2), (45, 2.3), (LOOP, 2.2)):
    key(bub, f, scale=s_)
    key(cells, f, scale=s_)
key(cells, 1, rot=(0.3, 0, 0))
key(cells, LOOP, rot=(0.3, 0, math.tau / 3))
key(rg, 1, rot=(0, 0, 0))
key(rg, LOOP, rot=(0, 0, -math.tau / 2))
label("SPACE Sanctuary", (1.5, -6.5, 0.1))

# --- Petrify: the stone arrow flies, spinning on its shaft, and breaks into rubble
stone_mat = material("M_Stone", STONE, roughness=0.85)
place(arr, stone_mat, (6.5, Y0, 1.0), scale=1.6)
key(arr, 1, loc=(6.5, Y0 - 1, 1.0), rot=(0, 0, 0))
key(arr, 30, loc=(6.5, Y1, 1.0), rot=(0, math.tau * 1.5, 0))
visible(arr, 1, 30)
fling_set(rubble, "Rubble", stone_mat, (6.5, Y1 + 0.5, 1.0), 31, 22, 7, 2.6, 1.3, 1.6)
dust_mat = material("M_Dust", DUST, alpha=0.55, roughness=1)
fling_set(pf, "StoneDust", material("M_StoneDust", (0.6, 0.6, 0.6), alpha=0.4, roughness=1), (6.5, Y1 + 0.5, 0.8), 31, 24, 3, 0.8, 0.8, 1.6, spin=False)
label("E Petrify", (6.5, -6.5, 0.1))

# --- Tumble: dust puffs pop up around the feet as the roll starts
for i in range(6):
    a = i / 6 * math.tau
    out = Vector((math.cos(a), math.sin(a), 0))
    p = copy(pf, f"Puff{i}", dust_mat)
    start_ = Vector((12, 0, 0.3)) + out * 0.6
    key(p, 1, loc=start_, rot=(0, 0, a), scale=0.4)
    key(p, 24, loc=start_ + out * 1.4 + Vector((0, -1.0, 0.5)), rot=(0, 0, a + 0.6), scale=1.5 + 0.3 * (i % 2))
    key(p, 34, scale=0.0)
    visible(p, 1, 34)
pf.hide_viewport = pf.hide_render = True
label("R Tumble", (12, -6.5, 0.1))

# the unused originals stay as hidden references
for ob in (drop, gshard, rubble):
    ob.hide_viewport = ob.hide_render = True

floor = bpy.data.objects.new("Floor", bpy.data.meshes.new("Floor"))
fb = bmesh.new()
bmesh.ops.create_grid(fb, x_segments=1, y_segments=1, size=30)
fb.to_mesh(floor.data)
fb.free()
floor.data.materials.append(material("M_Floor", (0.16, 0.15, 0.14), roughness=0.9))
sc.collection.objects.link(floor)

sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
sun.data.energy = 3.5
sun.rotation_euler = (math.radians(40), 0, math.radians(30))
sc.collection.objects.link(sun)
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
cam.location = (1.5, -19, 15)
cam.rotation_euler = (math.radians(52), 0, 0)
cam.data.lens = 27
sc.collection.objects.link(cam)
sc.camera = cam
if hasattr(sc.eevee, "use_bloom"):
    sc.eevee.use_bloom = True

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "liora_kit.blend"))


# ======================================================================= export
def fmt(nums):
    return ",".join(("%g" % n) for n in nums)


lines = [
    "-- Mesh data for Liora's effects, exported from ArenaVFX/Liora/liora_kit.blend by liora_kit.py",
    "-- (Roblox axes; -Z is forward). V vertices and T triangles are centred on the mesh's bounding box;",
    "-- O is where that centre sits in the model (pieces modelled together share a frame). Built into",
    "-- MeshParts by MeshLibrary for LioraFx.",
    "",
    "return {",
]
for name, ob in TEMPLATES.items():
    me = ob.data
    me.calc_loop_triangles()
    lo = Vector((min(v.co[i] for v in me.vertices) for i in range(3)))
    hi = Vector((max(v.co[i] for v in me.vertices) for i in range(3)))
    c = (lo + hi) / 2
    verts = [round(x, 3) for v in me.vertices for x in (v.co.x - c.x, v.co.z - c.z, -(v.co.y - c.y))]
    tris = [i + 1 for t in me.loop_triangles for i in t.vertices]
    offset = [round(x, 4) for x in (c.x, c.z, -c.y)]
    lines += [f"\t{name} = {{", f"\t\tV = {{ {fmt(verts)} }},", f"\t\tT = {{ {fmt(tris)} }},", f"\t\tO = {{ {fmt(offset)} }},", "\t},"]
    print(name, len(verts) // 3, "verts", len(tris) // 3, "tris", "size", tuple(round(x, 2) for x in (hi - lo)))
lines.append("}")
with open(os.path.join(OUT, "LioraMeshes.lua"), "w") as f:
    f.write("\n".join(lines) + "\n")

if STILLS:
    sc.render.filepath = os.path.join(OUT, "preview.png")
    bpy.ops.render.render(write_still=True)
print("EXPORTED")
