-- Client side of the round events (the Godot build's arena_event_ctl.gd + fx/arena_event_fx.gd): turns the VS
-- AI MatchState (Storm, Orb) and Remotes.ArenaEvent ("OrbSpawned" / "OrbDestroyed" / "StormClosing"), plus the
-- orb's Health attribute, into the look of the centre orb and the closing storm. The HUD side (clock, orbs
-- claimed, announcements, the in-storm warning) is MatchHudController's. Purely cosmetic; built from
-- Roblox primitives in the house style (Neon parts and tweens, ToonFx bursts) after the approved Blender
-- designs (vfx/arena_events_toon):
--   The orb: a violet diamond (deeper band and a white-hot core) bobbing and turning over the dais, three
--     chips and a few motes circling it, a double floor ring. Every hit flashes it, wobbles it and sparks
--     on the side facing the nearest fighter; its colour cracks toward a hot pink as its health drops. It
--     pops in with gathering motes; it breaks into shards with two rings, and streams of motes fly to each
--     living member of the team that claimed it, whose body then glows violet for a moment.
--   The storm: a dark translucent toxic sludge laid over the floor outside the safe circle (a SurfaceGui
--     circle with a very wide stroke on a flat part over the arena), a jagged acid foam rim with a toxic
--     green line and a white-hot core, a faint wall of light standing on the rim, and bubbles that swell
--     on the sludge and pop with a small ring.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Storm = require(Shared:WaitForChild("Storm"))
local MatchController = require(script.Parent.MatchController)
local ToonFx = require(script.Parent.ToonFx)
local HighlightController = require(script.Parent.HighlightController)

local ArenaEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ArenaEvent")

local ArenaEventController = {}

local ORB_COLOR = Color3.fromRGB(170, 120, 255)
local ORB_DEEP = Color3.fromRGB(96, 52, 196)
local ORB_CRACK = Color3.fromRGB(255, 120, 200)
local WHITE = Color3.new(1, 1, 1)
local TEAM_COLORS = { A = Color3.fromRGB(70, 140, 220), B = Color3.fromRGB(220, 110, 60) }
local CLAIM_FILL = Color3.fromRGB(158, 107, 255)
local CLAIM_EDGE = Color3.fromRGB(230, 209, 255)
local CLAIM_GLOW_TIME = 0.9
local SLUDGE = Color3.fromRGB(8, 26, 10)
local FOAM = Color3.fromRGB(52, 150, 14)
local RIM = Color3.fromRGB(90, 230, 20)
local RIM_CORE = Color3.fromRGB(218, 255, 155)
local BUBBLE = Color3.fromRGB(41, 107, 20)
local POP = Color3.fromRGB(140, 242, 64)
local PIXELS_PER_STUD = 6
local WALL_SEGMENTS = 48
local WALL_HEIGHT = 6
local BUBBLE_EVERY = 0.06 -- seconds between bubbles somewhere in the storm
local MAX_BUBBLES = 40

local folder: Folder
local rng = Random.new()

-- the orb
local orbModel: Model? = nil
local orbShown = false
local orbParts: { Diamond: BasePart, Core: BasePart, Chips: { BasePart }, Motes: { BasePart }, Rings: { BasePart }, Light: PointLight }? = nil
local orbBase = Vector3.zero
local orbBorn = 0
local orbHp = -1
local orbFlash = 0
local orbWobble = 99
local orbConnection: RBXScriptConnection? = nil
local claimTokens: { [Model]: number } = {}

-- the storm
local storm: any = nil
local stormShown = false
local overlayPart: Part
local stormGui: SurfaceGui
local stormFrames: { Frame } = {} -- sludge, foam, rim, core: circles of the safe radius whose strokes draw outward
local wallParts: { BasePart } = {}
local bubbles: { { Part: BasePart, Born: number, Grow: number, Size: number } } = {}
local bubbleClock = 0
local stormCentre = Vector3.zero
local stormRadius = -1

local function now(): number
	return os.clock()
end

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(p :: any)[key] = value
	end
	p.Parent = folder
	return p
end

local function floorY(): number
	return Config.Arena.FloorY
end

----------------------------------------------------------------------------------------------------
-- The orb
----------------------------------------------------------------------------------------------------

local function dropOrb()
	if orbConnection then
		orbConnection:Disconnect()
		orbConnection = nil
	end
	if orbParts then
		orbParts.Diamond:Destroy()
		orbParts.Core:Destroy()
		for _, list in { orbParts.Chips, orbParts.Motes, orbParts.Rings } do
			for _, p in list do
				p:Destroy()
			end
		end
	end
	orbParts = nil
	orbShown = false
	orbHp = -1
end

-- The fighter most likely to have struck the orb: the nearest living one.
local function striker(): Model?
	local best, bestDistance = nil, 60
	for _, model in CollectionService:GetTagged("Combatant") do
		local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root and model:GetAttribute("Objective") ~= true and (model:GetAttribute("Health") or 0) > 0 then
			local offset = root.Position - orbBase
			local distance = Vector2.new(offset.X, offset.Z).Magnitude
			if distance < bestDistance then
				best, bestDistance = model, distance
			end
		end
	end
	return best
end

local function onOrbHealth()
	local model = orbModel
	if not model or not orbParts then
		return
	end
	local hp = model:GetAttribute("Health") or 0
	if orbHp >= 0 and hp < orbHp then
		orbFlash = 0.15
		orbWobble = 0
		-- sparks on the side facing the striker (toward the camera when nobody is near)
		local aim = Vector3.zAxis
		local hitter = striker()
		local root = hitter and hitter:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			local flatAim = Vector3.new(root.Position.X - orbBase.X, 0, root.Position.Z - orbBase.Z)
			if flatAim.Magnitude > 0.1 then
				aim = flatAim.Unit
			end
		end
		local at = orbBase + aim * Config.ArenaEvents.OrbSize * 0.45
		ToonFx.Sparks(at, ORB_COLOR, 5, 2.4, 0.25, aim, 50)
		ToonFx.Core(at, ORB_COLOR, 1.2, 0.15)
	end
	orbHp = hp
end

local function showOrb(position: Vector3, model: Model?)
	if orbShown then
		if model and model ~= orbModel then
			-- the orb's model arrived after it was first shown: follow its health from now on
			orbModel = model
			if orbConnection then
				orbConnection:Disconnect()
			end
			orbConnection = model:GetAttributeChangedSignal("Health"):Connect(onOrbHealth)
			onOrbHealth()
		end
		return
	end
	dropOrb()
	orbShown = true
	orbModel = model
	orbBase = Vector3.new(position.X, floorY() + Config.ArenaEvents.OrbHeight, position.Z)
	orbBorn = now()
	orbHp = -1
	orbFlash = 0
	orbWobble = 99
	local size = Config.ArenaEvents.OrbSize
	local diamond = part({
		Name = "OrbDiamond",
		Color = ORB_COLOR,
		Size = Vector3.one * size * 0.55,
		Material = Enum.Material.SmoothPlastic,
		Transparency = 0.3, -- the neon core glows through
		CFrame = CFrame.new(orbBase),
	})
	local core = part({
		Name = "OrbCore",
		Color = ORB_DEEP,
		Size = Vector3.one * size * 0.4,
		CFrame = CFrame.new(orbBase),
	})
	local light = Instance.new("PointLight")
	light.Color = ORB_COLOR
	light.Range = 12
	light.Brightness = 1.4
	light.Parent = core
	local chips, motes, rings = {}, {}, {}
	for i = 1, 3 do
		chips[i] = part({ Name = "OrbChip", Color = ORB_COLOR, Size = Vector3.new(0.35, 0.6, 0.35), Material = Enum.Material.SmoothPlastic })
	end
	for i = 1, 5 do
		motes[i] = part({ Name = "OrbMote", Shape = Enum.PartType.Ball, Color = ToonFx.Lighten(ORB_COLOR, 0.5), Size = Vector3.one * 0.22 })
	end
	for i, diameter in { 6.4, 4.6 } do
		rings[i] = part({
			Name = "OrbFloorRing",
			Shape = Enum.PartType.Cylinder,
			Color = ORB_COLOR,
			Transparency = 0.72,
			Size = Vector3.new(0.04, diameter, diameter),
			CFrame = CFrame.new(position.X, floorY() + 0.06 + i * 0.01, position.Z) * CFrame.Angles(0, 0, math.pi / 2),
		})
	end
	local parts = { Diamond = diamond, Core = core, Chips = chips, Motes = motes, Rings = rings, Light = light }
	orbParts = parts
	-- it pops in: motes gather, then a ring and a flash
	for _ = 1, 8 do
		local dir = Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-0.3, 0.8), rng:NextNumber(-1, 1))
		if dir.Magnitude < 0.1 then
			dir = Vector3.xAxis
		end
		local mote = part({ Name = "GatherMote", Shape = Enum.PartType.Ball, Color = ToonFx.Lighten(ORB_COLOR, 0.4), Size = Vector3.one * 0.3, CFrame = CFrame.new(orbBase + dir.Unit * 5) })
		TweenService:Create(mote, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { CFrame = CFrame.new(orbBase), Size = Vector3.one * 0.08 }):Play()
		Debris:AddItem(mote, 0.36)
	end
	task.delay(0.35, function()
		if orbParts == parts then
			ToonFx.Shockwave(Vector3.new(orbBase.X, floorY() + 0.1, orbBase.Z), ORB_COLOR, 8, 0.5)
			ToonFx.Core(orbBase, ORB_COLOR, 2.4, 0.2)
		end
	end)
	if model then
		orbConnection = model:GetAttributeChangedSignal("Health"):Connect(onOrbHealth)
		onOrbHealth()
	end
end

local function stepOrb(dt: number)
	local parts = orbParts
	if not parts then
		return
	end
	local t = now()
	local grow = math.clamp((t - orbBorn - 0.35) / 0.25, 0, 1) -- after the gather
	local base = orbBase + Vector3.yAxis * math.sin(t * 2.2) * 0.35
	-- the hit wobble: a damped tip and squash
	local wobble = 0
	if orbWobble < 8 / 30 then
		orbWobble += dt
		local f = orbWobble * 30
		wobble = math.exp(-f * 0.45) * math.sin(f * 2.4) * 0.12
	end
	local flash = math.clamp(orbFlash / 0.15, 0, 1)
	orbFlash = math.max(orbFlash - dt, 0)
	local size = Config.ArenaEvents.OrbSize
	local scale = (0.2 + 0.8 * grow) * (1 + flash * 0.25)
	local spin = CFrame.Angles(0, t * 1.3, 0) * CFrame.Angles(math.rad(45) + wobble, 0, math.rad(35.26))
	parts.Diamond.CFrame = CFrame.new(base) * spin
	parts.Diamond.Size = Vector3.new(1 + wobble, 1 - wobble, 1 + wobble) * size * 0.55 * scale
	parts.Core.CFrame = parts.Diamond.CFrame
	parts.Core.Size = Vector3.one * size * 0.4 * scale
	local max = (orbModel and orbModel:GetAttribute("MaxHealth")) or Config.ArenaEvents.OrbHealth
	local crack = if orbHp >= 0 then math.clamp(1 - orbHp / math.max(max, 1), 0, 1) else 0
	parts.Diamond.Color = ORB_COLOR:Lerp(ORB_CRACK, crack * 0.6):Lerp(WHITE, flash)
	parts.Core.Color = ORB_DEEP:Lerp(ORB_CRACK, crack):Lerp(WHITE, flash)
	parts.Light.Brightness = 1.4 + flash * 3
	for i, chip in parts.Chips do
		local angle = t * 0.9 + i / #parts.Chips * math.pi * 2
		local offset = Vector3.new(math.cos(angle) * 2.1, math.sin(t * 1.7 + i) * 0.4, math.sin(angle) * 2.1)
		chip.CFrame = CFrame.new(base + offset * grow) * CFrame.Angles(t * 2 + i, t * 1.5, 0)
		chip.Transparency = 1 - grow
	end
	for i, mote in parts.Motes do
		local angle = -t * 1.6 + i / #parts.Motes * math.pi * 2
		local rise = (t * 0.6 + i * 0.37) % 1
		local radius = 1.6 + 0.6 * math.sin(t + i)
		mote.CFrame = CFrame.new(Vector3.new(orbBase.X + math.cos(angle) * radius, floorY() + 0.4 + rise * 4.2, orbBase.Z + math.sin(angle) * radius))
		mote.Transparency = 0.2 + 0.8 * rise
	end
end

local function endClaimGlow(model: Model, token: number)
	if claimTokens[model] ~= token then
		return
	end
	claimTokens[model] = nil
	if model.Parent then
		HighlightController.SetGlow(model, "OrbClaim", nil)
	end
end

-- A stream of motes from the broken orb to a claimer; on arrival a ring and rising motes on them, and
-- their body glows violet for a moment.
local function stream(from: Vector3, model: Model)
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	local travel = 0.55
	for i = 1, 6 do
		task.delay((i - 1) * 0.04, function()
			if not root.Parent then
				return
			end
			local mote = part({ Name = "ClaimMote", Shape = Enum.PartType.Ball, Color = ToonFx.Lighten(ORB_COLOR, 0.3), Size = Vector3.one * 0.4, CFrame = CFrame.new(from) })
			local start = os.clock()
			local lift = rng:NextNumber(1.5, 3)
			local connection
			connection = RunService.RenderStepped:Connect(function()
				local alpha = math.clamp((os.clock() - start) / travel, 0, 1)
				local goal = if root.Parent then root.Position else from
				local point = from:Lerp(goal, alpha) + Vector3.yAxis * math.sin(alpha * math.pi) * lift
				mote.CFrame = CFrame.new(point)
				mote.Size = Vector3.one * (0.4 - 0.2 * alpha)
				if alpha >= 1 then
					connection:Disconnect()
					mote:Destroy()
				end
			end)
		end)
	end
	task.delay(travel + 0.2, function()
		if not root.Parent or (model:GetAttribute("Health") or 0) <= 0 then
			return
		end
		ToonFx.Shockwave(Vector3.new(root.Position.X, floorY() + 0.1, root.Position.Z), ORB_COLOR, 4.5, 0.45, 0.35)
		for _ = 1, 5 do
			local offset = Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1))
			local mote = part({ Name = "ClaimRise", Shape = Enum.PartType.Ball, Color = CLAIM_EDGE, Size = Vector3.one * 0.25, CFrame = CFrame.new(root.Position + offset - Vector3.yAxis * 1.5) })
			TweenService:Create(mote, TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = CFrame.new(root.Position + offset + Vector3.yAxis * 2.5), Transparency = 1 }):Play()
			Debris:AddItem(mote, 0.7)
		end
		HighlightController.Flash(model, CLAIM_EDGE)
		local token = (claimTokens[model] or 0) + 1
		claimTokens[model] = token
		task.delay(0.2, function()
			if claimTokens[model] == token and model.Parent then
				HighlightController.SetGlow(model, "OrbClaim", CLAIM_FILL, 0.45, CLAIM_EDGE)
			end
		end)
		task.delay(CLAIM_GLOW_TIME, function()
			endClaimGlow(model, token)
		end)
	end)
end

local function orbDestroyed(position: Vector3, team: string)
	local at = if orbParts then orbBase else Vector3.new(position.X, floorY() + Config.ArenaEvents.OrbHeight, position.Z)
	dropOrb()
	local color = if team ~= "" and TEAM_COLORS[team] then TEAM_COLORS[team]:Lerp(ORB_COLOR, 0.35) else ORB_COLOR
	-- shards, a pop, two rings
	for _ = 1, 10 do
		local dir = Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(0.1, 1), rng:NextNumber(-1, 1))
		if dir.Magnitude < 0.1 then
			dir = Vector3.yAxis
		end
		dir = dir.Unit
		local shard = part({
			Name = "OrbShard",
			Color = if rng:NextNumber() < 0.4 then ORB_DEEP else ORB_COLOR,
			Material = Enum.Material.SmoothPlastic,
			Size = Vector3.new(0.4, 0.7, 0.25),
			CFrame = CFrame.new(at) * CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), 0),
		})
		local land = at + dir * rng:NextNumber(3, 6)
		land = Vector3.new(land.X, math.max(land.Y - 2.5, floorY() + 0.2), land.Z)
		TweenService:Create(shard, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			CFrame = CFrame.new(land) * CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), 0),
			Size = Vector3.new(0.05, 0.05, 0.05),
		}):Play()
		Debris:AddItem(shard, 0.56)
	end
	ToonFx.Core(at, ORB_COLOR, 3.2, 0.25)
	ToonFx.Starburst(Vector3.new(at.X, floorY() + 0.12, at.Z), color, 5, 0.4, 10)
	ToonFx.Shockwave(Vector3.new(at.X, floorY() + 0.1, at.Z), color, 12, 0.6)
	task.delay(0.12, function()
		ToonFx.Shockwave(Vector3.new(at.X, floorY() + 0.12, at.Z), ORB_COLOR, 18, 0.7, 0.4)
	end)
	if team == "" then
		return
	end
	for _, model in CollectionService:GetTagged("Combatant") do
		if model:GetAttribute("TeamId") == team and model:GetAttribute("Objective") ~= true and (model:GetAttribute("Health") or 0) > 0 then
			stream(at, model)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- The storm
----------------------------------------------------------------------------------------------------

local function buildStorm()
	local arena = Config.Arena
	-- one flat part over the arena carries the sludge (clipped to it); its centre is the arena's
	overlayPart = part({
		Name = "StormOverlay",
		Size = Vector3.new(arena.HalfSizeX * 2 + 4, 0.05, arena.HalfSizeZ * 2 + 4),
		CFrame = CFrame.new(arena.Center.X, arena.FloorY + 0.13, arena.Center.Z),
		Transparency = 1,
		Material = Enum.Material.SmoothPlastic,
	})
	stormGui = Instance.new("SurfaceGui")
	stormGui.Name = "StormGui"
	stormGui.Face = Enum.NormalId.Top
	stormGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	stormGui.PixelsPerStud = PIXELS_PER_STUD
	stormGui.LightInfluence = 0
	stormGui.ClipsDescendants = true
	stormGui.Enabled = false
	stormGui.Adornee = overlayPart
	stormGui.Parent = overlayPart
	-- strokes in studs: the sludge reaches past every corner; foam, the green line and its white-hot core
	local layers = {
		{ Name = "Sludge", Color = SLUDGE, Thickness = 140, Transparency = 0.16 },
		{ Name = "Foam", Color = FOAM, Thickness = 1.5, Transparency = 0.08 },
		{ Name = "Rim", Color = RIM, Thickness = 0.6, Transparency = 0 },
		{ Name = "Core", Color = RIM_CORE, Thickness = 0.22, Transparency = 0 },
	}
	for index, layer in layers do
		local frame = Instance.new("Frame")
		frame.Name = layer.Name
		frame.AnchorPoint = Vector2.new(0.5, 0.5)
		frame.Position = UDim2.fromScale(0.5, 0.5)
		frame.BackgroundTransparency = 1
		frame.ZIndex = index
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = frame
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Color = layer.Color
		stroke.Thickness = layer.Thickness * PIXELS_PER_STUD
		stroke.Transparency = layer.Transparency
		stroke.LineJoinMode = Enum.LineJoinMode.Round
		stroke.Parent = frame
		frame.Parent = stormGui
		stormFrames[index] = frame
	end
	for i = 1, WALL_SEGMENTS do
		wallParts[i] = part({
			Name = "StormWall",
			Color = RIM,
			Material = Enum.Material.ForceField,
			Transparency = 1,
			Size = Vector3.new(0.2, WALL_HEIGHT, 1),
		})
	end
end

local function hideStorm()
	stormGui.Enabled = false
	for _, wall in wallParts do
		wall.Transparency = 1
	end
	stormRadius = -1
end

local function placeStorm(centre: Vector3, radius: number)
	stormCentre = centre
	stormRadius = radius
	stormGui.Enabled = true
	local arena = Config.Arena
	-- the circle sits at the storm centre (the overlay is centred on the arena; Config puts both at the origin)
	local diameter = radius * 2 * PIXELS_PER_STUD
	local dx = (centre.X - arena.Center.X) * PIXELS_PER_STUD
	local dz = (centre.Z - arena.Center.Z) * PIXELS_PER_STUD
	-- the foam rim is jagged: its width breathes a little
	local jag = 1 + 0.25 * math.sin(os.clock() * 3.1)
	for index, frame in stormFrames do
		frame.Size = UDim2.fromOffset(diameter, diameter)
		frame.Position = UDim2.new(0.5, dx, 0.5, dz)
		if index == 2 then
			(frame:FindFirstChildOfClass("UIStroke") :: UIStroke).Thickness = 1.5 * jag * PIXELS_PER_STUD
		end
	end
	local length = 2 * math.pi * radius / WALL_SEGMENTS * 1.05
	for i, wall in wallParts do
		local angle = i / WALL_SEGMENTS * math.pi * 2
		local point = Vector3.new(centre.X + math.cos(angle) * radius, arena.FloorY + WALL_HEIGHT / 2, centre.Z + math.sin(angle) * radius)
		local tangent = Vector3.new(-math.sin(angle), 0, math.cos(angle))
		wall.CFrame = CFrame.lookAt(point, point + tangent)
		wall.Size = Vector3.new(0.2, WALL_HEIGHT, length)
		wall.Transparency = 0.55
	end
end

local function spawnBubble(t: number)
	if #bubbles >= MAX_BUBBLES then
		return
	end
	local arena = Config.Arena
	for _ = 1, 6 do
		local at = Vector3.new(
			arena.Center.X + rng:NextNumber(-arena.HalfSizeX, arena.HalfSizeX),
			arena.FloorY + 0.15,
			arena.Center.Z + rng:NextNumber(-arena.HalfSizeZ, arena.HalfSizeZ)
		)
		if Vector2.new(at.X - stormCentre.X, at.Z - stormCentre.Z).Magnitude >= stormRadius + 2 then
			local bubble = part({
				Name = "StormBubble",
				Shape = Enum.PartType.Ball,
				Color = BUBBLE,
				Material = Enum.Material.SmoothPlastic,
				Transparency = 0.25,
				Size = Vector3.one * 0.05,
				CFrame = CFrame.new(at),
			})
			table.insert(bubbles, { Part = bubble, Born = t, Grow = rng:NextNumber(0.3, 0.5), Size = rng:NextNumber(0.35, 0.7) })
			return
		end
	end
end

local function stepBubbles(dt: number, t: number)
	if stormRadius > 0 then
		bubbleClock += dt
		while bubbleClock >= BUBBLE_EVERY do
			bubbleClock -= BUBBLE_EVERY
			spawnBubble(t)
		end
	end
	for i = #bubbles, 1, -1 do
		local bubble = bubbles[i]
		local age = (t - bubble.Born) / bubble.Grow
		if age >= 1 or not bubble.Part.Parent then
			local at = bubble.Part.Position
			bubble.Part:Destroy()
			table.remove(bubbles, i)
			-- the pop: one flat disc that swells and fades (cheap enough for a dozen a second)
			local pop = part({
				Name = "StormPop",
				Shape = Enum.PartType.Cylinder,
				Color = POP,
				Transparency = 0.2,
				Size = Vector3.new(0.04, bubble.Size, bubble.Size),
				CFrame = CFrame.new(at.X, Config.Arena.FloorY + 0.2, at.Z) * CFrame.Angles(0, 0, math.pi / 2),
			})
			TweenService:Create(pop, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = Vector3.new(0.04, bubble.Size * 2.4, bubble.Size * 2.4),
				Transparency = 1,
			}):Play()
			Debris:AddItem(pop, 0.26)
		else
			local r = bubble.Size * (0.2 + 0.8 * age) * 2
			bubble.Part.Size = Vector3.new(r, r * 0.75, r)
		end
	end
end

local function clearBubbles()
	for _, bubble in bubbles do
		bubble.Part:Destroy()
	end
	table.clear(bubbles)
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function clearAll()
	dropOrb()
	orbModel = nil
	for model in claimTokens do
		if model.Parent then
			HighlightController.SetGlow(model, "OrbClaim", nil)
		end
	end
	table.clear(claimTokens)
	storm = nil
	stormShown = false
	hideStorm()
	clearBubbles()
end

local function onState(state)
	if not state then
		return
	end
	storm = state.Storm
	local orb = state.Orb
	if orb and not orbShown then
		local root = orb:FindFirstChild("HumanoidRootPart") :: BasePart?
		showOrb(if root then root.Position else Config.Arena.Center, orb)
	elseif orb == nil and orbShown and state.Phase ~= "Fighting" then
		dropOrb()
		orbModel = nil
	end
	if storm == nil and stormShown then
		stormShown = false
		hideStorm()
		clearBubbles()
	end
end

local function onArenaEvent(kind: string, data: any)
	if type(data) ~= "table" then
		return
	end
	if kind == "OrbSpawned" then
		showOrb(if typeof(data.Position) == "Vector3" then data.Position else Config.Arena.Center, data.Orb)
	elseif kind == "OrbDestroyed" then
		orbDestroyed(if typeof(data.Position) == "Vector3" then data.Position else Config.Arena.Center, tostring(data.TeamId or ""))
		orbModel = nil
	end
end

local function step(dt: number)
	stepOrb(dt)
	local t = workspace:GetServerTimeNow()
	local phase = Storm.Phase(storm, t)
	if phase == "Closing" or phase == "Closed" then
		stormShown = true
		placeStorm(Storm.Centre(storm), Storm.RadiusAt(storm, t))
	elseif stormShown then
		stormShown = false
		hideStorm()
		clearBubbles()
	end
	stepBubbles(dt, os.clock())
end

function ArenaEventController.Start()
	folder = Instance.new("Folder")
	folder.Name = "ArenaEventFx"
	folder.Parent = workspace
	buildStorm()
	MatchController.VsStateChanged:Connect(onState)
	MatchController.VsClosed:Connect(clearAll)
	onState(MatchController.GetVsState())
	ArenaEvent.OnClientEvent:Connect(onArenaEvent)
	RunService.RenderStepped:Connect(step)
end

return ArenaEventController
