class_name AbilityService
extends RefCounted
## Entry point for every client ability request (port of AbilityService).
##
## AbilityRequest [slot, aim_point, pick, origin]: pick is a Toggle's lit option or the Combo step the client
##   is on; origin is where the client stands (melee cones and colliding dashes start there if plausible).
## AbilityRelease [slot, aim_point]: sent when the client's local cast finishes; casts with a CastTime aim at
##   the release point (late aim). Without one in time the cast uses the caster's facing.
## CancelCast []: abandons a wind-up (cooldown refunded), ends a counter stance or a Toggle shuffle.
## EndOnRecast abilities last until they run out or the slot is pressed again; their cooldown starts when
## they end. Validation: rate limit -> argument shape -> living combatant -> slot owns an ability -> state
## -> cooldown. Rejections go back to the requester so its predicted cooldown is corrected.

const MAX_COORDINATE := 10000.0
const TOGGLE_GRACE := 0.3 # a press just after the lit option changes still counts for the one before
const SUSTAIN_MIN := 0.3 # a double tap does not end a sustained effect at once
const COMBO_TOLERANCE := 0.25 # the client's combo step wins a close call at the window's edge

var server
var handlers: AbilityHandlers
var stats := {"Accepted": 0, "Rejected": 0, "Malformed": 0, "RateLimited": 0, "Released": 0, "ReleaseTimeouts": 0, "Cancelled": 0}

var _buckets: Dictionary = {} # peer -> {Tokens, Last}
var _pending: Dictionary = {} # requester (a player's peer, or -cid for a bot) -> pending cast
var _toggles: Dictionary = {} # cid -> {Slot, AbilityId, StartedAt}
var _sustains: Dictionary = {} # cid -> {slot: {StartedAt, End: Callable(reason)}}
var _recasts: Dictionary = {} # cid -> {slot: {Origin, Rod, Until}}
var _combos: Dictionary = {} # cid -> {Step, LastAt, PrimedUntil}


func _init(owner_server) -> void:
	server = owner_server
	handlers = AbilityHandlers.new(owner_server)
	for id in Defs.abilities:
		var targeting: String = Defs.abilities[id].Targeting
		assert(handlers.handler_for(targeting).is_valid(), "ability %s uses targeting %s, which has no handler" % [id, targeting])
	server.state.interrupted_listeners.append(func(c): Net.event("Interrupted", {"Target": c.cid}))
	server.combat.died_listeners.append(func(c, _killer):
		_end_toggle(c, "Died")
		for entry in _sustains.get(c.cid, {}).values().duplicate():
			entry.End.call("Died"))


func forget_peer(peer: int) -> void:
	_buckets.erase(peer)
	_pending.erase(peer)


# ------------------------------------------------------------------ toggles

func _end_toggle(c: Combatant, reason: String) -> void:
	var active = _toggles.get(c.cid)
	if active == null:
		return
	_toggles.erase(c.cid)
	server.state.remove(c, "Encumbered")
	Net.event("ToggleEnded", {"Caster": c.cid, "Slot": active.Slot, "AbilityId": active.AbilityId, "Reason": reason})


func _start_toggle(c: Combatant, slot: String, ability_id: String, toggle: Dictionary) -> void:
	var entry := {"Slot": slot, "AbilityId": ability_id, "StartedAt": Net.now()}
	_toggles[c.cid] = entry
	server.state.begin_encumber(c, toggle.Duration, toggle.MoveSpeedMultiplier)
	Net.event("ToggleStarted", {"Caster": c.cid, "Slot": slot, "AbilityId": ability_id, "StartedAt": entry.StartedAt, "Interval": toggle.Interval, "Duration": toggle.Duration})
	server.sched.delay(toggle.Duration, func():
		if is_instance_valid(c) and is_same(_toggles.get(c.cid), entry):
			_end_toggle(c, "Timeout"))


## The option lit now (1-based); the client's claim is taken if it was lit within TOGGLE_GRACE.
func _lit_option(entry: Dictionary, toggle: Dictionary, claimed) -> int:
	var elapsed: float = Net.now() - entry.StartedAt
	var options := int(toggle.Options)
	var step := int(floor(elapsed / toggle.Interval))
	var lit := step % options + 1
	if (claimed is int or claimed is float) and int(claimed) == posmod(step - 1, options) + 1 and elapsed - step * toggle.Interval <= TOGGLE_GRACE:
		return int(claimed)
	return lit


# ------------------------------------------------------------------ sustained effects (EndOnRecast)

## context.Hold(duration, finish): keeps the effect up for `duration` or until recast, then calls
## finish(reason) ("Expired", "Recast" or "Died") and starts the cooldown.
func _hold_for(peer: int, c: Combatant, slot: String, definition: Dictionary) -> Callable:
	return func(duration: float, finish: Callable):
		var by_slot: Dictionary = _sustains.get(c.cid, {})
		_sustains[c.cid] = by_slot
		var entry := {"StartedAt": Sched.clock()}
		entry.End = func(reason: String):
			if not is_same(by_slot.get(slot), entry):
				return
			by_slot.erase(slot)
			finish.call(reason)
			if slot != "Forced":
				if peer != 0:
					Net.event("RecastWindow", {"Slot": slot, "EndsAt": 0.0}, peer)
				if is_instance_valid(c):
					server.cooldowns.start(c, slot, definition.Cooldown, peer)
		by_slot[slot] = entry
		if peer != 0 and slot != "Forced":
			Net.event("RecastWindow", {"Slot": slot, "EndsAt": Net.now() + duration}, peer)
		server.sched.delay(duration, func(): entry.End.call("Expired"))


# ------------------------------------------------------------------ helpers

func _take_token(peer: int) -> bool:
	var now := Sched.clock()
	var bucket = _buckets.get(peer)
	if bucket == null:
		bucket = {"Tokens": Config.COMBAT.RequestBurst, "Last": now}
		_buckets[peer] = bucket
	bucket.Tokens = minf(bucket.Tokens + (now - bucket.Last) * Config.COMBAT.RequestRate, Config.COMBAT.RequestBurst)
	bucket.Last = now
	if bucket.Tokens < 1.0:
		return false
	bucket.Tokens -= 1.0
	return true


static func _finite_vector(value) -> bool:
	if not (value is Vector3):
		return false
	for component in [value.x, value.y, value.z]:
		if not (component >= -MAX_COORDINATE and component <= MAX_COORDINATE): # NaN fails both
			return false
	return true


func _reject(peer: int, slot: String, reason: String, c = null) -> void:
	stats.Rejected += 1
	if peer == 0:
		return # a bot (or server tooling): the reason is returned to it instead
	Net.event("AbilityRejected", {
		"Slot": slot, "Reason": reason,
		"ReadyAt": server.cooldowns.get_ready_at(c, slot) if c != null else 0.0,
		"ChargesFullAt": server.cooldowns.get_charges_full_at(c, slot) if c != null else 0.0,
	}, peer)


## Planar unit direction from the caster toward aim_point (facing when degenerate), and the floor point
## along it clamped to the ability's Range (or exactly Range away with FixedRange).
func _aim_from(c: Combatant, aim_point: Vector3, definition: Dictionary, from = null) -> Array:
	var position: Vector3 = from if from != null else c.global_position
	var offset := Geo.flat(aim_point - position)
	var direction := offset.normalized() if offset.length() > 0.01 else c.facing()
	var reach: float
	if definition.get("FixedRange"):
		reach = definition.Range
	else:
		reach = minf(offset.length(), definition.get("Range", INF))
	var target_point := Geo.flat(position) + direction * reach + Vector3(0, Config.ARENA.FloorY, 0)
	return [direction, target_point]


## How far a client's claimed origin may sit from the server's copy.
func _origin_allowance(peer: int, c: Combatant) -> float:
	var combat: Dictionary = Config.COMBAT
	var lag := clampf(server.lag.round_trip(peer), combat.OriginLagMin, combat.OriginLagMax)
	var speed := maxf(c.get_attr("MoveSpeed", 0.0), server.lag.recent_speed(c, 0.2))
	return minf(combat.OriginSlack + speed * lag, combat.OriginTolerance)


## Combo abilities: each use advances to the next step, resetting after the last step or when Window
## seconds pass between uses. PrimeCombo (another ability) sets the next step directly.
func _combo_step(c: Combatant, definition: Dictionary, claimed = null) -> Array:
	var combo = definition.get("Combo")
	if combo == null:
		return [definition, 0]
	var now := Sched.clock()
	var state = _combos.get(c.cid)
	var steps: int = combo.Steps.size()
	var step := 1
	var waiting: bool = state != null and (now - state.LastAt <= combo.Window or (state.PrimedUntil > 0.0 and now <= state.PrimedUntil))
	if state != null and waiting and state.Step < steps:
		step = state.Step + 1
	if (claimed is int or claimed is float) and int(claimed) != step and state != null and state.PrimedUntil <= 0.0 \
			and absf(now - state.LastAt - combo.Window) <= COMBO_TOLERANCE \
			and (int(claimed) == 1 or (int(claimed) == state.Step + 1 and state.Step < steps)):
		step = int(claimed)
	_combos[c.cid] = {"Step": step, "LastAt": now, "PrimedUntil": 0.0}
	return [Defs.combo_variant(definition, step), step]


## Runs the ability's effect, then plants the caster (PlantedTime), keeps them slowed (Encumber), primes
## their combo (PrimeCombo) and opens a Recast window.
func _fire(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var origin := caster.global_position
	var definition: Dictionary = context.Definition
	# cosmetic: clients pose the caster's body for the release / press (client/fx/body_anim.gd)
	Net.event("AbilityFired", {"Caster": caster.cid, "AbilityId": definition.Id, "ComboStep": context.get("ComboStep", 0),
		"Direction": context.Direction, "TargetPoint": context.TargetPoint})
	handlers.handler_for(definition.Targeting).call(context)
	if definition.has("Recast") and context.Slot != "Forced":
		_set_recast(context.Peer, caster, context.Slot, origin, definition.Recast.Window, context.get("PlantedRod"))
	if definition.has("PlantedTime") and server.combat.is_alive(caster):
		server.state.apply(caster, "Planted", definition.PlantedTime)
	var encumber = definition.get("Encumber")
	if encumber != null and server.combat.is_alive(caster):
		server.state.begin_encumber(caster, encumber.Duration, encumber.Multiplier)
	var prime = definition.get("PrimeCombo")
	if prime != null:
		var now := Sched.clock()
		_combos[caster.cid] = {"Step": int(prime.Step) - 1, "LastAt": now, "PrimedUntil": now + prime.Window}


## Airborne casts: invulnerable until they come down as the cast ends (the rise is drawn by clients).
func _begin_airborne(c: Combatant, definition: Dictionary) -> void:
	if definition.has("Airborne"):
		server.combat.apply_status(null, c, "Invulnerable", definition.CastTime)


# ------------------------------------------------------------------ recasts

func _set_recast(peer: int, c: Combatant, slot: String, origin, window: float, rod = null) -> void:
	var by_slot: Dictionary = _recasts.get(c.cid, {})
	_recasts[c.cid] = by_slot
	var entry = {"Origin": origin, "Rod": rod, "Until": Sched.clock() + window} if origin != null else null
	if entry == null:
		by_slot.erase(slot)
	else:
		by_slot[slot] = entry
	if peer != 0:
		Net.event("RecastWindow", {"Slot": slot, "EndsAt": Net.now() + window if origin != null else 0.0}, peer)
	if entry != null:
		server.sched.delay(window, func():
			if is_same(by_slot.get(slot), entry):
				_set_recast(peer, c, slot, null, 0.0))


## The recast: back to where the dash started. A rod still standing there swaps places with the caster.
func _recast_return(c: Combatant, definition: Dictionary, recast: Dictionary) -> void:
	var from := c.global_position
	var origin: Vector3 = recast.Origin
	var rod = recast.Rod
	if rod != null and server.rods.is_standing(rod):
		origin = rod.Position
		server.rods.move(rod, from)
	var destination := Vector3(origin.x, from.y, origin.z)
	server.validation.teleport(c, destination, c.facing())
	server.state.remove(c, "Invisible")
	Net.event("Dash", {"Caster": c.cid, "AbilityId": definition.Id, "From": from, "To": destination, "Startup": 0.0, "Duration": 0.0, "Teleport": true})


# ------------------------------------------------------------------ requests

func on_request(peer: int, c: Combatant, slot, aim_point, pick, origin) -> void:
	handle_request(peer, c, slot, aim_point, pick, origin, false)


## A request to use `slot`, from a player (`peer`, whose combatant `c` casts) or an AI bot (`bot` true,
## peer 0). Bots go through exactly the same checks; they are only spared the rate limit and the client
## origin, and get the outcome returned: {Ok, Reason, Fired}, Fired = {Definition, Direction, AimPoint,
## TargetPoint, CastTime} for an ability that started (null for a recast, a toggle start or a sustain end).
func handle_request(peer: int, c: Combatant, slot, aim_point, pick, origin, bot := false) -> Dictionary:
	if not bot and not _take_token(peer):
		stats.RateLimited += 1
		return _outcome(false, "RateLimited")
	if not (slot is String) or not CombatTypes.SLOTS.has(slot) or not _finite_vector(aim_point):
		stats.Malformed += 1
		return _outcome(false, "Malformed")
	if c == null or not c.alive:
		_reject(peer, slot, "Dead")
		return _outcome(false, "Dead")
	var champion := Defs.champion(c.champion_id)
	var ability_id = champion.get("Abilities", {}).get(slot)
	if ability_id == null:
		_reject(peer, slot, "NoAbility")
		return _outcome(false, "NoAbility")
	var definition := Defs.ability(ability_id)
	var requester: int = _requester(peer, c, bot)
	# a sustained effect of this slot: the press ends it
	var held = _sustains.get(c.cid, {}).get(slot)
	if held != null:
		if Sched.clock() - held.StartedAt >= SUSTAIN_MIN:
			stats.Accepted += 1
			held.End.call("Recast")
			return _outcome(true, "Recast")
		return _outcome(false, "TooSoon")
	var usable: Array = server.state.can_use(c, slot, definition)
	if not usable[0]:
		_reject(peer, slot, usable[1], c)
		return _outcome(false, usable[1])
	var recast = _recasts.get(c.cid, {}).get(slot)
	if recast != null and Sched.clock() <= recast.Until + Config.COMBAT.CooldownTolerance:
		stats.Accepted += 1
		_set_recast(peer, c, slot, null, 0.0)
		_recast_return(c, definition, recast)
		return _outcome(true, "Recast")
	if not server.cooldowns.is_ready(c, slot, Config.COMBAT.CooldownTolerance):
		_reject(peer, slot, "Cooldown", c)
		return _outcome(false, "Cooldown")
	if definition.has("Charges") and not server.cooldowns.has_charge(c, slot, definition.Charges, Config.COMBAT.CooldownTolerance):
		_reject(peer, slot, "Cooldown", c)
		return _outcome(false, "Cooldown")
	if definition.has("Storm") and server.rods.owned_by(c).is_empty():
		_reject(peer, slot, "NoRods", c)
		return _outcome(false, "NoRods")
	if definition.has("Tails") and not server.tamamo.can_pay(c, definition): # Tamamo's Nine Tails
		_reject(peer, slot, "NoTails", c)
		return _outcome(false, "NoTails")
	var toggle = definition.get("Toggle")
	var lit_pick := 0
	if toggle != null:
		var active = _toggles.get(c.cid)
		if active == null or active.Slot != slot:
			stats.Accepted += 1
			_start_toggle(c, slot, ability_id, toggle)
			return _outcome(true, "Toggle")
		lit_pick = _lit_option(active, toggle, pick)
		_end_toggle(c, "Used")

	var combo := _combo_step(c, definition, null if toggle != null else pick)
	definition = combo[0]
	var step: int = combo[1]
	# a melee cone (or a colliding dash, like a lunge) starts from where the caster's client stands, if plausible
	var dash = definition.get("Dash")
	var collides: bool = dash != null and dash.get("Collide") != null and dash.Collide.get("Carry") == null and not dash.get("Teleport", false)
	var cast_origin = null
	# AimAtCursor (Liora's Tumble): the dash runs from where the client stands toward its cursor, so the roll
	# goes exactly where the player pointed (not skewed by the server copy trailing behind)
	if not bot and (definition.Targeting == "Cone" or collides or definition.get("AimAtCursor", false)) and _finite_vector(origin) \
			and Geo.flat(origin - c.global_position).length() <= _origin_allowance(peer, c):
		cast_origin = Vector3(origin.x, c.global_position.y, origin.z)
	var aim := _aim_from(c, aim_point, definition, cast_origin)

	stats.Accepted += 1
	if not definition.get("EndOnRecast", false):
		server.cooldowns.start(c, slot, definition.Cooldown, peer)
	if definition.has("Charges"):
		server.cooldowns.use_charge(c, slot, definition.Charges, peer)
	if definition.has("Tails"):
		server.tamamo.spend(c, definition)
	server.state.remove(c, "Invisible") # acting reveals an invisible combatant

	var context := {
		"Caster": c, "Peer": peer, "Definition": definition, "Slot": slot, "Direction": aim[0],
		"AimPoint": aim_point, "TargetPoint": aim[1], "ComboStep": step, "Pick": lit_pick,
		"Origin": cast_origin, "Rewind": server.lag.rewind_for(peer),
		"Hold": _hold_for(peer, c, slot, definition),
	}
	if c.champion_id == "Lyra": # Tempo: judged at the request (LyraService.judge)
		context.OnBeat = server.lyra.judge(c, peer, bot, definition)
	var fired := {"Definition": definition, "Direction": aim[0], "AimPoint": aim_point, "TargetPoint": aim[1], "CastTime": float(definition.CastTime)}
	if definition.CastTime <= 0.0:
		_fire(context)
		return _outcome(true, "", fired)

	var token: int = server.state.begin_cast(c, definition.CastTime + Config.COMBAT.ReleaseGrace, definition.CastMoveSpeedMultiplier, definition.Interruptible)
	# a braced dash: the client starts it the moment its cast ends, so its travel is authorised now
	if CombatTypes.MOVEMENT_TARGETING.has(definition.Targeting):
		var window: float = definition.CastTime + Config.COMBAT.ReleaseGrace + dash.Startup + dash.Duration + dash.Recovery + 1.0
		server.validation.grant_displacement(c, dash.Distance + 3.0, window)
		context.DisplacementGranted = true
	_begin_airborne(c, definition)
	Net.event("CastStarted", {
		"Caster": c.cid, "AbilityId": ability_id, "Duration": definition.CastTime, "Origin": c.global_position,
		"Direction": aim[0], "TargetPoint": aim[1], "ComboStep": step, "Cone": definition.get("Cone", {}),
	})
	_mark_wind_up(c, definition, aim[0], aim[1])
	if slot != "Primary" and definition.Targeting == "DirectionalProjectile" and definition.has("Projectile"):
		# a skillshot winding up (clients show its cast indicator to everyone): bots may side-step out of its lane
		server.bot_intel.mark_lane(c, float(definition.Projectile.Radius), float(definition.Projectile.Range), definition.CastTime + 0.05)
	var pending := {
		"Slot": slot, "Token": token, "EarliestRelease": Sched.clock() + definition.CastTime - Config.COMBAT.ReleaseEarlyTolerance,
		"ReleasePoint": null, "Finished": false, "Dash": context.get("DisplacementGranted", false),
		"Cancellable": definition.get("Cancellable", true) != false,
	}
	pending.Finish = func():
		if pending.Finished:
			return
		pending.Finished = true
		if is_same(_pending.get(requester), pending):
			_pending.erase(requester)
		if not is_instance_valid(c) or not server.state.end_cast(c, token) or not server.combat.is_alive(c):
			return
		# re-aim from where the caster stands now
		var final_aim: Vector3
		if pending.ReleasePoint != null:
			final_aim = pending.ReleasePoint
			stats.Released += 1
		else:
			final_aim = c.global_position + c.facing() * (aim_point - c.global_position).length()
			stats.ReleaseTimeouts += 1
		var re_aim := _aim_from(c, final_aim, definition)
		context.Direction = re_aim[0]
		context.TargetPoint = re_aim[1]
		context.AimPoint = final_aim
		_fire(context)
	_pending[requester] = pending
	# a release that arrived early fires at the earliest allowed time; none at all fires on timeout
	server.sched.delay(maxf(pending.EarliestRelease - Sched.clock(), 0.0), func():
		if pending.ReleasePoint != null:
			pending.Finish.call())
	server.sched.delay(definition.CastTime + Config.COMBAT.ReleaseGrace, pending.Finish)
	return _outcome(true, "", fired)


static func _outcome(ok: bool, reason: String, fired = null) -> Dictionary:
	return {"Ok": ok, "Reason": reason, "Fired": fired}


## The key of a requester's cast in progress: the player's peer, or minus a bot's cid.
static func _requester(peer: int, c: Combatant, bot: bool) -> int:
	return -c.cid if bot else peer


## The AI bots read the wind-up of an area or a long cone as an area about to be hit (BotIntel).
func _mark_wind_up(c: Combatant, definition: Dictionary, direction: Vector3, target_point: Vector3) -> void:
	var intel: BotIntel = server.bot_intel
	var area = definition.get("Area")
	if area is Dictionary and area.has("Radius") and definition.Targeting == "SelfArea":
		intel.mark(c, c.global_position, area.Radius, definition.CastTime + 0.2)
	elif area is Dictionary and area.has("Radius") and definition.Targeting == "GroundArea" and definition.get("Affects") != "Allies":
		intel.mark(c, target_point, area.Radius, definition.CastTime + float(area.get("Warning", 0.0)) + 0.2)
	elif definition.get("Cone") is Dictionary and definition.CastTime >= 0.4:
		var cone_range: float = definition.Cone.Range
		intel.mark(c, c.global_position + direction * cone_range * 0.5, cone_range * 0.55, definition.CastTime + 0.1)


func on_release(peer: int, slot, aim_point) -> void:
	if not _take_token(peer):
		stats.RateLimited += 1
		return
	_release_for(peer, slot, aim_point)


## The release for the requester's cast in progress (it fires at aim_point). Returns whether it was taken.
func _release_for(requester: int, slot, aim_point) -> bool:
	if not (slot is String) or not _finite_vector(aim_point):
		stats.Malformed += 1
		return false
	var pending = _pending.get(requester)
	if pending == null or pending.Slot != slot or pending.ReleasePoint != null:
		return false # stale (interrupted, timed out) or duplicate
	pending.ReleasePoint = aim_point
	if Sched.clock() >= pending.EarliestRelease:
		pending.Finish.call()
	return true


# ------------------------------------------------------------------ AI bots (BotService)

## A bot presses `slot` aiming at `aim_point`, through the same checks as a player.
func bot_request(c: Combatant, slot: String, aim_point: Vector3, pick = null) -> Dictionary:
	return handle_request(0, c, slot, aim_point, pick, null, true)


## A bot's late aim: the point its cast in progress fires at. Returns whether it was taken.
func bot_release(c: Combatant, slot: String, aim_point: Vector3) -> bool:
	return _release_for(-c.cid, slot, aim_point)


## Whether the bot's slot is off cooldown (and has a charge) right now.
func bot_ready(c: Combatant, slot: String) -> bool:
	var definition := Defs.ability(str(Defs.champion(c.champion_id).get("Abilities", {}).get(slot, "")))
	if definition.is_empty() or not server.cooldowns.is_ready(c, slot, 0.0):
		return false
	return not definition.has("Charges") or server.cooldowns.has_charge(c, slot, definition.Charges, 0.0)


## Whether the bot holds a sustained effect (Burrow, a ring wall) or a running Toggle on `slot`.
func bot_holding(c: Combatant, slot: String) -> bool:
	if _sustains.get(c.cid, {}).has(slot):
		return true
	var toggle = _toggles.get(c.cid)
	return toggle != null and toggle.Slot == slot


## Forgets a bot's cast in progress (it left the game).
func forget_bot(c: Combatant) -> void:
	_pending.erase(-c.cid)


## The Cancel Cast key: cancels a wind-up and refunds its cooldown; ends a counter stance or a shuffle.
func on_cancel(peer: int, c: Combatant) -> void:
	if not _take_token(peer):
		stats.RateLimited += 1
		return
	if c == null:
		return
	if _toggles.has(c.cid):
		_end_toggle(c, "Cancelled")
		return
	var pending = _pending.get(peer)
	if pending == null or pending.Finished:
		server.counters.cancel(c)
		return
	if not pending.Cancellable or not server.state.cancel_cast(c):
		return
	pending.Finished = true
	_pending.erase(peer)
	stats.Cancelled += 1
	if pending.Dash:
		server.validation.revoke_displacement(c)
	server.cooldowns.reset(c, pending.Slot, peer)
	var cancelled := Defs.ability(str(Defs.champion(c.champion_id).get("Abilities", {}).get(pending.Slot, "")))
	if cancelled.has("Tails"):
		server.tamamo.refund(c, cancelled) # Nine Tails: a cancelled wind-up gives its tails back
	Net.event("CastCancelled", {"Target": c.cid, "Slot": pending.Slot})


## Server-initiated cast for dummies and test tooling: no validation or cooldowns; aims at aim_point
## when the cast starts.
func force_cast(c: Combatant, ability_id: String, aim_point: Vector3) -> void:
	assert(c != null and c.alive, "not a living combatant")
	var definition := Defs.ability(ability_id)
	assert(not definition.is_empty(), "unknown ability " + ability_id)
	var combo := _combo_step(c, definition)
	definition = combo[0]
	var aim := _aim_from(c, aim_point, definition)
	server.state.remove(c, "Invisible")
	var context := {
		"Caster": c, "Peer": c.peer_id, "Definition": definition, "Slot": "Forced", "Direction": aim[0],
		"AimPoint": aim_point, "TargetPoint": aim[1], "ComboStep": combo[1], "Pick": 0, "Origin": null, "Rewind": 0.0,
		"Hold": _hold_for(0, c, "Forced", definition),
	}
	if c.champion_id == "Lyra":
		context.OnBeat = server.lyra.judge(c, 0, true, definition)
	if definition.CastTime <= 0.0:
		_fire(context)
		return
	var token: int = server.state.begin_cast(c, definition.CastTime, definition.CastMoveSpeedMultiplier, definition.Interruptible)
	_begin_airborne(c, definition)
	Net.event("CastStarted", {
		"Caster": c.cid, "AbilityId": ability_id, "Duration": definition.CastTime, "Origin": c.global_position,
		"Direction": aim[0], "TargetPoint": aim[1], "ComboStep": combo[1], "Cone": definition.get("Cone", {}),
	})
	server.sched.delay(definition.CastTime, func():
		if is_instance_valid(c) and server.state.end_cast(c, token) and server.combat.is_alive(c):
			_fire(context))
