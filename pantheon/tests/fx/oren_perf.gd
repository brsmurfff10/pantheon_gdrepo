extends "res://tests/fx/module_bench.gd"
## Oren's kit through real casts (OrenFx draws the server's events), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/oren_perf.tscn [-- --out=<dir>] [--zoom=0.45] [--shots=0]
## First the heavy case measured cold (the very first Ink Step pool + a Final Calligraphy on four enemies, nothing
## cast before), then the screenshot tour of all six abilities + the body (<out>/oren_<beat>.png), then the
## heavy case again warm. Per run: worst / average frame time, peak draw calls and nodes; frames over 20 ms listed.

var _shots := true


func _init() -> void:
	champion = "Oren"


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


## Four enemies round him (two carrying 3 strokes), a pool down, then the Final.
func _heavy() -> void:
	var d := _dummies()
	place(Vector3(0, 0, 0.1))
	var spots := [Vector3(5, 0, 2), Vector3(-5, 0, 3), Vector3(1, 0, 7), Vector3(-2, 0, -6)]
	for i in range(d.size()):
		_put(d[i], spots[i])
	place(Vector3(-0.5, 0, 0.5))
	_cast("Space", Vector3(-10, 0, 0))
	await wait(0.12)
	me().global_position = target().global_position + Vector3(0.5, 0, 0.5)
	server.oren.set_strokes(d[0], 3, me())
	server.oren.set_strokes(d[1], 3, me())
	_put(d[3], Vector3(-1.5, 0, 0.5)) # wading in the pool
	_cast("R", Vector3(5, 0, 2))


func _reset() -> void:
	server.cooldowns.reset_all(me(), Net.my_id())
	for c in _dummies():
		for s in ["Stunned", "Slowed", "Rooted"]:
			server.state.remove(c, s)
		c.set_attr("Health", c.get_attr("MaxHealth"))


func _tour() -> void:
	var t := target()
	var heavy := target("Heavy Dummy")
	# the body
	place(Vector3(6, 0, 3))
	await wait(0.4)
	await shot("oren_body")
	# LMB: the three cuts
	_reset()
	place(Vector3(4, 0, 0))
	_cast("Primary")
	await wait(0.2)
	await shot("oren_lmb1")
	await wait(0.25)
	_cast("Primary")
	await wait(0.2)
	await shot("oren_lmb2")
	await wait(0.3)
	_cast("Primary")
	await wait(0.32)
	await shot("oren_lmb3")
	await wait(0.4)
	await shot("oren_lmb_marks3")
	# RMB: the stance, a melee hit on it, the counter, the stun
	await wait(1.0)
	_reset()
	server.oren.set_strokes(t, 0, null)
	place(Vector3(5, 0, 0))
	_cast("Secondary")
	await wait(0.1)
	await shot("oren_rmb_stance")
	server.abilities.force_cast(t, "ShadeCombo", me().global_position)
	await wait(0.18)
	await shot("oren_rmb_clash")
	await wait(0.12)
	await shot("oren_rmb_counter")
	await wait(0.4)
	await shot("oren_rmb_stun")
	# Q: the lunge through two, the statue, the snap back
	await wait(1.2)
	_reset()
	place(Vector3(-4, 0, 0))
	_put(heavy, Vector3(3, 0, 0.8))
	_cast("Q", Vector3(10, 0, 0))
	await wait(0.12)
	await shot("oren_q_lunge")
	await wait(0.4)
	await shot("oren_q_statue")
	_cast("Q", Vector3(10, 0, 0))
	await wait(0.1)
	await shot("oren_q_return")
	await wait(0.3)
	await shot("oren_q_burst")
	# E: a 3-stroke seal (stamp, crown, stun, print), then a 1-stroke one
	await wait(0.8)
	_reset()
	_put(heavy, Vector3(0, 0, 18))
	place(Vector3(4, 0, 0))
	server.oren.set_strokes(t, 3, me())
	await wait(0.3)
	await shot("oren_e_marked3")
	_cast("E")
	await wait(0.28)
	await shot("oren_e_seal3")
	await wait(0.25)
	await shot("oren_e_seal3_after")
	await wait(1.6)
	_reset()
	server.cooldowns.reset_all(me(), Net.my_id())
	server.oren.set_strokes(t, 1, me())
	_cast("E")
	await wait(0.25)
	await shot("oren_e_seal1")
	# R: wind-up, flickers, the freeze, everything landing + the glyph, the ending
	await wait(1.5)
	_reset()
	var d := _dummies()
	place(Vector3(0, 0, 0.1))
	var spots := [Vector3(5, 0, 2), Vector3(-5, 0, 3), Vector3(1, 0, 7), Vector3(-2, 0, -6)]
	for i in range(d.size()):
		_put(d[i], spots[i])
	place(Vector3(0.5, 0, 0.5))
	server.oren.set_strokes(d[0], 3, me())
	server.oren.set_strokes(d[3], 3, me())
	_cast("R", Vector3(5, 0, 2))
	await wait(0.25)
	await shot("oren_r_windup")
	await wait(0.35)
	await shot("oren_r_flickers")
	await wait(0.3)
	await shot("oren_r_freeze")
	await wait(0.2)
	await shot("oren_r_complete")
	await wait(0.3)
	await shot("oren_r_glyph")
	await wait(0.9)
	await shot("oren_r_ending")
	# SPACE: the blink, the pool, an enemy wading in it
	await wait(1.0)
	_reset()
	for i in range(d.size()):
		_put(d[i], spots[i] * 2.5)
	place(Vector3(0, 0, 0.1))
	_cast("Space", Vector3(10, 0, 0))
	await wait(0.12)
	await shot("oren_space_blink")
	me().global_position += Vector3(6, 0, 0)
	_put(t, Vector3(0.5, 0, 0.5))
	await wait(0.6)
	await shot("oren_space_pool_wade")
	_put(t, Vector3(-7, 0, 0))
	await wait(0.7)
	await shot("oren_space_wade_after")
	await wait(1.5)


func bench() -> void:
	_shots = _options.get("shots", "1") != "0"
	await wait(2.0) # the prewarm (PlutusFx draws every export once when the body is in)
	await _measure("idle", func(): pass, 1.0)
	await _measure("cold_pool_final", _heavy, 2.5)
	if _shots:
		await wait(1.0)
		await _tour()
	_reset()
	await wait(1.0)
	await _measure("warm_pool_final", _heavy, 2.5)
	await shot("oren_perf_final_pool")
