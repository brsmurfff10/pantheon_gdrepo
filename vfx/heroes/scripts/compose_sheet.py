"""Compose the per-champion contact sheet frames (hero_champs.py render_sheet) into one labelled PNG.

    python vfx/heroes/scripts/compose_sheet.py <frames_dir> <out.png> [title]
"""
import os
import sys

from PIL import Image, ImageDraw


def compose(frames_dir, out, title=""):
    files = sorted(f for f in os.listdir(frames_dir) if f.endswith(".png"))
    ims = [Image.open(os.path.join(frames_dir, f)).convert("RGB") for f in files]
    if not ims:
        return None
    w, h = ims[0].size
    cols = 5
    rows = (len(ims) + cols - 1) // cols
    top = 28
    sheet = Image.new("RGB", (cols * w, rows * (h + 18) + top), (24, 26, 30))
    d = ImageDraw.Draw(sheet)
    d.text((8, 6), title, fill=(240, 220, 160))
    for i, (f, im) in enumerate(zip(files, ims)):
        x, y = (i % cols) * w, top + (i // cols) * (h + 18)
        sheet.paste(im, (x, y + 18))
        d.text((x + 6, y + 3), os.path.splitext(f)[0][3:], fill=(220, 220, 220))
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    sheet.save(out)
    return out


if __name__ == "__main__":
    print(compose(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else ""))
