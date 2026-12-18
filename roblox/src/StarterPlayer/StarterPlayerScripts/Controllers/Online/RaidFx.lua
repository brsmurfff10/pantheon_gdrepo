-- Pantheon Online raid effects (roblox/ONLINE.md "Raids"; server Services/Online/RaidService), client only:
--  * banners: a big line across the upper screen ("EREBUS, THE UNLIT", "THE LIGHT GOES OUT", ...) and its sub-line;
--    Small ones (a companion's taunt, a resurrection) sit lower and fade sooner; Alerts flash red in the middle
--    ("TAUNT EREBUS NOW!") with a sting;
--  * the dark (phase 2, "Raid" Darkness): the screen grades down to near-black violet (ColorCorrection "RaidDarkness")
--    while the light orbs' own lights carry the hall; out of every orb's radius the edges of the screen pulse and an
--    "IN THE DARK" warning shows;
--  * the void (phase 3, "Raid" Void { Center, Radius }): a ring of black-violet shards on the floor at the safe
--    circle's edge (pooled local parts), redrawn as it shrinks, and a warning outside it;
--  * one-shots ("RaidFx"): Pulse (the Wail: a violet flash and a shake), Split (a burst where he tore apart), Chest
--    (a gold beam on the boss's chest), Wipe (a red fade), Soak (a green or red ring where a circle resolved),
--    ShadeBurn (a gold puff where the light ate a shade).
-- API: RaidFx.Start()

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local RaidFx = {}

local player = Players.LocalPlayer
local VIOLET = Color3.fromRGB(170, 130, 255)
local GOLD = OnlineUi.Gold
local RING_SEGMENTS = 56

local gui: ScreenGui
local bannerText: TextLabel
local bannerSub: TextLabel
local smallText: TextLabel
local alertText: TextLabel
local warnText: TextLabel
local flash: Frame
local edge: Frame
local grade: ColorCorrectionEffect? = nil
local folder: Folder? = nil
local ring: { BasePart } = {}
local state: any = nil
local bannerToken = 0
local smallToken = 0

local function fxFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "RaidFxLocal"
	f.Parent = workspace
	folder = f
	return f
end

local function tween(object: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?)
	local t = TweenService:Create(object, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end

----------------------------------------------------------------------------------------------------
-- Screen pieces
----------------------------------------------------------------------------------------------------

local function build()
	gui = OnlineUi.Gui("OnlineRaidFx", 11)
	OnlineUi.PassThrough(gui)
	flash = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = VIOLET,
		BackgroundTransparency = 1,
		ZIndex = 1,
		Parent = gui,
	})
	-- the stroke draws outward from the frame's border: inset the frame so half of it shows on screen
	edge = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -60, 1, -60),
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = gui,
	})
	UiKit.Create("UIStroke", {
		Name = "Edge",
		Color = Color3.fromRGB(60, 0, 90),
		Thickness = 60,
		Transparency = 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = edge,
	})
	local holder = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.2),
		Size = UDim2.fromOffset(900, 110),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = gui,
	})
	UiKit.AutoScale(holder, 820)
	bannerText = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 56),
		Text = "",
		TextSize = 44,
		Font = Enum.Font.GothamBlack,
		TextColor3 = VIOLET,
		TextStrokeColor3 = Color3.new(0, 0, 0),
		TextStrokeTransparency = 0.2,
		TextTransparency = 1,
		ZIndex = 5,
		Parent = holder,
	})
	bannerSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 58),
		Size = UDim2.new(1, 0, 0, 24),
		Text = "",
		TextSize = 18,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.fromRGB(235, 228, 220),
		TextStrokeTransparency = 0.3,
		TextTransparency = 1,
		ZIndex = 5,
		Parent = holder,
	})
	smallText = UiKit.Label({
		Position = UDim2.fromOffset(0, 90),
		Size = UDim2.new(1, 0, 0, 22),
		Text = "",
		TextSize = 17,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.fromRGB(150, 200, 255),
		TextStrokeTransparency = 0.3,
		TextTransparency = 1,
		ZIndex = 5,
		Parent = holder,
	})
	alertText = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(700, 60),
		Text = "",
		TextSize = 40,
		Font = Enum.Font.GothamBlack,
		TextColor3 = Color3.fromRGB(255, 80, 70),
		TextStrokeTransparency = 0.1,
		TextTransparency = 1,
		ZIndex = 6,
		Parent = gui,
	})
	warnText = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -170),
		Size = UDim2.fromOffset(500, 28),
		Text = "",
		TextSize = 20,
		Font = Enum.Font.GothamBlack,
		TextColor3 = Color3.fromRGB(200, 160, 255),
		TextStrokeTransparency = 0.2,
		Visible = false,
		ZIndex = 6,
		Parent = gui,
	})
end

local function banner(text: string, sub: string?, color: Color3?)
	bannerToken += 1
	local token = bannerToken
	bannerText.Text = text
	bannerText.TextColor3 = color or VIOLET
	bannerSub.Text = sub or ""
	bannerText.TextTransparency = 0
	bannerSub.TextTransparency = 0
	bannerText.Size = UDim2.new(1, 0, 0, 70)
	tween(bannerText, 0.35, { Size = UDim2.new(1, 0, 0, 56) }, Enum.EasingStyle.Back)
	task.delay(3.2, function()
		if bannerToken == token then
			tween(bannerText, 0.6, { TextTransparency = 1 })
			tween(bannerSub, 0.6, { TextTransparency = 1 })
		end
	end)
end

local function small(text: string, color: Color3?)
	smallToken += 1
	local token = smallToken
	smallText.Text = text
	smallText.TextColor3 = color or Color3.fromRGB(150, 200, 255)
	smallText.TextTransparency = 0
	task.delay(2.2, function()
		if smallToken == token then
			tween(smallText, 0.5, { TextTransparency = 1 })
		end
	end)
end

local function alert(text: string)
	alertText.Text = text
	alertText.TextTransparency = 0
	for i = 1, 6 do
		task.delay(i * 0.25, function()
			alertText.TextTransparency = if i % 2 == 0 then 0 else 0.5
		end)
	end
	task.delay(2.2, function()
		tween(alertText, 0.4, { TextTransparency = 1 })
	end)
	OnlineUi.Sound("ui_error")
end

local function screenFlash(color: Color3, strength: number, seconds: number)
	flash.BackgroundColor3 = color
	flash.BackgroundTransparency = 1 - strength
	tween(flash, seconds, { BackgroundTransparency = 1 })
end

local function shake(seconds: number, magnitude: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local started = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		local t = os.clock() - started
		if t >= seconds then
			conn:Disconnect()
			return
		end
		local fall = 1 - t / seconds
		camera.CFrame *= CFrame.new((math.random() - 0.5) * magnitude * fall, (math.random() - 0.5) * magnitude * fall, 0)
	end)
end

----------------------------------------------------------------------------------------------------
-- World pieces
----------------------------------------------------------------------------------------------------

local function burst(position: Vector3, color: Color3, size: number, seconds: number)
	local ball = Instance.new("Part")
	ball.Shape = Enum.PartType.Ball
	ball.Anchored = true
	ball.CanCollide = false
	ball.CanQuery = false
	ball.CanTouch = false
	ball.CastShadow = false
	ball.Material = Enum.Material.Neon
	ball.Color = color
	ball.Transparency = 0.2
	ball.Size = Vector3.new(2, 2, 2)
	ball.CFrame = CFrame.new(position + Vector3.new(0, 2, 0))
	ball.Parent = fxFolder()
	tween(ball, seconds, { Size = Vector3.new(size, size, size), Transparency = 1 })
	task.delay(seconds + 0.1, function()
		ball:Destroy()
	end)
end

local function groundRing(position: Vector3, radius: number, color: Color3, seconds: number)
	local disk = Instance.new("Part")
	disk.Shape = Enum.PartType.Cylinder
	disk.Anchored = true
	disk.CanCollide = false
	disk.CanQuery = false
	disk.CanTouch = false
	disk.Material = Enum.Material.Neon
	disk.Color = color
	disk.Transparency = 0.3
	disk.Size = Vector3.new(0.3, radius * 0.5, radius * 0.5)
	disk.CFrame = CFrame.new(position + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	disk.Parent = fxFolder()
	tween(disk, seconds, { Size = Vector3.new(0.3, radius * 2.2, radius * 2.2), Transparency = 1 })
	task.delay(seconds + 0.1, function()
		disk:Destroy()
	end)
end

local function chestBeam(position: Vector3)
	local beam = Instance.new("Part")
	beam.Anchored = true
	beam.CanCollide = false
	beam.CanQuery = false
	beam.CanTouch = false
	beam.Material = Enum.Material.Neon
	beam.Color = GOLD
	beam.Transparency = 0.35
	beam.Size = Vector3.new(0.5, 80, 0.5)
	beam.CFrame = CFrame.new(position + Vector3.new(0, 40, 0))
	beam.Parent = fxFolder()
	tween(beam, 0.8, { Size = Vector3.new(5, 80, 5) }, Enum.EasingStyle.Back)
	task.delay(6, function()
		tween(beam, 1.2, { Transparency = 1, Size = Vector3.new(0.3, 80, 0.3) })
		task.delay(1.3, function()
			beam:Destroy()
		end)
	end)
	groundRing(position, 14, GOLD, 1.2)
end

local function setDarkness(on: boolean)
	if on and not grade then
		local g = Instance.new("ColorCorrectionEffect")
		g.Name = "RaidDarkness"
		g.Parent = Lighting
		grade = g
		tween(g, 1.5, { Brightness = -0.12, Contrast = 0.2, Saturation = -0.5, TintColor = Color3.fromRGB(190, 175, 235) })
	elseif not on and grade then
		local g = grade
		grade = nil
		tween(g, 1.2, { Brightness = 0, Contrast = 0, Saturation = 0, TintColor = Color3.new(1, 1, 1) })
		task.delay(1.3, function()
			g:Destroy()
		end)
	end
end

local function drawVoid(center: Vector3?, radius: number?)
	if not center or not radius then
		for _, part in ring do
			part:Destroy()
		end
		ring = {}
		return
	end
	if #ring == 0 then
		for _ = 1, RING_SEGMENTS do
			local part = Instance.new("Part")
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.CastShadow = false
			part.Material = Enum.Material.Neon
			part.Color = Color3.fromRGB(90, 40, 170)
			part.Transparency = 0.15
			part.Parent = fxFolder()
			table.insert(ring, part)
		end
	end
	local length = 2 * math.pi * radius / RING_SEGMENTS + 0.4
	for i, part in ring do
		local angle = (i - 0.5) / RING_SEGMENTS * math.pi * 2
		local at = center + Vector3.new(math.cos(angle) * radius, 0.4, math.sin(angle) * radius)
		part.Size = Vector3.new(length, 0.8 + (i % 3) * 0.5, 1.4)
		part.CFrame = CFrame.lookAt(at, center + Vector3.new(0, 0.4, 0)) * CFrame.Angles(0, math.rad(90), 0)
	end
end

----------------------------------------------------------------------------------------------------
-- Per-frame: am I in the light / in the void?
----------------------------------------------------------------------------------------------------

local function myPosition(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function update()
	local stroke = edge:FindFirstChild("Edge") :: UIStroke?
	local warning: string? = nil
	local edgeColor = Color3.fromRGB(60, 0, 90)
	local position = myPosition()
	if state and player:GetAttribute("InRaid") ~= nil and position then
		if state.Darkness and state.Orbs then
			local lit = false
			for _, orb in state.Orbs do
				if typeof(orb) == "Vector3" and flatDistance(position, orb) <= (tonumber(state.LightRadius) or 13) then
					lit = true
				end
			end
			if not lit then
				warning = "IN THE DARK - FIND THE LIGHT"
			end
		end
		local void = state.Void
		if type(void) == "table" and typeof(void.Center) == "Vector3" and flatDistance(position, void.Center) > (tonumber(void.Radius) or 0) then
			warning = "THE VOID DEVOURS YOU - GET INSIDE"
			edgeColor = Color3.fromRGB(110, 0, 60)
		end
	end
	warnText.Visible = warning ~= nil
	warnText.Text = warning or ""
	if stroke then
		stroke.Color = edgeColor
		stroke.Transparency = if warning then 0.35 + math.sin(os.clock() * 6) * 0.2 else 1
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function onRaid(data: any)
	state = data
	setDarkness(data.Darkness == true and player:GetAttribute("InRaid") ~= nil)
	local void = data.Void
	if type(void) == "table" and typeof(void.Center) == "Vector3" then
		drawVoid(void.Center, tonumber(void.Radius) or 40)
	else
		drawVoid(nil, nil)
	end
end

local function onFx(data: any)
	local kind = data.Kind
	if kind == "Banner" then
		local color = if typeof(data.Color) == "Color3" then data.Color else nil
		if data.Small then
			small(tostring(data.Text or ""), color)
		else
			banner(tostring(data.Text or ""), if type(data.Sub) == "string" then data.Sub else nil, color)
		end
	elseif kind == "Alert" then
		alert(tostring(data.Text or ""))
	elseif kind == "Pulse" then
		screenFlash(VIOLET, 0.45, 0.6)
		shake(0.35, 0.5)
		local position = myPosition()
		if position then
			groundRing(position, 10, VIOLET, 0.6)
		end
	elseif kind == "Split" and typeof(data.Position) == "Vector3" then
		burst(data.Position, Color3.fromRGB(200, 170, 255), 40, 1.2)
		screenFlash(Color3.new(1, 1, 1), 0.6, 0.8)
		shake(0.6, 0.9)
	elseif kind == "Chest" and typeof(data.Position) == "Vector3" then
		chestBeam(data.Position)
		OnlineUi.Sound("victory")
	elseif kind == "Wipe" then
		screenFlash(Color3.fromRGB(120, 0, 0), 0.55, 2.5)
	elseif kind == "Soak" and typeof(data.Position) == "Vector3" then
		groundRing(data.Position, 9, if data.Held then Color3.fromRGB(130, 255, 150) else Color3.fromRGB(255, 80, 70), 0.8)
	elseif kind == "ShadeBurn" and typeof(data.Position) == "Vector3" then
		burst(data.Position, GOLD, 9, 0.5)
	end
end

function RaidFx.Start()
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if type(data) ~= "table" then
			return
		end
		if kind == "Raid" then
			onRaid(data)
		elseif kind == "RaidFx" then
			onFx(data)
		end
	end)
	player:GetAttributeChangedSignal("InRaid"):Connect(function()
		if player:GetAttribute("InRaid") == nil then
			state = nil
			setDarkness(false)
			drawVoid(nil, nil)
		end
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			update()
		end
	end)
end

return RaidFx
