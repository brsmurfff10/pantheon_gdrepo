extends "res://tests/fx/module_bench.gd"
## Skadi's kit through real casts (SkadiFx draws the server's events), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/skadi_perf.tscn [-- --out=<dir>] [--zoom=0.45] [--shots=0]
## First the heavy case measured cold (the very first blizzard + owl + two ice patches + charged javelins, nothing
## cast before), then the screenshot tour of all six abilities, Chill / Frozen and the body (<out>/skadi_<beat>.png),
## then the heavy case again warm. Per run: worst / average frame time, peak draw calls and nodes; frames over 20 ms.

var _shots := true


func _init() -> void:
	champion = "Skadi"


func _aim(offset: Vector3) -> void:
	client.aim_override = target().global_position + offset


func _cast(slot: String, offset := Vector3.ZERO) -> void:
	_aim(offset)
	client.abilities.try_cast(slot)


## Hold-to-charge: the press (ChargeStart) now, the release after `hold` seconds.
func _charge(offset: Vector3, hold: float) -> void:
	_aim(offset)
	Net.request("ChargeStart", ["Primary"])
	await wait(hold)
	_aim(offset)
	client.abilities.try_cast("Primary")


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
	var spikes := []
	var start := Time.get_ticks_usec()
	var last := start
	var running := {"Done": false}
	var go := func():
		await run.call()
		running.Done = true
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
	print("PERF %-22s frames=%d avg=%.2fms worst=%.2fms draws=%d nodes=%d" % [label, frames, total / frames, worst, draws, nodes])
	print("  spikes>20ms ", spikes)


func _reset() -> void:
	server.cooldowns.reset_all(me(), Net.my_id())
	for c in _dummies():
		for s in ["Stunned", "Frozen", "Slowed", "Rooted"]:
			server.state.remove(c, s)
		server.skadi._chill.erase(c.cid)
		server.skadi._immune.erase(c.cid)
		c.set_attr("ChillImmune", null)
		c.set_attr("Health", c.get_attr("MaxHealth"))


## The blizzard on a clump + the owl + two shard patches + a charged javelin through them, all at once.
func _heavy() -> void:
	_reset()
	var d := _dummies()
	place(Vector3(14, 0, 0))
	var spots := [Vector3(0, 0, 0), Vector3(3, 0, 2), Vector3(2, 0, -3), Vector3(-2, 0, 3)]
	for i in range(d.size()):
		_put(d[i], spots[i])
	_cast("Q", Vector3(6, 0, 1))
	await wait(0.15)
	_cast("Secondary", Vector3(0, 0, 0))
	await wait(0.3)
	_cast("R", Vector3(0, 0, 0))
	await wait(1.15)
	server.cooldowns.reset(me(), "Secondary", Net.my_id())
	_cast("Secondary", Vector3(4, 0, -4))
	await _charge(Vector3(0, 0, 0), 1.05)
	await wait(0.4)
	_cast("E", Vector3(0, 0, 0))


func _tour() -> void:
	var t := target()
	var heavy := target("Heavy Dummy")
	# the body
	_reset()
	place(Vector3(6, 0, 3))
	await wait(0.5)
	await shot("skadi_body")
	# LMB: a charge held, the charged throw piercing two, a tap
	place(Vector3(14, 0, 0))
	_put(heavy, Vector3(5, 0, 0))
	_aim(Vector3.ZERO)
	await wait(0.3)
	Net.request("ChargeStart", ["Primary"])
	await wait(0.55)
	await shot("skadi_lmb_charging")
	await wait(0.5)
	await shot("skadi_lmb_charged")
	client.abilities.try_cast("Primary")
	await wait(0.13)
	await shot("skadi_lmb_flight")
	await wait(0.12)
	await shot("skadi_lmb_pierce")
	await wait(0.8)
	_cast("Primary")
	await wait(0.2)
	await shot("skadi_lmb_tap")
	# Chill 1-2-3 -> Frozen -> shatter
	await wait(0.6)
	_reset()
	place(Vector3(10, 0, 0))
	server.skadi.add_chill(me(), t, 1)
	await wait(0.4)
	await shot("skadi_chill1")
	server.skadi.add_chill(me(), t, 1)
	await wait(0.4)
	await shot("skadi_chill2")
	server.skadi.add_chill(me(), t, 1)
	await wait(0.3)
	await shot("skadi_frozen")
	await wait(0.75)
	await shot("skadi_frozen_shatter")
	# RMB: the lob, the shatter + patch, an enemy on the ice
	await wait(0.8)
	_reset()
	place(Vector3(16, 0, 0))
	_cast("Secondary", Vector3(0, 0, 0))
	await wait(0.4)
	await shot("skadi_rmb_lob")
	await wait(0.3)
	await shot("skadi_rmb_land")
	await wait(1.0)
	await shot("skadi_rmb_patch")
	# Q: the owl arriving, perched + pecking, hit, shattered
	await wait(0.5)
	_reset()
	place(Vector3(14, 0, 0))
	_cast("Q", Vector3(6, 0, 0))
	await wait(0.25)
	await shot("skadi_q_swoop")
	await wait(0.6)
	await shot("skadi_q_perch")
	await wait(0.55)
	await shot("skadi_q_peck")
	var owls: Array = server.skadi.owls_of(me())
	if not owls.is_empty():
		server.combat.apply_damage(owls[0], 12.0, t, "Test")
		await wait(0.1)
		await shot("skadi_q_hit")
		server.combat.apply_damage(owls[0], 40.0, t, "Test")
		await wait(0.15)
		await shot("skadi_q_shatter")
	# E: the backward skate, the trail, the primed glint, the primed throw
	await wait(0.8)
	_reset()
	place(Vector3(10, 0, 0))
	_cast("E", Vector3(0, 0, 0))
	await wait(0.18)
	await shot("skadi_e_skate")
	await wait(0.35)
	await shot("skadi_e_primed")
	_cast("Primary")
	await wait(0.15)
	await shot("skadi_e_primed_throw")
	# R: the channel, the blizzard, a frozen one inside, the end
	await wait(1.0)
	_reset()
	place(Vector3(15, 0, 0))
	_put(heavy, Vector3(2, 0, 2))
	_cast("R", Vector3(0, 0, 0))
	await wait(0.6)
	await shot("skadi_r_channel")
	await wait(0.8)
	await shot("skadi_r_blizzard")
	await wait(1.9)
	await shot("skadi_r_frozen")
	await wait(1.5)
	await shot("skadi_r_end")
	# SPACE: a glide, then from ice the long glide + refresh
	await wait(1.0)
	_reset()
	place(Vector3(12, 0, 6))
	_cast("Space", Vector3(0, 0, 6))
	await wait(0.15)
	await shot("skadi_space_glide")
	await wait(0.8)
	server.skadi._add_ice(me(), [[me().global_position.x, me().global_position.z, 5.0]], 3.0)
	server.cooldowns.reset(me(), "Space", Net.my_id())
	await wait(0.1)
	_cast("Space", Vector3(-20, 0, 6))
	await wait(0.2)
	await shot("skadi_space_long")
	await wait(0.25)
	await shot("skadi_space_refresh")
	await wait(1.5)


func bench() -> void:
	_shots = _options.get("shots", "1") != "0"
	await wait(2.0)
	await _measure("idle", func(): pass, 1.0)
	await _measure("cold_blizzard_owl_patches", _heavy, 4.5)
	if _shots:
		await wait(5.0)
		await _tour()
	await wait(4.0)
	await _measure("warm_blizzard_owl_patches", _heavy, 4.5)
	await shot("skadi_perf_heavy")
