class_name KhepriChecks
extends RefCounted
## Khepri, the Dunewarden's server checks, run by tests/server_test.gd (practice range, the real request pipeline):
## Sand Armour (20 a time, stacking to 40, damage restarting the clock, credited as Protection), the maul combo
## (12 then 16 with a 2-stud knockback), Sandwall (blocks movement, sight and projectiles from both teams, knocks up
## the enemy it rises under, gone after 3s), Dune Shell (40% less for him, 20% for allies in 8 studs, none beyond),
## Sinkhole (0.6s late, then 2s of pull + 50% slow + 10/s), Rolling Sun (unstoppable, 20 + stun + knock aside, once
## per enemy) and Sand Surge (the first enemy carried 5 studs).

var t # the server test node (check / wait / request / dummy / me / events)


func _init(test) -> void:
	t = test


func _of(kind: String) -> Array:
	return t.events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


func _put(c, p: Vector3) -> void:
	if not is_instance_valid(c):
		return
	c.global_position = Vector3(p.x, c.global_position.y, p.z)


## The living combatant(s) called `name` (a killed dummy lingers, hidden, before it is freed and respawned).
func _living(name: String) -> Array:
	var out := []
	for c in t.world.combatant_list():
		if c.display_name == name and c.alive and not c.removed:
			out.append(c)
	return out


func _top_up(c: Combatant) -> void:
	var full: float = maxf(float(c.get_attr("BaseMaxHealth", 0.0)), float(c.get_attr("MaxHealth", 0.0)))
	c.set_attr("MaxHealth", full)
	c.set_attr("Health", full)


func _clear(server: Server, list: Array) -> void:
	for c in list:
		if not is_instance_valid(c):
			continue
		for s in ["Stunned", "Slowed", "Rooted", "Invulnerable", "Dashing", "Rolling", "Unstoppable"]:
			server.state.remove(c, s)
		_top_up(c)


## Strips his passive shield (so damage checks see plain numbers) and holds the clock off for a while.
func _no_armour(server: Server, k: Combatant) -> void:
	var entry = server.khepri._armour.get(k.cid)
	if entry != null:
		for layer in entry.Layers:
			layer.Amount = 0.0
		entry.Next = Sched.clock() + 1000.0
	k.set_attr("Shield", 0.0)


func run(_ally: Combatant, _target: Combatant) -> void:
	var before: Vector3 = t.me().global_position
	Net.request("SelectChampion", ["Khepri"])
	await t.wait(0.2)
	var k: Combatant = t.me()
	t.check(k != null and k.champion_id == "Khepri" and absf(float(k.get_attr("MaxHealth", 0.0)) - 280.0) < 0.5, "playing Khepri (280 HP)")
	var server: Server = t.server
	var target: Combatant = t.dummy("Target Dummy")
	var heavy: Combatant = t.dummy("Heavy Dummy")
	var shooter: Combatant = _living("Shooter Dummy")[0]
	var allies := _living("Ally Dummy")
	var homes := {}
	for c in [target, heavy, shooter] + allies:
		homes[c] = c.global_position
	var stats := {"Disables": 0.0, "Shielding": 0.0}
	server.combat.stat_listeners.append(func(source, stat, amount, _t):
		if source == t.me() and stats.has(stat):
			stats[stat] += amount)
	# a quiet corner far from the shooters
	var base: Vector3 = homes[target]
	_put(k, base + Vector3(-4, 0, 0))
	_clear(server, [k, target, heavy])

	# --- Sand Armour: 20 every 5s out of combat, up to 40; damage restarts the clock; absorbed = Protection
	_no_armour(server, k)
	var entry = server.khepri._armour.get(k.cid)
	t.check(entry != null, "his Sand Armour is tracked")
	entry.Next = Sched.clock()
	await t.wait(0.15)
	t.check(absf(server.khepri.armour(k) - 20.0) < 0.1 and int(k.get_attr("SandArmour", 0)) == 1, "a 20 plate shield forms (%.0f, level %s)" % [server.khepri.armour(k), str(k.get_attr("SandArmour"))])
	await t.wait(2.0)
	t.check(absf(server.khepri.armour(k) - 20.0) < 0.1, "no more until 5s have passed (%.0f)" % server.khepri.armour(k))
	await t.wait(3.2)
	t.check(absf(server.khepri.armour(k) - 40.0) < 0.1 and int(k.get_attr("SandArmour", 0)) == 2, "5s later it stacks to 40 (%.0f)" % server.khepri.armour(k))
	entry.Next = Sched.clock()
	await t.wait(0.15)
	t.check(absf(server.khepri.armour(k) - 40.0) < 0.1, "capped at 40 (%.0f)" % server.khepri.armour(k))
	var hp: float = k.health()
	t.events.clear()
	server.combat.apply_damage(k, 25.0, target, "Test")
	await t.wait(0.05)
	t.check(absf(server.khepri.armour(k) - 15.0) < 0.1 and absf(k.health() - hp) < 0.1 and int(k.get_attr("SandArmour", 0)) == 1,
		"a 25 hit breaks a plate: 15 left, no health lost (level %s)" % str(k.get_attr("SandArmour")))
	t.check(float(entry.Next) - Sched.clock() > 4.8, "taking damage restarts the 5s clock (%.1fs)" % (float(entry.Next) - Sched.clock()))
	t.check(stats.Shielding >= 24.9, "what the plates absorb counts as his Protection (%.0f)" % stats.Shielding)
	t.check(not _of("SandArmour").is_empty(), "plate levels are replicated (SandArmour events)")

	# --- Scarab Maul: 12, then 16 with a 2-stud knockback
	_no_armour(server, k)
	_clear(server, [target])
	_put(target, base)
	_put(k, base + Vector3(-3.5, 0, 0))
	k.set_facing(Vector3.RIGHT)
	hp = target.health()
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.8)
	t.check(absf(hp - target.health() - 12.0) < 0.6, "the sweep hits for 12 (-%.0f)" % (hp - target.health()))
	hp = target.health()
	var at: Vector3 = target.global_position
	t.request("Primary", target.global_position)
	await t.wait(0.9)
	var pushes := _of("ForcedMovement").filter(func(e): return e.Target == target.cid)
	var moved := Geo.flat(target.global_position - at)
	t.check(absf(hp - target.health() - 16.0) < 0.6, "the slam hits for 16 (-%.0f)" % (hp - target.health()))
	t.check(pushes.size() == 1 and absf(moved.length() - 2.0) < 0.5 and moved.x > 0.0, "the slam knocks back 2 studs (%.2f)" % moved.length())

	# --- Sandwall: 8 studs at the cursor square to the aim, 3s; blocks movement, sight and both teams' shots
	await t.wait(1.2)
	_clear(server, [target])
	var p: Vector3 = base + Vector3(-12, 0, 0)
	_put(k, p)
	k.set_facing(Vector3.RIGHT)
	var line: Vector3 = p + Vector3(9, 0, 0)
	_put(target, line)
	t.events.clear()
	t.request("Secondary", line)
	await t.wait(0.4)
	var raised := _of("SandwallRaised")
	var y: float = Config.ARENA.FloorY + 1.5
	t.check(raised.size() == 1 and Geo.flat(raised[0].Position - line).length() < 0.5, "the wall rises at the cursor")
	t.check(target.status_active("Stunned") and _of("KnockedUp").size() == 1, "the enemy on its line is knocked up (Stunned 0.5s)")
	t.check(not KhepriService.on_arc(raised[0], target.global_position, 0.6) if not raised.is_empty() else false,
		"and pushed off the wall's line")
	t.check(ArenaQuery.is_blocked(Vector3(p.x + 5, y, p.z), Vector3(p.x + 13, y, p.z)), "the wall blocks sight")
	var sweep := ArenaQuery.resolve_sweep(Vector3(p.x + 4, y, p.z), Vector3.RIGHT, 12.0, Config.COMBAT.CharacterRadius)
	t.check(sweep.x - (p.x + 4) < 4.5, "the wall stops movement (%.1f of 12 studs)" % (sweep.x - (p.x + 4)))
	# an enemy shot at him from behind it, and an ally's shot out through it, both stop on it
	_put(k, p + Vector3(3, 0, 0))
	shooter = _living("Shooter Dummy")[0]
	allies = _living("Ally Dummy")
	print("khepri wall shots: shooter %s ally %s" % [shooter.alive, allies[0].alive])
	_put(heavy, p + Vector3(15, 0, 0))
	_put(shooter, p + Vector3(15, 0, 3))
	var my_hp: float = k.health()
	var heavy_hp: float = heavy.health()
	server.abilities.force_cast(shooter, "ArcaneBolt", k.global_position)
	_put(allies[0], p + Vector3(2, 0, -2))
	await t.wait(0.05)
	server.abilities.force_cast(allies[0], "ArcaneBolt", heavy.global_position)
	await t.wait(1.0)
	t.check(absf(k.health() - my_hp) < 0.1, "an enemy shot stops on the wall (him -%.0f)" % (my_hp - k.health()))
	t.check(absf(heavy.health() - heavy_hp) < 0.1, "an allied shot stops on it too (heavy -%.0f)" % (heavy_hp - heavy.health()))
	await t.wait(1.8)
	t.check(_of("SandwallLowered").size() == 1 and not ArenaQuery.is_blocked(Vector3(p.x + 5, y, p.z), Vector3(p.x + 13, y, p.z)), "it crumbles after 3s")
	_put(shooter, homes.get(shooter, shooter.global_position))
	_put(heavy, homes[heavy])

	# --- Dune Shell: him 40% less, an ally in 8 studs 20% less, one beyond nothing
	allies = _living("Ally Dummy")
	_clear(server, [k] + allies)
	_no_armour(server, k)
	_put(k, base + Vector3(-4, 0, 0))
	_put(allies[0], k.global_position + Vector3(0, 0, 5))
	_put(allies[1], k.global_position + Vector3(0, 0, 16))
	stats.Shielding = 0.0
	t.events.clear()
	t.request("Q", k.global_position + Vector3.RIGHT)
	await t.wait(0.1)
	var shells := _of("DuneShell")
	t.check(shells.size() == 1 and shells[0].Allies.has(allies[0].cid) and not shells[0].Allies.has(allies[1].cid), "the shell closes, coating the near ally only")
	var hps := [k.health(), allies[0].health(), allies[1].health()]
	for c in [k, allies[0], allies[1]]:
		server.combat.apply_damage(c, 50.0, target, "Test")
	t.check(absf(hps[0] - k.health() - 30.0) < 0.2, "he takes 40%% less (-%.0f of 50)" % (hps[0] - k.health()))
	t.check(absf(hps[1] - allies[0].health() - 40.0) < 0.2, "the near ally takes 20%% less (-%.0f)" % (hps[1] - allies[0].health()))
	t.check(absf(hps[2] - allies[1].health() - 50.0) < 0.2, "the far ally takes it all (-%.0f)" % (hps[2] - allies[1].health()))
	t.check(stats.Shielding >= 29.5, "the damage it prevents is his Protection (%.0f, 30 from these hits)" % stats.Shielding)
	await t.wait(3.1)
	hp = k.health()
	server.combat.apply_damage(k, 10.0, target, "Test")
	t.check(absf(hp - k.health() - 10.0) < 0.2 and _of("DuneShellEnded").size() == 1, "after 3s it is gone")
	_clear(server, [k] + allies)
	for c in allies:
		_put(c, homes.get(c, c.global_position))

	# --- Sinkhole: 0.6s late, then 2s of pull toward the centre, 50% slow and 10/s
	_clear(server, [target])
	_no_armour(server, k)
	var centre: Vector3 = base
	_put(k, centre + Vector3(-12, 0, 0))
	_put(target, centre + Vector3(3.8, 0, 0))
	hp = target.health()
	t.events.clear()
	t.request("E", centre)
	await t.wait(0.5)
	t.check(_of("SinkholeMarked").size() == 1 and _of("SinkholeOpened").is_empty() and not target.status_active("Slowed"), "nothing for the first 0.6s")
	await t.wait(0.45)
	t.check(_of("SinkholeOpened").size() == 1 and target.status_active("Slowed") and absf(server.state.slow_multiplier(target) - 0.5) < 0.01,
		"then it opens and slows 50%% (multiplier %.2f)" % server.state.slow_multiplier(target))
	await t.wait(0.7)
	var gap := Geo.flat(target.global_position - centre).length()
	t.check(gap < 2.9, "enemies are dragged toward the centre (3.8 -> %.1f studs)" % gap)
	await t.wait(1.2)
	var lost: float = hp - target.health()
	t.check(lost > 17.0 and lost < 21.5, "10 damage a second for 2s (-%.1f)" % lost)
	t.check(_of("SinkholeClosed").size() == 1, "it fills back in after 2s")

	# --- Rolling Sun: unstoppable, 20 + stun + knock aside, once per enemy; ends after 2.5s
	await t.wait(0.6)
	_clear(server, [target, heavy])
	var start: Vector3 = base + Vector3(-9, 0, 0)
	_put(k, start)
	_put(target, base)
	k.set_facing(Vector3.RIGHT)
	hp = target.health()
	stats.Disables = 0.0
	t.events.clear()
	t.request("R", base + Vector3(20, 0, 0))
	await t.wait(0.05)
	t.check(k.status_active("Rolling") and k.status_active("Unstoppable") and _of("RollStarted").size() == 1, "he curls up and rolls, unstoppable")
	t.check(not server.combat.apply_status(target, k, "Stunned", 1.0) and not k.status_active("Stunned"), "crowd control does not take")
	var at_k: Vector3 = k.global_position
	server.forced.push(k, Vector3.BACK, 4.0, 0.2, target)
	await t.wait(0.25)
	t.check(Geo.flat(k.global_position - at_k).length() < 0.3, "nor does forced movement")
	# a client drives a player's own body: roll him along the line as his would (8 studs/s)
	var rolled := {"T": 0.0}
	while k.status_active("Rolling") and rolled.T < 3.0:
		await t.wait(0.033)
		rolled.T += 0.033
		k.global_position += Vector3.RIGHT * 8.0 * 0.033
	var hits := _of("RollHit")
	t.check(hits.size() == 1 and hits[0].Target == target.cid and absf(hp - target.health() - 20.0) < 0.6, "the enemy run over takes 20, once (%d hits, -%.0f)" % [hits.size(), hp - target.health()])
	t.check(not hits.is_empty() and hits[0].Stunned, "and is stunned 0.75s")
	var aside := _of("ForcedMovement").filter(func(e): return e.Target == target.cid)
	t.check(aside.size() == 1 and absf(Geo.flat(aside[0].To - aside[0].From).normalized().dot(Vector3.RIGHT)) < 0.75, "and knocked aside")
	t.check(_of("RollEnded").size() == 1 and not k.status_active("Rolling") and not k.status_active("Unstoppable") and rolled.T + 0.3 > 2.3 and rolled.T + 0.3 < 2.8,
		"the roll ends after 2.5s (%.2fs)" % (rolled.T + 0.3))

	# --- Sand Surge: 8 studs; the first enemy is carried 5 studs with him
	await t.wait(0.9)
	_clear(server, [target, k])
	_put(target, base)
	_put(k, base + Vector3(-4, 0, 0))
	k.set_facing(Vector3.RIGHT)
	at = target.global_position
	t.events.clear()
	t.request("Space", base + Vector3(10, 0, 0))
	await t.wait(0.7)
	var carried := _of("ForcedMovement").filter(func(e): return e.Target == target.cid)
	moved = Geo.flat(target.global_position - at)
	t.check(_of("Dash").size() == 1 and carried.size() == 1, "the surge meets the enemy and carries it")
	t.check(absf(moved.length() - 5.0) < 0.8 and moved.x > 0.0, "carried 5 studs along (%.1f)" % moved.length())
	t.check(stats.Disables >= 2.0, "his knock-ups, stuns, slows, drags and carries count as disables (%.0f)" % stats.Disables)

	_clear(server, [target, heavy, k] + allies)
	for c in homes:
		_put(c, homes[c])
	for c in _living("Ally Dummy"):
		_top_up(c)
	_no_armour(server, k)
	# back in the shooters' sight for the next check (server_test: the dummies fight back)
	_put(k, shooter.global_position + Vector3(0, 0, 22) if shooter != null else before)
