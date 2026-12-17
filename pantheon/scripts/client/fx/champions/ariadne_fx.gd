class_name AriadneFx
extends RefCounted
## Ariadne, the Threadspinner: her kit drawn with the Blender exports (res://assets/vfx/ariadne_*, made by
## myth_gamedev/vfx/ariadne_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at
## 1 stud = 1/3 m). Timed beats play as clips; what follows live game state is posed here every frame from the
## export-only singles (ariadne_link / needle / hook / spindle):
##   threads: chains of stretched links between moving points (SilkLine), white-hot core, two-ply twist (the
##   link's "len" uniform), "boost" brightening. The spindle threads come from the casters' replicated
##   "Spindles" attr (AriadneLogic.threads, as the server strings them): they shoot in and twang, kink round an
##   enemy crossing them (ThreadCrossed) and twang again, and on Snap every one breaks into two jagged recoils.
##   The needle flies with a whipping thread tail; the Reel's hook lashes out on a sinuous line, then holds a
##   tensioning, brightening, shivering line until the yank; the Silk Swing line runs hand -> anchor while she zips.
## Statuses ride the real bodies: the stitch helix (the needle's third hit), the clinging fibres (a thread's slow),
## the thread binding (her roots), plus FxWorld glows. Everyone sees the spindles and threads (traps).
## Server events: scripts/server/ariadne_service.gd + the generic ProjectileSpawned/Ended (her needle and hook),
## MarkStacks (the stitch), StatusApplied (roots), Dash (the swing).

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const FPS := 30.0
const THREAD_UP := 1.22 # a planted spindle's thread height (the kit's 0.53 x 0.95 - 0.1 sink, x3)
const THICK := 2.4 # threads drawn a touch thicker than the kit's (they read at game zoom)
const LAB_R := 16.0 / 3.0 # the kit's ring radius (kit units)
const LAB_OUT := 137.0 # the lab clip's unravel ("out")
const LAB_FRAMES := 167.0
const SWING_LEN := 6.4018 # the swing_dash segment (kit units)
const REEL_LEN := 2.0
const BIND_OUT := 20.0
const BIND_FRAMES := 32.0
const STITCH_OUT := 24.0
const WRAP := 1.35 # body-riding pieces (stitch, bind, clinging fibres) widened round the real bodies
const HAND := Vector3(1.7, 4.1, 0.6) # forward, up, right of her feet (the kit's raised hand, x3)
const ARM := {"Needle": -1.62, "Spindle": -2.3, "Snap": -2.4, "Reel": -1.55, "Labyrinth": -2.85, "Swing": -2.35}

const CRIMSON := Color(0.86, 0.06, 0.14)
const SCARLET := Color(1.0, 0.25, 0.22)
const SILVER := Color(0.86, 0.88, 0.95)

var fx: FxWorld
var ready := false
var FLOOR := 0.0
var _link_def := {}

var _runs: Array = [] # {Fx, Until, Out}
var _fades: Array = [] # [node, start, seconds]
var _spindles: Dictionary = {} # caster cid -> spindle id -> {Fx, Position}
var _threads: Dictionary = {} # "cid/key" -> {Line, A, B, Born, TwangAt, Kink, KinkUntil, Seen}
var _needles: Dictionary = {} # projectile id -> {Needle, Tail, Origin, Direction, Speed, Range, Start, Ended, EndAt, Hit}
var _hooks: Dictionary = {} # projectile id -> {...} while flying; then caster cid -> {Hook, Line, Target, ...}
var _reels: Dictionary = {}
var _swings: Dictionary = {} # caster cid -> {Anchor, SpindleId}
var _labs: Dictionary = {} # ring id -> run
## Labyrinth cages instanced ahead (one per Ariadne in the world), idle and disabled until cast: the cage is
## ~2000 pieces and instancing it on the cast cost a 55 ms frame. A finished cage goes back to the pool.
var _lab_pool: Array = []
var _lab_live := 0
var _pool_check := 0.0
var _binds: Dictionary = {} # target cid -> run
var _arms: Dictionary = {} # cid -> {Theta, Until, Now}
var _lines: Array = [] # free-running thread animations: {Line, Step: Callable(t) -> bool, Start}


func init(world: FxWorld) -> void:
	fx = world
	FLOOR = Config.ARENA.FloorY
	ready = USE_TOON
	_link_def = Defs.ability("Spindle").get("Spindle", {})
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


static func _alive(c) -> bool:
	return _valid(c) and c.alive


func _hand(c: Combatant, toward = null) -> Vector3:
	var d := _flat((toward - c.global_position) if toward != null else c.facing())
	return _ground(c.global_position) + d * HAND.x + UP * HAND.y + d.cross(UP) * HAND.z


func _chest(c: Combatant, from: Vector3) -> Vector3:
	var d := _flat(c.global_position - from)
	return _ground(c.global_position) - d * 0.8 + UP * 3.4


## The yaw basis that turns the kit's +X along `aim`, scaled.
static func _aimed(aim: Vector3, scale: Vector3) -> Basis:
	var d := _flat(aim)
	return Basis(UP, atan2(-d.x, -d.z) + PI / 2.0).scaled(scale)


# ----------------------------------------------------------------------- clips

func _play(id: String, at: Vector3, aim := Vector3(1, 0, 0), scale = S) -> ToonEffect:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	return ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)


## A clip riding a body (statuses), held in its loop until `seconds` from now, then on to its outro `out`.
func _ride(id: String, c: Combatant, seconds := -1.0, out := -1.0) -> ToonEffect:
	# the kit wraps a slim capsule (0.9 studs at 3x): widened so the bands sit outside the bodies
	var e := _play(id, _ground(c.global_position), c.facing(), Vector3(S * WRAP, S, S * WRAP))
	e.follow = c
	if seconds > 0.0:
		e.looping = true
		_runs.append({"Fx": e, "Until": _now() + seconds, "Out": out})
	return e


## A static single (link, needle, hook, spindle): held on its pose, posed by the caller every frame.
func _single(id: String, looping := false, xf := Transform3D.IDENTITY) -> ToonEffect:
	var e := ToonEffect.new()
	e.transform = xf # before it enters the tree: ToonEffect reads its scale once (fx_world_scale)
	e.effect_id = id
	e.name = "AriFX_%s" % id
	e.snap_ground = false
	e.free_on_finish = false
	e.looping = looping
	if not looping:
		e.speed = 0.0
	fx.add_child(e)
	return e


static func _live(e) -> bool:
	return e != null and is_instance_valid(e) and not e.is_queued_for_deletion()


## Erodes a node's pieces away over `seconds`, then frees it.
func _fade(e, seconds := 0.25) -> void:
	if _live(e):
		_fades.append([e, _now(), maxf(seconds, 0.02)])


static func _set_uniform(e: Node, key: StringName, value: float) -> void:
	for n in e.find_children("*", "GeometryInstance3D", true, false):
		(n as GeometryInstance3D).set_instance_shader_parameter(key, value)


# ----------------------------------------------------------------------- thread lines

## A thread drawn as `n` stretched links through a polyline (resampled), thickness `thick`, brightness boost.
class SilkLine:
	var owner_fx
	var links: Array = []
	var thick := 1.0

	func _init(module, n: int, thickness := 1.0) -> void:
		owner_fx = module
		thick = thickness
		for i in range(n):
			links.append(module._single("ariadne_link"))

	func pose(pts: Array, boost := 0.0, thin := 1.0) -> void:
		var path: Array = AriadneFx.resample(pts, links.size())
		for i in range(links.size()):
			var e: ToonEffect = links[i]
			if not AriadneFx._live(e):
				continue
			var a: Vector3 = path[i]
			var b: Vector3 = path[i + 1]
			var d := b - a
			var n := d.length()
			if n < 0.02 or thin <= 0.01:
				e.visible = false
				continue
			e.visible = true
			var x := d / n
			var y := (Vector3.UP - x * Vector3.UP.dot(x))
			y = y.normalized() if y.length() > 0.001 else Vector3(0, 0, 1)
			var z := x.cross(y)
			var ext := 0.05 # overlap so the joints close
			var k: float = AriadneFx.S * thick * thin
			e.global_transform = Transform3D(Basis(x * (n + ext * 2.0), y * k, z * k), a - x * ext)
			AriadneFx._set_uniform(e, &"len", (n + ext * 2.0) / AriadneFx.S)
			AriadneFx._set_uniform(e, &"boost", boost)

	func fade(seconds := 0.25) -> void:
		for e in links:
			owner_fx._fade(e, seconds)
		links.clear()

	func clear() -> void:
		for e in links:
			if AriadneFx._live(e):
				e.queue_free()
		links.clear()


static func resample(pts: Array, n: int) -> Array:
	if pts.size() < 2:
		var p: Vector3 = pts[0] if not pts.is_empty() else Vector3.ZERO
		var same := []
		for i in range(n + 1):
			same.append(p)
		return same
	var acc := [0.0]
	for i in range(1, pts.size()):
		acc.append(acc[-1] + (pts[i] - pts[i - 1]).length())
	var total: float = acc[-1]
	var out := []
	var j := 1
	for k in range(n + 1):
		var s := total * k / n
		while j < pts.size() - 1 and acc[j] < s:
			j += 1
		var span: float = acc[j] - acc[j - 1]
		var t: float = 0.0 if span < 1e-6 else (s - acc[j - 1]) / span
		out.append((pts[j - 1] as Vector3).lerp(pts[j], clampf(t, 0.0, 1.0)))
	return out


## A taut line a -> b with a standing-wave shiver (amp1: the middle, amp3: three humps) and a sag.
static func vibrate(a: Vector3, b: Vector3, n: int, amp1 := 0.0, amp3 := 0.0, sag := 0.0) -> Array:
	var d := b - a
	var t := d.normalized() if d.length() > 0.001 else Vector3(1, 0, 0)
	var side := (Vector3(-t.z, 0, t.x).normalized() * 0.75 + Vector3.UP * 0.66).normalized()
	var pts := []
	for i in range(n + 1):
		var s := float(i) / n
		pts.append(a + d * s + side * (amp1 * sin(PI * s) + amp3 * sin(3.0 * PI * s)) - Vector3.UP * sag * 4.0 * s * (1.0 - s))
	return pts


static func twang(t: float, a := 0.33, tau := 5.0, w := 2.3) -> Vector2:
	if t < 0.0:
		return Vector2.ZERO
	var e := exp(-t / tau)
	return Vector2(a * e * cos(w * t), a * 0.45 * e * cos(w * 2.3 * t + 1.0))


## Runs a free thread animation: step(t seconds) -> false when done (then its links fade).
func _animate(line: SilkLine, step: Callable, fade := 0.2) -> void:
	_lines.append({"Line": line, "Step": step, "Start": _now(), "Fade": fade})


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
	for i in range(_fades.size() - 1, -1, -1):
		var f: Array = _fades[i]
		if not _live(f[0]):
			_fades.remove_at(i)
			continue
		var u := (now - float(f[1])) / float(f[2])
		_set_uniform(f[0], &"erode", clampf(u * 1.05, 0.0, 1.05))
		_set_uniform(f[0], &"fade", clampf(u, 0.0, 1.0))
		if u >= 1.0:
			f[0].queue_free()
			_fades.remove_at(i)
	for i in range(_lines.size() - 1, -1, -1):
		var l: Dictionary = _lines[i]
		if not l.Step.call(now - float(l.Start)):
			l.Line.fade(l.Fade)
			_lines.remove_at(i)
	if now >= _pool_check:
		_pool_check = now + 1.0
		_fill_lab_pool()
	_step_spindles()
	_step_threads()
	_step_needles()
	_step_reels()
	_step_arms()


# ----------------------------------------------------------------------- her arm (the body's shoulder)

func _shoulder(c: Combatant) -> Node3D:
	if c == null or c.body == null:
		return null
	var model := c.body.get_node_or_null("ToonBody")
	return model.find_child("*_Shoulder", true, false) as Node3D if model != null else null


func _arm(c, pose: String, seconds: float) -> void:
	if not _valid(c):
		return
	if BodyAnim.drives(c):
		return # the shared body animation plays the kit's keyed arm (scripts/client/fx/body_anim.gd)
	var a: Dictionary = _arms.get(c.cid, {"Now": 0.0})
	a.Theta = ARM.get(pose, -1.7)
	a.Until = _now() + seconds
	_arms[c.cid] = a


func _step_arms() -> void:
	for cid in _arms.keys():
		var c := fx.combatant(cid)
		var a: Dictionary = _arms[cid]
		if not _valid(c):
			_arms.erase(cid)
			continue
		var goal: float = a.Theta if _now() < a.Until else 0.0
		a.Now = lerpf(a.Now, goal, 0.35 if goal != 0.0 else 0.18)
		var node := _shoulder(c)
		if node != null:
			node.rotation = Vector3(0, 0, -a.Now) # a turn about Blender +Y is a turn about Godot -Z
		if goal == 0.0 and absf(a.Now) < 0.01:
			if node != null:
				node.rotation = Vector3.ZERO
			_arms.erase(cid)


# ----------------------------------------------------------------------- spindles + threads (RMB)

func _ariadnes() -> Array:
	var out := []
	if fx.client == null or fx.client.world == null:
		return out
	for c in fx.client.world.combatant_list():
		if _valid(c) and c.champion_id == "Ariadne":
			out.append(c)
	return out


func _planted(cid: int, id: int, at: Vector3) -> Dictionary:
	var by_id: Dictionary = _spindles.get(cid, {})
	_spindles[cid] = by_id
	var s = by_id.get(id)
	if s == null:
		var e := _single("ariadne_spindle", true, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), _ground(at, -0.3)))
		e.speed = 1.2 + randf() * 0.4
		s = {"Fx": e, "Position": _ground(at)}
		by_id[id] = s
	return s


func _step_spindles() -> void:
	var seen := {}
	for c in _ariadnes():
		var cid: int = c.cid
		var live := {}
		for s in AriadneLogic.spindles_of(c):
			live[int(s.Id)] = true
			_planted(cid, int(s.Id), s.Position)
		seen[cid] = true
		var by_id: Dictionary = _spindles.get(cid, {})
		for id in by_id.keys():
			if not live.has(id) and not by_id[id].get("Fresh", false):
				_fade(by_id[id].Fx, 0.35)
				by_id.erase(id)
	for cid in _spindles.keys():
		if not seen.has(cid):
			for id in _spindles[cid]:
				_fade(_spindles[cid][id].Fx, 0.35)
			_spindles.erase(cid)


func _spindle_thrown(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var to := _ground(data.Position)
	var from: Vector3 = _hand(caster, to) if _valid(caster) else to + UP * 4.0
	var flight := maxf(float(data.get("FlightTime", 0.3)), 0.05)
	_arm(caster, "Spindle", 0.35)
	var made := _single("ariadne_spindle", true)
	var eid := made.get_instance_id() # (lambdas hold ids: nodes may be freed under them at a round's end)
	var side := _flat(to - from).cross(UP)
	var start := _now()
	var id := int(data.get("Id", 0))
	var cid := int(data.get("Caster", 0))
	var fly := func(_t: float) -> bool:
		var u := clampf((_now() - start) / flight, 0.0, 1.0)
		var e = instance_from_id(eid)
		if not _live(e):
			return false
		var p := from.lerp(to, u) + UP * 4.0 * 2.7 * u * (1.0 - u) + UP * 1.4 * (1.0 - u)
		var tumble := -3.5 * PI * pow(1.0 - u, 1.3)
		e.global_transform = Transform3D(Basis(side.normalized(), tumble).scaled(Vector3.ONE * S), p - UP * 1.4 * u)
		if u >= 1.0:
			e.queue_free()
			_play("ariadne_spindle_plant", to)
			var s := _planted(cid, id, to)
			s.Fresh = true
			fx.later(0.5, func(): s.erase("Fresh"))
			return false
		return true
	_lines.append({"Line": SilkLine.new(self, 0), "Step": fly, "Start": start, "Fade": 0.0})


func _step_threads() -> void:
	var now := _now()
	var alive := {}
	for c in _ariadnes():
		var link := float(_link_def.get("Link", 18.0))
		for t in AriadneLogic.threads(AriadneLogic.spindles_of(c), link):
			var key := "%d/%s" % [c.cid, t.Key]
			alive[key] = true
			var th = _threads.get(key)
			if th == null:
				th = {"Line": SilkLine.new(self, 8, THICK), "Born": now, "TwangAt": now + 0.1, "KinkUntil": -1.0}
				_threads[key] = th
			th.A = t.PA + UP * THREAD_UP
			th.B = t.PB + UP * THREAD_UP
			_pose_thread(th, now)
	for key in _threads.keys():
		if not alive.has(key):
			var th: Dictionary = _threads[key]
			if not th.get("Snapped", false):
				th.Line.fade(0.3)
			_threads.erase(key)


func _pose_thread(th: Dictionary, now: float) -> void:
	var a: Vector3 = th.A
	var b: Vector3 = th.B
	var grow := clampf((now - float(th.Born)) / 0.1, 0.0, 1.0)
	if grow < 1.0:
		th.Line.pose([a, a.lerp(b, grow)], 0.25)
		return
	var tw := twang((now - float(th.TwangAt)) * FPS)
	var hum := 0.03 * sin(now * 27.0 + float(th.Born))
	var boost := 0.18 * exp(-(now - float(th.TwangAt)) * 10.0)
	if now < float(th.KinkUntil):
		var c := fx.combatant(th.get("KinkTarget", 0))
		var at: Vector3 = th.KinkAt
		if _valid(c):
			at = _ground(c.global_position)
		var t := (b - a).normalized()
		var foot := a + t * (at - a).dot(t)
		foot.y = a.y
		var push: Vector3 = th.KinkDir * 1.0
		var w := 1.0
		th.Line.pose([a, foot - t * w + push * 0.5, foot - t * w * 0.35 + push * 0.95, foot + t * w * 0.35 + push * 0.95,
			foot + t * w + push * 0.5, b], 0.22)
		return
	th.Line.pose(vibrate(a, b, 14, tw.x + hum, tw.y), boost)


func _thread_crossed(data: Dictionary) -> void:
	var caster := int(data.get("Caster", 0))
	var key := "%d/%d:%d" % [caster, int(data.get("A", 0)), int(data.get("B", 0))]
	var th = _threads.get(key)
	var target := fx.combatant(data.get("Target"))
	var dir: Vector3 = data.get("Direction", Vector3(1, 0, 0))
	if th != null:
		th.KinkUntil = _now() + 0.2
		th.KinkAt = _ground(data.Position)
		th.KinkTarget = int(data.get("Target", 0))
		th.KinkDir = _flat(dir)
		th.TwangAt = _now() + 0.2
	if _valid(target):
		_play("ariadne_thread_hit", _ground(target.global_position), dir)
		var slow := float(data.get("SlowDuration", 1.5))
		_ride("ariadne_slow_cling", target, slow, 36.0)
		fx.flash(target, SCARLET)
		fx.set_glow(target, "AriadneSlow", CRIMSON, 0.85, SCARLET)
		var cid := target.cid
		fx.later(slow, func():
			var c := fx.combatant(cid)
			if _valid(c):
				fx.set_glow(c, "AriadneSlow"))


# ----------------------------------------------------------------------- Snap (Q)

func _snapped(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	var caster := fx.combatant(cid)
	_arm(caster, "Snap", 0.3)
	var on: Dictionary = data.get("On", {})
	var breaks := {}
	for target_cid in on:
		breaks[str(on[target_cid])] = int(target_cid)
	for line in data.get("Threads", []):
		var a := _ground(Vector3(float(line[1]), 0, float(line[2])), THREAD_UP)
		var b := _ground(Vector3(float(line[4]), 0, float(line[5])), THREAD_UP)
		var key := "%d:%d" % [int(line[0]), int(line[3])]
		var th = _threads.get("%d/%s" % [cid, key])
		if th != null:
			th.Snapped = true
			th.Line.clear()
		var at := a.lerp(b, 0.5)
		if breaks.has(key):
			var victim := fx.combatant(breaks[key])
			if _valid(victim):
				var t := (b - a).normalized()
				at = a + t * clampf((_ground(victim.global_position, THREAD_UP) - a).dot(t), 0.0, (b - a).length())
		_play("ariadne_snap_break", _ground(at), b - a)
		_recoil(at, a)
		_recoil(at, b)
	for s in data.get("Spindles", []):
		var id := int(s[0])
		var at := _ground(Vector3(float(s[1]), 0, float(s[2])))
		var by_id: Dictionary = _spindles.get(cid, {})
		var drawn = by_id.get(id)
		if drawn != null:
			if _live(drawn.Fx):
				drawn.Fx.queue_free()
			by_id.erase(id)
		_play("ariadne_snap_burst", at)
	fx.shake(_ground(caster.global_position) if _valid(caster) else Vector3.ZERO, 0.35, 0.25)
	for target_cid in data.get("Hits", []):
		var c := fx.combatant(target_cid)
		if _valid(c):
			fx.flash(c, Color.WHITE)


## One half of a snapped thread whipping back from the break to its spindle: jagged, curling, thinning.
func _recoil(from: Vector3, anchor: Vector3) -> void:
	var line := SilkLine.new(self, 6, THICK)
	var step := func(t: float) -> bool:
		var u := clampf(t / 0.4, 0.0, 1.0)
		var reach := 1.0 - pow(1.0 - minf(1.0, u * 1.4), 2.6)
		var e := from + (anchor - from) * 0.88 * reach + UP * 1.05 * sin(PI * minf(1.0, u * 1.2))
		var d := e - anchor
		var side := (Vector3(-d.z, 0, d.x).normalized() * 0.75 + UP * 0.66).normalized()
		var amp := 0.6 * pow(1.0 - u, 1.2)
		var pts := []
		for q in range(11):
			var s := q / 10.0
			var zig := amp * (1.0 if (q / 2) % 2 == 1 else -1.0) * s if q > 0 and q < 10 else 0.0
			pts.append(anchor + d * s + side * zig + UP * 0.54 * u * s * s)
		line.pose(pts, 0.16 if t < 0.05 else 0.0, 1.0 if u < 0.5 else maxf(0.2, 1.0 - (u - 0.5) * 1.6))
		return u < 1.0
	_animate(line, step, 0.12)


# ----------------------------------------------------------------------- the needle (LMB) + the hook (E)

func _projectile(data: Dictionary) -> bool:
	var ability := str(data.get("AbilityId", ""))
	if ability != "AriadneNeedle" and ability != "Reel":
		return false
	var id := int(data.get("Id", 0))
	var entry := {"Origin": _ground(data.Origin, Config.COMBAT.ProjectileHeight), "Direction": _flat(data.Direction),
		"Speed": float(data.Speed), "Range": float(data.Range), "Start": float(data.get("StartTime", Net.now())), "Ended": false,
		"Caster": int(data.get("Owner", 0)), "Ability": ability, "Born": _now()}
	var caster := fx.combatant(entry.Caster)
	if ability == "AriadneNeedle":
		entry.Needle = _single("ariadne_needle")
		entry.Tail = SilkLine.new(self, 6, 1.0)
		_arm(caster, "Needle", 0.35)
		_needles[id] = entry
	else:
		entry.Hook = _single("ariadne_hook")
		entry.Line = SilkLine.new(self, 12, THICK)
		_arm(caster, "Reel", 0.6)
		_hooks[id] = entry
	return true


func _head(entry: Dictionary) -> Vector3:
	var travelled := clampf((Net.now() - float(entry.Start)) * float(entry.Speed), 0.0, float(entry.Range))
	return entry.Origin + entry.Direction * travelled


func _step_needles() -> void:
	var now := _now()
	for id in _needles.keys():
		var n: Dictionary = _needles[id]
		var dir: Vector3 = n.Direction
		var head: Vector3 = n.get("EndAt", _head(n)) if n.Ended else _head(n)
		var basis := _aimed(dir, Vector3.ONE * S)
		var side := dir.cross(UP)
		var t := now - float(n.Born)
		var after := now - float(n.get("EndedAt", now)) if n.Ended else 0.0
		if _live(n.Needle):
			n.Needle.global_transform = Transform3D(basis, head)
		var pts := []
		var grow := clampf(t / 0.06, 0.0, 1.0)
		for i in range(7):
			var s := i / 6.0
			var w := 0.4 * pow(s, 1.2) * sin(t * 57.0 - s * 5.5) * exp(-after * 6.0)
			var droop := 0.66 * s * s * (1.0 - exp(-after * 7.5))
			pts.append(head - dir * (1.86 + 2.85 * s * grow) + side * w + UP * (w * 0.35 - droop))
		n.Tail.pose(pts, 0.0, 1.0 if after < 0.18 else maxf(0.15, 1.0 - (after - 0.18) * 5.0))
		if n.Ended and after > 0.35:
			n.Tail.clear()
			if _live(n.Needle):
				n.Needle.queue_free()
			_needles.erase(id)


func _projectile_ended(data: Dictionary) -> bool:
	var id := int(data.get("Id", 0))
	var n = _needles.get(id)
	if n != null:
		n.Ended = true
		n.EndedAt = _now()
		n.EndAt = _ground(data.Position, Config.COMBAT.ProjectileHeight)
		var target := fx.combatant(data.get("Target", 0))
		if data.get("Reason") == "Hit" and _valid(target):
			_play("ariadne_needle_hit", _ground(target.global_position), n.Direction)
		_fade(n.Needle, 0.25)
		return true
	var h = _hooks.get(id)
	if h != null:
		_hooks.erase(id)
		h.EndAt = _ground(data.Position, Config.COMBAT.ProjectileHeight)
		var target := fx.combatant(data.get("Target", 0))
		if data.get("Reason") == "Hit" and _valid(target):
			h.Target = target.cid
			h.HookedAt = _now()
			_reels[int(h.Caster)] = h
			_play("ariadne_reel_catch", _ground(target.global_position), h.Direction)
		else:
			_reel_release(h, 0.3)
		return true
	return false


func _step_reels() -> void:
	var now := _now()
	for id in _hooks:
		var h: Dictionary = _hooks[id]
		var caster := fx.combatant(h.Caster)
		var head := _head(h)
		var hand: Vector3 = _hand(caster, head) if _valid(caster) else h.Origin
		if _live(h.Hook):
			h.Hook.global_transform = Transform3D(_aimed(h.Direction, Vector3.ONE * S), head)
		var d := head - hand
		var side := (Vector3(-d.z, 0, d.x).normalized() * 0.75 + UP * 0.66).normalized()
		var t := now - float(h.Born)
		var pts := []
		for i in range(17):
			var s := i / 16.0
			pts.append(hand + d * s + side * 0.6 * maxf(0.2, 1.0 - t * 2.0) * sin(PI * s) * sin(s * 7.0 - t * 66.0))
		h.Line.pose(pts, 0.1)
	for cid in _reels.keys():
		var h: Dictionary = _reels[cid]
		var caster := fx.combatant(cid)
		var target := fx.combatant(h.get("Target", 0))
		if not _valid(caster) or not _valid(target):
			_reel_release(h, 0.2)
			_reels.erase(cid)
			continue
		var tip := _chest(target, caster.global_position)
		var hand := _hand(caster, target.global_position)
		if _live(h.Hook):
			h.Hook.global_transform = Transform3D(_aimed(target.global_position - caster.global_position, Vector3.ONE * S), tip)
		var t := now - float(h.HookedAt)
		var pulling: bool = h.has("PulledAt")
		var pts: Array
		var boost := 0.0
		if pulling:
			var p := now - float(h.PulledAt)
			pts = vibrate(hand, tip, 16, 0.06 * (1.0 if int(p * 60.0) % 2 == 0 else -1.0))
			boost = 0.5 if p < 0.05 else 0.3
		elif t < 0.2:
			pts = vibrate(hand, tip, 16, 0.0, 0.0, 1.05 * pow(1.0 - t / 0.2, 1.5))
		else:
			var prog := clampf((t - 0.2) / 0.6, 0.0, 1.0)
			var w := 1.6 + 1.4 * prog
			var amp := 0.036 + 0.09 * prog
			pts = vibrate(hand, tip, 16, amp * cos(t * FPS * w), amp * 0.6 * cos(t * FPS * w * 2.1 + 1.0))
			boost = 0.24 * prog
		h.Line.pose(pts, boost)
		_arm(caster, "Reel", 0.2)
		if t > 2.0:
			_reel_release(h, 0.2)
			_reels.erase(cid)


func _reel_pulled(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	var h = _reels.get(cid)
	var from := _ground(data.From)
	var to := from + _flat(data.Direction) * float(data.get("Distance", 6.0))
	var duration := maxf(float(data.get("Duration", 0.25)), 0.05)
	var e := _play("ariadne_reel_yank", from, to - from, Vector3((to - from).length() / REEL_LEN, S, S))
	e.speed = clampf(4.0 / FPS / duration, 0.6, 1.6)
	var tcid := int(data.get("Target", 0))
	if h != null:
		h.PulledAt = _now()
	fx.later(duration, func():
		_play("ariadne_reel_land", to, to - from)
		var target := fx.combatant(tcid)
		if _valid(target):
			fx.flash(target, Color.WHITE)
		var hh = _reels.get(cid)
		if hh != null:
			_reels.erase(cid)
			_reel_release(hh, 0.3))


## The line lets go: the hook whips back into her hand and the line slackens away.
func _reel_release(h: Dictionary, seconds: float) -> void:
	var cid := int(h.Caster)
	var line: SilkLine = h.Line
	var from: Vector3 = h.Hook.global_position if _live(h.Hook) else h.get("EndAt", h.Origin)
	var hid: int = h.Hook.get_instance_id() if _live(h.Hook) else 0
	var step := func(t: float) -> bool:
		var u := clampf(t / seconds, 0.0, 1.0)
		var caster := fx.combatant(cid)
		var hook = instance_from_id(hid) if hid != 0 else null
		var hand: Vector3 = _hand(caster, from) if _valid(caster) else h.Origin
		var tip := from.lerp(hand, 1.0 - pow(1.0 - u, 1.8)) + UP * 0.9 * sin(PI * u)
		if _live(hook):
			hook.global_transform = Transform3D(_aimed(from - hand, Vector3.ONE * S * (1.0 - 0.5 * u)), tip)
		var d := tip - hand
		var side := (Vector3(-d.z, 0, d.x).normalized() * 0.75 + UP * 0.66).normalized()
		var pts := []
		for i in range(17):
			var s := i / 16.0
			pts.append(hand + d * s + side * 0.54 * (1.0 - u) * sin(PI * s) * sin(s * 6.0 + t * 54.0))
		line.pose(pts, 0.0, maxf(0.3, 1.0 - u * 0.7))
		if u >= 1.0 and _live(hook):
			hook.queue_free()
		return u < 1.0
	_animate(line, step, 0.12)


# ----------------------------------------------------------------------- Labyrinth (R)

func _new_lab() -> ToonEffect:
	var e := _single("ariadne_lab", false, Transform3D(Basis.IDENTITY.scaled(Vector3(1.5, S, 1.5)), Vector3(0, -500, 0)))
	e.fix_billboards = true
	e.visible = false
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.finished.connect(func():
		e.visible = false
		e.process_mode = Node.PROCESS_MODE_DISABLED
		_lab_live -= 1
		_lab_pool.append(e))
	return e


func _fill_lab_pool() -> void:
	var wanted := mini(_ariadnes().size(), 2)
	if _lab_pool.size() + _lab_live < wanted:
		_lab_pool.append(_new_lab())


## A pooled cage (or a fresh one), rewound and shown at `at`.
func _take_lab(at: Vector3, scale: Vector3) -> ToonEffect:
	var e: ToonEffect = _lab_pool.pop_back() if not _lab_pool.is_empty() else _new_lab()
	_lab_live += 1
	e.global_transform = Transform3D(Basis.IDENTITY.scaled(scale), at)
	e._done = false
	e._fired.clear()
	e.speed = 1.0
	e.start_frame = 1.0
	e.visible = true
	e.process_mode = Node.PROCESS_MODE_INHERIT
	return e


func _labyrinth(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var radius := float(data.get("Radius", 8.0))
	var h := radius / LAB_R
	var e := _take_lab(_ground(data.Position), Vector3(h, S, h))
	e.looping = true
	var duration := float(data.get("Duration", 5.0))
	_runs.append({"Fx": e, "Until": _now() + maxf(duration - (LAB_FRAMES - LAB_OUT) / FPS, 0.2), "Out": LAB_OUT})
	_labs[int(data.get("Id", 0))] = e
	_arm(caster, "Labyrinth", 1.0)
	fx.shake(_ground(data.Position), 0.3, 0.3)


func _labyrinth_ended(data: Dictionary) -> void:
	var e = _labs.get(int(data.get("Id", 0)))
	_labs.erase(int(data.get("Id", 0)))
	if _live(e) and e.current_frame() < LAB_OUT:
		e.looping = false
		e.start_frame = LAB_OUT


func _labyrinth_caught(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	var at := _ground(data.Position)
	var dir: Vector3 = (at - _ground(target.global_position)) if _valid(target) else Vector3(1, 0, 0)
	_play("ariadne_lab_catch", _ground(target.global_position) if _valid(target) else at, -dir if data.get("Inward", false) else dir)
	if _valid(target):
		fx.flash(target, Color.WHITE)
	fx.shake(at, 0.2, 0.15)


# ----------------------------------------------------------------------- Silk Swing (SPACE)

func _swing(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var from := _ground(data.From)
	var to := _ground(data.To)
	var travel := to - from
	var anchor_info: Dictionary = _swings.get(int(data.get("Caster", 0)), {})
	var anchor: Vector3 = anchor_info.get("Anchor", to)
	var spindle: bool = int(anchor_info.get("SpindleId", 0)) > 0
	var lift := THREAD_UP + 1.4 if spindle else 0.6
	var startup := float(data.get("Startup", 0.08))
	var duration := maxf(float(data.get("Duration", 0.22)), 0.05)
	_arm(caster, "Swing", startup + duration + 0.2)
	var stretch := clampf(travel.length() / (SWING_LEN * S), 0.3, 3.0)
	fx.later(maxf(startup - 1.0 / FPS, 0.0), func():
		var e := _play("ariadne_swing_dash", from, travel, Vector3(stretch * S, S, S))
		e.speed = clampf(9.0 / FPS / duration, 0.6, 2.0))
	if spindle:
		fx.later(startup * 0.5, func(): _play("ariadne_swing_catch", _ground(anchor)))
	var line := SilkLine.new(self, 12, THICK)
	var shot := 0.06
	var end := startup + duration + 0.25
	var ccid := int(data.get("Caster", 0))
	var step := func(t: float) -> bool:
		var caster_now := fx.combatant(ccid)
		if not _valid(caster_now):
			return false
		var hand := _hand(caster_now, anchor)
		var tip := _ground(anchor, lift)
		if t < shot:
			var u := t / shot
			line.pose(vibrate(hand, hand.lerp(tip, u), 12, 0.3 * (1.0 - u)), 0.15)
		elif t < startup + duration:
			line.pose(vibrate(hand, tip, 12, 0.06 * cos(t * 72.0) if t < shot + 0.07 else 0.0), 0.12)
		else:
			var u := clampf((t - startup - duration) / 0.25, 0.0, 1.0)
			line.pose(vibrate(hand, tip, 12, 0.0, 0.0, 0.9 * u), 0.0, maxf(0.3, 1.0 - u * 0.7))
		return t < end
	_animate(line, step, 0.15)


# ----------------------------------------------------------------------- statuses on the real bodies

func _stitched(target: Combatant) -> void:
	_ride("ariadne_stitch", target, 0.55, STITCH_OUT)
	fx.flash(target, SCARLET)
	fx.set_glow(target, "AriadneStitch", CRIMSON, 0.85, SCARLET)
	var cid := target.cid
	fx.later(1.0, func():
		var c := fx.combatant(cid)
		if _valid(c):
			fx.set_glow(c, "AriadneStitch"))


func _rooted(target: Combatant, duration: float) -> void:
	var old = _binds.get(target.cid)
	if _live(old):
		old.queue_free()
	var hold := maxf(duration - (BIND_FRAMES - BIND_OUT) / FPS - BIND_OUT / FPS, 0.05)
	_binds[target.cid] = _ride("ariadne_bind", target, hold, BIND_OUT)
	fx.set_glow(target, "AriadneRoot", CRIMSON, 0.8, SILVER)
	var cid := target.cid
	fx.later(duration, func():
		var c := fx.combatant(cid)
		if _valid(c):
			fx.set_glow(c, "AriadneRoot"))


# ----------------------------------------------------------------------- events

func handle(kind: String, data: Dictionary) -> bool:
	var ability = data.get("AbilityId")
	match kind:
		"SpindleThrown":
			_spindle_thrown(data)
			return true
		"SpindlePlanted", "SpindleRemoved", "SnapFizzled":
			return true # drawn from the replicated Spindles attr
		"ThreadCrossed":
			_thread_crossed(data)
			return true
		"Snapped":
			_snapped(data)
			return true
		"ReelHooked", "ReelBroken":
			return true
		"ReelPulled":
			_reel_pulled(data)
			return true
		"LabyrinthRaised":
			_labyrinth(data)
			return true
		"LabyrinthCaught":
			_labyrinth_caught(data)
			return true
		"LabyrinthEnded":
			_labyrinth_ended(data)
			return true
		"SwingAnchored":
			_swings[int(data.get("Caster", 0))] = {"Anchor": data.get("Anchor", Vector3.ZERO), "SpindleId": int(data.get("SpindleId", 0))}
			return true
		"Dash":
			if ability == "SilkSwing":
				_swing(data)
				return true
		"ProjectileSpawned":
			return _projectile(data)
		"ProjectileEnded":
			return _projectile_ended(data)
		"MarkStacks":
			if ability == "AriadneNeedle":
				var target := fx.combatant(data.get("Target"))
				if _valid(target) and data.get("Proc") == true:
					_stitched(target)
				elif _valid(target) and int(data.get("Stacks", 0)) > 0:
					fx.flash(target, SCARLET)
				return true
		"StatusApplied":
			var source := fx.combatant(data.get("Source"))
			var target := fx.combatant(data.get("Target"))
			if data.get("Status") == "Rooted" and _valid(target) and source != null and source.champion_id == "Ariadne":
				_rooted(target, float(data.get("Duration", 1.0)))
			return false # the status label still shows
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				for g in ["AriadneSlow", "AriadneStitch", "AriadneRoot"]:
					fx.set_glow(target, g)
				var b = _binds.get(target.cid)
				if _live(b):
					b.queue_free()
				_binds.erase(target.cid)
			return false
	return false
