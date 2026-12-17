-- Vex's kit as approved in Blender (ArenaVFX/Vex/vex_kit.blend), rebuilt from the same meshes
-- (VexMeshes). Glowing pieces are a pale Neon core inside a coloured Neon shell; streaks and glints are
-- additive sprites tinted per ability.
--
--   Starshard (LMB)       Spawn("Star"): spinning gold star in a violet shell, twin ribbons, gold glints
--   Piercing Bolt (RMB)   Spawn("Lance"): crystal lance with corkscrew ribbons and a fading wake; Pierce
--   Arcane Snare (E)      Spawn("Snare"): pink orb in spinning gyroscope rings; Shackles on the root
--   Prism Ward (Q)        NewPrismStance: three prisms orbiting Vex; Reflect when a shot is turned back
--   Astral Barrage (R)    BarrageStrike (warning ring + falling gold star), BarrageImpact
--   Phase Shift (Space)   PhaseBurst when she dissolves and when she reforms
-- Casts: NewCast(kind) draws the wind-up at Vex's hand (and the lance's floor lane).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local MESHES = require(script.Parent.VexMeshes)
local MeshLibrary = require(script.Parent.MeshLibrary)

local VexFx = {}
-- False when some meshes could not be loaded; EffectsController then uses the generic glow effects.
VexFx.Ready = false

local SPARK = "rbxassetid://110902944443310"
local FLARE = "rbxassetid://130671782879476"
local TRAIL = "rbxassetid://79626073838039"

local VIOLET = Color3.fromRGB(150, 105, 255)
local GOLD = Color3.fromRGB(255, 190, 70)
local CYAN = Color3.fromRGB(110, 215, 255)
local PINK = Color3.fromRGB(255, 110, 215)
local WHITE = Color3.new(1, 1, 1)
-- Neon pushes bright colours to white under bloom; the snare uses deeper pinks so it stays pink.
local SNARE_DEEP = Color3.fromRGB(200, 40, 150)
local SNARE_RING = Color3.fromRGB(235, 70, 185)

local folder: Instance? = nil
local templates: { [string]: MeshPart } = {}

function VexFx.Init(parent: Instance)
	folder = parent
	local ready
	templates, ready = MeshLibrary.Load("VexFx_", MESHES)
	VexFx.Ready = ready
end

local function lighten(color: Color3, amount: number): Color3
	return color:Lerp(WHITE, amount)
end

local function sequence(...: number): NumberSequence
	local values = { ... }
	local points = {}
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local function mesh(name: string, color: Color3, transparency: number, scale: number?): MeshPart
	assert(folder, "VexFx.Init must be called first")
	local part = templates[name]:Clone()
	part.Color = color
	part.Transparency = transparency
	part.Size = templates[name].Size * (scale or 1)
	part.Parent = folder
	return part
end

local function holder(cframe: CFrame): Part
	assert(folder, "VexFx.Init must be called first")
	local part = Instance.new("Part")
	part.Name = "VexFx"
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

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Brightness = 1.6
	e.Rate = 0
	e.Rotation = NumberRange.new(0)
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

-- Runs update(alpha) every frame for `duration` (alpha 0..1, quad-out eased), then `done`.
local function animate(duration: number, update: (alpha: number) -> (), done: (() -> ())?)
	local start = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = math.min((os.clock() - start) / duration, 1)
		update(1 - (1 - t) ^ 2)
		if t >= 1 then
			connection:Disconnect()
			if done then
				done()
			end
		end
	end)
end

local function coneDirection(forward: Vector3, degrees: number, lift: number): Vector3
	local flat = Vector3.new(forward.X, 0, forward.Z)
	flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
	local yaw = math.rad((math.random() * 2 - 1) * degrees)
	return ((CFrame.Angles(0, yaw, 0) * flat) + Vector3.new(0, math.random() * lift, 0)).Unit
end

-- A 3D crystal shard flung along `velocity`, tumbling, slowing and shrinking away.
local function flingShard(from: Vector3, velocity: Vector3, life: number, scale: number, color: Color3)
	local shard = mesh("Shard", color, 0.05, scale * 0.6)
	local base = templates.Shard.Size * scale
	local spin = CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
	shard.CFrame = CFrame.lookAt(from, from + velocity) * spin
	local finish = from + velocity * life + Vector3.new(0, -1, 0)
	local tumble = CFrame.Angles(math.random(-8, 8), math.random(-8, 8), math.random(-4, 4))
	TweenService:Create(shard, TweenInfo.new(life * 0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = base }):Play()
	TweenService:Create(shard, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		CFrame = CFrame.lookAt(finish, finish + velocity) * spin * tumble,
	}):Play()
	task.delay(life * 0.4, function()
		if shard.Parent then
			TweenService:Create(shard, TweenInfo.new(life * 0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Size = base * 0.05,
				Transparency = 0.6,
			}):Play()
		end
	end)
	Debris:AddItem(shard, life + 0.05)
end

-- One-shot spray of streaks from `at` along its LookVector (cone half-angle `spread`).
local function spikes(at: CFrame, color: Color3, count: number, spread: number, speed: NumberRange, size: number)
	local part = holder(at)
	emitter(part, {
		Texture = SPARK,
		Color = ColorSequence.new(lighten(color, 0.35), color),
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

-- A ring (torus) that expands from r0 to r1 studs while thinning and fading.
local function ringPulse(cframe: CFrame, color: Color3, r0: number, r1: number, life: number)
	local ring = mesh("Ring", color, 0.05)
	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2) -- size for a 1-stud radius
	ring.Size = unit * r0
	ring.CFrame = cframe
	TweenService:Create(ring, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(unit.X * r1, unit.Y * r1 * 0.35, unit.Z * r1),
		Transparency = 1,
	}):Play()
	Debris:AddItem(ring, life + 0.05)
end

local function flash(position: Vector3, color: Color3, range: number, brightness: number, life: number)
	local part = holder(CFrame.new(position))
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Parent = part
	TweenService:Create(light, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
	Debris:AddItem(part, life + 0.05)
end

local FLAT_RING = CFrame.Angles(0, 0, 0) -- the ring mesh lies flat on the ground (axis up)

-- ======================================================================= projectiles
export type Handle = {
	Kind: string,
	Part: Part, -- carrier: ribbons, glints and light
	Pieces: { { Part: MeshPart, Spin: Vector3, Scale: number? } },
	Emitters: { ParticleEmitter },
	Light: PointLight,
	Wake: Beam?,
	WakeStart: Attachment?,
	Helices: { Helix },
	Origin: Vector3,
	Born: number,
	Finished: boolean,
}

-- A double helix of glowing segments trailing behind a projectile, as in Blender (the ribbon
-- meshes there): Strands strands of Segments short parts winding Turns times over Length studs,
-- spinning about the flight axis. Segments fade toward the tail, and none are drawn behind the
-- launch point, so the helix grows out of Vex's hand.
export type Helix = { Parts: { { Part: Part, Strand: number, T: number } }, Length: number, Radius: number, Turns: number, Spin: number }

local function newHelix(color: Color3, strands: number, segments: number, length: number, radius: number, turns: number, spin: number, thickness: number): Helix
	local helix: Helix = { Parts = {}, Length = length, Radius = radius, Turns = turns, Spin = spin }
	for strand = 1, strands do
		for i = 1, segments do
			local t = (i - 0.5) / segments -- 0 at the head, 1 at the tail
			local p = holder(CFrame.identity)
			p.Name = "VexHelix"
			p.Transparency = 0.05 + 0.9 * t ^ 1.3
			p.Material = Enum.Material.Neon
			p.Color = lighten(color, 0.45 * (1 - t))
			p.Size = Vector3.new(thickness * (1 - 0.6 * t), thickness * (1 - 0.6 * t), length / segments * 1.35)
			table.insert(helix.Parts, { Part = p, Strand = strand, T = t })
		end
	end
	return helix
end

local function placeHelix(helix: Helix, frame: CFrame, age: number, travelled: number, strands: number)
	local spin = age * helix.Spin * math.pi * 2
	local step = helix.Length / (#helix.Parts / strands)
	for _, seg in helix.Parts do
		local back = seg.T * helix.Length
		if back > travelled then
			seg.Part.LocalTransparencyModifier = 1
		else
			seg.Part.LocalTransparencyModifier = 0
			local phase = spin + (seg.Strand - 1) / strands * math.pi * 2 + seg.T * helix.Turns * math.pi * 2
			local radius = helix.Radius * (0.6 + 0.7 * seg.T) * math.clamp(age / 0.06, 0.2, 1)
			local here = (frame * CFrame.new(math.cos(phase) * radius, math.sin(phase) * radius, back)).Position
			local nextPhase = phase + helix.Turns * math.pi * 2 * (step / helix.Length)
			local there = (frame * CFrame.new(math.cos(nextPhase) * radius, math.sin(nextPhase) * radius, back + step)).Position
			seg.Part.CFrame = CFrame.lookAt(here, there) * CFrame.new(0, 0, -step / 2)
		end
	end
end

local KINDS = {
	Star = { Color = VIOLET, Accent = GOLD },
	Lance = { Color = CYAN, Accent = CYAN },
	Snare = { Color = PINK, Accent = PINK },
}

function VexFx.Spawn(kind: string, origin: Vector3, direction: Vector3): Handle
	local spec = KINDS[kind]
	assert(spec, `Unknown VexFx projectile {kind}`)
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	local carrier = holder(CFrame.lookAt(origin, origin + dir))
	local handle: Handle = {
		Kind = kind,
		Part = carrier,
		Pieces = {},
		Emitters = {},
		Light = Instance.new("PointLight"),
		Helices = {},
		Origin = origin,
		Born = os.clock(),
		Finished = false,
	}
	if kind == "Star" then
		-- Neon blooms toward white, so the core stays saturated gold and the shell fairly transparent.
		table.insert(handle.Pieces, { Part = mesh("Star", GOLD, 0), Spin = Vector3.new(0, 0, 6) })
		table.insert(handle.Pieces, { Part = mesh("StarShell", VIOLET, 0.5), Spin = Vector3.new(0, 0, 6) })
		-- twin ribbons: 1.4 turns over 3 studs (Blender T_RibA/T_RibB)
		table.insert(handle.Helices, newHelix(VIOLET, 2, 14, 3.2, 0.55, 1.4, -5, 0.2))
	elseif kind == "Lance" then
		table.insert(handle.Pieces, { Part = mesh("Lance", lighten(CYAN, 0.6), 0), Spin = Vector3.zero })
		table.insert(handle.Pieces, { Part = mesh("LanceShell", CYAN, 0.35), Spin = Vector3.zero })
		-- the signature double helix: 3 turns over 9 studs (Blender T_LRibA/T_LRibB)
		table.insert(handle.Helices, newHelix(CYAN, 2, 30, 9, 0.45, 3, -6, 0.22))
		-- the long wake left along the path, from the launch point to the lance
		local startPart = holder(CFrame.new(origin))
		local a0 = Instance.new("Attachment")
		a0.Parent = startPart
		local a1 = Instance.new("Attachment")
		a1.Parent = carrier
		local wake = Instance.new("Beam")
		wake.Attachment0 = a0
		wake.Attachment1 = a1
		wake.Texture = TRAIL
		wake.TextureMode = Enum.TextureMode.Stretch
		wake.TextureSpeed = 0
		wake.FaceCamera = true
		wake.Width0 = 0.25
		wake.Width1 = 0.6
		wake.LightEmission = 1
		wake.LightInfluence = 0
		wake.Brightness = 1.6
		wake.Color = ColorSequence.new(CYAN)
		wake.Transparency = sequence(0, 0.7, 1, 0.1)
		wake.Parent = carrier
		handle.Wake = wake
		handle.WakeStart = a0
	else -- Snare: a pink core inside three gyroscope rings
		-- small saturated core (a pale one blooms to white and hides the rings), thin gyroscope rings
		local core = mesh("SnareCore", SNARE_DEEP, 0.1)
		table.insert(handle.Pieces, { Part = core, Spin = Vector3.zero, Scale = 0.65 })
		for i, axis in { Vector3.new(4, 0, 0), Vector3.new(0, 5, 0), Vector3.new(3, 3, 0) } do
			local ring = mesh("Ring", SNARE_RING, 0)
			ring.Size = templates.Ring.Size * 0.95
			table.insert(handle.Pieces, { Part = ring, Spin = axis * (1 + i * 0.2) })
		end
	end
	-- glints shed along the flight
	table.insert(handle.Emitters, emitter(carrier, {
		Texture = FLARE,
		Color = ColorSequence.new(spec.Accent),
		Brightness = 1,
		Rate = if kind == "Snare" then 18 else 28,
		Lifetime = NumberRange.new(0.3, 0.5),
		Speed = NumberRange.new(1.5, 3.5),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 4, 0),
		Drag = 2,
		Size = sequence(0, 0.45, 1, 0),
	}))
	handle.Light.Color = spec.Color
	handle.Light.Range = 11
	handle.Light.Brightness = 2.5
	handle.Light.Parent = carrier
	-- release burst at the hand
	spikes(CFrame.lookAt(origin, origin + dir), spec.Accent, 6, 30, NumberRange.new(12, 22), 1.1)
	VexFx.Move(handle, origin, dir)
	return handle
end

function VexFx.Move(handle: Handle, position: Vector3, direction: Vector3)
	if handle.Finished then
		return
	end
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	local age = os.clock() - handle.Born
	local grow = math.clamp(age / 0.05, 0.4, 1)
	local frame = CFrame.lookAt(position, position + dir)
	handle.Part.CFrame = frame
	for _, piece in handle.Pieces do
		local spin = piece.Spin * age * math.pi * 2
		-- The star mesh lies flat (facing the top-down camera) and spins about the vertical.
		local orient = if handle.Kind == "Star" then CFrame.Angles(0, spin.Z, 0) else CFrame.Angles(spin.X, spin.Y, spin.Z)
		piece.Part.CFrame = frame * orient
		piece.Part.Size = templates[piece.Part.Name:sub(7)].Size * grow * (piece.Scale or (if piece.Part.Name == "VexFx_Ring" then 0.95 else 1))
	end
	local travelled = (Vector3.new(position.X, 0, position.Z) - Vector3.new(handle.Origin.X, 0, handle.Origin.Z)).Magnitude
	for _, helix in handle.Helices do
		placeHelix(helix, frame, age, travelled, 2)
	end
end

-- Ends a flight. "Hit" plays the ability's impact; anything else breaks it into shards.
function VexFx.Finish(handle: Handle, position: Vector3, direction: Vector3, reason: string)
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	VexFx.Move(handle, position, dir)
	handle.Finished = true
	for _, e in handle.Emitters do
		e.Enabled = false
	end
	TweenService:Create(handle.Light, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
	for _, piece in handle.Pieces do
		TweenService:Create(piece.Part, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Transparency = 1,
			Size = piece.Part.Size * 0.5,
		}):Play()
		Debris:AddItem(piece.Part, 0.12)
	end
	for _, helix in handle.Helices do
		for _, seg in helix.Parts do
			TweenService:Create(seg.Part, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Transparency = 1,
				Size = seg.Part.Size * Vector3.new(0.3, 0.3, 1),
			}):Play()
			Debris:AddItem(seg.Part, 0.22)
		end
	end
	if handle.Wake then
		TweenService:Create(handle.Wake, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Width0 = 0, Width1 = 0 }):Play()
	end
	if handle.WakeStart then
		Debris:AddItem(handle.WakeStart.Parent :: Instance, 0.6)
	end
	Debris:AddItem(handle.Part, 0.6)

	local spec = KINDS[handle.Kind]
	local at = CFrame.lookAt(position, position + dir)
	if reason == "Hit" then
		if handle.Kind == "Star" then
			spikes(at, GOLD, 9, 55, NumberRange.new(14, 24), 1.3)
			for _ = 1, 4 do
				flingShard(position, coneDirection(dir, 55, 0.6) * (7 + math.random() * 5), 0.35, 0.8, VIOLET)
			end
			ringPulse(at, VIOLET, 0.3, 2.2, 0.22)
		elseif handle.Kind == "Snare" then
			spikes(at, PINK, 6, 60, NumberRange.new(12, 20), 1.1)
		else
			spikes(at, CYAN, 6, 25, NumberRange.new(20, 30), 1.2)
		end
		flash(position, spec.Color, 12, 3, 0.25)
	else
		for _ = 1, if handle.Kind == "Lance" then 8 else 5 do
			flingShard(position, coneDirection(dir, 35, 0.3) * (5 + math.random() * 6), 0.4, 0.6, spec.Color)
		end
		spikes(at, spec.Accent, 4, 30, NumberRange.new(6, 12), 0.9)
	end
end

-- Piercing Bolt passing through a target: a ring around the bolt's path and sparks carrying on.
function VexFx.Pierce(position: Vector3, direction: Vector3)
	local dir = Vector3.new(direction.X, 0, direction.Z)
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(0, 0, -1)
	local at = CFrame.lookAt(position, position + dir)
	ringPulse(at * CFrame.Angles(math.rad(90), 0, 0), CYAN, 0.4, 2.0, 0.2)
	spikes(at, CYAN, 6, 22, NumberRange.new(20, 32), 1.2)
	for _ = 1, 3 do
		flingShard(position, coneDirection(dir, 30, 0.5) * (8 + math.random() * 5), 0.3, 0.6, CYAN)
	end
	flash(position, CYAN, 10, 3, 0.2)
end

-- ======================================================================= casts
-- Preview: the floor lane, a cast preview EffectsController hides from enemies.
export type Cast = { Parts: { Instance }, Update: (progress: number, root: BasePart, facing: Vector3) -> (), Preview: { Instance }? }

local function gatherEmitter(parent: Instance, color: Color3, rate: number): ParticleEmitter
	return emitter(parent, {
		Texture = FLARE,
		Color = ColorSequence.new(color),
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		Rate = rate,
		Lifetime = NumberRange.new(0.16),
		Speed = NumberRange.new(13, 15),
		Size = sequence(0, 0.25, 0.6, 0.55, 1, 0.1),
		Transparency = sequence(0, 1, 0.3, 0.1, 1, 0.4),
	})
end

-- `length` is the lane's length in studs (the ability's range from in front of Vex); the lance and
-- the snare draw one.
-- A faint lane on the floor plus a bright fill that races to its end over the cast.
local function floorLane(color: Color3, width: number, length: number): (Part, Part)
	local function floorPart(size: Vector3, transparency: number): Part
		local p = holder(CFrame.identity)
		p.Material = Enum.Material.Neon
		p.Color = color
		p.Transparency = transparency
		p.Size = size
		return p
	end
	local lane = floorPart(Vector3.new(width, 0.05, length), 0.8)
	local fill = floorPart(Vector3.new(width * 0.7, 0.05, 0.05), 0.3)
	fill.Name = "LaneFill"
	return lane, fill
end

function VexFx.NewCast(kind: string, floorY: number, length: number): Cast
	local gather = holder(CFrame.identity)
	gather.Size = Vector3.one * 4.5
	local parts: { Instance } = { gather }
	local forming: { MeshPart } = {}
	local rings: { MeshPart } = {}
	local lane: Part?, laneFill: Part? = nil, nil
	if kind == "Star" then
		gatherEmitter(gather, GOLD, 40)
		forming = { mesh("Star", GOLD, 0), mesh("StarShell", VIOLET, 0.5) }
	elseif kind == "Lance" then
		gatherEmitter(gather, CYAN, 70)
		forming = { mesh("Lance", lighten(CYAN, 0.6), 0), mesh("LanceShell", CYAN, 0.35) }
		for _ = 1, 3 do
			table.insert(rings, mesh("Ring", CYAN, 0.1))
		end
		lane, laneFill = floorLane(CYAN, 0.7, length)
		table.insert(parts, lane)
		table.insert(parts, laneFill)
	else
		gatherEmitter(gather, PINK, 50)
		forming = { mesh("SnareCore", lighten(PINK, 0.5), 0) }
		-- the snare orb is wide, so its lane is wider too
		lane, laneFill = floorLane(PINK, 1.9, length)
		table.insert(parts, lane)
		table.insert(parts, laneFill)
	end
	for _, p in forming do
		table.insert(parts, p)
	end
	for _, r in rings do
		table.insert(parts, r)
	end
	return {
		Parts = parts,
		Preview = if lane and laneFill then { lane, laneFill } else {},
		Update = function(progress: number, root: BasePart, facing: Vector3)
			local hand = root.Position + facing * 1.4 + Vector3.new(0, 0.4, 0)
			gather.CFrame = CFrame.new(hand)
			local grow = 0.05 + 0.8 * progress * progress
			local frame = CFrame.lookAt(hand, hand + facing)
			for _, p in forming do
				local name = p.Name:sub(7)
				p.Size = templates[name].Size * grow
				p.CFrame = if kind == "Star" then frame * CFrame.Angles(0, progress * math.pi, 0) else frame
			end
			local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
			for i, r in rings do
				local radius = math.max(2.4 - (i - 1) * 0.4 - 2.1 * progress, 0.25)
				r.Size = unit * radius
				r.CFrame = frame * CFrame.new(0, 0, -(0.6 + (i - 1) * 0.9)) * CFrame.Angles(math.rad(90), 0, 0)
			end
			if lane and laneFill then
				local start = Vector3.new(root.Position.X, floorY + 0.06, root.Position.Z) + facing * 1.0
				local laneFrame = CFrame.lookAt(start, start + facing)
				lane.CFrame = laneFrame * CFrame.new(0, 0, -length / 2)
				local filled = math.max(length * progress, 0.05)
				laneFill.Size = Vector3.new(lane.Size.X * 0.7, 0.05, filled)
				laneFill.CFrame = laneFrame * CFrame.new(0, 0.01, -filled / 2)
			end
		end,
	}
end

-- ======================================================================= Prism Ward
export type Stance = { Parts: { Instance }, Update: (root: BasePart) -> () }

function VexFx.NewPrismStance(): Stance
	local prisms = {}
	for i = 1, 3 do
		prisms[i] = mesh("Prism", lighten(VIOLET, 0.65), 0)
	end
	local born = os.clock()
	return {
		Parts = prisms,
		Update = function(root: BasePart)
			local age = os.clock() - born
			local grow = math.clamp(age / 0.1, 0.2, 1)
			for i, prism in prisms do
				local a = age * math.pi * 1.5 + (i - 1) / 3 * math.pi * 2
				local offset = Vector3.new(math.cos(a), 0, math.sin(a)) * 1.7
				local point = root.Position + Vector3.new(0, 0.9, 0) + offset
				prism.Size = templates.Prism.Size * grow
				prism.CFrame = CFrame.lookAt(point, point + offset) * CFrame.Angles(math.rad(90), 0, 0)
			end
		end,
	}
end

-- A shot turned back by Prism Ward: violet streaks and shards and a ring facing the attacker.
function VexFx.Reflect(position: Vector3, towardAttacker: Vector3)
	local dir = Vector3.new(towardAttacker.X, 0, towardAttacker.Z)
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(0, 0, -1)
	local at = CFrame.lookAt(position, position + dir)
	spikes(at, VIOLET, 8, 70, NumberRange.new(10, 18), 1.2)
	for _ = 1, 6 do
		flingShard(position, coneDirection(dir, 70, 0.6) * (6 + math.random() * 5), 0.35, 0.7, VIOLET)
	end
	ringPulse(at * CFrame.Angles(math.rad(90), 0, 0), VIOLET, 0.3, 2.4, 0.22)
	flash(position, VIOLET, 12, 3, 0.25)
end

-- ======================================================================= Arcane Snare root
-- A rune circle under the target and three shackle rings snapping tight around it, following it for
-- `duration`, then shattering.
function VexFx.Shackles(target: BasePart, floorY: number, duration: number)
	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
	local rune = mesh("Ring", PINK, 0.1)
	local shackles = {}
	for i = 1, 3 do
		shackles[i] = mesh("Ring", PINK, 0.05)
	end
	local born = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local age = os.clock() - born
		if age >= duration or not target.Parent then
			connection:Disconnect()
			local at = target.Position
			for _, ring in { rune, table.unpack(shackles) } do
				TweenService:Create(ring, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Size = ring.Size * 1.4,
					Transparency = 1,
				}):Play()
				Debris:AddItem(ring, 0.16)
			end
			if target.Parent then
				for _ = 1, 6 do
					flingShard(at, coneDirection(Vector3.new(1, 0, 0), 180, 0.6) * (5 + math.random() * 5), 0.35, 0.6, PINK)
				end
			end
			return
		end
		local floor = Vector3.new(target.Position.X, floorY + 0.06, target.Position.Z)
		local runeGrow = 1 - (1 - math.min(age / 0.13, 1)) ^ 3
		rune.Size = Vector3.new(unit.X * 2.2 * runeGrow, unit.Y * 0.6, unit.Z * 2.2 * runeGrow)
		rune.CFrame = CFrame.new(floor) * CFrame.Angles(0, age * 1.2, 0)
		for i, ring in shackles do
			local t = math.clamp((age - (i - 1) * 0.03) / 0.12, 0, 1)
			-- snaps from wide to just outside the target's body (characters are about 2 studs wide)
			local radius = 2.4 - 1.0 * (1 - (1 - t) ^ 3)
			ring.Size = unit * radius
			ring.CFrame = CFrame.new(floor + Vector3.new(0, 0.8 + (i - 1) * 1.2, 0)) * CFrame.Angles(0, age * (if i % 2 == 0 then -2 else 2), 0)
		end
	end)
end

-- ======================================================================= Starshard marks
-- One ring on the floor around the target per stack (gold inside, violet outside), turning in
-- opposite directions and following the target, until the stacks lapse or proc.
type MarkState = { Rings: { MeshPart }, Root: BasePart, ExpiresAt: number, Connection: RBXScriptConnection }
local markStates: { [BasePart]: MarkState } = {}
local MARK_RADII = { 1.9, 2.6 }
local MARK_COLORS = { GOLD, VIOLET }

local function clearMarks(root: BasePart, pop: boolean)
	local state = markStates[root]
	if not state then
		return
	end
	markStates[root] = nil
	state.Connection:Disconnect()
	for _, ring in state.Rings do
		local grow = if pop then 1.6 else 0.6
		TweenService:Create(ring, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = ring.Size * grow,
			Transparency = 1,
		}):Play()
		Debris:AddItem(ring, 0.2)
	end
end

-- Shows `stacks` mark rings on `root` for `window` seconds. stacks = 0 with `proc` bursts them: the
-- third hit, which deals the bonus damage and roots.
function VexFx.SetMarks(root: BasePart, floorY: number, stacks: number, window: number?, proc: boolean)
	if proc then
		clearMarks(root, true)
		local at = Vector3.new(root.Position.X, floorY + 0.4, root.Position.Z)
		spikes(CFrame.lookAt(at, at + Vector3.yAxis), GOLD, 10, 85, NumberRange.new(10, 18), 1.3)
		ringPulse(CFrame.new(Vector3.new(at.X, floorY + 0.08, at.Z)), GOLD, 1.5, 4, 0.3)
		flash(at, GOLD, 12, 4, 0.3)
		return
	end
	local state = markStates[root]
	if not state then
		local newState: MarkState
		newState = {
			Rings = {},
			Root = root,
			ExpiresAt = 0,
			Connection = RunService.RenderStepped:Connect(function()
				if not root.Parent or os.clock() >= newState.ExpiresAt then
					clearMarks(root, false)
					return
				end
				local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
				local floor = Vector3.new(root.Position.X, floorY + 0.07, root.Position.Z)
				local t = os.clock()
				for i, ring in newState.Rings do
					local radius = MARK_RADII[i] or MARK_RADII[#MARK_RADII]
					ring.Size = Vector3.new(unit.X * radius, unit.Y * 0.7, unit.Z * radius)
					ring.CFrame = CFrame.new(floor) * CFrame.Angles(0, t * (if i % 2 == 0 then -1.5 else 1.5), 0)
				end
			end),
		}
		state = newState
		markStates[root] = state
	end
	state.ExpiresAt = os.clock() + (window or 4)
	while #state.Rings < stacks do
		local index = #state.Rings + 1
		local ring = mesh("Ring", MARK_COLORS[index] or VIOLET, 0.15)
		table.insert(state.Rings, ring)
		-- pop the new ring in: a quick flash ring growing into place
		ringPulse(CFrame.new(Vector3.new(root.Position.X, floorY + 0.08, root.Position.Z)), MARK_COLORS[index] or VIOLET, 0.5, (MARK_RADII[index] or 2.6) + 0.6, 0.18)
	end
end

-- ======================================================================= Astral Barrage
-- One strike's warning: a gold ring on the floor that fills in over `warning` seconds while a gold
-- star falls from the sky onto it.
function VexFx.BarrageStrike(position: Vector3, radius: number, warning: number)
	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
	local ring = mesh("Ring", GOLD, 0.15)
	ring.CFrame = CFrame.new(position + Vector3.new(0, 0.06, 0))
	ring.Size = Vector3.new(unit.X * radius * 0.3, unit.Y * 0.6, unit.Z * radius * 0.3)
	TweenService:Create(ring, TweenInfo.new(warning, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Size = Vector3.new(unit.X * radius, unit.Y * 0.6, unit.Z * radius),
	}):Play()
	Debris:AddItem(ring, warning)
	local start = position + Vector3.new(-5, 30, 6)
	local landing = position + Vector3.new(0, 0.4, 0)
	local star = mesh("GoldStar", lighten(GOLD, 0.3), 0)
	local carrier = holder(CFrame.lookAt(start, landing))
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(-0.45, 0, 0)
	a0.Parent = carrier
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0.45, 0, 0)
	a1.Parent = carrier
	local streak = Instance.new("Trail")
	streak.Attachment0 = a0
	streak.Attachment1 = a1
	streak.Texture = TRAIL
	streak.LightEmission = 1
	streak.LightInfluence = 0
	streak.Brightness = 1.8
	streak.FaceCamera = true
	streak.Lifetime = 0.18
	streak.Color = ColorSequence.new(lighten(GOLD, 0.4), GOLD)
	streak.Transparency = sequence(0, 0.05, 1, 1)
	streak.WidthScale = sequence(0, 1, 1, 0.1)
	streak.Parent = carrier
	local born = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = math.min((os.clock() - born) / warning, 1)
		local point = start:Lerp(landing, t * t) -- accelerates down
		carrier.CFrame = CFrame.lookAt(point, landing)
		star.CFrame = CFrame.new(point) * CFrame.Angles(0, t * 8, 0)
		if t >= 1 then
			connection:Disconnect()
			star:Destroy()
			streak.Enabled = false
			Debris:AddItem(carrier, 0.3)
		end
	end)
end

-- A star landing: gold starburst, shockwave ring, gold shards and a flash. `big` for the centre strike.
function VexFx.BarrageImpact(position: Vector3, radius: number, big: boolean)
	local scale = if big then 1.6 else 1
	local centre = position + Vector3.new(0, 0.5, 0)
	spikes(CFrame.lookAt(centre, centre + Vector3.yAxis), GOLD, math.round(10 * scale), 80, NumberRange.new(10 * scale, 20 * scale), 1.4 * scale)
	for _ = 1, math.round(6 * scale) do
		flingShard(centre, coneDirection(Vector3.new(1, 0, 0), 180, 0.7) * (7 + math.random() * 6) * scale, 0.4, 0.8 * scale, GOLD)
	end
	ringPulse(CFrame.new(position + Vector3.new(0, 0.08, 0)), GOLD, 0.5, radius * 1.2, 0.3)
	flash(centre, GOLD, radius * 3, 5 * scale, 0.3)
end

-- ======================================================================= Phase Shift
-- Bursting into smoke (or reforming): violet streaks and shards and a ring on the floor.
function VexFx.PhaseBurst(position: Vector3, floorY: number)
	spikes(CFrame.lookAt(position, position + Vector3.yAxis), VIOLET, 8, 90, NumberRange.new(8, 14), 1.2)
	for _ = 1, 6 do
		flingShard(position, coneDirection(Vector3.new(1, 0, 0), 180, 0.7) * (5 + math.random() * 5), 0.35, 0.65, VIOLET)
	end
	ringPulse(CFrame.new(Vector3.new(position.X, floorY + 0.06, position.Z)), VIOLET, 0.4, 3, 0.25)
	flash(position, VIOLET, 12, 3, 0.3)
end

return VexFx
