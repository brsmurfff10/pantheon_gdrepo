class_name MainMenu
extends CanvasLayer
## Main menu (port of MainMenuController's role): pick a champion, then PRACTICE (offline, against the
## dummies), HOST (practice others can join) or JOIN an address. Matchmaking and matches come later.

signal practice_pressed(champion_id: String)
signal host_pressed(champion_id: String)
signal join_pressed(champion_id: String, address: String)

var selected := Config.COMBAT.DefaultChampion
var _buttons: Dictionary = {}
var _detail: Label
var _address: LineEdit
var _status: Label


func _ready() -> void:
	layer = 3
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var shade := ColorRect.new()
	shade.color = Color(0.03, 0.04, 0.07, 0.55)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(shade)

	var column := VBoxContainer.new()
	column.set_anchors_preset(Control.PRESET_CENTER)
	column.grow_horizontal = Control.GROW_DIRECTION_BOTH
	column.grow_vertical = Control.GROW_DIRECTION_BOTH
	column.add_theme_constant_override("separation", 14)
	column.custom_minimum_size = Vector2(760, 0)
	root.add_child(column)

	var title := Label.new()
	title.text = "PANTHEON"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 72)
	title.add_theme_color_override("font_color", Color8(255, 222, 140))
	column.add_child(title)
	var subtitle := Label.new()
	subtitle.text = "CHOOSE YOUR CHAMPION"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.modulate = Color(1, 1, 1, 0.7)
	column.add_child(subtitle)

	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(grid)
	for id in Defs.playable_champions():
		var champion := Defs.champion(id)
		var look: Dictionary = champion.get("Appearance", {})
		var button := Button.new()
		button.custom_minimum_size = Vector2(140, 74)
		button.text = "%s\n%s" % [champion.DisplayName, champion.Role]
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(look.get("Body", Color.DIM_GRAY), 0.9)
		style.set_corner_radius_all(8)
		style.set_border_width_all(3)
		style.border_color = Color(look.get("Accent", Color.WHITE), 0.35)
		button.add_theme_stylebox_override("normal", style)
		var pressed_style := style.duplicate()
		pressed_style.border_color = look.get("Accent", Color.WHITE)
		button.add_theme_stylebox_override("pressed", pressed_style)
		button.add_theme_stylebox_override("hover", pressed_style)
		button.pressed.connect(func(): _select(id))
		grid.add_child(button)
		_buttons[id] = button

	_detail = Label.new()
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.custom_minimum_size = Vector2(760, 120)
	_detail.add_theme_font_size_override("font_size", 13)
	column.add_child(_detail)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 12)
	column.add_child(actions)
	var practice := _action_button("PRACTICE", Color8(255, 200, 90))
	practice.pressed.connect(func(): practice_pressed.emit(selected))
	actions.add_child(practice)
	var host := _action_button("HOST", Color8(140, 200, 255))
	host.pressed.connect(func(): host_pressed.emit(selected))
	actions.add_child(host)
	_address = LineEdit.new()
	_address.placeholder_text = "address to join"
	_address.text = "127.0.0.1"
	_address.custom_minimum_size = Vector2(160, 44)
	actions.add_child(_address)
	var join := _action_button("JOIN", Color8(140, 200, 255))
	join.pressed.connect(func(): join_pressed.emit(selected, _address.text))
	actions.add_child(join)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.modulate = Color(1, 0.8, 0.6)
	column.add_child(_status)
	_select(selected)


func _action_button(text: String, color: Color) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(150, 44)
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_color_override("font_color", color)
	return button


func _select(id: String) -> void:
	selected = id
	for other in _buttons:
		_buttons[other].button_pressed = other == id
	var champion := Defs.champion(id)
	var lines := ["%s — %s   (%d HP, speed %s)" % [champion.DisplayName, champion.Role, champion.MaxHealth, champion.MoveSpeed]]
	for slot in CombatTypes.SLOTS:
		var ability := Defs.ability(champion.Abilities[slot])
		lines.append("%s  %s: %s" % [Hud.KEY_LABELS[slot], ability.DisplayName, ability.get("Description", "")])
	_detail.text = "\n".join(lines)


func set_status(text: String) -> void:
	_status.text = text
