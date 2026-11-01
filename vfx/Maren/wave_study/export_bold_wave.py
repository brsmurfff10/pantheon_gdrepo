"""Exports the Bold Cartoon wave (bold_wave.py) and its pieces for the game: MarenWaveMeshes.glb (for
Studio's Import 3D into ReplicatedStorage.VfxMeshes) and Maren/MarenWaveMeshes.lua (each mesh's offset).

    blender -b --factory-startup -P export_bold_wave.py

Roblox has no shape keys (and EditableMesh is off in this experience), so the kit's topple is baked:
the wave is written at six stages of its fall (the basis, Fall1, Fall2, Fall3 and the halfway blends
between the first three, as Blender's linear shape-key blend draws them), and MarenFx swaps between
them over the 0.1 s it takes to come down.

A MeshPart has one colour, so mat_bold is cut into its colour regions exactly, along the lines where
its colour ramp changes (each triangle clipped against the ramp's field, interpolated linearly across
it as Blender does): BoldWave<k>B0..B3 are the back's four bands (deep, mid, light blue, the white cap
scalloped along its lower edge), BoldWave<k>F0..F3 the hollow face's (drawn a step darker), and
BoldWave<k>Shine the two wavy rows of shine dashes along the back (lifted a little off it).
BoldWave<k>Ink is the outline hull, as export_for_roblox.py makes them: pushed out along the normals,
its triangles reversed. The splash petal is cut by height into its three bands (mat_petal).

Axes and centring as export_vfx_meshes.py: each mesh is centred on its bounding box, whose centre in
Roblox axes (x right, y up, -z forward: Blender (x, z, -y)) is its O offset in the .lua; the .glb's
vertices are turned half round about the vertical, (-x, -y, z) in Blender, for the importer's half turn.
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import wave_kit as kit  # noqa: E402  (clears the scene)

ARENA = os.path.dirname(os.path.dirname(HERE))
MAREN = os.path.dirname(HERE)

# A finer cross-section than the study's 44 steps, for clean band edges and dashes (the shine lines
# are about one step wide at 44).
_centerline = kit.curl_centerline
kit.curl_centerline = lambda h, curl_deg, rise_lean=0.55, n=56: _centerline(h, curl_deg, rise_lean, n)
kit.current = bpy.context.scene.collection

CURL, THICK, TIP, LEAN = 150, 0.42, 0.12, 0.7  # bold_wave.py's
OUTLINE = 0.26  # twice the study's 0.13: at the game camera that one is about a pixel
ARC_STEPS = 72  # 8 per scallop lobe
STAGES = (("0", {}), ("1", {"Fall1": 0.5}), ("2", {"Fall1": 1.0}), ("3", {"Fall1": 0.5, "Fall2": 0.5}), ("4", {"Fall2": 1.0}), ("5", {"Fall3": 1.0}))
MAX_TRIS = 20000  # Import 3D's limit per mesh

dummy = kit.mat_flat("Dummy", (1, 1, 1))
out_meshes = []  # (name, verts (Blender axes), tris)


# ======================================================================= clipping
def clip(poly, values, threshold, above):
    """Sutherland-Hodgman against one side of value = threshold. A point is a weight dict over the
    source vertices; `values(point)` is the field there (linear in the weights)."""
    result = []
    n = len(poly)
    for i in range(n):
        p, q = poly[i], poly[(i + 1) % n]
        vp, vq = values(p) - threshold, values(q) - threshold
        inside_p = vp >= 0 if above else vp < 0
        inside_q = vq >= 0 if above else vq < 0
        if inside_p:
            result.append(p)
        if inside_p != inside_q:
            t = vp / (vp - vq)
            mixed = dict(p)
            for k in mixed:
                mixed[k] *= 1 - t
            for k, w in q.items():
                mixed[k] = mixed.get(k, 0.0) + w * t
            result.append(mixed)
    return result


def field(per_vertex):
    return lambda point: sum(per_vertex[k] * w for k, w in point.items())


class Piece:
    """Triangles over weighted source vertices, deduplicated, so they can be laid on any stage."""

    def __init__(self):
        self.keys, self.index, self.tris = [], {}, []

    def add(self, poly):
        if len(poly) < 3:
            return
        ids = []
        for p in poly:
            key = tuple(sorted((k, round(w, 5)) for k, w in p.items() if w > 1e-6))
            if key not in self.index:
                self.index[key] = len(self.keys)
                self.keys.append(key)
            ids.append(self.index[key])
        for i in range(1, len(ids) - 1):
            tri = (ids[0], ids[i], ids[i + 1])
            if len(set(tri)) == 3:
                self.tris.append(tri)

    def verts(self, positions, normals=None, push=0.0):
        out = []
        for key in self.keys:
            p = Vector()
            nrm = Vector()
            for k, w in key:
                p += positions[k] * w
                if normals:
                    nrm += normals[k] * w
            if push and nrm.length > 1e-6:
                p += nrm.normalized() * push
            out.append(p)
        return out


def triangles(me):
    me.calc_loop_triangles()
    return [tuple(t.vertices) for t in me.loop_triangles]


def stage_normals(positions, faces):
    """Smooth vertex normals of the mesh with these positions."""
    me = bpy.data.meshes.new("_normals")
    me.from_pydata([tuple(p) for p in positions], [], faces)
    me.update()
    normals = [v.normal.copy() for v in me.vertices]
    bpy.data.meshes.remove(me)
    return normals


def add(name, verts, tris):
    if not tris:
        raise RuntimeError(f"{name} is empty")
    if len(tris) > MAX_TRIS:
        raise RuntimeError(f"{name} has {len(tris)} triangles (over {MAX_TRIS})")
    out_meshes.append((name, verts, tris))


def add_with_ink(name, positions, tris, ink):
    add(name, positions, tris)
    if ink:
        normals = stage_normals(positions, tris)
        add(name + "Ink", [p + n * ink for p, n in zip(positions, normals)], [(a, c, b) for a, b, c in tris])


def from_bm(bm):
    me = bpy.data.meshes.new("_bm")
    bm.to_mesh(me)
    bm.free()
    positions = [v.co.copy() for v in me.vertices]
    tris = triangles(me)
    bpy.data.meshes.remove(me)
    return positions, tris


# ======================================================================= the wave
wave = kit.sweep("Wave", lambda h, s: kit.sheet_section(h, CURL, THICK, tip=TIP, rise_lean=LEAN), dummy, 0, steps=ARC_STEPS)
me = wave.data
base = [v.co.copy() for v in me.vertices]
tris = triangles(me)
n = len(base)
band = [me.attributes["band"].data[i].value for i in range(n)]
side = [me.attributes["side"].data[i].value for i in range(n)]
along = [me.attributes["arc"].data[i].value for i in range(n)]
print("wave", n, "verts", len(tris), "tris")

# mat_bold's fields at each vertex
capped = [band[i] + 0.14 * abs(math.sin(along[i] * math.pi * 9)) ** 0.5 for i in range(n)]
EDGES = (0.18, 0.33, 0.47)
ROWS = ((0.12, 23.0, 0.5), (0.25, 31.0, 2.0))  # (level, dash frequency, phase)
wavy = [[band[i] - level - 0.018 * math.sin(along[i] * 55.0 + phase) for i in range(n)] for level, _, phase in ROWS]
broken = [[math.sin(along[i] * frequency + phase) for i in range(n)] for _, frequency, phase in ROWS]

pieces = {f"{s}{k}": Piece() for s in "BF" for k in range(4)}
pieces["Shine"] = Piece()
f_capped = field(capped)
for tri in tris:
    poly = [{i: 1.0} for i in tri]
    surface = "F" if sum(side[i] for i in tri) / 3 > 0.5 else "B"
    rest = poly
    for k in range(4):
        if k < 3:
            part = clip(rest, f_capped, EDGES[k], False)
            rest = clip(rest, f_capped, EDGES[k], True)
        else:
            part = rest
        pieces[f"{surface}{k}"].add(part)
    if surface == "B":
        for r in range(len(ROWS)):
            dash = clip(poly, field(wavy[r]), -0.011, True)
            dash = clip(dash, field(wavy[r]), 0.011, False)
            dash = clip(dash, field(broken[r]), 0.15, True)
            pieces["Shine"].add(dash)

# the topple's shape keys, as kit.add_topple makes them
keys = {}
for key_name, degrees, _ in kit.TOPPLE:
    t = math.radians(degrees)
    co_list = []
    for co in base:
        flat = Vector((co.x, co.y, 0))
        r = flat.length
        out = flat / r if r > 1e-6 else Vector((0, 1, 0))
        d = r - kit.PIVOT
        nd = d + co.z * math.sin(t)
        nz = co.z * math.cos(t)
        nz = max(nz, 0.05 + 0.04 * max(-nz, 0) ** 0.5)
        co_list.append(out * (kit.PIVOT + nd) + Vector((0, 0, nz)))
    keys[key_name] = co_list

for stage, mix in STAGES:
    positions = []
    for i in range(n):
        p = base[i].copy()
        for key_name, value in mix.items():
            p += (keys[key_name][i] - base[i]) * value
        positions.append(p)
    normals = stage_normals(positions, tris)
    for pname, piece in pieces.items():
        if pname == "Shine":
            add(f"BoldWave{stage}Shine", piece.verts(positions, normals, 0.02), piece.tris)
        else:
            add(f"BoldWave{stage}{pname}", piece.verts(positions), piece.tris)
    add(f"BoldWave{stage}Ink", [p + nrm * OUTLINE for p, nrm in zip(positions, normals)], [(a, c, b) for a, b, c in tris])

# the bubbles dotted on its face (bold_wave.build_wave's, same seed)
import random  # noqa: E402

rnd = random.Random(4)
bm = bmesh.new()
for s, tip, heading, tangent, h, out in kit.lip_frames(CURL, 22, rise_lean=LEAN):
    z = rnd.uniform(0.15, 0.5) * h
    at = out * (kit.RADIUS + 0.3 + (0.2 - 0.3 * z / h) * h) + Vector((0, 0, z)) + tangent * rnd.uniform(-0.3, 0.3)
    for v in bmesh.ops.create_icosphere(bm, subdivisions=2, radius=rnd.uniform(0.07, 0.15))["verts"]:
        v.co += at
add_with_ink("BoldBubbles", *from_bm(bm), 0.025)


# ======================================================================= the pieces
# the wind-up's swirling ring of water and its mound (kit.wind_up), unit sized
bm = bmesh.new()
kit.lumpy_ring_bm(bm, 1.0, 0.22, 1)
add_with_ink("BoldRing", *from_bm(bm), 0.04)
bm = bmesh.new()
verts = bmesh.ops.create_uvsphere(bm, u_segments=24, v_segments=12, radius=1.0)["verts"]
bmesh.ops.delete(bm, geom=[v for v in verts if v.co.z < -0.05], context="VERTS")
add_with_ink("BoldMound", *from_bm(bm), 0.04)

# a round blob (foam flung off the lip, bubbles, round drops): radius 1, its ink in proportion
bm = bmesh.new()
bmesh.ops.create_icosphere(bm, subdivisions=2, radius=1.0)
add_with_ink("BoldBlob", *from_bm(bm), 0.18)

# low flat foam patches (wake, carpet) and puddles: puff_bm squashed, radius 1
for k, seed in enumerate((3.0, 7.0)):
    bm = bmesh.new()
    kit.puff_bm(bm, Vector(), 1.0, seed, squash=0.32)
    add_with_ink(f"BoldPatch{k}", *from_bm(bm), 0.04)

# a ripple ring racing out over the floor (crash_fx), radius 1
bm = bmesh.new()
kit.lumpy_ring_bm(bm, 1.0, 0.045, 0, segments=48, sides=6)
add_with_ink("BoldRipple", *from_bm(bm), 0)

# a splash petal: a fat drop standing on its root, 1 stud tall, in mat_petal's three height bands
bm = bmesh.new()
kit.drop_bm(bm, Vector((0, 0, 0.5)), Vector((0, 0, 1)), 1.0, 0.16)
positions, ptris = from_bm(bm)
zs = [p.z for p in positions]
lo, hi = min(zs), max(zs)
height = [(p.z - lo) / (hi - lo) for p in positions]
petal = [Piece() for _ in range(3)]
for tri in ptris:
    rest = [{i: 1.0} for i in tri]
    for k, edge in enumerate((0.45, 0.75, None)):
        if edge is None:
            petal[k].add(rest)
        else:
            petal[k].add(clip(rest, field(height), edge, False))
            rest = clip(rest, field(height), edge, True)
for k in range(3):
    add(f"BoldPetalB{k}", petal[k].verts(positions), petal[k].tris)
normals = stage_normals(positions, ptris)
add("BoldPetalInk", [p + nrm * 0.03 for p, nrm in zip(positions, normals)], [(a, c, b) for a, b, c in ptris])


# ======================================================================= write
def fmt(nums):
    return ",".join(("%g" % x) for x in nums)


bpy.ops.wm.read_factory_settings(use_empty=True)
lines = [
    "-- Offsets for Maren's Bold Cartoon wave (RMB Undertow) and its pieces, exported by",
    "-- ArenaVFX/Maren/wave_study/export_bold_wave.py; the meshes themselves are in ArenaVFX/MarenWaveMeshes.glb",
    "-- (Import 3D into ReplicatedStorage.VfxMeshes, as MarenFx_<Name>). O is where each mesh's bounding-box",
    "-- centre sits in the model (Roblox axes, -Z forward; the wave's model origin is the caster's feet).",
    "-- BoldWave<stage>: the wave at six stages of its topple (0 standing, 5 flat on the floor), each in",
    "-- B0..B3 (the back's bands, deep to the white cap), F0..F3 (the hollow face's), Shine and Ink.",
    "-- Lip: 29 samples along the wave as built (Blender kit axes: x right, y forward, z up): the lip's tip,",
    "-- the arc's outward and tangent directions, and the crest's height there (wave_kit.lip_frames).",
    "",
    "return {",
    "	Meshes = {",
]
total = 0
for name, verts, tris in out_meshes:
    lo = [min(v[i] for v in verts) for i in range(3)]
    hi = [max(v[i] for v in verts) for i in range(3)]
    c = Vector([(lo[i] + hi[i]) / 2 for i in range(3)])
    me = bpy.data.meshes.new("MarenFx_" + name)
    me.from_pydata([((v - c).x * -1, (v - c).y * -1, (v - c).z) for v in verts], [], tris)
    for p in me.polygons:
        p.use_smooth = True
    me.update()
    ob = bpy.data.objects.new("MarenFx_" + name, me)
    bpy.context.scene.collection.objects.link(ob)
    lines.append(f"\t\t{name} = {{ O = {{ {fmt(round(x, 3) for x in (c.x, c.z, -c.y))} }} }},")
    total += len(tris)
    print(name, len(verts), "verts", len(tris), "tris", "size", [round(hi[i] - lo[i], 2) for i in range(3)])
lines.append("	},")
lines.append("	Lip = {")
for s_, tip, heading, tangent, h, out in kit.lip_frames(CURL, 30, rise_lean=LEAN):
    lines.append(f"		{{ Tip = {{ {fmt(round(x, 3) for x in tip)} }}, Out = {{ {fmt(round(x, 4) for x in out.xy)} }}, Tangent = {{ {fmt(round(x, 4) for x in tangent.xy)} }}, H = {round(h, 3)} }},")
lines.append("	},")
lines.append("}")
with open(os.path.join(MAREN, "MarenWaveMeshes.lua"), "w") as f:
    f.write("\n".join(lines) + "\n")
glb = os.path.join(ARENA, "MarenWaveMeshes.glb")
bpy.ops.export_scene.gltf(filepath=glb, export_format="GLB", export_yup=True, export_materials="NONE", export_apply=True)
print("EXPORTED", glb, len(out_meshes), "meshes", total, "triangles")
