"""ONI -- Myth ARPG mob (batch 4, no sheet / reference: designed from the Japanese oni).

Design: a ~2.4 m hulking red ogre (2.55 m to the horn tips): crimson skin in hard cel bands with darker blotches, huge
traps + shoulders, thick arms, a pot belly with a navel over a heavy chest, clawed hands, bare clawed feet with gold
anklets; a broad head with a jutting jaw, two upward TUSKS + upper fangs in a grin, a bulbous nose, bulging yellow eyes
under a heavy scowling brow, pointed ears with GOLD HOOPS, a wild shaggy black-blue mane and two ridged ivory HORNS; a
TIGER-SKIN loincloth (orange, black stripes, cream trim) under a twisted SHIMENAWA rope belt, spiked gold bracers; a
1.7 m octagonal iron KANABO club, flaring to the head, studded with rows of iron spikes, rope-wrapped grip + ring
pommel. Faces +X.

  blender -b --factory-startup -P scripts/build.py          (saves oni_toon.blend)
  blender -b oni_toon.blend -P scripts/render_sheets.py -- <out_dir> [size] [Shot,...]
  blender oni_toon.blend -P scripts/view.py                 (GUI: camera view, rendered, playing)

Clips (one Action each on the station's armature, 30 fps):
  oni_idle    72 f loop  club on the shoulder, belly heaving, head rolling, left fist clenching, a snort
  oni_roam    96 f loop  lumbering stomp, club bouncing on the shoulder, looking about
  oni_move    24 f loop  heavy charging run, club swung low behind, mane streaming
  oni_attack  62 f       1-13 both hands heave the kanabo overhead, leaning back | 14-17 SMASH down | HIT 18: the ground
                         heaves into rock slabs, a dust shockwave + flung rock chunks, the player is bounced | 18-30 club
                         wedged, grin | 30-61 hauls it back onto the shoulder
  oni_death   90 f       hit | staggers clutching its head | 20 left horn SNAPS (chip shards), 26 the right | 30 the club
                         drops | 32-50 it sinks to its knees, slumps | smoke + embers roll off it to the end
"""
import os
import random

import sys
sys.dont_write_bytecode = True
HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\roblox\assets\mob_clips\oni"
BLEND_NAME = "oni_extra.blend"
PFX = "ONI"
MOB = "oni"
_lib = os.path.join(HERE, "scripts", "mob_lib.py")
exec(compile(open(_lib, encoding="utf-8").read(), _lib, "exec"), globals())  # noqa: S102
random.seed(7721)
_merge2 = merge


def merge(dst, *srcs):  # noqa: F811  (varargs merge; the lib's 2-arg calls still work)
    for src in srcs:
        _merge2(dst, src)
    return dst

HT = 2.5


def SG(co):
    return co.z / HT


# ------------------------------------------------------------------ palette + materials
C_SKIN = [(0.16, 0.0, 0.01), (0.42, 0.03, 0.03), (0.72, 0.12, 0.07), (0.95, 0.36, 0.22)]
SKIN = body_mat("ONI_Skin", C_SKIN, mix2=(noise_mask(4.0, 0.66), [(0.12, 0.0, 0.01), (0.32, 0.02, 0.03), (0.56, 0.07, 0.06), (0.78, 0.22, 0.15)]))
SKIN_D = body_mat("ONI_SkinDark", [(0.12, 0.0, 0.01), (0.32, 0.02, 0.03), (0.56, 0.07, 0.06), (0.78, 0.22, 0.15)])
HAIR = body_mat("ONI_Hair", [(0.005, 0.005, 0.012), (0.02, 0.022, 0.05), (0.05, 0.06, 0.12), (0.12, 0.15, 0.26)])
HORN = body_mat("ONI_Horn", [(0.3, 0.24, 0.12), (0.6, 0.52, 0.32), (0.86, 0.8, 0.6), (0.98, 0.96, 0.86)],
                mix2=(stripe_mask("Z", 90.0, 0.14, 0.01), [(0.2, 0.15, 0.07), (0.42, 0.34, 0.2), (0.62, 0.55, 0.38), (0.78, 0.72, 0.55)]))
TUSK = body_mat("ONI_Tusk", [(0.4, 0.35, 0.25), (0.75, 0.7, 0.56), (0.95, 0.93, 0.84), (1.0, 1.0, 0.96)])
EYE = body_mat("ONI_Eye", [(0.6, 0.4, 0.0), (1.0, 0.78, 0.1), (1.0, 0.96, 0.55)], hot=0.6, fw=0.9, lw=0.1, bias=0.1, strength=1.25, dim_to=(0.2, 0.15, 0.08))
PUPIL = flat("ONI_Pupil", (0.0, 0.0, 0.0), 1.0)
EYE_HI = flat("ONI_EyeHi", (1.0, 1.0, 1.0), 1.8)
MOUTH = body_mat("ONI_Mouth", [(0.05, 0.0, 0.0), (0.16, 0.01, 0.02), (0.3, 0.03, 0.04)])
TONGUE = body_mat("ONI_Tongue", [(0.25, 0.02, 0.06), (0.55, 0.1, 0.16), (0.82, 0.3, 0.36)])
GOLD = body_mat("ONI_Gold", [(0.25, 0.12, 0.0), (0.62, 0.4, 0.05), (0.95, 0.75, 0.25), (1.0, 0.95, 0.7)], hot=0.3)
TIGER = body_mat("ONI_Tiger", [(0.3, 0.08, 0.0), (0.7, 0.26, 0.02), (0.95, 0.52, 0.08), (1.0, 0.75, 0.3)],
                 mix2=(stripe_mask("Z", 48.0, 0.22, 0.12), [(0.008, 0.006, 0.006), (0.03, 0.022, 0.02), (0.07, 0.05, 0.04), (0.12, 0.09, 0.07)]))
TIGER_W = body_mat("ONI_TigerTrim", [(0.4, 0.36, 0.28), (0.72, 0.68, 0.58), (0.92, 0.9, 0.82), (1.0, 0.99, 0.94)], tone_add=stripe_tone("XY", 120.0, -0.1, 0.3, 1.0))
ROPE = body_mat("ONI_Rope", [(0.2, 0.14, 0.06), (0.45, 0.36, 0.18), (0.72, 0.62, 0.38), (0.9, 0.84, 0.6)], tone_add=stripe_tone("XY", 160.0, -0.14, 0.3, 0.2))
IRON = body_mat("ONI_Iron", [(0.02, 0.022, 0.03), (0.07, 0.08, 0.1), (0.16, 0.18, 0.22), (0.4, 0.44, 0.52)], hot=0.1, fw=0.45, lw=0.65,
                mix2=(noise_mask(5.0, 0.68), [(0.04, 0.015, 0.005), (0.14, 0.06, 0.02), (0.28, 0.13, 0.05), (0.45, 0.24, 0.1)]))
STUD = body_mat("ONI_Stud", [(0.03, 0.03, 0.04), (0.12, 0.13, 0.16), (0.3, 0.33, 0.38), (0.7, 0.74, 0.8)], hot=0.2, fw=0.4, lw=0.7)
CLAW = body_mat("ONI_Claw", [(0.03, 0.02, 0.015), (0.1, 0.08, 0.06), (0.25, 0.2, 0.15), (0.45, 0.38, 0.3)])
ROCK = body_mat("ONI_Rock", [(0.04, 0.035, 0.03), (0.12, 0.1, 0.085), (0.24, 0.2, 0.16), (0.38, 0.33, 0.27)], tone_add=stripe_tone("XY", 30.0, -0.08, 0.2, 1.0))
ROCK_D = body_mat("ONI_RockSide", [(0.015, 0.012, 0.01), (0.05, 0.04, 0.035), (0.1, 0.085, 0.07)])
M_DUST = puff_mat("ONI_Dust", [(0.1, 0.08, 0.06), (0.25, 0.2, 0.15), (0.45, 0.38, 0.28), (0.65, 0.58, 0.46)])
M_DUST_INK = flat("ONI_DustInk", (0.02, 0.012, 0.008), 1.0, ink=True)
M_SMOKE = puff_mat("ONI_Smoke", [(0.03, 0.025, 0.03), (0.1, 0.085, 0.09), (0.21, 0.18, 0.18), (0.36, 0.32, 0.31)],
                   fire=[(0.5, 0.05, 0.0), (0.92, 0.3, 0.02), (1.0, 0.65, 0.15), (1.0, 0.92, 0.55)], hot_strength=0.9)
M_SMOKE_INK = flat("ONI_SmokeInk", (0.012, 0.008, 0.008), 1.0, ink=True)
EMBER = body_mat("ONI_Ember", [(0.6, 0.1, 0.0), (1.0, 0.5, 0.05), (1.0, 0.92, 0.5)], hot=1.2, fw=0.9, lw=0.1, bias=0.1, strength=1.2)
M_SWING = crescent_mat("ONI_Swing", [(0.0, (0.25, 0.04, 0.03)), (0.35, (0.65, 0.2, 0.1)), (0.62, (1.0, 0.62, 0.35)), (0.85, (1.0, 0.95, 0.85))], hot=1.4)
M_SWING_INK = crescent_ink("ONI_SwingInk", (0.05, 0.0, 0.0))
M_FLASH = glow("ONI_Flash", (1.0, 0.95, 0.85), 2.2, 1.0)
M_STREAK = streak_mat("ONI_Streak", [(0.45, 0.3, 0.2), (0.9, 0.75, 0.55), (1.0, 0.97, 0.9)], 1.5, 0.85)

# ------------------------------------------------------------------ skeleton (armature space, faces +X)
BONES = [("root", (0, 0, 0), None), ("shadow", (0, 0, 0), None), ("hips", (0, 0, 1.12), "root"), ("spine", (0.02, 0, 1.34), "hips"),
         ("chest", (0.06, 0, 1.6), "spine"), ("neck", (0.16, 0, 1.94), "chest"), ("head", (0.24, 0, 2.04), "neck"), ("jaw", (0.3, 0, 2.0), "head"),
         ("hair", (0.12, 0, 2.2), "head"), ("horn_L", (0.3, 0.1, 2.25), "head"), ("horn_R", (0.3, -0.1, 2.25), "head"),
         ("loinF", (0.27, 0, 1.06), "hips"), ("loinB", (-0.26, 0, 1.06), "hips")]
for s, y in (("L", 1), ("R", -1)):
    BONES += [(f"clav_{s}", (0.08, 0.14 * y, 1.86), "chest"), (f"uarm_{s}", (0.04, 0.44 * y, 1.84), f"clav_{s}"),
              (f"farm_{s}", (0.08, 0.54 * y, 1.44), f"uarm_{s}"), (f"hand_{s}", (0.14, 0.58 * y, 1.1), f"farm_{s}"),
              (f"thigh_{s}", (0.0, 0.18 * y, 1.1), "hips"), (f"shin_{s}", (0.08, 0.2 * y, 0.62), f"thigh_{s}"),
              (f"foot_{s}", (-0.02, 0.2 * y, 0.15), f"shin_{s}")]
BONES += [("club", (0.14, -0.58, 1.1), "hand_R")]
_names = {b[0]: b for b in BONES}
_order = []


def _add(bn):
    if bn in [b[0] for b in _order]:
        return
    par = _names[bn][2]
    if par:
        _add(par)
    _order.append(_names[bn])


for _b in BONES:
    _add(_b[0])
BONES = _order
GRIP = V((0.14, -0.58, 1.1))
CLUB_L = 1.45                      # grip -> head end, along the club's rest axis (-Z)


def club_bm():
    """The kanabo along -Z from the grip: ring pommel + rope grip above, octagonal iron body flaring to the head,
    8 rows of iron studs, a capped end."""
    c = GRIP
    body = lathe_bm([(0.001, -0.18), (0.05, -0.18), (0.055, -0.3), (0.075, -0.6), (0.1, -0.95), (0.125, -1.3), (0.13, -CLUB_L + 0.04),
                     (0.105, -CLUB_L), (0.001, -CLUB_L - 0.005)], 8)
    xf(body, Matrix.Translation(c))
    grip = tube_bm([c + V((0, 0, 0.12)), c + V((0, 0, -0.18))], [0.042, 0.045], 10)
    pom = merge(tube_bm([c + V((0, 0, 0.12)), c + V((0, 0, 0.16))], [0.055, 0.05], 10),
                tube_bm([c + V((0.045 * math.cos(a), 0.0, 0.21 + 0.045 * math.sin(a))) for a in (k / 16 * TAU for k in range(17))], [0.011] * 17, 6, caps=False))
    studs = bmesh.new()
    for j in range(7):
        z = -0.42 - j * 0.15
        rr = 0.06 + (0.125 - 0.06) * clamp((-z - 0.3) / 1.0)
        for k in range(8):
            a = (k + 0.5 * (j % 2)) / 8 * TAU + TAU / 16
            n = V((math.cos(a), math.sin(a), 0))
            b0 = c + V((0, 0, z)) + n * rr * 0.97
            merge(studs, cone_bm(b0, b0 + n * 0.055, 0.026, 6))
    band = merge(ring_band_bm(c + V((0, 0, -0.33)), (0, 0, 1), 0.058, 0.03, 0.012, 16), ring_band_bm(c + V((0, 0, -CLUB_L + 0.08)), (0, 0, 1), 0.13, 0.04, 0.014, 16))
    return body, grip, pom, studs, band


def oni(name, at, yaw=0.0):
    R = Rig(name, BONES, at, yaw)

    def P(pn, bone, bm, mat, ink=0.013, smooth_=True):
        return R.part(pn, bone, bm, mat, ink=ink, smooth=smooth_, sgrad=SG)

    def L(pn, ctrl, rads, owners, mat=SKIN, ink=0.014, around=16):
        return limb(R, pn, ctrl, rads, owners, mat, ink=ink, around=around, sgrad=SG)

    # ---------------- torso: barrel chest, pot belly, huge traps
    L("Torso", [(0.0, 0, 1.0), (0.02, 0, 1.16), (0.06, 0, 1.36), (0.08, 0, 1.6), (0.1, 0, 1.8), (0.15, 0, 1.94)],
      [(0.3, 0.26), (0.31, 0.29), (0.33, 0.3), (0.4, 0.31), (0.38, 0.27), (0.2, 0.18)], ["hips", "hips", "spine", "chest", "chest"], around=22)
    P("Belly", "spine", ellipsoid((0.2, 0, 1.3), (0.2, 0.27, 0.25)), SKIN, ink=0.013)
    P("Navel", "spine", ellipsoid((0.395, 0, 1.28), (0.012, 0.02, 0.026)), MOUTH, ink=0)
    P("Pecs", "chest", merge(ellipsoid((0.26, 0.15, 1.66), (0.12, 0.19, 0.13), rot=(0, 12, 14)), ellipsoid((0.26, -0.15, 1.66), (0.12, 0.19, 0.13), rot=(0, 12, -14))), SKIN, ink=0.011)
    P("Traps", "chest", ellipsoid((0.02, 0, 1.86), (0.2, 0.36, 0.14), lump=0.08, seed_=3), SKIN, ink=0.013)
    P("Back", "chest", ellipsoid((-0.12, 0, 1.68), (0.17, 0.33, 0.24), lump=0.1, seed_=4), SKIN_D, ink=0.012)
    P("Ribs", "spine", merge(*[ellipsoid((0.12, 0.3 * y, 1.48 - 0.07 * k), (0.06, 0.05, 0.025), rot=(0, 0, 30 * y)) for k in range(3) for y in (1, -1)]), SKIN_D, ink=0.005)
    # ---------------- head
    L("Neck", [(0.1, 0, 1.84), (0.18, 0, 1.96), (0.24, 0, 2.05)], [0.19, 0.17, 0.15], ["chest", "neck"], around=16)
    P("Cranium", "head", ellipsoid((0.26, 0, 2.13), (0.16, 0.155, 0.15)), SKIN, ink=0.013)
    P("Brow", "head", tube_bm(bez((0.36, -0.13, 2.17), (0.45, 0, 2.11), (0.36, 0.13, 2.17), 10), [0.026, 0.034, 0.04, 0.042, 0.036, 0.03, 0.036, 0.042, 0.04, 0.034, 0.026], 8),
      SKIN_D, ink=0.008)
    P("Nose", "head", merge(ellipsoid((0.45, 0, 2.06), (0.06, 0.055, 0.05)), ellipsoid((0.44, 0.045, 2.04), (0.035, 0.03, 0.03)), ellipsoid((0.44, -0.045, 2.04), (0.035, 0.03, 0.03))),
      SKIN, ink=0.008)
    P("Nostrils", "head", merge(ellipsoid((0.475, 0.03, 2.03), (0.012, 0.014, 0.01)), ellipsoid((0.475, -0.03, 2.03), (0.012, 0.014, 0.01))), MOUTH, ink=0)
    for y in (1, -1):
        sd = "L" if y > 0 else "R"
        e = V((0.39, 0.075 * y, 2.12))
        P(f"Eye{sd}", "head", ellipsoid(e, (0.035, 0.04, 0.035)), EYE, ink=0.006)
        P(f"Pupil{sd}", "head", ellipsoid(e + V((0.03, 0.006 * y, -0.004)), (0.008, 0.015, 0.017)), PUPIL, ink=0)
        P(f"EyeHi{sd}", "head", ellipsoid(e + V((0.032, 0.016 * y, 0.016)), 0.006), EYE_HI, ink=0)
        P(f"Ear{sd}", "head", horn_bm(bez((0.24, 0.14 * y, 2.1), (0.22, 0.24 * y, 2.15), (0.18, 0.3 * y, 2.24), 5), 0.05, 0.006, around=8), SKIN, ink=0.007)
        hp = [V((0.24 + 0.03 * math.cos(a), (0.165 + 0.008 * math.sin(a)) * y, 2.05 + 0.03 * math.sin(a))) for a in (k / 16 * TAU for k in range(17))]
        P(f"Hoop{sd}", "head", tube_bm(hp, [0.008] * 17, 6, caps=False), GOLD, ink=0.003)
        P(f"Cheek{sd}", "head", ellipsoid((0.37, 0.11 * y, 2.04), (0.06, 0.05, 0.05)), SKIN, ink=0.007)
    # horns on their own bones (they snap off in the death)
    for s, y in (("L", 1), ("R", -1)):
        hp = bez((0.3, 0.1 * y, 2.24), (0.33, 0.15 * y, 2.38), (0.27, 0.19 * y, 2.5), 10, (0.32, 0.17 * y, 2.6))
        P(f"Horn{s}", f"horn_{s}", horn_bm(hp, 0.055, 0.006, ridges=7, ridge_amp=0.14, around=12), HORN, ink=0.008)
        st = tube_bm(hp[:3], [0.062, 0.058, 0.052], 12)            # the stump left on the skull when the horn snaps
        P(f"HornStump{s}", "head", st, HORN, ink=0.007)
    # mane: shaggy dark tufts sprouting all round the skull and down the nape
    mane = bmesh.new()
    rh = random.Random(5)
    for k in range(16):
        a = math.radians(100 + 160 * k / 15) + rh.uniform(-0.1, 0.1)
        el = rh.uniform(-0.1, 0.5)
        base = V((0.22 + 0.13 * math.cos(a) * 0.8, 0.14 * math.sin(a), 2.16 + 0.1 * el))
        d = V((math.cos(a) * 0.6 - 0.6, math.sin(a) * 0.9, 0.5 - 0.6 * abs(math.sin(a)) + el))
        merge(mane, tuft_bm(base, d, rh.uniform(0.16, 0.26), 0.05, 4, 0.6, seed_=k, droop=0.35))
    for k in range(5):
        merge(mane, tuft_bm(V((0.08, (k - 2) * 0.08, 2.0)), (-1, (k - 2) * 0.3, -0.6), 0.3, 0.06, 4, 0.5, seed_=40 + k, droop=0.4))
    P("Mane", "hair", mane, HAIR, ink=0.008)
    P("Topknot", "hair", tuft_bm(V((0.25, 0, 2.27)), (0.2, 0, 1), 0.16, 0.05, 6, 0.7, seed_=9, droop=0.15), HAIR, ink=0.006)
    # mouth + jaw + tusks
    P("MouthIn", "head", ellipsoid((0.4, 0, 1.98), (0.05, 0.1, 0.03)), MOUTH, ink=0)
    P("UpperLip", "head", tube_bm(bez((0.36, -0.11, 2.0), (0.48, 0, 1.99), (0.36, 0.11, 2.0), 8), [0.022, 0.028, 0.032, 0.034, 0.034, 0.034, 0.032, 0.028, 0.022], 8), SKIN, ink=0.007)
    fg = bmesh.new()
    for y in (-0.06, 0.06):
        merge(fg, cone_bm((0.44, y, 1.99), (0.45, y, 1.94), 0.014, 6))
    P("Fangs", "head", fg, TUSK, ink=0.004)
    P("Jaw", "jaw", tube_bm(bez((0.3, -0.13, 1.96), (0.5, 0, 1.9), (0.3, 0.13, 1.96), 8), [0.035, 0.045, 0.052, 0.056, 0.058, 0.056, 0.052, 0.045, 0.035], 10), SKIN, ink=0.009)
    P("Tongue", "jaw", ellipsoid((0.4, 0, 1.955), (0.05, 0.06, 0.015)), TONGUE, ink=0)
    tk = bmesh.new()
    for y in (1, -1):
        merge(tk, horn_bm(bez((0.43, 0.085 * y, 1.95), (0.47, 0.1 * y, 2.0), (0.45, 0.12 * y, 2.08), 5), 0.022, 0.003, around=8))
    P("Tusks", "jaw", tk, TUSK, ink=0.005)
    P("Chin", "jaw", ellipsoid((0.43, 0, 1.92), (0.05, 0.07, 0.04)), SKIN, ink=0.006)
    # ---------------- arms
    for s, y in (("L", 1), ("R", -1)):
        sh, el, wr = V((0.04, 0.4 * y, 1.86)), V(_names[f"farm_{s}"][1]), V(_names[f"hand_{s}"][1])
        L(f"Arm{s}", [sh, sh.lerp(el, 0.5), el, el.lerp(wr, 0.5), wr], [0.15, 0.14, 0.11, 0.13, 0.095], [f"uarm_{s}", f"uarm_{s}", f"farm_{s}", f"farm_{s}"])
        P(f"Delt{s}", f"uarm_{s}", ellipsoid((0.04, 0.45 * y, 1.82), (0.17, 0.15, 0.15), lump=0.06, seed_=y), SKIN, ink=0.012)
        P(f"Bicep{s}", f"uarm_{s}", ellipsoid((0.12, 0.49 * y, 1.62), (0.1, 0.1, 0.14), rot=(0, 10, 0)), SKIN, ink=0.009)
        P(f"Forearm{s}", f"farm_{s}", ellipsoid((0.12, 0.56 * y, 1.32), (0.12, 0.11, 0.15), rot=(0, 10, 0)), SKIN, ink=0.009)
        brc = ring_band_bm(wr + V((-0.02, 0, 0.1)), (0.15, 0.04 * y, 1), 0.11, 0.08, 0.016, 18)
        P(f"Bracer{s}", f"farm_{s}", brc, GOLD, ink=0.006)
        sp = bmesh.new()
        for k in range(6):
            a = k / 6 * TAU
            n = V((math.cos(a), math.sin(a), 0))
            b0 = wr + V((-0.02, 0, 0.1)) + n * 0.12
            merge(sp, cone_bm(b0, b0 + n * 0.06, 0.02, 6))
        P(f"BracerSpikes{s}", f"farm_{s}", sp, GOLD, ink=0.004)
        P(f"Fist{s}", f"hand_{s}", ellipsoid(wr + V((0.04, 0, -0.1)), (0.11, 0.1, 0.11)), SKIN, ink=0.01)
        kn = bmesh.new()
        cl = bmesh.new()
        for j in range(4):
            c = wr + V((0.13, (-0.06 + 0.04 * j) * y, -0.1))
            merge(kn, ellipsoid(c, (0.035, 0.025, 0.035)))
            merge(cl, cone_bm(c + V((0.02, 0, -0.03)), c + V((0.03, 0, -0.08)), 0.014, 5))
        merge(kn, ellipsoid(wr + V((0.1, -0.07 * y, -0.05)), (0.04, 0.03, 0.03)))
        P(f"Knuckles{s}", f"hand_{s}", kn, SKIN, ink=0.006)
        P(f"Claws{s}", f"hand_{s}", cl, CLAW, ink=0.003)
    # ---------------- tiger-skin loincloth + rope belt
    P("Wrap", "hips", lathe_bm([(0.3, 0.88), (0.32, 0.92), (0.33, 1.02), (0.31, 1.08)], 26, xs=0.95), TIGER, ink=0.01)
    P("LoinF", "loinF", plate_bm((0.3, 0, 1.0), 0.36, 0.52, 0.02, rot=(0, -6, 90), curve=0.14, point=0.25), TIGER, ink=0.009)
    P("LoinB", "loinB", plate_bm((-0.29, 0, 1.0), 0.42, 0.48, 0.02, rot=(0, 6, 270), curve=0.14, point=0.25), TIGER, ink=0.009)
    P("LoinTrim", "loinF", tube_bm([V((0.31 - 0.05 * (1 - (u * 2 - 1) ** 2), (u - 0.5) * 0.34, 0.52 + 0.1 * (1 - (u * 2 - 1) ** 2) * 0 - 0.08 * (1 - abs(u * 2 - 1)))) for u in (k / 10 for k in range(11))],
                                   [0.022] * 11, 8), TIGER_W, ink=0.004)
    P("TigerTail", "loinB", tube_bm(bez((-0.31, 0.08, 0.95), (-0.42, 0.14, 0.6), (-0.36, 0.2, 0.3), 8), [0.04, 0.038, 0.034, 0.03, 0.028, 0.025, 0.022, 0.02, 0.016], 10), TIGER, ink=0.006)
    rp = []
    for k in range(2):
        pts = [V((0.34 * math.cos(a) * 0.96, 0.34 * math.sin(a), 1.08 + 0.016 * math.sin(a * 7 + k * math.pi))) for a in (i / 48 * TAU for i in range(49))]
        rp.append(tube_bm(pts, [0.026] * 49, 8, caps=False))
    P("Rope", "hips", merge(rp[0], rp[1]), ROPE, ink=0.005)
    P("RopeKnot", "hips", merge(ellipsoid((0.33, 0.12, 1.07), (0.05, 0.05, 0.045)), tube_bm(bez((0.34, 0.13, 1.05), (0.4, 0.16, 0.92), (0.36, 0.17, 0.8), 5), [0.02] * 6, 6),
                                tube_bm(bez((0.34, 0.11, 1.05), (0.38, 0.08, 0.92), (0.35, 0.06, 0.82), 5), [0.02] * 6, 6)), ROPE, ink=0.005)
    # ---------------- legs + feet
    for s, y in (("L", 1), ("R", -1)):
        L(f"Leg{s}", [(0.0, 0.17 * y, 1.12), (0.02, 0.18 * y, 1.06), (0.08, 0.2 * y, 0.62), (-0.02, 0.2 * y, 0.15), (0.06, 0.2 * y, 0.06)], [0.2, 0.2, 0.13, 0.1, 0.1],
          [f"thigh_{s}", f"thigh_{s}", f"shin_{s}", f"foot_{s}"])
        P(f"Thigh{s}", f"thigh_{s}", ellipsoid((0.08, 0.2 * y, 0.86), (0.17, 0.15, 0.24), rot=(0, -10, 0)), SKIN, ink=0.012)
        P(f"Calf{s}", f"shin_{s}", ellipsoid((0.0, 0.2 * y, 0.45), (0.11, 0.1, 0.17), rot=(0, 10, 0)), SKIN, ink=0.009)
        P(f"Anklet{s}", f"shin_{s}", ring_band_bm((-0.01, 0.2 * y, 0.22), (0, 0, 1), 0.1, 0.05, 0.014, 18), GOLD, ink=0.005)
        P(f"Foot{s}", f"foot_{s}", ellipsoid((0.08, 0.2 * y, 0.06), (0.16, 0.1, 0.06)), SKIN, ink=0.009)
        toes, cw = bmesh.new(), bmesh.new()
        for j in range(4):
            c = V((0.23, (0.2 + (-0.06 + 0.04 * j)) * y, 0.045))
            merge(toes, ellipsoid(c, (0.04, 0.022, 0.03)))
            merge(cw, cone_bm(c + V((0.03, 0, -0.005)), c + V((0.07, 0, -0.03)), 0.013, 5))
        P(f"Toes{s}", f"foot_{s}", toes, SKIN, ink=0.005)
        P(f"ToeClaws{s}", f"foot_{s}", cw, CLAW, ink=0.003)
    # ---------------- the kanabo
    body, grip, pom, studs, band = club_bm()
    P("Club", "club", body, IRON, ink=0.012, smooth_=False)
    P("ClubGrip", "club", grip, ROPE, ink=0.005)
    P("ClubPommel", "club", pom, IRON, ink=0.004)
    P("ClubStuds", "club", studs, STUD, ink=0.004, smooth_=False)
    P("ClubBands", "club", band, IRON, ink=0.004)
    eyes = [o for o in R.parts if "Eye" in o.name and "Hi" not in o.name]
    R.drive("dim", "boost", parts=eyes)
    shadow_blob(R, (0.75, 0.6))
    return R


# ------------------------------------------------------------------ clips
FEET = {"L": V((0.08, 0.22, 0.15)), "R": V((-0.1, -0.22, 0.15))}
BASE = {"hips@": (0, 0, -0.05), "hips": (0, 5, 0), "spine": (0, 6, 0), "chest": (0, 6, 0), "neck": (0, -6, 0), "head": (0, -8, 0),
        "uarm_L": (8, -6, 0), "farm_L": (0, -20, 0), "uarm_R": (-10, -30, 0), "farm_R": (0, -118, 0), "aim": (-0.62, -0.12, 0.78)}
RIG = [None]


def ik_feet(p, tg):
    return legs_ik(RIG[0], p, {k: V(v) for k, v in tg.items()}, pole=V((1, 0, 0)))


def aim(p):
    """Point the club (rest axis -Z from the grip) along p['aim'] (armature space)."""
    d = V(_vec(p.get("aim", (0, 0, -1))))
    if d.length < 1e-4:
        return p
    return RIG[0].orient(p, "club", V((0, 0, -1)).rotation_difference(d.normalized()).to_matrix())


def two_hand(p, w=1.0, back=0.22):
    """IK the left hand onto the club just below the right hand (w blends it in)."""
    R = RIG[0]
    Ms = R.fk(p)
    tgt = Ms["club"] @ (GRIP + V((0, 0, -back)) - R.heads["club"])
    if w <= 0.0:
        return p
    q = dict(p)
    R.ik2(q, "uarm_L", "farm_L", "hand_L", tgt - V((0, 0, 0.0)), V((0.3, 1.0, -0.6)))
    for bn in ("uarm_L", "farm_L"):
        a, b = _vec(p.get(bn, (0, 0, 0))), _vec(q[bn])
        q[bn] = tuple(x + (y - x) * w for x, y in zip(a, b))
    return q


def loin(p):
    p = dict(p)
    hp = sum(_vec(p.get(b, (0, 0, 0)))[1] for b in ("hips",))
    tl = _vec(p.get("thigh_L", (0, 0, 0)))[1]
    tr = _vec(p.get("thigh_R", (0, 0, 0)))[1]
    p["loinF"] = tuple(a + b for a, b in zip(_vec(p.get("loinF", (0, 0, 0))), (0, -hp + min(0.0, min(tl, tr)) * 0.7, 0)))
    p["loinB"] = tuple(a + b for a, b in zip(_vec(p.get("loinB", (0, 0, 0))), (0, -hp + max(0.0, max(tl, tr)) * 0.5, 0)))
    return p


def idle(t):
    N = 72
    b = wave(t, N / 2)
    sn = math.exp(-((t - 40) / 2.5) ** 2)
    p = padd(BASE, {"hips@": (0, 0, 0.02 * b), "spine%": (0.04 * b, 0.03 * b, 0.02 * b), "chest%": (0.025 * b, 0.025 * b, 0.02 * b), "chest": (0, -2 * b, 2 * wave(t, N, 0.2)),
                    "neck": (0, 2 * b, 6 * wave(t, N, 0.1)), "head": (5 * wave(t, N, 0.3), -3 * b - 10 * sn, 10 * wave(t, N, 0.15)), "jaw": (0, 6 * sn + 3 * max(0, b), 0),
                    "hair": (4 * wave(t, N / 2, 0.3), 5 * wave(t, N / 2, 0.1), 0), "uarm_L": (3 * wave(t, N, 0.4), 3 * b, 0),
                    "hand_L": (0, 12 * max(0, wave(t, N / 3, 0.2)), 0), "uarm_R": (0, 2 * b, 0), "aim": (0, 0, 0.03 * b)})
    return loin(aim(ik_feet(p, FEET)))


def roam(t):
    N, per = 96, 48
    a = TAU * t / per
    gL = gait(t, per, 0.0, 0.42, 0.1, 0.62)
    gR = gait(t, per, 0.5, 0.42, 0.1, 0.62)
    look = wave(t, N, 0.1)
    bounce = 0.04 * abs(math.cos(a))
    p = padd(BASE, {"hips@": (0, 0, -0.04 - 0.035 * math.cos(2 * a)), "hips": (3 * math.sin(a), 6, 10 * math.sin(a)), "chest": (-4 * math.sin(a), 4, -10 * math.sin(a)),
                    "neck": (0, 0, 14 * look), "head": (5 * wave(t, N, 0.3), -4, 22 * look), "hair": (0, 6 * math.sin(2 * a - 1), 0),
                    "uarm_L": (10, -10 - 20 * math.sin(a), 0), "farm_L": (0, -24 - 10 * math.sin(a - 0.5), 0), "uarm_R": (0, 4 * math.sin(2 * a), 0),
                    "aim": (0, 0, bounce), "root": (0, 0, 6 * wave(t, N, 0.25))})
    tg = {"L": V((0.02, 0.22, 0.15)) + V((gL[0], 0, gL[1])), "R": V((-0.02, -0.22, 0.15)) + V((gR[0], 0, gR[1]))}
    return loin(aim(ik_feet(p, tg)))


def move(t):
    per = 24
    a = TAU * t / per
    gL = gait(t, per, 0.0, 0.9, 0.2, 0.48)
    gR = gait(t, per, 0.5, 0.9, 0.2, 0.48)
    p = padd(BASE, {"root@": (0.05, 0, 0), "hips@": (0.06, 0, -0.12 + 0.06 * math.cos(2 * a)), "hips": (3 * math.sin(a), 16, 10 * math.sin(a)), "spine": (0, 8, 0),
                    "chest": (0, 10 + 3 * math.cos(2 * a), -12 * math.sin(a)), "neck": (0, -14, 0), "head": (0, -10 + 4 * math.cos(2 * a), 0), "hair": (0, -24, 0),
                    "jaw": (0, 14, 0), "uarm_L": (14, -10 - 45 * math.sin(a), 0), "farm_L": (0, -60, 0), "uarm_R": (-20, 30 + 30 * math.sin(a), 0), "farm_R": (0, -20, 0)})
    p["aim"] = (-0.8, -0.15, -0.45)
    tg = {"L": V((0.08, 0.22, 0.15)) + V((gL[0], 0, gL[1])), "R": V((0.08, -0.22, 0.15)) + V((gR[0], 0, gR[1]))}
    return loin(aim(ik_feet(p, tg)))


# --- attack: two-handed kanabo smash
F_HIT = 18
PLOC = V((2.1, 0.05, 0))
RAISE = padd(BASE, {"hips@": (-0.08, 0, -0.06), "hips": (0, -6, 0), "spine": (0, -8, 0), "chest": (0, -12, -6), "neck": (0, -4, 0), "head": (0, -16, 0), "jaw": (0, 16, 0),
                    "uarm_R": (-30, -170, 0), "farm_R": (0, -40, 0), "hair": (0, 14, 0)})
RAISE["aim"] = (-0.55, -0.05, 0.84)
PEAK = padd(RAISE, {"chest": (0, -6, 0), "head": (0, -6, 0)})
PEAK["aim"] = (-0.8, -0.05, 0.6)
SMASH = padd(BASE, {"root@": (0.12, 0, 0), "hips@": (0.12, 0, -0.24), "hips": (0, 22, 0), "spine": (0, 16, 0), "chest": (0, 24, 4), "neck": (0, -26, 0), "head": (0, -24, 0),
                    "jaw": (0, 24, 0), "uarm_R": (-20, -70, 0), "farm_R": (0, -10, 0), "hair": (0, -18, 0)})
SMASH["aim"] = (0.72, 0.02, -0.69)
LIFT = padd(BASE, {"hips@": (0.02, 0, -0.1), "hips": (0, 10, 0), "chest": (0, 8, 0), "head": (0, -16, 0), "jaw": (0, 18, 0), "uarm_R": (-20, -120, 0), "farm_R": (0, -60, 0)})
LIFT["aim"] = (-0.2, -0.1, 0.98)
ATK = Track([(0, BASE), (11, RAISE, "out"), (13, PEAK, "smooth"), (F_HIT - 1, SMASH, "in"), (F_HIT + 2, padd(SMASH, {"hips@": (0.0, 0, -0.03), "chest": (0, 3, 0)}), "out"),
             (28, padd(SMASH, {"head": (0, -10, 0), "jaw": (0, 10, 0)}), "smooth"), (40, LIFT, "smooth"), (61, BASE, "smooth")])


def attack(t):
    p = lagged(ATK, t, {"hair": 2, "loin": 2, "head": 1})
    if F_HIT <= t <= F_HIT + 10:
        k = math.exp(-(t - F_HIT) / 3.0)
        p = padd(p, {"chest": (3 * k * math.sin(t * 3), 0, 0), "hips@": (0, 0, -0.02 * k)})
    u = smooth((t - 13) / 4)
    b = smooth((t - 42) / 10)
    tg = {"L": FEET["L"] + V((0.3 * u * (1 - b), 0, 0.12 * math.sin(math.pi * clamp((t - 13) / 4)) + 0.08 * math.sin(math.pi * clamp((t - 42) / 10)))), "R": FEET["R"]}
    p = aim(ik_feet(p, tg))
    w = smooth((t - 4) / 6) * (1 - smooth((t - 32) / 8))
    return loin(two_hand(p, w))


# --- death: horns snap, sinks to its knees, smoking
F_SNAP_L, F_SNAP_R, F_CLUB = 20, 26, 30
RECOIL = padd(BASE, {"hips@": (-0.1, 0, -0.04), "hips": (0, -8, 0), "chest": (0, -14, 0), "neck": (0, -10, 0), "head": (0, -26, 12), "jaw": (0, 26, 0),
                     "uarm_L": (30, 0, 0), "farm_L": (0, -40, 0)})
CLUTCH = padd(BASE, {"hips@": (-0.06, 0, -0.06), "hips": (0, 2, 6), "chest": (0, 6, 10), "neck": (0, 10, 0), "head": (0, 14, -12), "jaw": (0, 22, 0),
                     "uarm_L": (40, -110, 0), "farm_L": (0, -100, 0), "hand_L": (0, -20, 0), "uarm_R": (-20, -30, 0), "farm_R": (0, -60, 0)})
KNEEL = {"hips@": (0.1, 0, -0.56), "hips": (0, 14, 0), "spine": (0, 12, 0), "chest": (0, 16, 0), "neck": (0, 12, 0), "head": (0, 22, -8), "jaw": (0, 14, 0),
         "uarm_L": (10, -14, 0), "farm_L": (0, -30, 0), "uarm_R": (-10, -10, 0), "farm_R": (0, -20, 0), "hand_L": (0, 10, 0), "hand_R": (0, 10, 0),
         "thigh_L": (0, -18, 0), "thigh_R": (0, -10, 0), "shin_L": (0, 92, 0), "shin_R": (0, 90, 0), "foot_L": (0, 10, 0), "foot_R": (0, 10, 0)}
SLUMP = padd(KNEEL, {"hips@": (0.02, 0, -0.02), "chest": (0, 8, 0), "head": (0, 10, 0), "uarm_L": (0, 4, 0), "uarm_R": (0, 4, 0)})
DTH = Track([(0, BASE), (5, RECOIL, "outq"), (14, CLUTCH, "smooth"), (24, padd(CLUTCH, {"head": (0, -14, 14)}), "smooth"), (32, padd(CLUTCH, {"chest": (0, 10, 0)}), "smooth")])
KN = Track([(0, {}), (32, {}), (44, KNEEL, "in"), (47, padd(KNEEL, {"hips@": (0, 0, 0.03)}), "out"), (52, KNEEL, "smooth"), (66, SLUMP, "smooth"), (89, SLUMP, "smooth")])
DREST = {}


def death_base(t):
    p = lagged(DTH, t, {"hair": 2, "loin": 2})
    if 8 <= t <= 32:
        k = math.sin(math.pi * clamp((t - 8) / 24))
        p = padd(p, {"chest": (6 * k * math.sin(t * 1.3), 0, 0), "head": (0, 0, 10 * k * math.sin(t * 1.1))})
    p["!dim"] = 0.9 * smooth((t - 40) / 20)
    u = smooth((t - 32) / 12)
    if u <= 0:
        p = ik_feet(p, FEET)
    else:                                                         # blend from planted IK legs into the FK kneel
        pi = ik_feet(dict(p), FEET)
        kn = KN(t)
        out = {}
        for k_ in set(pi) | set(kn):
            if k_.startswith("!"):
                out[k_] = pi.get(k_, 0.0)
                continue
            a = _vec(pi.get(k_, (0, 0, 0)))
            if k_ in kn:
                bb = _vec(kn[k_])
                out[k_] = tuple(x + (y - x) * u for x, y in zip(a, bb))
            else:
                out[k_] = a
        p = out
    return aim(p)


def death(t):
    p = death_base(t)
    R = RIG[0]
    if not DREST:
        for bn, fr in (("horn_L", F_SNAP_L), ("horn_R", F_SNAP_R), ("club", F_CLUB)):
            DREST[bn] = (R.fk(death_base(fr))[bn].copy(), fr)
    for bn, (M0, fr) in DREST.items():
        if t > fr:
            set_world(R, p, bn, fall_piece(bn, M0, fr, t))
    return loin(p)


def fall_piece(bn, M0, fr, t):
    """A snapped horn spins off and clatters; the club topples flat with a heavy thud."""
    tt = (t - fr) / FPS
    hd = RIG[0].heads[bn]
    cen = {"horn_L": V((0.3, 0.15, 2.4)), "horn_R": V((0.3, -0.15, 2.4)), "club": GRIP + V((0, 0, -0.8))}[bn]
    cl = cen - hd
    c0 = M0 @ cl
    if bn == "club":
        drift, zr, vz, spin = V((0.55, -0.25, 0)), 0.12, 0.0, 0.0
        Rf = Quaternion(V((0, 0, 1)), math.radians(-30)) @ Quaternion(V((0, 1, 0)), math.radians(90))
    else:
        y = 1 if bn.endswith("L") else -1
        drift, zr, vz, spin = V((0.5, 0.7 * y, 0)), 0.05, 1.8, 9.0 * y
        Rf = Quaternion(V((0, 0, 1)), 1.2 * y) @ Quaternion(V((1, 0, 0)), math.radians(90 * y))
    g = 9.8
    # time to land with an initial upward pop vz
    tl = (vz + math.sqrt(vz * vz + 2 * g * max(c0.z - zr, 0.01))) / g
    R0 = M0.to_3x3().to_quaternion()
    if tt <= tl:
        u = tt / tl
        z = c0.z + vz * tt - 0.5 * g * tt * tt
        q = Quaternion(V((0, 0, 1)), spin * tt) @ R0.slerp(Rf, EASE["in"](u) * 0.85)
        off = drift * u
    else:
        s_ = tt - tl
        z = zr + (0.1 if bn == "club" else 0.06) * abs(math.sin(s_ * 13)) * math.exp(-s_ * 7)
        q = Quaternion(V((0, 0, 1)), spin * tl) @ R0.slerp(Rf, 0.85 + 0.15 * (1 - math.exp(-s_ * 8)))
        off = drift
    c = V((c0.x + off.x, c0.y + off.y, z))
    return Matrix.Translation(c) @ q.to_matrix().to_4x4() @ Matrix.Translation(-cl)


# ------------------------------------------------------------------ ground smash
def rock_slabs(name, at, f0, f_end, R0=0.15, R1=0.85, n=8, seed_=0):
    """The ground breaking: n thick rock slabs round the impact heave up (inner edges lift), jitter, settle, erode."""
    rnd = random.Random(seed_)
    pit = mesh_obj(f"{name}_Pit", lumpy(1.0, 0.2, 3, seed_=seed_), ROCK_D, smooth=True)
    pit.location = V(at) + V((0, 0, -0.01))
    hidden_until(pit, f0)
    tn.key(pit, f0, scale=(0.1, 0.1, 0.02), erode=0.0)
    tn.set_interp(pit, f0, "EXPO", "EASE_OUT")
    tn.key(pit, f0 + 3, scale=(R0 * 2.6, R0 * 2.6, 0.03))
    tn.key(pit, f_end + 10, erode=0.0)
    tn.key(pit, f_end + 24, erode=1.02)
    tn.key(pit, f_end + 25, scale=0.0)
    for k in range(n):
        a0 = k / n * TAU + rnd.uniform(-0.12, 0.12)
        a1 = (k + 1) / n * TAU - 0.12 + rnd.uniform(-0.08, 0.05)
        am = (a0 + a1) / 2
        outl = []
        for i in range(5):
            a = a0 + (a1 - a0) * i / 4
            outl.append((math.cos(a) * R0 * rnd.uniform(0.9, 1.3), math.sin(a) * R0 * rnd.uniform(0.9, 1.3)))
        for i in range(5):
            a = a1 - (a1 - a0) * i / 4
            rr = R1 * rnd.uniform(0.85, 1.12)
            outl.append((math.cos(a) * rr, math.sin(a) * rr))
        bm = bmesh.new()
        top = [bm.verts.new((x, y, 0.04)) for x, y in outl]
        bot = [bm.verts.new((x, y, -0.07)) for x, y in outl]
        bm.faces.new(top)
        bm.faces.new(list(reversed(bot)))
        for i in range(len(outl)):
            j = (i + 1) % len(outl)
            bm.faces.new((top[i], top[j], bot[j], bot[i]))
        bmesh.ops.triangulate(bm, faces=bm.faces[:2])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        for fc in bm.faces:
            fc.material_index = 1 if abs(fc.normal.z) < 0.5 else 0
        piv = V((math.cos(am) * R1 * 0.95, math.sin(am) * R1 * 0.95, 0))
        xf(bm, Matrix.Translation(-piv))
        ob = mesh_obj(f"{name}_Slab{k}", bm, [ROCK, ROCK_D], smooth=False, ink=0.01)
        ob.location = V(at) + piv
        ob.rotation_mode = "QUATERNION"
        tang = V((-math.sin(am), math.cos(am), 0))
        lift = rnd.uniform(20, 32)
        hidden_until(ob, f0)
        for f, ang, dz in ((f0, 0.0, 0.0), (f0 + 2, lift * 1.2, 0.06), (f0 + 4, lift, 0.04), (f0 + 9, lift * 0.9, 0.03), (f_end, lift * 0.85, 0.03),
                           (f_end + 6, 8.0, 0.0), (f_end + 9, 11.0, 0.0)):
            ob.rotation_quaternion = Quaternion(tang, -ang * D2R)
            ob.keyframe_insert("rotation_quaternion", frame=f)
            tn.key(ob, f, loc=V(at) + piv + V((0, 0, dz)), scale=1.0)
        tn.key(ob, 1, erode=0.0)
        tn.key(ob, f_end + 12, erode=0.0)
        tn.key(ob, f_end + 26, erode=1.02)
        tn.key(ob, f_end + 27, scale=0.0)


def rock_chunks(prefix, at, f0, n, speed=(1.5, 3.2), up=(2.0, 4.0), size=(0.05, 0.1)):
    rnd = random.Random(len(prefix))
    for k in range(n):
        ob = mesh_obj(f"{prefix}{k:02d}", lumpy(1.0, 0.3, 1, seed_=k), [ROCK], smooth=False, ink=0.008)
        a = rnd.uniform(0, TAU)
        sp = rnd.uniform(*speed)
        vel = V((math.cos(a) * sp, math.sin(a) * sp, rnd.uniform(*up)))
        pos = V(at) + V((0, 0, 0.05))
        s = rnd.uniform(*size)
        spin = V((rnd.uniform(-10, 10), rnd.uniform(-10, 10), rnd.uniform(-10, 10)))
        rot = V((0, 0, 0))
        hidden_until(ob, f0)
        L_ = rnd.randint(22, 30)
        landed = None
        for i in range(L_ + 1):
            u = i / L_
            sc = s * (1.0 if u < 0.65 else max(0.05, (1 - u) / 0.35))
            tn.key(ob, f0 + i, loc=pos.copy(), rot=Euler(rot), scale=sc)
            if landed is None:
                vel.z -= 9.8 / FPS
                pos += vel / FPS
                rot += spin / FPS
                if pos.z < s * 0.6:
                    pos.z = s * 0.6
                    vel = V((vel.x * 0.3, vel.y * 0.3, abs(vel.z) * 0.25))
                    if abs(vel.z) < 0.4:
                        landed = i
        tn.key(ob, f0 + L_ + 1, scale=0.0)


# ------------------------------------------------------------------ stations
GX = 6.4
YAW = math.radians(-35)
ORIG = {"Idle": V((0, 0, 0)), "Roam": V((GX, 0, 0)), "Move": V((2 * GX, 0, 0)), "Attack": V((0.4, -7.4, 0)), "Death": V((8.6, -7.4, 0))}
END = 92
FR12 = lambda a, b: [int(round(a + (b - a) * k / 11)) for k in range(12)]  # noqa: E731
LBL = 0.34


def mk(name, at, yaw=YAW):
    R = oni(name, at, yaw)
    RIG[0] = R
    return R


station("Idle")
O = ORIG["Idle"]
RI = mk("ONI_Idle_Rig", O)
RI.clip("oni_idle", 72, idle, loop=True)
fx_space("ONI_Idle_Space", O, YAW)
for k in range(2):                                              # the snort: two little steam puffs from the nostrils
    sp = bone_pt(RI, idle(39), "head", V((0.48, 0.03 * (1 if k else -1), 2.02)))
    puffs(f"ONI_Idle_Snort{k}", sp, 40, 3, M_DUST, r=0.12, size=(0.025, 0.04), life=(12, 16), rise=0.08, dirv=V((1, 0, -0.4)), ground=False, lift=0.0,
          ink_mat=M_DUST_INK, spread_z=(-0.3, 0.1))
FXPAR[0] = None
label("Idle", "IDLE  club on the shoulder", O + V((0, -1.8, 0.05)), LBL)
SHOTS["Idle"] = (O + V((0.0, 0, 1.35)), 4.2, FR12(1, 67), "Idle")
SHOTS["Head"] = (LW(O, YAW, (0.3, 0, 2.1)), 1.6, FR12(1, 67), "Idle")

station("Roam")
O = ORIG["Roam"]
RR = mk("ONI_Roam_Rig", O)
RR.clip("oni_roam", 96, roam, loop=True)
label("Roam", "ROAM  lumbering stomp", O + V((0, -1.8, 0.05)), LBL)
SHOTS["Roam"] = (O + V((0.0, 0, 1.3)), 4.2, FR12(1, 89), "Roam")

station("Move")
O = ORIG["Move"]
RM = mk("ONI_Move_Rig", O)
RM.clip("oni_move", 24, move, loop=True)
fx_space("ONI_Move_Space", O, YAW)
for k in range(0, END, 12):                                     # footfall dust each stride
    for j, s in enumerate("LR"):
        f = k + 1 + j * 12
        puffs(f"ONI_Move_Dust{k:03d}{s}", V((-0.3, 0.22 * (1 if s == "L" else -1), 0.0)), f, 3, M_DUST, r=0.3, size=(0.05, 0.08), life=(10, 14), rise=0.1,
              dirv=V((-1, 0, 0.1)), ink_mat=M_DUST_INK, spread_z=(0.0, 0.2))
for k in range(0, END, 3):
    speed_lines(f"ONI_Move_Speed{k:03d}", lambda f: V((-0.4, 0, 1.3)), k + 1, k + 1, V((1, 0, 0)), M_STREAK, per=1, L=(0.4, 0.8), zs=(-0.7, 0.7), spread=0.55,
                life=4, w=0.018)
FXPAR[0] = None
label("Move", "MOVE  heavy charge", O + V((0, -1.8, 0.05)), LBL)
SHOTS["Move"] = (O + V((-0.1, 0, 1.15)), 4.8, FR12(1, 24), "Move")

station("Attack")
O = ORIG["Attack"]
RA = mk("ONI_Attack_Rig", O)
RA.clip("oni_attack", 61, attack)
p_hit = attack(F_HIT)
HIT = RA.fk(p_hit)["club"] @ (GRIP + V((0, 0, -CLUB_L + 0.15)) - RA.heads["club"])
HIT = V((HIT.x, HIT.y, 0.0))
PLOC = HIT + V((0.3, 0.12, 0))
proot, parm = player("ONI_Attack_Player", LW(O, YAW, PLOC), LW(V((0, 0, 0)), YAW, (-1, 0, 0)))
pl0 = LW(O, YAW, PLOC)
bk = LW(V((0, 0, 0)), YAW, (1, 0, 0))
tn.key(proot, F_HIT - 1, loc=pl0, scale=1.0)
tn.key(proot, F_HIT + 1, loc=pl0 + bk * 0.15 + V((0, 0, 0.3)), scale=(1.1, 1.1, 0.86))
tn.set_interp(proot, F_HIT + 1, "QUAD", "EASE_OUT")
tn.key(proot, F_HIT + 5, loc=pl0 + bk * 0.4 + V((0, 0, 0.5)), scale=1.0)
tn.key(proot, F_HIT + 10, loc=pl0 + bk * 0.62, scale=(1.1, 1.1, 0.86))
tn.key(proot, F_HIT + 14, loc=pl0 + bk * 0.65, scale=1.0)
tn.key(proot, F_HIT + 40, loc=pl0 + bk * 0.65, scale=1.0)
fx_space("ONI_Attack_Space", O, YAW)
# the swing arc: a fat vertical crescent behind the club head, sweeping down head-first
sh = RA.fk(attack(15))["uarm_R"].translation
crescent_slash("ONI_Attack_Swing", V((sh.x + 0.1, HIT.y, sh.z - 0.45)), Euler((math.pi / 2, 0, 0)), 1.75, math.radians(-160), 0.62, 0.13, 14, grow=3, hold=2, shrink=9,
               mat=M_SWING, ink_mat=M_SWING_INK, a0=math.radians(130))
rock_slabs("ONI_Attack_Crack", HIT, F_HIT, F_HIT + 16, seed_=3)
rock_chunks("ONI_Attack_Chunk", HIT, F_HIT, 12)
flash("ONI_Attack_Flash", HIT + V((0, 0, 0.25)), F_HIT, 0.14, 3, mat=M_FLASH)
shards("ONI_Attack_Spark", HIT + V((0, 0, 0.15)), F_HIT, 12, [EMBER], speed=(1.6, 3.4), up=(1.0, 2.6), life=(8, 13), size=(0.6, 1.0), ink=0.0, L=0.08, W=0.02)
puffs("ONI_Attack_Shock", HIT, F_HIT + 1, 16, M_DUST, r=1.1, size=(0.1, 0.17), life=(18, 26), rise=0.2, ink_mat=M_DUST_INK, spread_z=(0.0, 0.15))
puffs("ONI_Attack_Plume", HIT, F_HIT + 2, 8, M_DUST, r=0.35, size=(0.1, 0.16), life=(20, 28), rise=0.7, dirv=V((0, 0, 1)), ink_mat=M_DUST_INK, spread_z=(0.4, 1.0))
FXPAR[0] = None
label("Attack", "ATTACK  kanabo smash", O + V((0.6, -2.6, 0.05)), LBL)
SHOTS["Attack"] = (LW(O, YAW, (1.25, 0.0, 1.25)), 6.4, [1, 6, 11, 14, 16, 18, 19, 21, 24, 30, 40, 56], "Attack")
SHOTS["AttackClose"] = (LW(O, YAW, (1.7, 0.0, 0.8)), 4.0, [12, 14, 15, 16, 17, 18, 19, 20, 22, 25, 30, 36], "Attack")

station("Death")
O = ORIG["Death"]
RD = mk("ONI_Death_Rig", O)
RD.clip("oni_death", 89, death)
fx_space("ONI_Death_Space", O, YAW)
for bn, fr in (("horn_L", F_SNAP_L), ("horn_R", F_SNAP_R)):
    sp = bone_pt(RD, death(fr), "head", V((0.3, 0.1 * (1 if bn.endswith("L") else -1), 2.27)))
    flash(f"ONI_Death_SnapFlash_{bn}", sp, fr + 1, 0.08, 3, mat=M_FLASH)
    shards(f"ONI_Death_Chip_{bn}", sp, fr + 1, 9, [HORN], speed=(1.0, 2.4), up=(0.8, 2.0), life=(12, 18), size=(0.6, 1.0), ink=0.003, L=0.05, W=0.02)
    puffs(f"ONI_Death_SnapPuff_{bn}", sp, fr + 1, 4, M_SMOKE, r=0.12, size=(0.04, 0.06), life=(12, 16), rise=0.25, ground=False, lift=0.0, heat=True,
          ink_mat=M_SMOKE_INK, spread_z=(0.0, 0.6))
# the club's heavy thud
M0c, frc = DREST["club"]
puffs("ONI_Death_ClubThud", bone_pt(RD, death(46), "club", GRIP + V((0, 0, -1.0))) * V((1, 1, 0)), frc + 10, 7, M_DUST, r=0.5, size=(0.06, 0.1), life=(14, 20),
      rise=0.12, ink_mat=M_DUST_INK, spread_z=(0.0, 0.2))
# knees hit: dust ring
for s in "LR":
    kp = bone_pt(RD, death(46), f"shin_{s}", V(_names[f"shin_{s}"][1])) * V((1, 1, 0))
    puffs(f"ONI_Death_Knee{s}", kp, 44, 6, M_DUST, r=0.4, size=(0.06, 0.1), life=(14, 20), rise=0.12, ink_mat=M_DUST_INK, spread_z=(0.0, 0.2))
# smoking: smoke + embers roll off the shoulders, back and the horn stumps till the end
rs = random.Random(13)
for k, f in enumerate(range(30, 89, 3)):
    bn, co = rs.choice((("chest", V((0.0, 0.3, 1.9))), ("chest", V((0.0, -0.3, 1.9))), ("chest", V((-0.2, 0.0, 1.75))), ("head", V((0.3, 0.1, 2.27))),
                        ("head", V((0.3, -0.1, 2.27))), ("spine", V((0.0, 0.25, 1.4)))))
    sp = bone_pt(RD, death(min(f, 88)), bn, co)
    puffs(f"ONI_Death_Smoke{k:02d}", sp, f, 3, M_SMOKE, r=0.14, size=(0.08, 0.14), life=(22, 30), rise=0.9, dirv=V((0, 0, 1)), ground=False, lift=0.0,
          heat=(k % 3 == 0), ink_mat=M_SMOKE_INK, spread_z=(0.5, 1.0))
    if k % 2 == 0:
        shards(f"ONI_Death_Ember{k:02d}", sp, f, 2, [EMBER], speed=(0.1, 0.3), up=(0.6, 1.2), life=(14, 20), size=(0.4, 0.7), grav=0.5, drag=0.96, ink=0.0, L=0.04, W=0.012)
FXPAR[0] = None
label("Death", "DEATH  horns snap, sinks to its knees, smoking", O + V((0.3, -2.6, 0.05)), LBL)
SHOTS["Death"] = (LW(O, YAW, (0.4, 0.0, 1.15)), 5.0, [1, 6, 12, 18, 21, 24, 27, 32, 40, 48, 64, 89], "Death")
SHOTS["DeathClose"] = (LW(O, YAW, (0.35, 0.0, 1.7)), 2.6, [14, 18, 20, 21, 22, 24, 26, 27, 30, 40, 60, 89], "Death")
SHOTS["GameView"] = (LW(ORIG["Attack"], YAW, (1.2, 0, 0.7)), 10.0, [1, 6, 11, 14, 16, 18, 19, 21, 24, 30, 40, 56], "Attack")
SHOTS["GameViewDeath"] = (LW(ORIG["Death"], YAW, (0.3, 0, 0.6)), 10.0, [1, 8, 14, 20, 24, 27, 32, 40, 48, 60, 74, 89], "Death")

_x = os.path.join(HERE, "scripts", "clips_extra.py")
exec(compile(open(_x, encoding="utf-8").read(), _x, "exec"), globals())  # noqa: S102  (the new Shuten-doji clips)
GROUND = 60
finish(V((6.4, -3.7, 0)), SHOTS, END)
