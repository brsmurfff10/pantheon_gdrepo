class_name BalanceChecks
extends RefCounted
## The 2026-11-02 balance pass's server checks, run by tests/server_test.gd (practice range, the real request
## pipeline): Vex's Starshard root immunity, Korrin's Blaze Rush damage by distance, Nyx's bouncing dagger
## (onto a second enemy and the orb) and her post-counter bonus, Bront's fading leap snare, Liora's cleanse
## taking Vex's charges, Sanctuary at any range and Tumble toward the cursor.

var t # the server test node (check / wait / request / dummy / me / events)


func _init(test) -> void:
	t = test


func _of(kind: String) -> Array:
	return t.events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


func _put(c: Combatant, p: Vector3) -> void:
	c.global_position = Vector3(p.x, c.global_position.y, p.z)


func _pick(champion: String) -> Combatant:
	Net.request("SelectChampion", [champion])
	await t.wait(0.2)
	var o: Combatant = t.me()
	t.check(o != null and o.champion_id == champion, "playing " + champion)
	return o


## The living dummy named `dummy_name` (earlier checks may have felled and respawned the ones passed in).
func _living(dummy_name: String) -> Combatant:
	for c in t.world.combatant_list():
		if is_instance_valid(c) and c.alive and c.display_name == dummy_name:
			return c
	return null


func run(ally_in, target_in) -> void:
	var server: Server = t.server
	var ally: Combatant = ally_in if is_instance_valid(ally_in) and ally_in.alive else _living("Ally Dummy")
	var target: Combatant = target_in if is_instance_valid(target_in) and target_in.alive else _living("Target Dummy")
	var handlers: AbilityHandlers = server.abilities.handlers
	var heavy: Combatant = _living("Heavy Dummy")
	var homes := {target: target.global_position, heavy: heavy.global_position, ally: ally.global_position}
	var base: Vector3 = Config.PRACTICE.Center + Vector3(-20, 0, 10) # open floor, west of the stations

	# --- Vex: a Starshard root leaves the target RootImmune; the next proc deals its damage but no root
	var o: Combatant = await _pick("Vex")
	server.combat.cleanse(target)
	var shard := {"Caster": o, "Definition": Defs.ability("VexShard")}
	var hp: float = target.health()
	for i in range(3):
		handlers._apply_mark(shard, target)
	t.check(target.status_active("Rooted") and target.status_active("RootImmune") and absf(hp - target.health() - 10.0) < 0.5,
		"the third Starshard roots for 1s and leaves the target root-immune (-%.0f)" % (hp - target.health()))
	var immune_left: float = float(target.get_attr("Status_RootImmune", 0.0)) - Net.now()
	t.check(immune_left > 6.8 and immune_left <= 7.05, "immunity runs 6s past the 1s root (%.2fs left)" % immune_left)
	await t.wait(1.1)
	hp = target.health()
	for i in range(3):
		handlers._apply_mark(shard, target)
	t.check(not target.status_active("Rooted") and absf(hp - target.health() - 10.0) < 0.5,
		"a second proc inside the immunity deals 10 but does not root (rooted %s)" % target.status_active("Rooted"))
	t.check(server.combat.apply_status(o, target, "Rooted", 0.3) and target.status_active("Rooted"),
		"other roots still land on a root-immune target")
	await t.wait(0.35)

	# --- Korrin: Blaze Rush deals 10 met at once, rising to 30 at its full 49.5 studs
	var rush := Defs.ability("BlazeRush")
	t.check(AbilityHandlers.sweep_damage(rush, 0.0) == 10.0 and AbilityHandlers.sweep_damage(rush, 24.75) == 20.0 and AbilityHandlers.sweep_damage(rush, 49.5) == 30.0,
		"Blaze Rush ramp: 0 -> %.0f, half -> %.0f, full -> %.0f" % [AbilityHandlers.sweep_damage(rush, 0.0), AbilityHandlers.sweep_damage(rush, 24.75), AbilityHandlers.sweep_damage(rush, 49.5)])
	o = await _pick("Korrin")
	var dealt := []
	for gap in [5.0, 38.0]:
		_put(heavy, base)
		_put(o, base + Vector3(gap, 0, 0))
		server.cooldowns.reset(o, "Space", Net.my_id())
		hp = heavy.health()
		t.events.clear()
		Net.request("AbilityRequest", ["Space", heavy.global_position, null, o.global_position])
		await t.wait(0.5)
		Net.request("AbilityRelease", ["Space", heavy.global_position])
		await t.wait(1.0)
		dealt.append(hp - heavy.health())
		t.check(_of("DashCollided").size() == 1, "Blaze Rush from %.0f studs met the heavy dummy" % gap)
		await t.wait(0.5)
	t.check(dealt[0] >= 10.0 and dealt[0] <= 13.0 and dealt[1] >= 22.0 and dealt[1] <= 28.0,
		"a short rush hits for %.0f, a long one for %.0f" % dealt)
	var haymaker := Defs.ability("SearingHaymaker")
	t.check(float(haymaker.Area.Radius) == 4.8 and float(haymaker.Area.StrikeRadius) == 4.8, "Searing Haymaker's circle is 20% wider (radius 4.8)")
	t.check(float(haymaker.Damage) == 20.0, "Searing Haymaker hits for 20")

	# --- Korrin: Kindling Guard countering a hit sends him Berserk for 3s: +50% speed fading to normal, 15% less damage taken
	server.combat.cleanse(target)
	server.cooldowns.reset(o, "Q", Net.my_id())
	_put(target, base)
	_put(o, base + Vector3(3, 0, 0))
	o.set_facing(Vector3.LEFT)
	t.request("Q", target.global_position)
	await t.wait(0.05)
	t.check(server.counters.try_counter(o, target, CombatTypes.MELEE, {}), "Kindling Guard counters a hit")
	await t.wait(0.4)
	var berserk_walk: float = float(server.state._state(o).BaseMoveSpeed) * Config.MOVEMENT.SpeedScale
	var berserk_early: float = float(o.get_attr("MoveSpeed", 0.0)) / berserk_walk
	t.check(o.status_active("Berserk") and berserk_early > 1.4 and berserk_early <= 1.5, "the counter sends Korrin Berserk, %.2fx speed just after" % berserk_early)
	hp = o.health()
	server.combat.apply_damage(o, 20.0, target, "Test", "Physical")
	t.check(absf(hp - o.health() - 17.0) < 0.5, "Berserk Korrin takes 15%% less damage (%.1f of 20)" % (hp - o.health()))
	await t.wait(1.1)
	var berserk_mid: float = float(o.get_attr("MoveSpeed", 0.0)) / berserk_walk
	t.check(berserk_mid > 1.2 and berserk_mid < berserk_early, "the speed is fading (%.2fx at 1.5s)" % berserk_mid)
	await t.wait(1.7)
	var berserk_after: float = float(o.get_attr("MoveSpeed", 0.0)) / berserk_walk
	t.check(not o.status_active("Berserk") and absf(berserk_after - 1.0) < 0.02, "back to normal after 3s (%.2fx)" % berserk_after)
	server.combat.heal(null, o, 100.0)

	# --- Nyx: the dagger deals 9 and bounces target -> heavy -> orb, each struck once
	o = await _pick("Nyx")
	server.combat.cleanse(target)
	var orb: Combatant = server.spawn_combatant({"Name": "Arcane Orb", "TeamId": "Neutral", "ChampionId": "CenterOrb", "Peer": 0,
		"Position": base + Vector3(-4, 0, 2), "Facing": Vector3.FORWARD})
	server.combat.register(orb, "Neutral", "CenterOrb", 300.0, false)
	orb.set_attr("Objective", true)
	server.state.set_base_move_speed(orb, 0.0)
	_put(target, base)
	_put(heavy, base + Vector3(0, 0, 4))
	_put(o, base + Vector3(12, 0, 0))
	var before := {target: target.health(), heavy: heavy.health(), orb: orb.health()}
	t.events.clear()
	t.request("Secondary", target.global_position)
	await t.wait(1.0)
	var daggers := _of("ProjectileSpawned").filter(func(e): return e.AbilityId == "NyxDagger")
	var styles := daggers.map(func(e): return e.Style)
	var lost := [before[target] - target.health(), before[heavy] - heavy.health(), before[orb] - orb.health()]
	t.check(daggers.size() == 3 and styles == ["", "Bounce", "Bounce"], "the dagger bounced twice (%d daggers, styles %s)" % [daggers.size(), styles])
	t.check(absf(lost[0] - 9.0) < 0.5 and absf(lost[1] - 9.0) < 0.5 and absf(lost[2] - 9.0) < 0.5,
		"9 to the target, then the heavy dummy, then the orb (%.0f / %.0f / %.0f)" % lost)
	var ends := _of("ProjectileEnded").filter(func(e): return daggers.any(func(d): return d.Id == e.Id)).map(func(e): return int(e.Target))
	t.check(ends == [target.cid, heavy.cid, orb.cid], "each bounce flies from the last hit to the next (targets %s)" % [ends])
	server.despawn(orb)
	orb.queue_free()

	# --- Nyx: Fade countering a hit empowers her next hit (+10), once, for 4s
	server.combat.cleanse(target)
	_put(target, base)
	_put(o, base + Vector3(3, 0, 0))
	o.set_facing(Vector3.LEFT)
	t.request("Q", target.global_position)
	await t.wait(0.05)
	t.check(server.counters.try_counter(o, target, CombatTypes.PROJECTILE, {}), "Fade counters a shot")
	var empowered_left: float = float(o.get_attr("Status_Empowered", 0.0)) - Net.now()
	t.check(o.status_active("Empowered") and empowered_left > 3.8 and empowered_left <= 4.05, "the counter empowers Nyx for 4s (%.2fs)" % empowered_left)
	await t.wait(0.35)
	_put(o, base + Vector3(3, 0, 0))
	hp = target.health()
	t.events.clear()
	t.request("Primary", target.global_position)
	await t.wait(0.4)
	var first: float = hp - target.health()
	t.check(absf(first - 20.0) < 0.5 and not o.status_active("Empowered") and _of("EmpowerUsed").size() == 1,
		"her next stab deals 10 + 10 (%.0f) and uses it up" % first)
	hp = target.health()
	t.request("Primary", target.global_position)
	await t.wait(0.5)
	t.check(absf(hp - target.health() - 10.0) < 0.5, "the stab after that is back to 10 (%.0f)" % (hp - target.health()))

	# --- Bront: Mountain Leap's air time is doubled; landing snares 90%, fading out over 2s
	o = await _pick("Bront")
	server.combat.cleanse(target)
	_put(target, base)
	_put(o, base + Vector3(14, 0, 0))
	t.events.clear()
	var cast_at := Net.now()
	t.request("Space", target.global_position)
	await t.wait(0.7)
	t.check(_of("LeapLanded").is_empty(), "still in the air at 0.7s")
	await t.wait(0.35)
	var landed := _of("LeapLanded")
	t.check(landed.size() == 1 and target.status_active("Slowed"), "landed (%.2fs) and snared the target" % (Net.now() - cast_at))
	var early: float = server.state.slow_multiplier(target)
	await t.wait(1.0)
	var mid: float = server.state.slow_multiplier(target)
	t.check(early < 0.2 and mid > 0.45 and mid < 0.7, "the snare fades: speed x%.2f on landing, x%.2f a second later" % [early, mid])
	await t.wait(1.1)
	t.check(not target.status_active("Slowed"), "the snare is gone after 2s")
	var charge := Defs.ability("Charge")
	t.check(float(charge.Dash.Distance) == 26.52 and float(charge.Dash.Collide.Carry.WallStun) == 0.75 and float(Defs.ability("AxeThrow").Cooldown) == 4.0,
		"Charge reaches 26.5 with a 0.75s wall stun; Axe Throw cools down in 4s")

	# --- Liora: Purifying Flash removes Vex's Starshard charges from an ally (here herself)
	o = await _pick("Liora")
	_put(o, base + Vector3(0, 0, -10))
	var enemy_shard := {"Caster": target, "Definition": Defs.ability("VexShard")}
	handlers._apply_mark(enemy_shard, o)
	handlers._apply_mark(enemy_shard, o)
	var stacks: int = int(handlers._marks.get(target.cid, {}).get(o.cid, {}).get("Count", 0))
	t.events.clear()
	t.request("Q", o.global_position)
	await t.wait(0.3)
	var cleansed := _of("Cleansed").filter(func(e): return int(e.Target) == o.cid)
	t.check(stacks == 2 and not handlers._marks.get(target.cid, {}).has(o.cid) and not cleansed.is_empty() and cleansed[0].Removed.has("Marks"),
		"the cleanse removes 2 Starshard charges (left: %s)" % [handlers._marks.get(target.cid, {}).has(o.cid)])
	handlers._apply_mark(enemy_shard, o)
	t.check(int(handlers._marks.get(target.cid, {}).get(o.cid, {}).get("Count", 0)) == 1, "the next Starshard starts again from 1")
	handlers._marks.get(target.cid, {}).erase(o.cid)
	t.check(float(Defs.ability("MendingFlask").Splash.Heal) == 15.0, "Mending Flask heals 15")

	# --- Liora: Sanctuary reaches an ally 70 studs away
	_put(ally, homes[ally])
	_put(o, ally.global_position + Vector3(-70, 0, 0))
	server.cooldowns.reset(o, "Space", Net.my_id())
	t.events.clear()
	t.request("Space", ally.global_position + Vector3(0.5, 0, 0.5))
	await t.wait(0.05)
	var shields := _of("SelfShield").filter(func(e): return e.get("Caster") == o.cid)
	t.check(not shields.is_empty() and int(shields[0].get("Target", 0)) == ally.cid, "Sanctuary shields the ally by the cursor 70 studs away")

	# --- Liora: Tumble rolls toward the cursor from where her client stands, not along her facing
	_put(o, base + Vector3(0, 0, -10))
	o.set_facing(Vector3.RIGHT)
	var claimed: Vector3 = o.global_position + Vector3(0.5, 0, 0)
	var cursor: Vector3 = claimed + Vector3(-3, 0, -8)
	server.cooldowns.reset(o, "R", Net.my_id())
	t.events.clear()
	Net.request("AbilityRequest", ["R", cursor, null, claimed])
	await t.wait(0.05)
	var dashes := _of("Dash")
	var heading := Geo.flat_unit(dashes[0].To - dashes[0].From) if not dashes.is_empty() else Vector3.ZERO
	var want := Geo.flat_unit(cursor - claimed)
	t.check(not dashes.is_empty() and heading.dot(want) > 0.999 and Geo.flat(dashes[0].From - claimed).length() < 0.05,
		"Tumble rolls toward the cursor (heading %s, cursor %s)" % [heading, want])
	await t.wait(0.5)

	for c in homes:
		_put(c, homes[c])
	server.combat.cleanse(target)
