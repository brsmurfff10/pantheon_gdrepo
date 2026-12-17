"""Regenerates the Roblox definition modules from the Godot data (the reverse of defs_to_json.py).

Usage: python json_to_defs.py <pantheon/data> <roblox/src>

Writes ReplicatedStorage/Shared/AbilityDefinitions.lua and ChampionDefinitions.lua. The header comments
and the load-time code (DEFAULTS, freezing, validation) of the existing modules are kept; only the data
tables between them are replaced.

Values: [r, g, b] under a colour key (Color, Body, Trim, Accent, *Color) -> Color3.fromRGB; [x, y] under
Offset -> Vector2.new. Everything else is written as plain Luau literals.
"""

import json
import os
import re
import sys

COLOR_KEYS = {"Color", "Body", "Trim", "Accent"}
VECTOR2_KEYS = {"Offset"}
IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def is_color(key, value):
    return (
        (key in COLOR_KEYS or (key or "").endswith("Color"))
        and isinstance(value, list)
        and len(value) == 3
        and all(isinstance(v, (int, float)) for v in value)
    )


def num(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    r = repr(float(v))
    return r[:-2] if r.endswith(".0") else r


def lua(value, key=None, indent=1):
    pad = "\t" * indent
    if value is None:
        return "nil"
    if isinstance(value, bool) or isinstance(value, (int, float)):
        return num(value)
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if is_color(key, value):
        return "Color3.fromRGB(%s)" % ", ".join(str(int(round(v))) for v in value)
    if key in VECTOR2_KEYS and isinstance(value, list) and len(value) == 2:
        return "Vector2.new(%s, %s)" % (num(value[0]), num(value[1]))
    if isinstance(value, list):
        if not value:
            return "{}"
        items = [lua(v, key, indent + 1) for v in value]
        one = "{ " + ", ".join(items) + " }"
        if len(one) <= 100 and "\n" not in one:
            return one
        return "{\n" + "".join(f"{pad}\t{i},\n" for i in items) + pad + "}"
    if isinstance(value, dict):
        if not value:
            return "{}"
        parts = []
        for k, v in value.items():
            name = k if IDENT.match(k) else "[%s]" % json.dumps(k)
            parts.append(f"{name} = {lua(v, k, indent + 1)}")
        one = "{ " + ", ".join(parts) + " }"
        if len(one) <= 100 and "\n" not in one:
            return one
        return "{\n" + "".join(f"{pad}\t{p},\n" for p in parts) + pad + "}"
    raise TypeError(type(value))


def table_body(defs, drop):
    out = []
    for id_, d in defs.items():
        d = {k: v for k, v in d.items() if k not in drop}
        out.append(f"\t{id_} = {lua(d, None, 1)},\n")
    return "".join(out)


def splice(path, start_marker, end_marker, body):
    text = open(path, encoding="utf-8").read()
    a = text.index(start_marker)
    b = text.index(end_marker, a)
    new = text[:a] + start_marker + "\n" + body + text[b:]
    open(path, "w", encoding="utf-8", newline="\n").write(new)


def main(data_dir, src_dir):
    shared = os.path.join(src_dir, "ReplicatedStorage", "Shared")
    abilities = json.load(open(os.path.join(data_dir, "abilities.json"), encoding="utf-8"))
    champions = json.load(open(os.path.join(data_dir, "champions.json"), encoding="utf-8"))
    # Id is set at load; Playable defaults to true at load.
    splice(os.path.join(shared, "AbilityDefinitions.lua"), "local definitions = {", "\n}\n\nlocal function deepFreeze",
           table_body(abilities, {"Id"}))
    for c in champions.values():
        if c.get("Playable") is True:
            c.pop("Playable")
    splice(os.path.join(shared, "ChampionDefinitions.lua"), "local champions = {", "\n}\n\nfor id, champion",
           table_body(champions, {"Id"}))
    print(f"{len(abilities)} abilities, {len(champions)} champions")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
