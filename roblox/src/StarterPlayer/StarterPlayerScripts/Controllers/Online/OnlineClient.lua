-- Pantheon Online (ONLINE.md "Remote protocol"): the client end of the OnlineEvent / OnlineAction remotes. Every other
-- Online controller reads through it.
--  * Get(kind)            the latest data of a state kind: Profile, Character, Inventory, Stash, Zone, WorldState
--  * Changed              Signal (kind, data) for EVERY OnlineEvent (state kinds and one-shots such as LootDrop,
--                         LootGone, XpGain, LevelUp, Toast), plus ("InWorld", boolean) when the world flag flips
--  * Send(action, ...)    OnlineAction:FireServer; queued (briefly) until the remote exists
--  * InWorld()            the server-set player attribute InWorld (WorldState.InWorld until it replicates)
-- Studio: OnlineClient.Inject(kind, data) fakes an OnlineEvent from the command bar (screens can be checked with no
-- server Online services).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

local OnlineClient = {}
OnlineClient.Changed = Signal.new()

local player = Players.LocalPlayer

local STATE_KINDS = { Profile = true, Character = true, Inventory = true, Stash = true, Zone = true, WorldState = true, Abilities = true, Quests = true, Discovery = true }
local QUEUE_LIMIT = 20

local state: { [string]: any } = {}
local actionRemote: RemoteEvent? = nil
local queue: { { any } } = {}
local lastInWorld = false
local started = false

function OnlineClient.Get(kind: string): any
	return state[kind]
end

function OnlineClient.InWorld(): boolean
	local attribute = player:GetAttribute("InWorld")
	if attribute ~= nil then
		return attribute == true
	end
	local world = state.WorldState
	return type(world) == "table" and world.InWorld == true
end

-- Whether the server's Online remotes exist (the Online services are optional during wave 1).
function OnlineClient.Ready(): boolean
	return actionRemote ~= nil
end

function OnlineClient.Send(action: string, ...)
	if actionRemote then
		actionRemote:FireServer(action, ...)
	elseif #queue < QUEUE_LIMIT then
		table.insert(queue, table.pack(action, ...))
	end
end

local function checkInWorld()
	local now = OnlineClient.InWorld()
	if now ~= lastInWorld then
		lastInWorld = now
		OnlineClient.Changed:Fire("InWorld", now)
	end
end

local function onEvent(kind: any, data: any)
	if typeof(kind) ~= "string" then
		return
	end
	if type(data) ~= "table" then
		data = {}
	end
	if STATE_KINDS[kind] then
		state[kind] = data
	end
	-- Fold the one-shots into the state they change, so Get stays current between full updates.
	local character = state.Character
	if kind == "LevelUp" and type(character) == "table" then
		character.Level = data.Level or character.Level
		if type(data.Stats) == "table" then
			character.Stats = data.Stats
		end
		if tonumber(data.XpToNext) then
			character.XpToNext = data.XpToNext
		end
		character.Xp = tonumber(data.Xp) or 0
	elseif kind == "XpGain" and type(character) == "table" and tonumber(data.Amount) then
		character.Xp = (tonumber(character.Xp) or 0) + tonumber(data.Amount)
	elseif kind == "Inventory" and tonumber(data.Gold) then
		if type(character) == "table" then
			character.Gold = data.Gold
		end
		if type(state.Profile) == "table" then
			state.Profile.Gold = data.Gold
		end
	end
	OnlineClient.Changed:Fire(kind, data)
	if kind == "WorldState" then
		checkInWorld()
	end
end

-- Studio / previews: behave as if the server sent this event.
function OnlineClient.Inject(kind: string, data: any)
	onEvent(kind, data)
end

function OnlineClient.Start()
	if started then
		return
	end
	started = true
	lastInWorld = OnlineClient.InWorld()
	player:GetAttributeChangedSignal("InWorld"):Connect(checkInWorld)
	-- The remotes come from Main.server.lua (only when the Online services start): never block the client on them.
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes", 60)
		if not remotes then
			return
		end
		local event = remotes:FindFirstChild("OnlineEvent") or remotes:WaitForChild("OnlineEvent", 60)
		if event and event:IsA("RemoteEvent") then
			event.OnClientEvent:Connect(onEvent)
		end
		local action = remotes:FindFirstChild("OnlineAction") or remotes:WaitForChild("OnlineAction", 30)
		if action and action:IsA("RemoteEvent") then
			actionRemote = action
			local pending = queue
			queue = {}
			for _, entry in pending do
				action:FireServer(table.unpack(entry, 1, entry.n))
			end
		end
	end)
end

return OnlineClient
