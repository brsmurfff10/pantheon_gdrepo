-- What the AI bots (BotService) can read about telegraphed danger: every warned area that is about to hit
-- (strike telegraphs, leap landings, whirlpools, a burrow surfacing, wind-ups of area casts and long cones,
-- damaging zones), as a circle that resolves at EndsAt. The handlers that warn players warn bots here too, so
-- bots dodge what a player could see coming, and nothing more. (Port of the Godot build's bot_intel.gd.)
--
-- Engine code calls Mark / MarkLane when this module exists (AbilityService, AbilityHandlers and the
-- champion services find it with script.Parent:FindFirstChild("BotIntel")). Times are os.clock().

local BotIntel = {}

export type Danger = { Id: number, Position: Vector3, Radius: number, EndsAt: number, TeamId: string }
-- Skillshot lanes being wound up (every player sees the wind-up's cast indicator): they run from the caster
-- along its live facing, so they are read from the caster each time.
export type Lane = { Id: number, Caster: Model, HalfWidth: number, Length: number, StartedAt: number, EndsAt: number, TeamId: string }

-- Spots the bots should stand IN (a raid's soak circles): Need bodies of team TeamId ("" = any) inside Radius until
-- EndsAt. BotService sends the nearest bots that are still missing.
export type Goal = { Id: number, Position: Vector3, Radius: number, Need: number, EndsAt: number, TeamId: string }

local dangers: { Danger } = {}
local lanes: { Lane } = {}
local goals: { Goal } = {}
local nextId = 0

local function teamOf(model: Model?): string
	if model and model.Parent then
		local team = model:GetAttribute("TeamId")
		return if typeof(team) == "string" then team else ""
	end
	return ""
end

-- Marks a circle of `radius` round `position` (planar) as about to be hit, for `duration` seconds, by an
-- effect of `caster`'s team (bots ignore their own team's).
function BotIntel.Mark(caster: Model?, position: Vector3, radius: number, duration: number)
	if typeof(position) ~= "Vector3" or not duration or not radius or duration <= 0 or radius <= 0 then
		return
	end
	nextId += 1
	table.insert(dangers, {
		Id = nextId,
		Position = Vector3.new(position.X, 0, position.Z),
		Radius = radius,
		EndsAt = os.clock() + duration,
		TeamId = teamOf(caster),
	})
end

-- Marks the lane of a skillshot being wound up by `caster`: `halfWidth` either side of its aim, `length`
-- long, until it releases (`duration`).
function BotIntel.MarkLane(caster: Model?, halfWidth: number, length: number, duration: number)
	if not duration or duration <= 0 or not caster or not caster.Parent then
		return
	end
	nextId += 1
	local now = os.clock()
	table.insert(lanes, {
		Id = nextId,
		Caster = caster,
		HalfWidth = halfWidth or 0,
		Length = length or 0,
		StartedAt = now,
		EndsAt = now + duration,
		TeamId = teamOf(caster),
	})
end

-- The skillshot lanes still winding up.
function BotIntel.Lanes(): { Lane }
	local now = os.clock()
	if #lanes > 0 then
		local kept = {}
		for _, lane in lanes do
			if lane.EndsAt > now and lane.Caster.Parent ~= nil then
				table.insert(kept, lane)
			end
		end
		lanes = kept
	end
	return lanes
end

-- The warned areas still pending.
function BotIntel.Dangers(): { Danger }
	local now = os.clock()
	if #dangers > 0 then
		local kept = {}
		for _, danger in dangers do
			if danger.EndsAt > now then
				table.insert(kept, danger)
			end
		end
		dangers = kept
	end
	return dangers
end

-- Marks a circle the bots of `teamId` ("" or nil: any team) should fill with `need` bodies for `duration` seconds
-- (bot pass 2026-12-19: the Halls of Erebus soak circles wiped companion groups; only players could see them).
function BotIntel.MarkGoal(teamId: string?, position: Vector3, radius: number, duration: number, need: number?)
	if typeof(position) ~= "Vector3" or not duration or not radius or duration <= 0 or radius <= 0 then
		return
	end
	nextId += 1
	table.insert(goals, {
		Id = nextId,
		Position = Vector3.new(position.X, 0, position.Z),
		Radius = radius,
		Need = math.max(math.floor(tonumber(need) or 1), 1),
		EndsAt = os.clock() + duration,
		TeamId = if typeof(teamId) == "string" then teamId else "",
	})
end

-- The goal circles still open.
function BotIntel.Goals(): { Goal }
	local now = os.clock()
	if #goals > 0 then
		local kept = {}
		for _, goal in goals do
			if goal.EndsAt > now then
				table.insert(kept, goal)
			end
		end
		goals = kept
	end
	return goals
end

-- Forgets everything (MatchService clears the arena between rounds).
function BotIntel.Clear()
	table.clear(dangers)
	table.clear(lanes)
	table.clear(goals)
end

return BotIntel
