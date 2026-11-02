class_name OrenChecks
extends RefCounted
## Oren, the Inkblade's server checks, run by tests/server_test.gd (practice range, the real request pipeline):
## ink strokes stacking to 3 and fading after 4s, Riposte blocking + countering in range (stun + 3 strokes) and
## only blocking out of range, Ink Lunge cutting through (damage + strokes) and its recast snapping back, Seal's
## damage per stroke / 3-stroke stun / half refund at 0, Final Calligraphy hitting up to 4 (invulnerable while it
## runs, sealing the 3-stroke ones) and Ink Step's pool slowing 30% (and 0.5s after).

var t # the server test node (check / wait / request / dummy / me / events)


func _init(test) -> void:
	t = test


func _of(kind: String) -> Array:
	return t.events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


func _heal(c: Combatant, hp := 220.0) -> void:
	c.set_attr("MaxHealth", hp)
	c.set_attr("Health", hp)


func _put(c: Combatant, p: Vector3) -> void:
	c.global_position = Vector3(p.x, c.global_position.y, p.z)


func _clear(server: Server, list: Array) -> void:
	for c in list:
		for s in ["Stunned", "Slowed", "Rooted", "Invulnerable", "Dashing"]:
			server.state.remove(c, s)
		server.oren.set_strokes(c, 0, null)
		# top up between checks, so the harder combo cannot drain a dummy into a respawn
		var full: float = maxf(float(c.get_attr("BaseMaxHealth", 0.0)), float(c.get_attr("MaxHealth", 0.0)))
		c.set_attr("MaxHealth", full)
		c.set_attr("Health", full)


func run(_ally: Combatant, target: Combatant) -> void:
	var before: Vector3 = t.me().global_position
	Net.request("SelectChampion", ["Oren"])
	await t.wait(0.2)
	var o: Combatant = t.me()
	t.check(o != null and o.champion_id == "Oren" and absf(float(o.get_attr("MaxHealth", 0.0)) - 220.0) < 0.5, "playing Oren (220 HP)")
	var server: Server = t.server
	var heavy: Combatant = t.dummy("Heavy Dummy")
	var strafer: Combatant = t.dummy("Strafing Dummy")
	var shooter: Combatant = null
	for c in t.world.combatant_list():
		if c.display_name == "Shooter Dummy":
			shooter = c
			break
	var homes := {}
	var lives := {}
	for c in [o, target, heavy, strafer, shooter]:
		homes[c] = c.global_position
		lives[c] = [c.get_attr("MaxHealth"), c.get_attr("Health")]
	var stats := {"Disables": 0.0}
	server.combat.stat_listeners.append(func(source, stat, amount, _t):
		if source == t.me() and stats.has(stat):
			stats[stat] += amount)
	var base: Vector3 = target.global_position
	_heal(o)
	_clear(server, [target, heavy, strafer, shooter])

	# --- Brushstroke: 10 / 10 / 15, a stroke per hit, max 3, fading 4s after the last
	_put(o, base + Vector3(3, 0, 0))
	var hp: float = target.health()
	var counts := []
	for i in range(4):
		t.request("Primary", base)
		await t.wait(0.5 if i < 2 else 0.95)
		counts.append(server.oren.strokes(target))
	t.check(counts == [1, 2, 3, 3] and int(target.get_attr("InkStrokes", 0)) == 3,
		"strokes stack 1, 2, 3 and stop at 3 (%s, attr %s)" % [str(counts), str(target.get_attr("InkStrokes"))])
	t.check(absf(hp - target.health() - 45.0) < 0.6, "the combo deals 10 + 10 + 15 (+10 restart): -%.0f" % (hp - target.health()))
	await t.wait(3.0)
	t.check(server.oren.strokes(target) == 3, "strokes still up 3s after the last hit")
	await t.wait(1.2)
	t.check(server.oren.strokes(target) == 0 and target.get_attr("InkStrokes") == null, "strokes fade 4s after the last stroke")

	# --- Riposte: a melee hit on the stance is blocked; the attacker is dashed to, cut 14, stunned 1s, strokes -> 3
	await t.wait(0.6)
	_heal(o)
	_put(o, base + Vector3(3, 0, 0))
	o.set_facing(Vector3.LEFT)
	t.events.clear()
	hp = target.health()
	var my_hp: float = o.health()
	t.request("Secondary", base)
	await t.wait(0.05)
	t.check(o.status_active("Countering"), "Riposte stance up")
	server.abilities.force_cast(target, "ShadeCombo", o.global_position)
	await t.wait(0.4)
	var ripostes := _of("Riposte")
	t.check(ripostes.size() == 1 and ripostes[0].InRange and absf(o.health() - my_hp) < 0.1,
		"the hit is blocked and countered (%d ripostes, my hp -%.0f)" % [ripostes.size(), my_hp - o.health()])
	t.check(absf(hp - target.health() - 14.0) < 0.6 and target.status_active("Stunned") and server.oren.strokes(target) == 3,
		"the counter cuts 14 (-%.0f), stuns (%s) and fills strokes to 3 (%d)" % [hp - target.health(), target.status_active("Stunned"), server.oren.strokes(target)])
	# out of range: a projectile from 20 studs is only blocked
	_clear(server, [target, heavy])
	await t.wait(0.4)
	server.cooldowns.reset(o, "Secondary", Net.my_id())
	_put(o, base + Vector3(3, 0, 0))
	_put(heavy, base + Vector3(24, 0, 0))
	t.events.clear()
	hp = heavy.health()
	my_hp = o.health()
	var stand: Vector3 = o.global_position
	t.request("Secondary", heavy.global_position)
	await t.wait(0.05)
	server.abilities.force_cast(heavy, "ArcaneBolt", o.global_position)
	await t.wait(0.5)
	ripostes = _of("Riposte")
	t.check(ripostes.size() == 1 and not ripostes[0].InRange and absf(o.health() - my_hp) < 0.1 and absf(heavy.health() - hp) < 0.1
		and Geo.flat(o.global_position - stand).length() < 0.5,
		"out of range: only the block (%d ripostes, in range %s, heavy -%.0f)" % [ripostes.size(), str(ripostes[0].InRange) if not ripostes.is_empty() else "-", hp - heavy.health()])
	# a whiffed stance keeps its full cooldown
	await t.wait(0.4)
	server.cooldowns.reset(o, "Secondary", Net.my_id())
	t.request("Secondary", base)
	await t.wait(0.8)
	var left: float = server.cooldowns.get_ready_at(o, "Secondary") - Sched.clock()
	t.check(left > 7.0, "a whiffed Riposte keeps its cooldown (%.1fs left)" % left)

	# --- Ink Lunge: through two enemies, 8 + a stroke each; the recast snaps back to the start
	_clear(server, [target, heavy])
	var start := base + Vector3(-3, 0, 0)
	_put(o, start)
	_put(heavy, base + Vector3(3.5, 0, 0.6))
	t.events.clear()
	hp = target.health()
	var heavy_hp: float = heavy.health()
	t.request("Q", base + Vector3(20, 0, 0))
	await t.wait(0.4)
	var dashes := _of("Dash")
	t.check(absf(hp - target.health() - 8.0) < 0.6 and absf(heavy_hp - heavy.health() - 8.0) < 0.6
		and server.oren.strokes(target) == 1 and server.oren.strokes(heavy) == 1 and _of("LungeCut").size() == 2,
		"the lunge cuts both (-%.0f, -%.0f, strokes %d/%d)" % [hp - target.health(), heavy_hp - heavy.health(), server.oren.strokes(target), server.oren.strokes(heavy)])
	var to: Vector3 = dashes[0].To if not dashes.is_empty() else start
	t.check(absf(Geo.flat(to - start).length() - 9.0) < 0.6, "it lunges 9 studs (%.1f)" % Geo.flat(to - start).length())
	_put(o, to) # (a client moves its own body)
	await t.wait(0.5)
	t.events.clear()
	t.request("Q", base + Vector3(20, 0, 0))
	await t.wait(0.1)
	dashes = _of("Dash")
	t.check(not dashes.is_empty() and dashes[0].Teleport and Geo.flat(o.global_position - start).length() < 0.6,
		"the recast snaps back to the start (%.1f away)" % Geo.flat(o.global_position - start).length())

	# --- Seal: 6 per stroke, strokes consumed; 3 strokes also stun 1.5s; none -> half the cooldown back
	_clear(server, [target, heavy])
	_put(heavy, homes[heavy])
	_put(o, base + Vector3(4, 0, 0))
	server.oren.set_strokes(target, 1, o)
	hp = target.health()
	t.events.clear()
	t.request("E", base)
	await t.wait(0.35)
	t.check(absf(hp - target.health() - 6.0) < 0.6 and server.oren.strokes(target) == 0 and not target.status_active("Stunned"),
		"a 1-stroke seal deals 6, consumes it, no stun (-%.0f)" % (hp - target.health()))
	server.cooldowns.reset(o, "E", Net.my_id())
	server.oren.set_strokes(target, 3, o)
	hp = target.health()
	t.request("E", base)
	await t.wait(0.35)
	t.check(absf(hp - target.health() - 18.0) < 0.6 and target.status_active("Stunned") and _of("Sealed").size() == 2,
		"a 3-stroke seal deals 18 and stuns (-%.0f, stunned %s)" % [hp - target.health(), target.status_active("Stunned")])
	server.state.remove(target, "Stunned")
	server.cooldowns.reset(o, "E", Net.my_id())
	hp = target.health()
	t.request("E", base)
	await t.wait(0.35)
	left = server.cooldowns.get_ready_at(o, "E") - Sched.clock()
	t.check(absf(hp - target.health()) < 0.1 and _of("SealFizzled").size() == 1 and left > 3.2 and left < 4.2,
		"no strokes: nothing, half the cooldown back (%.1fs left)" % left)

	# --- Final Calligraphy: up to 4 within 12 (nearest first), invulnerable throughout, 18 each together, 3 strokes sealed
	_heal(o)
	var centre := base + Vector3(0, 0, 0)
	_put(o, centre)
	var brawlers: Array = t.world.combatant_list().filter(func(c): return c.display_name == "Brawler Dummy")
	var brawler: Combatant = brawlers[1]
	var five: Array = [target, heavy, strafer, brawlers[0], brawler]
	for c in brawlers:
		homes[c] = c.global_position
		lives[c] = [c.get_attr("MaxHealth"), c.get_attr("Health")]
	_clear(server, five)
	var spots := [Vector3(4, 0, 0), Vector3(-5, 0, 2), Vector3(0, 0, 6), Vector3(3, 0, -8), Vector3(10, 0, 5)]
	for i in range(five.size()):
		_heal(five[i], 2000.0)
		_put(five[i], centre + spots[i])
	server.oren.set_strokes(heavy, 3, o)
	t.events.clear()
	t.request("R", centre + Vector3(4, 0, 0))
	await t.wait(0.45)
	var started := _of("FinalStarted")
	my_hp = o.health()
	server.combat.apply_damage(o, 30.0, target, "Test")
	t.check(not started.is_empty() and started[0].Targets.size() == 4 and not started[0].Targets.has(brawler.cid) and o.status_active("Invulnerable"),
		"Final picks the 4 nearest (%s) and he is invulnerable (took %.0f)" % [str(started[0].Targets) if not started.is_empty() else "-", my_hp - o.health()])
	t.check(absf(my_hp - o.health()) < 0.1, "no damage lands on him during the flickers")
	var hps := {}
	for c in five:
		hps[c] = c.health()
	await t.wait(0.95)
	var done := _of("FinalCompleted")
	var all_hit := true
	for c in five.slice(0, 4):
		all_hit = all_hit and absf(hps[c] - c.health() - 18.0) < 0.6
	t.check(done.size() == 1 and done[0].Hits.size() == 4 and all_hit and absf(hps[brawler] - brawler.health()) < 0.1,
		"every cut lands together, 18 each, the fifth untouched (%d hits)" % (done[0].Hits.size() if not done.is_empty() else 0))
	t.check(not done.is_empty() and done[0].Sealed == [heavy.cid] and heavy.status_active("Stunned") and server.oren.strokes(heavy) == 0,
		"the 3-stroke enemy is sealed: stunned, strokes consumed")
	t.check(Geo.flat(o.global_position - centre).length() < 0.5 and not o.status_active("Invulnerable"), "he ends where he cast it, vulnerable again")
	_clear(server, five)

	# --- Ink Step: a 3-stud pool at the start for 3s; 30% slow inside and 0.5s after
	server.cooldowns.reset_all(o, Net.my_id())
	_put(o, centre)
	for c in five:
		_put(c, homes[c])
	t.events.clear()
	t.request("Space", centre + Vector3(10, 0, 0))
	await t.wait(0.1)
	var pools := _of("InkPool")
	dashes = _of("Dash")
	t.check(pools.size() == 1 and absf(float(pools[0].Radius) - 3.0) < 0.01 and Geo.flat(pools[0].Position - centre).length() < 0.5
		and not dashes.is_empty() and absf(Geo.flat(dashes[0].To - centre).length() - 7.0) < 0.6,
		"Ink Step blinks 7 and leaves a 3-stud pool at the start")
	_put(target, centre + Vector3(1.5, 0, 0))
	await t.wait(0.35)
	t.check(target.status_active("Slowed") and absf(server.state.slow_multiplier(target) - 0.7) < 0.01,
		"wading in the pool slows 30%% (multiplier %.2f)" % server.state.slow_multiplier(target))
	_put(target, centre + Vector3(9, 0, 0))
	await t.wait(0.3)
	t.check(target.status_active("Slowed"), "still slowed just after wading out")
	await t.wait(0.8)
	t.check(not target.status_active("Slowed"), "the slow lapses after leaving")
	t.check(stats.Disables >= 3.0, "his stuns and slows count as disables (%.0f)" % stats.Disables)
	await t.wait(2.0)
	t.check(_of("InkPoolEnded").size() == 1, "the pool dries after 3s")

	_clear(server, five)
	for c in five:
		_put(c, homes[c])
		c.set_attr("MaxHealth", lives[c][0])
		c.set_attr("Health", lives[c][0])
	# back in the shooters' sight for the next check (server_test: the dummies fight back)
	_put(o, shooter.global_position + Vector3(0, 0, 22) if shooter != null else before)
