class_name SpectateCtl
extends CanvasLayer
## Spectating, in two modes, driven by the MatchHud's MatchState:
##   "Death"  the local player is dead mid-match: the camera follows a living teammate (then enemies once
##            the whole team is down) until the next YouAre (respawn / round start) brings it home.
##   "Match"  a Spectate AI match (MatchState.Spectators has our peer): no body; the camera follows a
##            fighter, or roams free (F: WASD pan, mouse wheel zoom).
## Controls: LMB / E / Right arrow = next fighter, RMB / Q / Left arrow = previous, F = free camera (Match
## only), Tab = the scoreboard (Scoreboard's own key). A small SPECTATING banner at the bottom centre names
## the fighter followed and lists the controls; the ability bar hides meanwhile (Hud).

const FREE_SPEED := 60.0 # studs a second, at zoom 1

var client
var mode := "" # "", "Death" or "Match"
var target_cid := 0
var free_cam := false
var free_focus := Vector3.ZERO
var zoom := 1.0
var _banner: Panel
var _title: Label
var _name: Label
var _hint: Label


func _init(owner_client) -> void:
	client = owner_client
	name = "Spectate"
	layer = 2


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = UiKit.theme()
	add_child(root)
	var size := Vector2(560, 70)
	_banner = UiKit.panel(size)
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_banner.offset_left = -size.x / 2.0
	_banner.offset_right = size.x / 2.0
	_banner.offset_top = -size.y - 18
	_banner.offset_bottom = -18
	_banner.pivot_offset = Vector2(size.x / 2.0, size.y)
	root.add_child(_banner)
	_title = UiKit.label("SPECTATING", 12, "Black", UiKit.SUBTEXT)
	_title.position = Vector2(0, 8)
	_title.size = Vector2(size.x, 14)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_child(_title)
	_name = UiKit.label("", 20, "Black")
	_name.position = Vector2(0, 21)
	_name.size = Vector2(size.x, 26)
	_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_child(_name)
	_hint = UiKit.label("", 11, "Bold", UiKit.SUBTEXT)
	_hint.position = Vector2(0, 48)
	_hint.size = Vector2(size.x, 14)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_child(_hint)
	UiKit.auto_scale(_banner, 820)
	_banner.visible = false


func active() -> bool:
	return mode != ""


## The body the camera follows while spectating (null in free camera or when nobody is left).
func subject() -> Combatant:
	if mode == "" or free_cam:
		return null
	return client.world.get_combatant(target_cid) if target_cid != 0 else null


func reset() -> void:
	mode = ""
	target_cid = 0
	free_cam = false
	zoom = 1.0


func _state() -> Dictionary:
	return client.match_hud.state


func _is_spectator() -> bool:
	var state := _state()
	return not state.is_empty() and Array(state.get("Spectators", [])).has(Net.my_id())


## Living fighters to follow, in roster order. Death mode: living teammates, or enemies once none are left.
func candidates() -> Array:
	var list := []
	var me: Combatant = client.local_body()
	for p in _state().get("Participants", []):
		var c: Combatant = client.world.get_combatant(int(p.get("Cid", 0)))
		if c != null and c != me and not c.is_dead() and bool(p.get("Alive", true)):
			list.append(p)
	if mode == "Death" and me != null:
		var mates := list.filter(func(p): return p.TeamId == me.team)
		if not mates.is_empty():
			return mates
	return list


func _participant(cid: int) -> Dictionary:
	for p in _state().get("Participants", []):
		if int(p.get("Cid", 0)) == cid:
			return p
	return {}


func cycle(step: int) -> void:
	var list := candidates()
	if list.is_empty():
		target_cid = 0
		return
	var at := -1
	for i in list.size():
		if int(list[i].Cid) == target_cid:
			at = i
	target_cid = int(list[posmod(at + step, list.size())].Cid) if at >= 0 or step > 0 else int(list[list.size() - 1].Cid)
	free_cam = false


func _process(dt: float) -> void:
	var state := _state()
	var me: Combatant = client.local_body()
	var phase := str(state.get("Phase", ""))
	var want := ""
	if not state.is_empty() and _is_spectator():
		want = "Match"
	elif not state.is_empty() and me != null and me.is_dead() and phase in ["Fighting", "RoundEnd", "MatchEnd"]:
		want = "Death"
	if want != mode:
		reset()
		mode = want
	if mode == "":
		_banner.visible = false
		return
	# keep following someone alive (a fighter who falls hands the camera on)
	var valid := false
	for p in candidates():
		valid = valid or int(p.Cid) == target_cid
	if not valid:
		target_cid = 0
		cycle(1)
	if free_cam:
		free_focus += client.move_vector() * FREE_SPEED * zoom * dt
		var centre: Vector3 = Config.ARENA.Center
		free_focus.x = clampf(free_focus.x, centre.x - 120.0, centre.x + 120.0)
		free_focus.z = clampf(free_focus.z, centre.z - 120.0, centre.z + 120.0)
	_update_banner()


func _update_banner() -> void:
	_banner.visible = not client.match_hud.results_visible()
	var tab := Keybinds.label("Scoreboard")
	if free_cam:
		_title.text = "SPECTATING"
		_name.text = "FREE CAMERA"
		_name.add_theme_color_override("font_color", UiKit.ACCENT)
		_hint.text = "WASD  pan   ·   Wheel  zoom   ·   F / click  follow a fighter   ·   %s  scoreboard" % tab
		return
	var p := _participant(target_cid)
	var me: Combatant = client.local_body()
	var color := UiKit.TEXT
	if not p.is_empty():
		var mine: String = me.team if me != null else "A"
		color = HealthBars.ALLY_COLOR if p.TeamId == mine else HealthBars.ENEMY_COLOR
	var champion := Defs.champion(str(p.get("ChampionId", "")))
	_title.text = "YOU ARE DOWN  ·  SPECTATING" if mode == "Death" else "SPECTATING"
	_name.text = ("%s  ·  %s" % [str(p.get("Name", "")).to_upper(), str(champion.get("Lane", "")).to_upper()]) if not p.is_empty() else "NOBODY LEFT STANDING"
	_name.add_theme_color_override("font_color", color)
	_hint.text = ("Q / E  ·  ARROWS  ·  CLICK   switch fighter   ·   %s  scoreboard" % tab) if mode == "Death" \
		else ("Q / E  ·  ARROWS  ·  CLICK   switch   ·   F  free camera   ·   Wheel  zoom   ·   %s  scoreboard" % tab)


func _unhandled_input(event: InputEvent) -> void:
	if mode == "" or Keybinds.input_blocked:
		return
	var handled := false
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_E, KEY_RIGHT:
				cycle(1)
				handled = true
			KEY_Q, KEY_LEFT:
				cycle(-1)
				handled = true
			KEY_F:
				if mode == "Match":
					free_cam = not free_cam
					if free_cam:
						free_focus = client.camera.focus
					handled = true
	elif event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				cycle(1)
				handled = true
			MOUSE_BUTTON_RIGHT:
				cycle(-1)
				handled = true
			MOUSE_BUTTON_WHEEL_UP:
				zoom = clampf(zoom - 0.1, 0.5, 1.0)
				handled = true
			MOUSE_BUTTON_WHEEL_DOWN:
				zoom = clampf(zoom + 0.1, 0.5, 1.0) # 1.0: the default view, the furthest out (CameraCtl.view_scale)
				handled = true
	if handled:
		get_viewport().set_input_as_handled()
