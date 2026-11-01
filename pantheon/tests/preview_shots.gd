extends Node
## Cast-preview screenshots: runs the real main scene windowed, starts a VS AI match as Vex, brings the centre
## orb up (MatchService.debug_skip_round_clock) and parks the bots at the arena's sides. Run:
##   Godot_console.exe --path pantheon res://tests/preview_shots.tscn -- --out=C:/tmp/previews
## Saves:
##   a_* own previews over the centre dais and the orb's floor rings: Piercing Bolt's lane (a real cast), then
##       (drawn straight through Effects, held long enough to see) a ground-area preview, an aim-on-hold
##       preview, a cone, a self-area outline and a line telegraph, all over the dais
##   b_* an enemy Liora winding up Petrify, an enemy Vex winding up Piercing Bolt / Arcane Snare (no lane may
##       show, only the cast bar, the closing ring and the hand wind-up), and an ally doing the same (lane shown)
## Prints CHECK lines with the number of preview parts the client drew for each enemy / ally cast.

var main: Node
var out := ""
var _driving := false
var _held := {} # cid -> Vector3: bots held at a spot instead of parked


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out = options.get("out", OS.get_user_data_dir().path_join("preview_shots"))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	_run.call_deferred()


func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var path := out.path_join(file + ".png")
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _elapsed(server: Server) -> float:
	return Net.now() - float(server.matches.match_data.RoundStartedAt)


func _run() -> void:
	var menu: MainMenu = main.menu
	var client: Client = main.client
	await _wait(1.5)
	menu.open_picker("VsAI")
	menu._pick("Vex")
	menu.difficulty = "Easy"
	menu._refresh_difficulty()
	menu._picker_confirm.pressed.emit()
	while main.server == null:
		await _wait(0.1)
	var server: Server = main.server
	while server.matches.phase != "Fighting":
		await _wait(0.1)
	_driving = true
	_drive(client, server)
	server.matches.debug_skip_round_clock(30.0 - _elapsed(server))
	while server.arena_events.live_orb() == null:
		await get_tree().process_frame
	await _wait(1.5)
	var body: Combatant = client.local_body()
	var server_body: Combatant = server.world.get_combatant(body.cid)
	server_body.global_position = Vector3(-6, server_body.global_position.y, 1.5)
	body.global_position = Vector3(-6, body.global_position.y, 1.5)
	client.aim_override = Vector3(12, 0, 0)
	await _wait(0.6)
	await _shot("a0_dais_idle")
	# a real cast: Piercing Bolt's lane across the dais
	client.abilities.try_cast("Secondary")
	await _wait(0.3)
	await _shot("a1_own_lane_over_dais")
	await _wait(1.0)
	var fx: Effects = client.effects
	client.aim_override = Vector3(0, 0, 0)
	fx._area_preview(body, Defs.ability("AstralBarrage"), 3.0)
	await _wait(1.5)
	await _shot("a2_own_area_preview_on_dais")
	await _wait(1.6)
	fx._start_aim_preview("Test", Defs.ability("BlackTithe"))
	await _wait(0.5)
	await _shot("a3_own_aim_preview_on_dais")
	fx._end_aim_preview("Test")
	client.aim_override = Vector3(12, 0, 0)
	fx._cone_telegraph(body, Defs.ability("Shatterquake"), 3.0)
	await _wait(1.5)
	await _shot("a4_own_cone_over_dais")
	await _wait(1.6)
	body.global_position = Vector3(-1, body.global_position.y, 0.5)
	server_body.global_position = Vector3(-1, server_body.global_position.y, 0.5)
	await _wait(0.2)
	fx._self_area_telegraph(body, Defs.ability("Nightfall"), 6.0, 3.0)
	fx._line_telegraph(body, 30.0, 2.2, Defs.ability("Petrify").Color, 3.0)
	await _wait(1.5)
	await _shot("a5_own_self_area_and_line_on_dais")
	await _wait(1.8)
	# enemies winding up: no preview
	body.global_position = Vector3(-14, body.global_position.y, 4)
	server_body.global_position = Vector3(-14, server_body.global_position.y, 4)
	client.aim_override = Vector3(0, 0, 0)
	var enemy: Combatant = null
	var ally: Combatant = null
	for c in server.world.combatant_list():
		if c.cid == body.cid or c.get_attr("Objective", false) == true or not c.alive:
			continue
		if c.team != body.team and enemy == null:
			enemy = c
		elif c.team == body.team and ally == null:
			ally = c
	_held[enemy.cid] = Vector3(-2, 0, -4)
	await _wait(0.4)
	for spec in [["Petrify", 0.5], ["PiercingBolt", 0.3], ["ArcaneSnare", 0.15]]:
		var before := fx._telegraphs.size()
		server.abilities.force_cast(enemy, spec[0], Vector3(-14, 0, 4))
		await _wait(spec[1])
		print("CHECK enemy %s (%s) %s: telegraphs %d -> %d, visible preview parts %d" % [enemy.champion_id, enemy.team, spec[0], before,
			fx._telegraphs.size(), _visible_previews(fx)])
		await _shot("b_enemy_%s_windup" % spec[0])
		await _wait(1.6)
	_held.erase(enemy.cid)
	if ally != null:
		_held[ally.cid] = Vector3(-6, 0, -6)
		await _wait(0.4)
		server.abilities.force_cast(ally, "Petrify", Vector3(10, 0, -6))
		await _wait(0.5)
		print("CHECK ally %s (%s) Petrify: visible preview parts %d" % [ally.champion_id, ally.team, _visible_previews(fx)])
		await _shot("b_ally_Petrify_windup")
		await _wait(1.0)
	_driving = false
	client.aim_override = null
	await _wait(0.3)
	get_tree().quit()


## Floor-level preview parts currently drawn (lanes, rails, chevrons, cone blades, disks) across all
## telegraphs; the cast indicator's closing ring (RingSegment) is not a preview.
func _visible_previews(fx: Effects) -> int:
	var n := 0
	for t in fx._telegraphs:
		var nodes := []
		for entry in t.Parts:
			nodes.append(entry.Part)
		nodes.append_array(t.get("Extras", []))
		for node in nodes:
			if node is FxPart and is_instance_valid(node) and node.is_visible_in_tree() and node.mesh_node != null 					and node.mesh_node.visible and node.global_position.y < Config.ARENA.FloorY + 0.8 and str(node.name) != "RingSegment":
				n += 1
	return n


## Keeps the player topped up and the bots parked at the sides (or held where a shot needs them).
func _drive(client: Client, server: Server) -> void:
	while _driving:
		var body: Combatant = client.local_body()
		if body != null:
			var server_body: Combatant = server.world.get_combatant(body.cid)
			if server_body != null and server_body.alive:
				server_body.set_attr("Health", server_body.get_attr("MaxHealth", 100.0))
			var k := 0
			for c in server.world.combatant_list():
				if c.cid == body.cid or c.get_attr("Objective", false) == true:
					continue
				k += 1
				var at: Vector3 = _held.get(c.cid, Vector3(-50.0 if c.team == body.team else 50.0, 0, -30.0 + 15.0 * (k % 3)))
				c.global_position = Vector3(at.x, c.global_position.y, at.z)
				if c.alive:
					c.set_attr("Health", c.get_attr("MaxHealth", 100.0))
		await get_tree().process_frame
