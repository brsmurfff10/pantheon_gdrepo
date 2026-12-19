-- Trials of the Pantheon: every client screen of the co-op roguelite (contract: roblox/TRIALS.md).
--  * Party screen (create / join a party, champion pick, ready, AI allies, START) with an ALTAR tab
--    (Ichor balance and the permanent upgrades).
--  * Run HUD: room pips, wave, obols, boon strip with tooltips, party health, boss bar, room / wave
--    banners, the revive prompt, exit-door billboards and reward pickups.
--  * Boon offer cards, the shop, the choice room (Shop / Fountain / Shrine) and the run end screen.
-- Driven by the TrialEvent remote; actions go out on TrialAction. MainMenuController opens it
-- (OpenParty) and hides itself while GetMode() is set ("Party" or "Run").
-- Studio: TrialsController.DebugPreview("<screen>") from the command bar shows any screen with fake data
-- (no server needed, works in edit mode too); DebugPreview() lists the screens, "Clear" removes it.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))

local Theme = UiKit.Theme
local TrialsController = {}
TrialsController.ModeChanged = Signal.new() -- (mode: "Party" | "Run" | nil)

local player = Players.LocalPlayer
local TrialsConfig = (Config :: any).Trials or {}

----------------------------------------------------------------------------------------------------
-- Look
----------------------------------------------------------------------------------------------------

local INK = Color3.fromRGB(16, 12, 30)
local OBOL = Color3.fromRGB(240, 185, 80)
local ICHOR = Color3.fromRGB(255, 214, 120)
local ELITE = Color3.fromRGB(255, 145, 50)
local BOSS = Color3.fromRGB(200, 95, 255)
local BOSS_FILL = Color3.fromRGB(225, 50, 65)
local FAST = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
local POP = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local CARD_SIZE = Vector2.new(150, 172) -- champion picker cards (as the main menu's)
local OFFER_CARD = Vector2.new(220, 290)
local REVIVE_TIME = tonumber(TrialsConfig.ReviveTime) or 3
local REVIVE_RANGE = (tonumber(TrialsConfig.ReviveRadius) or 6) + 2 -- a little over the server's, so the prompt shows first
local REVIVE_RESEND = math.max((tonumber(TrialsConfig.ReviveLease) or 0.6) * 0.7, 0.25) -- the server counts each press for its lease
local MAX_PARTY = tonumber(TrialsConfig.MaxPartySize) or 4

-- God palettes (boon cards, strip icons, shop).
local GODS = {
	Helios = { Name = "Helios", Color = Color3.fromRGB(255, 165, 40), Glyph = "☀" },
	Winter = { Name = "Skadi's Winter", Color = Color3.fromRGB(130, 210, 255), Glyph = "❄" },
	Zeus = { Name = "Zeus", Color = Color3.fromRGB(185, 215, 255), Glyph = "ϟ" },
	Demeter = { Name = "Demeter", Color = Color3.fromRGB(110, 215, 100), Glyph = "❀" },
	Ares = { Name = "Ares", Color = Color3.fromRGB(225, 45, 60), Glyph = "⚔" },
	Hermes = { Name = "Hermes", Color = Color3.fromRGB(60, 225, 225), Glyph = "»" },
}
-- Lower-cased, letters only -> GODS key.
local GOD_ALIASES = {
	helios = "Helios", sun = "Helios",
	winter = "Winter", skadi = "Winter", skadiswinter = "Winter", frost = "Winter",
	zeus = "Zeus", lightning = "Zeus",
	demeter = "Demeter", harvest = "Demeter",
	ares = "Ares", war = "Ares",
	hermes = "Hermes", speed = "Hermes",
}
local RARITY = {
	Common = { Label = "COMMON", Color = Color3.fromRGB(160, 160, 175) },
	Rare = { Label = "RARE", Color = Color3.fromRGB(80, 150, 255) },
	Epic = { Label = "EPIC", Color = Color3.fromRGB(185, 95, 255) },
}
-- Room kinds (pips) and reward kinds (doors, pickups).
local KINDS = {
	Combat = { Glyph = "⚔", Color = Theme.Text, Label = "COMBAT" },
	Elite = { Glyph = "☠", Color = ELITE, Label = "ELITE" },
	Choice = { Glyph = "?", Color = Theme.Accent, Label = "CHOICE" },
	Boss = { Glyph = "❖", Color = BOSS, Label = "BOSS" },
	Boon = { Glyph = "❖", Color = Theme.Accent, Label = "ASPECT" },
	Obols = { Glyph = "◉", Color = OBOL, Label = "OBOLS" },
	Heal = { Glyph = "✚", Color = Theme.Good, Label = "HEAL" },
	MaxHealth = { Glyph = "♥", Color = Color3.fromRGB(255, 105, 135), Label = "MAX HEALTH" },
	Shop = { Glyph = "⚖", Color = OBOL, Label = "SHOP" },
	Fountain = { Glyph = "✚", Color = Theme.Good, Label = "FOUNTAIN" },
	Shrine = { Glyph = "❖", Color = Theme.Accent, Label = "SHRINE" },
	Reroll = { Glyph = "⇄", Color = Theme.Ally, Label = "REROLL" },
}
local DEFAULT_LAYOUT = { "Combat", "Combat", "Choice", "Combat", "Elite", "Combat", "Choice", "Boss" }
local ROOM_SUBTITLE = {
	Combat = "Clear the waves",
	Elite = "An elite guards this room",
	Choice = "Choose your blessing",
	Boss = "The warden awaits",
}
local SIGNATURE = { Ostra = true, Vex = true, Bront = true, Skadi = true }
local CHOICES = {
	{ Kind = "Shop", Name = "SHOP", Text = "Spend obols on Aspects, healing and max health." },
	{ Kind = "Fountain", Name = "FOUNTAIN", Text = "Heal 50% of your max health." },
	{ Kind = "Shrine", Name = "ASPECT SHRINE", Text = "Pick 1 of 3 Aspects." },
}
local DEFAULT_ALTAR = {
	{ Id = "MaxHealth", Name = "Vigour", Description = "+max health for every run.", Glyph = "✚" },
	{ Id = "StartingObols", Name = "Offering", Description = "+obols at the start of every run.", Glyph = "◉" },
	{ Id = "Reroll", Name = "Second Sight", Description = "+1 Aspect reroll per run.", Glyph = "⇄" },
	{ Id = "DeathDefiance", Name = "Death Defiance", Description = "Solo: revive in place once.", Glyph = "✚" },
	{ Id = "Damage", Name = "Wrath", Description = "+5% damage.", Glyph = "⚔" },
}
local ALTAR_GLYPHS = { MaxHealth = "✚", StartingObols = "◉", StartObols = "◉", Obols = "◉", Reroll = "⇄", Rerolls = "⇄", DeathDefiance = "✚", Damage = "⚔" }
-- Shown when Shared/Trials/Boons has no entry for an id (debug previews, or before the data lands).
local PREVIEW_BOONS = {
	Preview_HeliosSunfire = { God = "Helios", Name = "Sunfire Strike", Description = "Your attacks burn foes for 12 damage over 3 s." },
	Preview_WinterRime = { God = "Winter", Name = "Rime Touch", Description = "Hits chill foes, slowing them by 25% for 2 s." },
	Preview_ZeusChain = { God = "Zeus", Name = "Forked Bolt", Description = "Every 4th hit chains lightning to 3 nearby foes for 18 damage." },
	Preview_DemeterHarvest = { God = "Demeter", Name = "Harvest", Description = "Kills heal you for 6% of your max health." },
	Preview_AresFury = { God = "Ares", Name = "Blood Fury", Description = "+15% damage. Foes below 20% health take +30% more." },
	Preview_HermesSwift = { God = "Hermes", Name = "Swift Sandals", Description = "+12% move speed and -10% cooldowns." },
	Preview_OstraSplitBeam = { God = "Helios", Champion = "Ostra", Name = "Split Beam", Description = "Ray of Dawn splits into 3 beams dealing 60% damage each." },
}

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local TrialEvent: RemoteEvent? = nil
local TrialAction: RemoteEvent? = nil
local built = false
local connected = false -- input / Heartbeat listeners made (once per module instance)
local previewing = false

local mode: string? = nil
local parties: { [string]: any } = {}
local myParty: any = nil
local run: any = nil
local zeroBasedRooms = false
local offer: any = nil
-- (bot pass 2026-12-19) an Aspect offer waits while the hero fights: a living mob within HOLD_RADIUS, a living boss
-- within HOLD_BOSS_RADIUS, or the InCombat attribute; it shows once the fight is over
local offerHeld = false
local HOLD_RADIUS, HOLD_BOSS_RADIUS = 55, 160
local picking = false
local shop: any = nil
local shopOpen = false
local choiceSent: string? = nil
local progress: any = nil
local runEnd: any = nil
local partyTab = "Party"
local pickerOpen = false
local allyBots = 0
local difficulty = (Config.Bots and Config.Bots.DefaultDifficulty) or "Normal"
local myChampion: string? = nil
local leaveArmedUntil = 0
local leftRunId: string? = nil -- the run we walked out of (its late RunStates are ignored)
local previewBoss: any = nil
local previewRevive: any = nil

local ui: { [string]: any } = {}
local hudGui: ScreenGui
local uiGui: ScreenGui
local worldFolder: Folder? = nil

-- forward declarations
local refreshParty: () -> ()
local refreshHud: () -> ()
local refreshOverlays: () -> ()

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function tween(instance: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local t = TweenService:Create(instance, info, goal)
	t:Play()
	return t
end

-- Animations only when the game runs (an edit-mode preview shows the end state at once).
local function animating(): boolean
	return RunService:IsRunning()
end

local function myId(): number
	return if player then player.UserId else 1
end

local function sameUser(a: any, b: any): boolean
	return a ~= nil and b ~= nil and tonumber(a) ~= nil and tonumber(a) == tonumber(b)
end

-- Remote tables keyed by user id can arrive with string keys.
local function byUser(map: any, userId: any): any
	if type(map) ~= "table" or userId == nil then
		return nil
	end
	local value = map[userId]
	if value == nil then
		value = map[tostring(userId)]
	end
	if value == nil and tonumber(userId) then
		value = map[tonumber(userId)]
	end
	return value
end

local function listHasUser(list: any, userId: any): boolean
	if type(list) ~= "table" then
		return false
	end
	for _, value in list do
		if sameUser(value, userId) then
			return true
		end
	end
	return false
end

local function prettify(id: any): string
	local text = tostring(id or "")
	text = string.gsub(text, "_", " ")
	text = string.gsub(text, "(%l)(%u)", "%1 %2")
	return text
end

local function clockText(seconds: any): string
	local s = math.max(math.floor(tonumber(seconds) or 0), 0)
	return string.format("%d:%02d", s // 60, s % 60)
end

local function escapeRich(text: string): string
	text = string.gsub(text, "&", "&amp;")
	text = string.gsub(text, "<", "&lt;")
	text = string.gsub(text, ">", "&gt;")
	return text
end

-- Numbers in a description, bold in the given colour.
local function highlightNumbers(text: string, color: Color3): string
	local tag = '<font color="#' .. color:ToHex() .. '"><b>%1</b></font>'
	return (string.gsub(escapeRich(text), "([%+%-]?%d+%.?%d*%%?)", tag))
end

local function shortNumber(n: any): string
	local v = tonumber(n) or 0
	if v >= 10000 then
		return string.format("%.1fk", v / 1000)
	end
	return tostring(math.floor(v + 0.5))
end

local function playableChampions(): { any }
	local list = {}
	for _, champion in ChampionDefinitions do
		if champion.Playable then
			table.insert(list, champion)
		end
	end
	table.sort(list, function(a, b)
		return a.DisplayName < b.DisplayName
	end)
	return list
end

local function selectedChampion(): string
	if myChampion and ChampionDefinitions[myChampion] then
		return myChampion
	end
	local id = player and player:GetAttribute("ChampionId")
	if typeof(id) == "string" and ChampionDefinitions[id] and ChampionDefinitions[id].Playable then
		return id
	end
	return Config.Combat.DefaultChampion
end

----------------------------------------------------------------------------------------------------
-- Data modules (written in parallel; every lookup is nil-safe)
----------------------------------------------------------------------------------------------------

local moduleCache: { [string]: any } = {}

local function trialsModule(name: string): any
	local cached = moduleCache[name]
	if cached ~= nil then
		return cached or nil
	end
	local folder = Shared:FindFirstChild("Trials")
	local module = folder and folder:FindFirstChild(name)
	if not (module and module:IsA("ModuleScript")) then
		return nil -- not there yet: look again next time
	end
	local ok, result = pcall(require, module)
	if not ok then
		warn("[Trials] couldn't load Shared.Trials." .. name .. ": " .. tostring(result))
	end
	moduleCache[name] = if ok and type(result) == "table" then result else false
	return moduleCache[name] or nil
end

local function lookup(container: any, id: any): any
	if type(container) ~= "table" or id == nil then
		return nil
	end
	local direct = container[id]
	if type(direct) == "table" then
		return direct
	end
	for _, entry in container do
		if type(entry) == "table" and entry.Id ~= nil and tostring(entry.Id) == tostring(id) then
			return entry
		end
	end
	return nil
end

local function boonDef(id: any): any
	local Boons = trialsModule("Boons")
	if Boons then
		if type(Boons.Get) == "function" then
			local ok, def = pcall(Boons.Get, id)
			if ok and type(def) == "table" then
				return def
			end
		end
		for _, key in { "ById", "Boons", "Definitions", "List", "All" } do
			local def = lookup(Boons[key], id)
			if def then
				return def
			end
		end
		local def = lookup(Boons, id)
		if def and (def.Name or def.God) then
			return def
		end
	end
	return PREVIEW_BOONS[id]
end

local function godInfo(god: any): { Name: string, Color: Color3, Glyph: string }
	local key = tostring(god or "")
	local normal = string.gsub(string.lower(key), "[^%a]", "")
	local info = GODS[key] or GODS[GOD_ALIASES[normal] or ""]
	if info then
		return info
	end
	local Boons = trialsModule("Boons")
	local data = Boons and type(Boons.Gods) == "table" and Boons.Gods[key]
	if type(data) == "table" then
		return {
			Name = tostring(data.Name or key),
			Color = if typeof(data.Color) == "Color3" then data.Color else Theme.Accent,
			Glyph = tostring(data.Glyph or "❖"),
		}
	end
	return { Name = if key ~= "" then prettify(key) else "Boon", Color = Theme.Accent, Glyph = "❖" }
end

type BoonInfo = { Id: any, Name: string, God: any, GodName: string, Color: Color3, Glyph: string, Rarity: string, Description: string, Champion: string? }

local function boonInfo(id: any, rarity: any): BoonInfo
	local def = boonDef(id) or {}
	local tier = tostring(rarity or def.Rarity or "Common")
	local god = def.God
	if not god then -- guess from the id
		local lower = string.lower(tostring(id))
		for key in GODS do
			if string.find(lower, string.lower(key), 1, true) then
				god = key
				break
			end
		end
	end
	local g = godInfo(god)
	local description: string? = nil
	local Boons = trialsModule("Boons")
	if Boons and type(Boons.Describe) == "function" then
		local ok, text = pcall(Boons.Describe, id, tier)
		if ok and type(text) == "string" then
			description = text
		end
	end
	if not description then
		local raw = def.Description or def.Desc or ""
		if type(raw) == "table" then
			raw = raw[tier] or raw.Common or ""
		end
		-- per-rarity values substituted into {Value}-style placeholders
		local values = def.Values or def.Value
		local value = if type(values) == "table" then (values[tier] or values[1] or values) else values
		description = (string.gsub(tostring(raw), "{(%w*)}", function(key)
			if type(value) == "table" then
				local v = value[key] or value[1]
				return if v ~= nil then tostring(v) else nil
			end
			return if value ~= nil then tostring(value) else nil
		end))
	end
	return {
		Id = id,
		Name = tostring(def.Name or def.DisplayName or prettify(id)),
		God = god,
		GodName = g.Name,
		Color = g.Color,
		Glyph = tostring(def.Glyph or g.Glyph),
		Rarity = if RARITY[tier] then tier else "Common",
		Description = description or "",
		Champion = def.Champion or def.ChampionId,
	}
end

local function altarUpgrades(): { any }
	local out = {}
	local function add(id: any, up: any)
		table.insert(out, {
			Id = id,
			Name = tostring(up.Name or up.DisplayName or prettify(id)),
			Description = tostring(up.Description or up.Desc or ""),
			MaxRank = tonumber(up.MaxRank) or (if type(up.Ranks) == "number" then up.Ranks else nil) or (if type(up.Costs) == "table" and #up.Costs > 0 then #up.Costs else 5),
			Glyph = tostring(up.Glyph or ALTAR_GLYPHS[tostring(id)] or "❖"),
			Order = tonumber(up.Order or up.SortOrder) or 99,
			Source = up,
		})
	end
	local Altar = trialsModule("Altar")
	if Altar then
		local map = Altar.Upgrades or Altar.Definitions or Altar.ById
		local order = Altar.Order
		if type(order) == "table" and type(map) == "table" then
			for _, id in order do
				if type(map[id]) == "table" then
					add(id, map[id])
				end
			end
		else
			local source = if type(map) == "table" then map elseif type(Altar.List) == "table" then Altar.List else Altar
			for key, up in source do
				if type(up) == "table" and (up.Id ~= nil or (type(key) == "string" and (up.Name or up.Cost or up.Costs))) then
					add(up.Id or key, up)
				end
			end
			if #source == 0 then
				table.sort(out, function(a, b)
					if a.Order ~= b.Order then
						return a.Order < b.Order
					end
					return a.Name < b.Name
				end)
			end
		end
	end
	if #out == 0 then
		for _, up in DEFAULT_ALTAR do
			add(up.Id, up)
		end
	end
	return out
end

-- Cost of the next rank (nil when maxed).
local function altarCost(up: any, rank: number): number?
	if rank >= up.MaxRank then
		return nil
	end
	local Altar = trialsModule("Altar")
	local costFn = Altar and (Altar.NextCost or Altar.Cost)
	if type(costFn) == "function" then
		local ok, cost = pcall(costFn, up.Id, rank)
		if ok and tonumber(cost) then
			return tonumber(cost)
		end
	end
	local src = up.Source or {}
	if type(src.Costs) == "table" and tonumber(src.Costs[rank + 1]) then
		return tonumber(src.Costs[rank + 1])
	end
	if type(src.Cost) == "table" and tonumber(src.Cost[rank + 1]) then
		return tonumber(src.Cost[rank + 1])
	end
	if tonumber(src.Cost) then
		return tonumber(src.Cost) * (rank + 1)
	end
	if tonumber(src.BaseCost) then
		return tonumber(src.BaseCost) + (tonumber(src.CostStep) or tonumber(src.BaseCost)) * rank
	end
	return 40 * (rank + 1)
end

local layoutCache: { RunId: any, Layout: { string } }? = nil

local function realmDef(): any
	local Realms = trialsModule("Realms")
	if not Realms or not run then
		return nil
	end
	return lookup(Realms.Realms, run.RealmId) or lookup(Realms.Realms, run.Realm) or lookup(Realms, run.Realm)
end

local function roomLayout(): { string }
	if run and layoutCache and layoutCache.RunId == run.RunId then
		return layoutCache.Layout
	end
	local layout = run and (run.Rooms or run.RoomKinds or run.Layout)
	if type(layout) ~= "table" then
		local realm = realmDef()
		layout = realm and (realm.Layout or realm.Rooms or realm.Sequence or realm.RunLayout)
		local Realms = trialsModule("Realms")
		if type(layout) ~= "table" and Realms then
			layout = Realms.Layout or Realms.RunLayout
		end
	end
	local out = {}
	if type(layout) == "table" then
		for i, entry in layout do
			if type(i) == "number" then
				out[i] = if type(entry) == "table" then tostring(entry.Kind or entry.Type or "Combat") else tostring(entry)
			end
		end
	end
	if #out == 0 then
		out = table.clone(DEFAULT_LAYOUT)
	end
	if run then
		layoutCache = { RunId = run.RunId, Layout = out }
	end
	return out
end

local function realmName(): string
	local realm = realmDef()
	local name = realm and (realm.DisplayName or realm.Name)
	if name then
		return string.upper(tostring(name))
	end
	if run and type(run.Realm) == "string" and string.find(string.lower(run.Realm), "necro") == nil then
		return string.upper(prettify(run.Realm))
	end
	return "SUNSCORCHED NECROPOLIS"
end

-- 1-based index of the current room.
local function roomNumber(): number
	local index = tonumber(run and run.RoomIndex) or 1
	return if zeroBasedRooms then index + 1 else math.max(index, 1)
end

local function roomCount(): number
	return tonumber(run and run.RoomCount) or #roomLayout()
end

local function mobDef(mobId: any): any
	local Mobs = trialsModule("Mobs")
	if not Mobs or mobId == nil then
		return nil
	end
	if type(Mobs.Get) == "function" then
		local ok, def = pcall(Mobs.Get, mobId)
		if ok and type(def) == "table" then
			return def
		end
	end
	return lookup(Mobs.Defs, mobId) or lookup(Mobs.Mobs, mobId)
end

local function mobName(model: Model): string
	local name = model:GetAttribute("DisplayName")
	if type(name) == "string" and name ~= "" then
		return name
	end
	local mobId = model:GetAttribute("MobId")
	local def = mobDef(mobId)
	if def and (def.DisplayName or def.Name) then
		return tostring(def.DisplayName or def.Name)
	end
	return if mobId then prettify(mobId) else model.Name
end

----------------------------------------------------------------------------------------------------
-- Network
----------------------------------------------------------------------------------------------------

local toastToken = 0
local function showToast(text: string, color: Color3?)
	if not ui.toast then
		return
	end
	toastToken += 1
	local token = toastToken
	ui.toast.Text = text
	ui.toast.TextColor3 = color or Theme.Text
	ui.toast.TextTransparency = 0
	ui.toast.Visible = true
	task.delay(2.4, function()
		if token == toastToken then
			tween(ui.toast, FADE, { TextTransparency = 1 })
		end
	end)
end

local function send(action: string, ...)
	if previewing then
		print("[Trials preview] TrialAction", action, ...)
		return
	end
	if TrialAction then
		TrialAction:FireServer(action, ...)
	else
		showToast("The Trials aren't ready on this server yet. Try again in a moment.", Theme.Warning)
	end
end

----------------------------------------------------------------------------------------------------
-- Building blocks
----------------------------------------------------------------------------------------------------

local function round(): UICorner
	return UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) })
end

local function outlined(props: { [string]: any }): TextLabel
	props.Font = props.Font or Enum.Font.GothamBlack
	props.TextStrokeColor3 = INK
	props.TextStrokeTransparency = props.TextStrokeTransparency or 0.2
	return UiKit.Label(props)
end

local function pill(parent: Instance, text: string, color: Color3, props: { [string]: any }): (Frame, TextLabel)
	local textSize = props.TextSize or 11
	props.TextSize = nil
	props.BackgroundColor3 = color
	props.Parent = parent
	local frame = UiKit.Create("Frame", props, { round() })
	local label = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = textSize,
		TextColor3 = INK,
		Parent = frame,
	})
	return frame, label
end

local function setButton(button: TextButton, enabled: boolean, color: Color3?)
	button.BackgroundColor3 = if enabled then (color or Theme.Accent) else Theme.PanelLight
	button.TextColor3 = if enabled then INK else Theme.Subtext
	button:SetAttribute("Enabled", enabled)
end

local function medallion(parent: Instance, size: number, championId: any, strokeColor: Color3?, props: { [string]: any }?): Frame
	local champion = ChampionDefinitions[championId or ""]
	local look = champion and champion.Appearance
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundColor3 = if look then look.Trim else Theme.PanelLight
	p.Parent = parent
	local frame = UiKit.Create("Frame", p, { round(), UiKit.Stroke(strokeColor or (look and look.Accent) or Theme.PanelStroke, 2) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = if look then look.Monogram else "?",
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size * 0.48),
		TextColor3 = if look then look.Accent else Theme.Text,
		Parent = frame,
	})
	return frame
end

-- A god sigil: a tinted diamond behind an inked disc with a ring and the god's glyph.
local function sigil(parent: Instance, size: number, color: Color3, glyph: string, props: { [string]: any }?): Frame
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundTransparency = 1
	p.Parent = parent
	local holder = UiKit.Create("Frame", p)
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(math.floor(size * 0.74), math.floor(size * 0.74)),
		Rotation = 45,
		BackgroundColor3 = color,
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Parent = holder,
	}, { UiKit.Corner(math.max(2, size // 12)) })
	local disc = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(math.floor(size * 0.8), math.floor(size * 0.8)),
		BackgroundColor3 = Theme.Panel,
		Parent = holder,
	}, { round(), UiKit.Stroke(color, math.max(1.5, size / 26)) })
	local ring = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.76, 0.76),
		BackgroundColor3 = color,
		BackgroundTransparency = 0.85,
		Parent = disc,
	}, { round() })
	local inner = UiKit.Stroke(color, 1)
	inner.Transparency = 0.45
	inner.Parent = ring
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = glyph,
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size * 0.42),
		TextColor3 = color,
		Parent = disc,
	})
	return holder
end

local function clearChildren(parent: Instance, keepClass: string?)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") and (keepClass == nil or not child:IsA(keepClass)) then
			child:Destroy()
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Mode
----------------------------------------------------------------------------------------------------

local function setMode(newMode: string?)
	if mode == newMode then
		refreshOverlays()
		return
	end
	mode = newMode
	if newMode ~= "Party" then
		pickerOpen = false
	end
	refreshOverlays()
	TrialsController.ModeChanged:Fire(mode)
end

local function isHost(): boolean
	return myParty ~= nil and sameUser(myParty.Host, myId())
end

local function myMember(): any
	for _, member in (myParty and myParty.Members) or {} do
		if sameUser(member.UserId, myId()) then
			return member
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Party screen
----------------------------------------------------------------------------------------------------

local champCards: { any } = {}

local function buildChampionCard(parent: Instance, position: UDim2): any
	local card = UiKit.Create("Frame", {
		Position = position,
		Size = UDim2.fromOffset(320, 158),
		BackgroundColor3 = Theme.PanelLight,
		Parent = parent,
	}, { UiKit.Corner(10), UiKit.Stroke(Theme.PanelStroke, 2) })
	local band = UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 58),
		BackgroundColor3 = Theme.Panel,
		Parent = card,
	}, { UiKit.Corner(10) })
	local gradient = UiKit.Create("UIGradient", { Rotation = 90, Parent = band })
	local medal = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(16, 24),
		Size = UDim2.fromOffset(62, 62),
		BackgroundColor3 = Theme.Panel,
		Parent = card,
	}, { round() })
	local medalStroke = UiKit.Stroke(Theme.Accent, 3)
	medalStroke.Parent = medal
	local monogram = UiKit.Label({ Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBlack, TextSize = 30, Parent = medal })
	UiKit.Label({
		Position = UDim2.fromOffset(92, 8),
		Size = UDim2.fromOffset(200, 14),
		Text = "YOUR CHAMPION",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Text,
		TextStrokeTransparency = 0.5,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local name = UiKit.Label({
		Position = UDim2.fromOffset(92, 62),
		Size = UDim2.fromOffset(216, 24),
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local role = UiKit.Label({
		Position = UDim2.fromOffset(92, 86),
		Size = UDim2.fromOffset(216, 16),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local tag = pill(card, "★ SIGNATURE ASPECTS", ICHOR, {
		Position = UDim2.fromOffset(16, 120),
		Size = UDim2.fromOffset(150, 22),
		TextSize = 11,
	})
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -12, 1, -12),
		Size = UDim2.fromOffset(110, 34),
		Text = "CHANGE",
		TextSize = 14,
		Parent = card,
	}, function()
		pickerOpen = true
		refreshOverlays()
	end)
	pcall(function() -- champion mastery button (Controllers/Trials/MasteryUi)
		require(script.Parent:FindFirstChild("MasteryUi") :: ModuleScript).CardButton(card, selectedChampion)
	end)
	local refs = { Gradient = gradient, Band = band, MedalStroke = medalStroke, Monogram = monogram, Name = name, Role = role, Tag = tag }
	table.insert(champCards, refs)
	return refs
end

local function refreshChampionCards()
	local champion = ChampionDefinitions[selectedChampion()]
	if not champion then
		return
	end
	local look = champion.Appearance or { Body = Theme.PanelLight, Trim = Theme.Accent, Accent = Theme.Accent, Monogram = "?" }
	for _, refs in champCards do
		refs.Band.BackgroundColor3 = look.Body
		refs.Gradient.Color = ColorSequence.new(look.Trim, look.Body)
		refs.MedalStroke.Color = look.Accent
		refs.Monogram.Text = look.Monogram
		refs.Monogram.TextColor3 = look.Accent
		refs.Name.Text = champion.DisplayName
		refs.Role.Text = string.upper(champion.Role or "")
		refs.Role.TextColor3 = look.Accent
		refs.Tag.Visible = SIGNATURE[champion.Id] == true
	end
end

local function chooseChampion(id: string)
	myChampion = id
	send("SetChampion", id)
	refreshParty()
end

local pickerCards: { [string]: { Frame: TextButton, Stroke: UIStroke } } = {}

local function buildPickerCard(champion: any, order: number, parent: Instance)
	local appearance = champion.Appearance or { Body = Theme.PanelLight, Trim = Theme.Accent, Accent = Theme.Accent, Monogram = "?" }
	local card: TextButton = UiKit.Create("TextButton", {
		Name = champion.Id,
		BackgroundColor3 = Theme.PanelLight,
		AutoButtonColor = false,
		Text = "",
		LayoutOrder = order,
		Parent = parent,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
	stroke.Parent = card
	UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 74),
		BackgroundColor3 = appearance.Body,
		Parent = card,
	}, {
		UiKit.Corner(10),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(appearance.Trim, appearance.Body), Rotation = 90 }),
	})
	local medal = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(CARD_SIZE.X / 2, 54),
		Size = UDim2.fromOffset(56, 56),
		BackgroundColor3 = Theme.Panel,
		Parent = card,
	}, { round(), UiKit.Stroke(appearance.Accent, 3) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = appearance.Monogram,
		Font = Enum.Font.GothamBlack,
		TextSize = 28,
		TextColor3 = appearance.Accent,
		Parent = medal,
	})
	if SIGNATURE[champion.Id] then
		pill(card, "★ SIGNATURE ASPECTS", ICHOR, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 5),
			Size = UDim2.fromOffset(122, 18),
			TextSize = 10,
			ZIndex = 2,
		})
	end
	UiKit.Label({
		Position = UDim2.fromOffset(0, 90),
		Size = UDim2.new(1, 0, 0, 24),
		Text = champion.DisplayName,
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 116),
		Size = UDim2.new(1, 0, 0, 16),
		Text = string.upper(champion.Role or ""),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = appearance.Accent,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 140),
		Size = UDim2.new(1, 0, 0, 16),
		Text = string.format("%d HP  ·  %s SPD", champion.MaxHealth or 0, tostring(champion.MoveSpeed or "")),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = card,
	})
	pcall(function() -- champion mastery level badge (Controllers/Trials/MasteryUi)
		require(script.Parent:FindFirstChild("MasteryUi") :: ModuleScript).Badge(card, champion.Id)
	end)
	card.MouseEnter:Connect(function()
		tween(medal, FAST, { Size = UDim2.fromOffset(62, 62) })
	end)
	card.MouseLeave:Connect(function()
		tween(medal, FAST, { Size = UDim2.fromOffset(56, 56) })
	end)
	card.Activated:Connect(function()
		chooseChampion(champion.Id)
	end)
	pickerCards[champion.Id] = { Frame = card, Stroke = stroke }
end

local function buildPicker()
	local root = UiKit.Create("Frame", {
		Name = "TrialsPicker",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(6, 5, 12),
		BackgroundTransparency = 0.35,
		Active = true,
		Visible = false,
		Parent = uiGui,
	})
	ui.picker = root
	local champions = playableChampions()
	local columns = math.min(#champions, math.max(4, math.ceil(#champions / 3)))
	local rows = math.ceil(#champions / math.max(columns, 1))
	local gridWidth = columns * CARD_SIZE.X + (columns - 1) * 14
	local gridHeight = rows * CARD_SIZE.Y + (rows - 1) * 14
	local panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(gridWidth + 48, gridHeight + 164),
		Parent = root,
	})
	UiKit.AutoScale(panel, 820)
	UiKit.Label({
		Position = UDim2.fromOffset(24, 18),
		Size = UDim2.new(1, -48, 0, 30),
		Text = "TRIALS  ·  CHOOSE YOUR CHAMPION",
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(24, 50),
		Size = UDim2.new(1, -48, 0, 16),
		Text = "Every champion brings their full kit. ★ Signature Aspects: that champion also gets Aspects that change their own abilities.",
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	local grid = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, 80),
		Size = UDim2.fromOffset(gridWidth, gridHeight),
		BackgroundTransparency = 1,
		Parent = panel,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CARD_SIZE.X, CARD_SIZE.Y),
			CellPadding = UDim2.fromOffset(14, 14),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for index, champion in champions do
		buildPickerCard(champion, index, grid)
	end
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -18),
		Size = UDim2.fromOffset(170, 46),
		Text = "DONE",
		TextSize = 20,
		Parent = panel,
	}, function()
		pickerOpen = false
		refreshOverlays()
	end)
end

local function refreshPicker()
	local selected = selectedChampion()
	for id, card in pickerCards do
		local chosen = id == selected
		card.Stroke.Color = if chosen then Theme.Accent else Theme.PanelStroke
		card.Stroke.Thickness = if chosen then 3 else 2
		card.Frame.BackgroundColor3 = if chosen then Color3.fromRGB(44, 36, 74) else Theme.PanelLight
	end
end

local function buildPartyScreen()
	local root = UiKit.Create("Frame", {
		Name = "TrialsParty",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(6, 5, 12),
		BackgroundTransparency = 0.35,
		Active = true,
		Visible = false,
		Parent = uiGui,
	})
	ui.partyRoot = root
	local panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(940, 600),
		Parent = root,
	})
	UiKit.AutoScale(panel, 820)
	local title = UiKit.Label({
		Position = UDim2.fromOffset(24, 14),
		Size = UDim2.fromOffset(520, 34),
		Text = "TRIALS OF THE PANTHEON",
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 2, Parent = title })
	UiKit.Label({
		Position = UDim2.fromOffset(24, 50),
		Size = UDim2.fromOffset(560, 16),
		Text = "Co-op roguelite  ·  1–4 players  ·  Realm I: Sunscorched Necropolis",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	ui.tabs = {}
	for i, tab in { "Party", "Altar" } do
		ui.tabs[tab] = UiKit.Button({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -24 - (2 - i) * 118, 0, 20),
			Size = UDim2.fromOffset(110, 36),
			Text = string.upper(tab),
			TextSize = 15,
			Parent = panel,
		}, function()
			partyTab = tab
			if tab == "Altar" then
				send("GetProgress")
			end
			refreshParty()
		end)
	end
	ui.headerIchor = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -270, 0, 20),
		Size = UDim2.fromOffset(150, 36),
		Text = "♦ 0",
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextColor3 = ICHOR,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = panel,
	})
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, 74),
		Size = UDim2.new(1, -48, 0, 2),
		BackgroundColor3 = Theme.PanelStroke,
		BorderSizePixel = 0,
		Parent = panel,
	})

	local function body(name: string): Frame
		return UiKit.Create("Frame", {
			Name = name,
			Position = UDim2.fromOffset(24, 88),
			Size = UDim2.fromOffset(892, 432),
			BackgroundTransparency = 1,
			Parent = panel,
		})
	end
	local function heading(parent: Instance, text: string, position: UDim2): TextLabel
		return UiKit.Label({
			Position = position,
			Size = UDim2.fromOffset(400, 16),
			Text = text,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = parent,
		})
	end

	-- Browse: open parties + create ------------------------------------------------------------
	local browse = body("Browse")
	ui.browse = browse
	heading(browse, "OPEN PARTIES ON THIS SERVER", UDim2.fromOffset(0, 0))
	ui.partyList = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.fromOffset(540, 406),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Theme.PanelStroke,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = browse,
	}, {
		UiKit.Corner(8),
		UiKit.Padding(8),
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }),
	})
	ui.partyEmpty = UiKit.Label({
		Position = UDim2.fromOffset(0, 150),
		Size = UDim2.fromOffset(540, 60),
		Text = "No open parties right now.\nCreate one; friends on this server can join it.",
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		Parent = browse,
	})
	buildChampionCard(browse, UDim2.fromOffset(572, 22))
	UiKit.Button({
		Position = UDim2.fromOffset(572, 196),
		Size = UDim2.fromOffset(320, 56),
		Text = "CREATE PARTY",
		TextSize = 22,
		Parent = browse,
	}, function()
		send("CreateParty")
		send("SetChampion", selectedChampion())
	end)
	UiKit.Label({
		Position = UDim2.fromOffset(572, 262),
		Size = UDim2.fromOffset(320, 70),
		Text = "Solo works too: create a party, add AI allies and start. Clear 8 rooms and beat the warden of the Necropolis.",
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = browse,
	})

	-- Lobby: in a party --------------------------------------------------------------------------
	local lobby = body("Lobby")
	ui.lobby = lobby
	ui.lobbyHeading = heading(lobby, "YOUR PARTY", UDim2.fromOffset(0, 0))
	ui.slots = {}
	for i = 1, MAX_PARTY do
		local row = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(0, 22 + (i - 1) * 86),
			Size = UDim2.fromOffset(540, 76),
			BackgroundColor3 = Theme.PanelLight,
			Parent = lobby,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
		stroke.Parent = row
		local medalSlot = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(14, 12),
			Size = UDim2.fromOffset(52, 52),
			BackgroundTransparency = 1,
			Parent = row,
		})
		local name = UiKit.Label({
			Position = UDim2.fromOffset(80, 14),
			Size = UDim2.fromOffset(260, 24),
			Font = Enum.Font.GothamBlack,
			TextSize = 19,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		local sub = UiKit.Label({
			Position = UDim2.fromOffset(80, 40),
			Size = UDim2.fromOffset(260, 18),
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		local host = pill(row, "★ HOST", ICHOR, {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -136, 0.5, 0),
			Size = UDim2.fromOffset(70, 22),
		})
		local ready, readyLabel = pill(row, "READY", Theme.Good, {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -14, 0.5, 0),
			Size = UDim2.fromOffset(110, 28),
			TextSize = 13,
		})
		ui.slots[i] = { Row = row, Stroke = stroke, MedalSlot = medalSlot, Name = name, Sub = sub, Host = host, Ready = ready, ReadyLabel = readyLabel, Key = "" }
	end
	buildChampionCard(lobby, UDim2.fromOffset(572, 22))
	heading(lobby, "AI ALLIES", UDim2.fromOffset(572, 196))
	ui.allyButtons = {}
	for n = 0, 3 do
		ui.allyButtons[n] = UiKit.Button({
			Position = UDim2.fromOffset(572 + n * 82, 216),
			Size = UDim2.fromOffset(74, 40),
			Text = tostring(n),
			TextSize = 18,
			Parent = lobby,
		}, function()
			if isHost() and n <= MAX_PARTY - #((myParty and myParty.Members) or {}) then
				allyBots = n
				refreshParty()
			end
		end)
	end
	heading(lobby, "AI DIFFICULTY", UDim2.fromOffset(572, 270))
	ui.difficultyButtons = {}
	local levels = (Config.Bots and Config.Bots.DifficultyOrder) or { "Easy", "Normal", "Hard" }
	for i, level in levels do
		ui.difficultyButtons[level] = UiKit.Button({
			Position = UDim2.fromOffset(572 + (i - 1) * 109, 290),
			Size = UDim2.fromOffset(101, 40),
			Text = string.upper(level),
			TextSize = 14,
			Parent = lobby,
		}, function()
			if isHost() then
				difficulty = level
				refreshParty()
			end
		end)
	end
	-- realm: ◀ name ▶ over the realms that exist (Realms.Available); locked ones show how to open them
	heading(lobby, "REALM", UDim2.fromOffset(572, 344))
	local Realms = trialsModule("Realms")
	ui.realmPick = Realms and Realms.DefaultRealm or "Necropolis"
	local function stepRealm(direction: number)
		local list = if Realms then Realms.Available() else {}
		if not isHost() or #list < 2 then
			return
		end
		local index = table.find(list, ui.realmPick) or 1
		ui.realmPick = list[(index - 1 + direction) % #list + 1]
		refreshParty()
	end
	ui.realmPrev = UiKit.Button({
		Position = UDim2.fromOffset(572, 364),
		Size = UDim2.fromOffset(40, 40),
		Text = "◀",
		TextSize = 16,
		Parent = lobby,
	}, function()
		stepRealm(-1)
	end)
	ui.realmName = UiKit.Label({
		Position = UDim2.fromOffset(618, 364),
		Size = UDim2.fromOffset(228, 40),
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextWrapped = true,
		Text = "",
		Parent = lobby,
	})
	ui.realmNext = UiKit.Button({
		Position = UDim2.fromOffset(852, 364),
		Size = UDim2.fromOffset(40, 40),
		Text = "▶",
		TextSize = 16,
		Parent = lobby,
	}, function()
		stepRealm(1)
	end)
	ui.lobbyHint = UiKit.Label({
		Position = UDim2.fromOffset(572, 410),
		Size = UDim2.fromOffset(320, 30),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = lobby,
	})

	-- Altar ----------------------------------------------------------------------------------------
	local altar = body("Altar")
	ui.altar = altar
	ui.altarIchor = UiKit.Label({
		Size = UDim2.fromOffset(300, 40),
		Text = "♦ 0",
		Font = Enum.Font.GothamBlack,
		TextSize = 34,
		TextColor3 = ICHOR,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = altar,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 2, Parent = ui.altarIchor })
	UiKit.Label({
		Position = UDim2.fromOffset(300, 4),
		Size = UDim2.fromOffset(592, 34),
		Text = "ICHOR  ·  earned by clearing rooms and bosses, kept between runs. Spend it on permanent blessings.",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = altar,
	})
	ui.altarRows = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 54),
		Size = UDim2.fromOffset(892, 378),
		BackgroundTransparency = 1,
		Parent = altar,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }) })

	-- Footer -----------------------------------------------------------------------------------------
	UiKit.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -20),
		Size = UDim2.fromOffset(120, 48),
		Text = "BACK",
		TextSize = 18,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = panel,
	}, function()
		TrialsController.Close()
	end)
	ui.leaveButton = UiKit.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 156, 1, -20),
		Size = UDim2.fromOffset(160, 48),
		Text = "LEAVE PARTY",
		TextSize = 16,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = panel,
	}, function()
		send("LeaveParty")
		myParty = nil
		refreshParty()
	end)
	ui.readyButton = UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -224, 1, -20),
		Size = UDim2.fromOffset(170, 48),
		Text = "READY",
		TextSize = 18,
		Parent = panel,
	}, function()
		local me = myMember()
		send("SetReady", not (me and me.Ready == true))
	end)
	ui.startButton = UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -20),
		Size = UDim2.fromOffset(190, 48),
		Text = "START RUN",
		TextSize = 20,
		Parent = panel,
	}, function()
		if ui.startButton:GetAttribute("Enabled") then
			send("StartRun", { AllyBots = allyBots, Difficulty = difficulty, Realm = ui.realmPick })
		elseif not isHost() then
			showToast("Only the party host can start the run.", Theme.Warning)
		else
			showToast("Everyone in the party must be ready.", Theme.Warning)
		end
	end)
end

local function openParties(): { any }
	local list = {}
	for _, party in parties do
		local members = party.Members or {}
		local mine = myParty ~= nil and party.PartyId == myParty.PartyId
		if not mine and (party.State == nil or party.State == "Forming") and #members < MAX_PARTY then
			table.insert(list, party)
		end
	end
	table.sort(list, function(a, b)
		return tostring(a.PartyId) < tostring(b.PartyId)
	end)
	return list
end

local function hostName(party: any): string
	for _, member in party.Members or {} do
		if sameUser(member.UserId, party.Host) then
			return tostring(member.Name or "?")
		end
	end
	local first = (party.Members or {})[1]
	return if first then tostring(first.Name or "?") else "?"
end

local function refreshBrowse()
	clearChildren(ui.partyList)
	local list = openParties()
	ui.partyEmpty.Visible = #list == 0
	for index, party in list do
		local members = party.Members or {}
		local row = UiKit.Create("Frame", {
			Size = UDim2.new(1, -4, 0, 62),
			BackgroundColor3 = Theme.PanelLight,
			LayoutOrder = index,
			Parent = ui.partyList,
		}, { UiKit.Corner(8), UiKit.Stroke(Theme.PanelStroke, 2) })
		local hostMember = members[1]
		for _, member in members do
			if sameUser(member.UserId, party.Host) then
				hostMember = member
			end
		end
		medallion(row, 42, hostMember and hostMember.ChampionId, nil, { Position = UDim2.fromOffset(10, 10) })
		UiKit.Label({
			Position = UDim2.fromOffset(64, 10),
			Size = UDim2.fromOffset(300, 22),
			Text = string.format("%s's party", hostName(party)),
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		local champs = {}
		for _, member in members do
			local champion = ChampionDefinitions[member.ChampionId or ""]
			table.insert(champs, if champion then champion.DisplayName else "?")
		end
		UiKit.Label({
			Position = UDim2.fromOffset(64, 34),
			Size = UDim2.fromOffset(320, 16),
			Text = string.format("%d / %d players  ·  %s", #members, MAX_PARTY, table.concat(champs, ", ")),
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		UiKit.Button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(100, 38),
			Text = "JOIN",
			TextSize = 16,
			Parent = row,
		}, function()
			send("JoinParty", party.PartyId)
			send("SetChampion", selectedChampion())
		end)
	end
end

local function refreshLobby()
	local members = (myParty and myParty.Members) or {}
	local host = isHost()
	allyBots = math.clamp(allyBots, 0, math.max(MAX_PARTY - #members, 0))
	ui.lobbyHeading.Text = string.format("YOUR PARTY  ·  %d / %d", #members, MAX_PARTY)
		.. (if myParty and myParty.PartyId ~= nil then "  ·  #" .. tostring(myParty.PartyId) else "")
	for i, slot in ui.slots do
		local member = members[i]
		local key = if member then string.format("%s|%s", tostring(member.UserId), tostring(member.ChampionId)) elseif i <= #members + allyBots then "bot" else "open"
		if key ~= slot.Key then
			slot.Key = key
			clearChildren(slot.MedalSlot)
			if member then
				medallion(slot.MedalSlot, 52, member.ChampionId)
			else
				local empty = UiKit.Create("Frame", {
					Size = UDim2.fromScale(1, 1),
					BackgroundColor3 = Theme.Panel,
					Parent = slot.MedalSlot,
				}, { round(), UiKit.Stroke(Theme.PanelStroke, 2) })
				UiKit.Label({
					Size = UDim2.fromScale(1, 1),
					Text = if key == "bot" then "⚙" else "+",
					Font = Enum.Font.GothamBlack,
					TextSize = 24,
					TextColor3 = Theme.Subtext,
					Parent = empty,
				})
			end
		end
		if member then
			local champion = ChampionDefinitions[member.ChampionId or ""]
			local me = sameUser(member.UserId, myId())
			slot.Row.BackgroundTransparency = 0
			slot.Stroke.Color = if me then Theme.Accent else Theme.PanelStroke
			slot.Name.Text = tostring(member.Name or "?") .. (if me then "  (you)" else "")
			slot.Name.TextColor3 = Theme.Text
			slot.Sub.Text = if champion then string.format("%s  ·  %s", string.upper(champion.DisplayName), string.upper(champion.Role or "")) else "CHOOSING..."
			slot.Sub.TextColor3 = if champion and champion.Appearance then champion.Appearance.Accent else Theme.Subtext
			slot.Host.Visible = sameUser(member.UserId, myParty.Host)
			slot.Ready.Visible = true
			slot.Ready.BackgroundColor3 = if member.Ready then Theme.Good else Theme.PanelStroke
			slot.ReadyLabel.Text = if member.Ready then "✓ READY" else "NOT READY"
			slot.ReadyLabel.TextColor3 = if member.Ready then INK else Theme.Text
		else
			slot.Row.BackgroundTransparency = 0.5
			slot.Stroke.Color = Theme.PanelStroke
			slot.Name.Text = if key == "bot" then "AI ally" else "Open slot"
			slot.Name.TextColor3 = Theme.Subtext
			slot.Sub.Text = if key == "bot" then string.upper(difficulty) .. " AI  ·  PICKS A CHAMPION" else "Friends on this server can join"
			slot.Sub.TextColor3 = Theme.Subtext
			slot.Host.Visible = false
			slot.Ready.Visible = false
		end
	end
	for n, button in ui.allyButtons do
		local allowed = host and n <= MAX_PARTY - #members
		button.BackgroundColor3 = if n == allyBots then Theme.Accent else Theme.PanelLight
		button.TextColor3 = if n == allyBots then INK elseif allowed then Theme.Text else Theme.Subtext
	end
	for level, button in ui.difficultyButtons do
		button.BackgroundColor3 = if level == difficulty then Theme.Accent else Theme.PanelLight
		button.TextColor3 = if level == difficulty then INK elseif host then Theme.Text else Theme.Subtext
	end
	local waiting = 0
	for _, member in members do
		if not member.Ready and not sameUser(member.UserId, myParty and myParty.Host) then
			waiting += 1
		end
	end
	if host then
		ui.lobbyHint.Text = if waiting > 0
			then string.format("Waiting for %d player%s to ready up.", waiting, if waiting == 1 then "" else "s")
			else "Everyone's ready. AI allies fill the empty slots. START when you are."
	else
		ui.lobbyHint.Text = "The host picks the AI allies and starts the run. Ready up when you've chosen your champion."
	end
	-- realm row: the host's pick (others see the host choose); a locked realm can't be started
	local Realms = trialsModule("Realms")
	local realmDefPick = Realms and (Realms.Realms[ui.realmPick] or Realms.Realms[Realms.DefaultRealm])
	local clears = (progress and progress.Clears) or {}
	local realmOpen = realmDefPick == nil or Realms.IsUnlocked(clears, realmDefPick.Id)
	local available = if Realms then Realms.Available() else {}
	local order = (realmDefPick and table.find(available, realmDefPick.Id)) or 1
	local numerals = { "I", "II", "III", "IV", "V" }
	ui.realmName.Text = string.format("%s%s · %s", if realmOpen then "" else "LOCKED · ", numerals[order] or tostring(order), string.upper(realmDefPick and realmDefPick.Name or "Sunscorched Necropolis"))
	ui.realmName.TextColor3 = if realmOpen then Theme.Accent else Theme.Subtext
	ui.realmPrev.Visible = host and #available > 1
	ui.realmNext.Visible = host and #available > 1
	if host and not realmOpen then
		local previous = available[order - 1]
		ui.lobbyHint.Text = string.format("Locked: beat %s to open it.", (Realms.Realms[previous] or {}).Name or "the realm before it")
	end
	local me = myMember()
	ui.readyButton.Text = if me and me.Ready then "✓ READY" else "READY"
	setButton(ui.readyButton, true, if me and me.Ready then Theme.Good else Theme.Accent)
	setButton(ui.startButton, host and waiting == 0 and realmOpen)
end

local altarRows: { [string]: any } = {}

local function refreshAltar()
	local ichor = tonumber(progress and progress.Ichor) or 0
	ui.altarIchor.Text = string.format("♦ %s", shortNumber(ichor))
	local ranks = (progress and progress.Altar) or {}
	for index, up in altarUpgrades() do
		local id = tostring(up.Id)
		local row = altarRows[id]
		if not row then
			local frame = UiKit.Create("Frame", {
				Size = UDim2.fromOffset(892, 68),
				BackgroundColor3 = Theme.PanelLight,
				LayoutOrder = index,
				Parent = ui.altarRows,
			}, { UiKit.Corner(8), UiKit.Stroke(Theme.PanelStroke, 2) })
			sigil(frame, 52, ICHOR, up.Glyph, { Position = UDim2.fromOffset(10, 8) })
			UiKit.Label({
				Position = UDim2.fromOffset(74, 12),
				Size = UDim2.fromOffset(330, 22),
				Text = up.Name,
				Font = Enum.Font.GothamBlack,
				TextSize = 18,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = frame,
			})
			UiKit.Label({
				Position = UDim2.fromOffset(74, 36),
				Size = UDim2.fromOffset(330, 18),
				Text = up.Description,
				Font = Enum.Font.Gotham,
				TextSize = 13,
				TextColor3 = Theme.Subtext,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = frame,
			})
			local pips = UiKit.Create("Frame", {
				Position = UDim2.fromOffset(430, 18),
				Size = UDim2.fromOffset(150, 32),
				BackgroundTransparency = 1,
				Parent = frame,
			})
			local rankLabel = UiKit.Label({
				Position = UDim2.fromOffset(430, 48),
				Size = UDim2.fromOffset(150, 14),
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				TextColor3 = Theme.Subtext,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = frame,
			})
			local cost = UiKit.Label({
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -130, 0.5, 0),
				Size = UDim2.fromOffset(120, 30),
				Font = Enum.Font.GothamBlack,
				TextSize = 20,
				TextColor3 = ICHOR,
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = frame,
			})
			local buy = UiKit.Button({
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -12, 0.5, 0),
				Size = UDim2.fromOffset(104, 40),
				Text = "BUY",
				TextSize = 16,
				Parent = frame,
			}, function()
				local r = altarRows[id]
				if r and r.Buy:GetAttribute("Enabled") then
					send("BuyAltar", up.Id)
				end
			end)
			row = { Pips = pips, Rank = rankLabel, Cost = cost, Buy = buy, Drawn = -1 }
			altarRows[id] = row
		end
		local rank = tonumber(byUser(ranks, up.Id) or ranks[id]) or 0
		if row.Drawn ~= rank then
			row.Drawn = rank
			clearChildren(row.Pips)
			for i = 1, up.MaxRank do
				local lit = i <= rank
				UiKit.Create("Frame", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromOffset(10 + (i - 1) * 26, 14),
					Size = UDim2.fromOffset(13, 13),
					Rotation = 45,
					BackgroundColor3 = if lit then ICHOR else Theme.Panel,
					BorderSizePixel = 0,
					Parent = row.Pips,
				}, { UiKit.Stroke(if lit then ICHOR:Lerp(Color3.new(0, 0, 0), 0.25) else Theme.PanelStroke, 2) })
			end
		end
		row.Rank.Text = string.format("RANK %d / %d", rank, up.MaxRank)
		local cost = altarCost(up, rank)
		if cost then
			row.Cost.Text = string.format("♦ %s", shortNumber(cost))
			row.Cost.TextColor3 = if ichor >= cost then ICHOR else Theme.Bad
			row.Buy.Text = "BUY"
			setButton(row.Buy, ichor >= cost, ICHOR)
		else
			row.Cost.Text = ""
			row.Buy.Text = "MAXED"
			setButton(row.Buy, false)
		end
	end
end

refreshParty = function()
	if not built then
		return
	end
	for tab, button in ui.tabs do
		local on = tab == partyTab
		button.BackgroundColor3 = if on then Theme.Accent else Theme.PanelLight
		button.TextColor3 = if on then INK else Theme.Text
	end
	ui.headerIchor.Text = string.format("♦ %s ICHOR", shortNumber(progress and progress.Ichor or 0))
	local inParty = myParty ~= nil
	ui.browse.Visible = partyTab == "Party" and not inParty
	ui.lobby.Visible = partyTab == "Party" and inParty
	ui.altar.Visible = partyTab == "Altar"
	ui.leaveButton.Visible = inParty
	ui.readyButton.Visible = inParty and partyTab == "Party"
	ui.startButton.Visible = inParty and partyTab == "Party" and isHost()
	ui.readyButton.Position = if ui.startButton.Visible then UDim2.new(1, -224, 1, -20) else UDim2.new(1, -24, 1, -20)
	refreshChampionCards()
	refreshPicker()
	if ui.browse.Visible then
		refreshBrowse()
	end
	if ui.lobby.Visible then
		refreshLobby()
	end
	if ui.altar.Visible then
		refreshAltar()
	end
end

----------------------------------------------------------------------------------------------------
-- Run HUD
----------------------------------------------------------------------------------------------------

local function buildHud()
	-- Left column: room progress, then the party.
	local column = UiKit.Create("Frame", {
		Name = "LeftColumn",
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.fromOffset(300, 330),
		BackgroundTransparency = 1,
		Parent = hudGui,
	})
	UiKit.AutoScale(column, 820)
	local panel = UiKit.Panel({
		Name = "Progress",
		Size = UDim2.fromOffset(300, 106),
		Parent = column,
	})
	ui.realmLabel = UiKit.Label({
		Position = UDim2.fromOffset(14, 9),
		Size = UDim2.fromOffset(240, 13),
		Text = "SUNSCORCHED NECROPOLIS",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	ui.roomLabel = UiKit.Label({
		Position = UDim2.fromOffset(14, 23),
		Size = UDim2.fromOffset(250, 22),
		Text = "ROOM 1 / 8",
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	ui.leaveRun = UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 8),
		Size = UDim2.fromOffset(26, 26),
		Text = "X",
		TextSize = 13,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Subtext,
		Parent = panel,
	}, function()
		if os.clock() < leaveArmedUntil then
			leaveArmedUntil = 0
			send("LeaveRun")
			-- out at once; later RunStates of this run are ignored
			leftRunId = if run then tostring(run.RunId) else nil
			run = nil
			runEnd = nil
			offer = nil
			shop = nil
			setMode(if myParty then "Party" else nil)
		else
			leaveArmedUntil = os.clock() + 3
			showToast("Click X again to leave the run.", Theme.Warning)
		end
	end)
	ui.pips = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(14, 50),
		Size = UDim2.fromOffset(272, 26),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	ui.waveLabel = UiKit.Label({
		Position = UDim2.fromOffset(14, 82),
		Size = UDim2.fromOffset(150, 16),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	ui.obolLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 79),
		Size = UDim2.fromOffset(120, 20),
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = OBOL,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = panel,
	})
	ui.roster = UiKit.Create("Frame", {
		Name = "Party",
		Position = UDim2.fromOffset(0, 116),
		Size = UDim2.fromOffset(240, 4 * 48),
		BackgroundTransparency = 1,
		Parent = column,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })
	ui.shopReopen = UiKit.Button({
		Position = UDim2.fromOffset(0, 116 + 4 * 48 + 4),
		Size = UDim2.fromOffset(150, 34),
		Text = "⚖  OPEN SHOP",
		TextSize = 14,
		BackgroundColor3 = OBOL,
		Visible = false,
		Parent = column,
	}, function()
		shopOpen = true
		refreshOverlays()
	end)

	-- Boss bar (top centre).
	local boss = UiKit.Create("Frame", {
		Name = "BossBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(560, 54),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = hudGui,
	})
	UiKit.AutoScale(boss, 820)
	ui.boss = boss
	ui.bossName = outlined({
		Size = UDim2.new(1, 0, 0, 24),
		Text = "GOLEM WARDEN",
		TextSize = 22,
		TextColor3 = Theme.Text,
		Parent = boss,
	})
	ui.bossPhase = outlined({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 6),
		Size = UDim2.fromOffset(120, 16),
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = BOSS,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = boss,
	})
	local back = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundColor3 = Color3.fromRGB(20, 18, 30),
		ClipsDescendants = true,
		Parent = boss,
	}, { UiKit.Corner(5), UiKit.Stroke(BOSS, 2) })
	ui.bossLag = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(255, 235, 220),
		BorderSizePixel = 0,
		Parent = back,
	}, { UiKit.Corner(5) })
	ui.bossFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BOSS_FILL,
		BorderSizePixel = 0,
		Parent = back,
	}, {
		UiKit.Corner(5),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 120, 90), Color3.fromRGB(255, 255, 255)), Rotation = 90 }),
	})
	ui.bossValue = outlined({
		Size = UDim2.fromScale(1, 1),
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		ZIndex = 2,
		Parent = back,
	})

	-- Boon strip (top right, under the MENU button).
	local strip = UiKit.Create("Frame", {
		Name = "Boons",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 60),
		Size = UDim2.fromOffset(300, 120),
		BackgroundTransparency = 1,
		Parent = hudGui,
	})
	UiKit.AutoScale(strip, 820)
	ui.stripTitle = outlined({
		Size = UDim2.new(1, 0, 0, 14),
		Text = "ASPECTS",
		TextSize = 11,
		Font = Enum.Font.GothamBold,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = strip,
	})
	ui.stripGrid = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 80),
		BackgroundTransparency = 1,
		Parent = strip,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(36, 36),
			CellPadding = UDim2.fromOffset(6, 6),
			StartCorner = Enum.StartCorner.TopRight,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	ui.tooltip = UiKit.Panel({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 104),
		Size = UDim2.fromOffset(280, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 0.02,
		Visible = false,
		ZIndex = 5,
		Parent = strip,
	})
	UiKit.Padding(10).Parent = ui.tooltip
	UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3), Parent = ui.tooltip })
	ui.tipGod = UiKit.Label({ Size = UDim2.new(1, 0, 0, 13), Font = Enum.Font.GothamBold, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = 1, ZIndex = 5, Parent = ui.tooltip })
	ui.tipName = UiKit.Label({ Size = UDim2.new(1, 0, 0, 20), Font = Enum.Font.GothamBlack, TextSize = 17, TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = 2, ZIndex = 5, Parent = ui.tooltip })
	ui.tipText = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Font = Enum.Font.Gotham,
		TextSize = 13,
		RichText = true,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = 3,
		ZIndex = 5,
		Parent = ui.tooltip,
	})

	-- Banner (room cleared / wave incoming / new room).
	local banner = UiKit.Create("Frame", {
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.26),
		Size = UDim2.fromOffset(760, 104),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = hudGui,
	})
	UiKit.AutoScale(banner, 820)
	ui.banner = banner
	ui.bannerTitle = outlined({ Size = UDim2.new(1, 0, 0, 62), TextSize = 54, Parent = banner })
	ui.bannerLine = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 66),
		Size = UDim2.fromOffset(160, 4),
		BorderSizePixel = 0,
		Parent = banner,
	})
	ui.bannerSub = outlined({
		Position = UDim2.fromOffset(0, 74),
		Size = UDim2.new(1, 0, 0, 24),
		TextSize = 19,
		Font = Enum.Font.GothamBold,
		Parent = banner,
	})

	-- Revive prompt.
	local prompt: TextButton = UiKit.Create("TextButton", {
		Name = "RevivePrompt",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -150),
		Size = UDim2.fromOffset(330, 64),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.08,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = hudGui,
	}, { UiKit.Corner(10), UiKit.Stroke(Theme.Good, 2) })
	UiKit.AutoScale(prompt, 820)
	ui.revive = prompt
	local key = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.fromOffset(32, 32),
		BackgroundColor3 = Theme.Good,
		Parent = prompt,
	}, { UiKit.Corner(6) })
	ui.reviveKey = UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "E", Font = Enum.Font.GothamBlack, TextSize = 18, TextColor3 = INK, Parent = key })
	ui.reviveText = UiKit.Label({
		Position = UDim2.fromOffset(54, 10),
		Size = UDim2.fromOffset(264, 22),
		Text = "Hold E to revive",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = prompt,
	})
	local barBack = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(54, 38),
		Size = UDim2.fromOffset(262, 10),
		BackgroundColor3 = Color3.fromRGB(20, 20, 28),
		Parent = prompt,
	}, { UiKit.Corner(4) })
	ui.reviveFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Theme.Good,
		BorderSizePixel = 0,
		Parent = barBack,
	}, { UiKit.Corner(4) })
end

local function drawPips()
	clearChildren(ui.pips)
	local layout = roomLayout()
	local count = roomCount()
	local current = roomNumber()
	local spacing = math.min(34, math.floor(272 / math.max(count, 1)))
	local size = math.min(26, spacing - 4)
	for i = 1, count do
		local kindName = layout[i] or "Combat"
		if i == current and run and run.RoomKind then
			kindName = tostring(run.RoomKind)
		end
		local kind = KINDS[kindName] or KINDS.Combat
		local done = i < current or (i == current and run and (run.Phase == "Cleared" or run.Phase == "Ended"))
		local here = i == current
		local pip = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset((i - 1) * spacing + spacing / 2, 13),
			Size = UDim2.fromOffset(if here then size + 4 else size, if here then size + 4 else size),
			BackgroundColor3 = if here then Color3.fromRGB(44, 36, 74) elseif done then Theme.PanelStroke else Theme.Panel,
			Parent = ui.pips,
		}, { round() })
		local stroke = UiKit.Stroke(if here then Theme.Accent elseif kindName == "Boss" then BOSS elseif kindName == "Elite" then ELITE else Theme.PanelStroke, if here then 2.5 else 1.5)
		stroke.Parent = pip
		UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = if done and not here then "✓" else kind.Glyph,
			Font = Enum.Font.GothamBlack,
			TextSize = if here then 15 else 12,
			TextColor3 = if done and not here then Theme.Subtext elseif here then kind.Color else kind.Color:Lerp(Theme.Panel, 0.35),
			Parent = pip,
		})
	end
end

local function members(): { any }
	local list = (run and run.Members) or (myParty and myParty.Members) or {}
	return if type(list) == "table" then list else {}
end

local botModels: { [string]: Model } = {}

local function memberModel(member: any): Model?
	if typeof(member.Model) == "Instance" then
		return member.Model
	end
	local uid = tonumber(member.UserId)
	if uid and uid > 0 then
		local p = Players:GetPlayerByUserId(uid)
		return p and p.Character
	end
	local name = member.Name
	if not name then
		return nil
	end
	local cached = botModels[tostring(name)]
	if cached and cached.Parent then
		return cached
	end
	for _, model in CollectionService:GetTagged("Combatant") do
		if model:IsA("Model") and not model:GetAttribute("IsMob") and (model.Name == name or model:GetAttribute("DisplayName") == name) then
			botModels[tostring(name)] = model
			return model
		end
	end
	return nil
end

local function memberHealth(member: any): (number, number)
	local model = memberModel(member)
	if model then
		local max = math.max(tonumber(model:GetAttribute("MaxHealth")) or 1, 1)
		return math.clamp(tonumber(model:GetAttribute("Health")) or 0, 0, max), max
	end
	local max = math.max(tonumber(member.MaxHealth) or 1, 1)
	return math.clamp(tonumber(member.Health) or max, 0, max), max
end

local function isDowned(member: any): boolean
	if run and listHasUser(run.Downed, member.UserId) then
		return true
	end
	return member.Downed == true
end

local rosterRows: { any } = {}
local rosterKey = ""

local function rebuildRoster()
	local list = members()
	-- a Dungeon Finder group (up to 10): RaidUi's group frames stand in for this roster
	ui.roster.Visible = player:GetAttribute("LfgGroup") == nil
	local parts = {}
	for _, member in list do
		table.insert(parts, tostring(member.UserId or member.Name) .. ":" .. tostring(member.ChampionId))
	end
	local key = table.concat(parts, ",")
	if key == rosterKey then
		-- same faces: point the rows at this snapshot's members (downed / health come from the latest state)
		for index, entry in rosterRows do
			if list[index] then
				entry.Member = list[index]
			end
		end
		return
	end
	rosterKey = key
	clearChildren(ui.roster)
	rosterRows = {}
	for index, member in list do
		local me = sameUser(member.UserId, myId())
		local row = UiKit.Create("Frame", {
			Size = UDim2.fromOffset(240, 42),
			BackgroundColor3 = Theme.Panel,
			BackgroundTransparency = 0.15,
			LayoutOrder = index,
			Parent = ui.roster,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(if me then Theme.Accent else Theme.PanelStroke, if me then 2 else 1.5)
		stroke.Parent = row
		local medal = medallion(row, 32, member.ChampionId, nil, { Position = UDim2.fromOffset(6, 5) })
		local name = UiKit.Label({
			Position = UDim2.fromOffset(46, 4),
			Size = UDim2.fromOffset(186, 16),
			Text = tostring(member.Name or "?") .. (if member.IsBot then "  ·  AI" else ""),
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		local back = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(46, 24),
			Size = UDim2.fromOffset(184, 9),
			BackgroundColor3 = Color3.fromRGB(20, 20, 28),
			Parent = row,
		}, { UiKit.Corner(3) })
		local fill = UiKit.Create("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = if me then Theme.Good else Theme.Ally,
			BorderSizePixel = 0,
			Parent = back,
		}, { UiKit.Corner(3) })
		local downed = outlined({
			Position = UDim2.fromOffset(46, 20),
			Size = UDim2.fromOffset(184, 16),
			Text = "✖ DOWNED",
			TextSize = 13,
			TextColor3 = Theme.Bad,
			TextXAlignment = Enum.TextXAlignment.Left,
			Visible = false,
			Parent = row,
		})
		table.insert(rosterRows, { Member = member, Row = row, Medal = medal, Name = name, Back = back, Fill = fill, Downed = downed, Me = me })
	end
	ui.roster.Size = UDim2.fromOffset(240, math.max(#list, 1) * 48)
end

local function updateRosterHealth()
	for _, entry in rosterRows do
		local health, max = memberHealth(entry.Member)
		local down = isDowned(entry.Member) or health <= 0
		entry.Fill.Size = UDim2.fromScale(if down then 0 else health / max, 1)
		entry.Back.Visible = not down
		entry.Downed.Visible = down
		entry.Row.BackgroundColor3 = if down then Color3.fromRGB(48, 16, 22) else Theme.Panel
		entry.Medal.BackgroundTransparency = if down then 0.6 else 0
	end
end

local stripKey = ""
local pinnedTip: any = nil

local function showTip(info: BoonInfo?)
	if not info then
		ui.tooltip.Visible = false
		return
	end
	local rarity = RARITY[info.Rarity] or RARITY.Common
	ui.tipGod.Text = string.format("%s  ·  %s", string.upper(info.GodName), rarity.Label)
	ui.tipGod.TextColor3 = info.Color
	ui.tipName.Text = info.Name
	ui.tipName.TextColor3 = rarity.Color:Lerp(Theme.Text, 0.4)
	ui.tipText.Text = highlightNumbers(info.Description, info.Color)
	ui.tooltip.Visible = true
end

local function rebuildStrip()
	local boons = byUser(run and run.Boons, myId())
	if type(boons) ~= "table" then
		boons = {}
	end
	local parts = {}
	for _, b in boons do
		local id = if type(b) == "table" then b.Id else b
		local rarity = if type(b) == "table" then b.Rarity else nil
		table.insert(parts, tostring(id) .. "/" .. tostring(rarity))
	end
	local key = table.concat(parts, ",")
	if key == stripKey then
		return
	end
	stripKey = key
	clearChildren(ui.stripGrid)
	pinnedTip = nil
	showTip(nil)
	ui.stripTitle.Text = if #boons > 0 then string.format("ASPECTS  ·  %d", #boons) else "NO ASPECTS YET"
	for index, b in boons do
		local id = if type(b) == "table" then b.Id else b
		local info = boonInfo(id, if type(b) == "table" then b.Rarity else nil)
		local rarity = RARITY[info.Rarity] or RARITY.Common
		local button: TextButton = UiKit.Create("TextButton", {
			Text = "",
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			LayoutOrder = index,
			Parent = ui.stripGrid,
		})
		local icon = sigil(button, 36, info.Color, info.Glyph)
		-- rarity dot
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.fromScale(1, 1),
			Size = UDim2.fromOffset(10, 10),
			BackgroundColor3 = rarity.Color,
			ZIndex = 2,
			Parent = icon,
		}, { round(), UiKit.Stroke(INK, 1.5) })
		button.MouseEnter:Connect(function()
			showTip(info)
		end)
		button.MouseLeave:Connect(function()
			showTip(pinnedTip)
		end)
		button.Activated:Connect(function()
			pinnedTip = if pinnedTip == info then nil else info
			showTip(pinnedTip)
		end)
	end
	local rows = math.ceil(#boons / 7)
	ui.stripGrid.Size = UDim2.new(1, 0, 0, math.max(rows, 1) * 42)
	ui.tooltip.Position = UDim2.new(1, 0, 0, 18 + math.max(rows, 1) * 42 + 4)
end

local bannerToken = 0
local function showBanner(title: string, sub: string, color: Color3, hold: boolean?)
	if not built then
		return
	end
	bannerToken += 1
	local token = bannerToken
	ui.banner.Visible = true
	ui.bannerTitle.Text = title
	ui.bannerTitle.TextColor3 = color
	ui.bannerSub.Text = sub
	ui.bannerLine.BackgroundColor3 = color
	for _, label in { ui.bannerTitle, ui.bannerSub } do
		label.TextTransparency = 0
		label.TextStrokeTransparency = 0.2
	end
	ui.bannerLine.BackgroundTransparency = 0
	if animating() then
		ui.bannerTitle.Position = UDim2.fromOffset(0, -14)
		tween(ui.bannerTitle, POP, { Position = UDim2.fromOffset(0, 0) })
		ui.bannerLine.Size = UDim2.fromOffset(0, 4)
		tween(ui.bannerLine, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = UDim2.fromOffset(160, 4) })
	end
	if hold then
		return
	end
	task.delay(2.2, function()
		if token ~= bannerToken then
			return
		end
		for _, label in { ui.bannerTitle, ui.bannerSub } do
			tween(label, FADE, { TextTransparency = 1, TextStrokeTransparency = 1 })
		end
		tween(ui.bannerLine, FADE, { BackgroundTransparency = 1 })
		task.delay(0.35, function()
			if token == bannerToken then
				ui.banner.Visible = false
			end
		end)
	end)
end

----------------------------------------------------------------------------------------------------
-- World: exit doors and reward pickups
----------------------------------------------------------------------------------------------------

local doorBoards: { [string]: { Billboard: BillboardGui, Anchor: BasePart?, Votes: Frame, Key: string } } = {}
local pickups: { { Part: BasePart, Board: BillboardGui, Expires: number } } = {}

local function getWorldFolder(): Folder
	if worldFolder and worldFolder.Parent then
		return worldFolder
	end
	local folder = Instance.new("Folder")
	folder.Name = if previewing then "TrialsPreviewWorld" else "TrialsClient"
	folder.Archivable = false
	folder.Parent = workspace
	worldFolder = folder
	return folder
end

local function anchorPart(position: Vector3): BasePart
	local part = Instance.new("Part")
	part.Name = "TrialsAnchor"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.2, 0.2, 0.2)
	part.Position = position
	part.Parent = getWorldFolder()
	return part
end

local function billboardParent(): Instance
	if player then
		return player:WaitForChild("PlayerGui")
	end
	return getWorldFolder()
end

-- The door's part in the room built by RealmBuilder (Workspace.Trials.Run_<id>.Room_<n>.Doors).
local function findDoorPart(door: any, index: number): BasePart?
	local trials = workspace:FindFirstChild("Trials")
	local runFolder = trials and run and trials:FindFirstChild("Run_" .. tostring(run.RunId))
	local room = runFolder and runFolder:FindFirstChild("Room_" .. tostring(run.RoomIndex))
	local doors = room and room:FindFirstChild("Doors")
	if not doors then
		return nil
	end
	local found: Instance? = doors:FindFirstChild(tostring(door.Id)) or doors:FindFirstChild("Door_" .. tostring(door.Id))
	if not found then
		for _, child in doors:GetDescendants() do
			if child:GetAttribute("DoorId") ~= nil and tostring(child:GetAttribute("DoorId")) == tostring(door.Id) then
				found = child
				break
			end
		end
	end
	if not found then
		local children = doors:GetChildren()
		table.sort(children, function(a, b)
			return a.Name < b.Name
		end)
		found = children[index]
	end
	if found and found:IsA("Model") then
		return found.PrimaryPart or found:FindFirstChildWhichIsA("BasePart", true)
	end
	return if found and found:IsA("BasePart") then found else nil
end

local function doorVoters(door: any): { any }
	local voters = {}
	if type(door.Votes) == "table" then
		for _, uid in door.Votes do
			table.insert(voters, uid)
		end
	elseif run and type(run.Votes) == "table" then
		for uid, doorId in run.Votes do
			if tostring(doorId) == tostring(door.Id) then
				table.insert(voters, uid)
			end
		end
	end
	return voters
end

local function clearDoors()
	for _, board in doorBoards do
		board.Billboard:Destroy()
		if board.Anchor then
			board.Anchor:Destroy()
		end
	end
	doorBoards = {}
end

local function refreshDoors()
	local doors = run and run.Doors
	local show = (mode == "Run" or previewing) and type(doors) == "table" and #doors > 0 and run.Phase ~= "Fighting" and run.Phase ~= "Ended"
	if not show then
		clearDoors()
		return
	end
	local seen = {}
	for index, door in doors do
		local id = string.format("%s:%s:%s", tostring(run.RunId), tostring(run.RoomIndex), tostring(door.Id or index))
		seen[id] = true
		local board = doorBoards[id]
		if not board then
			local anchor: BasePart? = nil
			local adornee: BasePart? = nil
			if typeof(door.Position) == "Vector3" then
				anchor = anchorPart(door.Position)
				adornee = anchor
			else
				adornee = findDoorPart(door, index)
			end
			if adornee then
				local kind = KINDS[tostring(door.Kind)] or { Glyph = "?", Color = Theme.Text, Label = string.upper(prettify(door.Kind)) }
				local billboard = Instance.new("BillboardGui")
				billboard.Name = "TrialsDoor"
				billboard.Adornee = adornee
				billboard.AlwaysOnTop = true
				billboard.LightInfluence = 0
				billboard.Size = UDim2.fromOffset(130, 150)
				billboard.StudsOffset = Vector3.new(0, 9, 0)
				billboard.MaxDistance = 300
				billboard.ResetOnSpawn = false
				local icon = sigil(billboard, 78, kind.Color, kind.Glyph, {
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.new(0.5, 0, 0, 0),
				})
				icon.Name = "Icon"
				outlined({
					Position = UDim2.fromOffset(0, 80),
					Size = UDim2.new(1, 0, 0, 22),
					Text = kind.Label,
					TextSize = 18,
					TextColor3 = kind.Color,
					Parent = billboard,
				})
				local votes = UiKit.Create("Frame", {
					Position = UDim2.fromOffset(0, 106),
					Size = UDim2.new(1, 0, 0, 28),
					BackgroundTransparency = 1,
					Parent = billboard,
				}, {
					UiKit.Create("UIListLayout", {
						FillDirection = Enum.FillDirection.Horizontal,
						HorizontalAlignment = Enum.HorizontalAlignment.Center,
						Padding = UDim.new(0, 4),
					}),
				})
				billboard.Parent = billboardParent()
				if animating() then
					icon.Size = UDim2.fromOffset(20, 20)
					tween(icon, POP, { Size = UDim2.fromOffset(78, 78) })
				end
				board = { Billboard = billboard, Anchor = anchor, Votes = votes, Key = "?" }
				doorBoards[id] = board
			end
		end
		if board then
			local voters = doorVoters(door)
			local keyParts = {}
			for _, uid in voters do
				table.insert(keyParts, tostring(uid))
			end
			local key = table.concat(keyParts, ",")
			if key ~= board.Key then
				board.Key = key
				clearChildren(board.Votes, "UIListLayout")
				for _, uid in voters do
					local champion = nil
					for _, member in members() do
						if sameUser(member.UserId, uid) then
							champion = member.ChampionId
						end
					end
					medallion(board.Votes, 26, champion, if sameUser(uid, myId()) then Theme.Accent else nil)
				end
				if #voters == 0 then
					outlined({
						Size = UDim2.fromOffset(130, 18),
						Text = "Stand on plate",
						TextSize = 12,
						Font = Enum.Font.GothamBold,
						TextColor3 = Theme.Subtext,
						Parent = board.Votes,
					})
				end
			end
		end
	end
	for id, board in doorBoards do
		if not seen[id] then
			board.Billboard:Destroy()
			if board.Anchor then
				board.Anchor:Destroy()
			end
			doorBoards[id] = nil
		end
	end
end

local function clearPickups()
	for _, pickup in pickups do
		pickup.Part:Destroy()
		pickup.Board:Destroy()
	end
	pickups = {}
end

local function spawnPickup(data: any)
	if type(data) ~= "table" or typeof(data.Position) ~= "Vector3" then
		return
	end
	local kind = KINDS[tostring(data.Kind)] or KINDS.Boon
	local part = Instance.new("Part")
	part.Name = "TrialsReward"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.new(1.8, 1.8, 1.8)
	part.Material = Enum.Material.Neon
	part.Color = kind.Color
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Position = data.Position + Vector3.new(0, 2, 0)
	part.Parent = getWorldFolder()
	if animating() then
		tween(part, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Position = part.Position + Vector3.new(0, 0.8, 0) })
	end
	local board = Instance.new("BillboardGui")
	board.Name = "TrialsRewardLabel"
	board.Adornee = part
	board.AlwaysOnTop = true
	board.LightInfluence = 0
	board.Size = UDim2.fromOffset(90, 64)
	board.StudsOffset = Vector3.new(0, 2.6, 0)
	board.MaxDistance = 250
	board.ResetOnSpawn = false
	sigil(board, 40, kind.Color, kind.Glyph, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 0) })
	outlined({
		Position = UDim2.fromOffset(0, 42),
		Size = UDim2.new(1, 0, 0, 18),
		Text = if tonumber(data.Amount) then string.format("%s %s", tostring(data.Amount), kind.Label) else kind.Label,
		TextSize = 13,
		TextColor3 = kind.Color,
		Parent = board,
	})
	board.Parent = billboardParent()
	table.insert(pickups, { Part = part, Board = board, Expires = os.clock() + 90 })
end

-- The client can't see a pickup being collected, so it drops the marker when we walk over it,
-- when the room changes, or after a while.
local function updatePickups()
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	for i = #pickups, 1, -1 do
		local pickup = pickups[i]
		local near = root ~= nil and (Vector3.new(root.Position.X, 0, root.Position.Z) - Vector3.new(pickup.Part.Position.X, 0, pickup.Part.Position.Z)).Magnitude < 3.5
		if near or os.clock() > pickup.Expires or not pickup.Part.Parent then
			pickup.Part:Destroy()
			pickup.Board:Destroy()
			table.remove(pickups, i)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Boon offer
----------------------------------------------------------------------------------------------------

local offerCards: { any } = {}
local offerToken = 0

local function pickBoon(index: number)
	if not offer or picking then
		return
	end
	local card = offerCards[index]
	if not card or not card.Holder.Visible then
		return
	end
	picking = true
	local offerId = offer.OfferId
	send("PickBoon", offerId, index)
	offerToken += 1
	local token = offerToken
	if animating() then
		for i, c in offerCards do
			if i == index then
				tween(c.Scale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.12 })
				task.delay(0.12, function()
					tween(c.Group, TweenInfo.new(0.2), { GroupTransparency = 1 })
				end)
			else
				tween(c.Group, TweenInfo.new(0.18), { GroupTransparency = 1, Position = UDim2.new(0.5, 0, 0.5, 46) })
			end
		end
	end
	task.delay(if animating() then 0.34 else 0, function()
		if token == offerToken and offer and offer.OfferId == offerId then
			offer = nil
			picking = false
			refreshOverlays()
		end
	end)
end

local function buildOfferCard(index: number): any
	local holder = UiKit.Create("Frame", {
		Position = UDim2.fromOffset((index - 1) * (OFFER_CARD.X + 20), 56),
		Size = UDim2.fromOffset(OFFER_CARD.X, OFFER_CARD.Y),
		BackgroundTransparency = 1,
		Parent = ui.offerRoot,
	})
	local group = UiKit.Create("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = holder,
	})
	local scale = UiKit.Create("UIScale", { Parent = group })
	local face: TextButton = UiKit.Create("TextButton", {
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.new(1, -6, 1, -6),
		BackgroundColor3 = Theme.PanelLight,
		AutoButtonColor = false,
		Text = "",
		Parent = group,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(RARITY.Common.Color, 3)
	stroke.Parent = face
	local band = UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 124),
		BackgroundColor3 = Theme.Accent,
		BorderSizePixel = 0,
		Parent = face,
	}, {
		UiKit.Corner(10),
		UiKit.Create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 1) }),
		}),
	})
	local ribbon, ribbonLabel = pill(face, "COMMON", RARITY.Common.Color, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(84, 18),
		TextSize = 11,
		ZIndex = 2,
	})
	local sigilSlot = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 32),
		Size = UDim2.fromOffset(84, 84),
		BackgroundTransparency = 1,
		Parent = face,
	})
	local god = UiKit.Label({
		Position = UDim2.fromOffset(10, 122),
		Size = UDim2.new(1, -20, 0, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		Parent = face,
	})
	local name = UiKit.Label({
		Position = UDim2.fromOffset(10, 138),
		Size = UDim2.new(1, -20, 0, 24),
		Font = Enum.Font.GothamBlack,
		TextSize = 19,
		TextScaled = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = face,
	})
	local desc = UiKit.Label({
		Position = UDim2.fromOffset(14, 168),
		Size = UDim2.new(1, -28, 0, 76),
		Font = Enum.Font.Gotham,
		TextSize = 14,
		RichText = true,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = face,
	})
	local keyChip = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.fromOffset(30, 22),
		BackgroundColor3 = Theme.Panel,
		Parent = face,
	}, { UiKit.Corner(6), UiKit.Stroke(Theme.PanelStroke, 1.5) })
	UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = tostring(index), Font = Enum.Font.GothamBlack, TextSize = 13, Parent = keyChip })
	local card = { Holder = holder, Group = group, Scale = scale, Face = face, Stroke = stroke, Band = band, Ribbon = ribbon, RibbonLabel = ribbonLabel, SigilSlot = sigilSlot, God = god, Name = name, Desc = desc, KeyChip = keyChip, Hover = false }
	face.MouseEnter:Connect(function()
		if not picking then
			tween(scale, FAST, { Scale = 1.04 })
		end
	end)
	face.MouseLeave:Connect(function()
		if not picking then
			tween(scale, FAST, { Scale = 1 })
		end
	end)
	face.Activated:Connect(function()
		pickBoon(index)
	end)
	return card
end

local function buildOffer()
	local root = UiKit.Create("Frame", {
		Name = "BoonOffer",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.47),
		Size = UDim2.fromOffset(3 * OFFER_CARD.X + 40, 410),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = uiGui,
	})
	UiKit.AutoScale(root, 820)
	ui.offerRoot = root
	-- a soft dark backing so the cards read over the fight (the fight keeps going: no full-screen dim)
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(-18, -10),
		Size = UDim2.new(1, 36, 1, 20),
		BackgroundColor3 = Color3.fromRGB(8, 7, 14),
		BackgroundTransparency = 0.45,
		Parent = root,
	}, { UiKit.Corner(14) })
	ui.offerTitle = outlined({
		Size = UDim2.new(1, 0, 0, 30),
		Text = "CHOOSE AN ASPECT",
		TextSize = 26,
		Parent = root,
	})
	ui.offerSub = outlined({
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 16),
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = Theme.Subtext,
		Parent = root,
	})
	for i = 1, 3 do
		offerCards[i] = buildOfferCard(i)
	end
	ui.reroll = UiKit.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -2),
		Size = UDim2.fromOffset(220, 42),
		Text = "⇄  REROLL",
		TextSize = 16,
		Parent = root,
	}, function()
		if offer and not picking and ui.reroll:GetAttribute("Enabled") then
			send("Reroll", offer.OfferId)
			if animating() then
				for _, c in offerCards do
					tween(c.Group, TweenInfo.new(0.12), { GroupTransparency = 0.6 })
				end
			end
		end
	end)
end

local function fillOfferCard(card: any, choice: any)
	local info = boonInfo(choice.Id, choice.Rarity)
	local rarity = RARITY[info.Rarity] or RARITY.Common
	card.Stroke.Color = rarity.Color
	card.Stroke.Thickness = if info.Rarity == "Epic" then 4 else 3
	card.Ribbon.BackgroundColor3 = rarity.Color
	card.RibbonLabel.Text = rarity.Label
	card.Band.BackgroundColor3 = info.Color
	clearChildren(card.SigilSlot)
	sigil(card.SigilSlot, 84, info.Color, info.Glyph)
	local champion = info.Champion and ChampionDefinitions[info.Champion]
	card.God.Text = string.upper(info.GodName) .. (if champion then "  ·  " .. string.upper(champion.DisplayName) else "")
	card.God.TextColor3 = info.Color
	card.Name.Text = info.Name
	card.Desc.Text = highlightNumbers(info.Description, info.Color:Lerp(Theme.Text, 0.25))
	card.KeyChip.Visible = UserInputService.KeyboardEnabled
end

local function showOffer(data: any)
	if type(data) ~= "table" or type(data.Choices) ~= "table" or not built then
		return
	end
	offer = data
	picking = false
	offerToken += 1
	local count = math.min(#data.Choices, 3)
	local source = tostring(data.Source or "Room")
	ui.offerTitle.Text = if source == "Shrine" then "ASPECT SHRINE" elseif source == "Shop" then "CHOOSE YOUR ASPECT" else "CHOOSE AN ASPECT"
	ui.offerSub.Text = if UserInputService.KeyboardEnabled then "Click a card or press 1, 2 or 3" else "Tap a card"
	local width = count * OFFER_CARD.X + (count - 1) * 20
	local left = (3 * OFFER_CARD.X + 40 - width) / 2
	for i, card in offerCards do
		local choice = data.Choices[i]
		card.Holder.Visible = choice ~= nil and i <= 3
		card.Holder.Position = UDim2.fromOffset(left + (i - 1) * (OFFER_CARD.X + 20), 56)
		if choice then
			fillOfferCard(card, choice)
		end
		card.Scale.Scale = 1
		card.Group.GroupTransparency = 0
		card.Group.Position = UDim2.fromScale(0.5, 0.5)
	end
	local rerolls = tonumber(data.Rerolls) or 0
	ui.reroll.Text = string.format("⇄  REROLL  ·  %d LEFT", rerolls)
	setButton(ui.reroll, rerolls > 0, Theme.Ally)
	refreshOverlays()
	if animating() then
		for i, card in offerCards do
			card.Group.GroupTransparency = 1
			card.Group.Position = UDim2.new(0.5, 0, 0.5, 60)
			card.Scale.Scale = 0.7
			task.delay((i - 1) * 0.07, function()
				tween(card.Group, POP, { GroupTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) })
				tween(card.Scale, POP, { Scale = 1 })
			end)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Shop and choice room
----------------------------------------------------------------------------------------------------

local function buildShop()
	local root = UiKit.Panel({
		Name = "Shop",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(600, 400),
		Visible = false,
		Parent = uiGui,
	})
	UiKit.AutoScale(root, 820)
	ui.shopRoot = root
	UiKit.Label({
		Position = UDim2.fromOffset(24, 16),
		Size = UDim2.fromOffset(300, 32),
		Text = "⚖  SHOP",
		Font = Enum.Font.GothamBlack,
		TextSize = 28,
		TextColor3 = OBOL,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = root,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(24, 48),
		Size = UDim2.fromOffset(360, 16),
		Text = "Spend your obols. They're lost when the run ends.",
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = root,
	})
	ui.shopObols = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 20),
		Size = UDim2.fromOffset(180, 30),
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = OBOL,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = root,
	})
	ui.shopList = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, 80),
		Size = UDim2.new(1, -48, 0, 230),
		BackgroundTransparency = 1,
		Parent = root,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }) })
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -18),
		Size = UDim2.fromOffset(140, 44),
		Text = "DONE",
		TextSize = 18,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = root,
	}, function()
		shopOpen = false
		refreshOverlays()
	end)
end

local function myObols(): number
	return tonumber(byUser(run and run.Obols, myId())) or 0
end

local function shopItemInfo(item: any): (string, string, Color3, string)
	local kindName = tostring(item.Kind or "")
	if kindName == "Boon" then
		if item.BoonId then
			local info = boonInfo(item.BoonId, item.Rarity)
			return info.Name, item.Description or info.Description, info.Color, info.Glyph
		end
		return "Mystery Aspect", item.Description or "An Aspect from a random god.", Theme.Accent, "❖"
	elseif kindName == "Heal" then
		return "Healing Draught", item.Description or (if tonumber(item.Amount) then string.format("Restore %s health.", tostring(item.Amount)) else "Restore a chunk of your health."), Theme.Good, "✚"
	elseif kindName == "MaxHealth" then
		return "Ambrosia", item.Description or (if tonumber(item.Amount) then string.format("+%s max health for this run.", tostring(item.Amount)) else "Raise your max health for this run."), KINDS.MaxHealth.Color, "♥"
	elseif kindName == "Reroll" then
		return "Fate's Thread", item.Description or "+1 Aspect reroll.", Theme.Ally, "⇄"
	end
	local kind = KINDS[kindName]
	return item.Name or prettify(kindName), item.Description or "", if kind then kind.Color else Theme.Text, if kind then kind.Glyph else "❖"
end

local function refreshShop()
	if not shop then
		return
	end
	clearChildren(ui.shopList)
	local obols = myObols()
	ui.shopObols.Text = string.format("◉ %d", obols)
	local items = if type(shop.Items) == "table" then shop.Items else {}
	for index, item in items do
		local name, desc, color, glyph = shopItemInfo(item)
		local price = tonumber(item.Price) or 0
		local sold = item.Sold == true or item.Bought == true
		local row = UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 66),
			BackgroundColor3 = Theme.PanelLight,
			BackgroundTransparency = if sold then 0.5 else 0,
			LayoutOrder = index,
			Parent = ui.shopList,
		}, { UiKit.Corner(8) })
		local rarity = item.Kind == "Boon" and item.BoonId and RARITY[tostring(item.Rarity or "")]
		UiKit.Stroke(if rarity then rarity.Color else Theme.PanelStroke, 2).Parent = row
		sigil(row, 52, color, glyph, { Position = UDim2.fromOffset(8, 7) })
		UiKit.Label({
			Position = UDim2.fromOffset(70, 10),
			Size = UDim2.fromOffset(280, 22),
			Text = name,
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(70, 32),
			Size = UDim2.fromOffset(300, 30),
			Text = highlightNumbers(tostring(desc), color),
			RichText = true,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextWrapped = true,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = row,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -120, 0.5, 0),
			Size = UDim2.fromOffset(70, 26),
			Text = string.format("◉ %d", price),
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextColor3 = if obols >= price then OBOL else Theme.Bad,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
		local buy = UiKit.Button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(100, 38),
			Text = if sold then "SOLD" else "BUY",
			TextSize = 15,
			Parent = row,
		}, function() end)
		setButton(buy, not sold and obols >= price, OBOL)
		buy.Activated:Connect(function()
			if buy:GetAttribute("Enabled") and shop then
				send("Buy", shop.OfferId, index)
			end
		end)
	end
	ui.shopRoot.Size = UDim2.fromOffset(600, 80 + math.max(#items, 1) * 74 + 76)
	ui.shopList.Size = UDim2.new(1, -48, 0, math.max(#items, 1) * 74)
end

local function buildChoice()
	local root = UiKit.Create("Frame", {
		Name = "Choice",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.47),
		Size = UDim2.fromOffset(3 * 220 + 40, 330),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = uiGui,
	})
	UiKit.AutoScale(root, 820)
	ui.choiceRoot = root
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(-18, -10),
		Size = UDim2.new(1, 36, 1, 20),
		BackgroundColor3 = Color3.fromRGB(8, 7, 14),
		BackgroundTransparency = 0.45,
		Parent = root,
	}, { UiKit.Corner(14) })
	ui.choiceTitle = outlined({ Size = UDim2.new(1, 0, 0, 30), Text = "CHOOSE YOUR BLESSING", TextSize = 26, Parent = root })
	ui.choiceSub = outlined({
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 16),
		Text = "One pick for the whole party",
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = Theme.Subtext,
		Parent = root,
	})
	ui.choiceCards = {}
	for i, choice in CHOICES do
		local kind = KINDS[choice.Kind]
		local card: TextButton = UiKit.Create("TextButton", {
			Position = UDim2.fromOffset((i - 1) * 240, 60),
			Size = UDim2.fromOffset(220, 260),
			BackgroundColor3 = Theme.PanelLight,
			AutoButtonColor = false,
			Text = "",
			Parent = root,
		}, { UiKit.Corner(10) })
		local stroke = UiKit.Stroke(kind.Color, 3)
		stroke.Parent = card
		UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 120),
			BackgroundColor3 = kind.Color,
			BorderSizePixel = 0,
			Parent = card,
		}, {
			UiKit.Corner(10),
			UiKit.Create("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1) }),
			}),
		})
		sigil(card, 92, kind.Color, kind.Glyph, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 18) })
		UiKit.Label({
			Position = UDim2.fromOffset(10, 124),
			Size = UDim2.new(1, -20, 0, 26),
			Text = choice.Name,
			Font = Enum.Font.GothamBlack,
			TextSize = 22,
			TextColor3 = kind.Color,
			Parent = card,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(16, 156),
			Size = UDim2.new(1, -32, 0, 60),
			Text = choice.Text,
			Font = Enum.Font.Gotham,
			TextSize = 14,
			TextWrapped = true,
			TextColor3 = Theme.Subtext,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = card,
		})
		local keyChip = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -10),
			Size = UDim2.fromOffset(30, 22),
			BackgroundColor3 = Theme.Panel,
			Parent = card,
		}, { UiKit.Corner(6), UiKit.Stroke(Theme.PanelStroke, 1.5) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = tostring(i), Font = Enum.Font.GothamBlack, TextSize = 13, Parent = keyChip })
		local scale = UiKit.Create("UIScale", { Parent = card })
		card.MouseEnter:Connect(function()
			tween(scale, FAST, { Scale = 1.04 })
		end)
		card.MouseLeave:Connect(function()
			tween(scale, FAST, { Scale = 1 })
		end)
		card.Activated:Connect(function()
			TrialsController.PickChoice(choice.Kind)
		end)
		ui.choiceCards[choice.Kind] = { Card = card, Stroke = stroke, Index = i }
	end
end

-- Picks card `index` (1-3) of the open boon offer (gamepad bindings and test tooling).
function TrialsController.PickBoon(index: number)
	pickBoon(index)
end

function TrialsController.PickChoice(kind: string)
	if choiceSent then
		return
	end
	choiceSent = kind
	send("PickChoice", kind)
	refreshOverlays()
end

----------------------------------------------------------------------------------------------------
-- Run end
----------------------------------------------------------------------------------------------------

local function buildRunEnd()
	local root = UiKit.Create("Frame", {
		Name = "RunEnd",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(6, 5, 12),
		BackgroundTransparency = 0.3,
		Active = true,
		Visible = false,
		Parent = uiGui,
	})
	ui.endRoot = root
	local panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(800, 560),
		Parent = root,
	})
	UiKit.AutoScale(panel, 820)
	ui.endPanel = panel
	ui.endTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 58),
		Font = Enum.Font.GothamBlack,
		TextSize = 54,
		Parent = panel,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 3, Parent = ui.endTitle })
	ui.endSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 78),
		Size = UDim2.new(1, 0, 0, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		Parent = panel,
	})
	ui.endTiles = {}
	local captions = { "ROOMS CLEARED", "TIME", "KILLS", "ICHOR EARNED" }
	for i, caption in captions do
		local tile = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(30 + (i - 1) * 188, 110),
			Size = UDim2.fromOffset(176, 78),
			BackgroundColor3 = Theme.PanelLight,
			Parent = panel,
		}, { UiKit.Corner(8), UiKit.Stroke(Theme.PanelStroke, 2) })
		local value = UiKit.Label({
			Position = UDim2.fromOffset(0, 10),
			Size = UDim2.new(1, 0, 0, 34),
			Font = Enum.Font.GothamBlack,
			TextSize = 30,
			TextColor3 = if i == 4 then ICHOR else Theme.Text,
			Parent = tile,
		})
		local captionLabel = UiKit.Label({
			Position = UDim2.fromOffset(0, 50),
			Size = UDim2.new(1, 0, 0, 14),
			Text = caption,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Theme.Subtext,
			Parent = tile,
		})
		if i == 4 then
			ui.endLastCaption = captionLabel -- "GOLD EARNED" in a Pantheon Online dungeon run (fillRunEnd)
		end
		ui.endTiles[i] = value
	end
	local function header(text: string, x: number, width: number, align: Enum.TextXAlignment)
		UiKit.Label({
			Position = UDim2.fromOffset(x, 204),
			Size = UDim2.fromOffset(width, 14),
			Text = text,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Theme.Subtext,
			TextXAlignment = align,
			Parent = panel,
		})
	end
	header("PARTY", 44, 200, Enum.TextXAlignment.Left)
	header("DAMAGE", 290, 90, Enum.TextXAlignment.Right)
	header("KILLS", 390, 60, Enum.TextXAlignment.Right)
	header("ASPECTS TAKEN", 476, 280, Enum.TextXAlignment.Left)
	-- scrolls past four rows (a raid group has up to ten)
	ui.endRows = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(30, 224),
		Size = UDim2.fromOffset(740, 4 * 56),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Theme.Accent,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Parent = panel,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })

	ui.endMenuButton = UiKit.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 30, 1, -22),
		Size = UDim2.fromOffset(170, 48),
		Text = "MAIN MENU",
		TextSize = 17,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = panel,
	}, function()
		if runEnd and runEnd.Online == true then
			-- Pantheon Online dungeon run: RETURN takes the player back to the world at the gate now (the server answers
			-- with RunClosed, which closes this screen, in the same frame as the world flag)
			send("LeaveRun")
			return
		end
		runEnd = nil
		run = nil
		if myParty then
			send("LeaveParty")
			myParty = nil
		end
		setMode(nil)
	end)
	ui.endAltarButton = UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -244, 1, -22),
		Size = UDim2.fromOffset(150, 48),
		Text = "ALTAR",
		TextSize = 17,
		BackgroundColor3 = ICHOR,
		Parent = panel,
	}, function()
		runEnd = nil
		run = nil
		partyTab = "Altar"
		send("GetProgress")
		setMode("Party")
		refreshParty()
	end)
	ui.endAgainButton = UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -30, 1, -22),
		Size = UDim2.fromOffset(200, 48),
		Text = "PLAY AGAIN",
		TextSize = 20,
		Parent = panel,
	}, function()
		runEnd = nil
		run = nil
		partyTab = "Party"
		setMode("Party")
		refreshParty()
	end)
	-- champion mastery: XP bar, breakdown and level-up banner (Controllers/Trials/MasteryUi)
	local masteryOk, masteryErr = pcall(function()
		require(script.Parent:FindFirstChild("MasteryUi") :: ModuleScript).AttachRunEnd(panel, root)
	end)
	if not masteryOk then
		warn("[Trials] mastery strip unavailable: " .. tostring(masteryErr))
	end
end

local function fillRunEnd()
	local data = runEnd
	if not data then
		return
	end
	local victory = data.Victory == true
	ui.endTitle.Text = if victory then "VICTORY" else "DEFEAT"
	ui.endTitle.TextColor3 = if victory then ICHOR else Theme.Bad
	local count = tonumber(data.RoomCount) or roomCount()
	local endRealm = realmDef()
	ui.endSub.Text = string.format("%s  ·  %s", realmName(), if victory
		then ((endRealm and endRealm.VictoryLine) or "The guardian has fallen")
		else ((endRealm and endRealm.DefeatLine) or "The realm claims another party"))
	local totalKills = 0
	if type(data.Kills) == "table" then
		for _, n in data.Kills do
			totalKills += tonumber(n) or 0
		end
	else
		totalKills = tonumber(data.Kills) or 0
	end
	-- the party's total (AI allies' kills too); per-player rows below stay players-only
	totalKills = math.max(totalKills, tonumber(data.TotalKills) or 0)
	ui.endTiles[1].Text = string.format("%d / %d", tonumber(data.RoomsCleared) or 0, count)
	ui.endTiles[2].Text = clockText(data.Time)
	ui.endTiles[3].Text = shortNumber(totalKills)
	ui.endTiles[4].Text = "+" .. shortNumber(data.IchorEarned)
	-- Pantheon Online dungeon run (DungeonGateService): gold instead of Ichor, RETURN instead of the lobby buttons
	local online = data.Online == true
	if online then
		ui.endTiles[4].Text = "+" .. shortNumber(byUser(data.Gold, myId()) or 0)
	end
	if ui.endLastCaption then
		ui.endLastCaption.Text = if online then "GOLD EARNED" else "ICHOR EARNED"
	end
	if ui.endMenuButton then
		ui.endMenuButton.Text = if online then "RETURN" else "MAIN MENU"
	end
	for _, button in { ui.endAltarButton, ui.endAgainButton } do
		if button then
			button.Visible = not online
		end
	end
	clearChildren(ui.endRows)
	local list = data.Members or members()
	local boonsBy = data.Boons or (run and run.Boons)
	for index, member in list do
		if index > 10 then
			break
		end
		local me = sameUser(member.UserId, myId())
		local row = UiKit.Create("Frame", {
			Size = UDim2.new(1, -8, 0, 50),
			BackgroundColor3 = Theme.PanelLight,
			LayoutOrder = index,
			Parent = ui.endRows,
		}, { UiKit.Corner(8) })
		UiKit.Stroke(if me then Theme.Accent else Theme.PanelStroke, 2).Parent = row
		medallion(row, 36, member.ChampionId, nil, { Position = UDim2.fromOffset(8, 7) })
		UiKit.Label({
			Position = UDim2.fromOffset(52, 8),
			Size = UDim2.fromOffset(190, 18),
			Text = tostring(member.Name or "?"),
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		local champion = ChampionDefinitions[member.ChampionId or ""]
		UiKit.Label({
			Position = UDim2.fromOffset(52, 27),
			Size = UDim2.fromOffset(190, 14),
			Text = if champion then string.upper(champion.DisplayName) else "",
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = if champion and champion.Appearance then champion.Appearance.Accent else Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(260, 0),
			Size = UDim2.fromOffset(90, 50),
			Text = shortNumber(byUser(data.DamageDealt, member.UserId) or member.DamageDealt or 0),
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
		local kills = if type(data.Kills) == "table" then byUser(data.Kills, member.UserId) else member.Kills
		UiKit.Label({
			Position = UDim2.fromOffset(360, 0),
			Size = UDim2.fromOffset(60, 50),
			Text = if kills ~= nil then shortNumber(kills) else "–",
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
		local icons = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(446, 0),
			Size = UDim2.fromOffset(286, 50),
			BackgroundTransparency = 1,
			Parent = row,
		}, {
			UiKit.Create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 2),
			}),
		})
		local boons = byUser(boonsBy, member.UserId)
		if type(boons) == "table" and #boons > 0 then
			for i, b in boons do
				if i > 10 then
					UiKit.Label({ Size = UDim2.fromOffset(30, 26), Text = "+" .. tostring(#boons - 10), Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Theme.Subtext, Parent = icons })
					break
				end
				local info = boonInfo(if type(b) == "table" then b.Id else b, if type(b) == "table" then b.Rarity else nil)
				sigil(icons, 26, info.Color, info.Glyph)
			end
		else
			UiKit.Label({ Size = UDim2.fromOffset(120, 26), Text = "None", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = Theme.Subtext, TextXAlignment = Enum.TextXAlignment.Left, Parent = icons })
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Refresh
----------------------------------------------------------------------------------------------------

refreshHud = function()
	if not built then
		return
	end
	if run then
		local kindName = tostring(run.RoomKind or roomLayout()[roomNumber()] or "Combat")
		local kind = KINDS[kindName] or KINDS.Combat
		ui.realmLabel.Text = realmName()
		ui.roomLabel.Text = string.format("ROOM %d / %d  ·  %s", roomNumber(), roomCount(), kind.Label)
		local waveCount = tonumber(run.WaveCount) or 0
		local wave = tonumber(run.Wave) or 0
		if run.Phase == "Fighting" and waveCount > 0 then
			ui.waveLabel.Text = string.format("WAVE %d / %d", math.max(wave, 1), waveCount)
			ui.waveLabel.TextColor3 = Theme.Warning
		elseif run.Phase == "Cleared" then
			ui.waveLabel.Text = "ROOM CLEARED"
			ui.waveLabel.TextColor3 = Theme.Good
		elseif run.Phase == "Choosing" then
			ui.waveLabel.Text = "CHOOSING"
			ui.waveLabel.TextColor3 = Theme.Accent
		else
			ui.waveLabel.Text = ""
		end
		ui.obolLabel.Text = string.format("◉ %d", myObols())
		drawPips()
		rebuildRoster()
		updateRosterHealth()
		rebuildStrip()
	end
	refreshDoors()
end

refreshOverlays = function()
	if not built then
		return
	end
	local inRun = mode == "Run"
	local ended = runEnd ~= nil
	ui.partyRoot.Visible = mode == "Party" and not pickerOpen
	ui.picker.Visible = mode == "Party" and pickerOpen
	hudGui.Enabled = inRun and not ended
	ui.offerRoot.Visible = inRun and not ended and offer ~= nil and not offerHeld
	local shopLive = inRun and not ended and shop ~= nil and not offer
	ui.shopRoot.Visible = shopLive and shopOpen
	ui.shopReopen.Visible = shopLive and not shopOpen
	local choosing = inRun and not ended and run ~= nil and run.RoomKind == "Choice" and run.Phase == "Choosing" and run.Choice == nil and not offer and not shop
		and (type(run.ChoiceSpots) ~= "table" or ui.nearChoice ~= nil)
	ui.choiceRoot.Visible = choosing
	if choosing then
		-- a choice room's three props stand apart (RunState.ChoiceSpots): the card of the one the player stands at,
		-- alone and centred (nearChoice, from onHeartbeat)
		local only = ui.nearChoice
		for kind, entry in ui.choiceCards do
			local shown = only == nil or only == kind
			entry.Card.Visible = shown
			entry.Card.Position = if only ~= nil then UDim2.fromOffset(240, 60) else UDim2.fromOffset((entry.Index - 1) * 240, 60)
			local dim = choiceSent ~= nil and choiceSent ~= kind
			entry.Card.BackgroundTransparency = if dim then 0.6 else 0
			entry.Stroke.Transparency = if dim then 0.6 else 0
		end
		ui.choiceTitle.Text = if only == "Shop" then "A MERCHANT'S STALL"
			elseif only == "Fountain" then "A HEALING FOUNTAIN"
			elseif only == "Shrine" then "AN ASPECT SHRINE"
			else "CHOOSE YOUR BLESSING"
		ui.choiceSub.Text = if choiceSent then "Waiting for the party..." elseif only ~= nil then "Press 1 or click to use it" else "One pick for the whole party"
	end
	ui.endRoot.Visible = ended
	if ended then
		fillRunEnd()
	end
	if ui.shopRoot.Visible then
		refreshShop()
	end
	if mode == "Party" then
		refreshParty()
	end
	refreshHud()
end

----------------------------------------------------------------------------------------------------
-- Revive, boss bar, per-frame work
----------------------------------------------------------------------------------------------------

local REVIVE_ACTION = "TrialsRevive"
local reviveTarget: any = nil
local reviveBound = false
local reviveHolding = false
local reviveStarted = 0
local reviveLastSend = 0

local function startRevive()
	if not reviveTarget then
		return
	end
	reviveHolding = true
	reviveStarted = os.clock()
	reviveLastSend = os.clock()
	send("Revive", reviveTarget.UserId)
end

local function stopRevive()
	reviveHolding = false
end

local function reviveAction(_name: string, state: Enum.UserInputState, _input: InputObject)
	if state == Enum.UserInputState.Begin then
		startRevive()
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		stopRevive()
	end
	return Enum.ContextActionResult.Sink
end

local function setReviveBound(bound: boolean)
	if bound == reviveBound or previewing then
		return
	end
	reviveBound = bound
	if bound then
		-- above the ability keys, so holding E near a downed ally revives instead of casting
		ContextActionService:BindActionAtPriority(REVIVE_ACTION, reviveAction, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.E, Enum.KeyCode.ButtonX)
	else
		ContextActionService:UnbindAction(REVIVE_ACTION)
		reviveHolding = false
	end
end

local function updateRevive()
	local target = nil
	local progressValue = 0
	if previewRevive then
		target = previewRevive
		progressValue = previewRevive.Progress or 0
	elseif mode == "Run" and run and not runEnd and type(run.Downed) == "table" and #run.Downed > 0 then
		local character = player and player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local alive = character ~= nil and (tonumber(character:GetAttribute("Health")) or 1) > 0 and not listHasUser(run.Downed, myId())
		if root and alive then
			local best = REVIVE_RANGE
			for _, member in members() do
				if isDowned(member) and not sameUser(member.UserId, myId()) then
					local model = memberModel(member)
					local theirs = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
					if theirs then
						local d = (theirs.Position - root.Position).Magnitude
						if d < best then
							best = d
							target = { UserId = member.UserId, Name = member.Name, Model = model }
						end
					end
				end
			end
		end
		if target and reviveHolding and reviveTarget and sameUser(reviveTarget.UserId, target.UserId) then
			local serverProgress = target.Model and target.Model:GetAttribute("ReviveProgress")
			progressValue = if typeof(serverProgress) == "number" then serverProgress else math.clamp((os.clock() - reviveStarted) / REVIVE_TIME, 0, 1)
			if os.clock() - reviveLastSend > REVIVE_RESEND then
				reviveLastSend = os.clock()
				send("Revive", target.UserId)
			end
		end
	end
	if not (reviveTarget and target and sameUser(reviveTarget.UserId, target.UserId)) then
		reviveHolding = false
	end
	reviveTarget = target
	setReviveBound(target ~= nil and not previewRevive)
	ui.revive.Visible = target ~= nil
	if target then
		local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
		ui.reviveKey.Text = if touch then "✋" else "E"
		ui.reviveText.Text = string.format("%s to revive %s", if touch then "Hold here" else "Hold E", tostring(target.Name or "ally"))
		ui.reviveFill.Size = UDim2.fromScale(progressValue, 1)
	end
end

local bossLagValue = 1
local bossShown = 0

local function insideRegion(position: Vector3): boolean
	local region = run and run.Region
	if type(region) ~= "table" then
		local character = player and player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		return root == nil or (root.Position - position).Magnitude < 400
	end
	local center = region.Center
	if typeof(center) == "CFrame" then
		center = center.Position
	end
	if typeof(center) ~= "Vector3" then
		return true
	end
	local margin = 20
	return math.abs(position.X - center.X) <= (tonumber(region.HalfSizeX) or 300) + margin
		and math.abs(position.Z - center.Z) <= (tonumber(region.HalfSizeZ) or 300) + margin
end

local function findBoss(): Model?
	local trials = workspace:FindFirstChild("Trials")
	local mobs = trials and trials:FindFirstChild("Mobs")
	if not mobs then
		return nil
	end
	for _, model in mobs:GetChildren() do
		-- Pantheon Online world mobs share this folder: a zone boss (attribute World) is never a run's boss
		if model:IsA("Model") and model:GetAttribute("Boss") and model:GetAttribute("World") == nil and (tonumber(model:GetAttribute("Health")) or 0) > 0 then
			local runId = model:GetAttribute("RunId")
			local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart") :: BasePart?
			local mine = if runId ~= nil and run then tostring(runId) == tostring(run.RunId) else (root == nil or insideRegion(root.Position))
			if mine then
				return model
			end
		end
	end
	return nil
end

local function updateBoss(dt: number)
	local name, health, max, phase, phaseCount = nil, 0, 1, nil, nil
	if previewBoss then
		name, health, max, phase, phaseCount = previewBoss.Name, previewBoss.Health, previewBoss.MaxHealth, previewBoss.Phase, previewBoss.PhaseCount
	elseif mode == "Run" and not runEnd and player:GetAttribute("InRaid") == nil then -- a raid: RaidUi's boss bar
		local boss = findBoss()
		if boss then
			name = mobName(boss)
			max = math.max(tonumber(boss:GetAttribute("MaxHealth")) or 1, 1)
			health = math.clamp(tonumber(boss:GetAttribute("Health")) or 0, 0, max)
			phase = boss:GetAttribute("BossPhase") or boss:GetAttribute("Phase")
			local def = mobDef(boss:GetAttribute("MobId"))
			phaseCount = if def and type(def.Phases) == "table" and #def.Phases > 0 then #def.Phases else nil
		end
	end
	ui.boss.Visible = name ~= nil
	if not name then
		bossShown = 0
		return
	end
	local ratio = health / math.max(max, 1)
	if bossShown == 0 or not animating() then
		bossLagValue = ratio
	end
	bossShown += dt
	-- the pale lag bar trails the real one, so big hits read
	if bossLagValue > ratio then
		bossLagValue = math.max(ratio, bossLagValue - dt * 0.35)
	else
		bossLagValue = ratio
	end
	ui.bossName.Text = string.upper(name)
	ui.bossFill.Size = UDim2.fromScale(ratio, 1)
	ui.bossLag.Size = UDim2.fromScale(bossLagValue, 1)
	ui.bossValue.Text = string.format("%s / %s", shortNumber(health), shortNumber(max))
	ui.bossPhase.Text = if phase ~= nil then string.format("PHASE %s%s", tostring(phase), if phaseCount then " / " .. phaseCount else "") else ""
end

-- The VS AI HUD and hold-Tab scoreboard stay hidden during a run (they belong to another mode).
local guarded: { [Instance]: boolean } = {}
local HIDDEN_SCREENS = { "MatchUI", "VsMatchUI", "Scoreboard" }

local function guardScreens()
	local playerGui = player and player:FindFirstChild("PlayerGui")
	if not playerGui then
		return
	end
	for _, name in HIDDEN_SCREENS do
		local gui = playerGui:FindFirstChild(name)
		if gui and gui:IsA("ScreenGui") then
			if not guarded[gui] then
				guarded[gui] = true
				gui:GetPropertyChangedSignal("Enabled"):Connect(function()
					if mode == "Run" and gui.Enabled then
						gui.Enabled = false
					end
				end)
			end
			if mode == "Run" and gui.Enabled then
				gui.Enabled = false
			end
		end
	end
end

-- Which choice-room prop (Shop / Fountain / Shrine) the local player stands at: ui.nearChoice, within 15 studs (it
-- stays open out to 18). Kept on `ui` and not as top-level locals: this module is at Luau's 200-local limit.
ui.updateNearChoice = function()
	local nearChoice = ui.nearChoice
	local found: string? = nil
	local spots = run and run.RoomKind == "Choice" and run.ChoiceSpots
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if type(spots) == "table" and root and root:IsA("BasePart") then
		local best = math.huge
		for kind, spot in spots do
			if typeof(spot) == "Vector3" then
				local distance = Vector3.new(root.Position.X - spot.X, 0, root.Position.Z - spot.Z).Magnitude
				local reach = if kind == nearChoice then 18 else 15
				if distance <= reach and distance < best then
					found, best = kind, distance
				end
			end
		end
	end
	if found ~= nearChoice then
		ui.nearChoice = found
		refreshOverlays()
	end
end

local tickAccumulated = 0
local function onHeartbeat(dt: number)
	if not built then
		return
	end
	if hudGui.Enabled or previewBoss then
		updateBoss(dt)
	end
	tickAccumulated += dt
	if tickAccumulated < 0.1 then
		return
	end
	tickAccumulated = 0
	if offer ~= nil then
		local held = false
		local character = Players.LocalPlayer.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local trials = workspace:FindFirstChild("Trials")
		local mobs = trials and trials:FindFirstChild("Mobs")
		if Players.LocalPlayer:GetAttribute("InCombat") == true then
			held = true
		elseif root and root:IsA("BasePart") and mobs then
			for _, mob in mobs:GetChildren() do
				local mobRoot = mob:FindFirstChild("HumanoidRootPart")
				if mobRoot and mobRoot:IsA("BasePart") and mob:GetAttribute("Dead") ~= true and (tonumber(mob:GetAttribute("Health")) or 1) > 0 then
					local d = (mobRoot.Position - root.Position).Magnitude
					if d < HOLD_RADIUS or (mob:GetAttribute("Boss") == true and d < HOLD_BOSS_RADIUS) then
						held = true
						break
					end
				end
			end
		end
		if held ~= offerHeld then
			offerHeld = held
			refreshOverlays()
		end
	elseif offerHeld then
		offerHeld = false
	end
	if mode == "Run" or previewRevive then
		updateRevive()
		if not previewing then
			updateRosterHealth()
		end
		updatePickups()
		guardScreens()
		ui.updateNearChoice()
	elseif reviveBound then
		setReviveBound(false)
		ui.revive.Visible = false
	end
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function onParty(data: any)
	if type(data) ~= "table" or data.PartyId == nil then
		-- a bare Party event: we're in no party
		myParty = nil
		refreshParty()
		return
	end
	local key = tostring(data.PartyId)
	local list = if type(data.Members) == "table" then data.Members else {}
	local closed = #list == 0 or data.State == "Closed" or data.State == "Disbanded"
	parties[key] = if closed then nil else data
	local mine = false
	for _, member in list do
		if sameUser(member.UserId, myId()) then
			mine = true
			if typeof(member.ChampionId) == "string" and ChampionDefinitions[member.ChampionId] then
				myChampion = member.ChampionId
			end
		end
	end
	if mine and not closed then
		myParty = data
	elseif myParty and tostring(myParty.PartyId) == key then
		myParty = nil
	end
	refreshParty()
end

local function onRunState(data: any)
	if type(data) ~= "table" or (leftRunId ~= nil and tostring(data.RunId) == leftRunId) then
		return
	end
	local prev = run
	if prev and tostring(prev.RunId) ~= tostring(data.RunId) then
		prev = nil
	end
	if prev == nil then
		zeroBasedRooms = false
		layoutCache = nil
		runEnd = nil
		offer = nil
		shop = nil
		choiceSent = nil
	end
	if tonumber(data.RoomIndex) == 0 then
		zeroBasedRooms = true
	end
	run = data
	if prev == nil then
		if mode ~= "Run" and built and animating() then
			ui.blackout.BackgroundTransparency = 0
			ui.blackout.Visible = true
			task.delay(0.5, function()
				tween(ui.blackout, TweenInfo.new(0.6), { BackgroundTransparency = 1 }).Completed:Connect(function()
					ui.blackout.Visible = false
				end)
			end)
		end
		setMode("Run")
		showBanner("THE TRIALS BEGIN", realmName(), Theme.Accent)
	elseif tostring(prev.RoomIndex) ~= tostring(data.RoomIndex) then
		choiceSent = nil
		shop = nil
		shopOpen = false
		clearPickups()
		clearDoors()
		local kindName = tostring(data.RoomKind or roomLayout()[roomNumber()] or "Combat")
		local kind = KINDS[kindName] or KINDS.Combat
		showBanner(string.format("ROOM %d  ·  %s", roomNumber(), kind.Label), ROOM_SUBTITLE[kindName] or "", if kindName == "Boss" then BOSS elseif kindName == "Elite" then ELITE else Theme.Text)
	elseif prev.Phase ~= "Cleared" and data.Phase == "Cleared" then
		showBanner("ROOM CLEARED", if type(data.Doors) == "table" and #data.Doors > 1 then "Choose a path: stand on a gate plate" else "The gates open", Theme.Good)
	elseif data.Phase == "Fighting" and (tonumber(data.Wave) or 0) > (tonumber(prev.Wave) or 0) and (tonumber(data.Wave) or 0) > 1 then
		showBanner(string.format("WAVE %d INCOMING", tonumber(data.Wave) or 0), string.format("Wave %d of %d", tonumber(data.Wave) or 0, tonumber(data.WaveCount) or 0), Theme.Warning)
	end
	if data.Phase ~= "Choosing" then
		choiceSent = nil
	end
	refreshOverlays()
end

local function onEvent(kind: string, data: any)
	if kind == "Party" then
		onParty(data)
	elseif kind == "RunState" then
		onRunState(data)
	elseif kind == "BoonOffer" then
		showOffer(data)
	elseif kind == "ShopOffer" then
		if type(data) == "table" then
			local fresh = shop == nil or tostring(shop.OfferId) ~= tostring(data.OfferId)
			shop = data
			if fresh then
				shopOpen = true
			end
			refreshOverlays()
		end
	elseif kind == "Reward" then
		spawnPickup(data)
	elseif kind == "RunEnd" then
		local stale = type(data) == "table" and leftRunId ~= nil and data.RunId ~= nil and tostring(data.RunId) == leftRunId
		if type(data) == "table" and not stale and (run ~= nil or mode == "Run") then
			runEnd = data
			offer = nil
			shop = nil
			clearDoors()
			clearPickups()
			if mode ~= "Run" then
				setMode("Run")
			end
			refreshOverlays()
		end
	elseif kind == "Progress" then
		if type(data) == "table" then
			progress = data
			refreshParty()
		end
	elseif kind == "LeftRun" or kind == "RunClosed" then
		-- not in the protocol yet; tolerated so a server can send us home
		run = nil
		runEnd = nil
		setMode(if myParty then "Party" else nil)
	end
	-- "Telegraph" and "MobFx" belong to TelegraphController / MobBody.
end

----------------------------------------------------------------------------------------------------
-- Build
----------------------------------------------------------------------------------------------------

local function ensureBuilt(parent: Instance)
	if built then
		return
	end
	built = true
	local suffix = if previewing then "Preview" else ""
	hudGui = UiKit.Create("ScreenGui", {
		Name = "TrialsHUD" .. suffix,
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 7,
		Enabled = false,
		Archivable = not previewing,
		Parent = parent,
	})
	uiGui = UiKit.Create("ScreenGui", {
		Name = "TrialsUI" .. suffix,
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 32, -- over the main menu (30), under the game menu (40) and the menu fade (50)
		Archivable = not previewing,
		Parent = parent,
	})
	buildHud()
	buildPartyScreen()
	buildPicker()
	buildOffer()
	buildShop()
	buildChoice()
	buildRunEnd()
	ui.toast = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -40),
		Size = UDim2.fromOffset(700, 28),
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		TextStrokeTransparency = 0.4,
		Visible = false,
		ZIndex = 8,
		Parent = uiGui,
	})
	ui.blackout = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 20,
		Parent = uiGui,
	})

	-- touch: the revive prompt itself can be held
	ui.revive.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			startRevive()
		end
	end)
	ui.revive.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			stopRevive()
		end
	end)

	refreshOverlays()
	if connected then
		return -- a preview rebuilt after "Clear": the listeners below already exist
	end
	connected = true
	local keys = {
		[Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3,
		[Enum.KeyCode.KeypadOne] = 1, [Enum.KeyCode.KeypadTwo] = 2, [Enum.KeyCode.KeypadThree] = 3,
	}
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		local index = keys[input.KeyCode]
		if not built or gameProcessed or not index or UserInputService:GetFocusedTextBox() then
			return
		end
		if ui.offerRoot.Visible then
			pickBoon(index)
		elseif ui.choiceRoot.Visible and ui.nearChoice then
			if index == 1 then
				TrialsController.PickChoice(ui.nearChoice)
			end
		elseif ui.choiceRoot.Visible and CHOICES[index] then
			TrialsController.PickChoice(CHOICES[index].Kind)
		end
	end)
	RunService.Heartbeat:Connect(onHeartbeat)
end

----------------------------------------------------------------------------------------------------
-- Public
----------------------------------------------------------------------------------------------------

-- "Party" (party screen up), "Run" (in a run or on its end screen) or nil.
function TrialsController.GetMode(): string?
	return mode
end

function TrialsController.IsInRun(): boolean
	return mode == "Run"
end

-- Opens the party screen (the main menu's TRIALS card).
function TrialsController.OpenParty()
	if not built then
		return
	end
	partyTab = "Party"
	send("GetProgress")
	setMode("Party")
end

-- Back to the main menu from the party screen (leaves the party).
function TrialsController.Close()
	if myParty then
		send("LeaveParty")
		myParty = nil
	end
	pickerOpen = false
	setMode(nil)
end

local function connectRemotes()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 15)
	local warned = false
	while true do
		remotes = remotes or ReplicatedStorage:FindFirstChild("Remotes")
		local event = remotes and remotes:WaitForChild("TrialEvent", 10)
		local action = remotes and remotes:WaitForChild("TrialAction", 2)
		if event and action and event:IsA("RemoteEvent") and action:IsA("RemoteEvent") then
			TrialEvent = event
			TrialAction = action
			event.OnClientEvent:Connect(function(kind, data)
				local ok, err = pcall(onEvent, kind, data)
				if not ok then
					warn("[Trials] error handling " .. tostring(kind) .. ": " .. tostring(err))
				end
			end)
			if mode == "Party" then
				send("GetProgress")
			end
			return
		end
		if not warned then
			warned = true
			warn("[Trials] TrialEvent / TrialAction remotes not found; retrying in the background")
		end
		task.wait(5)
	end
end

function TrialsController.Start()
	if not player then
		return
	end
	myChampion = nil
	ensureBuilt(player:WaitForChild("PlayerGui"))
	task.spawn(connectRemotes)
	player:GetAttributeChangedSignal("ChampionId"):Connect(function()
		if not myParty then
			refreshParty()
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Studio preview (command bar): require(game.StarterPlayer.StarterPlayerScripts.Controllers.Trials
-- .TrialsController).DebugPreview("BoonOffer"). In Play, run it on the client; in Edit, the screens
-- go in StarterGui (unsaved) and the door markers in front of the camera.
----------------------------------------------------------------------------------------------------

-- Wrapped in its own function: the module's top level is at Luau's 200-local limit.
(function()
	local PREVIEW_SCREENS = { "Party", "Lobby", "Picker", "Altar", "Hud", "Boss", "Revive", "Banner", "Wave", "BoonOffer", "Epic", "Shop", "Choice", "Doors", "Victory", "Defeat", "Clear" }

	local function sampleBoons(n: number): { any }
		local ids = {}
		local Boons = trialsModule("Boons")
		if Boons then
			local seen = {}
			for _, key in { "List", "All", "Boons", "ById", "Definitions" } do
				local container = Boons[key]
				if type(container) == "table" then
					for k, entry in container do
						local id = if type(entry) == "table" then (entry.Id or (if type(k) == "string" then k else nil)) else nil
						if id ~= nil and not seen[id] then
							seen[id] = true
							table.insert(ids, id)
						end
					end
				end
			end
			table.sort(ids, function(a, b)
				return tostring(a) < tostring(b)
			end)
		end
		if #ids < n then
			ids = { "Preview_HeliosSunfire", "Preview_ZeusChain", "Preview_WinterRime", "Preview_AresFury", "Preview_DemeterHarvest", "Preview_HermesSwift", "Preview_OstraSplitBeam" }
		end
		local rarities = { "Common", "Rare", "Epic" }
		local out = {}
		for i = 1, math.min(n, #ids) do
			table.insert(out, { Id = ids[i], Rarity = rarities[(i - 1) % 3 + 1] })
		end
		return out
	end

	local function previewMembers(): { any }
		local uid = myId()
		return {
			{ UserId = uid, Name = if player then player.DisplayName else "You", ChampionId = "Ostra", Ready = true, Health = 180, MaxHealth = 230 },
			{ UserId = 101, Name = "Kallisto", ChampionId = "Vex", Ready = true, Health = 70, MaxHealth = 210 },
			{ UserId = 102, Name = "Theron", ChampionId = "Bront", Ready = false, Health = 0, MaxHealth = 320 },
			{ UserId = -1, Name = "Skadi", ChampionId = "Skadi", Ready = true, IsBot = true, Health = 200, MaxHealth = 220 },
		}
	end

	local function previewRun(overrides: { [string]: any }?): any
		local uid = myId()
		local boons = sampleBoons(6)
		local data = {
			RunId = "preview",
			Realm = 1,
			RoomIndex = 4,
			RoomCount = 8,
			RoomKind = "Combat",
			Phase = "Fighting",
			Wave = 2,
			WaveCount = 3,
			Obols = { [tostring(uid)] = 135 },
			Boons = { [tostring(uid)] = boons, ["101"] = sampleBoons(3) },
			Downed = { 102 },
			Doors = {},
			Members = previewMembers(),
		}
		for key, value in overrides or {} do
			data[key] = value
		end
		return data
	end

	function TrialsController.DebugPreview(screenName: string?)
		if not RunService:IsStudio() then
			return
		end
		if screenName == nil then
			print("[Trials] DebugPreview screens: " .. table.concat(PREVIEW_SCREENS, ", "))
			return
		end
		if screenName == "Clear" then
			if previewing and built then
				hudGui:Destroy()
				uiGui:Destroy()
				built = false
				ui = {}
				champCards = {}
				pickerCards = {}
				altarRows = {}
				offerCards = {}
				rosterKey = ""
				stripKey = ""
				clearDoors()
				clearPickups()
				if worldFolder then
					worldFolder:Destroy()
					worldFolder = nil
				end
			end
			previewBoss = nil
			previewRevive = nil
			mode = nil
			return
		end
		if not built then
			previewing = true
		end
		ensureBuilt(if player then player:WaitForChild("PlayerGui") else StarterGui)
		-- reset to a clean slate
		offer, shop, runEnd, previewBoss, previewRevive, choiceSent = nil, nil, nil, nil, nil, nil
		pickerOpen = false
		shopOpen = false
		clearDoors()
		ui.banner.Visible = false
		local uid = myId()
		local partyData = { PartyId = 7, Host = uid, State = "Forming", Members = previewMembers() }
		progress = { Ichor = 340, Altar = { MaxHealth = 3, StartingObols = 1, Reroll = 5, DeathDefiance = 0, Damage = 2 } }
		if screenName == "Party" then
			myParty = nil
			parties = {
				["3"] = { PartyId = 3, Host = 201, State = "Forming", Members = { { UserId = 201, Name = "Ione", ChampionId = "Lyra" }, { UserId = 202, Name = "Darius", ChampionId = "Khepri" } } },
				["5"] = { PartyId = 5, Host = 203, State = "Forming", Members = { { UserId = 203, Name = "Melantha", ChampionId = "Tamamo" } } },
			}
			partyTab = "Party"
			run = nil
			setMode("Party")
		elseif screenName == "Lobby" or screenName == "Picker" or screenName == "Altar" then
			myParty = partyData
			parties = { ["7"] = partyData }
			partyTab = if screenName == "Altar" then "Altar" else "Party"
			allyBots = 0
			run = nil
			pickerOpen = screenName == "Picker"
			setMode("Party")
		else
			myParty = partyData
			local overrides: { [string]: any } = {}
			if screenName == "Boss" then
				overrides = { RoomIndex = 8, RoomKind = "Boss", Wave = 1, WaveCount = 1, Downed = {} }
				previewBoss = { Name = "Golem Warden", Health = 2140, MaxHealth = 3600, Phase = 2, PhaseCount = 2 }
			elseif screenName == "Revive" then
				previewRevive = { UserId = 102, Name = "Theron", Progress = 0.45 }
			elseif screenName == "Choice" then
				overrides = { RoomIndex = 3, RoomKind = "Choice", Phase = "Choosing", Wave = 0, WaveCount = 0, Downed = {} }
			elseif screenName == "Shop" then
				overrides = { RoomIndex = 3, RoomKind = "Choice", Phase = "Cleared", Downed = {} }
				local boonIds = sampleBoons(2)
				shop = {
					OfferId = "shop1",
					Items = {
						{ Id = 1, Kind = "Boon", Price = 90, BoonId = boonIds[1] and boonIds[1].Id, Rarity = "Rare" },
						{ Id = 2, Kind = "Boon", Price = 60 },
						{ Id = 3, Kind = "Heal", Price = 40, Amount = 80 },
						{ Id = 4, Kind = "MaxHealth", Price = 150, Amount = 25 },
					},
				}
				shopOpen = true
			elseif screenName == "Doors" or screenName == "Victory" or screenName == "Defeat" then
				overrides = { Phase = "Cleared", Wave = 3, Downed = {} }
			end
			if screenName == "Doors" then
				local camera = workspace.CurrentCamera
				local base = if camera then camera.CFrame else CFrame.new(0, 20, 0)
				local look = Vector3.new(base.LookVector.X, 0, base.LookVector.Z)
				look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
				local right = look:Cross(Vector3.yAxis)
				local center = base.Position + look * 40 - Vector3.new(0, 12, 0)
				overrides.Doors = {
					{ Id = 1, Kind = "Boon", Position = center - right * 9, Votes = { uid, 101 } },
					{ Id = 2, Kind = "Shop", Position = center + right * 9, Votes = { 102 } },
				}
			end
			run = previewRun(overrides)
			layoutCache = nil
			zeroBasedRooms = false
			rosterKey = ""
			stripKey = ""
			if screenName == "Victory" or screenName == "Defeat" then
				local victory = screenName == "Victory"
				runEnd = {
					Victory = victory,
					RoomsCleared = if victory then 8 else 5,
					Time = if victory then 1012 else 644,
					IchorEarned = if victory then 120 else 45,
					Kills = { [tostring(uid)] = 64, ["101"] = 51, ["102"] = 22, ["-1"] = 30 },
					DamageDealt = { [tostring(uid)] = 18450, ["101"] = 22310, ["102"] = 9120, ["-1"] = 11800 },
					Boons = { [tostring(uid)] = sampleBoons(7), ["101"] = sampleBoons(4), ["102"] = sampleBoons(2) },
					Members = previewMembers(),
				}
			end
			mode = nil
			setMode("Run")
			if screenName == "Banner" then
				showBanner("ROOM CLEARED", "Step into a door to vote", Theme.Good, true)
			elseif screenName == "Wave" then
				showBanner("WAVE 2 INCOMING", "Wave 2 of 3", Theme.Warning, true)
			elseif screenName == "BoonOffer" or screenName == "Epic" then
				local choices = sampleBoons(3)
				if screenName == "Epic" then
					for _, c in choices do
						c.Rarity = "Epic"
					end
				end
				showOffer({ OfferId = "offer1", Source = "Room", Choices = choices, Rerolls = 2 })
			end
			if previewBoss or previewRevive then
				onHeartbeat(1) -- draw now, even if Heartbeat isn't running (edit mode)
				updateRevive()
			end
		end
		refreshOverlays()
	end
end)()

return TrialsController
