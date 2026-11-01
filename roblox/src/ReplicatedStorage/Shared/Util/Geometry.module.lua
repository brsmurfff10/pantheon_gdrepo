--!strict
-- Small planar geometry helpers used by both client (aiming) and server (validation).

local Geometry = {}

function Geometry.Flatten(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Returns where a ray meets the horizontal plane y = planeY, or nil if it never does.
function Geometry.IntersectRayWithPlaneY(origin: Vector3, direction: Vector3, planeY: number): Vector3?
	if math.abs(direction.Y) < 1e-6 then
		return nil
	end
	local t = (planeY - origin.Y) / direction.Y
	if t < 0 then
		return nil
	end
	return origin + direction * t
end

-- Playable footprint test: rectangle with chamfered corners, centred on region.Center (Config.Arena
-- or Config.Lobby).
function Geometry.IsInsideArena(position: Vector3, arena: { Center: Vector3?, HalfSizeX: number, HalfSizeZ: number, CornerCut: number }): boolean
	local center = arena.Center or Vector3.zero
	local ax, az = math.abs(position.X - center.X), math.abs(position.Z - center.Z)
	return ax <= arena.HalfSizeX
		and az <= arena.HalfSizeZ
		and ax + az <= arena.HalfSizeX + arena.HalfSizeZ - arena.CornerCut
end

-- Planar swept-circle test. Returns the distance along `direction` (unit, planar) at which a point
-- travelling from `origin` first comes within `radius` of `center`, or nil if not within `length`.
function Geometry.SweepCircle(origin: Vector3, direction: Vector3, length: number, center: Vector3, radius: number): number?
	local fx, fz = origin.X - center.X, origin.Z - center.Z
	local c = fx * fx + fz * fz - radius * radius
	if c <= 0 then
		return 0
	end
	local b = fx * direction.X + fz * direction.Z
	local discriminant = b * b - c
	if discriminant < 0 then
		return nil
	end
	local t = -b - math.sqrt(discriminant)
	if t < 0 or t > length then
		return nil
	end
	return t
end

return Geometry
