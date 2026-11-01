

# ======================================================================= Mammon's shared pieces
def billow(tag, template, start, end, f, rise, life, size, drift=(0, 0, 0)):
    """An explosion billow: hurled from start to end, swelling fast with an overshoot, hanging, then
    drifting on and shrinking away."""
    ob = inst(template, tag)
    spin = random.uniform(0, math.tau)
    key(ob, f - 1, scale=0.0)
    key(ob, f, loc=start, rot=(0, 0, spin), scale=size * 0.25)
    key(ob, f + rise, loc=end, scale=size * 1.15)
    key(ob, f + rise + 5, scale=size)
    key(ob, f + round(life * 0.7), scale=size * 0.85)
    key(ob, f + life, loc=Vector(end) + Vector(drift), rot=(random.uniform(-0.4, 0.4), random.uniform(-0.4, 0.4), spin + random.uniform(-1, 1)), scale=0.0)
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f, f + life)
    return ob


def arc_flight(ob, start, end, f0, life, spin=(0, 0, 0), gravity=22.0, steps=8, size=1.0):
    """Keys `ob` thrown from start to land on end after `life` frames (a true arc), tumbling."""
    t_total = life / TIME
    v = (end - start) / t_total + Vector((0, 0, 0.5 * gravity * t_total))
    key(ob, f0 - 1, scale=0.0)
    for i in range(steps + 1):
        t = i / steps * t_total
        p = start + v * t + Vector((0, 0, -0.5 * gravity * t * t))
        key(ob, f0 + round(i / steps * life), loc=p, rot=(spin[0] * t, spin[1] * t, spin[2] * t), scale=size)
    ease(ob, "LINEAR")
    hide_outside(ob, f0, f0 + life)
    return ob


def coins(tag, at, direction, f, count, cone=180, speed=(3, 7), up=(6, 10), size=(1.5, 1.9)):
    """Gold coins flung up off a hit, tumbling down again: Mammon's signature."""
    debris(tag, at, direction, f, count, "coin", cone=cone, speed=speed, size=size, up=up, life=(26, 36))


def glint(name, at, f, size=0.6, life=8):
    """A four-point sparkle that winks on and off, facing the camera."""
    ob = inst(T["glint"], name)
    ob.location = at
    ob.rotation_euler = (math.radians(42), 0, random.uniform(-0.3, 0.3))
    key(ob, f - 1, scale=0.0)
    key(ob, f + life // 2, scale=size)
    key(ob, f + life, scale=0.0)
    ease(ob, "QUAD", "EASE_OUT")
    hide_outside(ob, f, f + life)
    return ob


def linger(template, name, at, f0, life, size, drift=(0, 0, 0)):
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


def ring_mark(tag, template, ground, f0, f1, r=1.4, spin=1.5):
    """A status ring turning slowly round the feet."""
    ring = inst(T[template], tag + "_MarkRing")
    ring.location = ground + Vector((0, 0, 0.06))
    key(ring, f0 - 1, rot=(0, 0, 0), scale=(0, 0, 0.6))
    key(ring, f0 + 8, scale=(r, r, 0.6))
    key(ring, f1 - 6, rot=(0, 0, (f1 - f0) / TIME * spin), scale=(r, r, 0.6))
    key(ring, f1, scale=(0, 0, 0.6))
    ease(ring, "QUAD", "EASE_OUT")
    hide_outside(ring, f0, f1)
    return ring


def slow_mark(tag, ground, f0, f1, chevron="chevron_blue", ring="ring_frost"):
    """Slow: chevrons sinking over the head, one after another, and a ring at the feet."""
    period = 30
    top = ground + Vector((0, 0, 6.1))
    for k in range(2):
        for n, start in enumerate(range(f0 + k * 15, f1 - period + 1, period)):
            ch = inst(T[chevron], f"{tag}_Chevron{k}_{n}")
            ch.rotation_euler = (math.radians(-35), 0, 0)
            key(ch, start - 1, scale=0.0)
            key(ch, start, loc=top, scale=0.3)
            key(ch, start + 6, scale=1.0)
            key(ch, start + period - 6, loc=top - Vector((0, 0, 0.9)), scale=1.0)
            key(ch, start + period, loc=top - Vector((0, 0, 1.1)), scale=0.0)
            ease(ch, "SINE", "EASE_IN_OUT")
            hide_outside(ch, start, start + period)
    ring_mark(tag, ring, ground, f0, f1)


def toxin_mark(tag, ground, f0, f1):
    """Toxin: green bubbles circling the head, more bubbling up off the body, a green ring at the feet."""
    spin = empty(tag + "_Toxin")
    spin.location = ground + Vector((0, 0, 5.3))
    key(spin, f0, rot=(0, 0, 0), scale=0.0)
    key(spin, f0 + 6, scale=1.2)
    key(spin, f0 + 9, scale=1.0)
    key(spin, f1 - 5, rot=(0, 0, (f1 - f0) / TIME * 1.4 * math.tau), scale=1.0)
    key(spin, f1, scale=0.0)
    ease(spin, "LINEAR", paths=["rotation"])
    ease(spin, "QUAD", "EASE_OUT", paths=["scale"])
    for i in range(3):
        a = i / 3 * math.tau
        b = inst(T["bubble"], f"{tag}_Orbit{i}")
        b.parent = spin
        b.location = (math.cos(a) * 0.85, math.sin(a) * 0.85, 0.2 * math.sin(a * 2))
        b.scale = (1.5 - i * 0.25,) * 3
        hide_outside(b, f0, f1)
    for fr in range(f0 + 3, f1 - 10, 7):
        a = random.uniform(0, math.tau)
        at = ground + Vector((math.cos(a) * 0.8, math.sin(a) * 0.8, random.uniform(0.8, 3.8)))
        flying_piece(T["bubble"], f"{tag}_Rise{fr}", at, Vector((random.uniform(-0.4, 0.4), random.uniform(-0.4, 0.4), 2.2)), fr, 22, random.uniform(0.6, 1.1))
    ring_mark(tag, "ring_poison", ground, f0, f1)


def oiled_mark(tag, ground, f0, f1, ignited=False):
    """Oiled: a black drop bobbing over the head, oil dripping off the body, dark chevrons (slowed).
    Ignited, the drop bursts in a flash at f1."""
    icon = inst(T["oil_icon"], tag + "_Icon")
    icon.rotation_euler = (math.radians(-90), 0, 0)  # round end down, point up
    top = ground + Vector((0, 0, 5.5))
    key(icon, f0 - 1, scale=0.0)
    key(icon, f0, loc=top, scale=0.3)
    key(icon, f0 + 6, scale=1.15)
    key(icon, f0 + 9, scale=1.0)
    for i, f in enumerate(range(f0 + 15, f1 - 4, 15)):
        key(icon, f, loc=top + Vector((0, 0, 0.15 if i % 2 else -0.1)))
    key(icon, f1, loc=top, scale=1.4 if ignited else 0.0)
    if ignited:
        key(icon, f1 + 3, scale=0.0)
    ease(icon, "SINE", "EASE_IN_OUT")
    hide_outside(icon, f0, f1 + 3)
    for fr in range(f0 + 2, f1 - 8, 6):
        a = random.uniform(0, math.tau)
        at = ground + Vector((math.cos(a) * 0.7, math.sin(a) * 0.7, random.uniform(1.0, 4.0)))
        flying_piece(T["drop_oil"], f"{tag}_Drip{fr}", at, Vector((0, 0, -6.0)), fr, 16, random.uniform(1.1, 1.6))
    # the coat: glossy black globs stuck over the body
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
    slow_mark(tag + "S", ground, f0, f1, chevron="chevron_oil", ring="ring_oil")


def burning(tag, ground, f0, f1):
    """Burning: flames clinging round the body, flickering, embers rising; a tick every second."""
    for k in range(4):
        a = k / 4 * math.tau + 0.4
        at = ground + Vector((math.cos(a) * 0.62, math.sin(a) * 0.62, 0.3 + (k % 2) * 1.5))
        fl = inst(T[f"flame{k % 3}"], f"{tag}_Flame{k}")
        fl.location = at
        fl.rotation_euler = (0, 0, a + math.pi / 2)
        h = 2.1 if k % 2 == 0 else 1.6
        key(fl, f0 - 1, scale=0.0)
        key(fl, f0 + 4, scale=(h * 0.9, h * 0.9, h * 1.3))
        for i, f in enumerate(range(f0 + 9, f1 - 6, 5)):
            wob = 1 + 0.16 * math.sin(i * 2.3 + k)
            key(fl, f, scale=(h * (2 - wob) * 0.9, h * 0.9, h * wob))
        key(fl, f1, scale=(h * 0.2, h * 0.2, 0.0))
        ease(fl, "QUAD", "EASE_OUT")
        hide_outside(fl, f0, f1)
    for fr in range(f0 + 2, f1 - 10, 5):
        a = random.uniform(0, math.tau)
        at = ground + Vector((math.cos(a) * 0.7, math.sin(a) * 0.7, random.uniform(1.5, 4.5)))
        flying_piece(T["ember"], f"{tag}_Rise{fr}", at, Vector((0, 0, 3.2)), fr, 22, random.uniform(0.6, 1.0))
    for n, f in enumerate(range(f0 + 60, f1 - 5, 60)):  # 2 damage a second
        chest = ground + Vector((0, 0, 2.6))
        impact_flash(f"{tag}_Tick{n}", chest + Vector((0, -0.4, 0)), f, 0.55)
        burst(f"{tag}T{n}", chest, FORWARD, f, 6, "ember_spike", speed=(8, 13), size=(0.6, 0.9), lift=(-0.2, 0.8))
        pop_light(f"{tag}_TickLight{n}", chest, f, 300)


def explosion(tag, at, f, radius, palette="explo", count=9, energy=1500, color=(1.0, 0.5, 0.2)):
    """An anime explosion: impact frame, a hot core billow mushrooming up, billows hurled out in a
    ring, a fire shockwave, embers, smoke left hanging."""
    impact_flash(tag + "_Impact", at + Vector((0, 0, 0.9)), f, radius * 0.55)
    billow(f"{tag}_Core", T[f"billow_{palette}0"], at + Vector((0, 0, 0.5)), at + Vector((0, 0, 1.4 + radius * 0.25)), f, 5, 24, radius * 0.5, (0, 0, 1.2))
    for i in range(count):
        a = i / count * math.tau + random.uniform(-0.25, 0.25)
        out = Vector((math.cos(a), math.sin(a), 0))
        end = at + out * radius * random.uniform(0.5, 0.85) + Vector((0, 0, random.uniform(0.5, 1.6)))
        billow(f"{tag}_Billow{i}", T[f"billow_{palette}{i % 3}"], at + Vector((0, 0, 0.6)), end, f + random.randint(0, 2), random.randint(5, 8),
               random.randint(24, 34), radius * random.uniform(0.3, 0.42), out * 0.8 + Vector((0, 0, 0.9)))
    ring_pulse(T["ring_fire"], tag + "_Wave", at + Vector((0, 0, 0.1)), f, 16, 0.4, radius * 1.3)
    burst(tag, at + Vector((0, 0, 0.8)), FORWARD, f, 12, "ember_spike", cone=180, speed=(12, 20), lift=(0.1, 0.9))
    for i in range(5):
        a = i / 5 * math.tau + 0.3
        out = Vector((math.cos(a), math.sin(a), 0))
        poof(T["smoke" if i % 2 else "smoke2"], f"{tag}_Smoke{i}", at + out * radius * 0.6 + Vector((0, 0, 0.8)), f + 10 + i % 3, 34,
             random.uniform(0.8, 1.1) * radius / 2.5, out * 1.0 + Vector((0, 0, 1.3)))
    pop_light(tag + "_Light", at + Vector((0, 0, 1.0)), f, energy, 18, color)


def knock(d, dm, f, away, distance=0.6, lift=0.5):
    """The dummy reacts to a hit: a flash, knocked back and up a little, settling."""
    flash_dummy(dm, f)
    rest = Vector(d.location)
    key(d, f - 1, loc=rest, rot=(0, 0, 0))
    key(d, f + 6, loc=rest + away * distance + Vector((0, 0, lift)), rot=(-away.y * 0.3, away.x * 0.3, 0))
    key(d, f + 16, loc=rest + away * distance * 0.6, rot=(0, 0, 0))
    key(d, f + 40, loc=rest)
    ease(d, "QUAD", "EASE_OUT")


# ======================================================================= the floor, lights, stations
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=200)
floor_me = bpy.data.meshes.new("Floor")
bm.to_mesh(floor_me)
bm.free()
floor = link(bpy.data.objects.new("Floor", floor_me))
fm = bpy.data.materials.new("FloorMat")
fm.use_nodes = True
nt = fm.node_tree
bsdf = nt.nodes["Principled BSDF"]
vor = nt.nodes.new("ShaderNodeTexVoronoi")
vor.inputs["Scale"].default_value = 0.3
mix = nt.nodes.new("ShaderNodeMix")
mix.data_type = "RGBA"
mix.inputs["A"].default_value = (0.075, 0.065, 0.07, 1)
mix.inputs["B"].default_value = (0.11, 0.095, 0.1, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.6
floor_me.materials.append(fm)
sun = link(bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN")))
sun.data.energy = 3.0
sun.data.color = (1.0, 0.95, 0.9)
sun.rotation_euler = (math.radians(45), 0, math.radians(35))

STATIONS = {
    "Cleave": Vector((-26, 11, 0)),
    "Potion Throw": Vector((0, 11, 0)),
    "Dash": Vector((26, 11, 0)),
    "Golden Form": Vector((-26, -12, 0)),
    "Oil Slick": Vector((0, -12, 0)),
    "Flame Burst": Vector((26, -12, 0)),
}
KEYS = {"Cleave": "LMB", "Potion Throw": "RMB", "Dash": "SPACE", "Golden Form": "Q", "Oil Slick": "E", "Flame Burst": "R"}
for name, at in STATIONS.items():
    label(f"{KEYS[name]}  {name}", at + Vector((0, 8.5, 0.05)))

MAMMON_BASE, MAMMON_RIM = (0.24, 0.03, 0.05), (1.0, 0.68, 0.18)
DUMMY_BASE, DUMMY_RIM = (0.08, 0.12, 0.25), (0.4, 0.65, 1.0)
HIP_Z = 2.2
FORWARD = Vector((1, 0, 0))


def mammon(name, at):
    """The stand-in: a crimson-black capsule with a gold rim and two gold horns."""
    ob, mat = capsule(name, at, MAMMON_BASE, MAMMON_RIM)
    mat.node_tree.nodes["Principled BSDF"].inputs["Emission Color"].default_value = (*(c * 0.55 for c in MAMMON_RIM), 1)
    for side in (-1, 1):
        horn = inst(T["horn"], f"{name}_Horn{side}")
        horn.parent = ob
        horn.location = (side * 0.42, 0, 3.05)
        horn.rotation_euler = Vector((side * 0.6, 0, 1)).normalized().to_track_quat("Y", "Z").to_euler()
    return ob


def dummy(name, at):
    return capsule(name, at, DUMMY_BASE, DUMMY_RIM)


def hold(ob, frame):
    key(ob, frame, loc=Vector(ob.location), rot=Vector(ob.rotation_euler), scale=Vector(ob.scale))


# ======================================================================= 1. Cleave (LMB)
def cleave_station(base):
    """A short dash forward (0.12 s) into a horizontal cleave: a crimson smear with a gold core, an
    impact frame, gold sparks and coins flung off the hit. One attack, every 0.5 s."""
    m = mammon("Mammon_Cleave", base + Vector((-4.4, 0, 0)))
    d, dm = dummy("Dummy_Cleave", base + Vector((2.6, 0, 0)))
    rest = Vector(m.location)
    hold(m, 1)
    hold(d, 1)
    for i, f in enumerate((30, 60, 90, 120)):  # 0.5 s apart
        f_go = f - 7
        reach = rest + FORWARD * 3.0
        key(m, f_go, loc=rest, scale=1.0)
        key(m, f_go + 2, scale=(1.18, 0.9, 0.88))
        key(m, f, loc=reach, scale=(0.9, 1.08, 1.06))
        key(m, f + 4, loc=reach + FORWARD * 0.25, scale=1.0)
        key(m, f + 22, loc=rest)
        ease(m, "QUAD", "EASE_OUT")
        feet = Vector((rest.x, rest.y, 0.3))
        poof(T["dust"], f"CL_Dust{i}", feet - FORWARD * 0.5, f_go, 16, 0.55, (-1.4, 0, 0.5))
        for k in range(3):
            off = Vector((0, random.uniform(-0.9, 0.9), random.uniform(0.8, 3.4)))
            flying_piece(T["gold_line"], f"CL_Line{i}_{k}", feet + off + FORWARD * 1.2, FORWARD * 22, f_go + k, 7, 0.8)
        centre = Vector((reach.x, reach.y, HIP_Z))
        a0, a1 = (-95, 80) if i % 2 == 0 else (95, -80)  # alternating swings
        tilt = math.radians(8 if i % 2 == 0 else -8)
        slash(f"CL_Blade{i}", centre, f, 1 if i % 2 == 0 else -1)
        swoosh(f"CL_Smear{i}", centre - Vector((0, 0, 0.1)), (tilt, 0, 0), 3.0, a0, a1, 2.0, f - 3, f + 2, palette=CRIMSON, strength=2.2, tail=0.8)
        contact = Vector((d.location.x - 0.9, d.location.y, HIP_Z))
        impact_flash(f"CL_Impact{i}", contact, f, 1.25)
        burst(f"CL{i}", contact, FORWARD, f, 9, "gold_spike", cone=55, speed=(12, 20))
        burst(f"CL{i}e", contact, FORWARD, f, 4, "ember", cone=90, speed=(5, 10), size=(0.7, 1.0), life=(14, 22))
        coins(f"CL{i}c", contact, FORWARD, f, 4, cone=70, speed=(3, 6))
        pop_light(f"CL_Light{i}", contact, f, 550, color=GOLD_LIGHT)
        knock(d, dm, f, FORWARD, 0.35, 0.1)


# ======================================================================= 2. Potion Throw (RMB)
ORDER = ("red", "green", "blue")
LIQUID_LIGHT = {"red": (1.0, 0.35, 0.25), "green": (0.5, 1.0, 0.35), "blue": (0.4, 0.7, 1.0)}


def potion_selector(tag, head, f0, final, step=8):
    """The pick above his head: red, green and blue flasks in a row, the lit one swelling up with a gold
    ring behind it, the pick hopping along every `step` frames until it lands on `final`. Returns the
    throw frame and where the chosen flask sits."""
    slots = {kind: head + Vector(((i - 1) * 1.25, 0, 0.25 if i == 1 else 0.0)) for i, kind in enumerate(ORDER)}
    steps = next(s for s in range(4, 9) if ORDER[s % 3] == final)
    f_throw = f0 + 4 + steps * step
    flasks = {}
    for kind in ORDER:
        p = inst(T[f"potion_{kind}"], f"{tag}_Pick_{kind}")
        p.location = slots[kind]
        key(p, f0 - 1, scale=0.0)
        key(p, f0 + 3, scale=1.0)
        flasks[kind] = p
    ring = inst(T["ring_gold"], f"{tag}_PickRing")
    ring.rotation_euler = (math.radians(70), 0, 0)
    for s in range(steps + 1):
        fs = f0 + 4 + s * step
        lit = ORDER[s % 3]
        for kind, p in flasks.items():
            on = kind == lit
            size = 1.7 if on else 1.0
            key(p, fs, loc=slots[kind] + Vector((0, 0, 0.3 if on else 0.0)), scale=size * (1.2 if on else 1.0))
            key(p, fs + 3, scale=size)
        key(ring, fs, loc=slots[lit] + Vector((0, 0.3, 0.85)), scale=0.95)
        key(ring, fs + 3, scale=0.8)
        glint(f"{tag}_Tick{s}", slots[lit] + Vector((0.35, -0.3, 1.0)), fs, 0.45, 6)
    for kind, p in flasks.items():
        key(p, f_throw, scale=1.7 if kind == final else 1.0)
        key(p, f_throw + 1, scale=0.0 if kind == final else 1.0)
        key(p, f_throw + 5, scale=0.0)
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f0, f_throw + 5)
    key(ring, f_throw + 2, scale=0.0)
    ease(ring, "CONSTANT", paths=["location"])
    hide_outside(ring, f0 + 4, f_throw + 2)
    return f_throw, slots[final] + Vector((0, 0, 0.3))


def shatter(tag, at, f, kind):
    """The flask breaking: glass shards, a splash of its liquid, a flash in its colour."""
    debris(tag + "G", at, FORWARD, f, 9, "shard", cone=180, speed=(4, 8), size=(1.4, 1.9), up=(5, 8), life=(18, 26))
    debris(tag + "L", at, FORWARD, f, 9, f"drop_{kind}", cone=180, speed=(3, 7), size=(0.8, 1.3), up=(5, 9), life=(18, 28))
    glint(tag + "_Glint", at + Vector((0, -0.3, 0.6)), f, 1.0, 7)


def potion_station(base):
    """Cast: the pick cycles over his head; let go and the lit flask is lobbed. Red explodes, green
    breaks into a lingering cloud of poison gas (Toxin), blue splashes sticky goo (a 20% Slow)."""
    m = mammon("Mammon_Potion", base + Vector((-5.6, 0, 0)))
    rest = Vector(m.location)
    hold(m, 1)
    head = base + Vector((-5.6, 0, 5.2))
    targets = {"red": base + Vector((1.6, 4.6, 0)), "green": base + Vector((5.6, 0.6, 0)), "blue": base + Vector((1.6, -4.4, 0))}
    dummies = {kind: dummy(f"Dummy_Potion_{kind}", at) for kind, at in targets.items()}
    for d, dm in dummies.values():
        hold(d, 1)
    for n, (kind, f_cast) in enumerate((("red", 20), ("green", 135), ("blue", 250))):
        tag = f"PT{n}"
        f_throw, start = potion_selector(tag, head, f_cast, kind)
        # the throw: he winds back and slings it
        key(m, f_throw - 6, loc=rest, rot=(0, 0, 0))
        key(m, f_throw - 2, loc=rest - FORWARD * 0.3, rot=(0, math.radians(-12), 0))
        key(m, f_throw + 3, loc=rest + FORWARD * 0.4, rot=(0, math.radians(14), 0))
        key(m, f_throw + 16, loc=rest, rot=(0, 0, 0))
        ease(m, "QUAD", "EASE_OUT")
        ground = targets[kind]
        land = ground + Vector((-0.6, 0, 0.4))
        life = 27  # 0.45 s in the air
        flask = inst(T[f"potion_{kind}"], f"{tag}_Thrown")
        arc_flight(flask, start, land, f_throw, life, spin=(9, 3, 4), size=1.5)
        for fr in range(f_throw + 2, f_throw + life, 3):  # a few drops shed in flight
            t = (fr - f_throw) / life
            at = start.lerp(land, t) + Vector((0, 0, 4 * 2.3 * t * (1 - t)))
            flying_piece(T[f"drop_{kind}"], f"{tag}_Shed{fr}", at, Vector((0, 0, -3)), fr, 10, 0.7)
        f = f_throw + life
        shatter(tag, land, f, kind)
        d, dm = dummies[kind]
        away = Vector((ground.x - land.x, ground.y - land.y, 0)).normalized()
        until = min(f + 150, LOOP - 4)
        if kind == "red":
            explosion(tag + "X", land - Vector((0, 0, 0.4)), f, 2.6)
            knock(d, dm, f + 1, away, 0.9, 0.7)
        elif kind == "green":
            for i in range(12):
                a = i / 12 * math.tau + random.uniform(-0.3, 0.3)
                r = random.uniform(0.4, 2.3)
                at = land + Vector((math.cos(a) * r, math.sin(a) * r, random.uniform(0.0, 1.2)))
                life_g = random.randint(80, 110)
                linger(T[f"gas{i % 3}"], f"{tag}_Gas{i}", at, f + i % 4, life_g, random.uniform(0.9, 1.4),
                     (math.cos(a) * 0.9, math.sin(a) * 0.9, random.uniform(0.6, 1.4)))
            for fr in range(f + 4, f + 90, 4):
                a = random.uniform(0, math.tau)
                at = land + Vector((math.cos(a) * random.uniform(0, 2.0), math.sin(a) * random.uniform(0, 2.0), 0.3))
                flying_piece(T["bubble"], f"{tag}_Bub{fr}", at, Vector((0, 0, random.uniform(1.6, 2.6))), fr, 20, random.uniform(0.7, 1.2))
            ring_pulse(T["ring_poison"], tag + "_Wave", land + Vector((0, 0, 0.1)), f, 14, 0.3, 3.0)
            pop_light(tag + "_Light", land, f, 700, 20, LIQUID_LIGHT[kind])
            flash_dummy(dm, f + 2)
            toxin_mark(tag + "T", ground, f + 4, until)
        else:
            goo = inst(T["goo"], f"{tag}_Goo")
            goo.location = land - Vector((0, 0, 0.36))
            key(goo, f - 1, scale=0.0)
            key(goo, f, scale=(0.3, 0.3, 1))
            key(goo, f + 4, scale=(2.3, 2.3, 1.2))
            key(goo, f + 9, scale=(2.0, 2.0, 1))
            key(goo, min(f + 110, LOOP - 2), scale=(1.8, 1.8, 0.6))
            key(goo, min(f + 125, LOOP), scale=0.0)
            ease(goo, "QUAD", "EASE_OUT")
            hide_outside(goo, f, min(f + 125, LOOP))
            for i in range(4):
                a = i / 4 * math.tau + 0.5
                small = inst(T["goo"], f"{tag}_GooBit{i}")
                small.location = land + Vector((math.cos(a) * 2.3, math.sin(a) * 2.3, -0.36))
                key(small, f + 3, scale=0.0)
                key(small, f + 8, scale=(0.5, 0.5, 1))
                key(small, min(f + 115, LOOP), scale=0.0)
                ease(small, "QUAD", "EASE_OUT")
                hide_outside(small, f + 3, min(f + 115, LOOP))
            ring_pulse(T["ring_frost"], tag + "_Wave", land + Vector((0, 0, 0.1)), f, 14, 0.3, 3.0)
            for k in range(4):
                glint(f"{tag}_Sparkle{k}", land + Vector((random.uniform(-1.5, 1.5), random.uniform(-1.5, 1.5), random.uniform(0.3, 1.5))), f + 2 + k * 3, 0.5)
            pop_light(tag + "_Light", land, f, 700, 20, LIQUID_LIGHT[kind])
            flash_dummy(dm, f + 2)
            slow_mark(tag + "S", ground, f + 4, until)


# ======================================================================= 3. Dash (SPACE)
def ghost_at(name, at, f, life=12):
    """A gold afterimage of him left on the spot, fading."""
    ob = inst(T["ghost"], name)
    ob.location = at
    mat = M["ghost"].copy()
    ob.material_slots[0].link = "OBJECT"
    ob.material_slots[0].material = mat
    key_value(mat, "Fade", ((f, 0.6), (f + life, 0.0)), "QUAD")
    hide_outside(ob, f, f + life)


def dash_station(base):
    """A short, fast dash (0.2 s) along the held movement keys, or toward the cursor: gold afterimages
    strung along the path, a gold streak on the floor, coins spilling out behind him, dust kicked up
    at both ends."""
    m = mammon("Mammon_Dash", base + Vector((-5.5, -2.5, 0)))
    a = Vector(m.location)
    path = [a, a + Vector((8.0, 0, 0)), a + Vector((3.2, 5.0, 0)), a]
    hold(m, 1)
    for n, (p, q, f0) in enumerate(zip(path, path[1:], (40, 140, 240))):
        f1 = f0 + 12
        d = (q - p).normalized()
        key(m, f0 - 1, loc=p, scale=1.0)
        key(m, f0 + 1, scale=(1.12, 1.12, 0.86))
        key(m, f1, loc=q, scale=(0.9, 0.9, 1.12))
        key(m, f1 + 6, scale=1.0)
        ease(m, "QUAD", "EASE_OUT")
        for k, fr in enumerate(range(f0 + 1, f1 + 1, 3)):
            ghost_at(f"DA{n}_Ghost{k}", p.lerp(q, (fr - f0) / (f1 - f0)), fr)
        ob = link(bpy.data.objects.new(f"DA{n}_Streak", bpy.data.meshes.new(f"DA{n}_StreakMesh")))
        pts = [Vector((p.x, p.y, 0.04)).lerp(Vector((q.x, q.y, 0.04)), i / 12) for i in range(13)]
        path_ribbon(pts, 0.55).to_mesh(ob.data)
        mat = mat_strip(f"DA{n}_StreakMat", GOLD, 1.2, fade_u=False)
        ob.data.materials.append(mat)
        ob.visible_shadow = False
        key_value(mat, "Fade", ((f0, 0.0), (f0 + 3, 1.0), (f1 + 4, 0.8), (f1 + 24, 0.0)), "QUAD")
        hide_outside(ob, f0, f1 + 24)
        for k in range(5):  # coins spilling out behind him
            t = (k + 0.5) / 5
            at = p.lerp(q, t) + Vector((0, 0, 1.5))
            v = -d * random.uniform(1, 3) + Vector((random.uniform(-1.5, 1.5), random.uniform(-1.5, 1.5), random.uniform(4, 7)))
            lobbed(T["coin"], f"DA{n}_Coin{k}", at, v, f0 + round(t * 12), random.randint(26, 34), random.uniform(0.9, 1.2))
        for k in range(4):
            off = Vector((-d.y, d.x, 0)) * random.uniform(-0.9, 0.9) + Vector((0, 0, random.uniform(0.6, 3.6)))
            flying_piece(T["gold_line"], f"DA{n}_Line{k}", Vector((p.x, p.y, 0)) + off, d * 30, f0 + k, 8, 0.9)
        foot_p, foot_q = Vector((p.x, p.y, 0.3)), Vector((q.x, q.y, 0.3))
        for k in range(3):
            side = Vector((-d.y, d.x, 0)) * (k - 1) * 0.6
            poof(T["dust"], f"DA{n}_Kick{k}", foot_p - d * 0.4 + side, f0 + k, 18, 0.5, -d * 1.5 + Vector((0, 0, 0.5)))
            poof(T["dust"], f"DA{n}_Skid{k}", foot_q + d * 0.6 + side, f1 + k, 20, 0.6, d * 1.6 + Vector((0, 0, 0.6)))
        impact_flash(f"DA{n}_Pop", Vector((p.x, p.y, HIP_Z)), f0, 0.8)


# ======================================================================= 4. Golden Form (Q)
def golden_station(base, f_cast=30):
    """He turns to solid gold (no damage taken, can't move) and heals 10 over 2 s: a gold shell rises
    up him from the feet, glints run over it, heal pluses float up, coins orbit him. Then the shell
    cracks with light and bursts: gold shards, coins, gold billows and a shockwave hitting nearby
    enemies."""
    m = mammon("Mammon_Golden", base)
    rest = Vector(m.location)
    hold(m, 1)
    f_on = f_cast + 9
    f_end = f_cast + 120  # 2 s
    shell = inst(T["gold_shell"], "GF_Shell")
    shell.location = base
    key(shell, f_cast - 1, scale=(1.05, 1.05, 0.0))
    key(shell, f_on, scale=(1.05, 1.05, 1.0))
    key(shell, f_on + 3, scale=(1.1, 1.1, 1.04))
    key(shell, f_on + 7, scale=1.0)
    for i, f in enumerate(range(f_end - 20, f_end, 4)):  # trembling as it gives way
        key(shell, f, rot=(0, 0, 0.03 * (1 if i % 2 else -1)), scale=1.0 + 0.012 * i)
    key(shell, f_end, scale=1.1)
    ease(shell, "QUAD", "EASE_OUT")
    hide_outside(shell, f_cast, f_end)
    aura = inst(T["gold_aura"], "GF_Aura")
    aura.location = base - Vector((0, 0, 0.2))
    key(aura, f_on - 1, scale=0.0)
    key(aura, f_on + 4, scale=1.08)
    for i, f in enumerate(range(f_on + 14, f_end, 14)):
        key(aura, f, scale=1.0 if i % 2 else 1.06)
    key(aura, f_end, scale=1.2)
    ease(aura, "SINE", "EASE_IN_OUT")
    hide_outside(aura, f_on, f_end)
    # the gilding: a ring sweeping up him, a flash and sparks when it closes over his head
    ring = inst(T["ring_gold"], "GF_Sweep")
    key(ring, f_cast, loc=base + Vector((0, 0, 0.1)), scale=(1.3, 1.3, 0.8))
    key(ring, f_on, loc=base + Vector((0, 0, 4.7)), scale=(0.6, 0.6, 0.8))
    ease(ring, "QUAD", "EASE_IN")
    hide_outside(ring, f_cast, f_on)
    impact_flash("GF_Seal", base + Vector((0, -0.5, 4.2)), f_on, 1.1)
    burst("GFS", base + Vector((0, 0, 3.6)), FORWARD, f_on, 10, "gold_spike", cone=180, speed=(8, 14), lift=(0.0, 1.0))
    pop_light("GF_SealLight", base + Vector((0, 0, 3.5)), f_on, 700, 14, GOLD_LIGHT)
    # glints running over the gold
    for k, f in enumerate(range(f_on + 6, f_end - 10, 7)):
        a = random.uniform(-math.pi * 0.95, -math.pi * 0.05)  # on the camera's side
        at = base + Vector((math.cos(a) * 0.95, math.sin(a) * 0.95, random.uniform(0.8, 4.4)))
        glint(f"GF_Glint{k}", at, f, random.uniform(0.45, 0.75))
    # healing: +2 five times over the 2 s
    for k in range(5):
        f = f_on + 6 + k * 22
        p = inst(T["plus"], f"GF_Heal{k}")
        side = (k % 2 * 2 - 1) * random.uniform(0.6, 1.1)
        p.rotation_euler = (math.radians(-35), 0, 0)
        key(p, f - 1, scale=0.0)
        key(p, f, loc=base + Vector((side, -0.9, 2.4)), scale=0.4)
        key(p, f + 5, scale=1.15)
        key(p, f + 9, scale=1.0)
        key(p, f + 30, loc=base + Vector((side * 1.2, -0.9, 5.6)), scale=0.0)
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f, f + 30)
    # greed: coins orbiting him
    orbit = empty("GF_Orbit")
    orbit.location = base + Vector((0, 0, 2.4))
    key(orbit, f_on, rot=(0, 0, 0), scale=0.0)
    key(orbit, f_on + 8, scale=1.0)
    key(orbit, f_end - 2, rot=(0, 0, 1.6 * math.tau), scale=1.0)
    key(orbit, f_end, scale=1.3)
    ease(orbit, "LINEAR", paths=["rotation"])
    ease(orbit, "QUAD", "EASE_OUT", paths=["scale"])
    for i in range(6):
        a = i / 6 * math.tau
        c = inst(T["coin"], f"GF_OrbitCoin{i}")
        c.parent = orbit
        c.location = (math.cos(a) * 1.75, math.sin(a) * 1.75, 0.35 * math.sin(a * 2))
        c.rotation_euler = (math.radians(70), 0, a + math.pi / 2)
        c.scale = (1.3, 1.3, 1.3)
        hide_outside(c, f_on, f_end)
    # it gives way: cracks of light spreading over it
    for i in range(7):
        a = -math.pi * 0.15 - i / 6 * math.pi * 0.7
        cr = inst(T[f"gold_crack{i % 3}"], f"GF_Crack{i}")
        cr.location = base + Vector((math.cos(a) * 0.9, math.sin(a) * 0.9, 0.6 + (i % 3) * 1.1))
        cr.rotation_euler = (math.pi / 2, 0, a - math.pi / 2)
        f0 = f_end - 22 + i * 2
        key(cr, f0, scale=(1, 0.0, 1))
        key(cr, f_end, scale=(1.3, 1.0 + (i % 2) * 0.4, 1))
        ease(cr, "QUAD", "EASE_OUT")
        hide_outside(cr, f0, f_end)
    lt = light("GF_Glow", GOLD_LIGHT, location=base + Vector((0, -1.5, 2.5)))
    key_light(lt, ((f_on, 0), (f_on + 6, 250), (f_end - 22, 250), (f_end - 1, 900), (f_end, 3200), (f_end + 30, 0)))
    # the burst
    centre = base + Vector((0, 0, 2.2))
    impact_flash("GF_Burst", centre + Vector((0, -0.8, 0)), f_end, 3.0)
    debris("GFD", centre, FORWARD, f_end, 18, "gold_shard", cone=180, speed=(7, 13), size=(0.8, 1.4), up=(5, 10), life=(24, 34))
    coins("GFC", centre, FORWARD, f_end, 16, speed=(5, 10), up=(7, 12))
    burst("GFB", centre, FORWARD, f_end, 18, "gold_spike", cone=180, speed=(14, 24), lift=(-0.1, 0.9))
    for i in range(10):
        a = i / 10 * math.tau + random.uniform(-0.2, 0.2)
        out = Vector((math.cos(a), math.sin(a), 0))
        billow(f"GF_Billow{i}", T[f"billow_gold{i % 3}"], base + Vector((0, 0, 1.0)), base + out * random.uniform(2.6, 3.8) + Vector((0, 0, random.uniform(0.5, 1.8))),
               f_end + random.randint(0, 2), random.randint(6, 9), random.randint(26, 34), random.uniform(0.9, 1.2), out * 1.2 + Vector((0, 0, 0.8)))
    ring_pulse(T["ring_gold"], "GF_Wave", base + Vector((0, 0, 0.1)), f_end, 18, 0.6, 6.2)
    ring_pulse(T["ring_soot"], "GF_Wave2", base + Vector((0, 0, 0.08)), f_end + 3, 24, 0.6, 5.0)
    key(m, f_end - 1, scale=1.0)
    key(m, f_end + 3, scale=(1.15, 1.15, 0.85))
    key(m, f_end + 12, scale=1.0)
    ease(m, "QUAD", "EASE_OUT")
    for name, off in (("A", (3.4, 1.4)), ("B", (-3.0, -2.6))):
        ground = base + Vector((off[0], off[1], 0))
        d, dm = dummy("Dummy_Golden" + name, ground)
        hold(d, 1)
        away = Vector((off[0], off[1], 0)).normalized()
        knock(d, dm, f_end + 3, away, 1.0, 0.8)
        coins(f"GFH{name}", ground + Vector((0, 0, 2.2)), away, f_end + 3, 3, cone=60)


# ======================================================================= 5. Oil Slick (E)
def oil_station(base, f_cast=30):
    """A glob of black oil lobbed to the target point splats into a glossy puddle (violet sheen) with
    splatters round it. An enemy wading in gets coated (Oiled: 3 s, 20% slower)."""
    m = mammon("Mammon_Oil", base + Vector((-6.0, 0, 0)))
    rest = Vector(m.location)
    hold(m, 1)
    target = base + Vector((2.0, 0, 0))
    hand = base + Vector((-5.4, 0, 3.4))
    life = 24
    f_land = f_cast + life
    key(m, f_cast - 5, loc=rest, rot=(0, 0, 0))
    key(m, f_cast - 1, loc=rest - FORWARD * 0.3, rot=(0, math.radians(-12), 0))
    key(m, f_cast + 4, loc=rest + FORWARD * 0.4, rot=(0, math.radians(14), 0))
    key(m, f_cast + 18, loc=rest, rot=(0, 0, 0))
    ease(m, "QUAD", "EASE_OUT")
    glob = inst(T["oil_glob"], "OS_Glob")
    arc_flight(glob, hand, target + Vector((0, 0, 0.3)), f_cast, life, spin=(5, 2, 0), size=1.6)
    for fr in range(f_cast + 2, f_land, 3):
        t = (fr - f_cast) / life
        at = hand.lerp(target, t) + Vector((0, 0, 4 * 2.6 * t * (1 - t)))
        flying_piece(T["drop_oil"], f"OS_Shed{fr}", at, Vector((0, 0, -4)), fr, 10, 0.8)
    f_gone = LOOP - 10
    for k, (off, size) in enumerate((((0, 0), 2.9), ((2.5, 1.6), 0.7), ((-2.3, -1.7), 0.6), ((1.2, -2.6), 0.5), ((-1.6, 2.4), 0.45))):
        p = inst(T[f"oil_puddle{k % 3}"], f"OS_Puddle{k}")
        p.location = target + Vector((off[0], off[1], 0.02 + k * 0.005))
        p.rotation_euler = (0, 0, random.uniform(0, math.tau))
        f0 = f_land + (0 if k == 0 else 3 + k)
        key(p, f0 - 1, scale=0.0)
        key(p, f0, scale=(size * 0.3, size * 0.3, 1))
        key(p, f0 + 4, scale=(size * 1.2, size * 1.2, 1.4))
        key(p, f0 + 10, scale=(size, size, 1))
        key(p, f_gone - 30, scale=(size, size, 1))
        key(p, f_gone, scale=(0.0, 0.0, 1))
        ease(p, "QUAD", "EASE_OUT")
        hide_outside(p, f0, f_gone)
    debris("OSS", target + Vector((0, 0, 0.3)), FORWARD, f_land, 14, "drop_oil", cone=180, speed=(4, 9), size=(0.9, 1.5), up=(4, 7), life=(16, 24))
    ring_pulse(T["ring_oil"], "OS_Wave", target + Vector((0, 0, 0.1)), f_land, 14, 0.4, 3.6)
    impact_flash("OS_Splat", target + Vector((0, -0.4, 0.5)), f_land, 0.6)
    for k, f in enumerate(range(f_land + 12, f_gone - 30, 16)):  # the oil's sheen catching the light
        a = random.uniform(0, math.tau)
        glint(f"OS_Sheen{k}", target + Vector((math.cos(a) * random.uniform(0.4, 2.2), math.sin(a) * random.uniform(0.4, 2.2), 0.25)), f, 0.5)
    # an enemy walks into it, slows, and is coated
    d, dm = dummy("Dummy_Oil", base + Vector((2.0, 7.0, 0)))
    start = Vector(d.location)
    edge = start + Vector((0, -4.2, 0))
    stop = start + Vector((0, -6.0, 0))
    key(d, 1, loc=start)
    key(d, 100, loc=start)
    key(d, 122, loc=edge)
    key(d, 150, loc=stop)
    ease(d, "LINEAR")
    f_coat = 123
    debris("OSW", Vector((edge.x, edge.y, 0.3)), FORWARD, f_coat, 8, "drop_oil", cone=180, speed=(2, 5), size=(0.7, 1.1), up=(3, 6), life=(14, 20))
    flash_dummy(dm, f_coat)
    oiled_mark("OSO", Vector((stop.x, stop.y, 0)), 151, min(151 + 180, LOOP - 4))


# ======================================================================= 6. Flame Burst (R)
def flame_station(base, f_cast=40):
    """A 0.35 s wind-up (hellfire gathers into him, the ring of the blast fills on the floor), then a
    circular hellfire explosion: impact frame, a fireball mushrooming, billows rolling out, two rings
    of flame tongues, a shockwave. An Oiled enemy in it ignites: a burst of flame, then Burning for
    5 s (2 a second)."""
    m = mammon("Mammon_Flame", base)
    rest = Vector(m.location)
    f_boom = f_cast + 21
    radius = 5.5
    oiled_ground = base + Vector((3.8, 1.6, 0))
    plain_ground = base + Vector((-3.4, -2.4, 0))
    a, am = dummy("Dummy_FlameOiled", oiled_ground)
    b, bm_ = dummy("Dummy_FlamePlain", plain_ground)
    hold(a, 1)
    hold(b, 1)
    oiled_mark("FBO", oiled_ground, 4, f_boom + 2, ignited=True)
    key(m, 1, loc=rest, scale=1.0)
    key(m, f_cast, loc=rest, scale=1.0)
    key(m, f_boom - 4, loc=rest + Vector((0, 0, 0.8)), scale=(0.9, 0.9, 1.12))
    key(m, f_boom, loc=rest + Vector((0, 0, -0.3)), scale=(1.2, 1.2, 0.8))
    key(m, f_boom + 14, loc=rest, scale=1.0)
    ease(m, "QUAD", "EASE_OUT")
    cast_gather("FBG", base + Vector((0, 0, 2.6)), f_cast, f_boom - 2, "ember", 22, 4.2)
    tel = inst(T["ring_fire"], "FB_Telegraph")
    tel.location = base + Vector((0, 0, 0.06))
    key(tel, f_cast, scale=(0.4, 0.4, 0.5))
    key(tel, f_boom, scale=(radius, radius, 0.5))
    ease(tel, "QUAD", "EASE_OUT")
    hide_outside(tel, f_cast, f_boom)
    lt = light("FB_Charge", (1.0, 0.45, 0.15), location=base + Vector((0, 0, 1.2)))
    key_light(lt, ((f_cast, 0), (f_boom - 1, 600), (f_boom, 3400), (f_boom + 34, 0)))
    # the blast
    explosion("FBX", base, f_boom, 4.4, palette="fire", count=12, energy=2600)
    for ring_r, count, delay, height in ((2.4, 8, 0, 2.3), (4.8, 13, 4, 1.8)):
        for i in range(count):
            ang = i / count * math.tau + random.uniform(-0.15, 0.15) + ring_r
            at = base + Vector((math.cos(ang) * ring_r, math.sin(ang) * ring_r, 0))
            flame_pop(f"FB_Pillar{ring_r}_{i}", at, f_boom + delay + random.randint(0, 2), random.randint(22, 30), height * random.uniform(0.85, 1.15), yaw=ang + math.pi / 2)
    ring_pulse(T["ring_soot"], "FB_Wave2", base + Vector((0, 0, 0.08)), f_boom + 3, 26, 0.6, radius + 0.8)
    coins("FBC", base + Vector((0, 0, 1.2)), FORWARD, f_boom, 6, speed=(4, 8))
    # the plain enemy: just hit
    knock(b, bm_, f_boom + 3, (plain_ground - base).normalized(), 0.9, 0.8)
    # the oiled enemy: ignites
    f_ign = f_boom + 3
    knock(a, am, f_ign, (oiled_ground - base).normalized(), 0.5, 0.4)
    impact_flash("FB_Ignite", oiled_ground + Vector((0, -0.6, 2.6)), f_ign, 1.6)
    for i in range(6):
        ang = i / 6 * math.tau
        flame_pop(f"FB_Ignite{i}", oiled_ground + Vector((math.cos(ang) * 0.9, math.sin(ang) * 0.9, 0)), f_ign + i % 2, 18, 2.6, yaw=ang + math.pi / 2)
    burst("FBI", oiled_ground + Vector((0, 0, 2.4)), FORWARD, f_ign, 12, "ember_spike", cone=180, speed=(12, 20), lift=(0.2, 1.2))
    pop_light("FB_IgniteLight", oiled_ground + Vector((0, 0, 2.0)), f_ign, 1800, 20)
    burning("FBB", oiled_ground, f_ign + 8, min(f_ign + 8 + 300, LOOP - 2))


# ======================================================================= build all stations
cleave_station(STATIONS["Cleave"])
potion_station(STATIONS["Potion Throw"])
dash_station(STATIONS["Dash"])
golden_station(STATIONS["Golden Form"])
oil_station(STATIONS["Oil Slick"])
flame_station(STATIONS["Flame Burst"])

# bloom
ng = bpy.data.node_groups.new("Bloom", "CompositorNodeTree")
ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
rl = ng.nodes.new("CompositorNodeRLayers")
rl.scene = sc
glare = ng.nodes.new("CompositorNodeGlare")
for name, value in (("Type", "Bloom"), ("Threshold", 0.9), ("Size", 0.6), ("Strength", 0.45), ("Quality", "Medium")):
    if name in glare.inputs:
        glare.inputs[name].default_value = value
go = ng.nodes.new("NodeGroupOutput")
ng.links.new(rl.outputs["Image"], glare.inputs["Image"])
ng.links.new(glare.outputs["Image"], go.inputs[0])
sc.compositing_node_group = ng


def camera(name, location, target, lens):
    cam = link(bpy.data.objects.new(name, bpy.data.cameras.new(name)))
    cam.location = Vector(location)
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = lens
    return cam


overview = camera("Cam_Overview", (0, -52, 60), (0, -1, 0), 26)
for name, at in STATIONS.items():
    camera("Cam_" + name.replace(" ", ""), at + Vector((0, -20, 20)), at + Vector((0, 1.6, 1.4)), 36)
# the game camera (59 up, 32.3 back, 40 degree vertical field of view) over the Flame Burst
game = camera("Cam_Game", STATIONS["Flame Burst"] + Vector((0, -32.3, 59)), STATIONS["Flame Burst"], 30)
game.data.sensor_fit = "VERTICAL"
game.data.angle_y = math.radians(40)
sc.camera = overview

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "mammon_kit.blend"))
print("SAVED")

if STILLS:
    s = sc.render.image_settings
    if hasattr(s, "media_type"):
        s.media_type = "IMAGE"
    s.file_format = "PNG"
    sc.render.resolution_percentage = 60
    for f in (30, 66, 100, 150):
        sc.frame_set(f)
        sc.render.filepath = os.path.join(OUT, "stills", f"overview_{f:03d}.png")
        bpy.ops.render.render(write_still=True)
    print("STILLS DONE")
