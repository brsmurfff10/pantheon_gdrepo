

# ======================================================================= Mammon's materials and meshes
def mat_toon_vc(name, shadow=0.55, highlight=1.3):
    """Cel-shaded like mat_toon, but the colour comes from the mesh's "Col" attribute (one object can
    carry several colours, e.g. a potion's liquid and its cork, under one ink outline)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
    to_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diffuse.outputs[0], to_rgb.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (shadow, shadow, shadow, 1)
    els[1].position, els[1].color = 0.35, (1, 1, 1, 1)
    els.new(0.8).color = (highlight, highlight, highlight, 1)
    nt.links.new(to_rgb.outputs["Color"], ramp.inputs["Fac"])
    col = nt.nodes.new("ShaderNodeAttribute")
    col.attribute_name = "Col"
    mul = nt.nodes.new("ShaderNodeMix")
    mul.data_type = "RGBA"
    mul.blend_type = "MULTIPLY"
    mul.inputs["Factor"].default_value = 1.0
    nt.links.new(col.outputs["Color"], mul.inputs[6])  # the RGBA A / B / Result sockets
    nt.links.new(ramp.outputs["Color"], mul.inputs[7])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(mul.outputs[2], em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def mat_oil(name):
    """Black oil: near-black cel bands (a violet tint in the lit one) and a hard white specular hotspot."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
    to_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(diffuse.outputs[0], to_rgb.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*OIL_DARK, 1)
    els[1].position, els[1].color = 0.35, (*OIL_MID, 1)
    nt.links.new(to_rgb.outputs["Color"], ramp.inputs["Fac"])
    try:
        glossy = nt.nodes.new("ShaderNodeBsdfGlossy")
    except RuntimeError:
        glossy = nt.nodes.new("ShaderNodeBsdfAnisotropic")
    glossy.inputs["Roughness"].default_value = 0.12
    spec_rgb = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(glossy.outputs[0], spec_rgb.inputs[0])
    bw = nt.nodes.new("ShaderNodeRGBToBW")
    nt.links.new(spec_rgb.outputs["Color"], bw.inputs[0])
    spec = math_node(nt, "GREATER_THAN", bw.outputs[0], 0.3)
    color = ramp.outputs["Color"]
    for mask, tint in ((spec, (0.85, 0.82, 1.0)),):
        add = nt.nodes.new("ShaderNodeMix")
        add.data_type = "RGBA"
        add.blend_type = "ADD"
        nt.links.new(mask, add.inputs["Factor"])
        nt.links.new(color, add.inputs[6])
        add.inputs[7].default_value = (*tint, 1)
        color = add.outputs[2]
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(color, em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def mat_ghost(name, palette, strength):
    """mat_rim with a Fade value (keyed per afterimage)."""
    m = mat_rim(name, palette, strength)
    nt = m.node_tree
    fade = nt.nodes.new("ShaderNodeValue")
    fade.name = "Fade"
    fade.outputs[0].default_value = 1.0
    em = next(n for n in nt.nodes if n.type == "EMISSION")
    old = em.inputs["Strength"].links[0]
    prior = old.from_socket
    nt.links.remove(old)
    nt.links.new(math_node(nt, "MULTIPLY", prior, fade.outputs[0]), em.inputs["Strength"])
    return m


def mat_blade(name, palette, strength=1.6):
    """A slash blade's energy, unlit, in hard bands across it: white-hot along the cutting (outer) edge,
    through gold, to dark crimson along the inner edge (UV v: 0 inner, 1 outer)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(nt.nodes.new("ShaderNodeTexCoord").outputs["UV"], sep.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*palette[0], 1)
    els[1].position, els[1].color = 0.14, (*palette[1], 1)
    els.new(0.42).color = (*palette[2], 1)
    els.new(0.8).color = (*palette[3], 1)
    nt.links.new(math_node(nt, "SUBTRACT", 1.0, sep.outputs["Y"]), ramp.inputs["Fac"])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def blade_mesh(radius, a0, a1, width, thickness, steps=40):
    """A solid slash crescent in the XY plane from angle a0 to a1 (radians from +X): wedge-shaped in
    section (thick along its inner edge, sharp along the outer), fattest mid-sweep, pointed at both
    ends. UV: u along the sweep, v 0 along the inner edge to 1 along the outer."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    rings = []
    for i in range(steps + 1):
        s = i / steps
        a = a0 + (a1 - a0) * s
        k = math.sin(math.pi * s) ** 0.7
        w, t = width * k + 0.01, thickness * k + 0.005
        d = Vector((math.cos(a), math.sin(a), 0))
        inner = d * (radius - w * 0.4)
        rings.append((s, [bm.verts.new(inner + Vector((0, 0, t / 2))), bm.verts.new(d * (radius + w * 0.6)), bm.verts.new(inner - Vector((0, 0, t / 2)))]))
    vs = (0.0, 1.0, 0.0)  # v of the top-inner, outer and bottom-inner points
    for (s0, r0), (s1, r1) in zip(rings, rings[1:]):
        for j in range(3):
            k = (j + 1) % 3
            f = bm.faces.new((r0[j], r0[k], r1[k], r1[j]))
            for loop, c in zip(f.loops, ((s0, vs[j]), (s0, vs[k]), (s1, vs[k]), (s1, vs[j]))):
                loop[uvl].uv = c
    bm.faces.new(list(reversed(rings[0][1])))
    bm.faces.new(rings[-1][1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def billow_mesh(seed, radius=1.0):
    """An anime explosion billow: a cauliflower of lumpy balls clustered on a big one."""
    bm = bmesh.new()
    rng = random.Random(seed)
    for i in range(5):
        r = radius * (1.0 if i == 0 else rng.uniform(0.5, 0.72))
        offset = Vector((0, 0, 0)) if i == 0 else Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.4, 0.8))).normalized() * radius * 0.6
        verts = icosphere(bm, 2, r)
        lumpy(verts, r * 0.14, 2.2, seed * 7 + i)
        for v in verts:
            v.co += offset
    return bm


def bar(bm, a, b, thickness):
    """A square-section bar from a to b."""
    a, b = Vector(a), Vector(b)
    d = b - a
    rot = d.normalized().to_track_quat("X", "Z").to_matrix().to_4x4()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation((a + b) / 2) @ rot @ Matrix.Diagonal((d.length + thickness, thickness, thickness, 1)))


def capsule_bm(height, radius, origin_at_feet=False):
    """The stand-in characters' capsule shape (centred like capsule()'s, or standing on its origin)."""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=16, v_segments=10, radius=radius)
    for v in bm.verts:
        if v.co.z > 0:
            v.co.z += height - 2 * radius
        if origin_at_feet:
            v.co.z += radius
    return bm


def coin_mesh():
    """A fat gold coin lying flat: a disc with a raised rim."""
    bm = bmesh.new()
    lathe(bm, [(0.0, -0.035), (0.24, -0.035), (0.26, 0.0), (0.24, 0.035), (0.17, 0.035), (0.16, 0.02), (0.0, 0.02)], 18, cap_bottom=False, cap_top=False)
    return bm


def potion_mesh(liquid):
    """A round-bottomed flask filled with `liquid`, its cork in brown, standing on its origin."""
    bm = bmesh.new()
    lathe(bm, [(0.0, 0.0), (0.2, 0.02), (0.33, 0.12), (0.38, 0.28), (0.35, 0.44), (0.24, 0.56), (0.12, 0.62), (0.1, 0.72), (0.13, 0.76), (0.0, 0.76)], 16, cap_bottom=False, cap_top=False)
    flask = set(bm.verts)
    lathe(bm, [(0.0, 0.75), (0.105, 0.75), (0.115, 0.9), (0.0, 0.92)], 10, cap_bottom=False, cap_top=False)
    layer = bm.loops.layers.color.new("Col")
    for f in bm.faces:
        c = f.calc_center_median()
        if not any(v in flask for v in f.verts):
            col = (0.42, 0.26, 0.13)  # the cork
        elif 0.14 < c.z < 0.42 and c.x < -0.1 and c.y < -0.1:
            col = (1, 1, 1)  # a white shine streak down the flask's front-left
        else:
            col = liquid
        for loop in f.loops:
            loop[layer] = (*col, 1)
    return bm


def teardrop_mesh(radius=0.15, stretch=1.9):
    """A drop: round head, drawn into a point behind it (along -Y)."""
    bm = bmesh.new()
    verts = icosphere(bm, 2, radius)
    for v in verts:
        t = max(-v.co.y / radius, 0)  # 0 at the middle, 1 at the back
        v.co.x *= 1 - 0.85 * t ** 1.4
        v.co.z *= 1 - 0.85 * t ** 1.4
        v.co.y = v.co.y * (1 + (stretch - 1) * t) if v.co.y < 0 else v.co.y
    return bm


def puddle_mesh(seed, radius=1.0, thickness=0.07):
    """A splat on the floor: a flat blob with a wobbling edge."""
    bm = bmesh.new()
    verts = icosphere(bm, 3, radius)
    off = Vector((seed * 2.7, seed * 1.3, 0))
    for v in verts:
        flat = Vector((v.co.x, v.co.y, 0))
        a = math.atan2(v.co.y, v.co.x)
        k = 1 + 0.22 * noise.noise(Vector((math.cos(a) * 1.6, math.sin(a) * 1.6, 0)) + off)
        v.co = Vector((flat.x * k, flat.y * k, max(v.co.z, -0.2 * radius) * thickness / radius + thickness * 0.5))
    return bm


def chevron_mesh():
    """A downward chevron (the Slow mark), in the XZ plane."""
    bm = bmesh.new()
    bar(bm, (0, 0, 0), (-0.42, 0, 0.32), 0.16)
    bar(bm, (0, 0, 0), (0.42, 0, 0.32), 0.16)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    return bm


def plus_mesh():
    bm = bmesh.new()
    bar(bm, (-0.3, 0, 0), (0.3, 0, 0), 0.2)
    bar(bm, (0, 0, -0.3), (0, 0, 0.3), 0.2)
    return bm


# ======================================================================= templates
M = {
    "gold": mat_rim("GoldGlow", GOLD, 4.0),
    "gold_spike": mat_strip("GoldSpike", GOLD, 3.2, fade_u=True),
    "gold_line": mat_strip("GoldLine", GOLD, 2.4, fade_u=True),
    "gold_crack": mat_strip("GoldCrack", GOLD, 3.6, fade_u=True),
    "ember": mat_rim("Ember", EMBER, 4.5),
    "ember_spike": mat_strip("EmberSpike", FIRE, 3.2, fade_u=True),
    "flame": mat_flame("HellFlame", HELLFLAME),
    "impact": emissive("ImpactFlash", (1.0, 0.97, 0.88), 6.0),
    "glint": emissive("Glint", (1.0, 0.98, 0.9), 5.0),
    "ghost": mat_ghost("Afterimage", GOLD, 1.1),
    "oil": mat_oil("Oil"),
    "potion": mat_toon_vc("PotionToon"),
}
T = {}
for i in range(3):
    T[f"flame{i}"] = mesh_object(f"T_Flame{i}", flame_mesh(i + 1, curl=(0.25, 0.4, 0.15)[i]), M["flame"], smooth=True, outline=0.05)
bm = bmesh.new()
icosphere(bm, 1, 0.16)
T["ember"] = mesh_object("T_Ember", bm, M["ember"], smooth=True)
T["ember_spike"] = mesh_object("T_EmberSpike", spike_mesh(1.5, 0.36), M["ember_spike"])
T["gold_spike"] = mesh_object("T_GoldSpike", spike_mesh(1.6, 0.38), M["gold_spike"])
T["gold_line"] = mesh_object("T_GoldLine", spike_mesh(2.8, 0.2), M["gold_line"])
T["impact"] = mesh_object("T_Impact", star_mesh(8, 1.2, 0.38, 0.02), M["impact"])
T["glint"] = mesh_object("T_Glint", star_mesh(4, 0.6, 0.11, 0.01), M["glint"])
gold = mat_toon("GoldToon", GOLD_T)
T["coin"] = mesh_object("T_Coin", coin_mesh(), gold, smooth=False, outline=0.022)
T["horn"] = mesh_object("T_Horn", crystal_mesh(0.75, 0.15, sides=6, head=0.7, tail=0.05), gold, outline=0.03)
T["gold_shard"] = mesh_object("T_GoldShard", crystal_mesh(0.6, 0.17, sides=3, head=0.5, tail=0.35), gold, outline=0.035)
T["shard"] = mesh_object("T_Shard", crystal_mesh(0.42, 0.1, sides=3, head=0.5, tail=0.35), mat_toon("GlassToon", GLASS_T), outline=0.02)
T["gold_shell"] = mesh_object("T_GoldShell", capsule_bm(4.55, 0.84, origin_at_feet=True), gold, smooth=True, outline=0.07)
T["gold_aura"] = mesh_object("T_GoldAura", capsule_bm(5.1, 1.15, origin_at_feet=True), mat_rim("GoldAura", GOLD, 0.6), smooth=True)
T["blade"] = mesh_object("T_Blade", blade_mesh(2.8, math.radians(-88), math.radians(88), 1.5, 0.5), mat_blade("Blade", [(1, 1, 0.94), (1.0, 0.86, 0.35), (0.95, 0.22, 0.12), (0.45, 0.02, 0.06)]), smooth=True, outline=0.06)
T["ghost"] = mesh_object("T_Ghost", capsule_bm(4.4, 0.78), M["ghost"], smooth=True)
for i in range(3):
    T[f"gold_crack{i}"] = mesh_object(f"T_GoldCrack{i}", crack_mesh(i + 5, 1.6), M["gold_crack"])
for name, palette, seed in (("dust", DUST_T, 4), ("smoke", SMOKE_T, 7), ("smoke2", SMOKE_T, 11)):
    T[name] = mesh_object("T_" + name, cloud_mesh(seed), mat_toon("Toon_" + name, palette), smooth=True, outline=0.08)
for tag, palette in (("explo", EXPLO_T), ("fire", FIRE_T), ("gold", GOLD_T)):
    toon = mat_toon(f"Billow_{tag}", palette)
    for k in range(3):
        T[f"billow_{tag}{k}"] = mesh_object(f"T_Billow_{tag}{k}", billow_mesh(21 + k * 5 + len(tag)), toon, smooth=True, outline=0.07)
gas = mat_toon("GasToon", POISON_T)
for k in range(3):
    T[f"gas{k}"] = mesh_object(f"T_Gas{k}", cloud_mesh(30 + k, 0.75), gas, smooth=True, outline=0.08)
bm = bmesh.new()
icosphere(bm, 2, 0.16)
T["bubble"] = mesh_object("T_Bubble", bm, gas, smooth=True, outline=0.025)
for kind, liquid in (("red", (0.95, 0.12, 0.12)), ("green", (0.32, 0.95, 0.2)), ("blue", (0.2, 0.55, 1.0))):
    T[f"potion_{kind}"] = mesh_object(f"T_Potion_{kind}", potion_mesh(liquid), M["potion"], smooth=True, outline=0.035)
for kind, palette in (("red", EXPLO_T), ("green", POISON_T), ("blue", FROST_T)):
    T[f"drop_{kind}"] = mesh_object(f"T_Drop_{kind}", teardrop_mesh(0.13), mat_toon(f"Drop_{kind}", palette), smooth=True, outline=0.025)
T["goo"] = mesh_object("T_Goo", puddle_mesh(3, 1.0, 0.09), mat_toon("GooToon", FROST_T), smooth=True, outline=0.04)
T["drop_oil"] = mesh_object("T_Drop_oil", teardrop_mesh(0.14), M["oil"], smooth=True, outline=0.02)
T["oil_icon"] = mesh_object("T_OilIcon", teardrop_mesh(0.3, 2.0), M["oil"], smooth=True, outline=0.04)
bm = bmesh.new()
verts = icosphere(bm, 2, 0.4)
lumpy(verts, 0.06, 3.0, 5)
T["oil_glob"] = mesh_object("T_OilGlob", bm, M["oil"], smooth=True, outline=0.04)
for k in range(3):
    T[f"oil_puddle{k}"] = mesh_object(f"T_OilPuddle{k}", puddle_mesh(k + 1, 1.0, 0.08), M["oil"], smooth=True, outline=0.05)
T["chevron_blue"] = mesh_object("T_ChevronBlue", chevron_mesh(), mat_toon("ChevronBlue", FROST_T), outline=0.035)
T["chevron_oil"] = mesh_object("T_ChevronOil", chevron_mesh(), mat_toon("ChevronOil", ((0.04, 0.02, 0.06), (0.2, 0.1, 0.32), (0.5, 0.35, 0.75))), outline=0.035)
T["plus"] = mesh_object("T_Plus", plus_mesh(), mat_toon("HealToon", HEAL_T), outline=0.035)
for name, palette, strength in (("ring_gold", GOLD, 3.0), ("ring_fire", FIRE, 3.0), ("ring_soot", SOOT, 1.2),
                                ("ring_poison", POISON, 2.4), ("ring_frost", ICE, 2.4), ("ring_oil", OILGLOW, 2.4)):
    T[name] = mesh_object("T_" + name, torus_bm(1.0, 0.07), mat_rim(name, palette, strength), smooth=True)

