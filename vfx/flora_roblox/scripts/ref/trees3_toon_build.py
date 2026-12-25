# REFERENCE COPY from myth_gamedev (read-only source). Not run by the Flora kit; paths repointed into flora_roblox.
"""Tree kit 3: ten LARGE leaf-card trees (TRL), about twice the size of trees2, same style: bare branches + leaf cards.

trees2_toon's build (growth, leaf cards, palettes, build_generic) is exec'd up to its build loop, with its names and
prefix swapped. The display soil / tufts / stones go to a hidden TRL_DisplayGround collection (the user has their
own ground). Texturing: scripts/apply_textures.py -> trees3_toon_textured.blend.

  blender -b --factory-startup -P scripts/build.py          (saves trees3_toon.blend)
  blender -b --factory-startup -P scripts/build.py -- low   (game-ready low-poly copy: trees3_toon_low.blend)
  blender -b trees3_toon.blend -P scripts/apply_textures.py
  blender -b trees3_toon_textured.blend -P scripts/render_sheets.py -- <out_dir> [tile] [frame]

  01 GREAT OAK     massive low trunk, long near-horizontal limbs, wide crown
  02 CATHEDRAL ELM tall vase of steep limbs arching out at the top
  03 BEECH         smooth grey bark, dense rounded dome
  04 LINDEN        tall oval crown, limbs from many heights
  05 SYCAMORE      mottled bark, broad irregular crown, lobed leaves
  06 WEEPING       tall trunk, limbs rising then falling in curtains of narrow leaves
  07 ANCIENT TWIN  two huge leaning stems sharing one crown
  08 AUTUMN        green + autumn leaves mixed, leaves falling
  09 GOLDEN ASH    tall, airy, all-gold crown
  10 COPPER BEECH  dark copper-red leaves
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector

KIT2 = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\trees_toon_build.py"
NAMES4 = ["GreatOak", "CathedralElm", "Beech", "Linden", "Sycamore", "WeepingGiant", "AncientTwin", "AutumnGiant", "GoldenAsh",
          "CopperBeech"]
TITLES4 = ["01 GREAT OAK", "02 CATHEDRAL ELM", "03 BEECH", "04 LINDEN", "05 SYCAMORE", "06 WEEPING", "07 ANCIENT TWIN",
           "08 AUTUMN", "09 GOLDEN ASH", "10 COPPER BEECH"]
_k = open(KIT2, encoding="utf-8").read()
_k = _k[:_k.index("# ================================================================== build")]
_a = _k.index("NAMES2 = [")
_b = _k.index("TITLES2 = [")
_k = _k[:_a] + f"NAMES2 = {NAMES4!r}\n" + _k[_b:]
_k = _k.replace("""'CUR = [COLL["LeafCards"]]'""", f"""'CUR = [COLL["{NAMES4[0]}"]]'""")
_k = _k.replace('"TRG_', '"TRL_').replace('f"TRG_', 'f"TRL_')
exec(compile(_k, KIT2, "exec"), globals())       # noqa: S102
HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\_scratch"
LOW = "low" in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
OUT_BLEND = os.path.join(HERE, "trees3_toon_low.blend" if LOW else "trees3_toon.blend")
SX, SY = 24.0, 26.0
ORIGINS = [Vector(((i % 5) * SX, -(i // 5) * SY, 0)) for i in range(10)]
GRID_CENTER = Vector((2 * SX, -10.0, 0))

GREENS["copper"] = [(0.14, 0.03, 0.04), (0.36, 0.08, 0.09), (0.58, 0.2, 0.16), (0.84, 0.46, 0.34)]


# ------------------------------------------------------------------ display ground -> hidden collection
def display_ground():
    c = bpy.data.collections.get("TRL_DisplayGround")
    if not c:
        c = bpy.data.collections.new("TRL_DisplayGround")
        scene.collection.children.link(c)
        c.hide_viewport = True
        c.hide_render = True
    return c


_patch, _tufts, _stones = patch, tufts, stones


def _to_display(fn):
    def wrapped(*a, **kw):
        before = set(CUR[0].objects)
        fn(*a, **kw)
        for ob in set(CUR[0].objects) - before:
            CUR[0].objects.unlink(ob)
            display_ground().objects.link(ob)
    return wrapped


patch, tufts, stones = _to_display(_patch), _to_display(_tufts), _to_display(_stones)


# ------------------------------------------------------------------ the ten (large)
BIG = dict(trunk_h=4.6, trunk_r=0.55, lean=0.35, mains=6, main_h=(3.6, 4.6), main_ang=(0.6, 0.95), main_len=5.0, depth=3,
           kids=(2, 3), spread=0.72, shrink=0.64, bend=0.18, up=0.15, leaf_r=1.0, cards=34, card_len=0.42, sway=0.8, falling=0)
SPECS4 = {
    "GreatOak": dict(trunk_h=3.6, trunk_r=0.78, mains=6, main_h=(2.8, 3.6), main_ang=(0.85, 1.1), main_len=6.2, up=0.42,
                     green="classic", bark="brown", wob=0.18, falling=6),
    "CathedralElm": dict(trunk_h=5.0, trunk_r=0.55, mains=6, main_h=(4.2, 5.0), main_ang=(0.3, 0.5), main_len=6.6, spread=0.8,
                         up=0.05, droop=0.25, green="deep", bark="grey"),
    "Beech": dict(trunk_h=4.0, trunk_r=0.6, mains=7, main_h=(3.0, 4.0), main_ang=(0.6, 0.9), main_len=5.2, leaf_r=1.1, cards=40,
                  green="classic", bark="grey"),
    "Linden": dict(trunk_h=7.0, trunk_r=0.5, mains=9, main_h=(3.2, 7.0), main_ang=(0.5, 0.8), main_len=4.2, depth=3, leaf_r=0.95,
                   green="blue", bark="grey", sway=0.9),
    "Sycamore": dict(trunk_h=4.4, trunk_r=0.58, mains=6, main_h=(3.0, 4.4), main_ang=(0.65, 1.05), main_len=5.6, bend=0.3,
                     leaf_r=1.0, card_len=0.55, shape="lobed", green="olive", bark="birch", wob=0.15),
    "WeepingGiant": dict(trunk_h=6.0, trunk_r=0.5, mains=7, main_h=(4.6, 6.0), main_ang=(0.4, 0.65), main_len=4.6, up=0.5,
                         droop=1.1, shrink=0.75, along=True, leaf_r=0.85, cards=36, card_len=0.65, wr=0.2, green="spring", bark="grey", sway=1.4),
    "AncientTwin": dict(stems=[(-1.0, 0.0, 1.0), (1.1, 0.3, 0.85)], lean=1.4, trunk_h=4.6, trunk_r=0.55, mains=4, main_len=5.2,
                        green="deep", bark="brown", wob=0.2),
    "AutumnGiant": dict(green="classic", mix=0.5, falling=16, bark="warm"),
    "GoldenAsh": dict(trunk_h=5.6, trunk_r=0.48, mains=6, main_h=(4.2, 5.6), main_ang=(0.45, 0.75), main_len=5.4, spread=0.6,
                      leaf_r=0.9, cards=30, green="gold", bark="grey", falling=12),
    "CopperBeech": dict(trunk_h=4.0, trunk_r=0.6, mains=7, main_h=(3.0, 4.0), main_ang=(0.6, 0.9), main_len=5.2, leaf_r=1.05,
                        cards=38, wr=0.75, shape="round", green="copper", bark="grey"),
}

# ================================================================== low-poly mode
# Same RNG draws as the full build, so the branch structure is identical; only the mesh density changes:
#   limbs: catmull x1 (control points only), fewer sides by depth, no end caps; depth 0-1 limbs go to an un-inked
#   "Twigs" object (the solidify outline only doubles trunk + main limbs);
#   leaves: one quad (2 tris) per card, leaf silhouette cut by an alpha mask from its UVs; ~0.3x the cards (0.2x on along-the-twig trees) at 1.7x size.
TWIG_BM = [None]
LOW_SIDES = {5: 3, 6: 3, 7: 5, 8: 6}
if LOW:
    _limb_full = limb

    def limb(bm, p0, d, length, r0, r1, bend=0.25, segs=5, wob=0.15, sides=8, up=0.0):
        pts = [p0.copy()]
        dd = d.normalized()
        p = p0.copy()
        for _ in range(segs):
            dd = (dd + V3(ru(-bend, bend), ru(-bend, bend), ru(-bend, bend) * 0.5 + up)).normalized()
            p = p + dd * (length / segs)
            pts.append(p.copy())
        pts = catmull(pts, 1)
        target = TWIG_BM[0] if (TWIG_BM[0] is not None and sides <= 6) else bm
        tube(target, pts, taper(len(pts), r0, r1), LOW_SIDES.get(sides, max(3, sides - 2)), wob, cap=False)
        return pts

    def leaf_card(bm, c, n, L, W, shape="pointed"):
        n = n.normalized()
        a, b = basis(n)
        th = ru(0, TAU)
        t = a * math.cos(th) + b * math.sin(th)
        sd = n.cross(t)
        w = max(W, L * 0.3)
        pts = [c - t * L * 0.5 - sd * w * 0.5, c + t * L * 0.5 - sd * w * 0.5 + n * L * 0.1,
               c + t * L * 0.5 + sd * w * 0.5 + n * L * 0.1, c - t * L * 0.5 + sd * w * 0.5]
        leaf_uv(bm, bm.faces.new([bm.verts.new(q) for q in pts]), c, t, sd, L, W)


def leaf_mask(mat, shape, narrow=1.0):
    """Alpha-cut the leaf silhouette out of the quad from its UVs (u stem->tip, v across)."""
    nt = mat.node_tree
    M = _M(nt)
    uv = nt.nodes.new("ShaderNodeUVMap")
    uv.uv_map = "UVMap"
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv.outputs["UV"], sep.inputs[0])
    u, v = sep.outputs["X"], sep.outputs["Y"]
    x = M("SUBTRACT", M("MULTIPLY", u, 2.0), 1.0)
    y = M("SUBTRACT", M("MULTIPLY", v, 2.0), 1.0)
    if shape == "round":
        mask = M("LESS_THAN", M("ADD", M("MULTIPLY", x, x), M("MULTIPLY", y, y)), 0.96)
    elif shape == "lobed":
        r = M("SQRT", M("ADD", M("MULTIPLY", x, x), M("MULTIPLY", y, y)))
        th = M("ARCTAN2", y, x)
        mask = M("LESS_THAN", r, M("ADD", 0.5, M("MULTIPLY", M("ABSOLUTE", M("COSINE", M("MULTIPLY", th, 2.5))), 0.48)))
    else:
        edge = M("MULTIPLY", M("POWER", M("MAXIMUM", M("SINE", M("MULTIPLY", u, math.pi)), 0.0), 0.75), 0.96 * narrow)
        mask = M("LESS_THAN", M("ABSOLUTE", y), edge)
    mix = next(nd for nd in nt.nodes if nd.type == "MIX_SHADER")
    nt.links.new(mask, mix.inputs["Fac"])


# ================================================================== build
for i, nm in enumerate(NAMES4):
    random.seed(700 + i)
    o = ORIGINS[i]
    CUR[0] = COLL[nm]
    PRE[0] = f"TRL_{nm}_"
    root = bpy.data.objects.new(f"TRL_{nm}_Root", None)
    root.empty_display_size = 1.0
    COLL[nm].objects.link(root)
    root.location = o
    ROOT[0] = root
    C = dict(BASE, **CARD)
    C.update(BIG)
    C.update(SPECS4[nm])
    if LOW:
        C["cards"] = max(8, int(C["cards"] * (0.2 if C["along"] else 0.3)))
        C["card_len"] = C["card_len"] * 1.7
        TWIG_BM[0] = bmesh.new()
    n_tw = build_generic(o, nm, C)
    if LOW:
        make("Twigs", TWIG_BM[0], bpy.data.materials[f"TRL_{nm}Bark"], 0.0)
        TWIG_BM[0] = None
        for suf in ("Leaf", "Leaf2"):
            m = bpy.data.materials.get(f"TRL_{nm}{suf}")
            if m:
                leaf_mask(m, C["shape"], C["wr"] / 0.3 if C["wr"] < 0.3 else 1.0)
    amp = math.radians(root["sway"])
    ph = random.uniform(0, TAU)
    for f in range(1, 122, 15):
        t = (f - 1) / 120 * TAU
        tn.key(root, f, rot=(math.sin(t + ph) * amp * 0.6, math.sin(t * 2 + ph) * amp * 0.25 + math.cos(t + ph) * amp, 0))
    tn.make_cyclic(root)
    cu = bpy.data.curves.new(f"TRL_{nm}_Label", "FONT")
    cu.body = TITLES4[i]
    cu.size = 1.2
    cu.align_x = "CENTER"
    cu.extrude = 0.03
    lb = bpy.data.objects.new(f"TRL_{nm}_Label", cu)
    COLL[nm].objects.link(lb)
    lb.data.materials.append(M_LABEL_T)
    lb.location = o + V3(0, -9.0, 0.05)
    lb.rotation_euler = cam_rot
    print("TREE", nm, n_tw, "twigs", flush=True)

# ================================================================== stage
CUR[0] = COLL["Stage"]
cam_data = bpy.data.cameras.new("TRL_Cam")
cam = bpy.data.objects.new("TRL_Cam", cam_data)
COLL["Stage"].objects.link(cam)
cam_data.type = "ORTHO"
cam_data.ortho_scale = 128.0
cam_data.clip_end = 600
cam.location = GRID_CENTER + toward_cam * 200
cam.rotation_euler = cam_rot
scene.camera = cam
ld = bpy.data.lights.new("TRL_Sun", "SUN")
ld.energy = 2.6
sun = bpy.data.objects.new("TRL_Sun", ld)
sun.rotation_euler = Vector((-0.45, 0.35, -0.82)).to_track_quat("-Z", "Y").to_euler()
COLL["Stage"].objects.link(sun)
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=220)
me = bpy.data.meshes.new("TRL_Ground")
bm.to_mesh(me)
bm.free()
ground = bpy.data.objects.new("TRL_Ground", me)
COLL["Stage"].objects.link(ground)
ground.location = GRID_CENTER
ground.data.materials.append(tn.flat_material("TRL_GroundMat", (0.1, 0.1, 0.11)))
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
    tn.setup_bloom(scene, "TRL_Bloom", threshold=1.3, strength=0.4)
except Exception:  # noqa: BLE001
    pass
scene.frame_set(1)
os.makedirs(HERE, exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
print("RESULT trees3:", sum(len(c.objects) for c in COLL.values()), "objects")
