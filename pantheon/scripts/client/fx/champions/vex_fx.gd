class_name VexFx
extends RefCounted
## Vex's kit as approved in Blender (vfx/Vex/vex_kit.blend), rebuilt from the same meshes (VexFx_ library).
## Port of VexFx.module.lua. Glowing pieces are a pale Neon core inside a coloured Neon shell; streaks and
## glints are additive sprites tinted per ability.
##
##   Starshard (LMB)       spawn("Star"): spinning gold star in a violet shell, twin ribbons, gold glints
##   Piercing Bolt (RMB)   spawn("Lance"): crystal lance with corkscrew ribbons and a fading wake; pierce
##   Arcane Snare (E)      spawn("Snare"): pink orb in spinning gyroscope rings; shackles on the root
##   Prism Ward (Q)        new_prism_stance: three prisms orbiting Vex; reflect when a shot is turned back
##   Astral Barrage (R)    barrage_strike (warning ring + falling gold star), barrage_impact
##   Phase Shift (Space)   phase_burst when she dissolves and when she reforms
## Casts: new_cast(kind) draws the wind-up at Vex's hand (and the lance's floor lane).

const PREFIX := "VexFx_"
const SPARK := "rbxassetid://110902944443310"
const FLARE := "rbxassetid://130671782879476"
const TRAIL := "rbxassetid://79626073838039"

const VIOLET := Color8(150, 105, 255)
const GOLD := Color8(255, 190, 70)
const CYAN := Color8(110, 215, 255)
const PINK := Color8(255, 110, 215)
const WHITE := Color(1, 1, 1)
# Neon pushes bright colours to white under bloom; the snare uses deeper pinks so it stays pink.
const SNARE_DEEP := Color8(200, 40, 150)
const SNARE_RING := Color8(235, 70, 185)

const KINDS := {
	"Star": {"Color": VIOLET, "Accent": GOLD},
	"Lance": {"Color": CYAN, "Accent": CYAN},
	"Snare": {"Color": PINK, "Accent": PINK},
}
const MARK_RADII := [1.9, 2.6]
const MARK_COLORS := [GOLD, VIOLET]

var fx: FxWorld
## False when some meshes could not be loaded; the router then uses the generic glow effects.
var ready := false
var _marks: Dictionary = {} # target cid -> {Rings, Target, ExpiresAt, Conn}


func init(world: FxWorld) -> void:
	fx = world
	ready = FxLib.load_library(PREFIX, ["Star", "StarShell", "Lance", "LanceShell", "SnareCore", "Ring", "Shard", "Prism", "GoldStar"])


func _size(mesh_name: String) -> Vector3:
	return FxLib.template(PREFIX, mesh_name).get("Size", Vector3.ONE)


static func _lighten(color: Color, amount: float) -> Color:
	return color.lerp(WHITE, amount)


## A Roblox MeshPart is centred on its mesh's bounding box, but VexMeshes are not (the lance's box centre
## sits 0.85 studs ahead of its model origin), so each mesh is moved onto its box centre once.
static var _centred: Dictionary = {}


static func _centred_mesh(mesh_name: String) -> Mesh:
	if _centred.has(mesh_name):
		return _centred[mesh_name]
	var tpl := FxLib.template(PREFIX, mesh_name)
	var source: Mesh = tpl.get("Mesh")
	if source == null:
		return null
	var aabb := source.get_aabb()
	var centre := aabb.position + aabb.size / 2.0
	var result: Mesh = source
	if centre.length() > 1e-4:
		var arrays := source.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for k in range(verts.size()):
			verts[k] -= centre
		arrays[Mesh.ARRAY_VERTEX] = verts
		var moved := ArrayMesh.new()
		moved.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result = moved
	_centred[mesh_name] = result
	return result


func _mesh(mesh_name: String, color: Color, transparency: float, scale := 1.0) -> FxPart:
	var part := fx.mesh(PREFIX, mesh_name)
	var centred := _centred_mesh(mesh_name)
	if centred != null:
		part.mesh_node.mesh = centred
	part.color = color
	part.transparency = transparency
	part.size = _size(mesh_name) * scale
	return part


func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.6, "Rate": 0.0, "Rotation": FxLib.nr(0)}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


## Runs update(alpha) every frame for `duration` (alpha 0..1, quad-out eased), then `done`.
func _animate(duration: float, update: Callable, done := Callable()) -> void:
	var start := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := minf((Sched.clock() - start) / duration, 1.0)
		update.call(1.0 - (1.0 - t) * (1.0 - t))
		if t >= 1.0:
			conn.stop()
			if done.is_valid():
				done.call()


static func _cone_direction(forward: Vector3, degrees: float, lift: float) -> Vector3:
	var f := FxLib.flat_unit(forward)
	var yaw := deg_to_rad((randf() * 2.0 - 1.0) * degrees)
	return ((Basis(Vector3.UP, yaw) * f) + Vector3(0, randf() * lift, 0)).normalized()


## A 3D crystal shard flung along `velocity`, tumbling, slowing and shrinking away.
func _fling_shard(from: Vector3, velocity: Vector3, life: float, scale: float, color: Color) -> void:
	var shard := _mesh("Shard", color, 0.05, scale * 0.6)
	var base := _size("Shard") * scale
	var spin := FxLib.angles(randf() * 6, randf() * 6, randf() * 6)
	shard.cframe = FxLib.look_at(from, from + velocity) * spin
	var finish := from + velocity * life + Vector3(0, -1, 0)
	var tumble := FxLib.angles(randi_range(-8, 8), randi_range(-8, 8), randi_range(-4, 4))
	fx.tween(shard, life * 0.25, {"size": base}, "Back", "Out")
	fx.tween(shard, life, {"cframe": FxLib.look_at(finish, finish + velocity) * spin * tumble}, "Quad", "Out")
	fx.later(life * 0.4, func():
		if is_instance_valid(shard):
			fx.tween(shard, life * 0.6, {"size": base * 0.05, "transparency": 0.6}, "Quad", "In"))
	fx.debris(shard, life + 0.05)


## One-shot spray of streaks from `at` along its LookVector (cone half-angle `spread`).
func _spikes(at: Transform3D, color: Color, count: int, spread: float, speed: Vector2, size: float) -> void:
	var part := fx.holder(at)
	_emitter(part, {
		"Texture": SPARK,
		"Color": FxLib.cseq(_lighten(color, 0.35), color),
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Front",
		"SpreadAngle": Vector2(spread, spread),
		"Speed": speed,
		"Lifetime": FxLib.nr(0.15, 0.28),
		"Drag": 5.0,
		"Size": FxLib.seq(0, size, 1, 0),
	}).emit(count)
	fx.debris(part, 1.0)


## A ring (torus) that expands from r0 to r1 studs while thinning and fading.
func _ring_pulse(frame: Transform3D, color: Color, r0: float, r1: float, life: float) -> void:
	var ring := _mesh("Ring", color, 0.05)
	var unit := _size("Ring") / (_size("Ring").x / 2.0) # size for a 1-stud radius
	ring.size = unit * r0
	ring.cframe = frame
	fx.tween(ring, life, {"size": Vector3(unit.x * r1, unit.y * r1 * 0.35, unit.z * r1), "transparency": 1.0}, "Quad", "Out")
	fx.debris(ring, life + 0.05)


func _flash(position: Vector3, color: Color, light_range: float, brightness: float, life: float) -> void:
	var part := fx.holder(FxLib.cf(position))
	var light := fx.light(part, {"Color": color, "Range": light_range, "Brightness": brightness})
	fx.tween(light, life, {"brightness": 0.0}, "Quad", "Out")
	fx.debris(part, life + 0.05)


# ======================================================================= projectiles
# A double helix of glowing segments trailing behind a projectile, as in Blender (the ribbon meshes
# there): Strands strands of Segments short parts winding Turns times over Length studs, spinning about
# the flight axis. Segments fade toward the tail, and none are drawn behind the launch point, so the
# helix grows out of Vex's hand.

func _new_helix(color: Color, strands: int, segments: int, length: float, radius: float, turns: float, spin: float, thickness: float) -> Dictionary:
	var helix := {"Parts": [], "Length": length, "Radius": radius, "Turns": turns, "Spin": spin}
	for strand in range(1, strands + 1):
		for i in range(1, segments + 1):
			var t := (i - 0.5) / segments # 0 at the head, 1 at the tail
			var p := fx.holder()
			p.name = "VexHelix"
			p.transparency = 0.05 + 0.9 * pow(t, 1.3)
			p.material = "Neon"
			p.color = _lighten(color, 0.45 * (1.0 - t))
			p.size = Vector3(thickness * (1.0 - 0.6 * t), thickness * (1.0 - 0.6 * t), length / segments * 1.35)
			helix.Parts.append({"Part": p, "Strand": strand, "T": t})
	return helix


func _place_helix(helix: Dictionary, frame: Transform3D, age: float, travelled: float, strands: int) -> void:
	var spin: float = age * helix.Spin * TAU
	var step: float = helix.Length / (helix.Parts.size() / float(strands))
	for seg in helix.Parts:
		var back: float = seg.T * helix.Length
		var part: FxPart = seg.Part
		if back > travelled:
			part.local_transparency_modifier = 1.0
		else:
			part.local_transparency_modifier = 0.0
			var phase: float = spin + (seg.Strand - 1) / float(strands) * TAU + seg.T * helix.Turns * TAU
			var radius: float = helix.Radius * (0.6 + 0.7 * seg.T) * clampf(age / 0.06, 0.2, 1.0)
			var here := (frame * FxLib.cfxyz(cos(phase) * radius, sin(phase) * radius, back)).origin
			var next_phase: float = phase + helix.Turns * TAU * (step / helix.Length)
			var there := (frame * FxLib.cfxyz(cos(next_phase) * radius, sin(next_phase) * radius, back + step)).origin
			part.cframe = FxLib.look_at(here, there) * FxLib.cfxyz(0, 0, -step / 2.0)


func spawn(kind: String, origin: Vector3, direction: Vector3) -> Dictionary:
	var spec: Dictionary = KINDS[kind]
	var dir := FxLib.flat_unit(direction)
	var carrier := fx.holder(FxLib.look_at(origin, origin + dir))
	var handle := {
		"Kind": kind, "Part": carrier, "Pieces": [], "Emitters": [], "Light": null, "Helices": [],
		"Origin": origin, "Born": Sched.clock(), "Finished": false, "Wake": null, "WakeStart": null,
	}
	if kind == "Star":
		# Neon blooms toward white, so the core stays saturated gold and the shell fairly transparent.
		handle.Pieces.append({"Part": _mesh("Star", GOLD, 0.0), "Spin": Vector3(0, 0, 6)})
		handle.Pieces.append({"Part": _mesh("StarShell", VIOLET, 0.5), "Spin": Vector3(0, 0, 6)})
		# twin ribbons: 1.4 turns over 3 studs (Blender T_RibA/T_RibB)
		handle.Helices.append(_new_helix(VIOLET, 2, 14, 3.2, 0.55, 1.4, -5, 0.2))
	elif kind == "Lance":
		handle.Pieces.append({"Part": _mesh("Lance", _lighten(CYAN, 0.6), 0.0), "Spin": Vector3.ZERO})
		handle.Pieces.append({"Part": _mesh("LanceShell", CYAN, 0.35), "Spin": Vector3.ZERO})
		# the signature double helix: 3 turns over 9 studs (Blender T_LRibA/T_LRibB)
		handle.Helices.append(_new_helix(CYAN, 2, 30, 9, 0.45, 3, -6, 0.22))
		# the long wake left along the path, from the launch point to the lance
		var start_part := fx.holder(FxLib.cf(origin))
		var a0 := start_part.attachment()
		var a1 := carrier.attachment()
		handle.Wake = fx.beam(carrier, {
			"Attachment0": a0, "Attachment1": a1, "Texture": TRAIL, "TextureMode": "Stretch", "TextureSpeed": 0.0,
			"FaceCamera": true, "Width0": 0.25, "Width1": 0.6, "LightEmission": 1.0, "Brightness": 1.6,
			"Color": FxLib.cseq(CYAN), "Transparency": FxLib.seq(0, 0.7, 1, 0.1),
		})
		handle.WakeStart = start_part
	else: # Snare: a pink core inside three gyroscope rings
		# small saturated core (a pale one blooms to white and hides the rings), thin gyroscope rings
		var core := _mesh("SnareCore", SNARE_DEEP, 0.1)
		handle.Pieces.append({"Part": core, "Spin": Vector3.ZERO, "Scale": 0.65})
		var axes := [Vector3(4, 0, 0), Vector3(0, 5, 0), Vector3(3, 3, 0)]
		for i in range(axes.size()):
			var ring := _mesh("Ring", SNARE_RING, 0.0)
			ring.size = _size("Ring") * 0.95
			handle.Pieces.append({"Part": ring, "Spin": axes[i] * (1.0 + (i + 1) * 0.2)})
	# glints shed along the flight
	handle.Emitters.append(_emitter(carrier, {
		"Texture": FLARE, "Color": FxLib.cseq(spec.Accent), "Brightness": 1.0,
		"Rate": 18.0 if kind == "Snare" else 28.0, "Lifetime": FxLib.nr(0.3, 0.5), "Speed": FxLib.nr(1.5, 3.5),
		"SpreadAngle": Vector2(180, 180), "Acceleration": Vector3(0, 4, 0), "Drag": 2.0, "Size": FxLib.seq(0, 0.45, 1, 0),
	}))
	handle.Light = fx.light(carrier, {"Color": spec.Color, "Range": 11.0, "Brightness": 2.5})
	# release burst at the hand
	_spikes(FxLib.look_at(origin, origin + dir), spec.Accent, 6, 30, FxLib.nr(12, 22), 1.1)
	move(handle, origin, dir)
	return handle


func move(handle: Dictionary, position: Vector3, direction: Vector3) -> void:
	if handle.Finished:
		return
	var dir := FxLib.flat_unit(direction)
	var age: float = Sched.clock() - handle.Born
	var grow := clampf(age / 0.05, 0.4, 1.0)
	var frame := FxLib.look_at(position, position + dir)
	handle.Part.cframe = frame
	for piece in handle.Pieces:
		var part: FxPart = piece.Part
		var spin: Vector3 = piece.Spin * age * TAU
		# The star mesh lies flat (facing the top-down camera) and spins about the vertical.
		var orient := FxLib.angles(0, spin.z, 0) if handle.Kind == "Star" else FxLib.angles(spin.x, spin.y, spin.z)
		part.cframe = frame * orient
		var scale: float = piece.get("Scale", 0.95 if part.mesh_name == "Ring" else 1.0)
		part.size = _size(part.mesh_name) * grow * scale
	var travelled := Geo.flat(position - handle.Origin).length()
	for helix in handle.Helices:
		_place_helix(helix, frame, age, travelled, 2)


## Ends a flight. "Hit" plays the ability's impact; anything else breaks it into shards.
func finish(handle: Dictionary, position: Vector3, direction: Vector3, reason: String) -> void:
	var dir := FxLib.flat_unit(direction)
	move(handle, position, dir)
	handle.Finished = true
	for e in handle.Emitters:
		e.enabled = false
	fx.tween(handle.Light, 0.25, {"brightness": 0.0}, "Quad", "Out")
	for piece in handle.Pieces:
		var part: FxPart = piece.Part
		fx.tween(part, 0.1, {"transparency": 1.0, "size": part.size * 0.5}, "Quad", "Out")
		fx.debris(part, 0.12)
	for helix in handle.Helices:
		for seg in helix.Parts:
			var part: FxPart = seg.Part
			fx.tween(part, 0.2, {"transparency": 1.0, "size": part.size * Vector3(0.3, 0.3, 1)}, "Quad", "Out")
			fx.debris(part, 0.22)
	if handle.Wake != null:
		fx.tween(handle.Wake, 0.35, {"width0": 0.0, "width1": 0.0}, "Quad", "Out")
	if handle.WakeStart != null:
		fx.debris(handle.WakeStart, 0.6)
	fx.debris(handle.Part, 0.6)

	var spec: Dictionary = KINDS[handle.Kind]
	var at := FxLib.look_at(position, position + dir)
	if reason == "Hit":
		if handle.Kind == "Star":
			_spikes(at, GOLD, 9, 55, FxLib.nr(14, 24), 1.3)
			for i in range(4):
				_fling_shard(position, _cone_direction(dir, 55, 0.6) * (7 + randf() * 5), 0.35, 0.8, VIOLET)
			_ring_pulse(at, VIOLET, 0.3, 2.2, 0.22)
		elif handle.Kind == "Snare":
			_spikes(at, PINK, 6, 60, FxLib.nr(12, 20), 1.1)
		else:
			_spikes(at, CYAN, 6, 25, FxLib.nr(20, 30), 1.2)
		_flash(position, spec.Color, 12, 3, 0.25)
	else:
		for i in range(8 if handle.Kind == "Lance" else 5):
			_fling_shard(position, _cone_direction(dir, 35, 0.3) * (5 + randf() * 6), 0.4, 0.6, spec.Color)
		_spikes(at, spec.Accent, 4, 30, FxLib.nr(6, 12), 0.9)


## Piercing Bolt passing through a target: a ring around the bolt's path and sparks carrying on.
func pierce(position: Vector3, direction: Vector3) -> void:
	var dir := FxLib.flat_unit(direction)
	var at := FxLib.look_at(position, position + dir)
	_ring_pulse(at * FxLib.angles(deg_to_rad(90), 0, 0), CYAN, 0.4, 2.0, 0.2)
	_spikes(at, CYAN, 6, 22, FxLib.nr(20, 32), 1.2)
	for i in range(3):
		_fling_shard(position, _cone_direction(dir, 30, 0.5) * (8 + randf() * 5), 0.3, 0.6, CYAN)
	_flash(position, CYAN, 10, 3, 0.2)


# ======================================================================= casts
# Cast = {Parts, Update: Callable(progress, root_position, facing)}

func _gather_emitter(parent: Node3D, color: Color, rate: float) -> FxEmitter:
	return _emitter(parent, {
		"Texture": FLARE, "Color": FxLib.cseq(color), "Shape": "Sphere", "ShapeStyle": "Surface", "ShapeInOut": "Inward",
		"Rate": rate, "Lifetime": FxLib.nr(0.16), "Speed": FxLib.nr(13, 15),
		"Size": FxLib.seq(0, 0.25, 0.6, 0.55, 1, 0.1), "Transparency": FxLib.seq(0, 1, 0.3, 0.1, 1, 0.4),
	})


## A faint lane on the floor plus a bright fill that races to its end over the cast.
func _floor_lane(color: Color, width: float, length: float) -> Array:
	var lane := fx.holder()
	lane.material = "Neon"
	lane.color = color
	lane.transparency = 0.8
	lane.size = Vector3(width, 0.05, length)
	var fill := fx.holder()
	fill.name = "LaneFill"
	fill.material = "Neon"
	fill.color = color
	fill.transparency = 0.3
	fill.size = Vector3(width * 0.7, 0.05, 0.05)
	return [lane, fill]


## `length` is the lane's length in studs (the ability's range from in front of Vex); the lance and
## the snare draw one.
func new_cast(kind: String, floor_y: float, length: float) -> Dictionary:
	var gather := fx.holder()
	gather.size = Vector3.ONE * 4.5
	var parts: Array = [gather]
	var forming: Array = []
	var rings: Array = []
	var lane = null
	var lane_fill = null
	if kind == "Star":
		_gather_emitter(gather, GOLD, 40)
		forming = [_mesh("Star", GOLD, 0.0), _mesh("StarShell", VIOLET, 0.5)]
	elif kind == "Lance":
		_gather_emitter(gather, CYAN, 70)
		forming = [_mesh("Lance", _lighten(CYAN, 0.6), 0.0), _mesh("LanceShell", CYAN, 0.35)]
		for i in range(3):
			rings.append(_mesh("Ring", CYAN, 0.1))
		var made := _floor_lane(CYAN, 0.7, length)
		lane = made[0]
		lane_fill = made[1]
	else:
		_gather_emitter(gather, PINK, 50)
		forming = [_mesh("SnareCore", _lighten(PINK, 0.5), 0.0)]
		# the snare orb is wide, so its lane is wider too
		var made := _floor_lane(PINK, 1.9, length)
		lane = made[0]
		lane_fill = made[1]
	if lane != null:
		parts.append(lane)
		parts.append(lane_fill)
	parts.append_array(forming)
	parts.append_array(rings)
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
			var hand := root_position + facing * 1.4 + Vector3(0, 0.4, 0)
			gather.cframe = FxLib.cf(hand)
			var grow := 0.05 + 0.8 * progress * progress
			var frame := FxLib.look_at(hand, hand + facing)
			for p in forming:
				p.size = _size(p.mesh_name) * grow
				p.cframe = frame * FxLib.angles(0, progress * PI, 0) if kind == "Star" else frame
			for i in range(rings.size()):
				var radius := maxf(2.4 - i * 0.4 - 2.1 * progress, 0.25)
				rings[i].size = unit * radius
				rings[i].cframe = frame * FxLib.cfxyz(0, 0, -(0.6 + i * 0.9)) * FxLib.angles(deg_to_rad(90), 0, 0)
			if lane != null:
				var start := Vector3(root_position.x, floor_y + 0.06, root_position.z) + facing * 1.0
				var lane_frame := FxLib.look_at(start, start + facing)
				lane.cframe = lane_frame * FxLib.cfxyz(0, 0, -length / 2.0)
				var filled := maxf(length * progress, 0.05)
				lane_fill.size = Vector3(lane.size.x * 0.7, 0.05, filled)
				lane_fill.cframe = lane_frame * FxLib.cfxyz(0, 0.01, -filled / 2.0)
	# Preview: the floor lane, hidden from enemies (Effects._module_cast)
	return {"Parts": parts, "Update": update, "Preview": [lane, lane_fill] if lane != null else []}


# ======================================================================= Prism Ward

## Stance = {Parts, Update: Callable(root_position)}
func new_prism_stance() -> Dictionary:
	var prisms := []
	for i in range(3):
		prisms.append(_mesh("Prism", _lighten(VIOLET, 0.65), 0.0))
	var born := Sched.clock()
	var update := func(root_position: Vector3):
			var age := Sched.clock() - born
			var grow := clampf(age / 0.1, 0.2, 1.0)
			for i in range(prisms.size()):
				var a := age * PI * 1.5 + i / 3.0 * TAU
				var offset := Vector3(cos(a), 0, sin(a)) * 1.7
				var point := root_position + Vector3(0, 0.9, 0) + offset
				prisms[i].size = _size("Prism") * grow
				prisms[i].cframe = FxLib.look_at(point, point + offset) * FxLib.angles(deg_to_rad(90), 0, 0)
	return {"Parts": prisms, "Update": update}


## A shot turned back by Prism Ward: violet streaks and shards and a ring facing the attacker.
func reflect(position: Vector3, toward_attacker: Vector3) -> void:
	var dir := FxLib.flat_unit(toward_attacker)
	var at := FxLib.look_at(position, position + dir)
	_spikes(at, VIOLET, 8, 70, FxLib.nr(10, 18), 1.2)
	for i in range(6):
		_fling_shard(position, _cone_direction(dir, 70, 0.6) * (6 + randf() * 5), 0.35, 0.7, VIOLET)
	_ring_pulse(at * FxLib.angles(deg_to_rad(90), 0, 0), VIOLET, 0.3, 2.4, 0.22)
	_flash(position, VIOLET, 12, 3, 0.25)


# ======================================================================= Arcane Snare root

## A rune circle under the target and three shackle rings snapping tight around it, following it for
## `duration`, then shattering.
func shackles(target: Combatant, floor_y: float, duration: float) -> void:
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var rune := _mesh("Ring", PINK, 0.1)
	var rings := []
	for i in range(3):
		rings.append(_mesh("Ring", PINK, 0.05))
	var born := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var age := Sched.clock() - born
		if age >= duration or not is_instance_valid(target) or target.removed:
			conn.stop()
			for ring in [rune] + rings:
				fx.tween(ring, 0.15, {"size": ring.size * 1.4, "transparency": 1.0}, "Quad", "Out")
				fx.debris(ring, 0.16)
			if is_instance_valid(target):
				var at := target.global_position
				for i in range(6):
					_fling_shard(at, _cone_direction(Vector3.RIGHT, 180, 0.6) * (5 + randf() * 5), 0.35, 0.6, PINK)
			return
		var floor_point := Vector3(target.global_position.x, floor_y + 0.06, target.global_position.z)
		var rune_grow := 1.0 - pow(1.0 - minf(age / 0.13, 1.0), 3)
		rune.size = Vector3(unit.x * 2.2 * rune_grow, unit.y * 0.6, unit.z * 2.2 * rune_grow)
		rune.cframe = FxLib.cf(floor_point) * FxLib.angles(0, age * 1.2, 0)
		for i in range(rings.size()):
			var t := clampf((age - i * 0.03) / 0.12, 0.0, 1.0)
			# snaps from wide to just outside the target's body (characters are about 2 studs wide)
			var radius := 2.4 - 1.0 * (1.0 - pow(1.0 - t, 3))
			rings[i].size = unit * radius
			rings[i].cframe = FxLib.cf(floor_point + Vector3(0, 0.8 + i * 1.2, 0)) * FxLib.angles(0, age * (-2.0 if i % 2 == 1 else 2.0), 0)


# ======================================================================= Starshard marks
# One ring on the floor around the target per stack (gold inside, violet outside), turning in opposite
# directions and following the target, until the stacks lapse or proc.

func _clear_marks(cid: int, pop: bool) -> void:
	var state = _marks.get(cid)
	if state == null:
		return
	_marks.erase(cid)
	state.Conn.stop()
	for ring in state.Rings:
		fx.tween(ring, 0.18, {"size": ring.size * (1.6 if pop else 0.6), "transparency": 1.0}, "Quad", "Out")
		fx.debris(ring, 0.2)


## Shows `stacks` mark rings on `target` for `window` seconds. stacks = 0 with `proc` bursts them: the
## third hit, which deals the bonus damage and roots.
func set_marks(target: Combatant, floor_y: float, stacks: int, window: float, proc: bool) -> void:
	if proc:
		_clear_marks(target.cid, true)
		var at := Vector3(target.global_position.x, floor_y + 0.4, target.global_position.z)
		_spikes(FxLib.look_at(at, at + Vector3.UP), GOLD, 10, 85, FxLib.nr(10, 18), 1.3)
		_ring_pulse(FxLib.cf(Vector3(at.x, floor_y + 0.08, at.z)), GOLD, 1.5, 4, 0.3)
		_flash(at, GOLD, 12, 4, 0.3)
		return
	var state = _marks.get(target.cid)
	if state == null:
		state = {"Rings": [], "ExpiresAt": 0.0, "Conn": null}
		var cid := target.cid
		var unit := _size("Ring") / (_size("Ring").x / 2.0)
		state.Conn = fx.on_frame(func(_dt):
			if not is_instance_valid(target) or target.removed or Sched.clock() >= state.ExpiresAt:
				_clear_marks(cid, false)
				return
			var floor_point := Vector3(target.global_position.x, floor_y + 0.07, target.global_position.z)
			var t := Sched.clock()
			for i in range(state.Rings.size()):
				var radius: float = MARK_RADII[mini(i, MARK_RADII.size() - 1)]
				state.Rings[i].size = Vector3(unit.x * radius, unit.y * 0.7, unit.z * radius)
				state.Rings[i].cframe = FxLib.cf(floor_point) * FxLib.angles(0, t * (-1.5 if i % 2 == 1 else 1.5), 0))
		_marks[target.cid] = state
	state.ExpiresAt = Sched.clock() + (window if window > 0.0 else 4.0)
	while state.Rings.size() < stacks:
		var index: int = state.Rings.size()
		var color: Color = MARK_COLORS[index] if index < MARK_COLORS.size() else VIOLET
		state.Rings.append(_mesh("Ring", color, 0.15))
		# pop the new ring in: a quick flash ring growing into place
		var radius: float = MARK_RADII[index] if index < MARK_RADII.size() else 2.6
		_ring_pulse(FxLib.cf(Vector3(target.global_position.x, floor_y + 0.08, target.global_position.z)), color, 0.5, radius + 0.6, 0.18)


# ======================================================================= Astral Barrage

## One strike's warning: a gold ring on the floor that fills in over `warning` seconds while a gold
## star falls from the sky onto it.
func barrage_strike(position: Vector3, radius: float, warning: float) -> void:
	var unit := _size("Ring") / (_size("Ring").x / 2.0)
	var ring := _mesh("Ring", GOLD, 0.15)
	ring.cframe = FxLib.cf(position + Vector3(0, 0.06, 0))
	ring.size = Vector3(unit.x * radius * 0.3, unit.y * 0.6, unit.z * radius * 0.3)
	fx.tween(ring, warning, {"size": Vector3(unit.x * radius, unit.y * 0.6, unit.z * radius)}, "Quad", "In")
	fx.debris(ring, warning)
	var start := position + Vector3(-5, 30, 6)
	var landing := position + Vector3(0, 0.4, 0)
	var star := _mesh("GoldStar", _lighten(GOLD, 0.3), 0.0)
	var carrier := fx.holder(FxLib.look_at(start, landing))
	var streak := fx.trail(carrier, {
		"Attachment0": carrier.attachment(Vector3(-0.45, 0, 0)), "Attachment1": carrier.attachment(Vector3(0.45, 0, 0)),
		"Texture": TRAIL, "LightEmission": 1.0, "Brightness": 1.8, "FaceCamera": true, "Lifetime": 0.18,
		"Color": FxLib.cseq(_lighten(GOLD, 0.4), GOLD), "Transparency": FxLib.seq(0, 0.05, 1, 1), "WidthScale": FxLib.seq(0, 1, 1, 0.1),
	})
	var born := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := minf((Sched.clock() - born) / warning, 1.0)
		var point := start.lerp(landing, t * t) # accelerates down
		carrier.cframe = FxLib.look_at(point, landing)
		star.cframe = FxLib.cf(point) * FxLib.angles(0, t * 8, 0)
		if t >= 1.0:
			conn.stop()
			star.queue_free()
			streak.enabled = false
			fx.debris(carrier, 0.3)


## A star landing: gold starburst, shockwave ring, gold shards and a flash. `big` for the centre strike.
func barrage_impact(position: Vector3, radius: float, big: bool) -> void:
	var scale := 1.6 if big else 1.0
	var centre := position + Vector3(0, 0.5, 0)
	_spikes(FxLib.look_at(centre, centre + Vector3.UP), GOLD, roundi(10 * scale), 80, FxLib.nr(10 * scale, 20 * scale), 1.4 * scale)
	for i in range(roundi(6 * scale)):
		_fling_shard(centre, _cone_direction(Vector3.RIGHT, 180, 0.7) * (7 + randf() * 6) * scale, 0.4, 0.8 * scale, GOLD)
	_ring_pulse(FxLib.cf(position + Vector3(0, 0.08, 0)), GOLD, 0.5, radius * 1.2, 0.3)
	_flash(centre, GOLD, radius * 3, 5 * scale, 0.3)


# ======================================================================= Phase Shift

## Bursting into smoke (or reforming): violet streaks and shards and a ring on the floor.
func phase_burst(position: Vector3, floor_y: float) -> void:
	_spikes(FxLib.look_at(position, position + Vector3.UP), VIOLET, 8, 90, FxLib.nr(8, 14), 1.2)
	for i in range(6):
		_fling_shard(position, _cone_direction(Vector3.RIGHT, 180, 0.7) * (5 + randf() * 5), 0.35, 0.65, VIOLET)
	_ring_pulse(FxLib.cf(Vector3(position.x, floor_y + 0.06, position.z)), VIOLET, 0.4, 3, 0.25)
	_flash(position, VIOLET, 12, 3, 0.3)
