"""One-off: applies the first review's fixes to the Mammon kit parts (kept for the record)."""
import os

HERE = os.path.dirname(os.path.abspath(__file__))


def patch(name, pairs):
    p = os.path.join(HERE, name)
    s = open(p, encoding="utf-8").read()
    for a, b in pairs:
        assert a in s, f"{name}: not found: {a[:70]}"
        s = s.replace(a, b)
    open(p, "w", encoding="utf-8").write(s)


patch("c_mammon_templates.py", [
    # oil: a thinner violet rim, so the puddle reads black
    ('rim = math_node(nt, "GREATER_THAN", lw.outputs["Facing"], 0.7)', 'rim = math_node(nt, "GREATER_THAN", lw.outputs["Facing"], 0.86)'),
    ('for mask, tint in ((rim, (0.3, 0.14, 0.5)), (spec, (0.85, 0.82, 1.0))):', 'for mask, tint in ((rim, (0.2, 0.09, 0.34)), (spec, (0.85, 0.82, 1.0))):'),
    # the solid slash blade
    ('def billow_mesh(seed, radius=1.0):', '''def mat_blade(name, palette, strength=1.6):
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


def billow_mesh(seed, radius=1.0):'''),
    ('"ghost": mat_ghost("Afterimage", GOLD, 1.6),', '"ghost": mat_ghost("Afterimage", GOLD, 1.1),'),
    ('T["gold_aura"] = mesh_object("T_GoldAura", capsule_bm(5.1, 1.15, origin_at_feet=True), mat_rim("GoldAura", GOLD, 1.1), smooth=True)',
     'T["gold_aura"] = mesh_object("T_GoldAura", capsule_bm(5.1, 1.15, origin_at_feet=True), mat_rim("GoldAura", GOLD, 0.6), smooth=True)\n'
     'T["blade"] = mesh_object("T_Blade", blade_mesh(2.8, math.radians(-88), math.radians(88), 1.5, 0.5), mat_blade("Blade", [(1, 1, 0.94), (1.0, 0.86, 0.35), (0.95, 0.22, 0.12), (0.45, 0.02, 0.06)]), smooth=True, outline=0.06)'),
])

patch("e_mammon_kit.py", [
    ("bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=60)", "bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=200)"),
    # Mammon: dark crimson body, a gold rim that doesn't swamp it
    ("    ob, _ = capsule(name, at, MAMMON_BASE, MAMMON_RIM)\n",
     '    ob, mat = capsule(name, at, MAMMON_BASE, MAMMON_RIM)\n    mat.node_tree.nodes["Principled BSDF"].inputs["Emission Color"].default_value = (*(c * 0.55 for c in MAMMON_RIM), 1)\n'),
    ("MAMMON_BASE, MAMMON_RIM = (0.2, 0.035, 0.05), (1.0, 0.7, 0.2)", "MAMMON_BASE, MAMMON_RIM = (0.24, 0.03, 0.05), (1.0, 0.68, 0.18)"),
    ("def coins(tag, at, direction, f, count, cone=180, speed=(3, 7), up=(6, 10), size=(0.9, 1.25)):",
     "def coins(tag, at, direction, f, count, cone=180, speed=(3, 7), up=(6, 10), size=(1.5, 1.9)):"),
    ("def ring_mark(", '''def linger(template, name, at, f0, life, size, drift=(0, 0, 0)):
    """A cloud that puffs out, hangs at full size drifting slowly, and shrinks away at the end."""
    ob = inst(template, name)
    spin = random.uniform(0, math.tau)
    key(ob, f0 - 1, scale=0.0)
    key(ob, f0, loc=at, rot=(0, 0, spin), scale=size * 0.3)
    key(ob, f0 + 6, scale=size * 1.15)
    key(ob, f0 + 11, scale=size)
    key(ob, f0 + round(life * 0.75), loc=Vector(at) + Vector(drift) * 0.75, rot=(0, 0, spin + 0.5), scale=size * 1.05)
    key(ob, f0 + life, loc=Vector(at) + Vector(drift), scale=0.0)
    ease(ob, "SINE", "EASE_IN_OUT")
    hide_outside(ob, f0, f0 + life)
    return ob


def slash(tag, centre, f, sign):
    """The solid blade of a cleave: it snaps in already swinging, sweeps through, and thins away."""
    ob = inst(T["blade"], tag)
    ob.location = centre
    tilt = math.radians(10 * sign)
    yaw0, yaw1 = math.radians(-45 * sign), math.radians(18 * sign)
    key(ob, f - 4, rot=(tilt, 0, yaw0), scale=(0.75, 0.75, 0.7))
    key(ob, f, rot=(tilt, 0, yaw1 * 0.5), scale=1.0)
    key(ob, f + 3, rot=(tilt, 0, yaw1), scale=(1.08, 1.08, 0.6))
    key(ob, f + 6, rot=(tilt, 0, yaw1 * 1.15), scale=(1.12, 1.12, 0.15))
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f - 4, f + 6)
    return ob


def ring_mark('''),
    # cleave: the solid blade, the glow swoosh behind it
    ('''        swoosh(f"CL_Smear{i}", centre, (tilt, 0, 0), 2.9, a0, a1, 1.6, f - 3, f + 2, palette=CRIMSON, strength=3.2, tail=0.75)
        swoosh(f"CL_SmearCore{i}", centre + Vector((0, 0, 0.05)), (tilt, 0, 0), 2.55, a0, a1, 0.7, f - 2, f + 3, palette=GOLD, strength=4.0, tail=0.5)''',
     '''        slash(f"CL_Blade{i}", centre, f, 1 if i % 2 == 0 else -1)
        swoosh(f"CL_Smear{i}", centre - Vector((0, 0, 0.1)), (tilt, 0, 0), 3.0, a0, a1, 2.0, f - 3, f + 2, palette=CRIMSON, strength=2.2, tail=0.8)'''),
    # potions: bigger flasks, dummies spread out, gas that lingers, bigger shards
    ("            size = 1.3 if on else 0.75", "            size = 1.7 if on else 1.0"),
    ("        key(p, f0 + 3, scale=0.8)", "        key(p, f0 + 3, scale=1.0)"),
    ('''        key(p, f_throw, scale=1.3 if kind == final else 0.75)
        key(p, f_throw + 1, scale=0.0 if kind == final else 0.75)''', '''        key(p, f_throw, scale=1.7 if kind == final else 1.0)
        key(p, f_throw + 1, scale=0.0 if kind == final else 1.0)'''),
    ("    slots = {kind: head + Vector(((i - 1) * 0.95, 0, 0.2 if i == 1 else 0.0)) for i, kind in enumerate(ORDER)}",
     "    slots = {kind: head + Vector(((i - 1) * 1.25, 0, 0.25 if i == 1 else 0.0)) for i, kind in enumerate(ORDER)}"),
    ('''        key(ring, fs, loc=slots[lit] + Vector((0, 0.25, 0.65)), scale=0.75)
        key(ring, fs + 3, scale=0.6)''', '''        key(ring, fs, loc=slots[lit] + Vector((0, 0.3, 0.85)), scale=0.95)
        key(ring, fs + 3, scale=0.8)'''),
    ("def arc_flight(ob, start, end, f0, life, spin=(0, 0, 0), gravity=22.0, steps=8):",
     "def arc_flight(ob, start, end, f0, life, spin=(0, 0, 0), gravity=22.0, steps=8, size=1.0):"),
    ("        key(ob, f0 + round(i / steps * life), loc=p, rot=(spin[0] * t, spin[1] * t, spin[2] * t), scale=1.0)",
     "        key(ob, f0 + round(i / steps * life), loc=p, rot=(spin[0] * t, spin[1] * t, spin[2] * t), scale=size)"),
    ("        arc_flight(flask, start, land, f_throw, life, spin=(9, 3, 4))", "        arc_flight(flask, start, land, f_throw, life, spin=(9, 3, 4), size=1.5)"),
    ('    targets = {"red": base + Vector((3.2, 4.0, 0)), "green": base + Vector((4.4, 0.0, 0)), "blue": base + Vector((3.2, -4.2, 0))}',
     '    targets = {"red": base + Vector((1.6, 4.6, 0)), "green": base + Vector((5.6, 0.6, 0)), "blue": base + Vector((1.6, -4.4, 0))}'),
    ('    debris(tag + "G", at, FORWARD, f, 8, "shard", cone=180, speed=(4, 8), size=(0.8, 1.2), up=(5, 8), life=(18, 26))',
     '    debris(tag + "G", at, FORWARD, f, 9, "shard", cone=180, speed=(4, 8), size=(1.4, 1.9), up=(5, 8), life=(18, 26))'),
    ('                poof(T[f"gas{i % 3}"], f"{tag}_Gas{i}", at, f + i % 4, life_g, random.uniform(0.9, 1.4),',
     '                linger(T[f"gas{i % 3}"], f"{tag}_Gas{i}", at, f + i % 4, life_g, random.uniform(0.9, 1.4),'),
    # dash: fewer, fainter afterimages; a thinner streak
    ('''        for k, fr in enumerate(range(f0, f1 + 1, 2)):''', '''        for k, fr in enumerate(range(f0 + 1, f1 + 1, 3)):'''),
    ('    key_value(mat, "Fade", ((f, 0.9), (f + life, 0.0)), "QUAD")', '    key_value(mat, "Fade", ((f, 0.6), (f + life, 0.0)), "QUAD")'),
    ("def ghost_at(name, at, f, life=16):", "def ghost_at(name, at, f, life=12):"),
    ('''        path_ribbon(pts, 1.2).to_mesh(ob.data)
        mat = mat_strip(f"DA{n}_StreakMat", GOLD, 1.6, fade_u=False)''', '''        path_ribbon(pts, 0.55).to_mesh(ob.data)
        mat = mat_strip(f"DA{n}_StreakMat", GOLD, 1.2, fade_u=False)'''),
    # oil: a bigger glob, a smaller splat flash, the coat stuck on the dummy
    ('    arc_flight(glob, hand, target + Vector((0, 0, 0.3)), f_cast, life, spin=(5, 2, 0))',
     '    arc_flight(glob, hand, target + Vector((0, 0, 0.3)), f_cast, life, spin=(5, 2, 0), size=1.6)'),
    ('    impact_flash("OS_Splat", target + Vector((0, -0.4, 0.5)), f_land, 0.9)', '    impact_flash("OS_Splat", target + Vector((0, -0.4, 0.5)), f_land, 0.6)'),
    ('        flying_piece(T["drop_oil"], f"{tag}_Drip{fr}", at, Vector((0, 0, -6.0)), fr, 16, random.uniform(0.7, 1.1))',
     '        flying_piece(T["drop_oil"], f"{tag}_Drip{fr}", at, Vector((0, 0, -6.0)), fr, 16, random.uniform(1.1, 1.6))'),
    ('    slow_mark(tag + "S", ground, f0, f1, chevron="chevron_oil", ring="ring_oil")', '''    # the coat: glossy black globs stuck over the body
    for k in range(5):
        a = -math.pi / 2 + (k - 2) * 0.55
        g = inst(T["oil_glob"], f"{tag}_Coat{k}")
        g.location = ground + Vector((math.cos(a) * 0.68, math.sin(a) * 0.68, 0.7 + (k % 3) * 1.25))
        g.rotation_euler = (0, 0, a)
        key(g, f0 - 1, scale=0.0)
        key(g, f0 + 3, scale=(0.75, 0.45, 0.95))
        key(g, f0 + 6, scale=(0.6, 0.35, 0.8))
        key(g, f1, scale=(0.6, 0.35, 0.8))
        key(g, f1 + 2, scale=0.0)
        ease(g, "QUAD", "EASE_OUT")
        hide_outside(g, f0, f1 + 2)
    slow_mark(tag + "S", ground, f0, f1, chevron="chevron_oil", ring="ring_oil")'''),
    ("        h = 1.6 if k % 2 == 0 else 1.25", "        h = 2.1 if k % 2 == 0 else 1.6"),
    # cameras: lower and a little wider, so heads and the potion pick stay in frame
    ('    camera("Cam_" + name.replace(" ", ""), at + Vector((0, -20, 22)), at + Vector((0, 0, 1.5)), 40)',
     '    camera("Cam_" + name.replace(" ", ""), at + Vector((0, -21, 18)), at + Vector((0, 0.5, 2.2)), 36)'),
])
print("patched")
