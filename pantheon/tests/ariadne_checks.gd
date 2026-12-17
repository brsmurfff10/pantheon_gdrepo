class_name AriadneChecks
extends RefCounted
## Ariadne, the Threadspinner's server checks, run by tests/server_test.gd (practice range, the real request
## pipeline): the needle's third-hit stitch, a thread crossing (damage, 40% slow, once a second per thread),
## Snap rooting enemies on a thread and consuming the spindles (and refunding with none), the Reel pull, the
## Labyrinth catching crossings in and out once each, and Silk Swing zipping to a spindle.

var t # the server test node (check / wait / request / dummy / me / events)


func _init(test) -> void:
	t = test


func _of(kind: String) -> Array:
	return t.events.filter(func(e): return e[0] == kind).map(func(e): return e[1])


func _heal_me() -> void:
	var o: Combatant = t.me()
	o.set_attr("MaxHealth", 200.0)
	o.set_attr("Health", 200.0)


## Puts a dummy at `p` and lets one crossing tick see it there.
func _put(c: Combatant, p: Vector3) -> void:
	c.global_position = Vector3(p.x, c.global_position.y, p.z)
	await t.wait(0.12)


func run(ally: Combatant, target: Combatant) -> void:
	Net.request("SelectChampion", ["Ariadne"])
	await t.wait(0.2)
	var o: Combatant = t.me()
	t.check(o != null and o.champion_id == "Ariadne", "playing Ariadne")
	var home := o.global_position
	var heavy: Combatant = t.dummy("Heavy Dummy")
	var heavy_home := heavy.global_position
	var target_home := target.global_position
	var server: Server = t.server
	var stats := {"Disables": 0.0, "Disable": 0.0}
	server.combat.stat_listeners.append(func(source, stat, amount, _t):
		if source == t.me() and stats.has(stat):
			stats[stat] += amount)
	_heal_me()

	# --- Needle: the third hit within 4s stitches (Slowed, 30%)
	o.global_position = heavy.global_position + Vector3(10, 0, 0)
	server.state.remove(heavy, "Slowed")
	t.events.clear()
	var hp: float = heavy.health()
	for i in range(3):
		t.request("Primary", heavy.global_position)
		await t.wait(0.62)
		if i == 1:
			t.check(not heavy.status_active("Slowed"), "two needles do not stitch yet")
	var procs := _of("MarkStacks").filter(func(d): return d.get("Proc") == true and int(d.Target) == heavy.cid)
	t.check(absf(hp - heavy.health() - 27.0) < 0.5, "three needles deal 9 each (-%.0f)" % (hp - heavy.health()))
	t.check(procs.size() == 1 and heavy.status_active("Slowed") and absf(server.state.slow_multiplier(heavy) - 0.7) < 0.01,
		"the third needle stitches: slowed 30%% (multiplier %.2f)" % server.state.slow_multiplier(heavy))

	# --- Spindles: two 16 studs apart string a thread
	var base := target.global_position + Vector3(14, 0, 0)
	o.global_position = base + Vector3(-6, 0, 0)
	t.events.clear()
	t.request("Secondary", base + Vector3(0, 0, 8))
	await t.wait(1.05)
	t.request("Secondary", base + Vector3(0, 0, -8))
	await t.wait(0.45)
	var posts: Array = AriadneLogic.spindles_of(o)
	var threads: Array = server.ariadne.threads_of(o)
	t.check(posts.size() == 2 and threads.size() == 1 and _of("SpindlePlanted").size() == 2,
		"two spindles planted and strung (%d spindles, %d threads)" % [posts.size(), threads.size()])

	# --- crossing the thread: 8 damage + 40% slow, at most once a second per thread
	server.state.remove(target, "Slowed")
	server.state.remove(target, "Rooted")
	await _put(target, base + Vector3(-3, 0, 1))
	hp = target.health()
	t.events.clear()
	await _put(target, base + Vector3(3, 0, 1))
	var crossed := _of("ThreadCrossed")
	t.check(crossed.size() == 1 and int(crossed[0].Target) == target.cid and absf(hp - target.health() - 8.0) < 0.5,
		"crossing the thread hurts (-%.0f, %d crossings)" % [hp - target.health(), crossed.size()])
	t.check(target.status_active("Slowed") and absf(server.state.slow_multiplier(target) - 0.6) < 0.01,
		"the thread slows 40%% (multiplier %.2f)" % server.state.slow_multiplier(target))
	await _put(target, base + Vector3(-3, 0, 1))
	t.check(_of("ThreadCrossed").size() == 1, "crossing back within a second does nothing (%d)" % _of("ThreadCrossed").size())
	await t.wait(1.0)
	await _put(target, base + Vector3(3, 0, 1))
	t.check(_of("ThreadCrossed").size() == 2, "a second later it catches again (%d)" % _of("ThreadCrossed").size())

	# --- Snap: the enemy on the thread is hit and rooted, the spindles are consumed
	server.state.remove(target, "Rooted")
	await _put(target, base + Vector3(0.6, 0, 2))
	await _put(heavy, base + Vector3(9, 0, 0)) # off the thread
	hp = target.health()
	var heavy_hp: float = heavy.health()
	var disables_before: float = stats.Disables
	t.events.clear()
	t.request("Q", o.global_position)
	await t.wait(0.1)
	var snaps := _of("Snapped")
	t.check(not snaps.is_empty() and snaps[0].Hits.has(target.cid) and not snaps[0].Hits.has(heavy.cid) and target.status_active("Rooted")
		and absf(hp - target.health() - 12.0) < 0.5 and absf(heavy_hp - heavy.health()) < 0.5,
		"Snap roots and hurts the enemy on the thread only (-%.0f, rooted %s)" % [hp - target.health(), target.status_active("Rooted")])
	t.check(o.get_attr("Spindles") == null and server.ariadne.spindles(o).is_empty() and _of("SpindleRemoved").size() == 2,
		"Snap consumes the spindles")
	t.check(stats.Disables > disables_before, "the root counts as a disable")
	server.cooldowns.reset(o, "Q", Net.my_id())
	t.events.clear()
	t.request("Q", o.global_position)
	await t.wait(0.05)
	t.request("Q", o.global_position)
	await t.wait(0.05)
	t.check(_of("SnapFizzled").size() == 2 and _of("AbilityRejected").is_empty(), "with no spindles, Snap does nothing and refunds (%d fizzles)" % _of("SnapFizzled").size())

	# --- Reel: hooks the heavy dummy, then after 0.8s pulls it 6 studs toward her
	_heal_me()
	await _put(heavy, heavy_home)
	o.global_position = heavy.global_position + Vector3(14, 0, 0)
	var before := Geo.flat(o.global_position - heavy.global_position).length()
	disables_before = stats.Disable
	t.events.clear()
	t.request("E", heavy.global_position)
	await t.wait(0.6) # the 0.35s wind-up + the flight
	t.check(_of("ReelHooked").size() == 1 and int(_of("ReelHooked")[0].Target) == heavy.cid and _of("ReelPulled").is_empty(),
		"the Reel hooks the first enemy hit (not pulled yet)")
	await t.wait(1.1)
	var after := Geo.flat(o.global_position - heavy.global_position).length()
	t.check(_of("ReelPulled").size() == 1 and before - after >= 5.0 and before - after <= 6.5,
		"after 0.8s it reels them in (%.1f -> %.1f studs)" % [before, after])
	t.check(stats.Disable > disables_before, "the pull counts as disable time (+%.2fs)" % (stats.Disable - disables_before))

	# --- Labyrinth: a 16-stud ring; crossing out and in each catch once
	_heal_me()
	server.state.remove(target, "Rooted")
	var centre := target_home + Vector3(18, 0, 0)
	o.global_position = centre
	await _put(target, centre + Vector3(5, 0, 0))
	await _put(heavy, centre + Vector3(-3, 0, 12))
	t.events.clear()
	t.request("R", centre)
	await t.wait(0.35)
	t.check(_of("LabyrinthRaised").size() == 1, "the Labyrinth rises round her")
	hp = target.health()
	await _put(target, centre + Vector3(11, 0, 0))
	# (the strafing dummy wanders across this ring too: only ours are counted)
	var mine := func(): return _of("LabyrinthCaught").filter(func(d): return int(d.Target) == target.cid or int(d.Target) == heavy.cid)
	var caught: Array = mine.call()
	t.check(caught.size() == 1 and int(caught[0].Target) == target.cid and not caught[0].Inward and target.status_active("Rooted")
		and absf(hp - target.health() - 15.0) < 0.5, "crossing out is caught (-%.0f, rooted %s)" % [hp - target.health(), target.status_active("Rooted")])
	heavy_hp = heavy.health()
	await _put(heavy, centre + Vector3(-3, 0, 4))
	caught = mine.call()
	t.check(caught.size() == 2 and int(caught[1].Target) == heavy.cid and caught[1].Inward and absf(heavy_hp - heavy.health() - 15.0) < 0.5,
		"crossing in is caught (-%.0f)" % (heavy_hp - heavy.health()))
	await _put(target, centre + Vector3(4, 0, 0))
	t.check(mine.call().size() == 2, "once per enemy per Labyrinth")
	await t.wait(5.0)
	t.check(_of("LabyrinthEnded").size() == 1, "the Labyrinth ends after 5s")

	# --- Silk Swing: to the spindle nearest the cursor (16 studs off), else 10 studs toward the cursor
	_heal_me()
	o.global_position = centre
	t.events.clear()
	t.request("Secondary", centre + Vector3(0, 0, 16))
	await t.wait(0.45)
	t.request("Space", centre + Vector3(1, 0, 15))
	await t.wait(0.1)
	var dashes := _of("Dash")
	var anchored := _of("SwingAnchored")
	var to: Vector3 = dashes[0].To if not dashes.is_empty() else centre
	var zipped := Geo.flat(to - centre).length()
	t.check(not anchored.is_empty() and int(anchored[0].SpindleId) > 0 and zipped > 12.0 and Geo.flat(to - (centre + Vector3(0, 0, 16))).length() < 2.5,
		"Silk Swing zips to the spindle (%.1f studs)" % zipped)
	await t.wait(0.6)
	server.cooldowns.reset(o, "Space", Net.my_id())
	server.ariadne._clear_spindles(o, "Test")
	o.global_position = centre
	t.events.clear()
	t.request("Space", centre + Vector3(30, 0, 0))
	await t.wait(0.1)
	dashes = _of("Dash")
	to = dashes[0].To if not dashes.is_empty() else centre
	t.check(not dashes.is_empty() and absf(Geo.flat(to - centre).length() - 10.0) < 0.6, "with no spindle in reach it zips 10 studs (%.1f)" % Geo.flat(to - centre).length())
	await t.wait(0.6)

	server.state.remove(target, "Rooted")
	server.state.remove(heavy, "Rooted")
	await _put(target, target_home)
	await _put(heavy, heavy_home)
	o.global_position = home
