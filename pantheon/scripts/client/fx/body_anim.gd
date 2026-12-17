class_name BodyAnim
extends Node
## Cast / attack body animation for the Blender toon bodies (Combatant._toon_body): every ability press shows a
## body action -- anticipation -> strike -> follow-through -> recover -- timed to the ability's CastTime and the
## combo step, plus a dash lean and a hit flinch.
##
## How it works
##   Each body is exported with separate PIVOTED parts (Blender empties at the shoulders / chest, the held weapon
##   inside the arm's group), e.g. RST_Bront_ArmR, RST_Bront_ArmL. The POSES are authored in Blender
##   (myth_gamedev/vfx/roster_models_toon/scripts/build.py POSES; the Ostra / Ariadne / Plutus kits' own keyed arm
##   animation is sampled frame by frame as CLIPS) and exported to res://data/body_anim/<model>.json:
##     parts    role -> glTF node name          (Body = the whole figure, pivoting at the feet; ArmR, ArmL, Hold..)
##     anchors  name -> [role, [x, y, z]]       (a point riding a part: Hand, HandL, Tip -- model units, glTF)
##     poses    name -> {role: [qx, qy, qz, qw] (+ tx, ty, tz (+ s))}  a rotation pre-multiplied onto the part's
##              rest, a shift in its parent's frame, a uniform scale (0: a thrown weapon gone, regrowing on recover)
##     clips    name -> {fps, start, absolute, tracks: {role: [[qx, qy, qz, qw], ...one per frame]}}
##   This node (a child "BodyAnim" of the ToonBody) blends between those poses on a key list every frame, after
##   the ToonEffect has stepped its idle clip. Idle bodies cost nothing (no keys, no writes). Gameplay, hitboxes
##   and the materials (stone, gold, fades, Phased) are untouched: only the part nodes' transforms move.
##
## Driving it
##   effects.gd calls BodyAnim.on_event(kind, data) for every server event, before the champion modules:
##     CastStarted   -> the ability's "wind" keys, stretched over the cast's Duration (its CastTime)
##     AbilityFired  -> the "fire" keys (strike, follow-through) then a recover blend to rest (ComboStep picks
##                      "<AbilityId>#<step>" first)
##     CounterStarted / Countered / ChannelStarted / ToggleStarted / LeapLanded / BeamEnded / Damage (flinch) ...
##   ACTIONS below maps every ability to its keys. Other code can play its own:
##     BodyAnim.of(c).play_keys([[0.06, "ChopUp", "out"], [0.2, "ChopDown", "back"]], 0.1, 0.2)
##     BodyAnim.register_actions({"SkadiThing": {...}})      (new champions: add data/body_anim/<model>.json too)
##
## Anchors for other FX (attach to the hand during a swing):
##   BodyAnim.anchor(c, "Hand")        -> a Node3D riding the hand / weapon (or null: no rig), follows every pose
##   BodyAnim.anchor_point(c, "Tip")   -> its world position (falls back to the hand height in front of the body)
##   Names: "Hand" (main hand / grip), "HandL", "Tip" (weapon tip, muzzle, orb), "Chest". The node inherits the
##   body's 3x scale; read global_position / global_transform rather than parenting scaled effects to it.
##
## Model frame (glTF, inside the ToonBody): +X forward, +Y up, +Z his right. Blender (x fwd, y left, z up) -> glTF
## (x, z, -y).

const DATA_DIR := "res://data/body_anim/"
const RECOVER := 0.2 # default blend back to rest after an action
const FLINCH_TIME := 0.22
const FLINCH_DEG := 9.0

## Champions whose kit module poses their own body (OrenFx, KhepriFx): BodyAnim stays off them.
const SKIP_CHAMPIONS := ["Oren", "Khepri"]

static var _rigs: Dictionary = {} # model id -> parsed rig (or {} when the model has none)
static var _by_cid: Dictionary = {} # cid -> BodyAnim
static var _extra_actions: Dictionary = {}
## Profiling (tests/body_anim_vsai): microseconds spent in every BodyAnim._process, and the worst single frame's share.
static var cost_usec := 0
## Tests: BODYANIM_OFF=1 in the environment turns every animator off (A/B perf runs).
static var disabled := OS.has_environment("BODYANIM_OFF")

var combatant: Combatant
var model: Node3D
var model_id := ""
var rig: Dictionary = {}
var _nodes: Dictionary = {} # role -> Node3D
var _rest: Dictionary = {} # role -> [Quaternion, Vector3, scale Vector3]
var _resolved := false
var _anchors: Dictionary = {} # name -> Node3D

# the action in progress: keys [[t, pose, ease]], t seconds from _t0; after the last key: hold, then recover
var _keys: Array = []
var _t0 := 0.0
var _hold := 0.0
var _recover := RECOVER
var _action := ""
var _active := false
var _cur: Dictionary = {} # role -> [Quaternion, Vector3, scale]: the pose last written
var _wrote := false
var _flinch_t0 := -10.0
var _flinch_axis := Vector3(0, 0, 1)
var _flinch_amp := 0.0


# ======================================================================= public API

## The animator on a combatant's toon body, or null.
static func of(c) -> BodyAnim:
	if c == null or not is_instance_valid(c):
		return null
	var ba = _by_cid.get(c.cid)
	if ba != null and is_instance_valid(ba):
		return ba
	if c.body == null:
		return null
	return c.body.get_node_or_null("ToonBody/BodyAnim") as BodyAnim


## Whether BodyAnim drives this combatant's arms (so a kit module should not pose them itself).
static func drives(c) -> bool:
	var ba := of(c)
	return ba != null and ba._resolve() and not ba.rig.is_empty()


## A Node3D riding a named point of the body (Hand, HandL, Tip, Chest), following every pose; null without a rig.
static func anchor(c, which := "Hand") -> Node3D:
	var ba := of(c)
	if ba == null or not ba._resolve():
		return null
	return ba._anchor_node(which)


## World position of a named body point; without a rig: hand height in front of the body.
static func anchor_point(c, which := "Hand") -> Vector3:
	var a := anchor(c, which)
	if a != null:
		return a.global_position
	if c == null or not is_instance_valid(c):
		return Vector3.ZERO
	var f: Vector3 = c.facing()
	return c.global_position + f * 1.6 + Vector3(0, 0.6 if which != "Chest" else 1.0, 0)


## More ability actions (a new champion's kit): {AbilityId or "AbilityId#step": spec} -- see ACTIONS.
static func register_actions(actions: Dictionary) -> void:
	for k in actions:
		_extra_actions[k] = actions[k]


## Plays a key list now: [[t seconds, pose, ease], ...] from the current pose; holds the last key `hold` s,
## then blends back to rest over `recover` s. pose: a pose name ("ChopUp", "ChopUp+LeanF"), a pose Dictionary
## or "Rest". ease: lin | in | out | expo | back | smooth (default out).
func play_keys(keys: Array, hold := 0.0, recover := RECOVER, action := "") -> void:
	if not _resolve() or rig.is_empty():
		return
	var list: Array = [[0.0, _cur.duplicate(), "lin"]]
	for k in keys:
		list.append([float(k[0]), _pose(k[1]), k[2] if k.size() > 2 else "out"])
	_keys = list
	_t0 = Sched.clock()
	_hold = hold
	_recover = recover
	_action = action
	_active = true


## Holds a pose for `seconds` (reaching it in `reach` s), then recovers.
func hold_pose(pose, seconds: float, reach := 0.08, recover := RECOVER) -> void:
	play_keys([[reach, pose, "out"]], seconds, recover)


## Extends the current action's hold (sustained casts: a held beam re-pressed every 0.25 s).
func sustain(action: String, seconds: float) -> bool:
	if not _active or _action != action or _keys.is_empty():
		return false
	var end_t: float = float(_keys[_keys.size() - 1][0])
	_hold = maxf(_hold, Sched.clock() - _t0 - end_t + seconds)
	return true


## Back to rest quickly (cast cancelled, interrupted, stunned).
func stop(recover := 0.15) -> void:
	if not _active:
		return
	_keys = [[0.0, _cur.duplicate(), "lin"]]
	_t0 = Sched.clock()
	_hold = 0.0
	_recover = recover
	_action = ""


## A hit flinch: the whole figure tips away from `from_dir` (world, flat) and springs back.
func flinch(from_dir := Vector3.ZERO, strength := 1.0) -> void:
	if not _resolve() or not _nodes.has("Body"):
		return
	var axis := Vector3(0, 0, 1) # tip back (about his right axis)
	if from_dir.length() > 0.01 and model != null:
		var local: Vector3 = model.global_transform.basis.inverse() * from_dir
		local.y = 0.0
		if local.length() > 0.001:
			# lean away from the blow: rotate about up x hit-direction
			axis = Vector3.UP.cross(local.normalized()).normalized()
	_flinch_axis = axis
	_flinch_amp = deg_to_rad(FLINCH_DEG) * strength
	_flinch_t0 = Sched.clock()


## The ability's spec: "<AbilityId>#<step>" first, then the ability.
static func action_spec(ability_id: String, step := 0) -> Dictionary:
	for key in ([ability_id + "#" + str(step)] if step > 0 else []) + [ability_id]:
		if _extra_actions.has(key):
			return _extra_actions[key]
		if ACTIONS.has(key):
			return ACTIONS[key]
	return {}


# ======================================================================= the event router (effects.gd)

static func on_event(kind: String, data: Dictionary) -> void:
	match kind:
		"CastStarted":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._wind(str(data.get("AbilityId", "")), int(data.get("ComboStep", 0)), float(data.get("Duration", 0.0)))
		"AbilityFired":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._fire(str(data.get("AbilityId", "")), int(data.get("ComboStep", 0)), data)
		"CounterStarted":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._event_action(str(data.get("AbilityId", "")), "counter", float(data.get("Duration", 1.0)))
		"Countered":
			var ba := _of_cid(data.get("Target"))
			if ba:
				ba._event_action(str(data.get("AbilityId", "")), "countered", 0.0)
		"CounterEnded", "ToggleEnded", "BeamEnded":
			var ba := _of_cid(data.get("Caster"))
			if ba and (kind != "ToggleEnded" or str(data.get("Reason", "")) != "Used"):
				ba.stop(0.18)
		"ChannelStarted":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._channel(str(data.get("AbilityId", "")), int(data.get("Count", 1)), float(data.get("Interval", 0.25)))
		"ToggleStarted":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._event_action(str(data.get("AbilityId", "")), "toggle", float(data.get("Duration", 3.0)))
		"LeapLanded", "BurrowSurfaced":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._event_action(str(data.get("AbilityId", "")), "land", 0.0)
		"ReelPulled":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._event_action(str(data.get("AbilityId", "")), "yank", 0.0)
		"StatueStarted":
			var ba := _of_cid(data.get("Caster"))
			if ba:
				ba._event_action(str(data.get("AbilityId", "")), "statue", float(data.get("Duration", 2.0)))
		"CastCancelled", "Interrupted":
			var ba := _of_cid(data.get("Target"))
			if ba:
				ba.stop(0.12)
		"Damage":
			if float(data.get("Amount", 0.0)) > 0.0 or float(data.get("Absorbed", 0.0)) > 0.0:
				var ba := _of_cid(data.get("Target"))
				if ba:
					var from := Vector3.ZERO
					var src := _of_cid(data.get("Source"))
					if src and src.combatant and ba.combatant:
						from = ba.combatant.global_position - src.combatant.global_position
					ba.flinch(from, clampf(float(data.get("Amount", 0.0)) / 14.0, 0.45, 1.3))


static func _of_cid(cid) -> BodyAnim:
	if cid == null:
		return null
	var ba = _by_cid.get(int(cid))
	if ba == null or not is_instance_valid(ba) or not ba._resolve() or ba.rig.is_empty():
		return null
	return ba


# ======================================================================= ability actions

func _wind(ability_id: String, step: int, duration: float) -> void:
	if OS.has_environment("BODYANIM_DEBUG"):
		print("BODYANIM wind ", ability_id, " ", step, " ", duration, " t=", Sched.clock())
	var spec := action_spec(ability_id, step)
	var wind = spec.get("wind")
	if wind == null:
		return
	var keys := _expand(wind, maxf(duration, 0.06), true)
	play_keys(keys, maxf(duration * 0.5, 0.15) + 0.25, RECOVER, ability_id + "@wind")


func _fire(ability_id: String, step: int, data: Dictionary) -> void:
	if OS.has_environment("BODYANIM_DEBUG"):
		print("BODYANIM fire ", ability_id, " ", step, " t=", Sched.clock())
	var spec := action_spec(ability_id, step)
	var fire = spec.get("fire")
	if fire == null:
		return
	if spec.get("sustain", 0.0) > 0.0 and sustain(ability_id, float(spec.sustain)):
		return
	var hold := float(spec.get("hold", 0.0))
	var def := Defs.ability(ability_id)
	if str(spec.get("hold_for", "")) == "dash" and def.has("Dash"):
		var d: Dictionary = def.Dash
		hold = maxf(hold, float(d.get("Startup", 0.0)) + float(d.get("Duration", 0.0)) + float(d.get("Recovery", 0.0)) - _keys_end(fire))
	play_keys(_expand(fire, 1.0, false), hold, float(spec.get("recover", RECOVER)), ability_id)


func _event_action(ability_id: String, which: String, duration: float) -> void:
	var spec := action_spec(ability_id)
	var keys = spec.get(which)
	if keys == null:
		return
	var hold := maxf(duration - _keys_end(keys), 0.0) if duration > 0.0 else float(spec.get(which + "_hold", 0.0))
	play_keys(_expand(keys, 1.0, false), hold, float(spec.get("recover", RECOVER)), ability_id + "@" + which)


## A channel of `count` shots `interval` apart: the "shot" keys repeated per shot after the "fire" keys.
func _channel(ability_id: String, count: int, interval: float) -> void:
	var spec := action_spec(ability_id)
	var shot = spec.get("shot")
	if shot == null:
		return
	var keys: Array = []
	var base: Array = _expand(shot, 1.0, false)
	for i in count:
		for k in base:
			keys.append([float(k[0]) + i * interval, k[1], k[2]])
	play_keys(keys, 0.05, float(spec.get("recover", RECOVER)), ability_id + "@channel")


## A spec's key list (or a clip window) as [[t, pose, ease]]; `fit` stretches it over `span` seconds.
func _expand(src, span: float, fit: bool) -> Array:
	if src is Dictionary and src.has("clip"):
		return _clip_keys(src, span if fit else 0.0)
	var out: Array = []
	for k in src:
		out.append([float(k[0]) * (span if fit else 1.0), k[1], k[2] if k.size() > 2 else "out"])
	return out


static func _keys_end(src) -> float:
	if src is Dictionary:
		var fr: Array = src.get("frames", [1, 2])
		return (float(fr[1]) - float(fr[0])) / 30.0 / float(src.get("speed", 1.0))
	return float(src[src.size() - 1][0]) if src is Array and not src.is_empty() else 0.0


## A window of a clip sampled from Blender: one key per authored frame (linear between them -- the Blender
## easing is in the samples). span > 0: stretched to last that long.
func _clip_keys(src: Dictionary, span: float) -> Array:
	var clip: Dictionary = rig.get("clips", {}).get(str(src.clip), {})
	if clip.is_empty():
		return []
	var fr: Array = src.get("frames", [1, 2])
	var f0 := int(fr[0])
	var f1 := int(fr[1])
	var fps := float(clip.get("fps", 30.0)) * float(src.get("speed", 1.0))
	var scale := span / maxf(float(f1 - f0) / fps, 0.001) if span > 0.0 else 1.0
	var out: Array = []
	var step := int(src.get("step", 1))
	var f := f0 + step
	while f <= f1:
		out.append([float(f - f0) / fps * scale, _clip_pose(clip, f), "lin"])
		f += step
	if out.is_empty() or int(out[out.size() - 1][0] * fps / scale) + f0 != f1:
		out.append([float(f1 - f0) / fps * scale, _clip_pose(clip, f1), "lin"])
	return out


func _clip_pose(clip: Dictionary, frame: int) -> Dictionary:
	var pose := {}
	var start := int(clip.get("start", 1))
	var tracks: Dictionary = clip.get("tracks", {})
	for role in tracks:
		if not _rest.has(role):
			continue
		var arr: Array = tracks[role]
		var v: Array = arr[clampi(frame - start, 0, arr.size() - 1)]
		var q := Quaternion(float(v[0]), float(v[1]), float(v[2]), float(v[3])).normalized()
		if clip.get("absolute", false):
			q = q * (_rest[role][0] as Quaternion).inverse()
		pose[role] = [q, Vector3.ZERO, 1.0]
	return pose


# ======================================================================= poses

## A pose by name ("A", "A+B" composes), a Dictionary as given, "Rest" = identity.
func _pose(p) -> Dictionary:
	if p is Dictionary:
		return p
	var name := str(p)
	if name == "" or name == "Rest":
		return {}
	var out := {}
	for part in name.split("+"):
		var one: Dictionary = rig.get("poses", {}).get(part, {})
		if one.is_empty():
			one = _generic(part)
		for role in one:
			if out.has(role):
				out[role] = [(one[role][0] as Quaternion) * (out[role][0] as Quaternion), (out[role][1] as Vector3) + (one[role][1] as Vector3),
						float(out[role][2]) * float(one[role][2])]
			else:
				out[role] = one[role]
	return out


## Whole-figure poses any rig has (Body pivots at the feet; glTF: +X forward, +Z right).
static func _generic(name: String) -> Dictionary:
	var fwd := Vector3(0, 0, -1) # a positive turn about -Z tips the head (+Y) forward (+X)
	match name:
		"LeanF":
			return {"Body": [Quaternion(fwd, deg_to_rad(12.0)), Vector3.ZERO, 1.0]}
		"LeanF2":
			return {"Body": [Quaternion(fwd, deg_to_rad(22.0)), Vector3(0, -0.03, 0), 1.0]}
		"LeanB":
			return {"Body": [Quaternion(fwd, deg_to_rad(-9.0)), Vector3.ZERO, 1.0]}
		"Crouch":
			return {"Body": [Quaternion(fwd, deg_to_rad(9.0)), Vector3(0, -0.07, 0), 1.0]}
		"Rise":
			return {"Body": [Quaternion.IDENTITY, Vector3(0, 0.05, 0), 1.0]}
		"TwistR": # chest turned toward his right
			return {"Body": [Quaternion(Vector3.UP, deg_to_rad(-22.0)), Vector3.ZERO, 1.0]}
		"TwistL":
			return {"Body": [Quaternion(Vector3.UP, deg_to_rad(22.0)), Vector3.ZERO, 1.0]}
		"TwistR2":
			return {"Body": [Quaternion(Vector3.UP, deg_to_rad(-38.0)), Vector3.ZERO, 1.0]}
		"TwistL2":
			return {"Body": [Quaternion(Vector3.UP, deg_to_rad(38.0)), Vector3.ZERO, 1.0]}
		"Step":
			return {"Body": [Quaternion.IDENTITY, Vector3(0.08, 0, 0), 1.0]}
		"StepB":
			return {"Body": [Quaternion.IDENTITY, Vector3(-0.06, 0, 0), 1.0]}
	return {}


static func _lerp_pose(a: Dictionary, b: Dictionary, u: float) -> Dictionary:
	var out := {}
	for role in a:
		var pb = b.get(role)
		var qa: Quaternion = a[role][0]
		var ta: Vector3 = a[role][1]
		var sa: float = a[role][2]
		if pb == null:
			out[role] = [qa.slerp(Quaternion.IDENTITY, u), ta.lerp(Vector3.ZERO, u), lerpf(sa, 1.0, u)]
		else:
			out[role] = [qa.slerp(pb[0], u), ta.lerp(pb[1], u), lerpf(sa, float(pb[2]), u)]
	for role in b:
		if not a.has(role):
			out[role] = [Quaternion.IDENTITY.slerp(b[role][0], u), Vector3.ZERO.lerp(b[role][1], u), lerpf(1.0, float(b[role][2]), u)]
	return out


static func ease_by(e: String, u: float) -> float:
	u = clampf(u, 0.0, 1.0)
	match e:
		"lin":
			return u
		"in":
			return u * u
		"expo":
			return 1.0 if u >= 1.0 else 1.0 - pow(2.0, -10.0 * u)
		"back":
			var v := u - 1.0
			return 1.0 + 2.70158 * v * v * v + 1.70158 * v * v
		"smooth":
			return u * u * (3.0 - 2.0 * u)
	return 1.0 - pow(1.0 - u, 3.0) # out


# ======================================================================= the frame

func _ready() -> void:
	process_priority = 50 # after the ToonEffect body has stepped its idle clip


func _exit_tree() -> void:
	if combatant != null and _by_cid.get(combatant.cid) == self:
		_by_cid.erase(combatant.cid)


func _resolve() -> bool:
	if _resolved:
		return true
	model = get_parent() as Node3D
	if model == null or model.get_child_count() < 2: # the glb is instanced in ToonEffect._ready
		return false
	var n: Node = model
	while n != null and not (n is Combatant):
		n = n.get_parent()
	combatant = n as Combatant
	if combatant == null:
		return false
	_resolved = true
	if SKIP_CHAMPIONS.has(combatant.champion_id):
		return true
	model_id = str(model.get("effect_id"))
	rig = _load_rig(model_id)
	for role in rig.get("parts", {}):
		var node := model.find_child(str(rig.parts[role]), true, false) as Node3D
		if node != null:
			_nodes[role] = node
			_rest[role] = [node.quaternion, node.position, node.scale]
	if _nodes.is_empty():
		rig = {}
		return true
	# clips stored as absolute local rotations become pre-multiplied deltas against the live rest
	_by_cid[combatant.cid] = self
	return true


static func _load_rig(id: String) -> Dictionary:
	if _rigs.has(id):
		return _rigs[id]
	var path := DATA_DIR + id + ".json"
	var rig := {}
	if FileAccess.file_exists(path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			rig = parsed
			var poses := {}
			for name in rig.get("poses", {}):
				var p := {}
				for role in rig.poses[name]:
					var v: Array = rig.poses[name][role]
					var t := Vector3(float(v[4]), float(v[5]), float(v[6])) if v.size() >= 7 else Vector3.ZERO
					var sc := float(v[7]) if v.size() >= 8 else 1.0
					p[role] = [Quaternion(float(v[0]), float(v[1]), float(v[2]), float(v[3])).normalized(), t, sc]
				poses[name] = p
			rig.poses = poses
	_rigs[id] = rig
	return rig


func _anchor_node(which: String) -> Node3D:
	if _anchors.has(which) and is_instance_valid(_anchors[which]):
		return _anchors[which]
	var entry = rig.get("anchors", {}).get(which)
	var parent: Node3D = null
	var at := Vector3.ZERO
	if entry is Array and entry.size() >= 2:
		parent = _nodes.get(str(entry[0]))
		at = Vector3(float(entry[1][0]), float(entry[1][1]), float(entry[1][2]))
	if parent == null:
		parent = _nodes.get("Body", model)
		if parent == null:
			return null
		at = Vector3(0.35, 1.15, 0.15) if which != "Chest" else Vector3(0.1, 1.25, 0.0)
	var a := Node3D.new()
	a.name = "Anchor_" + which
	parent.add_child(a)
	a.position = at
	_anchors[which] = a
	return a


func _process(_dt: float) -> void:
	if disabled:
		return
	var t_us := Time.get_ticks_usec()
	_step_frame()
	cost_usec += Time.get_ticks_usec() - t_us


func _step_frame() -> void:
	if not _resolve() or rig.is_empty():
		return
	var now := Sched.clock()
	var flinching := now - _flinch_t0 < FLINCH_TIME
	if not _active and not flinching:
		if _wrote:
			_write({}, Quaternion.IDENTITY)
			_wrote = false
		return
	if combatant.status_active("Petrified"):
		return # frozen in stone: hold whatever pose he was caught in
	var pose := _cur
	if _active:
		pose = _evaluate(now - _t0)
		_cur = pose
	var fq := Quaternion.IDENTITY
	if flinching:
		var u := (now - _flinch_t0) / FLINCH_TIME
		var amp := _flinch_amp * (sin(PI * minf(u * 2.2, 1.0)) if u < 0.45 else (1.0 - u) / 0.55 * 0.9)
		fq = Quaternion(_flinch_axis, amp)
	_write(pose, fq)
	_wrote = true


func _evaluate(t: float) -> Dictionary:
	var last: Array = _keys[_keys.size() - 1]
	var end_t: float = float(last[0])
	if t <= end_t:
		for i in range(1, _keys.size()):
			var k: Array = _keys[i]
			if t <= float(k[0]):
				var p: Array = _keys[i - 1]
				var span := maxf(float(k[0]) - float(p[0]), 0.0001)
				return _lerp_pose(p[1], k[1], ease_by(str(k[2]), (t - float(p[0])) / span))
		return last[1]
	if t <= end_t + _hold:
		return last[1]
	var u := (t - end_t - _hold) / maxf(_recover, 0.01)
	if u >= 1.0:
		_active = false
		_action = ""
		return {}
	return _lerp_pose(last[1], {}, ease_by("smooth", u))


func _write(pose: Dictionary, flinch_q: Quaternion) -> void:
	for role in _nodes:
		var node: Node3D = _nodes[role]
		var rest: Array = _rest[role]
		var p = pose.get(role)
		var q: Quaternion = rest[0]
		var t: Vector3 = rest[1]
		var sc: Vector3 = rest[2]
		if p != null:
			q = (p[0] as Quaternion) * q
			t = t + (p[1] as Vector3)
			sc = sc * maxf(float(p[2]), 0.001)
		if role == "Body" and flinch_q != Quaternion.IDENTITY:
			q = flinch_q * q
		node.quaternion = q
		node.position = t
		node.scale = sc


# ======================================================================= the actions
## spec keys (any optional):
##   wind      [[fraction of the CastTime, pose, ease], ...]  played from CastStarted over the cast's Duration
##   fire      [[seconds, pose, ease], ...]                   played from AbilityFired (the release / the press)
##   hold      seconds the last fire pose is held;  hold_for "dash": held through the dash (Startup+Duration)
##   recover   seconds of the blend back to rest (default RECOVER)
##   sustain   a re-fire within the hold extends it this long instead of restarting (held beams)
##   counter / countered / toggle / land / statue    keys for those events (held for the event's Duration)
##   shot      keys repeated per ChannelStarted shot
## A key list may be a clip window instead: {"clip": "Ray", "frames": [3, 12], "speed": 1.0}.
## Poses: names from the model's JSON (Blender), the generic Body poses above, "A+B" to compose, "Rest".
const ACTIONS := {
	# ---------------------------------------------------------------- Vex: crossbow raise and fire, recoil
	"VexShard": {"wind": [[0.6, "Aim", "out"], [1.0, "Aim", "lin"]], "fire": [[0.04, "Recoil", "expo"], [0.16, "Aim", "smooth"]],
			"hold": 0.06, "recover": 0.2},
	"PiercingBolt": {"wind": [[0.35, "Brace", "out"], [1.0, "Brace", "lin"]],
			"fire": [[0.04, "BigRecoil", "expo"], [0.3, "Aim", "smooth"]], "hold": 0.05, "recover": 0.25},
	"PrismWard": {"counter": [[0.08, "Ward", "back"]], "countered": [[0.04, "Recoil", "expo"], [0.2, "Ward", "smooth"]], "countered_hold": 0.1},
	"ArcaneSnare": {"wind": [[0.7, "AimLow", "out"], [1.0, "AimLow", "lin"]], "fire": [[0.04, "Recoil", "expo"], [0.2, "AimLow", "smooth"]],
			"hold": 0.05},
	"AstralBarrage": {"wind": [[0.8, "AimSky", "out"], [1.0, "AimSky", "lin"]],
			"fire": [[0.04, "SkyRecoil", "expo"], [0.18, "AimSky", "smooth"]], "hold": 0.1, "recover": 0.25},
	"PhaseShift": {"fire": [[0.06, "Tuck", "out"], [0.2, "Hop", "out"], [0.34, "Tuck", "smooth"]], "recover": 0.2},
	# ---------------------------------------------------------------- Bront: axe cleaves, throw, brace, charge, roar, leap
	"BrontCleaves#1": {"wind": [[1.0, "ChopUp", "out"]], "fire": [[0.05, "ChopDown", "expo"], [0.18, "ChopFollow", "smooth"]],
			"hold": 0.06, "recover": 0.22},
	"BrontCleaves#2": {"wind": [[1.0, "SweepBack", "out"]], "fire": [[0.04, "SweepMid", "lin"], [0.09, "SweepThrough", "out"]],
			"hold": 0.1, "recover": 0.25},
	"AxeThrow": {"wind": [[0.5, "ThrowBack", "out"], [1.0, "ThrowBack", "lin"]], "fire": [[0.06, "ThrowRelease", "expo"]],
			"hold": 0.35, "recover": 0.3},
	"Bulwark": {"counter": [[0.08, "Brace", "back"]], "countered": [[0.05, "Shove", "expo"], [0.25, "Brace", "smooth"]]},
	"Charge": {"fire": [[0.1, "ChargeLean", "out"]], "hold_for": "dash", "recover": 0.25},
	"IronRally": {"fire": [[0.08, "LeapCrouch", "out"], [0.2, "Roar", "back"]], "hold": 0.5, "recover": 0.3},
	# the leap: crouch, then the airborne wind-up held through the dash (Startup + Duration from the data); the slam
	# plays on LeapLanded (the touchdown), whatever the leap's length
	"BrontLeap": {"fire": [[0.05, "LeapCrouch", "out"], [0.15, "LeapAir", "out"]], "hold_for": "dash",
			"land": [[0.05, "Slam", "expo"]], "land_hold": 0.15, "recover": 0.3},
	# ---------------------------------------------------------------- Nyx: dagger stabs and slashes, the throw, the hook
	"ShadeCombo#1": {"wind": [[1.0, "StabBackR", "out"]], "fire": [[0.04, "StabR", "expo"]], "hold": 0.06, "recover": 0.16},
	"ShadeCombo#2": {"wind": [[1.0, "SlashLWide", "out"]], "fire": [[0.05, "SlashLIn", "expo"]], "hold": 0.06, "recover": 0.16},
	"ShadeCombo#3": {"wind": [[1.0, "XWind", "out"]], "fire": [[0.05, "XOpen", "expo"]], "hold": 0.12, "recover": 0.22},
	"NyxDagger": {"wind": [[1.0, "ThrowBackR", "out"]], "fire": [[0.05, "ThrowR", "expo"]], "hold": 0.2, "recover": 0.3},
	"Fade": {"counter": [[0.06, "GuardX", "back"]], "countered": [[0.05, "StabR", "expo"]], "countered_hold": 0.1},
	"UmbralHook": {"wind": [[1.0, "HookBack", "out"]], "fire": [[0.05, "HookThrow", "expo"]], "hold": 0.25, "recover": 0.25},
	"Nightfall": {"wind": [[1.0, "Raise", "out"]], "fire": [[0.06, "Plunge", "expo"]], "hold": 0.2, "recover": 0.3},
	"EvasiveDash": {"fire": [[0.06, "Dart", "out"]], "hold": 0.12, "recover": 0.2},
	# ---------------------------------------------------------------- Liora: dart flick, flask lob, the Petrify bow draw
	"VenomDart": {"wind": [[1.0, "FlickBack", "out"]], "fire": [[0.05, "Flick", "expo"]], "hold": 0.08, "recover": 0.2},
	"MendingFlask": {"wind": [[0.6, "LobBack", "out"], [1.0, "LobBack", "lin"]], "fire": [[0.08, "Lob", "out"]], "hold": 0.2, "recover": 0.35},
	"PurifyingFlash": {"fire": [[0.07, "FlaskHigh", "back"]], "hold": 0.3, "recover": 0.25},
	"Petrify": {"wind": [[0.25, "BowOut", "out"], [0.95, "BowDraw", "smooth"], [1.0, "BowDraw", "lin"]],
			"fire": [[0.04, "BowLoose", "expo"]], "hold": 0.3, "recover": 0.4},
	"Tumble": {"fire": [[0.04, "Tuck", "out"], [0.11, "TumbleA", "lin"], [0.18, "TumbleB", "lin"], [0.25, "TumbleC", "lin"],
			[0.32, "Tuck", "lin"]], "recover": 0.2},
	"Sanctuary": {"fire": [[0.08, "Bless", "back"]], "hold": 0.5, "recover": 0.3},
	# ---------------------------------------------------------------- Korrin: jabs, hook, haymaker, guard, chain, eruption, rush
	"KorrinJab#1": {"wind": [[1.0, "ChamberR", "out"]], "fire": [[0.04, "JabR", "expo"]], "hold": 0.05, "recover": 0.14},
	"KorrinJab#2": {"wind": [[1.0, "ChamberL", "out"]], "fire": [[0.04, "JabL", "expo"]], "hold": 0.05, "recover": 0.14},
	"KorrinJab#3": {"wind": [[1.0, "HookWind", "out"]], "fire": [[0.06, "Hook", "expo"]], "hold": 0.1, "recover": 0.22},
	"SearingHaymaker": {"wind": [[0.5, "HayRaise", "out"], [1.0, "HayRaise", "lin"]], "fire": [[0.05, "HaySlam", "expo"]],
			"hold": 0.2, "recover": 0.3},
	"KindlingGuard": {"counter": [[0.06, "Guard", "back"]], "countered": [[0.05, "Hook", "expo"]], "countered_hold": 0.1},
	"CinderChain": {"wind": [[1.0, "ThrowBack", "out"]], "fire": [[0.05, "Throw", "expo"]], "hold": 0.15, "recover": 0.22},
	"Eruption": {"wind": [[0.8, "Gather", "out"], [1.0, "Gather", "lin"]], "fire": [[0.06, "Burst", "expo"]], "hold": 0.35, "recover": 0.3},
	"BlazeRush": {"wind": [[0.6, "RushReady", "out"], [1.0, "RushReady", "lin"]], "fire": [[0.05, "RushPunch", "expo"]],
			"hold_for": "dash", "recover": 0.25},
	# ---------------------------------------------------------------- Thessa: rod point, palm, thrust, raise, sweep, toss
	"SparkBolt#1": {"wind": [[1.0, "RodCock", "out"]], "fire": [[0.04, "RodPoint", "expo"]], "hold": 0.05, "recover": 0.15},
	"SparkBolt#2": {"fire": [[0.04, "PalmL", "expo"]], "hold": 0.05, "recover": 0.15},
	"SparkBolt#3": {"wind": [[1.0, "RodCock", "out"]], "fire": [[0.05, "RodThrust", "expo"]], "hold": 0.1, "recover": 0.2},
	"SparkBolt": {"fire": [[0.04, "RodPoint", "expo"]], "hold": 0.05, "recover": 0.15},
	"ForkedLightning": {"wind": [[0.5, "RodHigh", "out"], [1.0, "RodHigh", "lin"]], "fire": [[0.06, "RodThrust", "expo"]],
			"hold": 0.2, "recover": 0.3},
	"StormWall": {"wind": [[1.0, "SweepLWide", "out"]], "fire": [[0.07, "SweepLIn", "expo"]], "hold": 0.15, "recover": 0.22},
	"PylonToss": {"wind": [[1.0, "TossLBack", "out"]], "fire": [[0.07, "TossL", "out"]], "hold": 0.15, "recover": 0.22},
	"Thunderhead": {"wind": [[0.7, "RodSky", "out"], [1.0, "RodSky", "lin"]], "fire": [[0.05, "RodSky+Rise", "expo"]],
			"hold": 0.5, "recover": 0.3},
	"StaticStep": {"fire": [[0.05, "Blink", "out"]], "hold": 0.1, "recover": 0.2},
	# ---------------------------------------------------------------- Maren: orb push, the wave sweep, raise, swirl, slam, surf
	"TideOrb": {"wind": [[1.0, "OrbDraw", "out"]], "fire": [[0.05, "OrbPush", "expo"]], "hold": 0.06, "recover": 0.2},
	"Undertow": {"wind": [[0.6, "SweepWind", "out"], [1.0, "SweepWind", "lin"]], "fire": [[0.08, "SweepThrough", "out"]],
			"hold": 0.15, "recover": 0.3},
	"RiptideBubble": {"wind": [[1.0, "OrbDraw", "out"]], "fire": [[0.07, "OrbHigh", "back"]], "hold": 0.2, "recover": 0.25},
	"Whirlpool": {"wind": [[1.0, "OrbHigh", "out"]], "fire": [[0.06, "OrbLow", "expo"]], "hold": 0.2, "recover": 0.25},
	"HighTide": {"wind": [[0.7, "OrbHigh", "out"], [1.0, "OrbHigh", "lin"]], "fire": [[0.06, "OrbSlam", "expo"]], "hold": 0.3, "recover": 0.3},
	"Surf": {"fire": [[0.06, "Surf", "out"]], "hold_for": "dash", "recover": 0.22},
	# ---------------------------------------------------------------- Ostra: her kit's keyed arm (ostra_toon, sampled clips)
	"OstraRay": {"fire": {"clip": "Ray", "frames": [3, 8]}, "hold": 0.35, "sustain": 0.4, "recover": 0.27},
	"MorningBloom": {"fire": {"clip": "Bloom", "frames": [3, 15], "speed": 1.3}, "recover": 0.15},
	"Dawnlink": {"fire": {"clip": "Link", "frames": [4, 16]}, "hold": 0.1, "recover": 0.25},
	"Daybreak": {"wind": {"clip": "Daybreak", "frames": [5, 10]}, "fire": {"clip": "Daybreak", "frames": [15, 29]}, "recover": 0.27},
	"SecondSunrise": {"fire": {"clip": "Sunrise", "frames": [4, 18]}, "hold": 0.15, "recover": 0.25},
	"Sunstep": {"fire": [[0.05, "LeanF2", "out"]], "hold_for": "dash", "recover": 0.2},
	# ---------------------------------------------------------------- Ariadne: her kit's keyed arm (ariadne_toon, sampled clips)
	"AriadneNeedle": {"wind": {"clip": "Needle", "frames": [3, 7]}, "fire": {"clip": "Needle", "frames": [19, 24]}, "hold": 0.08, "recover": 0.2},
	"Spindle": {"fire": {"clip": "Spindle", "frames": [2, 9]}, "recover": 0.2},
	"Snap": {"fire": {"clip": "Snap", "frames": [1, 20], "speed": 1.4}, "recover": 0.25},
	"Reel": {"wind": {"clip": "Reel", "frames": [3, 5]}, "fire": {"clip": "Reel", "frames": [5, 10]}, "hold": 0.6,
			"yank": {"clip": "Reel", "frames": [33, 46]}, "recover": 0.27},
	"Labyrinth": {"wind": {"clip": "Labyrinth", "frames": [1, 7]}, "fire": [[0.12, "Rise", "back"]], "hold": 0.6, "recover": 0.45},
	"SilkSwing": {"fire": {"clip": "Swing", "frames": [3, 23], "speed": 1.4}, "recover": 0.25},
	# ---------------------------------------------------------------- Plutus: his kit's keyed staff / lean (plutus_champion_toon)
	"CovetousStaff#1": {"fire": {"clip": "Staff", "frames": [3, 15], "speed": 1.3}, "recover": 0.15},
	"CovetousStaff#2": {"fire": {"clip": "Staff", "frames": [18, 30], "speed": 1.3}, "recover": 0.15},
	"CovetousStaff#3": {"fire": {"clip": "Staff", "frames": [32, 55], "speed": 1.2}, "recover": 0.15},
	"CovetousStaff": {"fire": {"clip": "Staff", "frames": [3, 15], "speed": 1.3}, "recover": 0.15},
	"CrystalBarrage": {"wind": {"clip": "Barrage", "frames": [1, 3]}, "fire": {"clip": "Barrage", "frames": [3, 42]}, "recover": 0.27},
	"Burrow": {"fire": {"clip": "Burrow", "frames": [2, 8]}, "hold": 0.3, "land": {"clip": "Burrow", "frames": [53, 66]}, "recover": 0.2},
	"CrystalBulwark": {"wind": {"clip": "Wall", "frames": [1, 4]}, "fire": {"clip": "Wall", "frames": [4, 18]}, "recover": 0.15},
	"AvariceAura": {"fire": {"clip": "Aura", "frames": [1, 16]}, "hold": 0.1, "recover": 0.2},
	"Shatterquake": {"wind": {"clip": "Petrify", "frames": [1, 8]}, "fire": {"clip": "Petrify", "frames": [8, 29]}, "recover": 0.2},
	# ---------------------------------------------------------------- Mammon: whole-figure moves (his body is one mesh)
	"GildedRend": {"fire": [[0.04, "TwistR2+Crouch", "out"], [0.1, "TwistL2+LeanF+Step", "expo"], [0.22, "TwistL+LeanF", "smooth"]],
			"hold": 0.04, "recover": 0.2},
	"AlchemistsGamble": {"toggle": [[0.12, "LeanB+Rise", "back"]], "fire": [[0.05, "LeanB+TwistR", "out"], [0.13, "LeanF2+TwistL", "expo"]],
			"hold": 0.1, "recover": 0.25},
	"MidasHoard": {"fire": [[0.1, "Rise+LeanB", "back"]], "hold": 0.3, "recover": 0.3},
	"BlackTithe": {"wind": [[1.0, "LeanB+TwistR", "out"]], "fire": [[0.06, "LeanF+TwistL", "expo"]], "hold": 0.15, "recover": 0.25},
	"GildedPyre": {"wind": [[0.8, "Crouch", "out"], [1.0, "Crouch", "lin"]], "fire": [[0.06, "Rise+LeanB", "expo"]], "hold": 0.25, "recover": 0.3},
	"CoinRush": {"fire": [[0.04, "LeanF2", "out"]], "hold_for": "dash", "recover": 0.2},
}
