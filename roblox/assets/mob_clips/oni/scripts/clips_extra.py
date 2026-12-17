"""Shuten-doji / oni EXTRA clips (Pantheon Trials), exec'd by build.py into its globals right before finish().

Same rig, same bones, one new station per clip (an Action <oni>_<clip> on that station's armature, 30 fps, keyed
from t = 0 at scene frame 1). Every clip starts on idle t=0 and ends on idle t=0 (held >= 2 frames).
Rotation + translation only (no bone scale beyond what idle t=0 already has: 1.0). No new bones / parts.

  slam     57 f  hit 30    two-handed overhead smash: dip, rise on the toes with the kanabo hanging behind the head,
                           step + whole body into the ground, club wedged, slow heave back to the shoulder
  quake    90 f  hits 30 / 43.5 / 57 / 70.5   sumo shiko: left stomp, right stomp, left fist pound, two-handed club pound
  summon   48 f  peak 25.5 gathers low, throws the left arm at the sky and bellows, holds, settles
  rampage 106 f  launch 34.5  head down + paws the ground three times | charge run in place | trips (70.5), sprawls
                           onto hands and knees, dazed (punish window ~76-92), hauls itself up
  roar     54 f            braces, spreads the arms, head thrown back bellowing (tremble), beats its chest twice, settles
  hit      12 f            sharp recoil (3 f), softer return
  spawn    24 f            sunk in the ground (root -0.75 m), hands on the rim, climbs out, ends on idle
"""
import json as _json

EXTRA_N = {}
EXTRA_META = {}
I0P = None
I0 = None
GRIP0 = None
HANDL0 = None


def idle_pre(t):
    """idle()'s pose BEFORE its foot IK / club aim (copied from build.py's idle)."""
    N = 72
    b = wave(t, N / 2)
    sn = math.exp(-((t - 40) / 2.5) ** 2)
    return padd(BASE, {"hips@": (0, 0, 0.02 * b), "spine%": (0.04 * b, 0.03 * b, 0.02 * b), "chest%": (0.025 * b, 0.025 * b, 0.02 * b),
                       "chest": (0, -2 * b, 2 * wave(t, N, 0.2)), "neck": (0, 2 * b, 6 * wave(t, N, 0.1)),
                       "head": (5 * wave(t, N, 0.3), -3 * b - 10 * sn, 10 * wave(t, N, 0.15)), "jaw": (0, 6 * sn + 3 * max(0, b), 0),
                       "hair": (4 * wave(t, N / 2, 0.3), 5 * wave(t, N / 2, 0.1), 0), "uarm_L": (3 * wave(t, N, 0.4), 3 * b, 0),
                       "hand_L": (0, 12 * max(0, wave(t, N / 3, 0.2)), 0), "uarm_R": (0, 2 * b, 0), "aim": (0, 0, 0.03 * b)})


def _setup():
    global I0P, I0, GRIP0, HANDL0
    p = idle_pre(0)
    I0 = idle(0)
    Ms = RIG[0].fk(I0)
    GRIP0 = Ms["hand_R"].translation.copy()
    HANDL0 = Ms["hand_L"].translation.copy()
    # pseudo keys (ignored by Rig.pose): club aim, right-hand grip IK + weight, left hand on club, free hand IK,
    # foot offsets (ft*), foot pitch (fp*: + heel up on the ball, - toes up on the heel), knee / elbow poles
    p.update({"grip": tuple(GRIP0), "!wG": 0.0, "!wL": 0.0, "ihL": tuple(HANDL0), "!wHL": 0.0, "ihR": tuple(GRIP0), "!wHR": 0.0,
              "kpL": (1, 0, 0), "kpR": (1, 0, 0), "epR": (0.2, -1, -0.4), "epL": (0.2, 1, -0.4), "kn": (1, 0, 0), "hrL": (0, 0, 0)})
    I0P = p


def K(d=None, **ab):
    """A key pose: idle t=0 + additive deltas d; keyword args set pseudo keys absolutely (wG= -> '!wG')."""
    p = padd(I0P, d or {})
    for k, v in ab.items():
        kk = "!" + k if k.startswith("w") else k
        p[kk] = v if kk.startswith("!") else tuple(v)
    return p


def rblend(a, b, u):
    qa = Euler([math.radians(x) for x in _vec(a)]).to_quaternion()
    qb = Euler([math.radians(x) for x in _vec(b)]).to_quaternion()
    if qa.dot(qb) < 0:
        qb.negate()
    q = qa.slerp(qb, clamp(u))
    return tuple(math.degrees(x) for x in q.to_euler("XYZ", Euler([math.radians(x) for x in _vec(a)])))


def club_frame(d, kn):
    d = V(d).normalized()
    Z = -d
    X = V(kn) - d * V(kn).dot(d)
    if X.length < 1e-3:
        X = V((0, 0, 1)) - d * d.z
    X.normalize()
    Y = Z.cross(X)
    return Matrix((X, Y, Z)).transposed()


def post(p):
    """pseudo keys -> bones: foot IK (offset + pitch + knee pole), right-hand grip IK, club aim, left hand on the
    club, free hand IK, loincloth. With every weight 0 and no offsets this is exactly idle()'s pipeline."""
    R = RIG[0]
    p = dict(p)
    for s in "LR":
        off = V(_vec(p.get("ft" + s, (0, 0, 0))))
        a = _vec(p.get("fp" + s, (0, 0, 0)))[0]
        base = FEET[s] + off
        if a >= 0:
            piv, rel = base + V((0.2, 0, -0.12)), V((-0.2, 0, 0.12))
        else:
            piv, rel = base + V((-0.08, 0, -0.12)), V((0.08, 0, 0.12))
        Ry = Matrix.Rotation(math.radians(a), 3, "Y")
        pole = V(_vec(p.get("kp" + s, (1, 0, 0))))
        if pole.length < 1e-3:
            pole = V((1, 0, 0))
        R.ik2(p, f"thigh_{s}", f"shin_{s}", f"foot_{s}", piv + Ry @ rel, pole, end_rot=Ry)
    d = V(_vec(p.get("aim", (0, 0, -1))))
    wG = float(p.get("!wG", 0.0))
    if wG > 1e-4 and d.length > 1e-4:
        q = dict(p)
        R.ik2(q, "uarm_R", "farm_R", "hand_R", V(p["grip"]), V(_vec(p.get("epR"))))
        for bn in ("uarm_R", "farm_R"):
            p[bn] = rblend(p.get(bn, (0, 0, 0)), q[bn], wG)
        q = dict(p)
        R.orient(q, "hand_R", club_frame(d, _vec(p.get("kn", (1, 0, 0)))))
        p["hand_R"] = rblend(p.get("hand_R", (0, 0, 0)), q["hand_R"], wG)
    p = aim(p)
    wL = float(p.get("!wL", 0.0))
    if wL > 1e-4:
        Ms = R.fk(p)
        tgt = Ms["club"] @ (GRIP + V((0, 0, -0.24)) - R.heads["club"])
        q = dict(p)
        R.ik2(q, "uarm_L", "farm_L", "hand_L", tgt, V(_vec(p.get("epL"))))
        for bn in ("uarm_L", "farm_L"):
            p[bn] = rblend(p.get(bn, (0, 0, 0)), q[bn], wL)
        q = dict(p)
        R.orient(q, "hand_L", Ms["club"].to_3x3() @ Matrix.Rotation(math.pi, 3, "Z"))
        p["hand_L"] = rblend(p.get("hand_L", (0, 0, 0)), q["hand_L"], wL)
    for s in "LR":
        w = float(p.get("!wH" + s, 0.0))
        if w > 1e-4:
            q = dict(p)
            pole = V((-1, 0.6, 0)) if s == "L" else V((-1, -0.6, 0))
            R.ik2(q, f"uarm_{s}", f"farm_{s}", f"hand_{s}", V(p["ih" + s]), pole)
            for bn in (f"uarm_{s}", f"farm_{s}"):
                p[bn] = rblend(p.get(bn, (0, 0, 0)), q[bn], w)
            q2 = dict(p)
            hr = _vec(p.get("hr" + s, (0, 0, 0)))
            R.orient(q2, f"hand_{s}", Euler([math.radians(x) for x in hr]).to_matrix())
            p[f"hand_{s}"] = rblend(p.get(f"hand_{s}", (0, 0, 0)), q2[f"hand_{s}"], w)
    return loin(p)


PREV = {}


def continuous(p):
    """keep each bone's Euler continuous with the previous frame (same rotations, no 360 flips)."""
    out = dict(p)
    for k, v in p.items():
        if k.startswith("!") or k.endswith("@") or k.endswith("%") or k not in RIG[0].heads:
            continue
        e = Euler([math.radians(x) for x in _vec(v)])
        if k in PREV:
            e = e.to_matrix().to_euler("XYZ", PREV[k])
        PREV[k] = e.copy()
        out[k] = tuple(math.degrees(x) for x in e)
    return out


def make_clip(stn, n, fn, at, label_txt, look, ortho, frames, meta):
    station(stn)
    R = mk(f"ONI_{stn}_Rig", at)
    PREV.clear()
    R.clip(f"oni_{stn.lower()}", n, lambda t: continuous(fn(t)))
    label(stn, label_txt, at + V((0, -1.8, 0.05)), LBL)
    SHOTS[stn] = (LW(at, YAW, look), ortho, [f + 1 for f in frames], stn)
    meta = dict(meta)
    meta.update({"frames": n + 1, "length_s": round(n / FPS, 4)})
    EXTRA_META[stn.lower()] = meta
    return R


_setup()
LAG = {"hair": 2, "head": 1, "jaw": 1}

# ============================================================== SLAM (57 f, impact 30)
S_HIT = 30
SL_BODY = Track([
    (0, K()),
    (7, K({"hips@": (-0.04, 0, -0.13), "hips": (0, 6, 0), "spine": (0, 4, 0), "chest": (0, 7, -4), "head": (0, 8, 0)},
          grip=(0.32, -0.3, 1.42), aim=(-0.25, -0.1, 0.96), wG=1.0, wL=0.6), "smooth"),
    (18, K({"hips@": (-0.08, 0, 0.07), "hips": (0, -8, 0), "spine": (0, -8, 0), "chest": (0, -14, 0), "neck": (0, -2, 0), "head": (0, -6, 0),
            "jaw": (0, 14, 0), "hair": (0, 10, 0)},
           grip=(-0.12, -0.1, 2.66), aim=(-0.42, 0.0, -0.9), epR=(0.4, -1, 0.2), epL=(0.4, 1, 0.2), wG=1.0, wL=1.0), "out"),
    (24, K({"hips@": (-0.1, 0, 0.09), "hips": (0, -10, 0), "spine": (0, -9, 0), "chest": (0, -17, 0), "neck": (0, -2, 0), "head": (0, -8, 0),
            "jaw": (0, 18, 0), "hair": (0, 14, 0)},
           grip=(-0.2, -0.08, 2.68), aim=(-0.66, 0.0, -0.75), epR=(0.4, -1, 0.2), epL=(0.4, 1, 0.2), wG=1.0, wL=1.0), "smooth"),
    (S_HIT, K({"root@": (0.0, 0, 0), "hips@": (0.2, 0, -0.3), "hips": (0, 16, 0), "spine": (0, 11, 0), "chest": (0, 16, 0), "neck": (0, -14, 0),
               "head": (0, -16, 0), "jaw": (0, 24, 0), "hair": (0, -16, 0)},
              grip=(0.86, -0.02, 0.7), aim=(0.86, 0.0, -0.51), epR=(0.0, -1, -0.3), epL=(0.0, 1, -0.3), wG=1.0, wL=1.0), "in"),
    (S_HIT + 2, K({"hips@": (0.2, 0, -0.34), "hips": (0, 18, 0), "spine": (0, 12, 0), "chest": (0, 18, 0), "neck": (0, -14, 0), "head": (0, -14, 0),
                   "jaw": (0, 26, 0), "hair": (0, -20, 0)},
                  grip=(0.86, -0.02, 0.68), aim=(0.86, 0.0, -0.51), epR=(0.0, -1, -0.3), epL=(0.0, 1, -0.3), wG=1.0, wL=1.0), "out"),
    (40, K({"hips@": (0.18, 0, -0.3), "hips": (0, 15, 0), "spine": (0, 10, 0), "chest": (0, 14, 0), "neck": (0, -12, 0), "head": (0, -22, 0),
            "jaw": (0, 12, 0)},
           grip=(0.84, -0.03, 0.72), aim=(0.86, 0.0, -0.51), epR=(0.0, -1, -0.3), epL=(0.0, 1, -0.3), wG=1.0, wL=1.0), "smooth"),
    (47, K({"hips@": (0.05, 0, -0.18), "hips": (0, 12, 0), "spine": (0, 8, 0), "chest": (0, 8, 0), "head": (0, -12, 0), "jaw": (0, 8, 0)},
           grip=(0.4, -0.3, 1.5), aim=(0.05, -0.15, 0.99), wG=1.0, wL=0.3), "smooth"),
    (55, K(), "smooth"),
])
SL_FEET = Track([
    (0, {}), (7, {}), (13, {"fpL": (10, 0, 0), "fpR": (10, 0, 0)}),
    (18, {"fpL": (26, 0, 0), "fpR": (26, 0, 0)}, "out"), (24, {"fpL": (30, 0, 0), "fpR": (30, 0, 0)}, "smooth"),
    (27, {"ftL": (0.2, 0.03, 0.12), "fpL": (8, 0, 0), "fpR": (16, 0, 0)}, "in"),
    (S_HIT, {"ftL": (0.34, 0.04, 0.0), "kpL": (0, 0.3, 0), "kpR": (0, -0.3, 0)}, "in"),
    (42, {"ftL": (0.34, 0.04, 0.0), "kpL": (0, 0.3, 0), "kpR": (0, -0.3, 0)}),
    (49, {"ftL": (0.14, 0.02, 0.09)}, "smooth"), (53, {}, "smooth"),
])


def slam(t):
    p = padd(lagged(SL_BODY, t, LAG), SL_FEET(t))
    if S_HIT <= t <= S_HIT + 9:                                     # impact shudder
        k = math.exp(-(t - S_HIT) / 2.5)
        p = padd(p, {"chest": (2.5 * k * math.sin(t * 3.1), 0, 0), "hips@": (0, 0, -0.015 * k * math.cos(t * 2.4))})
    return post(p)


# ============================================================== QUAKE (90 f, hits 30, 43.5, 57, 70.5)
Q1, Q2, Q3, Q4 = 30, 43.5, 57, 70.5
SQ = {"hips@": (0.02, 0.0, -0.34), "hips": (0, 12, 0), "spine": (0, 8, 0), "chest": (0, 10, 0), "neck": (0, -10, 0), "head": (0, -14, 0), "jaw": (0, 20, 0),
      "uarm_L": (18, -24, 0), "farm_L": (0, -46, 0), "hair": (0, -12, 0)}
QB = Track([
    (0, K()),
    (6, K({"hips@": (0, -0.04, -0.12), "hips": (0, 4, 0), "chest": (0, 4, 0), "head": (0, 4, 0)}), "smooth"),
    (12, K({"hips@": (0, -0.12, -0.1), "hips": (8, 2, 0), "chest": (4, 2, 0), "head": (-8, 0, 0), "uarm_L": (30, -10, 0), "farm_L": (0, -30, 0)}), "smooth"),
    (22, K({"hips@": (-0.02, -0.17, -0.04), "hips": (18, -2, 0), "spine": (6, 0, 0), "chest": (6, -4, 0), "neck": (-8, 0, 0), "head": (-14, -8, 0),
            "jaw": (0, 10, 0), "uarm_L": (48, 6, 0), "farm_L": (0, -30, 0), "hair": (0, 8, 0)}), "out"),
    (Q1, K(padd(SQ, {"hips@": (0, 0.04, 0)})), "in"),
    (Q1 + 2, K(padd(SQ, {"hips@": (0, 0.04, -0.04), "chest": (0, 3, 0)})), "out"),
    (35, K({"hips@": (0, 0.1, -0.2), "hips": (-6, 6, 0), "chest": (-4, 6, 0), "head": (6, -6, 0), "uarm_L": (10, -20, 0), "farm_L": (0, -40, 0)}), "smooth"),
    (40, K({"hips@": (-0.02, 0.17, -0.05), "hips": (-18, -2, 0), "spine": (-6, 0, 0), "chest": (-6, -4, 0), "neck": (8, 0, 0), "head": (14, -8, 0),
            "jaw": (0, 10, 0), "uarm_L": (20, -10, 0), "farm_L": (0, -40, 0), "uarm_R": (-12, 0, 0), "hair": (0, 8, 0)}), "out"),
    (Q2, K(padd(SQ, {"hips@": (0, -0.05, -0.02), "uarm_R": (-6, 0, 0)})), "in"),
    (Q2 + 2, K(padd(SQ, {"hips@": (0, -0.05, -0.06), "chest": (0, 3, 0)})), "out"),
    (48, K({"hips@": (-0.04, 0, -0.22), "hips": (0, 2, 0), "chest": (0, -4, -14), "head": (0, -10, 8), "jaw": (0, 12, 0)},
           ihL=(0.0, 0.42, 2.0), wHL=0.0), "smooth"),
    (53, K({"hips@": (-0.06, -0.02, -0.18), "hips": (0, -2, -6), "spine": (0, -4, 0), "chest": (0, -8, -20), "head": (0, -14, 10), "jaw": (0, 16, 0)},
           ihL=(-0.12, 0.36, 2.42), wHL=1.0), "out"),
    (55.3, K({"hips@": (0.04, 0.02, -0.3), "hips": (0, 12, 2), "spine": (0, 8, 0), "chest": (0, 10, 6), "head": (0, -16, 4), "jaw": (0, 20, 0)},
             ihL=(0.5, 0.42, 1.45), wHL=1.0), "in"),
    (Q3, K({"hips@": (0.12, 0.05, -0.44), "hips": (0, 24, 6), "spine": (0, 18, 0), "chest": (0, 22, 14), "neck": (0, -18, 0), "head": (0, -20, 0),
            "jaw": (0, 24, 0), "hair": (0, -14, 0)}, ihL=(0.78, 0.36, 0.2), wHL=1.0, hrL=(0, 30, 0)), "lin"),
    (Q3 + 2, K({"hips@": (0.12, 0.05, -0.47), "hips": (0, 25, 6), "spine": (0, 19, 0), "chest": (0, 24, 14), "neck": (0, -18, 0), "head": (0, -18, 0),
                "jaw": (0, 24, 0)}, ihL=(0.78, 0.36, 0.2), wHL=1.0, hrL=(0, 30, 0)), "out"),
    (61, K({"hips@": (0.02, 0, -0.28), "hips": (0, 6, -4), "spine": (0, 2, 0), "chest": (0, -2, -12), "head": (0, -12, 0), "jaw": (0, 12, 0)},
           ihL=(0.4, 0.4, 0.9), wHL=0.0, grip=(0.28, -0.42, 1.95), aim=(-0.3, -0.25, 0.92), wG=1.0, wL=0.5), "smooth"),
    (66, K({"hips@": (-0.08, -0.02, -0.16), "hips": (0, -8, -6), "spine": (0, -6, 0), "chest": (0, -12, -14), "neck": (0, -4, 0), "head": (0, -14, 0),
            "jaw": (0, 18, 0), "hair": (0, 10, 0)},
           grip=(0.0, -0.3, 2.52), aim=(-0.5, -0.2, -0.84), epR=(0.4, -1, 0.2), epL=(0.4, 1, 0.2), wG=1.0, wL=1.0), "out"),
    (Q4, K({"hips@": (0.14, -0.06, -0.44), "hips": (0, 24, -6), "spine": (0, 18, 0), "chest": (0, 24, -10), "neck": (0, -20, 0), "head": (0, -22, 0),
            "jaw": (0, 26, 0), "hair": (0, -16, 0)},
           grip=(0.8, -0.3, 0.6), aim=(0.82, -0.18, -0.54), epR=(0.0, -1, -0.3), epL=(0.0, 1, -0.3), wG=1.0, wL=1.0), "in"),
    (Q4 + 2, K({"hips@": (0.14, -0.06, -0.47), "hips": (0, 25, -6), "spine": (0, 19, 0), "chest": (0, 26, -10), "neck": (0, -20, 0), "head": (0, -20, 0),
                "jaw": (0, 26, 0), "hair": (0, -18, 0)},
               grip=(0.8, -0.3, 0.58), aim=(0.82, -0.18, -0.54), epR=(0.0, -1, -0.3), epL=(0.0, 1, -0.3), wG=1.0, wL=1.0), "out"),
    (77, K({"hips@": (0.1, -0.04, -0.38), "hips": (0, 20, -4), "spine": (0, 14, 0), "chest": (0, 18, -6), "head": (0, -26, 0), "jaw": (0, 10, 0)},
           grip=(0.78, -0.31, 0.62), aim=(0.82, -0.18, -0.54), epR=(0.0, -1, -0.3), epL=(0.0, 1, -0.3), wG=1.0, wL=1.0), "smooth"),
    (82, K({"hips@": (0.03, 0, -0.16), "hips": (0, 10, 0), "chest": (0, 6, 0), "head": (0, -10, 0), "jaw": (0, 6, 0)},
           grip=(0.4, -0.32, 1.5), aim=(0.05, -0.15, 0.99), wG=1.0, wL=0.2), "smooth"),
    (88, K(), "smooth"),
])
WIDE = {"ftL": (0.0, 0.16, 0.0), "ftR": (0.06, -0.18, 0.0), "kpL": (-0.3, 0.8, 0), "kpR": (-0.3, -0.8, 0)}
QF = Track([
    (0, {}), (3, {"ftR": (0.03, -0.06, 0.1)}, "smooth"), (6, {"ftR": (0.06, -0.12, 0.0)}, "in"),
    (12, {"ftR": (0.06, -0.12, 0.0), "fpL": (8, 0, 0)}, "smooth"),
    (22, {"ftR": (0.06, -0.12, 0.0), "ftL": (0.02, 0.42, 0.88), "kpL": (-0.6, 1.0, 0.3), "fpL": (-10, 0, 0)}, "out"),
    (26, {"ftR": (0.06, -0.12, 0.0), "ftL": (0.01, 0.26, 0.36), "kpL": (-0.5, 0.9, 0.2)}, "in"),
    (Q1, padd(WIDE, {"ftR": (0, 0.06, 0)}), "in"),
    (35, padd(WIDE, {"ftR": (0, 0.06, 0), "fpR": (6, 0, 0)}), "smooth"),
    (40, padd(WIDE, {"ftR": (-0.06, -0.38, 0.84), "kpR": (-0.3, -0.2, 0.3), "fpR": (-10, 0, 0)}), "out"),
    (Q2, WIDE, "in"),
    (77, WIDE), (80, padd(WIDE, {"ftL": (0.0, -0.1, 0.1)}), "smooth"), (83, padd(WIDE, {"ftL": (0, -0.16, 0), "kpL": (0.3, -0.8, 0)}), "in"),
    (84, {"ftR": (0.06, -0.18, 0.0), "kpR": (-0.3, -0.8, 0)}), (86, {"ftR": (0.03, -0.09, 0.1)}, "smooth"), (88, {}, "in"),
])


def quake(t):
    p = padd(lagged(QB, t, LAG), QF(t))
    for h in (Q1, Q2, Q3, Q4):
        if h <= t <= h + 8:
            k = math.exp(-(t - h) / 2.2)
            p = padd(p, {"chest": (2.0 * k * math.sin((t - h) * 3.3), 0, 0), "head": (0, 0, 2.5 * k * math.sin((t - h) * 2.7))})
    return post(p)


# ============================================================== SUMMON (48 f, peak 25.5)
SU_PEAK = 25.5
SUB = Track([
    (0, K()),
    (12, K({"hips@": (-0.03, 0, -0.15), "hips": (0, 6, 8), "spine": (0, 4, 0), "chest": (0, 10, -16), "neck": (0, 6, 0), "head": (0, 12, -6),
            "jaw": (0, 2, 0), "uarm_L": (-22, -38, 0), "farm_L": (0, -84, 0), "hand_L": (0, 10, 0), "uarm_R": (0, 6, 0), "hair": (0, -6, 0)}), "smooth"),
    (21, K({"hips@": (0.02, 0, 0.03), "hips": (0, -4, -2), "spine": (0, -6, 0), "chest": (0, -12, 12), "neck": (0, -8, 0), "head": (0, -28, 4),
            "jaw": (0, 30, 0), "uarm_L": (22, -128, 0), "farm_L": (0, -18, 0), "hand_L": (0, -10, 0), "uarm_R": (-12, -8, 0), "hair": (0, 12, 0)}), "out"),
    (SU_PEAK, K({"hips@": (0.02, 0, 0.05), "hips": (0, -5, -2), "spine": (0, -7, 0), "chest": (0, -15, 14), "neck": (0, -10, 0), "head": (0, -34, 4),
                 "jaw": (0, 34, 0), "uarm_L": (24, -136, 0), "farm_L": (0, -6, 0), "hand_L": (0, -14, 0), "uarm_R": (-14, -10, 0), "hair": (0, 16, 0)}), "smooth"),
    (32, K({"hips@": (0.01, 0, 0.03), "hips": (0, -4, -2), "spine": (0, -6, 0), "chest": (0, -12, 12), "neck": (0, -8, 0), "head": (0, -28, 2),
            "jaw": (0, 28, 0), "uarm_L": (23, -132, 0), "farm_L": (0, -10, 0), "hand_L": (0, -12, 0), "uarm_R": (-12, -8, 0), "hair": (0, 12, 0)}), "smooth"),
    (39, K({"hips@": (0, 0, -0.06), "hips": (0, 2, 0), "chest": (0, 2, 4), "head": (0, -6, 0), "jaw": (0, 8, 0), "uarm_L": (18, -62, 0), "farm_L": (0, -42, 0)}), "smooth"),
    (46, K(), "smooth"),
])
SUF = Track([(0, {}), (12, {"ftL": (-0.04, 0.02, 0)}), (17, {"ftL": (0.04, 0.04, 0.08)}, "smooth"), (21, {"ftL": (0.12, 0.05, 0), "fpL": (8, 0, 0), "fpR": (14, 0, 0)}, "in"),
             (SU_PEAK, {"ftL": (0.12, 0.05, 0), "fpL": (10, 0, 0), "fpR": (16, 0, 0)}), (32, {"ftL": (0.12, 0.05, 0), "fpR": (10, 0, 0)}, "smooth"),
             (40, {"ftL": (0.06, 0.03, 0.07)}, "smooth"), (44, {}, "in")])


def summon(t):
    p = padd(lagged(SUB, t, {"hair": 2, "head": 1, "jaw": 1, "farm_L": 1, "hand_L": 2}), SUF(t))
    if 22 <= t <= 33:                                              # the bellow trembles
        k = math.sin(math.pi * (t - 22) / 11)
        p = padd(p, {"head": (1.5 * k * math.sin(t * 4.1), 0, 0), "chest": (0, 0, 1.5 * k * math.sin(t * 3.3))})
    return post(p)


# ============================================================== RAMPAGE (106 f, launch 34.5, trip 70.5)
R_GO, R_TRIP = 34.5, 70.5
LOW = {"hips@": (-0.06, 0, -0.17), "hips": (0, 14, 0), "spine": (0, 12, 0), "chest": (0, 18, 0), "neck": (0, 12, 0), "head": (0, 8, 0), "jaw": (0, 10, 0),
       "uarm_L": (12, -30, 0), "farm_L": (0, -46, 0), "uarm_R": (-12, 34, 0), "farm_R": (0, 98, 0), "hair": (0, -8, 0)}
CLUB_LOW = (-0.82, -0.18, -0.4)
RB = Track([
    (0, K()),
    (9, K(LOW, aim=CLUB_LOW), "smooth"),
    (15, K(padd(LOW, {"chest": (0, 3, 0), "head": (0, 4, 0)}), aim=CLUB_LOW), "smooth"),
    (18, K(padd(LOW, {"hips@": (-0.02, 0, -0.02), "chest": (0, -2, 0), "head": (0, -4, 0), "jaw": (0, 8, 0)}), aim=CLUB_LOW), "out"),
    (23, K(padd(LOW, {"chest": (0, 3, 0), "head": (0, 4, 0)}), aim=CLUB_LOW), "smooth"),
    (26.5, K(padd(LOW, {"hips@": (-0.02, 0, -0.02), "chest": (0, -2, 0), "head": (0, -4, 0), "jaw": (0, 8, 0)}), aim=CLUB_LOW), "out"),
    (31, K(padd(LOW, {"hips@": (-0.08, 0, -0.08), "hips": (0, 6, 0), "chest": (0, 6, 0), "head": (0, -2, 0), "uarm_L": (0, 14, 0)}), aim=CLUB_LOW), "smooth"),
    (R_GO, K(padd(LOW, {"hips@": (-0.1, 0, -0.1), "hips": (0, 8, 0), "chest": (0, 8, 0), "head": (0, -4, 0), "uarm_L": (0, 18, 0)}), aim=CLUB_LOW), "in"),
])
# the charge: pose-to-pose run cycle (per 18 f): contact / down / pass / up, mirrored each half
RUN_PER = 18.0
RUN_HALF = Track([
    (0.0, {"hips@": (0.1, 0, -0.16), "hips": (0, 22, 0), "chest": (0, 22, 0), "head": (0, -8, 0)}),
    (2.0, {"hips@": (0.1, 0, -0.22), "hips": (0, 24, 0), "chest": (0, 24, 0), "head": (0, -5, 0)}, "out"),
    (4.5, {"hips@": (0.1, 0, -0.12), "hips": (0, 22, 0), "chest": (0, 22, 0), "head": (0, -8, 0)}, "smooth"),
    (7.0, {"hips@": (0.1, 0, -0.07), "hips": (0, 20, 0), "chest": (0, 21, 0), "head": (0, -10, 0)}, "smooth"),
    (9.0, {"hips@": (0.1, 0, -0.16), "hips": (0, 22, 0), "chest": (0, 22, 0), "head": (0, -8, 0)}, "in"),
])
RUN_CONST = {"spine": (0, 12, 0), "neck": (0, 12, 0), "jaw": (0, 16, 0), "hair": (0, -20, 0), "farm_L": (0, -84, 0), "farm_R": (0, 70, 0)}


def run_pose(t):
    """charge cycle at t (frames since the launch). Left leg forward at u=0."""
    u = (t % RUN_PER) / RUN_PER
    hp = RUN_HALF((u % 0.5) * RUN_PER)
    sgn = 1 if u < 0.5 else -1
    a = TAU * u
    al = TAU * (u - 1.5 / RUN_PER)                                  # arms lag the legs 1.5 f
    p = padd(I0P, RUN_CONST, hp, {
        "hips": (0, 0, -9 * math.cos(a)), "chest": (0, 0, 12 * math.cos(a)), "head": (0, 0, -5 * math.cos(a)),
        "uarm_L": (14, 42 * math.cos(al), 0), "uarm_R": (-16, 28 - 18 * math.cos(al), 0),
        "farm_L": (0, -10 * math.cos(al - 0.6), 0)})
    p["aim"] = (-0.84, -0.2, -0.3 - 0.12 * math.cos(al - 0.5))
    gL = gait(t, RUN_PER, 0.0 + 0.21, 1.0, 0.24, 0.42)
    gR = gait(t, RUN_PER, 0.5 + 0.21, 1.0, 0.24, 0.42)
    p["ftL"] = (0.06 + gL[0], 0, gL[1])
    p["ftR"] = (0.24 + gR[0], 0.0, gR[1])
    p["fpL"] = (18 * max(0.0, -gL[0]) / 0.5 if gL[1] < 1e-4 else 6, 0, 0)
    p["fpR"] = (18 * max(0.0, -gR[0]) / 0.5 if gR[1] < 1e-4 else 6, 0, 0)
    _ = sgn
    return p


# trip + sprawl + rise (body keys; hands and feet live in these too, absolute)
HL_G, HR_G = (1.02, 0.4, 0.2), (1.02, -0.44, 0.14)
SPRAWL = {"hips@": (0.32, 0, -0.55), "hips": (0, 46, 0), "spine": (0, 14, 0), "chest": (0, 10, 0), "neck": (0, 14, 0), "head": (0, 14, 0), "jaw": (0, 18, 0),
          "hair": (0, 16, 0)}
SPRAWL_ARMS = dict(ihL=HL_G, wHL=1.0, hrL=(0, 30, 0), grip=HR_G, aim=(0.5, -0.86, 0.02), kn=(0, 0, -1), wG=1.0,
                   epR=(-1, -0.6, 0), ftL=(-0.18, 0.02, 0.0), fpL=(52, 0, 0), ftR=(-0.2, -0.02, 0.0), fpR=(52, 0, 0), kpL=(1, 0.2, -1.2), kpR=(1, -0.2, -1.2))
RT = Track([
    (R_TRIP, None),                                                 # filled below with the run pose at R_TRIP
    (73.5, K({"hips@": (0.34, 0, -0.26), "hips": (0, 36, 0), "spine": (0, 12, 0), "chest": (0, 18, 0), "neck": (0, -10, 0), "head": (0, -14, 0),
              "jaw": (0, 26, 0), "uarm_L": (20, -100, 0), "farm_L": (0, -20, 0), "hair": (0, 20, 0)},
             grip=(0.95, -0.46, 0.9), aim=(0.75, -0.6, 0.2), kn=(0, 0, -1), wG=1.0, epR=(-0.6, -1, -0.3),
             ftL=(0.34, 0.02, 0.06), ftR=(-0.42, 0.0, 0.2), fpR=(30, 0, 0), kpL=(1, 0, 0), kpR=(1, 0, -0.5)), "lin"),
    (76, K(padd(SPRAWL, {"hips@": (0.02, 0, 0.08), "hips": (0, -4, 0), "head": (0, -16, 0), "neck": (0, -8, 0)}), **SPRAWL_ARMS), "in"),
    (79, K(padd(SPRAWL, {"hips@": (0.0, 0, -0.03), "chest": (0, 4, 0)}), **SPRAWL_ARMS), "out"),
    (84, K(padd(SPRAWL, {"head": (0, 6, 10), "neck": (0, 4, 0), "jaw": (0, 6, 0)}), **SPRAWL_ARMS), "smooth"),
    (89, K(padd(SPRAWL, {"head": (0, 4, -10), "jaw": (0, -4, 0)}), **SPRAWL_ARMS), "smooth"),
    (93, K({"hips@": (0.2, 0, -0.44), "hips": (0, 34, 0), "spine": (0, 14, 0), "chest": (0, 16, 0), "neck": (0, -6, 0), "head": (0, -6, 0), "jaw": (0, 16, 0)},
           **dict(SPRAWL_ARMS, ftL=(0.3, 0.02, 0.0), fpL=(0, 0, 0), kpL=(1, 0.2, 0.0))), "smooth"),
    (98, K({"hips@": (0.06, 0, -0.24), "hips": (0, 16, 0), "spine": (0, 8, 0), "chest": (0, 8, 0), "head": (0, -10, 0), "jaw": (0, 10, 0)},
           ihL=(0.7, 0.42, 0.8), wHL=0.0, hrL=(0, 30, 0), grip=(0.5, -0.4, 1.2), aim=(0.15, -0.3, 0.94), kn=(1, 0, 0), wG=0.7,
           ftL=(0.18, 0.01, 0.0), ftR=(-0.06, -0.01, 0.12), fpR=(10, 0, 0)), "smooth"),
    (101, K({"hips@": (0.02, 0, -0.1), "hips": (0, 6, 0), "chest": (0, 2, 0), "head": (0, -4, 0)}, grip=(0.3, -0.42, 1.55), aim=(-0.4, -0.15, 0.9), wG=0.3,
            ftL=(0.06, 0, 0), ftR=(0.0, 0, 0.0)), "smooth"),
    (104, K(), "smooth"),
])


def rampage(t):
    if t <= R_GO:
        p = lagged(RB, t, LAG)
        fe = Track([(0, {}), (9, {"ftL": (0.06, 0.0, 0.0)}),
                    (12, {"ftL": (0.06, 0, 0), "ftR": (0.24, 0.0, 0.22)}, "smooth"), (14, {"ftL": (0.06, 0, 0), "ftR": (0.16, 0.0, 0.0)}, "in"),
                    (18, {"ftL": (0.06, 0, 0), "ftR": (-0.32, 0.0, 0.0), "fpR": (18, 0, 0)}, "out"), (20, {"ftL": (0.06, 0, 0), "ftR": (-0.22, 0.0, 0.2)}, "smooth"),
                    (22, {"ftL": (0.06, 0, 0), "ftR": (0.22, 0.0, 0.2)}, "smooth"), (23.5, {"ftL": (0.06, 0, 0), "ftR": (0.16, 0.0, 0.0)}, "in"),
                    (26.5, {"ftL": (0.06, 0, 0), "ftR": (-0.34, 0.0, 0.0), "fpR": (18, 0, 0)}, "out"),
                    (29, {"ftL": (0.06, 0, 0), "ftR": (-0.2, 0.0, 0.1)}, "smooth"),
                    (31.5, {"ftL": (0.12, 0, 0), "ftR": (-0.36, 0.0, 0.0), "fpR": (24, 0, 0)}, "in"),
                    (R_GO, {"ftL": (0.12, 0, 0), "ftR": (-0.38, 0.0, 0.0), "fpR": (30, 0, 0)})])
        return post(padd(p, fe(t)))
    if t <= R_TRIP:
        tr = t - R_GO
        pr = run_pose(tr + 0.25 * RUN_PER)                            # starts at the right-leg push-off of the stance
        u = smooth(tr / 4.0)
        if u < 1.0:
            pg = padd(lagged(RB, R_GO, LAG), {"ftL": (0.12, 0, 0), "ftR": (-0.38, 0.0, 0.0), "fpR": (30, 0, 0)})
            pr = pblend(pg, pr, u)
            pr["aim"] = CLUB_LOW if u < 0.5 else pr["aim"]
        return post(pr)
    p = RT(t)
    if t < 73.5:                                                  # blend the run into the stumble
        pr = run_pose(R_TRIP - R_GO + 0.25 * RUN_PER)
        u = (t - R_TRIP) / 3.0
        p = pblend(pr, RT.keys[1][1], EASE["out"](u))
    if 80 <= t <= 92:                                             # heaving, dazed
        b = math.sin(TAU * (t - 80) / 6.0)
        p = padd(p, {"chest": (0, 2.5 * b, 0), "hips@": (0, 0, 0.012 * b)})
    return post(p)


RT.keys[0] = (R_TRIP, run_pose(R_TRIP - R_GO + 0.25 * RUN_PER), "smooth")

# ============================================================== ROAR (54 f)
SPREAD = {"hips@": (0.0, 0, -0.06), "hips": (0, -6, 0), "spine": (0, -7, 0), "chest": (0, -16, 0), "neck": (0, -14, 0), "head": (0, -32, 0), "jaw": (0, 36, 0),
          "uarm_L": (74, 8, 0), "farm_L": (80, -14, 0), "hand_L": (0, -10, 0), "hair": (0, 16, 0)}
ROB = Track([
    (0, K()),
    (9, K({"hips@": (-0.04, 0, -0.2), "hips": (0, 8, 0), "spine": (0, 6, 0), "chest": (0, 16, 0), "neck": (0, 6, 0), "head": (0, 14, 0), "jaw": (0, 4, 0),
           "uarm_L": (-6, -16, 0), "farm_L": (0, -96, 0), "hair": (0, -10, 0)},
          grip=(0.36, -0.32, 1.25), aim=(-0.5, -0.25, 0.83), wG=1.0), "smooth"),
    (16, K(SPREAD, grip=(0.0, -0.98, 1.78), aim=(-0.1, -0.45, 0.89), kn=(1, 0, 0), epR=(0, -0.5, -1), wG=1.0), "outq"),
    (27, K(padd(SPREAD, {"chest": (0, -2, 0), "head": (0, -2, 0)}), grip=(0.0, -0.98, 1.8), aim=(-0.1, -0.45, 0.89), epR=(0, -0.5, -1), wG=1.0), "smooth"),
    (31, K({"hips@": (0.02, 0, -0.1), "hips": (0, 4, 0), "chest": (0, 2, 0), "neck": (0, -4, 0), "head": (0, -14, 0), "jaw": (0, 30, 0)},
           ihL=(0.62, 0.36, 1.7), wHL=1.0, hrL=(0, -10, 0), grip=(0.12, -0.78, 1.8), aim=(-0.15, -0.5, 0.85), epR=(0, -0.5, -1), wG=1.0), "smooth"),
    (33, K({"hips@": (0.02, 0, -0.12), "hips": (0, 6, 0), "chest": (0, 6, 0), "neck": (0, -6, 0), "head": (0, -12, 0), "jaw": (0, 30, 0)},
           ihL=(0.4, 0.12, 1.66), wHL=1.0, hrL=(0, -10, 0), grip=(0.12, -0.78, 1.8), aim=(-0.15, -0.5, 0.85), epR=(0, -0.5, -1), wG=1.0), "in"),
    (36, K({"hips@": (0.02, 0, -0.1), "hips": (0, 4, 0), "chest": (0, 2, 0), "neck": (0, -4, 0), "head": (0, -14, 0), "jaw": (0, 28, 0)},
           ihL=(0.64, 0.36, 1.72), wHL=1.0, hrL=(0, -10, 0), grip=(0.12, -0.78, 1.8), aim=(-0.15, -0.5, 0.85), epR=(0, -0.5, -1), wG=1.0), "out"),
    (38, K({"hips@": (0.02, 0, -0.12), "hips": (0, 6, 0), "chest": (0, 6, 0), "neck": (0, -6, 0), "head": (0, -12, 0), "jaw": (0, 26, 0)},
           ihL=(0.4, 0.12, 1.66), wHL=1.0, hrL=(0, -10, 0), grip=(0.12, -0.78, 1.8), aim=(-0.15, -0.5, 0.85), epR=(0, -0.5, -1), wG=1.0), "in"),
    (44, K({"hips@": (0.0, 0, -0.08), "hips": (0, 4, 0), "chest": (0, 4, 0), "head": (0, -8, 0), "jaw": (0, 10, 0), "uarm_L": (14, -20, 0), "farm_L": (0, -40, 0)},
           ihL=(0.5, 0.3, 1.4), wHL=0.0, grip=(0.3, -0.5, 1.6), aim=(-0.45, -0.2, 0.87), wG=0.5), "smooth"),
    (52, K(), "smooth"),
])
ROF = Track([(0, {}), (3, {"ftL": (0.0, 0.04, 0.1)}, "smooth"), (6, {"ftL": (0.0, 0.1, 0.0)}, "in"), (7, {"ftL": (0.0, 0.1, 0.0)}),
             (9, {"ftL": (0.0, 0.1, 0.0), "ftR": (0.0, -0.06, 0.0)}, "smooth"), (44, {"ftL": (0.0, 0.1, 0.0), "ftR": (0.0, -0.06, 0.0)}),
             (47, {"ftL": (0.0, 0.05, 0.08), "ftR": (0.0, -0.06, 0.0)}, "smooth"), (50, {"ftR": (0.0, -0.06, 0.0)}, "in"), (52, {}, "smooth")])


def roar(t):
    p = padd(lagged(ROB, t, {"hair": 2, "head": 1, "jaw": 1, "hand_L": 1}), ROF(t))
    if 16 <= t <= 30:
        k = math.sin(math.pi * (t - 16) / 14)
        p = padd(p, {"head": (2.2 * k * math.sin(t * 4.3), 0, 1.6 * k * math.sin(t * 3.1)), "chest": (1.2 * k * math.sin(t * 3.7), 0, 0), "jaw": (0, 3 * k * math.sin(t * 5.0), 0)})
    return post(p)


# ============================================================== HIT (12 f)
HB = Track([
    (0, K()),
    (3, K({"hips@": (-0.09, 0, -0.03), "hips": (0, -7, 0), "spine": (0, -8, 0), "chest": (0, -15, -6), "neck": (0, -10, 0), "head": (6, -24, 10), "jaw": (0, 18, 0),
           "uarm_L": (34, 24, 0), "farm_L": (0, -14, 0), "hand_L": (0, -12, 0), "uarm_R": (-18, -16, 0), "hair": (0, 14, 0)},
          aim=(-0.82, -0.22, 0.52)), "outq"),
    (5, K({"hips@": (-0.08, 0, -0.05), "hips": (0, -5, 0), "spine": (0, -6, 0), "chest": (0, -12, -5), "neck": (0, -8, 0), "head": (5, -18, 8), "jaw": (0, 14, 0),
           "uarm_L": (28, 18, 0), "farm_L": (0, -20, 0), "uarm_R": (-14, -12, 0), "hair": (0, 10, 0)},
          aim=(-0.78, -0.2, 0.6)), "smooth"),
    (11, K(), "smooth"),
])


def hit(t):
    return post(lagged(HB, t, {"hair": 1, "head": 1}))


# ============================================================== SPAWN (24 f)
SPB = Track([
    (0, K({"root@": (0, 0, -0.75), "hips@": (0.06, 0, -0.42), "hips": (0, 30, 0), "spine": (0, 14, 0), "chest": (0, 14, 0), "neck": (0, -12, 0), "head": (0, -18, 0),
           "jaw": (0, 16, 0), "hair": (0, 10, 0)},
          ihL=(0.62, 0.48, 0.22), wHL=1.0, hrL=(0, 30, 0), grip=(0.62, -0.5, 0.14), aim=(0.4, -0.9, 0.06), kn=(0, 0, -1), wG=1.0, epR=(-1, -0.6, 0))),
    (8, K({"root@": (0, 0, -0.42), "hips@": (0.05, 0, -0.34), "hips": (0, 26, 0), "spine": (0, 12, 0), "chest": (0, 12, 0), "neck": (0, -12, 0), "head": (0, -16, 0),
           "jaw": (0, 18, 0), "hair": (0, 12, 0)},
          ihL=(0.6, 0.48, 0.22), wHL=1.0, hrL=(0, 30, 0), grip=(0.6, -0.5, 0.14), aim=(0.4, -0.9, 0.06), kn=(0, 0, -1), wG=1.0, epR=(-1, -0.6, 0)), "smooth"),
    (14, K({"root@": (0, 0, -0.1), "hips@": (0.04, 0, -0.28), "hips": (0, 18, 0), "spine": (0, 8, 0), "chest": (0, 8, 0), "neck": (0, -6, 0), "head": (0, -14, 0),
            "jaw": (0, 12, 0), "hair": (0, 0, 0)},
           ihL=(0.55, 0.46, 0.5), wHL=0.35, hrL=(0, 20, 0), grip=(0.55, -0.48, 0.7), aim=(0.3, -0.5, 0.8), kn=(1, 0, 0), wG=1.0, epR=(-0.3, -1, -0.3)), "smooth"),
    (19, K({"root@": (0, 0, 0.0), "hips@": (0.0, 0, -0.14), "hips": (0, 9, 0), "chest": (0, 4, 0), "head": (0, -6, 0), "jaw": (0, 8, 0), "hair": (0, -8, 0)},
           grip=(0.3, -0.42, 1.5), aim=(-0.4, -0.15, 0.9), wG=0.4), "smooth"),
    (22, K(), "smooth"),
])
SPF = Track([(0, {"ftL": (0.0, 0, -0.75), "ftR": (0.0, 0, -0.75), "fpL": (20, 0, 0), "fpR": (20, 0, 0)}),
             (8, {"ftL": (0.0, 0, -0.42), "ftR": (0.0, 0, -0.42), "fpL": (16, 0, 0), "fpR": (16, 0, 0)}, "smooth"),
             (11, {"ftL": (0.1, 0, -0.08), "ftR": (0.0, 0, -0.3), "fpR": (14, 0, 0)}, "smooth"), (14, {"ftL": (0.08, 0, 0.0), "ftR": (-0.04, 0, -0.06), "fpR": (16, 0, 0)}, "in"),
             (17, {"ftL": (0.04, 0, 0.0), "ftR": (0.0, 0, 0.08)}, "smooth"), (19.5, {}, "in")])


def spawn(t):
    return post(padd(lagged(SPB, t, {"hair": 2, "head": 1}), SPF(t)))


# ============================================================== stations + review shots
EX = {"Slam": V((0.4, -14.8, 0)), "Quake": V((8.6, -14.8, 0)), "Summon": V((16.8, -14.8, 0)),
      "Rampage": V((0.4, -22.2, 0)), "Roar": V((8.6, -22.2, 0)), "Hit": V((16.8, -22.2, 0)), "Spawn": V((0.4, -29.6, 0))}
make_clip("Slam", 57, slam, EX["Slam"], "SLAM  two-handed overhead smash", (0.9, 0, 1.2), 5.6,
          [0, 7, 13, 18, 22, 24, 27, 29, 30, 33, 44, 57],
          {"impact_s": S_HIT / FPS, "impact_frame": S_HIT, "notes": "dip 0-7, rise onto the toes with the kanabo hanging behind the head 7-24 (apex hold 18-24), "
           "step + two-handed smash 24-30, club head hits the ground at 30 ~2.0 m in front (rig space +X before the export turn), wedged 30-40, slow heave back 40-55, idle 55-57"})
make_clip("Quake", 90, quake, EX["Quake"], "QUAKE  four stomps / pounds", (0.5, 0, 1.15), 5.2,
          [0, 14, 22, 30, 37, 40, 44, 53, 57, 66, 71, 90],
          {"impact_s": [Q1 / FPS, Q2 / FPS, Q3 / FPS, Q4 / FPS], "impact_frame": [Q1, Q2, Q3, Q4],
           "notes": "sumo shiko: 1.0 left-foot stomp, 1.45 right-foot stomp, 1.9 left-fist pound (front-left), 2.35 two-handed kanabo pound (front-right); "
                    "recovers to idle by frame 88. 1.45 s and 2.35 s fall between frames (43/44, 70/71): the contact is timed in the continuous pose, "
                    "frame 44 / 71 is the first sampled frame at full contact."})
make_clip("Summon", 48, summon, EX["Summon"], "SUMMON  arm to the sky, bellow", (0.3, 0, 1.75), 5.0,
          [0, 6, 12, 16, 19, 22, 25, 28, 32, 36, 41, 48],
          {"impact_s": SU_PEAK / FPS, "impact_frame": SU_PEAK, "notes": "gathers low (left fist drawn across to the right hip) 0-12, throws the left arm at the sky + "
           "head back bellowing 12-21, peak 25.5 (between frames 25 and 26), holds the bellow to 32, settles 32-46. Club stays on the right shoulder."})
make_clip("Rampage", 106, rampage, EX["Rampage"], "RAMPAGE  paw, charge, trip, sprawl", (0.6, 0, 1.0), 5.2,
          [0, 13, 18, 26, 34, 37, 41, 45, 70, 73, 77, 86],
          {"impact_s": R_GO / FPS, "impact_frame": R_GO, "trip_s": R_TRIP / FPS, "trip_frame": R_TRIP,
           "notes": "0-34.5 head + shoulders lowered, club dropped low behind, right foot paws back twice (scrapes at 18, 26.5) and plants back; launch at 34.5 "
                    "(between frames 34/35); 34.5-70.5 head-down charge run in place (18-frame cycle, no root travel); trip at 70.5, hands slam down ~76, on "
                    "hands and knees, head hanging, heaving 76-92 (punish window), hauls up 92-104, idle 104-106. Length 3.533 s (106 f)."})
make_clip("Roar", 54, roar, EX["Roar"], "ROAR  phase-transition bellow", (0.3, 0, 1.4), 4.8,
          [0, 5, 9, 13, 16, 22, 28, 31, 33, 38, 44, 54],
          {"notes": "brace low + step wide 0-9, explodes into spread arms (club out to the right) + head thrown back, jaw wide 9-16, trembling bellow 16-28, "
                    "left fist beats the chest at 33 and 38, settles 38-52."})
make_clip("Hit", 12, hit, EX["Hit"], "HIT  recoil", (0.3, 0, 1.4), 4.0,
          [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12],
          {"notes": "snaps back in 3 frames (head + torso back, left arm flung, club arm jolts), held to 5, eases back to idle t=0 by 11."})
make_clip("Spawn", 24, spawn, EX["Spawn"], "SPAWN  climbs out of the ground", (0.4, 0, 0.9), 4.6,
          [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24],
          {"notes": "starts sunk 0.75 m into the floor (root bone z -0.75; the legs are under the floor) with both fists on the rim, pushes up 0-8, steps out 8-17, "
                    "club back onto the shoulder, rises into idle t=0 at 22 (held to 24). Hide the floor clipping with the spawn VFX."})

# ---- sanity: every clip's first and last frame == idle t=0 (bone channels)
_ref = I0


def _maxdiff(a, b):
    m = 0.0
    for k in set(a) | set(b):
        if k.startswith("!") or k.rstrip("@%") not in RIG[0].heads:
            continue
        va = _vec(a.get(k, (0, 0, 0)))
        vb = _vec(b.get(k, (0, 0, 0)))
        if k.endswith("@") or k.endswith("%"):
            m = max(m, max(abs(x - y) for x, y in zip(va, vb)) * 100)
        else:
            qa = Euler([math.radians(x) for x in va]).to_quaternion()
            qb = Euler([math.radians(x) for x in vb]).to_quaternion()
            ang = qa.rotation_difference(qb).angle
            m = max(m, math.degrees(min(ang, TAU - ang)))
    return m


for _nm, (_fn, _n) in {"slam": (slam, 57), "quake": (quake, 90), "summon": (summon, 48), "rampage": (rampage, 106), "roar": (roar, 54), "hit": (hit, 12),
                       "spawn": (spawn, 24)}.items():
    print("EXTRA", _nm, "start diff %.5f  end diff %.5f  (deg / cm)" % (_maxdiff(_fn(0), _ref), _maxdiff(_fn(_n), _ref)))
_meta = {"fps": FPS, "rig": "oni (shipped oni.glb skeleton)", "clips": EXTRA_META}
with open(os.path.join(HERE, "clips.json"), "w", encoding="utf-8") as _fh:
    _json.dump({k: v for k, v in EXTRA_META.items()}, _fh, indent=1)
