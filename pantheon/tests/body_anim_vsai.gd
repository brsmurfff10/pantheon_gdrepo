extends Node
## Body animation in a real VS AI fight, windowed (the main scene; an all-AI 3v3 of toon bodies, spectated):
##   Godot_console.exe --path pantheon res://tests/body_anim_vsai.tscn -- --out=<dir> [--a=Bront,Liora,Vex]
##       [--b=Korrin,Maren,Nyx] [--perf=12] [--burst=16]
## After the countdown and a 4 s warm-up: PERF for `perf` s (frame times, no screenshots: worst frame, frames
## over 20 ms, average; and how many body actions played), then a burst of `burst` screenshots 0.12 s apart
## (burst_NN.png), the camera on the busiest fighter.

var main: Node
var out := ""
var options := {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("body_anim_vsai"))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred()


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _phase() -> String:
	return main.server.matches.phase if main.server != null else ""


func _run() -> void:
	await _wait(1.5)
	var a: Array = Array(str(options.get("a", "Bront,Liora,Vex")).split(","))
	var b: Array = Array(str(options.get("b", "Korrin,Maren,Nyx")).split(","))
	var menu = main.menu
	# as main._start_spectate does, with preset teams (MatchService._begin) instead of random lane picks
	main._ensure_server("Practice")
	await _wait(0.5)
	main.client.local_cid = 0
	main.server.matches._begin([], {"A": a, "B": b}, 3, "Normal", 3, [Net.my_id()])
	menu.show_match()
	main.client.hud.visible = true
	var waited := 0.0
	while _phase() != "Fighting" and waited < 20.0:
		await _wait(0.1)
		waited += 0.1
	await _wait(float(options.get("warm", "15")))
	# PERF: frame times while the six fight
	var perf := float(options.get("perf", "12"))
	var actions := [0]
	BodyAnim.cost_usec = 0
	var worst_ba := [0]
	var prev_cost := 0
	var times: Array = []
	var t0 := Time.get_ticks_usec()
	var last := t0
	while Time.get_ticks_usec() - t0 < perf * 1e6:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		times.append((now - last) / 1000.0)
		last = now
		worst_ba[0] = maxi(worst_ba[0], BodyAnim.cost_usec - prev_cost)
		prev_cost = BodyAnim.cost_usec
		for c in main.world.combatant_list():
			var ba := BodyAnim.of(c)
			if ba != null and ba._active:
				actions[0] += 1
	times.sort()
	var over := times.filter(func(x): return x > 20.0).size()
	var avg := 0.0
	for x in times:
		avg += x
	avg /= maxf(times.size(), 1)
	var bodies := 0
	for c in main.world.combatant_list():
		var ba := BodyAnim.of(c)
		if ba != null and ba._resolve() and not ba.rig.is_empty():
			bodies += 1
	print("PERF frames=%d worst=%.1f ms p99=%.1f over20=%d avg=%.2f ms | animated bodies=%d, body-frames in an action=%d | BodyAnim total %.1f ms = %.3f ms/frame, worst frame %.3f ms%s" % [
		times.size(), times[times.size() - 1], times[int(times.size() * 0.99)], over, avg, bodies, actions[0],
		BodyAnim.cost_usec / 1000.0, BodyAnim.cost_usec / 1000.0 / maxf(times.size(), 1), worst_ba[0] / 1000.0, " (BODYANIM_OFF)" if BodyAnim.disabled else ""])
	# BURST: screenshots of the fight
	for i in int(options.get("burst", "16")):
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(out.path_join("burst_%02d.png" % i))
		await _wait(0.12)
	print("burst saved ", out)
	get_tree().quit()
