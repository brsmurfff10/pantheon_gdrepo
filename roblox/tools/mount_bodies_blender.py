"""Blender side of mount_to_roblox.py: sculpts, rigs and animates Pantheon Online's mounts (headless).

    blender -b --factory-startup -P roblox/tools/mount_bodies_blender.py -- <job.json>

job.json (written by mount_to_roblox.py): {"work": dir, "mounts": ["pegasus", ...], "preview": bool}

User 2026-12-18: "the mounts look terrible, super basic and bland, i can see the shapes that were just placed
together to make them". The part-built mounts of MountController are replaced by real toon creatures, made the way
the NPC bodies are (npc_bodies_blender.py -> mob_decimate_blender.py -> baked COLOR_0 + ink hull):

  * the flesh is ONE implicit surface: Blender metaball elements (ellipsoids and capsules, author space below) melt
    into one another, so a barrel, a neck and a leg become one sculpted body with shoulders, joints and a muzzle
    instead of separate primitives. Converted to a mesh, smoothed, Collapse-decimated to the mount's share of the
    budget. Every face takes the swatch of the element that dominates the field at its centre (an anatomical
    paint: the muzzle element is the muzzle colour, the hoof element the hoof colour), then a per-mount paint hook
    (dapples, socks, belly);
  * the skin weights come from the same field: a vertex belongs to the bones of the elements that make it, so the
    weights follow the anatomy and blend over the joints;
  * hair, tack and feathers are shaped geometry: tapered locks (manes, tails, ruffs, flames), feather blades,
    conformed "wraps" (saddle cloths, saddles, girths, bridles, barding: grids ray-cast onto the body from its own
    axis, given a thickness profile), lofted hulls (boats, the chariot car), tubes (antlers, horns, reins, masts);
  * a rig per mount (bones named <bone>; mount_to_roblox prefixes <MountName>_) and hand-keyed clips: Idle (loop)
    and Run (loop: gallop / bound / tripod gait / hover glide, wings beating); speed-scaled at runtime;
  * export: one joined skinned mesh, one material per swatch (SW_<name>; SWF_<name> = the face: eyes, kept by the
    decimation and left out of the ink hull) -> <work>/glb/<Name>.glb + <Name>.json (Swatches, Clips, SeatY,
    RunSpeed, Sockets).

Author space (every helper takes it): x = the mount's side, f = FORWARD, z = up, studs (1 Blender unit = 1 stud,
meta Scale 1/3 so the converter's metres -> studs x3 gives studs back). Blender = (x, -f, z): the mount faces -Y in
Blender, +Z in glTF (the mob convention). Feet / hull bottom at z 0.
"""
import json
import math
import os
import random
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector, noise
from mathutils.bvhtree import BVHTree

TH = 0.6                      # metaball threshold
FACE_SW = {"eye", "eye_hi", "eye_glow", "nostril", "pupil"}   # SWF_ (protected, no ink hull)
FPS = 30
BUDGETS = {}                  # id -> final triangle budget (body + ink hull), from the job: the blend pass aims at it


def A(v):
    """author (x, f, z) <-> Blender (x, -f, z) (its own inverse)."""
    return Vector((v[0], -v[1], v[2]))


def kfac(s):
    """surface radius / element radius for stiffness s (one element alone)."""
    return math.sqrt(1.0 - (TH / s) ** (1.0 / 3.0))


def lerp(a, b, t):
    return a + (b - a) * t


def V3(*a):
    return Vector(a)


def smooth01(e0, e1, x):
    t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


class El:
    def __init__(self, kind, co, rot, size, R, stiff, sw, bone, neg=False):
        self.kind, self.co, self.rot, self.size, self.R = kind, co, rot, size, R
        self.stiff, self.sw, self.bone, self.neg = stiff, sw, bone, neg


# ====================================================================== the builder
class Mount:
    def __init__(self, mid, name, pal):
        self.id, self.name = mid, name
        self.pal = dict(pal)
        self.els = []
        self.bones = {}           # name -> (head author, tail author, parent)
        self.border = []
        self.pieces = []          # accessory pieces
        self.sockets = {}         # name -> (author pos, bone)
        self.res = 0.07
        self.body_tris = 1500
        self.paint = None         # fn(p author, n author, sw) -> sw
        self.bvh = None
        self.meta = {"Hover": False}
        self.smooth = 3
        # the blend pass (fuse_parts): solid accessories melt into the flesh as one filleted SDF sculpt
        self.fuse = True
        self.voxel = None          # SDF voxel (author units); None = res * 0.5
        self.fillet = 8            # SDF fillet iterations (rounds every concave join: limbs, horns, tack edges)
        self.fuse_mean = 1         # SDF mean-filter iterations after the fillet (a light overall soften)
        self.fuse_ratio = 0.7      # fused triangles = (body_tris + fused piece triangles * this)
        self.body_hi = None
        self.fuse_override = None  # set around helper calls to force pieces in (True) / out (False) of the blend
        self.fill_own = False      # pieces made while True keep their own colour in the fillets (hair, plumes)
        self.budget = BUDGETS.get(mid)
        self.offset_f = 0.0        # author f added to everything at make_objects (seat the rider further back)
        self.thin_k = 4.0          # pieces thinner than this many voxels stay separate (antler tines, ruffs)
        self.owner_proj = True     # fused flesh reads its owner element on the source surface (hooves, noses)

    # ---------------------------------------------------------------- bones
    def bone(self, name, head, tail, parent=None):
        self.bones[name] = (V3(*head), V3(*tail), parent)
        self.border.append(name)

    # ---------------------------------------------------------------- flesh (metaball elements, author space)
    def ell(self, c, r, sw, bone, d=None, s=3.0, neg=False, up=(0, 0, 1)):
        """ellipsoid of surface radii r = (side, along d, up) centred on c; d: the long axis (default forward)."""
        k = kfac(s)
        if d is None:
            rot = Quaternion()
            size = Vector((r[0], r[1], r[2])) / k
        else:
            dd = A(Vector(d)).normalized()
            rot = dd.to_track_quat('Y', 'Z')
            size = Vector((r[0], r[1], r[2])) / k
        # Blender's -Y is forward: the 'along' radius goes on local Y either way (symmetric)
        self.els.append(El('ELLIPSOID', A(Vector(c)), rot, size, 1.0, s, sw, bone, neg))

    def ball(self, c, r, sw, bone, s=3.0, neg=False):
        self.ell(c, (r, r, r), sw, bone, None, s, neg)

    def seg(self, a, b, r, sw, bone, s=3.0, neg=False):
        """capsule a -> b, surface radius r."""
        a, b = A(Vector(a)), A(Vector(b))
        d = b - a
        L = d.length
        rot = d.normalized().to_track_quat('X', 'Z') if L > 1e-6 else Quaternion()
        k = kfac(s)
        self.els.append(El('CAPSULE', (a + b) / 2, rot, Vector((L / 2, 1, 1)), r / k, s, sw, bone, neg))

    def taper(self, pts, radii, sw, bone, s=3.0, n=None):
        """a chain of capsules through pts with per-point radii (bone: name or list per segment)."""
        for i in range(len(pts) - 1):
            bn = bone[i] if isinstance(bone, (list, tuple)) else bone
            sn = sw[i] if isinstance(sw, (list, tuple)) else sw
            self.seg(pts[i], pts[i + 1], (radii[i] + radii[i + 1]) / 2, sn, bn, s)

    # ---------------------------------------------------------------- field (numpy, Blender space)
    def field(self, P):
        n = len(P)
        F = np.zeros((n, len(self.els)))
        for j, e in enumerate(self.els):
            Rm = np.array(e.rot.to_matrix())
            q = (P - np.array(e.co)) @ Rm
            if e.kind == 'ELLIPSOID':
                q = q / np.array(e.size)
            else:
                q[:, 0] = np.maximum(np.abs(q[:, 0]) - e.size[0], 0.0)
            d2 = (q * q).sum(axis=1) / (e.R * e.R)
            f = np.where(d2 < 1.0, e.stiff * np.clip(1 - d2, 0, 1) ** 3, 0.0)
            F[:, j] = -f if e.neg else f
        return F

    def owner(self, P):
        F = self.field(P)
        F[:, [j for j, e in enumerate(self.els) if e.neg]] = -1
        return F.argmax(axis=1), F

    def field_weights(self, P, bones=None):
        F = self.field(P)
        names = list(dict.fromkeys(e.bone for e in self.els if not e.neg))
        if bones:
            names = [b for b in names if b in bones]
        W = np.zeros((len(P), len(names)))
        for j, e in enumerate(self.els):
            if e.neg or e.bone not in names:
                continue
            W[:, names.index(e.bone)] += np.maximum(F[:, j], 0)
        out = []
        for i in range(len(P)):
            row = W[i]
            if row.sum() <= 1e-9:
                # outside every element: the nearest element's bone
                best, bd = None, 1e9
                for e in self.els:
                    if e.neg or e.bone not in names:
                        continue
                    dd = (Vector(P[i]) - e.co).length / max(e.R * max(e.size), 1e-3)
                    if dd < bd:
                        bd, best = dd, e.bone
                out.append({best: 1.0})
                continue
            idx = np.argsort(-row)[:4]
            tot = row[idx].sum()
            out.append({names[k]: float(row[k] / tot) for k in idx if row[k] / tot > 0.02})
        return out

    def seg_weights(self, P, bones, sharp=4.0):
        """weights by distance to the bones' segments (tails, wings, antlers)."""
        segs = [(A(self.bones[b][0]), A(self.bones[b][1])) for b in bones]
        out = []
        for p in P:
            p = Vector(p)
            ds = []
            for a, b in segs:
                ab = b - a
                t = max(0.0, min(1.0, (p - a).dot(ab) / max(ab.length_squared, 1e-9)))
                ds.append((p - (a + ab * t)).length)
            w = [1.0 / (d ** sharp + 1e-4) for d in ds]
            idx = sorted(range(len(w)), key=lambda k: -w[k])[:3]
            tot = sum(w[k] for k in idx)
            out.append({bones[k]: w[k] / tot for k in idx if w[k] / tot > 0.03})
        return out

    # ---------------------------------------------------------------- the body mesh
    def build_body(self):
        mb = bpy.data.metaballs.new(self.name + "_mb")
        mb.resolution = self.res
        mb.render_resolution = self.res
        mb.threshold = TH
        ob = bpy.data.objects.new(self.name + "_mb", mb)
        bpy.context.scene.collection.objects.link(ob)
        for e in self.els:
            el = mb.elements.new(type=e.kind)
            el.co = e.co
            el.rotation = e.rot
            el.radius = e.R
            el.stiffness = e.stiff
            el.use_negative = e.neg
            if e.kind == 'ELLIPSOID':
                el.size_x, el.size_y, el.size_z = e.size
            else:
                el.size_x = e.size[0]
        dg = bpy.context.evaluated_depsgraph_get()
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
        bpy.data.objects.remove(ob)
        body = bpy.data.objects.new(self.name + "_body", me)
        bpy.context.scene.collection.objects.link(body)
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-4)
        bm.to_mesh(me)
        bm.free()
        bpy.context.view_layer.objects.active = body
        if self.smooth:
            m = body.modifiers.new("sm", 'LAPLACIANSMOOTH')
            m.lambda_factor = 0.6
            m.iterations = self.smooth
            m.use_volume_preserve = True
            bpy.ops.object.modifier_apply(modifier="sm")
        me = body.data
        self.body_hi = (np.array([v.co[:] for v in me.vertices]), [tuple(p.vertices) for p in me.polygons])
        n = len(me.polygons) * 2
        if n > self.body_tris:
            m = body.modifiers.new("dec", 'DECIMATE')
            m.decimate_type = 'COLLAPSE'
            m.use_collapse_triangulate = True
            m.ratio = self.body_tris / n
            bpy.ops.object.modifier_apply(modifier="dec")
        me = body.data
        verts = np.array([v.co[:] for v in me.vertices])
        faces = [tuple(p.vertices) for p in me.polygons]
        bpy.data.objects.remove(body)
        # the BVH for the accessories (the smoothed, decimated surface)
        self.bvh = BVHTree.FromPolygons([Vector(v) for v in verts], faces)
        cent = np.array([verts[list(f)].mean(axis=0) for f in faces])
        own, _ = self.owner(cent)
        sws = []
        for k, f in enumerate(faces):
            sw = self.els[own[k]].sw
            if self.paint:
                a, b, c = (Vector(verts[i]) for i in f[:3])
                nrm = (b - a).cross(c - a).normalized()
                sw = self.paint(A(Vector(cent[k])), A(nrm), sw)
            sws.append(sw)
        weights = self.field_weights(verts)
        self.body = (verts, faces, sws, weights)
        return len(faces)

    # ---------------------------------------------------------------- ray casting onto the body (author space)
    def cast_out(self, origin, direction, maxd=20.0):
        """from inside the body outward: (hit author, normal author) or (None, None)."""
        o, d = A(Vector(origin)), A(Vector(direction)).normalized()
        hit = None
        # walk out: the first surface crossing from inside
        loc, nrm, idx, dist = self.bvh.ray_cast(o, d, maxd)
        if loc is None:
            return None, None
        if nrm.dot(d) < 0:
            nrm = -nrm
        return A(loc), A(nrm)

    def cast_in(self, origin, direction, maxd=40.0):
        o, d = A(Vector(origin)), A(Vector(direction)).normalized()
        loc, nrm, idx, dist = self.bvh.ray_cast(o, d, maxd)
        if loc is None:
            return None, None
        if nrm.dot(d) > 0:
            nrm = -nrm
        return A(loc), A(nrm)

    def top(self, x, f, z0=30.0):
        p, n = self.cast_in((x, f, z0), (0, 0, -1))
        return p

    # ---------------------------------------------------------------- accessory pieces
    def piece(self, verts, faces, w, hull=True, kind=None, thick=None, fuse=None):
        """verts author space; faces [(idx..., sw)]; w: {"bone": b} | {"field": [bones]|None} |
        {"seg": [bones]} | {"root": point, "field": ...} (rigid to the weights at that point).
        kind / thick / fuse steer the blend pass (fuse_parts): fuse=None decides automatically (blades, open shells,
        face swatches, pieces thinner than the SDF resolution and pieces on bones that carry no flesh stay separate)."""
        self.pieces.append({"v": [Vector(v) for v in verts], "f": faces, "w": w, "kind": kind, "thick": thick,
                            "fuse": fuse if fuse is not None else self.fuse_override, "own": self.fill_own})

    def tube(self, pts, radii, sw, w, sides=6, flat=1.0, up=None, cap0=True, cap1=True, twist=0.0):
        pts = [Vector(p) for p in pts]
        n = len(pts)
        verts, faces = [], []
        upv = Vector(up) if up is not None else Vector((0, 0, 1))
        rings = []
        for i, p in enumerate(pts):
            if i == 0:
                t = pts[1] - pts[0]
            elif i == n - 1:
                t = pts[-1] - pts[-2]
            else:
                t = pts[i + 1] - pts[i - 1]
            t.normalize()
            u = upv - t * upv.dot(t)
            if u.length < 1e-4:
                u = Vector((1, 0, 0)) - t * t.x
            u.normalize()
            sd = t.cross(u)
            r = radii[i]
            if r <= 1e-4:
                rings.append([len(verts)])
                verts.append(p)
                continue
            ring = []
            for k in range(sides):
                a = 2 * math.pi * k / sides + twist * i
                ring.append(len(verts))
                verts.append(p + sd * math.cos(a) * r + u * math.sin(a) * r * flat)
            rings.append(ring)
        for i in range(n - 1):
            ra, rb = rings[i], rings[i + 1]
            swi = sw(i) if callable(sw) else sw
            if len(ra) == 1 and len(rb) == 1:
                continue
            if len(rb) == 1:
                for k in range(len(ra)):
                    faces.append(((ra[k], ra[(k + 1) % len(ra)], rb[0]), swi))
            elif len(ra) == 1:
                for k in range(len(rb)):
                    faces.append(((ra[0], rb[(k + 1) % len(rb)], rb[k]), swi))
            else:
                for k in range(sides):
                    faces.append(((ra[k], ra[(k + 1) % sides], rb[(k + 1) % sides], rb[k]), swi))
        sw0 = sw(0) if callable(sw) else sw
        sw1 = sw(n - 2) if callable(sw) else sw
        if cap0 and len(rings[0]) > 1:
            faces.append((tuple(reversed(rings[0])), sw0))
        if cap1 and len(rings[-1]) > 1:
            faces.append((tuple(rings[-1]), sw1))
        open_end = (not cap0 and len(rings[0]) > 1) or (not cap1 and len(rings[-1]) > 1)
        self.piece(verts, faces, w, kind="open" if open_end else ("blade" if flat < 0.3 else "tube"),
                   thick=2.0 * max(radii) * min(flat, 1.0))
        return verts

    def sphere(self, c, r, sw, w, seg=8, rings=6, d=None):
        """ellipsoid mesh (r = radii side, along d, up)."""
        c = Vector(c)
        r = r if isinstance(r, (tuple, list)) else (r, r, r)
        rot = Matrix.Identity(3)
        if d is not None:
            fwd = Vector(d).normalized()
            upv = Vector((0, 0, 1))
            if abs(fwd.dot(upv)) > 0.95:
                upv = Vector((1, 0, 0))
            sd = fwd.cross(upv).normalized()
            upv = sd.cross(fwd).normalized()
            rot = Matrix((sd, fwd, upv)).transposed()
        verts, faces = [], []
        top = len(verts)
        verts.append(c + rot @ Vector((0, 0, r[2])))
        for i in range(1, rings):
            th = math.pi * i / rings
            for k in range(seg):
                ph = 2 * math.pi * k / seg
                verts.append(c + rot @ Vector((math.sin(th) * math.cos(ph) * r[0], math.sin(th) * math.sin(ph) * r[1],
                                               math.cos(th) * r[2])))
        bot = len(verts)
        verts.append(c + rot @ Vector((0, 0, -r[2])))
        for k in range(seg):
            faces.append(((top, 1 + (k + 1) % seg, 1 + k), sw))
        for i in range(rings - 2):
            for k in range(seg):
                a = 1 + i * seg + k
                b = 1 + i * seg + (k + 1) % seg
                faces.append(((a, b, b + seg, a + seg), sw))
        last = 1 + (rings - 2) * seg
        for k in range(seg):
            faces.append(((last + k, last + (k + 1) % seg, bot), sw))
        self.piece(verts, faces, w, kind="sphere", thick=2.0 * min(r))

    def wrap(self, a, b, t0, t1, ang0, ang1, nu, nv, thick, sw, w, lift=0.015, up=(0, 0, 1)):
        """a slab conformed to the body around the axis a -> b: u along t0..t1, v around ang0..ang1 (degrees, 0 =
        'up' of the axis, + = toward +x). thick(u, v) (0..1 each) -> thickness; sw: name or fn(u, v, side) with side
        'top' | 'bottom' | 'edge'."""
        a, b = Vector(a), Vector(b)
        d = (b - a).normalized()
        upv = Vector(up)
        e_up = (upv - d * upv.dot(d)).normalized()
        e_sd = d.cross(e_up).normalized()
        if e_sd.x < 0:
            e_sd = -e_sd
        bot, topv = [], []
        for i in range(nu + 1):
            u = i / nu
            c = lerp(a, b, lerp(t0, t1, u))
            rb, rt = [], []
            for j in range(nv + 1):
                v = j / nv
                ang = math.radians(lerp(ang0, ang1, v))
                rd = e_up * math.cos(ang) + e_sd * math.sin(ang)
                hit, nrm = self.cast_out(c, rd)
                if hit is None:
                    hit, nrm = c + rd * 1.0, rd
                nn = (nrm * 0.6 + rd * 0.4).normalized()
                p = hit + nn * lift
                rb.append(p)
                rt.append(p + nn * max(thick(u, v), 0.004))
            bot.append(rb)
            topv.append(rt)
        verts, faces = [], []

        def vid(grid, i, j, off):
            return off + i * (nv + 1) + j
        for row in bot:
            verts.extend(row)
        off_t = len(verts)
        for row in topv:
            verts.extend(row)
        swf = sw if callable(sw) else (lambda u, v, side: sw)
        for i in range(nu):
            for j in range(nv):
                u, v = (i + 0.5) / nu, (j + 0.5) / nv
                faces.append(((vid(0, i, j, off_t), vid(0, i + 1, j, off_t), vid(0, i + 1, j + 1, off_t),
                               vid(0, i, j + 1, off_t)), swf(u, v, 'top')))
                faces.append(((vid(0, i, j + 1, 0), vid(0, i + 1, j + 1, 0), vid(0, i + 1, j, 0), vid(0, i, j, 0)),
                              swf(u, v, 'bottom')))
        # edges
        for i in range(nu):
            for j in (0, nv):
                u = (i + 0.5) / nu
                q = (vid(0, i, j, 0), vid(0, i + 1, j, 0), vid(0, i + 1, j, off_t), vid(0, i, j, off_t))
                faces.append((q if j == 0 else tuple(reversed(q)), swf(u, j / nv, 'edge')))
        for j in range(nv):
            for i in (0, nu):
                v = (j + 0.5) / nv
                q = (vid(0, i, j, 0), vid(0, i, j, off_t), vid(0, i, j + 1, off_t), vid(0, i, j + 1, 0))
                faces.append((q if i == 0 else tuple(reversed(q)), swf(i / nu, v, 'edge')))
        self.piece(verts, faces, w, kind="wrap")
        return topv

    def loft(self, rings, sw, w, cap0=True, cap1=True, closed=True):
        """rings: lists of author points (same count); sw(i, k) or name."""
        verts, faces = [], []
        m = len(rings[0])
        for r in rings:
            verts.extend(Vector(p) for p in r)
        for i in range(len(rings) - 1):
            for k in range(m if closed else m - 1):
                a = i * m + k
                b = i * m + (k + 1) % m
                s = sw(i, k) if callable(sw) else sw
                faces.append(((a, b, b + m, a + m), s))
        if cap0:
            c = len(verts)
            verts.append(sum((Vector(p) for p in rings[0]), Vector()) / m)
            for k in range(m):
                faces.append(((c, (k + 1) % m, k), sw(0, k) if callable(sw) else sw))
        if cap1:
            c = len(verts)
            base = (len(rings) - 1) * m
            verts.append(sum((Vector(p) for p in rings[-1]), Vector()) / m)
            for k in range(m):
                faces.append(((c, base + k, base + (k + 1) % m), sw(len(rings) - 2, k) if callable(sw) else sw))
        self.piece(verts, faces, w, kind="loft" if (closed and cap0 and cap1) else "open")

    def feather(self, root, direction, length, width, normal, sw, w, bend=0.0, sw_tip=None, tip_share=0.3):
        """a feather blade: flat diamond section, widest at 40%, a little curved toward -normal by bend."""
        root, dr, nm = Vector(root), Vector(direction).normalized(), Vector(normal).normalized()
        pts, radii = [], []
        for k, (t, rr) in enumerate(((0, 0.25), (0.15, 0.75), (0.4, 1.0), (0.7, 0.8), (0.9, 0.45), (1.0, 0.0))):
            pts.append(root + dr * (length * t) - nm * (bend * length * t * t))
            radii.append(width * rr * 0.5)
        n = len(pts)
        swf = (lambda i: sw_tip if (sw_tip and i >= n - 1 - max(1, int(round(tip_share * n)))) else sw)
        return self.tube(pts, radii, swf, w, sides=4, flat=0.12, up=nm)

    def socket(self, name, pos, bone):
        self.sockets[name] = (Vector(pos), bone)

    # ---------------------------------------------------------------- the blend pass (user 2026-12-18: "please blend
    # them together, i dont like seeing the circles and squares not blended together")
    def _fusable(self, pc, el_bones, vox):
        if pc.get("fuse") is not None:
            return bool(pc["fuse"])
        if all(sw in FACE_SW for _, sw in pc["f"]):
            return False                       # eyes stay their own (protected) islands
        if all(sw.startswith("glow") for _, sw in pc["f"]):
            return False                       # light (crystals, coals, flames) stays crisp, lit flat
        if pc.get("kind") in ("blade", "open"):
            return False                       # feather blades, wing / sail sheets, open rings
        w = pc["w"]
        if "bone" in w and w["bone"] not in el_bones:
            return False                       # rigid parts on fleshless bones (wheels, masts, sun discs) move alone
        if pc.get("kind") == "sphere" and pc.get("thick") is not None and pc["thick"] < 2 * self.thin_k * vox:
            return False                       # studs, bells, beads: the fillet melts them into a stray colour blot
        if pc.get("thick") is not None and pc["thick"] < self.thin_k * vox:
            return False                       # thinner than the SDF can hold (ropes, reins, claws)
        return True

    @staticmethod
    def _decimate_piece(pc, ratio):
        """Collapse one separate piece by ratio (face swatches and small pieces are left alone)."""
        n = sum(len(idx) - 2 for idx, _ in pc["f"])
        if ratio >= 0.98 or n < 40 or all(sw in FACE_SW for _, sw in pc["f"]):
            return pc
        names = sorted({sw for _, sw in pc["f"]})
        me = bpy.data.meshes.new("_pc")
        me.from_pydata([A(v)[:] for v in pc["v"]], [], [tuple(idx) for idx, _ in pc["f"]])
        for nm in names:
            me.materials.append(bpy.data.materials.get("FZ_" + nm) or bpy.data.materials.new("FZ_" + nm))
        me.polygons.foreach_set("material_index", [names.index(sw) for _, sw in pc["f"]])
        me.update()
        ob = bpy.data.objects.new("_pc", me)
        bpy.context.scene.collection.objects.link(ob)
        m = ob.modifiers.new("dec", 'DECIMATE')
        m.decimate_type = 'COLLAPSE'
        m.use_collapse_triangulate = True
        m.ratio = ratio
        dg = bpy.context.evaluated_depsgraph_get()
        src_me = me
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
        out = dict(pc)
        out["v"] = [A(Vector(v.co)) for v in me.vertices]
        out["f"] = [(tuple(p.vertices), names[p.material_index]) for p in me.polygons]
        bpy.data.objects.remove(ob)
        bpy.data.meshes.remove(me)
        bpy.data.meshes.remove(src_me)
        return out

    @staticmethod
    def _relax(me, hverts, hfaces, iters=4):
        """the collapse leaves slivers and small folds (they shade as dark toon triangles): slide every vertex
        inside a swatch toward the centre of its ring, kept on the dense surface, skipped where a face would flip."""
        hb = BVHTree.FromPolygons([Vector(v) for v in hverts], hfaces)
        bm = bmesh.new()
        bm.from_mesh(me)
        for _ in range(iters):
            moves = []
            for v in bm.verts:
                if v.is_boundary or len({f.material_index for f in v.link_faces}) != 1 or not v.link_edges:
                    continue
                c = sum((e.other_vert(v).co for e in v.link_edges), Vector()) / len(v.link_edges)
                loc = hb.find_nearest(v.co.lerp(c, 0.5))[0]
                if loc is not None:
                    moves.append((v, loc))
            for v, p in moves:
                old_n = [f.normal.copy() for f in v.link_faces]
                old = v.co.copy()
                v.co = p
                ok = True
                for f, n0 in zip(v.link_faces, old_n):
                    f.normal_update()
                    if f.normal.dot(n0) < 0.5 or f.calc_area() < 1e-7:
                        ok = False
                if not ok:
                    v.co = old
                    for f in v.link_faces:
                        f.normal_update()
        bm.to_mesh(me)
        bm.free()
        me.update()

    @staticmethod
    def _straighten_borders(me, hverts, hfaces, iters=8):
        """the decimation leaves swatch borders as saw-tooth chains of edges: slide each border vertex toward the
        middle of its two border neighbours (kept on the dense surface; skipped where a face would flip)."""
        hb = BVHTree.FromPolygons([Vector(v) for v in hverts], hfaces)
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.verts.ensure_lookup_table()
        for _ in range(iters):
            moves = []
            for v in bm.verts:
                if len({f.material_index for f in v.link_faces}) != 2:
                    continue
                be = [e for e in v.link_edges if len(e.link_faces) == 2 and
                      e.link_faces[0].material_index != e.link_faces[1].material_index]
                if len(be) != 2:
                    continue
                tgt = (be[0].other_vert(v).co + be[1].other_vert(v).co) / 2
                p = v.co.lerp(tgt, 0.5)
                loc = hb.find_nearest(p)[0]
                moves.append((v, loc if loc is not None else p))
            for v, p in moves:
                old_n = [f.normal.copy() for f in v.link_faces]
                old = v.co.copy()
                v.co = p
                ok = True
                for f, n0 in zip(v.link_faces, old_n):
                    f.normal_update()
                    if f.normal.dot(n0) < 0.2 or f.calc_area() < 1e-7:
                        ok = False
                if not ok:
                    v.co = old
                    for f in v.link_faces:
                        f.normal_update()
        bm.to_mesh(me)
        bm.free()
        me.update()

    def fuse_parts(self):
        """Melt the flesh and every solid accessory (horns, ears, manes, tails, saddles, bands, plates, hulls...) into
        ONE surface: their union becomes a signed-distance grid, an SDF fillet rounds every concave join (where a horn,
        a lock or a saddle edge meets the body the crease fills with a smooth fillet; convex shapes and tips keep their
        form), a light mean filter softens it, and the grid is meshed and Collapse-decimated. Every new face takes the
        swatch of the source surface nearest it (the flesh re-reads its metaball owner + paint hook at full
        resolution), every vertex the skin weights of that source (field / seg / bone / root, exactly as assemble()
        would give it), then the weights are relaxed across the seams. Thin parts (blades, sheets, ropes, eyes, parts
        on fleshless bones) stay separate pieces."""
        if not self.fuse or self.body_hi is None or os.environ.get("MOUNT_NOFUSE"):
            return
        vox = self.voxel or self.res * getattr(self, "voxel_k", 0.5)
        el_bones = {e.bone for e in self.els if not e.neg}
        fused, kept = [], []
        for pc in self.pieces:
            (fused if self._fusable(pc, el_bones, vox) else kept).append(pc)
        hv, hf = self.body_hi
        SV = [Vector(v) for v in hv]
        SF = [tuple(f) for f in hf]
        comp = [-1] * len(SF)
        fsw = [None] * len(SF)
        for k, pc in enumerate(fused):
            base = len(SV)
            SV.extend(A(p) for p in pc["v"])
            for idx, sw in pc["f"]:
                SF.append(tuple(base + i for i in idx))
                comp.append(k)
                fsw.append(sw)
        piece_tris = sum(len(idx) - 2 for pc in fused for idx, _ in pc["f"])
        me = bpy.data.meshes.new(self.name + "_fsrc")
        me.from_pydata([v[:] for v in SV], [], SF)
        me.update()
        ob = bpy.data.objects.new(self.name + "_fsrc", me)
        bpy.context.scene.collection.objects.link(ob)
        ng = bpy.data.node_groups.new(self.name + "_fuse", "GeometryNodeTree")
        ng.interface.new_socket("Geometry", in_out='INPUT', socket_type='NodeSocketGeometry')
        ng.interface.new_socket("Geometry", in_out='OUTPUT', socket_type='NodeSocketGeometry')
        gi, go = ng.nodes.new("NodeGroupInput"), ng.nodes.new("NodeGroupOutput")
        m2s = ng.nodes.new("GeometryNodeMeshToSDFGrid")
        m2s.inputs["Voxel Size"].default_value = vox
        m2s.inputs["Band Width"].default_value = max(4, self.fillet + 3)
        ng.links.new(gi.outputs[0], m2s.inputs["Mesh"])
        out = m2s.outputs[0]
        if self.fillet > 0:
            fil = ng.nodes.new("GeometryNodeSDFGridFillet")
            fil.inputs["Iterations"].default_value = self.fillet
            ng.links.new(out, fil.inputs["Grid"])
            out = fil.outputs[0]
        if self.fuse_mean > 0:
            mean = ng.nodes.new("GeometryNodeSDFGridMean")
            mean.inputs["Width"].default_value = 1
            mean.inputs["Iterations"].default_value = self.fuse_mean
            ng.links.new(out, mean.inputs["Grid"])
            out = mean.outputs[0]
        g2m = ng.nodes.new("GeometryNodeGridToMesh")
        g2m.inputs["Threshold"].default_value = 0.0
        ng.links.new(out, g2m.inputs["Grid"])
        ng.links.new(g2m.outputs[0], go.inputs[0])
        bpy.context.view_layer.objects.active = ob
        mod = ob.modifiers.new("fuse", 'NODES')
        mod.node_group = ng
        bpy.ops.object.modifier_apply(modifier="fuse")
        hi_tris = sum(len(p.vertices) - 2 for p in ob.data.polygons)
        src = BVHTree.FromPolygons(SV, SF)
        # swatches on the dense mesh (so the decimation keeps their borders), then a majority pass smooths the
        # voxel stair-steps out of the borders
        me2 = ob.data
        hverts = np.array([v.co[:] for v in me2.vertices])
        hfaces = [tuple(p.vertices) for p in me2.polygons]
        cent = np.array([p.center[:] for p in me2.polygons])
        hnrm = np.array([p.normal[:] for p in me2.polygons])
        # the fillets (surface that belongs to neither source) take the flesh: skin runs up a horn's base and over
        # a saddle's edge instead of the accessory's colour bleeding onto the body
        nb_ = len(hf)
        src_body = BVHTree.FromPolygons(SV, SF[:nb_]) if nb_ else None
        src_pc = BVHTree.FromPolygons(SV, SF[nb_:]) if len(SF) > nb_ else None
        fcomp, fsrc = [], []
        bproj = cent.copy()                    # flesh faces read their owner on the original surface (small
        for k_, c in enumerate(cent):          # elements -- a nose, a brow -- would otherwise drown in the fillet)
            cv = Vector(c)
            bh = src_body.find_nearest(cv) if src_body else (None, None, None, 1e9)
            db = bh[3] if bh[3] is not None else 1e9
            if bh[0] is not None and self.owner_proj:
                bproj[k_] = bh[0][:]
                hnrm[k_] = bh[1][:]            # the paint hooks read the smooth source normal, not voxel noise
            hit = src_pc.find_nearest(cv) if src_pc else (None, None, None, 1e9)
            dp = hit[3] if hit[3] is not None else 1e9
            own = hit[2] is not None and fused[comp[nb_ + hit[2]]].get("own")
            if hit[2] is not None and (dp < 1.0 * vox or dp < (db + vox if own else 0.6 * db)):
                fcomp.append(comp[nb_ + hit[2]])
                fsrc.append(nb_ + hit[2])
            else:
                fcomp.append(-1)
                fsrc.append(None)
        own, _ = self.owner(bproj)
        sws = []
        for k in range(len(hfaces)):
            if fcomp[k] >= 0:
                sws.append(fsw[fsrc[k]])
                continue
            sw = self.els[own[k]].sw
            if self.paint:
                sw = self.paint(A(Vector(bproj[k])), A(Vector(hnrm[k])), sw)
            sws.append(sw)
        edge_faces = {}
        for k, f in enumerate(hfaces):
            for i in range(len(f)):
                e = (min(f[i], f[i - 1]), max(f[i], f[i - 1]))
                edge_faces.setdefault(e, []).append(k)
        fnb = [[] for _ in hfaces]
        for fs in edge_faces.values():
            if len(fs) == 2:
                fnb[fs[0]].append(fs[1])
                fnb[fs[1]].append(fs[0])
        for _ in range(2):
            new = list(sws)
            for k in range(len(hfaces)):
                if sws[k] in FACE_SW:
                    continue
                cnt = {}
                for j in fnb[k]:
                    cnt[sws[j]] = cnt.get(sws[j], 0) + 1
                best = max(cnt.items(), key=lambda kv: kv[1]) if cnt else (sws[k], 0)
                if best[0] != sws[k] and best[1] > len(fnb[k]) / 2:
                    new[k] = best[0]
            sws = new
        # specks: a swatch island of a few voxels (where a stud or a tuft melted, or an owner flicker at a seam)
        # would survive the decimation as one big stray triangle -- give it to the swatch around it
        harea = np.array([p.area for p in me2.polygons])
        min_area = (6 * vox) ** 2
        for _ in range(2):
            seen = [False] * len(sws)
            for k0 in range(len(sws)):
                if seen[k0] or sws[k0] in FACE_SW:
                    continue
                isl, stack, seen[k0] = [], [k0], True
                while stack:
                    k = stack.pop()
                    isl.append(k)
                    for j in fnb[k]:
                        if not seen[j] and sws[j] == sws[k0]:
                            seen[j] = True
                            stack.append(j)
                if harea[isl].sum() >= min_area:
                    continue
                cnt = {}
                for k in isl:
                    for j in fnb[k]:
                        if sws[j] != sws[k0] and sws[j] not in FACE_SW:
                            cnt[sws[j]] = cnt.get(sws[j], 0) + 1
                if cnt:
                    to = max(cnt.items(), key=lambda kv: kv[1])[0]
                    for k in isl:
                        sws[k] = to
        names_sw = sorted(set(sws))
        for n in names_sw:
            me2.materials.append(bpy.data.materials.get("FZ_" + n) or bpy.data.materials.new("FZ_" + n))
        me2.polygons.foreach_set("material_index", [names_sw.index(x) for x in sws])
        target = int(self.body_tris + self.fuse_ratio * piece_tris)
        if self.budget:
            # aim straight at the final budget (body + its ink hull + the separate pieces), so the converter's
            # decimation has (almost) nothing left to do and the straightened swatch borders survive
            face_t = sum(len(idx) - 2 for pc in kept for idx, sw in pc["f"] if sw in FACE_SW)
            kept_t = sum(len(idx) - 2 for pc in kept for idx, sw in pc["f"] if sw not in FACE_SW)
            t2 = int(((self.budget - face_t) / 2 - kept_t) * 0.97)
            share = int((self.budget - face_t) / 2 * target / (target + kept_t))
            if t2 >= share:
                target = t2
            elif kept_t > 0:
                # heavy separate tack/feathers: the flesh keeps its proportional share and the separate pieces are
                # trimmed here, so the converter's decimation (which would chew the flesh's colour borders a
                # second time) has nothing left to do
                room = (self.budget - face_t) / 2 * 0.97 - share
                rk = max(room / kept_t, 0.25)
                kept = [self._decimate_piece(pc, rk) for pc in kept]
                target = share
        if hi_tris > target:
            m = ob.modifiers.new("dec", 'DECIMATE')
            m.decimate_type = 'COLLAPSE'
            m.use_collapse_triangulate = True
            m.ratio = target / hi_tris
            bpy.ops.object.modifier_apply(modifier="dec")
        me2 = ob.data
        self._straighten_borders(me2, hverts, hfaces)
        self._relax(me2, hverts, hfaces)
        verts = np.array([v.co[:] for v in me2.vertices])
        faces = [tuple(p.vertices) for p in me2.polygons]
        sws = [names_sw[p.material_index] for p in me2.polygons]
        bpy.data.objects.remove(ob)
        bpy.data.node_groups.remove(ng)

        def near(P):
            out = []
            for p in P:
                loc, nrm, idx, dist = src.find_nearest(Vector(p))
                out.append(comp[idx] if idx is not None else -1)
            return np.array(out), [None] * len(P)
        # skin weights per vertex, from the nearest source's own rule
        vcomp, _ = near(verts)
        weights = [None] * len(verts)
        body_idx = np.where(vcomp < 0)[0]
        if len(body_idx):
            # read the field on the source surface: off it (the fillets, the mean filter's shrink) the small stiff
            # elements -- hooves, paws -- fall to zero and the fallback would hand their vertices to the barrel
            PB = verts[body_idx].copy()
            if src_body is not None:
                for n_, i in enumerate(body_idx):
                    loc = src_body.find_nearest(Vector(verts[i]))[0]
                    if loc is not None:
                        PB[n_] = loc[:]
            for i, wd in zip(body_idx, self.field_weights(PB)):
                weights[i] = wd
        for k, pc in enumerate(fused):
            ids = np.where(vcomp == k)[0]
            if not len(ids):
                continue
            P = verts[ids]
            w = pc["w"]
            if "bone" in w:
                ws = [{w["bone"]: 1.0} for _ in ids]
            elif "seg" in w:
                ws = self.seg_weights(P, w["seg"], w.get("sharp", 4.0))
            elif "root" in w:
                r = self.field_weights(np.array([A(Vector(w["root"]))[:]]), w.get("field"))[0]
                ws = [dict(r) for _ in ids]
            else:
                ws = self.field_weights(P, w.get("field"))
            for i, wd in zip(ids, ws):
                weights[i] = wd
        # relax the weights over the seams (vertices whose neighbours come from another source, two rings out)
        names = list(self.border)
        Wm = np.zeros((len(verts), len(names)))
        for i, wd in enumerate(weights):
            for bn, wt in wd.items():
                if bn in names:
                    Wm[i, names.index(bn)] += wt
        nb = [set() for _ in verts]
        for f in faces:
            for a in f:
                nb[a].update(f)
        seam = {i for i in range(len(verts)) if any(vcomp[j] != vcomp[i] for j in nb[i])}
        for _ in range(2):
            seam |= {j for i in seam for j in nb[i]}
        seam = sorted(seam)
        for _ in range(3):
            Wn = Wm.copy()
            for i in seam:
                js = list(nb[i])
                Wn[i] = 0.5 * Wm[i] + 0.5 * Wm[js].mean(axis=0)
            Wm = Wn
        weights = []
        for i in range(len(verts)):
            row = Wm[i]
            idx = np.argsort(-row)[:4]
            tot = row[idx].sum()
            weights.append({names[k]: float(row[k] / tot) for k in idx if tot > 0 and row[k] / tot > 0.02})
        print(f"[blend] {self.name}: fused {len(fused)} pieces ({piece_tris} tris) + flesh -> {hi_tris} hi -> "
              f"{len(faces)} tris; kept {len(kept)} separate (vox {vox:.3f}, fillet {self.fillet})")
        self.body = (verts, faces, sws, weights)
        self.pieces = kept
        # the seat as the blended surface has it (the SDF softens a saddle's top by a hair)
        if "SeatY" in self.meta:
            fb = BVHTree.FromPolygons([Vector(v) for v in verts], faces)
            sf = self.meta.get("SeatF", 0.0)
            loc = fb.ray_cast(A(Vector((0, sf, 50))), Vector((0, 0, -1)), 100)[0]
            if loc is not None and abs(loc.z - self.meta["SeatY"]) < 0.15:
                self.meta["SeatY"] = float(loc.z)

    # ---------------------------------------------------------------- assemble
    def assemble(self):
        verts, faces, sws, weights = self.body
        V = [Vector(v) for v in verts]
        F = [tuple(f) for f in faces]
        S = list(sws)
        W = list(weights)
        hull_flags = []
        for pc in self.pieces:
            base = len(V)
            pv = [A(p) for p in pc["v"]]
            V.extend(pv)
            for idx, sw in pc["f"]:
                F.append(tuple(base + i for i in idx))
                S.append(sw)
            w = pc["w"]
            P = np.array([p[:] for p in pv])
            if "bone" in w:
                W.extend({w["bone"]: 1.0} for _ in pv)
            elif "seg" in w:
                W.extend(self.seg_weights(P, w["seg"], w.get("sharp", 4.0)))
            elif "root" in w:
                ww = self.field_weights(np.array([A(Vector(w["root"]))[:]]), w.get("field"))[0]
                W.extend(dict(ww) for _ in pv)
            else:
                W.extend(self.field_weights(P, w.get("field")))
        return V, F, S, W

    def make_objects(self):
        self.fuse_parts()
        V, F, S, W = self.assemble()
        if self.offset_f:
            # slide the whole creature along f under the rider (who always sits over the model origin)
            d = A(Vector((0, self.offset_f, 0)))
            V = [v + d for v in V]
            self.bones = {k: (h + Vector((0, self.offset_f, 0)), t + Vector((0, self.offset_f, 0)), p)
                          for k, (h, t, p) in self.bones.items()}
            self.sockets = {k: (p + Vector((0, self.offset_f, 0)), bn) for k, (p, bn) in self.sockets.items()}
        # armature
        arm = bpy.data.armatures.new(self.name + "_Rig")
        rig = bpy.data.objects.new(self.name + "_Rig", arm)
        bpy.context.scene.collection.objects.link(rig)
        bpy.context.view_layer.objects.active = rig
        bpy.ops.object.mode_set(mode='EDIT')
        for name in self.border:
            h, t, p = self.bones[name]
            eb = arm.edit_bones.new(name)
            eb.head, eb.tail = A(h), A(t)
            eb.roll = 0.0
            if p:
                eb.parent = arm.edit_bones[p]
            eb.use_connect = False
            eb.use_deform = True
        bpy.ops.object.mode_set(mode='OBJECT')
        # mesh
        # drop duplicate / degenerate faces here, with their swatches: validate() would drop them on its own and
        # every later face's swatch would slide one place (stray colour triangles)
        seen_f, F2, S2 = set(), [], []
        for f, sw in zip(F, S):
            key = tuple(sorted(f))
            if len(set(f)) < 3 or key in seen_f:
                continue
            seen_f.add(key)
            F2.append(f)
            S2.append(sw)
        F, S = F2, S2
        me = bpy.data.meshes.new(self.name)
        me.from_pydata([v[:] for v in V], [], F)
        me.update()
        if me.validate(verbose=True):
            print(f"[blend] {self.name}: mesh data repaired")
        # pieces are authored in the mirrored author space: make every island's winding consistent and outward
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        bm.to_mesh(me)
        bm.free()
        me.update()
        names = sorted(set(S))
        for n in names:
            mname = ("SWF_" if n in FACE_SW else "SW_") + n
            m = bpy.data.materials.get(mname) or bpy.data.materials.new(mname)
            c = self.pal[n]
            m.diffuse_color = (c[0], c[1], c[2], 1)
            me.materials.append(m)
        idx = [names.index(s) for s in S]
        me.polygons.foreach_set("material_index", idx)
        ob = bpy.data.objects.new(self.name, me)
        bpy.context.scene.collection.objects.link(ob)
        groups = {}
        for b in self.border:
            groups[b] = ob.vertex_groups.new(name=b)
        for vi, ws in enumerate(W):
            for b, wt in ws.items():
                if b in groups and wt > 1e-4:
                    groups[b].add([vi], wt, 'REPLACE')
        ob.parent = rig
        mod = ob.modifiers.new("Armature", 'ARMATURE')
        mod.object = rig
        for p in me.polygons:
            p.use_smooth = True
        self.rig, self.ob = rig, ob
        return rig, ob

    # ---------------------------------------------------------------- clips
    def clip(self, name, frames, fn):
        """fn(t in [0, 1)) -> {bone: (R author-space 3x3 | None, loc author Vector | None)}; looped."""
        rig = self.rig
        act = bpy.data.actions.new(name)
        act.use_fake_user = True
        rig.animation_data_create()
        rig.animation_data.action = act
        bpy.context.view_layer.objects.active = rig
        Ms = {b.name: b.matrix_local.to_3x3() for b in rig.data.bones}
        Cv = Matrix(((1, 0, 0), (0, -1, 0), (0, 0, 1)))       # author <-> Blender
        for pb in rig.pose.bones:
            pb.rotation_mode = 'QUATERNION'
        for f in range(frames + 1):
            t = (f % frames) / frames
            pose = fn(t)
            for pb in rig.pose.bones:
                R, loc = pose.get(pb.name, (None, None))
                M = Ms[pb.name]
                if R is not None:
                    Rb = Cv @ R @ Cv
                    pb.rotation_quaternion = (M.inverted() @ Rb @ M).to_quaternion()
                else:
                    pb.rotation_quaternion = Quaternion()
                if loc is not None:
                    pb.location = M.inverted() @ A(Vector(loc))
                else:
                    pb.location = Vector()
                pb.keyframe_insert("rotation_quaternion", frame=f)
                pb.keyframe_insert("location", frame=f)
        return act


# ---------------------------------------------------------------- rotations (author space)
def rx(a):
    """pitch: + raises what points forward (nose up) / swings what hangs down forward."""
    return Matrix.Rotation(a, 3, 'X')


def ry(a):
    """roll about the forward axis."""
    return Matrix.Rotation(a, 3, 'Y')


def rz(a):
    """yaw: + turns the nose toward +x? (author: f forward, x side) -- + = toward -x."""
    return Matrix.Rotation(a, 3, 'Z')


def S(t, k=1.0, ph=0.0):
    return math.sin(2 * math.pi * (t * k + ph))


def Cc(t, k=1.0, ph=0.0):
    return math.cos(2 * math.pi * (t * k + ph))


def leg_swing(t, ph, amp, lift, gait_k=1.0):
    """(swing angle, bend) for a leg at phase ph; swing forward while cos > 0."""
    a = 2 * math.pi * (t * gait_k + ph)
    sw = amp * math.sin(a)
    bend = lift * max(0.0, math.cos(a)) ** 1.3
    return sw, bend


# ====================================================================== shared anatomy
def mirror(fn):
    for s in (-1, 1):
        fn(s, "L" if s < 0 else "R")


def horse(b, o=(0.0, 0.0, 0.0), k=1.0, bulk=1.0, legs=4, prefix="", neck_up=0.0, foal=False):
    """A horse: barrel, chest, rump, arched neck, long head, four (or eight) legs with knees, fetlocks and hooves.
    o = offset (author), k = overall scale, bulk = girth. Bones: <p>Body, Chest, Hips, Neck1, Neck2, Head, Tail1..3,
    <leg>_Up/_Low/_Foot. Swatches: body, belly, muzzle, hoof, nose (dark), sock (lower legs; defaults to body)."""
    ox, of, oz = o
    p = prefix

    def P(x, f, z):
        return (ox + x * k, of + f * k, oz + z * k)

    def R(r):
        return r * k

    def E(c, r, sw, bone, d=None, s=3.0):
        b.ell(P(*c), tuple(R(x) for x in r), sw, p + bone, d, s)

    def G(a, bb, r, sw, bone, s=3.0):
        b.seg(P(*a), P(*bb), R(r), sw, p + bone, s)

    g = bulk
    # bones
    b.bone(p + "Body", P(0, -0.2, 3.0), P(0, 0.4, 3.0))
    b.bone(p + "Chest", P(0, 0.4, 3.05), P(0, 1.45, 3.2), p + "Body")
    b.bone(p + "Hips", P(0, -0.2, 3.05), P(0, -1.5, 3.1), p + "Body")
    b.bone(p + "Neck1", P(0, 1.4, 3.45), P(0, 1.9, 4.15 + neck_up), p + "Chest")
    b.bone(p + "Neck2", P(0, 1.9, 4.15 + neck_up), P(0, 2.35, 4.75 + neck_up), p + "Neck1")
    b.bone(p + "Head", P(0, 2.4, 4.85 + neck_up), P(0, 3.4, 4.3 + neck_up), p + "Neck2")
    b.bone(p + "Tail1", P(0, -1.85, 3.55), P(0, -2.2, 3.25), p + "Hips")
    b.bone(p + "Tail2", P(0, -2.2, 3.25), P(0, -2.45, 2.55), p + "Tail1")
    b.bone(p + "Tail3", P(0, -2.45, 2.55), P(0, -2.55, 1.75), p + "Tail2")
    nu = neck_up
    # torso: barrel, deep chest, round rump, withers and croup
    E((0, 0.0, 3.02), (0.96 * g, 1.2, 0.95), "body", "Body")
    E((0, 0.15, 2.62), (0.76 * g, 0.95, 0.52), "belly", "Body")
    E((0, 1.1, 3.05), (0.88 * g, 0.78, 0.98), "body", "Chest")
    E((0, 1.5, 2.8), (0.66 * g, 0.42, 0.68), "body", "Chest")
    E((0, 0.95, 3.62), (0.36 * g, 0.72, 0.4), "body", "Chest")
    E((0, -1.12, 3.12), (0.94 * g, 0.88, 0.9), "body", "Hips")
    E((0, -1.08, 3.64), (0.62 * g, 0.8, 0.38), "body", "Hips")
    E((0, -1.75, 3.32), (0.52 * g, 0.38, 0.52), "body", "Hips")
    # neck (laterally flat, deep at the base), its crest a mane ridge
    E((0, 1.66, 3.6 + nu * 0.2), (0.5 * g, 0.62, 0.8), "body", "Neck1", d=(0, 0.6, 0.8))
    E((0, 1.98, 4.1 + nu * 0.6), (0.4 * g, 0.55, 0.55), "body", "Neck2", d=(0, 0.6, 0.8))
    E((0, 2.26, 4.55 + nu), (0.34 * g, 0.42, 0.42), "body", "Neck2", d=(0, 0.6, 0.8))
    # the crest: a mane-coloured ridge the (blended) locks grow from, broad enough to read as one mane
    E((0, 1.72, 4.12 + nu * 0.6), (0.27, 0.84, 0.3), "mane", "Neck1", d=(0, -0.55, 0.85), s=4.0)
    # head: a broad forehead, deep cheeks, a long face bridge and a soft muzzle
    hz = nu
    E((0, 2.58, 4.92 + hz), (0.33, 0.36, 0.33), "body", "Head")
    E((0, 2.66, 4.64 + hz), (0.32, 0.4, 0.33), "body", "Head", d=(0, 0.8, -0.6))
    G((0, 2.74, 4.9 + hz), (0, 3.26, 4.52 + hz), 0.21, "body", "Head")
    E((0, 3.36, 4.38 + hz), (0.25, 0.27, 0.23), "muzzle", "Head")
    E((0, 3.25, 4.2 + hz), (0.18, 0.21, 0.12), "muzzle", "Head")
    for s in (-1, 1):
        b.ball(P(s * 0.13, 3.5, 4.4 + hz), R(0.06), "nose", p + "Head", s=4.0)
    # legs: muscled forearm / gaskin, knobbly knee and hock, fine cannon, fetlock, pastern, hoof
    fronts = [(1.2, "F")]
    hinds = [(-1.25, "H")]
    if legs == 8:
        fronts = [(1.38, "F"), (0.9, "G")]
        hinds = [(-1.45, "H"), (-0.95, "I")]
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        x = s * 0.46 * g
        for fz, tag in fronts:
            n = f"{tag}{side}"
            b.bone(p + n + "_Up", P(x, fz + 0.05, 2.75), P(x, fz, 1.32), p + "Chest")
            b.bone(p + n + "_Low", P(x, fz, 1.32), P(x, fz + 0.03, 0.42), p + n + "_Up")
            b.bone(p + n + "_Foot", P(x, fz + 0.03, 0.42), P(x, fz + 0.18, 0.05), p + n + "_Low")
            E((x * 0.95, fz + 0.05, 2.68), (0.32, 0.46, 0.62), "body", n + "_Up", d=(0, 0.25, 1))
            G((x, fz + 0.04, 2.35), (x, fz, 1.78), 0.245, "body", n + "_Up")
            G((x, fz, 1.78), (x, fz, 1.38), 0.17, "sock", n + "_Up")
            E((x, fz + 0.01, 1.32), (0.16, 0.18, 0.17), "sock", n + "_Low")
            G((x, fz, 1.28), (x, fz + 0.03, 0.5), 0.125, "sock", n + "_Low")
            E((x, fz + 0.03, 0.45), (0.15, 0.17, 0.14), "sock", n + "_Foot")
            G((x, fz + 0.04, 0.4), (x, fz + 0.11, 0.2), 0.115, "sock", n + "_Foot")
            G((x, fz + 0.12, 0.17), (x, fz + 0.14, 0.07), 0.175, "hoof", n + "_Foot", s=5.0)
        for hz_, tag in hinds:
            n = f"{tag}{side}"
            b.bone(p + n + "_Up", P(x, hz_ - 0.05, 2.85), P(x, hz_ - 0.38, 1.38), p + "Hips")
            b.bone(p + n + "_Low", P(x, hz_ - 0.38, 1.38), P(x, hz_ - 0.3, 0.42), p + n + "_Up")
            b.bone(p + n + "_Foot", P(x, hz_ - 0.3, 0.42), P(x, hz_ - 0.15, 0.05), p + n + "_Low")
            E((x * 0.92, hz_ - 0.05, 2.62), (0.4, 0.6, 0.72), "body", n + "_Up", d=(0, -0.2, 1))
            G((x, hz_ - 0.12, 2.2), (x, hz_ - 0.36, 1.5), 0.225, "body", n + "_Up")
            E((x, hz_ - 0.4, 1.4), (0.15, 0.2, 0.18), "sock", n + "_Low")
            G((x, hz_ - 0.38, 1.36), (x, hz_ - 0.3, 0.5), 0.125, "sock", n + "_Low")
            E((x, hz_ - 0.3, 0.45), (0.15, 0.17, 0.14), "sock", n + "_Foot")
            G((x, hz_ - 0.29, 0.4), (x, hz_ - 0.22, 0.2), 0.115, "sock", n + "_Foot")
            G((x, hz_ - 0.21, 0.17), (x, hz_ - 0.19, 0.07), 0.175, "hoof", n + "_Foot", s=5.0)
    # tail dock
    G((0, -1.8, 3.5), (0, -2.08, 3.35), 0.14, "body", "Tail1")
    info = {"P": P, "R": R, "p": p, "nu": nu, "k": k, "o": o, "fronts": fronts, "hinds": hinds, "g": g}
    return info


def horse_face(b, h, eye="eye", ear_sw="body", ear_in="ear_in", ears=True):
    """eyes, ears (after build_body)."""
    P, R, p, nu = h["P"], h["R"], h["p"], h["nu"]
    for s in (-1, 1):
        c = Vector(P(0, 2.78, 4.8 + nu))
        hit, n = b.cast_out(c, Vector((s * 1.0, 0.35, 0.25)))
        if hit is not None:
            b.sphere(hit - n * R(0.02), (R(0.07), R(0.09), R(0.075)), eye, {"bone": p + "Head"}, seg=8, rings=5,
                     d=(0, 1, -0.2))
            b.sphere(hit + n * R(0.035) + Vector((0, R(0.03), R(0.03))), R(0.022), "eye_hi", {"bone": p + "Head"},
                     seg=5, rings=3)
        if ears:
            base = Vector(P(s * 0.15, 2.55, 5.08 + nu))
            pts = [base, base + Vector((s * R(0.05), R(-0.02), R(0.2))), base + Vector((s * R(0.08), R(-0.06), R(0.36))),
                   base + Vector((s * R(0.08), R(-0.08), R(0.46)))]
            b.tube(pts, [R(0.1), R(0.1), R(0.06), 0], ear_sw, {"bone": p + "Head"}, sides=6, flat=0.55,
                   up=(0, 1, 0))


def crest_points(b, h, n=8, f0=1.45, f1=2.5):
    """the neck's top line (ray cast from above) from the withers to the poll."""
    P, nu = h["P"], h["nu"]
    out = []
    for i in range(n):
        f = lerp(f0, f1, i / (n - 1))
        c = Vector(P(0, f, 3.4 + (4.8 - 3.4) * (f - f0) / (f1 - f0) + nu * (f - f0) / (f1 - f0)))
        hit, nrm = b.cast_out(c, Vector((0, -0.45, 1.0)))
        if hit is not None:
            out.append((hit, nrm, f))
    return out


def mane(b, h, sw_fn, length=0.75, locks=2, flame=False, spread=1.0, root_sink=0.08):
    """locks along the crest, falling to alternate sides (flame: standing up and back)."""
    P, R, p = h["P"], h["R"], h["p"]
    b.fill_own = True
    pts = crest_points(b, h, n=9)
    rnd = random.Random(hash(b.id) & 0xffff)
    for i, (hit, nrm, f) in enumerate(pts):
        for j in range(locks):
            s = (-1) ** (i + j)
            L = R(length) * (0.85 + 0.3 * rnd.random()) * (0.8 if i in (0, len(pts) - 1) else 1.0)
            root = hit - nrm * R(root_sink) + Vector((s * R(0.04) * spread, R(0.05) * j, 0))
            if flame:
                d1 = (Vector((s * 0.15, -0.55, 0.85))).normalized()
                pts_ = [root, root + d1 * L * 0.4, root + (d1 + Vector((0, -0.3, 0.1))).normalized() * L * 0.75,
                        root + Vector((s * 0.05, -0.75, 0.65)).normalized() * L * 1.05]
                rr = [R(0.12), R(0.11), R(0.07), 0]
            else:
                d1 = Vector((s * 0.55 * spread, -0.25, 0.35)).normalized()
                pts_ = [root, root + d1 * L * 0.35, root + d1 * L * 0.55 + Vector((s * L * 0.05, -L * 0.08, -L * 0.3)),
                        root + d1 * L * 0.6 + Vector((s * L * 0.08, -L * 0.15, -L * 0.62))]
                rr = [R(0.11), R(0.1), R(0.065), 0]
            b.tube(pts_, rr, sw_fn(i, j), {"root": root, "field": [p + "Neck1", p + "Neck2", p + "Head", p + "Chest"]},
                   sides=5, flat=0.6, up=nrm)
    # forelock
    head = Vector(P(0, 2.62, 5.15 + h["nu"]))
    hit, nrm = b.cast_out(Vector(P(0, 2.62, 4.9 + h["nu"])), Vector((0, 0.3, 1)))
    if hit is not None:
        for s in (-1, 0, 1):
            root = hit - nrm * R(0.05) + Vector((s * R(0.06), 0, 0))
            pts_ = [root, root + Vector((s * R(0.04), R(0.18), R(0.04))), root + Vector((s * R(0.06), R(0.3), R(-0.12))),
                    root + Vector((s * R(0.06), R(0.33), R(-0.3)))]
            b.tube(pts_, [R(0.08), R(0.07), R(0.045), 0], sw_fn(0, 0), {"bone": p + "Head"}, sides=5, flat=0.6,
                   up=(0, 0, 1))
    b.fill_own = False


def tail(b, h, sw_fn, n=9, length=2.0, flame=False, fan=1.0):
    P, R, p = h["P"], h["R"], h["p"]
    root = Vector(P(0, -2.05, 3.4))
    rnd = random.Random((hash(b.id) >> 3) & 0xffff)
    bones = [p + "Tail1", p + "Tail2", p + "Tail3"]
    for i in range(n):
        a = (i / max(n - 1, 1) - 0.5) * 2
        L = R(length) * (0.8 + 0.3 * rnd.random())
        r0 = root + Vector((a * R(0.08), rnd.uniform(-1, 1) * R(0.04), rnd.uniform(-1, 1) * R(0.05)))
        if flame:
            pts = [r0, r0 + Vector((a * R(0.15) * fan, -L * 0.35, L * 0.1)),
                   r0 + Vector((a * R(0.3) * fan, -L * 0.7, L * 0.05)), r0 + Vector((a * R(0.4) * fan, -L * 1.0, L * 0.12))]
        else:
            pts = [r0, r0 + Vector((a * R(0.12) * fan, -L * 0.2, -L * 0.12)),
                   r0 + Vector((a * R(0.22) * fan, -L * 0.33, -L * 0.45)),
                   r0 + Vector((a * R(0.26) * fan, -L * 0.36, -L * 0.75)),
                   r0 + Vector((a * R(0.2) * fan, -L * 0.33, -L * 0.98))]
        rr = [R(0.12), R(0.14), R(0.12), R(0.07), 0][:len(pts) - 1] + [0]
        b.fill_own = True
        b.tube(pts, rr, sw_fn(i), {"seg": bones}, sides=5, flat=0.7, up=(0, 1, 0))
        b.fill_own = False


def _saddle(b, h, cloth="cloth", trim="trim", seat="saddle", seat_dk="saddle_dk", metal="gold", fz=-0.05, length=1.0,
           girth=True, stirrups=True, cloth_ang=68, cloth_len=1.0):
    """saddle cloth + saddle + girth + stirrups on a horse-like barrel; records SeatY."""
    P, R, p = h["P"], h["R"], h["p"]
    a, bb = Vector(P(0, fz - 1.0, 3.0)), Vector(P(0, fz + 1.0, 3.0))
    w = {"field": [p + "Body", p + "Chest", p + "Hips"]}

    def cl(u, v, side):
        edge = u < 0.12 or u > 0.88 or v < 0.08 or v > 0.92
        return trim if edge and side != 'bottom' else cloth
    L0 = 0.5 - 0.42 * cloth_len * length
    L1 = 0.5 + 0.42 * cloth_len * length
    b.wrap(a, bb, L0, L1, -cloth_ang, cloth_ang, 8, 12, lambda u, v: R(0.045), cl, w, lift=R(0.01))

    def prof(u, v):
        side = abs(v - 0.5) * 2
        cant = smooth01(0.3, 0.0, u) * 0.3
        pomm = smooth01(0.75, 1.0, u) * 0.2
        # a cushion, not a block: the thickness runs out to the edges (blended, it reads as one sculpted seat)
        env = (1 - side ** 3) * (0.25 + 0.75 * smooth01(0.0, 0.12, u) * smooth01(1.0, 0.88, u))
        return R(0.012 + (0.06 + (0.1 + cant + pomm) * (1 - side ** 2.2)) * env)

    def sd(u, v, side):
        if side == 'top' and (u < 0.12 or u > 0.9):
            return seat_dk
        return seat if side != 'edge' else seat_dk
    S0, S1 = 0.5 - 0.27 * length, 0.5 + 0.27 * length
    b.wrap(a, bb, S0, S1, -48, 48, 8, 10, prof, sd, w, lift=R(0.05))
    if girth:
        b.wrap(a, bb, 0.66, 0.7, -180, 180, 1, 24, lambda u, v: R(0.035), seat_dk, w, lift=R(0.01))
    if stirrups:
        for s in (-1, 1):
            c = Vector(P(s * 0.75, fz + 0.12, 3.25))
            hit, n = b.cast_out(Vector(P(0, fz + 0.12, 3.2)), Vector((s, 0, -0.15)))
            if hit is None:
                continue
            top = hit + n * R(0.07)
            low = top + Vector((s * R(0.06), 0, R(-1.05)))
            b.tube([top, lerp(top, low, 0.5) + Vector((s * R(0.05), 0, 0)), low], [R(0.04)] * 3, seat_dk,
                   {"bone": p + "Body"}, sides=4, flat=0.35, up=(s, 0, 0))
            ring = [low + Vector((s * R(0.03) * math.sin(a2), R(0.13) * math.cos(a2), R(-0.12) - R(0.1) * math.cos(a2)))
                    for a2 in [math.radians(x) for x in range(-90, 271, 45)]]
            b.tube(ring, [R(0.03)] * len(ring), metal, {"bone": p + "Body"}, sides=4, cap0=False, cap1=False)
    # the seat: top of the saddle above its middle
    seat_p = b_top_of_pieces(b, P(0, fz - 0.05, 0)[0], P(0, fz - 0.05, 0)[1])
    b.meta["SeatY"] = seat_p
    b.meta["SeatF"] = P(0, fz - 0.05, 0)[1]


def b_top_of_pieces(b, x, f):
    """the highest piece surface over (x, f) (ray from above through the accessory triangles)."""
    tris = []
    for pc in b.pieces:
        for idx, _ in pc["f"]:
            vs = [pc["v"][i] for i in idx]
            for k in range(1, len(vs) - 1):
                tris.append((vs[0], vs[k], vs[k + 1]))
    best = None
    o = Vector((x, f, 50))
    d = Vector((0, 0, -1))
    from mathutils.geometry import intersect_ray_tri
    for t in tris:
        hit = intersect_ray_tri(t[0], t[1], t[2], d, o, True)
        if hit is not None and (best is None or hit.z > best):
            best = hit.z
    if best is None:
        hb = b.top(x, f)
        best = hb.z if hb is not None else 3.5
    return float(best)


def bridle(b, h, strap="saddle_dk", metal="gold", reins=True, seat_f=None):
    P, R, p, nu = h["P"], h["R"], h["p"], h["nu"]
    ha, hb = Vector(P(0, 2.55, 4.9 + nu)), Vector(P(0, 3.45, 4.3 + nu))
    w = {"bone": p + "Head"}
    b.wrap(ha, hb, 0.72, 0.76, -180, 180, 1, 16, lambda u, v: R(0.03), strap, w, lift=R(0.008))   # noseband
    b.wrap(ha, hb, 0.08, 0.12, -150, 150, 1, 14, lambda u, v: R(0.03), strap, w, lift=R(0.008))   # headstall
    # cheek straps
    for s in (-1, 1):
        c = Vector(P(0, 2.95, 4.6 + nu))
        hit, n = b.cast_out(c, Vector((s, 0.1, 0)))
        if hit is None:
            continue
        top = Vector(P(s * 0.27, 2.62, 4.95 + nu))
        bot = Vector(P(s * 0.22, 3.3, 4.35 + nu))
        mid = hit + n * R(0.02)
        b.tube([top, mid, bot], [R(0.028)] * 3, strap, w, sides=4, flat=0.4, up=(s, 0, 0))
        b.sphere(bot, R(0.06), metal, w, seg=6, rings=4)
        if reins and seat_f is not None:
            end = Vector((s * R(0.35), seat_f + R(0.55), b.meta.get("SeatY", 4.0) + R(0.05)))
            midr = lerp(bot, end, 0.5) + Vector((s * R(0.12), 0, R(-0.45)))
            pts = [bot, lerp(bot, midr, 0.5) + Vector((0, 0, R(-0.08))), midr, lerp(midr, end, 0.5) + Vector((0, 0, R(-0.06))), end]
            b.tube(pts, [R(0.025)] * 5, strap, {"seg": [p + "Head", p + "Neck2", p + "Neck1", p + "Chest"]}, sides=4)


# ====================================================================== quadruped clips
def quad_clips(b, h, gait="gallop", run_frames=18, idle_frames=120, wings=None, tail_bones=None, extra=None,
               neck=("Neck1", "Neck2", "Head"), heads=None, amp=1.0):
    """Idle + Run for a four- (or eight-) legged rig made by horse() (or the same bone names)."""
    p = h["p"] if h else ""
    legs = [n[:-3] for n in b.border if n.endswith("_Up") and n.startswith(p)]
    tail_bones = tail_bones or [p + "Tail1", p + "Tail2", p + "Tail3"]
    tail_bones = [t for t in tail_bones if t in b.bones]
    # phases (rotary gallop / bound / trot)
    def phase(name):
        tag = name[len(p):]
        front = tag[0] in "FG"
        right = tag[1] == "R"
        extra_ph = 0.08 if tag[0] in "GI" else 0.0
        if gait == "gallop":
            base = (0.0 if not front else 0.5) + (0.12 if right else 0.0)
        elif gait == "bound":
            base = (0.0 if not front else 0.45) + (0.06 if right else 0.0)
        elif gait == "pace":
            base = 0.0 if not right else 0.5
        else:  # trot
            base = 0.0 if (front == right) else 0.5
        return base + extra_ph

    def run(t):
        out = {}
        bob = abs(S(t, 1, 0.1)) if gait != "trot" else abs(S(t, 2))
        out[p + "Body"] = (rx(0.07 * S(t, 1, 0.3) * amp), Vector((0, 0, (0.22 * bob - 0.08) * amp)))
        out[p + "Chest"] = (rx(0.05 * S(t, 1, 0.55) * amp), None)
        out[p + "Hips"] = (rx(-0.06 * S(t, 1, 0.05) * amp), None)
        for leg in legs:
            ph = phase(leg)
            front = leg[len(p)] in "FG"
            swa, bend = leg_swing(t, ph, 0.62 if front else 0.55, 1.0 if front else 0.75)
            out[leg + "_Up"] = (rx(swa * amp), None)
            if front:
                out[leg + "_Low"] = (rx(-bend * 1.25 * amp), None)
                out[leg + "_Foot"] = (rx(-bend * 0.6 * amp + 0.15 * max(0, -math.sin(2 * math.pi * (t + ph)))), None)
            else:
                out[leg + "_Low"] = (rx(bend * 0.55 * amp - 0.1), None)
                out[leg + "_Foot"] = (rx(-bend * 0.9 * amp), None)
        n1, n2, hd = (p + x for x in neck)
        out[n1] = (rx(-0.1 * S(t, 1, 0.6) * amp - 0.12), None)
        out[n2] = (rx(-0.06 * S(t, 1, 0.7) * amp), None)
        out[hd] = (rx(0.1 * S(t, 1, 0.75) * amp + 0.12), None)
        for i, tb in enumerate(tail_bones):
            out[tb] = (rx(0.35 + 0.08 * i - 0.12 * S(t, 1, 0.2 + i * 0.1)) @ rz(0.08 * S(t, 1, i * 0.15)), None)
        if wings:
            wings(out, t, True)
        if extra:
            extra(out, t, True)
        return out

    def idle(t):
        out = {}
        br = S(t, 2)
        out[p + "Body"] = (rx(0.008 * br), Vector((0, 0, 0.025 * br)))
        out[p + "Chest"] = (rx(0.01 * br), None)
        n1, n2, hd = (p + x for x in neck)
        look = 0.22 * S(t, 1, 0.1) * smooth01(0.0, 0.25, abs(S(t, 1, 0.1)))
        graze = -0.1 * max(0.0, S(t, 1, 0.55)) ** 3
        out[n1] = (rx(0.03 * S(t, 2, 0.2) + graze) @ rz(look * 0.4), None)
        out[n2] = (rx(0.02 * S(t, 2, 0.3)) @ rz(look * 0.35), None)
        out[hd] = (rx(0.04 * S(t, 2, 0.4) - graze * 0.5) @ rz(look * 0.3) @ ry(0.04 * S(t, 1, 0.3)), None)
        # weight shift + a hind hoof cocked
        for leg in legs:
            tag = leg[len(p):]
            if tag[0] in "HI" and tag[1] == "R":
                cock = smooth01(0.25, 0.4, t) * (1 - smooth01(0.75, 0.9, t))
                out[leg + "_Up"] = (rx(0.05 * cock), None)
                out[leg + "_Low"] = (rx(0.25 * cock), None)
                out[leg + "_Foot"] = (rx(-0.45 * cock), None)
        # a stamp of the left fore at ~60%
        st = smooth01(0.58, 0.63, t) * (1 - smooth01(0.66, 0.71, t))
        for leg in legs:
            tag = leg[len(p):]
            if tag[0] == "F" and tag[1] == "L":
                out[leg + "_Up"] = (rx(0.25 * st), None)
                out[leg + "_Low"] = (rx(-0.7 * st), None)
        for i, tb in enumerate(tail_bones):
            out[tb] = (rx(0.1 + 0.03 * i) @ rz(0.18 * S(t, 3, i * 0.08) * (0.6 + 0.4 * S(t, 1))), None)
        if wings:
            wings(out, t, False)
        if extra:
            extra(out, t, False)
        return out
    b.clip("Idle", idle_frames, idle)
    b.clip("Run", run_frames, run)


def wing_rig(b, h, root_f=0.9, root_z=3.75, span=4.0, prefix=""):
    """bones Wing<L|R>1..3 from the shoulders; rest pose: half raised, swept back."""
    P, R, p = h["P"], h["R"], h["p"]
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        r0 = Vector(P(s * 0.45, root_f, root_z))
        e1 = r0 + Vector((s * R(span * 0.3), R(-0.2), R(0.45)))
        e2 = e1 + Vector((s * R(span * 0.32), R(-0.35), R(0.3)))
        e3 = e2 + Vector((s * R(span * 0.38), R(-0.6), R(0.05)))
        b.bone(p + f"Wing{side}1", r0, e1, p + "Chest")
        b.bone(p + f"Wing{side}2", e1, e2, p + f"Wing{side}1")
        b.bone(p + f"Wing{side}3", e2, e3, p + f"Wing{side}2")


def slab(b, cols, sw_fn, w, up=(0, 0, 1), thick=(0.1, 0.02), under=0.03):
    """a feathered sheet: cols = [[p_row0 (leading), ..., p_rowN (trailing)], ...] author points; a closed slab with
    top raised by thick (leading -> trailing) and bottom lowered by under * (1 - v). sw_fn(col, row) -> swatch."""
    upv = Vector(up).normalized()
    nc, nr = len(cols), len(cols[0])
    verts, faces = [], []
    for ci, col in enumerate(cols):
        for ri, p in enumerate(col):
            v = ri / (nr - 1)
            verts.append(Vector(p) + upv * lerp(thick[0], thick[1], v))
    off = len(verts)
    for ci, col in enumerate(cols):
        for ri, p in enumerate(col):
            v = ri / (nr - 1)
            verts.append(Vector(p) - upv * (under * (1 - v) + 0.006))

    def t(ci, ri):
        return ci * nr + ri

    def bt(ci, ri):
        return off + ci * nr + ri
    for ci in range(nc - 1):
        for ri in range(nr - 1):
            sw = sw_fn(ci, ri)
            faces.append(((t(ci, ri), t(ci, ri + 1), t(ci + 1, ri + 1), t(ci + 1, ri)), sw))
            faces.append(((bt(ci, ri), bt(ci + 1, ri), bt(ci + 1, ri + 1), bt(ci, ri + 1)), sw))
        sw = sw_fn(ci, 0)
        faces.append(((t(ci, 0), t(ci + 1, 0), bt(ci + 1, 0), bt(ci, 0)), sw))
        sw = sw_fn(ci, nr - 2)
        faces.append(((t(ci, nr - 1), bt(ci, nr - 1), bt(ci + 1, nr - 1), t(ci + 1, nr - 1)), sw))
    for ri in range(nr - 1):
        faces.append(((t(0, ri), bt(0, ri), bt(0, ri + 1), t(0, ri + 1)), sw_fn(0, ri)))
        faces.append(((t(nc - 1, ri), t(nc - 1, ri + 1), bt(nc - 1, ri + 1), bt(nc - 1, ri)), sw_fn(nc - 2, ri)))
    # make the winding consistent with the top facing up
    b.piece(verts, faces, w, kind="blade")


def wing_feathers(b, h, sw_main="wing", sw_alt="wing_sec", sw_pri="wing", tip="wing_tip", span=4.0, prefix="",
                  sw_cov=None, n_sec=7, n_pri=7, chord=1.0):
    """a stylised feathered wing on the Wing*1..3 bones: a main sheet with a scalloped trailing edge (one scallop per
    flight feather, alternating swatches, tips coloured), two covert layers over it."""
    p, R = h["p"], h["R"]
    sw_cov = sw_cov or sw_main
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        names = [p + f"Wing{side}{i}" for i in (1, 2, 3)]
        pts = [Vector(b.bones[names[0]][0])] + [Vector(b.bones[n][1]) for n in names]
        lens = [(pts[i + 1] - pts[i]).length for i in range(3)]
        tot = sum(lens)

        def lead(u):
            d = u * tot
            for i in range(3):
                if d <= lens[i] or i == 2:
                    return lerp(pts[i], pts[i + 1], min(d / lens[i], 1.0))
                d -= lens[i]
        armdir = (pts[3] - pts[2]).normalized()
        back = Vector((0, -1, 0))

        def fdir(u):
            if u < 0.5:
                return (back + Vector((s * 0.15 * u, 0, -0.03))).normalized()
            k = (u - 0.5) / 0.5
            ang = math.radians(lerp(12, 78, k ** 1.2))
            return (back * math.cos(ang) + armdir * math.sin(ang)).normalized()

        def flen(u):
            if u < 0.5:
                return R(span) * lerp(0.2, 0.3, u / 0.5) * chord
            k = (u - 0.5) / 0.5
            return R(span) * lerp(0.36, 0.26, k ** 1.5) * chord
        nf = n_sec + n_pri
        cols = []
        meta = []
        for c in range(2 * nf + 1):
            u = 0.02 + 0.98 * c / (2 * nf)
            tipc = c % 2 == 1
            L = lead(u)
            d = fdir(u)
            ln = flen(u) * (1.0 if tipc else 0.8)
            if c == 0:
                ln *= 0.6
            row = [L, L + d * ln * 0.45, L + d * ln * (0.85 if tipc else 1.0)]
            if tipc:
                row[2] = L + d * ln
            cols.append(row)
            meta.append((u, c // 2))

        def swf(ci, ri):
            u, fi = meta[ci]
            prim = u >= 0.5
            if ri >= 1 and prim and tip:
                return tip
            if ri >= 1:
                return sw_alt if fi % 2 else sw_main
            return sw_main
        slab(b, cols, swf, {"seg": names, "sharp": 3.0}, thick=(R(0.1), R(0.02)), under=R(0.04))
        # coverts: two shorter scalloped layers on top
        for layer, (share, lift, nfeat) in enumerate(((0.5, 0.06, nf + 3), (0.24, 0.1, nf + 6))):
            cols = []
            for c in range(2 * nfeat + 1):
                u = 0.0 + 0.97 * c / (2 * nfeat)
                tipc = c % 2 == 1
                L = lead(u) + Vector((0, 0, R(lift)))
                d = fdir(u * 0.85)
                ln = flen(u) * share * (1.0 if tipc else 0.72)
                cols.append([L - d * R(0.04), L + d * ln * 0.5, L + d * ln])
            slab(b, cols, lambda ci, ri: sw_cov, {"seg": names, "sharp": 3.0}, thick=(R(0.08), R(0.02)), under=R(0.02))


def wing_anim(p, fold_idle=True, beat=1.0, k_run=2):
    """the flap: Wing*1 lifts/drops (about the forward axis), *2/*3 follow late; idle: folded back along the body."""
    def fn(out, t, running):
        for s in (-1, 1):
            side = "L" if s < 0 else "R"
            if running:
                a = S(t, k_run, 0.0)
                lag = S(t, k_run, -0.12)
                out[p + f"Wing{side}1"] = (ry(-s * (0.15 + 0.75 * a) * beat) @ rz(s * 0.1 * a), None)
                out[p + f"Wing{side}2"] = (ry(-s * 0.35 * lag * beat), None)
                out[p + f"Wing{side}3"] = (ry(-s * 0.3 * S(t, k_run, -0.22) * beat), None)
            else:
                ruff = 0.05 * S(t, 2) + 0.2 * max(0.0, S(t, 1, 0.3)) ** 8
                # folded: the sheet rolled down (feathers hanging), the arm swept back along the flank
                out[p + f"Wing{side}1"] = (ry(s * (0.32 - ruff * 0.6)) @ rz(-s * 1.32) @ rx(1.3), None)
                out[p + f"Wing{side}2"] = (rz(-s * 0.08 * ruff), None)
                out[p + f"Wing{side}3"] = (None, None)
    return fn


# ====================================================================== palettes (sRGB; the SHADE tone, see npc_to_roblox.ramp)
BASE = {"eye": (0.07, 0.05, 0.08), "eye_hi": (1.0, 1.0, 1.0), "nose": (0.2, 0.15, 0.16), "gold": (0.93, 0.72, 0.28),
        "saddle": (0.52, 0.31, 0.17), "saddle_dk": (0.33, 0.19, 0.11), "metal": (0.62, 0.64, 0.68)}


def pal(**kw):
    d = dict(BASE)
    for k, v in kw.items():
        d[k] = v
    return d


# ====================================================================== recipes
def r_pegasus(mid):
    b = Mount(mid, "Pegasus", pal(body=(0.92, 0.92, 0.95), belly=(0.97, 0.97, 0.99), muzzle=(0.82, 0.76, 0.8),
                                  sock=(0.92, 0.92, 0.95), hoof=(0.9, 0.68, 0.25), mane=(0.98, 0.8, 0.36),
                                  mane_dk=(0.88, 0.6, 0.2), cloth=(0.22, 0.4, 0.74), trim=(0.95, 0.76, 0.32),
                                  wing=(0.95, 0.95, 0.98), wing_sec=(0.88, 0.89, 0.95), wing_tip=(1.0, 0.86, 0.52)))
    h = horse(b, neck_up=0.1)
    wing_rig(b, h, span=3.7)
    b.build_body()
    horse_face(b, h)
    mane(b, h, lambda i, j: "mane" if (i + j) % 3 else "mane_dk", length=0.85)
    tail(b, h, lambda i: "mane" if i % 3 else "mane_dk", length=2.1)
    saddle(b, h)
    bridle(b, h, strap="saddle_dk", seat_f=b.meta["SeatF"])
    wing_feathers(b, h, "wing", "wing_sec", "wing", "wing_tip", span=3.7, sw_cov="wing")
    b.make_objects()
    quad_clips(b, h, "gallop", wings=wing_anim(""))
    b.meta.update(RunSpeed=26.0, Gait="Gallop")
    return b



# ---------------------------------------------------------------- more shapes
def panel(b, origin, d, up, w, hgt, nu, nv, thick, sw, wspec, lift=0.02):
    """a plate conformed to the body: parallel rays from a grid around `origin` (inside the body) along d."""
    d, up = Vector(d).normalized(), Vector(up)
    sd = d.cross(up).normalized()
    up = sd.cross(d).normalized()
    bot, topv = [], []
    for i in range(nu + 1):
        rb, rt = [], []
        for j in range(nv + 1):
            u, v = i / nu - 0.5, j / nv - 0.5
            o = Vector(origin) + sd * (u * w) + up * (v * hgt)
            hit, nrm = b.cast_out(o, d)
            if hit is None:
                hit, nrm = o + d * 0.5, d
            nn = (nrm * 0.7 + d * 0.3).normalized()
            p = hit + nn * lift
            rb.append(p)
            rt.append(p + nn * max(thick(i / nu, j / nv), 0.004))
        bot.append(rb)
        topv.append(rt)
    verts = [p for row in bot for p in row] + [p for row in topv for p in row]
    off = (nu + 1) * (nv + 1)
    faces = []
    swf = sw if callable(sw) else (lambda u, v, side: sw)

    def vid(i, j, o=0):
        return o + i * (nv + 1) + j
    for i in range(nu):
        for j in range(nv):
            u, v = (i + 0.5) / nu, (j + 0.5) / nv
            faces.append(((vid(i, j, off), vid(i + 1, j, off), vid(i + 1, j + 1, off), vid(i, j + 1, off)), swf(u, v, 'top')))
            faces.append(((vid(i, j + 1), vid(i + 1, j + 1), vid(i + 1, j), vid(i, j)), swf(u, v, 'bottom')))
    for i in range(nu):
        for j in (0, nv):
            faces.append(((vid(i, j), vid(i + 1, j), vid(i + 1, j, off), vid(i, j, off)), swf((i + .5) / nu, j / nv, 'edge')))
    for j in range(nv):
        for i in (0, nu):
            faces.append(((vid(i, j), vid(i, j, off), vid(i, j + 1, off), vid(i, j + 1)), swf(i / nu, (j + .5) / nv, 'edge')))
    b.piece(verts, faces, wspec, kind="wrap")
    return topv


def disc(b, c, n, r, sw, wspec, sides=16, thick=0.08, rays=0, ray_len=0.3, sw_ray=None, up=(0, 0, 1)):
    """a disc (coin) of radius r facing n; rays: spikes around the rim."""
    c, n = Vector(c), Vector(n).normalized()
    b.tube([c - n * thick / 2, c + n * thick / 2], [r, r], sw, wspec, sides=sides, up=up)
    if rays:
        upv = Vector(up)
        e1 = (upv - n * upv.dot(n)).normalized()
        e2 = n.cross(e1)
        for k in range(rays):
            a = 2 * math.pi * (k + 0.5) / rays
            dr = e1 * math.cos(a) + e2 * math.sin(a)
            base = c + dr * (r * 0.85)
            b.tube([base, base + dr * (ray_len * 0.6), base + dr * ray_len], [r * 0.22, r * 0.12, 0], sw_ray or sw, wspec,
                   sides=4, flat=0.35, up=n)


def eyes_on(b, centre, dirs, r, bone, sw="eye", hi=True, sink=0.02):
    for d in dirs:
        hit, n = b.cast_out(Vector(centre), Vector(d))
        if hit is None:
            continue
        rr = r if isinstance(r, (tuple, list)) else (r, r * 1.2, r)
        b.sphere(hit - n * sink, rr, sw, {"bone": bone}, seg=8, rings=5, d=(0, 1, -0.2))
        if hi:
            b.sphere(hit + n * (rr[0] * 0.45) + Vector((0, rr[0] * 0.35, rr[0] * 0.35)), rr[0] * 0.32, "eye_hi",
                     {"bone": bone}, seg=5, rings=3)


# ====================================================================== horse recipes
def r_asphodel(mid):
    b = Mount(mid, "AsphodelNightmare", pal(body=(0.66, 0.84, 0.86), belly=(0.78, 0.92, 0.93), muzzle=(0.5, 0.68, 0.72),
                                            sock=(0.8, 0.96, 0.96), hoof=(0.45, 0.95, 0.85), mane=(0.62, 0.96, 0.9),
                                            glow_mane=(0.55, 0.97, 0.88), glow_hi=(0.85, 1.0, 0.97), eye_glow=(0.6, 1.0, 0.92),
                                            cloth=(0.17, 0.22, 0.3), trim=(0.55, 0.92, 0.9), saddle=(0.2, 0.24, 0.32),
                                            saddle_dk=(0.12, 0.15, 0.2), gold=(0.75, 0.9, 0.92), nose=(0.3, 0.42, 0.46)))

    def paint(p, n, sw):
        if sw in ("body", "sock") and p[2] < 1.6:       # the legs fade into light
            return "sock" if p[2] > 0.9 else "glow_hi"
        if sw == "hoof":
            return "glow_mane"
        return sw
    b.paint = paint
    h = horse(b, neck_up=0.05, bulk=0.97)
    b.build_body()
    horse_face(b, h, eye="eye_glow")
    mane(b, h, lambda i, j: "glow_mane" if (i + j) % 2 else "glow_hi", length=1.0, flame=True)
    tail(b, h, lambda i: "glow_mane" if i % 2 else "glow_hi", length=2.2, flame=True, fan=1.6)
    saddle(b, h, cloth="cloth", trim="trim", seat="saddle", seat_dk="saddle_dk", metal="gold")
    bridle(b, h, strap="saddle_dk", metal="gold", seat_f=b.meta["SeatF"])
    b.socket("Mane", h["P"](0, 2.0, 4.6), "Neck2")
    b.socket("Tail", h["P"](0, -2.6, 3.2), "Tail2")
    b.socket("Body", h["P"](0, 0, 3.0), "Body")
    b.make_objects()
    quad_clips(b, h, "gallop")
    b.meta.update(RunSpeed=26.0, Gait="Gallop")
    return b


def r_erebus(mid):
    b = Mount(mid, "NightmareSteed", pal(body=(0.2, 0.17, 0.27), belly=(0.26, 0.22, 0.34), muzzle=(0.15, 0.13, 0.2),
                                         sock=(0.2, 0.17, 0.27), hoof=(0.7, 0.4, 1.0), mane=(0.4, 0.22, 0.6),
                                         glow_v=(0.7, 0.4, 1.0), glow_hi=(0.88, 0.74, 1.0), eye_glow=(0.85, 0.6, 1.0),
                                         plate=(0.36, 0.28, 0.52), plate_dk=(0.22, 0.17, 0.33), trim=(0.82, 0.7, 1.0),
                                         cloth=(0.32, 0.2, 0.5), saddle=(0.2, 0.15, 0.27), saddle_dk=(0.13, 0.1, 0.17),
                                         gold=(0.78, 0.66, 0.98), nose=(0.08, 0.06, 0.1)))

    def paint(p, n, sw):
        return "glow_v" if sw == "hoof" else sw
    b.paint = paint
    h = horse(b, neck_up=0.12, bulk=1.08)
    b.build_body()
    P, R = h["P"], h["R"]
    horse_face(b, h, eye="eye_glow")
    mane(b, h, lambda i, j: "glow_v" if (i + j) % 2 else "glow_hi", length=1.1, flame=True)
    tail(b, h, lambda i: "glow_v" if i % 2 else "glow_hi", length=2.3, flame=True, fan=1.4)
    nu = h["nu"]
    # barding: a chanfron down the face, a peytral over the chest, crinet plates on the neck
    face_up = Vector((0, 0.55, 0.83))
    panel(b, P(0, 2.9, 4.65 + nu), (0, 0.4, 1.0), (0, 1, 0), 0.42, 0.95, 3, 5,
          lambda u, v: R(0.07) * (1 - abs(u - 0.5) * 1.2),
          lambda u, v, side: "trim" if (side == 'top' and (u < 0.2 or u > 0.8)) else "plate", {"bone": "Head"})
    hit, n = b.cast_out(Vector(P(0, 2.62, 4.85 + nu)), Vector((0, 0.45, 1)))
    if hit is not None:
        b.tube([hit - n * 0.05, hit + n * R(0.25) + Vector((0, R(0.08), 0)), hit + n * R(0.62) + Vector((0, R(0.22), 0))],
               [R(0.09), R(0.06), 0], "trim", {"bone": "Head"}, sides=5)
    a, bb = Vector(P(0, 0.6, 2.9)), Vector(P(0, 2.2, 2.9))
    b.wrap(a, bb, 0.55, 0.85, -110, 110, 4, 14, lambda u, v: R(0.08),
           lambda u, v, side: "trim" if (side == 'top' and (u > 0.75 or v < 0.08 or v > 0.92)) else "plate",
           {"field": ["Chest", "Body"]}, lift=R(0.02), up=(0, 0, -1))
    saddle(b, h, cloth="cloth", trim="trim", seat="saddle", seat_dk="saddle_dk", metal="gold")
    bridle(b, h, strap="plate_dk", metal="gold", seat_f=b.meta["SeatF"])
    b.socket("Mane", P(0, 2.0, 4.7), "Neck2")
    b.socket("Tail", P(0, -2.6, 3.2), "Tail2")
    b.socket("Body", P(0, 0, 3.0), "Body")
    b.make_objects()
    quad_clips(b, h, "gallop")
    b.meta.update(RunSpeed=26.0, Gait="Gallop")
    return b


def r_sleipnir(mid):
    b = Mount(mid, "SleipnirFoal", pal(body=(0.6, 0.62, 0.67), belly=(0.74, 0.76, 0.8), muzzle=(0.42, 0.43, 0.47),
                                       sock=(0.34, 0.36, 0.42), hoof=(0.25, 0.26, 0.3), mane=(0.26, 0.28, 0.34),
                                       mane_lt=(0.38, 0.4, 0.48), dapple=(0.76, 0.78, 0.82), glow_rune=(0.55, 0.86, 1.0),
                                       cloth=(0.5, 0.15, 0.13), trim=(0.85, 0.66, 0.3), saddle=(0.4, 0.26, 0.17),
                                       saddle_dk=(0.26, 0.16, 0.1)))

    def paint(p, n, sw):
        if sw == "body" and p[2] > 2.4:
            q = noise.noise(Vector((p[0] * 1.7, p[1] * 1.7, p[2] * 1.7)))
            if q > 0.32:
                return "dapple"
        return sw
    b.paint = paint
    b.body_tris = 1700
    h = horse(b, legs=8, neck_up=0.05, bulk=0.98)
    b.build_body()
    P, R = h["P"], h["R"]
    horse_face(b, h)
    mane(b, h, lambda i, j: "mane" if (i + j) % 3 else "mane_lt", length=0.7)
    # rune beads braided into the mane
    for i, (hit, nrm, f) in enumerate(crest_points(b, h, n=5, f0=1.6, f1=2.4)):
        b.sphere(hit + nrm * R(0.05) + Vector(((-1) ** i * R(0.22), 0, R(-0.1))), R(0.07), "glow_rune", {"root": hit,
                 "field": ["Neck1", "Neck2"]}, seg=6, rings=4)
    tail(b, h, lambda i: "mane" if i % 3 else "mane_lt", length=1.9)
    saddle(b, h, cloth="cloth", trim="trim")
    bridle(b, h, seat_f=b.meta["SeatF"])
    b.socket("Mane", P(0, 2.0, 4.6), "Neck2")
    b.make_objects()
    quad_clips(b, h, "gallop")
    b.meta.update(RunSpeed=26.0, Gait="Gallop", Steps=4)
    return b


def r_elk(mid):
    b = Mount(mid, "FrostElk", pal(body=(0.86, 0.89, 0.92), belly=(0.95, 0.96, 0.98), muzzle=(0.42, 0.34, 0.3),
                                   sock=(0.7, 0.66, 0.62), hoof=(0.25, 0.2, 0.18), mane=(0.52, 0.4, 0.3),
                                   ruff=(0.55, 0.42, 0.31), ruff_lt=(0.66, 0.53, 0.4), glow_ice=(0.72, 0.92, 1.0),
                                   ice=(0.6, 0.82, 0.97), cloth=(0.22, 0.42, 0.65), trim=(0.85, 0.92, 0.98),
                                   saddle=(0.42, 0.3, 0.22), saddle_dk=(0.28, 0.2, 0.15), gold=(0.8, 0.88, 0.95)))
    h = horse(b, neck_up=0.1, bulk=1.05)
    P, R = h["P"], h["R"]
    nu = h["nu"]
    # deer head: a shorter face, a broad forehead; a short white scut instead of a horse tail; a shaggy ruff
    b.ell(P(0, 1.85, 3.85 + nu * 0.5), (R(0.56), R(0.6), R(0.7)), "ruff", "Neck1", d=(0, 0.6, 0.8))
    b.ell(P(0, 2.05, 3.62), (R(0.34), R(0.35), R(0.4)), "ruff", "Neck1")
    b.ball(P(0, -1.95, 3.5), R(0.22), "belly", "Tail1")
    b.build_body()
    horse_face(b, h, ear_sw="body")
    # the ruff: shaggy locks hanging under the neck / chest
    for i in range(10):
        f = lerp(1.55, 2.35, i / 9)
        for s in (-1, 1):
            hit, n = b.cast_out(Vector(P(0, f, 3.9 + nu * 0.5 - (f - 1.55) * 0.2)), Vector((s * 0.6, 0.25, -0.8)))
            if hit is None:
                continue
            L = R(0.55 + 0.25 * ((i * 7) % 3) / 2)
            pts = [hit - n * R(0.06), hit + n * L * 0.3 + Vector((0, 0, -L * 0.25)), hit + Vector((s * L * 0.15, -L * 0.05, -L * 0.9))]
            b.tube(pts, [R(0.11), R(0.08), 0], "ruff" if (i + (s > 0)) % 2 else "ruff_lt",
                   {"root": hit, "field": ["Neck1", "Chest", "Neck2"]}, sides=5, flat=0.6, up=n)
    # antlers of rime: beam + tines (tubes), glowing tips
    for s in (-1, 1):
        base = Vector(P(s * 0.2, 2.55, 5.12 + nu))
        b1 = base + Vector((s * R(0.35), R(-0.15), R(0.55)))
        b2 = b1 + Vector((s * R(0.45), R(-0.25), R(0.55)))
        b3 = b2 + Vector((s * R(0.25), R(0.15), R(0.6)))
        b4 = b3 + Vector((s * R(0.05), R(0.3), R(0.35)))
        b.tube([base, b1, b2, b3, b4], [R(0.1), R(0.09), R(0.075), R(0.055), 0], lambda i: "ice" if i < 2 else "glow_ice",
               {"bone": "Head"}, sides=6)
        for root, d, L in ((lerp(base, b1, 0.5), (s * 0.1, 0.9, 0.5), 0.55), (b1, (s * 0.2, 0.6, 0.8), 0.6),
                           (lerp(b1, b2, 0.6), (s * 0.4, 0.3, 0.9), 0.55), (b2, (s * 0.7, -0.4, 0.6), 0.5)):
            d = Vector(d).normalized()
            tip = root + d * R(L)
            b.tube([root, lerp(root, tip, 0.6) + Vector((0, 0, R(0.06))), tip], [R(0.065), R(0.045), 0],
                   lambda i: "ice" if i == 0 else "glow_ice", {"bone": "Head"}, sides=5)
        b.socket("Antler" + ("L" if s < 0 else "R"), b3, "Head")
    saddle(b, h, cloth="cloth", trim="trim")
    bridle(b, h, strap="saddle_dk", metal="gold", seat_f=b.meta["SeatF"])
    b.make_objects()
    quad_clips(b, h, "gallop")
    b.meta.update(RunSpeed=26.0, Gait="Gallop")
    return b


def r_chariot(mid):
    b = Mount(mid, "SunChariot", pal(body=(0.94, 0.93, 0.9), belly=(0.97, 0.96, 0.94), muzzle=(0.8, 0.74, 0.72),
                                     sock=(0.94, 0.93, 0.9), hoof=(0.9, 0.68, 0.25), mane=(0.98, 0.8, 0.36),
                                     mane_dk=(0.9, 0.6, 0.2), car=(0.93, 0.74, 0.3), car_dk=(0.7, 0.48, 0.16),
                                     ivory=(0.95, 0.92, 0.84), glow_sun=(1.0, 0.86, 0.45), glow_plume=(1.0, 0.78, 0.4),
                                     wheel=(0.72, 0.5, 0.18), cloth=(0.8, 0.25, 0.15), trim=(0.95, 0.78, 0.35)))
    b.body_tris = 1500
    hk = 0.92
    h = horse(b, o=(0, 4.55, 0), k=hk, prefix="H", neck_up=0.12)
    P, R = h["P"], h["R"]
    b.bone("Car", (0, -0.3, 1.2), (0, 0.7, 1.2), None)
    b.bone("WheelL", (-1.45, 0.0, 1.25), (-1.85, 0.0, 1.25), "Car")
    b.bone("WheelR", (1.45, 0.0, 1.25), (1.85, 0.0, 1.25), "Car")
    # the car body is part of the implicit surface too: a rounded floor tub (keeps the whole thing one creature-like
    # silhouette); its walls are lofted
    b.ell((0, 0.1, 1.2), (1.15, 1.0, 0.28), "car", "Car", s=5.0)
    b.build_body()
    horse_face(b, h)
    mane(b, h, lambda i, j: "mane" if (i + j) % 3 else "mane_dk", length=0.8)
    tail(b, h, lambda i: "mane" if i % 3 else "mane_dk", length=1.9)
    # the car's breastwork: a curved wall, high in front, sweeping down the sides (a thin shell: kept out of the
    # blend pass, which can't hold its 0.1-stud wall)
    b.fuse_override = False
    rings = []
    for i in range(9):
        a = math.radians(lerp(-120, 120, i / 8))
        x, f = math.sin(a) * 1.18, math.cos(a) * 1.0 + 0.1
        hgt = 1.15 * (0.55 + 0.45 * math.cos(a) ** 2)
        rings.append([(x, f, 1.35), (x, f, 1.35 + hgt), (x * 0.9, f * 0.9 - 0.02, 1.35 + hgt), (x * 0.9, f * 0.9, 1.35)])
    b.loft(rings, lambda i, k: "car_dk" if k == 1 else "car", {"bone": "Car"}, closed=True)
    # rim rail
    rail = []
    for i in range(13):
        a = math.radians(lerp(-125, 125, i / 12))
        x, f = math.sin(a) * 1.15, math.cos(a) * 0.97 + 0.1
        rail.append((x, f, 1.38 + 1.15 * (0.55 + 0.45 * math.cos(a) ** 2)))
    b.tube(rail, [0.07] * len(rail), "ivory", {"bone": "Car"}, sides=6)
    b.fuse_override = None
    # the sun on the front
    disc(b, (0, 1.15, 2.15), (0, 1, 0.15), 0.42, "car_dk", {"bone": "Car"}, sides=16, thick=0.08, rays=10, ray_len=0.32,
         sw_ray="glow_sun", up=(0, 0, 1))
    disc(b, (0, 1.2, 2.16), (0, 1, 0.15), 0.27, "glow_sun", {"bone": "Car"}, sides=12, thick=0.06)
    b.socket("Sun", (0, 1.25, 2.15), "Car")
    # wheels: rim, six spokes, hub
    for s in (-1, 1):
        wb = "WheelL" if s < 0 else "WheelR"
        c = Vector((s * 1.45, 0.0, 1.25))
        rim = [c + Vector((0, 1.2 * math.cos(a), 1.2 * math.sin(a))) for a in [2 * math.pi * k / 16 for k in range(17)]]
        b.tube(rim, [0.1] * 17, "wheel", {"bone": wb}, sides=5, cap0=False, cap1=False, up=(1, 0, 0))
        for k in range(6):
            a = 2 * math.pi * k / 6
            b.tube([c, c + Vector((0, 1.15 * math.cos(a), 1.15 * math.sin(a)))], [0.06, 0.045], "car", {"bone": wb}, sides=4)
        b.tube([c - Vector((s * 0.15, 0, 0)), c + Vector((s * 0.18, 0, 0))], [0.2, 0.15], "car_dk", {"bone": wb}, sides=8)
    # pole, yoke and traces to the horse
    b.tube([(0, 1.05, 1.25), (0, 2.6, 1.6), (0, 3.9, 2.55)], [0.09, 0.08, 0.07], "car_dk", {"field": ["Car", "HChest"]}, sides=6)
    yoke = [(-0.75, 4.15, 3.75), (-0.35, 4.3, 3.95), (0.35, 4.3, 3.95), (0.75, 4.15, 3.75)]
    b.tube(yoke, [0.08] * 4, "car", {"bone": "HChest"}, sides=5)
    for s in (-1, 1):
        b.tube([(s * 0.7, 4.15, 3.7), (s * 0.95, 2.5, 2.35), (s * 1.0, 1.0, 1.6)], [0.035] * 3, "cloth",
               {"field": ["HChest", "Car"]}, sides=4)
    # plume on the horse's head
    hd = Vector(P(0, 2.62, 5.15 + h["nu"]))
    b.tube([hd, hd + Vector((0, R(-0.15), R(0.5))), hd + Vector((0, R(-0.4), R(0.85))), hd + Vector((0, R(-0.75), R(0.95)))],
           [R(0.14), R(0.16), R(0.1), 0], lambda i: "glow_plume" if i else "cloth", {"bone": "HHead"}, sides=6, flat=0.6,
           up=(1, 0, 0))
    bridle(b, h, strap="cloth", metal="car", reins=False)
    # reins to the car rail
    for s in (-1, 1):
        a = Vector(P(s * 0.22, 3.3, 4.35 + h["nu"]))
        e = Vector((s * 0.5, 1.0, 2.5))
        m = lerp(a, e, 0.5) + Vector((0, 0, -0.5))
        b.tube([a, lerp(a, m, 0.5) + Vector((0, 0, -0.15)), m, lerp(m, e, 0.5) + Vector((0, 0, -0.12)), e], [0.03] * 5,
               "cloth", {"seg": ["HHead", "HNeck1", "HChest", "Car"]}, sides=4)
    b.meta["SeatY"] = 1.48 + 0.0
    b.meta["SeatF"] = 0.0
    b.make_objects()

    def car(out, t, running):
        if running:
            out["Car"] = (ry(0.02 * S(t, 2)), Vector((0, 0, 0.05 * abs(S(t, 2)))))
            out["WheelL"] = (rx(-2 * math.pi * t * 2.0), None)
            out["WheelR"] = (rx(-2 * math.pi * t * 2.0), None)
    quad_clips(b, h, "gallop", extra=car)
    b.meta.update(RunSpeed=26.0, Gait="Gallop", SeatY=1.65)
    return b


# ====================================================================== beasts
def legs4(b, fronts, hinds, x, z_hip, dims, sw_up="body", sw_low="sock", sw_foot="hoof", parent_f="Chest",
          parent_h="Hips", paw=False):
    """generic legs: dims = dict(up, low, knee radii, foot=(rx, rf, rz), knee_z, ankle_z, hock_z, hock_back)."""
    d = dims
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        xx = s * x
        for fz, tag in fronts:
            n = f"{tag}{side}"
            kz = d["knee_z"]
            b.bone(n + "_Up", (xx, fz + 0.05, z_hip), (xx, fz, kz), parent_f)
            b.bone(n + "_Low", (xx, fz, kz), (xx, fz + 0.03, d["ankle_z"]), n + "_Up")
            b.bone(n + "_Foot", (xx, fz + 0.03, d["ankle_z"]), (xx, fz + 0.25, 0.04), n + "_Low")
            b.ell((xx * 0.95, fz + 0.05, z_hip - 0.05), (d["up"] * 1.35, d["up"] * 1.8, d["up"] * 2.6), sw_up, n + "_Up",
                  d=(0, 0.25, 1))
            b.seg((xx, fz + 0.04, z_hip - 0.3), (xx, fz, kz + 0.1), d["up"], sw_up, n + "_Up")
            b.ball((xx, fz + 0.01, kz), d["knee"], sw_low, n + "_Low")
            b.seg((xx, fz, kz), (xx, fz + 0.03, d["ankle_z"]), d["low"], sw_low, n + "_Low")
            fr = d["foot"]
            b.ell((xx, fz + 0.05 + fr[1] * 0.4, fr[2] * 0.9), fr, sw_foot, n + "_Foot", s=4.0)
            if paw:
                for t in (-1, 0, 1):
                    b.ball((xx + t * fr[0] * 0.55, fz + 0.05 + fr[1] * 1.1, fr[2] * 0.6), fr[0] * 0.32, sw_foot, n + "_Foot", s=4.0)
        for hz_, tag in hinds:
            n = f"{tag}{side}"
            hk = d["hock_z"]
            hb = d.get("hock_back", 0.35)
            b.bone(n + "_Up", (xx, hz_ - 0.05, z_hip + 0.1), (xx, hz_ - hb, hk), parent_h)
            b.bone(n + "_Low", (xx, hz_ - hb, hk), (xx, hz_ - hb + 0.08, d["ankle_z"]), n + "_Up")
            b.bone(n + "_Foot", (xx, hz_ - hb + 0.08, d["ankle_z"]), (xx, hz_ - hb + 0.3, 0.04), n + "_Low")
            b.ell((xx * 0.92, hz_ - 0.05, z_hip - 0.1), (d["up"] * 1.6, d["up"] * 2.4, d["up"] * 2.9), sw_up, n + "_Up",
                  d=(0, -0.2, 1))
            b.seg((xx, hz_ - 0.12, z_hip - 0.5), (xx, hz_ - hb, hk + 0.1), d["up"] * 0.95, sw_up, n + "_Up")
            b.ball((xx, hz_ - hb - 0.02, hk), d["knee"], sw_low, n + "_Low")
            b.seg((xx, hz_ - hb, hk), (xx, hz_ - hb + 0.08, d["ankle_z"]), d["low"], sw_low, n + "_Low")
            fr = d["foot"]
            b.ell((xx, hz_ - hb + 0.1 + fr[1] * 0.4, fr[2] * 0.9), fr, sw_foot, n + "_Foot", s=4.0)
            if paw:
                for t in (-1, 0, 1):
                    b.ball((xx + t * fr[0] * 0.55, hz_ - hb + 0.1 + fr[1] * 1.1, fr[2] * 0.6), fr[0] * 0.32, sw_foot,
                           n + "_Foot", s=4.0)


def _saddle_on(b, a, bb, cloth_t, seat_t, seat_f, cloth_ang=68, fields=("Body", "Chest", "Hips"), cloth="cloth",
              trim="trim", seat="saddle", seat_dk="saddle_dk", cant=0.27, pomm=0.18):
    """a saddle cloth (cloth_t = (t0, t1) on the axis a -> b) and a saddle (seat_t) for any barrel; sets SeatY."""
    b.wrap(Vector(a), Vector(bb), cloth_t[0], cloth_t[1], -cloth_ang, cloth_ang, 6, 12, lambda u, v: 0.05,
           lambda u, v, side: trim if (side != 'bottom' and (u < 0.12 or u > 0.88 or v < 0.08 or v > 0.92)) else cloth,
           {"field": list(fields)}, lift=0.01)

    def prof(u, v):
        side = abs(v - 0.5) * 2
        env = (1 - side ** 3) * (0.25 + 0.75 * smooth01(0.0, 0.12, u) * smooth01(1.0, 0.88, u))
        return 0.012 + (0.06 + (0.1 + smooth01(0.3, 0.0, u) * cant + smooth01(0.75, 1.0, u) * pomm) * (1 - side ** 2.2)) * env
    b.wrap(Vector(a), Vector(bb), seat_t[0], seat_t[1], -45, 45, 6, 8, prof,
           lambda u, v, side: seat if side == 'top' else seat_dk, {"field": [fields[0]]}, lift=0.05)
    b.meta["SeatY"] = b_top_of_pieces(b, 0, seat_f)
    b.meta["SeatF"] = seat_f


def r_camel(mid):
    b = Mount(mid, "DesertCamel", pal(body=(0.84, 0.66, 0.43), belly=(0.9, 0.77, 0.58), muzzle=(0.76, 0.6, 0.42),
                                      sock=(0.8, 0.63, 0.41), pad=(0.42, 0.32, 0.25), shag=(0.62, 0.44, 0.27),
                                      shag_dk=(0.5, 0.34, 0.2), cloth=(0.18, 0.56, 0.52), trim=(0.72, 0.26, 0.18),
                                      tassel=(0.93, 0.72, 0.28), bag=(0.62, 0.38, 0.22), bag_dk=(0.44, 0.26, 0.15),
                                      saddle=(0.66, 0.24, 0.16), saddle_dk=(0.44, 0.15, 0.1), mane=(0.62, 0.44, 0.27)))
    b.bone("Body", (0, -0.2, 3.35), (0, 0.4, 3.35))
    b.bone("Chest", (0, 0.4, 3.35), (0, 1.4, 3.35), "Body")
    b.bone("Hips", (0, -0.2, 3.35), (0, -1.4, 3.35), "Body")
    b.bone("Neck1", (0, 1.5, 3.4), (0, 2.35, 3.3), "Chest")
    b.bone("Neck2", (0, 2.35, 3.3), (0, 2.7, 4.45), "Neck1")
    b.bone("Head", (0, 2.7, 4.55), (0, 3.45, 4.45), "Neck2")
    b.bone("Tail1", (0, -1.55, 3.55), (0, -1.75, 3.0), "Hips")
    b.bone("Tail2", (0, -1.75, 3.0), (0, -1.8, 2.5), "Tail1")
    b.ell((0, 0, 3.35), (0.92, 1.25, 0.82), "body", "Body")
    b.ell((0, 0.1, 2.95), (0.72, 0.95, 0.5), "belly", "Body")
    b.ell((0, 1.1, 3.3), (0.78, 0.6, 0.78), "body", "Chest")
    b.ell((0, 1.45, 2.95), (0.45, 0.3, 0.45), "belly", "Chest")
    b.ell((0, -1.1, 3.35), (0.8, 0.6, 0.76), "body", "Hips")
    b.ell((0, 0.8, 4.2), (0.62, 0.55, 0.62), "body", "Chest", s=3.5)
    b.ell((0, -0.85, 4.18), (0.6, 0.55, 0.6), "body", "Hips", s=3.5)
    b.taper([(0, 1.45, 3.5), (0, 1.95, 3.32), (0, 2.38, 3.4), (0, 2.62, 3.95), (0, 2.7, 4.5)], [0.46, 0.36, 0.3, 0.26, 0.25],
            "body", ["Neck1", "Neck1", "Neck2", "Neck2"])
    b.ell((0, 2.8, 4.65), (0.3, 0.36, 0.28), "body", "Head")
    b.seg((0, 2.9, 4.62), (0, 3.32, 4.48), 0.21, "muzzle", "Head")
    b.ell((0, 3.38, 4.4), (0.22, 0.22, 0.2), "muzzle", "Head")
    b.ell((0, 3.32, 4.24), (0.18, 0.2, 0.1), "muzzle", "Head")
    b.ell((0, 2.85, 4.82), (0.27, 0.22, 0.08), "body", "Head")         # the heavy brow
    for s_ in (-1, 1):
        b.ball((s_ * 0.13, 3.55, 4.45), 0.045, "nose", "Head", s=4.0)
    legs4(b, [(1.12, "F")], [(-1.1, "H")], 0.5, 3.0,
          dict(up=0.21, low=0.12, knee=0.19, foot=(0.22, 0.3, 0.12), knee_z=1.75, ankle_z=0.4, hock_z=1.55, hock_back=0.3),
          sw_up="body", sw_low="sock", sw_foot="pad")
    b.seg((0, -1.55, 3.55), (0, -1.78, 2.7), 0.09, "body", "Tail1")
    b.body_tris = 1500
    b.build_body()
    eyes_on(b, (0, 2.85, 4.62), [(-1, 0.4, 0.15), (1, 0.4, 0.15)], 0.075, "Head")
    for s_ in (-1, 1):
        base = Vector((s_ * 0.2, 2.7, 4.85))
        b.tube([base, base + Vector((s_ * 0.12, -0.05, 0.12)), base + Vector((s_ * 0.18, -0.08, 0.2))], [0.08, 0.07, 0],
               "body", {"bone": "Head"}, sides=5, flat=0.6, up=(0, 1, 0))
    # Bactrian shag: tufts on the hump tops, a beard down the throat, the tail tuft
    for hf, bone in ((0.8, "Chest"), (-0.85, "Hips")):
        top = b.top(0, hf)
        if top is None:
            continue
        for k in range(7):
            a = 2 * math.pi * k / 7
            r0 = Vector(top) + Vector((math.cos(a) * 0.18, math.sin(a) * 0.18, -0.08))
            b.tube([r0, r0 + Vector((math.cos(a) * 0.15, math.sin(a) * 0.15, 0.2)),
                    r0 + Vector((math.cos(a) * 0.3, math.sin(a) * 0.3, 0.12))],
                   [0.1, 0.07, 0], "shag" if k % 2 else "shag_dk", {"bone": bone}, sides=5, flat=0.7)
    for i in range(7):
        f = lerp(1.6, 2.5, i / 6)
        hit, n = b.cast_out(Vector((0, f, 3.4)), Vector((0, 0.2, -1)))
        if hit is None:
            continue
        b.tube([hit - n * 0.05, hit + Vector((0, -0.04, -0.3)), hit + Vector((0, -0.08, -0.55))], [0.12, 0.08, 0],
               "shag" if i % 2 else "shag_dk", {"root": hit, "field": ["Neck1", "Neck2", "Chest"]}, sides=5, flat=0.6,
               up=(0, 1, 0))
    for k in range(5):
        r0 = Vector(((k - 2) * 0.04, -1.8, 2.75))
        b.tube([r0, r0 + Vector(((k - 2) * 0.05, -0.05, -0.3)), r0 + Vector(((k - 2) * 0.06, -0.02, -0.55))], [0.06, 0.05, 0],
               "shag_dk", {"bone": "Tail2"}, sides=4)
    # tack: a striped blanket between the humps, a saddle, tassels, saddlebags, a halter
    a, bb = Vector((0, -1.0, 3.35)), Vector((0, 1.0, 3.35))

    def cl(u, v, side):
        if side == 'bottom':
            return "cloth"
        if v < 0.1 or v > 0.9:
            return "trim"
        return "tassel" if abs(v - 0.5) < 0.05 else "cloth"
    b.wrap(a, bb, 0.28, 0.72, -78, 78, 6, 14, lambda u, v: 0.05, cl, {"field": ["Body", "Chest", "Hips"]}, lift=0.01)

    def prof(u, v):
        side = abs(v - 0.5) * 2
        return 0.06 + (0.1 + smooth01(0.3, 0.0, u) * 0.25 + smooth01(0.7, 1.0, u) * 0.25) * (1 - side ** 2)
    b.wrap(a, bb, 0.37, 0.63, -45, 45, 6, 8, prof, lambda u, v, side: "saddle" if side == 'top' else "saddle_dk",
           {"field": ["Body"]}, lift=0.05)
    b.meta["SeatY"] = b_top_of_pieces(b, 0, -0.02)
    for s_ in (-1, 1):
        for k in range(6):
            f = lerp(-0.4, 0.4, k / 5)
            hit, n = b.cast_out(Vector((0, f, 3.35)), Vector((s_ * math.sin(math.radians(78)), 0, math.cos(math.radians(78)))))
            if hit is None:
                continue
            b.tube([hit + n * 0.04, hit + n * 0.06 + Vector((0, 0, -0.18)), hit + n * 0.08 + Vector((0, 0, -0.34))],
                   [0.035, 0.07, 0], "tassel" if k % 2 else "trim", {"bone": "Body"}, sides=5)
        hit, n = b.cast_out(Vector((0, -0.85, 3.1)), Vector((s_, 0, -0.1)))
        if hit is not None:
            b.sphere(hit + n * 0.24, (0.22, 0.42, 0.34), "bag", {"bone": "Hips"}, seg=8, rings=6)
            b.sphere(hit + n * 0.32 + Vector((0, 0, 0.22)), (0.16, 0.4, 0.1), "bag_dk", {"bone": "Hips"}, seg=8, rings=4)
    b.wrap(Vector((0, 2.75, 4.7)), Vector((0, 3.45, 4.42)), 0.55, 0.6, -180, 180, 1, 16, lambda u, v: 0.035, "trim",
           {"bone": "Head"}, lift=0.008)
    b.wrap(Vector((0, 2.75, 4.7)), Vector((0, 3.45, 4.42)), 0.05, 0.1, -160, 160, 1, 14, lambda u, v: 0.035, "trim",
           {"bone": "Head"}, lift=0.008)
    b.make_objects()
    quad_clips(b, None, "pace", run_frames=20)
    b.meta.update(RunSpeed=24.0, Gait="Pace")
    return b


def r_scarab(mid):
    b = Mount(mid, "ScarabStrider", pal(shell=(0.17, 0.33, 0.62), shell_hi=(0.3, 0.5, 0.82), under=(0.12, 0.14, 0.24),
                                        gold=(0.94, 0.74, 0.32), gold_dk=(0.7, 0.5, 0.2), glow_eye=(0.5, 0.88, 1.0),
                                        glow_sun=(1.0, 0.85, 0.45), cloth=(0.75, 0.2, 0.16), trim=(0.94, 0.74, 0.32),
                                        saddle=(0.45, 0.28, 0.16), saddle_dk=(0.3, 0.18, 0.1)))

    def paint(p, n, sw):
        if sw == "shell":
            if n[2] < 0.05:
                return "gold"                     # the gilded rim of the wing cases
            if abs(p[0]) < 0.09 and n[2] > 0.6:
                return "gold"                     # the seam
        return sw
    b.paint = paint
    b.bone("Body", (0, -0.6, 1.95), (0, 0.4, 1.95))
    b.bone("Thorax", (0, 0.5, 1.95), (0, 1.4, 1.95), "Body")
    b.bone("Head", (0, 1.5, 1.85), (0, 2.3, 1.85), "Thorax")
    b.bone("Sun", (0, 1.65, 3.05), (0, 1.95, 3.05), "Thorax")
    b.ell((0, -0.25, 1.75), (1.05, 1.5, 0.55), "under", "Body")
    for s_ in (-1, 1):
        b.ell((s_ * 0.52, -0.25, 2.12), (0.6, 1.55, 0.68), "shell", "Body", s=4.0)
    b.ell((0, 1.05, 2.0), (0.92, 0.55, 0.52), "shell", "Thorax", s=3.5)
    b.ell((0, 1.0, 1.7), (0.7, 0.5, 0.4), "under", "Thorax")
    b.ell((0, 1.72, 1.75), (0.52, 0.42, 0.32), "under", "Head")
    b.ell((0, 2.02, 1.78), (0.62, 0.32, 0.12), "gold", "Head", s=5.0)
    for t in (-2, -1, 0, 1, 2):
        b.ball((t * 0.2, 2.3, 1.8), 0.08, "gold", "Head", s=5.0)
    legs = [(1.25, 1), (0.55, 2), (-0.35, 3)]
    for s_ in (-1, 1):
        side = "L" if s_ < 0 else "R"
        for f, i in legs:
            n = f"Leg{side}{i}"
            hip = Vector((s_ * 0.75, f, 1.7))
            knee = Vector((s_ * 1.55, f + (0.25 if i == 1 else (-0.25 if i == 3 else 0)), 2.25))
            foot = Vector((s_ * 2.05, f + (0.45 if i == 1 else (-0.5 if i == 3 else 0)), 0.05))
            b.bone(n + "_Up", hip, knee, "Thorax" if i == 1 else "Body")
            b.bone(n + "_Low", knee, foot, n + "_Up")
            b.taper([hip, lerp(hip, knee, 0.5), knee], [0.16, 0.18, 0.13], "under", n + "_Up", s=4.0)
            b.ball(knee, 0.14, "under", n + "_Low", s=4.0)
            b.taper([knee, lerp(knee, foot, 0.6), foot + Vector((0, 0, 0.12))], [0.12, 0.1, 0.07], "under", n + "_Low", s=4.0)
            b.ball(foot + Vector((0, 0, 0.09)), 0.11, "gold", n + "_Low", s=5.0)
    b.body_tris = 1500
    b.build_body()
    eyes_on(b, (0, 1.75, 1.8), [(-1, 0.6, 0.2), (1, 0.6, 0.2)], 0.11, "Head", sw="glow_eye", hi=False)
    for s_ in (-1, 1):
        side = "L" if s_ < 0 else "R"
        base = Vector((s_ * 0.3, 2.05, 1.95))
        pts = [base, base + Vector((s_ * 0.15, 0.25, 0.35)), base + Vector((s_ * 0.3, 0.4, 0.62))]
        b.tube(pts, [0.04, 0.035, 0.03], "under", {"bone": "Head"}, sides=4)
        for k in range(3):
            b.sphere(pts[-1] + Vector((s_ * 0.05 * k, 0.04 * k, 0.05 * k)), (0.1, 0.06, 0.04), "gold", {"bone": "Head"},
                     seg=6, rings=4)
        for f, i in legs:
            n = f"Leg{side}{i}"
            k_, f_ = Vector(b.bones[n + "_Low"][0]), Vector(b.bones[n + "_Low"][1])
            for q in (0.35, 0.6):
                r0 = lerp(k_, f_, q)
                b.tube([r0, r0 + Vector((s_ * 0.18, 0, 0.06))], [0.04, 0], "gold_dk", {"bone": n + "_Low"}, sides=4)
    # the sun disc, raised on two gold horns from the pronotum
    for s_ in (-1, 1):
        r0 = Vector((s_ * 0.35, 1.3, 2.4))
        b.tube([r0, r0 + Vector((s_ * 0.05, 0.2, 0.35)), Vector((s_ * 0.22, 1.75, 2.85))], [0.07, 0.06, 0.05], "gold",
               {"bone": "Thorax"}, sides=5)
    disc(b, (0, 1.8, 3.05), (0, 1, 0), 0.4, "gold", {"bone": "Sun"}, sides=16, thick=0.08, rays=8, ray_len=0.28,
         sw_ray="gold_dk")
    disc(b, (0, 1.85, 3.05), (0, 1, 0), 0.25, "glow_sun", {"bone": "Sun"}, sides=12, thick=0.06)
    b.socket("Sun", (0, 1.9, 3.05), "Sun")
    saddle_on(b, (0, -1.2, 1.95), (0, 0.8, 1.95), (0.3, 0.75), (0.38, 0.66), 0.0, cloth_ang=60, fields=("Body", "Thorax"))
    b.make_objects()

    def tri(side, i):
        group = ((i % 2 == 1) == (side == "L"))
        return 0.0 if group else 0.5

    def run(t):
        out = {"Body": (rx(0.02 * S(t, 2)), Vector((0, 0, 0.06 * abs(S(t, 2))))),
               "Head": (rz(0.05 * S(t, 1)), None), "Sun": (ry(2 * math.pi * t), None)}
        for side in "LR":
            sgn = -1 if side == "L" else 1
            for i in (1, 2, 3):
                ph = tri(side, i)
                a = 2 * math.pi * (t * 2 + ph)
                swing = 0.42 * math.sin(a)
                lift = max(0.0, math.cos(a)) * 0.5
                out[f"Leg{side}{i}_Up"] = (rz(-sgn * swing) @ ry(-sgn * lift), None)
                out[f"Leg{side}{i}_Low"] = (ry(sgn * lift * 0.6), None)
        return out

    def idle(t):
        out = {"Body": (None, Vector((0, 0, 0.03 * S(t, 2)))), "Head": (rz(0.12 * S(t, 1)) @ rx(0.04 * S(t, 2)), None),
               "Sun": (ry(2 * math.pi * t), None)}
        tap = smooth01(0.4, 0.45, t) * (1 - smooth01(0.5, 0.55, t))
        out["LegL1_Up"] = (ry(0.35 * tap), None)
        return out
    b.clip("Idle", 120, idle)
    b.clip("Run", 20, run)
    b.meta.update(RunSpeed=24.0, Gait="Tripod", Steps=4)
    return b


def r_fox(mid):
    b = Mount(mid, "KitsuneFox", pal(body=(0.94, 0.92, 0.89), belly=(0.98, 0.97, 0.96), fur_dk=(0.82, 0.8, 0.78),
                                     mark=(0.82, 0.18, 0.15), ear_in=(0.95, 0.62, 0.55), sock=(0.94, 0.92, 0.89),
                                     paw=(0.3, 0.24, 0.26), tip=(0.95, 0.5, 0.2), glow_fox=(0.55, 0.85, 1.0),
                                     rope=(0.86, 0.78, 0.55), paper=(0.98, 0.98, 0.96), cloth=(0.72, 0.13, 0.12),
                                     trim=(0.94, 0.76, 0.3), saddle=(0.18, 0.12, 0.12), saddle_dk=(0.1, 0.07, 0.07),
                                     nose=(0.12, 0.09, 0.1)))

    def paint(p, n, sw):
        if sw == "body" and p[1] > 2.05 and p[2] > 3.35 and abs(p[0]) > 0.16 and n[1] > 0.1:
            if abs(p[2] - (3.58 - (p[1] - 2.2) * 0.25)) < 0.05:
                return "mark"                       # the red kumadori lines from the eyes back along the cheeks
        return sw
    b.paint = paint
    b.bone("Body", (0, -0.2, 2.65), (0, 0.4, 2.65))
    b.bone("Chest", (0, 0.4, 2.7), (0, 1.3, 2.8), "Body")
    b.bone("Hips", (0, -0.2, 2.65), (0, -1.35, 2.7), "Body")
    b.bone("Neck1", (0, 1.3, 3.0), (0, 1.75, 3.35), "Chest")
    b.bone("Neck2", (0, 1.75, 3.35), (0, 1.95, 3.5), "Neck1")
    b.bone("Head", (0, 1.95, 3.55), (0, 2.85, 3.35), "Neck2")
    b.ell((0, 0, 2.68), (0.78, 1.2, 0.74), "body", "Body")
    b.ell((0, 0.2, 2.35), (0.6, 0.95, 0.42), "belly", "Body")
    b.ell((0, 1.0, 2.72), (0.8, 0.7, 0.86), "body", "Chest")
    b.ell((0, 1.38, 2.55), (0.55, 0.42, 0.62), "belly", "Chest")
    b.ell((0, -1.05, 2.75), (0.8, 0.75, 0.76), "body", "Hips")
    b.ell((0, 1.55, 3.18), (0.52, 0.5, 0.58), "body", "Neck1", d=(0, 0.6, 0.8))
    b.ell((0, 1.6, 2.95), (0.5, 0.4, 0.5), "belly", "Neck1")
    b.ell((0, 2.05, 3.55), (0.44, 0.42, 0.4), "body", "Head")
    for s_ in (-1, 1):
        b.ell((s_ * 0.3, 1.95, 3.38), (0.26, 0.3, 0.26), "belly", "Head")     # cheek ruffs
    b.seg((0, 2.25, 3.47), (0, 2.78, 3.32), 0.15, "body", "Head")
    b.ell((0, 2.6, 3.26), (0.14, 0.24, 0.09), "belly", "Head")
    b.ball((0, 2.92, 3.34), 0.07, "nose", "Head", s=4.0)
    legs4(b, [(1.05, "F")], [(-1.05, "H")], 0.42, 2.45,
          dict(up=0.19, low=0.1, knee=0.12, foot=(0.16, 0.22, 0.1), knee_z=1.3, ankle_z=0.35, hock_z=1.15, hock_back=0.4),
          sw_up="body", sw_low="sock", sw_foot="paw", paw=True)
    # three fluffy tails, each a chain of swelling capsules with an orange tip
    for i, yaw in enumerate((-0.45, 0.0, 0.45)):
        pts = []
        for k in range(6):
            q = k / 5
            pts.append(Vector((math.sin(yaw) * (0.3 + 2.0 * q), -1.6 - math.cos(yaw) * (0.4 + 1.8 * q),
                               2.85 + 1.4 * q - 0.75 * q * q + 0.15 * abs(yaw))))
        names = [f"Tail{i + 1}_{k}" for k in (1, 2, 3)]
        b.bone(names[0], pts[0], pts[2], "Hips")
        b.bone(names[1], pts[2], pts[4], names[0])
        b.bone(names[2], pts[4], pts[5] + (pts[5] - pts[4]) * 0.5, names[1])
        radii = [0.2, 0.32, 0.42, 0.45, 0.4, 0.3]
        for k in range(5):
            b.seg(pts[k], pts[k + 1], (radii[k] + radii[k + 1]) / 2, "tip" if k == 4 else ("fur_dk" if k == 3 else "body"),
                  names[min(k // 2, 2)])
        b.ball(pts[5] + (pts[5] - pts[4]) * 0.35, 0.24, "tip", names[2])
        b.socket(f"Tail{i + 1}Tip", pts[5] + (pts[5] - pts[4]) * 0.6, names[2])
    b.body_tris = 1700
    b.build_body()
    eyes_on(b, (0, 2.15, 3.58), [(-1, 0.75, 0.25), (1, 0.75, 0.25)], (0.06, 0.1, 0.05), "Head")
    # tall ears: white outside, pink inside, red-tipped
    for s_ in (-1, 1):
        base = Vector((s_ * 0.24, 1.95, 3.85))
        pts = [base, base + Vector((s_ * 0.1, 0.0, 0.3)), base + Vector((s_ * 0.16, -0.03, 0.55)),
               base + Vector((s_ * 0.18, -0.05, 0.72))]
        b.tube(pts, [0.17, 0.15, 0.08, 0], lambda k: "mark" if k == 2 else "body", {"bone": "Head"}, sides=6, flat=0.45,
               up=(0, 1, 0))
        b.tube([p_ + Vector((0, 0.05, 0)) for p_ in pts[:3]] + [pts[3] + Vector((0, 0.04, -0.08))], [0.11, 0.1, 0.05, 0],
               "ear_in", {"bone": "Head"}, sides=5, flat=0.3, up=(0, 1, 0))
    # the shimenawa: a rope collar with paper shide
    a, bb = Vector((0, 1.2, 2.95)), Vector((0, 1.85, 3.4))
    b.wrap(a, bb, 0.4, 0.55, -180, 180, 2, 20, lambda u, v: 0.09, "rope", {"field": ["Neck1", "Chest"]}, lift=0.02)
    for s_ in (-1, 0, 1):
        hit, n = b.cast_out(Vector(lerp(a, bb, 0.47)), Vector((s_ * 0.6, 0.6, -0.5)))
        if hit is None:
            continue
        r0 = hit + n * 0.1
        zig = [r0, r0 + Vector((0.12, 0.02, -0.12)), r0 + Vector((-0.04, 0.03, -0.24)), r0 + Vector((0.1, 0.04, -0.38))]
        b.tube(zig, [0.07, 0.07, 0.07, 0.06], "paper", {"field": ["Neck1", "Chest"]}, sides=4, flat=0.2, up=n)
    saddle_on(b, (0, -1.0, 2.68), (0, 1.0, 2.68), (0.25, 0.75), (0.35, 0.63), -0.03, cloth_ang=70)
    b.make_objects()

    def tails(out, t, running):
        for i in range(3):
            for k in range(3):
                ph = i * 0.21 + k * 0.12
                if running:
                    out[f"Tail{i + 1}_{k + 1}"] = (rx(-0.2 + 0.18 * S(t, 1, ph)) @ rz(0.1 * S(t, 1, ph + 0.3)), None)
                else:
                    out[f"Tail{i + 1}_{k + 1}"] = (rz(0.2 * S(t, 2, ph)) @ rx(0.06 * S(t, 1, ph)), None)
    quad_clips(b, None, "bound", run_frames=16, tail_bones=[], extra=tails)
    b.meta.update(RunSpeed=26.0, Gait="Bound")
    return b


def r_bull(mid):
    b = Mount(mid, "BronzeBull", pal(body=(0.74, 0.48, 0.24), body_dk=(0.55, 0.33, 0.16), patina=(0.3, 0.6, 0.52),
                                     band=(0.46, 0.29, 0.16), muzzle=(0.6, 0.38, 0.19), sock=(0.66, 0.42, 0.21),
                                     hoof=(0.3, 0.2, 0.14), horn=(0.95, 0.8, 0.45), glow_fire=(1.0, 0.62, 0.22),
                                     glow_hi=(1.0, 0.86, 0.5), cloth=(0.48, 0.12, 0.12), trim=(0.94, 0.74, 0.3),
                                     saddle=(0.36, 0.2, 0.12), saddle_dk=(0.24, 0.13, 0.08), rivet=(0.95, 0.78, 0.4),
                                     eye_glow=(1.0, 0.7, 0.3), nose=(0.25, 0.15, 0.1)))

    def paint(p, n, sw):
        if sw == "body":
            q = noise.noise(Vector((p[0] * 1.3 + 3, p[1] * 1.3, p[2] * 1.3)))
            if q > 0.38:
                return "patina"
        return sw
    b.paint = paint
    b.bone("Body", (0, -0.2, 2.95), (0, 0.4, 2.95))
    b.bone("Chest", (0, 0.4, 3.0), (0, 1.4, 3.1), "Body")
    b.bone("Hips", (0, -0.2, 2.95), (0, -1.4, 3.0), "Body")
    b.bone("Neck1", (0, 1.4, 3.2), (0, 1.85, 3.15), "Chest")
    b.bone("Neck2", (0, 1.85, 3.15), (0, 2.1, 3.05), "Neck1")
    b.bone("Head", (0, 2.1, 3.0), (0, 2.85, 2.4), "Neck2")
    b.bone("Tail1", (0, -1.75, 3.45), (0, -1.95, 2.9), "Hips")
    b.bone("Tail2", (0, -1.95, 2.9), (0, -2.0, 2.2), "Tail1")
    # the barrel is narrow at the girth / saddle line (play-test: the seated rider's boots sank into wide flanks),
    # its bulk carried in the deep belly below the rider's feet, the shoulder hump and the rump
    b.ell((0, -0.05, 2.9), (0.76, 1.25, 0.95), "body", "Body")
    b.ell((0, 0.05, 2.3), (0.86, 1.05, 0.55), "body", "Body")
    b.ell((0, 1.1, 3.25), (0.88, 0.8, 1.08), "body", "Chest")
    b.ell((0, 0.85, 3.95), (0.66, 0.7, 0.45), "body", "Chest")
    b.ell((0, 1.55, 2.4), (0.32, 0.4, 0.5), "body_dk", "Chest")
    b.ell((0, -1.1, 3.0), (0.95, 0.78, 0.95), "body", "Hips")
    b.ell((0, 1.65, 3.15), (0.75, 0.55, 0.75), "body", "Neck1")
    b.ell((0, 2.25, 2.95), (0.5, 0.5, 0.55), "body", "Head", d=(0, 0.6, -0.8))
    b.ell((0, 2.65, 2.5), (0.44, 0.3, 0.34), "muzzle", "Head")
    b.ell((0, 2.15, 3.35), (0.55, 0.3, 0.2), "body_dk", "Head")       # the brow / poll
    for s_ in (-1, 1):
        b.ball((s_ * 0.16, 2.92, 2.5), 0.07, "nose", "Head", s=4.0)
    legs4(b, [(1.05, "F")], [(-1.15, "H")], 0.6, 2.55,
          dict(up=0.29, low=0.17, knee=0.2, foot=(0.22, 0.26, 0.13), knee_z=1.15, ankle_z=0.32, hock_z=1.25, hock_back=0.3),
          sw_up="body", sw_low="sock", sw_foot="hoof")
    b.seg((0, -1.75, 3.45), (0, -1.98, 2.4), 0.08, "band", "Tail1")
    b.body_tris = 1500
    b.build_body()
    eyes_on(b, (0, 2.3, 3.05), [(-1, 0.45, 0.2), (1, 0.45, 0.2)], 0.08, "Head", sw="eye_glow", hi=False)
    # horns sweeping out, up and forward
    for s_ in (-1, 1):
        base = Vector((s_ * 0.42, 2.1, 3.3))
        pts = [base, base + Vector((s_ * 0.45, 0.05, 0.05)), base + Vector((s_ * 0.8, 0.2, 0.3)),
               base + Vector((s_ * 0.88, 0.45, 0.65)), base + Vector((s_ * 0.78, 0.65, 0.9))]
        b.tube(pts, [0.17, 0.14, 0.11, 0.07, 0], "horn", {"bone": "Head"}, sides=7)
        b.tube([pts[0] + Vector((s_ * 0.06, 0, 0)), pts[1] + Vector((s_ * 0.02, 0, 0))], [0.2, 0.18], "band",
               {"bone": "Head"}, sides=7)
        ear = Vector((s_ * 0.5, 2.0, 3.05))
        b.tube([ear, ear + Vector((s_ * 0.3, -0.05, 0.02)), ear + Vector((s_ * 0.45, -0.08, -0.05))], [0.1, 0.09, 0], "body",
               {"bone": "Head"}, sides=5, flat=0.5, up=(0, 1, 0))
    c = Vector((0, 3.0, 2.38))
    ring_ = [c + Vector((0.16 * math.sin(a), 0.03 * math.cos(a), -0.16 * math.cos(a))) for a in
             [2 * math.pi * k / 10 for k in range(11)]]
    b.tube(ring_, [0.035] * 11, "rivet", {"bone": "Head"}, sides=4, cap0=False, cap1=False)
    # bronze bands around the barrel
    a, bb = Vector((0, -1.6, 2.95)), Vector((0, 1.6, 2.95))
    for t0 in (0.3, 0.72):
        b.wrap(a, bb, t0, t0 + 0.04, -180, 180, 1, 24, lambda u, v: 0.07, "band", {"field": ["Body", "Chest", "Hips"]},
               lift=0.01)
    # the furnace: a glowing grate in the chest with bars over it
    panel(b, (0, 1.2, 2.85), (0, 1, 0), (0, 0, 1), 0.85, 0.8, 3, 3, lambda u, v: 0.04,
          lambda u, v, side: "glow_hi" if (side == 'top' and 0.3 < u < 0.7 and 0.3 < v < 0.7) else
          ("glow_fire" if side == 'top' else "band"), {"bone": "Chest"}, lift=0.03)
    for k in range(4):
        x = lerp(-0.32, 0.32, k / 3)
        hit, n = b.cast_out(Vector((x, 1.2, 3.25)), Vector((0, 1, 0)))
        hit2, n2 = b.cast_out(Vector((x, 1.2, 2.45)), Vector((0, 1, 0)))
        if hit is None or hit2 is None:
            continue
        b.tube([hit + n * 0.1, lerp(hit, hit2, 0.5) + n * 0.14, hit2 + n2 * 0.1], [0.045] * 3, "band", {"bone": "Chest"},
               sides=4)
    b.socket("Furnace", (0, 1.95, 2.85), "Chest")
    b.socket("Nose", (0, 3.0, 2.5), "Head")
    b.socket("Tail", (0, -2.0, 2.3), "Tail2")
    # the saddle sits further back and the bull is slid forward under it (offset_f): the Ride pose's boots hang
    # 0.8-1.1 ahead of the seat and ~1 stud out, which put them inside the old chest / shoulder
    saddle_on(b, (0, -1.0, 2.95), (0, 1.0, 2.95), (0.12, 0.64), (0.22, 0.52), -0.3)
    b.offset_f = 0.3
    b.make_objects()
    quad_clips(b, None, "trot", run_frames=20, tail_bones=["Tail1", "Tail2"], amp=0.85)
    b.meta.update(RunSpeed=24.0, Gait="Trot")
    return b


def r_hound(mid):
    b = Mount(mid, "Hellhound", pal(body=(0.25, 0.2, 0.21), body_dk=(0.17, 0.13, 0.14), belly=(0.48, 0.15, 0.12),
                                    sock=(0.2, 0.16, 0.17), paw=(0.12, 0.1, 0.1), glow_coal=(1.0, 0.5, 0.18),
                                    glow_hi=(1.0, 0.8, 0.35), eye_glow=(1.0, 0.65, 0.25), claw=(0.85, 0.8, 0.72),
                                    cloth=(0.35, 0.1, 0.08), trim=(0.85, 0.55, 0.25), saddle=(0.16, 0.12, 0.12),
                                    saddle_dk=(0.1, 0.08, 0.08), metal=(0.38, 0.36, 0.38), nose=(0.08, 0.06, 0.06)))
    b.bone("Body", (0, -0.2, 2.7), (0, 0.4, 2.7))
    b.bone("Chest", (0, 0.4, 2.8), (0, 1.35, 2.95), "Body")
    b.bone("Hips", (0, -0.2, 2.7), (0, -1.35, 2.85), "Body")
    b.bone("Neck1", (0, 1.25, 3.15), (0, 1.65, 3.45), "Chest")
    b.bone("Tail1", (0, -1.6, 3.15), (0, -2.1, 3.25), "Hips")
    b.bone("Tail2", (0, -2.1, 3.25), (0, -2.75, 3.05), "Tail1")
    b.bone("Tail3", (0, -2.75, 3.05), (0, -3.2, 2.7), "Tail2")
    b.ell((0, 1.0, 2.85), (0.86, 0.75, 1.0), "body", "Chest")
    b.ell((0, 1.1, 2.3), (0.55, 0.55, 0.55), "belly", "Chest")
    b.ell((0, -0.05, 2.78), (0.7, 0.95, 0.68), "body", "Body")
    b.ell((0, -0.1, 2.35), (0.45, 0.75, 0.3), "belly", "Body")
    b.ell((0, -1.05, 2.88), (0.76, 0.66, 0.72), "body", "Hips")
    b.ell((0, 1.4, 3.3), (0.7, 0.5, 0.55), "body", "Neck1")
    for s_ in (-1, 1):
        side = "L" if s_ < 0 else "R"
        b.bone("Neck" + side, (s_ * 0.3, 1.55, 3.4), (s_ * 0.55, 2.05, 3.85), "Neck1")
        b.bone("Head" + side, (s_ * 0.58, 2.15, 3.95), (s_ * 0.7, 3.0, 3.72), "Neck" + side)
        b.bone("Jaw" + side, (s_ * 0.62, 2.3, 3.72), (s_ * 0.7, 2.95, 3.52), "Head" + side)
        b.seg((s_ * 0.28, 1.5, 3.35), (s_ * 0.55, 2.05, 3.85), 0.36, "body", "Neck" + side)
        b.ell((s_ * 0.6, 2.25, 3.98), (0.36, 0.38, 0.34), "body", "Head" + side)
        b.seg((s_ * 0.63, 2.45, 3.92), (s_ * 0.7, 2.95, 3.78), 0.18, "body", "Head" + side)
        b.ell((s_ * 0.67, 2.65, 3.62), (0.18, 0.32, 0.08), "body_dk", "Jaw" + side)
        b.ball((s_ * 0.7, 3.04, 3.8), 0.08, "nose", "Head" + side, s=4.0)
        b.ell((s_ * 0.6, 2.25, 4.22), (0.3, 0.2, 0.08), "body_dk", "Head" + side)
    legs4(b, [(1.1, "F")], [(-1.05, "H")], 0.48, 2.45,
          dict(up=0.22, low=0.12, knee=0.14, foot=(0.2, 0.26, 0.11), knee_z=1.25, ankle_z=0.36, hock_z=1.25, hock_back=0.42),
          sw_up="body", sw_low="sock", sw_foot="paw", paw=True)
    b.taper([(0, -1.6, 3.15), (0, -2.1, 3.25), (0, -2.75, 3.05), (0, -3.15, 2.75)], [0.16, 0.13, 0.1, 0.07], "body",
            ["Tail1", "Tail2", "Tail3"])
    b.body_tris = 1600
    b.build_body()
    for s_ in (-1, 1):
        side = "L" if s_ < 0 else "R"
        hd = "Head" + side
        eyes_on(b, (s_ * 0.6, 2.4, 4.02), [(s_ * 0.4, 0.8, 0.25), (-s_ * 0.5, 0.8, 0.25)], (0.06, 0.08, 0.045),
                hd, sw="eye_glow", hi=False)
        b.sphere((s_ * 0.67, 2.72, 3.71), (0.12, 0.25, 0.05), "glow_coal", {"bone": "Jaw" + side}, seg=6, rings=4)
        for t in (-1, 1):
            r0 = Vector((s_ * 0.67 + t * 0.1, 2.88, 3.72))
            b.tube([r0, r0 + Vector((0, 0.02, -0.14))], [0.035, 0], "claw", {"bone": hd}, sides=4)
        for t in (-1, 1):
            base = Vector((s_ * 0.6 + t * 0.2, 2.15, 4.2))
            b.tube([base, base + Vector((t * 0.12, -0.12, 0.25)), base + Vector((t * 0.16, -0.3, 0.42))], [0.11, 0.08, 0],
                   "body_dk", {"bone": hd}, sides=5, flat=0.5, up=(0, 1, 0))
        a, bb = Vector((s_ * 0.3, 1.55, 3.4)), Vector((s_ * 0.55, 2.05, 3.85))
        b.wrap(a, bb, 0.35, 0.5, -180, 180, 1, 16, lambda u, v: 0.07, "metal", {"bone": "Neck" + side}, lift=0.02)
        b.socket("Maw" + side, (s_ * 0.7, 3.0, 3.66), "Jaw" + side)
    # a mane of live coals along the spine and both necks
    for i, f in enumerate(np.linspace(-1.3, 1.3, 9)):
        f = float(f)
        top = b.top(0, f)
        if top is None:
            continue
        L = 0.5 + 0.25 * (1 - abs(f) / 1.3)
        top = Vector(top)
        bone = "Chest" if f > 0.4 else ("Hips" if f < -0.4 else "Body")
        for j, sx in enumerate((-0.12, 0.12)):
            r0 = top + Vector((sx, 0, -0.08))
            b.tube([r0, r0 + Vector((sx * 0.6, -L * 0.3, L * 0.55)), r0 + Vector((sx * 0.9, -L * 0.75, L * 0.8))],
                   [0.11, 0.07, 0], "glow_coal" if (i + j) % 2 else "glow_hi", {"bone": bone}, sides=4, flat=0.6,
                   up=(0, 1, 0))
    for s_ in (-1, 1):
        side = "L" if s_ < 0 else "R"
        for k, q in enumerate(np.linspace(0.1, 0.9, 5)):
            c = lerp(Vector((s_ * 0.28, 1.5, 3.35)), Vector((s_ * 0.58, 2.15, 3.95)), float(q))
            hit, n = b.cast_out(c, Vector((s_ * 0.2, -0.6, 1)))
            if hit is None:
                continue
            b.tube([hit - n * 0.05, hit + n * 0.3 + Vector((0, -0.2, 0)), hit + n * 0.45 + Vector((0, -0.5, 0.05))],
                   [0.1, 0.06, 0], "glow_coal" if k % 2 else "glow_hi", {"root": hit, "field": ["Neck" + side, "Neck1"]},
                   sides=4, flat=0.6, up=(0, 1, 0))
    b.socket("Mane", (0, 0.6, 3.9), "Chest")
    b.socket("Tail", (0, -3.15, 2.75), "Tail3")
    saddle_on(b, (0, -0.9, 2.75), (0, 1.1, 2.75), (0.25, 0.7), (0.33, 0.6), 0.0)
    b.make_objects()

    def heads(out, t, running):
        for s_, side in ((-1, "L"), (1, "R")):
            ph = 0.0 if side == "L" else 0.37
            if running:
                out["Head" + side] = (rx(0.08 * S(t, 1, 0.75 + ph * 0.2)), None)
                out["Jaw" + side] = (rx(-0.15 - 0.1 * S(t, 1, 0.2)), None)
            else:
                look = 0.25 * S(t, 1, ph) * s_
                out["Neck" + side] = (rz(look * 0.5) @ rx(0.04 * S(t, 2, ph)), None)
                out["Head" + side] = (rz(look * 0.5) @ ry(0.08 * S(t, 1, ph + 0.2)), None)
                pant = 0.1 + 0.08 * max(0.0, S(t, 8, ph))
                out["Jaw" + side] = (rx(-pant), None)
    quad_clips(b, None, "bound", run_frames=16, neck=("Neck1", "Neck1", "Neck1"), extra=heads)
    b.meta.update(RunSpeed=26.0, Gait="Bound")
    return b


# ====================================================================== hover mounts
H0 = {"P": lambda x, f, z: (x, f, z), "R": lambda r: r, "p": "", "nu": 0.0}


def r_phoenix(mid):
    b = Mount(mid, "AshenPhoenix", pal(body=(0.86, 0.3, 0.14), body_dk=(0.62, 0.17, 0.1), breast=(0.98, 0.66, 0.26),
                                       ash=(0.36, 0.3, 0.3), beak=(0.98, 0.82, 0.4), wing=(0.92, 0.36, 0.14),
                                       wing_sec=(0.98, 0.56, 0.2), wing_tip=(1.0, 0.86, 0.42), glow_fire=(1.0, 0.62, 0.2),
                                       glow_hi=(1.0, 0.9, 0.5), eye_glow=(1.0, 0.95, 0.6), talon=(0.25, 0.2, 0.2),
                                       cloth=(0.24, 0.2, 0.22), trim=(0.95, 0.74, 0.3), saddle=(0.3, 0.2, 0.16),
                                       saddle_dk=(0.2, 0.13, 0.1)))

    def paint(p, n, sw):
        if sw == "body" and n[2] > 0.55 and abs(p[1]) < 1.0:
            q = noise.noise(Vector((p[0] * 2.2, p[1] * 2.2, 5.0)))
            if q > 0.32:
                return "ash"                      # cinders on the back
        return sw
    b.paint = paint
    z = 3.3
    b.bone("Body", (0, -0.4, z), (0, 0.4, z))
    b.bone("Chest", (0, 0.4, z), (0, 1.3, z + 0.3), "Body")
    b.bone("Neck1", (0, 1.3, z + 0.4), (0, 1.75, z + 1.1), "Chest")
    b.bone("Head", (0, 1.75, z + 1.2), (0, 2.6, z + 1.15), "Neck1")
    b.bone("Tail1", (0, -1.2, z + 0.05), (0, -2.0, z - 0.1), "Body")
    b.bone("Tail2", (0, -2.0, z - 0.1), (0, -3.0, z - 0.4), "Tail1")
    b.bone("Tail3", (0, -3.0, z - 0.4), (0, -4.0, z - 0.85), "Tail2")
    b.bone("LegL", (-0.35, 0.3, z - 0.5), (-0.35, 0.0, z - 1.2), "Body")
    b.bone("LegR", (0.35, 0.3, z - 0.5), (0.35, 0.0, z - 1.2), "Body")
    b.ell((0, -0.1, z), (0.85, 1.35, 0.72), "body", "Body")
    b.ell((0, 0.85, z - 0.05), (0.8, 0.75, 0.82), "breast", "Chest")
    b.ell((0, 0.4, z - 0.4), (0.6, 0.9, 0.45), "breast", "Body")
    b.ell((0, -1.25, z + 0.02), (0.5, 0.6, 0.4), "body", "Tail1")
    b.taper([(0, 1.2, z + 0.25), (0, 1.55, z + 0.7), (0, 1.75, z + 1.15)], [0.42, 0.33, 0.3], "breast", ["Neck1", "Neck1"])
    b.ell((0, 1.95, z + 1.25), (0.36, 0.44, 0.36), "body", "Head")
    for s_ in (-1, 1):
        b.seg((s_ * 0.35, 0.35, z - 0.55), (s_ * 0.33, 0.1, z - 1.1), 0.15, "body_dk", "Leg" + ("L" if s_ < 0 else "R"))
    wing_rig(b, H0, root_f=0.75, root_z=z + 0.4, span=4.4)
    b.body_tris = 1400
    b.build_body()
    eyes_on(b, (0, 2.0, z + 1.3), [(-1, 0.55, 0.2), (1, 0.55, 0.2)], (0.06, 0.08, 0.05), "Head", sw="eye_glow", hi=False)
    # hooked beak
    bk = Vector((0, 2.2, z + 1.2))
    b.tube([bk, bk + Vector((0, 0.35, -0.02)), bk + Vector((0, 0.55, -0.15)), bk + Vector((0, 0.6, -0.32))],
           [0.17, 0.12, 0.06, 0], "beak", {"bone": "Head"}, sides=6, flat=0.75, up=(1, 0, 0))
    # flame crest: swept back plumes
    for k, (dx, L) in enumerate(((0, 1.2), (-0.12, 0.95), (0.12, 0.95), (-0.22, 0.7), (0.22, 0.7))):
        r0 = Vector((dx * 0.5, 1.95, z + 1.5))
        b.tube([r0, r0 + Vector((dx, -L * 0.3, L * 0.5)), r0 + Vector((dx * 1.4, -L * 0.85, L * 0.75)),
                r0 + Vector((dx * 1.6, -L * 1.25, L * 0.7))], [0.11, 0.1, 0.06, 0],
               lambda i: "glow_hi" if i >= 2 else "glow_fire", {"bone": "Head"}, sides=5, flat=0.5, up=(1, 0, 0))
    # long tail plumes: a fan of streamers with fire tips
    tb = ["Tail1", "Tail2", "Tail3"]
    for k in range(7):
        a = (k - 3) / 3.0
        L = 3.6 - abs(a) * 0.9
        pts = []
        for q in np.linspace(0, 1, 6):
            q = float(q)
            pts.append(Vector((a * (0.15 + 0.9 * q), -1.2 - L * q, z + 0.05 - 0.85 * q * q - abs(a) * 0.2 * q)))
        b.tube(pts, [0.12, 0.17, 0.2, 0.18, 0.12, 0], lambda i: "glow_hi" if i >= 4 else ("glow_fire" if i >= 2 else "wing"),
               {"seg": tb, "sharp": 3.0}, sides=5, flat=0.35, up=(0, 0, 1))
    # tucked talons
    for s_ in (-1, 1):
        lb = "Leg" + ("L" if s_ < 0 else "R")
        foot = Vector((s_ * 0.33, 0.05, z - 1.15))
        for t in (-1, 0, 1):
            b.tube([foot, foot + Vector((t * 0.12, 0.22, -0.05)), foot + Vector((t * 0.15, 0.3, -0.18))], [0.05, 0.04, 0],
                   "talon", {"bone": lb}, sides=4)
    wing_feathers(b, H0, "wing", "wing_sec", "wing", "wing_tip", span=4.4, sw_cov="body")
    saddle_on(b, (0, -1.0, z), (0, 1.0, z), (0.28, 0.72), (0.36, 0.62), -0.02, cloth_ang=60, fields=("Body", "Chest"))
    b.socket("Tail", (0, -4.2, z - 0.9), "Tail3")
    b.socket("Crest", (0, 1.4, z + 2.1), "Head")
    b.socket("WingL", (-4.0, -0.6, z + 1.0), "WingL3")
    b.socket("WingR", (4.0, -0.6, z + 1.0), "WingR3")
    b.make_objects()

    def flap(out, t, k, beat, glide):
        for s in (-1, 1):
            side = "L" if s < 0 else "R"
            a = S(t, k, 0.0)
            out[f"Wing{side}1"] = (ry(-s * (glide + 0.7 * a) * beat) @ rz(s * 0.08 * a), None)
            out[f"Wing{side}2"] = (ry(-s * 0.35 * S(t, k, -0.12) * beat), None)
            out[f"Wing{side}3"] = (ry(-s * 0.3 * S(t, k, -0.22) * beat), None)

    def body(out, t, k, bob, pitch):
        lift = -S(t, k, 0.25)
        out["Body"] = (rx(pitch + 0.03 * lift), Vector((0, 0, bob * lift)))
        out["Neck1"] = (rx(-pitch * 0.6 - 0.04 * lift), None)
        out["Head"] = (rx(-0.03 * lift) @ rz(0.05 * S(t, 1)), None)
        for i, n in enumerate(("Tail1", "Tail2", "Tail3")):
            out[n] = (rx(0.06 * S(t, k, -0.15 * (i + 1))) @ rz(0.05 * S(t, 1, 0.1 * i)), None)
        for n in ("LegL", "LegR"):
            out[n] = (rx(-0.5), None)

    def idle(t):
        out = {}
        body(out, t, 2, 0.18, 0.0)
        flap(out, t, 2, 0.75, 0.1)
        return out

    def run(t):
        out = {}
        body(out, t, 1, 0.22, -0.1)
        flap(out, t, 1, 1.0, 0.05)
        return out
    b.clip("Idle", 72, idle)
    b.clip("Run", 30, run)
    b.meta.update(RunSpeed=28.0, Gait="Glide", Hover=True, Steps=1)
    return b


def reed_hull(b, sw, sw_band, bone, z, L, beam, bow_up=1.3, stern_up=1.0, bundles=3):
    """a papyrus-reed hull: `bundles` side-by-side bundles (metaball capsule chains) curving up at both ends."""
    def curve(q):
        f = lerp(-L / 2, L / 2, q)
        e = abs(2 * q - 1)
        lift = (bow_up if q > 0.5 else stern_up) * e ** 3
        return f, z + lift, 1 - e ** 2.2
    for k in range(bundles):
        off = (k - (bundles - 1) / 2) / max(1, (bundles - 1) / 2)
        pts, radii = [], []
        for i in range(11):
            q = i / 10
            f, zz, w = curve(q)
            pts.append((off * beam * 0.55 * max(w, 0.05), f, zz - 0.18 * (1 - abs(off)) * w))
            radii.append(max(0.08, (0.32 + 0.08 * (1 - abs(off))) * (0.35 + 0.65 * w)))
        b.taper(pts, radii, sw, bone, s=3.5)
    return curve


def deck(b, zt, f0, f1, hw, sw, sw_dk, bone, n=8, th=0.14):
    """a flat plank deck (a lofted slab, planks alternating along f), narrowing toward both ends; returns its top z."""
    rings = []
    for i in range(n + 1):
        q = i / n
        f = lerp(f0, f1, q)
        w = hw * (0.55 + 0.45 * math.sin(math.pi * q) ** 0.5)
        rings.append([(-w, f, zt - th), (-w, f, zt), (w, f, zt), (w, f, zt - th)])
    # the planks stay their own crisp slab laid in the hull's trough (fused, the side bundles swallow them)
    b.fuse_override = False
    b.loft(rings, lambda i, k: (sw if i % 2 else sw_dk) if k == 1 else sw_dk, {"bone": bone})
    b.fuse_override = None
    return zt


def hull_bands(b, a, bb, ts, sw, width=0.035, thick=0.05, ang=(-180, 180), nv=18):
    for t0 in ts:
        b.wrap(Vector(a), Vector(bb), t0, t0 + width, ang[0], ang[1], 1, nv, lambda u, v: thick, sw, {"bone": "Hull"},
               lift=0.008)



def _tack(fn):
    """saddles and their cloths stay separate pieces on the blended barrel: thin layered tack lost its shape and
    its colour edges in the SDF (the cloth sits on the hide, so there is no gap to see)."""
    def run(b, *a, **k):
        prev, b.fuse_override = b.fuse_override, False
        try:
            return fn(b, *a, **k)
        finally:
            b.fuse_override = prev
    return run


saddle = _tack(_saddle)
saddle_on = _tack(_saddle_on)

def bench(b, f0, f1, hw, z0, z1, sw_top, sw_side, bone, back=None):
    """a seat block for the boats (user 2026-12-18 play-test: the seated Ride pose put the rider's shins through the
    hull floor): its top is the saddle at z1, the rider's feet (RiderDrop below) rest on the deck in front of it.
    back = (height above z1, depth, swatch): a low backrest. Fused into the hull by the blend pass."""
    rings = []
    n = 6
    for i in range(n + 1):
        f = lerp(f0, f1, i / n)
        rings.append([(-hw, f, z0), (-hw, f, z1), (hw, f, z1), (hw, f, z0)])
    b.loft(rings, lambda i, k: sw_top if k == 1 else sw_side, {"bone": bone})
    if back:
        hgt, dep, sw_b = back
        rings = []
        for i in range(n + 1):
            x = lerp(-hw * 1.05, hw * 1.05, i / n)
            top = z1 + hgt * (0.75 + 0.25 * math.cos(math.pi * (i / n - 0.5)))
            rings.append([(x, f0 - dep, z0), (x, f0 - dep, top), (x, f0 + 0.02, top), (x, f0 + 0.02, z0)])
        b.loft(rings, lambda i, k: sw_b, {"bone": bone})
    b.meta["SeatY"] = z1
    b.meta["SeatF"] = 0.0
    return z1


def r_sand_skiff(mid):
    b = Mount(mid, "SandSkiff", pal(reed=(0.86, 0.72, 0.42), reed_dk=(0.7, 0.55, 0.3), band=(0.5, 0.3, 0.18),
                                    deck=(0.62, 0.42, 0.24), deck_dk=(0.48, 0.31, 0.17), sail=(0.95, 0.9, 0.78),
                                    sail_st=(0.82, 0.3, 0.2), mast=(0.5, 0.34, 0.2), rope=(0.82, 0.74, 0.55),
                                    pennant=(0.2, 0.58, 0.6), glow_sand=(1.0, 0.85, 0.5), metal=(0.85, 0.66, 0.3)))
    # play-test fixes: the hull floats higher (z 1.05 -> 1.4), the rider sits on a reed bench at the model origin
    # (f 0) with the feet on the deck, and the mast and its square sail stand at the bow, in front of the rider
    # (the old lateen boom ran through the rider's body)
    z = 1.4
    mf = 1.8                                                   # the mast's f
    b.bone("Hull", (0, -0.6, z), (0, 0.6, z))
    b.bone("Mast", (0, mf, z + 0.4), (0, mf, z + 5.0), "Hull")
    b.bone("Sail", (0, mf + 0.12, z + 4.55), (0, mf + 0.12, z + 1.75), "Mast")
    b.bone("Pennant", (0, mf, z + 5.0), (0, mf - 1.0, z + 5.1), "Mast")

    reed_hull(b, "reed", "band", "Hull", z, 5.4, 2.0, bow_up=1.5, stern_up=1.1)
    b.body_tris = 1400
    b.fillet = 4                                               # keep the reed bundles' grooves
    b.build_body()
    top = b.top(0, -0.3)
    zt = deck(b, (top[2] if top else z + 0.4) + 0.06, -1.75, 1.75, 0.62, "deck", "deck_dk", "Hull")
    hull_bands(b, (0, -2.4, z), (0, 2.4, z), (0.14, 0.3, 0.66, 0.82), "band")
    # the rider's bench: reed bundles on the deck, a rope-bound cushion on top
    bench(b, -0.72, 0.32, 0.5, zt - 0.08, zt + 1.55, "sail_st", "reed_dk", "Hull", back=(0.55, 0.16, "reed"))
    # mast, yard and boom, and a square sail bellying forward
    b.tube([(0, mf, z + 0.3), (0, mf, z + 5.1)], [0.11, 0.07], "mast", {"bone": "Mast"}, sides=6)
    yard = (Vector((-1.25, mf + 0.12, z + 4.55)), Vector((1.25, mf + 0.12, z + 4.55)))
    boom = (Vector((-1.1, mf + 0.12, z + 1.75)), Vector((1.1, mf + 0.12, z + 1.75)))
    b.tube([yard[0], (yard[0] + yard[1]) / 2 + Vector((0, 0, 0.12)), yard[1]], [0.06, 0.07, 0.06], "mast",
           {"bone": "Sail"}, sides=5)
    b.tube([boom[0], boom[1]], [0.055, 0.055], "mast", {"bone": "Sail"}, sides=5)
    cols = []
    for i in range(7):
        q = i / 6
        col = []
        for r in range(5):
            v = r / 4
            p = lerp(lerp(yard[0], yard[1], q), lerp(boom[0], boom[1], q), v)
            belly = math.sin(math.pi * v) * math.sin(math.pi * q) * 0.4
            col.append(p + Vector((0, belly + 0.02, 0)))
        cols.append(col)
    slab(b, cols, lambda ci, ri: "sail_st" if ci in (2, 3) else "sail", {"bone": "Sail"}, up=(0, 1, 0), thick=(0.04, 0.04),
         under=0.04)
    # rigging: forestay to the bow, shrouds to the gunwales beside the mast (clear of the rider)
    top = Vector((0, mf, z + 4.9))
    for p0, p1 in ((top, Vector((0, 2.65, z + 1.1))), (top, Vector((-0.62, mf + 0.3, z + 0.35))),
                   (top, Vector((0.62, mf + 0.3, z + 0.35)))):
        b.tube([p0, p1], [0.025, 0.025], "rope", {"field": ["Mast", "Hull"]}, sides=3)
    # pennant streaming back from the masthead, above the rider
    pt = Vector((0, mf, z + 5.1))
    cols = [[pt + Vector((0, -0.4 * i, 0.16)), pt + Vector((0, -0.4 * i, -0.16 + 0.13 * i / 3))] for i in range(4)]
    cols[-1] = [pt + Vector((0, -1.3, 0.02)), pt + Vector((0, -1.3, -0.02))]
    slab(b, cols, lambda ci, ri: "pennant", {"bone": "Pennant"}, up=(1, 0, 0), thick=(0.02, 0.02), under=0.02)
    # bow ornament, lanterns of glowing sand at bow and stern
    for f_, zz, nm in ((2.75, z + 1.6, "Bow"), (-2.75, z + 1.2, "Stern")):
        c = Vector((0, f_, zz))
        b.sphere(c, (0.18, 0.18, 0.22), "glow_sand", {"bone": "Hull"}, seg=8, rings=6)
        b.tube([c + Vector((0, 0, 0.18)), c + Vector((0, 0, 0.32))], [0.12, 0.02], "metal", {"bone": "Hull"}, sides=6)
        b.socket(nm, c, "Hull")
    b.socket("Under", (0, 0, z - 0.45), "Hull")
    b.make_objects()

    def common(out, t, run):
        k = 1
        bob = (0.1 if run else 0.16) * S(t, k)
        out["Hull"] = (rx((0.05 if run else 0.0) + 0.025 * S(t, k, 0.25)) @ ry(0.035 * S(t, 1, 0.4)), Vector((0, 0, bob)))
        out["Sail"] = (rz((0.06 if run else 0.02) * S(t, 2 if run else 1, 0.1)), None)
        out["Pennant"] = (rz(0.25 * S(t, 4 if run else 2, 0.0)) @ rx(0.08 * S(t, 2)), None)
        out["Mast"] = (ry(0.015 * S(t, 1, 0.3)), None)
        return out
    b.clip("Idle", 90, lambda t: common({}, t, False))
    b.clip("Run", 40, lambda t: common({}, t, True))
    b.meta.update(RunSpeed=26.0, Gait="Hover", Hover=True, Steps=1)
    return b


def r_barque(mid):
    b = Mount(mid, "SolarBarque", pal(gold=(0.95, 0.74, 0.3), gold_dk=(0.72, 0.5, 0.2), lapis=(0.18, 0.32, 0.7),
                                      lapis_dk=(0.12, 0.2, 0.48), deck=(0.6, 0.38, 0.2), deck_dk=(0.45, 0.27, 0.14),
                                      papyrus=(0.42, 0.62, 0.3), glow_sun=(1.0, 0.86, 0.45), wing=(0.22, 0.42, 0.78),
                                      wing_sec=(0.95, 0.74, 0.3), wing_tip=(0.82, 0.22, 0.18), cloth=(0.9, 0.88, 0.8),
                                      trim=(0.82, 0.22, 0.18), metal=(0.85, 0.66, 0.3), shell=(0.18, 0.32, 0.62)))
    # play-test fixes: a hover mount that sat on the ground now floats (z 1.3 -> 2.4: the keel ~1.7 studs up), the
    # rider sits on a gold throne at the model origin (f 0) with the feet on the deck, and the sun disc and its
    # supports moved aft, behind the throne (they stood in the rider's body)
    z = 2.4
    sf = -1.75                                                 # the sun disc's f
    b.bone("Hull", (0, -0.6, z), (0, 0.6, z))
    b.bone("Sun", (0, sf - 0.15, z + 2.75), (0, sf + 0.15, z + 2.75), "Hull")

    reed_hull(b, "gold", "gold_dk", "Hull", z, 6.0, 2.2, bow_up=2.1, stern_up=2.3)
    b.body_tris = 1400
    b.fillet = 4
    b.build_body()
    top = b.top(0, 0.0)
    zt = deck(b, (top[2] if top else z + 0.45) + 0.06, -2.0, 2.0, 0.7, "deck", "deck_dk", "Hull")
    for sgn in (-1, 1):
        b.wrap(Vector((0, -2.6, z)), Vector((0, 2.6, z)), 0.12, 0.88, sgn * 72, sgn * 100, 6, 2, lambda u, v: 0.05,
               lambda u, v, side: "lapis", {"bone": "Hull"}, lift=0.01)
    # the throne: gold, a lapis cushion, a winged backrest
    bench(b, -0.72, 0.32, 0.55, zt - 0.08, zt + 1.55, "lapis", "gold", "Hull", back=(0.85, 0.18, "gold_dk"))
    # papyrus-umbel finials curling at bow and stern
    for sgn, up_ in ((1, 2.1), (-1, 2.3)):
        tip = Vector((0, sgn * 3.0, z + up_))
        pts = [tip + Vector((0, -sgn * 0.15, -0.3)), tip, tip + Vector((0, sgn * 0.2, 0.35)), tip + Vector((0, sgn * 0.05, 0.6))]
        b.tube(pts, [0.24, 0.2, 0.16, 0.14], "gold", {"bone": "Hull"}, sides=7)
        top = pts[-1]
        for k in range(9):
            a = 2 * math.pi * k / 9
            d = Vector((math.cos(a) * 0.4, math.sin(a) * 0.4, 0.3))
            b.tube([top, top + d * 0.6, top + d], [0.06, 0.08, 0], "papyrus" if k % 2 else "gold_dk", {"bone": "Hull"},
                   sides=4, flat=0.5, up=(0, 0, 1))
    # a scarab figurehead on the bow
    sc = Vector((0, 2.55, z + 1.05))
    b.sphere(sc, (0.3, 0.38, 0.22), "shell", {"bone": "Hull"}, seg=10, rings=6)
    b.sphere(sc + Vector((0, 0.38, -0.04)), (0.2, 0.14, 0.12), "gold", {"bone": "Hull"}, seg=8, rings=5)
    # outstretched gold-and-lapis wings along the sides (static, like the barque's protective Isis wings)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        root = Vector((s * 0.85, 0.8, z + 0.55))
        cols = []
        for i in range(8):
            q = i / 7
            lead = root + Vector((s * 0.25 * q, -2.6 * q, 0.55 * math.sin(math.pi * q * 0.8)))
            ln = lerp(0.9, 0.45, q)
            col = [lead, lead + Vector((s * 0.12, 0, -ln * 0.5)), lead + Vector((s * 0.2, 0, -ln))]
            cols.append(col)
        slab(b, cols, lambda ci, ri: ("wing_tip" if ri == 1 and ci % 2 else ("wing" if ri == 1 else "wing_sec")),
             {"bone": "Hull"}, up=(s, 0, 0), thick=(0.05, 0.03), under=0.03)
    # the sun disc held between two uraeus-like supports at the stern, behind the throne
    for s in (-1, 1):
        r0 = Vector((s * 0.35, sf, zt - 0.05))
        b.tube([r0, r0 + Vector((s * 0.12, 0.0, 1.4)), Vector((s * 0.42, sf, z + 2.75))], [0.08, 0.07, 0.05], "gold",
               {"bone": "Hull"}, sides=6)
    disc(b, (0, sf, z + 2.75), (0, 1, 0), 0.5, "gold_dk", {"bone": "Sun"}, sides=16, thick=0.09, rays=12, ray_len=0.3,
         sw_ray="gold")
    disc(b, (0, sf + 0.05, z + 2.75), (0, 1, 0), 0.34, "glow_sun", {"bone": "Sun"}, sides=12, thick=0.06)
    b.socket("Sun", (0, sf + 0.1, z + 2.75), "Sun")
    b.socket("Under", (0, 0, z - 0.5), "Hull")
    b.socket("Bow", (0, 3.0, z + 2.9), "Hull")
    b.socket("Stern", (0, -3.0, z + 3.1), "Hull")
    b.make_objects()

    def common(out, t, run):
        bob = (0.1 if run else 0.18) * S(t, 1)
        out["Hull"] = (rx((0.04 if run else 0.0) + 0.02 * S(t, 1, 0.25)) @ ry(0.03 * S(t, 1, 0.4)), Vector((0, 0, bob)))
        out["Sun"] = (ry(2 * math.pi * t * (1 if run else 0.5)), None)
        return out
    b.clip("Idle", 90, lambda t: common({}, t, False))
    b.clip("Run", 40, lambda t: common({}, t, True))
    b.meta.update(RunSpeed=26.0, Gait="Hover", Hover=True, Steps=1)
    return b


RECIPES = {"pegasus": r_pegasus, "asphodel_nightmare": r_asphodel, "erebus_nightmare": r_erebus,
           "sleipnir_foal": r_sleipnir, "frost_elk": r_elk, "sun_chariot": r_chariot, "sand_strider": r_camel,
           "scarab_strider": r_scarab, "lantern_fox": r_fox, "bronze_bull": r_bull, "hellhound": r_hound,
           "ashen_phoenix": r_phoenix, "sand_skiff": r_sand_skiff, "scarab_skiff": r_barque}
PASCAL = {}


# ====================================================================== export
def export(b, work):
    rig, ob = b.rig, b.ob
    rig.animation_data.action = bpy.data.actions["Idle"]
    bpy.context.scene.frame_set(0)
    os.makedirs(os.path.join(work, "glb"), exist_ok=True)
    path = os.path.join(work, "glb", b.name + ".glb")
    bpy.ops.object.select_all(action='DESELECT')
    rig.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_animation_mode='ACTIONS',
                              export_force_sampling=True, export_frame_range=False, export_yup=True,
                              export_materials='EXPORT', export_image_format='NONE')
    tris = sum(len(p.vertices) - 2 for p in ob.data.polygons)
    clips = [a.name for a in bpy.data.actions]
    sw = {}
    for m in ob.data.materials:
        n = m.name.split("_", 1)[1]
        sw[m.name] = list(b.pal[n])
    socks = {k: [p.x, p.z, p.y, bone] for k, (p, bone) in b.sockets.items()}     # author (x, f, z) -> glTF (x, z, f)
    meta = {"Id": b.id, "Name": b.name, "Scale": 1.0 / 3.0, "Base": "mount", "Held": {"R": False, "L": False},
            "Roles": {"Idle": ["Idle"], "Talk": "Idle", "Greet": "Idle", "Walk": "Run"}, "Clips": clips,
            "WalkSpeed": 1.0, "Triangles": tris, "Swatches": sw, "Sockets": socks}
    meta.update(b.meta)
    json.dump(meta, open(os.path.join(work, "glb", b.name + ".json"), "w", encoding="utf-8"), indent=1)
    print(f"[mount] {b.id} -> {b.name}: {tris} tris ({len(b.border)} bones), seat {b.meta.get('SeatY')}, clips {clips}")
    return path


def preview(b, work):
    """quick workbench check (material colours, outline): side, 3/4, game angle."""
    sc = bpy.context.scene
    sc.render.engine = 'BLENDER_WORKBENCH'
    sh = sc.display.shading
    sh.light = 'STUDIO'
    sh.color_type = 'MATERIAL'
    sh.show_object_outline = True
    sc.render.resolution_x, sc.render.resolution_y = 520, 420
    sc.world = sc.world or bpy.data.worlds.new("W")
    cam_d = bpy.data.cameras.new("C")
    cam_d.type = 'ORTHO'
    cam_d.ortho_scale = 11
    cam = bpy.data.objects.new("C", cam_d)
    sc.collection.objects.link(cam)
    sc.camera = cam
    tgt = Vector((0, -0.5, 2.6))
    os.makedirs(os.path.join(work, "preview"), exist_ok=True)
    for k, (az, el) in enumerate(((90, 5), (35, 20), (20, 61))):
        d = Vector((math.sin(math.radians(az)) * math.cos(math.radians(el)), -math.cos(math.radians(az)) * math.cos(math.radians(el)),
                    math.sin(math.radians(el))))
        cam.location = tgt + d * 40
        cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = os.path.join(work, "preview", f"{b.name}_{k}.png")
        bpy.ops.render.render(write_still=True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:]
    job = json.load(open(argv[0], encoding="utf-8"))
    work = job["work"]
    BUDGETS.update(job.get("budgets", {}))
    os.makedirs(work, exist_ok=True)
    done = []
    for mid in job["mounts"]:
        try:
            bpy.ops.wm.read_factory_settings(use_empty=True)
            for a in list(bpy.data.actions):
                bpy.data.actions.remove(a)
            random.seed(7)
            b = RECIPES[mid](mid)
            export(b, work)
            if job.get("preview"):
                preview(b, work)
            done.append(mid)
        except Exception as e:  # noqa: BLE001
            import traceback
            traceback.print_exc()
            print(f"[mount] FAILED {mid}: {e!r}")
    print(f"[mount] built {len(done)}/{len(job['mounts'])}")


if __name__ == "__main__":
    main()
