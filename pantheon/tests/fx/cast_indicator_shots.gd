extends "res://tests/fx/module_bench.gd"
## Skillshot cast-indicator screenshots (scripts/client/fx/cast_indicators.gd), windowed, from the game camera:
##   Godot_console.exe --path pantheon res://tests/fx/cast_indicator_shots.tscn -- --out=<dir> [--only=Vex,Bront]
##       [--zoom=1.0] [--at=0.75]
## For each champion's skillshot a caster stands left of the player and winds it up at them: once on the enemy
## team (<champ>_<ability>_enemy.png, the hostile read) and once on the player's team (_ally.png), shot `at`
## (fraction) through the wind-up, plus a frame just after the release (_release.png). Each full frame is also
## saved cropped round the caster (_crop.png). Then a crowd of five casters at once (crowd.png) and a frame count.

const CASTS := [
	["Vex", "PiercingBolt"], ["Vex", "ArcaneSnare"], ["Bront", "AxeThrow"], ["Nyx", "NyxDagger"], ["Nyx", "UmbralHook"],
	["Liora", "Petrify"], ["Korrin", "CinderChain"], ["Korrin", "BlazeRush"], ["Thessa", "ForkedLightning"],
	["Plutus", "CrystalBarrage"], ["Ariadne", "Reel"], ["Tamamo", "FoxMaskCharm"], ["Skadi", "FrostJavelin"],
	["Maren", "Undertow"], ["Ostra", "Daybreak"], ["Lyra", "Discord"], ["Plutus", "Shatterquake"],
]
var _label: Label
var _n := 0


func _spawn(id: String, at: Vector3, team: String, facing: Vector3) -> Combatant:
	var champ := Defs.champion(id)
	_n += 1
	var c: Combatant = server.spawn_combatant({
		"Name": "%s%d" % [id, _n], "TeamId": team, "ChampionId": id, "Peer": 0,
		"Position": at, "Facing": facing})
	server.combat.register(c, team, id, champ.MaxHealth)
	server.state.set_base_move_speed(c, champ.MoveSpeed)
	return c


func _cast(c: Combatant, ability: String, aim: Vector3) -> float:
	c.set_facing(aim - c.global_position)
	if ability == "FrostJavelin":
		server.skadi.begin_charge(0, c, "Primary")
		return 1.0
	server.abilities.force_cast(c, ability, aim)
	return float(Defs.ability(ability).get("CastTime", 0.3))


func _shot_crop(shot_name: String, c: Combatant) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(shot_name + ".png"))
	var cam := get_viewport().get_camera_3d()
	var sp := cam.unproject_position(c.global_position + Vector3(0, 1.0, 0))
	var w := 420
	var h := 300
	var x := clampi(int(sp.x) - w / 2, 0, img.get_width() - w)
	var y := clampi(int(sp.y) - h / 2, 0, img.get_height() - h)
	img.get_region(Rect2i(x, y, w, h)).save_png(out_dir.path_join(shot_name + "_crop.png"))
	print("shot ", shot_name)


func bench() -> void:
	client.camera.zoom = float(_options.get("zoom", "1.0"))
	var at := float(_options.get("at", "0.75"))
	var only: Array = []
	if _options.has("only"):
		only = Array(str(_options.only).split(","))
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(16, 12)
	_label.add_theme_font_size_override("font_size", 22)
	_label.add_theme_color_override("font_color", Color(1, 1, 0.85))
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	layer.add_child(_label)
	var p := me().global_position
	for c in world.combatant_list():
		if c != me():
			c.global_position += Vector3(0, 0, -80) # the dummies out of frame
	var enemy_team := "B" if me().team != "B" else "A"
	await wait(0.4)
	for entry in CASTS:
		var id: String = entry[0]
		var ability: String = entry[1]
		if not only.is_empty() and not only.has(id):
			continue
		for view in ["enemy", "ally"]:
			var team: String = enemy_team if view == "enemy" else me().team
			var from := p + Vector3(-12, 0, 4)
			var c := _spawn(id, from, team, p - from)
			await wait(0.5)
			var duration := _cast(c, ability, p)
			_label.text = "%s  %s  (%s view)  cast %.2fs" % [id, ability, view, duration]
			await wait(duration * at)
			await _shot_crop("%s_%s_%s" % [id, ability, view], c)
			if _options.has("debug"):
				for ind in client.effects.cast_indicators._live.values():
					print("  ind ", ind.ability, " root ", ind.root.global_position, " caster ", ind.caster.global_position, " vis ", ind.root.visible,
						" core ", ind.core.transform.basis.get_scale(), " fade ", ind.mats[0].get_shader_parameter("fade"), " light ", ind.light.light_energy)
			await wait(duration * (1.0 - at) + 0.02)
			if ability == "FrostJavelin":
				server.skadi.end_charge(c)
			await wait(0.05)
			await _shot_crop("%s_%s_%s_release" % [id, ability, view], c)
			await wait(0.5)
			server.despawn(c)
			await wait(0.2)
	if not only.is_empty():
		return
	var crowd := [["Vex", "PiercingBolt", enemy_team, Vector3(-15, 0, -6)], ["Tamamo", "FoxMaskCharm", enemy_team, Vector3(-12, 0, 9)],
		["Thessa", "ForkedLightning", enemy_team, Vector3(14, 0, -8)], ["Bront", "AxeThrow", me().team, Vector3(9, 0, 10)],
		["Liora", "Petrify", me().team, Vector3(-4, 0, 12)]]
	var bodies: Array = []
	for row in crowd:
		bodies.append(_spawn(row[0], p + row[3], row[2], -row[3]))
	await wait(0.6)
	for k in range(bodies.size()):
		var row: Array = crowd[k]
		_cast(bodies[k], row[1], p if row[2] == enemy_team else p + Vector3(-14, 0, -2))
	_label.text = "crowd: 3 enemy (red accent) + 2 ally wind-ups"
	await wait(0.3)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out_dir.path_join("crowd.png"))
	print("indicators live: ", client.effects.cast_indicators.live_count())
	var t0 := Time.get_ticks_usec()
	var frames := 0
	while Time.get_ticks_usec() - t0 < 1000000:
		await get_tree().process_frame
		frames += 1
	print("frames in 1s after the crowd cast: ", frames)
