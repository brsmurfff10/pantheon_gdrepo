class_name AriadneService
extends RefCounted
## Ariadne, the Threadspinner: the parts of her kit no generic handler covers (AbilityHandlers routes to these).
##
## Needle (DirectionalProjectile + Mark): generic; the third stack stitches (Slowed, Multiplier 0.7 for 1s).
## Spindle (GroundArea + Spindle): a spindle lobbed to the target point (FlightTime) plants for Duration; at most
## Max per caster (a new one replaces the oldest). Spindles within Link studs (in sight) string a thread
## (AriadneLogic.threads). An enemy whose path crosses a thread takes Damage and is slowed (SlowMultiplier for
## SlowDuration), at most once per Rehit seconds per thread per enemy. Replicated as the caster attr "Spindles"
## ([[id, x, z], ...], oldest first), so every peer derives the same threads, and seen by everyone.
## Snap (SelfBuff + Snap): every thread snaps; enemies within Reach (+ half a hitbox) of one take Damage and are
## Rooted for RootDuration; the spindles are consumed. No spindles: the cooldown is returned and nothing happens.
## Reel (DirectionalProjectile + Reel): the hook latches onto the first enemy hit; after Delay they are pulled
## Distance studs toward her (ForcedMovement, credited to her), unless MaxDistance away by then or immune.
## Labyrinth (SelfBuff + Labyrinth): a ring of Radius round where she stands for Duration; an enemy crossing its
## line (in or out) takes Damage and is Rooted for RootDuration, once per enemy per Labyrinth.
## Silk Swing (DirectionalDash + Dash.Swing): AriadneLogic.swing picks the destination (handlers + DashCtl).
##
## Events: SpindleThrown / SpindlePlanted / SpindleRemoved, ThreadCrossed, Snapped / SnapFizzled, ReelHooked /
## ReelPulled / ReelBroken, LabyrinthRaised / LabyrinthCaught / LabyrinthEnded, SwingAnchored.

const TICK := 0.05

var server
var _spindles: Dictionary = {} # caster cid -> {Caster, List: [{Id, Position, Until}], Definition}
var _next_id := 0
var _crossed: Dictionary = {} # "threadkey/cid" -> time of the last hit
var _last: Dictionary = {} # cid -> planar position at the last tick (crossing tests)
var _relocated: Dictionary = {} # cid -> until (Sched.clock()): just relocated by the server (no crossing tests)
const RELOCATE_GRACE := 0.4
var _reels: Dictionary = {} # caster cid -> {Caster, Target}
var _labyrinths: Dictionary = {} # id -> {Id, Caster, Center, Radius, Until, Hit, Definition}
var _next_labyrinth := 0


func _init(owner_server) -> void:
	server = owner_server
	server.combat.died_listeners.append(_on_died)
	var tick := func():
		_tick()
		return true
	server.sched.every(TICK, tick, TICK)


func _combat() -> CombatService:
	return server.combat


static func _now() -> float:
	return Sched.clock()


func _floor(v: Vector3) -> Vector3:
	return Vector3(v.x, Config.ARENA.FloorY, v.z)


## An enemy her threads and rings can catch (not underground, not the orb).
func _catchable(caster, c) -> bool:
	return c.alive and c.get_attr("Objective", false) != true and _combat().can_affect(caster, c, "Enemies") \
		and not server.state.has(c, "Burrowed")


## Her Slowed with its own strength (StateService.begin_slow): only if the status landed (immunity).
func _slow(caster, target, duration: float, multiplier: float) -> void:
	if _combat().apply_status(caster, target, "Slowed", duration):
		server.state.begin_slow(target, duration, multiplier)


# ------------------------------------------------------------------ spindles

func _entry(caster: Combatant) -> Dictionary:
	var entry = _spindles.get(caster.cid)
	if entry == null:
		entry = {"Caster": caster, "List": [], "Definition": Defs.ability("Spindle")}
		_spindles[caster.cid] = entry
	return entry


func _publish(caster) -> void:
	if not is_instance_valid(caster):
		return
	var entry = _spindles.get(caster.cid)
	var out := []
	if entry != null:
		for s in entry.List:
			out.append([s.Id, s.Position.x, s.Position.z])
	caster.set_attr("Spindles", out if not out.is_empty() else null)


## The caster's live spindles: [{Id, Position, Until}] (bots, tests).
func spindles(caster) -> Array:
	var entry = _spindles.get(caster.cid) if is_instance_valid(caster) else null
	return entry.List.duplicate() if entry != null else []


## The threads strung between the caster's spindles (AriadneLogic.threads).
func threads_of(caster) -> Array:
	var entry = _spindles.get(caster.cid) if is_instance_valid(caster) else null
	if entry == null:
		return []
	var list := []
	for s in entry.List:
		list.append({"Id": s.Id, "Position": s.Position})
	return AriadneLogic.threads(list, float(entry.Definition.Spindle.Link))


func plant(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Spindle
	var at := _floor(context.TargetPoint)
	_next_id += 1
	var id := _next_id
	var flight: float = settings.FlightTime
	Net.event("SpindleThrown", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "From": caster.global_position,
		"Position": at, "FlightTime": flight})
	server.sched.delay(flight, func():
		if not _combat().is_alive(caster):
			return
		var entry := _entry(caster)
		entry.Definition = definition
		while entry.List.size() >= int(settings.Max):
			_remove(caster, entry.List[0], "Replaced", false)
		var spindle := {"Id": id, "Position": at, "Until": _now() + float(settings.Duration)}
		entry.List.append(spindle)
		_publish(caster)
		Net.event("SpindlePlanted", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": at, "Duration": settings.Duration})
		server.sched.delay(settings.Duration, func():
			if entry.List.has(spindle):
				_remove(caster, spindle, "Expired")))


func _remove(caster, spindle: Dictionary, reason: String, publish := true) -> void:
	var entry = _spindles.get(CombatService.cid_of(caster))
	if entry == null or not entry.List.has(spindle):
		return
	entry.List.erase(spindle)
	if publish:
		_publish(caster)
	Net.event("SpindleRemoved", {"Id": spindle.Id, "Caster": CombatService.cid_of(caster), "Position": spindle.Position, "Reason": reason})


func _clear_spindles(caster, reason: String) -> void:
	var entry = _spindles.get(CombatService.cid_of(caster)) if is_instance_valid(caster) else null
	if entry == null:
		return
	for s in entry.List.duplicate():
		_remove(caster, s, reason, false)
	_publish(caster)


# ------------------------------------------------------------------ Snap

func snap(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Snap
	var entry = _spindles.get(caster.cid)
	if entry == null or entry.List.is_empty():
		server.cooldowns.reset(caster, context.Slot, context.Peer)
		Net.event("SnapFizzled", {"Caster": caster.cid, "AbilityId": definition.Id})
		return
	var threads := threads_of(caster)
	var combat := _combat()
	var reach: float = float(settings.Reach) + Config.COMBAT.HitboxRadius * 0.5
	var hits := []
	var where := {}
	for c in combat.combatants():
		if not _catchable(caster, c):
			continue
		for t in threads:
			if AriadneLogic.distance_to_segment(c.global_position, t.PA, t.PB) <= reach:
				hits.append(c)
				where[c.cid] = t.Key
				break
	var lines := []
	for t in threads:
		lines.append([t.A, t.PA.x, t.PA.z, t.B, t.PB.x, t.PB.z])
	var posts := []
	for s in entry.List:
		posts.append([s.Id, s.Position.x, s.Position.z])
	for c in hits:
		combat.apply_damage(c, definition.Damage, caster, definition.Id, definition.DamageType)
		combat.apply_status(caster, c, "Rooted", settings.RootDuration)
	Net.event("Snapped", {"Caster": caster.cid, "AbilityId": definition.Id, "Threads": lines, "Spindles": posts,
		"Hits": _cids(hits), "On": where, "RootDuration": settings.RootDuration})
	_clear_spindles(caster, "Snapped")


static func _cids(list: Array) -> Array:
	var out := []
	for c in list:
		if is_instance_valid(c):
			out.append(c.cid)
	return out


# ------------------------------------------------------------------ Reel

## The hook struck `target` (AbilityHandlers' projectile end): after Delay it reels them in.
func reel_hooked(context: Dictionary, target: Combatant) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Reel
	var entry := {"Caster": caster, "Target": target}
	_reels[caster.cid] = entry
	Net.event("ReelHooked", {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "Delay": settings.Delay})
	server.sched.delay(settings.Delay, func():
		if not is_same(_reels.get(caster.cid), entry):
			return
		_reels.erase(caster.cid)
		var combat := _combat()
		if not combat.is_alive(caster) or not combat.is_alive(target):
			_broken(caster, target, "Died")
			return
		var offset := Geo.flat(caster.global_position - target.global_position)
		if offset.length() > float(settings.MaxDistance):
			_broken(caster, target, "Range")
			return
		if server.state.has(target, "Invulnerable") or server.state.has(target, "Burrowed"):
			Net.event("Immune", {"Target": target.cid})
			_broken(caster, target, "Immune")
			return
		var room: float = offset.length() - (Config.COMBAT.HitboxRadius + Config.COMBAT.CharacterRadius)
		var travel := minf(float(settings.Distance), room)
		if travel < 0.3:
			_broken(caster, target, "Close")
			return
		var from := target.global_position
		server.forced.push(target, offset.normalized(), travel, settings.PullDuration, caster)
		Net.event("ReelPulled", {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "From": from,
			"Direction": offset.normalized(), "Distance": travel, "Duration": settings.PullDuration}))


func _broken(caster, target, reason: String) -> void:
	Net.event("ReelBroken", {"Caster": CombatService.cid_of(caster), "Target": CombatService.cid_of(target), "Reason": reason})


## The enemy her hook holds now, or null (bots, tests).
func reeling(caster) -> Combatant:
	var entry = _reels.get(caster.cid) if is_instance_valid(caster) else null
	return entry.Target if entry != null and is_instance_valid(entry.Target) else null


# ------------------------------------------------------------------ Labyrinth

func labyrinth(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Labyrinth
	_next_labyrinth += 1
	var ring := {"Id": _next_labyrinth, "Caster": caster, "Center": _floor(caster.global_position), "Radius": float(settings.Radius),
		"Until": _now() + float(settings.Duration), "Hit": {}, "Definition": definition}
	_labyrinths[ring.Id] = ring
	Net.event("LabyrinthRaised", {"Id": ring.Id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": ring.Center,
		"Radius": ring.Radius, "Duration": settings.Duration})


func _end_labyrinth(ring: Dictionary, reason: String) -> void:
	if not _labyrinths.has(ring.Id):
		return
	_labyrinths.erase(ring.Id)
	Net.event("LabyrinthEnded", {"Id": ring.Id, "Caster": CombatService.cid_of(ring.Caster), "Reason": reason})


## Her live rings: [{Id, Center, Radius, Until}] (bots, tests).
func labyrinths_of(caster) -> Array:
	return _labyrinths.values().filter(func(r): return is_same(r.Caster, caster))


# ------------------------------------------------------------------ the crossing tests

func _tick() -> void:
	var combat := _combat()
	var now := _now()
	var everyone := combat.combatants()
	# spindles of casters gone from the world fall
	for cid in _spindles.keys():
		var entry: Dictionary = _spindles[cid]
		if not is_instance_valid(entry.Caster) or entry.Caster.removed:
			for s in entry.List:
				Net.event("SpindleRemoved", {"Id": s.Id, "Caster": cid, "Position": s.Position, "Reason": "Gone"})
			_spindles.erase(cid)
	for id in _labyrinths.keys():
		var ring: Dictionary = _labyrinths[id]
		if now >= ring.Until or not combat.is_alive(ring.Caster):
			_end_labyrinth(ring, "Expired" if now >= ring.Until else "Died")
	if not _spindles.is_empty() or not _labyrinths.is_empty():
		for c in everyone:
			var before = _last.get(c.cid)
			if before == null or now < float(_relocated.get(c.cid, -1.0)):
				continue
			var p := _floor(c.global_position)
			if Geo.flat(p - before).length() < 0.01:
				continue
			for cid in _spindles:
				var entry: Dictionary = _spindles[cid]
				var caster = entry.Caster
				if not combat.is_alive(caster) or not _catchable(caster, c):
					continue
				for t in threads_of(caster):
					var at = AriadneLogic.path_crosses(before, p, t.PA, t.PB)
					if at == null:
						continue
					var key: String = "%s/%d" % [t.Key, c.cid]
					if now - float(_crossed.get(key, -INF)) < float(entry.Definition.Spindle.Rehit) - 1e-3:
						continue
					_crossed[key] = now
					_thread_hit(caster, c, t, at, entry.Definition)
			for id in _labyrinths:
				var ring: Dictionary = _labyrinths[id]
				if ring.Hit.has(c.cid) or not _catchable(ring.Caster, c):
					continue
				var was: bool = Geo.flat(before - ring.Center).length() <= ring.Radius
				var is_in: bool = Geo.flat(p - ring.Center).length() <= ring.Radius
				if was != is_in:
					ring.Hit[c.cid] = true
					_labyrinth_hit(ring, c, before, p, is_in)
	_last.clear()
	for c in everyone:
		if is_instance_valid(c):
			_last[c.cid] = _floor(c.global_position)


## A server relocation (Lyra's Waltz swap): the jump is not a path, so it crosses no thread or ring line.
## For a joined player the owner's last reports from before the Teleport may still arrive, so the crossing tests skip
## them for RELOCATE_GRACE seconds.
func relocated(c) -> void:
	if is_instance_valid(c):
		_last[c.cid] = _floor(c.global_position)
		_relocated[c.cid] = _now() + RELOCATE_GRACE


func _thread_hit(caster: Combatant, c: Combatant, thread: Dictionary, at: Vector3, definition: Dictionary) -> void:
	var settings: Dictionary = definition.Spindle
	var combat := _combat()
	combat.apply_damage(c, definition.Damage, caster, definition.Id, definition.DamageType)
	if combat.is_alive(c):
		_slow(caster, c, float(settings.SlowDuration), float(settings.SlowMultiplier))
	Net.event("ThreadCrossed", {"Caster": caster.cid, "Target": c.cid, "AbilityId": definition.Id, "A": thread.A, "B": thread.B,
		"Position": at, "Direction": Geo.flat_unit(c.global_position - at, Vector3(1, 0, 0)), "SlowDuration": settings.SlowDuration})


func _labyrinth_hit(ring: Dictionary, c: Combatant, before: Vector3, after: Vector3, inward: bool) -> void:
	var definition: Dictionary = ring.Definition
	var settings: Dictionary = definition.Labyrinth
	var combat := _combat()
	var caster = ring.Caster
	combat.apply_damage(c, definition.Damage, caster, definition.Id, definition.DamageType)
	if combat.is_alive(c):
		combat.apply_status(caster, c, "Rooted", settings.RootDuration)
	# where the path met the ring line
	var mid := Geo.flat(before.lerp(after, 0.5) - ring.Center)
	var on_line: Vector3 = ring.Center + (mid.normalized() if mid.length() > 0.01 else Vector3(1, 0, 0)) * ring.Radius
	Net.event("LabyrinthCaught", {"Id": ring.Id, "Caster": CombatService.cid_of(caster), "Target": c.cid, "AbilityId": definition.Id,
		"Position": on_line, "Inward": inward, "RootDuration": settings.RootDuration})


func _on_died(c: Combatant, _killer) -> void:
	_clear_spindles(c, "Died")
	_reels.erase(c.cid)
	for id in _labyrinths.keys():
		if is_same(_labyrinths[id].Caster, c):
			_end_labyrinth(_labyrinths[id], "Died")


## Silk Swing (AbilityHandlers.execute_dash): the destination, announcing the anchor it zips to.
func swing(context: Dictionary, origin: Vector3) -> Vector3:
	var caster: Combatant = context.Caster
	var resolved := AriadneLogic.swing(caster, context.Definition, origin, context.Direction, context.AimPoint)
	Net.event("SwingAnchored", {"Caster": caster.cid, "AbilityId": context.Definition.Id, "From": origin,
		"To": resolved.Destination, "Anchor": resolved.Anchor, "SpindleId": resolved.SpindleId})
	return resolved.Destination
