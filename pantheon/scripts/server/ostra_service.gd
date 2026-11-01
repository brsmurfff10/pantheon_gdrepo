class_name OstraService
extends RefCounted
## Ostra, the Dawnkeeper: the parts of her kit no generic handler covers (AbilityHandlers routes to these).
##
## Ray of Dawn (Targeting "Beam"): a held channel. Every request (the client repeats it while Primary is held,
## once per Cooldown) locks onto the combatant nearest the cursor within Range (an ally, never herself, or an
## enemy; the current target wins ties by Beam.SwitchMargin studs) and renews a Beam.Lease. While the lease
## runs, every Beam.Interval the target is healed AllyHeal/s or burnt Damage/s, and Ostra heals SelfHeal/s.
## The beam breaks when the lease runs out (released), out of Range (+ RangeSlack) or sight, or on death.
## Replicated as caster attrs BeamTarget (cid, absent = none) and BeamMode ("Heal" / "Burn"), plus events.
## Morning Bloom (GroundArea + Bloom): a bud lobbed to the target point; after Delay it blooms and heals allies
## within Area.Radius, unless an enemy steps within TriggerRadius first: then it bursts on them (Damage, Rooted).
## Dawnlink (SelfBuff + Link): an ally takes Share less damage, which Ostra takes instead, and heals over time.
## Second Sunrise (SelfBuff + Sunrise): damage taken while marked is paid back (HealFraction) when the mark ends,
## with up to MaxHealthRestore max health lost to wounds; a killing blow leaves them at 1 and ends it at once.
## Sunstep (dash + PassAllies): allies on the dash's path heal and are hasted as she passes them.
##
## Events: BeamStarted / BeamTick / BeamEnded, BloomThrown / BloomBloomed / BloomBurst, LinkStarted / LinkShared
## / LinkEnded, SunriseMarked / SunriseHeld / SunriseEnded, SunstepTouched (and Hasted).

const BREAKING := ["Stunned", "Petrified", "Gilded", "Burrowed"]

var server
var _beams: Dictionary = {} # caster cid -> {Caster, Target, Mode, LeaseUntil, Definition}
var _links: Dictionary = {} # target cid -> {Caster, Target, Until, Definition}
var _sunrises: Dictionary = {} # target cid -> {Caster, Target, Until, Taken, Held, Definition}
var _blooms: Dictionary = {} # id -> {Id, Caster, Position, BloomsAt, Done}
var _next_bloom := 0
var _redirecting := false


func _init(owner_server) -> void:
	server = owner_server
	server.combat.damage_filters.append(_filter_damage)
	server.combat.lethal_guards.append(_guard_lethal)
	server.combat.died_listeners.append(_on_died)


func _combat() -> CombatService:
	return server.combat


static func _now() -> float:
	return Sched.clock()


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Geo.flat(a - b).length()


## Line of sight between two combatants at projectile height.
static func has_sight(a: Combatant, b: Combatant) -> bool:
	var y: float = Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight
	return not ArenaQuery.is_blocked(Vector3(a.global_position.x, y, a.global_position.z), Vector3(b.global_position.x, y, b.global_position.z))


func _hidden(c: Combatant) -> bool:
	return server.state.has(c, "Invisible") or server.state.has(c, "Burrowed")


# ------------------------------------------------------------------ Ray of Dawn

## Who a beam aimed at `aim_point` locks onto (null: nobody in range and sight). `current` keeps it unless
## someone else stands SwitchMargin studs nearer the cursor.
func beam_target(caster: Combatant, aim_point: Vector3, definition: Dictionary, current = null) -> Combatant:
	var combat := _combat()
	var margin: float = definition.get("Beam", {}).get("SwitchMargin", 0.0)
	var best: Combatant = null
	var best_distance := INF
	for c in combat.combatants():
		if c == caster or not c.alive:
			continue
		var ally := combat.can_affect(caster, c, "Allies")
		if ally and c.get_attr("Objective", false) == true:
			continue
		if not ally and (not combat.can_affect(caster, c, "Enemies") or _hidden(c)):
			continue
		if _flat_distance(c.global_position, caster.global_position) > definition.Range:
			continue
		if not has_sight(caster, c):
			continue
		var distance := _flat_distance(c.global_position, aim_point)
		if is_same(c, current):
			distance -= margin
		if distance < best_distance:
			best = c
			best_distance = distance
	return best


func _beam_mode(caster: Combatant, target: Combatant) -> String:
	return "Heal" if _combat().can_affect(caster, target, "Allies") else "Burn"


func beam(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Beam
	var entry = _beams.get(caster.cid)
	var current = entry.Target if entry != null and _combat().is_alive(entry.Target) else null
	var target := beam_target(caster, context.AimPoint, definition, current)
	if target == null:
		return # nobody to pour into: the beam (if any) runs out with its lease
	if entry == null:
		entry = {"Caster": caster, "Target": target, "Mode": _beam_mode(caster, target), "LeaseUntil": 0.0, "Definition": definition}
		_beams[caster.cid] = entry
		_announce_beam(entry)
		var tick := func(): return _beam_tick(entry)
		server.sched.every(settings.Interval, tick, settings.Interval)
	elif not is_same(entry.Target, target):
		Net.event("BeamEnded", {"Caster": caster.cid, "Target": CombatService.cid_of(entry.Target), "Reason": "Retarget"})
		entry.Target = target
		entry.Mode = _beam_mode(caster, target)
		_announce_beam(entry)
	entry.LeaseUntil = _now() + settings.Lease
	server.state.begin_encumber(caster, settings.Lease, settings.get("MoveSpeedMultiplier", 1.0))


func _announce_beam(entry: Dictionary) -> void:
	var caster: Combatant = entry.Caster
	caster.set_attr("BeamTarget", entry.Target.cid)
	caster.set_attr("BeamMode", entry.Mode)
	Net.event("BeamStarted", {"Caster": caster.cid, "Target": entry.Target.cid, "Mode": entry.Mode, "AbilityId": entry.Definition.Id})


## Why the beam must stop now, or "".
func _beam_break(entry: Dictionary) -> String:
	var caster = entry.Caster
	var target = entry.Target
	var combat := _combat()
	if not combat.is_alive(caster) or not combat.is_alive(target):
		return "Died"
	if _now() > entry.LeaseUntil:
		return "Released"
	for status in BREAKING:
		if server.state.has(caster, status):
			return "Interrupted"
	var settings: Dictionary = entry.Definition.Beam
	if _flat_distance(caster.global_position, target.global_position) > entry.Definition.Range + settings.get("RangeSlack", 0.0):
		return "Range"
	if (entry.Mode == "Burn" and _hidden(target)) or not has_sight(caster, target):
		return "Sight"
	return ""


func _beam_tick(entry: Dictionary) -> bool:
	var caster = entry.Caster
	if not is_instance_valid(caster) or not is_same(_beams.get(caster.cid), entry):
		return false
	var reason := _beam_break(entry)
	if reason != "":
		end_beam(caster, reason)
		return false
	var definition: Dictionary = entry.Definition
	var interval: float = definition.Beam.Interval
	var combat := _combat()
	var amount := 0.0
	if entry.Mode == "Heal":
		amount = combat.heal(caster, entry.Target, definition.AllyHeal * interval)
	else:
		amount = combat.apply_damage(entry.Target, definition.Damage * interval, caster, definition.Id, definition.DamageType)
	# her own trickle lands once a second (a quarter-point heal every tick spammed "+0" numbers)
	entry.SelfOwed = float(entry.get("SelfOwed", 0.0)) + definition.get("SelfHeal", 0.0) * interval
	if entry.SelfOwed >= 1.0 - 1e-4 and combat.is_alive(caster):
		combat.heal(caster, caster, entry.SelfOwed)
		entry.SelfOwed = 0.0
	if is_instance_valid(entry.Target):
		Net.event("BeamTick", {"Caster": caster.cid, "Target": entry.Target.cid, "Mode": entry.Mode, "Amount": amount})
	return true


func end_beam(caster, reason: String) -> void:
	if not is_instance_valid(caster):
		return
	var entry = _beams.get(caster.cid)
	if entry == null:
		return
	_beams.erase(caster.cid)
	caster.set_attr("BeamTarget", null)
	caster.set_attr("BeamMode", null)
	server.state.remove(caster, "Encumbered")
	Net.event("BeamEnded", {"Caster": caster.cid, "Target": CombatService.cid_of(entry.Target), "Reason": reason})


## The combatant the caster's beam pours into, or null (bots, tests).
func beam_target_of(caster: Combatant) -> Combatant:
	var entry = _beams.get(caster.cid) if is_instance_valid(caster) else null
	return entry.Target if entry != null and is_instance_valid(entry.Target) else null


# ------------------------------------------------------------------ Morning Bloom

func throw_bloom(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var bloom: Dictionary = definition.Bloom
	var centre: Vector3 = context.TargetPoint
	_next_bloom += 1
	var id := _next_bloom
	Net.event("BloomThrown", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "From": caster.global_position,
		"Position": centre, "Radius": definition.Area.Radius, "TriggerRadius": bloom.TriggerRadius,
		"FlightTime": bloom.FlightTime, "Delay": bloom.Delay})
	server.sched.delay(bloom.FlightTime, func():
		if not _combat().is_alive(caster):
			Net.event("BloomBloomed", {"Id": id, "Caster": CombatService.cid_of(caster), "Position": centre, "Radius": definition.Area.Radius, "Targets": [], "Fizzled": true})
			return
		var bud := {"Id": id, "Caster": caster, "Position": centre, "BloomsAt": _now() + bloom.Delay, "Done": false, "Definition": definition}
		_blooms[id] = bud
		server.sched.every(0.05, func(): return _bloom_tick(bud)))


func _bloom_tick(bud: Dictionary) -> bool:
	if bud.Done or not is_same(_blooms.get(bud.Id), bud):
		return false
	var combat := _combat()
	var caster = bud.Caster
	var definition: Dictionary = bud.Definition
	var bloom: Dictionary = definition.Bloom
	if not combat.is_alive(caster):
		_finish_bloom(bud)
		Net.event("BloomBloomed", {"Id": bud.Id, "Caster": CombatService.cid_of(caster), "Position": bud.Position, "Radius": definition.Area.Radius, "Targets": [], "Fizzled": true})
		return false
	# an enemy stepping on the bud snaps it: it bursts on them instead of blooming
	var trigger: float = bloom.TriggerRadius + Config.COMBAT.HitboxRadius * 0.5
	var victim: Combatant = null
	var nearest := INF
	for c in combat.combatants():
		if c.alive and combat.can_affect(caster, c, "Enemies") and c.get_attr("Objective", false) != true and not server.state.has(c, "Burrowed"):
			var distance := _flat_distance(c.global_position, bud.Position)
			if distance <= trigger and distance < nearest:
				victim = c
				nearest = distance
	if victim != null:
		_finish_bloom(bud)
		combat.apply_damage(victim, definition.Damage, caster, definition.Id, definition.DamageType)
		combat.apply_status(caster, victim, "Rooted", bloom.RootDuration)
		Net.event("BloomBurst", {"Id": bud.Id, "Caster": caster.cid, "Position": bud.Position, "Target": victim.cid, "RootDuration": bloom.RootDuration})
		return false
	if _now() < bud.BloomsAt:
		return true
	_finish_bloom(bud)
	var reach: float = definition.Area.Radius + Config.COMBAT.HitboxRadius * 0.5
	var healed := []
	for c in combat.combatants():
		if c.alive and combat.can_affect(caster, c, "Allies") and c.get_attr("Objective", false) != true \
				and _flat_distance(c.global_position, bud.Position) <= reach:
			combat.heal(caster, c, bloom.Heal)
			healed.append(c.cid)
	Net.event("BloomBloomed", {"Id": bud.Id, "Caster": caster.cid, "Position": bud.Position, "Radius": definition.Area.Radius, "Targets": healed})
	return false


func _finish_bloom(bud: Dictionary) -> void:
	bud.Done = true
	_blooms.erase(bud.Id)


## Buds waiting on the ground (bots read where they are): [{Id, Caster, Position, BloomsAt}].
func buds() -> Array:
	return _blooms.values()


# ------------------------------------------------------------------ Dawnlink

## The living ally (never the caster, never the orb) within `range_` of the caster nearest `aim_point`, or null.
func nearest_ally(caster: Combatant, aim_point: Vector3, range_: float) -> Combatant:
	var combat := _combat()
	var best: Combatant = null
	var best_distance := INF
	for c in combat.combatants():
		if c == caster or not c.alive or c.get_attr("Objective", false) == true or not combat.can_affect(caster, c, "Allies"):
			continue
		if _flat_distance(c.global_position, caster.global_position) > range_:
			continue
		var distance := _flat_distance(c.global_position, aim_point)
		if distance < best_distance:
			best = c
			best_distance = distance
	return best


func link(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Link
	var target := nearest_ally(caster, context.AimPoint, settings.Range)
	if target == null:
		# nobody to bind: the press is given back
		server.cooldowns.reset(caster, context.Slot, context.Peer)
		return
	for cid in _links.keys():
		if is_same(_links[cid].Caster, caster):
			_end_link(cid, "Replaced")
	if _links.has(target.cid):
		_end_link(target.cid, "Replaced")
	var entry := {"Caster": caster, "Target": target, "Until": _now() + settings.Duration, "Definition": definition}
	_links[target.cid] = entry
	Net.event("LinkStarted", {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "Duration": settings.Duration})
	var interval: float = settings.TickInterval
	var tick := func():
		if not is_instance_valid(target) or not is_same(_links.get(target.cid), entry):
			return false
		var combat := _combat()
		if not combat.is_alive(caster) or not combat.is_alive(target):
			_end_link(target.cid, "Died")
			return false
		if _flat_distance(caster.global_position, target.global_position) > settings.Range + 1.0:
			_end_link(target.cid, "Range")
			return false
		combat.heal(caster, target, settings.HealPerSecond * interval)
		if _now() >= entry.Until - 0.01:
			_end_link(target.cid, "Expired")
			return false
		return true
	server.sched.every(interval, tick, interval)


func _end_link(target_cid: int, reason: String) -> void:
	var entry = _links.get(target_cid)
	if entry == null:
		return
	_links.erase(target_cid)
	Net.event("LinkEnded", {"Caster": CombatService.cid_of(entry.Caster), "Target": target_cid, "Reason": reason})


## The ally the caster's Dawnlink binds, or null.
func link_target_of(caster: Combatant) -> Combatant:
	for entry in _links.values():
		if is_same(entry.Caster, caster) and is_instance_valid(entry.Target):
			return entry.Target
	return null


# ------------------------------------------------------------------ Second Sunrise

func sunrise(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Sunrise
	var target: Combatant = server.abilities.handlers.ally_shield_target(caster, context.AimPoint, settings.Range)
	var old = _sunrises.get(target.cid)
	var mark := {"Caster": caster, "Target": target, "Until": _now() + settings.Duration, "Taken": old.Taken if old != null else 0.0,
		"Held": false, "Definition": definition}
	_sunrises[target.cid] = mark
	Net.event("SunriseMarked", {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "Duration": settings.Duration})
	server.sched.delay(settings.Duration, func():
		if not mark.Held:
			_pay_sunrise(mark))


func _pay_sunrise(mark: Dictionary) -> void:
	var target = mark.Target
	if not is_instance_valid(target) or not is_same(_sunrises.get(target.cid), mark):
		return
	_sunrises.erase(target.cid)
	var combat := _combat()
	var settings: Dictionary = mark.Definition.Sunrise
	var restored := 0.0
	var healed := 0.0
	if combat.is_alive(target):
		restored = combat.restore_max_health(target, settings.MaxHealthRestore)
		var source = mark.Caster if combat.is_alive(mark.Caster) else null
		healed = combat.heal(source, target, mark.Taken * settings.HealFraction)
	Net.event("SunriseEnded", {"Caster": CombatService.cid_of(mark.Caster), "Target": target.cid, "Healed": healed,
		"Restored": restored, "Held": mark.Held, "Taken": mark.Taken})


## Whether `c` carries a Second Sunrise mark (bots, tests).
func sunrise_marked(c: Combatant) -> bool:
	return is_instance_valid(c) and _sunrises.has(c.cid)


# ------------------------------------------------------------------ damage hooks (CombatService)

## Dawnlink takes its share before shields; Second Sunrise records what is left.
func _filter_damage(target, amount: float, source, ability_id: String) -> float:
	if amount <= 0.0 or not is_instance_valid(target):
		return amount
	var combat := _combat()
	var entry = _links.get(target.cid)
	if entry != null and not _redirecting and source is Combatant and is_instance_valid(source) and source != target \
			and combat.is_alive(entry.Caster) and _now() < entry.Until:
		var share: float = amount * entry.Definition.Link.Share
		amount -= share
		_redirecting = true
		combat.apply_damage(entry.Caster, share, source, ability_id)
		_redirecting = false
		combat.record_protection(entry.Caster, share, target)
		Net.event("LinkShared", {"Caster": entry.Caster.cid, "Target": target.cid, "Amount": share})
	var mark = _sunrises.get(target.cid)
	if mark != null:
		var room: float = target.get_attr("Health", 0.0) + target.get_attr("Shield", 0.0)
		mark.Taken += minf(amount, room)
	return amount


## A killing blow on a marked ally leaves them at 1 and the sun sets at once (paid out right after the hit).
func _guard_lethal(target, _source) -> bool:
	var mark = _sunrises.get(target.cid) if is_instance_valid(target) else null
	if mark == null:
		return false
	if not mark.Held:
		mark.Held = true
		Net.event("SunriseHeld", {"Caster": CombatService.cid_of(mark.Caster), "Target": target.cid})
		server.sched.delay(0.0, func(): _pay_sunrise(mark))
	return true


func _on_died(c: Combatant, _killer) -> void:
	end_beam(c, "Died")
	for cid in _beams.keys():
		if is_same(_beams[cid].Target, c):
			end_beam(_beams[cid].Caster, "Died")
	for cid in _links.keys():
		var entry: Dictionary = _links[cid]
		if is_same(entry.Caster, c) or is_same(entry.Target, c):
			_end_link(cid, "Died")
	_sunrises.erase(c.cid)


# ------------------------------------------------------------------ Sunstep

## Allies within PassAllies.Reach of the dash's path heal and are hasted as she reaches them.
func sunstep(context: Dictionary, origin: Vector3, destination: Vector3, duration: float) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var passing: Dictionary = definition.PassAllies
	var combat := _combat()
	var path := Geo.flat(destination - origin)
	var length := path.length()
	var direction: Vector3 = path / length if length > 0.01 else context.Direction
	for c in combat.combatants():
		if c == caster or not c.alive or c.get_attr("Objective", false) == true or not combat.can_affect(caster, c, "Allies"):
			continue
		var offset := Geo.flat(c.global_position - origin)
		var along := offset.dot(direction)
		if along < -1.0 or along > length + 1.0:
			continue
		var clamped := clampf(along, 0.0, length)
		if (offset - direction * clamped).length() > passing.Reach:
			continue
		var ally: Combatant = c
		var at: float = definition.Dash.Startup + duration * (clamped / maxf(length, 0.01))
		server.sched.delay(at, func():
			if not combat.is_alive(ally) or not combat.is_alive(caster):
				return
			var healed := combat.heal(caster, ally, passing.Heal)
			var haste = passing.get("Haste")
			if haste != null and not server.state.has(ally, "Hasted"):
				server.state.begin_haste(ally, haste.Duration, haste.Multiplier)
				Net.event("Hasted", {"Target": ally.cid, "AbilityId": definition.Id, "Duration": haste.Duration})
			Net.event("SunstepTouched", {"Caster": caster.cid, "Target": ally.cid, "Heal": healed}))
