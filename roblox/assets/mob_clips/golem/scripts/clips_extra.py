"""Extra GOLEM clips for Pantheon Trials (the Golem Warden boss = this body at x2.2, and the regular golem mob).
exec-ed by build.py just before finish(): it sees build.py's globals (golem(), idle(), STANCE, FEET, RIG, Track ...).

Rules: only the shipped bones are keyed (rotation + location; no bone scale), no props / meshes / VFX.
Every clip starts on idle frame 0 (spawn excepted: it starts folded) and ENDS exactly on idle frame 0.
30 fps; keys 0..N (length N / 30 s).

  golem_slam       57 f  0-3 settle | 3-16 crouch, arms swing back | 16-21 explode up | 21-24 HOP (apex 24, arms flung
                         up + wide) | 24-30 drop | 30 IMPACT: both fists + both feet hit the ground | 30-32 whole-body
                         squash | 32-41 held down (grunt) | 41-51 heaves back up | 51-57 settle into idle 0
  golem_shockwave  90 f  0-26 big right wind-up (left arm counter-swings back) | pounds land 30 (R), 43.5 (L), 57 (R),
                         70.5 (L): 2-frame strike, fist on the ground on the frame before the half-frame event time,
                         sinks in through it | each pound: hips drop, chest pitches + rolls + twists into the fist |
                         the other arm rises on the pound (next wind-up) | 72-90 recover
  golem_summon     48 f  3-13 drops onto the right knee (right foot steps back) | 13-17 right hand rears up | 17-20 plunges
                         into the floor | 20-25 grinds, buried | 25.5 IMPACT: rips it up + back out of the ground (the
                         wraiths rise) | 25-31 drag up to a raised claw | 31-34 hold | 34-45 rises (foot steps in) | 48 idle
  golem_roar       54 f  3-10 brace (hunch, fists in) | 13 + 17 chest beats R, L | 19-25 arms flung wide + up, head thrown
                         back, jaw wide | 25-40 the roar held (tremble) | 40-54 settles to idle 0
  golem_hit        12 f  0-3 snap back (torso, head, arms flung, 1 frame arm lag) | 3-12 soft settle to idle 0
  golem_spawn      24 f  0 folded low (knuckles on the ground, head tucked) | 3-8 push off | 8-18 unfolds, hips lead,
                         head + arms lag | 18 overshoot | 24 idle 0
"""

X_N = {"slam": 57, "shockwave": 90, "summon": 48, "roar": 54, "hit": 12, "spawn": 24}
X_IMPACT = {"slam": [30], "shockwave": [30, 43.5, 57, 70.5], "summon": [25.5]}

RIG[0] = RI
I0P = idle(0)                                   # the idle frame-0 pose every clip starts / ends on
_M0 = RI.fk(I0P)
H0 = {s: _M0[f"hand_{s}"].translation.copy() for s in ("L", "R")}
POLE_K = {"L": V((-0.6, 0.6, -0.2)), "R": V((-0.6, -0.6, -0.2))}      # the kit's elbow hint (back + out)
POLE0 = {}
for _s in ("L", "R"):                           # idle 0's own elbow bend direction (so IK reproduces the idle arm)
    S_, E_, H_ = _M0[f"uarm_{_s}"].translation, _M0[f"farm_{_s}"].translation, _M0[f"hand_{_s}"].translation
    a_ = (H_ - S_).normalized()
    b_ = (E_ - S_) - a_ * (E_ - S_).dot(a_)
    POLE0[_s] = b_.normalized() if b_.length > 1e-4 else POLE_K[_s]
print("EXTRA idle0 hands", [tuple(round(x, 3) for x in H0[s]) for s in "LR"], "poles", [tuple(round(x, 2) for x in POLE0[s]) for s in "LR"])
GLOW0 = float(I0P.get("!glowA", 0.15))


def K(body=None, HL=None, HR=None, FL=None, FR=None, PL=None, PR=None, RFL=0.0, RFR=0.0, glow=0.3):
    """A key pose: body bone offsets on top of STANCE + hand / ankle IK targets (armature space), elbow poles,
    foot pitch (deg about Y), glow."""
    d = dict(body or {})
    d["HL"] = tuple(HL if HL is not None else H0["L"])
    d["HR"] = tuple(HR if HR is not None else H0["R"])
    d["FL"] = tuple(FL if FL is not None else FEET["L"])
    d["FR"] = tuple(FR if FR is not None else FEET["R"])
    d["PL"] = tuple(PL if PL is not None else POLE_K["L"])
    d["PR"] = tuple(PR if PR is not None else POLE_K["R"])
    d["RF"] = (RFL, RFR, 0.0)
    d["!glow"] = glow
    return d


def REST(glow=None):
    return K(PL=POLE0["L"], PR=POLE0["R"], glow=GLOW0 if glow is None else glow)


def hands(x, y, z, dz=0.0):
    """mirrored hand targets (y = the left hand's lateral offset)."""
    return {"HL": (x, y, z), "HR": (x, -y, z + dz)}


_ELBOW = {}
_T = [0.0]
ARM_MIN = 0.46            # m, shoulder -> hand (the arm is 1.23 m fully stretched)


def solve(raw):
    p = dict(raw)
    HL, HR = V(p.pop("HL")), V(p.pop("HR"))
    FL, FR = V(p.pop("FL")), V(p.pop("FR"))
    PL, PR = V(p.pop("PL")), V(p.pop("PR"))
    rf = p.pop("RF")
    g = p.pop("!glow", GLOW0)
    p = padd(STANCE, p)
    R_ = RIG[0]
    for s, h, pl in (("L", HL, PL), ("R", HR, PR)):
        S0 = R_.fk(p)[f"uarm_{s}"].translation
        dv = h - S0
        if dv.length < ARM_MIN:                 # a folded-flat arm flips its elbow plane frame to frame
            h = S0 + dv.normalized() * ARM_MIN
        Tn = (h - S0).normalized()
        pd = pl.normalized() - Tn * pl.normalized().dot(Tn)
        if pd.length < 0.45:                    # pole ~ along the reach: lean it toward "elbow down + out"
            w = (0.45 - pd.length) / 0.45
            pl = pl.normalized().lerp(V((0, 0.5 if s == "L" else -0.5, -1)).normalized(), w)
            pd = pl - Tn * pl.dot(Tn)
        pd = pd.normalized() if pd.length > 1e-4 else Tn.orthogonal().normalized()
        # elbow-plane continuity (frames are solved in order, 0..n): carry last frame's bend direction over onto
        # this frame's reach (parallel transport) and only ease it toward the authored pole -- the bend plane can't
        # flip between two keys (the 150-180 deg upper-arm twist pops a fixed pole gives when the reach sweeps past it)
        key = (R_.name, s)
        prev = _ELBOW.get(key)
        if prev is not None and _T[0] > 0:
            pt = prev - Tn * prev.dot(Tn)
            if pt.length > 1e-3:
                pt.normalize()
                ang = math.acos(clamp(pt.dot(pd), -1.0, 1.0))  # ease toward the authored bend, max 14 deg a frame
                step = min(ang * 0.35, math.radians(14))
                sgn = 1.0 if pt.cross(pd).dot(Tn) >= 0 else -1.0
                pd = (Matrix.Rotation(sgn * step, 3, Tn) @ pt).normalized()
        _ELBOW[key] = pd.copy()
        R_.ik2(p, f"uarm_{s}", f"farm_{s}", f"hand_{s}", h, pd)
        if os.environ.get("GOL_DEBUG"):
            M_ = R_.fk(p)
            S0 = M_[f"uarm_{s}"].translation
            Tn = (h - S0).normalized()
            pd = pl - Tn * pl.dot(Tn)
            print("DBG", s, tuple(round(x, 2) for x in h), "reach %.2f" % ((h - S0).length / 1.234), "pd %.2f" % pd.length, "rot", tuple(round(x) for x in p[f"uarm_{s}"]))
    for s, f, r in (("L", FL, rf[0]), ("R", FR, rf[1])):     # a kneeling leg (toes tucked) bends its knee DOWN
        R_.ik2(p, f"thigh_{s}", f"shin_{s}", f"foot_{s}", f, V((1, 0, -1.5 * clamp(r / 60.0))), end_rot=Matrix.Rotation(math.radians(r), 3, "Y"))
    p["!glowA"] = p["!glowB"] = g
    return p


def finalize(raw_fn, n, bin_=3, bout=3, start=True):
    """pose fn: solve the raw key pose, blend in from idle 0 over bin_ frames, land EXACTLY on idle 0 at n."""
    def g(t):
        _T[0] = t
        p = solve(raw_fn(t))
        if start and t < bin_:
            p = pblend(I0P, p, smooth(t / bin_))
        if t > n - bout:
            p = pblend(p, I0P, smooth((t - (n - bout)) / bout))
        if t >= n:
            p = dict(I0P)
        return p
    return g


def tremble(t, t0, t1, amp, f=2.7):
    """small secondary shake inside [t0, t1] (enveloped)."""
    if t <= t0 or t >= t1:
        return 0.0
    env = math.sin(math.pi * (t - t0) / (t1 - t0))
    return amp * env * math.sin(t * f)


# ------------------------------------------------------------------ SLAM (impact 30)
B_IMPACT = {"hips@": (0.1, 0, -0.4), "hips": (0, 16, 0), "spine": (0, 16, 0), "chest": (0, 28, 0), "neck": (0, -14, 0), "head": (0, -14, 0),
            "jaw": (0, 16, 0), "clav_L": (-6, 0, 0), "clav_R": (6, 0, 0)}
SLAM_TR = Track([
    (0, REST()),
    (3, K({"hips@": (0, 0, -0.03), "chest": (0, 3, 0)}, PL=POLE0["L"], PR=POLE0["R"], glow=0.2)),
    (12, K({"hips@": (-0.06, 0, -0.27), "hips": (0, 10, 0), "spine": (0, 10, 0), "chest": (0, 18, 0), "neck": (0, -8, 0), "head": (0, -12, 0),
            "clav_L": (-5, 0, 0), "clav_R": (5, 0, 0), "jaw": (0, 4, 0)}, **hands(-0.32, 0.9, 1.05), PL=(0, 0.6, -1), PR=(0, -0.6, -1), glow=0.4), "smooth"),
    (16, K({"hips@": (-0.08, 0, -0.36), "hips": (0, 12, 0), "spine": (0, 12, 0), "chest": (0, 22, 0), "neck": (0, -10, 0), "head": (0, -14, 0),
            "clav_L": (-7, 0, 0), "clav_R": (7, 0, 0), "jaw": (0, 6, 0)}, **hands(-0.42, 0.92, 1.2), PL=(0, 0.6, -1), PR=(0, -0.6, -1), glow=0.5), "smooth"),
    (19, K({"hips@": (-0.02, 0, -0.1), "hips": (0, 2, 0), "spine": (0, 2, 0), "chest": (0, 4, 0), "neck": (0, -6, 0), "head": (0, -10, 0),
            "jaw": (0, 8, 0)}, **hands(0.05, 1.05, 1.4), PL=(-0.3, 0.6, -0.8), PR=(-0.3, -0.6, -0.8), glow=0.6), "out"),
    (21, K({"hips@": (0.04, 0, 0.1), "hips": (0, -4, 0), "spine": (0, -4, 0), "chest": (0, -8, 0), "neck": (0, -4, 0), "head": (0, -8, 0),
            "jaw": (0, 10, 0), "clav_L": (6, 0, 0), "clav_R": (-6, 0, 0)}, **hands(0.45, 1.05, 2.15),
          FL=FEET["L"] + V((0, 0, 0.07)), FR=FEET["R"] + V((0, 0, 0.07)), RFL=-6, RFR=-6, glow=0.7), "out"),
    (24, K({"hips@": (0.06, 0, 0.18), "hips": (0, -6, 0), "spine": (0, -6, 0), "chest": (0, -14, 0), "neck": (0, -6, 0), "head": (0, -6, 0),
            "jaw": (0, 14, 0), "clav_L": (10, 0, 0), "clav_R": (-10, 0, 0)}, **hands(0.1, 1.1, 2.95),
          FL=FEET["L"] + V((-0.04, 0.02, 0.24)), FR=FEET["R"] + V((-0.04, -0.02, 0.24)), RFL=-10, RFR=-10, glow=0.8), "out"),
    (27, K({"hips@": (0.08, 0, 0.0), "hips": (0, 8, 0), "spine": (0, 8, 0), "chest": (0, 16, 0), "neck": (0, -10, 0), "head": (0, -10, 0),
            "jaw": (0, 14, 0), "clav_L": (4, 0, 0), "clav_R": (-4, 0, 0)}, **hands(0.82, 1.1, 1.75),
          FL=FEET["L"] + V((0, 0, 0.07)), FR=FEET["R"] + V((0, 0, 0.07)), RFL=-4, RFR=-4, glow=0.9), "in"),
    (30, K(B_IMPACT, **hands(0.9, 0.94, 0.27), glow=1.0), "in"),
    (32, K({"hips@": (0.1, 0, -0.46), "hips": (0, 18, 0), "spine": (0, 20, 0), "chest": (0, 34, 0), "neck": (0, -12, 0), "head": (0, -6, 0),
            "jaw": (0, 8, 0), "clav_L": (-11, 0, 0), "clav_R": (11, 0, 0)}, **hands(0.92, 0.96, 0.23), glow=0.9), "out"),
    (36, K({"hips@": (0.09, 0, -0.43), "hips": (0, 16, 0), "spine": (0, 17, 0), "chest": (0, 30, 0), "neck": (0, -12, 0), "head": (0, -12, 0),
            "jaw": (0, 8, 0), "clav_L": (-8, 0, 0), "clav_R": (8, 0, 0)}, **hands(0.92, 0.96, 0.24), glow=0.7), "smooth"),
    (41, K({"hips@": (0.08, 0, -0.42), "hips": (0, 16, 0), "spine": (0, 16, 0), "chest": (0, 30, 0), "neck": (0, -14, 0), "head": (0, -18, 0),
            "jaw": (0, 12, 0), "clav_L": (-8, 0, 0), "clav_R": (8, 0, 0)}, **hands(0.92, 0.96, 0.25), glow=0.5), "smooth"),
    (51, K({"hips@": (0.02, 0, -0.07), "hips": (0, 6, 0), "spine": (0, 6, 0), "chest": (0, 8, 0), "neck": (0, -6, 0), "head": (0, -10, 0),
            "jaw": (0, 4, 0)}, **hands(0.42, 0.86, 0.95), glow=0.3), "smooth"),
    (57, REST(), "smooth"),
])


def slam_raw(t):
    return lagged(SLAM_TR, t, {"head": 1.0, "jaw": 1.5})


# ------------------------------------------------------------------ SHOCKWAVE (pounds 30 R, 43.5 L, 57 R, 70.5 L)
def _mir(v, s):
    return (v[0], v[1] if s == "L" else -v[1], v[2])


UP, MID, GND, SINK, LIFT, RAISE = (-0.12, 0.74, 2.62), (0.7, 0.74, 1.9), (0.9, 0.62, 0.3), (0.91, 0.62, 0.26), (0.72, 0.68, 0.6), (0.3, 0.95, 2.55)


def arm_keys(s, seq):
    return Track([(t, {"H": _mir(v, s)}, e) for t, v, e in seq])


ARM_R = arm_keys("R", [(0, tuple(_mir(H0["R"], "R")), "smooth"), (6, (0.42, 0.86, 1.15), "smooth"), (14, (0.55, 0.98, 1.9), "smooth"), (21, (-0.08, 0.74, 2.58), "smooth"), (26, (-0.16, 0.74, 2.64), "smooth"),
                       (28, MID, "in"), (30, GND, "lin"), (31.5, SINK, "out"), (34, LIFT, "smooth"), (38, (0.75, 1.0, 1.4), "smooth"), (44, RAISE, "out"), (53, UP, "smooth"),
                       (55, MID, "in"), (57, GND, "lin"), (58.5, SINK, "out"), (61, LIFT, "smooth"), (67, (0.25, 0.9, 1.05), "smooth"),
                       (78, (0.35, 0.86, 0.92), "smooth"), (90, tuple(_mir(H0["R"], "R")), "smooth")])
ARM_L = arm_keys("L", [(0, tuple(H0["L"]), "smooth"), (14, (-0.25, 0.86, 1.05), "smooth"), (26, (-0.12, 0.86, 1.1), "smooth"), (30, (0.15, 1.0, 0.95), "smooth"),
                       (37, UP, "out"), (39, (-0.15, 0.74, 2.65), "smooth"), (41, MID, "in"), (43, GND, "lin"), (44.5, SINK, "out"), (47, LIFT, "smooth"), (51, (0.75, 1.0, 1.4), "smooth"),
                       (57, RAISE, "out"), (66, UP, "smooth"), (68, MID, "in"), (70, GND, "lin"), (71.5, SINK, "out"), (74, LIFT, "smooth"),
                       (82, (0.35, 0.86, 0.92), "smooth"), (90, tuple(H0["L"]), "smooth")])


def _pound(side):
    sg = 1 if side == "R" else -1
    return {"hips@": (0.06, 0, -0.33), "hips": (0, 10, 8 * sg), "spine": (0, 10, 4 * sg), "chest": (10 * sg, 28, 16 * sg), "neck": (0, -10, 0),
            "head": (0, -16, 0), "jaw": (0, 16, 0), f"clav_{side}": (8 * sg, 0, 0)}


def _sink(side):
    p = _pound(side)
    p["hips@"] = (0.07, 0, -0.38)
    p["chest"] = tuple(x * 1.1 for x in p["chest"])
    return p


def _windup(side):
    """winding `side` up for its pound (the other fist is just coming off the ground)."""
    sg = 1 if side == "R" else -1
    return {"hips@": (-0.02, 0, -0.06), "hips": (0, 0, -8 * sg), "spine": (0, -2, -6 * sg), "chest": (-6 * sg, -8, -18 * sg), "neck": (0, -4, 0),
            "head": (0, -8, 4 * sg), "jaw": (0, 6, 0), f"clav_{side}": (-8 * sg, 0, 0)}


SW_BODY = Track([
    (0, {}), (10, {"hips@": (0, 0.04, -0.05), "chest": (0, 6, -6)}, "smooth"),
    (22, padd(_windup("R"), {"hips@": (-0.01, 0.03, 0.08), "chest": (0, -4, 0)}), "smooth"),
    (26, padd(_windup("R"), {"hips@": (-0.02, 0.03, 0.1), "chest": (-1, -6, -2)}), "smooth"),
    (30, _pound("R"), "in"), (32, _sink("R"), "out"), (39, _windup("L"), "smooth"),
    (43, _pound("L"), "in"), (45, _sink("L"), "out"), (53, _windup("R"), "smooth"),
    (57, _pound("R"), "in"), (59, _sink("R"), "out"), (66, _windup("L"), "smooth"),
    (70, _pound("L"), "in"), (72, _sink("L"), "out"),
    (78, {"hips@": (0.03, 0, -0.22), "hips": (0, 6, -3), "chest": (-3, 14, -6), "neck": (0, -6, 0), "head": (0, -10, 0), "jaw": (0, 6, 0)}, "smooth"),
    (86, {"hips@": (0, 0, -0.03), "chest": (0, 3, 0)}, "smooth"),
    (90, {}, "smooth"),
])
SW_HIT = (30, 43, 57, 70)


def shockwave_raw(t):
    body = lagged(SW_BODY, t, {"head": 1.0, "jaw": 1.5})
    hl, hr = ARM_L(t)["H"], ARM_R(t)["H"]
    near0 = smooth(1 - t / 6) + smooth((t - 84) / 6)            # idle elbows at the ends, the kit's pole while pounding
    pole = {s: POLE_K[s].lerp(POLE0[s], clamp(near0)) for s in "LR"}
    g = 0.3 + 0.6 * max([math.exp(-((t - h) / 2.5) ** 2) for h in SW_HIT])
    return K(body, HL=hl, HR=hr, PL=pole["L"], PR=pole["R"], glow=g)


# ------------------------------------------------------------------ SUMMON (impact 25.5: the hand rips up out of the floor)
KNEEL_R = (-0.36, -0.34, 0.43)            # right ankle when kneeling (toes tucked, foot pitched down)
B_KNEEL = {"hips@": (-0.06, -0.03, -0.5), "hips": (0, 12, 2), "spine": (0, 10, 0), "chest": (0, 18, 0), "neck": (0, -6, 0), "head": (0, -4, 0)}
SUM_TR = Track([
    (0, REST()),
    (3, K({"hips@": (0, 0.03, -0.03), "chest": (0, 4, 0)}, PL=POLE0["L"], PR=POLE0["R"])),
    (8, K({"hips@": (-0.04, -0.01, -0.24), "hips": (0, 8, 0), "spine": (0, 6, 0), "chest": (0, 12, 0), "head": (0, -4, 0)},
          HL=(0.4, 0.86, 0.95), HR=(0.15, -0.88, 1.0), FR=(-0.18, -0.34, 0.3), RFR=20), "smooth"),
    (13, K(B_KNEEL, HL=(0.66, 0.78, 0.32), HR=(0.32, -0.84, 1.05), FR=KNEEL_R, RFR=65, glow=0.4), "in"),
    (17, K(padd(B_KNEEL, {"hips@": (-0.02, 0, 0.02), "chest": (-6, 6, -6), "neck": (0, -6, 0), "head": (0, 6, 0), "clav_R": (-10, 0, 0)}),
          HL=(0.66, 0.78, 0.32), HR=(0.05, -1.05, 2.05), FR=KNEEL_R, RFR=65, glow=0.6), "smooth"),
    (20, K(padd(B_KNEEL, {"hips@": (0.0, 0, -0.06), "hips": (0, 6, 0), "chest": (10, 22, 8), "neck": (0, -4, 0), "head": (0, 10, 0), "jaw": (0, 8, 0),
                          "clav_R": (8, 0, 0)}), HL=(0.68, 0.78, 0.3), HR=(0.82, -0.52, 0.05), FR=KNEEL_R, RFR=65, glow=0.8), "in"),
    (21.5, K(padd(B_KNEEL, {"hips@": (0.0, 0, -0.08), "hips": (0, 7, 0), "chest": (11, 24, 9), "neck": (0, -4, 0), "head": (0, 10, 0), "jaw": (0, 10, 0),
                            "clav_R": (10, 0, 0)}), HL=(0.68, 0.78, 0.29), HR=(0.84, -0.52, -0.02), FR=KNEEL_R, RFR=65, glow=0.9), "out"),
    (25, K(padd(B_KNEEL, {"hips@": (0.0, 0, -0.08), "hips": (0, 6, 0), "chest": (12, 22, 6), "neck": (0, -2, 0), "head": (0, 6, 0), "jaw": (0, 14, 0),
                          "clav_R": (10, 0, 0)}), HL=(0.68, 0.78, 0.29), HR=(0.8, -0.55, 0.0), FR=KNEEL_R, RFR=65, glow=1.0), "smooth"),
    (31, K(padd(B_KNEEL, {"hips@": (-0.06, 0, 0.02), "hips": (0, -2, -4), "spine": (0, -6, 0), "chest": (-6, -14, -8), "neck": (0, -10, 0),
                          "head": (0, -16, 0), "jaw": (0, 20, 0), "clav_R": (-12, 0, 0)}), HL=(0.5, 0.86, 0.6), HR=(-0.35, -1.1, 2.2),
          FR=KNEEL_R, RFR=65, glow=0.9), "out"),
    (34, K(padd(B_KNEEL, {"hips@": (-0.06, 0, 0.03), "hips": (0, -2, -4), "spine": (0, -6, 0), "chest": (-6, -15, -8), "neck": (0, -10, 0),
                          "head": (0, -18, 0), "jaw": (0, 18, 0), "clav_R": (-12, 0, 0)}), HL=(0.5, 0.86, 0.62), HR=(-0.4, -1.12, 2.26),
          FR=KNEEL_R, RFR=65, glow=0.7), "smooth"),
    (39, K({"hips@": (-0.04, -0.02, -0.34), "hips": (0, 10, 0), "spine": (0, 8, 0), "chest": (0, 12, 0), "neck": (0, -6, 0), "head": (0, -6, 0)},
          HL=(0.45, 0.86, 0.85), HR=(0.2, -0.88, 1.2), FR=(-0.24, -0.34, 0.3), RFR=40, glow=0.5), "smooth"),
    (43, K({"hips@": (0, 0, -0.12), "hips": (0, 6, 0), "spine": (0, 4, 0), "chest": (0, 6, 0), "head": (0, -4, 0)},
          HL=(0.34, 0.84, 0.88), HR=(0.3, -0.84, 0.92), FR=FEET["R"] + V((-0.05, 0, 0.12)), RFR=5, glow=0.35), "smooth"),
    (45, K({"hips@": (0, 0, -0.06), "chest": (0, 3, 0)}, PL=POLE0["L"], PR=POLE0["R"]), "smooth"),
    (48, REST(), "smooth"),
])


# breakdowns that spread the two big arm swings (plunge 17-20, rip 25-31) so no frame jumps > ~90 deg
_bd19 = dict(SUM_TR(18.8))
_bd19["HR"] = (0.62, -0.92, 1.25)
_bd27 = dict(SUM_TR(27.5))
_bd27["HR"] = (0.52, -0.9, 1.0)
_bd29 = dict(SUM_TR(29.5))
_bd29["HR"] = (0.2, -1.12, 1.7)
SUM_TR = Track(SUM_TR.keys + [(19, _bd19, "smooth"), (27, _bd27, "lin"), (29, _bd29, "lin")])


def summon_raw(t):
    p = lagged(SUM_TR, t, {"head": 1.0, "jaw": 1.0})
    if 20 < t < 25.5:                       # the buried hand strains (secondary)
        p = padd(p, {"chest": (tremble(t, 20, 25.5, 1.2, 3.1), 0, 0), "head": (0, 0, tremble(t, 20, 25.5, 1.5, 2.6))})
    return p


# ------------------------------------------------------------------ ROAR
B_ROAR = {"hips@": (-0.06, 0, 0.02), "hips": (0, -4, 0), "spine": (0, -8, 0), "chest": (0, -22, 0), "neck": (0, -14, 0), "head": (0, -30, 0),
          "jaw": (0, 32, 0), "clav_L": (8, 0, 0), "clav_R": (-8, 0, 0)}
POLE_BEAT = {"L": V((-0.2, 1.0, -0.4)), "R": V((-0.2, -1.0, -0.4))}
B_BRACE = {"hips@": (-0.04, 0, -0.18), "hips": (0, 8, 0), "spine": (0, 8, 0), "chest": (0, 18, 0), "neck": (0, -4, 0), "head": (0, 10, 0),
           "clav_L": (6, 0, 0), "clav_R": (-6, 0, 0)}
ROAR_TR = Track([
    (0, REST()),
    (3, K({"hips@": (0, 0, -0.03), "chest": (0, 3, 0)}, PL=POLE0["L"], PR=POLE0["R"])),
    (10, K(B_BRACE, HL=(0.72, 0.52, 1.2), HR=(0.72, -0.52, 1.2), PL=POLE_BEAT["L"], PR=POLE_BEAT["R"], glow=0.4), "smooth"),
    (13, K(padd(B_BRACE, {"chest": (5, -2, 8), "spine": (0, -2, 0), "head": (0, -4, 4)}), HL=(0.4, 0.8, 1.45), HR=(0.62, -0.22, 1.9),
           PL=POLE_BEAT["L"], PR=POLE_BEAT["R"], glow=0.6), "in"),
    (15, K(padd(B_BRACE, {"chest": (0, -4, 0), "head": (0, -2, 0)}), HL=(0.8, 0.85, 1.4), HR=(0.85, -0.75, 1.5),
           PL=POLE_BEAT["L"], PR=POLE_BEAT["R"], glow=0.5), "out"),
    (17, K(padd(B_BRACE, {"chest": (-5, -4, -8), "spine": (0, -2, 0), "head": (0, -6, -4)}), HL=(0.62, 0.22, 1.9), HR=(0.45, -0.8, 1.45),
           PL=POLE_BEAT["L"], PR=POLE_BEAT["R"], glow=0.7), "in"),
    (19, K(padd(B_BRACE, {"chest": (0, -6, 0), "head": (0, -4, 0), "hips@": (0, 0, -0.04)}), HL=(0.85, 0.75, 1.3), HR=(0.8, -0.75, 1.25),
           PL=POLE_BEAT["L"], PR=POLE_BEAT["R"], glow=0.6), "out"),
    (25, K(B_ROAR, **hands(0.05, 1.2, 2.5), glow=1.0), "out"),
    (28, K(padd(B_ROAR, {"head": (0, -4, 0), "jaw": (0, 4, 0), "chest": (0, -2, 0)}), **hands(0.0, 1.25, 2.6), glow=1.0), "smooth"),
    (40, K(padd(B_ROAR, {"head": (0, -2, 0), "jaw": (0, 2, 0), "hips@": (0, 0, -0.02)}), **hands(0.02, 1.24, 2.56), glow=0.9), "smooth"),
    (47, K({"hips@": (0, 0, -0.08), "chest": (0, 6, 0), "spine": (0, 2, 0), "head": (0, -4, 0), "jaw": (0, 6, 0)}, **hands(0.35, 0.86, 1.0), glow=0.4), "smooth"),
    (52.5, REST(), "smooth"),
])


def roar_raw(t):
    p = lagged(ROAR_TR, t, {"HL": 1.5, "HR": 1.5, "head": 1.0, "jaw": 1.5})
    p = padd(p, {"chest": (tremble(t, 26, 42, 1.4, 3.3), 0, tremble(t, 26, 42, 1.0, 2.3)), "head": (tremble(t, 25, 42, 2.0, 4.1), 0, tremble(t, 25, 42, 2.5, 2.9))})
    return p


# ------------------------------------------------------------------ HIT
HIT_TR = Track([
    (0, REST()),
    (3, K({"hips@": (-0.08, 0, 0.02), "hips": (0, -6, 0), "spine": (0, -8, 0), "chest": (0, -16, 5), "neck": (0, -8, 0), "head": (0, -24, -6),
           "jaw": (0, 16, 0), "clav_L": (6, 0, 0), "clav_R": (-6, 0, 0)}, HL=(-0.05, 1.12, 1.4), HR=(-0.1, -1.08, 1.3), glow=0.6), "outq"),
    (7, K({"hips@": (-0.02, 0, -0.03), "hips": (0, 0, 0), "spine": (0, -1, 0), "chest": (0, -3, 1), "neck": (0, -2, 0), "head": (0, -6, -1),
           "jaw": (0, 6, 0)}, HL=(0.15, 0.95, 1.05), HR=(0.12, -0.95, 1.0), glow=0.3), "smooth"),
    (10.5, REST(), "smooth"),
])


def hit_raw(t):
    return lagged(HIT_TR, t, {"HL": 1.0, "HR": 1.0, "head": 0.5})


# ------------------------------------------------------------------ SPAWN (starts folded, ends on idle 0)
B_FOLD = {"hips@": (-0.1, 0, -0.5), "hips": (0, 24, 0), "spine": (0, 22, 0), "chest": (0, 30, 0), "neck": (0, 8, 0), "head": (0, 20, 0),
          "clav_L": (8, 0, 0), "clav_R": (-8, 0, 0)}
SPAWN_TR = Track([
    (0, K(B_FOLD, **hands(0.6, 0.62, 0.3), glow=0.0)),
    (3, K(padd(B_FOLD, {"hips@": (0, 0, 0.02), "head": (0, -4, 0)}), **hands(0.6, 0.63, 0.31), glow=0.1), "smooth"),
    (8, K({"hips@": (-0.07, 0, -0.42), "hips": (0, 20, 0), "spine": (0, 18, 0), "chest": (0, 26, 0), "neck": (0, 6, 0), "head": (0, 14, 0),
           "clav_L": (10, 0, 0), "clav_R": (-10, 0, 0)}, **hands(0.56, 0.66, 0.31), glow=0.3), "smooth"),
    (14, K({"hips@": (-0.02, 0, -0.14), "hips": (0, 8, 0), "spine": (0, 8, 0), "chest": (0, 10, 0), "neck": (0, 0, 0), "head": (0, 0, 0),
            "clav_L": (4, 0, 0), "clav_R": (-4, 0, 0)}, **hands(0.42, 0.8, 0.72), glow=0.5), "smooth"),
    (18, K({"hips@": (0, 0, 0.02), "hips": (0, -2, 0), "spine": (0, -2, 0), "chest": (0, -5, 0), "neck": (0, -4, 0), "head": (0, -8, 0),
            "jaw": (0, 8, 0)}, **hands(0.26, 0.84, 0.9), glow=0.6), "out"),
    (21, K({"hips@": (0, 0, -0.01), "chest": (0, 1, 0)}, PL=POLE0["L"], PR=POLE0["R"], glow=0.3), "smooth"),
    (22.5, REST(), "smooth"),
])


def spawn_raw(t):
    return lagged(SPAWN_TR, t, {"HL": 1.5, "HR": 1.5, "head": 1.5, "neck": 0.5})


# ------------------------------------------------------------------ stations + shots
XCLIPS = [("Slam", "slam", slam_raw, True), ("Shockwave", "shockwave", shockwave_raw, True), ("Summon", "summon", summon_raw, True),
          ("Roar", "roar", roar_raw, True), ("Hit", "hit", hit_raw, True), ("Spawn", "spawn", spawn_raw, False)]
XPOS = {"Slam": (0, 9), "Shockwave": (GX, 9), "Summon": (2 * GX, 9), "Roar": (3 * GX, 9), "Hit": (0, 17), "Spawn": (GX, 17)}
XFRAMES = {
    "slam": [0, 8, 14, 18, 21, 24, 27, 29, 30, 32, 41, 51],
    "shockwave": [0, 16, 26, 28, 30, 39, 43, 50, 57, 66, 70, 82],
    "summon": [0, 8, 13, 17, 20, 25, 27, 31, 36, 40, 44, 48],
    "roar": [0, 7, 10, 13, 17, 21, 25, 28, 34, 40, 47, 54],
    "hit": list(range(0, 12)),
    "spawn": [0, 3, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24],
}
XFN = {}


def fist_low(R_, p, s):
    y = 1 if s == "L" else -1
    c = V((0.3, 0.8 * y, 0.72))
    r = (0.2, 0.18, 0.19)
    pts = [c + V((dx * r[0], dy * r[1], dz * r[2])) for dx, dy, dz in
           ((0, 0, -1), (0.7, 0, -0.7), (-0.7, 0, -0.7), (0, 0.7, -0.7), (0, -0.7, -0.7), (1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1))]
    return min(bone_pt(R_, p, f"hand_{s}", q).z for q in pts)


def sole_low(R_, p, s):
    y = 1 if s == "L" else -1
    c = V((0.1, 0.32 * y, 0.08))
    r = (0.36, 0.2, 0.09)
    pts = [c + V((dx * r[0], 0, dz * r[2])) for dx, dz in ((0, -1), (0.7, -0.7), (-0.7, -0.7), (1, 0), (-1, 0))]
    return min(bone_pt(R_, p, f"foot_{s}", q).z for q in pts)


for st, nm, raw, start in XCLIPS:
    ORIG[st] = V((XPOS[st][0], XPOS[st][1], 0))
    station(st)
    O = ORIG[st]
    RX = new_rig(st)
    n = X_N[nm]
    fn = finalize(raw, n, start=start)
    XFN[nm] = (RX, fn)
    RX.clip(f"golem_{nm}", n, with_rig(RX, fn), f0=0)
    label(st, f"{st.upper()}  {n} f" + (f"  impact {X_IMPACT[nm]}" if nm in X_IMPACT else ""), O + V((0.3, -2.2, 0.05)))
    SHOTS[st] = (L_(O, (0.35, 0, 1.3)), 6.8, XFRAMES[nm], st)
    if nm == "roar":
        SHOTS["RoarClose"] = (L_(O, (0.4, 0, 1.6)), 4.0, [10, 12, 13, 14, 15, 16, 17, 18, 19, 21, 23, 25], st)
    # diagnostics: lowest fist / sole / knee per frame
    RIG[0] = RX
    rows = []
    for f in range(n + 1):
        p = fn(f)
        kn = min(bone_pt(RX, p, f"shin_{s}", V((0.2, 0.32 * (1 if s == "L" else -1), 0.5))).z for s in "LR")
        rows.append(f"{f}:{fist_low(RX, p, 'L'):.2f}/{fist_low(RX, p, 'R'):.2f}|{sole_low(RX, p, 'L'):.2f}/{sole_low(RX, p, 'R'):.2f}|k{kn:.2f}")
    print(f"EXTRA {nm} fistL/fistR|soleL/soleR|knee:", " ".join(rows))
    RIG[0] = RI
