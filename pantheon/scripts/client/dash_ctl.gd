class_name DashCtl
extends Node
## Client-predicted dash motion for the local body (port of DashController). Runs at once on input; the
## server resolves the same wall-clamped endpoint and validates the movement. Phases: Startup (rooted) ->
## Active (moved at a constant velocity, or relocated at once for Teleport dashes) -> Recovery (rooted).
## A colliding dash without Carry sweeps each frame's stretch of its path against enemies as shown here,
## stopping at the first one it meets (the server sweeps the same way and strikes them).

signal started(definition: Dictionary, origin: Vector3, destination: Vector3)
signal collided(definition: Dictionary, enemy: Combatant, direction: Vector3)

var client
var active := false
var _token := 0


func _init(owner_client) -> void:
	client = owner_client
	name = "DashCtl"


func is_active() -> bool:
	return active


func cancel() -> void:
	_token += 1
	active = false
	var body: Combatant = client.local_body()
	if body:
		body.dash_active = false


func _stunned_or_dead(body: Combatant) -> bool:
	return body.is_dead() or body.status_active("Stunned") or body.status_active("Petrified") or body.status_active("Gilded")


func _is_living_enemy(c) -> bool:
	var body: Combatant = client.local_body()
	return c != body and body != null and c.team != body.team and c.health() > 0.0 and not c.is_dead()


func execute(definition: Dictionary, direction: Vector3, aim_point: Vector3) -> void:
	var body: Combatant = client.local_body()
	if body == null:
		return
	var origin := body.global_position
	# Lyra's Waltz: with an ally by the cursor it is a swap the server performs (a Teleport owner command after the
	# twirl), so nothing is predicted -- a jump to where this client draws the ally (an interpolation delay behind)
	# would only be corrected a moment later; with no partner it is the plain dash below (the server agrees)
	if definition.has("Waltz") and LyraLogic.waltz_partner(body, origin, aim_point, definition) != null:
		return
	# Tamamo's Swap Step with her Mirror Fox alive: the server swaps them (Teleport owner command), nothing predicted
	if definition.has("SwapStep") and TamamoLogic.live_clone(body) != null:
		return
	# Skadi: Avalanche Step goes away from the cursor, a Glide from ice goes further (the server resolves the same)
	definition = SkadiLogic.dash_definition(definition, body, origin)
	direction = SkadiLogic.dash_direction(definition, direction)
	if definition.Dash.get("Away", false):
		aim_point = origin + direction * float(definition.Dash.Distance)
	var dash: Dictionary = definition.Dash
	var collide = dash.get("Collide")
	var sweeping: bool = collide != null and collide.get("Carry") == null and not dash.get("Teleport", false)
	var destination: Vector3
	if dash.has("Swing"):
		destination = AriadneLogic.swing(body, definition, origin, direction, aim_point).Destination
	elif sweeping:
		destination = ArenaQuery.resolve_dash(definition, origin, direction, aim_point, Config.COMBAT.CharacterRadius)
	else:
		var resolved := ArenaQuery.resolve_colliding_dash(definition, origin, direction, aim_point,
			Config.COMBAT.CharacterRadius, Config.COMBAT.HitboxRadius, _is_living_enemy)
		destination = resolved.Destination
	_token += 1
	var token := _token
	active = true
	started.emit(definition, origin, destination)
	var finish := func():
		client.sched.delay(dash.Recovery, func():
			if token == _token:
				active = false)
	client.sched.delay(dash.Startup, func():
		if token != _token or not is_instance_valid(body):
			return
		if dash.get("Teleport", false):
			if not _stunned_or_dead(body):
				body.global_position = Vector3(destination.x, body.global_position.y, destination.z)
			finish.call()
			return
		var duration := ArenaQuery.dash_duration(definition, origin, destination)
		var planar := Geo.flat(destination - body.global_position)
		var heading := planar.normalized() if planar.length() > 0.01 else direction
		body.dash_velocity = planar / maxf(duration, 0.01)
		body.dash_active = true
		var reach: float = Config.COMBAT.HitboxRadius + Config.COMBAT.CharacterRadius * 0.5
		var run := {"Elapsed": 0.0, "Last": body.global_position}
		client.sched.each_frame(func(dt):
			if token != _token or not is_instance_valid(body):
				return false
			run.Elapsed += dt
			var stop: bool = run.Elapsed >= duration or _stunned_or_dead(body)
			if sweeping and not stop:
				var step := Geo.flat(body.global_position - run.Last).length()
				var found := ArenaQuery.first_combatant_on_path(run.Last, heading, step, reach, _is_living_enemy)
				if found[0] != null:
					# stop just short of them; the server strikes and knocks them back
					var contact: Vector3 = run.Last + heading * maxf(found[1] - 0.2, 0.0)
					body.global_position = Vector3(contact.x, body.global_position.y, contact.z)
					collided.emit(definition, found[0], heading)
					stop = true
				run.Last = body.global_position
			if stop:
				body.dash_active = false
				finish.call()
				return false
			return true))
