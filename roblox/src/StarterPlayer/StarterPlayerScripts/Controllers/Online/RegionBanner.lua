-- Pantheon Online (ONLINE.md "Wave 4", stream C): the region title card, MMO style.
--  * Walking into a region (Shared/Online/Regions.RegionAt) fades in its name ("SALT WELLS") between two gold rules,
--    its level range con-coloured against your level ("Level 2-4", Shared/Online/Leveling.Con of the range's top) and
--    its theme in small italics; it fades out after a few seconds.
--  * Danger: a region whose lowest level is 5+ above yours says "Dangerous: Level 12-14" in red and pulses a red
--    vignette at the screen edges.
--  * Towns (zone SafeZones): the town's name and "Sanctuary".
--  * Hysteresis (a region holds until you are HYSTERESIS studs past its edge) and a per-region cooldown keep the card
--    from flickering on borders; right after a zone change it waits for WorldHud's zone banner to clear.
-- API: RegionBanner.Start(), RegionBanner.Current() -> Region? (the region you are in), RegionBanner.Changed
--      Signal (region?, zoneId?)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Leveling = require(Shared:WaitForChild("Online"):WaitForChild("Leveling"))
local Regions = require(Shared:WaitForChild("Online"):WaitForChild("Regions"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local MapKit = require(script.Parent:WaitForChild("MapKit"))

local RegionBanner = {}
RegionBanner.Changed = Signal.new()

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local DANGER = Color3.fromRGB(255, 72, 60)
local SANCTUARY = Color3.fromRGB(150, 226, 160)

local UPDATE = 0.25
local HYSTERESIS = 10 -- studs past a region's edge before you have left it
local COOLDOWN = 25 -- seconds before the same region's card shows again
local HOLD = 3.6 -- seconds the card stays
local ZONE_BANNER_GAP = 4.2 -- seconds after a zone change (WorldHud's zone banner) before a region card
local DANGER_GAP = 5 -- levels above you (region minimum) that count as dangerous

local gui: ScreenGui
local card: Frame
local title: TextLabel
local levelLabel: TextLabel
local themeLabel: TextLabel
local rules: { Frame } = {}
local vignette: Frame

local current: any = nil -- the region you are in
local currentTown: any = nil
local currentZone: string? = nil
local lastShown: { [string]: number } = {}
local zoneChangedAt = -math.huge
local token = 0
local pulseToken = 0
local started = false

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function heroLevel(): number
	local level = tonumber(player:GetAttribute("OnlineLevel"))
	if level then
		return level
	end
	local character = OnlineClient.Get("Character")
	return type(character) == "table" and tonumber(character.Level) or 1
end

-- string.upper that also raises the accented letters zone names use (string.upper is byte-wise)
local ACCENTS = { ["ō"] = "Ō", ["ū"] = "Ū", ["ā"] = "Ā", ["é"] = "É", ["è"] = "È", ["í"] = "Í", ["ó"] = "Ó" }
local function upper(text: string): string
	local out = string.upper(text)
	for lower, raised in ACCENTS do
		out = string.gsub(out, lower, raised)
	end
	return out
end

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

----------------------------------------------------------------------------------------------------
-- The card
----------------------------------------------------------------------------------------------------

local function hideCard(myToken: number)
	if myToken ~= token then
		return
	end
	local info = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	TweenService:Create(title, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	TweenService:Create(levelLabel, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	TweenService:Create(themeLabel, info, { TextTransparency = 1 }):Play()
	for _, rule in rules do
		TweenService:Create(rule, info, { BackgroundTransparency = 1 }):Play()
	end
	task.delay(1, function()
		if myToken == token then
			card.Visible = false
		end
	end)
end

local function showCard(name: string, sub: string, subColor: Color3, theme: string?)
	-- a boss name card (Cutscene) is up in the same spot: show the zone card once it has gone
	local busyUntil = tonumber(Players.LocalPlayer:GetAttribute("BossCardUntil")) or 0
	if busyUntil > os.clock() then
		token += 1
		local waitToken = token
		task.delay(busyUntil - os.clock(), function()
			if token == waitToken then
				showCard(name, sub, subColor, theme)
			end
		end)
		return
	end
	token += 1
	local myToken = token
	title.Text = upper(name)
	levelLabel.Text = sub
	levelLabel.TextColor3 = subColor
	themeLabel.Text = theme or ""
	card.Visible = true
	card.Position = UDim2.new(0.5, 0, 0.29, 10)
	title.TextTransparency = 1
	title.TextStrokeTransparency = 1
	levelLabel.TextTransparency = 1
	levelLabel.TextStrokeTransparency = 1
	themeLabel.TextTransparency = 1
	TweenService:Create(card, TweenInfo.new(1.1, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = UDim2.fromScale(0.5, 0.29) }):Play()
	TweenService:Create(title, TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { TextTransparency = 0, TextStrokeTransparency = 0.55 }):Play()
	TweenService:Create(levelLabel, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.35), { TextTransparency = 0, TextStrokeTransparency = 0.5 }):Play()
	TweenService:Create(themeLabel, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.6), { TextTransparency = 0.15 }):Play()
	for _, rule in rules do
		rule.BackgroundTransparency = 0.2
		rule.Size = UDim2.fromOffset(0, 1)
		TweenService:Create(rule, TweenInfo.new(1.2, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.15), { Size = UDim2.fromOffset(150, 1) }):Play()
	end
	task.delay(HOLD, hideCard, myToken)
end

-- Three slow red pulses at the screen edges.
local function pulseDanger()
	pulseToken += 1
	local myToken = pulseToken
	vignette.Visible = true
	task.spawn(function()
		for _ = 1, 3 do
			if myToken ~= pulseToken then
				return
			end
			for _, edge in vignette:GetChildren() do
				if edge:IsA("Frame") then
					TweenService:Create(edge, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), { BackgroundTransparency = 0.25 }):Play()
				end
			end
			task.wait(0.6)
			for _, edge in vignette:GetChildren() do
				if edge:IsA("Frame") then
					TweenService:Create(edge, TweenInfo.new(0.75, Enum.EasingStyle.Sine, Enum.EasingDirection.In), { BackgroundTransparency = 1 }):Play()
				end
			end
			task.wait(0.8)
		end
		if myToken == pulseToken then
			vignette.Visible = false
		end
	end)
end

local function announceRegion(region: any)
	local level = heroLevel()
	local con = Leveling.Con(region.LevelMax, level)
	local levelText = Regions.LevelText(region)
	if region.LevelMin - level >= DANGER_GAP then
		showCard(region.Name, `Dangerous: {levelText}`, DANGER, region.Theme)
		pulseDanger()
	else
		showCard(region.Name, levelText, Leveling.ConColor(con), region.Theme)
	end
end

local function announce(key: string, fn: () -> ())
	local now = os.clock()
	if lastShown[key] and now - lastShown[key] < COOLDOWN then
		return
	end
	lastShown[key] = now
	local wait = zoneChangedAt + ZONE_BANNER_GAP - now
	if wait > 0 then
		local myZone = currentZone
		task.delay(wait, function()
			-- still there?
			if currentZone == myZone then
				fn()
			end
		end)
	else
		fn()
	end
end

----------------------------------------------------------------------------------------------------
-- Tracking
----------------------------------------------------------------------------------------------------

local function stillInside(region: any, here: Vector3): boolean
	local d = (Vector3.new(here.X, 0, here.Z) - region.Center).Magnitude
	return d <= region.Radius + HYSTERESIS
end

local function update()
	if player:GetAttribute("InWorld") ~= true then
		if current or currentTown then
			current, currentTown = nil, nil
			RegionBanner.Changed:Fire(nil, nil)
		end
		currentZone = nil
		return
	end
	local zoneId = MapKit.CurrentZoneId()
	local root = rootPart()
	if not zoneId or not root then
		return
	end
	if zoneId ~= currentZone then
		currentZone = zoneId
		current, currentTown = nil, nil
		zoneChangedAt = os.clock()
	end
	local here = MapKit.ToLocal(zoneId, root.Position)

	-- towns
	local town = Regions.TownAt(zoneId, here)
	if town ~= currentTown then
		currentTown = town
		if town then
			local key = `{zoneId}:town:{tostring(town.Id or town.Name)}`
			announce(key, function()
				showCard(tostring(town.Name or "Sanctuary"), "Sanctuary", SANCTUARY, nil)
			end)
		end
	end

	-- regions (with hysteresis: keep the current one until you are clear of it, unless a smaller one takes over)
	local candidate = Regions.RegionAt(zoneId, here)
	if candidate == nil and current and not town and stillInside(current, here) then
		candidate = current
	end
	if candidate ~= current then
		current = candidate
		RegionBanner.Changed:Fire(candidate, zoneId)
		if candidate then
			announce(`{zoneId}:{candidate.Id}`, function()
				if current == candidate then
					announceRegion(candidate)
				end
			end)
		end
	end
end

function RegionBanner.Current(): any
	return current
end

----------------------------------------------------------------------------------------------------
-- Build
----------------------------------------------------------------------------------------------------

local function build()
	gui = OnlineUi.Gui("OnlineRegionBanner", 24)
	card = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.29),
		Size = UDim2.fromOffset(640, 96),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	title = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 44),
		Text = "",
		Font = MapKit.LabelFont,
		TextSize = 38,
		TextColor3 = Color3.fromRGB(255, 240, 206),
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 1,
		TextTransparency = 1,
		Parent = card,
	})
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 250, 230), Color3.fromRGB(240, 196, 100)),
		Rotation = 90,
		Parent = title,
	})
	-- thin gold rules either side of the level line, each ending in a small diamond
	for i, side in { -1, 1 } do
		local rule = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
			Position = UDim2.new(0.5, side * 78, 0, 56),
			Size = UDim2.fromOffset(150, 1),
			BackgroundColor3 = GOLD,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Parent = card,
		})
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new(if side < 0 then 1 else 0, if side < 0 then 0 else 1),
			Parent = rule,
		})
		rules[i] = rule
	end
	levelLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 47),
		Size = UDim2.fromOffset(150, 18),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = GOLD,
		TextStrokeColor3 = Color3.new(0, 0, 0),
		TextStrokeTransparency = 1,
		TextTransparency = 1,
		Parent = card,
	})
	themeLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 68),
		Size = UDim2.new(1, 0, 0, 18),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(226, 214, 190),
		TextTransparency = 1,
		Parent = card,
	})

	-- the danger vignette: four edge bands, red fading inward
	vignette = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 0,
		Parent = gui,
	})
	local edges = {
		{ UDim2.fromScale(0, 0), UDim2.new(1, 0, 0.16, 0), 90 }, -- top: transparent toward the bottom
		{ UDim2.fromScale(0, 0.84), UDim2.new(1, 0, 0.16, 0), -90 },
		{ UDim2.fromScale(0, 0), UDim2.new(0.12, 0, 1, 0), 0 },
		{ UDim2.fromScale(0.88, 0), UDim2.new(0.12, 0, 1, 0), 180 },
	}
	for _, e in edges do
		local edge = UiKit.Create("Frame", {
			Position = e[1],
			Size = e[2],
			BackgroundColor3 = Color3.fromRGB(200, 20, 16),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Parent = vignette,
		})
		UiKit.Create("UIGradient", {
			Rotation = e[3],
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) }),
			Parent = edge,
		})
	end
end

function RegionBanner.Start()
	if started then
		return
	end
	started = true
	build()
	local lastZoneEvent: string? = nil
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		local id = if kind == "Zone" and type(data) == "table" then data.ZoneId else nil
		if id ~= nil and id ~= lastZoneEvent then
			lastZoneEvent = id
			zoneChangedAt = os.clock()
		end
	end)
	task.spawn(function()
		while true do
			local ok, err = pcall(update)
			if not ok then
				warn("[RegionBanner]", err)
				task.wait(5)
			end
			task.wait(UPDATE)
		end
	end)
end

return RegionBanner
