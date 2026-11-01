extends "res://tests/fx/module_bench.gd"
## Maren's effects, called directly on MarenFx:
##   Godot_console.exe --path pantheon res://tests/fx/maren_bench.tscn -- --out=C:/some/dir [--zoom=0.45]
##   [--only=orb,undertow,surf,dome,whirl,tide]

var maren: MarenFx


func _init() -> void:
	champion = "Maren"


func _on(part: String) -> bool:
	var only: String = _options.get("only", "")
	return only == "" or part in only.split(",")


## Runs a cast's Update over `duration` (game seconds), saving a shot as progress passes each key.
func _run_cast(cast: Dictionary, duration: float, shots: Dictionary) -> void:
	var t := 0.0
	var pending := shots.keys()
	pending.sort()
	while t < duration:
		var progress := t / duration
		cast.Update.call(progress, me().global_position, me().facing())
		if not pending.is_empty() and progress >= pending[0]:
			await shot(shots[pending.pop_front()])
		await get_tree().process_frame
		t += get_process_delta_time()
	for p in cast.Parts:
		if is_instance_valid(p):
			p.queue_free()


func bench() -> void:
	maren = MarenFx.new()
	maren.init(fx)
	if not maren.ready:
		push_error("MarenFx not ready")
	var floor_y: float = Config.ARENA.FloorY
	var t := target()
	var dir := (t.global_position - me().global_position).normalized()

	if _on("orb"):
		await _run_cast(maren.new_cast("Orb", floor_y), 0.3, {0.8: "orb_cast"})
		var origin := me().global_position + dir * 1.2
		var h := maren.spawn(origin, dir)
		var pos := origin
		var shot_taken := false
		while pos.distance_to(t.global_position) > 1.2:
			await get_tree().process_frame
			pos += dir * 40.0 * get_process_delta_time()
			maren.move(h, pos, dir)
			if not shot_taken and pos.distance_to(origin) > 4.0:
				shot_taken = true
				await shot("orb_flight")
		maren.finish(h, pos, dir, "Hit", false, floor_y)
		await wait(0.06)
		await shot("orb_splash")
		var h2 := maren.spawn(origin, dir)
		maren.finish(h2, t.global_position, dir, "Hit", true, floor_y)
		await wait(0.12)
		await shot("orb_heal")
		await wait(0.8)
		# a heal on its own (on the caster), to look at the + signs and ring
		var h3 := maren.spawn(origin, dir)
		maren.finish(h3, me().global_position, dir, "Hit", true, floor_y)
		await wait(0.1)
		await shot("orb_heal_self_a")
		await wait(0.15)
		await shot("orb_heal_self_b")
		await wait(0.6)

	if _on("undertow"):
		await _run_cast(maren.new_cast("Undertow", floor_y), 0.4, {0.3: "undertow_cast_a", 0.85: "undertow_cast_b"})
		Engine.time_scale = 0.25
		maren.undertow(me(), dir, 15.0, 70.0, [t], [], floor_y)
		var marks := [[4, "wave_04"], [10, "wave_10"], [17, "wave_17"], [22, "wave_22"], [24, "wave_24"], [26, "wave_26"], [29, "wave_29"], [33, "wave_33"], [42, "wave_42"], [60, "wave_60"]]
		var start := maren._clock
		for m in marks:
			while (maren._clock - start) * 60.0 < m[0]:
				await get_tree().process_frame
			await shot(m[1])
		Engine.time_scale = 1.0
		await wait(1.5)

	if _on("surf"):
		var from := me().global_position
		var to := from + dir * 12.0
		maren.surf(me(), from, to, 0.1, 0.45, floor_y)
		maren.haste_stream(me(), 1.2, floor_y)
		var e := 0.0
		var marks2 := {0.25: "surf_a", 0.45: "surf_b", 0.6: "surf_crash"}
		var keys := marks2.keys()
		keys.sort()
		while e < 0.9:
			await get_tree().process_frame
			e += get_process_delta_time()
			var u := clampf((e - 0.1) / 0.45, 0.0, 1.0)
			me().global_position = from.lerp(to, u)
			if not keys.is_empty() and e >= keys[0]:
				await shot(marks2[keys.pop_front()])
		await wait(0.5)
		place(Vector3(10, 0, 0))
		await wait(0.3)

	if _on("dome"):
		maren.new_dome(1, t.global_position, 5.0, 1.6, floor_y)
		await wait(0.05)
		await shot("dome_geyser")
		await wait(0.4)
		await shot("dome")
		maren.dome_hit(1, t.global_position + Vector3(5, 0, 0))
		await wait(0.06)
		await shot("dome_hit")
		await wait(1.12)
		await shot("dome_burst")
		await wait(0.6)

	if _on("whirl"):
		maren.whirlpool(t.global_position, 5.0, 0.9, floor_y)
		maren.stun_bubbles(t, 2.5)
		await wait(0.3)
		await shot("whirl_a")
		await wait(0.5)
		await shot("whirl_b")
		await wait(0.25)
		maren.whirlpool_burst(t.global_position, 5.0, floor_y)
		await wait(0.12)
		await shot("whirl_burst_a")
		await wait(0.2)
		await shot("whirl_burst_b")
		await wait(0.4)
		await shot("whirl_burst_c")
		await wait(1.0)

	if _on("tide"):
		await _run_cast(maren.new_cast("Tide", floor_y), 1.0, {0.5: "tide_cast_a", 0.8: "tide_cast_b", 0.95: "tide_cast_c"})
		maren.high_tide(me().global_position, 8.0, [t], [me()], floor_y)
		await wait(0.1)
		await shot("tide_a")
		await wait(0.15)
		await shot("tide_b")
		await wait(0.3)
		await shot("tide_c")
		await wait(0.8)
