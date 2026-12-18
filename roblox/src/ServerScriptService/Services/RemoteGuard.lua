--!strict
-- RemoteGuard: one per-player budget shared by every client -> server remote (ONLINE.md "Launch readiness"). Each
-- remote keeps its own finer limit (OnlineNet's 20/s OnlineAction bucket, MatchService's action tokens, ...); this
-- is the outer wall: a token bucket of Config.Security.RemoteRate per second (burst RemoteBurst) across ALL of a
-- player's remote calls, so a client can't flood the server by spreading spam over several remotes.
-- Calls over the budget are dropped. A player who keeps flooding (FloodKick drops within FloodWindow seconds) is
-- kicked in live servers (Studio only warns), since no real client sends that many.
--
-- API:
--   RemoteGuard.Take(player, cost?) -> boolean           spends `cost` (1) tokens; false = drop the call
--   RemoteGuard.Wrap(remoteName, fn) -> fn               an OnServerEvent handler that checks Take first (and that
--                                                        the sender is a Player)
--   RemoteGuard.Stats() -> { [userId] = { Tokens, Drops } }   (debug)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)

local security = (Config :: any).Security or {}
local RATE = security.RemoteRate or 60
local BURST = security.RemoteBurst or 120
local FLOOD_KICK = security.FloodKick or 600
local FLOOD_WINDOW = security.FloodWindow or 10
local IS_STUDIO = RunService:IsStudio()

local RemoteGuard = {}

type Bucket = { Tokens: number, Last: number, Drops: number, WindowStart: number, Warned: boolean }
local buckets: { [Player]: Bucket } = {}

function RemoteGuard.Take(player: Player, cost: number?): boolean
	local t = os.clock()
	local bucket = buckets[player]
	if not bucket then
		bucket = { Tokens = BURST, Last = t, Drops = 0, WindowStart = t, Warned = false }
		buckets[player] = bucket
	end
	bucket.Tokens = math.min(bucket.Tokens + (t - bucket.Last) * RATE, BURST)
	bucket.Last = t
	local spend = cost or 1
	if bucket.Tokens >= spend then
		bucket.Tokens -= spend
		return true
	end
	if t - bucket.WindowStart > FLOOD_WINDOW then
		bucket.WindowStart = t
		bucket.Drops = 0
	end
	bucket.Drops += 1
	if bucket.Drops >= FLOOD_KICK then
		bucket.Drops = 0
		if IS_STUDIO then
			if not bucket.Warned then
				bucket.Warned = true
				warn(`[RemoteGuard] {player.Name} is flooding remotes (would be kicked in a live server).`)
			end
		else
			warn(`[RemoteGuard] Kicking {player.Name} ({player.UserId}) for flooding remotes.`)
			player:Kick("Too many requests. Please rejoin.")
		end
	end
	return false
end

function RemoteGuard.Wrap(_remoteName: string, fn: (Player, ...any) -> ()): (Player, ...any) -> ()
	return function(player: Player, ...)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		if not RemoteGuard.Take(player) then
			return
		end
		fn(player, ...)
	end
end

function RemoteGuard.Stats(): { [number]: { Tokens: number, Drops: number } }
	local out = {}
	for player, bucket in buckets do
		out[player.UserId] = { Tokens = math.floor(bucket.Tokens), Drops = bucket.Drops }
	end
	return out
end

Players.PlayerRemoving:Connect(function(player)
	buckets[player] = nil
end)

return RemoteGuard
