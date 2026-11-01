class_name NyxDaggerFx
extends RefCounted
## Nyx's thrown dagger (Umbral Dagger, Shadow Blades): the 3D look approved in Blender (ArenaVFX/Nyx/dagger3d),
## rebuilt from the same meshes (NyxFx_ library). Port of NyxDaggerFx.module.lua.
##
##   Cast (new_cast): a lane on the floor whose fill races to its arrow tip over the cast time, shadow glints
##     streaming into the hand, and the blade growing there.
##   Flight (spawn/move): a spinning dark blade inside a glowing mint edge shell, three fading afterimages,
##     three corkscrew energy ribbons (trails from orbiting attachments), a glint particle trail and a light.
##   End (finish): "Hit" sweeps a fanged crescent across the target with shards and a shadow burst; anything
##     else shatters the blade into drifting shards. Never an explosion.
##   Shade Strikes (melee): stab, cleave, hit_impact.
## play(origin, direction) simulates a whole flight for testing.

const PREFIX := "NyxFx_"
const TEX := {
	"Shard": "rbxassetid://118736531110491",
	"Sliver": "rbxassetid://133070052878787",
	"Trail": "rbxassetid://79626073838039",
	"Smoke": "rbxassetid://85978123583046", # 4x4 flipbook, white, tinted here
}
const MINT := Color8(80, 255, 195)
const STEEL := Color8(24, 18, 40)
const SHADOW := Color8(70, 40, 120)
const WHITE := Color(1, 1, 1)

const BLADE_CENTER := 1.7 # studs from the guard to the middle of the blade (mesh origin is the guard)
const SPIN_RATE := 7 * PI * 2 # blade roll, radians per second
const RIBBON_SPIN := -5 * PI * 2
const GHOST_SPACING := 1.6 # studs between afterimages
const GHOSTS := [0.62, 0.76, 0.88] # transparency, nearest first

var fx: FxWorld
## False when some meshes could not be loaded; the router then uses the generic glow effects.
var ready := false


func init(world: FxWorld) -> void:
	fx = world
	ready = FxLib.load_library(PREFIX, ["Blade", "BladeEdge", "Shard", "Mote", "Slash"])


func _size(mesh_name: String) -> Vector3:
	return FxLib.template(PREFIX, mesh_name).get("Size", Vector3.ONE)


## A Roblox MeshPart is centred on its mesh's bounding box, but NyxDaggerMeshes are not (the blade's origin is
## its guard, its box centre 1.06 studs ahead), so each mesh is moved onto its box centre once, as in VexFx.
## Roblox also shows these meshes turned half round about Y (VfxMeshes.glb predates the importer fix);
## HALF_TURN reproduces that, but it flies the dagger guard first, so it is off.
const HALF_TURN := false
var _centred: Dictionary = {} # mesh name -> centred Mesh


func _centred_mesh(mesh_name: String) -> Mesh:
	if _centred.has(mesh_name):
		return _centred[mesh_name]
	var source: Mesh = FxLib.template(PREFIX, mesh_name).get("Mesh")
	if source == null:
		return null
	var aabb := source.get_aabb()
	var centre := aabb.position + aabb.size / 2.0
	var turn := Basis(Vector3.UP, PI) if HALF_TURN else Basis()
	var arrays := source.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for k in range(verts.size()):
		verts[k] = turn * (verts[k] - centre)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var normals = arrays[Mesh.ARRAY_NORMAL]
	if normals is PackedVector3Array:
		for k in range(normals.size()):
			normals[k] = turn * normals[k]
		arrays[Mesh.ARRAY_NORMAL] = normals
	var moved := ArrayMesh.new()
	moved.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_centred[mesh_name] = moved
	return moved


func _mesh(mesh_name: String, props: Dictionary) -> FxPart:
	var part := fx.mesh(PREFIX, mesh_name)
	var centred := _centred_mesh(mesh_name)
	if centred != null:
		part.mesh_node.mesh = centred
	for key in props:
		part.set(key, props[key])
	return part


func _glow_mesh(mesh_name: String, transparency: float) -> FxPart:
	return _mesh(mesh_name, {"material": "Neon", "color": MINT, "transparency": transparency})


## The dark metal blade (Roblox Reflectance 0.15 has no stand-in; the lit Metal material carries it).
func _steel_blade() -> FxPart:
	return _mesh("Blade", {"material": "Metal", "color": STEEL})


func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {
		"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.5, "Rate": 0.0,
		"Color": FxLib.cseq(WHITE), "Rotation": FxLib.nr(0),
	}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


## One-shot spray of sprites from `at` along its LookVector.
func _spray(at: Transform3D, texture: String, count: int, props: Dictionary, linger := 1.2) -> void:
	var part := fx.holder(at)
	var base := {
		"Texture": texture,
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Front",
		"Lifetime": FxLib.nr(0.12, 0.2),
		"Speed": FxLib.nr(16, 26),
		"SpreadAngle": Vector2(30, 30),
		"Drag": 5.0,
		"Size": FxLib.seq(0, 1.1, 1, 0),
		"Transparency": FxLib.seq(0, 0, 0.7, 0.2, 1, 1),
	}
	for key in props:
		base[key] = props[key]
	_emitter(part, base).emit(count)
	fx.debris(part, linger)


func _smoke_puff(at: Vector3, count: int, size: float) -> void:
	_spray(FxLib.cf(at), TEX.Smoke, count, {
		"FlipbookLayout": "Grid4x4",
		"FlipbookMode": "OneShot",
		"Orientation": "FacingCamera",
		"LightEmission": 0.0,
		"Brightness": 1.0,
		"Color": FxLib.cseq(SHADOW),
		"Lifetime": FxLib.nr(0.6, 0.9),
		"Speed": FxLib.nr(1, 3),
		"SpreadAngle": Vector2(180, 180),
		"Drag": 2.0,
		"Size": FxLib.seq(0, size, 1, size * 2.2),
		"Transparency": FxLib.seq(0, 0.25, 1, 1),
		"Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-40, 40),
	}, 2.0)


## A 3D crystal shard flung along `velocity`, spinning, slowing and shrinking away.
func _fling_shard(from: Vector3, velocity: Vector3, life: float, scale: float, gravity := 0.0) -> void:
	var shard := _glow_mesh("Shard", 0.05)
	var base := shard.size * scale
	shard.size = base * 0.6
	var spin := FxLib.angles(randf() * 6, randf() * 6, randf() * 6)
	shard.cframe = FxLib.look_at(from, from + velocity) * spin
	var finish := from + velocity * life + Vector3(0, -gravity, 0)
	var tumble := FxLib.angles(randi_range(-8, 8), randi_range(-8, 8), randi_range(-4, 4))
	fx.tween(shard, life * 0.25, {"size": base}, "Back", "Out")
	fx.tween(shard, life, {"cframe": FxLib.look_at(finish, finish + velocity) * spin * tumble}, "Quad", "Out")
	fx.later(life * 0.4, func():
		if is_instance_valid(shard):
			fx.tween(shard, life * 0.6, {"size": base * 0.05, "transparency": 0.6}, "Quad", "In"))
	fx.debris(shard, life + 0.05)


static func _cone_direction(forward: Vector3, degrees: float, lift: float) -> Vector3:
	var yaw := deg_to_rad((randf() * 2 - 1) * degrees)
	var flat := (FxLib.angles(0, yaw, 0) * Vector3(forward.x, 0, forward.z)).normalized()
	return (flat + Vector3(0, randf() * lift, 0)).normalized()


static func _blade_frame(position: Vector3, direction: Vector3, roll: float) -> Transform3D:
	return FxLib.look_at(position, position + direction) * FxLib.angles(0, 0, roll) * FxLib.cfxyz(0, 0, BLADE_CENTER)


## Throw burst at the hand: a fan of streaks, a few shards and a gust of shadow smoke.
func _burst(origin: Vector3, direction: Vector3) -> void:
	var at := FxLib.look_at(origin, origin + direction)
	_spray(at, TEX.Sliver, 8, {"SpreadAngle": Vector2(38, 20)})
	for i in range(4):
		_fling_shard(origin, _cone_direction(direction, 70, 0.5) * (5 + randf() * 4), 0.22, 0.7)
	_smoke_puff(origin + direction * 0.8, 2, 2.2)


# ======================================================================= flight
# Handle = {Part (invisible carrier of the ribbons, particle trail and light), Core, Edge, Ghosts, Ribbons,
#           Trails, Emitters, Light, Born, Path (recent positions, newest first), Finished}

func spawn(origin: Vector3, direction: Vector3) -> Dictionary:
	var dir := FxLib.flat_unit(direction)
	var carrier := fx.holder(FxLib.look_at(origin, origin + dir))
	carrier.name = "NyxDaggerFx"
	var handle := {
		"Part": carrier,
		"Core": _steel_blade(),
		"Edge": _glow_mesh("BladeEdge", 0.3),
		"Ghosts": [],
		"Ribbons": [],
		"Trails": [],
		"Emitters": [],
		"Light": null,
		"Born": Sched.clock(),
		"Path": [origin],
		"Finished": false,
	}
	for transparency in GHOSTS:
		handle.Ghosts.append(_glow_mesh("BladeEdge", transparency))
	# Corkscrew ribbons: a Trail between two attachments that orbit the flight axis.
	for spec in [[0.8, 0.55, 0.0, 0.085], [0.8, 0.55, PI, 0.085], [0.42, 0.3, PI / 2, 0.06]]:
		var a0 := carrier.attachment()
		var a1 := carrier.attachment()
		var trail := fx.trail(carrier, {
			"Attachment0": a0, "Attachment1": a1, "Texture": TEX.Trail, "TextureMode": "Stretch",
			"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.6, "FaceCamera": false,
			"Lifetime": spec[3], "MinLength": 0.02,
			"Transparency": FxLib.seq(0, 0.05, 0.6, 0.45, 1, 1), "WidthScale": FxLib.seq(0, 1, 1, 0.3),
		})
		handle.Trails.append(trail)
		handle.Ribbons.append({"A0": a0, "A1": a1, "Radius": spec[0], "Width": spec[1], "Phase": spec[2]})
	# Particle trail: tumbling glints drifting up and back, and sparks peeling off behind.
	handle.Emitters.append(_emitter(carrier, {
		"Texture": TEX.Shard,
		"Rate": 70.0,
		"Lifetime": FxLib.nr(0.25, 0.45),
		"Speed": FxLib.nr(1.5, 4),
		"SpreadAngle": Vector2(180, 180),
		"Acceleration": Vector3(0, 5, 0),
		"Drag": 2.0,
		"Size": FxLib.seq(0, 0.45, 1, 0),
		"Transparency": FxLib.seq(0, 0.05, 1, 1),
		"Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-300, 300),
	}))
	handle.Emitters.append(_emitter(carrier, {
		"Texture": TEX.Sliver,
		"Rate": 35.0,
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Back",
		"Lifetime": FxLib.nr(0.1, 0.18),
		"Speed": FxLib.nr(6, 10),
		"SpreadAngle": Vector2(20, 20),
		"Size": FxLib.seq(0, 0.7, 1, 0),
	}))
	handle.Light = fx.light(carrier, {"Color": MINT, "Range": 12.0, "Brightness": 2.5})

	_burst(origin, dir)
	move(handle, origin, dir)
	return handle


func move(handle: Dictionary, position: Vector3, direction: Vector3) -> void:
	if handle.Finished:
		return
	var dir := FxLib.flat_unit(direction)
	var age: float = Sched.clock() - handle.Born
	var grow := clampf(age / 0.05, 0.35, 1.0) # the blade snaps in over its first frames
	handle.Part.cframe = FxLib.look_at(position, position + dir)
	var frame := _blade_frame(position, dir, age * SPIN_RATE)
	handle.Core.cframe = frame
	handle.Edge.cframe = frame
	handle.Core.size = _size("Blade") * grow
	handle.Edge.size = _size("BladeEdge") * grow
	# Afterimages trail along the path actually travelled.
	var path: Array = handle.Path
	if (path[0] - position).length() > 0.05:
		path.push_front(position)
		if path.size() > 11:
			path.resize(11)
	for i in range(handle.Ghosts.size()):
		var ghost: FxPart = handle.Ghosts[i]
		var back := GHOST_SPACING * (i + 1)
		var at := position - dir * minf(back, (position - path[path.size() - 1]).length())
		ghost.cframe = _blade_frame(at, dir, age * SPIN_RATE - (i + 1) * 0.6)
		ghost.size = _size("BladeEdge") * grow
	# Ribbon attachments orbit the flight axis; their trails draw the corkscrews.
	var angle := age * RIBBON_SPIN
	for ribbon in handle.Ribbons:
		var a: float = angle + ribbon.Phase
		var radial := Vector3(cos(a), sin(a), 0)
		var scale := clampf(age / 0.07, 0.15, 1.0)
		ribbon.A0.position = radial * (ribbon.Radius - ribbon.Width / 2.0) * scale + Vector3(0, 0, 0.6)
		ribbon.A1.position = radial * (ribbon.Radius + ribbon.Width / 2.0) * scale + Vector3(0, 0, 0.6)


func _retire(handle: Dictionary) -> void:
	handle.Finished = true
	for e in handle.Emitters:
		e.enabled = false
	for t in handle.Trails:
		t.enabled = false
	fx.tween(handle.Light, 0.25, {"brightness": 0.0}, "Quad", "Out")
	for part in [handle.Core, handle.Edge] + handle.Ghosts:
		fx.tween(part, 0.1, {"transparency": 1.0, "size": part.size * 0.6}, "Quad", "Out")
		fx.debris(part, 0.12)
	fx.debris(handle.Part, 0.6)


## Fanged crescent sweeping across whatever was hit.
func _slash(point: Vector3, direction: Vector3) -> void:
	var crescent := _glow_mesh("Slash", 0.05)
	var base := _size("Slash")
	var yaw := FxLib.look_at(point, point + direction)
	crescent.size = base * 1.0
	crescent.cframe = yaw * FxLib.angles(0, deg_to_rad(40), 0) * FxLib.angles(deg_to_rad(-12), 0, 0)
	fx.tween(crescent, 0.08, {"size": base * 2.4}, "Back", "Out")
	fx.tween(crescent, 0.28, {"cframe": yaw * FxLib.angles(0, deg_to_rad(-25), 0) * FxLib.angles(deg_to_rad(-12), 0, 0)}, "Quad", "Out")
	fx.later(0.08, func():
		if is_instance_valid(crescent):
			fx.tween(crescent, 0.22, {"size": base * 2.8, "transparency": 1.0}, "Quad", "Out"))
	fx.debris(crescent, 0.32)


func finish(handle: Dictionary, position: Vector3, direction: Vector3, reason: String) -> void:
	var dir := FxLib.flat_unit(direction)
	move(handle, position, dir)
	_retire(handle)
	var at := FxLib.look_at(position, position + dir)
	if reason == "Hit":
		_slash(position - dir * 0.6, dir)
		_spray(at, TEX.Sliver, 6, {"SpreadAngle": Vector2(28, 20), "Speed": FxLib.nr(18, 28)})
		for i in range(5):
			_fling_shard(position, _cone_direction(dir, 45, 0.6) * (8 + randf() * 6), 0.3, 0.75, 1.2)
		# Shadow wound: glints burst off the target's body, and a puff of shadow smoke.
		_spray(FxLib.cf(position), TEX.Shard, 12, {
			"Orientation": "FacingCamera",
			"EmissionDirection": "Top",
			"SpreadAngle": Vector2(180, 180),
			"Speed": FxLib.nr(4, 9),
			"Lifetime": FxLib.nr(0.2, 0.3),
			"Size": FxLib.seq(0, 0.6, 1, 0),
			"Rotation": FxLib.nr(0, 360),
			"RotSpeed": FxLib.nr(-300, 300),
		})
		_smoke_puff(position + dir * 0.4, 3, 2.6)
	else:
		# Break-up at max range (or a wall / counter): the blade shatters into drifting shards.
		for i in range(10):
			_fling_shard(position, _cone_direction(dir, 30, 0.3) * (5 + randf() * 7), 0.45, 0.55, 0.4)
		_spray(at, TEX.Sliver, 7, {"SpreadAngle": Vector2(22, 15), "Speed": FxLib.nr(6, 12), "Lifetime": FxLib.nr(0.15, 0.25)})


## Small directional hit on a combatant struck in melee: crescent across them, slivers and shards carrying on
## in the strike direction, a shadow puff.
func hit_impact(position: Vector3, direction: Vector3) -> void:
	var dir := Vector3(direction.x, 0, direction.z)
	dir = dir.normalized() if dir.length() > 0.01 else Vector3(0, 0, -1)
	var at := FxLib.look_at(position, position + dir)
	_slash(position - dir * 0.4, dir)
	_spray(at, TEX.Sliver, 5, {"SpreadAngle": Vector2(28, 20), "Speed": FxLib.nr(16, 24)})
	for i in range(3):
		_fling_shard(position, _cone_direction(dir, 45, 0.6) * (7 + randf() * 5), 0.26, 0.6, 1.0)
	_smoke_puff(position + dir * 0.3, 2, 2.0)


# ======================================================================= melee (Shade Strikes)

## Melee blade: a copy of the dagger (dark core + glowing edge) that fades out after `life`.
func _melee_blade(scale: float) -> Array:
	var core := _steel_blade()
	var edge := _glow_mesh("BladeEdge", 0.25)
	core.size = _size("Blade") * scale
	edge.size = _size("BladeEdge") * scale
	return [core, edge]


static func _place_blade(parts: Array, frame: Transform3D) -> void:
	for part in parts:
		if is_instance_valid(part):
			part.cframe = frame


func _fade_blade(parts: Array, time: float) -> void:
	for part in parts:
		fx.tween(part, time, {"transparency": 1.0}, "Quad", "Out")
		fx.debris(part, time + 0.02)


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


static func _alive(root: Combatant) -> bool:
	return is_instance_valid(root) and not root.removed


# Melee effects follow the attacker: every frame the effect is placed relative to where the caster is now, so
# it stays attached while they move. The strike direction is fixed at the moment of the swing.

## Combo stab: the blade thrusts out from beside Nyx to the end of the cone and snaps back, with a thrust
## streak. `side` (1 or -1) alternates the hand so stab 1 and stab 2 read as different hits.
func stab(root: Combatant, direction: Vector3, cone_range: float, side: float) -> void:
	var dir := FxLib.flat_unit(direction)
	var right := dir.cross(Vector3.UP)
	var offset := Vector3(0, 0.3, 0) + right * 0.6 * side
	var blade := _melee_blade(0.8)
	var reach := cone_range - 2.2
	var origin := root.global_position + offset
	var streak := fx.holder(FxLib.look_at(origin, origin + dir))
	var streak_emitter := _emitter(streak, {
		"Texture": TEX.Sliver,
		"Orientation": "VelocityParallel",
		"EmissionDirection": "Front",
		"LockedToPart": true, # the streak moves with Nyx
		"SpreadAngle": Vector2(8, 8),
		"Speed": FxLib.nr(40, 55),
		"Lifetime": FxLib.nr(0.08, 0.12),
		"Drag": 10.0,
		"Size": FxLib.seq(0, 1.4, 1, 0),
		"Transparency": FxLib.seq(0, 0, 0.7, 0.2, 1, 1),
	})
	streak_emitter.emit(6)
	fx.debris(streak, 0.3)
	var place := func(alpha: float):
		if not _alive(root):
			return
		var base := root.global_position + offset
		if is_instance_valid(streak):
			streak.cframe = FxLib.look_at(base, base + dir)
		var tip := base + dir * (0.6 + reach * alpha)
		_place_blade(blade, FxLib.look_at(tip, tip + dir) * FxLib.cfxyz(0, 0, 1.1))
	_animate(0.07, place, func():
		_fade_blade(blade, 0.12)
		# keep the fading blade with Nyx at full reach
		_animate(0.12, func(_alpha): place.call(1.0)))


## Combo finisher: the blade sweeps across the whole arc leaving afterimages, then a large fanged crescent cuts
## across the front and shards fly outward.
func cleave(root: Combatant, direction: Vector3, cone_range: float, angle: float) -> void:
	var dir := FxLib.flat_unit(direction)
	var half := deg_to_rad(angle) / 2.0
	var blade := _melee_blade(1.0)
	var radius := cone_range * 0.55
	var last_root := {"P": root.global_position}
	var facing_at := func() -> Transform3D:
		if _alive(root):
			last_root.P = root.global_position
		var center: Vector3 = last_root.P + Vector3(0, 0.2, 0)
		return FxLib.look_at(center, center + dir)
	var ghosts: Array = [] # [{Part, Alpha}]
	var state := {"LastGhost": 0.0}
	var frame_at := func(alpha: float) -> Transform3D:
		var facing: Transform3D = facing_at.call()
		var yaw := half - 2 * half * alpha # sweeps from one side of the arc to the other
		var outward := FxLib.look(facing * FxLib.angles(0, yaw, 0))
		var point := facing.origin + outward * radius
		return FxLib.look_at(point, point + outward) * FxLib.angles(0, 0, deg_to_rad(90))
	# The crescent lies across the front of the swing, sized to the cone.
	var crescent := _glow_mesh("Slash", 0.05)
	var size := _size("Slash")
	var widen := cone_range / 2.2
	var crescent_start := Sched.clock()
	var place_crescent := func():
		var t := minf((Sched.clock() - crescent_start) / 0.3, 1.0)
		var eased := 1.0 - (1.0 - t) * (1.0 - t)
		var grow := minf(t / 0.33, 1.0)
		crescent.size = size * widen * (0.6 + 0.4 * (1.0 - pow(1.0 - grow, 3)) + 0.15 * maxf(t - 0.33, 0.0))
		crescent.transparency = 0.05 + 0.95 * maxf((t - 0.33) / 0.67, 0.0)
		var facing: Transform3D = facing_at.call()
		crescent.cframe = facing * FxLib.cfxyz(0, 0, -cone_range * 0.15) * FxLib.angles(0, deg_to_rad(25 - 50 * eased), 0)
		for ghost in ghosts:
			if is_instance_valid(ghost.Part):
				ghost.Part.cframe = frame_at.call(ghost.Alpha)
	var follow := fx.on_frame(func(_dt):
		if _alive(root) and is_instance_valid(crescent):
			place_crescent.call())
	place_crescent.call()
	fx.later(0.32, func():
		follow.stop()
		if is_instance_valid(crescent):
			crescent.queue_free())
	var sweep := func(alpha: float):
		_place_blade(blade, frame_at.call(alpha))
		if alpha - state.LastGhost >= 0.2:
			state.LastGhost = alpha
			var ghost := _glow_mesh("BladeEdge", 0.55)
			ghost.cframe = frame_at.call(alpha)
			ghosts.append({"Part": ghost, "Alpha": alpha})
			fx.tween(ghost, 0.18, {"transparency": 1.0}, "Quad", "Out")
			fx.debris(ghost, 0.2)
	_animate(0.13, sweep, func():
		_fade_blade(blade, 0.12)
		_animate(0.12, func(_alpha):
			if _alive(root):
				_place_blade(blade, frame_at.call(1.0))))
	var center := root.global_position + Vector3(0, 0.2, 0)
	for i in range(6):
		_fling_shard(center + dir * radius, _cone_direction(dir, angle / 2.0, 0.4) * (8 + randf() * 6), 0.3, 0.6, 0.6)


# ======================================================================= cast
# Cast = {Parts, Update: Callable(progress, root_position, facing)}

## Cast telegraph for the dagger, driven by the router's telegraph loop: a lane on the floor (faint, with a
## bright fill racing to the arrow tip), glints streaming into the hand and the blade growing there.
## `floor_y` is the arena floor height; `length` is the lane's length in studs (the ability's range).
func new_cast(floor_y: float, length: float) -> Dictionary:
	var lane_length := length
	var width := 1.1
	var head := 1.4
	var floor_part := func(part_name: String, size: Vector3, transparency: float) -> FxPart:
		var p := fx.holder()
		p.name = part_name
		p.material = "Neon"
		p.color = MINT
		p.transparency = transparency
		p.size = size
		return p
	var base: FxPart = floor_part.call("LaneBase", Vector3(width, 0.05, lane_length - head), 0.82)
	var fill: FxPart = floor_part.call("LaneFill", Vector3(width * 0.8, 0.05, 0.05), 0.35)
	var head_left: FxPart = floor_part.call("LaneHead", Vector3(0.22, 0.05, head * 1.3), 0.3)
	var head_right: FxPart = floor_part.call("LaneHead", Vector3(0.22, 0.05, head * 1.3), 0.3)
	var gather := fx.holder()
	gather.size = Vector3.ONE * 5
	_emitter(gather, {
		"Texture": TEX.Shard,
		"Shape": "Sphere",
		"ShapeStyle": "Surface",
		"ShapeInOut": "Inward",
		"Rate": 70.0,
		"Lifetime": FxLib.nr(0.16),
		"Speed": FxLib.nr(14, 16),
		"Size": FxLib.seq(0, 0.25, 0.6, 0.5, 1, 0.1),
		"Transparency": FxLib.seq(0, 1, 0.3, 0.1, 1, 0.4),
		"Rotation": FxLib.nr(0, 360),
	})
	var core := _steel_blade()
	var edge := _glow_mesh("BladeEdge", 0.3)
	var parts: Array = [base, fill, head_left, head_right, gather, core, edge]
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
		var start := Vector3(root_position.x, floor_y + 0.06, root_position.z) + facing * 1.0
		var lane := FxLib.look_at(start, start + facing)
		base.cframe = lane * FxLib.cfxyz(0, 0, -(lane_length - head) / 2.0)
		var filled := maxf((lane_length - head) * progress, 0.05)
		fill.size = Vector3(width * 0.8, 0.05, filled)
		fill.cframe = lane * FxLib.cfxyz(0, 0.01, -filled / 2.0)
		fill.transparency = 0.35 - 0.25 * progress
		var tip := lane * FxLib.cfxyz(0, 0.01, -lane_length)
		head_left.cframe = tip * FxLib.angles(0, deg_to_rad(-35), 0) * FxLib.cfxyz(0, 0, head * 0.65)
		head_right.cframe = tip * FxLib.angles(0, deg_to_rad(35), 0) * FxLib.cfxyz(0, 0, head * 0.65)
		var head_alpha := 0.05 if progress >= 0.95 else 0.6
		head_left.transparency = head_alpha
		head_right.transparency = head_alpha
		var hand := root_position + facing * 1.2 + Vector3(0, 0.4, 0)
		gather.cframe = FxLib.cf(hand)
		var grow := 0.05 + 0.7 * progress * progress # eases in, like the Blender version
		var frame := _blade_frame(hand, facing, 0)
		core.cframe = frame
		edge.cframe = frame
		core.size = _size("Blade") * grow
		edge.size = _size("BladeEdge") * grow
	# Preview: the floor lane, hidden from enemies (Effects._module_cast)
	return {"Parts": parts, "Update": update, "Preview": [base, fill, head_left, head_right]}


## Test helper: a full flight from origin along direction. `HitAt` (distance) ends it with an impact instead
## of a break-up. options: {Speed, Range, HitAt}
func play(origin: Vector3, direction: Vector3, options := {}) -> Dictionary:
	var dir := FxLib.flat_unit(direction)
	var speed: float = options.get("Speed", 100.0)
	var hit_at = options.get("HitAt")
	var max_range: float = hit_at if hit_at != null else options.get("Range", 40.0)
	var handle := spawn(origin, dir)
	var start := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var distance := minf((Sched.clock() - start) * speed, max_range)
		move(handle, origin + dir * distance, dir)
		if distance >= max_range:
			conn.stop()
			finish(handle, origin + dir * max_range, dir, "Hit" if hit_at != null else "Expired")
	return handle
