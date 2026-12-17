extends "res://tests/fx/module_bench.gd"
## Khepri's kit through real casts (KhepriFx draws the server's events), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/khepri_perf.tscn [-- --out=<dir>] [--zoom=0.45] [--shots=0]
## First the heavy case measured cold (the very first Sandwall + Sinkhole + Rolling Sun together, nothing cast
## before), then the screenshot tour of the passive, all six abilities + the body (<out>/khepri_<beat>.png), then the
## heavy case again warm. Per run: worst / average frame time, peak draw calls and nodes; frames over 20 ms listed.

var _shots := true


func _init() -> void:
	champion = "Khepri"


func _aim(offset: Vector3) -> void:
	client.aim_override = target().global_position + offset


func _cast(slot: String, offset := Vector3.ZERO) -> void:
	_aim(offset)
	client.abilities.try_cast(slot)


func _dummies() -> Array:
	var out := [target(), target("Heavy Dummy"), target("Strafing Dummy")]
	for c in world.combatant_list():
		if c.display_name == "Brawler Dummy":
			out.append(c)
			break
	return out


func _put(c: Combatant, offset: Vector3) -> void:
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
	print("PERF %-16s frames=%d avg=%.2fms worst=%.2fms draws=%d nodes=%d" % [label, frames, total / frames, worst, draws, nodes])
	print("  spikes>20ms ", spikes)


## A wall, a pit and the roll all at once (the three heavy clips), the dummies in the way.
func _heavy() -> void:
	var d := _dummies()
	place(Vector3(-10, 0, 0))
	var spots := [Vector3(0, 0, 0), Vector3(6, 0, 1), Vector3(9, 0, -9), Vector3(3, 0, 8)]
	for i in range(d.size()):
		_put(d[i], spots[i])
	_cast("Secondary", Vector3(9, 0, -6))
	await wait(0.2)
	_cast("E", Vector3(3, 0, 8))
	await wait(0.25)
	_cast("R", Vector3(12, 0, 0))


func _reset() -> void:
	server.cooldowns.reset_all(me(), Net.my_id())
	for c in _dummies():
		for s in ["Stunned", "Slowed", "Rooted"]:
			server.state.remove(c, s)
		c.set_attr("Health", c.get_attr("MaxHealth"))


func _armour(level: int) -> void:
	var entry = server.khepri._armour.get(me().cid)
	if entry == null:
		return
	for i in range(level):
		entry.Next = Sched.clock()
		await wait(0.15)


func _tour() -> void:
	var t := target()
	var heavy := target("Heavy Dummy")
	var d := _dummies()
	# the body
	place(Vector3(6, 0, 3))
	await wait(0.4)
	await shot("khepri_body")
	# passive: the plates at 1 and 2, then breaking
	await _armour(1)
	await wait(0.4)
	await shot("khepri_passive_1")
	await _armour(1)
	await wait(0.9)
	await shot("khepri_passive_2")
	server.combat.apply_damage(me(), 25.0, t, "Test")
	await wait(0.25)
	await shot("khepri_passive_break")
	server.combat.apply_damage(me(), 25.0, t, "Test")
	await wait(0.3)
	await shot("khepri_passive_break2")
	# LMB: the sweep, the slam + crack + knockback
	await wait(0.8)
	_reset()
	place(Vector3(-4, 0, 0))
	_cast("Primary")
	await wait(0.38)
	await shot("khepri_lmb1")
	await wait(0.4)
	_cast("Primary")
	await wait(0.5)
	await shot("khepri_lmb2")
	await wait(0.2)
	await shot("khepri_lmb2_after")
	# RMB: the wall rising (knocking the dummy up), standing, a shot on it, crumbling
	await wait(1.0)
	_reset()
	place(Vector3(-10, 0, 0))
	_put(heavy, Vector3(12, 0, 0))
	_cast("Secondary")
	await wait(0.35)
	await shot("khepri_rmb_rise")
	await wait(0.6)
	await shot("khepri_rmb_wall")
	for c in world.combatant_list():
		if c.display_name == "Shooter Dummy" and c.alive:
			c.global_position = t.global_position + Vector3(10, 0, 2)
			server.abilities.force_cast(c, "ArcaneBolt", me().global_position)
			break
	await wait(0.3)
	await shot("khepri_rmb_hit")
	await wait(2.1)
	await shot("khepri_rmb_crumble")
	# Q: the shell closing, allies coated, a hit pinging off
	await wait(0.8)
	_reset()
	place(Vector3(-3, 0, 0))
	var n := 0
	for c in world.combatant_list():
		if c.display_name == "Ally Dummy" and c.alive and n < 2:
			c.global_position = me().global_position + Vector3(2.5 + 9.0 * n, 0, 4.0)
			n += 1
	await wait(0.2)
	_cast("Q")
	await wait(0.3)
	await shot("khepri_q_shell")
	server.abilities.force_cast(t, "ShadeCombo", me().global_position)
	await wait(0.35)
	await shot("khepri_q_ping")
	await wait(2.6)
	await shot("khepri_q_end")
	# E: the bulge, the pit dragging the dummy, the fill
	await wait(0.6)
	_reset()
	place(Vector3(-14, 0, 0))
	_cast("E", Vector3(-2, 0, 0))
	await wait(0.45)
	await shot("khepri_e_bulge")
	await wait(0.6)
	await shot("khepri_e_pit")
	await wait(0.9)
	await shot("khepri_e_drag")
	await wait(0.9)
	await shot("khepri_e_fill")
	# R: the curl, the roll through two, the unfurl
	await wait(1.0)
	_reset()
	place(Vector3(-10, 0, 0))
	_put(heavy, Vector3(6, 0, 1))
	_cast("R", Vector3(12, 0, 0))
	await wait(0.2)
	await shot("khepri_r_curl")
	await wait(0.9)
	await shot("khepri_r_roll")
	await wait(0.4)
	await shot("khepri_r_hit")
	await wait(1.25)
	await shot("khepri_r_unfurl")
	# SPACE: the surge carrying the dummy, the slam
	await wait(1.2)
	_reset()
	place(Vector3(-5, 0, 0))
	_put(heavy, Vector3(0, 0, 18))
	_cast("Space", Vector3(6, 0, 0))
	await wait(0.15)
	await shot("khepri_space_surge")
	await wait(0.25)
	await shot("khepri_space_slam")
	await wait(1.5)


func bench() -> void:
	_shots = _options.get("shots", "1") != "0"
	await wait(2.0)
	await _measure("idle", func(): pass, 1.0)
	await _measure("cold_wall_pit_roll", _heavy, 3.0)
	if _shots:
		await wait(1.0)
		await _tour()
	_reset()
	await wait(3.5)
	await _measure("warm_wall_pit_roll", _heavy, 3.0)
	await shot("khepri_perf_heavy")
