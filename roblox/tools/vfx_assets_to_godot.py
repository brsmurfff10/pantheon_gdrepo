"""Converts the Roblox build's effect meshes and sprites for the Godot port.

    python vfx_assets_to_godot.py <repo root>

Meshes -> pantheon/data/vfx/<Prefix>.json: {Name: {"V": [x,y,z,...], "T": [i,j,k,...] (0-based)}}, in
Roblox axes (x right, y up, -z forward, studs), which are also Godot's. Triangles are counter-clockwise
from the front, as both sources store them (the Godot builder reverses them for its clockwise convention).
  * Luau mesh tables (VexMeshes, LioraMeshes, KorrinMeshes, ThessaMeshes, MarenMeshes, NyxDaggerMeshes):
    already Roblox axes.
  * Toon .glb files (MammonToonMeshes, PlutusToonMeshes, MarenWaveMeshes): their exporters wrote Roblox
    axes turned half round about Y (to cancel Studio's Import 3D half turn), so x and z are negated back.
    Each mesh is centred on its own origin; its O offset lives in the champion's Luau offsets module.

Sprites -> pantheon/assets/fx/*.png and pantheon/data/vfx/textures.json (Roblox asset id -> res:// path).
The Roblox ids were uploads of the sprites in vfx/ (poe, Maren/textures, Nyx/banded, Nyx/nightfall); the
generic trail strip had no source in the repo and is generated here.
"""

import json
import os
import shutil
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from defs_to_json import parse, table_after  # noqa: E402

LUA_LIBRARIES = {
    "VexFx_": ["vfx/Vex/VexMeshes.lua"],
    "LioraFx_": ["vfx/Liora/LioraMeshes.lua"],
    "KorrinFx_": ["vfx/Korrin/KorrinMeshes.lua"],
    "ThessaFx_": ["vfx/Thessa/ThessaMeshes.lua"],
    "NyxFx_": ["vfx/Nyx/dagger3d/NyxDaggerMeshes.lua"],
    "MarenFx_": [f"roblox/src/StarterPlayer/StarterPlayerScripts/Controllers/MarenMeshes/Part{i}.module.lua" for i in range(1, 6)],
}
GLB_LIBRARIES = {
    "MamFx_": ["vfx/MammonToonMeshes.glb"],
    "PlcFx_": ["vfx/PlutusToonMeshes.glb"],
    "MarenFx_": ["vfx/MarenWaveMeshes.glb"],
}
TEXTURES = {
    "110902944443310": ("spark.png", "vfx/Nyx/poe/poe_spark.png"),
    "130671782879476": ("flare.png", "vfx/Nyx/poe/poe_flare.png"),
    "103756160072557": ("shockwave.png", "vfx/Nyx/poe/poe_shockwave.png"),
    "85978123583046": ("smoke_4x4.png", "vfx/Nyx/poe/poe_smoke_4x4.png"),
    "89098456622187": ("wisp_4x4.png", "vfx/Nyx/poe/poe_energy_wisp_4x4.png"),
    "112649324719448": ("strands.png", "vfx/Nyx/poe/poe_beam_strands.png"),
    "107282696611538": ("mote.png", "vfx/Nyx/banded/nyx_dot.png"),
    "118736531110491": ("shard.png", "vfx/Nyx/banded/nyx_shard.png"),
    "133070052878787": ("sliver.png", "vfx/Nyx/banded/nyx_sliver.png"),
    "104498315622659": ("bubble.png", "vfx/Maren/textures/bubble.png"),
    "111795129603891": ("glow.png", "vfx/Maren/textures/glow.png"),
    "134389549587360": ("shock.png", "vfx/Maren/textures/shock.png"),
    "137692909234871": ("caustic.png", "vfx/Maren/textures/caustic.png"),
    "139144218791860": ("streak.png", "vfx/Maren/textures/streak.png"),
    "139504827476109": ("sparkle.png", "vfx/Maren/textures/sparkle.png"),
    "120009489169857": ("fog_4x4.png", None),  # assembled from Nyx/nightfall/fog_frames
    "79626073838039": ("trail.png", None),  # generated
}


def lua_meshes(path):
    text = open(path, encoding="utf-8").read()
    meshes = parse(table_after(text, "return"))
    out = {}
    for name, data in meshes.items():
        out[name] = {"V": [float(v) for v in data["V"]], "T": [int(i) - 1 for i in data["T"]]}
    return out


def _accessor(gltf, binary, index):
    accessor = gltf["accessors"][index]
    view = gltf["bufferViews"][accessor["bufferView"]]
    offset = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    count = accessor["count"]
    components = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[accessor["type"]]
    fmt = {5126: "f", 5125: "I", 5123: "H", 5121: "B"}[accessor["componentType"]]
    size = struct.calcsize(fmt)
    stride = view.get("byteStride", size * components)
    values = []
    for i in range(count):
        values.extend(struct.unpack_from("<" + fmt * components, binary, offset + i * stride))
    return values


def _quat_rotate(q, v):
    x, y, z, w = q
    vx, vy, vz = v
    # v' = v + 2w(q x v) + 2 q x (q x v)
    cx, cy, cz = y * vz - z * vy, z * vx - x * vz, x * vy - y * vx
    cx2, cy2, cz2 = y * cz - z * cy, z * cx - x * cz, x * cy - y * cx
    return (vx + 2 * (w * cx + cx2), vy + 2 * (w * cy + cy2), vz + 2 * (w * cz + cz2))


def glb_meshes(path):
    data = open(path, "rb").read()
    assert data[:4] == b"glTF", path
    pos = 12
    gltf, binary = None, b""
    while pos < len(data):
        length, kind = struct.unpack_from("<I4s", data, pos)
        chunk = data[pos + 8:pos + 8 + length]
        if kind == b"JSON":
            gltf = json.loads(chunk)
        elif kind == b"BIN\0":
            binary = chunk
        pos += 8 + length
    out = {}
    for node in gltf["nodes"]:
        if "mesh" not in node:
            continue
        mesh = gltf["meshes"][node["mesh"]]
        name = node.get("name") or mesh.get("name")
        t = node.get("translation", [0, 0, 0])
        r = node.get("rotation", [0, 0, 0, 1])
        s = node.get("scale", [1, 1, 1])
        verts, tris = [], []
        for primitive in mesh["primitives"]:
            base = len(verts) // 3
            p = _accessor(gltf, binary, primitive["attributes"]["POSITION"])
            for i in range(0, len(p), 3):
                v = _quat_rotate(r, (p[i] * s[0], p[i + 1] * s[1], p[i + 2] * s[2]))
                v = (v[0] + t[0], v[1] + t[1], v[2] + t[2])
                verts.extend((-v[0], v[1], -v[2]))  # undo the exporter's half turn
            if "indices" in primitive:
                tris.extend(base + i for i in _accessor(gltf, binary, primitive["indices"]))
            else:
                tris.extend(range(base, base + len(p) // 3))
        out[name] = {"V": [round(v, 5) for v in verts], "T": tris}
    return out


def strip_prefix(meshes, prefix):
    return {(k[len(prefix):] if k.startswith(prefix) else k): v for k, v in meshes.items()}


def make_textures(repo, out_dir, data_dir):
    from PIL import Image, ImageDraw, ImageFilter

    os.makedirs(out_dir, exist_ok=True)
    mapping = {}
    for asset_id, (name, source) in TEXTURES.items():
        target = os.path.join(out_dir, name)
        if source:
            shutil.copyfile(os.path.join(repo, source), target)
        elif name == "fog_4x4.png":
            frames = [Image.open(os.path.join(repo, f"vfx/Nyx/nightfall/fog_frames/fog_{i:02d}.png")).convert("RGBA") for i in range(16)]
            w, h = frames[0].size
            sheet = Image.new("RGBA", (w * 4, h * 4))
            for i, frame in enumerate(frames):
                sheet.paste(frame, ((i % 4) * w, (i // 4) * h))
            sheet.save(target)
        elif name == "trail.png":
            # a soft strip: bright core along its length, fading to the edges and toward its tail
            w, h = 256, 64
            img = Image.new("RGBA", (w, h), (255, 255, 255, 0))
            px = img.load()
            for x in range(w):
                for y in range(h):
                    across = 1 - abs(y - (h - 1) / 2) / ((h - 1) / 2)
                    along = 1 - x / (w - 1) * 0.35
                    px[x, y] = (255, 255, 255, int(255 * (across ** 1.6) * along))
            img.save(target)
        mapping[asset_id] = "res://assets/fx/" + name
    with open(os.path.join(data_dir, "textures.json"), "w", encoding="utf-8") as f:
        json.dump(mapping, f, indent="\t")
    return mapping


def main():
    repo = sys.argv[1]
    data_dir = os.path.join(repo, "pantheon", "data", "vfx")
    os.makedirs(data_dir, exist_ok=True)
    libraries = {}
    for prefix, paths in LUA_LIBRARIES.items():
        for path in paths:
            libraries.setdefault(prefix, {}).update(lua_meshes(os.path.join(repo, path)))
    for prefix, paths in GLB_LIBRARIES.items():
        for path in paths:
            libraries.setdefault(prefix, {}).update(strip_prefix(glb_meshes(os.path.join(repo, path)), prefix))
    for prefix, meshes in libraries.items():
        with open(os.path.join(data_dir, prefix.rstrip("_") + ".json"), "w", encoding="utf-8") as f:
            json.dump(meshes, f, separators=(",", ":"))
        tris = sum(len(m["T"]) // 3 for m in meshes.values())
        print(f"{prefix:10} {len(meshes):4} meshes {tris:7} triangles")
    mapping = make_textures(repo, os.path.join(repo, "pantheon", "assets", "fx"), data_dir)
    print(f"{len(mapping)} textures")


if __name__ == "__main__":
    main()
