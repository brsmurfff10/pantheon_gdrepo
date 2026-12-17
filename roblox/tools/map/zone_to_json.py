"""Runs a Shared/Online/Zones/<Id>.lua module under the standalone Luau CLI and returns its data as Python objects.

Zone modules are code (helpers, loops, a seeded Random), so they are evaluated, not parsed: zone_dump.luau stubs the
few Roblox globals they use (Vector3, Color3, Random) and writes JSON. Vector3 -> [x, y, z], Color3 -> [r, g, b] (0-255).

The Luau CLI (luau.exe from https://github.com/luau-lang/luau/releases) is found from, in order: --luau, the LUAU
environment variable, `luau` / `luau.exe` on PATH, roblox/tools/map/bin/luau(.exe).

    python zone_to_json.py Outskirts            # prints the JSON
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROBLOX = os.path.normpath(os.path.join(HERE, "..", ".."))
ZONES = os.path.join(ROBLOX, "src", "ReplicatedStorage", "Shared", "Online", "Zones")


def find_luau(explicit=None):
    candidates = [explicit, os.environ.get("LUAU"), shutil.which("luau"), shutil.which("luau.exe"),
                  os.path.join(HERE, "bin", "luau.exe"), os.path.join(HERE, "bin", "luau")]
    for c in candidates:
        if c and os.path.isfile(c):
            return c
    raise SystemExit("Luau CLI not found: pass --luau <path to luau.exe> or set LUAU (see zone_to_json.py)")


def zone_ids():
    """The zone ids: Zones/Index.lua's Zones list, plus any other module in the folder."""
    ids = []
    index = os.path.join(ZONES, "Index.lua")
    if os.path.isfile(index):
        text = open(index, encoding="utf-8").read()
        m = re.search(r"Zones\s*=\s*(?:table\.freeze\()?\{([^}]*)\}", text)
        if m:
            ids += re.findall(r"\"([A-Za-z0-9_]+)\"", m.group(1))
    for name in sorted(os.listdir(ZONES)):
        base, ext = os.path.splitext(name)
        if ext == ".lua" and base != "Index" and base not in ids and not base.startswith("_"):
            ids.append(base)
    return [i for i in ids if os.path.isfile(os.path.join(ZONES, i + ".lua"))]


def load_zone(zone_id, luau=None):
    source = open(os.path.join(ZONES, zone_id + ".lua"), encoding="utf-8").read()
    prelude = open(os.path.join(HERE, "zone_dump.luau"), encoding="utf-8").read()
    # Zone modules only need the stubbed globals; any require() of a sibling resolves to nothing.
    script = (prelude + "\nlocal __zone = (function()\n" + source + "\nend)()\n__dumpZone(__zone)\n")
    fd, path = tempfile.mkstemp(suffix=".luau", prefix="zone_")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(script)
        result = subprocess.run([find_luau(luau), path], capture_output=True, text=True, encoding="utf-8")
    finally:
        os.remove(path)
    if result.returncode != 0:
        raise SystemExit(f"luau failed on {zone_id}:\n{result.stderr or result.stdout}")
    lines = [l for l in result.stdout.splitlines() if l.startswith("{")]
    if not lines:
        raise SystemExit(f"no JSON from {zone_id}:\n{result.stdout}\n{result.stderr}")
    return json.loads(lines[-1])


if __name__ == "__main__":
    args = sys.argv[1:]
    luau = None
    if "--luau" in args:
        i = args.index("--luau")
        luau = args[i + 1]
        del args[i:i + 2]
    for zid in args or zone_ids():
        print(json.dumps(load_zone(zid, luau))[:2000])
