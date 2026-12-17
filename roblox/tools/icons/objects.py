"""Object icons: items (every ItemBases entry), runes, currencies, map markers, champion and NPC medallions.

Items, runes, currencies and markers are painted on a transparent ground (the UI cell / rarity frame shows behind);
champion and NPC portraits are round medallions. Each kind has a readable table (id -> drawer + params) below.
"""

import math
import os
import re

import numpy as np
from PIL import Image

import engine
import luadata
from engine import (
    Canvas, R, UX, UY, WHITE, col, mix, lighten, darken, vivid, sat, arc_pts, bezier, star_pts, ellipse_pts, poly,
    circle, ellipse, ring, line, rect, taper, union, sub, inter, shift, blur, dilate, erode, noise, text_mask,
    MATERIALS, smoothstep,
)
from motifs import MOTIFS, Tf, trect, sparkle, radial, ground_ring, m_figure, m_scarab, m_eye, m_coin, m_skull


def ink_line(c, m, opacity=0.7, color=(30, 20, 14)):
    c.over(m, col(color), opacity)


def neutral_pal(main=(230, 210, 170)):
    m = col(main)
    return {"main": m, "acc": m, "trim": darken(m, 0.4), "body": darken(m, 0.7)}


# ==================================================================================================== items

# ---------------------------------------------------------------- weapons (diagonal: hilt lower-left, tip upper-right)

def w_kopis(c, material="bronze", grip="leather", **_):
    tf = Tf(1.08, 0.0, 0.05, -45, sy=1.6)
    top = bezier((-0.42, -0.07), (0.1, -0.1), (0.6, -0.05), (1.02, -0.2))
    bot = bezier((1.02, -0.2), (0.85, 0.22), (0.4, 0.2), (-0.42, 0.07))
    blade = poly(tf.p(top + bot))
    c.mat(blade, material, bevel=0.03)
    c.screen(inter(line(tf.p(bezier((-0.3, -0.03), (0.2, -0.05), (0.6, 0.0), (0.9, -0.12))), 0.015), blade), WHITE, 0.5)
    grip_m = taper(tf.p(bezier((-0.45, 0), (-0.6, 0.02), (-0.75, 0.06), (-0.9, 0.0))), 0.06, 0.06)
    c.mat(grip_m, grip)
    pommel = taper(tf.p(bezier((-0.88, 0.02), (-0.98, -0.12), (-1.05, -0.08), (-1.04, 0.03))), 0.05, 0.02)
    c.mat(pommel, material, shadow=False)
    c.mat(trect(tf, -0.48, -0.14, -0.4, 0.14, 0.02), material, shadow=False)


def w_khopesh(c, **_):
    tf = Tf(1.05, 0.05, 0.1, -60, sy=1.25)
    shaft = trect(tf, -0.45, -0.06, 0.25, 0.06, 0.02)
    hook_outer = arc_pts(0.62, -0.05, 0.48, 190, 400, 30)
    hook_inner = arc_pts(0.62, 0.08, 0.32, 400, 205, 30)
    hook = poly(tf.p(hook_outer + hook_inner))
    blade = union(shaft, hook)
    c.mat(blade, "bronze", bevel=0.03)
    c.screen(inter(line(tf.p(arc_pts(0.62, -0.05, 0.44, 200, 360, 20)), 0.015), blade), WHITE, 0.5)
    grip_m = trect(tf, -0.95, -0.065, -0.45, 0.065, 0.03)
    c.mat(grip_m, "darkwood")
    for k in range(4):
        c.over(trect(tf, -0.88 + k * 0.12, -0.07, -0.84 + k * 0.12, 0.07), col((230, 190, 80)), 0.9)
    c.mat(circle(*tf.pt(-0.97, 0), 0.07), "gold", shadow=False)


def w_seax(c, **_):
    tf = Tf(1.08, 0.0, 0.05, -45, sy=1.6)
    blade = poly(tf.p([(-0.4, -0.1), (0.55, -0.12), (1.02, 0.0), (0.7, 0.1), (-0.4, 0.1)]))
    c.mat(blade, "iron", bevel=0.03)
    for k, ch in enumerate("ᚠᚢᚦᚨ"):
        mk = text_mask(ch, *tf.pt(-0.15 + k * 0.17, 0.0), 0.16, name="seguisym.ttf")
        c.over(inter(mk, blade), col((40, 40, 48)), 0.85)
    grip_m = trect(tf, -0.95, -0.07, -0.4, 0.07, 0.03)
    c.mat(grip_m, "darkwood", tex=0.4)
    c.mat(union(trect(tf, -0.44, -0.11, -0.38, 0.11), trect(tf, -1.0, -0.09, -0.93, 0.09)), "bronze", shadow=False)


def w_katana(c, **_):
    MOTIFS["katana"](c, neutral_pal(), s=1.1, x=0.05, y=0.05, a=-50, glow=None, sy=1.5)


def w_xiphos(c, **_):
    tf = Tf(1.08, 0.0, 0.05, -45, sy=1.6)
    blade = poly(tf.p(bezier((-0.38, -0.06), (0.1, -0.08), (0.45, -0.16), (1.0, 0.0)) + bezier((1.0, 0.0), (0.45, 0.16), (0.1, 0.08), (-0.38, 0.06))))
    c.mat(blade, "orichalcum", bevel=0.03)
    c.over(inter(line(tf.p([(-0.3, 0), (0.8, 0)]), 0.02), blade), col((120, 60, 30)), 0.5)
    c.mat(trect(tf, -0.46, -0.2, -0.36, 0.2, 0.03), "gold")
    c.mat(trect(tf, -0.85, -0.055, -0.46, 0.055, 0.02), "darkleather")
    c.mat(circle(*tf.pt(-0.9, 0), 0.08), "gold", shadow=False)


def w_was(c, **_):
    tf = Tf(1.0, 0.0, 0.0, -60, sy=1.6)
    shaft = trect(tf, -1.05, -0.035, 0.7, 0.035)
    fork = union(line(tf.p([(-1.05, 0), (-1.15, -0.1)]), 0.05), line(tf.p([(-1.05, 0), (-1.15, 0.1)]), 0.05))
    head = poly(tf.p([(0.68, -0.05), (0.82, -0.2), (1.08, -0.18), (1.02, -0.08), (0.85, -0.06), (0.75, 0.05)]))
    ear = poly(tf.p([(0.86, -0.18), (0.92, -0.34), (0.98, -0.18)]))
    c.mat(union(shaft, fork), "gold", bevel=0.02)
    c.mat(union(head, ear), "gold", bevel=0.03)
    for k in range(4):
        c.mat(trect(tf, -0.7 + k * 0.4, -0.05, -0.62 + k * 0.4, 0.05), "lapis", shadow=False, outline=0.008)
    c.over(circle(*tf.pt(0.9, -0.12), 0.025), col((20, 30, 80)))


# ---------------------------------------------------------------- offhands

def o_pelte(c, **_):
    outer = poly(arc_pts(0, 0.05, 0.85, -160, -20, 30)[::-1] + arc_pts(0, 0.05, 0.85, 20, 160, 30)[::-1] + [])
    outer = sub(circle(0, 0.08, 0.82), circle(0, -0.72, 0.5))
    c.mat(outer, "wood", bevel=0.06, tex=0.3)
    for k in range(10):
        a = math.radians(200 + k * 14)
        ink_line(c, inter(line([(0, 0.08), (math.cos(a) * 0.9, 0.08 + math.sin(a) * -0.9)], 0.02), outer), 0.35)
    for k in range(1, 4):
        ink_line(c, inter(ring(0, 0.08, 0.2 * k, 0.02), outer), 0.35)
    rim = sub(outer, erode(outer, 0.06))
    c.shaded(rim, MATERIALS["leather"][0], "matte", bevel=0.02)
    c.mat(circle(0, 0.15, 0.13), "bronze", shadow=False)


def o_codex(c, **_):
    tf = Tf(1, 0, 0.02, -8)
    back = trect(tf, -0.62, -0.78, 0.62, 0.78, 0.06)
    pages = trect(tf, -0.55, -0.7, 0.66, 0.72, 0.03)
    c.mat(back, "darkleather", bevel=0.05)
    c.shaded(sub(pages, trect(tf, -0.62, -0.78, 0.55, 0.78, 0.06)), MATERIALS["papyrus"][0], "matte", bevel=0.01)
    cover = trect(tf, -0.6, -0.76, 0.56, 0.76, 0.06)
    c.mat(cover, "leather", bevel=0.05, tex=0.4, shadow=False)
    inner = trect(tf, -0.45, -0.6, 0.42, 0.6, 0.03)
    c.over(sub(inner, erode(inner, 0.03)), col((230, 190, 80)), 0.9)
    ankh = union(ring(*tf.pt(0, -0.22), 0.12, 0.05, 1.4), trect(tf, -0.03, -0.06, 0.03, 0.38), trect(tf, -0.2, -0.06, 0.2, 0.0))
    c.mat(ankh, "gold", shadow=False, outline=0.01)
    c.mat(trect(tf, 0.5, -0.1, 0.72, 0.1, 0.03), "gold", shadow=False)


def o_round_shield(c, **_):
    m = circle(0, 0, 0.88)
    c.mat(m, "wood", bevel=0.05, tex=0.5, seed=3)
    for k in range(-3, 4):
        ink_line(c, inter(line([(k * 0.24, -1), (k * 0.24, 1)], 0.018), m), 0.45)
    paint = inter(m, poly([(0, 0), (1, -1), (1, 1)]))
    paint = union(paint, inter(m, poly([(0, 0), (-1, 1), (-1, -1)])))
    c.over(inter(paint, erode(m, 0.08)), col((160, 40, 34)), 0.75)
    rim = sub(m, erode(m, 0.07))
    c.mat(rim, "iron", shadow=False, outline=0.01)
    for k in range(8):
        a = math.radians(k * 45 + 22)
        c.mat(circle(math.cos(a) * 0.84, math.sin(a) * 0.84, 0.035), "iron", shadow=False, outline=0.006)
    boss = circle(0, 0, 0.22)
    c.mat(boss, "iron", bevel=0.08)


def o_mirror(c, **_):
    disk = circle(0, -0.08, 0.72)
    c.mat(disk, "bronze", bevel=0.05)
    face = erode(disk, 0.1)
    c.shaded(face, (210, 200, 170), "metal", hi=WHITE, bevel=0.04)
    c.screen(face * np.clip(0.7 - UX - (UY + 0.1), 0, 1), WHITE, 0.4)
    for k in range(16):
        a = math.radians(k * 22.5)
        c.mat(circle(math.cos(a) * 0.67, -0.08 + math.sin(a) * 0.67, 0.035), "gold", shadow=False, outline=0.006)
    knob = circle(0, -0.82, 0.08)
    c.mat(knob, "gold")
    cord = line([(0, -0.82), (-0.1, -0.95)], 0.03)
    tassel = poly([(0.0, 0.62), (0.12, 0.98), (-0.12, 0.98)])
    c.mat(union(line([(0, 0.64), (0, 0.72)], 0.04), tassel), "cloth_red", outline=0.01)
    c.over(cord, col((200, 40, 40)))


def o_aspis(c, **_):
    m = circle(0, 0, 0.9)
    c.mat(m, "bronze", bevel=0.09)
    inner = erode(m, 0.12)
    c.shaded(inner, (110, 30, 24), "gloss", bevel=0.05)
    lam = taper([(-0.38, 0.42), (0.0, -0.45), (0.38, 0.42)], 0.07, 0.07)
    c.mat(lam, "bronze", shadow=False, outline=0.012)


def o_ankh(c, **_):
    loop = ring(0, -0.45, 0.24, 0.12, 1.35)
    bar = trect(Tf(), -0.5, -0.12, 0.5, 0.04, 0.03)
    stem = poly([(-0.08, -0.08), (0.08, -0.08), (0.16, 0.92), (-0.16, 0.92)])
    m = union(loop, bar, stem)
    c.mat(m, "gold", bevel=0.05)
    c.mat(circle(0, 0.0, 0.08), "lapis", shadow=False, outline=0.01)


# ---------------------------------------------------------------- helms

def h_leather_cap(c, **_):
    dome = poly(arc_pts(0, 0.25, 0.72, 180, 360, 40) + [(0.78, 0.35), (-0.78, 0.35)])
    c.mat(dome, "leather", bevel=0.08, tex=0.4)
    band = trect(Tf(), -0.8, 0.22, 0.8, 0.45, 0.06)
    c.mat(band, "darkleather", bevel=0.04)
    for k in range(-2, 3):
        ink_line(c, inter(line(bezier((k * 0.1, -0.47), (k * 0.3, -0.2), (k * 0.4, 0.05), (k * 0.4, 0.22)), 0.018), dome), 0.45)
    for k in range(-6, 7):
        c.over(line([(k * 0.12, 0.28), (k * 0.12 + 0.04, 0.32)], 0.018), col((230, 210, 170)), 0.7)


def h_nemes(c, **_):
    hood = poly([(-0.55, -0.62), (0.55, -0.62)] + bezier((0.55, -0.62), (0.7, -0.2), (0.85, 0.3), (0.92, 0.85)) + [(0.5, 0.85), (0.42, 0.1), (-0.42, 0.1), (-0.5, 0.85)] + bezier((-0.92, 0.85), (-0.85, 0.3), (-0.7, -0.2), (-0.55, -0.62)))
    c.mat(hood, "linen", bevel=0.06)
    stripes = []
    for k in range(-10, 12):
        stripes.append(line([(-1.2, -0.7 + k * 0.1 + 0.3), (1.2, -0.7 + k * 0.1 - 0.1)], 0.035))
    stripes = union(*stripes)
    c.over(inter(stripes, hood), col((40, 70, 170)), 0.85)
    c.mat(trect(Tf(), -0.58, -0.72, 0.58, -0.55, 0.05), "gold", shadow=False)
    uraeus = taper(bezier((0, -0.55), (0.12, -0.7), (-0.1, -0.85), (0.02, -0.95)), 0.06, 0.03)
    c.mat(uraeus, "gold", shadow=False, outline=0.01)
    c.over(ellipse(0, 0.18, 0.4, 0.1), col((0, 0, 0)), 0.35)


def h_spangenhelm(c, **_):
    dome = poly([(0, -0.88)] + bezier((0, -0.88), (0.45, -0.6), (0.7, -0.1), (0.7, 0.3)) + [(-0.7, 0.3)] + bezier((-0.7, 0.3), (-0.7, -0.1), (-0.45, -0.6), (0, -0.88)))
    c.mat(dome, "iron", bevel=0.08)
    for xx in (-0.35, 0.0, 0.35):
        strip = inter(taper([(0, -0.88), (xx * 1.8, 0.3)], 0.03, 0.07), dome)
        c.mat(strip, "bronze", shadow=False, outline=0.01)
    band = trect(Tf(), -0.74, 0.2, 0.74, 0.4, 0.04)
    c.mat(band, "bronze", bevel=0.03)
    nasal = poly([(-0.07, 0.3), (0.07, 0.3), (0.06, 0.85), (-0.06, 0.85)])
    c.mat(nasal, "iron", outline=0.012)
    for k in range(9):
        c.mat(circle(-0.64 + k * 0.16, 0.3, 0.025), "iron", shadow=False, outline=0.004)


def h_kabuto(c, **_):
    shikoro = poly([(-0.6, 0.05), (0.6, 0.05), (0.95, 0.55), (0.75, 0.72), (-0.75, 0.72), (-0.95, 0.55)])
    c.mat(shikoro, "lacquer_black", bevel=0.04)
    for k in range(3):
        y = 0.18 + k * 0.17
        c.over(inter(line([(-1, y), (1, y)], 0.03), shikoro), col((190, 40, 40)), 0.9)
    bowl = poly(arc_pts(0, 0.1, 0.62, 180, 360, 40))
    c.mat(bowl, "lacquer_black", bevel=0.08)
    for k in range(-4, 5):
        ink_line(c, inter(line([(0, -0.55), (k * 0.16, 0.12)], 0.016), bowl), 0.5, (120, 120, 140))
    fuki = union(poly([(-0.62, 0.05), (-0.95, -0.2), (-0.85, 0.15)]), poly([(0.62, 0.05), (0.95, -0.2), (0.85, 0.15)]))
    c.mat(fuki, "lacquer_red", shadow=False, outline=0.012)
    crescent = sub(circle(0, -0.7, 0.42), circle(0, -0.9, 0.42))
    c.mat(crescent, "gold", outline=0.014)
    c.mat(trect(Tf(), -0.65, 0.02, 0.65, 0.14, 0.03), "gold", shadow=False)


def h_corinthian(c, **_):
    crest = poly(arc_pts(0, -0.35, 0.62, 200, 340, 30) + arc_pts(0, -0.35, 0.42, 340, 200, 30))
    crest = union(crest, poly(arc_pts(-0.05, -0.38, 0.6, 180, 270, 20) + [(-0.05, -0.38)]))
    c.mat(crest, "cloth_red", bevel=0.05, tex=0.5)
    helm = poly(bezier((0, -0.7), (0.62, -0.7), (0.66, 0.0), (0.55, 0.85)) + [(0.18, 0.88), (0.1, 0.4), (-0.1, 0.4), (-0.18, 0.88)] + bezier((-0.55, 0.85), (-0.66, 0.0), (-0.62, -0.7), (0, -0.7)))
    c.mat(helm, "bronze", bevel=0.08)
    eyes = union(poly([(-0.42, -0.05), (-0.08, -0.08), (-0.06, 0.05), (-0.36, 0.12)]), poly([(0.42, -0.05), (0.08, -0.08), (0.06, 0.05), (0.36, 0.12)]))
    c.over(eyes, col((14, 8, 6)))
    c.over(poly([(-0.06, 0.0), (0.06, 0.0), (0.05, 0.42), (-0.05, 0.42)]), col((90, 50, 20)), 0.0)
    c.over(line([(0, -0.04), (0, 0.4)], 0.02), col((70, 40, 16)), 0.6)


def h_atef(c, **_):
    for sx in (-1, 1):
        feather = poly(bezier((sx * 0.22, 0.3), (sx * 0.6, -0.1), (sx * 0.62, -0.6), (sx * 0.42, -0.95)) + [(sx * 0.28, -0.8), (sx * 0.2, 0.2)])
        c.mat(feather, "linen", bevel=0.04)
        for k in range(6):
            ink_line(c, inter(line([(sx * 0.2, -0.8 + k * 0.17), (sx * 0.7, -0.6 + k * 0.17)], 0.015), feather), 0.4)
    crown = poly(bezier((-0.25, 0.35), (-0.28, -0.3), (-0.15, -0.7), (0, -0.9)) + bezier((0, -0.9), (0.15, -0.7), (0.28, -0.3), (0.25, 0.35)))
    c.mat(crown, "linen", bevel=0.06)
    c.mat(circle(0, -0.9, 0.08), "gold", shadow=False)
    for sx in (-1, 1):
        horn = taper(bezier((0, 0.45), (sx * 0.5, 0.35), (sx * 0.95, 0.45), (sx * 0.85, 0.7)), 0.1, 0.03)
        c.mat(horn, "gold", outline=0.012)
    c.mat(trect(Tf(), -0.3, 0.3, 0.3, 0.5, 0.04), "gold", shadow=False)
    uraeus = taper(bezier((0, 0.3), (0.08, 0.15), (-0.06, 0.05), (0.0, -0.05)), 0.05, 0.03)
    c.mat(uraeus, "gold", shadow=False, outline=0.01)


# ---------------------------------------------------------------- chests

def _torso(shoulder=0.72, waist=0.5, top=-0.78, bottom=0.62, neck=0.22, sleeves=0.0):
    pts = [(-neck, top), (neck, top), (shoulder, top + 0.12)]
    if sleeves:
        pts += [(shoulder + sleeves, top + 0.18), (shoulder + sleeves - 0.08, top + 0.55), (shoulder - 0.05, top + 0.5)]
    pts += [(waist, bottom), (-waist, bottom)]
    if sleeves:
        pts += [(-shoulder + 0.05, top + 0.5), (-shoulder - sleeves + 0.08, top + 0.55), (-shoulder - sleeves, top + 0.18)]
    pts += [(-shoulder, top + 0.12)]
    neck_cut = ellipse(0, top, neck, 0.16)
    return sub(poly(pts), neck_cut)


def c_linothorax(c, **_):
    body = _torso()
    c.mat(body, "linen", bevel=0.06, tex=0.25)
    for k in range(-4, 5):
        strip = trect(Tf(), k * 0.11 - 0.045, 0.55, k * 0.11 + 0.045, 0.92, 0.02)
        c.mat(strip, "linen", shadow=False, outline=0.01)
    flaps = union(trect(Tf(), -0.62, -0.72, -0.28, -0.4, 0.04), trect(Tf(), 0.28, -0.72, 0.62, -0.4, 0.04))
    c.mat(flaps, "linen", outline=0.012)
    band = trect(Tf(), -0.52, 0.25, 0.52, 0.4)
    c.over(inter(band, body), col((60, 80, 160)), 0.85)
    for k in range(-3, 4):
        c.over(poly([(k * 0.14 - 0.04, 0.32), (k * 0.14, 0.27), (k * 0.14 + 0.04, 0.32), (k * 0.14, 0.37)]), col((230, 190, 80)), 0.9)


def c_scale(c, **_):
    body = _torso(sleeves=0.12)
    c.mat(body, "faience", bevel=0.06)
    scales = []
    for row in range(14):
        for k in range(-8, 9):
            x = k * 0.12 + (row % 2) * 0.06
            y = -0.7 + row * 0.1
            scales.append(ring(x, y, 0.06, 0.016, 1.0))
    sc = inter(union(*scales) * inter(np.ones_like(body), (UY > -0.7).astype(np.float32)), erode(body, 0.01))
    c.over(sc, col((10, 60, 80)), 0.55)
    c.mat(sub(erode(ellipse(0, -0.78, 0.42, 0.28), 0.0), ellipse(0, -0.8, 0.24, 0.16)), "gold", outline=0.012)


def c_byrnie(c, **_):
    body = _torso(sleeves=0.18, bottom=0.82, waist=0.58)
    c.mat(body, "iron", bevel=0.05)
    rings = []
    for row in range(18):
        for k in range(-9, 10):
            rings.append(ring(k * 0.1 + (row % 2) * 0.05, -0.78 + row * 0.09, 0.04, 0.014))
    rm = inter(union(*rings), body)
    c.over(rm, col((40, 42, 50)), 0.5)
    c.screen(rm * np.clip(0.4 - UX * 0.5 - UY * 0.5, 0, 1), WHITE, 0.3)
    c.mat(trect(Tf(), -0.6, 0.3, 0.6, 0.42, 0.03), "leather", outline=0.012)
    c.mat(trect(Tf(), -0.08, 0.28, 0.08, 0.44, 0.02), "bronze", shadow=False, outline=0.008)


def c_oyoroi(c, **_):
    body = trect(Tf(), -0.58, -0.55, 0.58, 0.85, 0.06)
    c.mat(body, "lacquer_black", bevel=0.05)
    for k in range(7):
        y = -0.45 + k * 0.19
        c.over(inter(line([(-0.6, y), (0.6, y)], 0.05), body), col((190, 40, 40)), 0.9)
        for j in range(-5, 6):
            c.over(inter(line([(j * 0.1, y - 0.05), (j * 0.1, y + 0.05)], 0.012), body), col((230, 200, 150)), 0.7)
    for sx in (-1, 1):
        sode = trect(Tf(1, sx * 0.78, -0.25, sx * 12), -0.22, -0.45, 0.22, 0.45, 0.04)
        c.mat(sode, "lacquer_black", bevel=0.04)
        for k in range(4):
            c.over(inter(line([(sx * 0.78 - 0.3, -0.55 + k * 0.22), (sx * 0.78 + 0.3, -0.55 + k * 0.22 + sx * 0.06)], 0.045), sode), col((190, 40, 40)), 0.9)
    c.mat(trect(Tf(), -0.45, -0.75, 0.45, -0.5, 0.06), "gold", outline=0.012)


def c_muscle(c, **_):
    body = _torso(shoulder=0.75, waist=0.55, bottom=0.75)
    c.mat(body, "bronze", bevel=0.09)
    for sx in (-1, 1):
        pec = ellipse(sx * 0.26, -0.35, 0.26, 0.17, sx * 10)
        c.shaded(inter(pec, body), MATERIALS["bronze"][0], "metal", hi=MATERIALS["bronze"][1], bevel=0.06)
    for k in range(3):
        for sx in (-1, 1):
            ab = ellipse(sx * 0.12, -0.05 + k * 0.2, 0.11, 0.08)
            c.shaded(ab, MATERIALS["bronze"][0], "metal", hi=MATERIALS["bronze"][1], bevel=0.04)
    c.over(line([(0, -0.5), (0, 0.5)], 0.015), col((90, 50, 20)), 0.5)
    for k in range(-3, 4):
        c.mat(trect(Tf(), k * 0.15 - 0.06, 0.72, k * 0.15 + 0.06, 0.98, 0.02), "leather", shadow=False, outline=0.01)


def c_kalasiris(c, **_):
    dress = poly([(-0.25, -0.75), (0.25, -0.75), (0.55, -0.55), (0.42, 0.0), (0.7, 0.95), (-0.7, 0.95), (-0.42, 0.0), (-0.55, -0.55)])
    c.mat(dress, "linen", bevel=0.05)
    for k in range(-5, 6):
        ink_line(c, inter(line([(k * 0.05, 0.05), (k * 0.13, 0.95)], 0.012), dress), 0.25)
    collar = sub(ellipse(0, -0.62, 0.6, 0.36), ellipse(0, -0.75, 0.3, 0.2))
    collar = inter(collar, (UY > -0.78).astype(np.float32))
    c.mat(collar, "gold", bevel=0.04)
    for k, colr in enumerate(((40, 70, 170), (40, 160, 190), (200, 60, 40))):
        bandm = inter(ring(0, -0.68, 0.34 + k * 0.08, 0.03, 0.58), collar)
        c.over(bandm, col(colr), 0.85)
    sash = poly([(-0.42, -0.02), (0.42, -0.02), (0.38, 0.1), (-0.38, 0.1)])
    c.mat(sash, "gold", shadow=False, outline=0.01)
    c.mat(poly([(-0.05, 0.08), (0.05, 0.08), (0.08, 0.6), (-0.08, 0.6)]), "gold", shadow=False, outline=0.01)


# ---------------------------------------------------------------- gloves (an upright gauntlet / hand)

def _glove(c, hand_mat, cuff_mat, fingers=True, mitten=False, a=-12):
    tf = Tf(1, 0.0, 0.05, a)
    palm = trect(tf, -0.36, -0.3, 0.32, 0.35, 0.12)
    fs = []
    if mitten:
        fs.append(trect(tf, -0.34, -0.78, 0.3, -0.15, 0.17))
    else:
        for k, (fx, top) in enumerate(((-0.27, -0.7), (-0.09, -0.82), (0.09, -0.78), (0.25, -0.62))):
            fs.append(trect(tf, fx - 0.08, top, fx + 0.08, -0.15, 0.08))
    thumb = poly(tf.p(bezier((0.28, 0.25), (0.55, 0.1), (0.65, -0.15), (0.62, -0.3)) + [(0.48, -0.33), (0.3, -0.05)]))
    hand = union(palm, thumb, *fs)
    cuff = trect(tf, -0.44, 0.3, 0.4, 0.88, 0.06)
    return tf, hand, cuff


def g_hide(c, **_):
    tf, hand, cuff = _glove(c, "leather", "fur")
    c.mat(cuff, "fur", tex=0.8, seed=5, bevel=0.05)
    c.mat(hand, "leather", bevel=0.05, tex=0.3)
    for k in range(5):
        ink_line(c, inter(line(tf.p([(-0.45, -0.1 + k * 0.1), (0.4, 0.05 + k * 0.1)]), 0.035), hand), 0.0)
        c.over(inter(line(tf.p([(-0.45, -0.15 + k * 0.12), (0.4, 0.0 + k * 0.12)]), 0.03), hand), col((200, 170, 120)), 0.75)


def g_embalmer(c, **_):
    tf, hand, cuff = _glove(c, "linen", "linen")
    c.mat(cuff, "linen", bevel=0.04)
    c.mat(hand, "linen", bevel=0.05)
    for k in range(14):
        y = -0.8 + k * 0.12
        c.over(inter(line(tf.p([(-0.6, y), (0.7, y + 0.12)]), 0.012), union(hand, cuff)), col((150, 130, 90)), 0.6)
    c.over(inter(cuff, (np.abs(UY - 0.6) < 0.06).astype(np.float32)), col((40, 70, 170)), 0.8)


def g_iron(c, **_):
    tf, hand, cuff = _glove(c, "iron", "iron")
    c.mat(cuff, "iron", bevel=0.05)
    c.mat(hand, "iron", bevel=0.05)
    for k in range(4):
        ink_line(c, inter(line(tf.p([(-0.4, -0.55 + k * 0.17), (0.4, -0.55 + k * 0.17)]), 0.018), hand), 0.55)
    for k in range(3):
        ink_line(c, inter(line(tf.p([(-0.5, 0.42 + k * 0.15), (0.5, 0.42 + k * 0.15)]), 0.02), cuff), 0.55)
    c.mat(union(*[circle(*tf.pt(-0.3 + k * 0.2, 0.2), 0.04) for k in range(4)]), "bronze", shadow=False, outline=0.006)


def g_kote(c, **_):
    tf, hand, cuff = _glove(c, "cloth_blue", "cloth_blue", mitten=True)
    cuff = trect(tf, -0.44, 0.3, 0.4, 0.95, 0.1)
    c.mat(cuff, "cloth_blue", bevel=0.05, tex=0.4)
    c.mat(hand, "cloth_blue", bevel=0.05, tex=0.4)
    for k in range(4):
        plate = trect(tf, -0.28, 0.38 + k * 0.14, 0.24, 0.48 + k * 0.14, 0.03)
        c.mat(plate, "lacquer_black", shadow=False, outline=0.01)
    c.mat(trect(tf, -0.3, -0.62, 0.26, -0.22, 0.08), "lacquer_black", shadow=False, outline=0.01)
    c.mat(circle(*tf.pt(-0.02, -0.42), 0.07), "gold", shadow=False, outline=0.006)


def g_cestus(c, **_):
    tf, hand, cuff = _glove(c, "leather", "leather", mitten=True)
    c.mat(union(hand, cuff), "darkleather", bevel=0.05)
    for k in range(12):
        y = -0.8 + k * 0.15
        c.over(inter(line(tf.p([(-0.6, y), (0.7, y + 0.2)]), 0.04), union(hand, cuff)), col((170, 110, 60)), 0.85)
    knuck = trect(tf, -0.4, -0.75, 0.36, -0.52, 0.06)
    c.mat(knuck, "bronze", outline=0.012)
    for k in range(3):
        c.mat(poly(tf.p([(-0.28 + k * 0.26, -0.75), (-0.2 + k * 0.26, -0.95), (-0.12 + k * 0.26, -0.75)])), "bronze", shadow=False, outline=0.008)


def g_einherjar(c, **_):
    tf, hand, cuff = _glove(c, "steel", "gold")
    c.mat(cuff, "gold", bevel=0.05)
    c.mat(hand, "steel", bevel=0.05)
    for k in range(4):
        ink_line(c, inter(line(tf.p([(-0.4, -0.55 + k * 0.17), (0.4, -0.55 + k * 0.17)]), 0.018), hand), 0.5)
    knot = ring(*tf.pt(0, 0.6), 0.14, 0.04)
    c.mat(union(knot, line(tf.p([(-0.2, 0.6), (0.2, 0.6)]), 0.04)), "steel", shadow=False, outline=0.008)
    for sx in (-0.3, 0.3):
        c.mat(poly(tf.p([(sx - 0.08, 0.3), (sx, 0.15), (sx + 0.08, 0.3)])), "gold", shadow=False, outline=0.008)


# ---------------------------------------------------------------- boots (side view, toe to the right)

def _boot(top=-0.8, shaft_w=0.36):
    shaft = trect(Tf(), -0.45, top, -0.45 + shaft_w * 2, 0.35, 0.06)
    foot = poly([(-0.5, 0.2)] + bezier((0.2, 0.2), (0.55, 0.25), (0.82, 0.4), (0.85, 0.7)) + [(0.85, 0.75), (-0.52, 0.75)])
    return union(shaft, foot)


def _sole(x0=-0.6, x1=0.95, y=0.72, h=0.1):
    return trect(Tf(), x0, y, x1, y + h, 0.04)


def _sole_pts():
    """A right footprint, toes up (unit space, about 0.4 wide and 1.7 long)."""
    right = bezier((0.0, 0.85), (0.2, 0.85), (0.2, 0.55), (0.16, 0.3)) + bezier((0.16, 0.3), (0.12, 0.0), (0.24, -0.3), (0.24, -0.5)) \
        + bezier((0.24, -0.5), (0.24, -0.8), (0.1, -0.88), (-0.02, -0.86))
    left = bezier((-0.02, -0.86), (-0.16, -0.84), (-0.2, -0.65), (-0.18, -0.45)) + bezier((-0.18, -0.45), (-0.16, -0.2), (-0.1, 0.1), (-0.16, 0.35)) \
        + bezier((-0.16, 0.35), (-0.22, 0.6), (-0.18, 0.85), (0.0, 0.85))
    return right + left


def _sandal(c, sole_mat, strap_mat, wings=False, laces=True):
    for k, (sx, sy, ang, mirror) in enumerate(((-0.28, 0.05, -12, -1), (0.3, -0.05, 10, 1))):
        tf = Tf(1.0, sx, sy, ang)
        pts = [(px * mirror, py) for px, py in _sole_pts()]
        sole = poly(tf.p(pts))
        c.mat(sole, sole_mat, bevel=0.04, tex=0.5, seed=k + 3)
        c.shaded(erode(sole, 0.04), darken(MATERIALS[sole_mat][0], 0.25), "matte", bevel=0.03, tex=0.4, seed=k + 9)
        straps = [taper(tf.p([(0.0, -0.62), (0.2 * mirror, -0.2)]), 0.035, 0.05), taper(tf.p([(0.0, -0.62), (-0.17 * mirror, -0.18)]), 0.035, 0.05),
                  taper(tf.p([(-0.2, 0.3), (0.2, 0.22)]), 0.06, 0.06), taper(tf.p([(-0.19, 0.5), (0.2, 0.44)]), 0.06, 0.06)]
        if laces:
            straps += [taper(tf.p(bezier((-0.18, 0.4), (-0.35, 0.2), (-0.3, -0.05), (-0.42, -0.25))), 0.035, 0.02),
                       taper(tf.p(bezier((0.18, 0.35), (0.35, 0.15), (0.3, -0.05), (0.42, -0.25))), 0.035, 0.02)]
        c.mat(union(*straps), strap_mat, bevel=0.025, outline=0.014)
        c.mat(circle(*tf.pt(0.0, -0.6), 0.05), "bronze" if strap_mat != "gold" else "gold", shadow=False, outline=0.008)
        if wings:
            for side in (mirror,):
                wx, wy = tf.pt(0.18 * side, 0.6)
                wtf = Tf(0.8, wx, wy, -35 * side, sy=None)
                wing = poly(wtf.p([(side * 0.0, 0.0)] + [(side * px, py) for px, py in bezier((0.0, 0.0), (0.3, -0.35), (0.7, -0.45), (1.0, -0.4))]
                                  + [(side * 0.8, -0.25), (side * 0.9, -0.15), (side * 0.65, -0.05), (side * 0.72, 0.05), (side * 0.4, 0.08)]))
                c.mat(wing, "bone", bevel=0.03, outline=0.014)
                for j in range(3):
                    ink_line(c, inter(line(wtf.p([(side * (0.3 + j * 0.2), -0.05), (side * (0.4 + j * 0.2), -0.3)]), 0.012), wing), 0.5)


def b_rope(c, **_):
    _sandal(c, "darkleather", "linen")


def b_papyrus(c, **_):
    _sandal(c, "papyrus", "papyrus", laces=False)


def b_fur(c, **_):
    boot = _boot()
    c.mat(boot, "leather", bevel=0.06, tex=0.3)
    cuff = blob_band(-0.47, -0.85, 0.31, -0.5)
    c.mat(cuff, "fur", bevel=0.06, tex=0.9, seed=8)
    for k in range(3):
        ink_line(c, inter(line([(-0.4 + k * 0.08, 0.3), (0.2 + k * 0.08, 0.15)], 0.02), boot), 0.0)
    c.mat(line([(-0.45, 0.0), (0.27, -0.1)], 0.05), "darkleather", shadow=False, outline=0.01)
    c.mat(_sole(), "darkleather", shadow=False)


def blob_band(x0, y0, x1, y1):
    rng = np.random.default_rng(3)
    cs = []
    for k in range(9):
        t = k / 8
        cs.append(circle(x0 + (x1 - x0) * t, (y0 + y1) / 2 + rng.uniform(-0.04, 0.04), (y1 - y0) / 2 + rng.uniform(0.0, 0.05)))
    return union(*cs)


def b_tabi(c, **_):
    boot = _boot(top=-0.6)
    c.mat(boot, "cloth_blue", bevel=0.06, tex=0.3)
    c.over(line([(0.62, 0.42), (0.55, 0.74)], 0.025), col((20, 20, 40)), 0.8)
    for k in range(4):
        c.mat(trect(Tf(), -0.45, -0.45 + k * 0.18, 0.27, -0.4 + k * 0.18, 0.02), "lacquer_black", shadow=False, outline=0.008)
    c.mat(_sole(), "darkwood", shadow=False)
    c.mat(line([(-0.5, 0.25), (0.3, 0.25)], 0.04), "linen", shadow=False, outline=0.008)


def b_greaves(c, **_):
    greave = poly(bezier((-0.35, -0.92), (0.1, -0.95), (0.4, -0.7), (0.32, -0.2)) + bezier((0.32, -0.2), (0.4, 0.2), (0.3, 0.55), (0.15, 0.75)) + [(-0.25, 0.75)] + bezier((-0.25, 0.75), (-0.38, 0.4), (-0.42, -0.2), (-0.35, -0.92)))
    c.mat(greave, "bronze", bevel=0.08)
    for yy in (-0.55, 0.45):
        c.mat(inter(line([(-0.6, yy), (0.6, yy - 0.05)], 0.07), dilate(greave, 0.04)), "darkleather", shadow=False, outline=0.01)
    c.shaded(ellipse(0.05, -0.3, 0.2, 0.3), MATERIALS["bronze"][0], "metal", hi=MATERIALS["bronze"][1], bevel=0.08)
    c.over(line(bezier((0.0, -0.85), (0.15, -0.6), (0.15, 0.2), (0.0, 0.65)), 0.015), col((90, 50, 20)), 0.5)


def b_talaria(c, **_):
    _sandal(c, "gold", "gold", wings=True)


# ---------------------------------------------------------------- belts

def _belt_band(c, mat, y=0.0, h=0.22, sag=0.18, tex=0.3):
    top = bezier((-0.98, y - h - 0.05), (-0.4, y - h + sag), (0.4, y - h + sag), (0.98, y - h - 0.05))
    bot = bezier((0.98, y + h - 0.05), (0.4, y + h + sag), (-0.4, y + h + sag), (-0.98, y + h - 0.05))
    m = poly(top + bot)
    c.mat(m, mat, bevel=0.05, tex=tex)
    return m


def e_rope(c, **_):
    pts = bezier((-0.98, -0.05), (-0.4, 0.2), (0.4, 0.2), (0.98, -0.05))
    m = line(pts, 0.16)
    c.mat(m, "linen", bevel=0.04)
    for k in range(0, len(pts), 2):
        x, y = pts[k]
        ink_line(c, inter(line([(x - 0.05, y - 0.08), (x + 0.05, y + 0.08)], 0.02), m), 0.5)
    knot = union(circle(0.05, 0.12, 0.14), line([(0.05, 0.2), (-0.1, 0.75)], 0.1), line([(0.1, 0.2), (0.25, 0.7)], 0.1))
    c.mat(knot, "linen", bevel=0.04)
    for (x, y) in ((-0.1, 0.78), (0.25, 0.73)):
        c.mat(circle(x, y, 0.07), "linen", shadow=False, outline=0.01)


def e_sash(c, **_):
    m = _belt_band(c, "linen", h=0.2)
    for k in range(-8, 9):
        c.over(inter(line([(k * 0.12, -0.5), (k * 0.12 + 0.05, 0.5)], 0.05), m), col((40, 70, 170)) if k % 2 else col((230, 180, 60)), 0.8)
    for sx in (-0.15, 0.12):
        tail = poly([(sx - 0.08, 0.2), (sx + 0.08, 0.2), (sx + 0.12, 0.9), (sx - 0.04, 0.95)])
        c.mat(tail, "linen", outline=0.012)
        c.over(inter(line([(sx - 0.1, 0.85), (sx + 0.15, 0.85)], 0.05), tail), col((40, 70, 170)), 0.8)
    c.mat(circle(0, 0.15, 0.12), "gold", outline=0.012)


def e_wolfhide(c, **_):
    fur = _belt_band(c, "fur", y=-0.1, h=0.3, tex=0.9)
    m = _belt_band(c, "leather", y=0.0, h=0.15)
    buckle = ring(0, 0.18, 0.18, 0.06, 1.0)
    c.mat(buckle, "iron", outline=0.012)
    c.mat(trect(Tf(), -0.02, 0.0, 0.02, 0.36), "iron", shadow=False)
    c.mat(poly([(0.55, -0.1), (0.75, 0.0), (0.65, 0.15), (0.75, 0.3), (0.55, 0.35)]), "bone", outline=0.01)


def e_obi(c, **_):
    m = _belt_band(c, "cloth_red", h=0.28, tex=0.2)
    for k in range(-3, 4):
        c.over(inter(line([(-1, -0.12 + k * 0.0), (1, -0.12 + k * 0.0)], 0.0), m), col((0, 0, 0)), 0.0)
    c.over(inter(union(line([(-1, -0.1), (1, -0.1)], 0.03), line([(-1, 0.35), (1, 0.35)], 0.03)), m), col((230, 180, 60)), 0.85)
    bow = union(ellipse(-0.25, 0.1, 0.28, 0.2, -15), ellipse(0.25, 0.1, 0.28, 0.2, 15))
    c.mat(bow, "cloth_red", bevel=0.05)
    c.mat(trect(Tf(), -0.1, -0.08, 0.1, 0.3, 0.04), "gold", outline=0.01)
    c.mat(line([(0.0, 0.32), (0.25, 0.85)], 0.06), "gold", outline=0.01)


def e_zoster(c, **_):
    m = _belt_band(c, "leather", h=0.2)
    for k in range(-3, 4):
        x = k * 0.27
        y = 0.13 * (1 - (x / 1.0) ** 2) - 0.05
        c.mat(trect(Tf(1, x, y, 0), -0.1, -0.13, 0.1, 0.13, 0.03), "bronze", shadow=False, outline=0.01)
        c.mat(circle(x, y, 0.035), "bronze", shadow=False, outline=0.006)


def e_storm(c, **_):
    m = _belt_band(c, "darksteel", h=0.22)
    for k in range(-4, 5):
        c.mat(circle(k * 0.22, 0.12 * (1 - (k * 0.22) ** 2) - 0.12, 0.03), "silver", shadow=False, outline=0.006)
    buckle = trect(Tf(), -0.24, -0.2, 0.24, 0.38, 0.06)
    c.mat(buckle, "steel", outline=0.014)
    bolt = poly([(0.05, -0.12), (-0.12, 0.1), (0.0, 0.1), (-0.06, 0.3), (0.13, 0.05), (0.01, 0.05)])
    c.over(bolt, col((90, 160, 255)))
    c.glow(bolt, col((90, 160, 255)), 0.06, 0.6)


# ---------------------------------------------------------------- amulets (cord / chain + pendant)

def _necklace(c, mat="gold", chain=True, y_end=0.05):
    pts = bezier((-0.62, -0.92), (-0.62, -0.3), (-0.2, y_end), (0, y_end)) + bezier((0, y_end), (0.2, y_end), (0.62, -0.3), (0.62, -0.92))
    if chain:
        for i in range(0, len(pts), 3):
            x, y = pts[i]
            c.mat(ring(x, y, 0.035, 0.018, 1.0 if i % 2 else 0.6), mat, shadow=False, outline=0.005)
    else:
        c.mat(line(pts, 0.035), mat, shadow=False, outline=0.008)


def a_clay(c, **_):
    _necklace(c, "leather", chain=False)
    d = circle(0, 0.38, 0.45)
    c.mat(d, "clay", bevel=0.06, tex=0.4)
    sp = [(0 + math.cos(t) * 0.05 * t, 0.38 + math.sin(t) * 0.05 * t) for t in np.linspace(0.3, 7.5, 60)]
    ink_line(c, line(sp, 0.035), 0.6, (80, 40, 20))


def a_scarab(c, **_):
    _necklace(c, "gold")
    m_scarab(c, neutral_pal(), s=0.6, x=0, y=0.4, material="lapis", glow=False, wings=True)


def a_hammer(c, **_):
    _necklace(c, "leather", chain=False, y_end=-0.15)
    head = poly([(-0.45, -0.05), (0.45, -0.05), (0.38, 0.28), (0.15, 0.3), (0.1, 0.25), (-0.1, 0.25), (-0.15, 0.3), (-0.38, 0.28)])
    handle = trect(Tf(), -0.08, 0.25, 0.08, 0.85, 0.03)
    c.mat(handle, "silver", bevel=0.03)
    c.mat(head, "silver", bevel=0.05)
    for k in range(3):
        ink_line(c, inter(line([(-0.3 + k * 0.3, 0.05), (-0.25 + k * 0.3, 0.2)], 0.02), head), 0.5)
    c.mat(ring(0, -0.1, 0.07, 0.03), "silver", shadow=False)


def a_magatama(c, **_):
    _necklace(c, "leather", chain=False)
    body = circle(0.02, 0.45, 0.32)
    tail = poly(bezier((0.34, 0.45), (0.32, 0.85), (0.0, 0.95), (-0.25, 0.88)) + bezier((-0.25, 0.88), (-0.05, 0.85), (0.1, 0.7), (-0.15, 0.6)))
    m = union(body, tail)
    m = sub(m, circle(0.02, 0.38, 0.07))
    c.mat(m, "jade", bevel=0.08)


def a_gorgon(c, **_):
    _necklace(c, "gold")
    disk = circle(0, 0.38, 0.5)
    c.mat(disk, "gold", bevel=0.06)
    for k in range(12):
        a = math.radians(k * 30)
        sn = taper(bezier((math.cos(a) * 0.3, 0.38 + math.sin(a) * 0.3), (math.cos(a + 0.4) * 0.45, 0.38 + math.sin(a + 0.4) * 0.45), (math.cos(a - 0.2) * 0.52, 0.38 + math.sin(a - 0.2) * 0.52), (math.cos(a) * 0.6, 0.38 + math.sin(a) * 0.6)), 0.04, 0.015)
        c.mat(sn, "gold", shadow=False, outline=0.008)
    face = circle(0, 0.4, 0.3)
    c.mat(face, "gold", bevel=0.06, shadow=False)
    for sx in (-1, 1):
        c.over(ellipse(sx * 0.11, 0.33, 0.06, 0.04), col((60, 30, 10)))
    c.over(taper([(-0.1, 0.55), (0, 0.6), (0.1, 0.55)], 0.02), col((60, 30, 10)))


def a_wedjat(c, **_):
    _necklace(c, "gold")
    tf = Tf(0.8, 0, 0.35, 0)
    MOTIFS["eye"](c, neutral_pal((40, 160, 190)), s=0.55, x=0, y=0.3, iris=(30, 50, 140))
    tear = taper([(-0.05, 0.48), (-0.1, 0.7), (-0.18, 0.82)], 0.04, 0.025)
    curl = taper(bezier((0.08, 0.48), (0.2, 0.7), (0.4, 0.72), (0.38, 0.6)), 0.035, 0.02)
    brow = taper(bezier((-0.5, 0.0), (-0.2, -0.08), (0.2, -0.08), (0.5, 0.02)), 0.04, 0.04)
    c.mat(union(tear, curl, brow), "lapis", outline=0.01)


# ---------------------------------------------------------------- rings (seen at an angle)

def _ring(c, mat, r=0.62, w=0.14, ry=0.55, y=0.18):
    back = inter(ring(0, y, r, w, ry), (UY < y).astype(np.float32))
    c.mat(back, mat, bevel=0.03)
    c.over(ellipse(0, y, r - w / 2, (r - w / 2) * ry), col((0, 0, 0)), 0.0)
    front = inter(ring(0, y, r, w, ry), (UY >= y).astype(np.float32))
    band = union(ring(0, y + 0.06, r, w * 1.2, ry))
    front = inter(band, (UY >= y - 0.02).astype(np.float32))
    c.mat(front, mat, bevel=0.04)
    return y


def r_copper(c, **_):
    _ring(c, "copper")


def r_shen(c, **_):
    _ring(c, "gold", r=0.55, y=0.32)
    shen = ring(0, -0.25, 0.3, 0.1)
    bar = trect(Tf(), -0.38, 0.0, 0.38, 0.12, 0.03)
    c.mat(union(shen, bar), "gold", bevel=0.04)
    c.mat(circle(0, -0.25, 0.18), "lapis", outline=0.01)


def r_oath(c, **_):
    y = _ring(c, "silver", r=0.7, w=0.2, ry=0.5)
    for k in range(10):
        x = -0.6 + k * 0.13
        c.over(inter(line([(x, 0.3), (x + 0.08, 0.5)], 0.015), (UY > y).astype(np.float32) * ring(0, y + 0.06, 0.7, 0.24, 0.5)), col((60, 60, 70)), 0.6)
    for sx in (-1, 1):
        c.mat(circle(sx * 0.7, y + 0.02, 0.09), "silver", outline=0.01)


def r_jade(c, **_):
    _ring(c, "jade", w=0.2)


def r_signet(c, **_):
    _ring(c, "gold", r=0.52, y=0.38)
    face = ellipse(0, -0.2, 0.36, 0.3)
    c.mat(face, "gold", bevel=0.06)
    inner = ellipse(0, -0.2, 0.26, 0.21)
    c.shaded(inner, (150, 40, 30), "gloss", bevel=0.04)
    for sx in (-1, 1):
        for k in range(4):
            leaf = ellipse(sx * (0.12 + 0.02 * k), -0.08 - k * 0.07, 0.025, 0.05, sx * (30 + k * 10))
            c.over(leaf, col((240, 200, 90)))


def r_ouroboros(c, **_):
    y = 0.15
    pts = arc_pts(0, y, 0.62, 200, 520, 70, ry=0.55)
    body = taper(pts, 0.03, 0.11)
    c.mat(body, "gold", bevel=0.04)
    for i in range(4, len(pts) - 4, 4):
        x, yy = pts[i]
        c.over(circle(x, yy, 0.02), col((120, 70, 20)), 0.6)
    hx, hy = pts[-1]
    head = ellipse(hx + 0.04, hy, 0.15, 0.1, 10)
    c.mat(head, "gold", outline=0.012)
    c.mat(circle(hx + 0.08, hy - 0.03, 0.03), "emerald", shadow=False, outline=0.005)


# ---------------------------------------------------------------- relics

def l_figurine(c, **_):
    head = ellipse(0, -0.68, 0.17, 0.22)
    body = poly([(-0.12, -0.48), (0.12, -0.48), (0.4, -0.3), (0.3, 0.05), (0.22, 0.75), (0.05, 0.85), (-0.05, 0.85), (-0.22, 0.75), (-0.3, 0.05), (-0.4, -0.3)])
    m = union(head, body)
    c.mat(m, "clay", bevel=0.06, tex=0.4)
    c.over(line([(-0.28, -0.05), (0.28, -0.05)], 0.03), col((90, 40, 20)), 0.6)
    c.over(line([(0, 0.15), (0, 0.8)], 0.02), col((90, 40, 20)), 0.6)
    base = trect(Tf(), -0.35, 0.8, 0.35, 0.95, 0.04)
    c.mat(base, "stone")


def l_canopic(c, **_):
    jar = poly(bezier((-0.25, -0.2), (-0.6, -0.1), (-0.55, 0.6), (-0.3, 0.9)) + [(0.3, 0.9)] + bezier((0.3, 0.9), (0.55, 0.6), (0.6, -0.1), (0.25, -0.2)))
    c.mat(jar, "stone", bevel=0.07, tex=0.3, hi=(250, 245, 230))
    c.shaded(jar, (220, 210, 190), "gloss", bevel=0.07)
    for k in range(3):
        c.over(inter(line([(-1, 0.15 + k * 0.18), (1, 0.15 + k * 0.18)], 0.025), jar), col((40, 70, 170)), 0.7)
    head = poly([(-0.3, -0.15), (-0.28, -0.45), (-0.25, -0.88), (-0.12, -0.55), (0.12, -0.55), (0.25, -0.88), (0.28, -0.45), (0.3, -0.15)])
    snout = poly([(0.15, -0.45), (0.55, -0.3), (0.5, -0.22), (0.15, -0.2)])
    c.mat(union(head, snout), "lacquer_black", bevel=0.05)
    c.over(ellipse(0.05, -0.4, 0.05, 0.025), col((230, 190, 80)))


def l_runestone(c, **_):
    stone = poly([(-0.42, 0.92), (-0.52, 0.2), (-0.45, -0.55), (-0.15, -0.9), (0.3, -0.85), (0.5, -0.4), (0.48, 0.3), (0.42, 0.92)])
    c.mat(stone, "stone", bevel=0.07, tex=0.8, seed=14)
    band = taper(bezier((-0.3, 0.8), (-0.45, -0.2), (0.0, -0.8), (0.35, -0.6)), 0.05, 0.05)
    c.over(inter(band, stone), col((150, 40, 34)), 0.7)
    for k, ch in enumerate("ᛟᚱᛞ"):
        mk = text_mask(ch, 0.05, -0.3 + k * 0.38, 0.3, name="seguisym.ttf")
        c.over(dilate(mk, 0.01), col((40, 36, 34)), 0.7)
        c.over(mk, col((170, 60, 50)), 0.9)


def l_omamori(c, **_):
    bag = poly([(-0.4, -0.45), (0.4, -0.45), (0.45, 0.85), (-0.45, 0.85)])
    top = poly([(-0.4, -0.45), (0, -0.7), (0.4, -0.45)])
    m = union(bag, top)
    c.mat(m, "cloth_red", bevel=0.05, tex=0.3)
    c.over(inter(trect(Tf(), -0.3, -0.25, 0.3, 0.7, 0.03), m), col((230, 180, 60)), 0.25)
    for k, ch in enumerate("守"):
        mk = text_mask(ch, 0, 0.22, 0.5, name="msgothic.ttc")
        c.over(mk, col((240, 200, 90)), 0.95)
    knot = union(ring(-0.1, -0.75, 0.09, 0.04), ring(0.1, -0.75, 0.09, 0.04))
    c.mat(union(knot, line([(0, -0.75), (-0.08, -0.95)], 0.04), line([(0, -0.75), (0.08, -0.95)], 0.04)), "gold", outline=0.01)


def l_laurel(c, **_):
    for sx in (-1, 1):
        pts = arc_pts(0, 0.0, 0.7, 90 + sx * 15, 90 + sx * 165, 20)
        c.mat(line(pts, 0.04), "gold", shadow=False, outline=0.008)
        for i in range(1, len(pts), 2):
            x, y = pts[i]
            ang = math.degrees(math.atan2(y, x))
            for side in (-1, 1):
                lf = ellipse(x + math.cos(math.radians(ang + side * 50)) * 0.1, y + math.sin(math.radians(ang + side * 50)) * 0.1, 0.11, 0.045, ang + side * 50)
                c.mat(lf, "gold", outline=0.01, bevel=0.025)
    c.mat(union(ellipse(-0.08, 0.72, 0.1, 0.06, 30), ellipse(0.08, 0.72, 0.1, 0.06, -30)), "cloth_red", outline=0.01)


def l_shard(c, **_):
    c.glow(circle(0, 0, 0.6), col((255, 220, 150)), 0.2, 0.5)
    shard = poly([(0.05, -0.95), (0.35, -0.35), (0.25, 0.55), (-0.05, 0.9), (-0.3, 0.4), (-0.32, -0.3)])
    c.mat(shard, "crystal", bevel=0.04, hi=WHITE)
    c.shaded(poly([(0.05, -0.95), (0.35, -0.35), (0.25, 0.55), (0.0, 0.0)]), (250, 240, 220), "gloss", bevel=0.03)
    for (x0, y0, x1, y1) in ((-0.32, -0.3, 0.35, -0.35), (-0.3, 0.4, 0.25, 0.55)):
        band = taper([(x0 - 0.05, y0), (x1 + 0.05, y1)], 0.05, 0.05)
        c.mat(inter(dilate(shard, 0.03), band), "gold", shadow=False, outline=0.01)
    sparkle(c, 0.25, -0.55, 0.18, col((255, 240, 200)))


ITEM_DRAWERS = {
    "Weapon": {"bronze_kopis": w_kopis, "sickle_khopesh": w_khopesh, "runed_seax": w_seax, "tamahagane_katana": w_katana,
               "orichalcum_xiphos": w_xiphos, "was_sceptre": w_was},
    "Offhand": {"wicker_pelte": o_pelte, "papyrus_codex": o_codex, "linden_shield": o_round_shield, "shrine_mirror": o_mirror,
                "hoplite_aspis": o_aspis, "golden_ankh": o_ankh},
    "Helm": {"leather_cap": h_leather_cap, "linen_nemes": h_nemes, "spangenhelm": h_spangenhelm, "lacquered_kabuto": h_kabuto,
             "corinthian_helm": h_corinthian, "atef_crown": h_atef},
    "Chest": {"linothorax": c_linothorax, "faience_scale": c_scale, "ringmail_byrnie": c_byrnie, "o_yoroi": c_oyoroi,
              "muscle_cuirass": c_muscle, "gilded_kalasiris": c_kalasiris},
    "Gloves": {"hide_wraps": g_hide, "embalmer_gloves": g_embalmer, "iron_gauntlets": g_iron, "kote_sleeves": g_kote,
               "pankration_cestus": g_cestus, "einherjar_gauntlets": g_einherjar},
    "Boots": {"rope_sandals": b_rope, "papyrus_sandals": b_papyrus, "fur_turnshoes": b_fur, "warrior_tabi": b_tabi,
              "bronze_greaves": b_greaves, "winged_talaria": b_talaria},
    "Belt": {"rope_girdle": e_rope, "pharaoh_sash": e_sash, "wolfhide_belt": e_wolfhide, "silk_obi": e_obi,
             "hoplite_zoster": e_zoster, "storm_iron_girdle": e_storm},
    "Amulet": {"clay_amulet": a_clay, "scarab_amulet": a_scarab, "hammer_pendant": a_hammer, "jade_magatama": a_magatama,
               "gorgoneion": a_gorgon, "wedjat_amulet": a_wedjat},
    "Ring": {"copper_band": r_copper, "shen_ring": r_shen, "oath_ring": r_oath, "jade_ring": r_jade,
             "olympian_signet": r_signet, "ouroboros_band": r_ouroboros},
    "Relic": {"votive_figurine": l_figurine, "canopic_jar": l_canopic, "rune_stone": l_runestone, "omamori_charm": l_omamori,
              "laurel_idol": l_laurel, "pantheon_shard": l_shard},
}
ITEM_TABLE = {iid: fn for slot in ITEM_DRAWERS.values() for iid, fn in slot.items()}


def item_bases():
    text = open(os.path.join(luadata.SHARED, "Online", "ItemBases.lua"), encoding="utf-8").read()
    return re.findall(r'base\("(\w+)", "([^"]+)", "(\w+)", (\d+), "(\w+)"', text)


def paint_item(ident, data):
    c = Canvas()
    ITEM_TABLE[ident](c)
    # a faint neutral backlight so dark objects separate from dark cells
    return c


# ==================================================================================================== runes

RUNE_STYLE = {
    # id: (colour, glyph motif, params)
    "Fury": ((235, 60, 50), "slash", {"n": 3, "claw": True, "gap": 0.3, "w": 0.13, "s": 0.55, "a": -55}),
    "Swiftness": ((60, 220, 200), "chevrons", {}),
    "Leech": ((200, 20, 60), "drops", {"n": 1, "s": 0.55, "y": 0.05}),
    "Ember": ((255, 130, 40), "flame", {"s": 0.6, "y": 0.1, "tongues": 3}),
    "Frost": ((120, 210, 255), "snowflake", {"s": 0.55}),
    "Storm": ((140, 180, 255), "lightning", {"a": -60, "glyph": True, "s": 0.62, "length": 1.9}),
    "Echo": ((190, 120, 255), "echo", {}),
    "Aegis": ((240, 200, 90), "shield", {"s": 0.5, "style": "heater", "material": "gold", "emblem": "cross"}),
    "Nemesis": ((150, 40, 60), "skull", {"s": 0.48, "material": "bone"}),
    "Overture": ((255, 120, 200), "notes", {"s": 0.5, "n": 2}),
    "Sunder": ((230, 120, 40), "sunder", {}),
    "Quickening": ((120, 255, 140), "feather", {"s": 0.6, "a": -50}),
    "Signature": ((255, 200, 80), "star", {"s": 0.6, "points": 5}),
}


def rune_ids():
    path = os.path.join(luadata.SHARED, "Online", "Runes.lua")
    if not os.path.exists(path):
        return ["Fury", "Swiftness", "Leech", "Ember", "Frost", "Storm", "Echo"], []
    text = open(path, encoding="utf-8").read()
    gen = text[text.index("local GENERIC"):text.index("local list")]
    generic = re.findall(r'\{ Id = "(\w+)", Name = "', gen)
    boons = open(os.path.join(luadata.SHARED, "Trials", "Boons.lua"), encoding="utf-8").read()
    sig = re.findall(r'Id = "(\w+)", God = "(\w+)", Champion = "(\w+)", Name = "([^"]+)", Kind = "Ability".*?Effect = \{ Ability = "(\w+)"', boons, re.S)
    return generic, sig


GOD_COLORS = {"Helios": (255, 166, 48), "Winter": (110, 200, 255), "Zeus": (120, 170, 255), "Demeter": (96, 200, 96),
              "Ares": (205, 30, 45), "Hermes": (40, 220, 220)}


def _rune_stone(c, color, seed=1):
    color = col(color)
    shape = poly([(0, -0.92), (0.68, -0.48), (0.72, 0.42), (0.05, 0.92), (-0.7, 0.5), (-0.74, -0.42)])
    c.glow(shape, color, 0.18, 0.55)
    c.shadow(shape)
    c.outline(shape, 0.022)
    c.shaded(shape, (62, 60, 72), "matte", bevel=0.08, tex=0.7, seed=seed, spec=0.35)
    inner = erode(shape, 0.1)
    c.over(np.clip(shape - inner, 0, 1), col((30, 28, 36)), 0.35)
    c.screen(inner * radial(0, 0, 0.9) ** 1.5, sat(color, 1, 0.5), 0.6)
    for k in range(3):
        a = math.radians(30 + k * 120)
        crack = taper([(math.cos(a) * 0.68, math.sin(a) * 0.62), (math.cos(a) * 0.48, math.sin(a) * 0.45 + 0.04)], 0.02, 0.004)
        c.over(crack, col((20, 18, 24)), 0.6)
    return shape


def paint_rune(ident, data):
    c = Canvas()
    if data.get("ability"):
        # signature rune: the ability's own icon set into a gold-rimmed gem, tinted by its god
        color = col(GOD_COLORS.get(data["god"], (255, 200, 80)))
        shape = poly([(0, -0.95), (0.8, 0.0), (0, 0.95), (-0.8, 0.0)])
        c.glow(shape, color, 0.2, 0.8)
        c.shadow(shape)
        c.outline(shape, 0.02)
        c.mat(shape, "gold", shadow=False, outline=0, bevel=0.06)
        inner = erode(shape, 0.12)
        path = os.path.join(engine_out(), "Ability", data["ability"] + ".png")
        if os.path.exists(path):
            ab = Image.open(path).convert("RGB").resize((engine.N, engine.N), Image.LANCZOS)
            arr = np.asarray(ab, dtype=np.float32) / 255
            # zoom on the icon's centre
            zoom = Image.fromarray((arr * 255).astype(np.uint8)).crop((int(engine.N * 0.16),) * 2 + (int(engine.N * 0.84),) * 2).resize((engine.N, engine.N), Image.LANCZOS)
            arr = np.asarray(zoom, dtype=np.float32) / 255
            c.over(inner, arr)
        c.over(np.clip(inner - erode(inner, 0.03), 0, 1), col((30, 20, 8)), 0.8)
        c.screen(inner * np.clip(0.5 - UY * 0.6 - UX * 0.4, 0, 1) * 0.5, WHITE, 0.5)
        for (x, y) in ((0, -0.86), (0.72, 0), (0, 0.86), (-0.72, 0)):
            c.mat(poly(star_pts(x, y, 0.09, 0.04, 4, -90)), "ruby" if (x, y) == (0, -0.86) else "gold", shadow=False, outline=0.008)
        return c
    color, motif, params = RUNE_STYLE.get(ident, RUNE_STYLE["Signature"])
    _rune_stone(c, color, seed=len(ident))
    pal = neutral_pal(color)
    pal["main"] = col(color)
    if motif == "chevrons":
        for k in range(3):
            m = taper([(-0.35 + k * 0.25, -0.38), (-0.05 + k * 0.25, 0.0), (-0.35 + k * 0.25, 0.38)], 0.05, 0.05, w_mid=0.06)
            c.energy(m, color, halo=0.08)
    elif motif == "echo":
        for k in range(3):
            c.energy(ring(0, 0, 0.16 + k * 0.17, 0.045 - k * 0.008), color, halo=0.06, core=0.7 - k * 0.2)
        c.energy(circle(0, 0, 0.07), color)
    elif motif == "sunder":
        c.energy(taper([(-0.45, -0.45), (0.0, 0.0), (0.45, 0.45)], 0.02, 0.02, w_mid=0.07), color, halo=0.1)
        for sx, sy in ((-0.25, 0.2), (0.25, -0.2)):
            shard = poly([(sx - 0.18, sy), (sx, sy - 0.2), (sx + 0.18, sy), (sx, sy + 0.2)])
            c.energy(shard, color, halo=0.06, core=0.5)
    else:
        MOTIFS[motif](c, pal, **params)
    return c


def engine_out():
    return os.path.join(luadata.ROBLOX, "assets", "icons")


# ==================================================================================================== currencies

def paint_currency(ident, data):
    c = Canvas()
    pal = neutral_pal((255, 200, 80))
    if ident == "Gold":
        c.glow(circle(0, 0.1, 0.7), col((255, 190, 60)), 0.2, 0.5)
        coin_stack(c, -0.32, 0.72, 6, 0.36)
        coin_stack(c, 0.38, 0.8, 3, 0.36)
        m_coin(c, pal, s=0.4, x=0.15, y=-0.4, tilt=0)
        sparkle(c, 0.5, -0.7, 0.18, col((255, 240, 190)))
    elif ident == "Essence":
        color = col((170, 110, 255))
        c.glow(circle(0, 0, 0.7), color, 0.25, 0.8)
        pal["main"] = color
        flame = poly([(0, -0.92)] + bezier((0, -0.92), (0.55, -0.4), (0.62, 0.15), (0.35, 0.55)) + bezier((0.35, 0.55), (0.1, 0.8), (-0.1, 0.8), (-0.35, 0.55)) + bezier((-0.35, 0.55), (-0.62, 0.15), (-0.55, -0.4), (0, -0.92)))
        c.energy(flame, color, core=0.8, halo=0.15, inner=0.12)
        gem = poly([(0, -0.35), (0.25, 0.05), (0, 0.45), (-0.25, 0.05)])
        c.mat(gem, "crystal", shadow=False, outline=0.012)
        c.screen(gem * 0.5, color, 0.8)
        for (x, y, r) in ((0.6, -0.6, 0.12), (-0.62, -0.3, 0.08), (0.55, 0.5, 0.07)):
            sparkle(c, x, y, r, lighten(color, 0.4))
    elif ident == "Echo":
        color = col((90, 230, 255))
        c.glow(circle(0, 0, 0.75), color, 0.22, 0.7)
        for k in range(3):
            pts = arc_pts(0, 0, 0.78 - k * 0.12, k * 120, k * 120 + 250, 40)
            c.energy(taper(pts, 0.005, 0.045), color, halo=0.05, core=0.6)
        orb = circle(0, 0, 0.38)
        c.energy(orb, color, core=0.6, halo=0.15, inner=0.1)
        for k in range(6):
            a = k * 60 - 90
            sp = poly(star_pts(math.cos(math.radians(a)) * 0.18, math.sin(math.radians(a)) * 0.18, 0.05, 0.02, 4))
            c.screen(sp, WHITE, 0.6)
        sparkle(c, 0, 0, 0.32, WHITE)
    return c


def coin_stack(c, x, y_bottom, n, r, h=0.09, ry=0.35):
    """A stack of n flat coins seen from slightly above."""
    for k in range(n):
        y = y_bottom - k * h
        jitter = ((k * 37) % 7 - 3) * 0.008
        edge = union(ellipse(x + jitter, y, r, r * ry), trect(Tf(), x + jitter - r, y - h * 0.9, x + jitter + r, y), ellipse(x + jitter, y - h * 0.9, r, r * ry))
        c.mat(edge, "gold", shadow=(k == 0), outline=0.012, bevel=0.02)
        for j in range(-6, 7):
            c.over(inter(line([(x + jitter + j * r / 7, y - h), (x + jitter + j * r / 7, y + r * ry)], 0.008), edge), col((140, 90, 20)), 0.35)
        face = ellipse(x + jitter, y - h * 0.9, r * 0.98, r * ry * 0.98)
        c.shaded(face, MATERIALS["gold"][0], "metal", hi=MATERIALS["gold"][1], bevel=0.02)
        c.over(ring(x + jitter, y - h * 0.9, r * 0.75, 0.015, ry), col((150, 100, 30)), 0.5)


# ==================================================================================================== map markers

def _badge(c, rim=(230, 190, 90), fill=(30, 26, 34), r=0.8):
    disk = circle(0, 0, r)
    c.shadow(disk, 0.02, 0.05, 0.04, 0.7)
    c.outline(disk, 0.03)
    c.mat(disk, "gold", shadow=False, outline=0, bevel=0.05)
    inner = circle(0, 0, r - 0.12)
    c.over(inner, col(fill))
    c.over(inner * (1 - radial(0, -0.2, r)) * 0.0, col((0, 0, 0)))
    c.screen(inner * radial(0, -0.25, r) ** 1.5, sat(col(rim), 1, 0.5), 0.5)
    return inner


def paint_marker(ident, data):
    c = Canvas()
    if ident == "Player":
        arrow = poly([(0, -0.9), (0.62, 0.75), (0, 0.4), (-0.62, 0.75)])
        c.glow(arrow, col((90, 220, 255)), 0.12, 0.9)
        c.shadow(arrow)
        c.outline(arrow, 0.04, (8, 10, 20))
        c.shaded(arrow, (90, 220, 255), "gloss", hi=WHITE, bevel=0.06)
        c.screen(poly([(0, -0.9), (0.62, 0.75), (0, 0.4)]), WHITE, 0.25)
        return c
    styles = {
        "Waypoint": (90, 200, 255), "Camp": (230, 80, 60), "Boss": (200, 60, 255), "Gate": (150, 120, 255),
        "Town": (240, 200, 110), "Quest": (255, 210, 60), "QuestTurnIn": (255, 210, 60), "Vendor": (255, 200, 80),
        "Oracle": (190, 140, 255), "Stash": (255, 170, 70), "Npc": (230, 220, 200), "Party": (110, 230, 140),
    }
    color = col(styles[ident])
    _badge(c, color)
    pal = neutral_pal(color)
    pal["main"] = color
    if ident == "Waypoint":
        ob = poly([(-0.14, 0.45), (-0.1, -0.35), (0, -0.55), (0.1, -0.35), (0.14, 0.45)])
        c.glow(ob, color, 0.12, 0.9)
        c.mat(ob, "stone", shadow=False, outline=0.015)
        c.energy(poly(star_pts(0, -0.1, 0.1, 0.04, 4)), color, halo=0.05)
        c.energy(ring(0, 0.45, 0.38, 0.05, 0.35), color, halo=0.08)
    elif ident == "Camp":
        MOTIFS["sword"](c, pal, s=0.62, x=0, y=0, a=-50, glow=color)
        MOTIFS["sword"](c, pal, s=0.62, x=0, y=0, a=-130, glow=color)
    elif ident == "Boss":
        m_skull(c, pal, s=0.5, x=0, y=0.1, horns=True)
    elif ident == "Gate":
        arch = sub(trect(Tf(), -0.48, -0.5, 0.48, 0.55, 0.0), poly([(-0.3, 0.55), (-0.3, -0.05)] + arc_pts(0, -0.05, 0.3, 180, 360, 20) + [(0.3, 0.55)]))
        arch = union(arch, poly(arc_pts(0, -0.05, 0.48, 180, 360, 20) + [(0.48, -0.05), (-0.48, -0.05)]))
        arch = sub(arch, poly([(-0.3, 0.55), (-0.3, -0.05)] + arc_pts(0, -0.05, 0.3, 180, 360, 20) + [(0.3, 0.55)]))
        door = poly([(-0.3, 0.55), (-0.3, -0.05)] + arc_pts(0, -0.05, 0.3, 180, 360, 20) + [(0.3, 0.55)])
        c.over(door, col((6, 4, 10)))
        c.screen(door * radial(0, 0.3, 0.4), color, 0.8)
        c.mat(arch, "stone", shadow=False, outline=0.015, tex=0.5)
    elif ident == "Town":
        roof = poly([(-0.55, -0.15), (0, -0.55), (0.55, -0.15)])
        base = trect(Tf(), -0.5, 0.38, 0.5, 0.5)
        cols = union(*[trect(Tf(), -0.42 + k * 0.24, -0.1, -0.32 + k * 0.24, 0.38) for k in range(4)])
        c.mat(union(roof, base, cols), "linen", shadow=False, outline=0.015)
        c.over(trect(Tf(), -0.5, -0.17, 0.5, -0.1), col((60, 40, 20)), 0.6)
    elif ident == "Quest":
        ex = union(poly([(-0.12, -0.55), (0.12, -0.55), (0.07, 0.2), (-0.07, 0.2)]), circle(0, 0.42, 0.1))
        c.glow(ex, color, 0.1, 0.9)
        c.mat(ex, "gold", shadow=False, outline=0.02)
    elif ident == "Vendor":
        bag = union(circle(0, 0.18, 0.38), poly([(-0.15, -0.2), (0.15, -0.2), (0.3, -0.42), (-0.3, -0.42)]))
        c.mat(bag, "leather", shadow=False, outline=0.015)
        c.mat(trect(Tf(), -0.18, -0.25, 0.18, -0.15, 0.03), "gold", shadow=False, outline=0.008)
        mk = text_mask("$", 0, 0.2, 0.42)
        c.over(mk, col((255, 210, 90)))
    elif ident == "Oracle":
        m_eye(c, pal, s=0.52, x=0, y=0, iris=color)
    elif ident == "Stash":
        chest(c, s=0.6, y=0.05)
    elif ident == "QuestTurnIn":
        q = text_mask("?", 0, 0.02, 1.05)
        c.glow(q, color, 0.1, 0.9)
        c.mat(q, "gold", shadow=False, outline=0.02)
    elif ident in ("Npc", "Party"):
        head = circle(0, -0.22, 0.2)
        shoulders = inter(ellipse(0, 0.5, 0.48, 0.38), (UY < 0.62).astype(np.float32))
        m = union(head, shoulders)
        c.glow(m, color, 0.08, 0.7)
        c.obj(m, color, "gloss", bevel=0.05, shadow=False, outline=0.02)
    return c


def chest(c, s=1.0, x=0.0, y=0.0):
    tf = Tf(s, x, y, 0)
    body = trect(tf, -0.75, -0.1, 0.75, 0.6, 0.04)
    lid = poly(tf.p([(-0.75, -0.1)] + arc_pts(0, -0.1, 0.75, 180, 360, 24, ry=0.45) + [(0.75, -0.1)]))
    c.mat(body, "wood", bevel=0.04, tex=0.4, shadow=False)
    c.mat(lid, "wood", bevel=0.05, tex=0.4, shadow=False)
    for xx in (-0.5, 0.5):
        band = union(trect(tf, xx - 0.07, -0.45, xx + 0.07, 0.6))
        c.mat(inter(band, union(body, lid)), "iron", shadow=False, outline=0.008)
    c.mat(trect(tf, -0.12, -0.15, 0.12, 0.15, 0.03), "gold", shadow=False, outline=0.01)


# ==================================================================================================== medallions

CHAMPION_EMBLEM = {
    "Vex": ("star", {"s": 0.85, "points": 4, "inner": 0.3}),
    "Bront": ("axe", {"s": 0.85, "a": -50, "double": True}),
    "Nyx": ("moon", {"s": 1.0}),
    "Liora": ("potion", {"s": 0.9, "emblem": "cross"}),
    "Korrin": ("fist", {"s": 0.85, "a": -90}),
    "Thessa": ("lightning", {"a": -60, "glyph": True, "s": 0.95, "length": 1.9}),
    "Maren": ("wave", {"s": 0.85, "y": 0.1}),
    "Mammon": ("coin", {"s": 0.75}),
    "Plutus": ("crystals", {"s": 0.9, "n": 5, "y": 0.35}),
    "Ostra": ("sun", {"s": 0.85}),
    "Ariadne": ("spindle", {"s": 0.85}),
    "Oren": ("enso", {"s": 0.95}),
    "Khepri": ("scarab", {"s": 0.85, "sun": True, "material": "bronze"}),
    "Skadi": ("snowflake", {"s": 0.85}),
    "Lyra": ("lyre", {"s": 0.85}),
    "Tamamo": ("fox_mask", {"s": 0.85}),
    "CenterOrb": ("orb", {"s": 1.2, "sparks": 4}),
    "TrainingDummy": ("dummy", {}),
    "SkadiOwl": ("owl", {"s": 0.9}),
    "TamamoClone": ("mirror_fox", {}),
}

NPC_EMBLEM = {
    "Oracle": ("eye", {"s": 0.7}),
    "Merchant": ("scales", {}),
    "StashKeeper": ("chest", {}),
    "Nebet": ("crossed", {}),
    "BountyBoard": ("notice", {}),
    "Tamit": ("jar", {}),
    "Ibi": ("star", {"s": 0.8, "points": 5}),
    "Sennu": ("sun", {"s": 0.85}),
    "Merit": ("feather", {"s": 0.9, "a": -55}),
}


def medallion_ground(c, body, trim, accent, seed):
    disk = circle(0, 0, 1.16)
    tmp = Canvas(opaque=False)
    engine.ability_ground(tmp, mix(trim, accent, 0.3), body, seed)
    c.over(disk, np.clip(tmp.rgb, 0, 1))
    return disk


def medallion_frame(c, accent):
    band = sub(circle(0, 0, 1.24), circle(0, 0, 1.1))
    inner_sh = blur(sub(np.ones_like(band), circle(0, 0, 1.1)), 4 * engine.SS) * circle(0, 0, 1.1)
    c.over(inner_sh, col((0, 0, 0)), 0.7)
    c.shaded(band, darken(MATERIALS["bronze"][0], 0.1), "metal", hi=MATERIALS["bronze"][1], bevel=0.025)
    c.over(sub(circle(0, 0, 1.24), circle(0, 0, 1.225)), col((10, 6, 4)), 0.9)
    c.over(sub(circle(0, 0, 1.115), circle(0, 0, 1.1)), col((10, 6, 4)), 0.9)
    for k in range(4):
        a = math.radians(-90 + k * 90)
        x, y = math.cos(a) * 1.17, math.sin(a) * 1.17
        gem = poly([(x, y - 0.07), (x + 0.07, y), (x, y + 0.07), (x - 0.07, y)])
        c.outline(gem, 0.01)
        c.shaded(gem, accent, "gloss", hi=lighten(accent, 0.8), bevel=0.02)


def paint_medallion(ident, data):
    c = Canvas()
    body, trim, accent = col(data["body"]), col(data["trim"]), col(data["accent"])
    medallion_ground(c, body, trim, accent, len(ident) * 7919)
    pal = {"main": accent, "acc": trim, "trim": trim, "body": body}
    name, params = data["emblem"]
    if name in MOTIFS:
        MOTIFS[name](c, pal, **params)
    elif name == "chest":
        chest(c, s=0.75, y=0.05)
        c.glow(circle(0, 0, 0.3), accent, 0.2, 0.4)
    elif name == "scales":
        beam = trect(Tf(), -0.7, -0.42, 0.7, -0.34, 0.02)
        post = trect(Tf(), -0.05, -0.6, 0.05, 0.6)
        base = trect(Tf(), -0.35, 0.58, 0.35, 0.7, 0.03)
        c.mat(union(beam, post, base), "gold")
        for sx in (-0.6, 0.6):
            c.over(union(line([(sx, -0.38), (sx - 0.2, 0.15)], 0.015), line([(sx, -0.38), (sx + 0.2, 0.15)], 0.015)), col((230, 190, 90)))
            c.mat(poly([(sx - 0.28, 0.15), (sx + 0.28, 0.15)] + arc_pts(sx, 0.15, 0.28, 0, 180, 16)), "gold")
    elif name == "crossed":
        MOTIFS["sword"](c, pal, s=0.8, a=-50, glow=accent)
        MOTIFS["sword"](c, pal, s=0.8, a=-130, glow=accent)
        MOTIFS["sun"](c, pal, s=0.3, x=0, y=-0.55, rays=10)
    elif name == "notice":
        paper = trect(Tf(1, 0, 0, -5), -0.55, -0.7, 0.55, 0.7, 0.03)
        c.mat(paper, "papyrus", tex=0.4)
        for k in range(5):
            ink_line(c, line([(-0.38, -0.35 + k * 0.17), (0.36 - (k % 2) * 0.2, -0.37 + k * 0.17)], 0.035), 0.75)
        c.mat(circle(0, -0.58, 0.07), "iron", shadow=False)
    elif name == "jar":
        jar = poly(bezier((-0.2, -0.55), (-0.7, -0.3), (-0.6, 0.6), (-0.25, 0.75)) + [(0.25, 0.75)] + bezier((0.25, 0.75), (0.6, 0.6), (0.7, -0.3), (0.2, -0.55)))
        c.mat(union(jar, trect(Tf(), -0.25, -0.7, 0.25, -0.5, 0.04)), "clay", tex=0.3)
        c.over(inter(ring(0, -0.1, 0.5, 0.04, 0.3), jar), col((40, 120, 160)), 0.8)
        MOTIFS["drops"](c, pal, s=0.3, x=0.5, y=-0.5, n=1)
    elif name == "dummy":
        post = trect(Tf(), -0.05, -0.3, 0.05, 0.8)
        arm = trect(Tf(), -0.6, -0.2, 0.6, -0.1)
        sack = ellipse(0, 0.1, 0.35, 0.45)
        head = circle(0, -0.5, 0.22)
        c.mat(union(post, arm), "wood")
        c.mat(union(sack, head), "linen", tex=0.5)
        c.over(ring(0, 0.1, 0.18, 0.05), col((200, 40, 40)), 0.9)
        c.over(circle(0, 0.1, 0.06), col((200, 40, 40)), 0.9)
    clip = circle(0, 0, 1.16)
    c.rgb *= clip[..., None]
    c.a *= clip
    medallion_frame(c, accent)
    return c


# ==================================================================================================== jobs + render

def jobs(kind):
    out = []
    if kind == "Item":
        for iid, name, slot, level, culture in item_bases():
            if iid not in ITEM_TABLE:
                raise SystemExit(f"objects.ITEM_DRAWERS has no drawer for item base {iid}")
            out.append(("Item", iid, {"label": f"{name} ({slot})"}))
    elif kind == "Rune":
        generic, sig = rune_ids()
        for rid in generic + ["Signature"]:
            out.append(("Rune", rid, {"label": rid}))
        for bid, god, champ, name, ability in sig:
            out.append(("Rune", bid, {"label": f"{name} ({ability})", "ability": ability, "god": god}))
    elif kind == "Currency":
        for cid in ("Gold", "Essence", "Echo"):
            out.append(("Currency", cid, {"label": cid}))
    elif kind == "Marker":
        # ids are MapKit.Marker's kinds (WaypointLocked / BossDead reuse Waypoint / Boss, greyed by MapKit)
        for mid in ("Waypoint", "Camp", "Boss", "Gate", "Town", "Quest", "QuestTurnIn", "Vendor", "Oracle", "Stash", "Npc", "Party", "Player"):
            out.append(("Marker", mid, {"label": mid}))
    elif kind == "Champion":
        for cid, ch in luadata.champions().items():
            app = ch["Appearance"]
            src = app if app.get("Accent") else {}
            fallback = {"CenterOrb": ((40, 30, 70), (120, 90, 200), (255, 220, 120)),
                        "TrainingDummy": ((70, 54, 40), (150, 120, 80), (230, 200, 150)),
                        "SkadiOwl": ((228, 240, 252), (22, 42, 96), (70, 205, 250))}.get(cid, ((60, 50, 80), (120, 100, 160), (220, 200, 255)))
            out.append(("Champion", cid, {
                "label": (ch["DisplayName"] + (" " + ch["Title"] if ch["Title"] else "")),
                "body": src.get("Body") or fallback[0], "trim": src.get("Trim") or fallback[1], "accent": src.get("Accent") or fallback[2],
                "emblem": CHAMPION_EMBLEM.get(cid, ("star", {})),
            }))
    elif kind == "Npc":
        npc_colors = {"Oracle": (255, 196, 92), "Merchant": (240, 196, 92), "StashKeeper": (255, 170, 70), "Nebet": (214, 162, 52),
                      "BountyBoard": (236, 224, 200), "Tamit": (120, 210, 230), "Ibi": (255, 214, 120), "Sennu": (255, 138, 40),
                      "Merit": (90, 140, 255)}
        for nid, emblem in NPC_EMBLEM.items():
            accent = npc_colors[nid]
            out.append(("Npc", nid, {"label": nid, "body": darken(accent, 0.75) * 255, "trim": darken(accent, 0.4) * 255, "accent": accent, "emblem": emblem}))
    return out


def render(kind, ident, data):
    if kind == "Item":
        c = paint_item(ident, data)
    elif kind == "Rune":
        c = paint_rune(ident, data)
    elif kind == "Currency":
        c = paint_currency(ident, data)
    elif kind == "Marker":
        c = paint_marker(ident, data)
    else:
        c = paint_medallion(ident, data)
    return c.image()
