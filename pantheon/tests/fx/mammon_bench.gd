extends "res://tests/fx/module_bench.gd"
## Mammon's kit, driven directly with events shaped like the Godot server's:
##   Godot_console.exe --path pantheon res://tests/fx/mammon_bench.tscn -- --out=C:/some/dir [--zoom=0.45] [--only=rend]

var mammon: MammonFx


func _init() -> void:
	champion = "Mammon"


func bench() -> void:
	mammon = MammonFx.new()
	mammon.init(fx)
	if not mammon.ready:
		push_error("bench: MammonFx not ready")
	var only: String = _options.get("only", "")
	for part in ["rend", "gamble", "rush", "hoard", "tithe", "pyre"]:
		if only == "" or only == part:
			await call("_" + part)
			await wait(1.5)


func _me_pos() -> Vector3:
	return me().global_position


func _dir() -> Vector3:
	return Geo.flat_unit(target().global_position - me().global_position)


func _rend() -> void:
	place(Vector3(5, 0, 0))
	await wait(0.2)
	for swing in range(2):
		var d := _dir()
		mammon.handle("Dash", {"Caster": me().cid, "AbilityId": "GildedRend", "From": _me_pos(), "To": _me_pos() + d * 1.5, "Startup": 0.0, "Duration": 0.1})
		mammon.time_scale = 0.0
		mammon.handle("ConeStrike", {"Caster": me().cid, "AbilityId": "GildedRend", "Origin": _me_pos(), "Direction": d,
			"Range": 6.62, "Angle": 144, "ComboStep": swing, "Hits": [target().cid], "Healed": []})
		mammon.advance(1.0 / 54.0 * 1.5)
		await shot("rend_%d_a" % swing)
		mammon.advance(1.0 / 54.0 * 2.0)
		await shot("rend_%d_b" % swing)
		mammon.advance(0.05)
		await shot("rend_%d_c" % swing)
		mammon.time_scale = 1.0
		await wait(0.6)


func _gamble() -> void:
	place(Vector3(12, 0, 3))
	await wait(0.2)
	for pick in ["Explosion", "Poison", "Slow"]:
		mammon.handle("ToggleStarted", {"Caster": me().cid, "Slot": "RMB", "AbilityId": "AlchemistsGamble", "StartedAt": Net.now(), "Interval": 0.5, "Duration": 6.0})
		await wait(0.12)
		await shot("gamble_%s_picker" % pick)
		await wait(0.6)
		var at := target().global_position + Vector3(0.8, 0, 0.5)
		mammon.handle("GambleThrown", {"Caster": me().cid, "AbilityId": "AlchemistsGamble", "Pick": pick, "From": _me_pos(), "Position": at, "Radius": 3.64, "FlightTime": 0.37})
		await wait(0.1)
		await shot("gamble_%s_pick" % pick)
		await wait(0.27)
		mammon.handle("GambleLanded", {"Caster": me().cid, "AbilityId": "AlchemistsGamble", "Pick": pick, "Position": at, "Radius": 3.64, "Hits": [target().cid]})
		await wait(0.08)
		await shot("gamble_%s_land" % pick)
		await wait(0.35)
		await shot("gamble_%s_after" % pick)
		await wait(1.2)
		await shot("gamble_%s_late" % pick)
		await wait(1.0)


func _rush() -> void:
	place(Vector3(14, 0, -4))
	await wait(0.2)
	var from := _me_pos()
	var to := from + Vector3(-8.75, 0, 0)
	me().set_facing(to - from)
	mammon.handle("Dash", {"Caster": me().cid, "AbilityId": "CoinRush", "From": from, "To": to, "Startup": 0.0, "Duration": 0.15, "Teleport": false})
	var t0 := Sched.clock()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var f := minf((Sched.clock() - t0) / 0.15, 1.0)
		if is_instance_valid(me()):
			me().global_position = from.lerp(to, 1.0 - pow(2.0, -10.0 * f))
		if f >= 1.0:
			conn.stop()
	await wait(0.08)
	await shot("rush_a")
	await wait(0.1)
	await shot("rush_b")
	await wait(0.3)
	await shot("rush_c")


func _hoard() -> void:
	place(Vector3(5, 0, 2))
	await wait(0.2)
	me().attrs["Status_Gilded"] = Net.now() + 2.5
	mammon.handle("StatueStarted", {"Caster": me().cid, "AbilityId": "MidasHoard", "Duration": 2.0})
	await wait(0.15)
	await shot("hoard_a_climb")
	await wait(0.3)
	await shot("hoard_b_statue")
	await wait(0.3)
	mammon.handle("Immune", {"Target": me().cid})
	await wait(0.05)
	await shot("hoard_c_heal")
	await wait(1.15)
	await shot("hoard_d_cracks")
	await wait(0.1)
	mammon.handle("StatueBurst", {"Caster": me().cid, "AbilityId": "MidasHoard", "Position": _me_pos(), "Radius": 4.0, "Hits": [target().cid]})
	await wait(0.12)
	await shot("hoard_e_burst")
	await wait(0.25)
	await shot("hoard_f_after")
	me().attrs.erase("Status_Gilded")


func _tithe() -> void:
	place(Vector3(12, 0, 0))
	await wait(0.2)
	var at := target().global_position + Vector3(1.5, 0, 0)
	mammon.handle("OilThrown", {"Caster": me().cid, "AbilityId": "BlackTithe", "From": _me_pos(), "Position": at, "FlightTime": 0.52})
	await wait(0.25)
	await shot("tithe_a_flight")
	await wait(0.27)
	mammon.handle("OilPoolCreated", {"Id": 77, "Caster": me().cid, "AbilityId": "BlackTithe", "Position": at, "Radius": 4.4, "Duration": 5.0})
	await wait(0.1)
	await shot("tithe_b_land")
	await wait(0.4)
	mammon.handle("StatusApplied", {"Target": target().cid, "Source": me().cid, "Status": "Oiled", "Duration": 3.0})
	await wait(0.5)
	await shot("tithe_c_pool_oiled")
	_tithe_pool = at


var _tithe_pool := Vector3.ZERO


func _pyre() -> void:
	if _tithe_pool == Vector3.ZERO:
		var at := target().global_position + Vector3(1.5, 0, 0)
		mammon.handle("OilPoolCreated", {"Id": 77, "Caster": me().cid, "AbilityId": "BlackTithe", "Position": at, "Radius": 4.4, "Duration": 5.0})
		mammon.handle("StatusApplied", {"Target": target().cid, "Source": me().cid, "Status": "Oiled", "Duration": 3.0})
	place(Vector3(5, 0, 0))
	await wait(0.3)
	mammon.handle("CastStarted", {"Caster": me().cid, "AbilityId": "GildedPyre", "Duration": 0.4, "Origin": _me_pos(), "Direction": _dir(),
		"TargetPoint": target().global_position, "ComboStep": 0, "Cone": {}})
	await wait(0.25)
	await shot("pyre_a_cast")
	await wait(0.15)
	mammon.handle("AreaImpact", {"AbilityId": "GildedPyre", "Position": _me_pos(), "Radius": 7.5, "Hits": [target().cid], "Cleansed": []})
	mammon.handle("OilPoolEnded", {"Id": 77, "Reason": "Ignited"})
	mammon.handle("Ignited", {"Target": target().cid, "Source": me().cid, "AbilityId": "GildedPyre", "Duration": 5})
	await wait(0.1)
	await shot("pyre_b_slam")
	await wait(0.2)
	await shot("pyre_c_ring")
	await wait(0.4)
	await shot("pyre_d_burn")
	await wait(1.2)
	await shot("pyre_e_late")
