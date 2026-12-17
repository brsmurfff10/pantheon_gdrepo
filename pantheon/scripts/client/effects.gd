class_name Effects
extends Node3D
## Cosmetic presentation of server combat events (port of EffectsController). Nothing here affects
## gameplay outcomes, except the joined client's solid copy of ring walls (see _wall_body_raised).
## Projectiles are simulated locally from (Origin, Direction, Speed, StartTime) so they need no per-frame
## replication; the server's ProjectileEnded event decides where they actually stop.
## Generic effects are glowing particle sprites (GlowFx); ToonFx supplies the segmented floor rings and
## parts used by telegraphs. Per-champion flavour lives in THEMES; the champion modules draw their kits
## where EffectsController called them, each guarded by its `ready` (Luau `.Ready`).
## Event data names combatants by cid: fx.combatant(cid) is the Combatant (its position is the root).

# Vex's projectiles and the VexFx style each uses (casts use the same kinds).
const VEX_PROJECTILES := {"VexShard": "Star", "PiercingBolt": "Lance", "ArcaneSnare": "Snare"}
# Liora's projectiles and the LioraFx style each uses (casts use the same kinds).
const LIORA_PROJECTILES := {"VenomDart": "Orb", "Petrify": "Arrow"}
# Korrin's wind-ups with their own KorrinFx cast (drawn on top of the usual telegraph).
const KORRIN_CASTS := {"SearingHaymaker": "Haymaker", "CinderChain": "Chain", "Eruption": "Eruption", "BlazeRush": "Rush"}
# Thessa's projectiles (by ability; her forks by the projectile's Style) and wind-ups.
const THESSA_PROJECTILES := {"SparkBolt": "Spark", "ForkedLightning": "Heavy"}
const THESSA_CASTS := {"ForkedLightning": "Fork"}
# Maren's projectile and wind-ups (her wind-ups draw their own hand gather).
const MAREN_PROJECTILES := {"TideOrb": true}
const MAREN_CASTS := {"TideOrb": "Orb", "Undertow": "Undertow", "HighTide": "Tide"}
# Abilities with their own dedicated projectile effect (no explosion on hit).
const DAGGER_ABILITIES := {"NyxDagger": true, "ShadowBlades": true, "UmbralHook": true}
# Hooks also draw a tether from the caster to the blade, and to the anchor while pulling.
const HOOK_ABILITIES := {"UmbralHook": true}
const TETHER_TEXTURE := "rbxassetid://79626073838039"

const FLOOR_LAYER := {"Marker": 0.05, "Telegraph": 0.07, "Fill": 0.09}

const COLORS := {
	"DamageDealt": Color8(255, 236, 140),
	"DamageTaken": Color8(255, 90, 90),
	"Absorbed": Color8(150, 210, 255),
	"Heal": Color8(120, 240, 140),
	"Status": Color8(255, 200, 90),
	"Neutral": Color8(235, 235, 245),
	"Fizzle": Color8(150, 150, 160),
}

# Per-champion flavour: Smoke tints the smoke in every glow effect; Dusty adds kicked-up dust to melee
# swings (earthy champions).
const THEMES := {
	"Vex": {"Smoke": Color8(70, 45, 120)},
	"Bront": {"Smoke": Color8(125, 100, 72), "Dusty": true},
	"Nyx": {"Smoke": Color8(40, 26, 62)},
	"Liora": {"Smoke": Color8(70, 96, 84)},
	"Korrin": {"Smoke": Color8(70, 50, 42), "Dusty": true},
	"Thessa": {"Smoke": Color8(46, 50, 76)},
}
const DEFAULT_THEME := {"Smoke": Color8(90, 90, 100)}

# Searing Haymaker lands the moment its cast ends: no warning stage, just the impact.
const INSTANT_AREAS := {"SearingHaymaker": true}

const POISON_COLOR := Color8(140, 235, 80)
const POISON_BUBBLE := "rbxassetid://107282696611538" # soft round mote
const STONE_COLOR := Color8(150, 150, 155)
# champions whose module drives its Blender body's looks itself (_tint_body leaves their ToonBody alone)
const TINT_OWN_BODY := {"Plutus": true, "Mammon": true, "TamamoClone": true} # TamamoFx: the clone shows see-through to her team
const PHASE_FOG := "rbxassetid://120009489169857"
const PHASE_MOTE := "rbxassetid://107282696611538"
const HEAD_HEIGHT := 2.25 # the body's head above its root (Roblox BillboardGuis are adorned to the Head)

var client
var fx: FxWorld # the effect runtime every module draws with (the Roblox effects folder)
var glow := GlowFx.new()
var toon := ToonFx.new()
var vex := VexFx.new()
# Untyped: these modules are ported separately; their functions are called by the PORTING.md API rule.
var liora = LioraFx.new()
var korrin = KorrinFx.new()
var thessa = ThessaFx.new()
var maren = MarenFx.new()
var dagger = NyxDaggerFx.new()
var nightfall = NightfallFx.new()
# Mammon's and Plutus' kits draw their own events (handle) ahead of the generic effects.
var mammon = MammonFx.new()
var plutus = PlutusFx.new()
# Ostra's kit is drawn entirely from her Blender exports (OstraFx.handle, ahead of the generic effects).
var ostra = OstraFx.new()
# Ariadne's kit: her Blender exports plus live-posed threads (AriadneFx.handle, ahead of the generic effects).
var ariadne = AriadneFx.new()
# Oren's kit: his Blender exports, his model's arm + brush-sword posed live (OrenFx.handle, ahead of the generic effects).
var oren = OrenFx.new()
# Khepri's kit: his Blender exports, his model's arms + maul posed live (KhepriFx.handle, ahead of the other modules).
var khepri = KhepriFx.new()
# Skadi's kit: her Blender exports, her model's arm + javelin + cloak posed live (SkadiFx.handle, ahead of the other modules).
var skadi = SkadiFx.new()
# Lyra's kit: her Blender exports, the beat ring + statuses (LyraFx.handle, ahead of the other modules; BodyAnim poses her).
var lyra = LyraFx.new()
# Tamamo's kit: her Blender exports, tails shown per attr Tails, the clone's ally-only tell (TamamoFx.handle, ahead of the other modules).
var tamamo = TamamoFx.new()
# Bront's kit: his Blender exports (BrontFx.handle, ahead of the other modules; BodyAnim poses his body).
var bront = BrontFx.new()
# Skillshot cast indicators: a charge-up light at the caster's hand / weapon tip, shown to everyone.
var cast_indicators := CastIndicators.new()

var _handlers: Dictionary = {}
var _ability_themes: Dictionary = {}
# id -> {Glow, Dagger, Vex, Liora, Korrin, Thessa, Maren (exactly one set), Tether, AbilityId, Owner (cid),
# Origin, Direction, Speed, Range, StartTime}
var _projectiles: Dictionary = {}
# Telegraphs follow their caster during the wind-up. Casts aim where the cursor is when they finish (late
# aim), so lines and cones turn with the caster's live facing, and the caster's own ground-area marker
# follows their cursor. Each part has an Offset relative to the floor frame returned by Locate. Update
# animates anything that depends on cast progress (0..1); Extras are freed with the telegraph; OnRemove runs
# whenever it is removed; OnComplete only when the cast runs to its end.
# {Parts: [{Part, Offset}], Root: Combatant, Locate: Callable, StartsAt, EndsAt, Extras, Update, OnRemove, OnComplete}
var _telegraphs: Array = []
# A zone shows either Nyx's fog pool (Pool) or the generic dome and aura (Parts, Aura).
var _zones: Dictionary = {}
var _guards: Dictionary = {} # caster cid -> Kindling Guard stance (KorrinFx.new_guard)
var _aim_previews: Dictionary = {} # slot -> telegraph
var _walls: Dictionary = {} # wall id -> {Visual, Body}
var _pools: Dictionary = {} # oil pool id -> part (fallback look while MammonFx is not ready)
var _overlay: Control # cast bars and counter labels (BillboardGuis anchored to the health bar)


## A BillboardGui stand-in drawn on the overlay above a combatant's health bar: a cast bar or "COUNTER".
class Billboard extends Node:
	var caster: Combatant
	var text := ""
	var color := Color.WHITE
	var progress := 0.0
	var counter := false
	var born := 0.0


func _init(owner_client) -> void:
	client = owner_client
	name = "Effects"


func _ready() -> void:
	fx = FxWorld.new(client)
	add_child(fx)
	for module in [toon, glow, dagger, nightfall, vex, liora, korrin, thessa, maren, mammon, plutus, ostra, ariadne, oren, khepri, bront, skadi, lyra, tamamo]:
		module.init(fx)
	cast_indicators.name = "CastIndicators"
	fx.add_child(cast_indicators)
	cast_indicators.init(fx)
	for champion_id in THEMES:
		for ability_id in Defs.champion(champion_id).get("Abilities", {}).values():
			_ability_themes[ability_id] = THEMES[champion_id]
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	_overlay = Control.new()
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	layer.add_child(_overlay)
	_handlers = {
		"CastStarted": _on_cast_started, "ConeStrike": _on_cone_strike, "ZoneCreated": _on_zone_created,
		"ZoneEnded": _on_zone_ended, "HookPull": _on_hook_pull, "ForcedMovement": _on_forced_movement,
		"AreaMarked": _on_area_marked, "AreaTelegraph": _on_area_telegraph, "AreaImpact": _on_area_impact,
		"ProjectileSpawned": _on_projectile_spawned, "ProjectileEnded": _on_projectile_ended, "Damage": _on_damage,
		"Heal": _on_heal, "CounterStarted": _on_counter_started, "LeapStarted": _on_leap_started,
		"LeapLanded": _on_leap_landed, "TeamShield": _on_team_shield, "SelfShield": _on_self_shield,
		"SplashThrown": _on_splash_thrown, "SplashLanded": _on_splash_landed, "Cleansed": _on_cleansed,
		"Hasted": _on_hasted, "PetrifyEnded": _on_petrify_ended, "MarkStacks": _on_mark_stacks,
		"CounterEnded": _on_counter_ended, "DashCollided": _on_dash_collided, "RodPlanted": _on_rod_planted,
		"RodRemoved": _on_rod_removed, "RodMoved": _on_rod_moved, "RodThrown": _on_rod_thrown,
		"RodDetonated": _on_rod_detonated, "StormCalled": _on_storm_called, "BarrierRaised": _on_barrier_raised,
		"DomeRaised": _on_dome_raised, "BarrierHit": _on_barrier_hit, "WhirlpoolOpened": _on_whirlpool_opened,
		"WhirlpoolBurst": _on_whirlpool_burst, "CounterLunge": _on_counter_lunge, "TargetPulled": _on_target_pulled,
		"ScorchConsumed": _on_scorch_consumed, "Countered": _on_countered, "Vanished": _on_vanished,
		"PhaseStarted": _on_phase_started, "Immune": _on_immune, "StatusApplied": _on_status_applied,
		"CastCancelled": _on_cast_cancelled, "Interrupted": _on_interrupted, "Dash": _on_dash, "Death": _on_death,
	}
	client.dash.started.connect(func(definition: Dictionary, origin: Vector3, destination: Vector3):
		_charge_lane(client.local_body(), definition, origin, destination, definition.Dash.Startup))
	client.dash.collided.connect(func(definition: Dictionary, enemy: Combatant, direction: Vector3):
		_dash_impact(definition.Id, enemy, direction))


## Client calls this for every server event.
func on_event(kind: String, data: Dictionary) -> void:
	# gameplay: a joined client's solid copy of ring walls, whoever draws them
	if kind == "WallRaised":
		_wall_body_raised(data)
	elif kind == "WallLowered":
		_wall_lowered(int(data.Id))
	elif kind == "SandwallRaised":
		_sandwall_body_raised(data)
	elif kind == "SandwallLowered":
		var sand = _sandwalls.get(int(data.Id))
		_sandwalls.erase(int(data.Id))
		if sand != null and is_instance_valid(sand):
			sand.queue_free()
	# the toon bodies' cast / attack poses (every champion; before the kit modules, which may claim the event)
	BodyAnim.on_event(kind, data)
	# the skillshot cast indicators read casts / releases / interrupts but never claim an event
	cast_indicators.on_event(kind, data)
	if bront.ready and bront.handle(kind, data):
		return
	if skadi.ready and skadi.handle(kind, data):
		return
	if lyra.ready and lyra.handle(kind, data):
		return
	if tamamo.ready and tamamo.handle(kind, data):
		return
	if khepri.ready and khepri.handle(kind, data):
		return
	if mammon.ready and mammon.handle(kind, data):
		return
	if plutus.ready and plutus.handle(kind, data):
		return
	if ostra.ready and ostra.handle(kind, data):
		return
	if ariadne.ready and ariadne.handle(kind, data):
		return
	if oren.ready and oren.handle(kind, data):
		return
	_fallback(kind, data)
	var handler = _handlers.get(kind)
	if handler != null:
		handler.call(data)


# ======================================================================= helpers

func _vex_style(ability_id) -> String:
	return VEX_PROJECTILES.get(ability_id, "") if vex.ready and ability_id != null else ""


func _liora_style(ability_id) -> String:
	return LIORA_PROJECTILES.get(ability_id, "") if liora.ready and ability_id != null else ""


func _korrin_cast(ability_id) -> String:
	return KORRIN_CASTS.get(ability_id, "") if korrin.ready and ability_id != null else ""


func _thessa_style(ability_id, style) -> String:
	if not thessa.ready or ability_id == null or not THESSA_PROJECTILES.has(ability_id):
		return ""
	return "Fork" if style == "Fork" else THESSA_PROJECTILES[ability_id]


func _maren_style(ability_id) -> bool:
	return maren.ready and ability_id != null and MAREN_PROJECTILES.get(ability_id, false) == true


func _dagger_style(ability_id) -> bool:
	return dagger.ready and ability_id != null and DAGGER_ABILITIES.get(ability_id, false) == true


func _theme_for(ability_id) -> Dictionary:
	return _ability_themes.get(ability_id, DEFAULT_THEME) if ability_id != null else DEFAULT_THEME


func _smoke(ability_id) -> Color:
	return _theme_for(ability_id).Smoke


func _ability_color(ability_id) -> Color:
	var definition := Defs.ability(str(ability_id)) if ability_id != null else {}
	return definition.get("Color", COLORS.Neutral)


func _floor_y() -> float:
	return Config.ARENA.FloorY


func _floor_point(position: Vector3, layer: float) -> Vector3:
	return Vector3(position.x, Config.ARENA.FloorY + layer, position.z)


func _floor_frame(position: Vector3, direction: Vector3, layer: float) -> Transform3D:
	var base := _floor_point(position, layer)
	return FxLib.look_at(base, base + direction)


## A combatant still in the world (Luau: root and root.Parent).
func _alive(c) -> bool:
	return c != null and is_instance_valid(c) and not c.removed


## The combatants of a cid list from a server event that are still in the world (Luau rootsOf).
func _roots_of(cids) -> Array:
	var roots := []
	for cid in (cids if cids != null else []):
		var c := fx.combatant(cid)
		if _alive(c):
			roots.append(c)
	return roots


func _cosmetic_part(props: Dictionary) -> FxPart:
	return toon.part(props)


func _flash(c: Combatant, color: Color) -> void:
	fx.flash(c, color)


func _disk(position: Vector3, radius: float, color: Color, transparency: float, layer: float) -> FxPart:
	return _cosmetic_part({
		"Name": "Disk", "Shape": "Cylinder", "Size": Vector3(0.05, radius * 2, radius * 2),
		"CFrame": FxLib.cf(_floor_point(position, layer)) * FxLib.angles(0, 0, deg_to_rad(90)),
		"Color": color, "Transparency": transparency,
	})


## Thin circular outline built from short segments (parts cannot be hollow).
func _outline(position: Vector3, radius: float, color: Color, lifetime: float) -> void:
	var count := clampi(floori(radius * 4), 16, 40)
	var parts := toon.new_ring(count, color, 0.1)
	toon.place_ring(parts, _floor_point(position, FLOOR_LAYER.Marker), radius, 0.35)
	for p in parts:
		fx.debris(p, lifetime)


## Fan of thin blades approximating a cone. Offsets are relative to a frame at the cone's apex looking
## along its direction.
func _cone_blades(range_: float, angle: float, color: Color, transparency: float) -> Array:
	var count := maxi(ceili(angle / 9.0), 2) + 1
	var blades := []
	for i in range(count):
		var yaw := deg_to_rad(-angle / 2.0 + angle * i / (count - 1))
		var edge := i == 0 or i == count - 1
		var p := _cosmetic_part({"Name": "ConeBlade", "Size": Vector3(0.3 if edge else 0.2, 0.05, range_), "Color": color,
			"Transparency": transparency * 0.5 if edge else transparency})
		blades.append({"Part": p, "Offset": FxLib.angles(0, -yaw, 0) * FxLib.cfxyz(0, 0, -range_ / 2.0)})
	return blades


## Floating combat text above a combatant: pops in oversized, snaps to size, rises and fades.
func _floating_text(c, text: String, color: Color, scale: float) -> void:
	if not _alive(c):
		return
	var label := Label3D.new()
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.render_priority = 10
	label.outline_render_priority = 9
	label.font_size = 64
	label.outline_size = 14
	label.modulate = color
	label.outline_modulate = Color(0, 0, 0, 0.75)
	# a BillboardGui keeps its pixel size at any distance: about 34 px tall at scale 1 (FOV 40)
	label.fixed_size = true
	label.pixel_size = 0.00045 * scale
	fx.add_child(label)
	var run := {"Anchor": c.global_position}
	var offset := Vector3((randf() - 0.5) * 2, 2.2 + HEAD_HEIGHT, 0)
	var born := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := Sched.clock() - born
		if t >= 0.8 or not is_instance_valid(label):
			conn.stop()
			if is_instance_valid(label):
				label.queue_free()
			return
		if _alive(c):
			run.Anchor = c.global_position
		var rise := 2.5 * FxLib.ease("Quad", "Out", t / 0.75)
		var fade := FxLib.ease("Quad", "In", t / 0.75)
		label.global_position = run.Anchor + offset + Vector3(0, rise, 0)
		label.scale = Vector3.ONE * lerpf(1.6, 1.0, FxLib.ease("Back", "Out", t / 0.18))
		label.modulate.a = 1.0 - fade
		label.outline_modulate.a = 0.75 * (1.0 - fade)
	conn.fn.call(0.0)


## Where a combatant is aiming, on the floor plane. Our own telegraphs follow the cursor direction itself
## and track the mouse exactly; anyone else's follow their facing.
func _flat_facing(root: Combatant) -> Vector3:
	if root == client.local_body():
		return client.aim_direction()
	return root.facing()


func _cast_progress(telegraph: Dictionary) -> float:
	var span: float = telegraph.EndsAt - telegraph.StartsAt
	return clampf((Sched.clock() - telegraph.StartsAt) / span, 0.0, 1.0) if span > 0.0 else 1.0


func _place_telegraph(telegraph: Dictionary) -> void:
	var frame: Transform3D = telegraph.Locate.call()
	for entry in telegraph.Parts:
		if is_instance_valid(entry.Part):
			entry.Part.cframe = frame * entry.Offset
	if telegraph.get("Update") != null:
		telegraph.Update.call(_cast_progress(telegraph), frame)


## Registers a telegraph and places it immediately so it never shows a frame at the origin.
func _add_telegraph(telegraph: Dictionary) -> void:
	_telegraphs.append(telegraph)
	_place_telegraph(telegraph)


func _destroy_telegraph(telegraph: Dictionary) -> void:
	for entry in telegraph.Parts:
		if is_instance_valid(entry.Part):
			entry.Part.queue_free()
	for node in telegraph.get("Extras", []):
		if is_instance_valid(node):
			node.queue_free()
	if telegraph.get("OnRemove") != null:
		telegraph.OnRemove.call()


func _clear_telegraphs(caster) -> void:
	for i in range(_telegraphs.size() - 1, -1, -1):
		if _telegraphs[i].Root == caster:
			var telegraph: Dictionary = _telegraphs[i]
			_telegraphs.remove_at(i)
			_destroy_telegraph(telegraph)


func _facing_locator(root: Combatant) -> Callable:
	return func(): return _floor_frame(root.global_position, _flat_facing(root), FLOOR_LAYER.Telegraph)


func _hand_point(root: Combatant) -> Vector3:
	return root.global_position + _flat_facing(root) * 1.7 + Vector3(0, 0.3, 0)


## A telegraph that only runs a module cast ({Parts, Update}) over the wind-up. own_hand: CastIndicators draws
## this ability's hand charge-up, so only the module's floor preview parts (its Preview list) are kept.
func _module_cast(root: Combatant, cast: Dictionary, duration: float, own_hand := false) -> void:
	var now := Sched.clock()
	var update: Callable = cast.Update
	if own_hand:
		var keep: Array = cast.get("Preview", [])
		for part in cast.Parts:
			if is_instance_valid(part) and not keep.has(part):
				part.visible = false
	# a module's floor lane / reach ring is a cast preview: hidden from enemies (FxWorld.sees_cast_preview)
	if not fx.sees_cast_preview(root):
		for part in cast.get("Preview", []):
			if is_instance_valid(part):
				part.visible = false
	_add_telegraph({
		"Parts": [], "Extras": cast.Parts, "Root": root, "Locate": _facing_locator(root), "StartsAt": now,
		"EndsAt": now + duration,
		"Update": func(progress: float, _frame): update.call(progress, root.global_position, _flat_facing(root)),
	})


## A child frame at a combatant's root (Luau: an Attachment on the HumanoidRootPart).
func _root_attachment(c: Combatant, attachment_name: String) -> Node3D:
	var a := Node3D.new()
	a.name = attachment_name
	c.add_child(a)
	return a


## An attachment on a module handle's part (FxPart or any Node3D).
func _attach(node: Node3D) -> Node3D:
	if node is FxPart:
		return node.attachment()
	var a := Node3D.new()
	node.add_child(a)
	return a


# ======================================================================= casts

## Cast bar shown above the health bar of anyone who is casting, visible to everyone.
func _cast_bar(caster: Combatant, label: String, color: Color) -> Billboard:
	var bar := Billboard.new()
	bar.name = "CastBar"
	bar.caster = caster
	bar.text = label
	bar.color = color
	bar.born = Sched.clock()
	add_child(bar)
	return bar


## Universal wind-up shown for every cast with a cast time, to everyone: a ring that closes in on the caster
## as the cast completes, energy gathering at their hand, and a cast bar. When the cast completes the energy
## pops. with_gather = false for abilities that draw their own hand wind-up.
func _cast_indicator(caster: Combatant, root: Combatant, definition: Dictionary, duration: float, with_gather: bool) -> void:
	var color: Color = definition.Color
	var ring := toon.new_ring(16, color, 0.15)
	var gather = glow.new_gather(color, _hand_point(root)) if with_gather else null
	var bar := _cast_bar(caster, definition.get("DisplayName", definition.get("Id", "")), color)
	var extras: Array = [gather.Part] if gather != null else []
	extras.append_array(ring)
	extras.append(bar)
	var now := Sched.clock()
	var ability_id = definition.get("Id")
	var update := func(progress: float, _frame):
		toon.place_ring(ring, _floor_point(root.global_position, FLOOR_LAYER.Marker), 4.5 - 3 * progress, 0.25 + 0.4 * progress, Sched.clock() * 1.5)
		if gather != null:
			glow.update_gather(gather, _hand_point(root), progress)
		bar.progress = progress
	var complete := func():
		if gather != null and _alive(root):
			glow.impact(_hand_point(root), color, 0.4, _smoke(ability_id))
	_add_telegraph({
		"Parts": [], "Root": root, "Locate": _facing_locator(root), "StartsAt": now, "EndsAt": now + duration,
		"Extras": extras, "Update": update, "OnComplete": complete,
	})


## Long danger line for telegraphed projectiles and charges: outlined lane whose fill races to the far end
## as the cast completes. locate defaults to following the caster's facing.
func _line_telegraph(root: Combatant, length: float, width: float, color: Color, duration: float, locate := Callable()) -> void:
	var base := _cosmetic_part({"Name": "LineBase", "Size": Vector3(width, 0.05, length), "Color": color, "Transparency": 0.82})
	var left := _cosmetic_part({"Name": "LineRail", "Size": Vector3(0.18, 0.05, length), "Color": color, "Transparency": 0.15})
	var right := _cosmetic_part({"Name": "LineRail", "Size": Vector3(0.18, 0.05, length), "Color": color, "Transparency": 0.15})
	var fill := _cosmetic_part({"Name": "LineFill", "Size": Vector3(width - 0.3, 0.05, 0.05), "Color": color, "Transparency": 0.45})
	var now := Sched.clock()
	var update := func(progress: float, frame: Transform3D):
		var filled := maxf(length * progress, 0.05)
		fill.size = Vector3(width - 0.3, 0.05, filled)
		fill.cframe = frame * FxLib.cfxyz(0, 0.02, -filled / 2.0)
	_add_telegraph({
		"Parts": [
			{"Part": base, "Offset": FxLib.cfxyz(0, 0, -length / 2.0)},
			{"Part": left, "Offset": FxLib.cfxyz(-width / 2.0, 0.01, -length / 2.0)},
			{"Part": right, "Offset": FxLib.cfxyz(width / 2.0, 0.01, -length / 2.0)},
		],
		"Extras": [fill], "Root": root, "Locate": locate if locate.is_valid() else _facing_locator(root),
		"StartsAt": now, "EndsAt": now + duration, "Update": update,
	})


## Short chevron arrow for quick projectiles; chevrons light up one by one as the cast completes.
func _arrow_telegraph(root: Combatant, definition: Dictionary, duration: float) -> void:
	var color: Color = definition.Color
	var parts := []
	var chevrons := []
	for distance in [2.5, 4.0, 5.5]:
		var arms := []
		for side in [-1, 1]:
			var arm := _cosmetic_part({"Name": "Chevron", "Size": Vector3(0.3, 0.05, 1.3), "Color": color, "Transparency": 0.75})
			parts.append({"Part": arm, "Offset": FxLib.cfxyz(0, 0, -distance) * FxLib.angles(0, side * deg_to_rad(40), 0) * FxLib.cfxyz(0, 0, 0.6)})
			arms.append(arm)
		chevrons.append(arms)
	var now := Sched.clock()
	var update := func(progress: float, _frame):
		for k in range(chevrons.size()):
			var lit := progress >= float(k) / chevrons.size()
			for arm in chevrons[k]:
				arm.transparency = 0.1 if lit else 0.75
	_add_telegraph({
		"Parts": parts, "Root": root, "Locate": _facing_locator(root), "StartsAt": now, "EndsAt": now + duration,
		"Update": update,
	})


## Cone outline with a wavefront arc that sweeps out to full range as the cast completes.
func _cone_telegraph(root: Combatant, definition: Dictionary, duration: float) -> void:
	var cone: Dictionary = definition.Cone
	var color: Color = definition.Color
	var angle: float = cone.Angle
	var range_: float = cone.Range
	var count := maxi(ceili(angle / 8.0), 4)
	var step := deg_to_rad(angle) / count
	var front := []
	for i in range(count):
		front.append(_cosmetic_part({"Name": "ConeFront", "Color": ToonFx.lighten(color, 0.3), "Transparency": 0.2, "Size": Vector3.ONE * 0.05}))
	var now := Sched.clock()
	var update := func(progress: float, frame: Transform3D):
		var radius := maxf(range_ * progress, 0.3)
		for i in range(front.size()):
			var yaw := -deg_to_rad(angle) / 2.0 + step * (i + 0.5)
			front[i].size = Vector3(radius * step * 1.15, 0.05, 0.35)
			front[i].cframe = frame * FxLib.angles(0, -yaw, 0) * FxLib.cfxyz(0, 0.02, -radius)
	_add_telegraph({
		"Parts": _cone_blades(range_, angle, color, 0.6 if definition.get("Telegraph", false) else 0.78),
		"Extras": front, "Root": root, "Locate": _facing_locator(root), "StartsAt": now, "EndsAt": now + duration,
		"Update": update,
	})


## Caster-only preview of a ground-targeted area that follows their cursor (clamped to range, or held at
## exactly that range with FixedRange); everyone sees the strike warnings once the cast is released.
func _area_preview(root: Combatant, definition: Dictionary, duration: float) -> void:
	var range_: float = definition.get("Range", INF)
	var radius: float = definition.Area.Radius
	var color: Color = definition.Color
	var fixed: bool = definition.get("FixedRange", false) == true
	var marker := _disk(Vector3.ZERO, radius, color, 0.78, 0)
	var fill := _disk(Vector3.ZERO, 0.05, color, 0.5, 0)
	var now := Sched.clock()
	var locate := func():
		var aim: Vector3 = client.aim_point()
		var offset := Vector3(aim.x - root.global_position.x, 0, aim.z - root.global_position.z)
		if fixed:
			offset = (offset.normalized() if offset.length() > 0.01 else _flat_facing(root)) * range_
		elif offset.length() > range_:
			offset = offset.normalized() * range_
		return FxLib.cf(_floor_point(root.global_position + offset, FLOOR_LAYER.Marker))
	var update := func(progress: float, frame: Transform3D):
		var size := maxf(radius * 2 * progress, 0.05)
		fill.size = Vector3(0.05, size, size)
		fill.cframe = frame * FxLib.cfxyz(0, 0.02, 0) * FxLib.angles(0, 0, deg_to_rad(90))
	_add_telegraph({
		"Parts": [{"Part": marker, "Offset": FxLib.angles(0, 0, deg_to_rad(90))}],
		"Extras": [fill], "Root": root, "Locate": locate, "StartsAt": now, "EndsAt": now + duration, "Update": update,
	})


## While an AimOnHold key is held (or a Toggle shuffle runs): where the ground area will land, at the cursor
## (within Range), shown to the caster only until the aim ends.
func _start_aim_preview(slot: String, definition: Dictionary) -> void:
	var root: Combatant = client.local_body()
	var leap = definition.get("Dash", {}).get("Leap")
	if not _alive(root) or not (definition.has("Area") or leap is Dictionary) or _aim_previews.has(slot):
		return
	# a ground area at its Range, or a leap's landing circle at its dash distance
	var range_: float = definition.get("Range", definition.get("Dash", {}).get("Distance", INF))
	var radius: float = definition.Area.Radius if definition.has("Area") else float(leap.Radius)
	var marker := _disk(Vector3.ZERO, radius, definition.Color, 0.7, 0)
	var edge := _disk(Vector3.ZERO, radius, definition.Color, 0.35, 0)
	var locate := func():
		var aim: Vector3 = client.aim_point()
		var offset := Vector3(aim.x - root.global_position.x, 0, aim.z - root.global_position.z)
		if offset.length() > range_:
			offset = offset.normalized() * range_
		return FxLib.cf(_floor_point(root.global_position + offset, FLOOR_LAYER.Marker))
	var update := func(_progress, frame: Transform3D):
		# a brighter rim just inside the edge, breathing
		var pulse := 0.94 + 0.04 * sin(Sched.clock() * 6)
		edge.size = Vector3(0.05, radius * 2 * pulse, radius * 2 * pulse)
		edge.transparency = 0.45
		edge.cframe = frame * FxLib.cfxyz(0, -0.01, 0) * FxLib.angles(0, 0, deg_to_rad(90))
	var telegraph := {
		"Parts": [{"Part": marker, "Offset": FxLib.angles(0, 0, deg_to_rad(90))}],
		"Extras": [edge], "Root": root, "Locate": locate, "StartsAt": Sched.clock(), "EndsAt": INF, "Update": update,
	}
	_aim_previews[slot] = telegraph
	_add_telegraph(telegraph)


func _end_aim_preview(slot: String) -> void:
	var telegraph = _aim_previews.get(slot)
	if telegraph != null:
		_aim_previews.erase(slot)
		telegraph.EndsAt = 0.0


## AbilityController.AimStarted / AimEnded: the held AimOnHold slot and running toggles (polled).
func _update_aim_previews() -> void:
	var wanted := {}
	var abilities = client.abilities
	if abilities.aiming_slot != "":
		wanted[abilities.aiming_slot] = true
	for slot in abilities.toggles:
		if float(abilities.toggles[slot].get("StartedAt", 0.0)) > 0.0:
			wanted[slot] = true
	for slot in _aim_previews.keys():
		if not wanted.has(slot):
			_end_aim_preview(slot)
	for slot in wanted:
		if not _aim_previews.has(slot):
			_start_aim_preview(slot, abilities.slot_definition(slot))


## Self-centred zones (Nightfall): an outline of the zone around the caster, filling in as the cast
## completes. Shown to everyone, since the zone will land wherever the caster stands.
func _self_area_telegraph(root: Combatant, definition: Dictionary, radius: float, duration: float) -> void:
	var color: Color = definition.Color
	var rim := toon.new_ring(clampi(floori(radius * 3), 20, 40), ToonFx.lighten(color, 0.3), 0.15)
	var fill := _disk(Vector3.ZERO, 0.05, color, 0.55, 0)
	var extras: Array = [fill]
	extras.append_array(rim)
	var now := Sched.clock()
	var update := func(progress: float, frame: Transform3D):
		toon.place_ring(rim, frame.origin, radius, 0.35)
		var size := maxf(radius * 2 * progress, 0.05)
		fill.size = Vector3(0.05, size, size)
		fill.cframe = frame * FxLib.cfxyz(0, 0.02, 0) * FxLib.angles(0, 0, deg_to_rad(90))
	_add_telegraph({
		"Parts": [], "Extras": extras, "Root": root,
		"Locate": func(): return FxLib.cf(_floor_point(root.global_position, FLOOR_LAYER.Marker)),
		"StartsAt": now, "EndsAt": now + duration, "Update": update,
	})


func _on_cast_started(data: Dictionary) -> void:
	var definition := Defs.ability(str(data.AbilityId))
	var caster := fx.combatant(data.Caster)
	var root := caster
	if definition.is_empty() or not _alive(caster):
		return
	var duration: float = data.Duration
	var vex_kind := _vex_style(data.AbilityId)
	var liora_kind := _liora_style(data.AbilityId)
	var korrin_kind := _korrin_cast(data.AbilityId)
	var thessa_kind: String = THESSA_CASTS.get(data.AbilityId, "") if thessa.ready else ""
	var maren_kind: String = MAREN_CASTS.get(data.AbilityId, "") if maren.ready else ""
	# these draw their own hand wind-up
	var dagger_own := _dagger_style(data.AbilityId) or vex_kind != "" or liora_kind != ""
	# Combo swings are too quick and frequent for the full cast indicator; their cone telegraph is enough.
	# skillshots whose hand charge-up CastIndicators draws skip the generic hand gather (it would stack)
	var own_hand := CastIndicators.covers(data.AbilityId)
	if not definition.get("Combo", false):
		_cast_indicator(caster, root, definition, duration, not own_hand and not dagger_own and korrin_kind == "" and thessa_kind == "" and maren_kind == "")
	var cone = data.get("Cone")
	if cone is Dictionary and not cone.is_empty():
		# This cast's cone (a combo step may differ from the base definition).
		definition = definition.duplicate()
		definition.Cone = cone

	if thessa_kind != "":
		_module_cast(root, thessa.new_cast(thessa_kind), duration, own_hand)
	if maren_kind != "":
		_module_cast(root, maren.new_cast(maren_kind, _floor_y()), duration, own_hand)
	if korrin_kind != "":
		var area_radius = definition.Area.Radius if definition.has("Area") else null
		_module_cast(root, korrin.new_cast(korrin_kind, area_radius, _floor_y()), duration, own_hand)

	# Aim previews (lanes, arrows, cones, self-area outlines) only for our own and our teammates' casts;
	# the cast indicator above and the module wind-ups' body effects show to everyone.
	var preview := fx.sees_cast_preview(root)
	if vex_kind != "":
		# lanes start 1 stud in front of the caster and reach the ability's full range
		_module_cast(root, vex.new_cast(vex_kind, _floor_y(), definition.Projectile.Range - 1), duration, own_hand)
	elif liora_kind != "":
		if definition.get("Telegraph", false) and preview:
			var projectile: Dictionary = definition.Projectile
			_line_telegraph(root, projectile.Range, projectile.Radius * 2 + 0.6, definition.Color, duration)
		_module_cast(root, liora.new_cast(liora_kind), duration, own_hand)
	elif dagger_own:
		# The dagger's own telegraph: floor lane with an advancing fill, glints into the hand, the blade forming.
		_module_cast(root, dagger.new_cast(_floor_y(), definition.Projectile.Range - 1), duration, own_hand)
	elif not preview:
		pass # an enemy's cast: no lane, arrow, cone or area outline
	elif definition.has("Dash") and definition.get("Telegraph", false):
		# A braced charge: its lane turns with the caster's aim until the charge goes.
		var width: float = (Config.COMBAT.CharacterRadius + Config.COMBAT.HitboxRadius) * 2
		_line_telegraph(root, definition.Dash.Distance, width, definition.Color, duration)
	elif definition.has("Projectile"):
		if definition.get("Telegraph", false):
			var projectile: Dictionary = definition.Projectile
			_line_telegraph(root, projectile.Range, projectile.Radius * 2 + 0.6, definition.Color, duration)
		else:
			_arrow_telegraph(root, definition, duration)
	elif definition.has("Cone") and not definition.get("Combo", false):
		# Combo swings (Nyx's stabs and cleave) show only their blade and slash effects.
		_cone_telegraph(root, definition, duration)
	elif definition.get("Targeting") == "GroundArea" and definition.has("Area") and caster == client.local_body():
		_area_preview(root, definition, duration)
	elif definition.get("Targeting") == "Barrier" and definition.get("Barrier", {}).get("Radius") != null and caster == client.local_body():
		# Riptide Bubble lands at the cursor: show where.
		var bubble := definition.duplicate()
		bubble.Area = {"Radius": definition.Barrier.Radius}
		_area_preview(root, bubble, duration)
	elif definition.get("Targeting") == "SelfArea" and definition.has("Zone"):
		_self_area_telegraph(root, definition, definition.Zone.Radius, duration)
	elif definition.get("Targeting") == "SelfArea" and definition.get("CleanseAllies", false):
		# High Tide: the caster's team sees how far the tide will reach.
		_self_area_telegraph(root, definition, definition.Area.Radius, duration)


# ======================================================================= strikes

## Melee swing / cleave: energy sweeping across the cone that was hit. Nyx's combo uses her 3D blade.
func _on_cone_strike(data: Dictionary) -> void:
	var caster_root := fx.combatant(data.Caster)
	if data.AbilityId == "Undertow" and maren.ready:
		if _alive(caster_root):
			maren.undertow(caster_root, data.Direction, data.Range, data.Angle, _roots_of(data.get("Hits")), _roots_of(data.get("Healed")), _floor_y())
		return
	if data.AbilityId == "KorrinJab" and korrin.ready:
		var hits := _roots_of(data.get("Hits"))
		if _alive(caster_root):
			var step: int = int(data.get("ComboStep", 0))
			korrin.swing(caster_root, data.Direction, data.Range, step if step > 0 else 1, hits)
		return
	if data.AbilityId == "ShadeCombo" and dagger.ready:
		# The swing stays attached to Nyx as she moves.
		if _alive(caster_root):
			if int(data.get("ComboStep", 0)) == 3:
				dagger.cleave(caster_root, data.Direction, data.Range, data.Angle)
			else:
				dagger.stab(caster_root, data.Direction, data.Range, -1 if int(data.get("ComboStep", 0)) == 2 else 1)
		for target in _roots_of(data.get("Hits")):
			dagger.hit_impact(target.global_position, target.global_position - data.Origin)
		return
	var theme := _theme_for(data.AbilityId)
	glow.slash(data.Origin, data.Direction, data.Range, data.Angle, _ability_color(data.AbilityId), theme.Smoke if theme.get("Dusty", false) else null)


## Zones until ZoneEnded: Nightfall is Nyx's low fog pool; any other zone gets a dark translucent dome with an
## outline and rolling smoke.
func _on_zone_created(data: Dictionary) -> void:
	var id := int(data.Id)
	var duration: float = data.Duration
	if data.AbilityId == "Nightfall" and nightfall.ready:
		var pool = nightfall.start(_floor_point(data.Position, 0), data.Radius)
		_zones[id] = {"Parts": [], "Pool": pool}
		fx.debris(pool.Part, duration + 4) # safety net if ZoneEnded is lost
		return
	var color := _ability_color(data.AbilityId)
	var smoke := _smoke(data.AbilityId)
	var radius: float = data.Radius
	var dome := _cosmetic_part({"Name": "ZoneDome", "Shape": "Ball", "Size": Vector3.ONE * 2, "Position": _floor_point(data.Position, 0),
		"Material": "SmoothPlastic", "Color": Color8(18, 10, 32), "Transparency": 0.45})
	fx.tween(dome, 0.35, {"size": Vector3.ONE * radius * 2}, "Quad", "Out")
	var floor_disk := _disk(data.Position, radius, color, 0.5, FLOOR_LAYER.Marker)
	_outline(data.Position, radius, color, duration)
	var aura := glow.new_aura(_floor_point(data.Position, 0.3), radius, color, smoke)
	glow.nova(_floor_point(data.Position, 0.5), color, radius * 0.6, smoke)
	_zones[id] = {"Parts": [dome, floor_disk], "Aura": aura}
	fx.debris(dome, duration + 1)
	fx.debris(floor_disk, duration + 1)
	fx.debris(aura.Part, duration + 3)


func _on_zone_ended(data: Dictionary) -> void:
	var zone = _zones.get(int(data.Id))
	if zone == null:
		return
	_zones.erase(int(data.Id))
	if zone.get("Pool") != null:
		nightfall.stop(zone.Pool)
	if zone.get("Aura") != null:
		glow.stop(zone.Aura, 2)
	for p in zone.Parts:
		if is_instance_valid(p):
			fx.tween(p, 0.3, {"transparency": 1.0}, "Quad", "Out")
			fx.debris(p, 0.3)


## A glowing chain-like beam from the caster's root to attachment1, scrolling toward the caster.
func _tether(owner_c, attachment1: Node3D, color: Color) -> Array:
	if not _alive(owner_c):
		return []
	var a0 := _root_attachment(owner_c, "HookTether")
	var beam := fx.beam(a0, {
		"Attachment0": a0, "Attachment1": attachment1, "Texture": TETHER_TEXTURE, "TextureMode": "Wrap",
		"TextureLength": 3.0, "TextureSpeed": -2.0, "Width0": 0.35, "Width1": 0.55, "FaceCamera": true,
		"LightEmission": 1.0, "Brightness": 1.5, "Color": FxLib.cseq(color), "Transparency": 0.15,
	})
	return [a0, beam]


## A hook landed: the tether holds from the caster to the anchor while the caster is reeled in.
func _on_hook_pull(data: Dictionary) -> void:
	var duration: float = data.Duration
	var anchor_part := _cosmetic_part({"Name": "HookAnchor", "Size": Vector3.ONE * 0.2, "Transparency": 1.0, "Position": data.Anchor})
	var a1 := anchor_part.attachment()
	var parts := _tether(fx.combatant(data.Caster), a1, GlowFx.vivid(_ability_color(data.AbilityId)))
	fx.debris(anchor_part, duration + 0.1)
	if not parts.is_empty():
		var beam: FxBeam = parts[1]
		fx.later(duration, func():
			if is_instance_valid(beam):
				fx.tween(beam, 0.1, {"width0": 0.0, "width1": 0.0}, "Quad", "Out"))
		fx.debris(parts[0], duration + 0.1)


## Knockback: dust kicked up along the push path.
func _on_forced_movement(data: Dictionary) -> void:
	var from := _floor_point(data.From, 0.6)
	var to := _floor_point(data.To, 0.6)
	if (to - from).length() < 0.5:
		return
	glow.streak(from, to, null, Color8(110, 100, 95))


func _on_area_marked(data: Dictionary) -> void:
	if INSTANT_AREAS.has(data.AbilityId):
		return
	var color := _ability_color(data.AbilityId)
	var marker := _disk(data.Position, data.Radius, color, 0.85, FLOOR_LAYER.Marker)
	fx.debris(marker, data.Duration)
	_outline(data.Position, data.Radius, color, data.Duration)


## An outlined zone whose inner fill grows over `duration` (strike warnings, leap landings).
func _filling_zone(position: Vector3, radius: float, color: Color, duration: float) -> void:
	var zone := _disk(position, radius, color, 0.7, FLOOR_LAYER.Telegraph)
	fx.debris(zone, duration)
	_outline(position, radius, color, duration)
	var fill := _disk(position, 0.05, color, 0.35, FLOOR_LAYER.Fill)
	fx.tween(fill, duration, {"size": Vector3(0.05, radius * 2, radius * 2)}, "Linear", "Out")
	fx.debris(fill, duration)


## A strike warning: an outlined zone whose inner fill grows until impact, plus a falling comet.
func _on_area_telegraph(data: Dictionary) -> void:
	if INSTANT_AREAS.has(data.AbilityId):
		return
	if data.AbilityId == "AstralBarrage" and vex.ready:
		vex.barrage_strike(_floor_point(data.Position, 0), data.Radius, data.Duration)
		return
	var color := _ability_color(data.AbilityId)
	_filling_zone(data.Position, data.Radius, color, data.Duration)
	var landing := _floor_point(data.Position, 0.5)
	glow.comet(landing + Vector3(-6, 34, 6), landing, data.Duration, color)


func _on_area_impact(data: Dictionary) -> void:
	if data.AbilityId == "Eruption" and korrin.ready:
		korrin.slam(data.Position, data.Radius, _floor_y())
		return
	if data.AbilityId == "SearingHaymaker" and korrin.ready:
		korrin.smash(data.Position, data.Radius, _floor_y())
		return
	if data.AbilityId == "AstralBarrage" and vex.ready:
		vex.barrage_impact(_floor_point(data.Position, 0), data.Radius, false)
		return
	if data.AbilityId == "HighTide" and maren.ready:
		maren.high_tide(data.Position, data.Radius, _roots_of(data.get("Hits")), _roots_of(data.get("Cleansed")), _floor_y())
		return
	glow.nova(_floor_point(data.Position, 0.5), _ability_color(data.AbilityId), data.Radius, _smoke(data.AbilityId))


# ======================================================================= projectiles

func _on_projectile_spawned(data: Dictionary) -> void:
	var entry := {
		"Glow": null, "Dagger": null, "Vex": null, "Liora": null, "Korrin": null, "Thessa": null, "Maren": null,
		"Tether": null, "AbilityId": data.AbilityId, "Owner": int(data.get("Owner", 0)), "Origin": data.Origin,
		"Direction": data.Direction, "Speed": data.Speed, "Range": data.Range, "StartTime": data.StartTime,
	}
	var style = data.get("Style", "")
	if _maren_style(data.AbilityId):
		entry.Maren = maren.spawn(data.Origin, data.Direction)
	elif _thessa_style(data.AbilityId, style) != "":
		entry.Thessa = thessa.spawn(_thessa_style(data.AbilityId, style), data.Origin, data.Direction)
	elif data.AbilityId == "CinderChain" and korrin.ready:
		entry.Korrin = korrin.spawn(data.Origin, data.Direction, fx.combatant(data.get("Owner", 0)))
	elif _vex_style(data.AbilityId) != "":
		entry.Vex = vex.spawn(_vex_style(data.AbilityId), data.Origin, data.Direction)
	elif _liora_style(data.AbilityId) != "":
		entry.Liora = liora.spawn(_liora_style(data.AbilityId), data.Origin, data.Direction)
	elif _dagger_style(data.AbilityId):
		entry.Dagger = dagger.spawn(data.Origin, data.Direction)
		if HOOK_ABILITIES.has(data.AbilityId):
			var head := _attach(entry.Dagger.Part)
			entry.Tether = _tether(fx.combatant(data.get("Owner", 0)), head, GlowFx.vivid(_ability_color(data.AbilityId)))
	else:
		entry.Glow = glow.new_projectile(_ability_color(data.AbilityId), data.Radius, data.Origin)
		glow.place_projectile(entry.Glow, data.Origin, data.Direction)
	_projectiles[int(data.Id)] = entry


func _on_projectile_ended(data: Dictionary) -> void:
	var projectile = _projectiles.get(int(data.Id))
	if projectile == null:
		return
	_projectiles.erase(int(data.Id))
	var color := _ability_color(projectile.AbilityId)
	var smoke := _smoke(projectile.AbilityId)
	var position: Vector3 = data.Position
	var reason: String = data.Reason
	if projectile.Tether != null:
		for node in projectile.Tether:
			if is_instance_valid(node):
				node.queue_free()
	if projectile.Dagger != null:
		dagger.finish(projectile.Dagger, position, projectile.Direction, reason)
		return
	if projectile.Vex != null:
		vex.finish(projectile.Vex, position, projectile.Direction, reason)
		return
	if projectile.Liora != null:
		liora.finish(projectile.Liora, position, projectile.Direction, reason, _floor_y())
		return
	if projectile.Korrin != null:
		korrin.finish(projectile.Korrin, position, projectile.Direction, reason)
		return
	if projectile.Thessa != null:
		thessa.finish(projectile.Thessa, position, projectile.Direction, reason)
		return
	if projectile.Maren != null:
		# Tide Orb heals the first ally it reaches: the burst is a heal if it ended on the owner's team.
		var target := fx.combatant(data.get("Target", 0))
		var owner_c := fx.combatant(projectile.Owner)
		var healed: bool = target != null and owner_c != null and target.team == owner_c.team
		maren.finish(projectile.Maren, position, projectile.Direction, reason, healed, _floor_y())
		return
	glow.end_projectile(projectile.Glow, position)
	if reason == "Countered":
		glow.impact(position, Color(1, 1, 1), 0.8, smoke)
	elif reason == "Hit":
		glow.impact(position, color, 1, smoke)
	elif reason == "Wall":
		glow.impact(position, color, 0.6, smoke)
	elif reason == "Expired":
		glow.impact(position, color, 0.3, smoke)


func _update_projectiles() -> void:
	var now := Net.now()
	for id in _projectiles.keys():
		var projectile: Dictionary = _projectiles[id]
		var elapsed: float = now - projectile.StartTime
		var speed: float = projectile.Speed
		var range_: float = projectile.Range
		var distance := clampf(speed * elapsed, 0.0, range_)
		var position: Vector3 = projectile.Origin + projectile.Direction * distance
		var direction: Vector3 = projectile.Direction
		if projectile.Dagger != null:
			dagger.move(projectile.Dagger, position, direction)
		elif projectile.Vex != null:
			vex.move(projectile.Vex, position, direction)
		elif projectile.Liora != null:
			liora.move(projectile.Liora, position, direction)
		elif projectile.Korrin != null:
			korrin.move(projectile.Korrin, position, direction)
		elif projectile.Thessa != null:
			thessa.move(projectile.Thessa, position, direction)
		elif projectile.Maren != null:
			maren.move(projectile.Maren, position, direction)
		elif projectile.Glow != null:
			glow.place_projectile(projectile.Glow, position, direction)
		# Safety net if an end event is ever lost.
		if elapsed > range_ / maxf(speed, 0.01) + 2:
			_projectiles.erase(id)
			if projectile.Liora != null:
				liora.finish(projectile.Liora, position, direction, "Expired", _floor_y())
			elif projectile.Korrin != null:
				korrin.finish(projectile.Korrin, position, direction, "Expired")
			elif projectile.Thessa != null:
				thessa.finish(projectile.Thessa, position, direction, "Expired")
			elif projectile.Maren != null:
				maren.finish(projectile.Maren, position, direction, "Expired", false, _floor_y())
			elif projectile.Vex != null:
				vex.finish(projectile.Vex, position, direction, "Expired") # Luau destroyed only its Part
			else:
				var part = projectile.Dagger.Part if projectile.Dagger != null else projectile.Glow.Part
				if is_instance_valid(part):
					part.queue_free()
			if projectile.Tether != null:
				for node in projectile.Tether:
					if is_instance_valid(node):
						node.queue_free()


# ======================================================================= damage, heals, counters

func _on_damage(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if not _alive(target):
		return
	var is_self: bool = target == client.local_body()
	var amount: float = data.Amount
	var absorbed: float = data.Absorbed
	var dealt := amount - absorbed
	if dealt > 0:
		_floating_text(target, str(roundi(dealt)), COLORS.DamageTaken if is_self else COLORS.DamageDealt, 1)
	if absorbed > 0:
		_floating_text(target, str(roundi(absorbed)), COLORS.Absorbed, 0.8)
	_flash(target, COLORS.DamageTaken if is_self else Color(1, 1, 1))
	# Piercing Bolt passes through: a ring and sparks on every target it goes through.
	if data.get("AbilityId") == "PiercingBolt" and vex.ready:
		var source := fx.combatant(data.get("Source", 0))
		vex.pierce(target.global_position, target.global_position - source.global_position if _alive(source) else Vector3(0, 0, -1))


func _on_heal(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if _alive(target):
		_floating_text(target, "+" + str(roundi(data.Amount)), COLORS.Heal, 0.9)
		_flash(target, COLORS.Heal)


## "COUNTER" above the countering combatant's health bar, fading in.
func _counter_label(caster: Combatant, color: Color) -> Billboard:
	var label := Billboard.new()
	label.name = "CounterLabel"
	label.caster = caster
	label.text = "COUNTER"
	label.color = color.lerp(Color(1, 1, 1), 0.45)
	label.counter = true
	label.born = Sched.clock()
	add_child(label)
	return label


## A held shield (Bulwark): a curved, glowing barrier in front of the caster that turns with them, for the
## whole duration. Built from upright panels along a 160 degree arc plus a bright rim.
func _held_shield(root: Combatant, color: Color, duration: float) -> void:
	const PANELS := 9
	const ARC := 160.0
	const RADIUS := 2.3
	const HEIGHT := 4.6
	var step := deg_to_rad(ARC) / PANELS
	var width := 2 * RADIUS * sin(step / 2) + 0.05
	var parts := []
	var panels := []
	var rims := []
	for i in range(PANELS):
		panels.append(_cosmetic_part({"Name": "ShieldPanel", "Color": color, "Transparency": 0.72, "Size": Vector3(width, HEIGHT, 0.15)}))
		rims.append(_cosmetic_part({"Name": "ShieldRim", "Color": color.lerp(Color(1, 1, 1), 0.3), "Size": Vector3(width, 0.18, 0.18)}))
		parts.append(panels[i])
		parts.append(rims[i])
	var now := Sched.clock()
	var update := func(_progress, _frame):
		var grow := clampf((Sched.clock() - now) / 0.12, 0.1, 1.0)
		var base := FxLib.look_at(root.global_position, root.global_position + _flat_facing(root))
		for i in range(PANELS):
			var yaw := -deg_to_rad(ARC) / 2.0 + step * (i + 0.5)
			var frame := base * FxLib.angles(0, -yaw, 0) * FxLib.cfxyz(0, 0.3, -RADIUS * grow)
			panels[i].cframe = frame
			panels[i].size = Vector3(width * grow, HEIGHT * grow, 0.15)
			rims[i].cframe = frame * FxLib.cfxyz(0, HEIGHT * grow / 2.0, 0)
	_add_telegraph({
		"Parts": [], "Extras": parts, "Root": root,
		"Locate": func(): return FxLib.cf(root.global_position),
		"StartsAt": now, "EndsAt": now + duration, "Update": update,
	})


## Counter stance: the combatant's own silhouette glows in the counter's colour and "COUNTER" shows above
## them, until the stance ends or triggers.
func _on_counter_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.Caster)
	var root := caster
	if not _alive(caster):
		return
	var duration: float = data.Duration
	if data.get("Hold", false):
		_held_shield(root, GlowFx.vivid(_ability_color(data.AbilityId)), duration)
		return
	if data.AbilityId == "KindlingGuard" and korrin.ready:
		if _guards.has(caster.cid):
			_guards[caster.cid].Stop.call()
		_guards[caster.cid] = korrin.new_guard(root, duration, _floor_y())
	var color := GlowFx.vivid(_ability_color(data.AbilityId))
	fx.set_counter(caster, color)
	var extras: Array = [_counter_label(caster, color)]
	# Prism Ward also has three prisms orbiting Vex for the stance.
	var stance = vex.new_prism_stance() if data.AbilityId == "PrismWard" and vex.ready else null
	if stance != null:
		extras.append_array(stance.Parts)
	var now := Sched.clock()
	var on_remove := func():
		if is_instance_valid(caster):
			fx.set_counter(caster, null)
	var telegraph := {
		"Parts": [], "Extras": extras, "Root": root,
		"Locate": func(): return FxLib.cf(root.global_position),
		"StartsAt": now, "EndsAt": now + duration, "OnRemove": on_remove,
	}
	if stance != null:
		var update: Callable = stance.Update
		telegraph.Update = func(_progress, _frame): update.call(root.global_position)
	_add_telegraph(telegraph)


## The stance was ended early with the Cancel Cast key: its glow, label and prisms go away.
func _on_counter_ended(data: Dictionary) -> void:
	var caster := fx.combatant(data.Caster)
	if caster != null:
		_clear_telegraphs(caster)
		var guard = _guards.get(caster.cid)
		if guard != null:
			_guards.erase(caster.cid)
			guard.Stop.call()


func _on_countered(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if not _alive(target):
		return
	var root := target
	var color := _ability_color(data.AbilityId)
	var attacker := fx.combatant(data.get("Attacker", 0))
	if data.get("Hold", false):
		# A held shield blocked a hit: a spark where it struck; the shield stays up.
		var toward: Vector3 = attacker.global_position - root.global_position if _alive(attacker) else root.facing()
		var flat_toward := Vector3(toward.x, 0, toward.z)
		flat_toward = flat_toward.normalized() if flat_toward.length() > 0.01 else Vector3(0, 0, -1)
		glow.impact(root.global_position + flat_toward * 2.3 + Vector3(0, 0.5, 0), color, 0.8, _smoke(data.AbilityId))
		_floating_text(target, "BLOCKED", color, 0.9)
		return
	_flash(target, Color(1, 1, 1))
	if data.get("First", false):
		_floating_text(target, "COUNTER!", color, 1.4)
		var guard = _guards.get(target.cid)
		var toward: Vector3 = attacker.global_position - root.global_position if _alive(attacker) else root.facing()
		if guard != null:
			# Kindling Guard flares where the hit struck, then ends with the stance.
			_guards.erase(target.cid)
			guard.Flare.call()
			korrin.block(root, toward)
			fx.later(0.2, func(): guard.Stop.call())
		elif data.AbilityId == "PrismWard" and vex.ready:
			# Prism Ward turns the hit back at the attacker.
			vex.reflect(root.global_position + FxLib.flat_unit(toward) * 1.6, toward)
		else:
			glow.nova(root.global_position, color, 5, _smoke(data.AbilityId))
		# The stance ends shortly after triggering (Counter.TriggerGrace on the server).
		fx.later(0.2, func(): _clear_telegraphs(target))
	else:
		glow.impact(root.global_position, color, 0.6, _smoke(data.AbilityId))


# ======================================================================= movement abilities

## Mountain Leap: the landing circle, shown to everyone, fills in until the caster lands.
func _on_leap_started(data: Dictionary) -> void:
	_filling_zone(data.Position, data.Radius, _ability_color(data.AbilityId), data.Duration)


func _on_leap_landed(data: Dictionary) -> void:
	glow.nova(_floor_point(data.Position, 0.5), _ability_color(data.AbilityId), data.Radius, _smoke(data.AbilityId))


## A colliding dash connects: an impact on the enemy. The caster's own client shows it as soon as its dash
## arrives (client.dash.collided); everyone else when the server confirms the hit.
func _dash_impact(ability_id, enemy, direction: Vector3) -> void:
	if not _alive(enemy):
		return
	if ability_id == "BlazeRush" and korrin.ready:
		korrin.charge_hit(enemy, direction)
	elif ability_id == "Charge" and bront.ready:
		pass # BrontFx draws the contact from the server's Damage event
	else:
		glow.impact(enemy.global_position, _ability_color(ability_id), 1, _smoke(ability_id))


func _on_dash_collided(data: Dictionary) -> void:
	var caster_root := fx.combatant(data.Caster)
	var target_root := fx.combatant(data.Target)
	if caster_root != client.local_body() and _alive(caster_root) and _alive(target_root):
		_dash_impact(data.AbilityId, target_root, target_root.global_position - caster_root.global_position)


## Telegraphed charges (Bront's E): a lane to the full charge range, locked to the charge direction, filling
## over the wind-up. Everyone sees it.
func _charge_lane(caster, definition: Dictionary, from: Vector3, to: Vector3, duration: float) -> void:
	var heading := Vector3(to.x - from.x, 0, to.z - from.z)
	if definition.is_empty() or not definition.has("Dash") or not definition.Dash.get("Telegraph", false) or not _alive(caster) or heading.length() <= 0.05:
		return
	var lane := _floor_frame(from, heading.normalized(), FLOOR_LAYER.Telegraph)
	var width: float = (Config.COMBAT.CharacterRadius + Config.COMBAT.HitboxRadius) * 2
	_line_telegraph(caster, definition.Dash.Distance, width, definition.Color, duration, func(): return lane)


func _on_dash(data: Dictionary) -> void:
	var color := _ability_color(data.AbilityId)
	var smoke := _smoke(data.AbilityId)
	var startup: float = data.get("Startup", 0.0)
	var duration: float = data.get("Duration", 0.0)
	var raw_from: Vector3 = data.From
	var raw_to: Vector3 = data.To
	var caster := fx.combatant(data.Caster)
	if data.AbilityId == "StaticStep" and thessa.ready:
		# Static Step (and its recast): a lightning streak and a burst at each end, when she moves.
		fx.later(startup, func(): thessa.blink(raw_from, raw_to, _floor_y()))
		return
	if data.get("Teleport", false):
		# Blink: a burst at both ends so opponents can track the relocation.
		glow.poof(raw_from, color, 1, smoke)
		fx.later(startup, func(): glow.poof(raw_to, color, 1, smoke))
		return
	# Telegraphed charges: the caster's own client drew the lane on press (client.dash.started).
	var definition := Defs.ability(str(data.AbilityId))
	if caster != client.local_body() and fx.sees_cast_preview(caster):
		_charge_lane(caster, definition, raw_from, raw_to, startup)
	var from := _floor_point(raw_from, 1)
	var to := _floor_point(raw_to, 1)
	if (to - from).length() < 0.5:
		return
	if data.AbilityId == "BlazeRush" and korrin.ready:
		if _alive(caster):
			korrin.rush(caster, raw_from, raw_to, startup, duration, _floor_y())
			# his fist burns from the end of the charge until the primed uppercut (or the window closes)
			var prime = definition.get("PrimeCombo")
			var charged := startup + duration
			if prime != null:
				var window: float = prime.Window - charged
				fx.later(charged, func():
					if _alive(caster):
						korrin.primed(caster, to - from, window))
		return
	if data.AbilityId == "Surf" and maren.ready:
		if _alive(caster):
			maren.surf(caster, raw_from, raw_to, startup, duration, _floor_y())
		return
	if data.AbilityId == "Tumble" and liora.ready:
		liora.dust_pop(raw_from, to - from, _floor_y())
		if _alive(caster):
			liora.roll_trail(caster, to - from, startup + duration, _floor_y())
		return
	# The streak marks the path once the charge actually starts moving.
	if definition.has("Dash") and definition.Dash.get("Telegraph", false):
		fx.later(startup, func(): glow.streak(from, to, color, smoke))
		return
	glow.streak(from, to, color, smoke)


# ======================================================================= shields, splashes, statuses

## Iron Rally: a golden pulse from the caster, and a glow on everyone shielded.
func _on_team_shield(data: Dictionary) -> void:
	var color := _ability_color(data.AbilityId)
	var root := fx.combatant(data.Caster)
	if _alive(root):
		glow.nova(_floor_point(root.global_position, 0.5), color, 4, _smoke(data.AbilityId))
		_outline(root.global_position, data.Radius, color, 0.4)
	for target in _roots_of(data.get("Targets")):
		_flash(target, color)
		_floating_text(target, "SHIELDED", color, 0.8)


## Sanctuary: a shimmering shell around the caster until the shield expires or is used up.
func _on_self_shield(data: Dictionary) -> void:
	# Sanctuary shields whichever ally is nearest the cursor: the shell follows data.Target (else the caster).
	var caster := fx.combatant(data.get("Target", 0))
	if not _alive(caster):
		caster = fx.combatant(data.Caster)
	var root := caster
	if not _alive(caster):
		return
	var color := _ability_color(data.AbilityId)
	_floating_text(caster, "SHIELDED", color, 0.8)
	var ends_at: float = Sched.clock() + data.Duration
	if data.AbilityId == "Sanctuary" and liora.ready:
		var bubble = liora.new_bubble(_floor_y())
		var bubble_conn := fx.on_frame(func(_dt): pass)
		bubble_conn.fn = func(_dt):
			var shield = caster.get_attr("Shield") if is_instance_valid(caster) else null
			var broken: bool = shield is float or shield is int
			broken = broken and float(shield) <= 0
			if not _alive(root) or Sched.clock() >= ends_at or broken:
				bubble_conn.stop()
				bubble.Pop.call(broken and Sched.clock() < ends_at)
				return
			bubble.Update.call(root)
		return
	var shell := glow.new_shell(color, root.global_position, 6)
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var shield = caster.get_attr("Shield") if is_instance_valid(caster) else null
		var used_up: bool = (shield is float or shield is int) and float(shield) <= 0
		if not _alive(root) or Sched.clock() >= ends_at or used_up:
			conn.stop()
			glow.stop(shell, 0.6)
			return
		shell.Part.pos = root.global_position


## A thrown glow projectile arcing from `from` to `to` over `flight` seconds.
func _glow_lob(color: Color, from: Vector3, to: Vector3, height: float, flight: float) -> void:
	var flask := glow.new_projectile(color, 0.5, from)
	var started := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := clampf((Sched.clock() - started) / maxf(flight, 0.01), 0.0, 1.0)
		var position := from.lerp(to, t) + Vector3(0, height * 4 * t * (1 - t), 0)
		glow.place_projectile(flask, position, to - from)
		if t >= 1.0:
			conn.stop()
			glow.end_projectile(flask, to)


## Thrown flasks (Mending Flask, Purifying Flash): a glowing flask arcs from the caster to the target point
## while a ring marks where it will land, visible to everyone.
func _on_splash_thrown(data: Dictionary) -> void:
	var color := _ability_color(data.AbilityId)
	var from: Vector3 = data.From + Vector3(0, 1, 0)
	var to := _floor_point(data.Position, 0.4)
	var height := clampf((to - from).length() * 0.25, 2, 6)
	_outline(data.Position, data.Radius, color, data.FlightTime)
	if data.AbilityId == "MendingFlask" and liora.ready:
		liora.throw_flask(from, to, height, data.FlightTime)
		return
	_glow_lob(color, from, to, height, data.FlightTime)


## A brief white-hot sphere of light that swells and fades: Purifying Flash's burst.
func _white_flash(position: Vector3, radius: float) -> void:
	var sphere := _cosmetic_part({"Name": "Flash", "Shape": "Ball", "Size": Vector3.ONE * 0.5, "CFrame": FxLib.cf(position),
		"Color": Color(1, 1, 1), "Transparency": 0.05})
	var light := fx.light(sphere, {"Color": Color(1, 1, 1), "Range": radius * 3, "Brightness": 6.0})
	fx.tween(sphere, 0.35, {"size": Vector3.ONE * radius * 1.6, "transparency": 1.0}, "Quad", "Out")
	fx.tween(light, 0.35, {"brightness": 0.0}, "Quad", "Out")
	fx.debris(sphere, 0.4)


func _on_splash_landed(data: Dictionary) -> void:
	var color := _ability_color(data.AbilityId)
	var center := _floor_point(data.Position, 0.5)
	var definition := Defs.ability(str(data.AbilityId))
	var cleanse: bool = definition.get("Splash", {}).get("Cleanse", false) == true
	if cleanse:
		_white_flash(center + Vector3(0, 0.5, 0), data.Radius)
		glow.impact(center, Color8(225, 235, 255), 1.3, Color8(200, 205, 215))
	elif data.AbilityId == "MendingFlask" and liora.ready:
		liora.flask_shatter(data.Position, data.Radius, _floor_y(), _roots_of(data.get("Targets")))
	else:
		glow.nova(center, color, data.Radius, _smoke(data.AbilityId))
	for target in _roots_of(data.get("Targets")):
		_flash(target, Color(1, 1, 1) if cleanse else color)


func _on_cleansed(data: Dictionary) -> void:
	_floating_text(fx.combatant(data.Target), "CLEANSED", Color(1, 1, 1), 0.9)


func _on_hasted(data: Dictionary) -> void:
	var root := fx.combatant(data.Target)
	if not _alive(root):
		return
	_floating_text(root, "HASTE", _ability_color(data.AbilityId), 0.75)
	if data.AbilityId == "Tumble" and liora.ready:
		liora.haste_swirl(root, data.Duration)
	elif data.AbilityId == "Surf" and maren.ready:
		maren.haste_stream(root, data.Duration, _floor_y())


## Poison: green bubbles rising off the target while Status_Poisoned lasts.
func _poison_bubbles(target: Combatant) -> void:
	if target.get_node_or_null("PoisonFx") != null:
		return
	var attachment := _root_attachment(target, "PoisonFx")
	var bubbles := fx.emitter(attachment, {
		"Texture": POISON_BUBBLE, "Color": FxLib.cseq(POISON_COLOR), "LightEmission": 0.6, "LightInfluence": 0.0,
		"Rate": 12.0, "Lifetime": FxLib.nr(0.6, 1), "Speed": FxLib.nr(1, 2.5), "SpreadAngle": Vector2(35, 35),
		"EmissionDirection": "Top", "Size": FxLib.seq(0, 0.35, 1, 0.1), "Transparency": FxLib.seq(0, 0.15, 1, 1),
	})
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		if not is_instance_valid(target) or not target.status_active("Poisoned"):
			conn.stop()
			if is_instance_valid(bubbles):
				bubbles.enabled = false
				attachment.name = "PoisonFxEnding"
				fx.debris(attachment, 1.0)


## The stone shell broke: it shatters in a burst of grey dust.
func _on_petrify_ended(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if not _alive(target):
		return
	var reason: String = data.Reason
	if liora.ready and (reason == "Broken" or reason == "Expired" or reason == "Cleansed"):
		liora.stone_crumble(target, reason == "Broken")
		if reason == "Broken":
			_floating_text(target, "SHATTERED", STONE_COLOR, 0.9)
	elif reason == "Broken":
		glow.impact(target.global_position, STONE_COLOR, 1.2, Color8(120, 120, 125))
		_floating_text(target, "SHATTERED", STONE_COLOR, 0.9)
	elif reason == "Expired":
		glow.poof(target.global_position, STONE_COLOR, 0.8, Color8(120, 120, 125))


## Starshard marks: rings around the enemy per stack; the third hit bursts them (bonus damage + root).
func _on_mark_stacks(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if _alive(target) and vex.ready:
		vex.set_marks(target, _floor_y(), int(data.Stacks), float(data.get("Window", 0.0)), data.get("Proc", false) == true)


## Fade: the combatant vanishes in a burst of smoke, and reappears in another when the invisibility ends (or
## is broken by using an ability).
func _smoke_poof(c: Combatant, ability_id) -> void:
	if _alive(c):
		glow.poof(c.global_position, _ability_color(ability_id), 1.2, _smoke(ability_id))


func _on_vanished(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if not _alive(target):
		return
	var ability_id = data.get("AbilityId")
	_smoke_poof(target, ability_id)
	var seen := {"On": false}
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		if not _alive(target):
			conn.stop()
			return
		var on := target.status_active("Invisible")
		if on:
			seen.On = true
		elif seen.On:
			conn.stop()
			_smoke_poof(target, ability_id)


## Phase Shift: the caster becomes a moving plume of arcane smoke (fog sprites shed behind them, glinting
## motes, a soft light) until Status_Phased clears, then reforms in a burst.
func _on_phase_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.Caster)
	var root := caster
	if not _alive(caster):
		return
	var color := GlowFx.vivid(_ability_color(data.AbilityId))
	var smoke_color := _smoke(data.AbilityId)
	if vex.ready:
		vex.phase_burst(root.global_position, _floor_y())
	var attachment := _root_attachment(root, "PhaseSmoke")
	var smoke := fx.emitter(attachment, {
		"Texture": PHASE_FOG, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot",
		"Color": FxLib.cseq(smoke_color.lerp(color, 0.25), smoke_color), "LightEmission": 0.15, "LightInfluence": 0.0,
		"Rate": 45.0, "Lifetime": FxLib.nr(0.6, 0.9), "Speed": FxLib.nr(0.5, 1.5), "SpreadAngle": Vector2(180, 180),
		"Size": FxLib.seq(0, 4, 1, 7), "Transparency": FxLib.seq(0, 0.3, 1, 1), "Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-60, 60),
	})
	var motes := fx.emitter(attachment, {
		"Texture": PHASE_MOTE, "Color": FxLib.cseq(color), "LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 2.0,
		"Rate": 25.0, "Lifetime": FxLib.nr(0.5, 0.9), "Speed": FxLib.nr(1, 3), "SpreadAngle": Vector2(180, 180),
		"Acceleration": Vector3(0, 2, 0), "Size": FxLib.seq(0, 0.25, 1, 0),
	})
	var light := fx.light(attachment, {"Color": color, "Range": 10.0, "Brightness": 1.5})
	var state := {"Ended": false, "Seen": false}
	var conn := fx.on_frame(func(_dt): pass)
	var finish := func():
		if state.Ended:
			return
		state.Ended = true
		conn.stop()
		if is_instance_valid(attachment):
			smoke.enabled = false
			motes.enabled = false
			light.visible = false
			fx.debris(attachment, 1.0)
		if _alive(root) and vex.ready:
			vex.phase_burst(root.global_position, _floor_y())
	conn.fn = func(_dt):
		if not is_instance_valid(root):
			finish.call()
			return
		if root.status_active("Phased"):
			state.Seen = true
		elif state.Seen:
			finish.call()
	fx.later(data.Duration + 0.5, finish) # safety net if the attribute change is missed


func _on_immune(data: Dictionary) -> void:
	_floating_text(fx.combatant(data.Target), "IMMUNE", COLORS.Absorbed, 0.8)


func _on_status_applied(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if not _alive(target):
		return
	var status: String = data.Status
	var duration: float = data.get("Duration", 0.0)
	var source := fx.combatant(data.get("Source", 0))
	var source_champion: String = source.champion_id if source != null else ""
	# Slows are refreshed every tick; the status label under the health bar shows them instead.
	if status != "Slowed":
		_floating_text(target, status.to_upper(), COLORS.Status, 0.85)
		# Roots (Arcane Snare): shackles hold the target for the root's duration.
		if status == "Rooted" and vex.ready and source_champion != "Ariadne": # (Ariadne's roots: AriadneFx's thread binding)
			vex.shackles(target, _floor_y(), duration)
		# Korrin's stuns get cartoon stars circling the head.
		if status == "Stunned" and korrin.ready and source_champion == "Korrin":
			korrin.stun_stars(target, duration)
		# Maren's: bubbles.
		if status == "Stunned" and maren.ready and source_champion == "Maren":
			maren.stun_bubbles(target, duration)
	if status == "Poisoned":
		_poison_bubbles(target)
	elif status == "Petrified":
		pass # the stone look is the Petrified tint in _update_bodies
	elif status == "Scorched" and korrin.ready:
		korrin.mark(target, _floor_y())


## The caster cancelled their own cast: its wind-up and telegraph simply go away.
func _on_cast_cancelled(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if target == null:
		return
	_clear_telegraphs(target)
	if target == client.local_body():
		_floating_text(target, "CANCELLED", COLORS.Neutral, 0.75)


## A cast that is cut short fizzles out in grey smoke instead of completing.
func _on_interrupted(data: Dictionary) -> void:
	var target := fx.combatant(data.Target)
	if target == null:
		return
	_clear_telegraphs(target)
	if not _alive(target):
		return
	glow.poof(_hand_point(target), COLORS.Fizzle, 0.5, Color8(70, 70, 78))
	_floating_text(target, "INTERRUPTED", COLORS.Status, 0.85)


func _on_death(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target", 0))
	if target != null:
		_clear_telegraphs(target)
	var position = data.get("Position")
	if position == null:
		return
	if ArenaEventFx.USE_TOON and target != null and target.get_attr("Objective", false) == true:
		return # the centre orb: its break (ArenaEventFx, orb_break) is the death effect; the nova smeared over it
	glow.nova(_floor_point(position, 0.8), Color8(200, 160, 255), 5, Color8(50, 40, 70))


# ======================================================================= Thessa, Maren, Korrin events

## Thessa's lightning rods: planted, removed (expired or detonated), thrown, and exploding.
func _on_rod_planted(data: Dictionary) -> void:
	if thessa.ready:
		thessa.plant_rod(int(data.Id), data.Position, _floor_y())


func _on_rod_removed(data: Dictionary) -> void:
	if thessa.ready:
		thessa.remove_rod(int(data.Id), data.get("Reason", ""))


## Static Step's recast: the rod swapped places with Thessa.
func _on_rod_moved(data: Dictionary) -> void:
	if thessa.ready:
		thessa.move_rod(int(data.Id), data.Position, _floor_y())


func _on_rod_thrown(data: Dictionary) -> void:
	if thessa.ready:
		thessa.throw_rod(data.From, data.To, data.FlightTime, _floor_y())


func _on_rod_detonated(data: Dictionary) -> void:
	if thessa.ready:
		thessa.detonate(data.Position, data.Radius, data.get("Sky", false), _floor_y())
	else:
		glow.nova(_floor_point(data.Position, 1), _ability_color(data.get("AbilityId")), data.Radius, _smoke(data.get("AbilityId")))


## Thunderhead: Thessa calls the storm down onto her rods (each RodDetonated draws its strike).
func _on_storm_called(data: Dictionary) -> void:
	var root := fx.combatant(data.Caster)
	if _alive(root) and thessa.ready:
		thessa.storm(root)


## Storm Wall: a lightning wall that stops enemy projectiles until it dissipates.
func _on_barrier_raised(data: Dictionary) -> void:
	if thessa.ready:
		thessa.new_wall(data.From, data.To, data.Duration, _floor_y())
	else:
		var from: Vector3 = data.From
		var to: Vector3 = data.To
		var wall := _cosmetic_part({"Name": "Barrier", "Size": Vector3(0.3, 4, (to - from).length()),
			"CFrame": FxLib.look_at((from + to) / 2.0, to).translated(Vector3(0, 2, 0)),
			"Color": _ability_color(data.AbilityId), "Material": "Neon", "Transparency": 0.5})
		fx.debris(wall, data.Duration)


## Riptide Bubble: a bubble of water that swallows enemy projectiles until it bursts.
func _on_dome_raised(data: Dictionary) -> void:
	if maren.ready:
		maren.new_dome(int(data.Id), data.Position, data.Radius, data.Duration, _floor_y())
	else:
		var bubble := _cosmetic_part({"Name": "Dome", "Shape": "Ball", "Size": Vector3.ONE * data.Radius * 2,
			"CFrame": FxLib.cf(_floor_point(data.Position, 0)), "Color": _ability_color(data.AbilityId), "Material": "ForceField"})
		fx.debris(bubble, data.Duration)


## A barrier stopped an enemy projectile (Riptide Bubble ripples where it swallows one).
func _on_barrier_hit(data: Dictionary) -> void:
	if maren.ready:
		maren.dome_hit(int(data.Id), data.Position)


## Whirlpool: the vortex opens and gathers in front of everyone, then erupts once it has dragged the enemies
## in (WhirlpoolBurst; Fizzled when Maren died while it gathered).
func _on_whirlpool_opened(data: Dictionary) -> void:
	if maren.ready:
		maren.whirlpool(data.Position, data.Radius, data.Gather, _floor_y())
	else:
		var color := _ability_color(data.AbilityId)
		var marker := _disk(data.Position, data.Radius, color, 0.7, FLOOR_LAYER.Telegraph)
		fx.debris(marker, data.Gather)
		_outline(data.Position, data.Radius, color, data.Gather)


func _on_whirlpool_burst(data: Dictionary) -> void:
	if data.get("Fizzled", false):
		return
	if maren.ready:
		maren.whirlpool_burst(data.Position, data.Radius, _floor_y())
	else:
		glow.nova(_floor_point(data.Position, 0.5), _ability_color(data.AbilityId), data.Radius, _smoke(data.AbilityId))


## Kindling Guard's counter: Korrin streaks to the attacker in fire.
func _on_counter_lunge(data: Dictionary) -> void:
	if data.AbilityId == "KindlingGuard" and korrin.ready:
		korrin.lunge(data.From, data.To, _floor_y())


## Cinder Chain: the chain holds while the hooked enemy is dragged in.
func _on_target_pulled(data: Dictionary) -> void:
	var caster_root := fx.combatant(data.Caster)
	var target_root := fx.combatant(data.Target)
	if _alive(caster_root) and _alive(target_root) and data.AbilityId == "CinderChain" and korrin.ready:
		korrin.pull(caster_root, target_root, data.Duration, _floor_y())


## A Scorch was used up (Searing Haymaker, Eruption): it bursts.
func _on_scorch_consumed(data: Dictionary) -> void:
	var root := fx.combatant(data.Target)
	if _alive(root) and korrin.ready:
		korrin.scorch_burst(root)
	elif _alive(root):
		glow.impact(root.global_position, _ability_color(data.get("AbilityId")), 1, _smoke(data.get("AbilityId")))


# ======================================================================= Mammon / Plutus fallbacks

## Events only MammonFx / PlutusFx draw (EffectsController has no handler for them). While a module is not
## ready (stub, or its meshes missing) a plain generic look keeps them readable. Godot addition.
func _fallback(kind: String, data: Dictionary) -> void:
	if not mammon.ready:
		match kind:
			"OilThrown", "GambleThrown":
				var from: Vector3 = data.From + Vector3(0, 1, 0)
				var to := _floor_point(data.Position, 0.4)
				_glow_lob(_ability_color(data.AbilityId), from, to, clampf((to - from).length() * 0.25, 2, 6), data.FlightTime)
			"OilPoolCreated":
				var pool := _disk(data.Position, data.Radius, Color8(40, 30, 20), 0.25, FLOOR_LAYER.Marker)
				pool.material = "SmoothPlastic"
				_pools[int(data.Id)] = pool
				fx.debris(pool, float(data.Duration) + 0.5)
			"OilPoolEnded":
				var pool = _pools.get(int(data.Id))
				_pools.erase(int(data.Id))
				if pool != null and is_instance_valid(pool):
					pool.queue_free()
			"GambleLanded", "StatueBurst":
				glow.nova(_floor_point(data.Position, 0.5), _ability_color(data.AbilityId), data.Radius, DEFAULT_THEME.Smoke)
			"StatueStarted":
				_smoke_poof(fx.combatant(data.Caster), data.AbilityId)
			"Ignited":
				var target := fx.combatant(data.Target)
				if _alive(target):
					glow.impact(target.global_position, Color8(255, 140, 50), 0.6, DEFAULT_THEME.Smoke)
	if not plutus.ready:
		match kind:
			"WallRaised":
				_wall_visual(data)
			"BurrowStarted":
				_smoke_poof(fx.combatant(data.Caster), data.AbilityId)
			"BurrowSurfacing":
				_filling_zone(data.Position, data.Radius, _ability_color(data.AbilityId), data.Duration)
			"BurrowSurfaced":
				glow.nova(_floor_point(data.Position, 0.5), _ability_color(data.AbilityId), data.Radius, DEFAULT_THEME.Smoke)
			"Crystallizing":
				var target := fx.combatant(data.Target)
				if _alive(target):
					_floating_text(target, "CRYSTALLIZING", _ability_color(data.AbilityId), 0.85)


## Fallback ring wall look: upright panels around the ring.
func _wall_visual(data: Dictionary) -> void:
	var entry: Dictionary = _walls.get(int(data.Id), {})
	var color := _ability_color(data.AbilityId)
	var centre: Vector3 = data.Position
	var radius: float = data.Radius
	var segments := int(data.Segments)
	var height: float = data.get("Height", 6.0)
	var thickness: float = data.get("Thickness", 0.8)
	var visual := Node3D.new()
	visual.name = "WallVisual"
	fx.add_child(visual)
	for i in range(segments):
		var angle := (i + 0.5) / segments * TAU
		var position := _floor_point(centre + Vector3(cos(angle) * radius, 0, sin(angle) * radius), 0)
		var panel := _cosmetic_part({"Name": "WallPanel", "Material": "Glass", "Color": color, "Transparency": 0.15,
			"Size": Vector3(2.0 * radius * sin(PI / segments) * 0.95, 0.2, thickness)})
		panel.reparent(visual)
		var frame := FxLib.look_at(position, position + FxLib.flat_unit(centre - position))
		panel.cframe = frame.translated(Vector3(0, 0.1, 0))
		fx.tween(panel, 0.15, {"size": Vector3(panel.size.x, height, thickness), "cframe": frame.translated(Vector3(0, height / 2.0, 0))}, "Back", "Out")
	entry.Visual = visual
	_walls[int(data.Id)] = entry


## A joined client raises its own solid copy of a ring wall, so its own movement prediction is blocked too.
func _wall_body_raised(data: Dictionary) -> void:
	var id := int(data.Id)
	var entry: Dictionary = _walls.get(id, {})
	_walls[id] = entry
	if Net.is_server():
		return
	var centre: Vector3 = data.Position
	var radius: float = data.Radius
	var segments := int(data.Segments)
	var height: float = data.get("Height", 6.0)
	var thickness: float = data.get("Thickness", 0.8)
	client.sched.delay(0.15, func():
		if not _walls.has(id) or _walls[id] != entry:
			return
		var body := StaticBody3D.new()
		body.collision_layer = Config.LAYER_ABILITY_WALL
		body.collision_mask = 0
		for i in range(segments):
			var angle := (i + 0.5) / segments * TAU
			var position := centre + Vector3(cos(angle) * radius, height / 2.0, sin(angle) * radius)
			var shape := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = Vector3(2.0 * radius * sin(PI / segments) + thickness * 0.5, height, thickness)
			shape.shape = box
			shape.transform = Transform3D(Basis.looking_at(Geo.flat_unit(centre - position), Vector3.UP), position)
			body.add_child(shape)
		client.world.ability_walls.add_child(body)
		entry.Body = body)


## Khepri's Sandwall: a joined client raises its own solid copy (the arc's box segments, KhepriService.wall_body).
var _sandwalls: Dictionary = {} # id -> StaticBody3D


func _sandwall_body_raised(data: Dictionary) -> void:
	if Net.is_server():
		return
	var id := int(data.Id)
	var arc := {"Centre": data.Centre, "Radius": float(data.Radius), "From": float(data.From), "To": float(data.To)}
	_sandwalls[id] = null
	client.sched.delay(0.15, func():
		if not _sandwalls.has(id):
			return
		var body := KhepriService.wall_body(arc, int(data.Segments), float(data.Height), float(data.Thickness))
		client.world.ability_walls.add_child(body)
		_sandwalls[id] = body)


func _wall_lowered(id: int) -> void:
	var entry = _walls.get(id)
	if entry == null:
		return
	_walls.erase(id)
	var visual = entry.get("Visual")
	if visual != null and is_instance_valid(visual):
		for panel in visual.get_children():
			fx.tween(panel, 0.2, {"size": Vector3(panel.size.x, 0.1, panel.size.z), "transparency": 1.0}, "Quad", "In")
		fx.debris(visual, 0.22)
	var body = entry.get("Body")
	if body != null and is_instance_valid(body):
		body.queue_free()


# ======================================================================= per frame

func _process(_dt: float) -> void:
	_update_aim_previews()
	_update_telegraphs()
	_update_projectiles()
	_update_bodies()
	_overlay.queue_redraw()


func _update_telegraphs() -> void:
	var clock := Sched.clock()
	for i in range(_telegraphs.size() - 1, -1, -1):
		if i >= _telegraphs.size():
			continue
		var telegraph: Dictionary = _telegraphs[i]
		if not _alive(telegraph.Root):
			_telegraphs.remove_at(i)
			_destroy_telegraph(telegraph)
		elif clock >= telegraph.EndsAt:
			_telegraphs.remove_at(i)
			_destroy_telegraph(telegraph)
			if telegraph.get("OnComplete") != null:
				telegraph.OnComplete.call()
		else:
			_place_telegraph(telegraph)


## Status looks on bodies (HealthBarController / HighlightController): hidden when dead or underground,
## ghostly when phased, hidden from enemies when invisible, grey stone when petrified, gold when gilded.
func _update_bodies() -> void:
	var my_team: String = client.view_team() # "" for a spectator: sees everyone
	for c in client.world.combatant_list():
		if c.body == null:
			continue
		var fade := fx.body_hidden(c) # a module sinking or fading the body (Plutus' burrow), 0..1
		# Plutus' Blender body sinks into the floor (PlutusFx) before Burrowed hides it
		var burrowed: bool = c.status_active("Burrowed") and not (PlutusFx.USE_TOON and c.champion_id == "Plutus" and fade < 0.99)
		# Phase Shift: only the smoke shows, to everyone
		var hidden: bool = c.is_dead() or burrowed or c.status_active("Phased") \
				or (c.status_active("Invisible") and my_team != "" and c.team != my_team) or fade >= 0.99
		c.body.visible = not hidden
		# Nightfall: enemies inside their team's fog show as dark silhouettes (HealthBarController.refreshShroud)
		fx.set_shrouded(c, c.status_active("Shrouded") and my_team != "" and c.team != my_team)
		fx.apply_highlight(c)
		var tint := Color(1, 1, 1, 1)
		var stone: bool = c.status_active("Petrified")
		if stone:
			tint = STONE_COLOR # Luau stoneLook: every part turns the one stone grey (not a tint)
		elif c.status_active("Gilded"):
			tint = Color(1.0, 0.85, 0.3)
		var alpha := 0.35 if c.status_active("Invisible") else 1.0
		_tint_body(c, tint, alpha * (1.0 - fade), stone)


## Tints the body's own materials. A part whose material a champion module has swapped for its own look
## (Plutus' crystal, Mammon's gold statue) keeps that look untouched.
func _tint_body(c: Combatant, tint: Color, alpha: float, replace := false) -> void:
	var key := "%s/%.2f/%s" % [tint.to_html(), alpha, replace]
	if c.get_meta("tint_key", "") == key:
		return
	c.set_meta("tint_key", key)
	# a Blender body (Combatant._toon_body): its materials take the opacity, stone and gold through shader
	# uniforms (Plutus' and Mammon's modules drive their own bodies' looks)
	var model := c.body.get_node_or_null("ToonBody") as ToonEffect
	if model != null and not TINT_OWN_BODY.has(c.champion_id):
		if not model.is_node_ready():
			c.set_meta("tint_key", "") # try again once its materials exist
		else:
			model.set_body_look(alpha, 1.0 if replace else 0.0, Color.WHITE if replace else tint)
	for part in c.body.get_children():
		if part is MeshInstance3D:
			if not part.has_meta("own_material"):
				part.set_meta("own_material", part.material_override)
			if part.material_override != part.get_meta("own_material"):
				c.set_meta("tint_key", "") # re-tint once the module restores the body
				continue
			var m: StandardMaterial3D = part.material_override
			if not part.has_meta("base_color"):
				part.set_meta("base_color", m.albedo_color)
			var base: Color = part.get_meta("base_color")
			m.albedo_color = Color(tint.r, tint.g, tint.b, alpha) if replace else Color(base.r * tint.r, base.g * tint.g, base.b * tint.b, alpha)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if alpha < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED


## Cast bars and counter labels, anchored just above each combatant's health bar (as the BillboardGuis were).
func _draw_overlay() -> void:
	var camera: Camera3D = client.camera
	if camera == null:
		return
	var font := ThemeDB.fallback_font
	var my_team: String = client.view_team()
	for node in get_children():
		if not (node is Billboard) or node.is_queued_for_deletion():
			continue
		var c: Combatant = node.caster
		if not _alive(c) or c.is_dead() or c.status_active("Phased") or (c.status_active("Invisible") and my_team != "" and c.team != my_team):
			continue
		var top: Vector3 = c.global_position + Vector3.UP * (4.4 + c.lift)
		if camera.is_position_behind(top):
			continue
		var p := camera.unproject_position(top)
		if node.counter:
			var a := clampf((Sched.clock() - node.born) / 0.1, 0.0, 1.0)
			var size := font.get_string_size(node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22)
			var at := Vector2(p.x - size.x / 2.0, p.y - 34)
			_overlay.draw_string_outline(font, at, node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, 5, Color(0, 0, 0, 0.7 * a))
			_overlay.draw_string(font, at, node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color(node.color, a))
		else:
			var width := 94.0
			var origin := Vector2(p.x - width / 2.0, p.y - 36)
			var size := font.get_string_size(node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
			var at := Vector2(p.x - size.x / 2.0, origin.y - 3)
			_overlay.draw_string_outline(font, at, node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 4, Color(0, 0, 0, 0.8))
			_overlay.draw_string(font, at, node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ToonFx.lighten(node.color, 0.6))
			_overlay.draw_rect(Rect2(origin - Vector2(1.5, 1.5), Vector2(width + 3, 10)), Color(0, 0, 0))
			_overlay.draw_rect(Rect2(origin, Vector2(width, 7)), Color8(24, 22, 32))
			_overlay.draw_rect(Rect2(origin, Vector2(width * clampf(node.progress, 0.0, 1.0), 7)), node.color)
