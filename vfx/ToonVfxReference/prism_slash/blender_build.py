"""Prism Slash (stylized / toon): one big, fast anime crescent slash in hot-to-cool colour, high contrast.

  PS_Slash   authored on 30 frames @30 fps, then compressed by SPEED (0.65 -> 20 f, ~2-frame sweep);
             the frame numbers below are the authored ones
    1..4    wind-up: a hairline pre-cut traces the arc, coloured needles gather toward it, 4-point glints
    4..7    the main crescent sweeps 215 deg: the head burns white > gold > hot pink, the tail cools to
            cyan > violet; it sits on an ink shadow arc (the high contrast). A cyan outer echo and a
            gold inner echo lag a frame; two thin colour ribbons (pink, cyan) chase it.
    5..18   particle trails: glowing motes thrown off the rim along the swing, each dragging a tapered
            tail that shrinks as it slows; speed lines, torn shards, star glints twinkling on the arc
    5..16   the space cut: a chord line flashes, splits in two (pink / cyan) with ink between
    6..24   impact: needle burst + colour impact arcs at the end; the end bites the ground: a hot pink
            gouge cooling to ink, side cracks, ground streaks, a fountain of spark trails
    ..30    everything erodes out

Run: blender -b -P vfx/prism_slash_toon/scripts/build.py  (opens/saves prism_slash_toon.blend, a copy of the
nova base scene for its stage). Idempotent. Structure follows vfx/anime_slash_toon (the blue combo).
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

HERE = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\vfx\prism_slash_toon"
BLEND = os.path.join(HERE, "prism_slash_toon.blend")
BASE = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\vfx\nova_toon\nova_toon.blend"
if os.path.normcase(bpy.data.filepath) != os.path.normcase(BLEND):
    if os.path.exists(BLEND):
        bpy.ops.wm.open_mainfile(filepath=BLEND)
    else:
        bpy.ops.wm.open_mainfile(filepath=BASE)
        os.makedirs(HERE, exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=BLEND)
# the toon helpers (materials, meshes, timing) from the Nova Blessings build
_nb = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\vfx\nova_blessings_toon\scripts\build.py"
G = {"__name__": "__main__", "HELPERS_ONLY": True, "NO_OPEN": True}
exec(compile(open(_nb, encoding="utf-8").read(), _nb, "exec"), G)
tn = G["tn"]
mesh_obj, ico, hidden_until, ease, dissolve_alpha = (G[k] for k in ("mesh_obj", "ico", "hidden_until", "ease", "dissolve_alpha"))
TAU = math.tau
random.seed(31)
scene = bpy.context.scene

# ------------------------------------------------------------------ palette (linear)
WHITE = (1.0, 1.0, 1.0)
GOLD = (1.0, 0.72, 0.08)
PINK = (1.0, 0.06, 0.38)
VIOLET = (0.28, 0.02, 0.62)
CYAN = (0.05, 0.85, 1.0)
TEAL = (0.0, 0.32, 0.6)
INK = (0.015, 0.0, 0.035)

# ------------------------------------------------------------------ the slash plane
PIVOT = Vector((0.0, 0.0, 2.0))
TILT = Euler((math.radians(40), math.radians(-20), 0.0))      # faces the game camera, rolled diagonal
A0, A1 = math.radians(140), math.radians(-75)                  # sweep: upper-left, over the top, lower-right
R_IN, R_OUT = 2.2, 4.1
CUP = 0.35                                                     # outer edge leans back (a shallow cone)
HEAD0, HEAD1 = 3, 6                                            # main head sweeps u 0 -> 1
WORLD = Matrix.Translation(PIVOT) @ TILT.to_matrix().to_4x4()
F_END = 30

for c in [c for c in bpy.data.collections if c.name.startswith(("PS_", "NOVA_Nova"))]:
    if c.name.startswith("NOVA_Nova"):
        c.hide_render = c.hide_viewport = True
        continue
    for ob in list(c.all_objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    bpy.data.collections.remove(c)
for ob in [o for o in bpy.data.objects if o.name.startswith("PS_")]:
    bpy.data.objects.remove(ob, do_unlink=True)
for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.actions, bpy.data.cameras):
    for d in [d for d in coll if d.name.startswith("PS_") and d.users == 0]:
        coll.remove(d)
for o in bpy.data.objects:
    if o.name.startswith("NOVA_") and o.name != "NOVA_Ground" and o.type == "MESH":
        o.hide_render = o.hide_viewport = True


def ang(u):
    return A0 + (A1 - A0) * u


def arc_pt(u, r, z=0.0):
    a = ang(u)
    return Vector((math.cos(a) * r, math.sin(a) * r, z))


def tangent(u):
    a = ang(u)
    k = 1.0 if A1 < A0 else -1.0
    return Vector((math.sin(a) * k, -math.cos(a) * k, 0.0))


def radial(u):
    a = ang(u)
    return Vector((math.cos(a), math.sin(a), 0.0))


def head_frame(u):
    """Frame the main head passes u (expo ease out, like the head keys)."""
    t = 1 - (1 - u) ** 2.2
    return HEAD0 + (HEAD1 - HEAD0) * t


def to_world(p):
    return WORLD @ p


# ------------------------------------------------------------------ materials
def faded(nt, alpha, strength):
    """Object prop "fade" (0 visible .. 1 gone) dims the alpha smoothly and eases the glow down with it."""
    keep = tn.math_node(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade"))
    a = tn.math_node(nt, "MULTIPLY", alpha, keep)
    g = tn.math_node(nt, "MULTIPLY", strength, tn.math_node(nt, "ADD", 0.4, tn.math_node(nt, "MULTIPLY", keep, 0.6)))
    return a, g


def energy(name, color, strength=3.0, scale=4.0):
    """Flat glowing colour: erodes (noise) and fades (opacity)."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    tc = nt.nodes.new("ShaderNodeTexCoord")
    a, g = faded(nt, dissolve_alpha(nt, tc.outputs["Object"], scale), strength)
    tn.finish(nt, tn.const_color(nt, color), a, g)
    return mat


def _ramp(nt, fac, cols, stops):
    r = nt.nodes.new("ShaderNodeValToRGB")
    r.color_ramp.interpolation = "CONSTANT"
    els = r.color_ramp.elements
    els[0].position, els[0].color = stops[0], (*cols[0], 1)
    els[1].position, els[1].color = stops[1], (*cols[1], 1)
    for s, col in zip(stops[2:], cols[2:]):
        els.new(s).color = (*col, 1)
    nt.links.new(fac, r.inputs["Fac"])
    return r.outputs["Color"]


def slash_mat(name, hot, cool=None, strength=3.0, streak=26.0, seed=0.0, thin=0.6, ragged=0.45, shift=0.8):
    """The crescent shader. UV u along the arc (0 start .. 1 end), v across (0 inner .. 1 outer).
    Object props head/tail (u) window it: full width at the head, thinning toward the tail.
    hot/cool = 5 bands from the outer edge in; the band set slides from cool (tail) to hot (head)."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    M = lambda op, a, b=None: tn.math_node(nt, op, a, b)  # noqa: E731
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(tc.outputs["UV"], sep.inputs[0])
    u, v = sep.outputs["X"], sep.outputs["Y"]
    head, tail = tn.object_attr(nt, "head"), tn.object_attr(nt, "tail")
    span = M("MAXIMUM", M("SUBTRACT", head, tail), 0.001)
    L = M("DIVIDE", M("SUBTRACT", u, tail), span)
    L.node.use_clamp = True
    inside = M("MULTIPLY", M("LESS_THAN", u, head), M("GREATER_THAN", u, tail))
    cap = M("DIVIDE", M("SUBTRACT", head, u), 0.05)
    cap.node.use_clamp = True
    w = M("MULTIPLY", M("POWER", L, thin), M("POWER", cap, 0.45))
    w = M("MULTIPLY", w, M("POWER", M("MAXIMUM", M("SINE", M("MULTIPLY", u, math.pi)), 0.0), 0.55))
    comb = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(M("MULTIPLY", u, 3.0), comb.inputs[0])
    nt.links.new(M("MULTIPLY", v, streak), comb.inputs[1])
    comb.inputs[2].default_value = seed
    n = tn.noise(nt, comb.outputs[0], 1.0, detail=3.0)
    n2 = tn.noise(nt, comb.outputs[0], 3.5, detail=1.0)
    d = M("SUBTRACT", 1.0, v)
    edge = M("MULTIPLY", w, M("ADD", 0.82, M("MULTIPLY", M("SUBTRACT", n, 0.5), ragged * 2)))
    alpha = M("MULTIPLY", inside, M("LESS_THAN", d, edge))
    tone = M("ADD", M("DIVIDE", d, M("MAXIMUM", edge, 0.001)), M("MULTIPLY", M("SUBTRACT", n2, 0.5), 0.3))
    stops = (0.0, 0.09, 0.26, 0.55, 0.86)
    color = _ramp(nt, tone, hot, stops)
    if cool:
        # hard step (with a noisy seam) from the cool tail to the hot head
        seam = M("GREATER_THAN", M("ADD", L, M("MULTIPLY", M("SUBTRACT", n, 0.5), 0.25)), 1.0 - shift)
        color = tn.mix_rgb(nt, seam, _ramp(nt, tone, cool, stops), color)
    # only the white edge blooms hard; colour bands stay near 1x so they keep their saturation
    glow = M("ADD", M("ADD", 1.0, M("MULTIPLY", M("LESS_THAN", tone, 0.09), strength)),
             M("MULTIPLY", M("LESS_THAN", tone, 0.55), 0.35))
    flash = tn.object_attr(nt, "flash")                         # 0..1: impact-frame white-out
    color = tn.mix_rgb(nt, M("MULTIPLY", flash, M("LESS_THAN", tone, 0.7)), color, WHITE)
    glow = M("ADD", glow, M("MULTIPLY", flash, 4.0))
    alpha, glow = faded(nt, alpha, glow)
    tn.finish(nt, color, alpha, glow)
    mat.use_backface_culling = False
    return mat


M_MAIN = slash_mat("PS_Main", [WHITE, GOLD, PINK, VIOLET, INK], [WHITE, CYAN, TEAL, VIOLET, INK], strength=2.6, shift=0.55)
M_OUTER = slash_mat("PS_Outer", [CYAN, CYAN, TEAL, VIOLET, INK], strength=1.8, streak=34, seed=3.0, thin=0.9)
M_INNER = slash_mat("PS_Inner", [WHITE, GOLD, GOLD, PINK, PINK], strength=2.2, streak=18, seed=7.0, thin=0.8, ragged=0.7)
M_SHADOW = slash_mat("PS_Shadow", [VIOLET, INK, INK, INK, INK], strength=0.6, streak=12, seed=11.0, thin=0.7, ragged=0.3)
M_HAIR = slash_mat("PS_Hair", [WHITE, WHITE, GOLD, GOLD, GOLD], strength=3.0, streak=6, seed=5.0, thin=0.2, ragged=0.1)
M_RIB_P = slash_mat("PS_RibPink", [WHITE, PINK, PINK, PINK, VIOLET], strength=2.4, streak=8, seed=13.0, thin=0.4, ragged=0.15)
M_RIB_C = slash_mat("PS_RibCyan", [WHITE, CYAN, CYAN, CYAN, TEAL], strength=2.4, streak=8, seed=17.0, thin=0.4, ragged=0.15)
M_WHITE = energy("PS_White", WHITE, 4.5)
M_GOLD = energy("PS_Gold", GOLD, 3.4)
M_PINK = energy("PS_Pink", PINK, 3.2)
M_CYAN = energy("PS_Cyan", CYAN, 3.2)
M_VIOLET = energy("PS_Violet", VIOLET, 2.6)
M_INKE = energy("PS_InkFlat", INK, 1.0)
M_GOUGE = energy("PS_Gouge", INK, 1.0)
HOT = [M_WHITE, M_GOLD, M_PINK]                                # head-side colours
COOL = [M_CYAN, M_VIOLET, M_WHITE]                             # tail-side colours
ALL = [M_WHITE, M_GOLD, M_GOLD, M_PINK, M_PINK, M_CYAN, M_CYAN, M_VIOLET]


def mix_for(u):
    """Colour picks for a piece born at u along the arc: cool early, hot late."""
    return random.choice(COOL if random.random() > u else HOT)


# ------------------------------------------------------------------ geometry
def band(r0, r1, z1=0.0, n=160, rows=3):
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new()
    grid = []
    for i in range(n + 1):
        uu = i / n
        grid.append([bm.verts.new(arc_pt(uu, r0 + (r1 - r0) * j / rows, z1 * (j / rows) ** 2)) for j in range(rows + 1)])
    for i in range(n):
        for j in range(rows):
            f = bm.faces.new((grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]))
            for lp, (a, b) in zip(f.loops, ((i / n, j / rows), ((i + 1) / n, j / rows),
                                             ((i + 1) / n, (j + 1) / rows), (i / n, (j + 1) / rows))):
                lp[uvl].uv = (a, b)
    return bm


def needle(L, w, back=0.25):
    """Flat lens/needle along +X (0 .. L), widest at back*L."""
    bm = bmesh.new()
    vs = [bm.verts.new(p) for p in ((0, 0, 0), (L * back, w, 0), (L, 0, 0), (L * back, -w, 0))]
    bm.faces.new(vs)
    return bm


def star(r, w):
    """4-point anime glint: two crossed needles, centred."""
    bm = bmesh.new()
    for a in (0.0, math.pi / 2):
        c, s = math.cos(a), math.sin(a)
        pts = [(-r, 0), (0, w), (r, 0), (0, -w)]
        bm.faces.new([bm.verts.new((x * c - y * s, x * s + y * c, 0.002 * (a > 0))) for x, y in pts])
    return bm


def shard(L, w):
    bm = bmesh.new()
    k = random.uniform(-0.3, 0.3)
    vs = [bm.verts.new(p) for p in ((0, -w * 0.5, 0), (L * 0.45, w * (0.6 + k), 0), (L, k * w, 0), (L * 0.3, -w, 0))]
    bm.faces.new(vs)
    return bm


def ribbon(pts, widths, normal=Vector((0, 0, 1))):
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new()
    n = len(pts)
    L, R = [], []
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]).normalized()
        s = d.cross(normal).normalized()
        L.append(bm.verts.new(p + s * widths[i]))
        R.append(bm.verts.new(p - s * widths[i]))
    for i in range(n - 1):
        f = bm.faces.new((L[i], L[i + 1], R[i + 1], R[i]))
        for lp, (a, b) in zip(f.loops, ((i / (n - 1), 1), ((i + 1) / (n - 1), 1), ((i + 1) / (n - 1), 0), (i / (n - 1), 0))):
            lp[uvl].uv = (a, b)
    return bm


def arc_seg(r, w, span, n=24):
    pts = [Vector((math.cos(a) * r, math.sin(a) * r, 0)) for a in [-span / 2 + span * i / n for i in range(n + 1)]]
    return ribbon(pts, [w * math.sin(math.pi * i / n) ** 0.6 + 0.004 for i in range(n + 1)])


def empty(name, coll, parent=None, loc=(0, 0, 0), rot=(0, 0, 0)):
    e = bpy.data.objects.new(name, None)
    coll.objects.link(e)
    e.parent = parent
    e.location = loc
    e.rotation_euler = rot
    return e


def obj(name, bm, mat, parent, coll, loc=(0, 0, 0), rot=(0, 0, 0)):
    ob = mesh_obj(name, bm, coll, mat, smooth=False)
    ob.parent = parent
    ob.location = loc
    ob.rotation_euler = rot
    return ob


def window(ob, keys):
    """keys: [(frame, head, tail, interp, easing)] on the head/tail props."""
    for f, h, t, interp, easing in keys:
        tn.key(ob, f, head=h, tail=t)
    for f, h, t, interp, easing in keys:
        tn.set_interp(ob, f, interp, easing)


def life(ob, f0, f1, fade_from=None):
    hidden_until(ob, f0)
    tn.key(ob, fade_from if fade_from else f0 + (f1 - f0) * 0.5, erode=0.0)
    tn.key(ob, f1, erode=1.02)


# ================================================================== build
coll = bpy.data.collections.new("PS_Slash")
scene.collection.children.link(coll)
root = empty("PS_Root", coll)
plane = empty("PS_Plane", coll, root, loc=PIVOT, rot=TILT)

# ---------------------------------------------------------------- crescents
main = obj("PS_MainArc", band(R_IN, R_OUT, CUP), M_MAIN, plane, coll)
window(main, [(1, 0, 0, "CONSTANT", None), (HEAD0, 0.0, 0.0, "EXPO", "EASE_OUT"), (HEAD1, 1.0, 0.0, "LINEAR", None),
              (HEAD1 + 1, 1.0, 0.04, "EXPO", "EASE_IN"), (HEAD1 + 6, 1.0, 1.0, "CONSTANT", None)])
outer = obj("PS_OuterArc", band(R_OUT + 0.15, R_OUT + 0.75, CUP * 1.6), M_OUTER, plane, coll)
window(outer, [(1, 0, 0, "CONSTANT", None), (HEAD0 + 1, 0.0, 0.0, "EXPO", "EASE_OUT"), (HEAD1 + 1, 1.0, 0.0, "LINEAR", None),
               (HEAD1 + 2, 1.0, 0.1, "EXPO", "EASE_IN"), (HEAD1 + 7, 1.0, 1.0, "CONSTANT", None)])
inner = obj("PS_InnerArc", band(R_IN - 0.55, R_IN - 0.1, CUP * 0.3), M_INNER, plane, coll, loc=(0, 0, 0.04))
window(inner, [(1, 0, 0, "CONSTANT", None), (HEAD0, 0.0, 0.0, "EXPO", "EASE_OUT"), (HEAD1 - 0.5, 1.0, 0.0, "LINEAR", None),
               (HEAD1, 1.0, 0.15, "EXPO", "EASE_IN"), (HEAD1 + 4, 1.0, 1.0, "CONSTANT", None)])
# the high-contrast backing: a wider ink crescent with a violet lip, just behind the colour
shadow = obj("PS_ShadowArc", band(R_IN - 0.2, R_OUT + 0.45, CUP), M_SHADOW, plane, coll, loc=(0, 0, -0.08))
window(shadow, [(1, 0, 0, "CONSTANT", None), (HEAD0 + 0.4, 0.0, 0.0, "EXPO", "EASE_OUT"), (HEAD1 + 0.6, 0.98, 0.0, "LINEAR", None),
                (HEAD1 + 1.5, 0.98, 0.06, "EXPO", "EASE_IN"), (HEAD1 + 5.5, 0.98, 0.98, "CONSTANT", None)])
hair = obj("PS_Hairline", band(R_OUT - 0.06, R_OUT + 0.02, CUP * 0.9), M_HAIR, plane, coll, loc=(0, 0, 0.02))
window(hair, [(1, 0, 0, "LINEAR", None), (HEAD0, 1.0, 0.0, "LINEAR", None), (HEAD1, 1.0, 1.0, "CONSTANT", None)])
# colour ribbon trails: thin pink + cyan bands that chase the head and linger longer than the crescent
for k, (m, r0, r1, z, lag, hold) in enumerate(((M_RIB_P, R_OUT + 0.85, R_OUT + 1.0, CUP * 2.0, 0.8, 9),
                                              (M_RIB_C, R_OUT + 1.15, R_OUT + 1.26, CUP * 2.3, 1.4, 11),
                                              (M_RIB_P, R_IN - 0.9, R_IN - 0.78, CUP * 0.2, 1.1, 8))):
    rb = obj(f"PS_Ribbon{k}", band(r0, r1, z), m, plane, coll, loc=(0, 0, 0.03))
    window(rb, [(1, 0, 0, "CONSTANT", None), (HEAD0 + lag, 0.0, 0.0, "EXPO", "EASE_OUT"), (HEAD1 + lag, 1.0, 0.0, "LINEAR", None),
                (HEAD1 + lag + 1, 1.0, 0.05, "QUAD", "EASE_IN"), (HEAD1 + hold, 1.0, 1.0, "CONSTANT", None)])
for ob, d0 in ((main, 0), (outer, 0), (inner, 0)):                # impact frame: the crescents white out
    tn.key(ob, HEAD1 - 1 + d0, flash=0.0)
    tn.key(ob, HEAD1 + d0, flash=1.0)
    tn.key(ob, HEAD1 + 2 + d0, flash=0.0)
    for fc in tn.fcurves(ob):
        if fc.data_path == '["flash"]':
            for kp in fc.keyframe_points:
                if kp.co.x < HEAD1 + d0 + 0.5:
                    kp.interpolation = "CONSTANT"

# ---------------------------------------------------------------- wind-up: coloured needles gather onto the arc
for i in range(24):
    u = random.uniform(0.05, 0.95)
    p = arc_pt(u, random.uniform(R_IN, R_OUT), 0.1)
    out = radial(u) * random.uniform(1.2, 2.6) + tangent(u) * random.uniform(-0.6, 0.6)
    d = -out.normalized()
    nd = obj(f"PS_Gather{i}", needle(random.uniform(0.5, 1.1), 0.03), random.choice(ALL), plane, coll,
             rot=(0, 0, math.atan2(d.y, d.x)))
    tn.key(nd, 1, loc=p + out, scale=(0.3, 1, 1))
    tn.key(nd, 3, loc=p, scale=(1.3, 0.6, 1))
    ease(nd, [1], "QUAD", "EASE_IN")
    life(nd, 1, 4, 3)

# ---------------------------------------------------------------- speed lines along the tangent
for i in range(50):
    u = random.uniform(0.0, 1.0)
    r = random.choice([random.uniform(R_IN - 0.6, R_OUT + 0.9), random.uniform(R_OUT - 0.4, R_OUT + 0.4)])
    f0 = int(head_frame(u)) + random.choice([0, 0, 1])
    t = tangent(u)
    p = arc_pt(u, r, 0.05 + CUP * 0.5)
    L = random.uniform(0.8, 2.2) * (1.4 if r > R_OUT else 1.0)
    sl = obj(f"PS_Speed{i}", needle(L, random.uniform(0.012, 0.035), back=0.15), mix_for(u), plane, coll,
             rot=(0, 0, math.atan2(t.y, t.x)))
    lf = random.randint(3, 6)
    tn.key(sl, f0, loc=p - t * L * 0.6, scale=(0.4, 1, 1))
    tn.key(sl, f0 + 1, loc=p, scale=(1.0, 1, 1))
    tn.key(sl, f0 + lf, loc=p + t * random.uniform(1.0, 2.2), scale=(0.15, 0.4, 1))
    ease(sl, [f0, f0 + 1], "EXPO", "EASE_OUT")
    life(sl, f0, f0 + lf, f0 + 1)

# ---------------------------------------------------------------- particle trails: glowing motes dragging tapered tails
for i in range(46):
    u = random.uniform(0.04, 0.98)
    f0 = int(head_frame(u)) + random.randint(0, 2)
    p = arc_pt(u, random.uniform(R_OUT - 0.5, R_OUT + 0.3), CUP)
    vel = tangent(u) * random.uniform(1.6, 3.6) + radial(u) * random.uniform(0.3, 1.8) + Vector((0, 0, random.uniform(0.0, 0.8)))
    m = mix_for(u)
    rz = math.atan2(vel.y, vel.x)
    pitch = -math.atan2(vel.z, vel.xy.length)
    lf = random.randint(7, 12)
    holder = empty(f"PS_Mote{i}", coll, plane, loc=p, rot=(0, pitch, rz))
    size = random.uniform(0.05, 0.11)
    core = obj(f"PS_MoteCore{i}", ico(size, 1), M_WHITE if random.random() < 0.35 else m, holder, coll)
    tail = obj(f"PS_MoteTail{i}", needle(1.0, size * 0.9, back=0.92), m, holder, coll, rot=(0, 0, math.pi))
    tail.location.x = 1.0                                          # needle tip pointing back, base at the mote
    # holder flies out with heavy drag; tail long while fast, shrinking as it slows
    tn.key(holder, f0, loc=p)
    tn.key(holder, f0 + lf, loc=p + vel + Vector((0, 0, -0.35)))
    ease(holder, [f0], "EXPO", "EASE_OUT")
    tlen = random.uniform(0.9, 1.8)
    tn.key(tail, f0, scale=(0.2, 1, 1))
    tn.key(tail, f0 + 1, scale=(tlen, 1, 1))
    tn.key(tail, f0 + lf, scale=(0.05, 0.4, 1))
    ease(tail, [f0], "EXPO", "EASE_OUT")
    ease(tail, [f0 + 1], "QUAD", "EASE_OUT")
    tn.key(core, f0, scale=1.6)
    tn.key(core, f0 + lf, scale=0.3)
    life(core, f0, f0 + lf, f0 + lf * 0.6)
    life(tail, f0, f0 + lf, f0 + lf * 0.45)

# ---------------------------------------------------------------- edge shards tearing off the rim
for i in range(56):
    u = random.uniform(0.02, 0.98)
    f0 = int(head_frame(u)) + random.randint(0, 1)
    p = arc_pt(u, random.uniform(R_OUT - 0.2, R_OUT + 0.25), CUP)
    vel = radial(u) * random.uniform(0.6, 2.6) + tangent(u) * random.uniform(0.8, 2.8) + Vector((0, 0, random.uniform(-0.4, 0.6)))
    ink_piece = i % 5 == 0
    m = M_INKE if ink_piece else mix_for(u)
    s = random.uniform(0.12, 0.42) * (1.3 if ink_piece else 1.0)
    rz = math.atan2(vel.y, vel.x)
    sh = obj(f"PS_Shard{i}", shard(s, s * random.uniform(0.18, 0.35)), m, plane, coll)
    lf = random.randint(5, 9)
    spin = random.uniform(-1, 1) * TAU * 0.8
    tn.key(sh, f0, loc=p, rot=(0, 0, rz), scale=0.4)
    tn.key(sh, f0 + 1, loc=p + vel * 0.45, rot=(random.uniform(-1, 1), random.uniform(-1, 1), rz + spin * 0.2), scale=1.0)
    tn.key(sh, f0 + lf, loc=p + vel, rot=(random.uniform(-3, 3), random.uniform(-3, 3), rz + spin), scale=0.5)
    ease(sh, [f0, f0 + 1], "EXPO", "EASE_OUT")
    life(sh, f0, f0 + lf, f0 + lf * 0.45)

# ---------------------------------------------------------------- star glints twinkling on and around the arc
for i in range(14):
    u = random.uniform(0.05, 0.95)
    f0 = int(head_frame(u)) + random.randint(0, 4)
    p = arc_pt(u, random.uniform(R_IN - 0.4, R_OUT + 1.1), CUP + 0.1)
    big = i % 4 == 0
    gl = obj(f"PS_Glint{i}", star(random.uniform(0.25, 0.45) * (1.8 if big else 1.0), 0.035), M_WHITE if big else mix_for(u),
             plane, coll, loc=p, rot=(0, 0, random.uniform(-0.3, 0.3)))
    tn.key(gl, f0, scale=0.05)
    tn.key(gl, f0 + 1, scale=1.0)
    tn.key(gl, f0 + 4, scale=0.0, rot=(0, 0, random.uniform(0.4, 0.8)))
    ease(gl, [f0], "EXPO", "EASE_OUT")
    ease(gl, [f0 + 1], "QUAD", "EASE_IN")
    hidden_until(gl, f0)
for i in range(3):                                                 # wind-up glints at the start of the arc
    p = arc_pt(0.02 + i * 0.03, R_OUT - 0.2 + i * 0.2, CUP)
    gl = obj(f"PS_PreGlint{i}", star(0.6 - i * 0.15, 0.04), [M_WHITE, M_GOLD, M_PINK][i], plane, coll, loc=p)
    tn.key(gl, 1 + i * 0.5, scale=0.05)
    tn.key(gl, 2 + i * 0.5, scale=1.0)
    tn.key(gl, 4, scale=0.0, rot=(0, 0, 0.6))
    ease(gl, [1 + i * 0.5], "EXPO", "EASE_OUT")
    hidden_until(gl, 1)

# ---------------------------------------------------------------- the space cut: chord line, flash, split pink / cyan
pa, pb = arc_pt(0.0, (R_IN + R_OUT) / 2, 0.3), arc_pt(1.0, (R_IN + R_OUT) / 2, 0.3)
chord = pb - pa
CL = chord.length * 1.55
cdir = chord.normalized()
cut = empty("PS_Cut", coll, plane, loc=(pa + pb) / 2, rot=(0, 0, math.atan2(cdir.y, cdir.x)))
F_CUT = HEAD1 - 1


def cut_line(name, m, w, off, f_split, f_end):
    ob = obj(name, needle(CL, w, back=0.5), m, cut, coll, loc=(-CL / 2, 0, 0))
    tn.key(ob, F_CUT, loc=(-CL / 2, 0, 0), scale=(0.02, 1, 1))
    tn.key(ob, F_CUT + 1, loc=(-CL / 2, 0, 0), scale=(1, 1, 1))
    tn.key(ob, f_split, loc=(-CL / 2, 0, 0), scale=(1, 1, 1))
    tn.key(ob, f_end, loc=(-CL / 2, off, 0), scale=(1.04, 0.35, 1))
    ease(ob, [F_CUT], "EXPO", "EASE_OUT")
    ease(ob, [f_split], "EXPO", "EASE_OUT")
    life(ob, F_CUT, f_end, f_split + 1)
    return ob


cut_line("PS_CutCore", M_WHITE, 0.06, 0.0, F_CUT + 3, F_CUT + 7)
cut_line("PS_CutUp", M_PINK, 0.04, 0.32, F_CUT + 3, F_CUT + 9)
cut_line("PS_CutDown", M_CYAN, 0.04, -0.32, F_CUT + 3, F_CUT + 9)
cut_line("PS_CutInk", M_INKE, 0.09, 0.0, F_CUT + 4, F_CUT + 10).location.z = -0.02

# ---------------------------------------------------------------- impact at the slash's end: arcs + needle burst
end_p = arc_pt(0.97, (R_IN + R_OUT) / 2, 0.2)
imp = empty("PS_Impact", coll, plane, loc=end_p, rot=(0, 0, math.atan2(tangent(0.97).y, tangent(0.97).x)))
for k in range(4):
    a = obj(f"PS_ImpactArc{k}", arc_seg(1.0, 0.065 - k * 0.01, math.radians(120 - k * 18)), [M_WHITE, M_GOLD, M_PINK, M_CYAN][k],
            imp, coll, rot=(0, 0, math.radians(random.uniform(-20, 20))))
    f0 = HEAD1 + k // 2
    tn.key(a, f0, scale=0.25)
    tn.key(a, f0 + 5, scale=1.9 + k * 0.6)
    ease(a, [f0], "EXPO", "EASE_OUT")
    life(a, f0, f0 + 5, f0 + 2)
for k in range(16):
    a = math.radians(-70 + 140 * k / 15 + random.uniform(-6, 6))
    L = random.uniform(1.6, 3.6) * (1.3 if k % 4 == 0 else 1.0)
    bn = obj(f"PS_Burst{k}", needle(L, random.uniform(0.025, 0.06), back=0.12), [M_WHITE, M_GOLD, M_PINK, M_WHITE][k % 4],
             imp, coll, rot=(0, 0, a))
    dvec = Vector((math.cos(a), math.sin(a), 0))
    tn.key(bn, HEAD1, loc=dvec * 0.2, scale=(0.15, 1, 1))
    tn.key(bn, HEAD1 + 1, loc=dvec * 0.4, scale=(1.0, 1, 1))
    tn.key(bn, HEAD1 + 4, loc=dvec * 1.8, scale=(0.2, 0.4, 1))
    ease(bn, [HEAD1, HEAD1 + 1], "EXPO", "EASE_OUT")
    life(bn, HEAD1, HEAD1 + 4, HEAD1 + 1)

# ---------------------------------------------------------------- ground: where the end bites the floor
low = []
for i in range(200):
    u = i / 199
    for r in (R_IN, (R_IN + R_OUT) / 2, R_OUT):
        w = to_world(arc_pt(u, r, CUP * ((r - R_IN) / (R_OUT - R_IN)) ** 2))
        if w.z < 0.35:
            low.append((u, w))
gu = sum(u for u, _ in low) / len(low)
gp = sum((w for _, w in low), Vector()) / len(low)
swing_w = WORLD.to_3x3() @ tangent(min(gu, 0.99))
swing_w.z = 0.0
swing_w.normalize()
gr = empty("PS_Ground", coll, root, loc=(gp.x, gp.y, 0.0), rot=(0, 0, math.atan2(swing_w.y, swing_w.x)))
F_HIT = int(head_frame(min(gu, 1.0))) + 1
gl_ = 3.2
pts = [Vector((-gl_ * 0.5 + gl_ * t, random.uniform(-0.07, 0.07), 0.025)) for t in [k / 18 for k in range(19)]]
ws = [0.22 * math.sin(math.pi * k / 18) ** 0.6 + 0.01 for k in range(19)]
gouge_ink = obj("PS_GougeInk", ribbon(pts, [w * 1.4 for w in ws]), M_GOUGE, gr, coll)
gouge_hot = obj("PS_GougeHot", ribbon([p + Vector((0, 0, 0.004)) for p in pts], [w * 0.6 for w in ws]), M_PINK, gr, coll)
gouge_core = obj("PS_GougeCore", ribbon([p + Vector((0, 0, 0.008)) for p in pts], [w * 0.22 for w in ws]), M_GOLD, gr, coll)
for ob, e0, e1 in ((gouge_ink, 15, 22), (gouge_hot, F_HIT + 4, F_HIT + 12), (gouge_core, F_HIT + 2, F_HIT + 7)):
    hidden_until(ob, F_HIT)
    tn.key(ob, F_HIT, scale=(0.3, 1, 1))
    tn.key(ob, F_HIT + 2, scale=(1, 1, 1))
    tn.key(ob, e0, erode=0.0)
    tn.key(ob, e1, erode=1.02)
    ease(ob, [F_HIT], "EXPO", "EASE_OUT")
for k in range(10):
    x = random.uniform(-gl_ * 0.4, gl_ * 0.4)
    side = random.choice((1, -1))
    a = side * random.uniform(0.4, 1.2)
    L = random.uniform(0.35, 0.9)
    cpts = [Vector((x, side * 0.1, 0.03))]
    for j in range(1, 5):
        cpts.append(cpts[-1] + Vector((math.cos(a) * L / 4, math.sin(a) * L / 4, 0)) + Vector((random.uniform(-0.05, 0.05),) * 2 + (0,)))
    cr = obj(f"PS_Crack{k}", ribbon(cpts, [0.035 * (1 - j / 5) + 0.004 for j in range(5)]), M_GOUGE, gr, coll)
    hidden_until(cr, F_HIT + 1)
    tn.key(cr, F_HIT + 1, scale=0.2)
    tn.key(cr, F_HIT + 3, scale=1.0)
    ease(cr, [F_HIT + 1], "EXPO", "EASE_OUT")
    tn.key(cr, 14, erode=0.0)
    tn.key(cr, 20, erode=1.02)
for k in range(18):
    a = random.uniform(-0.9, 0.9)
    d = Vector((math.cos(a), math.sin(a), 0))
    L = random.uniform(0.6, 1.6)
    st = obj(f"PS_GStreak{k}", needle(L, 0.03, back=0.2), [M_GOLD, M_PINK, M_CYAN][k % 3], gr, coll, rot=(0, 0, a))
    tn.key(st, F_HIT, loc=d * 0.3 + Vector((0, 0, 0.04)), scale=(0.3, 1, 1))
    tn.key(st, F_HIT + 5, loc=d * random.uniform(1.4, 2.6) + Vector((0, 0, 0.04)), scale=(1, 0.5, 1))
    ease(st, [F_HIT], "EXPO", "EASE_OUT")
    life(st, F_HIT, F_HIT + 5, F_HIT + 2)
# spark fountain: needles thrown along the swing and up, arcing down, each with a bright head
for k in range(40):
    dirv = (Vector((1, 0, 0)) * random.uniform(0.6, 1.0) + Vector((0, random.uniform(-0.8, 0.8), random.uniform(0.3, 1.3)))).normalized()
    spd = random.uniform(3.0, 6.5)
    f0 = F_HIT + random.randint(-1, 1)
    T = random.randint(5, 9)
    m = [M_WHITE, M_GOLD, M_GOLD, M_PINK, M_CYAN][k % 5]
    sp = obj(f"PS_Spark{k}", needle(random.uniform(0.3, 0.75), 0.022, back=0.85), m, gr, coll)
    p0 = Vector((random.uniform(-0.8, 0.4), random.uniform(-0.15, 0.15), 0.1))
    for j in range(0, T + 1, 2 if T > 6 else 1):
        t = j / T
        pos = p0 + dirv * spd * t + Vector((0, 0, -2.4 * t * t))
        vel = dirv * spd + Vector((0, 0, -4.8 * t))
        tn.key(sp, f0 + j, loc=pos, rot=(0, -math.atan2(vel.z, vel.xy.length), math.atan2(vel.y, vel.x)), scale=(1.5 - t, 1, 1))
    life(sp, f0, f0 + T, f0 + T * 0.5)

# ---------------------------------------------------------------- soft fade-out: nothing just vanishes
def _fc(ob, prop):
    return next((fc for fc in tn.fcurves(ob) if fc.data_path == f'["{prop}"]'), None)


for ob in coll.objects:
    tail_fc, erode_fc = _fc(ob, "tail"), _fc(ob, "erode")
    if tail_fc and len(tail_fc.keyframe_points) >= 2:
        # crescents/ribbons: the tail eats the band gently (no accelerating snap) while it dims; lingers 3 f longer
        kps = sorted(tail_fc.keyframe_points, key=lambda k: k.co.x)
        f_eat, last = kps[-2].co.x, kps[-1]
        for fc in tn.fcurves(ob):
            for kp in fc.keyframe_points:
                if abs(kp.co.x - last.co.x) < 1e-3:
                    kp.co.x += 3
                    kp.handle_left.x += 3
                    kp.handle_right.x += 3
        tn.set_interp(ob, f_eat, "SINE", "EASE_OUT")
        tn.key(ob, f_eat, fade=0.0)
        tn.key(ob, last.co.x, fade=1.0)
    elif erode_fc:
        kps = sorted(erode_fc.keyframe_points, key=lambda k: k.co.x)
        if len(kps) >= 2 and kps[-1].co.y > 1.0 and kps[-2].co.y < 0.01:
            # particles, lines, gouge: fade over a 40% longer tail; the dissolve only roughens it, never finishes it
            f0, f1 = kps[-2].co.x, kps[-1].co.x
            f1n = f1 + (f1 - f0) * 0.4 + 1
            kps[-1].co.x, kps[-1].co.y = f1n, 0.5
            kps[-1].handle_left.x = kps[-1].handle_right.x = f1n
            tn.key(ob, f0, fade=0.0)
            tn.key(ob, f1n, fade=1.0)
F_END += 4

# ---------------------------------------------------------------- speed: compress every key toward frame 1
SPEED = 0.65                                                   # 1.0 = authored timing (30 f); 0.65 -> ~20 f
for ob in coll.objects:
    for fc in tn.fcurves(ob):
        for kp in fc.keyframe_points:
            for pt in (kp.co, kp.handle_left, kp.handle_right):
                pt.x = 1 + (pt.x - 1) * SPEED
F_END = round(1 + (F_END - 1) * SPEED)

# ---------------------------------------------------------------- camera (the game's view)
cd = bpy.data.cameras.new("PS_Cam")
cd.type = "ORTHO"
cam = bpy.data.objects.new("PS_Cam", cd)
coll.objects.link(cam)
cam.rotation_euler = (math.radians(40), 0, 0)
# frame the whole slash (outer ribbons + ground bite) with a margin
_r = cam.rotation_euler.to_matrix()
_pts = [to_world(arc_pt(i / 40, r, z)) for i in range(41) for r, z in ((R_IN - 0.9, 0.0), (R_OUT + 1.3, CUP * 2.3))]
_pts += [Vector((gp.x, gp.y, 0.0)) + swing_w * s for s in (-2.5, 3.0)]
_cs = [_r.transposed() @ p for p in _pts]
_lo = Vector((min(c.x for c in _cs), min(c.y for c in _cs), 0))
_hi = Vector((max(c.x for c in _cs), max(c.y for c in _cs), 0))
cd.ortho_scale = max(_hi.x - _lo.x, (_hi.y - _lo.y) * 16 / 9) * 1.15
cam.location = _r @ ((_lo + _hi) / 2) - (_r @ Vector((0, 0, -1))) * 24
scene.camera = cam
scene.render.resolution_x, scene.render.resolution_y = 1920, 1080
scene.frame_start, scene.frame_end = 1, F_END
scene.render.fps = 30
scene.frame_set(4)

for scr in bpy.data.screens:
    for area in scr.areas:
        if area.type == "VIEW_3D":
            for sp in area.spaces:
                if sp.type == "VIEW_3D":
                    sp.shading.type = "RENDERED"
                    sp.region_3d.view_perspective = "CAMERA"
                    sp.overlay.show_overlays = False
                    try:
                        sp.shading.use_compositor = "ALWAYS"
                    except Exception:
                        pass
bpy.ops.wm.save_as_mainfile(filepath=BLEND)
print("[prism_slash] built", len(coll.all_objects), "objects; saved", BLEND)
