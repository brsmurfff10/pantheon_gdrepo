extends "res://tests/fx/module_bench.gd"
## Body animation strips (scripts/client/fx/body_anim.gd), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/body_anim_shots.tscn -- --out=<dir> [--champs=Bront,Vex]
##       [--zoom=0.2] [--size=210]
## Offline practice; each champion in turn stands where the camera looks (the player's own body hidden), facing
## three-quarters right, and casts every ability (each combo step on its own row) at the Target Dummy in front.
## Each row is 8 frames cropped round the body through the anticipation -> strike -> follow-through -> recover
## (times in the label: from the press; "W" marks frames inside the cast's wind-up). Saves <out>/<champ>.png, one
## row per ability, and prints the row legend.

const DEFAULT := ["Vex", "Bront", "Liora", "Korrin", "Thessa", "Maren", "Ostra", "Ariadne", "Mammon", "Plutus", "Nyx"] # Nyx last: her Nightfall / Fade invisibility lingers on the spot
const FACING := Vector3(1, 0, 0.55)
var _label: Label
var _p := Vector3.ZERO


func _init() -> void:
	champion = "Vex"


func _spawn(id: String, at: Vector3, team := "B") -> Combatant:
	var champ := Defs.champion(id)
	var c: Combatant = server.spawn_combatant({
		"Name": id, "TeamId": team, "ChampionId": id, "Peer": 0,
		"Position": at, "Facing": FACING})
	server.combat.register(c, team, id, champ.MaxHealth)
	server.state.set_base_move_speed(c, champ.MoveSpeed)
	return c


func _times(ct: float, extra := 0.0) -> Array:
	if ct > 0.0:
		return [0.02, ct * 0.55, ct + 0.01, ct + 0.05, ct + 0.11, ct + 0.2 + extra * 0.4, ct + 0.36 + extra, ct + 0.6 + extra]
	return [0.0, 0.03, 0.07, 0.12, 0.2 + extra * 0.4, 0.32 + extra * 0.7, 0.5 + extra, 0.8 + extra]


func _crop(img: Image, c: Combatant, size: int) -> Image:
	var cam := get_viewport().get_camera_3d()
	var sp := cam.unproject_position(c.global_position + Vector3(0, 0.6, 0))
	var w := size
	var h := int(size * 1.15)
	var x := clampi(int(sp.x) - w / 2, 0, img.get_width() - w)
	var y := clampi(int(sp.y) - h / 2, 0, img.get_height() - h)
	return img.get_region(Rect2i(x, y, w, h))


func bench() -> void:
	var champs: Array = DEFAULT
	if _options.has("champs"):
		champs = Array(str(_options.champs).split(","))
	var size := int(_options.get("size", "210"))
	client.camera.zoom = float(_options.get("zoom", "0.2"))
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 13)
	_label.add_theme_color_override("font_color", Color(1, 1, 0.8))
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	layer.add_child(_label)
	fx.set_body_hidden(me(), 1.0)
	var t := target()
	_p = me().global_position
	for c in world.combatant_list():
		if c != me() and c != t:
			c.global_position += Vector3(0, 0, -60) # the other dummies out of frame
	var k := 0
	for id in champs:
		# Nyx on the camera's team: her Fade / Nightfall invisibility shows see-through instead of hiding her
		var c := _spawn(id, Vector3(_p.x + 0.01, 0, _p.z + 0.01), "A" if id == "Nyx" else "B")
		await wait(0.6)
		await _warm(c, id)
		var rows: Array = []
		var legend: Array = []
		var abilities: Dictionary = Defs.champion(id).get("Abilities", {})
		for slot in ["Primary", "Secondary", "Q", "E", "R", "Space"]:
			var aid := str(abilities.get(slot, ""))
			var def := Defs.ability(aid)
			if def.is_empty():
				continue
			var steps := 1
			var combo = def.get("Combo")
			if combo is Dictionary:
				steps = combo.get("Steps", []).size()
			for step in range(1, steps + 1):
				var sdef: Dictionary = def
				if combo is Dictionary:
					sdef = def.duplicate()
					sdef.merge(combo.Steps[step - 1], true)
				var ct := float(sdef.get("CastTime", 0.0))
				var extra := 0.0
				if sdef.has("Dash"):
					extra = float(sdef.Dash.get("Startup", 0.0)) + float(sdef.Dash.get("Duration", 0.0))
				if def.has("Counter"):
					extra = 0.25
				# reset between rows: back where the camera looks, facing three-quarters right, the dummy ahead
				if step == 1:
					server.state.clear_all(c)
					c.global_position = Vector3(_p.x + 0.01, c.global_position.y, _p.z + 0.01)
					c.set_facing(FACING)
					c.place(c.global_position, c.yaw())
					t.global_position = Vector3(_p.x + 8, t.global_position.y, _p.z + 4.4)
					await wait(0.7 if step == 1 else 0.05)
				var aim := c.global_position + Geo.flat_unit(FACING) * 8.0
				server.cooldowns.reset_all(c, 0)
				# this row's combo step (the strip takes longer than the combo window)
				if steps > 1 and step > 1:
					server.abilities._combos[c.cid] = {"Step": step - 1, "LastAt": Sched.clock(), "PrimedUntil": 0.0}
				else:
					server.abilities._combos.erase(c.cid)
				var label := "%s  %s%s  CT %.2f" % [id, aid, ("#%d" % step) if steps > 1 else "", ct]
				legend.append(label)
				if def.has("Toggle"):
					server.abilities.bot_request(c, slot, aim) # the shuffle; the throw is the second press
					await wait(0.5)
					server.abilities.bot_request(c, slot, aim)
				else:
					server.abilities.force_cast(c, aid, aim)
				var t0 := Sched.clock()
				var frames: Array = []
				for ts in _times(ct, extra):
					var now := Sched.clock() - t0
					if ts > now:
						await wait(ts - now)
					var tt := Sched.clock() - t0
					_label.text = "%s  t=%.2f%s" % [label, tt, " W" if tt < ct else ""]
					var cam := get_viewport().get_camera_3d()
					var sp := cam.unproject_position(c.global_position + Vector3(0, 0.6, 0))
					_label.position = Vector2(clampf(sp.x - size / 2.0, 0, 4000) + 3, clampf(sp.y - size * 0.575, 0, 4000) + 2)
					await RenderingServer.frame_post_draw
					frames.append(_crop(get_viewport().get_texture().get_image(), c, size))
				rows.append(frames)
				await wait(0.45 if step < steps else 0.9)
		_save_strip(id, rows, size)
		print("ROWS ", id, ": ", " | ".join(legend))
		c.global_position += Vector3(0, 0, -90 - 10 * k)
		k += 1
		await wait(0.2)


## One quick unrecorded pass of the kit: the first cast of an effect loads / compiles it (a frame stall that would
## swallow the wind-up frames).
func _warm(c: Combatant, id: String) -> void:
	var abilities: Dictionary = Defs.champion(id).get("Abilities", {})
	var t := target()
	for slot in ["Primary", "Secondary", "Q", "E", "R", "Space"]:
		var aid := str(abilities.get(slot, ""))
		var def := Defs.ability(aid)
		if def.is_empty():
			continue
		server.state.clear_all(c)
		c.global_position = Vector3(_p.x + 0.01, c.global_position.y, _p.z + 0.01)
		c.set_facing(FACING)
		c.place(c.global_position, c.yaw())
		t.global_position = Vector3(_p.x + 8, t.global_position.y, _p.z + 4.4)
		server.cooldowns.reset_all(c, 0)
		var aim := c.global_position + Geo.flat_unit(FACING) * 8.0
		if def.has("Toggle"):
			server.abilities.bot_request(c, slot, aim)
			await wait(0.3)
			server.abilities.bot_request(c, slot, aim)
		else:
			server.abilities.force_cast(c, aid, aim)
		await wait(float(def.get("CastTime", 0.0)) + 0.9)
	await wait(1.0)


func _save_strip(id: String, rows: Array, size: int) -> void:
	if rows.is_empty():
		return
	var w := size
	var h := int(size * 1.15)
	var cols := 8
	var img := Image.create(cols * w, rows.size() * h, false, Image.FORMAT_RGB8)
	for r in range(rows.size()):
		for i in range(rows[r].size()):
			var tile: Image = rows[r][i]
			tile.convert(Image.FORMAT_RGB8)
			img.blit_rect(tile, Rect2i(0, 0, w, h), Vector2i(i * w, r * h))
	var path := out_dir.path_join(id.to_lower() + ".png")
	img.save_png(path)
	print("strip ", path)
