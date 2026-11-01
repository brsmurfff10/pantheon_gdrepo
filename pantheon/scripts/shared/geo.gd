class_name Geo
## Small planar geometry helpers used by both client (aiming) and server (validation).


static func flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


## Planar unit vector, or fallback when too short to have a direction.
static func flat_unit(v: Vector3, fallback := Vector3.FORWARD) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	return f.normalized() if f.length() > 0.01 else fallback


## Where a ray meets the plane y = plane_y, or null.
static func ray_plane_y(origin: Vector3, direction: Vector3, plane_y: float):
	if absf(direction.y) < 1e-6:
		return null
	var t := (plane_y - origin.y) / direction.y
	if t < 0.0:
		return null
	return origin + direction * t


## Playable footprint test: rectangle with chamfered corners (Config.ARENA / LOBBY / PRACTICE).
static func inside_region(position: Vector3, region: Dictionary) -> bool:
	var center: Vector3 = region.Center
	var ax := absf(position.x - center.x)
	var az := absf(position.z - center.z)
	return ax <= region.HalfSizeX and az <= region.HalfSizeZ \
		and ax + az <= region.HalfSizeX + region.HalfSizeZ - region.CornerCut


## Planar swept circle: the distance along `direction` (planar unit) at which a point travelling from
## `origin` first comes within `radius` of `center`, or -1 if not within `length`.
static func sweep_circle(origin: Vector3, direction: Vector3, length: float, center: Vector3, radius: float) -> float:
	var fx := origin.x - center.x
	var fz := origin.z - center.z
	var c := fx * fx + fz * fz - radius * radius
	if c <= 0.0:
		return 0.0
	var b := fx * direction.x + fz * direction.z
	var discriminant := b * b - c
	if discriminant < 0.0:
		return -1.0
	var t := -b - sqrt(discriminant)
	if t < 0.0 or t > length:
		return -1.0
	return t


## Planar unit vector rotated from +X by `angle` (radians), as math.atan2(z, x) angles in the Roblox code.
static func from_angle(angle: float) -> Vector3:
	return Vector3(cos(angle), 0.0, sin(angle))
