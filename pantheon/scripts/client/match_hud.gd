class_name MatchHud
extends CanvasLayer
## The VS AI match overlay (port of MatchHudController, in a minimal form): a score bar at the top centre
## (your team's round wins, ROUND n and the AI difficulty, the enemy's wins, and each side's champions,
## crossed out when they fall; between the rosters the round clock and each side's centre orbs claimed),
## announcements for the orb and the storm, an IN THE STORM warning, a LEAVE button, the centre banners (ROUND n with the pre-round
## countdown, FIGHT!, ROUND WON / ROUND LOST) and the results screen (VICTORY / DEFEAT, the score, every
## fighter's knockouts and match totals of damage, protection and disables (the Scoreboard's figures;
## hold Tab for the per-round breakdown), PLAY AGAIN and MAIN MENU). Driven only by the server's MatchState
## events; "your team" is the one with your peer in it. Allies are blue and enemies red, as on the
## overhead bars. The clock (no round limit, as in Roblox) counts down to the storm, then to it fully
## closing (green), then reads STORM.

signal leave_requested
signal rematch_requested

const ALLY := Color8(90, 170, 255)
const ENEMY := Color8(240, 80, 70)
const BAR_SIZE := Vector2(460, 92)
const ORB_COLOR := Color8(190, 150, 255)
const STORM_COLOR := Color8(120, 235, 130)

var client
var state: Dictionary = {}
var _root: Control
var _bar: Panel
var _round_label: Label
var _sub_label: Label
var _pips: Dictionary = {} # "Mine" / "Theirs" -> Control
var _roster: Dictionary = {} # "Mine" / "Theirs" -> Control
var _orbs: Dictionary = {} # "Mine" / "Theirs" -> OrbBadge
var _timer_label: Label
var _timer_caption: Label
var _announce: Label
var _announce_sub: Label
var _announce_until := 0.0
var _warning: Label
var _banner: Label
var _banner_sub: Label
var _results: Control
var _results_title: Label
var _results_score: Label
var _results_table: VBoxContainer
var _results_timer: Label
var _last_phase := ""
var _fight_until := 0.0
var _again: Button


func _init(owner_client) -> void:
	client = owner_client
	name = "MatchHud"
	layer = 2


func _ready() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UiKit.theme()
	add_child(_root)
	_build_bar()
	_build_banner()
	_build_results()
	visible = false


## Whether the results screen is up (it takes the mouse; gameplay ignores input meanwhile).
func results_visible() -> bool:
	return visible and _results.visible


func reset() -> void:
	state = {}
	_last_phase = ""
	_announce_until = 0.0
	visible = false


# ------------------------------------------------------------------ building

func _build_bar() -> void:
	_bar = UiKit.panel(BAR_SIZE)
	_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_bar.offset_left = -BAR_SIZE.x / 2.0
	_bar.offset_right = BAR_SIZE.x / 2.0
	_bar.offset_top = 14
	_bar.offset_bottom = 14 + BAR_SIZE.y
	_bar.pivot_offset = Vector2(BAR_SIZE.x / 2.0, 0)
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_bar)
	_round_label = UiKit.label("ROUND 1", 22, "Black", UiKit.ACCENT)
	_round_label.position = Vector2(0, 8)
	_round_label.size = Vector2(BAR_SIZE.x, 28)
	_round_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar.add_child(_round_label)
	_sub_label = UiKit.label("VS AI  ·  NORMAL", 11, "Bold", UiKit.SUBTEXT)
	_sub_label.position = Vector2(0, 36)
	_sub_label.size = Vector2(BAR_SIZE.x, 14)
	_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar.add_child(_sub_label)
	for side in ["Mine", "Theirs"]:
		var pips := PipRow.new()
		pips.color = ALLY if side == "Mine" else ENEMY
		pips.right_to_left = side == "Mine"
		pips.size = Vector2(130, 18)
		pips.position = Vector2(18, 14) if side == "Mine" else Vector2(BAR_SIZE.x - 18 - 130, 14)
		_bar.add_child(pips)
		_pips[side] = pips
		var roster := RosterRow.new()
		roster.color = ALLY if side == "Mine" else ENEMY
		roster.size = Vector2(130, 34)
		roster.position = Vector2(18, 44) if side == "Mine" else Vector2(BAR_SIZE.x - 18 - 130, 44)
		_bar.add_child(roster)
		_roster[side] = roster
		var orbs := OrbBadge.new()
		orbs.color = ALLY if side == "Mine" else ENEMY
		orbs.size = Vector2(44, 24)
		orbs.position = Vector2(152, 50) if side == "Mine" else Vector2(BAR_SIZE.x - 152 - 44, 50)
		orbs.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bar.add_child(orbs)
		_orbs[side] = orbs
	# the round clock between the orb counts: to the storm, then to it fully closing
	_timer_label = UiKit.label("", 22, "Black", UiKit.TEXT)
	_timer_label.position = Vector2(BAR_SIZE.x / 2.0 - 32, 50)
	_timer_label.size = Vector2(64, 26)
	_timer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar.add_child(_timer_label)
	_timer_caption = UiKit.label("", 9, "Bold", UiKit.SUBTEXT)
	_timer_caption.position = Vector2(BAR_SIZE.x / 2.0 - 50, 76)
	_timer_caption.size = Vector2(100, 12)
	_timer_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar.add_child(_timer_caption)
	UiKit.auto_scale(_bar, 820)

	var leave := UiKit.button("LEAVE", Vector2(90, 34), 14, UiKit.PANEL_LIGHT, UiKit.TEXT)
	leave.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	leave.offset_left = -20 - 90
	leave.offset_right = -20
	leave.offset_top = 16
	leave.offset_bottom = 16 + 34
	leave.pressed.connect(func(): leave_requested.emit())
	_root.add_child(leave)


func _build_banner() -> void:
	_banner = UiKit.label("", 64, "Black", UiKit.TEXT)
	# high in the top third, clear of the fighters round the screen centre
	_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner.offset_left = -500
	_banner.offset_right = 500
	_banner.offset_top = 128
	_banner.offset_bottom = 208
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_theme_constant_override("outline_size", 10)
	_banner.add_theme_color_override("font_outline_color", UiKit.INK)
	_root.add_child(_banner)
	_banner_sub = UiKit.label("", 30, "Black", UiKit.TEXT)
	_banner_sub.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner_sub.offset_left = -500
	_banner_sub.offset_right = 500
	_banner_sub.offset_top = 206
	_banner_sub.offset_bottom = 250
	_banner_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner_sub.add_theme_constant_override("outline_size", 6)
	_banner_sub.add_theme_color_override("font_outline_color", UiKit.INK)
	_root.add_child(_banner_sub)
	# orb / storm announcements, just under the score bar
	_announce = UiKit.label("", 24, "Black", ORB_COLOR)
	_announce.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_announce.offset_left = -500
	_announce.offset_right = 500
	_announce.offset_top = 116
	_announce.offset_bottom = 146
	_announce.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_announce.add_theme_constant_override("outline_size", 7)
	_announce.add_theme_color_override("font_outline_color", UiKit.INK)
	_root.add_child(_announce)
	_announce_sub = UiKit.label("", 14, "Bold", UiKit.TEXT)
	_announce_sub.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_announce_sub.offset_left = -500
	_announce_sub.offset_right = 500
	_announce_sub.offset_top = 146
	_announce_sub.offset_bottom = 166
	_announce_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_announce_sub.add_theme_constant_override("outline_size", 5)
	_announce_sub.add_theme_color_override("font_outline_color", UiKit.INK)
	_root.add_child(_announce_sub)
	# standing in the storm
	_warning = UiKit.label("IN THE STORM  ·  -%d HP AND -%d MAX HP A SECOND  ·  GET TO THE CIRCLE" % [int(Config.ARENA_EVENTS.StormDamage), int(Config.ARENA_EVENTS.StormMaxHealthLoss)], 20, "Black", STORM_COLOR)
	_warning.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_warning.offset_left = -500
	_warning.offset_right = 500
	_warning.offset_top = -190
	_warning.offset_bottom = -162
	_warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warning.add_theme_constant_override("outline_size", 7)
	_warning.add_theme_color_override("font_outline_color", UiKit.INK)
	_warning.visible = false
	_root.add_child(_warning)


func _build_results() -> void:
	_results = Control.new()
	_results.set_anchors_preset(Control.PRESET_FULL_RECT)
	_results.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_results)
	var shade := ColorRect.new()
	shade.color = Color(Color8(6, 5, 12), 0.6)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_results.add_child(shade)
	var size := Vector2(700, 470)
	var panel := UiKit.panel(size)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -size.x / 2.0
	panel.offset_right = size.x / 2.0
	panel.offset_top = -size.y / 2.0
	panel.offset_bottom = size.y / 2.0
	panel.pivot_offset = size / 2.0
	_results.add_child(panel)
	_results_title = UiKit.label("VICTORY", 56, "Black", UiKit.GOOD)
	_results_title.position = Vector2(0, 14)
	_results_title.size = Vector2(size.x, 70)
	_results_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(_results_title)
	_results_score = UiKit.label("3 - 1", 22, "Bold", UiKit.TEXT)
	_results_score.position = Vector2(0, 84)
	_results_score.size = Vector2(size.x, 28)
	_results_score.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(_results_score)
	_results_table = VBoxContainer.new()
	_results_table.position = Vector2(30, 124)
	_results_table.size = Vector2(size.x - 60, 250)
	_results_table.add_theme_constant_override("separation", 4)
	_results_table.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(_results_table)
	_results_timer = UiKit.label("", 12, "Regular", UiKit.SUBTEXT)
	_results_timer.position = Vector2(0, size.y - 92)
	_results_timer.size = Vector2(size.x, 16)
	_results_timer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(_results_timer)
	var menu := UiKit.button("MAIN MENU", Vector2(180, 48), 18, UiKit.PANEL_LIGHT, UiKit.TEXT)
	menu.position = Vector2(30, size.y - 20 - 48)
	menu.pressed.connect(func(): leave_requested.emit())
	panel.add_child(menu)
	var again := UiKit.button("PLAY AGAIN", Vector2(220, 48), 20)
	_again = again
	again.position = Vector2(size.x - 30 - 220, size.y - 20 - 48)
	again.pressed.connect(func(): rematch_requested.emit())
	panel.add_child(again)
	UiKit.auto_scale(panel, 820)
	_results.visible = false


# ------------------------------------------------------------------ state

func on_event(kind: String, data: Dictionary) -> void:
	if kind == "MatchState":
		state = data
		visible = true
		_apply_state()
	elif kind == "MatchClosed":
		reset()
	elif kind == "ArenaEvent" and not state.is_empty():
		_on_arena_event(data)


func _on_arena_event(data: Dictionary) -> void:
	var settings: Dictionary = Config.ARENA_EVENTS
	match str(data.get("Kind", "")):
		"OrbSpawned":
			_announce_now("THE ARCANE ORB HAS APPEARED", "Destroy it: +%d HP and +%d max HP for your team" % [int(settings.OrbHeal), int(settings.OrbMaxHealth)], ORB_COLOR)
		"OrbDestroyed":
			var team := str(data.get("TeamId", ""))
			if team == _my_team():
				_announce_now("YOUR TEAM CLAIMED THE ORB", "+%d HP  ·  +%d max HP" % [int(settings.OrbHeal), int(settings.OrbMaxHealth)], UiKit.GOOD)
			elif team != "":
				_announce_now("THE ENEMY CLAIMED THE ORB", "They gain health and max health", UiKit.BAD)
		"StormClosing":
			_announce_now("THE STORM IS CLOSING IN", "Stay inside the circle", STORM_COLOR)


func _announce_now(title: String, subtitle: String, color: Color) -> void:
	_announce.text = title
	_announce.add_theme_color_override("font_color", color)
	_announce_sub.text = subtitle
	_announce_until = Sched.clock() + 3.6


## Whether we watch this match without a body (Spectate AI): team A shows blue, team B red.
func spectating() -> bool:
	return Array(state.get("Spectators", [])).has(Net.my_id())


static func team_name(team: String) -> String:
	return "BLUE TEAM" if team == "A" else "RED TEAM"


func _my_team() -> String:
	for p in state.get("Participants", []):
		if not p.IsBot and int(p.Peer) == Net.my_id():
			return p.TeamId
	var body: Combatant = client.local_body()
	return body.team if body != null else "A"


func _apply_state() -> void:
	var mine := _my_team()
	var theirs := "B" if mine == "A" else "A"
	var score: Dictionary = state.get("Score", {})
	var to_win := int(state.get("RoundsToWin", 3))
	_round_label.text = "ROUND %d" % int(state.get("Round", 1))
	_sub_label.text = "%s  ·  %s  ·  FIRST TO %d" % ["SPECTATE" if spectating() else "VS AI", str(state.get("Difficulty", "")).to_upper(), to_win]
	for side in ["Mine", "Theirs"]:
		var team := mine if side == "Mine" else theirs
		var pips: PipRow = _pips[side]
		pips.total = to_win
		pips.filled = int(score.get(team, 0))
		pips.queue_redraw()
		var roster: RosterRow = _roster[side]
		roster.entries = state.get("Participants", []).filter(func(p): return p.TeamId == team)
		roster.queue_redraw()
		var orbs: OrbBadge = _orbs[side]
		orbs.count = int(state.get("Orbs", {}).get(team, 0))
		orbs.queue_redraw()
	var phase: String = state.get("Phase", "")
	if phase == "Fighting" and _last_phase == "PreRound":
		_fight_until = Sched.clock() + 1.0
	_last_phase = phase
	_results.visible = phase == "MatchEnd"
	if _results.visible:
		_fill_results(mine)


func _fill_results(mine: String) -> void:
	var won: bool = state.get("Winner", "") == mine
	_results_title.text = "VICTORY" if won else "DEFEAT"
	_results_title.add_theme_color_override("font_color", UiKit.GOOD if won else UiKit.BAD)
	_again.text = "WATCH AGAIN" if spectating() else "PLAY AGAIN"
	if spectating():
		var winner := str(state.get("Winner", ""))
		_results_title.text = "%s WINS" % team_name(winner) if winner != "" else "DRAW"
		_results_title.add_theme_color_override("font_color", ALLY if winner == "A" else (ENEMY if winner == "B" else UiKit.TEXT))
	var score: Dictionary = state.get("Score", {})
	var theirs := "B" if mine == "A" else "A"
	_results_score.text = "%d  –  %d" % [int(score.get(mine, 0)), int(score.get(theirs, 0))]
	for child in _results_table.get_children():
		child.queue_free()
	_results_table.add_child(_result_row("", "CHAMPION", "KO", "DAMAGE", "PROTECTION", "DISABLES", UiKit.SUBTEXT, true))
	for team in [mine, theirs]:
		for p in state.get("Participants", []):
			if p.TeamId == team:
				var who: String = "You" if not p.IsBot and int(p.Peer) == Net.my_id() else ("AI" if p.IsBot else str(p.Name))
				var total: Dictionary = p.get("Stats", {}).get("Total", {})
				_results_table.add_child(_result_row(who, str(Defs.champion(p.ChampionId).get("DisplayName", p.ChampionId)),
					str(int(p.Kills)), str(int(total.get("Damage", p.Damage))), str(int(total.get("Protection", 0))),
					"%.1fs" % float(total.get("Disable", 0.0)), ALLY if team == mine else ENEMY, false))
	_results_table.add_child(_result_row("", "Match totals  ·  hold %s for each round" % Keybinds.label("Scoreboard"), "", "", "", "", UiKit.SUBTEXT, true))


func _result_row(who: String, champion: String, kills: String, damage: String, protection: String, disables: String, color: Color, header: bool) -> Control:
	var row := Control.new()
	row.custom_minimum_size = Vector2(640, 30 if not header else 20)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var size := 12 if header else 16
	var weight := "Bold" if header else "Black"
	var ink := UiKit.TEXT if not header else color
	var columns := [[who, 0.0, 60.0, color], [champion, 64.0, 300.0, ink], [kills, 250.0, 50.0, ink],
		[damage, 310.0, 110.0, ink], [protection, 420.0, 110.0, ink], [disables, 530.0, 110.0, ink]]
	for column in columns:
		var l := UiKit.label(column[0], size, weight, column[3])
		l.position = Vector2(column[1], 0)
		l.size = Vector2(column[2], row.custom_minimum_size.y)
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(l)
	return row


func _process(_dt: float) -> void:
	if not visible or state.is_empty():
		return
	var phase: String = state.get("Phase", "")
	var left := maxf(float(state.get("EndsAt", 0.0)) - Net.now(), 0.0)
	var mine := _my_team()
	_banner.visible = true
	_banner_sub.visible = true
	_banner.add_theme_color_override("font_color", UiKit.TEXT)
	match phase:
		"PreRound":
			_banner.text = "ROUND %d" % int(state.get("Round", 1))
			_banner_sub.text = "%d" % ceili(left) if left > 0.05 else ""
		"Fighting":
			_banner.text = "FIGHT!" if Sched.clock() < _fight_until else ""
			_banner.add_theme_color_override("font_color", UiKit.WARNING)
			_banner_sub.text = ""
		"RoundEnd":
			var winner: String = state.get("LastRoundWinner", "")
			if winner == "Draw" or winner == "":
				_banner.text = "DRAW"
			else:
				_banner.text = "ROUND WON" if winner == mine else "ROUND LOST"
				_banner.add_theme_color_override("font_color", UiKit.GOOD if winner == mine else UiKit.BAD)
				if spectating():
					_banner.text = "%s TAKES THE ROUND" % team_name(winner)
					_banner.add_theme_color_override("font_color", ALLY if winner == "A" else ENEMY)
			var score: Dictionary = state.get("Score", {})
			_banner_sub.text = "%d  –  %d" % [int(score.get(mine, 0)), int(score.get("B" if mine == "A" else "A", 0))]
		_:
			_banner.text = ""
			_banner_sub.text = ""
	if phase == "MatchEnd":
		_banner.visible = false
		_banner_sub.visible = false
		_results_timer.text = "Back to the menu in %ds" % ceili(left)
	_update_clock(phase)
	# announcements fade out over their last half second
	var shown := _announce_until - Sched.clock()
	_announce.visible = shown > 0.0 and phase == "Fighting"
	_announce_sub.visible = _announce.visible
	_announce.modulate.a = clampf(shown / 0.5, 0.0, 1.0)
	_announce_sub.modulate.a = _announce.modulate.a
	var body: Combatant = client.local_body()
	var storm: Dictionary = state.get("Storm", {})
	_warning.visible = phase == "Fighting" and body != null and not body.is_dead() and ArenaStorm.is_outside(storm, body.global_position, Net.now())
	if _warning.visible:
		_warning.modulate.a = 0.75 + 0.25 * sin(Sched.clock() * 8.0)


## The round clock: no round limit, so it counts down to the storm, then to it fully closing, then STORM.
func _update_clock(phase: String) -> void:
	var storm: Dictionary = state.get("Storm", {})
	var t := Net.now()
	var caption := ""
	var text := ""
	var color := UiKit.TEXT
	if phase == "PreRound":
		text = _clock_text(float(Config.ARENA_EVENTS.StormStartTime))
		caption = "STORM IN"
	elif phase == "Fighting":
		match ArenaStorm.phase(storm, t):
			"Waiting":
				var left := float(storm.StartsAt) - t
				text = _clock_text(left)
				caption = "STORM IN"
				color = UiKit.WARNING if left <= 15.0 else UiKit.TEXT
			"Closing":
				text = _clock_text(float(storm.ClosedAt) - t)
				caption = "STORM CLOSING"
				color = STORM_COLOR
			"Closed":
				text = "STORM"
				caption = "LAST STAND"
				color = UiKit.BAD
			_:
				text = "--:--"
	_timer_label.text = text
	_timer_label.add_theme_color_override("font_color", color)
	_timer_label.add_theme_font_size_override("font_size", 16 if text == "STORM" else 22)
	_timer_caption.text = caption


static func _clock_text(seconds: float) -> String:
	var s := maxi(ceili(seconds), 0)
	return "%d:%02d" % [s / 60, s % 60]


## Round wins as a row of diamonds (filled for each win), growing away from the centre.
class PipRow extends Control:
	var total := 3
	var filled := 0
	var color := Color.WHITE
	var right_to_left := false

	func _draw() -> void:
		var step := 26.0
		for i in total:
			var x := size.x - 10.0 - i * step if right_to_left else 10.0 + i * step
			var c := Vector2(x, size.y / 2.0)
			var r := 8.0
			var points := PackedVector2Array([c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)])
			if i < filled:
				draw_colored_polygon(points, color)
			else:
				draw_colored_polygon(points, Color(UiKit.PANEL_LIGHT, 1.0))
			points.append(points[0])
			draw_polyline(points, color.darkened(0.2), 2.0, true)


## A side's centre orbs claimed this match: a small violet orb diamond and the count in the team colour.
class OrbBadge extends Control:
	var count := 0
	var color := Color.WHITE

	func _draw() -> void:
		var c := Vector2(9.0, size.y / 2.0)
		var r := 7.0
		var points := PackedVector2Array([c + Vector2(0, -r * 1.25), c + Vector2(r, 0), c + Vector2(0, r * 1.25), c + Vector2(-r, 0)])
		var lit: bool = count > 0
		draw_colored_polygon(points, Color(MatchHud.ORB_COLOR, 1.0 if lit else 0.3))
		points.append(points[0])
		draw_polyline(points, Color(UiKit.INK, 0.9), 1.5, true)
		var font := UiKit.font("Black")
		var fs := 16
		draw_string(font, Vector2(21.0, size.y / 2.0 + font.get_ascent(fs) * 0.5 - 2.0), str(count), HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			color if lit else Color(UiKit.SUBTEXT, 0.8))


## A team's champions as monogram medallions in the team colour; a fallen one is dimmed and crossed out.
class RosterRow extends Control:
	var entries: Array = []
	var color := Color.WHITE

	func _draw() -> void:
		var font := UiKit.font("Black")
		var radius := 15.0
		var step := 40.0
		for i in entries.size():
			var p: Dictionary = entries[i]
			var champion := Defs.champion(p.ChampionId)
			var look: Dictionary = champion.get("Appearance", {})
			var accent: Color = look.get("Accent", Color.WHITE)
			var centre := Vector2(radius + 4.0 + i * step, size.y / 2.0)
			var alive: bool = p.Alive
			var alpha := 1.0 if alive else 0.35
			draw_circle(centre, radius, Color(look.get("Trim", UiKit.PANEL_LIGHT), alpha))
			draw_arc(centre, radius, 0.0, TAU, 32, Color(color, alpha), 2.5, true)
			var monogram: String = look.get("Monogram", "?")
			var fs := 16
			var text_size := font.get_string_size(monogram, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
			draw_string(font, centre + Vector2(-text_size.x / 2.0, font.get_ascent(fs) - text_size.y / 2.0), monogram,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(accent, alpha))
			if not alive:
				var d := radius * 0.6
				draw_line(centre + Vector2(-d, -d), centre + Vector2(d, d), UiKit.BAD, 3.0, true)
				draw_line(centre + Vector2(d, -d), centre + Vector2(-d, d), UiKit.BAD, 3.0, true)
