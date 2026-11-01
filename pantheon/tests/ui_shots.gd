extends Node
## UI screenshots: runs the real main scene and walks the menus, saving a PNG of each screen. Windowed:
##   Godot_console.exe --path pantheon res://tests/ui_shots.tscn -- --out=C:/tmp/ui [--champion=Vex]
## Saves menu, picker, settings (+ a rebind waiting for a key, then a swap: it resets the keybinds after),
## practice (bar + HUD with cooldowns and a
## tooltip), the picker while practising, and settings opened in practice.

var main: Node
var out := ""


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("ui_shots"))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred(str(options.get("champion", "Vex")))


func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var path := out.path_join(file + ".png")
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _run(champion: String) -> void:
	var menu: MainMenu = main.menu
	var client: Client = main.client
	Input.warp_mouse(Vector2(1300, 200))
	await _wait(1.5)
	await _shot("1_menu")
	menu.open_picker()
	await _wait(0.3)
	await _shot("2_picker")
	menu._picker.visible = false
	menu.open_settings()
	await _wait(0.3)
	await _shot("3_settings")
	menu.settings._listen("Ability2")
	await _wait(0.2)
	await _shot("3b_settings_listening")
	# press Q (held by Ability 1): the two swap
	var press := InputEventKey.new()
	press.physical_keycode = KEY_Q
	press.keycode = KEY_Q
	press.pressed = true
	Input.parse_input_event(press)
	await _wait(0.2)
	print("rebind swap: Ability2=%s Ability1=%s" % [Keybinds.label("Ability2"), Keybinds.label("Ability1")])
	await _shot("3c_settings_swapped")
	Keybinds.reset()
	menu.settings.close()
	menu.selected = champion
	main._start("Practice", champion)
	await _wait(1.5)
	client.abilities.try_cast("E")
	client.abilities.try_cast("R")
	await _wait(0.15)
	var slot: Control = client.hud._slots["Q"]
	var rect: Rect2 = slot.slot_rect()
	Input.warp_mouse(rect.get_center())
	await _wait(0.4)
	await _shot("4_practice_hud")
	Input.warp_mouse(Vector2(1300, 300))
	menu.open_picker()
	await _wait(0.3)
	await _shot("5_picker_in_practice")
	menu._picker.visible = false
	menu.open_settings()
	await _wait(0.3)
	await _shot("6_settings_in_practice")
	get_tree().quit()
