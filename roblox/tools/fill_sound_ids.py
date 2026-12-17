"""Write uploaded audio asset ids into ReplicatedStorage/Shared/Sounds.lua.

Input: a JSON object {name: assetId} (what the upload produces), ids as numbers, "123", or "rbxassetid://123".
Each name's registry line (`\tname = { Id = "rbxassetid://...", ...`) gets its Id replaced. Names missing from
Sounds.lua are reported; entries not in the JSON are left as they are.

Usage: python roblox/tools/fill_sound_ids.py ids.json [--sounds path/to/Sounds.lua] [--dry-run]
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

DEFAULT_SOUNDS = Path(__file__).resolve().parents[1] / "src" / "ReplicatedStorage" / "Shared" / "Sounds.lua"


def normalise(value) -> str | None:
    text = str(value).strip()
    match = re.fullmatch(r"(?:rbxassetid://)?(\d+)", text)
    return match.group(1) if match else None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("ids", type=Path, help="JSON file {name: assetId}")
    parser.add_argument("--sounds", type=Path, default=DEFAULT_SOUNDS)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    ids = json.loads(args.ids.read_text(encoding="utf-8"))
    if not isinstance(ids, dict):
        print("expected a JSON object {name: assetId}", file=sys.stderr)
        return 1
    text = args.sounds.read_text(encoding="utf-8")
    changed, missing, bad = [], [], []
    for name, value in ids.items():
        asset = normalise(value)
        if asset is None:
            bad.append(name)
            continue
        pattern = re.compile(
            r'^(\s*(?:' + re.escape(name) + r'|\["' + re.escape(name) + r'"\])\s*=\s*\{\s*Id\s*=\s*")[^"]*(")',
            re.MULTILINE,
        )
        text, count = pattern.subn(lambda m: f"{m.group(1)}rbxassetid://{asset}{m.group(2)}", text, count=1)
        (changed if count else missing).append(name)
    if not args.dry_run:
        args.sounds.write_text(text, encoding="utf-8", newline="\n")
    print(f"{'would update' if args.dry_run else 'updated'} {len(changed)} ids in {args.sounds}")
    if missing:
        print("not in Sounds.lua (or an Alias entry, which has no Id):", ", ".join(missing))
    if bad:
        print("not an asset id:", ", ".join(bad))
    return 0 if not bad else 2


if __name__ == "__main__":
    sys.exit(main())
