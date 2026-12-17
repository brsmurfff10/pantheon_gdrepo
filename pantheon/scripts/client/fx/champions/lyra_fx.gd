class_name LyraFx
extends RefCounted
## Lyra, the Songweaver: her kit drawn with the Blender exports (res://assets/vfx/lyra_*, made by
## myth_gamedev/vfx/lyra_toon/scripts/export_pantheon.py, played by ToonEffect at 3x: the kit is built at
## 1 stud = 1/3 m). Hot magenta (dominant), electric cyan accent, white-hot cores, plum / indigo dark band.
##   Her model (lyra_model) is posed by BodyAnim (data/body_anim/lyra_model.json, written by the kit's export build:
##   ArmR / ArmL / Lyre / Body pivots); this module registers her ability actions (strum, sing, point, raise, twirl).
##   TEMPO: every Lyra wears the beat ring at her feet (visible to everyone), rewound on each beat of her clock
##   (LyraLogic: TempoStart attr + 0.8 s); an OnBeat event plays the neon burst.
##   Statuses ride the real bodies (widened WRAP): the Crescendo equaliser coat, the Discord slow coat, the Finale
##   shield, the Chorus song round allies.
## Server events: scripts/server/lyra_service.gd (OnBeat, NoteBounce, ChorusStarted / Tick / Ended, CrescendoStarted /
## Ended, FinaleBlast, WaltzSwap) + the generic ProjectileSpawned / ProjectileEnded / Damage / CastStarted / ConeStrike /
## Dash / Interrupted / CastCancelled / Death.

const USE_TOON := true
const S := 3.0 # kit units -> studs
const UP := Vector3.UP
const WRAP := 1.35
const SEND_LEN := 2.0
const WALTZ_LEN := 7.0 / 3.0
const SWAP_LEN := 4.02
const TRAIL_EVERY := 0.05
# outros (export window frames)
const TEMPO_OUT := 26.0
const AURA_OUT := 76.0
const SONG_OUT := 40.0
const CRESC_OUT := 56.0
const SLOW_OUT := 40.0
const SHIELD_OUT := 40.0
const NOTE_SCALE := 1.25
const MAGENTA := Color(1.0, 0.3, 0.8)
const CYAN := Color(0.35, 0.95, 1.0)

var fx: FxWorld
var ready := false
var FLOOR := 0.0

var _runs: Array = [] # {Fx, Until, Out}
var _riders: Array = [] # {Fx, C, Scale}
var _rings: Dictionary = {} # lyra cid -> {Fx, Beat}
var _flights: Dictionary = {} # projectile id -> {Note, Origin, Dir, Speed, Range, Start, NextTrail, Scale}
var _fades: Array = [] # {Fx, Start, Len, Basis, At}
var _heals: Array = [] # {Fx, From, Target, Start, Len, Height}
var _auras: Dictionary = {} # caster cid -> fx
var _songs: Dictionary = {} # ally cid -> {Fx, Until}
var _crescs: Dictionary = {} # target cid -> {Fx, NextTrail}
var _slows: Dictionary = {} # target cid -> fx
var _shields: Dictionary = {} # target cid -> fx
var _channels: Dictionary = {} # caster cid -> fx
var _trail_ring: Array = []
var _trail_next := 0
var _pool_check := 0.0


func init(world: FxWorld) -> void:
	fx = world
	FLOOR = Config.ARENA.FloorY
	ready = USE_TOON
	fx.on_frame(func(dt): _step(dt))
	# her cast poses (data/body_anim/lyra_model.json: StrumWind / StrumA / StrumB / StrumHard / Point / Sing / Raise /
	# ArmsOut + Twirl1 / Twirl2 on the whole figure)
	BodyAnim.register_actions({
		"NoteShot": {"fire": [[0.04, "StrumA", "expo"], [0.12, "StrumB", "out"]], "hold": 0.04, "recover": 0.2},
		"Chorus": {"fire": [[0.1, "Sing", "back"]], "hold": 0.7, "recover": 0.4},
		"Crescendo": {"fire": [[0.07, "Point", "expo"]], "hold": 0.3, "recover": 0.3},
		"Discord": {"wind": [[1.0, "StrumWind", "out"]], "fire": [[0.04, "StrumHard", "expo"]], "hold": 0.15, "recover": 0.25},
		"GrandFinale": {"wind": [[0.12, "Raise", "out"], [1.0, "Raise", "lin"]], "fire": [[0.05, "Sing+Rise", "expo"]], "hold": 0.4, "recover": 0.35},
		"Waltz": {"fire": [[0.06, "Twirl1+ArmsOut", "lin"], [0.12, "Twirl2+ArmsOut", "lin"], [0.18, "ArmsOut", "lin"]], "hold": 0.05, "recover": 0.22},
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


func _is_lyra(cid) -> bool:
	var c := fx.combatant(cid)
	return _valid(c) and c.champion_id == "Lyra"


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


## A static single (the flying notes) posed from code every frame.
func _single(id: String) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "LyrFX_%s" % id
	e.snap_ground = false
	e.free_on_finish = false
	e.speed = 0.0
	e.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * S), Vector3(0, -500, 0))
	fx.add_child(e)
	return e


func _pooled(id: String) -> ToonEffect:
	var e := ToonEffect.new()
	e.effect_id = id
	e.name = "LyrFX_%s" % id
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


func _lyras() -> Array:
	var out := []
	if fx.client == null or fx.client.world == null:
		return out
	for c in fx.client.world.combatant_list():
		if _valid(c) and c.champion_id == "Lyra":
			out.append(c)
	return out


## Loaded ahead (one per pool check) once a Lyra is about, so her first casts don't stall on the glb loads.
const WARM := ["lyra_aura", "lyra_cresc", "lyra_finale_blast", "lyra_finale_channel", "lyra_discord", "lyra_onbeat", "lyra_heal_pop",
	"lyra_shield", "lyra_slow", "lyra_song", "lyra_pulse", "lyra_note", "lyra_note_heal", "lyra_note_hit", "lyra_send", "lyra_waltz_swap",
	"lyra_waltz_dash", "lyra_knock", "lyra_discord_hit", "lyra_discord_wind"]
var _warm_next := 0


func _fill_pools(n_lyra: int) -> void:
	if n_lyra <= 0:
		return
	if _trail_ring.size() < 16:
		_trail_ring.append(_pooled("lyra_note_trail"))
	if _warm_next < WARM.size():
		var e := _pooled(WARM[_warm_next])
		_warm_next += 1
		e.queue_free.call_deferred()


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
		if not _live(r.Fx) or not _valid(r.C):
			_riders.remove_at(i)
			continue
		var e: ToonEffect = r.Fx
		e.global_transform = Transform3D(Basis(UP, _yaw(r.C.facing())).scaled(r.Scale), e.global_position)
	var lyras := _lyras()
	_step_tempo(lyras)
	_step_flights()
	_step_heals(now)
	_step_fades(now)
	_step_crescendo(now)
	for cid in _songs.keys():
		if now >= float(_songs[cid].Until):
			_end(_songs[cid].Fx, SONG_OUT)
			_songs.erase(cid)
	if now >= _pool_check:
		_pool_check = now + (0.5 if _warm_next >= WARM.size() else 0.1)
		_fill_pools(lyras.size())


# ----------------------------------------------------------------------- passive Tempo: the beat ring

func _step_tempo(lyras: Array) -> void:
	var t := Net.now()
	var seen := {}
	for c in lyras:
		seen[c.cid] = true
		var entry = _rings.get(c.cid)
		var alive: bool = not c.is_dead() and c.get_attr("TempoStart") != null
		if not alive:
			if entry != null:
				_end(entry.Fx, TEMPO_OUT)
				_rings.erase(c.cid)
			continue
		if entry == null or not _live(entry.Fx):
			var e := _ride("lyra_tempo", c)
			entry = {"Fx": e, "Beat": -999999}
			_rings[c.cid] = entry
		var beat := LyraLogic.beat_index(c, t)
		if beat != int(entry.Beat):
			entry.Beat = beat
			var e: ToonEffect = entry.Fx
			e._fired.clear()
			e.looping = true
			# the clip's beat is frame 1: start it as far in as we are past the beat
			e.start_frame = 1.0 + clampf(fposmod(t - LyraLogic.start_of(c), LyraLogic.period()), 0.0, 0.2) * 30.0
	for cid in _rings.keys():
		if not seen.has(cid):
			_end(_rings[cid].Fx, TEMPO_OUT)
			_rings.erase(cid)


func _on_beat(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	if not _valid(c):
		return
	var e := _ride("lyra_onbeat", c, false, false)
	e.global_position = _ground(c.global_position)


# ----------------------------------------------------------------------- LMB Note Shot

func _projectile(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "NoteShot":
		return false
	var dir := _flat(data.get("Direction", Vector3(1, 0, 0)))
	var note := _single("lyra_note")
	var origin: Vector3 = data.get("Origin", Vector3.ZERO)
	var big := str(data.get("Style", "")) == "OnBeat"
	_flights[int(data.get("Id", 0))] = {"Note": note, "Origin": _ground(origin, Config.COMBAT.ProjectileHeight), "Dir": dir,
		"Speed": float(data.get("Speed", 46.0)), "Range": float(data.get("Range", 34.0)), "Start": float(data.get("StartTime", Net.now())),
		"NextTrail": 0.0, "Scale": S * NOTE_SCALE * (1.18 if big else 1.0), "T0": _now()}
	_step_flights()
	return true


func _note_basis(dir: Vector3, scale: float, t: float) -> Basis:
	return (Basis(UP, _yaw(dir)) * Basis(Vector3(1, 0, 0), 0.28 * sin(t * 9.0))).scaled(Vector3.ONE * scale)


func _step_flights() -> void:
	var now := Net.now()
	for id in _flights.keys():
		var f: Dictionary = _flights[id]
		var travelled := clampf((now - float(f.Start)) * float(f.Speed), 0.0, float(f.Range))
		var head: Vector3 = f.Origin + (f.Dir as Vector3) * travelled
		f.Head = head
		if _live(f.Note):
			# the glyph's base sits 1 kit unit under the piece origin's lift (export lift 1.0)
			f.Note.global_transform = Transform3D(_note_basis(f.Dir, f.Scale, _now() - float(f.T0)), head - UP * float(f.Scale))
		if _now() >= float(f.NextTrail):
			f.NextTrail = _now() + TRAIL_EVERY
			_trail(head, f.Dir)


func _trail(at: Vector3, dir: Vector3) -> void:
	if _trail_ring.is_empty():
		_play("lyra_note_trail", Vector3(at.x, FLOOR, at.z), dir)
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
	_flights.erase(id)
	var note = f.Note
	if not _live(note):
		return true
	if str(data.get("Reason", "")) == "Hit":
		note.queue_free()
	else:
		# a miss: nothing happens -- the note just fades away where it is (shrinks over 0.18 s)
		_fades.append({"Fx": note, "Start": _now(), "Len": 0.18, "Basis": note.global_transform.basis, "At": note.global_position})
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
		d.Fx.global_transform = Transform3D((d.Basis as Basis).orthonormalized().scaled((d.Basis as Basis).get_scale() * k), d.At + UP * (1.0 - k) * 2.0)


func _note_bounce(data: Dictionary) -> void:
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var from: Vector3 = _ground(data.get("From", target.global_position), Config.COMBAT.ProjectileHeight)
	var note := _single("lyra_note_heal")
	_heals.append({"Fx": note, "From": from, "Target": target, "Start": _now(), "Len": maxf(float(data.get("FlightTime", 0.25)), 0.08),
		"Height": 2.4, "Scale": S * NOTE_SCALE * (1.15 if data.get("OnBeat", false) else 1.0), "Last": from})
	_step_heals(_now())


func _step_heals(now: float) -> void:
	for i in range(_heals.size() - 1, -1, -1):
		var h: Dictionary = _heals[i]
		var u := (now - float(h.Start)) / float(h.Len)
		var tgt = h.Target
		var e = h.Fx
		if u >= 1.0 or not _valid(tgt) or not _live(e):
			if _live(e):
				e.queue_free()
			if _valid(tgt) and u >= 1.0:
				var p := _ride("lyra_heal_pop", tgt, true, false)
				p.global_position = _ground(tgt.global_position)
				fx.flash(tgt, CYAN)
			_heals.remove_at(i)
			continue
		var to: Vector3 = _ground(tgt.global_position, 3.3)
		var p0: Vector3 = (h.From as Vector3).lerp(to, u) + UP * float(h.Height) * 4.0 * u * (1.0 - u)
		var dir: Vector3 = p0 - (h.Last as Vector3)
		h.Last = p0
		e.global_transform = Transform3D(_note_basis(dir if dir.length() > 0.01 else to - h.From, h.Scale, now - float(h.Start)), p0 - UP * float(h.Scale))


func _damage(data: Dictionary) -> void:
	var ability := str(data.get("AbilityId", ""))
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var source := fx.combatant(data.get("Source"))
	var from := _flat((source.global_position if _valid(source) else target.global_position - target.facing()) - target.global_position)
	if ability == "NoteShot":
		_play("lyra_note_hit", _ground(target.global_position) + from * 0.7, -from, Vector3.ONE * S * 0.9)
		fx.flash(target, MAGENTA)


# ----------------------------------------------------------------------- RMB Chorus

func _chorus_started(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	if not _valid(c):
		return
	var old = _auras.get(c.cid)
	if _live(old):
		_end(old, AURA_OUT)
	var e := _ride("lyra_aura", c)
	_until(e, maxf(float(data.get("Duration", 3.0)) - 0.1, 0.2), AURA_OUT)
	_auras[c.cid] = e


func _chorus_tick(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	var at: Vector3 = data.get("Position", c.global_position if _valid(c) else Vector3.ZERO)
	_play("lyra_pulse", _ground(at), Vector3(1, 0, 0))
	for cid in data.get("Healed", []):
		var a := fx.combatant(cid)
		if not _valid(a):
			continue
		var pop := _ride("lyra_heal_pop", a, true, false, 0.7)
		pop.global_position = _ground(a.global_position)
		if _valid(c) and a == c:
			continue
		var s = _songs.get(a.cid)
		if s == null or not _live(s.Fx):
			s = {"Fx": _ride("lyra_song", a, true), "Until": 0.0}
			_songs[a.cid] = s
		s.Until = _now() + 0.7


func _chorus_ended(data: Dictionary) -> void:
	var cid := int(data.get("Caster", 0))
	var e = _auras.get(cid)
	_auras.erase(cid)
	_end(e, AURA_OUT)


# ----------------------------------------------------------------------- Q Crescendo

func _crescendo(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	var target := fx.combatant(data.get("Target"))
	if not _valid(target):
		return
	var delay := 0.0
	if _valid(c) and c != target:
		var hand := BodyAnim.anchor_point(c, "Hand")
		_segment("lyra_send", hand, target.global_position, SEND_LEN)
		delay = 0.2
	var tcid := target.cid
	var dur := float(data.get("Duration", 3.0))
	fx.later(delay, func():
		var t := fx.combatant(tcid)
		if not _valid(t):
			return
		var old = _crescs.get(tcid)
		if old != null:
			_end(old.Fx, CRESC_OUT)
		var e := _ride("lyra_cresc", t, true)
		_until(e, maxf(dur - delay - 0.1, 0.2), CRESC_OUT)
		_crescs[tcid] = {"Fx": e, "NextTrail": 0.0, "Until": _now() + dur - delay, "Last": t.global_position}
		var p := _ride("lyra_onbeat", t, false, false, 0.65)
		p.global_position = _ground(t.global_position))


## The speed read: while the coat is on and the ally is moving fast, beat-trail sparkles stream off them.
func _step_crescendo(now: float) -> void:
	for cid in _crescs.keys():
		var e: Dictionary = _crescs[cid]
		var t := fx.combatant(cid)
		if not _valid(t) or now >= float(e.Until) or not _live(e.Fx):
			_crescs.erase(cid)
			continue
		var moved: Vector3 = Geo.flat(t.global_position - (e.Last as Vector3))
		e.Last = t.global_position
		if now >= float(e.NextTrail) and moved.length() > 0.12:
			e.NextTrail = now + 0.08
			_trail(_ground(t.global_position, 2.2) - moved.normalized() * 1.2, moved)


func _crescendo_ended(data: Dictionary) -> void:
	var cid := int(data.get("Target", 0))
	var e = _crescs.get(cid)
	_crescs.erase(cid)
	if e != null:
		_end(e.Fx, CRESC_OUT)


# ----------------------------------------------------------------------- E Discord

func _cone(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "Discord":
		return false
	var origin: Vector3 = data.get("Origin", Vector3.ZERO)
	var dir := _flat(data.get("Direction", Vector3(1, 0, 0)))
	var r := float(data.get("Range", 10.0)) / 10.0
	_play("lyra_discord", _ground(origin), dir, Vector3(S * r, S, S * r))
	fx.shake(_ground(origin) + dir * 5.0, 0.18, 0.15)
	var slow := float(Defs.ability("Discord").get("Discord", {}).get("Duration", 1.5))
	for cid in data.get("Hits", []):
		var t := fx.combatant(cid)
		if not _valid(t):
			continue
		_ride("lyra_discord_hit", t, true, false)
		var old = _slows.get(t.cid)
		if _live(old):
			_end(old, SLOW_OUT)
		var e := _ride("lyra_slow", t, true)
		_until(e, maxf(slow - 0.3, 0.2), SLOW_OUT)
		_slows[t.cid] = e
	return true


# ----------------------------------------------------------------------- R Grand Finale

func _cast_started(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	if not _valid(c):
		return
	match str(data.get("AbilityId", "")):
		"GrandFinale":
			var old = _channels.get(c.cid)
			if _live(old):
				old.queue_free()
			var e := _play("lyra_finale_channel", _ground(c.global_position), c.facing())
			e.follow = c
			e.speed = 45.0 / 30.0 / maxf(float(data.get("Duration", 1.5)), 0.2)
			_channels[c.cid] = e
		"Discord":
			_play("lyra_discord_wind", _ground(BodyAnim.anchor_point(c, "Tip")), c.facing())


func _channel_broken(data: Dictionary) -> void:
	var cid := int(data.get("Target", 0))
	var e = _channels.get(cid)
	_channels.erase(cid)
	if _live(e):
		# the spotlights snap away: play out the flare tail fast
		e.speed = 2.5
		e.start_frame = maxf(e.current_frame(), 50.0)


func _finale(data: Dictionary) -> void:
	var c := fx.combatant(data.get("Caster"))
	var at := _ground(data.get("Position", c.global_position if _valid(c) else Vector3.ZERO))
	if _valid(c):
		var e = _channels.get(c.cid)
		_channels.erase(c.cid)
		if _live(e):
			e.speed = 1.0
			e.start_frame = maxf(e.current_frame(), 46.0)
	var r := float(data.get("Radius", 15.0)) / 15.0
	_play("lyra_finale_blast", at, Vector3(1, 0, 0), Vector3(S * r, S, S * r))
	fx.shake(at, 0.45, 0.35)
	var fin: Dictionary = Defs.ability("GrandFinale").get("Finale", {})
	for cid in data.get("Healed", []):
		var a := fx.combatant(cid)
		if _valid(a):
			var p := _ride("lyra_heal_pop", a, true, false)
			p.global_position = _ground(a.global_position)
	for cid in data.get("Shielded", []):
		var a := fx.combatant(cid)
		if not _valid(a):
			continue
		var old = _shields.get(a.cid)
		if _live(old):
			_end(old, SHIELD_OUT)
		var e := _ride("lyra_shield", a, true)
		_until(e, maxf(float(fin.get("ShieldDuration", 4.0)) - 0.4, 0.3), SHIELD_OUT)
		_shields[a.cid] = e
	for cid in data.get("Knocked", []):
		var t := fx.combatant(cid)
		if _valid(t):
			var away := _flat(t.global_position - at)
			fx.later(clampf(Geo.flat(t.global_position - at).length() / 40.0, 0.0, 0.3), func():
				if _valid(t):
					_play("lyra_knock", _ground(t.global_position), away)
					fx.flash(t, MAGENTA))


# ----------------------------------------------------------------------- SPACE Waltz

func _waltz_swap(data: Dictionary) -> void:
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.18))
	# the piece's swap is its 2nd frame: start it so the exchange lands with the server's teleport
	fx.later(maxf(startup - 1.0 / 30.0, 0.0), func(): _segment("lyra_waltz_swap", from, to, SWAP_LEN))


func _dash(data: Dictionary) -> bool:
	if str(data.get("AbilityId", "")) != "Waltz":
		return false
	var from: Vector3 = data.get("From", Vector3.ZERO)
	var to: Vector3 = data.get("To", from)
	var startup := float(data.get("Startup", 0.05))
	fx.later(maxf(startup - 1.0 / 30.0, 0.0), func(): _segment("lyra_waltz_dash", from, to, WALTZ_LEN))
	return true


# ----------------------------------------------------------------------- events

func handle(kind: String, data: Dictionary) -> bool:
	match kind:
		"CastStarted":
			if _is_lyra(data.get("Caster")):
				_cast_started(data)
			return false
		"OnBeat":
			_on_beat(data)
			return true
		"ProjectileSpawned":
			return _projectile(data)
		"ProjectileEnded":
			return _projectile_ended(data)
		"Damage":
			_damage(data)
			return false
		"NoteBounce":
			_note_bounce(data)
			return true
		"ChorusStarted":
			_chorus_started(data)
			return true
		"ChorusTick":
			_chorus_tick(data)
			return true
		"ChorusEnded":
			_chorus_ended(data)
			return true
		"CrescendoStarted":
			_crescendo(data)
			return true
		"CrescendoEnded":
			_crescendo_ended(data)
			return true
		"ConeStrike":
			return _cone(data)
		"FinaleBlast":
			_finale(data)
			return true
		"WaltzSwap":
			_waltz_swap(data)
			return true
		"WaltzSwapped":
			return true
		"Dash":
			return _dash(data)
		"Interrupted", "CastCancelled":
			if _channels.has(int(data.get("Target", 0))):
				_channel_broken(data)
			return false
		"Death":
			var target := fx.combatant(data.get("Target"))
			if target != null:
				for dict in [_slows, _shields]:
					var e = dict.get(target.cid)
					dict.erase(target.cid)
					_end(e, 30.0)
				var cr = _crescs.get(target.cid)
				_crescs.erase(target.cid)
				if cr != null:
					_end(cr.Fx, CRESC_OUT)
				var s = _songs.get(target.cid)
				_songs.erase(target.cid)
				if s != null:
					_end(s.Fx, SONG_OUT)
				_chorus_ended({"Caster": target.cid})
				if _channels.has(target.cid):
					_channel_broken({"Target": target.cid})
			return false
	return false
