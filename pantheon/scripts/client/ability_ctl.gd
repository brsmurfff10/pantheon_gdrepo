class_name AbilityCtl
extends Node
## Maps input to ability slots and sends requests to the server (port of AbilityController).
## The client predicts cooldowns and blocking states so input feels immediate and is not spammed; the
## server's Cooldown / AbilityRejected events are authoritative and overwrite the prediction.
## Late aim: when a cast with a CastTime finishes locally, the cursor point is sent as an AbilityRelease
## and the server fires that way. Dashes go toward the cursor on press, unless they have a CastTime (a
## brace): then the dash starts with the release. The Cancel Cast key (C) abandons a wind-up.
## Keys come from Keybinds (rebindable in Settings); input is ignored while a menu takes it.
## Toggle abilities take two presses; AimOnHold abilities aim while held and cast on release; Combo steps
## are tracked here too (so a step that dashes is predicted) and sent with the request.
## EndOnRecast abilities open a RecastWindow: pressing the slot again ends them, even while Burrowed.

signal cooldown_changed(slot: String)
signal rejected(slot: String, reason: String)

var client
var ready_at: Dictionary = {}
var durations: Dictionary = {}
var charges_full_at: Dictionary = {}
var recast_ends_at: Dictionary = {}
var cast_ends_at := 0.0 # the cast and any channel after it
var cast_started_at := 0.0
var release_at := 0.0 # when the cast itself ends and its release is sent
var cast_ability_id := ""
var cast_slot := "" # the slot awaiting its release
var cast_dash = null # a braced dash, started with its release
var toggles: Dictionary = {} # slot -> {StartedAt (0 until confirmed), Interval}
var aiming_slot := "" # an AimOnHold key being held
var combos: Dictionary = {} # ability id -> {Step, LastAt, PrimedUntil}
var primary_held := false
var charging_slot := "" # a hold-to-charge key being held (Skadi's Frost Javelin: Javelin abilities)
var charge_started_at := 0.0


func _init(owner_client) -> void:
	client = owner_client
	name = "AbilityCtl"


func now() -> float:
	return Net.now()


func reset() -> void:
	ready_at.clear()
	durations.clear()
	charges_full_at.clear()
	recast_ends_at.clear()
	toggles.clear()
	combos.clear()
	cast_ends_at = 0.0
	cast_slot = ""
	cast_dash = null
	aiming_slot = ""
	for slot in CombatTypes.SLOTS:
		cooldown_changed.emit(slot)


func loadout() -> Dictionary:
	var body: Combatant = client.local_body()
	return Defs.champion(body.champion_id) if body else {}


func slot_definition(slot: String) -> Dictionary:
	var id = loadout().get("Abilities", {}).get(slot)
	return Defs.ability(id) if id != null else {}


## [ability id, elapsed fraction, duration] of the local cast in progress, or ["", 0, 0].
func get_cast() -> Array:
	var duration := cast_ends_at - cast_started_at
	if cast_ability_id == "" or duration <= 0.0 or now() >= cast_ends_at:
		return ["", 0.0, 0.0]
	return [cast_ability_id, clampf((now() - cast_started_at) / duration, 0.0, 1.0), duration]


## Why the slot cannot be used now because of crowd control, or "".
func get_block_reason(slot: String) -> String:
	var body: Combatant = client.local_body()
	var definition := slot_definition(slot)
	if body == null or definition.is_empty():
		return ""
	for status in ["Preparing", "Stunned", "Petrified", "Gilded", "Charmed"]:
		if body.status_active(status):
			return status
	if slot != "Primary" and body.status_active("Silenced"):
		return "Silenced"
	if CombatTypes.MOVEMENT_TARGETING.has(definition.Targeting):
		if body.status_active("Rooted"):
			return "Rooted"
		if body.status_active("Planted"):
			return "Planted"
	# Tamamo's Nine Tails: not enough tails (attr Tails) -- not predicted, the server would refuse it
	if not TamamoLogic.can_pay(body, definition):
		return "NoTails"
	return ""


## Charged slots: [available, max, seconds until the next returns]; [-1, 0, 0] without charges.
func get_charges(slot: String) -> Array:
	var charges = slot_definition(slot).get("Charges")
	if charges == null:
		return [-1, 0, 0.0]
	var pending := maxf(charges_full_at.get(slot, 0.0) - now(), 0.0)
	var missing := int(ceil(pending / charges.Recharge - 1e-6))
	var next_in: float = pending - (missing - 1) * charges.Recharge if missing > 0 else 0.0
	return [int(charges.Count) - missing, int(charges.Count), next_in]


## [remaining seconds, total] of the slot's cooldown.
func get_cooldown(slot: String) -> Array:
	if recast_ends_at.get(slot, 0.0) > now():
		return [0.0, durations.get(slot, 0.0)] # the recast is ready
	var gap := maxf(ready_at.get(slot, 0.0) - now(), 0.0)
	var charges := get_charges(slot)
	if charges[0] >= 0 and charges[0] <= 0 and charges[2] > gap:
		return [charges[2], slot_definition(slot).Charges.Recharge]
	return [gap, durations.get(slot, 0.0)]


func _next_combo_step(ability_id: String, definition: Dictionary) -> Array:
	var combo: Dictionary = definition.Combo
	var t := now()
	var state = combos.get(ability_id)
	var step := 1
	var waiting: bool = state != null and (t - state.LastAt <= combo.Window or (state.PrimedUntil > 0.0 and t <= state.PrimedUntil))
	if state != null and waiting and state.Step < combo.Steps.size():
		step = state.Step + 1
	combos[ability_id] = {"Step": step, "LastAt": t, "PrimedUntil": 0.0}
	return [Defs.combo_variant(definition, step), step]


## A Burrow ending (recast or run out): stand still at once for its SurfaceTime, where the eruption will be.
func _hold_for_surfacing(definition: Dictionary) -> void:
	var burrow = definition.get("Burrow")
	var body: Combatant = client.local_body()
	if burrow != null and body != null and burrow.get("SurfaceTime", 0.0) > 0.0:
		body.held_until = maxf(body.held_until, Sched.clock() + burrow.SurfaceTime)


## Airborne casts: the body rises and comes down after `duration`, peaking at `height` (drawn only).
func _lift(height: float, duration: float) -> void:
	var body: Combatant = client.local_body()
	var started := Sched.clock()
	client.sched.each_frame(func(_dt):
		if not is_instance_valid(body):
			return false
		var f := (Sched.clock() - started) / maxf(duration, 0.01)
		if f >= 1.0:
			body.lift = 0.0
			return false
		body.lift = 4.0 * height * f * (1.0 - f)
		return true)


func try_cast(slot: String) -> bool:
	var body: Combatant = client.local_body()
	var champion := loadout()
	var ability_id = champion.get("Abilities", {}).get(slot)
	if body == null or ability_id == null or body.is_dead():
		return false
	var definition := Defs.ability(ability_id)
	if get_block_reason(slot) != "" or cast_ends_at > now() or body.status_active("Casting") \
			or client.dash.is_active() or body.status_active("Dashing") or body.status_active("Countering") \
			or body.status_active("Phased") or (body.status_active("Burrowed") and recast_ends_at.get(slot, 0.0) <= now()):
		return false
	# a recast: nothing to predict, the server ends the effect (or moves the body back)
	if recast_ends_at.get(slot, 0.0) > now():
		recast_ends_at[slot] = 0.0
		_hold_for_surfacing(definition)
		Net.request("AbilityRequest", [slot, client.aim_point()])
		cooldown_changed.emit(slot)
		return true
	if ready_at.get(slot, 0.0) > now():
		return false
	var charges := get_charges(slot)
	if charges[0] >= 0 and charges[0] <= 0:
		return false
	var combo_step = null
	if definition.has("Combo"):
		var combo := _next_combo_step(ability_id, definition)
		definition = combo[0]
		combo_step = combo[1]
	var aim_point: Vector3 = client.aim_point()
	var aim_direction: Vector3 = client.aim_direction()
	var toggle = definition.get("Toggle")
	if toggle != null:
		var active = toggles.get(slot)
		if active == null:
			# first press: the server starts the shuffle and says when (ToggleStarted)
			toggles[slot] = {"StartedAt": 0.0, "Interval": toggle.Interval}
			Net.request("AbilityRequest", [slot, aim_point])
			return true
		if active.StartedAt <= 0.0:
			return false
		var pick := int(floor((now() - active.StartedAt) / active.Interval)) % int(toggle.Options) + 1
		toggles.erase(slot)
		ready_at[slot] = now() + definition.Cooldown
		durations[slot] = definition.Cooldown
		Net.request("AbilityRequest", [slot, aim_point, pick])
		cooldown_changed.emit(slot)
		return true
	# AimWithMovement: along the held movement keys, at full reach, when any are held
	if definition.get("AimWithMovement"):
		var move: Vector3 = client.move_vector()
		if move.length() > 0.1:
			aim_direction = move.normalized()
			var reach: float = definition.Dash.Distance if definition.has("Dash") else definition.get("Range", 10.0)
			aim_point = body.global_position + aim_direction * reach
	ready_at[slot] = now() + definition.Cooldown
	durations[slot] = definition.Cooldown
	if definition.has("Charges"):
		charges_full_at[slot] = maxf(charges_full_at.get(slot, 0.0), now()) + definition.Charges.Recharge
	cast_started_at = now()
	var channel = definition.get("Channel")
	release_at = cast_started_at + definition.CastTime
	cast_ends_at = release_at + ((channel.Count - 1) * channel.Interval if channel != null else 0.0)
	cast_ability_id = ability_id
	cast_slot = slot if definition.CastTime > 0.0 else ""
	# where we stand now (melee cones strike from here: the server's copy of us trails by our latency)
	Net.request("AbilityRequest", [slot, aim_point, combo_step, body.global_position])
	cooldown_changed.emit(slot)
	var prime = definition.get("PrimeCombo")
	if prime != null:
		for id in champion.Abilities.values():
			if Defs.ability(id).has("Combo"):
				combos[id] = {"Step": int(prime.Step) - 1, "LastAt": now(), "PrimedUntil": now() + prime.Window}
	if definition.has("Airborne"):
		_lift(definition.Airborne.Height, definition.CastTime)
	if CombatTypes.MOVEMENT_TARGETING.has(definition.Targeting):
		if definition.CastTime > 0.0:
			cast_dash = definition
		else:
			client.dash.execute(definition, aim_direction, aim_point)
	return true


## Sends the release for the cast in progress once its local cast time has elapsed.
func _update_release() -> void:
	if cast_slot == "" or now() < release_at:
		return
	var slot := cast_slot
	var braced = cast_dash
	cast_slot = ""
	cast_dash = null
	if client.local_body() == null:
		return
	var aim_point: Vector3 = client.aim_point()
	Net.request("AbilityRelease", [slot, aim_point])
	if braced != null:
		client.dash.execute(braced, client.aim_direction(), aim_point)


func cancel_cast() -> void:
	Net.request("CancelCast")
	if cast_slot != "" and now() < release_at:
		cast_ends_at = 0.0
		cast_slot = ""
		cast_dash = null
	for slot in toggles.keys():
		toggles.erase(slot)


func _process(_dt: float) -> void:
	_update_release()
	if primary_held and (Keybinds.input_blocked or not Keybinds.is_pressed("Primary")):
		primary_held = false # released while a menu had the input
	if primary_held and client.local_body() != null and not slot_definition("Primary").has("Javelin"):
		try_cast("Primary")
	if charging_slot != "" and (Keybinds.input_blocked or not Keybinds.is_pressed(Keybinds.SLOT_ACTIONS.get(charging_slot, ""))):
		_release_key(charging_slot) # released while a menu had the input


## The ability slot an input action casts, or "".
func _slot_for_action(action: String) -> String:
	for slot in Keybinds.SLOT_ACTIONS:
		if Keybinds.SLOT_ACTIONS[slot] == action:
			return slot
	return ""


func _unhandled_input(event: InputEvent) -> void:
	if client.local_body() == null or client.spectate.active():
		return
	if not (event is InputEventKey or event is InputEventMouseButton):
		return
	var action := Keybinds.action_for_event(event)
	if action == "":
		return
	var pressed: bool = event.pressed
	if pressed and Keybinds.input_blocked:
		return # releases still go through, so a held aim or attack can end
	if action == "CancelCast":
		if pressed:
			cancel_cast()
		return
	var slot := _slot_for_action(action)
	if slot == "":
		return
	if slot == "Primary":
		primary_held = pressed
	if pressed:
		_press(slot)
	else:
		_release_key(slot)


func _press(slot: String) -> void:
	var definition := slot_definition(slot)
	# hold to charge: the press starts the charge on the server (ChargeStart), the release fires (AbilityRequest)
	if definition.has("Javelin"):
		var body: Combatant = client.local_body()
		if body != null and charging_slot == "" and ready_at.get(slot, 0.0) <= now() and get_block_reason(slot) == "" 				and cast_ends_at <= now() and not client.dash.is_active():
			charging_slot = slot
			charge_started_at = now()
			Net.request("ChargeStart", [slot])
		return
	if definition.get("AimOnHold") and recast_ends_at.get(slot, 0.0) <= now():
		if ready_at.get(slot, 0.0) <= now() and get_block_reason(slot) == "":
			aiming_slot = slot
		return
	try_cast(slot)


func _release_key(slot: String) -> void:
	if charging_slot == slot:
		charging_slot = ""
		try_cast(slot)
		return
	if aiming_slot == slot:
		aiming_slot = ""
		try_cast(slot)


func on_event(kind: String, data: Dictionary) -> void:
	var body: Combatant = client.local_body()
	match kind:
		"Cooldown":
			ready_at[data.Slot] = data.EndsAt
			durations[data.Slot] = data.Duration
			cooldown_changed.emit(data.Slot)
		"Charges":
			charges_full_at[data.Slot] = data.FullAt
			cooldown_changed.emit(data.Slot)
		"RecastWindow":
			recast_ends_at[data.Slot] = data.EndsAt
			cooldown_changed.emit(data.Slot)
			var definition := slot_definition(data.Slot)
			if data.EndsAt > 0.0 and definition.has("Burrow"):
				# running out: stop on our own clock rather than when the server's word arrives
				var ends: float = data.EndsAt
				client.sched.delay(maxf(ends - now(), 0.0), func():
					if recast_ends_at.get(data.Slot, 0.0) == ends:
						_hold_for_surfacing(definition))
		"AbilityRejected":
			var toggle = toggles.get(data.Slot)
			if toggle != null and toggle.StartedAt <= 0.0:
				toggles.erase(data.Slot)
			ready_at[data.Slot] = data.ReadyAt
			charges_full_at[data.Slot] = data.ChargesFullAt
			cast_ends_at = 0.0
			cast_ability_id = ""
			cast_slot = ""
			cast_dash = null
			cooldown_changed.emit(data.Slot)
			rejected.emit(data.Slot, data.Reason)
		"Interrupted", "CastCancelled":
			if body != null and int(data.Target) == body.cid:
				cast_ends_at = 0.0
				cast_ability_id = ""
				cast_slot = ""
				cast_dash = null
		"CooldownsReset":
			ready_at.clear()
			charges_full_at.clear()
			recast_ends_at.clear()
			cast_ends_at = 0.0
			for slot in CombatTypes.SLOTS:
				cooldown_changed.emit(slot)
		"ToggleStarted":
			if body != null and int(data.Caster) == body.cid and toggles.has(data.Slot):
				toggles[data.Slot].StartedAt = data.StartedAt
		"ToggleEnded":
			if body != null and int(data.Caster) == body.cid:
				toggles.erase(data.Slot)
