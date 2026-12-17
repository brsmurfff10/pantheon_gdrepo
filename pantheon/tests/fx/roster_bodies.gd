extends "res://tests/fx/module_bench.gd"
## The seven roster toon bodies (vfx/roster_models_toon -> assets/vfx/<id>_model, Combatant._toon_body), windowed:
##   Godot_console.exe --path pantheon res://tests/fx/roster_bodies.tscn -- --out=<dir> [--zoom=0.45] [--shots=1]
## Offline practice as Vex; the other six spawn as enemy figures round the Target Dummy. Saves:
##   body_<id>       each body close up at game zoom (facing the camera's right), its idle loop running
##   lineup          all seven side by side
##   status_*        Petrified (stone), Gilded (gold), a status glow (Burning), Nyx's Fade (Invisible: hidden
##                   to enemies, see-through to her team), Vex's Phase Shift (Phased: only the smoke)
##   cast_<id>       a basic attack from each body (Vex's own cast, the others forced server-side)
## Then PERF: 6 toon bodies on screen (plus Vex) for 6 s after warm-up, with everyone attacking -- worst frame and
## the frames over 20 ms.

const ROSTER := ["Vex", "Bront", "Nyx", "Liora", "Korrin", "Thessa", "Maren"]
const PRIMARY := {"Vex": "VexShard", "Bront": "BrontCleaves", "Nyx": "ShadeCombo", "Liora": "VenomDart",
		"Korrin": "KorrinJab", "Thessa": "SparkBolt", "Maren": "TideOrb"}
var bodies := {} # id -> Combatant


func _init() -> void:
	champion = "Vex"


func _spawn(id: String, offset: Vector3, team := "B") -> Combatant:
	var t := target()
	var champ := Defs.champion(id)
	var c: Combatant = server.spawn_combatant({
		"Name": id, "TeamId": team, "ChampionId": id, "Peer": 0,
		"Position": Vector3(t.global_position.x + offset.x, t.global_position.y, t.global_position.z + offset.z),
		"Facing": Vector3(1, 0, 0)})
	server.combat.register(c, team, id, champ.MaxHealth)
	server.state.set_base_move_speed(c, champ.MoveSpeed)
	return c


func _face(c: Combatant, d: Vector3) -> void:
	c.set_facing(d)
	c.place(c.global_position, c.yaw())


## The camera follows Vex, so everything is laid out round her spot `_p` (Vex in the middle of a row; for the
## close-ups she is hidden on this client and the body shown stands where she is).
const ROW := ["Bront", "Nyx", "Liora", "Vex", "Korrin", "Thessa", "Maren"]
var _p := Vector3.ZERO


func _row(spacing: float, z: float, facing := Vector3(1, 0, 0)) -> void:
	for i in range(ROW.size()):
		var c: Combatant = bodies[ROW[i]]
		var at := _p + Vector3((i - 3) * spacing, 0, z) if spacing < 20.0 or ROW[i] == "Vex" else _p + Vector3((i - 3) * spacing, 0, 40)
		c.global_position = Vector3(at.x, c.global_position.y, at.z)
		_face(c, facing)


func _solo(id: String, facing: Vector3) -> void:
	_row(60.0, 0.0)
	fx.set_body_hidden(me(), 0.0 if id == "Vex" else 1.0)
	var c: Combatant = bodies[id]
	if id != "Vex":
		c.global_position = Vector3(_p.x + 0.01, c.global_position.y, _p.z + 0.01)
	_face(c, facing)


func bench() -> void:
	var shots: bool = str(_options.get("shots", "1")) != "0"
	bodies["Vex"] = me()
	var k := 0
	for id in ROSTER:
		if id != "Vex":
			bodies[id] = _spawn(id, Vector3(-12 + k * 4, 0, 14))
			k += 1
	# keep the practice dummies out of frame
	for c in world.combatant_list():
		if not bodies.values().has(c):
			c.global_position += Vector3(0, 0, -40)
	await wait(1.0)
	var t := target()
	_p = me().global_position
	if shots:
		# each body alone, close
		client.camera.zoom = 0.22
		for id in ROSTER:
			_solo(id, Vector3(1, 0, 0.35))
			await wait(0.5)
			await shot("body_" + id.to_lower())
		# the lineup
		fx.set_body_hidden(me(), 0.0)
		client.camera.zoom = 0.6
		_row(5.0, 0.0, Vector3(1, 0, 0.5))
		await wait(0.6)
		await shot("lineup")
		# status looks on the bodies
		var e := func(id): return bodies[id]
		server.state.apply(e.call("Bront"), "Petrified", 3.0)
		server.state.apply(e.call("Korrin"), "Gilded", 3.0)
		server.state.apply(e.call("Liora"), "Burning", 3.0)
		server.state.apply(e.call("Maren"), "Slowed", 3.0)
		await wait(0.4)
		await shot("status_stone_gold_burn")
		# Nyx's Fade: Invisible. She is an enemy here (hidden), then on Vex's team (see-through)
		server.state.apply(e.call("Nyx"), "Invisible", 3.0)
		await wait(0.3)
		await shot("status_nyx_fade_enemy")
		e.call("Nyx").team = "A"
		e.call("Nyx").set_meta("tint_key", "")
		await wait(0.3)
		await shot("status_nyx_fade_ally")
		e.call("Nyx").team = "B"
		server.state.remove(e.call("Nyx"), "Invisible")
		# Vex's Phase Shift (her own cast): only the smoke shows
		client.abilities.try_cast("Space")
		await wait(0.25)
		await shot("status_vex_phased")
		await wait(1.5)
		for id in ["Bront", "Korrin", "Liora", "Maren"]:
			server.state.clear_all(e.call(id))
		await wait(0.4)
		# a basic attack from each
		client.camera.zoom = 0.3
		for id in ROSTER:
			_solo(id, Vector3(1, 0, 0))
			var c: Combatant = bodies[id]
			t.global_position = Vector3(_p.x + 7, t.global_position.y, _p.z)
			await wait(0.3)
			if id == "Vex":
				client.aim_override = t.global_position
				client.abilities.try_cast("Primary")
			else:
				server.abilities.force_cast(c, PRIMARY[id], t.global_position)
			await wait(0.22)
			await shot("cast_" + id.to_lower())
			await wait(0.4)
	# PERF: all seven on screen, attacking the dummy (after a warm-up pass)
	fx.set_body_hidden(me(), 0.0)
	t.global_position = Vector3(_p.x + 6, t.global_position.y, _p.z)
	client.camera.zoom = float(_options.get("zoom", "0.45"))
	var ring := []
	for i in range(ROSTER.size()):
		var a := TAU * i / ROSTER.size()
		ring.append(Vector3(cos(a), 0, sin(a)) * 6.0)
	for i in range(ROSTER.size()):
		var c: Combatant = bodies[ROSTER[i]]
		c.global_position = Vector3(t.global_position.x + ring[i].x, c.global_position.y, t.global_position.z + ring[i].z)
		_face(c, -ring[i])
	var attack := func():
		for id in ROSTER:
			var c: Combatant = bodies[id]
			server.cooldowns.reset_all(c, 0)
			if id != "Vex":
				server.abilities.force_cast(c, PRIMARY[id], t.global_position)
		server.cooldowns.reset_all(me(), Net.my_id())
		client.aim_override = t.global_position
		client.abilities.try_cast("Primary")
	await _measure("warmup", attack, 3.0, attack)
	await _measure("seven_bodies", attack, 6.0, attack)
	if shots:
		await shot("perf_ring")


func _measure(label: String, run: Callable, seconds: float, repeat: Callable) -> void:
	await wait(0.2)
	run.call()
	var worst := 0.0
	var total := 0.0
	var frames := 0
	var draws := 0
	var spikes := []
	var start := Time.get_ticks_usec()
	var last := start
	var next_attack := 0.6
	while Time.get_ticks_usec() - start < seconds * 1e6:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		worst = maxf(worst, dt)
		if dt > 20.0:
			spikes.append("%.0fms@%.2fs" % [dt, (now - start) / 1e6])
		total += dt
		frames += 1
		draws = maxi(draws, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		if (now - start) / 1e6 > next_attack:
			next_attack += 0.6
			repeat.call()
	print("PERF %-14s frames=%d avg=%.2fms worst=%.2fms draws=%d" % [label, frames, total / frames, worst, draws])
	print("  spikes>20ms ", spikes)
