"""Compare oni_extra.glb against the shipped oni.glb (read-only): joint names, hierarchy, rest TRS, and the shipped clips
per frame. Plain python (no Blender):  python scripts/verify_glb.py"""
import json
import math
import os
import struct
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHIPPED = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\myth-arpg\assets\models\mobs\oni\oni.glb"
MINE = os.path.join(HERE, "oni_extra.glb")
TOL = 1e-4


def load(path):
    d = open(path, "rb").read()
    n = struct.unpack("<I", d[12:16])[0]
    j = json.loads(d[20:20 + n])
    off = 20 + n
    bin_ = b""
    if off < len(d):
        bl = struct.unpack("<I", d[off:off + 4])[0]
        bin_ = d[off + 8:off + 8 + bl]
    return j, bin_


def acc(j, b, i):
    a = j["accessors"][i]
    bv = j["bufferViews"][a["bufferView"]]
    nc = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
    assert a["componentType"] == 5126
    st = bv.get("byteStride", 4 * nc)
    o = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    return [struct.unpack_from("<%df" % nc, b, o + k * st) for k in range(a["count"])]


def joints(j):
    sk = j["skins"][0]
    out = {}
    par = {}
    for i, nd in enumerate(j["nodes"]):
        for c in nd.get("children", []):
            par[c] = i
    for ji in sk["joints"]:
        nd = j["nodes"][ji]
        out[nd["name"]] = {"i": ji, "t": nd.get("translation", [0, 0, 0]), "r": nd.get("rotation", [0, 0, 0, 1]), "s": nd.get("scale", [1, 1, 1]),
                           "parent": j["nodes"][par[ji]]["name"] if ji in par else None}
    return out


def anim(j, b, name):
    a = next(x for x in j["animations"] if x["name"] == name)
    out = {}
    for ch in a["channels"]:
        s = a["samplers"][ch["sampler"]]
        nm = j["nodes"][ch["target"]["node"]]["name"]
        out[(nm, ch["target"]["path"])] = (acc(j, b, s["input"]), acc(j, b, s["output"]))
    return out


def qd(a, b):
    """angle (deg) between two xyzw quaternions, via the relative quaternion (no acos precision loss near 0)."""
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    # conj(a) * b
    w = aw * bw + ax * bx + ay * by + az * bz
    x = aw * bx - ax * bw - ay * bz + az * by
    y = aw * by + ax * bz - ay * bw - az * bx
    z = aw * bz - ax * by + ay * bx - az * bw
    return 2 * math.degrees(math.atan2(math.sqrt(x * x + y * y + z * z), abs(w)))


js, bs = load(SHIPPED)
jm, bm = load(MINE)
A, B = joints(js), joints(jm)
ok = True
print("joints shipped %d, mine %d" % (len(A), len(B)))
extra = sorted(set(B) - set(A))
missing = sorted(set(A) - set(B))
print("joints only in mine:", extra, "| missing from mine:", missing)
ok &= not extra and not missing
worst = 0.0
for n in A:
    if n not in B:
        continue
    if A[n]["parent"] != B[n]["parent"]:
        print("PARENT differs", n, A[n]["parent"], B[n]["parent"])
        ok = False
    dt = max(abs(x - y) for x, y in zip(A[n]["t"], B[n]["t"]))
    dr = max(abs(x - y) for x, y in zip(A[n]["r"], B[n]["r"]))
    ds = max(abs(x - y) for x, y in zip(A[n]["s"], B[n]["s"]))
    worst = max(worst, dt, dr, ds)
    if max(dt, dr, ds) > TOL:
        print("REST differs", n, dt, dr, ds)
        ok = False
print("rest TRS worst abs diff: %.2e" % worst)
# the armature node above root (facing turn)
for nm in ("ONI_Idle_Rig",):
    na = next(x for x in js["nodes"] if x.get("name") == nm)
    nb = next(x for x in jm["nodes"] if x.get("name") == nm)
    print("armature node", nm, "rot shipped", na.get("rotation"), "mine", nb.get("rotation"), "t", na.get("translation"), nb.get("translation"))
names_s = [a["name"] for a in js["animations"]]
names_m = [a["name"] for a in jm["animations"]]
print("animations shipped", names_s)
print("animations mine   ", names_m)
for clip in names_s:
    if clip not in names_m:
        print("MISSING clip", clip)
        ok = False
        continue
    sa, ma = anim(js, bs, clip), anim(jm, bm, clip)
    wt = wr = ws = 0.0
    nfr = None
    for key, (ti, vo) in sa.items():
        if key not in ma:
            print("  channel missing in mine", clip, key)
            ok = False
            continue
        ti2, vo2 = ma[key]
        nfr = len(ti)
        if len(ti) != len(ti2) or max(abs(x[0] - y[0]) for x, y in zip(ti, ti2)) > 1e-5:
            print("  time mismatch", clip, key, len(ti), len(ti2))
            ok = False
            continue
        for x, y in zip(vo, vo2):
            if key[1] == "rotation":
                wr = max(wr, qd(x, y))
            elif key[1] == "translation":
                wt = max(wt, max(abs(a - b) for a, b in zip(x, y)))
            else:
                ws = max(ws, max(abs(a - b) for a, b in zip(x, y)))
    good = wt < TOL and wr < 0.01 and ws < TOL         # 0.01 deg ~ 1.7e-4 rad
    ok &= good
    print("  %-8s frames %s  max diff: translation %.2e m, rotation %.4f deg, scale %.2e  %s" % (clip, nfr, wt, wr, ws, "OK" if good else "DIFFERS"))
for clip in names_m:
    if clip in names_s:
        continue
    ma = anim(jm, bm, clip)
    ti = next(iter(ma.values()))[0]
    sc = max(max(abs(v - 1) for v in x) for (n, p), (t, vo) in ma.items() if p == "scale" for x in vo)
    paths = sorted({p for (n, p) in ma})
    print("  new %-8s keys %d (%.3f s, step %.4f) paths %s  max |scale-1| %.2e  nodes %d" % (clip, len(ti), ti[-1][0] - ti[0][0], ti[1][0] - ti[0][0], paths, sc,
                                                                                          len({n for n, p in ma})))
# new clips: first / last frame vs shipped idle frame 0
si = anim(js, bs, "idle")
for clip in names_m:
    if clip in names_s:
        continue
    ma = anim(jm, bm, clip)
    for lab, ix in (("first", 0), ("last", -1)):
        wt = wr = 0.0
        for key, (ti, vo) in si.items():
            v0 = vo[0]
            v1 = ma[key][1][ix]
            if key[1] == "rotation":
                wr = max(wr, qd(v0, v1))
            elif key[1] == "translation":
                wt = max(wt, max(abs(a - b) for a, b in zip(v0, v1)))
        print("  %-8s %s frame vs idle f0: translation %.2e m, rotation %.4f deg" % (clip, lab, wt, wr))
print("VERIFY", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
