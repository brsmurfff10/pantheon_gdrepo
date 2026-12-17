"""CERBERUS WHELP -- extra clips for Pantheon Trials (Roblox): the whelp body reused as the boss "Cerberus" (x3.4).

Rebuilds the whole kit from scratch (the copied build.py, everything up to its finish()), then adds one review
station per new clip, each with its own copy of the rig, and saves cerberus_whelp_extra.blend in this folder.

  blender -b --factory-startup -P scripts/clips_extra.py
  blender -b cerberus_whelp_extra.blend -P scripts/render_sheets.py -- render 480 Pounce,Breath,...
  blender -b --factory-startup -P scripts/export_extra.py          (-> cerberus_whelp_extra.glb)

Only the shipped bones are keyed (rotation + location; scale stays 1 in every new clip). Every clip starts on the
idle frame-0 pose and ends on it (held the last 2-3 frames). Legs are planted with analytic 2-bone IK (feet stay
where the idle frame 0 puts them unless a key lifts / moves them), applied as a delta on top of the idle legs so
frame 0 and the last frame are exactly the idle values.

New clips (30 fps, t = clip frame 0..N, scene frame = t + 1):
  cerberus_whelp_pounce  82  impact 28.5 (0.95 s, the launch: last coil frame 28, first launch frame 29)
      0-6 settle | 6-16 sinks into a crouch, heads drop, snarls | 16-27 coiled tell: butt wiggle, tail lash, each
      head its own snarl (F weaves, C chatters, P cocks low) | 28 deepest coil | 29-33 LAUNCH extension | 33-52 flying
      stretch, jaws wide, forelegs reaching | 54 lands (compress) | 55-66 skid + front-paw scrabble | 66-76 shake-off
      | 79 idle
  cerberus_whelp_breath  45  impact 24 (0.8 s)
      0-5 dip | 5-19 rears back, heads to the sky, chest heaves (inhale) | 19-21 hang | 24 SNAP forward, heads low
      fanned out, jaws wide | 24-33 hold (breath) with shudder | 33-42 recover
  cerberus_whelp_summon  48  impact 25.5 (0.85 s, peak held 25-26)
      0-5 dip | 5-16 sits back on the haunches | 16-25 heads climb to the sky, jaws open | 25-26 howl peak |
      26-36 sustained, heads sway | 36-45 settles
  cerberus_whelp_howl    84  impact 30 (1.0 s), chest heaves at 30 / 43.5 / 57 / 70.5
      0-14 braces wide (front paws step out) | 14-27 heads gather low (inhale) | 30 heads THROW up into the howl |
      30-72 sustained howl, heads sweeping, a heave per ring | 72-81 recovers, paws step back in
  cerberus_whelp_roar    54  (no impact)
      0-7 dip | 7-18 rears up on the hind legs, forepaws up | 18-29 roaring at the sky, forepaws paddling |
      29-34 slams the forepaws down (34) | 34-40 roars at the ground | 40-51 settles
  cerberus_whelp_hit     12
      0-2 sharp recoil (heads jerk back, body flinches back + sideways) | 2-11 softer settle
  cerberus_whelp_spawn   24
      0 sunk in the ground, hunched, forepaws hooked over the edge | 0-17 climbs out (left paw, right paw, heave)
      | 17-21 settles | 21-24 idle frame 0
"""
import os

KIT = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\roblox\assets\mob_clips\cerberus_whelp"
_src = open(os.path.join(KIT, "scripts", "build.py"), encoding="utf-8").read()
_cut = _src.index("finish(V((GX, -3.5, 0)), SHOTS, END)")
exec(compile(_src[:_cut], os.path.join(KIT, "scripts", "build.py"), "exec"), globals())  # noqa: S102

# ------------------------------------------------------------------ the pose machinery
IDLE0 = idle(0)
KIN = RI                                   # any rig instance: kinematics only depend on the bone heads
LEGS = {"fl_L": ("fl1_L", "fl2_L", "fl3_L"), "fl_R": ("fl1_R", "fl2_R", "fl3_R"),
        "bl_L": ("bl1_L", "bl2_L", "bl3_L"), "bl_R": ("bl1_R", "bl2_R", "bl3_R")}
_M0 = KIN.fk(IDLE0)
FOOT0 = {lg: _M0[b[2]].translation.copy() for lg, b in LEGS.items()}
PAW0 = {lg: _M0[b[2]].to_3x3() for lg, b in LEGS.items()}
LEGLEN = {lg: (KIN.heads[b[1]] - KIN.heads[b[0]]).length + (KIN.heads[b[2]] - KIN.heads[b[1]]).length for lg, b in LEGS.items()}


def _pole_local(lg):
    """the idle frame-0 knee/elbow bend direction, in the leg's parent bone frame (so it rides with the body)."""
    up, lo, end = LEGS[lg]
    a, k, e = _M0[up].translation, _M0[lo].translation, _M0[end].translation
    ax = (e - a).normalized()
    d = (k - a) - ax * (k - a).dot(ax)
    return _M0[KIN.parent[up]].to_3x3().transposed() @ d.normalized()


POLE_L = {lg: _pole_local(lg) for lg in LEGS}


def _ik_abs(p):
    q = dict(p)
    Ms = KIN.fk(p)
    for lg, (up, lo, end) in LEGS.items():
        off = V(_vec(p.get("~" + lg, (0.0, 0.0, 0.0))))
        pr = _vec(p.get("~" + lg + "^", (0.0, 0.0, 0.0)))
        Rw = Euler([x * D2R for x in pr]).to_matrix() @ PAW0[lg]
        KIN.ik2(q, up, lo, end, FOOT0[lg] + off, Ms[KIN.parent[up]].to_3x3() @ POLE_L[lg], end_rot=Rw)
    return q


IK0 = _ik_abs(IDLE0)
LEGBONES = [b for bs in LEGS.values() for b in bs]


def _R(e):
    return Euler([x * D2R for x in _vec(e)]).to_matrix()


def settle(p):
    """planted forefeet keep the ground: if the pose lifts the shoulders past the (nearly straight) foreleg's reach,
    the body sinks (hips@ z) by the excess -- idle frame 0 is untouched (its legs sit below the limit)."""
    p = dict(p)
    for _ in range(5):
        Ms = KIN.fk(p)
        ex = 0.0
        for lg in ("fl_L", "fl_R"):
            off = V(_vec(p.get("~" + lg, (0.0, 0.0, 0.0))))
            if off.z > 0.005:
                continue
            d = (FOOT0[lg] + off - Ms[LEGS[lg][0]].translation).length
            ex = max(ex, d - 0.9945 * LEGLEN[lg])
        if ex <= 1e-5:
            break
        h = _vec(p.get("hips@", (0.0, 0.0, 0.0)))
        p["hips@"] = (h[0], h[1], h[2] - ex * 1.02)
    return p


JAWHINGE = {h: HEAD0[h] + V((0.04, 0, -0.04)) * HS - KIN.heads[f"jaw{h}"] for h in HEADS}   # true hinge, rel. to the jaw bone head


def hinge_jaws(p):
    """the kit's jaw bones pivot well below the skull (fine for the idle's small pants); for the wide-open jaws here
    the extra opening (beyond the idle frame-0 angle) turns about the real hinge at the back of the mouth via a
    jaw@ offset -- zero whenever the jaw is at its idle frame-0 angle."""
    for h in HEADS:
        k = f"jaw{h}"
        Rt = _R(p.get(k, (0.0, 0.0, 0.0)))
        Ri = _R(IDLE0.get(k, (0.0, 0.0, 0.0)))
        off = (Ri - Rt) @ JAWHINGE[h]
        p[k + "@"] = tuple(a + b for a, b in zip(_vec(p.get(k + "@", (0.0, 0.0, 0.0))), off))
    return p


def solve_legs(p, prev=None):
    p = hinge_jaws(settle(p))
    """legs = IK(p) composed as a rotation delta on top of p's own (idle + overlay) leg rotations:
    final = R_ik(p) @ R_ik(idle0)^-1 @ R_p  -> exactly the idle values when p is the idle pose."""
    q = _ik_abs(p)
    out = dict(p)
    for b in LEGBONES:
        Rf = _R(q[b]) @ _R(IK0[b]).transposed() @ _R(p.get(b, (0.0, 0.0, 0.0)))
        e = Rf.to_euler("XYZ", Euler([x * D2R for x in _vec(IDLE0.get(b, (0.0, 0.0, 0.0)))]))
        out[b] = tuple(math.degrees(x) for x in e)
        if prev is not None:
            prev[b] = out[b]
    return {k: v for k, v in out.items() if not k.startswith("~")}


def lag_sample(track, t, lags):
    base = track(t)
    out = dict(base)
    cache = {}
    for k in base:
        bn = k.rstrip("@%^").lstrip("~")
        lag = 0
        for pre, lg in lags.items():
            if bn == pre or bn.startswith(pre):
                lag = lg
        if lag:
            if lag not in cache:
                cache[lag] = track(max(0.0, t - lag))
            out[k] = cache[lag].get(k, (0.0, 0.0, 0.0))
    return out


def env(t, n, a=6.0, b=6.0):
    """0 at both ends, 1 in the middle (smooth ramps a frames in, b frames out)."""
    return smooth(t / a) * smooth((n - t) / b)


def mane_sec(t, n, amp, per, a=6, b=8):
    m = padd(mane(t, amp, per), pscale(mane(0, amp, per), -1.0))
    return pscale(m, env(t, n, a, b))


def tail_sec(t, n, amp, per, a=6, b=8):
    m = padd(tail(t, amp, per), pscale(tail(0, amp, per), -1.0))
    return pscale(m, env(t, n, a, b))


def H(h, neck=(0, 0, 0), head=(0, 0, 0), jaw=0.0, ear=0.0):
    return {f"neck{h}": neck, f"head{h}": head, f"jaw{h}": (0, jaw, 0), f"ear{h}": (0, ear, 0)}


def P(*ds):
    return padd(*ds)


def make(n, tracks, lags, extra=None):
    prev = {}

    def raw(t):
        d = padd(*[lag_sample(tr, t, lags) for tr in tracks])
        if extra:
            d = padd(d, extra(t))
        return padd(IDLE0, d)

    def fn(t):
        if t == 0:
            prev.clear()
        return solve_legs(raw(t), prev)
    fn.raw = raw
    return fn


HEADLAGS = {"neck": 1, "head": 2, "jaw": 2, "ear": 3, "sn": 3, "tail": 2}

# ------------------------------------------------------------------ POUNCE (82 f, launch at 28.5)
PN = 82
_crouch = P({"hips@": (-0.08, 0, -0.2), "hips": (0, 6, 0), "spine": (0, 8, 0), "chest": (0, 8, 0), "chest@": (0, 0, -0.02),
             "~fl_L": (0.05, 0, 0), "~fl_R": (0.03, 0, 0), "root": (0, 0, 0),
             "tail0": (0, 14, 0), "tail1": (0, 10, 0)},
            H("F", (-6, 24, 10), (8, -16, -6), 28, -34), H("C", (0, 30, 0), (0, -20, 0), 22, -36), H("P", (8, 20, -6), (-14, -12, 10), 32, -30))
_coil = P(_crouch, {"hips@": (-0.03, 0, -0.03), "spine": (0, 3, 0), "chest": (0, 3, 0)},
          H("F", (0, 4, -4), (0, -4, 0), 6, -6), H("C", (0, 4, 0), (0, -4, 0), 10, -6), H("P", (0, 4, 4), (0, -4, 0), 6, -6))
_launch = P({"hips@": (0.06, 0, 0.1), "hips": (0, -8, 0), "spine": (0, -6, 0), "chest": (0, -8, 0), "chest@": (0, 0, 0.01),
             "~fl_L": (0.32, 0.0, 0.26), "~fl_R": (0.26, 0.0, 0.2), "~fl_L^": (0, -40, 0), "~fl_R^": (0, -30, 0),
             "~bl_L": (-0.3, 0, 0.12), "~bl_R": (-0.26, 0, 0.08), "~bl_L^": (0, 50, 0), "~bl_R^": (0, 44, 0),
             "tail0": (0, -6, 0), "tail1": (0, -10, 0), "tail2": (0, -6, 0)},
            H("F", (-10, 22, 10), (6, -10, -8), 50, -44), H("C", (0, 26, 0), (0, -12, 0), 54, -46), H("P", (10, 20, -10), (-6, -8, 8), 46, -42))
_fly = P(_launch, {"hips@": (0.02, 0, 0.02), "~fl_L": (0.04, 0, -0.04), "~fl_R": (0.06, 0, 0.0), "~bl_L": (-0.03, 0, 0.0)},
         H("F", (0, 4, 0), (0, 0, 0), 4, 0), H("C", (0, 4, 0), (0, 0, 0), -4, 0), H("P", (0, 2, 0), (0, 0, 0), 6, 0))
_reach = P({"hips@": (0.04, 0, 0.05), "hips": (0, -4, 0), "spine": (0, -2, 0), "chest": (0, 2, 0),
            "~fl_L": (0.24, 0, 0.08), "~fl_R": (0.2, 0, 0.12), "~fl_L^": (0, -20, 0), "~fl_R^": (0, -24, 0),
            "~bl_L": (-0.16, 0, 0.1), "~bl_R": (-0.12, 0, 0.12), "~bl_L^": (0, 30, 0), "~bl_R^": (0, 30, 0)},
           H("F", (-8, 26, 10), (4, -6, -6), 34, -38), H("C", (0, 30, 0), (0, -8, 0), 30, -40), H("P", (8, 24, -10), (-4, -6, 6), 38, -36))
_land = P({"hips@": (0.0, 0, -0.11), "hips": (0, 8, 0), "spine": (0, 8, 0), "chest": (0, 8, 0), "chest@": (0, 0, -0.015),
           "~fl_L": (0.14, 0, 0), "~fl_R": (0.11, 0, 0), "~bl_L": (0.08, 0, 0), "~bl_R": (0.1, 0, 0), "tail0": (0, 10, 0), "tail1": (0, 8, 0)},
          H("F", (-4, 34, 6), (0, 10, 0), 8, -20), H("C", (0, 38, 0), (0, 12, 0), 4, -22), H("P", (4, 32, -6), (0, 8, 0), 12, -18))
_skid = P({"hips@": (-0.08, 0, -0.06), "hips": (0, -2, 0), "spine": (0, 2, 0), "chest": (0, -2, 0),
           "~fl_L": (0.16, 0, 0), "~fl_R": (0.13, 0, 0), "~bl_L": (0.06, 0, 0), "~bl_R": (0.08, 0, 0), "tail0": (0, -8, 6), "tail1": (0, -6, 10)},
          H("F", (-6, 6, 12), (4, -2, 8), 16, -20), H("C", (0, 4, 0), (0, -4, 0), 12, -16), H("P", (6, 8, -12), (-4, 0, -8), 18, -22))
_brace = P({"hips@": (-0.03, 0, -0.03), "~fl_L": (0.05, 0, 0), "~fl_R": (0.04, 0, 0), "~bl_L": (0.02, 0, 0), "~bl_R": (0.03, 0, 0)})


def _shake(side, amt):
    return P({"chest": (16 * side * amt, 0, -6 * side * amt), "spine": (8 * side * amt, 0, 0), "hips": (-4 * side * amt, 0, 0)},
             H("F", (0, 0, 0), (30 * side * amt, 0, 10 * side * amt), 10 * amt, 30 * amt), H("C", (0, 0, 0), (34 * side * amt, 0, 0), 14 * amt, 34 * amt),
             H("P", (0, 0, 0), (30 * side * amt, 0, -10 * side * amt), 12 * amt, 30 * amt), {"tail2": (0, 0, -20 * side * amt), "tail3": (0, 0, -30 * side * amt)})


POUNCE_TR = Track([(0, {}), (6, pscale(_crouch, 0.15), "smooth"), (16, _crouch, "out"), (24, P(_crouch, pscale(_coil, 0.0), {"hips@": (-0.01, 0, -0.01)}), "smooth"),
                   (28, _coil, "inq"), (29, pblend(_coil, _launch, 0.55), "lin"), (33, _launch, "out"), (44, _fly, "smooth"),
                   (51, _reach, "smooth"), (54, _land, "in"), (57, _skid, "out"), (64, P(_skid, {"hips@": (0.02, 0, 0.0)}), "smooth"),
                   (66, _brace, "smooth"), (68, P(_brace, _shake(1, 1.0)), "out"), (71, P(_brace, _shake(-1, 0.85)), "smooth"),
                   (74, P(_brace, _shake(1, 0.5)), "smooth"), (77, pscale(_brace, 0.4), "smooth"), (79, {}, "smooth")])


def _pounce_extra(t):
    d = {}
    # coiled tell: butt wiggle (cat-like hips yaw/roll) + tail lash, ramping in 14-27
    w = smooth((t - 14) / 4) * (1 - smooth((t - 26) / 2))
    d = padd(d, {"hips": (3 * w * math.sin((t - 14) * 1.3), 0, 5 * w * math.sin((t - 14) * 1.3)),
                 "tail1": (0, 0, 22 * w * math.sin((t - 14) * 0.9)), "tail3": (0, 0, 30 * w * math.sin((t - 15) * 0.9)),
                 "tailhead": (0, 0, 30 * w * math.sin((t - 16) * 0.9))})
    # each head its own snarl: F weaves, C chatters its jaw, P twitches + cocks
    d = padd(d, {"neckF": (0, 0, 8 * w * math.sin((t - 12) * 0.55)), "headF": (6 * w * math.sin((t - 12) * 0.55), 0, 0),
                 "jawC": (0, 9 * w * max(0.0, math.sin(t * 1.9)), 0), "headC": (0, 3 * w * math.sin(t * 1.9), 0),
                 "headP": (10 * w * math.sin((t - 10) * 0.35), 0, 0), "jawP": (0, 6 * w * math.sin(t * 0.8), 0)})
    # flying: C snaps once mid-air, F keeps jaws wide, P shakes its head
    sn = math.exp(-((t - 42) / 2.2) ** 2)
    d = padd(d, {"jawC": (0, -40 * sn, 0), "headC": (0, 8 * sn, 0)})
    fl = smooth((t - 33) / 4) * (1 - smooth((t - 50) / 3))
    d = padd(d, {"headP": (14 * fl * math.sin((t - 33) * 0.7), 0, 0), "headF": (0, 4 * fl * math.sin((t - 33) * 0.5), 0)})
    # scrabble on landing: forepaws (and hind paws) pick up in quick alternation while skidding
    for lg, ts, h in (("fl_L", (56, 60, 64), 0.07), ("fl_R", (58, 62), 0.07), ("bl_L", (57, 61), 0.04), ("bl_R", (59, 63), 0.04)):
        for t0 in ts:
            u = max(0.0, 1 - abs(t - t0) / 1.6)
            u = smooth(u)
            d = padd(d, {"~" + lg: (0.04 * u if lg.startswith("fl") else -0.03 * u, 0, h * u), "~" + lg + "^": (0, (-25 if lg.startswith("fl") else 25) * u, 0)})
    d = padd(d, mane_sec(t, 79, 16, 18), tail_sec(t, 79, 10, 30))
    return d


pounce = make(PN, [POUNCE_TR], HEADLAGS, _pounce_extra)

# ------------------------------------------------------------------ BREATH (45 f, impact 24)
BN = 45
_bdip = P({"hips@": (0.01, 0, -0.03), "chest": (0, 4, 0)}, H("F", (0, 8, 0), (0, 4, 0), -4, -6), H("C", (0, 8, 0), (0, 4, 0), -4, -6), H("P", (0, 8, 0), (0, 4, 0), -4, -6))
_inhale = P({"hips@": (-0.08, 0, -0.04), "hips": (0, -10, 0), "spine": (0, -6, 0), "chest": (0, -10, 0), "chest@": (0, 0, 0.025),
             "~fl_L": (0.0, 0, 0.0), "tail0": (0, -16, 0), "tail1": (0, -10, 0)},
            H("F", (-28, -20, 34), (10, -38, 10), 14, -24), H("C", (0, -40, 0), (0, -34, 0), 10, -26), H("P", (26, -16, -32), (-10, -34, -10), 16, -22))
_inhale2 = P(_inhale, {"chest": (0, -3, 0), "chest@": (0, 0, 0.008)}, H("F", (0, -4, 0), (0, -4, 0), 2, 0), H("C", (0, -4, 0), (0, -4, 0), 2, 0), H("P", (0, -4, 0), (0, -4, 0), 2, 0))
_blast = P({"hips@": (0.07, 0, -0.06), "hips": (0, 6, 0), "spine": (0, 6, 0), "chest": (0, 10, 0), "chest@": (0, 0, -0.01),
            "tail0": (0, 8, 0), "tail1": (0, 6, 0)},
           H("F", (-14, 34, 26), (6, 14, 10), 54, -46), H("C", (0, 40, 0), (0, 16, 0), 58, -48), H("P", (14, 30, -26), (-8, 12, -12), 50, -44))
_blastb = P(_blast, {"hips@": (-0.015, 0, 0.01), "chest": (0, -2, 0)}, H("F", (0, -3, 0), (0, -2, 0), -6, 0), H("C", (0, -3, 0), (0, -2, 0), -6, 0), H("P", (0, -3, 0), (0, -2, 0), -6, 0))
BREATH_TR = Track([(0, {}), (5, _bdip, "smooth"), (17, _inhale, "out"), (21, _inhale2, "smooth"), (24, _blast, "in"), (26, P(_blast, {"hips@": (0.01, 0, -0.01)}), "out"),
                   (33, _blastb, "smooth"), (42, {}, "smooth")])


def _breath_extra(t):
    sh = smooth((t - 25) / 1) * (1 - smooth((t - 31) / 3))
    d = {"headF": (5 * sh * math.sin(t * 2.7), 0, 0), "headC": (0, 4 * sh * math.sin(t * 3.1), 0), "headP": (-5 * sh * math.sin(t * 2.4 + 1), 0, 0),
         "jawF": (0, 5 * sh * math.sin(t * 3.3), 0), "jawC": (0, 5 * sh * math.sin(t * 2.9 + 1), 0), "jawP": (0, 5 * sh * math.sin(t * 3.7 + 2), 0)}
    return padd(d, mane_sec(t, 42, 14, 20), tail_sec(t, 42, 10, 30))


breath = make(BN, [BREATH_TR], {"neck": 1, "head": 1, "jaw": 1, "ear": 2, "sn": 3, "tail": 2}, _breath_extra)

# ------------------------------------------------------------------ SUMMON (48 f, impact 25.5)
SN = 48
_sdip = P({"hips@": (0.0, 0, -0.03)}, H("F", (0, 8, 0), (0, 4, 0)), H("C", (0, 8, 0), (0, 4, 0)), H("P", (0, 8, 0), (0, 4, 0)))
_sit = P({"hips@": (-0.06, 0, -0.17), "hips": (0, -24, 0), "spine": (0, 6, 0), "chest": (0, 6, 0), "~fl_L": (-0.04, 0, 0), "~fl_R": (-0.03, 0, 0),
          "tail0": (0, 30, 0), "tail1": (0, 14, 0)},
         H("F", (-4, -12, 8), (0, -10, 0), 6, -10), H("C", (0, -14, 0), (0, -10, 0), 6, -10), H("P", (4, -10, -8), (0, -8, 0), 6, -10))
_howlpk = P(_sit, {"spine": (0, -4, 0), "chest": (0, -8, 0), "chest@": (0, 0, 0.02)},
            H("F", (-30, -22, 36), (18, -48, 12), 44, -40), H("C", (0, -46, 0), (0, -50, 0), 50, -42), H("P", (24, -14, -30), (-22, -40, -14), 40, -38))
_hold = P(_howlpk, {"chest": (0, 2, 0), "chest@": (0, 0, -0.008)}, H("F", (0, 4, 4), (0, 6, 0), -6, 0), H("C", (0, 6, 0), (0, 6, 0), -8, 0), H("P", (0, 4, -6), (0, 8, 0), -4, 0))
SUMMON_TR = Track([(0, {}), (5, _sdip, "smooth"), (15, _sit, "out"), (25, _howlpk, "out"), (26, _howlpk, "lin"), (35, _hold, "smooth"),
                   (39, pscale(_sit, 0.5), "smooth"), (45, {}, "smooth")])


def _summon_extra(t):
    s = smooth((t - 24) / 2) * (1 - smooth((t - 33) / 4))
    d = {"jawF": (0, 4 * s * math.sin(t * 2.2), 0), "jawC": (0, 4 * s * math.sin(t * 2.6 + 1), 0), "jawP": (0, 4 * s * math.sin(t * 1.9 + 2), 0),
         "neckF": (0, 0, 5 * s * math.sin((t - 24) * 0.5)), "neckP": (0, 0, -5 * s * math.sin((t - 24) * 0.45))}
    return padd(d, mane_sec(t, 45, 16, 20), tail_sec(t, 45, 10, 30))


summon = make(SN, [SUMMON_TR], {"neck": 0, "head": 1, "jaw": 1, "ear": 2, "sn": 3, "tail": 2}, _summon_extra)

# ------------------------------------------------------------------ HOWL (84 f, impact 30, heaves 30 / 43.5 / 57 / 70.5)
HN = 84
WIDE = {"~fl_L": (0.03, 0.07, 0), "~fl_R": (0.03, -0.07, 0), "~bl_L": (0.0, 0.04, 0), "~bl_R": (0.0, -0.04, 0)}
_hbrace = P(WIDE, {"hips@": (-0.02, 0, -0.07), "chest": (0, 4, 0), "spine": (0, 2, 0)},
            H("F", (-6, 6, 8), (0, 2, 0), 8, -16), H("C", (0, 6, 0), (0, 2, 0), 8, -16), H("P", (6, 6, -8), (0, 2, 0), 8, -16))
_gather = P(WIDE, {"hips@": (0.02, 0, -0.1), "chest": (0, 12, 0), "spine": (0, 6, 0), "chest@": (0, 0, -0.015)},
            H("F", (4, 34, -6), (0, 16, 0), 4, -28), H("C", (0, 40, 0), (0, 18, 0), 2, -30), H("P", (-4, 32, 6), (0, 14, 0), 4, -28))
_howlup = P(WIDE, {"hips@": (-0.04, 0, -0.04), "hips": (0, -8, 0), "spine": (0, -4, 0), "chest": (0, -10, 0), "chest@": (0, 0, 0.02),
                   "tail0": (0, -18, 0), "tail1": (0, -10, 0)},
            H("F", (-30, -20, 38), (16, -42, 14), 48, -40), H("C", (0, -42, 0), (0, -42, 0), 54, -44), H("P", (28, -16, -36), (-16, -38, -14), 46, -40))
_howlmid = P(_howlup, {"chest": (0, 3, 0), "chest@": (0, 0, -0.006)}, H("F", (0, 6, 0), (0, 6, 0), -6, 0), H("C", (0, 6, 0), (0, 6, 0), -6, 0), H("P", (0, 6, 0), (0, 6, 0), -6, 0))
_hstep = {"~fl_L": (0.02, 0.04, 0.0), "~fl_R": (0.02, -0.04, 0.0)}
HOWL_TR = Track([(0, {}), (14, _hbrace, "smooth"), (24, _gather, "smooth"), (27, P(_gather, {"hips@": (0, 0, -0.01)}, H("C", (0, 3, 0))), "smooth"),
                 (30, _howlup, "outq"), (50, _howlmid, "smooth"), (64, _howlup, "smooth"), (72, _howlmid, "smooth"),
                 (77, P(pscale(WIDE, 0.5), pscale(_hbrace, 0.3)), "smooth"), (81, {}, "smooth")])
HEAVES = (30.0, 43.5, 57.0, 70.5)


def _howl_extra(t):
    d = {}
    # bracing steps (front paws step out 2-8 / 5-11, back paws 7-12), and back in during recovery (72-80)
    for lg, t0, t1, out in (("fl_L", 2, 8, 1), ("fl_R", 5, 11, 1), ("bl_L", 7, 11, 1), ("bl_R", 9, 13, 1), ("fl_L", 72, 77, -1), ("fl_R", 75, 80, -1)):
        u = clamp((t - t0) / (t1 - t0))
        lift = math.sin(math.pi * u) * (0.06 if lg.startswith("fl") else 0.04)
        d = padd(d, {"~" + lg: (0, 0, lift), "~" + lg + "^": (0, (-20 if lg.startswith("fl") else 20) * math.sin(math.pi * u), 0)})
    # a heave per ring: fast rise into the beat, slow decay; heads thrust up, jaws widen
    for k, tb in enumerate(HEAVES):
        x = t - tb
        pulse = (math.exp(-(x / 1.4) ** 2) if x < 0 else math.exp(-x / 5.0)) * (1.0 if k else 0.6) * smooth((79 - t) / 6)
        d = padd(d, {"chest": (0, -6 * pulse, 0), "chest@": (0, 0, 0.022 * pulse), "spine": (0, -3 * pulse, 0), "hips@": (0, 0, 0.01 * pulse)},
                 {"neckF": (0, -6 * pulse, 0), "neckC": (0, -7 * pulse, 0), "neckP": (0, -6 * pulse, 0),
                  "jawF": (0, 8 * pulse, 0), "jawC": (0, 8 * pulse, 0), "jawP": (0, 8 * pulse, 0), "earF": (0, -8 * pulse, 0), "earP": (0, -8 * pulse, 0)})
    # heads sweeping across the arc (slow keyed-feeling pans, each head its own)
    sw = smooth((t - 31) / 6) * (1 - smooth((t - 68) / 6))
    u = clamp((t - 30) / 42)
    d = padd(d, {"neckF": (0, 0, sw * 18 * math.sin(math.pi * 2 * u)), "headF": (sw * 8 * math.sin(math.pi * 2 * u), 0, 0),
                 "neckC": (0, 0, sw * 16 * math.sin(math.pi * 2 * u + 2.1)), "neckP": (0, 0, sw * 18 * math.sin(math.pi * 2 * u + 4.2)),
                 "headP": (sw * 8 * math.sin(math.pi * 2 * u + 4.2), 0, 0), "chest": (sw * 3 * math.sin(math.pi * 2 * u), 0, sw * 5 * math.sin(math.pi * 2 * u + 2.1))})
    return padd(d, mane_sec(t, 81, 18, 16, 8, 8), tail_sec(t, 81, 12, 28, 8, 8))


howl = make(HN, [HOWL_TR], {"neck": 1, "head": 2, "jaw": 1, "ear": 2, "sn": 3, "tail": 2}, _howl_extra)

# ------------------------------------------------------------------ ROAR (54 f)
RN = 54
_rdip = P({"hips@": (0.03, 0, -0.06), "hips": (0, 3, 0), "chest": (0, 6, 0), "chest@": (0, 0, -0.01)},
          H("F", (0, 18, 0), (0, 8, 0), 6, -14), H("C", (0, 20, 0), (0, 8, 0), 6, -14), H("P", (0, 18, 0), (0, 8, 0), 6, -14))
_rear = P({"hips@": (-0.1, 0, -0.1), "hips": (0, -44, 0), "spine": (0, 4, 0), "chest": (0, 2, 0),
           "~fl_L": (-0.02, 0.02, 0.46), "~fl_R": (0.02, -0.02, 0.4), "~fl_L^": (0, 70, 0), "~fl_R^": (0, 60, 0),
           "fl1_L": (0, -10, 0), "fl1_R": (0, -4, 0), "tail0": (0, 40, 0), "tail1": (0, 20, 0), "tail2": (0, 10, 0)},
          H("F", (-26, -4, 36), (18, -20, 12), 52, -44), H("C", (0, -14, 0), (0, -20, 0), 58, -46), H("P", (26, -2, -36), (-18, -18, -14), 50, -42))
_rear2 = P(_rear, {"hips": (0, -4, 0), "hips@": (0, 0, 0.01), "~fl_L": (0.04, 0, 0.04), "~fl_R": (-0.02, 0, 0.06)},
           H("F", (6, -4, 6), (8, -6, 0), 4, 0), H("C", (0, -6, 0), (0, -6, 0), 4, 0), H("P", (-6, -4, -6), (-8, -6, 0), 4, 0))
_slam = P({"hips@": (0.04, 0, -0.12), "hips": (0, 8, 0), "spine": (0, 8, 0), "chest": (0, 10, 0), "chest@": (0, 0, -0.02),
           "~fl_L": (0.08, 0.03, 0), "~fl_R": (0.06, -0.03, 0), "tail0": (0, -10, 0), "tail1": (0, -6, 0)},
          H("F", (-16, 30, 24), (8, 14, 10), 56, -46), H("C", (0, 36, 0), (0, 16, 0), 60, -48), H("P", (16, 28, -24), (-8, 12, -10), 54, -44))
_slamb = P(_slam, {"hips@": (-0.02, 0, 0.05), "chest": (0, -4, 0)}, H("F", (0, -6, 0), (0, -4, 0), -8, 0), H("C", (0, -6, 0), (0, -4, 0), -8, 0), H("P", (0, -6, 0), (0, -4, 0), -8, 0))
ROAR_TR = Track([(0, {}), (7, _rdip, "smooth"), (17, _rear, "out"), (22, P(_rear, {"hips": (0, -2, 0)}), "smooth"), (29, _rear2, "smooth"),
                 (34, _slam, "in"), (36, P(_slam, {"hips@": (0, 0, -0.015)}), "out"), (41, _slamb, "smooth"), (47, pscale(_slamb, 0.25), "smooth"), (51, {}, "smooth")])


def _roar_extra(t):
    w = smooth((t - 17) / 3) * (1 - smooth((t - 29) / 2))
    d = {"~fl_L": (0.04 * w * math.sin((t - 17) * 0.8), 0, 0.04 * w * math.sin((t - 17) * 0.8 + 1.2)),
         "~fl_R": (0.04 * w * math.sin((t - 17) * 0.8 + 2.4), 0, 0.04 * w * math.sin((t - 17) * 0.8 + 3.6)),
         "headF": (12 * w * math.sin((t - 17) * 0.6), 0, 0), "headP": (-10 * w * math.sin((t - 18) * 0.5), 0, 0),
         "jawC": (0, 5 * w * math.sin(t * 2.5), 0), "jawF": (0, 5 * w * math.sin(t * 2.1 + 1), 0)}
    sh = smooth((t - 35) / 1) * (1 - smooth((t - 40) / 3))
    d = padd(d, {"headF": (6 * sh * math.sin(t * 2.6), 0, 0), "headC": (0, 4 * sh * math.sin(t * 3.0), 0), "headP": (-6 * sh * math.sin(t * 2.3), 0, 0)})
    return padd(d, mane_sec(t, 51, 20, 16), tail_sec(t, 51, 12, 24))


roar = make(RN, [ROAR_TR], {"neck": 1, "head": 2, "jaw": 1, "ear": 2, "sn": 3, "tail": 2}, _roar_extra)

# ------------------------------------------------------------------ HIT (12 f)
TN = 12
_recoil = P({"hips@": (-0.05, 0.035, 0.0), "hips": (-5, 0, 6), "spine": (6, -4, -4), "chest": (10, -8, -8), "chest@": (0, 0, 0.01), "tail1": (0, 0, 20)},
            H("F", (-10, -22, 14), (18, -18, 10), 22, -36), H("C", (6, -28, -6), (0, -20, 0), 26, -38), H("P", (16, -18, -6), (-12, -14, -16), 18, -34))
_reb = pscale(_recoil, -0.12)
HIT_TR = Track([(0, {}), (2, _recoil, "out"), (4, pscale(_recoil, 0.8), "smooth"), (8, _reb, "smooth"), (11, {}, "smooth")])
hit = make(TN, [HIT_TR], {"head": 1, "jaw": 1, "ear": 1}, lambda t: padd(mane_sec(t, 11, 20, 10, 2, 6), tail_sec(t, 11, 6, 12, 2, 6)))

# ------------------------------------------------------------------ SPAWN (24 f)
PWN = 24
_sunk = P({"root@": (0, 0, -0.42), "hips@": (-0.02, 0, -0.06), "hips": (0, -6, 0), "spine": (0, 10, 0), "chest": (0, 10, 0),
           "~fl_L": (0.2, 0.02, 0.38), "~fl_R": (0.14, -0.02, 0.32), "~fl_L^": (0, 30, 0), "~fl_R^": (0, 30, 0),
           "~bl_L": (0.02, 0, 0.0), "~bl_R": (0.02, 0, 0.0), "tail0": (0, 26, 0), "tail1": (0, 20, 0), "tail2": (0, 10, 0)},
          H("F", (-4, 30, 6), (4, -14, -4), 22, -30), H("C", (0, 34, 0), (0, -18, 0), 18, -32), H("P", (4, 26, -6), (-4, -12, 4), 24, -28))
_climb1 = P(_sunk, {"root@": (0, 0, 0.16), "hips": (0, -4, 0), "~fl_L": (-0.08, 0, -0.16), "~fl_L^": (0, -30, 0), "chest": (0, -4, 0)},
            H("F", (0, -10, 0), (0, 6, 0), -8, 4), H("C", (0, -8, 0), (0, 4, 0), -4, 0), H("P", (0, -6, 0), (0, 4, 0), 0, 0))
_climb2 = P(_climb1, {"root@": (0, 0, 0.15), "hips": (0, 4, 0), "~fl_L": (-0.1, 0, -0.22), "~fl_R": (-0.14, 0, -0.32), "~fl_R^": (0, -30, 0),
                      "~fl_L^": (0, 0, 0), "spine": (0, -6, 0)},
            H("F", (0, -10, 0), (0, 0, 0), -6, 10), H("C", (0, -12, 0), (0, 0, 0), -6, 12), H("P", (0, -10, 0), (0, 0, 0), -8, 10))
_up = P({"root@": (0, 0, 0.02), "hips@": (0.0, 0, 0.02), "chest": (0, -4, 0)},
        H("F", (-4, -8, 6), (6, -6, 0), 10, 0), H("C", (0, -10, 0), (0, -6, 0), 12, 0), H("P", (4, -6, -6), (-6, -6, 0), 10, 0))
SPAWN_TR = Track([(0, _sunk), (7, _climb1, "smooth"), (13, _climb2, "smooth"), (17, _up, "out"), (21, {}, "smooth")])


def _spawn_extra(t):
    d = {}
    for lg, t0, t1 in (("bl_L", 12, 17), ("bl_R", 14, 19)):         # hind paws step up onto the floor
        u = clamp((t - t0) / (t1 - t0))
        d = padd(d, {"~" + lg: (0.03 * math.sin(math.pi * u), 0, 0.05 * math.sin(math.pi * u))})
    return padd(d, mane_sec(t, 21, 18, 12, 1, 4), tail_sec(t, 21, 12, 16, 1, 4))


spawn = make(PWN, [SPAWN_TR], {"head": 1, "jaw": 1, "ear": 2, "sn": 2, "tail": 2}, _spawn_extra)

# ------------------------------------------------------------------ stations (review only; the export keeps the Idle rig)
NEW = [("Pounce", "pounce", PN, pounce, "POUNCE  coil / launch / skid", [1, 10, 17, 25, 29, 30, 33, 45, 55, 59, 69, 72]),
       ("Breath", "breath", BN, breath, "BREATH  inhale / snap", [1, 6, 12, 18, 21, 23, 25, 27, 31, 35, 39, 44]),
       ("Summon", "summon", SN, summon, "SUMMON  sit + howl to the sky", [1, 6, 11, 16, 20, 23, 26, 27, 31, 36, 41, 46]),
       ("Howl", "howl", HN, howl, "HOWL  of the Gate", [1, 6, 15, 25, 28, 31, 39, 45, 52, 58, 71, 79]),
       ("Roar", "roar", RN, roar, "ROAR  rear up + slam", [1, 8, 14, 18, 22, 27, 31, 34, 35, 38, 43, 50]),
       ("Hit", "hit", TN, hit, "HIT  recoil", [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13]),
       ("Spawn", "spawn", PWN, spawn, "SPAWN  climbs out", [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 22, 25])]
EXTRA_ACTIONS = {}
for i, (st, nm, n, fn, lab, frames) in enumerate(NEW):
    station(st)
    O = V((GX * (i % 4), -14.0 - 7.0 * (i // 4), 0))
    R_ = hellhound(f"CER_{st}_Rig", O, YAW)
    EXTRA_ACTIONS[nm] = R_.clip(f"cerberus_whelp_{nm}", n, fn).name
    label(st, lab, O + V((0, -1.6, 0.05)))
    SHOTS[st] = (O + V((-0.05, 0, 0.6)), 3.0, frames, st)
    SHOTS["Game" + st] = (O + V((-0.05, 0, 0.5)), 6.0, frames, st)

HERE = KIT
MOB = "cerberus_whelp_extra"            # finish() saves HERE/<MOB>_toon.blend -> renamed below
finish(V((GX, -10.0, 0)), SHOTS, END)
_toon = os.path.join(KIT, "cerberus_whelp_extra_toon.blend")
_out = os.path.join(KIT, "cerberus_whelp_extra.blend")
bpy.ops.wm.save_as_mainfile(filepath=_out)
if os.path.exists(_toon):
    os.remove(_toon)
print("EXTRA saved", _out, EXTRA_ACTIONS)
