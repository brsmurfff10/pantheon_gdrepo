extends "res://tests/fx/module_bench.gd"
## Frame cost of Ostra's held effects, through real casts (OstraFx draws the server's events), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/ostra_perf.tscn
## Per run: worst / average frame time, peak draw calls and nodes; frames over 20 ms are listed.

var _holding := ""


func _init() -> void:
	champion = "Ostra"


func _process(_dt: float) -> void:
	if _holding != "" and me() != null:
		client.abilities.try_cast(_holding) # a held mouse button


func _measure(label: String, run: Callable, seconds: float) -> void:
	await wait(0.6)
	var worst := 0.0
	var total := 0.0
	var frames := 0
	var draws := 0
	var nodes := 0
	run.call()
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
	print("PERF %-12s frames=%d avg=%.2fms worst=%.2fms draws=%d nodes=%d" % [label, frames, total / frames, worst, draws, nodes])
	print("  spikes>20ms ", spikes)


func bench() -> void:
	place(Vector3(10, 0, 0))
	await _measure("idle", func(): pass, 1.0)
	# warm-up pass: the first of each (shader compiles if the prewarm hasn't reached them yet)
	await _measure("beam_warm", func(): _holding = "Primary", 2.0)
	await _measure("daybreak_warm", func(): client.abilities.try_cast("E"), 2.0)
	await wait(12.0) # Daybreak's cooldown
	await _measure("beam", func(): _holding = "Primary", 3.0)
	await _measure("daybreak", func(): client.abilities.try_cast("E"), 2.0)
	await _measure("beam", func(): _holding = "Primary", 3.0)
