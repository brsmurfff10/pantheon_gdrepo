-- Per-player settings (currently keybinds). Bindings are mirrored to player attributes
-- "Keybind_<Action>" so the client applies them; clients ask for changes through
-- Remotes.SettingsAction("SetKeybind", action, keyName) or ("ResetKeybinds").
--
-- Persistence follows RatingService: off in Studio unless Config.Settings.PersistInStudio, and a
-- player whose settings failed to load is never saved this session, so an outage cannot
-- overwrite saved settings with defaults.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Keybinds = require(ReplicatedStorage.Shared.Keybinds)

local SettingsAction = ReplicatedStorage.Remotes.SettingsAction

local SettingsService = {}

local persistenceEnabled = not RunService:IsStudio() or Config.Settings.PersistInStudio
local store: DataStore? = nil
local bindings: { [Player]: { [string]: string } } = {}
local canSave: { [Player]: boolean } = {}

local function key(player: Player): string
	return "u_" .. player.UserId
end

local function apply(player: Player)
	for action, definition in Keybinds.Actions do
		player:SetAttribute(Keybinds.AttributeName(action), bindings[player][action] or definition.Default)
	end
end

local function save(player: Player)
	if not store or not canSave[player] then
		return
	end
	local data = { Keybinds = table.clone(bindings[player]) }
	local ok, err = pcall(function()
		(store :: DataStore):SetAsync(key(player), data, { player.UserId })
	end)
	if not ok then
		warn(`[SettingsService] Could not save settings for {player.Name}: {err}`)
	end
end

local function load(player: Player)
	bindings[player] = {}
	canSave[player] = false
	if store then
		local ok, result = pcall(function()
			return (store :: DataStore):GetAsync(key(player))
		end)
		if ok then
			canSave[player] = true
			local saved = typeof(result) == "table" and result.Keybinds
			if typeof(saved) == "table" then
				for action, keyName in saved do
					if typeof(action) == "string" and typeof(keyName) == "string" and Keybinds.Validate(action, keyName, bindings[player]) then
						bindings[player][action] = keyName
					end
				end
			end
		else
			warn(`[SettingsService] Could not load settings for {player.Name}; using defaults this session: {result}`)
		end
	end
	if player.Parent then
		apply(player)
	end
end

local function onAction(player: Player, kind: any, action: any, keyName: any)
	local current = bindings[player]
	if not current then
		return
	end
	if kind == "SetKeybind" and typeof(action) == "string" and typeof(keyName) == "string" then
		local ok, reason = Keybinds.Validate(action, keyName, current)
		if not ok then
			SettingsAction:FireClient(player, "Rejected", action, reason)
			return
		end
		current[action] = keyName
	elseif kind == "ResetKeybinds" then
		table.clear(current)
	else
		return
	end
	apply(player)
	save(player)
end

function SettingsService.Start()
	if persistenceEnabled then
		store = DataStoreService:GetDataStore(Config.Settings.StoreName)
	else
		print("[SettingsService] Studio session: settings are session-only (Config.Settings.PersistInStudio = false).")
	end
	SettingsAction.OnServerEvent:Connect(onAction)
	Players.PlayerAdded:Connect(load)
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		bindings[player] = nil
		canSave[player] = nil
	end)
end

return SettingsService
