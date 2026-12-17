class_name CounterService
extends RefCounted
## Counter stances (Targeting = Counter), port of CounterService. While a combatant is Countering, melee
## and projectile hits on it are negated (AbilityHandlers asks try_counter) and the first one triggers the
## definition's OnMelee or OnProjectile reaction against the attacker. Area strikes and zones never reach here.

var server
var _stances: Dictionary = {} # cid -> {Definition, Triggered}


func _init(owner_server) -> void:
	server = owner_server


func _toward(a: Combatant, b: Combatant) -> Vector3:
	return Geo.flat_unit(b.global_position - a.global_position, a.facing())


func _teleport(c: Combatant, destination: Vector3, face_toward: Vector3) -> void:
	var position := Vector3(destination.x, c.global_position.y, destination.z)
	server.validation.teleport(c, position, Geo.flat_unit(face_toward - position, c.facing()))


func _react(c: Combatant, attacker: Combatant, definition: Dictionary, reaction: Dictionary, info: Dictionary) -> void:
	if not is_instance_valid(c) or not is_instance_valid(attacker):
		return
	var combat: CombatService = server.combat
	var to_attacker := _toward(c, attacker)
	if reaction.has("Riposte"): # Oren: dash to an attacker in range and cut them (OrenService)
		server.oren.riposte(c, attacker, definition, reaction.Riposte)
		return
	if reaction.get("Reflect") and info.has("Reflect"):
		info.Reflect.call(c, to_attacker)
	if reaction.get("Damage", 0) > 0:
		combat.apply_damage(attacker, reaction.Damage, c, definition.Id, definition.DamageType)
	for effect in reaction.get("AttackerStatuses", []):
		combat.apply_status(c, attacker, effect.Status, effect.Duration)
	var knockback = reaction.get("Knockback")
	if knockback != null and combat.is_alive(attacker) and not server.state.has(attacker, "Invulnerable"):
		server.forced.push(attacker, to_attacker, knockback.Distance, knockback.Duration, c)
	var self_shield = reaction.get("SelfShield")
	if self_shield != null:
		combat.add_shield(c, self_shield.Amount, self_shield.Duration)
	if reaction.get("SelfInvulnerable"):
		combat.apply_status(null, c, "Invulnerable", reaction.SelfInvulnerable)
	for slot in reaction.get("ResetSlots", []):
		server.cooldowns.reset(c, slot, c.peer_id)
	var move = reaction.get("Teleport")
	if move != null:
		var radius: float = Config.COMBAT.CharacterRadius
		match move.Mode:
			"Away":
				_teleport(c, ArenaQuery.resolve_sweep(c.global_position, -to_attacker, move.Distance, radius), attacker.global_position)
			"Behind":
				_teleport(c, ArenaQuery.resolve_sweep(attacker.global_position, to_attacker, move.Distance, radius), attacker.global_position)
			"Front":
				var gap := Geo.flat(attacker.global_position - c.global_position).length()
				if gap - move.Distance > 0.5 and gap <= move.get("MaxRange", INF):
					var from: Vector3 = c.global_position
					var destination := ArenaQuery.resolve_sweep(from, to_attacker, gap - move.Distance, radius)
					_teleport(c, destination, attacker.global_position)
					Net.event("CounterLunge", {"Caster": c.cid, "AbilityId": definition.Id, "From": from, "To": destination})
	# last, so the reaction's own damage does not reveal the counter user
	if reaction.get("SelfInvisible"):
		server.state.apply(c, "Invisible", reaction.SelfInvisible)
		Net.event("Vanished", {"Target": c.cid, "AbilityId": definition.Id, "Duration": reaction.SelfInvisible})


func begin(c: Combatant, definition: Dictionary) -> void:
	var counter: Dictionary = definition.Counter
	_stances[c.cid] = {"Definition": definition, "Triggered": false}
	server.state.begin_counter(c, counter.Duration, counter.get("MoveSpeedMultiplier", 1.0))
	c.set_attr("CounterHold", true if counter.get("Hold") else null)
	Net.event("CounterStarted", {"Caster": c.cid, "AbilityId": definition.Id, "Duration": counter.Duration, "Hold": counter.get("Hold", false) == true})


## Ends a stance early (Cancel Cast key). A stance that already triggered finishes on its own.
func cancel(c: Combatant) -> bool:
	var stance = _stances.get(c.cid)
	if stance == null or stance.Triggered:
		return false
	_stances.erase(c.cid)
	server.state.remove(c, "Countering")
	Net.event("CounterEnded", {"Caster": c.cid, "AbilityId": stance.Definition.Id})
	return true


## Called before a melee or projectile hit lands. Returns true if it was countered (apply nothing then).
func try_counter(target: Combatant, attacker: Combatant, delivery: String, info: Dictionary) -> bool:
	var stance = _stances.get(target.cid)
	if stance == null or attacker == target or not server.state.has(target, "Countering"):
		return false
	var definition: Dictionary = stance.Definition
	var counter: Dictionary = definition.Counter
	if counter.has("FrontArc") and is_instance_valid(attacker):
		var to_attacker := _toward(target, attacker)
		if target.facing().dot(to_attacker) < cos(deg_to_rad(counter.FrontArc / 2.0)):
			return false
	var reaction = counter.get("OnProjectile") if delivery == CombatTypes.PROJECTILE else counter.get("OnMelee")
	if counter.get("Hold"):
		Net.event("Countered", {"Target": target.cid, "Attacker": attacker.cid, "Delivery": delivery, "AbilityId": definition.Id, "First": false, "Hold": true})
		if reaction != null:
			server.sched.delay(0.0, func():
				if server.combat.is_alive(target):
					_react(target, attacker, definition, reaction, info))
		return true
	Net.event("Countered", {"Target": target.cid, "Attacker": attacker.cid, "Delivery": delivery, "AbilityId": definition.Id, "First": not stance.Triggered})
	if stance.Triggered:
		return true
	stance.Triggered = true
	# Empower = {Damage, Duration}: the counterer's next damaging hit on an enemy within Duration deals Damage
	# more (AbilityHandlers._hit uses it up); the reaction's own strike does not count
	var empower = counter.get("Empower")
	if empower is Dictionary:
		target.set_attr("EmpowerBonus", float(empower.Damage))
		server.state.apply(target, "Empowered", float(empower.Duration))
		Net.event("Empowered", {"Target": target.cid, "AbilityId": definition.Id, "Duration": float(empower.Duration), "Damage": float(empower.Damage)})
	# Berserk = {Haste, Duration, DamageReduction}: a speed burst that fades back to normal over Duration, and
	# damage taken is cut by DamageReduction while it lasts (CombatService.apply_damage)
	var berserk = counter.get("Berserk")
	if berserk is Dictionary:
		target.set_attr("BerserkReduction", float(berserk.DamageReduction))
		server.state.begin_haste(target, float(berserk.Duration), float(berserk.Haste), true)
		server.state.apply(target, "Berserk", float(berserk.Duration))
		Net.event("Berserk", {"Target": target.cid, "AbilityId": definition.Id, "Duration": float(berserk.Duration)})
	if reaction != null:
		# deferred: the attacker's handler is mid-resolution
		server.sched.delay(0.0, func():
			if server.combat.is_alive(target):
				_react(target, attacker, definition, reaction, info))
	server.sched.delay(counter.get("TriggerGrace", 0.0), func():
		if is_instance_valid(target) and is_same(_stances.get(target.cid), stance):
			_stances.erase(target.cid)
			server.state.remove(target, "Countering"))
	return true
