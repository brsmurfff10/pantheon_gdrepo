# REFERENCE COPY from myth_gamedev (read-only source). Not run by the Flora kit; paths repointed into flora_roblox.
"""Bush kit: ten toon bushes / shrubs (BSH), same leaf-card language as the trees: bare multi-stem wood + leaf cards.

trees2_toon's build (growth, leaf cards, palettes, low-poly mode, leaf_mask) is exec'd up to its build loop, with its
names and prefix swapped. Bushes have no trunk: a fan of stems leaves the ground, forks twice and ends in card shells,
with an inner shell of darker cards for depth (no filler spheres). No display ground (the game has its own terrain).

  blender -b --factory-startup -P scripts/build.py          (saves bushes_toon.blend)
  blender -b --factory-startup -P scripts/build.py -- low   (game-ready low-poly copy: bushes_toon_low.blend)
  blender -b bushes_toon(_low).blend -P scripts/apply_textures.py
  blender -b bushes_toon_textured.blend -P scripts/render_sheets.py -- <out_dir> [tile] [frame]

  01 BOXWOOD       dense clipped dome of small round leaves
  02 HYDRANGEA     broad leaves with blue flower balls
  03 BERRY         loose rounded bush hung with red berries
  04 ROSE          upright canes, dark leaves, red rose cups
  05 HOLLY         dark lobed leaves, red berry clusters
  06 HAZEL         tall arching stems, heart leaves along them
  07 BURNING BUSH  crimson autumn leaves, a few falling
  08 GOLDEN PRIVET upright oval of gold leaves
  09 JUNIPER       low spreading mat of narrow blue-green needles
  10 LILAC         tall shrub with purple flower cones
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector

KIT2 = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\trees_toon_build.py"
NAMES5 = ["Boxwood", "Hydrangea", "BerryBush", "RoseBush", "Holly", "Hazel", "BurningBush", "GoldenPrivet", "Juniper", "Lilac"]
TITLES5 = ["01 BOXWOOD", "02 HYDRANGEA", "03 BERRY", "04 ROSE", "05 HOLLY", "06 HAZEL", "07 BURNING BUSH", "08 GOLDEN PRIVET",
           "09 JUNIPER", "10 LILAC"]
_k = open(KIT2, encoding="utf-8").read()
_k = _k[:_k.index("# ================================================================== build\nfor i, nm")]
_a = _k.index("NAMES2 = [")
_b = _k.index("TITLES2 = [")
_k = _k[:_a] + f"NAMES2 = {NAMES5!r}\n" + _k[_b:]
_k = _k.replace("""'CUR = [COLL["LeafCards"]]'""", f"""'CUR = [COLL["{NAMES5[0]}"]]'""")
_k = _k.replace('"TRG_', '"BSH_').replace('f"TRG_', 'f"BSH_')
exec(compile(_k, KIT2, "exec"), globals())       # noqa: S102
HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\_scratch"
OUT_BLEND = os.path.join(HERE, "bushes_toon_low.blend" if LOW else "bushes_toon.blend")
SX, SY = 8.0, 9.0
ORIGINS = [Vector(((i % 5) * SX, -(i // 5) * SY, 0)) for i in range(10)]
GRID_CENTER = Vector((2 * SX, -5.0, 0))

GREENS["box"] = [(0.02, 0.1, 0.04), (0.06, 0.25, 0.08), (0.16, 0.45, 0.12), (0.46, 0.72, 0.26)]
GREENS["holly"] = [(0.01, 0.06, 0.04), (0.03, 0.17, 0.09), (0.1, 0.34, 0.16), (0.5, 0.74, 0.5)]
GREENS["crimson"] = [(0.25, 0.01, 0.03), (0.6, 0.04, 0.06), (0.9, 0.16, 0.1), (1.0, 0.5, 0.32)]
FLOWERS = {
    "hydrangea": [(0.08, 0.12, 0.42), (0.24, 0.38, 0.8), (0.52, 0.68, 0.96), (0.86, 0.92, 1.0)],
    "rose": [(0.3, 0.0, 0.03), (0.66, 0.03, 0.07), (0.92, 0.16, 0.18), (1.0, 0.55, 0.5)],
    "lilac": [(0.2, 0.07, 0.32), (0.46, 0.22, 0.66), (0.72, 0.5, 0.9), (0.94, 0.86, 1.0)],
}
BERRY = [(0.3, 0.02, 0.02), (0.72, 0.05, 0.05), (0.95, 0.2, 0.12), (1.0, 0.72, 0.6)]

# ------------------------------------------------------------------ the ten
BUSH = dict(stems=7, stem_ang=(0.25, 0.75), stem_len=0.9, stem_r=0.05, depth=2, kids=(2, 3), spread=0.75, shrink=0.72, bend=0.15,
            up=0.2, droop=0.0, leaf_r=0.42, cards=22, card_len=0.17, wr=0.6, shape="pointed", along=True, inner=0.35,
            green="classic", bark="warm", sway=1.6, falling=0, flowers=None, berries=0, top=False)
SPECS5 = {
    "Boxwood": dict(stems=11, stem_ang=(0.1, 0.75), stem_len=0.9, depth=2, spread=0.8, leaf_r=0.46, cards=30, card_len=0.12, wr=0.85,
                    shape="round", green="box", inner=0.5, sway=0.8),
    "Hydrangea": dict(stems=8, stem_ang=(0.2, 0.8), stem_len=0.85, leaf_r=0.4, cards=16, card_len=0.24, wr=0.7, green="classic",
                      flowers=("ball", "hydrangea", 0.85, 0.34), sway=1.3),
    "BerryBush": dict(stems=8, stem_ang=(0.3, 0.9), stem_len=0.95, leaf_r=0.45, cards=20, card_len=0.16, wr=0.75, shape="round",
                      green="olive", berries=60, sway=1.5),
    "RoseBush": dict(stems=6, stem_ang=(0.1, 0.5), stem_len=1.1, stem_r=0.035, spread=0.55, up=0.35, leaf_r=0.35, cards=16, card_len=0.14,
                     wr=0.65, green="deep", bark="brown", flowers=("cup", "rose", 0.55, 0.2), sway=1.6),
    "Holly": dict(stems=7, stem_ang=(0.1, 0.6), stem_len=1.2, leaf_r=0.42, cards=24, card_len=0.18, wr=0.7, shape="lobed", green="holly",
                  bark="grey", berries=70, inner=0.45, sway=0.9),
    "Hazel": dict(stems=9, stem_ang=(0.15, 0.5), stem_len=1.35, stem_r=0.045, depth=2, kids=(2, 3), spread=0.6, up=0.1, droop=0.2,
                  leaf_r=0.4, cards=16, card_len=0.24, wr=0.85, shape="heart", green="spring", bark="grey", sway=2.2),
    "BurningBush": dict(stems=8, stem_ang=(0.25, 0.85), stem_len=0.95, leaf_r=0.44, cards=22, card_len=0.16, wr=0.55, green="crimson",
                        bark="warm", falling=10, sway=1.4),
    "GoldenPrivet": dict(stems=8, stem_ang=(0.05, 0.3), stem_len=1.25, bend=0.1, kids=(2, 3), spread=0.5, up=0.3, leaf_r=0.38, cards=22, card_len=0.14, wr=0.55,
                         green="gold", bark="grey", sway=1.2),
    "Juniper": dict(stems=10, stem_ang=(0.85, 1.2), stem_len=0.95, stem_r=0.05, spread=0.8, up=0.1, droop=0.05, shrink=0.75,
                    leaf_r=0.44, cards=34, card_len=0.2, wr=0.16, green="blue", bark="brown", top=True, inner=0.45, sway=0.7),
    "Lilac": dict(stems=8, stem_ang=(0.05, 0.4), stem_len=1.35, stem_r=0.055, kids=(2, 3), bend=0.1, spread=0.55, up=0.25, leaf_r=0.4, cards=14, card_len=0.22,
                  wr=0.85, shape="heart", green="classic", bark="grey", flowers=("cone", "lilac", 0.7, 0.26), sway=1.4),
}

# low mode: card density per spot (bushes need fuller shells than trees), flower head card counts
LOW_CARDS = 0.28
LOW_CARD_SIZE = 1.9
HEAD_CARDS = {"ball": (26, 7), "cup": (16, 6), "cone": (30, 8)}
if LOW:          # leaner than the trees' low mode: limbs keep only start / middle / tip (2 segments), 3 sides on twigs
    def limb(bm, p0, d, length, r0, r1, bend=0.25, segs=5, wob=0.15, sides=8, up=0.0):
        pts = [p0.copy()]
        dd = d.normalized()
        p = p0.copy()
        for _ in range(segs):
            dd = (dd + V3(ru(-bend, bend), ru(-bend, bend), ru(-bend, bend) * 0.5 + up)).normalized()
            p = p + dd * (length / segs)
            pts.append(p.copy())
        pts = [pts[0], pts[len(pts) // 2], pts[-1]]
        twig = TWIG_BM[0] is not None and sides <= 6
        tube(TWIG_BM[0] if twig else bm, pts, taper(3, r0, r1), 3 if twig else 4, 0.0, cap=False)
        return pts


def flower_head(bm, c, kind, s):
    """One flower head of small cards: ball (hydrangea), cup (rose), cone (lilac)."""
    n = HEAD_CARDS[kind][1 if LOW else 0]
    if kind == "ball":
        for _ in range(n):
            d = V3(ru(-1, 1), ru(-1, 1), ru(-0.4, 1.0)).normalized()
            L = s * ru(0.4, 0.55) * (1.8 if LOW else 1.0)
            leaf_card(bm, c + d * s * ru(0.55, 0.8), d, L, L * 0.9, "round")
    elif kind == "cup":
        rings = [(0.0, 1, 0.1), (0.22, 3 if LOW else 5, 0.6), (0.45, n - (4 if LOW else 6), 1.2)]
        a0 = ru(0, TAU)
        for rr, k, tilt in rings:
            for j in range(max(1, k)):
                a = a0 + j * TAU / max(1, k) + rr * 3
                d = V3(math.cos(a), math.sin(a), 0)
                nrm = (V3(0, 0, 1) * math.cos(tilt) + d * math.sin(tilt)).normalized()
                L = s * (0.35 + rr * 0.9) * (2.0 if LOW else 1.0)
                leaf_card(bm, c + d * s * rr + V3(0, 0, -rr * s * 0.4), nrm, L, L * 0.9, "round")
    else:
        ax = V3(ru(-0.25, 0.25), ru(-0.25, 0.25), 1.0).normalized()
        H = s * 2.4
        for j in range(n):
            h = j / n
            a = j * 2.4 + ru(-0.3, 0.3)
            a_, b_ = basis(ax)
            d = a_ * math.cos(a) + b_ * math.sin(a)
            L = s * (0.42 - 0.22 * h) * (2.2 if LOW else 1.0)
            leaf_card(bm, c + ax * H * h + d * s * 0.45 * (1 - h * 0.8), (d + ax * 0.6).normalized(), L, L * 0.9, "round")


def build_bush(o, nm, C):
    leaf = leaf_mat(f"BSH_{nm}Leaf", GREENS[C["green"]])
    leaf_dark = leaf_mat(f"BSH_{nm}LeafDark", darker(GREENS[C["green"]], 0.5), 0.2)
    bark = bark_mat(f"BSH_{nm}Bark", BARKS[C["bark"]], (6.0, 6.0, 0.8), 0.4)
    bm = bmesh.new()
    twigs = []
    a0 = ru(0, TAU)
    for k in range(C["stems"]):
        az = a0 + k * TAU / C["stems"] + ru(-0.35, 0.35)
        ang = ru(*C["stem_ang"])
        d = V3(math.cos(az) * math.sin(ang), math.sin(az) * math.sin(ang), math.cos(ang))
        base = V3(math.cos(az), math.sin(az), 0) * ru(0.02, 0.12) + V3(0, 0, -0.05)
        grow(bm, base, d, C["stem_len"] * ru(0.75, 1.1), C["stem_r"] * ru(0.8, 1.15), C["depth"], C, twigs)
    make("Wood", bm, bark, 0.018)

    spots = []
    for pts in twigs:
        spots.append(pts[-1])
        if C["along"]:
            spots.append(pts[len(pts) // 2])
    cards, inner = bmesh.new(), bmesh.new()
    nc = C["cards"]
    for p in spots:
        r = C["leaf_r"] * ru(0.7, 1.25)
        card_shell(cards, p, r, nc, C["card_len"], 1.0 if C["top"] else 0.5, C["top"], C["shape"], C["wr"])
        ni = int(nc * C["inner"] * (0.6 if LOW else 1.0))
        if ni:
            card_shell(inner, p - V3(0, 0, r * 0.15), r * 0.55, ni, C["card_len"] * 1.15, 0.3, False, C["shape"], C["wr"])
    make("Leaves", cards, leaf, 0.0)
    if C["inner"]:
        make("LeavesInner", inner, leaf_dark, 0.0)
    else:
        inner.free()

    if C["flowers"]:
        kind, pal, frac, size = C["flowers"]
        fb = bmesh.new()
        tips = [pts[-1] for pts in twigs]
        for p in random.sample(tips, max(1, int(len(tips) * frac))):
            flower_head(fb, p + V3(ru(-0.08, 0.08), ru(-0.08, 0.08), C["leaf_r"] * (0.85 if LOW else 0.45)), kind, size * ru(0.8, 1.2))
        make("Flowers", fb, leaf_mat(f"BSH_{nm}Flower", FLOWERS[pal], 0.15), 0.0)
    if C["berries"]:
        bb = bmesh.new()
        for _ in range(C["berries"]):
            p = random.choice(spots)
            d = V3(ru(-1, 1), ru(-1, 1), ru(-0.5, 0.7)).normalized()
            blob(bb, p + d * C["leaf_r"] * ru(0.75, 1.05), ru(0.035, 0.05) * (1.3 if LOW else 1.0), (1, 1, 0.95), 0.04, 1.0, 1)
        if LOW:          # 20-tri berries, fewer of them, no ink shell
            bb.faces.ensure_lookup_table()
            n_keep = len(bb.faces) * 6 // 10 // 20 * 20
            bmesh.ops.delete(bb, geom=list(bb.faces)[n_keep:], context="FACES")
        make("Berries", bb, leaf_mat(f"BSH_{nm}Berry", BERRY, 0.0), 0.0 if LOW else 0.012)
    if C["falling"]:
        fall = glow(f"BSH_{nm}Fall", GREENS[C["green"]][2], 1.0, 1.0)
        top = max(p.z for p in spots) if spots else 1.5
        drift("Fall", o, C["falling"], lambda: card_bm(0.05, 0.08), fall, in_canopy(V3(0, 0, top * 0.7), 1.0, 0.3), 90,
              V3(0.4, 0, -0.6), 0.25, 6.0, 1.0, True)
    ROOT[0]["sway"] = C["sway"]
    return len(twigs)


# ================================================================== build
for i, nm in enumerate(NAMES5):
    random.seed(900 + i)
    o = ORIGINS[i]
    CUR[0] = COLL[nm]
    PRE[0] = f"BSH_{nm}_"
    root = bpy.data.objects.new(f"BSH_{nm}_Root", None)
    root.empty_display_size = 0.4
    COLL[nm].objects.link(root)
    root.location = o
    ROOT[0] = root
    C = dict(BUSH, **SPECS5[nm])
    if LOW:
        C["cards"] = max(6, int(C["cards"] * LOW_CARDS))
        C["card_len"] = C["card_len"] * LOW_CARD_SIZE
        TWIG_BM[0] = bmesh.new()
    n_tw = build_bush(o, nm, C)
    if LOW:
        make("Twigs", TWIG_BM[0], bpy.data.materials[f"BSH_{nm}Bark"], 0.0)
        TWIG_BM[0] = None
        narrow = C["wr"] / 0.3 if C["wr"] < 0.3 else 1.0
        for suf in ("Leaf", "LeafDark"):
            leaf_mask(bpy.data.materials[f"BSH_{nm}{suf}"], C["shape"], narrow)
        if bpy.data.materials.get(f"BSH_{nm}Flower"):
            leaf_mask(bpy.data.materials[f"BSH_{nm}Flower"], "round")
    amp = math.radians(root["sway"])
    ph = random.uniform(0, TAU)
    for f in range(1, 122, 15):
        t = (f - 1) / 120 * TAU
        tn.key(root, f, rot=(math.sin(t + ph) * amp * 0.6, math.sin(t * 2 + ph) * amp * 0.25 + math.cos(t + ph) * amp, 0))
    tn.make_cyclic(root)
    cu = bpy.data.curves.new(f"BSH_{nm}_Label", "FONT")
    cu.body = TITLES5[i]
    cu.size = 0.42
    cu.align_x = "CENTER"
    cu.extrude = 0.015
    lb = bpy.data.objects.new(f"BSH_{nm}_Label", cu)
    COLL[nm].objects.link(lb)
    lb.data.materials.append(M_LABEL_T)
    lb.location = o + V3(0, -2.6, 0.05)
    lb.rotation_euler = cam_rot
    print("BUSH", nm, n_tw, "twigs", flush=True)

# ================================================================== stage
CUR[0] = COLL["Stage"]
cam_data = bpy.data.cameras.new("BSH_Cam")
cam = bpy.data.objects.new("BSH_Cam", cam_data)
COLL["Stage"].objects.link(cam)
cam_data.type = "ORTHO"
cam_data.ortho_scale = 44.0
cam_data.clip_end = 300
cam.location = GRID_CENTER + toward_cam * 100
cam.rotation_euler = cam_rot
scene.camera = cam
ld = bpy.data.lights.new("BSH_Sun", "SUN")
ld.energy = 2.6
sun = bpy.data.objects.new("BSH_Sun", ld)
sun.rotation_euler = Vector((-0.45, 0.35, -0.82)).to_track_quat("-Z", "Y").to_euler()
COLL["Stage"].objects.link(sun)
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=80)
me = bpy.data.meshes.new("BSH_Ground")
bm.to_mesh(me)
bm.free()
ground = bpy.data.objects.new("BSH_Ground", me)
COLL["Stage"].objects.link(ground)
ground.location = GRID_CENTER
ground.data.materials.append(tn.flat_material("BSH_GroundMat", (0.1, 0.1, 0.11)))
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
scene.frame_start, scene.frame_end = 1, END
scene.sync_mode = "NONE"
try:
    tn.setup_bloom(scene, "BSH_Bloom", threshold=1.3, strength=0.4)
except Exception:  # noqa: BLE001
    pass
scene.frame_set(1)
os.makedirs(HERE, exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
tris = {}
dg = bpy.context.evaluated_depsgraph_get()
for nm in NAMES5:
    n = 0
    for ob in COLL[nm].objects:
        if ob.type == "MESH" and "_Fall" not in ob.name:
            n += sum(len(p.vertices) - 2 for p in ob.evaluated_get(dg).data.polygons)
    tris[nm] = n
print("TRIS", tris)
print("RESULT bushes:", sum(len(c.objects) for c in COLL.values()), "objects")
