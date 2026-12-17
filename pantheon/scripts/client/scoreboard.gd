class_name Scoreboard
extends CanvasLayer
## The hold-Tab scoreboard (Keybinds "Scoreboard", Tab by default): while the key is held, a centred panel
## lists every fighter (your team first, then the enemy) with three figures, the top value of each column
## highlighted:
##   DAMAGE      effective damage dealt to enemy champions (the centre orb is a small "orb" note below)
##   PROTECTION  health restored (no overheal) plus damage absorbed by shields this fighter granted
##   DISABLES    seconds of crowd control applied to enemies (stuns, roots, snares, slows, silences,
##               petrify, knockbacks and pulls), the number of applications below
## Round tabs (ROUND 1, ROUND 2, ... and TOTAL) pick the breakdown; it opens on the current round (TOTAL
## once the match is over). Click a tab, or while the key is held press 1-9 (0 = TOTAL), the arrow keys or
## the mouse wheel. Works mid-round, between rounds and over the results screen. In the practice range it
## shows the practising player's figures for the session (one SESSION tab).
## Fed by the server's MatchState / MatchStats (MatchService) and PracticeStats (TrainingService) events.

const ALLY := Color8(90, 170, 255)
const ENEMY := Color8(240, 80, 70)
const TOP := Color8(255, 205, 90) # the top value of a column
const WIDTH := 800.0
const PAD := 24.0
const ROW_HEIGHT := 48.0
const ROW_GAP := 4.0
## Column x positions (inside the panel) and widths: name, damage, protection, disables.
const COLUMNS := {"Damage": [318.0, 140.0], "Protection": [468.0, 160.0], "Disable": [638.0, 140.0]}
const PRACTICE_TIMEOUT := 2.5 # seconds without PracticeStats before the practice board is dropped

var client
## () -> bool: true while another screen owns the keyboard (the main menu, picker or settings).
var suppressed := Callable()
## Tests: keeps the board open without the key held.
var force_open := false

var data: Dictionary = {} # the latest MatchStats / MatchState / PracticeStats payload
var _practice_seen_at := 0.0
var _selected := -1 # a round index, or -1 for TOTAL / SESSION
var _dirty := true
var _root: Control
var _panel: Panel
var _content: Control


func _init(owner_client) -> void:
	client = owner_client
	name = "Scoreboard"
	layer = 4


func _ready() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UiKit.theme()
	add_child(_root)
	_panel = UiKit.panel(Vector2(WIDTH, 400), UiKit.PANEL, 1.0)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP # clicks on the board don't attack
	_root.add_child(_panel)
	UiKit.auto_scale(_panel, 820)
	visible = false


func on_event(kind: String, payload: Dictionary) -> void:
	match kind:
		"MatchState", "MatchStats":
			if payload.has("Participants"):
				var before := _round_count()
				data = payload
				if _round_count() != before:
					_selected = _default_selection()
				_dirty = true
		"PracticeStats":
			data = payload
			_practice_seen_at = Sched.clock()
			_dirty = true
		"MatchClosed":
			data = {}
			_dirty = true


func is_practice() -> bool:
	return str(data.get("Mode", "")) == "Practice"


func _round_count() -> int:
	var count := 0
	for p in data.get("Participants", []):
		count = maxi(count, p.get("Stats", {}).get("Rounds", []).size())
	return count


## The current round (or TOTAL once the match is over, and SESSION in practice).
func _default_selection() -> int:
	if is_practice() or str(data.get("Phase", "")) == "MatchEnd":
		return -1
	return maxi(_round_count() - 1, 0)


func _wanted() -> bool:
	if data.is_empty() or data.get("Participants", []).is_empty():
		return false
	if force_open:
		return true
	if suppressed.is_valid() and suppressed.call():
		return false
	return Keybinds.is_pressed("Scoreboard")


func _process(_dt: float) -> void:
	if is_practice() and Sched.clock() - _practice_seen_at > PRACTICE_TIMEOUT:
		data = {}
	var want := _wanted()
	if want and not visible:
		if not force_open:
			_selected = _default_selection()
		_dirty = true
	visible = want
	if visible and _dirty:
		_dirty = false
		_rebuild()


## Opens the board on a round (-1 = TOTAL) and keeps it open (tests and screenshots).
func show_round(index: int) -> void:
	force_open = true
	_selected = index
	_dirty = true


func select(index: int) -> void:
	var rounds := _round_count()
	_selected = -1 if index < 0 or index >= rounds or is_practice() else index
	_dirty = true


## The tab after (step 1) or before (step -1) the selected one, wrapping through TOTAL.
func _step(step: int) -> void:
	var order := range(_round_count())
	order.append(-1)
	var at := order.find(_selected)
	select(order[posmod(at + step, order.size())])


func _input(event: InputEvent) -> void:
	if not visible or is_practice():
		return
	if Keybinds.action_for_event(event) != "":
		return # a gameplay key keeps its job
	var handled := false
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode
		if code >= KEY_1 and code <= KEY_9:
			select(code - KEY_1)
			handled = true
		elif code == KEY_0:
			select(-1)
			handled = true
		elif code == KEY_RIGHT:
			_step(1)
			handled = true
		elif code == KEY_LEFT:
			_step(-1)
			handled = true
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_step(1)
			handled = true
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_step(-1)
			handled = true
	if handled:
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ building

func _my_team() -> String:
	for p in data.get("Participants", []):
		if not p.get("IsBot", false) and int(p.get("Peer", 0)) == Net.my_id():
			return p.TeamId
	return "A"


func _stats_of(p: Dictionary) -> Dictionary:
	var stats: Dictionary = p.get("Stats", {})
	if is_practice():
		return stats.get("Total", {})
	if _selected < 0:
		return stats.get("Total", {})
	var rounds: Array = stats.get("Rounds", [])
	return rounds[_selected] if _selected < rounds.size() else {}


func _rebuild() -> void:
	if _content != null:
		_content.queue_free()
	_content = Control.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_content)
	var mine := _my_team()
	var theirs := "B" if mine == "A" else "A"
	var participants: Array = data.get("Participants", [])
	var teams := [mine] if is_practice() else [mine, theirs]

	# header
	var title := UiKit.label("SCOREBOARD", 26, "Black")
	title.position = Vector2(PAD, 16)
	_content.add_child(title)
	var subtitle := UiKit.label(_subtitle(), 12, "Bold", UiKit.SUBTEXT)
	subtitle.position = Vector2(PAD, 50)
	_content.add_child(subtitle)
	_build_tabs()
	var y := 84.0

	# column headings
	var heading_y := y
	for key in COLUMNS:
		var column: Array = COLUMNS[key]
		var heading := UiKit.label({"Damage": "DAMAGE", "Protection": "PROTECTION", "Disable": "DISABLES"}[key], 12, "Black", UiKit.SUBTEXT)
		heading.position = Vector2(column[0], heading_y)
		heading.size = Vector2(column[1], 16)
		_content.add_child(heading)
	var caption := UiKit.label("Heal + shield absorbed", 9, "Regular", Color(UiKit.SUBTEXT, 0.8))
	caption.position = Vector2(COLUMNS.Protection[0], heading_y + 15)
	_content.add_child(caption)
	var caption2 := UiKit.label("Seconds of CC  ·  applied", 9, "Regular", Color(UiKit.SUBTEXT, 0.8))
	caption2.position = Vector2(COLUMNS.Disable[0], heading_y + 15)
	_content.add_child(caption2)
	var caption3 := UiKit.label("To enemy champions", 9, "Regular", Color(UiKit.SUBTEXT, 0.8))
	caption3.position = Vector2(COLUMNS.Damage[0], heading_y + 15)
	_content.add_child(caption3)
	y += 36.0

	# the top value per column (over everyone shown)
	var best := {"Damage": 0.0, "Protection": 0.0, "Disable": 0.0}
	for p in participants:
		if teams.has(p.TeamId):
			var stats := _stats_of(p)
			for key in best:
				best[key] = maxf(best[key], float(stats.get(key, 0.0)))

	for team in teams:
		var ally: bool = team == mine
		var team_color := ALLY if ally else ENEMY
		var bar := ColorRect.new()
		bar.color = team_color
		bar.position = Vector2(PAD, y + 3)
		bar.size = Vector2(4, 14)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_content.add_child(bar)
		var team_label := UiKit.label(("PRACTICE SESSION" if is_practice() else (MatchHud.team_name(team) if Array(data.get("Spectators", [])).has(Net.my_id()) else ("YOUR TEAM" if ally else "ENEMY TEAM"))), 13, "Black", team_color)
		team_label.position = Vector2(PAD + 12, y)
		_content.add_child(team_label)
		y += 24.0
		for p in participants:
			if p.TeamId == team:
				_build_row(p, y, team_color, best)
				y += ROW_HEIGHT + ROW_GAP
		y += 10.0

	var hint_text := "Damage, healing and shield absorption in HP  ·  disables in seconds of crowd control applied"
	if not is_practice():
		hint_text = "Click a tab, or hold %s and press 1-9 / 0 (total), the arrow keys or the wheel" % Keybinds.label("Scoreboard")
	var hint := UiKit.label(hint_text, 11, "Regular", UiKit.SUBTEXT)
	hint.position = Vector2(PAD, y)
	hint.size = Vector2(WIDTH - PAD * 2, 16)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_content.add_child(hint)
	y += 30.0

	var size := Vector2(WIDTH, y)
	_panel.size = size
	_panel.offset_left = -size.x / 2.0
	_panel.offset_right = size.x / 2.0
	_panel.offset_top = -size.y / 2.0
	_panel.offset_bottom = size.y / 2.0
	_panel.pivot_offset = size / 2.0


func _subtitle() -> String:
	if is_practice():
		return "PRACTICE RANGE  ·  THIS SESSION"
	var round_number := int(data.get("Round", 1))
	match str(data.get("Phase", "")):
		"PreRound":
			return "VS AI  ·  ROUND %d STARTING" % round_number
		"Fighting":
			return "VS AI  ·  ROUND %d IN PROGRESS" % round_number
		"RoundEnd":
			return "VS AI  ·  ROUND %d OVER" % round_number
		"MatchEnd":
			return "VS AI  ·  MATCH OVER"
	return "VS AI"


func _build_tabs() -> void:
	var labels := []
	if is_practice():
		labels.append(["SESSION", -1])
	else:
		for i in _round_count():
			labels.append(["ROUND %d" % (i + 1), i])
		labels.append(["TOTAL", -1])
	var x := WIDTH - PAD
	for i in range(labels.size() - 1, -1, -1):
		var entry: Array = labels[i]
		var width := 92.0 if entry[1] >= 0 else 78.0
		x -= width
		var chosen: bool = entry[1] == _selected or is_practice()
		var tab := UiKit.button(entry[0], Vector2(width, 32), 13, UiKit.ACCENT if chosen else UiKit.PANEL_LIGHT, UiKit.INK if chosen else UiKit.TEXT)
		tab.position = Vector2(x, 22)
		var index: int = entry[1]
		tab.pressed.connect(func(): select(index))
		_content.add_child(tab)
		x -= 6.0


func _build_row(p: Dictionary, y: float, team_color: Color, best: Dictionary) -> void:
	var stats := _stats_of(p)
	var you: bool = not p.get("IsBot", false) and int(p.get("Peer", 0)) == Net.my_id()
	var row := Panel.new()
	row.position = Vector2(PAD, y)
	row.size = Vector2(WIDTH - PAD * 2, ROW_HEIGHT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_stylebox_override("panel", UiKit.box(UiKit.PANEL_LIGHT, 8, team_color if you else Color.TRANSPARENT, 2 if you else 0))
	_content.add_child(row)
	var medallion := Medallion.new()
	medallion.champion_id = str(p.get("ChampionId", ""))
	medallion.color = team_color
	medallion.alive = bool(p.get("Alive", true)) or str(data.get("Phase", "")) != "Fighting"
	medallion.position = Vector2(PAD + 8, y + 7)
	medallion.size = Vector2(34, 34)
	medallion.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(medallion)
	var champion := Defs.champion(str(p.get("ChampionId", "")))
	var champion_name := str(champion.get("DisplayName", p.get("ChampionId", "")))
	var who := "You" if you else ("AI" if p.get("IsBot", false) else str(p.get("Name", "")))
	var name_label := UiKit.label(champion_name, 16, "Black", UiKit.TEXT)
	name_label.position = Vector2(PAD + 52, y + 6)
	_content.add_child(name_label)
	var sub := UiKit.label("%s  ·  %s" % [who.to_upper(), str(champion.get("Lane", "")).to_upper()], 10, "Bold", team_color if you else UiKit.SUBTEXT)
	sub.position = Vector2(PAD + 52, y + 27)
	_content.add_child(sub)

	var damage := float(stats.get("Damage", 0.0))
	var objective := float(stats.get("Objective", 0.0))
	_cell("Damage", y, _number(damage), ("orb %s" % _number(objective)) if objective > 0.0 else "", damage, best.Damage)
	var healing := float(stats.get("Healing", 0.0))
	var shielding := float(stats.get("Shielding", 0.0))
	var protection := float(stats.get("Protection", healing + shielding))
	_cell("Protection", y, _number(protection), "heal %s  ·  shield %s" % [_number(healing), _number(shielding)] if protection > 0.0 else "", protection, best.Protection)
	var disable := float(stats.get("Disable", 0.0))
	var count := int(stats.get("Disables", 0))
	_cell("Disable", y, "%.1fs" % disable, ("%d applied" % count) if count > 0 else "", disable, best.Disable)


## One figure: a big value, a small note under it; the column's top value (above zero) is gold, boxed.
func _cell(key: String, y: float, text: String, note: String, value: float, top: float) -> void:
	var column: Array = COLUMNS[key]
	var leader := value > 0.0 and value >= top - 0.001
	if leader:
		var glow := Panel.new()
		glow.position = Vector2(column[0] - 8, y + 4)
		glow.size = Vector2(column[1] - 4, ROW_HEIGHT - 8)
		glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		glow.add_theme_stylebox_override("panel", UiKit.box(Color(TOP, 0.12), 6, Color(TOP, 0.85), 1))
		_content.add_child(glow)
	var color := TOP if leader else (UiKit.TEXT if value > 0.0 else Color(UiKit.SUBTEXT, 0.6))
	var big := UiKit.label(text, 18, "Black", color)
	big.position = Vector2(column[0], y + (5 if note != "" else 12))
	_content.add_child(big)
	if note != "":
		var small := UiKit.label(note, 10, "Medium", Color(TOP, 0.85) if leader else UiKit.SUBTEXT)
		small.position = Vector2(column[0], y + 28)
		_content.add_child(small)


static func _number(value: float) -> String:
	var whole := int(roundf(value))
	if whole < 1000:
		return str(whole)
	return "%d,%03d" % [whole / 1000, whole % 1000]


## A champion's monogram medallion in the team colour (as on the score bar), dimmed while fallen.
class Medallion extends Control:
	var champion_id := ""
	var color := Color.WHITE
	var alive := true

	func _draw() -> void:
		var champion := Defs.champion(champion_id)
		var look: Dictionary = champion.get("Appearance", {})
		var accent: Color = look.get("Accent", Color.WHITE)
		var alpha := 1.0 if alive else 0.4
		var radius := size.y / 2.0 - 1.0
		var centre := size / 2.0
		draw_circle(centre, radius, Color(look.get("Trim", UiKit.PANEL_LIGHT), alpha))
		draw_arc(centre, radius, 0.0, TAU, 32, Color(color, alpha), 2.5, true)
		var font := UiKit.font("Black")
		var monogram: String = look.get("Monogram", champion_id.left(1) if champion_id != "" else "?")
		var fs := 17
		var text_size := font.get_string_size(monogram, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, centre + Vector2(-text_size.x / 2.0, font.get_ascent(fs) - text_size.y / 2.0), monogram,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(accent, alpha))
