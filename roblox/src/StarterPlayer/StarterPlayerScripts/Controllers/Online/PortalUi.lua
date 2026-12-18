-- Pantheon Online Waygates, client (roblox/ONLINE.md "Wave 4: Worlds, Regions and Polish", stream B; server:
-- Services/Online/PortalService). Start with PortalUi.Start() (ClientMain's startOnline("PortalUi")).
--  * The portal: every Waygate marker in Workspace.World.<Zone>.Markers (parts with the Waygate attribute) gets a
--    local-only swirl over its portal disc (two counter-turning rings of light and a pulsing heart) that quickens as
--    the hero comes near, and a "[F] Waygate" tag within USE_RANGE (tap it on touch screens). F (or the tag) sends
--    OnlineAction OpenWaygate(gateId).
--  * The world list: OnlineEvent "Waygate" { GateId, Level, Worlds = { { Id, Name, Title, Blurb, Color, RequiredLevel,
--    LevelMin, LevelMax, Unlocked, Current, Home } } } opens the gold world-select window: a card per world (its colour,
--    name, title, level range, blurb) with TRAVEL (OnlineAction UseWaygate(worldId)), "Requires level N" when locked,
--    "YOU ARE HERE" for the current one. Escape / × / walking away / leaving the world closes it.
--  * "WaygateTravel" { Name, Title, Color }: a flash of the world's colour and its name while the server moves the hero.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Keybinds"))

local PortalUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme

local USE_RANGE = 30 -- studs: the F tag and key (the server allows WaygateUseRange 30)
local GLOW_RANGE = 60 -- studs: the swirl quickens from here
local CLOSE_RANGE = 60 -- studs: the window closes when the hero walks this far off
local LOCKED = Color3.fromRGB(255, 110, 90)
local DEFAULT_COLOR = Color3.fromRGB(255, 200, 110)

type Swirl = { Part: BasePart, Model: Model, Outer: BasePart, Inner: BasePart, Heart: BasePart, Light: PointLight, Tag: BillboardGui, Label: TextButton, Level: number, Angle: number, Color: Color3 }

local swirls: { [BasePart]: Swirl } = {}
local gui: ScreenGui? = nil
local window: Frame? = nil
local windowData: any = nil
local flash: Frame? = nil
local started = false

local function inWorld(): boolean
	return player:GetAttribute("InWorld") == true
end

local function rootPosition(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function screen(): ScreenGui
	if not gui then
		gui = OnlineUi.Gui("PortalUi", 34)
	end
	return gui :: ScreenGui
end

local function colorOf(value: any): Color3
	return if typeof(value) == "Color3" then value else DEFAULT_COLOR
end

----------------------------------------------------------------------------------------------------
-- The swirl
----------------------------------------------------------------------------------------------------

local function openGate(part: BasePart)
	local gateId = part:GetAttribute("Waygate")
	if type(gateId) == "string" and inWorld() then
		OnlineClient.Send("OpenWaygate", gateId)
	end
end

local function ringPart(name: string, diameter: number, thickness: number, color: Color3, parent: Instance): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Cylinder
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = 0.6
	part.Size = Vector3.new(thickness, diameter, diameter)
	part.Parent = parent
	return part
end

-- A spoked wheel of light (a cylinder would spin invisibly): `count` thin bars round the centre.
local function spokes(name: string, radius: number, count: number, color: Color3, parent: Instance): BasePart
	local hub = Instance.new("Part")
	hub.Name = name
	hub.Anchored = true
	hub.CanCollide = false
	hub.CanQuery = false
	hub.CanTouch = false
	hub.Transparency = 1
	hub.Size = Vector3.one * 0.2
	hub.Parent = parent
	for i = 1, count do
		local bar = Instance.new("Part")
		bar.Name = "Arm"
		bar.Anchored = true
		bar.CanCollide = false
		bar.CanQuery = false
		bar.CanTouch = false
		bar.CastShadow = false
		bar.Material = Enum.Material.Neon
		bar.Color = color
		bar.Transparency = 0.5
		bar.Size = Vector3.new(radius * 0.9, 0.35, 0.12)
		bar:SetAttribute("Angle", (i - 1) * (2 * math.pi / count))
		bar:SetAttribute("Radius", radius)
		bar.Parent = hub
	end
	return hub
end

local function addSwirl(part: BasePart)
	local color = colorOf(part:GetAttribute("WaygateColor"))
	local model = Instance.new("Model")
	model.Name = "WaygateSwirl"
	local radius = math.max(part.Size.X / 2 - 1.6, 3)
	local outer = spokes("Outer", radius, 9, color, model)
	local inner = spokes("Inner", radius * 0.62, 6, color:Lerp(Color3.new(1, 1, 1), 0.4), model)
	local heart = ringPart("Heart", radius * 0.7, 0.5, Color3.new(1, 1, 1), model)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 26
	light.Brightness = 0
	light.Shadows = false
	light.Parent = heart
	model.Parent = workspace.CurrentCamera or workspace

	local tag = Instance.new("BillboardGui")
	tag.Name = "WaygateTag"
	tag.Adornee = part
	tag.AlwaysOnTop = true
	tag.Size = UDim2.fromOffset(200, 40)
	tag.StudsOffsetWorldSpace = Vector3.new(0, part.Size.Y / 2 + 6, 0)
	tag.Enabled = false
	tag.ResetOnSpawn = false
	local label = UiKit.Create("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.2,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = OnlineUi.Gold,
		Text = "",
		Parent = tag,
	}, { UiKit.Corner(8), UiKit.Stroke(color, 1.5) })
	label.Activated:Connect(function()
		openGate(part)
	end)
	tag.Parent = player:WaitForChild("PlayerGui")
	swirls[part] = { Part = part, Model = model, Outer = outer, Inner = inner, Heart = heart, Light = light, Tag = tag, Label = label, Level = 0, Angle = 0, Color = color }
end

local function removeSwirl(part: BasePart)
	local swirl = swirls[part]
	if swirl then
		swirls[part] = nil
		swirl.Model:Destroy()
		swirl.Tag:Destroy()
	end
end

local function scanGates()
	for part in swirls do
		if not part.Parent then
			removeSwirl(part)
		end
	end
	local root = workspace:FindFirstChild("World")
	if not root then
		return
	end
	for _, zoneFolder in root:GetChildren() do
		local markers = zoneFolder:FindFirstChild("Markers")
		if markers then
			for _, part in markers:GetChildren() do
				if part:IsA("BasePart") and type(part:GetAttribute("Waygate")) == "string" and not swirls[part] then
					addSwirl(part)
				end
			end
		end
	end
end

local function nearestGate(range: number): BasePart?
	local position = rootPosition()
	if not position then
		return nil
	end
	local best, bestDistance = nil, range
	for part in swirls do
		local distance = flatDistance(part.Position, position)
		if distance <= bestDistance then
			best, bestDistance = part, distance
		end
	end
	return best
end

local function spin(hub: BasePart, center: CFrame, angle: number, transparency: number)
	for _, bar in hub:GetChildren() do
		if bar:IsA("BasePart") then
			local a = (bar:GetAttribute("Angle") :: number) + angle
			local radius = bar:GetAttribute("Radius") :: number
			-- each arm leans into the spin: a spiral, not a wheel
			bar.CFrame = center * CFrame.Angles(0, 0, a) * CFrame.new(radius * 0.48, 0, 0) * CFrame.Angles(0, 0, math.rad(28))
			bar.Transparency = transparency
		end
	end
end

local clock = 0
local function updateSwirls(dt: number)
	clock += dt
	local position = if inWorld() then rootPosition() else nil
	local camera = workspace.CurrentCamera
	for part, swirl in swirls do
		local distance = if position then flatDistance(part.Position, position) else math.huge
		local want = math.clamp(1 - (distance - 10) / (GLOW_RANGE - 10), 0, 1)
		swirl.Level += (want - swirl.Level) * math.min(dt * 3, 1)
		local level = swirl.Level
		local visible = camera == nil or (camera.CFrame.Position - part.Position).Magnitude < 400
		if visible then
			swirl.Angle += dt * (0.8 + level * 2.2)
			local center = part.CFrame -- the marker faces the ring's axis along its local Z
			local pulse = 0.5 + 0.5 * math.sin(clock * 3)
			spin(swirl.Outer, center * CFrame.new(0, 0, 0.3), swirl.Angle, 0.55 - level * 0.25)
			spin(swirl.Inner, center * CFrame.new(0, 0, 0.45), -swirl.Angle * 1.6, 0.5 - level * 0.2)
			swirl.Heart.CFrame = center * CFrame.new(0, 0, 0.5) * CFrame.Angles(0, math.rad(90), 0)
			swirl.Heart.Transparency = 0.75 - level * 0.35 * pulse
			swirl.Light.Brightness = 0.4 + level * (1.4 + 0.8 * pulse)
		end
		local near = distance <= USE_RANGE and window == nil and flash == nil
		swirl.Tag.Enabled = near
		if near then
			swirl.Label.Text = `[{Keybinds.ActionLabel(player, "Interact")}]  Waygate`
		end
	end
end

----------------------------------------------------------------------------------------------------
-- The world list
----------------------------------------------------------------------------------------------------

local function closeWindow()
	if window then
		window:Destroy()
		window = nil
	end
	windowData = nil
end

local CARD_HEIGHT = 132

local function worldCard(parent: Instance, world: any, order: number, level: number)
	local color = colorOf(world.Color)
	local unlocked = world.Unlocked == true
	local current = world.Current == true
	local card = UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, CARD_HEIGHT),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.05,
		LayoutOrder = order,
		ClipsDescendants = true,
		Parent = parent,
	}, {
		UiKit.Corner(10),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(color:Lerp(OnlineUi.Cell, 0.72), OnlineUi.Cell),
			Rotation = 0,
		}),
	})
	local stroke = UiKit.Stroke(if current then OnlineUi.Gold elseif unlocked then color else Theme.PanelLight, if current then 2 else 1.2)
	stroke.Transparency = if unlocked or current then 0.15 else 0.5
	stroke.Parent = card
	-- the world's colour: a bar down the left edge and a glowing medallion
	UiKit.Create("Frame", {
		Size = UDim2.new(0, 6, 1, 0),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = card,
	})
	local medallion = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 22, 0.5, 0),
		Size = UDim2.fromOffset(74, 74),
		BackgroundColor3 = OnlineUi.Panel,
		Parent = card,
	}, {
		UiKit.Corner(37),
		UiKit.Stroke(color, 2),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(color, color:Lerp(OnlineUi.Panel, 0.8)),
			Rotation = 90,
			Transparency = NumberSequence.new(if unlocked then 0.3 else 0.75),
		}),
	})
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = if world.Home then "◆" else string.sub(string.upper((string.gsub(tostring(world.Name or "?"), "^The ", ""))), 1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = if world.Home then 28 else 36,
		TextColor3 = if unlocked then Color3.new(1, 1, 1) else Theme.Subtext,
		Parent = medallion,
	})
	-- name, title, level range
	UiKit.Label({
		Position = UDim2.fromOffset(112, 14),
		Size = UDim2.new(1, -290, 0, 28),
		Text = string.upper(tostring(world.Name or world.Id or "?")),
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = if unlocked then OnlineUi.Gold else Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = card,
	})
	local levelText = if world.LevelMin == world.LevelMax then `Level {world.LevelMin}` else `Level {world.LevelMin}-{world.LevelMax}`
	UiKit.Label({
		Position = UDim2.fromOffset(112, 42),
		Size = UDim2.new(1, -290, 0, 18),
		Text = string.format("%s  <font color=\"%s\">·  %s</font>", OnlineUi.EscapeRich(tostring(world.Title or "")), OnlineUi.Hex(color), levelText),
		RichText = true,
		TextSize = 15,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(112, 66),
		Size = UDim2.new(1, -290, 0, CARD_HEIGHT - 78),
		Text = tostring(world.Blurb or ""),
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = card,
	})
	-- the right column: travel, locked or here
	if current then
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -20, 0.5, 0),
			Size = UDim2.fromOffset(150, 46),
			Text = "YOU ARE HERE",
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = OnlineUi.Gold,
			Parent = card,
		})
	elseif unlocked then
		OnlineUi.Button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -20, 0.5, 0),
			Size = UDim2.fromOffset(150, 48),
			Text = "TRAVEL  ›",
			TextSize = 18,
		}, true, function()
			local id = world.Id
			closeWindow()
			if type(id) == "string" then
				OnlineClient.Send("UseWaygate", id)
			end
		end).Parent = card
	else
		local required = tonumber(world.RequiredLevel) or 1
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -20, 0.5, -10),
			Size = UDim2.fromOffset(150, 20),
			Text = "SEALED",
			Font = Enum.Font.GothamBlack,
			TextSize = 16,
			TextColor3 = LOCKED,
			Parent = card,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -20, 0.5, 12),
			Size = UDim2.fromOffset(150, 18),
			Text = if level >= required and type(world.Locked) == "string" then "Pledge a banner first" -- FactionService
				else `Requires level {required}` .. (if level < required then `  ({required - level} to go)` else ""),
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			Parent = card,
		})
	end
	return card
end

local function showList(data: any)
	if type(data) ~= "table" or type(data.Worlds) ~= "table" then
		return
	end
	closeWindow()
	windowData = data
	local worlds = data.Worlds
	local level = tonumber(data.Level) or 1
	local listHeight = math.min(#worlds, 4) * (CARD_HEIGHT + 10)
	local frame = OnlineUi.Window({
		Name = "Waygate",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(720, 128 + listHeight),
		Parent = screen(),
	})
	UiKit.AutoScale(frame, 820)
	window = frame
	UiKit.Label({
		Position = UDim2.fromOffset(24, 16),
		Size = UDim2.fromOffset(300, 14),
		Text = "THE WAYGATE",
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	OnlineUi.Title(frame, "CHOOSE A WORLD", UDim2.fromOffset(24, 32))
	UiKit.Label({
		Position = UDim2.fromOffset(24, 70),
		Size = UDim2.new(1, -48, 0, 16),
		Text = `Your level: {level}.  Worlds open as you grow stronger.`,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	OnlineUi.CloseButton(frame, closeWindow).Parent = frame
	local list = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(20, 100),
		Size = UDim2.new(1, -40, 0, listHeight),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = frame,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 10) }) })
	for index, world in worlds do
		if type(world) == "table" then
			worldCard(list, world, index, level)
		end
	end
	-- a pop in
	local scale = frame:FindFirstChildOfClass("UIScale")
	if scale then
		local target = scale.Scale
		scale.Scale = target * 0.92
		TweenService:Create(scale, OnlineUi.POP, { Scale = target }):Play()
	end
	OnlineUi.Sound("door")
end

----------------------------------------------------------------------------------------------------
-- The travel flash
----------------------------------------------------------------------------------------------------

local function showTravel(data: any)
	closeWindow()
	if flash then
		flash:Destroy()
	end
	local color = colorOf(type(data) == "table" and data.Color)
	local veil = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = color:Lerp(Color3.new(1, 1, 1), 0.35),
		BackgroundTransparency = 1,
		ZIndex = 10,
		Parent = screen(),
	})
	flash = veil
	local name = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.46),
		Size = UDim2.fromOffset(800, 60),
		Text = string.upper(tostring(type(data) == "table" and data.Name or "")),
		Font = Enum.Font.GothamBlack,
		TextSize = 52,
		TextColor3 = Color3.new(1, 1, 1),
		TextTransparency = 1,
		ZIndex = 11,
		Parent = veil,
	})
	local title = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.53),
		Size = UDim2.fromOffset(800, 30),
		Text = tostring(type(data) == "table" and data.Title or ""),
		TextSize = 22,
		TextColor3 = OnlineUi.Ink,
		TextTransparency = 1,
		ZIndex = 11,
		Parent = veil,
	})
	local stroke = UiKit.Stroke(OnlineUi.Ink, 2)
	stroke.Parent = name
	OnlineUi.Sound("door")
	TweenService:Create(veil, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { BackgroundTransparency = 0.05 }):Play()
	TweenService:Create(name, TweenInfo.new(0.5), { TextTransparency = 0 }):Play()
	TweenService:Create(title, TweenInfo.new(0.6), { TextTransparency = 0.1 }):Play()
	task.delay(2.2, function()
		if flash ~= veil then
			return
		end
		TweenService:Create(veil, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 }):Play()
		TweenService:Create(name, TweenInfo.new(0.7), { TextTransparency = 1 }):Play()
		TweenService:Create(title, TweenInfo.new(0.7), { TextTransparency = 1 }):Play()
		task.delay(1, function()
			if flash == veil then
				flash = nil
			end
			veil:Destroy()
		end)
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function PortalUi.Start()
	if started then
		return
	end
	started = true

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Waygate" then
			showList(data)
		elseif kind == "WaygateTravel" then
			showTravel(data)
		elseif kind == "InWorld" and data ~= true then
			closeWindow()
		end
	end)

	local function onKeyBegan(input: any, gameProcessed: boolean)
		if input.KeyCode == Enum.KeyCode.Escape and window then
			closeWindow()
			return
		end
		if not Keybinds.Pressed("Interact", input.KeyCode) or not inWorld() or window or not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		local part = nearestGate(USE_RANGE)
		if part then
			openGate(part)
		end
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)

	local scanClock = math.huge
	RunService.Heartbeat:Connect(function(dt: number)
		scanClock += dt
		if scanClock >= 2 then
			scanClock = 0
			scanGates()
		end
		if next(swirls) ~= nil then
			updateSwirls(dt)
		end
		-- walked away from the open list (or left the world): close it
		if window and windowData then
			local position = rootPosition()
			local far = true
			if position and inWorld() then
				if next(swirls) == nil or windowData.GateId == nil then
					far = false -- no gate streamed in (or a debug list): trust the server
				else
					for part in swirls do
						if part:GetAttribute("Waygate") == windowData.GateId and flatDistance(part.Position, position) <= CLOSE_RANGE then
							far = false
							break
						end
					end
				end
			end
			if far then
				closeWindow()
			end
		end
	end)
end

return PortalUi
