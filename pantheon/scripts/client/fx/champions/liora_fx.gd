class_name LioraFx
extends RefCounted
## Liora's kit in the toon style approved in Blender (vfx/Liora/liora_kit.blend), rebuilt from the same
## meshes (LioraFx_ library). Port of LioraFx.module.lua. Glows are Neon; the cartoon pieces (smoke, stone,
## the flask's liquid and cork, + signs) are lit plastic with an ink outline: the "<Name>Ink" hull, inside
## out and single-sided, so only its rim shows. Each mesh is centred on its bounding box; its O offset puts
## pieces modelled together back in place.
##
##   Venom Dart (LMB)      spawn("Orb"): green core in a wobbling purple shell, twin spiral trails,
##                         bubbles and drips; a splash of drips, streaks and toxic gas on hit (splat)
##   Mending Flask (RMB)   throw_flask: the corked potion tumbling along its arc under a green swoosh,
##                         shedding sparkles; flask_shatter: splash crown, glass, ring, rising + signs
##   Petrify (E)           spawn("Arrow"): the stone arrow spinning with speed lines, grey spiral trails
##                         and a dust wake; shatters into rock and dust; stone_crumble when it ends
##   Tumble (R)            dust_pop where the roll starts, roll_trail along it, haste_swirl afterwards
##   Sanctuary (Space)     new_bubble: the yellow honeycomb bubble; Pop bursts it into sparkles
## Casts: new_cast(kind) forms the orb, or draws the arrow back, at Liora's hand.

const PREFIX := "LioraFx_"
const SPARK := "rbxassetid://110902944443310" # streak
const FLARE := "rbxassetid://130671782879476" # glint
const TRAIL := "rbxassetid://79626073838039"
const BUBBLE := "rbxassetid://107282696611538" # soft round mote

const WHITE := Color(1, 1, 1)
const INK := Color8(5, 6, 8)
const TOXIC := Color8(120, 235, 35)
const TOXIC_CORE := Color8(150, 240, 50)
const VENOM := Color8(150, 70, 235)
const TOX_GAS := Color8(110, 200, 40)
const VENOM_GAS := Color8(125, 70, 185)
const HEAL := Color8(80, 240, 140)
const HEAL_TOON := Color8(70, 215, 120)
const GLASS := Color8(200, 245, 230)
const CORK := Color8(150, 98, 52)
const GOLD := Color8(255, 205, 80)
const STONE := Color8(120, 120, 130)
const STONE_LIGHT := Color8(215, 215, 225)
const STONE_DUST := Color8(135, 135, 145)
const DUST := Color8(215, 188, 140)
const MINT := Color8(120, 245, 195)
const SHIELD := Color8(255, 205, 70)

const GRAVITY := 45.0 # studs/s^2 for lobbed debris
const BUBBLE_RADIUS := 3.3

## LioraMeshes O: where each mesh's bounding-box centre sits in its model.
const O := {
	"Orb": Vector3(0, 0, 0), "OrbShell": Vector3(-0.006, -0.013, 0.014), "Drop": Vector3(0, 0, 0.145),
	"Plus": Vector3(0, 0, 0), "PlusInk": Vector3(0, 0, 0),
	"FlaskGlass": Vector3(0, 0.565, 0), "FlaskLiquid": Vector3(0, 0.305, 0), "FlaskLiquidInk": Vector3(0, 0.3, 0),
	"FlaskCork": Vector3(0, 1.145, 0), "FlaskCorkInk": Vector3(0, 1.147, 0), "GlassShard": Vector3(0.025, 0, -0.055),
	"Arrow": Vector3(0, 0.076, -0.235), "ArrowInk": Vector3(0, 0.071, -0.244),
	"Rock": Vector3(0, 0, -0.105), "RockInk": Vector3(0, 0, -0.105),
	"Cloud": Vector3(0.047, 0.008, -0.005), "CloudInk": Vector3(0.047, 0.008, -0.005),
	"Impact": Vector3(0, 0, 0), "Ring": Vector3(0, 0, 0), "Bubble": Vector3(0, 0, 0), "BubbleCells": Vector3(0, 0, 0),
}

var fx: FxWorld
## False when some meshes could not be loaded; the router then uses the generic glow effects.
var ready := false
# Pieces thrown with a velocity: {Parts, Position, Velocity, Gravity, Drag, Spin, Born, Life, Scale, AlongVelocity}
var _flyers: Array = []
# Cartoon puffs: {Parts, At, Drift, Yaw, Born, Life, Size}
var _puffs: Array = []
var _pieces_conn = null


func init(world: FxWorld) -> void:
	fx = world
	ready = FxLib.load_library(PREFIX, O.keys())
	if _pieces_conn == null:
		_pieces_conn = fx.on_frame(_update_pieces)


func _size(mesh_name: String) -> Vector3:
	return FxLib.template(PREFIX, mesh_name).get("Size", Vector3.ONE)


func _mesh(mesh_name: String, color: Color, transparency: float, scale := 1.0, material := "") -> FxPart:
	var part := fx.mesh(PREFIX, mesh_name)
	part.color = color
	part.transparency = transparency
	part.size = _size(mesh_name) * scale
	if material != "":
		part.material = material
	part.set_meta("Scale", scale)
	return part


## A cartoon piece: the lit body and its ink outline hull, placed and sized together.
func _toon(mesh_name: String, color: Color, scale := 1.0, material := "SmoothPlastic") -> Array:
	var body := _mesh(mesh_name, color, 0.0, scale, material)
	var ink := _mesh(mesh_name + "Ink", INK, 0.0, scale, "SmoothPlastic")
	ink.double_sided = false # only the hull's far side draws: an outline around the body
	return [body, ink]


## Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre.
func _place(part: FxPart, frame: Transform3D, scale = null) -> void:
	var o: Vector3 = O.get(part.mesh_name, Vector3.ZERO)
	var s: float = scale if scale != null else part.get_meta("Scale", 1.0)
	part.cframe = frame * FxLib.cf(o * s)


func _resize(part: FxPart, scale: float) -> void:
	part.size = _size(part.mesh_name) * scale
	part.set_meta("Scale", scale)


func _place_all(parts: Array, frame: Transform3D, scale = null) -> void:
	for p in parts:
		if not is_instance_valid(p):
			continue
		if scale != null:
			_resize(p, scale)
		_place(p, frame)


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


## A planar direction within `degrees` of `forward`.
static func _cone_direction(forward: Vector3, degrees: float) -> Vector3:
	return Basis(Vector3.UP, deg_to_rad((randf() * 2.0 - 1.0) * degrees)) * FxLib.flat_unit(forward)


func _camera_position(fallback: Vector3) -> Vector3:
	var camera := fx.camera()
	return camera.global_position if camera else fallback + Vector3(0, 40, 25)


## A root given as a Combatant (or already as its position).
static func _root_position(root) -> Vector3:
	return root if root is Vector3 else (root as Node3D).global_position


static func _root_gone(root) -> bool:
	return not is_instance_valid(root) or (root is Combatant and root.removed)


## Two attachments on `parent` and a trail between them: [trail, a0, a1].
func _trail(parent: FxPart, p0: Vector3, p1: Vector3, color: Array, lifetime: float, face_camera: bool) -> Array:
	var a0 := parent.attachment(p0)
	var a1 := parent.attachment(p1)
	var t := fx.trail(parent, {
		"Attachment0": a0, "Attachment1": a1, "Texture": TRAIL, "TextureMode": "Stretch",
		"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.6, "FaceCamera": face_camera,
		"Lifetime": lifetime, "MinLength": 0.05, "Color": color,
		"Transparency": FxLib.seq(0, 0, 0.6, 0.35, 1, 1), "WidthScale": FxLib.seq(0, 1, 1, 0.15),
	})
	return [t, a0, a1]


# ======================================================================= moving debris and puffs
# Pieces thrown with a velocity, falling under gravity (none for drifting motes), tumbling (or pointing
# along their motion) and shrinking out over the last part of their life.

func _fling(parts: Array, from: Vector3, velocity: Vector3, life: float, scale: float, gravity: float, along_velocity := false, drag := 1.0) -> void:
	_flyers.append({
		"Parts": parts, "Position": from, "Velocity": velocity, "Gravity": gravity, "Drag": drag,
		"Spin": Vector3(randi_range(-10, 10), randi_range(-10, 10), randi_range(-10, 10)),
		"Born": Sched.clock(), "Life": life, "Scale": scale, "AlongVelocity": along_velocity,
	})


## Cartoon puffs: pop in past full size, settle, then shrink away while drifting.
func _poof(color: Color, at: Vector3, life: float, size: float, drift: Vector3) -> void:
	var parts := _toon("Cloud", color, 0.01)
	_puffs.append({"Parts": parts, "At": at, "Drift": drift, "Yaw": randf() * PI * 2.0, "Born": Sched.clock(), "Life": life, "Size": size})
	_place_all(parts, FxLib.cf(at), 0.01)


func _update_pieces(dt: float) -> void:
	var clock := Sched.clock()
	for i in range(_flyers.size() - 1, -1, -1):
		var f: Dictionary = _flyers[i]
		var t: float = (clock - f.Born) / f.Life
		if t >= 1.0 or not is_instance_valid(f.Parts[0]):
			_destroy_all(f.Parts)
			_flyers.remove_at(i)
			continue
		f.Velocity -= Vector3(0, f.Gravity * dt, 0)
		f.Velocity *= maxf(1.0 - f.Drag * dt, 0.0)
		f.Position += f.Velocity * dt
		# the floor (Roblox's arena floor sits at Y = 0)
		var floor_y: float = Config.ARENA.FloorY + 0.15
		if f.Gravity > 0.0 and f.Position.y < floor_y:
			f.Position = Vector3(f.Position.x, floor_y, f.Position.z)
			f.Velocity = Vector3(f.Velocity.x * 0.5, 0, f.Velocity.z * 0.5)
		var age: float = clock - f.Born
		var grow: float = (0.6 + 0.4 * t / 0.12) if t < 0.12 else (1.0 if t < 0.6 else 1.0 - (t - 0.6) / 0.4)
		var frame: Transform3D
		if f.AlongVelocity and f.Velocity.length() > 0.1:
			frame = FxLib.look_at(f.Position, f.Position + f.Velocity)
		else:
			frame = FxLib.cf(f.Position) * FxLib.angles(f.Spin.x * age, f.Spin.y * age, f.Spin.z * age)
		_place_all(f.Parts, frame, maxf(f.Scale * grow, 0.01))
	for i in range(_puffs.size() - 1, -1, -1):
		var p: Dictionary = _puffs[i]
		var t: float = (clock - p.Born) / p.Life
		if t >= 1.0 or not is_instance_valid(p.Parts[0]):
			_destroy_all(p.Parts)
			_puffs.remove_at(i)
			continue
		var s: float
		if t < 0.12:
			s = 0.3 + (1.18 - 0.3) * (1.0 - pow(1.0 - t / 0.12, 2))
		elif t < 0.22:
			s = 1.18 - 0.18 * (t - 0.12) / 0.1
		else:
			s = 1.0 - pow((t - 0.22) / 0.78, 2)
		var drift: Vector3 = p.Drift * (1.0 - pow(1.0 - t, 2))
		_place_all(p.Parts, FxLib.cf(p.At + drift) * FxLib.angles(0, p.Yaw + t * 0.6, 0), maxf(p.Size * s, 0.01))


# ======================================================================= shared bursts

## The anime impact frame: a jagged white star facing the camera that snaps open for a few frames.
func _impact(position: Vector3, size: float) -> void:
	var star := _mesh("Impact", WHITE, 0.0, 0.05)
	var frame := FxLib.look_at(position, _camera_position(position)) * FxLib.angles(deg_to_rad(90), 0, 0) * FxLib.angles(0, randf() * PI * 2.0, 0)
	var born := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := Sched.clock() - born
		var s := 0.0
		if t < 0.03:
			s = size * (0.4 + 0.6 * t / 0.03)
		elif t < 0.1:
			s = size * (1.0 + (t - 0.03))
		if s <= 0.0 or not is_instance_valid(star):
			conn.stop()
			if is_instance_valid(star):
				star.queue_free()
			return
		_resize(star, s)
		_place(star, frame)


## One-shot spray of streaks from `at` along its LookVector (cone half-angle `spread`).
func _spikes(at: Transform3D, color: Color, count: int, spread: float, speed: Vector2, size: float) -> void:
	var part := fx.holder(at)
	_emitter(part, {
		"Texture": SPARK, "Color": FxLib.cseq(color.lerp(WHITE, 0.35), color), "Orientation": "VelocityParallel",
		"EmissionDirection": "Front", "SpreadAngle": Vector2(spread, spread), "Speed": speed,
		"Lifetime": FxLib.nr(0.15, 0.28), "Drag": 5.0, "Size": FxLib.seq(0, size, 1, 0),
	}).emit(count)
	fx.debris(part, 1.0)


## Glints (sparkles) burst from `at`, or shed while the returned emitter is enabled.
func _glints(parent: Node3D, color: Color, rate: float, speed: float, size: float) -> FxEmitter:
	return _emitter(parent, {
		"Texture": FLARE, "Color": FxLib.cseq(color), "Rate": rate, "Lifetime": FxLib.nr(0.3, 0.5),
		"Speed": FxLib.nr(speed * 0.5, speed), "SpreadAngle": Vector2(180, 180), "Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-200, 200), "Drag": 2.0, "Size": FxLib.seq(0, size, 1, 0),
	})


func _bubbles(parent: Node3D, color: Color, rate: float, size: float) -> FxEmitter:
	return _emitter(parent, {
		"Texture": BUBBLE, "Color": FxLib.cseq(color), "LightEmission": 0.8, "Rate": rate,
		"Lifetime": FxLib.nr(0.3, 0.55), "Speed": FxLib.nr(0.5, 2.5), "SpreadAngle": Vector2(180, 180),
		"Acceleration": Vector3(0, 4, 0), "Size": FxLib.seq(0, size, 1, size * 0.2),
		"Transparency": FxLib.seq(0, 0, 0.8, 0.2, 1, 1),
	})


## A ring (torus) growing from r0 to r1 studs and fading; frame's Y axis is the ring's axis.
func _ring_pulse(frame: Transform3D, color: Color, r0: float, r1: float, life: float) -> void:
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var ring := _mesh("Ring", color, 0.05)
	ring.size = unit * r0
	ring.cframe = frame
	fx.tween(ring, life, {"size": Vector3(unit.x * r1, unit.y * 0.5, unit.z * r1), "transparency": 1.0}, "Quad", "Out")
	fx.debris(ring, life + 0.05)


func _lob(mesh_name: String, color: Color, outlined: bool, from: Vector3, around: Vector3, degrees: float, speed: Vector2, up: Vector2, life: float, scale: float, along_velocity := false) -> void:
	var horizontal := _cone_direction(around, degrees) * (speed.x + randf() * (speed.y - speed.x))
	var v := horizontal + Vector3(0, up.x + randf() * (up.y - up.x), 0)
	var parts: Array = _toon(mesh_name, color, scale) if outlined else [_mesh(mesh_name, color, 0.0, scale)]
	_fling(parts, from, v, life, scale, GRAVITY, along_velocity, 0.5)


# ======================================================================= projectiles
# Handle = {Kind, Part (carrier: trails, emitters and light), Body (the orb's core, or the arrow and its
# outline), Shell, Emitters, Trails, Spirals: [{A0, A1, Radius, Width, Phase, Turns}], Light, Origin, Born,
# LastShed, LastWake, Finished}

## Twin ribbons winding around the flight axis: each is a trail between two attachments that orbit the
## carrier, so the trail left behind is a helix.
func _spiral(handle: Dictionary, color: Color, radius: float, width: float, phase: float, turns: float, lifetime: float) -> void:
	var made := _trail(handle.Part, Vector3.ZERO, Vector3.ZERO, FxLib.cseq(color.lerp(WHITE, 0.4), color), lifetime, false)
	handle.Trails.append(made[0])
	handle.Spirals.append({"A0": made[1], "A1": made[2], "Radius": radius, "Width": width, "Phase": phase, "Turns": turns})


func spawn(kind: String, origin: Vector3, direction: Vector3) -> Dictionary:
	assert(kind == "Orb" or kind == "Arrow", "Unknown LioraFx projectile " + kind)
	var dir := FxLib.flat_unit(direction)
	var carrier := fx.holder(FxLib.look_at(origin, origin + dir))
	var handle := {
		"Kind": kind, "Part": carrier, "Body": [], "Shell": null, "Emitters": [], "Trails": [], "Spirals": [],
		"Light": _light(carrier, TOXIC, 12, 2.5), "Origin": origin, "Born": Sched.clock(),
		"LastShed": 0.0, "LastWake": 0.0, "Finished": false,
	}
	if kind == "Orb":
		handle.Body = [_mesh("Orb", TOXIC_CORE, 0.0)]
		handle.Shell = _mesh("OrbShell", VENOM, 0.45)
		_spiral(handle, TOXIC, 0.55, 0.45, 0, 6, 0.22)
		_spiral(handle, VENOM, 0.55, 0.45, PI, 6, 0.22)
		# the green smear right behind the orb
		handle.Trails.append(_trail(carrier, Vector3(-0.45, 0, 0), Vector3(0.45, 0, 0), FxLib.cseq(TOXIC_CORE.lerp(WHITE, 0.3), TOXIC), 0.09, true)[0])
		handle.Emitters.append(_bubbles(carrier, TOXIC, 45, 0.45))
		handle.Emitters.append(_bubbles(carrier, VENOM, 30, 0.4))
	else:
		handle.Body = _toon("Arrow", STONE, 1.0)
		handle.Light.color = STONE_LIGHT
		handle.Light.brightness = 1.0
		_spiral(handle, STONE_LIGHT, 0.45, 0.3, 0, 3, 0.2)
		_spiral(handle, STONE_LIGHT, 0.45, 0.3, PI, 3, 0.2)
		# speed lines streaming back off the arrow (welded to the carrier)
		var lines := fx.holder(carrier.cframe)
		lines.size = Vector3(1.4, 1.2, 0.4)
		lines.name = "LioraFxLines"
		handle.Emitters.append(_emitter(lines, {
			"Texture": SPARK, "Color": FxLib.cseq(WHITE, STONE_LIGHT), "Orientation": "VelocityParallel",
			"EmissionDirection": "Back", "Shape": "Box", "Rate": 70.0, "Speed": FxLib.nr(10, 18),
			"Lifetime": FxLib.nr(0.08, 0.14), "Size": FxLib.seq(0, 0.9, 1, 0), "Transparency": FxLib.seq(0, 0.2, 1, 1),
		}))
		lines.reparent(carrier, true)
	move(handle, origin, dir)
	return handle


func move(handle: Dictionary, position: Vector3, direction: Vector3) -> void:
	if handle.Finished:
		return
	var dir := FxLib.flat_unit(direction)
	var age: float = Sched.clock() - handle.Born
	var frame := FxLib.look_at(position, position + dir)
	handle.Part.cframe = frame
	var grow := clampf(age / 0.05, 0.4, 1.0)
	for s in handle.Spirals:
		var a: float = s.Phase + age * s.Turns * PI * 2.0
		var radial := Vector3(cos(a), sin(a), 0)
		s.A0.position = radial * (s.Radius - s.Width / 2.0) + Vector3(0, 0, 0.3)
		s.A1.position = radial * (s.Radius + s.Width / 2.0) + Vector3(0, 0, 0.3)
	if handle.Kind == "Orb":
		_place_all(handle.Body, frame, grow)
		# the shell wobbles and churns around the core
		var shell: FxPart = handle.Shell
		var squash := 1.0 + 0.14 * sin(age * 40.0)
		shell.size = _size("OrbShell") * grow * Vector3(squash, 1.0 / squash, squash)
		shell.cframe = frame * FxLib.angles(age * 9.0, age * 12.0, age * 5.0)
		if age - handle.LastShed >= 0.03:
			handle.LastShed = age
			var jitter := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.6
			_fling([_mesh("Drop", TOXIC, 0.0)], position + jitter, -dir * 3.0 + Vector3(0, 2, 0), 0.4, 1.0 + randf() * 0.4, GRAVITY * 0.6, true)
	else:
		_place_all(handle.Body, frame * FxLib.angles(0, 0, age * 25.0), grow) # spins on its shaft
		if age - handle.LastShed >= 0.035:
			handle.LastShed = age
			var jitter := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.7
			_fling([_mesh("Rock", STONE, 0.0, 0.45, "SmoothPlastic")], position + jitter - dir, -dir * 3.0 + Vector3(0, 1.5, 0), 0.35, 0.45, 0.0, false, 3.0)
		if age - handle.LastWake >= 0.06:
			handle.LastWake = age
			_poof(STONE_DUST, position - dir * 1.6, 0.4, 0.4 + randf() * 0.15, -dir * 1.5 + Vector3(0, 0.6, 0))


## Ends a flight. "Hit": the orb bursts into a toxic splash, the arrow shatters into rock. "Wall": the
## arrow sticks for a moment. Otherwise they fizzle out.
func finish(handle: Dictionary, position: Vector3, direction: Vector3, reason: String, floor_y: float) -> void:
	var dir := FxLib.flat_unit(direction)
	move(handle, position, dir)
	handle.Finished = true
	for e in handle.Emitters:
		e.enabled = false
	for s in handle.Spirals:
		s.A0.position = Vector3.ZERO
		s.A1.position = Vector3.ZERO
	fx.tween(handle.Light, 0.25, {"brightness": 0.0})
	fx.debris(handle.Part, 0.6)

	if handle.Kind == "Orb":
		_destroy_all(handle.Body)
		if is_instance_valid(handle.Shell):
			handle.Shell.queue_free()
		splat(position, dir, floor_y, 1.0 if reason == "Hit" else 0.5)
		return

	var arrow: Array = handle.Body
	if reason == "Wall":
		# stuck in the wall, a little dust and grit, then it crumbles away
		_place_all(arrow, FxLib.look_at(position, position + dir) * FxLib.cfxyz(0, 0, -0.6))
		_impact(position, 0.8)
		for i in range(2):
			_poof(STONE_DUST, position, 0.45, 0.6, Vector3(0, 0.8, 0) - dir * 1.2)
		fx.later(0.5, func():
			for i in range(4):
				_lob("Rock", STONE, true, position, -dir, 70, FxLib.nr(2, 5), FxLib.nr(3, 6), 0.5, 0.6)
			_destroy_all(arrow))
		return
	_destroy_all(arrow)
	var hit := reason == "Hit"
	if hit:
		_impact(position, 1.6)
		_spikes(FxLib.look_at(position, position - dir), STONE_LIGHT, 10, 80, FxLib.nr(16, 26), 1.2)
		_ring_pulse(FxLib.look_at(position, position + dir) * FxLib.angles(deg_to_rad(90), 0, 0), STONE_LIGHT, 0.3, 2.6, 0.25)
		_flash(position, STONE_LIGHT, 12, 2.5, 0.25)
	for i in range(9 if hit else 4):
		_lob("Rock", STONE, true, position, -dir, 110 if hit else 60, FxLib.nr(3, 8), FxLib.nr(4, 9), 0.55, 0.9 + randf() * 0.5)
	for i in range(1, (6 if hit else 2) + 1):
		var a := i / 6.0 * PI * 2.0
		var out := Vector3(cos(a), 0, sin(a))
		_poof(STONE_DUST, position + out * 0.9 + Vector3(0, (i % 3) * 0.6 - 0.6, 0), 0.65, 1.0 + randf() * 0.4, out * 1.6 + Vector3(0, 0.8, 0))


## Venom splash: an impact flash, toxic streaks and drips thrown back, a ring facing the flight, and puffs
## of green and purple gas.
func splat(position: Vector3, direction: Vector3, floor_y: float, size: float) -> void:
	_impact(position, 1.3 * size)
	_spikes(FxLib.look_at(position, position - direction), TOXIC, roundi(10 * size), 75, FxLib.nr(14, 22), 1.2 * size)
	for i in range(roundi(10 * size)):
		_lob("Drop", TOXIC, false, position, -direction, 100, FxLib.nr(3, 8), FxLib.nr(4, 9), 0.5, 1.1 + randf() * 0.5, true)
	_ring_pulse(FxLib.look_at(position, position + direction) * FxLib.angles(deg_to_rad(90), 0, 0), TOXIC, 0.3, 2.4 * size, 0.25)
	for i in range(1, roundi(5 * size) + 1):
		var at := position + Vector3(randf() - 0.5, randf() * 0.8 - 0.5, randf() - 0.5) * 1.4
		var drift := Vector3(randf() * 2.0 - 1.0, 1.4, randf() * 2.0 - 1.0)
		var color := TOX_GAS if i % 2 == 1 else VENOM_GAS
		var puff_size := (0.9 + randf() * 0.4) * size
		fx.later((i - 1) * 0.03, func(): _poof(color, at, 0.6, puff_size, drift))
	_flash(position, TOXIC, 12, 3 * size, 0.3)


# ======================================================================= casts
# Cast = {Parts, Update: Callable(progress, root_position, facing)}

func _gather(parent: Node3D, color: Color, rate: float) -> FxEmitter:
	return _emitter(parent, {
		"Texture": FLARE, "Color": FxLib.cseq(color), "Shape": "Sphere", "ShapeStyle": "Surface", "ShapeInOut": "Inward",
		"Rate": rate, "Lifetime": FxLib.nr(0.16), "Speed": FxLib.nr(13, 15),
		"Size": FxLib.seq(0, 0.3, 0.6, 0.6, 1, 0.1), "Transparency": FxLib.seq(0, 1, 0.3, 0.1, 1, 0.4),
	})


func new_cast(kind: String) -> Dictionary:
	var glow := fx.holder()
	glow.size = Vector3.ONE * 4.5
	var parts: Array = [glow]
	if kind == "Orb":
		var core := _mesh("Orb", TOXIC_CORE, 0.0)
		var shell := _mesh("OrbShell", VENOM, 0.45)
		parts.append(core)
		parts.append(shell)
		_gather(glow, TOXIC, 50)
		_light(glow, TOXIC, 8, 1.5)
		var orb_update := func(progress: float, root_position: Vector3, facing: Vector3):
				var hand := root_position + facing * 1.5 + Vector3(0, 0.4, 0)
				var frame := FxLib.look_at(hand, hand + facing)
				glow.cframe = frame
				var grow := 0.1 + 0.9 * progress * progress
				_resize(core, grow)
				_place(core, frame)
				shell.size = _size("OrbShell") * grow * (1.0 + 0.12 * sin(progress * 40.0))
				shell.cframe = frame * FxLib.angles(progress * 6.0, progress * 9.0, 0)
		return {"Parts": parts, "Update": orb_update}
	assert(kind == "Arrow", "Unknown LioraFx cast " + kind)
	var arrow := _toon("Arrow", STONE, 0.2)
	parts.append_array(arrow)
	_gather(glow, STONE_LIGHT, 60)
	var l := _light(glow, STONE_LIGHT, 7, 0)
	var arrow_update := func(progress: float, root_position: Vector3, facing: Vector3):
			# the arrow appears in front of Liora and is drawn back as the cast completes
			var draw := 1.0 - pow(1.0 - progress, 2)
			var hand := root_position + facing * (2.6 - 1.4 * draw) + Vector3(0, 0.5, 0)
			var frame := FxLib.look_at(hand, hand + facing)
			glow.cframe = frame
			l.brightness = 1.5 * progress
			_place_all(arrow, frame, 0.2 + 0.8 * minf(progress / 0.2, 1.0))
	return {"Parts": parts, "Update": arrow_update}


# ======================================================================= Mending Flask

## The corked flask thrown from `from` to `to` along an arc of the given peak height over `flight_time`,
## tumbling end over end under a green swoosh, shedding sparkles and drops. The landing is flask_shatter.
func throw_flask(from: Vector3, to: Vector3, height: float, flight_time: float) -> void:
	var scale := 1.6
	var glass := _mesh("FlaskGlass", GLASS, 0.55, scale, "Glass")
	var liquid := _toon("FlaskLiquid", HEAL_TOON, scale)
	var cork := _toon("FlaskCork", CORK, scale)
	var pieces := [glass, liquid[0], liquid[1], cork[0], cork[1]]
	var heading := FxLib.flat_unit(to - from)
	var side := heading.cross(Vector3.UP)
	var carrier := fx.holder(FxLib.cf(from))
	var l := _light(carrier, HEAL, 8, 1.2)
	var swoosh := _trail(carrier, -side * 0.35, side * 0.35, FxLib.cseq(HEAL.lerp(WHITE, 0.5), HEAL), 0.2, false)
	swoosh[1].position = Vector3(-0.35, 0, 0)
	swoosh[2].position = Vector3(0.35, 0, 0)
	var spark_gold := _glints(carrier, GOLD, 25, 2, 0.55)
	var spark_green := _glints(carrier, HEAL, 25, 2, 0.5)
	var started := Sched.clock()
	var state := {"LastDrop": 0.0}
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := clampf((Sched.clock() - started) / flight_time, 0.0, 1.0)
		var position := from.lerp(to, t) + Vector3(0, height * 4.0 * t * (1.0 - t), 0)
		# the carrier lies flat along the path so the swoosh trails behind face up
		carrier.cframe = FxLib.look_at(position, position + heading)
		# tumble about the flask's middle (its model origin is its base)
		var spin := FxLib.axis_angle(side, -t * PI * 3.5)
		var frame := FxLib.cf(position) * spin * FxLib.cfxyz(0, -0.6 * scale, 0)
		for piece in pieces:
			if is_instance_valid(piece):
				_place(piece, frame)
		if t - state.LastDrop > 0.1:
			state.LastDrop = t
			_fling([_mesh("Drop", HEAL, 0.0)], position, Vector3(randf() - 0.5, -1, randf() - 0.5) * 2.0, 0.35, 0.9, GRAVITY * 0.6, true)
		if t >= 1.0:
			conn.stop()
			_destroy_all(pieces)
			spark_gold.enabled = false
			spark_green.enabled = false
			l.visible = false
			fx.debris(carrier, 0.4)


## The flask bursting on the floor: an impact flash, a crown of splash and glass thrown up, green streaks,
## a ring to the area's edge, and + signs and sparkles rising from each healed target (Combatants).
func flask_shatter(position: Vector3, radius: float, floor_y: float, healed: Array) -> void:
	var ground := Vector3(position.x, floor_y, position.z)
	var at := ground + Vector3(0, 0.5, 0)
	_impact(at + Vector3(0, 0.4, 0), 1.4)
	for i in range(14):
		_lob("Drop", HEAL, false, at, Vector3(1, 0, 0), 180, FxLib.nr(2, 6), FxLib.nr(9, 15), 0.6, 1.1 + randf() * 0.6, true)
	for i in range(8):
		var v := _cone_direction(Vector3(1, 0, 0), 180) * (3.0 + randf() * 4.0) + Vector3(0, 6.0 + randf() * 5.0, 0)
		_fling([_mesh("GlassShard", GLASS, 0.3, 1.4 + randf() * 0.6, "Glass")], at, v, 0.6, 1.4 + randf() * 0.6, GRAVITY, false, 0.5)
	_spikes(FxLib.look_at(at, at + Vector3.UP), HEAL, 8, 60, FxLib.nr(12, 20), 1.2)
	_ring_pulse(FxLib.cf(ground + Vector3(0, 0.08, 0)), HEAL, 0.4, radius, 0.3)
	_flash(at + Vector3(0, 1, 0), HEAL, radius * 3.0, 3, 0.35)
	for root in healed:
		if root != null:
			heal_burst(root)


## + signs popping up and rising off a healed target, with sparkles.
func heal_burst(root: Combatant) -> void:
	for i in range(1, 5):
		fx.later(0.06 + (i - 1) * 0.07, func():
			if _root_gone(root):
				return
			var start := root.global_position + Vector3(randf() * 1.8 - 0.9, randf() * 1.4 - 0.2, randf() * 1.2 - 0.6)
			var plus := _toon("Plus", HEAL_TOON, 0.3)
			var born := Sched.clock()
			var conn := fx.on_frame(func(_dt): pass)
			conn.fn = func(_dt):
				var t := (Sched.clock() - born) / 0.6
				if t >= 1.0:
					conn.stop()
					_destroy_all(plus)
					return
				var s: float
				if t < 0.15:
					s = 0.3 + 1.2 * t / 0.15
				elif t < 0.25:
					s = 1.5 - 0.25 * (t - 0.15) / 0.1
				else:
					s = 1.25 * (1.0 - pow((t - 0.25) / 0.75, 2))
				var p := start + Vector3(0, 2.6 * (1.0 - pow(1.0 - t, 2)), 0)
				_place_all(plus, FxLib.look_at(p, _camera_position(p)), maxf(s, 0.01)))
	var part := fx.holder(FxLib.cf(root.global_position - Vector3(0, 2, 0)))
	part.size = Vector3(2.4, 0.2, 2.4)
	_emitter(part, {
		"Texture": FLARE, "Color": FxLib.cseq(HEAL), "Shape": "Box", "EmissionDirection": "Top",
		"Speed": FxLib.nr(4, 7), "Lifetime": FxLib.nr(0.4, 0.6), "Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-200, 200), "Size": FxLib.seq(0, 0.6, 1, 0),
	}).emit(10)
	fx.debris(part, 1.0)


# ======================================================================= Petrify end

## The stone flaking off the target: rock chips and dust.
func stone_crumble(root: Combatant, broken: bool) -> void:
	var at := root.global_position
	if broken:
		_impact(at, 1.4)
	for i in range(10 if broken else 7):
		_lob("Rock", STONE, true, at + Vector3(0, randf() * 2.0 - 1.0, 0), Vector3(1, 0, 0), 180, FxLib.nr(2, 6), FxLib.nr(4, 8), 0.55, 0.7 + randf() * 0.4)
	for i in range(1, 4):
		_poof(STONE_DUST, at + Vector3(randf() - 0.5, (i - 2) * 1.0, randf() - 0.5), 0.55, 0.9, Vector3(0, 0.8, 0))


# ======================================================================= Sanctuary
# Bubble = {Update: Callable(root: Combatant), Pop: Callable(broken: bool)}

## A yellow bubble over the shielded player: a shimmering shell under a slowly turning honeycomb, with a
## ring on the floor. It pops into being; Update follows the player; Pop bursts it.
func new_bubble(floor_y: float) -> Dictionary:
	var scale := BUBBLE_RADIUS # the templates have a 1-stud radius
	var shell := _mesh("Bubble", SHIELD, 0.15, scale, "ForceField")
	var cells := _mesh("BubbleCells", SHIELD, 0.55, scale)
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var ring := _mesh("Ring", SHIELD, 0.2)
	var carrier := fx.holder()
	var l := _light(carrier, SHIELD, 12, 1.2)
	var born := Sched.clock()
	var state := {"Popped": false, "Last": Vector3.ZERO}
	var update := func(root):
			if state.Popped or _root_gone(root):
				return
			var age := Sched.clock() - born
			# pops in past full size, then settles
			var grow := 1.0
			if age < 0.13:
				grow = 1.1 * (1.0 - pow(1.0 - age / 0.13, 2))
			elif age < 0.23:
				grow = 1.1 - 0.1 * (age - 0.13) / 0.1
			var breathe := 1.0 + 0.025 * sin(age * 4.0)
			var centre := _root_position(root) + Vector3(0, 0.3, 0)
			state.Last = centre
			carrier.cframe = FxLib.cf(centre)
			shell.size = _size("Bubble") * scale * grow * breathe
			shell.cframe = FxLib.cf(centre)
			cells.size = _size("BubbleCells") * scale * grow * breathe
			cells.cframe = FxLib.cf(centre) * FxLib.angles(0, age * 0.6, 0) * FxLib.angles(0.3, 0, 0)
			cells.transparency = 0.55 + 0.15 * sin(age * 3.0)
			var r := BUBBLE_RADIUS * 0.85 * minf(grow, 1.0)
			ring.size = Vector3(unit.x * r, unit.y * 0.5, unit.z * r)
			ring.cframe = FxLib.cf(Vector3(centre.x, floor_y + 0.07, centre.z)) * FxLib.angles(0, -age, 0)
	var pop := func(broken: bool):
			if state.Popped:
				return
			state.Popped = true
			var life := 0.15 if broken else 0.25
			for part in [shell, cells, ring]:
				fx.tween(part, life, {"size": part.size * 1.18, "transparency": 1.0}, "Quad", "Out")
				fx.debris(part, 0.3)
			fx.tween(l, life, {"brightness": 0.0}, "Quad", "Out")
			fx.debris(carrier, 0.3)
			var burst := fx.holder(FxLib.cf(state.Last))
			burst.size = Vector3.ONE * BUBBLE_RADIUS * 2.0
			_emitter(burst, {
				"Texture": FLARE, "Color": FxLib.cseq(SHIELD), "Shape": "Sphere", "ShapeStyle": "Surface",
				"Speed": FxLib.nr(5, 9), "Lifetime": FxLib.nr(0.25, 0.4), "Rotation": FxLib.nr(0, 360),
				"RotSpeed": FxLib.nr(-200, 200), "Drag": 3.0, "Size": FxLib.seq(0, 0.7, 1, 0),
			}).emit(22 if broken else 14)
			fx.debris(burst, 1.0)
			if broken:
				_flash(state.Last, SHIELD, 14, 3, 0.25)
	return {"Update": update, "Pop": pop}


# ======================================================================= Tumble

## The pop of dust where the roll starts: a ring of cartoon dust clouds, more kicked up behind her,
## pebbles and a dust ring on the floor.
func dust_pop(position: Vector3, direction: Vector3, floor_y: float) -> void:
	var dir := FxLib.flat_unit(direction)
	var ground := Vector3(position.x, floor_y, position.z)
	for i in range(1, 9):
		var a := (i / 8.0) * PI * 2.0
		var out := Vector3(cos(a), 0, sin(a))
		var size := 0.85 + randf() * 0.4
		fx.later((i % 3) * 0.02, func(): _poof(DUST, ground + Vector3(0, 0.45, 0) + out * 0.9, 0.55, size, out * 1.8 - dir * 1.2 + Vector3(0, 0.7, 0)))
	for i in range(1, 5):
		fx.later(0.02 * i, func(): _poof(DUST, ground + Vector3(0, 0.6, 0) - dir * (0.6 + i * 0.5), 0.6, 1.3 - i * 0.15, -dir * 1.2 + Vector3(0, 1, 0)))
	for i in range(6):
		_lob("Rock", DUST, true, ground + Vector3(0, 0.2, 0), -dir, 120, FxLib.nr(2, 5), FxLib.nr(3, 6), 0.45, 0.35 + randf() * 0.2)
	_ring_pulse(FxLib.cf(ground + Vector3(0, 0.07, 0)), DUST, 0.5, 3, 0.27)


## Dust streaks and small puffs following the roller for `duration`.
func roll_trail(root: Combatant, direction: Vector3, duration: float, floor_y: float) -> void:
	var dir := FxLib.flat_unit(direction)
	var carrier := fx.holder(FxLib.look_at(root.global_position, root.global_position + dir))
	carrier.size = Vector3(1.6, 1.4, 0.4)
	var streaks := _emitter(carrier, {
		"Texture": SPARK, "Color": FxLib.cseq(WHITE, DUST), "LightEmission": 0.4, "Orientation": "VelocityParallel",
		"EmissionDirection": "Back", "Shape": "Box", "Rate": 60.0, "Speed": FxLib.nr(8, 12),
		"Lifetime": FxLib.nr(0.1, 0.16), "Size": FxLib.seq(0, 1, 1, 0), "Transparency": FxLib.seq(0, 0.2, 1, 1),
	})
	var born := Sched.clock()
	var state := {"LastPuff": 0.0}
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var age := Sched.clock() - born
		if age >= duration or _root_gone(root):
			conn.stop()
			streaks.enabled = false
			fx.debris(carrier, 0.3)
			return
		carrier.cframe = FxLib.look_at(root.global_position, root.global_position + dir)
		if age - state.LastPuff >= 0.05:
			state.LastPuff = age
			_poof(DUST, Vector3(root.global_position.x, floor_y + 0.35, root.global_position.z), 0.4, 0.55, -dir * 0.8 + Vector3(0, 0.4, 0))


## The speed boost after the roll: two mint wind swooshes circling the player for `duration`.
func haste_swirl(root: Combatant, duration: float) -> void:
	var carrier := fx.holder(FxLib.cf(root.global_position))
	var swirls := []
	for k in range(1, 3):
		var made := _trail(carrier, Vector3.ZERO, Vector3.ZERO, FxLib.cseq(MINT.lerp(WHITE, 0.4), MINT), 0.22, false)
		swirls.append({"Trail": made[0], "A0": made[1], "A1": made[2], "Height": -1.4 if k == 1 else 0.2, "Direction": 1.0 if k == 1 else -1.0})
	var born := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var age := Sched.clock() - born
		if age >= duration or _root_gone(root):
			conn.stop()
			for s in swirls:
				s.Trail.enabled = false
			fx.debris(carrier, 0.3)
			return
		carrier.cframe = FxLib.cf(root.global_position)
		var fade := minf(minf(age / 0.1, 1.0), (duration - age) / 0.15)
		for s in swirls:
			var a: float = s.Direction * age * PI * 4.0
			var out := Vector3(cos(a), 0, sin(a))
			var radius := 1.5 * fade
			s.A0.position = out * radius + Vector3(0, s.Height - 0.12, 0)
			s.A1.position = out * radius + Vector3(0, s.Height + 0.12, 0)
