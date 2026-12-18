-- Pantheon Online networking (ONLINE.md "Remote protocol"): the OnlineEvent (server -> client, (kind, data)) and
-- OnlineAction (client -> server, (action, ...)) remotes that Main.server.lua creates in ReplicatedStorage.Remotes.
-- Every Online service talks to clients through this module.
--
-- Dispatch: services register the actions they handle with On(action, fn); several services may register the same
-- action (GetState is answered by ProfileService and InventoryService) and each handler runs in its own thread,
-- pcall'd, so one failure can't block the rest. Actions nobody registered are ignored. Actions whose name starts
-- with "Debug" are dropped outside Studio here, before any handler sees them (handlers check again).
-- Rate limit: one token per OnlineAction call from a token bucket per player (Config.Online.ActionRate per second,
-- burst Config.Online.ActionBurst: 20 / 40), like MatchService's takeActionToken. Calls over the limit are dropped.
-- Every call also spends from the player's global remote budget (Services/RemoteGuard.lua, shared by all remotes).
-- Arguments: at most MAX_ARGS (16) per call, and string arguments longer than MAX_ARG_STRING (2000) drop the call;
-- tables are passed through (handlers validate their shape).
--
-- Arrays sent to clients must not have nil holes (remotes cut or mangle sparse tables): services send fixed-length
-- arrays with `false` in empty places instead (see InventoryService).
--
-- API:
--   OnlineNet.Fire(player, kind, data)            OnlineEvent to one player (no-op if they left)
--   OnlineNet.FireAll(kind, data)                 OnlineEvent to everyone
--   OnlineNet.Toast(player, text, kind?)          Fire(player, "Toast", { Text, Kind = "Info"|"Warn"|"Loot"|"Level" })
--   OnlineNet.On(action, fn(player, ...)) -> { Disconnect }
--   OnlineNet.Lazy(path) -> () -> module?         lazy, pcall'd require of a module under ServerScriptService.Services
--                                                 ("Online/ItemService", "CombatService", "Trials/MobService"); warns
--                                                 once and caches the failure
--   Argument checks (client values; NaN and infinities are never valid numbers):
--   OnlineNet.IsNumber(v, min?, max?) -> boolean  finite number in [min, max]
--   OnlineNet.IsInt(v, min?, max?) -> boolean     integer in [min, max]
--   OnlineNet.IsString(v, maxLen?, minLen?) -> boolean   (maxLen defaults to 64, minLen to 1)
--   OnlineNet.IsOneOf(v, set) -> boolean          set: an array of allowed values or a { [value] = true } table
--   OnlineNet.IsStudio: boolean
--   OnlineNet.Start()                             connects OnlineAction (idempotent)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local RemoteGuard = require(script.Parent.Parent.RemoteGuard)

local settings = (Config :: any).Online or {}
local ACTION_RATE = settings.ActionRate or 20
local ACTION_BURST = settings.ActionBurst or 40
local MAX_ACTION_LENGTH = 40
local MAX_ARGS = 16
local MAX_ARG_STRING = 2000

local OnlineNet = {}
OnlineNet.IsStudio = RunService:IsStudio()

type Handler = (Player, ...any) -> ()

local handlers: { [string]: { [any]: Handler } } = {}
local buckets: { [Player]: { Tokens: number, Last: number } } = {}
local started = false
local eventRemote: RemoteEvent? = nil
local actionRemote: RemoteEvent? = nil

local function remote(name: string): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes") or ReplicatedStorage:WaitForChild("Remotes", 10)
	local found = remotes and (remotes:FindFirstChild(name) or remotes:WaitForChild(name, 10))
	return if found and found:IsA("RemoteEvent") then found else nil
end

local function getEventRemote(): RemoteEvent?
	if not eventRemote then
		eventRemote = remote("OnlineEvent")
		if not eventRemote then
			warn("[OnlineNet] ReplicatedStorage.Remotes.OnlineEvent not found; Online events are not sent.")
		end
	end
	return eventRemote
end

function OnlineNet.Fire(player: Player, kind: string, data: any)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent ~= Players then
		return
	end
	local r = getEventRemote()
	if r then
		r:FireClient(player, kind, data)
	end
end

function OnlineNet.FireAll(kind: string, data: any)
	local r = getEventRemote()
	if r then
		r:FireAllClients(kind, data)
	end
end

function OnlineNet.Toast(player: Player, text: string, kind: string?)
	OnlineNet.Fire(player, "Toast", { Text = text, Kind = kind or "Info" })
end

function OnlineNet.On(action: string, fn: Handler)
	assert(type(action) == "string" and type(fn) == "function", "OnlineNet.On(action: string, fn: function)")
	local list = handlers[action]
	if not list then
		list = {}
		handlers[action] = list
	end
	local key = {}
	list[key] = fn
	return {
		Disconnect = function()
			list[key] = nil
		end,
	}
end

-- Lazy requires ----------------------------------------------------------------------------------------------

local warnedLazy: { [string]: boolean } = {}

function OnlineNet.Lazy(path: string): () -> any
	local cached: any = nil
	local failed = false
	return function()
		if cached ~= nil then
			return cached
		end
		if failed then
			return nil
		end
		local ok, result = pcall(function()
			local node: Instance = script.Parent.Parent -- ServerScriptService.Services
			for part in string.gmatch(path, "[^/]+") do
				local child = node:FindFirstChild(part)
				if not child then
					error(`{path} not found`)
				end
				node = child
			end
			return require(node :: ModuleScript)
		end)
		if ok and type(result) == "table" then
			cached = result
			return result
		end
		failed = true
		if not warnedLazy[path] then
			warnedLazy[path] = true
			warn(`[OnlineNet] Optional module {path} unavailable: {result}`)
		end
		return nil
	end
end

-- Argument checks --------------------------------------------------------------------------------------------

function OnlineNet.IsNumber(v: any, min: number?, max: number?): boolean
	if typeof(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return false
	end
	return (min == nil or v >= min) and (max == nil or v <= max)
end

function OnlineNet.IsInt(v: any, min: number?, max: number?): boolean
	return OnlineNet.IsNumber(v, min, max) and v % 1 == 0
end

function OnlineNet.IsString(v: any, maxLen: number?, minLen: number?): boolean
	if typeof(v) ~= "string" then
		return false
	end
	local n = #v
	return n >= (minLen or 1) and n <= (maxLen or 64) and utf8.len(v) ~= nil
end

function OnlineNet.IsOneOf(v: any, set: { [any]: any }): boolean
	if v == nil then
		return false
	end
	if set[v] == true then
		return true
	end
	for _, allowed in ipairs(set) do
		if allowed == v then
			return true
		end
	end
	return false
end

-- Dispatch ---------------------------------------------------------------------------------------------------

local function takeToken(player: Player): boolean
	local t = os.clock()
	local bucket = buckets[player]
	if not bucket then
		bucket = { Tokens = ACTION_BURST, Last = t }
		buckets[player] = bucket
	end
	bucket.Tokens = math.min(bucket.Tokens + (t - bucket.Last) * ACTION_RATE, ACTION_BURST)
	bucket.Last = t
	if bucket.Tokens < 1 then
		return false
	end
	bucket.Tokens -= 1
	return true
end

local function onAction(player: Player, action: any, ...)
	if not RemoteGuard.Take(player) or not takeToken(player) then
		return
	end
	local n = select("#", ...)
	if n > MAX_ARGS then
		return
	end
	for i = 1, n do
		local v = select(i, ...)
		if type(v) == "string" and #v > MAX_ARG_STRING then
			return
		end
	end
	if typeof(action) ~= "string" or #action == 0 or #action > MAX_ACTION_LENGTH then
		return
	end
	if string.sub(action, 1, 5) == "Debug" and not OnlineNet.IsStudio then
		return
	end
	local list = handlers[action]
	if not list then
		return -- unknown action (or its service isn't loaded): ignored
	end
	local args = table.pack(...)
	for _, fn in list do
		task.spawn(function()
			local ok, err = pcall(fn, player, table.unpack(args, 1, args.n))
			if not ok then
				warn(`[OnlineNet] {action} handler failed for {player.Name}: {err}`)
			end
		end)
	end
end

function OnlineNet.Start()
	if started then
		return
	end
	started = true
	actionRemote = remote("OnlineAction")
	if actionRemote then
		actionRemote.OnServerEvent:Connect(onAction)
	else
		warn("[OnlineNet] ReplicatedStorage.Remotes.OnlineAction not found; Online actions are ignored this session.")
	end
	getEventRemote()
	Players.PlayerRemoving:Connect(function(player)
		buckets[player] = nil
	end)
end

return OnlineNet
