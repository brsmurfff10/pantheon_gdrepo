-- Liora's kit in the toon style approved in Blender (ArenaVFX/Liora/liora_kit.blend), rebuilt from the
-- same meshes (LioraMeshes, exported by export_for_roblox.py). Glows are Neon; the cartoon pieces
-- (smoke, stone, the flask's liquid and cork, + signs) are lit plastic with an ink outline: the
-- "<Name>Ink" hull, inside out and single-sided, so only its rim shows. Each mesh is centred on its
-- bounding box; its O offset puts pieces modelled together back in place.
--
--   Venom Dart (LMB)      Spawn("Orb"): green core in a wobbling purple shell, twin spiral trails,
--                         bubbles and drips; a splash of drips, streaks and toxic gas on hit (Splat)
--   Mending Flask (RMB)   ThrowFlask: the corked potion tumbling along its arc under a green swoosh,
--                         shedding sparkles; FlaskShatter: splash crown, glass, ring, rising + signs
--   Petrify (E)           Spawn("Arrow"): the stone arrow spinning with speed lines, grey spiral trails
--                         and a dust wake; shatters into rock and dust; StoneCrumble when it ends
--   Tumble (R)            DustPop where the roll starts, RollTrail along it, HasteSwirl afterwards
--   Sanctuary (Space)     NewBubble: the yellow honeycomb bubble; Pop bursts it into sparkles
-- Casts: NewCast(kind) forms the orb, or draws the arrow back, at Liora's hand.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local MESHES = require(script.Parent.LioraMeshes)
local MeshLibrary = require(script.Parent.MeshLibrary)

local LioraFx = {}
-- False when some meshes could not be loaded; EffectsController then uses the generic glow effects.
LioraFx.Ready = false

local SPARK = "rbxassetid://110902944443310" -- streak
local FLARE = "rbxassetid://130671782879476" -- glint
local TRAIL = "rbxassetid://79626073838039"
local BUBBLE = "rbxassetid://107282696611538" -- soft round mote

local WHITE = Color3.new(1, 1, 1)
local INK = Color3.fromRGB(5, 6, 8)
local TOXIC = Color3.fromRGB(120, 235, 35)
local TOXIC_CORE = Color3.fromRGB(150, 240, 50)
local VENOM = Color3.fromRGB(150, 70, 235)
local TOX_GAS = Color3.fromRGB(110, 200, 40)
local VENOM_GAS = Color3.fromRGB(125, 70, 185)
local HEAL = Color3.fromRGB(80, 240, 140)
local HEAL_TOON = Color3.fromRGB(70, 215, 120)
local GLASS = Color3.fromRGB(200, 245, 230)
local CORK = Color3.fromRGB(150, 98, 52)
local GOLD = Color3.fromRGB(255, 205, 80)
local STONE = Color3.fromRGB(120, 120, 130)
local STONE_LIGHT = Color3.fromRGB(215, 215, 225)
local STONE_DUST = Color3.fromRGB(135, 135, 145)
local DUST = Color3.fromRGB(215, 188, 140)
local MINT = Color3.fromRGB(120, 245, 195)
local SHIELD = Color3.fromRGB(255, 205, 70)

local GRAVITY = 45 -- studs/s^2 for lobbed debris

local folder: Instance? = nil
local templates: { [string]: MeshPart } = {}

function LioraFx.Init(parent: Instance)
	folder = parent
	local ready
	templates, ready = MeshLibrary.Load("LioraFx_", MESHES)
	LioraFx.Ready = ready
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
	assert(folder, "LioraFx.Init must be called first")
	local part = templates[name]:Clone()
	part.Color = color
	part.Transparency = transparency
	part.Size = templates[name].Size * (scale or 1)
	if material then
		part.Material = material
	end
	part:SetAttribute("Scale", scale or 1)
	part.Parent = folder
	return part
end

-- A cartoon piece: the lit body and its ink outline hull, placed and sized together.
local function toon(name: string, color: Color3, scale: number?, material: Enum.Material?): { MeshPart }
	local body = mesh(name, color, 0, scale, material or Enum.Material.SmoothPlastic)
	local ink = mesh(name .. "Ink", INK, 0, scale, Enum.Material.SmoothPlastic)
	ink.DoubleSided = false -- only the hull's far side draws: an outline around the body
	return { body, ink }
end

local function meshName(part: MeshPart): string
	return part.Name:sub(9) -- strip "LioraFx_"
end

-- Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre.
local function place(part: MeshPart, frame: CFrame, scale: number?)
	local o = MESHES[meshName(part)].O
	local s = scale or part:GetAttribute("Scale") or 1
	part.CFrame = frame * CFrame.new(o[1] * s, o[2] * s, o[3] * s)
end

local function resize(part: MeshPart, scale: number)
	part.Size = templates[meshName(part)].Size * scale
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
	assert(folder, "LioraFx.Init must be called first")
	local part = Instance.new("Part")
	part.Name = "LioraFx"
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
	e.Brightness = 1.6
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

-- A planar direction within `degrees` of `forward`.
local function coneDirection(forward: Vector3, degrees: number): Vector3
	return CFrame.Angles(0, math.rad((math.random() * 2 - 1) * degrees), 0) * flat(forward)
end

local function cameraPosition(fallback: Vector3): Vector3
	local camera = workspace.CurrentCamera
	return if camera then camera.CFrame.Position else fallback + Vector3.new(0, 40, 25)
end

-- Two attachments on `parent` and a trail between them.
local function trail(parent: Instance, p0: Vector3, p1: Vector3, color: ColorSequence, lifetime: number, faceCamera: boolean): (Trail, Attachment, Attachment)
	local a0 = Instance.new("Attachment")
	a0.Position = p0
	a0.Parent = parent
	local a1 = Instance.new("Attachment")
	a1.Position = p1
	a1.Parent = parent
	local t = Instance.new("Trail")
	t.Attachment0 = a0
	t.Attachment1 = a1
	t.Texture = TRAIL
	t.TextureMode = Enum.TextureMode.Stretch
	t.LightEmission = 1
	t.LightInfluence = 0
	t.Brightness = 1.6
	t.FaceCamera = faceCamera
	t.Lifetime = lifetime
	t.MinLength = 0.05
	t.Color = color
	t.Transparency = sequence(0, 0, 0.6, 0.35, 1, 1)
	t.WidthScale = sequence(0, 1, 1, 0.15)
	t.Parent = parent
	return t, a0, a1
end

-- ======================================================================= moving debris and puffs
-- Pieces thrown with a velocity, falling under gravity (none for drifting motes), tumbling (or
-- pointing along their motion) and shrinking out over the last part of their life.
type Flyer = { Parts: { MeshPart }, Position: Vector3, Velocity: Vector3, Gravity: number, Drag: number, Spin: Vector3, Born: number, Life: number, Scale: number, AlongVelocity: boolean }
local flyers: { Flyer } = {}

local function fling(parts: { MeshPart }, from: Vector3, velocity: Vector3, life: number, scale: number, gravity: number, alongVelocity: boolean?, drag: number?)
	table.insert(flyers, {
		Parts = parts,
		Position = from,
		Velocity = velocity,
		Gravity = gravity,
		Drag = drag or 1,
		Spin = Vector3.new(math.random(-10, 10), math.random(-10, 10), math.random(-10, 10)),
		Born = os.clock(),
		Life = life,
		Scale = scale,
		AlongVelocity = alongVelocity == true,
	})
end

-- Cartoon puffs: pop in past full size, settle, then shrink away while drifting.
type Puff = { Parts: { MeshPart }, At: Vector3, Drift: Vector3, Yaw: number, Born: number, Life: number, Size: number }
local puffs: { Puff } = {}

local function poof(color: Color3, at: Vector3, life: number, size: number, drift: Vector3)
	local parts = toon("Cloud", color, 0.01)
	table.insert(puffs, { Parts = parts, At = at, Drift = drift, Yaw = math.random() * math.pi * 2, Born = os.clock(), Life = life, Size = size })
	placeAll(parts, CFrame.new(at), 0.01)
end

local function updatePieces(dt: number)
	local clock = os.clock()
	for i = #flyers, 1, -1 do
		local f = flyers[i]
		local t = (clock - f.Born) / f.Life
		if t >= 1 or not f.Parts[1].Parent then
			destroyAll(f.Parts)
			table.remove(flyers, i)
		else
			f.Velocity -= Vector3.new(0, f.Gravity * dt, 0)
			f.Velocity *= math.max(1 - f.Drag * dt, 0)
			f.Position += f.Velocity * dt
			if f.Gravity > 0 and f.Position.Y < 0.15 then
				f.Position = Vector3.new(f.Position.X, 0.15, f.Position.Z)
				f.Velocity = Vector3.new(f.Velocity.X * 0.5, 0, f.Velocity.Z * 0.5)
			end
			local age = clock - f.Born
			local grow = if t < 0.12 then 0.6 + 0.4 * t / 0.12 elseif t < 0.6 then 1 else 1 - (t - 0.6) / 0.4
			local frame = if f.AlongVelocity and f.Velocity.Magnitude > 0.1
				then CFrame.lookAt(f.Position, f.Position + f.Velocity)
				else CFrame.new(f.Position) * CFrame.Angles(f.Spin.X * age, f.Spin.Y * age, f.Spin.Z * age)
			placeAll(f.Parts, frame, math.max(f.Scale * grow, 0.01))
		end
	end
	for i = #puffs, 1, -1 do
		local p = puffs[i]
		local t = (clock - p.Born) / p.Life
		if t >= 1 then
			destroyAll(p.Parts)
			table.remove(puffs, i)
		else
			local s
			if t < 0.12 then
				s = 0.3 + (1.18 - 0.3) * (1 - (1 - t / 0.12) ^ 2)
			elseif t < 0.22 then
				s = 1.18 - 0.18 * (t - 0.12) / 0.1
			else
				s = 1 - ((t - 0.22) / 0.78) ^ 2
			end
			local drift = p.Drift * (1 - (1 - t) ^ 2)
			placeAll(p.Parts, CFrame.new(p.At + drift) * CFrame.Angles(0, p.Yaw + t * 0.6, 0), math.max(p.Size * s, 0.01))
		end
	end
end

-- ======================================================================= shared bursts
-- The anime impact frame: a jagged white star facing the camera that snaps open for a few frames.
local function impact(position: Vector3, size: number)
	local star = mesh("Impact", WHITE, 0, 0.05)
	local frame = CFrame.lookAt(position, cameraPosition(position)) * CFrame.Angles(math.rad(90), 0, 0) * CFrame.Angles(0, math.random() * math.pi * 2, 0)
	local born = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = os.clock() - born
		local s = if t < 0.03 then size * (0.4 + 0.6 * t / 0.03) elseif t < 0.1 then size * (1 + (t - 0.03)) else 0
		if s <= 0 then
			connection:Disconnect()
			star:Destroy()
			return
		end
		resize(star, s)
		place(star, frame)
	end)
end

-- One-shot spray of streaks from `at` along its LookVector (cone half-angle `spread`).
local function spikes(at: CFrame, color: Color3, count: number, spread: number, speed: NumberRange, size: number)
	local part = holder(at)
	emitter(part, {
		Texture = SPARK,
		Color = ColorSequence.new(color:Lerp(WHITE, 0.35), color),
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

-- Glints (sparkles) burst from `at`, or shed while the returned emitter is enabled.
local function glints(parent: Instance, color: Color3, rate: number, speed: number, size: number): ParticleEmitter
	return emitter(parent, {
		Texture = FLARE,
		Color = ColorSequence.new(color),
		Rate = rate,
		Lifetime = NumberRange.new(0.3, 0.5),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 180),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-200, 200),
		Drag = 2,
		Size = sequence(0, size, 1, 0),
	})
end

local function bubbles(parent: Instance, color: Color3, rate: number, size: number): ParticleEmitter
	return emitter(parent, {
		Texture = BUBBLE,
		Color = ColorSequence.new(color),
		LightEmission = 0.8,
		Rate = rate,
		Lifetime = NumberRange.new(0.3, 0.55),
		Speed = NumberRange.new(0.5, 2.5),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 4, 0),
		Size = sequence(0, size, 1, size * 0.2),
		Transparency = sequence(0, 0, 0.8, 0.2, 1, 1),
	})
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

local function lob(name: string, color: Color3, outlined: boolean, from: Vector3, around: Vector3, degrees: number, speed: NumberRange, up: NumberRange, life: number, scale: number, alongVelocity: boolean?)
	local horizontal = coneDirection(around, degrees) * (speed.Min + math.random() * (speed.Max - speed.Min))
	local v = horizontal + Vector3.new(0, up.Min + math.random() * (up.Max - up.Min), 0)
	local parts = if outlined then toon(name, color, scale) else { mesh(name, color, 0, scale) }
	fling(parts, from, v, life, scale, GRAVITY, alongVelocity, 0.5)
end

-- ======================================================================= projectiles
type Spiral = { A0: Attachment, A1: Attachment, Radius: number, Width: number, Phase: number, Turns: number }

export type Handle = {
	Kind: string,
	Part: Part, -- carrier: trails, emitters and light
	Body: { MeshPart }, -- the orb's core, or the arrow (and its outline)
	Shell: MeshPart?,
	Emitters: { ParticleEmitter },
	Trails: { Trail },
	Spirals: { Spiral },
	Light: PointLight,
	Origin: Vector3,
	Born: number,
	LastShed: number,
	LastWake: number,
	Finished: boolean,
}

-- Twin ribbons winding around the flight axis: each is a trail between two attachments that orbit
-- the carrier, so the trail left behind is a helix.
local function spiral(handle: Handle, color: Color3, radius: number, width: number, phase: number, turns: number, lifetime: number)
	local t, a0, a1 = trail(handle.Part, Vector3.zero, Vector3.zero, ColorSequence.new(color:Lerp(WHITE, 0.4), color), lifetime, false)
	table.insert(handle.Trails, t)
	table.insert(handle.Spirals, { A0 = a0, A1 = a1, Radius = radius, Width = width, Phase = phase, Turns = turns })
end

function LioraFx.Spawn(kind: string, origin: Vector3, direction: Vector3): Handle
	assert(kind == "Orb" or kind == "Arrow", `Unknown LioraFx projectile {kind}`)
	local dir = flat(direction)
	local carrier = holder(CFrame.lookAt(origin, origin + dir))
	local handle: Handle = {
		Kind = kind,
		Part = carrier,
		Body = {},
		Shell = nil,
		Emitters = {},
		Trails = {},
		Spirals = {},
		Light = light(carrier, TOXIC, 12, 2.5),
		Origin = origin,
		Born = os.clock(),
		LastShed = 0,
		LastWake = 0,
		Finished = false,
	}
	if kind == "Orb" then
		handle.Body = { mesh("Orb", TOXIC_CORE, 0) }
		handle.Shell = mesh("OrbShell", VENOM, 0.45)
		spiral(handle, TOXIC, 0.55, 0.45, 0, 6, 0.22)
		spiral(handle, VENOM, 0.55, 0.45, math.pi, 6, 0.22)
		-- the green smear right behind the orb
		table.insert(handle.Trails, (trail(carrier, Vector3.new(-0.45, 0, 0), Vector3.new(0.45, 0, 0), ColorSequence.new(TOXIC_CORE:Lerp(WHITE, 0.3), TOXIC), 0.09, true)))
		table.insert(handle.Emitters, bubbles(carrier, TOXIC, 45, 0.45))
		table.insert(handle.Emitters, bubbles(carrier, VENOM, 30, 0.4))
	else
		handle.Body = toon("Arrow", STONE, 1)
		handle.Light.Color = STONE_LIGHT
		handle.Light.Brightness = 1
		spiral(handle, STONE_LIGHT, 0.45, 0.3, 0, 3, 0.2)
		spiral(handle, STONE_LIGHT, 0.45, 0.3, math.pi, 3, 0.2)
		-- speed lines streaming back off the arrow
		local lines = holder(carrier.CFrame)
		lines.Size = Vector3.new(1.4, 1.2, 0.4)
		lines.Name = "LioraFxLines"
		table.insert(handle.Emitters, emitter(lines, {
			Texture = SPARK,
			Color = ColorSequence.new(WHITE, STONE_LIGHT),
			Orientation = Enum.ParticleOrientation.VelocityParallel,
			EmissionDirection = Enum.NormalId.Back,
			Shape = Enum.ParticleEmitterShape.Box,
			Rate = 70,
			Speed = NumberRange.new(10, 18),
			Lifetime = NumberRange.new(0.08, 0.14),
			Size = sequence(0, 0.9, 1, 0),
			Transparency = sequence(0, 0.2, 1, 1),
		}))
		lines.Parent = carrier
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = carrier
		weld.Part1 = lines
		weld.Parent = lines
		lines.Anchored = false
		lines.Massless = true
	end
	LioraFx.Move(handle, origin, dir)
	return handle
end

function LioraFx.Move(handle: Handle, position: Vector3, direction: Vector3)
	if handle.Finished then
		return
	end
	local dir = flat(direction)
	local age = os.clock() - handle.Born
	local frame = CFrame.lookAt(position, position + dir)
	handle.Part.CFrame = frame
	local grow = math.clamp(age / 0.05, 0.4, 1)
	for _, s in handle.Spirals do
		local a = s.Phase + age * s.Turns * math.pi * 2
		local radial = Vector3.new(math.cos(a), math.sin(a), 0)
		s.A0.Position = radial * (s.Radius - s.Width / 2) + Vector3.new(0, 0, 0.3)
		s.A1.Position = radial * (s.Radius + s.Width / 2) + Vector3.new(0, 0, 0.3)
	end
	if handle.Kind == "Orb" then
		placeAll(handle.Body, frame, grow)
		-- the shell wobbles and churns around the core
		local shell = handle.Shell :: MeshPart
		local squash = 1 + 0.14 * math.sin(age * 40)
		shell.Size = templates.OrbShell.Size * grow * Vector3.new(squash, 1 / squash, squash)
		shell.CFrame = frame * CFrame.Angles(age * 9, age * 12, age * 5)
		if age - handle.LastShed >= 0.03 then
			handle.LastShed = age
			local jitter = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 0.6
			fling({ mesh("Drop", TOXIC, 0) }, position + jitter, -dir * 3 + Vector3.new(0, 2, 0), 0.4, 1 + math.random() * 0.4, GRAVITY * 0.6, true)
		end
	else
		placeAll(handle.Body, frame * CFrame.Angles(0, 0, age * 25), grow) -- spins on its shaft
		if age - handle.LastShed >= 0.035 then
			handle.LastShed = age
			local jitter = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 0.7
			fling({ mesh("Rock", STONE, 0, 0.45, Enum.Material.SmoothPlastic) }, position + jitter - dir, -dir * 3 + Vector3.new(0, 1.5, 0), 0.35, 0.45, 0, false, 3)
		end
		if age - handle.LastWake >= 0.06 then
			handle.LastWake = age
			poof(STONE_DUST, position - dir * 1.6, 0.4, 0.4 + math.random() * 0.15, -dir * 1.5 + Vector3.new(0, 0.6, 0))
		end
	end
end

-- Ends a flight. "Hit": the orb bursts into a toxic splash, the arrow shatters into rock. "Wall": the
-- arrow sticks for a moment. Otherwise they fizzle out.
function LioraFx.Finish(handle: Handle, position: Vector3, direction: Vector3, reason: string, floorY: number)
	local dir = flat(direction)
	LioraFx.Move(handle, position, dir)
	handle.Finished = true
	for _, e in handle.Emitters do
		e.Enabled = false
	end
	for _, s in handle.Spirals do
		s.A0.Position, s.A1.Position = Vector3.zero, Vector3.zero
	end
	TweenService:Create(handle.Light, TweenInfo.new(0.25), { Brightness = 0 }):Play()
	Debris:AddItem(handle.Part, 0.6)

	if handle.Kind == "Orb" then
		destroyAll(handle.Body)
		;(handle.Shell :: MeshPart):Destroy()
		LioraFx.Splat(position, dir, floorY, if reason == "Hit" then 1 else 0.5)
		return
	end

	local arrow = handle.Body
	if reason == "Wall" then
		-- stuck in the wall, a little dust and grit, then it crumbles away
		placeAll(arrow, CFrame.lookAt(position, position + dir) * CFrame.new(0, 0, -0.6))
		impact(position, 0.8)
		for _ = 1, 2 do
			poof(STONE_DUST, position, 0.45, 0.6, Vector3.new(0, 0.8, 0) - dir * 1.2)
		end
		task.delay(0.5, function()
			for _ = 1, 4 do
				lob("Rock", STONE, true, position, -dir, 70, NumberRange.new(2, 5), NumberRange.new(3, 6), 0.5, 0.6)
			end
			destroyAll(arrow)
		end)
		return
	end
	destroyAll(arrow)
	local hit = reason == "Hit"
	if hit then
		impact(position, 1.6)
		spikes(CFrame.lookAt(position, position - dir), STONE_LIGHT, 10, 80, NumberRange.new(16, 26), 1.2)
		ringPulse(CFrame.lookAt(position, position + dir) * CFrame.Angles(math.rad(90), 0, 0), STONE_LIGHT, 0.3, 2.6, 0.25)
		flash(position, STONE_LIGHT, 12, 2.5, 0.25)
	end
	for _ = 1, if hit then 9 else 4 do
		lob("Rock", STONE, true, position, -dir, if hit then 110 else 60, NumberRange.new(3, 8), NumberRange.new(4, 9), 0.55, 0.9 + math.random() * 0.5)
	end
	for i = 1, if hit then 6 else 2 do
		local a = i / 6 * math.pi * 2
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		poof(STONE_DUST, position + out * 0.9 + Vector3.new(0, (i % 3) * 0.6 - 0.6, 0), 0.65, 1 + math.random() * 0.4, out * 1.6 + Vector3.new(0, 0.8, 0))
	end
end

-- Venom splash: an impact flash, toxic streaks and drips thrown back, a ring facing the flight, and
-- puffs of green and purple gas.
function LioraFx.Splat(position: Vector3, direction: Vector3, floorY: number, size: number)
	impact(position, 1.3 * size)
	spikes(CFrame.lookAt(position, position - direction), TOXIC, math.round(10 * size), 75, NumberRange.new(14, 22), 1.2 * size)
	for _ = 1, math.round(10 * size) do
		lob("Drop", TOXIC, false, position, -direction, 100, NumberRange.new(3, 8), NumberRange.new(4, 9), 0.5, 1.1 + math.random() * 0.5, true)
	end
	ringPulse(CFrame.lookAt(position, position + direction) * CFrame.Angles(math.rad(90), 0, 0), TOXIC, 0.3, 2.4 * size, 0.25)
	for i = 1, math.round(5 * size) do
		local at = position + Vector3.new(math.random() - 0.5, math.random() * 0.8 - 0.5, math.random() - 0.5) * 1.4
		local drift = Vector3.new(math.random() * 2 - 1, 1.4, math.random() * 2 - 1)
		task.delay((i - 1) * 0.03, poof, if i % 2 == 1 then TOX_GAS else VENOM_GAS, at, 0.6, (0.9 + math.random() * 0.4) * size, drift)
	end
	flash(position, TOXIC, 12, 3 * size, 0.3)
end

-- ======================================================================= casts
export type Cast = { Parts: { Instance }, Update: (progress: number, root: BasePart, facing: Vector3) -> () }

local function gather(parent: Instance, color: Color3, rate: number): ParticleEmitter
	return emitter(parent, {
		Texture = FLARE,
		Color = ColorSequence.new(color),
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		Rate = rate,
		Lifetime = NumberRange.new(0.16),
		Speed = NumberRange.new(13, 15),
		Size = sequence(0, 0.3, 0.6, 0.6, 1, 0.1),
		Transparency = sequence(0, 1, 0.3, 0.1, 1, 0.4),
	})
end

function LioraFx.NewCast(kind: string): Cast
	local glow = holder(CFrame.identity)
	glow.Size = Vector3.one * 4.5
	local parts: { Instance } = { glow }
	if kind == "Orb" then
		local core, shell = mesh("Orb", TOXIC_CORE, 0), mesh("OrbShell", VENOM, 0.45)
		table.insert(parts, core)
		table.insert(parts, shell)
		gather(glow, TOXIC, 50)
		light(glow, TOXIC, 8, 1.5)
		return {
			Parts = parts,
			Update = function(progress: number, root: BasePart, facing: Vector3)
				local hand = root.Position + facing * 1.5 + Vector3.new(0, 0.4, 0)
				local frame = CFrame.lookAt(hand, hand + facing)
				glow.CFrame = frame
				local grow = 0.1 + 0.9 * progress * progress
				resize(core, grow)
				place(core, frame)
				shell.Size = templates.OrbShell.Size * grow * (1 + 0.12 * math.sin(progress * 40))
				shell.CFrame = frame * CFrame.Angles(progress * 6, progress * 9, 0)
			end,
		}
	end
	assert(kind == "Arrow", `Unknown LioraFx cast {kind}`)
	local arrow = toon("Arrow", STONE, 0.2)
	for _, p in arrow do
		table.insert(parts, p)
	end
	gather(glow, STONE_LIGHT, 60)
	local l = light(glow, STONE_LIGHT, 7, 0)
	return {
		Parts = parts,
		Update = function(progress: number, root: BasePart, facing: Vector3)
			-- the arrow appears in front of Liora and is drawn back as the cast completes
			local draw = 1 - (1 - progress) ^ 2
			local hand = root.Position + facing * (2.6 - 1.4 * draw) + Vector3.new(0, 0.5, 0)
			local frame = CFrame.lookAt(hand, hand + facing)
			glow.CFrame = frame
			l.Brightness = 1.5 * progress
			placeAll(arrow, frame, 0.2 + 0.8 * math.min(progress / 0.2, 1))
		end,
	}
end

-- ======================================================================= Mending Flask
-- The corked flask thrown from `from` to `to` along an arc of the given peak height over `flightTime`,
-- tumbling end over end under a green swoosh, shedding sparkles and drops. The landing itself is
-- FlaskShatter (on the server's event).
function LioraFx.ThrowFlask(from: Vector3, to: Vector3, height: number, flightTime: number)
	local scale = 1.6
	local glass = mesh("FlaskGlass", GLASS, 0.55, scale, Enum.Material.Glass)
	local liquid = toon("FlaskLiquid", HEAL_TOON, scale)
	local cork = toon("FlaskCork", CORK, scale)
	local pieces = { glass, liquid[1], liquid[2], cork[1], cork[2] }
	local heading = flat(to - from)
	local side = heading:Cross(Vector3.yAxis)
	local carrier = holder(CFrame.new(from))
	local l = light(carrier, HEAL, 8, 1.2)
	local swoosh = trail(carrier, -side * 0.35, side * 0.35, ColorSequence.new(HEAL:Lerp(WHITE, 0.5), HEAL), 0.2, false)
	swoosh.Attachment0.Position = Vector3.new(-0.35, 0, 0)
	swoosh.Attachment1.Position = Vector3.new(0.35, 0, 0)
	local sparkGold = glints(carrier, GOLD, 25, 2, 0.55)
	local sparkGreen = glints(carrier, HEAL, 25, 2, 0.5)
	local started = os.clock()
	local lastDrop = 0
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = math.clamp((os.clock() - started) / flightTime, 0, 1)
		local position = from:Lerp(to, t) + Vector3.new(0, height * 4 * t * (1 - t), 0)
		-- the carrier lies flat along the path so the swoosh trails behind face up
		carrier.CFrame = CFrame.lookAt(position, position + heading)
		-- tumble about the flask's middle (its model origin is its base)
		local spin = CFrame.fromAxisAngle(side, -t * math.pi * 3.5)
		local frame = CFrame.new(position) * spin * CFrame.new(0, -0.6 * scale, 0)
		for _, piece in pieces do
			place(piece, frame)
		end
		if t - lastDrop > 0.1 then
			lastDrop = t
			fling({ mesh("Drop", HEAL, 0) }, position, Vector3.new(math.random() - 0.5, -1, math.random() - 0.5) * 2, 0.35, 0.9, GRAVITY * 0.6, true)
		end
		if t >= 1 then
			connection:Disconnect()
			destroyAll(pieces)
			sparkGold.Enabled = false
			sparkGreen.Enabled = false
			l.Enabled = false
			Debris:AddItem(carrier, 0.4)
		end
	end)
end

-- The flask bursting on the floor: an impact flash, a crown of splash and glass thrown up, green
-- streaks, a ring to the area's edge, and + signs and sparkles rising from each healed target.
function LioraFx.FlaskShatter(position: Vector3, radius: number, floorY: number, healed: { BasePart })
	local ground = Vector3.new(position.X, floorY, position.Z)
	local at = ground + Vector3.new(0, 0.5, 0)
	impact(at + Vector3.new(0, 0.4, 0), 1.4)
	for _ = 1, 14 do
		lob("Drop", HEAL, false, at, Vector3.new(1, 0, 0), 180, NumberRange.new(2, 6), NumberRange.new(9, 15), 0.6, 1.1 + math.random() * 0.6, true)
	end
	for _ = 1, 8 do
		local v = coneDirection(Vector3.new(1, 0, 0), 180) * (3 + math.random() * 4) + Vector3.new(0, 6 + math.random() * 5, 0)
		fling({ mesh("GlassShard", GLASS, 0.3, 1.4 + math.random() * 0.6, Enum.Material.Glass) }, at, v, 0.6, 1.4 + math.random() * 0.6, GRAVITY, false, 0.5)
	end
	spikes(CFrame.lookAt(at, at + Vector3.yAxis), HEAL, 8, 60, NumberRange.new(12, 20), 1.2)
	ringPulse(CFrame.new(ground + Vector3.new(0, 0.08, 0)), HEAL, 0.4, radius, 0.3)
	flash(at + Vector3.new(0, 1, 0), HEAL, radius * 3, 3, 0.35)
	for _, root in healed do
		LioraFx.HealBurst(root)
	end
end

-- + signs popping up and rising off a healed target, with sparkles.
function LioraFx.HealBurst(root: BasePart)
	for i = 1, 4 do
		task.delay(0.06 + (i - 1) * 0.07, function()
			if not root.Parent then
				return
			end
			local start = root.Position + Vector3.new(math.random() * 1.8 - 0.9, math.random() * 1.4 - 0.2, math.random() * 1.2 - 0.6)
			local plus = toon("Plus", HEAL_TOON, 0.3)
			local born = os.clock()
			local connection
			connection = RunService.RenderStepped:Connect(function()
				local t = (os.clock() - born) / 0.6
				if t >= 1 then
					connection:Disconnect()
					destroyAll(plus)
					return
				end
				local s = if t < 0.15 then 0.3 + 1.2 * t / 0.15 elseif t < 0.25 then 1.5 - 0.25 * (t - 0.15) / 0.1 else 1.25 * (1 - ((t - 0.25) / 0.75) ^ 2)
				local p = start + Vector3.new(0, 2.6 * (1 - (1 - t) ^ 2), 0)
				placeAll(plus, CFrame.lookAt(p, cameraPosition(p)), math.max(s, 0.01))
			end)
		end)
	end
	local part = holder(CFrame.new(root.Position - Vector3.new(0, 2, 0)))
	part.Size = Vector3.new(2.4, 0.2, 2.4)
	emitter(part, {
		Texture = FLARE,
		Color = ColorSequence.new(HEAL),
		Shape = Enum.ParticleEmitterShape.Box,
		EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(4, 7),
		Lifetime = NumberRange.new(0.4, 0.6),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-200, 200),
		Size = sequence(0, 0.6, 1, 0),
	}):Emit(10)
	Debris:AddItem(part, 1)
end

-- ======================================================================= Petrify end
-- The stone flaking off the target: rock chips and dust.
function LioraFx.StoneCrumble(root: BasePart, broken: boolean)
	local at = root.Position
	if broken then
		impact(at, 1.4)
	end
	for _ = 1, if broken then 10 else 7 do
		lob("Rock", STONE, true, at + Vector3.new(0, math.random() * 2 - 1, 0), Vector3.new(1, 0, 0), 180, NumberRange.new(2, 6), NumberRange.new(4, 8), 0.55, 0.7 + math.random() * 0.4)
	end
	for i = 1, 3 do
		poof(STONE_DUST, at + Vector3.new(math.random() - 0.5, (i - 2) * 1, math.random() - 0.5), 0.55, 0.9, Vector3.new(0, 0.8, 0))
	end
end

-- ======================================================================= Sanctuary
export type Bubble = { Update: (root: BasePart) -> (), Pop: (broken: boolean) -> () }

local BUBBLE_RADIUS = 3.3

-- A yellow bubble over the shielded player: a shimmering shell under a slowly turning honeycomb,
-- with a ring on the floor. It pops into being; Update follows the player; Pop bursts it.
function LioraFx.NewBubble(floorY: number): Bubble
	local scale = BUBBLE_RADIUS -- the templates have a 1-stud radius
	local shell = mesh("Bubble", SHIELD, 0.15, scale, Enum.Material.ForceField)
	local cells = mesh("BubbleCells", SHIELD, 0.55, scale)
	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
	local ring = mesh("Ring", SHIELD, 0.2)
	local carrier = holder(CFrame.identity)
	local l = light(carrier, SHIELD, 12, 1.2)
	local born = os.clock()
	local popped = false
	local last = Vector3.zero
	return {
		Update = function(root: BasePart)
			if popped then
				return
			end
			local age = os.clock() - born
			-- pops in past full size, then settles
			local grow = if age < 0.13 then 1.1 * (1 - (1 - age / 0.13) ^ 2) elseif age < 0.23 then 1.1 - 0.1 * (age - 0.13) / 0.1 else 1
			local breathe = 1 + 0.025 * math.sin(age * 4)
			local centre = root.Position + Vector3.new(0, 0.3, 0)
			last = centre
			carrier.CFrame = CFrame.new(centre)
			shell.Size = templates.Bubble.Size * scale * grow * breathe
			shell.CFrame = CFrame.new(centre)
			cells.Size = templates.BubbleCells.Size * scale * grow * breathe
			cells.CFrame = CFrame.new(centre) * CFrame.Angles(0, age * 0.6, 0) * CFrame.Angles(0.3, 0, 0)
			cells.Transparency = 0.55 + 0.15 * math.sin(age * 3)
			local r = BUBBLE_RADIUS * 0.85 * math.min(grow, 1)
			ring.Size = Vector3.new(unit.X * r, unit.Y * 0.5, unit.Z * r)
			ring.CFrame = CFrame.new(Vector3.new(centre.X, floorY + 0.07, centre.Z)) * CFrame.Angles(0, -age, 0)
		end,
		Pop = function(broken: boolean)
			if popped then
				return
			end
			popped = true
			local info = TweenInfo.new(if broken then 0.15 else 0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			for _, part in { shell, cells, ring } do
				TweenService:Create(part, info, { Size = part.Size * 1.18, Transparency = 1 }):Play()
				Debris:AddItem(part, 0.3)
			end
			TweenService:Create(l, info, { Brightness = 0 }):Play()
			Debris:AddItem(carrier, 0.3)
			local burst = holder(CFrame.new(last))
			burst.Size = Vector3.one * BUBBLE_RADIUS * 2
			emitter(burst, {
				Texture = FLARE,
				Color = ColorSequence.new(SHIELD),
				Shape = Enum.ParticleEmitterShape.Sphere,
				ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
				Speed = NumberRange.new(5, 9),
				Lifetime = NumberRange.new(0.25, 0.4),
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-200, 200),
				Drag = 3,
				Size = sequence(0, 0.7, 1, 0),
			}):Emit(if broken then 22 else 14)
			Debris:AddItem(burst, 1)
			if broken then
				flash(last, SHIELD, 14, 3, 0.25)
			end
		end,
	}
end

-- ======================================================================= Tumble
-- The pop of dust where the roll starts: a ring of cartoon dust clouds, more kicked up behind her,
-- pebbles and a dust ring on the floor.
function LioraFx.DustPop(position: Vector3, direction: Vector3, floorY: number)
	local dir = flat(direction)
	local ground = Vector3.new(position.X, floorY, position.Z)
	for i = 1, 8 do
		local a = (i / 8) * math.pi * 2
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		task.delay((i % 3) * 0.02, poof, DUST, ground + Vector3.new(0, 0.45, 0) + out * 0.9, 0.55, 0.85 + math.random() * 0.4, out * 1.8 - dir * 1.2 + Vector3.new(0, 0.7, 0))
	end
	for i = 1, 4 do
		task.delay(0.02 * i, poof, DUST, ground + Vector3.new(0, 0.6, 0) - dir * (0.6 + i * 0.5), 0.6, 1.3 - i * 0.15, -dir * 1.2 + Vector3.new(0, 1, 0))
	end
	for _ = 1, 6 do
		lob("Rock", DUST, true, ground + Vector3.new(0, 0.2, 0), -dir, 120, NumberRange.new(2, 5), NumberRange.new(3, 6), 0.45, 0.35 + math.random() * 0.2)
	end
	ringPulse(CFrame.new(ground + Vector3.new(0, 0.07, 0)), DUST, 0.5, 3, 0.27)
end

-- Dust streaks and small puffs following the roller for `duration`.
function LioraFx.RollTrail(root: BasePart, direction: Vector3, duration: number, floorY: number)
	local dir = flat(direction)
	local carrier = holder(CFrame.lookAt(root.Position, root.Position + dir))
	carrier.Size = Vector3.new(1.6, 1.4, 0.4)
	local streaks = emitter(carrier, {
		Texture = SPARK,
		Color = ColorSequence.new(WHITE, DUST),
		LightEmission = 0.4,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Back,
		Shape = Enum.ParticleEmitterShape.Box,
		Rate = 60,
		Speed = NumberRange.new(8, 12),
		Lifetime = NumberRange.new(0.1, 0.16),
		Size = sequence(0, 1, 1, 0),
		Transparency = sequence(0, 0.2, 1, 1),
	})
	local born = os.clock()
	local lastPuff = 0
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			connection:Disconnect()
			streaks.Enabled = false
			Debris:AddItem(carrier, 0.3)
			return
		end
		carrier.CFrame = CFrame.lookAt(root.Position, root.Position + dir)
		if age - lastPuff >= 0.05 then
			lastPuff = age
			poof(DUST, Vector3.new(root.Position.X, floorY + 0.35, root.Position.Z), 0.4, 0.55, -dir * 0.8 + Vector3.new(0, 0.4, 0))
		end
	end)
end

-- The speed boost after the roll: two mint wind swooshes circling the player for `duration`.
function LioraFx.HasteSwirl(root: BasePart, duration: number)
	local carrier = holder(CFrame.new(root.Position))
	local swirls = {}
	for k = 1, 2 do
		local t, a0, a1 = trail(carrier, Vector3.zero, Vector3.zero, ColorSequence.new(MINT:Lerp(WHITE, 0.4), MINT), 0.22, false)
		table.insert(swirls, { Trail = t, A0 = a0, A1 = a1, Height = if k == 1 then -1.4 else 0.2, Direction = if k == 1 then 1 else -1 })
	end
	local born = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			connection:Disconnect()
			for _, s in swirls do
				s.Trail.Enabled = false
			end
			Debris:AddItem(carrier, 0.3)
			return
		end
		carrier.CFrame = CFrame.new(root.Position)
		local fade = math.min(age / 0.1, 1, (duration - age) / 0.15)
		for _, s in swirls do
			local a = s.Direction * age * math.pi * 4
			local out = Vector3.new(math.cos(a), 0, math.sin(a))
			local radius = 1.5 * fade
			s.A0.Position = out * radius + Vector3.new(0, s.Height - 0.12, 0)
			s.A1.Position = out * radius + Vector3.new(0, s.Height + 0.12, 0)
		end
	end)
end

RunService.RenderStepped:Connect(updatePieces)

return LioraFx
