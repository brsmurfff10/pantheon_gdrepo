# REFERENCE COPY from myth_gamedev (read-only source). Not run by the Flora kit; paths repointed into flora_roblox.
"""Rock kit: ten toon rocks / boulders (RCK), chunky faceted stone in the foliage kits' cel language.

trees_toon's helper section (Mammon toon materials, make/ink) is exec'd with its names and prefix swapped.
Rocks are convex hulls of a few jittered points (big flat facets, flat shaded), grouped into clusters; the material
bands the sun light into 4 steps, adds moss on up-facing facets, strata stripes, lichen spots, or a fresh lighter colour
on cut faces. Low-poly from the start (one mesh + ink shell per rock). No display ground (the game has its own terrain).

  blender -b --factory-startup -P scripts/build.py          (saves rocks_toon.blend)
  blender -b rocks_toon.blend -P scripts/render_sheets.py -- <out_dir> [tile]

  01 BOULDER        single rounded granite boulder, lichen spots
  02 BOULDER PILE   boulders resting on each other
  03 MOSSY          big boulder with a moss cap
  04 SPLIT          boulder cracked in two, halves leaning apart
  05 MENHIR         leaning standing stone with stones at its foot
  06 CRAG           jagged slate outcrop of tall shards
  07 BASALT         hexagonal basalt columns
  08 SANDSTONE      layered red-orange strata stack
  09 ARCH           natural rock arch
  10 RUBBLE         scatter of small rocks and pebbles
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Euler, Vector

KIT1 = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\trees_toon_build.py"
NAMES6 = ["Boulder", "BoulderPile", "MossyBoulder", "SplitBoulder", "Menhir", "Rubble", "FlatBoulder", "TallBoulder",
          "TwinBoulders", "RiverRock", "AngularRock", "MossPile", "StoneCluster", "LeaningSlab", "SmallStones"]
TITLES6 = ["01 BOULDER", "02 BOULDER PILE", "03 MOSSY", "04 SPLIT", "05 MENHIR", "06 RUBBLE", "07 FLAT", "08 TALL",
           "09 TWIN", "10 RIVER ROCK", "11 ANGULAR", "12 MOSS PILE", "13 CLUSTER", "14 LEANING SLAB", "15 SMALL STONES"]
_k = open(KIT1, encoding="utf-8").read()
_k = _k[:_k.index("# ================================================================== the 20 trees")]
_a = _k.index("NAMES = [")
_b = _k.index("TITLES = [")
_k = _k[:_a] + f"NAMES = {NAMES6!r}\n" + _k[_b:]
_k = _k.replace("""'CUR = [COLL["Oak"]]'""", f"""'CUR = [COLL["{NAMES6[0]}"]]'""")
_k = _k.replace('"TRE_', '"RCK_').replace('f"TRE_', 'f"RCK_')
exec(compile(_k, KIT1, "exec"), globals())       # noqa: S102
HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\_scratch"
OUT_BLEND = os.path.join(HERE, "rocks_toon.blend")
SX, SY = 8.0, 9.0
ORIGINS = [Vector(((i % 5) * SX, -(i // 5) * SY, 0)) for i in range(15)]
GRID_CENTER = Vector((2 * SX, -9.5, 0))
STOPS = (0.0, 0.3, 0.55, 0.8)
TO_SUN = Vector((0.45, -0.35, 0.82)).normalized()

# ================================================================== palettes
STONE = {
    "granite": [(0.07, 0.07, 0.08), (0.2, 0.2, 0.22), (0.37, 0.37, 0.38), (0.6, 0.6, 0.58)],
    "warm": [(0.08, 0.065, 0.055), (0.24, 0.2, 0.17), (0.42, 0.37, 0.31), (0.66, 0.6, 0.5)],
    "cool": [(0.05, 0.06, 0.08), (0.16, 0.19, 0.23), (0.32, 0.36, 0.41), (0.55, 0.6, 0.64)],
    "slate": [(0.03, 0.035, 0.05), (0.1, 0.12, 0.16), (0.21, 0.24, 0.3), (0.4, 0.44, 0.5)],
    "basalt": [(0.04, 0.045, 0.06), (0.13, 0.14, 0.17), (0.26, 0.28, 0.32), (0.46, 0.48, 0.52)],
    "sand": [(0.22, 0.08, 0.04), (0.52, 0.24, 0.1), (0.78, 0.45, 0.22), (0.97, 0.72, 0.45)],
    "pale": [(0.2, 0.19, 0.17), (0.44, 0.42, 0.38), (0.66, 0.64, 0.58), (0.88, 0.86, 0.8)],
    "dark": [(0.04, 0.04, 0.045), (0.12, 0.12, 0.13), (0.24, 0.24, 0.25), (0.42, 0.42, 0.42)],
    "tan": [(0.12, 0.09, 0.06), (0.32, 0.25, 0.17), (0.54, 0.45, 0.32), (0.78, 0.7, 0.54)],
}
MOSS = [(0.03, 0.1, 0.03), (0.1, 0.27, 0.07), (0.26, 0.48, 0.12), (0.55, 0.74, 0.25)]
LICHEN = [(0.25, 0.22, 0.08), (0.5, 0.46, 0.16), (0.72, 0.68, 0.3), (0.9, 0.88, 0.55)]


def rock_mat(name, cols, jitter=0.16, nscale=1.6, moss=None, moss_amt=0.0, strata=0.0, spots=None):
    """Faceted stone: sun light banded into 4 steps + a little noise; optional moss on up-facing facets, strata stripes
    along object Z, lichen spots."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    M = _M(nt)
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(geo.outputs["Normal"], dot.inputs[0])
    dot.inputs[1].default_value = TO_SUN
    t = tn.cel_tone(nt, facing_weight=0.0, light_weight=0.3, bias=-0.1)       # cast shadows from the sun
    t = M("ADD", t, M("ADD", M("MULTIPLY", dot.outputs["Value"], 0.5), 0.3))  # facet tone: normal vs sun
    n = tn.noise(nt, co, nscale, detail=2.0)
    t = M("ADD", t, M("MULTIPLY", M("SUBTRACT", n, 0.5), jitter))
    if strata:
        sep = nt.nodes.new("ShaderNodeSeparateXYZ")
        nt.links.new(co, sep.inputs[0])
        band = M("FRACT", M("ADD", M("MULTIPLY", sep.outputs["Z"], strata), M("MULTIPLY", n, 0.2)))
        t = M("ADD", t, M("SUBTRACT", M("MULTIPLY", M("GREATER_THAN", band, 0.55), 0.2), 0.08))
        t = M("SUBTRACT", t, M("MULTIPLY", M("LESS_THAN", M("ABSOLUTE", M("SUBTRACT", band, 0.55)), 0.05), 0.35))
    color = ramp_n(nt, t, list(zip(STOPS, cols)))
    if spots:
        n3 = tn.noise(nt, co, 5.5, detail=1.0)
        color = tn.mix_rgb(nt, M("GREATER_THAN", n3, 0.68), color, ramp_n(nt, t, list(zip(STOPS, spots))))
    if moss:
        sep2 = nt.nodes.new("ShaderNodeSeparateXYZ")
        nt.links.new(geo.outputs["Normal"], sep2.inputs[0])
        n2 = tn.noise(nt, co, 3.2, detail=2.5)
        mask = M("GREATER_THAN", M("ADD", sep2.outputs["Z"], M("MULTIPLY", M("SUBTRACT", n2, 0.5), 1.6)), 1.0 - moss_amt)
        color = tn.mix_rgb(nt, mask, color, ramp_n(nt, M("SUBTRACT", t, 0.04), list(zip(STOPS, moss))))
    tn.finish(nt, color, 1.0)
    return mat


# ================================================================== geometry
def fib_dirs(n):
    g = math.pi * (3 - math.sqrt(5))
    out = []
    for i in range(n):
        z = 1 - 2 * (i + 0.5) / n
        r = math.sqrt(1 - z * z)
        out.append(V3(math.cos(g * i) * r, math.sin(g * i) * r, z))
    return out


def hull_bm(size, n=18, jag=0.18, floor=-0.35, top=None):
    """One faceted rock (local): convex hull of n jittered points on an ellipsoid. floor/top clip the shape flat
    (fractions of the half-height), so it sits on the ground / has a flat top."""
    tmp = bmesh.new()
    vs = []
    for d in fib_dirs(n):
        d = (d + V3(ru(-1, 1), ru(-1, 1), ru(-1, 1)) * 0.22).normalized()
        k = 1 + jag * ru(-1, 1)
        p = V3(d.x * size[0], d.y * size[1], d.z * size[2]) * k
        p.z = max(p.z, floor * size[2])
        if top is not None:
            p.z = min(p.z, top * size[2])
        vs.append(tmp.verts.new(p))
    bmesh.ops.remove_doubles(tmp, verts=vs, dist=0.004)
    bmesh.ops.convex_hull(tmp, input=tmp.verts[:])
    bmesh.ops.delete(tmp, geom=[v for v in tmp.verts if not v.link_faces], context="VERTS")
    bmesh.ops.dissolve_limit(tmp, angle_limit=math.radians(2), verts=tmp.verts[:], edges=tmp.edges[:])
    return tmp


def paste_bm(bm, tmp, c, M3, mat=None):
    vm = {v: bm.verts.new(c + M3 @ v.co) for v in tmp.verts}
    for f in tmp.faces:
        nf = bm.faces.new([vm[v] for v in f.verts])
        nf.material_index = f.material_index if mat is None else mat
    tmp.free()


def hull(bm, c, size, n=18, jag=0.18, rot=(0.0, 0.0, 0.0), floor=-0.35, top=None):
    paste_bm(bm, hull_bm(size, n, jag, floor, top), c, Euler(rot).to_matrix(), 0)


def prism(bm, c, r, h, tilt=(0.0, 0.0), sides=6, tw=0.0, bevel=0.06):
    """Basalt column: hex prism with a slanted, slightly bevelled top."""
    def ring(z, rr):
        return [V3(math.cos(tw + k / sides * TAU) * rr, math.sin(tw + k / sides * TAU) * rr, z) for k in range(sides)]

    def top(p):
        return c + p + V3(0, 0, p.x * tilt[0] + p.y * tilt[1])

    b = [bm.verts.new(c + p) for p in ring(-0.15, r)]
    m = [bm.verts.new(top(p)) for p in ring(h - bevel, r)]
    t = [bm.verts.new(top(p)) for p in ring(h, r - bevel)]
    for k in range(sides):
        k2 = (k + 1) % sides
        bm.faces.new((b[k], b[k2], m[k2], m[k]))
        bm.faces.new((m[k], m[k2], t[k2], t[k]))
    bm.faces.new(t)


def split_hull(bm, c, size, gap, lean, n=22, yaw=0.0):
    """A boulder cut by a vertical plane: two halves pushed apart and leaned out; cut faces get material 1."""
    src = hull_bm(size, n, 0.16)
    for side in (1, -1):
        tmp = src.copy()
        geom = tmp.verts[:] + tmp.edges[:] + tmp.faces[:]
        res = bmesh.ops.bisect_plane(tmp, geom=geom, plane_co=V3(ru(-0.05, 0.05), 0, 0), plane_no=V3(-side, 0.15, 0),
                                     clear_outer=True)
        cut = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
        fill = bmesh.ops.holes_fill(tmp, edges=cut, sides=0)
        for f in fill["faces"]:
            f.material_index = 1
        M3 = Euler((0, 0, yaw)).to_matrix() @ Euler((0, lean * side, 0)).to_matrix()
        paste_bm(bm, tmp, c + Euler((0, 0, yaw)).to_matrix() @ V3(gap * side, 0, 0), M3)
    src.free()


# ================================================================== the ten
def build(nm):
    bm = bmesh.new()
    ink = 0.03
    if nm == "Boulder":
        mats = [rock_mat("RCK_BoulderMat", STONE["granite"], spots=LICHEN)]
        hull(bm, V3(0, 0, 0.45), (1.15, 0.95, 0.85), 34, 0.12, (0, 0, ru(0, TAU)))
    elif nm == "BoulderPile":
        mats = [rock_mat("RCK_PileMat", STONE["warm"])]
        hull(bm, V3(-0.55, 0.2, 0.5), (1.0, 0.85, 0.75), 20, 0.16, (0.1, 0, 0.4))
        hull(bm, V3(0.75, -0.1, 0.35), (0.75, 0.7, 0.55), 18, 0.18, (0, 0.15, 1.3))
        hull(bm, V3(0.15, 0.05, 1.05), (0.6, 0.5, 0.48), 16, 0.18, (0.25, -0.2, 2.2), floor=-0.9)
        hull(bm, V3(0.1, -0.85, 0.2), (0.35, 0.3, 0.28), 12, 0.2, (0, 0, 0.6))
        hull(bm, V3(-1.4, -0.5, 0.12), (0.22, 0.2, 0.18), 10, 0.2)
    elif nm == "MossyBoulder":
        mats = [rock_mat("RCK_MossyMat", STONE["cool"], moss=MOSS, moss_amt=0.3)]
        hull(bm, V3(0, 0, 0.5), (1.5, 1.2, 0.85), 36, 0.12, (0, 0, ru(0, TAU)))
        hull(bm, V3(1.35, -0.55, 0.18), (0.35, 0.3, 0.26), 12, 0.2, (0, 0, 1.0))
    elif nm == "SplitBoulder":
        mats = [rock_mat("RCK_SplitMat", STONE["granite"]), rock_mat("RCK_SplitCut", STONE["pale"], jitter=0.1)]
        split_hull(bm, V3(0, 0, 0.55), (1.2, 1.0, 1.0), 0.14, 0.12, 22, 0.5)
        hull(bm, V3(0.1, -0.95, 0.1), (0.2, 0.17, 0.15), 10, 0.2)
        hull(bm, V3(-0.35, -1.05, 0.08), (0.14, 0.12, 0.1), 9, 0.2)
    elif nm == "Menhir":
        mats = [rock_mat("RCK_MenhirMat", STONE["warm"], spots=LICHEN)]
        hull(bm, V3(0, 0, 1.2), (0.6, 0.42, 1.75), 16, 0.1, (0.1, -0.08, 0.3), floor=-0.75, top=0.9)
        for a, s in ((0.6, 0.32), (2.4, 0.24), (4.1, 0.28), (5.2, 0.18)):
            hull(bm, V3(math.cos(a) * 1.0, math.sin(a) * 0.9, s * 0.3), (s * 1.2, s, s * 0.8), 10, 0.2, (0, 0, a))
    elif nm == "FlatBoulder":
        mats = [rock_mat("RCK_FlatMat", STONE["granite"], spots=LICHEN)]
        hull(bm, V3(0, 0, 0.25), (1.5, 1.15, 0.45), 26, 0.12, (0, 0, ru(0, TAU)), floor=-0.5, top=0.85)
        hull(bm, V3(-1.35, -0.6, 0.1), (0.24, 0.2, 0.16), 10, 0.2)
    elif nm == "TallBoulder":
        mats = [rock_mat("RCK_TallMat", STONE["warm"], spots=LICHEN)]
        hull(bm, V3(0, 0, 0.85), (0.8, 0.7, 1.2), 26, 0.12, (0.08, -0.05, ru(0, TAU)), floor=-0.7)
        hull(bm, V3(0.75, -0.45, 0.15), (0.3, 0.26, 0.22), 11, 0.2)
    elif nm == "TwinBoulders":
        mats = [rock_mat("RCK_TwinMat", STONE["cool"])]
        hull(bm, V3(-0.6, 0.1, 0.55), (0.95, 0.85, 0.8), 26, 0.13, (0, 0.08, 0.3))
        hull(bm, V3(0.75, -0.15, 0.4), (0.75, 0.68, 0.6), 22, 0.14, (0, -0.1, 1.7))
        hull(bm, V3(0.05, -0.85, 0.12), (0.2, 0.18, 0.15), 10, 0.2)
    elif nm == "RiverRock":
        mats = [rock_mat("RCK_RiverMat", STONE["pale"], jitter=0.1)]
        hull(bm, V3(0, 0, 0.35), (1.1, 0.85, 0.6), 60, 0.04, (0, 0, ru(0, TAU)), floor=-0.6)
        hull(bm, V3(1.05, -0.5, 0.15), (0.38, 0.3, 0.24), 30, 0.05, (0, 0, 0.8), floor=-0.6)
        hull(bm, V3(-1.0, -0.55, 0.1), (0.26, 0.22, 0.17), 24, 0.05, (0, 0, 2.0), floor=-0.6)
    elif nm == "AngularRock":
        mats = [rock_mat("RCK_AngularMat", STONE["dark"], jitter=0.1)]
        hull(bm, V3(0, 0, 0.5), (1.2, 0.8, 0.8), 15, 0.26, (0.12, 0.06, ru(0, TAU)), floor=-0.45, top=0.75)
        hull(bm, V3(0.95, -0.5, 0.18), (0.3, 0.26, 0.26), 8, 0.25, (0, 0, 0.5))
    elif nm == "MossPile":
        mats = [rock_mat("RCK_MossPileMat", STONE["granite"], moss=MOSS, moss_amt=0.35)]
        hull(bm, V3(-0.45, 0.25, 0.5), (0.95, 0.8, 0.7), 24, 0.14, (0.08, 0, 0.7))
        hull(bm, V3(0.7, 0.05, 0.38), (0.7, 0.62, 0.55), 20, 0.16, (0, 0.1, 1.9))
        hull(bm, V3(0.0, -0.6, 0.25), (0.5, 0.42, 0.38), 16, 0.18, (0, 0, 0.2))
    elif nm == "StoneCluster":
        mats = [rock_mat("RCK_ClusterMat", STONE["tan"], spots=LICHEN)]
        for a, r, s in ((0.3, 0.0, 0.55), (1.4, 0.95, 0.42), (2.7, 0.9, 0.36), (3.9, 1.0, 0.45), (5.1, 0.95, 0.3),
                        (0.7, 1.55, 0.2), (3.2, 1.6, 0.18)):
            hull(bm, V3(math.cos(a) * r, math.sin(a) * r * 0.85, s * 0.4), (s * 1.2, s, s * 0.8), 16, 0.16, (0, 0, ru(0, TAU)))
    elif nm == "LeaningSlab":
        mats = [rock_mat("RCK_SlabMat", STONE["warm"], spots=LICHEN)]
        hull(bm, V3(0.45, 0.0, 0.3), (0.45, 0.4, 0.35), 14, 0.16)
        hull(bm, V3(-0.2, 0.0, 0.5), (1.3, 0.85, 0.25), 18, 0.1, (0, -0.42, 0.2), floor=-0.9, top=0.9)
    elif nm == "SmallStones":
        mats = [rock_mat("RCK_SmallMat", STONE["granite"], spots=LICHEN)]
        hull(bm, V3(0, 0, 0.2), (0.5, 0.42, 0.36), 18, 0.15, (0, 0, ru(0, TAU)))
        hull(bm, V3(0.65, -0.35, 0.12), (0.32, 0.28, 0.24), 14, 0.16, (0, 0, ru(0, TAU)))
        hull(bm, V3(-0.5, -0.45, 0.1), (0.26, 0.22, 0.2), 12, 0.18, (0, 0, ru(0, TAU)))
    else:  # Rubble
        mats = [rock_mat("RCK_RubbleMat", STONE["granite"], spots=LICHEN)]
        ink = 0.02
        for _ in range(3):
            a, r = ru(0, TAU), ru(0.2, 1.0)
            s = ru(0.35, 0.5)
            hull(bm, V3(math.cos(a) * r, math.sin(a) * r, s * 0.35), (s * 1.2, s, s * 0.75), 14, 0.2, (0, 0, ru(0, TAU)))
        for _ in range(26):
            a, r = ru(0, TAU), ru(0.3, 2.1)
            s = ru(0.07, 0.24)
            hull(bm, V3(math.cos(a) * r, math.sin(a) * r * 0.85, s * 0.3), (s * 1.3, s, s * 0.7), 9, 0.25,
                 (0, 0, ru(0, TAU)), floor=-0.5)
    me = bpy.data.meshes.new(PRE[0] + "Rock")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(PRE[0] + "Rock", me)
    CUR[0].objects.link(ob)
    for m in mats:
        me.materials.append(m)
    if ink:
        tn.add_ink(ob, M_INK, ink)
    ob.parent = ROOT[0]
    return ob


TRIS = {}
for i, nm in enumerate(NAMES6):
    random.seed(700 + i)
    o = ORIGINS[i]
    CUR[0] = COLL[nm]
    PRE[0] = f"RCK_{nm}_"
    root = bpy.data.objects.new(f"RCK_{nm}_Root", None)
    root.empty_display_size = 0.5
    COLL[nm].objects.link(root)
    root.location = o
    ROOT[0] = root
    ob = build(nm)
    TRIS[nm] = sum(len(p.vertices) - 2 for p in ob.data.polygons)
    cu = bpy.data.curves.new(f"RCK_{nm}_Label", "FONT")
    cu.body = TITLES6[i]
    cu.size = 0.6
    cu.align_x = "CENTER"
    cu.extrude = 0.02
    lb = bpy.data.objects.new(f"RCK_{nm}_Label", cu)
    COLL[nm].objects.link(lb)
    lb.data.materials.append(M_LABEL_T)
    lb.location = o + V3(0, -3.6, 0.05)
    lb.rotation_euler = cam_rot

# ================================================================== stage
CUR[0] = COLL["Stage"]
cam_data = bpy.data.cameras.new("RCK_Cam")
cam = bpy.data.objects.new("RCK_Cam", cam_data)
COLL["Stage"].objects.link(cam)
cam_data.type = "ORTHO"
cam_data.ortho_scale = 48.0
cam_data.clip_end = 400
cam.location = GRID_CENTER + toward_cam * 120
cam.rotation_euler = cam_rot
scene.camera = cam
ld = bpy.data.lights.new("RCK_Sun", "SUN")
ld.energy = 2.6
ld.angle = 0.0
sun = bpy.data.objects.new("RCK_Sun", ld)
sun.rotation_euler = Vector((-0.45, 0.35, -0.82)).to_track_quat("-Z", "Y").to_euler()
COLL["Stage"].objects.link(sun)
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=80)
me = bpy.data.meshes.new("RCK_Ground")
bm.to_mesh(me)
bm.free()
ground = bpy.data.objects.new("RCK_Ground", me)
COLL["Stage"].objects.link(ground)
ground.location = GRID_CENTER
ground.data.materials.append(tn.flat_material("RCK_GroundMat", (0.1, 0.1, 0.11)))
world = scene.world or bpy.data.worlds.new("World")
scene.world = world
world.use_nodes = True
bg = next((n for n in world.node_tree.nodes if n.type == "BACKGROUND"), None)
if bg:
    bg.inputs["Color"].default_value = (0.03, 0.03, 0.035, 1)
scene.render.engine = "BLENDER_EEVEE"
scene.view_settings.view_transform = "Standard"
scene.view_settings.look = "None"
scene.render.resolution_x, scene.render.resolution_y = 1920, 1080
scene.render.fps = FPS
scene.frame_start, scene.frame_end = 1, 1
scene.frame_set(1)
os.makedirs(HERE, exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
print("TRIS", TRIS, flush=True)
print("RESULT rocks:", sum(len(c.objects) for c in COLL.values()), "objects")
