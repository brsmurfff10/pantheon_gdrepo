class_name TamamoLogic
extends RefCounted
## Tamamo, the Foxfire Trickster: the maths every peer reads the same way (server, her own client, the FX).
##
## NINE TAILS: attr "Tails" (int) on her (and mirrored on her Mirror Fox). Abilities with "Tails": n cost n; a cast
##   needing more than she has is refused ("NoTails" -- AbilityService and AbilityCtl both check `can_pay`).
## WISP STEER (ProjectileService applies it every physics step BEFORE moving; the client FX replays the same rule
##   from the ProjectileSpawned event's "Steer" {Point (Vector3), Rate (rad/s), Stop (studs)}):
##     while not Done: to = flat(Point - position); if |to| <= Stop -> Done; else d = signed planar angle from the
##     direction to `to`; if |d| > 100 deg -> Done; else the direction turns toward `to` by min(|d|, Rate * dt).
##   Once Done it flies straight for good (steer_step writes Done into the dictionary it is given, so pass each
##   projectile its own copy). The server steps at the physics rate (60 Hz); a client replaying at another frame
##   rate lands within a few hundredths of a stud of the same path.
## MIRROR FOX: her attr "MirrorFox" = the clone's cid while one lives; the clone carries attr "Decoy" = her cid.

const STEER_GIVE_UP := 1.7453292519943295 # 100 deg: the point is behind the wisp: it has passed it


static func passive() -> Dictionary:
	return Defs.champion("Tamamo").get("Passive", {}).get("NineTails", {"Max": 9, "Regen": 3.0, "PierceAt": 6})


static func max_tails() -> int:
	return int(passive().get("Max", 9))


static func pierce_at() -> int:
	return int(passive().get("PierceAt", 6))


static func regen_time() -> float:
	return float(passive().get("Regen", 3.0))


## The tails `c` has (attr Tails; 0 for anyone else).
static func tails(c) -> int:
	if c == null or not is_instance_valid(c):
		return 0
	return int(c.get_attr("Tails", 0))


## What casting `definition` costs in tails (0 for abilities without "Tails").
static func cost(definition: Dictionary) -> int:
	return int(definition.get("Tails", 0))


## Whether `c` can pay for `definition` now.
static func can_pay(c, definition: Dictionary) -> bool:
	var n := cost(definition)
	return n <= 0 or tails(c) >= n


## Whether her wisps pierce at this many tails.
static func pierces(tail_count: int) -> bool:
	return tail_count >= pierce_at()


## Her Mirror Fox if one lives (a combatant not removed or dead), else null. Works on every peer.
static func live_clone(c):
	if c == null or not is_instance_valid(c):
		return null
	var cid = c.get_attr("MirrorFox")
	var world = ArenaQuery.world
	if cid == null or world == null or not is_instance_valid(world):
		return null
	var clone = world.get_combatant(int(cid))
	if clone == null or not is_instance_valid(clone) or clone.removed or clone.is_dead():
		return null
	return clone


## Whether `c` is someone's Mirror Fox.
static func is_decoy(c) -> bool:
	return c != null and is_instance_valid(c) and c.get_attr("Decoy") != null


## The direction a wisp leaves in: the aim direction turned by +-LaunchAngle (side = +1 / -1) about the vertical.
static func launch_direction(aim_direction: Vector3, side: float, launch_angle_deg: float) -> Vector3:
	return Geo.flat_unit(aim_direction).rotated(Vector3.UP, deg_to_rad(launch_angle_deg) * side)


## One steer step (see the header). `steer`: {Point, Rate, Stop[, Done]}; returns the new planar unit direction.
static func steer_step(direction: Vector3, position: Vector3, steer: Dictionary, dt: float) -> Vector3:
	if steer.get("Done", false) == true:
		return direction
	var point: Vector3 = steer.Point
	var to := Vector3(point.x - position.x, 0.0, point.z - position.z)
	if to.length() <= float(steer.get("Stop", 2.0)):
		steer.Done = true
		return direction
	var a := atan2(direction.z, direction.x)
	var d := wrapf(atan2(to.z, to.x) - a, -PI, PI)
	if absf(d) > STEER_GIVE_UP:
		steer.Done = true
		return direction
	var turn := float(steer.Rate) * dt
	var n := a + clampf(d, -turn, turn)
	return Vector3(cos(n), 0.0, sin(n))


## The three lantern points (floor) of Kitsune-bi round `centre`, one pointing along `direction`.
static func lantern_points(centre: Vector3, direction: Vector3, radius: float) -> Array:
	var out := []
	var d := Geo.flat_unit(direction)
	for i in range(3):
		var v := d.rotated(Vector3.UP, TAU * i / 3.0) * radius
		out.append(Vector3(centre.x + v.x, Config.ARENA.FloorY, centre.z + v.z))
	return out
