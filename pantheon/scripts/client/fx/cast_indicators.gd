class_name CastIndicators
extends Node3D
## Skillshot cast indicators, shown to EVERYONE (enemies included) through a skillshot's wind-up: a charge-up
## at the point the shot leaves from -- the hand, or the weapon / staff / lyre tip (BodyAnim anchors) -- in that
## champion's kit: a banded core with a white-hot heart that swells through the cast, pieces of the kit
## orbiting in toward it (Vex's star shards, Bront's molten axe-heads, Nyx's kunai, Liora's petrifying stone,
## Korrin's chain links and flames, Thessa's lightning, Ariadne's needles, Tamamo's paper charms and foxfire,
## Maren's water drops), and a real light that pools on the floor round the caster, brightening as the cast
## completes and pulsing in its last moments. On the release the core pops (bigger, then gone), the pieces fly
## out along the aim and the light flashes and fades over FADE_OUT; nothing vanishes at once.
##
## Merge abilities (Plutus' Crystal Barrage / Shatterquake, Ostra's Daybreak, Lyra's Discord, Skadi's Frost
## Javelin) already have a Blender hand wind-up from their kit module: they only get the core and the light
## (no orbiting pieces). For every other ability here the indicator replaces the hand wind-up that would have
## drawn there (Effects skips the generic hand gather and hides a module cast's non-preview parts).
##
## Hostile vs friendly: an enemy's indicator has a red-crowned core, red ink outlines and a light pushed toward
## red; ours and our team's (and a spectator's view) keep the champion's colour with near-black ink.
##
## Server events: CastStarted starts one (Duration is the wind-up), AbilityFired releases it (a Channel holds it
## through its shots), Interrupted / CastCancelled / Death fade it; Frost Javelin uses ChargeStarted /
## ChargeEnded. Each indicator owns two materials (pieces, ink), one light and no instance uniforms.

const FADE_IN := 0.07
const FADE_OUT := 0.2
const CHARGE_SHOW := 0.1 # a javelin tap shorter than this draws nothing
const HOSTILE := Color(1.0, 0.12, 0.1)
const HOSTILE_INK := Color(0.7, 0.0, 0.05, 1.0)
const FRIEND_INK := Color(0.05, 0.03, 0.09, 1.0)
const SCALE := 1.7 # the whole indicator (it reads at the game camera's distance, about a head across at full charge)

const SHADER_BODY := preload("res://shaders/cast_toon.gdshader")
const SHADER_INK := preload("res://shaders/cast_ink.gdshader")

const PAL := {
	"Vex": {"T": Color8(150, 105, 255), "D": Color8(46, 34, 92), "M": Color8(140, 100, 235), "L": Color8(205, 185, 255), "H": Color8(200, 240, 255), "X": Color8(120, 220, 255)},
	"VexSnare": {"T": Color8(255, 110, 230), "D": Color8(76, 26, 92), "M": Color8(225, 100, 215), "L": Color8(255, 185, 245), "H": Color8(255, 225, 250), "X": Color8(255, 140, 230)},
	"Bront": {"T": Color8(255, 140, 40), "D": Color8(34, 30, 32), "M": Color8(78, 72, 76), "L": Color8(124, 116, 118), "H": Color8(255, 165, 55), "X": Color8(255, 140, 50)},
	"Nyx": {"T": Color8(90, 255, 200), "D": Color8(22, 16, 34), "M": Color8(50, 66, 76), "L": Color8(95, 130, 140), "H": Color8(130, 255, 205), "X": Color8(120, 255, 200)},
	"Liora": {"T": Color8(120, 240, 160), "D": Color8(78, 84, 86), "M": Color8(142, 146, 148), "L": Color8(206, 212, 208), "H": Color8(150, 255, 185), "X": Color8(130, 245, 170)},
	"Korrin": {"T": Color8(255, 120, 30), "D": Color8(150, 34, 16), "M": Color8(245, 108, 30), "L": Color8(255, 190, 80), "H": Color8(255, 226, 120), "X": Color8(70, 50, 46)},
	"Thessa": {"T": Color8(90, 170, 255), "D": Color8(34, 50, 124), "M": Color8(88, 150, 235), "L": Color8(170, 220, 255), "H": Color8(205, 240, 255), "X": Color8(255, 255, 255)},
	"Plutus": {"T": Color8(80, 205, 255), "D": Color8(56, 54, 130), "M": Color8(80, 195, 255), "L": Color8(190, 240, 255), "H": Color8(225, 250, 255), "X": Color8(168, 118, 248)},
	"Ariadne": {"T": Color8(235, 50, 80), "D": Color8(110, 14, 30), "M": Color8(200, 200, 216), "L": Color8(240, 240, 248), "H": Color8(255, 150, 165), "X": Color8(225, 46, 70)},
	"Tamamo": {"T": Color8(70, 160, 255), "D": Color8(45, 105, 235), "M": Color8(110, 190, 255), "L": Color8(190, 228, 255), "H": Color8(200, 240, 255), "X": Color8(215, 40, 30), "P": Color8(246, 238, 222)},
	"Skadi": {"T": Color8(110, 215, 255), "D": Color8(22, 44, 100), "M": Color8(105, 195, 245), "L": Color8(220, 244, 255), "H": Color8(225, 250, 255), "X": Color8(60, 150, 230)},
	"Maren": {"T": Color8(60, 170, 240), "D": Color8(24, 60, 120), "M": Color8(45, 125, 210), "L": Color8(110, 205, 250), "H": Color8(200, 245, 255), "X": Color8(220, 245, 255)},
	"Ostra": {"T": Color8(255, 190, 70), "D": Color8(84, 26, 62), "M": Color8(255, 176, 70), "L": Color8(255, 230, 175), "H": Color8(255, 240, 200), "X": Color8(255, 135, 165)},
	"Lyra": {"T": Color8(255, 60, 180), "D": Color8(62, 14, 92), "M": Color8(255, 46, 170), "L": Color8(255, 150, 215), "H": Color8(110, 240, 255), "X": Color8(80, 235, 255)},
}

## Per ability: Pal, Orbit (kit pieces circling in; alternated when several), Anchor (BodyAnim point the shot
## leaves from), Merge (the kit module already draws a hand wind-up: core + light only), Size, Charge (a
## hold-to-charge: ChargeStarted / ChargeEnded).
const STYLES := {
	"PiercingBolt": {"Pal": "Vex", "Orbit": ["shard"], "Anchor": "Hand", "Size": 1.0},
	"ArcaneSnare": {"Pal": "VexSnare", "Orbit": ["star"], "Anchor": "Hand", "Size": 1.0},
	"AxeThrow": {"Pal": "Bront", "Orbit": ["axe"], "Anchor": "Hand", "Size": 1.05},
	"NyxDagger": {"Pal": "Nyx", "Orbit": ["kunai"], "Anchor": "Hand", "Size": 0.9},
	"UmbralHook": {"Pal": "Nyx", "Orbit": ["kunai"], "Anchor": "Hand", "Size": 1.05},
	"Petrify": {"Pal": "Liora", "Orbit": ["rock"], "Anchor": "Hand", "Size": 1.1},
	"CinderChain": {"Pal": "Korrin", "Orbit": ["link"], "Anchor": "Hand", "Size": 1.0},
	"BlazeRush": {"Pal": "Korrin", "Orbit": ["flame"], "Anchor": "Hand", "Size": 1.1},
	"ForkedLightning": {"Pal": "Thessa", "Orbit": ["bolt", "spark"], "Anchor": "Hand", "Size": 1.1},
	"Undertow": {"Pal": "Maren", "Orbit": ["gem"], "Anchor": "Hand", "Size": 1.0},
	"Reel": {"Pal": "Ariadne", "Orbit": ["needle"], "Anchor": "Hand", "Size": 1.0},
	"FoxMaskCharm": {"Pal": "Tamamo", "Orbit": ["ofuda", "foxfire"], "Anchor": "Hand", "Size": 1.0},
	"CrystalBarrage": {"Pal": "Plutus", "Anchor": "Tip", "Merge": true, "Size": 0.9},
	"Shatterquake": {"Pal": "Plutus", "Anchor": "Tip", "Merge": true, "Size": 1.1},
	"Daybreak": {"Pal": "Ostra", "Anchor": "Hand", "Merge": true, "Size": 0.9},
	"Discord": {"Pal": "Lyra", "Anchor": "Tip", "Merge": true, "Size": 0.85},
	"FrostJavelin": {"Pal": "Skadi", "Anchor": "Tip", "Merge": true, "Size": 0.8, "Charge": true},
}

var fx: FxWorld
var is_ready := false
var _live: Dictionary = {} # caster cid -> Ind (its wind-up in progress)
var _fading: Array = [] # Ind releasing / fading out
var stats := {"Started": 0, "Peak": 0}


class Ind:
	var cid := 0
	var caster: Combatant
	var ability := ""
	var style: Dictionary
	var pal: Dictionary
	var hostile := false
	var charge := false
	var root: Node3D
	var mats: Array = [] # [body, ink]
	var orbit_mms: Array = [] # [MultiMeshInstance3D], one per Orbit piece
	var orbit_count := 0
	var core: MeshInstance3D
	var light: OmniLight3D
	var light_color := Color.WHITE
	var born := 0.0
	var delay := 0.0
	var duration := 0.3
	var hold_until := 0.0
	var out_at := -1.0
	var released := false
	var expires := 0.0
	var dir := Vector3.FORWARD


func init(world: FxWorld) -> void:
	fx = world
	is_ready = true
	_prewarm.call_deferred()


## Whether this ability draws a cast indicator (Effects then leaves out the hand wind-up it replaces).
static func covers(ability_id) -> bool:
	return ability_id != null and STYLES.has(str(ability_id))


## Indicators alive now (tests / perf).
func live_count() -> int:
	return _live.size() + _fading.size()


## Builds every kit's pieces now and draws both materials once in front of the camera for a few frames, so the
## first cast of a match does not stall on mesh building / shader compiles.
func _prewarm() -> void:
	if not is_inside_tree():
		return
	for id in STYLES:
		var style: Dictionary = STYLES[id]
		for piece in style.get("Orbit", []):
			CastMeshes.get_mesh(piece, PAL[style.Pal], style.Pal)
		CastMeshes.get_mesh("core", PAL[style.Pal], style.Pal)
		CastMeshes.get_mesh("core", _hostile_pal(PAL[style.Pal]), style.Pal + "Hostile")
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	var warm := Node3D.new()
	add_child(warm)
	if cam != null:
		warm.global_transform = Transform3D(Basis().scaled(Vector3.ONE * 0.01), cam.global_position - cam.global_basis.z * 3.0)
	var mesh := CastMeshes.get_mesh("core", PAL.Vex, "Vex")
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _material(SHADER_BODY, 0)
	node.material_overlay = _material(SHADER_INK, 0)
	warm.add_child(node)
	var mm := MultiMeshInstance3D.new()
	mm.multimesh = MultiMesh.new()
	mm.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	mm.multimesh.mesh = mesh
	mm.multimesh.instance_count = 1
	mm.material_override = _material(SHADER_BODY, 0)
	mm.material_overlay = _material(SHADER_INK, 0)
	warm.add_child(mm)
	get_tree().create_timer(0.3).timeout.connect(func():
		if is_instance_valid(warm):
			warm.queue_free())


# ------------------------------------------------------------------ events

func on_event(kind: String, data: Dictionary) -> void:
	if not is_ready:
		return
	match kind:
		"CastStarted":
			var id := str(data.get("AbilityId", ""))
			if STYLES.has(id) and not STYLES[id].get("Charge", false):
				_start(data, id, float(data.get("Duration", 0.3)), false)
		"ChargeStarted":
			var id := str(data.get("AbilityId", ""))
			if STYLES.has(id) and STYLES[id].get("Charge", false):
				_start(data, id, float(data.get("ChargeTime", 1.0)), bool(data.get("Primed", false)))
		"ChargeEnded":
			_release(int(data.get("Caster", 0)), "")
		"AbilityFired":
			_release(int(data.get("Caster", 0)), str(data.get("AbilityId", "")))
		"Interrupted", "CastCancelled", "Death":
			_fade(int(data.get("Target", 0)), false)


func _start(data: Dictionary, id: String, duration: float, primed: bool) -> void:
	var caster := fx.combatant(data.get("Caster"))
	if caster == null or not is_instance_valid(caster) or caster.removed:
		return
	_fade(caster.cid, false)
	var style: Dictionary = STYLES[id]
	var ind := Ind.new()
	ind.cid = caster.cid
	ind.caster = caster
	ind.ability = id
	ind.style = style
	ind.pal = PAL[style.Pal]
	ind.charge = style.get("Charge", false)
	ind.hostile = _hostile(caster)
	ind.born = Sched.clock()
	ind.duration = maxf(duration, 0.05)
	if ind.charge:
		ind.delay = CHARGE_SHOW
		if primed:
			ind.born -= ind.duration
			ind.delay = 0.0
		ind.expires = ind.born + float(Defs.ability(id).get("Javelin", {}).get("MaxHold", 5.0)) + 1.0
	else:
		ind.expires = ind.born + ind.duration + Config.COMBAT.ReleaseGrace + 0.6
	ind.dir = _aim(caster)
	_build(ind)
	_live[ind.cid] = ind
	stats.Started += 1
	stats.Peak = maxi(stats.Peak, live_count())
	_update(ind, Sched.clock(), 0.0)


func _release(cid: int, ability: String) -> void:
	var ind: Ind = _live.get(cid)
	if ind == null or ind.out_at >= 0.0 or (ability != "" and ability != ind.ability):
		return
	var channel = Defs.ability(ind.ability).get("Channel")
	if channel is Dictionary and ability != "":
		# the shots go out one by one: the charge stays lit (at its brightest) until the last
		ind.hold_until = Sched.clock() + (float(channel.Count) - 1.0) * float(channel.Interval) + 0.05
		ind.expires = ind.hold_until + 0.5
		return
	_fade(cid, true)


func _fade(cid: int, released: bool) -> void:
	var ind: Ind = _live.get(cid)
	if ind == null or ind.out_at >= 0.0:
		return
	ind.out_at = Sched.clock()
	ind.released = released
	_live.erase(cid)
	_fading.append(ind)


func _hostile(caster: Combatant) -> bool:
	var client = fx.client
	if client == null:
		return false
	if client.has_method("is_spectator") and client.is_spectator():
		return false
	var me = client.local_body()
	if me == null or not is_instance_valid(me):
		return false
	return caster != me and caster.team != me.team


func _aim(caster: Combatant) -> Vector3:
	var client = fx.client
	if client != null and caster == client.local_body():
		return Geo.flat_unit(client.aim_direction(), caster.facing())
	return Geo.flat_unit(caster.facing(), Vector3.FORWARD)


## Where the shot leaves from: the ability's BodyAnim anchor (weapon tip or hand), else the hand, else the
## generic hand height in front of the body.
func _anchor(ind: Ind) -> Vector3:
	var c := ind.caster
	var which: String = ind.style.get("Anchor", "Hand")
	var node := BodyAnim.anchor(c, which)
	if node == null and which != "Hand":
		node = BodyAnim.anchor(c, "Hand")
	# held just in front of the hand / tip, along the aim, so the body does not hide it from the camera above
	var lead := ind.dir * 0.9 * float(ind.style.get("Size", 1.0)) * SCALE + Vector3(0, 0.35, 0)
	if node != null:
		return node.global_position + lead
	return c.global_position + ind.dir * 1.4 + Vector3(0, 1.2, 0) + lead


# ------------------------------------------------------------------ building

## The palette of an enemy's core: red crown bands round the champion's white-hot heart.
static func _hostile_pal(pal: Dictionary) -> Dictionary:
	var out := pal.duplicate()
	out.M = HOSTILE
	out.L = HOSTILE.lerp(Color.WHITE, 0.4)
	out.D = Color8(90, 0, 10)
	return out


func _material(shader: Shader, priority: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	m.render_priority = priority
	return m


func _build(ind: Ind) -> void:
	ind.root = Node3D.new()
	ind.root.name = "CastIndicator_" + ind.ability
	add_child(ind.root)
	var body := _material(SHADER_BODY, 3)
	var ink := _material(SHADER_INK, 2)
	ink.set_shader_parameter("ink", HOSTILE_INK if ind.hostile else FRIEND_INK)
	ink.set_shader_parameter("grow", 0.08 if ind.hostile else 0.06)
	ind.mats = [body, ink]
	var pal_id: String = ind.style.Pal
	var pieces: Array = ind.style.get("Orbit", [])
	if not ind.style.get("Merge", false) and not pieces.is_empty():
		ind.orbit_count = 4 if pieces.size() > 1 else 3
		for k in range(pieces.size()):
			var count := 0
			for j in range(ind.orbit_count):
				if j % pieces.size() == k:
					count += 1
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = CastMeshes.get_mesh(pieces[k], ind.pal, pal_id)
			mm.instance_count = count
			var node := MultiMeshInstance3D.new()
			node.multimesh = mm
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.material_override = body
			node.material_overlay = ink
			ind.root.add_child(node)
			ind.orbit_mms.append(node)
	ind.core = MeshInstance3D.new()
	# an enemy's core is crowned in red (the hostile read); the kit pieces round it keep the champion's colours
	ind.core.mesh = CastMeshes.get_mesh("core", _hostile_pal(ind.pal), pal_id + "Hostile") if ind.hostile else CastMeshes.get_mesh("core", ind.pal, pal_id)
	ind.core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ind.core.material_override = body
	ind.core.material_overlay = ink
	ind.root.add_child(ind.core)
	ind.light = OmniLight3D.new()
	ind.light_color = ind.pal.T.lerp(HOSTILE, 0.6) if ind.hostile else ind.pal.T
	ind.light.light_color = ind.light_color
	ind.light.shadow_enabled = false
	ind.light.light_energy = 0.0
	ind.light.omni_attenuation = 1.4
	ind.root.add_child(ind.light)


# ------------------------------------------------------------------ per frame

func _process(dt: float) -> void:
	if _live.is_empty() and _fading.is_empty():
		return
	var now := Sched.clock()
	for cid in _live.keys():
		var ind: Ind = _live[cid]
		if not _valid(ind.caster):
			_fade(cid, false)
			continue
		if now >= ind.expires or (ind.hold_until > 0.0 and now >= ind.hold_until):
			_fade(cid, ind.hold_until > 0.0)
			continue
		_update(ind, now, dt)
	for i in range(_fading.size() - 1, -1, -1):
		var ind: Ind = _fading[i]
		if now - ind.out_at >= FADE_OUT or not is_instance_valid(ind.root):
			_fading.remove_at(i)
			if is_instance_valid(ind.root):
				ind.root.queue_free()
			continue
		_update(ind, now, dt)


func _valid(c) -> bool:
	return c != null and is_instance_valid(c) and not c.removed and c.alive


func _update(ind: Ind, now: float, _dt: float) -> void:
	var age := now - ind.born
	var shown := age - ind.delay
	var p := clampf(age / ind.duration, 0.0, 1.0)
	if ind.hold_until > 0.0:
		p = 1.0
	var fade_in := clampf(shown / FADE_IN, 0.0, 1.0)
	var u := clampf((now - ind.out_at) / FADE_OUT, 0.0, 1.0) if ind.out_at >= 0.0 else 0.0
	# a release keeps full opacity through its pop, then fades; an interrupt just fades
	var fade := fade_in * (1.0 - (u * u if ind.released else u))
	for m in ind.mats:
		m.set_shader_parameter("fade", fade)
	ind.root.visible = fade > 0.001
	if not ind.root.visible:
		ind.light.light_energy = 0.0
		return
	if _valid(ind.caster) and ind.out_at < 0.0:
		ind.dir = _aim(ind.caster)
		ind.root.global_transform = Transform3D(Basis.looking_at(ind.dir, Vector3.UP), _anchor(ind))
	var size: float = float(ind.style.get("Size", 1.0)) * SCALE
	var merge: bool = ind.style.get("Merge", false)
	# the last moments of the cast pulse: it is about to fire
	var urgent := 0.0
	if p > 0.72 and ind.out_at < 0.0:
		urgent = 0.5 + 0.5 * sin(now * 34.0)
	# the core: swells with the cast; a release pops it bigger, then it shrinks away
	var core := lerpf(0.3, 0.9 if not merge else 0.8, p) * size * fade_in * (1.0 + 0.12 * urgent)
	if ind.out_at >= 0.0:
		core *= (1.0 + 0.8 * minf(u / 0.3, 1.0)) * (1.0 - u) if ind.released else (1.0 - u)
	ind.core.transform = Transform3D(Basis(Vector3.UP, now * 5.0).scaled(Vector3.ONE * maxf(core, 0.0001)), Vector3.ZERO)
	# the kit pieces orbit in toward the core; on the release they fly out along the aim and shrink
	if ind.orbit_count > 0:
		var radius := lerpf(1.45, 0.75, p) * size
		var s := 0.7 * (0.55 + 0.45 * p) * size * fade_in
		var slots := []
		for mm_node in ind.orbit_mms:
			slots.append(0)
		for j in range(ind.orbit_count):
			var a := now * 7.5 + j * TAU / ind.orbit_count
			var pos := Vector3(cos(a) * radius, 0.18 * sin(a * 2.0 + j), sin(a) * radius)
			var piece_scale := s
			if ind.out_at >= 0.0:
				if ind.released:
					pos = pos * (1.0 - u) + Vector3(0, 0, -3.5 * u)
				piece_scale *= 1.0 - u
			var tangent := Vector3(-sin(a), 0.0, cos(a))
			var basis := Basis.looking_at(tangent, Vector3.UP).scaled(Vector3.ONE * maxf(piece_scale, 0.0001))
			var k := j % ind.orbit_mms.size()
			(ind.orbit_mms[k] as MultiMeshInstance3D).multimesh.set_instance_transform(slots[k], Transform3D(basis, pos - Vector3(0, 0.25 * piece_scale, 0)))
			slots[k] += 1
	# the light: pools on the floor round the caster, brighter as the cast completes; flashes on the release
	var energy := lerpf(0.8, 3.0, p) * fade_in * (1.0 + 0.35 * urgent)
	var reach := lerpf(4.0, 7.5, p) * float(ind.style.get("Size", 1.0))
	if ind.out_at >= 0.0:
		if ind.released:
			energy = lerpf(6.0, 0.0, u)
			reach *= 1.0 + 0.4 * (1.0 - u)
		else:
			energy *= 1.0 - u
	ind.light.light_energy = energy
	ind.light.omni_range = reach
	# low over the floor, so it pools there round the caster rather than washing their body out
	var at := ind.root.global_position
	ind.light.global_position = Vector3(at.x, Config.ARENA.FloorY + 1.1, at.z)
