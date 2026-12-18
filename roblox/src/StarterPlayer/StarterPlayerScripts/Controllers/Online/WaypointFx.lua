--!strict
-- The moment a waypoint is discovered (WorldService fires "WaypointUnlocked" { Id, Name, Position, ZoneId } when the
-- hero first walks up to one):
--   world:   a shaft of sunlight drops onto the waypoint, its gold ring flares white-hot and settles, a shockwave
--            rolls out over the sand and motes rise into the sky;
--   banner:  "WAYPOINT DISCOVERED" + the waypoint's name, upper third of the screen, click-through;
--   minimap: rings pulse out from the hero's marker (they stand on the waypoint), so the new map point is found.
-- Everything is built per discovery and cleaned up after ~3.5 s (discoveries are rare; nothing runs in between).

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local WaypointFx = {}

local player = Players.LocalPlayer
local GOLD = Color3.fromRGB(255, 208, 110)
local WHITE_GOLD = Color3.fromRGB(255, 246, 220)
local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"

local function part(props: { [string]: any }, parent: Instance): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	for key, value in props do
		(p :: any)[key] = value
	end
	p.Parent = parent
	return p
end

local function tween(object: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?, direction: Enum.EasingDirection?)
	local t = TweenService:Create(object, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end

-- the waypoint's own gold ring (WorldService builds "WaypointRing" parts; themed worlds may not have one)
local function ringNear(position: Vector3): BasePart?
	local world = workspace:FindFirstChild("World")
	if not world then
		return nil
	end
	local best, bestDistance = nil, 6
	for _, d in world:GetDescendants() do
		if d.Name == "WaypointRing" and d:IsA("BasePart") then
			local offset = d.Position - position
			local distance = Vector3.new(offset.X, 0, offset.Z).Magnitude
			if distance < bestDistance then
				best, bestDistance = d, distance
			end
		end
	end
	return best
end

local function worldBurst(position: Vector3)
	local folder = Instance.new("Folder")
	folder.Name = "WaypointDiscovery"
	folder.Parent = workspace
	local ground = Vector3.new(position.X, position.Y + 0.35, position.Z)
	local flatTurn = CFrame.Angles(0, 0, math.rad(90))

	-- 1) the shaft of sunlight drops from the sky (tall, thin, then widens and fades)
	local shaft = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(120, 1, 1),
		Color = WHITE_GOLD,
		Transparency = 0.2,
		CFrame = CFrame.new(ground + Vector3.new(0, 60, 0)) * flatTurn,
	}, folder)
	tween(shaft, 0.35, { Size = Vector3.new(120, 9, 9), Transparency = 0.35 }, Enum.EasingStyle.Back)
	task.delay(0.45, function()
		tween(shaft, 1.1, { Size = Vector3.new(120, 0.2, 0.2), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	end)

	-- 2) the impact: a white-hot flash, a light, a shockwave over the ground and a second slower ring
	local flash = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 3, Color = WHITE_GOLD, Transparency = 0, CFrame = CFrame.new(ground + Vector3.new(0, 2, 0)) }, folder)
	local light = Instance.new("PointLight")
	light.Color = GOLD
	light.Range = 40
	light.Brightness = 6
	light.Parent = flash
	tween(flash, 0.5, { Size = Vector3.one * 16, Transparency = 1 })
	tween(light, 1.6, { Brightness = 0 })
	for i, spec in { { Size = 46, Time = 0.7, Delay = 0.05 }, { Size = 30, Time = 1.1, Delay = 0.25 } } do
		task.delay(spec.Delay, function()
			local wave = part({
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(0.15, 4, 4),
				Color = if i == 1 then GOLD else WHITE_GOLD,
				Transparency = 0.15,
				CFrame = CFrame.new(ground + Vector3.new(0, 0.05 * i, 0)) * flatTurn,
			}, folder)
			tween(wave, spec.Time, { Size = Vector3.new(0.15, spec.Size, spec.Size), Transparency = 1 })
		end)
	end

	-- 3) the waypoint's ring flares white-hot, then settles back to gold
	local ring = ringNear(position)
	if ring then
		local original = ring.Color
		ring.Color = WHITE_GOLD
		task.delay(0.6, function()
			if ring.Parent then
				tween(ring, 1.2, { Color = original })
			end
		end)
	end

	-- 4) motes rise into the sky
	local emitterHolder = part({ Size = Vector3.new(10, 0.2, 10), Transparency = 1, CFrame = CFrame.new(ground) }, folder)
	local motes = Instance.new("ParticleEmitter")
	motes.Texture = SPARKLE
	motes.Color = ColorSequence.new(WHITE_GOLD, GOLD)
	motes.LightEmission = 0.9
	motes.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.8), NumberSequenceKeypoint.new(1, 0) })
	motes.Transparency = NumberSequence.new(0, 1)
	motes.Lifetime = NumberRange.new(1.2, 2)
	motes.Speed = NumberRange.new(10, 22)
	motes.Acceleration = Vector3.new(0, 6, 0)
	motes.SpreadAngle = Vector2.new(20, 20)
	motes.EmissionDirection = Enum.NormalId.Top
	motes.Rate = 0
	motes.Parent = emitterHolder
	motes:Emit(60)

	task.delay(3.5, function()
		folder:Destroy()
	end)
end

-- the banner ------------------------------------------------------------------------------------------------------

local bannerGui: ScreenGui? = nil
local function banner(name: string)
	if not bannerGui then
		bannerGui = OnlineUi.Gui("OnlineWaypointBanner", 34)
	end
	local gui = bannerGui :: ScreenGui
	gui:ClearAllChildren()
	local root = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.24),
		Size = UDim2.fromOffset(520, 96),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	local scale = Instance.new("UIScale")
	scale.Scale = 0.85
	scale.Parent = root
	-- a soft dark band behind the words
	local band = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(10, 8, 6),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = root,
	})
	local fade = Instance.new("UIGradient")
	fade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.25, 0.25),
		NumberSequenceKeypoint.new(0.75, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	fade.Parent = band
	local kicker = UiKit.Create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = GOLD,
		TextTransparency = 1,
		Text = "◆   WAYPOINT DISCOVERED   ◆",
		Parent = root,
	})
	local title = UiKit.Create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 40),
		Font = Enum.Font.GothamBlack,
		TextSize = 34,
		TextColor3 = WHITE_GOLD,
		TextStrokeColor3 = Color3.fromRGB(40, 24, 6),
		TextStrokeTransparency = 1,
		TextTransparency = 1,
		Text = string.upper(name),
		Parent = root,
	})
	local rule = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 72),
		Size = UDim2.fromOffset(0, 2),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = root,
	})
	local ruleFade = Instance.new("UIGradient")
	ruleFade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	ruleFade.Parent = rule
	local hint = UiKit.Create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 78),
		Size = UDim2.new(1, 0, 0, 16),
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(220, 210, 190),
		TextTransparency = 1,
		Text = "Open the map (M) and click it to travel here from anywhere.",
		Parent = root,
	})
	OnlineUi.PassThrough(gui)

	tween(scale, 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
	tween(band, 0.3, { BackgroundTransparency = 0.35 })
	tween(kicker, 0.3, { TextTransparency = 0 })
	tween(title, 0.35, { TextTransparency = 0, TextStrokeTransparency = 0.4 })
	tween(rule, 0.6, { Size = UDim2.fromOffset(380, 2) })
	task.delay(0.3, function()
		tween(hint, 0.4, { TextTransparency = 0.1 })
	end)
	task.delay(3.2, function()
		if root.Parent then
			tween(band, 0.6, { BackgroundTransparency = 1 })
			for _, label in { kicker, title, hint } do
				tween(label, 0.6, { TextTransparency = 1, TextStrokeTransparency = 1 })
			end
			tween(rule, 0.6, { Size = UDim2.fromOffset(0, 2) })
			task.delay(0.7, function()
				root:Destroy()
			end)
		end
	end)
end

-- the minimap ping -------------------------------------------------------------------------------------------------

local function minimapPing()
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local layer = playerGui and playerGui:FindFirstChild("OnlineMinimap")
	local map = layer and layer:FindFirstChild("Minimap")
	if not (map and map:IsA("GuiObject") and map.Visible) then
		return
	end
	for i = 0, 2 do
		task.delay(i * 0.35, function()
			local ring = UiKit.Create("Frame", {
				Name = "WaypointPing",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(8, 8),
				BackgroundTransparency = 1,
				ZIndex = 50,
				Parent = map,
			}, { UiKit.Corner(999) })
			local stroke = UiKit.Stroke(GOLD, 3)
			stroke.Parent = ring
			tween(ring, 1.1, { Size = UDim2.fromOffset(110, 110) })
			tween(stroke, 1.1, { Transparency = 1, Thickness = 1 })
			task.delay(1.2, function()
				ring:Destroy()
			end)
		end)
	end
end

function WaypointFx.Play(data: any)
	if type(data) ~= "table" then
		return
	end
	local name = if type(data.Name) == "string" then data.Name else "Waypoint"
	if typeof(data.Position) == "Vector3" then
		worldBurst(data.Position)
		OnlineUi.Sound("reward_spawn", data.Position)
	end
	banner(name)
	minimapPing()
end

function WaypointFx.Start()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "WaypointUnlocked" then
			local ok, err = pcall(WaypointFx.Play, data)
			if not ok then
				warn(`[WaypointFx] {err}`)
			end
		end
	end)
end

return WaypointFx
