--!strict
-- Player settings other than keybinds (ONLINE.md "Wave 4", stream F): audio, graphics, camera and gameplay options.
-- Shared so the client (Controllers/GraphicsSettings, Controllers/SettingsUi) and the server (SettingsService, which
-- validates and saves them) agree on every key, its type and range.
--
-- Scope:
--   "Device"  graphics-type options, saved per device class ("Desktop" / "Touch"), so a phone never inherits a
--             desktop's Ultra preset (and its defaults come from a quick auto-detect, see GraphicsSettings).
--   "Account" everything else (audio, camera distance, gameplay), shared by every device.
-- Saved shape (SettingsService, DataStore key u_<UserId>, next to Keybinds / ControlScheme):
--   Prefs = { [key] = value }  (Account keys)   Graphics = { Desktop = { [key] = value }, Touch = { ... } }

local SettingsSchema = {}

export type Setting = {
	Key: string,
	Label: string,
	Description: string,
	Type: string, -- "bool" | "number" | "enum"
	Scope: string, -- "Device" | "Account"
	Tab: string, -- the settings window tab: "Controls" | "Audio" | "Graphics" | "Gameplay"
	Section: string?,
	Default: any,
	Min: number?,
	Max: number?,
	Step: number?,
	Format: string?, -- "percent" (0..1 shown as 0-100%) | "scale" (shown as 100%) | nil
	Options: { string }?,
	Server: boolean?, -- mirrored to the player attribute "Pref_<Key>" by SettingsService (the server reads it)
}

local LIST: { Setting } = {
	-- Controls: camera
	{
		Key = "CameraZoom", Label = "Camera Distance", Tab = "Controls", Section = "Camera", Scope = "Account",
		Description = "How far the camera sits from your hero. Lower is closer.",
		Type = "number", Default = 1, Min = 0.8, Max = 1.5, Step = 0.05, Format = "scale",
	},
	{
		Key = "FreeLookCamera", Label = "Free Look Camera", Tab = "Controls", Section = "Camera", Scope = "Account",
		Description = "The camera drifts toward your cursor to show more ahead. Off keeps it locked on your hero.",
		Type = "bool", Default = false,
	},
	{
		Key = "ScreenShake", Label = "Screen Shake", Tab = "Controls", Section = "Camera", Scope = "Device",
		Description = "How strongly big hits, crits and slams shake and punch the camera. 0% turns all camera motion from combat off.",
		Type = "number", Default = 0.6, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},

	-- Audio
	{
		Key = "MasterVolume", Label = "Master Volume", Tab = "Audio", Section = "Volume", Scope = "Account",
		Description = "The volume of every sound in the game.",
		Type = "number", Default = 1, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},
	{
		Key = "MusicVolume", Label = "Music", Tab = "Audio", Section = "Volume", Scope = "Account",
		Description = "Zone themes, combat music and the title screen.",
		Type = "number", Default = 1, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},
	{
		Key = "AmbienceVolume", Label = "Ambience", Tab = "Audio", Section = "Volume", Scope = "Account",
		Description = "Wind, weather, night sounds and dungeon air.",
		Type = "number", Default = 1, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},
	{
		Key = "SfxVolume", Label = "Effects", Tab = "Audio", Section = "Volume", Scope = "Account",
		Description = "Abilities, hits, monsters and loot.",
		Type = "number", Default = 1, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},
	{
		Key = "UiVolume", Label = "Interface", Tab = "Audio", Section = "Volume", Scope = "Account",
		Description = "Button clicks, menus and notifications.",
		Type = "number", Default = 1, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},
	{
		Key = "MuteUnfocused", Label = "Mute in Background", Tab = "Audio", Section = "Options", Scope = "Account",
		Description = "Silence the game while its window is not focused.",
		Type = "bool", Default = false,
	},
	{
		Key = "CombatMusic", Label = "Combat Music", Tab = "Audio", Section = "Options", Scope = "Account",
		Description = "Switch to battle music while monsters are close. Off keeps the zone's theme playing.",
		Type = "bool", Default = true,
	},

	-- Graphics
	{
		Key = "Quality", Label = "Quality Preset", Tab = "Graphics", Section = "Quality", Scope = "Device",
		Description = "Sets every option below at once. Changing one of them makes the preset Custom.",
		Type = "enum", Default = "High", Options = { "Low", "Medium", "High", "Ultra", "Custom" },
	},
	{
		Key = "Shadows", Label = "Shadows", Tab = "Graphics", Section = "World", Scope = "Device",
		Description = "Sun and moon shadows. Turning them off is the biggest saving on weaker devices.",
		Type = "bool", Default = true,
	},
	{
		Key = "PostFX", Label = "Post-processing", Tab = "Graphics", Section = "World", Scope = "Device",
		Description = "Sun rays, depth of field and other screen effects.",
		Type = "bool", Default = true,
	},
	{
		Key = "Bloom", Label = "Bloom", Tab = "Graphics", Section = "World", Scope = "Device",
		Description = "The soft glow around bright lights, spells and the sky.",
		Type = "bool", Default = true,
	},
	{
		Key = "Weather", Label = "Weather Density", Tab = "Graphics", Section = "World", Scope = "Device",
		Description = "How much rain, sand, mist and ash is drawn around you.",
		Type = "number", Default = 0.8, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},
	{
		Key = "Foliage", Label = "Foliage Density", Tab = "Graphics", Section = "World", Scope = "Device",
		Description = "How much grass, plants and swaying foliage is drawn.",
		Type = "number", Default = 0.8, Min = 0, Max = 1, Step = 0.05, Format = "percent",
	},
	{
		Key = "AmbientLife", Label = "Ambient Life", Tab = "Graphics", Section = "World", Scope = "Device",
		Description = "Birds, critters, fish, water glints and footstep dust.",
		Type = "bool", Default = true,
	},
	{
		Key = "OthersCosmetics", Label = "Other Heroes' Cosmetics", Tab = "Graphics", Section = "World", Scope = "Device",
		Description = "Wings, capes, auras, trails and footsteps on other heroes. Yours always show.",
		Type = "bool", Default = true,
	},
	{
		Key = "Nameplates", Label = "Player Nameplates", Tab = "Graphics", Section = "Interface", Scope = "Device",
		Description = "Names, levels and titles over other heroes. Party members always keep theirs (it carries their health).",
		Type = "bool", Default = true,
	},
	{
		Key = "MobNameplates", Label = "Monster Nameplates", Tab = "Graphics", Section = "Interface", Scope = "Device",
		Description = "Names and levels over monsters.",
		Type = "bool", Default = true,
	},
	{
		Key = "DamageNumbers", Label = "Damage Numbers", Tab = "Graphics", Section = "Interface", Scope = "Device",
		Description = "Floating numbers for damage and healing.",
		Type = "bool", Default = true,
	},
	{
		Key = "UiScale", Label = "Interface Scale", Tab = "Graphics", Section = "Interface", Scope = "Device",
		Description = "The size of windows and menus. Windows always stay inside the screen.",
		Type = "number", Default = 1, Min = 0.75, Max = 1.25, Step = 0.05, Format = "scale",
	},

	-- Gameplay
	{
		Key = "QuestTrail", Label = "Quest Guide Trail", Tab = "Gameplay", Section = "Guidance", Scope = "Account",
		Description = "Show the glowing trail and arrow that lead to your tracked quest.",
		Type = "bool", Default = true,
	},
	{
		Key = "TutorialTips", Label = "Tutorial Tips", Tab = "Gameplay", Section = "Guidance", Scope = "Account",
		Description = "Show how-to-play prompts.",
		Type = "bool", Default = true,
	},
	{
		Key = "AbilityPreview", Label = "Ability Range Preview", Tab = "Gameplay", Section = "Combat", Scope = "Account",
		Description = "Show where your abilities will land (lanes, circles, cones and dash paths) while you aim and cast them.",
		Type = "bool", Default = true,
	},
	{
		Key = "AutoLootGold", Label = "Auto-loot Gold", Tab = "Gameplay", Section = "Loot", Scope = "Account",
		Description = "Pick up gold by walking over it. Off: pick it up with your Pick Up key.",
		Type = "bool", Default = true, Server = true,
	},
	{
		Key = "RaidTimers", Label = "Boss Timer Bars", Tab = "Gameplay", Section = "Group Content", Scope = "Account",
		Description = "Show the bars that count down to a raid boss's next mechanic (Halls of Erebus).",
		Type = "bool", Default = true,
	},
	{
		Key = "ReadyCheckSound", Label = "Ready Check Sound", Tab = "Gameplay", Section = "Group Content", Scope = "Account",
		Description = "Play a horn when the Dungeon Finder has found your group.",
		Type = "bool", Default = true,
	},
	{
		Key = "ExchangeConfirmBuy", Label = "Confirm Purchases", Tab = "Gameplay", Section = "Trading", Scope = "Account",
		Description = "Ask before buying on the Agora Exchange. Off buys on the first click of BUY.",
		Type = "bool", Default = true,
	},
	{
		Key = "ExchangeSaleAlerts", Label = "Sale Alerts", Tab = "Gameplay", Section = "Trading", Scope = "Account",
		Description = "Tell me when something I listed on the Agora Exchange sells, wherever I am.",
		Type = "bool", Default = true, Server = true,
	},
	{
		Key = "CompanionLoot", Label = "Companion Auto-loot", Tab = "Gameplay", Section = "Mounts and Companions", Scope = "Account",
		Description = "Let a gold- or item-fetching companion (Dawn Scarab, Gryphon Chick) pick up your loot for you.",
		Type = "bool", Default = true, Server = true,
	},
	{
		Key = "OtherCompanions", Label = "Other Players' Companions", Tab = "Gameplay", Section = "Mounts and Companions", Scope = "Device",
		Description = "Show the companions that follow other heroes. Off saves a little performance in busy towns.",
		Type = "bool", Default = true,
	},
	{
		Key = "CompanionNames", Label = "Companion Names", Tab = "Gameplay", Section = "Mounts and Companions", Scope = "Account",
		Description = "Show companions' names and levels above them.",
		Type = "bool", Default = true,
	},
	-- the Faction War (Controllers/Online/WarHud)
	{
		Key = "WarKillFeed", Label = "War Kill Feed", Tab = "Gameplay", Section = "Faction War", Scope = "Account",
		Description = "In the Sundered Fields: show the kill feed (kills, captures, bounties, the Titan) under the war bar.",
		Type = "bool", Default = true,
	},
	{
		Key = "WarSoldierPlates", Label = "Soldier Nameplates", Tab = "Gameplay", Section = "Faction War", Scope = "Account",
		Description = "In the Sundered Fields: show the AI soldiers' names in their banner's colours.",
		Type = "bool", Default = true,
	},
	{
		Key = "ChatBubbles", Label = "Chat Bubbles", Tab = "Gameplay", Section = "Social", Scope = "Account",
		Description = "Show chat messages as bubbles over heroes' heads.",
		Type = "bool", Default = true,
	},
}

SettingsSchema.List = LIST
SettingsSchema.ByKey = {} :: { [string]: Setting }
for _, setting in LIST do
	SettingsSchema.ByKey[setting.Key] = setting
end

SettingsSchema.Devices = { Desktop = true, Touch = true }
SettingsSchema.Tabs = { "Controls", "Audio", "Graphics", "Gameplay" }

-- The quality presets: each sets these options.
SettingsSchema.Presets = {
	Low = { Shadows = false, PostFX = false, Bloom = false, Weather = 0.25, Foliage = 0.25, AmbientLife = false },
	Medium = { Shadows = true, PostFX = false, Bloom = true, Weather = 0.5, Foliage = 0.5, AmbientLife = true },
	High = { Shadows = true, PostFX = true, Bloom = true, Weather = 0.8, Foliage = 0.8, AmbientLife = true },
	Ultra = { Shadows = true, PostFX = true, Bloom = true, Weather = 1, Foliage = 1, AmbientLife = true },
} :: { [string]: { [string]: any } }
SettingsSchema.PresetOrder = { "Low", "Medium", "High", "Ultra" }

-- The value as stored, or nil if it isn't valid for key (numbers are clamped and snapped to the step).
function SettingsSchema.Sanitize(key: any, value: any): any
	local setting = typeof(key) == "string" and SettingsSchema.ByKey[key]
	if not setting then
		return nil
	end
	if setting.Type == "bool" then
		return if typeof(value) == "boolean" then value else nil
	elseif setting.Type == "number" then
		if typeof(value) ~= "number" or value ~= value then
			return nil
		end
		local v = math.clamp(value, setting.Min or 0, setting.Max or 1)
		local step = setting.Step
		if step and step > 0 then
			v = (setting.Min or 0) + math.floor((v - (setting.Min or 0)) / step + 0.5) * step
			v = math.clamp(math.floor(v * 1000 + 0.5) / 1000, setting.Min or 0, setting.Max or 1)
		end
		return v
	elseif setting.Type == "enum" then
		if typeof(value) ~= "string" then
			return nil
		end
		for _, option in setting.Options or {} do
			if option == value then
				return value
			end
		end
		return nil
	end
	return nil
end

-- A clean copy of a table of values for one scope (unknown keys, wrong types and other scopes dropped).
function SettingsSchema.SanitizeTable(values: any, scope: string): { [string]: any }
	local out = {}
	if typeof(values) ~= "table" then
		return out
	end
	for key, value in values do
		local setting = typeof(key) == "string" and SettingsSchema.ByKey[key]
		if setting and setting.Scope == scope then
			local clean = SettingsSchema.Sanitize(key, value)
			if clean ~= nil then
				out[key] = clean
			end
		end
	end
	return out
end

-- "80%", "1.10x" style readout for a number setting.
function SettingsSchema.Format(key: string, value: any): string
	local setting = SettingsSchema.ByKey[key]
	if typeof(value) ~= "number" then
		return tostring(value)
	end
	if setting and (setting.Format == "percent" or setting.Format == "scale") then
		return tostring(math.floor(value * 100 + 0.5)) .. "%"
	end
	return string.format("%.2f", value)
end

return SettingsSchema
