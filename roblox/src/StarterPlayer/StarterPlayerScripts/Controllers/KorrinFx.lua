-- Korrin's kit in the toon style approved in Blender (ArenaVFX/Korrin/korrin_kit.blend), rebuilt from the

-- same meshes (KorrinMeshes, exported by export_for_roblox.py; the smoke cloud, impact star, ring and

-- rock are borrowed from LioraMeshes). Fire is Neon in two layers (an orange body with a pale core

-- inside); flames, fists, stars, chain and rock carry an ink outline: the "<Name>Ink" hull, inside out

-- and single-sided, so only its rim shows. Each mesh is centred on its bounding box; its O offset puts

-- the model origin (a flame's base) back where it was modelled.

--

--   Ember Jab (LMB)          Swing(step): jabs snap a flaming fist out under a fire streak; the third

--                            step is an uppercut rising under a vertical fire smear. Impacts on hits.

--   Searing Haymaker (RMB)   NewCast("Haymaker"): his fist swells overhead in flame as he rises; Smash: a

--                            giant fist slams into the impact circle, flames bursting up round it.

--   Blaze Rush (SPACE)       NewCast("Rush"): flames gather at his feet through the brace; Rush: a smoke

--                            and flame push-off, flames licking up along the path, fire ribbons off him;

--                            ChargeHit when he slams into an enemy; Primed: his fist burns until the uppercut.

--   Kindling Guard (Q)       NewGuard: fire ring and circling flames; Block flares it; Lunge streaks to

--                            the attacker.

--   Cinder Chain (E)         NewCast("Chain") whirls the hook overhead; Spawn("Chain") pays out links

--                            behind the hook; Pull drags the target in through smoke and flame.

--   Eruption (R)             NewCast("Eruption"): fists raised, lava cracks spreading, the reach ring;

--                            Slam: shockwave, two rings of flame pillars, rock and smoke.

-- Scorch: Mark(model) burns over the target's head while Status_Scorched lasts; ScorchBurst when it is

-- used up. StunStars circle the head of anyone Korrin stuns.



local RunService = game:GetService("RunService")

local TweenService = game:GetService("TweenService")

local Debris = game:GetService("Debris")



local KORRIN_MESHES = require(script.Parent.KorrinMeshes)

local LIORA_MESHES = require(script.Parent.LioraMeshes)

local MeshLibrary = require(script.Parent.MeshLibrary)



local KorrinFx = {}

-- False when some meshes could not be loaded; EffectsController then uses the generic glow effects.

KorrinFx.Ready = false



local SPARK = "rbxassetid://110902944443310" -- streak

local FLARE = "rbxassetid://130671782879476" -- glint

local TRAIL = "rbxassetid://79626073838039"



local WHITE = Color3.new(1, 1, 1)

local INK = Color3.fromRGB(5, 5, 6)

local FIRE = Color3.fromRGB(255, 105, 20)

local FIRE_CORE = Color3.fromRGB(255, 220, 110)

local EMBER = Color3.fromRGB(255, 150, 40)

local HOT = Color3.fromRGB(255, 240, 200)

local SMOKE = Color3.fromRGB(58, 50, 48)

local SOOT = Color3.fromRGB(120, 100, 88)

local BASALT = Color3.fromRGB(62, 50, 46)

local IRON = Color3.fromRGB(95, 84, 80)

local GOLD = Color3.fromRGB(255, 205, 50)



local GRAVITY = 45 -- studs/s^2 for lobbed debris

local UP = Vector3.new(0, 1, 0)



-- Meshes borrowed from Liora's kit (already imported as LioraFx_*).

local BORROWED = { "Cloud", "CloudInk", "Impact", "Ring", "Rock", "RockInk" }



local folder: Instance? = nil

local templates: { [string]: MeshPart } = {}

local offsets: { [string]: { number } } = {}



function KorrinFx.Init(parent: Instance)

	folder = parent

	local own, ownReady = MeshLibrary.Load("KorrinFx_", KORRIN_MESHES)

	local shared = {}

	for _, name in BORROWED do

		shared[name] = LIORA_MESHES[name]

	end

	local borrowed, borrowedReady = MeshLibrary.Load("LioraFx_", shared)

	templates = own

	for name, part in borrowed do

		templates[name] = part

	end

	for name, data in KORRIN_MESHES do

		offsets[name] = data.O

	end

	for _, name in BORROWED do

		offsets[name] = LIORA_MESHES[name].O

	end

	KorrinFx.Ready = ownReady and borrowedReady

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

	assert(folder, "KorrinFx.Init must be called first")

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



-- A flame: an outlined orange Neon tongue, a little see-through, with a pale core inside it, low down.

-- The core's Scale attribute is the flame's; it is drawn at 0.55 of that.

local function flame(variant: number, scale: number): { MeshPart }

	local name = "Flame" .. variant

	local parts = toon(name, FIRE, scale, Enum.Material.Neon)

	parts[1].Transparency = 0.3

	local core = mesh(name, FIRE_CORE, 0, scale, Enum.Material.Neon)

	core:SetAttribute("Core", true)

	core.Size = templates[name].Size * scale * 0.55

	table.insert(parts, core)

	return parts

end



-- Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre. A flame's

-- core sits a little forward and low inside the body.

local function place(part: MeshPart, frame: CFrame, scale: number?)

	local o = offsets[part:GetAttribute("Mesh")]

	local s = scale or part:GetAttribute("Scale") or 1

	if part:GetAttribute("Core") then

		part.CFrame = frame * CFrame.new(o[1] * s * 0.55 * 0.6, o[2] * s * 0.55 + 0.02 * s, o[3] * s * 0.55)

		return

	end

	part.CFrame = frame * CFrame.new(o[1] * s, o[2] * s, o[3] * s)

end



local function resize(part: MeshPart, scale: number)

	local factor = if part:GetAttribute("Core") then 0.55 else 1

	part.Size = templates[part:GetAttribute("Mesh")].Size * scale * factor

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



-- Non-uniform: stretch is a per-axis multiplier on the scale (a flame shooting up).

local function placeStretched(parts: { MeshPart }, frame: CFrame, scale: number, stretch: Vector3)

	for _, p in parts do

		local factor = if p:GetAttribute("Core") then 0.55 else 1

		local name = p:GetAttribute("Mesh")

		p.Size = templates[name].Size * scale * factor * stretch

		local o = offsets[name]

		local s = scale * factor

		local lift = if p:GetAttribute("Core") then 0.02 * scale else 0

		local ox = if p:GetAttribute("Core") then 0.6 else 1

		p.CFrame = frame * CFrame.new(o[1] * s * stretch.X * ox, o[2] * s * stretch.Y + lift, o[3] * s * stretch.Z)

	end

end



local function destroyAll(parts: { Instance })

	for _, p in parts do

		p:Destroy()

	end

end



local function holder(cframe: CFrame): Part

	assert(folder, "KorrinFx.Init must be called first")

	local part = Instance.new("Part")

	part.Name = "KorrinFx"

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



local function side(direction: Vector3): Vector3

	return flat(direction):Cross(UP)

end



-- A planar direction within `degrees` of `forward`.

local function coneDirection(forward: Vector3, degrees: number): Vector3

	return CFrame.Angles(0, math.rad((math.random() * 2 - 1) * degrees), 0) * flat(forward)

end



local function cameraPosition(fallback: Vector3): Vector3

	local camera = workspace.CurrentCamera

	return if camera then camera.CFrame.Position else fallback + Vector3.new(0, 40, 25)

end



-- A frame at `position` whose X axis points along `curl` (where a flame's tip leans) and Y is up.

local function flameFrame(position: Vector3, curl: Vector3): CFrame

	local x = flat(curl)

	return CFrame.fromMatrix(position, x, UP)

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

	t.Brightness = 1.8

	t.FaceCamera = faceCamera

	t.Lifetime = lifetime

	t.MinLength = 0.05

	t.Color = color

	t.Transparency = sequence(0, 0, 0.6, 0.3, 1, 1)

	t.WidthScale = sequence(0, 1, 1, 0.2)

	t.Parent = parent

	return t, a0, a1

end



local FIRE_TRAIL = ColorSequence.new({ ColorSequenceKeypoint.new(0, HOT), ColorSequenceKeypoint.new(0.3, FIRE_CORE), ColorSequenceKeypoint.new(1, FIRE) })



-- ======================================================================= moving debris and puffs

type Flyer = { Parts: { MeshPart }, Position: Vector3, Velocity: Vector3, Gravity: number, Drag: number, Spin: Vector3, Born: number, Life: number, Scale: number }

local flyers: { Flyer } = {}



local function fling(parts: { MeshPart }, from: Vector3, velocity: Vector3, life: number, scale: number, gravity: number, drag: number?)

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



-- Flame tongues shooting up out of the floor with an overshoot, then guttering away.

type FlamePop = { Parts: { MeshPart }, Frame: CFrame, Born: number, Life: number, Size: number }

local flamePops: { FlamePop } = {}



local function flamePop(position: Vector3, curl: Vector3, life: number, size: number, variant: number?)

	local parts = flame(variant or math.random(0, 1), 0.01)

	table.insert(flamePops, { Parts = parts, Frame = flameFrame(position, curl), Born = os.clock(), Life = life, Size = size })

	placeAll(parts, flameFrame(position, curl), 0.01)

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

			placeAll(f.Parts, CFrame.new(f.Position) * CFrame.Angles(f.Spin.X * age, f.Spin.Y * age, f.Spin.Z * age), math.max(f.Scale * grow, 0.01))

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

	for i = #flamePops, 1, -1 do

		local f = flamePops[i]

		local t = (clock - f.Born) / f.Life

		if t >= 1 then

			destroyAll(f.Parts)

			table.remove(flamePops, i)

		else

			-- shoots up tall and thin, settles, then sinks and narrows away

			local width, height

			if t < 0.15 then

				local u = t / 0.15

				width, height = 0.5 + 0.4 * u, 0.2 + 1.05 * (1 - (1 - u) ^ 2)

			elseif t < 0.3 then

				local u = (t - 0.15) / 0.15

				width, height = 0.9 + 0.1 * u, 1.25 - 0.25 * u

			else

				local u = (t - 0.3) / 0.7

				width, height = 1 - 0.8 * u, 1 - u * u

			end

			local flicker = 1 + 0.08 * math.sin(clock * 40 + i)

			placeStretched(f.Parts, f.Frame, f.Size, Vector3.new(width * flicker, math.max(height, 0.01), width))

		end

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



-- Embers: glints thrown out of `at` (or shed while the returned emitter is enabled), rising.

local function embers(parent: Instance, rate: number, speed: number, size: number): ParticleEmitter

	return emitter(parent, {

		Texture = FLARE,

		Color = ColorSequence.new(FIRE_CORE, FIRE),

		Rate = rate,

		Lifetime = NumberRange.new(0.35, 0.6),

		Speed = NumberRange.new(speed * 0.4, speed),

		SpreadAngle = Vector2.new(180, 180),

		Acceleration = Vector3.new(0, 6, 0),

		Rotation = NumberRange.new(0, 360),

		RotSpeed = NumberRange.new(-200, 200),

		Drag = 2,

		Size = sequence(0, size, 1, 0),

	})

end



local function emberBurst(position: Vector3, count: number, speed: number, size: number)

	local part = holder(CFrame.new(position))

	embers(part, 0, speed, size):Emit(count)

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



local function lobRock(from: Vector3, around: Vector3, degrees: number, life: number, scale: number)

	local horizontal = coneDirection(around, degrees) * (5 + math.random() * 5)

	local v = horizontal + Vector3.new(0, 6 + math.random() * 5, 0)

	fling(toon("Rock", BASALT, scale), from, v, life, scale, GRAVITY, 0.5)

end



-- The punch impact: the impact frame, streaks thrown on through, embers, a flash of light.

local function hitSpark(position: Vector3, direction: Vector3, size: number, lift: number?)

	impact(position, 2 * size)

	local aim = (flat(direction) + UP * (lift or 0)).Unit

	spikes(CFrame.lookAt(position, position + aim), FIRE, math.round(8 * size), 35, NumberRange.new(18, 32), 1.2 * size)

	emberBurst(position, math.round(10 * size), 14, 0.5 * size)

	flash(position, EMBER, 14 * size, 3, 0.25)

end



-- A smear: a trail between two attachments swept along `path(t)` (a world CFrame whose X axis spans

-- the smear's width) over `duration`. Paths are built from the caster's live position, so the smear

-- moves with the swing.

local function smear(duration: number, width: number, lifetime: number, path: (number) -> CFrame, color: ColorSequence?)

	local carrier = holder(path(0))

	local _, a0, a1 = trail(carrier, Vector3.new(-width / 2, 0, 0), Vector3.new(width / 2, 0, 0), color or FIRE_TRAIL, lifetime, false)

	animate(duration, function(t)

		carrier.CFrame = path(t)

	end, function()

		a0.Position = Vector3.zero

		a1.Position = Vector3.zero

		Debris:AddItem(carrier, lifetime + 0.1)

	end)

end



-- Root-relative frames ignore the root's own tilt: a level frame at the root facing `direction`.

local function levelFrame(root: BasePart, direction: Vector3): CFrame

	return CFrame.lookAt(root.Position, root.Position + flat(direction))

end



-- ======================================================================= Ember Jab (LMB)

local primed: { [BasePart]: () -> () } = {}



-- Stops a Blaze Rush's burning fist (the primed uppercut was used, or ran out).

local function clearPrimed(root: BasePart)

	local stop = primed[root]

	if stop then

		primed[root] = nil

		stop()

	end

end



local function jab(root: BasePart, direction: Vector3, range: number, hand: number)

	local frame = levelFrame(root, direction)

	local fist = toon("Fist", FIRE, 0.5, Enum.Material.Neon)

	local from = Vector3.new(hand * 0.7, 0.4, -0.8)

	local to = Vector3.new(hand * 0.25, 0.4, -(range - 1.2))

	local carrier = holder(frame * CFrame.new(from))

	local _, a0, a1 = trail(carrier, Vector3.new(0, -0.45, 0), Vector3.new(0, 0.45, 0), FIRE_TRAIL, 0.12, true)

	animate(0.16, function(t)

		local u = math.min(t / 0.6, 1)

		local reach = 1 - (1 - u) ^ 3

		local local_ = from:Lerp(to, reach)

		local scale = if t < 0.6 then 0.5 + 0.7 * u else 1.2 * (1 - (t - 0.6) / 0.4)

		local f = levelFrame(root, direction) * CFrame.new(local_)

		placeAll(fist, f, math.max(scale, 0.01))

		carrier.CFrame = f

	end, function()

		destroyAll(fist)

		a0.Position, a1.Position = Vector3.zero, Vector3.zero

		Debris:AddItem(carrier, 0.2)

	end)

	spikes(frame * CFrame.new(hand * 0.5, 0.4, -1), FIRE_CORE, 4, 6, NumberRange.new(30, 40), 0.9)

end



local function uppercut(root: BasePart, direction: Vector3, range: number)

	local fist = toon("Fist", FIRE, 0.6, Enum.Material.Neon)

	local reach = math.max(range - 2, 2)

	-- the fist rises along an arc in front of him, from low at his side to high in front

	local function arc(t: number): CFrame

		local a = math.rad(-60 + 145 * t)

		return CFrame.new(0, 0.6 + math.sin(a) * 2.6, -0.4 - math.cos(a) * reach * 0.8) * CFrame.Angles(a * 0.8, 0, 0)

	end

	smear(0.16, 1.6, 0.16, function(t)

		return levelFrame(root, direction) * arc(t)

	end)

	animate(0.22, function(t)

		local u = math.min(t / 0.7, 1)

		local scale = if t < 0.7 then 0.6 + 0.8 * u else 1.4 * (1 - (t - 0.7) / 0.3)

		placeAll(fist, levelFrame(root, direction) * arc(1 - (1 - u) ^ 2), math.max(scale, 0.01))

	end, function()

		destroyAll(fist)

	end)

	local top = levelFrame(root, direction) * arc(1)

	emberBurst(top.Position, 14, 16, 0.6)

end



-- One Ember Jab swing (step 1 and 2 are jabs from alternating fists, 3 the uppercut), with an impact

-- on each enemy struck.

function KorrinFx.Swing(root: BasePart, direction: Vector3, range: number, step: number, hits: { BasePart })

	if step == 3 then

		clearPrimed(root)

		uppercut(root, direction, range)

	else

		jab(root, direction, range, if step == 2 then -1 else 1)

	end

	for _, target in hits do

		local position = target.Position + Vector3.new(0, if step == 3 then 0.8 else 0.4, 0) - flat(target.Position - root.Position) * 0.6

		if step == 3 then

			task.delay(0.1, hitSpark, position, target.Position - root.Position, 1.25, 1.2)

		else

			task.delay(0.08, hitSpark, position, target.Position - root.Position, 0.8)

		end

	end

end



-- ======================================================================= Searing Haymaker (RMB)

-- He comes down: a giant burning fist slams into the centre of the impact circle, an impact frame, a fire

-- shockwave to its edge, a ring of flames bursting up inside it, smoke and rocks thrown out.

function KorrinFx.Smash(position: Vector3, radius: number, floorY: number)

	local floor = Vector3.new(position.X, floorY, position.Z)

	local fist = toon("Fist", FIRE, 0.01, Enum.Material.Neon)

	local down = CFrame.lookAt(floor, floor - UP, Vector3.new(0, 0, -1))

	animate(0.2, function(t)

		local u = math.min(t / 0.3, 1)

		local scale = if t < 0.3 then 1.2 + 1.2 * u else 2.4 * (1 - (t - 0.3) / 0.7) + 0.01

		placeAll(fist, down * CFrame.new(0, 0, -(4 * (1 - u) + 0.6)), scale)

	end, function()

		destroyAll(fist)

	end)

	task.delay(0.06, function()

		impact(floor + Vector3.new(0, 1.2, 0), 3.6)

		ringPulse(CFrame.new(floor + Vector3.new(0, 0.1, 0)), FIRE, 0.5, radius + 0.5, 0.3)

		ringPulse(CFrame.new(floor + Vector3.new(0, 0.08, 0)), SOOT, 0.5, radius * 0.8, 0.4)

		flash(floor + Vector3.new(0, 2, 0), FIRE, 24, 4, 0.4)

		spikes(CFrame.lookAt(floor + Vector3.new(0, 0.5, 0), floor + Vector3.new(0, 10, 0)), FIRE, 14, 80, NumberRange.new(18, 30), 1.2)

		for i = 1, 8 do

			local a = i / 8 * math.pi * 2 + (math.random() - 0.5) * 0.3

			local out = Vector3.new(math.cos(a), 0, math.sin(a))

			flamePop(floor + out * radius * 0.6, out, 0.35 + math.random() * 0.1, 1.2 + math.random() * 0.4)

			poof(SMOKE, floor + out * radius * 0.85 + Vector3.new(0, 0.5, 0), 0.5, 0.8 + math.random() * 0.3, out * 1.5 + Vector3.new(0, 1, 0))

		end

		for _ = 1, 6 do

			lobRock(floor + Vector3.new(0, 0.4, 0), Vector3.new(math.random() - 0.5, 0, math.random() - 0.5), 180, 0.5 + math.random() * 0.2, 0.6 + math.random() * 0.4)

		end

	end)

end



-- ======================================================================= casts (wind-ups)

-- Preview: Eruption's reach ring, a cast preview EffectsController hides from enemies.
export type Cast = { Parts: { Instance }, Update: (number, BasePart, Vector3) -> (), Preview: { Instance }? }



-- Haymaker: as he rises, his fist swells overhead in flame with embers drawn into it (the impact circle

-- following the cursor shows where it will land).

local function haymakerCast(): Cast

	local fist = toon("Fist", FIRE, 0.3, Enum.Material.Neon)

	local licks = { flame(0, 0.3), flame(1, 0.3) }

	local carrier = holder(CFrame.new())

	local gather = emitter(carrier, {

		Texture = FLARE,

		Color = ColorSequence.new(FIRE_CORE, FIRE),

		Shape = Enum.ParticleEmitterShape.Sphere,

		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,

		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,

		Rate = 60,

		Lifetime = NumberRange.new(0.15, 0.2),

		Speed = NumberRange.new(8, 12),

		Size = sequence(0, 0.2, 1, 0.45),

	})

	carrier.Size = Vector3.one * 4

	local glow = light(carrier, EMBER, 12, 0)

	local parts: { Instance } = { carrier }

	for _, p in fist do

		table.insert(parts, p)

	end

	for _, lick in licks do

		for _, p in lick do

			table.insert(parts, p)

		end

	end

	return {

		Parts = parts,

		Update = function(progress: number, root: BasePart, facing: Vector3)

			local frame = levelFrame(root, facing)

			local scale = 0.5 + 0.9 * progress

			-- fist raised over his head, knuckles down, ready to slam

			local at = frame * CFrame.new(0.3, 2.4 + 0.6 * progress, -0.3) * CFrame.Angles(math.rad(-90), 0, 0)

			placeAll(fist, at, scale)

			for i, lick in licks do

				local flicker = 1 + 0.15 * math.sin(os.clock() * 30 + i * 2)

				placeAll(lick, frame * CFrame.new(0.3 + (i - 1.5) * 0.5 * scale, 2.6 + 0.6 * progress + 0.3 * scale, -0.3), scale * 0.55 * flicker)

			end

			carrier.CFrame = at

			glow.Brightness = 3 * progress

			gather.Enabled = progress < 0.8

		end,

	}

end



-- Cinder Chain: the hook whirls on a short chain over his head.

local function chainCast(): Cast

	local hook = toon("Hook", IRON, 1)

	local links = { toon("Link", IRON, 1), toon("Link", IRON, 1), toon("Link", IRON, 1) }

	local carrier = holder(CFrame.new())

	local _, a0, a1 = trail(carrier, Vector3.new(0, 0, -0.3), Vector3.new(0, 0, 0.3), ColorSequence.new(FIRE_CORE, EMBER), 0.15, false)

	local parts: { Instance } = { carrier }

	for _, p in hook do

		table.insert(parts, p)

	end

	for _, link in links do

		for _, p in link do

			table.insert(parts, p)

		end

	end

	local born = os.clock()

	return {

		Parts = parts,

		Update = function(progress: number, root: BasePart, facing: Vector3)

			local centre = root.Position + Vector3.new(0, 3.2, 0)

			local a = (os.clock() - born) * 16 * (0.6 + progress)

			local radial = Vector3.new(math.cos(a), 0, math.sin(a))

			local tangent = radial:Cross(UP)

			local tip = centre + radial * 1.5

			placeAll(hook, CFrame.lookAt(tip, tip - tangent), 1)

			for i, link in links do

				local p = centre + radial * (0.3 + (i - 1) * 0.38)

				placeAll(link, CFrame.lookAt(p, p + radial) * CFrame.Angles(0, 0, if i % 2 == 0 then math.pi / 2 else 0), 0.9)

			end

			carrier.CFrame = CFrame.lookAt(tip, tip - tangent)

			if progress >= 1 then

				a0.Position, a1.Position = Vector3.zero, Vector3.zero

			end

		end,

	}

end



-- Eruption: both fists rise burning over his head, lava cracks spread out round his feet, and a ring

-- marks the reach.

local function eruptionCast(radius: number, floorY: number): Cast

	local fists = { toon("Fist", FIRE, 0.3, Enum.Material.Neon), toon("Fist", FIRE, 0.3, Enum.Material.Neon) }

	local licks = { flame(0, 0.3), flame(1, 0.3) }

	local cracks: { Part } = {}

	local angles: { number } = {}

	for i = 1, 9 do

		local crack = holder(CFrame.new())

		crack.Transparency = 0

		crack.Material = Enum.Material.Neon

		crack.Color = FIRE

		table.insert(cracks, crack)

		table.insert(angles, i / 9 * math.pi * 2 + (math.random() - 0.5) * 0.4)

	end

	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)

	local reach = mesh("Ring", FIRE, 0.4)

	reach.Size = Vector3.new(unit.X * radius, unit.Y * 0.4, unit.Z * radius)

	local carrier = holder(CFrame.new())

	carrier.Size = Vector3.new(8, 0.2, 8)

	emitter(carrier, {

		Texture = FLARE,

		Color = ColorSequence.new(FIRE_CORE, FIRE),

		Shape = Enum.ParticleEmitterShape.Box,

		EmissionDirection = Enum.NormalId.Top,

		Rate = 60,

		Lifetime = NumberRange.new(0.3, 0.5),

		Speed = NumberRange.new(6, 12),

		Size = sequence(0, 0.35, 1, 0),

	})

	local glow = light(carrier, FIRE, 16, 0)

	local parts: { Instance } = { carrier, reach }
	local preview: { Instance } = { reach }

	for _, crack in cracks do

		table.insert(parts, crack)

	end

	for _, group in { fists[1], fists[2], licks[1], licks[2] } do

		for _, p in group do

			table.insert(parts, p)

		end

	end

	return {

		Parts = parts,

		Preview = preview,

		Update = function(progress: number, root: BasePart, facing: Vector3)

			local frame = levelFrame(root, facing)

			local floor = Vector3.new(root.Position.X, floorY, root.Position.Z)

			local scale = 0.4 + 0.8 * progress

			for i, fist in fists do

				local s = if i == 1 then -1 else 1

				local at = frame * CFrame.new(s * 0.8, 1.5 + 2.3 * progress, -0.2) * CFrame.Angles(math.rad(90), 0, 0)

				placeAll(fist, at, scale)

				local flicker = 1 + 0.15 * math.sin(os.clock() * 30 + i * 2)

				placeAll(licks[i], frame * CFrame.new(s * 0.8, 1.9 + 2.3 * progress, -0.2), scale * 0.7 * flicker)

			end

			for i, crack in cracks do

				local length = 0.5 + 2.6 * progress

				local d = Vector3.new(math.cos(angles[i]), 0, math.sin(angles[i]))

				local mid = floor + d * (0.8 + length / 2) + Vector3.new(0, 0.06, 0)

				crack.Size = Vector3.new(0.22, 0.05, length)

				crack.CFrame = CFrame.lookAt(mid, mid + d)

			end

			reach.CFrame = CFrame.new(floor + Vector3.new(0, 0.08, 0))

			reach.Transparency = 0.25 + 0.25 * math.sin(os.clock() * 12)

			carrier.CFrame = CFrame.new(floor + Vector3.new(0, 0.2, 0))

			glow.Brightness = 4 * progress

		end,

	}

end



-- Blaze Rush's brace: embers rise round his feet and flames lick up behind him (opposite where he aims),

-- growing as the brace builds.

local function rushCast(floorY: number): Cast

	local carrier = holder(CFrame.new())

	carrier.Size = Vector3.new(3, 0.2, 3)

	local rising = emitter(carrier, {

		Texture = FLARE,

		Color = ColorSequence.new(FIRE_CORE, FIRE),

		Shape = Enum.ParticleEmitterShape.Box,

		EmissionDirection = Enum.NormalId.Top,

		Rate = 50,

		Lifetime = NumberRange.new(0.25, 0.4),

		Speed = NumberRange.new(4, 9),

		Size = sequence(0, 0.35, 1, 0),

	})

	local glow = light(carrier, EMBER, 12, 2)

	local lastFlame = 0

	return {

		Parts = { carrier },

		Update = function(progress: number, root: BasePart, facing: Vector3)

			local dir = flat(facing)

			local base = Vector3.new(root.Position.X, floorY, root.Position.Z)

			carrier.CFrame = CFrame.new(base + Vector3.new(0, 0.2, 0))

			glow.Brightness = 2 + 3 * progress

			rising.Enabled = progress < 1

			local now = os.clock()

			if now - lastFlame >= 0.08 and progress < 1 then

				lastFlame = now

				local p = base - dir * (0.5 + math.random() * 0.5) + side(dir) * (math.random() - 0.5) * 1.6

				flamePop(p, -dir, 0.3, 0.5 + 0.7 * progress)

			end

		end,

	}

end



function KorrinFx.NewCast(kind: string, radius: number?, floorY: number?): Cast

	if kind == "Rush" then

		return rushCast(floorY or 0)

	elseif kind == "Haymaker" then

		return haymakerCast()

	elseif kind == "Chain" then

		return chainCast()

	elseif kind == "Eruption" then

		return eruptionCast(radius or 7, floorY or 0)

	end

	error(`Unknown KorrinFx cast {kind}`)

end



-- ======================================================================= Blaze Rush (SPACE)

-- The charge itself: a smoke and flame push-off, flames licking up behind him along the path, fire

-- ribbons and lines streaming off his body.

local function charge(root: BasePart, base: Vector3, dir: Vector3, duration: number, floorY: number)

	for i = 1, 7 do

		local a = i / 7 * math.pi * 2

		local out = Vector3.new(math.cos(a), 0, math.sin(a))

		poof(SMOKE, base + out * 0.9 + Vector3.new(0, 0.5, 0), 0.5, 0.8 + math.random() * 0.35, out * 1.6 - dir * 1.2 + Vector3.new(0, 0.8, 0))

	end

	for i = -1, 1 do

		flamePop(base - dir * 0.4 + side(dir) * i * 0.8, -dir, 0.35, 1.3, (i + 1) % 2)

	end

	spikes(CFrame.lookAt(base + Vector3.new(0, 1, 0), base + Vector3.new(0, 1, 0) - dir), FIRE, 10, 30, NumberRange.new(18, 30), 1.2)

	ringPulse(CFrame.new(base + Vector3.new(0, 0.06, 0)), FIRE, 0.5, 3, 0.3)

	local attachments: { Instance } = {}

	for _, h in { -1.6, 0.2 } do

		local _, a0, a1 = trail(root, Vector3.new(0, h - 0.35, 0), Vector3.new(0, h + 0.35, 0), FIRE_TRAIL, 0.2, true)

		table.insert(attachments, a0)

		table.insert(attachments, a1)

	end

	local lines = emitter(root, {

		Texture = SPARK,

		Color = ColorSequence.new(FIRE_CORE, FIRE),

		Orientation = Enum.ParticleOrientation.VelocityParallel,

		EmissionDirection = Enum.NormalId.Back,

		SpreadAngle = Vector2.new(15, 15),

		Rate = 70,

		Speed = NumberRange.new(8, 14),

		Lifetime = NumberRange.new(0.1, 0.18),

		Size = sequence(0, 1, 1, 0),

	})

	local lastFlame = 0

	animate(duration, function()

		local now = os.clock()

		if now - lastFlame >= 0.035 and root.Parent then

			lastFlame = now

			local at = Vector3.new(root.Position.X, floorY, root.Position.Z) + side(dir) * (math.random() - 0.5) * 1.2

			flamePop(at, -dir, 0.4, 0.9 + math.random() * 0.3)

		end

	end, function()

		lines.Enabled = false

		Debris:AddItem(lines, 0.3)

		task.delay(0.25, destroyAll, attachments)

	end)

end



-- The charge slams into an enemy: an impact frame, streaks and embers thrown on through, a shock ring.

function KorrinFx.ChargeHit(target: BasePart, direction: Vector3)

	local dir = flat(direction)

	local at = target.Position + Vector3.new(0, 0.4, 0) - dir * 0.6

	hitSpark(at, dir, 1.3)

	ringPulse(CFrame.lookAt(at, at + dir) * CFrame.Angles(math.rad(-90), 0, 0) * CFrame.Angles(math.rad(35), 0, 0), FIRE, 0.4, 2.6, 0.22)

end



-- The charge, after the dash's (short) startup.

function KorrinFx.Rush(root: BasePart, from: Vector3, to: Vector3, startup: number, duration: number, floorY: number)

	task.delay(startup, function()

		if root.Parent then

			charge(root, Vector3.new(from.X, floorY, from.Z), flat(to - from), duration, floorY)

		end

	end)

end



-- The next Ember Jab skips to the uppercut: his fist burns until then (or `duration` runs out).

function KorrinFx.Primed(root: BasePart, direction: Vector3, duration: number)

	clearPrimed(root)

	local parts = flame(1, 0.55)

	local stopped = false

	local function stop()

		if stopped then

			return

		end

		stopped = true

		destroyAll(parts)

	end

	primed[root] = stop

	animate(duration, function()

		if stopped or not root.Parent then

			return

		end

		local facing = flat(root.CFrame.LookVector)

		local flicker = 0.55 * (1 + 0.15 * math.sin(os.clock() * 28))

		placeAll(parts, flameFrame(root.Position + facing * 1.1 + side(facing) * 0.7 + Vector3.new(0, 0.1, 0), -facing), flicker)

	end, function()

		if primed[root] == stop then

			primed[root] = nil

		end

		stop()

	end)

end



-- ======================================================================= Kindling Guard (Q)

export type Guard = { Stop: () -> (), Flare: () -> () }



function KorrinFx.NewGuard(root: BasePart, duration: number, floorY: number): Guard

	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)

	local ring = mesh("Ring", FIRE, 0)

	local flames = {}

	for i = 1, 6 do

		flames[i] = flame(i % 2, 0.01)

	end

	local carrier = holder(CFrame.new())

	carrier.Size = Vector3.new(3.6, 0.2, 3.6)

	local rising = emitter(carrier, {

		Texture = FLARE,

		Color = ColorSequence.new(FIRE_CORE, FIRE),

		Shape = Enum.ParticleEmitterShape.Box,

		EmissionDirection = Enum.NormalId.Top,

		Rate = 25,

		Lifetime = NumberRange.new(0.4, 0.7),

		Speed = NumberRange.new(3, 6),

		Size = sequence(0, 0.3, 1, 0),

	})

	local glow = light(carrier, EMBER, 12, 2)

	local born = os.clock()

	local flaredAt = -1

	local stopped = false

	local connection

	local function stop()

		if stopped then

			return

		end

		stopped = true

		connection:Disconnect()

		rising.Enabled = false

		glow.Enabled = false

		Debris:AddItem(carrier, 0.8)

		local frozen = os.clock()

		animate(0.15, function(t)

			local floor = Vector3.new(root.Position.X, floorY, root.Position.Z)

			ring.Size = Vector3.new(unit.X * 2.3 * (1 - t) + 0.01, unit.Y * 0.6, unit.Z * 2.3 * (1 - t) + 0.01)

			ring.CFrame = CFrame.new(floor + Vector3.new(0, 0.06, 0))

			for i, f in flames do

				local a = (frozen - born) * 7 + i / 6 * math.pi * 2

				local p = floor + Vector3.new(math.cos(a), 0, math.sin(a)) * 1.9

				placeAll(f, flameFrame(p, Vector3.new(-math.sin(a), 0, math.cos(a))), math.max(0.9 * (1 - t), 0.01))

			end

		end, function()

			ring:Destroy()

			for _, f in flames do

				destroyAll(f)

			end

		end)

	end

	connection = RunService.RenderStepped:Connect(function()

		local age = os.clock() - born

		if not root.Parent or age > duration + 0.3 then

			stop()

			return

		end

		local floor = Vector3.new(root.Position.X, floorY, root.Position.Z)

		local grow = math.min(age / 0.1, 1)

		local flare = if flaredAt >= 0 then math.max(1 - (os.clock() - flaredAt) / 0.2, 0) else 0

		local r = 2.3 * grow + 0.7 * flare

		ring.Size = Vector3.new(unit.X * r + 0.01, unit.Y * 0.6, unit.Z * r + 0.01)

		ring.CFrame = CFrame.new(floor + Vector3.new(0, 0.06, 0))

		for i, f in flames do

			local a = age * 7 + i / 6 * math.pi * 2

			local p = floor + Vector3.new(math.cos(a), 0, math.sin(a)) * 1.9

			local flicker = 1 + 0.12 * math.sin(age * 30 + i)

			placeStretched(f, flameFrame(p, Vector3.new(-math.sin(a), 0, math.cos(a))), 0.9 * grow * flicker + 0.01, Vector3.new(1, 1.3 + flare, 1))

		end

		carrier.CFrame = CFrame.new(floor + Vector3.new(0, 0.2, 0))

	end)

	return {

		Stop = stop,

		Flare = function()

			flaredAt = os.clock()

		end,

	}

end



-- A hit landed on the guard: it flares where it struck.

function KorrinFx.Block(root: BasePart, toward: Vector3)

	local dir = flat(toward)

	local at = root.Position + dir * 1.7 + Vector3.new(0, 0.4, 0)

	impact(at, 2.6)

	spikes(CFrame.lookAt(at, at + dir), FIRE, 10, 35, NumberRange.new(16, 28), 1.1)

	ringPulse(CFrame.lookAt(at, at + dir) * CFrame.Angles(math.rad(-90), 0, 0) * CFrame.Angles(math.rad(35), 0, 0), FIRE, 0.3, 2.4, 0.22)

	flash(at, EMBER, 16, 3, 0.25)

end



-- The counter: he streaks to the attacker in fire and punches.

function KorrinFx.Lunge(from: Vector3, to: Vector3, floorY: number)

	local dir = flat(to - from)

	local length = Vector3.new(to.X - from.X, 0, to.Z - from.Z).Magnitude

	local steps = math.max(math.floor(length / 1.2), 2)

	for i = 0, steps do

		local p = Vector3.new(from.X, floorY, from.Z) + dir * (length * i / steps) + side(dir) * (math.random() - 0.5)

		task.delay(i * 0.012, flamePop, p, -dir, 0.35, 0.8)

	end

	local mid = (from + to) / 2

	local streak = holder(CFrame.lookAt(mid, mid + dir))

	emitter(streak, {

		Texture = SPARK,

		Color = ColorSequence.new(FIRE_CORE, FIRE),

		Orientation = Enum.ParticleOrientation.VelocityParallel,

		Shape = Enum.ParticleEmitterShape.Box,

		EmissionDirection = Enum.NormalId.Front,

		Speed = NumberRange.new(6, 10),

		Lifetime = NumberRange.new(0.12, 0.2),

		Size = sequence(0, 1.1, 1, 0),

	}):Emit(16)

	streak.Size = Vector3.new(1.5, 2.5, length)

	Debris:AddItem(streak, 0.5)

	local look = CFrame.lookAt(to, to + dir)

	smear(0.12, 1.5, 0.18, function(t)

		local a = math.rad(-70 + 110 * t)

		local p = Vector3.new(math.sin(a) * 2.5, 0.4, -math.cos(a) * 2.5)

		return look * CFrame.fromMatrix(p, Vector3.new(math.sin(a), 0, -math.cos(a)), UP)

	end)

	hitSpark(to + dir * 2.4 + Vector3.new(0, 0.4, 0), dir, 1.3)

end



-- ======================================================================= Cinder Chain (E)

export type Handle = {

	Part: Part, -- the hook's carrier: trail, embers and light

	Hook: { MeshPart },

	Links: { { MeshPart } },

	Owner: BasePart?,

	Born: number,

	Finished: boolean,

}



local SPACING = 0.42



-- Lays links from `from` to `to`, adding or removing links to fit.

local function layChain(links: { { MeshPart } }, from: Vector3, to: Vector3)

	local offset = to - from

	local count = math.max(math.floor(offset.Magnitude / SPACING), 0)

	while #links < count do

		table.insert(links, toon("Link", IRON, 1))

	end

	while #links > count do

		destroyAll(table.remove(links) :: { MeshPart })

	end

	if count == 0 then

		return

	end

	local dir = offset.Unit

	for i, link in links do

		local p = from + dir * ((i - 0.5) * SPACING)

		placeAll(link, CFrame.lookAt(p, p + dir) * CFrame.Angles(0, 0, if i % 2 == 0 then math.pi / 2 else 0))

	end

end



function KorrinFx.Spawn(origin: Vector3, direction: Vector3, owner: BasePart?): Handle

	local dir = flat(direction)

	local carrier = holder(CFrame.lookAt(origin, origin + dir))

	local handle: Handle = {

		Part = carrier,

		Hook = toon("Hook", IRON, 1.2),

		Links = {},

		Owner = owner,

		Born = os.clock(),

		Finished = false,

	}

	light(carrier, EMBER, 10, 2)

	embers(carrier, 60, 4, 0.35)

	trail(carrier, Vector3.new(0, -0.3, 0.3), Vector3.new(0, 0.3, 0.3), ColorSequence.new(FIRE_CORE, FIRE), 0.12, true)

	KorrinFx.Move(handle, origin, dir)

	return handle

end



function KorrinFx.Move(handle: Handle, position: Vector3, direction: Vector3)

	if handle.Finished then

		return

	end

	local dir = flat(direction)

	local frame = CFrame.lookAt(position, position + dir)

	handle.Part.CFrame = frame

	placeAll(handle.Hook, frame, 1.2)

	local owner = handle.Owner

	if owner and owner.Parent then

		local from = Vector3.new(owner.Position.X, position.Y, owner.Position.Z) + dir * 0.8

		layChain(handle.Links, from, position - dir * 0.5)

	end

end



local function dropChain(handle: Handle)

	handle.Finished = true

	for _, link in handle.Links do

		destroyAll(link)

	end

	handle.Links = {}

	destroyAll(handle.Hook)

	for _, e in handle.Part:GetChildren() do

		if e:IsA("ParticleEmitter") then

			e.Enabled = false

		end

	end

	Debris:AddItem(handle.Part, 0.6)

end



-- Ends a throw. A hit is followed by the pull (Pull); a miss or a wall just drops the chain.

function KorrinFx.Finish(handle: Handle, position: Vector3, direction: Vector3, reason: string)

	if handle.Finished then

		return

	end

	local dir = flat(direction)

	if reason == "Hit" then

		hitSpark(position, dir, 1)

	elseif reason == "Wall" then

		spikes(CFrame.lookAt(position, position - dir), FIRE_CORE, 6, 40, NumberRange.new(10, 18), 0.8)

	end

	dropChain(handle)

end



-- The chain holds from Korrin to the hooked enemy while they are dragged in, through a scrape of

-- smoke and small flames.

function KorrinFx.Pull(casterRoot: BasePart, targetRoot: BasePart, duration: number, floorY: number)

	local links: { { MeshPart } } = {}

	local hook = toon("Hook", IRON, 1.2)

	local lastPuff = 0

	animate(duration + 0.05, function()

		if not casterRoot.Parent or not targetRoot.Parent then

			return

		end

		local dir = flat(targetRoot.Position - casterRoot.Position)

		local height = casterRoot.Position.Y

		local from = Vector3.new(casterRoot.Position.X, height, casterRoot.Position.Z) + dir * 0.8

		local to = Vector3.new(targetRoot.Position.X, height, targetRoot.Position.Z) - dir * 0.9

		layChain(links, from, to)

		placeAll(hook, CFrame.lookAt(to, to + dir), 1.2)

		local now = os.clock()

		if now - lastPuff >= 0.05 then

			lastPuff = now

			local feet = Vector3.new(targetRoot.Position.X, floorY, targetRoot.Position.Z)

			poof(SMOKE, feet + dir * 0.6 + Vector3.new((math.random() - 0.5), 0.4, (math.random() - 0.5)), 0.4, 0.55 + math.random() * 0.2, dir * 1 + Vector3.new(0, 0.6, 0))

			flamePop(feet + dir * 0.5 + side(dir) * (math.random() - 0.5) * 1.2, dir, 0.3, 0.6)

		end

	end, function()

		for _, link in links do

			destroyAll(link)

		end

		destroyAll(hook)

		if targetRoot.Parent then

			ringPulse(CFrame.new(Vector3.new(targetRoot.Position.X, floorY + 0.06, targetRoot.Position.Z)), SOOT, 0.5, 2.8, 0.3)

		end

	end)

end



-- ======================================================================= Eruption (R)

function KorrinFx.Slam(position: Vector3, radius: number, floorY: number)

	local floor = Vector3.new(position.X, floorY, position.Z)

	impact(floor + Vector3.new(0, 1.5, 0), 4.5)

	ringPulse(CFrame.new(floor + Vector3.new(0, 0.1, 0)), FIRE, 0.6, radius + 1.5, 0.35)

	ringPulse(CFrame.new(floor + Vector3.new(0, 0.08, 0)), SOOT, 0.6, radius, 0.45)

	flash(floor + Vector3.new(0, 2, 0), FIRE, 30, 5, 0.5)

	for _, ring in { { radius * 0.37, 7, 0, 2.2 }, { radius * 0.75, 11, 0.06, 1.7 } } do

		local r, count, delay, height = ring[1], ring[2], ring[3], ring[4]

		for i = 1, count do

			local a = i / count * math.pi * 2 + (math.random() - 0.5) * 0.3 + r

			local at = floor + Vector3.new(math.cos(a), 0, math.sin(a)) * r

			task.delay(delay + math.random() * 0.04, flamePop, at, Vector3.new(-math.sin(a), 0, math.cos(a)), 0.4 + math.random() * 0.12, height * (0.85 + math.random() * 0.3))

		end

	end

	spikes(CFrame.lookAt(floor + Vector3.new(0, 0.5, 0), floor + Vector3.new(0, 10, 0)), FIRE, 16, 70, NumberRange.new(20, 34), 1.3)

	for _ = 1, 12 do

		lobRock(floor + Vector3.new(0, 0.4, 0), Vector3.new(math.random() - 0.5, 0, math.random() - 0.5), 180, 0.55 + math.random() * 0.2, 0.8 + math.random() * 0.5)

	end

	for i = 1, 10 do

		local a = i / 10 * math.pi * 2

		local out = Vector3.new(math.cos(a), 0, math.sin(a))

		task.delay(0.06, poof, SMOKE, floor + out * radius * 0.6 + Vector3.new(0, 0.6, 0), 0.65, 1 + math.random() * 0.4, out * 1.6 + Vector3.new(0, 1.4, 0))

	end

	-- the cracks keep glowing a moment, then cool

	for i = 1, 9 do

		local a = i / 9 * math.pi * 2 + (math.random() - 0.5) * 0.4

		local d = Vector3.new(math.cos(a), 0, math.sin(a))

		local length = 2.6 + math.random() * 1.4

		local mid = floor + d * (0.8 + length / 2) + Vector3.new(0, 0.06, 0)

		local crack = holder(CFrame.lookAt(mid, mid + d))

		crack.Transparency = 0

		crack.Material = Enum.Material.Neon

		crack.Color = FIRE

		crack.Size = Vector3.new(0.3, 0.05, length)

		TweenService:Create(crack, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Transparency = 1, Size = Vector3.new(0.05, 0.05, length) }):Play()

		Debris:AddItem(crack, 1)

	end

end



-- ======================================================================= Scorch and stuns

local marks: { [Model]: boolean } = {}



-- Scorch on `model`: a flame flickering over its head, an ember ring at its feet and embers rising

-- off it, for as long as its Status_Scorched attribute lasts.

function KorrinFx.Mark(model: Model, floorY: number)

	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?

	if not root or marks[model] then

		return

	end

	marks[model] = true

	local parts = flame(0, 0.01)

	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)

	local ring = mesh("Ring", EMBER, 0.1)

	local attachment = Instance.new("Attachment")

	attachment.Name = "ScorchEmbers"

	attachment.Parent = root

	local rising = embers(attachment, 12, 2, 0.35)

	rising.SpreadAngle = Vector2.new(40, 40)

	rising.EmissionDirection = Enum.NormalId.Top

	local born = os.clock()

	local ending: number? = nil

	local connection

	connection = RunService.RenderStepped:Connect(function()

		local now = os.clock()

		if not ending and (not root.Parent or model:GetAttribute("Status_Scorched") == nil) then

			ending = now

			rising.Enabled = false

			Debris:AddItem(attachment, 1)

		end

		local age = now - born

		local grow = if age < 0.1 then age / 0.1 * 1.15 elseif age < 0.16 then 1.15 - (age - 0.1) / 0.06 * 0.15 else 1

		if ending then

			grow = 1 - (now - ending) / 0.15

		end

		if grow <= 0 then

			connection:Disconnect()

			destroyAll(parts)

			ring:Destroy()

			marks[model] = nil

			return

		end

		local flicker = 1 + 0.1 * math.sin(age * 25) + 0.05 * math.sin(age * 41)

		placeStretched(parts, flameFrame(root.Position + Vector3.new(0, 3.1, 0), Vector3.new(1, 0, 0)), 0.75 * grow, Vector3.new(1, flicker, 1))

		local r = 1.4 * grow

		ring.Size = Vector3.new(unit.X * r + 0.01, unit.Y * 0.6, unit.Z * r + 0.01)

		ring.CFrame = CFrame.new(Vector3.new(root.Position.X, floorY + 0.07, root.Position.Z)) * CFrame.Angles(0, age * 2, 0)

	end)

end



-- Scorch used up: it bursts.

function KorrinFx.ScorchBurst(root: BasePart)

	local head = root.Position + Vector3.new(0, 2.6, 0)

	impact(head, 2.2)

	spikes(CFrame.lookAt(head, head + UP), FIRE, 12, 90, NumberRange.new(14, 24), 1)

	emberBurst(head, 14, 14, 0.5)

	ringPulse(CFrame.new(root.Position), EMBER, 0.8, 2.8, 0.25)

end



-- Cartoon stun: outlined gold stars circling the head for `duration`.

function KorrinFx.StunStars(root: BasePart, duration: number)

	local stars = { toon("Star", GOLD, 0.01, Enum.Material.Neon), toon("Star", GOLD, 0.01, Enum.Material.Neon), toon("Star", GOLD, 0.01, Enum.Material.Neon) }

	local born = os.clock()

	animate(duration, function(t)

		if not root.Parent then

			return

		end

		local age = os.clock() - born

		local grow = if age < 0.08 then age / 0.08 * 1.2 elseif age < 0.13 then 1.2 - (age - 0.08) / 0.05 * 0.2 else 1

		if t > 0.85 then

			grow *= (1 - t) / 0.15

		end

		local centre = root.Position + Vector3.new(0, 3.2, 0)

		for i, star in stars do

			local a = age * 10 + i / 3 * math.pi * 2

			local p = centre + Vector3.new(math.cos(a), 0.18 * math.sin(a * 2), math.sin(a))

			placeAll(star, CFrame.new(p) * CFrame.Angles(0, -a, math.rad(25)), math.max(1.1 * grow, 0.01))

		end

	end, function()

		for _, star in stars do

			destroyAll(star)

		end

	end)

end



RunService.RenderStepped:Connect(updatePieces)



return KorrinFx

