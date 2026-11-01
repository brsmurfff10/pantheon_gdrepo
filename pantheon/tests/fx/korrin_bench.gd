extends "res://tests/fx/module_bench.gd"
## Korrin's effects, called directly on KorrinFx:
##   Godot_console.exe --path pantheon res://tests/fx/korrin_bench.tscn -- --out=C:/some/dir [--zoom=0.45]

var korrin: KorrinFx


func _init() -> void:
	champion = "Korrin"


func bench() -> void:
	korrin = KorrinFx.new()
	korrin.init(fx)
	if not korrin.ready:
		push_error("KorrinFx not ready")
	var floor_y := me().global_position.y - Config.ROOT_HEIGHT
	var to_target := target().global_position - me().global_position

	# Ember Jab: two jabs and the uppercut, each hitting the dummy
	place(Vector3(4, 0, 0))
	to_target = target().global_position - me().global_position
	korrin.swing(me(), to_target, 4.5, 1, [target()])
	await wait(0.07)
	await shot("jab1")
	await wait(0.4)
	korrin.swing(me(), to_target, 4.5, 2, [target()])
	await wait(0.1)
	await shot("jab2_hit")
	await wait(0.4)
	korrin.swing(me(), to_target, 4.5, 3, [target()])
	await wait(0.08)
	await shot("uppercut")
	await wait(0.06)
	await shot("uppercut_hit")
	await wait(0.6)

	# Searing Haymaker: the wind-up, then the smash on the dummy
	place(Vector3(10, 0, 0))
	await run_cast(korrin.new_cast("Haymaker", 5.0, floor_y), 0.8, 0.7, "haymaker_cast")
	korrin.smash(target().global_position, 5.0, floor_y)
	await wait(0.04)
	await shot("smash_fist")
	await wait(0.1)
	await shot("smash_impact")
	await wait(0.15)
	await shot("smash_flames")
	await wait(1.0)

	# Blaze Rush: brace, charge to the dummy, impact, primed fist
	place(Vector3(12, 0, 0))
	await run_cast(korrin.new_cast("Rush", null, floor_y), 0.5, 0.8, "rush_cast")
	var from := me().global_position
	var to := target().global_position + (from - target().global_position).normalized() * 2.5
	korrin.rush(me(), from, to, 0.05, 0.35, floor_y)
	await move_me(from, to, 0.4, 0.2, "rush_mid")
	korrin.charge_hit(target(), to - from)
	await wait(0.05)
	await shot("charge_hit")
	korrin.primed(me(), to - from, 1.5)
	await wait(0.3)
	await shot("primed")
	await wait(1.4)

	# Kindling Guard: the guard, a blocked hit, the counter lunge
	place(Vector3(8, 0, 0))
	var guard := korrin.new_guard(me(), 2.0, floor_y)
	await wait(0.4)
	await shot("guard")
	guard.Flare.call()
	korrin.block(me(), target().global_position - me().global_position)
	await wait(0.05)
	await shot("guard_block")
	await wait(0.4)
	guard.Stop.call()
	korrin.lunge(me().global_position, target().global_position + Vector3(2.5, 0, 0), floor_y)
	await wait(0.08)
	await shot("lunge")
	await wait(0.8)

	# Cinder Chain: the whirl, the throw, the hit and the pull
	place(Vector3(12, 0, 0))
	await run_cast(korrin.new_cast("Chain", null, floor_y), 0.6, 0.5, "chain_cast")
	var origin := me().global_position + me().facing() * 1.2
	var dir := (target().global_position - origin).normalized()
	var handle := korrin.spawn(origin, dir, me())
	var travel := origin.distance_to(target().global_position) - 1.0
	var t0 := Sched.clock()
	var shot_taken := false
	while true:
		var d := minf((Sched.clock() - t0) * 40.0, travel)
		korrin.move(handle, origin + dir * d, dir)
		if not shot_taken and d > travel * 0.5:
			shot_taken = true
			await shot("chain_flight")
		if d >= travel:
			break
		await get_tree().process_frame
	korrin.finish(handle, origin + dir * travel, dir, "Hit")
	korrin.pull(me(), target(), 0.5, floor_y)
	await wait(0.2)
	await shot("chain_pull")
	await wait(0.6)

	# Eruption: the wind-up, then the slam round Korrin
	place(Vector3(6, 0, 0))
	await run_cast(korrin.new_cast("Eruption", 8.0, floor_y), 1.0, 0.8, "eruption_cast")
	korrin.slam(me().global_position, 8.0, floor_y)
	await wait(0.05)
	await shot("slam_impact")
	await wait(0.15)
	await shot("slam_pillars")
	await wait(0.4)
	await shot("slam_cracks")
	await wait(0.8)

	# Scorch and stun stars on the dummy
	target().apply_attr("Status_Scorched", Net.now() + 5.0)
	korrin.mark(target(), floor_y)
	korrin.stun_stars(target(), 1.5)
	await wait(0.5)
	await shot("scorch_stun")
	target().apply_attr("Status_Scorched", null)
	korrin.scorch_burst(target())
	await wait(0.05)
	await shot("scorch_burst")
	await wait(0.5)

	# the primed fist on its own, clear of the dummy
	place(Vector3(10, 0, 4))
	korrin.primed(me(), target().global_position - me().global_position, 1.0)
	await wait(0.3)
	await shot("primed_solo")
	await wait(0.8)


## Drives a cast's Update for `duration`, screenshotting at progress `at`, then frees its parts.
func run_cast(cast: Dictionary, duration: float, at: float, shot_name: String) -> void:
	var t0 := Sched.clock()
	var taken := false
	while true:
		var progress := minf((Sched.clock() - t0) / duration, 1.0)
		cast.Update.call(progress, me().global_position, me().facing())
		if not taken and progress >= at:
			taken = true
			await shot(shot_name)
		if progress >= 1.0:
			break
		await get_tree().process_frame
	for p in cast.Parts:
		if is_instance_valid(p):
			p.queue_free()


## Slides the player from `from` to `to` over `duration`, screenshotting at fraction `at`.
func move_me(from: Vector3, to: Vector3, duration: float, at: float, shot_name: String) -> void:
	var t0 := Sched.clock()
	var taken := false
	while true:
		var f := minf((Sched.clock() - t0) / duration, 1.0)
		me().global_position = from.lerp(to, f)
		if not taken and f >= at:
			taken = true
			await shot(shot_name)
		if f >= 1.0:
			break
		await get_tree().process_frame
