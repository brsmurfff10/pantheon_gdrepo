"""Compare cerberus_whelp_extra.glb against the shipped cerberus_whelp.glb (plain python + numpy).
  python scripts/verify_glb.py [new.glb] [shipped.glb]
Checks: joint names exist in shipped, same hierarchy, rest TRS match (1e-4), shipped clips match per key, new clips:
scale == 1, first / last frame == idle frame 0, frame counts. Prints a summary; exit 1 on a failure."""
import json
import os
import struct
import sys

import numpy as np

KIT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NEW = sys.argv[1] if len(sys.argv) > 1 else os.path.join(KIT, "cerberus_whelp_extra.glb")
OLD = sys.argv[2] if len(sys.argv) > 2 else os.path.join(KIT, "ref", "cerberus_whelp_shipped.glb")
TOL = 1e-4
CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def load(path):
    b = open(path, "rb").read()
    n = struct.unpack_from("<I", b, 12)[0]
    j = json.loads(b[20:20 + n])
    off = 20 + n
    bl = struct.unpack_from("<I", b, off)[0]
    bin_ = b[off + 8:off + 8 + bl]

    def acc(i):
        a = j["accessors"][i]
        bv = j["bufferViews"][a["bufferView"]]
        dt = CT[a["componentType"]]
        nc = NC[a["type"]]
        start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        arr = np.frombuffer(bin_, dt, a["count"] * nc, start)
        return arr.reshape(a["count"], nc).astype(np.float64)
    return j, acc


def joints(j):
    sk = j["skins"][0]
    return {j["nodes"][i]["name"]: i for i in sk["joints"]}


def parent_map(j):
    pm = {}
    for i, nd in enumerate(j["nodes"]):
        for c in nd.get("children", []):
            pm[c] = i
    return pm


def trs(nd):
    return (np.array(nd.get("translation", [0, 0, 0])), np.array(nd.get("rotation", [0, 0, 0, 1])), np.array(nd.get("scale", [1, 1, 1])))


def anims(j, acc):
    out = {}
    for a in j["animations"]:
        ch = {}
        for c in a["channels"]:
            s = a["samplers"][c["sampler"]]
            nm = j["nodes"][c["target"]["node"]]["name"]
            ch[(nm, c["target"]["path"])] = (acc(s["input"])[:, 0], acc(s["output"]))
        out[a["name"]] = ch
    return out


def qdist(a, b):
    """per-key quaternion difference (sign-agnostic)."""
    d = np.abs(np.sum(a * b, axis=1))
    return float(np.max(1 - np.clip(d, 0, 1)))


fails = []
jn, an = load(NEW)
jo, ao = load(OLD)
Jn, Jo = joints(jn), joints(jo)
miss = [n for n in Jn if n not in Jo]
extra_old = [n for n in Jo if n not in Jn]
print("joints new", len(Jn), "shipped", len(Jo), "| missing in shipped:", miss, "| shipped-only:", extra_old)
if miss or extra_old:
    fails.append("joint set")
pn, po = parent_map(jn), parent_map(jo)
worst = 0.0
for n, i in Jn.items():
    if n not in Jo:
        continue
    k = Jo[n]
    par_n = jn["nodes"][pn[i]]["name"] if i in pn else None
    par_o = jo["nodes"][po[k]]["name"] if k in po else None
    if par_n != par_o:
        fails.append(f"parent {n}: {par_n} vs {par_o}")
    tn_, rn, sn = trs(jn["nodes"][i])
    to, ro, so = trs(jo["nodes"][k])
    d = max(np.max(np.abs(tn_ - to)), min(np.max(np.abs(rn - ro)), np.max(np.abs(rn + ro))), np.max(np.abs(sn - so)))
    worst = max(worst, d)
# the armature node + skeleton root
for nm in ("CER_Idle_Rig",):
    a_ = next(nd for nd in jn["nodes"] if nd.get("name") == nm)
    b_ = next(nd for nd in jo["nodes"] if nd.get("name") == nm)
    d = max(float(np.max(np.abs(x - y))) for x, y in zip(trs(a_), trs(b_)))
    print("armature node", nm, "TRS diff", round(d, 7))
    worst = max(worst, d)
ibm_n = an(jn["skins"][0]["inverseBindMatrices"])
ibm_o = ao(jo["skins"][0]["inverseBindMatrices"])
order_o = [jo["nodes"][i]["name"] for i in jo["skins"][0]["joints"]]
order_n = [jn["nodes"][i]["name"] for i in jn["skins"][0]["joints"]]
ibm_d = max(float(np.max(np.abs(ibm_n[order_n.index(n)] - ibm_o[order_o.index(n)]))) for n in order_o if n in order_n)
print("rest TRS max diff", round(worst, 7), "| inverse bind matrices max diff", round(ibm_d, 7))
if worst > TOL or ibm_d > TOL:
    fails.append("rest pose")
An, Ao = anims(jn, an), anims(jo, ao)
print("anims new:", sorted(An), "| shipped:", sorted(Ao))
for name, cho in Ao.items():
    chn = An.get(name)
    if chn is None:
        fails.append("missing clip " + name)
        continue
    w = 0.0
    for key, (ti, vo) in cho.items():
        if key not in chn:
            fails.append(f"{name} missing channel {key}")
            continue
        tn2, vn = chn[key]
        if len(tn2) != len(ti) or np.max(np.abs(tn2 - ti)) > 1e-5:
            fails.append(f"{name} {key} times differ")
            continue
        d = qdist(vn, vo) if key[1] == "rotation" else float(np.max(np.abs(vn - vo)))
        w = max(w, d)
    print(f"shipped clip {name:8s} keys {len(next(iter(cho.values()))[0]):3d}  max diff vs shipped {w:.2e}")
    if w > TOL:
        fails.append(f"{name} differs {w}")
idle = An["idle"]
for name in sorted(set(An) - set(Ao)):
    ch = An[name]
    nkeys = len(next(iter(ch.values()))[0])
    sc = max(float(np.max(np.abs(v - 1))) for (nm, p), (t, v) in ch.items() if p == "scale")
    d0 = d1 = 0.0
    for (nm, p), (t, v) in ch.items():
        i0 = idle[(nm, p)][1][0]
        if p == "rotation":
            d0 = max(d0, qdist(v[:1], i0[None]))
            d1 = max(d1, qdist(v[-1:], i0[None]))
        else:
            d0 = max(d0, float(np.max(np.abs(v[0] - i0))))
            d1 = max(d1, float(np.max(np.abs(v[-1] - i0))))
    print(f"new clip {name:7s} keys {nkeys:3d} ({(nkeys - 1) / 30:.3f} s)  scale dev {sc:.1e}  first-vs-idle0 {d0:.1e}  last-vs-idle0 {d1:.1e}")
    if sc > 1e-4 or d1 > TOL:
        fails.append(f"{name}: scale {sc} / end {d1}")
print("FAIL" if fails else "ALL OK", fails)
sys.exit(1 if fails else 0)
