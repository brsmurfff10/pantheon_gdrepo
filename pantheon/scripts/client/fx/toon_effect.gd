class_name ToonEffect
extends Node3D
## Copied from Myth (myth_gamedev/myth-arpg/scripts/vfx/toon_effect.gd) to play the Plutus effects
## exported by myth_gamedev/vfx/plutus_champion_toon/scripts/export_pantheon.py (res://assets/vfx/plutus_*).
## Changes from Myth: fixed camera yaw 0, Myth's per-effect light/stretch/underlay tables emptied.
## Plays a toon VFX exported from Blender by vfx/shared/godot_export.py.
##
## res://assets/vfx/<effect_id>/ holds the .glb (meshes + baked motion, one
## animation), a .json sidecar (per-object prop tracks such as erode/fade/
## reveal, the material -> shader map, frame count, named events) and
## mats/*.gdshader (each Blender node material translated to Godot). This node
## instances the glb, swaps every imported material for its translated
## ShaderMaterial, then steps the animation + prop tracks + shader clocks on
## the authored 30 fps timeline, firing `event` signals (e.g. "impact" -- the
## frame the ability should deal damage) and freeing itself at the end.
##
## Usage:
##   var fx := ToonEffect.spawn("divine_judgment", _ability_parent(), target_pos)
##   fx.event.connect(func(n): if n == "impact": _deal_damage())
##
## Effects are authored for a camera looking toward Godot -Z (yaw 0); spawn()
## turns the root by the live camera yaw so the "faces the camera" parts keep
## facing it. Directional effects (projectiles, cones) are authored along a
## fixed axis instead -- spawn_aimed() turns that axis toward an aim vector.
##
## Looping: if the export carries loop_start/loop_end events and `looping` is
## on, playback wraps inside that window until finish() is called (toggles,
## channels, effects whose gameplay duration varies), then plays the outro.
## Probes: positions of named objects per frame (export "probe=" option),
## read with probe_position() for hit tests on things that travel.

## Real light for "energy" effects (Blender's look got its glow from bloom;
## in the game that doesn't light the ground or the characters). Per effect:
## one or more OmniLight3Ds, colour from the effect's palette, energy keyed
## on the authored frames [[frame, energy], ...] (piecewise linear; frames
## inside a loop window repeat with it). "probe" makes the light ride an
## exported probe (projectiles); "y" is its height above the effect origin.
## Range/height scale with the effect.
const LIGHTS := {}

signal event(event_name: String)
signal finished

@export var effect_id: String = ""
## Playback rate; 1.0 = authored speed.
@export var speed: float = 1.0
@export var free_on_finish: bool = true
## Wrap between the loop_start/loop_end events until finish() is called.
@export var looping: bool = false
## When set, the effect's origin tracks this node every frame (auras, toggles).
var follow: Node3D = null
## Effects are authored with the ground at their origin; spawn()/follow drop
## the origin onto the terrain under the given point (characters' origins
## sit at their capsule centre, ~0.9 m up -- see ground_y()).
var snap_ground: bool = true
## Authored frame playback starts on -- skips a windup when the gameplay has
## already happened (e.g. 4 = start right on Nova's burst). Safe to set right
## after spawn() (before the first _process).
var start_frame: float = 1.0:
	set(v):
		start_frame = v
		_t = (v - 1.0) / _fps
		_frame = v

var _meta: Dictionary = {}
var _anim: AnimationPlayer
var _anim_name: StringName = &""
var _t: float = 0.0
var _frames: int = 1
var _fps: float = 30.0
var _materials: Array[ShaderMaterial] = []
# [GeometryInstance3D, param StringName, PackedFloat32Array]
var _tracks: Array = []
var _fired: Dictionary = {}
var _done: bool = false
var _frame: float = 1.0
# [MeshInstance3D, local normal, local long axis, is_ribbon] -- flat pieces
# authored facing the camera (see _face_camera()).
var _billboards: Array = []
## Re-face camera-facing pieces every frame. spawn_aimed() turns this on; a
## plain spawn() is already aligned with the camera it was authored for.
var fix_billboards: bool = false
## Longest step the clock takes per frame. Instant effects (basic attacks: the
## swing is ~4 authored frames) were skipped entirely when a hitch -- e.g. the
## first time an effect loads -- landed on their first frame.
const MAX_STEP := 1.0 / 20.0
# [OmniLight3D, config Dictionary]
var _lights: Array = []

static var _cache: Dictionary = {}
## Exported materials that must draw UNDER other see-through effects (lower render_priority = drawn
## first): Hestia's Hearth's soot covered Nova's own ground cracks ("it shouldnt overlap the nova
## ground zig zag effect").
## Mammon's Gilded Rend: three stacked see-through crescents a few cm apart (oil backing, gold, echo) -- Godot's
## per-object depth sort drew the backing over the gold.
const UNDERLAY := {"MCH_SlashInk": -1, "MCH_SlashEcho": 1}


static func spawn(id: String, parent: Node, at: Vector3, yaw: float = NAN, scale_xyz: Vector3 = Vector3.ONE) -> ToonEffect:
	var fx := ToonEffect.new()
	fx.effect_id = id
	fx.name = "ToonFX_%s" % id
	if is_nan(yaw):
		yaw = 0.0   # Pantheon's camera has a fixed yaw (looks toward -Z)
	fx.rotation.y = yaw
	fx.scale = scale_xyz
	parent.add_child(fx)
	fx.global_position = at
	fx.global_position.y = ground_y(fx.get_world_3d(), at)
	return fx


## Height of the walkable ground under `p` (raycast down, skipping the player
## and enemies -- everything shares physics layer 1). Falls back to p.y.
static func ground_y(world: World3D, p: Vector3) -> float:
	if world == null:
		return p.y
	var space := world.direct_space_state
	var exclude: Array[RID] = []
	for i in 6:
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 2.5, 0), p + Vector3(0, -6.0, 0))
		q.exclude = exclude
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return p.y
		var c = hit["collider"]
		if c is CharacterBody3D or (c is Node and ((c as Node).is_in_group("player") or (c as Node).is_in_group("enemy"))):
			exclude.append(hit["rid"])
			continue
		return (hit["position"] as Vector3).y
	return p.y


## `p` dropped onto the ground under it, raised by `height` (chest/hand
## heights for segment effects, measured from the feet).
static func on_ground(world: World3D, p: Vector3, height: float = 0.0) -> Vector3:
	return Vector3(p.x, ground_y(world, p) + height, p.z)


## For effects authored travelling along a Blender axis: `authored_axis` is
## that axis in Godot terms (Blender +X -> Vector3(1, 0, 0), Blender +Y ->
## Vector3(0, 0, -1)); the root is yawed so it points along `aim` (flattened).
static func spawn_aimed(id: String, parent: Node, at: Vector3, aim: Vector3, authored_axis: Vector3 = Vector3(1, 0, 0), scale_xyz: Vector3 = Vector3.ONE) -> ToonEffect:
	aim.y = 0.0
	if aim.length() < 0.001:
		aim = Vector3(0, 0, -1)
	var yaw := atan2(-aim.x, -aim.z) - atan2(-authored_axis.x, -authored_axis.z)
	var fx := spawn(id, parent, at, yaw, scale_xyz)
	fx.fix_billboards = true
	return fx


## Aimed spawn placed so the AUTHORED point `anchor_authored` (Godot coords
## of the export, e.g. Blender LAND (3, 0.4, 0) -> Vector3(3, 0, -0.4)) lands
## on `anchor_world` -- for effects authored away from their origin (a leap's
## landing spot, a slam centre in front of the caster).
static func spawn_anchored(id: String, parent: Node, anchor_world: Vector3, anchor_authored: Vector3, aim: Vector3, authored_axis: Vector3, scale_xyz: Vector3 = Vector3.ONE) -> ToonEffect:
	var fx := spawn_aimed(id, parent, anchor_world, aim, authored_axis, scale_xyz)
	anchor_world.y = ground_y(fx.get_world_3d(), anchor_world)
	fx.global_position = anchor_world - fx.global_transform.basis * anchor_authored
	return fx


## Maps an authored segment a->b (export coords) onto world points c->d:
## rotated (yaw + pitch) and uniformly scaled by |cd| / |ab|. For pieces built
## between two fixed spots -- a chain-lightning hop, a beam, a tether.
static func spawn_segment(id: String, parent: Node, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> ToonEffect:
	var fx := ToonEffect.new()
	fx.effect_id = id
	fx.name = "ToonFX_%s" % id
	fx.fix_billboards = true
	parent.add_child(fx)
	fx.set_segment(a, b, c, d)
	return fx


## Re-fit a spawn_segment() effect to new world endpoints (beams/tethers that
## track moving casters and targets).
func set_segment(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var ab := b - a
	var cd := d - c
	var k := cd.length() / maxf(ab.length(), 1e-4)
	var q := Quaternion(ab.normalized(), cd.normalized()) if ab.length() > 1e-4 and cd.length() > 1e-4 else Quaternion.IDENTITY
	var basis := Basis(q).scaled(Vector3(k, k, k))
	if (STRETCH_ONLY.has(effect_id) or effect_id.begins_with("cl_hop")) and ab.length() > 1e-4:
		# stretch along the segment only: a long hop stays as thin as a short one (uniform scale
		# made Chain Lightning's long first jump look "inflated")
		var u := ab.normalized()
		var s := Basis.IDENTITY
		for i in 3:
			s[i] += u * (u[i] * (k - 1.0))           # I + (k-1) u u^T, column by column
		basis = Basis(q) * s
	global_transform = Transform3D(basis, c - basis * a)


## Segment effects that stretch along their length instead of scaling up uniformly.
const STRETCH_ONLY: Array = []


## Leave the loop (if any) and play out to the end. quick: skip the rest of the
## loop and play the outro at `quick_speed`x (instant-feeling toggle off).
func finish(quick: bool = false, quick_speed: float = 3.0) -> void:
	looping = false
	if quick:
		var evs: Dictionary = _meta.get("events", {})
		if evs.has("loop_end") and _frame < float(evs["loop_end"]):
			start_frame = float(evs["loop_end"])
		speed = quick_speed


## Shows only the pieces `keep` accepts (called with each mesh's name) and stops the prop tracks of the
## rest from showing them again: plays one beat of an export that holds several (Plutus' 5-second demo
## reels: one shot of five, one hit) without the others. Call after spawn().
func isolate(keep: Callable) -> void:
	var drop := {}
	for n in find_children("*", "GeometryInstance3D", true, false):
		if not keep.call(String(n.name)):
			(n as GeometryInstance3D).visible = false
			drop[n] = true
	_tracks = _tracks.filter(func(tr): return not drop.has(tr[0]))
	_billboards = _billboards.filter(func(b): return not drop.has(b[0]))


## World position of an exported probe object at the current frame.
func probe_position(probe: String) -> Vector3:
	var pts: Array = _meta.get("probes", {}).get(probe, [])
	if pts.is_empty():
		return global_position
	var f := current_frame()
	var i := clampi(int(floor(f)) - 1, 0, pts.size() - 1)
	var j := mini(i + 1, pts.size() - 1)
	var a := Vector3(pts[i][0], pts[i][1], pts[i][2])
	var b := Vector3(pts[j][0], pts[j][1], pts[j][2])
	return global_transform * a.lerp(b, clampf(f - floor(f), 0.0, 1.0))


func current_frame() -> float:
	return _frame


## Status looks on a Blender body (Combatant._toon_body; effects.gd._tint_body): opacity (Invisible to allies,
## partial body fades), Petrify's stone (0..1) and a colour multiply (Gilded). Shaders without fx_stone / fx_tint
## (the older champion exports) only take the opacity.
func set_body_look(opacity: float, stone: float, tint: Color) -> void:
	for sm in _materials:
		sm.set_shader_parameter("fx_opacity", opacity)
		sm.set_shader_parameter("fx_stone", stone)
		sm.set_shader_parameter("fx_tint", tint)


## Drop the cached effect scenes / shaders. Called as the game shuts down: kept
## in a static past the renderer's teardown they spammed tens of thousands of
## "material is null" errors on exit and could hang or crash the quit.
static func clear_cache() -> void:
	_cache.clear()


## Every exported effect id (folders under res://assets/vfx).
static func all_ids() -> PackedStringArray:
	return DirAccess.get_directories_at("res://assets/vfx")


## Loads every effect's .glb + shaders on background threads so the first
## cast doesn't stall on disk (a first Tornado took ~0.4 s). Call early;
## prewarm_render() finishes the job. Ref: your "the first time i use an
## ability, the game freezes for a split second" report.
static func prewarm_load() -> void:
	for id in all_ids():
		if _cache.has(id):
			continue
		var base := "res://assets/vfx/%s/" % id
		ResourceLoader.load_threaded_request(base + id + ".glb")
		var text := FileAccess.get_file_as_string(base + id + ".json")
		var meta: Variant = JSON.parse_string(text) if text != "" else {}
		if meta is Dictionary:
			for mat_name in meta.get("materials", {}):
				ResourceLoader.load_threaded_request(base + String(meta["materials"][mat_name]["shader"]))


## Waits (a frame at a time) until prewarm_load()'s background loads finish,
## then moves them into the effect cache.
static func prewarm_wait(tree: SceneTree) -> void:
	for id in all_ids():
		var path := "res://assets/vfx/%s/%s.glb" % [id, id]
		var frames := 0
		while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS and frames < 600:
			frames += 1
			await tree.process_frame
		_load_effect(id)


## Draws every effect once, tiny, at `at` for two frames so the GPU compiles
## their shaders now (behind a loading screen) instead of mid-fight.
static func prewarm_render(parent: Node, at: Vector3, per_batch: int = 8) -> void:
	var ids := all_ids()
	for k in range(0, ids.size(), per_batch):
		if not is_instance_valid(parent) or not parent.is_inside_tree():
			return                              # the scene was left mid-prewarm (e.g. travelling right away)
		await _prewarm_batch(parent, at, ids.slice(k, k + per_batch))
	prewarm_finished = true


## Set once every effect has been drawn (the boot screen waits on it).
static var prewarm_finished := false


static func _prewarm_batch(parent: Node, at: Vector3, ids: PackedStringArray) -> void:
	if not parent.is_inside_tree():
		return
	var tree := parent.get_tree()
	var spawned: Array = []
	for id in ids:
		var fx := ToonEffect.new()
		fx.effect_id = id
		fx.name = "WarmFX_%s" % id
		fx.scale = Vector3.ONE * 0.02
		var frames := float(_load_effect(id)["meta"].get("frames", 10))
		fx.start_frame = maxf(2.0, frames * 0.4)  # mid-effect, when most pieces are visible
		fx.speed = 0.0
		parent.add_child(fx)
		fx.global_position = at + Vector3(0, 1.0, 0)
		for l in fx.find_children("*", "Light3D", true, false):
			l.visible = false                   # no flash of its lights
		spawned.append(fx)
	for i in 3:
		await tree.process_frame
	for fx in spawned:
		if is_instance_valid(fx):
			fx.queue_free()


static func _load_effect(id: String) -> Dictionary:
	if _cache.has(id):
		return _cache[id]
	var base := "res://assets/vfx/%s/" % id
	var text := FileAccess.get_file_as_string(base + id + ".json")
	var meta: Dictionary = JSON.parse_string(text) if text != "" else {}
	var shaders := {}
	for mat_name in meta.get("materials", {}):
		var entry: Dictionary = meta["materials"][mat_name]
		shaders[mat_name] = load(base + String(entry["shader"]))
	var glb := base + id + ".glb"
	var scene: Resource = ResourceLoader.load_threaded_get(glb) if ResourceLoader.load_threaded_get_status(glb) == ResourceLoader.THREAD_LOAD_LOADED else load(glb)
	var entry := {"scene": scene, "meta": meta, "shaders": shaders}
	_cache[id] = entry
	return entry


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # animated / follows per rendered frame
	var data := _load_effect(effect_id)
	_meta = data["meta"]
	if data["scene"] == null or _meta.is_empty():
		push_error("ToonEffect: missing assets for '%s'" % effect_id)
		queue_free()
		return
	_frames = int(_meta.get("frames", 1))
	_fps = float(_meta.get("fps", 30))
	if _t == 0.0:
		_t = (start_frame - 1.0) / _fps
	_frame = 1.0 + _t * _fps
	var inst: Node3D = (data["scene"] as PackedScene).instantiate()
	add_child(inst)

	var by_name := {}
	_collect(inst, by_name)

	# Translated materials: one ShaderMaterial per Blender material, per spawn.
	var mats := {}
	var shaders: Dictionary = data["shaders"]
	# exports whose world-position noise is divided back by the effect's scale (the Mammon exports'
	# fx_world_scale; shaders without it ignore the parameter)
	var ws := global_transform.basis.get_scale() if is_inside_tree() else scale
	var world_scale := maxf((absf(ws.x) + absf(ws.y) + absf(ws.z)) / 3.0, 0.01)
	for mat_name in shaders:
		var sm := ShaderMaterial.new()
		sm.shader = shaders[mat_name]
		sm.set_shader_parameter("fx_frame", 1.0)
		sm.set_shader_parameter("fx_world_scale", world_scale)
		sm.render_priority = UNDERLAY.get(mat_name, 0)
		mats[mat_name] = sm
		_materials.append(sm)
	var mat_info: Dictionary = _meta.get("materials", {})
	for n in by_name.values():
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var needs_gen := false
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s)
			var key := src.resource_name if src else ""
			if mats.has(key):
				mi.set_surface_override_material(s, mats[key])
				needs_gen = needs_gen or bool(mat_info[key].get("gen", false))
		if needs_gen:
			# Blender "Generated" = object bbox; Godot (x, y, z) is Blender (x, -z, y).
			var ab := mi.mesh.get_aabb()
			mi.set_instance_shader_parameter("gen_min", Vector3(ab.position.x, -(ab.position.z + ab.size.z), ab.position.y))
			mi.set_instance_shader_parameter("gen_size", Vector3(ab.size.x, ab.size.z, ab.size.y))

	# Custom-prop tracks -> instance uniforms (constant ones are set once).
	var tracks: Dictionary = _meta.get("tracks", {})
	for obj_name in tracks:
		var node: Node = by_name.get(obj_name)
		if not (node is GeometryInstance3D):
			continue
		var gi := node as GeometryInstance3D
		for prop in tracks[obj_name]:
			var v = tracks[obj_name][prop]
			if v is Array:
				# [node, prop, values, last value sent, may hide] -- see _apply()
				var may_hide: bool = prop == "erode" and gi.find_children("*", "GeometryInstance3D", true, false).is_empty()
				_tracks.append([gi, StringName(prop), PackedFloat32Array(v), NAN, may_hide])
				gi.set_instance_shader_parameter(prop, float(v[0]))
			else:
				gi.set_instance_shader_parameter(prop, float(v))

	var bb: Dictionary = _meta.get("billboards", {})
	for obj_name in bb:
		var mi2 := by_name.get(obj_name) as MeshInstance3D
		if mi2:
			var e: Dictionary = bb[obj_name]
			_billboards.append([mi2, Vector3(e["n"][0], e["n"][1], e["n"][2]), Vector3(e["l"][0], e["l"][1], e["l"][2]), bool(e["ribbon"])])

	for cfg in LIGHTS.get(effect_id, []):
		var l := OmniLight3D.new()
		l.light_color = cfg["color"]
		l.omni_range = float(cfg["range"]) * scale.x
		l.shadow_enabled = false
		l.light_energy = 0.0
		l.position = Vector3(0, float(cfg.get("y", 1.0)), 0)
		add_child(l)
		_lights.append([l, cfg])

	_anim = inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _anim:
		var names := _anim.get_animation_list()
		if names.size() > 0:
			_anim_name = names[0]
			_anim.play(_anim_name)
			_anim.speed_scale = 0.0     # stepped manually so it stays in sync with the prop tracks
	_apply(_frame)


func _collect(n: Node, out: Dictionary) -> void:
	out[String(n.name)] = n
	for c in n.get_children():
		_collect(c, out)


func _process(delta: float) -> void:
	if _done:
		return
	if follow and is_instance_valid(follow) and follow.is_inside_tree():    # not mid scene change
		var fp := follow.global_position
		if snap_ground:
			fp.y = ground_y(get_world_3d(), fp)
		global_position = fp
	_t += minf(delta, MAX_STEP) * speed
	var f := 1.0 + _t * _fps
	var evs: Dictionary = _meta.get("events", {})
	if looping and evs.has("loop_start") and evs.has("loop_end") and f >= float(evs["loop_end"]):
		var span := float(evs["loop_end"]) - float(evs["loop_start"])
		f -= span
		_t -= span / _fps
		for ev in evs:                       # events inside the loop fire again each pass
			if float(evs[ev]) >= float(evs["loop_start"]) and float(evs[ev]) < float(evs["loop_end"]):
				_fired.erase(ev)
	_frame = f
	_apply(f)
	for ev in evs:
		if not _fired.has(ev) and f >= float(evs[ev]):
			_fired[ev] = true
			event.emit(ev)
	if f >= float(_frames):
		_done = true
		finished.emit()
		if free_on_finish:
			queue_free()


## Authored frame (1-based, fractional) -> pose, props, shader clocks.
func _apply(f: float) -> void:
	if _anim and _anim_name != &"":
		_anim.seek(clampf(f / _fps, 0.0, _anim.get_animation(_anim_name).length), true)
	var i := clampi(int(floor(f)) - 1, 0, _frames - 1)
	var j := mini(i + 1, _frames - 1)
	var k := clampf(f - floor(f), 0.0, 1.0)
	# Only send values that changed, and don't draw a piece that is fully eroded away (it was still
	# drawn, every pixel discarded): an effect with hundreds of pieces -- lightning_strike has 248, and
	# Zeus' Verdict spawns one per mark -- mostly holds still or sits hidden, so this was most of its
	# per-frame cost ("when i use a lot of the zeus verdict explosions, frames drop drastically").
	for tr in _tracks:
		var vals: PackedFloat32Array = tr[2]
		var a := vals[mini(i, vals.size() - 1)]
		var b := vals[mini(j, vals.size() - 1)]
		var v := lerpf(a, b, k)
		if v == tr[3]:
			continue
		tr[3] = v
		var gi := tr[0] as GeometryInstance3D
		if tr[4]:
			var show := v < 1.0
			if gi.visible != show:
				gi.visible = show
			if not show:
				continue
		gi.set_instance_shader_parameter(tr[1], v)
	for sm in _materials:
		sm.set_shader_parameter("fx_frame", f)
	if fix_billboards and not _billboards.is_empty():
		_face_camera()
	for pair in _lights:
		var l: OmniLight3D = pair[0]
		var cfg: Dictionary = pair[1]
		l.light_energy = _key_value(cfg["keys"], f)
		if cfg.has("probe"):
			l.global_position = probe_position(cfg["probe"])


static func _key_value(keys: Array, f: float) -> float:
	if f <= float(keys[0][0]):
		return float(keys[0][1])
	for i in range(1, keys.size()):
		if f <= float(keys[i][0]):
			var a: Array = keys[i - 1]
			var b: Array = keys[i]
			return lerpf(float(a[1]), float(b[1]), (f - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1e-3))
	return float(keys[keys.size() - 1][1])


## Authored-camera-facing pieces, re-faced toward the live camera after the
## effect was yawed: ribbons turn about their own long axis (so a trail still
## runs along its path), compact flashes turn fully.
func _face_camera() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var to_cam := cam.global_transform.basis.z.normalized()
	for b in _billboards:
		var mi: MeshInstance3D = b[0]
		var xf := mi.global_transform
		if xf.basis.determinant() == 0.0:
			continue
		var nw: Vector3 = (xf.basis * (b[1] as Vector3)).normalized()
		var target := to_cam
		var q: Quaternion
		if b[3]:
			var lw: Vector3 = (xf.basis * (b[2] as Vector3)).normalized()
			target = (to_cam - lw * to_cam.dot(lw))
			var n_perp := nw - lw * nw.dot(lw)
			if target.length() < 1e-4 or n_perp.length() < 1e-4:
				continue
			target = target.normalized()
			n_perp = n_perp.normalized()
			if n_perp.dot(target) < 0.0:
				target = -target
			q = Quaternion(n_perp, target)
		else:
			if nw.dot(target) < 0.0:
				target = -target
			q = Quaternion(nw, target)
		xf.basis = Basis(q) * xf.basis
		mi.global_transform = xf
