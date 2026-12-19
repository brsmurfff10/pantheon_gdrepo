-- Pantheon Online (ONLINE.md "Overhaul: the Godforged" > "Ability customization"): the ability screen. K in the world, or
-- the ◆ button beside the ability bar (HudController).
--  * Left: the hero's 6 slots (LMB, RMB, Q, E, R, SPACE): icon, name, group, rank pips, rune sockets, or a padlock with
--    the level that opens the slot. Below them the Vessel: the champion body the hero wears, and CHANGE (a Vessel grid
--    that sends ChangeVessel; the server refuses away from the shrine and says so in a toast, shown here).
--  * Centre: the Codex: every ability by group tab (Primary / Secondary / Skill / Ultimate / Mobility), filters (owned or
--    all; by Vessel of origin), each card with its icon, name, champion of origin, rank pips, a Signature badge (needs
--    that Vessel) and, when not learned yet, how it's earned (Echo / Oracle / Quest).
--  * Right: the selected ability: description and numbers from AbilityDefinitions with the rank bonus applied, lore,
--    RANK UP (cost), rune sockets with a rune picker, EQUIP (to each fitting slot), UNEQUIP, BUY (the Oracle's price).
--  * Equip: drag a card onto a slot; or click a card then a slot (or a slot then a card: tap-to-select for touch);
--    double-click a card equips it to the first fitting slot. Right-click a slot clears it. A Skill fits Q or E.
-- Protocol (builder A1, LoadoutService): OnlineEvent "Abilities" { Loadout = {[slot]=id}, Unlocked = {[id]={Rank}},
-- Runes = {[runeId]=count}, Sockets = {[abilityId]={runeId?, runeId?}}, Essence, SlotLevels = {[slot]=level}, Vessel };
-- OnlineAction SetLoadout(slot, abilityId), ClearSlot(slot), RankUp(abilityId), Socket(abilityId, index, runeId|nil),
-- BuyAbility(abilityId), ChangeVessel(championId). Every field is optional here: without an "Abilities" state the
-- screen reads the character's loadout (Shared/Loadout) and treats the Vessel's own kit as learned.
-- Data: Shared/Online/Codex (group, Signature, Unlock, Tier, Lore, costs; SlotUnlockLevel) and Shared/Online/Runes,
-- both optional and read tolerantly through OnlineUi.SharedModule. Icons through Controllers/Online/IconKit ("Ability",
-- "Rune", "Currency"), with the colour tile and glyph as the fallback.
-- Classes (ONLINE.md "Classes"; Shared/Online/Classes): the Codex shows only the hero's class pool, except the Skill
-- tab, which also lists every other class's Skill marked FLEX (those go only in E, the flex slot). The bottom-left
-- panel shows the class (the character: glyph, name, role, resource) with CHANGE CLASS (a class grid that sends
-- ChangeClass), and below it the cosmetic Appearance (the body, hero.ChampionId; internally still "vessel") with an
-- APPEARANCE picker of every body that sends ChangeVessel. Champion names in the Codex are ability ORIGINS only.
-- State "Abilities" carries Class and FlexSlot.
-- Patrons (ONLINE.md "Patrons"): state Patron (championId | nil). Codex cards and the detail read an origin as a god's
-- gift ("GIFT OF KHEPRI"), "★ FAVOURED" (gold) when it is the patron; signatures need their champion as the patron.
-- The class panel's PATRON row is PatronUi.BuildRow (opens the PatronUi window). APPEARANCE opens LookPicker (the
-- class base body's frame / style / colours, or the champion grid while the base meshes aren't imported, + palette /
-- glow + live preview; sends SetLook and / or ChangeVessel); the old body grid is its fallback. The Appearance row
-- names the worn base body ("Shadow · Slender") when it is imported, else the champion body.
-- Phone (2026-12-18, UiKit.IsPhone: a screen whose short side is under 520 px): one column at a time in a 760 x 400
-- window drawn near full size, under LOADOUT | CODEX | DETAILS tabs: the six slots in two columns with the class panel
-- below, the Codex grid with its filters in a side gutter, the details full width. Tapping a slot opens the Codex on
-- what fits it, tapping a card shows its details (or equips it into an armed slot), equipping goes back to the
-- loadout. Modals shrink to fit. Desktop is unchanged.
-- Public: Start, Open, Close, Toggle, IsOpen, GetState, RankOf(abilityId), SlotLevel(slot), Essence(), Changed (Signal).

local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local Loadout = require(Shared:WaitForChild("Loadout"))
local Classes = require(Shared:WaitForChild("Online"):WaitForChild("Classes"))
local BaseBodies = require(Shared:WaitForChild("Online"):WaitForChild("BaseBodies"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local ESSENCE = OnlineUi.Essence
local CELL = OnlineUi.Cell

local AbilitiesUi = {}
AbilitiesUi.Changed = Signal.new() -- () whenever the Abilities state changes

local player = Players.LocalPlayer

----------------------------------------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------------------------------------

local SLOT_ORDER = { "Primary", "Secondary", "Q", "E", "R", "Space" }
local SLOT_KEYS = { Primary = "LMB", Secondary = "RMB", Q = "Q", E = "E", R = "R", Space = "SPACE" }
local GROUPS = { "Primary", "Secondary", "Skill", "Ultimate", "Mobility" }
local GROUP_SLOTS = {
	Primary = { "Primary" },
	Secondary = { "Secondary" },
	Skill = { "Q", "E" },
	Ultimate = { "R" },
	Mobility = { "Space" },
}
local SLOT_GROUP = { Primary = "Primary", Secondary = "Secondary", Q = "Skill", E = "Skill", R = "Ultimate", Space = "Mobility" }
local GROUP_COLORS = {
	Primary = Color3.fromRGB(255, 170, 90),
	Secondary = Color3.fromRGB(120, 190, 255),
	Skill = Color3.fromRGB(170, 130, 255),
	Ultimate = Color3.fromRGB(255, 96, 120),
	Mobility = Color3.fromRGB(110, 230, 160),
}
local SLOT_LEVEL_FALLBACK = { Primary = 1, Secondary = 1, Space = 1, Q = 2, E = 4, R = 6 }
local UNLOCK_TEXT = {
	Echo = "Echo: drops from elites and bosses",
	Oracle = "Oracle: buy it in Helios' Rest",
	Quest = "Quest reward",
	Starter = "A class's starting kit",
	Vessel = "A class's starting kit",
	Boss = "Echo: dropped by a boss",
	Dungeon = "Echo: found in dungeons",
}
local UNLOCK_SHORT = { Echo = "ECHO", Oracle = "ORACLE", Quest = "QUEST", Starter = "STARTER", Vessel = "STARTER", Boss = "BOSS", Dungeon = "DUNGEON" }

local W, H = 1260, 740
local LEFT_X, LEFT_W = 20, 284
local MID_X, MID_W = 320, 576
local RIGHT_X = 912
local RIGHT_W = W - RIGHT_X - 20
local TOP = 84
local ROW_H, ROW_GAP = 70, 8
local CARD = Vector2.new(134, 166)
local CARD_GAP = 10
local DRAG_START = 10
-- phone layout (see the header)
local PW, PH = 760, 400
local PHONE_TOP = 92 -- where the panes start under the header and the LOADOUT | CODEX | DETAILS tabs
local PHONE_TABS = { "Loadout", "Codex", "Details" }

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local state: any = nil -- the latest "Abilities" event
local gui: ScreenGui
local root: Frame
local window: Frame
local open = false

local selectedAbility: string? = nil
local armedSlot: string? = nil -- a slot tapped to receive the next card
local tab = "Primary"
local ownedOnly = false
local vesselFilter: string? = nil

type SlotRow = {
	Slot: string,
	Button: TextButton,
	Stroke: UIStroke,
	Tile: any,
	Name: TextLabel,
	Sub: TextLabel,
	Pips: Frame,
	Sockets: Frame,
	Lock: Frame,
	LockText: TextLabel,
}
local slotRows: { [string]: SlotRow } = {}
local tabButtons: { [string]: { Button: TextButton, Bar: Frame } } = {}
local ownedButton: TextButton
local allButton: TextButton
local vesselFilterButton: TextButton
local countLabel: TextLabel
local grid: ScrollingFrame
local details: ScrollingFrame
local essenceLabel: TextLabel
local goldLabel: TextLabel
local levelLabel: TextLabel
local vesselMedallionHolder: Frame
local vesselName: TextLabel
local vesselRole: TextLabel
local classLabel: TextLabel
local classBadge: Frame
local classGlyph: TextLabel
local classBlurb: TextLabel
local toastFrame: Frame
local toastLabel: TextLabel
local modal: Frame
local modalBox: Frame
local ghost: Frame? = nil

local refreshAll: () -> ()
local layoutPhone = false -- the phone layout is on
local phoneTab = "Loadout"
local setPhoneTab: (name: string) -> () = function(_name: string) end
local panes: { [string]: { Frame: ScrollingFrame, Inner: Frame, X: number, W: number } } = {}
local phoneRefs: { [string]: any } = {}
local phoneTabButtons: { [string]: TextButton } = {}

----------------------------------------------------------------------------------------------------
-- Optional modules
----------------------------------------------------------------------------------------------------

local optional: { [string]: any } = {}
local function optionalModule(key: string, find: () -> Instance?): any
	local cached = optional[key]
	if cached ~= nil then
		return cached or nil
	end
	local module = find()
	if not (module and module:IsA("ModuleScript")) then
		return nil
	end
	local ok, result = pcall(require, module)
	optional[key] = if ok and type(result) == "table" then result else false
	return optional[key] or nil
end

local function abilityController(): any
	return optionalModule("AbilityController", function()
		return script.Parent.Parent:FindFirstChild("AbilityController")
	end)
end

local function codex(): any
	return OnlineUi.SharedModule("Codex")
end

local function runesModule(): any
	return OnlineUi.SharedModule("Runes")
end

-- Calls module.fn(...) when it exists, pcall'd; nil on any failure.
local function try(module: any, name: string, ...): any
	local fn = type(module) == "table" and module[name]
	if type(fn) ~= "function" then
		return nil
	end
	local ok, result = pcall(fn, ...)
	return if ok then result else nil
end

----------------------------------------------------------------------------------------------------
-- Icons
----------------------------------------------------------------------------------------------------

type Tile = { Frame: Frame, Picture: ImageLabel, Glyph: TextLabel }

local function setPicture(picture: ImageLabel, kind: string, id: string): boolean
	local icons = optionalModule("Icons", function()
		return Shared:FindFirstChild("Icons")
	end)
	local has = false
	if icons and type(icons.Get) == "function" then
		local ok, image = pcall(icons.Get, kind, id)
		has = ok and typeof(image) == "string" and image ~= ""
		if has then
			local kit = optionalModule("IconKit", function()
				return script.Parent:FindFirstChild("IconKit")
			end)
			if kit and type(kit.Set) == "function" then
				pcall(kit.Set, picture, kind, id)
			end
			if picture.Image == "" then
				picture.Image = image
			end
		end
	end
	picture.Visible = has
	if not has then
		picture.Image = ""
	end
	return has
end

-- A square icon tile: the colour tile with a glyph, or the painted picture filling it.
local function newTile(parent: Instance, size: number, props: { [string]: any }?): Tile
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundColor3 = p.BackgroundColor3 or Theme.PanelLight
	p.Parent = parent
	local radius = math.max(4, math.floor(size / 7))
	local frame = UiKit.Create("Frame", p, {
		UiKit.Corner(radius),
		UiKit.Create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(110, 110, 130)) }),
	})
	local picture = UiKit.Create("ImageLabel", {
		Name = "Picture",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Crop,
		Visible = false,
		ZIndex = frame.ZIndex,
		Parent = frame,
	}, { UiKit.Corner(radius) })
	local glyph = UiKit.Label({
		Name = "Glyph",
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = OnlineUi.Ink,
		ZIndex = frame.ZIndex,
		Parent = frame,
	})
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0.2, 0),
		PaddingBottom = UDim.new(0.2, 0),
		PaddingLeft = UDim.new(0.2, 0),
		PaddingRight = UDim.new(0.2, 0),
		Parent = glyph,
	})
	return { Frame = frame, Picture = picture, Glyph = glyph }
end

local function setAbilityTile(tile: Tile, abilityId: string?)
	local definition = abilityId and AbilityDefinitions[abilityId]
	if not definition then
		tile.Frame.BackgroundColor3 = Theme.PanelLight
		tile.Picture.Visible = false
		tile.Glyph.Text = ""
		return
	end
	tile.Frame.BackgroundColor3 = definition.Color or Theme.PanelLight
	local pictured = setPicture(tile.Picture, "Ability", abilityId :: string)
	tile.Glyph.Text = if pictured then "" else (definition.IconText or string.sub(definition.DisplayName, 1, 1))
end

----------------------------------------------------------------------------------------------------
-- Data: champions, the Codex, runes
----------------------------------------------------------------------------------------------------

-- abilityId -> { Champion, Slot } from the playable champions' kits (the ability's Vessel of origin).
local ORIGIN: { [string]: { Champion: string, Slot: string } } = {}
local PLAYABLE: { any } = {}
for _, champion in ChampionDefinitions do
	if champion.Playable ~= false and type(champion.Abilities) == "table" and champion.Id then
		table.insert(PLAYABLE, champion)
		for slot, abilityId in champion.Abilities do
			if not ORIGIN[abilityId] then
				ORIGIN[abilityId] = { Champion = champion.Id, Slot = slot }
			end
		end
	end
end
table.sort(PLAYABLE, function(a, b)
	return a.DisplayName < b.DisplayName
end)

local function codexEntry(abilityId: string): any
	local c = codex()
	if type(c) ~= "table" then
		return nil
	end
	for _, key in { "Abilities", "Entries", "ById", "Codex" } do
		local container = c[key]
		if type(container) == "table" and type(container[abilityId]) == "table" then
			return container[abilityId]
		end
	end
	local got = try(c, "Get", abilityId) or try(c, "Entry", abilityId)
	if type(got) == "table" then
		return got
	end
	return OnlineUi.Lookup(c, abilityId)
end

local function costOf(value: any): { Gold: number, Essence: number }?
	if type(value) == "number" then
		return { Gold = 0, Essence = value }
	end
	if type(value) ~= "table" then
		return nil
	end
	local gold = tonumber(value.Gold) or 0
	local essence = tonumber(value.Essence) or 0
	if gold <= 0 and essence <= 0 then
		return nil
	end
	return { Gold = gold, Essence = essence }
end

type Info = {
	Id: string,
	Definition: any,
	Group: string,
	Champion: string?,
	Signature: boolean,
	Unlock: { string },
	UnlockNote: string?,
	Tier: any,
	Lore: string?,
	BuyCost: { Gold: number, Essence: number }?,
	Synergy: { string }?,
}
local infoCache: { [string]: Info } = {}

local function addUnlock(list: { string }, value: any)
	if typeof(value) == "string" and value ~= "" then
		if not table.find(list, value) then
			table.insert(list, value)
		end
	elseif type(value) == "table" then
		local kind = value.Kind or value.Type or value.Source or value.From
		if typeof(kind) == "string" then
			addUnlock(list, kind)
		end
		for key, entry in value do
			if typeof(key) == "number" then
				addUnlock(list, entry)
			elseif typeof(key) == "string" and entry == true and UNLOCK_TEXT[key] then
				addUnlock(list, key)
			end
		end
	end
end

local function info(abilityId: string): Info
	local cached = infoCache[abilityId]
	if cached then
		return cached
	end
	local entry = codexEntry(abilityId) or {}
	local origin = ORIGIN[abilityId]
	local group = entry.Group
	if not (typeof(group) == "string" and GROUP_SLOTS[group]) then
		group = origin and SLOT_GROUP[origin.Slot] or "Skill"
	end
	local champion = entry.Champion or entry.ChampionId or entry.Vessel or (origin and origin.Champion)
	local unlock = {}
	addUnlock(unlock, entry.Unlock)
	addUnlock(unlock, entry.Unlocks)
	addUnlock(unlock, entry.Source)
	local note: string? = nil
	if type(entry.Unlock) == "table" then
		local quest = entry.Unlock.Quest or entry.Unlock.QuestName
		note = if typeof(quest) == "string" then quest else nil
	end
	if typeof(entry.Quest) == "string" then
		note = entry.Quest
	end
	local c = codex()
	local lore = entry.Lore
	if typeof(lore) ~= "string" and type(c) == "table" then
		if type(c.Lore) == "table" then
			lore = c.Lore[abilityId]
		elseif type(c.Lore) == "function" then
			lore = try(c, "Lore", abilityId)
		end
	end
	local buy = costOf(entry.Cost) or costOf(entry.Price) or costOf(entry.OracleCost) or costOf(type(entry.Unlock) == "table" and entry.Unlock.Cost)
	if not buy and type(c) == "table" then
		buy = costOf(try(c, "BuyCost", abilityId)) or costOf(try(c, "OracleCost", abilityId)) or costOf(try(c, "Price", abilityId))
	end
	-- Codex: "Oracle" abilities also drop as Echoes; "Echo" ones the Oracle sells dearer (they have an OracleCost)
	if table.find(unlock, "Oracle") then
		addUnlock(unlock, "Echo")
	end
	if buy then
		addUnlock(unlock, "Oracle")
	end
	local result: Info = {
		Id = abilityId,
		Definition = AbilityDefinitions[abilityId],
		Group = group,
		Champion = if typeof(champion) == "string" then champion else nil,
		Signature = entry.Signature == true,
		Unlock = unlock,
		UnlockNote = note,
		Tier = entry.Tier,
		Lore = if typeof(lore) == "string" and lore ~= "" then lore else nil,
		BuyCost = buy,
		Synergy = if type(entry.Synergy) == "table" then entry.Synergy else nil,
	}
	infoCache[abilityId] = result
	return result
end

-- Every ability the Codex lists (else every playable champion's kit), that AbilityDefinitions knows.
local allAbilities: { string }? = nil
local function abilityList(): { string }
	if allAbilities then
		return allAbilities
	end
	local seen, list = {}, {}
	local function add(id: any)
		if typeof(id) == "string" and AbilityDefinitions[id] and not seen[id] then
			seen[id] = true
			table.insert(list, id)
		end
	end
	local c = codex()
	if type(c) == "table" then
		for _, key in { "Abilities", "Entries", "ById", "Codex" } do
			local container = c[key]
			if type(container) == "table" then
				for k, v in container do
					if typeof(k) == "string" then
						add(k)
					elseif type(v) == "table" then
						add(v.Id or v.AbilityId)
					else
						add(v)
					end
				end
			end
		end
		for _, name in { "List", "All", "Ids" } do
			local listed = if type(c[name]) == "function" then try(c, name) else nil
			if type(listed) == "table" then
				for _, v in listed do
					add(if type(v) == "table" then (v.Id or v.AbilityId) else v)
				end
			end
		end
	end
	for _, champion in PLAYABLE do
		for _, slot in SLOT_ORDER do
			add(champion.Abilities[slot])
		end
	end
	table.sort(list, function(a, b)
		local ia, ib = ORIGIN[a], ORIGIN[b]
		local ca = ia and ChampionDefinitions[ia.Champion]
		local cb = ib and ChampionDefinitions[ib.Champion]
		local na = ca and ca.DisplayName or "~"
		local nb = cb and cb.DisplayName or "~"
		if na ~= nb then
			return na < nb
		end
		return AbilityDefinitions[a].DisplayName < AbilityDefinitions[b].DisplayName
	end)
	-- the Codex may load later than us: only keep the list once it has
	if c then
		allAbilities = list
	end
	return list
end

local function rankNumber(name: string, default: number): number
	local c = codex()
	local value = type(c) == "table" and tonumber(c[name])
	return value or default
end

local function maxRank(): number
	return rankNumber("MaxRank", 10)
end

-- Codex.RankDamage(rank) / RankCooldown(rank) are the multipliers (else the design numbers: +7% / -1.5% per rank).
local function rankDamage(rank: number): number
	local value = tonumber(try(codex(), "RankDamage", rank))
	return value or (1 + rankNumber("RankDamage", 0.07) * math.max(rank - 1, 0))
end

local function rankCooldown(rank: number): number
	local value = tonumber(try(codex(), "RankCooldown", rank))
	return value or math.max(0.1, 1 - rankNumber("RankCooldown", 0.015) * math.max(rank - 1, 0))
end

local function rankUpCost(abilityId: string, rank: number): { Gold: number, Essence: number }?
	local c = codex()
	if type(c) ~= "table" then
		return nil
	end
	local cost = costOf(try(c, "RankCost", abilityId, rank)) or costOf(try(c, "RankUpCost", abilityId, rank))
	if not cost and type(c.RankCosts) == "table" then
		cost = costOf(c.RankCosts[rank + 1]) or costOf(c.RankCosts[rank])
	end
	return cost
end

local function socketCount(rank: number): number
	local c = codex()
	local count = tonumber(try(c, "SocketCount", rank)) or tonumber(try(c, "Sockets", rank))
	if count then
		return math.clamp(math.floor(count), 0, 2)
	end
	return if rank >= 5 then 2 else 1
end

-- Runes
local function runeDef(runeId: string): any
	local runes = runesModule()
	if type(runes) ~= "table" then
		return nil
	end
	local got = try(runes, "Get", runeId)
	if type(got) == "table" then
		return got
	end
	if type(runes.Runes) == "table" and type(runes.Runes[runeId]) == "table" then
		return runes.Runes[runeId]
	end
	return OnlineUi.Lookup(runes, runeId)
end

local function runeName(runeId: string): string
	local def = runeDef(runeId)
	return (def and (def.Name or def.DisplayName)) or OnlineUi.Prettify(runeId)
end

local function runeText(runeId: string): string
	local def = runeDef(runeId)
	local text = def and (def.Description or def.Text or def.Desc)
	if typeof(text) ~= "string" then
		text = try(runesModule(), "Describe", runeId)
	end
	return if typeof(text) == "string" then text else ""
end

local function runeTarget(runeId: string): string?
	local def = runeDef(runeId)
	local target = def and (def.Ability or def.AbilityId or def.For)
	return if typeof(target) == "string" then target else nil -- (Runes: Kind "Signature" runes name their Ability)
end

local function runeFits(runeId: string, abilityId: string): boolean
	local runes = runesModule()
	if type(runes) == "table" then
		for _, name in { "Fits", "CanSocket" } do
			if type(runes[name]) == "function" then
				local ok, fits = pcall(runes[name], runeId, abilityId)
				if ok and typeof(fits) == "boolean" then
					return fits
				end
			end
		end
	end
	local def = runeDef(runeId)
	if def and type(def.Abilities) == "table" then
		return table.find(def.Abilities, abilityId) ~= nil
	end
	local target = runeTarget(runeId)
	return target == nil or target == abilityId
end

local function runeColor(runeId: string): Color3
	local def = runeDef(runeId)
	if def and typeof(def.Color) == "Color3" then
		return def.Color
	end
	local colors = type(runesModule()) == "table" and runesModule().RarityColors
	local rarity = def and def.Rarity
	if type(colors) == "table" and typeof(colors[rarity]) == "Color3" then
		return colors[rarity]
	end
	return if runeTarget(runeId) then GOLD else ESSENCE
end

local function runeGlyph(runeId: string): string
	local def = runeDef(runeId)
	local glyph = def and (def.Glyph or def.IconText)
	return if typeof(glyph) == "string" and glyph ~= "" then glyph else string.sub(runeName(runeId), 1, 1)
end

----------------------------------------------------------------------------------------------------
-- Data: the hero
----------------------------------------------------------------------------------------------------

local function profile(): any
	local data = OnlineClient.Get("Profile")
	return if type(data) == "table" then data else nil
end

local function characterData(): any
	local data = OnlineClient.Get("Character")
	return if type(data) == "table" then data else nil
end

local function heroLevel(): number
	local character = characterData()
	local level = character and tonumber(character.Level)
	if not level then
		level = tonumber(player:GetAttribute("OnlineLevel"))
	end
	if not level then
		local p = profile()
		level = p and type(p.Hero) == "table" and tonumber(p.Hero.Level)
	end
	return level or 1
end

local function gold(): number
	for _, source in { OnlineClient.Get("Inventory"), characterData(), profile() } do
		if type(source) == "table" and tonumber(source.Gold) then
			return tonumber(source.Gold) :: number
		end
	end
	return 0
end

function AbilitiesUi.Essence(): number?
	if type(state) == "table" and tonumber(state.Essence) then
		return tonumber(state.Essence)
	end
	local p = profile()
	for _, source in { characterData(), p, p and p.Hero } do
		if type(source) == "table" and tonumber(source.Essence) then
			return tonumber(source.Essence)
		end
	end
	return nil
end

local function vessel(): string?
	local candidates = {
		type(state) == "table" and state.Vessel,
		(function()
			local p = profile()
			return p and type(p.Hero) == "table" and p.Hero.ChampionId
		end)(),
		(function()
			local c = characterData()
			return c and c.ChampionId
		end)(),
		player.Character and player.Character:GetAttribute("ChampionId"),
		player:GetAttribute("ChampionId"),
	}
	for _, id in candidates do
		if typeof(id) == "string" and ChampionDefinitions[id] then
			return id
		end
	end
	return nil
end

-- The hero's patron god (ONLINE.md "Patrons"): the Abilities state's Patron (the server's Patrons.Of), else nil.
local function patron(): string?
	local id = type(state) == "table" and state.Patron
	return if typeof(id) == "string" and ChampionDefinitions[id] then id else nil
end

-- A lazily required sibling controller module (PatronUi, LookPicker), or nil.
local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

-- The hero's class: the Abilities state's, the Profile's, else its Vessel's.
local function heroClass(): string?
	if type(state) == "table" and Classes.IsValid(state.Class) then
		return state.Class
	end
	local p = profile()
	local hero = p and type(p.Hero) == "table" and p.Hero
	if hero and Classes.IsValid(hero.Class) then
		return hero.Class
	end
	return Classes.ForChampion(vessel())
end

local function flexSlot(): string
	local slot = type(state) == "table" and state.FlexSlot
	return if typeof(slot) == "string" and SLOT_GROUP[slot] then slot else Classes.FlexSlot
end

-- The class an ability belongs to (its champion's), nil when it has none (any class may use it).
local function abilityClass(abilityId: string): string?
	-- a class-only ability (Taunt, Execute...) carries its class; the rest take their champion's
	local entry = codexEntry(abilityId)
	if type(entry) == "table" and Classes.IsValid(entry.Class) then
		return entry.Class
	end
	return Classes.ForChampion(info(abilityId).Champion)
end

-- Another class's ability (shown only as a flex Skill).
local function offClass(abilityId: string): boolean
	local class, mine = abilityClass(abilityId), heroClass()
	return class ~= nil and mine ~= nil and class ~= mine
end

function AbilitiesUi.SlotLevel(slot: string): number
	local levels = type(state) == "table" and state.SlotLevels
	if type(levels) == "table" and tonumber(levels[slot]) then
		return tonumber(levels[slot]) :: number
	end
	local c = codex()
	local level = tonumber(try(c, "SlotUnlockLevel", slot))
	if level then
		return level
	end
	local codexLevels = type(c) == "table" and (c.SlotLevels or c.SlotUnlockLevel)
	if type(codexLevels) == "table" and tonumber(codexLevels[slot]) then
		return tonumber(codexLevels[slot]) :: number
	end
	return SLOT_LEVEL_FALLBACK[slot] or 1
end

local function slotLocked(slot: string): boolean
	local character = player.Character
	if character and character:GetAttribute(Loadout.Attribute(slot)) == "" then
		return true
	end
	return heroLevel() < AbilitiesUi.SlotLevel(slot)
end

-- The ability in a slot: the Abilities state's Loadout, else the character's (Shared/Loadout).
local function slotAbility(slot: string): string?
	local loadout = type(state) == "table" and state.Loadout
	if type(loadout) == "table" then
		local id = loadout[slot]
		return if typeof(id) == "string" and id ~= "" and AbilityDefinitions[id] then id else nil
	end
	local character = player.Character
	if not character or character:GetAttribute(Loadout.Attribute(slot)) == "" then
		return nil
	end
	return Loadout.AbilityId(character, slot, vessel())
end

local function slotOf(abilityId: string): string?
	for _, slot in SLOT_ORDER do
		if slotAbility(slot) == abilityId then
			return slot
		end
	end
	return nil
end

-- The ability's rank if learned, else nil.
function AbilitiesUi.RankOf(abilityId: string): number?
	local unlocked = type(state) == "table" and state.Unlocked
	if type(unlocked) == "table" then
		local entry = unlocked[abilityId]
		if type(entry) == "table" then
			return math.max(1, math.floor(tonumber(entry.Rank) or 1))
		elseif tonumber(entry) then
			return math.max(1, math.floor(tonumber(entry) :: number))
		elseif entry == true then
			return 1
		end
		-- a signature of the hero's patron comes with it (Codex.IsUnlocked)
		local i = info(abilityId)
		if i.Signature and i.Champion ~= nil and i.Champion == patron() then
			return 1
		end
		return nil
	end
	-- no state yet: the Vessel's kit and whatever is equipped count as learned
	local champion = vessel() and ChampionDefinitions[vessel() :: string]
	if champion and table.find({ champion.Abilities.Primary, champion.Abilities.Secondary, champion.Abilities.Q, champion.Abilities.E, champion.Abilities.R, champion.Abilities.Space }, abilityId) then
		return 1
	end
	return if slotOf(abilityId) then 1 else nil
end

function AbilitiesUi.GetState(): any
	return state
end

local function socketed(abilityId: string, index: number): string?
	local sockets = type(state) == "table" and state.Sockets
	local list = type(sockets) == "table" and sockets[abilityId]
	if type(list) ~= "table" then
		return nil
	end
	local id = list[index]
	if id == nil then
		id = list[tostring(index)]
	end
	return if typeof(id) == "string" and id ~= "" then id else nil
end

local function ownedRunes(): { [string]: number }
	local runes = type(state) == "table" and state.Runes
	local out = {}
	if type(runes) == "table" then
		for id, count in runes do
			local n = tonumber(count)
			if typeof(id) == "string" and n and n > 0 then
				out[id] = n
			end
		end
	end
	return out
end

-- Whether `abilityId` may go into `slot` now, and if not, why.
local function canEquip(abilityId: string, slot: string): (boolean, string?)
	local i = info(abilityId)
	if not AbilitiesUi.RankOf(abilityId) then
		return false, string.format("%s isn't learned yet.", i.Definition.DisplayName)
	end
	if slotLocked(slot) then
		return false, string.format("The %s slot opens at level %d.", SLOT_KEYS[slot], AbilitiesUi.SlotLevel(slot))
	end
	if SLOT_GROUP[slot] ~= i.Group then
		local fits = {}
		for _, s in GROUP_SLOTS[i.Group] or {} do
			table.insert(fits, SLOT_KEYS[s])
		end
		return false, string.format("A %s ability goes in %s.", i.Group, table.concat(fits, " or "))
	end
	if offClass(abilityId) and not (slot == flexSlot() and i.Group == "Skill") then
		local class = Classes.Get(abilityClass(abilityId))
		return false, string.format("%s is a %s ability: only the %s (flex) slot takes another class's Skill.", i.Definition.DisplayName, class and class.DisplayName or "another class's", SLOT_KEYS[flexSlot()] or "E")
	end
	if i.Signature and i.Champion and patron() ~= i.Champion then
		local champion = ChampionDefinitions[i.Champion]
		return false, string.format("Signature: needs %s as your patron.", champion and champion.DisplayName or i.Champion)
	end
	return true, nil
end

----------------------------------------------------------------------------------------------------
-- Formatting
----------------------------------------------------------------------------------------------------

local function num(value: number): string
	local text = string.format("%.1f", value)
	text = string.gsub(text, "%.0$", "")
	return text
end

local function costRich(cost: { Gold: number, Essence: number }?): string
	if not cost then
		return ""
	end
	local parts = {}
	if cost.Gold > 0 then
		table.insert(parts, string.format('<font color="%s">● %s</font>', OnlineUi.Hex(GOLD), OnlineUi.Commas(cost.Gold)))
	end
	if cost.Essence > 0 then
		table.insert(parts, string.format('<font color="%s">◇ %s</font>', OnlineUi.Hex(ESSENCE), OnlineUi.Commas(cost.Essence)))
	end
	return table.concat(parts, "  ")
end

local function affordable(cost: { Gold: number, Essence: number }?): boolean
	if not cost then
		return true
	end
	return gold() >= cost.Gold and (AbilitiesUi.Essence() or 0) >= cost.Essence
end

-- Per-step values of a combo ("11 / 15"), or the single value.
local function perStep(definition: any, field: string, format: (number) -> string): string
	local steps = definition.Combo and definition.Combo.Steps
	if not steps then
		return format(tonumber(definition[field]) or 0)
	end
	local parts = {}
	for _, step in steps do
		table.insert(parts, format(tonumber(step[field] or definition[field]) or 0))
	end
	return table.concat(parts, " / ")
end

local function statLines(definition: any, rank: number): { string }
	local dm = rankDamage(rank)
	local cm = rankCooldown(rank)
	local value = function(n: number): string
		return string.format('<font color="#FFF0D2"><b>%s</b></font>', num(n))
	end
	local lines = {}
	local damage: string? = nil
	if definition.Area and definition.Area.Tick then
		damage = string.format("%s every %ss", value(definition.Area.Tick.Damage * dm), num(definition.Area.Tick.Interval))
	elseif definition.Zone and definition.Zone.TickInterval and (definition.Damage or 0) > 0 then
		damage = string.format("%s every %ss", value(definition.Damage * dm), num(definition.Zone.TickInterval))
	elseif definition.Dash and definition.Dash.Collide and definition.Dash.Collide.Damage then
		damage = value(definition.Dash.Collide.Damage * dm)
	elseif definition.Combo then
		damage = perStep(definition, "Damage", function(n)
			return value(n * dm)
		end)
	elseif (definition.Damage or 0) > 0 then
		local count = definition.Projectile and definition.Projectile.Count or 1
		damage = if count > 1 then string.format("%d × %s", count, value(definition.Damage * dm)) else value(definition.Damage * dm)
	end
	if definition.OnHit and definition.OnHit.Poison then
		local poison = definition.OnHit.Poison
		local dot = string.format("%s/s poison for %ss", value(poison.Damage * dm), num(poison.Ticks))
		damage = if damage then damage .. " + " .. dot else dot
	end
	if damage then
		table.insert(lines, "Damage   " .. damage)
	end
	local heal = (definition.Splash and definition.Splash.Heal) or definition.AllyHeal or definition.SelfHeal
	if tonumber(heal) then
		table.insert(lines, "Heal   " .. value(heal * dm))
	end
	local shield = definition.SelfShield or definition.TeamShield or definition.AllyShield
	if type(shield) == "table" and tonumber(shield.Amount) then
		table.insert(lines, string.format("Shield   %s for %ss", value(shield.Amount * dm), num(shield.Duration or 0)))
	end
	if definition.Charges then
		table.insert(lines, string.format("Charges   %s, one back every %ss", value(definition.Charges.Count), num(definition.Charges.Recharge * cm)))
	else
		table.insert(lines, "Cooldown   " .. perStep(definition, "Cooldown", function(n)
			return value(n * cm) .. "s"
		end))
	end
	local range = tonumber(definition.Range)
		or (definition.Projectile and tonumber(definition.Projectile.Range))
		or (definition.Cone and tonumber(definition.Cone.Range))
		or (definition.Dash and tonumber(definition.Dash.Distance))
	if range then
		table.insert(lines, "Range   " .. value(range))
	elseif definition.Area and tonumber(definition.Area.Radius) then
		table.insert(lines, "Radius   " .. value(definition.Area.Radius))
	end
	local cast: string
	if definition.Combo then
		cast = perStep(definition, "CastTime", function(n)
			return value(n) .. "s"
		end)
	elseif (definition.CastTime or 0) > 0 then
		cast = value(definition.CastTime) .. "s"
	elseif definition.Dash and definition.Dash.Telegraph then
		cast = value(definition.Dash.Startup) .. "s wind-up"
	else
		cast = "Instant"
	end
	table.insert(lines, "Cast time   " .. cast)
	-- muted label, bright value
	for index, line in lines do
		local label, rest = string.match(line, "^(.-)   (.*)$")
		if label then
			lines[index] = string.format('<font color="#BAAE98">%s</font>   %s', label, rest)
		end
	end
	return lines
end

----------------------------------------------------------------------------------------------------
-- Toast and modal
----------------------------------------------------------------------------------------------------

local toastToken = 0
local function toast(text: string, kind: string?)
	toastToken += 1
	local mine = toastToken
	toastLabel.Text = text
	local color = if kind == "Warn" then Theme.Warning elseif kind == "Good" then Theme.Good else GOLD
	toastLabel.TextColor3 = color
	local stroke = toastFrame:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = color
	end
	toastFrame.Visible = true
	toastFrame.Position = UDim2.new(0.5, 0, 1, -6)
	TweenService:Create(toastFrame, OnlineUi.POP, { Position = UDim2.new(0.5, 0, 1, -18) }):Play()
	task.delay(3, function()
		if toastToken == mine then
			toastFrame.Visible = false
		end
	end)
end

local function closeModal()
	modal.Visible = false
	for _, child in modalBox:GetChildren() do
		if not child:IsA("UICorner") and not child:IsA("UIStroke") and not child:IsA("UIGradient") then
			child:Destroy()
		end
	end
end

-- Opens the in-window modal box at `size`, titled; returns the box to fill.
local function openModal(title: string, size: Vector2): Frame
	closeModal()
	modalBox.Size = UDim2.fromOffset(size.X, size.Y)
	-- the phone window is small: the box shrinks to fit inside it
	local fit = modalBox:FindFirstChild("PhoneFit") :: UIScale?
	if not fit then
		fit = Instance.new("UIScale")
		fit.Name = "PhoneFit"
		fit.Parent = modalBox
	end
	local room = window.Size
	fit.Scale = if layoutPhone then math.min(1, (room.X.Offset - 16) / size.X, (room.Y.Offset - 16) / size.Y) else 1
	OnlineUi.Title(modalBox, title, UDim2.fromOffset(20, 16))
	OnlineUi.CloseButton(modalBox, closeModal)
	modal.Visible = true
	modalBox.Position = UDim2.new(0.5, 0, 0.5, 16)
	TweenService:Create(modalBox, OnlineUi.FAST, { Position = UDim2.fromScale(0.5, 0.5) }):Play()
	return modalBox
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local function equip(abilityId: string, slot: string)
	local ok, reason = canEquip(abilityId, slot)
	if not ok then
		toast(reason or "You can't equip that there.", "Warn")
		OnlineUi.Sound("ui_click")
		return
	end
	if slotAbility(slot) == abilityId then
		return
	end
	OnlineClient.Send("SetLoadout", slot, abilityId)
	OnlineUi.Sound("ui_aspect")
	-- predict it (a swap when it sat in another slot); the server's next Abilities state is authoritative
	if type(state) == "table" and type(state.Loadout) == "table" then
		local previous = state.Loadout[slot]
		for _, other in SLOT_ORDER do
			if other ~= slot and state.Loadout[other] == abilityId then
				state.Loadout[other] = previous or ""
			end
		end
		state.Loadout[slot] = abilityId
	end
	armedSlot = nil
	selectedAbility = abilityId
	refreshAll()
	if layoutPhone then
		setPhoneTab("Loadout")
	end
end

-- The first slot the ability fits now (the armed one first).
local function bestSlot(abilityId: string): string?
	if armedSlot and canEquip(abilityId, armedSlot) then
		return armedSlot
	end
	local group = info(abilityId).Group
	local fallback: string? = nil
	local slots = GROUP_SLOTS[group] or {}
	if offClass(abilityId) then
		slots = { flexSlot() }
	end
	for _, slot in slots do
		if canEquip(abilityId, slot) then
			if not slotAbility(slot) then
				return slot
			end
			fallback = fallback or slot
		end
	end
	return fallback
end

local function clearSlot(slot: string)
	if not slotAbility(slot) then
		return
	end
	OnlineClient.Send("ClearSlot", slot)
	OnlineUi.Sound("ui_click")
	if type(state) == "table" and type(state.Loadout) == "table" then
		state.Loadout[slot] = ""
	end
	refreshAll()
end

local function selectAbility(abilityId: string?)
	selectedAbility = abilityId
	refreshAll()
end

----------------------------------------------------------------------------------------------------
-- Left: the slots
----------------------------------------------------------------------------------------------------

local function pips(parent: Frame, rank: number?, size: number, gap: number)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	if not rank then
		return
	end
	local count = maxRank()
	for index = 1, count do
		local lit = index <= rank
		UiKit.Create("Frame", {
			Position = UDim2.fromOffset((index - 1) * (size + gap), 0),
			Size = UDim2.fromOffset(size, size),
			BackgroundColor3 = if lit then GOLD else OnlineUi.CellOff,
			BorderSizePixel = 0,
			Rotation = 45,
			ZIndex = parent.ZIndex,
			Parent = parent,
		}, { UiKit.Corner(1) })
	end
end

local function socketDots(parent: Frame, abilityId: string?, rank: number?)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	if not abilityId or not rank then
		return
	end
	local count = socketCount(rank)
	for index = 1, 2 do
		local runeId = socketed(abilityId, index)
		local available = index <= count
		local dot = UiKit.Create("Frame", {
			Position = UDim2.fromOffset((index - 1) * 18, 0),
			Size = UDim2.fromOffset(14, 14),
			BackgroundColor3 = if runeId then runeColor(runeId) else Color3.fromRGB(20, 16, 13),
			BackgroundTransparency = if available then 0 else 0.6,
			Parent = parent,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
		local stroke = UiKit.Stroke(if runeId then Color3.new(1, 1, 1) else (if available then OnlineUi.GoldDeep else Theme.PanelStroke), 1.5)
		stroke.Transparency = if available then 0.1 else 0.6
		stroke.Parent = dot
	end
end

local function slotUnder(position: Vector2): string?
	if layoutPhone and phoneTab ~= "Loadout" then
		return nil -- the slots aren't on screen
	end
	for slot, row in slotRows do
		local p, s = row.Button.AbsolutePosition, row.Button.AbsoluteSize
		if position.X >= p.X and position.X <= p.X + s.X and position.Y >= p.Y and position.Y <= p.Y + s.Y then
			return slot
		end
	end
	return nil
end

local function refreshSlots()
	for _, slot in SLOT_ORDER do
		local row = slotRows[slot]
		local abilityId = slotAbility(slot)
		local locked = slotLocked(slot)
		local definition = abilityId and AbilityDefinitions[abilityId]
		row.Lock.Visible = locked
		row.LockText.Text = string.format("Opens at level %d", AbilitiesUi.SlotLevel(slot))
		setAbilityTile(row.Tile, if locked then nil else abilityId)
		row.Tile.Frame.Visible = not locked
		row.Name.Text = if locked then "Locked" elseif definition then definition.DisplayName else "Empty"
		row.Name.TextColor3 = if definition and not locked then Theme.Text else Theme.Subtext
		local group = SLOT_GROUP[slot]
		row.Sub.Text = string.upper(group)
		row.Sub.TextColor3 = GROUP_COLORS[group] or Theme.Subtext
		local rank = abilityId and not locked and AbilitiesUi.RankOf(abilityId) or nil
		pips(row.Pips, rank, 6, 4)
		socketDots(row.Sockets, if locked then nil else abilityId, rank)
		-- highlight: armed (waiting for a card), selected card fits here, or holds the selected ability
		local fits = selectedAbility ~= nil and not locked and canEquip(selectedAbility, slot)
		local holds = selectedAbility ~= nil and abilityId == selectedAbility
		row.Stroke.Color = if armedSlot == slot then Color3.new(1, 1, 1)
			elseif holds then GOLD
			elseif fits then (GROUP_COLORS[group] or GOLD)
			else Theme.PanelStroke
		row.Stroke.Thickness = if armedSlot == slot or holds then 2.5 elseif fits then 2 else 1.5
		row.Button.BackgroundColor3 = if armedSlot == slot then OnlineUi.CellOn else OnlineUi.CellOff
	end
end

local function buildSlotRow(parent: Instance, slot: string, index: number)
	local button: TextButton = UiKit.Create("TextButton", {
		Name = slot,
		Position = UDim2.fromOffset(0, (index - 1) * (ROW_H + ROW_GAP)),
		Size = UDim2.new(1, 0, 0, ROW_H),
		BackgroundColor3 = OnlineUi.CellOff,
		AutoButtonColor = false,
		Text = "",
		Parent = parent,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
	stroke.Parent = button
	local tile = newTile(button, 54, { Position = UDim2.fromOffset(8, 8) })
	local chip = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(35, ROW_H - 6),
		Size = UDim2.fromOffset(if #SLOT_KEYS[slot] > 1 then 42 else 22, 15),
		BackgroundColor3 = Theme.Panel,
		ZIndex = 3,
		Parent = button,
	}, { UiKit.Corner(4), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
	UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = SLOT_KEYS[slot], TextSize = 10, TextColor3 = GOLD, ZIndex = 4, Parent = chip })
	local name = UiKit.Label({
		Position = UDim2.fromOffset(72, 9),
		Size = UDim2.new(1, -80, 0, 18),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = button,
	})
	local sub = UiKit.Label({
		Position = UDim2.fromOffset(72, 28),
		Size = UDim2.new(1, -80, 0, 12),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = button,
	})
	local pipRow = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(75, 50),
		Size = UDim2.fromOffset(100, 6),
		BackgroundTransparency = 1,
		Parent = button,
	})
	local sockets = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 46),
		Size = UDim2.fromOffset(32, 14),
		BackgroundTransparency = 1,
		Parent = button,
	})
	local lock = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(18, 14, 12),
		BackgroundTransparency = 0.04, -- solid: the row's own name and sockets used to show through ("Q ◦ LOCKED")
		Visible = false,
		ZIndex = 5,
		Parent = button,
	}, { UiKit.Corner(10) })
	UiKit.Label({ Position = UDim2.fromOffset(8, 8), Size = UDim2.fromOffset(54, 54), Text = "🔒", TextSize = 28, ZIndex = 6, Parent = lock })
	local lockText = UiKit.Label({
		Position = UDim2.fromOffset(72, 30),
		Size = UDim2.new(1, -80, 0, 14),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 6,
		Parent = lock,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(72, 10),
		Size = UDim2.new(1, -80, 0, 18),
		Text = SLOT_KEYS[slot] .. "  ·  LOCKED",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 6,
		Parent = lock,
	})

	button.MouseEnter:Connect(function()
		if armedSlot ~= slot then
			button.BackgroundColor3 = OnlineUi.CellHover
		end
	end)
	button.MouseLeave:Connect(function()
		if armedSlot ~= slot then
			button.BackgroundColor3 = OnlineUi.CellOff
		end
	end)
	button.Activated:Connect(function()
		if slotLocked(slot) then
			toast(string.format("The %s slot opens at level %d.", SLOT_KEYS[slot], AbilitiesUi.SlotLevel(slot)), "Warn")
			return
		end
		-- a selected card that fits goes in; otherwise the slot is armed and the Codex shows what fits it
		local current = slotAbility(slot)
		if selectedAbility and selectedAbility ~= current and canEquip(selectedAbility, slot) then
			equip(selectedAbility, slot)
			return
		end
		OnlineUi.Sound("ui_click")
		if armedSlot == slot then
			armedSlot = nil
		else
			armedSlot = slot
			tab = SLOT_GROUP[slot]
		end
		selectedAbility = current or selectedAbility
		refreshAll()
		if layoutPhone and armedSlot == slot then
			setPhoneTab("Codex") -- the Codex on what fits this slot
		end
	end)
	button.MouseButton2Click:Connect(function()
		clearSlot(slot)
	end)
	slotRows[slot] = {
		Slot = slot,
		Button = button,
		Stroke = stroke,
		Tile = tile,
		Name = name,
		Sub = sub,
		Pips = pipRow,
		Sockets = sockets,
		Lock = lock,
		LockText = lockText,
	}
end

----------------------------------------------------------------------------------------------------
-- Vessel
----------------------------------------------------------------------------------------------------

local function openVesselPicker()
	-- ONLINE.md "Look": the body grid + palette / glow + a live preview (LookPicker); the grid below is the fallback
	local picker = sibling("LookPicker")
	if picker and type(picker.Open) == "function" then
		picker.Open({
			Body = vessel(),
			Class = heroClass(),
			Look = type(state) == "table" and state.Look or nil,
			OnConfirm = function(body: string, look: any, bodyChanged: boolean, lookChanged: boolean)
				if lookChanged then
					OnlineClient.Send("SetLook", look)
				end
				if bodyChanged then
					OnlineClient.Send("ChangeVessel", body)
					toast("Asking the shrine…", "Info")
				end
				OnlineUi.Sound("ui_aspect")
			end,
		})
		return
	end
	local current = vessel()
	local picked = current
	local choices = {} -- the class's own champion bodies only (Classes.BodyAllowed)
	local classId = heroClass()
	for _, c in PLAYABLE do
		if classId == nil or Classes.BodyAllowed(classId, c.Id) then
			table.insert(choices, c)
		end
	end
	local columns = 5
	local cardSize = Vector2.new(124, 132)
	local rows = math.ceil(#choices / columns)
	local gridW = columns * cardSize.X + (columns - 1) * 10
	local box = openModal("APPEARANCE", Vector2.new(gridW + 40, math.min(rows, 3) * (cardSize.Y + 10) + 196))
	UiKit.Label({
		Position = UDim2.fromOffset(20, 50),
		Size = UDim2.new(1, -40, 0, 30),
		Text = "Cosmetic: change how your hero looks, from your class's champion bodies. Your class, abilities, ranks and runes don't change (a ★ signature ability needs its champion as your patron god). Free at the shrine in Helios' Rest.",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = modalBox.ZIndex,
		Parent = box,
	})
	local scroller = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(20, 88),
		Size = UDim2.new(1, -28, 1, -88 - 76),
		CanvasSize = UDim2.fromOffset(0, rows * (cardSize.Y + 10)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		Parent = box,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(cardSize.X, cardSize.Y),
			CellPadding = UDim2.fromOffset(10, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local strokes: { [string]: UIStroke } = {}
	local confirm: TextButton
	local function redraw()
		for id, stroke in strokes do
			stroke.Color = if id == picked then GOLD elseif id == current then OnlineUi.GoldDeep else Theme.PanelStroke
			stroke.Thickness = if id == picked then 3 else 1.5
		end
		local champion = picked and ChampionDefinitions[picked]
		confirm.Text = if picked == current then "CURRENT LOOK" else string.format("WEAR %s", string.upper(champion and champion.DisplayName or "?"))
		OnlineUi.SetEnabled(confirm, picked ~= nil and picked ~= current)
	end
	for index, champion in choices do
		local look = champion.Appearance or {}
		local card: TextButton = UiKit.Create("TextButton", {
			LayoutOrder = index,
			BackgroundColor3 = OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = "",
			Parent = scroller,
		}, { UiKit.Corner(10) })
		local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
		stroke.Parent = card
		strokes[champion.Id] = stroke
		UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 66),
			BackgroundColor3 = look.Body or Theme.PanelLight,
			BorderSizePixel = 0,
			Parent = card,
		}, {
			UiKit.Corner(10),
			UiKit.Create("UIGradient", {
				Color = ColorSequence.new(look.Trim or Theme.PanelLight, look.Body or Theme.Panel),
				Rotation = 90,
				Transparency = NumberSequence.new(0, 1),
			}),
		})
		OnlineUi.Medallion(card, 52, champion.Id, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(cardSize.X / 2, 44) })
		UiKit.Label({ Position = UDim2.fromOffset(0, 78), Size = UDim2.new(1, 0, 0, 20), Text = champion.DisplayName, Font = Enum.Font.GothamBlack, TextSize = 16, Parent = card })
		if champion.Id == current then
			UiKit.Label({ Position = UDim2.fromOffset(0, 104), Size = UDim2.new(1, 0, 0, 12), Text = "CURRENT", TextSize = 9, TextColor3 = GOLD, Parent = card })
		end
		card.Activated:Connect(function()
			picked = champion.Id
			OnlineUi.Sound("ui_click")
			redraw()
		end)
	end
	confirm = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -18),
		Size = UDim2.fromOffset(260, 46),
		Text = "",
		TextSize = 17,
		Parent = box,
	}, true, function()
		if confirm:GetAttribute("Enabled") ~= true or not picked then
			return
		end
		OnlineClient.Send("ChangeVessel", picked)
		OnlineUi.Sound("ui_aspect")
		toast("Asking the shrine…", "Info")
		closeModal()
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -18),
		Size = UDim2.fromOffset(120, 46),
		Text = "CANCEL",
		TextSize = 16,
		Parent = box,
	}, false, closeModal)
	redraw()
end

-- The class grid: each class with its role, description and resource. CHANGE sends ChangeClass (free, at the shrine or
-- in a town; each class keeps its own loadout; the appearance is kept).
local function openClassPicker()
	local current = heroClass()
	local picked = current
	local list = Classes.All()
	local cardSize = Vector2.new(196, 232)
	local gap = 10
	local box = openModal("CHANGE CLASS", Vector2.new(#list * cardSize.X + (#list - 1) * gap + 40, cardSize.Y + 196))
	UiKit.Label({
		Position = UDim2.fromOffset(20, 50),
		Size = UDim2.new(1, -40, 0, 30),
		Text = "Your class decides which abilities you can equip (plus one flex Skill in E) and your class resource. Level, gear, learned abilities, ranks and runes are shared; each class remembers its own loadout. Your appearance stays. Free at the shrine in Helios' Rest.",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = modalBox.ZIndex,
		Parent = box,
	})
	local row = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 92),
		Size = UDim2.new(1, -40, 0, cardSize.Y),
		BackgroundTransparency = 1,
		Parent = box,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, gap),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local strokes: { [string]: UIStroke } = {}
	local confirm: TextButton
	local function redraw()
		for id, stroke in strokes do
			local def = Classes.Get(id)
			stroke.Color = if id == picked then def.Color elseif id == current then OnlineUi.GoldDeep else Theme.PanelStroke
			stroke.Thickness = if id == picked then 3 else 1.5
		end
		local def = Classes.Get(picked)
		confirm.Text = if picked == current then "YOUR CLASS" else string.format("BECOME A %s", string.upper(def and def.DisplayName or "?"))
		OnlineUi.SetEnabled(confirm, picked ~= nil and picked ~= current)
	end
	for index, def in list do
		local card: TextButton = UiKit.Create("TextButton", {
			LayoutOrder = index,
			Size = UDim2.fromOffset(cardSize.X, cardSize.Y),
			BackgroundColor3 = OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = "",
			Parent = row,
		}, { UiKit.Corner(10) })
		local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
		stroke.Parent = card
		strokes[def.Id] = stroke
		UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 62),
			BackgroundColor3 = def.Color,
			BorderSizePixel = 0,
			Parent = card,
		}, { UiKit.Corner(10), UiKit.Create("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(0.3, 1) }) })
		UiKit.Label({ Position = UDim2.fromOffset(0, 6), Size = UDim2.new(1, 0, 0, 34), Text = def.Glyph, TextSize = 28, TextColor3 = Color3.new(1, 1, 1), Parent = card })
		UiKit.Label({ Position = UDim2.fromOffset(0, 44), Size = UDim2.new(1, 0, 0, 22), Text = string.upper(def.DisplayName), Font = Enum.Font.GothamBlack, TextSize = 18, Parent = card })
		UiKit.Label({ Position = UDim2.fromOffset(0, 68), Size = UDim2.new(1, 0, 0, 12), Text = string.upper(def.Role) .. "  ·  " .. string.upper(def.Resource.Name), TextSize = 10, TextColor3 = def.Color, Parent = card })
		UiKit.Label({
			Position = UDim2.fromOffset(10, 86),
			Size = UDim2.new(1, -20, 0, 62),
			Text = def.Description,
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextColor3 = Theme.Subtext,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = card,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(10, 152),
			Size = UDim2.new(1, -20, 0, 48),
			Text = def.Resource.Blurb,
			Font = Enum.Font.GothamBold,
			TextSize = 10,
			TextColor3 = def.Color:Lerp(Color3.new(1, 1, 1), 0.4),
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = card,
		})
		if def.Id == current then
			UiKit.Label({ Position = UDim2.fromOffset(0, 206), Size = UDim2.new(1, 0, 0, 14), Text = "CURRENT", TextSize = 10, TextColor3 = GOLD, Parent = card })
		end
		card.Activated:Connect(function()
			picked = def.Id
			OnlineUi.Sound("ui_click")
			redraw()
		end)
	end
	confirm = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -18),
		Size = UDim2.fromOffset(280, 46),
		Text = "",
		TextSize = 17,
		Parent = box,
	}, true, function()
		if confirm:GetAttribute("Enabled") ~= true or not picked then
			return
		end
		OnlineClient.Send("ChangeClass", picked)
		OnlineUi.Sound("ui_aspect")
		toast("Asking the shrine…", "Info")
		closeModal()
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -18),
		Size = UDim2.fromOffset(120, 46),
		Text = "CANCEL",
		TextSize = 16,
		Parent = box,
	}, false, closeModal)
	redraw()
end

local function refreshVessel()
	local class = Classes.Get(heroClass())
	if classLabel then
		classLabel.Text = if class then string.upper(class.DisplayName) else "NO CLASS"
		classLabel.TextColor3 = if class then class.Color else Theme.Subtext
		classBadge.BackgroundColor3 = if class then class.Color else Theme.PanelLight
		classGlyph.Text = if class then class.Glyph else "?"
		vesselRole.Text = if class then string.upper(string.format("%s  ·  %s", class.Role, class.Resource.Name)) else ""
		vesselRole.TextColor3 = if class then class.Color:Lerp(Color3.new(1, 1, 1), 0.35) else Theme.Subtext
		classBlurb.Text = if class then class.Resource.Blurb else "Pick a class at the shrine of Helios' Rest."
	end
	local id = vessel()
	local champion = id and ChampionDefinitions[id]
	for _, child in vesselMedallionHolder:GetChildren() do
		child:Destroy()
	end
	OnlineUi.Medallion(vesselMedallionHolder, 30, id, {})
	vesselName.Text = if champion then champion.DisplayName else "None"
	-- the class base body (Shared/Online/BaseBodies), once its meshes are imported
	local look = type(state) == "table" and state.Look
	local frame = if type(look) == "table" and look.Frame == "F" then "F" else "M"
	local baseId = class and BaseBodies.BodyId(class.Id, frame)
	local heroes = baseId and ReplicatedStorage:FindFirstChild("VfxMeshes")
	heroes = heroes and heroes:FindFirstChild("Heroes")
	if class and heroes and heroes:FindFirstChild(baseId) then
		vesselName.Text = `{class.DisplayName} · {BaseBodies.FrameNames[frame]}`
	end
end

----------------------------------------------------------------------------------------------------
-- Centre: the Codex
----------------------------------------------------------------------------------------------------

local pressing: { Id: string, Start: Vector2, Input: InputObject }? = nil
local dragging = false
local suppressClickUntil = 0
local lastCardClick = { Id = "", At = 0 }

local function pointerPosition(input: InputObject): Vector2
	local inset = GuiService:GetGuiInset()
	return Vector2.new(input.Position.X, input.Position.Y) + inset
end

local function endDrag()
	if ghost then
		ghost:Destroy()
		ghost = nil
	end
	dragging = false
	pressing = nil
end

local function startDrag(abilityId: string, position: Vector2)
	dragging = true
	local tile = newTile(gui, 64, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(position.X, position.Y),
		ZIndex = 100,
	})
	setAbilityTile(tile, abilityId)
	local stroke = UiKit.Stroke(GOLD, 2)
	stroke.Parent = tile.Frame
	tile.Frame.Rotation = -4
	ghost = tile.Frame
	selectedAbility = abilityId
	refreshAll()
end

local function moveDrag(position: Vector2)
	if ghost then
		ghost.Position = UDim2.fromOffset(position.X, position.Y)
	end
	local over = slotUnder(position)
	for slot, row in slotRows do
		if slot == over then
			row.Button.BackgroundColor3 = OnlineUi.CellOn
		elseif armedSlot ~= slot then
			row.Button.BackgroundColor3 = OnlineUi.CellOff
		end
	end
end

local function cardClicked(abilityId: string)
	if os.clock() < suppressClickUntil then
		return
	end
	local now = os.clock()
	local double = lastCardClick.Id == abilityId and now - lastCardClick.At < 0.4
	lastCardClick = { Id = abilityId, At = now }
	-- an armed slot takes the card at once (tap a slot, then a card)
	if armedSlot and canEquip(abilityId, armedSlot) and slotAbility(armedSlot) ~= abilityId then
		equip(abilityId, armedSlot)
		return
	end
	if double and AbilitiesUi.RankOf(abilityId) then
		local slot = bestSlot(abilityId)
		if slot then
			equip(abilityId, slot)
		else
			local _, reason = canEquip(abilityId, (GROUP_SLOTS[info(abilityId).Group] or { "Q" })[1])
			toast(reason or "No slot fits that now.", "Warn")
		end
		return
	end
	OnlineUi.Sound("ui_click")
	selectAbility(abilityId)
	if layoutPhone then
		setPhoneTab("Details")
	end
end

local function buildCard(abilityId: string, order: number)
	local i = info(abilityId)
	local definition = i.Definition
	local rank = AbilitiesUi.RankOf(abilityId)
	local owned = rank ~= nil
	local equippedIn = slotOf(abilityId)
	local champion = i.Champion and ChampionDefinitions[i.Champion]
	local selected = abilityId == selectedAbility
	local fitsArmed = armedSlot ~= nil and SLOT_GROUP[armedSlot] == i.Group
	local signatureBlocked = i.Signature and i.Champion ~= nil and patron() ~= i.Champion
	local favoured = i.Champion ~= nil and i.Champion == patron() -- ONLINE.md "Patrons": +damage / healing, -cooldown

	local card: TextButton = UiKit.Create("TextButton", {
		Name = abilityId,
		LayoutOrder = order,
		BackgroundColor3 = if selected then OnlineUi.CellOn else CELL,
		BackgroundTransparency = if owned then 0 else 0.25,
		AutoButtonColor = false,
		Text = "",
		Parent = grid,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(
		if selected then Color3.new(1, 1, 1) elseif equippedIn then GOLD elseif fitsArmed and owned then (GROUP_COLORS[i.Group] or GOLD) else Theme.PanelStroke,
		if selected then 2.5 elseif equippedIn then 2 else 1.5
	)
	stroke.Parent = card
	-- the origin champion's colour as a soft wash at the top
	local look = champion and champion.Appearance
	UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundColor3 = look and look.Trim or Theme.PanelLight,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		UiKit.Corner(10),
		UiKit.Create("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(0.45, 1) }),
	})
	local tile = newTile(card, 64, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromOffset(CARD.X / 2, 12) })
	setAbilityTile(tile, abilityId)
	if not owned then
		-- unlearned: dimmed, with a padlock
		UiKit.Create("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Color3.fromRGB(10, 8, 6),
			BackgroundTransparency = 0.45,
			ZIndex = 2,
			Parent = tile.Frame,
		}, { UiKit.Corner(9) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "🔒", TextSize = 24, ZIndex = 3, Parent = tile.Frame })
	end
	if i.Signature then
		local badge = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -6, 0, 6),
			Size = UDim2.fromOffset(20, 20),
			BackgroundColor3 = if signatureBlocked then Theme.PanelLight else GOLD,
			ZIndex = 4,
			Parent = card,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(OnlineUi.Ink, 1.5) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "★", TextSize = 12, TextColor3 = if signatureBlocked then GOLD else OnlineUi.Ink, ZIndex = 5, Parent = badge })
	end
	if offClass(abilityId) then
		-- another class's Skill: only the flex slot takes it
		local classDef = Classes.Get(abilityClass(abilityId))
		local flex = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -6, 0, if i.Signature then 30 else 6),
			Size = UDim2.fromOffset(38, 16),
			BackgroundColor3 = classDef and classDef.Color or Theme.PanelLight,
			ZIndex = 4,
			Parent = card,
		}, { UiKit.Corner(4), UiKit.Stroke(OnlineUi.Ink, 1) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "FLEX", TextSize = 9, TextColor3 = OnlineUi.Ink, ZIndex = 5, Parent = flex })
	end
	if equippedIn then
		local chip = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(6, 6),
			Size = UDim2.fromOffset(if #SLOT_KEYS[equippedIn] > 1 then 44 else 22, 16),
			BackgroundColor3 = GOLD,
			ZIndex = 4,
			Parent = card,
		}, { UiKit.Corner(4) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = SLOT_KEYS[equippedIn], TextSize = 10, TextColor3 = OnlineUi.Ink, ZIndex = 5, Parent = chip })
	end
	UiKit.Label({
		Position = UDim2.fromOffset(6, 82),
		Size = UDim2.new(1, -12, 0, 18),
		Text = definition.DisplayName,
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = if owned then Theme.Text else Theme.Subtext,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(6, 100),
		Size = UDim2.new(1, -12, 0, 13),
		-- the origin as a god's gift; ★ when it is the hero's patron (Favoured)
		Text = if favoured then string.upper("★ Favoured · " .. (champion and champion.DisplayName or "")) elseif champion then string.upper("Gift of " .. champion.DisplayName) else "WILD",
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = if favoured then GOLD elseif look then look.Accent else Theme.Subtext,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = card,
	})
	if owned then
		local pipRow = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(CARD.X / 2, 128),
			Size = UDim2.fromOffset(maxRank() * 10 - 4, 6),
			BackgroundTransparency = 1,
			Parent = card,
		})
		pips(pipRow, rank, 6, 4)
		UiKit.Label({
			Position = UDim2.fromOffset(0, 142),
			Size = UDim2.new(1, 0, 0, 14),
			Text = if signatureBlocked then string.upper(string.format("needs %s patron", champion and champion.DisplayName or "its")) else string.format("RANK %d", rank :: number),
			Font = Enum.Font.GothamBold,
			TextSize = 10,
			TextColor3 = if signatureBlocked then Theme.Warning else Theme.Subtext,
			Parent = card,
		})
	else
		local how = {}
		for _, kind in i.Unlock do
			table.insert(how, UNLOCK_SHORT[kind] or string.upper(kind))
		end
		if #how == 0 and i.BuyCost then
			table.insert(how, "ORACLE")
		end
		UiKit.Label({
			Position = UDim2.fromOffset(6, 124),
			Size = UDim2.new(1, -12, 0, 30),
			Text = if #how > 0 then table.concat(how, " · ") else "UNDISCOVERED",
			Font = Enum.Font.GothamBold,
			TextSize = 10,
			TextColor3 = Theme.Warning,
			TextWrapped = true,
			Parent = card,
		})
	end
	card.MouseEnter:Connect(function()
		if abilityId ~= selectedAbility then
			stroke.Color = OnlineUi.GoldDeep
		end
	end)
	card.MouseLeave:Connect(function()
		if abilityId ~= selectedAbility then
			stroke.Color = if equippedIn then GOLD elseif fitsArmed and owned then (GROUP_COLORS[i.Group] or GOLD) else Theme.PanelStroke
		end
	end)
	card.InputBegan:Connect(function(input)
		if (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) and owned then
			pressing = { Id = abilityId, Start = pointerPosition(input), Input = input }
		end
	end)
	card.Activated:Connect(function()
		cardClicked(abilityId)
	end)
end

-- In the hero's class pool (or classless), or another class's Skill (the flex slot) on the Skill tab.
local function inPool(abilityId: string): boolean
	if not offClass(abilityId) then
		return true
	end
	-- another class's class-only ability never fits the flex slot: not listed
	local entry = codexEntry(abilityId)
	return info(abilityId).Group == "Skill" and not (type(entry) == "table" and entry.ClassOnly == true)
end

local function visibleAbilities(): { string }
	local list = {}
	for _, abilityId in abilityList() do
		local i = info(abilityId)
		if i.Group == tab
			and inPool(abilityId)
			and (not ownedOnly or AbilitiesUi.RankOf(abilityId) ~= nil)
			and (vesselFilter == nil or i.Champion == vesselFilter)
		then
			table.insert(list, abilityId)
		end
	end
	-- your class first, then learned first, then by origin
	table.sort(list, function(a, b)
		local fa, fb = offClass(a), offClass(b)
		if fa ~= fb then
			return fb
		end
		local oa, ob = AbilitiesUi.RankOf(a) ~= nil, AbilitiesUi.RankOf(b) ~= nil
		if oa ~= ob then
			return oa
		end
		return (table.find(abilityList(), a) or 0) < (table.find(abilityList(), b) or 0)
	end)
	return list
end

local function refreshCodex()
	for _, child in grid:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for group, entry in tabButtons do
		local on = group == tab
		entry.Button.BackgroundColor3 = if on then OnlineUi.CellOn else OnlineUi.CellOff
		entry.Button.TextColor3 = if on then Theme.Text else Theme.Subtext
		entry.Bar.Visible = on
	end
	OnlineUi.SetEnabled(ownedButton, ownedOnly)
	OnlineUi.SetEnabled(allButton, not ownedOnly)
	local filterChampion = vesselFilter and ChampionDefinitions[vesselFilter]
	vesselFilterButton.Text = string.format("ORIGIN: %s  ▼", string.upper(filterChampion and filterChampion.DisplayName or "ALL"))

	local list = visibleAbilities()
	local owned, total = 0, 0
	for _, abilityId in abilityList() do
		if info(abilityId).Group == tab and inPool(abilityId) then
			total += 1
			if AbilitiesUi.RankOf(abilityId) then
				owned += 1
			end
		end
	end
	countLabel.Text = string.format("%d / %d learned", owned, total)
	for index, abilityId in list do
		buildCard(abilityId, index)
	end
	local rows = math.ceil(#list / 4)
	grid.CanvasSize = UDim2.fromOffset(0, math.max(rows * (CARD.Y + CARD_GAP), 0) + 4)
	if #list == 0 then
		UiKit.Label({
			Size = UDim2.new(1, 0, 0, 60),
			Text = if ownedOnly then "Nothing learned in this group yet. Echoes drop from elites and bosses; the Oracle sells the rest." else "No abilities here.",
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			TextWrapped = true,
			Parent = grid,
		})
	end
end

local function openOriginFilter()
	local columns = 4
	local rows = math.ceil((#PLAYABLE + 1) / columns)
	local box = openModal("FILTER BY ORIGIN", Vector2.new(columns * 150 + (columns - 1) * 8 + 40, rows * 44 + 90))
	local list = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 60),
		Size = UDim2.new(1, -40, 1, -70),
		BackgroundTransparency = 1,
		Parent = box,
	}, {
		UiKit.Create("UIGridLayout", { CellSize = UDim2.fromOffset(150, 36), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	local function chip(order: number, championId: string?)
		local champion = championId and ChampionDefinitions[championId]
		local on = vesselFilter == championId
		local button: TextButton = UiKit.Create("TextButton", {
			LayoutOrder = order,
			BackgroundColor3 = if on then OnlineUi.CellOn else OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = "",
			Parent = list,
		}, { UiKit.Corner(8), UiKit.Stroke(if on then GOLD else Theme.PanelStroke, 1.5) })
		if champion then
			OnlineUi.Medallion(button, 26, championId, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 6, 0.5, 0) })
		end
		UiKit.Label({
			Position = UDim2.fromOffset(if champion then 38 else 12, 0),
			Size = UDim2.new(1, -44, 1, 0),
			Text = if champion then champion.DisplayName else "All origins",
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = button,
		})
		button.Activated:Connect(function()
			vesselFilter = championId
			OnlineUi.Sound("ui_click")
			closeModal()
			refreshAll()
		end)
	end
	chip(0, nil)
	for index, champion in PLAYABLE do
		chip(index, champion.Id)
	end
end

----------------------------------------------------------------------------------------------------
-- Right: details
----------------------------------------------------------------------------------------------------

local function openRunePicker(abilityId: string, index: number)
	local definition = AbilityDefinitions[abilityId]
	local current = socketed(abilityId, index)
	local owned = ownedRunes()
	local entries = {}
	for runeId, count in owned do
		if runeFits(runeId, abilityId) then
			table.insert(entries, { Id = runeId, Count = count, Signature = runeTarget(runeId) == abilityId })
		end
	end
	table.sort(entries, function(a, b)
		if a.Signature ~= b.Signature then
			return a.Signature
		end
		return runeName(a.Id) < runeName(b.Id)
	end)
	local box = openModal("SOCKET A RUNE", Vector2.new(480, 470))
	UiKit.Label({
		Position = UDim2.fromOffset(20, 50),
		Size = UDim2.new(1, -40, 0, 16),
		Text = string.format("%s  ·  socket %d", definition and definition.DisplayName or abilityId, index),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = box,
	})
	local scroller = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(20, 76),
		Size = UDim2.new(1, -28, 1, -76 - 70),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		Parent = box,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }),
	})
	if #entries == 0 then
		UiKit.Label({
			Size = UDim2.new(1, -8, 0, 60),
			Text = "No runes that fit this ability yet. Runes drop from mobs, elites and bosses; signature runes only fit their own ability.",
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			TextWrapped = true,
			Parent = scroller,
		})
	end
	for order, entry in entries do
		local row: TextButton = UiKit.Create("TextButton", {
			LayoutOrder = order,
			Size = UDim2.new(1, -8, 0, 64),
			BackgroundColor3 = if entry.Id == current then OnlineUi.CellOn else OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = "",
			Parent = scroller,
		}, { UiKit.Corner(8), UiKit.Stroke(if entry.Signature then GOLD else Theme.PanelStroke, 1.5) })
		local tile = newTile(row, 46, { Position = UDim2.fromOffset(9, 9), BackgroundColor3 = runeColor(entry.Id) })
		if not setPicture(tile.Picture, "Rune", entry.Id) then
			tile.Glyph.Text = runeGlyph(entry.Id)
		end
		UiKit.Label({
			Position = UDim2.fromOffset(66, 8),
			Size = UDim2.new(1, -130, 0, 18),
			Text = runeName(entry.Id) .. (if entry.Signature then "  ★" else ""),
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			TextColor3 = if entry.Signature then GOLD else Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(66, 27),
			Size = UDim2.new(1, -130, 0, 32),
			Text = runeText(entry.Id),
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextColor3 = Theme.Subtext,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = row,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(50, 20),
			Text = "×" .. entry.Count,
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
		row.Activated:Connect(function()
			OnlineClient.Send("Socket", abilityId, index, entry.Id)
			OnlineUi.Sound("ui_aspect")
			closeModal()
		end)
	end
	if current then
		OnlineUi.Button({
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 20, 1, -18),
			Size = UDim2.fromOffset(170, 42),
			Text = "REMOVE RUNE",
			TextSize = 14,
			Parent = box,
		}, false, function()
			OnlineClient.Send("Socket", abilityId, index, nil)
			OnlineUi.Sound("ui_click")
			closeModal()
		end)
	end
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -18),
		Size = UDim2.fromOffset(120, 42),
		Text = "CLOSE",
		TextSize = 14,
		Parent = box,
	}, false, closeModal)
end

local function heading(text: string, order: number)
	local label = UiKit.Label({
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 18),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = details,
	})
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 1, -5),
		Size = UDim2.new(1, -(#text * 8 + 12), 0, 1),
		BackgroundColor3 = OnlineUi.GoldDeep,
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
		Parent = label,
	})
	return label
end

local function paragraph(text: string, order: number, props: { [string]: any }?): TextLabel
	local p = props or {}
	p.LayoutOrder = order
	p.Size = UDim2.new(1, 0, 0, 0)
	p.AutomaticSize = Enum.AutomaticSize.Y
	p.Text = text
	p.Font = p.Font or Enum.Font.Gotham
	p.TextSize = p.TextSize or 13
	p.TextColor3 = p.TextColor3 or Theme.Subtext
	p.TextWrapped = true
	p.TextXAlignment = Enum.TextXAlignment.Left
	p.TextYAlignment = Enum.TextYAlignment.Top
	p.Parent = p.Parent or details
	return UiKit.Label(p)
end

local function refreshDetails()
	for _, child in details:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local abilityId = selectedAbility
	local definition = abilityId and AbilityDefinitions[abilityId]
	if not abilityId or not definition then
		paragraph("Select an ability in the Codex or a slot to see what it does.\n\nDrag a card onto a slot to equip it, or tap a slot and then a card.", 1, {
			Font = Enum.Font.GothamMedium,
			TextSize = 14,
		})
		return
	end
	local i = info(abilityId)
	local rank = AbilitiesUi.RankOf(abilityId)
	local owned = rank ~= nil
	local champion = i.Champion and ChampionDefinitions[i.Champion]
	local equippedIn = slotOf(abilityId)

	-- header: big icon, name, group · origin, badges
	local header = UiKit.Create("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 96),
		BackgroundTransparency = 1,
		Parent = details,
	})
	local tile = newTile(header, 88, { Position = UDim2.fromOffset(0, 4) })
	setAbilityTile(tile, abilityId)
	local tileStroke = UiKit.Stroke(if owned then GOLD else Theme.PanelStroke, 2)
	tileStroke.Parent = tile.Frame
	UiKit.Label({
		Position = UDim2.fromOffset(102, 6),
		Size = UDim2.new(1, -102, 0, 44),
		Text = definition.DisplayName,
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = Color3.fromRGB(255, 240, 210),
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = header,
	})
	local originLabel = UiKit.Label({
		Position = UDim2.fromOffset(102, 52),
		Size = UDim2.new(1, -110, 0, 14),
		Text = string.format(
			'<font color="%s">%s</font>  ·  <font color="%s">%s</font>',
			OnlineUi.Hex(GROUP_COLORS[i.Group] or GOLD),
			string.upper(i.Group),
			OnlineUi.Hex(if i.Champion ~= nil and i.Champion == patron() then GOLD elseif champion and champion.Appearance then champion.Appearance.Accent else Theme.Subtext),
			if i.Champion ~= nil and i.Champion == patron() then string.upper("★ Favoured · gift of " .. champion.DisplayName)
				elseif champion then string.upper("Gift of " .. champion.DisplayName)
				else "WILD"
		),
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextScaled = true, -- "PRIMARY · ★ FAVOURED · GIFT OF KHEPRI" must fit the header's width
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = header,
	})
	UiKit.Create("UITextSizeConstraint", { MaxTextSize = 11, MinTextSize = 8, Parent = originLabel })
	local badges = {}
	if equippedIn then
		table.insert(badges, { Text = "EQUIPPED · " .. SLOT_KEYS[equippedIn], Color = GOLD })
	end
	if i.Signature then
		table.insert(badges, { Text = "★ SIGNATURE", Color = Color3.fromRGB(255, 220, 140) })
	end
	if i.Tier ~= nil then
		table.insert(badges, { Text = "TIER " .. tostring(i.Tier), Color = Theme.Subtext })
	end
	local x = 102
	for _, badge in badges do
		local width = #badge.Text * 7 + 14
		local pill = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(x, 72),
			Size = UDim2.fromOffset(width, 18),
			BackgroundColor3 = Color3.fromRGB(20, 16, 13),
			Parent = header,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(badge.Color, 1) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = badge.Text, TextSize = 9, TextColor3 = badge.Color, Parent = pill })
		x += width + 6
	end

	local order = 2
	local function nextOrder(): number
		order += 1
		return order
	end

	-- not learned: how to get it
	if not owned then
		local how = {}
		for _, kind in i.Unlock do
			table.insert(how, "•  " .. (UNLOCK_TEXT[kind] or OnlineUi.Prettify(kind)) .. (if kind == "Quest" and i.UnlockNote then ": " .. i.UnlockNote else ""))
		end
		if #how == 0 then
			table.insert(how, if i.BuyCost then "•  " .. UNLOCK_TEXT.Oracle else "•  Not discovered yet: keep exploring.")
		end
		local box = UiKit.Create("Frame", {
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Color3.fromRGB(40, 30, 14),
			BackgroundTransparency = 0.3,
			Parent = details,
		}, { UiKit.Corner(8), UiKit.Stroke(Theme.Warning, 1), UiKit.Padding(10) })
		UiKit.Label({
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Text = "🔒  NOT LEARNED\n" .. table.concat(how, "\n"),
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Warning,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = box,
		})
	end
	if i.Signature and champion then
		paragraph(
			string.format("★ Signature: usable only with %s as your patron god.%s", champion.DisplayName, if patron() ~= i.Champion then " Pledge to them (PATRON, bottom left) to wield it." else ""),
			nextOrder(),
			{ TextColor3 = Color3.fromRGB(255, 220, 140), Font = Enum.Font.GothamMedium, TextSize = 12 }
		)
	end

	paragraph(tostring(definition.Description or ""), nextOrder(), { TextColor3 = Theme.Text, TextSize = 13 })
	if i.Synergy and #i.Synergy > 0 then
		local names = {}
		for _, id in i.Synergy do
			local other = AbilityDefinitions[id]
			table.insert(names, other and other.DisplayName or tostring(id))
		end
		paragraph("Pairs with: " .. table.concat(names, ", "), nextOrder(), { TextColor3 = Color3.fromRGB(150, 210, 255), Font = Enum.Font.GothamMedium, TextSize = 12 })
	end

	heading(if rank and rank > 1 then string.format("NUMBERS  ·  RANK %d", rank) else "NUMBERS", nextOrder())
	paragraph(table.concat(statLines(definition, rank or 1), "\n"), nextOrder(), { RichText = true, Font = Enum.Font.GothamMedium, TextSize = 13, LineHeight = 1.2 })

	if i.Lore then
		paragraph("“" .. i.Lore .. "”", nextOrder(), { Font = Enum.Font.Garamond, TextSize = 16, TextColor3 = Color3.fromRGB(214, 200, 170) })
	end

	-- rank
	if owned then
		local top = maxRank()
		heading(string.format("RANK %d / %d", rank :: number, top), nextOrder())
		local rankBox = UiKit.Create("Frame", {
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, 84),
			BackgroundTransparency = 1,
			Parent = details,
		})
		local pipRow = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(4, 6),
			Size = UDim2.fromOffset(top * 20, 12),
			BackgroundTransparency = 1,
			Parent = rankBox,
		})
		pips(pipRow, rank, 12, 8)
		local nextRank = (rank :: number) + 1
		local cost = if (rank :: number) < top then rankUpCost(abilityId, rank :: number) else nil
		UiKit.Label({
			Position = UDim2.fromOffset(0, 26),
			Size = UDim2.new(1, 0, 0, 14),
			Text = if (rank :: number) >= top then "Mastered."
				else string.format(
					"Next rank: +%s%% damage and healing, -%s%% cooldown",
					num((rankDamage(nextRank) - rankDamage(rank :: number)) * 100),
					num((rankCooldown(rank :: number) - rankCooldown(nextRank)) * 100)
				),
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = rankBox,
		})
		if (rank :: number) < top then
			local button = OnlineUi.Button({
				Position = UDim2.fromOffset(0, 46),
				Size = UDim2.new(1, 0, 0, 36),
				Text = "",
				RichText = true,
				TextSize = 14,
				Parent = rankBox,
			}, true, function()
				OnlineClient.Send("RankUp", abilityId)
				OnlineUi.Sound("ui_purchase")
			end)
			button.Text = string.format("RANK UP  →  %d%s", nextRank, if cost then "    " .. costRich(cost) else "")
			if cost and not affordable(cost) then
				button.BackgroundColor3 = Theme.PanelLight
				button.TextColor3 = Theme.Subtext
			end
		end

		-- runes
		heading("RUNE SOCKETS", nextOrder())
		local count = socketCount(rank :: number)
		local runeBox = UiKit.Create("Frame", {
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, 2 * 62 + 6),
			BackgroundTransparency = 1,
			Parent = details,
		})
		for index = 1, 2 do
			local runeId = socketed(abilityId, index)
			local available = index <= count
			local socket: TextButton = UiKit.Create("TextButton", {
				Position = UDim2.fromOffset(0, (index - 1) * 66),
				Size = UDim2.new(1, 0, 0, 60),
				BackgroundColor3 = OnlineUi.CellOff,
				BackgroundTransparency = if available then 0 else 0.5,
				AutoButtonColor = false,
				Text = "",
				Parent = runeBox,
			}, { UiKit.Corner(8) })
			local socketStroke = UiKit.Stroke(if runeId then runeColor(runeId) elseif available then OnlineUi.GoldDeep else Theme.PanelStroke, 1.5)
			socketStroke.Parent = socket
			local ring = UiKit.Create("Frame", {
				Position = UDim2.fromOffset(8, 8),
				Size = UDim2.fromOffset(44, 44),
				BackgroundColor3 = if runeId then runeColor(runeId) else Color3.fromRGB(10, 9, 16),
				Parent = socket,
			}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(if available then OnlineUi.GoldDeep else Theme.PanelStroke, 2) })
			local picture = UiKit.Create("ImageLabel", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Visible = false,
				Parent = ring,
			}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			local glyph = UiKit.Label({
				Size = UDim2.fromScale(1, 1),
				Text = if runeId then runeGlyph(runeId) elseif available then "+" else "🔒",
				Font = Enum.Font.GothamBlack,
				TextSize = if runeId then 20 else 22,
				TextColor3 = if runeId then OnlineUi.Ink else Theme.Subtext,
				Parent = ring,
			})
			if runeId and setPicture(picture, "Rune", runeId) then
				glyph.Text = ""
			end
			UiKit.Label({
				Position = UDim2.fromOffset(62, 9),
				Size = UDim2.new(1, -70, 0, 18),
				Text = if runeId then runeName(runeId) elseif available then "Empty socket" else "Second socket",
				Font = Enum.Font.GothamBlack,
				TextSize = 13,
				TextColor3 = if runeId then Theme.Text else Theme.Subtext,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = socket,
			})
			UiKit.Label({
				Position = UDim2.fromOffset(62, 28),
				Size = UDim2.new(1, -70, 0, 28),
				Text = if runeId then runeText(runeId) elseif available then "Click to socket a rune." else "Opens at rank 5.",
				Font = Enum.Font.Gotham,
				TextSize = 11,
				TextColor3 = Theme.Subtext,
				TextWrapped = true,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				Parent = socket,
			})
			socket.Activated:Connect(function()
				if available then
					OnlineUi.Sound("ui_click")
					openRunePicker(abilityId, index)
				else
					toast("The second rune socket opens at rank 5.", "Warn")
				end
			end)
		end
	end

	-- actions
	heading("ACTIONS", nextOrder())
	local actions = UiKit.Create("Frame", {
		LayoutOrder = nextOrder(),
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = details,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }),
	})
	if owned then
		for index, slot in GROUP_SLOTS[i.Group] or {} do
			local ok, reason = canEquip(abilityId, slot)
			local here = slotAbility(slot) == abilityId
			local current = slotAbility(slot)
			local currentDef = current and AbilityDefinitions[current]
			local button = OnlineUi.Button({
				LayoutOrder = index,
				Size = UDim2.new(1, 0, 0, 40),
				Text = if here then string.format("IN %s", SLOT_KEYS[slot])
					elseif currentDef then string.format("EQUIP · %s  (replaces %s)", SLOT_KEYS[slot], currentDef.DisplayName)
					else string.format("EQUIP · %s", SLOT_KEYS[slot]),
				TextSize = 13,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = actions,
			}, ok and not here, function()
				if here then
					return
				end
				if ok then
					equip(abilityId, slot)
				else
					toast(reason or "You can't equip that there.", "Warn")
				end
			end)
			if not ok and not here then
				button.TextColor3 = Theme.Subtext
			end
		end
		if equippedIn then
			OnlineUi.Button({
				LayoutOrder = 10,
				Size = UDim2.new(1, 0, 0, 34),
				Text = "UNEQUIP",
				TextSize = 13,
				Parent = actions,
			}, false, function()
				clearSlot(equippedIn :: string)
			end)
		end
	else
		local buyable = i.BuyCost ~= nil or table.find(i.Unlock, "Oracle") ~= nil
		if buyable then
			local button = OnlineUi.Button({
				LayoutOrder = 1,
				Size = UDim2.new(1, 0, 0, 44),
				Text = "",
				RichText = true,
				TextSize = 15,
				Parent = actions,
			}, true, function()
				OnlineClient.Send("BuyAbility", abilityId)
				OnlineUi.Sound("ui_purchase")
			end)
			button.Text = string.format("BUY FROM THE ORACLE%s", if i.BuyCost then "    " .. costRich(i.BuyCost) else "")
			if i.BuyCost and not affordable(i.BuyCost) then
				button.BackgroundColor3 = Theme.PanelLight
				button.TextColor3 = Theme.Subtext
			end
		else
			paragraph("Learn it first: its Echo teaches it to you.", 2, { Parent = actions })
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Refresh
----------------------------------------------------------------------------------------------------

refreshAll = function()
	if not gui then
		return
	end
	infoCache = {}
	local essence = AbilitiesUi.Essence()
	essenceLabel.Text = if essence then OnlineUi.Commas(essence) else "—"
	goldLabel.Text = OnlineUi.Commas(gold())
	levelLabel.Text = string.format("LEVEL %d", heroLevel())
	if not open then
		return
	end
	refreshSlots()
	refreshVessel()
	refreshCodex()
	refreshDetails()
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function currencyChip(parent: Instance, position: UDim2, kind: string, color: Color3, glyph: string): TextLabel
	local chip = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = position,
		Size = UDim2.fromOffset(130, 32),
		BackgroundColor3 = Color3.fromRGB(12, 11, 20),
		Parent = parent,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(color, 1) })
	local holder = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(24, 24),
		BackgroundColor3 = color,
		Parent = chip,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local picture = UiKit.Create("ImageLabel", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, Parent = holder })
	local glyphLabel = UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = glyph, TextSize = 14, TextColor3 = OnlineUi.Ink, Parent = holder })
	if setPicture(picture, "Currency", kind) then
		glyphLabel.Text = ""
		holder.BackgroundTransparency = 1
	end
	return UiKit.Label({
		Position = UDim2.fromOffset(34, 0),
		Size = UDim2.new(1, -44, 1, 0),
		Text = "0",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = color,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = chip,
	})
end

local function build()
	gui = OnlineUi.Gui("OnlineAbilities", 35) -- over the inventory (34), under the game menu (40)
	gui.Enabled = false
	root = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(4, 3, 10),
		BackgroundTransparency = 0.35,
		Active = true,
		Parent = gui,
	})
	window = OnlineUi.Window({
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		Parent = root,
	})
	UiKit.AutoScale(window, 820, nil, 1) -- a phone draws the (phone-sized) window near full size

	-- header
	OnlineUi.Title(window, "ABILITIES", UDim2.fromOffset(LEFT_X, 16))
	phoneRefs.Subtitle = UiKit.Label({
		Position = UDim2.fromOffset(LEFT_X + 150, 22),
		Size = UDim2.fromOffset(520, 18),
		Text = "Equip, rank and socket what your hero has learned.",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	levelLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -340, 0, 18),
		Size = UDim2.fromOffset(110, 32),
		Text = "LEVEL 1",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = window,
	})
	goldLabel = currencyChip(window, UDim2.new(1, -196, 0, 18), "Gold", GOLD, "●")
	essenceLabel = currencyChip(window, UDim2.new(1, -56, 0, 18), "Essence", ESSENCE, "◇")
	OnlineUi.CloseButton(window, function()
		AbilitiesUi.Close()
	end)
	phoneRefs.Rule = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(LEFT_X, 66),
		Size = UDim2.new(1, -LEFT_X * 2, 0, 1),
		BackgroundColor3 = OnlineUi.GoldDeep,
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		Parent = window,
	})

	-- the three columns live in panes (clipped to their column on desktop; one at a time on a phone)
	local function pane(name: string, x: number, w: number): (ScrollingFrame, Frame)
		local frame: ScrollingFrame = UiKit.Create("ScrollingFrame", {
			Name = name,
			Position = UDim2.fromOffset(x, 0),
			Size = UDim2.fromOffset(w, H),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 0,
			ScrollBarImageColor3 = OnlineUi.GoldDeep,
			ScrollingEnabled = false,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			CanvasSize = UDim2.fromOffset(0, 0),
			Parent = window,
		})
		local inner = UiKit.Create("Frame", {
			Name = "Inner",
			Position = UDim2.fromOffset(-x, 0),
			Size = UDim2.fromOffset(W, H),
			BackgroundTransparency = 1,
			Parent = frame,
		})
		panes[name] = { Frame = frame, Inner = inner, X = x, W = w }
		return frame, inner
	end
	local _, leftInner = pane("Loadout", LEFT_X, LEFT_W)
	local _, midInner = pane("Codex", MID_X, MID_W)
	local _, rightInner = pane("Details", RIGHT_X, RIGHT_W)

	-- left: slots and Vessel
	phoneRefs.LoadoutLabel = UiKit.Label({
		Position = UDim2.fromOffset(LEFT_X, TOP - 2),
		Size = UDim2.fromOffset(LEFT_W, 16),
		Text = "LOADOUT",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = leftInner,
	})
	local slotColumn = UiKit.Create("Frame", {
		Name = "Slots",
		Position = UDim2.fromOffset(LEFT_X, TOP + 20),
		Size = UDim2.fromOffset(LEFT_W, 6 * (ROW_H + ROW_GAP)),
		BackgroundTransparency = 1,
		Parent = leftInner,
	})
	for index, slot in SLOT_ORDER do
		buildSlotRow(slotColumn, slot, index)
	end
	phoneRefs.Slots = slotColumn
	local vesselY = TOP + 20 + 6 * (ROW_H + ROW_GAP) + 4
	local vesselPanel = UiKit.Create("Frame", {
		Name = "ClassPanel",
		Position = UDim2.fromOffset(LEFT_X, vesselY),
		Size = UDim2.fromOffset(LEFT_W, H - vesselY - 20),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		Parent = leftInner,
	}, { UiKit.Corner(10), UiKit.Stroke(OnlineUi.GoldDeep, 1.5) })
	phoneRefs.ClassPanel = vesselPanel
	-- the class (the character): badge, name, role and resource, its blurb, CHANGE CLASS
	classBadge = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.fromOffset(52, 52),
		BackgroundColor3 = Theme.PanelLight,
		Parent = vesselPanel,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(OnlineUi.Ink, 2) })
	classGlyph = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		TextSize = 26,
		TextColor3 = OnlineUi.Ink,
		Parent = classBadge,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(74, 12),
		Size = UDim2.fromOffset(100, 12),
		Text = "CLASS",
		Font = Enum.Font.GothamBlack,
		TextSize = 10,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = vesselPanel,
	})
	classLabel = UiKit.Label({
		Position = UDim2.fromOffset(74, 24),
		Size = UDim2.new(1, -74 - 104, 0, 22),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 19,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = vesselPanel,
	})
	vesselRole = UiKit.Label({
		Position = UDim2.fromOffset(74, 48),
		Size = UDim2.new(1, -86, 0, 12),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = vesselPanel,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 14),
		Size = UDim2.fromOffset(96, 28),
		Text = "CHANGE CLASS",
		TextSize = 10,
		Parent = vesselPanel,
	}, true, function()
		OnlineUi.Sound("ui_click")
		openClassPicker()
	end)
	-- the class's talent trees (TalentsUi, ONLINE.md "Talents and specializations")
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 45),
		Size = UDim2.fromOffset(96, 20),
		Text = "TALENTS",
		TextSize = 10,
		Parent = vesselPanel,
	}, false, function()
		OnlineUi.Sound("ui_click")
		local module = script.Parent:FindFirstChild("TalentsUi")
		local ok, talentsUi = false, nil
		if module then
			ok, talentsUi = pcall(require, module)
		end
		if ok and type(talentsUi) == "table" and type(talentsUi.Toggle) == "function" then
			talentsUi.Toggle(true)
		end
	end)
	classBlurb = UiKit.Label({
		Position = UDim2.fromOffset(12, 68),
		Size = UDim2.new(1, -24, 0, 28),
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 10,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = vesselPanel,
	})
	-- the patron god (ONLINE.md "Patrons"; PatronUi's row) in the resource blurb's place (the class bar explains it)
	local patronUi = sibling("PatronUi")
	if patronUi and type(patronUi.BuildRow) == "function" then
		local ok = pcall(patronUi.BuildRow, vesselPanel, UDim2.fromOffset(12, 69), LEFT_W - 24)
		if ok then
			classBlurb.Visible = false
		end
	end
	-- the appearance (cosmetic body): a small row with its portrait and the APPEARANCE picker
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(12, 100),
		Size = UDim2.new(1, -24, 0, 1),
		BackgroundColor3 = Theme.PanelStroke,
		BorderSizePixel = 0,
		Parent = vesselPanel,
	})
	vesselMedallionHolder = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(12, 106),
		Size = UDim2.fromOffset(30, 30),
		BackgroundTransparency = 1,
		Parent = vesselPanel,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(50, 107),
		Size = UDim2.new(1, -50 - 120, 0, 11),
		Text = "APPEARANCE · COSMETIC",
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = vesselPanel,
	})
	vesselName = UiKit.Label({
		Position = UDim2.fromOffset(50, 119),
		Size = UDim2.new(1, -50 - 120, 0, 16),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = vesselPanel,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -12, 1, -8),
		Size = UDim2.fromOffset(108, 28),
		Text = "APPEARANCE",
		TextSize = 11,
		Parent = vesselPanel,
	}, false, function()
		OnlineUi.Sound("ui_click")
		openVesselPicker()
	end)

	-- centre: tabs, filters, the Codex grid
	phoneRefs.CodexLabel = UiKit.Label({
		Position = UDim2.fromOffset(MID_X, TOP - 2),
		Size = UDim2.fromOffset(200, 16),
		Text = "THE CODEX",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = midInner,
	})
	countLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(MID_X + MID_W, TOP - 2),
		Size = UDim2.fromOffset(200, 16),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = midInner,
	})
	local tabWidth = math.floor((MID_W - 4 * 6) / 5)
	for index, group in GROUPS do
		local button: TextButton = UiKit.Create("TextButton", {
			Position = UDim2.fromOffset(MID_X + (index - 1) * (tabWidth + 6), TOP + 20),
			Size = UDim2.fromOffset(tabWidth, 34),
			BackgroundColor3 = OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = string.upper(group),
			Font = Enum.Font.GothamBlack,
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			Parent = midInner,
		}, { UiKit.Corner(8), UiKit.Stroke(Theme.PanelStroke, 1) })
		local bar = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -3),
			Size = UDim2.new(0.6, 0, 0, 3),
			BackgroundColor3 = GROUP_COLORS[group] or GOLD,
			BorderSizePixel = 0,
			Visible = false,
			Parent = button,
		}, { UiKit.Corner(2) })
		button.Activated:Connect(function()
			if tab ~= group then
				tab = group
				OnlineUi.Sound("ui_click")
				refreshAll()
			end
		end)
		tabButtons[group] = { Button = button, Bar = bar }
	end
	local filterY = TOP + 62
	ownedButton = OnlineUi.Button({
		Position = UDim2.fromOffset(MID_X, filterY),
		Size = UDim2.fromOffset(92, 28),
		Text = "LEARNED",
		TextSize = 12,
		Parent = midInner,
	}, false, function()
		ownedOnly = true
		refreshAll()
	end)
	allButton = OnlineUi.Button({
		Position = UDim2.fromOffset(MID_X + 98, filterY),
		Size = UDim2.fromOffset(62, 28),
		Text = "ALL",
		TextSize = 12,
		Parent = midInner,
	}, false, function()
		ownedOnly = false
		refreshAll()
	end)
	vesselFilterButton = OnlineUi.Button({
		Position = UDim2.fromOffset(MID_X + 172, filterY),
		Size = UDim2.fromOffset(200, 28),
		Text = "ORIGIN: ALL  ▼",
		TextSize = 12,
		Parent = midInner,
	}, false, function()
		OnlineUi.Sound("ui_click")
		openOriginFilter()
	end)
	phoneRefs.Legend = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(MID_X + MID_W, filterY),
		Size = UDim2.fromOffset(196, 28),
		Text = "★ signature  ·  🔒 not learned",
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = midInner,
	})
	local gridY = filterY + 38
	grid = UiKit.Create("ScrollingFrame", {
		Name = "Codex",
		Position = UDim2.fromOffset(MID_X, gridY),
		Size = UDim2.fromOffset(MID_W, H - gridY - 46),
		CanvasSize = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Parent = midInner,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CARD.X, CARD.Y),
			CellPadding = UDim2.fromOffset(CARD_GAP, CARD_GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	phoneRefs.Hint = UiKit.Label({
		Position = UDim2.fromOffset(MID_X, H - 38),
		Size = UDim2.fromOffset(MID_W, 18),
		Text = "Drag a card onto a slot  ·  or tap a slot, then a card  ·  double-click equips  ·  right-click a slot to clear it",
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = midInner,
	})

	-- right: details
	local detailPanel = UiKit.Create("Frame", {
		Name = "DetailPanel",
		Position = UDim2.fromOffset(RIGHT_X, TOP),
		Size = UDim2.fromOffset(RIGHT_W, H - TOP - 20),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.1,
		Parent = rightInner,
	}, { UiKit.Corner(10), UiKit.Stroke(OnlineUi.GoldDeep, 1.5) })
	phoneRefs.DetailPanel = detailPanel
	details = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.new(1, -20, 1, -28),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Parent = detailPanel,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 10) }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 8) }),
	})

	-- toast
	toastFrame = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.fromOffset(560, 38),
		BackgroundColor3 = Color3.fromRGB(12, 11, 20),
		Visible = false,
		ZIndex = 40,
		Parent = window,
	}, { UiKit.Corner(10), UiKit.Stroke(GOLD, 1.5) })
	toastLabel = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextWrapped = true,
		ZIndex = 41,
		Parent = toastFrame,
	})

	-- modal
	modal = UiKit.Create("TextButton", {
		Name = "Modal",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		ZIndex = 30,
		Parent = window,
	}, { UiKit.Corner(12) })
	modalBox = OnlineUi.Window({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(480, 400),
		BackgroundTransparency = 0.02,
		ZIndex = 31,
		Parent = modal,
	})
	;(modal :: any).Activated:Connect(closeModal)

	-- phone: LOADOUT | CODEX | DETAILS (hidden on desktop)
	local bar = UiKit.Create("Frame", {
		Name = "PhoneTabs",
		Position = UDim2.fromOffset(LEFT_X, 54),
		Size = UDim2.fromOffset(3 * 132, 32),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = window,
	})
	phoneRefs.Tabs = bar
	for index, name in PHONE_TABS do
		local button: TextButton = UiKit.Create("TextButton", {
			Name = name,
			Position = UDim2.fromOffset((index - 1) * 132, 0),
			Size = UDim2.fromOffset(124, 32),
			BackgroundColor3 = OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = string.upper(name),
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			TextColor3 = Theme.Text,
			Parent = bar,
		}, { UiKit.Corner(3) })
		button.Activated:Connect(function()
			OnlineUi.Sound("ui_click")
			setPhoneTab(name)
		end)
		phoneTabButtons[name] = button
	end
end

-- Remembered desktop placement of everything the phone layout moves.
local savedLayout: { [GuiObject]: { Position: UDim2, Size: UDim2, Visible: boolean } } = {}
local function keep(object: GuiObject?)
	if object and not savedLayout[object] then
		savedLayout[object] = { Position = object.Position, Size = object.Size, Visible = object.Visible }
	end
end
local function place(object: GuiObject?, position: UDim2?, size: UDim2?, visible: boolean?)
	if not object then
		return
	end
	keep(object)
	if position then
		object.Position = position
	end
	if size then
		object.Size = size
	end
	if visible ~= nil then
		object.Visible = visible
	end
end

setPhoneTab = function(name: string)
	phoneTab = name
	for _, tabName in PHONE_TABS do
		local p = panes[tabName]
		if p then
			p.Frame.Visible = (not layoutPhone) or tabName == name
		end
		local button = phoneTabButtons[tabName]
		if button then
			OnlineUi.Select(button, tabName == name)
		end
	end
end

-- Desktop (three columns) or phone (tabs), by the screen (see the header).
local function applyLayout()
	if not window then
		return
	end
	local phone = UiKit.IsPhone()
	if phone == layoutPhone and window:GetAttribute("LayoutSet") then
		return
	end
	window:SetAttribute("LayoutSet", true)
	layoutPhone = phone
	if not phone then
		for object, saved in savedLayout do
			object.Position = saved.Position
			object.Size = saved.Size
			object.Visible = saved.Visible
		end
		window.Size = UDim2.fromOffset(W, H)
		for _, p in panes do
			p.Frame.Position = UDim2.fromOffset(p.X, 0)
			p.Frame.Size = UDim2.fromOffset(p.W, H)
			p.Frame.CanvasSize = UDim2.fromOffset(0, 0)
			p.Frame.ScrollingEnabled = false
			p.Frame.ScrollBarThickness = 0
			p.Frame.CanvasPosition = Vector2.zero
			p.Inner.Position = UDim2.fromOffset(-p.X, 0)
			p.Frame.Visible = true
		end
		phoneRefs.Tabs.Visible = false
		return
	end
	local paneH = PH - PHONE_TOP - 8
	window.Size = UDim2.fromOffset(PW, PH)
	place(phoneRefs.Subtitle, nil, nil, false)
	place(phoneRefs.Rule, nil, nil, false)
	phoneRefs.Tabs.Visible = true
	for _, p in panes do
		p.Frame.Position = UDim2.fromOffset(0, PHONE_TOP)
		p.Frame.Size = UDim2.fromOffset(PW, paneH)
		p.Inner.Position = UDim2.fromOffset(0, 0)
		p.Frame.CanvasPosition = Vector2.zero
	end
	-- LOADOUT: the six slots in two columns, the class panel under them (the pane scrolls)
	place(phoneRefs.LoadoutLabel, nil, nil, false)
	local columnGap = 12
	place(phoneRefs.Slots, UDim2.fromOffset(LEFT_X, 4), UDim2.fromOffset(LEFT_W * 2 + columnGap, 3 * (ROW_H + ROW_GAP)))
	for index, slot in SLOT_ORDER do
		local row = slotRows[slot]
		if row then
			local column = (index - 1) % 2
			local line = math.floor((index - 1) / 2)
			place(row.Button, UDim2.fromOffset(column * (LEFT_W + columnGap), line * (ROW_H + ROW_GAP)), UDim2.fromOffset(LEFT_W, ROW_H))
		end
	end
	local classY = 4 + 3 * (ROW_H + ROW_GAP) + 2
	local classH = phoneRefs.ClassPanel.Size.Y.Offset
	place(phoneRefs.ClassPanel, UDim2.fromOffset(LEFT_X, classY))
	local loadout = panes.Loadout.Frame
	loadout.CanvasSize = UDim2.fromOffset(0, classY + classH + 10)
	loadout.ScrollingEnabled = true
	loadout.ScrollBarThickness = 4
	-- CODEX: the group tabs, the grid, the filters in a gutter on the right
	place(phoneRefs.CodexLabel, nil, nil, false)
	place(phoneRefs.Legend, nil, nil, false)
	place(phoneRefs.Hint, nil, nil, false)
	local tabWidth = math.floor((MID_W - 4 * 6) / 5)
	for index, group in GROUPS do
		local entry = tabButtons[group]
		if entry then
			place(entry.Button, UDim2.fromOffset(LEFT_X + (index - 1) * (tabWidth + 6), 4))
		end
	end
	place(grid, UDim2.fromOffset(LEFT_X, 46), UDim2.fromOffset(MID_W, paneH - 50))
	local gutterX = LEFT_X + MID_W + 12
	local gutterW = PW - LEFT_X - gutterX
	place(countLabel, UDim2.fromOffset(PW - LEFT_X, 8), UDim2.fromOffset(gutterW, 16))
	place(ownedButton, UDim2.fromOffset(gutterX, 46), UDim2.fromOffset(gutterW, 30))
	place(allButton, UDim2.fromOffset(gutterX, 82), UDim2.fromOffset(gutterW, 30))
	place(vesselFilterButton, UDim2.fromOffset(gutterX, 118), UDim2.fromOffset(gutterW, 30))
	panes.Codex.Frame.ScrollingEnabled = false
	-- DETAILS: full width
	place(phoneRefs.DetailPanel, UDim2.fromOffset(LEFT_X, 2), UDim2.fromOffset(PW - LEFT_X * 2, paneH - 4))
	panes.Details.Frame.ScrollingEnabled = false
	setPhoneTab(phoneTab)
end

----------------------------------------------------------------------------------------------------
-- Public
----------------------------------------------------------------------------------------------------

function AbilitiesUi.IsOpen(): boolean
	return open
end

function AbilitiesUi.Open()
	if not gui or open then
		return
	end
	open = true
	gui.Enabled = true
	local controller = abilityController()
	if controller and type(controller.SetSuppressed) == "function" then
		controller.SetSuppressed("AbilitiesUi", true)
	end
	OnlineClient.Send("GetState")
	if not selectedAbility then
		selectedAbility = slotAbility("Primary")
	end
	closeModal()
	applyLayout()
	if layoutPhone then
		setPhoneTab("Loadout")
	end
	refreshAll()
	window.Position = UDim2.new(0.5, 0, 0.5, 24)
	TweenService:Create(window, TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = UDim2.fromScale(0.5, 0.5) }):Play()
	OnlineUi.Sound("ui_click")
end

function AbilitiesUi.Close()
	if not gui or not open then
		return
	end
	open = false
	armedSlot = nil
	endDrag()
	closeModal()
	gui.Enabled = false
	local controller = abilityController()
	if controller and type(controller.SetSuppressed) == "function" then
		controller.SetSuppressed("AbilitiesUi", false)
	end
end

function AbilitiesUi.Toggle()
	if open then
		AbilitiesUi.Close()
	elseif OnlineUi.InWorld() then
		AbilitiesUi.Open()
	end
end

function AbilitiesUi.Start()
	build()
	applyLayout()
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			applyLayout()
			if open then
				refreshAll()
			end
		end)
	end
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Abilities" then
			if type(data) == "table" then
				state = data
				AbilitiesUi.Changed:Fire()
				refreshAll()
			end
		elseif kind == "OpenScreen" then
			-- the Oracle's "Abilities" dialog choice (NpcService)
			if type(data) == "table" and data.Screen == "Abilities" then
				AbilitiesUi.Open()
			end
		elseif kind == "InWorld" then
			if data ~= true then
				AbilitiesUi.Close()
			end
		elseif kind == "Toast" then
			-- the server's answers (refused vessel change, not enough Essence, rank up) show in the window too
			if open and type(data) == "table" and typeof(data.Text) == "string" then
				toast(data.Text, if data.Kind == "Warn" then "Warn" else "Info")
			end
		elseif kind == "Character" or kind == "LevelUp" or kind == "Inventory" or kind == "Profile" then
			refreshAll()
		end
	end)
	-- the HUD's slots read the character's Ability_<Slot> attributes; redraw ours with them while open
	local function watchCharacter(character: Model)
		character.AttributeChanged:Connect(function(name: string)
			if open and (name == "ChampionId" or string.sub(name, 1, 8) == "Ability_") then
				refreshAll()
			end
		end)
	end
	if player.Character then
		watchCharacter(player.Character)
	end
	player.CharacterAdded:Connect(watchCharacter)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Abilities", input.KeyCode) then
			if not OnlineUi.KeysAllowed(input, gameProcessed) then
				return
			end
			if open then
				AbilitiesUi.Close()
			elseif OnlineUi.InWorld() then
				AbilitiesUi.Open()
			end
		elseif input.KeyCode == Enum.KeyCode.Escape and open and not UserInputService:GetFocusedTextBox() then
			if modal.Visible then
				closeModal()
			else
				AbilitiesUi.Close()
			end
		end
	end)
	-- drag a card to a slot
	UserInputService.InputChanged:Connect(function(input)
		if not pressing or not open then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local position = pointerPosition(input)
		local delta = position - pressing.Start
		if not dragging and delta.Magnitude >= DRAG_START then
			-- a finger moving mostly up or down is scrolling the Codex, not dragging (the slots are to the left)
			if input.UserInputType == Enum.UserInputType.Touch and math.abs(delta.Y) > math.abs(delta.X) then
				pressing = nil
				return
			end
			startDrag(pressing.Id, position)
		end
		if dragging then
			moveDrag(position)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if not pressing then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local abilityId = pressing.Id
		local wasDragging = dragging
		local position = pointerPosition(input)
		endDrag()
		if wasDragging then
			suppressClickUntil = os.clock() + 0.15
			local slot = slotUnder(position)
			if slot then
				equip(abilityId, slot)
			else
				refreshAll()
			end
		end
	end)
end

return AbilitiesUi
