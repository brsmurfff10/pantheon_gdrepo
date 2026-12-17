"""Exports a realm's Blender dungeon (kit + hand-designed layouts) to Roblox, following the "Layout format" contract
in roblox/TRIALS.md (Wave 3).

    python -X utf8 roblox/tools/dungeon_to_roblox.py [--realm Necropolis] [--blend <file.blend>] [--blender <exe>]
                                                      [--skip-blender]

  1. runs Blender headless on the realm's .blend with vfx/dungeon/<realm>/scripts/export_blend.py, which dumps the kit
     meshes and every layout scene (read back from the scene objects, so hand edits in Blender ship) to
     vfx/dungeon/<realm>/export/ (--skip-blender reuses an earlier dump);
  2. writes vfx/Roblox/Dungeon_<Realm>.glb: one mesh per kit piece, named <pieceId>, no materials, vertex colours as
     COLOR_0 sRGB-encoded exactly like toon_to_roblox.write_glb (Roblox's importer reads COLOR_0 as sRGB), flat
     normals, in studs (Blender metres x 3), the piece's front toward -Z, turned half round about Y like every Pantheon
     glb because Studio's Import 3D turns a glTF half round;
  3. writes the generated modules in roblox/src/ReplicatedStorage/Shared/Trials/Dungeons/:
       <Realm>_<Layout>.lua   one per layout (the contract table)
       Kit_<Realm>.lua        per-piece Size / Offset (bounding-box centre relative to the ground-centre pivot, needed
                              because Import 3D re-centres every MeshPart on its bounding box), Kind, Cells, Glow,
                              local Collision boxes and Lights (for pieces the runtime spawns itself: gates, the choice
                              props), children (flames)
       Index.lua              { <Realm> = { "<Realm>_A", ... } }

Axes: Blender (x, y, z) metres -> Roblox (3x, 3z, -3y) studs; Blender yaw (about +z) = Roblox yaw (about +Y), degrees.
Numbers are rounded to 0.01.
"""
import argparse
import json
import os
import re
import struct
import subprocess
import sys

import numpy as np

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BLENDER = r"C:\corsairgarbage\C\Program Files (x86)\Steam\steamapps\common\Blender\blender.exe"
S = 3.0     # metres -> studs
LUA_RESERVED = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in", "local", "nil",
                "not", "or", "repeat", "return", "then", "true", "until", "while", "continue", "export", "type"}


# ====================================================================== coordinates
def pos(p):
    return [S * p[0], S * p[2], -S * p[1]]


def box(b):
    cx, cy, cz, sx, sy, sz = b[:6]
    out = [S * cx, S * cz, -S * cy, S * sx, S * sz, S * sy]
    if len(b) > 6:
        out.append(b[6] % 360.0)
    return out


def bounds(mn, mx):
    return dict(Min=[S * mn[0], S * mn[2], -S * mx[1]], Max=[S * mx[0], S * mx[2], -S * mn[1]])


# ====================================================================== Lua writer
def num(v):
    v = round(float(v), 2)
    if v == 0:
        v = 0.0
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return s if s not in ("-0", "") else "0"


def key(k):
    if re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", k) and k not in LUA_RESERVED:
        return k
    return f'["{k}"]'


def lua(v, ind=0, inline=False):
    pad = "\t" * ind
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float, np.floating, np.integer)):
        return num(v)
    if isinstance(v, str):
        return json.dumps(v)
    if isinstance(v, (list, tuple)):
        if not v:
            return "{}"
        simple = all(not isinstance(x, (list, tuple, dict)) for x in v)
        if simple or inline:
            return "{ " + ", ".join(lua(x, 0, True) for x in v) + " }"
        return "{\n" + "".join(f"{pad}\t{lua(x, ind + 1)},\n" for x in v) + pad + "}"
    if isinstance(v, dict):
        arr = v.get("__array")
        items = [(k, x) for k, x in v.items() if k != "__array" and x is not None]
        if inline or (all(not isinstance(x, (list, tuple, dict)) for _, x in items) and len(items) <= 12 and not arr):
            parts = [lua(x, 0, True) for x in (arr or [])] + [f"{key(k)} = {lua(x, 0, True)}" for k, x in items]
            return "{ " + ", ".join(parts) + " }"
        body = ""
        for x in arr or []:
            body += f"{pad}\t{lua(x, ind + 1)},\n"
        for k, x in items:
            body += f"{pad}\t{key(k)} = {lua(x, ind + 1)},\n"
        return "{\n" + body + pad + "}"
    raise TypeError(type(v))


# ====================================================================== glb
def mesh_data(P, C):
    """Piece-local Blender metres -> Roblox studs, flat normals, vertices shared within a flat face."""
    R = np.stack([S * P[:, 0], S * P[:, 2], -S * P[:, 1]], axis=1).astype(np.float64)
    tri = R.reshape(-1, 3, 3)
    n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    ln = np.linalg.norm(n, axis=1, keepdims=True)
    keep = ln[:, 0] > 1e-9
    n = n / np.maximum(ln, 1e-12)
    N = np.repeat(n, 3, axis=0)
    mask = np.repeat(keep, 3)
    R, N, Cc = R[mask], N[mask], C[mask].astype(np.float64)
    key_arr = np.concatenate([np.round(R, 4), np.round(N, 3), np.round(Cc, 4)], axis=1)
    uniq, inv = np.unique(key_arr, axis=0, return_inverse=True)
    inv = inv.reshape(-1)
    Pu = np.zeros((len(uniq), 3))
    Nu = np.zeros((len(uniq), 3))
    Cu = np.zeros((len(uniq), 3))
    Pu[inv], Nu[inv], Cu[inv] = R, N, Cc
    F = inv.reshape(-1, 3).astype(np.uint32)
    return Pu, Nu, Cu, F


def write_glb(meshes, path):
    """meshes: [(name, P, N, C linear, F)] in Roblox axes; written turned half round about Y (Import 3D turns it back)."""
    nodes, gmeshes, accessors, views = [], [], [], []
    blob = bytearray()

    def add_view(data, target):
        while len(blob) % 4:
            blob.append(0)
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(data), "target": target})
        blob.extend(data)
        return len(views) - 1

    for name, P, Nn, C, F in meshes:
        P = P * np.array([-1.0, 1.0, -1.0])      # half turn about Y: Import 3D turns it back
        Nn = Nn * np.array([-1.0, 1.0, -1.0])
        Nn = Nn / np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9)
        Nn[np.linalg.norm(Nn, axis=1) < 0.5] = [0, 1, 0]
        pv = add_view(P.astype("<f4").tobytes(), 34962)
        accessors.append({"bufferView": pv, "componentType": 5126, "count": len(P), "type": "VEC3",
                          "min": [float(x) for x in P.min(axis=0)], "max": [float(x) for x in P.max(axis=0)]})
        pa = len(accessors) - 1
        nv = add_view(Nn.astype("<f4").tobytes(), 34962)
        accessors.append({"bufferView": nv, "componentType": 5126, "count": len(Nn), "type": "VEC3"})
        na = len(accessors) - 1
        # Roblox's importer reads COLOR_0 as sRGB (no linear -> sRGB step, despite the glTF spec): encode it here
        Cl = np.clip(C, 0.0, 1.0)
        Cs = np.where(Cl <= 0.0031308, Cl * 12.92, 1.055 * np.power(Cl, 1 / 2.4) - 0.055)
        C4 = np.concatenate([Cs, np.ones((len(Cs), 1))], axis=1)
        cv = add_view(C4.astype("<f4").tobytes(), 34962)
        accessors.append({"bufferView": cv, "componentType": 5126, "count": len(C4), "type": "VEC4"})
        ca = len(accessors) - 1
        iv = add_view(F.astype("<u4").reshape(-1).tobytes(), 34963)
        accessors.append({"bufferView": iv, "componentType": 5125, "count": int(F.size), "type": "SCALAR"})
        ia = len(accessors) - 1
        gmeshes.append({"name": name, "primitives": [{"attributes": {"POSITION": pa, "NORMAL": na, "COLOR_0": ca}, "indices": ia}]})
        nodes.append({"name": name, "mesh": len(gmeshes) - 1})
    while len(blob) % 4:
        blob.append(0)
    gj = {"asset": {"version": "2.0", "generator": "pantheon dungeon_to_roblox.py"}, "scene": 0,
          "scenes": [{"nodes": list(range(len(nodes)))}], "nodes": nodes, "meshes": gmeshes,
          "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}]}
    js = json.dumps(gj, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    out = bytearray(b"glTF") + struct.pack("<II", 2, 12 + 8 + len(js) + 8 + len(blob))
    out += struct.pack("<I", len(js)) + b"JSON" + js
    out += struct.pack("<I", len(blob)) + b"BIN\x00" + bytes(blob)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    open(path, "wb").write(out)


# ====================================================================== layout module
def layout_table(L):
    rooms = sorted(L["rooms"].values(), key=lambda r: r["order"])
    out_rooms = []
    for r in rooms:
        t = dict(Id=r["Id"], Kind=r["Kind"], Bounds=bounds(r["Min"], r["Max"]), Center=pos(r.get("Center", [(r["Min"][0] + r["Max"][0]) / 2, (r["Min"][1] + r["Max"][1]) / 2, 0])),
                 PlayerSpawns=[pos(p) for p in r.get("PlayerSpawns", [])], MobSpawns=[pos(p) for p in r.get("MobSpawns", [])],
                 Gates=list(r["Gates"]), RewardSpot=pos(r["RewardSpot"]) if r.get("RewardSpot") else None, Next=list(r["Next"]),
                 Boxes=[bounds([b[0], b[1], 0.0], [b[2], b[3], r["Max"][2]]) for b in r["Boxes"]])
        out_rooms.append(t)
    gates = []
    for g in L["gates"]:
        b = box(g["box"])
        gates.append({"__array": b, "Id": g["Id"], "From": g["From"], "To": g["To"], "Piece": g["Piece"]})
    pieces = []
    for (pid, x, y, z, yaw, s) in L["pieces"]:
        e = [pid] + pos([x, y, z]) + [yaw % 360.0]
        if abs(s - 1.0) > 1e-3:
            e.append(s)
        pieces.append(e)
    pieces.sort(key=lambda e: (e[0], e[1], e[3]))
    cols = [box(b) for b in L["cols"]]
    floors = [box(b) for b in L["floors"]]
    nav = L.get("nav") or dict(nodes=[], edges=[])
    nodes = [[S * p[0], 0.0, -S * p[1]] for p in nav["nodes"]]
    edges = [[a + 1, b + 1] for a, b in nav["edges"]]
    lights = [pos(l[:3]) + [l[3], l[4], l[5], l[6], l[7]] for l in L["lights"]]
    markers = [[m[0]] + pos(m[1:4]) + [m[4] % 360.0] for m in L["markers"]]
    # whole-layout bounds from collision + floors
    xs, ys, zs = [], [], []
    for b in cols + floors:
        xs += [b[0] - b[3] / 2, b[0] + b[3] / 2]
        ys += [b[1] - b[4] / 2, b[1] + b[4] / 2]
        zs += [b[2] - b[5] / 2, b[2] + b[5] / 2]
    return dict(Id=L["Id"], Realm=L["Realm"], Version=1, Bounds=dict(Min=[min(xs), min(ys), min(zs)], Max=[max(xs), max(ys), max(zs)]),
                Pieces=pieces, Collision=cols, Floors=floors, Rooms=out_rooms, Gates=gates, Nav=dict(Nodes=nodes, Edges=edges),
                Lights=lights, Markers=markers)


def write_layout(t, path, src):
    lines = [f"-- Generated by roblox/tools/dungeon_to_roblox.py from {src} -- do not edit (rebuild in Blender, re-export).",
             "-- Layout format: roblox/TRIALS.md, Wave 3. Studs, +Y up, floor top at Y = 0, yaw in degrees about +Y.",
             "-- Pieces: { pieceId, x, y, z, yaw, scale? }  Collision: { cx, cy, cz, sx, sy, sz, yaw }  Floors: { cx, cy, cz, sx, sy, sz }",
             "-- Rooms[i].Boxes (addition): the room's floor as axis boxes, exact for L / cross / bent corridors (Bounds is the AABB).",
             "return {"]
    order = ["Id", "Realm", "Version", "Bounds", "Pieces", "Collision", "Floors", "Rooms", "Gates", "Nav", "Lights", "Markers"]
    for k in order:
        v = t[k]
        if k in ("Pieces", "Collision", "Floors", "Lights", "Markers"):
            body = "".join(f"\t\t{lua(x, 0, True)},\n" for x in v)
            lines.append(f"\t{k} = {{\n{body}\t}},")
        elif k == "Nav":
            nb = "".join(f"\t\t\t{lua(x, 0, True)},\n" for x in v["Nodes"])
            eb = ", ".join(lua(x, 0, True) for x in v["Edges"])
            lines.append(f"\tNav = {{\n\t\tNodes = {{\n{nb}\t\t}},\n\t\tEdges = {{ {eb} }},\n\t}},")
        elif k == "Rooms":
            body = ""
            for r in v:
                body += "\t\t{\n"
                for rk in ("Id", "Kind", "Bounds", "Center", "PlayerSpawns", "MobSpawns", "Gates", "RewardSpot", "Next", "Boxes"):
                    if r.get(rk) is None:
                        continue
                    body += f"\t\t\t{key(rk)} = {lua(r[rk], 0, True)},\n"
                body += "\t\t},\n"
            lines.append(f"\tRooms = {{\n{body}\t}},")
        elif k == "Gates":
            body = "".join(f"\t\t{lua(g, 0, True)},\n" for g in v)
            lines.append(f"\tGates = {{\n{body}\t}},")
        else:
            lines.append(f"\t{key(k)} = {lua(v, 1, True)},")
    lines.append("}")
    open(path, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")


# ====================================================================== main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--realm", default="Necropolis")
    ap.add_argument("--blend", default=None)
    ap.add_argument("--blender", default=BLENDER)
    ap.add_argument("--skip-blender", action="store_true")
    a = ap.parse_args()
    realm = a.realm
    rdir = os.path.join(REPO, "vfx", "dungeon", realm.lower())
    blend = a.blend or os.path.join(rdir, f"{realm.lower()}.blend")
    exp = os.path.join(rdir, "export")
    if not a.skip_blender:
        cmd = [a.blender, "-b", blend, "-P", os.path.join(rdir, "scripts", "export_blend.py"), "--", exp]
        r = subprocess.run(cmd, capture_output=True, text=True)
        print("\n".join(l for l in r.stdout.splitlines() if l.startswith(("kit:", "layout", "WARN", "EXPORT", "Error", "Traceback"))))
        if "EXPORT OK" not in r.stdout:
            print(r.stdout[-3000:], r.stderr[-3000:])
            sys.exit("blender export failed")
    kit = json.load(open(os.path.join(exp, "kit.json")))
    arr = np.load(os.path.join(exp, "kit.npz"))
    meshes, kit_lua = [], {}
    for pid in sorted(kit):
        P, C = arr[f"{pid}__P"], arr[f"{pid}__C"]
        Pu, Nu, Cu, F = mesh_data(P, C)
        meshes.append((pid, Pu, Nu, Cu, F))
        lo, hi = Pu.min(axis=0), Pu.max(axis=0)
        md = kit[pid]
        ent = dict(Kind=md["kind"], Cells=list(md["cells"]), Size=list(hi - lo), Offset=list((hi + lo) / 2), Tris=len(F))
        if md.get("glow"):
            ent["Glow"] = True
        if md.get("col"):
            ent["Collision"] = [box([(c[0] + c[3]) / 2, (c[1] + c[4]) / 2, (c[2] + c[5]) / 2, c[3] - c[0], c[4] - c[1], c[5] - c[2], 0.0]) for c in md["col"]]
        if md.get("lights"):
            ent["Lights"] = [pos(l[:3]) + [l[3]] + list(l[4]) + [l[5]] for l in md["lights"]]
        if md.get("children"):
            ent["Children"] = [[c[0]] + pos(c[1]) + [c[2]] for c in md["children"]]
        if md.get("floors"):
            ent["Floors"] = [box([(f[0] + f[2]) / 2, (f[1] + f[3]) / 2, f[4] / 2, f[2] - f[0], f[3] - f[1], f[4]]) for f in md["floors"]]
        kit_lua[pid] = ent
        if len(F) > 10000:
            print(f"WARN {pid}: {len(F)} triangles > 10k")
    glb = os.path.join(REPO, "vfx", "Roblox", f"Dungeon_{realm}.glb")
    write_glb(meshes, glb)
    print(f"glb: {glb} ({len(meshes)} meshes, {sum(len(m[4]) for m in meshes)} tris, {os.path.getsize(glb) // 1024} KB)")

    ddir = os.path.join(REPO, "roblox", "src", "ReplicatedStorage", "Shared", "Trials", "Dungeons")
    os.makedirs(ddir, exist_ok=True)
    src = os.path.relpath(blend, REPO).replace("\\", "/")
    kl = [f"-- Generated by roblox/tools/dungeon_to_roblox.py from {src} -- do not edit.",
          f"-- The {realm} dungeon kit: one MeshPart per piece in ReplicatedStorage.VfxMeshes.Dungeon.{realm}, named <pieceId>.",
          "-- Size / Offset (studs): Import 3D re-centres a MeshPart on its bounding box; Offset is that centre relative to",
          "-- the piece's ground-centre pivot, so set MeshPart.PivotOffset = CFrame.new(-Offset) once, then PivotTo the",
          "-- layout's CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(yaw), 0). Collision / Lights / Children / Floors are",
          "-- piece-local (same frame), for pieces the runtime places itself (gates, choice-room props). Glow = render Neon/unlit.",
          "return {"]
    for pid in sorted(kit_lua):
        kl.append(f"\t{key(pid)} = {lua(kit_lua[pid], 1, True)},")
    kl.append("}")
    open(os.path.join(ddir, f"Kit_{realm}.lua"), "w", encoding="utf-8", newline="\n").write("\n".join(kl) + "\n")

    ids = []
    for fn in sorted(os.listdir(exp)):
        if not (fn.startswith(realm + "_") and fn.endswith(".json")):
            continue
        L = json.load(open(os.path.join(exp, fn)))
        t = layout_table(L)
        unknown = sorted({p[0] for p in t["Pieces"]} - set(kit))
        if unknown:
            print(f"WARN {L['Id']}: pieces not in the kit: {unknown}")
        path = os.path.join(ddir, f"{L['Id']}.lua")
        write_layout(t, path, src)
        ids.append(L["Id"])
        print(f"layout {L['Id']}: {len(t['Pieces'])} pieces, {len(t['Collision'])} collision, {len(t['Floors'])} floors, "
              f"{len(t['Rooms'])} rooms, {len(t['Gates'])} gates, {len(t['Nav']['Nodes'])} nav nodes, {len(t['Lights'])} lights, "
              f"{len(t['Markers'])} markers, {os.path.getsize(path) // 1024} KB")
    # Index: every realm with a dump, keeping realms already listed
    idx_path = os.path.join(ddir, "Index.lua")
    realms = {}
    if os.path.exists(idx_path):
        for m in re.finditer(r"(\w+)\s*=\s*\{([^}]*)\}", open(idx_path, encoding="utf-8").read()):
            realms[m.group(1)] = re.findall(r'"([^"]+)"', m.group(2))
    realms[realm] = ids
    il = ["-- Generated by roblox/tools/dungeon_to_roblox.py -- do not edit. Layout modules per realm (siblings of this module).",
          "return {"]
    for rn in sorted(realms):
        il.append(f"\t{key(rn)} = {{ " + ", ".join(json.dumps(x) for x in realms[rn]) + " },")
    il.append("}")
    open(idx_path, "w", encoding="utf-8", newline="\n").write("\n".join(il) + "\n")
    print("lua:", ddir)


if __name__ == "__main__":
    main()
