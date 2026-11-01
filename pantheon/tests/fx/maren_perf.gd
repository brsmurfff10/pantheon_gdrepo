extends "res://tests/fx/module_bench.gd"
## Frame cost of Maren's heavy effects (Undertow wave, High Tide), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/maren_perf.tscn
## Per effect: worst / average frame time, peak draw calls, nodes and FxPart / emitter / light counts.

var maren: MarenFx


func _init() -> void:
	champion = "Maren"


func _count(node: Node, tally: Dictionary) -> void:
	for child in node.get_children():
		if child is FxPart:
			tally.parts += 1
		elif child is FxEmitter:
			tally.emitters += 1
		elif child is FxLight:
			tally.lights += 1
		_count(child, tally)


func _measure(label: String, run: Callable, seconds: float) -> void:
	await wait(0.5)
	var worst := 0.0
	var total := 0.0
	var frames := 0
	var peak := {"draws": 0, "nodes": 0, "parts": 0, "emitters": 0, "lights": 0, "process": 0.0}
	var t0 := Time.get_ticks_usec()
	run.call()
	print("CALL %s %.2fms" % [label, (Time.get_ticks_usec() - t0) / 1000.0])
	var spikes := []
	var start := Time.get_ticks_usec()
	var last := start
	while Time.get_ticks_usec() - start < seconds * 1e6:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		worst = maxf(worst, dt)
		if dt > 25.0:
			spikes.append("%.0fms@%.2fs" % [dt, (now - start) / 1e6])
		total += dt
		frames += 1
		peak.draws = maxi(peak.draws, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		peak.nodes = maxi(peak.nodes, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)))
		peak.process = maxf(peak.process, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		var tally := {"parts": 0, "emitters": 0, "lights": 0}
		_count(get_tree().root, tally)
		for k in tally:
			peak[k] = maxi(peak[k], tally[k])
	print("PERF %-10s frames=%d avg=%.2fms worst=%.2fms process_peak=%.2fms draws=%d nodes=%d parts=%d emitters=%d lights=%d" % [
		label, frames, total / frames, worst, peak.process, peak.draws, peak.nodes, peak.parts, peak.emitters, peak.lights])
	print("  spikes ", spikes)


func bench() -> void:
	maren = MarenFx.new()
	maren.init(fx)
	var floor_y: float = Config.ARENA.FloorY
	var t := target()
	var dir := (t.global_position - me().global_position).normalized()
	await _measure("idle", func(): pass, 1.5)
	await _measure("undertow", func(): maren.undertow(me(), dir, 15.0, 70.0, [t], [], floor_y), 2.5)
	await _measure("high_tide", func(): maren.high_tide(me().global_position, 9.0, [t], [me()], floor_y), 3.0)
	await _measure("undertow", func(): maren.undertow(me(), dir, 15.0, 70.0, [t], [], floor_y), 2.5)
	await _measure("high_tide", func(): maren.high_tide(me().global_position, 9.0, [t], [me()], floor_y), 3.0)
	await _measure("both", func():
		maren.undertow(me(), dir, 15.0, 70.0, [t], [], floor_y)
		maren.high_tide(me().global_position, 9.0, [t], [me()], floor_y), 3.0)

