"""Composes the review images after render.py: render/kit_sheet.png (labelled tiles with tri counts) and
render/plan_<layout>.png (the top-down render with room ids, kinds and gate ids). System Python + Pillow."""
import json
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "render")
info = json.load(open(os.path.join(OUT, "render_info.json")))


def font(sz):
    try:
        return ImageFont.truetype("arialbd.ttf", sz)
    except Exception:
        return ImageFont.load_default()


if "kit" in info:
    names = sorted(info["kit"], key=lambda n: (info["kit"][n]["kind"], n))
    cols = 8
    tw, th = 480, 400
    rows = (len(names) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * tw, rows * th), (10, 8, 8))
    d = ImageDraw.Draw(sheet)
    for k, n in enumerate(names):
        p = os.path.join(OUT, "kit", f"{n}.png")
        if not os.path.exists(p):
            continue
        im = Image.open(p).convert("RGB")
        x, y = (k % cols) * tw, (k // cols) * th
        sheet.paste(im, (x, y))
        md = info["kit"][n]
        d.text((x + 8, y + 6), n, fill=(255, 240, 200), font=font(22), stroke_width=2, stroke_fill=(0, 0, 0))
        d.text((x + 8, y + 34), f"{md['tris']} tris  {md['kind']}  {md['cells'][0]}x{md['cells'][1]}", fill=(200, 200, 200), font=font(16),
               stroke_width=2, stroke_fill=(0, 0, 0))
    sheet.save(os.path.join(OUT, "kit_sheet.png"))
    sheet.resize((sheet.width // 2, sheet.height // 2), Image.LANCZOS).save(os.path.join(OUT, "kit_sheet_small.png"))

KCOL = {"Start": (120, 230, 120), "Combat": (255, 220, 160), "Elite": (255, 110, 90), "Choice": (120, 200, 255), "Boss": (210, 140, 255),
        "Fork": (255, 230, 90), "Corridor": (190, 180, 160)}
for lid, p in info.get("plan", {}).items():
    raw = os.path.join(OUT, f"plan_{lid}_raw.png")
    if not os.path.exists(raw):
        continue
    im = Image.open(raw).convert("RGB")
    d = ImageDraw.Draw(im)
    W, H = im.size
    span = max(p["x1"] - p["x0"], p["y1"] - p["y0"])

    def P(x, y):
        # ortho camera: ortho_scale spans the longer side
        s = max(W, H) / span
        return (W / 2 + (x - (p["x0"] + p["x1"]) / 2) * s, H / 2 - (y - (p["y0"] + p["y1"]) / 2) * s)
    for (g, x, y) in p["gates"]:
        q = P(x, y)
        d.text((q[0] + 6, q[1] - 6), g, fill=(255, 90, 90), font=font(13), stroke_width=2, stroke_fill=(0, 0, 0))
    for (rid, x, y) in p["rooms"]:
        q = P(x, y)
        k = p["kinds"].get(rid, "Corridor")
        f = font(22 if k != "Corridor" else 15)
        label = rid if (k == "Corridor" or rid == k) else f"{rid} {k}"
        tw = d.textlength(label, font=f)
        d.text((q[0] - tw / 2, q[1] - 12), label, fill=KCOL.get(k, (255, 255, 255)), font=f, stroke_width=3, stroke_fill=(0, 0, 0))
    d.text((10, 8), f"{lid}  (top-down, 1 cell = 3 m = 9 studs)", fill=(255, 255, 255), font=font(20), stroke_width=3, stroke_fill=(0, 0, 0))
    im.save(os.path.join(OUT, f"plan_{lid}.png"))
print("compose ok")
