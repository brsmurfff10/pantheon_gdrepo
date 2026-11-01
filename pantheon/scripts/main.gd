extends Node
## Entry point: builds the world, the local client and the main menu, and starts sessions.
##   PRACTICE  offline: this process is the server and the only player
##   HOST      the same, over ENet on Net.PORT so others can join
##   JOIN      connects to a host; this process is only a client
##
## Command-line options (after "--"): --practice=<Champion>  start practice at once
##                                    --host=<Champion>     host practice at once (others can join)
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
	client.hud.leave_pressed.connect(_leave)
	client.hud.champion_picked.connect(func(id): Net.request("SelectChampion", [id]))
	Net.session_failed.connect(_on_session_failed)
	if _options.has("aim"):
		var xz: PackedStringArray = _options.aim.split(",")
		client.aim_override = Vector3(float(xz[0]), 0.0, float(xz[1]))
	if _options.has("practice"):
		_start("Practice", _options.practice if _options.practice != "" else Config.COMBAT.DefaultChampion)
	elif _options.has("host"):
		_start("Host", _options.host if _options.host != "" else Config.COMBAT.DefaultChampion)
	if _options.has("screenshot"):
		_take_screenshot()


func _on_session_failed(reason: String) -> void:
	menu.visible = true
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
	Net.request("SelectChampion", [champion_id])
	Net.request("EnterPractice")
	menu.visible = false
	client.hud.visible = true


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
		Net.request("SelectChampion", [champion_id])
		Net.request("EnterPractice")
		menu.visible = false
		client.hud.visible = true
	Net.session_started.connect(on_connected, CONNECT_ONE_SHOT)


func _leave() -> void:
	Net.request("LeavePractice")
	client.local_cid = 0
	client.hud.visible = false
	menu.visible = true
	menu.set_status("")


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE and client.local_body() != null:
		_leave()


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
