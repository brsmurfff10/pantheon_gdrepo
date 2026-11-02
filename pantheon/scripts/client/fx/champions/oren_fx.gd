class_name OrenFx
extends RefCounted
## Oren, the Inkblade: his kit drawn with the Blender exports (res://assets/vfx/oren_*, made by
## myth_gamedev/vfx/oren_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at
## 1 stud = 1/3 m). Everything is a sumi-e brush stroke (painted head-first, drying from the tail) with ink drops,
## splatter and vermilion seals.
##   His model (oren_model) has its right arm (ORN_*_Shoulder) and his brush-sword (ORN_*_Sword) posed here every
##   frame from the kit's own pose maths (build.py pose_vecs: arm + blade + edge directions, Blender axes): the
##   three combo cuts, the guard, the lunge, the point, the iai draw. The cut strokes play anchored at his feet.
##   Ink strokes ride the enemies (the replicated InkStrokes count, InkStroke events): 1 -> 2 -> 3 marks, all
##   igniting vermilion at 3, drying away when they lapse or are sealed.
##   Statuses ride the real bodies (widened WRAP round them): the stun's orbiting tomoe drops, the wading ink
##   coat of the pool's slow, the seal print.
## Heavy clips (the ink pool ~140 pieces, the glyph ~70) are pooled per Oren in the world (instanced ahead, idle).
## Server events: scripts/server/oren_service.gd + the generic CastStarted / ConeStrike / CounterStarted /
## Countered / Dash / StatusApplied.

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const FPS := 30.0
const WRAP := 1.35 # body-riding pieces widened round the real bodies (the kit wraps a slim capsule)
const LUNGE_LEN := 3.0 # the lunge / return segments (kit units)
const STEP_LEN := 7.0 / 3.0
const DASH_LEN := 1.7229 # the riposte dash segment
const HIT_BACK := 0.22 * S # the hit pieces are authored 0.22 kit units in front of the enemy
const MARK_OUT := 24.0
const STUN_OUT := 30.0
const WADE_OUT := 30.0
const STATUE_OUT := 58.0
const SLASH_OUT := 27.0
const POOL_OUT := 95.0
const VERMILION := Color(1.0, 0.36, 0.15)
const PAPER := Color(1.0, 0.97, 0.9)
const INK := Color(0.05, 0.06, 0.09)

var fx: FxWorld
var ready := false
var FLOOR := 0.0

var _runs: Array = [] # {Fx, Until, Out}
var _marks: Dictionary = {} # target cid -> {Count, Hot, Fx: [ToonEffect]}
var _stances: Dictionary = {} # caster cid -> enso clip
var _statues: Dictionary = {} # caster cid -> {Fx, At, Until}
var _finals: Dictionary = {} # caster cid -> {Slashes: [ToonEffect], Hidden: true}
var _stuns: Dictionary = {} # target cid -> run
var _coats: Dictionary = {} # target cid -> {Fx, Until}
var _poses: Dictionary = {} # cid -> {Fn: Callable(t) -> pose, Start, Len, Last, Blend}
## Pools: the ink pool and the glyph are the heavy clips (instancing one mid-fight cost a frame spike).
var _pool_pool: Array = []
var _glyph_pool: Array = []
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


# ----------------------------------------------------------------------- clips

func _play(id: String, at: Vector3, aim := Vector3(1, 0, 0), scale = S) -> ToonEffect:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	return ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)


## A segment clip (authored from the origin along +X for `authored` kit units) stretched from -> to.
func _segment(id: String, from: Vector3, to: Vector3, authored: float) -> ToonEffect:
	var travel := _ground(to) - _ground(from)
	var stretch := clampf(travel.length() / (authored * S), 0.25, 3.0)
	return _play(id, _ground(from), travel, Vector3(stretch * S, S, S))


## A clip riding a body (statuses, marks), held in its loop until `seconds` from now, then on to `out`.
func _ride(id: String, c: Combatant, seconds := -1.0, out := -1.0) -> ToonEffect:
	var e := _play(id, _ground(c.global_position), c.facing(), Vector3(S * WRAP, S, S * WRAP))
	e.follow = c
	if seconds > 0.0:
		e.looping = true
		_runs.append({"Fx": e, "Until": _now() + seconds, "Out": out})
	return e


## Ends a looping clip now: on to its outro frame (or just out of the loop).
func _end(e, out := -1.0) -> void:
	if not _live(e):
		return
	e.looping = false
	if out > 0.0 and e.current_frame() < out:
		e.start_frame = out
	for i in range(_runs.size() - 1, -1, -1):
		if _runs[i].Fx == e:
			_runs.remove_at(i)


## A pooled heavy clip: instanced ahead, hidden and disabled; rewound and shown when taken, back when it ends.
func _pooled(id: String, list: Array) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "OrnFX_%s" % id
	e.free_on_finish = false
	e.fix_billboards = true
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	e.visible = false
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.finished.connect(func():
		e.visible = false
		e.process_mode = Node.PROCESS_MODE_DISABLED
		list.append(e))
	return e


func _take(id: String, list: Array, at: Vector3, aim := Vector3(1, 0, 0)) -> ToonEffect:
	var e: ToonEffect = list.pop_back() if not list.is_empty() else _pooled(id, list)
	var d := _flat(aim)
	var yaw := atan2(-d.x, -d.z) - atan2(-1.0, 0.0)
	e.global_transform = Transform3D(Basis(UP, yaw).scaled(Vector3.ONE * S), at)
	e._done = false
	e._fired.clear()
	e.looping = false
	e.speed = 1.0
	e.start_frame = 1.0
	e.visible = true
	e.process_mode = Node.PROCESS_MODE_INHERIT
	return e


func _orens() -> int:
	var n := 0
	if fx.client == null or fx.client.world == null:
		return n
	for c in fx.client.world.combatant_list():
		if _valid(c) and c.champion_id == "Oren":
			n += 1
	return n


func _fill_pools() -> void:
	var wanted := mini(_orens(), 2)
	if _pool_pool.size() < wanted:
		_pool_pool.append(_pooled("oren_pool", _pool_pool))
	if _glyph_pool.size() < mini(wanted, 1):
		_glyph_pool.append(_pooled("oren_final_glyph", _glyph_pool))


# ----------------------------------------------------------------------- the frame

func _step(_dt: float) -> void:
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
	for cid in _statues.keys():
		var st: Dictionary = _statues[cid]
		if now >= st.Until:
			_burst_statue(cid)
	for cid in _coats.keys():
		var coat: Dictionary = _coats[cid]
		if now >= coat.Until:
			_end(coat.Fx, WADE_OUT)
			_coats.erase(cid)
	if now >= _pool_check:
		_pool_check = now + 1.0
		_fill_pools()
	_step_poses()


# ----------------------------------------------------------------------- his arm + brush-sword (the model's nodes)

## The kit's pose: [arm, blade, edge] directions in his body frame, Blender axes (x forward, y left, z up).
const REST := [Vector3(0.15, -0.25, -1.0), Vector3(-0.6, -0.42, -0.52), Vector3(0.42, -0.6, 0.0)]
const READY := [Vector3(0.6, -0.15, -0.7), Vector3(0.9, -0.25, -0.2), Vector3(0.0, 0.0, -1.0)]
const GUARD := [Vector3(0.62, 0.32, 0.05), Vector3(0.12, 0.02, 1.0), Vector3(1.0, 0.0, 0.0)]
const LUNGE := [Vector3(0.95, -0.25, -0.1), Vector3(0.92, -0.38, -0.06), Vector3(0.0, 0.0, -1.0)]
const DRAW0 := [Vector3(0.45, 0.8, -0.5), Vector3(-0.8, 0.45, -0.3), Vector3(0.0, 0.0, 1.0)]
const DRAW1 := [Vector3(0.95, 0.25, -0.15), Vector3(0.97, 0.2, -0.05), Vector3(0.0, 0.0, 1.0)]
const SHOULDER_R := Vector3(0.0, -0.23, 1.37) # Blender, body frame
const ARM_L := 0.58


static func _b2g(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, -v.y)


static func _arm_for(bd: Vector3, push := Vector3(0.55, 0.0, -0.35)) -> Vector3:
	return (bd.normalized() + push).normalized()


static func _cut(step: int, t: float) -> Array:
	match step:
		2:
			var th := deg_to_rad(85.0 - 195.0 * t)
			var bd := Vector3(cos(th), sin(th), -0.32 + 0.44 * t)
			return [_arm_for(bd), bd, Vector3(sin(th), -cos(th), 0.45)]
		3:
			var ph := deg_to_rad(118.0 - 168.0 * t)
			var bd := Vector3(cos(ph), -0.05, sin(ph))
			return [_arm_for(bd), bd, Vector3(sin(ph), 0.0, -cos(ph))]
	var th1 := deg_to_rad(-110.0 + 190.0 * t)
	var bd1 := Vector3(cos(th1), sin(th1), -0.12)
	return [_arm_for(bd1), bd1, Vector3(-sin(th1), cos(th1), 0.0)]


static func _counter_cut(t: float) -> Array:
	var a0 := Vector3(0.25, 0.8, 0.55).normalized()
	var a1 := Vector3(0.55, -0.82, -0.35).normalized()
	var a := a0.lerp(a1, t).normalized()
	var e := a0.lerp(a1, minf(1.0, t + 0.05)).normalized() - a
	return [_arm_for(a), a, e if e.length() > 0.001 else Vector3(0.1, -0.8, -0.5)]


static func _point(local_dir: Vector3, up := 0.75) -> Array:
	var bd := Vector3(local_dir.x, local_dir.y, 0.0).normalized() + Vector3(0, 0, up)
	return [_arm_for(bd, Vector3(0.3, 0.0, -0.1)), bd, Vector3(0, 0, 1)]


static func _lerp_pose(a: Array, b: Array, t: float) -> Array:
	return [a[0].normalized().lerp(b[0].normalized(), t), a[1].normalized().lerp(b[1].normalized(), t), a[2].normalized().lerp(b[2].normalized(), t)]


func _model_nodes(c: Combatant) -> Array:
	if not _valid(c) or c.body == null:
		return []
	var model: Node = c.body.get_node_or_null("ToonBody")
	if model == null:
		return []
	var shoulder := model.find_child("*_Shoulder", true, false) as Node3D
	var sword := model.find_child("*_Sword", true, false) as Node3D
	return [shoulder, sword] if shoulder != null and sword != null else []


## Poses the model's arm and sword: the kit's pose_vecs, mapped Blender -> glTF axes.
func _apply_pose(c: Combatant, pose: Array) -> void:
	var nodes := _model_nodes(c)
	if nodes.is_empty():
		return
	var arm: Vector3 = pose[0].normalized()
	var bd: Vector3 = pose[1].normalized()
	var edge: Vector3 = pose[2]
	(nodes[0] as Node3D).quaternion = Quaternion(Vector3(0, -1, 0), _b2g(arm))
	var hand := SHOULDER_R + arm * ARM_L
	var x := edge - bd * edge.dot(bd)
	x = x.normalized() if x.length() > 0.0001 else bd.cross(Vector3.UP).normalized()
	var y := bd.cross(x)
	(nodes[1] as Node3D).transform = Transform3D(Basis(_b2g(x), _b2g(bd), -_b2g(y)), _b2g(hand))


## A pose animation on `c`: fn(t seconds) -> pose for `seconds`, then a short blend back to rest.
func _animate(c, fn: Callable, seconds: float) -> void:
	if not _valid(c):
		return
	_poses[c.cid] = {"Fn": fn, "Start": _now(), "Len": seconds, "Last": fn.call(0.0)}


func _hold(c, pose: Array, seconds: float) -> void:
	_animate(c, func(_t): return pose, seconds)


func _step_poses() -> void:
	var now := _now()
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
			var u := clampf((t - float(p.Len)) / 0.22, 0.0, 1.0)
			_apply_pose(c, _lerp_pose(p.Last, REST, u * u * (3.0 - 2.0 * u)))
			if u >= 1.0:
				_poses.erase(cid)


## The aim direction in his body frame (Blender axes: x forward, y left).
static func _local(c: Combatant, world_dir: Vector3) -> Vector3:
	var f := _flat(c.facing())
	var d := _flat(world_dir)
	var left := UP.cross(f) # Godot: forward f, up y; his left
	return Vector3(d.dot(f), d.dot(left), 0.0)


# ----------------------------------------------------------------------- LMB Brushstroke

func _cast_started(data: Dictionary) -> bool:
	var caster := fx.combatant(data.get("Caster"))
	if not _valid(caster):
		return false
	match str(data.get("AbilityId", "")):
		"OrenBrushstroke":
			var step := clampi(int(data.get("ComboStep", 1)), 1, 3)
			var wind := _cut(step, 0.0)
			var from: Array = REST if not _poses.has(caster.cid) else _poses[caster.cid].Last
			var dur := float(data.get("Duration", 0.13))
			_animate(caster, func(t): return _lerp_pose(from, wind, clampf(t / maxf(dur, 0.05), 0.0, 1.0)), dur + 0.05)
			return true
		"Seal":
			var aim := _local(caster, (data.get("TargetPoint", caster.global_position) as Vector3) - caster.global_position)
			_animate(caster, func(t): return _lerp_pose(READY, _point(aim, 0.25 + 0.5 * clampf(t / 0.15, 0.0, 1.0)), clampf(t / 0.1, 0.0, 1.0)), 0.6)
			return true
		"FinalCalligraphy":
			_animate(caster, func(t): return DRAW0 if t < 0.3 else _lerp_pose(DRAW0, DRAW1, clampf((t - 0.3) / 0.08, 0.0, 1.0)), 0.45)
			var e := _play("oren_final_windup", _ground(caster.global_position), caster.facing())
			e.follow = caster
			fx.shake(_ground(caster.global_position), 0.15, 0.3)
			return true
	return false


func _cone_strike(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "OrenBrushstroke":
		return false
	var caster := fx.combatant(data.get("Caster"))
	var step := clampi(int(data.get("ComboStep", 1)), 1, 3)
	var dir := _flat(data.get("Direction", Vector3(0, 0, -1)))
	var origin: Vector3 = data.get("Origin", caster.global_position if _valid(caster) else Vector3.ZERO)
	if _valid(caster):
		var sweep := 0.1 if step < 3 else 0.12
		var follow := 0.14
		var end := _cut(step, 1.0)
		var after := _cut(step, 1.12)
		var swing := func(t: float) -> Array:
			if t < sweep:
				return _cut(step, t / sweep)
			return _lerp_pose(end, after, clampf((t - sweep) / follow, 0.0, 1.0))
		_animate(caster, swing, sweep + follow + 0.08)
	_play("oren_slash%d" % step, _ground(origin), dir)
	for cid in data.get("Hits", []):
		var target := fx.combatant(cid)
		if _valid(target):
			var to := _flat(target.global_position - origin)
			_play("oren_hit_big" if step == 3 else "oren_hit", _ground(target.global_position) - to * HIT_BACK, to)
			if step == 3:
				fx.shake(_ground(target.global_position), 0.12, 0.12)
	return true


# ----------------------------------------------------------------------- the ink strokes riding enemies

func _strokes(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	var cid := int(data.get("Target", 0))
	var count := clampi(int(data.get("Count", 0)), 0, 3)
	var entry: Dictionary = _marks.get(cid, {"Count": 0, "Hot": false, "Fx": []})
	_marks[cid] = entry
	if count <= 0 or not _valid(target):
		for e in entry.Fx:
			_end(e)
		_marks.erase(cid)
		return
	var hot := count >= 3
	if hot and not entry.Hot:
		for e in entry.Fx: # the plain marks give way to the ignited set
			if _live(e):
				e.queue_free()
		entry.Fx = []
		for k in range(3):
			entry.Fx.append(_mark(target, "oren_markhot%d" % k))
		entry.Hot = true
		fx.flash(target, VERMILION)
	elif not hot:
		while entry.Fx.size() < count:
			entry.Fx.append(_mark(target, "oren_mark%d" % entry.Fx.size()))
		while entry.Fx.size() > count:
			_end(entry.Fx.pop_back())
	entry.Count = count


func _mark(target: Combatant, id: String) -> ToonEffect:
	var e := _play(id, _ground(target.global_position), target.facing(), Vector3(S * WRAP, S, S * WRAP))
	e.follow = target
	e.looping = true
	return e


# ----------------------------------------------------------------------- RMB Riposte

func _counter_started(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "Riposte":
		return false
	var caster := fx.combatant(data.get("Caster"))
	if not _valid(caster):
		return true
	_hold(caster, GUARD, float(data.get("Duration", 0.6)))
	var old = _stances.get(caster.cid)
	if _live(old):
		old.queue_free()
	var e := _play("oren_enso", _ground(caster.global_position), caster.facing())
	e.follow = caster
	_stances[caster.cid] = e
	return true


func _countered(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "Riposte":
		return false
	var caster := fx.combatant(data.get("Target"))
	var attacker := fx.combatant(data.get("Attacker"))
	if data.get("First", true) == false or not _valid(caster):
		return true
	var e = _stances.get(caster.cid)
	if _live(e):
		e.queue_free()
	_stances.erase(caster.cid)
	_play("oren_clash", _ground(caster.global_position), caster.facing())
	if _valid(attacker):
		fx.flash(attacker, PAPER)
	fx.shake(_ground(caster.global_position), 0.2, 0.15)
	return true


func _riposte(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var target := fx.combatant(data.get("Target"))
	if not data.get("InRange", false):
		return
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var aim: Vector3 = (target.global_position - to) if _valid(target) else (to - from)
	if Geo.flat(to - from).length() > 0.5:
		_segment("oren_riposte_dash", from, to, DASH_LEN)
	_play("oren_riposte_cut", _ground(to), aim)
	if _valid(caster):
		_animate(caster, func(t): return _counter_cut(clampf(t / 0.1, 0.0, 1.0)), 0.3)
	if _valid(target):
		fx.flash(target, PAPER)
		fx.shake(_ground(target.global_position), 0.25, 0.18)


# ----------------------------------------------------------------------- Q Ink Lunge

func _lunge(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var cid := int(data.get("Caster", 0))
	if data.get("Teleport", false):
		# the recast: snap back along the return stroke, the statue bursts where he lands
		_segment("oren_lunge_return", from, to, LUNGE_LEN)
		_burst_statue(cid)
		return
	var startup := float(data.get("Startup", 0.04))
	fx.later(maxf(startup - 1.0 / FPS, 0.0), func(): _segment("oren_lunge", from, to, LUNGE_LEN))
	_burst_statue(cid)
	var st := _play("oren_statue", _ground(from), to - from)
	st.looping = true
	_statues[cid] = {"Fx": st, "At": _ground(from), "Until": _now() + 3.0 + startup}
	if _valid(caster):
		_hold(caster, LUNGE, startup + float(data.get("Duration", 0.16)) + 0.15)


func _burst_statue(cid: int) -> void:
	var st = _statues.get(cid)
	if st == null:
		return
	_statues.erase(cid)
	_end(st.Fx, STATUE_OUT)
	_play("oren_lunge_burst", st.At)


# ----------------------------------------------------------------------- E Seal

func _sealed(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	var at: Vector3 = target.global_position if _valid(target) else data.get("Position", Vector3.ZERO)
	var caster := fx.combatant(data.get("Caster"))
	var aim := _flat(at - caster.global_position) if _valid(caster) else Vector3(1, 0, 0)
	var big := int(data.get("Strokes", 0)) >= 3
	var e := _play("oren_seal_big" if big else "oren_seal_small", _ground(at), aim)
	e.start_frame = 4.0 if big else 2.0 # the gameplay has landed: the stamp is already coming down
	if _valid(target):
		fx.later(0.1, func():
			if _valid(target):
				fx.flash(target, PAPER if big else VERMILION))
		if data.get("Stunned", false):
			var b := _ride("oren_brand", target)
			b.follow = target
		fx.shake(_ground(at), 0.3 if big else 0.15, 0.2)


# ----------------------------------------------------------------------- R Final Calligraphy

func _set_hidden(c, hidden: bool) -> void:
	if not _valid(c) or c.body == null:
		return
	var model: Node = c.body.get_node_or_null("ToonBody")
	if model != null:
		model.visible = not hidden


func _final_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	_finals[cid] = {"Slashes": [], "Origin": data.get("Origin", Vector3.ZERO)}
	if _valid(caster):
		_set_hidden(caster, true)
		var vanish := _play("oren_step_reform", _ground(caster.global_position))
		vanish.start_frame = 2.0
	var total := float(data.get("Flicker", 0.12)) * (data.get("Targets", []) as Array).size() + float(data.get("Freeze", 0.4))
	fx.later(total + 0.5, func():
		var c := fx.combatant(cid)
		_set_hidden(c, false))


func _final_flicker(data: Dictionary) -> void:
	var run = _finals.get(int(data.get("Caster", 0)))
	var at: Vector3 = data.get("Position", Vector3.ZERO)
	var from: Vector3 = data.get("From", at)
	var e := _play("oren_final_slash", _ground(at), at - from)
	e.looping = true
	if run != null:
		run.Slashes.append(e)
	_runs.append({"Fx": e, "Until": _now() + 3.0, "Out": SLASH_OUT}) # (a safety net: the completion ends them)


func _final_completed(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	var run = _finals.get(cid)
	_finals.erase(cid)
	var caster := fx.combatant(cid)
	var origin: Vector3 = data.get("Origin", caster.global_position if _valid(caster) else Vector3.ZERO)
	if run != null:
		for e in run.Slashes:
			_end(e, SLASH_OUT)
	_set_hidden(caster, false)
	if _valid(caster):
		_animate(caster, func(t): return _lerp_pose(DRAW1, READY, clampf(t / 0.3, 0.0, 1.0)), 0.5)
	var glyph := _take("oren_final_glyph", _glyph_pool, _ground(origin))
	glyph.start_frame = 2.0
	for hid in data.get("Hits", []):
		var target := fx.combatant(hid)
		if _valid(target):
			var to := _flat(target.global_position - origin)
			_play("oren_final_hit", _ground(target.global_position), to)
			fx.flash(target, PAPER)
	fx.shake(_ground(origin), 0.45, 0.35)


# ----------------------------------------------------------------------- SPACE Ink Step

func _ink_step(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	_segment("oren_step_melt", from, to, STEP_LEN)
	fx.later(float(data.get("Startup", 0.05)), func(): _play("oren_step_reform", _ground(to), to - from))
	if _valid(caster):
		_hold(caster, READY, 0.3)


func _ink_pool(data: Dictionary) -> void:
	var at := _ground(data.get("Position", Vector3.ZERO))
	var e := _take("oren_pool", _pool_pool, at)
	var r := float(data.get("Radius", 3.0)) / S # the kit pool is 1 unit across its radius
	e.scale = Vector3(S * r, S, S * r)


func _slowed(target: Combatant, duration: float) -> void:
	var coat = _coats.get(target.cid)
	if coat != null and _live(coat.Fx):
		coat.Until = _now() + duration
		return
	var e := _ride("oren_wade", target)
	e.looping = true
	_coats[target.cid] = {"Fx": e, "Until": _now() + duration}
	fx.set_glow(target, "OrenSlow", INK, 0.8, Color(0.5, 0.56, 0.7))
	var cid := target.cid
	fx.later(duration + 0.6, func():
		var c := fx.combatant(cid)
		if _valid(c) and not _coats.has(cid):
			fx.set_glow(c, "OrenSlow"))


func _stunned(target: Combatant, duration: float) -> void:
	var old = _stuns.get(target.cid)
	if _live(old):
		old.queue_free()
	_stuns[target.cid] = _ride("oren_stun", target, maxf(duration - 0.33, 0.1), STUN_OUT)
	fx.set_glow(target, "OrenStun", VERMILION, 0.82, PAPER)
	var cid := target.cid
	fx.later(duration, func():
		var c := fx.combatant(cid)
		if _valid(c):
			fx.set_glow(c, "OrenStun"))


# ----------------------------------------------------------------------- events

func handle(kind: String, data: Dictionary) -> bool:
	var ability = data.get("AbilityId")
	match kind:
		"CastStarted":
			var caster := fx.combatant(data.get("Caster"))
			if _valid(caster) and caster.champion_id == "Oren":
				_cast_started(data)
			return false # the cast bar still shows
		"ConeStrike":
			return _cone_strike(data)
		"InkStroke":
			_strokes(data)
			return true
		"CounterStarted":
			return _counter_started(data)
		"Countered":
			return _countered(data)
		"CounterEnded":
			if ability == "Riposte":
				return true
		"Riposte":
			_riposte(data)
			return true
		"Dash":
			if ability == "InkLunge":
				_lunge(data)
				return true
			if ability == "InkStep":
				_ink_step(data)
				return true
		"LungeCut":
			var target := fx.combatant(data.get("Target"))
			var caster := fx.combatant(data.get("Caster"))
			if _valid(target) and _valid(caster):
				var to := _flat(target.global_position - caster.global_position)
				_play("oren_lunge_hit", _ground(target.global_position) - to * HIT_BACK, to)
			return true
		"Sealed":
			_sealed(data)
			return true
		"SealFizzled", "FinalFizzled", "InkPoolEnded":
			return true
		"FinalStarted":
			_final_started(data)
			return true
		"FinalFlicker":
			_final_flicker(data)
			return true
		"FinalCompleted":
			_final_completed(data)
			return true
		"InkPool":
			_ink_pool(data)
			return true
		"StatusApplied":
			var source := fx.combatant(data.get("Source"))
			var target := fx.combatant(data.get("Target"))
			if _valid(target) and source != null and source.champion_id == "Oren":
				if data.get("Status") == "Stunned":
					_stunned(target, float(data.get("Duration", 1.0)))
				elif data.get("Status") == "Slowed":
					_slowed(target, float(data.get("Duration", 0.8)))
			return false # the status label still shows
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				for g in ["OrenStun", "OrenSlow", "OrenGuard"]:
					fx.set_glow(target, g)
				_strokes({"Target": target.cid, "Count": 0})
				var s = _stuns.get(target.cid)
				if _live(s):
					s.queue_free()
				_stuns.erase(target.cid)
				var coat = _coats.get(target.cid)
				if coat != null:
					_end(coat.Fx, WADE_OUT)
					_coats.erase(target.cid)
				_set_hidden(target, false)
			return false
	return false
