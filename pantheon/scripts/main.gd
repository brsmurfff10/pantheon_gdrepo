extends Node
## Entry point: builds the world, the local client and the main menu, and starts sessions.
##   PRACTICE  offline: this process is the server and the only player
##   VS AI     offline as well: a 3v3 on the Arena with AI teammates against an AI team (MatchService)
##   HOST      the same, over ENet on Net.PORT so others can join
##   JOIN      connects to a host; this process is only a client
##
## Command-line options (after "--"): --practice=<Champion>  start practice at once
##                                    --host=<Champion>     host practice at once (others can join)
##                                    --vsai=<Champion>     start a VS AI match at once (with --difficulty=<d>)
##                                    --join=<address>      join a host at once (with --champion=<id>)
##                                    --champion=<id>       the champion for --join
##                                    --screenshot=<path>   save a screenshot after --shot-delay seconds, then quit
##                                    --shot-delay=<s>      (default 4)
##                                    --cast=<Slot>         press an ability slot 1 s before the screenshot
##                                    --aim=<x>,<z>         aim there instead of at the mouse (testing)

var world: World
var server: Server
var client: Client
var menu: MainMenu
var _options: Dictionary = {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		_options[parts[0]] = parts[1] if parts.size() > 1 else ""
	world = World.new()
	world.name = "World"
	add_child(world)
	client = Client.new(world)
	add_child(client)
	menu = MainMenu.new()
	add_child(menu)
	menu.practice_pressed.connect(func(id): _start("Practice", id))
	menu.host_pressed.connect(func(id): _start("Host", id))
	menu.join_pressed.connect(_join)
	menu.leave_pressed.connect(_leave)
	menu.champion_picked.connect(func(id): Net.request("SelectChampion", [id]))
	menu.vs_ai_pressed.connect(_start_vs_ai)
	menu.spectate_ai_pressed.connect(_start_spectate)
	menu.extra_capture = client.match_hud.results_visible
	client.scoreboard.suppressed = func(): return menu._menu_root.visible or menu._picker.visible or menu.settings.visible
	client.match_hud.leave_requested.connect(func(): Net.request("LeaveMatch"))
	client.match_hud.rematch_requested.connect(func(): Net.request("Rematch"))
	Net.event_received.connect(_on_event)
	Net.session_failed.connect(_on_session_failed)
	if _options.has("aim"):
		var xz: PackedStringArray = _options.aim.split(",")
		client.aim_override = Vector3(float(xz[0]), 0.0, float(xz[1]))
	if _options.has("practice"):
		_start("Practice", _options.practice if _options.practice != "" else Config.COMBAT.DefaultChampion)
	elif _options.has("vsai"):
		_start_vs_ai(_options.vsai if _options.vsai != "" else Config.COMBAT.DefaultChampion, _options.get("difficulty", Config.BOTS.DefaultDifficulty))
	elif _options.has("host"):
		_start("Host", _options.host if _options.host != "" else Config.COMBAT.DefaultChampion)
	elif _options.has("join"):
		_join(_options.get("champion", Config.COMBAT.DefaultChampion), _options.join if _options.join != "" else "127.0.0.1")
	if _options.has("screenshot"):
		_take_screenshot()


func _on_session_failed(reason: String) -> void:
	client.hud.visible = false
	menu.show_main()
	menu.set_status(reason)


func _ensure_server(mode: String) -> bool:
	if server != null:
		return true
	if mode == "Host":
		var err := Net.start_host()
		if err != OK:
			menu.set_status("Could not host on port %d (%s)" % [Net.PORT, error_string(err)])
			return false
	else:
		Net.start_offline()
	server = Server.new(world)
	add_child(server)
	return true


func _start(mode: String, champion_id: String) -> void:
	if not _ensure_server(mode):
		return
	menu.selected = champion_id
	Net.request("SelectChampion", [champion_id])
	Net.request("EnterPractice")
	menu.show_practice()
	client.hud.visible = true


## VS AI: offline, this process is the server; the match starts at once (MatchService).
func _start_vs_ai(champion_id: String, difficulty: String) -> void:
	if not _ensure_server("Practice"):
		return
	if Net.networked() and not Net.is_server():
		menu.set_status("VS AI runs offline; restart to play it.")
		return
	menu.selected = champion_id
	menu.difficulty = difficulty
	Net.request("SelectChampion", [champion_id])
	Net.request("PlayVsAI", [champion_id, difficulty])
	menu.show_match()
	client.hud.visible = true


## Spectate AI: offline, an all-AI 3v3 the player watches without a body (MatchService.start_spectate).
func _start_spectate(difficulty: String) -> void:
	if not _ensure_server("Practice"):
		return
	if Net.networked() and not Net.is_server():
		menu.set_status("Spectate AI runs offline; restart to watch it.")
		return
	menu.difficulty = difficulty
	client.local_cid = 0
	Net.request("SpectateAI", [difficulty])
	menu.show_match()
	client.hud.visible = true


func _on_event(kind: String, data: Dictionary) -> void:
	match kind:
		"MatchClosed":
			if menu.in_match:
				menu.transition(_back_to_menu)
		"Notice":
			menu.show_toast(str(data.get("Text", "")), UiKit.WARNING, 3.0)


func _back_to_menu() -> void:
	client.local_cid = 0
	client.hud.visible = false
	client.match_hud.reset()
	menu.show_main()
	menu.set_status("")


func _join(champion_id: String, address: String) -> void:
	if server != null:
		menu.set_status("Already hosting; restart to join someone else.")
		return
	menu.set_status("Connecting to %s ..." % address)
	var err := Net.start_join(address)
	if err != OK:
		menu.set_status("Could not connect (%s)" % error_string(err))
		return
	var on_connected := func():
		menu.set_status("")
		menu.selected = champion_id
		Net.request("SelectChampion", [champion_id])
		Net.request("EnterPractice")
		menu.show_practice()
		client.hud.visible = true
	Net.session_started.connect(on_connected, CONNECT_ONE_SHOT)


func _leave() -> void:
	Net.request("LeavePractice")
	client.local_cid = 0
	client.hud.visible = false
	menu.show_main()
	menu.set_status("")


func _take_screenshot() -> void:
	var delay := float(_options.get("shot-delay", "4"))
	if _options.has("cast"):
		get_tree().create_timer(maxf(delay - 1.0, 0.1)).timeout.connect(func():
			client.abilities.try_cast(_options.cast))
	await get_tree().create_timer(delay).timeout
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	image.save_png(_options.screenshot)
	print("screenshot saved: ", _options.screenshot)
	get_tree().quit()
