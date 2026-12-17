class_name OstraFx
extends RefCounted
## Ostra, the Dawnkeeper: her kit drawn with the approved Blender exports (res://assets/vfx/ostra_*, made by
## myth_gamedev/vfx/ostra_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at
## 1 stud = 1/3 m). Each export is one beat of a station; what must follow live game state is driven here:
##   the ray (hand -> target, stretched along its length, re-aimed every frame, retargets in place), its
##   contact bloom and tick pops on the target; the bud (its telegraph only for the caster's team), bloom,
##   burst and the briar root on the enemy; the link thread between two moving bodies, the shared-damage bead
##   riding down it, the sun glyph over the ally; Daybreak's cast + release, the hit pops (as the wave reaches
##   each enemy) and the silence sigil; the Sunrise mark (sun behind the ally), the held catch-ring and the
##   payout; the Sunstep dash stretched along the real dash, the heal pop and the haste streaks.
## Held pieces loop between their loop_start/loop_end events while the gameplay lasts, then jump to their
## outro ("end" / "out" / "payout"). The kit's rim coats wrap a capsule stand-in, so they are not exported:
## statuses glow the real body's silhouette instead (FxWorld.set_glow / flash).
## Server events: see scripts/server/ostra_service.gd (BeamStarted/Tick/Ended, BloomThrown/Bloomed/Burst,
## LinkStarted/Shared/Ended, SunriseMarked/Held/Ended, SunstepTouched) plus the generic CastStarted,
## ConeStrike, Dash, Hasted and StatusApplied for Daybreak, Sunstep and the silence.

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const FPS := 30.0
## Segment pieces: kit length of the authored segment (export_pantheon.py's SEG_LEN).
const RAY_LEN := 4.8952
const LINK_LEN := 4.3447
const MARK_LEN := 2.6678
const DASH_LEN := 10.0 / 3.0
## Where the kit's pieces meet the bodies (studs, from the feet): the hand with the arm raised to theta (the
## build's hand_at: SHOULDER (0, -0.25, 1.4) + the 0.7 arm), the beam's contact (0.3 short of the chest).
const CONTACT_BACK := 0.894
const CONTACT_UP := 3.54
const CHEST_UP := 3.6
const LINK_FROM := Vector2(0.78, 3.9) # forward, up: the thread leaves her chest
const LINK_TO_BACK := 0.84
## Clip frames (1-based) from the export's events.
const RAY_END := 52.0
const ROOT_OUT := 74.0
const ROOT_FRAMES := 86.0
const LINK_END := 94.0
const GLYPH_END := 91.0
const SIGIL_OUT := 117.0
const SIGIL_FRAMES := 127.0
const SUN_PAYOUT := 119.0
const BUD_LAND := 2.0
const BUD_BLOOM := 38.0
const SEED_LAND := 13.0
const BEAD_ARRIVE := 9.0
const CAST_RELEASE := 11.0
const HASTE_FRAMES := 40.0
## Arm poses (the build's shoulder theta, radians about the kit's Y).
const ARM := {"Ray": -2.0, "Bloom": -2.4, "Link": -1.75, "Daybreak": -1.65, "Sunrise": -1.75}
## Daybreak's wave: reaches the cone's edge 8 frames after the release (ease out, power 2.4).
const WAVE_FRAMES := 8.0

const GOLD := Color(1.0, 0.82, 0.45)
const PEACH := Color(1.0, 0.62, 0.42)
const ROSE := Color(0.93, 0.3, 0.48)
const WHITE_GOLD := Color(1.0, 0.95, 0.8)

var fx: FxWorld
var ready := false
var FLOOR := 0.0

## One clip playing: {Fx, Hold (frame it freezes on, -1 none), End (frame it is freed on), Ride (Callable(fx)
## every frame), Until (module-clock time it leaves its loop and jumps to Out), Out (frame)}.
var _runs: Array = []
var _beams: Dictionary = {} # caster cid -> {Beam, Contact, Target, Mode, Seen}
var _buds: Dictionary = {} # bud id -> {Run, Seed, Caster, Position}
var _links: Dictionary = {} # caster cid -> {Thread, Glyph, Target}
var _marks: Dictionary = {} # target cid -> {Run, Caster}
var _statuses: Dictionary = {} # "cid/key" -> run
var _arms: Dictionary = {} # cid -> {Theta, Until, Node, Now}


func init(world: FxWorld) -> void:
	fx = world
	FLOOR = Config.ARENA.FloorY
	ready = USE_TOON
	if USE_TOON and not PlutusFx.USE_TOON:
		ToonEffect.prewarm_load() # (PlutusFx loads and warms every exported effect, these included)
	fx.on_frame(func(dt): _step(dt))


static func _now() -> float:
	return Sched.clock()


func _later(seconds: float, fn: Callable) -> void:
	fx.later(seconds, fn)


func _ground(p: Vector3, lift := 0.0) -> Vector3:
	return Vector3(p.x, FLOOR + lift, p.z)


static func _flat(v: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized() if v.length() > 0.001 else Vector3(0, 0, -1)


static func _valid(c) -> bool:
	return c != null and is_instance_valid(c) and c.is_inside_tree()


static func _alive(c) -> bool:
	return _valid(c) and c.alive


func _cids(list) -> Array:
	var out := []
	if list is Array:
		for cid in list:
			var c := fx.combatant(cid)
			if c != null:
				out.append(c)
	return out


## The yaw basis that turns the kit's +X along `aim` (ToonEffect.spawn_aimed's), scaled.
static func _aimed(aim: Vector3, scale: Vector3) -> Basis:
	var d := _flat(aim)
	return Basis(UP, atan2(-d.x, -d.z) + PI / 2.0).scaled(scale)


## A segment piece authored along +X from its origin, `length` kit units long, laid from a to b: stretched
## along the segment only (its thickness stays 3x), pitched to follow it.
static func _segment(a: Vector3, b: Vector3, length: float) -> Transform3D:
	var d := b - a
	var n := d.length()
	if n < 0.01:
		d = Vector3(1, 0, 0)
		n = 0.01
	var x := d / n
	var y := (UP - x * UP.dot(x))
	y = y.normalized() if y.length() > 0.001 else Vector3(0, 0, 1)
	var z := x.cross(y)
	return Transform3D(Basis(x * (n / length), y * S, z * S), a)


# ----------------------------------------------------------------------- runs

func _play(id: String, at: Vector3, aim: Vector3, scale = S, keep := Callable()) -> Dictionary:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	var e := ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)
	if keep.is_valid():
		e.isolate(keep)
	var run := {"Fx": e, "Hold": -1.0, "End": 1e9, "Ride": Callable(), "Until": -1.0, "Out": -1.0}
	_runs.append(run)
	return run


## A run riding a combatant's feet (statuses), camera-facing (no yaw) unless `aim` is given.
func _ride(id: String, c: Combatant, aim := Vector3(1, 0, 0)) -> Dictionary:
	var run := _play(id, _ground(c.global_position), aim)
	run.Fx.follow = c
	return run


static func _live(run) -> bool:
	return run is Dictionary and is_instance_valid(run.Fx) and not run.Fx.is_queued_for_deletion()


## Out of its loop, on to frame `from` (never backwards); freed at `end` if given.
static func _seek(run, from: float, end = null) -> void:
	if not _live(run):
		return
	var e: ToonEffect = run.Fx
	run.Hold = -1.0
	run.Until = -1.0
	e.looping = false
	e.speed = maxf(e.speed, 1.0)
	if end != null:
		run.End = end
	if e.current_frame() < from:
		e.start_frame = from


static func _free(run) -> void:
	if _live(run):
		run.Fx.queue_free()


## Loops a held run until `seconds` from now, then jumps to its outro frame `out`.
func _hold_loop(run: Dictionary, seconds: float, out: float) -> void:
	run.Fx.looping = true
	run.Until = _now() + maxf(seconds, 0.05)
	run.Out = out


func _step(_dt: float) -> void:
	for i in range(_runs.size() - 1, -1, -1):
		var run: Dictionary = _runs[i]
		if not _live(run):
			_runs.remove_at(i)
			continue
		var e: ToonEffect = run.Fx
		var f: float = e.current_frame()
		if run.Hold > 0.0 and f >= run.Hold:
			e.speed = 0.0
			e.start_frame = run.Hold
		if run.Until >= 0.0 and _now() >= run.Until:
			run.Until = -1.0
			if run.Out > 0.0:
				_seek(run, run.Out)
			else:
				e.finish()
		if run.Ride.is_valid():
			run.Ride.call(e)
		if f >= run.End:
			e.queue_free()
			_runs.remove_at(i)
	_step_beams()
	_step_arms()


# ----------------------------------------------------------------------- the arm (her Blender body's shoulder)

func _shoulder(c: Combatant) -> Node3D:
	if c == null or c.body == null:
		return null
	var model := c.body.get_node_or_null("ToonBody")
	if model == null:
		return null
	return model.find_child("*_Shoulder", true, false) as Node3D


## Raises her arm to `theta` (the kit's shoulder angle) for `seconds`, then lowers it.
func _arm(c: Combatant, pose: String, seconds: float) -> void:
	if not _valid(c):
		return
	if BodyAnim.drives(c):
		return # the shared body animation plays the kit's keyed arm (scripts/client/fx/body_anim.gd)
	var a: Dictionary = _arms.get(c.cid, {"Now": 0.0})
	a.Theta = ARM.get(pose, -1.75)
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
			# a turn about Blender +Y is a turn about Godot -Z
			node.rotation = Vector3(0, 0, -a.Now)
		if goal == 0.0 and absf(a.Now) < 0.01:
			if node != null:
				node.rotation = Vector3.ZERO
			_arms.erase(cid)


# ----------------------------------------------------------------------- Ray of Dawn (LMB)

func _hand(c: Combatant, toward: Vector3) -> Vector3:
	var d := _flat(toward - c.global_position)
	return _ground(c.global_position) + d * 2.04 + UP * 5.07


func _contact(target: Combatant, from: Vector3) -> Vector3:
	var d := _flat(target.global_position - from)
	return _ground(target.global_position) - d * CONTACT_BACK + UP * CONTACT_UP


func _beam_glow(target: Combatant, mode: String) -> void:
	if mode == "Heal":
		fx.set_glow(target, "OstraRay", GOLD, 0.82, WHITE_GOLD)
	else:
		fx.set_glow(target, "OstraRay", PEACH, 0.8, ROSE)


func _beam_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var target := fx.combatant(data.get("Target"))
	if not _valid(caster) or not _valid(target):
		return
	var cid := caster.cid
	var mode: String = str(data.get("Mode", "Heal"))
	var entry: Dictionary = _beams.get(cid, {})
	if entry.is_empty() or not _live(entry.get("Beam")):
		var beam := _play("ostra_ray_beam", _hand(caster, target.global_position), target.global_position - caster.global_position)
		beam.Fx.looping = true
		entry = {"Beam": beam, "Contact": null, "Target": 0, "Mode": mode, "Seen": _now()}
		_beams[cid] = entry
	elif int(entry.Target) != target.cid or entry.Mode != mode:
		_end_contact(entry)
	entry.Seen = _now()
	if int(entry.Target) != target.cid or entry.Mode != mode or not _live(entry.Contact):
		var contact := _play("ostra_ray_contact_" + mode.to_lower(), _ground(target.global_position), target.global_position - caster.global_position)
		contact.Fx.looping = true
		contact.Fx.start_frame = 3.0 # the beam is already reaching it
		entry.Contact = contact
	entry.Target = target.cid
	entry.Mode = mode
	_beam_glow(target, mode)
	_arm(caster, "Ray", 0.6)


func _end_contact(entry: Dictionary) -> void:
	var old := fx.combatant(entry.get("Target", 0))
	if old != null:
		fx.set_glow(old, "OstraRay")
	_seek(entry.get("Contact"), RAY_END)
	entry.Contact = null
	entry.Target = 0


func _beam_ended(cid: int, reason: String) -> void:
	var entry: Dictionary = _beams.get(cid, {})
	if entry.is_empty():
		return
	_end_contact(entry)
	if reason == "Retarget":
		return # BeamStarted follows at once and turns the same beam
	_beams.erase(cid)
	var beam = entry.get("Beam")
	if _live(beam):
		var last: Vector3 = entry.get("LastEnd", beam.Fx.global_position)
		var caster := fx.combatant(cid)
		# the taper plays on the last segment, riding the caster's hand
		beam.Ride = func(e: ToonEffect):
			if _valid(caster):
				e.global_transform = _segment(_hand(caster, last), last, RAY_LEN)
		_seek(beam, RAY_END)


func _beam_tick(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var entry: Dictionary = _beams.get(int(data.get("Caster", 0)), {})
	if not entry.is_empty():
		entry.Seen = _now()
	var mode: String = str(data.get("Mode", "Heal"))
	var from := caster.global_position if _valid(caster) else target.global_position + Vector3(1, 0, 0)
	var tick := _play("ostra_ray_tick_" + mode.to_lower(), _ground(target.global_position), target.global_position - from)
	tick.Fx.follow = target


## Every frame: the beam laid from her hand to the target's contact point, the contact bloom turned to her.
func _step_beams() -> void:
	for cid in _beams.keys():
		var entry: Dictionary = _beams[cid]
		var caster := fx.combatant(cid)
		var target := fx.combatant(entry.get("Target", 0))
		var beam = entry.get("Beam")
		if not _alive(caster) or not _live(beam) or _now() - float(entry.Seen) > 1.2 \
				or (int(entry.Target) != 0 and not _alive(target)):
			_beam_ended(cid, "Lost")
			continue
		if not _alive(target):
			continue # retargeting: the beam holds its last segment for the moment between
		var end := _contact(target, caster.global_position)
		entry.LastEnd = end
		beam.Fx.global_transform = _segment(_hand(caster, target.global_position), end, RAY_LEN)
		var contact = entry.get("Contact")
		if _live(contact):
			contact.Fx.global_transform = Transform3D(_aimed(target.global_position - caster.global_position, Vector3.ONE * S), _ground(target.global_position))
		_arm(caster, "Ray", 0.3)


# ----------------------------------------------------------------------- Morning Bloom (RMB)

static func _arc(from: Vector3, to: Vector3, height: float, u: float) -> Vector3:
	return from.lerp(to, u) + UP * 4.0 * height * u * (1.0 - u)


func _hide_telegraph(caster) -> Callable:
	if fx.sees_cast_preview(caster):
		return Callable()
	return func(n: String) -> bool: return not n.contains("Tele")


func _bloom_thrown(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var id := int(data.get("Id", 0))
	var to := _ground(data.Position)
	var start: Vector3 = data.get("From", to)
	var d := _flat(to - start)
	var from := _ground(start) + d * 1.4 + UP * 5.75
	var flight := maxf(float(data.get("FlightTime", 0.35)), 0.05)
	var seed_run := _play("ostra_bloom_seed", from, d)
	seed_run.Fx.speed = (SEED_LAND - 1.0) / FPS / flight
	seed_run.End = SEED_LAND + 1.0
	var height := 3.9 + (to - from).length() * 0.04
	seed_run.Ride = func(e: ToonEffect):
		e.global_position = _arc(from, to, height, clampf((e.current_frame() - 1.0) / (SEED_LAND - 1.0), 0.0, 1.0))
	seed_run.Ride.call(seed_run.Fx)
	if _valid(caster):
		_arm(caster, "Bloom", 0.25)
	var radius := float(data.get("Radius", 5.0))
	var delay := maxf(float(data.get("Delay", 1.2)), 0.05)
	var bud_entry := {"Run": null, "Caster": int(data.get("Caster", 0)), "Position": to}
	_buds[id] = bud_entry
	_later(flight, func():
		if not is_same(_buds.get(id), bud_entry):
			return # it already burst or bloomed
		var run := _play("ostra_bloom_bud", to, Vector3(1, 0, 0), S * radius / 5.0, _hide_telegraph(caster))
		run.Fx.speed = (BUD_BLOOM - BUD_LAND) / FPS / delay
		run.Hold = BUD_BLOOM - 1.0
		bud_entry.Run = run
		_later(delay + 1.5, func(): # in case the bloom is lost
			if is_same(_buds.get(id), bud_entry):
				_buds.erase(id)
				_free(run)))


func _take_bud(id: int):
	var entry = _buds.get(id)
	_buds.erase(id)
	if entry != null:
		_free(entry.Run)
	return entry


func _bloom_bloomed(data: Dictionary) -> void:
	var entry = _take_bud(int(data.get("Id", 0)))
	if data.get("Fizzled", false):
		return
	var caster := fx.combatant(data.get("Caster"))
	var at := _ground(data.Position)
	_play("ostra_bloom_bloom", at, Vector3(1, 0, 0), S * float(data.get("Radius", 5.0)) / 5.0, _hide_telegraph(caster))
	for ally in _cids(data.get("Targets")):
		_ride("ostra_bloom_ally", ally)
		fx.flash(ally, GOLD)


func _bloom_burst(data: Dictionary) -> void:
	_take_bud(int(data.get("Id", 0)))
	var caster := fx.combatant(data.get("Caster"))
	var at := _ground(data.Position)
	_play("ostra_bloom_burst", at, Vector3(1, 0, 0), S, _hide_telegraph(caster))
	for target in _cids(data.get("Targets")):
		var duration := float(data.get("RootDuration", 1.5))
		var key := "%d/Root" % target.cid
		_free(_statuses.get(key))
		var run := _ride("ostra_bloom_root", target)
		_hold_loop(run, duration - (ROOT_FRAMES - ROOT_OUT) / FPS, ROOT_OUT)
		_statuses[key] = run
		fx.flash(target, ROSE)


# ----------------------------------------------------------------------- Dawnlink (Q)

func _link_ends(caster: Combatant, ally: Combatant) -> Array:
	var d := _flat(ally.global_position - caster.global_position)
	var a := _ground(caster.global_position) + d * LINK_FROM.x + UP * LINK_FROM.y
	var b := _ground(ally.global_position) - d * LINK_TO_BACK + UP * CHEST_UP
	return [a, b]


func _link_started(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var ally := fx.combatant(data.get("Target"))
	if not _valid(caster) or not _valid(ally):
		return
	_link_ended(caster.cid)
	var ends := _link_ends(caster, ally)
	var thread := _play("ostra_link_thread", ends[0], ends[1] - ends[0])
	thread.Fx.looping = true
	thread.Ride = func(e: ToonEffect):
		if _valid(caster) and _valid(ally):
			var p := _link_ends(caster, ally)
			e.global_transform = _segment(p[0], p[1], LINK_LEN)
	thread.Ride.call(thread.Fx)
	var glyph := _ride("ostra_link_glyph", ally)
	glyph.Fx.looping = true
	var entry := {"Thread": thread, "Glyph": glyph, "Target": ally.cid}
	_links[caster.cid] = entry
	_arm(caster, "Link", 0.5)
	var cid := caster.cid
	_later(float(data.get("Duration", 5.0)) + 0.6, func(): # in case the end is lost
		if is_same(_links.get(cid), entry):
			_link_ended(cid))


func _link_ended(cid: int) -> void:
	var entry = _links.get(cid)
	_links.erase(cid)
	if entry == null:
		return
	_seek(entry.Thread, LINK_END)
	_seek(entry.Glyph, GLYPH_END)


func _link_shared(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var ally := fx.combatant(data.get("Target"))
	if not _valid(caster) or not _valid(ally):
		return
	var ends := _link_ends(caster, ally)
	var bead := _play("ostra_link_bead", ends[1], ends[0] - ends[1])
	bead.End = BEAD_ARRIVE + 1.0
	bead.Ride = func(e: ToonEffect):
		if not _valid(caster) or not _valid(ally):
			return
		var p := _link_ends(caster, ally)
		var u := clampf((e.current_frame() - 1.0) / (BEAD_ARRIVE - 1.0), 0.0, 1.0)
		u = u * u * (3.0 - 2.0 * u)
		e.global_transform = Transform3D(_aimed(p[0] - p[1], Vector3.ONE * S), p[1].lerp(p[0], u))
	bead.Ride.call(bead.Fx)
	_later((BEAD_ARRIVE - 1.0) / FPS, func():
		if _valid(caster):
			var pop := _play("ostra_link_share_pop", _ground(caster.global_position), ally.global_position - caster.global_position if _valid(ally) else caster.facing())
			pop.Fx.follow = caster)


# ----------------------------------------------------------------------- Daybreak (E)

var _casts: Dictionary = {} # caster cid -> run


func _daybreak_cast(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	if not _valid(caster):
		return
	_free(_casts.get(caster.cid))
	var run := _play("ostra_daybreak_cast", _ground(caster.global_position), data.get("Direction", caster.facing()))
	run.Fx.speed = (CAST_RELEASE - 1.0) / FPS / maxf(float(data.get("Duration", 0.3)), 0.05)
	run.Hold = CAST_RELEASE - 0.5
	var cid := caster.cid
	run.Ride = func(e: ToonEffect):
		var c := fx.combatant(cid)
		if _valid(c):
			e.global_transform = Transform3D(_aimed(c.facing(), Vector3.ONE * S), _ground(c.global_position))
	_casts[cid] = run
	_arm(caster, "Daybreak", float(data.get("Duration", 0.3)) + 0.5)
	_later(float(data.get("Duration", 0.3)) + 0.6, func():
		if is_same(_casts.get(cid), run):
			_casts.erase(cid)
			_free(run))


func _end_cast(cid: int) -> void:
	_free(_casts.get(cid))
	_casts.erase(cid)


## Seconds after the release until the wave reaches `distance` studs of a `range_`-stud cone.
static func _wave_delay(distance: float, range_: float) -> float:
	var e := clampf((distance - 0.25 * S - 0.45 * S) / maxf(range_ * 1.08 - 0.45 * S, 0.1), 0.0, 1.0)
	return (1.0 - pow(1.0 - e, 1.0 / 2.4)) * WAVE_FRAMES / FPS


func _daybreak(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	_end_cast(cid)
	var origin := _ground(data.Origin)
	var d := _flat(data.Direction)
	var range_ := float(data.get("Range", 12.0))
	_play("ostra_daybreak_release", origin, d, S * range_ / 12.0)
	fx.shake(origin, 0.35, 0.22)
	var caster := fx.combatant(cid)
	if _valid(caster):
		_arm(caster, "Daybreak", 0.5)
	for target in _cids(data.get("Hits")):
		var off: Vector3 = target.global_position - origin
		off.y = 0.0
		_later(_wave_delay(off.length(), range_), func():
			if _valid(target):
				_ride("ostra_daybreak_target", target, _flat(off))
				fx.flash(target, GOLD))


func _silenced(target: Combatant, duration: float) -> void:
	var key := "%d/Silence" % target.cid
	var run = _statuses.get(key)
	var out_time := (SIGIL_FRAMES - SIGIL_OUT) / FPS
	if _live(run) and run.Fx.looping:
		run.Until = maxf(run.Until, _now() + duration - out_time)
	else:
		run = _ride("ostra_silence_target", target)
		_hold_loop(run, duration - out_time, SIGIL_OUT)
		_statuses[key] = run
	fx.set_glow(target, "OstraSilence", ROSE, 0.8, ROSE)
	var mine: Dictionary = run
	_later(duration, func():
		if is_same(_statuses.get(key), mine) and _valid(target):
			fx.set_glow(target, "OstraSilence"))


# ----------------------------------------------------------------------- Second Sunrise (R)

func _sunrise_marked(data: Dictionary) -> void:
	var caster := fx.combatant(data.get("Caster"))
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var old = _marks.get(target.cid)
	if old != null:
		_free(old.Run)
	if _valid(caster) and caster != target:
		var d := _flat(target.global_position - caster.global_position)
		var a := _ground(caster.global_position) + d * 2.07 + UP * 4.57
		var b := _ground(target.global_position) - d * 0.9 + UP * 3.45
		var beam := _play("ostra_sunrise_beam", a, d)
		beam.Ride = func(e: ToonEffect):
			if _valid(caster) and _valid(target):
				var dd := _flat(target.global_position - caster.global_position)
				e.global_transform = _segment(_ground(caster.global_position) + dd * 2.07 + UP * 4.57,
					_ground(target.global_position) - dd * 0.9 + UP * 3.45, MARK_LEN)
		beam.Ride.call(beam.Fx)
	if _valid(caster):
		_arm(caster, "Sunrise", 0.5)
	var run := _ride("ostra_sunrise_mark", target)
	run.Fx.looping = true
	var entry := {"Run": run, "Caster": int(data.get("Caster", 0))}
	_marks[target.cid] = entry
	fx.set_glow(target, "OstraSunrise", GOLD, 0.8, GOLD)
	var tcid := target.cid
	_later(float(data.get("Duration", 4.0)) + 0.8, func(): # in case the end is lost
		if is_same(_marks.get(tcid), entry):
			_sunrise_ended({"Target": tcid}))


func _sunrise_held(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if _valid(target):
		_ride("ostra_sunrise_held", target)
		fx.flash(target, WHITE_GOLD)


func _sunrise_ended(data: Dictionary) -> void:
	var tcid := int(data.get("Target", 0))
	var entry = _marks.get(tcid)
	_marks.erase(tcid)
	var target := fx.combatant(tcid)
	if entry != null:
		_seek(entry.Run, SUN_PAYOUT)
	if _valid(target):
		fx.set_glow(target, "OstraSunrise")
		if target.alive:
			_ride("ostra_sunrise_payout", target)
			fx.flash(target, GOLD)


# ----------------------------------------------------------------------- Sunstep (SPACE)

func _sunstep(data: Dictionary) -> void:
	var from := _ground(data.From)
	var travel := _ground(data.To) - from
	var stretch := clampf(travel.length() / DASH_LEN, 0.6 * S / 3.0, 2.0 * S)
	var startup := float(data.get("Startup", 0.05))
	var duration := maxf(float(data.get("Duration", 0.25)), 0.05)
	_later(maxf(startup - 1.0 / FPS, 0.0), func():
		var run := _play("ostra_sunstep_dash", from, travel, Vector3(stretch, S, S))
		run.Fx.speed = clampf(6.0 / FPS / duration, 0.6, 1.4))


func _sunstep_touched(data: Dictionary) -> void:
	var ally := fx.combatant(data.get("Target"))
	if _valid(ally):
		_ride("ostra_sunstep_ally", ally)
		fx.flash(ally, GOLD)


func _sunstep_hasted(data: Dictionary) -> void:
	var ally := fx.combatant(data.get("Target"))
	if not _valid(ally):
		return
	var duration := maxf(float(data.get("Duration", 1.5)), 0.1)
	var key := "%d/Haste" % ally.cid
	_free(_statuses.get(key))
	var run := _ride("ostra_sunstep_haste", ally, ally.facing())
	run.Fx.speed = HASTE_FRAMES / FPS / duration
	var cid := ally.cid
	run.Ride = func(e: ToonEffect):
		var c := fx.combatant(cid)
		if _valid(c):
			e.global_transform = Transform3D(_aimed(c.facing(), Vector3.ONE * S), _ground(c.global_position))
	_statuses[key] = run
	fx.set_glow(ally, "OstraHaste", PEACH, 0.85, GOLD)
	_later(duration, func():
		if _valid(ally):
			fx.set_glow(ally, "OstraHaste"))


# ----------------------------------------------------------------------- events

func _clear_target(c: Combatant) -> void:
	for key in ["Root", "Silence", "Haste"]:
		var k := "%d/%s" % [c.cid, key]
		_free(_statuses.get(k))
		_statuses.erase(k)
	for g in ["OstraRay", "OstraSilence", "OstraSunrise", "OstraHaste"]:
		fx.set_glow(c, g)
	var mark = _marks.get(c.cid)
	if mark != null:
		_marks.erase(c.cid)
		_free(mark.Run)
	_beam_ended(c.cid, "Died")
	_link_ended(c.cid)
	_end_cast(c.cid)


## Draws the event if it is one of Ostra's; returns true when it replaces the generic effect.
func handle(kind: String, data: Dictionary) -> bool:
	var ability = data.get("AbilityId")
	match kind:
		"BeamStarted":
			_beam_started(data)
			return true
		"BeamTick":
			_beam_tick(data)
			return true
		"BeamEnded":
			_beam_ended(int(data.get("Caster", 0)), str(data.get("Reason", "")))
			return true
		"BloomThrown":
			_bloom_thrown(data)
			return true
		"BloomBloomed":
			_bloom_bloomed(data)
			return true
		"BloomBurst":
			_bloom_burst(data)
			return true
		"LinkStarted":
			_link_started(data)
			return true
		"LinkShared":
			_link_shared(data)
			return true
		"LinkEnded":
			_link_ended(int(data.get("Caster", 0)))
			return true
		"SunriseMarked":
			_sunrise_marked(data)
			return true
		"SunriseHeld":
			_sunrise_held(data)
			return true
		"SunriseEnded":
			_sunrise_ended(data)
			return true
		"SunstepTouched":
			_sunstep_touched(data)
			return true
		"CastStarted":
			if ability == "Daybreak":
				_daybreak_cast(data)
			return false # the generic cast bar (and the team's cone preview) still show
		"CastCancelled", "Interrupted":
			_end_cast(int(data.get("Target", 0)))
			return false
		"ConeStrike":
			if ability == "Daybreak":
				_daybreak(data)
				return true
		"Dash":
			if ability == "Sunstep":
				_sunstep(data)
				return true
		"Hasted":
			if ability == "Sunstep":
				_sunstep_hasted(data)
				return true
		"StatusApplied":
			var source := fx.combatant(data.get("Source"))
			var target := fx.combatant(data.get("Target"))
			if data.get("Status") == "Silenced" and target != null and source != null and source.champion_id == "Ostra":
				_silenced(target, float(data.get("Duration", 1.5)))
			return false # the status label still shows
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				_clear_target(target)
			return false
	return false
