class_name CooldownService
extends RefCounted
## Authoritative per-combatant, per-slot cooldowns in server time (port of CooldownService). Owners hear
## when one starts ("Cooldown") so their HUD and input prediction stay in sync. Charged slots keep the time
## every charge is back: with fullAt - now = t, the slot is missing ceil(t / Recharge) charges.

var server
var _ready_at: Dictionary = {} # cid -> {slot: time}
var _charges_full_at: Dictionary = {} # cid -> {slot: time}


func _init(owner_server) -> void:
	server = owner_server


func _slots(table: Dictionary, c: Combatant) -> Dictionary:
	if not table.has(c.cid):
		table[c.cid] = {}
	return table[c.cid]


func forget(c: Combatant) -> void:
	_ready_at.erase(c.cid)
	_charges_full_at.erase(c.cid)


## tolerance: seconds of remaining cooldown to forgive (clock and latency slack).
func is_ready(c: Combatant, slot: String, tolerance: float) -> bool:
	var ready = _slots(_ready_at, c).get(slot)
	return ready == null or ready - Net.now() <= tolerance


func get_ready_at(c: Combatant, slot: String) -> float:
	return _slots(_ready_at, c).get(slot, 0.0)


func start(c: Combatant, slot: String, duration: float, owner_peer := 0) -> void:
	var ends := Net.now() + duration
	_slots(_ready_at, c)[slot] = ends
	if owner_peer != 0:
		Net.event("Cooldown", {"Slot": slot, "EndsAt": ends, "Duration": duration}, owner_peer)


## Makes one slot ready immediately.
func reset(c: Combatant, slot: String, owner_peer := 0) -> void:
	var now := Net.now()
	_slots(_ready_at, c)[slot] = now
	if owner_peer != 0:
		Net.event("Cooldown", {"Slot": slot, "EndsAt": now, "Duration": 0.0}, owner_peer)


func has_charge(c: Combatant, slot: String, charges: Dictionary, tolerance: float) -> bool:
	var full_at: float = _slots(_charges_full_at, c).get(slot, 0.0)
	return full_at - Net.now() <= (charges.Count - 1) * charges.Recharge + tolerance


func get_charges_full_at(c: Combatant, slot: String) -> float:
	return _slots(_charges_full_at, c).get(slot, 0.0)


## Spends one charge; it starts recharging after any charges already recharging.
func use_charge(c: Combatant, slot: String, charges: Dictionary, owner_peer := 0) -> void:
	var slots := _slots(_charges_full_at, c)
	var full_at: float = maxf(slots.get(slot, 0.0), Net.now()) + charges.Recharge
	slots[slot] = full_at
	if owner_peer != 0:
		Net.event("Charges", {"Slot": slot, "FullAt": full_at}, owner_peer)


func reset_all(c: Combatant, owner_peer := 0) -> void:
	forget(c)
	if owner_peer != 0:
		Net.event("CooldownsReset", {}, owner_peer)
