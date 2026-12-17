"""Converts a champion's Godot toon-VFX exports (pantheon/assets/vfx/<prefix>_*, made by myth_gamedev's
vfx/shared/godot_export.py) into Roblox assets:

  python -X utf8 roblox/tools/toon_to_roblox.py <pantheon/assets/vfx> <out.glb> <glob>=<MeshPrefix>=<lua dir> [...]

  a champion's whole kit:
    python -X utf8 roblox/tools/toon_to_roblox.py pantheon/assets/vfx vfx/Roblox/OstraToon.glb \
        "ostra_*=Ostra=roblox/src/StarterPlayer/StarterPlayerScripts/ToonKits/Ostra"
  every body in one import: one job per champion, "<champ>_model=<Champ>Body=.../ToonKits/<Champ>".

Roblox has no custom shaders, so each Godot material's look is baked into geometry (the house method, see
myth_gamedev/vfx's toon-vfx skill, roblox-export.md):
  * every generated .gdshader is translated to vectorised numpy and evaluated per triangle, from the game camera's
    direction, at the frame the piece is most visible; the triangles are grouped by the colour they come out
    (the toon bands) and each group becomes its own mesh, coloured in Lua (Neon for the hot bands);
  * inverted-hull ink (cull_back materials) stays single-sided; everything else gets reversed faces (two-sided);
  * UV reveals (the beams' and threads' `reach` / `tail` uniforms) are cut into slices along UV.x that the player
    shows and hides;
  * identical meshes are shared (one asset each).

Outputs:
  out.glb             one node per unique mesh, named <Champ>NNNN, centred on its bounding box, turned half round
                      about Y (Studio's Import 3D turns glTF half round, this cancels it). No materials.
  <out lua dir>/<effect>.lua   per effect: frames, events, probes, billboards and the node tree with its animation
                      (linear keys), per-node prop tracks (fade/erode/reach/tail) and the mesh parts it draws.
Coordinates: glTF/Godot = Roblox (x right, y up, -z forward), in the kit's own units; the game scales them.
"""
import glob
import hashlib
import json
import math
import os
import re
import struct
import sys

import numpy as np

# Pantheon's camera: 62 up, 34 back (screen-up is -Z) -> direction from the scene to the camera.
CAM_DIR = np.array([0.0, 62.0, 34.0]) / math.hypot(62.0, 34.0)
SLICES = 8                      # UV.x slices for reach/tail reveals
MAX_BANDS = 5
KEY_TOL = 2e-3
HOT_PEAK = 0.92                 # faces this bright (unshaded) go on the Neon mesh                  # linear key reduction tolerance (kit units / quaternion components)


# ====================================================================== glTF read
COMP = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2), 5125: ("I", 4), 5126: ("f", 4)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read_glb(path):
    b = open(path, "rb").read()
    jlen = struct.unpack("<I", b[12:16])[0]
    j = json.loads(b[20:20 + jlen])
    off = 20 + jlen
    blen = struct.unpack("<I", b[off:off + 4])[0]
    binc = b[off + 8:off + 8 + blen]
    return j, binc


def accessor(j, binc, i):
    a = j["accessors"][i]
    bv = j["bufferViews"][a["bufferView"]]
    fmt, size = COMP[a["componentType"]]
    n = NCOMP[a["type"]]
    start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    stride = bv.get("byteStride", size * n)
    dt = np.dtype(fmt).newbyteorder("<")
    if stride == size * n:
        arr = np.frombuffer(binc, dtype=dt, count=a["count"] * n, offset=start).reshape(a["count"], n)
    else:
        rows = [np.frombuffer(binc, dtype=dt, count=n, offset=start + k * stride) for k in range(a["count"])]
        arr = np.array(rows)
    arr = arr.astype(np.float64)
    if a.get("normalized"):
        arr = arr / float(2 ** (8 * size) - 1)
    return arr


# ====================================================================== quaternion / matrix helpers
def quat_mat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def trs_mat(t, r, s):
    m = np.eye(4)
    m[:3, :3] = quat_mat(r) * np.array(s)[None, :]
    m[:3, 3] = t
    return m


def slerp(a, b, k):
    a, b = np.array(a), np.array(b)
    d = float(np.dot(a, b))
    if d < 0:
        b, d = -b, -d
    if d > 0.9995:
        r = a + (b - a) * k
        return r / np.linalg.norm(r)
    th = math.acos(min(1.0, d))
    return (math.sin((1 - k) * th) * a + math.sin(k * th) * b) / math.sin(th)


# ====================================================================== GLSL -> numpy
TOKEN = re.compile(r"\s*(?:(?P<num>\d+\.\d*(?:e[-+]?\d+)?|\d*\.\d+(?:e[-+]?\d+)?|\d+(?:e[-+]?\d+)?)|(?P<id>[A-Za-z_]\w*)"
                   r"|(?P<op>==|!=|<=|>=|&&|\|\||[-+*/<>?:(),.!]))")


def tokenize(s):
    out, pos = [], 0
    s = s.strip()
    while pos < len(s):
        m = TOKEN.match(s, pos)
        if not m or m.end() == pos:
            raise SyntaxError(f"bad token at {s[pos:pos + 30]!r}")
        pos = m.end()
        for k in ("num", "id", "op"):
            if m.group(k) is not None:
                out.append((k, m.group(k)))
                break
    return out


BIN = {"||": 1, "&&": 2, "==": 3, "!=": 3, "<": 4, ">": 4, "<=": 4, ">=": 4, "+": 5, "-": 5, "*": 6, "/": 6}
SWZ = {"x": 0, "y": 1, "z": 2, "w": 3, "r": 0, "g": 1, "b": 2, "a": 3, "s": 0, "t": 1}


class Parser:
    """GLSL expression -> python source over the helper namespace (values are (N, k) arrays)."""

    def __init__(self, toks):
        self.t, self.i = toks, 0

    def peek(self):
        return self.t[self.i] if self.i < len(self.t) else (None, None)

    def take(self, v=None):
        tok = self.t[self.i]
        if v is not None and tok[1] != v:
            raise SyntaxError(f"expected {v}, got {tok}")
        self.i += 1
        return tok

    def expr(self):
        c = self.binary(0)
        if self.peek()[1] == "?":
            self.take("?")
            a = self.expr()
            self.take(":")
            b = self.expr()
            return f"_where({c}, {a}, {b})"
        return c

    def binary(self, minp):
        left = self.unary()
        while True:
            op = self.peek()[1]
            if op not in BIN or BIN[op] <= minp:
                return left
            self.take()
            right = self.binary(BIN[op])
            pyop = {"&&": "&", "||": "|"}.get(op, op)
            left = f"({left} {pyop} {right})"

    def unary(self):
        if self.peek()[1] == "-":
            self.take()
            return f"(-{self.unary()})"
        if self.peek()[1] == "!":
            self.take()
            return f"(~{self.unary()})"
        return self.postfix(self.atom())

    def postfix(self, v):
        while self.peek()[1] == ".":
            self.take(".")
            sw = self.take()[1]
            v = f"_swz({v}, {[SWZ[c] for c in sw]})"
        return v

    def atom(self):
        kind, val = self.take()
        if kind == "num":
            return f"_c({float(val.rstrip('f'))})"
        if val == "(":
            e = self.expr()
            self.take(")")
            return e
        if kind == "id":
            if self.peek()[1] == "(":
                self.take("(")
                args = []
                while self.peek()[1] != ")":
                    args.append(self.expr())
                    if self.peek()[1] == ",":
                        self.take(",")
                self.take(")")
                return f"F_{val}({', '.join(args)})"
            if val in ("true", "false"):
                return f"_c({1.0 if val == 'true' else 0.0})"
            return f"V[{val!r}]"
        raise SyntaxError(f"unexpected {val}")


def compile_expr(src):
    p = Parser(tokenize(src))
    e = p.expr()
    if p.i != len(p.t):
        raise SyntaxError(f"trailing tokens in {src!r}")
    return e


# ---- helper namespace (N rows; floats are (N,1), vectors (N,k); bools are bool arrays)
N_ROWS = [1]


def _c(x):
    return np.full((N_ROWS[0], 1), x)


def _as(a):
    a = np.asarray(a, dtype=float) if not isinstance(a, np.ndarray) or a.dtype != bool else a
    if a.ndim == 1:
        a = a[:, None]
    return a


def _where(c, a, b):
    c = np.asarray(c)
    if c.dtype != bool:
        c = c > 0.5
    return np.where(c, a, b).astype(float)


def _swz(v, idx):
    return _as(v)[:, idx]


def _vec(*args):
    cols = [_as(a) for a in args]
    return np.concatenate(cols, axis=1)


def F_vec2(*a):
    v = _vec(*a)
    return np.repeat(v, 2, axis=1) if v.shape[1] == 1 else v


def F_vec3(*a):
    v = _vec(*a)
    return np.repeat(v, 3, axis=1) if v.shape[1] == 1 else v


def F_vec4(*a):
    v = _vec(*a)
    return np.repeat(v, 4, axis=1) if v.shape[1] == 1 else v


def F_float(a):
    return _as(a)[:, :1]


def F_dot(a, b):
    return np.sum(_as(a) * _as(b), axis=1, keepdims=True)


def F_length(a):
    return np.linalg.norm(_as(a), axis=1, keepdims=True)


def F_normalize(a):
    a = _as(a)
    return a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)


def F_max(a, b):
    return np.maximum(a, b)


def F_min(a, b):
    return np.minimum(a, b)


def F_clamp(a, lo, hi):
    return np.minimum(np.maximum(a, lo), hi)


def F_mix(a, b, k):
    k = np.asarray(k, dtype=float)
    return a + (b - a) * k


def F_fract(a):
    return a - np.floor(a)


def F_floor(a):
    return np.floor(a)


def F_mod(a, b):
    """GLSL mod(x, y) = x - y * floor(x / y) (Leviathan's scale pattern)."""
    return a - b * np.floor(a / b)


def F_abs(a):
    return np.abs(a)


def F_pow(a, b):
    return np.power(np.maximum(a, 0.0), b)


def F_sqrt(a):
    return np.sqrt(np.maximum(a, 0.0))


def F_sin(a):
    return np.sin(a)


def F_cos(a):
    return np.cos(a)


def F_exp(a):
    return np.exp(a)


def F_sign(a):
    return np.sign(a)


def F_step(e, x):
    return (np.asarray(x) >= e).astype(float)


def F_smoothstep(e0, e1, x):
    t = np.clip((x - e0) / np.maximum(e1 - e0, 1e-9), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def F_blender_dir(g):
    g = _as(g)
    return np.stack([g[:, 0], -g[:, 2], g[:, 1]], axis=1)


def F_hash33(p):
    p = F_fract(_as(p) * np.array([0.1031, 0.1030, 0.0973]))
    p = p + np.sum(p * (p[:, [1, 0, 2]] + 33.33), axis=1, keepdims=True)
    return F_fract((p[:, [0, 0, 1]] + p[:, [1, 0, 0]]) * p[:, [2, 1, 0]])


def _fade3(t):
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


def _grad3(cell, f):
    g = F_normalize(F_hash33(cell) * 2.0 - 1.0 + 1e-4)
    return np.sum(g * f, axis=1, keepdims=True)


def F_snoise3(p):
    p = _as(p)
    i = np.floor(p)
    f = p - i
    u = _fade3(f)
    n = {}
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                o = np.array([dx, dy, dz], dtype=float)
                n[(dx, dy, dz)] = _grad3(i + o, f - o)
    lerp = lambda a, b, k: a + (b - a) * k  # noqa: E731
    ux, uy, uz = u[:, :1], u[:, 1:2], u[:, 2:3]
    return 1.15 * lerp(lerp(lerp(n[0, 0, 0], n[1, 0, 0], ux), lerp(n[0, 1, 0], n[1, 1, 0], ux), uy),
                       lerp(lerp(n[0, 0, 1], n[1, 0, 1], ux), lerp(n[0, 1, 1], n[1, 1, 1], ux), uy), uz)


def F_fbm3(p, detail, rough, distortion):
    p = _as(p)
    detail = float(np.asarray(detail).flat[0])
    rough = float(np.asarray(rough).flat[0])
    distortion = float(np.asarray(distortion).flat[0])
    if distortion != 0.0:
        p = p + np.concatenate([F_snoise3(p + 13.5), F_snoise3(p - 7.1), F_snoise3(p + np.array([3.3, -9.2, 1.7]))],
                               axis=1) * distortion
    d = min(max(detail, 0.0), 15.0)
    n = int(d)
    fscale, amp, maxamp = 1.0, 1.0, 0.0
    s = np.zeros((p.shape[0], 1))
    for _ in range(n + 1):
        s = s + F_snoise3(fscale * p) * amp
        maxamp += amp
        amp *= min(max(rough, 0.0), 1.0)
        fscale *= 2.0
    rmd = d - math.floor(d)
    if rmd != 0.0:
        s2 = s + F_snoise3(fscale * p) * amp
        return (0.5 * s / maxamp + 0.5) * (1 - rmd) + (0.5 * s2 / (maxamp + amp) + 0.5) * rmd
    return 0.5 * s / maxamp + 0.5


SHADER_CONST = {}


def F_lambert(n):
    sun, e, amb = SHADER_CONST["SUN_L"], SHADER_CONST["SUN_E"], SHADER_CONST["AMB_E"]
    return e / math.pi * np.maximum(np.sum(F_normalize(n) * sun, axis=1, keepdims=True), 0.0) + amb


def F_lw_facing(blend, n, v):
    blend = float(np.asarray(blend).flat[0])
    facing = np.abs(np.sum(_as(n) * _as(v), axis=1, keepdims=True))
    if blend != 0.5:
        b = min(max(blend, 0.0), 0.99999)
        b = 2.0 * b if b < 0.5 else 0.5 / (1.0 - b)
        facing = np.power(facing, b)
    return 1.0 - facing


def _fresnel(cosi, eta):
    c = np.abs(cosi)
    g = eta * eta - 1.0 + c * c
    out = np.ones_like(c)
    ok = g > 0
    gs = np.sqrt(np.where(ok, g, 1.0))
    A = (gs - c) / (gs + c)
    B = (c * (gs + c) - 1.0) / (c * (gs - c) + 1.0)
    return np.where(ok, 0.5 * A * A * (1.0 + B * B), out)


def F_lw_fresnel(blend, n, v, front):
    blend = float(np.asarray(blend).flat[0])
    eta = max(1.0 - blend, 0.00001)
    return _fresnel(np.sum(_as(n) * _as(v), axis=1, keepdims=True), 1.0 / eta)


def F_atan(y, x=None):
    if x is None:
        return np.arctan(y)
    return np.arctan2(y, x)


def F_hash44(p):
    p = F_fract(_as(p) * np.array([0.1031, 0.1030, 0.0973, 0.1099]))
    p = p + np.sum(p * (p[:, [3, 2, 0, 1]] + 33.33), axis=1, keepdims=True)
    return F_fract((p[:, [0, 0, 1, 2]] + p[:, [1, 2, 2, 3]]) * p[:, [2, 1, 3, 0]])


def F_snoise4(p):
    p = _as(p)
    i = np.floor(p)
    f = p - i
    u = _fade3(f)
    lerp = lambda a, b, k: a + (b - a) * k  # noqa: E731
    r = []
    for w in (0, 1):
        n = {}
        for dx in (0, 1):
            for dy in (0, 1):
                for dz in (0, 1):
                    o = np.array([dx, dy, dz, w], dtype=float)
                    g = F_normalize(F_hash44(i + o) * 2.0 - 1.0 + 1e-4)
                    n[(dx, dy, dz)] = np.sum(g * (f - o), axis=1, keepdims=True)
        ux, uy, uz = u[:, :1], u[:, 1:2], u[:, 2:3]
        r.append(lerp(lerp(lerp(n[0, 0, 0], n[1, 0, 0], ux), lerp(n[0, 1, 0], n[1, 1, 0], ux), uy),
                      lerp(lerp(n[0, 0, 1], n[1, 0, 1], ux), lerp(n[0, 1, 1], n[1, 1, 1], ux), uy), uz))
    return 1.2 * lerp(r[0], r[1], u[:, 3:4])


def F_fbm4(p, detail, rough, distortion):
    p = _as(p)
    detail = float(np.asarray(detail).flat[0])
    rough = float(np.asarray(rough).flat[0])
    d = min(max(detail, 0.0), 15.0)
    fscale, amp, maxamp = 1.0, 1.0, 0.0
    s = np.zeros((p.shape[0], 1))
    for _ in range(int(d) + 1):
        s = s + F_snoise4(fscale * p) * amp
        maxamp += amp
        amp *= min(max(rough, 0.0), 1.0)
        fscale *= 2.0
    return 0.5 * s / maxamp + 0.5


def _voronoi(p, rnd):
    p = _as(p)
    rnd = min(max(float(np.asarray(rnd).flat[0]), 0.0), 1.0)
    c = np.floor(p)
    f = p - c
    md = np.full((p.shape[0], 1), 8.0)
    mp = np.zeros_like(p)
    mid = c.copy()
    for k in (-1, 0, 1):
        for jj in (-1, 0, 1):
            for i in (-1, 0, 1):
                o = np.array([i, jj, k], dtype=float)
                pt = o + F_hash33(c + o) * rnd
                dd = np.linalg.norm(pt - f, axis=1, keepdims=True)
                better = dd < md
                md = np.where(better, dd, md)
                mp = np.where(better, c + pt, mp)
                mid = np.where(better, c + o, mid)
    return md, mp, mid


def F_voronoi3(p, rnd):
    md, mp, _ = _voronoi(p, rnd)
    return np.concatenate([mp, md], axis=1)


def F_voronoi3c(p, rnd):
    _, _, mid = _voronoi(p, rnd)
    return F_hash33(mid + 0.37)


def F_voronoi_edge(p, rnd):
    md, _, _ = _voronoi(p, rnd)
    return np.clip(0.5 - md, 0.0, 1.0)      # approximate edge distance (colour bands only)


NS = {k: v for k, v in globals().items() if k.startswith("F_") or k in ("_c", "_where", "_swz", "np")}


def glsl_numbers(v):
    """The numbers of a GLSL literal: 0.5, vec3(1.0, 2.0, 3.0) (not the 3 in `vec3`)."""
    m = re.search(r"\(([^()]*)\)", v)
    inner = m.group(1) if m else v
    return [float(x) for x in re.findall(r"-?\d*\.?\d+(?:e[-+]?\d+)?", inner)]


def split_statements(body):
    """Top-level statements: `...;` or `if (...) { ... }` (braces balanced)."""
    out, cur, depth = [], [], 0
    for ch in body:
        cur.append(ch)
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                out.append("".join(cur).strip())
                cur = []
        elif ch == ";" and depth == 0:
            s = "".join(cur)[:-1].strip()
            if s:
                out.append(s)
            cur = []
    rest = "".join(cur).strip()
    if rest:
        out.append(rest)
    return [s for s in out if s]


class Shader:
    """A generated .gdshader's fragment() as a callable over per-triangle inputs."""

    def __init__(self, path):
        src = open(path, encoding="utf-8").read()
        self.path = path
        self.unshaded = "unshaded" in src.split("render_mode", 1)[1].split(";", 1)[0]
        self.cull_back = "cull_back" in src.split("render_mode", 1)[1].split(";", 1)[0]
        self.blend_add = "blend_add" in src.split("render_mode", 1)[1].split(";", 1)[0]
        self.consts = {}
        for m in re.finditer(r"const\s+(float|vec3)\s+(\w+)\s*=\s*([^;]+);", src):
            nums = glsl_numbers(m.group(3))
            self.consts[m.group(2)] = np.array(nums) if m.group(1) == "vec3" else nums[0]
        self.uniforms = {}
        for m in re.finditer(r"uniform\s+(float|vec2|vec3|vec4)\s+(\w+)(?:\s*:[^=;]*)?(?:\s*=\s*([^;]+))?;", src):
            v = m.group(3)
            if v is None:
                continue
            nums = glsl_numbers(v)
            if m.group(1) == "float":
                self.uniforms[m.group(2)] = nums[0]
            else:
                width = int(m.group(1)[-1])
                self.uniforms[m.group(2)] = np.array(nums * width if len(nums) == 1 else nums)
        body = src.split("void fragment()", 1)[1]
        depth, end = 0, None
        for k, ch in enumerate(body):
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    end = k
                    break
        body = body[body.index("{") + 1:end]
        body = re.sub(r"//[^\n]*", "", body)
        body = body.replace("blender_dir((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz)", "VIEW_B")
        self.lines = []
        for s in split_statements(body):
            self.lines.append(self._compile(s))

    def _compile(self, s):
        m = re.match(r"if\s*\((.*)\)\s*\{\s*discard\s*;?\s*\}$", s, re.S)
        if m:
            return ("discard", compile_expr(m.group(1)))
        m = re.match(r"if\s*\((.*?)\)\s*\{\s*(\w+)\s*([*+/-]?=)\s*(.*?);?\s*\}$", s, re.S)
        if m:
            return ("cond", compile_expr(m.group(1)), m.group(2), m.group(3), compile_expr(m.group(4)))
        m = re.match(r"(?:(?:float|vec2|vec3|vec4|bool|int)\s+)?(\w+)\s*([*+/-]?=)\s*(.*)$", s, re.S)
        if m:
            return ("set", m.group(1), m.group(2), compile_expr(m.group(3)))
        raise SyntaxError(f"{self.path}: can't translate {s!r}")

    def run(self, V, n):
        """V: inputs (each (n,k)). Returns (rgb (n,3), alpha (n,), emission-ish peak (n,))."""
        N_ROWS[0] = n
        SHADER_CONST.clear()
        SHADER_CONST.update({"SUN_L": np.array([0.45059, -0.35046, 0.82107]), "SUN_E": 2.6, "AMB_E": 0.03})
        SHADER_CONST.update(self.consts)
        env = dict(NS)
        for k, v in list(self.consts.items()) + list(self.uniforms.items()):
            if k not in V:
                V[k] = _as(np.tile(np.atleast_1d(v), (n, 1)))
        env["V"] = V
        V.setdefault("ALBEDO", np.zeros((n, 3)))
        V.setdefault("EMISSION", np.zeros((n, 3)))
        V.setdefault("ALPHA", np.ones((n, 1)))
        keep = np.ones((n, 1), dtype=bool)
        for line in self.lines:
            if line[0] == "discard":
                keep &= ~(np.asarray(eval(line[1], env)) > 0.5)
                continue
            if line[0] == "cond":
                _, c, name, op, e = line
                c = np.asarray(eval(c, env)) > 0.5
                val = eval(e, env)
                old = V[name]
                new = {"=": val, "*=": old * val, "+=": old + val, "-=": old - val, "/=": old / val}[op]
                V[name] = np.where(c, new, old)
                continue
            _, name, op, e = line
            val = eval(e, env)
            if op == "=":
                V[name] = _as(val) if not (isinstance(val, np.ndarray) and val.dtype == bool) else val
            else:
                old = V[name]
                V[name] = {"*=": old * val, "+=": old + val, "-=": old - val, "/=": old / val}[op]
        rgb = _as(V["ALBEDO"])[:, :3] + _as(V["EMISSION"])[:, :3]
        a = _as(V.get("ALPHA", np.ones((n, 1))))[:, 0]
        a = np.where(keep[:, 0], a, 0.0)
        return rgb, a


# ====================================================================== effect conversion
class MeshBank:
    def __init__(self, champ):
        self.champ = champ
        self.meshes = []            # (name, positions (m,3), normals (m,3), colours (m,3) linear, indices (k,3))
        self.by_hash = {}
        self.counts = {}
        self.prefix = champ

    def add(self, pos, nrm, col, tri, prefix=None):
        lo, hi = pos.min(axis=0), pos.max(axis=0)
        centre = (lo + hi) / 2
        p = np.round(pos - centre, 5)
        c = np.round(col, 3)
        h = (prefix or self.champ) + hashlib.sha1(p.tobytes() + np.round(nrm, 3).tobytes() + c.tobytes() + tri.astype(np.int32).tobytes()).hexdigest()
        if h not in self.by_hash:
            prefix = prefix or self.champ
            self.counts[prefix] = self.counts.get(prefix, 0) + 1
            name = f"{prefix}{self.counts[prefix]:04d}"
            self.by_hash[h] = name
            self.meshes.append((name, p, nrm, c, tri))
        return self.by_hash[h], centre, hi - lo


def node_names(j):
    return [n.get("name", f"node{i}") for i, n in enumerate(j["nodes"])]


def sample_anim(j, binc, frames, fps):
    """Per node: dict path -> per-frame list (frames entries) for animated channels."""
    out = {}
    for anim in j.get("animations", [])[:1]:
        for ch in anim["channels"]:
            s = anim["samplers"][ch["sampler"]]
            t = accessor(j, binc, s["input"])[:, 0]
            v = accessor(j, binc, s["output"])
            interp = s.get("interpolation", "LINEAR")
            if interp == "CUBICSPLINE":
                v = v[1::3]
            node, path = ch["target"]["node"], ch["target"]["path"]
            vals = []
            for f in range(1, frames + 1):
                tt = (f - 1) / fps
                if tt <= t[0]:
                    vals.append(v[0])
                    continue
                if tt >= t[-1]:
                    vals.append(v[-1])
                    continue
                k = int(np.searchsorted(t, tt) - 1)
                a, b = v[k], v[k + 1]
                u = (tt - t[k]) / max(t[k + 1] - t[k], 1e-9)
                if interp == "STEP":
                    vals.append(a)
                elif path == "rotation":
                    vals.append(slerp(a, b, u))
                else:
                    vals.append(a + (b - a) * u)
            out.setdefault(node, {})[path] = [np.array(x, dtype=float) for x in vals]
    return out


def reduce_keys(vals, tol=KEY_TOL):
    """Linear key reduction: indices (0-based) of frames to keep so linear interpolation reproduces vals."""
    n = len(vals)
    if n <= 2:
        return list(range(n))
    keep = [0]
    a = 0
    for b in range(2, n):
        ok = True
        for k in range(a + 1, b):
            u = (k - a) / (b - a)
            if np.max(np.abs(vals[a] + (vals[b] - vals[a]) * u - vals[k])) > tol:
                ok = False
                break
        if not ok:
            keep.append(b - 1)
            a = b - 1
    keep.append(n - 1)
    return keep


def fmt(x, nd=4):
    s = f"{x:.{nd}f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


LUA_RESERVED = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "if", "in", "local",
                "nil", "not", "or", "repeat", "return", "then", "true", "until", "while", "continue"}


def lua_val(v, nd=4):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float, np.floating, np.integer)):
        return fmt(float(v), nd)
    if isinstance(v, str):
        return json.dumps(v)
    if isinstance(v, dict):
        return "{" + ",".join(f"{k}={lua_val(x, nd)}" if re.match(r"^[A-Za-z_]\w*$", k) and k not in LUA_RESERVED else f"[{json.dumps(k)}]={lua_val(x, nd)}"
                              for k, x in v.items()) + "}"
    if isinstance(v, (list, tuple, np.ndarray)):
        return "{" + ",".join(lua_val(x, nd) for x in v) + "}"
    if v is None:
        return "nil"
    raise TypeError(type(v))


def convert_effect(d, bank, report):
    eid = os.path.basename(d)
    j, binc = read_glb(os.path.join(d, eid + ".glb"))
    meta = json.load(open(os.path.join(d, eid + ".json"), encoding="utf-8"))
    frames, fps = int(meta.get("frames", 1)), float(meta.get("fps", 30))
    names = node_names(j)
    nn = len(j["nodes"])
    parent = [-1] * nn
    for i, n in enumerate(j["nodes"]):
        for c in n.get("children", []):
            parent[c] = i
    rest = []
    for n in j["nodes"]:
        if "matrix" in n:
            m = np.array(n["matrix"]).reshape(4, 4).T
            t = m[:3, 3]
            s = np.linalg.norm(m[:3, :3], axis=0)
            r3 = m[:3, :3] / np.maximum(s, 1e-9)[None, :]
            w = math.sqrt(max(0.0, 1 + r3[0, 0] + r3[1, 1] + r3[2, 2])) / 2
            q = np.array([(r3[2, 1] - r3[1, 2]) / (4 * w), (r3[0, 2] - r3[2, 0]) / (4 * w), (r3[1, 0] - r3[0, 1]) / (4 * w), w]) if w > 1e-6 else np.array([0, 0, 0, 1.0])
            rest.append((t, q, s))
        else:
            rest.append((np.array(n.get("translation", [0, 0, 0]), dtype=float),
                         np.array(n.get("rotation", [0, 0, 0, 1]), dtype=float),
                         np.array(n.get("scale", [1, 1, 1]), dtype=float)))
    anim = sample_anim(j, binc, frames, fps)

    def local_at(i, f):
        t, r, s = rest[i]
        a = anim.get(i, {})
        if "translation" in a:
            t = a["translation"][f - 1]
        if "rotation" in a:
            r = a["rotation"][f - 1]
        if "scale" in a:
            s = a["scale"][f - 1]
        return t, r, s

    def world_at(i, f):
        m = trs_mat(*local_at(i, f))
        p = parent[i]
        while p >= 0:
            m = trs_mat(*local_at(p, f)) @ m
            p = parent[p]
        return m

    tracks = meta.get("tracks", {})

    def prop_at(name, prop, f, default=0.0):
        v = tracks.get(name, {}).get(prop, default)
        if isinstance(v, list):
            return float(v[min(f - 1, len(v) - 1)])
        return float(v)

    mats_meta = meta.get("materials", {})
    shaders = {}
    for mname, info in mats_meta.items():
        p = os.path.join(d, info["shader"])
        if os.path.exists(p):
            try:
                shaders[mname] = Shader(p)
            except SyntaxError as e:
                report.append(f"{eid}: shader {mname}: {e}")
    gltf_mats = [m.get("name", "") for m in j.get("materials", [])]

    out_nodes = []
    order = []

    def visit(i):
        order.append(i)
        for c in j["nodes"][i].get("children", []):
            visit(c)
    for root in j["scenes"][j.get("scene", 0)]["nodes"]:
        visit(root)
    index_of = {i: k + 1 for k, i in enumerate(order)}

    for i in order:
        n = j["nodes"][i]
        name = names[i]
        entry = {"N": name, "P": index_of.get(parent[i], 0)}
        t, r, s = rest[i]
        entry["T"], entry["R"], entry["S"] = list(t), list(r), list(s)
        a = anim.get(i, {})
        for path, key in (("translation", "AT"), ("rotation", "AR"), ("scale", "AS")):
            if path not in a:
                continue
            vals = a[path]
            if all(np.max(np.abs(v - vals[0])) < 1e-5 for v in vals):
                entry[{"translation": "T", "rotation": "R", "scale": "S"}[path]] = list(vals[0])
                continue
            keys = reduce_keys(vals)
            flat = []
            for k in keys:
                flat.append(k + 1)
                flat.extend(float(x) for x in vals[k])
            entry[key] = flat
        props = {}
        for prop, v in tracks.get(name, {}).items():
            if prop not in ("fade", "erode", "reach", "tail", "hide"):
                continue
            if isinstance(v, list):
                arr = [np.array([float(x)]) for x in v]
                if all(abs(x[0] - arr[0][0]) < 1e-4 for x in arr):
                    props[prop] = float(arr[0][0])
                else:
                    keys = reduce_keys(arr, 1e-3)
                    flat = []
                    for k in keys:
                        flat.extend([k + 1, float(arr[k][0])])
                    props[prop] = flat
            else:
                props[prop] = float(v)
        if props:
            entry["Props"] = props
        bb = meta.get("billboards", {}).get(name)
        if bb:
            entry["BB"] = {"n": bb["n"], "l": bb["l"], "ribbon": bool(bb.get("ribbon"))}

        if "mesh" in n:
            parts = []
            # the frame this piece is best seen: least eroded/faded, then largest
            best, best_key = 1, None
            for f in range(1, frames + 1):
                w = world_at(i, f)
                vol = abs(np.linalg.det(w[:3, :3]))
                if vol < 1e-12:
                    continue
                key = (round(max(prop_at(name, "erode", f), prop_at(name, "fade", f)), 3), -vol)
                if best_key is None or key < best_key:
                    best, best_key = f, key
            W = world_at(i, best)
            Wn = np.linalg.inv(W[:3, :3]).T if abs(np.linalg.det(W[:3, :3])) > 1e-12 else np.eye(3)
            groups = {}
            body = eid.endswith("_model")
            for prim in j["meshes"][n["mesh"]]["primitives"]:
                attrs = prim["attributes"]
                pos = accessor(j, binc, attrs["POSITION"])
                nrm = accessor(j, binc, attrs["NORMAL"]) if "NORMAL" in attrs else np.zeros_like(pos)
                uv = accessor(j, binc, attrs["TEXCOORD_0"]) if "TEXCOORD_0" in attrs else np.zeros((len(pos), 2))
                idx = accessor(j, binc, prim["indices"]).astype(np.int64).reshape(-1, 3) if "indices" in prim \
                    else np.arange(len(pos)).reshape(-1, 3)
                mname = gltf_mats[prim["material"]] if "material" in prim else ""
                sh = shaders.get(mname)
                T = len(idx)
                if T == 0:
                    continue
                cpos = pos[idx].mean(axis=1)
                cnrm = nrm[idx].mean(axis=1)
                cuv = uv[idx].mean(axis=1)
                wpos = (W[:3, :3] @ cpos.T).T + W[:3, 3]
                wn = (Wn @ cnrm.T).T
                wn = wn / np.maximum(np.linalg.norm(wn, axis=1, keepdims=True), 1e-9)
                uses_reveal = False
                if sh is not None:
                    V = {
                        "v_obj": F_blender_dir(cpos), "b_pos": F_blender_dir(wpos), "b_nrm": F_blender_dir(wn),
                        "b_obj_loc": np.tile(F_blender_dir(W[None, :3, 3]), (T, 1)),
                        "NORMAL": wn, "VIEW": np.tile(CAM_DIR, (T, 1)), "VIEW_B": np.tile(F_blender_dir(CAM_DIR[None, :]), (T, 1)),
                        "FRONT_FACING": np.ones((T, 1)), "UV": cuv, "fx_frame": _as(np.full(T, float(best))),
                        "fx_opacity": _as(np.ones(T)), "fx_world_scale": _as(np.ones(T)),
                    }
                    lo, hi = pos.min(axis=0), pos.max(axis=0)
                    gmin = F_blender_dir(np.array([[lo[0], lo[1], hi[2]]]))[0]
                    gsize = np.abs(F_blender_dir(np.array([hi - lo]))[0])
                    V["v_gen"] = (V["v_obj"] - gmin) / np.maximum(gsize, 1e-5)
                    V["gen_min"], V["gen_size"] = np.tile(gmin, (T, 1)), np.tile(gsize, (T, 1))
                    for prop, val in sh.uniforms.items():
                        V[prop] = _as(np.tile(np.atleast_1d(val), (T, 1)))
                    for prop in ("boost", "heat", "flow", "len", "seed", "hot", "nodry", "dry"):
                        if prop in tracks.get(name, {}):
                            V[prop] = _as(np.full(T, prop_at(name, prop, best)))
                    V["erode"] = _as(np.zeros(T))
                    V["fade"] = _as(np.zeros(T))
                    V["hide"] = _as(np.zeros(T))
                    V["reach"] = _as(np.full(T, 1.01))
                    V["tail"] = _as(np.full(T, -0.01))
                    try:
                        rgb, alpha = sh.run(V, T)
                    except Exception as e:  # noqa: BLE001
                        report.append(f"{eid}/{name}: shader {mname} failed: {e!r}")
                        rgb, alpha = np.full((T, 3), 0.8), np.ones(T)
                    src = open(sh.path, encoding="utf-8").read()
                    uses_reveal = bool(re.search(r"\b(reach|tail)\b", src.split("void fragment", 1)[1])) and "UV" in src
                    unshaded, ink = sh.unshaded, sh.cull_back
                else:
                    report.append(f"{eid}/{name}: no shader for material {mname!r}")
                    rgb, alpha = np.full((T, 3), 0.8), np.ones(T)
                    unshaded, ink = False, False
                rgb = np.clip(np.nan_to_num(rgb), 0.0, 4.0)
                alpha = np.clip(np.nan_to_num(alpha), 0.0, 1.0)
                aq = np.round(alpha * 8) / 8
                peak = rgb.max(axis=1)
                hot = (peak >= HOT_PEAK) & bool(unshaded)
                slice_of = np.clip((cuv[:, 0] * SLICES).astype(int), 0, SLICES - 1) if uses_reveal else np.full(T, -1)
                for k in range(T):
                    if aq[k] <= 0:
                        continue
                    key = (bool(hot[k]), float(aq[k]), int(slice_of[k]), bool(unshaded))
                    g = groups.setdefault(key, {"P": [], "N": [], "C": [], "F": []})
                    vi = idx[k]
                    base = sum(len(x) for x in g["P"])
                    col = np.clip(rgb[k] / max(peak[k], 1.0), 0.0, 1.0)   # HDR: hue kept, the rest is Neon's job
                    g["P"].append(pos[vi])
                    g["N"].append(nrm[vi])
                    g["C"].append(np.tile(col, (3, 1)))
                    g["F"].append(np.array([[base, base + 1, base + 2]]))
                    if not ink and not body:    # two-sided (bodies are closed shells): a reversed copy
                        g["P"].append(pos[vi])
                        g["N"].append(-nrm[vi])
                        g["C"].append(np.tile(col, (3, 1)))
                        g["F"].append(np.array([[base + 5, base + 4, base + 3]]))
            for key, g in groups.items():
                is_hot, al, sl, unshaded = key
                P = np.concatenate(g["P"])
                mesh_name, centre, size = bank.add(P, np.concatenate(g["N"]), np.concatenate(g["C"]), np.concatenate(g["F"]), bank.prefix)
                part = {"M": mesh_name, "O": list(centre), "Z": list(size), "A": al}
                if is_hot:
                    part["H"] = True
                if not unshaded:
                    part["Lit"] = True
                if sl >= 0:
                    part["L"] = [sl / SLICES, (sl + 1) / SLICES]
                parts.append(part)
            if parts:
                entry["Parts"] = parts
        out_nodes.append(entry)

    probes = meta.get("probes", {})
    return {"Id": eid, "Frames": frames, "Fps": fps, "Events": meta.get("events", {}),
            "Probes": probes or None, "Nodes": out_nodes}


# ====================================================================== writers
def write_glb(bank, path):
    nodes, meshes, accessors, views = [], [], [], []
    blob = bytearray()

    def add_view(data, target):
        while len(blob) % 4:
            blob.append(0)
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(data), "target": target})
        blob.extend(data)
        return len(views) - 1

    for name, P, Nn, C, F in bank.meshes:
        P = P * np.array([-1.0, 1.0, -1.0])      # half turn about Y: Import 3D turns it back
        Nn = Nn * np.array([-1.0, 1.0, -1.0])
        Nn = Nn / np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9)
        Nn[np.linalg.norm(Nn, axis=1) < 0.5] = [0, 1, 0]
        pv = add_view(P.astype("<f4").tobytes(), 34962)
        accessors.append({"bufferView": pv, "componentType": 5126, "count": len(P), "type": "VEC3",
                          "min": [float(x) for x in P.min(axis=0)], "max": [float(x) for x in P.max(axis=0)]})
        pa = len(accessors) - 1
        nv = add_view(Nn.astype("<f4").tobytes(), 34962)
        accessors.append({"bufferView": nv, "componentType": 5126, "count": len(Nn), "type": "VEC3"})
        na = len(accessors) - 1
        # Roblox's importer reads COLOR_0 as sRGB (no linear -> sRGB step, despite the glTF spec): encode it here
        Cl = np.clip(C, 0.0, 1.0)
        Cs = np.where(Cl <= 0.0031308, Cl * 12.92, 1.055 * np.power(Cl, 1 / 2.4) - 0.055)
        C4 = np.concatenate([Cs, np.ones((len(Cs), 1))], axis=1)
        cv = add_view(C4.astype("<f4").tobytes(), 34962)
        accessors.append({"bufferView": cv, "componentType": 5126, "count": len(C4), "type": "VEC4"})
        ca = len(accessors) - 1
        iv = add_view(F.astype("<u4").reshape(-1).tobytes(), 34963)
        accessors.append({"bufferView": iv, "componentType": 5125, "count": int(F.size), "type": "SCALAR"})
        ia = len(accessors) - 1
        meshes.append({"name": name, "primitives": [{"attributes": {"POSITION": pa, "NORMAL": na, "COLOR_0": ca}, "indices": ia}]})
        nodes.append({"name": name, "mesh": len(meshes) - 1})
    while len(blob) % 4:
        blob.append(0)
    gj = {"asset": {"version": "2.0", "generator": "pantheon toon_to_roblox.py"}, "scene": 0,
          "scenes": [{"nodes": list(range(len(nodes)))}], "nodes": nodes, "meshes": meshes,
          "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}]}
    js = json.dumps(gj, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    out = bytearray(b"glTF") + struct.pack("<II", 2, 12 + 8 + len(js) + 8 + len(blob))
    out += struct.pack("<I", len(js)) + b"JSON" + js
    out += struct.pack("<I", len(blob)) + b"BIN\x00" + bytes(blob)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    open(path, "wb").write(out)


HEADER = "-- Generated by roblox/tools/toon_to_roblox.py from pantheon/assets/vfx/{eid} -- do not edit.\n"


def write_effect(effect, out_dir):
    eid = effect["Id"]
    body = "return " + lua_val({k: v for k, v in effect.items() if v is not None}) + "\n"
    text = HEADER.format(eid=eid) + body
    open(os.path.join(out_dir, eid + ".lua"), "w", encoding="utf-8", newline="\n").write(text)
    return len(text)


def main(vfx_dir, out_glb, jobs):
    """jobs: (glob pattern under vfx_dir, mesh name prefix, Luau output dir)."""
    bank = MeshBank("Toon")
    report = []
    sizes = {}
    for pattern, prefix, out_dir in jobs:
        bank.prefix = prefix
        os.makedirs(out_dir, exist_ok=True)
        for d in sorted(glob.glob(os.path.join(vfx_dir, pattern))):
            if not os.path.isdir(d):
                continue
            effect = convert_effect(d, bank, report)
            sizes[effect["Id"]] = write_effect(effect, out_dir)
    write_glb(bank, out_glb)
    tris = sum(len(m[4]) for m in bank.meshes)
    biggest = max((len(m[4]), m[0]) for m in bank.meshes) if bank.meshes else (0, "")
    print(f"{len(sizes)} effects, {len(bank.meshes)} unique meshes, {tris} triangles (largest {biggest[1]}: "
          f"{biggest[0]}) -> {out_glb}")
    for k, v in sorted(sizes.items(), key=lambda kv: -kv[1])[:5]:
        print(f"  {k}: {v // 1024} KB of Luau")
    for r in report:
        print("  !", r)


if __name__ == "__main__":
    # toon_to_roblox.py <vfx dir> <out.glb> <glob>=<MeshPrefix>=<lua dir> [...]
    main(sys.argv[1], sys.argv[2], [tuple(a.split("=", 2)) for a in sys.argv[3:]])
