"""Quick 2D plan preview of the Yomi layouts (no Blender): python preview.py [A|B|C ...]
Writes render/preview_<id>.png and prints the assembler's warnings. For design iteration only."""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import kit  # noqa: E402
import layouts  # noqa: E402
from yomi_common import CELL  # noqa: E402

OUT = os.path.join(os.path.dirname(HERE), "render")
PX = 8
KCOL = {"Start": (90, 160, 90), "Combat": (150, 120, 80), "Elite": (170, 70, 60), "Choice": (80, 130, 170), "Boss": (130, 80, 170),
        "Fork": (170, 150, 60), "Corridor": (110, 95, 75)}


def draw(plan, path):
    cells = plan.floor | plan.wall_cells
    xs = [c[0] for c in cells]
    ys = [c[1] for c in cells]
    x0, y0, x1, y1 = min(xs), min(ys), max(xs), max(ys)
    W, H = (x1 - x0 + 3) * PX, (y1 - y0 + 3) * PX
    im = Image.new("RGB", (W, H), (16, 12, 12))
    d = ImageDraw.Draw(im)

    def P(x, y):  # metres -> px
        return ((x / CELL - x0 + 1) * PX, H - (y / CELL - y0 + 1) * PX)
    kinds = {r["id"]: r["kind"] for r in plan.spec["rooms"]}
    for c in plan.floor:
        o = plan.owner.get(c, "")
        col = KCOL.get(kinds.get(o, "Corridor"), (100, 100, 100))
        if c in plan.pit:
            col = (30, 20, 20)
        a = P(c[0] * CELL, (c[1] + 1) * CELL)
        d.rectangle([a[0], a[1], a[0] + PX - 1, a[1] + PX - 1], fill=col)
    for c, info in plan.wall_info.items():
        col = (60, 50, 45) if info == "low" else ((35, 30, 30) if info == "cap" else (95, 80, 65))
        a = P(c[0] * CELL, (c[1] + 1) * CELL)
        d.rectangle([a[0], a[1], a[0] + PX - 1, a[1] + PX - 1], fill=col)
    for (cx, cy, cz, sx, sy, sz, yaw) in plan.cols:
        if sz < 3.9 or sx < 2.9 or sy < 2.9:
            a, b = P(cx - sx / 2, cy + sy / 2), P(cx + sx / 2, cy - sy / 2)
            d.rectangle([a, b], outline=(230, 230, 230))
    for g in plan.gates:
        cx, cy, cz, sx, sy, sz, yaw = g["box"]
        if yaw:
            sx, sy = sy, sx
        a, b = P(cx - sx / 2, cy + sy / 2), P(cx + sx / 2, cy - sy / 2)
        d.rectangle([a, b], fill=(220, 40, 40))
    for (a, b) in plan.nav_edges:
        pa, pb = plan.nav_nodes[a], plan.nav_nodes[b]
        d.line([P(pa[0], pa[1]), P(pb[0], pb[1])], fill=(80, 220, 255), width=1)
    for r in plan.rooms:
        for p in r["MobSpawns"]:
            q = P(p[0], p[1])
            d.ellipse([q[0] - 2, q[1] - 2, q[0] + 2, q[1] + 2], fill=(255, 60, 60))
        for p in r["PlayerSpawns"]:
            q = P(p[0], p[1])
            d.ellipse([q[0] - 2, q[1] - 2, q[0] + 2, q[1] + 2], fill=(60, 255, 60))
        if r["RewardSpot"]:
            q = P(r["RewardSpot"][0], r["RewardSpot"][1])
            d.rectangle([q[0] - 2, q[1] - 2, q[0] + 2, q[1] + 2], fill=(255, 220, 60))
    for (x, y, z, rr, rgb, br) in plan.lights:
        q = P(x, y)
        d.point(q, fill=(255, 200, 80))
    try:
        f = ImageFont.truetype("arialbd.ttf", 14)
    except Exception:
        f = ImageFont.load_default()
    for r in plan.rooms:
        q = P(r["Center"][0], r["Center"][1])
        d.text((q[0] + 3, q[1] - 7), r["Id"], fill=(255, 255, 255), font=f, stroke_width=2, stroke_fill=(0, 0, 0))
    im.save(path)


def main(which):
    kit.build_all()
    for fn in layouts.LAYOUTS:
        spec = fn()
        if which and spec["id"][-1] not in which:
            continue
        plan = layouts.assemble(spec, kit.META)
        p = os.path.join(OUT, f"preview_{spec['id']}.png")
        draw(plan, p)
        cnt = {}
        for pc in plan.pieces:
            cnt[pc[0]] = cnt.get(pc[0], 0) + 1
        print(spec["id"], "pieces", len(plan.pieces), "cols", len(plan.cols), "floors", len(plan.floors), "gates", len(plan.gates),
              "lights", len(plan.lights), "nav", len(plan.nav_nodes), len(plan.nav_edges))
        for w in plan.warn:
            print("  WARN", w)
        for pth in plan.paths:
            print("  path", " ".join(x for x in pth if not x.startswith("C")))


if __name__ == "__main__":
    main(sys.argv[1:])
