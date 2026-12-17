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
		var haste: float = state.HasteMultiplier
		if state.get("HasteFade", false): # Korrin's berserk: back to normal speed by the end
			haste = lerpf(haste, 1.0, clampf((_now() - state.HasteStart) / maxf(state.HasteEnd - state.HasteStart, 0.01), 0.0, 1.0))
		speed *= haste
	speed *= float(state.get("GroundMultiplier", 1.0)) # Skadi on her own ice (SkadiService)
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


## Terrain speed factor (Skadi on her own ice: SkadiService sets it every tick). Recomputes only on a change.
func set_ground_multiplier(c: Combatant, multiplier: float) -> void:
	var state := _state(c)
	if absf(float(state.get("GroundMultiplier", 1.0)) - multiplier) < 1e-4:
		return
	state.GroundMultiplier = multiplier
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


## fade: the haste wears off linearly to normal speed over `duration`, recomputed every 0.1s.
func begin_haste(c: Combatant, duration: float, multiplier: float, fade := false) -> void:
	var state := _state(c)
	state.HasteMultiplier = multiplier
	state.HasteFade = fade
	state.HasteStart = _now()
	state.HasteEnd = _now() + duration
	apply(c, "Hasted", duration)
	if fade:
		var ends: float = state.HasteEnd
		var tick := func():
			if not is_instance_valid(c) or not is_same(_states.get(c.cid), state) or state.HasteEnd != ends:
				return false
			_recompute_move_speed(c)
			return _now() < ends
		server.sched.every(0.1, tick, 0.1)


## Keeps the combatant at `multiplier` speed for `duration` after an ability (Encumber).
func begin_encumber(c: Combatant, duration: float, multiplier: float) -> void:
	_state(c).EncumberMultiplier = multiplier
	apply(c, "Encumbered", duration)


## A Slowed stronger (or weaker) than SLOW_MULTIPLIER for `duration` (Ariadne's threads and stitches): the
## strongest one running wins while the combatant is Slowed. The caller applies "Slowed" (CombatService).
## fade: it starts at `multiplier` and recovers linearly to full speed over `duration` (Bront's leap snare);
## speed is recomputed every 0.1s meanwhile.
func begin_slow(c: Combatant, duration: float, multiplier: float, fade := false) -> void:
	var state := _state(c)
	var now := _now()
	var slows: Array = state.get("Slows", []).filter(func(s): return s[1] > now)
	slows.append([multiplier, now + duration, now, fade])
	state.Slows = slows
	_recompute_move_speed(c)
	if fade:
		var ends := now + duration
		var tick := func():
			if not is_instance_valid(c) or not is_same(_states.get(c.cid), state):
				return false
			_recompute_move_speed(c)
			return _now() < ends
		server.sched.every(0.1, tick, 0.1)
	server.sched.delay(duration + 0.02, func():
		if is_instance_valid(c) and _states.has(c.cid):
			_recompute_move_speed(c))


## The speed factor while Slowed: the strongest begin_slow still running (a fading one at its current
## strength), else SLOW_MULTIPLIER.
func slow_multiplier(c: Combatant) -> float:
	var state = _states.get(c.cid)
	var now := _now()
	var m := SLOW_MULTIPLIER
	var custom := INF
	if state != null:
		for s in state.get("Slows", []):
			if s[1] > now:
				var strength: float = s[0]
				if s.size() > 3 and s[3]:
					strength = lerpf(s[0], 1.0, clampf((now - s[2]) / maxf(s[1] - s[2], 0.01), 0.0, 1.0))
				custom = minf(custom, strength)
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
	for status in ["Preparing", "Stunned", "Petrified", "Gilded", "Casting", "Dashing", "Countering", "Phased", "Burrowed", "Rolling", "Charmed"]:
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
