class_name KorrinFx
extends RefCounted
## Korrin's kit in the toon style approved in Blender (ArenaVFX/Korrin/korrin_kit.blend), rebuilt from the
## same meshes (KorrinFx_ library; the smoke cloud, impact star, ring and rock are borrowed from LioraFx_).
## Port of KorrinFx.module.lua. Fire is Neon in two layers (an orange body with a pale core inside);
## flames, fists, stars, chain and rock carry an ink outline: the "<Name>Ink" hull, inside out and
## single-sided, so only its rim shows. Each mesh is centred on its bounding box; its O offset puts the
## model origin (a flame's base) back where it was modelled.
##
##   Ember Jab (LMB)          swing(step): jabs snap a flaming fist out under a fire streak; the third
##                            step is an uppercut rising under a vertical fire smear. Impacts on hits.
##   Searing Haymaker (RMB)   new_cast("Haymaker"): his fist swells overhead in flame; smash: a giant fist
##                            slams into the impact circle, flames bursting up round it.
##   Blaze Rush (SPACE)       new_cast("Rush"): flames gather at his feet; rush: a smoke and flame push-off,
##                            flames along the path, fire ribbons; charge_hit; primed: his fist burns.
##   Kindling Guard (Q)       new_guard: fire ring and circling flames; block flares it; lunge streaks to
##                            the attacker.
##   Cinder Chain (E)         new_cast("Chain") whirls the hook overhead; spawn("Chain") pays out links
##                            behind the hook; pull drags the target in through smoke and flame.
##   Eruption (R)             new_cast("Eruption"): fists raised, lava cracks, the reach ring; slam:
##                            shockwave, two rings of flame pillars, rock and smoke.
## Scorch: mark(c) burns over the target's head while Status_Scorched lasts; scorch_burst when used up.
## stun_stars circle the head of anyone Korrin stuns.

const PREFIX := "KorrinFx_"
const LIORA_PREFIX := "LioraFx_"
const SPARK := "rbxassetid://110902944443310" # streak
const FLARE := "rbxassetid://130671782879476" # glint
const TRAIL := "rbxassetid://79626073838039"

const WHITE := Color(1, 1, 1)
const INK := Color8(5, 5, 6)
const FIRE := Color8(255, 105, 20)
const FIRE_CORE := Color8(255, 220, 110)
const EMBER := Color8(255, 150, 40)
const HOT := Color8(255, 240, 200)
const SMOKE := Color8(58, 50, 48)
const SOOT := Color8(120, 100, 88)
const BASALT := Color8(62, 50, 46)
const IRON := Color8(95, 84, 80)
const GOLD := Color8(255, 205, 50)

const GRAVITY := 45.0 # studs/s^2 for lobbed debris
const UP := Vector3.UP

const KORRIN_MESHES := ["Flame0", "Flame0Ink", "Flame1", "Flame1Ink", "Fist", "FistInk", "Star", "StarInk", "Link", "LinkInk", "Hook", "HookInk"]
# Meshes borrowed from Liora's kit (LioraFx_*).
const BORROWED := ["Cloud", "CloudInk", "Impact", "Ring", "Rock", "RockInk"]
# KorrinMeshes / LioraMeshes O: where each mesh's bounding-box centre sits in the model.
const OFFSETS := {
	"Flame0": Vector3(0.088, 0.8, -0.007), "Flame0Ink": Vector3(0.075, 0.796, -0.007),
	"Flame1": Vector3(0.206, 0.8, 0.004), "Flame1Ink": Vector3(0.197, 0.794, 0.004),
	"Fist": Vector3(-0.074, 0, -0.06), "FistInk": Vector3(-0.075, 0, -0.056),
	"Star": Vector3(0.04, 0, 0), "StarInk": Vector3(0.044, 0, 0),
	"Link": Vector3(0, 0, 0), "LinkInk": Vector3(0, 0, 0),
	"Hook": Vector3(0, 0, -0.385), "HookInk": Vector3(0, 0, -0.385),
	"Rock": Vector3(0, 0, -0.105), "RockInk": Vector3(0, 0, -0.105),
	"Cloud": Vector3(0.047, 0.008, -0.005), "CloudInk": Vector3(0.047, 0.008, -0.005),
	"Impact": Vector3(0, 0, 0), "Ring": Vector3(0, 0, 0),
}

const FIRE_TRAIL := [[0.0, HOT], [0.3, FIRE_CORE], [1.0, FIRE]]
const SPACING := 0.42

var fx: FxWorld
## False when some meshes could not be loaded; the router then uses the generic glow effects.
var ready := false

var _flyers: Array = [] # {Parts, Position, Velocity, Gravity, Drag, Spin, Born, Life, Scale}
var _puffs: Array = [] # {Parts, At, Drift, Yaw, Born, Life, Size}
var _flame_pops: Array = [] # {Parts, Frame, Born, Life, Size}
var _primed: Dictionary = {} # cid -> {Stop: Callable}
var _marks: Dictionary = {} # cid -> true
var _pieces_conn = null


func init(world: FxWorld) -> void:
	fx = world
	var own_ready := FxLib.load_library(PREFIX, KORRIN_MESHES)
	var borrowed_ready := FxLib.load_library(LIORA_PREFIX, BORROWED)
	ready = own_ready and borrowed_ready
	if _pieces_conn == null:
		_pieces_conn = fx.on_frame(_update_pieces)


# ======================================================================= helpers

func _prefix(mesh_name: String) -> String:
	return LIORA_PREFIX if mesh_name in BORROWED else PREFIX


func _size(mesh_name: String) -> Vector3:
	return FxLib.template(_prefix(mesh_name), mesh_name).get("Size", Vector3.ONE)


func _mesh(mesh_name: String, color: Color, transparency: float, scale := 1.0, material := "") -> FxPart:
	var part := fx.mesh(_prefix(mesh_name), mesh_name)
	part.color = color
	part.transparency = transparency
	part.size = _size(mesh_name) * scale
	if material != "":
		part.material = material
	part.set_meta("Scale", scale)
	return part


## A cartoon piece: the body and its ink outline hull, placed and sized together.
func _toon(mesh_name: String, color: Color, scale := 1.0, material := "") -> Array:
	var body := _mesh(mesh_name, color, 0.0, scale, material if material != "" else "SmoothPlastic")
	var ink := _mesh(mesh_name + "Ink", INK, 0.0, scale, "SmoothPlastic")
	ink.double_sided = false # only the hull's far side draws: an outline around the body
	return [body, ink]


## A flame: an outlined orange Neon tongue, a little see-through, with a pale core inside it, low down.
## The core's Scale meta is the flame's; it is drawn at 0.55 of that.
func _flame(variant: int, scale: float) -> Array:
	var mesh_name := "Flame%d" % variant
	var parts := _toon(mesh_name, FIRE, scale, "Neon")
	parts[0].transparency = 0.3
	var core := _mesh(mesh_name, FIRE_CORE, 0.0, scale, "Neon")
	core.set_meta("Core", true)
	core.size = _size(mesh_name) * scale * 0.55
	parts.append(core)
	return parts


## Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre. A flame's
## core sits a little forward and low inside the body.
func _place(part: FxPart, frame: Transform3D, scale = null) -> void:
	if not is_instance_valid(part):
		return
	var o: Vector3 = OFFSETS.get(part.mesh_name, Vector3.ZERO)
	var s: float = scale if scale != null else float(part.get_meta("Scale", 1.0))
	if part.get_meta("Core", false):
		part.cframe = frame * FxLib.cfxyz(o.x * s * 0.55 * 0.6, o.y * s * 0.55 + 0.02 * s, o.z * s * 0.55)
		return
	part.cframe = frame * FxLib.cfxyz(o.x * s, o.y * s, o.z * s)


func _resize(part: FxPart, scale: float) -> void:
	if not is_instance_valid(part):
		return
	var factor := 0.55 if part.get_meta("Core", false) else 1.0
	part.size = _size(part.mesh_name) * scale * factor
	part.set_meta("Scale", scale)


func _place_all(parts: Array, frame: Transform3D, scale = null) -> void:
	for p in parts:
		if scale != null:
			_resize(p, scale)
		_place(p, frame)


## Non-uniform: stretch is a per-axis multiplier on the scale (a flame shooting up).
func _place_stretched(parts: Array, frame: Transform3D, scale: float, stretch: Vector3) -> void:
	for p in parts:
		if not is_instance_valid(p):
			continue
		var core: bool = p.get_meta("Core", false)
		var factor := 0.55 if core else 1.0
		p.size = _size(p.mesh_name) * scale * factor * stretch
		var o: Vector3 = OFFSETS.get(p.mesh_name, Vector3.ZERO)
		var s := scale * factor
		var lift := 0.02 * scale if core else 0.0
		var ox := 0.6 if core else 1.0
		p.cframe = frame * FxLib.cfxyz(o.x * s * stretch.x * ox, o.y * s * stretch.y + lift, o.z * s * stretch.z)


static func _destroy_all(parts: Array) -> void:
	for p in parts:
		if is_instance_valid(p):
			p.queue_free()


func _light(parent: Node3D, color: Color, light_range: float, brightness: float) -> FxLight:
	return fx.light(parent, {"Color": color, "Range": light_range, "Brightness": brightness})


func _flash(position: Vector3, color: Color, light_range: float, brightness: float, life: float) -> void:
	var part := fx.holder(FxLib.cf(position))
	var l := _light(part, color, light_range, brightness)
	fx.tween(l, life, {"brightness": 0.0}, "Quad", "Out")
	fx.debris(part, life + 0.05)


func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.6, "Rate": 0.0, "Rotation": FxLib.nr(0)}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


static func _flat(direction: Vector3) -> Vector3:
	var d := Vector3(direction.x, 0, direction.z)
	return d.normalized() if d.length() > 0.01 else Vector3(0, 0, -1)


static func _side(direction: Vector3) -> Vector3:
	return _flat(direction).cross(UP)


## A planar direction within `degrees` of `forward`.
static func _cone_direction(forward: Vector3, degrees: float) -> Vector3:
	return FxLib.angles(0, deg_to_rad((randf() * 2 - 1) * degrees), 0).basis * _flat(forward)


func _camera_position(fallback: Vector3) -> Vector3:
	var camera := fx.camera()
	return camera.global_position if camera else fallback + Vector3(0, 40, 25)


## A frame at `position` whose X axis points along `curl` (where a flame's tip leans) and Y is up.
static func _flame_frame(position: Vector3, curl: Vector3) -> Transform3D:
	return FxLib.from_matrix(position, _flat(curl), UP)


static func _alive(c) -> bool:
	return c != null and is_instance_valid(c) and not c.removed


## Runs fn(t) every frame for `duration` seconds (t from 0 to 1, linear), then once with t = 1, then done().
func _animate(duration: float, fn: Callable, done := Callable()) -> void:
	var born := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := minf((Sched.clock() - born) / duration, 1.0)
		fn.call(t)
		if t >= 1.0:
			conn.stop()
			if done.is_valid():
				done.call()


## An Attachment on any node (an FxPart or a body).
static func _attachment(parent: Node3D, local_position: Vector3) -> Node3D:
	var a := Node3D.new()
	a.name = "Attachment"
	a.position = local_position
	parent.add_child(a)
	return a


## Two attachments on `parent` and a trail between them: [trail, a0, a1].
func _trail(parent: Node3D, p0: Vector3, p1: Vector3, color, lifetime: float, face_camera: bool) -> Array:
	var a0 := _attachment(parent, p0)
	var a1 := _attachment(parent, p1)
	var t := fx.trail(parent, {
		"Attachment0": a0, "Attachment1": a1, "Texture": TRAIL, "TextureMode": "Stretch",
		"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.8, "FaceCamera": face_camera,
		"Lifetime": lifetime, "MinLength": 0.05, "Color": color,
		"Transparency": FxLib.seq(0, 0, 0.6, 0.3, 1, 1), "WidthScale": FxLib.seq(0, 1, 1, 0.2),
	})
	return [t, a0, a1]


# ======================================================================= moving debris and puffs

func _fling(parts: Array, from: Vector3, velocity: Vector3, life: float, scale: float, gravity: float, drag := 1.0) -> void:
	_flyers.append({
		"Parts": parts, "Position": from, "Velocity": velocity, "Gravity": gravity, "Drag": drag,
		"Spin": Vector3(randi_range(-10, 10), randi_range(-10, 10), randi_range(-10, 10)),
		"Born": Sched.clock(), "Life": life, "Scale": scale,
	})


## Cartoon puffs: pop in past full size, settle, then shrink away while drifting.
func _poof(color: Color, at: Vector3, life: float, size: float, drift: Vector3) -> void:
	var parts := _toon("Cloud", color, 0.01)
	_puffs.append({"Parts": parts, "At": at, "Drift": drift, "Yaw": randf() * PI * 2, "Born": Sched.clock(), "Life": life, "Size": size})
	_place_all(parts, FxLib.cf(at), 0.01)


## Flame tongues shooting up out of the floor with an overshoot, then guttering away.
func _flame_pop(position: Vector3, curl: Vector3, life: float, size: float, variant := -1) -> void:
	var parts := _flame(variant if variant >= 0 else randi_range(0, 1), 0.01)
	_flame_pops.append({"Parts": parts, "Frame": _flame_frame(position, curl), "Born": Sched.clock(), "Life": life, "Size": size})
	_place_all(parts, _flame_frame(position, curl), 0.01)


func _update_pieces(dt: float) -> void:
	var clock := Sched.clock()
	for i in range(_flyers.size() - 1, -1, -1):
		var f: Dictionary = _flyers[i]
		var t: float = (clock - f.Born) / f.Life
		if t >= 1.0 or not is_instance_valid(f.Parts[0]):
			_destroy_all(f.Parts)
			_flyers.remove_at(i)
		else:
			f.Velocity -= Vector3(0, f.Gravity * dt, 0)
			f.Velocity *= maxf(1.0 - f.Drag * dt, 0.0)
			f.Position += f.Velocity * dt
			if f.Gravity > 0 and f.Position.y < 0.15:
				f.Position = Vector3(f.Position.x, 0.15, f.Position.z)
				f.Velocity = Vector3(f.Velocity.x * 0.5, 0, f.Velocity.z * 0.5)
			var age: float = clock - f.Born
			var grow: float
			if t < 0.12:
				grow = 0.6 + 0.4 * t / 0.12
			elif t < 0.6:
				grow = 1.0
			else:
				grow = 1.0 - (t - 0.6) / 0.4
			var spin: Vector3 = f.Spin * age
			_place_all(f.Parts, FxLib.cf(f.Position) * FxLib.angles(spin.x, spin.y, spin.z), maxf(f.Scale * grow, 0.01))
	for i in range(_puffs.size() - 1, -1, -1):
		var p: Dictionary = _puffs[i]
		var t: float = (clock - p.Born) / p.Life
		if t >= 1.0:
			_destroy_all(p.Parts)
			_puffs.remove_at(i)
		else:
			var s: float
			if t < 0.12:
				s = 0.3 + (1.18 - 0.3) * (1.0 - pow(1.0 - t / 0.12, 2))
			elif t < 0.22:
				s = 1.18 - 0.18 * (t - 0.12) / 0.1
			else:
				s = 1.0 - pow((t - 0.22) / 0.78, 2)
			var drift: Vector3 = p.Drift * (1.0 - pow(1.0 - t, 2))
			_place_all(p.Parts, FxLib.cf(p.At + drift) * FxLib.angles(0, p.Yaw + t * 0.6, 0), maxf(p.Size * s, 0.01))
	for i in range(_flame_pops.size() - 1, -1, -1):
		var f: Dictionary = _flame_pops[i]
		var t: float = (clock - f.Born) / f.Life
		if t >= 1.0:
			_destroy_all(f.Parts)
			_flame_pops.remove_at(i)
		else:
			# shoots up tall and thin, settles, then sinks and narrows away
			var width: float
			var height: float
			if t < 0.15:
				var u := t / 0.15
				width = 0.5 + 0.4 * u
				height = 0.2 + 1.05 * (1.0 - pow(1.0 - u, 2))
			elif t < 0.3:
				var u := (t - 0.15) / 0.15
				width = 0.9 + 0.1 * u
				height = 1.25 - 0.25 * u
			else:
				var u := (t - 0.3) / 0.7
				width = 1.0 - 0.8 * u
				height = 1.0 - u * u
			var flicker := 1.0 + 0.08 * sin(clock * 40 + i + 1)
			_place_stretched(f.Parts, f.Frame, f.Size, Vector3(width * flicker, maxf(height, 0.01), width))


# ======================================================================= shared bursts

## The anime impact frame: a jagged white star facing the camera that snaps open for a few frames.
func _impact(position: Vector3, size: float) -> void:
	var star := _mesh("Impact", WHITE, 0.0, 0.05)
	var frame := FxLib.look_at(position, _camera_position(position)) * FxLib.angles(deg_to_rad(90), 0, 0) * FxLib.angles(0, randf() * PI * 2, 0)
	var step_fn := func(t: float):
		var s := size * (0.4 + 0.6 * t / 0.25) if t < 0.25 else size * (1 + 0.1 * t)
		_resize(star, s)
		_place(star, frame)
	var done_fn := func():
		if is_instance_valid(star):
			star.queue_free()
	_animate(0.12, step_fn, done_fn)


## One-shot spray of streaks from `at` along its LookVector (cone half-angle `spread`).
func _spikes(at: Transform3D, color: Color, count: int, spread: float, speed: Vector2, size: float) -> void:
	var part := fx.holder(at)
	_emitter(part, {
		"Texture": SPARK,
		"Color": FxLib.cseq(color.lerp(WHITE, 0.35), color),
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Front",
		"SpreadAngle": Vector2(spread, spread),
		"Speed": speed,
		"Lifetime": FxLib.nr(0.15, 0.28),
		"Drag": 5.0,
		"Size": FxLib.seq(0, size, 1, 0),
	}).emit(count)
	fx.debris(part, 1.0)


## Embers: glints thrown out of `parent` (or shed while the returned emitter is enabled), rising.
func _embers(parent: Node3D, rate: float, speed: float, size: float) -> FxEmitter:
	return _emitter(parent, {
		"Texture": FLARE,
		"Color": FxLib.cseq(FIRE_CORE, FIRE),
		"Rate": rate,
		"Lifetime": FxLib.nr(0.35, 0.6),
		"Speed": FxLib.nr(speed * 0.4, speed),
		"SpreadAngle": Vector2(180, 180),
		"Acceleration": Vector3(0, 6, 0),
		"Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-200, 200),
		"Drag": 2.0,
		"Size": FxLib.seq(0, size, 1, 0),
	})


func _ember_burst(position: Vector3, count: int, speed: float, size: float) -> void:
	var part := fx.holder(FxLib.cf(position))
	_embers(part, 0, speed, size).emit(count)
	fx.debris(part, 1.0)


## A ring (torus) growing from r0 to r1 studs and fading; frame's Y axis is the ring's axis.
func _ring_pulse(frame: Transform3D, color: Color, r0: float, r1: float, life: float) -> void:
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var ring := _mesh("Ring", color, 0.05)
	ring.size = unit * r0
	ring.cframe = frame
	fx.tween(ring, life, {"size": Vector3(unit.x * r1, unit.y * 0.5, unit.z * r1), "transparency": 1.0}, "Quad", "Out")
	fx.debris(ring, life + 0.05)


func _lob_rock(from: Vector3, around: Vector3, degrees: float, life: float, scale: float) -> void:
	var horizontal := _cone_direction(around, degrees) * (5 + randf() * 5)
	var v := horizontal + Vector3(0, 6 + randf() * 5, 0)
	_fling(_toon("Rock", BASALT, scale), from, v, life, scale, GRAVITY, 0.5)


## The punch impact: the impact frame, streaks thrown on through, embers, a flash of light.
func _hit_spark(position: Vector3, direction: Vector3, size: float, lift := 0.0) -> void:
	_impact(position, 2 * size)
	var aim := (_flat(direction) + UP * lift).normalized()
	_spikes(FxLib.look_at(position, position + aim), FIRE, roundi(8 * size), 35, FxLib.nr(18, 32), 1.2 * size)
	_ember_burst(position, roundi(10 * size), 14, 0.5 * size)
	_flash(position, EMBER, 14 * size, 3, 0.25)


## A smear: a trail between two attachments swept along `path(t)` (a world Transform3D whose X axis
## spans the smear's width) over `duration`. Paths use the caster's live position.
func _smear(duration: float, width: float, lifetime: float, path: Callable, color = null) -> void:
	var carrier := fx.holder(path.call(0.0))
	var made := _trail(carrier, Vector3(-width / 2, 0, 0), Vector3(width / 2, 0, 0), color if color != null else FIRE_TRAIL, lifetime, false)
	var a0: Node3D = made[1]
	var a1: Node3D = made[2]
	var step_fn := func(t: float):
		carrier.cframe = path.call(t)
	var done_fn := func():
		a0.position = Vector3.ZERO
		a1.position = Vector3.ZERO
		fx.debris(carrier, lifetime + 0.1)
	_animate(duration, step_fn, done_fn)


## Root-relative frames ignore the root's own tilt: a level frame at the root facing `direction`.
static func _level_frame(root_position: Vector3, direction: Vector3) -> Transform3D:
	return FxLib.look_at(root_position, root_position + _flat(direction))


## The root's live position, or its last known one once it is gone.
static func _root_pos(root, last: Dictionary) -> Vector3:
	if _alive(root):
		last.P = root.global_position
	return last.P


# ======================================================================= Ember Jab (LMB)

## Stops a Blaze Rush's burning fist (the primed uppercut was used, or ran out).
func _clear_primed(root: Combatant) -> void:
	var entry = _primed.get(root.cid)
	if entry != null:
		_primed.erase(root.cid)
		entry.Stop.call()


func _jab(root: Combatant, direction: Vector3, attack_range: float, hand: float) -> void:
	var last := {"P": root.global_position}
	var frame := _level_frame(root.global_position, direction)
	var fist := _toon("Fist", FIRE, 0.5, "Neon")
	var from := Vector3(hand * 0.7, 0.4, -0.8)
	var to := Vector3(hand * 0.25, 0.4, -(attack_range - 1.2))
	var carrier := fx.holder(frame * FxLib.cf(from))
	var made := _trail(carrier, Vector3(0, -0.45, 0), Vector3(0, 0.45, 0), FIRE_TRAIL, 0.12, true)
	var a0: Node3D = made[1]
	var a1: Node3D = made[2]
	var step_fn := func(t: float):
		var u := minf(t / 0.6, 1.0)
		var reach := 1.0 - pow(1.0 - u, 3)
		var local_ := from.lerp(to, reach)
		var scale := 0.5 + 0.7 * u if t < 0.6 else 1.2 * (1.0 - (t - 0.6) / 0.4)
		var f := _level_frame(_root_pos(root, last), direction) * FxLib.cf(local_)
		_place_all(fist, f, maxf(scale, 0.01))
		carrier.cframe = f
	var done_fn := func():
		_destroy_all(fist)
		a0.position = Vector3.ZERO
		a1.position = Vector3.ZERO
		fx.debris(carrier, 0.2)
	_animate(0.16, step_fn, done_fn)
	_spikes(frame * FxLib.cfxyz(hand * 0.5, 0.4, -1), FIRE_CORE, 4, 6, FxLib.nr(30, 40), 0.9)


func _uppercut(root: Combatant, direction: Vector3, attack_range: float) -> void:
	var last := {"P": root.global_position}
	var fist := _toon("Fist", FIRE, 0.6, "Neon")
	var reach := maxf(attack_range - 2, 2)
	# the fist rises along an arc in front of him, from low at his side to high in front
	var arc := func(t: float) -> Transform3D:
		var a := deg_to_rad(-60 + 145 * t)
		return FxLib.cfxyz(0, 0.6 + sin(a) * 2.6, -0.4 - cos(a) * reach * 0.8) * FxLib.angles(a * 0.8, 0, 0)
	_smear(0.16, 1.6, 0.16, func(t: float) -> Transform3D:
		return _level_frame(_root_pos(root, last), direction) * arc.call(t))
	var step_fn := func(t: float):
		var u := minf(t / 0.7, 1.0)
		var scale := 0.6 + 0.8 * u if t < 0.7 else 1.4 * (1.0 - (t - 0.7) / 0.3)
		_place_all(fist, _level_frame(_root_pos(root, last), direction) * arc.call(1.0 - pow(1.0 - u, 2)), maxf(scale, 0.01))
	var done_fn := func():
		_destroy_all(fist)
	_animate(0.22, step_fn, done_fn)
	var top: Transform3D = _level_frame(root.global_position, direction) * arc.call(1.0)
	_ember_burst(top.origin, 14, 16, 0.6)


## One Ember Jab swing (step 1 and 2 are jabs from alternating fists, 3 the uppercut), with an impact
## on each enemy struck.
func swing(root: Combatant, direction: Vector3, attack_range: float, step: int, hits: Array) -> void:
	if step == 3:
		_clear_primed(root)
		_uppercut(root, direction, attack_range)
	else:
		_jab(root, direction, attack_range, -1.0 if step == 2 else 1.0)
	for target in hits:
		if not _alive(target):
			continue
		var tp: Vector3 = target.global_position
		var position := tp + Vector3(0, 0.8 if step == 3 else 0.4, 0) - _flat(tp - root.global_position) * 0.6
		var toward := tp - root.global_position
		if step == 3:
			fx.later(0.1, func(): _hit_spark(position, toward, 1.25, 1.2))
		else:
			fx.later(0.08, func(): _hit_spark(position, toward, 0.8))


# ======================================================================= Searing Haymaker (RMB)

## He comes down: a giant burning fist slams into the centre of the impact circle, an impact frame, a fire
## shockwave to its edge, a ring of flames bursting up inside it, smoke and rocks thrown out.
func smash(position: Vector3, radius: float, floor_y: float) -> void:
	var floor_ := Vector3(position.x, floor_y, position.z)
	var fist := _toon("Fist", FIRE, 0.01, "Neon")
	var down := FxLib.look_at(floor_, floor_ - UP, Vector3(0, 0, -1))
	var step_fn := func(t: float):
		var u := minf(t / 0.3, 1.0)
		var scale := 1.2 + 1.2 * u if t < 0.3 else 2.4 * (1.0 - (t - 0.3) / 0.7) + 0.01
		# Luau offsets by -(..) along `down`'s look (which points down), burying the fist under the floor;
		# offset back up instead so it drops from 4.6 studs onto the circle, as the comment above intends.
		_place_all(fist, down * FxLib.cfxyz(0, 0, 4 * (1 - u) + 0.6), scale)
	var done_fn := func():
		_destroy_all(fist)
	_animate(0.2, step_fn, done_fn)
	fx.later(0.06, func():
		_impact(floor_ + Vector3(0, 1.2, 0), 3.6)
		_ring_pulse(FxLib.cf(floor_ + Vector3(0, 0.1, 0)), FIRE, 0.5, radius + 0.5, 0.3)
		_ring_pulse(FxLib.cf(floor_ + Vector3(0, 0.08, 0)), SOOT, 0.5, radius * 0.8, 0.4)
		_flash(floor_ + Vector3(0, 2, 0), FIRE, 24, 4, 0.4)
		_spikes(FxLib.look_at(floor_ + Vector3(0, 0.5, 0), floor_ + Vector3(0, 10, 0)), FIRE, 14, 80, FxLib.nr(18, 30), 1.2)
		for i in range(8):
			var a := (i + 1) / 8.0 * PI * 2 + (randf() - 0.5) * 0.3
			var out := Vector3(cos(a), 0, sin(a))
			_flame_pop(floor_ + out * radius * 0.6, out, 0.35 + randf() * 0.1, 1.2 + randf() * 0.4)
			_poof(SMOKE, floor_ + out * radius * 0.85 + Vector3(0, 0.5, 0), 0.5, 0.8 + randf() * 0.3, out * 1.5 + Vector3(0, 1, 0))
		for _i in range(6):
			_lob_rock(floor_ + Vector3(0, 0.4, 0), Vector3(randf() - 0.5, 0, randf() - 0.5), 180, 0.5 + randf() * 0.2, 0.6 + randf() * 0.4))


# ======================================================================= casts (wind-ups)
# Cast = {Parts, Update: Callable(progress, root_position, facing)}

## Haymaker: as he rises, his fist swells overhead in flame with embers drawn into it.
func _haymaker_cast() -> Dictionary:
	var fist := _toon("Fist", FIRE, 0.3, "Neon")
	var licks := [_flame(0, 0.3), _flame(1, 0.3)]
	var carrier := fx.holder(Transform3D())
	var gather := _emitter(carrier, {
		"Texture": FLARE,
		"Color": FxLib.cseq(FIRE_CORE, FIRE),
		"Shape": "Sphere",
		"ShapeInOut": "Inward",
		"ShapeStyle": "Surface",
		"Rate": 60.0,
		"Lifetime": FxLib.nr(0.15, 0.2),
		"Speed": FxLib.nr(8, 12),
		"Size": FxLib.seq(0, 0.2, 1, 0.45),
	})
	carrier.size = Vector3.ONE * 4
	var glow := _light(carrier, EMBER, 12, 0)
	var parts: Array = [carrier]
	parts.append_array(fist)
	for lick in licks:
		parts.append_array(lick)
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
		var frame := _level_frame(root_position, facing)
		var scale := 0.5 + 0.9 * progress
		# fist raised over his head, knuckles down, ready to slam
		var at := frame * FxLib.cfxyz(0.3, 2.4 + 0.6 * progress, -0.3) * FxLib.angles(deg_to_rad(-90), 0, 0)
		_place_all(fist, at, scale)
		for i in range(licks.size()):
			var flicker := 1 + 0.15 * sin(Sched.clock() * 30 + (i + 1) * 2)
			_place_all(licks[i], frame * FxLib.cfxyz(0.3 + (i - 0.5) * 0.5 * scale, 2.6 + 0.6 * progress + 0.3 * scale, -0.3), scale * 0.55 * flicker)
		carrier.cframe = at
		glow.brightness = 3 * progress
		gather.enabled = progress < 0.8
	return {"Parts": parts, "Update": update}


## Cinder Chain: the hook whirls on a short chain over his head.
func _chain_cast() -> Dictionary:
	var hook := _toon("Hook", IRON, 1)
	var links := [_toon("Link", IRON, 1), _toon("Link", IRON, 1), _toon("Link", IRON, 1)]
	var carrier := fx.holder(Transform3D())
	var made := _trail(carrier, Vector3(0, 0, -0.3), Vector3(0, 0, 0.3), FxLib.cseq(FIRE_CORE, EMBER), 0.15, false)
	var a0: Node3D = made[1]
	var a1: Node3D = made[2]
	var parts: Array = [carrier]
	parts.append_array(hook)
	for link in links:
		parts.append_array(link)
	var born := Sched.clock()
	var update := func(progress: float, root_position: Vector3, _facing: Vector3):
		var centre := root_position + Vector3(0, 3.2, 0)
		var a := (Sched.clock() - born) * 16 * (0.6 + progress)
		var radial := Vector3(cos(a), 0, sin(a))
		var tangent := radial.cross(UP)
		var tip := centre + radial * 1.5
		_place_all(hook, FxLib.look_at(tip, tip - tangent), 1.0)
		for i in range(links.size()):
			var p := centre + radial * (0.3 + i * 0.38)
			_place_all(links[i], FxLib.look_at(p, p + radial) * FxLib.angles(0, 0, PI / 2 if i % 2 == 1 else 0.0), 0.9)
		carrier.cframe = FxLib.look_at(tip, tip - tangent)
		if progress >= 1:
			a0.position = Vector3.ZERO
			a1.position = Vector3.ZERO
	return {"Parts": parts, "Update": update}


## Eruption: both fists rise burning over his head, lava cracks spread out round his feet, and a ring
## marks the reach.
func _eruption_cast(radius: float, floor_y: float) -> Dictionary:
	var fists := [_toon("Fist", FIRE, 0.3, "Neon"), _toon("Fist", FIRE, 0.3, "Neon")]
	var licks := [_flame(0, 0.3), _flame(1, 0.3)]
	var cracks: Array = []
	var crack_angles: Array = []
	for i in range(9):
		var crack := fx.holder(Transform3D())
		crack.transparency = 0.0
		crack.material = "Neon"
		crack.color = FIRE
		cracks.append(crack)
		crack_angles.append((i + 1) / 9.0 * PI * 2 + (randf() - 0.5) * 0.4)
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var reach := _mesh("Ring", FIRE, 0.4)
	reach.size = Vector3(unit.x * radius, unit.y * 0.4, unit.z * radius)
	var carrier := fx.holder(Transform3D())
	carrier.size = Vector3(8, 0.2, 8)
	_emitter(carrier, {
		"Texture": FLARE,
		"Color": FxLib.cseq(FIRE_CORE, FIRE),
		"Shape": "Box",
		"EmissionDirection": "Top",
		"Rate": 60.0,
		"Lifetime": FxLib.nr(0.3, 0.5),
		"Speed": FxLib.nr(6, 12),
		"Size": FxLib.seq(0, 0.35, 1, 0),
	})
	var glow := _light(carrier, FIRE, 16, 0)
	var parts: Array = [carrier, reach]
	parts.append_array(cracks)
	for group in [fists[0], fists[1], licks[0], licks[1]]:
		parts.append_array(group)
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
		var frame := _level_frame(root_position, facing)
		var floor_ := Vector3(root_position.x, floor_y, root_position.z)
		var scale := 0.4 + 0.8 * progress
		for i in range(fists.size()):
			var s := -1.0 if i == 0 else 1.0
			var at := frame * FxLib.cfxyz(s * 0.8, 1.5 + 2.3 * progress, -0.2) * FxLib.angles(deg_to_rad(90), 0, 0)
			_place_all(fists[i], at, scale)
			var flicker := 1 + 0.15 * sin(Sched.clock() * 30 + (i + 1) * 2)
			_place_all(licks[i], frame * FxLib.cfxyz(s * 0.8, 1.9 + 2.3 * progress, -0.2), scale * 0.7 * flicker)
		for i in range(cracks.size()):
			var length := 0.5 + 2.6 * progress
			var d := Vector3(cos(crack_angles[i]), 0, sin(crack_angles[i]))
			var mid := floor_ + d * (0.8 + length / 2) + Vector3(0, 0.06, 0)
			cracks[i].size = Vector3(0.22, 0.05, length)
			cracks[i].cframe = FxLib.look_at(mid, mid + d)
		reach.cframe = FxLib.cf(floor_ + Vector3(0, 0.08, 0))
		reach.transparency = 0.25 + 0.25 * sin(Sched.clock() * 12)
		carrier.cframe = FxLib.cf(floor_ + Vector3(0, 0.2, 0))
		glow.brightness = 4 * progress
	# Preview: the reach ring, hidden from enemies (Effects._module_cast)
	return {"Parts": parts, "Update": update, "Preview": [reach]}


## Blaze Rush's brace: embers rise round his feet and flames lick up behind him (opposite where he aims),
## growing as the brace builds.
func _rush_cast(floor_y: float) -> Dictionary:
	var carrier := fx.holder(Transform3D())
	carrier.size = Vector3(3, 0.2, 3)
	var rising := _emitter(carrier, {
		"Texture": FLARE,
		"Color": FxLib.cseq(FIRE_CORE, FIRE),
		"Shape": "Box",
		"EmissionDirection": "Top",
		"Rate": 50.0,
		"Lifetime": FxLib.nr(0.25, 0.4),
		"Speed": FxLib.nr(4, 9),
		"Size": FxLib.seq(0, 0.35, 1, 0),
	})
	var glow := _light(carrier, EMBER, 12, 2)
	var state := {"LastFlame": 0.0}
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
		var dir := _flat(facing)
		var base := Vector3(root_position.x, floor_y, root_position.z)
		carrier.cframe = FxLib.cf(base + Vector3(0, 0.2, 0))
		glow.brightness = 2 + 3 * progress
		rising.enabled = progress < 1
		var now := Sched.clock()
		if now - state.LastFlame >= 0.08 and progress < 1:
			state.LastFlame = now
			var p := base - dir * (0.5 + randf() * 0.5) + _side(dir) * (randf() - 0.5) * 1.6
			_flame_pop(p, -dir, 0.3, 0.5 + 0.7 * progress)
	return {"Parts": [carrier], "Update": update}


## radius and floor_y may be null (Luau `radius or 7`, `floorY or 0`).
func new_cast(kind: String, radius = null, floor_y = null) -> Dictionary:
	var fy: float = floor_y if floor_y != null else 0.0
	if kind == "Rush":
		return _rush_cast(fy)
	elif kind == "Haymaker":
		return _haymaker_cast()
	elif kind == "Chain":
		return _chain_cast()
	elif kind == "Eruption":
		return _eruption_cast(radius if radius != null else 7.0, fy)
	push_error("Unknown KorrinFx cast " + kind)
	return {"Parts": [], "Update": func(_p, _r, _f): pass}


# ======================================================================= Blaze Rush (SPACE)

## The charge itself: a smoke and flame push-off, flames licking up behind him along the path, fire
## ribbons and lines streaming off his body.
func _charge(root: Combatant, base: Vector3, dir: Vector3, duration: float, floor_y: float) -> void:
	for i in range(7):
		var a := (i + 1) / 7.0 * PI * 2
		var out := Vector3(cos(a), 0, sin(a))
		_poof(SMOKE, base + out * 0.9 + Vector3(0, 0.5, 0), 0.5, 0.8 + randf() * 0.35, out * 1.6 - dir * 1.2 + Vector3(0, 0.8, 0))
	for i in range(-1, 2):
		_flame_pop(base - dir * 0.4 + _side(dir) * i * 0.8, -dir, 0.35, 1.3, (i + 1) % 2)
	_spikes(FxLib.look_at(base + Vector3(0, 1, 0), base + Vector3(0, 1, 0) - dir), FIRE, 10, 30, FxLib.nr(18, 30), 1.2)
	_ring_pulse(FxLib.cf(base + Vector3(0, 0.06, 0)), FIRE, 0.5, 3, 0.3)
	var attachments: Array = []
	for h in [-1.6, 0.2]:
		var made := _trail(root, Vector3(0, h - 0.35, 0), Vector3(0, h + 0.35, 0), FIRE_TRAIL, 0.2, true)
		attachments.append(made[1])
		attachments.append(made[2])
		attachments.append(made[0]) # the trail itself lives on the body here, so it goes too
	var lines := _emitter(root, {
		"Texture": SPARK,
		"Color": FxLib.cseq(FIRE_CORE, FIRE),
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Back",
		"SpreadAngle": Vector2(15, 15),
		"Rate": 70.0,
		"Speed": FxLib.nr(8, 14),
		"Lifetime": FxLib.nr(0.1, 0.18),
		"Size": FxLib.seq(0, 1, 1, 0),
	})
	var state := {"LastFlame": 0.0}
	var step_fn := func(_t: float):
		var now := Sched.clock()
		if now - state.LastFlame >= 0.035 and _alive(root):
			state.LastFlame = now
			var at := Vector3(root.global_position.x, floor_y, root.global_position.z) + _side(dir) * (randf() - 0.5) * 1.2
			_flame_pop(at, -dir, 0.4, 0.9 + randf() * 0.3)
	var done_fn := func():
		if is_instance_valid(lines):
			lines.enabled = false
		fx.debris(lines, 0.3)
		fx.later(0.25, func(): _destroy_all(attachments))
	_animate(duration, step_fn, done_fn)


## The charge slams into an enemy: an impact frame, streaks and embers thrown on through, a shock ring.
func charge_hit(target: Combatant, direction: Vector3) -> void:
	var dir := _flat(direction)
	var at := target.global_position + Vector3(0, 0.4, 0) - dir * 0.6
	_hit_spark(at, dir, 1.3)
	_ring_pulse(FxLib.look_at(at, at + dir) * FxLib.angles(deg_to_rad(-90), 0, 0) * FxLib.angles(deg_to_rad(35), 0, 0), FIRE, 0.4, 2.6, 0.22)


## The charge, after the dash's (short) startup.
func rush(root: Combatant, from: Vector3, to: Vector3, startup: float, duration: float, floor_y: float) -> void:
	fx.later(startup, func():
		if _alive(root):
			_charge(root, Vector3(from.x, floor_y, from.z), _flat(to - from), duration, floor_y))


## The next Ember Jab skips to the uppercut: his fist burns until then (or `duration` runs out).
func primed(root: Combatant, _direction: Vector3, duration: float) -> void:
	_clear_primed(root)
	var parts := _flame(1, 0.55)
	var state := {"Stopped": false}
	var stop := func():
		if state.Stopped:
			return
		state.Stopped = true
		_destroy_all(parts)
	var entry := {"Stop": stop}
	var cid := root.cid
	_primed[cid] = entry
	var step_fn := func(_t: float):
		if state.Stopped or not _alive(root):
			return
		var facing := _flat(root.facing())
		var flicker := 0.55 * (1 + 0.15 * sin(Sched.clock() * 28))
		_place_all(parts, _flame_frame(root.global_position + facing * 1.1 + _side(facing) * 0.7 + Vector3(0, 0.1, 0), -facing), flicker)
	var done_fn := func():
		if is_same(_primed.get(cid), entry):
			_primed.erase(cid)
		stop.call()
	_animate(duration, step_fn, done_fn)


# ======================================================================= Kindling Guard (Q)
# Guard = {Stop: Callable(), Flare: Callable()}

func new_guard(root: Combatant, duration: float, floor_y: float) -> Dictionary:
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var ring := _mesh("Ring", FIRE, 0.0)
	var flames: Array = []
	for i in range(6):
		flames.append(_flame((i + 1) % 2, 0.01))
	var carrier := fx.holder(Transform3D())
	carrier.size = Vector3(3.6, 0.2, 3.6)
	var rising := _emitter(carrier, {
		"Texture": FLARE,
		"Color": FxLib.cseq(FIRE_CORE, FIRE),
		"Shape": "Box",
		"EmissionDirection": "Top",
		"Rate": 25.0,
		"Lifetime": FxLib.nr(0.4, 0.7),
		"Speed": FxLib.nr(3, 6),
		"Size": FxLib.seq(0, 0.3, 1, 0),
	})
	var glow := _light(carrier, EMBER, 12, 2)
	var born := Sched.clock()
	var state := {"FlaredAt": -1.0, "Stopped": false}
	var last := {"P": root.global_position}
	var conn := fx.on_frame(func(_dt): pass)
	var stop := func():
		if state.Stopped:
			return
		state.Stopped = true
		conn.stop()
		rising.enabled = false
		glow.visible = false
		fx.debris(carrier, 0.8)
		var frozen := Sched.clock()
		var step_fn := func(t: float):
			var rp := _root_pos(root, last)
			var floor_ := Vector3(rp.x, floor_y, rp.z)
			ring.size = Vector3(unit.x * 2.3 * (1 - t) + 0.01, unit.y * 0.6, unit.z * 2.3 * (1 - t) + 0.01)
			ring.cframe = FxLib.cf(floor_ + Vector3(0, 0.06, 0))
			for i in range(flames.size()):
				var a := (frozen - born) * 7 + (i + 1) / 6.0 * PI * 2
				var p := floor_ + Vector3(cos(a), 0, sin(a)) * 1.9
				_place_all(flames[i], _flame_frame(p, Vector3(-sin(a), 0, cos(a))), maxf(0.9 * (1 - t), 0.01))
		var done_fn := func():
			if is_instance_valid(ring):
				ring.queue_free()
			for f in flames:
				_destroy_all(f)
		_animate(0.15, step_fn, done_fn)
	conn.fn = func(_dt):
		var age := Sched.clock() - born
		if not _alive(root) or age > duration + 0.3:
			stop.call()
			return
		var floor_ := Vector3(root.global_position.x, floor_y, root.global_position.z)
		last.P = root.global_position
		var grow := minf(age / 0.1, 1.0)
		var flare: float = maxf(1.0 - (Sched.clock() - state.FlaredAt) / 0.2, 0.0) if state.FlaredAt >= 0 else 0.0
		var r := 2.3 * grow + 0.7 * flare
		ring.size = Vector3(unit.x * r + 0.01, unit.y * 0.6, unit.z * r + 0.01)
		ring.cframe = FxLib.cf(floor_ + Vector3(0, 0.06, 0))
		for i in range(flames.size()):
			var a := age * 7 + (i + 1) / 6.0 * PI * 2
			var p := floor_ + Vector3(cos(a), 0, sin(a)) * 1.9
			var flicker := 1 + 0.12 * sin(age * 30 + i + 1)
			_place_stretched(flames[i], _flame_frame(p, Vector3(-sin(a), 0, cos(a))), 0.9 * grow * flicker + 0.01, Vector3(1, 1.3 + flare, 1))
		carrier.cframe = FxLib.cf(floor_ + Vector3(0, 0.2, 0))
	var flare_fn := func():
		state.FlaredAt = Sched.clock()
	return {"Stop": stop, "Flare": flare_fn}


## A hit landed on the guard: it flares where it struck.
func block(root: Combatant, toward: Vector3) -> void:
	var dir := _flat(toward)
	var at := root.global_position + dir * 1.7 + Vector3(0, 0.4, 0)
	_impact(at, 2.6)
	_spikes(FxLib.look_at(at, at + dir), FIRE, 10, 35, FxLib.nr(16, 28), 1.1)
	_ring_pulse(FxLib.look_at(at, at + dir) * FxLib.angles(deg_to_rad(-90), 0, 0) * FxLib.angles(deg_to_rad(35), 0, 0), FIRE, 0.3, 2.4, 0.22)
	_flash(at, EMBER, 16, 3, 0.25)


## The counter: he streaks to the attacker in fire and punches.
func lunge(from: Vector3, to: Vector3, floor_y: float) -> void:
	var dir := _flat(to - from)
	var length := Vector3(to.x - from.x, 0, to.z - from.z).length()
	var steps := maxi(floori(length / 1.2), 2)
	for i in range(steps + 1):
		var p := Vector3(from.x, floor_y, from.z) + dir * (length * i / steps) + _side(dir) * (randf() - 0.5)
		fx.later(i * 0.012, func(): _flame_pop(p, -dir, 0.35, 0.8))
	var mid := (from + to) / 2
	var streak := fx.holder(FxLib.look_at(mid, mid + dir))
	var e := _emitter(streak, {
		"Texture": SPARK,
		"Color": FxLib.cseq(FIRE_CORE, FIRE),
		"Orientation": "VelocityParallel",
		"Shape": "Box",
		"EmissionDirection": "Front",
		"Speed": FxLib.nr(6, 10),
		"Lifetime": FxLib.nr(0.12, 0.2),
		"Size": FxLib.seq(0, 1.1, 1, 0),
	})
	# The Luau calls Emit(16) before resizing the part, but Roblox spawns emitted particles on the next
	# simulation step, so they came from the resized box: fire lines along the whole lunge path.
	streak.size = Vector3(1.5, 2.5, length)
	e.emit(16)
	fx.debris(streak, 0.5)
	var look := FxLib.look_at(to, to + dir)
	_smear(0.12, 1.5, 0.18, func(t: float) -> Transform3D:
		var a := deg_to_rad(-70 + 110 * t)
		var p := Vector3(sin(a) * 2.5, 0.4, -cos(a) * 2.5)
		return look * FxLib.from_matrix(p, Vector3(sin(a), 0, -cos(a)), UP))
	_hit_spark(to + dir * 2.4 + Vector3(0, 0.4, 0), dir, 1.3)


# ======================================================================= Cinder Chain (E)
# Handle = {Part (the hook's carrier: trail, embers and light), Hook, Links, Owner, Born, Finished}

## Lays links from `from` to `to`, adding or removing links to fit.
func _lay_chain(links: Array, from: Vector3, to: Vector3) -> void:
	var offset := to - from
	var count := maxi(floori(offset.length() / SPACING), 0)
	while links.size() < count:
		links.append(_toon("Link", IRON, 1))
	while links.size() > count:
		_destroy_all(links.pop_back())
	if count == 0:
		return
	var dir := offset.normalized()
	for i in range(links.size()):
		var p := from + dir * ((i + 0.5) * SPACING)
		_place_all(links[i], FxLib.look_at(p, p + dir) * FxLib.angles(0, 0, PI / 2 if i % 2 == 1 else 0.0))


func spawn(origin: Vector3, direction: Vector3, owner: Combatant = null) -> Dictionary:
	var dir := _flat(direction)
	var carrier := fx.holder(FxLib.look_at(origin, origin + dir))
	var handle := {
		"Part": carrier,
		"Hook": _toon("Hook", IRON, 1.2),
		"Links": [],
		"Owner": owner,
		"Born": Sched.clock(),
		"Finished": false,
	}
	_light(carrier, EMBER, 10, 2)
	_embers(carrier, 60, 4, 0.35)
	_trail(carrier, Vector3(0, -0.3, 0.3), Vector3(0, 0.3, 0.3), FxLib.cseq(FIRE_CORE, FIRE), 0.12, true)
	move(handle, origin, dir)
	return handle


func move(handle: Dictionary, position: Vector3, direction: Vector3) -> void:
	if handle.Finished:
		return
	var dir := _flat(direction)
	var frame := FxLib.look_at(position, position + dir)
	handle.Part.cframe = frame
	_place_all(handle.Hook, frame, 1.2)
	var owner = handle.Owner
	if _alive(owner):
		var from := Vector3(owner.global_position.x, position.y, owner.global_position.z) + dir * 0.8
		_lay_chain(handle.Links, from, position - dir * 0.5)


func _drop_chain(handle: Dictionary) -> void:
	handle.Finished = true
	for link in handle.Links:
		_destroy_all(link)
	handle.Links = []
	_destroy_all(handle.Hook)
	if is_instance_valid(handle.Part):
		for e in handle.Part.get_children():
			if e is FxEmitter:
				e.enabled = false
	fx.debris(handle.Part, 0.6)


## Ends a throw. A hit is followed by the pull (pull); a miss or a wall just drops the chain.
func finish(handle: Dictionary, position: Vector3, direction: Vector3, reason: String) -> void:
	if handle.Finished:
		return
	var dir := _flat(direction)
	if reason == "Hit":
		_hit_spark(position, dir, 1)
	elif reason == "Wall":
		_spikes(FxLib.look_at(position, position - dir), FIRE_CORE, 6, 40, FxLib.nr(10, 18), 0.8)
	_drop_chain(handle)


## The chain holds from Korrin to the hooked enemy while they are dragged in, through a scrape of
## smoke and small flames.
func pull(caster_root: Combatant, target_root: Combatant, duration: float, floor_y: float) -> void:
	var links: Array = []
	var hook := _toon("Hook", IRON, 1.2)
	var state := {"LastPuff": 0.0}
	var step_fn := func(_t: float):
		if not _alive(caster_root) or not _alive(target_root):
			return
		var cp := caster_root.global_position
		var tp := target_root.global_position
		var dir := _flat(tp - cp)
		var height := cp.y
		var from := Vector3(cp.x, height, cp.z) + dir * 0.8
		var to := Vector3(tp.x, height, tp.z) - dir * 0.9
		_lay_chain(links, from, to)
		_place_all(hook, FxLib.look_at(to, to + dir), 1.2)
		var now := Sched.clock()
		if now - state.LastPuff >= 0.05:
			state.LastPuff = now
			var feet := Vector3(tp.x, floor_y, tp.z)
			_poof(SMOKE, feet + dir * 0.6 + Vector3(randf() - 0.5, 0.4, randf() - 0.5), 0.4, 0.55 + randf() * 0.2, dir * 1 + Vector3(0, 0.6, 0))
			_flame_pop(feet + dir * 0.5 + _side(dir) * (randf() - 0.5) * 1.2, dir, 0.3, 0.6)
	var done_fn := func():
		for link in links:
			_destroy_all(link)
		_destroy_all(hook)
		if _alive(target_root):
			_ring_pulse(FxLib.cf(Vector3(target_root.global_position.x, floor_y + 0.06, target_root.global_position.z)), SOOT, 0.5, 2.8, 0.3)
	_animate(duration + 0.05, step_fn, done_fn)


# ======================================================================= Eruption (R)

func slam(position: Vector3, radius: float, floor_y: float) -> void:
	var floor_ := Vector3(position.x, floor_y, position.z)
	_impact(floor_ + Vector3(0, 1.5, 0), 4.5)
	_ring_pulse(FxLib.cf(floor_ + Vector3(0, 0.1, 0)), FIRE, 0.6, radius + 1.5, 0.35)
	_ring_pulse(FxLib.cf(floor_ + Vector3(0, 0.08, 0)), SOOT, 0.6, radius, 0.45)
	_flash(floor_ + Vector3(0, 2, 0), FIRE, 30, 5, 0.5)
	for ring in [[radius * 0.37, 7, 0.0, 2.2], [radius * 0.75, 11, 0.06, 1.7]]:
		var r: float = ring[0]
		var count: int = ring[1]
		var delay: float = ring[2]
		var height: float = ring[3]
		for i in range(count):
			var a := (i + 1) / float(count) * PI * 2 + (randf() - 0.5) * 0.3 + r
			var at := floor_ + Vector3(cos(a), 0, sin(a)) * r
			var life := 0.4 + randf() * 0.12
			var size := height * (0.85 + randf() * 0.3)
			fx.later(delay + randf() * 0.04, func(): _flame_pop(at, Vector3(-sin(a), 0, cos(a)), life, size))
	_spikes(FxLib.look_at(floor_ + Vector3(0, 0.5, 0), floor_ + Vector3(0, 10, 0)), FIRE, 16, 70, FxLib.nr(20, 34), 1.3)
	for _i in range(12):
		_lob_rock(floor_ + Vector3(0, 0.4, 0), Vector3(randf() - 0.5, 0, randf() - 0.5), 180, 0.55 + randf() * 0.2, 0.8 + randf() * 0.5)
	for i in range(10):
		var a := (i + 1) / 10.0 * PI * 2
		var out := Vector3(cos(a), 0, sin(a))
		var size := 1 + randf() * 0.4
		fx.later(0.06, func(): _poof(SMOKE, floor_ + out * radius * 0.6 + Vector3(0, 0.6, 0), 0.65, size, out * 1.6 + Vector3(0, 1.4, 0)))
	# the cracks keep glowing a moment, then cool
	for i in range(9):
		var a := (i + 1) / 9.0 * PI * 2 + (randf() - 0.5) * 0.4
		var d := Vector3(cos(a), 0, sin(a))
		var length := 2.6 + randf() * 1.4
		var mid := floor_ + d * (0.8 + length / 2) + Vector3(0, 0.06, 0)
		var crack := fx.holder(FxLib.look_at(mid, mid + d))
		crack.transparency = 0.0
		crack.material = "Neon"
		crack.color = FIRE
		crack.size = Vector3(0.3, 0.05, length)
		fx.tween(crack, 0.9, {"transparency": 1.0, "size": Vector3(0.05, 0.05, length)}, "Quad", "In")
		fx.debris(crack, 1.0)


# ======================================================================= Scorch and stuns

## Scorch on `c`: a flame flickering over its head, an ember ring at its feet and embers rising off it,
## for as long as its Status_Scorched attribute lasts.
func mark(c: Combatant, floor_y: float) -> void:
	if not _alive(c) or _marks.has(c.cid):
		return
	var cid := c.cid
	_marks[cid] = true
	var parts := _flame(0, 0.01)
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var ring := _mesh("Ring", EMBER, 0.1)
	var attachment := _attachment(c, Vector3.ZERO)
	attachment.name = "ScorchEmbers"
	var rising := _embers(attachment, 12, 2, 0.35)
	rising.set_prop("SpreadAngle", Vector2(40, 40))
	rising.set_prop("EmissionDirection", "Top")
	var born := Sched.clock()
	var state := {"Ending": -1.0}
	var last := {"P": c.global_position}
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var now := Sched.clock()
		if state.Ending < 0 and (not _alive(c) or c.get_attr("Status_Scorched") == null):
			state.Ending = now
			if is_instance_valid(rising):
				rising.enabled = false
			fx.debris(attachment, 1.0)
		var age := now - born
		var grow: float
		if age < 0.1:
			grow = age / 0.1 * 1.15
		elif age < 0.16:
			grow = 1.15 - (age - 0.1) / 0.06 * 0.15
		else:
			grow = 1.0
		if state.Ending >= 0:
			grow = 1.0 - (now - state.Ending) / 0.15
		if grow <= 0:
			conn.stop()
			_destroy_all(parts)
			if is_instance_valid(ring):
				ring.queue_free()
			_marks.erase(cid)
			return
		var rp := _root_pos(c, last)
		var flicker := 1 + 0.1 * sin(age * 25) + 0.05 * sin(age * 41)
		_place_stretched(parts, _flame_frame(rp + Vector3(0, 3.1, 0), Vector3(1, 0, 0)), 0.75 * grow, Vector3(1, flicker, 1))
		var r := 1.4 * grow
		ring.size = Vector3(unit.x * r + 0.01, unit.y * 0.6, unit.z * r + 0.01)
		ring.cframe = FxLib.cf(Vector3(rp.x, floor_y + 0.07, rp.z)) * FxLib.angles(0, age * 2, 0)


## Scorch used up: it bursts.
func scorch_burst(root: Combatant) -> void:
	var head := root.global_position + Vector3(0, 2.6, 0)
	_impact(head, 2.2)
	_spikes(FxLib.look_at(head, head + UP), FIRE, 12, 90, FxLib.nr(14, 24), 1)
	_ember_burst(head, 14, 14, 0.5)
	_ring_pulse(FxLib.cf(root.global_position), EMBER, 0.8, 2.8, 0.25)


## Cartoon stun: outlined gold stars circling the head for `duration`.
func stun_stars(root: Combatant, duration: float) -> void:
	var stars := [_toon("Star", GOLD, 0.01, "Neon"), _toon("Star", GOLD, 0.01, "Neon"), _toon("Star", GOLD, 0.01, "Neon")]
	var born := Sched.clock()
	var step_fn := func(t: float):
		if not _alive(root):
			return
		var age := Sched.clock() - born
		var grow: float
		if age < 0.08:
			grow = age / 0.08 * 1.2
		elif age < 0.13:
			grow = 1.2 - (age - 0.08) / 0.05 * 0.2
		else:
			grow = 1.0
		if t > 0.85:
			grow *= (1 - t) / 0.15
		var centre := root.global_position + Vector3(0, 3.2, 0)
		for i in range(stars.size()):
			var a := age * 10 + (i + 1) / 3.0 * PI * 2
			var p := centre + Vector3(cos(a), 0.18 * sin(a * 2), sin(a))
			_place_all(stars[i], FxLib.cf(p) * FxLib.angles(0, -a, deg_to_rad(25)), maxf(1.1 * grow, 0.01))
	var done_fn := func():
		for star in stars:
			_destroy_all(star)
	_animate(duration, step_fn, done_fn)
