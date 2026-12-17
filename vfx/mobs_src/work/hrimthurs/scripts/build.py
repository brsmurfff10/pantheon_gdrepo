"""HRIMTHURS -- Pantheon Online zone boss (Frostveil, the Drowned Glacier; level 55), built in the Myth ARPG toon mob
style. A frost jotun woken by the long winter: ~3.4 m, hugely hunched, a barrel chest under a mountain of trapezius,
gorilla-long arms with Popeye forearms, short tree-trunk legs on broad bare feet. Pale blue-grey frost skin with
whiter rime patches; a big head thrust forward: a heavy brow hung with ICICLE BROWS, deep sockets with glowing
pale-cyan eyes, a bulbous nose, a jutting underbite with two up-curving tusks, a long RIME BEARD of hanging icicles,
swept-back ice-spike hair. Glacier-blue ICE CRYSTAL clusters grow out of both shoulders and down the hump of the back.
A shaggy dark fur mantle round the shoulders, fur leg wraps, a ragged fur loincloth on an iron-plated belt; iron bands
on both upper arms and wrists. In the RIGHT hand (every clip) a massive pine-trunk club bound in iron, its head
encrusted in a chunk of glacier ice bristling with crystals. Faces +X.

  blender -b --factory-startup -P scripts/build.py      (saves hrimthurs_toon.blend)
  blender -b hrimthurs_toon.blend -P scripts/render_sheets.py -- <out_dir> [size] [Shot,...]
  blender hrimthurs_toon.blend -P scripts/view.py        (GUI: camera view, rendered, playing)

Animation: v2 kit (mob_lib ANIMATION KIT v2): pose-to-pose Keys (PCHIP spacing, holds), per-bone succession,
soft-IK planted feet with heel roll / toe peel, dual-quaternion skinned torso + limbs; the club is held by grip IK
(fist on a keyed grip point, the club along a keyed direction, the left hand joining on the shaft for the slam);
loincloth flaps + the beard are spring chains (cloth_pass). Timing: CMU walk / run cycles scaled for a 3.4 m body
(Froude: x ~1.4 slower).

Clips (one Action each on the station's armature, 30 fps):
  hrimthurs_idle    72 f loop  leans on the planted club; two slow heavy breaths (chest + shoulders), frost-breath puffs
                               from the mouth on each exhale; ONE accent: 20-34 the head swings to its left and sniffs
                               the air (chest follows 6 f late), holds, 46-60 swings back; weight shifts onto the left leg
  hrimthurs_roam    96 f loop  lumbering amble, one step pair (L heel strike 0, R 48; stance 63 f, swing 33 f); the hips
                               sway over the stance foot, the chest counter-turns; the left arm pendulums (elbow bent,
                               3 f lag), the right arm trails the club whose ice head drags in the snow behind
  hrimthurs_move    28 f loop  heavy charging jog (L contact 0, R 14; lowest hips 3 f after each contact), leaning in,
                               both arms pendulum from the shoulder with ~90 deg elbows, counter to the legs, the club
                               carried slanted up in the right fist; snow thuds at each foot
  hrimthurs_attack  64 f       GLACIER SLAM: 1-8 dips + lifts the club head off the snow | 8-22 rears up, both hands haul
                               the club up in front and over the head (left hand joins the shaft at 12), the left foot
                               lifts | 22-26 HOLD at full cock, chest arched back, the club's ice crackles with frost
                               charge (motes spiral in, its crystals glow) | 26-29 SLAM over the top (smear arc, speed
                               lines), the left foot stomps 27 | HIT 29: the ice head smashes the ground -> a forward fan of
                               ice spikes erupts in 5 waves out to ~2.5 m, frost clouds roll out, ice shards fly, a small
                               cyan flash; player flinch | 29-38 held on the buried club | 38-64 hauls it out, rises, steps
                               back and re-plants the club
  hrimthurs_death   90 f       THE GIANT TOPPLES AND SHATTERS: 1-4 recoil | 4-12 staggers back a step | 12-22 knees
                               sag, teeters | 22-40 topples forward like a felled tree (arms flung forward, the club
                               crashes down ahead), CRASH 40 (snow burst), small rebound | 18-52 frost climbs from the
                               feet to the head (frozen solid, cyan front) | 40-56 the eyes go out | 50-86 the frozen body
                               SHATTERS feet-first: ice chunks pop off and tumble, frost puffs, motes rise; gone by 88
"""
import os
import random

HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\mobs_src\work\hrimthurs"
PFX = "HRT"
MOB = "hrimthurs"
_lib = os.path.join(HERE, "scripts", "mob_lib.py")
exec(compile(open(_lib, encoding="utf-8").read(), _lib, "exec"), globals())  # noqa: S102
random.seed(5501)
YAW = math.radians(-35)
HT = 3.35
GROUND = 40


def SG(co):
    """frost front / shatter order: from the feet up to the head."""
    return clamp(co.z / HT)


# ------------------------------------------------------------------ palette + materials
ICE_ALT = [(0.06, 0.18, 0.32), (0.18, 0.42, 0.62), (0.42, 0.72, 0.9), (0.74, 0.94, 1.0)]
ICE_EDGE = (0.55, 0.98, 1.0)


def BM(name, cols, **kw):
    kw.setdefault("alt", ICE_ALT)
    kw.setdefault("alt_attr", "stone")
    kw.setdefault("edge", ICE_EDGE)
    kw.setdefault("edge_w", 0.045)
    kw.setdefault("alt_hot", 0.12)
    kw.setdefault("egrad", 0.5)
    return body_mat(name, cols, **kw)


C_SKIN = [(0.04, 0.06, 0.11), (0.17, 0.23, 0.34), (0.34, 0.43, 0.56), (0.55, 0.65, 0.77)]
C_RIME = [(0.22, 0.3, 0.44), (0.48, 0.58, 0.72), (0.72, 0.82, 0.92), (0.92, 0.96, 1.0)]
C_FUR = [(0.03, 0.025, 0.025), (0.1, 0.08, 0.07), (0.2, 0.17, 0.15), (0.33, 0.29, 0.26)]
SKIN = BM("HRT_Skin", C_SKIN, mix2=(noise_mask(3.2, 0.71), [(0.1, 0.14, 0.22), (0.3, 0.38, 0.5), (0.5, 0.6, 0.72), (0.72, 0.8, 0.9)]))
SKIN_D = BM("HRT_SkinDark", [(0.04, 0.05, 0.09), (0.15, 0.19, 0.27), (0.28, 0.34, 0.45), (0.42, 0.5, 0.62)])
RIME = BM("HRT_Rime", C_RIME, hot=0.15)
FUR = BM("HRT_Fur", C_FUR, tone_add=stripe_tone("XY", 70.0, -0.1, 0.25, warp=1.0), mix2=(noise_mask(5.0, 0.7), C_RIME))
FUR_D = BM("HRT_FurDark", [(0.02, 0.015, 0.015), (0.07, 0.055, 0.05), (0.14, 0.11, 0.1), (0.24, 0.2, 0.18)], tone_add=stripe_tone("XY", 90.0, -0.1, 0.25, warp=1.0))
IRON = BM("HRT_Iron", [(0.03, 0.035, 0.05), (0.13, 0.15, 0.2), (0.3, 0.34, 0.42), (0.62, 0.7, 0.8)], hot=0.1, fw=0.4, lw=0.7, bias=0.0)
LEATHER = BM("HRT_Leather", [(0.05, 0.03, 0.02), (0.16, 0.1, 0.06), (0.3, 0.2, 0.12), (0.45, 0.32, 0.2)], tone_add=stripe_tone("XY", 140.0, -0.12, 0.3))
WOOD = BM("HRT_Wood", [(0.04, 0.03, 0.03), (0.14, 0.1, 0.08), (0.27, 0.2, 0.15), (0.42, 0.33, 0.26)], tone_add=stripe_tone("XY", 60.0, -0.12, 0.3, warp=0.8),
          mix2=(noise_mask(4.0, 0.72), C_RIME))
C_ICE = [(0.04, 0.16, 0.32), (0.1, 0.36, 0.6), (0.3, 0.66, 0.88), (0.66, 0.93, 1.0)]
ICE = BM("HRT_Ice", C_ICE, hot=0.35, fw=0.6, lw=0.55, bias=-0.04)
ICE_CLUB = BM("HRT_ClubIce", C_ICE, hot=0.25, fw=0.6, lw=0.55, bias=-0.04)
TUSK = BM("HRT_Tusk", [(0.3, 0.3, 0.3), (0.6, 0.6, 0.58), (0.82, 0.83, 0.8), (0.96, 0.97, 0.95)])
NAIL = BM("HRT_Nail", [(0.05, 0.06, 0.09), (0.16, 0.19, 0.25), (0.32, 0.36, 0.44)])
SOCKET = BM("HRT_Socket", [(0.01, 0.02, 0.05), (0.03, 0.06, 0.12), (0.06, 0.12, 0.22)])
MOUTH = BM("HRT_Mouth", [(0.02, 0.02, 0.05), (0.08, 0.07, 0.16), (0.18, 0.14, 0.3)])
EYE = body_mat("HRT_Eye", [(0.3, 0.8, 0.95), (0.7, 0.98, 1.0), (0.97, 1.0, 1.0)], stops=[(0.0, (0.3, 0.8, 0.95)), (0.35, (0.7, 0.98, 1.0)), (0.7, (0.97, 1.0, 1.0))],
               hot=1.0, fw=0.9, lw=0.1, bias=0.0, strength=1.7, dim_to=(0.1, 0.16, 0.22))


def ink_egrad(name, color, egrad=0.5):
    mat = tn.new_material(name, ink=True)
    nt = mat.node_tree
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    n = tn.remap(nt, tn.noise(nt, co, 3.0), 0.3, 0.7, 0.001, 1.0)
    n = M(nt, "ADD", M(nt, "MULTIPLY", n, 1.0 - egrad), M(nt, "MULTIPLY", geom_attr(nt, "sgrad"), egrad))
    tn.finish(nt, tn.const_color(nt, color), M(nt, "GREATER_THAN", n, M(nt, "MULTIPLY", gone(nt), 1.04)), 1.0)
    return mat


M_INK = ink_egrad("HRT_Ink", (0.01, 0.012, 0.025))
# FX
FROST_ST = [(0.0, (0.1, 0.3, 0.48)), (0.3, (0.32, 0.64, 0.84)), (0.6, (0.66, 0.9, 0.99)), (0.86, (0.95, 1.0, 1.0))]
M_SMEAR = crescent_mat("HRT_Smear", [(0.0, (0.06, 0.2, 0.4)), (0.45, (0.16, 0.46, 0.76)), (0.72, (0.4, 0.8, 1.0)), (0.97, (0.9, 1.0, 1.0))], hot=0.8)
M_SMEAR_INK = crescent_ink("HRT_SmearInk", (0.02, 0.04, 0.08))
M_SNOW = puff_mat("HRT_Snow", [(0.14, 0.19, 0.28), (0.3, 0.38, 0.5), (0.5, 0.6, 0.72), (0.72, 0.8, 0.9)])
M_FROST = puff_mat("HRT_FrostPuff", [(0.06, 0.2, 0.36), (0.16, 0.42, 0.64), (0.38, 0.7, 0.9), (0.72, 0.94, 1.0)],
                   fire=[(0.2, 0.55, 0.8), (0.45, 0.82, 0.98), (0.75, 0.97, 1.0), (0.95, 1.0, 1.0)], hot_strength=0.5)
M_PUFF_INK = flat("HRT_PuffInk", (0.02, 0.04, 0.08), 1.0, ink=True, nscale=2.2, emul=2.5)
M_SPIKE = BM("HRT_Spike", C_ICE, hot=0.5, fw=0.6, lw=0.55, bias=-0.02, alt=None, egrad=0.0)
M_SHARD = fx_mat("HRT_Shard", FROST_ST, hot=0.8, fw=0.8, lw=0.4, blend_=False)
M_STREAK = streak_mat("HRT_Streak", [(0.3, 0.6, 0.85), (0.7, 0.92, 1.0), (0.97, 1.0, 1.0)], 1.5, 0.8)
M_MOTE = glow("HRT_Mote", (0.6, 0.95, 1.0), 2.2, 1.0)
M_FLASH = glow("HRT_FlashCyan", (0.85, 1.0, 1.0), 2.2, 1.0)
M_CHUNK_SKIN = BM("HRT_ChunkSkin", ICE_ALT, alt=None, egrad=0.0, mix2=(noise_mask(3.2, 0.55), C_SKIN))
M_CHUNK_ICE = BM("HRT_ChunkIce", C_ICE, alt=None, egrad=0.0, hot=0.3)


# ------------------------------------------------------------------ skeleton (armature space, faces +X; all bones point +Y, roll 0)
BONES = [("root", (0, 0, 0), None), ("shadow", (0, 0, 0), None), ("hips", (0, 0, 1.5), "root"), ("spine", (0.04, 0, 1.86), "hips"),
         ("belly", (0.3, 0, 1.66), "spine"), ("chest", (0.14, 0, 2.22), "spine"), ("neck", (0.4, 0, 2.66), "chest"), ("head", (0.55, 0, 2.8), "neck"),
         ("jaw", (0.7, 0, 2.72), "head"), ("beard1", (0.78, 0, 2.62), "jaw"), ("beard2", (0.84, 0, 2.36), "beard1"),
         ("loinF1", (0.46, 0, 1.36), "hips"), ("loinF2", (0.52, 0, 1.06), "loinF1"), ("loinB1", (-0.44, 0, 1.38), "hips"), ("loinB2", (-0.5, 0, 1.06), "loinB1")]
for s, y in (("L", 1), ("R", -1)):
    BONES += [(f"clav_{s}", (0.18, 0.22 * y, 2.55), "chest"), (f"uarm_{s}", (0.14, 0.74 * y, 2.56), f"clav_{s}"),
              (f"farm_{s}", (0.2, 0.9 * y, 1.92), f"uarm_{s}"), (f"hand_{s}", (0.27, 0.94 * y, 1.36), f"farm_{s}"),
              (f"thigh_{s}", (0.0, 0.34 * y, 1.5), "hips"), (f"shin_{s}", (0.08, 0.4 * y, 0.82), f"thigh_{s}"),
              (f"foot_{s}", (0.0, 0.42 * y, 0.16), f"shin_{s}")]
FIST_OFF = V((0.04, 0.0, -0.18))                 # fist centre (grip) relative to the wrist, rest frame
GRIP = V((0.31, -0.94, 1.18))                    # = hand_R head + FIST_OFF
BONES += [("club", tuple(GRIP), "hand_R")]
CLUB_L = 1.5                                     # grip -> centre of the ice head, along the club's +X
CLUB_ZC = 0.3                                    # the ice head's centre height when it rests on the ground
ANK_Z = 0.16
HEEL = (-0.1, 0.03)
TOE = (0.26, 0.03)


def club_bm():
    """the glacier club along +X from the grip (origin): iron pommel, leather-wrapped haft, a pine trunk swelling to a
    head encased in glacier ice bristling with crystals, two iron bands. Returns [(name, bm, mat, ink)]."""
    rnd = random.Random(77)
    out = []
    X, Yv, Zv = V((1, 0, 0)), V((0, 1, 0)), V((0, 0, 1))
    out.append(("Pommel", merge(ellipsoid((-0.34, 0, 0), (0.08, 0.085, 0.085)), tube_bm([(-0.3, 0, 0), (-0.24, 0, 0)], [0.075, 0.06], 10)), IRON, 0.007))
    out.append(("Haft", tube_bm([(-0.26, 0, 0), (0.1, 0, 0), (0.45, 0, 0), (0.8, 0, 0), (1.1, 0, 0), (1.32, 0, 0), (1.62, 0, 0), (1.82, 0, 0)],
                                [0.085, 0.088, 0.1, 0.125, 0.16, 0.2, 0.24, 0.14], 14), WOOD, 0.014))
    wrap = bmesh.new()
    for k in range(5):
        merge(wrap, ring_band_bm((-0.18 + k * 0.085, 0, 0), X, 0.087, 0.05, 0.014, 12))
    out.append(("Wrap", wrap, LEATHER, 0.004))
    bands = bmesh.new()
    for u, r in ((0.62, 0.115), (1.02, 0.155)):
        merge(bands, ring_band_bm((u, 0, 0), X, r, 0.08, 0.022, 16))
        for a in range(4):                                       # rivets
            t = a / 4 * TAU + 0.4
            merge(bands, ellipsoid((u, math.cos(t) * (r + 0.026), math.sin(t) * (r + 0.026)), 0.018, seg=6, rings=4))
    out.append(("Bands", bands, IRON, 0.005))
    # the glacier chunk round the head + crystals
    out.append(("IceHead", xf(lumpy(1.0, 0.18, 2, seed_=5), mtx((1.52, 0, 0.0), (0, 0, 0), (0.42, 0.33, 0.33))), ICE_CLUB, 0.015))
    cr = bmesh.new()
    for k in range(9):
        a = k / 9 * TAU + rnd.uniform(-0.2, 0.2)
        u = rnd.uniform(1.3, 1.78)
        d = (Yv * math.cos(a) + Zv * math.sin(a) + X * rnd.uniform(0.1, 0.6)).normalized()
        base = V((u, 0, 0)) + (Yv * math.cos(a) + Zv * math.sin(a)) * 0.2
        merge(cr, crystal_bm(base, d, rnd.uniform(0.3, 0.48), rnd.uniform(0.065, 0.09), 6, seed_=k))
    merge(cr, crystal_bm(V((1.8, 0, 0)), V((1, 0.15, 0.25)), 0.38, 0.08, 6, seed_=20))
    merge(cr, crystal_bm(V((1.78, 0.04, -0.04)), V((1, -0.3, -0.2)), 0.3, 0.06, 6, seed_=21))
    out.append(("IceSpikes", cr, ICE_CLUB, 0.007))
    return out


def jotun(name, at, yaw=0.0):
    R = Rig(name, BONES, at, yaw)
    R.preserve_volume = True

    def P(pn, bone, bm, mat, ink=0.016, smooth_=True):
        return R.part(pn, bone, bm, mat, ink=ink, smooth=smooth_, sgrad=SG)

    def L(pn, ctrl, radii, owners, mats, **k):
        return limb(R, pn, ctrl, radii, owners, mats, sgrad=SG, **k)

    rnd = random.Random(11)
    # --- torso: barrel chest under a mountain of trapezius (skinned hips -> spine -> chest -> neck)
    L("Torso", [(-0.04, 0, 1.22), (0.0, 0, 1.5), (0.06, 0, 1.86), (0.14, 0, 2.2), (0.25, 0, 2.5), (0.42, 0, 2.72)],
      [(0.44, 0.36), (0.5, 0.4), (0.52, 0.42), (0.64, 0.5), (0.52, 0.44), (0.24, 0.24)], ["hips", "hips", "spine", "chest", "neck"], [SKIN],
      ink=0.02, around=22, per_seg=5)
    P("Belly", "belly", ellipsoid((0.3, 0, 1.68), (0.32, 0.42, 0.36), lump=0.04, seed_=2), SKIN, ink=0.018)
    P("Traps", "chest", ellipsoid((0.0, 0, 2.55), (0.42, 0.58, 0.3), lump=0.06, seed_=3), SKIN, ink=0.018)
    for y in (-1, 1):
        sd = "L" if y > 0 else "R"
        P(f"Pec{sd}", "chest", ellipsoid((0.5, 0.26 * y, 2.26), (0.2, 0.27, 0.19), rot=(0, -18, 0)), SKIN, ink=0.014)
        P(f"Lat{sd}", "chest", ellipsoid((-0.1, 0.42 * y, 2.12), (0.28, 0.2, 0.34)), SKIN, ink=0.014)
    # --- fur mantle round the shoulders: a shaggy collar of tufts (dark fur, rime-tipped)
    P("MantleBase", "chest", ring_band_bm((0.18, 0, 2.6), (0.25, 0, 1), 0.38, 0.2, 0.16, 26), FUR, ink=0.014)
    mantle = bmesh.new()
    for k in range(22):
        a = k / 22 * TAU
        c = V((0.18 + 0.52 * math.cos(a), 0.6 * math.sin(a), 2.62 + 0.06 * math.cos(a)))
        dd = V((math.cos(a), math.sin(a) * 1.1, -0.35))
        merge(mantle, tuft_bm(c, dd, rnd.uniform(0.24, 0.34) * (0.7 if math.cos(a) > 0.6 else 1.0), 0.06, 3, 0.4, seed_=100 + k, droop=0.35))
    P("Mantle", "chest", mantle, FUR, ink=0.008)
    # --- ice crystals: big clusters out of each shoulder and down the hump of the back (the silhouette from above)
    for y in (-1, 1):
        sd = "L" if y > 0 else "R"
        P(f"ShoulderIce{sd}", f"clav_{sd}", crystal_cluster_bm((0.02, 0.6 * y, 2.78), (-0.35, 0.55 * y, 1.0), 6, 0.62, 0.11, spread=0.55, seed_=30 + y), ICE, ink=0.009)
    P("BackIce0", "chest", crystal_cluster_bm((-0.28, 0.0, 2.74), (-0.75, 0.0, 1.0), 5, 0.72, 0.12, spread=0.45, seed_=40), ICE, ink=0.009)
    P("BackIce1", "chest", crystal_cluster_bm((-0.4, 0.22, 2.42), (-1.0, 0.45, 0.6), 4, 0.5, 0.09, spread=0.5, seed_=41), ICE, ink=0.008)
    P("BackIce2", "chest", crystal_cluster_bm((-0.42, -0.2, 2.36), (-1.0, -0.45, 0.55), 4, 0.48, 0.09, spread=0.5, seed_=42), ICE, ink=0.008)
    P("BackIce3", "spine", crystal_cluster_bm((-0.38, 0.04, 2.0), (-1.0, 0.1, 0.35), 3, 0.34, 0.07, spread=0.5, seed_=43), ICE, ink=0.007)
    # --- belt + loincloth: an iron-plated belt, ragged fur flaps front + back (spring chains), fur skirt fringe
    P("Belt", "hips", ring_band_bm((0.02, 0, 1.42), (0.12, 0, 1), 0.5, 0.15, 0.03, 30), LEATHER, ink=0.008)
    plates = bmesh.new()
    for k in range(8):
        a = k / 8 * TAU + 0.2
        c = V((0.02 + 0.545 * math.cos(a), 0.545 * math.sin(a), 1.42 - 0.06 * math.cos(a)))
        merge(plates, xf(box_bm((0, 0, 0), (0.035, 0.16, 0.13)), Matrix.Translation(c) @ Matrix.Rotation(a, 4, "Z")))
    P("BeltPlates", "hips", plates, IRON, ink=0.006, smooth_=False)
    P("Buckle", "hips", merge(xf(lathe_bm([(0.0, 0.03), (0.1, 0.02), (0.13, 0.0), (0.1, -0.02), (0.0, -0.025)], 16), mtx((0.6, 0, 1.38), (0, 80, 0))),
                              crystal_bm(V((0.62, 0, 1.38)), V((1, 0, 0.15)), 0.12, 0.035, 6, seed_=7)), IRON, ink=0.006)
    skirt = bmesh.new()
    for k in range(16):
        a = k / 16 * TAU
        if math.cos(a) > 0.75 or math.cos(a) < -0.8:
            continue                                            # the flaps cover front + back
        c = V((0.02 + 0.5 * math.cos(a), 0.5 * math.sin(a), 1.34))
        merge(skirt, tuft_bm(c, V((math.cos(a) * 0.4, math.sin(a) * 0.4, -1.0)), rnd.uniform(0.28, 0.36), 0.07, 3, 0.35, seed_=150 + k, droop=0.0))
    P("Skirt", "hips", skirt, FUR_D, ink=0.007)

    def flap_w(top, mid, b1, b2):
        def w(co):
            u = clamp((top - co.z) / (top - mid))
            return {b1: 1.0 - u * 0.5, b2: u * 0.5} if co.z > mid else {b1: max(0.0, 0.5 - (mid - co.z) * 2.0), b2: min(1.0, 0.5 + (mid - co.z) * 2.0)}
        return w
    fl = plate_bm((0.5, 0, 1.4), 0.48, 0.66, 0.03, rot=(-4, 0, 90), curve=0.25, point=0.35, n=8)
    R.skin("FlapF", fl, FUR, flap_w(1.4, 1.06, "loinF1", "loinF2"), ink=0.01, sgrad=SG)
    fl = plate_bm((-0.48, 0, 1.42), 0.54, 0.7, 0.03, rot=(-4, 0, 270), curve=0.3, point=0.4, n=8)
    R.skin("FlapB", fl, FUR, flap_w(1.42, 1.06, "loinB1", "loinB2"), ink=0.01, sgrad=SG)
    # --- head: big skull thrust forward, heavy brow with icicle brows, glowing cyan eyes, bulbous nose, tusked underbite,
    #     small pointed ears with iron rings, swept-back ice-spike hair; a long rime beard of icicles on a spring chain
    P("Skull", "head", ellipsoid((0.6, 0, 2.94), (0.27, 0.26, 0.28)), SKIN, ink=0.016)
    P("Brow", "head", ellipsoid((0.78, 0, 3.03), (0.075, 0.25, 0.06), rot=(0, 16, 0)), SKIN_D, ink=0.01)
    P("Cheeks", "head", merge(ellipsoid((0.8, 0.15, 2.84), (0.1, 0.1, 0.09)), ellipsoid((0.8, -0.15, 2.84), (0.1, 0.1, 0.09))), SKIN, ink=0.01)
    brows = bmesh.new()
    for y in (-1, 1):
        sd = "L" if y > 0 else "R"
        e = V((0.875, 0.115 * y, 2.93))
        P(f"Socket{sd}", "head", ellipsoid(e + V((-0.03, 0, 0.005)), (0.06, 0.088, 0.058), rot=(0, -20, 0)), SOCKET, ink=0.0)
        P(f"Eye{sd}", "head", ellipsoid(e + V((0.012, 0, 0)), (0.045, 0.072, 0.045), rot=(0, -25, 0)), EYE, ink=0.0)
        for j in range(4):                                     # icicle brows: hanging out + down off the brow ridge
            b0 = V((0.84 - 0.03 * j, (0.06 + 0.07 * j) * y, 3.02 + 0.01 * j))
            tip = b0 + V((0.08 - 0.02 * j, (0.06 + 0.05 * j) * y, -0.14 - 0.03 * j))
            merge(brows, horn_bm(bez(b0, b0.lerp(tip, 0.5) + V((0.03, 0, 0.02)), tip, 4), 0.026, 0.003, around=6))
        ear = bez((0.56, 0.24 * y, 2.94), (0.52, 0.34 * y, 2.98), (0.42, 0.4 * y, 3.06), 5)
        P(f"Ear{sd}", "head", tube_bm(ear, [(0.06, 0.025), (0.06, 0.022), (0.05, 0.02), (0.035, 0.015), (0.02, 0.01), (0.004, 0.004)], 8, twist_ref=(0, 0, 1)),
          SKIN, ink=0.008)
        P(f"EarRing{sd}", "head", ring_band_bm((0.52, 0.33 * y, 2.94), (0, 1, 0), 0.035, 0.015, 0.012, 12), IRON, ink=0.004)
    P("Brows", "head", brows, RIME, ink=0.005)
    nose = [V((0.9, 0, 2.94)), V((0.94, 0, 2.89)), V((0.965, 0, 2.84))]
    P("Nose", "head", tube_bm(catmull(nose, 3)[0], [0.035, 0.04, 0.045, 0.05, 0.055, 0.055, 0.05], 10), SKIN, ink=0.008)
    P("NoseTip", "head", ellipsoid((0.965, 0, 2.83), (0.06, 0.07, 0.055), lump=0.08, seed_=8), SKIN, ink=0.008)
    P("Nostrils", "head", merge(ellipsoid((1.0, 0.04, 2.79), (0.02, 0.018, 0.014)), ellipsoid((1.0, -0.04, 2.79), (0.02, 0.018, 0.014))), MOUTH, ink=0)
    P("Lip", "head", ellipsoid((0.86, 0, 2.76), (0.07, 0.17, 0.03)), SKIN_D, ink=0.008)
    P("MouthIn", "head", ellipsoid((0.86, 0, 2.745), (0.065, 0.15, 0.02)), MOUTH, ink=0)
    P("Jaw", "jaw", ellipsoid((0.8, 0, 2.68), (0.14, 0.22, 0.09), lump=0.05, seed_=9), SKIN, ink=0.012)
    tusks = bmesh.new()
    for y in (-1, 1):
        merge(tusks, horn_bm(bez((0.88, 0.13 * y, 2.7), (0.94, 0.16 * y, 2.78), (0.92, 0.19 * y, 2.88), 6), 0.03, 0.005, around=8))
    P("Tusks", "jaw", tusks, TUSK, ink=0.005)
    hair = bmesh.new()
    for k in range(5):
        a = (k / 4 - 0.5) * 1.9
        b0 = V((0.56 - 0.05 * abs(a), 0.17 * math.sin(a), 3.14 - 0.05 * abs(a)))
        merge(hair, crystal_bm(b0, V((-0.75, 0.55 * math.sin(a), 0.75 - 0.2 * abs(a))), 0.42 - 0.08 * abs(a), 0.075 - 0.01 * abs(a), 6, seed_=60 + k))
    P("Hair", "head", hair, ICE, ink=0.008)
    # beard: a frost mass under the jaw + hanging icicles (upper on beard1, the long lower ones on beard2)
    P("BeardMass", "beard1", ellipsoid((0.82, 0, 2.58), (0.13, 0.22, 0.12), lump=0.15, seed_=12), RIME, ink=0.01)
    b1 = bmesh.new()
    for k in range(9):
        yy = (k / 8 - 0.5) * 0.44
        b0 = V((0.86 - 2.0 * yy * yy, yy, 2.6))
        L_ = 0.24 - 0.5 * abs(yy) * 0.6
        merge(b1, horn_bm(bez(b0, b0 + V((0.03, yy * 0.15, -L_ * 0.5)), b0 + V((0.02, yy * 0.25, -L_)), 4), 0.05 - 0.04 * abs(yy), 0.004, around=6))
    P("BeardUpper", "beard1", b1, RIME, ink=0.006)
    b2 = bmesh.new()
    for k in range(5):
        yy = (k / 4 - 0.5) * 0.24
        b0 = V((0.85, yy, 2.42))
        L_ = 0.42 - 0.6 * abs(yy)
        merge(b2, horn_bm(bez(b0, b0 + V((0.02, yy * 0.2, -L_ * 0.5)), b0 + V((0.0, yy * 0.4, -L_)), 5), 0.055 - 0.08 * abs(yy), 0.004, around=6))
    P("BeardLower", "beard2", b2, RIME, ink=0.006)
    # --- arms: gorilla-long, huge deltoids + Popeye forearms; iron bands; big fists with knuckles + nails
    for s, y in (("L", 1), ("R", -1)):
        L(f"Arm{s}", [(0.12, 0.5 * y, 2.5), (0.14, 0.74 * y, 2.52), (0.17, 0.84 * y, 2.2), (0.2, 0.9 * y, 1.92), (0.24, 0.93 * y, 1.64), (0.27, 0.94 * y, 1.38)],
          [0.2, 0.25, 0.22, 0.15, 0.18, 0.12], [f"clav_{s}", f"uarm_{s}", f"uarm_{s}", f"farm_{s}", f"farm_{s}"], [SKIN], ink=0.018, around=16, per_seg=5)
        P(f"Delt{s}", f"uarm_{s}", ellipsoid((0.14, 0.78 * y, 2.5), (0.27, 0.24, 0.25)), SKIN, ink=0.016)
        P(f"Fore{s}", f"farm_{s}", ellipsoid((0.24, 0.93 * y, 1.72), (0.17, 0.16, 0.26), rot=(0, -7, 0)), SKIN, ink=0.014)
        P(f"ArmBand{s}", f"uarm_{s}", ring_band_bm((0.17, 0.85 * y, 2.18), (0.06, 0.12 * y, -0.64), 0.215, 0.09, 0.025, 20), IRON, ink=0.006)
        P(f"Bracer{s}", f"farm_{s}", ring_band_bm((0.26, 0.935 * y, 1.5), (0.07, 0.04 * y, -0.56), 0.14, 0.2, 0.03, 18), IRON, ink=0.007)
        P(f"Fist{s}", f"hand_{s}", ellipsoid((0.31, 0.94 * y, 1.2), (0.17, 0.14, 0.17)), SKIN, ink=0.016)
        nails = bmesh.new()
        for j in range(4):
            yy = (0.94 + (j - 1.5) * 0.065) * y
            P(f"Knuckle{s}{j}", f"hand_{s}", ellipsoid((0.45, yy, 1.24 - 0.02 * abs(j - 1.5)), (0.06, 0.04, 0.055)), SKIN, ink=0.006)
            merge(nails, ellipsoid((0.47, yy, 1.17 - 0.02 * abs(j - 1.5)), (0.025, 0.028, 0.018)))
        P(f"Nails{s}", f"hand_{s}", nails, NAIL, ink=0.003)
        P(f"Thumb{s}", f"hand_{s}", tube_bm([(0.32, 0.82 * y, 1.26), (0.42, 0.82 * y, 1.24), (0.47, 0.86 * y, 1.25)], [0.05, 0.045, 0.035], 8), SKIN, ink=0.006)
        # --- legs: short tree trunks; fur wraps on the shins; broad bare feet with rimed toes
        L(f"Leg{s}", [(0.0, 0.3 * y, 1.62), (0.0, 0.34 * y, 1.5), (0.05, 0.37 * y, 1.15), (0.08, 0.4 * y, 0.82), (0.06, 0.41 * y, 0.5), (0.01, 0.42 * y, 0.2)],
          [0.27, 0.3, 0.28, 0.18, 0.21, 0.15], ["hips", f"thigh_{s}", f"thigh_{s}", f"shin_{s}", f"shin_{s}"], [SKIN], ink=0.018, around=16, per_seg=5)
        P(f"Knee{s}", f"shin_{s}", ellipsoid((0.17, 0.4 * y, 0.82), (0.09, 0.13, 0.11)), SKIN_D, ink=0.01)
        P(f"Wrap{s}", f"shin_{s}", ring_band_bm((0.05, 0.41 * y, 0.5), (-0.04, 0.0, 1.0), 0.18, 0.34, 0.06, 18), FUR_D, ink=0.01)
        P(f"WrapTufts{s}", f"shin_{s}", fringe_bm((0.05, 0.41 * y, 0.38), (0, 0, 1), 0.23, 0.16, n=10, r=0.035, droop=0.8, seed_=60 + y, out=0.5), FUR_D, ink=0.005)
        P(f"WrapBand{s}", f"shin_{s}", ring_band_bm((0.055, 0.41 * y, 0.6), (-0.04, 0.0, 1.0), 0.235, 0.05, 0.015, 18), LEATHER, ink=0.004)
        P(f"Foot{s}", f"foot_{s}", ellipsoid((0.1, 0.42 * y, 0.1), (0.3, 0.19, 0.11)), SKIN, ink=0.016)
        nails = bmesh.new()
        for j, dy in enumerate((-0.12, -0.04, 0.04, 0.12)):
            P(f"Toe{s}{j}", f"foot_{s}", ellipsoid((0.34 - abs(dy) * 0.5, 0.42 * y + dy * y, 0.07), (0.08, 0.05, 0.06)), SKIN, ink=0.007)
            merge(nails, ellipsoid((0.41 - abs(dy) * 0.5, 0.42 * y + dy * y, 0.07), (0.03, 0.035, 0.03)))
        P(f"ToeNails{s}", f"foot_{s}", nails, NAIL, ink=0.003)
    # a crystal on the left forearm (the club arm keeps its bracer clear)
    P("ForeIce", "farm_L", crystal_cluster_bm((0.12, 1.02, 1.74), (-0.6, 0.8, 0.3), 3, 0.3, 0.06, spread=0.4, seed_=50), ICE, ink=0.006)
    # --- the glacier club (club bone at the right fist's grip, pointing +X at rest)
    club = []
    for nm, bm, mt, ik in club_bm():
        club.append(P("Club" + nm, "club", xf(bm, Matrix.Translation(GRIP)), mt, ink=ik))
    eyes = [o for o in R.parts if o.name.endswith(("_EyeL", "_EyeR"))]
    R.drive("stone", "erode")
    R.drive("dim", parts=eyes)
    R.drive("boost", parts=[o for o in club if "Ice" in o.name])
    shadow_blob(R, (1.35, 1.05))
    R.club = club
    return R


# ------------------------------------------------------------------ cloth chains (simulated after the body pose)
CHAINS = [Chain(["loinF1", "loinF2"], (0.54, 0, 0.74), k=[34, 22], drag=1.6, damp=3.2, r=0.03, hang=[0.45, 0.6], limit=40.0),
          Chain(["loinB1", "loinB2"], (-0.52, 0, 0.72), k=[30, 20], drag=1.6, damp=3.2, r=0.03, hang=[0.45, 0.6], limit=40.0),
          Chain(["beard1", "beard2"], (0.85, 0, 2.0), k=[160, 110], drag=0.4, damp=9.0, r=0.02, hang=0.35, collide=False)]
COLLIDERS = [("hips", (0.0, 0, 1.3), (0.02, 0, 1.55), 0.3)]
for s, y in (("L", 1), ("R", -1)):
    COLLIDERS += [(f"thigh_{s}", (0.0, 0.34 * y, 1.45), (0.08, 0.4 * y, 0.86), 0.2), (f"shin_{s}", (0.08, 0.4 * y, 0.8), (0.02, 0.42 * y, 0.22), 0.14)]


def cloth(**kw):
    d = dict(chains=CHAINS, links=(), colliders=COLLIDERS)
    d.update(kw)
    return d


# ------------------------------------------------------------------ poses (degrees; see the RIG CONVENTION in mob_lib)
K = [None]
ST = {"hips@": (0.0, 0, -0.1), "hips": (0, 6, 0), "spine": (0, 5, 0), "chest": (0, 8, 0), "neck": (0, -16, 0), "head": (0, -32, 0), "jaw": (0, 5, 0),
      "clav_L": (0, 0, 0), "uarm_L": (5, -4, 0), "farm_L": (0, -22, 0), "hand_L": (0, 6, 0), "clav_R": (0, 0, 0)}
FEET_ST = {"L": (V((0.05, 0.44, ANK_Z)), 0.0, 10.0), "R": (V((-0.05, -0.46, ANK_Z)), 0.0, -12.0)}
G_IDLE = V((0.62, -0.88, 1.3))
H_IDLE = (0.78, -0.45)                    # the planted club's horizontal heading (forward-right)
POLE_R = V((-0.4, -1.0, -0.3))


def P_(*ps):
    return padd(ST, *ps)


def plant(p, feet=None, sink=0.0, poles=None):
    feet = feet or FEET_ST
    fd = {s: (V(v[0]) + V((0, 0, -sink)), v[1], v[2]) for s, v in feet.items()}
    return foot_ik(K[0], p, fd, poles=poles)


def toe_ankle(toe, pitch, yaw=0.0):
    """ankle that keeps the toe ball at `toe` with the foot pitched (toe pivot)."""
    off = V((TOE[0], 0, TOE[1] - ANK_Z))
    return V(toe) - Matrix.Rotation(math.radians(yaw), 3, "Z") @ Matrix.Rotation(math.radians(pitch), 3, "Y") @ off


def club_down(G, h_xy, zc=CLUB_ZC):
    """club direction from the grip G that rests the ice head on the ground along the horizontal heading h_xy."""
    s = clamp((G.z - zc) / CLUB_L, -1.0, 1.0)
    c = math.sqrt(max(0.0, 1 - s * s))
    h = V((h_xy[0], h_xy[1], 0)).normalized()
    return V((h.x * c, h.y * c, -s))


def club_dir(a_deg, psi_deg=0.0):
    """club direction: a = angle in the body's vertical plane from +X (90 up, 180 back), psi = yaw."""
    a = math.radians(a_deg)
    return Matrix.Rotation(math.radians(psi_deg), 3, "Z") @ V((math.cos(a), 0, math.sin(a)))


def hand_frame(R, p, side, d):
    """world rotation for hand_<side> so the club (its +X) runs along d and the wrist follows the forearm."""
    Ms = R.fk(p)
    f = Ms[f"farm_{side}"].translation - Ms[f"hand_{side}"].translation
    d = V(d).normalized()
    z = f - d * f.dot(d)
    z = z.normalized() if z.length > 1e-4 else d.orthogonal().normalized()
    y = z.cross(d)
    return Matrix((d, y, z)).transposed()


def grip(p, side, G, d, pole, soft=0.03):
    """two-bone IK: the fist (its grip point) on G with the club along d; elbow toward pole."""
    R = K[0]
    up, lo, hd = f"uarm_{side}", f"farm_{side}", f"hand_{side}"
    d = V(d).normalized()
    Ms = R.fk(p)
    f = Ms[up].translation - V(G)
    Rw = None
    for _ in range(3):
        z = f - d * f.dot(d)
        z = z.normalized() if z.length > 1e-4 else d.orthogonal().normalized()
        Rw = Matrix((d, z.cross(d), z)).transposed()
        wrist = V(G) - Rw @ FIST_OFF
        tgt = soft_ik_target(R, p, up, lo, hd, wrist, soft)
        R.ik2(p, up, lo, hd, tgt, pole)
        Ms = R.fk(p)
        f = Ms[lo].translation - Ms[hd].translation
    R.orient(p, hd, hand_frame(R, p, side, d))
    return p


def orient_club(p, d):
    K[0].orient(p, "hand_R", hand_frame(K[0], p, "R", d))
    return p


def grip_pt(p, side="R"):
    Ms = K[0].fk(p)
    return Ms[f"hand_{side}"] @ (V(GRIP) * V((1, 1 if side == "R" else -1, 1)) - K[0].heads[f"hand_{side}"])


def club_pt(p, u):
    """armature-space point u metres along the club from the grip."""
    return bone_pt(K[0], p, "club", GRIP + V((u, 0, 0)))


# ---- idle (72 f loop)
IDLE = Keys([(0, P_({})), (12, P_({"hips@": (0, 0.03, -0.1)})),
             (20, P_({"hips@": (0, 0.05, -0.1), "neck": (0, -6, 6), "head": (-4, -10, 14)})),
             (27, P_({"hips@": (0, 0.06, -0.11), "neck": (0, -12, 12), "head": (-6, -20, 26), "chest": (0, 6, 6), "jaw": (0, 8, 0)}), "hold"),
             (34, P_({"hips@": (0, 0.06, -0.11), "neck": (0, -10, 12), "head": (-6, -16, 24), "chest": (0, 7, 6), "jaw": (0, 3, 0)}), "hold"),
             (46, P_({"hips@": (0, 0.05, -0.1), "neck": (0, -8, 10), "head": (-4, -14, 20), "chest": (0, 8, 5)})),
             (60, P_({"hips@": (0, 0.01, -0.1)})), (66, P_({}))], loop=72)
SNIFF = Keys([(0, {"head": (0, 0, 0), "jaw": (0, 0, 0)}), (27, {"head": (0, 0, 0), "jaw": (0, 0, 0)}), (29, {"head": (0, -5, 0), "jaw": (0, -3, 0)}),
              (31, {"head": (0, 1, 0), "jaw": (0, 0, 0)}), (33, {"head": (0, -4, 0), "jaw": (0, -3, 0)}), (36, {"head": (0, 0, 0), "jaw": (0, 0, 0)})], loop=72)


def idle(t):
    N = 72
    br = wave(t, N / 2, -0.25)                       # two slow breaths per loop: chest + shoulders only
    p = IDLE.at(t, SUCCESSION)
    p = padd(p, SNIFF.at(t), {"chest": (0, -1.8 * br, 0), "spine": (0, -0.7 * br, 0), "clav_L": (2.5 * br, 0, 0), "clav_R": (-2.5 * br, 0, 0),
                               "uarm_L": (-1.2 * br, 0, 0), "neck": (0, 1.0 * br, 0), "jaw": (0, 3 * max(0.0, -br), 0), "belly%": (0.02 * br, 0.02 * br, 0.0)})
    plant(p)
    G = G_IDLE + V((0, 0, 0.012 * br))
    return grip(p, "R", G, club_down(G, H_IDLE), POLE_R)


# ---- roam (96 f loop, one step pair: L heel strike 0, R heel strike 48)
N_ROAM = 96
D_ROAM = 0.95
SW_ROAM = [(0.2, -0.3, 0.3, 30.0), (0.45, -0.02, 0.38, 18.0), (0.7, 0.25, 0.32, 4.0), (0.88, 0.42, 0.24, -6.0)]
ROAM_UP = Keys([(0, {"z": (-0.12,)}), (6, {"z": (-0.15,)}), (26, {"z": (-0.08,)}), (48, {"z": (-0.12,)}), (54, {"z": (-0.15,)}), (74, {"z": (-0.08,)})], loop=N_ROAM)
SWAY = Keys([(0, {"y": (0.0,), "tw": (7.0,)}), (24, {"y": (0.07,), "tw": (0.0,)}), (48, {"y": (0.0,), "tw": (-7.0,)}), (72, {"y": (-0.07,), "tw": (0.0,)})], loop=N_ROAM)
ARM_ROAM = Keys([(0, {"uarm_L": (6, 22, 0), "farm_L": (0, -16, 0)}), (48, {"uarm_L": (8, -24, 0), "farm_L": (0, -42, 0)})], loop=N_ROAM)
ARM_ROAM_R = Keys([(0, {"uarm_R": (-8, -2, 0), "farm_R": (0, -10, 0)}), (48, {"uarm_R": (-8, 12, 0), "farm_R": (0, -6, 0)})], loop=N_ROAM)
LOOK = Keys([(0, {"v": (0.0,)}), (14, {"v": (22.0,)}), (36, {"v": (20.0,)}, "hold"), (58, {"v": (-18.0,)}), (80, {"v": (-16.0,)}, "hold"), (92, {"v": (0.0,)})], loop=N_ROAM)


def roam(t):
    N = N_ROAM
    z = ROAM_UP(t)["z"][0]
    sw = SWAY(t)
    sy, tw = sw["y"][0], sw["tw"][0]
    tw_l = SWAY(t - 4)["tw"][0]
    look, look_l = LOOK(t)["v"][0], LOOK(t - 7)["v"][0]
    p = P_({"hips@": (0.02, sy, z + 0.1), "hips": (sy / 0.07 * 4, 4, tw), "spine": (0, 2, 0.2 * look_l), "chest": (-sy / 0.07 * 2, 4, -0.8 * tw_l + 0.3 * look_l),
            "neck": (0, 0, 0.3 * look), "head": (-0.08 * look, 2, 0.45 * look)})
    p = padd(p, ARM_ROAM.at(t, {"farm_": 3.0}), ARM_ROAM_R.at(t, {"farm_": 3.0}))
    fL, pL = gait_foot(t, N, 0, 63, D_ROAM, SW_ROAM, y=0.44, ankle_z=ANK_Z, heel=HEEL, toe=TOE, roll=(6, -12.0), peel=(12, 32.0))
    fR, pR = gait_foot(t, N, 48, 15, D_ROAM, SW_ROAM, y=-0.46, ankle_z=ANK_Z, heel=HEEL, toe=TOE, roll=(6, -12.0), peel=(12, 32.0))
    plant(p, {"L": (fL, pL, 8.0), "R": (fR, pR, -10.0)})
    return orient_club(p, club_down(grip_pt(p), (-0.85, -0.42)))


# ---- move (28 f loop heavy charge: L contact 0, R contact 14; stance 13 f, a short float)
N_RUN = 28
D_RUN = 1.2
SW_RUN = [(0.2, -0.55, 0.36, 50.0), (0.45, -0.12, 0.5, 30.0), (0.72, 0.42, 0.4, 0.0), (0.9, 0.58, 0.26, -8.0)]
RUN = Keys([(0, {"z": (-0.13,), "sp": (2.0,), "hd": (-1.5,)}), (3, {"z": (-0.22,), "sp": (4.0,), "hd": (-3.0,)}), (8, {"z": (-0.1,), "sp": (-1.0,), "hd": (1.0,)}),
            (11, {"z": (-0.07,), "sp": (-2.0,), "hd": (2.0,)}),
            (14, {"z": (-0.13,), "sp": (2.0,), "hd": (-1.5,)}), (17, {"z": (-0.22,), "sp": (4.0,), "hd": (-3.0,)}), (22, {"z": (-0.1,), "sp": (-1.0,), "hd": (1.0,)}),
            (25, {"z": (-0.07,), "sp": (-2.0,), "hd": (2.0,)})], loop=N_RUN)
RUN_TW = Keys([(0, {"h": (-10.0,)}), (14, {"h": (10.0,)})], loop=N_RUN)
# arms: pendulum from the shoulder, elbows ~90 deg, counter to the legs (L foot forward at 0 -> L arm back)
RUN_ARMS = Keys([(0, {"uarm_L": (10, 34, 0), "farm_L": (0, -62, 0), "hand_L": (0, 10, 0), "uarm_R": (-12, -30, 0), "farm_R": (0, -78, 0)}),
                 (14, {"uarm_L": (12, -40, 0), "farm_L": (0, -92, 0), "hand_L": (0, -6, 0), "uarm_R": (-10, 26, 0), "farm_R": (0, -56, 0)})], loop=N_RUN)


def move(t):
    N = N_RUN
    r = RUN(t)
    tw = RUN_TW(t)["h"][0]
    tw1 = RUN_TW(t - 1.5)["h"][0]
    bob = RUN(t - 2)["z"][0] - r["z"][0]
    p = P_({"hips@": (0.12, 0, r["z"][0] + 0.1), "hips": (0, 14, tw), "spine": (0, 6 + r["sp"][0], 0), "chest": (0, 10, -0.8 * tw1), "neck": (0, -12, 0.2 * tw),
            "head": (0, -18 + r["hd"][0], 0.3 * tw), "jaw": (0, 10, 0), "clav_L": (0, 0, -4), "clav_R": (0, 0, 4)})
    a = RUN_ARMS.at(t, {"farm_": 2.0, "hand_": 3.0})
    p = padd(p, a, {"uarm_L": (0, 40 * bob, 0), "uarm_R": (0, 40 * bob, 0)})
    fL, pL = gait_foot(t, N, 0, 13, D_RUN, SW_RUN, y=0.42, ankle_z=ANK_Z, heel=HEEL, toe=TOE, roll=(2, -10.0), peel=(4, 38.0))
    fR, pR = gait_foot(t, N, 14, 27, D_RUN, SW_RUN, y=-0.44, ankle_z=ANK_Z, heel=HEEL, toe=TOE, roll=(2, -10.0), peel=(4, 38.0))
    plant(p, {"L": (fL + V((0.12, 0, 0)), pL, 4.0), "R": (fR + V((0.12, 0, 0)), pR, -4.0)})
    sw = RUN_ARMS.at(t - 2)["uarm_R"][1]
    return orient_club(p, club_dir(32 - 0.35 * sw, -14))


# ---- attack (64 f; keys in FRAMES 1..64, clip t = frame - 1)
F_HIT = 29
A_DIP = {"hips@": (-0.04, 0, -0.2), "hips": (0, 12, -6), "spine": (0, 6, -4), "chest": (0, 10, -6), "neck": (0, -8, 0), "head": (0, -14, 4)}
A_RISE = {"hips@": (-0.1, 0.02, -0.02), "hips": (0, -2, -8), "spine": (0, -6, -4), "chest": (0, -12, -6), "neck": (0, -4, 0), "head": (0, -20, 0), "jaw": (0, 14, 0)}
A_COCK = {"hips@": (-0.16, 0.03, -0.04), "hips": (0, -6, -10), "spine": (0, -10, -4), "chest": (0, -18, -4), "neck": (0, 2, 0), "head": (0, -26, 0), "jaw": (0, 30, 0)}
A_SLAM = {"hips@": (0.22, -0.02, -0.4), "hips": (0, 26, 6), "spine": (0, 16, 4), "chest": (0, 24, 4), "neck": (0, -18, 0), "head": (0, -22, 0), "jaw": (0, 26, 0)}
ATTACK = Keys([(1, P_({})), (8, P_(A_DIP)), (16, P_(pblend(A_DIP, A_RISE, 0.75))), (22, P_(A_COCK), "hold"), (26, P_(A_COCK, {"chest": (0, -2, 0), "head": (0, -3, 0)}), "hold"),
               (27, P_(pblend(A_COCK, A_SLAM, 0.45))), (28, P_(pblend(A_COCK, A_SLAM, 0.9))), (F_HIT, P_(A_SLAM)),
               (31, P_(A_SLAM, {"hips@": (0, 0, 0.04), "chest": (0, -3, 0)})), (38, P_(A_SLAM, {"jaw": (0, -14, 0), "head": (0, -6, 0)}), "hold"),
               (48, P_(pscale(A_SLAM, 0.45), {"hips@": (-0.05, 0, 0.02), "chest": (0, -4, 0)})), (58, P_({"hips@": (0, 0, 0.01)})), (64, P_({}), "hold")])
A_SUCC = {"root": -1.0, "hips": -1.0, "spine": -0.6, "chest": -0.2, "neck": 0.3, "head": 0.8, "jaw": 1.0, "clav_": 0.0}
# the club: grip point G (armature space), angle a in the body plane (from +X; 90 = up, 180 = back), yaw psi
CLUB_K = Keys([(1, {"G": tuple(G_IDLE), "a": (-1.0,), "psi": (0.0,)}),
               (8, {"G": (0.56, -0.72, 1.42), "a": (-14.0,), "psi": (-14.0,)}),
               (16, {"G": (0.62, -0.56, 2.42), "a": (74.0,), "psi": (-24.0,)}),
               (22, {"G": (0.02, -0.2, 3.38), "a": (198.0,), "psi": (4.0,)}, "hold"),
               (26, {"G": (-0.06, -0.2, 3.42), "a": (206.0,), "psi": (4.0,)}, "hold"),
               (27, {"G": (0.32, -0.16, 3.5), "a": (140.0,), "psi": (4.0,)}),
               (28, {"G": (0.88, -0.14, 2.7), "a": (52.0,), "psi": (4.0,)}),
               (F_HIT, {"G": (1.08, -0.14, 1.02), "a": (-28.0,), "psi": (5.0,)}),
               (31, {"G": (1.06, -0.14, 0.98), "a": (-29.0,), "psi": (5.0,)}),
               (38, {"G": (1.04, -0.15, 1.0), "a": (-28.0,), "psi": (5.0,)}, "hold"),
               (46, {"G": (0.86, -0.36, 1.38), "a": (-12.0,), "psi": (-6.0,)}),
               (56, {"G": (0.66, -0.8, 1.36), "a": (-26.0,), "psi": (-24.0,)}),
               (64, {"G": tuple(G_IDLE), "a": (-1.0,), "psi": (0.0,)}, "hold")])
F_LJOIN, F_LOFF = 11, 48                      # the left hand on the shaft


def attack(f):
    p = ATTACK.at(f, A_SUCC)
    if f >= 38:                                # the recovery trails more (looser after the effort)
        q = ATTACK.at(f, {k: v * 2.2 for k, v in A_SUCC.items()})
        for k in ("head", "neck", "jaw"):
            p[k] = q[k]
    # feet: the left foot lifts in the rise and STOMPS forward at 27; steps back 44-52; right heel peels in the slam
    lk = Keys([(1, {"f": tuple(FEET_ST["L"][0]), "p": (0.0,)}), (12, {"f": (0.02, 0.44, ANK_Z), "p": (0.0,)}), (20, {"f": (0.08, 0.42, 0.36), "p": (18.0,)}, "hold"),
               (25, {"f": (0.12, 0.42, 0.4), "p": (20.0,)}, "hold"), (27, {"f": (0.5, 0.4, ANK_Z), "p": (-4.0,)}), (28, {"f": (0.5, 0.4, ANK_Z), "p": (0.0,)}, "hold"),
               (44, {"f": (0.5, 0.4, ANK_Z), "p": (0.0,)}, "hold"), (48, {"f": (0.3, 0.42, 0.3), "p": (12.0,)}), (53, {"f": tuple(FEET_ST["L"][0]), "p": (0.0,)}, "hold")])(f)
    rp = 30.0 * ease_seg(f, 27, 31, "out") * (1 - ease_seg(f, 44, 54))
    rft = toe_ankle(FEET_ST["R"][0] + Matrix.Rotation(math.radians(FEET_ST["R"][2]), 3, "Z") @ V((TOE[0], 0, TOE[1] - ANK_Z)), rp, FEET_ST["R"][2])
    plant(p, {"L": (V(lk["f"]), lk["p"][0], FEET_ST["L"][2]), "R": (rft, rp, FEET_ST["R"][2])})
    c = CLUB_K.at(f)
    G, d = V(c["G"]), club_dir(c["a"][0], c["psi"][0])
    if f <= 8 or f >= 56:                      # planted on the ground at either end: rest the ice head on the snow
        w = 1.0 - ease_seg(f, 4, 8) if f <= 8 else ease_seg(f, 56, 63)
        d = d.lerp(club_down(G, H_IDLE), w).normalized()
    grip(p, "R", G, d, V((-0.2, -1.0, -0.5)) if f < 34 else POLE_R)
    # the left hand joins on the shaft (closer to the pommel), then lets go in the recovery
    wl = ease_seg(f, F_LJOIN - 5, F_LJOIN, "smooth") * (1 - ease_seg(f, F_LOFF, F_LOFF + 6))
    if wl > 0:
        Gl = G - d * 0.26
        q = dict(p)
        grip(q, "L", Gl, d, V((0.0, 1.0, -0.6)))
        for k in ("uarm_L", "farm_L", "hand_L"):
            p[k] = tuple(a_ + (b_ - a_) * wl for a_, b_ in zip(_vec(p.get(k, (0, 0, 0))), q[k]))
    p["!boost"] = 0.22 * ease_seg(f, 16, 24) * (1 - ease_seg(f, 30, 40))
    return p


# ---- death (90 f; frames 1..90)
D_HIT = {"hips@": (-0.12, 0, -0.08), "hips": (0, -8, 4), "spine": (0, -6, 0), "chest": (0, -16, 6), "neck": (0, -8, 0), "head": (0, -20, 10), "jaw": (0, 26, 0),
         "clav_L": (8, 0, 0), "uarm_L": (16, 18, 0), "farm_L": (0, -44, 0), "hand_L": (0, -14, 0)}
D_STAG = {"hips@": (-0.24, 0.02, -0.14), "hips": (0, -4, 8), "spine": (0, -2, 0), "chest": (0, -6, 8), "neck": (0, -4, 0), "head": (0, -10, 14), "jaw": (0, 20, 0),
          "clav_L": (5, 0, 0), "uarm_L": (12, 12, 0), "farm_L": (0, -36, 0), "hand_L": (0, -8, 0)}
D_SAG = {"hips@": (-0.16, 0.02, -0.42), "hips": (0, 14, 6), "spine": (0, 8, 0), "chest": (0, 12, 4), "neck": (0, 4, 0), "head": (0, 6, 8), "jaw": (0, 12, 0),
         "uarm_L": (10, 4, 0), "farm_L": (0, -20, 0)}
D_FALL = {"hips@": (0.4, 0.02, -0.72), "hips": (0, 48, 4), "spine": (0, 8, 0), "chest": (0, 6, 2), "neck": (0, -14, 0), "head": (0, -18, 20), "jaw": (0, 16, 0),
          "uarm_L": (30, -100, 0), "farm_L": (0, -20, 0)}
D_DOWN = {"hips@": (1.0, 0.04, -1.02), "hips": (0, 86, 4), "spine": (0, 2, 0), "chest": (0, -2, 0), "neck": (0, -30, 0), "head": (0, -14, 52), "jaw": (0, 18, 0),
          "uarm_L": (44, -120, 0), "farm_L": (0, -10, 0), "hand_L": (0, 20, 0)}
DEATH = Keys([(1, P_({})), (4, P_(D_HIT)), (8, P_(pblend(D_HIT, D_STAG, 0.7))), (12, P_(D_STAG)), (18, P_(D_SAG)), (23, P_(D_SAG, {"hips": (0, 2, 0), "head": (0, 4, 0)}), "hold"),
              (32, P_(D_FALL)), (40, P_(D_DOWN)), (42, P_(D_DOWN, {"hips@": (0, 0, 0.07), "chest": (0, -4, 0), "head": (0, -6, 0)})), (46, P_(D_DOWN)),
              (90, P_(D_DOWN), "hold")])
D_SUCC = {"hips": -0.6, "spine": -0.3, "chest": 0.0, "neck": 0.6, "head": 1.2, "jaw": 1.5, "clav_": 0.6, "uarm_": 1.0, "farm_": 1.8, "hand_": 2.6}
# the club in the right fist: dragged, then flung forward as it topples; it crashes down ahead with the body
D_CLUB = Keys([(1, {"G": tuple(G_IDLE), "a": (-1.0,), "psi": (0.0,)}), (4, {"G": (0.5, -0.9, 1.5), "a": (-20.0,), "psi": (-30.0,)}),
               (12, {"G": (0.32, -0.92, 1.3), "a": (-30.0,), "psi": (-30.0,)}), (20, {"G": (0.5, -0.9, 0.95), "a": (-1.0,), "psi": (-20.0,)}),
               (32, {"G": (1.4, -0.95, 1.2), "a": (10.0,), "psi": (-10.0,)}), (40, {"G": (2.3, -0.95, 0.16), "a": (-1.0,), "psi": (-4.0,)}),
               (42, {"G": (2.32, -0.95, 0.24), "a": (-1.0,), "psi": (-4.0,)}), (45, {"G": (2.34, -0.95, 0.15), "a": (-1.0,), "psi": (-4.0,)}, "hold"),
               (90, {"G": (2.34, -0.95, 0.15), "a": (-1.0,), "psi": (-4.0,)}, "hold")])


def death(f):
    p = DEATH.at(f, D_SUCC)
    f2 = f - (f % 2)                           # a stepped shiver as the frost takes it
    sh = ease_seg(f, 44, 50) * (1 - ease_seg(f, 58, 70))
    p = padd(p, {"chest": (1.2 * math.sin(f2 * 2.3) * sh, 0, 0), "head": (2.0 * math.sin(f2 * 2.9) * sh, 0, 0)})
    # feet: the right foot steps back in the stagger; both heels peel and the toes pivot as it topples
    rx = -0.05 - 0.3 * ease_seg(f, 5, 10)
    arc = math.sin(math.pi * clamp((f - 5) / 5))
    pit = 74.0 * ease_seg(f, 24, 40, "in")
    feet = {}
    for s, (pos, pp, yw) in FEET_ST.items():
        base = V(pos) + (V((rx + 0.05, 0, 0.12 * arc)) if s == "R" else V((0, 0, 0)))
        toe = base + Matrix.Rotation(math.radians(yw), 3, "Z") @ V((TOE[0], 0, TOE[1] - ANK_Z))
        a_ = toe_ankle(toe, pit, yw) if pit > 0 else base
        feet[s] = (a_, pit + (10 * arc if s == "R" else 0.0), yw)
    plant(p, feet)
    c = D_CLUB.at(f)
    G, d = V(c["G"]), club_dir(c["a"][0], c["psi"][0])
    if f <= 6:
        d = d.lerp(club_down(G, H_IDLE), 1.0 - ease_seg(f, 1, 6)).normalized()
    grip(p, "R", G, d, V((0.3, -1.0, -0.4)), soft=0.05)
    p["!stone"] = 1.06 * ease_seg(f, 18, 52, "smooth")
    p["!erode"] = 1.03 * ease_seg(f, 50, 84, "lin")
    p["!dim"] = ease_seg(f, 40, 56)
    p["!boost"] = 0.0
    k = ease_seg(f, 70, 86)
    p["shadow%"] = (-0.999 * k, -0.999 * k, 0)
    return p


# ------------------------------------------------------------------ FX helpers
def mk_puff(name, mat, seed_, ink=0.03):
    ob = mesh_obj(name, lumpy(1.0, 0.22, 2, seed_=seed_), mat, smooth=True)
    tn.add_ink(ob, M_PUFF_INK, ink)
    ob.visible_shadow = False
    return ob


def travel_puff(name, mat, p0, vel, f0, life, s0, s1, heat=False, drag=0.9, rise=0.0, seed_=0, every=2):
    ob = mk_puff(name, mat, seed_)
    hidden_until(ob, f0)
    pos = V(p0)
    v = V(vel)
    for f in range(f0, f0 + life + 1):
        u = (f - f0) / life
        if (f - f0) % every == 0 or f == f0 + life:
            tn.key(ob, f, loc=pos.copy(), scale=s0 + (s1 - s0) * (1 - (1 - u) ** 2), heat=(max(0.0, 1.0 - u * 1.6) if heat else 0.0))
        pos += v / FPS
        v *= drag
        v.z += rise / FPS
    tn.key(ob, 1, erode=0.0)
    tn.key(ob, f0 + int(life * 0.58), erode=0.0)
    tn.key(ob, f0 + life, erode=1.02)
    tn.key(ob, f0 + life, scale=s1 * 0.8)
    tn.key(ob, f0 + life + 1, scale=0.0)
    return ob


def spike(name, base, lean_dir, L, r, f0, rise=3, hold=12, sink=14, seed_=0, mat=None, n=1):
    """an ice spike (n > 1: a cluster) erupting from the ground at base, leaning along lean_dir: shoots up
    (overshoot), holds, then sinks back while eroding; stays hidden before f0. Mesh origin at its base."""
    d = (V((0, 0, 1)) + V(lean_dir)).normalized()
    bm = crystal_bm(V((0, 0, -0.06)), d, L, r, 6, seed_=seed_) if n == 1 else crystal_cluster_bm(V((0, 0, -0.06)), d, n, L, r, spread=0.5, seed_=seed_)
    ob = mesh_obj(name, bm, mat or M_SPIKE, smooth=False, ink=0.01)
    ob.visible_shadow = False
    ob["erode"] = 0.0
    hidden_until(ob, f0)
    tn.key(ob, f0, loc=V(base) - d * L * 0.7, scale=0.6, erode=0.0)
    tn.set_interp(ob, f0, "BACK", "EASE_OUT")
    tn.key(ob, f0 + rise, loc=V(base), scale=1.0)
    tn.key(ob, f0 + rise + hold, loc=V(base) - d * L * 0.05, erode=0.0)
    tn.set_interp(ob, f0 + rise + hold, "QUAD", "EASE_IN")
    tn.key(ob, f0 + rise + hold + sink, loc=V(base) - d * L * 0.55, erode=1.02)
    tn.key(ob, f0 + rise + hold + sink, scale=0.85)
    tn.key(ob, f0 + rise + hold + sink + 1, scale=0.0)
    return ob


def chunk_bm(r, seed_):
    """a broken ice / frozen-flesh chunk: a lumpy faceted rock."""
    return lumpy(r, 0.35, 1, seed_=seed_)


def tumble(name, mats, p0, vel, f0, life, size, seed_=0, grav=9.0, ink=0.008):
    """a chunk flung from p0: tumbles under gravity, bounces once, shrinks + erodes over its last 40%."""
    rnd = random.Random(seed_)
    ob = mesh_obj(name, chunk_bm(1.0, seed_), mats, smooth=False, ink=ink)
    ob.visible_shadow = False
    ob.rotation_mode = "XYZ"
    hidden_until(ob, f0)
    pos, v = V(p0), V(vel)
    rot = V((rnd.uniform(0, 6), rnd.uniform(0, 6), rnd.uniform(0, 6)))
    spin = V((rnd.uniform(-9, 9), rnd.uniform(-9, 9), rnd.uniform(-9, 9)))
    for f in range(f0, f0 + life + 1):
        u = (f - f0) / life
        sc = size * (1.0 if u < 0.6 else max(0.05, (1 - u) / 0.4))
        tn.key(ob, f, loc=pos.copy(), rot=Euler(rot), scale=sc)
        v.z -= grav / FPS
        pos += v / FPS
        rot += spin / FPS
        if pos.z < size * 0.6:
            pos.z = size * 0.6
            v = V((v.x * 0.45, v.y * 0.45, abs(v.z) * 0.3))
            spin *= 0.5
    tn.key(ob, 1, erode=0.0)
    tn.key(ob, f0 + int(life * 0.6), erode=0.0)
    tn.key(ob, f0 + life, erode=1.02)
    tn.key(ob, f0 + life + 1, scale=0.0)
    return ob


def sweep_bm(outer, inner, T=0.04):
    """a volumetric smear between two point rows (outer = the cutting edge): UV.x 0 tail -> 1 head, UV.y 0 inner ->
    1 outer; a diamond section (ridge thickness T toward the middle)."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    n = len(outer)
    rows = []
    for i in range(n):
        o, q = V(outer[i]), V(inner[i])
        nn = (V(outer[min(i + 1, n - 1)]) - V(outer[max(i - 1, 0)])).cross(o - q)
        nn = nn.normalized() if nn.length > 1e-6 else V((0, 0, 1))
        w = math.sin(math.pi * min(1.0, (i / (n - 1)) * 1.15)) ** 0.5 + 0.05
        mid = q.lerp(o, 0.6)
        rows.append([bm.verts.new(q), bm.verts.new(mid + nn * T * w), bm.verts.new(o), bm.verts.new(mid - nn * T * w)])
    vv = (0.0, 0.5, 1.0, 0.5)
    for i in range(n - 1):
        A, B = rows[i], rows[i + 1]
        u0, u1 = i / (n - 1), (i + 1) / (n - 1)
        for k in range(4):
            k1 = (k + 1) % 4
            f = bm.faces.new((A[k], A[k1], B[k1], B[k]))
            for lp, uv in zip(f.loops, ((u0, vv[k]), (u0, vv[k1]), (u1, vv[k1]), (u1, vv[k]))):
                lp[uvl].uv = uv
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


# ------------------------------------------------------------------ stations
GX, GY = 10.0, 10.0
ORIG = {"Idle": V((0, 0, 0)), "Roam": V((GX, 0, 0)), "Move": V((2 * GX, 0, 0)), "Attack": V((0.5 * GX, -GY, 0)), "Death": V((1.5 * GX + 1.0, -GY, 0))}
END = 100
FR12 = lambda a, b: [int(round(a + (b - a) * k / 11)) for k in range(12)]  # noqa: E731
SHOTS = {}
TOWARD_MOB = lambda: LW(V((0, 0, 0)), YAW, (-1, 0, 0))  # noqa: E731
POSES = {}


def new_rig(st):
    R_ = jotun(f"HRT_{st}_Rig", ORIG[st], YAW)
    if K[0] is None:
        K[0] = R_
    return R_


# ---- Idle
station("Idle")
O = ORIG["Idle"]
RI = new_rig("Idle")
POSES["Idle"] = clip_v2(RI, "hrimthurs_idle", 72, idle, loop=True, cloth=cloth())[1]
fx_space("HRT_Idle_Space", O, YAW)
for k in range(4):                        # frost breath on each exhale (looping)
    f0 = 1 + (k % 2) * 36 + (k // 2) * 5
    mouth = bone_pt(RI, idle(f0 - 1), "head", (0.92, 0.0, 2.74))
    loop_puff(f"HRT_Idle_Breath{k}", M_SNOW, 72, f0, 22,
              lambda u, m=mouth, k=k: m + V((0.12 + 0.35 * u, (0.06 if k % 2 else -0.06) * u, -0.08 * u + 0.12 * u * u)),
              lambda u: 0.02 + 0.06 * math.sin(math.pi * min(1.0, u * 1.1)), ink_mat=M_PUFF_INK, ink=0.012, seed_=k)
label("Idle", "IDLE  leans on the club, breathes frost, sniffs", O + V((0, -3.4, 0.05)))
SHOTS["Idle"] = (LW(O, YAW, (0.5, -0.3, 1.5)), 7.6, [1, 8, 16, 20, 24, 27, 30, 34, 40, 46, 54, 64], "Idle")
SHOTS["Head"] = (LW(O, YAW, (0.7, 0, 2.85)), 1.9, FR12(1, 67), "Idle")
SHOTS["GameView"] = (LW(O, YAW, (0.4, 0, 1.2)), 14.0, [1, 20, 30, 50], "Idle")

# ---- Roam
station("Roam")
O = ORIG["Roam"]
RR = new_rig("Roam")
POSES["Roam"] = clip_v2(RR, "hrimthurs_roam", N_ROAM, roam, loop=True, cloth=cloth(wind=lambda t: V((-D_ROAM / 63 * FPS, 0, 0))))[1]
fx_space("HRT_Roam_Space", O, YAW)
for k in range(0, 96, 8):                 # snow kicked up where the dragged ice head ploughs
    hd = club_pt(roam(k), CLUB_L)
    loop_puff(f"HRT_Roam_Plough{k:02d}", M_SNOW, 96, k + 1, 16,
              lambda u, h=hd: V((h.x - 0.2 - 0.45 * u, h.y + 0.08 * math.sin(u * 5), 0.06 + 0.12 * u)),
              lambda u: 0.03 + 0.05 * math.sin(math.pi * u), ink_mat=M_PUFF_INK, ink=0.012, seed_=200 + k)
label("Roam", "ROAM  lumbering amble, club drags", O + V((0, -3.4, 0.05)))
SHOTS["Roam"] = (LW(O, YAW, (-0.3, -0.3, 1.8)), 7.2, FR12(1, 89), "Roam")
SHOTS["GameRoam"] = (LW(O, YAW, (0.0, 0, 1.2)), 14.0, [1, 24, 48, 72], "Roam")

# ---- Move
station("Move")
O = ORIG["Move"]
RM = new_rig("Move")
POSES["Move"] = clip_v2(RM, "hrimthurs_move", N_RUN, move, loop=True, cloth=cloth(wind=lambda t: V((-D_RUN / 13 * FPS, 0, 0))))[1]
fx_space("HRT_Move_Space", O, YAW)
for k in range(0, END - 20, N_RUN):
    for s, fc in (("L", 1), ("R", 15)):
        y = 0.42 if s == "L" else -0.44
        puffs(f"HRT_Move_Thud{k:03d}{s}_", V((0.12 + D_RUN / 2 - 0.1, y, 0.0)), k + fc, 5, M_SNOW, r=0.42, size=(0.08, 0.14), life=(12, 18), rise=0.15,
              dirv=V((-1, 0, 0.15)), ink_mat=M_PUFF_INK, spread_z=(0.0, 0.35))
label("Move", "MOVE  heavy charge", O + V((0, -3.4, 0.05)))
SHOTS["Move"] = (LW(O, YAW, (0.4, -0.2, 1.8)), 7.2, [1, 3, 5, 8, 10, 12, 15, 17, 19, 22, 24, 26], "Move")
SHOTS["GameMove"] = (LW(O, YAW, (0.2, 0, 1.2)), 14.0, [1, 5, 11, 18], "Move")

# ---- Attack (glacier slam)
station("Attack")
O = ORIG["Attack"]
RA = new_rig("Attack")
POSES["Attack"] = clip_v2(RA, "hrimthurs_attack", 63, lambda t: attack(t + 1), cloth=cloth())[1]
HEAD_AT = lambda f: club_pt(attack(f), CLUB_L)  # noqa: E731
TIP = HEAD_AT(F_HIT)
HIT = V((TIP.x, TIP.y, 0.0))
print("ATTACK hit point", tuple(round(x, 3) for x in TIP), "grip", tuple(round(x, 3) for x in grip_pt(attack(F_HIT))))
PLL = V((HIT.x + 0.75, 0.0, 0))
PL = LW(O, YAW, PLL)
proot, parm = player(f"{PFX}_Attack_Player", PL, TOWARD_MOB())
flinch(proot, F_HIT + 1, LW(V((0, 0, 0)), YAW, (0.4, 0.0, 0)), PL, sq=(1.15, 1.15, 0.82))
tn.key(proot, F_HIT + 34, loc=PL)
fx_space("HRT_Attack_Space", O, YAW)
rnd = random.Random(13)
# -- telegraph: frost motes spiral into the ice head during the rise + hold (the club charges)
for k in range(16):
    f0 = 12 + k
    a0 = rnd.uniform(0, TAU)
    ob = mesh_obj(f"HRT_Attack_Charge{k:02d}", ico((0, 0, 0), 1.0, 1), M_MOTE, smooth=True)
    ob.visible_shadow = False
    hidden_until(ob, f0)
    for j in range(0, 9):
        u = j / 8
        c = HEAD_AT(min(f0 + j, 26))
        rr = 0.75 * (1 - u) + 0.05
        ang = a0 + u * 4.0
        tn.key(ob, f0 + j, loc=c + V((math.cos(ang) * rr, math.sin(ang) * rr, 0.35 * (1 - u) * math.sin(ang * 0.7))), scale=0.035 * math.sin(math.pi * min(1.0, u * 1.15)) + 0.006)
    tn.key(ob, f0 + 9, scale=0.0)
for k in range(6):                        # rime crackling off the charged head (small flashes, no stars)
    f0 = 19 + k
    c = HEAD_AT(min(f0, 26))
    flash(f"HRT_Attack_Crackle{k}", c + V((rnd.uniform(-0.25, 0.25), rnd.uniform(-0.25, 0.25), rnd.uniform(-0.1, 0.25))), f0, 0.05, 2, mat=M_FLASH)
# -- the slam smear: the ice head's real arc (sub-frame samples 26 -> 29), a volumetric crescent behind it
outer, inner = [], []
for i in range(19):
    fs = 26 + 3.0 * i / 18
    fa, fb = int(math.floor(fs)), min(int(math.floor(fs)) + 1, F_HIT)
    u = fs - fa
    pa, pb = attack(fa), attack(fb)
    wdt = 0.08 + 0.72 * (i / 18) ** 0.7
    o = club_pt(pa, CLUB_L + 0.32).lerp(club_pt(pb, CLUB_L + 0.32), u)
    q = club_pt(pa, CLUB_L + 0.32 - wdt).lerp(club_pt(pb, CLUB_L + 0.32 - wdt), u)
    outer.append(o)
    inner.append(q)
for nm, mt, off, sc in (("Smear", M_SMEAR, V((0, 0, 0)), 1.0),):
    ob = mesh_obj(f"HRT_Attack_{nm}", sweep_bm([p + off for p in outer], [p + off for p in inner], T=0.14), [mt], smooth=True)
    ob.visible_shadow = False
    hidden_until(ob, 26)
    tn.key(ob, 26, scale=1.0, reach=0.05, tail=-0.01, fade=0.0)
    tn.key(ob, 27, reach=0.4)
    tn.key(ob, 28, reach=0.82)
    tn.key(ob, F_HIT, reach=1.01, tail=-0.01)
    tn.key(ob, F_HIT + 1, tail=0.15, fade=0.0)
    tn.set_interp(ob, F_HIT + 1, "QUAD", "EASE_IN")
    tn.key(ob, F_HIT + 6, tail=1.0, fade=1.0)
    tn.key(ob, F_HIT + 7, scale=0.0)
speed_lines("HRT_Attack_Speed", lambda f: HEAD_AT(f) + V((0, 0, 0.3)), 27, 28, V((0.6, 0, -1)), M_STREAK, per=1, L=(0.6, 1.0), zs=(-0.2, 0.3), spread=0.3, life=3, w=0.03)
# -- IMPACT: flash, a forward fan of ice spikes erupting in 5 waves, a centre crown of spikes, ice shards, frost clouds
flash("HRT_Attack_Flash", HIT + V((0, 0, 0.3)), F_HIT, 0.2, 3, mat=M_FLASH)
k_ = 0
for ring, (rad, n, L0, spread) in enumerate(((0.5, 6, 0.95, math.pi), (0.95, 5, 1.05, 0.9), (1.4, 6, 0.9, 0.85), (1.85, 6, 0.72, 0.8), (2.3, 7, 0.55, 0.75))):
    f0 = F_HIT + (0 if ring == 0 else 1 + int(ring * 1.6))
    for j in range(n):
        a = (-spread + 2 * spread * (j + 0.5) / n) + rnd.uniform(-0.12, 0.12) if ring else j / n * TAU + rnd.uniform(-0.2, 0.2)
        rr = rad * rnd.uniform(0.88, 1.1)
        base = HIT + V((math.cos(a) * rr, math.sin(a) * rr, 0.0))
        lean = V((math.cos(a), math.sin(a), 0)) * rnd.uniform(0.35, 0.7)
        spike(f"HRT_Attack_Spike{k_:02d}", base, lean, L0 * rnd.uniform(0.8, 1.15), 0.15 - 0.014 * ring, f0 + rnd.randint(0, 1),
              rise=3, hold=12 - ring, sink=14, seed_=300 + k_, n=3 if ring < 3 else 2)
        k_ += 1
for j in range(8):                        # small shards between the big spikes (density, sparkle)
    a = rnd.uniform(-1.0, 1.0)
    rr = rnd.uniform(0.6, 2.2)
    base = HIT + V((math.cos(a) * rr, math.sin(a) * rr, 0.0))
    spike(f"HRT_Attack_SpikeS{j}", base, V((math.cos(a), math.sin(a), 0)) * 0.9, rnd.uniform(0.28, 0.4), 0.07, F_HIT + 1 + int(rr * 2.2), rise=2, hold=8, sink=10, seed_=400 + j)
shards("HRT_Attack_Shard", HIT + V((0, 0, 0.15)), F_HIT, 18, [M_SHARD, M_SPIKE], speed=(2.2, 4.6), up=(1.8, 4.0), life=(12, 18), L=0.14, W=0.045, grav=9.0, ink=0.005,
       dirv=V((1, 0, 0)), cone=1.6)
for k in range(14):                       # frost clouds rolling out along the ground in the fan
    a = rnd.uniform(-1.1, 1.1) if k < 11 else rnd.uniform(1.8, 4.4)
    sp = rnd.uniform(2.2, 3.6) if k < 11 else rnd.uniform(1.0, 1.6)
    travel_puff(f"HRT_Attack_Cloud{k:02d}", M_FROST, HIT + V((math.cos(a) * 0.2, math.sin(a) * 0.2, 0.12)), V((math.cos(a) * sp, math.sin(a) * sp, 0.25)),
                F_HIT + rnd.randint(0, 2), rnd.randint(18, 24), 0.06, rnd.uniform(0.13, 0.2), heat=True, drag=0.88, rise=0.15, seed_=500 + k)
for k in range(8):                        # cold mist lingering low among the spikes
    a = rnd.uniform(-0.9, 0.9)
    rr = rnd.uniform(0.5, 2.0)
    travel_puff(f"HRT_Attack_Mist{k}", M_SNOW, HIT + V((math.cos(a) * rr, math.sin(a) * rr, 0.08)), V((rnd.uniform(-0.2, 0.2), rnd.uniform(-0.2, 0.2), 0.12)),
                F_HIT + 8 + k * 2, 20, 0.05, rnd.uniform(0.1, 0.14), drag=0.95, rise=0.04, seed_=600 + k)
for k in range(5):                        # snow + ice crumbs off the club as it is hauled out
    f0 = 40 + k * 2
    shards(f"HRT_Attack_Crumb{k}_", club_pt(attack(f0), CLUB_L), f0, 2, [M_SHARD], speed=(0.3, 0.9), up=(0.0, 0.6), life=(9, 12), L=0.06, W=0.03, grav=9.0)
label("Attack", "ATTACK  glacier slam", O + V((1.0, -3.8, 0.05)))
SHOTS["Attack"] = (LW(O, YAW, (1.2, -0.1, 1.9)), 9.6, [1, 8, 14, 18, 22, 26, 27, 28, 29, 31, 36, 46], "Attack")
SHOTS["AttackHit"] = (LW(O, YAW, (2.3, 0, 0.5)), 4.4, [28, 29, 30, 31, 32, 34, 36, 39, 42, 46, 52, 60], "Attack")
SHOTS["GameAttack"] = (LW(O, YAW, (1.4, 0, 0.9)), 14.0, [8, 22, 29, 34], "Attack")

# ---- Death (topples, freezes solid, shatters)
station("Death")
O = ORIG["Death"]
RD = new_rig("Death")
POSES["Death"] = clip_v2(RD, "hrimthurs_death", 89, lambda t: death(t + 1), cloth=cloth())[1]
fx_space("HRT_Death_Space", O, YAW)
rnd = random.Random(23)
F_CRASH = 40
PD = death(50)
body_pts = []
for bn, co in (("foot_L", (0.1, 0.42, 0.1)), ("foot_R", (0.1, -0.42, 0.1)), ("shin_L", (0.06, 0.41, 0.5)), ("shin_R", (0.06, -0.41, 0.5)),
               ("thigh_L", (0.05, 0.37, 1.15)), ("thigh_R", (0.05, -0.37, 1.15)), ("hips", (0.02, 0, 1.45)), ("belly", (0.3, 0, 1.68)),
               ("spine", (0.06, 0, 1.9)), ("hand_L", (0.31, 0.94, 1.2)), ("hand_R", (0.31, -0.94, 1.2)), ("farm_L", (0.24, 0.93, 1.7)), ("farm_R", (0.24, -0.93, 1.7)),
               ("chest", (0.14, 0, 2.3)), ("uarm_L", (0.17, 0.84, 2.25)), ("uarm_R", (0.17, -0.84, 2.25)), ("chest", (0.0, 0, 2.6)), ("head", (0.62, 0, 2.94))):
    body_pts.append((bn, bone_pt(RD, PD, bn, co), SG(V(co))))
# crash: a snow burst all along where it lands + the club head
for k, (bn, pt, sg) in enumerate(body_pts[::2]):
    for j in range(3):
        a = rnd.uniform(0, TAU)
        travel_puff(f"HRT_Death_Crash{k}{j}", M_SNOW, V((pt.x + math.cos(a) * 0.35, pt.y + math.sin(a) * 0.35, 0.06)), V((math.cos(a) * 1.4, math.sin(a) * 1.4, 0.1)),
                    F_CRASH - 1 + int(sg * 3), rnd.randint(14, 18), 0.1, rnd.uniform(0.2, 0.26), drag=0.84, rise=0.02, seed_=900 + k * 3 + j)
CH = club_pt(death(46), CLUB_L)
puffs("HRT_Death_ClubCrash", V((CH.x, CH.y, 0.0)), F_CRASH, 6, M_SNOW, r=0.6, size=(0.08, 0.14), life=(16, 22), rise=0.2, ink_mat=M_PUFF_INK, spread_z=(0.0, 0.35))
shards("HRT_Death_CrashIce", V((CH.x, CH.y, 0.2)), F_CRASH, 8, [M_SHARD], speed=(1.2, 2.6), up=(1.0, 2.6), life=(10, 16), L=0.12, W=0.04, grav=9.0)
# the shatter: chunks pop off feet-first as the erode front climbs the frozen body (erode 50 -> 86, egrad 0.5)
for k, (bn, pt, sg) in enumerate(body_pts):
    f0 = 50 + int(20 * sg)
    for j in range(3 if bn not in ("chest", "hips", "belly") else 5):
        a = rnd.uniform(0, TAU)
        vel = V((math.cos(a) * rnd.uniform(0.6, 1.6), math.sin(a) * rnd.uniform(0.6, 1.6), rnd.uniform(1.6, 3.2)))
        p0 = pt + V((rnd.uniform(-0.15, 0.15), rnd.uniform(-0.15, 0.15), rnd.uniform(0.0, 0.2)))
        tumble(f"HRT_Death_Chunk{k:02d}{j}", [M_CHUNK_ICE if (j + k) % 3 == 0 else M_CHUNK_SKIN], p0, vel, f0 + rnd.randint(0, 2), rnd.randint(12, 16),
               rnd.uniform(0.07, 0.13), seed_=700 + k * 7 + j)
    if k % 2 == 0:
        travel_puff(f"HRT_Death_Frost{k:02d}", M_FROST, pt + V((0, 0, 0.1)), V((rnd.uniform(-0.3, 0.3), rnd.uniform(-0.3, 0.3), 0.5)), f0 + 1, 16, 0.04,
                    rnd.uniform(0.1, 0.15), heat=True, drag=0.92, rise=0.2, seed_=800 + k)
for k in range(16):                       # frost motes drifting up off the shattering body
    bn, pt, sg = body_pts[k % len(body_pts)]
    ob = mesh_obj(f"HRT_Death_Mote{k:02d}", ico((0, 0, 0), 1.0, 1), M_MOTE, smooth=True)
    ob.visible_shadow = False
    f0 = 52 + int(20 * sg) + rnd.randint(0, 3)
    hidden_until(ob, f0)
    for j in range(0, 15, 2):
        u = j / 14
        tn.key(ob, f0 + j, loc=pt + V((0.1 * math.sin(u * 6 + k), 0.1 * math.cos(u * 5 + k), 0.2 + 1.3 * u)), scale=0.03 * math.sin(math.pi * u) + 0.004)
    tn.key(ob, f0 + 15, scale=0.0)
label("Death", "DEATH  topples, freezes, shatters", O + V((0.8, -3.6, 0.05)))
SHOTS["Death"] = (LW(O, YAW, (1.0, -0.2, 1.5)), 8.4, [1, 4, 9, 14, 20, 26, 32, 40, 46, 56, 70, 86], "Death")
SHOTS["DeathShatter"] = (LW(O, YAW, (1.2, -0.2, 0.4)), 5.0, [40, 46, 50, 54, 58, 62, 66, 70, 74, 78, 84, 90], "Death")
SHOTS["GameDeath"] = (LW(O, YAW, (1.0, 0, 0.8)), 14.0, [10, 36, 60, 80], "Death")

# loop seam check (printed): first frame == last frame for every bone, cloth included
for nm in ("Idle", "Roam", "Move"):
    ps = POSES[nm]

    def jump(a, b):
        return max(abs(x - y) for k in a if not k.startswith("!") for x, y in zip(_vec(a[k]), _vec(b.get(k, a[k]))))
    seam = jump(ps[-2], ps[-1])
    typ = sorted(jump(ps[i], ps[i + 1]) for i in range(len(ps) - 2))
    print("LOOPSEAM", nm, "seam step", round(seam, 3), "| median step", round(typ[len(typ) // 2], 3), "max step", round(typ[-1], 3))
finish(V((GX, -GY / 2, 0)), SHOTS, END, ortho=30.0)
