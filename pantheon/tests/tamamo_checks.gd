class_name TamamoChecks
extends RefCounted
## Tamamo, the Foxfire Trickster's server checks, run by tests/server_test.gd (practice range, the real request
## pipeline): Nine Tails (start at 9, spend, NoTails, regrowth, R needs 5), Foxfire Wisp (steer curve, every 3rd
## splits into 3 minis, pierce at >= 6 tails), Kitsune-bi (3 lanterns fire after 0.6 s at the nearest enemy, 12 each,
## fizzle with none in reach), Mirror Fox (an identical decoy: runs to the cursor, mimics wisps at half damage, dies
## after 2 hits / 4 s / a recast, no stats), Fox Mask Charm (Charmed: walks toward her, cannot cast; the next hit is
## 30% weaker, once), Swap Step (swaps with the clone; a 9-stud dash without one) and Shrine Gates (the corridor
## burns enemies; passing gates refunds tails + haste once per gate).

var t # the server test node (check / wait / request / dummy / me / events)


func _init(test) -> void:
	t = test


func _of(kind: String) -> Array:
	return t.events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


func _put(c, p: Vector3) -> void:
	if is_instance_valid(c):
		c.global_position = Vector3(p.x, c.global_position.y, p.z)


func _top_up(c: Combatant) -> void:
	var full: float = maxf(float(c.get_attr("BaseMaxHealth", 0.0)), float(c.get_attr("MaxHealth", 0.0)))
	c.set_attr("MaxHealth", full)
	c.set_attr("Health", full)
	c.set_attr("Shield", 0.0)


func _clear(server: Server, list: Array) -> void:
	for c in list:
		if not is_instance_valid(c):
			continue
		for s in ["Stunned", "Slowed", "Rooted", "Invulnerable", "Invisible", "Dashing", "Casting", "Hasted", "Charmed"]:
			server.state.remove(c, s)
		server.tamamo._charms.erase(c.cid)
		server.tamamo._weak.erase(c.cid)
		c.set_attr("CharmWeak", null)
		c.forced_until = 0.0
		_top_up(c)


func _ready_all(server: Server, k: Combatant) -> void:
	for slot in CombatTypes.SLOTS:
		server.cooldowns.reset(k, slot, Net.my_id())


func _end_clones(server: Server) -> void:
	for cid in server.tamamo._clones.keys():
		server.tamamo._end_clone(int(cid), "Test")


func _wisps(owner_cid := 0) -> Array:
	return _of("ProjectileSpawned").filter(func(e): return e.AbilityId == "FoxfireWisp" and str(e.Style) != "WispMini" \
		and (owner_cid == 0 or int(e.Owner) == owner_cid))


## The closest a wisp launched `side` from `from` at `point` comes to it (TamamoLogic.steer_step at 60 Hz).
static func _closest(from: Vector3, point: Vector3, side: float) -> float:
	var w: Dictionary = Defs.ability("FoxfireWisp").Wisp
	var p: Dictionary = Defs.ability("FoxfireWisp").Projectile
	var dir := TamamoLogic.launch_direction(Geo.flat_unit(point - from), side, float(w.LaunchAngle))
	var steer := {"Point": point, "Rate": deg_to_rad(float(w.TurnRate)), "Stop": float(w.Stop)}
	var pos := from
	var best := INF
	var dt := 1.0 / 60.0
	var travelled := 0.0
	while travelled < float(p.Range):
		dir = TamamoLogic.steer_step(dir, pos, steer, dt)
		pos += dir * float(p.Speed) * dt
		travelled += float(p.Speed) * dt
		best = minf(best, Geo.flat(point - pos).length())
	return best


func run(_ally, _target) -> void:
	var before: Vector3 = t.me().global_position
	Net.request("SelectChampion", ["Tamamo"])
	await t.wait(0.2)
	var k: Combatant = t.me()
	var server: Server = t.server
	var tm: TamamoService = server.tamamo
	t.check(k != null and k.champion_id == "Tamamo" and absf(float(k.get_attr("MaxHealth", 0.0)) - 185.0) < 0.5, "playing Tamamo (185 HP)")
	t.check(TamamoLogic.tails(k) == 9, "she starts with 9 tails (attr Tails = %s)" % str(k.get_attr("Tails")))
	var target: Combatant = t.dummy("Target Dummy")
	var heavy: Combatant = t.dummy("Heavy Dummy")
	var strafer: Combatant = t.dummy("Strafing Dummy")
	var homes := {target: target.global_position, heavy: heavy.global_position, strafer: strafer.global_position}
	var stats := []
	server.combat.stat_listeners.append(func(source, stat, amount, tgt):
		stats.append([source, stat, amount, tgt]))
	var base: Vector3 = homes[target]
	var me_at := base + Vector3(12, 0, 0) # east of the target (the west wall is 12 studs behind it)
	var parked := base + Vector3(-30, 0, 25)
	server.state.set_base_move_speed(strafer, 0.0)
	_put(strafer, parked + Vector3(0, 0, 6))
	_put(heavy, parked)
	_put(k, me_at)
	k.set_facing(Vector3.RIGHT)
	_clear(server, [k, target, heavy])
	await t.wait(0.2)

	# --- the steer maths: from 6 to 30 studs a wisp launched 12 deg off arrives within ~1 stud of the point
	var worst := 0.0
	for d in [6.0, 12.0, 20.0, 30.0]:
		for side in [1.0, -1.0]:
			worst = maxf(worst, _closest(Vector3.ZERO, Vector3(d, 0, 0), side))
	t.check(worst < 1.0, "a steered wisp reaches within 1 stud of a point 6-30 studs away (worst %.2f)" % worst)
	var probe := {"Point": Vector3(10, 0, 0), "Rate": 1.0, "Stop": 2.0}
	var turned := TamamoLogic.steer_step(Vector3(0, 0, 1), Vector3.ZERO, probe, 0.1)
	t.check(turned.x > 0.09 and turned.x < 0.11 and probe.get("Done", false) == false, "steer turns by Rate x dt toward the point")
	TamamoLogic.steer_step(Vector3(-1, 0, 0), Vector3.ZERO, probe, 0.1)
	t.check(probe.get("Done", false) == true, "a point behind the wisp (> 100 deg): it flies straight from then on")

	# --- Foxfire Wisp: the spawn carries the steer, alternating launch sides; it hits the target for 8
	tm.set_tails(k, 5) # below PierceAt: no pierce
	tm._wisps.erase(k.cid)
	var hp := target.health()
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.7)
	var w1 := _wisps(k.cid)
	var aim_dir := Geo.flat_unit(base - me_at)
	var launch: float = rad_to_deg(acos(clampf(Geo.flat_unit(w1[0].Direction).dot(aim_dir), -1.0, 1.0))) if w1.size() == 1 else -1.0
	t.check(w1.size() == 1 and str(w1[0].Style) == "Wisp" and w1[0].has("Steer") and absf(launch - 12.0) < 0.5,
		"a wisp launches 12 deg off the aim with its Steer in ProjectileSpawned (%.1f deg, style %s)" % [launch, str(w1[0].Style) if w1.size() == 1 else "-"])
	t.check(absf(hp - target.health() - 8.0) < 0.05, "it curls into the target for 8 (-%.2f)" % (hp - target.health()))
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.6)
	var w2 := _wisps(k.cid)
	var side1 := Geo.flat_unit(w1[0].Direction).cross(aim_dir).y if w1.size() == 1 else 0.0
	var side2 := Geo.flat_unit(w2[0].Direction).cross(aim_dir).y if w2.size() == 1 else 0.0
	t.check(side1 * side2 < 0.0, "the next wisp launches to the other side")
	# the 3rd splits: 3 minis; the middle one flies on into the heavy dummy behind the target
	_put(heavy, base + aim_dir * 5.0)
	await t.wait(0.1)
	var heavy_hp := heavy.health()
	hp = target.health()
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.8)
	var w3 := _wisps(k.cid)
	var minis := _of("ProjectileSpawned").filter(func(e): return str(e.Style) == "WispMini")
	t.check(w3.size() == 1 and str(w3[0].Style) == "Wisp3" and minis.size() == 3, "every 3rd wisp (Wisp3) splits into 3 mini-flames on hit (%d)" % minis.size())
	t.check(absf(hp - target.health() - 8.0) < 0.05 and absf(heavy_hp - heavy.health() - 3.0) < 0.05,
		"the struck target is spared by the minis; one reaches the enemy behind for 3 (target -%.1f, behind -%.1f)" % [hp - target.health(), heavy_hp - heavy.health()])
	# at 9 tails the wisps pierce (WispP): through the target into the enemy behind
	tm.set_tails(k, 9)
	tm._wisps.erase(k.cid)
	await t.wait(0.6)
	heavy_hp = heavy.health()
	hp = target.health()
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.8)
	w1 = _wisps(k.cid)
	t.check(w1.size() == 1 and str(w1[0].Style) == "WispP" and absf(hp - target.health() - 8.0) < 0.05 and absf(heavy_hp - heavy.health() - 8.0) < 0.05,
		"at 9 tails a wisp pierces both (%s: -%.1f, -%.1f)" % [str(w1[0].Style) if w1.size() == 1 else "-", hp - target.health(), heavy_hp - heavy.health()])
	tm.set_tails(k, 5)
	await t.wait(0.6)
	heavy_hp = heavy.health()
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.8)
	w1 = _wisps(k.cid)
	t.check(w1.size() == 1 and str(w1[0].Style) == "Wisp" and absf(heavy_hp - heavy.health()) < 0.05, "below 6 tails it stops at the first enemy")
	_put(heavy, parked)
	_clear(server, [k, target, heavy])

	# --- Nine Tails: spend, NoTails, R needs 5, regrowth
	tm.set_tails(k, 9)
	_ready_all(server, k)
	t.events.clear()
	t.request("Secondary", base)
	await t.wait(0.1)
	t.check(TamamoLogic.tails(k) == 7, "Kitsune-bi spends 2 tails (9 -> %d)" % TamamoLogic.tails(k))
	var placed := _of("LanternsPlaced")
	hp = target.health()
	t.check(placed.size() == 1 and placed[0].Points.size() == 3 and absf(float(placed[0].Delay) - 0.6) < 1e-3,
		"Kitsune-bi places 3 lanterns (LanternsPlaced, Delay 0.6)")
	if placed.size() == 1:
		var pts: Array = placed[0].Points
		var c0: Vector3 = placed[0].Position
		t.check(absf(Geo.flat(pts[0] - c0).length() - 3.0) < 0.05 and Geo.flat(pts[0] - c0).normalized().dot(aim_dir) > 0.99,
			"a triangle of radius 3, one point along the aim")
	await t.wait(0.45)
	t.check(_of("LanternsFired").is_empty() and absf(target.health() - hp) < 0.01, "nothing fires before the delay")
	await t.wait(0.8)
	var fired := _of("LanternsFired")
	var lantern_shots := _of("ProjectileSpawned").filter(func(e): return str(e.Style) == "Lantern")
	t.check(fired.size() == 1 and fired[0].Targets == [target.cid, target.cid, target.cid] and lantern_shots.size() == 3,
		"after 0.6 s each lantern fires at the nearest enemy (%s)" % [str(fired[0].Targets) if fired.size() == 1 else "-"])
	t.check(absf(hp - target.health() - 36.0) < 0.05, "12 damage each (-%.1f)" % (hp - target.health()))
	# nobody in reach (the enemies near are invisible): they fizzle
	_clear(server, [k, target])
	_ready_all(server, k)
	server.state.apply(target, "Invisible", 2.0)
	t.events.clear()
	t.request("Secondary", base)
	await t.wait(1.0)
	fired = _of("LanternsFired")
	t.check(fired.size() == 1 and fired[0].Targets == [0, 0, 0] and _of("ProjectileSpawned").filter(func(e): return str(e.Style) == "Lantern").is_empty(),
		"with no enemy in reach the lanterns fizzle (Targets all 0)")
	server.state.remove(target, "Invisible")
	# NoTails
	_ready_all(server, k)
	tm.set_tails(k, 0)
	tm._regen.erase(k.cid)
	t.events.clear()
	t.request("E", base)
	await t.wait(0.1)
	var refused := _of("AbilityRejected")
	t.check(not refused.is_empty() and refused[0].Reason == "NoTails" and _of("ProjectileSpawned").is_empty(), "a cast she cannot pay is refused NoTails")
	t.check(not TamamoLogic.can_pay(k, Defs.ability("FoxMaskCharm")) and TamamoLogic.can_pay(k, Defs.ability("FoxfireWisp")), "the shared can_pay agrees (wisps are free)")
	# R needs 5
	tm.set_tails(k, 4)
	t.events.clear()
	t.request("R", base)
	await t.wait(0.5)
	refused = _of("AbilityRejected")
	t.check(not refused.is_empty() and refused[0].Reason == "NoTails" and _of("GatesRaised").is_empty(), "Shrine Gates needs 5 tails (4: refused)")
	# regrowth: one tail every 3 s below 9
	tm.set_tails(k, 7)
	tm._regen.erase(k.cid)
	await t.wait(2.7)
	var mid := TamamoLogic.tails(k)
	await t.wait(0.6)
	t.check(mid == 7 and TamamoLogic.tails(k) == 8, "a tail regrows 3 s after dropping below 9 (%d -> %d)" % [mid, TamamoLogic.tails(k)])

	# --- Fox Mask Charm: 6 + Charmed; walks toward her; no casting; the next hit is 30% weaker, once
	_clear(server, [k, target])
	_ready_all(server, k)
	tm.set_tails(k, 9)
	await t.wait(0.1)
	var start_gap := Geo.flat(target.global_position - k.global_position).length()
	hp = target.health()
	t.events.clear()
	t.request("E", base)
	await t.wait(0.5)
	t.check(_of("ProjectileSpawned").filter(func(e): return e.AbilityId == "FoxMaskCharm" and str(e.Style) == "Mask").size() == 1, "the mask flies (Style Mask)")
	var charms := _of("Charmed")
	t.check(charms.size() == 1 and int(charms[0].Target) == target.cid and target.status_active("Charmed") and absf(hp - target.health() - 6.0) < 0.05,
		"the first enemy hit takes 6 and is Charmed (Charmed event)")
	var usable: Array = server.state.can_use(target, "Primary", Defs.ability("FoxfireWisp"))
	t.check(not usable[0] and usable[1] == "Charmed", "a charmed enemy cannot cast (%s)" % usable[1])
	t.check(TamamoLogic.tails(k) == 8, "the charm cost 1 tail")
	await t.wait(1.2) # the 1s charm lands after the 0.35s wind-up + the flight
	var end_gap := Geo.flat(target.global_position - k.global_position).length()
	t.check(start_gap - end_gap > 1.0 and not target.status_active("Charmed"), "it walked toward her while charmed (%.1f -> %.1f studs)" % [start_gap, end_gap])
	t.check(target.get_attr("CharmWeak") != null, "afterwards it is weakened (attr CharmWeak)")
	var mine := k.health()
	t.events.clear()
	server.combat.apply_damage(k, 10.0, target, "Test")
	var first_hit := mine - k.health()
	server.combat.apply_damage(k, 10.0, target, "Test")
	var second_hit := mine - k.health() - first_hit
	t.check(absf(first_hit - 7.0) < 0.05 and absf(second_hit - 10.0) < 0.05 and _of("CharmWeakUsed").size() == 1,
		"its next hit deals 30%% less, once (%.1f then %.1f)" % [first_hit, second_hit])
	_put(target, homes[target])
	_clear(server, [k, target])

	# --- Mirror Fox: an identical decoy that runs to the cursor and mimics her wisps at half damage
	_ready_all(server, k)
	tm.set_tails(k, 5)
	k.set_attr("Health", 150.0)
	var run_to := me_at + Vector3(0, 0, 10)
	t.events.clear()
	t.request("Q", run_to)
	await t.wait(0.1)
	var spawned := _of("MirrorFoxSpawned")
	var clone: Combatant = t.world.get_combatant(int(spawned[0].Cid)) if spawned.size() == 1 else null
	t.check(clone != null and clone.champion_id == "TamamoClone" and clone.display_name == k.display_name and clone.team == k.team,
		"Mirror Fox spawns a TamamoClone on her team under her name")
	if clone == null:
		return
	var same := true
	for key in ["Health", "MaxHealth", "BaseMaxHealth", "Tails"]:
		same = same and str(clone.get_attr(key)) == str(k.get_attr(key))
	t.check(same and int(clone.get_attr("Decoy", 0)) == k.cid and int(k.get_attr("MirrorFox", 0)) == clone.cid,
		"it carries her Health / MaxHealth / Tails (%s/%s, %s) and the Decoy / MirrorFox links" % [str(clone.get_attr("Health")), str(clone.get_attr("MaxHealth")), str(clone.get_attr("Tails"))])
	t.check(TamamoLogic.tails(k) == 3 and TamamoLogic.tails(clone) == 3, "it cost 2 tails and mirrors her tails")
	t.check(TamamoLogic.live_clone(k) == clone, "TamamoLogic.live_clone finds it")
	await t.wait(1.2)
	var run_point: Vector3 = spawned[0].Run
	t.check(Geo.flat(clone.global_position - run_point).length() < 1.0 and Geo.flat(run_point - run_to).length() < 2.0,
		"it ran to the cursor (%.2f from its run point)" % Geo.flat(clone.global_position - run_point).length())
	hp = target.health()
	t.events.clear()
	t.request("Primary", base)
	await t.wait(0.9)
	var hers := _wisps(k.cid)
	var its := _wisps(clone.cid)
	var mimic := _of("AbilityFired").filter(func(e): return int(e.Caster) == clone.cid and e.AbilityId == "FoxfireWisp")
	var damage := _of("Damage").filter(func(e): return int(e.Target) == target.cid)
	var credited := damage.filter(func(e): return int(e.Source) == k.cid).size() == damage.size() and damage.size() == 2
	t.check(hers.size() == 1 and its.size() == 1 and mimic.size() == 1, "it mimics her wisp from where it stands (AbilityFired for the clone)")
	t.check(absf(hp - target.health() - 12.0) < 0.05 and credited, "her 8 + its 4 (half), both credited to her (-%.1f)" % (hp - target.health()))
	# her move is mirrored: she walks east, it walks east
	var clone_at := clone.global_position
	var walk_from := k.global_position
	var steps := 10
	for i in range(steps):
		_put(k, walk_from + Vector3(0.6 * (i + 1), 0, 0))
		await t.wait(0.05)
	await t.wait(0.05)
	var moved := Geo.flat(clone.global_position - clone_at)
	t.check(moved.x > 1.5, "once there it moves the way she moves (%.1f east)" % moved.x)
	_put(k, me_at)
	# two enemy hits end it -- its health drops by the real damage -- and nobody gets a stat or a kill
	stats.clear()
	server.combat.apply_damage(clone, 5.0, target, "Test")
	t.check(clone.alive and absf(clone.health() - 145.0) < 0.05, "a hit lowers its shown health by the damage (%.0f)" % clone.health())
	server.combat.apply_damage(clone, 5.0, target, "Test")
	var ended := _of("MirrorFoxEnded")
	t.check(ended.size() == 1 and str(ended[0].Reason) == "Hits" and not clone.alive and k.get_attr("MirrorFox") == null, "the 2nd hit ends it (Reason Hits)")
	t.check(stats.filter(func(s): return s[3] == clone).is_empty() and _of("Death").filter(func(e): return int(e.Target) == clone.cid).is_empty(),
		"no scoreboard stat and no Death for hitting it")
	var gone_cid := clone.cid
	await t.wait(0.45)
	t.check(t.world.get_combatant(gone_cid) == null, "it is despawned a moment later")
	# expiry
	_ready_all(server, k)
	tm.set_tails(k, 9)
	t.events.clear()
	t.request("Q", run_to)
	await t.wait(4.3)
	ended = _of("MirrorFoxEnded")
	t.check(ended.size() == 1 and str(ended[0].Reason) == "Expired", "unhit, it expires after 4 s")
	# a recast replaces it
	await t.wait(0.4)
	_ready_all(server, k)
	tm.set_tails(k, 9)
	t.events.clear()
	t.request("Q", run_to)
	await t.wait(0.2)
	_ready_all(server, k)
	t.request("Q", run_to + Vector3(4, 0, 0))
	await t.wait(0.2)
	ended = _of("MirrorFoxEnded")
	t.check(_of("MirrorFoxSpawned").size() == 2 and ended.size() == 1 and str(ended[0].Reason) == "Replaced" and tm._clones.size() == 1,
		"a new Mirror Fox replaces the old (one at a time)")
	await t.wait(1.3)

	# --- Swap Step: with the clone alive they trade places; without, a 9-stud hop
	clone = tm.clone_of(k)
	_ready_all(server, k)
	var k_at := Geo.flat(k.global_position)
	var c_at := Geo.flat(clone.global_position) if clone != null else Vector3.ZERO
	t.events.clear()
	t.request("Space", k.global_position + Vector3(9, 0, 0))
	await t.wait(0.05)
	t.check(clone != null and _of("SwapStep").size() == 1 and _of("Dash").is_empty(), "Swap Step with a clone out: a swap, not a dash")
	await t.wait(0.2)
	var swapped := _of("SwapStepped")
	t.check(clone != null and swapped.size() == 1 and not swapped[0].Cancelled and Geo.flat(k.global_position - c_at).length() < 0.6 \
		and Geo.flat(clone.global_position - k_at).length() < 0.6 and clone.alive,
		"she and the clone traded places; it lives on")
	_end_clones(server)
	await t.wait(0.5)
	_ready_all(server, k)
	_put(k, me_at)
	await t.wait(0.1)
	t.events.clear()
	t.request("Space", me_at + Vector3(0, 0, -20))
	await t.wait(0.1)
	var dashes := _of("Dash").filter(func(e): return e.AbilityId == "SwapStep")
	var dv: Vector3 = Geo.flat(dashes[0].To - dashes[0].From) if dashes.size() == 1 else Vector3.ZERO
	t.check(_of("SwapStep").is_empty() and dashes.size() == 1 and absf(dv.length() - 9.0) < 0.3, "no clone: the 9-stud dash (%.1f)" % dv.length())
	await t.wait(0.4)

	# --- Hundred Shrine Gates: the corridor burns enemies in it; passing gates refunds tails + haste, once each
	_clear(server, [k, target, heavy])
	_ready_all(server, k)
	tm.set_tails(k, 9)
	var gate_from := base + Vector3(-6, 0, 0)
	var dir := Vector3.RIGHT
	_put(k, gate_from)
	_put(target, gate_from + dir * 20.0)
	_put(heavy, gate_from + dir * 20.0 + Vector3(0, 0, 12)) # beside the corridor, outside it
	await t.wait(0.1)
	hp = target.health()
	heavy_hp = heavy.health()
	t.events.clear()
	t.request("R", gate_from + dir * 20.0)
	await t.wait(0.4)
	var raised := _of("GatesRaised")
	t.check(raised.size() == 1 and raised[0].Gates.size() == 7 and absf(float(raised[0].Length) - 30.0) < 0.1 and TamamoLogic.tails(k) == 4,
		"Shrine Gates raise 7 gates along 30 studs and cost 5 tails")
	await t.wait(1.0)
	var ticks := _of("GatesTick")
	t.check(ticks.size() >= 1 and ticks[0].Hits.has(target.cid) and not ticks[0].Hits.has(heavy.cid) and absf(heavy_hp - heavy.health()) < 0.01,
		"the corridor burns the enemy inside, not the one beside it")
	t.check(absf((hp - target.health()) - 6.0 * ticks.size()) < 0.05, "6 per tick (%d ticks, -%.0f)" % [ticks.size(), hp - target.health()])
	# run through the first three gates (3, 7.5, 12 studs out), then back over the first
	for i in range(14):
		_put(k, gate_from + dir * (1.0 * (i + 1)))
		await t.wait(0.06)
	var passed := _of("GatePassed")
	var indices := passed.map(func(e): return int(e.Index))
	t.check(indices == [0, 1, 2] and TamamoLogic.tails(k) == 7 and k.status_active("Hasted"),
		"passing gates 0-2 refunds 3 tails (%s, tails %d) and hastes her" % [str(indices), TamamoLogic.tails(k)])
	for i in range(14):
		_put(k, gate_from + dir * (13.0 - i))
		await t.wait(0.06)
	t.check(_of("GatePassed").size() == 3, "each gate refunds once per cast")
	await t.wait(3.8)
	t.check(_of("GatesEnded").size() == 1, "the gates fall after 5 s (GatesEnded)")

	# restore
	_end_clones(server)
	await t.wait(0.4)
	tm.set_tails(k, 9)
	_clear(server, [k, target, heavy, strafer])
	server.state.set_base_move_speed(strafer, float(Defs.champion("TrainingDummy").MoveSpeed))
	for c in homes:
		_put(c, homes[c])
	_put(k, before)
