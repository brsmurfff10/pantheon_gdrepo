extends "res://tests/fx/module_bench.gd"
## Liora's effects (LioraFx) called directly, with screenshots at key moments.
##   Godot_console.exe --path pantheon res://tests/fx/liora_bench.tscn -- --out=C:/some/dir [--zoom=0.45]

var liora: LioraFx


func _init() -> void:
	champion = "Liora"


func frame() -> void:
	await get_tree().process_frame


## Runs a cast for `duration`, shooting at progress `shot_at`, then frees its parts.
func run_cast(kind: String, duration: float, shot_at: float, shot_name: String) -> void:
	var cast := liora.new_cast(kind)
	var born := Sched.clock()
	var shot_taken := false
	while true:
		var p := minf((Sched.clock() - born) / duration, 1.0)
		cast.Update.call(p, me().global_position, me().facing())
		if p >= shot_at and not shot_taken:
			shot_taken = true
			await shot(shot_name)
		if p >= 1.0:
			break
		await frame()
	for part in cast.Parts:
		if is_instance_valid(part):
			part.queue_free()


## Flies a projectile from Liora's hand toward the target, shooting mid-flight, and finishes it there.
func run_projectile(kind: String, speed: float, reason: String, prefix: String) -> void:
	var dir := me().facing()
	var origin := me().global_position + dir * 1.5
	var goal := target().global_position - dir * 1.0
	var length := origin.distance_to(goal)
	var handle := liora.spawn(kind, origin, dir)
	var born := Sched.clock()
	var shot_taken := false
	var pos := origin
	while true:
		var travelled := minf((Sched.clock() - born) * speed, length)
		pos = origin + dir * travelled
		liora.move(handle, pos, dir)
		if travelled >= length * 0.6 and not shot_taken:
			shot_taken = true
			await shot(prefix + "_flight")
		if travelled >= length:
			break
		await frame()
	liora.finish(handle, pos, dir, reason, Config.ARENA.FloorY)
	await wait(0.04)
	await shot(prefix + "_finish_a")
	await wait(0.18)
	await shot(prefix + "_finish_b")
	await wait(0.8)


func bench() -> void:
	liora = LioraFx.new()
	liora.init(fx)
	print("liora ready: ", liora.ready)

	# Venom Dart
	await run_cast("Orb", 0.5, 0.8, "orb_cast")
	await run_projectile("Orb", 30.0, "Hit", "orb")

	# Petrify
	await run_cast("Arrow", 0.5, 0.6, "arrow_cast")
	await run_projectile("Arrow", 35.0, "Hit", "arrow")
	liora.stone_crumble(target(), true)
	await wait(0.03)
	await shot("stone_crumble_a")
	await wait(0.2)
	await shot("stone_crumble_b")
	await wait(0.8)
	await run_projectile("Arrow", 35.0, "Wall", "arrow_wall")

	# Mending Flask
	var from := me().global_position + Vector3(0, 1, 0)
	var to := Vector3(target().global_position.x, Config.ARENA.FloorY + 0.4, target().global_position.z) + Vector3(2, 0, 0)
	var height := clampf((to - from).length() * 0.25, 2, 6)
	liora.throw_flask(from, to, height, 0.6)
	await wait(0.3)
	await shot("flask_flight")
	await wait(0.32)
	liora.flask_shatter(to, 6.0, Config.ARENA.FloorY, [target(), me()])
	await wait(0.06)
	await shot("flask_shatter_a")
	await wait(0.25)
	await shot("flask_shatter_b")
	await wait(0.8)

	# Sanctuary
	var bubble := liora.new_bubble(Config.ARENA.FloorY)
	var born := Sched.clock()
	while Sched.clock() - born < 0.8:
		bubble.Update.call(me())
		await frame()
	await shot("bubble")
	bubble.Pop.call(true)
	await wait(0.08)
	await shot("bubble_pop")
	await wait(0.6)

	# Tumble: dust pop, then roll toward the target with the trail, then the haste swirl
	var start := me().global_position
	var dir := me().facing()
	liora.dust_pop(start, dir, Config.ARENA.FloorY)
	liora.roll_trail(me(), dir, 0.35, Config.ARENA.FloorY)
	var roll_born := Sched.clock()
	var rolled_shot := false
	while Sched.clock() - roll_born < 0.35:
		var t := (Sched.clock() - roll_born) / 0.35
		me().global_position = start + dir * 6.0 * t
		if t > 0.5 and not rolled_shot:
			rolled_shot = true
			await shot("tumble_roll")
		await frame()
	liora.haste_swirl(me(), 1.0)
	await wait(0.4)
	await shot("haste_swirl")
	await wait(0.8)
