class_name MovementValidation
extends RefCounted
## Server-side sanity checks on client-simulated movement (port of MovementValidationService). Each
## joined player's client moves its own body and reports it; every CheckInterval the server compares the
## reported position with the last accepted one and rejects (snaps back) moves that are too fast for the
## body's MoveSpeed (a token-bucket budget, with grace after a speed drop), cross walls, or leave the region.
## Server-caused moves (dashes, pushes, teleports) grant budget or suspend checks first. The host's own
## body and dummies are simulated by the server itself and are not checked.

var server
var _tracked: Dictionary = {} # cid -> {Accepted, LastCheck, Budget, LastSpeed, SpeedDroppedAt, Granted, GrantedUntil, SuspendedUntil, Region}
var rejections := 0


func _init(owner_server) -> void:
	server = owner_server


func track(c: Combatant, region: Dictionary) -> void:
	_tracked[c.cid] = {
		"Accepted": c.global_position, "LastCheck": Sched.clock(), "Budget": 0.0, "LastSpeed": 0.0,
		"SpeedDroppedAt": -100.0, "Granted": 0.0, "GrantedUntil": 0.0, "SuspendedUntil": 0.0, "Region": region,
	}


func untrack(c: Combatant) -> void:
	_tracked.erase(c.cid)


func is_tracked(c: Combatant) -> bool:
	return _tracked.has(c.cid)


func grant_displacement(c: Combatant, distance: float, window: float) -> void:
	var t = _tracked.get(c.cid)
	if t == null:
		return
	t.Granted += distance
	t.GrantedUntil = maxf(t.GrantedUntil, Sched.clock() + window)


func revoke_displacement(c: Combatant) -> void:
	var t = _tracked.get(c.cid)
	if t != null:
		t.Granted = 0.0


func suspend(c: Combatant, duration: float) -> void:
	var t = _tracked.get(c.cid)
	if t != null:
		t.SuspendedUntil = maxf(t.SuspendedUntil, Sched.clock() + duration)


## Accepts wherever the body is now as the new baseline (after a server-driven relocation).
func resync(c: Combatant) -> void:
	var t = _tracked.get(c.cid)
	if t != null:
		t.Accepted = c.global_position
		t.Budget = 0.0


## Server-initiated relocation: moves the body (or tells its owner to) and resyncs.
func teleport(c: Combatant, position: Vector3, facing: Vector3) -> void:
	var target := Vector3(position.x, c.global_position.y, position.z)
	if c.simulated:
		c.global_position = target
		c.set_facing(facing)
	else:
		c.place(target, atan2(-facing.x, -facing.z))
		Net.to_owner(c.peer_id, "Teleport", [target, facing])
	suspend(c, 0.3)
	resync(c)


## A joined client's report. Returns false (and sends a correction) if the move is rejected.
func check(c: Combatant, position: Vector3, body_yaw: float) -> bool:
	var t = _tracked.get(c.cid)
	if t == null:
		c.place(position, body_yaw)
		return true
	var now := Sched.clock()
	var settings: Dictionary = Config.MOVEMENT_VALIDATION
	var speed: float = c.get_attr("MoveSpeed", 0.0)
	if speed < t.LastSpeed:
		t.SpeedDroppedAt = now
	if now - t.SpeedDroppedAt > settings.SpeedDropGrace or speed > t.LastSpeed:
		t.LastSpeed = speed
	var allowed_speed := maxf(speed, t.LastSpeed if now - t.SpeedDroppedAt <= settings.SpeedDropGrace else 0.0)
	var dt: float = now - t.LastCheck
	t.LastCheck = now
	t.Budget = minf(t.Budget + allowed_speed * settings.SpeedTolerance * dt, allowed_speed * settings.MaxBudgetSeconds + settings.FlatLeeway)
	if now > t.GrantedUntil:
		t.Granted = 0.0
	var moved := Geo.flat(position - t.Accepted).length()
	var reason := ""
	if now < t.SuspendedUntil:
		pass
	elif moved > t.Budget + settings.FlatLeeway + t.Granted:
		reason = "speed"
	elif not Geo.inside_region(position, t.Region):
		reason = "bounds"
	elif ArenaQuery.is_blocked(Vector3(t.Accepted.x, position.y, t.Accepted.z), position, server.state.has(c, "Burrowed")):
		reason = "wall"
	if reason != "":
		rejections += 1
		push_warning("[MovementValidation] rejected %s (%s); total rejections: %d" % [c.display_name, reason, rejections])
		Net.to_owner(c.peer_id, "Correct", [t.Accepted])
		return false
	var spent := maxf(moved - t.Granted, 0.0)
	t.Granted = maxf(t.Granted - moved, 0.0)
	t.Budget = maxf(t.Budget - spent, 0.0)
	t.Accepted = position
	c.place(position, body_yaw)
	return true
