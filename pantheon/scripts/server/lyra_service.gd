class_name LyraService
extends RefCounted
## Lyra, the Songweaver (support healer): the parts of her kit no generic handler covers (AbilityHandlers routes
## here). Settings: abilities.json (NoteShot.NoteBounce, Chorus.Chorus, Crescendo.Crescendo, Discord.Discord,
## GrandFinale.Finale, Waltz.Waltz) and champions.json Lyra.Passive.Tempo.
##
## TEMPO (passive): a beat every Tempo.Period s on the server clock, phased per Lyra from her spawn (attr TempoStart,
##   LyraLogic). A cast requested within Tempo.Window s of a beat is ON BEAT: its numbers are Tempo.Bonus (30%)
##   stronger -- damage, heals, shields and buff strength (not durations or knockback distance). Event OnBeat.
##   WHEN THE BEAT IS JUDGED: at the request's arrival, minus the server-measured one-way latency of the peer (its
##   round trip / 2, capped at Tempo.LatencyCap), with the window widened by Tempo.NetSlack for joined players. The
##   host, offline play, bots and force_cast use the exact window. Why not the client's own press time: nothing in
##   it could be checked (a client could always claim the beat), it would change the request protocol, and the
##   server's own RTT estimate is what the clock sync already trusts; the cap and the small slack keep a laggy or
##   jittery link from either losing every beat or widening it much.
## Note Shot (LMB): a projectile; the first enemy struck takes Damage, then a note flies on from there to the
##   nearest ally within NoteBounce.Range in sight (never Lyra) and heals them NoteBounce.Heal when it arrives
##   (distance / NoteBounce.Speed). Nothing struck, nothing healed.
## Chorus (RMB): Chorus.Duration s of song she can move through; every Tick s she and the allies within Radius of
##   where she is then heal HealPerSecond * Tick. A new Chorus replaces the old.
## Crescendo (Q): the ally nearest the cursor within Range (or Lyra) moves Speed x faster (Hasted) and deals Damage x
##   more (a CombatService damage filter) for Duration s.
## Discord (E): after its CastTime a cone (the generic strike, ConeStrike event); enemies struck take Damage and are
##   Slowed to Discord.Slow for Discord.Duration s (on beat the slow is 30% deeper: 0.7 -> 0.61).
## Grand Finale (R): a rooted, interruptible 1.5 s channel (the generic cast), then within Finale.Radius: allies
##   (Lyra too) heal Heal and gain a Shield for ShieldDuration s; enemies are knocked Knockback.Distance straight
##   away from her (credited as her disables). Event FinaleBlast.
## Waltz (Space): with an ally within Waltz.CursorReach of the cursor and Waltz.Range of her (LyraLogic.waltz_partner)
##   she twirls (Dashing SwapStartup s) and they swap places: both are relocated by the server (MovementValidation
##   .teleport: a joined player gets the Teleport owner command), their statuses untouched (a rooted or frozen ally
##   stays so, just elsewhere), any push on them ends, and the jump crosses no Labyrinth ring or thread
##   (AriadneService.relocated). With no partner it is the plain Dash toward the cursor.
##
## Events: OnBeat, NoteBounce, ChorusStarted, ChorusTick, ChorusEnded, CrescendoStarted, CrescendoEnded, FinaleBlast,
## WaltzSwap (at the cast), WaltzSwapped (the relocation).

var server
var _chorus: Dictionary = {} # caster cid -> {Token, Until}
var _crescendo: Dictionary = {} # target cid -> {Caster, Until, Damage, Token}
var _token := 0
var judged: Array = [] # tests: [ability id, on beat, offset]
var tally := {"Casts": 0, "OnBeat": 0, "Bounces": 0, "Swaps": 0, "Finales": 0} # tests (bot_test prints it)


func _init(owner_server) -> void:
	server = owner_server
	server.combat.died_listeners.append(_on_died)
	server.combat.damage_filters.append(_crescendo_filter)


func _combat() -> CombatService:
	return server.combat


func _state() -> StateService:
	return server.state


static func _now() -> float:
	return Sched.clock()


func _floor(v: Vector3) -> Vector3:
	return Vector3(v.x, Config.ARENA.FloorY, v.z)


## The multiplier an On Beat cast's numbers get (1 off the beat).
static func boost(context: Dictionary) -> float:
	return 1.0 + LyraLogic.bonus() if context.get("OnBeat", false) == true else 1.0


func _slot_of(c: Combatant, ability_id: String) -> String:
	var abilities: Dictionary = Defs.champion(c.champion_id).get("Abilities", {})
	for slot in abilities:
		if str(abilities[slot]) == ability_id:
			return slot
	return ""


# ------------------------------------------------------------------ Tempo

## Whether a cast of `definition` requested now by `c` (from `peer`; `bot`: a server-driven body) is On Beat.
## Emits OnBeat when it is.
func judge(c: Combatant, peer: int, bot: bool, definition: Dictionary) -> bool:
	var tempo := LyraLogic.tempo()
	var t := Net.now()
	var slack := 0.0
	if not bot and peer > 0 and peer != Net.my_id():
		t -= minf(server.lag.round_trip(peer) * 0.5, float(tempo.get("LatencyCap", 0.12)))
		slack = float(tempo.get("NetSlack", 0.04))
	var offset := LyraLogic.beat_offset(c, t)
	var ok := absf(offset) <= LyraLogic.window() + slack
	judged.append([str(definition.get("Id", "")), ok, offset])
	tally.Casts += 1
	if ok:
		tally.OnBeat += 1
	if judged.size() > 64:
		judged.pop_front()
	if ok:
		Net.event("OnBeat", {"Caster": c.cid, "AbilityId": definition.get("Id", ""), "Slot": _slot_of(c, str(definition.get("Id", ""))),
			"Offset": offset, "Beat": LyraLogic.beat_index(c, t)})
	return ok


# ------------------------------------------------------------------ Note Shot

func note_shot(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var p: Dictionary = definition.Projectile
	var mult := boost(context)
	var damage := float(definition.Damage) * mult
	var ctx := context.duplicate(false)
	var d := definition.duplicate(false)
	d.Damage = damage
	ctx.Definition = d
	var on_hit := func(target: Combatant, _position: Vector3) -> bool:
		var countered: bool = server.abilities.handlers._hit(ctx, target, damage, CombatTypes.PROJECTILE, {})
		if not countered and _combat().is_alive(caster):
			_bounce(context, target.global_position, target, mult)
		return countered
	server.projectiles.fire({
		"Owner": caster, "AbilityId": definition.Id, "Origin": caster.global_position, "Direction": context.Direction,
		"Speed": float(p.Speed), "Radius": float(p.Radius), "Range": float(p.Range), "Pierce": false,
		"Affects": definition.Affects, "Style": "OnBeat" if mult > 1.0 else "", "OnHit": on_hit,
	})


## The ally a note bouncing off `from` goes to: the nearest living one within Range (+ half a hitbox), in sight,
## not Lyra, not a summon or the orb, not underground; or null.
func bounce_target(caster: Combatant, from: Vector3, range_: float):
	var h := Vector3(0, Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight, 0)
	var best = null
	var best_d := range_ + Config.COMBAT.HitboxRadius * 0.5
	for c in _combat().combatants():
		if c == caster or not c.alive or c.team != caster.team or c.get_attr("Summon", false) == true or c.get_attr("Objective", false) == true:
			continue
		if _state().has(c, "Burrowed"):
			continue
		var dist := Geo.flat(c.global_position - from).length()
		if dist > best_d:
			continue
		if ArenaQuery.is_blocked(Geo.flat(from) + h, Geo.flat(c.global_position) + h):
			continue
		best = c
		best_d = dist
	return best


func _bounce(context: Dictionary, from: Vector3, struck: Combatant, mult: float) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var b: Dictionary = definition.NoteBounce
	var ally = bounce_target(caster, from, float(b.Range))
	if ally == null:
		return
	var flight := Geo.flat(ally.global_position - from).length() / maxf(float(b.get("Speed", 40.0)), 1.0)
	var amount := float(b.Heal) * mult
	tally.Bounces += 1
	Net.event("NoteBounce", {"Caster": caster.cid, "Target": ally.cid, "Struck": struck.cid if is_instance_valid(struck) else 0,
		"From": _floor(from), "FlightTime": flight, "Amount": amount, "OnBeat": mult > 1.0})
	server.sched.delay(flight, func():
		if _combat().is_alive(ally) and is_instance_valid(caster):
			_combat().heal(caster, ally, amount))


# ------------------------------------------------------------------ Chorus

func chorus(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.Chorus
	var duration := float(s.Duration)
	var tick := float(s.get("Tick", 0.5))
	var amount := float(s.HealPerSecond) * tick * boost(context)
	var radius := float(s.Radius)
	if _chorus.has(caster.cid):
		Net.event("ChorusEnded", {"Caster": caster.cid, "Reason": "Replaced"})
	_token += 1
	var token := _token
	_chorus[caster.cid] = {"Token": token, "Until": _now() + duration}
	Net.event("ChorusStarted", {"Caster": caster.cid, "AbilityId": definition.Id, "Duration": duration, "Radius": radius,
		"Amount": amount, "Tick": tick, "OnBeat": context.get("OnBeat", false) == true})
	var run := {"Ticks": 0}
	var ticks := int(round(duration / tick))
	var step := func() -> bool:
		var e = _chorus.get(caster.cid)
		if e == null or int(e.Token) != token:
			return false
		if not _combat().is_alive(caster):
			_chorus.erase(caster.cid)
			return false
		var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
		var healed := []
		for c in _combat().combatants():
			if c.alive and c.team == caster.team and c.get_attr("Summon", false) != true and c.get_attr("Objective", false) != true \
					and Geo.flat(c.global_position - caster.global_position).length() <= reach:
				_combat().heal(caster, c, amount)
				healed.append(c.cid)
		Net.event("ChorusTick", {"Caster": caster.cid, "Healed": healed, "Amount": amount, "Position": _floor(caster.global_position)})
		run.Ticks += 1
		if run.Ticks >= ticks:
			_chorus.erase(caster.cid)
			Net.event("ChorusEnded", {"Caster": caster.cid, "Reason": "Expired"})
			return false
		return true
	server.sched.every(tick, step, tick)


func singing(c) -> bool:
	return is_instance_valid(c) and _chorus.has(c.cid)


# ------------------------------------------------------------------ Crescendo

## Crescendo's target: the ally (never Lyra herself, nor summons / the orb) nearest the cursor within `range_` of
## her; with no ally in range, herself.
func crescendo_target(caster: Combatant, aim_point: Vector3, range_: float) -> Combatant:
	var best: Combatant = null
	var best_d := INF
	for c in _combat().combatants():
		if c == caster or not c.alive or c.get_attr("Objective", false) == true or c.get_attr("Summon", false) == true:
			continue
		if not _combat().can_affect(caster, c, "Allies") or Geo.flat(c.global_position - caster.global_position).length() > range_:
			continue
		var d := Geo.flat(c.global_position - aim_point).length()
		if d < best_d:
			best = c
			best_d = d
	return best if best != null else caster


func crescendo(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.Crescendo
	var target: Combatant = crescendo_target(caster, context.get("AimPoint", caster.global_position), float(s.Range))
	var mult := boost(context)
	var speed := 1.0 + (float(s.Speed) - 1.0) * mult
	var damage := 1.0 + (float(s.Damage) - 1.0) * mult
	var duration := float(s.Duration)
	_token += 1
	var token := _token
	_crescendo[target.cid] = {"Caster": caster, "Until": _now() + duration, "Damage": damage, "Token": token}
	_state().begin_haste(target, duration, speed)
	Net.event("CrescendoStarted", {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "Duration": duration,
		"Speed": speed, "Damage": damage, "OnBeat": mult > 1.0})
	server.sched.delay(duration, func():
		var e = _crescendo.get(target.cid)
		if e != null and int(e.Token) == token:
			_crescendo.erase(target.cid)
			Net.event("CrescendoEnded", {"Caster": CombatService.cid_of(caster), "Target": CombatService.cid_of(target)}))


## The damage multiplier `c` deals now (1 without a Crescendo).
func damage_bonus(c) -> float:
	if not is_instance_valid(c):
		return 1.0
	var e = _crescendo.get(c.cid)
	if e == null or _now() >= float(e.Until):
		return 1.0
	return float(e.Damage)


func _crescendo_filter(_target, amount: float, source, _ability_id) -> float:
	if source == null or not is_instance_valid(source) or _crescendo.is_empty():
		return amount
	return amount * damage_bonus(source)


# ------------------------------------------------------------------ Discord

func discord(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.Discord
	var mult := boost(context)
	var ctx := context.duplicate(false)
	var d := definition.duplicate(false)
	d.Damage = float(definition.Damage) * mult
	ctx.Definition = d
	var origin = context.get("Origin")
	var struck: Array = server.abilities.handlers._strike_cone(ctx, origin if origin != null else caster.global_position, context.Direction, definition.Cone)
	var slow := 1.0 - (1.0 - float(s.Slow)) * mult
	var duration := float(s.Duration)
	for c in struck:
		if _combat().is_alive(c) and _combat().apply_status(caster, c, "Slowed", duration):
			_state().begin_slow(c, duration, slow)


# ------------------------------------------------------------------ Grand Finale

func finale(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var s: Dictionary = definition.Finale
	var mult := boost(context)
	var centre := _floor(caster.global_position)
	var radius := float(s.Radius)
	var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
	var kb: Dictionary = s.get("Knockback", {})
	var healed := []
	var shielded := []
	var knocked := []
	for c in _combat().combatants():
		if not c.alive or c.get_attr("Objective", false) == true or Geo.flat(c.global_position - centre).length() > reach:
			continue
		if c.team == caster.team:
			if c.get_attr("Summon", false) == true:
				continue
			_combat().heal(caster, c, float(s.Heal) * mult)
			healed.append(c.cid)
			if not _combat().add_shield(c, float(s.Shield) * mult, float(s.ShieldDuration), caster).is_empty():
				shielded.append(c.cid)
		elif _combat().can_affect(caster, c, "Enemies") and not _state().has(c, "Burrowed"):
			if _state().has(c, "Invulnerable") or _state().has(c, "Unstoppable") or c.get_attr("Summon", false) == true:
				continue
			var dir := Geo.flat_unit(c.global_position - centre, caster.facing())
			server.forced.push(c, dir, float(kb.get("Distance", 4.0)), float(kb.get("Duration", 0.3)), caster)
			knocked.append(c.cid)
	tally.Finales += 1
	Net.event("FinaleBlast", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Radius": radius,
		"Healed": healed, "Shielded": shielded, "Knocked": knocked, "OnBeat": mult > 1.0})


# ------------------------------------------------------------------ Waltz

## Called first by the dash handler: a swap with the partner by the cursor (true), or false (the plain dash runs).
func waltz(context: Dictionary, origin: Vector3) -> bool:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var partner = LyraLogic.waltz_partner(caster, origin, context.get("AimPoint", origin), definition)
	if partner == null:
		return false
	var w: Dictionary = definition.Waltz
	var startup := float(w.get("SwapStartup", 0.18))
	_state().apply(caster, "Dashing", startup + 0.05)
	Net.event("WaltzSwap", {"Caster": caster.cid, "Partner": partner.cid, "AbilityId": definition.Id, "From": _floor(origin),
		"To": _floor(partner.global_position), "Startup": startup, "OnBeat": context.get("OnBeat", false) == true})
	server.sched.delay(startup, func(): _swap(caster, partner))
	return true


func _swap(caster, partner) -> void:
	var combat := _combat()
	if not combat.is_alive(caster) or not combat.is_alive(partner) or caster.removed or partner.removed:
		return
	if _state().has(partner, "Unstoppable") or _state().has(partner, "Burrowed") or _state().has(caster, "Stunned") or _state().has(caster, "Petrified"):
		Net.event("WaltzSwapped", {"Caster": caster.cid, "Partner": partner.cid, "Cancelled": true})
		return
	var a := _floor(caster.global_position)
	var b := _floor(partner.global_position)
	for pair in [[caster, b], [partner, a]]:
		var c: Combatant = pair[0]
		c.forced_until = 0.0
		c.forced_velocity = Vector3.ZERO
		server.validation.teleport(c, pair[1], c.facing())
		server.ariadne.relocated(c)
	tally.Swaps += 1
	Net.event("WaltzSwapped", {"Caster": caster.cid, "Partner": partner.cid, "CasterTo": b, "PartnerTo": a, "Cancelled": false})


# ------------------------------------------------------------------ lifecycle

func _on_died(c, _killer) -> void:
	if not is_instance_valid(c):
		return
	if _chorus.has(c.cid):
		_chorus.erase(c.cid)
		Net.event("ChorusEnded", {"Caster": c.cid, "Reason": "Died"})
	var e = _crescendo.get(c.cid)
	if e != null:
		_crescendo.erase(c.cid)
		Net.event("CrescendoEnded", {"Caster": CombatService.cid_of(e.Caster), "Target": c.cid})
