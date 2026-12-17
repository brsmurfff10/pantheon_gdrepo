class_name LyraChecks
extends RefCounted
## Lyra, the Songweaver's server checks, run by tests/server_test.gd (practice range, the real request pipeline):
## Tempo (On Beat within 0.15 s of a beat: +30%), Note Shot (7 to the enemy, the bounce heals the nearest ally
## within 12 for 6, never Lyra), Chorus (ticks every 0.5 s round where she is), Crescendo (+25% speed, +15% damage
## dealt), Discord (8 + Slowed 0.7 in the cone), Grand Finale (1.5 s rooted channel a stun breaks; heal 40 + shield
## 30, knockback 4 credited as a disable) and Waltz (swap with the ally by the cursor -- out of a Labyrinth ring, not
## hit by it, still rooted; the 7-stud dash otherwise; no swap with an Unstoppable ally).

var t # the server test node (check / wait / request / dummy / me / events)


func _init(test) -> void:
	t = test


func _of(kind: String) -> Array:
	return t.events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


func _put(c, p: Vector3) -> void:
	if is_instance_valid(c):
		c.global_position = Vector3(p.x, c.global_position.y, p.z)


func _set_hp(c: Combatant, hp: float) -> void:
	var full: float = maxf(float(c.get_attr("BaseMaxHealth", 0.0)), float(c.get_attr("MaxHealth", 0.0)))
	c.set_attr("MaxHealth", full)
	c.set_attr("Health", minf(hp, full))
	c.set_attr("Shield", 0.0)


func _clear(server: Server, list: Array) -> void:
	for c in list:
		if not is_instance_valid(c):
			continue
		for s in ["Stunned", "Slowed", "Rooted", "Invulnerable", "Dashing", "Casting", "Hasted", "Unstoppable"]:
			server.state.remove(c, s)
		server.lyra._crescendo.erase(c.cid)
		c.forced_until = 0.0
		_set_hp(c, 99999.0)


func _ready_all(server: Server, k: Combatant) -> void:
	for slot in CombatTypes.SLOTS:
		server.cooldowns.reset(k, slot, Net.my_id())


## Puts Lyra's beat exactly on now (on) or half a beat off it.
func _beat(k: Combatant, on: bool) -> void:
	k.set_attr("TempoStart", Net.now() - (0.0 if on else LyraLogic.period() * 0.5))


func _ally_dummies() -> Array:
	var out := []
	for c in t.world.combatant_list():
		if c.display_name == "Ally Dummy" and c.alive and not c.removed:
			out.append(c)
	return out


func run(_ally, _target) -> void:
	var before: Vector3 = t.me().global_position
	Net.request("SelectChampion", ["Lyra"])
	await t.wait(0.2)
	var k: Combatant = t.me()
	var server: Server = t.server
	t.check(k != null and k.champion_id == "Lyra" and absf(float(k.get_attr("MaxHealth", 0.0)) - 190.0) < 0.5, "playing Lyra (190 HP)")
	t.check(k.get_attr("TempoStart") != null, "her beat is phased from her spawn (attr TempoStart)")
	var target: Combatant = t.dummy("Target Dummy")
	var heavy: Combatant = t.dummy("Heavy Dummy")
	var allies := _ally_dummies()
	var ally: Combatant = allies[0]
	var ally2: Combatant = allies[1] if allies.size() > 1 else null
	var homes := {target: target.global_position, heavy: heavy.global_position, ally: ally.global_position}
	if ally2 != null:
		homes[ally2] = ally2.global_position
	var stats := {"Disables": 0.0, "Disable": 0.0, "Healing": 0.0, "Shielding": 0.0}
	server.combat.stat_listeners.append(func(source, stat, amount, _tgt):
		if source == t.me() and stats.has(stat):
			stats[stat] += amount)
	var base: Vector3 = homes[target]
	var me_at := base + Vector3(-10, 0, 0) # west of the target, out of the shooters' reach
	var parked := base + Vector3(-30, 0, 25)
	_put(k, me_at)
	k.set_facing(Vector3.RIGHT)
	_put(heavy, base + Vector3(0, 0, 30))
	if ally2 != null:
		_put(ally2, parked)
	_clear(server, [k, target, heavy, ally, ally2])

	# --- Tempo maths
	k.set_attr("TempoStart", 100.0)
	t.check(absf(LyraLogic.beat_offset(k, 100.0 + 0.8 * 3 + 0.05) - 0.05) < 1e-4 and absf(LyraLogic.beat_offset(k, 100.0 + 0.8 * 3 - 0.1) + 0.1) < 1e-4,
		"beat offsets are signed to the nearest beat")
	t.check(absf(LyraLogic.next_beat_in(k, 100.0 + 0.3) - 0.5) < 1e-4 and LyraLogic.on_beat(k, 100.0 + 1.6 + 0.14) and not LyraLogic.on_beat(k, 100.0 + 1.6 + 0.17),
		"the next beat; the window is 0.15 s")

	# --- Note Shot off the beat: 7 to the target, the bounce heals the ally beside it for 6
	_put(ally, base + Vector3(0, 0, 6))
	_set_hp(ally, 200.0)
	_set_hp(k, 100.0)
	await t.wait(0.2)
	var hp := target.health()
	t.events.clear()
	_beat(k, false)
	t.request("Primary", base)
	await t.wait(0.6)
	var shots := _of("ProjectileSpawned").filter(func(e): return e.AbilityId == "NoteShot")
	t.check(shots.size() == 1 and str(shots[0].Style) == "" and _of("OnBeat").is_empty(), "off the beat: a plain note, no OnBeat")
	t.check(absf(hp - target.health() - 7.0) < 0.05, "it deals 7 to the first enemy (-%.2f)" % (hp - target.health()))
	var bounces := _of("NoteBounce")
	t.check(bounces.size() == 1 and int(bounces[0].Target) == ally.cid and absf(ally.health() - 206.0) < 0.05,
		"the note bounces to the ally within 12 and heals 6 (%.1f)" % ally.health())
	t.check(absf(k.health() - 100.0) < 0.05, "Lyra is never the bounce target")
	# on the beat: +30%
	await t.wait(0.2)
	hp = target.health()
	_set_hp(ally, 200.0)
	t.events.clear()
	_beat(k, true)
	t.request("Primary", base)
	await t.wait(0.6)
	shots = _of("ProjectileSpawned").filter(func(e): return e.AbilityId == "NoteShot")
	t.check(_of("OnBeat").size() == 1 and shots.size() == 1 and str(shots[0].Style) == "OnBeat", "on the beat: OnBeat event, note style OnBeat")
	t.check(absf(hp - target.health() - 9.1) < 0.05 and absf(ally.health() - 207.8) < 0.05,
		"On Beat is 30%% stronger: 9.1 damage, 7.8 heal (-%.2f, %.2f)" % [hp - target.health(), ally.health()])
	# the ally out of reach (Lyra hurt within 12 of the hit): nobody is healed
	await t.wait(0.2)
	_put(ally, base + Vector3(0, 0, 16))
	_set_hp(ally, 200.0)
	await t.wait(0.1)
	t.events.clear()
	_beat(k, false)
	t.request("Primary", base)
	await t.wait(0.6)
	t.check(_of("NoteBounce").is_empty() and absf(ally.health() - 200.0) < 0.05 and absf(k.health() - 100.0) < 0.05,
		"no ally within 12 of the hit: no bounce (Lyra herself, 10 away, is not one)")
	# a miss: nothing
	await t.wait(0.2)
	_put(ally, base + Vector3(0, 0, 6))
	await t.wait(0.1)
	t.events.clear()
	hp = target.health()
	t.request("Primary", me_at + Vector3(0, 0, -20))
	await t.wait(0.9)
	t.check(_of("NoteBounce").is_empty() and absf(hp - target.health()) < 0.01 and absf(ally.health() - 200.0) < 0.05, "a note that strikes no one does nothing")

	# --- Chorus: 6 ticks of 2.5 round her current position (incl. herself); the ally walks out after 2 ticks
	_clear(server, [k, target, ally])
	_ready_all(server, k)
	_put(ally, me_at + Vector3(0, 0, 5))
	if ally2 != null:
		_put(ally2, me_at + Vector3(0, 0, -14))
		_set_hp(ally2, 200.0)
	_set_hp(ally, 200.0)
	_set_hp(k, 100.0)
	await t.wait(0.1)
	t.events.clear()
	_beat(k, false)
	t.request("Secondary", me_at)
	await t.wait(1.15)
	_put(ally, me_at + Vector3(0, 0, 14))
	await t.wait(2.2)
	var ticks := _of("ChorusTick")
	t.check(_of("ChorusStarted").size() == 1 and ticks.size() == 6, "Chorus ticks 6 times over 3 s (%d)" % ticks.size())
	t.check(absf(k.health() - 115.0) < 0.05, "she heals 2.5 a tick herself (%.1f)" % k.health())
	t.check(absf(ally.health() - 205.0) < 0.05, "the ally healed while within 9 (2 ticks: %.1f), not after leaving" % ally.health())
	t.check(ally2 == null or absf(ally2.health() - 200.0) < 0.05, "an ally 14 away is not healed")
	t.check(_of("ChorusEnded").filter(func(e): return e.Reason == "Expired").size() == 1, "the song ends after 3 s")
	# on the beat
	_ready_all(server, k)
	_set_hp(k, 100.0)
	t.events.clear()
	_beat(k, true)
	t.request("Secondary", me_at)
	await t.wait(0.6)
	t.check(_of("OnBeat").size() == 1 and absf(k.health() - 103.25) < 0.05, "an On Beat Chorus heals 3.25 a tick (%.2f)" % k.health())
	await t.wait(2.7)
	if ally2 != null:
		_put(ally2, parked)

	# --- Crescendo: herself (the cursor on her): +25% speed, +15% damage dealt; on an ally: Hasted + the bonus
	_clear(server, [k, target, ally])
	_ready_all(server, k)
	_put(ally, me_at + Vector3(0, 0, 30))
	await t.wait(0.1)
	var walk: float = float(k.get_attr("MoveSpeed", 0.0))
	t.events.clear()
	_beat(k, false)
	t.request("Q", me_at)
	await t.wait(0.1)
	var cres := _of("CrescendoStarted")
	t.check(cres.size() == 1 and int(cres[0].Target) == k.cid and absf(float(k.get_attr("MoveSpeed", 0.0)) - walk * 1.25) < 0.05,
		"Crescendo with no ally by the cursor lifts her: speed x1.25 (%.2f of %.2f)" % [float(k.get_attr("MoveSpeed", 0.0)), walk])
	hp = target.health()
	t.request("Primary", base)
	await t.wait(0.6)
	t.check(absf(hp - target.health() - 7.0 * 1.15) < 0.05, "and +15%% damage: a note deals %.2f" % (hp - target.health()))
	await t.wait(2.5)
	t.check(_of("CrescendoEnded").size() == 1 and absf(float(k.get_attr("MoveSpeed", 0.0)) - walk) < 0.05 and server.lyra.damage_bonus(k) == 1.0,
		"after 3 s it ends (speed and damage back)")
	# on an ally, On Beat: 1.325 / 1.195
	_ready_all(server, k)
	_put(ally, me_at + Vector3(8, 0, 4))
	await t.wait(0.1)
	t.events.clear()
	_beat(k, true)
	t.request("Q", ally.global_position)
	await t.wait(0.1)
	cres = _of("CrescendoStarted")
	t.check(cres.size() == 1 and int(cres[0].Target) == ally.cid and ally.status_active("Hasted")
		and absf(float(cres[0].Speed) - 1.325) < 1e-3 and absf(server.lyra.damage_bonus(ally) - 1.195) < 1e-3,
		"On Beat on the ally by the cursor: Hasted x1.325, damage x1.195")
	t.check(server.lyra.crescendo_target(k, k.global_position, 25.0) == ally,
		"the cursor on her with an ally in 25 studs: Crescendo picks the ally (herself only with no ally in range)")
	hp = target.health()
	server.abilities.force_cast(ally, "Discord", base)
	await t.wait(0.4)
	t.check(absf(hp - target.health() - 8.0 * 1.195) < 0.05, "the lifted ally's own hit deals +19.5%% (-%.2f)" % (hp - target.health()))
	await t.wait(2.6)

	# --- Discord: 8 + Slowed to 0.7 in the 10-stud 70 deg cone; one 45 deg off is spared
	_clear(server, [k, target, heavy, ally])
	_ready_all(server, k)
	_put(ally, base + Vector3(0, 0, 30))
	_put(k, base + Vector3(-6, 0, 0))
	_put(heavy, base + Vector3(-6, 0, 0) + Vector3(6, 0, 6.2))
	k.set_facing(Vector3.RIGHT)
	await t.wait(0.1)
	hp = target.health()
	var hp_h := heavy.health()
	t.events.clear()
	_beat(k, false)
	t.request("E", base)
	await t.wait(0.4)
	var strikes := _of("ConeStrike").filter(func(e): return e.AbilityId == "Discord")
	t.check(strikes.size() == 1 and absf(hp - target.health() - 8.0) < 0.05 and absf(hp_h - heavy.health()) < 0.01,
		"Discord: 8 in the cone, the enemy 46 deg off is spared (-%.1f, -%.1f)" % [hp - target.health(), hp_h - heavy.health()])
	t.check(target.status_active("Slowed") and absf(server.state.slow_multiplier(target) - 0.7) < 1e-3, "and slows by 30%% (x%.2f)" % server.state.slow_multiplier(target))
	await t.wait(1.6)
	_ready_all(server, k)
	hp = target.health()
	t.events.clear()
	_beat(k, true)
	t.request("E", base)
	await t.wait(0.4)
	t.check(absf(hp - target.health() - 10.4) < 0.05 and absf(server.state.slow_multiplier(target) - 0.61) < 1e-3,
		"On Beat: 10.4 and a 39%% slow (-%.2f, x%.2f)" % [hp - target.health(), server.state.slow_multiplier(target)])
	await t.wait(1.6)

	# --- Grand Finale: 1.5 s rooted channel, then heal 40 + shield 30 to allies in 15, enemies knocked 4 studs
	_clear(server, [k, target, heavy, ally])
	_ready_all(server, k)
	_put(heavy, base + Vector3(0, 0, 30))
	_put(k, base + Vector3(-8, 0, 0))
	_put(ally, base + Vector3(-8, 0, 7))
	_set_hp(k, 100.0)
	_set_hp(ally, 200.0)
	await t.wait(0.1)
	var t_from := target.global_position
	stats.Disables = 0.0
	stats.Healing = 0.0
	t.events.clear()
	_beat(k, false)
	t.request("R", k.global_position)
	await t.wait(0.5)
	t.check(k.status_active("Casting") and float(k.get_attr("MoveSpeed", 1.0)) < 0.01 and _of("FinaleBlast").is_empty(), "channelling: rooted, no finale yet")
	await t.wait(1.2)
	var blasts := _of("FinaleBlast")
	t.check(blasts.size() == 1 and (blasts[0].Healed as Array).has(ally.cid) and (blasts[0].Healed as Array).has(k.cid), "after 1.5 s the finale rings out")
	t.check(absf(k.health() - 140.0) < 0.05 and absf(ally.health() - 240.0) < 0.05, "allies (her too) heal 40 (%.1f, %.1f)" % [k.health(), ally.health()])
	t.check(absf(float(ally.get_attr("Shield", 0.0)) - 30.0) < 0.05 and absf(float(k.get_attr("Shield", 0.0)) - 30.0) < 0.05, "and wear a 30 shield")
	var moved := Geo.flat(target.global_position - t_from)
	t.check((blasts[0].Knocked as Array).has(target.cid) and absf(moved.length() - 4.0) < 0.4 and moved.normalized().x > 0.9,
		"the enemy is blown 4 studs straight away (%.2f)" % moved.length())
	t.check(stats.Disables >= 1.0, "the knockback is credited as a disable (%.0f)" % stats.Disables)
	await t.wait(4.1)
	t.check(float(ally.get_attr("Shield", 0.0)) < 0.01, "the shield is gone after 4 s")
	# On Beat: 52 / 39
	_clear(server, [k, target, ally])
	_ready_all(server, k)
	_put(target, base)
	_set_hp(k, 100.0)
	await t.wait(0.1)
	t.events.clear()
	_beat(k, true)
	t.request("R", k.global_position)
	await t.wait(1.7)
	t.check(_of("FinaleBlast").size() == 1 and absf(k.health() - 152.0) < 0.05 and absf(float(k.get_attr("Shield", 0.0)) - 39.0) < 0.05,
		"On Beat: heal 52, shield 39 (%.1f, %.1f)" % [k.health(), float(k.get_attr("Shield", 0.0))])
	# a stun breaks the channel
	_clear(server, [k, target])
	_ready_all(server, k)
	_put(target, base)
	t.events.clear()
	t.request("R", k.global_position)
	await t.wait(0.5)
	server.combat.apply_status(target, k, "Stunned", 0.3)
	await t.wait(1.4)
	t.check(_of("FinaleBlast").is_empty() and _of("Interrupted").size() >= 1, "a stun breaks the channel")

	# --- Waltz: swap with a rooted ally caught inside a Labyrinth ring -- out, not hit by the ring, still rooted
	_clear(server, [k, target, heavy, ally])
	_ready_all(server, k)
	var ring_at := base + Vector3(0, 0, 30)
	_put(heavy, ring_at)
	_put(ally, ring_at + Vector3(3, 0, 0))
	var lyra_at := ring_at + Vector3(15, 0, 0)
	_put(k, lyra_at)
	await t.wait(0.15)
	server.ariadne.labyrinth({"Caster": heavy, "Definition": Defs.ability("Labyrinth")})
	server.combat.apply_status(heavy, ally, "Rooted", 3.0)
	await t.wait(0.15)
	var ally_at := ally.global_position
	var ally_hp := ally.health()
	t.events.clear()
	t.request("Space", ally_at + Vector3(1, 0, 1))
	await t.wait(0.1)
	t.check(_of("WaltzSwap").size() == 1 and int(_of("WaltzSwap")[0].Partner) == ally.cid and _of("Dash").filter(func(e): return e.AbilityId == "Waltz").is_empty(),
		"Waltz at the ally by the cursor: a swap, not a dash")
	await t.wait(0.35)
	t.check(Geo.flat(ally.global_position - lyra_at).length() < 0.3 and Geo.flat(k.global_position - ally_at).length() < 0.3,
		"they swapped places (ally %.2f, Lyra %.2f off)" % [Geo.flat(ally.global_position - lyra_at).length(), Geo.flat(k.global_position - ally_at).length()])
	var caught := _of("LabyrinthCaught")
	t.check(caught.is_empty() and absf(ally.health() - ally_hp) < 0.01, "the ring does not catch the swap (out or in): %d catches" % caught.size())
	t.check(ally.status_active("Rooted"), "the swap keeps the ally's root (positions only)")
	for ring in server.ariadne.labyrinths_of(heavy):
		server.ariadne._end_labyrinth(ring, "Test")
	await t.wait(0.3)
	# no swap with an Unstoppable ally: the plain 7-stud dash toward the cursor
	_clear(server, [k, ally])
	_ready_all(server, k)
	_put(k, lyra_at)
	_put(ally, lyra_at + Vector3(10, 0, 0))
	server.state.apply(ally, "Unstoppable", 2.0)
	await t.wait(0.1)
	t.events.clear()
	t.request("Space", ally.global_position)
	await t.wait(0.1)
	var dashes := _of("Dash").filter(func(e): return e.AbilityId == "Waltz")
	var dv: Vector3 = Geo.flat(dashes[0].To - dashes[0].From) if dashes.size() == 1 else Vector3.ZERO
	t.check(_of("WaltzSwap").is_empty() and dashes.size() == 1 and absf(dv.length() - 7.0) < 0.3 and dv.normalized().x > 0.95,
		"an Unstoppable ally is not swapped: she dances 7 studs toward the cursor (%.1f)" % dv.length())
	server.state.remove(ally, "Unstoppable")
	await t.wait(0.4)
	# no ally near the cursor at all: the dash
	_ready_all(server, k)
	_put(k, lyra_at)
	_put(ally, lyra_at + Vector3(0, 0, 25))
	await t.wait(0.1)
	t.events.clear()
	t.request("Space", lyra_at + Vector3(-12, 0, 0))
	await t.wait(0.1)
	dashes = _of("Dash").filter(func(e): return e.AbilityId == "Waltz")
	dv = Geo.flat(dashes[0].To - dashes[0].From) if dashes.size() == 1 else Vector3.ZERO
	t.check(_of("WaltzSwap").is_empty() and dashes.size() == 1 and absf(dv.length() - 7.0) < 0.3 and dv.normalized().x < -0.95,
		"no ally by the cursor: the 7-stud dash (%.1f)" % dv.length())
	await t.wait(0.4)
	# rooted herself: no Waltz at all
	_ready_all(server, k)
	server.state.apply(k, "Rooted", 0.5)
	t.events.clear()
	t.request("Space", lyra_at + Vector3(12, 0, 0))
	await t.wait(0.1)
	t.check(_of("Dash").is_empty() and _of("WaltzSwap").is_empty(), "rooted, she cannot waltz")
	await t.wait(0.5)

	_clear(server, [k, target, heavy, ally, ally2])
	for c in homes:
		_put(c, homes[c])
	_put(k, before)
