class_name ForcedMovement
extends RefCounted
## Server-authoritative displacement of combatants: knockbacks, pulls and carries (port of
## ForcedMovementService). The body is moved by whoever simulates it: the server for a dummy, or the
## owning client for a player ("Forced" owner command), with movement checks suspended meanwhile.
## (The Roblox build lent the push to the attacker's client instead, so it started without delay on their
## screen; here the victim's own simulator drives it.)

var server


func _init(owner_server) -> void:
	server = owner_server


## Pushes `target` along a planar unit `direction` by up to `distance` studs (wall-clamped) over
## `duration` seconds. A newer push supersedes an older one. `source` (the combatant behind a knockback,
## pull or carry; an int peer id or null credits nobody) is credited with a disable for the scoreboard.
func push(target, direction: Vector3, distance: float, duration: float, source = null) -> void:
	if not server.combat.is_alive(target):
		return
	if server.state.has(target, "Unstoppable"): # Khepri's Rolling Sun
		Net.event("Immune", {"Target": target.cid})
		return
	var origin: Vector3 = target.global_position
	var destination := ArenaQuery.resolve_sweep(origin, direction, distance, Config.COMBAT.CharacterRadius)
	var travel := Geo.flat(destination - origin)
	if travel.length() < 0.2:
		return
	duration = maxf(duration, 0.01)
	var velocity := travel / duration
	server.validation.suspend(target, duration + 0.5)
	if target.simulated: # a dummy, or the host's own body (simulated in this process)
		target.forced_velocity = velocity
		target.forced_until = Sched.clock() + duration
	else:
		Net.to_owner(target.peer_id, "Forced", [velocity, duration])
	Net.event("ForcedMovement", {"Target": target.cid, "From": origin, "To": destination, "Duration": duration})
	if source is Combatant:
		server.combat.record_disable(source, target, duration)
