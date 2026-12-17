class_name BrontFx
extends RefCounted
## Bront: his kit drawn with the Blender exports (res://assets/vfx/bront_*, made by
## myth_gamedev/vfx/bront_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at 1 stud = 1/3 m).
## Forged iron: steel-grey cel bands, white-hot edges, amber sparks, tan arena dust, 3D rock chunks.
##   His body is BodyAnim's (body_anim.gd poses the chop / sweep / throw / brace / leap); everything here is anchored at his
##   root + facing, the axe throw starts at BodyAnim.anchor_point(c, "Hand"). The leap's high arc is drawn here through
##   Combatant.lift (visual only: the hitbox stays on the floor; BodyAnim writes only the parts inside the ToonBody).
##   LMB  ConeStrike #1 overhead chop (bront_cleave1 + the floor bite), #2 heavy sweep (bront_cleave2); bront_hit / _hit_big
##   RMB  ProjectileSpawned: a spinning axe (bront_axe_fly, pooled, moved along the projectile); ProjectileEnded: hit ->
##        bront_axe_hit + the ricochet drop, else the axe bites the floor (bront_axe_stick)
##   Q    CounterStarted (Hold): riveted iron plates + guard coat riding him (bront_bulwark, looped for the stance);
##        Countered: bront_bulwark_ping (shots) / _block (melee)
##   E    Dash: brace, then the rush wake along the path (segment) + the bow wave riding him; Damage: the contact hit;
##        StatusApplied Stunned not caused by the Bulwark: the wall slam (bront_charge_slam) + the stun
##   R    TeamShield: the war-cry shockwaves scaled to the radius, coats on him + each ally as the wave reaches them
##   SPACE Dash: the launch + the lift arc + the meteor tails (bront_leap_meteor riding him on the way down);
##        LeapStarted: the ring of rock teeth at the landing (timed to the air time); LeapLanded: crater + shockwaves
##   Snared (the axe) / Slowed (the leap) from Bront: chains + dust (bront_snare) loosening link by link over the snare.

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const FPS := 30.0
const WRAP := 1.35
const AXE_H := 3.4 # studs above the floor the axe flies at
const LEAP_PEAK := 7.8 # studs: the arc's height
const RALLY_R := 12.0 # the authored shockwave radius (studs)
const LEAP_R := 6.25 # the authored landing radius
const RUSH_LEN := 5.25 * S # the authored rush segment (studs)
const RUSH_AUTHORED := 6.0 / FPS # the authored rush: clip frames 1 -> 7
const LEAP_AUTHORED := 27.0 / FPS # the authored air time of the landing ring
const SNARE_AUTHORED := 60.0 / FPS
const STUN_OUT := 30.0
const COAT_OUT := 80.0
const BULWARK_OUT := 89.0
const FRONT := 0.68 * S # the bulwark plates' reach in front of him
const STEEL := Color(0.82, 0.86, 0.92)
const AMBER := Color(1.0, 0.6, 0.16)

var fx: FxWorld
var ready := false
var FLOOR := 0.0

var _runs: Array = [] # {Fx, Until, Out}
var _riders: Array = [] # {Fx, C, Scale}: turned with the body's facing every frame
var _axes: Dictionary = {} # projectile id -> {Fx, Origin, Direction, Speed, Range, StartTime}
var _guards: Dictionary = {} # caster cid -> ToonEffect (bulwark)
var _stuns: Dictionary = {} # target cid -> ToonEffect
var _snares: Dictionary = {} # target cid -> ToonEffect
var _coats: Array = [] # rally coats (ToonEffect)
var _leaps: Dictionary = {} # caster cid -> {Start, Len, Meteor}
var _charges: Dictionary = {} # caster cid -> {Dir, Until}
var _blocks: Dictionary = {} # attacker cid -> time of a Bulwark block (its stun is not a wall slam)
var _pools: Dictionary = {} # effect id -> [idle ToonEffect]
var _pool_check := 0.0
var _born := 0.0

const POOLED := {"bront_axe_fly": 3, "bront_bulwark": 1, "bront_rally": 1, "bront_charge_rush": 1, "bront_leap_launch": 1,
	"bront_leap_tel": 1, "bront_leap_land": 1, "bront_snare": 3}


func init(world: FxWorld) -> void:
	fx = world
	FLOOR = Config.ARENA.FloorY
	ready = USE_TOON
	_born = _now()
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


func _is_bront(cid) -> bool:
	var c := fx.combatant(cid)
	return _valid(c) and c.champion_id == "Bront"


# ----------------------------------------------------------------------- clips

func _play(id: String, at: Vector3, aim := Vector3(1, 0, 0), scale = S) -> ToonEffect:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	if POOLED.has(id):
		return _take(id, at, aim, s)
	return ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)


func _pooled(id: String) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "BrtFX_%s" % id
	e.free_on_finish = false
	e.fix_billboards = true
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	e.visible = false
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.finished.connect(func(): _park(e))
	return e


func _park(e: ToonEffect) -> void:
	e.visible = false
	e.follow = null
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.global_position = Vector3(0, -500, 0)
	var list: Array = _pools.get(e.effect_id, [])
	_pools[e.effect_id] = list
	if not list.has(e):
		list.append(e)


func _take(id: String, at: Vector3, aim: Vector3, scale: Vector3) -> ToonEffect:
	var list: Array = _pools.get(id, [])
	var e: ToonEffect = list.pop_back() if not list.is_empty() else _pooled(id)
	e.global_transform = Transform3D(Basis(UP, _yaw(aim)).scaled(scale), at)
	e._done = false
	e._fired.clear()
	e.looping = false
	e.speed = 1.0
	e.start_frame = 1.0
	e.follow = null
	e.visible = true
	e.process_mode = Node.PROCESS_MODE_INHERIT
	return e


func _brontes() -> int:
	var n := 0
	if fx.client == null or fx.client.world == null:
		return n
	for c in fx.client.world.combatant_list():
		if _valid(c) and c.champion_id == "Bront":
			n += 1
	return n


## Instances the heavy clips ahead (idle, parked) once a Bront is in the world: no hitch on the first cast.
func _fill_pools() -> void:
	# after the global prewarm (PlutusFx: every export thread-loaded + drawn once) so this never loads synchronously
	if not ToonEffect.prewarm_finished and _now() - _born < 6.0:
		return
	var n := mini(_brontes(), 2)
	if n <= 0:
		return
	for id in POOLED:
		var list: Array = _pools.get(id, [])
		_pools[id] = list
		if list.size() < int(POOLED[id]) * n:
			list.append(_pooled(id))
			return # one per check: spread the instancing over frames


func _segment(id: String, from: Vector3, to: Vector3, authored: float) -> ToonEffect:
	var travel := _ground(to) - _ground(from)
	var stretch := clampf(travel.length() / authored, 0.25, 3.0)
	return _play(id, _ground(from), travel, Vector3(stretch * S, S, S))


## A clip riding a body, turned with its facing (his plates, coats) or widened round it (statuses on any body).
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
	for i in range(_riders.size() - 1, -1, -1):
		var r: Dictionary = _riders[i]
		if not _live(r.Fx) or not _valid(r.C) or not r.Fx.visible or r.Fx.follow != r.C:
			_riders.remove_at(i)
			continue
		var e: ToonEffect = r.Fx
		e.global_transform = Transform3D(Basis(UP, _yaw(r.C.facing())).scaled(r.Scale), e.global_position)
	_step_axes(now)
	_step_leaps(now)
	if now >= _pool_check:
		_pool_check = now + 0.25
		_fill_pools()


# ----------------------------------------------------------------------- LMB Cleaving Axe

func _cone_strike(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "BrontCleaves":
		return false
	var caster := fx.combatant(data.get("Caster"))
	var step := clampi(int(data.get("ComboStep", 1)), 1, 2)
	var dir := _flat(data.get("Direction", Vector3(0, 0, -1)))
	var origin: Vector3 = caster.global_position if _valid(caster) else data.get("Origin", Vector3.ZERO)
	# the arcs ride him for their few frames (a swing while walking stays on him)
	var arc := _play("bront_cleave%d" % step, _ground(origin), dir)
	if _valid(caster):
		arc.follow = caster
	if step == 1:
		_play("bront_cleave_bite", _ground(origin), dir)
		fx.shake(_ground(origin) + dir * 3.0, 0.18, 0.15)
	else:
		fx.shake(_ground(origin) + dir * 3.0, 0.22, 0.18)
	for cid in data.get("Hits", []):
		var target := fx.combatant(cid)
		if _valid(target):
			var to := _flat(target.global_position - origin)
			_play("bront_hit_big" if step == 2 else "bront_hit", _ground(target.global_position), to)
			fx.flash(target, Color(1, 1, 1))
	return true


# ----------------------------------------------------------------------- RMB Axe Throw

func _axe_spawned(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "AxeThrow" or not _is_bront(data.get("Owner", 0)):
		return false
	var dir := _flat(data.get("Direction", Vector3(1, 0, 0)))
	var origin: Vector3 = data.get("Origin", Vector3.ZERO)
	var e := _play("bront_axe_fly", _ground(origin, AXE_H), dir)
	e.looping = true
	e.snap_ground = false
	_axes[int(data.Id)] = {"Fx": e, "Origin": origin, "Direction": dir, "Speed": float(data.get("Speed", 44.1)),
		"Range": float(data.get("Range", 32.0)), "StartTime": float(data.get("StartTime", Net.now()))}
	return true


func _step_axes(_now_: float) -> void:
	if _axes.is_empty():
		return
	var now := Net.now()
	for id in _axes.keys():
		var a: Dictionary = _axes[id]
		var e = a.Fx
		var elapsed := now - float(a.StartTime)
		var dist := clampf(float(a.Speed) * elapsed, 0.0, float(a.Range))
		var p: Vector3 = (a.Origin as Vector3) + (a.Direction as Vector3) * dist
		if _live(e):
			e.global_transform = Transform3D(Basis(UP, _yaw(a.Direction)).scaled(Vector3.ONE * S), _ground(p, AXE_H))
		if elapsed > float(a.Range) / maxf(float(a.Speed), 0.01) + 2.0: # an end event lost: drop it
			_axe_finish(int(id), p, "Expired", 0)


func _axe_ended(data: Dictionary) -> bool:
	var id := int(data.get("Id", 0))
	if not _axes.has(id):
		return false
	_axe_finish(id, data.get("Position", Vector3.ZERO), str(data.get("Reason", "")), int(data.get("Target", 0)))
	return true


func _axe_finish(id: int, at: Vector3, reason: String, target_cid: int) -> void:
	var a: Dictionary = _axes[id]
	_axes.erase(id)
	if _live(a.Fx):
		a.Fx.looping = false
		_park(a.Fx)
	var dir: Vector3 = a.Direction
	match reason:
		"Hit":
			var target := fx.combatant(target_cid)
			var spot: Vector3 = target.global_position if _valid(target) else at
			_play("bront_axe_hit", _ground(spot), dir)
			_play("bront_axe_drop", _ground(spot), dir)
			if _valid(target):
				fx.flash(target, Color(1, 1, 1))
		"Countered":
			_play("bront_axe_drop", _ground(at), -dir)
		"Cancelled":
			pass
		_: # Wall / Obstacle / Expired: the axe bites the floor at a slant
			_play("bront_axe_stick", _ground(at), dir)


# ----------------------------------------------------------------------- Q Bulwark

func _bulwark(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "Bulwark":
		return false
	var caster := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	_bulwark_end(cid)
	if not _valid(caster):
		return true
	var e := _ride("bront_bulwark", caster)
	_until(e, maxf(float(data.get("Duration", 3.0)) - 0.15, 0.2), BULWARK_OUT)
	_guards[cid] = e
	fx.shake(_ground(caster.global_position), 0.15, 0.15)
	return true


func _bulwark_end(cid: int) -> void:
	var e = _guards.get(cid)
	_guards.erase(cid)
	_end(e, BULWARK_OUT)


func _countered(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "Bulwark":
		return false
	var me := fx.combatant(data.get("Target"))
	var attacker := fx.combatant(data.get("Attacker"))
	if not _valid(me):
		return true
	var toward := _flat((attacker.global_position if _valid(attacker) else me.global_position + me.facing()) - me.global_position)
	var melee := str(data.get("Delivery", "")) != CombatTypes.PROJECTILE
	_play("bront_bulwark_block" if melee else "bront_bulwark_ping", _ground(me.global_position) + toward * FRONT, toward)
	if melee and _valid(attacker):
		_blocks[attacker.cid] = _now()
	return true


# ----------------------------------------------------------------------- E Charge

func _charge(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.22))
	var duration := maxf(float(data.get("Duration", 0.44)), 0.05)
	var dir := _flat(to - from)
	_charges[cid] = {"Dir": dir, "Until": _now() + startup + duration + 0.6}
	# the lane for teammates / spectators (the caster's own client drew it on press)
	var eff = fx.client.effects if fx.client != null else null
	var definition := Defs.ability("Charge")
	if eff != null and caster != fx.client.local_body() and fx.sees_cast_preview(caster):
		eff._charge_lane(caster, definition, from, to, startup)
	var brace := _play("bront_charge_brace", _ground(from), dir)
	brace.speed = clampf((7.0 / FPS) / maxf(startup, 0.05), 0.5, 2.0)
	fx.later(startup, func():
		if Geo.flat(to - from).length() < 1.0:
			return
		var rush := _segment("bront_charge_rush", from, to, RUSH_LEN)
		rush.speed = clampf(RUSH_AUTHORED / duration, 0.3, 2.0)
		if _valid(caster):
			var ram := _ride("bront_charge_ram", caster, false, false)
			ram.speed = clampf(RUSH_AUTHORED / duration, 0.3, 2.0))


func _charge_hit(data: Dictionary) -> void:
	if str(data.get("AbilityId", "")) != "Charge":
		return
	var target := fx.combatant(data.get("Target"))
	var source := fx.combatant(data.get("Source"))
	if not _valid(target):
		return
	var dir := _flat(target.global_position - (source.global_position if _valid(source) else target.global_position - target.facing()))
	var entry = _charges.get(int(data.get("Source", 0)))
	if entry != null:
		dir = entry.Dir
	_play("bront_charge_hit", _ground(target.global_position), dir)
	fx.flash(target, Color(1, 1, 1))


func _stunned(target: Combatant, source: Combatant, duration: float) -> void:
	var old = _stuns.get(target.cid)
	if _live(old):
		old.queue_free()
	var e := _ride("bront_stun", target, true)
	_until(e, maxf(duration - 0.33, 0.1), STUN_OUT)
	_stuns[target.cid] = e
	# not the Bulwark's stun: the charge drove them into a wall
	var blocked := _now() - float(_blocks.get(target.cid, -10.0)) < 0.5
	var entry = _charges.get(source.cid)
	if not blocked and entry != null and _now() < float(entry.Until):
		var dir: Vector3 = entry.Dir
		_play("bront_charge_slam", _ground(target.global_position) + dir * 0.9, dir)
		fx.flash(target, Color(1, 1, 1))
		fx.shake(_ground(target.global_position), 0.4, 0.25)


func _snared(target: Combatant, duration: float) -> void:
	var old = _snares.get(target.cid)
	if _live(old):
		_park(old)
	var e := _ride("bront_snare", target, true, false)
	e.speed = clampf(SNARE_AUTHORED / maxf(duration, 0.3), 0.5, 3.0)
	_snares[target.cid] = e


# ----------------------------------------------------------------------- R Iron Rally

func _rally(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "IronRally":
		return false
	var caster := fx.combatant(data.get("Caster"))
	if not _valid(caster):
		return true
	var radius := float(data.get("Radius", RALLY_R))
	var k := radius / RALLY_R
	_play("bront_rally", _ground(caster.global_position), caster.facing(), Vector3(S * k, S, S * k))
	fx.shake(_ground(caster.global_position), 0.3, 0.25)
	var hold := maxf(float(data.get("Duration", 3.0)) - 0.4, 0.3)
	for cid in data.get("Targets", []):
		var who := fx.combatant(cid)
		if not _valid(who):
			continue
		var is_self: bool = who == caster
		# as the first wave reaches them (it expands over ~0.6 s, fast at first)
		var u := clampf(Geo.flat(who.global_position - caster.global_position).length() / maxf(radius, 1.0), 0.0, 1.0)
		var delay := 0.07 + 0.6 * (1.0 - pow(1.0 - u, 0.4)) if not is_self else 0.05
		fx.later(delay, func():
			if not _valid(who):
				return
			var e := _ride("bront_rally_self" if is_self else "bront_rally_coat", who, not is_self)
			_until(e, hold - delay, COAT_OUT)
			_coats.append(e)
			fx.flash(who, AMBER))
	return true


# ----------------------------------------------------------------------- SPACE Mountain Leap

func _leap(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var cid := int(data.get("Caster", 0))
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.05))
	var duration := maxf(float(data.get("Duration", 0.9)), 0.1)
	var dir := _flat(to - from)
	fx.later(startup, func(): _play("bront_leap_launch", _ground(from), dir))
	if _valid(caster):
		var old = _leaps.get(cid)
		if old != null and _live(old.Meteor):
			_end(old.Meteor)
		_leaps[cid] = {"Start": _now() + startup, "Len": duration, "Meteor": null, "Dir": dir}


func _step_leaps(now: float) -> void:
	for cid in _leaps.keys():
		var l: Dictionary = _leaps[cid]
		var c := fx.combatant(cid)
		if not _valid(c):
			_leaps.erase(cid)
			continue
		var u := (now - float(l.Start)) / float(l.Len)
		if u < 0.0:
			continue
		if u >= 1.0:
			c.lift = 0.0
			if _live(l.Meteor):
				_end(l.Meteor)
			_leaps.erase(cid)
			continue
		c.lift = 4.0 * LEAP_PEAK * u * (1.0 - u)
		if u >= 0.55 and l.Meteor == null:
			var m := _ride("bront_leap_meteor", c, false, true)
			m.snap_ground = false
			l.Meteor = m
		if _live(l.Meteor):
			var m: ToonEffect = l.Meteor
			m.follow = null # moved here: it rides the lifted body, not the floor
			m.global_transform = Transform3D(Basis(UP, _yaw(l.Dir)).scaled(Vector3.ONE * S), c.global_position + Vector3(0, c.lift - (c.global_position.y - FLOOR), 0))


func _leap_started(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "BrontLeap":
		return false
	# the landing ring is shown to everyone, caster and enemies alike, for the whole air time
	var at := _ground(data.get("Position", Vector3.ZERO))
	var k := float(data.get("Radius", LEAP_R)) / LEAP_R
	var e := _play("bront_leap_tel", at, Vector3(1, 0, 0), Vector3(S * k, S, S * k))
	e.speed = clampf(LEAP_AUTHORED / maxf(float(data.get("Duration", 0.95)) - 0.05, 0.1), 0.4, 3.0)
	return true


func _leap_landed(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "BrontLeap":
		return false
	var at := _ground(data.get("Position", Vector3.ZERO))
	var k := float(data.get("Radius", LEAP_R)) / LEAP_R
	var cid := int(data.get("Caster", 0))
	var l = _leaps.get(cid)
	var dir: Vector3 = l.Dir if l != null else Vector3(1, 0, 0)
	_play("bront_leap_land", at, dir, Vector3(S * k, S, S * k))
	fx.shake(at, 0.55, 0.35)
	var c := fx.combatant(cid)
	if l != null:
		if _live(l.Meteor):
			_end(l.Meteor)
		_leaps.erase(cid)
	if _valid(c):
		c.lift = 0.0
	return true


# ----------------------------------------------------------------------- events

func handle(kind: String, data: Dictionary) -> bool:
	match kind:
		"ConeStrike":
			return _cone_strike(data)
		"ProjectileSpawned":
			return _axe_spawned(data)
		"ProjectileEnded":
			return _axe_ended(data)
		"CounterStarted":
			if _is_bront(data.get("Caster")):
				return _bulwark(data)
		"CounterEnded":
			if str(data.get("AbilityId", "")) == "Bulwark":
				_bulwark_end(int(data.get("Caster", 0)))
			return false
		"Countered":
			return _countered(data)
		"Dash":
			match str(data.get("AbilityId", "")):
				"Charge":
					_charge(data)
					return true
				"BrontLeap":
					_leap(data)
					return true
		"Damage":
			_charge_hit(data)
			return false
		"TeamShield":
			return _rally(data)
		"LeapStarted":
			return _leap_started(data)
		"LeapLanded":
			return _leap_landed(data)
		"StatusApplied":
			var source := fx.combatant(data.get("Source"))
			var target := fx.combatant(data.get("Target"))
			if _valid(target) and _valid(source) and source.champion_id == "Bront" and target != source:
				match str(data.get("Status", "")):
					"Stunned":
						_stunned(target, source, float(data.get("Duration", 0.75)))
					"Snared":
						_snared(target, float(data.get("Duration", 1.5)))
					"Slowed":
						if float(data.get("Duration", 0.0)) >= 1.0: # the leap's fading snare (not a refreshed tick slow)
							_snared(target, float(data.get("Duration", 2.0)))
			return false
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				var s = _stuns.get(target.cid)
				if _live(s):
					s.queue_free()
				_stuns.erase(target.cid)
				var sn = _snares.get(target.cid)
				if _live(sn):
					_park(sn)
				_snares.erase(target.cid)
				_bulwark_end(target.cid)
				if _leaps.has(target.cid):
					target.lift = 0.0
					_leaps.erase(target.cid)
			return false
	return false
