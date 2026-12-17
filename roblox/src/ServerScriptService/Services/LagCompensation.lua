-- Position history for every combatant, so melee hits can be judged against where an attacker's client
-- saw its targets. Each client shows other combatants late (their round trip plus Roblox's interpolation buffer, about 0.17 s even with no ping), so a
-- swing that looked clean on the attacker's screen can miss the server's current copy of a strafing target.
-- Only positions rewind: statuses (Invulnerable, Gilded, dead) are always judged as they are now, so a
-- dodge, i-frame or death that already happened still counts. The rewind is capped at
-- Config.Combat.MaxRewind so a high-ping attacker cannot reach far into the past.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatService = require(script.Parent.CombatService)

local LagCompensation = {}

local HISTORY = 1 -- seconds of samples kept per combatant
local TELEPORT = 10 -- studs between two samples that count as a teleport (not interpolated across)

type Sample = { At: number, Position: Vector3 }
local history: { [Model]: { Sample } } = setmetatable({}, { __mode = "k" }) :: any

local function record()
	local now = os.clock()
	for model, combatant in CombatService.GetCombatants() do
		local samples = history[model]
		if not samples then
			samples = {}
			history[model] = samples
		end
		table.insert(samples, { At = now, Position = combatant.Root.Position })
		while samples[1].At < now - HISTORY do
			table.remove(samples, 1)
		end
	end
	for model in history do
		if not CombatService.Get(model) then
			history[model] = nil
		end
	end
end

-- Where the model's root was `ago` seconds ago (interpolated between samples). Falls back to the
-- current position when there is no history that far back.
function LagCompensation.PositionAt(model: Model, ago: number): Vector3?
	local combatant = CombatService.Get(model)
	if not combatant then
		return nil
	end
	local samples = history[model]
	if ago <= 0 or not samples or #samples == 0 then
		return combatant.Root.Position
	end
	local at = os.clock() - ago
	if at <= samples[1].At then
		return samples[1].Position
	end
	for i = #samples, 1, -1 do
		local sample = samples[i]
		if sample.At <= at then
			local after = samples[i + 1]
			if not after then
				return combatant.Root.Position
			end
			if (after.Position - sample.Position).Magnitude > TELEPORT then
				return if at - sample.At < after.At - at then sample.Position else after.Position
			end
			return sample.Position:Lerp(after.Position, (at - sample.At) / (after.At - sample.At))
		end
	end
	return combatant.Root.Position
end

-- The player's measured round trip in seconds (server side, so a client cannot claim more).
function LagCompensation.RoundTrip(player: Player?): number
	if not player or player.Parent ~= Players then
		return 0
	end
	local ok, ping = pcall(player.GetNetworkPing, player)
	return if ok and typeof(ping) == "number" then math.max(ping, 0) else 0
end

-- How far back the attacker saw other combatants: their round trip plus the interpolation buffer, capped.
function LagCompensation.RewindFor(player: Player?): number
	if not player then
		return 0 -- bots see the present
	end
	return math.min(LagCompensation.RoundTrip(player) + Config.Combat.InterpolationDelay, Config.Combat.MaxRewind)
end

-- How far the server's copy covered over the last `window` seconds, divided by the window (studs/s).
function LagCompensation.RecentSpeed(model: Model, window: number): number
	local combatant = CombatService.Get(model)
	local past = LagCompensation.PositionAt(model, window)
	if not combatant or not past or window <= 0 then
		return 0
	end
	local offset = combatant.Root.Position - past
	return Vector3.new(offset.X, 0, offset.Z).Magnitude / window
end

function LagCompensation.Start()
	RunService.Heartbeat:Connect(record)
end

return LagCompensation
