"""GOLEM -- Myth ARPG mob (batch 3, no sheet / reference: designed from the Jewish folklore golem of clay).

Design: a massive hunched clay golem, ~2.6 m: cracked terracotta earth with wet darker patches, deep carved cracks,
straw tufts poking out of the shoulders, elbows and knees, pressed HANDPRINTS and finger-drag smears all over it, clay
drips and a few gouged-out chunks; a barrel chest, a broad flat head sunk between huge shoulders, deep eye sockets
with ember pinpoints, a crude mouth slit; gorilla-long arms with enormous lumpy fists, short pillar legs on slab
feet. On a tilted FOREHEAD SLAB, carved deep and glowing white-gold: the Hebrew word EMET (aleph-mem-tav, read right
to left), big enough to read from the game camera. Faces +X.

Hook: damage it enough and the first letter (aleph) is scratched out, leaving MET ("dead") -- it powers down.

  COPY of myth_gamedev/vfx/mob_golem_toon/scripts/build.py for Pantheon Trials (writes only in its own folder):
  blender -b --factory-startup -P scripts/build.py          (saves golem_extra.blend; runs scripts/clips_extra.py)
  blender -b golem_toon.blend -P scripts/render_sheets.py -- <out_dir> [size] [Shot,...]
  blender golem_toon.blend -P scripts/view.py               (GUI: camera view, rendered, playing)

Clips (one Action each on the station's armature, 30 fps):
  golem_idle     72 f loop  slow heavy breathing, the letters pulse, head turn, clay crumbs trickle off
  golem_roam     96 f loop  slow heavy stomping walk, knuckle-swinging arms, dust at each footfall
  golem_move     36 f loop  purposeful lumbering stride, leaning in, fists pumping
  golem_attack   64 f       1-18 both fists heave overhead (it rises, leans back, letters flare) | 19-21 tremble |
                            22-25 SLAM (fists into the ground at 25): earth slabs heave up, debris + dust, the player
                            staggers | 30-63 pulls the fists out (crumbs) + recovers
  golem_death    96 f       4 hit | 10-18 the ALEPH is SCRATCHED OUT (three gouges, sparks, clay chips) and crumbles |
                            20-40 the remaining MET glow gutters out | it LOCKS UP mid-reach toward its brow, dries pale
                            | 50-84 crumbles to dry clay chunks + dust; the forehead slab (MET, dark) lands on the pile
"""
import os
import random

HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\roblox\assets\mob_clips\golem"
SAVE_NAME = "golem_extra.blend"
PFX = "GOL"
MOB = "golem"
_lib = os.path.join(HERE, "scripts", "mob_lib.py")
exec(compile(open(_lib, encoding="utf-8").read(), _lib, "exec"), globals())  # noqa: S102
random.seed(8111)

HT = 2.6


def SG(co):
    return co.z / HT


# ------------------------------------------------------------------ palette + materials
C_CLAY = [(0.045, 0.016, 0.007), (0.15, 0.055, 0.022), (0.33, 0.14, 0.055), (0.54, 0.29, 0.13)]
C_WET = [(0.025, 0.01, 0.005), (0.085, 0.035, 0.016), (0.19, 0.085, 0.038), (0.32, 0.16, 0.075)]
C_DRY = [(0.13, 0.09, 0.055), (0.31, 0.23, 0.15), (0.5, 0.4, 0.27), (0.66, 0.56, 0.41)]


def CM(name, cols, **kw):
    kw.setdefault("alt", C_DRY)
    kw.setdefault("alt_attr", "dry")
    kw.setdefault("edge", (0.58, 0.47, 0.33))
    kw.setdefault("edge_w", 0.05)
    return body_mat(name, cols, **kw)


CLAY = CM("GOL_Clay", C_CLAY, mix2=(noise_mask(3.2, 0.56), C_WET))
WET = CM("GOL_Wet", C_WET)
STRAW = CM("GOL_Straw", [(0.25, 0.17, 0.03), (0.55, 0.42, 0.1), (0.82, 0.7, 0.3), (0.95, 0.88, 0.55)])
CAVITY = CM("GOL_Cavity", [(0.0, 0.0, 0.0), (0.03, 0.012, 0.006), (0.07, 0.03, 0.015)])
CRACK = flat("GOL_Crack", (0.02, 0.008, 0.004), 1.0)
GLOW_C = [(0.85, 0.42, 0.05), (1.0, 0.72, 0.22), (1.0, 0.93, 0.62), (1.0, 1.0, 0.92)]
LETTER = body_mat("GOL_Letter", GLOW_C, stops=[(0.0, GLOW_C[0]), (0.32, GLOW_C[1]), (0.62, GLOW_C[2]), (0.86, GLOW_C[3])], hot=1.2, fw=0.9, lw=0.15, bias=-0.05,
                  strength=1.05, dim_to=(0.07, 0.035, 0.02))
EYE = body_mat("GOL_Eye", GLOW_C, stops=[(0.0, GLOW_C[0]), (0.3, GLOW_C[1]), (0.55, GLOW_C[2]), (0.75, GLOW_C[3])], hot=1.2, fw=0.9, lw=0.1, bias=0.1,
               strength=1.6, dim_to=(0.03, 0.015, 0.01))
M_GOUGE = masked_ink("GOL_Gouge", (0.02, 0.008, 0.004))
M_GLOWHALO = glow("GOL_GlowHalo", (1.0, 0.65, 0.2), 1.6, 0.25)
M_DUST = puff_mat("GOL_Dust", [(0.1, 0.06, 0.035), (0.26, 0.17, 0.1), (0.46, 0.34, 0.22), (0.68, 0.56, 0.42)])
M_DRYDUST = puff_mat("GOL_DryDust", [(0.2, 0.16, 0.12), (0.4, 0.34, 0.26), (0.62, 0.55, 0.44), (0.82, 0.77, 0.66)])
M_PUFF_INK = flat("GOL_PuffInk", (0.02, 0.01, 0.005), 1.0, ink=True)
M_SPARK = glow("GOL_Spark", (1.0, 0.85, 0.45), 2.4, 1.0)
M_IMPACT = crescent_mat("GOL_Impact", [(0.0, (0.45, 0.25, 0.1)), (0.35, (0.8, 0.55, 0.25)), (0.62, (1.0, 0.85, 0.55)), (0.85, (1.0, 1.0, 0.9))], hot=1.4)
M_IMPACT_INK = crescent_ink("GOL_ImpactInk", (0.04, 0.02, 0.0))
M_STREAK = streak_mat("GOL_Streak", [(0.55, 0.35, 0.15), (0.9, 0.75, 0.5), (1.0, 0.97, 0.88)], 1.5, 0.85)
EARTH = body_mat("GOL_Earth", [(0.03, 0.025, 0.02), (0.1, 0.08, 0.06), (0.22, 0.18, 0.13), (0.38, 0.32, 0.24)],
                 mix2=(noise_mask(5.0, 0.6), [(0.05, 0.03, 0.02), (0.14, 0.09, 0.05), (0.28, 0.18, 0.1), (0.44, 0.3, 0.17)]))

# ------------------------------------------------------------------ skeleton (armature space, faces +X)
BONES = [("root", (0, 0, 0), None), ("shadow", (0, 0, 0), None), ("hips", (0, 0, 1.08), "root"), ("spine", (0.02, 0, 1.4), "hips"),
         ("chest", (0.06, 0, 1.78), "spine"), ("neck", (0.22, 0, 2.12), "chest"), ("head", (0.3, 0, 2.2), "neck"), ("jaw", (0.48, 0, 2.12), "head")]
for s, y in (("L", 1), ("R", -1)):
    BONES += [(f"clav_{s}", (0.08, 0.2 * y, 2.08), "chest"), (f"uarm_{s}", (0.06, 0.6 * y, 2.05), f"clav_{s}"),
              (f"farm_{s}", (0.14, 0.74 * y, 1.45), f"uarm_{s}"), (f"hand_{s}", (0.26, 0.78 * y, 0.85), f"farm_{s}"),
              (f"thigh_{s}", (0.0, 0.3 * y, 1.02), "hips"), (f"shin_{s}", (0.06, 0.32 * y, 0.56), f"thigh_{s}"),
              (f"foot_{s}", (0.0, 0.32 * y, 0.16), f"shin_{s}")]

# the forehead slab frame (rest space): centre, normal (tilted up), u = viewer's right (+Y), v = up the slab
FH_C = V((0.56, 0, 2.47))
FH_N = V((math.cos(math.radians(38)), 0, math.sin(math.radians(38))))
FH_U = V((0, 1, 0))
FH_V = FH_N.cross(FH_U)
GW, GH = 0.15, 0.18
# glyph strokes in a 0..1 box (x right as the viewer sees it, y up)
GLYPHS = {
    "aleph": [[(0.08, 0.95), (0.5, 0.5), (0.92, 0.05)],
              [(0.6, 0.45), (0.78, 0.68), (0.84, 0.95)],
              [(0.42, 0.55), (0.24, 0.34), (0.18, 0.05)]],
    "mem": [[(0.06, 0.95), (0.2, 0.72)],
            [(0.18, 0.72), (0.12, 0.05), (0.9, 0.05), (0.9, 0.82), (0.74, 0.95), (0.42, 0.95), (0.3, 0.72)]],
    "tav": [[(0.06, 0.95), (0.9, 0.95)],
            [(0.84, 0.95), (0.84, 0.05), (0.7, 0.05)],
            [(0.3, 0.95), (0.3, 0.12), (0.1, 0.05)]],
}
GLYPH_U = {"aleph": 0.19, "mem": 0.0, "tav": -0.19}


def glyph_pt(name, gx, gy, lift=0.0):
    return FH_C + FH_U * (GLYPH_U[name] + (gx - 0.5) * GW) + FH_V * ((gy - 0.5) * GH) + FH_N * (0.045 + lift)


def glyph_bm(name, r=0.017, lift=0.0, smooth_n=3):
    bm = bmesh.new()
    for stroke in GLYPHS[name]:
        pts = [glyph_pt(name, x, y, lift) for x, y in stroke]
        if len(pts) > 2:
            pts, _ = catmull(pts, smooth_n)
        merge(bm, tube_bm(pts, [r] * len(pts), 8))
        for q in (pts[0], pts[-1]):
            merge(bm, ellipsoid(q, r * 1.05, seg=8, rings=6))
    return bm


def drive_as(R, src, dst, parts):
    R.arm[src] = 0.0
    R.props.append(src)
    for ob in parts:
        ob[dst] = 0.0
        fc = ob.driver_add(f'["{dst}"]')
        d = fc.driver
        d.type = "AVERAGE"
        var = d.variables.new()
        var.type = "SINGLE_PROP"
        var.targets[0].id = R.arm
        var.targets[0].data_path = f'["{src}"]'


def handprint_bm(c, n, s=0.07, rot=0.0, seed_=0):
    """A pressed handprint: palm + four fingers + thumb, flattened dents along the surface normal n."""
    rnd = random.Random(seed_)
    n = V(n).normalized()
    a = n.cross(V((0, 0, 1)))
    a = a.normalized() if a.length > 1e-3 else V((0, 1, 0))
    b = n.cross(a).normalized()
    Rm = Matrix.Rotation(rot, 3, n)
    a, b = Rm @ a, Rm @ b
    bm = bmesh.new()
    q = Matrix((a, b, n)).transposed()
    def dent(off, rr):
        e = ellipsoid((0, 0, 0), (rr[0], rr[1], s * 0.12))
        xf(e, Matrix.Translation(V(c) + a * off[0] + b * off[1]) @ q.to_4x4())
        merge(bm, e)
    dent((0, 0), (s * 0.5, s * 0.55))
    for j, x in enumerate((-0.33, -0.11, 0.11, 0.33)):
        L = (0.55, 0.7, 0.68, 0.5)[j]
        dent((x * s * 1.2, s * (0.55 + L * 0.5)), (s * 0.12, s * L * 0.5))
    dent((s * 0.7, -s * 0.1), (s * 0.3, s * 0.12))
    return bm


def golem(name, at, yaw=0.0):
    R = Rig(name, BONES, at, yaw)

    def P(pn, bone, bm, mat, ink=0.013, smooth_=True):
        return R.part(pn, bone, bm, mat, ink=ink, smooth=smooth_, sgrad=SG)

    rnd = random.Random(3)
    # --- torso: a lumpy barrel (skinned), belly, pecs slabs
    limb(R, "Torso", [(0.0, 0, 0.92), (0.0, 0, 1.08), (0.02, 0, 1.4), (0.06, 0, 1.78), (0.1, 0, 2.05), (0.16, 0, 2.16)],
         [(0.36, 0.3), (0.38, 0.32), (0.4, 0.33), (0.5, 0.38), (0.46, 0.33), (0.25, 0.2)], ["hips", "hips", "spine", "chest", "chest"], CLAY, ink=0.016, around=22, per_seg=4, sgrad=SG)
    P("Belly", "spine", ellipsoid((0.2, 0, 1.3), (0.24, 0.32, 0.28), lump=0.12, seed_=1), CLAY)
    P("Pecs", "chest", merge(ellipsoid((0.3, 0.2, 1.86), (0.2, 0.24, 0.2), lump=0.1, seed_=2), ellipsoid((0.3, -0.2, 1.86), (0.2, 0.24, 0.2), lump=0.1, seed_=3)), CLAY)
    P("Hump", "chest", ellipsoid((-0.1, 0, 2.02), (0.34, 0.5, 0.26), lump=0.16, seed_=4), CLAY)
    P("Shoulders", "chest", merge(ellipsoid((0.05, 0.56, 2.06), (0.26, 0.24, 0.22), lump=0.12, seed_=5), ellipsoid((0.05, -0.56, 2.06), (0.26, 0.24, 0.22), lump=0.12, seed_=6)), CLAY)
    P("Pelvis", "hips", ellipsoid((0.02, 0, 1.0), (0.34, 0.4, 0.2), lump=0.1, seed_=7), WET)
    # cracks: carved dark grooves running over the chest, belly and back (3D wedges on the surface)
    def crack_on(pn, bone, c, n, L, seed_, segs=6):
        rr = random.Random(seed_)
        n = V(n).normalized()
        a = n.cross(V((0, 0, 1)))
        a = a.normalized() if a.length > 1e-3 else V((0, 1, 0))
        b = n.cross(a).normalized()
        ang = rr.uniform(0, TAU)
        pts = [V(c)]
        d = a * math.cos(ang) + b * math.sin(ang)
        for k in range(segs):
            d = (d + (a * rr.uniform(-0.6, 0.6) + b * rr.uniform(-0.6, 0.6))).normalized()
            pts.append(pts[-1] + d * L / segs)
        bm = tube_bm(pts, [0.019 * (1 - 0.7 * k / segs) + 0.004 for k in range(segs + 1)], 4)
        if rr.random() < 0.7:
            q0 = pts[segs // 2]
            dd = (a * rr.uniform(-1, 1) + b * rr.uniform(-1, 1)).normalized()
            merge(bm, tube_bm([q0, q0 + dd * L * 0.25, q0 + dd * L * 0.45], [0.009, 0.006, 0.003], 4))
        return P(pn, bone, bm, CRACK, ink=0)
    crack_on("CrackChest", "chest", (0.46, 0.12, 1.92), (1, 0.3, 0.2), 0.36, 11)
    crack_on("CrackChest2", "chest", (0.42, -0.25, 1.7), (1, -0.5, 0), 0.3, 12)
    crack_on("CrackBelly", "spine", (0.43, 0.08, 1.3), (1, 0, 0), 0.3, 13)
    crack_on("CrackBack", "chest", (-0.38, 0.1, 1.9), (-1, 0, 0.4), 0.4, 14)
    crack_on("CrackShoulder", "chest", (0.1, -0.7, 2.18), (0, -0.6, 1), 0.28, 15)
    crack_on("CrackHump", "chest", (-0.15, 0.25, 2.27), (-0.2, 0.3, 1), 0.35, 16)
    crack_on("CrackSide", "spine", (0.0, 0.4, 1.4), (0, 1, 0), 0.34, 17)
    crack_on("CrackSide2", "spine", (0.0, -0.4, 1.45), (0, -1, 0), 0.34, 18)
    crack_on("CrackHead", "head", (0.4, 0.2, 2.5), (0.2, 0.4, 1), 0.22, 19)
    crack_on("CrackPelvis", "hips", (0.3, -0.2, 1.0), (1, -0.4, 0), 0.25, 20)
    crack_on("CrackShoulderL", "chest", (0.1, 0.7, 2.18), (0, 0.6, 1), 0.26, 21)
    # handprints + finger-drag smears pressed into the clay
    P("HandprintChest", "chest", handprint_bm((0.47, -0.1, 1.98), (1, -0.15, 0.25), 0.075, 0.3, 1), WET, ink=0)
    P("HandprintBelly", "spine", handprint_bm((0.43, 0.2, 1.4), (1, 0.4, 0), 0.07, -0.5, 2), WET, ink=0)
    P("HandprintBack", "chest", handprint_bm((-0.36, -0.22, 2.0), (-1, -0.3, 0.4), 0.075, 2.4, 3), WET, ink=0)
    P("HandprintHump", "chest", handprint_bm((-0.12, 0.3, 2.26), (-0.2, 0.4, 1), 0.08, 1.2, 4), WET, ink=0)
    sm = bmesh.new()
    for k in range(4):
        y = -0.3 + 0.07 * k
        merge(sm, tube_bm([(0.47, y, 1.62), (0.48, y - 0.02, 1.52), (0.46, y - 0.03, 1.42)], [0.012, 0.012, 0.006], 5))
    P("FingerDrags", "spine", sm, WET, ink=0)
    # straw tufts poking out of the joints + seams, clay drips, gouged chunks
    straw = bmesh.new()
    for k, (bp, d) in enumerate((((0.05, 0.66, 2.24), (0.1, 0.6, 1)), ((0.05, -0.66, 2.24), (0.1, -0.6, 1)), ((-0.3, 0.0, 2.2), (-0.8, 0, 0.5)),
                                 ((-0.3, 0.3, 1.55), (-1, 0.4, -0.2)))):
        merge(straw, tuft_bm(bp, d, 0.2, 0.012, 7, 0.7, seed_=20 + k, droop=0.1))
    P("Straw", "chest", straw, STRAW, ink=0.004)
    drips = bmesh.new()
    for k in range(6):
        x = rnd.uniform(-0.1, 0.3)
        y = rnd.uniform(-0.3, 0.3)
        z = 1.1 + rnd.uniform(-0.05, 0.05)
        merge(drips, tube_bm([(0.36 + 0.02 * k % 2, y, z), (0.37, y, z - 0.08), (0.36, y, z - 0.14)], [0.022, 0.018, 0.02], 6))
        merge(drips, ellipsoid((0.36, y, z - 0.15), 0.025))
    P("Drips", "hips", drips, WET, ink=0.005)
    P("Gouges", "chest", merge(ellipsoid((0.3, 0.42, 1.68), (0.06, 0.08, 0.07)), ellipsoid((-0.32, -0.3, 1.62), (0.06, 0.08, 0.07))), CAVITY, ink=0)
    # --- head: broad flat block sunk between the shoulders, brow + the forehead slab with EMET
    P("Head", "head", ellipsoid((0.38, 0, 2.3), (0.26, 0.34, 0.22), lump=0.08, seed_=30), CLAY, ink=0.013)
    P("Brow", "head", ellipsoid((0.56, 0, 2.3), (0.08, 0.32, 0.06), lump=0.1, seed_=31), CLAY, ink=0.009)
    Mslab = Matrix((FH_N, FH_U, FH_V)).transposed().to_4x4()
    slab = box_bm((0, 0, 0), (0.09, 0.68, 0.26))
    bmesh.ops.bevel(slab, geom=list(slab.edges), offset=0.03, segments=2, affect="EDGES")
    for v in slab.verts:
        v.co += V((rnd.uniform(-0.006, 0.006), rnd.uniform(-0.01, 0.01), rnd.uniform(-0.01, 0.01)))
    xf(slab, Matrix.Translation(FH_C) @ Mslab)
    P("ForeheadSlab", "head", slab, CLAY, ink=0.012)
    # carved grooves behind each letter (dark, wider) + the glowing letters
    letters = {}
    grooves = {}
    for g in ("aleph", "mem", "tav"):
        grooves[g] = P(f"Groove_{g}", "head", glyph_bm(g, 0.028, -0.012), CAVITY, ink=0)
        letters[g] = P(f"Letter_{g}", "head", glyph_bm(g, 0.018, 0.0), LETTER, ink=0.004)
    P("Sockets", "head", merge(ellipsoid((0.58, 0.13, 2.22), (0.05, 0.07, 0.045)), ellipsoid((0.58, -0.13, 2.22), (0.05, 0.07, 0.045))), CAVITY, ink=0)
    eyes = P("Eyes", "head", merge(ellipsoid((0.615, 0.13, 2.22), (0.02, 0.03, 0.018)), ellipsoid((0.615, -0.13, 2.22), (0.02, 0.03, 0.018))), EYE, ink=0)
    P("Nose", "head", ellipsoid((0.63, 0, 2.17), (0.05, 0.05, 0.06), lump=0.15, seed_=32), CLAY, ink=0.008)
    P("Mouth", "jaw", box_bm((0.6, 0, 2.08), (0.03, 0.22, 0.025), rot=(0, -10, 0)), CAVITY, ink=0.003)
    P("Jaw", "jaw", ellipsoid((0.5, 0, 2.06), (0.14, 0.26, 0.08), lump=0.1, seed_=33), CLAY, ink=0.01)
    P("Fingerdent", "head", merge(ellipsoid((0.4, 0.3, 2.42), (0.03, 0.025, 0.018)), ellipsoid((0.35, -0.3, 2.44), (0.03, 0.025, 0.018))), WET, ink=0)
    # --- arms: gorilla-long, lumpy, skinned; elbow straw; huge fists
    for s, y in (("L", 1), ("R", -1)):
        limb(R, f"Arm{s}", [(0.06, 0.5 * y, 2.08), (0.06, 0.6 * y, 2.05), (0.14, 0.74 * y, 1.45), (0.26, 0.78 * y, 0.85)], [0.2, 0.19, 0.16, 0.15],
             [f"uarm_{s}", f"uarm_{s}", f"farm_{s}"], CLAY, ink=0.013, around=14, per_seg=5, sgrad=SG)
        P(f"Bicep{s}", f"uarm_{s}", ellipsoid((0.1, 0.66 * y, 1.78), (0.16, 0.15, 0.22), lump=0.12, seed_=40 + y), CLAY)
        P(f"Forearm{s}", f"farm_{s}", ellipsoid((0.2, 0.77 * y, 1.18), (0.17, 0.16, 0.24), lump=0.12, seed_=42 + y), CLAY)
        P(f"Elbow{s}", f"farm_{s}", ellipsoid((0.08, 0.74 * y, 1.46), (0.1, 0.1, 0.1), lump=0.2, seed_=44 + y), WET, ink=0.008)
        P(f"ElbowStraw{s}", f"farm_{s}", tuft_bm((0.0, 0.76 * y, 1.48), (-1, 0.4 * y, 0.2), 0.16, 0.011, 6, 0.6, seed_=46 + y, droop=0.2), STRAW, ink=0.003)
        P(f"Fist{s}", f"hand_{s}", ellipsoid((0.3, 0.8 * y, 0.72), (0.2, 0.18, 0.19), lump=0.14, seed_=48 + y), CLAY)
        kn = bmesh.new()
        for j in range(4):
            merge(kn, ellipsoid((0.46, (0.8 + (-0.12 + 0.08 * j)) * y, 0.7 + 0.02 * (j % 2)), (0.055, 0.045, 0.06), lump=0.1, seed_=j))
        merge(kn, ellipsoid((0.38, (0.8 - 0.17) * y, 0.78), (0.07, 0.05, 0.05), rot=(0, 0, 30 * y)))
        P(f"Knuckles{s}", f"hand_{s}", kn, CLAY, ink=0.007)
        P(f"FistCrack{s}", f"hand_{s}", tube_bm([(0.45, 0.83 * y, 0.84), (0.42, 0.86 * y, 0.74), (0.44, 0.84 * y, 0.62)], [0.01, 0.009, 0.004], 4), CRACK, ink=0)
        P(f"FistPrint{s}", f"hand_{s}", handprint_bm((0.27, 0.97 * y, 0.74), (0, y, 0.1), 0.05, 1.0, 5 + (y > 0)), WET, ink=0)
    # --- legs: short pillars, knee straw, slab feet with toe lumps
    for s, y in (("L", 1), ("R", -1)):
        limb(R, f"Leg{s}", [(0.0, 0.28 * y, 1.12), (0.0, 0.3 * y, 1.02), (0.06, 0.32 * y, 0.56), (0.0, 0.32 * y, 0.16)], [0.22, 0.22, 0.18, 0.17],
             [f"thigh_{s}", f"thigh_{s}", f"shin_{s}"], CLAY, ink=0.013, around=14, per_seg=5, sgrad=SG)
        P(f"Knee{s}", f"shin_{s}", ellipsoid((0.16, 0.32 * y, 0.58), (0.1, 0.13, 0.12), lump=0.2, seed_=50 + y), WET, ink=0.008)
        P(f"KneeStraw{s}", f"shin_{s}", tuft_bm((0.2, 0.36 * y, 0.62), (0.6, 0.5 * y, 0.4), 0.13, 0.01, 5, 0.6, seed_=52 + y, droop=0.2), STRAW, ink=0.003)
        P(f"Foot{s}", f"foot_{s}", ellipsoid((0.1, 0.32 * y, 0.08), (0.28, 0.2, 0.09), lump=0.1, seed_=54 + y), CLAY, ink=0.011)
        toes = bmesh.new()
        for j in range(3):
            merge(toes, ellipsoid((0.36, (0.32 + (-0.1 + 0.1 * j)) * y, 0.06), (0.07, 0.055, 0.055), lump=0.1, seed_=j))
        P(f"Toes{s}", f"foot_{s}", toes, CLAY, ink=0.007)
    R.letters = letters
    R.eyes = eyes
    body = [o for o in R.parts]
    R.drive("dry")
    R.drive("erode", parts=[o for o in body if not o.name.endswith(("Letter_aleph", "Groove_aleph"))])
    drive_as(R, "dimA", "dim", [letters["aleph"]])
    drive_as(R, "dimB", "dim", [letters["mem"], letters["tav"], eyes])
    drive_as(R, "glowA", "boost", [letters["aleph"]])
    drive_as(R, "glowB", "boost", [letters["mem"], letters["tav"], eyes])
    drive_as(R, "erodeA", "erode", [letters["aleph"], grooves["aleph"]])
    shadow_blob(R, (0.95, 0.75))
    return R


# ------------------------------------------------------------------ clips
FEET = {"L": V((0.06, 0.33, 0.16)), "R": V((-0.06, -0.33, 0.16))}
HANDS = {"L": V((0.3, 0.8, 0.85)), "R": V((0.3, -0.8, 0.85))}
STANCE = {"hips@": (0, 0, -0.05), "hips": (0, 4, 0), "spine": (0, 6, 0), "chest": (0, 10, 0), "neck": (0, -6, 0), "head": (0, -10, 0)}
RIG = [None]


def ik_feet(p, tg, yaw_deg=0.0):
    Rz = Matrix.Rotation(math.radians(yaw_deg), 3, "Z")
    return legs_ik(RIG[0], p, {k: Rz @ V(v) for k, v in tg.items()}, pole=Rz @ V((1, 0, 0)))


def ik_hands(p, tg):
    for s, t_ in tg.items():
        y = 1 if s == "L" else -1
        RIG[0].ik2(p, f"uarm_{s}", f"farm_{s}", f"hand_{s}", V(t_), V((-0.6, 0.6 * y, -0.2)))
    return p


def arm_hang(p, s, swing=0.0, out=0.0):
    p = dict(p)
    p[f"uarm_{s}"] = tuple(a + b for a, b in zip(_vec(p.get(f"uarm_{s}", (0, 0, 0))), (out, -swing, 0)))
    p[f"farm_{s}"] = tuple(a + b for a, b in zip(_vec(p.get(f"farm_{s}", (0, 0, 0))), (0, -abs(swing) * 0.4 - 8, 0)))
    return p


def glow_pulse(t, N):
    return 0.15 + 0.15 * wave(t, N / 2)


def idle(t):
    N = 72
    b = wave(t, N)
    p = padd(STANCE, {"chest": (0, -2.5 * b, 1.5 * wave(t, N, 0.25)), "chest%": (0.02 * b, 0.025 * b, 0.015 * b), "spine": (0, -1.5 * b, 0),
                      "hips@": (0.006 * wave(t, N, 0.25), 0.01 * wave(t, N, 0.5), -0.012 * b), "clav_L": (3 * b, 0, 0), "clav_R": (-3 * b, 0, 0),
                      "neck": (0, 1.5 * b, 6 * wave(t, N, 0.1)), "head": (3 * wave(t, N, 0.3), 2 * wave(t, N, 0.0), 10 * wave(t, N, 0.1)), "jaw": (0, 2 + 2 * b, 0)})
    p = arm_hang(p, "L", 3 * wave(t, N, 0.12), 8)
    p = arm_hang(p, "R", 3 * wave(t, N, 0.14), -8)
    p["!glowA"] = p["!glowB"] = glow_pulse(t, N)
    return ik_feet(p, FEET)


def roam(t):
    N, per = 96, 48
    a = TAU * t / per
    gL = gait(t, per, 0.0, 0.42, 0.12, 0.62)
    gR = gait(t, per, 0.5, 0.42, 0.12, 0.62)
    look = wave(t, N)
    p = padd(STANCE, {"hips@": (0, 0, -0.07 - 0.03 * math.cos(2 * a)), "hips": (5 * math.sin(a), 6, 7 * math.sin(a)), "spine": (0, 2, 0),
                      "chest": (-4 * math.sin(a), 8, -9 * math.sin(a)), "neck": (0, 0, 10 * look), "head": (0, -6, 10 * look),
                      "root": (0, 0, 6 * wave(t, N, 0.25))})
    p = arm_hang(p, "L", -18 * math.sin(a), 10)
    p = arm_hang(p, "R", 18 * math.sin(a), -10)
    p["!glowA"] = p["!glowB"] = glow_pulse(t, N)
    tg = {"L": FEET["L"] + V((gL[0], 0, gL[1])), "R": FEET["R"] + V((gR[0], 0, gR[1]))}
    return ik_feet(p, tg, yaw_deg=6 * wave(t, N, 0.25))


def move(t):
    per = 36
    a = TAU * t / per
    gL = gait(t, per, 0.0, 0.7, 0.16, 0.58)
    gR = gait(t, per, 0.5, 0.7, 0.16, 0.58)
    p = padd(STANCE, {"root@": (0.05, 0, 0), "hips@": (0.03, 0, -0.08 - 0.045 * math.cos(2 * a)), "hips": (5 * math.sin(a), 12, 9 * math.sin(a)),
                      "spine": (0, 6, 0), "chest": (-4 * math.sin(a), 14 + 2 * math.cos(2 * a), -12 * math.sin(a)), "neck": (0, -8, 0), "head": (0, -8 + 3 * math.cos(2 * a), 0)})
    p = arm_hang(p, "L", -34 * math.sin(a), 12)
    p = arm_hang(p, "R", 34 * math.sin(a), -12)
    p["!glowA"] = p["!glowB"] = 0.3
    tg = {"L": FEET["L"] + V((0.06 + gL[0], 0, gL[1])), "R": FEET["R"] + V((0.1 + gR[0], 0, gR[1]))}
    return ik_feet(p, tg)


F_SLAM = 25
SLAM_X = 1.1


def fist_path(t, s):
    y = 1 if s == "L" else -1
    rest = HANDS[s]
    over = V((0.0, 0.34 * y, 3.0))
    slam = V((SLAM_X, 0.3 * y, 0.32))
    u1 = smooth((t - 1) / 16)
    if t <= 22:
        p_ = rest.lerp(over, u1)
        p_ += V((0, 0, 0.03 * math.sin(t * 2.6) * (1 if 18 <= t <= 22 else 0)))
        return p_
    if t <= F_SLAM:   # a forward arc down to the ground
        u = EASE["in"](clamp((t - 22) / (F_SLAM - 22)))
        c = V((0.15, 0.32 * y, 1.4))
        a0 = math.atan2(over.z - c.z, over.x - c.x)
        a1 = math.atan2(slam.z - c.z, slam.x - c.x)
        r0 = (over - c).length
        r1 = (slam - c).length
        ang = a0 + (a1 - a0) * u
        r = r0 + (r1 - r0) * u
        return V((c.x + math.cos(ang) * r, 0.32 * y, c.z + math.sin(ang) * r))
    stay = smooth((t - 32) / 14)
    pull = slam + V((0, 0, 0.05 * math.sin(math.pi * clamp((t - 30) / 6))))
    return pull.lerp(rest, stay)


def attack(t):
    up_ = smooth((t - 1) / 16) * (1 - EASE["in"](clamp((t - 21) / 4)))
    sl = EASE["in"](clamp((t - 21) / 4)) * (1 - smooth((t - 34) / 18))
    p = padd(STANCE, {"hips@": (-0.06 * up_ + 0.12 * sl, 0, 0.06 * up_ - 0.42 * sl), "hips": (0, -6 * up_ + 22 * sl, 0), "spine": (0, -8 * up_ + 14 * sl, 0),
                      "chest": (0, -16 * up_ + 30 * sl, 0), "chest%": (0.04 * up_, 0.03 * up_, 0.03 * up_), "neck": (0, -6 * up_ - 10 * sl, 0),
                      "head": (0, -10 * up_ - 18 * sl, 0), "jaw": (0, 10 * up_ + 14 * sl, 0)})
    if 18 <= t <= 22:
        p = padd(p, {"chest": (0.8 * math.sin(t * 2.9), 0, 0)})
    hit = math.exp(-((t - F_SLAM - 1) / 2.0) ** 2)
    p = padd(p, {"chest": (0, 6 * hit, 0), "hips@": (0, 0, -0.04 * hit)})
    p = ik_hands(p, {s: fist_path(t, s) for s in ("L", "R")})
    p["!glowA"] = p["!glowB"] = 0.2 + 0.7 * up_ + 0.5 * hit
    st = smooth((t - 18) / 6)
    tg = {"L": FEET["L"] + V((0.3 * st - 0.3 * smooth((t - 44) / 12), 0, 0.08 * math.sin(math.pi * clamp((t - 18) / 6)) + 0.06 * math.sin(math.pi * clamp((t - 44) / 12)))),
          "R": FEET["R"]}
    return ik_feet(p, tg)


F_SCR0, F_SCR1 = 10, 18


def death(t):
    hit = math.exp(-((t - 4) / 2.5) ** 2)
    scr = smooth((t - F_SCR0) / 2) * (1 - smooth((t - F_SCR1 - 2) / 4))
    p = padd(STANCE, {"root@": (-0.05 * smooth((t - 2) / 4), 0, 0), "chest": (0, -10 * hit, 4 * hit), "head": (0, -20 * hit - 8 * scr, 6 * scr * math.sin(t * 2.0)),
                      "neck": (0, -8 * hit, 0), "jaw": (0, 14 * hit + 10 * scr, 0)})
    # the lock-up: it reaches its right hand toward its brow and freezes there, a stiff tremor, then sags a hair
    rch = smooth((t - 16) / 12)
    p = padd(p, {"chest": (0, -6 * rch, -8 * rch), "spine": (0, -4 * rch, 0), "head": (0, -10 * rch, 10 * rch)})
    if t > 30:
        p = padd(p, {"chest": (0.6 * math.sin(t * 3.1) * (1 - smooth((t - 46) / 6)), 0, 0)})
    hands = {"L": HANDS["L"].lerp(V((0.5, 0.75, 1.1)), smooth((t - 8) / 14)), "R": HANDS["R"].lerp(V((0.95, -0.25, 2.25)), rch)}
    p = ik_hands(p, hands)
    p["!glowA"] = 0.5 * scr
    p["!glowB"] = 0.25 + 0.6 * math.exp(-((t - 22) / 2.0) ** 2) * (0.5 + 0.5 * math.sin(t * 3.3))
    # the remaining letters gutter: flicker then out by 40
    fl = smooth((t - 20) / 20)
    flick = 0.0
    if 20 <= t <= 40:
        flick = 0.5 * (1 if (int(t) % 3 == 0) else 0) * (1 - fl)
    p["!dimA"] = smooth((t - F_SCR1) / 3)
    p["!dimB"] = clamp(fl - flick)
    p["!erodeA"] = 1.02 * smooth((t - 22) / 8)
    p["!dry"] = 1.06 * smooth((t - 34) / 20)
    p["!erode"] = 1.02 * smooth((t - 56) / 26)
    p["shadow%"] = (-0.3 * smooth((t - 60) / 20), -0.3 * smooth((t - 60) / 20), 0)
    return ik_feet(p, FEET)


# ------------------------------------------------------------------ FX helpers
def mk_puff(name, mat, seed_):
    ob = mesh_obj(name, lumpy(1.0, 0.22, 2, seed_=seed_), mat, smooth=True)
    tn.add_ink(ob, M_PUFF_INK, 0.035)
    return ob


def travel_puff(name, mat, p0, vel, f0, life, s0, s1, drag=0.9, rise=0.0, seed_=0, every=2):
    ob = mk_puff(name, mat, seed_)
    hidden_until(ob, f0)
    pos = V(p0)
    v = V(vel)
    for f in range(f0, f0 + life + 1):
        u = (f - f0) / life
        if (f - f0) % every == 0 or f == f0 + life:
            sc = s0 + (s1 - s0) * (1 - (1 - u) ** 2)
            tn.key(ob, f, loc=pos.copy(), scale=sc)
        pos += v / FPS
        v *= drag
        v.z += rise / FPS
    tn.key(ob, 1, erode=0.0)
    tn.key(ob, f0 + int(life * 0.58), erode=0.0)
    tn.key(ob, f0 + life, erode=1.02)
    tn.key(ob, f0 + life + 1, scale=0.0)
    return ob


def drop_piece(name, bm, mat, start, land, f0, rnd, ink=0.006, stay=True, spin=1.0, T=None, r_end=None):
    ob = mesh_obj(name, bm, mat, smooth=True, ink=ink)
    ob.rotation_mode = "XYZ"
    hidden_until(ob, f0)
    T = T or rnd.randint(8, 12)
    r0 = V((rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-1, 1))) * spin
    r1 = V((rnd.uniform(-0.3, 0.3), rnd.uniform(-0.3, 0.3), rnd.uniform(0, TAU)))
    if r_end is not None:
        r1 = V(r_end)
    for k in range(T + 1):
        u = k / T
        pos = V(start).lerp(V(land), u)
        pos.z = start.z + (land.z - start.z) * u * u
        tn.key(ob, f0 + k, loc=pos, rot=Euler(r0.lerp(r1, u)), scale=1.0)
    tn.key(ob, f0 + T + 2, loc=V(land) + V((0, 0, 0.03)), rot=Euler(r1 + V((0.1, 0.05, 0))))
    tn.key(ob, f0 + T + 4, loc=V(land), rot=Euler(r1))
    if not stay:
        tn.key(ob, f0 + T + 6, erode=0.0)
        tn.key(ob, f0 + T + 16, erode=1.02)
        tn.key(ob, f0 + T + 17, scale=0.0)
    return ob


def chunk_bm(rnd, s):
    bm = lumpy(1.0, 0.3, 1, seed_=rnd.randint(0, 999))
    xf(bm, Matrix.Diagonal((s * rnd.uniform(0.8, 1.3), s * rnd.uniform(0.8, 1.2), s * rnd.uniform(0.55, 0.9), 1.0)))
    return bm


def slab_bm(rnd, w, h, t):
    bm = box_bm((0, 0, 0), (w, t, h))
    bmesh.ops.bevel(bm, geom=list(bm.edges), offset=0.02, segments=1, affect="EDGES")
    for v in bm.verts:
        v.co += V((rnd.uniform(-0.02, 0.02), rnd.uniform(-0.01, 0.01), rnd.uniform(-0.02, 0.02)))
    return bm


# ------------------------------------------------------------------ stations
GX = 7.5
YAW = math.radians(-35)
ORIG = {"Idle": V((0, 0, 0)), "Roam": V((GX, 0, 0)), "Move": V((2 * GX, 0, 0)), "Attack": V((3 * GX, 0, 0)), "Death": V((GX * 0.5, -8.0, 0))}
END = 96
FR12 = lambda a, b: [int(round(a + (b - a) * k / 11)) for k in range(12)]  # noqa: E731
SHOTS = {}


def new_rig(st):
    R_ = golem(f"GOL_{st}_Rig", ORIG[st], YAW)
    if RIG[0] is None:
        RIG[0] = R_
    return R_


def L_(O, v):
    return LW(O, YAW, v)


def with_rig(R_, fn):
    def g(t):
        prev = RIG[0]
        RIG[0] = R_
        p = fn(t)
        RIG[0] = prev
        return p
    return g


def foot_world(R_, p, s):
    return bone_pt(R_, p, f"foot_{s}", (0.15, 0.32 * (1 if s == "L" else -1), 0.02))


# ---- Idle
station("Idle")
O = ORIG["Idle"]
RI = new_rig("Idle")
RI.clip("golem_idle", 72, with_rig(RI, idle), loop=True, f0=0)
fx_space("GOL_Idle_Space", O, YAW)
rnd = random.Random(2)
for j in range(6):                      # clay crumbs trickle off the shoulders
    f0 = 4 + 12 * j
    RIG[0] = RI
    st_ = bone_pt(RI, idle(f0), "chest", (0.1, rnd.choice((0.6, -0.6)), 2.2))
    drop_piece(f"GOL_Idle_Crumb{j}", chunk_bm(rnd, 0.03), CLAY, st_, V((st_.x + rnd.uniform(0, 0.2), st_.y + rnd.uniform(-0.1, 0.1), 0.02)), f0, rnd, stay=False, T=14)
RIG[0] = RI
label("Idle", "IDLE  EMET glowing", O + V((0, -2.0, 0.05)))
SHOTS["Idle"] = (O + V((0.1, 0, 1.25)), 4.6, FR12(1, 67), "Idle")
SHOTS["Head"] = (L_(O, (0.55, 0, 2.35)), 1.1, [1, 18, 36, 54], "Idle")
SHOTS["GameIdle"] = (O + V((0.3, 0, 1.0)), 10.0, [1, 40], "Idle")

# ---- Roam
station("Roam")
O = ORIG["Roam"]
RR = new_rig("Roam")
RR.clip("golem_roam", 96, with_rig(RR, roam), loop=True, f0=0)
fx_space("GOL_Roam_Space", O, YAW)
for k, s in ((0, "L"), (24, "R"), (48, "L"), (72, "R")):    # dust at each footfall (gait stance starts)
    f0 = k + 2
    RIG[0] = RR
    fp = foot_world(RR, roam(f0), s)
    puffs(f"GOL_Roam_Step{k}", V((fp.x, fp.y, 0.0)), f0, 5, M_DUST, r=0.3, size=(0.05, 0.08), life=(14, 18), rise=0.08, ink_mat=M_PUFF_INK, spread_z=(0.0, 0.25))
RIG[0] = RI
label("Roam", "ROAM  heavy stomp", O + V((0, -2.0, 0.05)))
SHOTS["Roam"] = (O + V((0.0, 0, 1.25)), 4.6, FR12(1, 89), "Roam")

# ---- Move
station("Move")
O = ORIG["Move"]
RM = new_rig("Move")
RM.clip("golem_move", 36, with_rig(RM, move), loop=True, f0=0)
fx_space("GOL_Move_Space", O, YAW)
for k in range(0, END - 6, 18):
    s = "L" if (k // 18) % 2 == 0 else "R"
    puffs(f"GOL_Move_Step{k:03d}_", V((0.2, 0.33 * (1 if s == "L" else -1), 0.0)), k + 2, 4, M_DUST, r=0.28, size=(0.05, 0.08), life=(12, 16), rise=0.08,
          dirv=V((-1, 0, 0.2)), ink_mat=M_PUFF_INK, spread_z=(0.0, 0.3))
label("Move", "MOVE  lumbering stride", O + V((0, -2.0, 0.05)))
SHOTS["Move"] = (O + V((0.1, 0, 1.2)), 4.6, FR12(0, 33), "Move")

# ---- Attack (two-fist smash)
station("Attack")
O = ORIG["Attack"]
RA = new_rig("Attack")
RA.clip("golem_attack", 63, with_rig(RA, attack), f0=0)
PL = L_(O, (2.15, 0.0, 0))
proot, parm = player(f"{PFX}_Attack_Player", PL, LW(V((0, 0, 0)), YAW, (-1, 0, 0)))
fx_space("GOL_Attack_Space", O, YAW)
RIG[0] = RA
IMP = V((SLAM_X + 0.15, 0, 0.0))
fwd = LW(V((0, 0, 0)), YAW, (1, 0, 0))
tn.key(proot, F_SLAM, loc=PL, scale=1.0)
tn.key(proot, F_SLAM + 1, loc=PL + fwd * 0.12 + V((0, 0, 0.12)), scale=(1.08, 1.08, 0.88))
tn.set_interp(proot, F_SLAM + 1, "EXPO", "EASE_OUT")
tn.key(proot, F_SLAM + 5, loc=PL + fwd * 0.3, scale=1.0)
tn.key(proot, F_SLAM + 20, loc=PL + fwd * 0.32, scale=1.0)
flash("GOL_Attack_Flash", IMP + V((0, 0, 0.25)), F_SLAM, 0.09, 3)
for j, y in enumerate((0.32, -0.32)):
    crescent_slash(f"GOL_Attack_Arc{j}", V((0.15, y, 1.4)), Euler((math.radians(90), 0, 0)), 1.62, -math.radians(122), 0.2, 0.05, F_SLAM - 3, grow=3, hold=0, shrink=6,
                   mat=M_IMPACT, ink_mat=M_IMPACT_INK, a0=math.radians(92))
speed_lines("GOL_Attack_Speed", lambda f: bone_pt(RA, attack(f), "hand_L", (0.3, 0.8, 0.72)), F_SLAM - 3, F_SLAM, V((0.6, 0, -1)), M_STREAK, per=1, L=(0.5, 0.8),
            zs=(-0.1, 0.1), spread=0.3, life=4)
rnd = random.Random(19)
for k in range(14):                     # earth slabs heave up round the impact, tilt out, then settle back down
    a = k / 14 * TAU + rnd.uniform(-0.15, 0.15)
    rr = rnd.uniform(0.5, 0.95)
    c = IMP + V((math.cos(a) * rr, math.sin(a) * rr, 0.0))
    ob = mesh_obj(f"GOL_Attack_Slab{k}", slab_bm(rnd, rnd.uniform(0.32, 0.5), rnd.uniform(0.28, 0.46), rnd.uniform(0.1, 0.16)), EARTH, smooth=False, ink=0.009)
    ob.rotation_mode = "XYZ"
    tilt = rnd.uniform(0.35, 0.7)
    rot_up = Euler((0, -tilt, a))
    rot_dn = Euler((0, -tilt * 0.35, a))
    f0 = F_SLAM + int(rr * 4)
    hidden_until(ob, f0)
    tn.key(ob, f0, loc=c - V((0, 0, 0.2)), rot=rot_up, scale=1.0)
    tn.set_interp(ob, f0, "BACK", "EASE_OUT")
    tn.key(ob, f0 + 4, loc=c + V((0, 0, 0.06)), rot=rot_up)
    tn.key(ob, f0 + 18, loc=c + V((0, 0, 0.0)), rot=rot_up)
    tn.key(ob, f0 + 30, loc=c - V((0, 0, 0.12)), rot=rot_dn, erode=0.0)
    tn.key(ob, 63 + 10, loc=c - V((0, 0, 0.2)), rot=rot_dn, erode=1.02)
    tn.key(ob, 63 + 11, scale=0.0)
shards("GOL_Attack_Debris", IMP + V((0, 0, 0.1)), F_SLAM, 16, [EARTH, CLAY, M_DUST], speed=(1.6, 3.4), up=(1.2, 2.8), life=(12, 18), L=0.09, W=0.045, grav=8.0)
puffs("GOL_Attack_Dust", IMP, F_SLAM, 14, M_DUST, r=1.0, size=(0.09, 0.15), life=(20, 28), rise=0.2, ink_mat=M_PUFF_INK, spread_z=(0.0, 0.35))
puffs("GOL_Attack_DustUp", IMP + V((0, 0, 0.2)), F_SLAM + 2, 6, M_DUST, r=0.35, size=(0.08, 0.13), life=(18, 24), rise=0.6, ink_mat=M_PUFF_INK, spread_z=(0.4, 1.0))
for j in range(8):                      # crumbs falling off the fists as they pull out
    f0 = 32 + 2 * j
    s = "L" if j % 2 else "R"
    stp = bone_pt(RA, attack(f0), f"hand_{s}", (0.3, 0.8 * (1 if s == "L" else -1), 0.72))
    drop_piece(f"GOL_Attack_Crumb{j}", chunk_bm(rnd, 0.04), EARTH, stp, V((stp.x + rnd.uniform(-0.1, 0.1), stp.y + rnd.uniform(-0.1, 0.1), 0.03)), f0, rnd, stay=False, T=10)
RIG[0] = RI
label("Attack", "ATTACK  two-fist smash", O + V((0.9, -2.3, 0.05)))
SHOTS["Attack"] = (L_(O, (0.9, 0, 1.2)), 5.0, [1, 8, 14, 18, 21, 23, 24, 25, 27, 30, 38, 52], "Attack")
SHOTS["AttackClose"] = (L_(O, (1.2, 0, 0.4)), 2.8, [22, 23, 24, 25, 26, 27, 28, 30, 33, 36, 42, 50], "Attack")
SHOTS["GameAttack"] = (L_(O, (0.9, 0, 0.8)), 10.0, [16, 24, 27, 36], "Attack")

# ---- Death (aleph scratched out -> MET; glow gutters; locks up; crumbles to dry clay)
station("Death")
O = ORIG["Death"]
RD = new_rig("Death")
RD.clip("golem_death", 95, with_rig(RD, death), f0=0)
fx_space("GOL_Death_Space", O, YAW)
RIG[0] = RD
rnd = random.Random(29)
# three gouges carved across the aleph, each with a spark stream at its moving tip (bone-parented to the head)
gouges = [((0.95, 0.92), (0.05, 0.1)), ((0.98, 0.55), (0.1, 0.35)), ((0.7, 0.98), (0.3, 0.02))]
for j, ((x0, y0), (x1, y1)) in enumerate(gouges):
    f0 = F_SCR0 + 2 * j
    pts = [glyph_pt("aleph", x0 + (x1 - x0) * u, y0 + (y1 - y0) * u, 0.008) for u in [k / 10 for k in range(11)]]
    bm = tube_bm(pts, [0.014] * len(pts), 5)
    g = mesh_obj(f"GOL_Death_Gouge{j}", bm, M_GOUGE, smooth=False, parent=RD.arm)
    xf_off = RD.heads["head"]
    g.parent_type = "BONE"
    g.parent_bone = "head"
    for v in g.data.vertices:
        v.co -= xf_off
    g.location = (0, -0.05, 0)
    hidden_until(g, f0)
    tn.key(g, f0, scale=1.0, reach=0.0)
    tn.key(g, f0 + 4, reach=1.01)
    for f in range(f0, f0 + 5):
        u = (f - f0) / 4
        pc = death(f)
        tip = bone_pt(RD, pc, "head", glyph_pt("aleph", x0 + (x1 - x0) * u, y0 + (y1 - y0) * u, 0.02))
        shards(f"GOL_Death_Spark{j}{f}_", tip, f, 3, [M_SPARK], speed=(1.2, 2.6), up=(0.4, 1.6), life=(5, 8), L=0.05, W=0.01, grav=4.0, ink=0)
    flash(f"GOL_Death_ScrFlash{j}", bone_pt(RD, death(f0), "head", glyph_pt("aleph", x0, y0, 0.03)), f0, 0.04, 2)
for j in range(9):                      # the aleph crumbles off in clay chips
    f0 = F_SCR1 + 3 + j
    pc = death(f0)
    st_ = bone_pt(RD, pc, "head", glyph_pt("aleph", rnd.uniform(0.1, 0.9), rnd.uniform(0.1, 0.9), 0.02))
    drop_piece(f"GOL_Death_Chip{j}", chunk_bm(rnd, 0.03), CLAY if j % 2 else WET, st_, V((st_.x + rnd.uniform(0.1, 0.5), st_.y + rnd.uniform(0.0, 0.4), 0.02)), f0, rnd, stay=True, T=14)
# the crumble: dry clay chunks fall from the body, top first, into a pile; the forehead slab (MET) lands on top
pile_c = V((0.25, 0, 0))
order = [("head", (0.4, 0, 2.3), 0.12, 4), ("chest", (0.06, 0.55, 2.0), 0.14, 6), ("chest", (0.06, -0.55, 2.0), 0.14, 6), ("chest", (0.1, 0, 1.8), 0.16, 6),
         ("uarm_L", (0.1, 0.66, 1.75), 0.12, 3), ("uarm_R", (0.1, -0.66, 1.75), 0.12, 3), ("farm_R", (0.2, -0.77, 1.2), 0.12, 3), ("farm_L", (0.2, 0.77, 1.2), 0.12, 3),
         ("hand_L", (0.3, 0.8, 0.72), 0.14, 2), ("hand_R", (0.3, -0.8, 0.72), 0.14, 2), ("spine", (0.1, 0, 1.35), 0.17, 5), ("hips", (0.0, 0, 1.0), 0.17, 4),
         ("thigh_L", (0.02, 0.3, 0.8), 0.13, 2), ("thigh_R", (0.02, -0.3, 0.8), 0.13, 2), ("shin_L", (0.05, 0.32, 0.35), 0.13, 2), ("shin_R", (0.05, -0.32, 0.35), 0.13, 2)]
k = 0
for bn, co, s, n in order:
    z = co[2]
    f_base = 56 + int((2.4 - z) * 9)
    for j in range(n):
        f0 = f_base + rnd.randint(0, 5)
        pc = death(f0)
        st_ = bone_pt(RD, pc, bn, V(co) + V((rnd.uniform(-0.1, 0.1), rnd.uniform(-0.12, 0.12), rnd.uniform(-0.1, 0.1))))
        land = V((pile_c.x + rnd.uniform(-0.7, 0.7), pile_c.y + rnd.uniform(-0.75, 0.75), 0.0))
        land.z = 0.04 + 0.22 * max(0.0, 1 - (V((land.x - pile_c.x, land.y, 0)).length / 0.8)) * rnd.uniform(0.4, 1.0)
        drop_piece(f"GOL_Death_Chunk{k:02d}", chunk_bm(rnd, s * rnd.uniform(0.7, 1.1)), CLAY, st_, land, f0, rnd, ink=0.008, T=rnd.randint(9, 13))
        k += 1
for o in bpy.data.objects:              # the chunks are dry clay: they carry the 'dry' look fully
    if o.name.startswith("GOL_Death_Chunk"):
        o["dry"] = 1.06
# the forehead slab, dark MET still carved in it, drops onto the top of the pile
fs = bmesh.new()
sl = box_bm((0, 0, 0), (0.09, 0.68, 0.26))
bmesh.ops.bevel(sl, geom=list(sl.edges), offset=0.03, segments=2, affect="EDGES")
merge(fs, sl)
slab_o = drop_piece("GOL_Death_Forehead", fs, CLAY, bone_pt(RD, death(74), "head", FH_C), V((pile_c.x + 0.25, -0.05, 0.3)), 74, rnd, ink=0.01, T=12, spin=0.4,
                    r_end=(0, -math.radians(80), math.radians(15)))
slab_o["dry"] = 1.06
for g in ("mem", "tav"):
    gb = glyph_bm(g, 0.018, 0.0)
    xf(gb, Matrix.Translation(-FH_C))
    xf(gb, Matrix((FH_N, FH_U, FH_V)).transposed().inverted().to_4x4())
    lo = mesh_obj(f"GOL_Death_SlabLetter_{g}", gb, CAVITY, smooth=True, parent=slab_o, ink=0)
for j in range(5):                      # dry dust billows as it collapses
    puffs(f"GOL_Death_Dust{j}", pile_c + V((0, 0, 0.3 + 0.35 * j)), 58 + 5 * j, 7, M_DRYDUST, r=0.7, size=(0.08, 0.14), life=(20, 28), rise=0.25, ink_mat=M_PUFF_INK, spread_z=(-0.2, 0.4))
for j in range(8):
    travel_puff(f"GOL_Death_Linger{j}", M_DRYDUST, pile_c + V((rnd.uniform(-0.6, 0.6), rnd.uniform(-0.6, 0.6), 0.1)), V((0, 0, 0.2)), 76 + 2 * j, 18, 0.05, 0.1, drag=0.95, seed_=60 + j)
straw = bmesh.new()
merge(straw, tuft_bm((0, 0, 0), (1, 0.3, 0.2), 0.22, 0.012, 8, 0.9, seed_=70, droop=0.0))
drop_piece("GOL_Death_Straw", straw, STRAW, bone_pt(RD, death(66), "chest", (0.05, 0.66, 2.24)), V((pile_c.x - 0.3, 0.4, 0.12)), 66, rnd, ink=0.003, T=16, spin=0.5)
RIG[0] = RI
label("Death", "DEATH  EMET -> MET, crumbles", O + V((0.0, -2.4, 0.05)))
SHOTS["Death"] = (L_(O, (0.2, 0, 1.2)), 5.0, [1, 6, 10, 14, 18, 24, 32, 44, 56, 64, 74, 95], "Death")
SHOTS["DeathLetters"] = (L_(O, (0.6, 0, 2.3)), 1.2, [1, 9, 11, 13, 15, 17, 19, 22, 26, 30, 36, 44], "Death")
SHOTS["GameDeath"] = (L_(O, (0.2, 0, 0.7)), 10.0, [8, 30, 64, 95], "Death")

# ---- the extra Pantheon Trials clips (slam, shockwave, summon, roar, hit, spawn): their own stations
_extra = os.path.join(HERE, "scripts", "clips_extra.py")
exec(compile(open(_extra, encoding="utf-8").read(), _extra, "exec"), globals())  # noqa: S102

finish(V((1.5 * GX, 0.0, 0)), SHOTS, END)
