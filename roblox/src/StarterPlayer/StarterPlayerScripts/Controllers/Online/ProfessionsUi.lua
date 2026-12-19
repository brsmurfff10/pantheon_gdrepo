-- Pantheon Online professions window (roblox/ONLINE.md "Gathering, fishing, professions"; server:
-- Services/Online/ProfessionService, data: Shared/Online/Professions and Fish). Started by ClientMain's
-- startOnline("ProfessionsUi").
--  * Window (Professions key, default V, in the world): SKILLS (the five professions, level and XP bars), MATERIALS
--    (herbs, ore, gems and seeds, fish), BAG (potions, elixirs, meals, lures: USE; active buffs with time left),
--    FISH JOURNAL (every species: caught count and best weight, or ??? with where and when it bites), ALCHEMY and
--    COOKING (recipes: ingredients have / need, MAKE / MAKE 5; brewing needs an Alchemy Table, cooking a Cooking Fire:
--    the header says whether one is in reach).
--  * Fishmonger window: OnlineEvent "OpenScreen" { Screen = "Fishmonger" } (the fishmonger NPC's dialog): sell fish
--    (per species or everything Common to Rare), the daily catch request (DELIVER), Glimmer Lures for sale.
--  * HUD: the item hotbar, bottom right: slot 1 drinks your strongest healing potion (QuickPotion key, default 1);
--    slots 2-4 hold an elixir, meal or chosen potion (BeltSlot2-4 keys, default 2-4; put items on them from the BAG
--    tab's 2 / 3 / 4 buttons; a new elixir or meal fills an empty slot by itself; right-click a slot to clear it;
--    clicking an empty slot opens the BAG). Potions share one cooldown, shown on every potion slot. The active buff
--    chips sit to its left.
-- Reads OnlineEvent "Professions" (whole state), "ProfLevel", "ProfCrafted", "ProfUsed", "OpenScreen".
-- API: ProfessionsUi.Start(), ProfessionsUi.State() -> latest "Professions" payload?, ProfessionsUi.Changed (Signal),
--   ProfessionsUi.Toggle(open?, tab?), ProfessionsUi.OpenFishmonger(), ProfessionsUi.SkillLevel(skillId) -> number

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OnlineShared = Shared:WaitForChild("Online")
local Professions = require(OnlineShared:WaitForChild("Professions"))
local Fish = require(OnlineShared:WaitForChild("Fish"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local ProfessionsUi = {}
ProfessionsUi.Changed = Signal.new() -- (state)

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local GOOD = Color3.fromRGB(110, 230, 120)
local BAD = Color3.fromRGB(255, 110, 100)
local WINDOW = Vector2.new(860, 560)
local TABS = {
	{ "Skills", "SKILLS" }, { "Materials", "MATERIALS" }, { "Bag", "BAG" }, { "Journal", "FISH JOURNAL" },
	{ "Alchemy", "ALCHEMY" }, { "Cooking", "COOKING" },
}
local KIND_ORDER = { Herb = 1, Ore = 2, Gem = 3, Seed = 4, Fish = 5 }
local KIND_TITLES = { Herb = "HERBS", Ore = "ORE", Gem = "GEMS", Seed = "SEEDS", Fish = "FISH" }
local MONGER_RANGE = 30

local state: any = nil
local stateAt = 0
local gui: ScreenGui
local window: Frame
local content: ScrollingFrame
local header: TextLabel
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Skills"
local monger: Frame
local mongerList: ScrollingFrame
local mongerOpenedAt: Vector3? = nil
local hud: Frame
local beltSlots: { { Button: TextButton, Count: TextLabel, Shade: Frame, Key: TextLabel, Stroke: UIStroke, Def: any? } } = {}
local buffRow: Frame
local BELT_ACTIONS = { "QuickPotion", "BeltSlot2", "BeltSlot3", "BeltSlot4" }
local SLOT_SIZE = 48
local SLOT_GAP = 6
local started = false

local dialogModule: any = nil
local function dialogOpen(): boolean
	if dialogModule == nil then
		local module = script.Parent:FindFirstChild("DialogUi")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		dialogModule = if ok and type(result) == "table" then result else false
	end
	if dialogModule and type(dialogModule.IsOpen) == "function" then
		local ok, open = pcall(dialogModule.IsOpen)
		return ok and open == true
	end
	return false
end

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function shortTime(seconds: number): string
	seconds = math.max(math.floor(seconds + 0.5), 0)
	if seconds >= 60 then
		return string.format("%dm", math.ceil(seconds / 60))
	end
	return string.format("%ds", seconds)
end

function ProfessionsUi.State(): any
	return state
end

function ProfessionsUi.SkillLevel(skillId: string): number
	local skill = state and state.Skills and state.Skills[skillId]
	return if skill and type(skill.Level) == "number" then skill.Level else 1
end

local function materialCount(id: string): number
	return state and state.Materials and state.Materials[id] or 0
end

local function cookingFishCount(): number
	local n = 0
	for id, count in (state and state.Materials) or {} do
		if Professions.IsCookingFish(id) then
			n += count
		end
	end
	return n
end

local function nearStation(kind: string): boolean
	local root = rootPart()
	if not root then
		return false
	end
	for _, anchor in CollectionService:GetTagged("ProfessionStation") do
		if anchor:IsA("BasePart") and anchor:GetAttribute("Station") == kind then
			local d = root.Position - anchor.Position
			if Vector3.new(d.X, 0, d.Z).Magnitude <= Professions.StationRange then
				return true
			end
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- Small builders
----------------------------------------------------------------------------------------------------

local function label(props: { [string]: any }): TextLabel
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextSize = props.TextSize or 14
	return UiKit.Label(props)
end

local function glyphBadge(parent: Instance, glyph: string, color: Color3, size: number, props: { [string]: any }?): Frame
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundColor3 = color:Lerp(Color3.new(0, 0, 0), 0.65)
	p.Parent = parent
	local badge = UiKit.Create("Frame", p, { UiKit.Corner(math.floor(size / 4)), UiKit.Stroke(color, 1.5) })
	UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = glyph, TextColor3 = color, Font = Enum.Font.GothamBlack, TextSize = math.floor(size * 0.55), Parent = badge })
	return badge
end

local function bar(parent: Instance, position: UDim2, size: UDim2, fraction: number, color: Color3): Frame
	local back = UiKit.Create("Frame", { Position = position, Size = size, BackgroundColor3 = Color3.fromRGB(10, 9, 16), Parent = parent }, { UiKit.Corner(4) })
	UiKit.Create("Frame", { Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1), BackgroundColor3 = color, Parent = back }, { UiKit.Corner(4) })
	return back
end

local function row(height: number, order: number): Frame
	return UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, height),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.15,
		Parent = content,
	}, { UiKit.Corner(8) })
end

local function sectionTitle(text: string, order: number)
	label({ LayoutOrder = order, Size = UDim2.new(1, -8, 0, 24), Text = text, TextColor3 = GOLD, Font = Enum.Font.GothamBlack, TextSize = 15, Parent = content })
end

local function clearContent()
	for _, child in content:GetChildren() do
		if not child:IsA("UIListLayout") and not child:IsA("UIPadding") and not child:IsA("UIGridLayout") then
			child:Destroy()
		end
	end
end

local function grid(order: number, cell: Vector2): Frame
	local frame = UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = content,
	}, {
		UiKit.Create("UIGridLayout", { CellSize = UDim2.fromOffset(cell.X, cell.Y), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	return frame
end

----------------------------------------------------------------------------------------------------
-- Tabs
----------------------------------------------------------------------------------------------------

local function drawSkills()
	header.Text = "Gather in the wild, fish the waters, brew and cook in town."
	local order = 0
	for _, def in Professions.Skills do
		order += 1
		local skill = state and state.Skills and state.Skills[def.Id] or { Level = 1, Xp = 0, Need = Professions.XpToNext(1) }
		local r = row(78, order)
		glyphBadge(r, def.Glyph, def.Color, 52, { Position = UDim2.fromOffset(12, 13) })
		label({ Position = UDim2.fromOffset(78, 10), Size = UDim2.fromOffset(300, 22), Text = string.upper(def.Name), TextColor3 = def.Color, Font = Enum.Font.GothamBlack, TextSize = 17, Parent = r })
		label({ Position = UDim2.new(1, -170, 0, 10), Size = UDim2.fromOffset(156, 22), Text = `Level {skill.Level} / {Professions.MaxLevel}`, TextXAlignment = Enum.TextXAlignment.Right, TextSize = 15, Parent = r })
		local fraction = if (skill.Need or 0) > 0 then skill.Xp / skill.Need else 1
		bar(r, UDim2.fromOffset(78, 36), UDim2.new(1, -92, 0, 10), fraction, def.Color)
		label({
			Position = UDim2.fromOffset(78, 50),
			Size = UDim2.new(1, -92, 0, 20),
			Text = if (skill.Need or 0) > 0 then `{OnlineUi.Commas(skill.Xp)} / {OnlineUi.Commas(skill.Need)} XP   ·   {def.Text}` else `Mastered.   ·   {def.Text}`,
			TextColor3 = Theme.Subtext,
			Font = Enum.Font.Gotham,
			TextSize = 13,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = r,
		})
	end
end

local function materialCell(parent: Instance, def: any, count: number, order: number)
	local cell = UiKit.Create("Frame", { LayoutOrder = order, BackgroundColor3 = OnlineUi.Cell, Parent = parent }, { UiKit.Corner(8) })
	local color = if def.Rarity then (Fish.Rarity(def.Rarity) or Fish.Rarities[1]).Color else def.Color
	UiKit.Stroke(color, 1).Parent = cell
	glyphBadge(cell, def.Glyph, def.Color, 40, { Position = UDim2.new(0.5, -20, 0, 8) })
	label({ Position = UDim2.new(0, 4, 0, 52), Size = UDim2.new(1, -8, 0, 30), Text = def.Name, TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = true, TextSize = 11, Font = Enum.Font.GothamBold, Parent = cell })
	label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -6, 0, 4), Size = UDim2.fromOffset(60, 16), Text = "x" .. OnlineUi.Commas(count), TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = GOLD, Font = Enum.Font.GothamBlack, TextSize = 13, Parent = cell })
end

local function drawMaterials()
	header.Text = "Herbs and ore from gathering nodes, fish from the water. The Blacksmith uses ore and gems too."
	local groups: { [string]: { any } } = {}
	for id, count in (state and state.Materials) or {} do
		local def = Professions.Material(id)
		if def and count > 0 then
			groups[def.Kind] = groups[def.Kind] or {}
			table.insert(groups[def.Kind], { Def = def, Count = count })
		end
	end
	local order = 0
	local any = false
	local kinds = {}
	for kind in groups do
		table.insert(kinds, kind)
	end
	table.sort(kinds, function(a, b)
		return (KIND_ORDER[a] or 9) < (KIND_ORDER[b] or 9)
	end)
	for _, kind in kinds do
		any = true
		local list = groups[kind]
		table.sort(list, function(a, b)
			if a.Def.Tier ~= b.Def.Tier then
				return a.Def.Tier < b.Def.Tier
			end
			return a.Def.Name < b.Def.Name
		end)
		order += 1
		sectionTitle(KIND_TITLES[kind] or string.upper(kind), order)
		order += 1
		local g = grid(order, Vector2.new(112, 88))
		for i, entry in list do
			materialCell(g, entry.Def, entry.Count, i)
		end
	end
	if not any then
		order += 1
		label({ LayoutOrder = order, Size = UDim2.new(1, -8, 0, 60), Text = "Your materials bag is empty. Look for glowing herbs and ore veins in the wild (F to gather), or cast at a fishing spot.", TextWrapped = true, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, Parent = content })
	end
end

local function drawBag()
	header.Text = "Potions heal at once (one shared cooldown). One elixir and one meal can be active at a time. The 2 / 3 / 4 buttons put an item on your hotbar."
	local order = 0
	local buffs = (state and state.Buffs) or {}
	if #buffs > 0 then
		order += 1
		sectionTitle("ACTIVE", order)
		for _, buff in buffs do
			local def = Professions.Consumable(buff.Id)
			if def then
				order += 1
				local r = row(48, order)
				glyphBadge(r, def.Glyph, def.Color, 34, { Position = UDim2.fromOffset(8, 7) })
				label({ Position = UDim2.fromOffset(52, 4), Size = UDim2.new(1, -200, 0, 20), Text = def.Name, TextColor3 = def.Color, Parent = r })
				label({ Position = UDim2.fromOffset(52, 24), Size = UDim2.new(1, -200, 0, 18), Text = def.Text, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 12, Parent = r })
				local left = math.max(buff.Left - (os.clock() - stateAt), 0)
				label({ Position = UDim2.new(1, -130, 0, 14), Size = UDim2.fromOffset(118, 20), Text = shortTime(left) .. " left", TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = GOOD, Parent = r })
			end
		end
	end
	local items = {}
	for id, count in (state and state.Bag) or {} do
		local def = Professions.Consumable(id)
		if def and count > 0 then
			table.insert(items, { Def = def, Count = count })
		end
	end
	local kindOrder = { Potion = 1, Elixir = 2, Meal = 3, Bait = 4 }
	table.sort(items, function(a, b)
		if a.Def.Kind ~= b.Def.Kind then
			return (kindOrder[a.Def.Kind] or 9) < (kindOrder[b.Def.Kind] or 9)
		end
		return a.Def.Name < b.Def.Name
	end)
	order += 1
	sectionTitle("CONSUMABLES", order)
	if #items == 0 then
		order += 1
		label({ LayoutOrder = order, Size = UDim2.new(1, -8, 0, 40), Text = "Nothing yet. Brew potions at an Alchemy Table and cook meals at a Cooking Fire (both in town).", TextWrapped = true, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, Parent = content })
	end
	for _, entry in items do
		local def = entry.Def
		order += 1
		local r = row(56, order)
		glyphBadge(r, def.Glyph, def.Color, 40, { Position = UDim2.fromOffset(8, 8) })
		label({ Position = UDim2.fromOffset(58, 6), Size = UDim2.new(1, -330, 0, 20), Text = `{def.Name}  <font color="{OnlineUi.Hex(GOLD)}">x{entry.Count}</font>`, RichText = true, TextColor3 = def.Color, Parent = r })
		label({ Position = UDim2.fromOffset(58, 28), Size = UDim2.new(1, -330, 0, 20), Text = def.Text, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 12, TextTruncate = Enum.TextTruncate.AtEnd, Parent = r })
		if def.Kind ~= "Bait" then
			-- the item hotbar: put it on slot 2, 3 or 4 (lit when it is there already)
			local belt = (state and state.Belt) or {}
			for i = 2, 4 do
				local on = belt["S" .. i] == def.Id
				local key = Keybinds.ActionLabel(player, BELT_ACTIONS[i])
				local chip = UiKit.Create("TextButton", {
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.new(1, -130 - (4 - i) * 34, 0.5, 0),
					Size = UDim2.fromOffset(28, 28),
					BackgroundColor3 = if on then GOLD_DEEP else Color3.fromRGB(20, 18, 30),
					AutoButtonColor = true,
					Text = key,
					TextColor3 = if on then INK else GOLD,
					Font = Enum.Font.GothamBlack,
					TextSize = 12,
					Parent = r,
				}, { UiKit.Corner(6), UiKit.Stroke(GOLD, if on then 1.5 else 0.8) })
				chip.Activated:Connect(function()
					OnlineClient.Send("ProfBeltSet", i, if on then nil else def.Id)
					OnlineUi.Sound("ui_click")
				end)
			end
			OnlineUi.Button({
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -12, 0.5, 0),
				Size = UDim2.fromOffset(110, 34),
				Text = if def.Kind == "Potion" then "DRINK" elseif def.Kind == "Meal" then "EAT" else "USE",
				TextSize = 14,
				Parent = r,
			}, true, function()
				OnlineClient.Send("ProfUse", def.Id)
				OnlineUi.Sound("ui_click")
			end)
		else
			label({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(160, 20), Text = "Used when you cast", TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 12, Parent = r })
		end
	end
end

local function fishHint(def: any): string
	local parts = {}
	if def.Zone then
		table.insert(parts, Professions.ZoneNames[def.Zone] or OnlineUi.Prettify(def.Zone))
	end
	if def.Time then
		table.insert(parts, table.concat(def.Time, "/"))
	end
	if def.Weather then
		table.insert(parts, "in " .. table.concat(def.Weather, "/"))
	end
	table.insert(parts, "Fishing " .. def.Req)
	return table.concat(parts, " · ")
end

local function drawJournal()
	local journal = (state and state.Journal) or {}
	local total, caught = 0, 0
	for _, id in Fish.List do
		local def = Fish.Species[id]
		if not def.Junk then
			total += 1
			if journal[id] then
				caught += 1
			end
		end
	end
	header.Text = `Species caught: {caught} / {total}. Some only bite at night, at dawn and dusk, or in the zone's rare weather.`
	local order = 0
	local zone: string? = "__none"
	local g: Frame? = nil
	local index = 0
	for _, id in Fish.List do
		local def = Fish.Species[id]
		if not def.Junk then
			if def.Zone ~= zone then
				zone = def.Zone
				order += 1
				sectionTitle(string.upper(Professions.ZoneNames[def.Zone or ""] or OnlineUi.Prettify(def.Zone or "Any water")), order)
				order += 1
				g = grid(order, Vector2.new(196, 86))
				index = 0
			end
			index += 1
			local entry = journal[id]
			local rarity = Fish.Rarity(def.Rarity) or Fish.Rarities[1]
			local cell = UiKit.Create("Frame", { LayoutOrder = index, BackgroundColor3 = OnlineUi.Cell, Parent = g }, { UiKit.Corner(8) })
			local stroke = UiKit.Stroke(rarity.Color, if entry then 1.5 else 1)
			stroke.Transparency = if entry then 0 else 0.6
			stroke.Parent = cell
			-- a little fish silhouette
			local body = UiKit.Create("Frame", {
				Position = UDim2.fromOffset(10, 16),
				Size = UDim2.fromOffset(44, 22),
				BackgroundColor3 = if entry then def.Color else OnlineUi.CellOff,
				Parent = cell,
			}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			UiKit.Create("Frame", {
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(1, -4, 0.5, 0),
				Size = UDim2.fromOffset(12, 16),
				Rotation = 45,
				BackgroundColor3 = if entry then def.Accent else OnlineUi.CellOff,
				Parent = body,
			})
			label({ Position = UDim2.fromOffset(64, 6), Size = UDim2.new(1, -70, 0, 18), Text = if entry then def.Name else "???", TextColor3 = if entry then rarity.Color else Theme.Subtext, TextSize = 13, TextTruncate = Enum.TextTruncate.AtEnd, Parent = cell })
			label({ Position = UDim2.fromOffset(64, 24), Size = UDim2.new(1, -70, 0, 16), Text = string.upper(rarity.Name), TextColor3 = rarity.Color, Font = Enum.Font.GothamBlack, TextSize = 10, Parent = cell })
			label({
				Position = UDim2.fromOffset(8, 46),
				Size = UDim2.new(1, -14, 0, 34),
				Text = if entry then string.format("Caught %d · best %.1f lb", entry.N or 1, entry.Best or 0) else fishHint(def),
				TextWrapped = true,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextColor3 = Theme.Subtext,
				Font = Enum.Font.Gotham,
				TextSize = 11,
				Parent = cell,
			})
		end
	end
end

local function ingredientText(ingredient: any, times: number): (string, boolean)
	local need = ingredient.N * times
	local have, name
	if ingredient.Id == "AnyFish" then
		have, name = cookingFishCount(), "any fish"
	else
		local def = Professions.Material(ingredient.Id)
		have, name = materialCount(ingredient.Id), if def then def.Name else ingredient.Id
	end
	local ok = have >= need
	local color = if ok then GOOD else BAD
	return `<font color="{OnlineUi.Hex(color)}">{have}/{need}</font> {OnlineUi.EscapeRich(name)}`, ok
end

local function drawRecipes(skill: string)
	local stationKind = skill
	local station = Professions.Stations[stationKind]
	local near = nearStation(stationKind)
	local level = ProfessionsUi.SkillLevel(skill)
	header.Text = if near then `At the {station.Name}. {skill} level {level}.` else `Stand at a {station.Name} (in town) to make these. {skill} level {level}.`
	header.TextColor3 = if near then GOOD else Theme.Subtext
	local order = 0
	for _, recipe in Professions.RecipeList(skill) do
		local output = Professions.Consumable(recipe.Output)
		if output then
			order += 1
			local r = row(70, order)
			local locked = level < recipe.Req
			glyphBadge(r, output.Glyph, output.Color, 46, { Position = UDim2.fromOffset(10, 12) })
			label({
				Position = UDim2.fromOffset(66, 6),
				Size = UDim2.new(1, -300, 0, 20),
				Text = `{output.Name}{if recipe.Count > 1 then " x" .. recipe.Count else ""}  <font color="{OnlineUi.Hex(if locked then BAD else Theme.Subtext)}">(level {recipe.Req})</font>`,
				RichText = true,
				TextColor3 = if locked then Theme.Subtext else output.Color,
				Parent = r,
			})
			label({ Position = UDim2.fromOffset(66, 26), Size = UDim2.new(1, -300, 0, 16), Text = output.Text, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 12, TextTruncate = Enum.TextTruncate.AtEnd, Parent = r })
			local parts = {}
			local all = true
			for _, ingredient in recipe.Ingredients do
				local text, ok = ingredientText(ingredient, 1)
				table.insert(parts, text)
				all = all and ok
			end
			label({ Position = UDim2.fromOffset(66, 44), Size = UDim2.new(1, -300, 0, 18), Text = table.concat(parts, "   "), RichText = true, Font = Enum.Font.GothamMedium, TextSize = 12, Parent = r })
			local canMake = all and not locked and near
			local make = OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -110, 0.5, 0), Size = UDim2.fromOffset(96, 34), Text = "MAKE", TextSize = 14, Parent = r }, true, function()
				OnlineClient.Send("ProfCraft", recipe.Id, 1)
				OnlineUi.Sound("ui_click")
			end)
			OnlineUi.SetEnabled(make, canMake)
			local five = OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(92, 34), Text = "MAKE 5", TextSize = 13, Parent = r }, false, function()
				OnlineClient.Send("ProfCraft", recipe.Id, 5)
				OnlineUi.Sound("ui_click")
			end)
			local canFive = not locked and near
			for _, ingredient in recipe.Ingredients do
				local _, ok = ingredientText(ingredient, 5)
				canFive = canFive and ok
			end
			OnlineUi.SetEnabled(five, canFive, Color3.fromRGB(200, 170, 110))
		end
	end
end

local function redraw()
	if not window or not window.Visible then
		return
	end
	header.TextColor3 = Theme.Subtext
	local scroll = content.CanvasPosition
	clearContent()
	if currentTab == "Skills" then
		drawSkills()
	elseif currentTab == "Materials" then
		drawMaterials()
	elseif currentTab == "Bag" then
		drawBag()
	elseif currentTab == "Journal" then
		drawJournal()
	elseif currentTab == "Alchemy" or currentTab == "Cooking" then
		drawRecipes(currentTab)
	end
	content.CanvasPosition = scroll
	for id, button in tabButtons do
		local on = id == currentTab
		button.BackgroundColor3 = if on then GOLD else Theme.PanelLight
		button.TextColor3 = if on then INK else Theme.Text
	end
end

local function buildWindow()
	gui = OnlineUi.Gui("OnlineProfessions", 22)
	window = OnlineUi.Window({
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 900)
	OnlineUi.Title(window, "PROFESSIONS")
	OnlineUi.CloseButton(window, function()
		ProfessionsUi.Toggle(false)
	end)
	local tabs = UiKit.Create("Frame", { Position = UDim2.fromOffset(20, 54), Size = UDim2.new(1, -40, 0, 32), BackgroundTransparency = 1, Parent = window }, {
		UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	for index, tab in TABS do
		local id = tab[1]
		tabButtons[id] = OnlineUi.Button({ LayoutOrder = index, Size = UDim2.fromOffset(if id == "Journal" then 140 else 118, 32), Text = tab[2], TextSize = 13, Parent = tabs }, false, function()
			currentTab = id
			content.CanvasPosition = Vector2.zero
			OnlineUi.Sound("ui_click")
			redraw()
		end)
	end
	header = label({ Position = UDim2.fromOffset(20, 92), Size = UDim2.new(1, -40, 0, 20), Text = "", TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 13, TextTruncate = Enum.TextTruncate.AtEnd, Parent = window })
	content = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(16, 118),
		Size = UDim2.new(1, -32, 1, -134),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = GOLD_DEEP,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = window,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
		UiKit.Create("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2) }),
	})
end

function ProfessionsUi.Toggle(open: boolean?, tab: string?)
	if not window then
		return
	end
	local show = if open == nil then not window.Visible else open
	if tab then
		currentTab = tab
	end
	if show and not window.Visible then
		OnlineClient.Send("ProfGetState")
		OnlineUi.Sound("ui_click")
	end
	window.Visible = show
	if show then
		redraw()
	end
end

----------------------------------------------------------------------------------------------------
-- The fishmonger
----------------------------------------------------------------------------------------------------

local function redrawMonger()
	if not monger or not monger.Visible then
		return
	end
	for _, child in mongerList:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	local order = 0
	local function item(height: number): Frame
		order += 1
		return UiKit.Create("Frame", { LayoutOrder = order, Size = UDim2.new(1, -8, 0, height), BackgroundColor3 = OnlineUi.Cell, BackgroundTransparency = 0.15, Parent = mongerList }, { UiKit.Corner(8) })
	end
	-- daily catch
	local daily = state and state.Daily
	if daily and daily.Fish then
		local def = Fish.Species[daily.Fish]
		local card = item(86)
		UiKit.Stroke(GOLD_DEEP, 1.5).Parent = card
		label({ Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -24, 0, 18), Text = "TODAY'S CATCH", TextColor3 = GOLD, Font = Enum.Font.GothamBlack, TextSize = 13, Parent = card })
		label({
			Position = UDim2.fromOffset(12, 26),
			Size = UDim2.new(1, -150, 0, 20),
			Text = if daily.Done then "Delivered. Come back tomorrow!" else `Bring me {daily.Need} {def and def.Name or daily.Fish} ({math.min(daily.Have or 0, daily.Need)}/{daily.Need})`,
			TextColor3 = if daily.Done then GOOD else Theme.Text,
			Parent = card,
		})
		label({ Position = UDim2.fromOffset(12, 48), Size = UDim2.new(1, -150, 0, 30), Text = if def then `{fishHint(def)}\nReward: {daily.Gold} gold, 3 Glimmer Lures, {daily.Xp} Fishing XP` else "", TextWrapped = true, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 11, TextYAlignment = Enum.TextYAlignment.Top, Parent = card })
		local deliver = OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(120, 36), Text = "DELIVER", TextSize = 14, Parent = card }, true, function()
			OnlineClient.Send("FishDaily")
			OnlineUi.Sound("ui_click")
		end)
		OnlineUi.SetEnabled(deliver, not daily.Done and (daily.Have or 0) >= daily.Need)
	end
	-- lures
	local lure = Professions.Consumable("bait_lure")
	local lureRow = item(52)
	glyphBadge(lureRow, lure.Glyph, lure.Color, 36, { Position = UDim2.fromOffset(8, 8) })
	label({ Position = UDim2.fromOffset(52, 6), Size = UDim2.new(1, -300, 0, 20), Text = `{lure.Name}  <font color="{OnlineUi.Hex(GOLD)}">({(state and state.Bag and state.Bag.bait_lure) or 0} carried)</font>`, RichText = true, TextColor3 = lure.Color, Parent = lureRow })
	label({ Position = UDim2.fromOffset(52, 26), Size = UDim2.new(1, -300, 0, 18), Text = lure.Text, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 11, TextTruncate = Enum.TextTruncate.AtEnd, Parent = lureRow })
	OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(150, 34), Text = `BUY 5 · {lure.Price * 5} G`, TextSize = 13, Parent = lureRow }, true, function()
		OnlineClient.Send("FishBuyLure", 5)
		OnlineUi.Sound("ui_purchase")
	end)
	-- fish to sell
	local fishes = {}
	local sellAll = 0
	for id, count in (state and state.Materials) or {} do
		local def = Professions.Material(id)
		if def and def.Kind == "Fish" and count > 0 then
			table.insert(fishes, { Def = def, Count = count })
			if def.Rarity ~= "Epic" and def.Rarity ~= "Trophy" then
				sellAll += def.Price * count
			end
		end
	end
	table.sort(fishes, function(a, b)
		return a.Def.Price * a.Count > b.Def.Price * b.Count
	end)
	local allRow = item(44)
	label({ Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -200, 1, 0), Text = if #fishes > 0 then "Your catch" else "You have no fish to sell. The spots ripple by the water: F to cast.", TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 13, Parent = allRow })
	local allButton = OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(176, 32), Text = `SELL ALL · {OnlineUi.Commas(sellAll)} G`, TextSize = 13, Parent = allRow }, true, function()
		OnlineClient.Send("FishSell", "all")
		OnlineUi.Sound("ui_purchase")
	end)
	OnlineUi.SetEnabled(allButton, sellAll > 0)
	for _, entry in fishes do
		local def = entry.Def
		local rarity = Fish.Rarity(def.Rarity) or Fish.Rarities[1]
		local r = item(46)
		glyphBadge(r, "▼", def.Color, 32, { Position = UDim2.fromOffset(8, 7) })
		label({ Position = UDim2.fromOffset(48, 4), Size = UDim2.new(1, -260, 0, 20), Text = `{def.Name}  <font color="{OnlineUi.Hex(GOLD)}">x{entry.Count}</font>`, RichText = true, TextColor3 = rarity.Color, Parent = r })
		label({ Position = UDim2.fromOffset(48, 24), Size = UDim2.new(1, -260, 0, 16), Text = `{rarity.Name} · {def.Price} gold each`, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 11, Parent = r })
		OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(150, 30), Text = `SELL · {OnlineUi.Commas(def.Price * entry.Count)} G`, TextSize = 12, Parent = r }, rarity.Id ~= "Trophy", function()
			OnlineClient.Send("FishSell", def.FishId, entry.Count)
			OnlineUi.Sound("ui_purchase")
		end)
	end
end

local function buildMonger()
	monger = OnlineUi.Window({
		Name = "Fishmonger",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 40, 0.5, 0),
		Size = UDim2.fromOffset(520, 560),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(monger, 900)
	OnlineUi.Title(monger, "THE FISHMONGER")
	OnlineUi.CloseButton(monger, function()
		monger.Visible = false
	end)
	label({ Position = UDim2.fromOffset(20, 48), Size = UDim2.new(1, -40, 0, 18), Text = "Fresh fish, fair gold. Trophies sell one at a time.", TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 12, Parent = monger })
	mongerList = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 74),
		Size = UDim2.new(1, -28, 1, -88),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = GOLD_DEEP,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = monger,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
end

function ProfessionsUi.OpenFishmonger()
	if not monger then
		return
	end
	local root = rootPart()
	mongerOpenedAt = root and root.Position
	monger.Visible = true
	OnlineClient.Send("ProfGetState")
	redrawMonger()
end

----------------------------------------------------------------------------------------------------
-- HUD: potion chip and buffs
----------------------------------------------------------------------------------------------------

local function bestPotion(): (any?, number)
	local best, count = nil, 0
	for id, n in (state and state.Bag) or {} do
		local def = Professions.Consumable(id)
		if def and def.Kind == "Potion" and n > 0 and (not best or def.Heal > best.Heal) then
			best, count = def, n
		end
	end
	return best, count
end

-- What hotbar slot i holds: (def?, count). Slot 1 is the strongest healing potion you carry.
local function slotContent(i: number): (any?, number)
	if i == 1 then
		return bestPotion()
	end
	local id = state and state.Belt and state.Belt["S" .. i]
	local def = id and Professions.Consumable(id)
	return def, if def then ((state.Bag or {})[def.Id] or 0) else 0
end

local function useSlot(i: number)
	if i == 1 then
		OnlineClient.Send("ProfQuickPotion")
		return
	end
	local def = slotContent(i)
	if def then
		OnlineClient.Send("ProfBeltUse", i)
	else
		ProfessionsUi.Toggle(true, "Bag")
	end
end

local function buildHud()
	local hudGui = OnlineUi.Gui("OnlineProfessionsHud", 6)
	local barWidth = 4 * SLOT_SIZE + 3 * SLOT_GAP
	hud = UiKit.Create("Frame", {
		Name = "Hud",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -18, 1, -176), -- until it docks beside the ability bar (dockHud)
		Size = UDim2.fromOffset(barWidth, SLOT_SIZE),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = hudGui,
	})
	UiKit.AutoScale(hud, 1000)
	for i = 1, 4 do
		local button = UiKit.Create("TextButton", {
			Name = "Slot" .. i,
			Position = UDim2.fromOffset((i - 1) * (SLOT_SIZE + SLOT_GAP), 0),
			Size = UDim2.fromOffset(SLOT_SIZE, SLOT_SIZE),
			BackgroundColor3 = Color3.fromRGB(24, 18, 30),
			BackgroundTransparency = 0.1,
			AutoButtonColor = false,
			Text = "",
			TextColor3 = Color3.fromRGB(255, 110, 120),
			Font = Enum.Font.GothamBlack,
			TextSize = 24,
			Parent = hud,
		}, { UiKit.Corner(10) })
		local stroke = UiKit.Stroke(Color3.fromRGB(120, 100, 80), 1.5)
		stroke.Parent = button
		local shade = UiKit.Create("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, 0), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.35, ZIndex = 2, Parent = button }, { UiKit.Corner(10) })
		local count = UiKit.Label({ AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -3, 1, -1), Size = UDim2.fromOffset(30, 14), Text = "", TextXAlignment = Enum.TextXAlignment.Right, Font = Enum.Font.GothamBlack, TextSize = 12, ZIndex = 3, Parent = button })
		local key = UiKit.Label({ Position = UDim2.fromOffset(3, 1), Size = UDim2.fromOffset(20, 14), Text = "", TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = GOLD, Font = Enum.Font.GothamBlack, TextSize = 11, ZIndex = 3, Name = "Key", Parent = button })
		button.Activated:Connect(function()
			useSlot(i)
		end)
		if i > 1 then
			button.MouseButton2Click:Connect(function()
				if slotContent(i) then
					OnlineClient.Send("ProfBeltSet", i, nil)
					OnlineUi.Sound("ui_click")
				end
			end)
		end
		beltSlots[i] = { Button = button, Count = count, Shade = shade, Key = key, Stroke = stroke, Def = nil }
	end
	-- the active elixir / meal chips sit above the slots
	buffRow = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromOffset(0, -6),
		Size = UDim2.fromOffset(300, 36),
		BackgroundTransparency = 1,
		Parent = hud,
	}, { UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Left, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
end

-- Docks the hotbar just right of the combat HUD's ability bar, slot for slot the same size (the bar is another
-- controller's: found by name each time, and the bottom-right corner stays the fallback).
local abilityBar: GuiObject? = nil
local function dockHud()
	if not hud then
		return
	end
	if not (abilityBar and abilityBar.Parent) then
		abilityBar = nil
		local combat = player.PlayerGui:FindFirstChild("CombatHUD")
		local root = combat and combat:FindFirstChild("Root")
		local bar = root and root:FindFirstChild("Abilities")
		if bar and bar:IsA("GuiObject") then
			abilityBar = bar
		end
	end
	local bar = abilityBar
	local layer = hud:FindFirstAncestorWhichIsA("LayerCollector") :: any
	local scale = hud:FindFirstChildOfClass("UIScale")
	if not bar or not bar.Visible or bar.AbsoluteSize.Y < 8 or not layer then
		hud.AnchorPoint = Vector2.new(1, 1)
		hud.Position = UDim2.new(1, -18, 1, -176)
		return
	end
	if scale then
		scale.Scale = bar.AbsoluteSize.Y / SLOT_SIZE
	end
	local origin = layer.AbsolutePosition
	hud.AnchorPoint = Vector2.new(0, 1)
	hud.Position = UDim2.fromOffset(bar.AbsolutePosition.X + bar.AbsoluteSize.X + 28 - origin.X, bar.AbsolutePosition.Y + bar.AbsoluteSize.Y - origin.Y)
end

local function refreshHud()
	if not hud then
		return
	end
	local buffs = (state and state.Buffs) or {}
	hud.Visible = OnlineUi.InWorld() and state ~= nil
	for i, slot in beltSlots do
		local def, count = slotContent(i)
		slot.Def = def
		slot.Key.Text = Keybinds.ActionLabel(player, BELT_ACTIONS[i])
		if def then
			slot.Button.Text = def.Glyph
			slot.Button.TextColor3 = if count > 0 then def.Color else def.Color:Lerp(Color3.new(0.3, 0.3, 0.3), 0.7)
			slot.Button.BackgroundColor3 = def.Color:Lerp(Color3.new(0, 0, 0), 0.82)
			slot.Stroke.Color = def.Color
			slot.Count.Text = tostring(count)
			slot.Count.TextColor3 = if count > 0 then Color3.new(1, 1, 1) else BAD
		else
			slot.Button.Text = if i == 1 then "✚" else "+"
			slot.Button.TextColor3 = Color3.fromRGB(110, 100, 90)
			slot.Button.BackgroundColor3 = Color3.fromRGB(24, 18, 30)
			slot.Stroke.Color = Color3.fromRGB(90, 80, 70)
			slot.Count.Text = if i == 1 then "0" else ""
			slot.Count.TextColor3 = BAD
		end
	end
	for _, child in buffRow:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	for i, buff in buffs do
		local def = Professions.Consumable(buff.Id)
		if def then
			local chip = UiKit.Create("Frame", { LayoutOrder = i, Size = UDim2.fromOffset(36, 36), BackgroundColor3 = def.Color:Lerp(Color3.new(0, 0, 0), 0.7), Parent = buffRow }, { UiKit.Corner(8), UiKit.Stroke(def.Color, 1.2) })
			UiKit.Label({ Size = UDim2.new(1, 0, 1, -10), Text = def.Glyph, TextColor3 = def.Color, Font = Enum.Font.GothamBlack, TextSize = 16, Parent = chip })
			UiKit.Label({ Name = "Time", AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 12), Text = "", TextSize = 10, Font = Enum.Font.GothamBold, Parent = chip })
			chip:SetAttribute("Left", buff.Left)
		end
	end
end

local function tickHud()
	if not hud or not hud.Visible then
		return
	end
	dockHud()
	local since = os.clock() - stateAt
	local potionIn = math.max(((state and state.PotionIn) or 0) - since, 0)
	local fill = math.clamp(potionIn / Professions.PotionCooldown, 0, 1)
	for _, slot in beltSlots do
		-- the shared potion cooldown sweeps every potion slot
		slot.Shade.Size = UDim2.fromScale(1, if slot.Def and slot.Def.Kind == "Potion" then fill else 0)
	end
	for _, chip in buffRow:GetChildren() do
		local left = chip:GetAttribute("Left")
		local time = chip:FindFirstChild("Time")
		if type(left) == "number" and time and time:IsA("TextLabel") then
			time.Text = shortTime(math.max(left - since, 0))
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function onState(data: any)
	if type(data) ~= "table" then
		return
	end
	state = data
	stateAt = os.clock()
	ProfessionsUi.Changed:Fire(state)
	refreshHud()
	redraw()
	redrawMonger()
end

function ProfessionsUi.Start()
	if started then
		return
	end
	started = true
	buildWindow()
	buildMonger()
	buildHud()

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Professions" then
			onState(data)
		elseif kind == "ProfLevel" then
			OnlineUi.Sound("boon_pickup")
		elseif kind == "ProfCrafted" then
			OnlineUi.Sound(if type(data) == "table" and Professions.Recipe(data.Recipe) and Professions.Recipe(data.Recipe).Skill == "Cooking" then "cast_fire" else "cast_water")
		elseif kind == "ProfUsed" then
			if type(data) == "table" then
				OnlineUi.Sound(if data.Kind == "Potion" then "heal" else "cast_buff")
			end
		elseif kind == "OpenScreen" then
			if type(data) == "table" and data.Screen == "Fishmonger" then
				ProfessionsUi.OpenFishmonger()
			elseif type(data) == "table" and (data.Screen == "Alchemy" or data.Screen == "Cooking" or data.Screen == "Professions") then
				ProfessionsUi.Toggle(true, if data.Screen == "Professions" then nil else data.Screen)
			end
		elseif kind == "InWorld" then
			if data == true then
				OnlineClient.Send("ProfGetState")
			else
				ProfessionsUi.Toggle(false)
				monger.Visible = false
			end
			refreshHud()
		end
	end)

	local function onKeyBegan(input: any, gameProcessed: boolean)
		if not OnlineClient.InWorld() or not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		if Keybinds.Pressed("Professions", input.KeyCode) then
			ProfessionsUi.Toggle()
		elseif not dialogOpen() then
			for i, action in BELT_ACTIONS do
				if Keybinds.Pressed(action, input.KeyCode) then
					useSlot(i)
					break
				end
			end
		end
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)

	local clock = 0
	RunService.Heartbeat:Connect(function(dt: number)
		clock += dt
		if clock < 0.25 then
			return
		end
		clock = 0
		tickHud()
		-- the fishmonger closes when you walk away
		if monger.Visible and mongerOpenedAt then
			local root = rootPart()
			if not root or (root.Position - mongerOpenedAt).Magnitude > MONGER_RANGE then
				monger.Visible = false
			end
		end
	end)
	if OnlineClient.InWorld() then
		OnlineClient.Send("ProfGetState")
	end
end

return ProfessionsUi
