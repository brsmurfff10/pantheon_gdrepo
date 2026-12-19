-- Pantheon Online (ONLINE.md "Client"): the in-world HUD.
--  * XP bar under the ability bar (CombatHUD's row is nudged up a little while in the world to make room), with the
--    level badge; hover shows xp / xpToNext.
--  * "XpGain" floaters (at the kill when the event has a Position, else over the bar), "LevelUp" burst at the
--    character + a LEVEL n banner, the zone banner on "Zone" (name + level range), and the "Toast" feed (right side).
--  * M (in the world) toggles the world map (Controllers/Online/MapUi). The game menu's own M is shadowed by a
--    ContextActionService binding while in the world.
--  * Arena-only screens (MatchUI, VsMatchUI, Scoreboard, LobbyUI, Spectate) stay disabled while in the world.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local WorldHud = {}

local player = Players.LocalPlayer

local BAR_WIDTH = 6 * 58 + 5 * 8 -- HudController's ability row
local BAR_HEIGHT = 8
local HUD_LIFT = 16 -- pixels CombatHUD's row moves up while in the world (before scale)
local TOAST_TIME = 4.5
local TOAST_MAX = 5
local MAP_ACTION = "OnlineWaypointMap"
local HIDDEN_SCREENS = { "MatchUI", "VsMatchUI", "Scoreboard", "LobbyUI", "Spectate" }
local TOAST_COLORS = {
	Info = Theme.Text,
	Warn = Theme.Warning,
	Loot = OnlineUi.RarityColors.Legendary,
	Level = GOLD,
}

local gui: ScreenGui
local barRoot: Frame
local barScale: UIScale
local barFill: Frame
local barGain: Frame
local barText: TextLabel
local badgeText: TextLabel
local bannerRoot: Frame
local bannerTitle: TextLabel
local bannerSub: TextLabel
local levelRoot: Frame
local levelTitle: TextLabel
local levelSub: TextLabel
local toastList: Frame
local hovering = false
local inWorld = false
local lastZoneId: any = nil
local bannerToken = 0
local levelToken = 0
local toastOrder = 0
local mapBound = false
local hudRootBase: UDim2? = nil
local touchBar: Frame

----------------------------------------------------------------------------------------------------
-- XP bar
----------------------------------------------------------------------------------------------------

local function character(): any
	return OnlineClient.Get("Character") or {}
end

local function xpNumbers(): (number, number, number)
	local c = character()
	return tonumber(c.Xp) or 0, tonumber(c.XpToNext) or 0, tonumber(c.Level) or tonumber(player:GetAttribute("OnlineLevel")) or 1
end

local function refreshBar(animate: boolean?)
	local xp, toNext, level = xpNumbers()
	-- endgame: at the level cap the bar shows Paragon XP (ParagonService's player attributes)
	local paragonLevel = tonumber(player:GetAttribute("ParagonLevel")) or 0
	local paragonNext = tonumber(player:GetAttribute("ParagonNext")) or 0
	local atCap = tonumber(character().XpToNext) == 0 and paragonNext > 0
	if atCap then
		xp, toNext = tonumber(player:GetAttribute("ParagonXp")) or 0, paragonNext
	end
	local ratio = if toNext > 0 then math.clamp(xp / toNext, 0, 1) else 1
	badgeText.Text = tostring(level)
	if animate then
		-- the gain shows as a bright segment first, then the fill catches up
		barGain.Size = UDim2.fromScale(ratio, 1)
		TweenService:Create(barFill, TweenInfo.new(0.6, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.15), { Size = UDim2.fromScale(ratio, 1) }):Play()
	else
		barGain.Size = UDim2.fromScale(ratio, 1)
		barFill.Size = UDim2.fromScale(ratio, 1)
	end
	barText.Text = if atCap
		then string.format("LEVEL %d   ·   PARAGON %d   ·   %s / %s XP   (%d%%)", level, paragonLevel, OnlineUi.Commas(xp), OnlineUi.Commas(toNext), math.floor(ratio * 100))
		elseif toNext > 0
		then string.format("LEVEL %d   ·   %s / %s XP   (%d%%)", level, OnlineUi.Commas(xp), OnlineUi.Commas(toNext), math.floor(ratio * 100))
		else string.format("LEVEL %d   ·   MAX", level)
end

local function combatHudRoot(): GuiObject?
	local playerGui = player:FindFirstChild("PlayerGui")
	local hud = playerGui and playerGui:FindFirstChild("CombatHUD")
	local root = hud and hud:FindFirstChild("Root")
	return if root and root:IsA("GuiObject") then root else nil
end

-- CombatHUD's root keeps its built Position otherwise; only its offset is lifted, and restored on leaving.
local function liftCombatHud(lift: boolean)
	local root = combatHudRoot()
	if not root then
		return
	end
	if not hudRootBase then
		hudRootBase = root.Position
	end
	local base = hudRootBase :: UDim2
	root.Position = if lift then base - UDim2.fromOffset(0, math.floor(HUD_LIFT * barScale.Scale + 0.5)) else base
end

local function buildBar()
	barRoot = UiKit.Create("Frame", {
		Name = "XpBar",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.fromOffset(BAR_WIDTH, BAR_HEIGHT),
		BackgroundColor3 = Color3.fromRGB(10, 8, 6),
		BackgroundTransparency = 0.15,
		Visible = false,
		Active = true,
		Parent = gui,
	}, { UiKit.Corner(2) })
	OnlineUi.Ornament.MetalStroke(barRoot, OnlineUi.GoldDeep, 1.5, 0.1)
	barScale = UiKit.Create("UIScale", { Parent = barRoot })
	barGain = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Color3.fromRGB(255, 244, 200),
		BorderSizePixel = 0,
		Parent = barRoot,
	}, { UiKit.Corner(2) })
	barFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = barRoot,
	}, {
		UiKit.Corner(2),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(OnlineUi.GoldDeep, Color3.fromRGB(255, 226, 140)) }),
	})
	-- a gloss line along the top of the fill
	UiKit.Create("Frame", {
		Name = "Gloss",
		Position = UDim2.fromOffset(0, 1),
		Size = UDim2.new(1, 0, 0, 2),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		Parent = barFill,
	})
	-- quarter ticks
	for index = 1, 3 do
		UiKit.Create("Frame", {
			Position = UDim2.fromScale(index / 4, 0),
			Size = UDim2.new(0, 1, 1, 0),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.5,
			BorderSizePixel = 0,
			ZIndex = 2,
			Parent = barRoot,
		})
	end
	-- level badge on the left end
	local badge = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0, -6, 0.5, -2),
		Size = UDim2.fromOffset(26, 26),
		BackgroundColor3 = Color3.fromRGB(40, 30, 24),
		Rotation = 45,
		ZIndex = 3,
		Parent = barRoot,
	}, { UiKit.Corner(2), UiKit.Create("UIGradient", { Color = OnlineUi.Ornament.Bevel, Rotation = 90 }) })
	OnlineUi.Ornament.MetalStroke(badge, GOLD, 2)
	badgeText = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1.3, 1.3),
		Rotation = -45,
		Text = "1",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		ZIndex = 4,
		Parent = badge,
	})
	badgeText.FontFace = OnlineUi.Display
	barText = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, -6),
		Size = UDim2.fromOffset(BAR_WIDTH, 16),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0.25,
		TextTransparency = 1,
		TextStrokeColor3 = OnlineUi.Ink,
		ZIndex = 5,
		Parent = barRoot,
	})
	local function setHover(on: boolean)
		hovering = on
		TweenService:Create(barText, OnlineUi.FAST, { TextTransparency = if on then 0 else 1, TextStrokeTransparency = if on then 0.25 else 1 }):Play()
	end
	barRoot.MouseEnter:Connect(function()
		setHover(true)
	end)
	barRoot.MouseLeave:Connect(function()
		setHover(false)
	end)
	badge.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			setHover(not hovering)
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Floaters, banners, toasts
----------------------------------------------------------------------------------------------------

-- (polish step 8) kill XP: one floater per burst of kills. Kills within XP_MERGE seconds and XP_MERGE_RANGE studs add
-- into the floater already rising (it re-pops), so an AoE wipe shows "+240 XP" once instead of a stack over the hero.
-- It floats a little higher than the damage numbers, in the Xp token colour, and is small.
local XP_MERGE = 0.7
local XP_MERGE_RANGE = 30
local lastXp: { Amount: number, At: number, Position: Vector3, Label: TextLabel, Scale: UIScale, Anchor: BasePart, Token: number }? = nil

local function xpFloater(amount: number, position: Vector3?)
	local text = string.format("+%s XP", OnlineUi.Commas(amount))
	if position then
		local now = os.clock()
		local last = lastXp
		if last and last.Anchor.Parent and now - last.At < XP_MERGE and (last.Position - position).Magnitude < XP_MERGE_RANGE then
			last.Amount += amount
			last.At = now
			last.Label.Text = string.format("+%s XP", OnlineUi.Commas(last.Amount))
			last.Scale.Scale = 1.25
			TweenService:Create(last.Scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
			return
		end
		local anchor = Instance.new("Part")
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.CFrame = CFrame.new(position + Vector3.new(0, 5, 0))
		anchor.Parent = workspace
		local billboard = UiKit.Create("BillboardGui", {
			Adornee = anchor,
			Size = UDim2.fromOffset(140, 26),
			AlwaysOnTop = true,
			LightInfluence = 0,
			Parent = anchor,
		})
		local label = UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = text,
			Font = Enum.Font.GothamBlack,
			TextSize = OnlineUi.TextSize.Label,
			TextColor3 = OnlineUi.Xp,
			TextStrokeColor3 = OnlineUi.Ink,
			TextStrokeTransparency = 0.2,
			Parent = billboard,
		})
		local scale = Instance.new("UIScale")
		scale.Scale = 0.6
		scale.Parent = label
		TweenService:Create(scale, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		local token = (if last then last.Token else 0) + 1
		lastXp = { Amount = amount, At = now, Position = position, Label = label, Scale = scale, Anchor = anchor, Token = token }
		TweenService:Create(billboard, TweenInfo.new(1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { StudsOffsetWorldSpace = Vector3.new(0, 3, 0) }):Play()
		task.spawn(function()
			-- fade once no kill has added in for a moment
			while lastXp and lastXp.Token == token and os.clock() - lastXp.At < XP_MERGE do
				task.wait(0.1)
			end
			TweenService:Create(label, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.4), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			task.wait(0.95)
			anchor:Destroy()
		end)
		return
	end
	local label = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, -8),
		Size = UDim2.fromOffset(160, 18),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 0.25,
		ZIndex = 6,
		Parent = barRoot,
	})
	TweenService:Create(label, TweenInfo.new(1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = UDim2.new(0.5, 0, 0, -34), TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(1.05, function()
		label:Destroy()
	end)
end

local function showZoneBanner(name: string, sub: string)
	bannerToken += 1
	local token = bannerToken
	bannerTitle.Text = string.upper(name)
	bannerSub.Text = sub
	bannerRoot.Visible = true
	bannerTitle.TextTransparency = 1
	bannerSub.TextTransparency = 1
	bannerTitle.TextStrokeTransparency = 1
	bannerRoot.Position = UDim2.new(0.5, 0, 0.2, 12)
	TweenService:Create(bannerRoot, TweenInfo.new(0.9, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = UDim2.fromScale(0.5, 0.2) }):Play()
	TweenService:Create(bannerTitle, TweenInfo.new(0.9), { TextTransparency = 0, TextStrokeTransparency = 0.4 }):Play()
	TweenService:Create(bannerSub, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.3), { TextTransparency = 0 }):Play()
	for _, rule in bannerRoot:GetChildren() do
		if rule:IsA("Frame") then
			rule.Size = UDim2.fromOffset(0, 2)
			TweenService:Create(rule, TweenInfo.new(1, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.2), { Size = UDim2.fromOffset(180, 2) }):Play()
		end
	end
	OnlineUi.Sound("door")
	task.delay(4, function()
		if token ~= bannerToken then
			return
		end
		TweenService:Create(bannerTitle, TweenInfo.new(0.8), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		local fade = TweenService:Create(bannerSub, TweenInfo.new(0.8), { TextTransparency = 1 })
		fade:Play()
		fade.Completed:Wait()
		if token == bannerToken then
			bannerRoot.Visible = false
		end
	end)
end

local function buildBanners()
	bannerRoot = UiKit.Create("Frame", {
		Name = "ZoneBanner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.2),
		Size = UDim2.fromOffset(700, 90),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(bannerRoot, 820)
	bannerTitle = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 52),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 44,
		TextColor3 = Color3.fromRGB(255, 236, 196),
		TextStrokeColor3 = OnlineUi.Ink,
		Parent = bannerRoot,
	})
	bannerTitle.FontFace = OnlineUi.Ornament.DisplayHeavy
	bannerSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 62),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = GOLD,
		Parent = bannerRoot,
	})
	for _, side in { -1, 1 } do
		local rule = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
			Position = UDim2.new(0.5, side * 110, 0, 72),
			Size = UDim2.fromOffset(180, 2),
			BackgroundColor3 = GOLD,
			BorderSizePixel = 0,
			Parent = bannerRoot,
		}, {
			UiKit.Create("UIGradient", {
				Transparency = NumberSequence.new(if side < 0 then 1 else 0, if side < 0 then 0 else 1),
			}),
		})
		-- a diamond capping the rule's inner end (it rides along as the rule grows)
		OnlineUi.Ornament.Diamond(rule, 7, UDim2.new(if side < 0 then 1 else 0, side * -4, 0.5, 0), GOLD)
	end

	levelRoot = UiKit.Create("Frame", {
		Name = "LevelUp",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.24), -- the upper band, clear of the hero at the centre
		Size = UDim2.fromOffset(520, 130),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(levelRoot, 820)
	-- rays behind the title
	local rays = UiKit.Create("Frame", {
		Name = "Rays",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(300, 300),
		BackgroundTransparency = 1,
		Parent = levelRoot,
	})
	for index = 0, 11 do
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(6, 300),
			Rotation = index * 15,
			BackgroundColor3 = GOLD,
			BackgroundTransparency = 0.5,
			BorderSizePixel = 0,
			Parent = rays,
		}, {
			UiKit.Create("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.2),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
	end
	levelTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, 0, 0, 64),
		Text = "LEVEL 2",
		Font = Enum.Font.GothamBlack,
		TextSize = 58,
		TextColor3 = GOLD,
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 0.1,
		Parent = levelRoot,
	})
	OnlineUi.Ornament.GoldText(levelTitle)
	levelTitle.FontFace = OnlineUi.Ornament.DisplayHeavy
	levelTitle.TextStrokeTransparency = 0.1
	levelSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 88),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Theme.Text,
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 0.3,
		Parent = levelRoot,
	})
end

local function levelUp(data: any)
	local level = tonumber(data.Level) or select(3, xpNumbers())
	levelToken += 1
	local token = levelToken
	levelTitle.Text = string.format("LEVEL %d", level)
	local power = tonumber(character().Power)
	levelSub.Text = if power then string.format("Health and damage ×%.2f", power) else "You grow stronger"
	levelRoot.Visible = true
	local scale = levelRoot:FindFirstChildOfClass("UIScale")
	local base = if scale then scale.Scale else 1
	if scale then
		scale.Scale = base * 0.6
		TweenService:Create(scale, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = base }):Play()
	end
	levelTitle.TextTransparency = 0
	levelSub.TextTransparency = 0
	local rays = levelRoot:FindFirstChild("Rays") :: Frame
	rays.Rotation = 0
	TweenService:Create(rays, TweenInfo.new(3.5, Enum.EasingStyle.Linear), { Rotation = 40 }):Play()
	for _, ray in rays:GetChildren() do
		if ray:IsA("Frame") then
			ray.BackgroundTransparency = 0.4
		end
	end
	OnlineUi.Sound("victory")
	-- the burst at the character
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		local position = root.Position
		pcall(function()
			local Controllers = script.Parent.Parent
			local ToonFx = require(Controllers:WaitForChild("ToonFx"))
			local GlowFx = require(Controllers:WaitForChild("GlowFx"))
			local floor = position - Vector3.new(0, 2.8, 0)
			ToonFx.Shockwave(floor, GOLD, 16, 0.7)
			ToonFx.Starburst(position, Color3.fromRGB(255, 230, 150), 6, 0.6, 14)
			GlowFx.Nova(position, GOLD, 9, Color3.fromRGB(120, 80, 20))
		end)
	end
	-- bar: fill to the end, then restart from the new level's progress
	barFill.Size = UDim2.fromScale(1, 1)
	barGain.Size = UDim2.fromScale(1, 1)
	task.delay(0.6, function()
		refreshBar(true)
	end)
	task.delay(3, function()
		if token ~= levelToken then
			return
		end
		TweenService:Create(levelTitle, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		TweenService:Create(levelSub, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		for _, ray in rays:GetChildren() do
			if ray:IsA("Frame") then
				TweenService:Create(ray, TweenInfo.new(0.6), { BackgroundTransparency = 1 }):Play()
			end
		end
		task.wait(0.65)
		if token == levelToken then
			levelRoot.Visible = false
			levelTitle.TextStrokeTransparency = 0.1
			levelSub.TextStrokeTransparency = 0.3
		end
	end)
end

local function toast(text: string, kind: string?)
	if text == "" then
		return
	end
	toastOrder += 1
	local color = TOAST_COLORS[kind or "Info"] or Theme.Text
	local row = UiKit.Create("Frame", {
		LayoutOrder = toastOrder,
		Size = UDim2.fromOffset(340, 34),
		BackgroundColor3 = Color3.fromRGB(26, 20, 18),
		BackgroundTransparency = 0.2,
		Parent = toastList,
	}, {
		UiKit.Corner(2),
		-- a banner strip: solid behind the accent, thinning out to the right
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 0.55) }),
		}),
	})
	local accent = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(0, 3, 1, -12),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = row,
	})
	local label = UiKit.Label({
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -22, 1, 0),
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = color,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	-- oldest go first when the feed is full
	local rows = {}
	for _, child in toastList:GetChildren() do
		if child:IsA("Frame") then
			table.insert(rows, child)
		end
	end
	table.sort(rows, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for index = 1, #rows - TOAST_MAX do
		rows[index]:Destroy()
	end
	label.Position = UDim2.fromOffset(40, 0)
	TweenService:Create(label, OnlineUi.FAST, { Position = UDim2.fromOffset(14, 0) }):Play()
	if kind == "Level" or kind == "Loot" then
		OnlineUi.Sound("ui_aspect")
	end
	task.delay(TOAST_TIME, function()
		if not row.Parent then
			return
		end
		TweenService:Create(row, OnlineUi.FADE, { BackgroundTransparency = 1 }):Play()
		TweenService:Create(label, OnlineUi.FADE, { TextTransparency = 1 }):Play()
		TweenService:Create(accent, OnlineUi.FADE, { BackgroundTransparency = 1 }):Play()
		task.wait(0.32)
		row:Destroy()
	end)
end

local function buildToasts()
	local holder = UiKit.Create("Frame", {
		Name = "Toasts",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -18, 1, -150),
		Size = UDim2.fromOffset(340, TOAST_MAX * 40),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	UiKit.AutoScale(holder, 820)
	toastList = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = holder,
	}, {
		UiKit.Create("UIListLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			Padding = UDim.new(0, 6),
		}),
	})
end

----------------------------------------------------------------------------------------------------
-- World map (MapUi)
----------------------------------------------------------------------------------------------------

-- The world map is Controllers/Online/MapUi (wave 2); this HUD keeps the M binding and the touch MAP button.
local mapModule: any = nil
local function toggleMap(open: boolean?)
	if mapModule == nil then
		local module = script.Parent:FindFirstChild("MapUi")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		mapModule = if ok and type(result) == "table" then result else false
	end
	if mapModule and type(mapModule.Toggle) == "function" then
		mapModule.Toggle(open)
	end
end

local function closeMap()
	if mapModule then
		toggleMap(false)
	end
end

local function mapAction(_name: string, state: Enum.UserInputState, input: InputObject)
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Sink
	end
	if not OnlineUi.KeysAllowed(input, false) then
		return Enum.ContextActionResult.Pass
	end
	toggleMap()
	return Enum.ContextActionResult.Sink
end

-- While in the world M is the map: bound above everything so the game menu's M handler sees it as processed.
local function setMapBound(bound: boolean)
	if bound == mapBound then
		return
	end
	mapBound = bound
	if bound then
		ContextActionService:BindActionAtPriority(MAP_ACTION, mapAction, false, Enum.ContextActionPriority.High.Value + 50, Keybinds.Get(player, "Map"))
	else
		ContextActionService:UnbindAction(MAP_ACTION)
	end
end
-- the Map key is rebindable (settings window): rebind on change
player:GetAttributeChangedSignal(Keybinds.AttributeName("Map")):Connect(function()
	if mapBound then
		setMapBound(false)
		setMapBound(true)
	end
end)

----------------------------------------------------------------------------------------------------
-- Touch buttons (phones have no I / C / M / Z keys)
----------------------------------------------------------------------------------------------------

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	local ok, result = false, nil
	if module then
		ok, result = pcall(require, module)
	end
	return if ok and type(result) == "table" then result else nil
end

local function buildTouchBar()
	touchBar = UiKit.Create("Frame", {
		Name = "TouchButtons",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 64), -- under the MENU button
		Size = UDim2.fromOffset(52, 4 * 58),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })
	UiKit.AutoScale(touchBar, 820)
	local entries = {
		{ "BAG", function()
			local inventory = sibling("InventoryUi")
			if inventory then
				inventory.ToggleInventory()
			end
		end },
		{ "HERO", function()
			local inventory = sibling("InventoryUi")
			if inventory then
				inventory.ToggleSheet()
			end
		end },
		{ "MAP", function()
			toggleMap()
		end },
		{ "LOOT", function()
			local loot = sibling("LootController")
			if loot and loot.PickupNearest then
				loot.PickupNearest()
			end
		end },
	}
	for index, entry in entries do
		UiKit.Button({
			LayoutOrder = index,
			Size = UDim2.fromOffset(52, 52),
			Text = entry[1],
			TextSize = 12,
			BackgroundColor3 = Color3.fromRGB(16, 14, 26),
			BackgroundTransparency = 0.15,
			TextColor3 = GOLD,
			Parent = touchBar,
		}, entry[2])
	end
end

----------------------------------------------------------------------------------------------------
-- World mode
----------------------------------------------------------------------------------------------------

local guarded: { [Instance]: boolean } = {}

local function guardScreens()
	local playerGui = player:FindFirstChild("PlayerGui")
	if not playerGui then
		return
	end
	for _, name in HIDDEN_SCREENS do
		local screen = playerGui:FindFirstChild(name)
		if screen and screen:IsA("ScreenGui") then
			if not guarded[screen] then
				guarded[screen] = true
				screen:GetPropertyChangedSignal("Enabled"):Connect(function()
					if inWorld and screen.Enabled then
						screen.Enabled = false
					end
				end)
			end
			if inWorld and screen.Enabled then
				screen.Enabled = false
			end
		end
	end
end

local function setWorld(now: boolean)
	inWorld = now
	barRoot.Visible = now
	-- superseded by Online/TouchHud (ONLINE.md "Launch readiness"); kept only when TouchHud is missing
	touchBar.Visible = now and UserInputService.TouchEnabled and script.Parent:FindFirstChild("TouchHud") == nil
	liftCombatHud(now)
	setMapBound(now)
	if now then
		guardScreens()
		refreshBar(false)
	else
		closeMap()
		lastZoneId = nil
		bannerRoot.Visible = false
		levelRoot.Visible = false
		for _, child in toastList:GetChildren() do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
	end
end

local function onZone(data: any)
	if not inWorld then
		return
	end
	if data.ZoneId ~= lastZoneId then
		lastZoneId = data.ZoneId
		local sub = if data.LevelMin then string.format("Level %s–%s", tostring(data.LevelMin), tostring(data.LevelMax or data.LevelMin)) else ""
		showZoneBanner(tostring(data.Name or data.ZoneId or ""), sub)
	end
end

function WorldHud.Toast(text: string, kind: string?)
	if gui then
		toast(text, kind)
	end
end

function WorldHud.ToggleMap(open: boolean?)
	if gui and inWorld then
		toggleMap(open)
	end
end

function WorldHud.Start()
	gui = OnlineUi.Gui("OnlineHud", 6) -- just over CombatHUD (5)
	buildBar()
	buildBanners()
	buildToasts()
	buildTouchBar()

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "InWorld" then
			setWorld(data == true)
			local zone = OnlineClient.Get("Zone")
			if data == true and type(zone) == "table" then
				onZone(zone)
			end
		elseif kind == "Character" then
			refreshBar(true)
		elseif kind == "XpGain" then
			local amount = tonumber(data.Amount)
			if inWorld and amount and amount > 0 then
				xpFloater(amount, if typeof(data.Position) == "Vector3" then data.Position else nil)
				refreshBar(true)
			end
		elseif kind == "LevelUp" then
			if inWorld then
				levelUp(data)
			end
		elseif kind == "Zone" then
			onZone(data)
		elseif kind == "Toast" then
			if typeof(data.Text) == "string" then
				toast(data.Text, data.Kind)
			end
		end
	end)
	player:GetAttributeChangedSignal("OnlineLevel"):Connect(function()
		if inWorld then
			refreshBar(false)
		end
	end)
	-- endgame: Paragon XP fills the bar at the level cap (ParagonService)
	player:GetAttributeChangedSignal("ParagonXp"):Connect(function()
		if inWorld then
			refreshBar(true)
		end
	end)

	-- per frame: the bar follows the HUD's scale
	RunService.RenderStepped:Connect(function()
		if not inWorld then
			return
		end
		local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
		local scale = math.clamp(viewport.Y / 820, 0.7, 1.25)
		if math.abs(barScale.Scale - scale) > 1e-3 then
			barScale.Scale = scale
			liftCombatHud(true)
		end
	end)
	-- arena screens built after us (they start in ClientMain's order) are caught when they first toggle
	player.PlayerGui.ChildAdded:Connect(function()
		if inWorld then
			task.defer(guardScreens)
		end
	end)
	if OnlineClient.InWorld() then
		setWorld(true)
	end
end

return WorldHud
