"""Prism Slash flipbook, step 2: pack the rendered frames into Roblox flipbook sheets.

    python make_flipbook.py

Reads frames/*.npy + meta.json (from render_frames.py) and writes:
  PrismSlash_Flipbook.png         1024 x 1024, 4 x 4 grid of 256 px frames (ParticleEmitter FlipbookLayout Grid4x4)
  PrismSlash_Flipbook_Mirror.png  the same, mirrored left/right (for the back-swing of a combo)
  flipbook.lua                    frame timing, size in studs, where the pivot sits in the frame
  ../preview/flipbook_preview.gif the sheet played back the way Roblox will (16 frames over the lifetime)
"""
import json
import os

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
FR = os.path.join(HERE, "frames")
PREV = os.path.join(os.path.dirname(HERE), "preview")
meta = json.load(open(os.path.join(FR, "meta.json")))
FRAMES = list(range(2, 18))                      # 16 frames: the hairline, sweep, impact and most of the fade
CELL, GRID = 256, 4

imgs = {f: np.load(os.path.join(FR, f"PS_{f:03d}.npy")) for f in FRAMES}
# one square crop around everything any frame shows
alpha = np.max([imgs[f][..., 3] for f in FRAMES], axis=0)
ys, xs = np.nonzero(alpha > 6)
cx, cy = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
side = int(max(xs.max() - xs.min(), ys.max() - ys.min()) * 1.04) + 2
x0, y0 = int(cx - side / 2), int(cy - side / 2)
res = meta["res"]
studs = meta["ortho_scale"] * side / res
pu, pv = meta["pivot_uv"]                        # camera-view uv, v up
piv_px = (pu * res - x0, (1 - pv) * res - y0)
pivot = (piv_px[0] / side, piv_px[1] / side)     # 0..1 inside the frame, y down


def crop(a):
    pad = np.zeros((res + 2 * side, res + 2 * side, 4), dtype=np.uint8)
    pad[side:side + res, side:side + res] = a
    c = pad[y0 + side:y0 + 2 * side, x0 + side:x0 + 2 * side]
    # premultiply before resizing so transparent pixels don't bleed black into the edges, then undo it
    f = c.astype(np.float32) / 255
    f[..., :3] *= f[..., 3:4]
    im = Image.fromarray((f * 255).astype(np.uint8)).resize((CELL, CELL), Image.LANCZOS)
    g = np.asarray(im).astype(np.float32) / 255
    g[..., :3] /= np.maximum(g[..., 3:4], 1e-3)
    return (np.clip(g, 0, 1) * 255 + 0.5).astype(np.uint8)


cells = [crop(imgs[f]) for f in FRAMES]
for name, flip in (("PrismSlash_Flipbook.png", False), ("PrismSlash_Flipbook_Mirror.png", True)):
    sheet = np.zeros((CELL * GRID, CELL * GRID, 4), dtype=np.uint8)
    for i, c in enumerate(cells):
        r, k = divmod(i, GRID)
        sheet[r * CELL:(r + 1) * CELL, k * CELL:(k + 1) * CELL] = c[:, ::-1] if flip else c
    Image.fromarray(sheet).save(os.path.join(HERE, name))

life = len(FRAMES) / 30
lua = f"""-- Prism Slash flipbook (PrismSlash_Flipbook.png, 4x4 grid, made by make_flipbook.py).
-- The frames are the Blender render itself (Blender frames {FRAMES[0]}-{FRAMES[-1]} at 30 fps), on a transparent background.
return {{
\tLifetime = {life:.3f},          -- seconds: the 16 frames play once over the particle's life
\tSizeStuds = {studs:.2f},         -- the frame's side in studs (the arc's radius is ~4-5 studs)
\tPivot = {{ {pivot[0]:.3f}, {pivot[1]:.3f} }},   -- where the slash pivot sits in the frame (0..1, from the top-left)
\tMirrorPivot = {{ {1 - pivot[0]:.3f}, {pivot[1]:.3f} }},
}}
"""
open(os.path.join(HERE, "flipbook.lua"), "w", newline="\n").write(lua)

# preview: the sheet played over a dark arena floor at 30 fps, then a beat of nothing
bg = (46, 44, 54)
gif = []
for c in cells + [None] * 10:
    im = Image.new("RGB", (CELL * 2, CELL * 2), bg)
    if c is not None:
        im.paste(Image.fromarray(c).resize((CELL * 2, CELL * 2), Image.BILINEAR), (0, 0), Image.fromarray(c).resize((CELL * 2, CELL * 2), Image.BILINEAR))
    gif.append(im)
gif[0].save(os.path.join(PREV, "flipbook_preview.gif"), save_all=True, append_images=gif[1:], duration=33, loop=0)
still = Image.new("RGB", (CELL * GRID, CELL * GRID), bg)
sh = Image.open(os.path.join(HERE, "PrismSlash_Flipbook.png"))
still.paste(sh, (0, 0), sh)
still.save(os.path.join(PREV, "flipbook_sheet_on_dark.png"))
print("crop", side, "px =", round(studs, 2), "studs; pivot", pivot, "life", life)
