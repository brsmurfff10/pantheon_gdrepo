extends "res://tests/fx/module_bench.gd"
## Nyx: dagger cast, flight, hit, break-up, Shade Strikes melee, Nightfall fog pool.


func _init() -> void:
	champion = "Nyx"


func bench() -> void:
	var dagger := NyxDaggerFx.new()
	dagger.init(fx)
	var night := NightfallFx.new()
	night.init(fx)
	print("dagger ready ", dagger.ready)
	var dir := Geo.flat(target().global_position - me().global_position).normalized()
	var floor_y: float = Config.ARENA.FloorY

	# cast telegraph
	var cast := dagger.new_cast(floor_y, 13.0)
	for p in [0.3, 0.6, 1.0]:
		cast.Update.call(p, me().global_position, dir)
		await wait(0.1)
		await shot("cast_%d" % int(p * 100))
	for part in cast.Parts:
		part.queue_free()

	# flight driven each frame, hit at the target
	var origin := me().global_position + dir * 1.2
	var dist := Geo.flat(target().global_position - origin).length()
	var handle := dagger.spawn(origin, dir)
	var t0 := Sched.clock()
	var shots := {0.04: "flight_a", 0.07: "flight_b"}
	while true:
		await get_tree().process_frame
		var d := minf((Sched.clock() - t0) * 60.0, dist)
		var pos := origin + dir * d
		if d >= dist:
			dagger.finish(handle, pos, dir, "Hit")
			break
		dagger.move(handle, pos, dir)
		for k in shots.keys():
			if Sched.clock() - t0 >= k:
				await shot(shots[k])
				shots.erase(k)
	await wait(0.05)
	await shot("hit_a")
	await wait(0.12)
	await shot("hit_b")
	await wait(1.0)

	# break-up away from the target
	var side := Vector3(0, 0, 1)
	var h2 := dagger.spawn(origin, side)
	await wait(0.15)
	dagger.move(h2, origin + side * 6, side)
	await shot("flight_side")
	dagger.finish(h2, origin + side * 8, side, "Expired")
	await wait(0.08)
	await shot("expired")
	await wait(1.0)

	# melee
	dagger.stab(me(), dir, 5.0, 1)
	await wait(0.05)
	await shot("stab")
	await wait(0.4)
	dagger.cleave(me(), dir, 5.0, 100.0)
	await wait(0.08)
	await shot("cleave_a")
	await wait(0.08)
	await shot("cleave_b")
	await wait(0.4)
	dagger.hit_impact(target().global_position, target().global_position - me().global_position)
	await wait(0.06)
	await shot("hit_impact")
	await wait(1.0)

	# Nightfall
	var pool := night.start(Vector3(me().global_position.x, floor_y, me().global_position.z), 10.0)
	await wait(0.25)
	await shot("fog_burst")
	await wait(1.5)
	await shot("fog_pool")
	await wait(2.0)
	await shot("fog_pool_late")
	night.stop(pool)
	await wait(1.2)
	await shot("fog_stop")
