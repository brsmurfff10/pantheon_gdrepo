class_name SkadiChecks
extends RefCounted
## Skadi, the Frostcaller's server checks, run by tests/server_test.gd (practice range, the real request pipeline):
## Frost Javelin (tap 8 / held 1s: 16, +50% range, pierces; slower while charging), Chill (stacks to 3 -> Frozen 1s,
## then ChillImmune 4s; stacks lapse after 3s), Glacial Shard (10 + Chill in 4 studs after its flight, an ice patch),
## the ice (enemies slide on it, she is 25% faster on her own), Frost Sentinel (the owl pecks, can be killed,
## expires, is no fighter), Avalanche Step (away from the cursor, ice trail, the next javelin fully charged),
## Fimbulwinter (1s rooted channel a stun breaks, then 4 ticks of 8 + Chill) and Glide (10 studs; from ice 16 +
## one refresh).

var t # the server test node (check / wait / request / dummy / me / events)


func _init(test) -> void:
	t = test


func _of(kind: String) -> Array:
	return t.events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


func _put(c, p: Vector3) -> void:
	if is_instance_valid(c):
		c.global_position = Vector3(p.x, c.global_position.y, p.z)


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
	c.set_attr("Shield", 0.0)


func _clear(server: Server, list: Array) -> void:
	for c in list:
		if not is_instance_valid(c):
			continue
		for s in ["Stunned", "Frozen", "Slowed", "Rooted", "Invulnerable", "Dashing", "Encumbered", "Casting"]:
			server.state.remove(c, s)
		server.skadi._chill.erase(c.cid)
		server.skadi._immune.erase(c.cid)
		c.set_attr("Chill", null)
		c.set_attr("ChillImmune", null)
		_top_up(c)


func _ready_all(server: Server, k: Combatant) -> void:
	for slot in CombatTypes.SLOTS:
		server.cooldowns.reset(k, slot, Net.my_id())


func _tap(aim: Vector3) -> void:
	Net.request("ChargeStart", ["Primary"])
	t.request("Primary", aim)


func _style_charge(e: Dictionary) -> float:
	var s := str(e.get("Style", ""))
	return float(s.substr(7)) if s.begins_with("Javelin") else -1.0


func run(_ally, _target) -> void:
	var before: Vector3 = t.me().global_position
	Net.request("SelectChampion", ["Skadi"])
	await t.wait(0.2)
	var k: Combatant = t.me()
	t.check(k != null and k.champion_id == "Skadi" and absf(float(k.get_attr("MaxHealth", 0.0)) - 195.0) < 0.5, "playing Skadi (195 HP)")
	var server: Server = t.server
	var target: Combatant = t.dummy("Target Dummy")
	var heavy: Combatant = t.dummy("Heavy Dummy")
	var homes := {target: target.global_position, heavy: heavy.global_position}
	var stats := {"Disables": 0.0, "Disable": 0.0, "Damage": 0.0}
	var owl_damage := {"D": 0.0}
	server.combat.stat_listeners.append(func(source, stat, amount, tgt):
		if source == t.me() and stats.has(stat):
			stats[stat] += amount
		if is_instance_valid(tgt) and tgt.get_attr("Summon", false) == true and stat == "Damage":
			owl_damage.D += amount)
	var base: Vector3 = homes[target]
	var me_at := base + Vector3(-10, 0, 0) # west of the target, out of the shooters' reach
	_put(k, me_at)
	k.set_facing(Vector3.RIGHT)
	_clear(server, [k, target, heavy])

	# --- Frost Javelin: a tap is 8 at the normal range, adds a Chill stack
	var hp := target.health()
	t.events.clear()
	_tap(base)
	await t.wait(0.5)
	var shots := _of("ProjectileSpawned").filter(func(e): return e.AbilityId == "FrostJavelin")
	t.check(shots.size() == 1 and absf(_style_charge(shots[0])) < 0.05 and absf(float(shots[0].Range) - 44.0) < 0.1,
		"a tapped javelin flies at the normal range (charge %.2f, range %.0f)" % [_style_charge(shots[0]) if shots.size() > 0 else -1.0, float(shots[0].Range) if shots.size() > 0 else 0.0])
	t.check(absf(hp - target.health() - 8.0) < 0.1, "a tap deals 8 (-%.1f)" % (hp - target.health()))
	t.check(server.skadi.chill_stacks(target) == 1 and int(target.get_attr("Chill", 0)) == 1, "the hit adds a Chill stack (%d)" % server.skadi.chill_stacks(target))

	# --- charged: slower while charging; 16, +50% range, pierces
	_put(heavy, base + Vector3(5, 0, 0))
	await t.wait(0.3)
	var walk: float = float(k.get_attr("MoveSpeed", 0.0))
	Net.request("ChargeStart", ["Primary"])
	await t.wait(0.15)
	t.check(k.get_attr("Charging") != null and absf(float(k.get_attr("MoveSpeed", 0.0)) - walk * 0.6) < 0.05,
		"charging: attr Charging and 60%% speed (%.2f of %.2f)" % [float(k.get_attr("MoveSpeed", 0.0)), walk])
	await t.wait(0.95)
	t.check(absf(server.skadi.charge_of(k) - 1.0) < 0.001, "held 1s: fully charged")
	hp = target.health()
	var hp_h := heavy.health()
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.7)
	shots = _of("ProjectileSpawned").filter(func(e): return e.AbilityId == "FrostJavelin")
	t.check(shots.size() == 1 and absf(_style_charge(shots[0]) - 1.0) < 0.01 and absf(float(shots[0].Range) - 66.0) < 0.1,
		"the charged javelin flies 50%% further (range %.0f)" % (float(shots[0].Range) if shots.size() > 0 else 0.0))
	t.check(absf(hp - target.health() - 16.0) < 0.1 and absf(hp_h - heavy.health() - 16.0) < 0.1,
		"it deals 16 and pierces to the enemy behind (-%.0f, -%.0f)" % [hp - target.health(), hp_h - heavy.health()])
	t.check(k.get_attr("Charging") == null and absf(float(k.get_attr("MoveSpeed", 0.0)) - walk) < 0.05, "the release ends the charge slow")
	# half charge: linear
	await t.wait(0.2)
	Net.request("ChargeStart", ["Primary"])
	await t.wait(0.5)
	var half := server.skadi.charge_of(k)
	t.events.clear()
	_put(heavy, homes[heavy])
	hp = target.health()
	t.request("Primary", base)
	await t.wait(0.5)
	var lost := hp - target.health()
	t.check(half > 0.4 and half < 0.65 and absf(lost - lerpf(8.0, 16.0, half)) < 0.4, "a half charge scales linearly (%.2f -> %.1f)" % [half, lost])

	# --- Chill: the third stack (here the half-charge hit) froze it: Frozen 1s (a disable), then ChillImmune 4s
	var frozen := _of("Frozen").filter(func(e): return e.Target == target.cid)
	t.check(frozen.size() == 1 and target.status_active("Frozen") and target.status_active("Stunned") and server.skadi.chill_stacks(target) == 0,
		"three stacks: Frozen (a stun) and the stacks clear")
	t.check(stats.Disables >= 1.0 and stats.Disable >= 0.9, "Frozen counts as a disable (%.0f, %.1fs)" % [stats.Disables, stats.Disable])
	t.check(server.state.can_use(target, "Primary", {"Targeting": "Cone"})[0] == false, "a frozen enemy cannot act")
	await t.wait(0.9)
	t.check(not target.status_active("Frozen") and target.get_attr("ChillImmune") != null, "the ice breaks after 1s; ChillImmune")
	await t.wait(0.2)
	_tap(base)
	await t.wait(0.5)
	t.check(server.skadi.chill_stacks(target) == 0 and target.get_attr("Chill") == null, "an immune enemy gains no Chill")
	# stacks lapse after 3s
	server.skadi.add_chill(k, heavy, 1)
	t.check(server.skadi.chill_stacks(heavy) == 1, "Chill on another enemy")
	await t.wait(3.2)
	t.check(server.skadi.chill_stacks(heavy) == 0 and heavy.get_attr("Chill") == null, "the stack lapses after 3s")
	await t.wait(1.0)
	t.check(target.get_attr("ChillImmune") == null and not server.skadi.chill_immune(target), "the immunity ends 4s after the thaw")

	# --- Glacial Shard: 10 + Chill in 4 studs after its flight; an ice patch for 4s
	_clear(server, [k, target, heavy])
	_ready_all(server, k)
	_put(heavy, base + Vector3(0, 0, 3.0))
	hp = target.health()
	hp_h = heavy.health()
	t.events.clear()
	t.request("Secondary", base)
	await t.wait(0.3)
	t.check(_of("ShardThrown").size() == 1 and absf(hp - target.health()) < 0.01, "the shard is in the air (no damage yet)")
	await t.wait(0.5)
	var landed := _of("ShardLanded")
	t.check(landed.size() == 1 and absf(hp - target.health() - 10.0) < 0.1 and absf(hp_h - heavy.health() - 10.0) < 0.1,
		"it shatters on landing: 10 to both enemies in 4 studs (-%.0f, -%.0f)" % [hp - target.health(), hp_h - heavy.health()])
	t.check(server.skadi.chill_stacks(target) == 1 and server.skadi.chill_stacks(heavy) == 1, "and chills them")
	var areas = k.get_attr("IceAreas")
	t.check(areas is Array and areas.size() >= 1 and absf(float(areas[areas.size() - 1][2]) - 4.0) < 0.01, "an ice patch replicates on her (IceAreas)")
	t.check(SkadiLogic.on_ice(base, k.cid) and not SkadiLogic.on_ice(base + Vector3(0, 0, 8), k.cid), "the patch covers 4 studs")

	# --- the ice: an enemy on it slides (sluggish to start), off it moves at once; she is 25% faster on her own
	_put(heavy, homes[heavy])
	var state_t: Dictionary = server.state._state(target)
	var base_speed: float = state_t.BaseMoveSpeed
	server.state.set_base_move_speed(target, 18.0)
	var cap: float = float(target.get_attr("MoveSpeed", 0.0))
	_put(target, base)
	target.slide_velocity = Vector3.ZERO
	target.move_velocity = Vector3.RIGHT * cap
	var p0 := target.global_position
	await t.wait(0.15)
	var on_d := Geo.flat(target.global_position - p0).length()
	target.move_velocity = Vector3.ZERO
	_put(target, base + Vector3(0, 0, 12))
	await t.wait(0.05)
	target.move_velocity = Vector3.RIGHT * cap
	p0 = target.global_position
	await t.wait(0.15)
	var off_d := Geo.flat(target.global_position - p0).length()
	target.move_velocity = Vector3.ZERO
	t.check(on_d < off_d * 0.75 and off_d > 0.5, "an enemy on her ice slides: slow to get going (%.2f vs %.2f studs in 0.15s)" % [on_d, off_d])
	_put(target, base)
	target.move_velocity = Vector3.LEFT * cap
	await t.wait(0.3)
	target.move_velocity = Vector3.ZERO
	p0 = target.global_position
	await t.wait(0.1)
	t.check(Geo.flat(target.global_position - p0).length() > 0.2, "and keeps sliding after it stops pushing (%.2f)" % Geo.flat(target.global_position - p0).length())
	server.state.set_base_move_speed(target, base_speed)
	target.move_velocity = Vector3.ZERO
	target.slide_velocity = Vector3.ZERO
	_put(target, base)
	_put(k, base + Vector3(1.5, 0, 0))
	await t.wait(0.25)
	var fast: float = float(k.get_attr("MoveSpeed", 0.0))
	_put(k, me_at)
	await t.wait(0.25)
	t.check(absf(fast - walk * 1.25) < 0.05 and absf(float(k.get_attr("MoveSpeed", 0.0)) - walk) < 0.05,
		"she skates 25%% faster on her own ice (%.2f vs %.2f)" % [fast, walk])
	await t.wait(3.5)
	t.check(not SkadiLogic.on_ice(base, k.cid) and k.get_attr("IceAreas") == null, "the patch melts after 4s")

	# --- Frost Sentinel: the owl pecks the nearest enemy in 14 studs (5 + Chill), is no fighter, can be killed, expires
	_clear(server, [k, target, heavy])
	_ready_all(server, k)
	var owl_at := base + Vector3(-4, 0, 0)
	hp = target.health()
	t.events.clear()
	var dmg_before: float = stats.Damage
	t.request("Q", owl_at)
	await t.wait(0.1)
	var owls: Array = server.skadi.owls_of(k)
	t.check(_of("SentinelSummoned").size() == 1 and owls.size() == 1, "the owl is called to the cursor")
	var owl: Combatant = owls[0] if not owls.is_empty() else null
	t.check(owl != null and owl.team == k.team and owl.get_attr("Summon") == true and absf(owl.health() - 30.0) < 0.1 and Geo.flat(owl.global_position - owl_at).length() < 0.6,
		"a 30-HP summon on her team at the spot")
	await t.wait(1.6)
	var pecks := _of("SentinelPeck").filter(func(e): return e.Target == target.cid)
	t.check(pecks.size() >= 2 and absf(hp - target.health() - 5.0 * pecks.size()) < 0.2, "it pecks the target for 5 each (%d pecks, -%.0f)" % [pecks.size(), hp - target.health()])
	t.check(server.skadi.chill_stacks(target) >= 1 or target.status_active("Frozen"), "the pecks chill")
	t.check(stats.Damage - dmg_before >= 9.9, "her owl's pecks count as her damage (%.0f)" % (stats.Damage - dmg_before))
	if owl != null:
		_put(owl, owl_at + Vector3(0, 0, 5))
		server.forced.push(owl, Vector3.BACK, 4.0, 0.2, target)
		await t.wait(0.25)
		t.check(Geo.flat(owl.global_position - owl_at).length() < 0.6, "it holds its perch (no push)")
		server.combat.apply_damage(owl, 40.0, target, "Test", "Magic")
		await t.wait(0.4)
		var ended := _of("SentinelEnded")
		t.check(ended.size() == 1 and ended[0].Reason == "Killed" and (not is_instance_valid(owl) or owl.removed), "an enemy can shatter it (killed and removed)")
		t.check(owl_damage.D <= 0.0, "damage to the owl is no Damage stat")
	server.cooldowns.reset(k, "Q", Net.my_id())
	t.events.clear()
	t.request("Q", owl_at)
	await t.wait(6.4)
	var ended2 := _of("SentinelEnded")
	t.check(ended2.size() == 1 and ended2[0].Reason == "Expired" and server.skadi.owls_of(k).is_empty(), "it shatters after 6s")
	t.check(not server.matches.active() or server.matches._participant_of(owl) == null, "the owl is never a round fighter")

	# --- Avalanche Step: 8 studs directly away from the cursor; an ice trail; the next javelin is fully charged
	_clear(server, [k, target, heavy])
	_ready_all(server, k)
	_put(k, me_at)
	t.events.clear()
	t.request("E", me_at + Vector3(-10, 0, 0)) # the cursor is west (behind her): she goes east
	await t.wait(0.15)
	var dashes := _of("Dash").filter(func(e): return e.AbilityId == "AvalancheStep")
	var dv: Vector3 = Geo.flat(dashes[0].To - dashes[0].From) if dashes.size() == 1 else Vector3.ZERO
	t.check(dashes.size() == 1 and absf(dv.length() - 8.0) < 0.3 and dv.normalized().dot(Vector3.RIGHT) > 0.95, "she skates 8 studs away from the cursor (%.1f, dir %.2f)" % [dv.length(), dv.normalized().x])
	t.check(_of("IceTrail").size() == 1 and server.skadi.primed(k) and k.get_attr("JavelinPrimed") != null, "an ice trail; the javelin is primed")
	await t.wait(0.1)
	t.check(SkadiLogic.on_ice(me_at + Vector3(4, 0, 0), k.cid), "the trail is ice")
	await t.wait(0.2) # the step's recovery
	_put(k, me_at)
	hp = target.health()
	t.events.clear()
	_tap(base)
	await t.wait(0.5)
	shots = _of("ProjectileSpawned").filter(func(e): return e.AbilityId == "FrostJavelin")
	t.check(shots.size() == 1 and absf(_style_charge(shots[0]) - 1.0) < 0.01 and absf(hp - target.health() - 16.0) < 0.1,
		"the next javelin, tapped, is fully charged (16)")
	t.check(not server.skadi.primed(k), "the prime is spent")

	# --- Fimbulwinter: 1s rooted channel, then 4 ticks of 8 + Chill in the blizzard; a stun breaks the channel
	await t.wait(3.0)
	_clear(server, [k, target, heavy])
	_ready_all(server, k)
	_put(k, me_at)
	hp = target.health()
	t.events.clear()
	t.request("R", base)
	await t.wait(0.4)
	t.check(k.status_active("Casting") and float(k.get_attr("MoveSpeed", 1.0)) < 0.01 and _of("BlizzardStarted").is_empty(), "channelling: rooted, no blizzard yet")
	await t.wait(0.8)
	t.check(_of("BlizzardStarted").size() == 1 and SkadiLogic.on_ice(base, k.cid), "after 1s the blizzard rages at the target (ice underfoot)")
	await t.wait(4.1)
	var ticks := _of("BlizzardTick").filter(func(e): return (e.Hits as Array).has(target.cid))
	t.check(ticks.size() == 4 and absf(hp - target.health() - 32.0) < 0.3, "4 ticks of 8 on the enemy inside (%d, -%.0f)" % [ticks.size(), hp - target.health()])
	t.check(_of("Frozen").filter(func(e): return e.Target == target.cid).size() == 1, "1 Chill a second: frozen on the third")
	t.check(_of("BlizzardEnded").size() == 1, "it ends after 4s")
	_clear(server, [k, target])
	_ready_all(server, k)
	t.events.clear()
	t.request("R", base)
	await t.wait(0.3)
	server.combat.apply_status(target, k, "Stunned", 0.3)
	await t.wait(1.2)
	t.check(_of("BlizzardStarted").is_empty() and _of("Interrupted").size() >= 1, "a stun breaks the channel")

	# --- Glide: 10 studs; from her ice 16 and one free re-glide
	_clear(server, [k, target, heavy])
	_ready_all(server, k)
	var open_at := base + Vector3(30, 0, 10)
	_put(k, open_at)
	t.events.clear()
	t.request("Space", open_at + Vector3(10, 0, 0))
	await t.wait(0.1)
	dashes = _of("Dash").filter(func(e): return e.AbilityId == "Glide")
	dv = Geo.flat(dashes[0].To - dashes[0].From) if dashes.size() == 1 else Vector3.ZERO
	t.check(dashes.size() == 1 and absf(dv.length() - 10.0) < 0.3 and dv.normalized().x > 0.95, "a glide goes 10 studs toward the cursor (%.1f)" % dv.length())
	t.check(not server.cooldowns.is_ready(k, "Space", 0.0) and _of("GlideRefresh").is_empty(), "off ice: on cooldown")
	await t.wait(0.4)
	server.skadi._add_ice(k, [[open_at.x, open_at.z, 5.0]], 3.0)
	server.cooldowns.reset(k, "Space", Net.my_id())
	_put(k, open_at)
	await t.wait(0.1)
	t.events.clear()
	t.request("Space", open_at + Vector3(0, 0, 10))
	await t.wait(0.1)
	dashes = _of("Dash").filter(func(e): return e.AbilityId == "Glide")
	dv = Geo.flat(dashes[0].To - dashes[0].From) if dashes.size() == 1 else Vector3.ZERO
	t.check(dashes.size() == 1 and absf(dv.length() - 16.0) < 0.3, "from ice the glide goes 16 studs (%.1f)" % dv.length())
	t.check(_of("GlideRefresh").size() == 1 and server.cooldowns.is_ready(k, "Space", 0.0), "and the cooldown refreshes")
	await t.wait(0.45)
	_put(k, open_at)
	t.events.clear()
	t.request("Space", open_at + Vector3(0, 0, -10))
	await t.wait(0.1)
	t.check(_of("Dash").filter(func(e): return e.AbilityId == "Glide").size() == 1 and _of("GlideRefresh").is_empty() and not server.cooldowns.is_ready(k, "Space", 0.0),
		"the free re-glide does not refresh again")

	_clear(server, [k, target, heavy])
	for c in homes:
		_put(c, homes[c])
	_put(k, before)
