class_name SkadiService
extends RefCounted
## Skadi, the Frostcaller (ranged artillery): the parts of her kit no generic handler covers (AbilityHandlers routes
## here). Settings: abilities.json (FrostJavelin.Javelin, GlacialShard.GlacialShard, FrostSentinel.Sentinel,
## AvalancheStep.Avalanche, Fimbulwinter.Blizzard, Glide.Glide) and champions.json Skadi.Passive (Chill, Ice).
##
## CHILL: every hit of an ability with "Chill": n adds n stacks (max Chill.Max), lasting Chill.Duration and refreshed by
##   each new stack. At Max the target is FROZEN for Chill.Freeze s (status Frozen -- a disable on the scoreboard --
##   with a plain Stunned underneath that does the locking) and then cannot be chilled for Chill.Immune s.
##   Replicated as attrs Chill (stacks) / ChillImmune (until, Net.now()) + events Chill {Target, Source, Stacks} and
##   Frozen {Target, Source, Duration}.
## ICE: areas replicate as her attr IceAreas (SkadiLogic). Enemies on it slide (SkadiLogic.ground_velocity, in
##   Combatant); she moves Ice.SelfSpeed faster on her own (the ground multiplier, set every TICK).
## Frost Javelin (LMB): hold to charge. The client sends ChargeStart [slot] on the press (attr Charging = start
##   time; she moves at Javelin.ChargeMoveMultiplier) and the AbilityRequest on the release: charge = held /
##   ChargeTime (0..1) scales damage Damage -> ChargedDamage, range Projectile.Range -> ChargedRange and speed; full
##   charge pierces. A primed javelin (Avalanche Step) is fully charged at once. Projectile Style "Javelin<charge>".
## Glacial Shard (RMB): lobbed to the target point (FlightTime); 10 + Chill in Area.Radius, then an ice patch.
## Frost Sentinel (Q): an ice owl -- a combatant on her team (ChampionId SkadiOwl, attr Summon / SummonOwner, never a
##   round fighter: MatchService counts participants only) with Sentinel.Health HP; every Interval it pecks the nearest
##   enemy within Reach it can see (Damage + Chill, credited to Skadi). It shatters when killed, when its Duration runs
##   out, or when she dies / leaves.
## Avalanche Step (E): DirectionalDash with Dash.Away (directly away from the cursor) + an ice trail; her next Frost
##   Javelin within PrimeWindow is fully charged (attr JavelinPrimed = until).
## Fimbulwinter (R): a rooted, interruptible CastTime channel, then a blizzard at the target: every Tick enemies
##   inside take DamagePerTick + ChillPerTick; the area is ice while it lasts.
## Glide (Space): DirectionalDash; from ice (SkadiLogic.dash_definition) it goes Glide.IceDistance and the cooldown is
##   refreshed once: one free re-glide within RefreshWindow (unused, the rest of the cooldown resumes).
##
## Events: Chill, Frozen, ChargeStarted, ChargeEnded, ShardThrown, ShardLanded, SentinelSummoned, SentinelPeck,
## SentinelEnded, IceTrail, BlizzardStarted, BlizzardTick, BlizzardEnded, GlideRefresh, JavelinPrimed.

const TICK := 0.1

var server
var _chill: Dictionary = {} # target cid -> {Stacks, Until, Source}
var _immune: Dictionary = {} # target cid -> until (Sched.clock())
var _charges: Dictionary = {} # caster cid -> {Start, Slot}
var _primed: Dictionary = {} # caster cid -> until (Sched.clock())
var _ice: Dictionary = {} # caster cid -> [[x, z, r, ends (Net.now())]]
var _owls: Dictionary = {} # owl cid -> {Owl, Caster, Until, NextPeck, Settings, Definition}
var _glides: Dictionary = {} # caster cid -> {FreeUntil, Slot, Peer, Token}
var _next_id := 0
var peck_log: Array = [] # tests: [owl cid, target cid]


func _init(owner_server) -> void:
	server = owner_server
	server.combat.died_listeners.append(_on_died)
	var tick := func():
		_tick()
		return true
	server.sched.every(TICK, tick, TICK)


func _combat() -> CombatService:
	return server.combat


func _state() -> StateService:
	return server.state


static func _now() -> float:
	return Sched.clock()


func _new_id() -> int:
	_next_id += 1
	return _next_id


func _floor(v: Vector3) -> Vector3:
	return Vector3(v.x, Config.ARENA.FloorY, v.z)


func passive() -> Dictionary:
	return Defs.champion("Skadi").get("Passive", {})


func _chill_settings() -> Dictionary:
	return passive().get("Chill", {"Max": 3, "Duration": 3.0, "Freeze": 1.0, "Immune": 4.0})


func _enemy(caster, c) -> bool:
	return is_instance_valid(c) and c.alive and c != caster and c.get_attr("Objective", false) != true \
		and _combat().can_affect(caster, c, "Enemies") and not _state().has(c, "Burrowed")


# ------------------------------------------------------------------ Chill / Frozen

func chill_stacks(c) -> int:
	if not is_instance_valid(c):
		return 0
	var e = _chill.get(c.cid)
	return int(e.Stacks) if e != null and _now() < float(e.Until) else 0


func chill_immune(c) -> bool:
	return is_instance_valid(c) and _now() < float(_immune.get(c.cid, 0.0))


func _set_stacks(c, stacks: int, source) -> void:
	c.set_attr("Chill", stacks if stacks > 0 else null)
	Net.event("Chill", {"Target": c.cid, "Source": CombatService.cid_of(source), "Stacks": stacks})


## Adds `n` Chill stacks from `source` to `target` (a hit landed). Returns the stacks it has now (0 once frozen).
func add_chill(source, target, n := 1) -> int:
	if not _combat().is_alive(target) or target.get_attr("Objective", false) == true or target.get_attr("Summon", false) == true:
		return 0
	if chill_immune(target) or _state().has(target, "Frozen") or _state().has(target, "Invulnerable") or _state().has(target, "Unstoppable"):
		return 0
	var s := _chill_settings()
	var entry = _chill.get(target.cid)
	var stacks: int = (int(entry.Stacks) if entry != null and _now() < float(entry.Until) else 0) + n
	stacks = mini(stacks, int(s.Max))
	_chill[target.cid] = {"Stacks": stacks, "Until": _now() + float(s.Duration), "Source": source}
	_set_stacks(target, stacks, source)
	if stacks >= int(s.Max):
		freeze(source, target)
		return 0
	return stacks


## FROZEN: Chill.Freeze s of Frozen (with a plain Stunned underneath), then Chill.Immune s of ChillImmune.
func freeze(source, target) -> bool:
	var s := _chill_settings()
	_chill.erase(target.cid)
	_set_stacks(target, 0, source)
	var duration := float(s.Freeze)
	if not _combat().apply_status(source, target, "Frozen", duration):
		return false
	_state().apply(target, "Stunned", duration) # the lock (the scoreboard counts the Frozen)
	var until := _now() + duration + float(s.Immune)
	_immune[target.cid] = until
	target.set_attr("ChillImmune", Net.now() + duration + float(s.Immune))
	Net.event("Frozen", {"Target": target.cid, "Source": CombatService.cid_of(source), "Duration": duration, "Immune": float(s.Immune)})
	server.sched.delay(duration + float(s.Immune), func():
		if is_instance_valid(target) and float(_immune.get(target.cid, 0.0)) <= _now() + 0.01:
			_immune.erase(target.cid)
			target.set_attr("ChillImmune", null))
	return true


# ------------------------------------------------------------------ ice areas

func _add_ice(caster: Combatant, circles: Array, duration: float) -> void:
	var list: Array = _ice.get(caster.cid, [])
	var ends := Net.now() + duration
	for c in circles:
		list.append([snappedf(c[0], 0.01), snappedf(c[1], 0.01), float(c[2]), ends])
	_ice[caster.cid] = list
	caster.set_attr("IceAreas", list.duplicate(true))


func _prune_ice() -> void:
	var now := Net.now()
	for cid in _ice.keys():
		var list: Array = _ice[cid]
		var kept := list.filter(func(a): return float(a[3]) > now)
		if kept.size() != list.size():
			_ice[cid] = kept
			var c = server.world.get_combatant(cid)
			if c != null:
				c.set_attr("IceAreas", kept.duplicate(true) if not kept.is_empty() else null)
			if kept.is_empty():
				_ice.erase(cid)


# ------------------------------------------------------------------ the tick

func _tick() -> void:
	var now := _now()
	for cid in _chill.keys():
		var e: Dictionary = _chill[cid]
		if now >= float(e.Until):
			_chill.erase(cid)
			var c = server.world.get_combatant(cid)
			if c != null:
				_set_stacks(c, 0, e.Source)
	_prune_ice()
	var self_speed := float(passive().get("Ice", {}).get("SelfSpeed", SkadiLogic.SELF_SPEED))
	for c in _combat().combatants():
		if c.champion_id != "Skadi":
			continue
		var on: bool = c.alive and SkadiLogic.on_ice(c.global_position, c.cid)
		_state().set_ground_multiplier(c, self_speed if on else 1.0)
		# a charge breaks when she is locked
		if _charges.has(c.cid) and (not c.alive or _state().has(c, "Stunned") or _state().has(c, "Petrified") \
				or now - float(_charges[c.cid].Start) > float(_javelin_settings().get("MaxHold", 5.0))):
			end_charge(c, "Broken")
		if _primed.has(c.cid) and now >= float(_primed[c.cid]):
			_primed.erase(c.cid)
			c.set_attr("JavelinPrimed", null)
	for owl_cid in _owls.keys():
		_tick_owl(int(owl_cid), now)


func _on_died(c, _killer) -> void:
	if not is_instance_valid(c):
		return
	_chill.erase(c.cid)
	if c.get_attr("Chill") != null:
		c.set_attr("Chill", null)
	if _owls.has(c.cid):
		_end_owl(c.cid, "Killed")
	if c.champion_id == "Skadi":
		end_charge(c, "Died")
		_primed.erase(c.cid)
		c.set_attr("JavelinPrimed", null)
		for owl_cid in _owls.keys():
			if _owls[owl_cid].Caster == c:
				_end_owl(int(owl_cid), "OwnerDied")


# ------------------------------------------------------------------ Frost Javelin

func _javelin_settings() -> Dictionary:
	return Defs.ability("FrostJavelin").get("Javelin", {})


func charging(c) -> bool:
	return is_instance_valid(c) and _charges.has(c.cid)


## The charge (0..1) a release now would carry (1 while primed).
func charge_of(c) -> float:
	if not is_instance_valid(c):
		return 0.0
	if _now() < float(_primed.get(c.cid, 0.0)):
		return 1.0
	var e = _charges.get(c.cid)
	if e == null:
		return 0.0
	return clampf((_now() - float(e.Start)) / maxf(float(_javelin_settings().get("ChargeTime", 1.0)), 0.05), 0.0, 1.0)


## The press of a hold-to-charge slot (ChargeStart [slot]): starts charging if the slot could fire now.
func begin_charge(_peer: int, c: Combatant, slot) -> bool:
	if c == null or not c.alive or not (slot is String):
		return false
	var id = Defs.champion(c.champion_id).get("Abilities", {}).get(slot)
	var definition := Defs.ability(str(id)) if id != null else {}
	if not definition.has("Javelin") or _charges.has(c.cid):
		return false
	if not _state().can_use(c, slot, definition)[0] or not server.cooldowns.is_ready(c, slot, Config.COMBAT.CooldownTolerance):
		return false
	var j: Dictionary = definition.Javelin
	_charges[c.cid] = {"Start": _now(), "Slot": slot}
	c.set_attr("Charging", Net.now())
	_state().begin_encumber(c, float(j.get("MaxHold", 5.0)) + 0.5, float(j.get("ChargeMoveMultiplier", 0.6)))
	Net.event("ChargeStarted", {"Caster": c.cid, "AbilityId": definition.Id, "ChargeTime": float(j.get("ChargeTime", 1.0)),
		"Primed": _now() < float(_primed.get(c.cid, 0.0))})
	return true


func end_charge(c, reason := "Released") -> void:
	if not is_instance_valid(c) or not _charges.has(c.cid):
		return
	_charges.erase(c.cid)
	c.set_attr("Charging", null)
	_state().remove(c, "Encumbered")
	Net.event("ChargeEnded", {"Caster": c.cid, "Reason": reason})


func javelin(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var j: Dictionary = definition.Javelin
	var charge := charge_of(caster)
	var primed := _now() < float(_primed.get(caster.cid, 0.0))
	if primed:
		_primed.erase(caster.cid)
		caster.set_attr("JavelinPrimed", null)
	end_charge(caster, "Released")
	var p: Dictionary = definition.Projectile
	var damage: float = lerpf(float(definition.Damage), float(j.ChargedDamage), charge)
	var reach: float = lerpf(float(p.Range), float(j.ChargedRange), charge)
	var speed: float = lerpf(float(p.Speed), float(j.ChargedSpeed), charge)
	var pierce := charge >= 0.999
	var ctx := context.duplicate(false)
	var d := definition.duplicate(false)
	d.Damage = damage
	ctx.Definition = d
	var on_hit := func(target: Combatant, _position: Vector3) -> bool:
		return server.abilities.handlers._hit(ctx, target, damage, CombatTypes.PROJECTILE, {})
	server.projectiles.fire({
		"Owner": caster, "AbilityId": definition.Id, "Origin": caster.global_position, "Direction": context.Direction,
		"Speed": speed, "Radius": float(p.Radius) * (1.0 + 0.25 * charge), "Range": reach, "Pierce": pierce,
		"Affects": definition.Affects, "Style": "Javelin%.2f" % charge, "OnHit": on_hit,
	})


# ------------------------------------------------------------------ Glacial Shard

func shard(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.GlacialShard
	var centre: Vector3 = _floor(context.TargetPoint)
	var radius := float(definition.Area.Radius)
	var flight := float(s.FlightTime)
	var id := _new_id()
	Net.event("ShardThrown", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "From": caster.global_position,
		"Position": centre, "FlightTime": flight, "Radius": radius})
	server.bot_intel.mark(caster, centre, radius, flight + 0.1)
	server.sched.delay(flight, func():
		if not _combat().is_alive(caster):
			return
		var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
		var hits := []
		for c in _combat().combatants():
			if _enemy(caster, c) and Geo.flat(c.global_position - centre).length() <= reach:
				hits.append(c.cid)
				server.abilities.handlers._hit(context, c)
		var pr := float(s.get("PatchRadius", radius))
		var pd := float(s.get("PatchDuration", 4.0))
		_add_ice(caster, [[centre.x, centre.z, pr]], pd)
		Net.event("ShardLanded", {"Id": id, "Caster": caster.cid, "Position": centre, "Radius": radius, "PatchRadius": pr,
			"Duration": pd, "Hits": hits}))


# ------------------------------------------------------------------ Frost Sentinel (the ice owl)

func owls_of(caster) -> Array:
	var out := []
	for e in _owls.values():
		if e.Caster == caster and is_instance_valid(e.Owl):
			out.append(e.Owl)
	return out


func sentinel(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.Sentinel
	var at := _floor(context.TargetPoint)
	# one owl at a time: a new call replaces the old
	for owl in owls_of(caster):
		_end_owl(owl.cid, "Replaced")
	var owl: Combatant = server.spawn_combatant({
		"Name": "Frost Sentinel", "TeamId": caster.team, "ChampionId": "SkadiOwl", "Peer": 0, "Position": at,
		"Facing": caster.facing(),
	})
	_combat().register(owl, caster.team, "SkadiOwl", float(s.Health), false)
	owl.set_attr("Summon", true)
	owl.set_attr("SummonOwner", caster.cid)
	_state().set_base_move_speed(owl, 0.0)
	var arrive := float(s.get("FlightTime", 0.4))
	_owls[owl.cid] = {"Owl": owl, "Caster": caster, "Home": owl.global_position, "Until": _now() + float(s.Duration),
		"NextPeck": _now() + arrive + 0.2, "Settings": s, "Definition": definition}
	Net.event("SentinelSummoned", {"Cid": owl.cid, "Caster": caster.cid, "Position": owl.global_position,
		"Duration": float(s.Duration), "FlightTime": arrive})


func _tick_owl(owl_cid: int, now: float) -> void:
	var e: Dictionary = _owls[owl_cid]
	var owl = e.Owl
	var caster = e.Caster
	if not is_instance_valid(owl) or owl.removed:
		_owls.erase(owl_cid)
		return
	if not is_instance_valid(caster) or caster.removed or not caster.alive:
		_end_owl(owl_cid, "OwnerDied")
		return
	if now >= float(e.Until):
		_end_owl(owl_cid, "Expired")
		return
	# it never moves (pushes and pulls may try)
	if Geo.flat(owl.global_position - e.Home).length() > 0.05:
		owl.global_position = e.Home
	owl.forced_until = 0.0
	owl.dash_active = false
	if now < float(e.NextPeck) or not owl.alive:
		return
	var s: Dictionary = e.Settings
	var best = null
	var best_d := INF
	for c in _combat().combatants():
		if not _enemy(caster, c) or c.get_attr("Summon", false) == true or _state().has(c, "Invisible"):
			continue
		var d := Geo.flat(c.global_position - owl.global_position).length()
		if d > float(s.Reach) or d >= best_d:
			continue
		var h := Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight
		if ArenaQuery.is_blocked(Vector3(owl.global_position.x, h, owl.global_position.z), Vector3(c.global_position.x, h, c.global_position.z)):
			continue
		best = c
		best_d = d
	if best == null:
		e.NextPeck = now + 0.15
		return
	e.NextPeck = now + float(s.Interval)
	owl.set_facing(best.global_position - owl.global_position)
	peck_log.append([owl_cid, best.cid])
	Net.event("SentinelPeck", {"Cid": owl_cid, "Caster": caster.cid, "Target": best.cid, "From": owl.global_position,
		"Position": best.global_position})
	var definition: Dictionary = e.Definition
	_combat().apply_damage(best, float(definition.Damage), caster, definition.Id, definition.get("DamageType", "Magic"))
	if _combat().is_alive(best):
		add_chill(caster, best, int(definition.get("Chill", 1)))


func _end_owl(owl_cid: int, reason: String) -> void:
	var e = _owls.get(owl_cid)
	if e == null:
		return
	_owls.erase(owl_cid)
	var owl = e.Owl
	if not is_instance_valid(owl):
		return
	Net.event("SentinelEnded", {"Cid": owl_cid, "Caster": CombatService.cid_of(e.Caster), "Reason": reason, "Position": owl.global_position})
	if owl.alive and reason != "Killed":
		owl.alive = false
		owl.set_attr("Dead", true)
	server.sched.delay(0.25, func():
		if is_instance_valid(owl) and not owl.removed:
			server.despawn(owl))


# ------------------------------------------------------------------ Avalanche Step (the dash's extras)

func avalanche(context: Dictionary, origin: Vector3, destination: Vector3, duration: float) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var a: Dictionary = definition.Avalanche
	var dash: Dictionary = definition.Dash
	var r := float(a.get("TrailRadius", 2.0))
	var path := Geo.flat(destination - origin)
	var n := maxi(1, int(ceil(path.length() / (r * 1.1))))
	var circles := []
	for i in range(n + 1):
		var p := origin + path * (float(i) / n)
		circles.append([p.x, p.z, r])
	var d := float(a.get("TrailDuration", 3.0))
	var id := _new_id()
	server.sched.delay(float(dash.Startup), func():
		if is_instance_valid(caster):
			_add_ice(caster, circles, d))
	var until := _now() + float(dash.Startup) + duration + float(a.get("PrimeWindow", 2.0))
	_primed[caster.cid] = until
	caster.set_attr("JavelinPrimed", Net.now() + float(dash.Startup) + duration + float(a.get("PrimeWindow", 2.0)))
	Net.event("IceTrail", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "From": origin, "To": destination,
		"Radius": r, "Duration": d, "Startup": float(dash.Startup), "DashDuration": duration})
	Net.event("JavelinPrimed", {"Caster": caster.cid, "Until": until - _now()})


func primed(c) -> bool:
	return is_instance_valid(c) and _now() < float(_primed.get(c.cid, 0.0))


# ------------------------------------------------------------------ Fimbulwinter

func blizzard(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var b: Dictionary = definition.Blizzard
	var centre := _floor(context.TargetPoint)
	var radius := float(b.Radius)
	var duration := float(b.Duration)
	var interval := float(b.get("Tick", 1.0))
	var id := _new_id()
	_add_ice(caster, [[centre.x, centre.z, radius]], duration)
	Net.event("BlizzardStarted", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Radius": radius,
		"Duration": duration})
	server.bot_intel.mark(caster, centre, radius, duration)
	var ticks := int(round(duration / interval))
	for i in range(ticks):
		server.sched.delay(interval * (i + 0.5), func():
			if not _combat().is_alive(caster):
				return
			var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
			var hits := []
			for c in _combat().combatants():
				if _enemy(caster, c) and Geo.flat(c.global_position - centre).length() <= reach:
					hits.append(c.cid)
					_combat().apply_damage(c, float(b.DamagePerTick), caster, definition.Id, definition.get("DamageType", "Magic"))
					if _combat().is_alive(c):
						add_chill(caster, c, int(b.get("ChillPerTick", 1)))
			Net.event("BlizzardTick", {"Id": id, "Caster": caster.cid, "Position": centre, "Hits": hits}))
	server.sched.delay(duration, func(): Net.event("BlizzardEnded", {"Id": id, "Caster": CombatService.cid_of(caster)}))


# ------------------------------------------------------------------ Glide

## Called by the dash handler after a Glide started: from ice, refresh the cooldown once (a free re-glide within
## RefreshWindow; unused, the rest of the cooldown resumes).
func glide(context: Dictionary, on_ice: bool) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var g: Dictionary = definition.Glide
	var slot: String = context.Slot
	var peer: int = context.Peer
	var entry = _glides.get(caster.cid)
	if entry != null and _now() <= float(entry.FreeUntil):
		_glides.erase(caster.cid) # the free re-glide: spent (no second refresh)
		return
	if not on_ice or slot == "Forced":
		return
	var window := float(g.get("RefreshWindow", 3.0))
	var token := _new_id()
	_glides[caster.cid] = {"FreeUntil": _now() + window, "Token": token}
	server.cooldowns.reset(caster, slot, peer)
	Net.event("GlideRefresh", {"Caster": caster.cid, "Window": window})
	server.sched.delay(window, func():
		var e = _glides.get(caster.cid)
		if e != null and int(e.Token) == token:
			_glides.erase(caster.cid)
			if is_instance_valid(caster) and caster.alive:
				server.cooldowns.start(caster, slot, maxf(float(definition.Cooldown) - window, 0.5), peer))
