-- Per-player settings: keybinds, the control scheme, and (wave 4, ONLINE.md "Wave 4" stream F) the audio, graphics,
-- camera and gameplay options of the settings window (Shared/SettingsSchema).
--
-- Keybinds are mirrored to player attributes "Keybind_<Action>" so the client applies them; clients ask for changes
-- through Remotes.SettingsAction:
--   ("SetKeybind", action, keyName, swap?)  swap = true moves the action already on that key to this action's old key
--   ("ResetKeybinds")
--   ("SetControlScheme", scheme)            "Action" (WASD + mouse, default) | "Click" (click-to-move); mirrored to the
--                                            player attribute "ControlScheme". Resetting keybinds leaves it alone.
--   ("SetPrefs", values, device)            values = { [key] = value } (any subset; SettingsSchema validates each,
--                                            unknown keys dropped); device = "Desktop" | "Touch" for the Device-scope
--                                            (graphics) keys. Prefs are mirrored to the attribute "SettingsPrefs" (JSON
--                                            { Prefs = {...}, Graphics = { Desktop = {...}, Touch = {...} } }), which the
--                                            client's GraphicsSettings reads on join; Server = true keys are also mirrored
--                                            to "Pref_<Key>" (e.g. Pref_AutoLootGold, read by LootService).
--   ("ResetPrefs", tab?)                    clears the saved prefs of one settings tab (or all)
-- The server answers a refused keybind with SettingsAction:FireClient(player, "Rejected", action, reason, otherAction?).
--
-- Saved (DataStore Config.Settings.StoreName, key u_<UserId>):
--   { Keybinds = { [action] = keyName }, ControlScheme = "Click"?, Prefs = { [key] = value },
--     Graphics = { Desktop = { [key] = value }, Touch = { ... } } }
-- Keybind / scheme changes save at once; prefs (sliders) save at most every PREF_SAVE_DELAY seconds and on leaving.
--
-- Persistence follows RatingService: off in Studio unless Config.Settings.PersistInStudio, and a
-- player whose settings failed to load is never saved this session, so an outage cannot
-- overwrite saved settings with defaults.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local DataStoreService = game:GetService("DataStoreService")
local DataStores = require(script.Parent.DataStores)
local RemoteGuard = require(script.Parent.RemoteGuard) -- the global per-player remote budget (ONLINE.md "Launch readiness")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Keybinds = require(ReplicatedStorage.Shared.Keybinds)
local SettingsSchema = require(ReplicatedStorage.Shared.SettingsSchema)

local SettingsAction = ReplicatedStorage.Remotes.SettingsAction

local SettingsService = {}

local persistenceEnabled = not RunService:IsStudio() or Config.Settings.PersistInStudio
local store: DataStore? = nil
local bindings: { [Player]: { [string]: string } } = {}
local canSave: { [Player]: boolean } = {}
local schemes: { [Player]: string } = {}
local prefs: { [Player]: { [string]: any } } = {}
local graphics: { [Player]: { [string]: { [string]: any } } } = {}
local prefsDirty: { [Player]: boolean } = {}
local saveScheduled: { [Player]: boolean } = {}
local prefRequests: { [Player]: { Window: number, Count: number } } = {}
local lastKeybindSave: { [Player]: number } = {}

local CONTROL_SCHEMES = { Action = true, Click = true }
local DEFAULT_SCHEME = "Action"
local PREF_SAVE_DELAY = 8 -- s
local MAX_PREFS_JSON = 3000 -- characters of the mirrored attribute (far above the full schema)
local PREF_REQUESTS_PER_WINDOW = 12
local PREF_WINDOW = 2 -- s
local KEYBIND_SAVE_GAP = 6 -- s: keybind / scheme changes closer together than this are batched like prefs (DataStore budget)

local function key(player: Player): string
	return "u_" .. player.UserId
end

local function prefsJson(player: Player): string
	local ok, text = pcall(HttpService.JSONEncode, HttpService, { Prefs = prefs[player] or {}, Graphics = graphics[player] or {} })
	return if ok then text else "{}"
end

local function applyPrefs(player: Player)
	player:SetAttribute("SettingsPrefs", prefsJson(player))
	local account = prefs[player] or {}
	for _, setting in SettingsSchema.List do
		if setting.Server then
			local value = account[setting.Key]
			player:SetAttribute("Pref_" .. setting.Key, if value == nil then setting.Default else value)
		end
	end
end

local function apply(player: Player)
	for action, definition in Keybinds.Actions do
		player:SetAttribute(Keybinds.AttributeName(action), bindings[player][action] or definition.Default)
	end
	player:SetAttribute("ControlScheme", schemes[player] or DEFAULT_SCHEME)
	applyPrefs(player)
end

local function save(player: Player)
	if not store or not canSave[player] or not bindings[player] then
		return
	end
	prefsDirty[player] = nil
	local data = {
		Keybinds = table.clone(bindings[player]),
		ControlScheme = schemes[player],
		Prefs = table.clone(prefs[player] or {}),
		Graphics = {
			Desktop = table.clone((graphics[player] or {}).Desktop or {}),
			Touch = table.clone((graphics[player] or {}).Touch or {}),
		},
	}
	local ok, err = pcall(function()
		(store :: DataStore):SetAsync(key(player), data, { player.UserId })
	end)
	if not ok then
		warn(`[SettingsService] Could not save settings for {player.Name}: {err}`)
	end
end

-- Saves the prefs a little later, batching a burst of slider changes into one write.
local function scheduleSave(player: Player)
	prefsDirty[player] = true
	if saveScheduled[player] or not store then
		return
	end
	saveScheduled[player] = true
	task.delay(PREF_SAVE_DELAY, function()
		saveScheduled[player] = nil
		if prefsDirty[player] and player.Parent then
			save(player)
		end
	end)
end

local function loadPrefs(player: Player, result: any)
	local saved = typeof(result) == "table" and result.Prefs
	prefs[player] = SettingsSchema.SanitizeTable(saved, "Account")
	local savedGraphics = typeof(result) == "table" and result.Graphics
	graphics[player] = {}
	for device in SettingsSchema.Devices do
		local values = typeof(savedGraphics) == "table" and savedGraphics[device]
		graphics[player][device] = SettingsSchema.SanitizeTable(values, "Device")
	end
end

local function load(player: Player)
	bindings[player] = {}
	canSave[player] = false
	loadPrefs(player, nil)
	if store then
		local ok, result = pcall(function()
			return (store :: DataStore):GetAsync(key(player))
		end)
		if ok then
			canSave[player] = true
			local scheme = typeof(result) == "table" and result.ControlScheme
			if typeof(scheme) == "string" and CONTROL_SCHEMES[scheme] then
				schemes[player] = scheme
			end
			local saved = typeof(result) == "table" and result.Keybinds
			if typeof(saved) == "table" then
				local overrides = {}
				for action, keyName in saved do
					if typeof(action) == "string" and typeof(keyName) == "string" then
						overrides[action] = keyName
					end
				end
				-- drops unknown actions, reserved keys and clashes (saves from before an action existed)
				bindings[player] = Keybinds.Sanitize(overrides)
			end
			loadPrefs(player, result)
		else
			warn(`[SettingsService] Could not load settings for {player.Name}; using defaults this session: {result}`)
		end
	end
	if player.Parent then
		apply(player)
	end
end

local function reject(player: Player, action: string, reason: string?, other: string?)
	SettingsAction:FireClient(player, "Rejected", action, reason or "Not allowed", other)
end

local function setKeybind(player: Player, current: { [string]: string }, action: string, keyName: string, swap: boolean): boolean
	if not Keybinds.Actions[action] then
		reject(player, action, "Unknown action")
		return false
	end
	local bindable, reason = Keybinds.Bindable(keyName)
	if not bindable then
		reject(player, action, reason)
		return false
	end
	local effective = Keybinds.Effective(current)
	if effective[action] == keyName then
		return false
	end
	local other = Keybinds.ConflictFor(action, keyName, effective)
	local candidate = table.clone(current)
	candidate[action] = keyName
	if other then
		if not swap then
			reject(player, action, Keybinds.KeyText(keyName) .. " is already bound to " .. Keybinds.Actions[other].Label, other)
			return false
		end
		candidate[other] = effective[action] -- the action's old key
	end
	-- the result must be clash-free (a swap can still collide with a third action)
	local final = Keybinds.Effective(candidate)
	for _, name in Keybinds.Order do
		if Keybinds.ConflictFor(name, final[name], final) then
			reject(player, action, "That swap would clash with " .. Keybinds.Actions[name].Label)
			return false
		end
	end
	-- store only real overrides
	for name, bound in candidate do
		if Keybinds.Actions[name] and Keybinds.Actions[name].Default == bound then
			candidate[name] = nil
		end
	end
	table.clear(current)
	for name, bound in candidate do
		current[name] = bound
	end
	return true
end

local function setPrefs(player: Player, values: any, device: any): boolean
	if typeof(values) ~= "table" then
		return false
	end
	-- a cheap flood guard (the client batches slider drags already)
	local now = os.clock()
	local window = prefRequests[player]
	if not window or now - window.Window > PREF_WINDOW then
		window = { Window = now, Count = 0 }
		prefRequests[player] = window
	end
	window.Count += 1
	if window.Count > PREF_REQUESTS_PER_WINDOW then
		return false
	end
	local count = 0
	for _ in values do
		count += 1
		if count > 64 then
			return false
		end
	end
	local account = prefs[player]
	local deviceName = if typeof(device) == "string" and SettingsSchema.Devices[device] then device else nil
	local changed = false
	for settingKey, value in values do
		local setting = typeof(settingKey) == "string" and SettingsSchema.ByKey[settingKey]
		if setting then
			local clean = SettingsSchema.Sanitize(settingKey, value)
			if clean ~= nil then
				local target = if setting.Scope == "Account" then account elseif deviceName then graphics[player][deviceName] else nil
				if target and target[settingKey] ~= clean then
					target[settingKey] = clean
					changed = true
				end
			end
		end
	end
	if changed and #prefsJson(player) > MAX_PREFS_JSON then
		-- cannot happen with the schema's keys; refuse rather than save something oversized
		loadPrefs(player, nil)
		return false
	end
	return changed
end

local function resetPrefs(player: Player, tab: any)
	for _, setting in SettingsSchema.List do
		if tab == nil or setting.Tab == tab then
			prefs[player][setting.Key] = nil
			for device in SettingsSchema.Devices do
				graphics[player][device][setting.Key] = nil
			end
		end
	end
end

local function onAction(player: Player, kind: any, action: any, keyName: any, extra: any)
	local current = bindings[player]
	if not current then
		return
	end
	if kind == "SetKeybind" and typeof(action) == "string" and typeof(keyName) == "string" then
		if not setKeybind(player, current, action, keyName, extra == true) then
			return
		end
	elseif kind == "ResetKeybinds" then
		table.clear(current)
	elseif kind == "SetControlScheme" and typeof(action) == "string" and CONTROL_SCHEMES[action] then
		if schemes[player] == action or (schemes[player] == nil and action == DEFAULT_SCHEME) then
			return
		end
		schemes[player] = if action == DEFAULT_SCHEME then nil else action
	elseif kind == "SetPrefs" then
		if setPrefs(player, action, keyName) then
			applyPrefs(player)
			scheduleSave(player)
		end
		return
	elseif kind == "ResetPrefs" and (action == nil or (typeof(action) == "string" and table.find(SettingsSchema.Tabs, action))) then
		resetPrefs(player, action)
		applyPrefs(player)
		scheduleSave(player)
		return
	else
		return
	end
	apply(player)
	local now = os.clock()
	if now - (lastKeybindSave[player] or -math.huge) >= KEYBIND_SAVE_GAP then
		lastKeybindSave[player] = now
		save(player)
	else
		scheduleSave(player) -- saved a little later (and on leaving), never one write per click
	end
end

function SettingsService.Start()
	if persistenceEnabled then
		store = DataStores.ForceGet(Config.Settings.StoreName) -- "_Studio" in Studio
	else
		print("[SettingsService] Studio session: settings are session-only (Config.Settings.PersistInStudio = false).")
	end
	SettingsAction.OnServerEvent:Connect(RemoteGuard.Wrap("SettingsAction", onAction))
	Players.PlayerAdded:Connect(load)
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		if prefsDirty[player] then
			save(player)
		end
		bindings[player] = nil
		canSave[player] = nil
		schemes[player] = nil
		prefs[player] = nil
		graphics[player] = nil
		prefsDirty[player] = nil
		saveScheduled[player] = nil
		prefRequests[player] = nil
		lastKeybindSave[player] = nil
	end)
	game:BindToClose(function()
		if not store then
			return
		end
		local pending = 0
		for player, dirty in prefsDirty do
			if dirty then
				pending += 1
				task.spawn(save, player)
			end
		end
		if pending > 0 then
			task.wait(2)
		end
	end)
end

return SettingsService
