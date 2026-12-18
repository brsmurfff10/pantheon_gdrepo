--!strict
-- Waypoint travel channel visuals (WorldService.useWaypoint): travel takes 5 s standing still, and everyone nearby
-- sees it happen.
--
-- Reads the attributes the server puts on a hero's character while it channels:
--   RecallEndsAt (server time the channel ends), RecallTo (the waypoint's name),
--   RecallResult ("Done" | "Cancelled", set as the channel ends).
-- Draws, per channelling hero: a gold rune circle on the ground that closes in and brightens, motes rising into a
-- column of light, a soft light; on "Done" a flash at the departure point and another where the hero arrives; on
-- "Cancelled" it all fades out. The local player also gets a click-through progress bar above the ability bar.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))

local RecallFx = {}

local player = Players.LocalPlayer
local GOLD = Color3.fromRGB(255, 208, 110)
local PALE = Color3.fromRGB(255, 244, 214)
local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"

type Channel = {
	Model: Model,
	Root: BasePart,
	Folder: Folder,
	Ring: Part,
	Inner: Part,
	Column: Part,
	Motes: ParticleEmitter,
	Light: PointLight,
	EndsAt: number,
	Duration: number,
}

local channels: { [Model]: Channel } = {}
local watched: { [Model]: boolean } = {}

local fxFolder: Folder? = nil
local function folder(): Folder
	if fxFolder and fxFolder.Parent then
		return fxFolder
	end
	local f = Instance.new("Folder")
	f.Name = "RecallFx"
	f.Parent = workspace
	fxFolder = f
	return f
end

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

-- the local player's progress bar
local barGui: ScreenGui? = nil
local barFill: Frame? = nil
local barLabel: TextLabel? = nil
local function bar(): (ScreenGui, Frame, TextLabel)
	if barGui and barFill and barLabel then
		return barGui, barFill, barLabel
	end
	local gui = OnlineUi.Gui("OnlineRecallBar", 38) -- above the tutorial cards and windows
	local frame = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -150),
		Size = UDim2.fromOffset(300, 40),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.15,
		Parent = gui,
	}, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(GOLD, 1)
	stroke.Transparency = 0.35
	stroke.Parent = frame
	local label = UiKit.Create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 4),
		Size = UDim2.new(1, -24, 0, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
		Parent = frame,
	})
	local back = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(12, 25),
		Size = UDim2.new(1, -24, 0, 7),
		BackgroundColor3 = OnlineUi.Ink,
		BorderSizePixel = 0,
		Parent = frame,
	}, { UiKit.Corner(4) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = back,
	}, { UiKit.Corner(4) })
	OnlineUi.PassThrough(gui)
	gui.Enabled = false
	barGui, barFill, barLabel = gui, fill :: Frame, label :: TextLabel
	return gui, fill :: Frame, label :: TextLabel
end

local function flash(at: Vector3, big: boolean)
	local f = folder()
	local size = if big then 14 else 9
	local orb = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 2, Color = PALE, Transparency = 0.05, CFrame = CFrame.new(at + Vector3.new(0, 2.5, 0)) }, f)
	local ring = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.2, 3, 3),
		Color = GOLD,
		Transparency = 0.1,
		CFrame = CFrame.new(at + Vector3.new(0, 0.25, 0)) * CFrame.Angles(0, 0, math.rad(90)),
	}, f)
	local light = Instance.new("PointLight")
	light.Color = GOLD
	light.Range = 18
	light.Brightness = 4
	light.Parent = orb
	local info = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(orb, info, { Size = Vector3.one * size, Transparency = 1 }):Play()
	TweenService:Create(ring, info, { Size = Vector3.new(0.2, size * 1.8, size * 1.8), Transparency = 1 }):Play()
	TweenService:Create(light, info, { Brightness = 0 }):Play()
	task.delay(0.5, function()
		orb:Destroy()
		ring:Destroy()
	end)
end

local function stop(model: Model, result: string?)
	local channel = channels[model]
	if not channel then
		return
	end
	channels[model] = nil
	local root = channel.Root
	if result == "Done" then
		flash(root.Position - Vector3.new(0, 2.5, 0), true)
		-- the arrival: the server moves the hero right after; flash wherever they land
		task.delay(0.35, function()
			if root.Parent then
				flash(root.Position - Vector3.new(0, 2.5, 0), false)
			end
		end)
	end
	channel.Motes.Enabled = false
	local fade = TweenInfo.new(if result == "Done" then 0.15 else 0.4)
	for _, p in { channel.Ring, channel.Inner, channel.Column } do
		TweenService:Create(p, fade, { Transparency = 1 }):Play()
	end
	TweenService:Create(channel.Light, fade, { Brightness = 0 }):Play()
	task.delay(1.2, function()
		channel.Folder:Destroy()
	end)
	if model == player.Character then
		local gui = bar()
		gui.Enabled = false
	end
end

local function start(model: Model)
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	local endsAt = model:GetAttribute("RecallEndsAt")
	if not root or typeof(endsAt) ~= "number" then
		return
	end
	if channels[model] then
		stop(model, "Cancelled")
	end
	local f = Instance.new("Folder")
	f.Name = model.Name
	f.Parent = folder()
	local ground = root.Position - Vector3.new(0, 2.6, 0)
	local flatCf = CFrame.new(ground) * CFrame.Angles(0, 0, math.rad(90))
	local ring = part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.12, 13, 13), Color = GOLD, Transparency = 0.6, CFrame = flatCf }, f)
	local inner = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.14, 11.6, 11.6),
		Color = Color3.fromRGB(60, 40, 20),
		Material = Enum.Material.SmoothPlastic,
		Transparency = 0.55,
		CFrame = flatCf + Vector3.new(0, 0.01, 0),
	}, f)
	local column = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(14, 3.2, 3.2),
		Color = PALE,
		Transparency = 1,
		CFrame = CFrame.new(ground + Vector3.new(0, 7, 0)) * CFrame.Angles(0, 0, math.rad(90)),
	}, f)
	local attachment = Instance.new("Attachment")
	attachment.Parent = ring
	local motes = Instance.new("ParticleEmitter")
	motes.Texture = SPARKLE
	motes.Color = ColorSequence.new(GOLD, PALE)
	motes.LightEmission = 0.8
	motes.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
	motes.Transparency = NumberSequence.new(0.1, 1)
	motes.Lifetime = NumberRange.new(0.9, 1.4)
	motes.Speed = NumberRange.new(5, 9)
	motes.Acceleration = Vector3.new(0, 4, 0)
	motes.Rate = 18
	motes.EmissionDirection = Enum.NormalId.Top
	motes.SpreadAngle = Vector2.new(8, 8)
	motes.Shape = Enum.ParticleEmitterShape.Cylinder
	motes.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
	motes.Parent = ring
	-- a cylinder Part's emitter shape follows the part; emit upward in world space
	motes.Orientation = Enum.ParticleOrientation.FacingCamera
	local light = Instance.new("PointLight")
	light.Color = GOLD
	light.Range = 12
	light.Brightness = 0.5
	light.Parent = ring
	local now = workspace:GetServerTimeNow()
	channels[model] = {
		Model = model,
		Root = root,
		Folder = f,
		Ring = ring,
		Inner = inner,
		Column = column,
		Motes = motes,
		Light = light,
		EndsAt = endsAt,
		Duration = math.max(endsAt - now, 0.5),
	}
	if model == player.Character then
		local gui, fill, label = bar()
		local to = model:GetAttribute("RecallTo")
		label.Text = `Travelling to {if typeof(to) == "string" then to else "the waypoint"}...`
		fill.Size = UDim2.fromScale(0, 1)
		gui.Enabled = true
	end
end

local function watch(model: Model)
	if watched[model] then
		return
	end
	watched[model] = true
	model:GetAttributeChangedSignal("RecallEndsAt"):Connect(function()
		if typeof(model:GetAttribute("RecallEndsAt")) == "number" then
			start(model)
		elseif channels[model] then
			stop(model, model:GetAttribute("RecallResult") :: string?)
		end
	end)
	model.Destroying:Connect(function()
		watched[model] = nil
		stop(model, "Cancelled")
	end)
	if typeof(model:GetAttribute("RecallEndsAt")) == "number" then
		start(model)
	end
end

local function watchPlayer(other: Player)
	if other.Character then
		watch(other.Character)
	end
	other.CharacterAdded:Connect(watch)
end

function RecallFx.Start()
	for _, other in Players:GetPlayers() do
		watchPlayer(other)
	end
	Players.PlayerAdded:Connect(watchPlayer)
	RunService.RenderStepped:Connect(function()
		if not next(channels) then
			return
		end
		local now = workspace:GetServerTimeNow()
		for model, channel in channels do
			local u = math.clamp(1 - (channel.EndsAt - now) / channel.Duration, 0, 1)
			local ground = channel.Root.Position - Vector3.new(0, 2.6, 0)
			local flatCf = CFrame.new(ground) * CFrame.Angles(0, 0, math.rad(90))
			-- the circle tightens and brightens; the column rises out of it in the last half
			local d = 13 - u * 5
			channel.Ring.Size = Vector3.new(0.12, d, d)
			channel.Ring.CFrame = flatCf * CFrame.Angles(now * 1.5, 0, 0)
			channel.Ring.Transparency = 0.6 - u * 0.45
			channel.Inner.Size = Vector3.new(0.14, d - 1.4, d - 1.4)
			channel.Inner.CFrame = flatCf + Vector3.new(0, 0.01, 0)
			local rise = math.clamp((u - 0.4) / 0.6, 0, 1)
			channel.Column.Size = Vector3.new(4 + rise * 18, 1 + rise * 2.4, 1 + rise * 2.4)
			channel.Column.CFrame = CFrame.new(ground + Vector3.new(0, (4 + rise * 18) / 2, 0)) * CFrame.Angles(0, 0, math.rad(90))
			channel.Column.Transparency = 1 - rise * 0.55
			channel.Motes.Rate = 18 + u * 50
			channel.Light.Brightness = 0.5 + u * 2.5
			if model == player.Character and barFill then
				barFill.Size = UDim2.fromScale(u, 1)
			end
		end
	end)
end

return RecallFx
