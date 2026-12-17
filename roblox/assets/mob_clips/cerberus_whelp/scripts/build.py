"""CERBERUS WHELP -- Myth ARPG mob (batch 2, no sheet / reference): a young three-headed hellhound of the underworld
gate, with a serpent for a tail and snakes for a mane. Fast melee; hook = three heads, three bites (fire, frost,
poison), and in death the heads go dark one at a time.

Design: a lean, big-pawed hellhound pup (~0.72 m at the shoulder, ~1.05 m to the head tops, ~1.4 m long + a 0.9 m
serpent tail). Charcoal fur with a smouldering oxblood under-band, a spiked iron collar with a broken chain link
binding the three necks, a mane of seven little ringed serpents rising off the shoulders, fur ruffs at chest /
elbows / hocks, oversized paws with black claws. Three wolf heads, each with its own element read from the top-down
camera by a coloured crown and a glowing mouth + eyes:
  FIRE  (its left)   ember eyes, a crown of 3D cel flame tongues, a lava-lit maw
  FROST (centre)     ice-blue eyes, a crown of faceted ice crystals, rime on the brow
  POISON (its right) acid-green eyes, a ridge of toxic spines, green drool beads hanging off the jaw
The tail is a crimson-ringed serpent with its own head, yellow eyes and fangs. Faces +X.

  blender -b --factory-startup -P scripts/build.py           (saves cerberus_whelp_toon.blend)
  blender -b cerberus_whelp_toon.blend -P scripts/render_sheets.py -- <out_dir> [size] [Shot,...]
  blender cerberus_whelp_toon.blend -P scripts/view.py        (GUI: camera view, rendered, playing)

Clips (one Action each on the station's armature, 30 fps):
  cerberus_whelp_idle           72 f loop  three heads panting out of phase (one sniffs, one growls, one yawns),
                                           mane snakes swaying, tail serpent coiling, weight shifts
  cerberus_whelp_roam           96 f loop  slow sniffing walk (4-beat), heads looking around independently
  cerberus_whelp_move           20 f loop  rotary gallop: spine flexes, ears back, heads low, tail streaming
  cerberus_whelp_attack_fire    40 f       crouch + left head draws back (snarl) | 9-13 lunge | 14 SNAP: a spectral
                                           FIRE jaw (ember fang arches, ink-backed) clamps the player, bursts into
                                           cel fire puffs + embers | head shake 14-20 | recover
  cerberus_whelp_attack_frost   40 f       same beat with the centre head: an ICE jaw of crystal fangs snaps, rime
                                           crystals freeze onto the player, then shatter into ice shards + frost puffs
  cerberus_whelp_attack_poison  40 f       the right head: a VENOM jaw snaps, melts into dripping green goo drops,
                                           venom splash + bubbling green puffs on the player
  (the Attack station plays the three back to back via NLA: fire 1-40, frost 41-80, poison 81-120)
  cerberus_whelp_death          90 f       3 yelp + stagger | 12 the FIRE head goes dark (eyes + maw out, a smoke wisp,
                                           it droops) | 28 the FROST head (a frost wisp) | 44 the POISON head (a green
                                           bubble pops) | 52-66 legs buckle, it collapses onto its side | tail serpent's
                                           last twitch, mane snakes go limp
"""
import os
import random

HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\roblox\assets\mob_clips\cerberus_whelp"
PFX = "CER"
MOB = "cerberus_whelp"
_lib = os.path.join(HERE, "scripts", "mob_lib.py")
exec(compile(open(_lib, encoding="utf-8").read(), _lib, "exec"), globals())  # noqa: S102
random.seed(3303)

# ------------------------------------------------------------------ palette + materials
FUR = body_mat("CER_Fur", [(0.01, 0.007, 0.01), (0.04, 0.022, 0.03), (0.1, 0.042, 0.055), (0.3, 0.09, 0.07)],
               stops=[(0.0, (0.01, 0.007, 0.01)), (0.42, (0.04, 0.022, 0.03)), (0.68, (0.1, 0.042, 0.055)), (0.9, (0.3, 0.09, 0.07))], fw=0.4, lw=0.75, bias=-0.03)
FUR_B = body_mat("CER_FurBelly", [(0.03, 0.006, 0.008), (0.14, 0.025, 0.03), (0.32, 0.07, 0.06)], fw=0.45, lw=0.7)
SKIN = body_mat("CER_Skin", [(0.02, 0.012, 0.016), (0.08, 0.045, 0.055), (0.19, 0.11, 0.12)], fw=0.4, lw=0.75)
CLAW = body_mat("CER_Claw", [(0.006, 0.006, 0.008), (0.035, 0.035, 0.045), (0.14, 0.14, 0.17), (0.45, 0.45, 0.5)], fw=0.4, lw=0.7)
IRON = body_mat("CER_Iron", [(0.015, 0.015, 0.02), (0.07, 0.07, 0.085), (0.2, 0.2, 0.24), (0.55, 0.55, 0.6)], fw=0.35, lw=0.8)
FANG = body_mat("CER_Fang", [(0.36, 0.33, 0.27), (0.75, 0.72, 0.62), (0.96, 0.95, 0.88)])
TONGUE = body_mat("CER_Tongue", [(0.12, 0.01, 0.02), (0.4, 0.05, 0.07), (0.7, 0.18, 0.18)])


def rings(nt, u, v, co):
    return M(nt, "GREATER_THAN", M(nt, "FRACT", M(nt, "MULTIPLY", u, 9.0)), 0.68)


SNAKE = body_mat("CER_Snake", [(0.012, 0.012, 0.01), (0.05, 0.06, 0.04), (0.13, 0.15, 0.09), (0.3, 0.32, 0.2)], fw=0.4, lw=0.75,
                 mix2=(rings, [(0.12, 0.0, 0.01), (0.45, 0.04, 0.04), (0.8, 0.16, 0.1)]))
SNAKE_EYE = body_mat("CER_SnakeEye", [(0.6, 0.45, 0.0), (1.0, 0.85, 0.1), (1.0, 1.0, 0.7)], hot=0.4, fw=0.9, lw=0.1, bias=0.0, strength=1.2, dim_to=(0.05, 0.04, 0.0))
EL = {
    "F": dict(eye=[(0.9, 0.2, 0.0), (1.0, 0.55, 0.05), (1.0, 0.92, 0.6)], maw=[(0.35, 0.03, 0.0), (0.9, 0.3, 0.02), (1.0, 0.7, 0.2)],
              fx=[(0.0, (0.5, 0.06, 0.0)), (0.34, (0.95, 0.32, 0.02)), (0.6, (1.0, 0.68, 0.14)), (0.84, (1.0, 0.96, 0.75))], dark=(0.04, 0.012, 0.005)),
    "C": dict(eye=[(0.15, 0.55, 0.9), (0.45, 0.85, 1.0), (0.9, 1.0, 1.0)], maw=[(0.03, 0.12, 0.25), (0.15, 0.5, 0.85), (0.6, 0.9, 1.0)],
              fx=[(0.0, (0.06, 0.2, 0.45)), (0.34, (0.25, 0.6, 0.92)), (0.6, (0.62, 0.9, 1.0)), (0.84, (0.95, 1.0, 1.0))], dark=(0.01, 0.02, 0.04)),
    "P": dict(eye=[(0.25, 0.7, 0.02), (0.55, 1.0, 0.12), (0.92, 1.0, 0.6)], maw=[(0.06, 0.2, 0.0), (0.3, 0.7, 0.04), (0.7, 1.0, 0.3)],
              fx=[(0.0, (0.1, 0.28, 0.02)), (0.34, (0.3, 0.7, 0.05)), (0.6, (0.62, 1.0, 0.2)), (0.84, (0.92, 1.0, 0.65))], dark=(0.01, 0.025, 0.005)),
}
for k, e in EL.items():
    e["EYE"] = body_mat(f"CER_Eye{k}", e["eye"], stops=even_stops(e["eye"], 0.0, 0.78), hot=0.8, fw=0.9, lw=0.1, bias=0.0, strength=1.35, dim_to=e["dark"])
    e["MAW"] = body_mat(f"CER_Maw{k}", e["maw"], stops=even_stops(e["maw"], 0.0, 0.7), hot=0.5, fw=0.8, lw=0.2, bias=0.05, strength=1.2, dim_to=(0.03, 0.01, 0.012))
    e["FXM"] = fx_mat(f"CER_FX{k}", e["fx"], hot=1.7)
    e["SOLID"] = body_mat(f"CER_Crown{k}", [c for _, c in e["fx"]], stops=e["fx"], hot=0.6, fw=0.6, lw=0.5, bias=0.0, strength=1.1, dim_to=(0.05, 0.04, 0.045))
    e["INK"] = glow(f"CER_FXInk{k}", e["dark"], 1.0, 0.8)
EL["C"]["SOLID"] = body_mat("CER_CrownC", [(0.1, 0.3, 0.5), (0.35, 0.68, 0.9), (0.72, 0.93, 1.0), (0.97, 1.0, 1.0)], hot=0.4, fw=0.6, lw=0.6, bias=0.0, strength=1.1, dim_to=(0.08, 0.1, 0.12))
M_SPARK_W = flat("CER_SparkWhite", (1.0, 0.97, 0.86), 1.9)
M_SMOKE = puff_mat("CER_Smoke", [(0.04, 0.035, 0.04), (0.11, 0.1, 0.11), (0.22, 0.2, 0.21)], fire=[(0.5, 0.1, 0.0), (1.0, 0.45, 0.05), (1.0, 0.82, 0.3)])
M_FIREPUFF = puff_mat("CER_FirePuff", [(0.05, 0.03, 0.03), (0.13, 0.08, 0.07), (0.25, 0.17, 0.14)], fire=[(0.55, 0.1, 0.0), (1.0, 0.45, 0.04), (1.0, 0.85, 0.35)], hot_strength=1.4)
M_FROSTPUFF = puff_mat("CER_FrostPuff", [(0.3, 0.45, 0.6), (0.6, 0.78, 0.9), (0.9, 0.97, 1.0)])
M_VENOMPUFF = puff_mat("CER_VenomPuff", [(0.05, 0.12, 0.02), (0.18, 0.4, 0.05), (0.45, 0.8, 0.15)])
M_DUST = puff_mat("CER_Dust", [(0.06, 0.05, 0.05), (0.15, 0.13, 0.12), (0.28, 0.25, 0.22)])
M_DUST_INK = flat("CER_DustInk", (0.03, 0.025, 0.03), 1.0, ink=True)
M_STREAK = streak_mat("CER_Streak", [(0.35, 0.1, 0.1), (0.8, 0.4, 0.3), (1.0, 0.9, 0.8)], 1.5, 0.8)

# ------------------------------------------------------------------ skeleton (armature space, faces +X)
HEADS = {"F": 1, "C": 0, "P": -1}
NECK0 = {"F": V((0.3, 0.12, 0.8)), "C": V((0.34, 0.0, 0.83)), "P": V((0.3, -0.12, 0.8))}
HEAD0 = {"F": V((0.45, 0.25, 0.94)), "C": V((0.52, 0.0, 1.0)), "P": V((0.45, -0.25, 0.94))}
HS = 1.3
BONES = [("root", (0, 0, 0), None), ("shadow", (0, 0, 0), None), ("hips", (-0.38, 0, 0.62), "root"), ("spine", (-0.1, 0, 0.65), "hips"),
         ("chest", (0.18, 0, 0.68), "spine")]
for h in HEADS:
    BONES += [(f"neck{h}", tuple(NECK0[h]), "chest"), (f"head{h}", tuple(HEAD0[h]), f"neck{h}"), (f"jaw{h}", tuple(HEAD0[h] + V((0.06, 0, -0.035)) * 1.3 - HEAD0[h] * 0.3), f"head{h}"),
              (f"ear{h}", tuple(HEAD0[h] + V((-0.02, 0, 0.06)) * 1.3 - HEAD0[h] * 0.3), f"head{h}")]
for s, y in (("L", 1), ("R", -1)):
    BONES += [(f"fl1_{s}", (0.22, 0.12 * y, 0.6), "chest"), (f"fl2_{s}", (0.2, 0.135 * y, 0.37), f"fl1_{s}"), (f"fl3_{s}", (0.23, 0.14 * y, 0.13), f"fl2_{s}"),
              (f"bl1_{s}", (-0.42, 0.11 * y, 0.6), "hips"), (f"bl2_{s}", (-0.3, 0.13 * y, 0.37), f"bl1_{s}"), (f"bl3_{s}", (-0.45, 0.13 * y, 0.17), f"bl2_{s}")]
TAILP = [V((-0.55, 0, 0.62)), V((-0.7, 0, 0.55)), V((-0.84, 0.04, 0.5)), V((-0.97, 0.1, 0.52)), V((-1.06, 0.12, 0.6)), V((-1.1, 0.1, 0.7))]
for i in range(5):
    BONES.append((f"tail{i}", tuple(TAILP[i]), "hips" if i == 0 else f"tail{i - 1}"))
BONES.append(("tailhead", tuple(TAILP[5]), "tail4"))
SNAKES = []
for k in range(7):
    t = k / 6
    base = V((0.24 - 0.22 * t, 0.07 * math.sin(k * 2.1) * (1 if k % 2 else -1), 0.83 - 0.06 * t))
    SNAKES.append(base)
    BONES += [(f"sn{k}a", tuple(base), "chest" if k < 4 else "spine"), (f"sn{k}b", tuple(base + V((-0.03, base.y * 0.6, 0.12))), f"sn{k}a")]


def merge_all(bms):
    out = bmesh.new()
    for b in bms:
        merge(out, b)
    return out


def flame_bm(base, d, L, r, n=3, seed_=0):
    """A small crown of 3D cel flame tongues (curving, tapered, flicker-ready)."""
    rnd = random.Random(seed_)
    bm = bmesh.new()
    d = V(d).normalized()
    side = d.cross(V((0, 0, 1))).normalized() if abs(d.z) < 0.95 else V((0, 1, 0))
    for k in range(n):
        off = side * (k - (n - 1) / 2) * r * 1.4
        L_ = L * rnd.uniform(0.7, 1.1) * (1.15 if k == n // 2 else 1.0)
        p0 = V(base) + off
        p1 = p0 + d * L_ * 0.5 + side * rnd.uniform(-0.3, 0.3) * r
        p2 = p0 + d * L_ + side * rnd.uniform(-0.6, 0.6) * r + V((-0.03, 0, 0))
        merge(bm, horn_bm(bez(p0, p1, p2, 6), r * rnd.uniform(0.85, 1.1), 0.002, around=7, pw=0.8))
    return bm


def gem_bm(base, d, L, r):
    """A faceted ice crystal (hexagonal prism with a pointed tip)."""
    d = V(d).normalized()
    pts = [V(base), V(base) + d * L * 0.7, V(base) + d * L]
    return tube_bm(pts, [r, r, 0.002], 6)


def hellhound(name, at, yaw=0.0):
    R = Rig(name, BONES, at, yaw)
    P = R.part
    eyes = {h: [] for h in HEADS}
    # --- torso: one smooth skinned barrel (rump -> deep chest), belly band
    tp = [V((-0.58, 0, 0.6)), V((-0.4, 0, 0.62)), V((-0.12, 0, 0.6)), V((0.17, 0, 0.66)), V((0.33, 0, 0.74))]
    samp, sidx = catmull(tp, 5)
    rad = []
    for q, si in zip(samp, sidx):
        u = si / 4
        rad.append((0.11 + 0.08 * math.sin(math.pi * min(1, u * 1.05)) + 0.06 * u, 0.12 + 0.05 * math.sin(math.pi * u * 0.9) + 0.12 * u ** 1.4))
    owner = {0: "hips", 1: "hips", 2: "spine", 3: "chest"}
    R.skin("Torso", tube_bm(samp, rad, 14), FUR, chain_weights(samp, sidx, lambda i: owner[min(i, 3)]), ink=0.012)
    ridge = [horn_bm(bez(V((x, 0.03 * math.sin(k * 1.7), z)), V((x - 0.05, 0.0, z + 0.06)), V((x - 0.12, 0.02 * math.sin(k * 2.3), z + 0.08 + 0.03 * (k % 2))), 4), 0.03, 0.002, around=6)
             for k, (x, z) in enumerate(((-0.06, 0.78), (-0.16, 0.77), (-0.26, 0.76), (-0.36, 0.77), (-0.46, 0.75)))]
    P("FurRidge", "spine", merge_all(ridge[:3]), FUR, ink=0.006)
    P("FurRidgeB", "hips", merge_all(ridge[3:]), FUR, ink=0.006)
    P("Belly", "spine", ellipsoid((-0.08, 0, 0.53), (0.24, 0.09, 0.06)), FUR_B, ink=0.006)
    P("ChestRuff", "chest", merge_all([tuft_bm((0.3, 0.0, 0.62), (0.4, 0, -1), 0.18, 0.05, 7, 0.9, seed_=1, droop=0.0),
                                       tuft_bm((0.26, 0.1, 0.66), (0.3, 0.6, -0.6), 0.14, 0.04, 4, 0.6, seed_=2, droop=0.0),
                                       tuft_bm((0.26, -0.1, 0.66), (0.3, -0.6, -0.6), 0.14, 0.04, 4, 0.6, seed_=3, droop=0.0)]), FUR, ink=0.007)
    P("HipTufts", "hips", merge_all([tuft_bm((-0.5, 0.1 * y, 0.66), (-0.5, 0.6 * y, -0.4), 0.13, 0.04, 4, 0.6, seed_=4 + y, droop=0.1) for y in (1, -1)]), FUR, ink=0.006)
    # --- collar (spiked iron) + a broken chain link
    P("Collar", "chest", ring_band_bm((0.31, 0, 0.78), (0.55, 0, 0.83), 0.15, 0.06, 0.022, 20), IRON, ink=0.008)
    sp = []
    for k in range(9):
        a = k / 9 * TAU
        c = V((0.31, 0, 0.78)) + Matrix.Rotation(math.radians(-33), 3, "Y") @ V((0, math.cos(a) * 0.17, math.sin(a) * 0.17))
        sp.append(cone_bm(c, c + (c - V((0.31, 0, 0.78))).normalized() * 0.07, 0.016, 5))
    P("CollarSpikes", "chest", merge_all(sp), IRON, ink=0.005)
    P("Chain", "chest", merge_all([ring_band_bm((0.42, -0.02, 0.62 - 0.05 * k), (1 if k % 2 else 0, 0 if k % 2 else 1, 0), 0.025, 0.012, 0.01, 10) for k in range(3)]), IRON, ink=0.004)
    # --- three necks + heads
    for h, y in HEADS.items():
        e = EL[h]
        n0, h0 = NECK0[h], HEAD0[h]
        sfx = h
        P(f"Neck{sfx}", f"neck{h}", tube_bm([n0 + V((-0.06, 0, -0.03)), n0.lerp(h0, 0.5) + V((0, 0, 0.02)), h0 + V((-0.03, 0, 0))], [0.085, 0.07, 0.065], 12), FUR, ink=0.01)
        P(f"NeckRuff{sfx}", f"neck{h}", fringe_bm(h0 + V((-0.05, 0, -0.01)), (0.5, 0, 0.4), 0.06, 0.09, 9, 0.022, 0.4, seed_=10 + y), FUR, ink=0.005)
        hd = f"head{h}"

        def PH(nm, bone, bm, mat, ink=0.01, h0=h0):
            return P(nm, bone, xf(bm, Matrix.Translation(h0) @ Matrix.Scale(HS, 4) @ Matrix.Translation(-h0)), mat, ink=ink * 1.2)
        PH(f"Skull{sfx}", hd, ellipsoid(h0 + V((0.02, 0, 0.01)), (0.085, 0.07, 0.065)), FUR, ink=0.01)
        PH(f"Cheeks{sfx}", hd, merge_all([tuft_bm(h0 + V((0.02, 0.05 * sd, -0.02)), (-0.4, 0.8 * sd, -0.2), 0.07, 0.025, 3, 0.4, seed_=20 + sd + y, droop=0.1) for sd in (1, -1)]), FUR, ink=0.004)
        PH(f"Muzzle{sfx}", hd, tube_bm([h0 + V((0.05, 0, 0.0)), h0 + V((0.12, 0, -0.01)), h0 + V((0.18, 0, -0.022))], [(0.045, 0.04), (0.036, 0.033), (0.026, 0.024)], 10), FUR, ink=0.008)
        PH(f"Nose{sfx}", hd, ellipsoid(h0 + V((0.185, 0, -0.015)), (0.018, 0.022, 0.015)), CLAW, ink=0.004)
        PH(f"Maw{sfx}", hd, ellipsoid(h0 + V((0.11, 0, -0.04)), (0.07, 0.03, 0.014)), e["MAW"], ink=0)
        PH(f"FangsUp{sfx}", hd, merge_all([cone_bm(h0 + V((0.155, 0.018 * sd, -0.035)), h0 + V((0.16, 0.02 * sd, -0.07)), 0.008, 5) for sd in (1, -1)] +
                                         [cone_bm(h0 + V((0.12 - 0.02 * k, 0.026 * sd, -0.035)), h0 + V((0.12 - 0.02 * k, 0.026 * sd, -0.05)), 0.005, 4) for k in range(3) for sd in (1, -1)]), FANG, ink=0.003)
        jw = f"jaw{h}"
        PH(f"Jaw{sfx}", jw, tube_bm([h0 + V((0.04, 0, -0.04)), h0 + V((0.11, 0, -0.055)), h0 + V((0.16, 0, -0.058))], [(0.04, 0.018), (0.03, 0.015), (0.02, 0.01)], 8), FUR, ink=0.006)
        PH(f"FangsLo{sfx}", jw, merge_all([cone_bm(h0 + V((0.145, 0.016 * sd, -0.05)), h0 + V((0.148, 0.017 * sd, -0.022)), 0.007, 5) for sd in (1, -1)]), FANG, ink=0.003)
        PH(f"Tongue{sfx}", jw, tube_bm([h0 + V((0.06, 0, -0.048)), h0 + V((0.14, 0, -0.05)), h0 + V((0.19, 0.01 * y, -0.075)), h0 + V((0.205, 0.015 * y, -0.105))],
                                       [(0.022, 0.006), (0.02, 0.006), (0.016, 0.005), (0.01, 0.004)], 8), TONGUE, ink=0.003)
        for sd in (1, -1):
            ey = PH(f"Eye{sfx}{sd}", hd, ellipsoid(h0 + V((0.085, 0.04 * sd, 0.03)), (0.016, 0.018, 0.012), rot=(0, 0, 25 * sd)), e["EYE"], ink=0.004)
            eyes[h].append(ey)
            PH(f"Brow{sfx}{sd}", hd, horn_bm([h0 + V((0.105, 0.012 * sd, 0.05)), h0 + V((0.085, 0.045 * sd, 0.058)), h0 + V((0.05, 0.065 * sd, 0.06))], 0.014, 0.006, around=6), SKIN, ink=0.004)
            PH(f"Ear{sfx}{sd}", f"ear{h}", horn_bm(bez(h0 + V((-0.02, 0.045 * sd, 0.05)), h0 + V((-0.05, 0.07 * sd, 0.12)), h0 + V((-0.1, 0.075 * sd, 0.17)), 5), 0.03, 0.003, around=6), FUR, ink=0.006)
        # the element crowns
        if h == "F":
            crown = merge_all([flame_bm(h0 + V((0.0, 0.0, 0.07)), (-0.6, 0, 1), 0.16, 0.024, 3, seed_=31), flame_bm(h0 + V((-0.07, 0.0, 0.03)), (-1, 0.0, 0.6), 0.14, 0.022, 3, seed_=32)])
            cr = PH("CrownF", hd, crown, e["SOLID"], ink=0.005)
        elif h == "C":
            crown = merge_all([gem_bm(h0 + V((0.03 - 0.035 * k, 0.03 * (k - 1.5), 0.065)), (-0.5 - 0.1 * k, 0.3 * (k - 1.5), 1), 0.11 + 0.03 * (k % 2), 0.018) for k in range(4)] +
                              [gem_bm(h0 + V((0.08, 0.02 * sd, 0.055)), (0.2, 0.6 * sd, 1), 0.05, 0.01) for sd in (1, -1)])
            cr = PH("CrownC", hd, crown, e["SOLID"], ink=0.005)
        else:
            crown = merge_all([cone_bm(h0 + V((0.04 - 0.04 * k, 0, 0.07 - 0.005 * k)), h0 + V((0.0 - 0.06 * k, 0.0, 0.15 - 0.012 * k)), 0.016, 5) for k in range(4)] +
                              [ellipsoid(h0 + V((0.17 - 0.03 * k, (0.02 - 0.01 * k) * -1, -0.085 - 0.02 * k)), (0.012, 0.012, 0.018 + 0.006 * k)) for k in range(2)])
            cr = PH("CrownP", hd, crown, e["SOLID"], ink=0.005)
        eyes[h] = [o for o in eyes[h] if o is not None] + [cr] + [o for o in R.parts if o.name.endswith(f"_Maw{sfx}")]
    # --- mane snakes (2-bone skinned)
    for k, b0 in enumerate(SNAKES):
        y = b0.y
        pts = bez(b0, b0 + V((-0.04, y * 0.6, 0.12)), b0 + V((0.04, y * 0.9, 0.24)), 8)
        bm = tube_bm(pts, taper(len(pts), 0.02, 0.013, 1.0), 8)
        hp = pts[-1]
        merge(bm, ellipsoid(hp + V((0.025, 0, 0.0)), (0.035, 0.022, 0.016)))
        a_, b_ = f"sn{k}a", f"sn{k}b"

        def wfn(co, b0=b0, a_=a_, b_=b_):
            s_ = smooth(((co - b0).length - 0.07) / 0.1)
            return {a_: 1 - s_, b_: s_}
        R.skin(f"Snake{k}", bm, SNAKE, wfn, ink=0.005)
        R.part(f"SnakeEye{k}", b_, merge_all([ellipsoid(hp + V((0.04, 0.012 * sd, 0.01)), (0.007, 0.006, 0.006)) for sd in (1, -1)]), SNAKE_EYE, ink=0)
        R.part(f"SnakeFang{k}", b_, merge_all([cone_bm(hp + V((0.05, 0.008 * sd, -0.008)), hp + V((0.054, 0.008 * sd, -0.03)), 0.004, 4) for sd in (1, -1)]), FANG, ink=0)
    # --- tail serpent (skinned 5-bone chain + a rigid head)
    samp, sidx = catmull(TAILP, 5)
    R.skin("Tail", tube_bm(samp, taper(len(samp), 0.065, 0.035, 1.0), 10), SNAKE, chain_weights(samp, sidx, lambda i: f"tail{min(i, 4)}"), ink=0.007)
    th = TAILP[5]
    P("TailHead", "tailhead", ellipsoid(th + V((-0.03, 0, 0.02)), (0.06, 0.04, 0.032), rot=(0, -30, 0)), SNAKE, ink=0.006)
    P("TailJaw", "tailhead", ellipsoid(th + V((-0.04, 0, -0.0)), (0.05, 0.03, 0.012), rot=(0, -30, 0)), TONGUE, ink=0.004)
    P("TailEyes", "tailhead", merge_all([ellipsoid(th + V((-0.02, 0.03 * sd, 0.045)), (0.012, 0.01, 0.01)) for sd in (1, -1)]), SNAKE_EYE, ink=0.003)
    P("TailFangs", "tailhead", merge_all([cone_bm(th + V((-0.07, 0.014 * sd, 0.045)), th + V((-0.09, 0.014 * sd, 0.01)), 0.006, 4) for sd in (1, -1)]), FANG, ink=0.003)
    P("TailHood", "tailhead", merge_all([plate_bm(th + V((0.02, 0.035 * sd, 0.03)), 0.06, 0.08, 0.008, rot=(0, -60, 90 + 30 * sd), curve=0.2, point=0.6) for sd in (1, -1)]), SNAKE, ink=0.004)
    # --- legs: shaped muscle (shoulder / thigh), tapered limbs, ruffs, big paws
    for s, y in (("L", 1), ("R", -1)):
        P(f"Shoulder{s}", f"fl1_{s}", ellipsoid((0.21, 0.13 * y, 0.52), (0.11, 0.075, 0.15), rot=(0, 10, 0)), FUR, ink=0.009)
        P(f"FUpper{s}", f"fl1_{s}", tube_bm([(0.22, 0.125 * y, 0.55), (0.21, 0.13 * y, 0.45), (0.2, 0.135 * y, 0.37)], [0.075, 0.062, 0.048], 10), FUR, ink=0.008)
        P(f"FLower{s}", f"fl2_{s}", tube_bm([(0.2, 0.135 * y, 0.37), (0.215, 0.14 * y, 0.25), (0.23, 0.14 * y, 0.13)], [0.048, 0.04, 0.036], 10), FUR, ink=0.007)
        P(f"Elbow{s}", f"fl2_{s}", tuft_bm((0.18, 0.14 * y, 0.36), (-1, 0.2 * y, -0.3), 0.08, 0.025, 3, 0.5, seed_=40 + y, droop=0.1), FUR, ink=0.004)
        P(f"FPaw{s}", f"fl3_{s}", ellipsoid((0.27, 0.14 * y, 0.05), (0.075, 0.06, 0.045)), FUR, ink=0.008)
        P(f"FClaws{s}", f"fl3_{s}", merge_all([horn_bm(bez((0.32, (0.14 + 0.025 * (j - 1.5)) * y, 0.05), (0.36, (0.14 + 0.03 * (j - 1.5)) * y, 0.045), (0.375, (0.14 + 0.032 * (j - 1.5)) * y, 0.01), 4), 0.011, 0.002, around=5) for j in range(4)]), CLAW, ink=0.003)
        P(f"Thigh{s}", f"bl1_{s}", ellipsoid((-0.38, 0.125 * y, 0.5), (0.16, 0.085, 0.17), rot=(0, -25, 0)), FUR, ink=0.009)
        P(f"BShin{s}", f"bl2_{s}", tube_bm([(-0.3, 0.13 * y, 0.38), (-0.38, 0.135 * y, 0.27), (-0.45, 0.135 * y, 0.17)], [0.062, 0.05, 0.036], 10), FUR, ink=0.007)
        P(f"Hock{s}", f"bl2_{s}", tuft_bm((-0.44, 0.135 * y, 0.2), (-1, 0.1 * y, 0.2), 0.08, 0.022, 3, 0.4, seed_=50 + y, droop=0.1), FUR, ink=0.004)
        P(f"BMeta{s}", f"bl3_{s}", tube_bm([(-0.45, 0.13 * y, 0.17), (-0.43, 0.13 * y, 0.1), (-0.41, 0.13 * y, 0.05)], [0.036, 0.033, 0.034], 8), FUR, ink=0.006)
        P(f"BPaw{s}", f"bl3_{s}", ellipsoid((-0.37, 0.13 * y, 0.04), (0.07, 0.055, 0.04)), FUR, ink=0.008)
        P(f"BClaws{s}", f"bl3_{s}", merge_all([horn_bm(bez((-0.32, (0.13 + 0.022 * (j - 1.5)) * y, 0.04), (-0.29, (0.13 + 0.026 * (j - 1.5)) * y, 0.035), (-0.28, (0.13 + 0.028 * (j - 1.5)) * y, 0.005), 4), 0.01, 0.002, around=5) for j in range(4)]), CLAW, ink=0.003)
    R.drive("dim")
    for h in HEADS:                                     # per-head "lights out" channel: arm prop dimF/C/P -> part prop dim
        R.arm[f"dim{h}"] = 0.0
        R.props.append(f"dim{h}")
        for ob in eyes[h]:
            fc = ob.driver_add('["dim"]')
            d = fc.driver
            d.type = "AVERAGE"
            for v in list(d.variables):
                d.variables.remove(v)
            var = d.variables.new()
            var.type = "SINGLE_PROP"
            var.targets[0].id = R.arm
            var.targets[0].data_path = f'["dim{h}"]'
    shadow_blob(R, (0.85, 0.42))
    return R


# ------------------------------------------------------------------ poses
def legs(t, per, ph, amp_f=26.0, amp_b=24.0, lift=36.0):
    """FK quadruped stride: ph = phases {fl_L, fl_R, bl_L, bl_R} (0..1); swing forward = lifted."""
    p = {}
    for key, phase in ph.items():
        a = TAU * (t / per + phase)
        sw = math.sin(a)
        up_ = max(0.0, math.cos(a - 0.6)) ** 1.4
        s = key[-1]
        if key.startswith("fl"):
            p[f"fl1_{s}"] = (0, -amp_f * sw, 0)
            p[f"fl2_{s}"] = (0, -lift * 0.9 * up_, 0)
            p[f"fl3_{s}"] = (0, lift * 1.2 * up_ + 8 * sw, 0)
        else:
            p[f"bl1_{s}"] = (0, -amp_b * sw, 0)
            p[f"bl2_{s}"] = (0, lift * 0.6 * up_, 0)
            p[f"bl3_{s}"] = (0, -lift * 0.9 * up_ - 6 * sw, 0)
    return p


def heads(f=(0, 0, 0), c=(0, 0, 0), pp=(0, 0, 0), nf=(0, 0, 0), nc=(0, 0, 0), npp=(0, 0, 0), jf=0, jc=0, jp=0, ears=0.0):
    return {"headF": f, "headC": c, "headP": pp, "neckF": nf, "neckC": nc, "neckP": npp, "jawF": (0, jf, 0), "jawC": (0, jc, 0), "jawP": (0, jp, 0),
            "earF": (0, ears, 0), "earC": (0, ears, 0), "earP": (0, ears, 0)}


def mane(t, amp=14.0, per=36.0):
    p = {}
    for k in range(7):
        ph = k * 0.17
        p[f"sn{k}a"] = (amp * 0.6 * math.sin(TAU * (t / per + ph)), amp * 0.4 * math.sin(TAU * (t / per + ph + 0.3)), 0)
        p[f"sn{k}b"] = (amp * math.sin(TAU * (t / per + ph - 0.15)), amp * 0.6 * math.sin(TAU * (t / per + ph + 0.1)), amp * 0.5 * math.sin(TAU * (t / per + ph)))
    return p


def tail(t, amp=14.0, per=48.0, lift=0.0):
    p = {}
    for i in range(5):
        p[f"tail{i}"] = (0, -lift * (1 if i < 2 else 0.3), amp * (0.5 + 0.2 * i) * math.sin(TAU * (t / per - 0.12 * i)))
    p["tailhead"] = (0, 6 * math.sin(TAU * (t / per - 0.7)), amp * 0.8 * math.sin(TAU * (t / per - 0.65)))
    return p


STAND = {"hips@": (0, 0, -0.01), "fl1_L": (0, -4, 0), "fl1_R": (0, -2, 0), "bl1_L": (0, 4, 0), "bl1_R": (0, 2, 0), "neckF": (-12, -6, 14), "neckP": (12, -6, -14),
         "neckC": (0, -8, 0), "headF": (0, 8, 8), "headC": (0, 8, 0), "headP": (0, 8, -8)}


def idle(t):
    N = 72
    pant = lambda ph: 6 + 6 * max(0.0, math.sin(TAU * (t / 12 + ph)))  # noqa: E731
    sniff = math.exp(-((t - 30) / 5) ** 2)
    yawn = math.exp(-((t - 54) / 6) ** 2)
    growl = 0.6 * math.sin(t * 2.4) * math.exp(-((t - 14) / 7) ** 2)
    p = padd(STAND, heads(f=(4 * wave(t, N, 0.1), 3 * wave(t, 12, 0.1) - 12 * sniff, 10 * wave(t, N, 0.3)), c=(growl * 3, 3 * wave(t, 12, 0.4) + 4 * abs(growl), 0),
                          pp=(-4 * wave(t, N, 0.2), 3 * wave(t, 12, 0.7) - 18 * yawn, -12 * wave(t, N, 0.55)),
                          nf=(0, -8 * sniff, 4 * wave(t, N, 0.3)), nc=(0, 2 * wave(t, N), 0), npp=(0, -10 * yawn, -4 * wave(t, N, 0.55)),
                          jf=pant(0.0) + 6 * sniff, jc=pant(0.33) - 4 + 10 * abs(growl), jp=pant(0.66) + 34 * yawn, ears=-6 * abs(growl)),
             mane(t, 12, 36), tail(t, 12, 72),
             {"chest": (1.5 * wave(t, N), -1.5 * wave(t, 12), 0), "chest%": (0.02 * wave(t, 12), 0.02 * wave(t, 12), 0.02 * wave(t, 12)),
              "hips@": (0, 0.008 * wave(t, N, 0.25), -0.004 * wave(t, 12)), "spine": (1.0 * wave(t, N, 0.25), 0, 0)})
    return p


def roam(t):
    N = 96
    per = 32
    ph = {"bl_L": 0.0, "fl_L": 0.25, "bl_R": 0.5, "fl_R": 0.75}       # 4-beat walk
    a = TAU * t / per
    sniff = max(0.0, math.sin(TAU * t / N * 2)) ** 2
    p = padd(STAND, legs(t, per, ph, 16, 16, 28), mane(t, 10, 32), tail(t, 14, 48),
             heads(f=(6 * math.sin(a), 6, 26 * wave(t, N)), c=(0, 18 * sniff, 0), pp=(-6 * math.sin(a), 6, -22 * wave(t, N, 0.3)),
                   nf=(0, 4, 10 * wave(t, N)), nc=(0, 18 * sniff, 3 * math.sin(a)), npp=(0, 4, -10 * wave(t, N, 0.3)), jf=6, jc=4 + 4 * sniff, jp=6),
             {"hips@": (0, 0, -0.012 * math.cos(2 * a)), "hips": (3 * math.sin(a), 0, 4 * math.sin(a)), "chest": (-3 * math.sin(a), 0, -4 * math.sin(a)),
              "root": (0, 0, 8 * wave(t, N, 0.25))})
    return p


def move(t):
    per = 20
    ph = {"fl_L": 0.0, "fl_R": 0.12, "bl_L": 0.5, "bl_R": 0.62}       # rotary gallop
    a = TAU * t / per
    flex = math.sin(a)
    p = padd(legs(t, per, ph, 44, 46, 48), mane(t, 18, 20), tail(t, 8, 20, lift=-14),
             heads(f=(0, 16, 6), c=(0, 18, 0), pp=(0, 16, -6), nf=(-8, -16 + 6 * math.sin(a - 1), 10), nc=(0, -20 + 6 * math.sin(a - 1), 0),
                   npp=(8, -16 + 6 * math.sin(a - 1), -10), jf=14, jc=12, jp=14, ears=-30),
             {"hips@": (0, 0, -0.03 + 0.05 * math.sin(a - 0.5)), "hips": (0, 10 * flex, 0), "spine": (0, -8 * flex, 0), "chest": (0, -6 * flex, 0),
              "root": (0, -4 * math.sin(a - 1.2), 0)})
    return p


def bite_clip(h):
    """One element bite: crouch + draw back, lunge, SNAP at t 14, head shake, recover."""
    y = HEADS[h]
    other = [k for k in HEADS if k != h]
    crouch = padd(STAND, {"hips@": (-0.08, 0, -0.08), "chest": (0, 10, 0), "fl1_L": (0, 20, 0), "fl1_R": (0, 20, 0), "fl2_L": (0, -30, 0), "fl2_R": (0, -30, 0),
                          "bl1_L": (0, -18, 0), "bl1_R": (0, -18, 0), "bl2_L": (0, 26, 0), "bl2_R": (0, 26, 0), "bl3_L": (0, -14, 0), "bl3_R": (0, -14, 0),
                          f"neck{h}": (0, -30, 0), f"head{h}": (0, -14, 0), f"jaw{h}": (0, 30, 0), f"ear{h}": (0, -26, 0)})
    for o in other:
        crouch[f"neck{o}"] = (HEADS[o] * -18 + STAND[f"neck{o}"][0], -2, HEADS[o] * 22)
        crouch[f"jaw{o}"] = (0, 18, 0)
    lunge = padd(STAND, {"root@": (0.42, 0, 0), "hips@": (0, 0, 0.04), "chest": (0, -6, -8 * y), "fl1_L": (0, -50, 0), "fl1_R": (0, -40, 0), "fl3_L": (0, 30, 0), "fl3_R": (0, 30, 0),
                         "bl1_L": (0, 36, 0), "bl1_R": (0, 30, 0), "bl3_L": (0, 20, 0), "bl3_R": (0, 20, 0),
                         f"neck{h}": (-14 * y, 40, -18 * y), f"head{h}": (0, 12, -6 * y), f"jaw{h}": (0, 52, 0), f"ear{h}": (0, -40, 0)})
    for o in other:
        lunge[f"neck{o}"] = (HEADS[o] * -24 + STAND[f"neck{o}"][0], -14, HEADS[o] * 30)
        lunge[f"jaw{o}"] = (0, 26, 0)
    snap = padd(lunge, {f"jaw{h}": (0, -52, 0), f"head{h}": (0, 6, 0), "root@": (0.04, 0, 0)})
    trk = Track([(0, STAND), (8, crouch, "out"), (11, padd(crouch, {"hips@": (-0.03, 0, 0.0)}), "smooth"), (14, lunge, "in"), (15, snap, "lin"),
                 (21, padd(snap, {"root@": (-0.05, 0, 0)}), "smooth"), (30, padd(STAND, {"root@": (0.15, 0, 0)}), "smooth"), (39, STAND, "smooth")])

    def fn(t):
        p = lagged(trk, t, {"head": 1, "jaw": 1, "ear": 2, "sn": 2})
        if 15 <= t <= 21:                     # the shake
            sh = 16 * math.sin((t - 15) * 2.6) * (1 - (t - 15) / 7)
            p = padd(p, {f"head{h}": (sh, 0, sh * 0.6), f"neck{h}": (sh * 0.5, 0, 0)})
        p = padd(p, mane(t, 16, 16), tail(t, 18, 20))
        return p
    return fn


def death(t):
    STAG = padd(STAND, {"root@": (-0.1, 0, 0), "chest": (10, -16, 6), "hips": (-6, 0, 0)}, heads(f=(20, -20, 10), c=(0, -22, 0), pp=(-20, -20, -10), jf=22, jc=24, jp=22))
    DROOP = {"F": {"neckF": (30, 46, 10), "headF": (14, 40, 0), "jawF": (0, 26, 0), "earF": (0, 30, 0)},
             "C": {"neckC": (8, 54, 0), "headC": (0, 40, 0), "jawC": (0, 22, 0), "earC": (0, 30, 0)},
             "P": {"neckP": (-30, 46, -10), "headP": (-14, 40, 0), "jawP": (0, 30, 0), "earP": (0, 30, 0)}}
    SIDE = padd(STAND, {"root": (-88, 0, 0), "root@": (-0.05, 0.12, 0.1), "hips@": (0, 0, -0.12), "spine": (0, 6, 0),
                        "fl1_L": (0, -30, 0), "fl2_L": (0, 20, 0), "fl1_R": (0, -16, 0), "fl2_R": (0, 30, 0), "bl1_L": (0, 30, 0), "bl2_L": (0, 20, 0), "bl1_R": (0, 16, 0), "bl2_R": (0, 30, 0)},
                DROOP["F"], DROOP["C"], DROOP["P"])
    base = Track([(0, STAND), (3, STAG, "outq"), (12, padd(STAND, {"hips@": (0, 0, -0.05)}), "smooth"), (52, padd(STAND, {"hips@": (0, 0, -0.08), "chest": (0, 10, 0)}), "smooth"),
                  (58, padd(STAND, {"hips@": (0, 0, -0.22), "fl2_L": (0, -60, 0), "fl2_R": (0, -60, 0), "fl1_L": (0, 40, 0), "fl1_R": (0, 40, 0),
                                    "bl2_L": (0, 50, 0), "bl2_R": (0, 50, 0), "bl1_L": (0, -40, 0), "bl1_R": (0, -40, 0), "chest": (0, 14, 0)}), "in"),
                  (66, SIDE, "in"), (70, padd(SIDE, {"root@": (0, 0, 0.04), "root": (6, 0, 0)}), "out"), (74, SIDE, "in"), (90, SIDE)])
    p = lagged(base, t, {"head": 2, "neck": 1, "jaw": 2, "ear": 3})
    for h, t0 in (("F", 12), ("C", 28), ("P", 44)):
        u = smooth((t - t0) / 9)
        if t < 66:
            for k, v in DROOP[h].items():
                p[k] = tuple(a + (b - a) * u for a, b in zip(_vec(p.get(k, (0, 0, 0))), _vec(v)))
        whimper = math.exp(-((t - t0 + 2) / 2.0) ** 2)
        p = padd(p, {f"jaw{h}": (0, 16 * whimper, 0), f"head{h}": (0, -10 * whimper, 0)})
        p[f"!dim{h}"] = smooth((t - t0) / 6)
    act = max(0.0, 1 - smooth((t - 56) / 20))
    p = padd(p, mane(t, 14 * act + 2, 30), tail(t, 14 * act, 30))
    tw = math.exp(-((t - 80) / 3) ** 2)
    p = padd(p, {"tail3": (0, 0, 30 * tw), "tail4": (0, 0, 40 * tw), "tailhead": (0, -20 * tw, 30 * tw)})
    p["!dim"] = smooth((t - 76) / 10)
    return p


# ------------------------------------------------------------------ bite FX
def jaw_arch(name, R0, fangs, up, mat, ink_mat, arc=200):
    """A volumetric dental arch: a U-shaped crescent band (open end toward -X / the whelp), fangs pointing down (up=+1
    upper jaw) or up (up=-1 lower jaw). Built round its own origin."""
    a0 = math.radians(180 - arc / 2 + 180)
    bm = crescent_bm(R0, math.radians(arc), 0.15, 0.05, n=30, a0=math.radians(-arc / 2), head_round=0.05, tail_w=1.0)
    for k in range(fangs):
        a = math.radians(-arc / 2 + 12 + (arc - 24) * k / (fangs - 1))
        c = V((math.cos(a) * (R0 - 0.035), math.sin(a) * (R0 - 0.035), 0))
        L = 0.26 if abs(k - (fangs - 1) / 2) > (fangs - 1) / 2 - 1.5 else 0.17
        merge(bm, cone_bm(c, c + V((0, 0, -up * L)) - c.normalized() * 0.03, 0.045, 6))
    ob = mesh_obj(name, bm, mat, smooth=True)
    tn.add_ink(ob, ink_mat, 0.02)
    return ob


def bite_fx(h, f_snap, at):
    """The spectral element jaw: opens round the player, SNAPS shut at f_snap, holds a beat, then ends in its element."""
    e = EL[h]
    tag = f"CER_Bite{h}"
    obs = []
    for nm, up, z0, z1, r0, r1 in (("Up", 1, 0.6, 0.2, -38, 0), ("Lo", -1, -0.5, -0.2, 34, 0)):
        ob = jaw_arch(f"{tag}{nm}", 0.38, 7, up, e["FXM"], M_INK, arc=170)
        ob.rotation_mode = "XYZ"
        pivot = at + V((-0.42, 0, 0))
        hidden_until(ob, f_snap - 4)
        for f, z, r, s in ((f_snap - 4, z0 * 0.6, r0 * 1.2, 0.5), (f_snap - 2, z0, r0, 1.0), (f_snap, z1, r1, 1.05), (f_snap + 1, z1 * 0.8, r1, 1.0)):
            tn.key(ob, f, loc=at + V((0, 0, z)), rot=(0, math.radians(r), 0), scale=s, fade=0.0)
        for j in range(4):                       # the clench shudder
            tn.key(ob, f_snap + 2 + j, loc=at + V((0.015 * (-1) ** j, 0.01 * (-1) ** (j + 1), z1 * 0.8)))
        tn.key(ob, f_snap + 6, fade=0.0, scale=1.0)
        tn.key(ob, f_snap + 12, fade=1.0, scale=1.15 if h == "F" else 0.95, loc=at + V((0, 0, z1 * 0.8 + (0.12 if h == "F" else -0.08))))
        tn.key(ob, f_snap + 13, scale=0.0)
        obs.append(ob)
    flash(f"{tag}Flash", at + V((0.05, 0, 0.02)), f_snap, 0.05, 3, mat=M_SPARK_W)
    if h == "F":
        puffs(f"{tag}Puff", at, f_snap + 3, 10, M_FIREPUFF, r=0.42, size=(0.07, 0.12), life=(16, 22), rise=0.5, heat=True, lift=0.0, spread_z=(-0.3, 0.6), ink_mat=M_INK)
        shards(f"{tag}Ember", at, f_snap + 1, 12, [e["FXM"], M_SPARK_W], speed=(1.5, 3.0), up=(1.0, 2.6), life=(10, 16), L=0.07, W=0.018, grav=3.0, ink=0.0)
    elif h == "C":
        # rime crystals freeze onto the player, then shatter
        for k in range(9):
            a = k / 9 * TAU + random.uniform(-0.3, 0.3)
            el = random.uniform(-0.6, 0.8)
            d = V((math.cos(a) * math.cos(el), math.sin(a) * math.cos(el), math.sin(el)))
            c = at + d * 0.2
            g = mesh_obj(f"{tag}Rime{k}", gem_bm((0, 0, 0), (0, 0, 1), random.uniform(0.14, 0.24), random.uniform(0.03, 0.05)), e["SOLID"], smooth=False, ink=0.006)
            g.rotation_mode = "QUATERNION"
            g.rotation_quaternion = V((0, 0, 1)).rotation_difference(d)
            hidden_until(g, f_snap + 1)
            tn.key(g, f_snap + 1, loc=c, scale=0.2)
            tn.set_interp(g, f_snap + 1, "BACK", "EASE_OUT")
            tn.key(g, f_snap + 4, loc=c, scale=1.0)
            tn.key(g, f_snap + 14, loc=c, scale=1.0)
            tn.key(g, f_snap + 15, scale=0.0)
        shards(f"{tag}Shard", at, f_snap + 15, 18, [e["SOLID"], e["FXM"], M_SPARK_W], speed=(1.4, 3.2), up=(0.6, 2.2), life=(10, 16), L=0.1, W=0.03, ink=0.004)
        puffs(f"{tag}Frost", at, f_snap + 14, 8, M_FROSTPUFF, r=0.4, size=(0.06, 0.1), life=(14, 20), rise=0.2, lift=0.0, spread_z=(-0.3, 0.5), ink_mat=M_INK)
        puffs(f"{tag}FrostA", at, f_snap + 2, 5, M_FROSTPUFF, r=0.3, size=(0.05, 0.08), life=(12, 16), rise=0.1, lift=0.0, spread_z=(-0.2, 0.4), ink_mat=M_INK)
    else:
        # the venom jaw melts into dripping goo drops; splash + bubbling puffs
        for k in range(12):
            a = k / 12 * TAU
            c = at + V((math.cos(a) * 0.36, math.sin(a) * 0.36, random.uniform(-0.1, 0.15)))
            dr = mesh_obj(f"{tag}Drip{k}", ellipsoid((0, 0, 0), (1, 1, 1.6), 10, 8), e["SOLID"], smooth=True, ink=0.004)
            hidden_until(dr, f_snap + 5)
            fs = f_snap + 5 + k % 4
            pos, vz = c.copy(), 0.0
            s = random.uniform(0.03, 0.045)
            for f in range(fs, fs + 24):
                tn.key(dr, f, loc=pos.copy(), scale=(s, s, s * (1.0 + min(0.8, -vz * 0.3))))
                vz -= 9.8 / FPS
                pos.z += vz / FPS
                if pos.z < 0.03:
                    pos.z = 0.03
                    vz = 0.0
                    tn.key(dr, f + 1, loc=pos.copy(), scale=(s * 2.2, s * 2.2, s * 0.35))
                    break
            erode_out([dr], f + 4, f + 14)
            tn.key(dr, f + 15, scale=0.0)
        shards(f"{tag}Splash", at, f_snap + 1, 14, [e["FXM"], e["SOLID"]], speed=(1.2, 2.6), up=(1.0, 2.4), life=(10, 16), L=0.06, W=0.03, ink=0.003)
        for k in range(3):
            puffs(f"{tag}Bubble{k}_", at + V((0, 0, -0.6)), f_snap + 4 + 6 * k, 4, M_VENOMPUFF, r=0.35, size=(0.05, 0.09), life=(14, 20), rise=0.45, lift=0.05,
                  spread_z=(0.0, 0.5), ink_mat=M_INK)
    return obs


# ------------------------------------------------------------------ stations
YAW = math.radians(-35)
GX = 6.0
ORIG = {"Idle": V((0, 0, 0)), "Roam": V((GX, 0, 0)), "Move": V((2 * GX, 0, 0)), "Attack": V((0.8, -7.0, 0)), "Death": V((2 * GX - 0.5, -7.0, 0))}
END = 125
FR12 = lambda a, b: [int(round(a + (b - a) * k / 11)) for k in range(12)]  # noqa: E731
SHOTS = {}

station("Idle")
O = ORIG["Idle"]
RI = hellhound("CER_Idle_Rig", O, YAW)
RI.clip("cerberus_whelp_idle", 72, idle, loop=True)
label("Idle", "IDLE  three heads panting", O + V((0, -1.5, 0.05)))
SHOTS["Idle"] = (O + V((-0.1, 0, 0.6)), 2.8, FR12(1, 67), "Idle")
SHOTS["Heads"] = (LW(O, YAW, (0.5, 0, 0.92)), 1.7, FR12(1, 67), "Idle")

station("Roam")
O = ORIG["Roam"]
RR = hellhound("CER_Roam_Rig", O, YAW)
RR.clip("cerberus_whelp_roam", 96, roam, loop=True)
label("Roam", "ROAM  sniffing walk", O + V((0, -1.5, 0.05)))
SHOTS["Roam"] = (O + V((-0.1, 0, 0.6)), 2.8, FR12(1, 89), "Roam")

station("Move")
O = ORIG["Move"]
RM = hellhound("CER_Move_Rig", O, YAW)
RM.clip("cerberus_whelp_move", 20, move, loop=True)
fx_space("CER_Move_Space", O, YAW)
for k in range(0, END, 10):
    puffs(f"CER_Move_Dust{k:03d}_", V((-0.4, 0.0, 0.0)), k + 1, 3, M_DUST, r=0.2, size=(0.045, 0.07), life=(10, 14), rise=0.1,
          dirv=V((-1, 0, 0.2)), ink_mat=M_DUST_INK, spread_z=(0.0, 0.4))
speed_lines("CER_Move_Speed", lambda f: V((0.0, 0, 0)), 1, END - 6, V((1, 0, 0)), M_STREAK, per=3, L=(0.4, 0.7), zs=(0.3, 0.9), spread=0.3, life=4)
label("Move", "MOVE  gallop", O + V((0, -1.5, 0.05)))
SHOTS["Move"] = (O + V((-0.1, 0, 0.6)), 2.8, FR12(1, 19), "Move")
SHOTS["GameMove"] = (O + V((-0.1, 0, 0.5)), 9.0, FR12(1, 19), "Move")

station("Attack")
O = ORIG["Attack"]
RA = hellhound("CER_Attack_Rig", O, YAW)
ACTS = [RA.clip(f"cerberus_whelp_attack_{nm}", 39, bite_clip(h)) for h, nm in (("F", "fire"), ("C", "frost"), ("P", "poison"))]
ad = RA.arm.animation_data
ad.action = None
trk = ad.nla_tracks.new()
trk.name = "CER_BiteChain"
for i, act in enumerate(ACTS):
    st = trk.strips.new(f"CER_Bite{i}", 1 + 40 * i, act)
    try:
        st.action_slot = act.slots[0]
    except (AttributeError, IndexError):
        pass
    st.extrapolation = "HOLD_FORWARD" if i < 2 else "HOLD"
PL = LW(O, YAW, (1.6, 0.0, 0))
proot, parm = player_standin(PL, LW(V((0, 0, 0)), YAW, (-1, 0, 0)))
fx_space("CER_Attack_Space", O, YAW)
for i, h in enumerate(("F", "C", "P")):
    fs = 15 + 40 * i
    flinch(proot, fs + 1, LW(V((0, 0, 0)), YAW, (0.18, 0.06 * HEADS[h], 0)), PL)
    tn.key(proot, fs + 22, loc=PL)
    bite_fx(h, fs, V((1.6, 0.0, 0.95)))
    speed_lines(f"CER_Attack_Speed{h}", lambda f: V((0.1 + 0.1 * (f - 11), 0, 0)), 11 + 40 * i, 14 + 40 * i, V((1, 0, 0)), M_STREAK, per=1, L=(0.4, 0.7), zs=(0.4, 1.0), spread=0.3, life=4)
    puffs(f"CER_Attack_Dust{h}", V((0.3, 0, 0.0)), 12 + 40 * i, 4, M_DUST, r=0.22, size=(0.045, 0.07), life=(10, 14), rise=0.1, ink_mat=M_DUST_INK, spread_z=(0.0, 0.3))
label("Attack", "ATTACK  fire / frost / poison bites", O + V((0.6, -1.7, 0.05)))
LK = LW(O, YAW, (0.85, 0, 0.75))
SHOTS["AttackFire"] = (LK, 3.4, [1, 6, 9, 12, 14, 15, 16, 18, 20, 23, 27, 34], "Attack")
SHOTS["AttackFrost"] = (LK, 3.4, [41, 46, 49, 52, 54, 55, 56, 58, 62, 66, 70, 76], "Attack")
SHOTS["AttackPoison"] = (LK, 3.4, [81, 86, 89, 92, 94, 95, 96, 98, 102, 106, 110, 118], "Attack")
SHOTS["GameAttack"] = (LK, 9.0, [8, 14, 15, 17, 22, 48, 55, 58, 70, 94, 96, 104], "Attack")

station("Death")
O = ORIG["Death"]
RD = hellhound("CER_Death_Rig", O, YAW)
RD.clip("cerberus_whelp_death", 90, death)
fx_space("CER_Death_Space", O, YAW)
for h, t0 in (("F", 12), ("C", 28), ("P", 44)):
    hp = HEAD0[h] + V((0.15, 0, -0.04))
    if h == "F":
        for k in range(4):
            puffs(f"CER_Death_WispF{k}_", hp + V((0, 0, 0.05 * k)), t0 + 1 + 3 * k, 2, M_SMOKE, r=0.08, size=(0.04, 0.06), life=(16, 22), rise=0.4, heat=k < 1, lift=0.0, spread_z=(0.6, 1.0), ink_mat=M_DUST_INK)
    elif h == "C":
        puffs("CER_Death_WispC", hp, t0 + 1, 5, M_FROSTPUFF, r=0.14, size=(0.035, 0.055), life=(16, 22), rise=0.35, lift=0.0, spread_z=(0.3, 0.9), ink_mat=M_INK)
        shards("CER_Death_IceC", HEAD0[h] + V((0, 0, 0.08)), t0 + 2, 6, [EL["C"]["SOLID"]], speed=(0.6, 1.4), up=(0.8, 1.6), life=(14, 20), L=0.05, W=0.016, ink=0.003)
    else:
        bub = mesh_obj("CER_Death_BubbleP", ico((0, 0, 0), 1.0, 2), EL["P"]["FXM"], smooth=True)
        tn.add_ink(bub, M_INK, 0.01)
        hidden_until(bub, t0 + 1)
        tn.key(bub, t0 + 1, loc=hp, scale=0.01, fade=0.0)
        tn.key(bub, t0 + 7, loc=hp + V((0.02, 0, 0.1)), scale=0.06)
        tn.key(bub, t0 + 9, scale=0.075, fade=0.0)
        tn.key(bub, t0 + 10, scale=0.0)
        shards("CER_Death_PopP", hp + V((0.02, 0, 0.1)), t0 + 10, 8, [EL["P"]["FXM"], EL["P"]["SOLID"]], speed=(0.8, 1.6), up=(0.4, 1.2), life=(8, 12), L=0.04, W=0.02, ink=0.0)
puffs("CER_Death_Dust", V((-0.1, 0.25, 0.0)), 66, 8, M_DUST, r=0.55, size=(0.05, 0.09), life=(16, 22), rise=0.14, ink_mat=M_DUST_INK, spread_z=(0.0, 0.25))
label("Death", "DEATH  heads go dark one by one", O + V((0, -1.6, 0.05)))
SHOTS["Death"] = (O + V((0.0, 0, 0.55)), 3.0, [1, 4, 10, 16, 22, 30, 38, 46, 54, 62, 70, 89], "Death")
SHOTS["DeathHeads"] = (LW(O, YAW, (0.5, 0, 0.85)), 1.8, [1, 10, 14, 20, 26, 30, 36, 42, 46, 50, 56, 60], "Death")

finish(V((GX, -3.5, 0)), SHOTS, END)
