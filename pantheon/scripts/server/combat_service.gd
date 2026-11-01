class_name CombatService
extends RefCounted
## Combatant registry and the single damage/heal/status pipeline every ability goes through (port of
## CombatService). Health lives in attrs (Health, MaxHealth, Shield) so shields, immunity and death are
## fully controlled here. Events name combatants by cid.

var server
var died_listeners: Array = [] # Callable(victim, killer_or_null)
var damaged_listeners: Array = [] # Callable(target, amount, source, ability_id)

# Active petrifications: the part of the target's Shield that is the stone shell.
var _petrified: Dictionary = {} # cid -> {Shell, Token}
var _petrify_token := 0
# Damage over time (Poisoned, Burning): status -> cid -> {Source, Damage, AbilityId, Remaining}
var _dots: Dictionary = {"Poisoned": {}, "Burning": {}}


func _init(owner_server) -> void:
	server = owner_server


func _state() -> StateService:
	return server.state


static func cid_of(c) -> int:
	return c.cid if is_instance_valid(c) else 0


func register(c: Combatant, team: String, champion_id: String, max_health: float) -> void:
	c.alive = true
	c.team = team
	c.champion_id = champion_id
	c.set_attr("TeamId", team)
	c.set_attr("ChampionId", champion_id)
	c.set_attr("MaxHealth", max_health)
	c.set_attr("Health", max_health)
	c.set_attr("Shield", 0.0)
	c.set_attr("Dead", null)


func combatants() -> Array:
	return server.world.combatant_list()


func is_alive(c) -> bool:
	return is_instance_valid(c) and c.alive


## Whether an effect from `source` with the given Affects rule ("Enemies" | "Allies" | "All") may touch `target`.
func can_affect(source, target, affects: String) -> bool:
	if not is_instance_valid(source) or not is_instance_valid(target) or not target.alive:
		return false
	var allied: bool = source.team == target.team
	if affects == "Allies":
		return allied
	if affects == "All":
		return true
	return source != target and (not allied or Config.COMBAT.FriendlyFire)


func _source_can_act(source) -> bool:
	# environmental damage (no source) is always allowed; dead combatants deal nothing
	return source == null or is_alive(source)


func _end_petrify(c: Combatant, reason: String) -> void:
	var entry = _petrified.get(c.cid)
	if entry == null:
		return
	_petrified.erase(c.cid)
	if entry.Shell > 0:
		c.set_attr("Shield", maxf(c.get_attr("Shield", 0.0) - entry.Shell, 0.0))
	_state().remove(c, "Petrified")
	Net.event("PetrifyEnded", {"Target": c.cid, "Reason": reason})


## Returns the damage applied (absorbed by shields counts; immunity returns 0).
func apply_damage(target, amount: float, source = null, ability_id := "", _damage_type := "") -> float:
	if not is_alive(target) or not _source_can_act(source):
		return 0.0
	if source != null and source != target and not can_affect(source, target, "Enemies"):
		return 0.0
	if _state().has(target, "Invulnerable"):
		Net.event("Immune", {"Target": target.cid})
		return 0.0
	amount = maxf(amount, 0.0)
	var shield: float = target.get_attr("Shield", 0.0)
	var absorbed := minf(shield, amount)
	if absorbed > 0.0:
		target.set_attr("Shield", shield - absorbed)
	var stone = _petrified.get(target.cid)
	if stone != null and absorbed > 0.0:
		stone.Shell -= absorbed
		if stone.Shell <= 0.0:
			stone.Shell = 0.0
			_end_petrify(target, "Broken")
	var health := maxf(target.get_attr("Health", 0.0) - (amount - absorbed), 0.0)
	target.set_attr("Health", health)
	Net.event("Damage", {"Target": target.cid, "Source": cid_of(source), "Amount": amount, "Absorbed": absorbed, "AbilityId": ability_id})
	for fn in damaged_listeners:
		fn.call(target, amount, source, ability_id)
	if health <= 0.0:
		kill(target, source)
	return amount


func heal(source, target, amount: float) -> float:
	if not is_alive(target) or not _source_can_act(source):
		return 0.0
	var health: float = target.get_attr("Health", 0.0)
	var max_health: float = target.get_attr("MaxHealth", health)
	var healed := minf(maxf(amount, 0.0), max_health - health)
	if healed <= 0.0:
		return 0.0
	target.set_attr("Health", health + healed)
	Net.event("Heal", {"Target": target.cid, "Source": cid_of(source), "Amount": healed})
	return healed


## Adds a shield; any unspent part of this shield is removed after duration.
func add_shield(target, amount: float, duration: float) -> void:
	if not is_alive(target):
		return
	target.set_attr("Shield", target.get_attr("Shield", 0.0) + amount)
	server.sched.delay(duration, func():
		if is_alive(target):
			target.set_attr("Shield", maxf(target.get_attr("Shield", 0.0) - amount, 0.0)))


## Damage over time shown as `status`: `damage` every second for `ticks` seconds. Re-applying refreshes
## it (no stacking). Returns false if the target was immune.
func _apply_dot(status: String, source, target, damage: float, ticks: float, ability_id: String) -> bool:
	if not apply_status(source, target, status, ticks + 0.25):
		return false
	var active: Dictionary = _dots[status]
	var entry = active.get(target.cid)
	if entry != null:
		entry.Source = source
		entry.Damage = damage
		entry.AbilityId = ability_id
		entry.Remaining = maxf(entry.Remaining, ticks)
		return true
	var dot := {"Source": source, "Damage": damage, "AbilityId": ability_id, "Remaining": ticks}
	active[target.cid] = dot
	var tick := func():
		if not is_instance_valid(target) or not is_same(active.get(target.cid), dot) or not is_alive(target) or not _state().has(target, status):
			if is_instance_valid(target) and is_same(active.get(target.cid), dot):
				active.erase(target.cid)
			return false
		dot.Remaining -= 1
		var dot_source = dot.Source if is_instance_valid(dot.Source) else null
		apply_damage(target, dot.Damage, dot_source, dot.AbilityId, "Magic")
		if dot.Remaining <= 0 and is_instance_valid(target) and is_same(active.get(target.cid), dot):
			active.erase(target.cid)
			_state().remove(target, status)
			return false
		return true
	server.sched.every(1.0, tick, 1.0)
	return true


func poison(source, target, damage: float, ticks: float, ability_id := "") -> bool:
	return _apply_dot("Poisoned", source, target, damage, ticks, ability_id)


func burn(source, target, damage: float, ticks: float, ability_id := "") -> bool:
	return _apply_dot("Burning", source, target, damage, ticks, ability_id)


## Turns the target to stone for `duration` with a stone shell of `shell` shield. Breaking the shell ends
## it early; any shell left when it ends is removed. Returns false if the target was immune.
func petrify(source, target, duration: float, shell: float) -> bool:
	if _petrified.has(target.cid):
		_end_petrify(target, "Replaced")
	if not apply_status(source, target, "Petrified", duration):
		return false
	_petrify_token += 1
	var token := _petrify_token
	_petrified[target.cid] = {"Shell": shell, "Token": token}
	target.set_attr("Shield", target.get_attr("Shield", 0.0) + shell)
	server.sched.delay(duration, func():
		if is_instance_valid(target):
			var entry = _petrified.get(target.cid)
			if entry != null and entry.Token == token:
				_end_petrify(target, "Expired"))
	return true


## Removes every debuff (CombatTypes.CROWD_CONTROL), including a petrify's shell and any poison or
## burning. Returns the names of the statuses removed.
func cleanse(target) -> Array:
	var removed := []
	if not is_alive(target):
		return removed
	if _petrified.has(target.cid):
		removed.append("Petrified")
		_end_petrify(target, "Cleansed")
	for status in _dots:
		_dots[status].erase(target.cid)
	for status in CombatTypes.CROWD_CONTROL:
		if _state().has(target, status):
			removed.append(status)
			_state().remove(target, status)
	return removed


## Applies a status. Hostile crowd control respects Invulnerable and requires a living source.
func apply_status(source, target, status: String, duration: float) -> bool:
	if not is_alive(target) or not _source_can_act(source):
		return false
	if CombatTypes.CROWD_CONTROL.has(status) and _state().has(target, "Invulnerable"):
		Net.event("Immune", {"Target": target.cid})
		return false
	_state().apply(target, status, duration)
	if CombatTypes.CROWD_CONTROL.has(status):
		Net.event("StatusApplied", {"Target": target.cid, "Source": cid_of(source), "Status": status, "Duration": duration})
	return true


func kill(c, killer = null) -> void:
	if not is_instance_valid(c) or not c.alive:
		return
	c.alive = false
	_petrified.erase(c.cid)
	for status in _dots:
		_dots[status].erase(c.cid)
	c.set_attr("Health", 0.0)
	c.set_attr("Shield", 0.0)
	c.set_attr("Dead", true)
	_state().clear_all(c)
	_state().set_base_move_speed(c, 0.0)
	Net.event("Death", {"Target": c.cid, "Killer": cid_of(killer), "Position": c.global_position})
	for fn in died_listeners:
		fn.call(c, killer)
