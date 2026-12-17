class_name ProjectileService
extends RefCounted
## Server-authoritative straight-line projectiles (port of ProjectileService). All advance on one
## physics tick; each step sweeps the projectile's sphere against geometry and its planar circle against
## combatant hitboxes, resolving the earliest contact. Clients only hear spawn/end and fly the visual
## themselves from the shared start time. Barriers (a wall, or a dome) stop the projectiles of their
## owner's enemies like geometry does (reason "Wall"; clients hear "BarrierHit").
##
## fire(params): Owner, AbilityId, Origin, Direction (planar unit), Speed, Radius, Range, Pierce, Affects,
##   OnHit(target, position) -> true to stop even a piercing one (countered),
##   OnEnd(position, reason) once ("Hit", "Countered", "Wall", "Expired", "Cancelled", "Obstacle"),
##   Obstacle(from, direction, length) -> [distance, strike Callable] or [] (Thessa's rods),
##   Ignore (combatants it passes through), Style (shown to clients),
##   AllyHitScale (optional: allies are reached within this times the usual contact distance; enemies are not),
##   Steer (optional, Tamamo's wisps: {Point (Vector3), Rate (rad/s), Stop (studs)}): every step, BEFORE moving,
##     the direction turns toward Point by TamamoLogic.steer_step (that function documents the exact rule; the
##     ProjectileSpawned event carries the same "Steer" so clients replay the curve). Allied Mirror Foxes (attr
##     Decoy) are passed through by their own team's projectiles.

var server
var _active: Dictionary = {} # id -> projectile
var _next_id := 0
var _barriers: Dictionary = {} # id -> {Owner, A, B, Radius}
var _next_barrier_id := 0
var wall_stops: Dictionary = {} # owner cid -> their projectiles stopped by geometry (test instrumentation)


func _init(owner_server) -> void:
	server = owner_server


func add_barrier(owner_c: Combatant, a: Vector3, b: Vector3, duration: float) -> int:
	_next_barrier_id += 1
	var id := _next_barrier_id
	_barriers[id] = {"Owner": owner_c, "A": a, "B": b, "Radius": -1.0}
	server.sched.delay(duration, func(): _barriers.erase(id))
	return id


func add_dome(owner_c: Combatant, centre: Vector3, radius: float, duration: float) -> int:
	_next_barrier_id += 1
	var id := _next_barrier_id
	_barriers[id] = {"Owner": owner_c, "A": centre, "B": centre, "Radius": radius}
	server.sched.delay(duration, func(): _barriers.erase(id))
	return id


static func _crossing_circle(from: Vector3, direction: Vector3, length: float, centre: Vector3, radius: float) -> float:
	var ox := from.x - centre.x
	var oz := from.z - centre.z
	var b := ox * direction.x + oz * direction.z
	var c := ox * ox + oz * oz - radius * radius
	var discriminant := b * b - c
	if discriminant < 0.0:
		return -1.0
	var root := sqrt(discriminant)
	for t in [-b - root, -b + root]:
		if t >= 0.0 and t <= length:
			return t
	return -1.0


static func _crossing(from: Vector3, direction: Vector3, length: float, a: Vector3, b: Vector3) -> float:
	var ex := b.x - a.x
	var ez := b.z - a.z
	var denominator := direction.x * ez - direction.z * ex
	if absf(denominator) < 1e-6:
		return -1.0
	var ax := a.x - from.x
	var az := a.z - from.z
	var t := (ax * ez - az * ex) / denominator
	var u := (ax * direction.z - az * direction.x) / denominator
	if t >= 0.0 and t <= length and u >= 0.0 and u <= 1.0:
		return t
	return -1.0


func _finish(p: Dictionary, position: Vector3, reason: String) -> void:
	_active.erase(p.Id)
	var struck = p.get("Struck")
	Net.event("ProjectileEnded", {"Id": p.Id, "Position": position, "Reason": reason, "Target": struck.cid if is_instance_valid(struck) else 0})
	if p.get("OnEnd") is Callable and p.OnEnd.is_valid():
		p.OnEnd.call(position, reason)


func fire(params: Dictionary) -> int:
	_next_id += 1
	var height: float = Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight
	var origin: Vector3 = params.Origin
	var base := Vector3(origin.x, height, origin.z)
	var p := params.duplicate(false)
	p.Id = _next_id
	p.Travelled = 0.0
	p.HitSet = {}
	for c in params.get("Ignore", []):
		if is_instance_valid(c):
			p.HitSet[c.cid] = true
	var spawned := {
		"Id": _next_id, "Owner": params.Owner.cid, "AbilityId": params.AbilityId, "Origin": base,
		"Direction": params.Direction, "Speed": params.Speed, "Range": params.Range, "Radius": params.Radius,
		"Style": params.get("Style", ""), "StartTime": Net.now(),
	}
	if params.get("Steer") is Dictionary:
		var steer: Dictionary = params.Steer
		p.Steer = steer.duplicate() # its own copy: steer_step marks it Done
		spawned.Steer = {"Point": steer.Point, "Rate": float(steer.Rate), "Stop": float(steer.get("Stop", 2.0))}
	Net.event("ProjectileSpawned", spawned)
	p.Position = base
	_active[_next_id] = p
	return _next_id


func cancel_owned_by(owner_c) -> void:
	for p in _active.values():
		if p.Owner == owner_c:
			_finish(p, p.Position, "Cancelled")


func cancel_all() -> void:
	for p in _active.values():
		_finish(p, p.Position, "Cancelled")


## Every projectile in flight, as read-only views for the AI bots' dodging: Id, Owner, Position, Direction,
## Speed, Radius, Remaining (studs of range left) and Age (seconds in flight).
func get_active() -> Array:
	var list := []
	for p in _active.values():
		list.append({
			"Id": p.Id, "Owner": p.Owner, "Position": p.Position, "Direction": p.Direction, "Speed": p.Speed,
			"Radius": p.Radius, "Remaining": p.Range - p.Travelled, "Age": p.Travelled / maxf(p.Speed, 1.0),
		})
	return list


func active_count() -> int:
	return _active.size()


func _step(p: Dictionary, dt: float) -> void:
	if p.has("Steer"):
		p.Direction = TamamoLogic.steer_step(p.Direction, p.Position, p.Steer, dt)
	var from: Vector3 = p.Position
	var direction: Vector3 = p.Direction
	var length := minf(p.Speed * dt, p.Range - p.Travelled)
	var combat: CombatService = server.combat
	var owner_c = p.Owner

	var wall := ArenaQuery.sphere_cast(from, p.Radius, direction * length)
	var limit := wall if wall >= 0.0 else length
	var wall_at = from + direction * wall if wall >= 0.0 else null
	var barrier_hit := 0
	for id in _barriers:
		var barrier: Dictionary = _barriers[id]
		if combat.can_affect(barrier.Owner, owner_c, "Enemies"):
			var t: float
			if barrier.Radius > 0.0:
				t = _crossing_circle(from, direction, limit, barrier.A, barrier.Radius)
			else:
				t = _crossing(from, direction, limit, barrier.A, barrier.B)
			if t >= 0.0:
				limit = t
				wall_at = from + direction * t
				barrier_hit = id
	var obstacle_at := -1.0
	var strike = null
	if p.get("Obstacle") is Callable and p.Obstacle.is_valid():
		var found: Array = p.Obstacle.call(from, direction, limit)
		if not found.is_empty() and found[0] <= limit:
			obstacle_at = found[0]
			strike = found[1]
			limit = obstacle_at

	var hits := []
	for c in combat.combatants():
		if c != owner_c and c.alive and not p.HitSet.has(c.cid) \
				and not server.state.has(c, "Phased") and not server.state.has(c, "Burrowed") \
				and combat.can_affect(owner_c, c, p.Affects) \
				and not (c.team == owner_c.team and c.get_attr("Decoy") != null):
			var contact: float = Config.COMBAT.HitboxRadius + p.Radius
			if c.team == owner_c.team and c.get_attr("Objective", false) != true:
				contact *= float(p.get("AllyHitScale", 1.0))
			var t := Geo.sweep_circle(from, direction, limit, c.global_position, contact)
			if t >= 0.0:
				hits.append({"C": c, "T": t})
	hits.sort_custom(func(a, b): return a.T < b.T)

	# an obstacle reached no later than the first combatant is struck instead of them
	if obstacle_at >= 0.0 and (hits.is_empty() or obstacle_at <= hits[0].T):
		_finish(p, from + direction * obstacle_at, "Obstacle")
		if strike is Callable:
			strike.call()
		return

	for hit in hits:
		p.HitSet[hit.C.cid] = true
		var position: Vector3 = from + direction * hit.T
		var stopped = p.OnHit.call(hit.C, position)
		if stopped == true or not p.get("Pierce", false):
			p.Struck = null if stopped == true else hit.C
			_finish(p, position, "Countered" if stopped == true else "Hit")
			return

	if wall_at != null:
		if barrier_hit == 0 and is_instance_valid(owner_c):
			wall_stops[owner_c.cid] = int(wall_stops.get(owner_c.cid, 0)) + 1
		_finish(p, wall_at, "Wall")
		if barrier_hit != 0:
			Net.event("BarrierHit", {"Id": barrier_hit, "Position": wall_at})
		return

	p.Position = from + direction * length
	p.Travelled += length
	if p.Travelled >= p.Range - 1e-3:
		_finish(p, p.Position, "Expired")


func tick(dt: float) -> void:
	for p in _active.values():
		# OnHit may kill the owner and cancel this projectile mid-iteration
		if _active.has(p.Id):
			_step(p, dt)
