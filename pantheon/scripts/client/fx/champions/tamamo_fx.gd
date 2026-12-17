class_name TamamoFx
extends RefCounted
## Tamamo, the Foxfire Trickster: her kit drawn with the Blender exports (res://assets/vfx/tamamo_*, made by
## myth_gamedev/vfx/tamamo_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at
## 1 stud = 1/3 m). Ivory + vermilion paper and lacquer, spectral blue foxfire (solid cel flames), ink outlines.
##   Her model (tamamo_model) is posed by BodyAnim (data/body_anim/tamamo_model.json, written by the kit's export
##   build: ArmR / ArmL / Body pivots); this module registers her ability actions.
##   NINE TAILS: each body (hers and her Mirror Fox's) shows exactly attr Tails tails: the model's static
##   *_Tail<k> pivots are scaled -- a spent tail flares and burns down in foxfire (tamamo_tail_burn laid on that
##   tail's frame), a regrown one unfurls out of a foxfire bulb (tamamo_tail_grow). Outer tails go first.
##   MIRROR FOX: enemies see two identical Tamamos; her team and spectators (FxWorld.sees_cast_preview) see the clone
##   at 60% opacity under a foxfire rim silhouette (tamamo_mirror_tell, one rim per tail it shows).
## Server events: scripts/server/tamamo_service.gd (LanternsPlaced / LanternsFired, MirrorFoxSpawned / MirrorFoxEnded,
## Charmed, CharmWeakUsed, SwapStep / SwapStepped, GatesRaised / GatesTick / GatePassed / GatesEnded) + the generic
## ProjectileSpawned (FoxfireWisp Styles Wisp / Wisp3 / ..P / WispMini, KitsuneBi "Lantern", FoxMaskCharm "Mask",
## with Steer) / ProjectileEnded / Dash / Death.

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const WRAP := 1.35
const TRAIL_EVERY := 0.05
const SWAP_LEN := 3.0 # the swap_dash piece's authored segment (kit m)
const N_TAILS := 9
const TAIL_ORDER := [4, 3, 5, 2, 6, 1, 7, 0, 8] # the first n show with n tails (outer pairs go first)
const TAIL_BURN := 0.32 # seconds a spent tail takes to burn down
const TAIL_GROW := 0.5
# export window frames
const LANTERN_FIRE := 30.0
const TELL_OUT := 28.0
const COAT_OUT := 51.0
const MARK_OUT := 29.0
const GATE_OUT := 41.0
const TELL_OPACITY := 0.6
const BLUE := Color(0.4, 0.8, 1.0)
const VERMILION := Color(1.0, 0.35, 0.2)

var fx: FxWorld
var ready := false
var FLOOR := 0.0

var _runs: Array = [] # {Fx, Until, Out}
var _riders: Array = [] # {Fx, C, Scale}
var _flights: Dictionary = {} # projectile id -> {Fx, Pos, Dir, Speed, Range, Travelled, Steer, Kind, NextTrail, Big}
var _fades: Array = [] # {Fx, Start, Len, Basis, At}
var _bodies: Dictionary = {} # cid -> {Model, Nodes [9], Rest [9 Transform3D], Shown [9 bool], Anim [9 {T0, Kind}], Tails}
var _lanterns: Dictionary = {} # placement id -> [fx...]
var _tells: Dictionary = {} # clone cid -> {Fx, Owner}
var _charms: Dictionary = {} # target cid -> {Coat, Until, Mark, Face}
var _gates: Dictionary = {} # gates id -> {Fx: [], Points, Dir}
var _trail_ring: Array = []
var _trail_next := 0
var _pool_check := 0.0


func init(world: FxWorld) -> void:
	fx = world
	FLOOR = Config.ARENA.FloorY
	ready = USE_TOON
	fx.on_frame(func(dt): _step(dt))
	# her cast poses (data/body_anim/tamamo_model.json: FlickWind / Flick / Sweep / Summon / ThrowWind / Throw / Raise /
	# Dash / Point / Seal)
	BodyAnim.register_actions({
		"FoxfireWisp": {"wind": [[1.0, "FlickWind", "out"]], "fire": [[0.05, "Flick", "expo"]], "hold": 0.05, "recover": 0.18},
		"KitsuneBi": {"fire": [[0.08, "Sweep", "expo"]], "hold": 0.25, "recover": 0.3},
		"MirrorFox": {"fire": [[0.06, "Seal", "expo"]], "hold": 0.3, "recover": 0.3},
		"FoxMaskCharm": {"wind": [[1.0, "ThrowWind", "out"]], "fire": [[0.05, "Throw", "expo"]], "hold": 0.12, "recover": 0.25},
		"SwapStep": {"fire": [[0.04, "Dash+LeanF", "out"]], "hold_for": "dash", "recover": 0.2},
		"ShrineGates": {"wind": [[0.4, "Raise", "out"], [1.0, "Raise", "lin"]], "fire": [[0.05, "Summon", "expo"]], "hold": 0.25, "recover": 0.35},
	})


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


static func _is_fox(c) -> bool:
	return c != null and (c.champion_id == "Tamamo" or c.champion_id == "TamamoClone")


func _height() -> float:
	return float(Config.COMBAT.ProjectileHeight)


# ----------------------------------------------------------------------- clips

func _play(id: String, at: Vector3, aim := Vector3(1, 0, 0), scale = S) -> ToonEffect:
	var s: Vector3 = scale if scale is Vector3 else Vector3.ONE * float(scale)
	return ToonEffect.spawn_aimed(id, fx, at, aim, Vector3(1, 0, 0), s)


func _segment(id: String, from: Vector3, to: Vector3, authored: float) -> ToonEffect:
	var travel := _ground(to) - _ground(from)
	var stretch := clampf(travel.length() / (authored * S), 0.25, 3.0)
	return _play(id, _ground(from), travel, Vector3(stretch * S, S, S))


func _ride(id: String, c: Combatant, wide := false, looping := true, scale := 1.0) -> ToonEffect:
	var s := (Vector3(S * WRAP, S, S * WRAP) if wide else Vector3.ONE * S) * scale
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
	for r in _runs:
		if r.Fx == e:
			r.Until = _now() + seconds
			return
	_runs.append({"Fx": e, "Until": _now() + seconds, "Out": out})


## A looping single (the wisps, the mask) posed from code every frame: its clip keeps flickering in place.
func _single(id: String) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "TamFX_%s" % id
	e.snap_ground = false
	e.free_on_finish = false
	e.looping = true
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	return e


func _pooled(id: String) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "TamFX_%s" % id
	e.free_on_finish = false
	e.fix_billboards = true
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	e.visible = false
	e.process_mode = Node.PROCESS_MODE_DISABLED
	e.finished.connect(func():
		e.visible = false
		e.process_mode = Node.PROCESS_MODE_DISABLED)
	return e


static func _rewind(e: ToonEffect) -> void:
	e._done = false
	e._fired.clear()
	e.speed = 1.0
	e.start_frame = 1.0
	e.visible = true
	e.process_mode = Node.PROCESS_MODE_INHERIT


func _foxes() -> Array:
	var out := []
	if fx.client == null or fx.client.world == null:
		return out
	for c in fx.client.world.combatant_list():
		if _valid(c) and _is_fox(c):
			out.append(c)
	return out


## Loaded ahead (one per pool check) once a Tamamo is about, so her first casts don't stall on the glb loads.
const WARM := ["tamamo_wisp", "tamamo_wisp3", "tamamo_wisp_mini", "tamamo_wisp_hit", "tamamo_wisp_hit_big", "tamamo_lantern",
	"tamamo_lantern_bolt", "tamamo_mirror_poof", "tamamo_mirror_tell", "tamamo_mirror_end", "tamamo_mask", "tamamo_mask_trail",
	"tamamo_charm_hit", "tamamo_charm_coat", "tamamo_charm_crack", "tamamo_charm_mark", "tamamo_charm_mark_use", "tamamo_swap_dash",
	"tamamo_swap_burst", "tamamo_swap_impact", "tamamo_gate", "tamamo_gate_pass", "tamamo_gate_tick", "tamamo_tail_burn", "tamamo_tail_grow"]
var _warm_next := 0


func _fill_pools(n: int) -> void:
	if n <= 0:
		return
	if _trail_ring.size() < 18:
		_trail_ring.append(_pooled("tamamo_wisp_trail"))
	if _warm_next < WARM.size():
		var e := _pooled(WARM[_warm_next])
		_warm_next += 1
		e.queue_free.call_deferred()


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
	var foxes := _foxes()
	_step_tails(foxes, now)
	_step_tells(foxes)
	_step_flights(dt)
	_step_fades(now)
	_step_charms(now)
	if now >= _pool_check:
		_pool_check = now + (0.5 if _warm_next >= WARM.size() else 0.1)
		_fill_pools(foxes.size())


# ----------------------------------------------------------------------- passive Nine Tails

func _body_entry(c: Combatant):
	var entry = _bodies.get(c.cid)
	if entry != null and _live(entry.Model):
		return entry
	var model := c.body.get_node_or_null("ToonBody") as ToonEffect if c.body != null else null
	if model == null or not model.is_node_ready() or model.get_child_count() < 1:
		return null
	var nodes := []
	var rest := []
	for k in range(N_TAILS):
		var n := model.find_child("TAM_Body_Tamamo_Tail%d" % k, true, false) as Node3D
		if n == null:
			return null
		nodes.append(n)
		rest.append(n.transform)
	var shown := []
	var anim := []
	for k in range(N_TAILS):
		shown.append(true)
		anim.append(null)
	entry = {"Model": model, "Nodes": nodes, "Rest": rest, "Shown": shown, "Anim": anim, "Tails": N_TAILS}
	_bodies[c.cid] = entry
	return entry


## The world transform of tail k at rest (its pivot at scale 1): the burn / grow pieces are laid on it.
func _tail_frame(entry: Dictionary, k: int) -> Transform3D:
	var n: Node3D = entry.Nodes[k]
	var parent := n.get_parent() as Node3D
	return parent.global_transform * (entry.Rest[k] as Transform3D)


func _step_tails(foxes: Array, now: float) -> void:
	var seen := {}
	for c in foxes:
		seen[c.cid] = true
		var entry = _body_entry(c)
		if entry == null:
			continue
		var n := clampi(int(c.get_attr("Tails", N_TAILS)), 0, N_TAILS)
		var dead: bool = c.is_dead()
		for i in range(N_TAILS):
			var k: int = TAIL_ORDER[i]
			var want := i < n and not dead
			if want != bool(entry.Shown[k]):
				entry.Shown[k] = want
				entry.Anim[k] = {"T0": now, "Kind": "grow" if want else "burn"}
				if not dead and (c.champion_id == "Tamamo" or TamamoLogic.is_decoy(c)):
					var e := ToonEffect.new()
					e.effect_id = "tamamo_tail_grow" if want else "tamamo_tail_burn"
					e.snap_ground = false
					fx.add_child(e)
					e.global_transform = _tail_frame(entry, k)
			_pose_tail(entry, k, now)
		entry.Tails = n
	for cid in _bodies.keys():
		if not seen.has(cid):
			_bodies.erase(cid)


func _pose_tail(entry: Dictionary, k: int, now: float) -> void:
	var node: Node3D = entry.Nodes[k]
	var rest: Transform3D = entry.Rest[k]
	var a = entry.Anim[k]
	var shown: bool = entry.Shown[k]
	if a == null:
		var s := 1.0 if shown else 0.0
		if not is_equal_approx(node.scale.x, s):
			node.transform = Transform3D(rest.basis.orthonormalized().scaled(Vector3.ONE * s), rest.origin)
		return
	var u := (now - float(a.T0)) / (TAIL_GROW if a.Kind == "grow" else TAIL_BURN)
	if u >= 1.0:
		entry.Anim[k] = null
		node.transform = Transform3D(rest.basis.orthonormalized().scaled(Vector3.ONE * (1.0 if shown else 0.0)), rest.origin)
		return
	var b := rest.basis.orthonormalized()
	var s := 1.0
	if a.Kind == "burn":
		# a flare, then it burns down fast (ease in)
		s = 1.12 if u < 0.15 else 1.12 * (1.0 - pow((u - 0.15) / 0.85, 1.6))
	else:
		# unfurl: curled up (an extra pitch about its side axis) -> rest with an overshoot
		var e := 1.0 - pow(1.0 - u, 3.0)
		s = minf(1.12, e * 1.12) if u < 0.7 else lerpf(1.12, 1.0, (u - 0.7) / 0.3)
		b = b * Basis(Vector3(0, 0, 1), 0.9 * (1.0 - e))
	node.transform = Transform3D(b.scaled(Vector3.ONE * maxf(s, 0.0)), rest.origin)


# ----------------------------------------------------------------------- Q Mirror Fox: the ally-only tell

func _step_tells(foxes: Array) -> void:
	var seen := {}
	for c in foxes:
		if not TamamoLogic.is_decoy(c) or c.is_dead():
			continue
		var owner_c := fx.combatant(c.get_attr("Decoy"))
		var tell: bool = owner_c != null and fx.sees_cast_preview(owner_c) or (owner_c == null and fx.sees_cast_preview(c))
		var model := c.body.get_node_or_null("ToonBody") as ToonEffect if c.body != null else null
		if model != null and model.is_node_ready():
			var key := "tell" if tell else "plain"
			if c.get_meta("tam_look", "") != key:
				c.set_meta("tam_look", key)
				model.set_body_look(TELL_OPACITY if tell else 1.0, 0.0, Color.WHITE)
		if not tell:
			continue
		seen[c.cid] = true
		var entry = _tells.get(c.cid)
		if entry == null or not _live(entry.Fx):
			entry = {"Fx": _ride("tamamo_mirror_tell", c), "Tails": -1, "Nodes": []}
			_tells[c.cid] = entry
		var n := clampi(int(c.get_attr("Tails", N_TAILS)), 0, N_TAILS)
		if n != int(entry.Tails):
			var e: ToonEffect = entry.Fx
			if entry.Nodes.is_empty() and e.is_node_ready():
				for k in range(N_TAILS):
					entry.Nodes.append(e.find_child("TAM_Part_MirrorTell_TellTail%d" % k, true, false))
			if not entry.Nodes.is_empty():
				entry.Tails = n
				for i in range(N_TAILS):
					var node = entry.Nodes[TAIL_ORDER[i]]
					if node != null:
						(node as Node3D).visible = i < n
	for cid in _tells.keys():
		if not seen.has(cid):
			_end(_tells[cid].Fx, TELL_OUT)
			_tells.erase(cid)


func _mirror_spawned(data: Dictionary) -> void:
	var at := _ground(data.get("Position", Vector3.ZERO))
	_play("tamamo_mirror_poof", at, Vector3(1, 0, 0))


func _mirror_ended(data: Dictionary) -> void:
	var cid := int(data.get("Cid", 0))
	var c := fx.combatant(cid)
	var at := _ground(data.get("Position", c.global_position if _valid(c) else Vector3.ZERO))
	_play("tamamo_mirror_end", at, Vector3(1, 0, 0))
	fx.shake(at, 0.12, 0.12)
	var t = _tells.get(cid)
	_tells.erase(cid)
	if t != null:
		_end(t.Fx, TELL_OUT)
	if _valid(c) and c.body != null:
		var model := c.body.get_node_or_null("ToonBody") as ToonEffect
		if model != null:
			model.visible = false # the clone is gone in the poof (the body lingers for despawn)


# ----------------------------------------------------------------------- projectiles: wisps, lantern bolts, the mask

func _projectile(data: Dictionary) -> bool:
	var ability := str(data.get("AbilityId", ""))
	var style := str(data.get("Style", ""))
	var id := ""
	var kind := ""
	var scale := S
	match ability:
		"FoxfireWisp":
			if style.begins_with("WispMini"):
				id = "tamamo_wisp_mini"
				kind = "mini"
			elif style.begins_with("Wisp3"):
				id = "tamamo_wisp3"
				kind = "wisp3"
			else:
				id = "tamamo_wisp"
				kind = "wisp"
			if style.ends_with("P"):
				scale = S * 1.12
		"KitsuneBi":
			id = "tamamo_lantern_bolt"
			kind = "bolt"
		"FoxMaskCharm":
			id = "tamamo_mask"
			kind = "mask"
		_:
			return false
	var dir := _flat(data.get("Direction", Vector3(1, 0, 0)))
	var origin: Vector3 = data.get("Origin", Vector3.ZERO)
	var steer = data.get("Steer")
	var e := _single(id)
	var f := {"Fx": e, "Pos": Vector3(origin.x, FLOOR + _height(), origin.z), "Dir": dir, "Speed": float(data.get("Speed", 50.0)),
		"Range": float(data.get("Range", 40.0)), "Travelled": 0.0, "Steer": (steer as Dictionary).duplicate() if steer is Dictionary else null,
		"Kind": kind, "NextTrail": 0.0, "Scale": scale, "Pierce": style.ends_with("P")}
	# catch up to the server's clock (the spawn left a moment ago)
	var behind := clampf(Net.now() - float(data.get("StartTime", Net.now())), 0.0, 0.25)
	_advance(f, behind)
	_flights[int(data.get("Id", 0))] = f
	_pose_flight(f)
	return true


func _advance(f: Dictionary, seconds: float) -> void:
	var left := seconds
	while left > 1e-5:
		var dt := minf(left, 1.0 / 60.0)
		left -= dt
		if f.Steer != null:
			f.Dir = TamamoLogic.steer_step(f.Dir, f.Pos, f.Steer, dt)
		var step := minf(float(f.Speed) * dt, maxf(float(f.Range) - float(f.Travelled), 0.0))
		f.Pos += (f.Dir as Vector3) * step
		f.Travelled += step


func _pose_flight(f: Dictionary) -> void:
	var e = f.Fx
	if not _live(e):
		return
	var b := Basis(UP, _yaw(f.Dir))
	if f.Kind == "mask":
		e.global_transform = Transform3D(b.scaled(Vector3.ONE * float(f.Scale)), f.Pos)
	else:
		e.global_transform = Transform3D(b.scaled(Vector3(float(f.Scale) * (1.15 if f.Pierce else 1.0), float(f.Scale), float(f.Scale))), f.Pos)


func _step_flights(dt: float) -> void:
	for id in _flights.keys():
		var f: Dictionary = _flights[id]
		_advance(f, dt)
		_pose_flight(f)
		if _now() >= float(f.NextTrail):
			f.NextTrail = _now() + (TRAIL_EVERY * (0.6 if f.Pierce else 1.0))
			if f.Kind == "mask":
				_play("tamamo_mask_trail", f.Pos, f.Dir)
			elif f.Kind != "mini" or randf() < 0.5:
				_trail(f.Pos, f.Dir, 0.75 if f.Kind == "mini" else 1.0)


func _trail(at: Vector3, dir: Vector3, s := 1.0) -> void:
	if _trail_ring.is_empty():
		_play("tamamo_wisp_trail", at, dir, S * s)
		return
	var e: ToonEffect = _trail_ring[_trail_next % _trail_ring.size()]
	_trail_next += 1
	e.global_transform = Transform3D(Basis(UP, _yaw(dir)).scaled(Vector3.ONE * S * s), at)
	_rewind(e)


func _projectile_ended(data: Dictionary) -> bool:
	var id := int(data.get("Id", 0))
	var f = _flights.get(id)
	if f == null:
		return false
	_flights.erase(id)
	var e = f.Fx
	var reason := str(data.get("Reason", ""))
	var p: Vector3 = data.get("Position", f.Pos)
	var at := Vector3(p.x, FLOOR + _height(), p.z)
	if reason == "Hit":
		if _live(e):
			e.queue_free()
		match str(f.Kind):
			"mask":
				_play("tamamo_charm_hit", at, -(f.Dir as Vector3), S)
			"wisp3":
				_play("tamamo_wisp_hit_big", at, f.Dir, S)
			"bolt":
				_play("tamamo_wisp_hit", at, f.Dir, S * 1.3)
			"mini":
				_play("tamamo_wisp_hit", at, f.Dir, S * 0.7)
			_:
				_play("tamamo_wisp_hit", at, f.Dir, S)
		var target := fx.combatant(data.get("Target"))
		if _valid(target):
			fx.flash(target, VERMILION if f.Kind == "mask" else BLUE)
	elif _live(e):
		# a miss / a wall: the flame gutters out where it is (shrinks over 0.16 s), never just vanishing
		_fades.append({"Fx": e, "Start": _now(), "Len": 0.16, "Basis": e.global_transform.basis, "At": e.global_position})
	return true


func _step_fades(now: float) -> void:
	for i in range(_fades.size() - 1, -1, -1):
		var d: Dictionary = _fades[i]
		var u := (now - float(d.Start)) / float(d.Len)
		if not _live(d.Fx) or u >= 1.0:
			if _live(d.Fx):
				d.Fx.queue_free()
			_fades.remove_at(i)
			continue
		var k := maxf(1.0 - u, 0.02)
		d.Fx.global_transform = Transform3D((d.Basis as Basis).orthonormalized().scaled((d.Basis as Basis).get_scale() * k), d.At + UP * (1.0 - k) * 1.2)


# ----------------------------------------------------------------------- RMB Kitsune-bi

func _lanterns_placed(data: Dictionary) -> void:
	var list := []
	var delay := float(data.get("Delay", 0.6))
	for p in data.get("Points", []):
		var at: Vector3 = p
		var e := _play("tamamo_lantern", Vector3(at.x, FLOOR + _height(), at.z), Vector3(1, 0, 0))
		e.snap_ground = false
		e.global_position = Vector3(at.x, FLOOR + _height(), at.z)
		# blooms (frames 1-6), bobs on the loop until the server's fire (a little slack: LanternsFired cuts it)
		_until(e, delay + 0.4, LANTERN_FIRE)
		list.append(e)
	_lanterns[int(data.get("Id", 0))] = list


func _lanterns_fired(data: Dictionary) -> void:
	var id := int(data.get("Id", 0))
	var list = _lanterns.get(id)
	_lanterns.erase(id)
	if list == null:
		return
	for e in list:
		_end(e, LANTERN_FIRE)


# ----------------------------------------------------------------------- E Fox Mask Charm

func _charmed(data: Dictionary) -> void:
	var t := fx.combatant(data.get("Target"))
	if not _valid(t):
		return
	var old = _charms.get(t.cid)
	if old != null:
		_end(old.get("Coat"), COAT_OUT)
		_end(old.get("Mark"), MARK_OUT)
	var dur := float(data.get("Duration", 1.0))
	var coat := _ride("tamamo_charm_coat", t, true)
	_until(coat, maxf(dur - 0.12, 0.2), COAT_OUT)
	_charms[t.cid] = {"Coat": coat, "Until": _now() + dur, "Mark": null, "Cracked": false}


func _step_charms(now: float) -> void:
	for cid in _charms.keys():
		var e: Dictionary = _charms[cid]
		var t := fx.combatant(cid)
		if not _valid(t) or t.is_dead():
			_end(e.get("Coat"), COAT_OUT)
			_end(e.get("Mark"), MARK_OUT)
			_charms.erase(cid)
			continue
		if not e.Cracked and now >= float(e.Until):
			e.Cracked = true
			var face := _ground(t.global_position, 1.68 * S) + t.facing() * 0.17 * S * WRAP
			_play("tamamo_charm_crack", face, t.facing())
			# the weakness seal: on while CharmWeak (until, Net.now()) lasts
			var weak = t.get_attr("CharmWeak")
			if weak != null and float(weak) > Net.now():
				e.Mark = _ride("tamamo_charm_mark", t, true)
		if e.Cracked:
			var weak = t.get_attr("CharmWeak")
			if weak == null or float(weak) <= Net.now():
				_end(e.get("Mark"), MARK_OUT)
				_charms.erase(cid)


func _charm_weak_used(data: Dictionary) -> void:
	var t := fx.combatant(data.get("Target"))
	if not _valid(t):
		return
	var e = _charms.get(t.cid)
	if e != null:
		var m = e.get("Mark")
		if _live(m):
			m.queue_free()
		_charms.erase(t.cid)
	_play("tamamo_charm_mark_use", _ground(t.global_position, 1.12 * S) + t.facing() * 0.2 * S * WRAP, t.facing())


# ----------------------------------------------------------------------- SPACE Swap Step

func _swap_step(data: Dictionary) -> void:
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.1))
	var cids := [int(data.get("Caster", 0)), int(data.get("Clone", 0))]
	_play("tamamo_swap_burst", _ground(from), to - from)
	_play("tamamo_swap_burst", _ground(to), from - to)
	# the ONE impact frame on both silhouettes, as they trade places
	fx.later(maxf(startup - 1.0 / 30.0, 0.0), func():
		for cid in cids:
			var c := fx.combatant(cid)
			if _valid(c):
				_ride("tamamo_swap_impact", c, false, false))
	fx.shake(_ground(from), 0.16, 0.14)


func _dash(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "SwapStep":
		return false
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.03))
	fx.later(maxf(startup - 1.0 / 30.0, 0.0), func(): _segment("tamamo_swap_dash", from, to, SWAP_LEN))
	return true


# ----------------------------------------------------------------------- R Hundred Shrine Gates

func _gates_raised(data: Dictionary) -> void:
	var id := int(data.get("Id", 0))
	var dir := _flat(data.get("Direction", Vector3(1, 0, 0)))
	var rise := float(data.get("Rise", 0.06))
	var dur := float(data.get("Duration", 5.0))
	var width := float(data.get("Width", 7.0))
	var entry := {"Fx": [], "Points": data.get("Gates", []), "Dir": dir}
	_gates[id] = entry
	var pts: Array = entry.Points
	for i in range(pts.size()):
		var at := _ground(pts[i])
		var delay := rise * i
		var idx := i
		fx.later(delay, func():
			var e2 = _gates.get(id)
			if e2 == null:
				return
			# corridor width on the gate's span (+-Width/2 across the aim), authored at 7 studs
			var g := _play("tamamo_gate", at, dir, Vector3(S, S, S * width / 7.0))
			_until(g, maxf(dur - delay - 0.15, 0.3), GATE_OUT)
			e2.Fx.append(g)
			if idx == 0:
				fx.shake(at, 0.22, 0.2))
	fx.later(dur + 0.1, func(): _gates_ended({"Id": id}))


func _gate_passed(data: Dictionary) -> void:
	var e = _gates.get(int(data.get("Id", 0)))
	if e == null:
		return
	var i := int(data.get("Index", 0))
	var pts: Array = e.Points
	if i < 0 or i >= pts.size():
		return
	_play("tamamo_gate_pass", _ground(pts[i]), e.Dir)
	var c := fx.combatant(data.get("Caster"))
	if _valid(c):
		fx.flash(c, BLUE)


func _gates_tick(data: Dictionary) -> void:
	for cid in data.get("Hits", []):
		var t := fx.combatant(cid)
		if _valid(t):
			_ride("tamamo_gate_tick", t, true, false)
			fx.flash(t, BLUE)


func _gates_ended(data: Dictionary) -> void:
	var id := int(data.get("Id", 0))
	var e = _gates.get(id)
	_gates.erase(id)
	if e == null:
		return
	for g in e.Fx:
		_end(g, GATE_OUT)


# ----------------------------------------------------------------------- events

func handle(kind: String, data: Dictionary) -> bool:
	match kind:
		"CastStarted":
			# the 0.12 s wisp flick is a basic attack: no generic cast ring / hand glow burst on every click
			return str(data.get("AbilityId", "")) == "FoxfireWisp"
		"ProjectileSpawned":
			return _projectile(data)
		"ProjectileEnded":
			return _projectile_ended(data)
		"LanternsPlaced":
			_lanterns_placed(data)
			return true
		"LanternsFired":
			_lanterns_fired(data)
			return true
		"MirrorFoxSpawned":
			_mirror_spawned(data)
			return true
		"MirrorFoxEnded":
			_mirror_ended(data)
			return true
		"Charmed":
			_charmed(data)
			return true
		"CharmWeakUsed":
			_charm_weak_used(data)
			return true
		"SwapStep":
			_swap_step(data)
			return true
		"SwapStepped":
			return true
		"Dash":
			return _dash(data)
		"GatesRaised":
			_gates_raised(data)
			return true
		"GatePassed":
			_gate_passed(data)
			return true
		"GatesTick":
			_gates_tick(data)
			return true
		"GatesEnded":
			_gates_ended(data)
			return true
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				var e = _charms.get(target.cid)
				if e != null:
					_end(e.get("Coat"), COAT_OUT)
					_end(e.get("Mark"), MARK_OUT)
					_charms.erase(target.cid)
			return false
	return false
