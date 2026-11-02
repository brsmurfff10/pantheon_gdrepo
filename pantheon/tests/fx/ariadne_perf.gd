extends "res://tests/fx/module_bench.gd"
## Frame cost of Ariadne's kit through real casts (AriadneFx draws the server's events), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/ariadne_perf.tscn [-- --out=<dir>]
## The heavy case: three spindles strung (three live threads), the Labyrinth up round her, needles flying.
## Per run: worst / average frame time, peak draw calls and nodes; frames over 20 ms are listed. A shot of the
## web + the cage is saved as <out>/ariadne_perf_web.png.

var _holding := ""


func _init() -> void:
	champion = "Ariadne"


func _process(_dt: float) -> void:
	if _holding != "" and me() != null:
		client.abilities.try_cast(_holding)


func _aim(offset: Vector3) -> void:
	client.aim_override = target().global_position + offset


func _cast(slot: String, offset := Vector3.ZERO) -> void:
	_aim(offset)
	client.abilities.try_cast(slot)


func _measure(label: String, run: Callable, seconds: float) -> void:
	await wait(0.3)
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
	_holding = ""
	print("PERF %-14s frames=%d avg=%.2fms worst=%.2fms draws=%d nodes=%d" % [label, frames, total / frames, worst, draws, nodes])
	print("  spikes>20ms ", spikes)


## Three spindles round the target (a triangle of threads), then the Labyrinth round her.
func _web() -> void:
	_cast("Secondary", Vector3(-4, 0, 6))
	await wait(1.05)
	_cast("Secondary", Vector3(-4, 0, -6))
	await wait(1.05)
	_cast("Secondary", Vector3(4, 0, 0))
	await wait(0.4)


func bench() -> void:
	place(Vector3(10, 0, 0))
	await _measure("idle", func(): pass, 1.0)
	# warm-up pass: the first of each (shader compiles / glb loads)
	await _measure("web_warm", _web, 1.5)
	await _measure("needles_warm", func(): _aim(Vector3.ZERO); _holding = "Primary", 1.5)
	await _measure("labyrinth_warm", func(): _cast("R", Vector3(10, 0, 0)), 2.0)
	await _measure("snap_warm", func(): _cast("Q"), 1.0)
	await wait(5.0)
	server.cooldowns.reset_all(me(), Net.my_id())
	# the measured pass: web + cage + needles together
	await _measure("web", _web, 1.5)
	await _measure("lab+web+needles", func(): _cast("R", Vector3(10, 0, 0)); _aim(Vector3.ZERO); _holding = "Primary", 4.0)
	await shot("ariadne_perf_web")
	await _measure("snap", func(): _cast("Q"), 1.5)
	await _measure("reel", func(): _cast("E"), 2.0)
