--!strict
-- The closing storm's circle (ArenaEventService), for the server, the bots and the client. A storm is the
-- table MatchService sends in its VS AI "MatchState" as Storm: StartsAt / ClosedAt (server times,
-- workspace:GetServerTimeNow()), StartRadius / EndRadius and Centre. Before StartsAt the circle is the full
-- start radius; it shrinks evenly to the end radius by ClosedAt and stays there. nil or an empty table: no
-- storm this round.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

export type StormData = {
	StartsAt: number,
	ClosedAt: number,
	StartRadius: number,
	EndRadius: number,
	Centre: Vector3,
}

local Storm = {}

local function present(storm: any): boolean
	return type(storm) == "table" and type(storm.StartsAt) == "number" and type(storm.ClosedAt) == "number"
end

-- "" (no storm), "Waiting", "Closing" or "Closed" at server time `t`.
function Storm.Phase(storm: any, t: number): string
	if not present(storm) then
		return ""
	end
	if t < storm.StartsAt then
		return "Waiting"
	end
	return if t < storm.ClosedAt then "Closing" else "Closed"
end

-- Radius of the safe circle at server time `t`, or -1 with no storm.
function Storm.RadiusAt(storm: any, t: number): number
	if not present(storm) then
		return -1
	end
	local starts, closed = storm.StartsAt, storm.ClosedAt
	local alpha = math.clamp((t - starts) / math.max(closed - starts, 1e-3), 0, 1)
	return storm.StartRadius + (storm.EndRadius - storm.StartRadius) * alpha
end

function Storm.Centre(storm: any): Vector3
	local centre = type(storm) == "table" and storm.Centre
	return if typeof(centre) == "Vector3" then centre else Config.Arena.Center
end

-- Whether `position` is in the storm (outside the safe circle) at server time `t`. Only once it closes:
-- while Waiting nobody is outside.
function Storm.IsOutside(storm: any, position: Vector3, t: number): boolean
	local phase = Storm.Phase(storm, t)
	if phase == "" or phase == "Waiting" then
		return false
	end
	local c = Storm.Centre(storm)
	return Vector2.new(position.X - c.X, position.Z - c.Z).Magnitude > Storm.RadiusAt(storm, t)
end

return table.freeze(Storm)
