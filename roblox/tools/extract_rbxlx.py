"""Extracts every script from a Roblox .rbxlx place into a folder tree mirroring the game tree,
plus a JSON dump of the solid geometry (parts) in the Arena, Lobby and Practice maps.

Usage: python extract_rbxlx.py MythArena.rbxlx <out_dir>   (an Explorer selection .rbxmx works too)

Scripts land at <out_dir>/src/<Service>/<Folder>/.../<Name><suffix>.lua, using Rojo's naming:
<Name>.server.lua (Script), <Name>.client.lua (LocalScript) or <Name>.lua (ModuleScript). A script
with children that are scripts becomes a folder holding init<suffix>.lua.
"""

import json
import os
import re
import sys
import xml.etree.ElementTree as ET

SCRIPT_KINDS = {"Script": ".server", "LocalScript": ".client", "ModuleScript": ""}
SERVICES = {
    "ServerScriptService", "ReplicatedStorage", "ReplicatedFirst", "StarterPlayer", "StarterGui",
    "ServerStorage", "Workspace", "StarterPack", "Lighting", "SoundService",
}
MAPS = {"Arena", "Lobby", "Practice"}
PART_CLASSES = {"Part", "WedgePart", "CornerWedgePart", "TrussPart", "MeshPart", "UnionOperation", "SpawnLocation"}


def props_of(item):
    props = item.find("Properties")
    return props if props is not None else ET.Element("Properties")


def prop(item, name):
    for child in props_of(item):
        if child.get("name") == name:
            return child
    return None


def name_of(item):
    node = prop(item, "Name")
    return node.text if node is not None and node.text else item.get("class")


def safe(name):
    return re.sub(r'[<>:"/\\|?*]', "_", name).strip() or "_"


def children(item):
    return [c for c in item if c.tag == "Item"]


def has_script_below(item):
    return any(c.get("class") in SCRIPT_KINDS or has_script_below(c) for c in children(item))


def write_scripts(item, folder, stats):
    for child in children(item):
        cls = child.get("class")
        name = safe(name_of(child))
        if cls in SCRIPT_KINDS:
            source = prop(child, "Source")
            text = (source.text or "") if source is not None else ""
            kind = SCRIPT_KINDS[cls]
            if has_script_below(child):
                sub = os.path.join(folder, name)
                os.makedirs(sub, exist_ok=True)
                path = os.path.join(sub, f"init{kind}.lua")
                write_scripts(child, sub, stats)
            else:
                os.makedirs(folder, exist_ok=True)
                path = os.path.join(folder, f"{name}{kind}.lua")
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                f.write(text.replace("\r\n", "\n"))
            stats["scripts"] += 1
            stats["bytes"] += len(text)
        elif has_script_below(child):
            write_scripts(child, os.path.join(folder, name), stats)


def vec(node, keys):
    return [float(node.find(k).text) for k in keys] if node is not None else None


def collect_parts(item, path, out):
    for child in children(item):
        cls = child.get("class")
        name = name_of(child)
        here = f"{path}/{name}"
        if cls in PART_CLASSES:
            cf = prop(child, "CFrame")
            size = prop(child, "size")
            if size is None:
                size = prop(child, "Size")
            color = prop(child, "Color3uint8")
            material = prop(child, "Material")
            anchored = prop(child, "Anchored")
            collide = prop(child, "CanCollide")
            transparency = prop(child, "Transparency")
            entry = {
                "path": here,
                "class": cls,
                "position": vec(cf, ["X", "Y", "Z"]),
                "rotation": vec(cf, ["R00", "R01", "R02", "R10", "R11", "R12", "R20", "R21", "R22"]),
                "size": vec(size, ["X", "Y", "Z"]),
                "anchored": anchored is not None and anchored.text == "true",
                "canCollide": collide is None or collide.text == "true",
                "transparency": float(transparency.text) if transparency is not None else 0.0,
                "material": int(material.text) if material is not None else None,
            }
            if color is not None and color.text:
                rgb = int(color.text)
                entry["color"] = [(rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255]
            shape = prop(child, "shape")
            if shape is not None:
                entry["shape"] = int(shape.text)
            out.append(entry)
        collect_parts(child, here, out)


def main():
    place, out_dir = sys.argv[1], sys.argv[2]
    root = ET.parse(place).getroot()
    stats = {"scripts": 0, "bytes": 0}
    maps = {}
    # A place (.rbxlx) has services at the top; a selection saved from the Explorer (.rbxmx) has the
    # selected instances, named after the services they came from.
    for service in children(root):
        cls = service.get("class")
        top = cls if cls in SERVICES else name_of(service)
        if top not in SERVICES:
            continue
        write_scripts(service, os.path.join(out_dir, "src", top), stats)
        if top == "Workspace":
            for child in children(service):
                if name_of(child) in MAPS:
                    parts = []
                    collect_parts(child, name_of(child), parts)
                    maps[name_of(child)] = parts
    os.makedirs(os.path.join(out_dir, "maps"), exist_ok=True)
    for name, parts in maps.items():
        with open(os.path.join(out_dir, "maps", f"{name}.parts.json"), "w", encoding="utf-8") as f:
            json.dump(parts, f, indent=1)
    print(f"{stats['scripts']} scripts, {stats['bytes']} bytes; maps: "
          + ", ".join(f"{k} ({len(v)} parts)" for k, v in maps.items()))


if __name__ == "__main__":
    main()
