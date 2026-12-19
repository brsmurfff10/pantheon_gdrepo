-- Pantheon Online (ONLINE.md "Overhaul: the Godforged"): the way into the world. Replaces the wave-1 CharacterSelect.
--  * Adventure() (the main menu's ADVENTURE card): with a hero, sends EnterWorld at once behind an "entering" veil;
--    without one, opens the first-time creation screen. Before the Profile has arrived it asks for it (GetState) and
--    decides when it lands.
--  * "Choose your class" (ONLINE.md "Classes"; Shared/Online/Classes): the class IS the character. Five class cards
--    (glyph, name, role, resource, description); the picked class's panel previews its starting look (its
--    DefaultBody), its resource and its 6 starter abilities (hover / tap for a tooltip), an optional hero name (the
--    server filters it and defaults to the Roblox name) and AWAKEN, which sends CreateHero(defaultBody, name?, classId)
--    and, once the Profile names the hero, EnterWorld(). The body is cosmetic ("Appearance", changed later in the
--    Abilities window, K); no champion is chosen here, so per-class bodies can replace DefaultBody later.
--  * Creation is CLASS -> LOOK -> name -> AWAKEN (ONLINE.md "Look"): the class step's button continues to the LOOK
--    step (a LookPicker over the window: the class's base body (Shared/Online/BaseBodies) with its frame, head style,
--    skin / hair / outfit colours, or, while the base meshes aren't imported, the class's own champion bodies; a live
--    3D preview, a palette tint and a glow colour), which takes the name and AWAKENs:
--    CreateHero(body, name?, classId, look) (body: the class's DefaultBody unless the champion grid chose another).
--    The first loadout is always the CLASS's starter kit, whatever the body.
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
local Classes = require(Shared:WaitForChild("Online"):WaitForChild("Classes"))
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

local open = false
local mode: "Create" | "Entering" | "Waiting" | nil = nil
local picked: string? = nil -- the previewed body: the picked class's DefaultBody
local pickedClass: string? = nil
local classButtons: { [string]: { Button: TextButton, Stroke: UIStroke } } = {}
local CLASS_CARD_H = 104
local CLASS_CARD_GAP = 8
local busy = false
local token = 0
-- the LOOK step (ONLINE.md "Look"; Controllers/Online/LookPicker)
local step: "Class" | "Look" = "Class"
local lookPanel: Frame? = nil
local lookPicker: any = nil
local lookClass: string? = nil -- the class the picker's default body was set for
local nameLabel: TextLabel
local lookHidden: { GuiObject } = {}
local homes: { [Instance]: { Parent: Instance?, Position: UDim2, Size: UDim2, AnchorPoint: Vector2, Visible: boolean } } = {}
local setStep: (value: "Class" | "Look") -> ()
local buildLookStep: () -> ()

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
	local hero = HeroSetup.Hero()
	pickedClass = pickedClass or (hero and Classes.Of(hero)) or nil
	picked = Classes.DefaultBody(pickedClass)
	setStatus("Pick a class, then choose your look.")
	if lookPanel then
		setStep("Class")
	end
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
	if busy or mode ~= "Create" or not picked or not pickedClass then
		return
	end
	if step ~= "Look" and lookPanel then
		-- the class is chosen: on to the look (then the name and AWAKEN)
		OnlineUi.Sound("ui_click")
		setStep("Look")
		return
	end
	local championId = picked :: string
	local look = nil
	if lookPicker then
		local body, chosen = lookPicker.Get()
		championId = body or championId
		look = chosen
	end
	local classId = pickedClass :: string
	local name = cleanName(nameBox.Text)
	token += 1
	local mine = token
	busy = true
	OnlineUi.SetEnabled(awakenButton, false)
	showVeil("AWAKENING…", nil)
	OnlineUi.Sound("ui_aspect")
	OnlineClient.Send("CreateHero", championId, name, classId, look)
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

local function article(word: string): string
	return if string.find(string.lower(string.sub(word, 1, 1)), "[aeiou]") then "an" else "a"
end

refresh = function()
	for id, entry in classButtons do
		local def = Classes.Get(id)
		local on = id == pickedClass
		entry.Stroke.Color = if on then def.Color else Theme.PanelStroke
		entry.Stroke.Thickness = if on then 3 else 1.5
		entry.Button.BackgroundColor3 = if on then OnlineUi.CellOn else OnlineUi.CellOff
	end
	local class = Classes.Get(pickedClass)
	local champion = picked and ChampionDefinitions[picked]
	if not (class and champion) then
		-- nothing picked yet: an empty panel that asks for a class
		OnlineUi.SetMedallion(detailMedallion, nil)
		detailName.Text = "CHOOSE A CLASS"
		detailRole.Text = ""
		detailStats.Text = ""
		detailBlurb.Text = "Pick one of the five classes on the left. Your look is cosmetic: change it any time under Appearance (K)."
		for _, tile in abilityTiles do
			tile.AbilityId = nil
			tile.Tile.Visible = false
		end
		if mode == "Create" and not busy then
			OnlineUi.SetEnabled(awakenButton, false)
		end
		return
	end
	detailBand.BackgroundColor3 = class.Color
	local gradient = detailBand:FindFirstChildOfClass("UIGradient")
	if gradient then
		gradient.Color = ColorSequence.new(class.Color:Lerp(Color3.new(1, 1, 1), 0.25), class.Color:Lerp(Color3.new(0, 0, 0), 0.5))
	end
	-- the class's own badge (its glyph in its colour), not a champion portrait: the body is picked on the LOOK step
	OnlineUi.SetMedallion(detailMedallion, nil)
	detailMedallion.BackgroundColor3 = class.Color
	local badgeStroke = detailMedallion:FindFirstChildOfClass("UIStroke")
	if badgeStroke then
		badgeStroke.Color = OnlineUi.Ink
	end
	local monogram = detailMedallion:FindFirstChild("Monogram") :: TextLabel?
	if monogram then
		monogram.Visible = true
		monogram.Text = class.Glyph
		monogram.TextColor3 = OnlineUi.Ink
	end
	detailName.Text = string.upper(class.DisplayName)
	detailRole.Text = string.upper(string.format("%s %s  ·  %s", class.Glyph, class.Role, class.Resource.Name))
	detailRole.TextColor3 = class.Color
	detailStats.Text = string.format("%s  ·  6 STARTING ABILITIES  ·  A PATRON GOD AT LEVEL 25", string.upper(class.Resource.Name))
	detailBlurb.Text = string.format(
		"Awaken as %s %s. %s These six abilities are your first loadout; Echoes, the Oracle and quests teach you the rest of the %s Codex (plus one flex Skill from any class in E).\nNext: choose your look.",
		article(class.DisplayName),
		class.DisplayName,
		class.Resource.Blurb,
		class.DisplayName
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
	if lookPanel then
		awakenButton.Text = if step == "Look" then "AWAKEN" else "CONTINUE  ◆  YOUR LOOK"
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

local function buildDetail()
	detail = UiKit.Create("Frame", {
		Name = "ClassDetail",
		Position = UDim2.fromOffset(24 + GRID_WIDTH + 28, 112),
		Size = UDim2.fromOffset(WINDOW.X - (24 + GRID_WIDTH + 28) - 24, WINDOW.Y - 112 - 24),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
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
			TextColor3 = OnlineUi.Ink,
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

	-- the name (shown on the LOOK step: setStep moves it there)
	nameLabel = UiKit.Label({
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
		BackgroundColor3 = Color3.fromRGB(10, 8, 6),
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

-- The LOOK step ------------------------------------------------------------------------------------------------

-- Moves a control into `parent` (remembering where it lived) or back home (parent nil).
local function place(control: GuiObject, parent: Instance?, position: UDim2?, size: UDim2?, anchor: Vector2?)
	if not homes[control] then
		homes[control] = { Parent = control.Parent, Position = control.Position, Size = control.Size, AnchorPoint = control.AnchorPoint, Visible = control.Visible }
	end
	local home = homes[control]
	if parent then
		control.Parent = parent
		control.Position = position or control.Position
		control.Size = size or control.Size
		control.AnchorPoint = anchor or Vector2.zero
		control.Visible = true
	else
		control.Parent = home.Parent
		control.Position = home.Position
		control.Size = home.Size
		control.AnchorPoint = home.AnchorPoint
	end
end

setStep = function(value: "Class" | "Look")
	local panel = lookPanel
	if not panel then
		return
	end
	step = value
	if value == "Look" then
		-- hide the class step (remembering what was shown), show the look step
		table.clear(lookHidden)
		for _, child in window:GetChildren() do
			if child ~= panel and child:IsA("GuiObject") and child.Visible then
				child.Visible = false
				table.insert(lookHidden, child)
			end
		end
		panel.Visible = true
		if lookPicker and lookClass ~= pickedClass then
			lookClass = pickedClass
			lookPicker.SetClass(pickedClass)
			lookPicker.Set(Classes.DefaultBody(pickedClass), nil)
		end
		local footerY = WINDOW.Y - 104
		place(nameLabel, panel, UDim2.fromOffset(24, footerY), UDim2.fromOffset(520, 14))
		place(nameBox, panel, UDim2.fromOffset(24, footerY + 20), UDim2.fromOffset(520, 42))
		place(statusLabel, panel, UDim2.fromOffset(24, footerY + 70), UDim2.fromOffset(520, 16))
		place(awakenButton, panel, UDim2.new(1, -24, 0, footerY + 6), UDim2.fromOffset(420, 56), Vector2.new(1, 0))
		statusLabel.TextXAlignment = Enum.TextXAlignment.Left
		setStatus("Any of your class's bodies, any colours. Name your hero and awaken.")
	else
		panel.Visible = false
		for _, child in lookHidden do
			if child.Parent then
				child.Visible = true
			end
		end
		table.clear(lookHidden)
		place(nameLabel, nil)
		place(nameBox, nil)
		place(statusLabel, nil)
		place(awakenButton, nil)
		statusLabel.TextXAlignment = Enum.TextXAlignment.Center
		-- the name is asked on the LOOK step
		nameLabel.Visible = false
		nameBox.Visible = false
	end
	refresh()
end

buildLookStep = function()
	local module = script.Parent:FindFirstChild("LookPicker")
	local ok, picker = false, nil
	if module then
		ok, picker = pcall(require, module)
	end
	if not ok or type(picker) ~= "table" or type(picker.Build) ~= "function" then
		return -- no picker: the class step keeps its name box and AWAKEN (the class's default body)
	end
	local panel = UiKit.Create("Frame", {
		Name = "LookStep",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = window,
	})
	lookPanel = panel
	UiKit.Label({
		Position = UDim2.fromOffset(24, 0),
		Size = UDim2.new(1, -48, 0, 16),
		Text = "PANTHEON ONLINE  ·  A NEW HERO",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	local title = UiKit.Label({
		Position = UDim2.fromOffset(22, 16),
		Size = UDim2.new(1, -48, 0, 58),
		Text = "CHOOSE YOUR LOOK",
		Font = Enum.Font.GothamBlack,
		TextSize = 52,
		TextColor3 = Color3.fromRGB(255, 236, 196),
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	UiKit.Create("UIStroke", { Color = OnlineUi.Ink, Thickness = 3, Parent = title })
	UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 244, 214), GOLD), Rotation = 90, Parent = title })
	UiKit.Label({
		Position = UDim2.fromOffset(24, 78),
		Size = UDim2.new(1, -48, 0, 18),
		Text = "Wear one of your class's champion bodies, tinted your way. It is only a look: change it later under Appearance (K).",
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 30),
		Size = UDim2.fromOffset(120, 40),
		Text = "BACK",
		TextSize = 16,
		Parent = panel,
	}, false, function()
		if mode == "Create" and not busy then
			OnlineUi.Sound("ui_click")
			setStep("Class")
		end
	end)
	lookPicker = picker.Build(panel, {
		Position = UDim2.fromOffset(24, 112),
		Size = Vector2.new(WINDOW.X - 48, WINDOW.Y - 112 - 122),
		Body = picked,
		Class = pickedClass,
		Note = "Cosmetic: your class, abilities and (from level 25) your patron god decide how you fight. Other players see your look.",
	})
	-- the class step asks no name: it is asked here
	nameLabel.Visible = false
	nameBox.Visible = false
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
		Text = "CHOOSE YOUR CLASS",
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
		Text = "A shattered divine world. Choose what you are: your class decides your abilities and how you fight.",
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})

	-- the classes: one card each (the class is the character; its look is picked later under Appearance)
	local classes = Classes.All()
	for index, def in classes do
		local button: TextButton = UiKit.Create("TextButton", {
			Name = def.Id,
			Position = UDim2.fromOffset(24, 112 + (index - 1) * (CLASS_CARD_H + CLASS_CARD_GAP)),
			Size = UDim2.fromOffset(GRID_WIDTH, CLASS_CARD_H),
			BackgroundColor3 = OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = "",
			Parent = window,
		}, { UiKit.Corner(12) })
		local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
		stroke.Parent = button
		UiKit.Create("Frame", {
			Size = UDim2.new(0, 220, 1, 0),
			BackgroundColor3 = def.Color,
			BorderSizePixel = 0,
			Parent = button,
		}, {
			UiKit.Corner(12),
			UiKit.Create("UIGradient", { Transparency = NumberSequence.new(0.55, 1) }),
		})
		local badge = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 18, 0.5, 0),
			Size = UDim2.fromOffset(68, 68),
			BackgroundColor3 = def.Color,
			Parent = button,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(OnlineUi.Ink, 2.5) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = def.Glyph, TextSize = 34, TextColor3 = OnlineUi.Ink, Parent = badge })
		UiKit.Label({
			Position = UDim2.fromOffset(102, 14),
			Size = UDim2.fromOffset(220, 30),
			Text = string.upper(def.DisplayName),
			Font = Enum.Font.GothamBlack,
			TextSize = 26,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = button,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(102, 46),
			Size = UDim2.fromOffset(220, 14),
			Text = string.upper(def.Role) .. "  ·  " .. string.upper(def.Resource.Name),
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = def.Color,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = button,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(330, 14),
			Size = UDim2.new(1, -346, 1, -28),
			Text = def.Description .. "\n" .. def.Resource.Blurb,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Center,
			Parent = button,
		})
		button.MouseEnter:Connect(function()
			if pickedClass ~= def.Id then
				stroke.Color = OnlineUi.GoldDeep
			end
		end)
		button.MouseLeave:Connect(function()
			if pickedClass ~= def.Id then
				stroke.Color = Theme.PanelStroke
			end
		end)
		button.Activated:Connect(function()
			if busy or pickedClass == def.Id then
				return
			end
			pickedClass = def.Id
			picked = Classes.DefaultBody(def.Id)
			OnlineUi.Sound("ui_click")
			abilityTip.Visible = false
			refresh()
		end)
		classButtons[def.Id] = { Button = button, Stroke = stroke }
	end
	buildDetail()
	buildLookStep()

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
