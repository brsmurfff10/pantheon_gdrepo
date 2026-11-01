class_name MainMenu
extends CanvasLayer
## Main menu (port of MainMenuController): the first screen, over a slow orbit of the arena (CameraCtl).
## A left column with the PANTHEON title and four buttons: MATCHMAKING (not built yet: a toast and a
## shake), VS AI (the champion picker with an Easy / Normal / Hard selector, then a 3v3 with two AI
## teammates against an AI team), PRACTICE (the champion picker, then the practice range) and SETTINGS.
## While practising it shrinks to a bar at the top centre with CHAMPION (reopen the picker to swap) and
## LEAVE; in a match the MatchHud takes over. The Menu key (or Escape) opens Settings in practice and in a
## match. Entering and leaving fade through black.
## A small LAN strip (bottom right) keeps the port's HOST / JOIN, which Roblox doesn't have.
## main.gd starts and ends sessions in answer to the signals and calls show_main / show_practice.

signal practice_pressed(champion_id: String)
signal host_pressed(champion_id: String)
signal join_pressed(champion_id: String, address: String)
signal champion_picked(champion_id: String) ## a swap while practising
signal leave_pressed
signal vs_ai_pressed(champion_id: String, difficulty: String)

const SLOT_KEYS := {"Primary": "LMB", "Secondary": "RMB", "Q": "Q", "E": "E", "R": "R", "Space": "SPC"}
const CARD_SIZE := Vector2(150, 172)
const CARD_GAP := 14.0
const FADE_TIME := 0.3
const VERSION := "v0.1"
const NBSP := "\u00a0"

var selected: String = Config.COMBAT.DefaultChampion
var difficulty: String = Config.BOTS.DefaultDifficulty
var practicing := false
var in_match := false
var extra_capture := Callable() ## () -> bool: another screen (the match results) taking the input
var _picker_mode := "Practice" # or "VsAI"
var _picker_title: Label
var _picker_hint: Label
var _difficulty_row: Control
var _difficulty_buttons: Dictionary = {} # difficulty -> Button
var settings: SettingsMenu
var _menu_root: Control
var _practice_bar: Panel
var _picker: Control
var _picker_detail: RichTextLabel
var _picker_confirm: Button
var _cards: Dictionary = {} # champion id -> ChampionCard
var _address: LineEdit
var _toast: Label
var _toast_token := 0
var _blackout: ColorRect
var _busy := false # a fade is running


func _ready() -> void:
	layer = 3
	name = "MainMenu"
	_build_menu()
	_build_practice_bar()
	_build_picker()
	settings = SettingsMenu.new()
	settings.name = "Settings"
	add_child(settings)
	_toast = UiKit.label("", 18, "Bold")
	_toast.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.offset_left = -400
	_toast.offset_right = 400
	_toast.offset_top = -72
	_toast.offset_bottom = -40
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_constant_override("outline_size", 5)
	_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_toast.visible = false
	add_child(_toast)
	# its own layer, so the fade also covers the HUD
	var fade_layer := CanvasLayer.new()
	fade_layer.layer = 10
	add_child(fade_layer)
	_blackout = ColorRect.new()
	_blackout.color = Color(0, 0, 0, 0)
	_blackout.set_anchors_preset(Control.PRESET_FULL_RECT)
	_blackout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blackout.visible = false
	fade_layer.add_child(_blackout)
	show_main()


# ------------------------------------------------------------------ state

## The main column (no session).
func show_main() -> void:
	practicing = false
	in_match = false
	_menu_root.visible = true
	_practice_bar.visible = false
	_picker.visible = false
	settings.close()


## The practice bar (in the range).
func show_practice() -> void:
	practicing = true
	in_match = false
	_menu_root.visible = false
	_practice_bar.visible = true
	_picker.visible = false


## In a VS AI match (the MatchHud shows the score and the results).
func show_match() -> void:
	practicing = false
	in_match = true
	_menu_root.visible = false
	_practice_bar.visible = false
	_picker.visible = false


## Whether a menu screen is taking the input (gameplay ignores it meanwhile).
func is_capturing() -> bool:
	return _menu_root.visible or _picker.visible or settings.visible or _busy \
		or (extra_capture.is_valid() and extra_capture.call())


## The champion picker; mode "Practice" or "VsAI" ("" keeps the last one).
func open_picker(mode: String = "") -> void:
	if mode != "":
		_picker_mode = mode
	_picker.visible = true
	_refresh_picker()


func open_settings() -> void:
	settings.open()


## A message over the bottom of the screen; "" clears it.
func set_status(text: String, color: Color = UiKit.WARNING) -> void:
	if text == "":
		_toast_token += 1
		_toast.visible = false
		return
	show_toast(text, color, 4.0)


func show_toast(text: String, color: Color = UiKit.TEXT, duration: float = 2.2) -> void:
	_toast_token += 1
	var token := _toast_token
	_toast.text = text
	_toast.add_theme_color_override("font_color", color)
	_toast.modulate.a = 1.0
	_toast.visible = true
	get_tree().create_timer(duration).timeout.connect(func():
		if token == _toast_token:
			create_tween().tween_property(_toast, "modulate:a", 0.0, FADE_TIME))


## Fades to black, runs `action`, holds a moment while the camera settles, then fades back in.
func transition(action: Callable) -> void:
	if _busy:
		return
	_busy = true
	_blackout.visible = true
	_blackout.mouse_filter = Control.MOUSE_FILTER_STOP
	var fade_in := create_tween()
	fade_in.tween_property(_blackout, "color:a", 1.0, FADE_TIME)
	await fade_in.finished
	action.call()
	await get_tree().create_timer(0.35).timeout
	var fade_out := create_tween()
	fade_out.tween_property(_blackout, "color:a", 0.0, FADE_TIME)
	await fade_out.finished
	_blackout.visible = false
	_blackout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_busy = false


func _process(_dt: float) -> void:
	Keybinds.input_blocked = is_capturing()


func _unhandled_input(event: InputEvent) -> void:
	var pressed: bool = (event is InputEventKey and event.pressed and not event.echo) \
			or (event is InputEventMouseButton and event.pressed)
	if not pressed:
		return
	if event is InputEventKey and event.physical_keycode == KEY_ESCAPE and _picker.visible:
		_picker.visible = false
		get_viewport().set_input_as_handled()
	elif (practicing or in_match) and not _picker.visible and not _busy \
			and (Keybinds.matches("Menu", event) or (event is InputEventKey and event.physical_keycode == KEY_ESCAPE)):
		if settings.visible:
			settings.close()
		else:
			settings.open()
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ main column

func _build_menu() -> void:
	_menu_root = Control.new()
	_menu_root.name = "Menu"
	_menu_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menu_root.theme = UiKit.theme()
	add_child(_menu_root)
	# a dark wash behind the column so the text holds over the moving arena
	var wash := TextureRect.new()
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	var ink := Color8(8, 7, 14)
	gradient.colors = PackedColorArray([Color(ink, 0.92), Color(ink, 0.65), Color(ink, 0.0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 256
	texture.height = 4
	wash.texture = texture
	wash.stretch_mode = TextureRect.STRETCH_SCALE
	wash.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	wash.anchor_right = 0.62
	wash.anchor_bottom = 1.0
	wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menu_root.add_child(wash)

	var column := Control.new()
	column.size = Vector2(440, 570)
	column.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	column.offset_left = 72
	column.offset_right = 72 + 440
	column.offset_top = -285
	column.offset_bottom = 285
	column.pivot_offset = Vector2(0, 285)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menu_root.add_child(column)

	var caption := UiKit.label("PRE-ALPHA  ·  TEST BUILD", 14, "Bold", UiKit.ACCENT)
	column.add_child(caption)
	var game_title := UiKit.label("PANTHEON", 80, "Black", UiKit.ACCENT)
	game_title.position = Vector2(-4, 40)
	game_title.add_theme_constant_override("outline_size", 6)
	game_title.add_theme_color_override("font_outline_color", UiKit.INK)
	column.add_child(game_title)
	var bar := ColorRect.new()
	bar.color = UiKit.ACCENT
	bar.position = Vector2(0, 150)
	bar.size = Vector2(120, 5)
	column.add_child(bar)
	var tagline := UiKit.label("Gods, demons and legends. One arena.", 17, "Medium", UiKit.SUBTEXT)
	tagline.position = Vector2(0, 166)
	column.add_child(tagline)

	var y := 250.0
	var matchmaking := _menu_button("MATCHMAKING", "Ranked 2v2 against other players", false, true)
	matchmaking.position.y = y
	column.add_child(matchmaking)
	matchmaking.get_child(0).pressed.connect(func():
		show_toast("Matchmaking isn't ready yet. Try Practice in the meantime!", UiKit.WARNING)
		_shake(matchmaking.get_child(0)))
	y += 84
	var vs_ai := _menu_button("VS AI", "3v3 with AI teammates against an AI team", true, false)
	vs_ai.position.y = y
	column.add_child(vs_ai)
	vs_ai.get_child(0).pressed.connect(func():
		if not _busy:
			open_picker("VsAI"))
	y += 84
	var practice := _menu_button("PRACTICE", "Try any champion against training dummies", false, false)
	practice.position.y = y
	column.add_child(practice)
	practice.get_child(0).pressed.connect(func():
		if not _busy:
			open_picker("Practice"))
	y += 84
	var settings_button := _menu_button("SETTINGS", "Keybinds", false, false)
	settings_button.position.y = y
	column.add_child(settings_button)
	settings_button.get_child(0).pressed.connect(func():
		if not _busy:
			open_settings())
	UiKit.auto_scale(column, 820)

	var player_name := OS.get_environment("USERNAME")
	if player_name == "":
		player_name = OS.get_environment("USER")
	var footer := UiKit.label("%s  ·  %s" % [player_name if player_name != "" else "Player", VERSION], 13, "Regular", UiKit.SUBTEXT)
	footer.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	footer.offset_left = 24
	footer.offset_top = -34
	footer.offset_bottom = -16
	_menu_root.add_child(footer)

	_build_lan_strip()


## A big menu button: title over a subtitle, a left accent bar, and a slide to the right on hover. A
## "soon" button is dimmed and carries a yellow SOON pill. Returns the holder; its child 0 is the Button.
func _menu_button(title: String, subtitle: String, primary: bool, soon: bool) -> Control:
	var holder := Control.new()
	holder.size = Vector2(360, 70)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var button := Button.new()
	button.size = holder.size
	button.focus_mode = Control.FOCUS_NONE
	var fill := UiKit.ACCENT if primary else Color(UiKit.PANEL, 0.85)
	if soon:
		fill.a *= 0.75 if primary else 0.65
	var normal := UiKit.box(fill, 6, UiKit.PANEL_STROKE, 0 if primary else 2)
	var hover := UiKit.box(fill, 6, Color.WHITE if primary else UiKit.PANEL_STROKE, 2)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("hover_pressed", hover)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	holder.add_child(button)
	var accent_bar := ColorRect.new()
	accent_bar.color = UiKit.INK if primary else UiKit.ACCENT
	accent_bar.position = Vector2(0, 10)
	accent_bar.size = Vector2(5, 50)
	accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(accent_bar)
	var ink := UiKit.INK if primary else UiKit.TEXT
	var title_label := UiKit.label(title, 26, "Black", ink)
	title_label.position = Vector2(24, 6)
	button.add_child(title_label)
	var subtitle_label := UiKit.label(subtitle, 14, "Medium", Color8(40, 26, 80) if primary else UiKit.SUBTEXT)
	subtitle_label.position = Vector2(24, 40)
	button.add_child(subtitle_label)
	if soon:
		var pill := UiKit.pill("SOON", Vector2(64, 24), UiKit.WARNING, Color8(30, 20, 6))
		pill.position = Vector2(360 - 16 - 64, 14)
		button.add_child(pill)
	button.mouse_entered.connect(func():
		var t := button.create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t.tween_property(button, "position:x", 14.0, 0.15)
		t.tween_property(accent_bar, "size:x", 9.0, 0.15))
	button.mouse_exited.connect(func():
		var t := button.create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t.tween_property(button, "position:x", 0.0, 0.15)
		t.tween_property(accent_bar, "size:x", 5.0, 0.15))
	return holder


## A little shake: the button is there but locked.
func _shake(button: Control) -> void:
	var t := button.create_tween()
	for dx in [8.0, -8.0, 5.0, -3.0, 0.0]:
		t.tween_property(button, "position:x", 14.0 + dx, 0.04)


## HOST / JOIN for LAN sessions (the port's networking; Roblox matchmaking replaces this later).
func _build_lan_strip() -> void:
	var strip := HBoxContainer.new()
	strip.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	strip.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	strip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	strip.offset_right = -20
	strip.offset_bottom = -14
	strip.add_theme_constant_override("separation", 8)
	strip.modulate = Color(1, 1, 1, 0.8)
	_menu_root.add_child(strip)
	var lan := UiKit.label("LAN", 12, "Bold", UiKit.SUBTEXT)
	lan.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	strip.add_child(lan)
	_address = LineEdit.new()
	_address.text = "127.0.0.1"
	_address.placeholder_text = "address"
	_address.custom_minimum_size = Vector2(130, 30)
	_address.add_theme_font_size_override("font_size", 13)
	strip.add_child(_address)
	var host := UiKit.button("HOST", Vector2(70, 30), 12, UiKit.PANEL_LIGHT, UiKit.TEXT)
	host.pressed.connect(func():
		if not _busy:
			transition(func(): host_pressed.emit(selected)))
	strip.add_child(host)
	var join := UiKit.button("JOIN", Vector2(70, 30), 12, UiKit.PANEL_LIGHT, UiKit.TEXT)
	join.pressed.connect(func():
		if not _busy:
			join_pressed.emit(selected, _address.text))
	strip.add_child(join)


# ------------------------------------------------------------------ practice bar

func _build_practice_bar() -> void:
	_practice_bar = UiKit.panel(Vector2(560, 58))
	_practice_bar.name = "PracticeBar"
	_practice_bar.theme = UiKit.theme()
	_practice_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_practice_bar.offset_left = -280
	_practice_bar.offset_right = 280
	_practice_bar.offset_top = 14
	_practice_bar.offset_bottom = 14 + 58
	_practice_bar.pivot_offset = Vector2(280, 0)
	add_child(_practice_bar)
	var title := UiKit.label("PRACTICE RANGE", 19, "Black", UiKit.ACCENT)
	title.position = Vector2(18, 6)
	_practice_bar.add_child(title)
	var hint := UiKit.label("Shooters fire at you  ·  Brawlers attack your allies", 12, "Regular", UiKit.SUBTEXT)
	hint.position = Vector2(18, 31)
	_practice_bar.add_child(hint)
	var champion := UiKit.button("CHAMPION", Vector2(120, 38), 15)
	champion.position = Vector2(560 - 112 - 120, 10)
	champion.pressed.connect(func():
		if not _busy:
			open_picker())
	_practice_bar.add_child(champion)
	var leave := UiKit.button("LEAVE", Vector2(90, 38), 15, UiKit.PANEL_LIGHT, UiKit.TEXT)
	leave.position = Vector2(560 - 12 - 90, 10)
	leave.pressed.connect(func():
		if not _busy:
			_picker.visible = false
			settings.close()
			transition(func(): leave_pressed.emit()))
	_practice_bar.add_child(leave)
	UiKit.auto_scale(_practice_bar, 820)


# ------------------------------------------------------------------ champion picker

func _build_picker() -> void:
	_picker = Control.new()
	_picker.name = "ChampionPicker"
	_picker.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picker.mouse_filter = Control.MOUSE_FILTER_STOP
	_picker.theme = UiKit.theme()
	add_child(_picker)
	var shade := ColorRect.new()
	shade.color = Color(Color8(6, 5, 12), 0.65)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picker.add_child(shade)

	var ids: Array = Defs.playable_champions()
	ids.sort_custom(func(a, b): return str(Defs.champion(a).DisplayName) < str(Defs.champion(b).DisplayName))
	var columns := mini(ids.size(), 4)
	var rows := ceili(ids.size() / float(columns))
	var grid_size := Vector2(columns * CARD_SIZE.x + (columns - 1) * CARD_GAP, rows * CARD_SIZE.y + (rows - 1) * CARD_GAP)
	var panel_size := grid_size + Vector2(48, 222)
	var panel := UiKit.panel(panel_size)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -panel_size.x / 2.0
	panel.offset_right = panel_size.x / 2.0
	panel.offset_top = -panel_size.y / 2.0
	panel.offset_bottom = panel_size.y / 2.0
	panel.pivot_offset = panel_size / 2.0
	_picker.add_child(panel)
	_picker_title = UiKit.label("CHOOSE YOUR CHAMPION", 26, "Black")
	_picker_title.position = Vector2(24, 14)
	panel.add_child(_picker_title)
	_picker_hint = UiKit.label("You can swap champions any time in the practice range.", 13, "Regular", UiKit.SUBTEXT)
	_picker_hint.position = Vector2(24, 50)
	panel.add_child(_picker_hint)
	for i in ids.size():
		var card := ChampionCard.new()
		card.champion_id = ids[i]
		card.position = Vector2(24 + (i % columns) * (CARD_SIZE.x + CARD_GAP), 80 + (i / columns) * (CARD_SIZE.y + CARD_GAP))
		card.size = CARD_SIZE
		var id: String = ids[i]
		card.pressed.connect(func(): _pick(id))
		panel.add_child(card)
		_cards[id] = card
	_picker_detail = RichTextLabel.new()
	_picker_detail.bbcode_enabled = true
	_picker_detail.scroll_active = false
	_picker_detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picker_detail.position = Vector2(24, grid_size.y + 94)
	_picker_detail.size = Vector2(panel_size.x - 48, 62)
	_picker_detail.add_theme_font_override("normal_font", UiKit.font("Regular"))
	_picker_detail.add_theme_font_override("bold_font", UiKit.font("Black"))
	_picker_detail.add_theme_font_size_override("normal_font_size", 13)
	_picker_detail.add_theme_font_size_override("bold_font_size", 14)
	_picker_detail.add_theme_color_override("default_color", UiKit.TEXT)
	panel.add_child(_picker_detail)
	_picker_confirm = UiKit.button("START PRACTICE", Vector2(230, 48), 20)
	_picker_confirm.position = Vector2(panel_size.x - 24 - 230, panel_size.y - 20 - 48)
	_picker_confirm.pressed.connect(func():
		if practicing:
			_picker.visible = false
		elif not _busy:
			_picker.visible = false
			if _picker_mode == "VsAI":
				transition(func(): vs_ai_pressed.emit(selected, difficulty))
			else:
				transition(func(): practice_pressed.emit(selected)))
	panel.add_child(_picker_confirm)
	var back := UiKit.button("BACK", Vector2(120, 48), 18, UiKit.PANEL_LIGHT, UiKit.TEXT)
	back.position = Vector2(24, panel_size.y - 20 - 48)
	back.pressed.connect(func(): _picker.visible = false)
	panel.add_child(back)
	_build_difficulty_row(panel, panel_size)
	UiKit.auto_scale(panel, 820)
	_picker.visible = false


func _pick(id: String) -> void:
	if id == selected:
		return
	selected = id
	if practicing:
		champion_picked.emit(id)
	_refresh_picker()


func _refresh_picker() -> void:
	for id in _cards:
		_cards[id].chosen = id == selected
		_cards[id].queue_redraw()
	var champion := Defs.champion(selected)
	var parts := []
	for slot in CombatTypes.SLOTS:
		var ability := Defs.ability(champion.Abilities.get(slot, ""))
		if not ability.is_empty():
			# non-breaking spaces: lines wrap between abilities, never inside one
			parts.append("[color=#AA82FF][b]%s[/b][/color]%s%s" % [SLOT_KEYS[slot], NBSP, str(ability.DisplayName).replace(" ", NBSP)])
	var lane := str(champion.get("Lane", ""))
	_picker_detail.text = "[b]%s[/b]  ·  %s%s\n%s" % [champion.DisplayName, champion.Role,
		"  ·  %s lane" % lane if lane != "" and _picker_mode == "VsAI" else "", "     ".join(parts)]
	var vs_ai := _picker_mode == "VsAI" and not practicing
	_picker_confirm.text = "DONE" if practicing else ("PLAY VS AI" if vs_ai else "START PRACTICE")
	_picker_hint.text = "3v3: you and two AI teammates against an AI team. The AI fills the lanes you don't." if vs_ai \
		else "You can swap champions any time in the practice range."
	_difficulty_row.visible = vs_ai
	_refresh_difficulty()


## EASY / NORMAL / HARD, between BACK and the confirm button (VS AI only).
func _build_difficulty_row(panel: Control, panel_size: Vector2) -> void:
	var order: Array = Config.BOTS.DifficultyOrder
	var width := 84.0
	var gap := 6.0
	var total := order.size() * width + (order.size() - 1) * gap
	_difficulty_row = Control.new()
	_difficulty_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_difficulty_row.size = Vector2(total, 66)
	# centred in the gap between BACK (ends at 144) and the confirm button (starts at width - 254)
	_difficulty_row.position = Vector2((144.0 + panel_size.x - 254.0 - total) / 2.0, panel_size.y - 20 - 66)
	panel.add_child(_difficulty_row)
	var caption := UiKit.label("AI DIFFICULTY", 11, "Bold", UiKit.SUBTEXT)
	caption.size = Vector2(total, 14)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_difficulty_row.add_child(caption)
	for i in order.size():
		var level: String = order[i]
		var button := UiKit.button(level.to_upper(), Vector2(width, 44), 14, UiKit.PANEL_LIGHT, UiKit.TEXT)
		button.position = Vector2(i * (width + gap), 22)
		button.pressed.connect(func():
			difficulty = level
			_refresh_difficulty())
		_difficulty_row.add_child(button)
		_difficulty_buttons[level] = button


func _refresh_difficulty() -> void:
	for level in _difficulty_buttons:
		var button: Button = _difficulty_buttons[level]
		var on: bool = level == difficulty
		var fill := UiKit.ACCENT if on else UiKit.PANEL_LIGHT
		var ink := UiKit.INK if on else UiKit.TEXT
		button.add_theme_stylebox_override("normal", UiKit.box(fill, 8, UiKit.PANEL_STROKE, 0 if on else 2))
		button.add_theme_stylebox_override("hover", UiKit.box(fill.lightened(0.06), 8, Color.WHITE, 2))
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			button.add_theme_color_override(state, ink)


## One champion card: a Trim-to-Body colour band, the monogram medallion, name, role and stats.
class ChampionCard extends Button:
	var champion_id := ""
	var chosen := false
	var _medallion := 28.0

	func _ready() -> void:
		focus_mode = Control.FOCUS_NONE
		var empty := StyleBoxEmpty.new()
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			add_theme_stylebox_override(state, empty)
		var champion := Defs.champion(champion_id)
		var look: Dictionary = champion.get("Appearance", {})
		var name_label := UiKit.label(champion.DisplayName, 20, "Black")
		name_label.position = Vector2(0, 88)
		name_label.size = Vector2(size.x, 26)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(name_label)
		var role := UiKit.label(str(champion.Role).to_upper(), 11, "Bold", look.get("Accent", UiKit.ACCENT))
		role.position = Vector2(0, 116)
		role.size = Vector2(size.x, 16)
		role.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(role)
		var stats := UiKit.label("%d HP  ·  %s SPD" % [champion.MaxHealth, str(champion.MoveSpeed)], 12, "Regular", UiKit.SUBTEXT)
		stats.position = Vector2(0, 140)
		stats.size = Vector2(size.x, 16)
		stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(stats)
		mouse_entered.connect(func(): create_tween().tween_property(self, "_medallion", 31.0, 0.15).set_trans(Tween.TRANS_QUAD))
		mouse_exited.connect(func(): create_tween().tween_property(self, "_medallion", 28.0, 0.15).set_trans(Tween.TRANS_QUAD))

	func _process(_dt: float) -> void:
		if is_visible_in_tree():
			queue_redraw()

	func _draw() -> void:
		var champion := Defs.champion(champion_id)
		var look: Dictionary = champion.get("Appearance", {})
		var body: Color = look.get("Body", Color.DIM_GRAY)
		var trim: Color = look.get("Trim", body)
		var accent: Color = look.get("Accent", Color.WHITE)
		var back := UiKit.box(Color8(44, 36, 74) if chosen else UiKit.PANEL_LIGHT, 10,
			UiKit.ACCENT if chosen else UiKit.PANEL_STROKE, 3 if chosen else 2)
		draw_style_box(back, Rect2(Vector2.ZERO, size))
		# the band: rounded top corners, a vertical Trim -> Body gradient
		var r := 10.0
		var h := 74.0
		var points := PackedVector2Array()
		var colors := PackedColorArray()
		for i in 7:
			var a := PI + i * (PI / 2.0) / 6.0
			points.append(Vector2(r + cos(a) * r, r + sin(a) * r))
		for i in 7:
			var a := 1.5 * PI + i * (PI / 2.0) / 6.0
			points.append(Vector2(size.x - r + cos(a) * r, r + sin(a) * r))
		points.append(Vector2(size.x, h))
		points.append(Vector2(0, h))
		for p in points:
			colors.append(trim.lerp(body, clampf(p.y / h, 0.0, 1.0)))
		draw_polygon(points, colors)
		# the medallion
		var centre := Vector2(size.x / 2.0, 54)
		draw_circle(centre, _medallion, UiKit.PANEL)
		draw_arc(centre, _medallion - 1.5, 0.0, TAU, 48, accent, 3.0, true)
		var monogram: String = look.get("Monogram", "?")
		var font := UiKit.font("Black")
		var fs := int(_medallion)
		var text_size := font.get_string_size(monogram, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, centre + Vector2(-text_size.x / 2.0, font.get_ascent(fs) - text_size.y / 2.0), monogram,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, accent)
