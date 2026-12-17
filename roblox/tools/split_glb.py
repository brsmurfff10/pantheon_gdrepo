"""Split a flat effect-mesh pack (vfx/Roblox/TrialsRealm<N>Fx.glb: one root node per mesh, no skins or images)
into smaller GLBs that Studio's Import 3D takes more reliably.

    python roblox/tools/split_glb.py vfx/Roblox/TrialsRealm3Fx.glb [--max 800]

Writes <name>_a.glb, <name>_b.glb, ... next to the input (mesh names unchanged, so the kits still find them).
"""
import argparse
import json
import os
import struct
import string


def read_glb(path):
    data = open(path, "rb").read()
    magic, _version, _length = struct.unpack("<III", data[:12])
    assert magic == 0x46546C67, "not a GLB"
    off, js, binary = 12, None, b""
    while off < len(data):
        clen, ctype = struct.unpack("<II", data[off:off + 8])
        chunk = data[off + 8:off + 8 + clen]
        if ctype == 0x4E4F534A:
            js = json.loads(chunk)
        elif ctype == 0x004E4942:
            binary = chunk
        off += 8 + clen
    return js, binary


def write_glb(path, js, binary):
    jb = json.dumps(js, separators=(",", ":")).encode()
    jb += b" " * (-len(jb) % 4)
    binary += b"\0" * (-len(binary) % 4)
    total = 12 + 8 + len(jb) + 8 + len(binary)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(jb), 0x4E4F534A) + jb)
        f.write(struct.pack("<II", len(binary), 0x004E4942) + binary)


def subset(js, binary, root_nodes):
    acc_map, view_map, mesh_map, mat_map = {}, {}, {}, {}
    out = {k: v for k, v in js.items() if k not in
           ("nodes", "meshes", "accessors", "bufferViews", "buffers", "scenes", "materials")}
    out.update(nodes=[], meshes=[], accessors=[], bufferViews=[], scenes=[{"nodes": []}], scene=0)
    if "materials" in js:
        out["materials"] = []
    blob = bytearray()

    def view(i):
        if i not in view_map:
            v = dict(js["bufferViews"][i])
            raw = binary[v.get("byteOffset", 0):v.get("byteOffset", 0) + v["byteLength"]]
            blob.extend(b"\0" * (-len(blob) % 4))
            v["byteOffset"] = len(blob)
            v["buffer"] = 0
            blob.extend(raw)
            view_map[i] = len(out["bufferViews"])
            out["bufferViews"].append(v)
        return view_map[i]

    def accessor(i):
        if i not in acc_map:
            a = dict(js["accessors"][i])
            if "bufferView" in a:
                a["bufferView"] = view(a["bufferView"])
            assert "sparse" not in a, "sparse accessors not supported"
            acc_map[i] = len(out["accessors"])
            out["accessors"].append(a)
        return acc_map[i]

    def material(i):
        if i not in mat_map:
            m = js["materials"][i]
            assert not any(k.endswith("Texture") for k in json.dumps(m).split('"')), "textured materials not supported"
            mat_map[i] = len(out["materials"])
            out["materials"].append(m)
        return mat_map[i]

    def mesh(i):
        if i not in mesh_map:
            m = json.loads(json.dumps(js["meshes"][i]))
            for p in m["primitives"]:
                p["attributes"] = {k: accessor(v) for k, v in p["attributes"].items()}
                if "indices" in p:
                    p["indices"] = accessor(p["indices"])
                if "material" in p:
                    p["material"] = material(p["material"])
                assert "targets" not in p, "morph targets not supported"
            mesh_map[i] = len(out["meshes"])
            out["meshes"].append(m)
        return mesh_map[i]

    def node(i):
        n = dict(js["nodes"][i])
        assert "skin" not in n, "skinned packs not supported"
        if "mesh" in n:
            n["mesh"] = mesh(n["mesh"])
        kids = n.pop("children", None)
        idx = len(out["nodes"])
        out["nodes"].append(n)
        if kids:
            n["children"] = [node(c) for c in kids]
        return idx

    for r in root_nodes:
        out["scenes"][0]["nodes"].append(node(r))
    out["buffers"] = [{"byteLength": len(blob)}]
    return out, bytes(blob)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("glb")
    ap.add_argument("--max", type=int, default=800, help="most root nodes per part")
    args = ap.parse_args()
    js, binary = read_glb(args.glb)
    roots = js["scenes"][js.get("scene", 0)]["nodes"]
    base, _ = os.path.splitext(args.glb)
    parts = [roots[i:i + args.max] for i in range(0, len(roots), args.max)]
    for letter, chunk in zip(string.ascii_lowercase, parts):
        sub, blob = subset(js, binary, chunk)
        path = f"{base}_{letter}.glb"
        write_glb(path, sub, blob)
        print(f"{path}: {len(chunk)} meshes, {os.path.getsize(path) / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
