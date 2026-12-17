extends "res://tests/fx/module_bench.gd"
## Tamamo's kit through real casts (TamamoFx draws the server's events, BodyAnim poses her), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/tamamo_perf.tscn [-- --out=<dir>] [--zoom=0.45] [--shots=0]
##   [--compare=Lyra]  (runs the same frame measurement on another champion's perf scene afterwards is up to you: this
##   prints PERF lines labelled with the champion so two runs side by side compare)
## An allied champion is spawned on her team (the ally view of the Mirror Fox's tell: the local player IS her team).
## First the heavy case cold (Shrine Gates + lanterns + a Mirror Fox mimicking wisps + the mask, nothing cast before),
## then the screenshot tour (<out>/tamamo_<beat>.png), then the heavy case warm. Per run: worst / average frame time,
## peak draw calls and nodes; frames over 20 ms.

var _shots := true
var _allies: Array = []
var _home := Vector3.INF


func _init() -> void:
	champion = "Tamamo"


func _aim_at(p: Vector3) -> void:
	client.aim_override = p


func _cast(slot: String, at: Vector3) -> void:
	_aim_at(at)
	client.abilities.try_cast(slot)


func _dummies() -> Array:
	var out := [target(), target("Heavy Dummy"), target("Strafing Dummy")]
	for c in world.combatant_list():
		if c.display_name == "Brawler Dummy":
			out.append(c)
			break
	return out


func _spawn_allies() -> void:
	for id in ["Khepri"]:
		var c: Combatant = server.spawn_combatant({"Name": "Ally " + id, "TeamId": me().team, "ChampionId": id, "Peer": 0,
			"Position": me().global_position + Vector3(4, 0, 4), "Facing": Vector3(1, 0, 0)})
		server.combat.register(c, me().team, id, 280.0, false)
		server.state.set_base_move_speed(c, 0.0)
		_allies.append(c)


func _put(c: Combatant, p: Vector3) -> void:
	c.global_position = Vector3(p.x, c.global_position.y, p.z)


func _measure(label: String, run: Callable, seconds: float) -> void:
	await wait(0.2)
	var worst := 0.0
	var total := 0.0
	var frames := 0
	var draws := 0
	var nodes := 0
	var spikes := []
	var start := Time.get_ticks_usec()
	var last := start
	var go := func():
		await run.call()
	go.call()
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
	print("PERF %-26s frames=%d avg=%.2fms worst=%.2fms draws=%d nodes=%d" % [label, frames, total / frames, worst, draws, nodes])
	print("  spikes>20ms ", spikes)


func _reset(tails := 9) -> void:
	server.cooldowns.reset_all(me(), Net.my_id())
	server.tamamo.set_tails(me(), tails)
	for c in _dummies() + _allies:
		for s in ["Stunned", "Slowed", "Rooted", "Hasted", "Charmed"]:
			server.state.remove(c, s)
		c.set_attr("Health", float(c.get_attr("MaxHealth", 200.0)))


## Tamamo with an ally, four enemies spread in front.
func _layout() -> Vector3:
	var t := target()
	if _home == Vector3.INF:
		_home = me().global_position # inside the arena (the practice spawn); the target dummy stands near a wall
	var c := _home
	_put(me(), c)
	_put(_allies[0], c + Vector3(-4, 0, 5))
	var d := _dummies()
	var spots := [Vector3(9, 0, 0), Vector3(8, 0, -5), Vector3(12, 0, 4), Vector3(6, 0, 6)]
	for i in range(d.size()):
		_put(d[i], c + spots[i])
	me().set_facing(t.global_position - c)
	return c


func _heavy() -> void:
	_reset()
	var c := _layout()
	_cast("R", target().global_position)
	await wait(0.5)
	_cast("Secondary", target().global_position)
	await wait(0.2)
	_cast("Q", c + Vector3(6, 0, -8))
	await wait(0.3)
	for i in range(4):
		server.cooldowns.reset(me(), "Primary", Net.my_id())
		_cast("Primary", target().global_position)
		await wait(0.28)
	_cast("E", target("Heavy Dummy").global_position)
	await wait(0.5)
	server.tamamo.set_tails(me(), 9)
	server.cooldowns.reset(me(), "Secondary", Net.my_id())
	_cast("Secondary", target("Strafing Dummy").global_position)


func _tour() -> void:
	var t := target()
	_reset()
	var c := _layout()
	await wait(0.6)
	await shot("tamamo_body")
	# passive: spend tails (the outer pair burns), then watch one regrow
	server.tamamo.set_tails(me(), 7)
	await wait(0.1)
	await shot("tamamo_tails_burn")
	await wait(0.5)
	await shot("tamamo_tails_7")
	server.tamamo.set_tails(me(), 8)
	await wait(0.2)
	await shot("tamamo_tails_grow")
	# LMB: three wisps (the third splits)
	_reset()
	c = _layout()
	_put(target("Heavy Dummy"), t.global_position + Vector3(4, 0, 1))
	for i in range(3):
		server.cooldowns.reset(me(), "Primary", Net.my_id())
		_cast("Primary", t.global_position)
		await wait(0.12)
		await shot("tamamo_lmb_flight%d" % i)
		await wait(0.18)
		if i == 2:
			await shot("tamamo_lmb_split")
		await wait(0.2)
	# RMB Kitsune-bi
	await wait(0.3)
	_reset()
	c = _layout()
	_cast("Secondary", c + Vector3(7, 0, 0))
	await wait(0.25)
	await shot("tamamo_rmb_lanterns")
	await wait(0.45)
	await shot("tamamo_rmb_fire")
	await wait(0.25)
	await shot("tamamo_rmb_burn")
	# Q Mirror Fox: the poof, the clone running (her team sees the tell), both shooting
	await wait(0.8)
	_reset()
	c = _layout()
	_cast("Q", c + Vector3(4, 0, -9))
	await wait(0.12)
	await shot("tamamo_q_poof")
	await wait(0.6)
	await shot("tamamo_q_clone")
	server.cooldowns.reset(me(), "Primary", Net.my_id())
	_cast("Primary", t.global_position)
	await wait(0.15)
	await shot("tamamo_q_mimic")
	# SPACE: swap with the clone
	await wait(0.4)
	_cast("Space", c + Vector3(0, 0, 8))
	await wait(0.08)
	await shot("tamamo_space_swap")
	await wait(0.2)
	await shot("tamamo_space_swapped")
	await wait(1.5)
	await shot("tamamo_q_end")
	await wait(0.5)
	server.cooldowns.reset(me(), "Space", Net.my_id())
	_cast("Space", me().global_position + Vector3(0, 0, -12))
	await wait(0.1)
	await shot("tamamo_space_dash")
	# E Fox Mask Charm
	await wait(0.8)
	_reset()
	c = _layout()
	_cast("E", t.global_position)
	await wait(0.2)
	await shot("tamamo_e_mask")
	await wait(0.2)
	await shot("tamamo_e_charmed")
	await wait(0.4)
	await shot("tamamo_e_charmed2")
	await wait(0.6)
	await shot("tamamo_e_mark")
	# R Hundred Shrine Gates
	await wait(1.0)
	_reset()
	c = _layout()
	_cast("R", t.global_position)
	await wait(0.45)
	await shot("tamamo_r_rise")
	await wait(0.5)
	await shot("tamamo_r_gates")
	# she runs the corridor (the gates refund tails)
	var dir := (t.global_position - c).normalized()
	for i in range(14):
		_put(me(), c + dir * (2.0 + i * 2.2))
		await wait(0.05)
		if i == 6:
			await shot("tamamo_r_run")
	await wait(3.0)
	await shot("tamamo_r_burn")
	await wait(1.0)


func bench() -> void:
	_shots = _options.get("shots", "1") != "0"
	_spawn_allies()
	await wait(2.0)
	await _measure("idle", func(): pass, 1.0)
	await _measure("cold_gates_lanterns_clone", _heavy, 5.0)
	if _shots:
		await wait(4.0)
		await _tour()
	await wait(4.0)
	await _measure("warm_gates_lanterns_clone", _heavy, 5.0)
