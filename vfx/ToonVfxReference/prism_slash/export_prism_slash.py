"""Prism Slash (myth_gamedev/vfx/prism_slash_toon) -> meshes for Studio's Import 3D.

    blender -b --factory-startup -P export_prism_slash.py

Writes PrismSlashMeshes.glb + PrismSlashMeshes.lua next to this script. The Blender crescents are shaders
(a head/tail window sweeping along the arc, colour bands across it, a hard seam from the cool tail to the hot
head); Studio can't run that, so each layer is baked into geometry at five moments of the swing (S0..S4) and
split into one mesh per colour: PrismFx_S<stage><Layer><Colour>. Same conventions as
ArenaVFX/export_vfx_meshes.py: Roblox axes (x right, y up, -z forward), studs = metres, turned to Blender as
(-x, z, y) for the glTF Y-up conversion + Studio's half turn; no materials; colours in the .lua.
"""
import math
import os

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
GLB = os.path.join(HERE, "PrismSlashMeshes.glb")
LUA = os.path.join(HERE, "PrismSlashMeshes.lua")

# palette (linear, as in the Blender build) -> sRGB for the Lua side
LIN = {"White": (1.0, 1.0, 1.0), "Gold": (1.0, 0.72, 0.08), "Pink": (1.0, 0.06, 0.38), "Violet": (0.28, 0.02, 0.62),
       "Cyan": (0.05, 0.85, 1.0), "Teal": (0.0, 0.32, 0.6), "Ink": (0.015, 0.0, 0.035)}


def srgb(c):
    return tuple(round(255 * (12.92 * x if x <= 0.0031308 else 1.055 * x ** (1 / 2.4) - 0.055)) for x in c)


A0, A1 = math.radians(140), math.radians(-75)       # sweep: upper-left, over the top, lower-right
R_IN, R_OUT, CUP = 2.2, 4.1, 0.35
STOPS = (0.0, 0.09, 0.26, 0.55, 0.86)
# layer: radii, cup, depth offset, hot bands (outer edge -> in), cool bands (or None), shader params
LAYERS = {
    "Shadow": (R_IN - 0.2, R_OUT + 0.45, CUP, -0.08, ["Violet", "Ink", "Ink", "Ink", "Ink"], None, 0.7, 0.3, 0.0, 11.0),
    "Outer": (R_OUT + 0.15, R_OUT + 0.75, CUP * 1.6, 0.0, ["Cyan", "Cyan", "Teal", "Violet", "Ink"], None, 0.9, 0.45, 0.0, 3.0),
    "Main": (R_IN, R_OUT, CUP, 0.0, ["White", "Gold", "Pink", "Violet", "Ink"], ["White", "Cyan", "Teal", "Violet", "Ink"], 0.6, 0.45, 0.55, 0.0),
    "Inner": (R_IN - 0.55, R_IN - 0.1, CUP * 0.3, 0.04, ["White", "Gold", "Gold", "Pink", "Pink"], None, 0.8, 0.7, 0.0, 7.0),
    # thin colour ribbons chasing the head, lingering longer than the crescent
    "RibPink": (R_OUT + 0.85, R_OUT + 1.0, CUP * 2.0, 0.03, ["White", "Pink", "Pink", "Pink", "Violet"], None, 0.4, 0.15, 0.0, 13.0),
    "RibCyan": (R_OUT + 1.15, R_OUT + 1.26, CUP * 2.3, 0.03, ["White", "Cyan", "Cyan", "Cyan", "Teal"], None, 0.4, 0.15, 0.0, 17.0),
    "RibInner": (R_IN - 0.9, R_IN - 0.78, CUP * 0.2, 0.03, ["White", "Pink", "Pink", "Pink", "Violet"], None, 0.4, 0.15, 0.0, 13.0),
}
# Blender keys per layer: head sweeps u 0 -> 1 from frame 3 + lag to 6 + lag (expo out), then the tail eats it
# from 1 frame later to TEND frames after the head arrived (expo in)
LAG = {"Shadow": 0.4, "Outer": 1.0, "Main": 0.0, "Inner": -0.5, "RibPink": 0.8, "RibCyan": 1.4, "RibInner": 1.1}
TEND = {"Shadow": 4.9, "Outer": 6.0, "Main": 6.0, "Inner": 4.5, "RibPink": 8.2, "RibCyan": 9.6, "RibInner": 6.9}


def ease_out(t, p=2.2):
    t = min(1.0, max(0.0, t))
    return 1 - (1 - t) ** p


def ease_in(t, p=2.2):
    t = min(1.0, max(0.0, t))
    return t ** p


def window(layer, f):
    """(head, tail) of each layer at authored frame f (the Blender keys: head sweeps 3 -> 6, tail eats 7 -> 12)."""
    lag = LAG[layer]
    h0, h1 = 3 + max(lag, 0), 6 + lag
    t0, t1 = h1 + 1, h1 + TEND[layer]
    head = ease_out((f - h0) / (h1 - h0)) * (0.98 if layer == "Shadow" else 1.0)
    tail = 0.0 if f <= h1 else (0.04 + 0.96 * ease_in((f - t0) / (t1 - t0)) if f >= t0 else 0.04 * (f - h1))
    return head, tail


def nz(x, s):
    return 0.5 + 0.22 * math.sin(7.1 * x + s) + 0.16 * math.sin(13.7 * x + 2.3 * s) + 0.1 * math.sin(23.0 * x + 0.7 * s)


def bake(layer, head, tail, segs=220):
    """The slash shader solved per slice along the arc. Returns {colour: [(slice, d_lo, d_hi)]}, d measured in from
    the outer edge (0) as a fraction of the band width."""
    r0, r1, cup, zoff, hot, cool, thin, ragged, shift, seed = LAYERS[layer]
    out = {}
    if head - tail < 0.002:
        return out
    for i in range(segs + 1):
        u = i / segs
        if not (tail < u < head):
            continue
        L = min(1.0, max(0.0, (u - tail) / (head - tail)))
        cap = min(1.0, max(0.0, (head - u) / 0.05))
        w = (L ** thin) * (cap ** 0.45) * max(math.sin(math.pi * u), 0.0) ** 0.55
        n = nz(u * 3, seed)
        edge = w * (0.82 + (n - 0.5) * ragged * 2)
        if edge <= 1e-4:
            continue
        c = (nz(u * 10.5, seed + 1.7) - 0.5) * 0.3
        cols = hot if (cool is None or L + (n - 0.5) * 0.25 > 1 - shift) else cool
        cuts = [0.0] + [min(edge, max(0.0, (s - c) * edge)) for s in STOPS[1:]] + [min(edge, 1.0)]
        for k in range(5):
            if cuts[k + 1] > cuts[k] + 1e-5:
                lst = out.setdefault(cols[k], [])
                if lst and lst[-1][0] == i and abs(lst[-1][2] - cuts[k]) < 1e-6:     # same colour twice in a row: one strip
                    lst[-1] = (i, lst[-1][1], cuts[k + 1])
                else:
                    lst.append((i, cuts[k], cuts[k + 1]))
    return out


made = []


def emit(name, verts, faces):
    lo = Vector([min(v[i] for v in verts) for i in range(3)])
    hi = Vector([max(v[i] for v in verts) for i in range(3)])
    c = (lo + hi) / 2
    me = bpy.data.meshes.new("PrismFx_" + name)
    me.from_pydata([(-(v[0] - c.x), v[2] - c.z, v[1] - c.y) for v in verts], [], faces)
    me.update()
    ob = bpy.data.objects.new("PrismFx_" + name, me)
    bpy.context.scene.collection.objects.link(ob)
    made.append((name, c, len(faces)))


def strip_mesh(name, layer, rows, segs, depth):
    r0, r1, cup, zoff, *_ = LAYERS[layer]

    def pos(i, d):
        u = i / segs
        a = A0 + (A1 - A0) * u
        v = 1.0 - d
        r = r0 + (r1 - r0) * v
        # slash plane: x right, y up, the cup leans the outer edge back (away from the viewer, -z)
        return (math.cos(a) * r, math.sin(a) * r, -(cup * v * v) + zoff + depth)

    by = {}
    for i, lo, hi in rows:
        by.setdefault(i, []).append((lo, hi))
    verts, faces = [], []
    for i in sorted(by):
        if i + 1 not in by:
            continue
        for (l0, h0), (l1, h1) in zip(by[i], by[i + 1]):
            n = len(verts)
            verts += [pos(i, l0), pos(i + 1, l1), pos(i + 1, h1), pos(i, h0)]
            faces.append((n, n + 1, n + 2, n + 3))
    if not faces:
        return
    n = len(verts)
    verts += verts
    faces += [tuple(k + n for k in reversed(f)) for f in faces]         # two-sided
    emit(name, verts, faces)


bpy.ops.wm.read_factory_settings(use_empty=True)
STAGES = [4.0, 5.0, 6.0, 8.5, 10.5]                 # authored frames: rising, half way, full, tail eating, nearly gone
ORDER = ["Ink", "Violet", "Teal", "Cyan", "Pink", "Gold", "White"]  # back to front within a layer (tiny depth steps)
for st, f in enumerate(STAGES):
    for layer in LAYERS:
        head, tail = window(layer, f)
        for colour, rows in sorted(bake(layer, head, tail).items(), key=lambda kv: ORDER.index(kv[0])):
            strip_mesh(f"S{st}{layer}{colour}", layer, rows, 220, 0.003 * ORDER.index(colour))

bpy.ops.export_scene.gltf(filepath=GLB, export_format="GLB", export_yup=True, export_materials="NONE", export_apply=True)

r3 = lambda c: ",".join(f"{x:.3f}".rstrip("0").rstrip(".") if abs(x) > 5e-4 else "0" for x in c)  # noqa: E731
secs = [round((f - 1) * 0.65 / 30, 3) for f in STAGES]
lines = [
    "-- Prism Slash meshes (PrismSlashMeshes.glb, Import 3D -> PrismFx_<Name>), exported by export_prism_slash.py.",
    "-- PrismFx_S<stage><Layer><Colour>: stage 0..4 = the swing at " + ", ".join(f"{s}s" for s in secs) + " after the press",
    "--   (rising, half way, full, tail eating, nearly gone). Show one stage at a time; the full swing takes ~0.35 s.",
    "-- Layers back -> front: Shadow (ink backing, violet lip), Outer (cyan echo, lags 1 frame), Main (hot head",
    "--   white/gold/pink, hard seam to a cool tail white/cyan/teal), Inner (gold echo, leads half a frame),",
    "--   RibPink / RibCyan / RibInner (thin colour ribbons chasing the head, lingering longest).",
    "-- Model origin = the slash pivot (put it ~2 studs above the attacker's feet). The slash lies in the XY plane",
    "--   facing +Z, its outer edge cupped back; tilt/turn the model to face the camera and roll it diagonal",
    "--   (Blender: pitched 40 deg toward the camera, rolled -20 deg). Sweeps upper-left -> over the top -> lower-right.",
    "-- Glow: only White (Neon, bloom). Coloured bands: Neon at 0.1-0.2 transparency so they stay saturated. Ink: SmoothPlastic.",
    "",
    "return {",
    "\tStageTimes = { " + ", ".join(str(s) for s in secs) + " },",
    "\tColors = { " + ", ".join(f"{k} = {{{','.join(str(x) for x in srgb(v))}}}" for k, v in LIN.items()) + " },",
    "\tMeshes = {",
]
for name, c, _ in made:
    lines.append(f"\t\t{name} = {{ O = {{ {r3(c)} }} }},")
lines += ["\t},", "}", ""]
open(LUA, "w", encoding="utf-8", newline="\n").write("\n".join(lines))
print("EXPORTED", GLB, len(made), "meshes,", sum(t for *_, t in made), "faces")
