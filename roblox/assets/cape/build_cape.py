# Builds the skinned cloth cape for Pantheon Online (CosmeticFx capes) and exports cloth_cape.glb.
#   blender -b --factory-startup -P build_cape.py
# A tapered sheet (1 stud = 1 m) hung from its top edge: NX x NY quads, two-sided (front and back faces are separate
# so the inside shows when it swings). The border column on each side and the bottom row are a separate mesh,
# CapeTrim, so the game can colour or light the trim on its own. Both meshes are skinned to one armature: a Root
# bone at the top centre and a BX x BY grid of bones B_<row>_<col> (row 0 = top edge, col 0 = the cape's left).
# Each vertex is weighted bilinearly to the 4 bones around it, so the game moves the bones (a small cloth sim) and
# the 1k-triangle sheet follows smoothly. Sheet axes in Blender: X across, Z up (top edge at Z=0), cloth faces -Y.
import bpy, math, os
from mathutils import Vector

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cloth_cape.glb")
NX, NY = 12, 22          # quads across / down
BX, BY = 7, 9            # bones across / down
TOP_W, HEM_W, LENGTH = 1.25, 2.2, 3.45

bpy.ops.wm.read_factory_settings(use_empty=True)

def width(v):
    return TOP_W + (HEM_W - TOP_W) * v

def sheet_pos(u, v, pleat=True):
    x = (u - 0.5) * width(v)
    z = -v * LENGTH
    # soft folds that deepen towards the hem (the sim keeps them, since they ride on the bones' frames)
    y = (0.012 + 0.07 * v) * math.sin(u * math.pi * 2 * 3) if pleat else 0.0
    return Vector((x, y, z))

# armature
arm_data = bpy.data.armatures.new("CapeRig")
arm = bpy.data.objects.new("CapeRig", arm_data)
bpy.context.scene.collection.objects.link(arm)
bpy.context.view_layer.objects.active = arm
bpy.ops.object.mode_set(mode="EDIT")
root = arm_data.edit_bones.new("Root")
root.head = Vector((0, 0, 0)); root.tail = Vector((0, 0, 0.2))
bone_names = {}
for r in range(BY):
    for c in range(BX):
        name = f"B_{r}_{c}"
        b = arm_data.edit_bones.new(name)
        p = sheet_pos(c / (BX - 1), r / (BY - 1), pleat=False)
        b.head = p; b.tail = p + Vector((0, 0, -0.15))
        b.parent = root
        b.use_connect = False
        bone_names[(r, c)] = name
bpy.ops.object.mode_set(mode="OBJECT")

def weights(u, v):
    fx = u * (BX - 1); fy = v * (BY - 1)
    c0 = min(int(fx), BX - 2); r0 = min(int(fy), BY - 2)
    tx = fx - c0; ty = fy - r0
    out = []
    for (r, c, w) in ((r0, c0, (1 - tx) * (1 - ty)), (r0, c0 + 1, tx * (1 - ty)), (r0 + 1, c0, (1 - tx) * ty), (r0 + 1, c0 + 1, tx * ty)):
        if w > 1e-5:
            out.append((bone_names[(r, c)], w))
    return out

def is_trim(i, j):
    return i == 0 or i == NX - 1 or j == NY - 1

def build(name, want_trim):
    verts, faces, vuv = [], [], []
    index = {}
    def vert(i, j, side):
        key = (i, j, side)
        if key not in index:
            u, v = i / NX, j / NY
            index[key] = len(verts)
            verts.append(sheet_pos(u, v)); vuv.append((u, v))
        return index[key]
    for j in range(NY):
        for i in range(NX):
            if is_trim(i, j) != want_trim:
                continue
            for side in (0, 1):
                a, b = vert(i, j, side), vert(i + 1, j, side)
                c, d = vert(i + 1, j + 1, side), vert(i, j + 1, side)
                # front faces -Y (outward, away from the hero's back); the back copy is wound the other way
                faces.append((a, d, c, b) if side == 0 else (a, b, c, d))
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(p) for p in verts], [], faces)
    me.update()
    uvl = me.uv_layers.new(name="UVMap")
    for poly in me.polygons:
        for li in poly.loop_indices:
            u, v = vuv[me.loops[li].vertex_index]
            uvl.data[li].uv = (u, 1 - v)
    for poly in me.polygons:
        poly.use_smooth = True
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    groups = {}
    for (u, v), vi in zip(vuv, range(len(verts))):
        for bname, w in weights(u, v):
            g = groups.get(bname) or ob.vertex_groups.new(name=bname)
            groups[bname] = g
            g.add([vi], w, "REPLACE")
    mod = ob.modifiers.new("Armature", "ARMATURE")
    mod.object = arm
    ob.parent = arm
    mat = bpy.data.materials.new(name + "Mat")
    me.materials.append(mat)
    return ob, len(me.polygons)

cloth, nc = build("CapeCloth", False)
trim, nt = build("CapeTrim", True)
print("quads", nc, nt, "tris", 2 * (nc + nt))

bpy.ops.object.select_all(action="SELECT")
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", use_selection=True, export_skins=True,
    export_yup=True, export_apply=False, export_animations=False, export_def_bones=False)
print("wrote", OUT)
