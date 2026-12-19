-- Pack roles and boss phase mechanics, client (roblox/ONLINE.md "Deeper combat"; server Services/Trials/MobService,
-- data Shared/Trials/Mobs.Roles and Phases[i].Mechanics). Purely cosmetic: every tell the server's roles and mechanics
-- need besides TelegraphController's floor shapes.
--
-- From model attributes / children (every mob in Workspace.Trials.Mobs, checked a few times a second):
--   Guarding     a bulwark's shield arc in front of it (pale blue glass panels, its front 120 degrees)
--   PackLeader   a gold crown glyph over the leader's head
--   Rallied      a thin gold ring under an ally the leader drives
--   Warded       a sand-stone shell round a boss while its wards stand
--   MobTether    (ObjectValue, Kind = Ward | Mend | Feed | Link) a chain from the mob to its Value: wards to their boss,
--                offerings to the god they walk to, a Linked elite to its partner
-- From TrialEvent "MobFx" Kind "Role" (Role = Mend / MendLand / MendBroken / RallyCall / Rally / RallyBroken / Evade /
-- Block / LeaderFell / WardBroken) and Kind "Mechanic" (Mechanic = Wards / Sweep / SweepEnd / Pulses / PulseHit /
-- Cataclysm / CataclysmHit / Feeders / Offering): channel beams, war-cry rings, bursts, the boss's turning hellfire
-- beams, and a callout ("THE LONG WINTER: stand in the light") for a named mechanic within CALLOUT_RANGE.
-- Colours stay apart from the danger reds: mending green, rally gold, guard blue. Nothing here is Neon-bright.
-- API: MobRoleFx.Start() (ClientMain, with the Trials controllers)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local MobRoleFx = {}

local SCAN = 0.25 -- s between attribute scans
local CALLOUT_RANGE = 160
local FLAT = CFrame.Angles(0, 0, math.pi / 2)
local COLORS = {
	Mend = Color3.fromRGB(120, 235, 160),
	Rally = Color3.fromRGB(255, 205, 90),
	Guard = Color3.fromRGB(150, 200, 255),
	Ward = Color3.fromRGB(226, 196, 140),
	Feed = Color3.fromRGB(255, 140, 60),
	Link = Color3.fromRGB(255, 120, 200),
	Fire = Color3.fromRGB(255, 120, 50),
	Dust = Color3.fromRGB(205, 185, 150),
	Broken = Color3.fromRGB(170, 170, 170),
}
local HINTS = {
	Wards = "Break the wards",
	Sweep = "Move with the beams",
	Pulses = "Get away from it",
	Cataclysm = "Stand in the light",
	Feeders = "Stop the offerings",
}

type BeamEntry = { Beam: Beam, A0: Attachment, A1: Attachment }
type Dressing = {
	Model: Model,
	Root: BasePart,
	Arc: { BasePart }?,
	Crown: BillboardGui?,
	Ring: BasePart?,
	Shell: BasePart?,
	Beams: { [Instance]: BeamEntry },
}

local started = false
local folder: Folder? = nil
local glowFx: any = nil
local dressed: { [Model]: Dressing } = {}
local channels: { [Model]: { Beam: Beam, A0: Attachment, A1: Attachment, Ends: number } } = {}
local sweeps: { { Parts: { BasePart }, Data: any, Model: Model? } } = {}
local calloutLabel: TextLabel? = nil
local calloutToken = 0

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function rootOf(model: any): BasePart?
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return nil
	end
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function burst(position: Vector3?, color: Color3, scale: number)
	if typeof(position) == "Vector3" and glowFx and type(glowFx.Impact) == "function" then
		pcall(glowFx.Impact, position, color, scale)
	end
end

local function part(shape: Enum.PartType, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Shape = shape
	p.Material = material
	p.Color = color
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = folder
	return p
end

local function beamBetween(a: BasePart, b: BasePart, color: Color3, width: number): (Beam, Attachment, Attachment)
	local a0 = Instance.new("Attachment")
	a0.Name = "MobRoleFxA0"
	a0.Position = Vector3.new(0, 0.5, 0)
	a0.Parent = a
	local a1 = Instance.new("Attachment")
	a1.Name = "MobRoleFxA1"
	a1.Position = Vector3.new(0, 0.5, 0)
	a1.Parent = b
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.Color = ColorSequence.new(color)
	beam.LightEmission = 0.35
	beam.Transparency = NumberSequence.new(0.25)
	beam.Width0 = width
	beam.Width1 = width
	beam.FaceCamera = true
	beam.Segments = 8
	beam.CurveSize0 = 1.5
	beam.CurveSize1 = -1.5
	beam.Parent = a
	return beam, a0, a1
end

local function dropBeam(entry: any)
	if entry then
		entry.Beam:Destroy()
		entry.A0:Destroy()
		entry.A1:Destroy()
	end
end

-- An expanding flat ring (war cry / leader falls / mechanic bursts).
local function ringPulse(center: Vector3, radius: number, color: Color3, duration: number)
	local ring = part(Enum.PartType.Cylinder, color, Enum.Material.SmoothPlastic)
	ring.Transparency = 0.35
	ring.Size = Vector3.new(0.15, 1, 1)
	ring.CFrame = CFrame.new(center + Vector3.new(0, 0.2, 0)) * FLAT
	TweenService:Create(ring, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.15, radius * 2, radius * 2),
		Transparency = 1,
	}):Play()
	task.delay(duration + 0.05, function()
		ring:Destroy()
	end)
end

local function callout(name: any, hint: string?, at: Vector3?)
	if type(name) ~= "string" or name == "" or not calloutLabel then
		return
	end
	local camera = workspace.CurrentCamera
	if at and camera and (camera.Focus.Position - at).Magnitude > CALLOUT_RANGE then
		return
	end
	calloutToken += 1
	local token = calloutToken
	local label = calloutLabel :: TextLabel
	label.Text = string.upper(name) .. (if hint then `\n<font size="18">{hint}</font>` else "")
	label.TextTransparency = 0
	label.TextStrokeTransparency = 0.2
	label.Visible = true
	task.delay(2.6, function()
		if token ~= calloutToken then
			return
		end
		TweenService:Create(label, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	end)
end

----------------------------------------------------------------------------------------------------
-- Dressing from attributes (scanned)
----------------------------------------------------------------------------------------------------

local function undress(model: Model)
	local d = dressed[model]
	if d then
		dressed[model] = nil
		for _, p in d.Arc or {} do
			p:Destroy()
		end
		if d.Crown then
			d.Crown:Destroy()
		end
		if d.Ring then
			d.Ring:Destroy()
		end
		if d.Shell then
			d.Shell:Destroy()
		end
		for _, entry in d.Beams do
			dropBeam(entry)
		end
	end
	dropBeam(channels[model])
	channels[model] = nil
end

local function scanMob(model: Model)
	local root = rootOf(model)
	local dead = (tonumber(model:GetAttribute("Health")) or 1) <= 0
	if not root or dead then
		if dressed[model] then
			undress(model)
		end
		return
	end
	local guarding = model:GetAttribute("Guarding") == true
	local leader = model:GetAttribute("PackLeader") == true
	local rallied = model:GetAttribute("Rallied") == true
	local warded = (tonumber(model:GetAttribute("Warded")) or 0) > 0
	local tethers = {}
	for _, child in model:GetChildren() do
		if child.Name == "MobTether" and child:IsA("ObjectValue") and rootOf(child.Value) then
			table.insert(tethers, child)
		end
	end
	local any = guarding or leader or rallied or warded or #tethers > 0
	if not any then
		if dressed[model] then
			undress(model)
		end
		return
	end
	local d = dressed[model]
	if not d then
		d = { Model = model, Root = root :: BasePart, Beams = {} }
		dressed[model] = d
	end
	local dd = d :: Dressing
	-- bulwark arc
	if guarding and not dd.Arc then
		local arc = {}
		for _ = 1, 5 do
			local p = part(Enum.PartType.Block, COLORS.Guard, Enum.Material.Glass)
			p.Transparency = 0.55
			table.insert(arc, p)
		end
		dd.Arc = arc
	elseif not guarding and dd.Arc then
		for _, p in dd.Arc do
			p:Destroy()
		end
		dd.Arc = nil
	end
	-- leader crown
	if leader and not dd.Crown then
		local gui = Instance.new("BillboardGui")
		gui.Name = "LeaderCrown"
		gui.Size = UDim2.fromOffset(34, 34)
		gui.StudsOffsetWorldSpace = Vector3.new(0, (root :: BasePart).Size.Y * 0.5 + 2.6, 0)
		gui.LightInfluence = 0
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.GothamBlack
		label.Text = "♛"
		label.TextScaled = true
		label.TextColor3 = COLORS.Rally
		label.TextStrokeColor3 = Color3.fromRGB(60, 40, 10)
		label.TextStrokeTransparency = 0.2
		label.Parent = gui
		gui.Adornee = root
		gui.Parent = folder
		dd.Crown = gui
	elseif not leader and dd.Crown then
		dd.Crown:Destroy()
		dd.Crown = nil
	end
	-- rallied ring
	if rallied and not dd.Ring then
		local ring = part(Enum.PartType.Cylinder, COLORS.Rally, Enum.Material.SmoothPlastic)
		ring.Transparency = 0.5
		dd.Ring = ring
	elseif not rallied and dd.Ring then
		dd.Ring:Destroy()
		dd.Ring = nil
	end
	-- warded shell
	if warded and not dd.Shell then
		local shell = part(Enum.PartType.Ball, COLORS.Ward, Enum.Material.Glass)
		shell.Transparency = 0.7
		dd.Shell = shell
	elseif not warded and dd.Shell then
		dd.Shell:Destroy()
		dd.Shell = nil
	end
	-- tethers
	local seen = {}
	for _, tether in tethers do
		seen[tether] = true
		if not dd.Beams[tether] then
			local target = rootOf((tether :: ObjectValue).Value) :: BasePart
			local kind = tether:GetAttribute("Kind")
			local color = COLORS[kind] or COLORS.Ward
			local beam, a0, a1 = beamBetween(root :: BasePart, target, color, if kind == "Link" then 0.5 else 0.35)
			dd.Beams[tether] = { Beam = beam, A0 = a0, A1 = a1 }
		end
	end
	for tether, entry in dd.Beams do
		if not seen[tether] then
			dropBeam(entry)
			dd.Beams[tether] = nil
		end
	end
end

local function placeDressing(d: Dressing, clock: number)
	local root = d.Root
	local cf = root.CFrame
	local halfHeight = root.Size.Y * 0.5
	local foot = root.Position - Vector3.new(0, halfHeight - 0.1, 0)
	local radius = math.max(root.Size.X, root.Size.Z) * 0.5
	if d.Arc then
		local r = radius + 1.6
		local height = math.clamp(root.Size.Y * 0.7, 3, 9)
		local count = #d.Arc
		for i, p in d.Arc do
			local angle = math.rad(-48 + (i - 1) * 96 / (count - 1))
			local look = (cf * CFrame.Angles(0, -angle, 0)).LookVector
			local flatLook = Vector3.new(look.X, 0, look.Z)
			if flatLook.Magnitude > 1e-3 then
				flatLook = flatLook.Unit
				local pos = foot + flatLook * r + Vector3.new(0, height * 0.5, 0)
				p.Size = Vector3.new(r * 0.42, height, 0.25)
				p.CFrame = CFrame.lookAt(pos, pos + flatLook)
				p.Transparency = 0.55 + math.sin(clock * 3 + i) * 0.06
			end
		end
	end
	if d.Ring then
		local r = radius + 0.8
		d.Ring.Size = Vector3.new(0.1, r * 2, r * 2)
		d.Ring.CFrame = CFrame.new(foot + Vector3.new(0, 0.08, 0)) * FLAT
		d.Ring.Transparency = 0.45 + math.sin(clock * 4) * 0.1
	end
	if d.Shell then
		d.Shell.Size = Vector3.one * math.max(root.Size.X, root.Size.Y, root.Size.Z) * 1.3
		d.Shell.CFrame = cf * CFrame.Angles(0, clock * 0.6, 0)
	end
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local roleHandlers: { [string]: (any) -> () } = {}

roleHandlers.Mend = function(data)
	local model = data.Model
	local from, to = rootOf(model), rootOf(data.Target)
	if not from or not to then
		return
	end
	dropBeam(channels[model])
	local beam, a0, a1 = beamBetween(from, to, COLORS.Mend, 0.6)
	beam.Width1 = 1.1
	channels[model] = { Beam = beam, A0 = a0, A1 = a1, Ends = os.clock() + (tonumber(data.Duration) or 1.5) + 0.1 }
end

roleHandlers.MendLand = function(data)
	dropBeam(channels[data.Model])
	channels[data.Model] = nil
	local to = rootOf(data.Target)
	burst(to and to.Position, COLORS.Mend, 1.3)
end

roleHandlers.MendBroken = function(data)
	dropBeam(channels[data.Model])
	channels[data.Model] = nil
	local from = rootOf(data.Model)
	burst(from and from.Position, COLORS.Broken, 0.9)
end

roleHandlers.RallyCall = function(data)
	local from = rootOf(data.Model)
	if from then
		ringPulse(from.Position - Vector3.new(0, from.Size.Y * 0.5, 0), (tonumber(data.Radius) or 20) * 0.5, COLORS.Rally,
			tonumber(data.Duration) or 1)
	end
end

roleHandlers.Rally = function(data)
	local from = rootOf(data.Model)
	if from then
		ringPulse(from.Position - Vector3.new(0, from.Size.Y * 0.5, 0), tonumber(data.Radius) or 20, COLORS.Rally, 0.5)
		burst(from.Position + Vector3.new(0, 2, 0), COLORS.Rally, 1.4)
	end
end

roleHandlers.RallyBroken = function(data)
	local from = rootOf(data.Model)
	burst(from and from.Position, COLORS.Broken, 0.9)
end

roleHandlers.Evade = function(data)
	local from = rootOf(data.Model)
	if from then
		burst(from.Position - Vector3.new(0, from.Size.Y * 0.4, 0), COLORS.Dust, 0.9)
	end
end

roleHandlers.Block = function(data)
	local from = rootOf(data.Model)
	if from and typeof(data.Position) == "Vector3" then
		local toward = Vector3.new(data.Position.X - from.Position.X, 0, data.Position.Z - from.Position.Z)
		local offset = if toward.Magnitude > 0.1 then toward.Unit * (math.max(from.Size.X, from.Size.Z) * 0.5 + 1.6) else Vector3.zero
		burst(from.Position + offset, COLORS.Guard, 0.8)
	end
end

roleHandlers.LeaderFell = function(data)
	local position = data.Position
	if typeof(position) == "Vector3" then
		ringPulse(position, tonumber(data.Radius) or 20, COLORS.Rally, 0.7)
		burst(position + Vector3.new(0, 3, 0), COLORS.Rally, 1.8)
	end
end

roleHandlers.WardBroken = function(data)
	if typeof(data.Position) == "Vector3" then
		burst(data.Position + Vector3.new(0, 2, 0), COLORS.Ward, 1.8)
	end
end

local mechanicHandlers: { [string]: (any) -> () } = {}

local function namedMechanic(data)
	callout(data.Name, HINTS[data.Mechanic], if typeof(data.Position) == "Vector3" then data.Position else nil)
end

mechanicHandlers.Wards = namedMechanic
mechanicHandlers.Pulses = namedMechanic
mechanicHandlers.Feeders = namedMechanic

mechanicHandlers.Cataclysm = function(data)
	namedMechanic(data)
	-- a column of light over each safe circle, so they read from across the fight
	local radius = tonumber(data.SafeRadius) or 6
	local duration = tonumber(data.Duration) or 4
	for _, spot in data.Safe or {} do
		if typeof(spot) == "Vector3" then
			local pillar = part(Enum.PartType.Cylinder, Color3.fromRGB(255, 226, 150), Enum.Material.SmoothPlastic)
			pillar.Transparency = 0.8
			pillar.Size = Vector3.new(24, radius * 1.6, radius * 1.6)
			pillar.CFrame = CFrame.new(spot + Vector3.new(0, 12, 0)) * CFrame.Angles(0, 0, math.pi / 2)
			TweenService:Create(pillar, TweenInfo.new(duration, Enum.EasingStyle.Linear), { Transparency = 0.55 }):Play()
			task.delay(duration + 0.3, function()
				pillar:Destroy()
			end)
		end
	end
end

mechanicHandlers.CataclysmHit = function(data)
	if typeof(data.Position) == "Vector3" then
		ringPulse(data.Position, tonumber(data.Radius) or 30, COLORS.Fire, 0.6)
		burst(data.Position + Vector3.new(0, 3, 0), COLORS.Fire, 2.5)
	end
end

mechanicHandlers.PulseHit = function(data)
	if typeof(data.Position) == "Vector3" then
		ringPulse(data.Position, tonumber(data.Radius) or 10, COLORS.Fire, 0.35)
	end
end

mechanicHandlers.Offering = function(data)
	if typeof(data.Position) == "Vector3" then
		ringPulse(data.Position, tonumber(data.Radius) or 8, COLORS.Feed, 0.4)
		burst(data.Position + Vector3.new(0, 3, 0), COLORS.Feed, 1.8)
	end
end

mechanicHandlers.Sweep = function(data)
	namedMechanic(data)
	local parts = {}
	for _ in data.Angles or {} do
		local p = part(Enum.PartType.Block, COLORS.Fire, Enum.Material.SmoothPlastic)
		p.Transparency = 1
		table.insert(parts, p)
	end
	table.insert(sweeps, { Parts = parts, Data = data, Model = data.Model })
end

mechanicHandlers.SweepEnd = function(data)
	for _, sweep in sweeps do
		if sweep.Model == data.Model then
			sweep.Data.Duration = 0
		end
	end
end

local function onMobFx(data: any)
	if type(data) ~= "table" then
		return
	end
	if data.Kind == "Role" then
		local handler = roleHandlers[data.Role]
		if handler then
			handler(data)
		end
	elseif data.Kind == "Mechanic" then
		local handler = mechanicHandlers[data.Mechanic]
		if handler then
			handler(data)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Per frame
----------------------------------------------------------------------------------------------------

local scanAt = 0
local mobsFolder: Instance? = nil

local function step()
	local clock = os.clock()
	if clock >= scanAt and mobsFolder then
		scanAt = clock + SCAN
		for _, child in (mobsFolder :: Instance):GetChildren() do
			if child:IsA("Model") then
				scanMob(child)
			end
		end
		for model in dressed do
			if not model.Parent then
				undress(model)
			end
		end
	end
	for model, d in dressed do
		if d.Root.Parent then
			placeDressing(d, clock)
		else
			undress(model)
		end
	end
	for model, entry in channels do
		if clock >= entry.Ends or not model.Parent then
			dropBeam(entry)
			channels[model] = nil
		end
	end
	local now = workspace:GetServerTimeNow()
	for i = #sweeps, 1, -1 do
		local sweep = sweeps[i]
		local data = sweep.Data
		local at = tonumber(data.At) or 0
		if now >= at + (tonumber(data.Duration) or 0) then
			for _, p in sweep.Parts do
				p:Destroy()
			end
			table.remove(sweeps, i)
		elseif now >= at and typeof(data.Center) == "Vector3" then
			local turned = (tonumber(data.Speed) or 0) * (now - at)
			local length = tonumber(data.Length) or 30
			local center = data.Center :: Vector3
			for k, p in sweep.Parts do
				local a = data.Angles[k] + turned
				local direction = Vector3.new(math.cos(a), 0, math.sin(a))
				p.Size = Vector3.new(length, 1.2, math.max((tonumber(data.Width) or 4) * 0.7, 0.8))
				p.CFrame = CFrame.fromMatrix(center + direction * (length / 2) + Vector3.new(0, 1.3, 0), direction, Vector3.yAxis)
				p.Transparency = 0.25 + math.sin(clock * 18 + k) * 0.08
			end
		end
	end
end

----------------------------------------------------------------------------------------------------

local function waitChild(parent: Instance, name: string): Instance
	local found = parent:FindFirstChild(name)
	while not found do
		parent.ChildAdded:Wait()
		found = parent:FindFirstChild(name)
	end
	return found :: Instance
end

local function buildCallout()
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "MobMechanicCallout"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 20
	local label = Instance.new("TextLabel")
	label.Name = "Callout"
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.fromScale(0.5, 0.2)
	label.Size = UDim2.fromOffset(700, 70)
	label.Font = Enum.Font.GothamBlack
	label.TextSize = 30
	label.RichText = true
	label.TextColor3 = Color3.fromRGB(255, 226, 170)
	label.TextStrokeColor3 = Color3.fromRGB(40, 16, 10)
	label.TextStrokeTransparency = 0.2
	label.Visible = false
	label.Active = false
	label.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")
	calloutLabel = label
end

function MobRoleFx.Start()
	if started then
		return
	end
	started = true
	local f = Instance.new("Folder")
	f.Name = "MobRoleFx"
	f.Parent = workspace
	folder = f
	local glow = script.Parent.Parent:FindFirstChild("GlowFx")
	if glow then
		local ok, result = pcall(require, glow)
		glowFx = if ok then result else nil
	end
	task.spawn(buildCallout)
	RunService.Heartbeat:Connect(function()
		local ok, err = pcall(step)
		if not ok then
			warn("[MobRoleFx]", err)
		end
	end)
	task.spawn(function()
		mobsFolder = waitChild(waitChild(workspace, "Trials"), "Mobs")
	end)
	task.spawn(function()
		local remote = waitChild(waitChild(ReplicatedStorage, "Remotes"), "TrialEvent")
		;(remote :: RemoteEvent).OnClientEvent:Connect(function(kind, data)
			if kind == "MobFx" then
				local ok, err = pcall(onMobFx, data)
				if not ok then
					warn("[MobRoleFx]", err)
				end
			end
		end)
	end)
end

return MobRoleFx
