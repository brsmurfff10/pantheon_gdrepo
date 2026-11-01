extends Node
## VS AI screenshots: runs the real main scene windowed and plays a VS AI match from the player's view,
## saving PNGs. Run:
##   Godot_console.exe --path pantheon res://tests/vsai_shots.tscn -- --out=C:/tmp/bots [--champion=Vex] [--difficulty=Normal]
## Saves the champion picker in VS AI mode (difficulty selector), the pre-round countdown, two mid-fight
## shots (the player walks in and fights with its basic attack at the nearest enemy, through the real
## input and ability paths), the round-end banner and the results screen. To reach the results in one
## round it lowers the running match's RoundsToWin to 1 after the first mid-fight shot (test only).
## Then it presses PLAY AGAIN (a fresh match, checked) and LEAVE (back to the main menu, checked).

var main: Node
var out := ""
var _fighting := false


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("vsai_shots"))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred(str(options.get("champion", "Vex")), str(options.get("difficulty", "Normal")))


func _shot(file: String) -> void:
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


func _run(champion: String, difficulty: String) -> void:
	var menu: MainMenu = main.menu
	var client: Client = main.client
	Input.warp_mouse(Vector2(1300, 200))
	await _wait(1.5)
	# the VS AI button opens the picker in VS AI mode
	menu.open_picker("VsAI")
	menu._pick(champion)
	menu.difficulty = difficulty
	menu._refresh_difficulty()
	await _wait(0.4)
	await _shot("1_vsai_picker")
	# PLAY VS AI, as the button does
	menu._picker_confirm.pressed.emit()
	await _wait(1.6)
	await _shot("2_preround")
	while _phase() == "PreRound":
		await _wait(0.1)
	await _wait(0.2)
	await _shot("3_fight_start")
	_fighting = true
	_fight_loop(client)
	await _wait(9.0)
	await _shot("4_midfight")
	main.server.matches.match_data.RoundsToWin = 1
	await _wait(5.0)
	await _shot("5_midfight_later")
	var waited := 0.0
	while _phase() == "Fighting" and waited < 240.0:
		await _wait(0.25)
		waited += 0.25
	_fighting = false
	await _wait(0.6)
	await _shot("6_round_end")
	while _phase() == "RoundEnd":
		await _wait(0.1)
	await _wait(0.8)
	await _shot("7_results")
	print("result: ", JSON.stringify(main.server.matches.result()))
	# PLAY AGAIN: a fresh match with the same champion and difficulty, the player in it
	client.match_hud.rematch_requested.emit()
	await _wait(0.5)
	var body: Combatant = client.local_body()
	print("CHECK rematch: phase=%s round=%d body=%s" % [_phase(), main.server.matches.match_data.Round if main.server.matches.active() else -1,
		body.champion_id if body != null else "none"])
	await _shot("8_rematch_preround")
	# LEAVE: the match closes and the menu comes back through the fade
	client.match_hud.leave_requested.emit()
	await _wait(1.6)
	print("CHECK leave: match_active=%s menu_main=%s in_match=%s local_cid=%d hud=%s" % [main.server.matches.active(),
		menu._menu_root.visible, menu.in_match, client.local_cid, client.hud.visible])
	await _shot("9_back_to_menu")
	get_tree().quit()


## The player: walks toward the nearest living enemy (WASD through Keybinds), aims at them and presses its
## basic attack, while it lives and the round runs.
func _fight_loop(client: Client) -> void:
	var held := {}
	while _fighting:
		var body: Combatant = client.local_body()
		var target: Combatant = null
		if body != null and not body.is_dead():
			var best := INF
			for c in client.world.combatant_list():
				if c.team != body.team and not c.is_dead():
					var d := Geo.flat(c.global_position - body.global_position).length()
					if d < best:
						best = d
						target = c
		var want := {KEY_W: false, KEY_A: false, KEY_S: false, KEY_D: false}
		if target != null:
			var offset := Geo.flat(target.global_position - body.global_position)
			client.aim_override = target.global_position
			var reach: float = 30.0
			if offset.length() > reach:
				want[KEY_D] = offset.x > 3.0
				want[KEY_A] = offset.x < -3.0
				want[KEY_S] = offset.z > 3.0
				want[KEY_W] = offset.z < -3.0
			else:
				# strafe a little while shooting
				want[KEY_W if int(Time.get_ticks_msec() / 900) % 2 == 0 else KEY_S] = true
			if offset.length() < 45.0:
				client.abilities.try_cast("Primary")
				if randf() < 0.05:
					client.abilities.try_cast("Secondary")
		for code in want:
			if bool(held.get(code, false)) != want[code]:
				_key(code, want[code])
				held[code] = want[code]
		await _wait(0.1)
	for code in held:
		if held[code]:
			_key(code, false)
	client.aim_override = null
