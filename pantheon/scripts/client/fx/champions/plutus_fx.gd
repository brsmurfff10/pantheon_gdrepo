class_name PlutusFx
extends RefCounted
## Plutus' kit in the Myth toon style (vfx/PlutusToon: README.md beat by beat, sheets/ the reference renders),
## built from the PlcFx_ meshes. Port of PlutusFx.module.lua (+ PlutusToonMeshes). Style rules: hard colour
## bands, never gradients (only white and core parts glow in Neon, the rest is SmoothPlastic); every solid
## sits on its Ink hull; sapphire and violet crystals alternate; nothing pops out of existence; white
## flashes stay smaller than a body, rings are thin; statuses and shields wrap the body (fx.set_glow).
## Sizes on the body are the kit's (a 2.5-stud stand-in) times SCALE; sizes on the floor are in studs.
##
## The router hands every combat event to handle() first; it returns true for the events drawn here.
##   Covetous Staff (LMB)    ConeStrike: the crescent (stages S0..S3) tilted 18 degrees over its ink, a violet
##                           echo a frame behind, glints off the rim; step 2 mirrored. Dash (the pierce): a
##                           crystal lance ahead of the staff, a trail, two ghosts, streak beams; DashCollided.
##   Crystal Barrage (RMB)   ChannelStarted: motes into the staff head. ProjectileSpawned/Ended: crystal shards
##                           with twin trails. MarkStacks: a crystal sticks in the enemy and a pip fills; the
##                           third bursts seven spikes out of them.
##   Burrow (SPACE)          BurrowStarted: slabs heave and he is gone; rocks hop along his tunnel.
##                           BurrowSurfacing: the area that will erupt. BurrowSurfaced: the eruption, stun glow,
##                           gem chips into him, the crystal shield coat and its plates.
##   Crystal Bulwark (Q)     WallRaised: 22 pillars rise in a sweep, slabs tilt up outside; shots that strike it
##                           shatter and the pillar pulses. WallLowered: they sink.
##   Avarice Aura (E)        ZoneCreated: the field rises round him and follows him, pulse rings, motes, six
##                           orbiting gems; enemies inside glow violet with a -20% tag. ZoneEnded.
##   Shatterquake (R)        ConeStrike: rows of heaving slabs and crystal spikes along the cone. Crystallizing:
##                           bands climb the enemy; StatusApplied Petrified: crystal shell until it clears.
## Every effect runs on the module's own clock (time_scale, advance(), held still during hit-stop).

## Draw the kit with the Blender exports (res://assets/vfx/plutus_*, played by ToonEffect: see "the Blender
## exports" below) and give Plutus his Blender body (Combatant._toon_body). false: the Roblox-mesh port.
const USE_TOON := true
const PREFIX := "PlcFx_"
const SPARKLE := "rbxassetid://139504827476109" # four-point star
const SOFT := "rbxassetid://111795129603891" # soft round glow
const SHOCK := "rbxassetid://134389549587360" # shockwave ring

# ======================================================================= PlutusToonMeshes
# O = where each mesh's bounding-box centre sits in its model (Roblox axes, -Z forward, studs).
const O := {
	"CleaveS0B1": [-1.285, 1.204, -0.938], "CleaveS0B2": [-1.017, 1.208, -1.473], "CleaveS0B3": [-1.118, 1.212, -1.618],
	"CleaveS0Ink": [-1.208, 1.17, -1.364],
	"CleaveS1B0": [-1.667, 1.2, -1.201], "CleaveS1B1": [-0.636, 1.204, -1.732], "CleaveS1B2": [0.115, 1.208, -1.625],
	"CleaveS1B3": [0.4, 1.212, -1.841], "CleaveS1Ink": [-0.403, 1.17, -1.524],
	"CleaveS2B0": [-0.297, 1.2, -2.029], "CleaveS2B1": [0.636, 1.204, -1.369], "CleaveS2B2": [1.424, 1.208, -1.27],
	"CleaveS2B3": [1.437, 1.212, -1.264], "CleaveS2Ink": [0.413, 1.17, -1.504],
	"CleaveS3B0": [1.243, 1.2, -1.665], "CleaveS3B1": [1.516, 1.204, -1.22], "CleaveS3B2": [1.908, 1.208, -0.868],
	"CleaveS3Ink": [1.291, 1.17, -1.417],
	"Shard": [0, 0, -0.188], "ShardInk": [0, 0, -0.188], "ShardCore": [0, 0, -0.093],
	"Lance": [0, 0, -0.375], "LanceInk": [0, 0, -0.375], "LanceCore": [0, 0, -0.225],
	"Crystal": [0, 0.5, 0], "CrystalInk": [0, 0.503, 0],
	"Pillar": [0, 1.212, 0], "PillarInk": [0, 1.213, 0],
	"Gem": [0, -0.165, 0], "GemInk": [0, -0.166, 0],
	"Slab": [-0.002, 0.072, -0.008], "SlabInk": [-0.002, 0.071, -0.007],
	"Slab2": [0, 0.084, -0.002], "Slab2Ink": [0, 0.086, -0.002],
	"Rock": [0.028, 0.02, 0.114], "RockInk": [0.028, 0.02, 0.114],
	"Band": [0, 0.14, 0], "BandInk": [0, 0.14, 0],
	"Spark": [0, 0, 0], "Chip": [0.015, 0.06, 0], "Ring": [0, 0, 0], "PulseRing": [0, 0, 0],
	"AuraHem": [0, 0.07, 0], "AuraWall": [0, 0.481, 0], "AuraCrown": [0, 1.184, 0], "AuraEdge": [0, 0, 0], "AuraFill": [0, 0, 0],
}
# Colours are sRGB 0-255; Neon ones go through neon().
const K := {
	"Cleave": [[56, 89, 170], [108, 196, 249], [203, 249, 255], [255, 255, 255]], # B0..B3 (B3 Neon)
	"CleaveEcho": [[97, 48, 149], [173, 111, 237], [229, 203, 255], [255, 255, 255]], # the violet echo at 0.82 scale
	"CleaveInk": [44, 29, 63], "CleaveInkRim": [179, 124, 231],
	"Crystal": [[39, 89, 153], [89, 200, 255], [241, 255, 255]], # dark, main, light
	"CrystalViolet": [[75, 39, 134], [173, 124, 249], [241, 231, 255]],
	"Core": [241, 253, 255], "Ink": [29, 25, 39],
	"Stone": [[75, 72, 75], [149, 144, 142], [203, 199, 194]],
	"Gems": {"Ruby": [249, 80, 124], "Emerald": [89, 237, 160], "Sapphire": [108, 149, 255], "Topaz": [255, 218, 89]},
	"Trail": [[80, 137, 225], [137, 231, 255], [255, 255, 255]], # tail -> head
	"TrailViolet": [[124, 63, 188], [196, 137, 255], [246, 237, 255]],
	"Flash": [179, 243, 255], "Ring": [203, 249, 255], "RingPale": [237, 252, 255],
	"Aura": {"Hem": [231, 255, 179], "Wall": [196, 97, 231], "Crown": [170, 80, 203], "Edge": [225, 255, 170], "Fill": [170, 80, 203], "Pulse": [231, 255, 179]},
	"AuraTransparency": {"Hem": 0.1, "Wall": 0.76, "Crown": 0.86, "Edge": 0.15, "Fill": 0.95, "Pulse": 0.3},
	"ShieldCoat": [196, 246, 255], "StunCoat": [179, 237, 255], "HexCoat": [203, 118, 249], "HexGlowPlutus": [203, 255, 160],
	"HexMote": [218, 255, 149], "HexMoteDeep": [203, 108, 237],
}

const UP := Vector3.UP
const GRAVITY := 22.0
const NEON := "Neon"
const LIT := "SmoothPlastic"
# The Blender kit's stand-in is 2.5 studs tall; a Roblox character about 5.
const SCALE := 2.0
const WHITE := Color(1, 1, 1)

# Neon brightens what it is given steeply (measured in the Roblox arena), so Neon colours go through its inverse.
const NEON_COMPENSATE := true
const NEON_CURVE := [[0, 0], [20, 2], [40, 8], [60, 32], [80, 82], [100, 146], [120, 198], [140, 241], [160, 255]]

const GEM_ORDER := ["Ruby", "Emerald", "Sapphire", "Topaz", "Ruby", "Sapphire"]
const DUST := Color(168 / 255.0, 160 / 255.0, 150 / 255.0)
const ORANGE := Color(1.0, 170 / 255.0, 80 / 255.0)

# The flat cards are small in the kit (a Chip is 0.48 tall, a Spark 0.4): `size` below is in studs.
const CHIP_UNIT := 1.0 / 0.48
const SPARK_UNIT := 1.0 / 0.4

const CLEAVE_Y := 1.2 # the crescent's height above his feet in the kit
const CLEAVE_TILT := deg_to_rad(18.0)
const CLEAVE_STAGE := 1.0 / 30.0 # one 30 fps frame each
const ECHO_SCALE := 0.82
const SHARD_SCALE := 2.2
const PILLAR_SCALE := 1.25
const PILLAR_STRETCH := Vector3(1, 1.65, 1)
const AURA_PARTS := ["AuraHem", "AuraWall", "AuraCrown", "AuraEdge", "AuraFill"]
const AURA_KEY := {"AuraHem": "Hem", "AuraWall": "Wall", "AuraCrown": "Crown", "AuraEdge": "Edge", "AuraFill": "Fill"}
const AURA_STRETCH := 1.6 # the field's height on a Roblox body
const QUAKE_SPEED := 40.0
const BAND_SCALE := SCALE * 1.45
# The Godot stand-in body is a 2-stud-wide box (legs 1.9 x 1.0, torso 2.0 x 1.0): at the Roblox size the
# collars sat inside it and only their spikes showed, so they (and the spikes on them) are widened to clear it.
const BAND_FIT := 1.3
# BillboardGui pixels -> studs for the labels and pips.
const PX := 0.05

var fx: FxWorld
## False when some meshes could not be loaded; the router then keeps the generic effects.
var ready := false
## The effect clock's rate: 0 freezes every Plutus effect (step it with advance()).
var time_scale := 1.0

var INK: Color
var CLEAVE_INK: Color
var SAPPHIRE: Array = K.Crystal
var VIOLET: Array = K.CrystalViolet
var STONE: Array = K.Stone
var CLEAVE_BANDS: Array = []
var ECHO_BANDS: Array = []

# ---- the effect clock (it holds still during hit-stop)
var _clock := 0.0
var _hold := 0.0
var _timers: Array = [] # [{At, Fn}]
var _pieces: Array = [] # [Piece]

# ---- per-combatant state, keyed by cid (Roblox: weak tables keyed by Model)
var _glow_tokens: Dictionary = {} # cid -> {key: token}
var _lances: Dictionary = {} # caster cid -> Lance
var _shots: Dictionary = {} # projectile id -> Shot
var _marked: Dictionary = {} # target cid -> Marked
var _burrowing: Dictionary = {} # caster cid -> token while underground
var _walls: Dictionary = {} # wall id -> Wall
var _auras: Dictionary = {} # zone id -> Aura
var _hexed: Dictionary = {} # cid -> {Aura, Label, Motes}
var _encased: Dictionary = {} # target cid -> Encased


func init(world: FxWorld) -> void:
	fx = world
	ready = FxLib.load_library(PREFIX, O.keys()) or USE_TOON
	if USE_TOON:
		ToonEffect.prewarm_load() # the reels load on threads now, not on the first cast
	INK = _rgb(K.Ink)
	CLEAVE_INK = _rgb(K.CleaveInk)
	CLEAVE_BANDS = []
	ECHO_BANDS = []
	for i in range(4):
		var lit := i < 3
		CLEAVE_BANDS.append({"Color": _rgb(K.Cleave[i]) if lit else _neon(K.Cleave[i]), "Material": LIT if lit else NEON, "Transparency": 0.0})
		ECHO_BANDS.append({"Color": _rgb(K.CleaveEcho[i]) if lit else _neon(K.CleaveEcho[i]), "Material": LIT if lit else NEON, "Transparency": 0.0})
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(dt: float):
		if time_scale > 0.0:
			_step(dt * time_scale)
		if USE_TOON:
			_warm_toon()
			_step_toon()


# ======================================================================= colour

static func _neon_channel(v: float) -> float:
	v *= 0.86
	for i in range(1, NEON_CURVE.size()):
		var a: Array = NEON_CURVE[i - 1]
		var b: Array = NEON_CURVE[i]
		if v <= b[1]:
			return a[0] + (b[0] - a[0]) * (v - a[1]) / maxf(b[1] - a[1], 1)
	return 160.0


static func _rgb(c: Array) -> Color:
	return Color8(int(c[0]), int(c[1]), int(c[2]))


## FxPart's Neon now follows Roblox's measured curve (FxPart.neon_emission), so Neon colours go through its
## inverse as in the Luau (NEON_COMPENSATE false shows them as given).
static func _neon(c: Array) -> Color:
	if not NEON_COMPENSATE:
		return _rgb(c)
	return Color8(int(round(_neon_channel(c[0]))), int(round(_neon_channel(c[1]))), int(round(_neon_channel(c[2]))))


func _crystal_of(i: int) -> Array:
	return VIOLET if i % 2 == 0 else SAPPHIRE


# ======================================================================= time

func _now() -> float:
	return _clock


func _later(seconds: float, fn: Callable) -> void:
	_timers.append({"At": _clock + seconds, "Fn": fn})


func _expire(node: Node, seconds: float) -> void:
	var ref: WeakRef = weakref(node)
	_later(seconds, func():
		var n = ref.get_ref()
		if n != null:
			n.queue_free())


## Runs fn(t) every frame for `duration` seconds (t from 0 to 1, on the effect clock), then done().
func _animate(duration: float, fn: Callable, done := Callable()) -> void:
	var born := _now()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := minf((_now() - born) / maxf(duration, 1e-6), 1.0)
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


static func _sine_out(t: float) -> float:
	return sin(t * PI / 2.0)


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
	for _i in range(maxi(int(round(seconds * 60.0)), 1)):
		_step(1.0 / 60.0)


# ======================================================================= combatants
# A root: {C, P, T}. P/T keep the last position and frame once the combatant is gone (as a destroyed
# Roblox part keeps its CFrame), so closures can keep reading it.

func _root(cid) -> Dictionary:
	var c := fx.combatant(cid)
	if c == null:
		return {}
	return {"C": c, "P": c.global_position, "T": c.global_transform}


func _root_of(c: Combatant) -> Dictionary:
	if c == null:
		return {}
	return {"C": c, "P": c.global_position, "T": c.global_transform}


func _valid(r: Dictionary) -> bool:
	return not r.is_empty() and is_instance_valid(r.C) and r.C.is_inside_tree() and not r.C.removed


func _rpos(r: Dictionary) -> Vector3:
	if _valid(r):
		r.P = r.C.global_position
		r.T = r.C.global_transform
	return r.P


func _rcf(r: Dictionary) -> Transform3D:
	_rpos(r)
	return r.T


func _rlook(r: Dictionary) -> Vector3:
	return FxLib.look(_rcf(r))


func _alive(r: Dictionary) -> bool:
	return _valid(r) and not r.C.is_dead() and r.C.health() > 0.0


func _is_plutus(cid) -> bool:
	var c := fx.combatant(cid)
	return c != null and c.champion_id == "Plutus"


func _cid(r: Dictionary) -> int:
	return int(r.C.cid) if _valid(r) else -1


# ======================================================================= meshes

func _size(mesh_name: String) -> Vector3:
	return FxLib.template(PREFIX, mesh_name).get("Size", Vector3.ONE)


func _mesh(mesh_name: String, color: Color, transparency: float, material = null) -> FxPart:
	var part := fx.mesh(PREFIX, mesh_name)
	part.material = material if material != null else LIT
	# MeshLibrary makes every clone DoubleSided (only ink() turns it off). The flat cards and the aura's walls
	# already carry both faces (coplanar copies, which z-fight drawn double-sided), so they stay single-sided;
	# open shells such as the Band collar need it, or the far half of the ring is culled away
	part.double_sided = not _two_faced(mesh_name)
	part.color = color
	part.transparency = transparency
	return part


## Meshes whose geometry already has a face on each side (data/vfx/PlcFx.json): the flat cards, the
## crescent stages and the aura field's parts.
static func _two_faced(mesh_name: String) -> bool:
	return mesh_name.begins_with("Cleave") or mesh_name.begins_with("Aura") \
		or mesh_name in ["Ring", "PulseRing", "Chip", "Spark"]


## The ink outline hull of a mesh: single-sided, so only its rim shows round the body.
func _ink(mesh_name: String, color = null) -> FxPart:
	var part := _mesh(mesh_name + "Ink", color if color != null else INK, 0.0, LIT)
	part.double_sided = false
	return part


## A solid piece and its outline.
func _toon(mesh_name: String, color: Color, material = null, transparency := 0.0) -> Array:
	return [_mesh(mesh_name, color, transparency, material), _ink(mesh_name)]


## A crystal-like solid in one of the two crystal colours (`tone` 1 dark, 2 main, 3 light).
func _crystal_piece(mesh_name: String, palette: Array, tone := 2) -> Array:
	return _toon(mesh_name, _rgb(palette[tone - 1]))


## Puts parts at `frame` (their model origin), honouring each mesh's offset, scaled (and stretched per axis).
func _place(parts: Array, frame: Transform3D, scale: float, stretch = null) -> void:
	var s: Vector3 = stretch if stretch != null else Vector3.ONE
	for p in parts:
		if not is_instance_valid(p):
			continue
		var n: String = p.mesh_name
		var o: Array = O.get(n, [0, 0, 0])
		p.size = _size(n) * scale * s
		p.cframe = frame * FxLib.cfxyz(o[0] * scale * s.x, o[1] * scale * s.y, o[2] * scale * s.z)


static func _destroy_all(parts: Array) -> void:
	for p in parts:
		if is_instance_valid(p):
			p.queue_free()


func _holder(frame: Transform3D) -> FxPart:
	var part := fx.holder(frame, 0.2)
	part.name = "PlutusFx"
	return part


static func _flat(direction: Vector3) -> Vector3:
	var d := Vector3(direction.x, 0, direction.z)
	return d.normalized() if d.length() > 0.01 else Vector3(0, 0, -1)


static func _around() -> Vector3:
	var a := randf() * TAU
	return Vector3(cos(a), 0, sin(a))


static func _ground(position: Vector3, lift := 0.0) -> Vector3:
	return Vector3(position.x, Config.ARENA.FloorY + lift, position.z)


func _camera_position(fallback: Vector3) -> Vector3:
	var camera := fx.camera()
	return camera.global_position if camera else fallback + Vector3(0, 40, 25)


## A frame at `at` whose +Z faces the camera (for the flat cards: sparks, chips).
func _facing_camera(at: Vector3) -> Transform3D:
	var to_camera := (_camera_position(at) - at).normalized()
	return FxLib.look_at(at, at - to_camera, UP)


## A frame at `base` whose +Y points along `along` (crystal spikes grow along their Y axis).
static func _pointing(base: Vector3, along: Vector3) -> Transform3D:
	var v := along.normalized()
	var up := Vector3.RIGHT if absf(v.y) > 0.98 else UP
	return FxLib.look_at(base, base + v, up) * FxLib.angles(-PI / 2.0, 0, 0)


## Feet of a character (its root, dropped to the floor).
func _feet(r: Dictionary) -> Vector3:
	return _ground(_rpos(r))


## Where the staff head is: a little ahead of him at the kit's 1.36 height.
func _staff_head(r: Dictionary, d: Vector3) -> Vector3:
	return _feet(r) + d * 0.55 * SCALE + UP * 1.36 * SCALE


# ======================================================================= pieces
# Every solid piece runs through here: fn(t, age) returns [frame, scale, stretch?] each frame, and it fades
# out (its transparency to 1) over the last `fade` of its life, then is removed.
# Piece = {Parts, Base, Born, Life, Fade, Fn, Gone}

func _run(parts: Array, life: float, fade: float, fn: Callable) -> Dictionary:
	var base := []
	for p in parts:
		base.append(p.transparency)
	var piece := {"Parts": parts, "Base": base, "Born": _now(), "Life": life, "Fade": fade, "Fn": fn, "Gone": false}
	_pieces.append(piece)
	var r: Array = fn.call(0.0, 0.0)
	_place(parts, r[0], maxf(r[1], 0.01), r[2] if r.size() > 2 else null)
	return piece


func _step_pieces() -> void:
	for i in range(_pieces.size() - 1, -1, -1):
		var piece: Dictionary = _pieces[i]
		var age: float = _clock - piece.Born
		var t: float = age / piece.Life
		var first = piece.Parts[0] if not piece.Parts.is_empty() else null
		if t >= 1.0 or piece.Gone or not is_instance_valid(first) or not first.is_inside_tree():
			_destroy_all(piece.Parts)
			_pieces.remove_at(i)
		else:
			var r = piece.Fn.call(t, age)
			if not (r is Array):
				piece.Gone = true
				continue
			_place(piece.Parts, r[0], maxf(r[1], 0.01), r[2] if r.size() > 2 else null)
			var fade_from: float = 1.0 - piece.Fade
			if t > fade_from:
				var u: float = (t - fade_from) / piece.Fade
				for k in range(piece.Parts.size()):
					var p = piece.Parts[k]
					if is_instance_valid(p):
						p.transparency = piece.Base[k] + (1.0 - piece.Base[k]) * u


## Thrown under gravity, tumbling (or pointing along its flight), settling on the floor.
func _fling(parts: Array, from: Vector3, velocity: Vector3, life: float, scale: float, gravity = null, align := false) -> void:
	var s := {"Position": from, "V": velocity, "Last": 0.0, "Spin": Vector3(_rand(-9, 9), _rand(-9, 9), _rand(-9, 9))}
	var g: float = gravity if gravity != null else GRAVITY
	var turn := FxLib.angles(0, randf() * TAU, 0)
	_run(parts, life, 0.35, func(t: float, age: float):
		var dt: float = age - s.Last
		s.Last = age
		s.V -= UP * g * dt
		s.V *= maxf(1.0 - 0.7 * dt, 0.0)
		s.Position += s.V * dt
		var floor_y: float = Config.ARENA.FloorY + 0.06
		if g > 0.0 and s.Position.y < floor_y:
			s.Position = Vector3(s.Position.x, floor_y, s.Position.z)
			s.V = Vector3(s.V.x * 0.35, 0, s.V.z * 0.35)
			s.Spin *= 0.6
		var grow := 0.5 + 0.5 * t / 0.12 if t < 0.12 else 1.0
		var frame: Transform3D
		if align and s.V.length() > 0.5:
			frame = FxLib.look_at(s.Position, s.Position + s.V)
		else:
			frame = FxLib.cf(s.Position) * turn * FxLib.angles(s.Spin.x * age, s.Spin.y * age, s.Spin.z * age)
		return [frame, scale * grow])


## Crystal chips (the flat Chip card), flung out spinning, alternating the two crystal colours.
func _chips(at: Vector3, count: int, speed: float, size: float, up := 6.0) -> void:
	for i in range(1, count + 1):
		var palette := _crystal_of(i)
		var part := _mesh("Chip", _rgb(palette[2 if i % 3 == 0 else 1]), 0.0, NEON if i % 3 == 0 else LIT)
		_fling([part], at, _around() * _rand(speed * 0.4, speed) + UP * _rand(up * 0.5, up), _rand(0.4, 0.65), size * CHIP_UNIT * _rand(0.7, 1.25))


## Dark stone chips.
func _grit(at: Vector3, count: int, speed: float, size: float) -> void:
	for _i in range(count):
		var part := _mesh("Chip", _rgb(STONE[randi_range(0, 1)]), 0.0, LIT)
		_fling([part], at, _around() * _rand(speed * 0.4, speed) + UP * _rand(3, 7), _rand(0.4, 0.7), size * CHIP_UNIT * _rand(0.7, 1.2))


## Ends a running piece early: it fades out over `seconds` from now.
func _fade_out(piece: Dictionary, seconds: float) -> void:
	var age: float = _now() - piece.Born
	piece.Life = age + seconds
	piece.Fade = seconds / piece.Life


## Flat diamond glints (the Spark card) thrown from `at`, falling as they twinkle out; `size` is studs tall.
func _glints(at: Vector3, count: int, speed: float, size: float, life = null) -> void:
	size *= SPARK_UNIT
	for _i in range(count):
		var part := _mesh("Spark", _neon(K.Core), 0.0, NEON)
		var s := {"Position": at, "V": _around() * _rand(speed * 0.4, speed) + UP * _rand(1, speed * 0.6), "Last": 0.0}
		_run([part], life if life != null else _rand(0.22, 0.3), 0.4, func(t: float, age: float):
			var dt: float = age - s.Last
			s.Last = age
			s.V -= UP * 14.0 * dt
			s.Position += s.V * dt
			return [_facing_camera(s.Position), size * (1.0 - 0.5 * t)])


## A small Neon ball flash (white flashes stay smaller than a body), gone in `life`.
func _flash(at: Vector3, size: float, life: float, color = null) -> void:
	var ball := fx.part("Ball", Vector3.ONE * size * 0.6)
	ball.name = "PlutusFx"
	ball.material = NEON
	ball.color = color if color != null else _neon(K.Flash)
	ball.cframe = FxLib.cf(at)
	var step_11 := func(t: float):
		ball.size = Vector3.ONE * size * (0.6 + 0.4 * _expo_out(t))
		ball.transparency = (t - 0.5) / 0.5 if t > 0.5 else 0.0
	_animate(life, step_11, func(): ball.queue_free())


## A thin ring (the flat Ring card, radius 1) growing from r0 to r1 studs; frame's Y axis is its axis.
func _ring(frame: Transform3D, color: Color, r0: float, r1: float, life: float, mesh_name := "Ring") -> void:
	var part := _mesh(mesh_name, color, 0.0, NEON)
	_run([part], life, 0.5, func(t: float, _age: float):
		return [frame, r0 + (r1 - r0) * _expo_out(t)])


func _floor_ring(at: Vector3, color: Color, r0: float, r1: float, life: float) -> void:
	_ring(FxLib.cf(_ground(at, 0.06)), color, r0, r1, life)


## A ring standing up facing the camera at `at`.
func _face_ring(at: Vector3, color: Color, r0: float, r1: float, life: float) -> void:
	_ring(FxLib.look_at(at, _camera_position(at)) * FxLib.angles(deg_to_rad(90), 0, 0), color, r0, r1, life)


# ======================================================================= the sprite layer

func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.6, "Rate": 0.0, "Rotation": FxLib.nr(0)}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


## Four-point star sparks thrown out of `at`.
func _sparks(at: Vector3, count: int, speed: float, size: float, color = null) -> void:
	var part := _holder(FxLib.cf(at))
	_emitter(part, {
		"Texture": SPARKLE,
		"Color": FxLib.cseq(WHITE, color if color != null else _rgb(SAPPHIRE[1])),
		"Lifetime": FxLib.nr(0.25, 0.45),
		"Speed": FxLib.nr(speed * 0.35, speed),
		"SpreadAngle": Vector2(180, 180),
		"Drag": 4.0,
		"Acceleration": Vector3(0, -8, 0),
		"Size": FxLib.seq(0, size * 0.4, 0.15, size, 1, 0),
	}).emit(count)
	_expire(part, 1.0)


## A soft dust puff on the floor at `at`, `size` studs across.
func _dust(at: Vector3, size: float, count := 4, color = null) -> void:
	var part := _holder(FxLib.cf(_ground(at, 0.3)))
	_emitter(part, {
		"Texture": SOFT,
		"Color": FxLib.cseq(color if color != null else DUST),
		"LightEmission": 0.0,
		"LightInfluence": 0.6,
		"Brightness": 1.0,
		"Lifetime": FxLib.nr(0.4, 0.7),
		"Speed": FxLib.nr(1.5, 3.5),
		"SpreadAngle": Vector2(80, 80),
		"EmissionDirection": "Top",
		"Drag": 3.0,
		"Rotation": FxLib.nr(0, 360),
		"Size": FxLib.seq(0, size * 0.3, 0.3, size * 0.8, 1, size),
		"Transparency": FxLib.seq(0, 0.35, 0.6, 0.55, 1, 1),
	}).emit(count)
	_expire(part, 1.0)


## A steady emitter on an attachment riding with `root` for `duration`.
func _riding(r: Dictionary, offset: Vector3, duration: float, props: Dictionary) -> FxEmitter:
	var attachment := Node3D.new()
	attachment.name = "PlutusFxAttachment"
	attachment.position = offset
	r.C.add_child(attachment)
	var e := _emitter(attachment, props)
	_later(duration, func():
		if is_instance_valid(e):
			e.enabled = false)
	_expire(attachment, duration + 1.5)
	return e


## Props for crystal sparkle dust streaming off a moving part (the crescent's rim, a shard, the lance).
func _sparkle_props(rate: float, palette: Array, size: float, extra := {}) -> Dictionary:
	var props := {
		"Texture": SPARKLE,
		"Color": FxLib.cseq(_rgb(palette[2]), _rgb(palette[1])),
		"Rate": rate,
		"Lifetime": FxLib.nr(0.2, 0.4),
		"Speed": FxLib.nr(0.5, 2.5),
		"SpreadAngle": Vector2(180, 180),
		"Drag": 3.0,
		"Acceleration": Vector3(0, -3, 0),
		"Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-180, 180),
		"Size": FxLib.seq(0, size, 0.5, size * 0.7, 1, 0),
	}
	for key in extra:
		props[key] = extra[key]
	return props


## A soft glowing core streaming behind a moving part.
func _glow_props(rate: float, color: Color, size: float, life: float) -> Dictionary:
	return {
		"Texture": SOFT,
		"Color": FxLib.cseq(color),
		"Rate": rate,
		"Lifetime": FxLib.nr(life * 0.7, life),
		"Speed": FxLib.nr(0),
		"Size": FxLib.seq(0, size, 1, size * 0.2),
		"Transparency": FxLib.seq(0, 0.25, 1, 1),
	}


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
		"Size": FxLib.seq(0, radius * 0.15, 0.35, radius * 1.05, 1, radius * 1.2),
		"Transparency": FxLib.seq(0, 0, 0.5, 0.2, 1, 1),
	}).emit(1)
	_expire(part, life + 0.1)


## A burst of crystal sparkles and glow puffs thrown out flat along the floor from `at`.
func _floor_burst(at: Vector3, speed: float, count: int) -> void:
	var part := _holder(FxLib.cf(_ground(at, 0.4)))
	_emitter(part, _sparkle_props(0, SAPPHIRE, 0.5, {
		"Lifetime": FxLib.nr(0.35, 0.6),
		"Speed": FxLib.nr(speed * 0.5, speed),
		"SpreadAngle": Vector2(180, 10),
		"EmissionDirection": "Top",
		"Acceleration": Vector3(0, 2, 0),
	})).emit(count)
	_emitter(part, _sparkle_props(0, VIOLET, 0.4, {
		"Lifetime": FxLib.nr(0.3, 0.5),
		"Speed": FxLib.nr(speed * 0.4, speed * 0.9),
		"SpreadAngle": Vector2(180, 25),
	})).emit(int(floor(count * 0.6)))
	_expire(part, 1.0)


## Crystal motes drawn into the staff head for `duration` (the wind-ups and the barrage channel).
func _gather(r: Dictionary, duration: float, rate: float) -> void:
	var shell := _holder(FxLib.cf(_feet(r) + UP * 1.36 * SCALE))
	shell.size = Vector3.ONE * 2.6
	var motes := _emitter(shell, {
		"Texture": SPARKLE,
		"Color": FxLib.cseq(_rgb(SAPPHIRE[2]), _rgb(VIOLET[1])),
		"Rate": rate,
		"Shape": "Sphere",
		"ShapeStyle": "Surface",
		"ShapeInOut": "Inward",
		"Lifetime": FxLib.nr(0.22, 0.28),
		"Speed": FxLib.nr(4.5, 5.5),
		"Rotation": FxLib.nr(0, 360),
		"Size": FxLib.seq(0, 0.35, 1, 0.05),
	})
	var core := _emitter(shell, _glow_props(30, _rgb(SAPPHIRE[1]), 0.9, 0.15))
	var step_1 := func(_t: float):
		if _valid(r):
			shell.cframe = FxLib.cf(_staff_head(r, _flat(_rlook(r))))
	_animate(duration, step_1, func():
		motes.enabled = false
		core.enabled = false
		_expire(shell, 0.5))


static func _descendants(node: Node, out: Array) -> Array:
	for child in node.get_children():
		out.append(child)
		_descendants(child, out)
	return out


## Stops every emitter and trail on `part` and removes it once they have faded.
func _let_fade(part: Node, after: float) -> void:
	if not is_instance_valid(part):
		return
	for d in _descendants(part, []):
		if d is FxEmitter or d is FxTrail:
			d.enabled = false
	_expire(part, after)


## A Trail between two attachments `width` apart (vertically) on `part`, coloured tail -> head.
func _trail(part: FxPart, width: float, lifetime: float, palette: Array, offset := Vector3.ZERO) -> FxTrail:
	var a0 := part.attachment(offset + Vector3(0, width / 2.0, 0))
	var a1 := part.attachment(offset - Vector3(0, width / 2.0, 0))
	# time 0 is the head (at the attachments), 1 the tail
	return fx.trail(part, {
		"Attachment0": a0, "Attachment1": a1, "FaceCamera": true, "Lifetime": lifetime,
		"LightEmission": 0.6, "LightInfluence": 0.0,
		"Color": FxLib.cseq_points([[0.0, _rgb(palette[2])], [0.4, _rgb(palette[1])], [1.0, _rgb(palette[0])]]),
		"Transparency": FxLib.seq(0, 0, 1, 1),
		"WidthScale": FxLib.seq(0, 1, 1, 0.3),
	})


# ======================================================================= labels
# BillboardGuis become camera-facing nodes riding over the root at their StudsOffset ("Offset" meta).

## Keeps `node` at the root + (0, Offset meta, 0), turned to the camera, until it is freed.
func _follow(node: Node3D, r: Dictionary) -> void:
	var ref: WeakRef = weakref(node)
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var node3: Node3D = ref.get_ref()
		if node3 == null:
			conn.stop()
			return
		node3.global_position = _rpos(r) + Vector3(0, float(node3.get_meta("Offset", 0.0)), 0)
		var camera := fx.camera()
		if camera:
			node3.global_basis = camera.global_basis
	conn.fn.call(0.0)


## Floating text over a model (PETRIFIED, -20%, +20), rising a little and fading.
func _label(r: Dictionary, text: String, color: Color, life: float, size := 22.0) -> Label3D:
	var label := Label3D.new()
	label.name = "PlutusFxLabel"
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.shaded = false
	label.font_size = 64
	label.outline_size = 12
	label.pixel_size = size * PX / 64.0
	label.modulate = color
	label.outline_modulate = Color(INK, 0.8)
	label.set_meta("Offset", 4.6)
	fx.add_child(label)
	_follow(label, r)
	if life > 0.0:
		var step_12 := func(t: float):
			label.set_meta("Offset", 4.6 + 0.6 * _expo_out(t))
			var fade := (t - 0.65) / 0.35 if t > 0.65 else 0.0
			label.modulate.a = 1.0 - fade
			label.outline_modulate.a = 0.8 * (1.0 - fade)
		_animate(life, step_12, func(): label.queue_free())
	return label


# ======================================================================= punch

func _hit_stop(seconds: float) -> void:
	_hold = maxf(_hold, seconds)


func _shake(at: Vector3, strength: float, life: float) -> void:
	fx.shake(at, strength, life)


# ======================================================================= body glows and afterimages

## Tints a body for `duration` (a newer glow with the same key takes over its timer); with `fade_last` the
## fill fades out over that many final seconds.
func _glow(r: Dictionary, key: String, fill: Color, fill_transparency: float, outline: Color, duration: float, fade_last := 0.0) -> void:
	if not _valid(r):
		return
	var c: Combatant = r.C
	var cid := c.cid
	var tokens: Dictionary = _glow_tokens.get(cid, {})
	_glow_tokens[cid] = tokens
	var token: int = tokens.get(key, 0) + 1
	tokens[key] = token
	fx.set_glow(c, key, fill, fill_transparency, outline)
	var fade_time := minf(fade_last, duration)
	if fade_time > 0.0:
		_later(duration - fade_time, func():
			if tokens.get(key) != token:
				return
			_animate(fade_time, func(t: float):
				if tokens.get(key) == token and _valid(r):
					fx.set_glow(c, key, fill, fill_transparency + (1.0 - fill_transparency) * t, outline)))
	_later(duration, func():
		if tokens.get(key) == token and _valid(r):
			fx.set_glow(c, key, null))


func _unglow(c: Combatant, key: String) -> void:
	var tokens = _glow_tokens.get(c.cid)
	if tokens != null:
		tokens[key] = tokens.get(key, 0) + 1
	fx.set_glow(c, key, null)


## A ghost of the body left where it stands: a faint fill and a bright white outline (the clone's Highlight),
## both holding for 40% of `life`, then fading. Built here: fx.afterimage has no outline and fades from the start.
var _ghost_outline: Shader

func _afterimage(r: Dictionary, color: Color, life: float) -> void:
	if not _valid(r) or r.C.body == null:
		return
	if _ghost_outline == null:
		_ghost_outline = Shader.new()
		_ghost_outline.code = """
shader_type spatial;
render_mode unshaded, blend_mix, cull_front, depth_draw_never;
uniform vec4 outline : source_color;
uniform float grow = 0.06;
void vertex() { VERTEX += NORMAL * grow; }
void fragment() { ALBEDO = outline.rgb; ALPHA = outline.a; }
"""
	var body: Node3D = r.C.body
	var ghost := Node3D.new()
	ghost.name = "PlutusFxGhost"
	fx.add_child(ghost)
	ghost.global_transform = body.global_transform
	var edge := ShaderMaterial.new()
	edge.shader = _ghost_outline
	edge.render_priority = 1 # after the fill, so only the hull's rim shows round it
	edge.set_shader_parameter("outline", Color(WHITE, 1.0))
	var fills := []
	for source in body.get_children():
		if source is MeshInstance3D and source.visible:
			var copy := MeshInstance3D.new()
			copy.mesh = source.mesh
			copy.transform = source.transform
			copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
			# parts at Transparency 0.86 under the Highlight's 0.9 fill of the same colour
			m.albedo_color = Color(color, 0.16)
			m.next_pass = edge
			copy.material_override = m
			ghost.add_child(copy)
			fills.append(m)
	var step_ghost := func(t: float):
		var fade := (t - 0.4) / 0.6 if t > 0.4 else 0.0
		for m in fills:
			m.albedo_color.a = 0.16 * (1.0 - fade)
		edge.set_shader_parameter("outline", Color(WHITE, 1.0 - fade))
	_animate(life, step_ghost, func():
		if is_instance_valid(ghost):
			ghost.queue_free())


## Hides (or shows again) a character's body on this client (Burrow).
func _set_hidden(r: Dictionary, amount: float) -> void:
	if _valid(r):
		fx.set_body_hidden(r.C, amount)


# ======================================================================= Covetous Staff (LMB)

## A stage's parts: its ink backing and colour bands (the echo's in violet).
func _cleave_stage(stage: int, echo: bool) -> Array:
	var looks: Array = ECHO_BANDS if echo else CLEAVE_BANDS
	var parts := [_mesh("CleaveS%dInk" % stage, _rgb(K.CleaveEcho[0]).lerp(CLEAVE_INK, 0.5) if echo else CLEAVE_INK, 0.0, LIT)]
	for band in range(4):
		var n := "CleaveS%dB%d" % [stage, band]
		if not FxLib.template(PREFIX, n).is_empty():
			var look: Dictionary = looks[band]
			parts.append(_mesh(n, look.Color, look.Transparency, look.Material))
	return parts


func _chip_hit(at: Vector3, pop_size: float, ring_size: float, count: int) -> void:
	_flash(at, pop_size, 0.1)
	_face_ring(at, _neon(K.Ring), ring_size * 0.3, ring_size, 0.2)
	_chips(at, count, 7, 0.35)
	_sparks(at, 10, 13, 0.55, _rgb(SAPPHIRE[1]))
	_sparks(at, 5, 9, 0.45, _rgb(VIOLET[1]))


func _cleave(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var mirrored: bool = int(data.get("ComboStep", 0)) == 2
	var d := _flat(data.Direction)
	var scale := SCALE
	# locked to him: placed at his feet every frame, facing the swing, tilted about his forward axis
	var frame_of := func() -> Transform3D:
		var base := _feet(root)
		var pivot := FxLib.cfxyz(0, CLEAVE_Y * scale, 0)
		var f := FxLib.look_at(base, base + d) * pivot * FxLib.angles(0, 0, -CLEAVE_TILT if mirrored else CLEAVE_TILT)
		if mirrored:
			# the return swing: Luau turns it over about forward (Angles(0, 0, pi)); mirroring X gives the same
			# crescent seen from above but keeps the ink under the bands
			f = f * Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3.ZERO)
		return f * pivot.affine_inverse()
	for stage in range(4):
		var life := CLEAVE_STAGE if stage < 3 else 0.2
		var fade := 0.01 if stage < 3 else 0.5
		_later(0.03 + stage * CLEAVE_STAGE, func():
			_run(_cleave_stage(stage, false), life, fade, func(t: float, _age: float):
				return [frame_of.call(), scale * (1.0 + (0.05 * t if stage == 3 else 0.0))]))
		# the violet echo, a frame behind and a little smaller
		_later(0.03 + (stage + 1) * CLEAVE_STAGE, func():
			_run(_cleave_stage(stage, true), life, fade, func(_t: float, _age: float):
				return [frame_of.call() * FxLib.cfxyz(0, -0.02, 0), scale * ECHO_SCALE]))
	# the sweep's flash: a bright trail and a stream of crystal sparkles riding the crescent's rim
	var palette := VIOLET if mirrored else SAPPHIRE
	var tip_part := _holder(frame_of.call())
	var sweep_trail := _trail(tip_part, 0.55 * scale, 0.16, K.TrailViolet if mirrored else K.Trail)
	sweep_trail.props.LightEmission = 1.0
	var inner_trail := _trail(tip_part, 0.25 * scale, 0.1, K.Trail, Vector3(0, -0.5, 0))
	inner_trail.props.LightEmission = 1.0
	_emitter(tip_part, _sparkle_props(220, palette, 0.45))
	_emitter(tip_part, _glow_props(90, _rgb(palette[2]), 1.1, 0.16))
	var sweep := 4 * CLEAVE_STAGE
	var total := 0.03 + sweep
	var step_13 := func(t: float):
		var u := clampf((t * total - 0.03) / sweep, 0.0, 1.0)
		var a := 1.5 - 3.0 * _expo_out(u)
		var rr := 2.15 * scale
		tip_part.cframe = frame_of.call() * FxLib.cfxyz(-sin(a) * rr, CLEAVE_Y * scale, -(cos(a) * rr + 0.3 * scale))
	_animate(total, step_13, func(): _let_fade(tip_part, 0.6))
	# glints off the rim along the sweep
	for i in range(7):
		var a := 1.4 - 2.8 * i / 6.0
		var rr := 2.1 * scale
		var point := Vector3(-sin(a) * rr, CLEAVE_Y * scale, -(cos(a) * rr + 0.3 * scale))
		_later(0.03 + i / 6.0 * 3.0 * CLEAVE_STAGE, func():
			var f: Transform3D = frame_of.call()
			_glints(f * point, 1, 5, 0.32))
	for cid in data.get("Hits", []):
		var hit := fx.combatant(cid)
		if hit != null:
			var at := hit.global_position + UP * 0.4 - d * 0.6
			_later(0.08, func(): _chip_hit(at, 0.4 * SCALE, 0.9 * SCALE, 3))


func _streak_beam(from: Vector3, to: Vector3, height: float, _color: Color, life: float) -> void:
	var a := _holder(FxLib.cf(_ground(from, height)))
	var b := _holder(FxLib.cf(_ground(to, height)))
	var beam := fx.beam(a, {
		"Attachment0": a.attachment(), "Attachment1": b.attachment(), "FaceCamera": true,
		"LightEmission": 0.8, "LightInfluence": 0.0, "Color": FxLib.cseq(_rgb(SAPPHIRE[1]), WHITE),
		"Width0": 0.04, "Width1": 0.12, "Segments": 1, "Transparency": 0.0, "TextureSpeed": 0.0,
	})
	var step_2 := func(t: float):
		beam.props.Transparency = minf(t * 1.4, 1.0)
	_animate(life, step_2, func():
		a.queue_free()
		b.queue_free())


## The pierce: a crystal lance grows out of the staff and rides ahead of him through the lunge.
func _pierce(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var caster_cid: int = root.C.cid
	var from_p: Vector3 = data.From
	var to_p: Vector3 = data.To
	var d := _flat(to_p - from_p)
	var travel: float = float(data.get("Startup", 0.0)) + float(data.get("Duration", 0.0))
	_afterimage(root, _rgb(SAPPHIRE[2]), 0.23)
	_later(travel * 0.5, func():
		if _valid(root):
			_afterimage(root, _rgb(SAPPHIRE[2]), 0.23))
	for h in [0.7, 1.35, 1.95]:
		_streak_beam(from_p - d * 0.5, to_p, h * SCALE, WHITE, 0.25)
	var parts := [_mesh("Lance", _rgb(SAPPHIRE[1]), 0.0, LIT), _mesh("LanceCore", _neon(K.Core), 0.0, NEON), _ink("Lance")]
	var tip := _holder(FxLib.cf(_staff_head(root, d)))
	var lance_trail := _trail(tip, 0.32 * SCALE * 0.7, 0.14, K.Trail)
	lance_trail.props.LightEmission = 1.0
	var lance_sparkles := _emitter(tip, _sparkle_props(180, SAPPHIRE, 0.45))
	var lance_glow := _emitter(tip, _glow_props(70, _rgb(SAPPHIRE[2]), 1.3, 0.14))
	var state := {"Burst": false}
	var born := _now()
	var piece := _run(parts, 2.0, 0.05, func(_t: float, _age: float):
		var grow := minf((_now() - born) / (2.0 / 30.0), 1.0)
		var at := _feet(root) + d * 1.5 * SCALE + UP * 1.36 * SCALE
		tip.cframe = FxLib.cf(at - d * 0.6 * SCALE)
		return [FxLib.look_at(at, at + d), SCALE * maxf(grow, 0.05)])
	var lance := {"Parts": parts, "Holder": tip, "Trail": lance_trail, "Piece": piece}
	lance.Burst = func():
		if state.Burst:
			return
		state.Burst = true
		lance_trail.enabled = false
		var at: Vector3 = parts[0].pos if is_instance_valid(parts[0]) else tip.pos
		piece.Gone = true
		_chips(at, 10, 8, 0.4, 5)
		_glints(at, 4, 6, 0.3)
		_sparks(at, 12, 12, 0.5, _rgb(SAPPHIRE[1]))
		_let_fade(tip, 0.6)
		if is_same(_lances.get(caster_cid), lance):
			_lances.erase(caster_cid)
	_lances[caster_cid] = lance
	# the trail snaps shut on the stop; the lance holds 0.17s after it, then bursts
	_later(travel, func():
		lance_trail.enabled = false
		lance_sparkles.rate = 40
		lance_glow.enabled = false)
	_later(travel + 0.17, lance.Burst)


func _pierce_hit(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if target == null:
		return
	var at := target.global_position + UP * 0.6
	_chip_hit(at, 0.5 * SCALE, 1.1 * SCALE, 6)
	_hit_stop(0.04)
	_shake(at, 0.12, 0.15)


# ======================================================================= Crystal Barrage (RMB)

func _channel_started(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	# motes keep being drawn into the staff head through the channel
	_gather(root, (float(data.Count) - 1.0) * float(data.Interval) + 0.1, 30)


## The barrage's 0.5s wind-up: crystal gathers into the staff head, a gem of light swelling there.
func _barrage_wind_up(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var duration: float = data.Duration
	_gather(root, duration, 70)
	_later(duration * 0.6, func():
		if _valid(root):
			_flash(_staff_head(root, _flat(_rlook(root))), 0.5, duration * 0.4 + 0.05, _neon(SAPPHIRE[2])))


func _shot_position(shot: Dictionary) -> Array:
	var elapsed := maxf(Net.now() - float(shot.StartTime), 0.0)
	var travelled := minf(float(shot.Speed) * elapsed, float(shot.Range))
	return [shot.Origin + shot.Direction * travelled, travelled]


func _shot_spawned(data: Dictionary) -> void:
	var violet: bool = data.get("Style", "") == "Violet"
	var palette := VIOLET if violet else SAPPHIRE
	var parts := [_mesh("Shard", _rgb(palette[1]), 0.0, LIT), _mesh("ShardCore", _neon(K.Core), 0.0, NEON), _ink("Shard")]
	var origin: Vector3 = data.Origin
	var tip := _holder(FxLib.cf(origin))
	# twin trails (the shot's colour, a thinner one in the other above it), a sparkle stream and a glowing core
	var main := _trail(tip, 0.3 * SHARD_SCALE, 0.2, K.TrailViolet if violet else K.Trail)
	main.props.LightEmission = 1.0
	var second := _trail(tip, 0.14 * SHARD_SCALE, 0.16, K.Trail if violet else K.TrailViolet, Vector3(0, 0.22 * SHARD_SCALE, 0))
	second.props.LightEmission = 1.0
	_emitter(tip, _sparkle_props(120, palette, 0.4, {"Lifetime": FxLib.nr(0.25, 0.45)}))
	_emitter(tip, _glow_props(70, _rgb(palette[1]), 1.2, 0.12))
	var d := _flat(data.Direction)
	var shot := {
		"Parts": parts, "Holder": tip, "Origin": origin, "Direction": d, "Speed": data.Speed, "Range": data.Range,
		"StartTime": data.StartTime, "Palette": palette, "Piece": null, "NextGlint": 0.07,
	}
	shot.Piece = _run(parts, 4.0, 0.02, func(_t: float, age: float):
		var sp := _shot_position(shot)
		var at: Vector3 = sp[0]
		var travelled: float = sp[1]
		tip.cframe = FxLib.cf(at - d * 0.3 * SHARD_SCALE)
		if age >= shot.NextGlint:
			shot.NextGlint += 0.07
			_sparks(at - d * 0.6, 1, 2, 0.28, _rgb(palette[2]))
		var grow := minf(travelled / 1.2 + 0.4, 1.0)
		return [FxLib.look_at(at, at + d), SHARD_SCALE * grow])
	_shots[data.Id] = shot
	# the muzzle flash at the staff head
	_flash(origin + d * 1.0, 0.14 * SCALE, 0.08)


func _shot_ended(data: Dictionary) -> bool:
	var shot = _shots.get(data.get("Id"))
	if shot == null:
		return false
	_shots.erase(data.Id)
	shot.Piece.Gone = true
	_let_fade(shot.Holder, 0.6)
	var at: Vector3 = data.Position if data.get("Position") != null else _shot_position(shot)[0]
	var reason: String = data.get("Reason", "")
	if reason == "Hit":
		_flash(at, 0.26 * SCALE, 0.08)
		_chips(at, 4, 6, 0.3, 4)
		_sparks(at, 9, 11, 0.5, _rgb(shot.Palette[1]))
	elif reason == "Wall" or reason == "Countered":
		_flash(at, 0.22 * SCALE, 0.08)
		_chips(at, 5, 6, 0.3, 4)
		_sparks(at, 5, 8, 0.4, ORANGE)
	elif reason == "Expired":
		_chips(at, 3, 3, 0.25, 2)
	return true


# Marks: crystals stuck in the enemy and pips over its head (3 diamonds, dark until filled).
# Marked = {Crystals: [{Piece, Offset}], Gui, Pips: [{Node, Fill, Edge}], Token}

static func _diamond(size: float, color: Color, priority: int) -> Dictionary:
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = priority
	m.albedo_color = color
	var node := MeshInstance3D.new()
	node.mesh = quad
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.rotation = Vector3(0, 0, deg_to_rad(45))
	return {"Node": node, "Material": m}


func _pip_board(r: Dictionary) -> Array:
	var gui := Node3D.new()
	gui.name = "PlutusPips"
	gui.set_meta("Offset", 4.1)
	fx.add_child(gui)
	var pips := []
	for i in range(1, 4):
		var holder := Node3D.new()
		holder.position = Vector3(((i - 0.5) / 3.0 - 0.5) * 66.0 * PX, 0, 0)
		gui.add_child(holder)
		var edge := _diamond((11.0 + 3.0) * PX, _rgb(SAPPHIRE[2]), 10)
		var fill := _diamond(11.0 * PX, INK, 11)
		holder.add_child(edge.Node)
		holder.add_child(fill.Node)
		pips.append({"Node": holder, "Fill": fill.Material, "Edge": edge.Material})
	_follow(gui, r)
	return [gui, pips]


static func _pip_color(pip: Dictionary, color: Color) -> void:
	var m: StandardMaterial3D = pip.Fill
	m.albedo_color = Color(color, m.albedo_color.a)


static func _pip_transparency(pip: Dictionary, t: float) -> void:
	var m: StandardMaterial3D = pip.Fill
	m.albedo_color.a = 1.0 - t
	var e: StandardMaterial3D = pip.Edge
	e.albedo_color.a = 1.0 - t


func _clear_mark(cid: int, burst: bool) -> void:
	var entry = _marked.get(cid)
	if entry == null:
		return
	_marked.erase(cid)
	for stuck in entry.Crystals:
		var piece: Dictionary = stuck.Piece
		if burst:
			# swell, then gone
			var fn: Callable = piece.Fn
			var swell_from := _now()
			piece.Fn = func(t: float, age: float):
				var r: Array = fn.call(t, age)
				var u := minf((_now() - swell_from) / 0.1, 1.0)
				return [r[0], r[1] * (1.0 + 0.7 * u), r[2] if r.size() > 2 else null]
			_later(0.1, func(): piece.Gone = true)
		else:
			_fade_out(piece, 0.3)
	if burst:
		for pip in entry.Pips:
			_pip_color(pip, WHITE)
		var step_14 := func(t: float):
			for pip in entry.Pips:
				_pip_transparency(pip, t)
				pip.Node.scale = Vector3.ONE * (11.0 + 8.0 * t) / 11.0
		_animate(0.25, step_14, func():
			if is_instance_valid(entry.Gui):
				entry.Gui.queue_free())
	else:
		var step_3 := func(t: float):
			for pip in entry.Pips:
				var m: StandardMaterial3D = pip.Fill
				m.albedo_color.a = 1.0 - t
		_animate(0.3, step_3, func():
			if is_instance_valid(entry.Gui):
				entry.Gui.queue_free())


func _crystal_burst(root: Dictionary) -> void:
	if not _valid(root):
		return
	var centre := _rpos(root) + UP * 0.3
	for i in range(1, 8):
		var a := i / 7.0 * TAU + _rand(-0.2, 0.2)
		var outward := Vector3(cos(a), 0, sin(a))
		var along := (outward * 0.8 + UP * _rand(0.5, 1.1)).normalized()
		var height := _rand(1.2, 1.7) * SCALE * 0.8
		var palette := _crystal_of(i)
		var parts := _crystal_piece("Crystal", palette)
		var base := outward * 0.3
		_run(parts, 0.5, 0.2, func(_t: float, age: float):
			var grow := minf(age / (2.0 / 30.0), 1.0)
			var frame := _pointing(_rpos(root) + UP * 0.3 + base, along)
			return [frame, 1.0, Vector3(0.95 * SCALE, height * grow, 0.95 * SCALE)])
		_later(0.43, func(): _chips(centre + along * height * 0.6, 2, 6, 0.35, 5))
	_flash(centre, 0.3 * SCALE, 0.1)
	_face_ring(centre, _neon(K.Ring), 0.4, 1.4 * SCALE, 0.25)
	_glints(centre, 5, 6, 0.3)
	_shake(centre, 0.15, 0.18)


func _mark_stacks(data: Dictionary) -> void:
	var root := _root(data.get("Target"))
	if root.is_empty():
		return
	var cid: int = root.C.cid
	if data.get("Proc", false):
		_later(0.13, func():
			_clear_mark(cid, true)
			_crystal_burst(root))
		return
	var stacks: int = int(data.get("Stacks", 0))
	if stacks == 0:
		_clear_mark(cid, false)
		return
	var entry = _marked.get(cid)
	if entry == null:
		var board := _pip_board(root)
		entry = {"Crystals": [], "Gui": board[0], "Pips": board[1], "Token": 0}
		_marked[cid] = entry
	entry.Token += 1
	var token: int = entry.Token
	for i in range(entry.Pips.size()):
		_pip_color(entry.Pips[i], WHITE if i + 1 <= stacks else INK)
	# a crystal sticks in them, pointing back at Plutus
	var source := fx.combatant(data.get("Source"))
	var root_p := _rpos(root)
	var toward := _flat(source.global_position - root_p) if source != null else _flat(-_rlook(root))
	var base := root_p + toward * 0.9 + UP * _rand(-0.3, 0.9) + toward.cross(UP) * _rand(-0.5, 0.5)
	var world := _pointing(base, (toward + UP * 0.25).normalized())
	var offset := _rcf(root).affine_inverse() * world
	var palette := _crystal_of(stacks)
	var parts := _crystal_piece("Crystal", palette)
	var window: float = data.get("Window", 2.8) if data.get("Window") != null else 2.8
	var piece := _run(parts, window + 0.3, 0.1, func(_t: float, age: float):
		var s := 1.4 - 0.4 * age / 0.1 if age < 0.1 else 1.0
		return [_rcf(root) * offset, s, Vector3(0.7, 0.9, 0.7) * SCALE])
	entry.Crystals.append({"Piece": piece, "Offset": offset})
	# the stacks lapse after the window without another hit
	_later(window, func():
		var current = _marked.get(cid)
		if current != null and current.Token == token:
			_clear_mark(cid, false))


# ======================================================================= Burrow (SPACE)

func _heave_slabs(at: Vector3, count: int, radius: float, hold: float) -> void:
	for i in range(1, count + 1):
		var a := i / float(count) * TAU + _rand(-0.25, 0.25)
		var outward := Vector3(cos(a), 0, sin(a))
		var tilt := deg_to_rad(_rand(25, 45))
		var n := "Slab" if i % 2 == 0 else "Slab2"
		var parts := _toon(n, _rgb(STONE[2 if i % 3 == 0 else 1]))
		var spot := _ground(at + outward * radius)
		var yaw := FxLib.look_at(spot, spot + outward)
		var s := _rand(0.9, 1.3) * SCALE * 1.4
		_run(parts, hold + 0.6, 0.35, func(_t: float, age: float):
			var rise := _back_out(minf(age / 0.12, 1.0))
			var settle := minf((age - hold) / 0.4, 1.0) if age > hold else 0.0
			var lean := tilt * rise * (1.0 - settle * 0.8)
			return [yaw * FxLib.cfxyz(0, -0.05 - 0.15 * settle, 0) * FxLib.angles(lean, 0, 0), s])


func _burrow_started(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var cid: int = root.C.cid
	var token: int = _burrowing.get(cid, 0) + 1
	_burrowing[cid] = token
	var hole := _feet(root)
	# the slam at 0.13, then he sinks out of sight in 0.2s
	_later(0.13, func():
		_heave_slabs(hole, 7, 0.9 * SCALE, 1.0)
		_floor_ring(hole, _neon(K.RingPale), 0.4, 1.5 * SCALE, 0.3)
		_dust(hole, 2.4, 6)
		_grit(hole + UP * 0.3, 6, 5, 0.4)
		_chips(hole + UP * 0.3, 4, 5, 0.3, 5)
		_shake(hole, 0.1, 0.15))
	_animate(0.33, func(t: float):
		if _burrowing.get(cid) == token:
			_set_hidden(root, clampf((t - 0.4) / 0.6, 0.0, 1.0)))
	_burrow_preview(root, cid, token)
	# the tunnel: rocks and dust hop up along his path while he is down
	var state := {"Pops": 0}
	var tunnel := {}
	tunnel.fn = func():
		if _burrowing.get(cid) != token or not _valid(root):
			return
		_set_hidden(root, 1.0)
		state.Pops += 1
		var at := _feet(root)
		for _k in range(3):
			var parts := _toon("Rock", _rgb(STONE[randi_range(0, 1)]))
			_fling(parts, at + _around() * 0.3, _around() * _rand(0.55, 1.2) + UP * _rand(3.5, 5.5), 0.45, _rand(0.1, 0.18) * SCALE, 26.0)
		_dust(at, 1.4, 2)
		if state.Pops % 4 == 0:
			var parts := _crystal_piece("Crystal", _crystal_of(state.Pops / 4))
			var spot := at + _around() * 0.4
			_run(parts, 0.45, 0.2, func(t: float, _age: float):
				var h := sin(t * PI)
				return [FxLib.cf(spot), 1.0, Vector3(0.45, 0.45 * h + 0.01, 0.45) * SCALE])
		_later(0.1, tunnel.fn)
	_later(0.33, tunnel.fn)


## His own player sees where he will burst out: a ring of the surfacing radius following him, pulsing, over
## a faint crystal floor, while burrow `token` lasts.
func _burrow_preview(root: Dictionary, cid: int, token: int) -> void:
	if root.C == fx.client.local_body():
		var radius: float = Defs.ability("Burrow").Burrow.Radius
		var grown := func(age: float) -> float:
			return _back_out(minf(age / 0.2, 1.0))
		var previews := []
		previews.append(_run([_mesh("Ring", _neon(K.Ring), 0.25, NEON)], 60.0, 0.001, func(_t: float, age: float):
			return [FxLib.cf(_feet(root) + UP * 0.08), radius * grown.call(age) * (1.0 + 0.03 * sin(age * 9.0))]))
		previews.append(_run([_mesh("Ring", _neon(VIOLET[1]), 0.5, NEON)], 60.0, 0.001, func(_t: float, age: float):
			return [FxLib.cf(_feet(root) + UP * 0.07) * FxLib.angles(0, age * 1.5, 0), radius * 0.62 * grown.call(age)]))
		previews.append(_run([_mesh("AuraFill", _rgb(SAPPHIRE[1]), 0.82, NEON)], 60.0, 0.001, func(_t: float, age: float):
			return [FxLib.cf(_feet(root) + UP * 0.06), radius / 4.5 * grown.call(age)]))
		var watch := {}
		watch.fn = func():
			if _burrowing.get(cid) != token:
				for piece in previews:
					_fade_out(piece, 0.12)
				return
			_later(0.05, watch.fn)
		_later(0.05, watch.fn)


## The pause before he bursts out: everyone sees the area that will erupt, filling in over the pause, the
## ground rumbling and cracking open over him.
func _burrow_surfacing(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	var state := {"At": _ground(data.Position)}
	var centre := func() -> Vector3:
		if not root.is_empty() and _valid(root):
			state.At = _feet(root)
		return state.At
	centre.call()
	var radius: float = data.Radius
	var duration: float = data.Duration
	var born := _now()
	var fill := func() -> float:
		return minf((_now() - born) / duration, 1.0)
	_run([_mesh("Ring", _neon(K.Ring), 0.1, NEON)], duration + 0.1, 0.3, func(_t: float, age: float):
		return [FxLib.cf(centre.call() + UP * 0.09), radius * (1.0 + 0.04 * sin(age * 30.0))])
	_run([_mesh("Ring", _neon(VIOLET[1]), 0.3, NEON)], duration + 0.1, 0.3, func(_t: float, _age: float):
		return [FxLib.cf(centre.call() + UP * 0.08), maxf(radius * fill.call(), 0.05)])
	_run([_mesh("AuraFill", _rgb(SAPPHIRE[1]), 0.78, NEON)], duration + 0.1, 0.3, func(_t: float, _age: float):
		return [FxLib.cf(centre.call() + UP * 0.07), radius / 4.5 * maxf(fill.call(), 0.02)])
	for k in range(4):
		_later(duration * k / 4.0, func():
			var at: Vector3 = state.At
			_grit(at + UP * 0.2 + _around() * _rand(0, radius * 0.5), 3, 4, 0.35)
			_dust(at + _around() * _rand(0, radius * 0.6), 1.6, 2)
			_glints(at + _around() * _rand(0, radius * 0.8) + UP * 0.3, 2, 3, 0.25))
	_shake(state.At, 0.08, duration)


func _burrow_surfaced(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var cid: int = root.C.cid
	_burrowing[cid] = _burrowing.get(cid, 0) + 1
	var at := _ground(data.Position)
	if root.C == fx.client.local_body() and ((_feet(root) - at) * Vector3(1, 0, 1)).length() < 3.0:
		at = _feet(root) # ours: right under us, not where the server last saw us
	# up in 0.13s
	var step_4 := func(t: float):
		_set_hidden(root, 1.0 - _back_out(t))
	_animate(0.13, step_4, func(): _set_hidden(root, 0.0))
	# the eruption over the whole surfacing area
	var radius: float = data.get("Radius", 3.0) if data.get("Radius") != null else 3.0
	_flash(at + UP * 1.2, 0.5 * SCALE, 0.14)
	_floor_ring(at, _neon(K.Ring), 0.5, radius, 0.35)
	_floor_ring(at, _neon(VIOLET[1]), 0.3, radius * 0.7, 0.3)
	_shockwave(at, radius * 1.15, 0.4, _rgb(SAPPHIRE[1]))
	_floor_burst(at, radius * 5.0, 46)
	_dust(at, 3.5, 10)
	_chips(at + UP * 0.5, 14, 10, 0.4, 9)
	_grit(at + UP * 0.3, 10, 9, 0.45)
	var fountain := _holder(FxLib.cf(at + UP * 0.5))
	_emitter(fountain, _sparkle_props(0, SAPPHIRE, 0.55, {
		"Lifetime": FxLib.nr(0.4, 0.7),
		"Speed": FxLib.nr(8, 16),
		"SpreadAngle": Vector2(35, 35),
		"EmissionDirection": "Top",
		"Acceleration": Vector3(0, -20, 0),
	})).emit(30)
	_expire(fountain, 1.0)
	_shake(at, 0.32, 0.26)
	_hit_stop(0.03)
	# an inner ring of shorter spikes
	for i in range(1, 9):
		var a := i / 8.0 * TAU + 0.3
		var outward := Vector3(cos(a), 0, sin(a))
		var spot := at + outward * radius * 0.5
		var height := _rand(0.5, 0.8) * SCALE
		var parts := _crystal_piece("Crystal", _crystal_of(i + 1))
		_run(parts, 0.7, 0.3, func(_t: float, age: float):
			var grow := _back_out(minf(maxf(age - 0.04, 0.0) / 0.1, 1.0))
			return [_pointing(spot, (UP + outward * 0.7).normalized()), 1.0, Vector3(SCALE * 0.9, height * grow + 0.01, SCALE * 0.9)])
	# slabs flung
	for i in range(1, 11):
		var parts := _toon("Slab" if i % 2 == 0 else "Slab2", _rgb(STONE[2 if i % 3 == 0 else 1]))
		_fling(parts, at + UP * 0.3 + _around() * 1.2, _around() * _rand(1.5, 3.5) + UP * _rand(3, 6), 1.0, _rand(0.6, 0.9) * SCALE, 18.0)
	# a ring of crystal spikes round the edge of the area, leaning out
	for i in range(1, 11):
		var a := i / 10.0 * TAU + _rand(-0.15, 0.15)
		var outward := Vector3(cos(a), 0, sin(a))
		var spot := at + outward * radius
		var height := _rand(0.8, 1.3) * SCALE
		var parts := _crystal_piece("Crystal", _crystal_of(i))
		_run(parts, 0.85, 0.3, func(_t: float, age: float):
			var grow := _back_out(minf(age / 0.1, 1.0))
			return [_pointing(spot, (UP + outward * 0.45).normalized()), 1.0, Vector3(SCALE * 1.1, height * grow, SCALE * 1.1)])
	# each enemy hit: a stunned crystal coat, glints, and a gem chip arcing into him
	var hits: Array = data.get("Hits", [])
	for i in range(1, hits.size() + 1):
		var hit := _root(hits[i - 1])
		if not hit.is_empty():
			_glow(hit, "PlutusStun", _rgb(K.StunCoat), 0.8, _rgb(SAPPHIRE[2]), 0.25, 0.2)
			_glints(_rpos(hit) + UP, 4, 5, 0.3)
			var gem := _toon("Gem", _rgb(K.Gems[GEM_ORDER[(i - 1) % GEM_ORDER.size()]]))
			var from := _rpos(hit) + UP
			_run(gem, 0.3, 0.15, func(t: float, _age: float):
				var to := _rpos(root) + UP * 0.5
				var p := from.lerp(to, t) + UP * sin(t * PI) * 1.6
				return [FxLib.cf(p) * FxLib.angles(t * 6.0, t * 4.0, 0), 0.22 * SCALE])
	# the shield coat, 0.4s after surfacing, for its duration (fading over the last second)
	var shield: float = data.get("Shield", 0.0) if data.get("Shield") != null else 0.0
	if shield > 0.0:
		var duration: float = data.get("ShieldDuration", 3.0) if data.get("ShieldDuration") != null else 3.0
		_later(0.4, func():
			if not _alive(root):
				return
			_glow(root, "PlutusShield", _rgb(K.ShieldCoat), 0.66, _rgb(SAPPHIRE[2]), duration - 0.4, 1.0)
			var amount := str(int(shield)) if is_equal_approx(shield, round(shield)) else str(shield)
			_label(root, "+" + amount, _rgb(K.ShieldCoat), 0.9, 24)
			for i in range(1, 5):
				var parts := _crystal_piece("Crystal", _crystal_of(i), 3)
				var phase := i / 4.0 * TAU
				_run(parts, duration - 0.4, 1.0 / (duration - 0.4), func(_t: float, age: float):
					var a := phase + age * 2.2
					var at2 := _feet(root) + Vector3(cos(a), 0, sin(a)) * 0.75 * SCALE + UP * (1.1 + 0.2 * sin(age * 3.0 + i)) * SCALE
					return [_pointing(at2, (UP + Vector3(cos(a), 0, sin(a)) * 0.3).normalized()), 1.0, Vector3(0.5, 0.32, 0.5) * SCALE]))


# ======================================================================= Crystal Bulwark (Q)
# Wall = {Id, Centre, Radius, Pillars: [{Piece, Angle, Pulse}], Slabs: [Piece], Lowered}

func _wall_raised(data: Dictionary) -> void:
	var centre := _ground(data.Position)
	var radius: float = data.Radius
	var count: int = int(data.get("Segments", 22)) if data.get("Segments") != null else 22
	var wall := {"Id": data.Id, "Centre": centre, "Radius": radius, "Pillars": [], "Slabs": [], "Lowered": null}
	_walls[data.Id] = wall
	var caster_root := _root(data.get("Caster"))
	if not caster_root.is_empty():
		_flash(_staff_head(caster_root, _flat(_rlook(caster_root))), 0.3, 0.1)
	# the slam: a thin ring runs out past the wall's line
	_later(0.07, func():
		_floor_ring(centre, _neon(K.RingPale), 0.6, radius + 0.4, 0.3)
		_dust(centre + Vector3(radius, 0, 0), 2, 3)
		_shake(centre, 0.12, 0.18))
	for i in range(1, count + 1):
		var angle := (i - 0.5) / count * TAU
		var outward := Vector3(cos(angle), 0, sin(angle))
		var spot := centre + outward * radius
		var height_scale := _rand(2.2, 2.7) / 2.5
		var palette := _crystal_of(i)
		var parts := _crystal_piece("Pillar", palette)
		var heart = null
		if i % 3 == 0:
			heart = _toon("Gem", _rgb(K.Gems[GEM_ORDER[(i / 3 - 1) % GEM_ORDER.size()]]))
		var entry := {"Piece": null, "Angle": angle, "Pulse": -10.0}
		var start_at := 0.05 + (i - 1) / float(count) * 0.25 # the 0.25s cast was the wind-up
		var frame := FxLib.look_at(spot, spot + outward)
		var born := _now()
		entry.Piece = _run(parts, 60.0, 0.001, func(_t: float, _age: float):
			var age := _now() - born
			var grow := 0.0 if age < start_at else _back_out(minf((age - start_at) / 0.1, 1.0))
			if wall.Lowered != null:
				var sink_start: float = wall.Lowered + (i - 1) / float(count) * 0.2
				var u := clampf((_now() - sink_start) / 0.17, 0.0, 1.0)
				grow *= 1.0 - u * u
			var pulse := maxf(0.0, 1.0 - (_now() - entry.Pulse) / 0.17)
			var s := PILLAR_SCALE * (1.0 + 0.12 * pulse)
			return [frame, s, Vector3(PILLAR_STRETCH.x, PILLAR_STRETCH.y * height_scale * maxf(grow, 0.01), PILLAR_STRETCH.z)])
		if heart != null:
			var gem_piece := _run(heart, 60.0, 0.001, func(_t: float, _age: float):
				var pillar: Dictionary = entry.Piece
				var first = pillar.Parts[0]
				var h: float = first.size.y if is_instance_valid(first) else 0.0
				return [frame * FxLib.cfxyz(0, h * 0.42, -0.25 * PILLAR_SCALE), 0.13 * SCALE * minf(h / 2.0, 1.0)])
			wall.Slabs.append(gem_piece)
		wall.Pillars.append(entry)
	# base slabs tilted up round the outside (12 to every 3.6 studs of radius) and crystal dust along the line
	var slab_count := int(floor(12.0 * radius / 3.6 + 0.5))
	_later(0.2, func():
		for k in range(1, 9):
			var a := k / 8.0 * TAU
			_floor_burst(centre + Vector3(cos(a), 0, sin(a)) * radius, 6, 8))
	for i in range(1, slab_count + 1):
		var angle := (i - 0.5) / slab_count * TAU + _rand(-0.1, 0.1)
		var outward := Vector3(cos(angle), 0, sin(angle))
		var spot := _ground(centre + outward * (radius + 0.9))
		var yaw := FxLib.look_at(spot, spot + outward)
		var parts := _toon("Slab" if i % 2 == 0 else "Slab2", _rgb(STONE[2 if i % 3 == 0 else 1]))
		var s := _rand(0.7, 1.0) * SCALE
		var born := _now()
		var piece := _run(parts, 60.0, 0.001, func(_t: float, _age: float):
			var age := _now() - born
			var rise := _back_out(clampf((age - 0.15) / 0.15, 0.0, 1.0))
			var lean := deg_to_rad(20) * rise
			if wall.Lowered != null:
				lean *= 1.0 - clampf((_now() - wall.Lowered) / 0.3, 0.0, 1.0)
			return [yaw * FxLib.angles(-lean, 0, 0), s])
		wall.Slabs.append(piece)
	# a safety net if WallLowered is lost
	var wall_duration: float = data.get("Duration", 5.0) if data.get("Duration") != null else 5.0
	_later(wall_duration + 1.0, func():
		if is_same(_walls.get(wall.Id), wall) and wall.Lowered == null:
			wall.Lowered = _now())


func _wall_lowered(data: Dictionary) -> void:
	var wall = _walls.get(data.get("Id"))
	if wall == null or wall.Lowered != null:
		return
	wall.Lowered = _now()
	var caster_root := _root(data.get("Caster"))
	if not caster_root.is_empty():
		_dust(_feet(caster_root) + _flat(_rlook(caster_root)) * 1.2, 1.4, 3)
	# shedding chips as they go down
	var pillars: Array = wall.Pillars
	for i in range(1, pillars.size() + 1):
		var entry: Dictionary = pillars[i - 1]
		if i % 2 == 0:
			_later((i - 1) / float(pillars.size()) * 0.2 + 0.05, func():
				var spot: Vector3 = wall.Centre + Vector3(cos(entry.Angle), 0, sin(entry.Angle)) * wall.Radius
				_chips(spot + UP * 1.5, 4, 4, 0.35, 4))
	_later(0.45, func():
		for entry in wall.Pillars:
			entry.Piece.Gone = true)
	# the slabs settle and fade
	_later(0.3, func():
		for slab in wall.Slabs:
			_fade_out(slab, 0.4))
	_walls.erase(data.Id)


## A shot that struck a standing wall: it shatters there and the nearest pillar pulses.
func _wall_struck(position: Vector3) -> void:
	for wall in _walls.values():
		if wall.Lowered == null:
			var offset := Vector3(position.x - wall.Centre.x, 0, position.z - wall.Centre.z)
			if absf(offset.length() - wall.Radius) < 1.6:
				var angle := fposmod(atan2(offset.z, offset.x), TAU)
				var best = null
				var best_gap := INF
				for entry in wall.Pillars:
					var gap := absf(fposmod(entry.Angle - angle + PI, TAU) - PI)
					if gap < best_gap:
						best = entry
						best_gap = gap
				if best != null:
					best.Pulse = _now()
				_flash(position, 0.5, 0.08)
				_sparks(position, 6, 9, 0.4, ORANGE)
				_chips(position, 4, 5, 0.3, 4)
				return


# ======================================================================= Avarice Aura (E)
# Aura = {Id, Caster, Ended, Duration}

func _set_hexed(c: Combatant, aura = null, aura_id = null) -> void:
	var current = _hexed.get(c.cid)
	if aura != null and current == null:
		var root := _root_of(c)
		if not _valid(root):
			return
		fx.set_glow(c, "PlutusHex", _rgb(K.HexCoat), 0.74, _rgb(K.HexMoteDeep))
		var tag := _label(root, "-20%", _rgb(K.HexMote), 0, 20)
		tag.set_meta("Offset", 4.4)
		var motes := _riding(root, Vector3(0, -2.6, 0), 60, {
			"Texture": SOFT,
			"Color": FxLib.cseq(_rgb(K.HexMote), _rgb(K.HexMoteDeep)),
			"Rate": 8.0,
			"Lifetime": FxLib.nr(0.4, 0.6),
			"Speed": FxLib.nr(1, 2),
			"SpreadAngle": Vector2(60, 60),
			"EmissionDirection": "Top",
			"Size": FxLib.seq(0, 0.2, 1, 0),
		})
		_hexed[c.cid] = {"Aura": aura_id, "Label": tag, "Motes": motes}
	elif aura == null and current != null:
		_hexed.erase(c.cid)
		fx.set_glow(c, "PlutusHex", null)
		if is_instance_valid(current.Label):
			current.Label.queue_free()
		if is_instance_valid(current.Motes):
			current.Motes.enabled = false


func _aura_created(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var caster: Combatant = root.C
	var radius: float = data.Radius
	var duration: float = data.Duration
	var aura := {"Id": data.Id, "Caster": caster, "Duration": duration, "Ended": null}
	var aura_id = data.Id
	_auras[aura_id] = aura
	var scale := radius / 4.5
	var born := _now()
	_flash(_rpos(root) + UP * 0.6, 0.3 * SCALE, 0.12, _neon(K.Aura.Hem))
	_glow(root, "PlutusHexGlow", _rgb(K.HexGlowPlutus), 0.87, _rgb(K.Aura.Edge), duration)
	# how far up the field stands: rises from flat in 0.23s, sinks back over its last 0.4s
	var rise := func() -> Array:
		var age := _now() - born
		var up := _back_out(minf(age / 0.23, 1.0))
		var fade := 0.0
		var end_at: float = aura.Ended if aura.Ended != null else born + duration
		var left := end_at - _now()
		if left < 0.4:
			var u := clampf(1.0 - left / 0.4, 0.0, 1.0)
			up *= 1.0 - u
			fade = u
		return [maxf(up, 0.01), fade]
	for n in AURA_PARTS:
		var key: String = AURA_KEY[n]
		var part := _mesh(n, _neon(K.Aura[key]), K.AuraTransparency[key], NEON)
		var base := part.transparency
		_run([part], duration + 0.6, 0.001, func(_t: float, _age: float):
			var r: Array = rise.call()
			part.transparency = base + (1.0 - base) * r[1]
			return [FxLib.cf(_feet(root) + UP * 0.03), scale, Vector3(1, AURA_STRETCH * r[0], 1)])
	# pulse rings every second
	for k in range(int(floor(duration - 0.5)) + 1):
		_later(k + 0.3, func():
			if not is_same(_auras.get(aura_id), aura) or aura.Ended != null:
				return
			var part := _mesh("PulseRing", _neon(K.Aura.Pulse), 0.1, NEON)
			_run([part], 0.73, 0.5, func(t: float, _age: float):
				return [FxLib.cf(_feet(root) + UP * 0.05), 0.4 + (radius - 0.4) * _sine_out(t)])
			var glow_ring := _mesh("PulseRing", _neon(K.Aura.Wall), 0.35, NEON)
			_run([glow_ring], 0.9, 0.6, func(t: float, _age: float):
				return [FxLib.cf(_feet(root) + UP * 0.04), 0.3 + (radius * 0.9 - 0.3) * _sine_out(t)])
			_floor_burst(_feet(root), 3, 10))
	# motes rising off the wall
	var mote := {}
	mote.fn = func():
		if not is_same(_auras.get(aura_id), aura) or aura.Ended != null or _now() - born > duration - 0.3:
			return
		var a := randf() * TAU
		var spot := _feet(root) + Vector3(cos(a), 0, sin(a)) * radius + UP * 0.3
		var part := _holder(FxLib.cf(spot))
		_emitter(part, {
			"Texture": SOFT,
			"Color": FxLib.cseq(_rgb(K.HexMote) if randf() < 0.5 else _rgb(K.HexMoteDeep)),
			"Lifetime": FxLib.nr(0.47),
			"Speed": FxLib.nr(_rand(1, 1.7) * SCALE / 0.47),
			"EmissionDirection": "Top",
			"Drag": 2.0,
			"Size": FxLib.seq(0, 0.25, 1, 0),
		}).emit(1)
		_expire(part, 0.8)
		_later(0.1, mote.fn)
	_later(0.2, mote.fn)
	# six gems burst out and orbit at the field's edge, dragging trails
	for i in range(1, 7):
		var gem := _toon("Gem", _rgb(K.Gems[GEM_ORDER[i - 1]]))
		var tip := _holder(FxLib.cf(_rpos(root)))
		_trail(tip, 0.2 * SCALE * 0.6, 1.1 / 1.35, K.TrailViolet if i % 2 == 0 else K.Trail)
		var phase := i / 6.0 * TAU
		_run(gem, duration + 0.4, 0.15, func(_t: float, _age: float):
			var age := _now() - born
			var out := _expo_out(minf(age / 0.27, 1.0))
			var end_at: float = aura.Ended if aura.Ended != null else born + duration
			var left := end_at - _now()
			if left < 0.3:
				out *= clampf(left / 0.3, 0.0, 1.0)
			var a := phase + age * 1.35
			var at := _feet(root) + Vector3(cos(a), 0, sin(a)) * radius * out + UP * 0.95 * SCALE
			tip.cframe = FxLib.cf(at)
			return [FxLib.cf(at) * FxLib.angles(age * 2.0, age * 3.0, 0), 0.55 * SCALE * maxf(out, 0.3)])
		_expire(tip, duration + 1.2)
	# the field's edge breathes particles: hex motes and sparkles rising off the rim, twinkles over its
	# floor, all riding with him
	var rim := _holder(FxLib.cf(_feet(root) + UP * 0.2))
	rim.size = Vector3(radius * 2.0, 0.2, radius * 2.0)
	_emitter(rim, {
		"Texture": SOFT,
		"Color": FxLib.cseq(_rgb(K.HexMote), _rgb(K.Aura.Wall)),
		"Rate": 45.0,
		"Shape": "Cylinder",
		"ShapeStyle": "Surface",
		"EmissionDirection": "Top",
		"Lifetime": FxLib.nr(0.6, 1),
		"Speed": FxLib.nr(2.5, 4.5),
		"Drag": 1.5,
		"Size": FxLib.seq(0, 0.45, 0.6, 0.3, 1, 0),
		"Transparency": FxLib.seq(0, 0.2, 1, 1),
	})
	_emitter(rim, _sparkle_props(35, VIOLET, 0.4, {
		"Shape": "Cylinder",
		"ShapeStyle": "Surface",
		"EmissionDirection": "Top",
		"Speed": FxLib.nr(3, 6),
		"Lifetime": FxLib.nr(0.4, 0.7),
		"Acceleration": Vector3(0, 1, 0),
	}))
	_emitter(rim, _sparkle_props(25, SAPPHIRE, 0.3, {
		"Shape": "Disc",
		"ShapeStyle": "Volume",
		"EmissionDirection": "Top",
		"Speed": FxLib.nr(0.3, 1),
		"Lifetime": FxLib.nr(0.5, 0.9),
		"Acceleration": Vector3.ZERO,
	}))
	var step_5 := func(_t: float):
		if _valid(root):
			rim.cframe = FxLib.cf(_feet(root) + UP * 0.2)
	_animate(duration, step_5, func(): _let_fade(rim, 1.2))
	_watch_hexed(root, aura, aura_id, radius, duration)


## Enemies inside the aura glow violet with a -20% tag, for as long as it lasts.
func _watch_hexed(root: Dictionary, aura: Dictionary, aura_id, radius: float, duration: float) -> void:
	var born := _now()
	var team: String = root.C.team
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var done: bool = not is_same(_auras.get(aura_id), aura) or aura.Ended != null or _now() - born > duration or not _valid(root)
		var centre := _rpos(root)
		for model in fx.client.world.combatant_list():
			if model != root.C and is_instance_valid(model):
				var r := _root_of(model)
				var p: Vector3 = model.global_position
				var inside: bool = not done and _alive(r) and model.team != team \
					and Vector3(p.x - centre.x, 0, p.z - centre.z).length() <= radius
				var current = _hexed.get(model.cid)
				if inside and current == null:
					_set_hexed(model, aura, aura_id)
				elif not inside and current != null and current.Aura == aura_id:
					_set_hexed(model, null)
		if done:
			conn.stop()


func _aura_ended(data: Dictionary) -> bool:
	var aura_id = data.get("Id")
	var aura = _auras.get(aura_id)
	if aura == null:
		return false
	if aura.Ended == null:
		aura.Ended = _now() + 0.4
	_later(1.0, func():
		if is_same(_auras.get(aura_id), aura):
			_auras.erase(aura_id))
	return true


# ======================================================================= Shatterquake (R)

func _quake_cast(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var d := _flat(data.Direction)
	var duration: float = data.Duration
	# the staff raised for the whole cast: crystal pours into its head, a glow swelling there, the ground in
	# front of him glittering more and more
	_gather(root, duration, 80)
	_glints(_staff_head(root, d) + UP * 0.6, 3, 3, 0.3)
	_later(duration * 0.5, func():
		if _valid(root):
			_flash(_staff_head(root, _flat(_rlook(root))), 0.7, duration * 0.5, _neon(SAPPHIRE[2])))
	for k in range(1, 5):
		_later(duration * k / 5.0, func():
			if _valid(root):
				var look := _flat(_rlook(root))
				_floor_burst(_feet(root) + look * (2.0 + k * 1.5), 2.0 + k, 6 + k * 3))
	# the slam (the Blender reel has its own)
	_later(duration, func():
		if USE_TOON or not _valid(root):
			return
		var look := _flat(_rlook(root))
		var head := _feet(root) + look * 1.3 * SCALE
		_flash(head + UP * 0.3, 0.45 * SCALE, 0.12)
		_shockwave(head, 2.5, 0.3, _rgb(SAPPHIRE[1]))
		_dust(head, 2.2, 6)
		_grit(head + UP * 0.3, 6, 6, 0.4))


## One spike of the break: a crystal bursting out of the floor at `spot`, leaning along `lean`, `height` studs
## tall, holding for `hold_time` and then sinking back into chips.
func _quake_spike(spot: Vector3, lean: Vector3, height: float, width: float, palette: Array, hold_time: float) -> void:
	var parts := _crystal_piece("Crystal", palette, 3 if randf() < 0.3 else 2)
	_run(parts, hold_time + 0.3, 0.25, func(_t: float, age: float):
		var grow := _back_out(minf(age / 0.11, 1.0))
		var sink := minf((age - hold_time) / 0.25, 1.0) if age > hold_time else 0.0
		var h := maxf(height * grow * (1.0 - sink * sink), 0.01)
		return [_pointing(spot - UP * 0.15, lean), 1.0, Vector3(width, h, width)])
	_later(hold_time + 0.05, func(): _chips(spot + UP * height * 0.4, 3, 6, 0.35, 5))


func _quake_break(data: Dictionary) -> void:
	var d := _flat(data.Direction)
	var origin := _ground(data.Origin)
	var range_: float = data.Range
	var half := deg_to_rad(float(data.Angle) / 2.0)
	_shake(origin, 0.4, 0.35)
	_hit_stop(0.04)
	var rows := int(floor((range_ - 1.0) / 1.1)) + 1
	var row := 0
	var distance := 1.1
	while distance <= range_:
		row += 1
		var row_distance := distance
		var this_row := row
		var share := row / float(rows) # 0 near him .. 1 at the far end
		var delay := row_distance / QUAKE_SPEED
		var arc := 2.0 * row_distance * sin(half)
		var count := maxi(1, int(floor(arc / 0.95 + 0.5)))
		var hold_time := 0.95 - 0.25 * share
		_later(delay, func():
			for k in range(1, count + 1):
				var a := 0.0 if count == 1 else -half + 2.0 * half * (k - 0.5) / count
				var dir := Basis(UP, a + _rand(-0.06, 0.06)) * d
				var spot := origin + dir * (row_distance + _rand(-0.3, 0.3))
				var side := dir.cross(UP) * _rand(-0.25, 0.25)
				var lean := (UP + dir * _rand(0.35, 0.65) + side).normalized()
				var height := _rand(1.1, 1.9) * (0.85 + 0.5 * share) * SCALE * 0.7
				var width := _rand(2.2, 2.9)
				_quake_spike(spot, lean, height, width, _crystal_of(k + this_row), hold_time)
				# a small cracked slab heaved up beside every other spike
				if (k + this_row) % 2 == 0:
					var slab_spot := spot - dir * 0.5 + dir.cross(UP) * 0.5
					var yaw := FxLib.look_at(slab_spot, slab_spot + dir) * FxLib.angles(0, _rand(-0.6, 0.6), 0)
					var parts := _toon("Slab" if k % 2 == 0 else "Slab2", _rgb(STONE[2 if k % 3 == 0 else 1]))
					var s := _rand(0.8, 1.1) * SCALE
					var tilt := deg_to_rad(_rand(15, 30))
					_run(parts, hold_time + 0.5, 0.4, func(_t: float, age: float):
						var heave := _back_out(minf(age / 0.1, 1.0))
						var settle := minf((age - hold_time) / 0.4, 1.0) if age > hold_time else 0.0
						return [yaw * FxLib.cfxyz(0, 0.1 * heave * (1.0 - settle), 0) * FxLib.angles(tilt * heave * (1.0 - settle), 0, 0), s])
			# the break's front: crystal sparkles and dust thrown up along the row
			var mid := origin + d * row_distance
			_floor_burst(mid, 4.0 + row_distance * 0.4, 6 + count * 2)
			_dust(mid, 1.4 + row_distance * 0.12, 2 + int(floor(count / 2.0))))
		distance += 1.1
	# a shockwave and the ring of the slam at his feet
	_shockwave(origin + d * 1.5, 3, 0.35, _rgb(SAPPHIRE[1]))
	for cid in data.get("Hits", []):
		var hit := _root(cid)
		if not hit.is_empty():
			var hp := _rpos(hit)
			var reach := Vector3(hp.x - origin.x, 0, hp.z - origin.z).length()
			_later(reach / QUAKE_SPEED, func():
				var p := _rpos(hit)
				_flash(p + UP * 0.3, 0.4 * SCALE, 0.1)
				_face_ring(p, _neon(K.Ring), 0.3, 1.0 * SCALE, 0.22)
				_sparks(p, 12, 12, 0.5, _rgb(SAPPHIRE[1])))


# Crystal climbs the target: 5 bands from the feet up, one every ~0.36s, each with two small spikes.
# Encased = {Pieces: [Piece], Token, Saved: {MeshInstance3D: Material} or null, Label, Watch}

func _crystallizing(data: Dictionary) -> void:
	var root := _root(data.get("Target"))
	if root.is_empty():
		return
	var cid: int = root.C.cid
	var entry: Dictionary = _encased.get(cid, {"Pieces": [], "Token": 0, "Saved": null, "Label": null})
	_encased[cid] = entry
	entry.Token += 1
	var token: int = entry.Token
	var duration: float = data.get("Duration", 2.0) if data.get("Duration") != null else 2.0
	var step := duration / 5.5
	for i in range(1, 6):
		_later(step * (i - 1), func():
			if not is_same(_encased.get(cid), entry) or entry.Token != token or not _alive(root):
				return
			var height := -2.8 + (i - 0.5) * 0.95
			var palette := _crystal_of(i)
			var parts := _crystal_piece("Band", palette)
			var spin := randf() * TAU
			var piece := _run(parts, duration - step * (i - 1) + 2.2, 0.1, func(_t: float, age: float):
				var grow := _back_out(minf(age / 0.12, 1.0))
				var rp := _rpos(root)
				var base := Vector3(rp.x, rp.y + height, rp.z)
				return [FxLib.cf(base) * FxLib.angles(0, spin, 0), BAND_SCALE, Vector3(grow * BAND_FIT, maxf(grow, 0.2) * 0.55, grow * BAND_FIT)])
			entry.Pieces.append(piece)
			for k in range(1, 3):
				var a := spin + k * PI + _rand(-0.4, 0.4)
				var outward := Vector3(cos(a), 0, sin(a))
				var cparts := _crystal_piece("Crystal", _crystal_of(i + k))
				var spike := _run(cparts, duration - step * (i - 1) + 2.2, 0.1, func(_t: float, age: float):
					var grow := _back_out(minf(age / 0.12, 1.0))
					var rp := _rpos(root)
					var base := Vector3(rp.x, rp.y + height, rp.z) + outward * 0.85 * BAND_FIT
					return [_pointing(base, (outward + UP * 0.6).normalized()), 1.0, Vector3(0.5, 0.55 * grow + 0.01, 0.5) * SCALE])
				entry.Pieces.append(spike)
			_glints(_rpos(root) + UP * height, 2, 3, 0.25))
	# if it ends without a petrify (cleansed), the bands fade away
	_later(duration + 0.4, func():
		if is_same(_encased.get(cid), entry) and entry.Token == token and entry.Saved == null:
			for piece in entry.Pieces:
				_fade_out(piece, 0.3)
			_encased.erase(cid))


## The body's own parts (not its glowing crest and nose, the Godot body's stand-ins for the Roblox
## ChampionCrest / CombatantRing that were left as they are).
static func _body_parts(c: Combatant) -> Array:
	var out := []
	if c.body == null:
		return out
	for part in c.body.get_children():
		if part is MeshInstance3D and part.material_override is StandardMaterial3D and not part.material_override.emission_enabled:
			out.append(part)
	return out


## Turned to crystal: the bands vanish into a crystal shell over the whole body until the petrify ends.
func _petrified(cid: int, duration: float) -> void:
	var root := _root(cid)
	if root.is_empty():
		return
	var target: Combatant = root.C
	var entry: Dictionary = _encased.get(cid, {"Pieces": [], "Token": 0, "Saved": null, "Label": null})
	_encased[cid] = entry
	for piece in entry.Pieces:
		piece.Gone = true
	entry.Pieces = []
	if entry.Saved == null:
		var saved := {}
		for part in _body_parts(target):
			saved[part] = part.material_override
			# Roblox Material Ice, Reflectance 0.15
			var ice := StandardMaterial3D.new()
			ice.albedo_color = _rgb(SAPPHIRE[1])
			ice.roughness = 0.3
			ice.metallic_specular = 0.6
			part.material_override = ice
		entry.Saved = saved
	fx.set_glow(target, "PlutusCrystal", _rgb(SAPPHIRE[2]), 0.7, _rgb(SAPPHIRE[2]))
	if USE_TOON:
		_toon_petrified(root, entry)
	else:
		var at := _rpos(root)
		_flash(at + UP * 0.4, 0.42 * SCALE, 0.12)
		_face_ring(at, _neon(K.Ring), 0.4, 1.2 * SCALE, 0.25)
		_chips(at + UP, 8, 7, 0.35, 6)
		_glints(at + UP, 5, 5, 0.3)
		_shake(at, 0.12, 0.15)
		# four spikes jut from the shell
		for i in range(1, 5):
			var a := i / 4.0 * TAU + 0.4
			var outward := Vector3(cos(a), 0, sin(a))
			var h := -1.6 + i * 0.9
			var parts := _crystal_piece("Crystal", _crystal_of(i))
			var piece := _run(parts, duration + 0.3, 0.15, func(_t: float, age: float):
				var grow := _back_out(minf(age / 0.1, 1.0))
				return [_pointing(_rpos(root) + UP * h + outward * 0.8, (outward + UP * 0.5).normalized()), 1.0, Vector3(0.6, 0.9 * grow + 0.01, 0.6) * SCALE])
			entry.Pieces.append(piece)
	entry.Label = _label(root, "PETRIFIED", _rgb(SAPPHIRE[2]), 0, 22)
	# the shell comes off when the status clears (the Status_Petrified attribute)
	if entry.get("Watch") != null:
		return
	var watch := {}
	watch.fn = func(key: String, value):
		if key != "Status_Petrified" or value != null:
			return
		if is_instance_valid(target) and target.attr_changed.is_connected(watch.fn):
			target.attr_changed.disconnect(watch.fn)
		entry.erase("Watch")
		if not is_same(_encased.get(cid), entry):
			return
		_encased.erase(cid)
		var saved_looks: Dictionary = entry.Saved if entry.Saved != null else {}
		for part in saved_looks:
			if is_instance_valid(part):
				part.material_override = saved_looks[part]
		if _valid(root):
			fx.set_glow(target, "PlutusCrystal", null)
		for piece in entry.Pieces:
			piece.Gone = true
		if is_instance_valid(entry.Label):
			entry.Label.queue_free()
		if USE_TOON:
			_toon_unpetrified(entry)
			return
		var p := _rpos(root)
		_chips(p + UP, 14, 9, 0.4, 7)
		_glints(p + UP, 6, 6, 0.3)
		_flash(p + UP * 0.4, 0.35 * SCALE, 0.1)
	entry.Watch = watch.fn
	target.attr_changed.connect(watch.fn)


# ======================================================================= the Blender exports (USE_TOON)
# res://assets/vfx/plutus_* (vfx/PlutusGodot/README.md), played by ToonEffect. Each export is a 5-second demo
# reel at 30 fps: several beats one after another, Plutus at the origin facing +X, at Myth scale (2x here).
# Every server event plays its beat's frame window: start_frame on the beat, the other beats' pieces hidden
# (ToonEffect.isolate), freed when the window ends. Pieces that land on an enemy are anchored so the spot the
# reel's enemy stood on lands on the real one; pieces that travel with Plutus ride his live position. The
# frame numbers are the reels' (1-based), read off the exported tracks against vfx/PlutusToon/README.md.
# The reels' status coats were shaped for a capsule stand-in, so enemies keep the Godot coats (fx.set_glow,
# the petrify ice) and get only the reels' shards, pips, bands and glints.

const TOON_SCALE := 2.0 # Myth's 2.76-tall Plutus onto the 5.5-stud body
const AURA_TOON_SCALE := 1.2 # the reel's 4.5 field radius onto the 5.4 zone
const QUAKE_TOON_SCALE := 1.5 # the reel's 9.5 cone onto the 14.25 range
## The petrify bands fit the capsule stand-in (about 0.6 across, 1.6 tall); the blocky body is ~2 x 5.5.
const BAND_TOON_SCALE := Vector3(2.9, 3.2, 2.9)
const FPS := 30.0
# Covetous Staff: the press frame of each swing (the head sweeps from the next frame, the hit pops 3 later)
const T_CLEAVE := [5.0, 20.0]
const T_CLEAVE_END := 16.0 # frames after the press: the tail has eaten the crescent, the glints are down
const T_CLEAVE_HIT := [Vector3(4.40, 0, -0.40), Vector3(4.70, 0, -0.50)] # where the reel's enemy stood
const T_HIT_END := 22.0 # a hit pop's chips are down 22 frames after its press
const T_PIERCE := 34.0 # the staff levels; the lance grows on 35 and rides to 43, shatters 44-69
const T_PIERCE_END := 70.0
const T_PIERCE_RIDE := 43.0
const T_LUNGE_FROM := Vector3(1.2, 0, 0) # the stand-in's feet as the lunge starts (the kick dust)
const T_LANCE_AHEAD := 1.5 # the lance rides 1.5 ahead of him
const T_PIERCE_HIT := 37.0
const T_PIERCE_HIT_AT := Vector3(4.80, 0, -0.60)
# Crystal Barrage: shot 0 is sapphire, shot 1 violet (the reel alternates)
const T_DRAW := [3.0, 46.0] # motes drawn into the staff head through the channel
const T_SHOT := [6.0, 14.0] # muzzle frame of each shot
const T_SHOT_HOLD := 3.0 # frames into the flight it holds while the real shot flies
const T_SHOT_HIT := [11.0, 18.0]
const T_SHOT_FROM := [Vector3(1.67, 0, 0), Vector3(1.85, 0, 0)]
const T_SHOT_END := [Vector3(8.20, 0, 0.12), Vector3(8.32, 0, 0)]
const T_SHOT_FADE := 5.0 # the trail is gone 4-5 frames after the hit
const T_STACK := [[2.0, 8.0], [9.0, 15.0]] # plutus_barrage_target: [from, hold] for 1 and 2 stacks
const T_PROC := [16.0, 22.0] # the third crystal goes in, the stuck ones swell and vanish, the pips flash
const T_LAPSE := [104.0, 117.0] # the stacks time out: the crystals and pips fade
const T_BURST := [25.0, 66.0] # the 3-hit burst (spikes on 29, 0.13 after the hit; shards down by 66)
const T_BURST_AT := Vector3(8.86, 0, 0)
const PIP_LIFT := 1.6 # studs: the reel's pips (4.96 up at 2x) sat inside the blocky head
# Burrow
const T_DIVE := [4.0, 60.0] # press 4, slam 8 (0.13 s), slabs settle and fade by 55
const T_SINK := 6.4 # he sinks 3.2 (x2) in 0.2 s
## The tunnel pops, one every 0.1 s: [frame, the reel's spot]. Pops 2, 6 and 10 carry the crystal tip.
const T_POPS := [[14.0, Vector3(0.14, 0, 0.03)], [17.0, Vector3(0.76, 0, 0.12)], [20.0, Vector3(1.67, 0, 0.29)],
		[23.0, Vector3(2.66, 0, 0.44)], [26.0, Vector3(3.5, 0, 0.55)], [29.0, Vector3(3.96, 0, 0.61)],
		[32.0, Vector3(4.08, 0, 0.57)], [35.0, Vector3(4.45, 0, 0.41)], [38.0, Vector3(5.04, 0, 0.14)],
		[41.0, Vector3(5.75, 0, -0.17)], [44.0, Vector3(6.5, 0, -0.52)], [47.0, Vector3(7.18, 0, -0.84)],
		[50.0, Vector3(7.71, 0, -1.11)]]
const T_POP_END := 16.0
const T_SURFACE := [54.0, 98.0] # he bursts out on 54; slabs land by 83, the spike ring sinks by ~95
const T_SURFACE_AT := Vector3(8.0, 0, -1.2)
const T_STUN := [54.0, 72.0]
const T_STUN_AT := Vector3(9.10, 0, -1.90)
const T_SHIELD := [66.0, 150.0] # 0.4 s after surfacing, the coat and plates, fading over the last second
# Crystal Bulwark
const T_WALL := [6.0, 45.0] # the slam ring on 6, pillars sweep up 7-22; holds on 45 (all standing)
const T_WALL_DROP := [110.0, 146.0] # the recast: pillars sink 114-122, chips and slabs gone by 146
const T_WALL_RADIUS := 3.6
const T_ORB := [72.0, 100.0] # a shot shattering on the wall
const T_ORB_AT := Vector3(-3.88, 0, 1.15)
# Avarice Aura
const T_AURA := [6.0, 149.0] # the cast pop on 6, the field rises; it has sunk flat by 149
const T_AURA_SINK := 137.0 # where an early end jumps to
# Shatterquake
const T_QUAKE := [9.0, 80.0] # the slam on 9, rows break out 11-16, settle and crumble by ~70
const T_QUAKE_ROWS := [11.0, 16.0, 1.5, 9.1] # first row frame, last row frame, their reach (reel units)
const T_QUAKE_HIT_AT := Vector3(4.60, 0, -0.90) # enemy A, reached on 13
const T_QUAKE_HIT := 12.0
const T_CLIMB := [13.0, 72.0] # glints while the bands climb (enemy A: hit 13, petrified 73)
const T_PETRIFY := 73.0 # pop, ring, chips and the still glints over the shell
const T_BANDS := [2.0, 59.0] # plutus_petrify_target: bands climb 2-59 (2 s), hold
const T_SHELL := [60.0, 128.0] # shell spikes jut on 61; held until the petrify clears
const T_SHELL_END := 137.0

## One beat playing: {Fx: ToonEffect, Hold: frame it freezes on (-1 none), End: frame it is freed on,
## Speed, Ride: Callable(fx) run every frame (or empty)}.
var _toon_runs: Array = []
var _toon_marks: Dictionary = {} # target cid -> [stuck crystals run, pips run]
var _toon_shots: Dictionary = {} # projectile id -> {Run, K, Origin, Direction, Speed, Range, StartTime}
var _toon_walls: Dictionary = {} # wall id -> {Run, Centre, Radius}
var _toon_auras: Dictionary = {} # zone id -> [runs]
var _toon_warmed := false


## A keep-filter for ToonEffect.isolate: names (without "PCH_") starting with one of `keep` (all if empty),
## minus those starting with one of `drop`.
static func _names(keep: Array, drop: Array = []) -> Callable:
	return func(n: String) -> bool:
		var s := n.trim_prefix("PCH_")
		for p in drop:
			if s.begins_with(p):
				return false
		if keep.is_empty():
			return true
		for p in keep:
			if s.begins_with(p):
				return true
		return false


## Plays frames `from`..`to` of export `id` at `at` (on the floor), its +X turned along `aim`, showing only
## the pieces `keep` accepts. With `anchor` (a spot in the reel, its units) that spot lands on `at` instead of
## the reel's origin. Returns the run.
func _slice(id: String, at: Vector3, aim: Vector3, from: float, to: float, keep: Callable, scale = TOON_SCALE, anchor = null) -> Dictionary:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	var e: ToonEffect
	if anchor != null:
		e = ToonEffect.spawn_anchored(id, fx, at, anchor, aim, Vector3(1, 0, 0), s)
	else:
		e = ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)
	e.start_frame = from
	if keep.is_valid():
		e.isolate(keep)
	e._process(0.0) # pose it on `from` now, not on frame 1 for its first drawn frame
	var run := {"Fx": e, "Hold": -1.0, "End": to, "Speed": 1.0, "Ride": Callable()}
	_toon_runs.append(run)
	return run


## Moves a run on to frame `from`, playing until `hold` (-1: no hold), freed at `end` (null: unchanged).
static func _seek(run: Dictionary, from: float, hold := -1.0, end = null) -> void:
	var e = run.Fx
	if not is_instance_valid(e):
		return
	run.Hold = hold
	if end != null:
		run.End = end
	e.speed = run.Speed
	e.start_frame = from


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
		if run.Ride.is_valid():
			run.Ride.call(e)
		if f >= run.End:
			e.queue_free()
			_toon_runs.remove_at(i)


## Once his player's body is in: every reel drawn once, tiny, just under the floor at his feet, so their
## shaders compile now and the first cast of each doesn't stall (a first Shatterquake played ~0.6 s late).
func _warm_toon() -> void:
	if _toon_warmed or not fx.is_inside_tree():
		return
	var me = fx.client.local_body() if fx.client else null
	if me == null:
		return
	_toon_warmed = true
	ToonEffect.prewarm_render(fx, _ground(me.global_position, -1.5))


static func _free_run(run) -> void:
	if run is Dictionary and is_instance_valid(run.Fx):
		run.Fx.queue_free()


## His Blender body (Combatant._toon_body), or null.
static func _toon_body_of(c: Combatant) -> Node3D:
	if c == null or c.body == null:
		return null
	return c.body.get_node_or_null("ToonBody") as Node3D


## Where his model's stand-in root is in the world: the Blender body's own root, else his feet turned to his
## facing at 2x.
func _body_frame(root: Dictionary) -> Transform3D:
	var model := _toon_body_of(root.C) if _valid(root) else null
	var rest := model.find_child("PCH_Staff_Plutus", true, false) as Node3D if model else null
	if rest:
		return rest.global_transform
	var d := _flat(_rlook(root))
	return Transform3D(Basis(UP, atan2(-d.x, -d.z) + PI / 2.0).scaled(Vector3.ONE * TOON_SCALE), _feet(root))


## Keeps the reel's stand-in Plutus node `node_name` on the real body, so what hangs off it (the shield
## coat and plates, the hex glow) sits on him and turns with him.
func _ride_body(run: Dictionary, root: Dictionary, node_name: String) -> void:
	var e: ToonEffect = run.Fx
	var node := e.find_child(node_name, true, false) as Node3D
	if node == null:
		return
	run.Ride = func(_e):
		if not _valid(root):
			return
		var local := e.global_transform.affine_inverse() * node.global_transform
		e.global_transform = _body_frame(root) * local.affine_inverse()
	run.Ride.call(e)


## Keeps the reel point `anchor` (its units, on the floor) on his feet.
func _ride_feet(run: Dictionary, root: Dictionary, anchor: Vector3) -> void:
	run.Ride = func(e: ToonEffect):
		if _valid(root):
			e.global_position = _feet(root) - e.global_basis * anchor


# ----------------------------------------------------------------------- Covetous Staff (LMB)

func _toon_cleave(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var k := 1 if int(data.get("ComboStep", 0)) == 2 else 0
	var d := _flat(data.Direction)
	var from: float = T_CLEAVE[k]
	var swing := _slice("plutus_staff", _feet(root), d, from, from + T_CLEAVE_END, _names(["Staff_Cleave%d_" % k]))
	swing.Fx.follow = root.C # the crescent stays on him as he steps through it
	for cid in data.get("Hits", []):
		var hit := fx.combatant(cid)
		if hit != null:
			_slice("plutus_staff", _ground(hit.global_position), d, from, from + T_HIT_END, _names(["Staff_Hit%d_" % k]), TOON_SCALE, T_CLEAVE_HIT[k])


## The pierce: ghosts, streaks and the kick stay where the lunge began; the lance rides ahead of him until it
## stops, then bursts there.
func _toon_pierce(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var from_p := _ground(data.From)
	var travel: Vector3 = data.To - data.From
	var d := _flat(travel) if travel.length() > 0.1 else _flat(_rlook(root))
	_slice("plutus_staff", from_p, d, T_PIERCE, T_PIERCE_END, _names(["Staff_Ghost", "Staff_Streak", "Staff_Kick"]), TOON_SCALE, T_LUNGE_FROM)
	var lance := _slice("plutus_staff", from_p, d, T_PIERCE, T_PIERCE_END, _names(["Staff_Lance", "Staff_StopSp"]), TOON_SCALE, T_LUNGE_FROM)
	var node := (lance.Fx as ToonEffect).find_child("PCH_Staff_Lance", true, false) as Node3D
	if node == null:
		return
	lance.Ride = func(e: ToonEffect):
		if e.current_frame() > T_PIERCE_RIDE or not _valid(root):
			return
		var want := _feet(root) + d * T_LANCE_AHEAD * TOON_SCALE
		var have := node.global_position
		e.global_position += Vector3(want.x - have.x, 0, want.z - have.z)


func _toon_pierce_hit(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	var caster := fx.combatant(data.get("Caster"))
	if target == null:
		return
	var d := _flat(target.global_position - caster.global_position) if caster != null else _flat(-FxLib.look(target.global_transform))
	_slice("plutus_staff", _ground(target.global_position), d, T_PIERCE_HIT, T_PIERCE_HIT + T_HIT_END, _names(["Staff_HitP_"]), TOON_SCALE, T_PIERCE_HIT_AT)
	_hit_stop(0.04)
	_shake(target.global_position, 0.12, 0.15)


# ----------------------------------------------------------------------- Crystal Barrage (RMB)

func _toon_channel(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var run := _slice("plutus_barrage", _feet(root), _flat(_rlook(root)), T_DRAW[0], T_DRAW[1], _names(["Barrage_Draw"]))
	# the motes keep to his staff head as he walks and turns
	run.Ride = func(e: ToonEffect):
		if _valid(root):
			var d := _flat(_rlook(root))
			e.global_transform = Transform3D(Basis(UP, atan2(-d.x, -d.z) + PI / 2.0).scaled(Vector3.ONE * TOON_SCALE), _feet(root))


func _toon_shot(data: Dictionary) -> void:
	var k := 1 if data.get("Style", "") == "Violet" else 0
	var d := _flat(data.Direction)
	var origin: Vector3 = data.Origin
	_slice("plutus_barrage", _ground(origin), d, T_SHOT[k], T_SHOT[k] + 3.0, _names(["Barrage_Muzzle%d" % k]), TOON_SCALE, T_SHOT_FROM[k])
	var keep := _names(["Barrage_Shot%d" % k, "Barrage_ShotTip%d" % k, "Barrage_Trail%d" % k, "Barrage_TrailV%d" % k])
	var run := _slice("plutus_barrage", _ground(origin), d, T_SHOT[k], 999.0, keep, TOON_SCALE, T_SHOT_FROM[k])
	run.Hold = T_SHOT[k] + T_SHOT_HOLD
	var shot := {"Run": run, "K": k, "Origin": origin, "Direction": d, "Speed": data.Speed, "Range": data.Range, "StartTime": data.StartTime}
	_toon_shots[data.Id] = shot
	var node := (run.Fx as ToonEffect).find_child("PCH_Barrage_Shot%d" % k, true, false) as Node3D
	if node == null:
		return
	# the reel's shot (78 studs/s at 2x) is held mid-flight and carried along the real one's path
	run.Ride = func(e: ToonEffect):
		var at: Vector3 = _shot_position(shot)[0]
		var have := node.global_position
		e.global_position += Vector3(at.x - have.x, 0, at.z - have.z)


func _toon_shot_ended(data: Dictionary) -> bool:
	var shot = _toon_shots.get(data.get("Id"))
	if shot == null:
		return false
	_toon_shots.erase(data.Id)
	var run: Dictionary = shot.Run
	var k: int = shot.K
	var at: Vector3 = data.Position if data.get("Position") != null else _shot_position(shot)[0]
	var reason: String = data.get("Reason", "")
	# the shot plays out its hit frames from where it ended: it goes in and its trail closes up behind it
	run.Ride = Callable()
	if is_instance_valid(run.Fx):
		var e: ToonEffect = run.Fx
		e.global_position = _ground(at) - e.global_basis * T_SHOT_END[k]
		_seek(run, T_SHOT_HIT[k], -1.0, T_SHOT_HIT[k] + T_SHOT_FADE)
	if reason == "Hit" or reason == "Wall" or reason == "Countered":
		_slice("plutus_barrage", _ground(at), shot.Direction, T_SHOT_HIT[k] - 1.0, T_SHOT_HIT[k] + 19.0, _names(["Barrage_Hit%d_" % k]), TOON_SCALE, T_SHOT_END[k])
	if reason == "Wall":
		_toon_wall_struck(at)
	return true


func _toon_mark_stacks(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if target == null:
		return
	var cid := target.cid
	var runs = _toon_marks.get(cid) # [stuck crystals, pips]
	if runs != null and not is_instance_valid(runs[0].Fx):
		runs = null
	var source := fx.combatant(data.get("Source"))
	var d := _flat(target.global_position - source.global_position) if source != null else _flat(-FxLib.look(target.global_transform))
	var stacks := int(data.get("Stacks", 0))
	if data.get("Proc", false):
		# the third crystal: the stuck ones swell and go, the pips flash; seven spikes burst out of them
		if runs != null:
			for run in runs:
				_seek(run, T_PROC[0], -1.0, T_PROC[1])
			_toon_marks.erase(cid)
		_slice("plutus_barrage", _ground(target.global_position), d, T_BURST[0], T_BURST[1], _names(["Barrage_Burst"]), TOON_SCALE, T_BURST_AT)
		_later(0.13, func(): _shake(target.global_position, 0.15, 0.18))
		return
	if stacks <= 0:
		if runs != null:
			for run in runs:
				_seek(run, T_LAPSE[0], -1.0, T_LAPSE[1])
			_toon_marks.erase(cid)
		return
	var step: Array = T_STACK[mini(stacks, 2) - 1]
	if runs == null:
		var at := _ground(target.global_position)
		runs = [_slice("plutus_barrage_target", at, d, step[0], 999.0, _names(["Barrage_Stuck"])),
				_slice("plutus_barrage_target", at, d, step[0], 999.0, _names(["Barrage_Pip"]))]
		# the pips sat over the capsule's head; the blocky body's head and crest are taller
		(runs[1].Fx as ToonEffect).get_child(0).position.y += PIP_LIFT / TOON_SCALE
		for run in runs:
			run.Fx.follow = target
		_toon_marks[cid] = runs
	else:
		for run in runs:
			_seek(run, step[0])
	for run in runs:
		run.Hold = step[1]


# ----------------------------------------------------------------------- Burrow (SPACE)

func _toon_burrow_started(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var cid: int = root.C.cid
	var token: int = _burrowing.get(cid, 0) + 1
	_burrowing[cid] = token
	var d := _flat(_rlook(root))
	_slice("plutus_burrow", _feet(root), d, T_DIVE[0], T_DIVE[1], _names(["Burrow_Dive"]))
	_later(0.13, func(): _shake(_feet(root), 0.1, 0.15))
	# the slam at 0.13, then he sinks 6.4 into the floor in 0.2 s and is gone
	var model := _toon_body_of(root.C)
	_animate(0.33, func(t: float):
		if _burrowing.get(cid) != token:
			return
		if is_instance_valid(model):
			model.position.y = -Config.ROOT_HEIGHT - T_SINK * clampf((t * 0.33 - 0.13) / 0.2, 0.0, 1.0)
		_set_hidden(root, clampf((t - 0.4) / 0.6, 0.0, 1.0)))
	_burrow_preview(root, cid, token)
	# the tunnel: the reel's pops in turn, each placed on his live position
	var state := {"Pops": 0}
	var tunnel := {}
	tunnel.fn = func():
		if _burrowing.get(cid) != token or not _valid(root):
			return
		_set_hidden(root, 1.0)
		var i: int = state.Pops % T_POPS.size()
		state.Pops += 1
		var pop: Array = T_POPS[i]
		_slice("plutus_burrow", _feet(root), _flat(_rlook(root)), pop[0], pop[0] + T_POP_END, _names(["Burrow_Trail%02d_" % i]), TOON_SCALE, pop[1])
		_later(0.1, tunnel.fn)
	_later(0.33, tunnel.fn)


const BURROW_AUTHORED_RADIUS := 4.5


func _toon_burrow_surfaced(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var cid: int = root.C.cid
	_burrowing[cid] = _burrowing.get(cid, 0) + 1
	var at := _ground(data.Position)
	if root.C == fx.client.local_body() and ((_feet(root) - at) * Vector3(1, 0, 1)).length() < 3.0:
		at = _feet(root) # ours: right under us, not where the server last saw us
	# up in 0.13 s (BACK out)
	var model := _toon_body_of(root.C)
	_set_hidden(root, 0.0)
	var step_rise := func(t: float):
		if is_instance_valid(model):
			model.position.y = -Config.ROOT_HEIGHT - T_SINK * (1.0 - _back_out(t))
	_animate(0.13, step_rise, func():
		if is_instance_valid(model):
			model.position.y = -Config.ROOT_HEIGHT)
	var d := _flat(_rlook(root))
	# the eruption was authored for a 4.5-stud surfacing radius: grown to the ability's
	var radius: float = data.get("Radius", BURROW_AUTHORED_RADIUS) if data.get("Radius") != null else BURROW_AUTHORED_RADIUS
	_slice("plutus_burrow", at, d, T_SURFACE[0], T_SURFACE[1], _names(["Burrow_Up"]), TOON_SCALE * radius / BURROW_AUTHORED_RADIUS, T_SURFACE_AT)
	_shake(at, 0.32, 0.26)
	_hit_stop(0.03)
	# each enemy hit: the stun pop and glints from the reel, the Godot stun coat
	for cid_hit in data.get("Hits", []):
		var hit := _root(cid_hit)
		if not hit.is_empty():
			_glow(hit, "PlutusStun", _rgb(K.StunCoat), 0.8, _rgb(SAPPHIRE[2]), 0.25, 0.2)
			_slice("plutus_burrow", _feet(hit), _flat(_rpos(hit) - at), T_STUN[0], T_STUN[1], _names(["Burrow_HitA_", "Burrow_StunGlintA"]), TOON_SCALE, T_STUN_AT)
	# the shield coat and its four plates, 0.4 s after surfacing, riding him
	var shield: float = data.get("Shield", 0.0) if data.get("Shield") != null else 0.0
	if shield > 0.0:
		var duration: float = data.get("ShieldDuration", 3.0) if data.get("ShieldDuration") != null else 3.0
		var run := _slice("plutus_burrow", at, d, T_SHIELD[0] - 12.0, T_SHIELD[1], _names(["Burrow_Shield_", "Burrow_Plate", "Burrow_ShieldPop"]))
		run.Speed = (T_SHIELD[1] - T_SHIELD[0] + 12.0) / (duration * FPS)
		run.Fx.speed = run.Speed
		_ride_body(run, root, "PCH_Burrow_Plutus")
		_later(0.4, func():
			if _alive(root):
				var amount := str(int(shield)) if is_equal_approx(shield, round(shield)) else str(shield)
				_label(root, "+" + amount, _rgb(K.ShieldCoat), 0.9, 24))


# ----------------------------------------------------------------------- Crystal Bulwark (Q)

func _toon_wall_raised(data: Dictionary) -> void:
	var centre := _ground(data.Position)
	var caster := _root(data.get("Caster"))
	var d := _flat(_rlook(caster)) if not caster.is_empty() else Vector3(1, 0, 0)
	var radius: float = data.Radius
	var run := _slice("plutus_wall", centre, d, T_WALL[0], 999.0, _names([], ["Wall_Bump", "Wall_Orb"]), radius / T_WALL_RADIUS) # the reel ring is 3.6
	run.Hold = T_WALL[1]
	var wall := {"Run": run, "Centre": centre, "Radius": radius}
	var id = data.Id
	_toon_walls[id] = wall
	_later(0.07, func(): _shake(centre, 0.12, 0.18))
	# a safety net if WallLowered is lost
	var wall_duration: float = data.get("Duration", 5.0) if data.get("Duration") != null else 5.0
	_later(wall_duration + 1.0, func():
		if is_same(_toon_walls.get(id), wall):
			_toon_wall_lowered({"Id": id}))


func _toon_wall_lowered(data: Dictionary) -> void:
	var wall = _toon_walls.get(data.get("Id"))
	if wall == null:
		return
	_toon_walls.erase(data.Id)
	_seek(wall.Run, T_WALL_DROP[0], -1.0, T_WALL_DROP[1])


## A shot that struck a standing wall: the reel's shatter at that spot of the ring.
func _toon_wall_struck(position: Vector3) -> void:
	for wall in _toon_walls.values():
		var offset := Vector3(position.x - wall.Centre.x, 0, position.z - wall.Centre.z)
		if absf(offset.length() - wall.Radius) < 1.6 and offset.length() > 0.1:
			var e := ToonEffect.spawn_anchored("plutus_wall", fx, _ground(position), T_ORB_AT, offset, T_ORB_AT.normalized(), Vector3.ONE * TOON_SCALE)
			e.start_frame = T_ORB[0]
			e.isolate(_names(["Wall_Orb"]))
			e._process(0.0)
			_toon_runs.append({"Fx": e, "Hold": -1.0, "End": T_ORB[1], "Speed": 1.0, "Ride": Callable()})
			_shake(position, 0.06, 0.1)
			return


# ----------------------------------------------------------------------- Avarice Aura (E)

func _toon_aura_created(data: Dictionary) -> void:
	var root := _root(data.get("Caster"))
	if root.is_empty():
		return
	var radius: float = data.Radius
	var duration: float = data.Duration
	var aura := {"Id": data.Id, "Caster": root.C, "Duration": duration, "Ended": null}
	_auras[data.Id] = aura
	var d := _flat(_rlook(root))
	var speed := (T_AURA[1] - T_AURA[0]) / (duration * FPS) # the reel's field lasts the zone's duration
	# the field, pulses, motes and gems at the zone's radius, following him (it doesn't turn with him)
	var field := _slice("plutus_aura", _feet(root), d, T_AURA[0], T_AURA[1], _names([], ["Aura_Glow_", "Aura_Drag"]), AURA_TOON_SCALE * radius / 5.4)
	field.Speed = speed
	field.Fx.speed = speed
	field.Fx.follow = root.C
	# the hex glow on his body, at body scale, turning with him
	var glow := _slice("plutus_aura", _feet(root), d, T_AURA[0], T_AURA[1], _names(["Aura_Glow_"]))
	glow.Speed = speed
	glow.Fx.speed = speed
	_ride_body(glow, root, "PCH_Aura_Plutus")
	_toon_auras[data.Id] = [field, glow]
	_watch_hexed(root, aura, data.Id, radius, duration)


func _toon_aura_ended(data: Dictionary) -> bool:
	var runs = _toon_auras.get(data.get("Id"))
	if runs == null:
		return false
	_toon_auras.erase(data.Id)
	for run in runs:
		if is_instance_valid(run.Fx) and run.Fx.current_frame() < T_AURA_SINK:
			_seek(run, T_AURA_SINK, -1.0, T_AURA[1])
	_aura_ended(data)
	return true


# ----------------------------------------------------------------------- Shatterquake (R)

func _toon_quake(data: Dictionary) -> void:
	var d := _flat(data.Direction)
	var origin := _ground(data.Origin)
	var range_: float = data.Range
	var s := QUAKE_TOON_SCALE * range_ / 14.25
	_slice("plutus_petrify", origin, d, T_QUAKE[0], T_QUAKE[1], _names(["Petrify_Slam", "Petrify_Slab", "Petrify_Spike", "Petrify_FrontDust"]), s)
	_shake(origin, 0.4, 0.35)
	_hit_stop(0.04)
	# each enemy hit: the reel's pop as the break reaches them (the reel's rows race out faster than 40/s)
	for cid in data.get("Hits", []):
		var hit := _root(cid)
		if hit.is_empty():
			continue
		var hp := _rpos(hit)
		var reach := Vector3(hp.x - origin.x, 0, hp.z - origin.z).length() / s
		var u := clampf((reach - T_QUAKE_ROWS[2]) / (T_QUAKE_ROWS[3] - T_QUAKE_ROWS[2]), 0.0, 1.0)
		var row_frame: float = lerpf(T_QUAKE_ROWS[0], T_QUAKE_ROWS[1], u)
		_later(maxf(row_frame - T_QUAKE_HIT - 1.0, 0.0) / FPS, func():
			if _valid(hit):
				_slice("plutus_petrify", _feet(hit), d, T_QUAKE_HIT, T_QUAKE_HIT + T_HIT_END, _names(["Petrify_HitA_"]), TOON_SCALE, T_QUAKE_HIT_AT))


## Crystal climbs the target: the reel's bands and their spikes (not its capsule shell), glints round them.
func _toon_crystallizing(data: Dictionary) -> void:
	var root := _root(data.get("Target"))
	if root.is_empty():
		return
	var cid: int = root.C.cid
	var entry: Dictionary = _encased.get(cid, {"Pieces": [], "Token": 0, "Saved": null, "Label": null})
	_encased[cid] = entry
	entry.Token += 1
	var token: int = entry.Token
	_free_run(entry.get("Toon"))
	var duration: float = data.get("Duration", 2.0) if data.get("Duration") != null else 2.0
	var source := fx.combatant(data.get("Source"))
	var d := _flat(_rpos(root) - source.global_position) if source != null else _flat(-_rlook(root))
	var bands := _slice("plutus_petrify_target", _feet(root), d, T_BANDS[0], 999.0, _names([], ["Petrify_ShellA"]), BAND_TOON_SCALE)
	bands.Hold = T_BANDS[1]
	bands.Speed = (T_BANDS[1] - T_BANDS[0]) / (duration * FPS)
	bands.Fx.speed = bands.Speed
	bands.Fx.follow = root.C
	entry.Toon = bands
	var climb := _slice("plutus_petrify", _feet(root), d, T_CLIMB[0], T_CLIMB[1], _names(["Petrify_ClimbA"]), TOON_SCALE, T_QUAKE_HIT_AT)
	_ride_feet(climb, root, T_QUAKE_HIT_AT)
	# if it ends without a petrify (cleansed), the bands go
	_later(duration + 0.4, func():
		if is_same(_encased.get(cid), entry) and entry.Token == token and entry.Saved == null:
			_free_run(entry.get("Toon"))
			_encased.erase(cid))


## Turned to crystal (called from _petrified, which swaps the body to ice): the reel's shell spikes, the
## pop, ring and chips, glints while it lasts.
func _toon_petrified(root: Dictionary, entry: Dictionary) -> void:
	var run = entry.get("Toon")
	var d := _flat(-_rlook(root))
	if run == null or not is_instance_valid(run.Fx):
		run = _slice("plutus_petrify_target", _feet(root), d, T_SHELL[0], 999.0, _names([], ["Petrify_ShellA"]), BAND_TOON_SCALE)
		run.Fx.follow = root.C
		entry.Toon = run
	run.Speed = 1.0
	_seek(run, T_SHELL[0], T_SHELL[1])
	var pop := _slice("plutus_petrify", _feet(root), d, T_PETRIFY, 150.0, _names(["Petrify_PopA", "Petrify_RingA", "Petrify_ChipsA", "Petrify_StillA"]), TOON_SCALE, T_QUAKE_HIT_AT)
	_ride_feet(pop, root, T_QUAKE_HIT_AT)
	entry.ToonPop = pop
	_shake(_rpos(root), 0.12, 0.15)


## The petrify cleared: the shell spikes play out and the glints stop.
func _toon_unpetrified(entry: Dictionary) -> void:
	var run = entry.get("Toon")
	if run != null:
		_seek(run, T_SHELL[1], -1.0, T_SHELL_END)
	_free_run(entry.get("ToonPop"))


# ----------------------------------------------------------------------- events

## The Blender-export version of handle(). Returns null for the events it leaves to the Roblox-mesh path
## (the cast gathers, the burrow surfacing telegraph, the petrify status, Death's clean-up).
func _toon_handle(kind: String, data: Dictionary):
	var ability = data.get("AbilityId")
	if kind == "ConeStrike":
		if ability == "CovetousStaff":
			_toon_cleave(data)
			return true
		elif ability == "Shatterquake":
			_toon_quake(data)
			return true
	elif kind == "Dash" and ability == "CovetousStaff":
		_toon_pierce(data)
		return true
	elif kind == "DashCollided" and ability == "CovetousStaff":
		_toon_pierce_hit(data)
		return true
	elif kind == "ChannelStarted" and ability == "CrystalBarrage":
		_toon_channel(data)
		return true
	elif kind == "ProjectileSpawned" and ability == "CrystalBarrage":
		_toon_shot(data)
		return true
	elif kind == "ProjectileEnded":
		if _toon_shot_ended(data):
			return true
		if data.get("Reason") == "Wall" and data.get("Position") != null:
			_toon_wall_struck(data.Position)
		return false
	elif kind == "MarkStacks" and (ability == "CrystalBarrage" or (ability == null and _is_plutus(data.get("Source")))):
		_toon_mark_stacks(data)
		return true
	elif kind == "BurrowStarted":
		_toon_burrow_started(data)
		return true
	elif kind == "BurrowSurfaced":
		_toon_burrow_surfaced(data)
		return true
	elif kind == "WallRaised":
		_toon_wall_raised(data)
		return true
	elif kind == "WallLowered":
		_toon_wall_lowered(data)
		return true
	elif kind == "ZoneCreated" and ability == "AvariceAura":
		_toon_aura_created(data)
		return true
	elif kind == "ZoneEnded":
		return _toon_aura_ended(data)
	elif kind == "Crystallizing":
		_toon_crystallizing(data)
		return true
	elif kind == "Death" and int(data.get("Target", 0)) != 0:
		var cid := int(data.Target)
		var marks = _toon_marks.get(cid)
		if marks != null:
			_toon_marks.erase(cid)
			for run in marks:
				_seek(run, T_LAPSE[0], -1.0, T_LAPSE[1])
		var model := _toon_body_of(fx.combatant(cid))
		if model != null:
			model.position.y = -Config.ROOT_HEIGHT
	return null


# ======================================================================= events

## Draws the event if it is one of Plutus'; returns true when it replaces the generic effect.
func handle(kind: String, data: Dictionary) -> bool:
	if USE_TOON:
		var drawn = _toon_handle(kind, data)
		if drawn != null:
			return drawn
	var ability = data.get("AbilityId")
	if kind == "ConeStrike":
		if ability == "CovetousStaff":
			_cleave(data)
			return true
		elif ability == "Shatterquake":
			_quake_break(data)
			return true
	elif kind == "Dash" and ability == "CovetousStaff":
		_pierce(data)
		return true
	elif kind == "DashCollided" and ability == "CovetousStaff":
		_pierce_hit(data)
		var lance = _lances.get(int(data.get("Caster", 0)))
		if lance != null:
			_later(0.17, lance.Burst)
		return true
	elif kind == "CastStarted" and ability == "Shatterquake":
		_quake_cast(data)
		return false # the generic cast bar and cone telegraph still show
	elif kind == "CastStarted" and ability == "CrystalBarrage":
		_barrage_wind_up(data)
		return false
	elif kind == "CastStarted" and ability == "CrystalBulwark":
		var root := _root(data.get("Caster"))
		if not root.is_empty():
			_gather(root, data.Duration, 60)
		return false
	elif kind == "ChannelStarted" and ability == "CrystalBarrage":
		_channel_started(data)
		return true
	elif kind == "ProjectileSpawned" and ability == "CrystalBarrage":
		_shot_spawned(data)
		return true
	elif kind == "ProjectileEnded":
		if _shot_ended(data):
			return true
		if data.get("Reason") == "Wall" and data.get("Position") != null:
			_wall_struck(data.Position)
	elif kind == "MarkStacks" and (ability == "CrystalBarrage" or (ability == null and _is_plutus(data.get("Source")))):
		_mark_stacks(data)
		return true
	elif kind == "BurrowStarted":
		_burrow_started(data)
		return true
	elif kind == "BurrowSurfacing":
		_burrow_surfacing(data)
		return true
	elif kind == "BurrowSurfaced":
		_burrow_surfaced(data)
		return true
	elif kind == "WallRaised":
		_wall_raised(data)
		return true
	elif kind == "WallLowered":
		_wall_lowered(data)
		return true
	elif kind == "ZoneCreated" and ability == "AvariceAura":
		_aura_created(data)
		return true
	elif kind == "ZoneEnded":
		return _aura_ended(data)
	elif kind == "Crystallizing":
		_crystallizing(data)
		return true
	elif kind == "StatusApplied" and data.get("Status") == "Petrified" and _encased.has(int(data.get("Target", 0))):
		_petrified(int(data.Target), data.get("Duration", 1.5) if data.get("Duration") != null else 1.5)
		return true
	elif kind == "PetrifyEnded" and _encased.has(int(data.get("Target", 0))):
		return true # the shell shatters when Status_Petrified clears
	elif kind == "Death" and int(data.get("Target", 0)) != 0:
		var cid := int(data.Target)
		if _marked.has(cid):
			_clear_mark(cid, false)
		var target := fx.combatant(cid)
		if target != null:
			_set_hexed(target, null)
			for key in ["PlutusStun", "PlutusShield", "PlutusHexGlow"]:
				_unglow(target, key)
		if _burrowing.has(cid):
			_burrowing[cid] += 1
			if target != null:
				fx.set_body_hidden(target, 0.0)
	return false
