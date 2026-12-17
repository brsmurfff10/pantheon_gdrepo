class_name SkadiFx
extends RefCounted
## Skadi, the Frostcaller: her kit drawn with the Blender exports (res://assets/vfx/skadi_*, made by
## myth_gamedev/vfx/skadi_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at
## 1 stud = 1/3 m). Frost white (dominant), glacier cyan accent, navy dark band; glow only on the white-hot edges.
##   Her model (skadi_model) has the throwing arm (SKD_*_Shoulder), the javelin (SKD_*_Javelin, glTF basis
##   [edge, axis, -y] like Oren's sword) with its frost sleeve (*JavFacet*, scaled here by the charge) and the cloak
##   on its own pivot (*_Cloak, whipped here) -- all posed every frame from the kit's pose maths (build.py
##   pose_vecs, Blender axes). The charge swirl and the primed glint ride the javelin node itself.
##   Chill coats (levels 1-3) and the Frozen block ride the real bodies (widened WRAP); the ice patch, trail and
##   blizzard are pooled; the owl is a perched clip on its crystal perch over the summon's (invisible) body.
## Server events: scripts/server/skadi_service.gd + the generic ProjectileSpawned / ProjectileEnded / Damage /
## CastStarted / Dash / Interrupted / CastCancelled / Death.

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const WRAP := 1.35
const SHOULDER_R := Vector3(0.0, -0.215, 1.375) # Blender, body frame
const ARM_L := 0.56
const JAV_TIP := 1.02
const OWL_LIFT := 0.42 # the perch top (kit units)
const STEP_LEN := 8.0 / 3.0
const GLIDE_LEN := 10.0 / 3.0
const GLIDE_LONG_LEN := 16.0 / 3.0
const TRAIL_EVERY := 0.045
# outros (export window frames)
const CHILL_OUT := 30.0
const FROZEN_OUT := 30.0
const PATCH_OUT := 121.0
const TRAIL_OUT := 89.0
const BLIZZ_OUT := 121.0
const CHARGE_OUT := 34.0
const PRIMED_OUT := 32.0
const PERCH_OUT := 30.0
const FROST := Color(0.85, 0.95, 1.0)
const CYAN := Color(0.4, 0.85, 1.0)

## Kit poses: [arm, javelin axis, edge] in her body frame (Blender axes: x forward, y left, z up).
const REST := [Vector3(0.18, -0.3, -0.94), Vector3(0.1, -0.04, 1.0), Vector3(1.0, 0.0, 0.0)]
const COCK := [Vector3(-0.7, -0.45, 0.55), Vector3(1.0, 0.0, 0.18), Vector3(0.0, 0.0, 1.0)]
const THROW := [Vector3(0.88, -0.2, 0.22), Vector3(1.0, 0.02, -0.05), Vector3(0.0, 0.0, 1.0)]
const FOLLOW := [Vector3(0.62, -0.42, -0.5), Vector3(0.7, -0.3, -0.6), Vector3(0.0, 0.0, 1.0)]
const RAISE := [Vector3(0.12, -0.22, 0.97), Vector3(0.06, 0.0, 1.0), Vector3(1.0, 0.0, 0.0)]
const HOLD := [Vector3(0.4, -0.35, -0.35), Vector3(1.0, -0.05, 0.15), Vector3(0.0, 0.0, 1.0)]
const FLICK := [Vector3(0.62, -0.32, 0.42), Vector3(0.75, -0.05, 0.66), Vector3(0.0, 0.0, 1.0)]
const POINT := [Vector3(0.85, -0.25, 0.25), Vector3(1.0, -0.02, 0.1), Vector3(0.0, 0.0, 1.0)]

var fx: FxWorld
var ready := false
var FLOOR := 0.0

var _runs: Array = [] # {Fx, Until, Out}
var _riders: Array = [] # {Fx, C, Scale}: turned with the body's facing every frame
var _poses: Dictionary = {} # cid -> {Fn, Start, Len, Last}
var _whips: Dictionary = {} # cid -> {Start, Until, Amp}
var _charges: Dictionary = {} # cid -> {Start, Time, Swirl, Primed}
var _primed: Dictionary = {} # cid -> {Fx, Until}
var _regrow: Dictionary = {} # cid -> time the javelin re-forms
var _flights: Dictionary = {} # projectile id -> {Jav, Origin, Dir, Speed, Range, Start, Charge, NextTrail, Ended}
var _lobs: Array = [] # {Fx, From, To, Start, Len, Height, Spin}
var _chills: Dictionary = {} # target cid -> {1: fx, 2: fx, 3: fx}
var _frozen: Dictionary = {} # target cid -> fx
var _patches: Dictionary = {} # caster cid -> [{Fx, Until}]
var _blizzards: Dictionary = {} # id -> fx
var _channels: Dictionary = {} # cid -> fx
var _owls: Dictionary = {} # owl cid -> {Owl, Perch, Fly, From, To, Start, Len, Lean, Cracked}
var _bolts: Array = [] # {Fx, From, To, Start, Len}
var _patch_pool: Array = []
var _blizz_pool: Array = []
var _trail_ring: Array = []
var _trail_next := 0
var _pool_check := 0.0


func init(world: FxWorld) -> void:
	fx = world
	FLOOR = Config.ARENA.FloorY
	ready = USE_TOON
	fx.on_frame(func(dt): _step(dt))


static func _now() -> float:
	return Sched.clock()


func _ground(p: Vector3, lift := 0.0) -> Vector3:
	return Vector3(p.x, FLOOR + lift, p.z)


static func _flat(v: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized() if v.length() > 0.001 else Vector3(0, 0, -1)


static func _valid(c) -> bool:
	return c != null and is_instance_valid(c) and c.is_inside_tree()


static func _live(e) -> bool:
	return e != null and is_instance_valid(e) and not e.is_queued_for_deletion()


static func _yaw(aim: Vector3) -> float:
	var d := _flat(aim)
	return atan2(-d.x, -d.z) - atan2(-1.0, 0.0)


func _is_skadi(cid) -> bool:
	var c := fx.combatant(cid)
	return _valid(c) and c.champion_id == "Skadi"


# ----------------------------------------------------------------------- clips

func _play(id: String, at: Vector3, aim := Vector3(1, 0, 0), scale = S) -> ToonEffect:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	return ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)


func _segment(id: String, from: Vector3, to: Vector3, authored: float) -> ToonEffect:
	var travel := _ground(to) - _ground(from)
	var stretch := clampf(travel.length() / (authored * S), 0.25, 3.0)
	return _play(id, _ground(from), travel, Vector3(stretch * S, S, S))


func _ride(id: String, c: Combatant, wide := false, looping := true) -> ToonEffect:
	var s := Vector3(S * WRAP, S, S * WRAP) if wide else Vector3.ONE * S
	var e := _play(id, _ground(c.global_position), c.facing(), s)
	e.follow = c
	e.looping = looping
	_riders.append({"Fx": e, "C": c, "Scale": s})
	return e


func _end(e, out := -1.0) -> void:
	if not _live(e):
		return
	e.looping = false
	if out > 0.0 and e.current_frame() < out:
		e.start_frame = out
	for i in range(_runs.size() - 1, -1, -1):
		if _runs[i].Fx == e:
			_runs.remove_at(i)


func _until(e: ToonEffect, seconds: float, out: float) -> void:
	e.looping = true
	_runs.append({"Fx": e, "Until": _now() + seconds, "Out": out})


## A static single (javelin, shard, bolt) posed from code every frame.
func _single(id: String) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "SkdFX_%s" % id
	e.snap_ground = false
	e.free_on_finish = false
	e.speed = 0.0
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	return e


func _pooled(id: String, list: Array) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "SkdFX_%s" % id
	e.free_on_finish = false
	e.fix_billboards = true
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	e.visible = false
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.finished.connect(func(): _park(e, list))
	return e


func _park(e: ToonEffect, list: Array) -> void:
	e.visible = false
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.global_position = Vector3(0, -500, 0)
	if not list.has(e):
		list.append(e)


func _take(id: String, list: Array, at: Vector3, aim := Vector3(1, 0, 0), scale := Vector3.ONE * S) -> ToonEffect:
	var e: ToonEffect = list.pop_back() if not list.is_empty() else _pooled(id, list)
	e.global_transform = Transform3D(Basis(UP, _yaw(aim)).scaled(scale), at)
	_rewind(e)
	return e


static func _rewind(e: ToonEffect) -> void:
	e._done = false
	e._fired.clear()
	e.looping = false
	e.speed = 1.0
	e.start_frame = 1.0
	e.visible = true
	e.process_mode = Node.PROCESS_MODE_INHERIT


func _skadis() -> int:
	var n := 0
	if fx.client == null or fx.client.world == null:
		return n
	for c in fx.client.world.combatant_list():
		if _valid(c) and c.champion_id == "Skadi":
			n += 1
	return n


func _fill_pools() -> void:
	var wanted := mini(_skadis(), 2)
	if wanted <= 0:
		return
	if _blizz_pool.size() + _blizzards.size() < wanted:
		_blizz_pool.append(_pooled("skadi_blizzard", _blizz_pool))
	elif _patch_pool.size() < wanted * 2:
		_patch_pool.append(_pooled("skadi_patch", _patch_pool))
	elif _trail_ring.size() < 18:
		var e := _pooled("skadi_jav_trail", [])
		_trail_ring.append(e)


static func _set_uniform(e: Node, key: StringName, value: float) -> void:
	for n in e.find_children("*", "GeometryInstance3D", true, false):
		(n as GeometryInstance3D).set_instance_shader_parameter(key, value)


# ----------------------------------------------------------------------- the frame

func _step(dt: float) -> void:
	var now := _now()
	for i in range(_runs.size() - 1, -1, -1):
		var run: Dictionary = _runs[i]
		var e = run.Fx
		if not _live(e):
			_runs.remove_at(i)
			continue
		if now >= run.Until:
			e.looping = false
			if run.Out > 0.0 and e.current_frame() < run.Out:
				e.start_frame = run.Out
			_runs.remove_at(i)
	for i in range(_riders.size() - 1, -1, -1):
		var r: Dictionary = _riders[i]
		if not _live(r.Fx) or not _valid(r.C):
			_riders.remove_at(i)
			continue
		var e: ToonEffect = r.Fx
		e.global_transform = Transform3D(Basis(UP, _yaw(r.C.facing())).scaled(r.Scale), e.global_position)
	_step_flights(now)
	_step_lobs(now)
	_step_owls(now)
	_step_bolts(now)
	_step_body(now)
	if now >= _pool_check:
		_pool_check = now + 0.5
		_fill_pools()


# ----------------------------------------------------------------------- her arm, javelin, cloak (the model's nodes)

static func _b2g(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, -v.y)


static func _lerp_pose(a: Array, b: Array, t: float) -> Array:
	return [(a[0] as Vector3).normalized().lerp((b[0] as Vector3).normalized(), t), (a[1] as Vector3).normalized().lerp((b[1] as Vector3).normalized(), t),
		(a[2] as Vector3).normalized().lerp((b[2] as Vector3).normalized(), t)]


func _model(c) -> Node3D:
	if not _valid(c) or c.body == null:
		return null
	return c.body.get_node_or_null("ToonBody") as Node3D


func _node(c, pattern: String) -> Node3D:
	var model := _model(c)
	if model == null:
		return null
	var key := "skd_" + pattern.replace("*", "")
	if model.has_meta(key):
		var n = model.get_meta(key)
		if n != null and is_instance_valid(n):
			return n
	var found := model.find_child(pattern, true, false) as Node3D
	model.set_meta(key, found)
	return found


func _facets(c) -> Array:
	var model := _model(c)
	if model == null:
		return []
	if model.has_meta("skd_facets"):
		return model.get_meta("skd_facets")
	var list := model.find_children("*JavFacet*", "Node3D", true, false)
	var out := []
	for n in list:
		if n.get_parent() == null or not String(n.get_parent().name).contains("JavFacet"):
			out.append(n)
	model.set_meta("skd_facets", out)
	return out


## The frost sleeve on her javelin: facet group k (0..3) grows in at charge (k + 1) / 4.
func _set_sleeve(c, charge: float) -> void:
	var list := _facets(c)
	for i in list.size():
		var n: Node3D = list[i]
		var group := int(String(n.name).trim_prefix(String(n.name).get_slice("JavFacet", 0) + "JavFacet").left(1))
		var grow := clampf((charge - group * 0.25) / 0.2, 0.0, 1.0)
		n.scale = Vector3.ONE * maxf(grow, 0.001)
	var tip := _node(c, "*JavParts_Tip*")
	if tip != null:
		_set_uniform(tip, &"boost", 0.35 if charge >= 0.95 else 0.0)


func _apply_pose(c: Combatant, pose: Array) -> void:
	var shoulder := _node(c, "*_Shoulder")
	var jav := _node(c, "*_Javelin")
	if shoulder == null or jav == null:
		return
	var arm: Vector3 = (pose[0] as Vector3).normalized()
	var bd: Vector3 = (pose[1] as Vector3).normalized()
	var edge: Vector3 = pose[2]
	shoulder.quaternion = Quaternion(Vector3(0, -1, 0), _b2g(arm))
	var hand := SHOULDER_R + arm * ARM_L
	var x := edge - bd * edge.dot(bd)
	x = x.normalized() if x.length() > 0.0001 else bd.cross(Vector3(0, 0, 1)).normalized()
	var y := bd.cross(x)
	var s := jav.transform.basis.get_scale()
	jav.transform = Transform3D(Basis(_b2g(x), _b2g(bd), -_b2g(y)).scaled(s), _b2g(hand))


func _animate(c, fn: Callable, seconds: float) -> void:
	if not _valid(c) or BodyAnim.drives(c):
		return
	_poses[c.cid] = {"Fn": fn, "Start": _now(), "Len": seconds, "Last": fn.call(0.0)}


func _ease_to(c, pose: Array, seconds: float, hold: float) -> void:
	if not _valid(c):
		return
	var from: Array = REST if not _poses.has(c.cid) else _poses[c.cid].Last
	_animate(c, func(t): return _lerp_pose(from, pose, clampf(t / maxf(seconds, 0.03), 0.0, 1.0)), seconds + hold)


## A key list of poses [[t, pose], ...] (smoothstep between), held at the last for `hold`.
func _keys(c, keys: Array, hold := 0.0) -> void:
	if not _valid(c):
		return
	var from: Array = REST if not _poses.has(c.cid) else _poses[c.cid].Last
	var list := [[0.0, from]] + keys
	var end_t := float(list[list.size() - 1][0])
	_animate(c, func(t):
		for i in range(list.size() - 1):
			var a: Array = list[i]
			var b: Array = list[i + 1]
			if t <= float(b[0]):
				var u := clampf((t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 0.001), 0.0, 1.0)
				return _lerp_pose(a[1], b[1], u * u * (3.0 - 2.0 * u))
		return list[list.size() - 1][1], end_t + hold)


func _whip(c, seconds: float, amp := 0.3) -> void:
	if _valid(c):
		_whips[c.cid] = {"Start": _now(), "Until": _now() + seconds, "Amp": amp}


func _step_body(now: float) -> void:
	for cid in _poses.keys():
		var p: Dictionary = _poses[cid]
		var c := fx.combatant(cid)
		if not _valid(c):
			_poses.erase(cid)
			continue
		var t: float = now - float(p.Start)
		if t < float(p.Len):
			p.Last = p.Fn.call(t)
			_apply_pose(c, p.Last)
		else:
			var u := clampf((t - float(p.Len)) / 0.3, 0.0, 1.0)
			_apply_pose(c, _lerp_pose(p.Last, REST, u * u * (3.0 - 2.0 * u)))
			if u >= 1.0:
				_poses.erase(cid)
	for cid in _whips.keys():
		var w: Dictionary = _whips[cid]
		var c := fx.combatant(cid)
		var cloak := _node(c, "*_Cloak") if _valid(c) else null
		if cloak == null:
			_whips.erase(cid)
			continue
		var t: float = now - float(w.Start)
		var fade := clampf((float(w.Until) + 0.3 - now) / 0.3, 0.0, 1.0) * clampf(t / 0.15, 0.0, 1.0)
		var a: float = float(w.Amp) * fade
		var f := t * 30.0
		var bx := a * 0.45 * sin(f * 1.55)
		var by := -a * (0.7 + 0.3 * sin(f * 0.9))
		var bz := a * 0.3 * sin(f * 1.2 + 1.0)
		cloak.basis = Basis(Vector3(1, 0, 0), bx) * Basis(Vector3(0, 0, -1), by) * Basis(Vector3(0, 1, 0), bz)
		if now > float(w.Until) + 0.3:
			cloak.basis = Basis.IDENTITY
			_whips.erase(cid)
	# the charge sleeve grows while she holds
	for cid in _charges.keys():
		var e: Dictionary = _charges[cid]
		var c := fx.combatant(cid)
		if not _valid(c):
			_charges.erase(cid)
			continue
		var ch := 1.0 if e.Primed else clampf((now - float(e.Start)) / maxf(float(e.Time), 0.05), 0.0, 1.0)
		_set_sleeve(c, ch)
		if ch >= 1.0 and not e.get("Full", false):
			e.Full = true
			var tip := _tip_point(c)
			_play("skadi_jav_trail", _ground(tip), c.facing(), Vector3.ONE * S * 0.6)
	for cid in _primed.keys():
		var c := fx.combatant(cid)
		if not _valid(c) or now >= float(_primed[cid].Until):
			_end(_primed[cid].Fx, PRIMED_OUT)
			_primed.erase(cid)
			if _valid(c) and not _charges.has(cid):
				_set_sleeve(c, 0.0)
	for cid in _regrow.keys():
		var c := fx.combatant(cid)
		var jav := _node(c, "*_Javelin") if _valid(c) else null
		if jav == null:
			_regrow.erase(cid)
			continue
		var t: float = now - float(_regrow[cid])
		if t < 0.0:
			jav.visible = false
		else:
			jav.visible = true
			var g := clampf(t / 0.15, 0.0, 1.0)
			var basis := jav.transform.basis.orthonormalized()
			jav.transform = Transform3D(basis.scaled(Vector3.ONE * maxf(0.3 + 0.7 * g, 0.01)), jav.transform.origin)
			if g >= 1.0:
				_regrow.erase(cid)


func _tip_point(c: Combatant) -> Vector3:
	var jav := _node(c, "*_Javelin")
	if jav != null:
		return jav.global_transform * Vector3(0, JAV_TIP, 0)
	return c.global_position + c.facing() * 2.0 + UP * 1.5


func _hand_point(c: Combatant) -> Vector3:
	var jav := _node(c, "*_Javelin")
	if jav != null:
		return jav.global_position
	return c.global_position + c.facing() * 1.2 + UP * 1.2


# ----------------------------------------------------------------------- LMB Frost Javelin

func _charge_started(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	if not _valid(c):
		return
	var cid := c.cid
	_charge_ended({"Caster": cid}, false)
	var primed: bool = data.get("Primed", false) == true or _primed.has(cid)
	var entry := {"Start": _now(), "Time": float(data.get("ChargeTime", 1.0)), "Primed": primed, "Swirl": null}
	_charges[cid] = entry
	_keys(c, [[0.12, COCK]], 6.0)
	_regrow.erase(cid)
	var jav := _node(c, "*_Javelin")
	if jav != null:
		jav.visible = true
		var sw := ToonEffect.new()
		sw.effect_id = "skadi_charge"
		sw.name = "SkdCharge"
		sw.snap_ground = false
		sw.free_on_finish = true
		sw.looping = true
		jav.add_child(sw)
		entry.Swirl = sw


func _charge_ended(data: Dictionary, _fire := true) -> void:
	var cid := int(data.get("Caster", 0))
	var entry = _charges.get(cid)
	_charges.erase(cid)
	if entry == null:
		return
	_end(entry.Swirl, CHARGE_OUT)
	var c := fx.combatant(cid)
	if _valid(c) and str(data.get("Reason", "")) != "Released":
		_set_sleeve(c, 0.0)
		_ease_to(c, REST, 0.15, 0.0)


func _projectile(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "FrostJavelin":
		return false
	var c := fx.combatant(data.get("Owner"))
	var style := str(data.get("Style", ""))
	var charge := clampf(float(style.substr(7)) if style.begins_with("Javelin") else 0.0, 0.0, 1.0)
	var dir := _flat(data.get("Direction", Vector3(1, 0, 0)))
	var jav := _single("skadi_jav")
	var origin: Vector3 = data.get("Origin", Vector3.ZERO)
	var entry := {"Jav": jav, "Origin": _ground(origin, Config.COMBAT.ProjectileHeight), "Dir": dir, "Speed": float(data.get("Speed", 56.0)),
		"Range": float(data.get("Range", 44.0)), "Start": float(data.get("StartTime", Net.now())), "Charge": charge, "NextTrail": 0.0,
		"Ended": false, "Scale": S * (1.1 + 0.3 * charge)}
	for n in jav.find_children("*Facet*", "Node3D", true, false):
		if not String(n.get_parent().name).contains("Facet"):
			(n as Node3D).scale = Vector3.ONE * maxf(charge, 0.001)
	_flights[int(data.get("Id", 0))] = entry
	if _valid(c):
		var cid := c.cid
		if _charges.has(cid):
			_end(_charges[cid].Swirl, CHARGE_OUT)
			_charges.erase(cid)
		if _primed.has(cid):
			_end(_primed[cid].Fx, PRIMED_OUT)
			_primed.erase(cid)
		_keys(c, [[0.05, COCK], [0.1, THROW], [0.22, FOLLOW]], 0.05)
		_set_sleeve(c, 0.0)
		_regrow[cid] = _now() + 0.35
		if charge > 0.5:
			_play("skadi_jav_release", _ground(c.global_position) + dir * 0.4, dir)
	_step_flights(_now())
	return true


func _step_flights(_now_: float) -> void:
	var now := Net.now()
	for id in _flights.keys():
		var f: Dictionary = _flights[id]
		var jav = f.Jav
		var travelled := clampf((now - float(f.Start)) * float(f.Speed), 0.0, float(f.Range))
		var head: Vector3 = f.Origin + (f.Dir as Vector3) * travelled
		if f.Ended:
			_flights.erase(id)
			if _live(jav):
				jav.queue_free()
			continue
		if _live(jav):
			jav.global_transform = Transform3D(Basis(UP, _yaw(f.Dir)).scaled(Vector3.ONE * float(f.Scale)), head - UP * float(f.Scale))
		if _now() >= float(f.NextTrail):
			f.NextTrail = _now() + TRAIL_EVERY * (1.0 if float(f.Charge) > 0.5 else 1.6)
			_trail(head, f.Dir)


func _trail(at: Vector3, dir: Vector3) -> void:
	if _trail_ring.is_empty():
		_play("skadi_jav_trail", Vector3(at.x, FLOOR, at.z), dir)
		return
	var e: ToonEffect = _trail_ring[_trail_next % _trail_ring.size()]
	_trail_next += 1
	e.global_transform = Transform3D(Basis(UP, _yaw(dir)).scaled(Vector3.ONE * S), at - UP * S * 1.0)
	_rewind(e)


func _projectile_ended(data: Dictionary) -> bool:
	var id := int(data.get("Id", 0))
	var f = _flights.get(id)
	if f == null:
		return false
	f.Ended = true
	var reason := str(data.get("Reason", ""))
	if reason != "Hit" and reason != "Cancelled":
		var at: Vector3 = data.get("Position", f.Origin)
		_play("skadi_jav_end", _ground(at), f.Dir)
	return true


func _damage(data: Dictionary) -> void:
	var ability := str(data.get("AbilityId", ""))
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var source := fx.combatant(data.get("Source"))
	var from := _flat((source.global_position if _valid(source) else target.global_position - target.facing()) - target.global_position)
	if ability == "FrostJavelin":
		var big := float(data.get("Amount", 0.0)) >= 13.0
		_play("skadi_jav_hit_big" if big else "skadi_jav_hit", _ground(target.global_position) + from * 0.7, -from)
		fx.flash(target, FROST)
		if big:
			fx.shake(_ground(target.global_position), 0.18, 0.15)
	elif ability == "FrostSentinel":
		_play("skadi_jav_hit", _ground(target.global_position) + from * 0.6, -from, Vector3.ONE * S * 0.7)
	elif ability == "Fimbulwinter":
		_play("skadi_blizzard_tick", _ground(target.global_position), Vector3(1, 0, 0), Vector3(S * WRAP, S, S * WRAP))
	# the owl takes a hit: chips + crack seams
	var o = _owls.get(target.cid)
	if o != null and float(data.get("Amount", 0.0)) > 0.0 and _live(o.Owl):
		_play("skadi_owl_hit", _ground(target.global_position) + from * 0.4, -from)
		if not o.Cracked:
			o.Cracked = true
			for n in o.Owl.find_children("*Crack*", "Node3D", true, false):
				(n as Node3D).scale = Vector3.ONE
		o.Jolt = _now()


# ----------------------------------------------------------------------- Chill / Frozen

func _chill(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var stacks := clampi(int(data.get("Stacks", 0)), 0, 3)
	var set_: Dictionary = _chills.get(target.cid, {})
	_chills[target.cid] = set_
	for lv in [1, 2, 3]:
		var e = set_.get(lv)
		if stacks >= lv and not _live(e):
			set_[lv] = _ride("skadi_chill%d" % lv, target, true)
		elif stacks < lv and _live(e):
			_end(e, CHILL_OUT)
			set_.erase(lv)


func _frozen_status(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var old = _frozen.get(target.cid)
	if _live(old):
		old.queue_free()
	var e := _ride("skadi_frozen", target, true)
	var duration := float(data.get("Duration", 1.0))
	_until(e, maxf(duration - 0.14, 0.1), FROZEN_OUT)
	_frozen[target.cid] = e
	fx.set_glow(target, "SkadiFrozen", CYAN, 0.8, FROST)
	fx.shake(_ground(target.global_position), 0.2, 0.15)
	var cid := target.cid
	fx.later(duration, func():
		var c := fx.combatant(cid)
		if _valid(c):
			fx.set_glow(c, "SkadiFrozen"))


# ----------------------------------------------------------------------- RMB Glacial Shard

func _shard_thrown(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("Position", from)
	var shard := _single("skadi_shard")
	_lobs.append({"Fx": shard, "From": _ground(from, 4.5), "To": _ground(to, 0.4), "Start": _now(), "Len": float(data.get("FlightTime", 0.55)),
		"Height": 6.0})
	if _valid(c):
		_keys(c, [[0.08, FLICK]], 0.15)


func _step_lobs(now: float) -> void:
	for i in range(_lobs.size() - 1, -1, -1):
		var l: Dictionary = _lobs[i]
		var u := clampf((now - float(l.Start)) / maxf(float(l.Len), 0.01), 0.0, 1.0)
		var e = l.Fx
		if not _live(e) or u >= 1.0:
			if _live(e):
				e.queue_free()
			_lobs.remove_at(i)
			continue
		var p: Vector3 = (l.From as Vector3).lerp(l.To, u) + UP * float(l.Height) * 4.0 * u * (1.0 - u)
		var spin := Basis(Vector3(1, 0, 0), u * 7.0) * Basis(Vector3(0, 0, 1), u * 4.0)
		e.global_transform = Transform3D(spin.scaled(Vector3.ONE * S), p)


func _shard_landed(data: Dictionary) -> void:
	var at := _ground(data.get("Position", Vector3.ZERO))
	_play("skadi_shard_land", at, Vector3(1, 0, 0))
	fx.shake(at, 0.22, 0.18)
	var r := float(data.get("PatchRadius", 4.0)) / 4.0
	var e := _take("skadi_patch", _patch_pool, at, Vector3(1, 0, 0), Vector3(S * r, S, S * r))
	_until(e, maxf(float(data.get("Duration", 4.0)) - 0.55, 0.2), PATCH_OUT)


# ----------------------------------------------------------------------- Q Frost Sentinel (the owl)

func _sentinel(data: Dictionary) -> void:
	var cid := int(data.get("Cid", 0))
	var caster := fx.combatant(data.get("Caster"))
	var to := _ground(data.get("Position", Vector3.ZERO))
	var from: Vector3 = (caster.global_position + UP * 5.0 - caster.facing() * 1.0) if _valid(caster) else to + UP * 6.0
	var fly := _single("skadi_owl_fly")
	fly.speed = 1.0
	fly.looping = true
	_owls[cid] = {"Owl": null, "Perch": null, "Fly": fly, "From": from, "To": to, "Start": _now(), "Len": float(data.get("FlightTime", 0.4)),
		"Lean": -10.0, "Jolt": -10.0, "Cracked": false, "Facing": _flat(to - (caster.global_position if _valid(caster) else to - Vector3.RIGHT))}
	if _valid(caster):
		_keys(caster, [[0.08, POINT]], 0.3)


func _step_owls(now: float) -> void:
	for cid in _owls.keys():
		var o: Dictionary = _owls[cid]
		var u := (now - float(o.Start)) / maxf(float(o.Len), 0.01)
		if u < 1.0:
			if _live(o.Fly):
				var p: Vector3 = (o.From as Vector3).lerp(o.To + UP * OWL_LIFT * S, u * u * (3.0 - 2.0 * u))
				p += UP * 1.5 * sin(PI * u)
				o.Fly.global_transform = Transform3D(Basis(UP, _yaw(o.To - o.From)).scaled(Vector3.ONE * S), p)
			continue
		if o.Owl == null:
			if _live(o.Fly):
				o.Fly.queue_free()
			o.Fly = null
			o.Perch = _play("skadi_perch", o.To, o.Facing)
			o.Perch.looping = true
			var owl := _single("skadi_owl")
			owl.speed = 1.0
			owl.looping = true
			o.Owl = owl
		var owl = o.Owl
		if not _live(owl):
			continue
		var lean := 0.0
		var dt := now - float(o.Lean)
		if dt < 0.24:
			lean = 0.45 * (dt / 0.07 if dt < 0.07 else 1.0 - (dt - 0.07) / 0.17)
		var jolt := now - float(o.Jolt)
		var shove := Vector3.ZERO
		if jolt < 0.12:
			shove = -(o.Facing as Vector3) * 0.25 * (1.0 - jolt / 0.12)
		var basis := Basis(UP, _yaw(o.Facing)) * Basis(Vector3(0, 0, -1), lean)
		owl.global_transform = Transform3D(basis.scaled(Vector3.ONE * S), o.To + UP * OWL_LIFT * S + shove)


func _peck(data: Dictionary) -> void:
	var o = _owls.get(int(data.get("Cid", 0)))
	var target := fx.combatant(data.get("Target"))
	if o == null:
		return
	var to: Vector3 = target.global_position if _valid(target) else data.get("Position", Vector3.ZERO)
	o.Facing = _flat(to - (o.To as Vector3))
	o.Lean = _now()
	var beak: Vector3 = o.To + UP * (OWL_LIFT + 0.58) * S + (o.Facing as Vector3) * 0.66
	var bolt := _single("skadi_bolt")
	_bolts.append({"Fx": bolt, "From": beak, "To": _ground(to, 3.0), "Start": _now() + 0.05, "Len": 0.12})


func _step_bolts(now: float) -> void:
	for i in range(_bolts.size() - 1, -1, -1):
		var b: Dictionary = _bolts[i]
		var u := (now - float(b.Start)) / float(b.Len)
		var e = b.Fx
		if not _live(e) or u >= 1.0:
			if _live(e):
				e.queue_free()
			_bolts.remove_at(i)
			continue
		var p: Vector3 = (b.From as Vector3).lerp(b.To, clampf(u, 0.0, 1.0))
		var d: Vector3 = (b.To as Vector3) - (b.From as Vector3)
		e.global_transform = Transform3D(Basis(UP, _yaw(d)).scaled(Vector3.ONE * S), p - UP * S * 1.0)
		e.visible = u >= 0.0


func _sentinel_ended(data: Dictionary) -> void:
	var cid := int(data.get("Cid", 0))
	var o = _owls.get(cid)
	_owls.erase(cid)
	var at := _ground(data.get("Position", Vector3.ZERO))
	if o != null:
		at = o.To
		if _live(o.Fly):
			o.Fly.queue_free()
		if _live(o.Owl):
			o.Owl.queue_free()
		_end(o.Perch, PERCH_OUT)
	_play("skadi_owl_shatter", at, Vector3(1, 0, 0))
	fx.shake(at, 0.15, 0.12)


# ----------------------------------------------------------------------- E Avalanche Step

func _ice_trail(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.03))
	var d := float(data.get("Duration", 3.0))
	fx.later(startup, func():
		var tr := _segment("skadi_step_trail", from, to, STEP_LEN)
		_until(tr, maxf(d - 0.1, 0.2), TRAIL_OUT)
		_segment("skadi_step", from, to, STEP_LEN))
	if _valid(c):
		_keys(c, [[0.06, HOLD]], 0.5)
		_whip(c, 0.4, 0.22)


func _javelin_primed(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	if not _valid(c):
		return
	var cid := c.cid
	var until := _now() + float(data.get("Until", 2.0))
	var jav := _node(c, "*_Javelin")
	if jav == null:
		return
	fx.later(0.28, func():
		if not _valid(c):
			return
		var old = _primed.get(cid)
		if old != null:
			_end(old.Fx, PRIMED_OUT)
		var e := ToonEffect.new()
		e.effect_id = "skadi_primed"
		e.name = "SkdPrimed"
		e.snap_ground = false
		e.looping = true
		jav.add_child(e)
		_primed[cid] = {"Fx": e, "Until": until}
		_set_sleeve(c, 1.0))


# ----------------------------------------------------------------------- R Fimbulwinter

func _cast_started(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	if not _valid(c):
		return
	match str(data.get("AbilityId", "")):
		"Fimbulwinter":
			var dur := float(data.get("Duration", 1.0))
			_keys(c, [[0.18, RAISE]], dur)
			_whip(c, dur, 0.34)
			var old = _channels.get(c.cid)
			if _live(old):
				old.queue_free()
			var e := _play("skadi_fimbul_channel", _ground(c.global_position), c.facing())
			e.follow = c
			_channels[c.cid] = e
		"GlacialShard":
			_keys(c, [[0.1, FLICK]], 0.1)


func _channel_broken(data: Dictionary) -> void:
	var cid := int(data.get("Target", 0))
	var e = _channels.get(cid)
	_channels.erase(cid)
	if _live(e):
		e.speed = 2.5
		e.start_frame = maxf(e.current_frame(), 32.0)
	var c := fx.combatant(cid)
	if _valid(c) and _poses.has(cid):
		_ease_to(c, REST, 0.15, 0.0)


func _blizzard(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	var at := _ground(data.get("Position", Vector3.ZERO))
	var r := float(data.get("Radius", 7.0)) / 7.0
	if _valid(c):
		_channels.erase(c.cid)
		_segment("skadi_fimbul_comet", c.global_position, at, 5.4)
		_keys(c, [[0.06, POINT]], 0.25)
	var e := _take("skadi_blizzard", _blizz_pool, at, Vector3(1, 0, 0), Vector3(S * r, S, S * r))
	_until(e, maxf(float(data.get("Duration", 4.0)) - 0.15, 0.3), BLIZZ_OUT)
	_blizzards[int(data.get("Id", 0))] = e
	fx.shake(at, 0.35, 0.3)


func _blizzard_ended(data: Dictionary) -> void:
	_blizzards.erase(int(data.get("Id", 0)))


# ----------------------------------------------------------------------- SPACE Glide

func _dash(data: Dictionary) -> bool:
	var ability := str(data.get("AbilityId", ""))
	if ability != "Glide" and ability != "AvalancheStep":
		return false
	var c := fx.combatant(data.get("Caster"))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	if ability == "Glide":
		var long_ := Geo.flat(to - from).length() > 13.0
		var startup := float(data.get("Startup", 0.03))
		fx.later(maxf(startup - 1.0 / 30.0, 0.0), func():
			_segment("skadi_glide_long" if long_ else "skadi_glide", from, to, GLIDE_LONG_LEN if long_ else GLIDE_LEN))
		if _valid(c):
			_keys(c, [[0.05, HOLD]], 0.35)
			_whip(c, 0.35, 0.26 if long_ else 0.2)
	return true


func _glide_refresh(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	if _valid(c):
		fx.later(0.3, func():
			if _valid(c):
				var e := _ride("skadi_glide_refresh", c, false, false)
				e.global_position = _ground(c.global_position))


# ----------------------------------------------------------------------- events

func handle(kind: String, data: Dictionary) -> bool:
	match kind:
		"CastStarted":
			if _is_skadi(data.get("Caster")):
				_cast_started(data)
			return false
		"ChargeStarted":
			_charge_started(data)
			return true
		"ChargeEnded":
			_charge_ended(data)
			return true
		"ProjectileSpawned":
			return _projectile(data)
		"ProjectileEnded":
			return _projectile_ended(data)
		"Damage":
			_damage(data)
			return false
		"Chill":
			_chill(data)
			return true
		"Frozen":
			_frozen_status(data)
			return true
		"ShardThrown":
			_shard_thrown(data)
			return true
		"ShardLanded":
			_shard_landed(data)
			return true
		"SentinelSummoned":
			_sentinel(data)
			return true
		"SentinelPeck":
			_peck(data)
			return true
		"SentinelEnded":
			_sentinel_ended(data)
			return true
		"IceTrail":
			_ice_trail(data)
			return true
		"JavelinPrimed":
			_javelin_primed(data)
			return true
		"BlizzardStarted":
			_blizzard(data)
			return true
		"BlizzardTick":
			return true
		"BlizzardEnded":
			_blizzard_ended(data)
			return true
		"GlideRefresh":
			_glide_refresh(data)
			return true
		"Dash":
			return _dash(data)
		"Interrupted", "CastCancelled":
			if _channels.has(int(data.get("Target", 0))):
				_channel_broken(data)
			return false
		"StatusApplied":
			# her Frozen draws the ice block (the plain Stunned under it has no event)
			return data.get("Status") == "Frozen"
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				fx.set_glow(target, "SkadiFrozen")
				var f = _frozen.get(target.cid)
				if _live(f):
					f.queue_free()
				_frozen.erase(target.cid)
				_chill({"Target": target.cid, "Stacks": 0})
				_charge_ended({"Caster": target.cid, "Reason": "Died"})
				if _owls.has(target.cid):
					return true # the owl's end is SentinelEnded
			return false
	return false
