"""Shared helpers for the stylized (toon) effect build scripts.

Import from a build script run inside Blender:
    import sys; sys.path.insert(0, r"...\\vfx\\shared")
    import toon_nodes as tn
    importlib.reload(tn)  # when iterating

Conventions every toon material follows:
  - Emission-only color (unlit look) computed from a cel-banded tone value:
    Shader-to-RGB diffuse light + a "puffiness" term (bright where the surface
    faces the camera), quantized through a CONSTANT color ramp.
  - Hard alpha only (noise-threshold erosion), DITHERED render method.
  - Per-object custom property "erode" (0 solid .. 1 gone), read through an
    Attribute (Object) node and keyframed per object.
  - Ink outlines = inverted hull (Solidify, flipped normals, backface-culled
    ink material in slot 2) -- see add_ink().
"""
import bpy


# ------------------------------------------------------------------ nodes
def math_node(nt, op, a, b=None):
    m = nt.nodes.new("ShaderNodeMath")
    m.operation = op
    for i, src in enumerate((a, b)):
        if src is None:
            continue
        if isinstance(src, bpy.types.NodeSocket):
            nt.links.new(src, m.inputs[i])
        else:
            m.inputs[i].default_value = src
    return m.outputs[0]


def mix_rgb(nt, fac, a, b):
    m = nt.nodes.new("ShaderNodeMix")
    m.data_type = "RGBA"
    fac_in = next(s for s in m.inputs if s.name == "Factor" and s.type == "VALUE")
    a_in = next(s for s in m.inputs if s.name == "A" and s.type == "RGBA")
    b_in = next(s for s in m.inputs if s.name == "B" and s.type == "RGBA")
    for sock, src in ((fac_in, fac), (a_in, a), (b_in, b)):
        if isinstance(src, bpy.types.NodeSocket):
            nt.links.new(src, sock)
        elif isinstance(src, (int, float)):
            sock.default_value = src
        else:
            sock.default_value = src if len(src) == 4 else (*src, 1.0)
    return next(s for s in m.outputs if s.name == "Result" and s.type == "RGBA")


def ramp3(nt, fac, cols, stops=(0.0, 0.33, 0.62)):
    """3-band CONSTANT ramp: the core of the cel look."""
    r = nt.nodes.new("ShaderNodeValToRGB")
    r.color_ramp.interpolation = "CONSTANT"
    els = r.color_ramp.elements
    els[0].position, els[0].color = stops[0], (*cols[0], 1)
    els[1].position, els[1].color = stops[1], (*cols[1], 1)
    e = els.new(stops[2])
    e.color = (*cols[2], 1)
    nt.links.new(fac, r.inputs["Fac"])
    return r.outputs["Color"]


def object_attr(nt, name):
    a = nt.nodes.new("ShaderNodeAttribute")
    a.attribute_type = "OBJECT"
    a.attribute_name = name
    return a.outputs["Fac"]


def noise(nt, vector, scale, detail=1.5, w=None):
    n = nt.nodes.new("ShaderNodeTexNoise")
    n.noise_dimensions = "4D" if w is not None else "3D"
    n.inputs["Scale"].default_value = scale
    n.inputs["Detail"].default_value = detail
    n.inputs["Roughness"].default_value = 0.5
    nt.links.new(vector, n.inputs["Vector"])
    if w is not None:
        if isinstance(w, bpy.types.NodeSocket):
            nt.links.new(w, n.inputs["W"])
        else:
            n.inputs["W"].default_value = w
    return n.outputs["Fac"]


def remap(nt, value, from_min, from_max, to_min=0.0, to_max=1.0):
    m = nt.nodes.new("ShaderNodeMapRange")
    m.inputs["From Min"].default_value = from_min
    m.inputs["From Max"].default_value = from_max
    m.inputs["To Min"].default_value = to_min
    m.inputs["To Max"].default_value = to_max
    nt.links.new(value, m.inputs["Value"])
    return m.outputs["Result"]


def cel_tone(nt, facing_weight=0.55, light_weight=0.55, bias=-0.12):
    """Tone value 0..1-ish: diffuse light (Shader to RGB) + camera-facing puffiness."""
    diff = nt.nodes.new("ShaderNodeBsdfDiffuse")
    s2r = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diff.outputs[0], s2r.inputs[0])
    bw = nt.nodes.new("ShaderNodeRGBToBW")
    nt.links.new(s2r.outputs["Color"], bw.inputs[0])
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.5
    center = math_node(nt, "SUBTRACT", 1.0, lw.outputs["Facing"])
    tone = math_node(nt, "ADD", math_node(nt, "MULTIPLY", bw.outputs[0], light_weight),
                     math_node(nt, "MULTIPLY", center, facing_weight))
    return math_node(nt, "ADD", tone, bias)


def finish(nt, color, alpha, strength=1.0):
    """Emission color + hard alpha -> material output."""
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(color, em.inputs["Color"])
    if isinstance(strength, bpy.types.NodeSocket):
        nt.links.new(strength, em.inputs["Strength"])
    else:
        em.inputs["Strength"].default_value = strength
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    if isinstance(alpha, bpy.types.NodeSocket):
        nt.links.new(alpha, mix.inputs["Fac"])
    else:
        mix.inputs["Fac"].default_value = alpha
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])


def new_material(name, ink=False):
    old = bpy.data.materials.get(name)
    if old:
        bpy.data.materials.remove(old)
    mat = bpy.data.materials.new(name)
    mat.use_backface_culling = ink
    try:
        mat.surface_render_method = "DITHERED"
    except AttributeError:
        pass
    mat.node_tree.nodes.clear()
    return mat


def const_color(nt, rgb):
    n = nt.nodes.new("ShaderNodeRGB")
    n.outputs[0].default_value = (*rgb, 1)
    return n.outputs[0]


def flat_material(name, color, strength=1.0):
    mat = new_material(name)
    finish(mat.node_tree, const_color(mat.node_tree, color), 1.0, strength)
    return mat


def loop_time(nt, loop_frames):
    """Value socket = frame / loop_frames (driver; simple expression, no auto-run needed)."""
    v = nt.nodes.new("ShaderNodeValue")
    fc = v.outputs[0].driver_add("default_value")
    fc.driver.type = "SCRIPTED"
    fc.driver.expression = f"frame / {float(loop_frames)}"
    return v.outputs[0]


# ------------------------------------------------------------------ objects
def add_ink(ob, ink_mat, thickness):
    ob.data.materials.append(ink_mat)
    sol = ob.modifiers.new("Ink", "SOLIDIFY")
    sol.thickness = thickness
    sol.offset = 1.0
    sol.use_flip_normals = True
    sol.use_rim = False
    sol.material_offset = len(ob.data.materials) - 1
    return sol


def fcurves(ob):
    ad = ob.animation_data
    if not ad or not ad.action:
        return []
    act = ad.action
    if hasattr(act, "fcurves"):
        return list(act.fcurves)
    out = []  # slotted actions (Blender 4.4+)
    for layer in act.layers:
        for strip in layer.strips:
            for bag in strip.channelbags:
                out.extend(bag.fcurves)
    return out


def set_interp(ob, frame, interp, easing=None):
    for fc in fcurves(ob):
        for kp in fc.keyframe_points:
            if abs(kp.co.x - frame) < 0.01:
                kp.interpolation = interp
                if easing:
                    kp.easing = easing


def key(ob, frame, loc=None, scale=None, rot=None, **props):
    if loc is not None:
        ob.location = loc
        ob.keyframe_insert("location", frame=frame)
    if scale is not None:
        ob.scale = (scale,) * 3 if isinstance(scale, (int, float)) else scale
        ob.keyframe_insert("scale", frame=frame)
    if rot is not None:
        ob.rotation_euler = rot
        ob.keyframe_insert("rotation_euler", frame=frame)
    for k, v in props.items():
        ob[k] = float(v)
        ob.keyframe_insert(f'["{k}"]', frame=frame)


def make_linear(ob, data_path=None):
    """Linear interpolation + linear extrapolation (constant spin/scroll forever)."""
    for fc in fcurves(ob):
        if data_path and fc.data_path != data_path:
            continue
        fc.extrapolation = "LINEAR"
        for kp in fc.keyframe_points:
            kp.interpolation = "LINEAR"


def make_cyclic(ob, data_paths=None):
    """Repeat the keyed segment forever (Cycles F-modifier)."""
    for fc in fcurves(ob):
        if data_paths and fc.data_path not in data_paths:
            continue
        if not any(m.type == "CYCLES" for m in fc.modifiers):
            fc.modifiers.new("CYCLES")


# ------------------------------------------------------------------ compositor
def setup_bloom(scene, name, threshold=1.2, strength=0.5):
    """Compositor bloom (stand-in for Godot's glow) so glowing parts read as
    energized in renders and in the viewport (shading.use_compositor)."""
    ng = bpy.data.node_groups.get(name)
    if ng:
        bpy.data.node_groups.remove(ng)
    ng = bpy.data.node_groups.new(name, "CompositorNodeTree")
    ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
    rl = ng.nodes.new("CompositorNodeRLayers")
    glare = ng.nodes.new("CompositorNodeGlare")
    out = ng.nodes.new("NodeGroupOutput")
    # Blender 5.x exposes glare settings as input sockets; older versions as properties.
    for sock_name, val in {"Type": "Bloom", "Quality": "High", "Threshold": threshold, "Strength": strength}.items():
        sock = glare.inputs.get(sock_name)
        if sock is not None:
            sock.default_value = val
        elif sock_name == "Type":
            glare.glare_type = "BLOOM"
    ng.links.new(rl.outputs["Image"], glare.inputs["Image"])
    ng.links.new(glare.outputs["Image"], out.inputs[0])
    scene.compositing_node_group = ng
    scene.render.use_compositing = True
    return ng
