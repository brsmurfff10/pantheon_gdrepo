extends "res://tests/fx/module_bench.gd"
## PlutusFx bench: feeds the module events shaped like the Godot server's and screenshots each ability.
##   Godot_console.exe --path pantheon res://tests/fx/plutus_bench.tscn -- --out=C:/some/dir [--zoom=0.45]
##   [--only=staff,pierce,barrage,burrow,wall,aura,quake]

var plutus: PlutusFx
var _ids := 100


func _init() -> void:
	champion = "Plutus"


func _want(part: String) -> bool:
	var only: String = _options.get("only", "")
	return only == "" or part in only.split(",")


func _event(kind: String, data: Dictionary) -> bool:
	return plutus.handle(kind, data)


func _forward() -> Vector3:
	return Geo.flat_unit(target().global_position - me().global_position)


func bench() -> void:
	plutus = PlutusFx.new()
	plutus.init(fx)
	if not plutus.ready:
		push_error("bench: PlutusFx not ready (meshes missing)")
	if _want("staff"):
		await _staff()
	if _want("pierce"):
		await _pierce()
	if _want("barrage"):
		await _barrage()
	if _want("burrow"):
		await _burrow()
	if _want("wall"):
		await _wall()
	if _want("aura"):
		await _aura()
	if _want("quake"):
		await _quake()


## Cleave 1 and 2, each frozen on the effect clock at chosen moments of the sweep.
func _staff() -> void:
	place(Vector3(4.5, 0, 0))
	await wait(0.3)
	for step in [1, 2]:
		var d := _forward()
		_event("ConeStrike", {"Caster": me().cid, "AbilityId": "CovetousStaff", "Origin": me().global_position,
			"Direction": d, "Range": 6.0, "Angle": 100.0, "ComboStep": step, "Hits": [target().cid], "Healed": []})
		plutus.time_scale = 0.0
		var at := 0.0
		for t in [0.05, 0.09, 0.14, 0.24]:
			plutus.advance(t - at)
			at = t
			await wait(0.03)
			await shot("staff%d_%03d" % [step, int(t * 1000)])
		plutus.time_scale = 1.0
		await wait(0.8)


## The pierce: he lunges at the dummy with a lance riding ahead, stops short and the lance bursts.
func _pierce() -> void:
	place(Vector3(10, 0, 0))
	await wait(0.3)
	var from := me().global_position
	var d := _forward()
	var to := target().global_position - d * 3.0
	to.y = from.y
	_event("Dash", {"Caster": me().cid, "AbilityId": "CovetousStaff", "From": from, "To": to,
		"Startup": 0.0, "Duration": 0.13, "Teleport": false})
	var start := Sched.clock()
	var shots_at := [0.05, 0.12]
	while Sched.clock() - start < 0.13:
		var u := clampf((Sched.clock() - start) / 0.13, 0.0, 1.0)
		me().global_position = from.lerp(to, 1.0 - pow(2.0, -10.0 * u))
		if not shots_at.is_empty() and Sched.clock() - start >= shots_at[0]:
			await shot("pierce_%03d" % int(shots_at.pop_front() * 1000))
		else:
			await get_tree().process_frame
	me().global_position = to
	_event("DashCollided", {"Caster": me().cid, "Target": target().cid, "AbilityId": "CovetousStaff"})
	await wait(0.05)
	await shot("pierce_hit")
	await wait(0.2)
	await shot("pierce_burst")
	await wait(0.8)


## Crystal Barrage: wind-up, five shots alternating sapphire and violet, marks, the third stack's burst.
func _barrage() -> void:
	place(Vector3(12, 0, 0))
	await wait(0.3)
	var d := _forward()
	_event("CastStarted", {"Caster": me().cid, "AbilityId": "CrystalBarrage", "Duration": 0.5, "Origin": me().global_position,
		"Direction": d, "TargetPoint": target().global_position, "ComboStep": 0, "Cone": {}})
	await wait(0.4)
	await shot("barrage_windup")
	await wait(0.1)
	_event("ChannelStarted", {"Caster": me().cid, "AbilityId": "CrystalBarrage", "Count": 5, "Interval": 0.25})
	var speed := 39.0
	var stacks := {"N": 0}
	for i in range(5):
		var origin := Vector3(me().global_position.x, Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight, me().global_position.z) + d * 1.1
		var id := _ids
		_ids += 1
		var distance := Geo.flat(target().global_position - origin).length() - 1.0
		_event("ProjectileSpawned", {"Id": id, "Owner": me().cid, "AbilityId": "CrystalBarrage", "Origin": origin,
			"Direction": d, "Speed": speed, "Range": 18.0, "Radius": 0.8, "Style": "Violet" if i % 2 == 1 else "", "StartTime": Net.now()})
		var hit_at := origin + d * distance
		var flight := distance / speed
		get_tree().create_timer(flight).timeout.connect(func():
			_event("ProjectileEnded", {"Id": id, "Position": hit_at, "Reason": "Hit", "Target": target().cid})
			stacks.N += 1
			if stacks.N < 3:
				_event("MarkStacks", {"Target": target().cid, "Source": me().cid, "AbilityId": "CrystalBarrage", "Stacks": stacks.N, "Window": 2.8, "Proc": false})
			elif stacks.N == 3:
				_event("MarkStacks", {"Target": target().cid, "Source": me().cid, "AbilityId": "CrystalBarrage", "Stacks": 0, "Proc": true}))
		if i == 1:
			await wait(0.12)
			await shot("barrage_flight")
			await wait(0.13)
		elif i == 2:
			await wait(flight + 0.04)
			await shot("barrage_proc_pre")
			await wait(0.2)
			await shot("barrage_spikes")
			await wait(maxf(0.25 - flight - 0.24, 0.0))
		else:
			await wait(0.25)
	await wait(0.0)
	await shot("barrage_burst")
	await wait(0.2)
	await shot("barrage_late")
	await wait(3.0)


## Burrow: dive, tunnel (moving), the surfacing preview and the eruption with the shield coat.
func _burrow() -> void:
	place(Vector3(10, 0, 0))
	await wait(0.3)
	_event("BurrowStarted", {"Caster": me().cid, "AbilityId": "Burrow", "Duration": 2.5})
	await wait(0.2)
	await shot("burrow_dive")
	var from := me().global_position
	var to := target().global_position + Vector3(2.0, 0, 0)
	to.y = from.y
	var start := Sched.clock()
	var shot_done := false
	while Sched.clock() - start < 1.0:
		me().global_position = from.lerp(to, (Sched.clock() - start) / 1.0)
		if not shot_done and Sched.clock() - start > 0.6:
			shot_done = true
			await shot("burrow_tunnel")
		else:
			await get_tree().process_frame
	me().global_position = to
	var floor_pos := Vector3(to.x, Config.ARENA.FloorY, to.z)
	_event("BurrowSurfacing", {"Caster": me().cid, "AbilityId": "Burrow", "Position": floor_pos, "Radius": 4.5, "Duration": 0.35})
	await wait(0.25)
	await shot("burrow_surfacing")
	await wait(0.1)
	_event("BurrowSurfaced", {"Caster": me().cid, "AbilityId": "Burrow", "Position": floor_pos, "Radius": 4.5,
		"Hits": [target().cid], "Shield": 10.0, "ShieldDuration": 3.0})
	await wait(0.08)
	await shot("burrow_erupt")
	await wait(0.6)
	await shot("burrow_shield")
	await wait(3.0)


## Crystal Bulwark: the wind-up, the ring of pillars, a shot shattering on it, the sink.
func _wall() -> void:
	place(Vector3(9, 0, 0))
	await wait(0.3)
	var d := _forward()
	_event("CastStarted", {"Caster": me().cid, "AbilityId": "CrystalBulwark", "Duration": 0.25, "Origin": me().global_position,
		"Direction": d, "TargetPoint": target().global_position, "ComboStep": 0, "Cone": {}})
	await wait(0.25)
	var centre := Vector3(me().global_position.x, Config.ARENA.FloorY, me().global_position.z)
	_event("WallRaised", {"Id": 1, "Caster": me().cid, "AbilityId": "CrystalBulwark", "Position": centre, "Radius": 3.6,
		"Segments": 22, "Height": 4.0, "Thickness": 1.0, "Duration": 5.0})
	await wait(0.15)
	await shot("wall_rising")
	await wait(0.45)
	await shot("wall_up")
	var struck := centre - d * 3.6 + Vector3(0, 3, 0)
	_event("ProjectileEnded", {"Id": 99999, "Position": struck, "Reason": "Wall", "Target": 0})
	await wait(0.05)
	await shot("wall_struck")
	await wait(0.6)
	_event("WallLowered", {"Id": 1, "Caster": me().cid, "Reason": "Recast"})
	await wait(0.12)
	await shot("wall_sinking")
	await wait(1.0)


## Avarice Aura: the field rising round him with the dummy inside, gems orbiting, the end.
func _aura() -> void:
	place(Vector3(3.5, 0, 0))
	await wait(0.3)
	_event("ZoneCreated", {"Id": 7, "Caster": me().cid, "AbilityId": "AvariceAura", "Position": me().global_position,
		"Radius": 4.5, "Duration": 5.0, "Follow": true})
	await wait(0.15)
	await shot("aura_rise")
	await wait(0.5)
	await shot("aura_up")
	await wait(0.9)
	await shot("aura_pulse")
	await wait(1.0)
	_event("ZoneEnded", {"Id": 7})
	await wait(0.3)
	await shot("aura_end")
	await wait(1.2)


## Shatterquake: the cast, the break racing along the cone, the climb and the petrify.
func _quake() -> void:
	place(Vector3(7, 0, 0))
	await wait(0.3)
	var d := _forward()
	_event("CastStarted", {"Caster": me().cid, "AbilityId": "Shatterquake", "Duration": 0.3, "Origin": me().global_position,
		"Direction": d, "TargetPoint": target().global_position, "ComboStep": 0, "Cone": {"Range": 9.5, "Angle": 64}})
	await wait(0.22)
	await shot("quake_cast")
	await wait(0.08)
	_event("ConeStrike", {"Caster": me().cid, "AbilityId": "Shatterquake", "Origin": me().global_position, "Direction": d,
		"Range": 9.5, "Angle": 64.0, "ComboStep": 0, "Hits": [target().cid], "Healed": []})
	await wait(0.12)
	await shot("quake_break")
	await wait(0.3)
	await shot("quake_full")
	_event("Crystallizing", {"Target": target().cid, "Source": me().cid, "AbilityId": "Shatterquake", "Duration": 2.0})
	await wait(1.0)
	await shot("quake_climb")
	await wait(1.0)
	target().set_attr("Status_Petrified", Net.now() + 1.5)
	_event("StatusApplied", {"Target": target().cid, "Source": me().cid, "Status": "Petrified", "Duration": 1.5})
	await wait(0.3)
	await shot("quake_petrified")
	await wait(1.2)
	_event("PetrifyEnded", {"Target": target().cid, "Reason": "Expired"})
	target().set_attr("Status_Petrified", null)
	await wait(0.06)
	await shot("quake_shatter")
	await wait(0.6)
