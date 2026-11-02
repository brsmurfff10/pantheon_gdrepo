class_name StateService
extends RefCounted
## Timed combat statuses (Casting, Dashing, Stunned, Silenced, Rooted, Invulnerable, Countering, ...),
## cast tokens for interrupts, and the derived MoveSpeed (port of CharacterStateService).
##
## Each active status is mirrored to the combatant as attr "Status_<Name>" = server end time (Net.now())
## so clients can predict restrictions and draw indicators. No team or immunity checks here; hostile
## effects go through CombatService.apply_status.

const SLOW_MULTIPLIER := 0.8 # speed while Slowed, as a fraction of what it would otherwise be

var server
var interrupted_listeners: Array = [] # Callable(combatant)
var _states: Dictionary = {} # cid -> state


func _init(owner_server) -> void:
	server = owner_server


func _now() -> float:
	return Net.now()


func _state(c: Combatant) -> Dictionary:
	var state = _states.get(c.cid)
	if state == null:
		state = {
			"Statuses": {}, "CastToken": 0, "CastMoveMultiplier": 1.0, "CastInterruptible": true,
			"CounterMoveMultiplier": 1.0, "PhaseMoveMultiplier": 1.0, "BurrowMoveMultiplier": 1.0,
			"HasteMultiplier": 1.0, "EncumberMultiplier": 1.0, "SnareStart": 0.0, "SnareDuration": 1.0,
			"BaseMoveSpeed": 0.0,
		}
		_states[c.cid] = state
	return state


func forget(c: Combatant) -> void:
	_states.erase(c.cid)


func _recompute_move_speed(c: Combatant) -> void:
	if not is_instance_valid(c):
		return
	var state := _state(c)
	var speed: float = state.BaseMoveSpeed * Config.MOVEMENT.SpeedScale
	if has(c, "Stunned") or has(c, "Rooted") or has(c, "Petrified") or has(c, "Preparing") or has(c, "Planted") or has(c, "Gilded"):
		speed = 0.0
	elif has(c, "Casting"):
		speed *= state.CastMoveMultiplier
	elif has(c, "Countering"):
		speed *= state.CounterMoveMultiplier
	elif has(c, "Phased"):
		speed *= state.PhaseMoveMultiplier
	elif has(c, "Burrowed"):
		speed *= state.BurrowMoveMultiplier
	elif has(c, "Encumbered"):
		speed *= state.EncumberMultiplier
	if has(c, "Hasted"):
		speed *= state.HasteMultiplier
	if has(c, "Slowed"):
		speed *= slow_multiplier(c)
	if has(c, "Snared"):
		speed *= clampf((_now() - state.SnareStart) / state.SnareDuration, 0.0, 1.0)
	c.set_attr("MoveSpeed", speed)


func _clear(c: Combatant, status: String) -> void:
	var state = _states.get(c.cid)
	if state == null or not state.Statuses.has(status):
		return
	state.Statuses.erase(status)
	c.set_attr("Status_" + status, null)
	_recompute_move_speed(c)


func has(c: Combatant, status: String) -> bool:
	if not is_instance_valid(c):
		return false
	var state = _states.get(c.cid)
	if state == null:
		return false
	var ends = state.Statuses.get(status)
	return ends != null and ends > _now()


## Applies or extends a status. Never shortens an existing longer application.
func apply(c: Combatant, status: String, duration: float) -> void:
	assert(CombatTypes.STATUSES.has(status), "unknown status " + status)
	var state := _state(c)
	var ends := _now() + duration
	if state.Statuses.get(status, 0.0) >= ends:
		return
	state.Statuses[status] = ends
	c.set_attr("Status_" + status, ends)
	if CombatTypes.INTERRUPTING.has(status):
		interrupt(c)
	_recompute_move_speed(c)
	server.sched.delay(duration, func():
		if is_instance_valid(c) and _states.has(c.cid) and _states[c.cid].Statuses.get(status) == ends:
			_clear(c, status))


func remove(c: Combatant, status: String) -> void:
	_clear(c, status)


func clear_all(c: Combatant) -> void:
	var state = _states.get(c.cid)
	if state == null:
		return
	state.CastToken += 1
	for status in state.Statuses.keys():
		c.set_attr("Status_" + status, null)
	state.Statuses.clear()
	_recompute_move_speed(c)


func set_base_move_speed(c: Combatant, speed: float) -> void:
	_state(c).BaseMoveSpeed = speed
	_recompute_move_speed(c)


## Starts a cast; returns a token that end_cast must present. Interrupts invalidate the token.
func begin_cast(c: Combatant, duration: float, move_multiplier: float, interruptible: bool) -> int:
	var state := _state(c)
	state.CastToken += 1
	state.CastMoveMultiplier = move_multiplier
	state.CastInterruptible = interruptible
	apply(c, "Casting", duration)
	return state.CastToken


func begin_counter(c: Combatant, duration: float, move_multiplier: float) -> void:
	_state(c).CounterMoveMultiplier = move_multiplier
	apply(c, "Countering", duration)


## The caster cancels their own cast (always allowed, unlike interrupt). Returns true if one was running.
func cancel_cast(c: Combatant) -> bool:
	var state = _states.get(c.cid)
	if state == null or not state.Statuses.has("Casting"):
		return false
	state.CastToken += 1
	_clear(c, "Casting")
	return true


func begin_phase(c: Combatant, duration: float, move_multiplier: float) -> void:
	_state(c).PhaseMoveMultiplier = move_multiplier
	apply(c, "Phased", duration)


func begin_burrow(c: Combatant, duration: float, move_multiplier: float) -> void:
	_state(c).BurrowMoveMultiplier = move_multiplier
	apply(c, "Burrowed", duration)


func begin_haste(c: Combatant, duration: float, multiplier: float) -> void:
	_state(c).HasteMultiplier = multiplier
	apply(c, "Hasted", duration)


## Keeps the combatant at `multiplier` speed for `duration` after an ability (Encumber).
func begin_encumber(c: Combatant, duration: float, multiplier: float) -> void:
	_state(c).EncumberMultiplier = multiplier
	apply(c, "Encumbered", duration)


## A Slowed stronger (or weaker) than SLOW_MULTIPLIER for `duration` (Ariadne's threads and stitches): the
## strongest one running wins while the combatant is Slowed. The caller applies "Slowed" (CombatService).
func begin_slow(c: Combatant, duration: float, multiplier: float) -> void:
	var state := _state(c)
	var now := _now()
	var slows: Array = state.get("Slows", []).filter(func(s): return s[1] > now)
	slows.append([multiplier, now + duration])
	state.Slows = slows
	_recompute_move_speed(c)
	server.sched.delay(duration + 0.02, func():
		if is_instance_valid(c) and _states.has(c.cid):
			_recompute_move_speed(c))


## The speed factor while Slowed: the strongest begin_slow still running, else SLOW_MULTIPLIER.
func slow_multiplier(c: Combatant) -> float:
	var state = _states.get(c.cid)
	var now := _now()
	var m := SLOW_MULTIPLIER
	var custom := INF
	if state != null:
		for s in state.get("Slows", []):
			if s[1] > now:
				custom = minf(custom, s[0])
	return custom if custom < INF else m


## Prepares a fading snare; the caller then applies "Snared" (through CombatService, so invulnerability
## blocks it). While it lasts, speed is recomputed every 0.1s as it recovers.
func begin_snare_fade(c: Combatant, duration: float) -> void:
	var state := _state(c)
	state.SnareStart = _now()
	state.SnareDuration = maxf(duration, 0.05)
	var started: float = state.SnareStart
	var tick := func():
		if not is_instance_valid(c) or not is_same(_states.get(c.cid), state) or state.SnareStart != started:
			return false
		_recompute_move_speed(c)
		return has(c, "Snared")
	server.sched.every(0.1, tick, 0.02)


## True if the cast identified by token completed without interruption (and ends it).
func end_cast(c: Combatant, token: int) -> bool:
	var state = _states.get(c.cid)
	if state == null or state.CastToken != token:
		return false
	_clear(c, "Casting")
	return true


## True while the cast identified by token is still running (a channel between its shots).
func is_casting(c: Combatant, token: int) -> bool:
	var state = _states.get(c.cid)
	return state != null and state.CastToken == token and has(c, "Casting")


## Cancels an interruptible cast in progress.
func interrupt(c: Combatant) -> void:
	var state = _states.get(c.cid)
	if state == null or not state.Statuses.has("Casting") or not state.CastInterruptible:
		return
	state.CastToken += 1
	_clear(c, "Casting")
	for fn in interrupted_listeners:
		fn.call(c)


## Whether the combatant may start the ability now: [ok, reason].
func can_use(c: Combatant, slot: String, definition: Dictionary) -> Array:
	for status in ["Preparing", "Stunned", "Petrified", "Gilded", "Casting", "Dashing", "Countering", "Phased", "Burrowed"]:
		if has(c, status):
			return [false, status]
	if slot != "Primary" and has(c, "Silenced"):
		return [false, "Silenced"]
	if CombatTypes.MOVEMENT_TARGETING.has(definition.Targeting):
		if has(c, "Rooted"):
			return [false, "Rooted"]
		if has(c, "Planted"):
			return [false, "Planted"]
	return [true, ""]
