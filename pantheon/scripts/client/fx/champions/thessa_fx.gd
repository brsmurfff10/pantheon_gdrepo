class_name ThessaFx
extends RefCounted
## Thessa's kit in the toon style approved in Blender (ArenaVFX/Thessa/thessa_kit.blend). Port of
## ThessaFx.module.lua. Lightning is built from Neon segments (a pale-blue sheath round a white-hot core)
## whose zigzag re-forms every few frames; the rods are her ThessaFx_ meshes (dark iron with an ink
## outline, a glowing crystal tip); the impact star, rings, clouds and orbs are borrowed from LioraFx_.
##
##   Spark Bolt (LMB)          spawn("Spark"): an orb with a crackling tail, a glowing streak, shed sparks
##                             and arcs snapping off it; a spark burst on hit
##   Forked Lightning (RMB)    new_cast("Fork") swells a storm orb in her hand under violet arcs;
##                             spawn("Heavy") the heavy bolt, spawn("Fork") the three forks behind
##   Static Step (SPACE)       blink: a lightning streak along the blink, bursts at both ends
##   Storm Wall (Q)            new_wall: crackling posts and rails over a glowing seam, bursting at the end
##   Pylon Toss (E)            throw_rod: the rod tumbling along its arc trailing sparks
##   Thunderhead (R)           storm: a bolt from her hand into the sky
## Rods: plant_rod (snaps up with a flash, its tip crackles while it stands), move_rod (Static Step's swap),
## remove_rod, and detonate (the explosion; struck from the sky for Thunderhead).

const PREFIX := "ThessaFx_"
const LIORA_PREFIX := "LioraFx_"
const SPARK := "rbxassetid://110902944443310" # streak
const FLARE := "rbxassetid://130671782879476" # glint
const TRAIL := "rbxassetid://79626073838039"

const WHITE := Color(1, 1, 1)
const INK := Color8(4, 5, 9)
const BOLT := Color8(110, 190, 255)
const BOLT_PALE := Color8(200, 235, 255)
const VIOLET := Color8(160, 130, 255)
const STEEL := Color8(60, 68, 88)
const STORM := Color8(46, 50, 76)

const UP := Vector3.UP

# Meshes borrowed from Liora's kit (LioraFx_*).
const BORROWED := ["Cloud", "CloudInk", "Impact", "Ring", "Orb", "OrbShell"]
const OWN := ["RodShaft", "RodShaftInk", "RodCoil", "RodCoilInk", "RodTip"]
# Each mesh's bounding-box centre relative to its model origin (ThessaMeshes / LioraMeshes .O).
const OFFSETS := {
	"RodShaft": Vector3(0, 1.45, 0), "RodShaftInk": Vector3(0, 1.45, 0),
	"RodCoil": Vector3.ZERO, "RodCoilInk": Vector3.ZERO,
	"RodTip": Vector3(0, -0.225, 0),
	"Orb": Vector3.ZERO, "OrbShell": Vector3(-0.006, -0.013, 0.014),
	"Cloud": Vector3(0.047, 0.008, -0.005), "CloudInk": Vector3(0.047, 0.008, -0.005),
	"Impact": Vector3.ZERO, "Ring": Vector3.ZERO,
}

# Head: orb scale; Tail: the crackling bolt behind it (length, width, zigzag); Trail: the glowing
# streak it leaves (width, seconds); Sparks: streaks shed backward per second.
const PROJECTILES := {
	"Spark": {"Head": 0.6, "Tail": 2.4, "Width": 0.24, "Amp": 0.3, "Color": BOLT, "Shell": false, "Trail": 0.9, "TrailLife": 0.22, "Sparks": 70},
	"Heavy": {"Head": 1.0, "Tail": 4.5, "Width": 0.45, "Amp": 0.55, "Color": BOLT, "Shell": true, "Trail": 1.4, "TrailLife": 0.25, "Sparks": 90},
	"Fork": {"Head": 0.35, "Tail": 2.2, "Width": 0.18, "Amp": 0.3, "Color": VIOLET, "Shell": false, "Trail": 0.5, "TrailLife": 0.15, "Sparks": 40},
}

var fx: FxWorld
## False when some meshes could not be loaded; the router then uses the generic glow effects.
var ready := false
var _bolts: Array = [] # [Bolt]
var _rods: Dictionary = {} # id -> {Parts, Base, Glow, Tip, Connection}
var _loop: FxWorld.FxConn


func init(world: FxWorld) -> void:
	fx = world
	var own_ready := FxLib.load_library(PREFIX, OWN)
	var borrowed_ready := FxLib.load_library(LIORA_PREFIX, BORROWED)
	ready = own_ready and borrowed_ready
	# the frame loop: bolts redraw their zigzag every `Every` seconds (every frame while fading)
	if _loop != null:
		_loop.stop()
	_loop = fx.on_frame(func(_dt): _redraw_bolts())


static func _prefix(mesh_name: String) -> String:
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


## Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre.
func _place(part: FxPart, frame: Transform3D, scale = null) -> void:
	var o: Vector3 = OFFSETS.get(part.mesh_name, Vector3.ZERO)
	var s: float = scale if scale != null else float(part.get_meta("Scale", 1.0))
	part.cframe = frame * FxLib.cf(o * s)


func _resize(part: FxPart, scale: float) -> void:
	part.size = _size(part.mesh_name) * scale
	part.set_meta("Scale", scale)


func _place_all(parts: Array, frame: Transform3D, scale = null) -> void:
	for p in parts:
		if scale != null:
			_resize(p, scale)
		_place(p, frame)


static func _destroy_all(parts: Array) -> void:
	for p in parts:
		if is_instance_valid(p):
			p.queue_free()


func _holder(frame: Transform3D) -> FxPart:
	var part := fx.holder(frame)
	part.name = "ThessaFx"
	return part


func _neon(color: Color, transparency: float) -> FxPart:
	var part := _holder(Transform3D())
	part.material = "Neon"
	part.color = color
	part.transparency = transparency
	return part


func _light(parent: Node3D, color: Color, light_range: float, brightness: float) -> FxLight:
	return fx.light(parent, {"Color": color, "Range": light_range, "Brightness": brightness})


func _flash(position: Vector3, color: Color, light_range: float, brightness: float, life: float) -> void:
	var part := _holder(FxLib.cf(position))
	var l := _light(part, color, light_range, brightness)
	fx.tween(l, life, {"brightness": 0.0}, "Quad", "Out")
	fx.debris(part, life + 0.05)


func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.8, "Rate": 0.0, "Rotation": FxLib.nr(0)}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


static func _flat(direction: Vector3) -> Vector3:
	var d := Vector3(direction.x, 0, direction.z)
	return d.normalized() if d.length() > 0.01 else Vector3(0, 0, -1)


func _camera_position(fallback: Vector3) -> Vector3:
	var camera := fx.camera()
	return camera.global_position if camera != null else fallback + Vector3(0, 40, 25)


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


# ======================================================================= lightning
# A bolt: a zigzag from A to B made of Neon segments, a pale-blue sheath round a white core. Every
# `Every` seconds the zigzag is drawn afresh, so it crackles. Width shrinks to 0 as Fade goes 0 -> 1.
# Bolt = {A, B, Width, Amp, Sheath: [FxPart], Core: [FxPart], Every, LastDrawn, Fade, Removed}

func _new_bolt(a: Vector3, b: Vector3, width: float, segments: int, amp: float, color = null) -> Dictionary:
	var bolt := {"A": a, "B": b, "Width": width, "Amp": amp, "Sheath": [], "Core": [], "Every": 0.05, "LastDrawn": -1.0, "Fade": 0.0, "Removed": false}
	var sheath_color: Color = color if color != null else BOLT
	for _i in range(segments):
		bolt.Sheath.append(_neon(sheath_color, 0.35))
		bolt.Core.append(_neon(WHITE, 0.0))
	_bolts.append(bolt)
	return bolt


func _draw_bolt(bolt: Dictionary) -> void:
	var a: Vector3 = bolt.A
	var b: Vector3 = bolt.B
	var d := b - a
	var length := d.length()
	if length < 0.05:
		return
	var dir := d / length
	var s1 := dir.cross(Vector3.RIGHT if absf(dir.y) > 0.9 else UP).normalized()
	var s2 := dir.cross(s1).normalized()
	var n: int = bolt.Sheath.size()
	var amp: float = bolt.Amp
	var points: Array = [a]
	for i in range(1, n):
		var kick := amp * (1.0 - absf(2.0 * i / n - 1.0) * 0.3)
		points.append(a + d * (float(i) / n) + s1 * (randf() * 2 - 1) * kick + s2 * (randf() * 2 - 1) * kick * 0.5)
	points.append(b)
	var w: float = bolt.Width * (1.0 - bolt.Fade)
	for i in range(n):
		var p: Vector3 = points[i]
		var q: Vector3 = points[i + 1]
		var seg := q - p
		var mid := (p + q) / 2.0
		var frame := FxLib.look_at(mid, q)
		var seg_length := seg.length() + w * 0.5
		var sheath: FxPart = bolt.Sheath[i]
		var core: FxPart = bolt.Core[i]
		if not is_instance_valid(sheath) or not is_instance_valid(core):
			continue
		sheath.size = Vector3(maxf(w, 0.02), maxf(w, 0.02), seg_length)
		sheath.cframe = frame
		core.size = Vector3(maxf(w * 0.4, 0.01), maxf(w * 0.4, 0.01), seg_length)
		core.cframe = frame


func _remove_bolt(bolt: Dictionary) -> void:
	bolt.Removed = true
	for i in range(_bolts.size()):
		if is_same(_bolts[i], bolt):
			_bolts.remove_at(i)
			break
	_destroy_all(bolt.Sheath)
	_destroy_all(bolt.Core)


## A bolt that crackles for `life` seconds, thinning away over its last third.
func _strike(a: Vector3, b: Vector3, life: float, width: float, segments: int, amp: float, color = null) -> void:
	var bolt := _new_bolt(a, b, width, segments, amp, color)
	_draw_bolt(bolt)
	var fade := func(t: float):
		bolt.Fade = 0.0 if t < 0.66 else (t - 0.66) / 0.34
	_animate(life, fade, func(): _remove_bolt(bolt))


## Little broken arcs around `at`.
func _crackle(at: Vector3, count: int, reach: float, color = null) -> void:
	for _i in range(count):
		var d := Vector3(randf() * 2 - 1, randf() * 2 - 1, randf() * 2 - 1)
		d = d.normalized() if d.length() > 0.01 else UP
		_strike(at, at + d * reach * (0.6 + randf() * 0.4), 0.1 + randf() * 0.06, 0.12, 4, reach * 0.2, color)


func _redraw_bolts() -> void:
	var now := Sched.clock()
	for bolt in _bolts.duplicate():
		if bolt.Removed:
			continue
		if now - bolt.LastDrawn >= bolt.Every or bolt.Fade > 0.0:
			bolt.LastDrawn = now
			_draw_bolt(bolt)


# ======================================================================= shared bursts

## The anime impact frame: a jagged white star facing the camera that snaps open for a few frames.
func _impact(position: Vector3, size: float) -> void:
	var star := _mesh("Impact", WHITE, 0.0, 0.05)
	var frame := FxLib.look_at(position, _camera_position(position)) * FxLib.angles(deg_to_rad(90), 0, 0) * FxLib.angles(0, randf() * PI * 2, 0)
	var snap := func(t: float):
		var s := size * (0.4 + 0.6 * t / 0.25) if t < 0.25 else size * (1 + 0.1 * t)
		if is_instance_valid(star):
			_resize(star, s)
			_place(star, frame)
	_animate(0.12, snap, func(): star.queue_free())


## One-shot spray of streaks from `at` along its LookVector (cone half-angle `spread`).
func _spikes(at: Transform3D, color: Color, count: int, spread: float, speed: Vector2, size: float) -> void:
	var part := _holder(at)
	_emitter(part, {
		"Texture": SPARK,
		"Color": FxLib.cseq(WHITE, color),
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Front",
		"SpreadAngle": Vector2(spread, spread),
		"Speed": speed,
		"Lifetime": FxLib.nr(0.15, 0.28),
		"Drag": 5.0,
		"Size": FxLib.seq(0, size, 1, 0),
	}).emit(count)
	fx.debris(part, 1.0)


## Glints thrown out of `at` (or shed while the returned emitter is enabled).
func _motes(parent: Node3D, rate: float, speed: float, size: float, color = null) -> FxEmitter:
	return _emitter(parent, {
		"Texture": FLARE,
		"Color": FxLib.cseq(WHITE, color if color != null else BOLT),
		"Rate": rate,
		"Lifetime": FxLib.nr(0.3, 0.55),
		"Speed": FxLib.nr(speed * 0.4, speed),
		"SpreadAngle": Vector2(180, 180),
		"Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-250, 250),
		"Drag": 2.0,
		"Size": FxLib.seq(0, size, 1, 0),
	})


func _mote_burst(position: Vector3, count: int, speed: float, size: float, color = null) -> void:
	var part := _holder(FxLib.cf(position))
	_motes(part, 0, speed, size, color).emit(count)
	fx.debris(part, 1.0)


## A ring (torus) growing from r0 to r1 studs and fading; frame's Y axis is the ring's axis.
func _ring_pulse(frame: Transform3D, color: Color, r0: float, r1: float, life: float) -> void:
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var ring := _mesh("Ring", color, 0.05)
	ring.size = unit * r0
	ring.cframe = frame
	fx.tween(ring, life, {"size": Vector3(unit.x * r1, unit.y * 0.5, unit.z * r1), "transparency": 1.0}, "Quad", "Out")
	fx.debris(ring, life + 0.05)


## Cartoon storm clouds: pop in past full size, hang, then shrink away while drifting.
func _cloud(at: Vector3, life: float, size: float, drift: Vector3) -> void:
	var parts := _toon("Cloud", STORM, 0.01)
	var yaw := randf() * PI * 2
	var puff := func(t: float):
		var s: float
		if t < 0.12:
			s = 0.3 + (1.18 - 0.3) * (1 - pow(1 - t / 0.12, 2))
		elif t < 0.22:
			s = 1.18 - 0.18 * (t - 0.12) / 0.1
		else:
			s = 1 - pow((t - 0.22) / 0.78, 2)
		_place_all(parts, FxLib.cf(at + drift * t) * FxLib.angles(0, yaw + t * 0.6, 0), maxf(size * s, 0.01))
	_animate(life, puff, func(): _destroy_all(parts))


## A bolt striking something: the impact frame, sparks thrown on through, broken arcs, a flash.
func _zap_hit(position: Vector3, direction: Vector3, size: float, color = null) -> void:
	var tint: Color = color if color != null else BOLT
	_impact(position, 1.8 * size)
	_spikes(FxLib.look_at(position, position + _flat(direction)), tint, roundi(8 * size), 40, FxLib.nr(16, 28), 1.1 * size)
	_crackle(position, roundi(3 * size), 1.4 * size, color)
	_flash(position, tint, 14 * size, 3, 0.2)


# ======================================================================= projectiles
# Handle = {Kind, Part (carrier: head, light, motes, sparks and the streak trail), Head: [FxPart],
#           Tail: Bolt, TailLength, LastArc, Finished}

## A glowing streak behind a moving carrier: a camera-facing trail between two attachments.
func _streak(carrier: FxPart, width: float, lifetime: float, color: Color) -> FxTrail:
	var a0 := carrier.attachment(Vector3(0, -width / 2.0, 0))
	var a1 := carrier.attachment(Vector3(0, width / 2.0, 0))
	return fx.trail(carrier, {
		"Attachment0": a0, "Attachment1": a1,
		"Texture": TRAIL, "TextureMode": "Stretch",
		"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 2.0, "FaceCamera": true,
		"Lifetime": lifetime, "MinLength": 0.05,
		"Color": FxLib.cseq_points([[0.0, WHITE], [0.35, BOLT_PALE], [1.0, color]]),
		"Transparency": FxLib.seq(0, 0, 0.6, 0.35, 1, 1),
		"WidthScale": FxLib.seq(0, 1, 1, 0.1),
	})


func spawn(kind: String, origin: Vector3, direction: Vector3) -> Dictionary:
	assert(PROJECTILES.has(kind), "Unknown ThessaFx projectile " + kind)
	var style: Dictionary = PROJECTILES[kind]
	var head_scale: float = style.Head
	var color: Color = style.Color
	var dir := _flat(direction)
	var carrier := _holder(FxLib.look_at(origin, origin + dir))
	var head: Array = [_mesh("Orb", BOLT_PALE, 0.0, head_scale, "Neon")]
	if style.Shell:
		head.append(_mesh("OrbShell", VIOLET, 0.55, head_scale, "Neon"))
	var tail_length: float = style.Tail
	var handle := {
		"Kind": kind,
		"Part": carrier,
		"Head": head,
		"Tail": _new_bolt(origin, origin - dir * tail_length, style.Width, 6, style.Amp, color),
		"TailLength": tail_length,
		"LastArc": 0.0,
		"Finished": false,
	}
	handle.Tail.Every = 0.03
	_light(carrier, color, 14.0 if kind == "Heavy" else 8.0, 2.5)
	_motes(carrier, 50.0 if kind == "Heavy" else 30.0, 3, 0.45 if kind == "Heavy" else 0.32, color)
	_streak(carrier, style.Trail, style.TrailLife, color)
	_emitter(carrier, {
		"Texture": SPARK,
		"Color": FxLib.cseq(WHITE, color),
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Back",
		"SpreadAngle": Vector2(25, 25),
		"Rate": float(style.Sparks),
		"Speed": FxLib.nr(8, 14),
		"Lifetime": FxLib.nr(0.1, 0.2),
		"Drag": 4.0,
		"Size": FxLib.seq(0, head_scale, 1, 0),
	})
	move(handle, origin, dir)
	return handle


func move(handle: Dictionary, position: Vector3, direction: Vector3) -> void:
	if handle.Finished:
		return
	var dir := _flat(direction)
	var frame := FxLib.look_at(position, position + dir)
	handle.Part.cframe = frame
	var clock := Sched.clock()
	for i in range(handle.Head.size()):
		var part: FxPart = handle.Head[i]
		var s: float = part.get_meta("Scale", 1.0)
		_place(part, frame if i == 0 else frame * FxLib.angles(clock * 9, clock * 12, 0), s)
	var tail_length: float = handle.TailLength
	handle.Tail.A = position
	handle.Tail.B = position - dir * tail_length
	# small arcs snapping off the head as it flies
	var now := Sched.clock()
	if now - handle.LastArc >= 0.07:
		handle.LastArc = now
		var style: Dictionary = PROJECTILES[handle.Kind]
		var head_scale: float = style.Head
		_crackle(position, 1, head_scale * 2, style.Color)


## Ends a flight. Hit: a spark burst. Wall (arena or a Storm Wall): sparks splash back. Obstacle: it
## struck a rod, whose explosion (detonate) is the effect. Expired: it fizzles out.
func finish(handle: Dictionary, position: Vector3, direction: Vector3, reason: String) -> void:
	if handle.Finished:
		return
	handle.Finished = true
	var dir := _flat(direction)
	var big: bool = handle.Kind == "Heavy"
	var color: Color = PROJECTILES[handle.Kind].Color
	if reason == "Hit":
		_zap_hit(position, dir, 1.6 if big else 0.7, color)
		if big:
			_ring_pulse(FxLib.look_at(position, position + dir) * FxLib.angles(deg_to_rad(-90), 0, 0) * FxLib.angles(deg_to_rad(35), 0, 0), VIOLET, 0.4, 3, 0.25)
	elif reason == "Wall" or reason == "Countered":
		_spikes(FxLib.look_at(position, position - dir), BOLT_PALE, 6, 50, FxLib.nr(10, 18), 0.8)
		_crackle(position, 2, 1)
	elif reason == "Expired":
		_mote_burst(position, 6, 4, 0.3, color)
	_destroy_all(handle.Head)
	_remove_bolt(handle.Tail)
	var carrier: FxPart = handle.Part
	if is_instance_valid(carrier):
		for child in carrier.get_children():
			if child is FxEmitter:
				child.enabled = false
	fx.debris(carrier, 0.6)


# ======================================================================= casts (wind-ups)
# Cast = {Parts, Update: Callable(progress, root_position, facing)}

## Forked Lightning: a storm orb swells in her hand, violet arcs crackling round it, sparks drawn in.
func _fork_cast() -> Dictionary:
	var orb := _mesh("Orb", BOLT_PALE, 0.0, 0.1, "Neon")
	var shell := _mesh("OrbShell", VIOLET, 0.5, 0.1, "Neon")
	var carrier := _holder(Transform3D())
	carrier.size = Vector3.ONE * 4
	var gather := _emitter(carrier, {
		"Texture": FLARE,
		"Color": FxLib.cseq(WHITE, BOLT),
		"Shape": "Sphere",
		"ShapeInOut": "Inward",
		"ShapeStyle": "Surface",
		"Rate": 45.0,
		"Lifetime": FxLib.nr(0.25, 0.35),
		"Speed": FxLib.nr(6, 9),
		"Size": FxLib.seq(0, 0.2, 1, 0.4),
	})
	var glow := _light(carrier, BOLT, 12, 0)
	var state := {"LastArc": 0.0}
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
		var hand := root_position + _flat(facing) * 1.2 + Vector3(0, 0.4, 0)
		var scale := 0.15 + 0.85 * progress
		var clock := Sched.clock()
		_resize(orb, scale)
		_place(orb, FxLib.cf(hand))
		_resize(shell, scale)
		_place(shell, FxLib.cf(hand) * FxLib.angles(clock * 8, clock * 11, 0))
		carrier.cframe = FxLib.cf(hand)
		glow.brightness = 3 * progress
		gather.enabled = progress < 0.9
		var now := Sched.clock()
		if now - state.LastArc >= 0.07 and progress < 1:
			state.LastArc = now
			_crackle(hand, 1, 0.8 + 1.2 * progress, VIOLET)
	return {"Parts": [orb, shell, carrier], "Update": update}


func new_cast(kind: String) -> Dictionary:
	if kind == "Fork":
		return _fork_cast()
	push_error("Unknown ThessaFx cast " + kind)
	return {"Parts": [], "Update": func(_p, _r, _f): pass}


# ======================================================================= Static Step (SPACE)

## A lightning streak along the blink, and a burst at each end.
func blink(from: Vector3, to: Vector3, floor_y: float) -> void:
	for at in [from, to]:
		var centre := Vector3(at.x, floor_y + 2, at.z)
		_impact(centre, 2.4)
		_spikes(FxLib.look_at(centre, centre + UP), BOLT, 10, 90, FxLib.nr(12, 20), 1)
		_crackle(centre, 3, 1.6)
		_ring_pulse(FxLib.cf(Vector3(at.x, floor_y + 0.06, at.z)), BOLT, 0.5, 3, 0.3)
		_flash(centre, BOLT, 16, 3, 0.25)
	_strike(Vector3(from.x, floor_y + 2, from.z), Vector3(to.x, floor_y + 2, to.z), 0.14, 0.45, 12, 0.6)


# ======================================================================= rods
# RodVisual = {Parts: [FxPart], Base: FxPart, Glow: FxPart, Tip: Vector3, Connection: FxConn}

static func _rod_frame(at: Vector3, floor_y: float) -> Transform3D:
	return FxLib.cfxyz(at.x, floor_y, at.z)


## The rod's pieces, built upright on `frame` (its foot) at `scale`, stretched by `stretch` (Y).
func _place_rod(parts: Array, frame: Transform3D, scale: float, stretch: float) -> void:
	var heights := [0.0, 0.0, 1.3, 1.3, 2.1, 2.1, 2.85]
	for i in range(parts.size()):
		var part: FxPart = parts[i]
		if not is_instance_valid(part):
			continue
		var mesh_name := part.mesh_name
		part.size = _size(mesh_name) * scale * Vector3(1, stretch, 1)
		var o: Vector3 = OFFSETS[mesh_name]
		part.cframe = frame * FxLib.cfxyz(o.x * scale, (heights[i] + o.y) * scale * stretch, o.z * scale)


func _rod_parts() -> Array:
	var parts := []
	parts.append_array(_toon("RodShaft", STEEL))
	for _i in range(2):
		parts.append_array(_toon("RodCoil", STEEL))
	parts.append(_mesh("RodTip", BOLT_PALE, 0.0, 1.0, "Neon"))
	return parts


## A rod snaps up out of the floor with a flash; while it stands, its crystal tip crackles and a ring of
## light glows round its foot.
func plant_rod(id: int, position: Vector3, floor_y: float) -> void:
	var frame := _rod_frame(position, floor_y)
	var parts := _rod_parts()
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var base := _mesh("Ring", BOLT, 0.15)
	base.size = Vector3(unit.x * 1.1, unit.y * 0.4, unit.z * 1.1)
	base.cframe = frame * FxLib.cfxyz(0, 0.06, 0)
	var tip := frame.origin + Vector3(0, 3.3, 0)
	var glow := _holder(FxLib.cf(tip))
	_light(glow, BOLT, 10, 1.5)
	# planting: a flash, sparks up, a ring
	_impact(frame.origin + Vector3(0, 1.2, 0), 1.8)
	_spikes(FxLib.look_at(frame.origin + Vector3(0, 0.3, 0), frame.origin + Vector3(0, 10, 0)), BOLT, 8, 70, FxLib.nr(10, 16), 0.9)
	_ring_pulse(frame * FxLib.cfxyz(0, 0.06, 0), BOLT, 0.4, 3, 0.25)
	var born := Sched.clock()
	var state := {"LastArc": 0.0}
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var age := Sched.clock() - born
		var scale := 1.0
		var stretch := 1.0
		if age < 0.07:
			scale = 0.6
			stretch = 1.5 * age / 0.07
		elif age < 0.13:
			scale = 1.15
			stretch = 0.85
		_place_rod(parts, frame, scale, maxf(stretch, 0.05))
		if is_instance_valid(base):
			base.transparency = 0.15 + 0.15 * sin(age * 6)
		if age - state.LastArc >= 0.22:
			state.LastArc = age
			_crackle(tip, 1, 1.1)
	_rods[id] = {"Parts": parts, "Base": base, "Glow": glow, "Tip": tip, "Connection": conn}


## The rod goes: Expired, it sinks back into the floor with a few motes; Detonated, it is simply gone
## (detonate draws the explosion).
func remove_rod(id: int, reason: String) -> void:
	var rod = _rods.get(id)
	if rod == null:
		return
	_rods.erase(id)
	rod.Connection.stop()
	if is_instance_valid(rod.Glow):
		rod.Glow.queue_free()
	var parts: Array = rod.Parts
	var base: FxPart = rod.Base
	if reason == "Detonated":
		_destroy_all(parts)
		_destroy_all([base])
		return
	var tip: Vector3 = rod.Tip
	_mote_burst(tip, 6, 3, 0.3)
	var foot := FxLib.cf(tip - Vector3(0, 3.3, 0))
	var sink := func(t: float):
		_place_rod(parts, foot, 1 - t + 0.01, 1 - t * 0.6)
		if is_instance_valid(base):
			base.transparency = 0.15 + 0.85 * t
	_animate(0.15, sink, func():
		_destroy_all(parts)
		_destroy_all([base]))


## The rod jumps to `position` (Static Step's swap): it vanishes where it stood and snaps up there.
func move_rod(id: int, position: Vector3, floor_y: float) -> void:
	var rod = _rods.get(id)
	if rod == null:
		return
	_mote_burst(rod.Tip, 6, 4, 0.3)
	remove_rod(id, "Detonated") # gone at once; no sinking
	plant_rod(id, position, floor_y)


## A rod explodes: (sky: struck from the sky first) an impact frame, a dome of light, rings, sparks and
## arcs lashing out, and for Thunderhead storm clouds overhead.
func detonate(position: Vector3, radius: float, sky: bool, floor_y: float) -> void:
	var foot := Vector3(position.x, floor_y, position.z)
	var tip := foot + Vector3(0, 3.3, 0)
	var centre := foot + Vector3(0, 1.6, 0)
	var color := BOLT if sky else VIOLET
	if sky:
		var top := foot + Vector3(randf() * 2 - 1, 16, randf() * 2 - 1)
		_strike(top, tip, 0.16, 0.9, 14, 1.2)
		_strike(top + Vector3(1.2, 0, 0.6), tip, 0.1, 0.4, 10, 1.4, VIOLET)
		for _i in range(3):
			_cloud(top + Vector3(randf() * 3 - 1.5, randf(), randf() * 3 - 1.5), 1.2, 1.8 + randf() * 0.5, Vector3(0, 0.6, 0))
	_impact(centre, 4)
	var dome := fx.part("Ball", Vector3.ONE * 0.1)
	dome.name = "ThessaFx"
	dome.material = "Neon"
	dome.color = BOLT_PALE
	dome.transparency = 0.55
	dome.cframe = FxLib.cf(centre)
	var swell := func(t: float):
		var r := radius * 0.6 * (1 - pow(1 - minf(t / 0.5, 1.0), 2))
		dome.size = Vector3.ONE * maxf(r * 2, 0.1)
		dome.transparency = 0.55 if t < 0.5 else 0.55 + 0.45 * (t - 0.5) / 0.5
	_animate(0.25, swell, func(): dome.queue_free())
	_ring_pulse(FxLib.cf(foot + Vector3(0, 0.08, 0)), color, 0.5, radius + 0.5, 0.3)
	_ring_pulse(FxLib.cf(foot + Vector3(0, 0.06, 0)), BOLT_PALE, 0.5, radius * 0.75, 0.4)
	_spikes(FxLib.look_at(centre, centre + UP), color, 16, 90, FxLib.nr(18, 30), 1.3)
	for _i in range(5):
		var d := Vector3(randf() * 2 - 1, randf() * 0.9 - 0.3, randf() * 2 - 1)
		d = d.normalized() if d.length() > 0.01 else UP
		_strike(centre, centre + d * radius * (0.6 + randf() * 0.4), 0.12, 0.22, 6, 0.5, color)
	_mote_burst(centre, 14, 12, 0.45, color)
	_flash(centre, color, 24, 5, 0.4)


# ======================================================================= Pylon Toss (E)

## The rod tumbles end over end along an arc to where it lands, trailing sparks (plant_rod follows).
func throw_rod(from: Vector3, to: Vector3, flight_time: float, floor_y: float) -> void:
	var parts := _rod_parts()
	var start := from + Vector3(0, 0.6, 0)
	var finish_at := Vector3(to.x, floor_y + 1.4, to.z)
	var height := clampf((finish_at - start).length() * 0.3, 2, 6)
	var carrier := _holder(FxLib.cf(start))
	var a0 := carrier.attachment(Vector3(0, -0.3, 0))
	var a1 := carrier.attachment(Vector3(0, 0.3, 0))
	fx.trail(carrier, {
		"Attachment0": a0, "Attachment1": a1,
		"Texture": TRAIL, "LightEmission": 1.0, "LightInfluence": 0.0, "FaceCamera": true,
		"Lifetime": 0.2,
		"Color": FxLib.cseq(WHITE, BOLT),
		"Transparency": FxLib.seq(0, 0, 1, 1),
	})
	_motes(carrier, 40, 2, 0.3)
	var heading := _flat(finish_at - start)
	var fly := func(t: float):
		var p := start.lerp(finish_at, t) + Vector3(0, height * 4 * t * (1 - t), 0)
		var spin := FxLib.look_at(p, p + heading) * FxLib.angles(-t * PI * 2.5, 0, 0)
		_place_rod(parts, spin * FxLib.cfxyz(0, -1.4, 0), 1, 1)
		if is_instance_valid(carrier):
			carrier.cframe = FxLib.cf(p)
	_animate(flight_time, fly, func():
		_destroy_all(parts)
		if not is_instance_valid(carrier):
			return
		a0.position = Vector3.ZERO
		a1.position = Vector3.ZERO
		for child in carrier.get_children():
			if child is FxEmitter:
				child.enabled = false
		fx.debris(carrier, 0.5))


# ======================================================================= Thunderhead (R)

## She calls the storm: a bolt from her raised hand up into the sky.
func storm(root: Combatant) -> void:
	var hand := root.global_position + Vector3(0, 2.6, 0)
	if Combatant.USE_ROSTER_TOON:
		# the Blender body's conductor rod: its bolt orb sits forward-right of her, just above her head
		var f := root.facing()
		hand = root.global_position + f * 0.92 + f.cross(Vector3.UP) * 0.9 + Vector3(0, 2.84 + root.lift, 0)
		if BodyAnim.anchor(root, "Tip") != null:
			hand = BodyAnim.anchor_point(root, "Tip") # the orb where the cast pose holds it (raised to the sky)
	_strike(hand, hand + Vector3(randf() * 2 - 1, 15, randf() * 2 - 1), 0.14, 0.5, 12, 0.7)
	_impact(hand, 1.6)
	_crackle(hand, 4, 1.4)
	_flash(hand, BOLT, 16, 3, 0.25)


# ======================================================================= Storm Wall (Q)
# Wall = {Stop: Callable}

## Crackling lightning posts and rails over a glowing seam in the floor, from `from` to `to`, for
## `duration` seconds; then it bursts apart into sparks.
func new_wall(from: Vector3, to: Vector3, duration: float, floor_y: float) -> Dictionary:
	var a := Vector3(from.x, floor_y, from.z)
	var b := Vector3(to.x, floor_y, to.z)
	var along := b - a
	var length := along.length()
	var top := 4.2
	var seam := _neon(BOLT, 0.3)
	seam.size = Vector3(0.7, 0.05, length + 0.6)
	seam.cframe = FxLib.look_at((a + b) / 2.0 + Vector3(0, 0.05, 0), b + Vector3(0, 0.05, 0))
	var wall_bolts: Array = []
	for i in range(7):
		var foot := a.lerp(b, i / 6.0)
		var bolt := _new_bolt(foot + Vector3(0, 0.1, 0), foot + Vector3(0, top, 0), 0.3, 8, 0.35)
		bolt.Every = 0.06
		wall_bolts.append(bolt)
	for h in [1.0, 2.3, 3.6]:
		var bolt := _new_bolt(a + Vector3(0, h, 0), b + Vector3(0, h, 0), 0.22, 14, 0.3)
		bolt.Every = 0.06
		wall_bolts.append(bolt)
	var carrier := _holder(FxLib.look_at((a + b) / 2.0 + Vector3(0, 0.3, 0), b + Vector3(0, 0.3, 0)))
	carrier.size = Vector3(0.4, 0.2, length)
	var rising := _emitter(carrier, {
		"Texture": FLARE,
		"Color": FxLib.cseq(WHITE, BOLT),
		"Shape": "Box",
		"EmissionDirection": "Top",
		"Rate": 30.0,
		"Lifetime": FxLib.nr(0.4, 0.7),
		"Speed": FxLib.nr(3, 6),
		"Size": FxLib.seq(0, 0.3, 1, 0),
	})
	_light(carrier, BOLT, 16, 2)
	for i in range(3):
		var at := a.lerp(b, i / 2.0)
		_spikes(FxLib.look_at(at + Vector3(0, 0.2, 0), at + Vector3(0, 10, 0)), BOLT, 5, 30, FxLib.nr(10, 16), 0.9)
	var state := {"Stopped": false}
	var stop := func():
		if state.Stopped:
			return
		state.Stopped = true
		for bolt in wall_bolts:
			_remove_bolt(bolt)
		if is_instance_valid(rising):
			rising.enabled = false
		fx.debris(carrier, 0.8)
		for i in range(5):
			var at := a.lerp(b, i / 4.0) + Vector3(0, 1 + randf() * 2.5, 0)
			_mote_burst(at, 5, 6, 0.35)
			_crackle(at, 1, 1.2)
		fx.tween(seam, 0.3, {"transparency": 1.0}, "Quad", "Out")
		fx.debris(seam, 0.3)
	fx.later(duration, stop)
	return {"Stop": stop}
