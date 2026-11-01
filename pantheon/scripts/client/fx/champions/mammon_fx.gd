class_name MammonFx
extends RefCounted
## Mammon's kit in the Myth toon style (vfx/MammonToon: README.md has each ability frame by frame, sheets/
## the reference renders). Port of MammonFx.module.lua, built from the MamFx_ library (MammonToonMeshes)
## and the ring borrowed from LioraFx_. Style rules: hard colour bands, no gradients (band meshes; B3 and
## white glow in Neon, the colour bands are Neon at 0.1-0.2 transparency, anything dark is SmoothPlastic);
## oil black behind the gold; white flashes smaller than a body; nothing pops off (every piece fades out
## over the last third of its life, motion eases out); statuses tint the target's own body (fx.set_glow).
##
## The router hands every combat event to handle() first, which returns true for the events it draws in
## place of the generic effects.
##   Gilded Rend (LMB)        ConeStrike: the crescent (stages S0..S3, alternating sides) over its oil-black
##                            backing, sparks off the rim; on each hit a small pop, a gold ring, sparks, coins.
##   Alchemist's Gamble (RMB) ToggleStarted: the picker plate over his head, the selector hopping. GambleThrown:
##                            it lands on the pick, which flashes, and the flask is lobbed. GambleLanded: crimson
##                            blast puffs and a scorch, a mint poison cloud, or frost and an ice patch.
##   Coin Rush (SPACE)        Dash: oil splat, gold ring, a gold-white smear, outlined afterimages, streaks, coins.
##   Midas Hoard (Q)          StatueStarted: gold climbs him onto a gold pedestal; heal rings and coins spiral in.
##                            StatueBurst: a body-sized flash, gold puffs, two rings, shards, coins, drips.
##   Black Tithe (E)          OilThrown / OilPoolCreated / OilPoolEnded; Oiled targets go black with a violet edge.
##   Gilded Pyre (R)          CastStarted: fire in his hands, the blast's ring fills. AreaImpact: a ring of flame
##                            cards racing out over an ember line, torn smoke, a scorch. Ignited: a burning column.
## Everything runs on this module's own effect clock (time_scale, advance, hit-stop).

## Draw the kit with the Blender exports (res://assets/vfx/mammon_*, played by ToonEffect: see "the Blender
## exports" below) and give Mammon his Blender body (Combatant._toon_body). false: the Roblox-mesh port.
const USE_TOON := true
const PREFIX := "MamFx_"
const RING_PREFIX := "LioraFx_"

# The anime layer's sprites (white; tinted by each emitter), shared with MarenFx.
const SPARKLE := "rbxassetid://139504827476109" # four-point star
const SOFT := "rbxassetid://111795129603891" # soft round glow
const STREAK := "rbxassetid://139144218791860" # speed line, long along its width
const STREAK_SQUASH := -2.0
const STREAK_LENGTH := 4.8
const SHOCK := "rbxassetid://134389549587360" # shockwave ring
const TRAIL := "rbxassetid://79626073838039" # trail strip

const UP := Vector3.UP
const GRAVITY := 22.0
const NEON := "Neon"
const LIT := "SmoothPlastic"
# The Blender kit's stand-in is 2.5 studs tall; a character about 5.
const SCALE := 2.0

# ======================================================================= MammonToonMeshes (offsets + colours)
# O = where each mesh's bounding-box centre sits in its model (Roblox axes, -Z forward, studs). SlashS0..S3:
# the LMB crescent at four moments of the swing, model origin = Mammon's feet. The rest are centred.
const K := {
	"Slash": [[115, 82, 9], [255, 218, 98], [255, 248, 216], [255, 255, 250]], # B0..B3
	"SlashInk": [12, 8, 20], "SlashInkRim": [173, 110, 226],
	"Flame": [[180, 75, 15], [255, 190, 70], [255, 246, 215]], "FlameInk": [12, 8, 14], # B0 red-orange, B1 orange, B2 core
	"Gold": [[180, 128, 22], [255, 218, 98], [255, 248, 216]], "Coin": [255, 218, 98],
	"Oil": [12, 10, 18], "OilSheen": [[150, 80, 196], [57, 173, 166], [245, 206, 107]],
	"Potion": {"Explosion": [255, 145, 100], "Poison": [170, 255, 150], "Slow": [170, 226, 255]},
	"PoisonPuff": [[16, 90, 60], [170, 240, 180], [232, 255, 205]], "FrostPuff": [[160, 220, 255], [242, 250, 255]],
	"BlastPuff": [[200, 10, 25], [255, 145, 95], [255, 226, 170]], "Ink": [12, 8, 4],
}
const OFFSETS := {
	"SlashS0B1": [-1.71, 1.254, -1.134], "SlashS0B2": [-1.351, 1.258, -1.842], "SlashS0B3": [-1.497, 1.262, -2.079],
	"SlashS0Ink": [-1.621, 1.22, -1.737],
	"SlashS1B0": [-2.242, 1.25, -1.512], "SlashS1B1": [-0.874, 1.254, -2.194], "SlashS1B2": [0.137, 1.258, -2.05],
	"SlashS1B3": [0.541, 1.262, -2.353], "SlashS1Ink": [-0.544, 1.22, -1.952],
	"SlashS2B0": [-0.397, 1.25, -2.605], "SlashS2B1": [0.856, 1.254, -1.743], "SlashS2B2": [1.922, 1.258, -1.609],
	"SlashS2B3": [1.938, 1.262, -1.601], "SlashS2Ink": [0.557, 1.22, -1.924],
	"SlashS3B0": [1.67, 1.25, -2.136], "SlashS3B1": [2.043, 1.254, -1.541], "SlashS3B2": [2.573, 1.258, -1.067],
	"SlashS3Ink": [1.742, 1.22, -1.808],
	"FlaskGlass": [0, 0.3, 0], "FlaskInk": [0, 0.313, 0], "FlaskLiquid": [0, 0.21, 0], "FlaskCap": [0, 0, 0],
	"Puff": [0.014, 0.014, 0.012], "PuffInk": [0.014, 0.014, 0.012],
	"Glob": [-0.009, 0.002, 0.045], "GlobInk": [-0.009, 0.002, 0.046],
	"Coin": [0, 0, 0], "CoinInk": [0, 0, 0],
	"Crystal": [-0.019, 0.5, 0], "CrystalInk": [-0.02, 0.503, 0],
	"Pedestal": [0.004, 0.08, -0.034], "PedestalInk": [0.003, 0.08, -0.034],
	"Puddle": [0.044, 0, 0.1], "PuddleRim": [0.046, 0, 0.106],
	"FlameInk": [0, 0.53, -0.03], "FlameB0": [0, 0.5, 0], "FlameB1": [0, 0.38, 0.01], "FlameB2": [0, 0.24, 0.02],
	"Spark": [0, 0, 0], "Shard": [0.015, 0.06, 0],
	"Ring": [0, 0, 0], # LioraMeshes.Ring.O
}

# ======================================================================= colour
# Neon brightens what it is given steeply (FxPart.NEON_CURVE, as in Roblox), so Neon colours go through its
# inverse (at 0.86 of the Blender colour, as for Maren) to render as the Blender kit's.
static func _rgb(c: Array) -> Color:
	return Color8(int(c[0]), int(c[1]), int(c[2]))


static func _neon_channel(v: float) -> float:
	v *= 0.86
	var curve: Array = FxPart.NEON_CURVE
	for i in range(1, curve.size()):
		var a: Array = curve[i - 1]
		var b: Array = curve[i]
		if v <= b[1]:
			return a[0] + (b[0] - a[0]) * (v - a[1]) / maxf(b[1] - a[1], 1)
	return 160.0


static func _neon(c: Array) -> Color:
	return Color8(int(round(_neon_channel(c[0]))), int(round(_neon_channel(c[1]))), int(round(_neon_channel(c[2]))))


const WHITE := Color(1, 1, 1)
const VIOLET := [173, 110, 226]
const EMBER := Color(1.0, 150.0 / 255.0, 60.0 / 255.0)
const DUST := Color(150.0 / 255.0, 128.0 / 255.0, 104.0 / 255.0)
const SMOKE := Color(46.0 / 255.0, 38.0 / 255.0, 40.0 / 255.0)
# the picker's flask icons (muted, as on the plate in sheet_gambleui.png)
const POTION_UI := {
	"Explosion": Color(205.0 / 255.0, 92.0 / 255.0, 70.0 / 255.0),
	"Poison": Color(96.0 / 255.0, 165.0 / 255.0, 110.0 / 255.0),
	"Slow": Color(105.0 / 255.0, 150.0 / 255.0, 195.0 / 255.0),
}
const ORDER := ["Explosion", "Poison", "Slow"]
const STATUE_GOLD := Color(1.0, 184.0 / 255.0, 36.0 / 255.0)
const PYRE_EDGE := Color(105.0 / 255.0, 34.0 / 255.0, 12.0 / 255.0)

var INK: Color
var SLASH_INK: Color
var GOLD_DARK: Array
var GOLD: Array
var GOLD_LIGHT: Array
var GOLD_SPRITE: Color
var OIL: Color
var FLOOR_Y := 0.0
var SLASH_BANDS: Array
var FLAME_BANDS: Array
var PYRE_BANDS: Array
var FIRE_COLOR: Array

var fx: FxWorld
## False when some meshes could not be loaded; the router then keeps the generic effects.
var ready := false
## The effect clock's speed: 0 freezes every effect (advance() then steps it).
var time_scale := 1.0

# ======================================================================= time
# Every effect runs on this clock (it holds still during hit-stop).
var _clock := 0.0
var _hold := 0.0
var _timers: Array = [] # [{At, Fn}]
var _pieces: Array = [] # [{Parts, Base, Born, Life, Fade, Fn}]

var _glow_tokens: Dictionary = {} # cid -> {key: token}
var _swing_side: Dictionary = {} # cid -> 1 | -1
var _pickers: Dictionary = {} # cid -> Picker {Gui, Plate, Slots, Selector, Token}
var _picker_token := 0
var _statues: Dictionary = {} # cid -> Statue
var _pools: Dictionary = {} # pool id -> Pool
var _oiled: Dictionary = {} # cid -> {Swirl, Token}
var _oil_token := 0
static var _outline_shader: Shader
static var _gold_material: StandardMaterial3D


func init(world: FxWorld) -> void:
	fx = world
	FLOOR_Y = Config.ARENA.FloorY
	INK = _rgb(K.Ink)
	SLASH_INK = _rgb(K.SlashInk)
	GOLD_DARK = K.Gold[0]
	GOLD = K.Gold[1]
	GOLD_LIGHT = K.Gold[2]
	GOLD_SPRITE = _rgb(GOLD)
	OIL = _rgb(K.Oil)
	SLASH_BANDS = [
		{"Color": _rgb(K.Slash[0]), "Material": LIT, "Transparency": 0.0},
		{"Color": _neon(K.Slash[1]), "Material": NEON, "Transparency": 0.15},
		{"Color": _neon(K.Slash[2]), "Material": NEON, "Transparency": 0.1},
		{"Color": _neon(K.Slash[3]), "Material": NEON, "Transparency": 0.0},
	]
	# A flame card (red, orange, yellow core over its dark edge). The bands are opaque: any see-through lets
	# the dark edge behind them muddy them brown. The outer band is a step brighter than the Blender colour.
	FLAME_BANDS = [
		{"Name": "FlameB0", "Color": _neon([225, 115, 28]), "Transparency": 0.0},
		{"Name": "FlameB1", "Color": _neon(K.Flame[1]), "Transparency": 0.0},
		{"Name": "FlameB2", "Color": _neon(K.Flame[2]), "Transparency": 0.0},
	]
	# The pyre's flames as on its sheet: yellow-white tufts over an orange base.
	PYRE_BANDS = [
		{"Name": "FlameB0", "Color": _neon([245, 150, 40]), "Transparency": 0.0},
		{"Name": "FlameB1", "Color": _neon([255, 218, 90]), "Transparency": 0.0},
		{"Name": "FlameB2", "Color": _neon([255, 250, 232]), "Transparency": 0.0},
	]
	# Flame sprites: born white-hot, burning yellow to orange to a dark red as they rise and shrink.
	FIRE_COLOR = FxLib.cseq_points([
		[0.0, Color8(255, 246, 210)], [0.25, Color8(255, 200, 70)], [0.6, Color8(245, 100, 30)], [1.0, Color8(130, 30, 12)],
	])
	var own := FxLib.load_library(PREFIX, OFFSETS.keys().filter(func(n): return n != "Ring"))
	var ring := FxLib.load_library(RING_PREFIX, ["Ring"])
	ready = (own and ring) or USE_TOON
	if USE_TOON and not PlutusFx.USE_TOON:
		ToonEffect.prewarm_load() # (PlutusFx loads and warms every exported effect, these included)
	# The effect clock: timers and pieces advance each frame by the frame time * time_scale.
	fx.on_frame(func(dt):
		if time_scale > 0.0:
			_step(dt * time_scale)
		if USE_TOON:
			_warm_toon()
			_step_toon())


func _now() -> float:
	return _clock


func _later(seconds: float, fn: Callable) -> void:
	_timers.append({"At": _clock + seconds, "Fn": fn})


func _expire(node: Node, seconds: float) -> void:
	_later(seconds, func():
		if is_instance_valid(node):
			node.queue_free())


## Runs fn(t) every frame for `duration` seconds of the effect clock (t from 0 to 1), then done().
func _animate(duration: float, fn: Callable, done := Callable()) -> void:
	var born := _now()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := minf((_now() - born) / duration, 1.0)
		fn.call(t)
		if t >= 1.0:
			conn.stop()
			if done.is_valid():
				done.call()


static func _expo_out(t: float) -> float:
	return 1.0 if t >= 1.0 else 1.0 - pow(2.0, -10.0 * t)


static func _back_out(t: float) -> float:
	var c := 1.70158
	return 1.0 + (c + 1.0) * pow(t - 1.0, 3) + c * pow(t - 1.0, 2)


static func _rand(lo: float, hi: float) -> float:
	return lo + randf() * (hi - lo)


func _step(dt: float) -> void:
	if _hold > 0.0:
		_hold -= dt
		return
	_clock += dt
	var i := 0
	while i < _timers.size():
		var timer: Dictionary = _timers[i]
		if _clock >= timer.At:
			_timers.remove_at(i)
			timer.Fn.call()
		else:
			i += 1
	_step_pieces()


## Steps the effect clock by `seconds` in 1/60 s steps (for inspecting frozen effects).
func advance(seconds: float) -> void:
	for i in range(maxi(roundi(seconds * 60.0), 1)):
		_step(1.0 / 60.0)


# ======================================================================= meshes

func _template_size(mesh_name: String) -> Vector3:
	return FxLib.template(RING_PREFIX if mesh_name == "Ring" else PREFIX, mesh_name).get("Size", Vector3.ONE)


func _has_template(mesh_name: String) -> bool:
	return not FxLib.template(PREFIX, mesh_name).is_empty()


func _mesh(mesh_name: String, color: Color, transparency: float, material := LIT) -> FxPart:
	var part := fx.mesh(RING_PREFIX if mesh_name == "Ring" else PREFIX, mesh_name)
	part.double_sided = true # MeshLibrary clones are double-sided; ink() turns it off
	part.color = color
	part.transparency = transparency
	part.material = material
	return part


## The ink outline hull of a mesh: single-sided, so only its rim shows round the body.
func _ink(mesh_name: String, color = null) -> FxPart:
	var part := _mesh(mesh_name + "Ink", color if color != null else INK, 0.0, LIT)
	part.double_sided = false
	return part


## A lit toon piece and its outline.
func _toon(mesh_name: String, color: Color, material := LIT, transparency := 0.0) -> Array:
	return [_mesh(mesh_name, color, transparency, material), _ink(mesh_name)]


## Puts parts at `frame` (their model origin), honouring each mesh's offset, scaled (and stretched per
## axis) about that origin.
func _place(parts: Array, frame: Transform3D, scale: float, stretch := Vector3.ONE) -> void:
	var s := stretch
	for p in parts:
		if not is_instance_valid(p):
			continue
		var o: Array = OFFSETS.get(p.mesh_name, [0, 0, 0])
		p.size = p.template_size * scale * s.abs() # (a negative stretch only mirrors the offsets)
		p.cframe = frame * FxLib.cfxyz(o[0] * scale * s.x, o[1] * scale * s.y, o[2] * scale * s.z)


static func _destroy_all(parts: Array) -> void:
	for p in parts:
		if is_instance_valid(p):
			p.queue_free()


## A plain part that touches nothing (dashes of a ring, slabs, crack lines).
func _plain_part(color: Color, material: String) -> FxPart:
	var part := fx.part("Block", Vector3.ONE)
	part.name = "MammonFx"
	part.color = color
	part.material = material
	return part


func _holder(frame: Transform3D) -> FxPart:
	var part := fx.holder(frame)
	part.name = "MammonFx"
	return part


static func _flat(direction: Vector3) -> Vector3:
	return FxLib.flat_unit(direction)


static func _around() -> Vector3:
	var a := randf() * TAU
	return Vector3(cos(a), 0, sin(a))


func _ground(position: Vector3, lift := 0.0) -> Vector3:
	return Vector3(position.x, FLOOR_Y + lift, position.z)


func _camera_position(fallback: Vector3) -> Vector3:
	var camera := fx.camera()
	return camera.global_position if camera else fallback + Vector3(0, 40, 25)


## A frame at `at` whose +Z faces the camera, kept upright: for the flat cards (flames, shards).
func _facing_camera(at: Vector3) -> Transform3D:
	var to_camera := (_camera_position(at) - at).normalized()
	return FxLib.look_at(at, at - to_camera, UP)


static func _valid(c) -> bool:
	return c != null and is_instance_valid(c) and not c.removed


static func _alive(c) -> bool:
	return _valid(c) and c.health() > 0.0


func _cids(list) -> Array:
	var out := []
	for cid in (list if list != null else []):
		var c := fx.combatant(cid)
		if c != null:
			out.append(c)
	return out


# ======================================================================= pieces
# Every solid piece runs through here: fn(t, age) gives [frame, scale, stretch?] each frame, and it fades
# out (its transparency to 1) over the last `fade` of its life, then is removed.

func _run(parts: Array, life: float, fade: float, fn: Callable) -> Dictionary:
	var base := []
	for p in parts:
		base.append(p.transparency)
	var piece := {"Parts": parts, "Base": base, "Born": _now(), "Life": life, "Fade": fade, "Fn": fn}
	_pieces.append(piece)
	_apply_piece(piece, fn.call(0.0, 0.0))
	return piece


func _apply_piece(piece: Dictionary, result: Array) -> void:
	var stretch: Vector3 = result[2] if result.size() > 2 else Vector3.ONE
	_place(piece.Parts, result[0], maxf(result[1], 0.01), stretch)


func _step_pieces() -> void:
	for i in range(_pieces.size() - 1, -1, -1):
		var piece: Dictionary = _pieces[i]
		var age: float = _clock - piece.Born
		var t: float = age / piece.Life
		if t >= 1.0 or not is_instance_valid(piece.Parts[0]) or piece.Parts[0].is_queued_for_deletion():
			_destroy_all(piece.Parts)
			_pieces.remove_at(i)
		else:
			_apply_piece(piece, piece.Fn.call(t, age))
			var fade_from: float = 1.0 - piece.Fade
			if t > fade_from:
				var u: float = (t - fade_from) / piece.Fade
				for k in range(piece.Parts.size()):
					var p = piece.Parts[k]
					if is_instance_valid(p):
						p.transparency = piece.Base[k] + (1.0 - piece.Base[k]) * u


## Thrown under gravity, tumbling (or pointing along its flight), settling on the floor.
func _fling(parts: Array, from: Vector3, velocity: Vector3, life: float, scale: float, gravity := GRAVITY, align := false) -> void:
	var st := {"Position": from, "V": velocity, "Last": 0.0, "Spin": Vector3(_rand(-9, 9), _rand(-9, 9), _rand(-9, 9))}
	var turn := FxLib.angles(0, randf() * TAU, 0)
	var floor_y := FLOOR_Y + 0.08
	_run(parts, life, 0.35, func(t: float, age: float):
		var dt: float = age - st.Last
		st.Last = age
		st.V -= UP * gravity * dt
		st.V *= maxf(1.0 - 0.7 * dt, 0.0)
		st.Position += st.V * dt
		if gravity > 0.0 and st.Position.y < floor_y:
			st.Position = Vector3(st.Position.x, floor_y, st.Position.z)
			st.V = Vector3(st.V.x * 0.35, 0, st.V.z * 0.35)
			st.Spin *= 0.8
		var grow: float = 0.5 + 0.5 * t / 0.12 if t < 0.12 else 1.0
		var frame: Transform3D
		if align and st.V.length() > 0.5:
			frame = FxLib.look_at(st.Position, st.Position + st.V)
		else:
			frame = FxLib.cf(st.Position) * turn * FxLib.angles(st.Spin.x * age, st.Spin.y * age, st.Spin.z * age)
		return [frame, scale * grow])


## A toon puff hurled from `from` to `to` (exponential ease out), popping in past full size (Back Out),
## drifting on and shrinking away at the end.
func _puff(color: Color, from: Vector3, to: Vector3, life: float, size: float, drift := Vector3.ZERO, material := LIT) -> void:
	var parts := _toon("Puff", color, material)
	var spin := FxLib.angles(_rand(-0.5, 0.5), randf() * TAU, _rand(-0.5, 0.5))
	_run(parts, life, 0.35, func(t: float, _age: float):
		var at: Vector3 = from.lerp(to, _expo_out(minf(t / 0.4, 1.0))) + drift * t
		var s: float
		if t < 0.25:
			s = _back_out(t / 0.25)
		elif t < 0.7:
			s = 1.0
		else:
			s = 1.0 - 0.6 * (t - 0.7) / 0.3
		return [FxLib.cf(at) * spin * FxLib.angles(0, t * 0.8, 0), size * s])


func _coin(from: Vector3, velocity: Vector3, life := -1.0) -> void:
	_fling(_toon("Coin", _rgb(K.Coin)), from, velocity, life if life > 0.0 else _rand(0.8, 1.1), _rand(0.2, 0.28))


func _coins(at: Vector3, count: int, speed: float, up: float) -> void:
	for i in range(count):
		_coin(at, _around() * _rand(speed * 0.4, speed) + UP * _rand(up * 0.6, up))


## Gold, glass or ice shards (the flat Shard card), flung out spinning.
func _shards(at: Vector3, count: int, color: Color, material: String, transparency: float, speed: float, size: float) -> void:
	for i in range(count):
		var part := _mesh("Shard", color, transparency, material)
		_fling([part], at, _around() * _rand(speed * 0.4, speed) + UP * _rand(3, 8), _rand(0.45, 0.7), size * _rand(0.7, 1.2))


## The scale that makes the borrowed Ring (a torus) 1 stud in radius; stretch it by (r, thickness, r).
func _ring_unit() -> float:
	return 2.0 / _template_size("Ring").x


## A ring (torus) growing from r0 to r1 studs, thinning and fading; frame's Y axis is the ring's axis.
func _ring(frame: Transform3D, color: Color, r0: float, r1: float, life: float, thick := 1.0) -> void:
	var part := _mesh("Ring", color, 0.05, NEON)
	var unit := _ring_unit()
	_run([part], life, 0.5, func(t: float, _age: float):
		var r := r0 + (r1 - r0) * _expo_out(t)
		return [frame, unit, Vector3(r, thick * (1.0 - 0.6 * t), r)])


## A ring lying on the floor at `at`.
func _floor_ring(at: Vector3, color: Color, r0: float, r1: float, life: float, thick := 1.0) -> void:
	_ring(FxLib.cf(_ground(at, 0.08)), color, r0, r1, life, thick)


## A ring standing up facing the camera at `at`.
func _face_ring(at: Vector3, color: Color, r0: float, r1: float, life: float) -> void:
	_ring(FxLib.look_at(at, _camera_position(at)) * FxLib.angles(deg_to_rad(90), 0, 0), color, r0, r1, life, 0.6)


# ======================================================================= the sprite layer

func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.6, "Rate": 0.0, "Rotation": FxLib.nr(0)}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


## Four-point star sparks thrown out of `at`, slowing, twinkling out.
func _sparks(at: Vector3, count: int, speed: float, size: float, color = null) -> void:
	var part := _holder(FxLib.cf(at))
	_emitter(part, {
		"Texture": SPARKLE,
		"Color": FxLib.cseq(WHITE, color if color != null else GOLD_SPRITE),
		"Lifetime": FxLib.nr(0.3, 0.55),
		"Speed": FxLib.nr(speed * 0.35, speed),
		"SpreadAngle": Vector2(180, 180),
		"Drag": 4.0,
		"Acceleration": Vector3(0, -8, 0),
		"Size": FxLib.seq(0, size * 0.4, 0.15, size, 1, 0),
	}).emit(count)
	_expire(part, 1.0)


## A soft glowing pop at `at`, `size` studs across (white pops stay smaller than a body).
func _pop(at: Vector3, size: float, life: float, color = null) -> void:
	var part := _holder(FxLib.cf(at))
	_emitter(part, {
		"Texture": SOFT,
		"Color": FxLib.cseq(color if color != null else WHITE),
		"Lifetime": FxLib.nr(life),
		"Speed": FxLib.nr(0),
		"Size": FxLib.seq(0, size * 0.4, 0.25, size * 0.5, 1, size * 0.55),
		"Transparency": FxLib.seq(0, 0, 0.4, 0.2, 1, 1),
	}).emit(1)
	_expire(part, life + 0.1)


## A shockwave racing out along the floor to `radius`.
func _shockwave(at: Vector3, radius: float, life: float, color: Color) -> void:
	var part := _holder(FxLib.cf(_ground(at, 0.1)))
	_emitter(part, {
		"Texture": SHOCK,
		"Color": FxLib.cseq(WHITE, color),
		"Brightness": 2.5,
		"Orientation": "VelocityPerpendicular",
		"EmissionDirection": "Top",
		"Speed": FxLib.nr(0.01),
		"Lifetime": FxLib.nr(life),
		"Size": FxLib.seq(0, radius * 0.15, 0.35, radius * 1.05, 1, radius * 1.25),
		"Transparency": FxLib.seq(0, 0, 0.5, 0.2, 1, 1),
	}).emit(1)
	_expire(part, life + 0.1)


## Speed streaks flying along `direction` from `count` points spread across `width` round `at`.
func _streaks(at: Vector3, direction: Vector3, count: int, width: float, length: float, color = null) -> void:
	var d := _flat(direction)
	var across := d.cross(UP)
	for i in range(count):
		var from := at + across * _rand(-width, width) + UP * _rand(0.6, 3.6)
		var part := _holder(FxLib.look_at(from, from + d))
		_emitter(part, {
			"Texture": STREAK,
			"Color": FxLib.cseq(WHITE, color if color != null else GOLD_SPRITE),
			"Orientation": "VelocityParallel",
			"EmissionDirection": "Front",
			"Speed": FxLib.nr(18, 26),
			"Lifetime": FxLib.nr(0.14, 0.22),
			"Drag": 3.0,
			"Squash": STREAK_SQUASH,
			"Size": FxLib.seq(0, length / STREAK_LENGTH * 0.5, 0.2, length / STREAK_LENGTH, 1, 0),
		}).emit(1)
		_expire(part, 0.6)


## A steady emitter on an attachment riding with `root` for `duration` (bubbles, drips, motes, ash).
func _riding(root: Combatant, offset: Vector3, duration: float, props: Dictionary) -> FxEmitter:
	var attachment := Node3D.new()
	attachment.name = "MammonFxAttachment"
	attachment.position = offset
	root.add_child(attachment)
	var e := _emitter(attachment, props)
	_later(duration, func():
		if is_instance_valid(e):
			e.enabled = false)
	_expire(attachment, duration + 1.5)
	return e


## Flame sprites; `size` is their width in studs, `rate` a second; extra props override.
## (Luau: LightEmission 0.85, Brightness 2. FxEmitter draws >= 0.5 fully additive in HDR, so the pyre's
## hundreds of overlapping flames summed to a white mass under the glow; blended, each stays a flame.)
func _fire_props(rate: float, size: float, extra := {}) -> Dictionary:
	var props := {
		"Texture": SOFT,
		"Color": FIRE_COLOR,
		"LightEmission": 0.3,
		"Brightness": 1.25,
		"Rate": rate,
		"Lifetime": FxLib.nr(0.3, 0.55),
		"Speed": FxLib.nr(2, 5),
		"SpreadAngle": Vector2(18, 18),
		"EmissionDirection": "Top",
		"Acceleration": Vector3(0, 7, 0),
		"Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-90, 90),
		"Size": FxLib.seq(0, size * 0.55, 0.3, size, 1, size * 0.15),
		"Transparency": FxLib.seq(0, 0.15, 0.6, 0.35, 1, 1),
	}
	for key in extra:
		props[key] = extra[key]
	return props


## Embers: little orange sparks streaming up off a fire.
func _ember_props(rate: float, extra := {}) -> Dictionary:
	var props := {
		"Texture": SPARKLE,
		"Color": FxLib.cseq(Color8(255, 236, 160), EMBER),
		"Rate": rate,
		"Lifetime": FxLib.nr(0.5, 0.9),
		"Speed": FxLib.nr(4, 9),
		"SpreadAngle": Vector2(30, 30),
		"EmissionDirection": "Top",
		"Acceleration": Vector3(0, 4, 0),
		"Drag": 1.5,
		"Size": FxLib.seq(0, 0.22, 1, 0),
	}
	for key in extra:
		props[key] = extra[key]
	return props


## Fire burning over a patch of floor for `life`: flames over a disc of `radius`, embers rising.
func _fire_disc(at: Vector3, radius: float, life: float, rate: float) -> void:
	var part := _holder(FxLib.cf(_ground(at, 0.2)))
	part.size = Vector3(radius * 2, 0.2, radius * 2)
	var flames := _emitter(part, _fire_props(rate, 1.3, {"Shape": "Disc", "ShapeStyle": "Volume"}))
	var embers := _emitter(part, _ember_props(rate * 0.3, {"Shape": "Disc"}))
	_later(life, func():
		if is_instance_valid(flames):
			flames.enabled = false
			embers.enabled = false)
	_expire(part, life + 1.2)


# ======================================================================= punch

func _hit_stop(seconds: float) -> void:
	_hold = maxf(_hold, seconds)


func _shake(at: Vector3, strength: float, life: float) -> void:
	fx.shake(at, strength, life)


# ======================================================================= body glows and afterimages

## Tints `c`'s body for `duration` (a newer glow with the same key takes over its timer).
func _glow(c: Combatant, key: String, fill: Color, fill_transparency: float, outline: Color, duration: float) -> void:
	if not _valid(c):
		return
	var tokens: Dictionary = _glow_tokens.get(c.cid, {})
	_glow_tokens[c.cid] = tokens
	var token: int = tokens.get(key, 0) + 1
	tokens[key] = token
	fx.set_glow(c, key, fill, fill_transparency, outline)
	_later(duration, func():
		if tokens.get(key) == token and is_instance_valid(c):
			fx.set_glow(c, key, null))


func _unglow(c: Combatant, key: String) -> void:
	if not _valid(c):
		return
	var tokens = _glow_tokens.get(c.cid)
	if tokens != null:
		tokens[key] = tokens.get(key, 0) + 1
	fx.set_glow(c, key, null)


## A ghost of `c` left where it stands: a faint fill and a bright outline in `color`, fading over its
## second half. (fx.afterimage gives the fill; the outline hull is added here, as the Luau's Highlight.)
func _afterimage(c: Combatant, color: Color, life: float) -> void:
	if not _valid(c):
		return
	var ghost := fx.afterimage(c, color, life, 0.82)
	if ghost == null:
		return
	if _outline_shader == null:
		_outline_shader = Shader.new()
		_outline_shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, cull_front, depth_draw_never;
uniform vec4 outline : source_color;
uniform float grow = 0.07;
void vertex() { VERTEX += NORMAL * grow; }
void fragment() { ALBEDO = outline.rgb; ALPHA = outline.a; }
"""
	var edge := ShaderMaterial.new()
	edge.shader = _outline_shader
	# drawn after the fill (else the transparent pass may draw the hull first and the whole body shows
	# its colour through the faint fill)
	edge.render_priority = 1
	var edge_color := color.lerp(WHITE, 0.35)
	edge.set_shader_parameter("outline", Color(edge_color, 1.0))
	for copy in ghost.get_children():
		if copy is MeshInstance3D and copy.material_override:
			# the faint fill writes depth, so only the hull's rim shows round it (as a Highlight's outline)
			copy.material_override.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
			copy.material_override.next_pass = edge
	_animate(life, func(t: float):
		var fade := (t - 0.5) / 0.5 if t > 0.5 else 0.0
		edge.set_shader_parameter("outline", Color(edge_color, 1.0 - fade)))


# ======================================================================= Gilded Rend (LMB)
const SLASH_Y := 1.25 # the crescent's height above his feet in the kit
const SLASH_SIZE := 1.2 # the crescent drawn 1.2x the kit's
const STAGE_TIME := 1.0 / 54.0 # each stage shows a little over half a frame of the 30 fps reference
# The violet sheen along its back edge: a copy of the backing a little wider and just below it.
const RIM_STRETCH := Vector3(1.05, 0.98, 1.05)


## A stage's parts (the backing and its bands), and its violet rim.
func _slash_stage(stage: int) -> Array:
	var parts := []
	var rim := _mesh("SlashS%dInk" % stage, _neon(VIOLET), 0.2, NEON)
	parts.append(_mesh("SlashS%dInk" % stage, SLASH_INK, 0.0, LIT))
	for band in range(4):
		var band_name := "SlashS%dB%d" % [stage, band]
		if _has_template(band_name):
			var look: Dictionary = SLASH_BANDS[band]
			parts.append(_mesh(band_name, look.Color, look.Transparency, look.Material))
	return [parts, rim]


func _hit_spark(at: Vector3) -> void:
	_pop(at, 2.2, 0.14)
	_face_ring(at, _neon(GOLD), 0.3, 1.5, 0.22)
	_sparks(at, 6, 12, 0.55)
	_coins(at, 3, 4, 7)


func _rend_dash(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	if caster == null:
		return
	var from: Vector3 = data.From
	var d := _flat(data.To - from)
	_afterimage(caster, _rgb(GOLD), 0.15)
	_streaks(from - d * 0.5, d, 3, 0.8, 2.4)
	_puff(DUST, _ground(from, 0.3), _ground(from, 0.5) - d * 0.8, 0.35, 0.35, UP * 0.4)


func _rend_slash(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	if caster == null:
		return
	var root := caster
	var side: int = -_swing_side.get(caster.cid, -1)
	_swing_side[caster.cid] = side
	var d := _flat(data.Direction)
	# the crescent's drawn size is fixed (the cleave's hitbox reaches a little past it)
	var scale := SCALE * SLASH_SIZE
	var last := {"Feet": _ground(root.global_position)}
	# locked to him: every frame it is placed at his feet, facing the swing's direction
	var frame := func() -> Transform3D:
		if is_instance_valid(root):
			last.Feet = _ground(root.global_position)
		var feet: Vector3 = last.Feet
		var f := FxLib.look_at(feet, feet + d)
		if side < 0:
			# the return swing: the flat crescent turned over about his forward axis (a mirror). The Luau
			# turned it about the crescent's height, which also turns its stacked layers over and puts the
			# ink backing on top of the bands; here it turns about the feet and `flip` (y -1) mirrors the
			# layer offsets back, so the bands stay on top at the same height.
			f = f * FxLib.angles(0, 0, PI)
		return f
	var flip := Vector3(1, -1 if side < 0 else 1, 1)
	for stage in range(4):
		_later(stage * STAGE_TIME, func():
			var made := _slash_stage(stage)
			var parts: Array = made[0]
			var rim: FxPart = made[1]
			# stages 0-2 show for one step each; the last lingers and fades
			var life := STAGE_TIME if stage < 3 else STAGE_TIME * 5.6
			var fade := 0.01 if stage < 3 else 1.0
			_run(parts, life, fade, func(t: float, _age: float):
				return [frame.call(), scale * (1.0 + (0.04 * t if stage == 3 else 0.0)), flip])
			_run([rim], life, fade, func(t: float, _age: float):
				return [frame.call(), scale * (1.0 + (0.04 * t if stage == 3 else 0.0)), RIM_STRETCH * flip]))
	# sparks flung off the rim along the swing (in the crescent's own frame, so they follow its side)
	for i in range(9):
		var a := 1.5 - 3.0 * i / 8.0
		var r := 2.7 * scale
		var point := Vector3(-sin(a) * r, SLASH_Y * scale, -(cos(a) * r + 0.3 * scale))
		_later(i / 8.0 * 3.0 * STAGE_TIME, func():
			_sparks(frame.call() * (point * flip), 1, 8, 0.45))
	for target in _cids(data.get("Hits")):
		_hit_spark(target.global_position + UP * 0.4 - d * 0.6)


# ======================================================================= Alchemist's Gamble (RMB)
# The BillboardGui plate is a SubViewport of Controls shown on a billboarded Sprite3D, GUI_PX pixels a stud.
const GUI_PX := 100.0
const GUI_SIZE := Vector2(4.4, 1.5) # studs
const GUI_STROKE := 2.2 # Roblox stroke pixels -> plate pixels (the plate is a few hundred pixels on screen there)


func _ui_box(parent: Node, centre: Vector2, size: Vector2, bg: Color, radius: float, border: Color, border_width: float) -> Panel:
	var panel := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_corner_radius_all(int(radius))
	style.border_color = border
	style.set_border_width_all(int(round(border_width)))
	style.anti_aliasing = true
	style.corner_detail = 12
	panel.add_theme_stylebox_override("panel", style)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size = size
	panel.pivot_offset = size / 2.0
	panel.position = centre - size / 2.0
	panel.set_meta("style", style)
	parent.add_child(panel)
	return panel


static func _ui_centre(panel: Control, centre: Vector2) -> void:
	panel.position = centre - panel.size / 2.0


func _slot_position(i: int) -> Vector2:
	var px := GUI_SIZE * GUI_PX
	return Vector2((0.2 + i * 0.3) * px.x, 0.5 * px.y)


func _highlight_slot(picker: Dictionary, index: int) -> void:
	var px := GUI_SIZE * GUI_PX
	for i in range(picker.Slots.size()):
		var slot: Dictionary = picker.Slots[i]
		var lit := i == index
		slot.Frame.scale = Vector2.ONE * (1.22 if lit else 0.92)
		_ui_centre(slot.Frame, _slot_position(i) + (Vector2(0, -0.08 * px.y) if lit else Vector2.ZERO))
	_ui_centre(picker.Selector, _slot_position(index) + Vector2(0, -0.08 * px.y))
	picker.Selector.visible = true


## The picker for a Toggle shuffle: the lit flask follows the server's clock (one every `interval` from
## `started_at`), so the one the player sees lit is the one they get.
func _new_picker(caster: Combatant, root: Combatant, started_at: float, interval: float, duration: float) -> void:
	var old = _pickers.get(caster.cid)
	if old != null and is_instance_valid(old.Gui):
		old.Gui.queue_free()
	_picker_token += 1
	var px := GUI_SIZE * GUI_PX
	var gui := Sprite3D.new()
	gui.name = "MammonPicker"
	gui.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	gui.no_depth_test = true # AlwaysOnTop
	gui.shaded = false
	gui.render_priority = 10
	gui.pixel_size = 1.0 / GUI_PX
	var view := SubViewport.new()
	view.size = Vector2i(int(px.x), int(px.y))
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	gui.add_child(view)
	fx.add_child(gui)
	gui.texture = view.get_texture()
	gui.global_position = root.global_position + Vector3(0, 4.6, 0)
	var plate := _ui_box(view, px / 2.0, px, Color8(26, 20, 38), 0.28 * px.y, Color8(255, 226, 110), 3 * GUI_STROKE)
	plate.scale = Vector2.ZERO
	var slots := []
	for i in range(ORDER.size()):
		var kind: String = ORDER[i]
		# 0.24 x 0.72 of the plate, squared by its aspect constraint
		var side := 0.24 * px.x
		var flask := _ui_box(plate, _slot_position(i), Vector2(side, side), POTION_UI[kind], side, Color8(20, 14, 26), 2 * GUI_STROKE)
		var shine := _ui_box(flask, Vector2(0.42, 0.55) * side, Vector2(0.1, 0.5) * side, Color(1, 1, 1, 0.85), side, Color(0, 0, 0, 0), 0)
		shine.rotation = deg_to_rad(12)
		_ui_box(flask, Vector2(0.5, 0.04) * side, Vector2(0.32, 0.32) * side, Color8(255, 226, 110), side, Color(0, 0, 0, 0), 0)
		flask.scale = Vector2.ONE * 0.92
		slots.append({"Frame": flask, "Style": flask.get_meta("style")})
	var sel_side := 0.32 * px.x
	var selector := _ui_box(plate, Vector2.ZERO, Vector2(sel_side, sel_side), Color(0, 0, 0, 0), sel_side, WHITE, 3 * GUI_STROKE)
	selector.visible = false
	var picker := {"Gui": gui, "Plate": plate, "Slots": slots, "Selector": selector, "Token": _picker_token}
	_pickers[caster.cid] = picker
	# it rides over his head while it exists (StudsOffsetWorldSpace). The lambdas reach the gui through
	# `picker` and the root through its cid, so none of them holds a node that may already be freed.
	var cid := caster.cid
	var root_cid := root.cid
	var follow := fx.on_frame(func(_dt): pass)
	follow.fn = func(_dt):
		if not is_instance_valid(picker.Gui):
			follow.stop()
			return
		var at := fx.combatant(root_cid)
		if at != null:
			picker.Gui.global_position = at.global_position + Vector3(0, 4.6, 0)
	# pops in (Back Out); the selector snaps to the lit flask with a little pop each time it changes
	_animate(0.1, func(t: float):
		if is_instance_valid(picker.Plate):
			picker.Plate.scale = Vector2.ONE * _back_out(t))
	var lit := {"Index": -1}
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		if not is_same(_pickers.get(cid), picker) or not is_instance_valid(picker.Gui):
			conn.stop()
			return
		var index := int(floor(maxf(Net.now() - started_at, 0.0) / interval)) % ORDER.size()
		if index != lit.Index:
			lit.Index = index
			_highlight_slot(picker, index)
			var slot: Dictionary = picker.Slots[index]
			_animate(0.12, func(t: float):
				if is_same(_pickers.get(cid), picker) and is_instance_valid(slot.Frame):
					slot.Frame.scale = Vector2.ONE * (1.22 + 0.18 * (1.0 - t)))
	# in case the end is lost: it closes by itself
	_later(duration + 1.2, func():
		if is_same(_pickers.get(cid), picker):
			_pickers.erase(cid)
			if is_instance_valid(picker.Gui):
				picker.Gui.queue_free())


## The pick: the selector lands on it, it flashes its colour with a ring, the other two shrink away.
func _close_picker(caster: Combatant, pick: String) -> void:
	var picker = _pickers.get(caster.cid)
	if picker == null:
		return
	_pickers.erase(caster.cid)
	if not is_instance_valid(picker.Gui):
		return
	var index := maxi(ORDER.find(pick), 0)
	_highlight_slot(picker, index)
	var chosen: Dictionary = picker.Slots[index]
	var frame: Panel = chosen.Frame
	var ui: Color = POTION_UI.get(pick, POTION_UI.Explosion)
	var flare := _ui_box(frame, frame.size / 2.0, frame.size, Color(0, 0, 0, 0), frame.size.x * 2.0, ui.lerp(WHITE, 0.4), 4 * GUI_STROKE)
	var edge: StyleBoxFlat = flare.get_meta("style")
	var style: StyleBoxFlat = chosen.Style
	style.bg_color = ui.lerp(WHITE, 0.5)
	_animate(0.3, func(t: float):
		if not is_instance_valid(flare):
			return
		var grow := 1.0 + 1.4 * _expo_out(t)
		flare.size = frame.size * grow
		flare.pivot_offset = flare.size / 2.0
		_ui_centre(flare, frame.size / 2.0)
		edge.border_color.a = 1.0 - t
		style.bg_color = ui.lerp(WHITE, 0.5 * (1.0 - t))
		for i in range(picker.Slots.size()):
			if i != index:
				picker.Slots[i].Frame.scale = Vector2.ONE * 0.92 * (1.0 - _expo_out(t))
		if t >= 1.0:
			if is_instance_valid(picker.Gui):
				picker.Gui.queue_free())


func _flask(kind: String) -> Array:
	var liquid: Array = K.Potion.get(kind, K.Potion.Explosion)
	return [
		_mesh("FlaskGlass", _rgb(liquid).lerp(WHITE, 0.45), 0.45, LIT), # (Glass renders near-black in the arena's light)
		_mesh("FlaskLiquid", _neon(liquid), 0.05, NEON),
		_mesh("FlaskCap", _rgb(GOLD), 0.0, LIT),
		_ink("Flask"),
	]


func _gamble_thrown(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var pick: String = data.Pick
	if caster != null:
		_close_picker(caster, pick)
	var from: Vector3 = data.From + UP * 1.6
	var to := _ground(data.Position, 0.3)
	var height := 2.5 + (to - from).length() * 0.12
	var at := func(t: float) -> Vector3:
		return from.lerp(to, t) + UP * 4.0 * height * t * (1.0 - t)
	var flight: float = data.FlightTime
	_run(_flask(pick), flight, 0.05, func(t: float, _age: float):
		return [FxLib.cf(at.call(t)) * FxLib.angles(t * 9, t * 3, t * 5), SCALE * 1.2])
	var liquid := _rgb(K.Potion.get(pick, K.Potion.Explosion))
	for i in range(1, 5):
		_later(flight * i / 5.0, func():
			var p: Vector3 = at.call(i / 5.0)
			_fling([_mesh("Puff", liquid, 0.0, LIT)], p, UP * -2, 0.35, 0.09))


func _scorch(at: Vector3, radius: float, life: float) -> void:
	var parts := [_mesh("Puddle", Color8(42, 26, 22), 0.25, LIT)]
	var turn := FxLib.angles(0, randf() * TAU, 0)
	_run(parts, life, 0.6, func(t: float, _age: float):
		return [FxLib.cf(_ground(at, 0.03)) * turn, radius * (0.8 + 0.2 * _expo_out(t * 4))])


func _blast(at: Vector3, radius: float) -> void:
	var colors: Array = K.BlastPuff
	_pop(at + UP * 1, 3, 0.16)
	for i in range(1, 23):
		var c: Array = colors[2] if i % 5 == 0 else (colors[0] if i % 4 == 0 else colors[1])
		var material := NEON if i % 5 == 0 else LIT
		var to := at + _around() * _rand(0.3, 1) * radius + UP * _rand(0.4, 1.8)
		_puff(_neon(c) if material == NEON else _rgb(c), at + UP * 0.6, to, _rand(0.45, 0.75), _rand(0.8, 1.3), UP * 0.6, material)
	_floor_ring(at, _neon(colors[1]), 0.5, radius * 1.2, 0.35)
	_floor_ring(at, _neon(GOLD), 0.4, radius * 0.9, 0.3, 0.6)
	_sparks(at + UP, 18, 16, 0.6, EMBER)
	_scorch(at, radius, 1.3)
	for i in range(1, 7):
		_later(0.18 + i * 0.05, _puff.bind(SMOKE, at + _around() * _rand(0.5, 1.5) + UP * 1, at + _around() * _rand(0.5, 1.5) + UP * _rand(2.5, 4), _rand(0.7, 1), _rand(0.35, 0.5)))
	_shake(at, 0.35, 0.25)


func _poison_cloud(at: Vector3, radius: float) -> void:
	var colors: Array = K.PoisonPuff
	for i in range(1, 27):
		var c: Array = colors[0] if i % 6 == 0 else (colors[2] if i % 5 == 0 else colors[1])
		var to := at + _around() * _rand(0.2, 1) * radius + UP * _rand(0.2, 1.1)
		_puff(_rgb(c), at + UP * 0.4, to, _rand(1.1, 1.5), _rand(0.8, 1.25), _around() * 0.6 + UP * 0.3)
	var part := _holder(FxLib.cf(_ground(at, 0.4)))
	part.size = Vector3(radius * 2, 0.2, radius * 2)
	_emitter(part, {
		"Texture": SOFT,
		"Color": FxLib.cseq(_rgb(colors[2]), _rgb(colors[1])),
		"Lifetime": FxLib.nr(0.8, 1.2),
		"Speed": FxLib.nr(2, 4),
		"SpreadAngle": Vector2(35, 35),
		"EmissionDirection": "Top",
		"Shape": "Disc",
		"ShapeStyle": "Volume",
		"RotSpeed": FxLib.nr(-120, 120),
		"Size": FxLib.seq(0, 0.2, 0.3, 0.55, 1, 0),
		"Transparency": FxLib.seq(0, 0.2, 0.7, 0.5, 1, 1),
	}).emit(8)
	_expire(part, 2.0)
	_floor_ring(at, _neon(colors[1]), 0.4, radius * 1.1, 0.35)


func _frost(at: Vector3, radius: float) -> void:
	var colors: Array = K.FrostPuff
	for i in range(1, 15):
		var to := at + _around() * _rand(0.2, 1) * radius + UP * _rand(0.2, 1)
		_puff(_rgb(colors[1] if i % 3 == 0 else colors[0]), at + UP * 0.4, to, _rand(0.5, 0.8), _rand(0.6, 1.0), UP * 0.3)
	_floor_ring(at, _neon([170, 226, 255]), 0.4, radius * 1.2, 0.35)
	_sparks(at + UP * 0.8, 14, 9, 0.5, Color8(200, 240, 255))
	var patch := [_mesh("Puddle", Color8(196, 232, 255), 0.25, "Ice")]
	var turn := FxLib.angles(0, randf() * TAU, 0)
	_run(patch, 1.6, 0.4, func(t: float, _age: float):
		return [FxLib.cf(_ground(at, 0.03)) * turn, radius * 0.9 * _back_out(minf(t * 6, 1))])


## Toxin on a target: its body glows green and little green bubbles rise off it.
func _toxin(c: Combatant, duration: float) -> void:
	if not _valid(c):
		return
	var colors: Array = K.PoisonPuff
	_glow(c, "Toxin", Color8(80, 205, 105), 0.4, _rgb(colors[2]), duration)
	_riding(c, Vector3.ZERO, duration, {
		"Texture": SOFT,
		"Color": FxLib.cseq(_rgb(colors[2]), _rgb(colors[1])),
		"Rate": 10.0,
		"Lifetime": FxLib.nr(0.6, 0.9),
		"Speed": FxLib.nr(1.5, 3),
		"SpreadAngle": Vector2(30, 30),
		"EmissionDirection": "Top",
		"Size": FxLib.seq(0, 0.12, 0.5, 0.28, 1, 0),
	})


## The slow: ice crystals crust round the feet, the body glows cold blue, frost motes drift.
func _chill(c: Combatant, duration: float) -> void:
	if not _valid(c):
		return
	var ice := [170, 226, 255]
	_glow(c, "Frost", Color8(105, 185, 255), 0.4, WHITE, duration)
	var feet := _ground(c.global_position)
	for i in range(1, 8):
		var a := i / 7.0 * TAU + _rand(-0.2, 0.2)
		var out := Vector3(cos(a), 0, sin(a))
		var base := feet + out * _rand(0.6, 1)
		var tilt := FxLib.look_at(base, base + out) * FxLib.angles(deg_to_rad(_rand(15, 35)) * -1, 0, 0)
		var size := _rand(0.6, 1.1)
		_run(_toon("Crystal", _rgb(ice)), duration, 0.15, func(t: float, _age: float):
			return [tilt, size * _back_out(minf(t * duration / 0.18, 1))])
	_riding(c, Vector3(0, -1, 0), duration, {
		"Texture": SPARKLE,
		"Color": FxLib.cseq(WHITE, _rgb(ice)),
		"Rate": 6.0,
		"Lifetime": FxLib.nr(0.5, 0.8),
		"Speed": FxLib.nr(0.5, 1.5),
		"SpreadAngle": Vector2(180, 180),
		"Size": FxLib.seq(0, 0, 0.3, 0.3, 1, 0),
	})


func _gamble_landed(data: Dictionary) -> void:
	var at := _ground(data.Position)
	var pick: String = data.Pick
	var radius: float = data.Radius
	var liquid := _rgb(K.Potion.get(pick, K.Potion.Explosion))
	_shards(at + UP * 0.5, 10, liquid.lerp(WHITE, 0.6), LIT, 0.2, 6, 0.9)
	if pick == "Explosion":
		_blast(at, radius)
	elif pick == "Poison":
		_poison_cloud(at, radius)
		for target in _cids(data.get("Hits")):
			_toxin(target, 4.2)
	else:
		_frost(at, radius)
		for target in _cids(data.get("Hits")):
			_chill(target, 3)


# ======================================================================= Coin Rush (SPACE)

func _oil_droplets(at: Vector3, direction: Vector3, count: int) -> void:
	for i in range(count):
		var v := (_flat(direction) * _rand(1, 3) + _around() * _rand(1, 3)) + UP * _rand(4, 7)
		_fling(_toon("Glob", OIL), at, v, _rand(0.4, 0.6), _rand(0.08, 0.14))


func _splat(at: Vector3, radius: float, life: float) -> void:
	var parts := [_mesh("PuddleRim", _neon(K.OilSheen[0]), 0.15, NEON), _mesh("Puddle", OIL, 0.0, LIT)]
	var turn := FxLib.angles(0, randf() * TAU, 0)
	_run(parts, life, 0.5, func(t: float, _age: float):
		return [FxLib.cf(_ground(at, 0.03)) * turn, radius * _back_out(minf(t * 5, 1))])


## A smear trailing the body: a trail between the feet and the head of `root` for `duration`.
func _smear(root: Combatant, duration: float, color: Color) -> void:
	var low := Node3D.new()
	low.position = Vector3(0, -2.2, 0)
	root.add_child(low)
	var high := Node3D.new()
	high.position = Vector3(0, 1.8, 0)
	root.add_child(high)
	var t := fx.trail(root, {
		"Attachment0": low, "Attachment1": high, "Texture": TRAIL, "LightEmission": 1.0, "Brightness": 1.6,
		"FaceCamera": false, "Lifetime": 0.22, "MinLength": 0.05,
		"Color": FxLib.cseq(WHITE, color), "Transparency": FxLib.seq(0, 0.15, 0.6, 0.6, 1, 1),
		"WidthScale": FxLib.seq(0, 1, 1, 0.3),
	})
	_later(duration, func():
		if is_instance_valid(t):
			t.enabled = false)
	_expire(t, duration + 0.4)
	_expire(low, duration + 0.4)
	_expire(high, duration + 0.4)


func _rush(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var from := _ground(data.From)
	var to := _ground(data.To)
	var d := _flat(to - from)
	var duration: float = float(data.get("Startup", 0.0)) + float(data.get("Duration", 0.0))
	# the kick-off: oil splashed up, a splat, a gold ring and a white pop
	_oil_droplets(from + UP * 0.3, -d, 8)
	_splat(from, 0.9, 0.9)
	_floor_ring(from, _neon(GOLD), 0.6, 3, 0.32, 1.2)
	_pop(from + UP * 1.5, 2.2, 0.12)
	if caster != null:
		_smear(caster, duration, _rgb(GOLD))
	# ghosts strung along the path, alternately gold and violet
	if caster != null:
		var ghosts := [_rgb(GOLD_LIGHT), _neon(VIOLET), _rgb(GOLD_LIGHT)]
		for i in range(ghosts.size()):
			_later(duration * i / 3.0, _afterimage.bind(caster, ghosts[i], 0.32))
	# a bundle of speed streaks flying on ahead of him
	for i in range(5):
		_later(duration * i / 5.0, _streaks.bind(from.lerp(to, i / 5.0) - d * 1.5, d, 3, 0.9, 4.0))
	for i in range(1, 6):
		_later(duration * i / 6.0, func():
			_coin(from.lerp(to, i / 6.0) + UP * 2, -d * _rand(1, 3) + _around() * 1.5 + UP * _rand(3, 6), _rand(1, 1.3))
			_sparks(from.lerp(to, i / 6.0) + UP * 1.5, 1, 3, 0.4))
	_later(duration, func():
		for k in range(3):
			_puff(DUST, to + UP * 0.3, to + d * _rand(0.5, 1.2) + _around() * 0.5 + UP * 0.4, 0.4, _rand(0.3, 0.42), UP * 0.3))


# ======================================================================= Midas Hoard (Q)
# He turns to solid gold himself (on each client, locally): his body's parts go gold from the feet up, a
# white shine plays over him; he stands on a gold hexagon; cracks spread over him before it bursts and
# everything is put back. (The Godot bodies have no clothes, decals or animations to freeze.)

## A bright ring climbing the body from the feet to the head.
func _climbing_ring(root: Combatant, life: float, color: Color, radius := 1.6) -> void:
	var part := _mesh("Ring", color, 0.0, NEON)
	var unit := _ring_unit()
	var last := {"P": root.global_position}
	_run([part], life, 0.4, func(t: float, _age: float):
		if is_instance_valid(root):
			last.P = root.global_position
		var feet := _ground(last.P, 0.1)
		var r := radius - 0.4 * t
		return [FxLib.cf(feet + UP * 5 * _expo_out(t)), unit, Vector3(r, 0.6, r)])


func _gold_statue(c: Combatant) -> Dictionary:
	var statue := {"Model": c, "Parts": [], "Revealed": 0.0, "Pieces": [], "Done": false}
	if c.body != null:
		for part in c.body.get_children():
			if part is MeshInstance3D and part.visible:
				statue.Parts.append({"Part": part, "Material": part.material_override, "Done": false})
	fx.set_glow(c, "Gilded", WHITE, 0.92, _rgb(GOLD_LIGHT))
	return statue


func _statue_material() -> StandardMaterial3D:
	if _gold_material == null:
		_gold_material = StandardMaterial3D.new()
		_gold_material.albedo_color = STATUE_GOLD
		_gold_material.roughness = 0.4
		_gold_material.metallic = 0.25 # (Reflectance 0.18)
	return _gold_material


static func _box_of(part: MeshInstance3D) -> AABB:
	return part.global_transform * part.get_aabb()


## Each frame while it stands, the gold climbs past the reveal line; Done puts him back.
func _hold_statue(statue: Dictionary) -> void:
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		if statue.Done:
			conn.stop()
			for gilt in statue.Parts:
				if gilt.Done and is_instance_valid(gilt.Part):
					gilt.Part.material_override = gilt.Material
			if is_instance_valid(statue.Model):
				fx.set_glow(statue.Model, "Gilded", null)
			_destroy_all(statue.Pieces)
			return
		var line: float = FLOOR_Y + statue.Revealed
		for gilt in statue.Parts:
			var part = gilt.Part
			if not gilt.Done and is_instance_valid(part) and _box_of(part).position.y < line:
				gilt.Done = true
				part.material_override = _statue_material()


## The gold hexagon he stands on (three crossed slabs make a hexagon) over a darker rim, springing in.
func _pedestal(at: Vector3, radius: float, life: float) -> void:
	var slabs := []
	for layer in [{"Color": _rgb(GOLD_DARK), "Radius": radius * 1.1, "Height": 0.28}, {"Color": _rgb(GOLD), "Radius": radius, "Height": 0.4}]:
		for k in range(3):
			var slab := _plain_part(layer.Color, LIT)
			slabs.append({"Part": slab, "Radius": layer.Radius, "Height": layer.Height, "Turn": deg_to_rad(30 + k * 60)})
	_animate(life, func(t: float):
		var age := t * life
		var s := _back_out(minf(age / 0.15, 1))
		for slab in slabs:
			var r: float = slab.Radius * s
			slab.Part.size = Vector3(maxf(r, 0.05), slab.Height, maxf(r * sqrt(3.0), 0.05))
			slab.Part.cframe = FxLib.cf(_ground(at, slab.Height / 2.0)) * FxLib.angles(0, slab.Turn, 0)
			slab.Part.transparency = (t - 0.85) / 0.15 if t > 0.85 else 0.0
		if t >= 1.0:
			for slab in slabs:
				slab.Part.queue_free())


## Dark cracks spreading over the gold: thin lines laid on the statue's camera-facing side.
func _crack(statue: Dictionary, count: int, over: float) -> void:
	var candidates := []
	for gilt in statue.Parts:
		if is_instance_valid(gilt.Part) and _box_of(gilt.Part).size.length() > 1.0:
			candidates.append(gilt.Part)
	if candidates.is_empty():
		return
	for i in range(1, count + 1):
		_later(over * i / count, func():
			if statue.Done:
				return
			var part = candidates[randi_range(0, candidates.size() - 1)]
			if not is_instance_valid(part):
				return
			var box := _box_of(part)
			var centre := box.get_center()
			var to_camera := (_camera_position(centre) - centre).normalized()
			var reach := minf(box.size.x, box.size.z) * 0.5
			var right: Vector3 = part.global_transform.basis.x.normalized()
			var at := centre + to_camera * reach + right * _rand(-0.4, 0.4) * box.size.x + UP * _rand(-0.4, 0.4) * box.size.y
			var line := _plain_part(Color8(60, 36, 8), LIT)
			line.size = Vector3(0.07, _rand(0.4, 0.9), 0.07)
			line.cframe = FxLib.look_at(at, at + to_camera) * FxLib.angles(0, 0, _rand(-1.2, 1.2))
			statue.Pieces.append(line))


## A dashed ring racing out along the floor to `radius` (thin arcs with gaps), turning a little, fading.
func _dashed_ring(at: Vector3, radius: float, life: float, color: Color, dashes := 18) -> void:
	var n := dashes
	var parts := []
	for i in range(n):
		parts.append(_plain_part(color, NEON))
	var spin := randf() * TAU
	_animate(life, func(t: float):
		var r := radius * (0.55 + 0.45 * _expo_out(t))
		var arc := TAU * r / n * 0.55
		for i in range(parts.size()):
			var p: FxPart = parts[i]
			var a := spin + (i + 1.0) / n * TAU + t * 0.3
			var pos := _ground(at, 0.1) + Vector3(cos(a), 0, sin(a)) * r
			p.size = Vector3(0.34 * (1.0 - 0.5 * t), 0.06, arc)
			p.cframe = FxLib.look_at(pos, pos + Vector3(-sin(a), 0, cos(a)))
			p.transparency = (t - 0.6) / 0.4 if t > 0.6 else 0.0
		if t >= 1.0:
			_destroy_all(parts))


func _statue_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	if caster == null:
		return
	var root := caster
	var duration: float = data.Duration
	var feet := _ground(root.global_position)
	# gold climbs him: the statue revealed from the feet up under a ring sweeping up, a ring on the floor
	_floor_ring(feet, _neon(GOLD), 0.6, 3.4, 0.4)
	_climbing_ring(root, 0.3, _neon(GOLD_LIGHT))
	var statue := _gold_statue(caster)
	_statues[caster.cid] = statue
	_hold_statue(statue)
	_animate(0.3, func(t: float):
		statue.Revealed = 5.8 * t)
	_later(duration + 0.6, func():
		statue.Done = true) # in case the burst is lost
	# it gives way: cracks spread over the gold in its last moments
	_later(duration - 0.3, _crack.bind(statue, 14, 0.25))
	_later(0.3, func():
		if is_instance_valid(root):
			_pop(root.global_position + UP * 1.2, 2.2, 0.14)
			_sparks(root.global_position + UP * 2, 8, 9, 0.5))
	_pedestal(feet, 1.7, duration + 0.45)
	# motes drifting up the whole time
	_riding(root, Vector3(0, -2, 0), duration, {
		"Texture": SOFT,
		"Color": FxLib.cseq(_rgb(GOLD_LIGHT), _rgb(GOLD)),
		"Rate": 14.0,
		"Lifetime": FxLib.nr(0.6, 1),
		"Speed": FxLib.nr(2, 4),
		"SpreadAngle": Vector2(25, 25),
		"EmissionDirection": "Top",
		"Shape": "Cylinder",
		"Size": FxLib.seq(0, 0.1, 0.5, 0.22, 1, 0),
	})
	# the heal: every 0.5s a bright ring climbs him and four coins spiral in to his chest
	for k in range(1, int(floor(duration / 0.5)) + 1):
		_later(0.2 + (k - 1) * 0.5, func():
			if not _alive(caster):
				return
			_climbing_ring(root, 0.35, _neon([255, 248, 216]), 1.4)
			for c in range(1, 5):
				var a0 := c / 4.0 * TAU
				var last := {"P": root.global_position}
				_run(_toon("Coin", _rgb(K.Coin)), 0.4, 0.25, func(t: float, _age: float):
					if is_instance_valid(root):
						last.P = root.global_position
					var a: float = a0 + t * 4
					var r: float = 2.4 * (1.0 - t)
					var chest: Vector3 = last.P + UP * 0.6
					var at := chest + Vector3(cos(a) * r, 1.2 * (1.0 - t), sin(a) * r)
					return [FxLib.look_at(at, chest) * FxLib.angles(deg_to_rad(90), 0, 0), 0.22]))


func _statue_burst(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	var statue = _statues.get(cid)
	_statues.erase(cid)
	if statue != null:
		statue.Done = true
	var centre := _ground(data.Position)
	var radius: float = data.Radius
	var body := centre + UP * 2.2
	_pop(body, 4.6, 0.2, Color8(255, 250, 225))
	# a white-hot mass of gold puffs: mostly glowing gold, a few white-hot, a few darker gold
	for i in range(1, 17):
		var c: Array = GOLD_LIGHT if i % 5 == 0 else (GOLD_DARK if i % 4 == 0 else GOLD)
		var material := LIT if c == GOLD_DARK else NEON
		var to := centre + _around() * _rand(0.4, 1) * radius + UP * _rand(0.6, 2.4)
		_puff(_neon(c) if material == NEON else _rgb(c), body, to, _rand(0.55, 0.85), _rand(1.0, 1.5), UP * 0.5, material)
	_floor_ring(centre, _neon(GOLD), 0.6, radius, 0.35, 1.6)
	_floor_ring(centre, _neon([255, 250, 225]), 0.4, radius * 0.8, 0.3, 0.8)
	_later(0.06, _dashed_ring.bind(centre, radius * 1.2, 0.55, _neon(GOLD)))
	_shards(body, 32, _rgb(GOLD), LIT, 0, 12, 1.4)
	for i in range(18): # coins scattered, left lying on the floor a moment
		_coin(body, _around() * _rand(4, 10) + UP * _rand(5, 9), _rand(1.3, 1.8))
	_sparks(body, 16, 18, 0.65)
	for i in range(8): # molten drips running off him
		var from := body + _around() * 0.7 + UP * _rand(-1, 1.5)
		_fling(_toon("Glob", _rgb(GOLD)), from, _around() * _rand(1, 3) + UP * _rand(1, 3), _rand(0.5, 0.8), _rand(0.12, 0.2), GRAVITY, true)
	# the aftermath: dark smoke left hanging where the gold burst
	for i in range(1, 9):
		var out := _around()
		_later(0.25 + i * 0.03, _puff.bind(SMOKE, centre + out * _rand(0.6, 1.4) + UP * 1.2, centre + out * _rand(1.5, 2.8) + UP * _rand(1.5, 3), _rand(0.8, 1.1), _rand(0.4, 0.6)))
	_shake(centre, 0.6, 0.3)
	_hit_stop(0.05)


## Hits on the gold spark off it (no flinch).
func _immune(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if target == null or not target.status_active("Gilded"):
		return
	var at := target.global_position + _around() * 0.8 + UP * _rand(0, 1.5)
	_sparks(at, 7, 10, 0.5)
	_face_ring(at, _neon(GOLD_LIGHT), 0.2, 1, 0.18)


# ======================================================================= Black Tithe (E)

func _oil_thrown(data: Dictionary) -> void:
	var from: Vector3 = data.From + UP * 1.6
	var to := _ground(data.Position, 0.3)
	var height := 2.4 + (to - from).length() * 0.1
	var at := func(t: float) -> Vector3:
		return from.lerp(to, t) + UP * 4.0 * height * t * (1.0 - t)
	var flight: float = data.FlightTime
	var glob := _toon("Glob", OIL)
	_run(glob, flight, 0.05, func(t: float, _age: float):
		var p: Vector3 = at.call(t)
		var ahead: Vector3 = at.call(minf(t + 0.05, 1.0)) - p
		var frame := FxLib.look_at(p, p + ahead) if ahead.length() > 0.01 else FxLib.cf(p)
		return [frame, 0.45, Vector3(0.85, 0.85, 1.5)]) # stretched along its flight
	for i in range(1, 5):
		_later(flight * i / 5.0, func():
			_fling(_toon("Glob", OIL), at.call(i / 5.0), UP * -2, 0.35, 0.1))


func _oil_pool_created(data: Dictionary) -> void:
	var at := _ground(data.Position)
	var radius: float = data.Radius
	var id = data.Id
	_pop(at + UP * 0.5, 1.6, 0.12)
	_oil_droplets(at + UP * 0.3, Vector3(1, 0, 0), 16)
	_floor_ring(at, _neon(K.OilSheen[0]), 0.5, radius * 1.3, 0.35)
	var rim := _mesh("PuddleRim", _neon(K.OilSheen[0]), 0.15, NEON)
	var body := _mesh("Puddle", OIL, 0.0, LIT)
	var swirls := []
	for i in range(6):
		var color: Array = K.OilSheen[i % 3]
		var part := _mesh("Ring", _neon(color), 0.0, NEON)
		swirls.append({"Part": part, "Offset": _around() * _rand(0.15, 0.55) * radius, "Radius": _rand(0.22, 0.5) * radius, "Speed": _rand(-0.8, 0.8)})
	var pool := {"Parts": [rim, body], "Swirls": swirls, "Position": at, "Radius": radius, "Born": _now(), "Ending": false}
	_pools[id] = pool
	var turn := FxLib.angles(0, randf() * TAU, 0)
	var unit := _template_size("Ring") * _ring_unit()
	var state := {"NextBubble": 0.3}
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		if not is_same(_pools.get(id), pool) or not is_instance_valid(body):
			conn.stop()
			return
		var age: float = _now() - pool.Born
		var grow := _back_out(minf(age / 0.25, 1))
		_place([rim], FxLib.cf(_ground(at, 0.02)) * turn, radius * grow)
		_place([body], FxLib.cf(_ground(at, 0.03)) * turn, radius * grow)
		for swirl in swirls:
			var r: float = swirl.Radius * grow * (1.0 + 0.12 * sin(age * 2 + swirl.Speed * 5))
			swirl.Part.size = Vector3(unit.x * r, unit.y, unit.z * r)
			swirl.Part.cframe = FxLib.cf(_ground(at + swirl.Offset * grow, 0.045)) * FxLib.angles(0, age * swirl.Speed, 0)
		if age > state.NextBubble:
			state.NextBubble = age + _rand(0.25, 0.5)
			var spot := _ground(at + _around() * _rand(0, 0.8) * radius, 0.1)
			_run(_toon("Glob", OIL), 0.35, 0.3, func(t: float, _age: float):
				return [FxLib.cf(spot + UP * 0.15 * t), 0.14 * _back_out(minf(t * 3, 1)) * (1.0 + 0.4 * t)])
	# in case the end is lost
	_later(float(data.get("Duration", 4.0)) + 1.0, func():
		if is_same(_pools.get(id), pool):
			_pools.erase(id)
			_destroy_all(pool.Parts)
			for swirl in swirls:
				if is_instance_valid(swirl.Part):
					swirl.Part.queue_free())


func _flame_card(bands = null) -> Array:
	var use: Array = bands if bands != null else FLAME_BANDS
	var parts := [_mesh("FlameInk", PYRE_EDGE if is_same(bands, PYRE_BANDS) else _rgb(K.FlameInk), 0.0, LIT)]
	for band in use:
		parts.append(_mesh(band.Name, band.Color, band.Transparency, NEON))
	return parts


## Flames licking up over a patch of floor (an ignited puddle).
func _flame_patch(at: Vector3, radius: float, life: float, count: int) -> void:
	_fire_disc(at, radius, life, 30 + radius * 18)
	for i in range(count):
		var spot := _ground(at + _around() * sqrt(randf()) * radius)
		var size := _rand(1.4, 2.1)
		var delay := _rand(0, 0.15)
		_later(delay, func():
			_run(_flame_card(), life, 0.4, func(t: float, age: float):
				var h := _back_out(minf(t * 5, 1)) * (1.0 + 0.15 * sin(age * 30 + spot.x))
				return [_facing_camera(spot), size, Vector3(1, h, 1)]))


func _oil_pool_ended(data: Dictionary) -> void:
	var id = data.get("Id")
	var pool = _pools.get(id)
	if pool == null:
		return
	_pools.erase(id)
	var parts: Array = pool.Parts.duplicate()
	for swirl in pool.Swirls:
		parts.append(swirl.Part)
	parts = parts.filter(func(p): return is_instance_valid(p))
	var start := []
	for p in parts:
		start.append({"Size": p.size, "Transparency": p.transparency})
	var position: Vector3 = pool.Position
	var radius: float = pool.Radius
	if data.get("Reason") == "Ignited":
		# the oil turns to burning lava, flames licking up off it, cooling dark
		var lava := [_mesh("Puddle", _neon([255, 120, 40]), 0.0, NEON)]
		var turn := FxLib.angles(0, randf() * TAU, 0)
		_run(lava, 1.6, 0.3, func(t: float, _age: float):
			lava[0].color = _neon([255, 120, 40]).lerp(Color8(60, 30, 22), clampf((t - 0.35) / 0.4, 0, 1))
			return [FxLib.cf(_ground(position, 0.035)) * turn, radius * 0.95])
		_sparks(position + UP * 0.6, 12, 6, 0.4, EMBER)
		_flame_patch(position, radius, 0.9, roundi(6 + radius * 4))
		for i in range(1, 7):
			_later(0.1 + i * 0.05, _puff.bind(SMOKE, position + _around() * radius * 0.6 + UP, position + _around() * radius + UP * _rand(2.5, 4), _rand(0.7, 1), _rand(0.35, 0.5)))
	_animate(0.4, func(t: float):
		for i in range(parts.size()):
			if is_instance_valid(parts[i]):
				parts[i].transparency = start[i].Transparency + (1.0 - start[i].Transparency) * t
				parts[i].size = start[i].Size * (1.0 - 0.2 * t)
		if t >= 1.0:
			_destroy_all(parts))


## Oiled: the body goes black with a violet edge, oil dripping off it, a swirl turning at its feet.
func _coat_in_oil(c: Combatant, duration: float) -> void:
	if not _valid(c):
		return
	_glow(c, "Oil", Color8(16, 10, 24), 0.12, _neon(K.OilSheen[0]), duration)
	# a splash as it gets on them
	_oil_droplets(_ground(c.global_position, 0.4), Vector3(1, 0, 0), 6)
	_riding(c, Vector3(0, 0.5, 0), duration, {
		"Texture": SOFT,
		"Color": FxLib.cseq(Color8(14, 10, 20)),
		"LightEmission": 0.0,
		"Rate": 7.0,
		"Lifetime": FxLib.nr(0.4, 0.6),
		"Speed": FxLib.nr(0.5, 1),
		"Acceleration": Vector3(0, -14, 0),
		"Shape": "Cylinder",
		"ShapeStyle": "Surface",
		"Size": FxLib.seq(0, 0.18, 1, 0.1),
	})
	_oil_token += 1
	var token := _oil_token
	var cid := c.cid
	var entry = _oiled.get(cid)
	if entry != null:
		entry.Token = token
	else:
		var unit := _template_size("Ring") * _ring_unit()
		var swirl := _mesh("Ring", _neon(K.OilSheen[0]), 0.2, NEON)
		swirl.size = unit * 1.3
		entry = {"Swirl": swirl, "Token": token}
		_oiled[cid] = entry
		var conn := fx.on_frame(func(_dt): pass)
		var this_entry: Dictionary = entry
		conn.fn = func(_dt):
			if not is_same(_oiled.get(cid), this_entry) or not _valid(c):
				conn.stop()
				if is_instance_valid(swirl):
					swirl.queue_free()
				return
			swirl.cframe = FxLib.cf(_ground(c.global_position, 0.06)) * FxLib.angles(0, _now() * 1.5, 0)
	var mine: Dictionary = entry
	_later(duration, func():
		if is_same(_oiled.get(cid), mine) and mine.Token == token:
			_oiled.erase(cid))


func _clear_oil(c: Combatant) -> void:
	_unglow(c, "Oil")
	if c != null:
		_oiled.erase(c.cid)


# ======================================================================= Gilded Pyre (R)

func _pyre_cast(root: Combatant, duration: float, radius: float) -> void:
	# fire flickering in his raised hands
	for side in [-1, 1]:
		var last := {"T": root.global_transform}
		_run(_flame_card(PYRE_BANDS), duration, 0.2, func(t: float, age: float):
			if _valid(root):
				last.T = root.global_transform
			var hand: Vector3 = last.T * Vector3(side * 1.3, 1.6 + 0.6 * t, -0.3)
			var h := _back_out(minf(t * 4, 1)) * (1.0 + 0.2 * sin(age * 34 + side))
			return [_facing_camera(hand), 1.1 + 0.4 * t, Vector3(1, h, 1)])
	# the blast's ring filling out on the floor: a cast preview, so only for his own team (FxWorld)
	var ring_part := _mesh("Ring", _neon(K.Flame[1]), 0.55, NEON)
	ring_part.visible = fx.sees_cast_preview(root)
	var unit := _ring_unit()
	var feet := {"P": root.global_position}
	_run([ring_part], duration, 0.1, func(t: float, _age: float):
		if _valid(root):
			feet.P = root.global_position
		var r := 0.5 + (radius - 0.5) * t
		return [FxLib.cf(_ground(feet.P, 0.06)), unit, Vector3(r, 0.5, r)])
	for side in [-1, 1]:
		_riding(root, Vector3(side * 1.3, 1.9, -0.3), duration, _fire_props(40, 0.9))
		_riding(root, Vector3(side * 1.3, 1.9, -0.3), duration, _ember_props(10))
	_sparks(root.global_position + UP * 2, 6, 5, 0.4, EMBER)


## Lava cracks webbing the floor inside the blast: lines between scattered points (each to its nearest
## few), lit as the flames pass over them, glowing orange, cooling to dark, fading.
func _crack_web(centre: Vector3, radius: float, reach: float, life: float) -> void:
	var seeds := [_ground(centre)]
	for i in range(roundi(radius * 6)):
		seeds.append(_ground(centre + _around() * radius * 0.95 * sqrt(randf())))
	var seen := {}
	for i in range(seeds.size()):
		var a: Vector3 = seeds[i]
		var near := []
		for j in range(seeds.size()):
			if j != i:
				near.append({"J": j, "D": (a - seeds[j]).length()})
		near.sort_custom(func(x, y): return x.D < y.D)
		for k in range(mini(3, near.size())):
			var j: int = near[k].J
			var key := "%d:%d" % [mini(i, j), maxi(i, j)]
			if not seen.has(key):
				seen[key] = true
				var p := a
				var q: Vector3 = seeds[j]
				var mid := (p + q) / 2.0
				var line := _plain_part(_neon([255, 150, 60]), NEON)
				line.size = Vector3(0.42, 0.04, (q - p).length() + 0.3)
				line.cframe = FxLib.look_at(_ground(mid, 0.06), _ground(q, 0.06))
				line.transparency = 1.0
				var delay := minf((mid - _ground(centre)).length() / radius, 1.0) * reach
				_later(delay, func():
					_animate(life, func(t: float):
						if not is_instance_valid(line):
							return
						var hot: Color
						if t < 0.25:
							hot = _neon([255, 150, 60])
						else:
							hot = _neon([235, 90, 40]).lerp(Color8(58, 36, 28), clampf((t - 0.25) / 0.35, 0, 1))
						line.color = hot
						var material := LIT if t > 0.6 else NEON
						if line.material != material:
							line.material = material
						line.transparency = (t - 0.8) / 0.2 if t > 0.8 else 0.0
						if t >= 1.0:
							if is_instance_valid(line):
								line.queue_free()))


func _pyre_burst(data: Dictionary) -> void:
	var centre := _ground(data.Position)
	var radius: float = data.Radius
	# the slam: a body-sized flash, gold rings round him, coins bouncing
	_pop(centre + UP * 1.8, 4.2, 0.18, Color8(255, 244, 210))
	_floor_ring(centre, _neon(GOLD), 0.6, 2.8, 0.3, 1.2)
	_floor_ring(centre, _neon(GOLD_LIGHT), 0.4, 2.0, 0.25, 0.7)
	_coins(centre + UP * 1.2, 6, 5, 8)
	_shockwave(centre, radius * 1.05, 0.35, EMBER)
	_shake(centre, 0.6, 0.32)
	_hit_stop(0.04)
	# the scorched ground, and a darker burnt fringe outside it
	var floor_part := [_mesh("Puddle", Color8(86, 60, 50), 0.1, LIT)]
	var fringe := [_mesh("Puddle", Color8(38, 28, 26), 0.4, LIT)]
	var turn := FxLib.angles(0, randf() * TAU, 0)
	_run(floor_part, 2.4, 0.35, func(_t: float, age: float):
		return [FxLib.cf(_ground(centre, 0.035)) * turn, radius * _expo_out(minf(age / 0.33, 1))])
	_run(fringe, 1.3, 0.5, func(_t: float, age: float):
		return [FxLib.cf(_ground(centre, 0.03)) * turn * FxLib.angles(0, 0.3, 0), radius * 1.14 * _expo_out(minf(age / 0.33, 1))])
	_crack_web(centre, radius, 0.33, 1.9)
	# the white ring at the front of the flames
	var front := _mesh("Ring", _neon([255, 250, 235]), 0.0, NEON)
	var unit := _ring_unit()
	_run([front], 0.6, 0.4, func(t: float, age: float):
		var r := radius * 1.02 * _expo_out(minf(age / 0.33, 1))
		return [FxLib.cf(_ground(centre, 0.12)), unit, Vector3(r, 1.4 * (1.0 - 0.5 * t), r)])
	# a dense band of flame tufts racing out to the edge and burning there a while
	for row in [{"Count": roundi(radius * 10), "Reach": 1.0, "Size": 2.1}, {"Count": roundi(radius * 6), "Reach": 0.88, "Size": 1.7}]:
		var count: int = row.Count
		var reach: float = row.Reach
		for i in range(1, count + 1):
			var a := (i + _rand(-0.3, 0.3)) / count * TAU
			var out := Vector3(cos(a), 0, sin(a))
			var size: float = row.Size * _rand(0.85, 1.15)
			_run(_flame_card(PYRE_BANDS), _rand(1.0, 1.3), 0.35, func(t: float, age: float):
				var r := radius * reach * _expo_out(minf(age / 0.33, 1))
				var h: float = _back_out(t / 0.12) if t < 0.12 else 1.0 - 0.6 * maxf(t - 0.55, 0) / 0.45
				h *= 1.0 + 0.15 * sin(age * 28 + i)
				return [_facing_camera(centre + out * r), size, Vector3(1, maxf(h, 0.05), 1)])
	# flame particles streaming off the band as it races out and burns at the edge
	var band := _holder(FxLib.cf(_ground(centre, 0.3)))
	var sources := []
	for i in range(1, 31):
		var a := i / 30.0 * TAU
		var attachment := band.attachment()
		var flames := _emitter(attachment, _fire_props(26, 1.6))
		var embers := _emitter(attachment, _ember_props(6))
		sources.append({"Attachment": attachment, "Out": Vector3(cos(a), 0, sin(a)), "Emitters": [flames, embers]})
	_animate(1.15, func(t: float):
		var r := radius * _expo_out(minf(t * 1.15 / 0.33, 1))
		for s in sources:
			if is_instance_valid(s.Attachment):
				s.Attachment.position = s.Out * r
		if t >= 1.0:
			for s in sources:
				for e in s.Emitters:
					if is_instance_valid(e):
						e.enabled = false)
	_expire(band, 2.4)
	_sparks(centre + UP, 24, 22, 0.5, EMBER)
	# black smoke torn off the flames and rising off the scorched ground
	for i in range(1, 15):
		var out := _around()
		var from := centre + out * radius * _rand(0.3, 0.95) + UP * 0.6
		_later(0.12 + i * 0.035, _puff.bind(SMOKE, from, from + out * 0.8 + UP * _rand(1.5, 3.2), _rand(1.0, 1.4), _rand(0.55, 0.9)))
	for target in _cids(data.get("Hits")):
		var p: Vector3 = target.global_position
		_pop(p + UP * 0.4, 2, 0.12)
		_face_ring(p + UP * 0.4, _neon(K.Flame[1]), 0.3, 1.4, 0.2)
		_sparks(p, 5, 8, 0.45, EMBER)


## Ignited: the oil coat goes up in a column of flame that keeps burning (2 a second): flames licking up
## the body, gold ash and smoke, an ember pop every second.
func _ignited(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if target == null:
		return
	var root := target
	_clear_oil(target)
	var duration: float = data.get("Duration", 5)
	_pop(root.global_position + UP * 0.6, 2.6, 0.16, Color8(255, 236, 200))
	_face_ring(root.global_position + UP * 0.6, _neon(K.Flame[1]), 0.4, 2, 0.25)
	_glow(target, "Burning", _rgb([255, 140, 50]), 0.6, _rgb(K.Flame[2]), duration)
	var last := {"P": root.global_position}
	var where := func() -> Vector3:
		if _valid(root):
			last.P = root.global_position
		return last.P
	# the column as it goes up
	for i in range(1, 7):
		var a := i / 6.0 * TAU
		var offset := Vector3(cos(a) * 0.7, 0, sin(a) * 0.7)
		_run(_flame_card(), 0.6, 0.4, func(t: float, age: float):
			var h := _back_out(minf(t * 4, 1)) * 1.8 * (1.0 - 0.4 * t) * (1.0 + 0.15 * sin(age * 30 + i))
			return [_facing_camera(_ground(where.call()) + offset), 2.1, Vector3(1, h, 1)])
	# flames licking up the body for as long as it burns
	for i in range(1, 4):
		var offset := Vector3((i - 2) * 0.6, -1.2 + (i % 2) * 0.9, 0.2)
		_run(_flame_card(), duration, 0.1, func(t: float, age: float):
			var h := (1.0 + 0.25 * sin(age * (22 + i * 5) + i)) * ((1.0 - t) / 0.1 if t > 0.9 else 1.0)
			return [_facing_camera(where.call() + offset), 1.4, Vector3(1, maxf(h, 0.05), 1)])
	_riding(root, Vector3(0, -0.6, 0), duration, _fire_props(45, 1.3, {"Shape": "Cylinder", "ShapeStyle": "Volume"}))
	_riding(root, Vector3.ZERO, duration, _ember_props(14))
	_riding(root, Vector3(0, 1.5, 0), duration, {
		"Texture": SOFT,
		"Color": FxLib.cseq(_rgb(GOLD_LIGHT), EMBER),
		"Rate": 10.0,
		"Lifetime": FxLib.nr(0.6, 1),
		"Speed": FxLib.nr(2, 4),
		"SpreadAngle": Vector2(30, 30),
		"EmissionDirection": "Top",
		"Size": FxLib.seq(0, 0.12, 1, 0),
	})
	for tick in range(1, int(floor(duration)) + 1):
		_later(tick, func():
			if _alive(target):
				var p := root.global_position
				_sparks(p + UP * 0.5, 6, 8, 0.45, EMBER)
				_pop(p + UP * 0.5, 1.4, 0.1, EMBER)
				_puff(SMOKE, p + UP * 1.5, p + UP * 3.2, 0.7, 0.35, UP * 0.5))


# ======================================================================= the Blender exports (USE_TOON)
# res://assets/vfx/mammon_* (vfx/MammonGodot/README.md), played by ToonEffect. Each export is ONE beat of the
# Blender kit (myth_gamedev/vfx/mammon_champion_toon), cut out with its own origin: Mammon's feet facing +X for
# his pieces, the landing spot for the lobbed ones, the enemy for the `_target` pieces; at Myth scale (2x here).
# The frame numbers below are the clips' (1-based, 30 fps; the sidecars carry the same events). Travelling pieces
# (the flask, the oil glob) are exported sitting on their origin and carried here along the real lob; held
# pieces (the puddle, the statuses on enemies) loop between their loop_start/loop_end events while the gameplay
# lasts, then play out. The kit's status coats wrap a capsule stand-in, so on the blocky bodies they are hidden
# and the Godot glow (fx.set_glow) stays; the drips, bubbles, foot ice and flames round the body are the kit's.

const TOON_SCALE := 2.0 # the kit's ~2.5-tall Mammon onto the 5.5-stud body
const REND_TOON_SCALE := 2.2 # the crescent's 3.0 reach onto the cone's 6.62 range
## Pieces wrapped round the kit's capsule stand-in (0.6 across, 1.8 tall) onto the blocky body (~3.5 x 5.5).
const BODY_FIT := Vector3(3.2, 2.6, 3.2)
const BURN_FIT := Vector3(2.6, 2.4, 2.6) # the ignite's ring and puffs would swamp the body at BODY_FIT
const T_FPS := 30.0
const T_RUSH_LENGTH := 5.0 # kit units the dash covers (stretched to the real dash)
const T_GAMBLE_RADIUS := 2.4 # the kit's blast radius (scaled to the real one)
## Each lob's direction in the kit (degrees from +X toward +Y): the landing pieces turn with the real throw.
const T_GAMBLE_ANGLE := {"Explosion": 23.2, "Poison": -9.9, "Slow": -36.6}
const T_GAMBLE_FLIGHT := [1.0, 12.0] # mammon_gamble_throw_*: launch, impact
const T_GAMBLE_HEIGHT := 4.4 # the lob's rise (the kit's 2.2 at 2x)
const T_HOARD_BOOM := 73.0 # mammon_hoard: cracks from 65, the shell is gone on 73
const T_HOARD_BURST_SCALE := 1.4 # the kit's 3.6 shock ring onto the 4-stud burst (plus the hitbox)
const T_HOARD_TINK_ANGLE := -14.6
const T_TITHE_FLIGHT := [2.0, 15.0] # mammon_tithe_throw: the glob leaves his hand, lands
const T_TITHE_RADIUS := 2.2 # the kit's puddle radius
const T_POOL_FADE := 121.0 # mammon_tithe_pool: the puddle erodes 121-131
const T_PYRE_LAND := 10.0 # mammon_pyre_cast: the slam
const T_PYRE_RADIUS := 5.0
const T_PYRE_WAVE := 10.0 / 30.0 # the ring reaches the edge in 0.33 s (ease out, power 2.2)
const T_PYRE_HIT_ANGLE := -71.6 # where the kit's clean enemy stood
const T_PUDDLE_RADIUS := 1.3 # mammon_pyre_puddlefire: the kit's burning puddle
const T_PUDDLE_OUT := 107.0 # its flames die down 107-116
const T_PUDDLE_BURN := 0.8 # seconds a lit pool burns before its flames die down

## One clip playing: {Fx: ToonEffect, Hold: frame it freezes on (-1 none), End: frame it is freed on,
## Ride: Callable(fx) run every frame (or empty), Until: module-clock time it leaves its loop (-1 none)}.
var _toon_runs: Array = []
var _toon_pools: Dictionary = {} # pool id -> run
var _toon_statuses: Dictionary = {} # "cid/key" -> run (Oil, Toxin, Frost, Burning)
var _toon_statues: Dictionary = {} # cid -> run
var _toon_casts: Dictionary = {} # cid -> run (the pyre's hand fire)
var _last_pyre: Dictionary = {"At": -1e9, "Centre": Vector3.ZERO, "Radius": 7.5} # the last ring, for lit puddles
var _toon_warmed := false


## Plays export `id` at `at` (dropped on the floor), its +X turned along `aim`, showing only the pieces `keep`
## accepts (all if empty). Returns the run.
func _play(id: String, at: Vector3, aim: Vector3, scale = TOON_SCALE, keep := Callable()) -> Dictionary:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	var e := ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)
	if keep.is_valid():
		e.isolate(keep)
	var run := {"Fx": e, "Hold": -1.0, "End": 1e9, "Ride": Callable(), "Until": -1.0}
	_toon_runs.append(run)
	return run


## A keep-filter for ToonEffect.isolate: every piece whose name contains none of `words`.
static func _without(words: Array) -> Callable:
	return func(n: String) -> bool:
		for w in words:
			if n.contains(w):
				return false
		return true


## Moves a run on to frame `from` (out of its loop), freed at `end` (null: when the clip ends).
static func _seek(run, from: float, end = null) -> void:
	if not (run is Dictionary) or not is_instance_valid(run.Fx):
		return
	var e: ToonEffect = run.Fx
	run.Hold = -1.0
	run.Until = -1.0
	e.looping = false
	if end != null:
		run.End = end
	if e.current_frame() < from:
		e.start_frame = from


static func _free_run(run) -> void:
	if run is Dictionary and is_instance_valid(run.Fx):
		run.Fx.queue_free()


func _step_toon() -> void:
	for i in range(_toon_runs.size() - 1, -1, -1):
		var run: Dictionary = _toon_runs[i]
		var e = run.Fx
		if not is_instance_valid(e) or e.is_queued_for_deletion():
			_toon_runs.remove_at(i)
			continue
		var f: float = e.current_frame()
		if run.Hold > 0.0 and f >= run.Hold:
			e.speed = 0.0
			e.start_frame = run.Hold
		if run.Until >= 0.0 and _now() >= run.Until:
			run.Until = -1.0
			e.finish()
		if run.Ride.is_valid():
			run.Ride.call(e)
		if f >= run.End:
			e.queue_free()
			_toon_runs.remove_at(i)


## Once a player's body is in: every export drawn once, tiny, under the floor, so the shaders compile now and
## the first cast doesn't stall. PlutusFx does it for every export when its own exports are on.
func _warm_toon() -> void:
	if _toon_warmed or PlutusFx.USE_TOON or not fx.is_inside_tree():
		return
	var me = fx.client.local_body() if fx.client else null
	if me == null:
		return
	_toon_warmed = true
	ToonEffect.prewarm_render(fx, _ground(me.global_position, -1.5))


## His Blender body (Combatant._toon_body), or null.
static func _toon_body_of(c: Combatant) -> Node3D:
	if c == null or c.body == null:
		return null
	return c.body.get_node_or_null("ToonBody") as Node3D


## The kit's Mammon frame on the real one: his Blender body's own transform, else his feet turned to his facing.
func _body_frame(c: Combatant) -> Transform3D:
	var model := _toon_body_of(c)
	if model:
		return model.global_transform
	var d := _flat(FxLib.look(c.global_transform))
	return Transform3D(Basis(UP, atan2(-d.x, -d.z) + PI / 2.0).scaled(Vector3.ONE * TOON_SCALE), _ground(c.global_position))


static func _arc(from: Vector3, to: Vector3, height: float, u: float) -> Vector3:
	return from.lerp(to, u) + UP * 4.0 * height * u * (1.0 - u)


## The aim that turns a piece authored `authored_deg` off the kit's +X so that direction lands on `d`.
static func _aim_from(d: Vector3, authored_deg: float) -> Vector3:
	return d.rotated(UP, -deg_to_rad(authored_deg))


## Seconds until the pyre's ring (ease out, power 2.2, 0.33 s to the edge) reaches `distance` of `radius`.
static func _wave_delay(distance: float, radius: float) -> float:
	var u := 1.0 - pow(1.0 - clampf(distance / maxf(radius, 0.1), 0.0, 1.0), 1.0 / 2.2)
	return u * T_PYRE_WAVE


## A looping on-body piece for a status: spawned on the first application, held in its loop while the status
## lasts (a re-application extends it), then played out.
func _toon_status(c: Combatant, key: String, id: String, duration: float, hide: Array, scale: Vector3) -> void:
	var k := "%d/%s" % [c.cid, key]
	var run = _toon_statuses.get(k)
	if run != null and is_instance_valid(run.Fx) and run.Fx.looping:
		run.Until = maxf(run.Until, _now() + duration)
		return
	run = _play(id, _ground(c.global_position), _flat(FxLib.look(c.global_transform)), scale, _without(hide))
	run.Fx.follow = c
	run.Fx.looping = true
	run.Until = _now() + duration
	_toon_statuses[k] = run


func _toon_end_status(c: Combatant, key: String) -> void:
	var k := "%d/%s" % [c.cid, key]
	var run = _toon_statuses.get(k)
	_toon_statuses.erase(k)
	if run != null and is_instance_valid(run.Fx):
		run.Until = -1.0
		run.Fx.finish(true)


# ----------------------------------------------------------------------- Gilded Rend (LMB)

## The crescent rides him (alternating sides); a coin pop on each enemy hit.
func _toon_rend(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	if caster == null:
		return
	var side: int = -_swing_side.get(caster.cid, -1)
	_swing_side[caster.cid] = side
	var d := _flat(data.Direction)
	var swing := _play("mammon_rend_swing%d" % (0 if side > 0 else 1), _ground(caster.global_position), d, REND_TOON_SCALE)
	swing.Fx.follow = caster
	for target in _cids(data.get("Hits")):
		_play("mammon_rend_target", _ground(target.global_position), d)


# ----------------------------------------------------------------------- Coin Rush (SPACE)

## The kit's dash stretched along the real one (oil kick-off, ghosts, streaks, coins, skid stay on the path).
func _toon_rush(data: Dictionary) -> void:
	var from := _ground(data.From)
	var travel := _ground(data.To) - from
	var stretch := clampf(travel.length() / T_RUSH_LENGTH, 0.6, 3.0)
	_play("mammon_rush", from, _flat(travel), Vector3(stretch, TOON_SCALE, TOON_SCALE))


# ----------------------------------------------------------------------- Alchemist's Gamble (RMB)
# The picker over his head stays the Godot one (_new_picker): its lit flask follows the server's shuffle clock,
# which the kit's slowing selector can't.

func _toon_gamble_thrown(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var pick: String = data.Pick
	if caster != null:
		_close_picker(caster, pick)
	var from: Vector3 = data.From + Vector3(0, 4.6, 0) # out of the picker plate
	var to := _ground(data.Position, 0.6)
	var height := T_GAMBLE_HEIGHT + (to - from).length() * 0.06
	var span: float = T_GAMBLE_FLIGHT[1] - T_GAMBLE_FLIGHT[0]
	var run := _play("mammon_gamble_throw_" + pick.to_lower(), from, _flat(to - from))
	run.Fx.speed = span / T_FPS / maxf(float(data.FlightTime), 0.05)
	run.End = T_GAMBLE_FLIGHT[1] + 1.0
	run.Ride = func(e: ToonEffect):
		e.global_position = _arc(from, to, height, clampf((e.current_frame() - T_GAMBLE_FLIGHT[0]) / span, 0.0, 1.0))
	run.Ride.call(run.Fx)


func _toon_gamble_landed(data: Dictionary) -> void:
	var at := _ground(data.Position)
	var pick: String = data.Pick
	var caster := fx.combatant(data.get("Caster"))
	var d := _flat(at - caster.global_position) if caster != null else Vector3(0, 0, -1)
	_play("mammon_gamble_" + pick.to_lower(), at, _aim_from(d, T_GAMBLE_ANGLE.get(pick, 0.0)), float(data.Radius) / T_GAMBLE_RADIUS)
	if pick == "Explosion":
		_shake(at, 0.35, 0.25)
	for target in _cids(data.get("Hits")):
		var td := _flat(target.global_position - at)
		if pick == "Explosion":
			_play("mammon_gamble_explosion_target", _ground(target.global_position), td)
		elif pick == "Poison":
			_glow(target, "Toxin", Color8(80, 205, 105), 0.4, _rgb(K.PoisonPuff[2]), 4.2)
			_toon_status(target, "Toxin", "mammon_gamble_poison_target", 4.2, ["Toxin"], BODY_FIT)
		else:
			_glow(target, "Frost", Color8(105, 185, 255), 0.4, WHITE, 3.0)
			_toon_status(target, "Frost", "mammon_gamble_slow_target", 3.0, ["Chill"], BODY_FIT)


# ----------------------------------------------------------------------- Midas Hoard (Q)

## The gold shell climbs his body (riding his Blender body), heal rings and coins; it has cracked by the time
## the burst comes (held there if the burst is late).
func _toon_statue_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	if caster == null:
		return
	var cid := caster.cid
	var duration := maxf(float(data.Duration), 0.1)
	_free_run(_toon_statues.get(cid))
	var run := _play("mammon_hoard", _ground(caster.global_position), _flat(FxLib.look(caster.global_transform)))
	run.Fx.speed = (T_HOARD_BOOM - 2.0) / T_FPS / duration
	run.Hold = T_HOARD_BOOM - 1.0
	run.Ride = func(e: ToonEffect):
		var c := fx.combatant(cid)
		if _valid(c):
			e.global_transform = _body_frame(c)
	run.Ride.call(run.Fx)
	_toon_statues[cid] = run
	_later(duration + 0.8, func(): # in case the burst is lost
		if is_same(_toon_statues.get(cid), run):
			_toon_statues.erase(cid)
			_free_run(run))


func _toon_statue_burst(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	_free_run(_toon_statues.get(cid))
	_toon_statues.erase(cid)
	var centre := _ground(data.Position)
	var caster := fx.combatant(cid)
	var d := _flat(FxLib.look(caster.global_transform)) if caster != null else Vector3(0, 0, -1)
	_play("mammon_hoard_burst", centre, d, T_HOARD_BURST_SCALE)
	for target in _cids(data.get("Hits")):
		_play("mammon_hoard_target", _ground(target.global_position), _flat(target.global_position - centre))
	_shake(centre, 0.6, 0.3)
	_hit_stop(0.05)


## Hits on the gold spark off it.
func _toon_immune(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if target == null or not target.status_active("Gilded"):
		return
	var out := _around()
	_play("mammon_hoard_tink", _ground(target.global_position) + out * 0.9 * TOON_SCALE, _aim_from(out, T_HOARD_TINK_ANGLE))


# ----------------------------------------------------------------------- Black Tithe (E)

## The fling at his hand, and the glob carried along the real lob.
func _toon_oil_thrown(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var feet := _ground(data.From)
	var to := _ground(data.Position)
	var d := _flat(to - feet)
	var span: float = T_TITHE_FLIGHT[1] - T_TITHE_FLIGHT[0]
	var speed := span / T_FPS / maxf(float(data.FlightTime), 0.05)
	var fling := _play("mammon_tithe_throw", feet, d, TOON_SCALE, func(n: String): return n.contains("Fling"))
	fling.Fx.speed = speed
	fling.End = T_TITHE_FLIGHT[0] + 4.0
	if caster != null:
		fling.Fx.follow = caster
	var from := feet + d * 1.4 + UP * 3.4 # his hand (the kit's 0.7 ahead, 1.7 up)
	var height := 5.0 + (to - from).length() * 0.05
	var glob := _play("mammon_tithe_throw", from, d, TOON_SCALE, func(n: String): return not n.contains("Fling"))
	glob.Fx.speed = speed
	glob.End = T_TITHE_FLIGHT[1] + 1.0
	glob.Ride = func(e: ToonEffect):
		e.global_position = _arc(from, to, height, clampf((e.current_frame() - T_TITHE_FLIGHT[0]) / span, 0.0, 1.0))
	glob.Ride.call(glob.Fx)


func _toon_pool_created(data: Dictionary) -> void:
	var id = data.Id
	var run := _play("mammon_tithe_pool", _ground(data.Position), _around(), float(data.Radius) / T_TITHE_RADIUS)
	run.Fx.looping = true # the puddle bloops in its loop until OilPoolEnded
	_toon_pools[id] = run
	_later(float(data.get("Duration", 5.0)) + 1.0, func(): # in case the end is lost
		if is_same(_toon_pools.get(id), run):
			_toon_pools.erase(id)
			_seek(run, T_POOL_FADE))


func _toon_pool_ended(data: Dictionary) -> void:
	var run = _toon_pools.get(data.get("Id"))
	_toon_pools.erase(data.get("Id"))
	if run == null or not is_instance_valid(run.Fx):
		return
	var e: ToonEffect = run.Fx
	if data.get("Reason") != "Ignited":
		_seek(run, T_POOL_FADE)
		return
	# a pyre lights it as its ring reaches the puddle's edge (the server ends the pool, then sends AreaImpact)
	_later(0.05, func():
		if not is_instance_valid(e):
			return
		var delay := 0.0
		if _now() - float(_last_pyre.At) < 0.3:
			var off: Vector3 = e.global_position - _last_pyre.Centre
			off.y = 0.0
			delay = _wave_delay(maxf(off.length() - e.scale.x * T_TITHE_RADIUS, 0.0), _last_pyre.Radius)
		_later(delay, _toon_pool_lit.bind(run)))


## Set alight: the oil glows hot (the puddle shader's heat), the kit's burning-puddle flames spread over it, then
## die down as the puddle dissolves.
func _toon_pool_lit(run: Dictionary) -> void:
	if not is_instance_valid(run.Fx):
		return
	var e: ToonEffect = run.Fx
	var puddle := e.find_child("MCH_Tithe_Puddle", true, false) as GeometryInstance3D
	var lit_at := _now()
	run.Ride = func(_e: ToonEffect):
		if is_instance_valid(puddle):
			puddle.set_instance_shader_parameter("heat", clampf((_now() - lit_at) / 0.1, 0.0, 1.0))
	var s := e.scale.x * T_TITHE_RADIUS / T_PUDDLE_RADIUS
	var fire := _play("mammon_pyre_puddlefire", e.global_position, _around(), Vector3(s, TOON_SCALE, s))
	_later(T_PUDDLE_BURN, func():
		_seek(fire, T_PUDDLE_OUT)
		_seek(run, T_POOL_FADE))


## Oiled: the Godot glow (black, violet edge) and the kit's drips and swirl riding them (its capsule coat hidden).
func _toon_oiled(c: Combatant, duration: float) -> void:
	if not _valid(c):
		return
	_glow(c, "Oil", Color8(16, 10, 24), 0.12, _neon(K.OilSheen[0]), duration)
	_toon_status(c, "Oil", "mammon_tithe_target", duration, ["EnemyOil_Coat"], BODY_FIT)


# ----------------------------------------------------------------------- Gilded Pyre (R)

## Fire gathering over his head through the wind-up, reaching the slam as the cast ends.
func _toon_pyre_cast(root: Combatant, duration: float) -> void:
	_free_run(_toon_casts.get(root.cid))
	var run := _play("mammon_pyre_cast", _ground(root.global_position), _flat(FxLib.look(root.global_transform)))
	run.Fx.follow = root
	run.Fx.speed = (T_PYRE_LAND - 1.0) / T_FPS / maxf(duration, 0.05)
	_toon_casts[root.cid] = run


func _toon_pyre(data: Dictionary) -> void:
	var centre := _ground(data.Position)
	var radius: float = data.Radius
	_last_pyre = {"At": _now(), "Centre": centre, "Radius": radius}
	_play("mammon_pyre", centre, Vector3(1, 0, 0), radius / T_PYRE_RADIUS)
	_shake(centre, 0.6, 0.32)
	_hit_stop(0.04)
	# each enemy's pop as the ring reaches it
	for target in _cids(data.get("Hits")):
		var off: Vector3 = target.global_position - centre
		off.y = 0.0
		_later(_wave_delay(off.length(), radius), func():
			if _valid(target):
				_play("mammon_pyre_target", _ground(target.global_position), _aim_from(_flat(off), T_PYRE_HIT_ANGLE)))


## Ignited: the oil goes up (the coat ends), the kit's engulfing flames burn on them while it lasts.
func _toon_ignited(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if target == null:
		return
	_clear_oil(target)
	_toon_end_status(target, "Oil")
	var duration: float = data.get("Duration", 5)
	var delay := 0.0
	var source := fx.combatant(data.get("Source"))
	if source != null and data.get("AbilityId") == "GildedPyre":
		var off := target.global_position - source.global_position
		off.y = 0.0
		delay = _wave_delay(off.length(), Defs.ability("GildedPyre").Area.Radius)
	_later(delay, func():
		if not _valid(target):
			return
		_glow(target, "Burning", _rgb([255, 140, 50]), 0.6, _rgb(K.Flame[2]), duration)
		_toon_status(target, "Burning", "mammon_pyre_ignite_target", duration, [], BURN_FIT))


func _toon_handle(kind: String, data: Dictionary):
	var ability = data.get("AbilityId")
	if kind == "ConeStrike" and ability == "GildedRend":
		_toon_rend(data)
		return true
	elif kind == "Dash" and RUSH_DASHES.has(ability):
		_toon_rush(data)
		return true
	elif kind == "CastStarted" and ability == "GildedPyre":
		var root := fx.combatant(data.get("Caster"))
		if root != null:
			_toon_pyre_cast(root, data.Duration)
		return false # the generic cast bar and target preview still show
	elif kind == "CastCancelled" or kind == "Interrupted":
		var cid := int(data.get("Target", 0))
		_free_run(_toon_casts.get(cid))
		_toon_casts.erase(cid)
		return null # (the picker closes as before)
	elif kind == "GambleThrown":
		_toon_gamble_thrown(data)
		return true
	elif kind == "GambleLanded":
		_toon_gamble_landed(data)
		return true
	elif kind == "StatueStarted":
		_toon_statue_started(data)
		return true
	elif kind == "StatueBurst":
		_toon_statue_burst(data)
		return true
	elif kind == "Immune":
		_toon_immune(data)
		return false
	elif kind == "OilThrown":
		_toon_oil_thrown(data)
		return true
	elif kind == "OilPoolCreated":
		_toon_pool_created(data)
		return true
	elif kind == "OilPoolEnded":
		_toon_pool_ended(data)
		return true
	elif kind == "StatusApplied" and data.get("Status") == "Oiled":
		var target := fx.combatant(data.get("Target"))
		if target != null:
			_toon_oiled(target, data.Duration)
		return false
	elif kind == "Ignited":
		_toon_ignited(data)
		return true
	elif kind == "AreaImpact" and ability == "GildedPyre":
		_toon_pyre(data)
		return true
	elif kind == "Death":
		var target := fx.combatant(data.get("Target"))
		if target != null:
			for key in ["Oil", "Toxin", "Frost", "Burning"]:
				_toon_end_status(target, key)
			_free_run(_toon_statues.get(target.cid))
			_toon_statues.erase(target.cid)
	return null # the Roblox-mesh port draws it (the picker, Death's glows)


# ======================================================================= events
const RUSH_DASHES := {"CoinRush": true}


func _destroy_picker(cid: int) -> void:
	var picker = _pickers.get(cid)
	if picker != null:
		_pickers.erase(cid)
		if is_instance_valid(picker.Gui):
			picker.Gui.queue_free()


## Draws the event if it is one of Mammon's; returns true when it replaces the generic effect.
func handle(kind: String, data: Dictionary) -> bool:
	if USE_TOON:
		var drawn = _toon_handle(kind, data)
		if drawn != null:
			return drawn
	var ability = data.get("AbilityId")
	if kind == "Dash":
		if ability == "GildedRend":
			_rend_dash(data)
			return true
		elif RUSH_DASHES.has(ability):
			_rush(data)
			return true
	elif kind == "ConeStrike" and ability == "GildedRend":
		_rend_slash(data)
		return true
	elif kind == "CastStarted":
		var root := fx.combatant(data.get("Caster"))
		if root != null and ability == "GildedPyre":
			_pyre_cast(root, data.Duration, Defs.ability("GildedPyre").Area.Radius)
		return false # the generic cast bar and target preview still show
	elif kind == "CastCancelled" or kind == "Interrupted":
		_destroy_picker(int(data.get("Target", 0)))
	elif kind == "ToggleStarted" and ability == "AlchemistsGamble":
		var root := fx.combatant(data.get("Caster"))
		if root != null:
			_new_picker(root, root, data.StartedAt, data.Interval, data.Duration)
		return true
	elif kind == "ToggleEnded" and ability == "AlchemistsGamble":
		# stopped without a throw (timed out, cancelled, died): the plate shrinks away
		var cid := int(data.get("Caster", 0))
		var picker = _pickers.get(cid)
		if picker != null and data.get("Reason") != "Used":
			_pickers.erase(cid)
			var plate: Control = picker.Plate
			_animate(0.12, func(t: float):
				if is_instance_valid(plate):
					plate.scale = Vector2.ONE * (1.0 - t)
				if t >= 1.0:
					if is_instance_valid(picker.Gui):
						picker.Gui.queue_free())
		return true
	elif kind == "GambleThrown":
		_gamble_thrown(data)
		return true
	elif kind == "GambleLanded":
		_gamble_landed(data)
		return true
	elif kind == "StatueStarted":
		_statue_started(data)
		return true
	elif kind == "StatueBurst":
		_statue_burst(data)
		return true
	elif kind == "Immune":
		_immune(data)
	elif kind == "OilThrown":
		_oil_thrown(data)
		return true
	elif kind == "OilPoolCreated":
		_oil_pool_created(data)
		return true
	elif kind == "OilPoolEnded":
		_oil_pool_ended(data)
		return true
	elif kind == "StatusApplied" and data.get("Status") == "Oiled":
		var target := fx.combatant(data.get("Target"))
		if target != null:
			_coat_in_oil(target, data.Duration)
	elif kind == "Ignited":
		_ignited(data)
		return true
	elif kind == "AreaImpact" and ability == "GildedPyre":
		_pyre_burst(data)
		return true
	elif kind == "Death":
		var target := fx.combatant(data.get("Target"))
		if target != null:
			_clear_oil(target)
			for key in ["Gilded", "Toxin", "Frost", "Burning"]:
				_unglow(target, key)
	return false
