"""Ability -> motif table. Edit freely: each entry is a list of (motif, params) drawn in order over the ground.

Motif names are the m_<name> functions in motifs.py; params are that function's keyword arguments.
Colour: the ability's Color (pal["main"]) unless a row overrides it with color=...; the corner studs and the
background's accent wash use the owning champion's Accent. Every ability id in AbilityDefinitions must appear.
"""

ABILITIES = {
    # ------------------------------------------------------------------ Vex (arcane, stars)
    "VexShard":        [("starshard", {})],
    "PiercingBolt":    [("bolt", {"a": -40, "pierce": True, "length": 1.9, "w": 0.1})],
    "ArcaneSnare":     [("orb", {"s": 0.85, "rings": 2, "sparks": 2})],
    "AstralBarrage":   [("starfall", {})],
    "PrismWard":       [("ward", {"prism": True})],
    "PhaseShift":      [("phase", {})],
    # ------------------------------------------------------------------ unowned / practice kit
    "Blink":           [("blink", {})],
    "ArcaneBolt":      [("orb", {"s": 0.65, "x": 0.25, "y": -0.2, "trail_a": -35, "sparks": 2})],
    "BrontStrike":     [("maul_swing", {})],
    "SeismicCleave":   [("cone", {"angle": 95, "a": -40, "cracks": True})],
    "Earthshatter":    [("eruption", {})],
    "CombatRoll":      [("roll", {})],
    "Shadowstep":      [("shadowstep", {})],
    "ShadowBlades":    [("fan", {"n": 5, "spread": 70, "kind": "blade"})],
    # ------------------------------------------------------------------ Bront (axe, shield, mountain)
    "BrontCleaves":    [("axe_combo", {})],
    "AxeThrow":        [("axe_spin", {})],
    "Bulwark":         [("shield", {"style": "tower", "material": "iron", "reflect": True})],
    "Charge":          [("charge", {})],
    "IronRally":       [("rally", {})],
    "BrontLeap":       [("leap", {})],
    # ------------------------------------------------------------------ Nyx (shadow blades)
    "ShadeCombo":      [("triple_stab", {})],
    "NyxDagger":       [("dagger_bounce", {})],
    "Fade":            [("fade", {})],
    "UmbralHook":      [("hook", {"a": -40, "chain": True, "material": "darksteel"})],
    "Nightfall":       [("smoke", {"moon": True, "eye": True, "y": 0.25})],
    "EvasiveDash":     [("shadow_shift", {})],
    # ------------------------------------------------------------------ Liora (alchemist healer)
    "VenomDart":       [("venom", {})],
    "MendingFlask":    [("healing_flask", {})],
    "PurifyingFlash":  [("purify", {})],
    "Petrify":         [("petrify", {})],
    "Tumble":          [("roll", {"leaf": True})],
    "Sanctuary":       [("sanctuary", {})],
    # ------------------------------------------------------------------ Korrin (fire fists)
    "KorrinJab":       [("jab", {})],
    "SearingHaymaker": [("haymaker", {})],
    "KindlingGuard":   [("kindling_guard", {})],
    "CinderChain":     [("hook_fire", {})],
    "Eruption":        [("ground_slam", {})],
    "BlazeRush":       [("blaze_rush", {})],
    # ------------------------------------------------------------------ Thessa (storm)
    "SparkBolt":       [("spark_bolt", {})],
    "ForkedLightning": [("forked", {})],
    "StormWall":       [("wall", {"kind": "energy"})],
    "PylonToss":       [("pylon_toss", {})],
    "Thunderhead":     [("cloud", {"bolts": 3, "y": -0.35})],
    "StaticStep":      [("static_step", {})],
    # ------------------------------------------------------------------ Maren (tide healer)
    "TideOrb":         [("tide_orb", {})],
    "Undertow":        [("undertow", {})],
    "RiptideBubble":   [("riptide", {})],
    "Whirlpool":       [("whirlpool", {"arms": 4})],
    "HighTide":        [("high_tide", {})],
    "Surf":            [("surf", {})],
    # ------------------------------------------------------------------ Mammon (gold alchemist)
    "GildedRend":      [("slash", {"a": -35, "n": 3, "claw": True, "gap": 0.38, "w": 0.16}), ("coin", {"s": 0.2, "x": 0.62, "y": 0.62})],
    "AlchemistsGamble": [("potions3", {})],
    "CoinRush":        [("dash", {"a": -25, "chevrons": 2, "coins": True})],
    "MidasHoard":      [("statue", {})],
    "BlackTithe":      [("oil", {})],
    "GildedPyre":      [("fire_ring", {})],
    # ------------------------------------------------------------------ Plutus (crystal warden)
    "CovetousStaff":   [("staff", {"a": -45})],
    "CrystalBarrage":  [("shard", {"s": 0.75, "x": 0.05, "a": -40, "n": 4, "gap": 0.6})],
    "Burrow":          [("burrow", {})],
    "CrystalBulwark":  [("crystals", {"n": 9, "ring_": True})],
    "AvariceAura":     [("aura", {})],
    "Shatterquake":    [("cone", {"angle": 70, "a": -40, "spikes": True})],
    # ------------------------------------------------------------------ Ostra (dawn healer)
    "OstraRay":        [("beam", {})],
    "MorningBloom":    [("flower", {"s": 0.95, "petals": 8, "layers": 2})],
    "Dawnlink":        [("tether", {})],
    "Daybreak":        [("sun_cone", {})],
    "SecondSunrise":   [("rising_sun", {})],
    "Sunstep":         [("dash", {"a": -25, "chevrons": 2, "petals": True})],
    # ------------------------------------------------------------------ Ariadne (thread)
    "AriadneNeedle":   [("needle", {"x": 0.1, "y": -0.05})],
    "Spindle":         [("planted_spindle", {})],
    "Snap":            [("snap", {})],
    "Reel":            [("reel", {})],
    "Labyrinth":       [("labyrinth", {})],
    "SilkSwing":       [("silk_swing", {})],
    # ------------------------------------------------------------------ Oren (ink blade)
    "OrenBrushstroke": [("brush", {"strokes": 3})],
    "Riposte":         [("enso", {})],
    "InkLunge":        [("ink_lunge", {})],
    "Seal":            [("seal", {})],
    "FinalCalligraphy": [("flicker", {})],
    "InkStep":         [("ink_pool", {})],
    # ------------------------------------------------------------------ Khepri (scarab, sand)
    "ScarabMaul":      [("maul_scarab", {})],
    "Sandwall":        [("wall", {"kind": "sandstone", "curved": True})],
    "DuneShell":       [("dune_shell", {})],
    "Sinkhole":        [("sinkhole", {})],
    "RollingSun":      [("rolling_sun", {})],
    "SandSurge":       [("sand_surge", {})],
    # ------------------------------------------------------------------ Skadi (frost)
    "FrostJavelin":    [("frost_javelin", {})],
    "GlacialShard":    [("shatter", {})],
    "FrostSentinel":   [("frost_owl", {})],
    "AvalancheStep":   [("glide", {"back": True})],
    "Fimbulwinter":    [("blizzard", {})],
    "Glide":           [("glide", {})],
    # ------------------------------------------------------------------ Lyra (song)
    "NoteShot":        [("note_shot", {})],
    "Chorus":          [("chorus", {})],
    "Crescendo":       [("crescendo", {})],
    "Discord":         [("discord", {})],
    "GrandFinale":     [("lyre", {"s": 0.9, "burst": True})],
    "Waltz":           [("waltz", {})],
    # ------------------------------------------------------------------ Tamamo (fox)
    "FoxfireWisp":     [("wisp", {})],
    "KitsuneBi":       [("lanterns3", {})],
    "MirrorFox":       [("mirror_fox", {})],
    "FoxMaskCharm":    [("fox_mask", {"s": 0.82, "hearts": True})],
    "ShrineGates":     [("torii", {"s": 0.82, "n": 3, "x": -0.15, "y": 0.15})],
    "SwapStep":        [("swap", {})],
}

# Optional per-ability ground colour (otherwise the ability's Color). Used where the Color alone is too pale/dark.
GROUND = {
    "Petrify": (120, 140, 150),
    "PurifyingFlash": (150, 190, 255),
    "Burrow": (150, 120, 90),
    "MirrorFox": (90, 170, 255),
    "Nightfall": (90, 60, 160),
}
