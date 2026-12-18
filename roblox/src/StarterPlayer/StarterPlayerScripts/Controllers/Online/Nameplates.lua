-- Pantheon Online (ONLINE.md "Wave 3: the Living World", stream C): nameplates over the other heroes in the world,
-- and the bubble chat look.
--  * A plate per hero in your zone (BillboardGui in PlayerGui, over the Head): the title (player attribute Title, set
--    by the journal stream; hidden when nil), the level chip and the hero name (OnlineHero, else DisplayName), a red
--    combat chip while the server's Fighting flag is on, and for members of your party (attribute PartyId) a green
--    accent and their health bar (character Health / MaxHealth / Shield).
--  * HealthBarController's overhead bar is hidden for other heroes in the world (HealthBarController.Suppressors), so
--    the two never stack: party members' health is drawn here, strangers show none (their ring stays). Your own bar,
--    mobs and every other mode (arena, Trials, dungeon runs) are untouched.
--  * Fades with distance from you (party members reach further), and declutters while you stand in a town (safe zone):
--    strangers' plates shrink, drop the title and fade much closer.
--  * The Faction War (ONLINE.md "Factions"): a pledged hero's name carries their banner's glyph in its colour (player
--    attribute Faction); in the Sundered Fields (zone "Sundered") a hero of the other banner gets a red name and their
--    health bar, like a party member's (WarHud draws the war's AI soldiers' plates).
--  * Your own plate: off by default; Nameplates.SetShowSelf(boolean) (the Social panel's toggle).
--  * Bubble chat (TextChatService.BubbleChatConfiguration): dark Online panel colours, Gotham, sized and ranged for
--    the far isometric camera, raised to clear the plates.
-- API: Nameplates.Start(), Nameplates.SetShowSelf(on), Nameplates.ShowSelf() -> boolean,
--      Nameplates.PartyColor (Color3), Nameplates.SameParty(player) -> boolean

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Nameplates = {}
Nameplates.PartyColor = Color3.fromRGB(90, 230, 120)

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local PARTY = Nameplates.PartyColor
local COMBAT = Color3.fromRGB(255, 80, 70)

local WIDTH, HEIGHT = 240, 60
local OFFSET = 2.4 -- studs over the head
local SELF_OFFSET = 4.0 -- clears your own HealthBarController bar
local FADE = { Start = 70, End = 120 } -- studs from you
local PARTY_FADE = { Start = 140, End = 200 }
local TOWN_FADE = { Start = 26, End = 48 } -- strangers while you're in a town
local UPDATE = 0.1

type Plate = {
	Player: Player,
	Model: Model,
	Billboard: BillboardGui,
	Group: CanvasGroup,
	Title: TextLabel,
	Level: TextLabel,
	LevelChip: Frame,
	Name: TextLabel,
	Combat: Frame,
	Accent: Frame,
	Bar: Frame,
	Fill: Frame,
	Shield: Frame,
	Scale: UIScale,
	Connections: { RBXScriptConnection },
}

local plates: { [Player]: Plate } = {}
local showSelf = false
local started = false
local healthBars: any = nil

local function healthBarController(): any
	if healthBars == nil then
		local module = script.Parent.Parent:FindFirstChild("HealthBarController")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		healthBars = if ok and type(result) == "table" then result else false
	end
	return healthBars or nil
end

local function refreshHealthBars(model: Model?)
	local hb = healthBarController()
	if hb and type(hb.Refresh) == "function" then
		pcall(hb.Refresh, model)
	end
end

local function myParty(): string?
	local id = player:GetAttribute("PartyId")
	return if typeof(id) == "string" and id ~= "" then id else nil
end

function Nameplates.SameParty(other: Player): boolean
	local mine = myParty()
	return mine ~= nil and other:GetAttribute("PartyId") == mine
end

local function heroName(p: Player): string
	local name = p:GetAttribute("OnlineHero")
	return if typeof(name) == "string" and name ~= "" then name else p.DisplayName
end

local function rootOf(model: Model?): BasePart?
	local root = model and model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function localInWorld(): boolean
	return player:GetAttribute("InWorld") == true
end

-- Whether `p` is a hero we draw a plate for right now.
local function wanted(p: Player): boolean
	if not localInWorld() or p:GetAttribute("InWorld") ~= true then
		return false
	end
	if p == player then
		return showSelf
	end
	return p:GetAttribute("OnlineZone") == player:GetAttribute("OnlineZone")
end

-- HealthBarController suppressor: other heroes in the world (both of us InWorld).
local function suppress(model: Model): boolean
	if not localInWorld() then
		return false
	end
	local owner = Players:GetPlayerFromCharacter(model)
	return owner ~= nil and owner ~= player and owner:GetAttribute("InWorld") == true
end

local function inTown(): boolean
	local root = rootOf(player.Character)
	local zone = OnlineClient.Get("Zone")
	if not root or type(zone) ~= "table" or type(zone.SafeZones) ~= "table" then
		return false
	end
	for _, safe in zone.SafeZones do
		if type(safe) == "table" and typeof(safe.Center) == "Vector3" and tonumber(safe.Radius) then
			local d = root.Position - safe.Center
			if Vector2.new(d.X, d.Z).Magnitude <= tonumber(safe.Radius) then
				return true
			end
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- Plates
----------------------------------------------------------------------------------------------------

-- The Faction War: a hero of the other banner while both of you stand in the Sundered Fields.
local FACTION_GLYPH = { Concord = "★", Pact = "▼" }
local FACTION_COLOR = { Concord = Color3.fromRGB(255, 206, 96), Pact = Color3.fromRGB(184, 120, 255) }
local function warEnemy(p: Player): boolean
	if p == player or player:GetAttribute("OnlineZone") ~= "Sundered" or p:GetAttribute("OnlineZone") ~= "Sundered" then
		return false
	end
	local mine, theirs = player:GetAttribute("Faction"), p:GetAttribute("Faction")
	return FACTION_GLYPH[mine] ~= nil and FACTION_GLYPH[theirs] ~= nil and mine ~= theirs
end

local function refreshText(plate: Plate)
	local p = plate.Player
	local party = p ~= player and Nameplates.SameParty(p)
	local enemy = warEnemy(p)
	local title = p:GetAttribute("Title")
	plate.Title.Text = if typeof(title) == "string" then OnlineUi.EscapeRich(title) else ""
	local guildTag = p:GetAttribute("GuildTag") -- GuildService (ONLINE.md "Guilds and housing")
	local faction = p:GetAttribute("Faction")
	local glyph = if typeof(faction) == "string" and FACTION_GLYPH[faction] then `<font color="#{FACTION_COLOR[faction]:ToHex()}">{FACTION_GLYPH[faction]}</font> ` else ""
	plate.Name.Text = glyph .. OnlineUi.EscapeRich(heroName(p)) .. (if typeof(guildTag) == "string" and guildTag ~= "" then ` [{OnlineUi.EscapeRich(guildTag)}]` else "")
	plate.Name.TextColor3 = if enemy then COMBAT elseif party then PARTY elseif p == player then GOLD else Color3.fromRGB(240, 238, 250)
	local level = tonumber(p:GetAttribute("OnlineLevel"))
	-- endgame: the Paragon level beside the level (ParagonService's ParagonLevel attribute)
	local paragonLevel = tonumber(p:GetAttribute("ParagonLevel"))
	plate.Level.Text = if level then (if paragonLevel and paragonLevel > 0 then `{level} ◆{paragonLevel}` else tostring(level)) else "?"
	plate.LevelChip.Visible = level ~= nil
	local stroke = plate.LevelChip:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = if party then PARTY else OnlineUi.GoldDeep
	end
	plate.Accent.Visible = party
	plate.Bar.Visible = party or enemy
	plate.Combat.Visible = p:GetAttribute("Fighting") == true
end

local function refreshHealth(plate: Plate)
	if not plate.Bar.Visible then
		return
	end
	local model = plate.Model
	local maxHealth = math.max(tonumber(model:GetAttribute("MaxHealth")) or 1, 1)
	local health = math.clamp(tonumber(model:GetAttribute("Health")) or maxHealth, 0, maxHealth)
	local shield = math.max(tonumber(model:GetAttribute("Shield")) or 0, 0)
	local total = math.max(maxHealth, health + shield)
	plate.Fill.Size = UDim2.fromScale(health / total, 1)
	plate.Fill.BackgroundColor3 = if warEnemy(plate.Player) then COMBAT elseif health / maxHealth < 0.3 then Color3.fromRGB(240, 90, 70) else PARTY
	plate.Shield.Position = UDim2.fromScale(health / total, 0)
	plate.Shield.Size = UDim2.fromScale(shield / total, 1)
end

local function removePlate(p: Player)
	local plate = plates[p]
	if not plate then
		return
	end
	plates[p] = nil
	for _, connection in plate.Connections do
		connection:Disconnect()
	end
	plate.Billboard:Destroy()
end

local function buildPlate(p: Player, model: Model)
	local head = model:FindFirstChild("Head") or model:WaitForChild("Head", 5) or model:FindFirstChild("HumanoidRootPart")
	if not head or not head:IsA("BasePart") or p.Character ~= model or plates[p] then
		return
	end
	local billboard = UiKit.Create("BillboardGui", {
		Name = "Nameplate_" .. p.Name,
		Adornee = head,
		AlwaysOnTop = true,
		LightInfluence = 0,
		ResetOnSpawn = false,
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		SizeOffset = Vector2.new(0, 0.5),
		StudsOffset = Vector3.new(0, if p == player then SELF_OFFSET else OFFSET, 0),
		MaxDistance = 400,
	})
	local group = UiKit.Create("CanvasGroup", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = billboard,
	})
	local scale = UiKit.Create("UIScale", { Parent = group })
	local stack = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = group,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 2),
		}),
	})
	local title = UiKit.Label({
		Name = "Title",
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 13),
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0.35,
		RichText = true,
		Text = "",
		Parent = stack,
	})
	local row = UiKit.Create("Frame", {
		Name = "Row",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 20),
		BackgroundTransparency = 1,
		Parent = stack,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 5),
		}),
	})
	local combat = UiKit.Create("Frame", {
		Name = "Combat",
		LayoutOrder = 0,
		Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = Color3.fromRGB(60, 12, 10),
		Visible = false,
		Parent = row,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(COMBAT, 1.5) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "×",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = COMBAT,
		Parent = combat,
	})
	local chip = UiKit.Create("Frame", {
		Name = "LevelChip",
		LayoutOrder = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(20, 17),
		BackgroundColor3 = Color3.fromRGB(20, 16, 12),
		BackgroundTransparency = 0.15,
		Parent = row,
	}, {
		UiKit.Corner(5),
		UiKit.Stroke(OnlineUi.GoldDeep, 1),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }),
	})
	local level = UiKit.Label({
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = GOLD,
		Text = "",
		Parent = chip,
	})
	local name = UiKit.Label({
		Name = "HeroName",
		LayoutOrder = 2,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextStrokeTransparency = 0.25,
		TextStrokeColor3 = Color3.fromRGB(8, 6, 14),
		RichText = true,
		Text = "",
		Parent = row,
	})
	local accent = UiKit.Create("Frame", {
		Name = "PartyAccent",
		LayoutOrder = 3,
		Size = UDim2.fromOffset(8, 8),
		Rotation = 45,
		BackgroundColor3 = PARTY,
		Visible = false,
		Parent = row,
	}, { UiKit.Stroke(Color3.fromRGB(10, 40, 20), 1) })
	local bar = UiKit.Create("Frame", {
		Name = "Health",
		LayoutOrder = 3,
		Size = UDim2.fromOffset(104, 7),
		BackgroundColor3 = Color3.fromRGB(20, 18, 28),
		BorderSizePixel = 0,
		Visible = false,
		Parent = stack,
	}, { UiKit.Corner(3), UiKit.Stroke(Color3.fromRGB(0, 0, 0), 1) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = PARTY,
		BorderSizePixel = 0,
		Parent = bar,
	}, { UiKit.Corner(3) })
	local shield = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Color3.fromRGB(225, 235, 255),
		BorderSizePixel = 0,
		Parent = bar,
	})
	billboard.Parent = player:WaitForChild("PlayerGui")

	local plate: Plate = {
		Player = p,
		Model = model,
		Billboard = billboard,
		Group = group,
		Title = title,
		Level = level,
		LevelChip = chip,
		Name = name,
		Combat = combat,
		Accent = accent,
		Bar = bar,
		Fill = fill,
		Shield = shield,
		Scale = scale,
		Connections = {},
	}
	plates[p] = plate
	for _, attribute in { "Title", "OnlineHero", "OnlineLevel", "ParagonLevel", "PartyId", "Fighting", "GuildTag", "Faction", "OnlineZone" } do
		table.insert(plate.Connections, p:GetAttributeChangedSignal(attribute):Connect(function()
			refreshText(plate)
			refreshHealth(plate)
		end))
	end
	for _, attribute in { "Health", "MaxHealth", "Shield" } do
		table.insert(plate.Connections, model:GetAttributeChangedSignal(attribute):Connect(function()
			refreshHealth(plate)
		end))
	end
	refreshText(plate)
	refreshHealth(plate)
	refreshHealthBars(model)
end

local building: { [Player]: boolean } = {}

-- Creates / removes plates to match who should have one.
local function sync()
	for _, p in Players:GetPlayers() do
		local model = p.Character
		local plate = plates[p]
		if plate and (plate.Model ~= model or not wanted(p) or not plate.Billboard.Parent) then
			removePlate(p)
			plate = nil
		end
		if not plate and model and wanted(p) and not building[p] then
			building[p] = true
			task.spawn(function()
				pcall(buildPlate, p, model)
				building[p] = nil
			end)
		end
	end
	for p in plates do
		if p.Parent ~= Players then
			removePlate(p)
		end
	end
end

local function fadeFor(distance: number, range: { Start: number, End: number }): number
	if distance <= range.Start then
		return 0
	end
	return math.clamp((distance - range.Start) / (range.End - range.Start), 0, 1)
end

local function update()
	sync()
	local here = rootOf(player.Character)
	local town = inTown()
	for p, plate in plates do
		local root = rootOf(plate.Model)
		local distance = if here and root then (root.Position - here.Position).Magnitude else 0
		local party = p ~= player and Nameplates.SameParty(p)
		local range = if party then PARTY_FADE elseif town and p ~= player then TOWN_FADE else FADE
		local fade = fadeFor(distance, range)
		local health = tonumber(plate.Model:GetAttribute("Health"))
		local dead = health ~= nil and health <= 0
		-- settings window: Player Nameplates off (Gfx_Nameplates) hides every plate but party members'
		local hidden = player:GetAttribute("Gfx_Nameplates") == false and not party
		plate.Billboard.Enabled = fade < 0.99 and not dead and not hidden
		plate.Group.GroupTransparency = fade
		local declutter = town and not party and p ~= player
		plate.Scale.Scale = if declutter then 0.82 else 1
		plate.Title.Visible = not declutter and plate.Title.Text ~= ""
	end
end

function Nameplates.SetShowSelf(on: boolean)
	showSelf = on == true
	if started then
		sync()
	end
end

function Nameplates.ShowSelf(): boolean
	return showSelf
end

----------------------------------------------------------------------------------------------------
-- Bubble chat
----------------------------------------------------------------------------------------------------

local function styleChat()
	local ok, err = pcall(function()
		local bubble = TextChatService:FindFirstChildOfClass("BubbleChatConfiguration")
		if bubble then
			bubble.Enabled = true
			bubble.BackgroundColor3 = Color3.fromRGB(24, 21, 36)
			bubble.BackgroundTransparency = 0.08
			bubble.TextColor3 = Color3.fromRGB(240, 236, 226)
			bubble.FontFace = Font.fromEnum(Enum.Font.GothamMedium)
			bubble.TextSize = 17
			-- the world camera sits ~100 studs out: keep full bubbles that far, minimise past it
			bubble.MaxDistance = 240
			bubble.MinimizeDistance = 170
			bubble.VerticalStudsOffset = 3.4 -- over the nameplate
			bubble.LocalPlayerStudsOffset = Vector3.new(0, 1.2, 0)
			bubble.BubbleDuration = 14
			bubble.BubblesSpacing = 5
			bubble.MaxBubbles = 3
			bubble.TailVisible = true
			local corner = bubble:FindFirstChildOfClass("UICorner") or Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 10)
			corner.Parent = bubble
			local gradient = bubble:FindFirstChildOfClass("UIGradient")
			if gradient then
				gradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 146, 170))
				gradient.Rotation = 90
				gradient.Transparency = NumberSequence.new(0)
			end
			local padding = bubble:FindFirstChildOfClass("UIPadding")
			if padding then
				padding.PaddingLeft = UDim.new(0, 10)
				padding.PaddingRight = UDim.new(0, 10)
				padding.PaddingTop = UDim.new(0, 6)
				padding.PaddingBottom = UDim.new(0, 6)
			end
		end
		local window = TextChatService:FindFirstChildOfClass("ChatWindowConfiguration")
		if window then
			window.BackgroundColor3 = Color3.fromRGB(14, 12, 22)
			window.BackgroundTransparency = 0.35
			window.FontFace = Font.fromEnum(Enum.Font.GothamMedium)
		end
		local inputBar = TextChatService:FindFirstChildOfClass("ChatInputBarConfiguration")
		if inputBar then
			inputBar.BackgroundColor3 = Color3.fromRGB(22, 20, 34)
			inputBar.FontFace = Font.fromEnum(Enum.Font.GothamMedium)
		end
	end)
	if not ok then
		warn("[Online] Nameplates: bubble chat styling failed: " .. tostring(err))
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function Nameplates.Start()
	if started then
		return
	end
	started = true
	styleChat()
	local hb = healthBarController()
	if hb and type(hb.Suppressors) == "table" then
		table.insert(hb.Suppressors, suppress)
	end
	local function resync()
		sync()
		refreshHealthBars(nil)
	end
	OnlineClient.Changed:Connect(function(kind)
		if kind == "InWorld" or kind == "Zone" then
			resync()
		end
	end)
	local function refreshAll()
		for _, plate in plates do
			refreshText(plate)
			refreshHealth(plate)
		end
	end
	for _, attribute in { "PartyId", "Faction", "OnlineZone" } do -- Faction / OnlineZone: the war's enemy colours
		player:GetAttributeChangedSignal(attribute):Connect(refreshAll)
	end
	local function watch(p: Player)
		for _, attribute in { "InWorld", "OnlineZone" } do
			p:GetAttributeChangedSignal(attribute):Connect(resync)
		end
		p.CharacterAdded:Connect(function()
			task.defer(resync)
		end)
	end
	for _, p in Players:GetPlayers() do
		watch(p)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(removePlate)
	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated < UPDATE then
			return
		end
		accumulated = 0
		local ok, err = pcall(update)
		if not ok then
			warn("[Online] Nameplates update failed: " .. tostring(err))
		end
	end)
end

return Nameplates
