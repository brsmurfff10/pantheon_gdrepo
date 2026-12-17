-- Pantheon Online (ONLINE.md): the look and the item / stat text shared by the Online screens (WorldHud, ItemTooltip,
-- InventoryUi, LootController, CharacterSelect). Not a controller; Start() is a no-op so ClientMain's loader is happy.
-- Item data comes from Shared/Online/* (ItemBases, ItemNames, Affixes, Legendaries, StatSheet), built alongside this
-- UI: every lookup is lazy and tolerant, so a missing or still-changing module only degrades the text (base ids are
-- prettified, stats formatted here) and never breaks a screen.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))

local OnlineUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme

----------------------------------------------------------------------------------------------------
-- Look
----------------------------------------------------------------------------------------------------

OnlineUi.Gold = Color3.fromRGB(240, 196, 92)
OnlineUi.GoldDeep = Color3.fromRGB(176, 128, 44)
OnlineUi.Ink = Color3.fromRGB(16, 12, 30)
OnlineUi.Panel = Color3.fromRGB(12, 11, 20)
OnlineUi.Cell = Color3.fromRGB(22, 20, 34)
OnlineUi.FAST = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
OnlineUi.FADE = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
OnlineUi.POP = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

OnlineUi.RarityOrder = { "Common", "Magic", "Rare", "Legendary", "Set", "Mythic" }
OnlineUi.RarityColors = {
	Common = Color3.fromRGB(0xC8, 0xC8, 0xC8),
	Magic = Color3.fromRGB(0x5A, 0x8C, 0xFF),
	Rare = Color3.fromRGB(0xF2, 0xD1, 0x4C),
	Legendary = Color3.fromRGB(0xFF, 0x8A, 0x1E),
	Set = Color3.fromRGB(0x3D, 0xDC, 0x6E),
	Mythic = Color3.fromRGB(0xE0, 0x4C, 0xFF),
}
local RANK = {}
for index, name in OnlineUi.RarityOrder do
	RANK[name] = index
end

function OnlineUi.RarityColor(rarity: any): Color3
	return OnlineUi.RarityColors[rarity] or OnlineUi.RarityColors.Common
end

-- 1 (Common) .. 6 (Mythic); unknown = 1.
function OnlineUi.RarityRank(rarity: any): number
	return RANK[rarity] or 1
end

OnlineUi.EquipSlots = { "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring1", "Ring2", "Relic" }
local SLOT_LABELS = {
	Weapon = "Weapon", Offhand = "Off-hand", Helm = "Helm", Chest = "Chest", Gloves = "Gloves", Boots = "Boots",
	Belt = "Belt", Amulet = "Amulet", Ring = "Ring", Ring1 = "Ring", Ring2 = "Ring", Relic = "Relic",
}
local SLOT_GLYPHS = {
	Weapon = "⚔", Offhand = "◈", Helm = "★", Chest = "◆", Gloves = "✋", Boots = "▼", Belt = "═",
	Amulet = "♁", Ring = "◯", Ring1 = "◯", Ring2 = "◯", Relic = "◆",
}

function OnlineUi.SlotLabel(slot: any): string
	return SLOT_LABELS[slot] or OnlineUi.Prettify(slot)
end

function OnlineUi.SlotGlyph(slot: any): string
	return SLOT_GLYPHS[slot] or "◆"
end

-- Which equipment slots an item of base slot `slot` may go into.
function OnlineUi.SlotsFor(slot: any): { string }
	if slot == "Ring" or slot == "Ring1" or slot == "Ring2" then
		return { "Ring1", "Ring2" }
	end
	return if SLOT_LABELS[slot] then { slot } else {}
end

-- A ScreenGui owned by the Online UI.
function OnlineUi.Gui(name: string, displayOrder: number): ScreenGui
	return UiKit.Create("ScreenGui", {
		Name = name,
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = displayOrder,
		Parent = player:WaitForChild("PlayerGui"),
	})
end

-- A dark translucent window with a gold hairline and a soft top sheen.
function OnlineUi.Window(props: { [string]: any }): Frame
	-- a lifted top fading to near-black (the gradient multiplies the base colour)
	props.BackgroundColor3 = props.BackgroundColor3 or Color3.fromRGB(30, 26, 46)
	props.BackgroundTransparency = props.BackgroundTransparency or 0.08
	props.Active = true
	local frame = UiKit.Create("Frame", props, {
		UiKit.Corner(12),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(110, 108, 130)),
			Rotation = 90,
		}),
	})
	local stroke = UiKit.Stroke(OnlineUi.GoldDeep, 1.5)
	stroke.Transparency = 0.25
	stroke.Parent = frame
	return frame
end

-- Window title: caps label, a short gold rule under it.
function OnlineUi.Title(parent: Instance, text: string, position: UDim2?): TextLabel
	local label = UiKit.Label({
		Position = position or UDim2.fromOffset(20, 14),
		Size = UDim2.fromOffset(300, 26),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = OnlineUi.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = parent,
	})
	UiKit.Create("Frame", {
		Position = UDim2.new(0, 0, 1, 3),
		Size = UDim2.fromOffset(46, 3),
		BackgroundColor3 = OnlineUi.Gold,
		BorderSizePixel = 0,
		Parent = label,
	})
	return label
end

-- A round "×" close button in a window's top-right corner.
function OnlineUi.CloseButton(parent: Instance, onClose: () -> ()): TextButton
	local button = UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 12),
		Size = UDim2.fromOffset(30, 30),
		Text = "×",
		TextSize = 16,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Subtext,
		Parent = parent,
	}, onClose)
	return button
end

-- Gold button (primary actions) or a muted one.
function OnlineUi.Button(props: { [string]: any }, primary: boolean, onActivated: () -> ()): TextButton
	props.BackgroundColor3 = props.BackgroundColor3 or (if primary then OnlineUi.Gold else Theme.PanelLight)
	props.TextColor3 = props.TextColor3 or (if primary then OnlineUi.Ink else Theme.Text)
	props.TextSize = props.TextSize or 16
	return UiKit.Button(props, onActivated)
end

function OnlineUi.SetEnabled(button: TextButton, enabled: boolean, color: Color3?)
	button.BackgroundColor3 = if enabled then (color or OnlineUi.Gold) else Theme.PanelLight
	button.TextColor3 = if enabled then OnlineUi.Ink else Theme.Subtext
	button.AutoButtonColor = false
	button:SetAttribute("Enabled", enabled)
end

function OnlineUi.Champion(id: any): any
	return if typeof(id) == "string" then ChampionDefinitions[id] else nil
end

-- A round champion medallion (monogram in the accent colour on the trim colour).
function OnlineUi.Medallion(parent: Instance, size: number, championId: any, props: { [string]: any }?): Frame
	local champion = OnlineUi.Champion(championId)
	local look = champion and champion.Appearance
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundColor3 = if look then look.Trim else Theme.PanelLight
	p.Parent = parent
	local frame = UiKit.Create("Frame", p, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Stroke(if look then look.Accent else Theme.PanelStroke, math.max(2, size / 24)),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 170)),
			Rotation = 90,
		}),
	})
	UiKit.Label({
		Name = "Monogram",
		Size = UDim2.fromScale(1, 1),
		Text = if look then look.Monogram else "?",
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size * 0.48),
		TextColor3 = if look then look.Accent else Theme.Text,
		Parent = frame,
	})
	-- the painted portrait (Shared/Icons "Champion") sits over the monogram, clipped to the round frame
	UiKit.Create("ImageLabel", {
		Name = "Portrait",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.94),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Crop,
		Visible = false,
		Parent = frame,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	OnlineUi.SetMedallion(frame, championId)
	return frame
end

local portraitIcons: any = nil
local function portraitUrl(championId: any): string?
	if portraitIcons == nil then
		local ok, module = pcall(require, ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Icons"))
		portraitIcons = if ok then module else false
	end
	if not portraitIcons or type(championId) ~= "string" then
		return nil
	end
	local ok, url = pcall(portraitIcons.Get, "Champion", championId)
	return if ok and type(url) == "string" and url ~= "" then url else nil
end

-- Points a medallion (OnlineUi.Medallion) at another champion: portrait when painted, monogram otherwise.
function OnlineUi.SetMedallion(frame: Instance, championId: any)
	local champion = OnlineUi.Champion(championId)
	local look = champion and champion.Appearance
	if frame:IsA("GuiObject") and look then
		frame.BackgroundColor3 = look.Trim or Theme.PanelLight
	end
	local stroke = frame:FindFirstChildOfClass("UIStroke")
	if stroke and look then
		stroke.Color = look.Accent or Theme.PanelStroke
	end
	local url = portraitUrl(championId)
	local portrait = frame:FindFirstChild("Portrait") :: ImageLabel?
	if portrait then
		portrait.Image = url or ""
		portrait.Visible = url ~= nil
	end
	local monogram = frame:FindFirstChild("Monogram") :: TextLabel?
	if monogram then
		monogram.Visible = url == nil
		if look then
			monogram.Text = look.Monogram or string.sub(tostring(champion.DisplayName or "?"), 1, 1)
			monogram.TextColor3 = look.Accent or Theme.Text
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Formatting
----------------------------------------------------------------------------------------------------

function OnlineUi.Prettify(id: any): string
	local text = tostring(id or "")
	text = string.gsub(text, "_", " ")
	text = string.gsub(text, "(%l)(%u)", "%1 %2")
	text = string.gsub(text, "(%a)([%w]*)", function(first, rest)
		return string.upper(first) .. rest
	end)
	return text
end

-- 1234567 -> "1,234,567"
function OnlineUi.Commas(n: any): string
	local value = math.floor(tonumber(n) or 0)
	local text = tostring(math.abs(value))
	local out = string.reverse((string.gsub(string.reverse(text), "(%d%d%d)", "%1,")))
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return (if value < 0 then "-" else "") .. out
end

function OnlineUi.EscapeRich(text: string): string
	return (string.gsub(string.gsub(string.gsub(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

function OnlineUi.Hex(color: Color3): string
	return string.format("#%02X%02X%02X", math.floor(color.R * 255 + 0.5), math.floor(color.G * 255 + 0.5), math.floor(color.B * 255 + 0.5))
end

----------------------------------------------------------------------------------------------------
-- Shared/Online data (lazy, tolerant)
----------------------------------------------------------------------------------------------------

local modules: { [string]: any } = {}
local warned: { [string]: boolean } = {}

-- Shared/Online/<name>, or nil if it isn't there (yet) or fails to load (warned once).
function OnlineUi.SharedModule(name: string): any
	local cached = modules[name]
	if cached ~= nil then
		return cached or nil
	end
	local folder = Shared:FindFirstChild("Online")
	local module = folder and folder:FindFirstChild(name)
	if not (module and module:IsA("ModuleScript")) then
		return nil -- not landed yet: look again next time
	end
	local ok, result = pcall(require, module)
	if ok and result ~= nil then
		modules[name] = result
		return result
	end
	modules[name] = false
	if not warned[name] then
		warned[name] = true
		warn(string.format("[Online] Shared.Online.%s failed to load: %s", name, tostring(result)))
	end
	return nil
end

local CONTAINERS = { "Bases", "Affixes", "Legendaries", "Powers", "Defs", "Definitions", "ById", "Registry", "All", "List" }

-- Finds the definition `id` in a data module however it is laid out ({[id] = def}, a sub-table, or Get(id)).
local function lookup(container: any, id: any): any
	if type(container) ~= "table" or id == nil then
		return nil
	end
	local direct = container[id]
	if type(direct) == "table" then
		return direct
	end
	for _, key in CONTAINERS do
		local sub = container[key]
		if type(sub) == "table" then
			local found = sub[id]
			if type(found) == "table" then
				return found
			end
			for _, entry in sub do -- arrays of { Id = ... }
				if type(entry) == "table" and entry.Id == id then
					return entry
				end
			end
		end
	end
	if type(container.Get) == "function" then
		local ok, found = pcall(container.Get, id)
		if ok and type(found) == "table" then
			return found
		end
	end
	return nil
end
OnlineUi.Lookup = lookup

function OnlineUi.BaseDef(item: any): any
	return type(item) == "table" and lookup(OnlineUi.SharedModule("ItemBases"), item.Base) or nil
end

function OnlineUi.BaseName(item: any): string
	local def = OnlineUi.BaseDef(item)
	return (def and (def.Name or def.DisplayName)) or OnlineUi.Prettify(type(item) == "table" and item.Base or "Item")
end

-- The item's display name: Shared/Online/ItemNames if it has a namer, else the base's name.
local NAMERS = { "Name", "For", "Get", "Generate", "ItemName", "Describe", "Of" }
function OnlineUi.ItemName(item: any): string
	if type(item) ~= "table" then
		return "?"
	end
	if typeof(item.Name) == "string" and item.Name ~= "" then
		return item.Name
	end
	local namer = OnlineUi.SharedModule("ItemNames")
	if type(namer) == "function" then
		local ok, name = pcall(namer, item)
		if ok and typeof(name) == "string" and name ~= "" then
			return name
		end
	elseif type(namer) == "table" then
		for _, key in NAMERS do
			local fn = namer[key]
			if type(fn) == "function" then
				local ok, name = pcall(fn, item)
				if ok and typeof(name) == "string" and name ~= "" then
					return name
				end
			end
		end
	end
	return OnlineUi.BaseName(item)
end

-- Glyph or image for an item's icon: the painted icon (IconKit: Shared/Icons "Item", base id) wins, then the base's
-- Icon (an asset id), then its Glyph, then the slot's glyph (the fallback while the painted icon isn't uploaded).
local itemIconKit: any = nil
function OnlineUi.ItemIcon(item: any): (string?, string)
	if itemIconKit == nil then
		local module = script.Parent:FindFirstChild("IconKit")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		itemIconKit = if ok and type(result) == "table" then result else false
	end
	local baseId = if type(item) == "table" then item.Base else nil
	if itemIconKit and type(baseId) == "string" then
		local painted = itemIconKit.Url("Item", baseId)
		if painted then
			return painted, ""
		end
	end
	local def = OnlineUi.BaseDef(item)
	local icon = def and def.Icon
	if typeof(icon) == "string" and string.find(icon, "rbxasset") then
		return icon, ""
	end
	local glyph = def and (def.Glyph or (typeof(icon) == "string" and icon))
	return nil, if typeof(glyph) == "string" and glyph ~= "" then glyph else OnlineUi.SlotGlyph(type(item) == "table" and item.Slot)
end

local PERCENT = {
	MaxHealthPct = true, Damage = true, DamageVsElites = true, DamageVsBosses = true, CritChance = true,
	CritDamage = true, CooldownReduction = true, MoveSpeed = true, Lifesteal = true, Healing = true,
	GoldFind = true, MagicFind = true, AttackSpeed = true,
}
local STAT_LABELS = {
	MaxHealth = "Max Health", MaxHealthPct = "Max Health", Damage = "Damage", DamageVsElites = "Damage vs Elites",
	DamageVsBosses = "Damage vs Bosses", CritChance = "Critical Chance", CritDamage = "Critical Damage",
	CooldownReduction = "Cooldown Reduction", MoveSpeed = "Move Speed", Armor = "Armor", Lifesteal = "Lifesteal",
	Healing = "Healing", GoldFind = "Gold Find", MagicFind = "Magic Find", WeaponDamage = "Weapon Damage",
}
OnlineUi.StatOrder = {
	"MaxHealth", "MaxHealthPct", "Armor", "Damage", "CritChance", "CritDamage", "CooldownReduction", "MoveSpeed",
	"DamageVsElites", "DamageVsBosses", "Lifesteal", "Healing", "GoldFind", "MagicFind",
}

function OnlineUi.IsPercent(key: string): boolean
	return PERCENT[key] == true
end

function OnlineUi.StatLabel(key: string): string
	if string.sub(key, 1, 5) == "Proc:" then
		local boonId = string.sub(key, 6)
		local Boons = OnlineUi.TrialsBoons()
		local def = Boons and lookup(Boons, boonId)
		return (def and def.Name) or OnlineUi.Prettify(boonId)
	end
	return STAT_LABELS[key] or OnlineUi.Prettify(key)
end

local function trim(n: number): string
	local text = string.format("%.1f", n)
	return (string.gsub(text, "%.0$", ""))
end

-- Just the number part ("+12%", "+40").
function OnlineUi.StatValue(key: string, value: number, signed: boolean?): string
	local sign = if signed == false then "" elseif value >= 0 then "+" else "-"
	local magnitude = math.abs(value)
	if PERCENT[key] then
		return sign .. trim(magnitude * 100) .. "%"
	end
	return sign .. trim(magnitude)
end

local boonsModule: any = nil
function OnlineUi.TrialsBoons(): any
	if boonsModule == nil then
		local folder = Shared:FindFirstChild("Trials")
		local module = folder and folder:FindFirstChild("Boons")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		boonsModule = if ok then result else false
	end
	return boonsModule or nil
end

-- "+12% Damage" (StatSheet.Describe when Shared/Online/StatSheet has it).
function OnlineUi.DescribeStat(key: any, value: any): string
	key = tostring(key)
	value = tonumber(value) or 0
	local StatSheet = OnlineUi.SharedModule("StatSheet")
	if type(StatSheet) == "table" and type(StatSheet.Describe) == "function" then
		local ok, text = pcall(StatSheet.Describe, key, value)
		if ok and typeof(text) == "string" and text ~= "" then
			return text
		end
	end
	if string.sub(key, 1, 5) == "Proc:" then
		local Boons = OnlineUi.TrialsBoons()
		local rarity = Boons and Boons.Rarities and Boons.Rarities[math.floor(value)]
		return string.format("Grants %s%s", OnlineUi.StatLabel(key), if rarity then " (" .. rarity .. ")" else "")
	end
	return OnlineUi.StatValue(key, value) .. " " .. OnlineUi.StatLabel(key)
end

function OnlineUi.AffixDef(id: any): any
	return lookup(OnlineUi.SharedModule("Affixes"), id)
end

-- The stat key an affix (or implicit) id feeds.
function OnlineUi.AffixStat(id: any): string
	local def = OnlineUi.AffixDef(id)
	local stat = def and (def.Stat or def.Key)
	return if typeof(stat) == "string" then stat else tostring(id)
end

function OnlineUi.DescribeAffix(id: any, value: any): string
	return OnlineUi.DescribeStat(OnlineUi.AffixStat(id), value)
end

-- How many tiers an affix has (for the pips): its def's Tiers list, else Config.Online.AffixTiers, else 5.
function OnlineUi.AffixTierCount(id: any): number
	local def = OnlineUi.AffixDef(id)
	local tiers = def and def.Tiers
	if type(tiers) == "table" and #tiers > 0 then
		return #tiers
	end
	local ok, Config = pcall(require, Shared:WaitForChild("Config"))
	local online = ok and (Config :: any).Online
	local count = type(online) == "table" and tonumber(online.AffixTiers)
	return count or 5
end

-- {stat key = total} for one item (StatSheet.FromItem when available).
function OnlineUi.ItemStats(item: any): { [string]: number }
	if type(item) ~= "table" then
		return {}
	end
	local StatSheet = OnlineUi.SharedModule("StatSheet")
	if type(StatSheet) == "table" and type(StatSheet.FromItem) == "function" then
		local ok, sheet = pcall(StatSheet.FromItem, item)
		if ok and type(sheet) == "table" then
			local copy = {}
			for key, value in sheet do
				if typeof(key) == "string" and tonumber(value) then
					copy[key] = tonumber(value)
				end
			end
			return copy
		end
	end
	local sheet = {}
	local function add(id: any, value: any)
		if id ~= nil and tonumber(value) then
			local key = OnlineUi.AffixStat(id)
			sheet[key] = (sheet[key] or 0) + tonumber(value)
		end
	end
	if type(item.Implicit) == "table" then
		add(item.Implicit.Id, item.Implicit.Value)
	end
	for _, affix in (type(item.Affixes) == "table" and item.Affixes) or {} do
		if type(affix) == "table" then
			add(affix.Id, affix.Value)
		end
	end
	return sheet
end

-- The legendary power's (name, text) or nil.
function OnlineUi.Legendary(item: any): (string?, string?)
	if type(item) ~= "table" or item.Legendary == nil then
		return nil, nil
	end
	local def = lookup(OnlineUi.SharedModule("Legendaries"), item.Legendary)
	local name = def and (def.Name or def.DisplayName) or OnlineUi.Prettify(item.Legendary)
	local text = def and (def.Description or def.Text or def.Desc)
	-- Shared/Online/Legendaries: Describe(id) -> { line } (each granted boon's text), then the item's Flavor
	local Legendaries = OnlineUi.SharedModule("Legendaries")
	if not text and type(Legendaries) == "table" and type(Legendaries.Describe) == "function" then
		local ok, lines = pcall(Legendaries.Describe, item.Legendary)
		if ok and type(lines) == "table" and #lines > 0 then
			text = table.concat(lines, "\n")
		end
	end
	if not text and def and typeof(def.Flavor) == "string" then
		text = def.Flavor
	end
	if not text and def and def.Boon then
		local Boons = OnlineUi.TrialsBoons()
		if Boons and type(Boons.Describe) == "function" then
			local ok, described = pcall(Boons.Describe, def.Boon, def.Rarity)
			text = if ok and typeof(described) == "string" then described else nil
		end
	end
	return name, if typeof(text) == "string" then text else nil
end

----------------------------------------------------------------------------------------------------
-- Input and sound
----------------------------------------------------------------------------------------------------

function OnlineUi.InWorld(): boolean
	-- InOnlineRun: a Pantheon Online dungeon run (DungeonGateService) counts too: its loot, pickups and the bag work there
	return player:GetAttribute("InWorld") == true or player:GetAttribute("InOnlineRun") == true
end

local menuController: any = nil
local function menu(): any
	if menuController == nil then
		local module = script.Parent.Parent:FindFirstChild("MenuController")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		menuController = if ok and type(result) == "table" then result else false
	end
	return menuController or nil
end

-- Whether an Online hotkey may act on `input`: not while typing, not while the game menu is open or capturing a rebind.
function OnlineUi.KeysAllowed(input: InputObject?, gameProcessed: boolean?): boolean
	if gameProcessed or UserInputService:GetFocusedTextBox() then
		return false
	end
	local m = menu()
	if m then
		if type(m.IsOpen) == "function" and m.IsOpen() then
			return false
		end
		if input and type(m.IsCapturingInput) == "function" and m.IsCapturingInput(input) then
			return false
		end
	end
	return true
end

local soundController: any = nil
function OnlineUi.Sound(name: string, at: any?, options: any?)
	if soundController == nil then
		local module = script.Parent.Parent:FindFirstChild("SoundController")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		soundController = if ok and type(result) == "table" then result else false
	end
	if soundController and type(soundController.Play) == "function" then
		pcall(soundController.Play, name, at, options)
	end
end

function OnlineUi.Start() end

return OnlineUi
