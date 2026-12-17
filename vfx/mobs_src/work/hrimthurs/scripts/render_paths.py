"""Motion-path sheets: traces the left hand, right hand, held-dagger tip and head over a whole clip as tubes with a
bead on every frame (bead spacing = timing: bunched beads = ease / hold, gaps = fast), rendered from the side and
from the game camera. One PNG per clip: render/paths_<Clip>.png  [side | game view].

  blender -b dokkalfr_toon.blend -P scripts/render_paths.py -- <out_dir> [Clip,...]
"""
import math
import os
import sys
import tempfile

import bmesh
import bpy
import numpy as np
import OpenImageIO as oiio
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out_dir = argv[0] if argv else os.path.join(os.path.dirname(bpy.data.filepath), "render")
only = argv[1].split(",") if len(argv) > 1 else None
PFX = "DKA"
CLIPS = {"Idle": (1, 73, 40), "Roam": (1, 97, 25), "Move": (1, 21, 6), "Attack": (1, 40, 14), "Death": (1, 70, 20)}   # first, last, display frame
TRACKS = [("hand_L", (0.08, 0.275, 0.93), (0.25, 0.85, 1.0)), ("hand_R", (0.08, -0.275, 0.93), (1.0, 0.75, 0.2)),
          ("dagger", (0.07 - 0.13 * 0.25, -0.29 - 0.09 * 0.25, 0.93 + 0.25), (1.0, 0.3, 0.3)), ("head", (0.12, 0.0, 1.74), (0.4, 1.0, 0.45))]
HEADS = {}
scene = bpy.context.scene
W, H = 760, 560
scene.render.resolution_x, scene.render.resolution_y = W, H
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGB"
scene.render.use_stamp = False
cam = scene.camera
lcs = bpy.context.view_layer.layer_collection.children
tmp = tempfile.mkdtemp()
os.makedirs(out_dir, exist_ok=True)


def emit_mat(name, col):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    e = nt.nodes.new("ShaderNodeEmission")
    e.inputs["Color"].default_value = (*col, 1)
    e.inputs["Strength"].default_value = 1.0
    o = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(e.outputs[0], o.inputs[0])
    return m


for clip, (f0, f1, fshow) in CLIPS.items():
    if only and clip not in only:
        continue
    arm = bpy.data.objects[f"{PFX}_{clip}_Rig"]
    coll = bpy.data.collections[f"{PFX}_{clip}"]
    for lc in lcs:
        if lc.name.startswith(PFX + "_") and lc.name not in (f"{PFX}_{clip}", f"{PFX}_Stage"):
            lc.exclude = True
        elif lc.name == f"{PFX}_{clip}":
            lc.exclude = False
    rest = {b.name: b.head_local.copy() for b in arm.data.bones}
    paths = {t[0]: [] for t in TRACKS}
    for f in range(f0, f1 + 1):
        scene.frame_set(f)
        for bn, co, _ in TRACKS:
            pb = arm.pose.bones[bn]
            paths[bn].append(arm.matrix_world @ pb.matrix @ (Vector(co) - rest[bn]))
    made = []
    for bn, co, col in TRACKS:
        pts = paths[bn]
        cu = bpy.data.curves.new(f"PATH_{clip}_{bn}", "CURVE")
        cu.dimensions = "3D"
        cu.bevel_depth = 0.006
        sp = cu.splines.new("POLY")
        sp.points.add(len(pts) - 1)
        for i, p in enumerate(pts):
            sp.points[i].co = (*p, 1)
        ob = bpy.data.objects.new(cu.name, cu)
        m = emit_mat(f"PATHM_{clip}_{bn}", col)
        cu.materials.append(m)
        coll.objects.link(ob)
        made.append(ob)
        bm = bmesh.new()
        for i, p in enumerate(pts):
            r = 0.016 if i % 5 else 0.026          # every 5th frame a bigger bead
            bmesh.ops.create_icosphere(bm, subdivisions=1, radius=r, matrix=Matrix.Translation(p))
        me = bpy.data.meshes.new(f"BEADS_{clip}_{bn}")
        bm.to_mesh(me)
        bm.free()
        me.materials.append(m)
        bo = bpy.data.objects.new(me.name, me)
        coll.objects.link(bo)
        made.append(bo)
    scene.frame_set(fshow)
    allp = [p for v in paths.values() for p in v]
    c = sum(allp, Vector()) / len(allp)
    ext = max(max(abs(p.x - c.x), abs(p.y - c.y), abs(p.z - c.z)) for p in allp)
    yaw = arm.rotation_euler.z
    side = Matrix.Rotation(yaw, 3, "Z") @ Vector((0, -1, 0))        # the mob's right side
    tiles = []
    for view in ("side", "game"):
        cam.data.ortho_scale = max(2.4, ext * 2.6)
        if view == "side":
            cam.location = c + side * 60
            cam.rotation_euler = (-side).to_track_quat("-Z", "Y").to_euler()
        else:
            tc = Vector((0, -0.6427876, 0.7660444))
            cam.location = c + tc * 120
            cam.rotation_euler = (math.radians(40), 0, 0)
        scene.render.filepath = os.path.join(tmp, f"{clip}_{view}.png")
        bpy.ops.render.render(write_still=True)
        tiles.append(np.asarray(oiio.ImageBuf(scene.render.filepath).get_pixels(oiio.UINT8))[..., :3])
    sheet = np.concatenate(tiles, axis=1)
    path = os.path.join(out_dir, f"paths_{clip}.png")
    buf = oiio.ImageBuf(oiio.ImageSpec(sheet.shape[1], sheet.shape[0], 3, oiio.UINT8))
    buf.set_pixels(oiio.ROI(), sheet)
    buf.write(path)
    print("paths", path, "frames", f0, f1, "shown at", fshow)
    for ob in made:
        bpy.data.objects.remove(ob, do_unlink=True)
