class_name ArenaQuery
## Spatial queries against solid geometry (walls on Config.LAYER_WALL, and walls raised by abilities on
## Config.LAYER_ABILITY_WALL, which count as geometry while they stand). Identical on client and server so
## predicted dashes resolve to the same endpoint (port of Shared/Util/ArenaQuery).

static var world: Node3D # the World; set when it is built


static func _space() -> PhysicsDirectSpaceState3D:
	return world.get_world_3d().direct_space_state


static func _mask(under_walls := false) -> int:
	return Config.LAYER_WALL if under_walls else Config.LAYER_WALL | Config.LAYER_ABILITY_WALL


## How far a sphere of `radius` moving from origin by `motion` gets before touching geometry, or -1.
static func sphere_cast(origin: Vector3, radius: float, motion: Vector3, under_walls := false) -> float:
	var length := motion.length()
	if length < 1e-4:
		return -1.0
	var shape := SphereShape3D.new()
	shape.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis(), origin)
	query.motion = motion
	query.collision_mask = _mask(under_walls)
	var result := _space().cast_motion(query)
	if result.size() < 2 or result[1] >= 1.0:
		return -1.0
	return result[0] * length


## Furthest point along a planar unit direction (up to distance) that a sphere of `radius` can reach
## from origin without entering geometry.
static func resolve_sweep(origin: Vector3, direction: Vector3, distance: float, radius: float, under_walls := false) -> Vector3:
	var hit := sphere_cast(origin, radius, direction * distance, under_walls)
	if hit >= 0.0:
		return origin + direction * maxf(hit - 0.05, 0.0)
	return origin + direction * distance


## Destination of a dash: DirectionalDash always uses the full Distance; TargetedDash stops at the
## cursor if it is closer. Walls clamp both.
static func resolve_dash(definition: Dictionary, origin: Vector3, direction: Vector3, aim_point: Vector3, character_radius: float) -> Vector3:
	var distance: float = definition.Dash.Distance
	if definition.Targeting == "TargetedDash":
		distance = minf(Geo.flat(aim_point - origin).length(), distance)
	return resolve_sweep(origin, direction, distance, character_radius)


## The first combatant (passing `filter`) whose planar circle of `radius` the path from origin along
## direction would touch within `length`: [combatant, distance], or [null, -1].
## `position_of` (optional, (combatant) -> Vector3) gives where to test each one.
static func first_combatant_on_path(origin: Vector3, direction: Vector3, length: float, radius: float, filter: Callable, position_of := Callable()) -> Array:
	var best = null
	var best_distance := -1.0
	for combatant in world.combatant_list():
		if not filter.call(combatant):
			continue
		var position: Vector3 = position_of.call(combatant) if position_of.is_valid() else combatant.global_position
		var t := Geo.sweep_circle(origin, direction, length, position, radius)
		if t >= 0.0 and (best_distance < 0.0 or t < best_distance):
			best = combatant
			best_distance = t
	return [best, best_distance]


## Where a colliding dash (Dash.Collide) stops: just short of the first enemy on its wall-clamped path.
## Returns {Destination, Hit (combatant or null), Carry ({Contact, Travel}) or null}. With Collide.Carry
## the dash continues past the enemy as far as the enemy can be driven.
static func resolve_colliding_dash(definition: Dictionary, origin: Vector3, direction: Vector3, aim_point: Vector3,
		character_radius: float, hitbox_radius: float, is_enemy: Callable) -> Dictionary:
	var destination := resolve_dash(definition, origin, direction, aim_point, character_radius)
	var collide = definition.Dash.get("Collide")
	if collide == null:
		return {"Destination": destination, "Hit": null, "Carry": null}
	var length := Geo.flat(destination - origin).length()
	var found := first_combatant_on_path(origin, direction, length, hitbox_radius + character_radius * 0.5, is_enemy)
	if found[0] != null:
		var distance: float = found[1]
		var contact := origin + direction * maxf(distance - 0.2, 0.0)
		var carry = collide.get("Carry")
		if carry != null:
			var enemy_position: Vector3 = found[0].global_position
			var stop := resolve_sweep(enemy_position, direction, carry.Distance, character_radius)
			var travel := Geo.flat(stop - enemy_position).length()
			return {"Destination": contact + direction * travel, "Hit": found[0], "Carry": {"Contact": maxf(distance - 0.2, 0.0), "Travel": travel}}
		return {"Destination": contact, "Hit": found[0], "Carry": null}
	return {"Destination": destination, "Hit": null, "Carry": null}


## How long a dash takes to reach `destination`: Dash.Duration, or for a colliding dash the same speed
## (Distance / Duration) over its actual path.
static func dash_duration(definition: Dictionary, origin: Vector3, destination: Vector3) -> float:
	var dash: Dictionary = definition.Dash
	var swing = dash.get("Swing")
	if swing is Dictionary: # Silk Swing: a zip of varying length at a set speed
		return maxf(Geo.flat(destination - origin).length() / float(swing.Speed), dash.Duration * 0.5)
	if dash.get("Collide") == null:
		return dash.Duration
	var length := Geo.flat(destination - origin).length()
	return dash.Duration * maxf(length / dash.Distance, 0.2)


## True if the straight segment from a to b crosses geometry (ignoring ability walls if under_walls).
static func is_blocked(a: Vector3, b: Vector3, under_walls := false) -> bool:
	var query := PhysicsRayQueryParameters3D.create(a, b, _mask(under_walls))
	return not _space().intersect_ray(query).is_empty()
