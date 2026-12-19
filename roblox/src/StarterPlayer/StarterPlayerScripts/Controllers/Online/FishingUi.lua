-- Pantheon Online fishing, client (roblox/ONLINE.md "Gathering, fishing, professions"; server:
-- Services/Online/FishingService, data: Shared/Online/Fish). Started by ClientMain's startOnline("FishingUi");
-- GatheringUi's F prompt calls FishingUi.Cast(spotAnchor) at a fishing spot.
--  * Spots: rings pulse on the water at every spot near you, and now and then a fish jumps there.
--  * The cast: the rod comes out, the bobber arcs onto the water with a splash, then bobs (small nibbles). On the bite
--    ("FishBite") it is yanked under with a big splash, a "!" pops over it and the screen asks you to HOOK (F or click
--    the button) inside the window. Too early: the fish is spooked; too late: it slips the hook.
--  * The fight ("FishFight"): a tension bar with a green sweet zone (narrower for rarer fish). Hold F (or hold the
--    REEL button) to reel: tension rises; let go: it falls. The fish surges at random. Progress fills while the tension
--    sits in the zone and drains outside it; tension at the top snaps the line, a slack line too long lets it go.
--  * The catch ("FishCaught"): the fish leaps out of the water to you, a catch card (rarity, weight, NEW / RECORD),
--    a golden burst and fanfare for a Trophy.
--  * Everyone's rod: players with the Fishing attribute get a rod, a line and a bobber at FishingWater (FishingState
--    Bite / Fight splash and jerk it), so anglers can be seen by the water.
-- Moving ends the session (the server checks too). Events: "FishCast", "FishBite", "FishSpook", "FishMiss",
-- "FishFight", "FishCaught", "FishEnd".
-- API: FishingUi.Start(), FishingUi.Cast(spotAnchor), FishingUi.Busy() -> boolean

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Fish = require(Shared:WaitForChild("Online"):WaitForChild("Fish"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local FishingUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local GOOD = Color3.fromRGB(110, 230, 120)
local BAD = Color3.fromRGB(255, 100, 90)
local WATER_WHITE = Color3.fromRGB(225, 240, 255)

local SPOT_TAG = "FishingSpot"
local SPOT_FX_RANGE = 160
local ROD_LENGTH = 6.5
local CAST_TIME = 0.85
local OTHERS_RANGE = 220

type Rig = { Rod: BasePart, Tip: Attachment, Bobber: BasePart, BobberAttachment: Attachment, Beam: Beam, Folder: Folder }

-- the local session
local phase: string? = nil -- "Casting" | "Wait" | "Bite" | "Fight"
local water: Vector3? = nil
local castStart = 0
local castFrom = Vector3.zero
local biteUntil = 0
local nibbleAt = 0
local fight: any = nil
local holding = false
local moveTime = 0
local stopSent = false

local rigs: { [Player]: Rig } = {}
local fxFolder: Folder
local statusGui: ScreenGui
local status: Frame
local statusLabel: TextLabel
local hookButton: TextButton
local fightPanel: Frame
local fightTitle: TextLabel
local tensionFill: Frame
local tensionZone: Frame
local tensionNeedle: Frame
local progressFill: Frame
local reelButton: TextButton
local card: Frame
local spotFx: { [BasePart]: { Next: number, Jump: number } } = {}
local started = false

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

function FishingUi.Busy(): boolean
	return phase ~= nil
end

----------------------------------------------------------------------------------------------------
-- Effects
----------------------------------------------------------------------------------------------------

local function fxPart(props: { [string]: any }): BasePart
	local part = Instance.new(props.ClassName or "Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		if k ~= "ClassName" then
			(part :: any)[k] = v
		end
	end
	part.Parent = fxFolder
	return part
end

local function ring(at: Vector3, size: number, time: number, color: Color3?, transparency: number?)
	local part = fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.1, 1, 1),
		CFrame = CFrame.new(at + Vector3.new(0, 0.08, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Neon,
		Color = color or WATER_WHITE,
		Transparency = transparency or 0.35,
	})
	TweenService:Create(part, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.new(0.1, size, size), Transparency = 1 }):Play()
	Debris:AddItem(part, time + 0.1)
end

local function droplets(at: Vector3, count: number, speed: number)
	local holder = fxPart({ Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(at), Transparency = 1 })
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new(WATER_WHITE, Color3.fromRGB(120, 190, 255))
	emitter.LightEmission = 0.6
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0.1) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(0.4, 0.8)
	emitter.Speed = NumberRange.new(speed * 0.6, speed)
	emitter.SpreadAngle = Vector2.new(35, 35)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Acceleration = Vector3.new(0, -40, 0)
	emitter.Rate = 0
	emitter.Parent = holder
	emitter:Emit(count)
	Debris:AddItem(holder, 1.2)
end

local function splash(at: Vector3, big: boolean?)
	ring(at, if big then 9 else 5, if big then 0.9 else 0.6)
	if big then
		task.delay(0.12, ring, at, 6, 0.7)
	end
	droplets(at, if big then 26 else 12, if big then 16 else 9)
	OnlineUi.Sound("cast_water", at, { Volume = if big then 1 else 0.6 })
end

-- A little fish made of parts (the jump at a spot, the catch leaping to you).
local function fishModel(color: Color3, accent: Color3, size: number): Model
	local model = Instance.new("Model")
	local body = fxPart({ Name = "Body", Shape = Enum.PartType.Ball, Size = Vector3.new(2.2, 1, 0.75) * size, Color = color, Material = Enum.Material.SmoothPlastic, CFrame = CFrame.new() })
	body.Parent = model
	local tail = fxPart({ Name = "Tail", ClassName = "WedgePart", Size = Vector3.new(0.15, 0.9, 0.8) * size, Color = accent, Material = Enum.Material.SmoothPlastic, CFrame = CFrame.new() })
	tail.Parent = model
	local fin = fxPart({ Name = "Fin", ClassName = "WedgePart", Size = Vector3.new(0.12, 0.45, 0.7) * size, Color = accent, Material = Enum.Material.SmoothPlastic, CFrame = CFrame.new() })
	fin.Parent = model
	model.PrimaryPart = body
	model:SetAttribute("Size", size)
	model.Parent = fxFolder
	return model
end

local function poseFish(model: Model, cf: CFrame)
	local size = model:GetAttribute("Size") or 1
	local body = model:FindFirstChild("Body") :: BasePart?
	local tail = model:FindFirstChild("Tail") :: BasePart?
	local fin = model:FindFirstChild("Fin") :: BasePart?
	if not body or not tail or not fin then
		return
	end
	body.CFrame = cf
	tail.CFrame = cf * CFrame.new(-1.25 * size, 0, 0) * CFrame.Angles(0, math.rad(90), 0)
	fin.CFrame = cf * CFrame.new(0, 0.55 * size, 0) * CFrame.Angles(0, math.rad(-90), 0)
end

-- A fish arcing from `from` to `to` over `time`, spinning; returns when it lands.
local function leap(model: Model, from: Vector3, to: Vector3, height: number, time: number)
	local start = os.clock()
	local dir = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local yaw = if dir.Magnitude > 0.01 then math.atan2(-dir.Z, dir.X) else 0
	while true do
		local t = math.clamp((os.clock() - start) / time, 0, 1)
		local p = from:Lerp(to, t) + Vector3.new(0, math.sin(t * math.pi) * height, 0)
		poseFish(model, CFrame.new(p) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(0, 0, math.rad(60 - 120 * t)) * CFrame.Angles(math.sin(t * 20) * 0.4, 0, 0))
		if t >= 1 then
			break
		end
		RunService.RenderStepped:Wait()
	end
end

local function spotJump(spot: BasePart)
	local at = spot:GetAttribute("Water")
	if typeof(at) ~= "Vector3" then
		return
	end
	task.spawn(function()
		local model = fishModel(Color3.fromRGB(150, 170, 190), Color3.fromRGB(90, 110, 140), 0.55)
		local a = math.random() * math.pi * 2
		local from = at + Vector3.new(math.cos(a) * 1.5, 0, math.sin(a) * 1.5)
		local to = at - Vector3.new(math.cos(a) * 1.5, 0, math.sin(a) * 1.5)
		splash(from, false)
		leap(model, from, to, 2.2, 0.55)
		splash(to, false)
		model:Destroy()
	end)
end

local function stepSpots()
	local root = rootPart()
	if not root or not OnlineClient.InWorld() then
		return
	end
	local now = os.clock()
	for _, spot in CollectionService:GetTagged(SPOT_TAG) do
		if spot:IsA("BasePart") then
			local at = spot:GetAttribute("Water")
			if typeof(at) == "Vector3" and (root.Position - at).Magnitude <= SPOT_FX_RANGE then
				local state = spotFx[spot]
				if not state then
					state = { Next = now + math.random() * 2, Jump = now + 6 + math.random() * 10 }
					spotFx[spot] = state
				end
				if now >= state.Next then
					state.Next = now + 2.2 + math.random()
					ring(at, 4.5, 1.6, Color3.fromRGB(200, 230, 255), 0.45)
					task.delay(0.5, ring, at, 3, 1.3, Color3.fromRGB(200, 230, 255), 0.55)
				end
				if now >= state.Jump and phase == nil then
					state.Jump = now + 9 + math.random() * 14
					spotJump(spot)
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Rods, lines and bobbers (every angler)
----------------------------------------------------------------------------------------------------

local function makeRig(owner: Player): Rig
	local folder = Instance.new("Folder")
	folder.Name = "Rod_" .. owner.Name
	folder.Parent = fxFolder
	local rod = fxPart({ Size = Vector3.new(0.14, 0.14, ROD_LENGTH), Color = Color3.fromRGB(110, 76, 44), Material = Enum.Material.Wood })
	rod.Parent = folder
	local reel = fxPart({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 0.45, 0.45), Color = Color3.fromRGB(180, 180, 190), Material = Enum.Material.Metal })
	reel.Name = "Reel"
	reel.Parent = rod
	local tip = Instance.new("Attachment")
	tip.Position = Vector3.new(0, 0, -ROD_LENGTH / 2)
	tip.Parent = rod
	local bobber = fxPart({ Shape = Enum.PartType.Ball, Size = Vector3.new(0.55, 0.55, 0.55), Color = Color3.fromRGB(235, 60, 50), Material = Enum.Material.SmoothPlastic })
	bobber.Parent = folder
	local cap = fxPart({ Shape = Enum.PartType.Ball, Size = Vector3.new(0.32, 0.32, 0.32), Color = Color3.new(1, 1, 1), Material = Enum.Material.SmoothPlastic })
	cap.Name = "Cap"
	cap.Parent = bobber
	local bobberAttachment = Instance.new("Attachment")
	bobberAttachment.Parent = bobber
	local beam = Instance.new("Beam")
	beam.Attachment0 = tip
	beam.Attachment1 = bobberAttachment
	beam.Width0 = 0.05
	beam.Width1 = 0.05
	beam.FaceCamera = true
	beam.LightInfluence = 0
	beam.Color = ColorSequence.new(Color3.fromRGB(240, 240, 240))
	beam.Transparency = NumberSequence.new(0.2)
	beam.CurveSize0 = 0
	beam.CurveSize1 = -1.5
	beam.Segments = 12
	beam.Parent = rod
	return { Rod = rod, Tip = tip, Bobber = bobber, BobberAttachment = bobberAttachment, Beam = beam, Folder = folder }
end

local function dropRig(owner: Player)
	local rig = rigs[owner]
	if rig then
		rigs[owner] = nil
		rig.Folder:Destroy()
	end
end

-- Poses a rig: the rod held out from the body toward the water, the bobber at `bobberAt`.
local function poseRig(rig: Rig, root: BasePart, target: Vector3, bobberAt: Vector3, tension: number)
	local toWater = Vector3.new(target.X - root.Position.X, 0, target.Z - root.Position.Z)
	local forward = if toWater.Magnitude > 0.1 then toWater.Unit else root.CFrame.LookVector
	local right = forward:Cross(Vector3.yAxis)
	local hand = root.Position + right * 0.9 + Vector3.new(0, 0.8, 0) + forward * 0.6
	local bend = 0.85 - tension * 0.35 -- a taut line pulls the rod down
	local dir = (forward * math.cos(bend) + Vector3.yAxis * math.sin(bend)).Unit
	local center = hand + dir * (ROD_LENGTH / 2)
	rig.Rod.CFrame = CFrame.lookAt(center, center + dir)
	local reel = rig.Rod:FindFirstChild("Reel")
	if reel and reel:IsA("BasePart") then
		reel.CFrame = rig.Rod.CFrame * CFrame.new(0, -0.15, ROD_LENGTH / 2 - 0.8) * CFrame.Angles(0, math.rad(90), 0)
	end
	rig.Bobber.CFrame = CFrame.new(bobberAt)
	local cap = rig.Bobber:FindFirstChild("Cap")
	if cap and cap:IsA("BasePart") then
		cap.CFrame = CFrame.new(bobberAt + Vector3.new(0, 0.22, 0))
	end
	rig.Beam.CurveSize1 = -1.5 * (1 - math.clamp(tension, 0, 1))
	rig.Beam.Color = ColorSequence.new(Color3.fromRGB(240, 240, 240):Lerp(BAD, math.clamp((tension - 0.6) / 0.4, 0, 1)))
end

local function stepOthers(now: number)
	local myRoot = rootPart()
	for _, other in Players:GetPlayers() do
		if other ~= player then
			-- nobody fishing (the usual case): one attribute read per player, nothing else
			if other:GetAttribute("Fishing") ~= true and not rigs[other] then
				continue
			end
			local target = other:GetAttribute("FishingWater")
			local character = other.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			local near = myRoot and root and root:IsA("BasePart") and (root.Position - myRoot.Position).Magnitude <= OTHERS_RANGE
			if other:GetAttribute("Fishing") == true and typeof(target) == "Vector3" and near then
				local rig = rigs[other] or makeRig(other)
				rigs[other] = rig
				local state = other:GetAttribute("FishingState")
				local bob = math.sin(now * 3 + other.UserId % 7) * 0.12
				local offset = Vector3.new(0, 0.25 + bob, 0)
				local tension = 0.2
				if state == "Bite" then
					offset = Vector3.new(0, -0.35, 0)
				elseif state == "Fight" then
					offset = Vector3.new(math.sin(now * 13) * 0.8, 0.1 + math.abs(math.sin(now * 9)) * 0.3, math.cos(now * 11) * 0.8)
					tension = 0.7
					if math.random() < 0.03 then
						droplets(target, 6, 7)
					end
				end
				poseRig(rig, root :: BasePart, target, target + offset, tension)
			elseif rigs[other] then
				dropRig(other)
			end
		end
	end
	for other in rigs do
		if other ~= player and other.Parent ~= Players then
			dropRig(other)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- HUD: status pill, hook button, the fight panel, the catch card
----------------------------------------------------------------------------------------------------

local function buildHud()
	statusGui = OnlineUi.Gui("OnlineFishing", 32)
	status = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -244),
		Size = UDim2.fromOffset(0, 40),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.15,
		Visible = false,
		Parent = statusGui,
	}, {
		UiKit.Corner(10),
		UiKit.Stroke(GOLD_DEEP, 1.5),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 8) }),
		UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center, Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	UiKit.AutoScale(status, 820)
	statusLabel = UiKit.Label({ LayoutOrder = 1, Size = UDim2.fromOffset(0, 28), AutomaticSize = Enum.AutomaticSize.X, Text = "", RichText = true, TextSize = 15, Parent = status })
	UiKit.Button({ LayoutOrder = 2, Size = UDim2.fromOffset(28, 28), Text = "×", TextSize = 16, BackgroundColor3 = Theme.PanelLight, TextColor3 = Theme.Subtext, Parent = status }, function()
		OnlineClient.Send("FishStop")
	end)

	hookButton = UiKit.Create("TextButton", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -296),
		Size = UDim2.fromOffset(220, 56),
		BackgroundColor3 = GOLD,
		AutoButtonColor = false,
		Text = "! HOOK IT !",
		TextColor3 = INK,
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Visible = false,
		Parent = statusGui,
	}, { UiKit.Corner(12), UiKit.Stroke(Color3.new(1, 1, 1), 2) })
	UiKit.AutoScale(hookButton, 820)

	fightPanel = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -236),
		Size = UDim2.fromOffset(440, 132),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.1,
		Visible = false,
		Parent = statusGui,
	}, { UiKit.Corner(12), UiKit.Stroke(GOLD_DEEP, 1.5) })
	UiKit.AutoScale(fightPanel, 820)
	fightTitle = UiKit.Label({ Position = UDim2.fromOffset(14, 6), Size = UDim2.new(1, -28, 0, 22), Text = "", TextSize = 16, Font = Enum.Font.GothamBlack, RichText = true, Parent = fightPanel })
	local tensionBack = UiKit.Create("Frame", { Position = UDim2.fromOffset(14, 34), Size = UDim2.new(1, -28, 0, 22), BackgroundColor3 = Color3.fromRGB(8, 7, 12), ClipsDescendants = true, Parent = fightPanel }, { UiKit.Corner(6) })
	UiKit.Create("Frame", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromScale(0.1, 1), BackgroundColor3 = Color3.fromRGB(120, 30, 30), BorderSizePixel = 0, Parent = tensionBack })
	tensionZone = UiKit.Create("Frame", { Size = UDim2.fromScale(0.3, 1), BackgroundColor3 = GOOD, BackgroundTransparency = 0.45, BorderSizePixel = 0, Parent = tensionBack })
	tensionFill = UiKit.Create("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Color3.fromRGB(240, 240, 250), BackgroundTransparency = 0.75, BorderSizePixel = 0, Parent = tensionBack })
	tensionNeedle = UiKit.Create("Frame", { AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.new(0, 4, 1, 0), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Parent = tensionBack })
	UiKit.Label({ Position = UDim2.fromOffset(14, 56), Size = UDim2.new(1, -28, 0, 14), Text = "TENSION: keep the needle in the green", TextColor3 = Theme.Subtext, Font = Enum.Font.GothamBold, TextSize = 10, TextXAlignment = Enum.TextXAlignment.Left, Parent = fightPanel })
	local progressBack = UiKit.Create("Frame", { Position = UDim2.fromOffset(14, 74), Size = UDim2.new(1, -170, 0, 14), BackgroundColor3 = Color3.fromRGB(8, 7, 12), Parent = fightPanel }, { UiKit.Corner(5) })
	progressFill = UiKit.Create("Frame", { Size = UDim2.fromScale(0.2, 1), BackgroundColor3 = Color3.fromRGB(90, 180, 255), Parent = progressBack }, { UiKit.Corner(5) })
	UiKit.Label({ Position = UDim2.fromOffset(14, 92), Size = UDim2.new(1, -170, 0, 30), Text = `Hold {Keybinds.ActionLabel(player, "Interact")} or the REEL button to reel. Let go when it pulls.`, TextWrapped = true, TextColor3 = Theme.Subtext, Font = Enum.Font.Gotham, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Parent = fightPanel })
	reelButton = UiKit.Create("TextButton", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -14, 1, -12),
		Size = UDim2.fromOffset(136, 56),
		BackgroundColor3 = GOLD,
		AutoButtonColor = false,
		Text = "REEL",
		TextColor3 = INK,
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		Parent = fightPanel,
	}, { UiKit.Corner(10) })

	card = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -300),
		Size = UDim2.fromOffset(360, 92),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.08,
		Visible = false,
		Parent = statusGui,
	}, { UiKit.Corner(12) })
	UiKit.AutoScale(card, 820)
end

local function setStatus(text: string?)
	if text then
		statusLabel.Text = text
		status.Visible = true
	else
		status.Visible = false
	end
end

local function showCard(data: any)
	for _, child in card:GetChildren() do
		if not child:IsA("UICorner") and not child:IsA("UIScale") then
			child:Destroy()
		end
	end
	local rarity = Fish.Rarity(data.Rarity) or Fish.Rarities[1]
	UiKit.Stroke(rarity.Color, 2).Parent = card
	local tags = {}
	if data.New then
		table.insert(tags, `<font color="#78e678">NEW!</font>`)
	end
	if data.Record then
		table.insert(tags, `<font color="#ffd75a">RECORD!</font>`)
	end
	UiKit.Label({ Position = UDim2.fromOffset(16, 8), Size = UDim2.new(1, -32, 0, 16), Text = string.upper(rarity.Name) .. (if #tags > 0 then "   " .. table.concat(tags, "  ") else ""), RichText = true, TextColor3 = rarity.Color, Font = Enum.Font.GothamBlack, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, Parent = card })
	UiKit.Label({ Position = UDim2.fromOffset(16, 26), Size = UDim2.new(1, -32, 0, 28), Text = tostring(data.Name), TextColor3 = Theme.Text, Font = Enum.Font.GothamBlack, TextSize = 22, TextXAlignment = Enum.TextXAlignment.Left, Parent = card })
	UiKit.Label({
		Position = UDim2.fromOffset(16, 58),
		Size = UDim2.new(1, -32, 0, 24),
		Text = string.format("%.2f lb  ·  worth %d gold  ·  +%d Fishing XP", tonumber(data.Weight) or 0, tonumber(data.Price) or 0, tonumber(data.Xp) or 0),
		TextColor3 = Theme.Subtext,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	card.Visible = true
	local scale = card:FindFirstChildOfClass("UIScale")
	if scale then
		local base = scale.Scale
		scale.Scale = base * 0.6
		TweenService:Create(scale, OnlineUi.POP, { Scale = base }):Play()
	end
	local token = os.clock()
	card:SetAttribute("Token", token)
	task.delay(if data.Rarity == "Trophy" then 6 else 3.5, function()
		if card:GetAttribute("Token") == token then
			card.Visible = false
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Local session
----------------------------------------------------------------------------------------------------

local function endSession(message: string?, color: Color3?)
	phase = nil
	water = nil
	fight = nil
	holding = false
	hookButton.Visible = false
	fightPanel.Visible = false
	dropRig(player)
	if message then
		setStatus(`<font color="{OnlineUi.Hex(color or Theme.Subtext)}">{OnlineUi.EscapeRich(message)}</font>`)
		local token = os.clock()
		status:SetAttribute("Token", token)
		task.delay(1.8, function()
			if status:GetAttribute("Token") == token and phase == nil then
				setStatus(nil)
			end
		end)
	else
		setStatus(nil)
	end
end

function FishingUi.Cast(spot: BasePart)
	if phase ~= nil then
		return
	end
	local id = spot:GetAttribute("SpotId")
	if type(id) == "string" then
		OnlineClient.Send("FishCast", id)
	end
end

local function hook()
	if phase == "Bite" then
		OnlineClient.Send("FishHook")
		hookButton.Visible = false
		setStatus(`<font color="{OnlineUi.Hex(GOLD)}">Hooked!</font>`)
	elseif phase == "Wait" then
		OnlineClient.Send("FishHook") -- too early: the server spooks the fish
	end
end

local function startFight(data: any)
	local rarity = Fish.Rarity(data.Rarity) or Fish.Rarities[1]
	local d = math.clamp(math.floor(tonumber(data.Difficulty) or 1), 1, #Fish.Difficulty)
	local tuning = Fish.Difficulty[d]
	fight = {
		Tuning = tuning,
		Tension = 0.35,
		Progress = Fish.StartProgress,
		NextSurge = os.clock() + tuning.SurgeEvery,
		Slack = 0,
		Shake = 0,
		Sent = false,
	}
	phase = "Fight"
	setStatus(nil)
	local name = if data.Known and data.Name then data.Name else (if rarity.Id == "Common" then "Something" elseif rarity.Id == "Trophy" then "Something ENORMOUS" else "Something " .. string.lower(rarity.Name))
	fightTitle.Text = `<font color="{OnlineUi.Hex(rarity.Color)}">{OnlineUi.EscapeRich(name)}</font> is on the line!`
	local low = Fish.SweetCentre - tuning.Zone / 2
	tensionZone.Position = UDim2.fromScale(low, 0)
	tensionZone.Size = UDim2.fromScale(tuning.Zone, 1)
	fightPanel.Visible = true
	OnlineUi.Sound(if rarity.Id == "Trophy" or rarity.Id == "Epic" then "atk_smash" else "cast_swing")
end

local function stepFight(dt: number, now: number)
	local f = fight
	if not f or f.Sent then
		return
	end
	local t = f.Tuning
	local reel = holding
	if reel then
		f.Tension += t.Rise * dt
	else
		f.Tension -= t.Fall * dt
	end
	if now >= f.NextSurge then
		f.NextSurge = now + t.SurgeEvery * (0.6 + math.random() * 0.8)
		if math.random() < 0.75 then
			f.Tension += t.Surge * (0.5 + math.random() * 0.5)
			f.Shake = 0.25
			if water then
				droplets(water, 8, 9)
			end
			OnlineUi.Sound("cast_water", water, { Volume = 0.4 })
		else
			f.Tension -= t.Surge * 0.6 -- the fish darts toward you: slack
		end
	end
	f.Tension = math.clamp(f.Tension, 0, 1)
	local low, high = Fish.SweetCentre - t.Zone / 2, Fish.SweetCentre + t.Zone / 2
	local inZone = f.Tension >= low and f.Tension <= high
	if inZone then
		f.Progress += t.Rate * dt
	else
		f.Progress -= t.Drain * dt
	end
	f.Slack = if f.Tension <= 0.02 then f.Slack + dt else 0
	-- the panel
	tensionNeedle.Position = UDim2.fromScale(f.Tension, 0)
	tensionFill.Size = UDim2.fromScale(f.Tension, 1)
	tensionNeedle.BackgroundColor3 = if inZone then GOOD elseif f.Tension > 0.88 then BAD else Color3.new(1, 1, 1)
	progressFill.Size = UDim2.fromScale(math.clamp(f.Progress, 0, 1), 1)
	progressFill.BackgroundColor3 = Color3.fromRGB(90, 180, 255):Lerp(GOLD, math.clamp(f.Progress, 0, 1))
	reelButton.BackgroundColor3 = if reel then Color3.fromRGB(255, 230, 150) else GOLD
	f.Shake = math.max(f.Shake - dt, 0)
	fightPanel.Position = UDim2.new(0.5, if f.Shake > 0 then math.random(-5, 5) else 0, 1, -236 + (if f.Shake > 0 then math.random(-3, 3) else 0))
	-- outcomes
	if f.Tension >= 1 then
		f.Sent = true
		OnlineClient.Send("FishLand", false, "Snap")
	elseif f.Progress <= 0 or f.Slack > 2.2 then
		f.Sent = true
		OnlineClient.Send("FishLand", false, "Escape")
	elseif f.Progress >= 1 then
		f.Sent = true
		OnlineClient.Send("FishLand", true)
	end
end

local function stepLocal(dt: number, now: number)
	local root = rootPart()
	if not phase or not root or not water then
		return
	end
	-- moving reels in
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.MoveDirection.Magnitude > 0.2 then
		moveTime += dt
		if moveTime > 0.15 and not stopSent then
			stopSent = true
			OnlineClient.Send("FishStop")
		end
	else
		moveTime = 0
	end
	local rig = rigs[player] or makeRig(player)
	rigs[player] = rig
	local target = water
	local bobberAt: Vector3
	local tension = 0.15
	if phase == "Casting" then
		local t = math.clamp((now - castStart) / CAST_TIME, 0, 1)
		bobberAt = castFrom:Lerp(target, t) + Vector3.new(0, math.sin(t * math.pi) * 7, 0)
		if t >= 1 then
			phase = "Wait"
			nibbleAt = now + 1.5 + math.random() * 2
			splash(target, false)
			setStatus(`Waiting for a bite...  <font color="#aaaaaa">(move to reel in)</font>`)
		end
	elseif phase == "Wait" then
		bobberAt = target + Vector3.new(0, 0.22 + math.sin(now * 3) * 0.1, 0)
		if now >= nibbleAt then
			nibbleAt = now + 1.2 + math.random() * 2.4
			bobberAt -= Vector3.new(0, 0.25, 0)
			ring(target, 2.5, 0.5, nil, 0.5)
		end
	elseif phase == "Bite" then
		bobberAt = target + Vector3.new(0, -0.45 + math.sin(now * 30) * 0.08, 0)
		tension = 0.5
		local left = biteUntil - now
		hookButton.Text = if left > 0 then "! HOOK IT !" else "..."
	else
		local f = fight
		local pull = if f then f.Tension else 0.5
		bobberAt = target + Vector3.new(math.sin(now * 11) * (0.4 + pull), 0.05 + math.abs(math.sin(now * 7)) * 0.3, math.cos(now * 9) * (0.4 + pull))
		tension = pull
		stepFight(dt, now)
	end
	poseRig(rig, root, target, bobberAt, tension)
end

local function popBang(at: Vector3, color: Color3)
	local holder = fxPart({ Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(at), Transparency = 1 })
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
	emitter.LightEmission = 1
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0) })
	emitter.Lifetime = NumberRange.new(0.6, 1.1)
	emitter.Speed = NumberRange.new(8, 16)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.Parent = holder
	emitter:Emit(40)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 18
	light.Brightness = 4
	light.Parent = holder
	TweenService:Create(light, TweenInfo.new(0.8), { Brightness = 0 }):Play()
	Debris:AddItem(holder, 1.5)
end

local function caught(data: any)
	local root = rootPart()
	local from = water or (root and root.Position) or Vector3.zero
	local def = Fish.Species[data.Id]
	endSession(nil)
	showCard(data)
	OnlineUi.Sound(if data.Rarity == "Trophy" then "victory" elseif data.New then "boon_pickup" else "obol_pickup")
	if not root or not def then
		return
	end
	task.spawn(function()
		splash(from, true)
		local model = fishModel(def.Color, def.Accent, math.clamp(def.Size, 0.5, 2.4))
		local to = root.Position + Vector3.new(0, 1.5, 0)
		leap(model, from, to, 6 + def.Size * 2, 0.75)
		local rarity = Fish.Rarity(def.Rarity) or Fish.Rarities[1]
		popBang(to, rarity.Color)
		if data.Rarity == "Trophy" then
			for i = 1, 3 do
				task.delay(i * 0.18, popBang, to + Vector3.new(math.random(-3, 3), math.random(1, 3), math.random(-3, 3)), GOLD)
			end
		end
		model:Destroy()
	end)
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function onEvent(kind: string, data: any)
	if kind == "FishCast" then
		if type(data) ~= "table" or typeof(data.Water) ~= "Vector3" then
			return
		end
		local root = rootPart()
		water = data.Water
		phase = "Casting"
		castStart = os.clock()
		castFrom = if root then root.Position + Vector3.new(0, 4, 0) else data.Water
		moveTime = 0
		stopSent = false
		OnlineUi.Sound("cast_throw")
		setStatus(if data.Lure then `Casting...  <font color="#ffe678">(Glimmer Lure)</font>` else "Casting...")
	elseif kind == "FishBite" then
		if not water then
			return
		end
		phase = "Bite"
		biteUntil = os.clock() + (if type(data) == "table" and tonumber(data.Window) then data.Window else 1.2)
		splash(water, true)
		hookButton.Visible = true
		hookButton.Text = "! HOOK IT !"
		local scale = hookButton:FindFirstChildOfClass("UIScale")
		if scale then
			local base = scale.Scale
			scale.Scale = base * 1.35
			TweenService:Create(scale, OnlineUi.POP, { Scale = base }):Play()
		end
		setStatus(`<font color="{OnlineUi.Hex(GOLD)}">A bite! Press {Keybinds.ActionLabel(player, "Interact")}!</font>`)
		OnlineUi.Sound("hit")
	elseif kind == "FishSpook" then
		if phase then
			setStatus(`<font color="{OnlineUi.Hex(BAD)}">Too early! Wait for the bobber to go under.</font>`)
			if water then
				ring(water, 4, 0.5, BAD, 0.4)
			end
		end
	elseif kind == "FishMiss" then
		if phase then
			phase = "Wait"
			hookButton.Visible = false
			local left = if type(data) == "table" and tonumber(data.Left) then data.Left else 1
			setStatus(`<font color="{OnlineUi.Hex(BAD)}">It slipped the hook!</font>  Waiting again ({left} more chance{if left == 1 then "" else "s"})...`)
		end
	elseif kind == "FishFight" then
		if type(data) == "table" and water then
			hookButton.Visible = false
			startFight(data)
		end
	elseif kind == "FishCaught" then
		if type(data) == "table" then
			caught(data)
		end
	elseif kind == "FishEnd" then
		local reason = if type(data) == "table" and type(data.Reason) == "string" then data.Reason else nil
		if reason and string.find(reason, "snapped") and water then
			ring(water, 6, 0.5, BAD, 0.3)
			OnlineUi.Sound("hit")
		end
		endSession(reason, if reason and (string.find(reason, "snapped") or string.find(reason, "away")) then BAD else nil)
	elseif kind == "InWorld" then
		if data ~= true then
			endSession(nil)
		end
	end
end

function FishingUi.Start()
	if started then
		return
	end
	started = true
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "FishingFx"
	fxFolder.Parent = workspace.CurrentCamera or workspace
	buildHud()
	OnlineClient.Changed:Connect(onEvent)

	local function pressReel(down: boolean)
		holding = down
	end
	reelButton.MouseButton1Down:Connect(function()
		pressReel(true)
	end)
	reelButton.MouseButton1Up:Connect(function()
		pressReel(false)
	end)
	reelButton.MouseLeave:Connect(function()
		local ok, key = pcall(Keybinds.Get, player, "Interact")
		if not UserInputService:IsKeyDown(if ok and typeof(key) == "EnumItem" then key else Enum.KeyCode.F) then
			pressReel(false)
		end
	end)
	hookButton.Activated:Connect(hook)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not phase or not Keybinds.Pressed("Interact", input.KeyCode) then
			return
		end
		if gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		if phase == "Fight" then
			pressReel(true)
		else
			hook()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if Keybinds.Pressed("Interact", input.KeyCode) then
			pressReel(false)
		end
	end)

	local spotClock = 0
	RunService.RenderStepped:Connect(function(dt: number)
		local now = os.clock()
		local ok, err = pcall(stepLocal, dt, now)
		if not ok then
			warn(`[FishingUi] {err}`)
			endSession(nil)
		end
		pcall(stepOthers, now)
		spotClock += dt
		if spotClock >= 0.25 then
			spotClock = 0
			pcall(stepSpots)
		end
	end)
	player.CharacterRemoving:Connect(function()
		if phase then
			endSession(nil)
		end
	end)
end

return FishingUi
