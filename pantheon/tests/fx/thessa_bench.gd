extends "res://tests/fx/module_bench.gd"
## Thessa's effects called directly from ThessaFx: Spark Bolt, Forked Lightning (cast, heavy, forks),
## Static Step, Storm Wall, Pylon Toss, rods (plant, detonate from the sky), Thunderhead.
##   Godot_console.exe --path pantheon res://tests/fx/thessa_bench.tscn -- --out=C:/some/dir


func _init() -> void:
	champion = "Thessa"


func _fly(thessa: ThessaFx, handle: Dictionary, from: Vector3, to: Vector3, seconds: float, shot_at := -1.0, shot_name := "") -> void:
	var start := Sched.clock()
	var dir := (to - from)
	var shot_taken := false
	while true:
		var t := minf((Sched.clock() - start) / seconds, 1.0)
		thessa.move(handle, from.lerp(to, t), dir)
		if shot_at >= 0.0 and not shot_taken and t >= shot_at:
			shot_taken = true
			await shot(shot_name)
		if t >= 1.0:
			break
		await get_tree().process_frame


func bench() -> void:
	var thessa := ThessaFx.new()
	thessa.init(fx)
	print("thessa ready: ", thessa.ready)
	var floor_y: float = Config.ARENA.FloorY
	var height: float = Config.COMBAT.ProjectileHeight
	var my_pos := me().global_position
	var target_pos := target().global_position
	var facing := (target_pos - my_pos)
	facing.y = 0
	facing = facing.normalized()
	var origin := Vector3(my_pos.x, floor_y + height, my_pos.z) + facing * 1.4
	var hit := Vector3(target_pos.x, floor_y + height, target_pos.z)

	# Spark Bolt
	var spark := thessa.spawn("Spark", origin, facing)
	await _fly(thessa, spark, origin, hit, 0.35, 0.55, "spark_flight")
	thessa.finish(spark, hit, facing, "Hit")
	await wait(0.04)
	await shot("spark_hit")
	await wait(0.6)

	# Forked Lightning wind-up
	var cast := thessa.new_cast("Fork")
	var start := Sched.clock()
	var cast_shot := false
	while Sched.clock() - start < 0.7:
		var p := (Sched.clock() - start) / 0.7
		cast.Update.call(p, me().global_position, facing)
		if p > 0.7 and not cast_shot:
			cast_shot = true
			await shot("fork_cast")
		await get_tree().process_frame
	for part in cast.Parts:
		part.queue_free()

	# Heavy bolt and forks
	var heavy := thessa.spawn("Heavy", origin, facing)
	var forks := []
	for angle in [-0.35, 0.0, 0.35]:
		var d := facing.rotated(Vector3.UP, angle)
		forks.append({"H": thessa.spawn("Fork", origin - facing * 1.5, d), "D": d})
	var t0 := Sched.clock()
	var heavy_shot := false
	while Sched.clock() - t0 < 0.4:
		var t := (Sched.clock() - t0) / 0.4
		thessa.move(heavy, origin.lerp(hit, t), facing)
		for f in forks:
			thessa.move(f.H, origin - facing * 1.5 + f.D * 8.0 * t, f.D)
		if t > 0.5 and not heavy_shot:
			heavy_shot = true
			await shot("heavy_flight")
		await get_tree().process_frame
	thessa.finish(heavy, hit, facing, "Hit")
	for f in forks:
		thessa.finish(f.H, origin - facing * 1.5 + f.D * 8.0, f.D, "Expired")
	await wait(0.05)
	await shot("heavy_hit")
	await wait(0.6)

	# Static Step
	var side := facing.cross(Vector3.UP)
	thessa.blink(my_pos, my_pos + side * 8.0, floor_y)
	await wait(0.05)
	await shot("blink")
	await wait(0.6)

	# Storm Wall
	var mid := my_pos.lerp(target_pos, 0.5)
	var wall := thessa.new_wall(mid - side * 5.0, mid + side * 5.0, 1.0, floor_y)
	await wait(0.4)
	await shot("wall")
	await wait(0.8)
	await shot("wall_end")
	await wait(0.5)

	# Pylon Toss, then the rod standing
	var rod_at := target_pos + side * 4.0
	thessa.throw_rod(my_pos, rod_at, 0.5, floor_y)
	await wait(0.25)
	await shot("rod_throw")
	await wait(0.27)
	thessa.plant_rod(1, rod_at, floor_y)
	await wait(0.04)
	await shot("rod_plant")
	await wait(0.6)
	await shot("rod_standing")

	# Thunderhead: the call, then the rod struck from the sky
	thessa.storm(me())
	await wait(0.05)
	await shot("storm")
	await wait(0.4)
	thessa.remove_rod(1, "Detonated")
	thessa.detonate(rod_at, 6.0, true, floor_y)
	await wait(0.06)
	await shot("detonate_sky")
	await wait(0.25)
	await shot("detonate_clouds")
	await wait(1.0)

	# a second rod: plain detonation, then one that expires
	thessa.plant_rod(2, target_pos - side * 4.0, floor_y)
	thessa.plant_rod(3, target_pos + side * 4.0, floor_y)
	await wait(0.4)
	thessa.move_rod(3, target_pos + side * 6.0, floor_y)
	thessa.remove_rod(2, "Detonated")
	thessa.detonate(target_pos - side * 4.0, 5.0, false, floor_y)
	await wait(0.06)
	await shot("detonate")
	thessa.remove_rod(3, "Expired")
	await wait(0.5)
