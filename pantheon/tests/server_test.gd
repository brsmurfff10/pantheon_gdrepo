extends Node
## Headless server test: hosts offline practice, then fires abilities at the dummies through the real
## request pipeline and checks the outcomes. Run:
##   Godot_console.exe --headless --path pantheon res://tests/server_test.tscn [-- --only=balance]

var world: World
var server: Server
var events: Array = []
var failures := 0


func _ready() -> void:
	world = World.new()
	add_child(world)
	Net.start_offline()
	server = Server.new(world)
	add_child(server)
	Net.event_received.connect(func(kind, data): events.append([kind, data]))
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + label)
	if not ok:
		failures += 1


func wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, true).timeout


func dummy(dummy_name: String) -> Combatant:
	for c in world.combatant_list():
		if c.display_name == dummy_name:
			return c
	return null


func me() -> Combatant:
	return server.player_combatant(Net.my_id())


func request(slot: String, aim: Vector3, pick = null) -> void:
	Net.request("AbilityRequest", [slot, aim, pick, me().global_position])
	# as a client does when its cast time ends (held by the server until then)
	Net.request("AbilityRelease", [slot, aim])


func count(kind: String, mine := false) -> int:
	return events.filter(func(e): return e[0] == kind and (not mine or e[1].get("Caster") == me().cid)).size()


func _run() -> void:
	await wait(0.2)
	Net.request("SelectChampion", ["Vex"])
	Net.request("EnterPractice")
	await wait(0.3)
	check(me() != null, "player spawned in practice as " + (me().champion_id if me() else "?"))
	check(world.combatant_list().size() == 10, "9 dummies + player (%d combatants)" % world.combatant_list().size())
	var target := dummy("Target Dummy")
	check(target != null, "target dummy present")
	if OS.get_cmdline_user_args().has("--only=skadi"): # quick iteration: just tests/skadi_checks.gd
		await SkadiChecks.new(self).run(null, target)
		print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
		get_tree().quit(failures)
		return
	if OS.get_cmdline_user_args().has("--only=lyra"): # quick iteration: just tests/lyra_checks.gd
		await LyraChecks.new(self).run(null, target)
		print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
		get_tree().quit(failures)
		return
	if OS.get_cmdline_user_args().has("--only=tamamo"): # quick iteration: just tests/tamamo_checks.gd
		await TamamoChecks.new(self).run(null, target)
		print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
		get_tree().quit(failures)
		return
	if OS.get_cmdline_user_args().has("--only=balance"): # quick iteration: just tests/balance_checks.gd
		await preload("res://tests/balance_checks.gd").new(self).run(null, target)
		print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
		get_tree().quit(failures)
		return

	# --- projectile: Vex Starshard at the target dummy from close range
	me().global_position = target.global_position + Vector3(8, 0, 0)
	var hp: float = target.health()
	request("Primary", target.global_position)
	await wait(0.6)
	check(target.health() < hp, "Starshard hit the target dummy (%.0f -> %.0f)" % [hp, target.health()])

	# --- cooldown rejection
	events.clear()
	request("Secondary", target.global_position)
	request("Secondary", target.global_position)
	await wait(0.1)
	check(count("AbilityRejected") >= 1, "second Piercing Bolt rejected on cooldown")

	# --- melee cone combo: Korrin
	Net.request("SelectChampion", ["Korrin"])
	await wait(0.2)
	me().global_position = target.global_position + Vector3(3, 0, 0)
	hp = target.health()
	events.clear()
	request("Primary", target.global_position)
	await wait(0.6)
	check(count("ConeStrike", true) == 1 and target.health() < hp, "Ember Jab cone hit (%.0f -> %.0f)" % [hp, target.health()])

	# --- braced colliding dash: Blaze Rush (cast 0.5, release, sweep) at the strafing dummy
	var strafer := dummy("Strafing Dummy")
	me().global_position = strafer.global_position + Vector3(14, 0, 0)
	events.clear()
	Net.request("AbilityRequest", ["Space", strafer.global_position, null, me().global_position])
	await wait(0.5)
	Net.request("AbilityRelease", ["Space", strafer.global_position])
	await wait(1.0)
	check(count("Dash") == 1, "Blaze Rush dashed")
	check(count("DashCollided") == 1, "Blaze Rush collided with the strafing dummy")

	# --- status: Plutus Burrow surfaces with a hit
	Net.request("SelectChampion", ["Plutus"])
	await wait(0.2)
	me().global_position = target.global_position + Vector3(3, 0, 0)
	events.clear()
	request("Space", target.global_position)
	await wait(0.1)
	check(me().status_active("Burrowed"), "Plutus is burrowed")
	await wait(0.5)
	request("Space", target.global_position)
	await wait(0.6)
	check(count("BurrowSurfacing") == 1 and count("BurrowSurfaced") == 1, "Burrow recast surfaced")

	# --- ground area: Plutus Shatterquake petrifies after 2s (Crystallize)
	Net.request("SelectChampion", ["Liora"])
	await wait(0.2)
	me().global_position = target.global_position + Vector3(10, 0, 0)
	events.clear()
	request("E", target.global_position)
	await wait(1.5)
	check(target.status_active("Petrified") or count("StatusApplied") > 0 or count("Immune") > 0, "Liora Petrify landed")

	# --- Sanctuary (AllyShield): cast with the cursor by an ally dummy 10 studs away, the shield lands on it
	var ally: Combatant = null
	for c in world.combatant_list():
		if c.display_name == "Ally Dummy" and c.alive and (ally == null or c.global_position.x < ally.global_position.x):
			ally = c
	me().global_position = ally.global_position + Vector3(-10, 0, 0)
	events.clear()
	request("Space", ally.global_position + Vector3(0.8, 0, 0.5))
	await wait(0.05)
	var shields := events.filter(func(e): return e[0] == "SelfShield" and e[1].get("Caster") == me().cid)
	var shielded: int = int(shields[0][1].get("Target", 0)) if not shields.is_empty() else 0
	check(shielded == ally.cid and shielded != me().cid and float(ally.get_attr("Shield", 0.0)) > 0.0,
		"Sanctuary shielded the ally by the cursor (target %d, ally %d, me %d, ally shield %.0f)" % [shielded, ally.cid, me().cid, float(ally.get_attr("Shield", 0.0))])

	await _heal_forgiveness(ally, target)
	await _ostra(ally, target)
	await AriadneChecks.new(self).run(ally, target)
	await OrenChecks.new(self).run(ally, target)
	await KhepriChecks.new(self).run(ally, target)
	await SkadiChecks.new(self).run(ally, target)
	await LyraChecks.new(self).run(ally, target)
	await TamamoChecks.new(self).run(ally, target)
	var sighted := me().global_position # Khepri's checks leave the player in the shooters' sight
	await preload("res://tests/balance_checks.gd").new(self).run(ally, target)
	me().global_position = sighted

	# --- dummies fight back: shooters fire ArcaneBolt at the player
	await wait(2.5)
	check(count("ProjectileSpawned") > 0, "dummies cast projectiles")

	print("abilities: ", server.abilities.stats)
	print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
	get_tree().quit(failures)


## A healing shot (Tide Orb's AllyHitScale) passing 1.2 studs outside the usual contact distance still
## reaches an ally, while the same pass by an enemy misses; Mending Flask catches an ally just outside its splash.
func _heal_forgiveness(ally: Combatant, target: Combatant) -> void:
	var gap: float = Config.COMBAT.HitboxRadius + 0.6 + 1.2
	var reached := []
	var on_hit := func(c, _position): reached.append(c)
	for who in [ally, target]:
		var origin: Vector3 = who.global_position + Vector3(-12, 0, gap)
		server.projectiles.fire({"Owner": me(), "AbilityId": "TideOrb", "Origin": origin, "Direction": Vector3(1, 0, 0),
			"Speed": 55.8, "Radius": 0.6, "Range": 24.0, "Pierce": false, "Affects": "All",
			"AllyHitScale": float(Config.COMBAT.AllyHitScale), "OnHit": on_hit})
	await wait(0.6)
	check(reached.has(ally) and not reached.has(target), "a heal shot 1.2 studs wide reaches the ally but not the enemy (ally %s, enemy %s)" % [reached.has(ally), reached.has(target)])
	var definition := Defs.ability("TideOrb")
	check(float(definition.Projectile.Radius) == 0.6 and definition.get("AllyHeal") != null, "Tide Orb keeps its 0.6 hitbox for enemies")


func _of(kind: String) -> Array:
	return events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


## Holds Ostra's Primary at `aim` for `seconds` (a request each time its 0.25s cooldown is up, as a client does).
func _hold_beam(aim_at: Combatant, seconds: float) -> void:
	var until := Time.get_ticks_msec() / 1000.0 + seconds
	while Time.get_ticks_msec() / 1000.0 < until:
		Net.request("AbilityRequest", ["Primary", aim_at.global_position, null, me().global_position])
		await wait(0.26)


func _ostra(ally: Combatant, target: Combatant) -> void:
	Net.request("SelectChampion", ["Ostra"])
	await wait(0.2)
	var o := me()
	check(o != null and o.champion_id == "Ostra", "playing Ostra")
	# the ally dummy is stepped away from its brawler (which jabs it within 7 studs), so heals read cleanly;
	# the burns go on the heavy dummy (the target dummy may still wear Liora's stone shell)
	var ally_home := ally.global_position
	ally.global_position = Config.PRACTICE.Center + Vector3(14, 0, 8)
	var heavy := dummy("Heavy Dummy")
	var protection := {"Shielding": 0.0, "Healing": 0.0, "Disables": 0.0}
	server.combat.stat_listeners.append(func(source, stat, amount, _t):
		if source == me() and protection.has(stat):
			protection[stat] += amount)

	# --- Ray of Dawn on an ally: heals 12/s, and Ostra 1/s
	o.global_position = ally.global_position + Vector3(-10, 0, 0)
	ally.set_attr("Health", 100.0)
	o.set_attr("Health", 150.0)
	events.clear()
	await _hold_beam(ally, 1.3)
	var started := _of("BeamStarted")
	var gained: float = ally.health() - 100.0
	check(not started.is_empty() and started[0].Mode == "Heal" and int(started[0].Target) == ally.cid and gained >= 10.0 and gained <= 18.0,
		"Ray of Dawn heals the ally (+%.1f in ~1.3s, mode %s)" % [gained, started[0].Mode if not started.is_empty() else "-"])
	var self_heals := _of("Heal").filter(func(d): return int(d.Target) == o.cid and int(d.Source) == o.cid)
	check(self_heals.size() >= 1, "Ray of Dawn heals Ostra too (%d self heals)" % self_heals.size())
	await wait(0.6)
	var ended := _of("BeamEnded")
	check(not ended.is_empty() and ended[-1].Reason == "Released" and o.get_attr("BeamTarget") == null, "releasing ends the ray (%s)" % [ended[-1].Reason if not ended.is_empty() else "-"])

	# --- Ray of Dawn on an enemy: burns 6/s
	o.global_position = heavy.global_position + Vector3(10, 0, 0)
	var hp: float = heavy.health()
	events.clear()
	await _hold_beam(heavy, 1.3)
	started = _of("BeamStarted")
	var burnt: float = hp - heavy.health()
	check(not started.is_empty() and started[0].Mode == "Burn" and burnt >= 5.0 and burnt <= 9.5,
		"Ray of Dawn burns the enemy (-%.1f in ~1.3s)" % burnt)
	# out of range: it breaks
	o.global_position = heavy.global_position + Vector3(30, 0, 0)
	await wait(0.4)
	ended = _of("BeamEnded")
	check(not ended.is_empty() and (ended[-1].Reason == "Range" or ended[-1].Reason == "Released"), "the ray breaks out of range (%s)" % [ended[-1].Reason if not ended.is_empty() else "-"])
	await wait(0.4)

	# --- Morning Bloom on the ally: blooms after 1.2s for 22
	o.global_position = ally.global_position + Vector3(-10, 0, 0)
	ally.set_attr("Health", 100.0)
	events.clear()
	request("Secondary", ally.global_position)
	await wait(float(Defs.ability("MorningBloom").Bloom.FlightTime) + 1.2 + 0.25)
	var bloomed := _of("BloomBloomed")
	check(not bloomed.is_empty() and bloomed[0].Targets.has(ally.cid) and absf(ally.health() - 122.0) < 0.5 and _of("BloomBurst").is_empty(),
		"Morning Bloom heals the ally for 22 (%.0f)" % ally.health())

	# --- Morning Bloom under an enemy: nothing until it blooms, then 10 damage + rooted
	o.global_position = target.global_position + Vector3(10, 0, 0)
	hp = target.health()
	events.clear()
	request("Secondary", target.global_position)
	await wait(0.5)
	check(_of("BloomBurst").is_empty() and not target.status_active("Rooted") and absf(hp - target.health()) < 0.5,
		"stepping on the bud does nothing before it blooms")
	await wait(float(Defs.ability("MorningBloom").Bloom.FlightTime) + 1.2 - 0.5 + 0.25)
	var bursts := _of("BloomBurst")
	check(not bursts.is_empty() and bursts[0].Targets.has(target.cid) and target.status_active("Rooted") and absf(hp - target.health() - 10.0) < 0.5,
		"the bloom roots the enemy in it (-%.0f, rooted %s)" % [hp - target.health(), target.status_active("Rooted")])

	# --- Dawnlink: 30% of the ally's damage goes to Ostra (Protection), and the ally heals 4/s
	o.global_position = ally.global_position + Vector3(-10, 0, 0)
	ally.set_attr("Health", 150.0)
	o.set_attr("Health", float(o.get_attr("MaxHealth", 195.0)))
	events.clear()
	request("Q", ally.global_position)
	await wait(0.05)
	var links := _of("LinkStarted")
	check(not links.is_empty() and int(links[0].Target) == ally.cid, "Dawnlink binds the ally by the cursor")
	var ally_before: float = ally.health()
	var mine_before: float = o.health()
	var shielding_before: float = protection.Shielding
	server.combat.apply_damage(ally, 20.0, target, "Test")
	check(absf(ally_before - ally.health() - 14.0) < 0.01 and absf(mine_before - o.health() - 6.0) < 0.01 and absf(protection.Shielding - shielding_before - 6.0) < 0.01,
		"Dawnlink shares 30%% of a 20 hit (ally -%.1f, Ostra -%.1f, protection +%.1f)" % [ally_before - ally.health(), mine_before - o.health(), protection.Shielding - shielding_before])
	ally_before = ally.health()
	await wait(1.1)
	check(ally.health() - ally_before >= 3.5, "Dawnlink heals over time (+%.1f in 1.1s)" % (ally.health() - ally_before))

	# --- Second Sunrise on herself: a killing blow leaves her at 1, the sun pays out at once (60% + max health)
	o.set_attr("MaxHealth", 195.0)
	o.set_attr("Health", 195.0)
	events.clear()
	request("R", o.global_position)
	await wait(0.05)
	check(_of("SunriseMarked").size() == 1 and int(_of("SunriseMarked")[0].Target) == o.cid, "Second Sunrise marks Ostra (cursor on her)")
	server.combat.apply_damage(o, 60.0, target, "Test")
	var wounded_max: float = o.get_attr("MaxHealth", 0.0)
	server.combat.apply_damage(o, 500.0, target, "Test")
	check(o.alive and absf(o.health() - 1.0) < 0.01 and _of("SunriseHeld").size() == 1, "a killing blow during the sun leaves her at 1 (%.0f)" % o.health())
	var held_max: float = o.get_attr("MaxHealth", 0.0)
	await wait(0.1)
	var sunsets := _of("SunriseEnded")
	var paid: Dictionary = sunsets[0] if not sunsets.is_empty() else {}
	check(not paid.is_empty() and paid.Held and absf(float(paid.Restored) - 20.0) < 0.01 and absf(float(o.get_attr("MaxHealth", 0.0)) - held_max - 20.0) < 0.01,
		"the held sun restores 20 max health (%.0f -> %.0f; %.0f before the blow)" % [held_max, float(o.get_attr("MaxHealth", 0.0)), wounded_max])
	check(not paid.is_empty() and float(paid.Healed) > 50.0 and o.health() > 50.0,
		"the held sun heals 60%% of the damage taken (took %.0f, healed %.0f, now %.0f/%.0f)" % [float(paid.get("Taken", 0)), float(paid.get("Healed", 0)), o.health(), float(o.get_attr("MaxHealth", 0.0))])

	# --- Second Sunrise on the ally, not lethal: pays 60% of what they took when it sets
	await wait(4.5) # the link is over
	server.cooldowns.reset(o, "R", Net.my_id())
	ally.set_attr("Health", 200.0)
	events.clear()
	request("R", ally.global_position)
	await wait(0.05)
	server.combat.apply_damage(ally, 50.0, target, "Test")
	await wait(4.1)
	sunsets = _of("SunriseEnded")
	check(not sunsets.is_empty() and int(sunsets[0].Target) == ally.cid and not sunsets[0].Held and absf(float(sunsets[0].Healed) - 30.0) < 0.5,
		"Second Sunrise pays the ally 60%% of 50 when it sets (%s)" % [str(sunsets[0].Healed) if not sunsets.is_empty() else "-"])

	# --- Daybreak: a 0.3s cast, then 6 damage and silenced in the cone; silence blocks abilities
	o.global_position = target.global_position + Vector3(6, 0, 0)
	hp = target.health()
	var disables_before: float = protection.Disables
	events.clear()
	request("E", target.global_position)
	await wait(0.5)
	var strikes := _of("ConeStrike")
	check(not strikes.is_empty() and strikes[0].Hits.has(target.cid) and target.status_active("Silenced") and absf(hp - target.health() - 6.0) < 0.5 and protection.Disables > disables_before,
		"Daybreak silences the enemy in the cone (-%.0f, silenced %s, disables +%.0f)" % [hp - target.health(), target.status_active("Silenced"), protection.Disables - disables_before])
	var usable: Array = server.state.can_use(target, "Q", Defs.ability("Dawnlink"))
	check(not usable[0] and usable[1] == "Silenced", "a silenced combatant cannot cast (%s)" % usable[1])
	server.combat.apply_status(target, o, "Silenced", 1.0)
	events.clear()
	request("Space", o.global_position + Vector3(5, 0, 0))
	await wait(0.05)
	var refused := _of("AbilityRejected")
	check(not refused.is_empty() and refused[0].Reason == "Silenced" and _of("Dash").is_empty(), "silenced, Ostra's Sunstep is refused (%s)" % [refused[0].Reason if not refused.is_empty() else "-"])
	await wait(1.1)

	# --- Sunstep through the ally: heal 12 + hasted
	o.global_position = ally.global_position + Vector3(-5, 0, 0)
	ally.set_attr("Health", 100.0)
	events.clear()
	request("Space", ally.global_position + Vector3(5, 0, 0))
	await wait(0.5)
	var touched := _of("SunstepTouched")
	check(not touched.is_empty() and int(touched[0].Target) == ally.cid and absf(ally.health() - 112.0) < 0.5 and _of("Hasted").size() >= 1,
		"Sunstep heals the ally it passes for 12 and hastes them (%.0f)" % ally.health())
	ally.global_position = ally_home
	o.global_position = ally_home + Vector3(-10, 0, 0) # where Sanctuary left the player, in the shooters' sight
