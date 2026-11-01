extends Node
## Centre orb and closing storm screenshots: runs the real main scene windowed and plays a VS AI match from
## the player's view, skipping the round clock forward (MatchService.debug_skip_round_clock) to reach the
## orb and the storm. Run:
##   Godot_console.exe --path pantheon res://tests/orbstorm_shots.tscn -- --out=C:/tmp/orbstorm [--champion=Vex]
## Saves: the fight start (the HUD clock counting down to the storm), the orb's gather and pop, the orb up
## (announcement, neutral bar), the orb being hit, the orb cracked at low health, its break and the claim (the
## energy streaming to the player, the violet glow on them), the storm closing, the storm late with the player outside (IN THE STORM warning), and
## the orb claimed counter. The player is kept topped up (test only) so it lives through the shots, and
## prints the orb/storm state it sees at each shot, and the longest frame around the orb's first spawn.

var main: Node
var out := ""
var _mode := "orb" # what the player walks to: "orb" (the centre) or "edge" (out into the storm)
var _driving := false
var _attack := true # the player presses its basic attack at the orb / nearest enemy
var _park_bots := false # the orb shots: the bots are held out at the arena's sides (their fights hid the orb)
var _watch_from := -1.0 # frame-time watch (around the orb's first spawn)
var _worst_frame := 0.0
var _frames_seen := 0
var _worst_at := 0.0 # seconds after the clock skip
var _skip_frames := 0 # the frames a screenshot save took (not the game's)


func _process(dt: float) -> void:
	if _skip_frames > 0:
		_skip_frames -= 1
	elif _watch_from >= 0.0:
		if dt > _worst_frame:
			_worst_frame = dt
			_worst_at = Time.get_ticks_msec() / 1000.0 - _watch_from
		_frames_seen += 1


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("orbstorm_shots"))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred(str(options.get("champion", "Vex")), str(options.get("difficulty", "Easy")))


func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var path := out.path_join(file + ".png")
	get_viewport().get_texture().get_image().save_png(path)
	_skip_frames = 2
	var server: Server = main.server
	var storm: Dictionary = server.arena_events.storm
	var orb := server.arena_events.live_orb()
	print("shot %s  phase=%s  orb=%s  storm=%s radius=%.1f  orbs=%s" % [path, server.matches.phase,
		"%d/%d" % [orb.health(), orb.get_attr("MaxHealth", 0)] if orb != null else "none",
		ArenaStorm.phase(storm, Net.now()), ArenaStorm.radius_at(storm, Net.now()),
		JSON.stringify(server.matches.match_data.Orbs) if server.matches.active() else "{}"])


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)


func _run(champion: String, difficulty: String) -> void:
	var menu: MainMenu = main.menu
	var client: Client = main.client
	Input.warp_mouse(Vector2(1300, 200))
	await _wait(1.5)
	menu.open_picker("VsAI")
	menu._pick(champion)
	menu.difficulty = difficulty
	menu._refresh_difficulty()
	menu._picker_confirm.pressed.emit()
	while main.server == null:
		await _wait(0.1)
	var server: Server = main.server
	while server.matches.phase != "Fighting":
		await _wait(0.1)
	_driving = true
	_drive(client, server)
	await _wait(2.5)
	await _shot("1_fight_start_hud")
	Input.warp_mouse(get_viewport().get_visible_rect().size / 2.0)
	await _wait(4.0)
	# the orb (30 s in); the player is put near the centre (its own walk can snag on the cover) and holds fire
	# until the pop has been shot
	_teleport(client, Vector3(-11, 0, 7))
	_attack = false
	_park_bots = true
	var orb_fx: ArenaEventFx = client.arena_events.fx
	_watch_from = Time.get_ticks_msec() / 1000.0
	server.matches.debug_skip_round_clock(30.0 - _elapsed(server))
	while server.arena_events.live_orb() == null or (ArenaEventFx.USE_TOON and not is_instance_valid(orb_fx._toon_spawn_fx)):
		await get_tree().process_frame
	await _wait(0.25)
	await _shot("2a_orb_gather")
	await _wait(0.22)
	await _shot("2b_orb_pop")
	await _wait(0.12)
	await _shot("2c_orb_popped")
	await _wait(1.0)
	print("orb first spawn: worst frame %.1f ms (%.2f s after the skip; the pop is ~0.45 s after the spawn) over %d frames" % [_worst_frame * 1000.0, _worst_at, _frames_seen])
	_watch_from = -1.0
	await _shot("2_orb_up")
	_attack = true
	await _wait(3.0)
	await _shot("3_orb_hit")
	# low health: the cracks spread (the orb's health set on the server, test only)
	var orb := server.arena_events.live_orb()
	if orb != null:
		orb.set_attr("Health", 22.0)
	_attack = false
	await _wait(0.8)
	await _shot("3b_orb_cracked")
	_attack = true
	await _wait(0.4)
	await _shot("3c_orb_cracked_hit")
	# the break and the claim: the player finishes it
	orb = server.arena_events.live_orb()
	if orb != null:
		orb.set_attr("Health", 1.0)
	while server.arena_events.live_orb() != null:
		await get_tree().process_frame
	_attack = false
	await _wait(0.05)
	await _shot("3d_orb_break")
	await _wait(0.2)
	await _shot("3e_orb_claim_stream")
	await _wait(0.25)
	await _shot("3f_orb_claim_glow")
	await _wait(0.5)
	await _shot("3g_orb_claim_after")
	_attack = true
	_park_bots = false
	# the storm closing (radius ~59 at 140 s)
	server.matches.debug_skip_round_clock(140.0 - _elapsed(server))
	await _wait(1.5)
	await _shot("4_storm_closing")
	# late in the closing (radius ~24 at 170 s), the player out in it
	_mode = "edge"
	_teleport(client, Vector3(-30, 0, 12))
	server.matches.debug_skip_round_clock(168.0 - _elapsed(server))
	await _wait(3.0)
	await _shot("5_storm_late_outside")
	_mode = "orb"
	_teleport(client, Vector3(-9, 0, 6))
	await _wait(2.0)
	await _shot("6_storm_inside")
	print("orb claims: ", JSON.stringify(server.matches.result().get("OrbClaims", [])))
	_driving = false
	await _wait(0.3)
	get_tree().quit()


func _teleport(client: Client, point: Vector3) -> void:
	var body: Combatant = client.local_body()
	if body != null:
		body.global_position = Vector3(point.x, body.global_position.y, point.z)


func _elapsed(server: Server) -> float:
	return Net.now() - float(server.matches.match_data.RoundStartedAt)


## The player: walks to the centre (or out past the storm's edge), aims at the orb if it is up (else the
## nearest enemy) and presses its basic attack; its health is topped up every frame (test only).
func _drive(client: Client, server: Server) -> void:
	var held := {}
	while _driving:
		var body: Combatant = client.local_body()
		var want := {KEY_W: false, KEY_A: false, KEY_S: false, KEY_D: false}
		if body != null and not body.is_dead():
			var server_body: Combatant = server.world.get_combatant(body.cid)
			if server_body != null and server_body.alive:
				server_body.set_attr("Health", server_body.get_attr("MaxHealth", 100.0))
			if _park_bots:
				var k := 0
				for c in server.world.combatant_list():
					if c.cid == body.cid or c.get_attr("Objective", false) == true:
						continue
					k += 1
					c.global_position = Vector3(-50.0 if c.team == body.team else 50.0, c.global_position.y, -30.0 + 15.0 * (k % 3))
			var goal := Vector3(-10, 0, 4) if _mode == "orb" else Vector3(-34, 0, 14)
			var offset := Geo.flat(goal - body.global_position)
			if offset.length() > 2.5:
				want[KEY_D] = offset.x > 1.5
				want[KEY_A] = offset.x < -1.5
				want[KEY_S] = offset.z > 1.5
				want[KEY_W] = offset.z < -1.5
			var target: Combatant = server.arena_events.live_orb()
			if target == null:
				var best := INF
				for c in client.world.combatant_list():
					if c.team != body.team and not c.is_dead():
						var d := Geo.flat(c.global_position - body.global_position).length()
						if d < best:
							best = d
							target = c
			if target != null and _attack:
				client.aim_override = target.global_position
				if Geo.flat(target.global_position - body.global_position).length() < 45.0:
					client.abilities.try_cast("Primary")
		for code in want:
			if bool(held.get(code, false)) != want[code]:
				_key(code, want[code])
				held[code] = want[code]
		await _wait(0.1)
	for code in held:
		if held[code]:
			_key(code, false)
	client.aim_override = null
