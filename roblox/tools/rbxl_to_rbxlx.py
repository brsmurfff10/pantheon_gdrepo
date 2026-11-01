"""Converts a binary Roblox place (.rbxl) into a minimal XML place (.rbxlx) that extract_rbxlx.py reads.

Only the properties the extractor needs are carried over: Name, Source, and the geometry of parts
(CFrame, Size, Color3uint8, Material, Anchored, CanCollide, Transparency, shape). Everything else in
the binary file is skipped.

Usage: python rbxl_to_rbxlx.py MythArena.rbxl MythArena.rbxlx
Needs: pip install lz4 zstandard

Binary format reference: https://dom.rojo.space/binary.html
"""

import io
import struct
import sys
import xml.etree.ElementTree as ET

import lz4.block
import zstandard

WANTED = {"Name", "Source", "CFrame", "Size", "size", "Color3uint8", "Material", "Anchored", "CanCollide", "Transparency", "shape"}
ZSTD_MAGIC = b"\x28\xb5\x2f\xfd"


def read_chunks(data: bytes):
    assert data[:8] == b"<roblox!", "not a binary Roblox file"
    pos = 32
    while pos < len(data):
        name = data[pos:pos + 4]
        compressed, uncompressed, _ = struct.unpack_from("<III", data, pos + 4)
        pos += 16
        if compressed == 0:
            body = data[pos:pos + uncompressed]
            pos += uncompressed
        else:
            raw = data[pos:pos + compressed]
            pos += compressed
            if raw[:4] == ZSTD_MAGIC:
                body = zstandard.ZstdDecompressor().decompress(raw, max_output_size=uncompressed)
            else:
                body = lz4.block.decompress(raw, uncompressed_size=uncompressed)
        yield name, body
        if name == b"END\0":
            break


class Reader:
    def __init__(self, body: bytes):
        self.s = io.BytesIO(body)

    def u8(self):
        return self.s.read(1)[0]

    def u32(self):
        return struct.unpack("<I", self.s.read(4))[0]

    def string(self):
        return self.s.read(self.u32())

    def interleaved(self, count, width=4):
        raw = self.s.read(count * width)
        values = []
        for i in range(count):
            v = 0
            for b in range(width):
                v = (v << 8) | raw[b * count + i]
            values.append(v)
        return values

    def ints(self, count):
        return [(v >> 1) ^ -(v & 1) for v in self.interleaved(count)]

    def floats(self, count):
        out = []
        for v in self.interleaved(count):
            bits = ((v >> 1) | ((v & 1) << 31)) & 0xFFFFFFFF
            out.append(struct.unpack("<f", struct.pack("<I", bits))[0])
        return out

    def referents(self, count):
        out, acc = [], 0
        for v in self.ints(count):
            acc += v
            out.append(acc)
        return out


AXES = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (-1, 0, 0), (0, -1, 0), (0, 0, -1)]


def special_rotation(rid):
    v = rid - 1
    r, u = AXES[v // 6], AXES[v % 6]
    b = (r[1] * u[2] - r[2] * u[1], r[2] * u[0] - r[0] * u[2], r[0] * u[1] - r[1] * u[0])
    # row-major R00..R22, columns are Right, Up, Back
    return [r[0], u[0], b[0], r[1], u[1], b[1], r[2], u[2], b[2]]


def parse_prop(r: Reader, type_id: int, n: int):
    if type_id == 0x01:  # String / ProtectedString
        return [r.string().decode("utf-8", "replace") for _ in range(n)]
    if type_id == 0x02:  # Bool
        return [r.u8() != 0 for _ in range(n)]
    if type_id == 0x03:  # Int32
        return r.ints(n)
    if type_id == 0x04:  # Float32
        return r.floats(n)
    if type_id == 0x0E:  # Vector3
        xs, ys, zs = r.floats(n), r.floats(n), r.floats(n)
        return list(zip(xs, ys, zs))
    if type_id == 0x10:  # CFrame
        rotations = []
        for _ in range(n):
            rid = r.u8()
            if rid == 0:
                rotations.append(list(struct.unpack("<9f", r.s.read(36))))
            else:
                rotations.append(special_rotation(rid))
        xs, ys, zs = r.floats(n), r.floats(n), r.floats(n)
        return [(rot, (x, y, z)) for rot, x, y, z in zip(rotations, xs, ys, zs)]
    if type_id == 0x12:  # Enum
        return r.interleaved(n)
    if type_id == 0x1A:  # Color3uint8
        raw = r.s.read(n * 3)
        return [(raw[i], raw[n + i], raw[2 * n + i]) for i in range(n)]
    return None


def main():
    source, target = sys.argv[1], sys.argv[2]
    with open(source, "rb") as f:
        data = f.read()

    classes = {}  # class id -> (class name, [referents])
    props = {}  # referent -> {name: (type, value)}
    parents = {}
    for name, body in read_chunks(data):
        r = Reader(body)
        if name == b"INST":
            class_id = r.u32()
            class_name = r.string().decode()
            r.u8()  # object format
            count = r.u32()
            classes[class_id] = (class_name, r.referents(count))
        elif name == b"PROP":
            class_id = r.u32()
            prop_name = r.string().decode()
            type_id = r.u8()
            if prop_name not in WANTED or class_id not in classes:
                continue
            refs = classes[class_id][1]
            values = parse_prop(r, type_id, len(refs))
            if values is None:
                continue
            for ref, value in zip(refs, values):
                props.setdefault(ref, {})[prop_name] = (type_id, value)
        elif name == b"PRNT":
            r.u8()
            count = r.u32()
            child_refs = r.referents(count)
            parent_refs = r.referents(count)
            parents.update(zip(child_refs, parent_refs))

    class_of = {ref: cname for cname, refs in classes.values() for ref in refs}
    root = ET.Element("roblox", version="4")
    items = {}
    for ref in class_of:
        items[ref] = ET.Element("Item", {"class": class_of[ref], "referent": f"RBX{ref}"})
        p = ET.SubElement(items[ref], "Properties")
        for prop_name, (type_id, value) in props.get(ref, {}).items():
            if type_id == 0x01:
                tag = "ProtectedString" if prop_name == "Source" else "string"
                ET.SubElement(p, tag, name=prop_name).text = value
            elif type_id == 0x02:
                ET.SubElement(p, "bool", name=prop_name).text = "true" if value else "false"
            elif type_id in (0x03, 0x12):
                ET.SubElement(p, "token" if type_id == 0x12 else "int", name=prop_name).text = str(value)
            elif type_id == 0x04:
                ET.SubElement(p, "float", name=prop_name).text = repr(value)
            elif type_id == 0x0E:
                v = ET.SubElement(p, "Vector3", name=prop_name)
                for k, x in zip("XYZ", value):
                    ET.SubElement(v, k).text = repr(x)
            elif type_id == 0x10:
                rot, pos = value
                c = ET.SubElement(p, "CoordinateFrame", name=prop_name)
                for k, x in zip(["X", "Y", "Z"], pos):
                    ET.SubElement(c, k).text = repr(x)
                for k, x in zip(["R00", "R01", "R02", "R10", "R11", "R12", "R20", "R21", "R22"], rot):
                    ET.SubElement(c, k).text = repr(float(x))
            elif type_id == 0x1A:
                rr, gg, bb = value
                ET.SubElement(p, "Color3uint8", name=prop_name).text = str(0xFF000000 | rr << 16 | gg << 8 | bb)
    for ref, item in items.items():
        parent = parents.get(ref, -1)
        (items[parent] if parent in items else root).append(item)

    ET.ElementTree(root).write(target, encoding="utf-8", xml_declaration=False)
    print(f"{len(items)} instances, {sum(1 for c in class_of.values() if c.endswith('Script'))} scripts -> {target}")


if __name__ == "__main__":
    main()
