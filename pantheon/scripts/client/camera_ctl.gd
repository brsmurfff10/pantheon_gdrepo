class_name CameraCtl
extends Camera3D
## Fixed-yaw elevated camera following the local body with exponential smoothing (port of
## CameraController). Unlocked (default) it pans toward the cursor by the cursor's offset from the screen
## centre; the Camera Lock key (Keybinds, default Config.CAMERA.ToggleKey) switches to a locked,
## body-centred view. With no body (menus) it slowly orbits the arena, yawed so the arena sits right of the
## main menu's column (MainMenuController's menu shot).

var client
var locked := false
var zoom := 1.0 # scales the follow offset (the VFX bench's close-ups use < 1)
var focus := Vector3.ZERO
var _orbit := 0.0


func _init(owner_client) -> void:
	client = owner_client
	name = "Camera"


func _ready() -> void:
	fov = Config.CAMERA.FieldOfView
	far = 600.0
	locked = not Config.CAMERA.UnlockedByDefault
	current = true


func _unhandled_input(event: InputEvent) -> void:
	var pressed: bool = (event is InputEventKey and event.pressed) or (event is InputEventMouseButton and event.pressed)
	if pressed and not Keybinds.input_blocked and Keybinds.matches("CameraLock", event):
		locked = not locked


## How far the follow offset is scaled: Config.CAMERA.Zoom (the in-game view, 10% closer than the old one)
## times `zoom` (the benches' close-ups) and `extra` (spectating's wheel zoom). Never further out than
## Config.CAMERA.Zoom; closer is allowed.
func view_scale(extra := 1.0) -> float:
	return float(Config.CAMERA.Zoom) * minf(zoom * extra, 1.0)


func _look_ahead() -> Vector3:
	if locked:
		return Vector3.ZERO
	var size := get_viewport().get_visible_rect().size
	var mouse := get_viewport().get_mouse_position()
	var offset := (mouse - size / 2.0) / (size / 2.0)
	var dead: float = Config.CAMERA.LookAheadDeadzone
	var fx := signf(offset.x) * maxf(absf(offset.x) - dead, 0.0) / (1.0 - dead)
	var fz := signf(offset.y) * maxf(absf(offset.y) - dead, 0.0) / (1.0 - dead)
	return Vector3(clampf(fx, -1, 1) * Config.CAMERA.LookAheadX, 0.0, clampf(fz, -1, 1) * Config.CAMERA.LookAheadZ)


func _process(dt: float) -> void:
	var spectating: bool = client.spectate != null and client.spectate.active()
	var body: Combatant = client.focus_body()
	if spectating and body == null and (client.spectate.free_cam or client.spectate.target_cid == 0):
		# spectating in free camera (or with nobody left to follow): the roaming focus
		fov = Config.CAMERA.FieldOfView
		var free: Vector3 = client.spectate.free_focus if client.spectate.free_cam else focus
		focus = focus.lerp(free, 1.0 - exp(-Config.CAMERA.FollowStiffness * dt))
		global_position = focus + Vector3(0.0, Config.CAMERA.Height, Config.CAMERA.BackOffset) * view_scale(client.spectate.zoom)
		look_at(focus, Vector3.UP)
		return
	if body == null:
		# menu backdrop: a slow orbit of the arena, turned 14 degrees so it sits right of the menu column
		_orbit += dt
		var angle := 0.7 + _orbit * 0.045
		var centre: Vector3 = Config.ARENA.Center
		global_position = centre + Vector3(sin(angle) * 82.0, 36.0, cos(angle) * 82.0)
		look_at(centre + Vector3(0, 2, 0), Vector3.UP)
		rotate_object_local(Vector3.UP, deg_to_rad(14.0))
		fov = 48.0
		focus = centre
		return
	fov = Config.CAMERA.FieldOfView
	var goal := Geo.flat(body.global_position) + (Vector3.ZERO if spectating else _look_ahead())
	var alpha := 1.0 - exp(-Config.CAMERA.FollowStiffness * dt)
	if focus.distance_to(goal) > 80.0:
		focus = goal # a respawn or teleport far away: cut, don't glide
	focus = focus.lerp(goal, alpha)
	global_position = focus + Vector3(0.0, Config.CAMERA.Height, Config.CAMERA.BackOffset) * view_scale(client.spectate.zoom if spectating else 1.0)
	look_at(focus, Vector3.UP)
