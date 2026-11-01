extends Node
## Scoreboard screenshots: runs the real main scene windowed, plays a VS AI match from the player's view
## and holds Tab (a real key event through Keybinds) to capture the hold-Tab scoreboard. Run:
##   Godot_console.exe --path pantheon res://tests/stats_shots.tscn -- --out=C:/tmp/stats [--champion=Liora]
## Shots: 1_tab_round1_live (mid-round 1), 2_tab_between_rounds (round 1 over), 3_tab_round2_live (mid
## round 2, three tabs), 4_tab_round2_total (0 pressed while Tab is held: TOTAL), 5_results (the results
## screen with the match totals), 6_tab_results (Tab over the results), 7_tab_practice (the practice
## range's SESSION board). Rounds are hurried by knocking the enemy team out (test only).

var main: Node
var out := ""
var _fighting := false


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("stats_shots"))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred(str(options.get("champion", "Liora")), str(options.get("difficulty", "Normal")))


func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var path := out.path_join(file + ".png")
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)


func _phase() -> String:
	var server: Server = main.server
	return server.matches.phase if server != null else ""


## Holds Tab (optionally pressing `extra` while it is held), takes the shot, releases.
func _tab_shot(file: String, extra := KEY_NONE) -> void:
	_key(KEY_TAB, true)
	await _wait(0.15)
	if extra != KEY_NONE:
		_key(extra, true)
		await _wait(0.05)
		_key(extra, false)
		await _wait(0.1)
	var board: Scoreboard = main.client.scoreboard
	print("CHECK %s: scoreboard visible=%s selected=%d" % [file, board.visible, board._selected])
	await _shot(file)
	_key(KEY_TAB, false)
	await _wait(0.15)
	print("CHECK %s released: scoreboard visible=%s" % [file, board.visible])


func _knock_out(team: String) -> void:
	var server: Server = main.server
	for p in server.matches.match_data.Participants:
		var c: Combatant = server.world.get_combatant(p.Cid)
		if p.TeamId == team and c != null and c.alive:
			server.combat.kill(c)


func _run(champion: String, difficulty: String) -> void:
	var client: Client = main.client
	Input.warp_mouse(Vector2(1300, 200))
	await _wait(1.5)
	main._start_vs_ai(champion, difficulty)
	while _phase() != "Fighting":
		await _wait(0.1)
	_fighting = true
	_fight_loop(client)
	await _wait(16.0)
	await _tab_shot("1_tab_round1_live")
	_knock_out("B")
	await _wait(1.2)
	await _tab_shot("2_tab_between_rounds")
	while _phase() != "Fighting":
		await _wait(0.1)
	await _wait(14.0)
	await _tab_shot("3_tab_round2_live")
	await _tab_shot("4_tab_round2_total", KEY_0)
	main.server.matches.match_data.RoundsToWin = 2
	_knock_out("B")
	_fighting = false
	while _phase() != "MatchEnd":
		await _wait(0.1)
	await _wait(0.8)
	await _shot("5_results")
	await _tab_shot("6_tab_results")
	print("result: ", JSON.stringify(main.server.matches.result()))
	# the practice range: one SESSION column set
	client.match_hud.leave_requested.emit()
	await _wait(1.6)
	main._start("Practice", champion)
	await _wait(1.5)
	_fighting = true
	_fight_loop(client)
	await _wait(12.0)
	await _tab_shot("7_tab_practice")
	_fighting = false
	await _wait(0.3)
	get_tree().quit()


## The player: walks toward the nearest living enemy, aims at them and attacks, while _fighting.
func _fight_loop(client: Client) -> void:
	var held := {}
	while _fighting:
		var body: Combatant = client.local_body()
		var target: Combatant = null
		if body != null and not body.is_dead():
			var best := INF
			for c in client.world.combatant_list():
				if c.team != body.team and not c.is_dead() and c.get_attr("Objective", false) != true:
					var d := Geo.flat(c.global_position - body.global_position).length()
					if d < best:
						best = d
						target = c
		var want := {KEY_W: false, KEY_A: false, KEY_S: false, KEY_D: false}
		if target != null:
			var offset := Geo.flat(target.global_position - body.global_position)
			client.aim_override = target.global_position
			if offset.length() > 22.0:
				want[KEY_D] = offset.x > 3.0
				want[KEY_A] = offset.x < -3.0
				want[KEY_S] = offset.z > 3.0
				want[KEY_W] = offset.z < -3.0
			if offset.length() < 40.0:
				client.abilities.try_cast("Primary")
				if randf() < 0.08:
					client.abilities.try_cast(["Secondary", "Q", "E", "R"][randi() % 4])
		for code in want:
			if bool(held.get(code, false)) != want[code]:
				_key(code, want[code])
				held[code] = want[code]
		await _wait(0.1)
	for code in held:
		if held[code]:
			_key(code, false)
	client.aim_override = null
