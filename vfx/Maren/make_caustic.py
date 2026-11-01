"""Draws textures/caustic.png: the wet-ground caustic web of maren_kit.py's mat_caustic (Voronoi
cell edges over a faint tint, fading out toward the disc's edge), for a decal in Roblox."""
import numpy as np
from PIL import Image

N = 512
rng = np.random.default_rng(4)
# jittered cell centres on a grid (about 4.5 cells across the unit radius, as the material's Scale)
cells = 9
pts = np.array([((i + rng.uniform(0.15, 0.85)) / cells * 2 - 1, (j + rng.uniform(0.15, 0.85)) / cells * 2 - 1)
                for i in range(-1, cells + 1) for j in range(-1, cells + 1)])
ys, xs = np.mgrid[0:N, 0:N]
p = np.stack([(xs + 0.5) / N * 2 - 1, (ys + 0.5) / N * 2 - 1], -1)
d = np.linalg.norm(p[:, :, None, :] - pts[None, None], axis=-1)
order = np.sort(d, axis=-1)
edge = (order[..., 1] - order[..., 0]) / 2  # distance to the nearest cell edge (approx.)
lines = np.clip(1 - edge / 0.022, 0, 1)
r = np.linalg.norm(p, axis=-1)
t = np.clip((r - 0.7) / 0.3, 0, 1)
fade = 1 - t * t * (3 - 2 * t)
fade[r > 1] = 0
alpha = (0.18 + 0.82 * lines) * fade
rgb = np.empty((N, N, 3))
rgb[...] = (179, 241, 255)
img = np.dstack([rgb, alpha * 255]).astype(np.uint8)
Image.fromarray(img, "RGBA").save("textures/caustic.png")
print("ok", alpha.max())
