class_name Combatant
extends CharacterBody3D
## A champion's body (a player or a dummy), in every process.
##
## State lives in `attrs`, the stand-in for Roblox character attributes: Health, MaxHealth, Shield,
## MoveSpeed, Dead, and Status_<Name> = the status's end time in server time (Net.now()). The server
## writes them (set_attr) and joined clients receive them (apply_attr).
##
## Who moves the body:
##   simulated  this process drives it with move_and_slide (the server: dummies; a client: its own body)
##   proxy      the server's copy of a joined player's body: placed from that client's reports
##   puppet     a joined client's copy of anyone else: interpolated from server snapshots
## The root (body centre) sits Config.ROOT_HEIGHT above the floor, as a Roblox HumanoidRootPart does.
## There is no jumping or falling: the body stays on the floor plane.

signal attr_changed(key: String, value)

var cid := 0
var peer_id := 0 # owning player's peer (0: a dummy)
var team := "A"
var champion_id := ""
var display_name := ""
var attrs: Dictionary = {}
var alive := true # server bookkeeping (CombatService)
var wounds := false # server: damage lowers MaxHealth (CombatService.register)
var removed := false # taken out of the game (World.remove_combatant); freed a little later

var simulated := false
var proxy := false
var puppet := false
var floor_y := 0.0

# What moves a simulated body this frame, in priority order: a dash, a forced push, its own movement.
var move_velocity := Vector3.ZERO
var dash_velocity := Vector3.ZERO
var dash_active := false
var forced_velocity := Vector3.ZERO
var forced_until := 0.0 # Sched.clock()
var held_until := 0.0 # Sched.clock(): stands still until then (a Burrow surfacing)
var lift := 0.0 # visual height of an Airborne cast (the body itself stays on the floor)
var slide_velocity := Vector3.ZERO # on an enemy Skadi's ice its own movement only eases toward what it wants (SkadiLogic)

var body: Node3D # the visual model
var _snapshots: Array = [] # puppet: [{t, pos, yaw}]


func setup(info: Dictionary) -> void:
	cid = info.Cid
	peer_id = info.get("Peer", 0)
	team = info.get("TeamId", "A")
	champion_id = info.get("ChampionId", "")
	display_name = info.get("Name", champion_id)
	name = "C%d" % cid
	floor_y = info.get("FloorY", 0.0)
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	collision_layer = Config.LAYER_COMBATANT
	collision_mask = Config.LAYER_WALL | Config.LAYER_ABILITY_WALL
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 1.0
	capsule.height = 5.6
	shape.shape = capsule
	add_child(shape)
	_build_body(info)
	var position_info: Vector3 = info.get("Position", Vector3.ZERO)
	global_position = Vector3(position_info.x, floor_y + Config.ROOT_HEIGHT, position_info.z)
	set_facing(info.get("Facing", Vector3.FORWARD))
	for key in info.get("Attrs", {}):
		attrs[key] = info.Attrs[key]


# ------------------------------------------------------------------ attributes

func get_attr(key: String, default = null):
	return attrs.get(key, default)


## Server: changes an attribute and replicates it.
func set_attr(key: String, value) -> void:
	if value == null:
		attrs.erase(key)
	else:
		attrs[key] = value
	Net.send_attr(cid, key, value)
	attr_changed.emit(key, value)


## Joined client: an attribute arrived from the server.
func apply_attr(key: String, value) -> void:
	if value == null:
		attrs.erase(key)
	else:
		attrs[key] = value
	attr_changed.emit(key, value)


func status_active(status: String) -> bool:
	var ends = attrs.get("Status_" + status)
	return ends != null and float(ends) > Net.now()


func is_dead() -> bool:
	return attrs.get("Dead", false) == true


func health() -> float:
	return attrs.get("Health", 0.0)


# ------------------------------------------------------------------ orientation

func facing() -> Vector3:
	return Geo.flat_unit(-global_transform.basis.z)


func set_facing(direction: Vector3) -> void:
	var d := Geo.flat(direction)
	if d.length() < 0.01:
		return
	global_rotation = Vector3(0.0, atan2(-d.x, -d.z), 0.0)


func yaw() -> float:
	return global_rotation.y


# ------------------------------------------------------------------ movement

func push_snapshot(time: float, position: Vector3, body_yaw: float) -> void:
	_snapshots.append({"t": time, "pos": position, "yaw": body_yaw})
	while _snapshots.size() > 30:
		_snapshots.pop_front()


## Server: places a joined player's body where its client reports it.
func place(position: Vector3, body_yaw: float) -> void:
	global_position = Vector3(position.x, floor_y + Config.ROOT_HEIGHT, position.z)
	global_rotation = Vector3(0.0, body_yaw, 0.0)


func _physics_process(dt: float) -> void:
	if puppet:
		_interpolate()
		return
	if not simulated:
		return
	var now := Sched.clock()
	var v := move_velocity
	if dash_active:
		v = dash_velocity
	elif now < forced_until:
		v = forced_velocity
	elif now < held_until:
		v = Vector3.ZERO
	else:
		v = SkadiLogic.ground_velocity(self, v, dt)
	velocity = Geo.flat(v)
	# a Burrow passes under ability walls
	collision_mask = Config.LAYER_WALL if status_active("Burrowed") else Config.LAYER_WALL | Config.LAYER_ABILITY_WALL
	move_and_slide()
	global_position.y = floor_y + Config.ROOT_HEIGHT


func _interpolate() -> void:
	if _snapshots.is_empty():
		return
	var t := Net.now() - Net.INTERPOLATION_DELAY
	var a: Dictionary = _snapshots[0]
	if t <= a.t:
		_apply_snapshot(a.pos, a.yaw)
		return
	for i in range(_snapshots.size() - 1):
		var s0: Dictionary = _snapshots[i]
		var s1: Dictionary = _snapshots[i + 1]
		if s0.t <= t and t <= s1.t:
			var f: float = (t - s0.t) / maxf(s1.t - s0.t, 0.0001)
			if s0.pos.distance_to(s1.pos) > 10.0: # a teleport: no sliding across
				_apply_snapshot(s0.pos if f < 0.5 else s1.pos, s1.yaw)
			else:
				_apply_snapshot(s0.pos.lerp(s1.pos, f), lerp_angle(s0.yaw, s1.yaw, f))
			return
	var last: Dictionary = _snapshots[_snapshots.size() - 1]
	_apply_snapshot(last.pos, last.yaw)


func _apply_snapshot(position: Vector3, body_yaw: float) -> void:
	global_position = Vector3(position.x, floor_y + Config.ROOT_HEIGHT, position.z)
	global_rotation = Vector3(0.0, body_yaw, 0.0)


func _process(_dt: float) -> void:
	if body:
		body.position.y = lift


# ------------------------------------------------------------------ look

const TEAM_COLORS := {"A": Color8(70, 140, 220), "B": Color8(220, 110, 60)}


func _build_body(info: Dictionary) -> void:
	var champion := Defs.champion(champion_id)
	var look: Dictionary = champion.get("Appearance", {})
	var team_color: Color = TEAM_COLORS.get(team, Color.GRAY)
	var body_color: Color = look.get("Body", Color8(200, 200, 205))
	var trim_color: Color = look.get("Trim", team_color)
	var accent_color: Color = look.get("Accent", team_color.lightened(0.3))
	body = Node3D.new()
	body.name = "Body"
	add_child(body)
	if champion.get("Role", "") == "Objective" or champion.get("Role", "") == "Summon":
		return # the centre orb: drawn by ArenaEventFx, not as a figure
	# legs, torso, head, arms: a chunky toy figure about Roblox-sized (5.5 studs tall, root at 3)
	_part(body, _box(Vector3(1.9, 2.6, 1.0)), Vector3(0, -1.65, 0), body_color.darkened(0.35))
	_part(body, _box(Vector3(2.0, 2.0, 1.0)), Vector3(0, 0.65, 0), trim_color)
	_part(body, _sphere(0.62), Vector3(0, 2.25, 0), body_color.lightened(0.15))
	_part(body, _box(Vector3(0.75, 2.0, 0.8)), Vector3(-1.4, 0.55, 0), body_color)
	_part(body, _box(Vector3(0.75, 2.0, 0.8)), Vector3(1.4, 0.55, 0), body_color)
	# a glowing crest above the shoulders and a nose so facing reads from above
	var crest := _part(body, _sphere(0.32), Vector3(0, 3.35, 0), accent_color)
	_glow(crest, accent_color)
	var nose := _part(body, _box(Vector3(0.5, 0.35, 0.6)), Vector3(0, 2.2, -0.75), accent_color)
	_glow(nose, accent_color)
	if champion_id == "Plutus" and PlutusFx.USE_TOON:
		_toon_body("plutus_model")
	elif champion_id == "Mammon" and MammonFx.USE_TOON:
		_toon_body("mammon_model")
	elif champion_id == "Ostra" and OstraFx.USE_TOON:
		_toon_body("ostra_model", 3.0) # the kit is at 1 stud = 1/3 m (1.82 -> 5.5 studs)
	elif champion_id == "Ariadne" and AriadneFx.USE_TOON:
		_toon_body("ariadne_model", 3.0) # (1.86 -> 5.6 studs); the halo orbit loops in the model clip
	elif champion_id == "Oren" and OrenFx.USE_TOON:
		_toon_body("oren_model", 3.0) # (1.85 -> 5.6 studs); the ink drops orbit in the model clip, OrenFx poses arm + sword
	elif champion_id == "Khepri" and KhepriFx.USE_TOON:
		_toon_body("khepri_model", 3.0) # (1.95 -> 5.9 studs); the sun disc + sand trickle loop in the clip, KhepriFx poses arms + maul
	elif champion_id == "Skadi" and SkadiFx.USE_TOON:
		_toon_body("skadi_model", 3.0) # (1.92 -> 5.8 studs); snow drift + frost breath loop in the clip, SkadiFx poses arm + javelin + cloak
	elif champion_id == "Lyra" and LyraFx.USE_TOON:
		_toon_body("lyra_model", 3.0) # (1.86 -> 5.6 studs); notes orbit + ribbon tails loop in the clip, BodyAnim poses arms + lyre
	elif (champion_id == "Tamamo" or champion_id == "TamamoClone") and TamamoFx.USE_TOON:
		_toon_body("tamamo_model", 3.0) # (1.82 -> 5.5 studs); the tails float in the clip, TamamoFx shows attr Tails, BodyAnim poses arms
	elif USE_ROSTER_TOON and ROSTER_BODIES.has(champion_id):
		_toon_body(ROSTER_BODIES[champion_id], 3.0) # vfx/roster_models_toon: ~1.8 m -> 5.4 studs, idle element loops in the clip


## The seven original champions' Blender bodies (myth_gamedev/vfx/roster_models_toon, export_pantheon.py). Each is a
## static figure with one looping idle element (Vex's prism shards, Nyx's wisps, Thessa's sparks, ...).
const USE_ROSTER_TOON := true
const ROSTER_BODIES := {"Vex": "vex_model", "Bront": "bront_model", "Nyx": "nyx_model", "Liora": "liora_model",
		"Korrin": "korrin_model", "Thessa": "thessa_model", "Maren": "maren_model"}


## A Blender-exported body (res://assets/vfx/<id>, played by ToonEffect) in place of the toy figure. The box
## parts stay in `body`, hidden, so the status looks that walk them (tint, highlight, afterimage) still run;
## they just don't show on this body. Authored facing +X with its feet at the origin, 2x (2.76 -> 5.5 studs).
func _toon_body(id: String, scale := 2.0) -> void:
	for part in body.get_children():
		if part is MeshInstance3D:
			part.visible = false
	var model := ToonEffect.new()
	model.effect_id = id
	model.name = "ToonBody"
	model.looping = true
	model.free_on_finish = false
	model.snap_ground = false
	model.scale = Vector3.ONE * scale
	model.rotation.y = PI / 2.0 # authored +X onto the body's forward (-Z)
	model.position = Vector3(0, -Config.ROOT_HEIGHT, 0)
	body.add_child(model)
	# cast / attack poses on the body's pivoted parts (scripts/client/fx/body_anim.gd; inert without a rig)
	var anim := BodyAnim.new()
	anim.name = "BodyAnim"
	model.add_child(anim)


func _box(size: Vector3) -> Mesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh


func _sphere(radius: float) -> Mesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	return mesh


func _part(parent: Node3D, mesh: Mesh, offset: Vector3, color: Color) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = offset
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.7
	instance.material_override = material
	parent.add_child(instance)
	return instance


## Neon, as the crest is in Roblox: black and non-reflective, lit only by Roblox's Neon response.
func _glow(instance: MeshInstance3D, color: Color) -> void:
	var material: StandardMaterial3D = instance.material_override
	var glow: Array = FxPart.neon_emission(color)
	material.albedo_color = Color.BLACK
	material.metallic_specular = 0.0
	material.roughness = 1.0
	material.disable_ambient_light = true
	material.emission_enabled = true
	material.emission = glow[0]
	material.emission_energy_multiplier = glow[1]
