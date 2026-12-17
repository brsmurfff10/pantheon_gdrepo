-- Ariadne, the Threadspinner: the geometry her server service, her client effects, the dash predictor and
-- the bots all agree on (port of pantheon/scripts/shared/ariadne_logic.gd).
-- Her planted spindles replicate as the caster attribute "Spindles". Roblox attributes cannot hold arrays,
-- so the Godot [[id, x, z], ...] list is a string here: "id,x,z;id,x,z;..." (oldest first, x/z to 2 decimals;
-- AriadneLogic.EncodeSpindles / SpindlesOf). The threads between them are derived here, so every peer strings
-- the same ones.

local Shared = script.Parent.Parent
local Config = require(Shared:WaitForChild("Config"))
local ArenaQuery = require(Shared:WaitForChild("Util"):WaitForChild("ArenaQuery"))

local AriadneLogic = {}

AriadneLogic.THREAD_HEIGHT = 1.5 -- studs above the floor a thread's sight line is tested at (and drawn near)

export type Spindle = { Id: number, Position: Vector3 }
export type Thread = { A: number, B: number, PA: Vector3, PB: Vector3, Key: string }

local function floorY(): number
	return Config.Arena.FloorY
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- A planar coordinate as the attribute stores it (so the server's own list and every client's decoded one
-- hold the very same numbers).
function AriadneLogic.Round(n: number): number
	return tonumber(string.format("%.2f", n)) :: number
end

-- The attribute value for a list of {Id, Position} (oldest first); nil for none.
function AriadneLogic.EncodeSpindles(list: { Spindle }): string?
	if #list == 0 then
		return nil
	end
	local parts = table.create(#list)
	for _, s in list do
		table.insert(parts, string.format("%d,%.2f,%.2f", s.Id, s.Position.X, s.Position.Z))
	end
	return table.concat(parts, ";")
end

-- Her live spindles from the replicated attribute: {{Id, Position}}, oldest first.
function AriadneLogic.SpindlesOf(model: Instance?): { Spindle }
	local out: { Spindle } = {}
	if typeof(model) ~= "Instance" then
		return out
	end
	local raw = (model :: Instance):GetAttribute("Spindles")
	if type(raw) ~= "string" or raw == "" then
		return out
	end
	for entry in string.gmatch(raw, "[^;]+") do
		local id, x, z = string.match(entry, "^([%-%d]+),([%-%d%.eE]+),([%-%d%.eE]+)$")
		local nid, nx, nz = tonumber(id), tonumber(x), tonumber(z)
		if nid and nx and nz then
			table.insert(out, { Id = nid, Position = Vector3.new(nx, floorY(), nz) })
		end
	end
	return out
end

-- The threads strung between spindles: every pair within `link` studs with nothing solid between them.
-- {{A, B, PA, PB, Key}} (A before B by planting order), Key = "A:B".
function AriadneLogic.Threads(spindles: { Spindle }, link: number): { Thread }
	local out: { Thread } = {}
	local lift = Vector3.new(0, AriadneLogic.THREAD_HEIGHT, 0)
	for i = 1, #spindles do
		for j = i + 1, #spindles do
			local a, b = spindles[i], spindles[j]
			local pa, pb = a.Position, b.Position
			if flat(pb - pa).Magnitude > link then
				continue
			end
			if ArenaQuery.IsBlocked(pa + lift, pb + lift) then
				continue
			end
			table.insert(out, { A = a.Id, B = b.Id, PA = pa, PB = pb, Key = `{a.Id}:{b.Id}` })
		end
	end
	return out
end

local function cross2(ox: number, oz: number, px: number, pz: number, qx: number, qz: number): number
	return (px - ox) * (qz - oz) - (pz - oz) * (qx - ox)
end

-- Whether the planar path p -> q crosses the segment a -> b (strictly: both ends on opposite sides). Returns
-- the crossing point (floor height) or nil.
function AriadneLogic.PathCrosses(p: Vector3, q: Vector3, a: Vector3, b: Vector3): Vector3?
	if flat(q - p).Magnitude < 1e-4 then
		return nil
	end
	local d1 = cross2(a.X, a.Z, b.X, b.Z, p.X, p.Z)
	local d2 = cross2(a.X, a.Z, b.X, b.Z, q.X, q.Z)
	local d3 = cross2(p.X, p.Z, q.X, q.Z, a.X, a.Z)
	local d4 = cross2(p.X, p.Z, q.X, q.Z, b.X, b.Z)
	if ((d1 > 0 and d2 < 0) or (d1 < 0 and d2 > 0)) and ((d3 > 0 and d4 < 0) or (d3 < 0 and d4 > 0)) then
		local t = d1 / (d1 - d2)
		return Vector3.new(p.X + (q.X - p.X) * t, floorY(), p.Z + (q.Z - p.Z) * t)
	end
	return nil
end

-- Planar distance from `p` to the segment a -> b.
function AriadneLogic.DistanceToSegment(p: Vector3, a: Vector3, b: Vector3): number
	local ab = flat(b - a)
	local ap = flat(p - a)
	local l2 = ab:Dot(ab)
	local t = if l2 > 1e-6 then math.clamp(ap:Dot(ab) / l2, 0, 1) else 0
	return (ap - ab * t).Magnitude
end

-- Silk Swing: where the dash goes. The spindle nearest the cursor within Swing.Range of `origin` (in sight)
-- draws her to StopShort studs before it; with none, Dash.Distance toward the cursor. Wall-clamped.
-- {Destination, Anchor (the spindle, or the far end of the plain zip), SpindleId (0: none)}.
function AriadneLogic.Swing(model: Instance?, definition, origin: Vector3, direction: Vector3, aimPoint: Vector3)
	local dash = definition.Dash
	local settings = dash.Swing
	if type(settings) ~= "table" then
		settings = {}
	end
	local range = settings.Range or 25
	local stopShort = settings.StopShort or 1.8
	local lift = Vector3.new(0, AriadneLogic.THREAD_HEIGHT, 0)
	local best: Spindle? = nil
	local bestDistance = math.huge
	for _, s in AriadneLogic.SpindlesOf(model) do
		local p = s.Position
		local reach = flat(p - origin).Magnitude
		if reach > range or reach < 2.5 then
			continue
		end
		if ArenaQuery.IsBlocked(Vector3.new(origin.X, floorY(), origin.Z) + lift, p + lift) then
			continue
		end
		local cursor = flat(p - aimPoint).Magnitude
		if cursor < bestDistance then
			best = s
			bestDistance = cursor
		end
	end
	if best then
		local to = best.Position
		local offset = flat(to - origin)
		local length = math.max(offset.Magnitude - stopShort, 0.5)
		local destination = ArenaQuery.ResolveSweep(origin, offset.Unit, length, Config.Combat.CharacterRadius)
		return { Destination = destination, Anchor = to, SpindleId = best.Id }
	end
	local heading = flat(direction)
	heading = if heading.Magnitude > 1e-4 then heading.Unit else Vector3.new(0, 0, -1)
	local destination = ArenaQuery.ResolveSweep(origin, heading, dash.Distance, Config.Combat.CharacterRadius)
	return { Destination = destination, Anchor = origin + heading * dash.Distance, SpindleId = 0 }
end

return AriadneLogic
