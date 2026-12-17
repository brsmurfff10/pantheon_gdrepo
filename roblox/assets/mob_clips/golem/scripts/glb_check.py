"""Compare an exported glb against the shipped golem.glb (skeleton names, hierarchy, rest TRS, idle per frame).

  python glb_check.py <shipped.glb> <ours.glb> [--list]
"""
import json
import struct
import sys

import numpy as np

CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def load(path):
    b = open(path, "rb").read()
    assert b[:4] == b"glTF"
    n = struct.unpack_from("<I", b, 12)[0]
    js = json.loads(b[20:20 + n])
    off = 20 + n
    bn = struct.unpack_from("<I", b, off)[0]
    bin_ = b[off + 8:off + 8 + bn]
    return js, bin_


def acc(js, bin_, i):
    a = js["accessors"][i]
    bv = js["bufferViews"][a["bufferView"]]
    dt = CT[a["componentType"]]
    nc = NC[a["type"]]
    start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    arr = np.frombuffer(bin_, dt, a["count"] * nc, start)
    return arr.reshape(a["count"], nc).astype(np.float64)


def skeleton(js):
    sk = js["skins"][0]
    joints = sk["joints"]
    nodes = js["nodes"]
    par = {}
    for i, nd in enumerate(nodes):
        for c in nd.get("children", []):
            par[c] = i
    out = {}
    for j in joints:
        nd = nodes[j]
        out[nd["name"]] = {"idx": j, "parent": nodes[par[j]]["name"] if j in par else None,
                           "t": nd.get("translation", [0, 0, 0]), "r": nd.get("rotation", [0, 0, 0, 1]), "s": nd.get("scale", [1, 1, 1])}
    return out


def anims(js, bin_):
    out = {}
    nodes = js["nodes"]
    for an in js.get("animations", []):
        ch = {}
        for c in an["channels"]:
            s = an["samplers"][c["sampler"]]
            t = acc(js, bin_, s["input"])[:, 0]
            v = acc(js, bin_, s["output"])
            ch[(nodes[c["target"]["node"]]["name"], c["target"]["path"])] = (t, v)
        out[an["name"]] = ch
    return out


def main():
    a, b = sys.argv[1], sys.argv[2]
    ja, ba = load(a)
    jb, bb = load(b)
    ska, skb = skeleton(ja), skeleton(jb)
    print("shipped joints", len(ska), "ours", len(skb))
    if "--list" in sys.argv:
        for k, v in ska.items():
            print(" ", k, v["parent"], np.round(v["t"], 4), np.round(v["r"], 4), np.round(v["s"], 4))
    ok = True
    missing = [k for k in skb if k not in ska]
    extra = [k for k in ska if k not in skb]
    print("joints in ours not in shipped:", missing)
    print("joints in shipped not in ours:", extra)
    ok &= not missing
    worst = 0.0
    for k, v in skb.items():
        if k not in ska:
            continue
        if v["parent"] != ska[k]["parent"]:
            print("PARENT MISMATCH", k, v["parent"], ska[k]["parent"])
            ok = False
        ra, rb = np.array(ska[k]["r"]), np.array(v["r"])
        dr = min(np.abs(ra - rb).max(), np.abs(ra + rb).max())
        d = max(np.abs(np.array(ska[k]["t"]) - v["t"]).max(), dr, np.abs(np.array(ska[k]["s"]) - v["s"]).max())
        worst = max(worst, d)
        if d > 1e-4:
            print("REST MISMATCH", k, d)
            ok = False
    print("rest TRS worst diff %.2e" % worst)
    # the armature's own parent nodes (the rig object node) too
    aa, ab = anims(ja, ba), anims(jb, bb)
    print("shipped anims", {k: len(next(iter(v.values()))[0]) for k, v in aa.items()})
    print("ours anims", {k: len(next(iter(v.values()))[0]) for k, v in ab.items()})
    for name in aa:
        if name not in ab:
            print("anim missing in ours:", name)
            continue
        w = 0.0
        wk = None
        for key, (ta, va) in aa[name].items():
            if key not in ab[name]:
                print("  channel missing", name, key)
                ok = False
                continue
            tb, vb = ab[name][key]
            if len(ta) != len(tb) or np.abs(ta - tb).max() > 1e-4:
                print("  time mismatch", name, key, len(ta), len(tb))
                ok = False
                continue
            if key[1] == "rotation":
                d = np.minimum(np.abs(va - vb).max(1), np.abs(va + vb).max(1)).max()
            else:
                d = np.abs(va - vb).max()
            if d > w:
                w, wk = d, key
        print("anim %-8s per-frame worst diff %.2e at %s" % (name, w, wk))
        if name == "idle" and w > 1e-4:
            ok = False
    # new clips: no scale animation beyond 1
    for name, ch in ab.items():
        sc = [np.abs(v - 1).max() for (n, p), (t, v) in ch.items() if p == "scale"]
        if name not in aa:
            print("new anim %-10s keys %d  len %.3f s  max |scale-1| %.2e" % (name, len(next(iter(ch.values()))[0]), next(iter(ch.values()))[0][-1], max(sc) if sc else 0))
    print("RESULT", "OK" if ok else "MISMATCH")


if __name__ == "__main__":
    main()
