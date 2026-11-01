"""Draws the particle sprites for the anime layer of the effects (white, tinted in Roblox by each
ParticleEmitter's Color), into textures/:

    sparkle.png  a four-point anime star: two thin tapered spikes crossed over a hot core and soft halo
    glow.png     a soft round glow (falls off smoothly to nothing at the edge)
    streak.png   a speed line, long along the image's width: thin, pointed at both ends, heaviest a
                 third of the way from the right (the head of the motion)
    shock.png    a shockwave ring: a hard bright edge at 80% of the radius, fading inward and a little
                 outward
    bubble.png   a bubble: a thin bright rim, a faint fill and a highlight up and to the left
"""
import numpy as np
from PIL import Image

OUT = "textures/"


def grid(w, h):
    ys, xs = np.mgrid[0:h, 0:w]
    return (xs + 0.5) / w * 2 - 1, (ys + 0.5) / h * 2 - 1


def save(name, alpha):
    alpha = np.clip(alpha, 0, 1)
    h, w = alpha.shape
    img = np.dstack([np.full((h, w, 3), 255.0), alpha * 255]).astype(np.uint8)
    Image.fromarray(img).save(OUT + name)
    print(name, w, h, round(float(alpha.max()), 3))


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


# sparkle: each spike a thin diamond tapering to a point, so it reads sharp, like an anime glint
x, y = grid(256, 256)
r = np.hypot(x, y)
spike_v = np.clip(1 - np.abs(y), 0, 1) ** 2.2 * np.clip(1 - np.abs(x) / (0.08 * np.clip(1 - np.abs(y), 0, 1) + 0.004), 0, 1)
spike_h = np.clip(1 - np.abs(x), 0, 1) ** 2.2 * np.clip(1 - np.abs(y) / (0.08 * np.clip(1 - np.abs(x), 0, 1) + 0.004), 0, 1)
core = np.exp(-(r / 0.09) ** 2)
halo = np.exp(-(r / 0.32) ** 2) * 0.35
save("sparkle.png", np.maximum.reduce([spike_v, spike_h, core]) + halo)

# glow
save("glow.png", (1 - smooth(r)) ** 2.2)

# streak: across the height a Gaussian, along the width a taper peaking 1/3 from the right (Roblox's
# VelocityParallel particles lie along their motion by their width, heading to the right)
x, y = grid(256, 64)
v = (1 - x) / 2  # 0 at the right, 1 at the left
along = np.where(v < 1 / 3, v * 3, 1 - (v - 1 / 3) / (2 / 3)) ** 0.8
width = 0.15 + 0.85 * along
save("streak.png", along * np.exp(-(y / (0.42 * width + 1e-3)) ** 2))

# shock ring
x, y = grid(256, 256)
r = np.hypot(x, y)
inner = np.where(r < 0.8, smooth((r - 0.45) / 0.35) ** 2.5, 0)
edge = np.exp(-((r - 0.8) / 0.05) ** 2)
outer = np.where(r >= 0.8, 1 - smooth((r - 0.8) / 0.12), 0) * 0.6
save("shock.png", np.maximum.reduce([inner * 0.85, edge, outer]))

# bubble
rim = np.exp(-((r - 0.86) / 0.05) ** 2)
fill = np.where(r < 0.86, 0.12 + 0.25 * smooth((r - 0.4) / 0.46), 0)
hx, hy = x + 0.38, y + 0.38
highlight = np.exp(-((hx / 0.16) ** 2 + (hy / 0.1) ** 2))
save("bubble.png", np.maximum.reduce([rim, fill, highlight]))
