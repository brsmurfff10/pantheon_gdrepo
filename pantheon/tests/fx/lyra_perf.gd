extends "res://tests/fx/module_bench.gd"
## Lyra's kit through real casts (LyraFx draws the server's events, BodyAnim poses her), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/lyra_perf.tscn [-- --out=<dir>] [--zoom=0.45] [--shots=0]
## Two allied champions (toon bodies) are spawned on her team so the heals / shields / swap have someone to land on.
## First the heavy case cold (Grand Finale + Chorus + Crescendo + Note Shots + Discord with 6+ bodies about, nothing
## cast before), then the screenshot tour (<out>/lyra_<beat>.png), then the heavy case warm. Per run: worst / average
## frame time, peak draw calls and nodes; frames over 20 ms.

var _shots := true
var _allies: Array = []


func _init() -> void:
	champion = "Lyra"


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
	for id in ["Bront", "Ostra"]:
		var c: Combatant = server.spawn_combatant({"Name": "Ally " + id, "TeamId": me().team, "ChampionId": id, "Peer": 0,
			"Position": me().global_position + Vector3(4, 0, 4), "Facing": Vector3(1, 0, 0)})
		server.combat.register(c, me().team, id, 200.0, false)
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


func _reset() -> void:
	server.cooldowns.reset_all(me(), Net.my_id())
	for c in _dummies() + _allies:
		for s in ["Stunned", "Slowed", "Rooted", "Hasted"]:
			server.state.remove(c, s)
		c.set_attr("Health", float(c.get_attr("MaxHealth", 200.0)) * (0.55 if _allies.has(c) else 1.0))


## Lyra in the middle of a clump: two allies, four enemies; Chorus, Crescendo, Note Shots, Discord, then the Finale.
func _layout() -> Vector3:
	var t := target()
	var c := t.global_position + Vector3(-9, 0, 0)
	_put(me(), c)
	_put(_allies[0], c + Vector3(3, 0, 4))
	_put(_allies[1], c + Vector3(-4, 0, -3))
	var d := _dummies()
	var spots := [Vector3(7, 0, 1), Vector3(5, 0, -6), Vector3(-6, 0, 7), Vector3(9, 0, 5)]
	for i in range(d.size()):
		_put(d[i], c + spots[i])
	return c


func _heavy() -> void:
	_reset()
	var c := _layout()
	_cast("Secondary", c)
	await wait(0.15)
	_cast("Q", _allies[0].global_position)
	await wait(0.2)
	for i in range(3):
		server.cooldowns.reset(me(), "Primary", Net.my_id())
		_cast("Primary", target().global_position)
		await wait(0.3)
	_cast("E", target().global_position)
	await wait(0.4)
	_cast("R", c)
	await wait(2.2)
	server.cooldowns.reset(me(), "Secondary", Net.my_id())
	_cast("Secondary", c)


func _tour() -> void:
	var t := target()
	_reset()
	var c := _layout()
	me().set_facing(t.global_position - me().global_position)
	await wait(0.6)
	await shot("lyra_body")
	await wait(0.4)
	await shot("lyra_tempo_beat")
	# LMB: the note in flight, the hit, the bounce to the ally near the target
	_put(_allies[0], t.global_position + Vector3(-2, 0, 5))
	_cast("Primary", t.global_position)
	await wait(0.12)
	await shot("lyra_lmb_flight")
	await wait(0.12)
	await shot("lyra_lmb_hit")
	await wait(0.12)
	await shot("lyra_lmb_bounce")
	await wait(0.25)
	await shot("lyra_lmb_heal")
	# RMB Chorus
	await wait(0.6)
	_reset()
	c = _layout()
	_cast("Secondary", c)
	await wait(0.35)
	await shot("lyra_rmb_chorus")
	await wait(0.45)
	await shot("lyra_rmb_tick")
	await wait(0.6)
	await shot("lyra_rmb_song")
	# Q Crescendo on the melee ally
	await wait(1.6)
	_reset()
	c = _layout()
	_cast("Q", _allies[0].global_position)
	await wait(0.12)
	await shot("lyra_q_send")
	await wait(0.3)
	await shot("lyra_q_coat")
	await wait(0.4)
	await shot("lyra_q_coat2")
	# E Discord
	await wait(2.5)
	_reset()
	c = _layout()
	_put(target("Heavy Dummy"), c + Vector3(6, 0, -2))
	_put(t, c + Vector3(5, 0, 2))
	_cast("E", t.global_position)
	await wait(0.12)
	await shot("lyra_e_wind")
	await wait(0.16)
	await shot("lyra_e_cone")
	await wait(0.3)
	await shot("lyra_e_slow")
	# R Grand Finale
	await wait(1.5)
	_reset()
	c = _layout()
	_cast("R", c)
	await wait(0.5)
	await shot("lyra_r_channel")
	await wait(0.8)
	await shot("lyra_r_channel_late")
	await wait(0.3)
	await shot("lyra_r_blast")
	await wait(0.2)
	await shot("lyra_r_blast2")
	await wait(0.6)
	await shot("lyra_r_shields")
	# SPACE Waltz: the swap with the ally by the cursor, then the fallback dash
	await wait(1.5)
	_reset()
	c = _layout()
	_cast("Space", _allies[0].global_position)
	await wait(0.2)
	await shot("lyra_space_swap")
	await wait(0.15)
	await shot("lyra_space_swapped")
	await wait(1.0)
	server.cooldowns.reset(me(), "Space", Net.my_id())
	_cast("Space", me().global_position + Vector3(0, 0, -12))
	await wait(0.12)
	await shot("lyra_space_dash")
	await wait(1.0)


func bench() -> void:
	_shots = _options.get("shots", "1") != "0"
	_spawn_allies()
	await wait(2.0)
	await _measure("idle", func(): pass, 1.0)
	await _measure("cold_finale_chorus_all", _heavy, 4.5)
	if _shots:
		await wait(4.0)
		await _tour()
	await wait(4.0)
	await _measure("warm_finale_chorus_all", _heavy, 4.5)
