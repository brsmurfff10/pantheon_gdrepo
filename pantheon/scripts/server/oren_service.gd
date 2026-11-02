class_name OrenService
extends RefCounted
## Oren, the Inkblade: the parts of his kit no generic handler covers (AbilityHandlers / CounterService route here).
##
## Ink strokes: every Brushstroke hit (InkStroke) and every enemy an Ink Lunge cuts through gets one stroke, at
## most MAX_STROKES, all lapsing STROKE_LIFE seconds after the last one painted. Replicated as the target's attr
## "InkStrokes" (count, null at 0) + "InkStrokesBy" (the painter's cid), so every client draws the marks.
## Riposte (Counter, reaction Riposte): the first blocked melee / projectile hit; an attacker within Range is
## dashed to (stopping Distance short) and cut for Damage + Stun, their strokes set to Strokes. Out of range:
## only the block.
## Ink Lunge (DirectionalDash + PassEnemies + Recast): every enemy within Reach of the path is cut once as he
## passes (Damage + a stroke). The generic Recast snaps him back to where he started (AbilityService).
## Seal (SelfBuff + Seal): the enemy nearest the cursor within Range takes DamagePerStroke x strokes, strokes
## consumed; at MAX_STROKES also Stun. No target / no strokes: nothing, Refund of the cooldown returned.
## Final Calligraphy (SelfBuff + Final, after its cast): up to Max enemies within Range, nearest first; he is
## invulnerable and locked (Dashing) while he flickers to each (Flicker s apiece) and for the Freeze beat, then
## every cut lands at once (Damage; MAX_STROKES -> sealed too). He stays where he cast it (no relocation).
## Ink Step (TargetedDash + InkPool): a pool of Radius at the start point for Duration; enemies inside are
## Slowed (Multiplier) while in it and for Linger after.
##
## Events: InkStroke, Riposte, Sealed, SealFizzled, FinalStarted, FinalFlicker, FinalCompleted, FinalFizzled,
## InkPool, InkPoolEnded (plus the generic Dash / CounterStarted / Countered / StatusApplied).

const MAX_STROKES := 3
const STROKE_LIFE := 4.0
const POOL_TICK := 0.1

var server
var _strokes: Dictionary = {} # target cid -> {Count, Until, By}
var _pools: Dictionary = {} # id -> {Id, Caster, Position, Radius, Until, Multiplier, Linger, Definition}
var _next_pool := 0
var _finals: Dictionary = {} # caster cid -> true while flickering (tests, bots)


func _init(owner_server) -> void:
	server = owner_server
	server.combat.died_listeners.append(_on_died)
	var tick := func():
		_tick_pools()
		return true
	server.sched.every(POOL_TICK, tick, POOL_TICK)


func _combat() -> CombatService:
	return server.combat


static func _now() -> float:
	return Sched.clock()


func _floor(v: Vector3) -> Vector3:
	return Vector3(v.x, Config.ARENA.FloorY, v.z)


func _enemy(caster, c) -> bool:
	return is_instance_valid(c) and c.alive and c != caster and c.get_attr("Objective", false) != true \
		and _combat().can_affect(caster, c, "Enemies") and not server.state.has(c, "Burrowed")


# ------------------------------------------------------------------ strokes

## The target's live ink strokes (0..3).
func strokes(target) -> int:
	if not is_instance_valid(target):
		return 0
	var entry = _strokes.get(target.cid)
	if entry == null or _now() > entry.Until:
		return 0
	return int(entry.Count)


func _publish(target, count: int, by) -> void:
	if not is_instance_valid(target):
		return
	target.set_attr("InkStrokes", count if count > 0 else null)
	target.set_attr("InkStrokesBy", (by.cid if is_instance_valid(by) else 0) if count > 0 else null)
	Net.event("InkStroke", {"Target": target.cid, "Source": by.cid if is_instance_valid(by) else 0, "Count": count, "Life": STROKE_LIFE})


## Sets the target's strokes to `count` (clamped), refreshing their life; 0 clears them.
func set_strokes(target, count: int, by) -> void:
	if not is_instance_valid(target):
		return
	count = clampi(count, 0, MAX_STROKES)
	if count <= 0:
		if _strokes.erase(target.cid):
			_publish(target, 0, by)
		return
	var entry := {"Count": count, "Until": _now() + STROKE_LIFE, "By": by}
	_strokes[target.cid] = entry
	_publish(target, count, by)
	server.sched.delay(STROKE_LIFE + 0.02, func():
		if is_same(_strokes.get(target.cid), entry):
			_strokes.erase(target.cid)
			_publish(target, 0, by))


## One more stroke (a Brushstroke hit, an Ink Lunge cut). Only on a living, affectable enemy.
func add_stroke(caster, target) -> void:
	if not _enemy(caster, target):
		return
	set_strokes(target, strokes(target) + 1, caster)


func _on_died(c, _killer) -> void:
	if is_instance_valid(c) and _strokes.has(c.cid):
		_strokes.erase(c.cid)
		_publish(c, 0, null)
	if is_instance_valid(c):
		_finals.erase(c.cid)


# ------------------------------------------------------------------ Riposte

## The counter's reaction: dash to an attacker in range and cut them; else only the block (CounterService).
func riposte(c: Combatant, attacker: Combatant, definition: Dictionary, settings: Dictionary) -> void:
	if not is_instance_valid(c) or not is_instance_valid(attacker):
		return
	var combat := _combat()
	var from := c.global_position
	var offset := Geo.flat(attacker.global_position - from)
	var gap := offset.length()
	var in_range: bool = gap <= float(settings.Range) + Config.COMBAT.HitboxRadius * 0.5 and combat.is_alive(attacker)
	var to := from
	if in_range:
		var direction := offset.normalized() if gap > 0.05 else c.facing()
		var run: float = gap - float(settings.Distance)
		if run > 0.3:
			to = ArenaQuery.resolve_sweep(from, direction, run, Config.COMBAT.CharacterRadius)
			server.validation.grant_displacement(c, run + 3.0, 1.0)
			server.validation.teleport(c, to, direction)
		else:
			c.set_facing(direction)
	Net.event("Riposte", {"Caster": c.cid, "Target": attacker.cid, "AbilityId": definition.Id, "From": from, "To": to, "InRange": in_range})
	if not in_range:
		return
	combat.apply_damage(attacker, float(settings.Damage), c, definition.Id, definition.DamageType)
	if combat.is_alive(attacker):
		combat.apply_status(c, attacker, "Stunned", float(settings.Stun))
		if not server.state.has(attacker, "Invulnerable"):
			set_strokes(attacker, int(settings.get("Strokes", MAX_STROKES)), c)


# ------------------------------------------------------------------ Ink Lunge

## Each enemy within Reach of the lunge path is cut once as he passes it: Damage + a stroke (melee: counterable).
func lunge(context: Dictionary, origin: Vector3, destination: Vector3, duration: float) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var passing: Dictionary = definition.PassEnemies
	var combat := _combat()
	var path := Geo.flat(destination - origin)
	var length := path.length()
	var direction: Vector3 = path / length if length > 0.01 else context.Direction
	var reach: float = float(passing.Reach) + Config.COMBAT.HitboxRadius * 0.5
	var rewind: float = context.get("Rewind", 0.0)
	for c in combat.combatants():
		if not _enemy(caster, c):
			continue
		var seen: Vector3 = server.lag.position_at(c, rewind) if rewind > 0.0 else c.global_position
		var offset := Geo.flat(seen - origin)
		var along := offset.dot(direction)
		if along < -1.0 or along > length + 1.0:
			continue
		var clamped := clampf(along, 0.0, length)
		if (offset - direction * clamped).length() > reach:
			continue
		var victim: Combatant = c
		var at: float = float(definition.Dash.Startup) + duration * (clamped / maxf(length, 0.01))
		server.sched.delay(at, func():
			if not combat.is_alive(victim) or not combat.is_alive(caster):
				return
			if server.abilities.handlers._hit(context, victim, float(passing.Damage), CombatTypes.MELEE):
				return # countered (the handler's InkStroke already painted otherwise)
			Net.event("LungeCut", {"Caster": caster.cid, "Target": victim.cid, "AbilityId": definition.Id}))


# ------------------------------------------------------------------ Seal

## The enemy nearest `aim` within `range_` studs of the caster (hitbox edge), or null.
func seal_target(caster: Combatant, aim: Vector3, range_: float):
	var best = null
	var best_d := INF
	var reach: float = range_ + Config.COMBAT.HitboxRadius * 0.5
	for c in _combat().combatants():
		if not _enemy(caster, c):
			continue
		if Geo.flat(c.global_position - caster.global_position).length() > reach:
			continue
		var d := Geo.flat(c.global_position - aim).length()
		if d < best_d:
			best = c
			best_d = d
	return best


func seal(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Seal
	var target = seal_target(caster, context.get("AimPoint", caster.global_position), float(settings.Range))
	var count := strokes(target) if target != null else 0
	if target == null or count <= 0:
		# nothing to seal: half the cooldown back
		var slot: String = context.get("Slot", "E")
		if slot != "Forced":
			server.cooldowns.start(caster, slot, float(definition.Cooldown) * (1.0 - float(settings.get("Refund", 0.5))), context.get("Peer", 0))
		Net.event("SealFizzled", {"Caster": caster.cid, "AbilityId": definition.Id, "Target": target.cid if target != null else 0,
			"Position": target.global_position if target != null else context.get("AimPoint", caster.global_position)})
		return
	_stamp(caster, target, count, definition, float(settings.DamagePerStroke) * count, float(settings.Stun), "Sealed")


## A seal landing on `target` carrying `count` strokes: `damage`, strokes consumed, stunned at MAX_STROKES.
func _stamp(caster: Combatant, target: Combatant, count: int, definition: Dictionary, damage: float, stun: float, kind: String) -> void:
	var combat := _combat()
	set_strokes(target, 0, caster)
	if damage > 0.0:
		combat.apply_damage(target, damage, caster, definition.Id, definition.DamageType)
	var stunned := false
	if count >= MAX_STROKES and combat.is_alive(target):
		stunned = combat.apply_status(caster, target, "Stunned", stun)
	Net.event(kind, {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "Strokes": count,
		"Damage": damage, "Stunned": stunned, "Duration": stun if stunned else 0.0, "Position": target.global_position})


# ------------------------------------------------------------------ Final Calligraphy

func finals_active(caster) -> bool:
	return is_instance_valid(caster) and _finals.has(caster.cid)


## Up to Max enemies within Range of `centre`, nearest first.
func final_targets(caster: Combatant, settings: Dictionary, centre: Vector3) -> Array:
	var near := []
	var reach: float = float(settings.Range) + Config.COMBAT.HitboxRadius * 0.5
	for c in _combat().combatants():
		if _enemy(caster, c):
			var d := Geo.flat(c.global_position - centre).length()
			if d <= reach:
				near.append([d, c])
	near.sort_custom(func(a, b): return a[0] < b[0])
	var out := []
	for pair in near.slice(0, int(settings.Max)):
		out.append(pair[1])
	return out


func final(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Final
	var combat := _combat()
	var origin := _floor(caster.global_position)
	var targets := final_targets(caster, settings, origin)
	if targets.is_empty():
		var slot: String = context.get("Slot", "R")
		if slot != "Forced":
			server.cooldowns.reset(caster, slot, context.get("Peer", 0))
		Net.event("FinalFizzled", {"Caster": caster.cid, "AbilityId": definition.Id})
		return
	var flicker: float = float(settings.Flicker)
	var total: float = flicker * targets.size() + float(settings.Freeze)
	combat.apply_status(null, caster, "Invulnerable", total + 0.05)
	server.state.apply(caster, "Dashing", total + 0.05)
	_finals[caster.cid] = true
	var ids := []
	var spots := []
	for t in targets:
		ids.append(t.cid)
		spots.append(t.global_position)
	Net.event("FinalStarted", {"Caster": caster.cid, "AbilityId": definition.Id, "Origin": origin, "Targets": ids,
		"Positions": spots, "Flicker": flicker, "Freeze": float(settings.Freeze)})
	for i in range(targets.size()):
		var victim: Combatant = targets[i]
		var index := i
		server.sched.delay(flicker * i, func():
			if combat.is_alive(caster) and is_instance_valid(victim):
				Net.event("FinalFlicker", {"Caster": caster.cid, "Target": victim.cid, "Index": index, "Position": victim.global_position,
					"From": origin if index == 0 else (targets[index - 1].global_position if is_instance_valid(targets[index - 1]) else origin)}))
	server.sched.delay(total, func():
		_finals.erase(caster.cid)
		if not combat.is_alive(caster):
			return
		var hits := []
		var sealed := []
		for victim in targets:
			if not combat.is_alive(victim) or server.state.has(victim, "Burrowed"):
				continue
			var count := strokes(victim)
			hits.append(victim.cid)
			if count >= MAX_STROKES:
				sealed.append(victim.cid)
				combat.apply_damage(victim, float(settings.Damage), caster, definition.Id, definition.DamageType)
				if combat.is_alive(victim):
					_stamp(caster, victim, count, definition, 0.0, float(settings.Stun), "Sealed")
			else:
				combat.apply_damage(victim, float(settings.Damage), caster, definition.Id, definition.DamageType)
		Net.event("FinalCompleted", {"Caster": caster.cid, "AbilityId": definition.Id, "Origin": origin, "Hits": hits, "Sealed": sealed}))


# ------------------------------------------------------------------ Ink Step

func pool(context: Dictionary, origin: Vector3) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.InkPool
	_next_pool += 1
	var id := _next_pool
	var entry := {"Id": id, "Caster": caster, "Position": _floor(origin), "Radius": float(settings.Radius),
		"Until": _now() + float(settings.Duration), "Multiplier": float(settings.Multiplier), "Linger": float(settings.Linger),
		"Definition": definition, "Slowed": {}}
	_pools[id] = entry
	Net.event("InkPool", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": entry.Position,
		"Radius": entry.Radius, "Duration": float(settings.Duration)})
	server.sched.delay(float(settings.Duration), func():
		if _pools.erase(id):
			Net.event("InkPoolEnded", {"Id": id, "Caster": caster.cid}))


## The live pools: [{Id, Position, Radius, Until}] (bots, tests).
func pools() -> Array:
	return _pools.values()


func _tick_pools() -> void:
	if _pools.is_empty():
		return
	var now := _now()
	var combat := _combat()
	for entry in _pools.values():
		var caster = entry.Caster
		if not is_instance_valid(caster):
			continue
		var reach: float = entry.Radius + Config.COMBAT.HitboxRadius * 0.5
		for c in combat.combatants():
			if not _enemy(caster, c) or Geo.flat(c.global_position - entry.Position).length() > reach:
				continue
			# the slow runs while they wade and Linger after; re-applied before it lapses (a few events a second)
			var until: float = float(entry.Slowed.get(c.cid, 0.0))
			if until - now > 0.25:
				continue
			var duration: float = entry.Linger + POOL_TICK * 3.0
			if combat.apply_status(caster, c, "Slowed", duration):
				server.state.begin_slow(c, duration, entry.Multiplier)
				entry.Slowed[c.cid] = now + duration
