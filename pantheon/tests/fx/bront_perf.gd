extends "res://tests/fx/module_bench.gd"
## Bront's kit through real casts (BrontFx draws the server's events), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/bront_perf.tscn [-- --out=<dir>] [--zoom=0.45] [--shots=0]
## First the heavy case measured cold (the very first Leap + Iron Rally + Bulwark + Charge together, nothing cast before),
## then the screenshot tour of all six abilities (<out>/bront_<beat>.png), then the heavy case again warm. Per run:
## worst / average frame time, peak draw calls and nodes; frames over 20 ms listed.

var _shots := true


func _init() -> void:
	champion = "Bront"


func _aim(offset: Vector3) -> void:
	client.aim_override = target().global_position + offset


func _cast(slot: String, offset := Vector3.ZERO) -> void:
	_aim(offset)
	client.abilities.try_cast(slot)


func _named(n: String) -> Combatant:
	for c in world.combatant_list():
		if c.display_name == n and c.alive:
			return c
	return null


func _dummies() -> Array:
	var out := [target(), target("Heavy Dummy"), target("Strafing Dummy")]
	var b := _named("Brawler Dummy")
	if b != null:
		out.append(b)
	return out


func _put(c: Combatant, offset: Vector3) -> void:
	if c == null:
		return
	var t := target()
	c.global_position = Vector3(t.global_position.x + offset.x, c.global_position.y, t.global_position.z + offset.z)


func _measure(label: String, run: Callable, seconds: float) -> void:
	await wait(0.2)
	var worst := 0.0
	var total := 0.0
	var frames := 0
	var draws := 0
	var nodes := 0
	await run.call()
	var spikes := []
	var start := Time.get_ticks_usec()
	var last := start
	while Time.get_ticks_usec() - start < seconds * 1e6:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		worst = maxf(worst, dt)
		if dt > 20.0:
			spikes.append("%.0fms@%.2fs" % [dt, (now - start) / 1e6])
		total += dt
		frames += 1
		draws = maxi(draws, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		nodes = maxi(nodes, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)))
	print("PERF %-18s frames=%d avg=%.2fms worst=%.2fms draws=%d nodes=%d" % [label, frames, total / frames, worst, draws, nodes])
	print("  spikes>20ms ", spikes)


func _reset() -> void:
	server.cooldowns.reset_all(me(), Net.my_id())
	for c in _dummies():
		if c == null:
			continue
		for s in ["Stunned", "Slowed", "Snared", "Rooted"]:
			server.state.remove(c, s)
		c.set_attr("Health", c.get_attr("MaxHealth"))


## Leap onto the dummies, war cry on landing, then the guard and a charge: every heavy clip at once.
func _heavy() -> void:
	var d := _dummies()
	place(Vector3(-14, 0, 0))
	var spots := [Vector3(0, 0, 0), Vector3(2, 0, 2), Vector3(-2, 0, -2), Vector3(9, 0, 0)]
	for i in range(d.size()):
		_put(d[i], spots[i])
	_cast("Space", Vector3(0, 0, 0))
	await wait(1.15)
	_cast("R")
	await wait(0.2)
	_cast("Q")
	await wait(0.3)
	_cast("E", Vector3(9, 0, 0))


func _tour() -> void:
	var t := target()
	var heavy := target("Heavy Dummy")
	# the body
	_reset()
	place(Vector3(6, 0, 3))
	await wait(0.5)
	await shot("bront_body")
	# LMB: the chop (floor bite), the heavy sweep
	place(Vector3(4, 0, 0))
	await wait(0.3)
	_cast("Primary")
	await wait(0.25)
	await shot("bront_lmb1")
	await wait(0.2)
	_cast("Primary")
	await wait(0.33)
	await shot("bront_lmb2")
	await wait(0.15)
	await shot("bront_lmb2_after")
	# RMB: the throw in flight, the hit + chains, the snare loosening; a miss biting the floor
	await wait(1.0)
	_reset()
	place(Vector3(16, 0, 0))
	_cast("Secondary")
	await wait(0.62)
	await shot("bront_rmb_fly")
	await wait(0.18)
	await shot("bront_rmb_hit")
	await wait(0.6)
	await shot("bront_rmb_snare")
	await wait(1.0)
	_reset()
	place(Vector3(12, 0, 8))
	_cast("Secondary", Vector3(2, 0, 16))
	await wait(1.3)
	await shot("bront_rmb_miss")
	# Q: the plates rising, a shot pinging off, a melee blow stunning the attacker
	await wait(0.6)
	_reset()
	place(Vector3(4, 0, 0))
	_cast("Q")
	await wait(0.35)
	await shot("bront_q_guard")
	var shooter := _named("Shooter Dummy")
	if shooter != null:
		shooter.global_position = me().global_position + me().facing() * 12.0 + Vector3(0, 0, 1)
		server.abilities.force_cast(shooter, "ArcaneBolt", me().global_position)
	await wait(0.45)
	await shot("bront_q_ping")
	server.abilities.force_cast(t, "ShadeCombo", me().global_position)
	await wait(0.35)
	await shot("bront_q_block")
	await wait(2.4)
	await shot("bront_q_end")
	# E: brace, rush with the dummy in the path, the carry; the wall slam (a dummy pinned at the arena edge)
	await wait(0.6)
	_reset()
	place(Vector3(16, 0, 0))
	_put(heavy, Vector3(0, 0, 30))
	_cast("E", Vector3(-10, 0, 0))
	await wait(0.18)
	await shot("bront_e_brace")
	await wait(0.2)
	await shot("bront_e_rush")
	await wait(0.2)
	await shot("bront_e_carry")
	await wait(0.5)
	await shot("bront_e_after")
	# the slam itself: BrontFx's wall-slam path, fed the events a carry into a wall sends
	_reset()
	place(Vector3(5, 0, 0))
	var bfx = client.effects.bront
	bfx._charges[me().cid] = {"Dir": Vector3(-1, 0, 0), "Until": Sched.clock() + 1.0}
	server.combat.apply_status(me(), t, "Stunned", 0.75)
	await wait(0.12)
	await shot("bront_e_slam")
	await wait(0.4)
	await shot("bront_e_slam_after")
	# R: the war cry rings + the coats on the allies
	await wait(0.8)
	_reset()
	place(Vector3(4, 0, 0))
	var n := 0
	for c in world.combatant_list():
		if c.display_name == "Ally Dummy" and c.alive and n < 2:
			c.global_position = me().global_position + Vector3(4.0 + 3.0 * n, 0, 4.0 - 8.0 * n)
			n += 1
	await wait(0.2)
	_cast("R")
	await wait(0.12)
	await shot("bront_r_rings")
	await wait(0.3)
	await shot("bront_r_rings2")
	await wait(1.0)
	await shot("bront_r_coats")
	# SPACE: launch, high arc, meteor descent, crater + snare
	await wait(2.2)
	_reset()
	place(Vector3(18, 0, 0))
	_put(heavy, Vector3(2, 0, 2))
	_cast("Space", Vector3(0, 0, 0))
	await wait(0.2)
	await shot("bront_space_launch")
	await wait(0.35)
	await shot("bront_space_arc")
	await wait(0.3)
	await shot("bront_space_meteor")
	await wait(0.2)
	await shot("bront_space_land")
	await wait(0.35)
	await shot("bront_space_crater")
	await wait(0.9)
	await shot("bront_space_snare")
	await wait(1.2)


func bench() -> void:
	_shots = _options.get("shots", "1") != "0"
	await wait(2.0)
	await _measure("idle", func(): pass, 1.0)
	await _measure("cold_leap_rally_q_e", _heavy, 3.0)
	if _shots:
		await wait(1.0)
		await _tour()
	_reset()
	await wait(3.5)
	await _measure("warm_leap_rally_q_e", _heavy, 3.0)
	await shot("bront_perf_heavy")
