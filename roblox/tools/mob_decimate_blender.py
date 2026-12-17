"""Blender pre-pass for mob_to_roblox.py: decimates one skinned Myth mob and rebuilds its ink hull.

    blender -b --factory-startup -P roblox/tools/mob_decimate_blender.py -- <job.json>

job.json (written by mob_to_roblox.py):
    {"glb": ..., "out": <tris.json>, "drop": [materials], "ink": [materials], "hull": [materials that get an ink
     hull], "protect": {material: target triangles}, "budget": 7000, "ink_t": hull thickness (metres)}

What it does, in Blender's own data (the armature is never touched: mob_to_roblox.py takes the skeleton and the
clips straight from the source glb, so nothing about bone axes can drift):
  1. imports the glb; the skinned mesh's vertices are its rest pose in scene space (Myth's mobs export their
     inverse bind matrices as the exact inverse of the joints' rest world transforms -- checked by mob_to_roblox);
  2. deletes the faces of the dropped materials (translucent shadow blobs / glow shells, Roblox can't blend them
     in a single opaque skinned mesh) and of the old inverted-hull ink (it would not survive the decimation: the
     hull sits ~1 cm off the body and the two would cut through each other once both are simplified);
  3. welds coincident vertices; the faces (eyes, teeth, mouths, letters) are split off per material and
     Collapse-decimated each to its own target so they stay readable, the rest of the body takes what's left;
  4. rebuilds the ink as a fresh inverted hull of the decimated surface (the faces of `hull` materials pushed
     out along the smooth vertex normals by ink_t, winding reversed, so with back-face culling only its far
     side draws -- the outline), keeping the skin weights (vertex groups copy over);
  5. the ratio is searched so body + hull <= budget triangles;
  6. writes every triangle: material, corner positions / normals / UVs (glTF axes: x, z, -y of Blender's) and
     each corner's vertex weights by bone name.
"""
import json
import math
import sys

import bmesh
import bpy

argv = sys.argv[sys.argv.index("--") + 1:]
job = json.load(open(argv[0], encoding="utf-8"))
INK = "__INK__"

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=job["glb"])

mesh_obs = [o for o in bpy.context.scene.objects if o.type == "MESH" and any(m.type == "ARMATURE" for m in o.modifiers)]
if not mesh_obs:
    mesh_obs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
obj = max(mesh_obs, key=lambda o: len(o.data.polygons))
for m in list(obj.modifiers):
    obj.modifiers.remove(m)
# bake the object's own transform so vertex coordinates are scene-space
world = obj.matrix_world.copy()
obj.parent = None
obj.matrix_world = world
bpy.context.view_layer.objects.active = obj
for o in bpy.context.scene.objects:
    o.select_set(o == obj)
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

me = obj.data
mat_names = [m.name if m else "" for m in me.materials]
drop = set(job["drop"]) | set(job["ink"])
hull = set(job["hull"])
protect = job.get("protect", {})

src_count = {}
for p in me.polygons:
    src_count[mat_names[p.material_index]] = src_count.get(mat_names[p.material_index], 0) + len(p.vertices) - 2

bm = bmesh.new()
bm.from_mesh(me)
# optional (job "drop_near": [[mat, ref_mat, pad metres], ...]): also drop the faces of `mat` inside the bounds of
# `ref_mat` (grown by pad), measured before `ref_mat` itself is dropped -- the golem's carved letter grooves
# (GOL_Cavity on the forehead tablet, around the GOL_Letter strokes) without the cavity faces elsewhere
near_kill = set()
for mat, ref, pad in job.get("drop_near", []):
    if mat not in mat_names or ref not in mat_names:
        continue
    ri, mi = mat_names.index(ref), mat_names.index(mat)
    cs = [f.calc_center_median() for f in bm.faces if f.material_index == ri]
    if not cs:
        continue
    lo = [min(c[i] for c in cs) - pad for i in range(3)]
    hi = [max(c[i] for c in cs) + pad for i in range(3)]
    for f in bm.faces:
        if f.material_index == mi:
            c = f.calc_center_median()
            if all(lo[i] <= c[i] <= hi[i] for i in range(3)):
                near_kill.add(f)
    print(f"[mob_decimate] drop_near {mat} around {ref}: {sum(1 for f in near_kill if f.material_index == mi)} faces")
bmesh.ops.delete(bm, geom=[f for f in bm.faces if mat_names[f.material_index] in drop or f in near_kill],
                 context="FACES")
bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
bmesh.ops.triangulate(bm, faces=bm.faces[:])
# optional (job "min_island", metres; default 0 = off): delete every connected piece whose bounding box is smaller
# than this. Collapse can't take a closed piece below ~4 triangles, so a mob built of thousands of separate little
# bones / skulls (Gashadokuro: 3900 pieces) can't fit the budget: it ends at the 0.02 floor, every piece a shard.
min_island = float(job.get("min_island", 0.0))
src_bounds = None
if min_island > 0:
    # the uncut bounds (glTF axes) for mob_to_roblox's coordinate check: culling moves the decimated mesh's own
    gl = [(v.co.x, v.co.z, -v.co.y) for v in bm.verts]
    src_bounds = [[min(c[i] for c in gl) for i in range(3)], [max(c[i] for c in gl) for i in range(3)]]
    # ... except pieces mostly weighted to an "island_keep" bone (Gashadokuro's tail: small vertebrae, the only
    # geometry on its bones -- culled, the bones would drop out of the kit)
    keep_g = {obj.vertex_groups[n].index for n in job.get("island_keep", []) if n in obj.vertex_groups}
    dl = bm.verts.layers.deform.active
    seen, kill, n_isl = set(), [], 0
    for f in bm.faces:
        if f in seen:
            continue
        stack, piece = [f], []
        seen.add(f)
        while stack:
            g = stack.pop()
            piece.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h not in seen:
                        seen.add(h)
                        stack.append(h)
        cs = [v.co for g in piece for v in g.verts]
        ext = max(max(c[i] for c in cs) - min(c[i] for c in cs) for i in range(3))
        n_isl += 1
        if ext < min_island:
            if keep_g and dl is not None:
                w = {}
                for v in {v for g in piece for v in g.verts}:
                    for gi, wt in v[dl].items():
                        w[gi] = w.get(gi, 0.0) + wt
                if w and max(w, key=w.get) in keep_g:
                    continue
            kill.extend(piece)
    print(f"[mob_decimate] min_island {min_island}: {n_isl} pieces, {len(kill)} faces culled")
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
bm.to_mesh(me)
bm.free()
me.update()

# the faces (protected materials) are split off and decimated each to its own target, so tiny pieces (eye
# highlights: next to no quadric error) can't vanish and big flat ones (the golem's letters) can't hog the budget
def split_material(src, mat):
    """Moves the faces of `mat` from object `src` into a new object (vertex groups kept); None if it has none."""
    idx = mat_names.index(mat)
    if not any(p.material_index == idx for p in src.data.polygons):
        return None
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = src
    src.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in src.data.polygons:
        p.select = p.material_index == idx
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.separate(type="SELECTED")
    bpy.ops.object.mode_set(mode="OBJECT")
    new = [o for o in bpy.context.selected_objects if o != src]
    return new[0] if new else None


def decimate_to(o, target):
    n = sum(len(p.vertices) - 2 for p in o.data.polygons)
    if n <= target:
        return n
    m = o.modifiers.new("dec", "DECIMATE")
    m.decimate_type = "COLLAPSE"
    m.use_collapse_triangulate = True
    m.ratio = max(target / n, 0.01)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.modifier_apply(modifier="dec")
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


pieces = []
reserved = 0
for mat, target in protect.items():
    if mat not in mat_names:
        continue
    o = split_material(obj, mat)
    if o is None:
        continue
    got = decimate_to(o, int(target))
    reserved += got * (2 if mat in hull else 1)
    pieces.append(o)

dec = obj.modifiers.new("dec", "DECIMATE")
dec.decimate_type = "COLLAPSE"
dec.use_collapse_triangulate = True


def evaluated_counts(ratio):
    dec.ratio = ratio
    dg = bpy.context.evaluated_depsgraph_get()
    ev = obj.evaluated_get(dg)
    m = ev.to_mesh()
    body = 0
    hull_t = 0
    for p in m.polygons:
        t = len(p.vertices) - 2
        body += t
        if mat_names[p.material_index] in hull:
            hull_t += t
    ev.to_mesh_clear()
    return body, hull_t


budget = int(job["budget"]) - reserved
body0, hull0 = evaluated_counts(1.0)
lo, hi = 0.0, 1.0
best = None
if body0 + hull0 <= budget:
    best = 1.0
else:
    for _ in range(18):
        mid = (lo + hi) / 2
        b, h = evaluated_counts(mid)
        if b + h <= budget:
            lo, best = mid, mid
        else:
            hi = mid
if best is None:
    # no ratio fits (too many separate pieces, or the protected faces took it all): the 0.02 floor overshoots the
    # budget and shreds the mesh into slivers -- say so (see "min_island")
    print(f"[mob_decimate] WARNING: budget {budget} unreachable (body {body0} + hull {hull0} at ratio 1), "
          f"falling back to ratio 0.02")
best = best if best is not None else 0.02
dec.ratio = best
bpy.context.view_layer.objects.active = obj
bpy.ops.object.modifier_apply(modifier="dec")
if pieces:
    bpy.ops.object.select_all(action="DESELECT")
    for o in pieces:
        o.select_set(True)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.join()
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
    bm.to_mesh(obj.data)
    bm.free()

# smooth normals with sharp creases (what Roblox lights with)
me = obj.data
for p in me.polygons:
    p.use_smooth = True
try:
    me.set_sharp_from_angle(angle=math.radians(float(job.get("crease_deg", 55))))
except Exception:  # noqa: BLE001  (older API)
    pass

# ---- the new ink hull: hull-material faces pushed out along the welded smooth normals, winding reversed
me.materials.append(bpy.data.materials.new(INK))
ink_index = len(me.materials) - 1
t = float(job["ink_t"])
bm = bmesh.new()
bm.from_mesh(me)
bm.verts.ensure_lookup_table()
src_faces = [f for f in bm.faces if mat_names[f.material_index] in hull] if hull else []
if src_faces:
    dup = bmesh.ops.duplicate(bm, geom=src_faces)
    new_faces = [g for g in dup["geom"] if isinstance(g, bmesh.types.BMFace)]
    new_verts = [g for g in dup["geom"] if isinstance(g, bmesh.types.BMVert)]
    # normals of the hull from its own (welded) surface, area-weighted
    for f in new_faces:
        f.material_index = ink_index
    bm.normal_update()
    offs = {}
    for v in new_verts:
        n = v.normal
        if n.length < 1e-6:
            continue
        offs[v] = n.normalized() * t
    for v, d in offs.items():
        v.co += d
    bmesh.ops.reverse_faces(bm, faces=new_faces)
bm.to_mesh(me)
bm.free()
me.update()

# ---- write the triangles
me = obj.data
me.calc_loop_triangles()
groups = {g.index: g.name for g in obj.vertex_groups}
uv = me.uv_layers.active.data if me.uv_layers.active else None
try:
    cn = me.corner_normals
    corner_normal = lambda li: cn[li].vector  # noqa: E731
except AttributeError:
    me.calc_normals_split()
    corner_normal = lambda li: me.loops[li].normal  # noqa: E731
names = [m.name if m else "" for m in me.materials]

verts = []
vmap = {}
for v in me.vertices:
    ws = sorted(((g.weight, groups[g.group]) for g in v.groups if g.weight > 1e-4 and g.group in groups), reverse=True)
    verts.append([[round(w, 5), b] for w, b in ws[:8]])

tris = []
for lt in me.loop_triangles:
    corners = []
    for li, vi in zip(lt.loops, lt.vertices):
        co = me.vertices[vi].co
        n = corner_normal(li)
        u = uv[li].uv if uv else (0.0, 0.0)
        # Blender (x, y, z) -> glTF (x, z, -y); glTF UV v is flipped
        corners.append([round(co.x, 6), round(co.z, 6), round(-co.y, 6), round(n.x, 4), round(n.z, 4), round(-n.y, 4),
                        round(u[0], 5), round(1.0 - u[1], 5), vi])
    tris.append([names[lt.material_index], corners])

out = {"ratio": best, "source_tris": src_count, "tris": tris, "verts": verts}
if src_bounds is not None:
    out["src_bounds"] = src_bounds
json.dump(out, open(job["out"], "w", encoding="utf-8"), separators=(",", ":"))
print(f"[mob_decimate] {job['glb']}: ratio {best:.4f}, {len(tris)} triangles")
