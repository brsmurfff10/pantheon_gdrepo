class_name KhepriFx
extends RefCounted
## Khepri, the Dunewarden: his kit drawn with the Blender exports (res://assets/vfx/khepri_*, made by
## myth_gamedev/vfx/khepri_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at
## 1 stud = 1/3 m). Sun-baked sand that flows as ribbons and hardens into sandstone, coppery bronze scarab shell,
## turquoise inlay.
##   His model (khepri_model) has both arms (KHP_*_Shoulder, *_ShoulderL) and the scarab maul (KHP_*_Maul) posed
##   here every frame from the kit's pose maths (build.py kpose_vecs: arm + haft + strike-face directions and the
##   left hand's grip weight, Blender axes): the two maul swings, the wall / sinkhole slam, the brace, the charge.
##   Sand Armour plates (attr SandArmour level) and the Dune Shell carapace ride his body, turned with his facing;
##   the allies' sand coats, the sinkhole's slow coat and the stun scarabs ride the real bodies (widened WRAP).
##   Rolling Sun: his model hides; a static bronze ball (khepri_ball) is moved, yawed and spun here, a wake beat is
##   dropped behind it every WAKE_EVERY s.
## Heavy clips (the wall ~475 pieces, the pit ~335, the ball) are pooled per Khepri in the world (instanced
## ahead, idle). The sinkhole is exported flattened (the funnel sits on the floor: Godot has no floor hole).
## Server events: scripts/server/khepri_service.gd + the generic CastStarted / ConeStrike / Dash / StatusApplied /
## ForcedMovement / ProjectileEnded / Damage.

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const FPS := 30.0
const WRAP := 1.35
const HEAD_R := 1.0
const SHOULDER_R := Vector3(0.0, -0.37, 1.43) # Blender, body frame
const SHOULDER_L := Vector3(0.0, 0.37, 1.43)
const ARM_L := 0.6
const BALL_R := 0.62 # kit units
const WAKE_EVERY := 0.1
const SURGE_LEN := 8.0 / 3.0
const RUN_LEN := 3.0
const LINK_LEN := 2.157
const ARMOUR_OUT := {1: 121.0, 2: 61.0}
const WALL_OUT := 92.0
const PIT_OUT := 61.0
const SHELL_OUT := 94.0
const ALLY_OUT := 76.0
const COAT_OUT := 30.0
const STUN_OUT := 30.0
const SAND := Color(0.95, 0.78, 0.5)
const BRONZE := Color(0.9, 0.45, 0.2)
const TURQ := Color(0.35, 0.95, 0.8)
const IVORY := Color(1.0, 0.95, 0.82)

## Kit poses: [arm, haft, strike face, left-hand grip weight] in his body frame (Blender axes: x forward, y left).
const REST := [Vector3(0.36, -0.1, -0.93), Vector3(0.61, -0.14, -0.78), Vector3(0.0, -1.0, 0.0), 0.0]
const READY := [Vector3(0.5, -0.1, -0.86), Vector3(0.35, 0.15, 0.92), Vector3(1.0, 0.0, 0.0), 1.0]
const WIND1 := [Vector3(0.1, -0.6, -0.7), Vector3(-0.5, -0.7, 0.5), Vector3(-0.3, 1.0, 0.0), 1.0]
const RAISE := [Vector3(0.55, -0.05, -0.2), Vector3(0.1, 0.1, 1.0), Vector3(1.0, 0.0, 0.0), 1.0]
const SLAM := [Vector3(0.85, -0.1, -0.45), Vector3(0.8, 0.12, -0.6), Vector3(0.6, 0.0, 0.8), 1.0]
const BRACE := [Vector3(0.42, -0.05, -0.9), Vector3(0.62, -0.12, -0.78), Vector3(0.0, -1.0, 0.0), 0.6]
const CHARGE := [Vector3(0.45, -0.15, 0.2), Vector3(-0.35, 0.05, 0.94), Vector3(1.0, 0.0, 0.3), 1.0]

var fx: FxWorld
var ready := false
var FLOOR := 0.0

var _runs: Array = [] # {Fx, Until, Out}
var _riders: Array = [] # {Fx, C, Scale}: turned with the body's facing every frame
var _poses: Dictionary = {} # cid -> {Fn, Start, Len, Last}
var _armour: Dictionary = {} # cid -> {1: ToonEffect, 2: ToonEffect}
var _shells: Dictionary = {} # cid -> {Fx, Allies: [ToonEffect]}
var _walls: Dictionary = {} # id -> {Fx, Arc}
var _pits: Dictionary = {} # id -> ToonEffect
var _rolls: Dictionary = {} # cid -> {Ball, Spin, Dist, Last, WakeAt}
var _coats: Dictionary = {} # target cid -> {Fx, Until}
var _stuns: Dictionary = {} # target cid -> ToonEffect
var _tosses: Array = [] # {C, Start, Len}
var _pings: Dictionary = {} # cid -> next allowed time
var _surges: Dictionary = {} # caster cid -> until (the carry pins whoever is forced meanwhile)
var _wall_pool: Array = []
var _pit_pool: Array = []
var _ball_pool: Array = []
var _wake_ring: Array = []
var _wake_next := 0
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


func _is_khepri(cid) -> bool:
	var c := fx.combatant(cid)
	return _valid(c) and c.champion_id == "Khepri"


# ----------------------------------------------------------------------- clips

func _play(id: String, at: Vector3, aim := Vector3(1, 0, 0), scale = S) -> ToonEffect:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	return ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)


func _segment(id: String, from: Vector3, to: Vector3, authored: float) -> ToonEffect:
	var travel := _ground(to) - _ground(from)
	var stretch := clampf(travel.length() / (authored * S), 0.25, 3.0)
	return _play(id, _ground(from), travel, Vector3(stretch * S, S, S))


## A clip riding a body, turned with its facing (his plates, his shell) or widened round it (statuses).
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


func _pooled(id: String, list: Array) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "KhpFX_%s" % id
	e.free_on_finish = false
	e.fix_billboards = true
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	e.visible = false
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.finished.connect(func():
		if e.has_meta("keep"): # the ball: stays up (static) until the roll ends
			return
		_park(e, list))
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
	e._done = false
	e._fired.clear()
	e.looping = false
	e.speed = 1.0
	e.start_frame = 1.0
	e.visible = true
	e.process_mode = Node.PROCESS_MODE_INHERIT
	return e


func _khepris() -> int:
	var n := 0
	if fx.client == null or fx.client.world == null:
		return n
	for c in fx.client.world.combatant_list():
		if _valid(c) and c.champion_id == "Khepri":
			n += 1
	return n


func _fill_pools() -> void:
	var wanted := mini(_khepris(), 2)
	if wanted <= 0:
		return
	if _wall_pool.size() + _walls.size() < wanted:
		_wall_pool.append(_pooled("khepri_wall", _wall_pool))
	elif _pit_pool.size() + _pits.size() < wanted:
		_pit_pool.append(_pooled("khepri_sink_pit", _pit_pool))
	elif _ball_pool.size() + _rolls.size() < wanted:
		var b := _pooled("khepri_ball", _ball_pool)
		b.set_meta("keep", true)
		_ball_pool.append(b)
	elif _wake_ring.size() < 24:
		_wake_ring.append(_pooled("khepri_roll_wake", []))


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
	for cid in _coats.keys():
		if now >= float(_coats[cid].Until):
			_end(_coats[cid].Fx, COAT_OUT)
			_coats.erase(cid)
	for i in range(_tosses.size() - 1, -1, -1):
		var tos: Dictionary = _tosses[i]
		var c = tos.C
		var u: float = (now - float(tos.Start)) / float(tos.Len)
		if not _valid(c) or u >= 1.0:
			if _valid(c):
				c.lift = 0.0
			_tosses.remove_at(i)
			continue
		c.lift = 2.2 * sin(PI * u)
	for cid in _rolls.keys():
		_step_roll(int(cid), dt)
	if now >= _pool_check:
		_pool_check = now + 0.5
		_fill_pools()
	_step_poses()


# ----------------------------------------------------------------------- his arms + maul (the model's nodes)

static func _b2g(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, -v.y)


static func _m1(t: float) -> Array:
	var th := deg_to_rad(-135.0 + 195.0 * t)
	var bd := Vector3(cos(th), sin(th), 0.0)
	return [(bd + Vector3(0.45, 0.0, -0.32)).normalized(), bd, Vector3(-sin(th), cos(th), 0.0), 1.0]


static func _m2(t: float) -> Array:
	var ph := deg_to_rad(112.0 - 164.0 * t)
	var bd := Vector3(cos(ph), 0.1, sin(ph))
	return [(bd + Vector3(0.5, 0.0, -0.3)).normalized(), bd, Vector3(sin(ph), 0.0, -cos(ph)), 1.0]


static func _lerp_pose(a: Array, b: Array, t: float) -> Array:
	return [(a[0] as Vector3).normalized().lerp((b[0] as Vector3).normalized(), t), (a[1] as Vector3).normalized().lerp((b[1] as Vector3).normalized(), t),
		(a[2] as Vector3).normalized().lerp((b[2] as Vector3).normalized(), t), lerpf(float(a[3]), float(b[3]), t)]


func _model(c) -> Node3D:
	if not _valid(c) or c.body == null:
		return null
	return c.body.get_node_or_null("ToonBody") as Node3D


func _model_nodes(c: Combatant) -> Array:
	var model := _model(c)
	if model == null:
		return []
	var right := model.find_child("*_Shoulder", true, false) as Node3D
	var left := model.find_child("*_ShoulderL", true, false) as Node3D
	var maul := model.find_child("*_Maul", true, false) as Node3D
	return [right, left, maul] if right != null and left != null and maul != null else []


## Poses the model's arms and maul: the kit's kpose_vecs, mapped Blender -> glTF axes.
func _apply_pose(c: Combatant, pose: Array) -> void:
	var nodes := _model_nodes(c)
	if nodes.is_empty():
		return
	var arm: Vector3 = (pose[0] as Vector3).normalized()
	var bd: Vector3 = (pose[1] as Vector3).normalized()
	var edge: Vector3 = pose[2]
	var two := float(pose[3])
	(nodes[0] as Node3D).quaternion = Quaternion(Vector3(0, -1, 0), _b2g(arm))
	var hand := SHOULDER_R + arm * ARM_L
	var tgt := (hand + bd * 0.28 - SHOULDER_L).normalized()
	var hang := Vector3(0.12, 0.12, -1.0).normalized()
	var dl := hang.lerp(tgt, two).normalized()
	(nodes[1] as Node3D).quaternion = Quaternion(Vector3(0, -1, 0), _b2g(dl))
	var x := edge - bd * edge.dot(bd)
	x = x.normalized() if x.length() > 0.0001 else bd.cross(Vector3(0, 0, 1)).normalized()
	var y := bd.cross(x)
	(nodes[2] as Node3D).transform = Transform3D(Basis(_b2g(x), _b2g(bd), -_b2g(y)), _b2g(hand))


func _animate(c, fn: Callable, seconds: float) -> void:
	if not _valid(c):
		return
	_poses[c.cid] = {"Fn": fn, "Start": _now(), "Len": seconds, "Last": fn.call(0.0)}


func _ease_to(c, pose: Array, seconds: float, hold: float) -> void:
	if not _valid(c):
		return
	var from: Array = REST if not _poses.has(c.cid) else _poses[c.cid].Last
	_animate(c, func(t): return _lerp_pose(from, pose, clampf(t / maxf(seconds, 0.03), 0.0, 1.0)), seconds + hold)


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
			var u := clampf((t - float(p.Len)) / 0.3, 0.0, 1.0)
			_apply_pose(c, _lerp_pose(p.Last, REST, u * u * (3.0 - 2.0 * u)))
			if u >= 1.0:
				_poses.erase(cid)


func _set_hidden(c, hidden: bool) -> void:
	var model := _model(c)
	if model != null:
		model.visible = not hidden


# ----------------------------------------------------------------------- LMB Scarab Maul

func _cast_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var dur := float(data.get("Duration", 0.3))
	match str(data.get("AbilityId", "")):
		"ScarabMaul":
			var step := clampi(int(data.get("ComboStep", 1)), 1, 2)
			_ease_to(caster, WIND1 if step == 1 else _m2(0.0), dur, 0.1)
		"Sandwall", "Sinkhole":
			_ease_to(caster, RAISE, dur, 0.1)


func _cone_strike(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "ScarabMaul":
		return false
	var caster := fx.combatant(data.get("Caster"))
	var step := clampi(int(data.get("ComboStep", 1)), 1, 2)
	var dir := _flat(data.get("Direction", Vector3(0, 0, -1)))
	var origin: Vector3 = data.get("Origin", caster.global_position if _valid(caster) else Vector3.ZERO)
	if _valid(caster):
		var sweep := 0.13
		var swing := func(t: float) -> Array:
			if step == 1:
				return _m1(clampf(t / sweep, 0.0, 1.12))
			return _m2(clampf(t / sweep, 0.0, 1.0))
		_animate(caster, swing, sweep + 0.25)
	_play("khepri_slash%d" % step, _ground(origin), dir)
	for cid in data.get("Hits", []):
		var target := fx.combatant(cid)
		if _valid(target):
			var to := _flat(target.global_position - origin)
			_play("khepri_hit_big" if step == 2 else "khepri_hit", _ground(target.global_position) - to * 0.26 * S, to)
			fx.flash(target, IVORY)
	if step == 2:
		_play("khepri_slam", _ground(origin) + dir * 1.1 * S, dir)
		fx.shake(_ground(origin) + dir * 3.0, 0.25, 0.2)
	return true


# ----------------------------------------------------------------------- Sand Armour

func _sand_armour(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	var level := int(data.get("Level", 0))
	var set_: Dictionary = _armour.get(cid, {})
	_armour[cid] = set_
	for lv in [1, 2]:
		var e = set_.get(lv)
		if level >= lv and not _live(e) and _valid(c):
			set_[lv] = _ride("khepri_armour%d" % lv, c)
		elif level < lv and _live(e):
			_end(e, ARMOUR_OUT[lv])
			set_.erase(lv)
			if _valid(c):
				fx.flash(c, SAND)


# ----------------------------------------------------------------------- RMB Sandwall

func _sandwall(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var at := _ground(data.get("Position", Vector3.ZERO))
	var aim: Vector3 = data.get("Direction", Vector3(1, 0, 0))
	var e := _take("khepri_wall", _wall_pool, at, aim)
	e.looping = true
	_walls[int(data.Id)] = {"Fx": e, "Arc": {"Centre": data.get("Centre", at), "Radius": float(data.get("Radius", 6.0)),
		"From": float(data.get("From", 0.0)), "To": float(data.get("To", 0.0))}}
	if _valid(caster):
		_segment("khepri_wall_run", caster.global_position + aim * 3.0, at, RUN_LEN)
		_animate(caster, func(t): return _lerp_pose(RAISE, SLAM, clampf(t / 0.08, 0.0, 1.0)), 0.4)
	fx.shake(at, 0.3, 0.25)


func _sandwall_lowered(data: Dictionary) -> void:
	var entry = _walls.get(int(data.Id))
	_walls.erase(int(data.Id))
	if entry != null and _live(entry.Fx):
		_end(entry.Fx, WALL_OUT)


func _wall_struck(data: Dictionary) -> bool:
	if _walls.is_empty() or str(data.get("Reason", "")) != "Wall":
		return false
	var at: Vector3 = data.get("Position", Vector3.ZERO)
	for entry in _walls.values():
		if KhepriService.on_arc(entry.Arc, at, 1.8):
			var out := _flat(at - (entry.Arc.Centre as Vector3))
			var outside := Geo.flat(at - (entry.Arc.Centre as Vector3)).length() > float(entry.Arc.Radius)
			_play("khepri_wall_hit", _ground(at), out if outside else -out)
			return false # the generic impact still pops
	return false


func _knocked_up(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	_play("khepri_knockup", _ground(target.global_position), target.facing())
	_tosses.append({"C": target, "Start": _now(), "Len": float(data.get("Duration", 0.5))})
	fx.flash(target, IVORY)


# ----------------------------------------------------------------------- Q Dune Shell

func _dune_shell(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	_shell_ended({"Caster": cid})
	if not _valid(caster):
		return
	var entry := {"Fx": _ride("khepri_shell", caster), "Allies": []}
	_shells[cid] = entry
	_ease_to(caster, BRACE, 0.1, float(data.get("Duration", 3.0)))
	fx.shake(_ground(caster.global_position), 0.15, 0.15)
	for aid in data.get("Allies", []):
		var ally := fx.combatant(aid)
		if not _valid(ally):
			continue
		_segment("khepri_shell_link", caster.global_position, ally.global_position, LINK_LEN)
		var who := ally
		fx.later(0.12, func():
			if _valid(who) and _shells.get(cid) == entry:
				entry.Allies.append(_ride("khepri_shell_ally", who, true)))


func _shell_ended(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	var entry = _shells.get(cid)
	_shells.erase(cid)
	if entry == null:
		return
	_end(entry.Fx, SHELL_OUT)
	for e in entry.Allies:
		_end(e, ALLY_OUT)


func _damaged(data: Dictionary) -> void:
	var cid := int(data.get("Target", 0))
	if not _shells.has(cid) or float(data.get("Amount", 0.0)) <= 0.0 or _now() < float(_pings.get(cid, 0.0)):
		return
	_pings[cid] = _now() + 0.3
	var target := fx.combatant(cid)
	var source := fx.combatant(data.get("Source"))
	if not _valid(target):
		return
	var from := _flat((source.global_position if _valid(source) else target.global_position + target.facing()) - target.global_position)
	_play("khepri_shell_ping", _ground(target.global_position) + from * 1.4, from)


# ----------------------------------------------------------------------- E Sinkhole

func _sinkhole_marked(data: Dictionary) -> void:
	var at := _ground(data.get("Position", Vector3.ZERO))
	var r := float(data.get("Radius", 5.0)) / 5.0
	_play("khepri_sink_tel", at, Vector3(1, 0, 0), Vector3(S * r, S, S * r))
	var caster := fx.combatant(data.get("Caster"))
	if _valid(caster):
		_animate(caster, func(t): return _lerp_pose(RAISE, SLAM, clampf(t / 0.08, 0.0, 1.0)), 0.45)


func _sinkhole_opened(data: Dictionary) -> void:
	var at := _ground(data.get("Position", Vector3.ZERO))
	var r := float(data.get("Radius", 5.0)) / 5.0
	var e := _take("khepri_sink_pit", _pit_pool, at, Vector3(1, 0, 0), Vector3(S * r, S, S * r))
	e.looping = true
	_pits[int(data.Id)] = e
	fx.shake(at, 0.35, 0.3)


func _sinkhole_closed(data: Dictionary) -> void:
	var e = _pits.get(int(data.Id))
	_pits.erase(int(data.Id))
	_end(e, PIT_OUT)


func _slowed(target: Combatant, duration: float) -> void:
	var coat = _coats.get(target.cid)
	if coat != null and _live(coat.Fx):
		coat.Until = maxf(float(coat.Until), _now() + duration)
		return
	_coats[target.cid] = {"Fx": _ride("khepri_sand_coat", target, true), "Until": _now() + duration}


func _stunned(target: Combatant, duration: float) -> void:
	var old = _stuns.get(target.cid)
	if _live(old):
		old.queue_free()
	var e := _ride("khepri_stun", target, true)
	_until(e, maxf(duration - 0.33, 0.1), STUN_OUT)
	_stuns[target.cid] = e
	fx.set_glow(target, "KhepriStun", TURQ, 0.85, IVORY)
	var cid := target.cid
	fx.later(duration, func():
		var c := fx.combatant(cid)
		if _valid(c):
			fx.set_glow(c, "KhepriStun"))


# ----------------------------------------------------------------------- R Rolling Sun

func _roll_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	if not _valid(caster):
		return
	_roll_ended({"Caster": cid}, false)
	var heading := _flat(data.get("Heading", caster.facing()))
	var curl := _play("khepri_roll_curl", _ground(caster.global_position), heading)
	curl.follow = caster
	var entry := {"Ball": null, "Spin": null, "Dist": 0.0, "Last": caster.global_position, "WakeAt": _now() + 0.3}
	_rolls[cid] = entry
	fx.later(0.3, func():
		if _rolls.get(cid) != entry or not _valid(caster):
			return
		_set_hidden(caster, true)
		var ball := _take("khepri_ball", _ball_pool, _ground(caster.global_position), caster.facing())
		entry.Ball = ball
		entry.Spin = ball.find_child("*_BallSpin", true, false)
		entry.Last = caster.global_position)


func _step_roll(cid: int, _dt: float) -> void:
	var entry: Dictionary = _rolls[cid]
	var c := fx.combatant(cid)
	if not _valid(c):
		_roll_ended({"Caster": cid}, false)
		return
	var ball = entry.Ball
	if not _live(ball):
		return
	var p := c.global_position
	var moved := Geo.flat(p - (entry.Last as Vector3)).length()
	entry.Last = p
	entry.Dist = float(entry.Dist) + moved
	var heading := _flat(c.facing())
	ball.global_transform = Transform3D(Basis(UP, _yaw(heading)).scaled(Vector3.ONE * S), _ground(p))
	var spin = entry.Spin
	if spin != null and is_instance_valid(spin):
		(spin as Node3D).rotation = Vector3(0, 0, -float(entry.Dist) / S / BALL_R)
	if _now() >= float(entry.WakeAt) and moved > 0.0:
		entry.WakeAt = _now() + WAKE_EVERY
		_wake(_ground(p), heading)


func _wake(at: Vector3, heading: Vector3) -> void:
	if _wake_ring.is_empty():
		_play("khepri_roll_wake", at, heading)
		return
	var e: ToonEffect = _wake_ring[_wake_next % _wake_ring.size()]
	_wake_next += 1
	e.global_transform = Transform3D(Basis(UP, _yaw(heading)).scaled(Vector3.ONE * S), at)
	e._done = false
	e._fired.clear()
	e.start_frame = 1.0
	e.visible = true
	e.process_mode = Node.PROCESS_MODE_INHERIT


func _roll_hit(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var side := _flat(data.get("Direction", Vector3(1, 0, 0)))
	_play("khepri_roll_hit", _ground(target.global_position) - side * 0.6, side)
	fx.flash(target, IVORY)
	fx.shake(_ground(target.global_position), 0.35, 0.2)


func _roll_ended(data: Dictionary, unfurl := true) -> void:
	var cid := int(data.get("Caster", 0))
	var entry = _rolls.get(cid)
	if entry == null:
		return
	_rolls.erase(cid)
	var c := fx.combatant(cid)
	if _live(entry.Ball):
		_park(entry.Ball, _ball_pool)
	_set_hidden(c, false)
	if unfurl and _valid(c):
		var at := _ground(data.get("Position", c.global_position))
		_play("khepri_roll_unfurl", at, _flat(data.get("Heading", c.facing())))
		_ease_to(c, BRACE, 0.05, 0.3)
		fx.shake(at, 0.25, 0.2)


# ----------------------------------------------------------------------- SPACE Sand Surge

func _surge(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.03))
	var duration := float(data.get("Duration", 0.27))
	_surges[cid] = _now() + startup + duration + 0.2
	fx.later(maxf(startup - 1.0 / FPS, 0.0), func(): _segment("khepri_surge", from, to, SURGE_LEN))
	if _valid(caster):
		var d := startup + duration
		_animate(caster, func(t): return CHARGE if t < d else _lerp_pose(CHARGE, SLAM, clampf((t - d) / 0.08, 0.0, 1.0)), d + 0.3)
	var dir := _flat(to - from)
	fx.later(startup + duration, func():
		_play("khepri_surge_slam", _ground(to) + dir * 2.0, dir)
		fx.shake(_ground(to), 0.3, 0.2))


func _forced(data: Dictionary) -> void:
	if _surges.is_empty():
		return
	var now := _now()
	for cid in _surges.keys():
		if now > float(_surges[cid]):
			_surges.erase(cid)
			continue
		var target := fx.combatant(data.get("Target"))
		var caster := fx.combatant(cid)
		if _valid(target) and _valid(caster) and target.team != caster.team:
			_slowed(target, float(data.get("Duration", 0.2)) + 0.4) # pinned on the crest: sand gripping the legs


# ----------------------------------------------------------------------- events

func handle(kind: String, data: Dictionary) -> bool:
	var ability = data.get("AbilityId")
	match kind:
		"CastStarted":
			if _is_khepri(data.get("Caster")):
				_cast_started(data)
			return false
		"ConeStrike":
			return _cone_strike(data)
		"SandArmour":
			_sand_armour(data)
			return true
		"SandwallRaised":
			_sandwall(data)
			return true
		"SandwallLowered":
			_sandwall_lowered(data)
			return true
		"KnockedUp":
			_knocked_up(data)
			return true
		"ProjectileEnded":
			return _wall_struck(data)
		"DuneShell":
			_dune_shell(data)
			return true
		"DuneShellEnded":
			_shell_ended(data)
			return true
		"Damage":
			_damaged(data)
			return false
		"SinkholeMarked":
			_sinkhole_marked(data)
			return true
		"SinkholeOpened":
			_sinkhole_opened(data)
			return true
		"SinkholeClosed":
			_sinkhole_closed(data)
			return true
		"RollStarted":
			_roll_started(data)
			return true
		"RollHit":
			_roll_hit(data)
			return true
		"RollEnded":
			_roll_ended(data)
			return true
		"Dash":
			if ability == "SandSurge":
				_surge(data)
				return true
		"ForcedMovement":
			_forced(data)
			return false
		"StatusApplied":
			var source := fx.combatant(data.get("Source"))
			var target := fx.combatant(data.get("Target"))
			if _valid(target) and source != null and source.champion_id == "Khepri":
				if data.get("Status") == "Stunned":
					_stunned(target, float(data.get("Duration", 0.75)))
				elif data.get("Status") == "Slowed":
					_slowed(target, float(data.get("Duration", 0.4)))
			return false
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				fx.set_glow(target, "KhepriStun")
				var s = _stuns.get(target.cid)
				if _live(s):
					s.queue_free()
				_stuns.erase(target.cid)
				var coat = _coats.get(target.cid)
				if coat != null:
					_end(coat.Fx, COAT_OUT)
					_coats.erase(target.cid)
				_sand_armour({"Caster": target.cid, "Level": 0})
				_shell_ended({"Caster": target.cid})
				_roll_ended({"Caster": target.cid}, false)
			return false
	return false
