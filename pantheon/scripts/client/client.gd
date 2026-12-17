class_name Client
extends Node3D
## The local player's side: input, the body it simulates, prediction, camera and presentation (the ports
## of the Roblox StarterPlayerScripts controllers). Nothing here decides a gameplay outcome; the server's
## events and attributes are authoritative.
##
## Movement is world-space: the camera has a fixed yaw looking toward -Z, so screen-up is world -Z and
## screen-right is world +X. Movement is instant (no acceleration). The body faces the cursor.

signal local_body_changed(body)

const REPORT_RATE := 30.0 # joined clients: how often the own body's position goes to the server

var world: World
var sched: Sched
var camera: CameraCtl
var abilities: AbilityCtl
var dash: DashCtl
var effects: Effects
var hud: Hud
var bars: HealthBars
var match_hud: MatchHud
var scoreboard: Scoreboard
var arena_events: ArenaEventCtl
var spectate: SpectateCtl

var local_cid := 0
var _report_accum := 0.0
var _roll_heading := Vector3.ZERO # Khepri's Rolling Sun heading while it rolls


func _init(game_world: World) -> void:
	world = game_world
	name = "Client"


func _ready() -> void:
	sched = Sched.new()
	sched.name = "Sched"
	add_child(sched)
	camera = CameraCtl.new(self)
	add_child(camera)
	dash = DashCtl.new(self)
	add_child(dash)
	abilities = AbilityCtl.new(self)
	add_child(abilities)
	effects = Effects.new(self)
	add_child(effects)
	bars = HealthBars.new(self)
	add_child(bars)
	hud = Hud.new(self)
	add_child(hud)
	match_hud = MatchHud.new(self)
	add_child(match_hud)
	scoreboard = Scoreboard.new(self)
	add_child(scoreboard)
	arena_events = ArenaEventCtl.new(self)
	add_child(arena_events)
	spectate = SpectateCtl.new(self)
	add_child(spectate)
	Net.event_received.connect(_on_event)
	Net.spawn_received.connect(_on_spawn)
	Net.despawn_received.connect(_on_despawn)
	Net.attr_received.connect(_on_attr)
	Net.snapshot_received.connect(_on_snapshot)
	Net.owner_command.connect(_on_owner_command)


func local_body() -> Combatant:
	return world.get_combatant(local_cid) if local_cid != 0 else null


## Whether this client is a bodiless spectator of a match (Spectate AI).
func is_spectator() -> bool:
	return spectate != null and spectate.mode == "Match"


## The team this client sees the match as: its body's, "A" with no body, or "" for a spectator (who sees
## everyone, invisible fighters included, as an ally would).
func view_team() -> String:
	var me := local_body()
	if me != null:
		return me.team
	return "" if is_spectator() else "A"


## The body the camera centres on: the spectated fighter while spectating, else the local body.
func focus_body() -> Combatant:
	if spectate != null and spectate.active():
		return spectate.subject()
	return local_body()


# ------------------------------------------------------------------ input helpers

## The held movement keys (Keybinds: Move Up/Left/Down/Right, WASD by default) as a world-space
## direction (unit or zero). Zero while a menu takes the input.
func move_vector() -> Vector3:
	var v := Vector3.ZERO
	if Keybinds.input_blocked:
		return v
	if Keybinds.is_pressed("MoveUp"): v.z -= 1.0
	if Keybinds.is_pressed("MoveDown"): v.z += 1.0
	if Keybinds.is_pressed("MoveLeft"): v.x -= 1.0
	if Keybinds.is_pressed("MoveRight"): v.x += 1.0
	return v.normalized()


## The mouse projected onto the horizontal plane at the body's root height (independent of obstacles).
## aim_override (testing: main.gd --aim=x,z) replaces the mouse.
var aim_override = null


func aim_point() -> Vector3:
	var body := local_body()
	var height: float = body.global_position.y if body else Config.ROOT_HEIGHT
	if aim_override != null:
		return Vector3(aim_override.x, height, aim_override.z)
	var mouse := get_viewport().get_mouse_position()
	var origin := camera.project_ray_origin(mouse)
	var hit = Geo.ray_plane_y(origin, camera.project_ray_normal(mouse), height)
	if hit == null:
		return body.global_position + body.facing() * 10.0 if body else Vector3.ZERO
	return hit


func aim_direction() -> Vector3:
	var body := local_body()
	if body == null:
		return Vector3.FORWARD
	return Geo.flat_unit(aim_point() - body.global_position, body.facing())


# ------------------------------------------------------------------ network

func _on_event(kind: String, data: Dictionary) -> void:
	if kind == "YouAre":
		local_cid = int(data.Cid)
		var body := local_body()
		if body:
			body.simulated = true
			body.puppet = false
		abilities.reset()
		spectate.reset()
		local_body_changed.emit(body)
	abilities.on_event(kind, data)
	effects.on_event(kind, data)
	hud.on_event(kind, data)
	match_hud.on_event(kind, data)
	scoreboard.on_event(kind, data)
	arena_events.on_event(kind, data)


func _on_spawn(info: Dictionary) -> void:
	if world.get_combatant(info.Cid) != null:
		return
	var c := world.add_combatant(info)
	var mine: bool = int(info.get("Peer", 0)) == Net.my_id()
	c.simulated = mine
	c.puppet = not mine


func _on_despawn(cid: int) -> void:
	world.remove_combatant(cid)


func _on_attr(cid: int, key: String, value) -> void:
	var c := world.get_combatant(cid)
	if c != null:
		c.apply_attr(key, value)


func _on_snapshot(time: float, data: Array) -> void:
	for entry in data:
		var c := world.get_combatant(int(entry[0]))
		if c != null and c.puppet:
			c.push_snapshot(time, Vector3(entry[1], 0.0, entry[2]), entry[3])


func _on_owner_command(command: String, args: Array) -> void:
	var body := local_body()
	if body == null:
		return
	match command:
		"Forced":
			body.forced_velocity = args[0]
			body.forced_until = Sched.clock() + float(args[1])
		"Teleport", "Correct":
			var target: Vector3 = args[0]
			body.global_position = Vector3(target.x, body.global_position.y, target.z)
			if command == "Teleport":
				body.forced_until = 0.0 # a server relocation ends any push in progress (a sinkhole's drag)
			if command == "Teleport" and args.size() > 1:
				body.set_facing(args[1])
			dash.cancel()


# ------------------------------------------------------------------ movement

func _physics_process(dt: float) -> void:
	var body := local_body()
	if body == null or not body.simulated:
		return
	if body.is_dead():
		body.move_velocity = Vector3.ZERO
		return
	var speed: float = maxf(body.get_attr("MoveSpeed", Config.MOVEMENT.WalkSpeed), 0.0)
	body.move_velocity = move_vector() * speed
	# Khepri's Rolling Sun: the ball keeps rolling at RollSpeed, turning toward the cursor at RollTurn rad/s
	if body.status_active("Rolling") and body.get_attr("RollSpeed") != null:
		var want := aim_direction()
		if _roll_heading == Vector3.ZERO:
			_roll_heading = Geo.flat_unit(body.facing(), want)
		if want.length() > 0.1:
			_roll_heading = KhepriService._turn(_roll_heading, want, float(body.get_attr("RollTurn", 2.6)) * dt)
		body.move_velocity = _roll_heading * float(body.get_attr("RollSpeed"))
		body.set_facing(_roll_heading)
	else:
		_roll_heading = Vector3.ZERO
	# facing follows the cursor unless the body cannot turn
	if not (body.status_active("Stunned") or body.status_active("Petrified") or body.status_active("Gilded") or _roll_heading != Vector3.ZERO):
		body.set_facing(aim_direction())
	if Net.networked() and not Net.is_server():
		_report_accum += dt
		if _report_accum >= 1.0 / REPORT_RATE:
			_report_accum = 0.0
			Net.report_move(body.global_position, body.yaw())
