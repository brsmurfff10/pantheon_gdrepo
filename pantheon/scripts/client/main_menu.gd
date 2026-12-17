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
signal spectate_ai_pressed(difficulty: String)

const SLOT_KEYS := {"Primary": "LMB", "Secondary": "RMB", "Q": "Q", "E": "E", "R": "R", "Space": "SPC"}
const CARD_SIZE := Vector2(92, 112)
const CARD_GAP := 12.0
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
	elif event is InputEventKey and _picker.visible and not _busy and _picker_key(event.physical_keycode):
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
## The picker (champion select for Practice, the VS AI picker). Left: filter tabs (ALL and one per Lane in
## champions.json), then one row per lane: a lane tag (icon, name, count) and that lane's portrait tiles
## (monogram and name only), wrapping and scrolling if a lane outgrows the row. Right: ONE detail panel for
## the hovered (else the selected) champion: name, title, lane and role, HP and speed, then the six
## abilities (key, name, first sentence) and the passive, in a scroll list. The bottom row: BACK, the AI
## difficulty (VS AI), SPECTATE AI (VS AI) and the confirm button.
## Keys: Left / Right step through the shown champions, Up / Down jump between lane rows, Tab cycles the
## filter, Enter confirms, Escape closes.

const PANEL_SIZE := Vector2(1280, 700)
const LEFT_X := 32.0
const GRID_RECT := Rect2(32, 142, 808, 458)
const DETAIL_RECT := Rect2(864, 88, 384, 512)
const LANE_TAG_W := 88.0
const LANE_ORDER := ["Melee", "Ranged", "Healer", "Tank", "Support"]
const LANE_COLORS := {"Melee": Color8(255, 150, 70), "Ranged": Color8(140, 200, 255), "Healer": Color8(130, 240, 170),
	"Tank": Color8(235, 195, 110), "Support": Color8(240, 140, 230)}

var _filter := "All"
var _hovered := ""
var _order: Array = [] # the shown champions, in reading order (keyboard stepping)
var _lanes: Array = [] # the lanes present, in LANE_ORDER then by name
var _filters: Array = [] # "All" + _lanes
var _sections: Dictionary = {} # lane -> Control (the lane's row: tag + tiles)
var _tabs: Dictionary = {} # filter -> Button
var _grid_scroll: ScrollContainer
var _spectate_button: Button
var _detail: Control
var _detail_name: Label
var _detail_title: Label
var _detail_lane_icon: LaneIcon
var _detail_role: Label
var _detail_stats: Label
var _detail_badge: ChampionCard
var _detail_scroll: ScrollContainer
var _detail_rows: Array = [] # [row Control, AbilityIcon, name Label, text Label]
var _detail_shown := ""


static func lane_color(lane: String) -> Color:
	return LANE_COLORS.get(lane, UiKit.ACCENT)


func _lane_ids(lane: String) -> Array:
	var ids: Array = Defs.playable_champions().filter(func(id): return str(Defs.champion(id).get("Lane", "Melee")) == lane)
	ids.sort_custom(func(a, b): return str(Defs.champion(a).DisplayName) < str(Defs.champion(b).DisplayName))
	return ids


## The lanes the playable champions use: LANE_ORDER first, any others after by name.
func _present_lanes() -> Array:
	var found := {}
	for id in Defs.playable_champions():
		found[str(Defs.champion(id).get("Lane", "Melee"))] = true
	var lanes: Array = LANE_ORDER.filter(func(l): return found.has(l))
	var extra: Array = found.keys().filter(func(l): return not LANE_ORDER.has(l))
	extra.sort()
	lanes.append_array(extra)
	return lanes


## Dark, thin scroll bars in the panel colours.
static func _style_scroll(scroll: ScrollContainer) -> void:
	var bar := scroll.get_v_scroll_bar()
	bar.add_theme_stylebox_override("scroll", UiKit.box(Color(UiKit.PANEL, 0.6), 4))
	bar.add_theme_stylebox_override("scroll_focus", UiKit.box(Color(UiKit.PANEL, 0.6), 4))
	bar.add_theme_stylebox_override("grabber", UiKit.box(UiKit.PANEL_STROKE, 4))
	bar.add_theme_stylebox_override("grabber_highlight", UiKit.box(UiKit.ACCENT, 4))
	bar.add_theme_stylebox_override("grabber_pressed", UiKit.box(UiKit.ACCENT, 4))
	bar.custom_minimum_size.x = 8


func _build_picker() -> void:
	_picker = Control.new()
	_picker.name = "ChampionPicker"
	_picker.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picker.mouse_filter = Control.MOUSE_FILTER_STOP
	_picker.theme = UiKit.theme()
	add_child(_picker)
	var shade := ColorRect.new()
	shade.color = Color(Color8(6, 5, 12), 0.78)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picker.add_child(shade)
	var panel_size := PANEL_SIZE
	var panel := UiKit.panel(panel_size)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -panel_size.x / 2.0
	panel.offset_right = panel_size.x / 2.0
	panel.offset_top = -panel_size.y / 2.0
	panel.offset_bottom = panel_size.y / 2.0
	panel.pivot_offset = panel_size / 2.0
	_picker.add_child(panel)
	_picker_title = UiKit.label("CHOOSE YOUR CHAMPION", 26, "Black")
	_picker_title.position = Vector2(LEFT_X, 18)
	panel.add_child(_picker_title)
	_picker_hint = UiKit.label("", 13, "Regular", UiKit.SUBTEXT)
	_picker_hint.position = Vector2(LEFT_X, 54)
	panel.add_child(_picker_hint)

	_lanes = _present_lanes()
	_filters = ["All"] + _lanes
	# filter tabs
	var tab_x := LEFT_X
	for f in _filters:
		var count: int = Defs.playable_champions().size() if f == "All" else _lane_ids(f).size()
		var tab := UiKit.button("%s  %d" % [f.to_upper(), count], Vector2(118, 34), 13, UiKit.PANEL_LIGHT, UiKit.TEXT)
		tab.position = Vector2(tab_x, 88)
		tab_x += 118 + 8
		tab.pressed.connect(func():
			_filter = f
			_layout_sections()
			_refresh_picker())
		panel.add_child(tab)
		_tabs[f] = tab

	# one row per lane: the lane tag, then its tiles
	_grid_scroll = ScrollContainer.new()
	_grid_scroll.position = GRID_RECT.position
	_grid_scroll.size = GRID_RECT.size
	_grid_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_style_scroll(_grid_scroll)
	panel.add_child(_grid_scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 18)
	_grid_scroll.add_child(rows)
	for lane in _lanes:
		var ids := _lane_ids(lane)
		var section := HBoxContainer.new()
		section.add_theme_constant_override("separation", 0)
		section.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rows.add_child(section)
		_sections[lane] = section
		var tag := LaneTag.new()
		tag.lane = lane
		tag.custom_minimum_size = Vector2(LANE_TAG_W, CARD_SIZE.y)
		tag.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		section.add_child(tag)
		var flow := HFlowContainer.new()
		flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		flow.add_theme_constant_override("h_separation", int(CARD_GAP))
		flow.add_theme_constant_override("v_separation", int(CARD_GAP))
		flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		section.add_child(flow)
		for id in ids:
			var card := ChampionCard.new()
			card.champion_id = id
			card.custom_minimum_size = CARD_SIZE
			card.size = CARD_SIZE
			card.pressed.connect(func(): _pick(id))
			card.mouse_entered.connect(func():
				_hovered = id
				_refresh_detail())
			card.mouse_exited.connect(func():
				if _hovered == id:
					_hovered = ""
					_refresh_detail())
			flow.add_child(card)
			_cards[id] = card
	_build_detail(panel)

	_picker_confirm = UiKit.button("START PRACTICE", Vector2(230, 48), 20)
	_picker_confirm.position = Vector2(panel_size.x - 32 - 230, panel_size.y - 24 - 48)
	_picker_confirm.pressed.connect(_confirm)
	panel.add_child(_picker_confirm)
	_spectate_button = UiKit.button("SPECTATE AI", Vector2(170, 48), 16, UiKit.PANEL_LIGHT, UiKit.TEXT)
	_spectate_button.position = Vector2(panel_size.x - 32 - 230 - 12 - 170, panel_size.y - 24 - 48)
	_spectate_button.tooltip_text = "Watch an all-AI 3v3 at this difficulty"
	_spectate_button.pressed.connect(func():
		if not _busy and not practicing:
			_picker.visible = false
			transition(func(): spectate_ai_pressed.emit(difficulty)))
	panel.add_child(_spectate_button)
	var back := UiKit.button("BACK", Vector2(120, 48), 18, UiKit.PANEL_LIGHT, UiKit.TEXT)
	back.position = Vector2(LEFT_X, panel_size.y - 24 - 48)
	back.pressed.connect(func(): _picker.visible = false)
	panel.add_child(back)
	_build_difficulty_row(panel, panel_size)
	_layout_sections()
	UiKit.auto_scale(panel, 820)
	_picker.visible = false


func _confirm() -> void:
	if practicing:
		_picker.visible = false
	elif not _busy:
		_picker.visible = false
		if _picker_mode == "VsAI":
			transition(func(): vs_ai_pressed.emit(selected, difficulty))
		else:
			transition(func(): practice_pressed.emit(selected))


## Shows the lane rows for the filter (ALL: every lane, each on its own row) and restyles the tabs.
func _layout_sections() -> void:
	_order.clear()
	for lane in _lanes:
		var on: bool = _filter == "All" or _filter == lane
		_sections[lane].visible = on
		if on:
			_order.append_array(_lane_ids(lane))
	if _grid_scroll != null:
		_grid_scroll.scroll_vertical = 0
	for f in _tabs:
		var on: bool = f == _filter
		var tab: Button = _tabs[f]
		var fill: Color = UiKit.ACCENT if on else UiKit.PANEL_LIGHT
		tab.add_theme_stylebox_override("normal", UiKit.box(fill, 8, UiKit.PANEL_STROKE, 0 if on else 2))
		tab.add_theme_stylebox_override("hover", UiKit.box(fill.lightened(0.06), 8, Color.WHITE, 2))
		var ink: Color = UiKit.INK if on else (UiKit.TEXT if f == "All" else lane_color(f).lerp(UiKit.TEXT, 0.35))
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			tab.add_theme_color_override(state, ink)


func _build_detail(panel: Control) -> void:
	_detail = Panel.new()
	_detail.position = DETAIL_RECT.position
	_detail.size = DETAIL_RECT.size
	_detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_theme_stylebox_override("panel", UiKit.box(UiKit.PANEL_LIGHT, 10, UiKit.PANEL_STROKE, 2))
	panel.add_child(_detail)
	var w := DETAIL_RECT.size.x
	_detail_badge = ChampionCard.new()
	_detail_badge.badge = true
	_detail_badge.size = Vector2(76, 76)
	_detail_badge.position = Vector2(18, 18)
	_detail_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(_detail_badge)
	_detail_name = UiKit.label("", 28, "Black")
	_detail_name.position = Vector2(112, 10)
	_detail_name.size = Vector2(w - 114 - 14, 36)
	_detail_name.clip_text = true
	_detail.add_child(_detail_name)
	_detail_title = UiKit.label("", 14, "Medium", UiKit.SUBTEXT)
	_detail_title.position = Vector2(113, 45)
	_detail_title.size = Vector2(w - 115 - 14, 18)
	_detail_title.clip_text = true
	_detail.add_child(_detail_title)
	_detail_lane_icon = LaneIcon.new()
	_detail_lane_icon.position = Vector2(113, 69)
	_detail_lane_icon.size = Vector2(16, 16)
	_detail.add_child(_detail_lane_icon)
	_detail_role = UiKit.label("", 12, "Black")
	_detail_role.position = Vector2(135, 68)
	_detail.add_child(_detail_role)
	_detail_stats = UiKit.label("", 12, "Bold", UiKit.SUBTEXT)
	_detail_stats.position = Vector2(113, 89)
	_detail_stats.size = Vector2(w - 113 - 14, 16)
	_detail.add_child(_detail_stats)
	var divider := ColorRect.new()
	divider.color = Color(UiKit.PANEL_STROKE, 0.8)
	divider.position = Vector2(18, 114)
	divider.size = Vector2(w - 36, 2)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(divider)
	_detail_scroll = ScrollContainer.new()
	_detail_scroll.position = Vector2(14, 122)
	_detail_scroll.size = Vector2(w - 22, DETAIL_RECT.size.y - 122 - 10)
	_detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_style_scroll(_detail_scroll)
	_detail.add_child(_detail_scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	_detail_scroll.add_child(list)
	for i in CombatTypes.SLOTS.size() + 1: # the six abilities, then the passive
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		list.add_child(row)
		var icon := AbilityIcon.new()
		icon.custom_minimum_size = Vector2(40, 48)
		icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(icon)
		var words := VBoxContainer.new()
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_theme_constant_override("separation", 0)
		words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(words)
		var title := UiKit.label("", 15, "Black")
		title.add_theme_constant_override("line_spacing", 0)
		title.clip_text = true
		words.add_child(title)
		var text := UiKit.label("", 12, "Regular", UiKit.SUBTEXT)
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.max_lines_visible = 2
		text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		# two lines tall, always (a wrapped Label in a container would collapse to one)
		text.add_theme_constant_override("line_spacing", 1)
		text.custom_minimum_size = Vector2(120, ceilf(UiKit.font("Regular").get_height(12) * 2.0 + 4.0))
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_child(text)
		_detail_rows.append([row, icon, title, text])


## The first sentence of a description (the full text is in the in-game tooltip).
static func short_text(text: String) -> String:
	var cut := text.find(". ")
	return text.left(cut + 1) if cut > 0 else text


func _refresh_detail() -> void:
	var id := _hovered if _hovered != "" else selected
	var champion := Defs.champion(id)
	var lane := str(champion.get("Lane", ""))
	var color := lane_color(lane)
	_detail_badge.champion_id = id
	_detail_badge.queue_redraw()
	_detail_name.text = str(champion.get("DisplayName", id)).to_upper()
	var title := str(champion.get("Title", ""))
	var role := str(champion.get("Role", ""))
	# title line: "The Dunewarden" (else the role); lane line: MELEE · TANK (the role once, never twice)
	_detail_title.text = title.left(1).to_upper() + title.substr(1) if title != "" else role
	_detail_lane_icon.lane = lane
	_detail_lane_icon.queue_redraw()
	if title == "":
		_detail_role.text = lane.to_upper()
	elif role.to_lower().contains(lane.to_lower()):
		_detail_role.text = role.to_upper()
	else:
		_detail_role.text = "%s  ·  %s" % [lane.to_upper(), role.to_upper()]
	_detail_role.add_theme_color_override("font_color", color)
	_detail_stats.text = "%d HP   ·   %s SPEED%s" % [int(champion.get("MaxHealth", 0)), str(champion.get("MoveSpeed", "")),
		"" if id == selected else "   ·   CLICK TO PICK"]
	for i in CombatTypes.SLOTS.size():
		var slot: String = CombatTypes.SLOTS[i]
		var ability := Defs.ability(champion.get("Abilities", {}).get(slot, ""))
		var row: Array = _detail_rows[i]
		row[0].visible = not ability.is_empty()
		row[1].definition = ability
		row[1].key = Keybinds.label(Keybinds.SLOT_ACTIONS[slot])
		row[1].queue_redraw()
		row[2].text = str(ability.get("DisplayName", ""))
		row[3].text = short_text(str(ability.get("Description", "")))
	var passive: Dictionary = champion.get("Passive", {}) if champion.get("Passive", {}) is Dictionary else {}
	var last: Array = _detail_rows[CombatTypes.SLOTS.size()]
	last[0].visible = not passive.is_empty()
	last[1].definition = {"Color": color, "IconText": "+"} if not passive.is_empty() else {}
	last[1].key = ""
	last[1].queue_redraw()
	last[2].text = "%s  ·  PASSIVE" % str(passive.get("Name", "")) if not passive.is_empty() else ""
	last[3].text = short_text(str(passive.get("Description", "")))
	if id != _detail_shown:
		_detail_shown = id
		_detail_scroll.scroll_vertical = 0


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
	var vs_ai := _picker_mode == "VsAI" and not practicing
	_picker_title.text = "VS AI  ·  CHOOSE YOUR CHAMPION" if vs_ai else "CHOOSE YOUR CHAMPION"
	_picker_confirm.text = "DONE" if practicing else ("PLAY VS AI" if vs_ai else "START PRACTICE")
	_picker_hint.text = "3v3: you and two AI teammates against an AI team. The AI fills the lanes you don't." if vs_ai \
		else "You can swap champions any time in the practice range."
	_difficulty_row.visible = vs_ai
	_spectate_button.visible = vs_ai
	_refresh_difficulty()
	_refresh_detail()
	_reveal(selected)


## Scrolls the tile grid so `id`'s tile is in view (when a lane outgrows the grid).
func _reveal(id: String) -> void:
	if _grid_scroll == null or not _cards.has(id) or not _cards[id].is_visible_in_tree():
		return
	var card: Control = _cards[id]
	var top := card.global_position.y - _grid_scroll.global_position.y
	var scale_y := _grid_scroll.get_global_transform().get_scale().y
	top /= scale_y
	if top < 0:
		_grid_scroll.scroll_vertical += int(top)
	elif top + CARD_SIZE.y > GRID_RECT.size.y:
		_grid_scroll.scroll_vertical += int(top + CARD_SIZE.y - GRID_RECT.size.y)


## Keyboard: Left / Right step through the shown champions, Up / Down jump between lane rows (same
## position, clamped), Tab cycles the filter, Enter confirms.
func _picker_key(code: int) -> bool:
	if code == KEY_ENTER or code == KEY_KP_ENTER:
		_confirm()
		return true
	if code == KEY_TAB:
		_filter = _filters[posmod(_filters.find(_filter) + (-1 if Input.is_key_pressed(KEY_SHIFT) else 1), _filters.size())]
		_layout_sections()
		_refresh_picker()
		return true
	if _order.is_empty():
		return false
	var at := _order.find(selected)
	match code:
		KEY_RIGHT, KEY_LEFT:
			_hovered = ""
			var step := 1 if code == KEY_RIGHT else -1
			_pick(_order[posmod(at + step, _order.size())] if at >= 0 else _order[0])
			return true
		KEY_UP, KEY_DOWN:
			_hovered = ""
			var rows: Array = _lanes.filter(func(l): return _sections[l].visible).map(func(l): return _lane_ids(l))
			if at < 0:
				_pick(_order[0])
				return true
			var row_at := 0
			for r in rows.size():
				if rows[r].has(selected):
					row_at = r
			var index: int = rows[row_at].find(selected)
			if rows.size() == 1:
				_pick(_order[posmod(at + (1 if code == KEY_DOWN else -1), _order.size())])
				return true
			var target: Array = rows[posmod(row_at + (1 if code == KEY_DOWN else -1), rows.size())]
			_pick(target[mini(index, target.size() - 1)])
			return true
	return false


## EASY / NORMAL / HARD, right of BACK (VS AI only).
func _build_difficulty_row(panel: Control, panel_size: Vector2) -> void:
	var order: Array = Config.BOTS.DifficultyOrder
	var width := 84.0
	var gap := 6.0
	var total := order.size() * width + (order.size() - 1) * gap
	_difficulty_row = Control.new()
	_difficulty_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_difficulty_row.size = Vector2(total, 66)
	_difficulty_row.position = Vector2(LEFT_X + 120 + 40, panel_size.y - 22 - 66)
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


## An ability's icon (its colour and glyph, as on the HUD) with the bound key in a chip under it ("" = no chip).
class AbilityIcon extends Control:
	var definition: Dictionary = {}
	var key := ""

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if definition.is_empty():
			return
		var side := size.x
		var square := Rect2(Vector2.ZERO, Vector2(side, side))
		var color: Color = definition.get("Color", Color.GRAY)
		draw_style_box(UiKit.box(color, 6), square)
		var lower := UiKit.box(color * Color(0.62, 0.62, 0.7), 6)
		lower.corner_radius_top_left = 0
		lower.corner_radius_top_right = 0
		draw_style_box(lower, Rect2(Vector2(0, side * 0.5), Vector2(side, side * 0.5)))
		var font := UiKit.font("Black")
		var glyph: String = definition.get("IconText", str(definition.get("DisplayName", "?")).left(1))
		var fs := 20
		var ts := font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2((side - ts.x) / 2.0, side / 2.0 + (font.get_ascent(fs) - font.get_descent(fs)) / 2.0), glyph,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color8(20, 16, 34))
		if key == "":
			return
		var chip_font := UiKit.font("Bold")
		var ks := chip_font.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
		var w := maxf(22.0, ks.x + 10.0)
		var chip := Rect2(Vector2((side - w) / 2.0, size.y - 15.0), Vector2(w, 15.0))
		draw_style_box(UiKit.box(UiKit.PANEL, 4, UiKit.PANEL_STROKE, 1), chip)
		draw_string(chip_font, Vector2(chip.position.x + (w - ks.x) / 2.0, chip.position.y + 11.5), key, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, UiKit.SUBTEXT)


## A lane's symbol, drawn in its lane colour: Melee a sword, Ranged a crosshair, Healer a cross, Tank a
## shield, Support a four-point star (anything else a diamond).
class LaneIcon extends Control:
	var lane := ""

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		MainMenu.draw_lane_icon(self, lane, size / 2.0, minf(size.x, size.y) / 2.0, MainMenu.lane_color(lane))


## Draws a lane symbol centred at `c`, radius `r`.
static func draw_lane_icon(ci: CanvasItem, lane: String, c: Vector2, r: float, color: Color) -> void:
	var w := maxf(1.5, r * 0.22)
	match lane:
		"Melee":
			var tip := c + Vector2(r * 0.8, -r * 0.8)
			var pommel := c + Vector2(-r * 0.8, r * 0.8)
			ci.draw_line(pommel, tip, color, w * 1.3, true)
			var guard := c + Vector2(-r * 0.35, r * 0.35)
			ci.draw_line(guard + Vector2(-r * 0.35, -r * 0.35), guard + Vector2(r * 0.35, r * 0.35), color, w * 1.3, true)
		"Ranged":
			ci.draw_arc(c, r * 0.6, 0.0, TAU, 24, color, w, true)
			for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
				ci.draw_line(c + d * r * 0.35, c + d * r * 0.95, color, w, true)
		"Healer":
			ci.draw_rect(Rect2(c - Vector2(r * 0.22, r * 0.8), Vector2(r * 0.44, r * 1.6)), color)
			ci.draw_rect(Rect2(c - Vector2(r * 0.8, r * 0.22), Vector2(r * 1.6, r * 0.44)), color)
		"Tank":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.75, -r * 0.8), c + Vector2(r * 0.75, -r * 0.8),
				c + Vector2(r * 0.75, r * 0.05), c + Vector2(0, r * 0.9), c + Vector2(-r * 0.75, r * 0.05)]), color)
		"Support":
			var star := PackedVector2Array()
			for i in 8:
				var a := i * TAU / 8.0 - PI / 2.0
				star.append(c + Vector2(cos(a), sin(a)) * (r * 0.9 if i % 2 == 0 else r * 0.32))
			ci.draw_colored_polygon(star, color)
		_:
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r * 0.85), c + Vector2(r * 0.85, 0),
				c + Vector2(0, r * 0.85), c + Vector2(-r * 0.85, 0)]), color)


## A lane row's tag, left of its tiles: a lane-colour bar, the lane icon in a tinted disc and the lane name
## (the counts are on the filter tabs).
class LaneTag extends Control:
	var lane := ""

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var color := MainMenu.lane_color(lane)
		draw_style_box(UiKit.box(color, 2), Rect2(Vector2(0, 6), Vector2(4, size.y - 12)))
		var c := Vector2(48, 38)
		draw_circle(c, 22.0, Color(color, 0.16))
		draw_arc(c, 22.0, 0.0, TAU, 32, Color(color, 0.55), 2.0, true)
		MainMenu.draw_lane_icon(self, lane, c, 12.0, color)
		var font := UiKit.font("Black")
		var name_text := lane.to_upper()
		var fs := 13
		while fs > 9 and font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > size.x - 22:
			fs -= 1
		var ns := font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(48 - ns.x / 2.0, 86), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)


## One champion tile: a strong colour portrait (Trim to Body gradient) with the monogram in the Accent
## colour, the name under it and a thin lane-colour line along the bottom. `badge` draws only the portrait
## (the detail panel's).
class ChampionCard extends Button:
	var champion_id := ""
	var chosen := false
	var badge := false
	var _hover := 0.0:
		set(value):
			_hover = value
			queue_redraw()

	func _ready() -> void:
		focus_mode = Control.FOCUS_NONE
		var empty := StyleBoxEmpty.new()
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			add_theme_stylebox_override(state, empty)
		if badge:
			return
		mouse_entered.connect(func(): create_tween().tween_property(self, "_hover", 1.0, 0.12))
		mouse_exited.connect(func(): create_tween().tween_property(self, "_hover", 0.0, 0.12))

	func _draw() -> void:
		var champion := Defs.champion(champion_id)
		if champion.is_empty():
			return
		var look: Dictionary = champion.get("Appearance", {})
		var body: Color = look.get("Body", Color.DIM_GRAY)
		var trim: Color = look.get("Trim", body)
		var accent: Color = look.get("Accent", Color.WHITE)
		var tile_h := size.y if badge else size.y - 28.0
		if not badge:
			var back := UiKit.box(Color8(44, 36, 74) if chosen else UiKit.PANEL, 8,
				UiKit.ACCENT if chosen else UiKit.PANEL_STROKE.lerp(Color.WHITE, _hover * 0.6), 3 if chosen else 2)
			draw_style_box(back, Rect2(Vector2.ZERO, size))
		var inset := 0.0 if badge else 6.0
		var tile := Rect2(Vector2(inset, inset), Vector2(size.x - inset * 2.0, tile_h - inset))
		var steps := 8
		for i in steps:
			var r := Rect2(tile.position + Vector2(0, tile.size.y * i / steps), Vector2(tile.size.x, tile.size.y / steps + 0.5))
			draw_rect(r, trim.lerp(body, (i + 0.5) / steps).lightened(_hover * 0.08))
		draw_rect(tile, Color(accent, 0.9), false, 2.0)
		var monogram: String = look.get("Monogram", "?")
		var font := UiKit.font("Black")
		var fs := int(tile.size.y * 0.55)
		var ts := font.get_string_size(monogram, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var at := Vector2(tile.get_center().x - ts.x / 2.0, tile.get_center().y + (font.get_ascent(fs) - font.get_descent(fs)) / 2.0)
		draw_string_outline(font, at, monogram, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, Color(UiKit.INK, 0.8))
		draw_string(font, at, monogram, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, accent)
		if badge:
			return
		var name_text := str(champion.DisplayName).to_upper()
		var nfs := 13
		while nfs > 9 and font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, nfs).x > size.x - 10.0:
			nfs -= 1
		var ns := font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, nfs)
		draw_string(font, Vector2((size.x - ns.x) / 2.0, size.y - 10.0), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, nfs,
			UiKit.ACCENT if chosen else UiKit.TEXT)
		var lane_col := MainMenu.lane_color(str(champion.get("Lane", "")))
		draw_rect(Rect2(Vector2(14, size.y - 4.0), Vector2(size.x - 28, 2)), Color(lane_col, 0.85))
