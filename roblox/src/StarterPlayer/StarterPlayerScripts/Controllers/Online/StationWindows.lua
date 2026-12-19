-- Pantheon Online: town station windows (vendor, stash, Agora Exchange) close when the hero walks away from the NPC /
-- station they were opened at, and never stack: opening one closes the others (bot pass 2026-12-19).
--
--   StationWindows.Opened(name, opts, close, isOpen)
--     opts = { NpcId = string?, Range = number, Slack = number?, FallbackRange = number?, OnlyNpc = boolean? }
--     The anchor is the NPC with that NpcId (tag "OnlineNpc") nearest the hero, else the nearest OnlineNpc within
--     Range + Slack, else the hero's own position (then FallbackRange applies). `close()` runs once the hero's flat
--     distance to the anchor passes Range + Slack; `isOpen()` lets the watch end when the window closes another way.
--   StationWindows.Closed(name)

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local StationWindows = {}

local NPC_TAG = "OnlineNpc"
local SLACK = 6 -- studs past the server's range before the window closes (the server re-checks every trade anyway)
local STEP = 0.3

type Watch = { Anchor: Vector3, Range: number, Close: () -> (), IsOpen: () -> boolean }

local watches: { [string]: Watch } = {}
local started = false

local function heroPosition(): Vector3?
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function flat(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function nearestNpc(from: Vector3, npcId: string?, within: number): Vector3?
	local best, bestD = nil, within
	for _, part in CollectionService:GetTagged(NPC_TAG) do
		if part:IsA("BasePart") and (npcId == nil or part:GetAttribute("NpcId") == npcId) then
			local d = flat(part.Position, from)
			if d <= bestD then
				best, bestD = part.Position, d
			end
		end
	end
	return best
end

local function ensureLoop()
	if started then
		return
	end
	started = true
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < STEP or next(watches) == nil then
			return
		end
		acc = 0
		local here = heroPosition()
		for name, watch in watches do
			local okOpen, open = pcall(watch.IsOpen)
			if not okOpen or not open then
				watches[name] = nil
			elseif here and flat(here, watch.Anchor) > watch.Range then
				watches[name] = nil
				pcall(watch.Close)
			end
		end
	end)
end

function StationWindows.Opened(name: string, opts: { [string]: any }, close: () -> (), isOpen: () -> boolean)
	-- one station window at a time
	for other, watch in watches do
		if other ~= name then
			watches[other] = nil
			pcall(watch.Close)
		end
	end
	local here = heroPosition()
	if not here then
		return
	end
	local range = tonumber(opts.Range) or 22
	local slack = tonumber(opts.Slack) or SLACK
	local anchor = (opts.NpcId and nearestNpc(here, opts.NpcId, range + slack + 10))
		or (if opts.OnlyNpc then nil else nearestNpc(here, nil, range + slack))
	local reach = range + slack
	if not anchor then
		anchor = here
		reach = tonumber(opts.FallbackRange) or reach
	end
	watches[name] = { Anchor = anchor, Range = reach, Close = close, IsOpen = isOpen }
	ensureLoop()
end

function StationWindows.Closed(name: string)
	watches[name] = nil
end

return StationWindows
