class_name TamamoService
extends RefCounted
## Tamamo, the Foxfire Trickster (ranged assassin): the parts of her kit no generic handler covers (AbilityHandlers
## routes here). Settings: abilities.json (FoxfireWisp.Wisp, KitsuneBi.Lanterns, MirrorFox.MirrorFox,
## FoxMaskCharm.Charm, ShrineGates.Gates, SwapStep.SwapStep) and champions.json Tamamo.Passive.NineTails.
##
## NINE TAILS (passive): attr Tails (int), set to Max (9) at every spawn (CombatService.register). Abilities with
##   "Tails": n spend n right after their cooldown starts (AbilityService.handle_request; a cast she cannot pay is
##   refused "NoTails"; a cancelled wind-up gives them back). REGEN: while below Max one tail regrows every Regen s;
##   the clock starts when she drops below Max and restarts each time she is back at Max (so the first tail after a
##   spend from full returns Regen s later). At Tails >= PierceAt her wisps pierce.
## Foxfire Wisp (LMB): a projectile launched LaunchAngle off the aim, alternating sides shot to shot, steering
##   toward the aim point at TurnRate (TamamoLogic.steer_step; ProjectileService "Steer"). Every SplitEvery-th wisp
##   (a per-caster count, reset after CounterReset s without a wisp) splits on its first enemy hit into Split.Count
##   mini-flames fanned over Split.Spread round its direction (the struck enemy ignored). Styles: "Wisp" / "Wisp3"
##   (+ "P" when piercing), minis "WispMini".
## Kitsune-bi (RMB): three lanterns in a triangle round the target point (one point along the aim); after Delay each
##   fires a bolt (Style "Lantern") at the nearest enemy it can see within Reach (none: it fizzles).
## Mirror Fox (Q): a decoy combatant (ChampionId TamamoClone, attr Decoy = her cid; her attr MirrorFox = its cid) with
##   her health attrs and tails. It runs to her cursor (at most Run studs), then moves as she moves, facing where she
##   last aimed, and fires a DamageScale wisp (credited to her) whenever she fires one (the same side / split / pierce
##   as hers). It ends after Hits damaging hits, Duration s, her death / leaving, or a new Mirror Fox. Never a round
##   fighter (MatchService counts participants only); CombatService gives no stats against it; allied bots ignore it,
##   enemy bots are fooled by it with chance Difficulty.Fooled (BotService).
## Fox Mask Charm (E): a projectile (Style "Mask"); the first enemy hit takes Damage and is Charmed for Duration (a
##   status: no abilities, a disable on the scoreboard; Invulnerable / Unstoppable refuse it) -- it is walked toward
##   her at Walk x its move speed (forced pushes every 0.1 s, stopping Gap studs short). Then its next damaging hit
##   within Window s (counted from the end of the charm; attr CharmWeak = until, Net.now()) deals Weaken less.
## Hundred Shrine Gates (R): a corridor of Count torii gates along the aim (gate 0 First studs out, the last at
##   Length; cut short by walls), rising Rise s apart. Enemies in the corridor take DamagePerTick every Tick for
##   Duration. Each gate she runs through (its plane crossed within Width/2 of the centre line) gives back a tail and
##   Haste, once per gate.
## Swap Step (Space): with her Mirror Fox alive she and the clone trade places after SwapStartup (MovementValidation
##   .teleport both + AriadneService.relocated); otherwise the plain dash.
##
## Events: LanternsPlaced, LanternsFired, MirrorFoxSpawned, MirrorFoxEnded, Charmed, CharmWeakUsed, SwapStep,
## SwapStepped, GatesRaised, GatesTick, GatePassed, GatesEnded (+ AbilityFired for the clone's wisps, Hasted).

const TICK := 0.05
const CHARM_STEP := 0.1

var server
var _regen: Dictionary = {} # caster cid -> next regrowth (Sched.clock())
var _wisps: Dictionary = {} # caster cid -> {Count, Side, LastAt}
var _clones: Dictionary = {} # clone cid -> {Clone, Caster, Until, Hits, Phase, Run, RunUntil, LastPos, HerVel, LastAim, Settings}
var _clone_of: Dictionary = {} # caster cid -> clone cid
var _charms: Dictionary = {} # target cid -> {Target, Caster, Until, NextStep, Settings}
var _weak: Dictionary = {} # charmed cid -> {Until, Weaken, Token}
var _gates: Dictionary = {} # id -> corridor
var _next_id := 0
var wisp_log: Array = [] # tests: [shooter cid, style, split]
var tally := {"Clones": 0, "CloneHits": 0, "Fooled": 0, "FoolRolls": 0, "GatesPassed": 0, "TailsSpent": 0, "Splits": 0,
	"Charms": 0, "Swaps": 0, "Lanterns": 0} # tests (bot_test prints it)


func _init(owner_server) -> void:
	server = owner_server
	server.combat.died_listeners.append(_on_died)
	server.combat.damaged_listeners.append(_on_damaged)
	server.combat.damage_filters.append(_weak_filter)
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


func _enemy(caster, c) -> bool:
	return is_instance_valid(c) and c.alive and c != caster and _combat().can_affect(caster, c, "Enemies") \
		and not _state().has(c, "Burrowed") and not _state().has(c, "Phased")


func _sight(a: Vector3, b: Vector3) -> bool:
	var h := Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight
	return not ArenaQuery.is_blocked(Vector3(a.x, h, a.z), Vector3(b.x, h, b.z))


# ------------------------------------------------------------------ Nine Tails

func set_tails(c, n: int) -> void:
	if not is_instance_valid(c):
		return
	n = clampi(n, 0, TamamoLogic.max_tails())
	if int(c.get_attr("Tails", -1)) != n:
		c.set_attr("Tails", n)
	var clone = _clone_entry_of(c)
	if clone != null and is_instance_valid(clone.Clone) and int(clone.Clone.get_attr("Tails", -1)) != n:
		clone.Clone.set_attr("Tails", n)


func can_pay(c, definition: Dictionary) -> bool:
	return TamamoLogic.can_pay(c, definition)


## Spends what `definition` costs (after its cooldown started).
func spend(c, definition: Dictionary) -> void:
	var n := TamamoLogic.cost(definition)
	if n <= 0 or not is_instance_valid(c):
		return
	tally.TailsSpent += n
	set_tails(c, TamamoLogic.tails(c) - n)


## Gives back what a cancelled wind-up spent.
func refund(c, definition: Dictionary) -> void:
	var n := TamamoLogic.cost(definition)
	if n > 0 and is_instance_valid(c) and c.get_attr("Tails") != null:
		set_tails(c, TamamoLogic.tails(c) + n)


func _tick_regen(now: float) -> void:
	var max_tails := TamamoLogic.max_tails()
	var period := TamamoLogic.regen_time()
	for c in _combat().combatants():
		if c.champion_id != "Tamamo" or not c.alive:
			continue
		var n := TamamoLogic.tails(c)
		if n >= max_tails:
			_regen.erase(c.cid)
			continue
		if not _regen.has(c.cid):
			_regen[c.cid] = now + period
		elif now >= float(_regen[c.cid]):
			set_tails(c, n + 1)
			if n + 1 >= max_tails:
				_regen.erase(c.cid)
			else:
				_regen[c.cid] = float(_regen[c.cid]) + period


# ------------------------------------------------------------------ Foxfire Wisp

func wisp(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var w: Dictionary = definition.Wisp
	var now := _now()
	var entry = _wisps.get(caster.cid)
	if entry == null or now - float(entry.LastAt) > float(w.get("CounterReset", 3.0)):
		entry = {"Count": 0, "Side": -1.0, "LastAt": now}
		_wisps[caster.cid] = entry
	entry.Count = int(entry.Count) % int(w.get("SplitEvery", 3)) + 1
	entry.Side = -float(entry.Side)
	entry.LastAt = now
	var split: bool = int(entry.Count) == int(w.get("SplitEvery", 3))
	var aim: Vector3 = _floor(context.get("AimPoint", caster.global_position + context.Direction * 20.0))
	_fire_wisp(caster, caster, context, aim, split, float(entry.Side), 1.0)
	# the Mirror Fox mimics it from where it stands
	var e = _clone_entry_of(caster)
	if e != null:
		e.LastAim = aim
		var clone: Combatant = e.Clone
		if clone.alive:
			var dir := Geo.flat_unit(aim - clone.global_position, clone.facing())
			clone.set_facing(dir)
			Net.event("AbilityFired", {"Caster": clone.cid, "AbilityId": definition.Id, "ComboStep": 0, "Direction": dir, "TargetPoint": aim})
			_fire_wisp(clone, caster, context, aim, split, float(entry.Side), float(e.Settings.get("DamageScale", 0.5)))


## One wisp from `shooter` (Tamamo or her clone), credited to `caster`.
func _fire_wisp(shooter: Combatant, caster: Combatant, context: Dictionary, aim: Vector3, split: bool, side: float, scale: float) -> void:
	var definition: Dictionary = context.Definition
	var p: Dictionary = definition.Projectile
	var w: Dictionary = definition.Wisp
	var aim_dir := Geo.flat_unit(aim - shooter.global_position, shooter.facing())
	var dir := TamamoLogic.launch_direction(aim_dir, side, float(w.get("LaunchAngle", 12.0)))
	var pierce := TamamoLogic.pierces(TamamoLogic.tails(caster))
	var style := ("Wisp3" if split else "Wisp") + ("P" if pierce else "")
	var damage := float(definition.Damage) * scale
	var ctx := context.duplicate(false)
	var d := definition.duplicate(false)
	d.Damage = damage
	ctx.Definition = d
	var run := {"Split": split, "Id": 0}
	var on_hit := func(target: Combatant, position: Vector3) -> bool:
		var countered: bool = server.abilities.handlers._hit(ctx, target, damage, CombatTypes.PROJECTILE, {})
		if not countered and run.Split:
			run.Split = false
			var flying = server.projectiles._active.get(run.Id)
			var heading: Vector3 = flying.Direction if flying != null else Geo.flat_unit(position - shooter.global_position, dir)
			_split(shooter, ctx, position, heading, target, scale)
		return countered
	wisp_log.append([shooter.cid, style, split])
	if wisp_log.size() > 64:
		wisp_log.pop_front()
	run.Id = server.projectiles.fire({
		"Owner": shooter, "AbilityId": definition.Id, "Origin": shooter.global_position, "Direction": dir,
		"Speed": float(p.Speed), "Radius": float(p.Radius), "Range": float(p.Range), "Pierce": pierce,
		"Affects": definition.Affects, "Style": style, "OnHit": on_hit,
		"Steer": {"Point": aim, "Rate": deg_to_rad(float(w.get("TurnRate", 70.0))), "Stop": float(w.get("Stop", 2.0))},
	})


func _split(shooter: Combatant, ctx: Dictionary, at: Vector3, heading: Vector3, struck: Combatant, scale: float) -> void:
	if not is_instance_valid(shooter) or shooter.removed:
		return
	var definition: Dictionary = ctx.Definition
	var s: Dictionary = definition.Wisp.Split
	var count := int(s.get("Count", 3))
	var spread := float(s.get("Spread", 80.0))
	var damage := float(s.Damage) * scale
	var mctx := ctx.duplicate(false)
	var d := definition.duplicate(false)
	d.Damage = damage
	mctx.Definition = d
	var on_hit := func(target: Combatant, _position: Vector3) -> bool:
		return server.abilities.handlers._hit(mctx, target, damage, CombatTypes.PROJECTILE, {})
	tally.Splits += 1
	for i in range(count):
		var angle := -spread * 0.5 + spread * i / maxf(count - 1, 1) if count > 1 else 0.0
		server.projectiles.fire({
			"Owner": shooter, "AbilityId": definition.Id, "Origin": at, "Direction": Geo.flat_unit(heading).rotated(Vector3.UP, deg_to_rad(angle)),
			"Speed": float(s.Speed), "Radius": float(s.Radius), "Range": float(s.Range), "Pierce": false,
			"Affects": definition.Affects, "Style": "WispMini", "OnHit": on_hit, "Ignore": [struck],
		})


# ------------------------------------------------------------------ Kitsune-bi

## The enemy a lantern at `from` shoots: the nearest living, visible one within `reach` it can see; or null.
func lantern_target(caster: Combatant, from: Vector3, reach: float):
	var best = null
	var best_d := reach + Config.COMBAT.HitboxRadius * 0.5
	for c in _combat().combatants():
		if not _enemy(caster, c) or _state().has(c, "Invisible"):
			continue
		var dist := Geo.flat(c.global_position - from).length()
		if dist > best_d or not _sight(from, c.global_position):
			continue
		best = c
		best_d = dist
	return best


func lanterns(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.Lanterns
	var centre := _floor(context.TargetPoint)
	var points := TamamoLogic.lantern_points(centre, context.Direction, float(s.get("Radius", 3.0)))
	var delay := float(s.Delay)
	var reach := float(s.Reach)
	var id := _new_id()
	tally.Lanterns += 1
	Net.event("LanternsPlaced", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Points": points,
		"Delay": delay, "Reach": reach})
	server.sched.delay(delay, func():
		var alive: bool = _combat().is_alive(caster)
		var targets := []
		for pt in points:
			var t = lantern_target(caster, pt, reach) if alive else null
			targets.append(t.cid if t != null else 0)
		Net.event("LanternsFired", {"Id": id, "Caster": CombatService.cid_of(caster), "Targets": targets})
		if not alive:
			return
		for i in range(points.size()):
			var target = server.world.get_combatant(int(targets[i])) if int(targets[i]) != 0 else null
			if target == null:
				continue
			var from: Vector3 = points[i]
			var on_hit := func(c: Combatant, _position: Vector3) -> bool:
				return server.abilities.handlers._hit(context, c, float(definition.Damage), CombatTypes.PROJECTILE, {})
			server.projectiles.fire({
				"Owner": caster, "AbilityId": definition.Id, "Origin": from, "Direction": Geo.flat_unit(target.global_position - from),
				"Speed": float(s.get("Speed", 55.0)), "Radius": float(s.get("BoltRadius", 0.6)), "Range": reach + 4.0, "Pierce": false,
				"Affects": definition.Affects, "Style": "Lantern", "OnHit": on_hit,
			}))


# ------------------------------------------------------------------ Mirror Fox

func _clone_entry_of(caster):
	if not is_instance_valid(caster):
		return null
	var cid = _clone_of.get(caster.cid)
	if cid == null:
		return null
	var e = _clones.get(cid)
	if e == null or not is_instance_valid(e.Clone) or e.Clone.removed:
		return null
	return e


## Her living clone (server side), or null.
func clone_of(caster):
	var e = _clone_entry_of(caster)
	return e.Clone if e != null and e.Clone.alive else null


func mirror_fox(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.MirrorFox
	var old = _clone_of.get(caster.cid)
	if old != null:
		_end_clone(int(old), "Replaced")
	var aim_dir := Geo.flat_unit(context.Direction, caster.facing())
	var side := Vector3(-aim_dir.z, 0.0, aim_dir.x)
	var at := ArenaQuery.resolve_sweep(caster.global_position, side, float(s.get("Side", 1.5)), Config.COMBAT.CharacterRadius)
	var clone: Combatant = server.spawn_combatant({
		"Name": caster.display_name, "TeamId": caster.team, "ChampionId": "TamamoClone", "Peer": 0, "Position": at,
		"Facing": caster.facing(),
	})
	_combat().register(clone, caster.team, "TamamoClone", float(caster.get_attr("MaxHealth", 185.0)), false)
	for key in ["BaseMaxHealth", "MaxHealth", "Health", "Shield", "Tails"]:
		clone.set_attr(key, caster.get_attr(key))
	_state().set_base_move_speed(clone, float(Defs.champion("Tamamo").get("MoveSpeed", 18.5)))
	clone.set_attr("MoveSpeed", caster.get_attr("MoveSpeed", clone.get_attr("MoveSpeed")))
	clone.set_attr("Decoy", caster.cid)
	caster.set_attr("MirrorFox", clone.cid)
	var aim: Vector3 = context.get("AimPoint", caster.global_position + aim_dir * 10.0)
	var to := Geo.flat(aim - clone.global_position)
	var reach := minf(to.length(), float(s.Run))
	var run := _floor(ArenaQuery.resolve_sweep(clone.global_position, Geo.flat_unit(to, aim_dir), reach, Config.COMBAT.CharacterRadius))
	var speed := maxf(float(clone.get_attr("MoveSpeed", 10.0)), 1.0)
	var duration := float(s.Duration)
	_clones[clone.cid] = {"Clone": clone, "Caster": caster, "Until": _now() + duration, "Hits": 0, "Phase": "Run", "Run": run,
		"RunUntil": _now() + reach / speed + 0.6, "LastPos": Geo.flat(caster.global_position), "HerVel": Vector3.ZERO,
		"LastAim": _floor(aim), "Settings": s}
	_clone_of[caster.cid] = clone.cid
	tally.Clones += 1
	Net.event("MirrorFoxSpawned", {"Cid": clone.cid, "Caster": caster.cid, "Position": _floor(clone.global_position), "Run": run,
		"Duration": duration})
	var cid := clone.cid
	server.sched.each_frame(func(dt): return _step_clone(cid, dt))


func _step_clone(cid: int, dt: float) -> bool:
	var e = _clones.get(cid)
	if e == null:
		return false
	var clone = e.Clone
	var caster = e.Caster
	if not is_instance_valid(clone) or clone.removed:
		_clones.erase(cid)
		if is_instance_valid(caster) and _clone_of.get(caster.cid) == cid:
			_clone_of.erase(caster.cid)
		return false
	if not is_instance_valid(caster) or caster.removed or not caster.alive:
		_end_clone(cid, "OwnerDied")
		return false
	var now := _now()
	if now >= float(e.Until):
		_end_clone(cid, "Expired")
		return false
	if not clone.alive:
		return false
	var her := Geo.flat(caster.global_position)
	if dt > 0.0:
		var v: Vector3 = (her - e.LastPos) / dt
		e.HerVel = e.HerVel.lerp(v, minf(1.0, dt * 12.0))
	e.LastPos = her
	var speed := maxf(float(clone.get_attr("MoveSpeed", 0.0)), 0.0)
	if e.Phase == "Run":
		var to: Vector3 = Geo.flat(e.Run - clone.global_position)
		if to.length() > 0.4 and now < float(e.RunUntil):
			clone.move_velocity = to.normalized() * speed
			clone.set_facing(to)
			return true
		e.Phase = "Mirror"
	var mv: Vector3 = e.HerVel
	if mv.length() > speed:
		mv = mv.normalized() * speed
	if mv.length() < 0.5:
		mv = Vector3.ZERO
	clone.move_velocity = mv
	var look: Vector3 = Geo.flat(e.LastAim - clone.global_position)
	clone.set_facing(look if look.length() > 0.5 else caster.facing())
	return true


func _end_clone(cid: int, reason: String) -> void:
	var e = _clones.get(cid)
	if e == null:
		return
	_clones.erase(cid)
	var caster = e.Caster
	if is_instance_valid(caster):
		if _clone_of.get(caster.cid) == cid:
			_clone_of.erase(caster.cid)
		if caster.get_attr("MirrorFox") == cid:
			caster.set_attr("MirrorFox", null)
	var clone = e.Clone
	if not is_instance_valid(clone):
		return
	Net.event("MirrorFoxEnded", {"Cid": cid, "Caster": CombatService.cid_of(caster), "Reason": reason, "Position": _floor(clone.global_position)})
	clone.move_velocity = Vector3.ZERO
	if clone.alive:
		clone.alive = false
		clone.set_attr("Dead", true)
		_state().clear_all(clone)
	server.sched.delay(0.3, func():
		if is_instance_valid(clone) and not clone.removed:
			server.despawn(clone))


func _on_damaged(target, amount: float, _source, _ability_id) -> void:
	if not is_instance_valid(target) or amount <= 0.0:
		return
	var e = _clones.get(target.cid)
	if e == null or not target.alive:
		return
	e.Hits = int(e.Hits) + 1
	tally.CloneHits += 1
	if int(e.Hits) >= int(e.Settings.get("Hits", 2)):
		_end_clone(target.cid, "Hits")


# ------------------------------------------------------------------ Fox Mask Charm

func charm_shot(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var p: Dictionary = definition.Projectile
	var on_hit := func(target: Combatant, _position: Vector3) -> bool:
		var countered: bool = server.abilities.handlers._hit(context, target, null, CombatTypes.PROJECTILE, {})
		if not countered and _combat().is_alive(target) and _combat().is_alive(caster):
			charm(caster, target, definition.Charm)
		return countered
	server.projectiles.fire({
		"Owner": caster, "AbilityId": definition.Id, "Origin": caster.global_position, "Direction": context.Direction,
		"Speed": float(p.Speed), "Radius": float(p.Radius), "Range": float(p.Range), "Pierce": false,
		"Affects": definition.Affects, "Style": "Mask", "OnHit": on_hit,
	})


func charmed(c) -> bool:
	return is_instance_valid(c) and _charms.has(c.cid) and _state().has(c, "Charmed")


## Charms `target`: Charmed for Duration (walked toward `caster`), then weakened for Window s. Returns whether it took.
func charm(caster: Combatant, target: Combatant, s: Dictionary) -> bool:
	if target.get_attr("Objective", false) == true:
		return false
	var duration := float(s.Duration)
	if not _combat().apply_status(caster, target, "Charmed", duration):
		return false
	_charms[target.cid] = {"Target": target, "Caster": caster, "Until": _now() + duration, "NextStep": 0.0, "Settings": s}
	var window := float(s.get("Window", 3.0))
	var token := _new_id()
	_weak[target.cid] = {"Until": _now() + duration + window, "Weaken": float(s.get("Weaken", 0.3)), "Token": token}
	target.set_attr("CharmWeak", Net.now() + duration + window)
	tally.Charms += 1
	Net.event("Charmed", {"Caster": caster.cid, "Target": target.cid, "Duration": duration, "Window": window})
	server.sched.delay(duration + window + 0.02, func():
		var e = _weak.get(target.cid) if is_instance_valid(target) else null
		if e != null and int(e.Token) == token:
			_weak.erase(target.cid)
			target.set_attr("CharmWeak", null))
	return true


func _walk_speed(c: Combatant) -> float:
	var base := float(Defs.champion(c.champion_id).get("MoveSpeed", 16.0))
	if base <= 0.0:
		base = 16.0
	return base * float(Config.MOVEMENT.SpeedScale)


func _tick_charms(now: float) -> void:
	for cid in _charms.keys():
		var e: Dictionary = _charms[cid]
		var t = e.Target
		var caster = e.Caster
		if not is_instance_valid(t) or not t.alive or now >= float(e.Until) or not _state().has(t, "Charmed") \
				or not is_instance_valid(caster) or not caster.alive:
			_charms.erase(cid)
			continue
		if now < float(e.NextStep):
			continue
		e.NextStep = now + CHARM_STEP
		var locked := false
		for status in ["Stunned", "Rooted", "Petrified", "Frozen", "Gilded", "Unstoppable"]:
			locked = locked or _state().has(t, status)
		if locked:
			continue
		var offset := Geo.flat(caster.global_position - t.global_position)
		var room := offset.length() - float(e.Settings.get("Gap", 3.0))
		if room <= 0.25:
			continue
		var step := minf(_walk_speed(t) * float(e.Settings.get("Walk", 0.35)) * (CHARM_STEP + 0.02), room)
		server.forced.push(t, offset.normalized(), step, CHARM_STEP + 0.02)


func _weak_filter(target, amount: float, source, _ability_id) -> float:
	if _weak.is_empty() or amount <= 0.0 or source == null or not is_instance_valid(source) or source == target:
		return amount
	var e = _weak.get(source.cid)
	if e == null:
		return amount
	_weak.erase(source.cid)
	source.set_attr("CharmWeak", null)
	if _now() > float(e.Until):
		return amount
	Net.event("CharmWeakUsed", {"Target": source.cid, "Victim": CombatService.cid_of(target)})
	return amount * (1.0 - float(e.Weaken))


# ------------------------------------------------------------------ Swap Step

## Called first by the dash handler: a swap with her clone (true), or false (the plain dash runs).
func swap_step(context: Dictionary, origin: Vector3) -> bool:
	var caster: Combatant = context.Caster
	var clone = clone_of(caster)
	if clone == null:
		return false
	var startup := float(context.Definition.get("SwapStep", {}).get("SwapStartup", 0.1))
	_state().apply(caster, "Dashing", startup + 0.05)
	Net.event("SwapStep", {"Caster": caster.cid, "Clone": clone.cid, "From": _floor(origin), "To": _floor(clone.global_position),
		"Startup": startup})
	server.sched.delay(startup, func(): _swap(caster, clone))
	return true


func _swap(caster, clone) -> void:
	var combat := _combat()
	if not combat.is_alive(caster) or not combat.is_alive(clone) or caster.removed or clone.removed \
			or _state().has(caster, "Stunned") or _state().has(caster, "Petrified"):
		Net.event("SwapStepped", {"Caster": CombatService.cid_of(caster), "Clone": CombatService.cid_of(clone), "Cancelled": true})
		return
	var a := _floor(caster.global_position)
	var b := _floor(clone.global_position)
	for pair in [[caster, b], [clone, a]]:
		var c: Combatant = pair[0]
		c.forced_until = 0.0
		c.forced_velocity = Vector3.ZERO
		server.validation.teleport(c, pair[1], c.facing())
		server.ariadne.relocated(c)
	var e = _clones.get(clone.cid)
	if e != null:
		e.Phase = "Mirror"
		e.LastPos = Geo.flat(caster.global_position)
		e.HerVel = Vector3.ZERO
	tally.Swaps += 1
	Net.event("SwapStepped", {"Caster": caster.cid, "Clone": clone.cid, "CasterTo": b, "CloneTo": a, "Cancelled": false})


# ------------------------------------------------------------------ Hundred Shrine Gates

func gates(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var g: Dictionary = definition.Gates
	var origin := _floor(caster.global_position)
	var dir := Geo.flat_unit(context.Direction, caster.facing())
	var full := float(g.Length)
	var first := float(g.get("First", 3.0))
	var h := Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight
	var length := full
	var wall := ArenaQuery.sphere_cast(Vector3(origin.x, h, origin.z), 0.5, dir * full)
	if wall >= 0.0:
		length = maxf(wall, first)
	var count := int(g.Count)
	var points := []
	for i in range(count):
		var d := first + (full - first) * i / maxf(count - 1, 1)
		if d <= length + 0.01:
			points.append(origin + dir * d)
	var id := _new_id()
	var duration := float(g.Duration)
	var width := float(g.Width)
	var rise := float(g.get("Rise", 0.06))
	_gates[id] = {"Id": id, "Caster": caster, "Origin": origin, "Direction": dir, "Length": length, "Width": width, "Gates": points,
		"Passed": {}, "Start": _now(), "Until": _now() + duration, "NextTick": _now() + float(g.Tick), "Rise": rise,
		"LastPos": Geo.flat(caster.global_position), "Settings": g, "Definition": definition}
	Net.event("GatesRaised", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Origin": origin, "Direction": dir,
		"Length": length, "Width": width, "Gates": points, "Rise": rise, "Duration": duration})
	var d := 0.0
	while d <= length:
		server.bot_intel.mark(caster, origin + dir * d, width * 0.5, duration)
		d += width * 0.5


## The corridors standing (bots, tests).
func corridors() -> Array:
	return _gates.values()


## Whether `p` is inside corridor `e` (within Width/2 + half a hitbox of the centre line, from her start to its end).
static func in_corridor(e: Dictionary, p: Vector3) -> bool:
	var rel := Geo.flat(p - e.Origin)
	var dir: Vector3 = e.Direction
	var along := rel.dot(dir)
	var side := absf(rel.dot(Vector3(-dir.z, 0.0, dir.x)))
	return along >= 0.0 and along <= float(e.Length) and side <= float(e.Width) * 0.5 + Config.COMBAT.HitboxRadius * 0.5


func _end_gates(id: int) -> void:
	if _gates.erase(id):
		Net.event("GatesEnded", {"Id": id})


func _tick_gates(now: float) -> void:
	for id in _gates.keys():
		var e: Dictionary = _gates[id]
		var caster = e.Caster
		if not is_instance_valid(caster) or caster.removed or not caster.alive:
			_end_gates(id)
			continue
		var g: Dictionary = e.Settings
		var dir: Vector3 = e.Direction
		var side := Vector3(-dir.z, 0.0, dir.x)
		# gates she ran through
		var prev: Vector3 = e.LastPos
		var cur := Geo.flat(caster.global_position)
		e.LastPos = cur
		for i in range(e.Gates.size()):
			if e.Passed.has(i) or now < float(e.Start) + i * float(e.Rise):
				continue
			var gp: Vector3 = Geo.flat(e.Gates[i])
			var s0 := (prev - gp).dot(dir)
			var s1 := (cur - gp).dot(dir)
			if not ((s0 < 0.0 and s1 >= 0.0) or (s0 > 0.0 and s1 <= 0.0)):
				continue
			var at := prev.lerp(cur, s0 / (s0 - s1))
			if absf((at - gp).dot(side)) > float(e.Width) * 0.5:
				continue
			e.Passed[i] = true
			set_tails(caster, TamamoLogic.tails(caster) + 1)
			var haste: Dictionary = g.get("Haste", {})
			_state().begin_haste(caster, float(haste.get("Duration", 1.2)), float(haste.get("Multiplier", 1.3)))
			tally.GatesPassed += 1
			Net.event("Hasted", {"Target": caster.cid, "AbilityId": e.Definition.Id, "Duration": float(haste.get("Duration", 1.2))})
			Net.event("GatePassed", {"Id": id, "Caster": caster.cid, "Index": i, "Tails": TamamoLogic.tails(caster)})
		# the burn
		if now >= float(e.NextTick) and float(e.NextTick) <= float(e.Until) + 1e-3:
			e.NextTick = float(e.NextTick) + float(g.Tick)
			var hits := []
			for c in _combat().combatants():
				if _enemy(caster, c) and in_corridor(e, c.global_position):
					hits.append(c.cid)
					_combat().apply_damage(c, float(g.DamagePerTick), caster, e.Definition.Id, e.Definition.get("DamageType", "Magic"))
			Net.event("GatesTick", {"Id": id, "Hits": hits})
		if now >= float(e.Until):
			_end_gates(id)


# ------------------------------------------------------------------ tick / lifecycle

func _tick() -> void:
	var now := _now()
	_tick_regen(now)
	if not _charms.is_empty():
		_tick_charms(now)
	if not _gates.is_empty():
		_tick_gates(now)


func _on_died(c, _killer) -> void:
	if not is_instance_valid(c):
		return
	if _clones.has(c.cid):
		_end_clone(c.cid, "Hits")
	var mine = _clone_of.get(c.cid)
	if mine != null:
		_end_clone(int(mine), "OwnerDied")
	_charms.erase(c.cid)
	if _weak.erase(c.cid):
		c.set_attr("CharmWeak", null)
	_regen.erase(c.cid)
	_wisps.erase(c.cid)
	for id in _gates.keys():
		if _gates[id].Caster == c:
			_end_gates(id)
