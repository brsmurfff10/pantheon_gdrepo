"""Paints every Pantheon Online icon into roblox/assets/icons/<Kind>/<id>.png, writes manifest.json and contact sheets.

Usage (from anywhere; needs Pillow + numpy):
    python roblox/tools/icons/build_icons.py                 # everything
    python roblox/tools/icons/build_icons.py --kind Ability  # one kind (Ability, Item, Rune, Currency, Marker, Champion, Npc)
    python roblox/tools/icons/build_icons.py --only VexShard,OstraRay   # just these ids (any kind)
    python roblox/tools/icons/build_icons.py --sheets        # only rebuild the contact sheets from the PNGs on disk
    python roblox/tools/icons/build_icons.py -j 8            # worker processes (default: cpu count - 2)

Then run make_icons_lua.py to regenerate Shared/Icons.lua.
"""

import argparse
import json
import os
import sys
import zlib
from concurrent.futures import ProcessPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PIL import Image, ImageDraw  # noqa: E402

import luadata  # noqa: E402

ROBLOX = luadata.ROBLOX
OUT_DIR = os.path.join(ROBLOX, "assets", "icons")
KINDS = ["Ability", "Item", "Rune", "Currency", "Marker", "Champion", "Npc"]
MAX_BYTES = 200 * 1024


def seed_of(text):
    return zlib.crc32(text.encode()) & 0x7FFFFFFF


# ---------------------------------------------------------------------------------------------------- jobs

def ability_jobs():
    from ability_table import ABILITIES, GROUND
    abilities = luadata.abilities()
    champions = luadata.champions()
    missing = [a for a in abilities if a not in ABILITIES]
    extra = [a for a in ABILITIES if a not in abilities]
    if missing or extra:
        raise SystemExit(f"ability_table out of date: missing {missing}, unknown {extra}")
    owner = {}
    for cid, ch in champions.items():
        for ab in ch["Abilities"].values():
            owner.setdefault(ab, cid)
    jobs = []
    for aid, ab in abilities.items():
        ch = champions.get(owner.get(aid, ""), None)
        app = ch["Appearance"] if ch else {}
        main = ab["Color"] or (200, 200, 220)
        jobs.append(("Ability", aid, {
            "main": main,
            "acc": app.get("Accent") or (200, 190, 255),
            "trim": app.get("Trim") or (120, 110, 160),
            "body": app.get("Body") or (50, 46, 70),
            "ground": GROUND.get(aid, main),
            "layers": ABILITIES[aid],
            "label": ab["DisplayName"],
            "group": owner.get(aid, "~Other"),
        }))
    jobs.sort(key=lambda j: (j[2]["group"], j[1]))
    return jobs


def object_jobs(kind):
    import objects
    return objects.jobs(kind)


def all_jobs(kinds):
    jobs = []
    for k in kinds:
        jobs += ability_jobs() if k == "Ability" else object_jobs(k)
    return jobs


# ---------------------------------------------------------------------------------------------------- rendering

def render(job):
    kind, ident, data = job
    import engine
    if kind == "Ability":
        import motifs
        from engine import col
        c = engine.Canvas()
        pal = {"main": col(data["main"]), "acc": col(data["acc"]), "trim": col(data["trim"]), "body": col(data["body"])}
        engine.ability_ground(c, data["ground"], data["acc"], seed_of(ident))
        for name, params in data["layers"]:
            motifs.MOTIFS[name](c, pal, **params)
        engine.ability_frame(c, data["acc"])
        im = c.image()
    else:
        import objects
        im = objects.render(kind, ident, data)
    path = os.path.join(OUT_DIR, kind, ident + ".png")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    save_small(im, path)
    return kind, ident, os.path.getsize(path)


def save_small(im, path):
    im.save(path, optimize=True)
    if os.path.getsize(path) > MAX_BYTES:
        q = im.quantize(colors=256, method=Image.FASTOCTREE, dither=Image.FLOYDSTEINBERG)
        q.save(path, optimize=True)


# ---------------------------------------------------------------------------------------------------- manifest + sheets

def write_manifest():
    manifest = {}
    for kind in KINDS:
        d = os.path.join(OUT_DIR, kind)
        if not os.path.isdir(d):
            continue
        manifest[kind] = {f[:-4]: f"{kind}/{f}" for f in sorted(os.listdir(d)) if f.endswith(".png")}
    with open(os.path.join(OUT_DIR, "manifest.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(manifest, f, indent="\t", sort_keys=True)
    return manifest


def contact_sheet(kind, entries, name, cell=132, small=48, cols=8, bg=(24, 22, 28)):
    """entries: [(id, label)]; each cell shows the icon at `cell` px with a `small` px copy and the label."""
    from engine import font
    f = font(12, bold=False)
    fb = font(13, bold=True)
    cw, ch = cell + small + 18, cell + 34
    rows = (len(entries) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * cw + 10, rows * ch + 44), bg)
    d = ImageDraw.Draw(sheet)
    d.text((10, 10), f"{kind}: {len(entries)} icons ({name})", font=font(18), fill=(235, 225, 200))
    for i, (ident, label) in enumerate(entries):
        x = 10 + (i % cols) * cw
        y = 40 + (i // cols) * ch
        path = os.path.join(OUT_DIR, kind, ident + ".png")
        if not os.path.exists(path):
            continue
        im = Image.open(path).convert("RGBA")
        checker = Image.new("RGBA", im.size, (54, 50, 60, 255))
        big = Image.alpha_composite(checker, im).resize((cell, cell), Image.LANCZOS)
        sm = Image.alpha_composite(checker, im).resize((small, small), Image.LANCZOS)
        sheet.paste(big, (x, y))
        sheet.paste(sm, (x + cell + 6, y + cell - small))
        d.text((x, y + cell + 3), ident[:24], font=fb, fill=(240, 232, 210))
        if label and label != ident:
            d.text((x, y + cell + 17), label[:26], font=f, fill=(160, 152, 170))
    os.makedirs(os.path.join(OUT_DIR, "_sheets"), exist_ok=True)
    out = os.path.join(OUT_DIR, "_sheets", name + ".png")
    sheet.save(out, optimize=True)
    return out


def build_sheets(kinds):
    outs = []
    for kind in kinds:
        jobs = all_jobs([kind])
        entries = [(j[1], j[2].get("label", "")) for j in jobs]
        per = 48
        for p in range(0, len(entries), per):
            name = f"{kind}_{p // per + 1}" if len(entries) > per else kind
            outs.append(contact_sheet(kind, entries[p:p + per], name))
    return outs


# ---------------------------------------------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kind", default=None)
    ap.add_argument("--only", default=None)
    ap.add_argument("--sheets", action="store_true")
    ap.add_argument("-j", type=int, default=max(1, (os.cpu_count() or 4) - 2))
    args = ap.parse_args()
    kinds = [args.kind] if args.kind else KINDS
    if not args.sheets:
        results = []
        for kind in kinds:  # kind by kind: signature runes reuse the painted ability icons
            jobs = all_jobs([kind])
            if args.only:
                want = set(args.only.split(","))
                jobs = [j for j in jobs if j[1] in want]
            if args.j > 1 and len(jobs) > 1:
                with ProcessPoolExecutor(args.j) as ex:
                    results += list(ex.map(render, jobs, chunksize=1))
            else:
                results += [render(j) for j in jobs]
        big = [r for r in results if r[2] > MAX_BYTES]
        print(f"painted {len(results)} icons; largest {max((r[2] for r in results), default=0) // 1024} KB" + (f"; over 200 KB: {big}" if big else ""))
    manifest = write_manifest()
    print("manifest:", {k: len(v) for k, v in manifest.items()})
    for o in build_sheets(kinds):
        print("sheet:", o)


if __name__ == "__main__":
    main()
