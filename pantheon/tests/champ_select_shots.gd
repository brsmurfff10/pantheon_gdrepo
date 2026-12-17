extends Node
## Champion select checks + screenshots: runs the real main scene windowed. Run:
##   Godot_console.exe --path pantheon res://tests/champ_select_shots.tscn -- --out=C:/tmp/cs [--size=1280x720]
## Shots: 1 ALL (Practice), 2 the MELEE filter, 3 Lyra (title + passive, abilities scrolled to the end),
## 4 VS AI with a hovered tile, 5 the picker while practising (DONE). CHECK lines: no tile overlaps another or
## leaves the grid, the detail rows stay inside the detail panel's width, keyboard stepping and the filter.

var main: Node
var out := ""
var failures := 0


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("champ_select_shots"))
	DirAccess.make_dir_recursive_absolute(out)
	if options.has("size"):
		var wh: PackedStringArray = str(options.size).split("x")
		get_window().size = Vector2i(int(wh[0]), int(wh[1]))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred()


func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var size := get_viewport().get_visible_rect().size
	var path := out.path_join("%s_%dx%d.png" % [file, int(size.x), int(size.y)])
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("CHECK %s: %s" % ["ok" if ok else "FAIL", what])
	if not ok:
		failures += 1


func _key(menu: MainMenu, code: Key) -> void:
	menu._picker_key(code)


## No two shown tiles overlap and every shown tile is inside the grid's scroll area.
func _check_tiles(menu: MainMenu, label: String) -> void:
	var grid: Rect2 = menu._grid_scroll.get_global_rect()
	var rects := []
	for id in menu._cards:
		var card: Control = menu._cards[id]
		if card.is_visible_in_tree():
			rects.append([id, card.get_global_rect()])
	var overlap := ""
	var outside := ""
	for i in rects.size():
		if not grid.grow(1.0).encloses(rects[i][1]):
			outside += " " + rects[i][0]
		for j in range(i + 1, rects.size()):
			if rects[i][1].grow(-1.0).intersects(rects[j][1].grow(-1.0)):
				overlap += " %s/%s" % [rects[i][0], rects[j][0]]
	_check(overlap == "", "%s: %d tiles, no overlaps%s" % [label, rects.size(), overlap])
	_check(outside == "", "%s: tiles inside the grid%s" % [label, outside])


func _run() -> void:
	var menu: MainMenu = main.menu
	Input.warp_mouse(Vector2(5, 5))
	await _wait(1.2)
	menu.open_picker("Practice")
	menu._pick("Khepri")
	await _wait(0.3)
	_check_tiles(menu, "ALL")
	_check(menu._order.size() == Defs.playable_champions().size(), "ALL shows every playable champion (%d)" % menu._order.size())
	var detail: Rect2 = menu._detail.get_global_rect()
	var wide := ""
	for row in menu._detail_rows:
		if row[0].visible and row[0].get_global_rect().end.x > detail.end.x + 1.0:
			wide += " " + row[2].text
	_check(wide == "", "ability rows fit the detail panel" + wide)
	await _shot("1_all")

	# keyboard: Right steps, Down jumps a lane row (same position), Tab cycles the filter
	_key(menu, KEY_RIGHT)
	_check(menu.selected == "Korrin", "Right from Khepri -> %s" % menu.selected)
	_key(menu, KEY_DOWN)
	_check(Defs.champion(menu.selected).get("Lane") == "Ranged", "Down jumps to the Ranged row -> %s" % menu.selected)
	_key(menu, KEY_TAB)
	_check(menu._filter == "Melee", "Tab -> filter %s" % menu._filter)
	await _wait(0.2)
	_check_tiles(menu, "MELEE")
	await _shot("2_melee")
	menu._tabs["All"].pressed.emit()

	menu._pick("Lyra")
	await _wait(0.2)
	menu._detail_scroll.scroll_vertical = 10000
	await _wait(0.2)
	var passive: Array = menu._detail_rows[menu._detail_rows.size() - 1]
	_check(passive[0].visible and str(passive[2].text).contains("PASSIVE"), "Lyra shows her passive: %s" % passive[2].text)
	await _shot("3_lyra_passive")

	menu._picker.visible = false
	menu.open_picker("VsAI")
	menu._pick("Vex")
	await _wait(0.2)
	var card: Control = menu._cards["Ariadne"]
	Input.warp_mouse(card.get_global_rect().get_center())
	await _wait(0.4)
	_check(menu._spectate_button.visible and menu._difficulty_row.visible, "VS AI shows SPECTATE AI and the difficulty")
	await _shot("4_vsai_hover")

	Input.warp_mouse(Vector2(5, 5))
	menu._picker.visible = false
	menu._pick("Skadi")
	main._start("Practice", "Skadi")
	await _wait(1.5)
	menu.open_picker()
	await _wait(0.3)
	_check(menu._picker_confirm.text == "DONE" and not menu._spectate_button.visible, "in practice: DONE, no SPECTATE AI")
	await _shot("5_in_practice")
	print("CHAMP SELECT: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit()
