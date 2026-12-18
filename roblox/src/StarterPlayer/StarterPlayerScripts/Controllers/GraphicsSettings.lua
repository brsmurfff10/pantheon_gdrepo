-- The player's client settings (ONLINE.md "Wave 4", stream F, the GraphicsSettings contract): graphics, plus the audio,
-- camera and gameplay options of the settings window (Controllers/SettingsUi). Keys and ranges: Shared/SettingsSchema.
--
-- API (client):
--   GraphicsSettings.Get(key) -> value            e.g. Get("Weather") -> 0..1, Get("Shadows") -> boolean
--   GraphicsSettings.Set(key, value)              validated; applies at once and is saved (batched) through
--                                                 SettingsService ("SetPrefs"). Setting Quality applies its preset;
--                                                 changing one of a preset's options makes Quality "Custom".
--   GraphicsSettings.Changed                      Signal (key, value), fired for every changed key
--   GraphicsSettings.Watch(key, fn) -> connection  fn(value) now and on every change
--   GraphicsSettings.Default(key)  .Reset(tab?)  .Device() -> "Desktop" | "Touch"
--   GraphicsSettings.Start()                      idempotent (MenuController starts it too, so it runs early)
-- Graphics keys (contract): Quality ("Low" | "Medium" | "High" | "Ultra" | "Custom"), Shadows, PostFX, Bloom,
-- Weather (0..1), AmbientLife, Foliage (0..1), Nameplates, MobNameplates, DamageNumbers, ScreenShake (0..1), UiScale.
--
-- Defaults: graphics come from a quick auto-detect (Roblox's own quality slider when the player has set it, else Medium
-- on touch-only devices, High elsewhere) and are saved per device class, so a phone keeps its own preset.
--
-- Applied here, so most systems need no code of their own:
--   * player attributes (local only): Gfx_<Key> for every graphics key; ScreenShake (CameraController,
--     CombatFeelController), DamageNumbers (CombatFeelController), UiScale (UiKit.AutoScale), CameraZoom
--     (CameraController), Volume_Master / Music / Ambience / SFX / UI, Audio_MuteUnfocused, Audio_CombatMusic
--     (SoundController), Pref_QuestTrail, Pref_TutorialTips, Pref_ChatBubbles, Pref_RaidTimers, Pref_ReadyCheckSound, Pref_ExchangeConfirmBuy. (Pref_AutoLootGold, Pref_ExchangeSaleAlerts is set by the server.)
--   * Lighting: Shadows off forces Lighting.GlobalShadows off; Bloom off disables BloomEffects; PostFX off disables
--     SunRays and DepthOfField effects (in Lighting or the camera). Re-forced if a lighting script turns them back on,
--     and restored when the option is turned back on. Colour correction is the art direction and is never touched.
--   * Chat bubbles: TextChatService's BubbleChatConfiguration.Enabled.
-- Readers elsewhere: Weather.lua (Gfx_Weather density), AmbientLife.lua (Gfx_AmbientLife, Gfx_Foliage), Nameplates.lua
-- (Gfx_Nameplates), Environment.lua / Occluder / MobPlates / QuestGuide (Get or the attributes).

local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SettingsSchema = require(Shared:WaitForChild("SettingsSchema"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

local GraphicsSettings = {}
GraphicsSettings.Changed = Signal.new()

local player = Players.LocalPlayer
local SAVE_DELAY = 0.8 -- s after the last change before the batch goes to the server

local values: { [string]: any } = {}
local defaults: { [string]: any } = {}
local edited: { [string]: boolean } = {} -- keys changed here this session (the server's echo must not undo them)
local pending: { [string]: any } = {}
local saveQueued = false
local initialised = false
local started = false
local device = "Desktop"

-- attribute mirrors other than Gfx_<Key>
local MIRRORS: { [string]: string } = {
	ScreenShake = "ScreenShake",
	DamageNumbers = "DamageNumbers",
	UiScale = "UiScale",
	CameraZoom = "CameraZoom",
	FreeLookCamera = "FreeLookCamera",
	MasterVolume = "Volume_Master",
	MusicVolume = "Volume_Music",
	AmbienceVolume = "Volume_Ambience",
	SfxVolume = "Volume_SFX",
	UiVolume = "Volume_UI",
	MuteUnfocused = "Audio_MuteUnfocused",
	CombatMusic = "Audio_CombatMusic",
	QuestTrail = "Pref_QuestTrail",
	TutorialTips = "Pref_TutorialTips",
	ChatBubbles = "Pref_ChatBubbles",
	RaidTimers = "Pref_RaidTimers",
	ReadyCheckSound = "Pref_ReadyCheckSound",
	ExchangeConfirmBuy = "Pref_ExchangeConfirmBuy",
}

----------------------------------------------------------------------------------------------------
-- Defaults (auto-detect)
----------------------------------------------------------------------------------------------------

local function detectDevice(): string
	return if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "Touch" else "Desktop"
end

local function autoQuality(): string
	local ok, level = pcall(function()
		return (UserSettings():GetService("UserGameSettings") :: any).SavedQualityLevel.Value
	end)
	if ok and typeof(level) == "number" and level > 0 then
		-- the player set Roblox's own graphics slider (1..10): follow it
		return if level <= 3 then "Low" elseif level <= 6 then "Medium" elseif level <= 8 then "High" else "Ultra"
	end
	return if device == "Touch" then "Medium" else "High"
end

local function buildDefaults()
	for _, setting in SettingsSchema.List do
		defaults[setting.Key] = setting.Default
	end
	local quality = autoQuality()
	defaults.Quality = quality
	for key, value in SettingsSchema.Presets[quality] or {} do
		defaults[key] = value
	end
end

----------------------------------------------------------------------------------------------------
-- Applying
----------------------------------------------------------------------------------------------------

local lightingHooked: { [Instance]: boolean } = {}
local shadowsWanted: boolean? = nil -- what Lighting.GlobalShadows was before Shadows = off forced it

local function effectOff(instance: Instance): boolean?
	if instance:IsA("BloomEffect") then
		return values.Bloom == false
	elseif instance:IsA("SunRaysEffect") or instance:IsA("DepthOfFieldEffect") then
		return values.PostFX == false
	end
	return nil
end

local function enforceEffect(instance: Instance)
	local off = effectOff(instance)
	if off == nil then
		return
	end
	local effect = instance :: PostEffect
	if off then
		if effect.Enabled then
			effect:SetAttribute("GfxForcedOff", true)
			effect.Enabled = false
		end
	elseif effect:GetAttribute("GfxForcedOff") then
		effect:SetAttribute("GfxForcedOff", nil)
		effect.Enabled = true
	end
end

local function hookEffect(instance: Instance)
	if lightingHooked[instance] or effectOff(instance) == nil then
		return
	end
	lightingHooked[instance] = true
	instance:GetPropertyChangedSignal("Enabled"):Connect(function()
		-- a lighting script switched it back on while the option is off
		if effectOff(instance) and (instance :: PostEffect).Enabled then
			task.defer(enforceEffect, instance)
		end
	end)
	instance.Destroying:Connect(function()
		lightingHooked[instance] = nil
	end)
	enforceEffect(instance)
end

local function enforceAllEffects()
	for instance in lightingHooked do
		if instance.Parent then
			enforceEffect(instance)
		end
	end
end

local function enforceShadows()
	if values.Shadows == false then
		if Lighting.GlobalShadows then
			shadowsWanted = true
			Lighting.GlobalShadows = false
		end
	elseif shadowsWanted ~= nil then
		Lighting.GlobalShadows = shadowsWanted
		shadowsWanted = nil
	end
end

local function bubbleConfig(): BubbleChatConfiguration?
	return TextChatService:FindFirstChildOfClass("BubbleChatConfiguration")
end

local bubblesForcedOff = false
local function enforceBubbles()
	local bubble = bubbleConfig()
	if not bubble then
		return
	end
	if values.ChatBubbles == false then
		if bubble.Enabled then
			bubblesForcedOff = true
			pcall(function()
				bubble.Enabled = false
			end)
		end
	elseif bubblesForcedOff then
		bubblesForcedOff = false
		pcall(function()
			bubble.Enabled = true
		end)
	end
end

local decorationBefore: boolean? = nil
local function enforceFoliage()
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain then
		return
	end
	-- Terrain grass: off at the lowest densities (pcall: not every engine build lets scripts change it)
	local low = (tonumber(values.Foliage) or 1) < 0.3
	local t: any = terrain
	pcall(function()
		if low and decorationBefore == nil then
			decorationBefore = t.Decoration
			t.Decoration = false
		elseif not low and decorationBefore ~= nil then
			t.Decoration = decorationBefore
			decorationBefore = nil
		end
	end)
end

local function applyKey(key: string, value: any)
	local setting = SettingsSchema.ByKey[key]
	if setting and setting.Scope == "Device" then
		player:SetAttribute("Gfx_" .. key, value)
	end
	local mirror = MIRRORS[key]
	if mirror then
		player:SetAttribute(mirror, value)
	end
	if not started then
		return
	end
	if key == "Shadows" then
		enforceShadows()
	elseif key == "Bloom" or key == "PostFX" then
		enforceAllEffects()
	elseif key == "ChatBubbles" then
		enforceBubbles()
	elseif key == "Foliage" then
		enforceFoliage()
	end
end

----------------------------------------------------------------------------------------------------
-- Saving
----------------------------------------------------------------------------------------------------

local function flush()
	saveQueued = false
	if next(pending) == nil then
		return
	end
	local batch = pending
	pending = {}
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("SettingsAction")
	if remote and remote:IsA("RemoteEvent") then
		remote:FireServer("SetPrefs", batch, device)
	end
end

local function queueSave(key: string, value: any)
	pending[key] = value
	if not saveQueued then
		saveQueued = true
		task.delay(SAVE_DELAY, flush)
	end
end

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local function change(key: string, value: any, save: boolean)
	if values[key] == value then
		return
	end
	values[key] = value
	applyKey(key, value)
	if save then
		edited[key] = true
		queueSave(key, value)
	end
	GraphicsSettings.Changed:Fire(key, value)
end

-- The saved values (the "SettingsPrefs" attribute SettingsService mirrors) over the defaults, except keys edited here.
local function loadSaved()
	local raw = player:GetAttribute("SettingsPrefs")
	if typeof(raw) ~= "string" then
		return
	end
	local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
	if not ok or typeof(data) ~= "table" then
		return
	end
	local account = SettingsSchema.SanitizeTable(data.Prefs, "Account")
	local graphics = typeof(data.Graphics) == "table" and data.Graphics[device]
	local local_ = SettingsSchema.SanitizeTable(graphics, "Device")
	for _, setting in SettingsSchema.List do
		local key = setting.Key
		if not edited[key] then
			local saved = if setting.Scope == "Account" then account[key] else local_[key]
			local value = if saved ~= nil then saved else defaults[key]
			if initialised then
				change(key, value, false)
			else
				values[key] = value
			end
		end
	end
end

local function ensureInit()
	if initialised then
		return
	end
	device = detectDevice()
	buildDefaults()
	for key, value in defaults do
		values[key] = value
	end
	loadSaved()
	initialised = true
	for key, value in values do
		applyKey(key, value)
	end
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

function GraphicsSettings.Get(key: string): any
	ensureInit()
	return values[key]
end

function GraphicsSettings.Default(key: string): any
	ensureInit()
	return defaults[key]
end

function GraphicsSettings.Device(): string
	ensureInit()
	return device
end

function GraphicsSettings.Set(key: string, value: any)
	ensureInit()
	local clean = SettingsSchema.Sanitize(key, value)
	if clean == nil then
		return
	end
	if key == "Quality" then
		local preset = SettingsSchema.Presets[clean]
		change("Quality", clean, true)
		if preset then
			for presetKey, presetValue in preset do
				change(presetKey, presetValue, true)
			end
		end
		return
	end
	change(key, clean, true)
	-- one of a preset's options moved away from the preset: the preset is now Custom
	local preset = SettingsSchema.Presets[values.Quality]
	if preset and preset[key] ~= nil and preset[key] ~= clean then
		change("Quality", "Custom", true)
	end
end

-- fn(value) now and on every change of key.
function GraphicsSettings.Watch(key: string, fn: (any) -> ()): any
	ensureInit()
	task.spawn(fn, values[key])
	return GraphicsSettings.Changed:Connect(function(changedKey, value)
		if changedKey == key then
			fn(value)
		end
	end)
end

-- Back to the defaults for one settings-window tab ("Audio", "Graphics", ...; nil = every tab), and clears the saved
-- values for it on the server.
function GraphicsSettings.Reset(tab: string?)
	ensureInit()
	for _, setting in SettingsSchema.List do
		if tab == nil or setting.Tab == tab then
			edited[setting.Key] = nil
			pending[setting.Key] = nil
			change(setting.Key, defaults[setting.Key], false)
		end
	end
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("SettingsAction")
	if remote and remote:IsA("RemoteEvent") then
		remote:FireServer("ResetPrefs", tab)
	end
end

function GraphicsSettings.Start()
	if started then
		return
	end
	ensureInit()
	started = true
	player:GetAttributeChangedSignal("SettingsPrefs"):Connect(loadSaved)

	-- Lighting: shadows and post effects
	Lighting:GetPropertyChangedSignal("GlobalShadows"):Connect(function()
		if values.Shadows == false and Lighting.GlobalShadows then
			-- a lighting script wants shadows: remember that for when the option comes back on
			task.defer(function()
				shadowsWanted = true
				if values.Shadows == false then
					Lighting.GlobalShadows = false
				end
			end)
		end
	end)
	enforceShadows()
	for _, instance in Lighting:GetDescendants() do
		hookEffect(instance)
	end
	Lighting.DescendantAdded:Connect(function(instance)
		task.defer(hookEffect, instance)
	end)
	local function watchCamera(camera: Camera?)
		if not camera then
			return
		end
		for _, instance in camera:GetChildren() do
			hookEffect(instance)
		end
		camera.ChildAdded:Connect(function(instance)
			task.defer(hookEffect, instance)
		end)
	end
	watchCamera(workspace.CurrentCamera)
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(workspace.CurrentCamera)
	end)

	-- Chat bubbles (Nameplates styles the config and turns it on at its start: keep the option over that)
	local function hookBubbles(bubble: Instance)
		if bubble:IsA("BubbleChatConfiguration") then
			bubble:GetPropertyChangedSignal("Enabled"):Connect(function()
				if values.ChatBubbles == false and (bubble :: BubbleChatConfiguration).Enabled then
					task.defer(enforceBubbles)
				end
			end)
			enforceBubbles()
		end
	end
	for _, child in TextChatService:GetChildren() do
		hookBubbles(child)
	end
	TextChatService.ChildAdded:Connect(hookBubbles)

	enforceFoliage()
end

return GraphicsSettings
