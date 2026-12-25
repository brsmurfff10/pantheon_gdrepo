"""Exports the Flora environment kit (vfx/flora_roblox: trees, palms, bushes, grass patches, rocks, pebbles) to Roblox.

    python -X utf8 roblox/tools/flora_to_roblox.py [--blend <file.blend>] [--blender <exe>] [--skip-blender]
                                                    [--lua-out <path>] [--max-mb 15]

  1. runs Blender headless on vfx/flora_roblox/flora_roblox.blend with vfx/flora_roblox/scripts/export_blend.py, which
     dumps every asset mesh (objects carrying a flora_id) to vfx/flora_roblox/export/ (--skip-blender reuses a dump);
  2. writes vfx/Roblox/Flora.glb: one mesh per asset, named by its id (TreeOak, PalmDate, RockBoulderSand...), no
     materials, vertex colours as COLOR_0 sRGB-encoded exactly like toon_to_roblox.write_glb (Roblox's importer reads
     COLOR_0 as sRGB), flat normals, in studs (Blender metres x 3), turned half round about Y like every Pantheon glb
     because Studio's Import 3D turns a glTF half round. Over --max-mb it splits into Flora1.glb, Flora2.glb, ...;
  3. writes FloraKit.lua (default vfx/flora_roblox/export/FloraKit.lua; it belongs in
     roblox/src/ReplicatedStorage/Shared/Online/FloraKit.lua): a frozen table
       { [id] = { Size, Offset, Radius, Kind, Tris, Biomes, Trunk? , File? } }
     Size / Offset in studs: Import 3D re-centres every MeshPart on its bounding box; Offset is that centre relative to
     the asset's ground-centre pivot, so set MeshPart.PivotOffset = CFrame.new(-Offset) once, then PivotTo the ground
     point. Radius = footprint radius (max horizontal reach from the pivot). Trunk (trees only) = trunk radius at the
     ground, for a collision cylinder. File is present only when the kit was split over several glbs.

Axes: Blender (x, y, z) metres -> Roblox (3x, 3z, -3y) studs. Numbers are rounded to 0.01.
"""
import argparse
import json
import os
import struct
import subprocess
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dungeon_to_roblox import key, mesh_data, num  # noqa: E402  (same flat-normal dedup + Lua number format)

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BLENDER = r"C:\corsairgarbage\C\Program Files (x86)\Steam\steamapps\common\Blender\blender.exe"
KIT = os.path.join(REPO, "vfx", "flora_roblox")


def write_glb(meshes, path):
    """meshes: [(name, P, N, C linear, F)] in Roblox axes; written turned half round about Y (Import 3D turns it back).
    Mirrors toon_to_roblox.write_glb / dungeon_to_roblox.write_glb."""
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
    gj = {"asset": {"version": "2.0", "generator": "pantheon flora_to_roblox.py"}, "scene": 0,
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


def read_glb(path):
    """Tiny glb reader (verification): [(mesh name, vertex count, triangle count, has COLOR_0)]."""
    data = open(path, "rb").read()
    magic, ver, length = struct.unpack_from("<4sII", data, 0)
    assert magic == b"glTF" and ver == 2 and length == len(data), "bad glb header"
    jl, jt = struct.unpack_from("<I4s", data, 12)
    assert jt == b"JSON"
    gj = json.loads(data[20:20 + jl])
    bl, bt = struct.unpack_from("<I4s", data, 20 + jl)
    assert bt == b"BIN\x00" and bl == gj["buffers"][0]["byteLength"]
    out = []
    for m in gj["meshes"]:
        pr = m["primitives"][0]
        acc = gj["accessors"]
        idx = acc[pr["indices"]]
        view = gj["bufferViews"][idx["bufferView"]]
        assert view["byteOffset"] + view["byteLength"] <= bl
        out.append((m["name"], acc[pr["attributes"]["POSITION"]]["count"], idx["count"] // 3, "COLOR_0" in pr["attributes"]))
    return out


def vec(v):
    return "Vector3.new(" + ", ".join(num(x) for x in v) + ")"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blend", default=os.path.join(KIT, "flora_roblox.blend"))
    ap.add_argument("--blender", default=BLENDER)
    ap.add_argument("--skip-blender", action="store_true")
    ap.add_argument("--lua-out", default=os.path.join(KIT, "export", "FloraKit.lua"))
    ap.add_argument("--max-mb", type=float, default=15.0)
    a = ap.parse_args()
    exp = os.path.join(KIT, "export")
    if not a.skip_blender:
        cmd = [a.blender, "-b", a.blend, "-P", os.path.join(KIT, "scripts", "export_blend.py"), "--", exp]
        r = subprocess.run(cmd, capture_output=True, text=True)
        print("\n".join(l for l in r.stdout.splitlines() if l.startswith(("flora:", "WARN", "EXPORT", "Error", "Traceback"))))
        if "EXPORT OK" not in r.stdout:
            print(r.stdout[-3000:], r.stderr[-3000:])
            sys.exit("blender export failed")
    meta = json.load(open(os.path.join(exp, "flora.json")))
    arr = np.load(os.path.join(exp, "flora.npz"))
    ids = sorted(meta, key=lambda k: meta[k]["order"])
    meshes, kit = [], {}
    for aid in ids:
        P, C = arr[f"{aid}__P"], arr[f"{aid}__C"]
        Pu, Nu, Cu, F = mesh_data(P, C)
        meshes.append((aid, Pu, Nu, Cu, F))
        lo, hi = Pu.min(axis=0), Pu.max(axis=0)
        md = meta[aid]
        ent = dict(Size=list(hi - lo), Offset=list((hi + lo) / 2), Radius=float(np.sqrt(Pu[:, 0] ** 2 + Pu[:, 2] ** 2).max()),
                   Kind=md["kind"], Tris=len(F), Biomes=md["biomes"])
        if md["kind"] == "Tree" and md.get("trunk"):
            ent["Trunk"] = md["trunk"] * 3.0
        kit[aid] = ent
    # one glb unless it would be too big for a comfortable Studio import
    est = sum(len(m[1]) * 40 + m[4].size * 4 for m in meshes)
    parts = max(1, int(np.ceil(est / (a.max_mb * 1024 * 1024))))
    groups = [meshes[i::parts] for i in range(parts)] if parts > 1 else [meshes]
    paths = []
    for gi, grp in enumerate(groups):
        name = "Flora" if parts == 1 else f"Flora{gi + 1}"
        path = os.path.join(REPO, "vfx", "Roblox", f"{name}.glb")
        write_glb(grp, path)
        paths.append(path)
        if parts > 1:
            for m in grp:
                kit[m[0]]["File"] = name
        print(f"glb: {path} ({len(grp)} meshes, {sum(len(m[4]) for m in grp)} tris, {os.path.getsize(path) / 1024 / 1024:.2f} MB)")
    # verify by reading the glb(s) back
    print("\nverify (re-read):")
    seen = 0
    for path in paths:
        for name, nv, nt, has_col in read_glb(path):
            seen += 1
            assert has_col and nt == kit[name]["Tris"], name
            print(f"  {name:18s} {kit[name]['Kind']:7s} tris {nt:5d}  verts {nv:5d}  size {' x '.join(num(x) for x in kit[name]['Size'])} studs")
    assert seen == len(kit)
    print(f"  {seen} meshes OK")
    # FloraKit.lua
    lines = ["-- Generated by roblox/tools/flora_to_roblox.py from vfx/flora_roblox/flora_roblox.blend -- do not edit.",
             "-- The Flora environment kit: one MeshPart per asset in the imported Flora glb, named <id>. Studs.",
             "-- Size / Offset: Import 3D re-centres a MeshPart on its bounding box; Offset is that centre relative to the",
             "-- asset's ground-centre pivot, so set MeshPart.PivotOffset = CFrame.new(-Offset) once, then PivotTo the ground point",
             "-- (any yaw). Radius = footprint radius from the pivot. Trunk (trees) = trunk radius at the ground (collision).",
             "-- Kind: Tree | Bush | Grass | Rock | Pebbles. Biomes: Temperate | Mediterranean | Desert | Snow | Dead.",
             "local Kit = {"]
    for aid in ids:
        e = kit[aid]
        parts_s = [f"Size = {vec(e['Size'])}", f"Offset = {vec(e['Offset'])}", f"Radius = {num(e['Radius'])}",
                   f"Kind = \"{e['Kind']}\"", f"Tris = {e['Tris']}", "Biomes = { " + ", ".join(f'"{b}"' for b in e["Biomes"]) + " }"]
        if "Trunk" in e:
            parts_s.append(f"Trunk = {num(e['Trunk'])}")
        if "File" in e:
            parts_s.append(f"File = \"{e['File']}\"")
        lines.append(f"\t{key(aid)} = {{ " + ", ".join(parts_s) + " },")
    lines += ["}", "for _, entry in Kit do", "\ttable.freeze(entry.Biomes)", "\ttable.freeze(entry)", "end",
              "return table.freeze(Kit)"]
    assert "roblox" + os.sep + "src" not in os.path.abspath(a.lua_out) or "--lua-out" in sys.argv
    os.makedirs(os.path.dirname(os.path.abspath(a.lua_out)), exist_ok=True)
    open(a.lua_out, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    print("lua:", a.lua_out)


if __name__ == "__main__":
    main()
