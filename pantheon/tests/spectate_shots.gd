extends Node
## Champion select + spectating screenshots: runs the real main scene windowed and saves PNGs. Run:
##   Godot_console.exe --path pantheon res://tests/spectate_shots.tscn -- --out=C:/tmp/spec [--size=1280x720]
## 1 the champion select (Practice), 2 the VS AI picker (a hovered card, Hard), 3 a VS AI match where the
## player is killed mid-fight (spectate on death, a teammate followed; then cycled with E), 4 Spectate AI
## mid-fight following a fighter, 5 the same in free camera, 6 the results screen (RoundsToWin lowered to 1),
## then LEAVE (checked: back at the menu). CHECK lines print the spectate state.

var main: Node
var out := ""


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("spectate_shots"))
	DirAccess.make_dir_recursive_absolute(out)
	if options.has("size"):
		var wh: PackedStringArray = str(options.size).split("x")
		get_window().size = Vector2i(int(wh[0]), int(wh[1]))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred(options.has("picker-only"))


func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var path := out.path_join(file + ".png")
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _phase() -> String:
	return main.server.matches.phase if main.server != null else ""


func _key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)


func _run(picker_only: bool) -> void:
	var menu: MainMenu = main.menu
	var client: Client = main.client
	var size := get_viewport().get_visible_rect().size
	var tag := "%dx%d" % [int(size.x), int(size.y)]
	Input.warp_mouse(Vector2(5, 5))
	await _wait(1.2)
	menu.open_picker("Practice")
	menu._pick("Khepri")
	await _wait(0.3)
	await _shot("1_champion_select_" + tag)
	menu._picker.visible = false
	menu.open_picker("VsAI")
	menu._pick("Vex")
	menu.difficulty = "Hard"
	menu._refresh_difficulty()
	var card: Control = menu._cards["Ariadne"]
	Input.warp_mouse(card.get_global_rect().get_center())
	await _wait(0.4)
	await _shot("2_vsai_picker_" + tag)
	if picker_only:
		get_tree().quit()
		return
	Input.warp_mouse(Vector2(5, 5))
	menu.difficulty = "Normal"
	menu._picker_confirm.pressed.emit()
	await _wait(1.5)
	while _phase() == "PreRound":
		await _wait(0.1)
	await _wait(8.0)
	main.server.combat.kill(main.server.player_combatant(1))
	await _wait(1.5)
	print("CHECK death: mode=%s target=%d hud_bar=%s" % [client.spectate.mode, client.spectate.target_cid, client.hud._group.visible])
	await _shot("3_spectate_on_death")
	_key(KEY_E)
	await _wait(1.0)
	print("CHECK cycled: target=%d" % client.spectate.target_cid)
	client.match_hud.leave_requested.emit()
	await _wait(1.8)
	# Spectate AI
	menu.open_picker("VsAI")
	menu._spectate_button.pressed.emit()
	await _wait(1.5)
	print("CHECK spectate: mode=%s local_cid=%d spectators=%s" % [client.spectate.mode, client.local_cid, client.match_hud.state.get("Spectators")])
	while _phase() == "PreRound":
		await _wait(0.1)
	await _wait(14.0)
	await _shot("4_spectate_ai_follow")
	_key(KEY_F)
	client.spectate.zoom = 1.6
	await _wait(1.5)
	await _shot("5_spectate_ai_free_camera")
	print("CHECK free: free=%s" % client.spectate.free_cam)
	_key(KEY_F)
	main.server.matches.match_data.RoundsToWin = 1
	var waited := 0.0
	while _phase() != "MatchEnd" and waited < 260.0:
		await _wait(0.25)
		waited += 0.25
	await _wait(0.8)
	await _shot("6_spectate_end_screen")
	client.match_hud.leave_requested.emit()
	await _wait(1.8)
	print("CHECK leave: match_active=%s menu_main=%s mode=%s" % [main.server.matches.active(), menu._menu_root.visible, client.spectate.mode])
	get_tree().quit()
