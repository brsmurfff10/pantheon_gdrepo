"""debug: side-view sheet of a station (camera perpendicular to the mob's facing).
blender -b cerberus_whelp_extra.blend -P scripts/side.py -- <Station> <out.png> f,f,f..."""
import bpy, sys, os, math, tempfile, json
import numpy as np, OpenImageIO as oiio
from mathutils import Vector, Euler
a = sys.argv[sys.argv.index("--") + 1:]
st, out, frames = a[0], a[1], [int(x) for x in a[2].split(",")]
sc = bpy.context.scene
lcs = bpy.context.view_layer.layer_collection.children
for lc in lcs:
    if lc.name.startswith("CER_") and lc.name != "CER_Stage":
        lc.exclude = lc.name != "CER_" + st
rig = bpy.data.objects["CER_%s_Rig" % st]
yaw = rig.rotation_euler.z
cam = sc.camera
cam.data.ortho_scale = 2.6
side = Vector((math.sin(yaw), -math.cos(yaw), 0))   # rig's -Y in world (its right side)
look = rig.location + Vector((0, 0, 0.55))
cam.location = look + side * 50 + Vector((0, 0, 4))
cam.rotation_euler = (look - cam.location).to_track_quat("-Z", "Y").to_euler()
W, H = 480, 270
sc.render.resolution_x, sc.render.resolution_y = W, H
tmp = tempfile.mkdtemp(); tiles = []
for f in frames:
    sc.frame_set(f); sc.render.filepath = os.path.join(tmp, "%03d.png" % f)
    bpy.ops.render.render(write_still=True)
    tiles.append(np.asarray(oiio.ImageBuf(sc.render.filepath).get_pixels(oiio.UINT8))[..., :3])
cols = 4; rows = -(-len(tiles) // cols)
sheet = np.zeros((rows * H, cols * W, 3), np.uint8)
for k, t in enumerate(tiles):
    r, c = divmod(k, cols); sheet[r*H:(r+1)*H, c*W:(c+1)*W] = t[:H, :W]
buf = oiio.ImageBuf(oiio.ImageSpec(sheet.shape[1], sheet.shape[0], 3, oiio.UINT8)); buf.set_pixels(oiio.ROI(), sheet); buf.write(out)
