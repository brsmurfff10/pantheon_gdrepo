-- Pantheon Online (ONLINE.md "Overhaul: the Godforged"): the way into the world. Replaces the wave-1 CharacterSelect.
--  * Adventure() (the main menu's ADVENTURE card): with a hero, sends EnterWorld at once behind an "entering" veil;
--    without one, opens the first-time creation screen. Before the Profile has arrived it asks for it (GetState) and
--    decides when it lands.
--  * "Choose your Vessel": a grid of champion cards (colours, monogram, name, role); the chosen Vessel's panel shows
--    its stats and its 6 ability icons (hover / tap for a tooltip), an optional hero name (the server filters it and
--    defaults to the Roblox name) and AWAKEN, which sends CreateHero(championId, name?) and, once the Profile names
--    the hero, EnterWorld().
-- Protocol (builder A1): "Profile" = { Hero = {Name, ChampionId, Level} | nil, Gold, Essence }. Wave-1 profiles
-- ({ Characters = {...} } with no Hero) are tolerated: Characters[1] is the hero and EnterWorld gets its Slot. A "Warn" toast while waiting ends the wait and is shown here.
-- MainMenuController hides its column while IsOpen() (VisibilityChanged); the screen closes itself once the server
-- puts us in the world (the InWorld attribute).

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local HeroSetup = {}
HeroSetup.VisibilityChanged = Signal.new() -- (open: boolean)

local player = Players.LocalPlayer

local SLOT_ORDER = { "Primary", "Secondary", "Q", "E", "R", "Space" }
local SLOT_KEYS = { Primary = "LMB", Secondary = "RMB", Q = "Q", E = "E", R = "R", Space = "SPACE" }
local CARD = Vector2.new(132, 150)
local CARD_GAP = 12
local COLUMNS = 5
local WINDOW = Vector2.new(1160, 700)
local GRID_WIDTH = COLUMNS * CARD.X + (COLUMNS - 1) * CARD_GAP
local NAME_LIMIT = 20
local ENTER_TIMEOUT = 12
local CREATE_TIMEOUT = 8
local PROFILE_WAIT = 6

local gui: ScreenGui
local root: Frame
local window: Frame
local detail: Frame
local detailBand: Frame
local detailMedallion: Frame
local detailName: TextLabel
local detailRole: TextLabel
local detailStats: TextLabel
local detailBlurb: TextLabel
local abilityTiles: { { Tile: Frame, Picture: ImageLabel, Glyph: TextLabel, Key: TextLabel, AbilityId: string? } } = {}
local abilityTip: Frame
local abilityTipTitle: TextLabel
local abilityTipBody: TextLabel
local nameBox: TextBox
local awakenButton: TextButton
local statusLabel: TextLabel
local veil: Frame
local veilText: TextLabel
local veilSub: TextLabel
local cards: { [string]: { Button: TextButton, Stroke: UIStroke, Medallion: Frame } } = {}

local open = false
local mode: "Create" | "Entering" | "Waiting" | nil = nil
local picked: string? = nil
local busy = false
local token = 0

----------------------------------------------------------------------------------------------------
-- Data
----------------------------------------------------------------------------------------------------

local function profile(): any
	local data = OnlineClient.Get("Profile")
	return if type(data) == "table" then data else nil
end

-- The hero from the Profile (the wave-1 shape: the first character).
function HeroSetup.Hero(): any
	local data = profile()
	if not data then
		return nil
	end
	if type(data.Hero) == "table" then
		return data.Hero
	end
	local list = data.Characters
	if type(list) == "table" then
		for _, entry in list do
			if type(entry) == "table" then
				return list[1] or entry
			end
		end
	end
	return nil
end

-- A wave-1 server's Profile (no hero fields at all; the wave-2 one always carries Essence).
local function legacyProfile(): boolean
	local data = profile()
	return data ~= nil and data.Hero == nil and data.Essence == nil and type(data.Characters) == "table"
end

local function playableChampions(): { any }
	local list = {}
	for _, champion in ChampionDefinitions do
		if champion.Playable ~= false and type(champion.Abilities) == "table" and champion.Id then
			table.insert(list, champion)
		end
	end
	table.sort(list, function(a, b)
		return a.DisplayName < b.DisplayName
	end)
	return list
end

----------------------------------------------------------------------------------------------------
-- Icons (Controllers/Online/IconKit and Shared/Icons, both optional: the colour tile and glyph stand in)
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

----------------------------------------------------------------------------------------------------
-- Status and flow
----------------------------------------------------------------------------------------------------

local function setStatus(text: string, color: Color3?)
	statusLabel.Text = text
	statusLabel.TextColor3 = color or Theme.Subtext
end

local function showVeil(title: string, sub: string?)
	-- the creation window only shows behind the veil while awakening from it
	root.Visible = mode == "Create"
	veil.Visible = true
	veilText.Text = title
	veilSub.Text = sub or ""
end

local function setOpen(value: boolean)
	if open == value then
		return
	end
	open = value
	gui.Enabled = value
	HeroSetup.VisibilityChanged:Fire(value)
end

function HeroSetup.Close()
	if not gui then
		return
	end
	token += 1
	busy = false
	mode = nil
	veil.Visible = false
	setOpen(false)
end

local function enterWorld()
	token += 1
	local mine = token
	mode = "Entering"
	busy = true
	showVeil("ENTERING THE WORLD…", nil)
	local hero = HeroSetup.Hero()
	if legacyProfile() and hero and hero.Slot ~= nil then
		OnlineClient.Send("EnterWorld", hero.Slot)
	else
		OnlineClient.Send("EnterWorld")
	end
	OnlineUi.Sound("door")
	task.delay(ENTER_TIMEOUT, function()
		if token == mine and busy then
			busy = false
			showVeil("THE WORLD DIDN'T ANSWER", "Try again in a moment.")
			task.delay(2.5, function()
				if token == mine then
					HeroSetup.Close()
				end
			end)
		end
	end)
end

local refresh: () -> ()

-- The creation screen.
function HeroSetup.Open()
	if not gui then
		return
	end
	token += 1
	mode = "Create"
	busy = false
	veil.Visible = false
	root.Visible = true
	picked = picked or (HeroSetup.Hero() and HeroSetup.Hero().ChampionId) or nil
	if not (picked and ChampionDefinitions[picked]) then
		local list = playableChampions()
		picked = list[1] and list[1].Id
	end
	setStatus("Pick a Vessel, name your hero, and awaken.")
	setOpen(true)
	refresh()
	window.Position = UDim2.new(0.5, 0, 0.5, 30)
	TweenService:Create(window, TweenInfo.new(0.45, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = UDim2.fromScale(0.5, 0.5) }):Play()
end

-- The ADVENTURE card: into the world with a hero, else creation (after the Profile arrives, if it hasn't yet).
function HeroSetup.Adventure()
	if not gui or busy then
		return
	end
	if OnlineUi.InWorld() then
		return
	end
	if profile() then
		if HeroSetup.Hero() then
			setOpen(true)
			enterWorld()
		else
			HeroSetup.Open()
		end
		return
	end
	-- no Profile yet: ask for it and decide when it lands
	token += 1
	local mine = token
	mode = "Waiting"
	busy = true
	setOpen(true)
	showVeil("WAKING YOUR HERO…", if OnlineClient.Ready() then nil else "Connecting to the world…")
	OnlineClient.Send("GetState")
	task.spawn(function()
		local started = os.clock()
		while token == mine and not profile() and os.clock() - started < PROFILE_WAIT do
			task.wait(0.1)
		end
		if token ~= mine then
			return
		end
		busy = false
		if not profile() then
			showVeil("ADVENTURE ISN'T AVAILABLE", "The world didn't answer. Try again in a moment.")
			task.delay(2.5, function()
				if token == mine then
					HeroSetup.Close()
				end
			end)
		elseif HeroSetup.Hero() then
			enterWorld()
		else
			HeroSetup.Open()
		end
	end)
end

function HeroSetup.IsOpen(): boolean
	return open
end

local function cleanName(text: string): string?
	local trimmed = string.gsub(text, "^%s*(.-)%s*$", "%1")
	trimmed = string.gsub(trimmed, "%s+", " ")
	if trimmed == "" then
		return nil
	end
	return string.sub(trimmed, 1, NAME_LIMIT)
end

local function awaken()
	if busy or mode ~= "Create" or not picked then
		return
	end
	local championId = picked :: string
	local name = cleanName(nameBox.Text)
	token += 1
	local mine = token
	busy = true
	OnlineUi.SetEnabled(awakenButton, false)
	showVeil("AWAKENING…", nil)
	OnlineUi.Sound("ui_aspect")
	OnlineClient.Send("CreateHero", championId, name)
	task.spawn(function()
		local started = os.clock()
		while token == mine and not HeroSetup.Hero() and os.clock() - started < CREATE_TIMEOUT do
			task.wait(0.1)
		end
		if token ~= mine then
			return
		end
		-- (if the Profile never named the hero, try anyway: the server knows best)
		enterWorld()
	end)
end

----------------------------------------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------------------------------------

refresh = function()
	for id, card in cards do
		local on = id == picked
		card.Stroke.Color = if on then GOLD else Theme.PanelStroke
		card.Stroke.Thickness = if on then 3 else 1.5
		card.Button.BackgroundColor3 = if on then Color3.fromRGB(48, 40, 66) else Color3.fromRGB(24, 22, 36)
	end
	local champion = picked and ChampionDefinitions[picked]
	if not champion then
		return
	end
	local look = champion.Appearance or {}
	detailBand.BackgroundColor3 = look.Body or Theme.PanelLight
	local gradient = detailBand:FindFirstChildOfClass("UIGradient")
	if gradient then
		gradient.Color = ColorSequence.new(look.Trim or Theme.PanelLight, look.Body or Theme.Panel)
	end
	OnlineUi.SetMedallion(detailMedallion, champion.Id)
	detailName.Text = string.upper(champion.DisplayName)
	detailRole.Text = string.upper(champion.Role or "")
	detailRole.TextColor3 = look.Accent or Theme.Subtext
	detailStats.Text = string.format("%d HEALTH   ·   %s SPEED", tonumber(champion.MaxHealth) or 0, tostring(champion.MoveSpeed or "?"))
	detailBlurb.Text = string.format(
		"Wake in %s's body. Its six abilities are your first loadout; Echoes, the Oracle and quests teach you the rest of the Codex, and its signature abilities stay tied to this Vessel. You can change Vessel later at the shrine in Helios' Rest.",
		champion.DisplayName
	)
	for index, slot in SLOT_ORDER do
		local tile = abilityTiles[index]
		local abilityId = champion.Abilities[slot]
		local definition = abilityId and AbilityDefinitions[abilityId]
		tile.AbilityId = if definition then abilityId else nil
		tile.Tile.Visible = definition ~= nil
		if definition then
			tile.Tile.BackgroundColor3 = definition.Color or Theme.PanelLight
			local pictured = setPicture(tile.Picture, "Ability", abilityId)
			tile.Glyph.Text = if pictured then "" else (definition.IconText or string.sub(definition.DisplayName, 1, 1))
		end
	end
	if mode == "Create" and not busy then
		OnlineUi.SetEnabled(awakenButton, true)
	end
end

local function showAbilityTip(index: number)
	local tile = abilityTiles[index]
	local definition = tile.AbilityId and AbilityDefinitions[tile.AbilityId]
	if not definition then
		abilityTip.Visible = false
		return
	end
	abilityTipTitle.Text = string.format("%s  <font color=\"%s\">[%s]</font>", OnlineUi.EscapeRich(definition.DisplayName), OnlineUi.Hex(GOLD), SLOT_KEYS[SLOT_ORDER[index]])
	abilityTipBody.Text = tostring(definition.Description or "")
	local tileX = tile.Tile.AbsolutePosition.X + tile.Tile.AbsoluteSize.X / 2 - detail.AbsolutePosition.X
	local scale = detail.AbsoluteSize.X / math.max(detail.Size.X.Offset, 1)
	abilityTip.Position = UDim2.fromOffset(math.clamp(tileX / scale, 130, detail.Size.X.Offset - 130), abilityTip.Position.Y.Offset)
	abilityTip.Visible = true
end

local function buildCard(champion: any, order: number, grid: Instance)
	local look = champion.Appearance or {}
	local button: TextButton = UiKit.Create("TextButton", {
		Name = champion.Id,
		LayoutOrder = order,
		BackgroundColor3 = Color3.fromRGB(24, 22, 36),
		AutoButtonColor = false,
		Text = "",
		Parent = grid,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
	stroke.Parent = button
	UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 78),
		BackgroundColor3 = look.Body or Theme.PanelLight,
		BorderSizePixel = 0,
		Parent = button,
	}, {
		UiKit.Corner(10),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(look.Trim or Theme.PanelLight, look.Body or Theme.Panel),
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.75, 0.15),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	local medallion = OnlineUi.Medallion(button, 58, champion.Id, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(CARD.X / 2, 52),
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 90),
		Size = UDim2.new(1, 0, 0, 24),
		Text = champion.DisplayName,
		Font = Enum.Font.GothamBlack,
		TextSize = 19,
		Parent = button,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(4, 116),
		Size = UDim2.new(1, -8, 0, 14),
		Text = string.upper(champion.Role or ""),
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = look.Accent or Theme.Subtext,
		TextScaled = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = button,
	})
	button.MouseEnter:Connect(function()
		TweenService:Create(medallion, OnlineUi.FAST, { Size = UDim2.fromOffset(64, 64) }):Play()
		if picked ~= champion.Id then
			stroke.Color = OnlineUi.GoldDeep
		end
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(medallion, OnlineUi.FAST, { Size = UDim2.fromOffset(58, 58) }):Play()
		if picked ~= champion.Id then
			stroke.Color = Theme.PanelStroke
		end
	end)
	button.Activated:Connect(function()
		if busy then
			return
		end
		if picked ~= champion.Id then
			picked = champion.Id
			OnlineUi.Sound("ui_click")
			abilityTip.Visible = false
			refresh()
		end
	end)
	cards[champion.Id] = { Button = button, Stroke = stroke, Medallion = medallion }
end

local function buildDetail()
	detail = UiKit.Create("Frame", {
		Name = "Vessel",
		Position = UDim2.fromOffset(24 + GRID_WIDTH + 28, 112),
		Size = UDim2.fromOffset(WINDOW.X - (24 + GRID_WIDTH + 28) - 24, WINDOW.Y - 112 - 24),
		BackgroundColor3 = Color3.fromRGB(14, 12, 22),
		BackgroundTransparency = 0.1,
		Parent = window,
	}, { UiKit.Corner(12) })
	local detailStroke = UiKit.Stroke(OnlineUi.GoldDeep, 1.5)
	detailStroke.Transparency = 0.4
	detailStroke.Parent = detail
	local width = detail.Size.X.Offset
	detailBand = UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 150),
		BackgroundColor3 = Theme.PanelLight,
		BorderSizePixel = 0,
		Parent = detail,
	}, {
		UiKit.Corner(12),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(Theme.PanelLight, Theme.Panel),
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.7, 0.25),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	detailMedallion = OnlineUi.Medallion(detail, 104, nil, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(width / 2, 78),
	})
	detailName = UiKit.Label({
		Position = UDim2.fromOffset(0, 138),
		Size = UDim2.new(1, 0, 0, 34),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Color3.fromRGB(255, 240, 210),
		Parent = detail,
	})
	detailRole = UiKit.Label({
		Position = UDim2.fromOffset(0, 172),
		Size = UDim2.new(1, 0, 0, 16),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		Parent = detail,
	})
	detailStats = UiKit.Label({
		Position = UDim2.fromOffset(0, 192),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = detail,
	})

	-- the six abilities
	UiKit.Label({
		Position = UDim2.fromOffset(20, 222),
		Size = UDim2.new(1, -40, 0, 14),
		Text = "STARTING LOADOUT",
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = detail,
	})
	local tileSize = 52
	local gap = math.floor((width - 40 - tileSize * 6) / 5)
	for index, slot in SLOT_ORDER do
		local tile = UiKit.Create("Frame", {
			Name = slot,
			Position = UDim2.fromOffset(20 + (index - 1) * (tileSize + gap), 244),
			Size = UDim2.fromOffset(tileSize, tileSize),
			BackgroundColor3 = Theme.PanelLight,
			Active = true,
			Parent = detail,
		}, {
			UiKit.Corner(8),
			UiKit.Stroke(Theme.PanelStroke, 1.5),
			UiKit.Create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(110, 110, 130)) }),
		})
		local picture = UiKit.Create("ImageLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Crop,
			Visible = false,
			Parent = tile,
		}, { UiKit.Corner(8) })
		local glyph = UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = "",
			Font = Enum.Font.GothamBlack,
			TextScaled = true,
			TextColor3 = Color3.fromRGB(20, 16, 34),
			Parent = tile,
		}, nil)
		UiKit.Create("UIPadding", {
			PaddingTop = UDim.new(0.2, 0),
			PaddingBottom = UDim.new(0.2, 0),
			PaddingLeft = UDim.new(0.2, 0),
			PaddingRight = UDim.new(0.2, 0),
			Parent = glyph,
		})
		local chip = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 1, 2),
			Size = UDim2.fromOffset(if #SLOT_KEYS[slot] > 1 then 40 else 20, 14),
			BackgroundColor3 = Theme.Panel,
			ZIndex = 2,
			Parent = tile,
		}, { UiKit.Corner(4), UiKit.Stroke(Theme.PanelStroke, 1) })
		local key = UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = SLOT_KEYS[slot],
			TextSize = 9,
			TextColor3 = Theme.Subtext,
			ZIndex = 3,
			Parent = chip,
		})
		local entry = { Tile = tile, Picture = picture, Glyph = glyph, Key = key, AbilityId = nil }
		abilityTiles[index] = entry
		tile.MouseEnter:Connect(function()
			showAbilityTip(index)
		end)
		tile.MouseLeave:Connect(function()
			abilityTip.Visible = false
		end)
		tile.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				if abilityTip.Visible and abilityTipTitle:GetAttribute("Index") == index then
					abilityTip.Visible = false
				else
					abilityTipTitle:SetAttribute("Index", index)
					showAbilityTip(index)
				end
			end
		end)
	end
	abilityTip = UiKit.Create("Frame", {
		Name = "AbilityTip",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromOffset(width / 2, 238),
		Size = UDim2.fromOffset(250, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Theme.Panel,
		Visible = false,
		ZIndex = 20,
		Parent = detail,
	}, { UiKit.Corner(8), UiKit.Stroke(OnlineUi.GoldDeep, 1.5), UiKit.Padding(10) })
	UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4), Parent = abilityTip })
	abilityTipTitle = UiKit.Label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 16),
		Text = "",
		RichText = true,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 21,
		Parent = abilityTip,
	})
	abilityTipBody = UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 21,
		Parent = abilityTip,
	})

	detailBlurb = UiKit.Label({
		Position = UDim2.fromOffset(20, 318),
		Size = UDim2.new(1, -40, 0, 64),
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = detail,
	})

	-- the name
	UiKit.Label({
		Position = UDim2.fromOffset(20, 392),
		Size = UDim2.new(1, -40, 0, 14),
		Text = "HERO NAME  ·  OPTIONAL",
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = detail,
	})
	nameBox = UiKit.Create("TextBox", {
		Position = UDim2.fromOffset(20, 412),
		Size = UDim2.new(1, -40, 0, 42),
		BackgroundColor3 = Color3.fromRGB(8, 7, 14),
		Text = "",
		PlaceholderText = player.DisplayName,
		PlaceholderColor3 = Color3.fromRGB(110, 106, 136),
		ClearTextOnFocus = false,
		Font = Enum.Font.GothamBold,
		TextSize = 17,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = detail,
	}, { UiKit.Corner(8), UiKit.Padding(10) })
	local boxStroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
	boxStroke.Parent = nameBox
	nameBox.Focused:Connect(function()
		boxStroke.Color = GOLD
	end)
	nameBox.FocusLost:Connect(function(enterPressed)
		boxStroke.Color = Theme.PanelStroke
		if enterPressed then
			awaken()
		end
	end)
	nameBox:GetPropertyChangedSignal("Text"):Connect(function()
		if #nameBox.Text > NAME_LIMIT then
			nameBox.Text = string.sub(nameBox.Text, 1, NAME_LIMIT)
		end
	end)

	awakenButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -40),
		Size = UDim2.new(1, -40, 0, 56),
		Text = "AWAKEN",
		TextSize = 24,
		Parent = detail,
	}, true, awaken)
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 244, 214), Color3.fromRGB(220, 170, 80)),
		Rotation = 90,
		Parent = awakenButton,
	})
	statusLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -14),
		Size = UDim2.new(1, -40, 0, 16),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		Parent = detail,
	})
end

local function build()
	gui = OnlineUi.Gui("OnlineHeroSetup", 32) -- over the main menu (30), under the game menu (40)
	gui.Enabled = false
	root = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(6, 5, 12),
		BackgroundTransparency = 0.25,
		Active = true,
		Parent = gui,
	}, {
		UiKit.Create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.45),
				NumberSequenceKeypoint.new(0.5, 0.05),
				NumberSequenceKeypoint.new(1, 0.25),
			}),
		}),
	})
	window = UiKit.Create("Frame", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		BackgroundTransparency = 1,
		Parent = root,
	})
	UiKit.AutoScale(window, 820)

	UiKit.Label({
		Position = UDim2.fromOffset(24, 0),
		Size = UDim2.new(1, -48, 0, 16),
		Text = "PANTHEON ONLINE  ·  A NEW HERO",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	local title = UiKit.Label({
		Position = UDim2.fromOffset(22, 16),
		Size = UDim2.new(1, -48, 0, 58),
		Text = "CHOOSE YOUR VESSEL",
		Font = Enum.Font.GothamBlack,
		TextSize = 52,
		TextColor3 = Color3.fromRGB(255, 236, 196),
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	UiKit.Create("UIStroke", { Color = OnlineUi.Ink, Thickness = 3, Parent = title })
	UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 244, 214), GOLD), Rotation = 90, Parent = title })
	UiKit.Label({
		Position = UDim2.fromOffset(24, 78),
		Size = UDim2.new(1, -48, 0, 18),
		Text = "A shattered divine world. You wake in a god's body: its form, and the abilities only it can wield.",
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})

	local champions = playableChampions()
	local rows = math.ceil(#champions / COLUMNS)
	local grid = UiKit.Create("ScrollingFrame", {
		Name = "Vessels",
		Position = UDim2.fromOffset(24, 112),
		Size = UDim2.fromOffset(GRID_WIDTH + 12, WINDOW.Y - 112 - 24),
		CanvasSize = UDim2.fromOffset(0, rows * CARD.Y + (rows - 1) * CARD_GAP + 4),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Parent = window,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CARD.X, CARD.Y),
			CellPadding = UDim2.fromOffset(CARD_GAP, CARD_GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for index, champion in champions do
		buildCard(champion, index, grid)
	end
	buildDetail()

	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 30),
		Size = UDim2.fromOffset(120, 40),
		Text = "BACK",
		TextSize = 16,
		Parent = window,
	}, false, function()
		if mode == "Create" and not busy then
			HeroSetup.Close()
		end
	end)

	-- the veil (entering, waiting, awakening)
	veil = UiKit.Create("Frame", {
		Name = "Veil",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.2,
		Active = true,
		Visible = false,
		ZIndex = 30,
		Parent = gui,
	})
	veilText = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(600, 34),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextColor3 = GOLD,
		ZIndex = 31,
		Parent = veil,
	})
	veilSub = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.5, 24),
		Size = UDim2.fromOffset(600, 20),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		ZIndex = 31,
		Parent = veil,
	})
	task.spawn(function()
		while true do
			task.wait(0.05)
			if veil.Visible and busy then
				veilText.TextTransparency = 0.25 + math.sin(os.clock() * 4) * 0.25
			elseif veil.Visible then
				veilText.TextTransparency = 0
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function HeroSetup.Start()
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "InWorld" and data == true then
			HeroSetup.Close()
		elseif kind == "Profile" and open and mode == "Create" and not busy then
			refresh()
		elseif kind == "Toast" and open and busy then
			-- a refusal (bad name, can't enter now) ends the wait
			if type(data) == "table" and data.Kind == "Warn" and typeof(data.Text) == "string" then
				token += 1
				busy = false
				if mode == "Create" or not HeroSetup.Hero() then
					mode = "Create"
					veil.Visible = false
					root.Visible = true
					setStatus(data.Text, Theme.Warning)
					OnlineUi.SetEnabled(awakenButton, true)
				else
					local mine = token
					showVeil("YOU CAN'T ENTER RIGHT NOW", data.Text)
					task.delay(2.5, function()
						if token == mine then
							HeroSetup.Close()
						end
					end)
				end
			end
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not open or gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.KeyCode == Enum.KeyCode.Return and mode == "Create" then
			awaken()
		end
	end)
	-- ask for the Profile early so ADVENTURE knows about the hero (queued until the remote exists)
	OnlineClient.Send("GetState")
end

return HeroSetup
