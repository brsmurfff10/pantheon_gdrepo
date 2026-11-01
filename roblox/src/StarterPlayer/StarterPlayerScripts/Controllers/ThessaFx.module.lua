-- Thessa's kit in the toon style approved in Blender (ArenaVFX/Thessa/thessa_kit.blend). Lightning is
-- built from Neon segments (a pale-blue sheath round a white-hot core) whose zigzag re-forms every few
-- frames; the rods are her ThessaMeshes (dark iron with an ink outline, a glowing crystal tip); the
-- impact star, rings, clouds and orbs are borrowed from LioraMeshes.
--
--   Spark Bolt (LMB)          Spawn("Spark"): an orb with a crackling tail, a glowing streak, shed sparks
--                             and arcs snapping off it; a spark burst on hit
--   Forked Lightning (RMB)    NewCast("Fork") swells a storm orb in her hand under violet arcs;
--                             Spawn("Heavy") the heavy bolt, Spawn("Fork") the three forks behind
--   Static Step (SPACE)       Blink: a lightning streak along the blink, bursts at both ends
--   Storm Wall (Q)            NewWall: crackling posts and rails over a glowing seam, bursting at the end
--   Pylon Toss (E)            ThrowRod: the rod tumbling along its arc trailing sparks
--   Thunderhead (R)           Storm: a bolt from her hand into the sky
-- Rods: PlantRod (snaps up with a flash, its tip crackles while it stands), MoveRod (Static Step's swap),
-- RemoveRod, and Detonate (the explosion; struck from the sky for Thunderhead).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local THESSA_MESHES = require(script.Parent.ThessaMeshes)
local LIORA_MESHES = require(script.Parent.LioraMeshes)
local MeshLibrary = require(script.Parent.MeshLibrary)

local ThessaFx = {}
-- False when some meshes could not be loaded; EffectsController then uses the generic glow effects.
ThessaFx.Ready = false

local SPARK = "rbxassetid://110902944443310" -- streak
local FLARE = "rbxassetid://130671782879476" -- glint
local TRAIL = "rbxassetid://79626073838039"

local WHITE = Color3.new(1, 1, 1)
local INK = Color3.fromRGB(4, 5, 9)
local BOLT = Color3.fromRGB(110, 190, 255)
local BOLT_PALE = Color3.fromRGB(200, 235, 255)
local VIOLET = Color3.fromRGB(160, 130, 255)
local STEEL = Color3.fromRGB(60, 68, 88)
local STORM = Color3.fromRGB(46, 50, 76)

local UP = Vector3.new(0, 1, 0)

-- Meshes borrowed from Liora's kit (already imported as LioraFx_*).
local BORROWED = { "Cloud", "CloudInk", "Impact", "Ring", "Orb", "OrbShell" }

local folder: Instance? = nil
local templates: { [string]: MeshPart } = {}
local offsets: { [string]: { number } } = {}

function ThessaFx.Init(parent: Instance)
	folder = parent
	local own, ownReady = MeshLibrary.Load("ThessaFx_", THESSA_MESHES)
	local shared = {}
	for _, name in BORROWED do
		shared[name] = LIORA_MESHES[name]
	end
	local borrowed, borrowedReady = MeshLibrary.Load("LioraFx_", shared)
	templates = own
	for name, part in borrowed do
		templates[name] = part
	end
	for name, data in THESSA_MESHES do
		offsets[name] = data.O
	end
	for _, name in BORROWED do
		offsets[name] = LIORA_MESHES[name].O
	end
	ThessaFx.Ready = ownReady and borrowedReady
end

local function sequence(...: number): NumberSequence
	local values = { ... }
	local points = {}
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local function mesh(name: string, color: Color3, transparency: number, scale: number?, material: Enum.Material?): MeshPart
	assert(folder, "ThessaFx.Init must be called first")
	local part = templates[name]:Clone()
	part.Color = color
	part.Transparency = transparency
	part.Size = templates[name].Size * (scale or 1)
	if material then
		part.Material = material
	end
	part:SetAttribute("Mesh", name)
	part:SetAttribute("Scale", scale or 1)
	part.Parent = folder
	return part
end

-- A cartoon piece: the body and its ink outline hull, placed and sized together.
local function toon(name: string, color: Color3, scale: number?, material: Enum.Material?): { MeshPart }
	local body = mesh(name, color, 0, scale, material or Enum.Material.SmoothPlastic)
	local ink = mesh(name .. "Ink", INK, 0, scale, Enum.Material.SmoothPlastic)
	ink.DoubleSided = false -- only the hull's far side draws: an outline around the body
	return { body, ink }
end

-- Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre.
local function place(part: MeshPart, frame: CFrame, scale: number?)
	local o = offsets[part:GetAttribute("Mesh")]
	local s = scale or part:GetAttribute("Scale") or 1
	part.CFrame = frame * CFrame.new(o[1] * s, o[2] * s, o[3] * s)
end

local function resize(part: MeshPart, scale: number)
	part.Size = templates[part:GetAttribute("Mesh")].Size * scale
	part:SetAttribute("Scale", scale)
end

local function placeAll(parts: { MeshPart }, frame: CFrame, scale: number?)
	for _, p in parts do
		if scale then
			resize(p, scale)
		end
		place(p, frame)
	end
end

local function destroyAll(parts: { Instance })
	for _, p in parts do
		p:Destroy()
	end
end

local function holder(cframe: CFrame): Part
	assert(folder, "ThessaFx.Init must be called first")
	local part = Instance.new("Part")
	part.Name = "ThessaFx"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.one * 0.2
	part.CFrame = cframe
	part.Parent = folder
	return part
end

local function neon(color: Color3, transparency: number): Part
	local part = holder(CFrame.new())
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = transparency
	return part
end

local function light(parent: Instance, color: Color3, range: number, brightness: number): PointLight
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range
	l.Brightness = brightness
	l.Parent = parent
	return l
end

local function flash(position: Vector3, color: Color3, range: number, brightness: number, life: number)
	local part = holder(CFrame.new(position))
	local l = light(part, color, range, brightness)
	TweenService:Create(l, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
	Debris:AddItem(part, life + 0.05)
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Brightness = 1.8
	e.Rate = 0
	e.Rotation = NumberRange.new(0)
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

local function flat(direction: Vector3): Vector3
	local d = Vector3.new(direction.X, 0, direction.Z)
	return if d.Magnitude > 0.01 then d.Unit else Vector3.new(0, 0, -1)
end

local function cameraPosition(fallback: Vector3): Vector3
	local camera = workspace.CurrentCamera
	return if camera then camera.CFrame.Position else fallback + Vector3.new(0, 40, 25)
end

-- Runs fn(t) every frame for `duration` seconds (t from 0 to 1), then once with t = 1, then done().
local function animate(duration: number, fn: (number) -> (), done: (() -> ())?)
	local born = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = math.min((os.clock() - born) / duration, 1)
		fn(t)
		if t >= 1 then
			connection:Disconnect()
			if done then
				done()
			end
		end
	end)
end

-- ======================================================================= lightning
-- A bolt: a zigzag from A to B made of Neon segments, a pale-blue sheath round a white core. Every
-- Every seconds the zigzag is drawn afresh, so it crackles. Width shrinks to 0 as Fade goes 0 -> 1.
export type Bolt = {
	A: Vector3,
	B: Vector3,
	Width: number,
	Amp: number,
	Sheath: { Part },
	Core: { Part },
	Every: number,
	LastDrawn: number,
	Fade: number,
}
local bolts: { Bolt } = {}

local function newBolt(a: Vector3, b: Vector3, width: number, segments: number, amp: number, color: Color3?): Bolt
	local bolt: Bolt = { A = a, B = b, Width = width, Amp = amp, Sheath = {}, Core = {}, Every = 0.05, LastDrawn = -1, Fade = 0 }
	for _ = 1, segments do
		table.insert(bolt.Sheath, neon(color or BOLT, 0.35))
		table.insert(bolt.Core, neon(WHITE, 0))
	end
	table.insert(bolts, bolt)
	return bolt
end

local function drawBolt(bolt: Bolt)
	local a, b = bolt.A, bolt.B
	local d = b - a
	local length = d.Magnitude
	if length < 0.05 then
		return
	end
	local dir = d / length
	local s1 = dir:Cross(if math.abs(dir.Y) > 0.9 then Vector3.xAxis else UP).Unit
	local s2 = dir:Cross(s1).Unit
	local n = #bolt.Sheath
	local points = { a }
	for i = 1, n - 1 do
		local kick = bolt.Amp * (1 - math.abs(2 * i / n - 1) * 0.3)
		table.insert(points, a + d * (i / n) + s1 * (math.random() * 2 - 1) * kick + s2 * (math.random() * 2 - 1) * kick * 0.5)
	end
	table.insert(points, b)
	local w = bolt.Width * (1 - bolt.Fade)
	for i = 1, n do
		local p, q = points[i], points[i + 1]
		local seg = q - p
		local mid = (p + q) / 2
		local cf = CFrame.lookAt(mid, q)
		local segLength = seg.Magnitude + w * 0.5
		bolt.Sheath[i].Size = Vector3.new(math.max(w, 0.02), math.max(w, 0.02), segLength)
		bolt.Sheath[i].CFrame = cf
		bolt.Core[i].Size = Vector3.new(math.max(w * 0.4, 0.01), math.max(w * 0.4, 0.01), segLength)
		bolt.Core[i].CFrame = cf
	end
end

local function removeBolt(bolt: Bolt)
	local index = table.find(bolts, bolt)
	if index then
		table.remove(bolts, index)
	end
	destroyAll(bolt.Sheath)
	destroyAll(bolt.Core)
end

-- A bolt that crackles for `life` seconds, thinning away over its last third.
local function strike(a: Vector3, b: Vector3, life: number, width: number, segments: number, amp: number, color: Color3?)
	local bolt = newBolt(a, b, width, segments, amp, color)
	drawBolt(bolt)
	animate(life, function(t)
		bolt.Fade = if t < 0.66 then 0 else (t - 0.66) / 0.34
	end, function()
		removeBolt(bolt)
	end)
end

-- Little broken arcs around `at`.
local function crackle(at: Vector3, count: number, reach: number, color: Color3?)
	for _ = 1, count do
		local d = Vector3.new(math.random() * 2 - 1, math.random() * 2 - 1, math.random() * 2 - 1)
		d = if d.Magnitude > 0.01 then d.Unit else UP
		strike(at, at + d * reach * (0.6 + math.random() * 0.4), 0.1 + math.random() * 0.06, 0.12, 4, reach * 0.2, color)
	end
end

-- ======================================================================= shared bursts
-- The anime impact frame: a jagged white star facing the camera that snaps open for a few frames.
local function impact(position: Vector3, size: number)
	local star = mesh("Impact", WHITE, 0, 0.05)
	local frame = CFrame.lookAt(position, cameraPosition(position)) * CFrame.Angles(math.rad(90), 0, 0) * CFrame.Angles(0, math.random() * math.pi * 2, 0)
	animate(0.12, function(t)
		local s = if t < 0.25 then size * (0.4 + 0.6 * t / 0.25) else size * (1 + 0.1 * t)
		resize(star, s)
		place(star, frame)
	end, function()
		star:Destroy()
	end)
end

-- One-shot spray of streaks from `at` along its LookVector (cone half-angle `spread`).
local function spikes(at: CFrame, color: Color3, count: number, spread: number, speed: NumberRange, size: number)
	local part = holder(at)
	emitter(part, {
		Texture = SPARK,
		Color = ColorSequence.new(WHITE, color),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Front,
		SpreadAngle = Vector2.new(spread, spread),
		Speed = speed,
		Lifetime = NumberRange.new(0.15, 0.28),
		Drag = 5,
		Size = sequence(0, size, 1, 0),
	}):Emit(count)
	Debris:AddItem(part, 1)
end

-- Glints thrown out of `at` (or shed while the returned emitter is enabled).
local function motes(parent: Instance, rate: number, speed: number, size: number, color: Color3?): ParticleEmitter
	return emitter(parent, {
		Texture = FLARE,
		Color = ColorSequence.new(WHITE, color or BOLT),
		Rate = rate,
		Lifetime = NumberRange.new(0.3, 0.55),
		Speed = NumberRange.new(speed * 0.4, speed),
		SpreadAngle = Vector2.new(180, 180),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-250, 250),
		Drag = 2,
		Size = sequence(0, size, 1, 0),
	})
end

local function moteBurst(position: Vector3, count: number, speed: number, size: number, color: Color3?)
	local part = holder(CFrame.new(position))
	motes(part, 0, speed, size, color):Emit(count)
	Debris:AddItem(part, 1)
end

-- A ring (torus) growing from r0 to r1 studs and fading; frame's Y axis is the ring's axis.
local function ringPulse(frame: CFrame, color: Color3, r0: number, r1: number, life: number)
	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
	local ring = mesh("Ring", color, 0.05)
	ring.Size = unit * r0
	ring.CFrame = frame
	TweenService:Create(ring, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(unit.X * r1, unit.Y * 0.5, unit.Z * r1),
		Transparency = 1,
	}):Play()
	Debris:AddItem(ring, life + 0.05)
end

-- Cartoon storm clouds: pop in past full size, hang, then shrink away while drifting.
local function cloud(at: Vector3, life: number, size: number, drift: Vector3)
	local parts = toon("Cloud", STORM, 0.01)
	local yaw = math.random() * math.pi * 2
	animate(life, function(t)
		local s
		if t < 0.12 then
			s = 0.3 + (1.18 - 0.3) * (1 - (1 - t / 0.12) ^ 2)
		elseif t < 0.22 then
			s = 1.18 - 0.18 * (t - 0.12) / 0.1
		else
			s = 1 - ((t - 0.22) / 0.78) ^ 2
		end
		placeAll(parts, CFrame.new(at + drift * t) * CFrame.Angles(0, yaw + t * 0.6, 0), math.max(size * s, 0.01))
	end, function()
		destroyAll(parts)
	end)
end

-- A bolt striking something: the impact frame, sparks thrown on through, broken arcs, a flash.
local function zapHit(position: Vector3, direction: Vector3, size: number, color: Color3?)
	impact(position, 1.8 * size)
	spikes(CFrame.lookAt(position, position + flat(direction)), color or BOLT, math.round(8 * size), 40, NumberRange.new(16, 28), 1.1 * size)
	crackle(position, math.round(3 * size), 1.4 * size, color)
	flash(position, color or BOLT, 14 * size, 3, 0.2)
end

-- ======================================================================= projectiles
export type Handle = {
	Kind: string,
	Part: Part, -- carrier: head, light, motes, sparks and the streak trail
	Head: { MeshPart },
	Tail: Bolt,
	TailLength: number,
	LastArc: number,
	Finished: boolean,
}

-- Head: orb scale; Tail: the crackling bolt behind it (length, width, zigzag); Trail: the glowing
-- streak it leaves (width, seconds); Sparks: streaks shed backward per second.
local PROJECTILES = {
	Spark = { Head = 0.6, Tail = 2.4, Width = 0.24, Amp = 0.3, Color = BOLT, Trail = 0.9, TrailLife = 0.22, Sparks = 70 },
	Heavy = { Head = 1.0, Tail = 4.5, Width = 0.45, Amp = 0.55, Color = BOLT, Shell = true, Trail = 1.4, TrailLife = 0.25, Sparks = 90 },
	Fork = { Head = 0.35, Tail = 2.2, Width = 0.18, Amp = 0.3, Color = VIOLET, Trail = 0.5, TrailLife = 0.15, Sparks = 40 },
}

-- A glowing streak behind a moving carrier: a camera-facing trail between two attachments.
local function streak(carrier: Part, width: number, lifetime: number, color: Color3)
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, -width / 2, 0)
	a0.Parent = carrier
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, width / 2, 0)
	a1.Parent = carrier
	local t = Instance.new("Trail")
	t.Attachment0, t.Attachment1 = a0, a1
	t.Texture = TRAIL
	t.TextureMode = Enum.TextureMode.Stretch
	t.LightEmission = 1
	t.LightInfluence = 0
	t.Brightness = 2
	t.FaceCamera = true
	t.Lifetime = lifetime
	t.MinLength = 0.05
	t.Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, WHITE), ColorSequenceKeypoint.new(0.35, BOLT_PALE), ColorSequenceKeypoint.new(1, color) })
	t.Transparency = sequence(0, 0, 0.6, 0.35, 1, 1)
	t.WidthScale = sequence(0, 1, 1, 0.1)
	t.Parent = carrier
end

function ThessaFx.Spawn(kind: string, origin: Vector3, direction: Vector3): Handle
	local style = PROJECTILES[kind]
	assert(style, `Unknown ThessaFx projectile {kind}`)
	local dir = flat(direction)
	local carrier = holder(CFrame.lookAt(origin, origin + dir))
	local head = { mesh("Orb", BOLT_PALE, 0, style.Head, Enum.Material.Neon) }
	if style.Shell then
		table.insert(head, mesh("OrbShell", VIOLET, 0.55, style.Head, Enum.Material.Neon))
	end
	local handle: Handle = {
		Kind = kind,
		Part = carrier,
		Head = head,
		Tail = newBolt(origin, origin - dir * style.Tail, style.Width, 6, style.Amp, style.Color),
		TailLength = style.Tail,
		LastArc = 0,
		Finished = false,
	}
	handle.Tail.Every = 0.03
	light(carrier, style.Color, if kind == "Heavy" then 14 else 8, 2.5)
	motes(carrier, if kind == "Heavy" then 50 else 30, 3, if kind == "Heavy" then 0.45 else 0.32, style.Color)
	streak(carrier, style.Trail, style.TrailLife, style.Color)
	emitter(carrier, {
		Texture = SPARK,
		Color = ColorSequence.new(WHITE, style.Color),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Back,
		SpreadAngle = Vector2.new(25, 25),
		Rate = style.Sparks,
		Speed = NumberRange.new(8, 14),
		Lifetime = NumberRange.new(0.1, 0.2),
		Drag = 4,
		Size = sequence(0, style.Head, 1, 0),
	})
	ThessaFx.Move(handle, origin, dir)
	return handle
end

function ThessaFx.Move(handle: Handle, position: Vector3, direction: Vector3)
	if handle.Finished then
		return
	end
	local dir = flat(direction)
	local frame = CFrame.lookAt(position, position + dir)
	handle.Part.CFrame = frame
	for i, part in handle.Head do
		local s = part:GetAttribute("Scale")
		place(part, if i == 1 then frame else frame * CFrame.Angles(os.clock() * 9, os.clock() * 12, 0), s)
	end
	handle.Tail.A = position
	handle.Tail.B = position - dir * handle.TailLength
	-- small arcs snapping off the head as it flies
	local now = os.clock()
	if now - handle.LastArc >= 0.07 then
		handle.LastArc = now
		crackle(position, 1, PROJECTILES[handle.Kind].Head * 2, PROJECTILES[handle.Kind].Color)
	end
end

-- Ends a flight. Hit: a spark burst. Wall (arena or a Storm Wall): sparks splash back. Obstacle: it
-- struck a rod, whose explosion (Detonate) is the effect. Expired: it fizzles out.
function ThessaFx.Finish(handle: Handle, position: Vector3, direction: Vector3, reason: string)
	if handle.Finished then
		return
	end
	handle.Finished = true
	local dir = flat(direction)
	local big = handle.Kind == "Heavy"
	local color = PROJECTILES[handle.Kind].Color
	if reason == "Hit" then
		zapHit(position, dir, if big then 1.6 else 0.7, color)
		if big then
			ringPulse(CFrame.lookAt(position, position + dir) * CFrame.Angles(math.rad(-90), 0, 0) * CFrame.Angles(math.rad(35), 0, 0), VIOLET, 0.4, 3, 0.25)
		end
	elseif reason == "Wall" or reason == "Countered" then
		spikes(CFrame.lookAt(position, position - dir), BOLT_PALE, 6, 50, NumberRange.new(10, 18), 0.8)
		crackle(position, 2, 1)
	elseif reason == "Expired" then
		moteBurst(position, 6, 4, 0.3, color)
	end
	destroyAll(handle.Head)
	removeBolt(handle.Tail)
	for _, child in handle.Part:GetChildren() do
		if child:IsA("ParticleEmitter") then
			child.Enabled = false
		end
	end
	Debris:AddItem(handle.Part, 0.6)
end

-- ======================================================================= casts (wind-ups)
export type Cast = { Parts: { Instance }, Update: (number, BasePart, Vector3) -> () }

-- Forked Lightning: a storm orb swells in her hand, violet arcs crackling round it, sparks drawn in.
local function forkCast(): Cast
	local orb = mesh("Orb", BOLT_PALE, 0, 0.1, Enum.Material.Neon)
	local shell = mesh("OrbShell", VIOLET, 0.5, 0.1, Enum.Material.Neon)
	local carrier = holder(CFrame.new())
	carrier.Size = Vector3.one * 4
	local gather = emitter(carrier, {
		Texture = FLARE,
		Color = ColorSequence.new(WHITE, BOLT),
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		Rate = 45,
		Lifetime = NumberRange.new(0.25, 0.35),
		Speed = NumberRange.new(6, 9),
		Size = sequence(0, 0.2, 1, 0.4),
	})
	local glow = light(carrier, BOLT, 12, 0)
	local lastArc = 0
	return {
		Parts = { orb, shell, carrier },
		Update = function(progress: number, root: BasePart, facing: Vector3)
			local hand = root.Position + flat(facing) * 1.2 + Vector3.new(0, 0.4, 0)
			local scale = 0.15 + 0.85 * progress
			resize(orb, scale)
			place(orb, CFrame.new(hand))
			resize(shell, scale)
			place(shell, CFrame.new(hand) * CFrame.Angles(os.clock() * 8, os.clock() * 11, 0))
			carrier.CFrame = CFrame.new(hand)
			glow.Brightness = 3 * progress
			gather.Enabled = progress < 0.9
			local now = os.clock()
			if now - lastArc >= 0.07 and progress < 1 then
				lastArc = now
				crackle(hand, 1, 0.8 + 1.2 * progress, VIOLET)
			end
		end,
	}
end

function ThessaFx.NewCast(kind: string): Cast
	if kind == "Fork" then
		return forkCast()
	end
	error(`Unknown ThessaFx cast {kind}`)
end

-- ======================================================================= Static Step (SPACE)
-- A lightning streak along the blink, and a burst at each end.
function ThessaFx.Blink(from: Vector3, to: Vector3, floorY: number)
	for _, at in { from, to } do
		local centre = Vector3.new(at.X, floorY + 2, at.Z)
		impact(centre, 2.4)
		spikes(CFrame.lookAt(centre, centre + UP), BOLT, 10, 90, NumberRange.new(12, 20), 1)
		crackle(centre, 3, 1.6)
		ringPulse(CFrame.new(Vector3.new(at.X, floorY + 0.06, at.Z)), BOLT, 0.5, 3, 0.3)
		flash(centre, BOLT, 16, 3, 0.25)
	end
	strike(Vector3.new(from.X, floorY + 2, from.Z), Vector3.new(to.X, floorY + 2, to.Z), 0.14, 0.45, 12, 0.6)
end

-- ======================================================================= rods
type RodVisual = { Parts: { MeshPart }, Base: MeshPart, Glow: Part, Tip: Vector3, Connection: RBXScriptConnection }
local rods: { [number]: RodVisual } = {}

local function rodFrame(at: Vector3, floorY: number): CFrame
	return CFrame.new(at.X, floorY, at.Z)
end

-- The rod's pieces, built upright on `frame` (its foot) at `scale`, stretched by `stretch` (Y).
local function placeRod(parts: { MeshPart }, frame: CFrame, scale: number, stretch: number)
	local heights = { 0, 0, 1.3, 1.3, 2.1, 2.1, 2.85 }
	for i, part in parts do
		local name = part:GetAttribute("Mesh")
		part.Size = templates[name].Size * scale * Vector3.new(1, stretch, 1)
		local o = offsets[name]
		part.CFrame = frame * CFrame.new(o[1] * scale, (heights[i] + o[2]) * scale * stretch, o[3] * scale)
	end
end

local function rodParts(): { MeshPart }
	local parts = {}
	for _, p in toon("RodShaft", STEEL) do
		table.insert(parts, p)
	end
	for _ = 1, 2 do
		for _, p in toon("RodCoil", STEEL) do
			table.insert(parts, p)
		end
	end
	table.insert(parts, mesh("RodTip", BOLT_PALE, 0, 1, Enum.Material.Neon))
	return parts
end

-- A rod snaps up out of the floor with a flash; while it stands, its crystal tip crackles and a ring of
-- light glows round its foot.
function ThessaFx.PlantRod(id: number, position: Vector3, floorY: number)
	local frame = rodFrame(position, floorY)
	local parts = rodParts()
	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
	local base = mesh("Ring", BOLT, 0.15)
	base.Size = Vector3.new(unit.X * 1.1, unit.Y * 0.4, unit.Z * 1.1)
	base.CFrame = frame * CFrame.new(0, 0.06, 0)
	local tip = frame.Position + Vector3.new(0, 3.3, 0)
	local glow = holder(CFrame.new(tip))
	light(glow, BOLT, 10, 1.5)
	-- planting: a flash, sparks up, a ring
	impact(frame.Position + Vector3.new(0, 1.2, 0), 1.8)
	spikes(CFrame.lookAt(frame.Position + Vector3.new(0, 0.3, 0), frame.Position + Vector3.new(0, 10, 0)), BOLT, 8, 70, NumberRange.new(10, 16), 0.9)
	ringPulse(frame * CFrame.new(0, 0.06, 0), BOLT, 0.4, 3, 0.25)
	local born = os.clock()
	local lastArc = 0
	local connection = RunService.RenderStepped:Connect(function()
		local age = os.clock() - born
		local scale, stretch = 1, 1
		if age < 0.07 then
			scale, stretch = 0.6, 1.5 * age / 0.07
		elseif age < 0.13 then
			scale, stretch = 1.15, 0.85
		end
		placeRod(parts, frame, scale, math.max(stretch, 0.05))
		base.Transparency = 0.15 + 0.15 * math.sin(age * 6)
		if age - lastArc >= 0.22 then
			lastArc = age
			crackle(tip, 1, 1.1)
		end
	end)
	rods[id] = { Parts = parts, Base = base, Glow = glow, Tip = tip, Connection = connection }
end

-- The rod goes: Expired, it sinks back into the floor with a few motes; Detonated, it is simply gone
-- (Detonate draws the explosion).
function ThessaFx.RemoveRod(id: number, reason: string)
	local rod = rods[id]
	if not rod then
		return
	end
	rods[id] = nil
	rod.Connection:Disconnect()
	rod.Glow:Destroy()
	if reason == "Detonated" then
		destroyAll(rod.Parts)
		rod.Base:Destroy()
		return
	end
	moteBurst(rod.Tip, 6, 3, 0.3)
	local foot = CFrame.new(rod.Tip - Vector3.new(0, 3.3, 0))
	animate(0.15, function(t)
		placeRod(rod.Parts, foot, 1 - t + 0.01, 1 - t * 0.6)
		rod.Base.Transparency = 0.15 + 0.85 * t
	end, function()
		destroyAll(rod.Parts)
		rod.Base:Destroy()
	end)
end

-- The rod jumps to `position` (Static Step's swap): it vanishes where it stood and snaps up there.
function ThessaFx.MoveRod(id: number, position: Vector3, floorY: number)
	local rod = rods[id]
	if not rod then
		return
	end
	moteBurst(rod.Tip, 6, 4, 0.3)
	ThessaFx.RemoveRod(id, "Detonated") -- gone at once; no sinking
	ThessaFx.PlantRod(id, position, floorY)
end

-- A rod explodes: (Sky: struck from the sky first) an impact frame, a dome of light, rings, sparks and
-- arcs lashing out, and for Thunderhead storm clouds overhead.
function ThessaFx.Detonate(position: Vector3, radius: number, sky: boolean, floorY: number)
	local foot = Vector3.new(position.X, floorY, position.Z)
	local tip = foot + Vector3.new(0, 3.3, 0)
	local centre = foot + Vector3.new(0, 1.6, 0)
	local color = if sky then BOLT else VIOLET
	if sky then
		local top = foot + Vector3.new(math.random() * 2 - 1, 16, math.random() * 2 - 1)
		strike(top, tip, 0.16, 0.9, 14, 1.2)
		strike(top + Vector3.new(1.2, 0, 0.6), tip, 0.1, 0.4, 10, 1.4, VIOLET)
		for _ = 1, 3 do
			cloud(top + Vector3.new(math.random() * 3 - 1.5, math.random(), math.random() * 3 - 1.5), 1.2, 1.8 + math.random() * 0.5, Vector3.new(0, 0.6, 0))
		end
	end
	impact(centre, 4)
	local dome = neon(BOLT_PALE, 0.55)
	dome.Shape = Enum.PartType.Ball
	dome.CFrame = CFrame.new(centre)
	animate(0.25, function(t)
		local r = radius * 0.6 * (1 - (1 - math.min(t / 0.5, 1)) ^ 2)
		dome.Size = Vector3.one * math.max(r * 2, 0.1)
		dome.Transparency = if t < 0.5 then 0.55 else 0.55 + 0.45 * (t - 0.5) / 0.5
	end, function()
		dome:Destroy()
	end)
	ringPulse(CFrame.new(foot + Vector3.new(0, 0.08, 0)), color, 0.5, radius + 0.5, 0.3)
	ringPulse(CFrame.new(foot + Vector3.new(0, 0.06, 0)), BOLT_PALE, 0.5, radius * 0.75, 0.4)
	spikes(CFrame.lookAt(centre, centre + UP), color, 16, 90, NumberRange.new(18, 30), 1.3)
	for _ = 1, 5 do
		local d = Vector3.new(math.random() * 2 - 1, math.random() * 0.9 - 0.3, math.random() * 2 - 1)
		d = if d.Magnitude > 0.01 then d.Unit else UP
		strike(centre, centre + d * radius * (0.6 + math.random() * 0.4), 0.12, 0.22, 6, 0.5, color)
	end
	moteBurst(centre, 14, 12, 0.45, color)
	flash(centre, color, 24, 5, 0.4)
end

-- ======================================================================= Pylon Toss (E)
-- The rod tumbles end over end along an arc to where it lands, trailing sparks (PlantRod follows).
function ThessaFx.ThrowRod(from: Vector3, to: Vector3, flightTime: number, floorY: number)
	local parts = rodParts()
	local start = from + Vector3.new(0, 0.6, 0)
	local finish = Vector3.new(to.X, floorY + 1.4, to.Z)
	local height = math.clamp((finish - start).Magnitude * 0.3, 2, 6)
	local carrier = holder(CFrame.new(start))
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, -0.3, 0)
	a0.Parent = carrier
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, 0.3, 0)
	a1.Parent = carrier
	local streak = Instance.new("Trail")
	streak.Attachment0, streak.Attachment1 = a0, a1
	streak.Texture = TRAIL
	streak.LightEmission = 1
	streak.LightInfluence = 0
	streak.FaceCamera = true
	streak.Lifetime = 0.2
	streak.Color = ColorSequence.new(WHITE, BOLT)
	streak.Transparency = sequence(0, 0, 1, 1)
	streak.Parent = carrier
	motes(carrier, 40, 2, 0.3)
	local heading = flat(finish - start)
	animate(flightTime, function(t)
		local p = start:Lerp(finish, t) + Vector3.new(0, height * 4 * t * (1 - t), 0)
		local spin = CFrame.lookAt(p, p + heading) * CFrame.Angles(-t * math.pi * 2.5, 0, 0)
		placeRod(parts, spin * CFrame.new(0, -1.4, 0), 1, 1)
		carrier.CFrame = CFrame.new(p)
	end, function()
		destroyAll(parts)
		a0.Position, a1.Position = Vector3.zero, Vector3.zero
		for _, child in carrier:GetChildren() do
			if child:IsA("ParticleEmitter") then
				child.Enabled = false
			end
		end
		Debris:AddItem(carrier, 0.5)
	end)
end

-- ======================================================================= Thunderhead (R)
-- She calls the storm: a bolt from her raised hand up into the sky.
function ThessaFx.Storm(root: BasePart)
	local hand = root.Position + Vector3.new(0, 2.6, 0)
	strike(hand, hand + Vector3.new(math.random() * 2 - 1, 15, math.random() * 2 - 1), 0.14, 0.5, 12, 0.7)
	impact(hand, 1.6)
	crackle(hand, 4, 1.4)
	flash(hand, BOLT, 16, 3, 0.25)
end

-- ======================================================================= Storm Wall (Q)
export type Wall = { Stop: () -> () }

-- Crackling lightning posts and rails over a glowing seam in the floor, from `from` to `to`, for
-- `duration` seconds; then it bursts apart into sparks.
function ThessaFx.NewWall(from: Vector3, to: Vector3, duration: number, floorY: number): Wall
	local a = Vector3.new(from.X, floorY, from.Z)
	local b = Vector3.new(to.X, floorY, to.Z)
	local along = b - a
	local length = along.Magnitude
	local top = 4.2
	local seam = neon(BOLT, 0.3)
	seam.Size = Vector3.new(0.7, 0.05, length + 0.6)
	seam.CFrame = CFrame.lookAt((a + b) / 2 + Vector3.new(0, 0.05, 0), b + Vector3.new(0, 0.05, 0))
	local wallBolts: { Bolt } = {}
	for i = 0, 6 do
		local foot = a:Lerp(b, i / 6)
		local bolt = newBolt(foot + Vector3.new(0, 0.1, 0), foot + Vector3.new(0, top, 0), 0.3, 8, 0.35)
		bolt.Every = 0.06
		table.insert(wallBolts, bolt)
	end
	for _, h in { 1.0, 2.3, 3.6 } do
		local bolt = newBolt(a + Vector3.new(0, h, 0), b + Vector3.new(0, h, 0), 0.22, 14, 0.3)
		bolt.Every = 0.06
		table.insert(wallBolts, bolt)
	end
	local carrier = holder(CFrame.lookAt((a + b) / 2 + Vector3.new(0, 0.3, 0), b + Vector3.new(0, 0.3, 0)))
	carrier.Size = Vector3.new(0.4, 0.2, length)
	local rising = emitter(carrier, {
		Texture = FLARE,
		Color = ColorSequence.new(WHITE, BOLT),
		Shape = Enum.ParticleEmitterShape.Box,
		EmissionDirection = Enum.NormalId.Top,
		Rate = 30,
		Lifetime = NumberRange.new(0.4, 0.7),
		Speed = NumberRange.new(3, 6),
		Size = sequence(0, 0.3, 1, 0),
	})
	light(carrier, BOLT, 16, 2)
	for i = 0, 2 do
		spikes(CFrame.lookAt(a:Lerp(b, i / 2) + Vector3.new(0, 0.2, 0), a:Lerp(b, i / 2) + Vector3.new(0, 10, 0)), BOLT, 5, 30, NumberRange.new(10, 16), 0.9)
	end
	local stopped = false
	local function stop()
		if stopped then
			return
		end
		stopped = true
		for _, bolt in wallBolts do
			removeBolt(bolt)
		end
		rising.Enabled = false
		Debris:AddItem(carrier, 0.8)
		for i = 0, 4 do
			local at = a:Lerp(b, i / 4) + Vector3.new(0, 1 + math.random() * 2.5, 0)
			moteBurst(at, 5, 6, 0.35)
			crackle(at, 1, 1.2)
		end
		TweenService:Create(seam, TweenInfo.new(0.3), { Transparency = 1 }):Play()
		Debris:AddItem(seam, 0.3)
	end
	task.delay(duration, stop)
	return { Stop = stop }
end

-- ======================================================================= the frame loop
RunService.RenderStepped:Connect(function()
	local now = os.clock()
	for _, bolt in bolts do
		if now - bolt.LastDrawn >= bolt.Every or bolt.Fade > 0 then
			bolt.LastDrawn = now
			drawBolt(bolt)
		end
	end
end)

return ThessaFx
