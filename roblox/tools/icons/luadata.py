"""Light regex readers for the Roblox data modules the icon painter needs (no full Luau parser).

Reads top-level entries of a `local <name> = {` table: each entry `\tKey = {` ... `\t},` at one tab.
"""

import os
import re

ROBLOX = os.path.normpath(os.path.join(os.path.dirname(__file__), "..", ".."))
SHARED = os.path.join(ROBLOX, "src", "ReplicatedStorage", "Shared")

RGB = re.compile(r"Color3\.fromRGB\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)")


def _read(*parts):
    with open(os.path.join(SHARED, *parts), encoding="utf-8") as f:
        return f.read()


def _entries(text, marker, indent="\t"):
    """Yields (key, body) for each `<indent>Key = {` ... `<indent>},` block after marker."""
    start = text.index(marker)
    pat = re.compile(r"^" + indent + r"(\[?\"?)([A-Za-z_][A-Za-z0-9_]*)\"?\]?\s*=\s*\{", re.M)
    pos = start
    while True:
        m = pat.search(text, pos)
        if not m:
            return
        end = re.compile(r"^" + indent + r"\},?\s*$", re.M).search(text, m.end())
        if not end:
            return
        yield m.group(2), text[m.end():end.start()]
        pos = end.end()
        # stop at end of the outer table
        nxt = text.find("\n}", pos)
        nxt_entry = pat.search(text, pos)
        if nxt_entry is None or (nxt != -1 and nxt < nxt_entry.start()):
            return


def _field(body, name, depth="\t\t"):
    m = re.search(r"^" + depth + name + r"\s*=\s*(.+?),?\s*$", body, re.M)
    return m.group(1) if m else None


def _str(v):
    if v is None:
        return None
    m = re.match(r'"((?:[^"\\]|\\.)*)"', v)
    return m.group(1) if m else v


def _rgb(v):
    if not v:
        return None
    m = RGB.search(v)
    return tuple(int(x) for x in m.groups()) if m else None


def abilities():
    text = _read("AbilityDefinitions.lua")
    out = {}
    for key, body in _entries(text, "local definitions ="):
        out[key] = {
            "Id": key,
            "DisplayName": _str(_field(body, "DisplayName")) or key,
            "Description": _str(_field(body, "Description")) or "",
            "Targeting": (_field(body, "Targeting") or "").split(".")[-1],
            "Color": _rgb(_field(body, "Color")),
            "Fields": sorted(set(re.findall(r"^\t\t([A-Z][A-Za-z]*)\s*=", body, re.M))),
        }
    return out


def champions():
    text = _read("ChampionDefinitions.lua")
    out = {}
    for key, body in _entries(text, "local champions ="):
        app = {}
        for part in ("Body", "Trim", "Accent"):
            app[part] = _rgb(_field(body, part, "\t\t\t"))
        abil = dict(re.findall(r"^\t\t\t(Primary|Secondary|Q|E|R|Space)\s*=\s*\"(\w+)\"", body, re.M))
        out[key] = {
            "Id": key,
            "DisplayName": _str(_field(body, "DisplayName")) or key,
            "Title": _str(_field(body, "Title")) or "",
            "Role": _str(_field(body, "Role")) or "",
            "Playable": "Playable = false" not in body,
            "Appearance": app,
            "Monogram": _str(_field(body, "Monogram", "\t\t\t")) or key[0],
            "Abilities": abil,
        }
    return out
