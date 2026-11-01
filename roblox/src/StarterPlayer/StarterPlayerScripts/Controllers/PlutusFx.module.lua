-- Plutus' kit in the Myth toon style (ArenaVFX/PlutusToon: README.md has each ability beat by beat, sheets/
-- the reference renders), built from PlutusToonMeshes (PlcFx_<Name>, export_plutus_toon.py). The README's
-- style rules: hard colour bands, never gradients (only white and core parts glow in Neon, everything else
-- is SmoothPlastic); every solid sits on its Ink hull; two crystal colours, sapphire and violet, alternate;
-- nothing pops out of existence (every piece fades or shrinks over the last third of its life); white
-- flashes stay smaller than a body and rings are thin; statuses and shields wrap the character's own
-- silhouette (HighlightController.SetGlow), never a sphere.
-- Sizes on the body (the crescent, the lance, stuck crystals, bands) are the kit's (a 2.5-stud stand-in)
-- times SCALE; sizes on the floor (the ring, the aura, the cone) are the ability's own, in studs.
--
-- EffectsController hands every combat event to Handle first, which returns true for the events it
-- draws in place of the generic effects.
--   Covetous Staff (LMB)    ConeStrike: the crescent (stages S0..S3) tilted 18 degrees over its ink, a
--                           violet echo a frame behind, glints off the rim; step 2 mirrored. Dash (the
--                           pierce): a crystal lance riding ahead of the staff with a trail, two ghosts,
--                           streak beams; DashCollided: it bursts into chips on the enemy.
--   Crystal Barrage (RMB)   ChannelStarted: motes drawn into the staff head. ProjectileSpawned/Ended: crystal
--                           shards (sapphire and violet in turn) with twin trails and glints. MarkStacks: a
--                           crystal sticks in the enemy and a pip fills over its head; the third bursts seven
--                           spikes out of them.
--   Burrow (SPACE)          BurrowStarted: slabs heave round the hole and he is gone; rocks and dust hop
--                           along his tunnel. BurrowSurfaced: slabs flung, a ring of spikes, the stunned
--                           glow, gem chips flying into him, the crystal shield coat and its plates.
--   Crystal Bulwark (Q)     WallRaised: 22 pillars rise in a sweep round him, slabs tilt up outside;
--                           shots that strike it shatter and the pillar pulses. WallLowered: they sink.
--   Avarice Aura (E)        ZoneCreated: the field rises round him and follows him, pulse rings, motes,
--                           six orbiting gems; enemies inside glow violet with a -20% tag.
--   Shatterquake (R)        ConeStrike: the ground breaks out along the cone in rows of heaving slabs and
--                           crystal spikes. Crystallizing: crystal bands climb the enemy; StatusApplied
--                           Petrified: they turn to crystal (PETRIFIED), and shatter when it ends.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local PLUTUS = require(script.Parent.PlutusToonMeshes)
local MeshLibrary = require(script.Parent.MeshLibrary)
local HighlightController = require(script.Parent.HighlightController)

local PlutusFx = {}
-- False when some meshes could not be loaded; EffectsController then keeps the generic effects.
PlutusFx.Ready = false

local SPARKLE = "rbxassetid://139504827476109" -- four-point star
local SOFT = "rbxassetid://111795129603891" -- soft round glow

local UP = Vector3.yAxis
local TAU = math.pi * 2
local GRAVITY = 22
local NEON, LIT = Enum.Material.Neon, Enum.Material.SmoothPlastic
local FLOOR_Y = Config.Arena.FloorY
-- The Blender kit's stand-in is 2.5 studs tall; a Roblox character about 5.
local SCALE = 2

-- ======================================================================= colour
-- Neon brightens what it is given steeply (measured in the arena), so Neon colours go through its inverse.
local NEON_CURVE = { { 0, 0 }, { 20, 2 }, { 40, 8 }, { 60, 32 }, { 80, 82 }, { 100, 146 }, { 120, 198 }, { 140, 241 }, { 160, 255 } }
local function neonChannel(v: number): number
	v *= 0.86
	for i = 2, #NEON_CURVE do
		local a, b = NEON_CURVE[i - 1], NEON_CURVE[i]
		if v <= b[2] then
			return a[1] + (b[1] - a[1]) * (v - a[2]) / math.max(b[2] - a[2], 1)
		end
	end
	return 160
end
local function rgb(c: { number }): Color3
	return Color3.fromRGB(c[1], c[2], c[3])
end
local function neon(c: { number }): Color3
	return Color3.fromRGB(neonChannel(c[1]), neonChannel(c[2]), neonChannel(c[3]))
end

local K = PLUTUS.Colors
local WHITE = Color3.new(1, 1, 1)
local INK = rgb(K.Ink)
local CLEAVE_INK = rgb(K.CleaveInk)
-- the two crystal colours: dark, main, light
local SAPPHIRE, VIOLET = K.Crystal, K.CrystalViolet
local STONE = K.Stone
local GEM_ORDER = { "Ruby", "Emerald", "Sapphire", "Topaz", "Ruby", "Sapphire" }
local DUST = Color3.fromRGB(168, 160, 150)
local ORANGE = Color3.fromRGB(255, 170, 80)

local function crystalOf(i: number): { { number } }
	return if i % 2 == 0 then VIOLET else SAPPHIRE
end

-- ======================================================================= time
-- Every effect runs on this clock (it holds still during hit-stop).
local clock = 0
local hold = 0
local function now(): number
	return clock
end

type Timer = { At: number, Fn: (...any) -> (), Args: { [number]: any, n: number } }
local timers: { Timer } = {}

local function later(seconds: number, fn: (...any) -> (), ...: any)
	table.insert(timers, { At = clock + seconds, Fn = fn, Args = table.pack(...) })
end

local function expire(instance: Instance, seconds: number)
	later(seconds, function()
		instance:Destroy()
	end)
end

-- Runs fn(t) every frame for `duration` seconds (t from 0 to 1), then done().
local function animate(duration: number, fn: (number) -> (), done: (() -> ())?)
	local born = now()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = math.min((now() - born) / duration, 1)
		fn(t)
		if t >= 1 then
			connection:Disconnect()
			if done then
				done()
			end
		end
	end)
end

local function expoOut(t: number): number
	return if t >= 1 then 1 else 1 - 2 ^ (-10 * t)
end
local function backOut(t: number): number
	local c = 1.70158
	return 1 + (c + 1) * (t - 1) ^ 3 + c * (t - 1) ^ 2
end
local function sineOut(t: number): number
	return math.sin(t * math.pi / 2)
end
local function rand(lo: number, hi: number): number
	return lo + math.random() * (hi - lo)
end

local function sequence(...: number): NumberSequence
	local values = { ... }
	local points = {}
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

-- ======================================================================= meshes
local folder: Instance? = nil
local templates: { [string]: MeshPart } = {}
local offsets: { [string]: { number } } = {}

function PlutusFx.Init(parent: Instance)
	folder = parent
	local own, ready = MeshLibrary.Load("PlcFx_", PLUTUS.Meshes)
	templates = own
	for name, data in PLUTUS.Meshes do
		offsets[name] = data.O
	end
	PlutusFx.Ready = ready
end

local function mesh(name: string, color: Color3, transparency: number, material: Enum.Material?): MeshPart
	local part = templates[name]:Clone()
	part.Color = color
	part.Transparency = transparency
	part.Material = material or LIT
	part:SetAttribute("Mesh", name)
	part.Parent = folder
	return part
end

-- The ink outline hull of a mesh: single-sided, so only its rim shows round the body.
local function ink(name: string, color: Color3?): MeshPart
	local part = mesh(name .. "Ink", color or INK, 0, LIT)
	part.DoubleSided = false
	return part
end

-- A solid piece and its outline.
local function toon(name: string, color: Color3, material: Enum.Material?, transparency: number?): { MeshPart }
	return { mesh(name, color, transparency or 0, material), ink(name) }
end

-- A crystal-like solid in one of the two crystal colours (`tone` 1 dark, 2 main, 3 light).
local function crystalPiece(name: string, palette: { { number } }, tone: number?): { MeshPart }
	return toon(name, rgb(palette[tone or 2]))
end

-- Puts parts at `frame` (their model origin), honouring each mesh's offset, scaled (and stretched per
-- axis) about that origin.
local function place(parts: { MeshPart }, frame: CFrame, scale: number, stretch: Vector3?)
	local s = stretch or Vector3.one
	for _, p in parts do
		local name = p:GetAttribute("Mesh")
		local o = offsets[name] or { 0, 0, 0 }
		p.Size = templates[name].Size * scale * s
		p.CFrame = frame * CFrame.new(o[1] * scale * s.X, o[2] * scale * s.Y, o[3] * scale * s.Z)
	end
end

local function destroyAll(parts: { Instance })
	for _, p in parts do
		p:Destroy()
	end
end

local function holder(cframe: CFrame): Part
	local part = Instance.new("Part")
	part.Name = "PlutusFx"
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

local function flat(direction: Vector3): Vector3
	local d = Vector3.new(direction.X, 0, direction.Z)
	return if d.Magnitude > 0.01 then d.Unit else Vector3.new(0, 0, -1)
end

local function around(): Vector3
	local a = math.random() * TAU
	return Vector3.new(math.cos(a), 0, math.sin(a))
end

local function ground(position: Vector3, lift: number?): Vector3
	return Vector3.new(position.X, FLOOR_Y + (lift or 0), position.Z)
end

local function cameraPosition(fallback: Vector3): Vector3
	local camera = workspace.CurrentCamera
	return if camera then camera.CFrame.Position else fallback + Vector3.new(0, 40, 25)
end

-- A frame at `at` whose +Z faces the camera (for the flat cards: sparks, chips).
local function facingCamera(at: Vector3): CFrame
	local toCamera = (cameraPosition(at) - at).Unit
	return CFrame.lookAt(at, at - toCamera, UP)
end

-- A frame at `base` whose +Y points along `along` (crystal spikes grow along their Y axis).
local function pointing(base: Vector3, along: Vector3): CFrame
	local v = along.Unit
	local up = if math.abs(v.Y) > 0.98 then Vector3.xAxis else UP
	return CFrame.lookAt(base, base + v, up) * CFrame.Angles(-math.pi / 2, 0, 0)
end

local function rootOf(model: Model?): BasePart?
	return model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function alive(model: Model?): boolean
	return model ~= nil and model.Parent ~= nil and (model:GetAttribute("Health") or 0) > 0
end

local function isPlutus(model: Model?): boolean
	return model ~= nil and model:GetAttribute("ChampionId") == "Plutus"
end

-- Feet of a character (its root, dropped to the floor).
local function feet(root: BasePart): Vector3
	return ground(root.Position)
end

-- Where the staff head is: a little ahead of him at the kit's 1.36 height.
local function staffHead(root: BasePart, d: Vector3): Vector3
	return feet(root) + d * 0.55 * SCALE + UP * 1.36 * SCALE
end

-- ======================================================================= pieces
-- Every solid piece runs through here: fn(t, age) gives its frame, scale and stretch each frame, and it
-- fades out (its Transparency to 1) over the last `fade` of its life, then is removed.
type Piece = { Parts: { MeshPart }, Base: { number }, Born: number, Life: number, Fade: number, Fn: (number, number) -> (CFrame, number, Vector3?), Gone: boolean? }
local pieces: { Piece } = {}

local function run(parts: { MeshPart }, life: number, fn: (number, number) -> (CFrame, number, Vector3?), fade: number?): Piece
	local base = {}
	for i, p in parts do
		base[i] = p.Transparency
	end
	local piece: Piece = { Parts = parts, Base = base, Born = now(), Life = life, Fade = fade or 0.35, Fn = fn }
	table.insert(pieces, piece)
	local frame, scale, stretch = fn(0, 0)
	place(parts, frame, math.max(scale, 0.01), stretch)
	return piece
end

local function stepPieces()
	for i = #pieces, 1, -1 do
		local piece = pieces[i]
		local age = clock - piece.Born
		local t = age / piece.Life
		if t >= 1 or piece.Gone or not piece.Parts[1].Parent then
			destroyAll(piece.Parts)
			table.remove(pieces, i)
		else
			local frame, scale, stretch = piece.Fn(t, age)
			place(piece.Parts, frame, math.max(scale, 0.01), stretch)
			local fadeFrom = 1 - piece.Fade
			if t > fadeFrom then
				local u = (t - fadeFrom) / piece.Fade
				for k, p in piece.Parts do
					p.Transparency = piece.Base[k] + (1 - piece.Base[k]) * u
				end
			end
		end
	end
end

-- Thrown under gravity, tumbling (or pointing along its flight), settling on the floor.
local function fling(parts: { MeshPart }, from: Vector3, velocity: Vector3, life: number, scale: number, gravity: number?, align: boolean?)
	local position, v, last = from, velocity, 0
	local g = gravity or GRAVITY
	local spin = Vector3.new(rand(-9, 9), rand(-9, 9), rand(-9, 9))
	local turn = CFrame.Angles(0, math.random() * TAU, 0)
	run(parts, life, function(t, age)
		local dt = age - last
		last = age
		v -= UP * g * dt
		v *= math.max(1 - 0.7 * dt, 0)
		position += v * dt
		local floor = FLOOR_Y + 0.06
		if g > 0 and position.Y < floor then
			position = Vector3.new(position.X, floor, position.Z)
			v = Vector3.new(v.X * 0.35, 0, v.Z * 0.35)
			spin *= 0.6
		end
		local grow = if t < 0.12 then 0.5 + 0.5 * t / 0.12 else 1
		local frame = if align and v.Magnitude > 0.5
			then CFrame.lookAt(position, position + v)
			else CFrame.new(position) * turn * CFrame.Angles(spin.X * age, spin.Y * age, spin.Z * age)
		return frame, scale * grow
	end)
end

-- The flat cards are small in the kit (a Chip is 0.48 tall, a Spark 0.4): `size` below is in studs.
local CHIP_UNIT = 1 / 0.48
local SPARK_UNIT = 1 / 0.4

-- Crystal chips (the flat Chip card), flung out spinning, alternating the two crystal colours.
local function chips(at: Vector3, count: number, speed: number, size: number, up: number?)
	for i = 1, count do
		local palette = crystalOf(i)
		local part = mesh("Chip", rgb(palette[if i % 3 == 0 then 3 else 2]), 0, if i % 3 == 0 then NEON else LIT)
		fling({ part }, at, around() * rand(speed * 0.4, speed) + UP * rand((up or 6) * 0.5, up or 6), rand(0.4, 0.65), size * CHIP_UNIT * rand(0.7, 1.25))
	end
end

-- Dark stone chips.
local function grit(at: Vector3, count: number, speed: number, size: number)
	for _ = 1, count do
		local part = mesh("Chip", rgb(STONE[math.random(1, 2)]), 0, LIT)
		fling({ part }, at, around() * rand(speed * 0.4, speed) + UP * rand(3, 7), rand(0.4, 0.7), size * CHIP_UNIT * rand(0.7, 1.2))
	end
end

-- Ends a running piece early: it fades out over `seconds` from now.
local function fadeOut(piece: Piece, seconds: number)
	local age = now() - piece.Born
	piece.Life = age + seconds
	piece.Fade = seconds / piece.Life
end

-- Flat diamond glints (the Spark card) thrown from `at`, falling as they twinkle out; `size` is studs tall.
local function glints(at: Vector3, count: number, speed: number, size: number, life: number?)
	size *= SPARK_UNIT
	for _ = 1, count do
		local part = mesh("Spark", neon(K.Core), 0, NEON)
		local position = at
		local v = around() * rand(speed * 0.4, speed) + UP * rand(1, speed * 0.6)
		local last = 0
		run({ part }, life or rand(0.22, 0.3), function(t, age)
			local dt = age - last
			last = age
			v -= UP * 14 * dt
			position += v * dt
			return facingCamera(position), size * (1 - 0.5 * t)
		end, 0.4)
	end
end

-- A small Neon ball flash (white flashes stay smaller than a body), gone in `life`.
local function flash(at: Vector3, size: number, life: number, color: Color3?)
	local ball = Instance.new("Part")
	ball.Name = "PlutusFx"
	ball.Shape = Enum.PartType.Ball
	ball.Anchored = true
	ball.CanCollide = false
	ball.CanQuery = false
	ball.CanTouch = false
	ball.CastShadow = false
	ball.Material = NEON
	ball.Color = color or neon(K.Flash)
	ball.Size = Vector3.one * size * 0.6
	ball.CFrame = CFrame.new(at)
	ball.Parent = folder
	animate(life, function(t)
		ball.Size = Vector3.one * size * (0.6 + 0.4 * expoOut(t))
		ball.Transparency = if t > 0.5 then (t - 0.5) / 0.5 else 0
	end, function()
		ball:Destroy()
	end)
end

-- A thin ring (the flat Ring card, radius 1) growing from r0 to r1 studs; frame's Y axis is its axis.
local function ring(frame: CFrame, color: Color3, r0: number, r1: number, life: number, name: string?)
	local part = mesh(name or "Ring", color, 0, NEON)
	run({ part }, life, function(t)
		local r = r0 + (r1 - r0) * expoOut(t)
		return frame, r
	end, 0.5)
end

local function floorRing(at: Vector3, color: Color3, r0: number, r1: number, life: number)
	ring(CFrame.new(ground(at, 0.06)), color, r0, r1, life)
end

-- A ring standing up facing the camera at `at`.
local function faceRing(at: Vector3, color: Color3, r0: number, r1: number, life: number)
	ring(CFrame.lookAt(at, cameraPosition(at)) * CFrame.Angles(math.rad(90), 0, 0), color, r0, r1, life)
end

-- ======================================================================= the sprite layer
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

-- Four-point star sparks thrown out of `at`.
local function sparks(at: Vector3, count: number, speed: number, size: number, color: Color3?)
	local part = holder(CFrame.new(at))
	emitter(part, {
		Texture = SPARKLE,
		Color = ColorSequence.new(WHITE, color or rgb(SAPPHIRE[2])),
		Lifetime = NumberRange.new(0.25, 0.45),
		Speed = NumberRange.new(speed * 0.35, speed),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 4,
		Acceleration = Vector3.new(0, -8, 0),
		Size = sequence(0, size * 0.4, 0.15, size, 1, 0),
	}):Emit(count)
	expire(part, 1)
end

-- A soft dust puff on the floor at `at`, `size` studs across.
local function dust(at: Vector3, size: number, count: number?, color: Color3?)
	local part = holder(CFrame.new(ground(at, 0.3)))
	emitter(part, {
		Texture = SOFT,
		Color = ColorSequence.new(color or DUST),
		LightEmission = 0,
		LightInfluence = 0.6,
		Brightness = 1,
		Lifetime = NumberRange.new(0.4, 0.7),
		Speed = NumberRange.new(1.5, 3.5),
		SpreadAngle = Vector2.new(80, 80),
		EmissionDirection = Enum.NormalId.Top,
		Drag = 3,
		Rotation = NumberRange.new(0, 360),
		Size = sequence(0, size * 0.3, 0.3, size * 0.8, 1, size),
		Transparency = sequence(0, 0.35, 0.6, 0.55, 1, 1),
	}):Emit(count or 4)
	expire(part, 1)
end

-- A steady emitter on an attachment riding with `root` for `duration`.
local function riding(root: BasePart, offset: Vector3, duration: number, props: { [string]: any }): ParticleEmitter
	local attachment = Instance.new("Attachment")
	attachment.Position = offset
	attachment.Parent = root
	local e = emitter(attachment, props)
	later(duration, function()
		e.Enabled = false
	end)
	expire(attachment, duration + 1.5)
	return e
end

-- Props for crystal sparkle dust streaming off a moving part (the crescent's rim, a shard, the lance).
local function sparkleProps(rate: number, palette: { { number } }, size: number, extra: { [string]: any }?): { [string]: any }
	local props: { [string]: any } = {
		Texture = SPARKLE,
		Color = ColorSequence.new(rgb(palette[3]), rgb(palette[2])),
		Rate = rate,
		Lifetime = NumberRange.new(0.2, 0.4),
		Speed = NumberRange.new(0.5, 2.5),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 3,
		Acceleration = Vector3.new(0, -3, 0),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-180, 180),
		Size = sequence(0, size, 0.5, size * 0.7, 1, 0),
	}
	for key, value in extra or {} do
		props[key] = value
	end
	return props
end

-- A soft glowing core streaming behind a moving part.
local function glowProps(rate: number, color: Color3, size: number, life: number): { [string]: any }
	return {
		Texture = SOFT,
		Color = ColorSequence.new(color),
		Rate = rate,
		Lifetime = NumberRange.new(life * 0.7, life),
		Speed = NumberRange.new(0),
		Size = sequence(0, size, 1, size * 0.2),
		Transparency = sequence(0, 0.25, 1, 1),
	}
end

local SHOCK = "rbxassetid://134389549587360" -- shockwave ring

-- A shockwave racing out along the floor to `radius`.
local function shockwave(at: Vector3, radius: number, life: number, color: Color3)
	local part = holder(CFrame.new(ground(at, 0.1)))
	emitter(part, {
		Texture = SHOCK,
		Color = ColorSequence.new(WHITE, color),
		Brightness = 2.5,
		Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
		EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(0.01),
		Lifetime = NumberRange.new(life),
		Size = sequence(0, radius * 0.15, 0.35, radius * 1.05, 1, radius * 1.2),
		Transparency = sequence(0, 0, 0.5, 0.2, 1, 1),
	}):Emit(1)
	expire(part, life + 0.1)
end

-- A burst of crystal sparkles and glow puffs thrown out flat along the floor from `at`.
local function floorBurst(at: Vector3, speed: number, count: number)
	local part = holder(CFrame.new(ground(at, 0.4)))
	emitter(part, sparkleProps(0, SAPPHIRE, 0.5, {
		Lifetime = NumberRange.new(0.35, 0.6),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 10),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, 2, 0),
	})):Emit(count)
	emitter(part, sparkleProps(0, VIOLET, 0.4, {
		Lifetime = NumberRange.new(0.3, 0.5),
		Speed = NumberRange.new(speed * 0.4, speed * 0.9),
		SpreadAngle = Vector2.new(180, 25),
	})):Emit(math.floor(count * 0.6))
	expire(part, 1)
end

-- Crystal motes drawn into the staff head for `duration` (the wind-ups and the barrage channel).
local function gather(root: BasePart, duration: number, rate: number)
	local shell = holder(CFrame.new(feet(root) + UP * 1.36 * SCALE))
	shell.Size = Vector3.one * 2.6
	local motes = emitter(shell, {
		Texture = SPARKLE,
		Color = ColorSequence.new(rgb(SAPPHIRE[3]), rgb(VIOLET[2])),
		Rate = rate,
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		Lifetime = NumberRange.new(0.22, 0.28),
		Speed = NumberRange.new(4.5, 5.5),
		Rotation = NumberRange.new(0, 360),
		Size = sequence(0, 0.35, 1, 0.05),
	})
	local core = emitter(shell, glowProps(30, rgb(SAPPHIRE[2]), 0.9, 0.15))
	animate(duration, function()
		if root.Parent then
			shell.CFrame = CFrame.new(staffHead(root, flat(root.CFrame.LookVector)))
		end
	end, function()
		motes.Enabled = false
		core.Enabled = false
		expire(shell, 0.5)
	end)
end

-- Stops every emitter and trail on `part` and removes it once they have faded.
local function letFade(part: Instance, after: number)
	for _, d in part:GetDescendants() do
		if d:IsA("ParticleEmitter") or d:IsA("Trail") then
			d.Enabled = false
		end
	end
	expire(part, after)
end

-- A Trail between two attachments `width` apart (vertically) on `part`, coloured tail -> head.
local function trail(part: BasePart, width: number, lifetime: number, palette: { { number } }, offset: Vector3?): Trail
	local o = offset or Vector3.zero
	local a0 = Instance.new("Attachment")
	a0.Position = o + Vector3.new(0, width / 2, 0)
	a0.Parent = part
	local a1 = Instance.new("Attachment")
	a1.Position = o - Vector3.new(0, width / 2, 0)
	a1.Parent = part
	local t = Instance.new("Trail")
	t.Attachment0 = a0
	t.Attachment1 = a1
	t.FaceCamera = true
	t.Lifetime = lifetime
	t.LightEmission = 0.6
	t.LightInfluence = 0
	-- time 0 is the head (at the attachments), 1 the tail
	t.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, rgb(palette[3])),
		ColorSequenceKeypoint.new(0.4, rgb(palette[2])),
		ColorSequenceKeypoint.new(1, rgb(palette[1])),
	})
	t.Transparency = sequence(0, 0, 1, 1)
	t.WidthScale = sequence(0, 1, 1, 0.3)
	t.Parent = part
	return t
end

-- ======================================================================= labels
-- Floating text over a model (PETRIFIED, -20%, +20), rising a little and fading.
local function label(adornee: BasePart, text: string, color: Color3, life: number, size: number?): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Name = "PlutusFxLabel"
	gui.Adornee = adornee
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromOffset(160, 40)
	gui.StudsOffset = Vector3.new(0, 4.6, 0)
	local textLabel = Instance.new("TextLabel")
	textLabel.BackgroundTransparency = 1
	textLabel.Size = UDim2.fromScale(1, 1)
	textLabel.Font = Enum.Font.GothamBlack
	textLabel.Text = text
	textLabel.TextColor3 = color
	textLabel.TextSize = size or 22
	textLabel.TextStrokeTransparency = 0.2
	textLabel.TextStrokeColor3 = INK
	textLabel.Parent = gui
	gui.Parent = folder
	if life > 0 then
		animate(life, function(t)
			gui.StudsOffset = Vector3.new(0, 4.6 + 0.6 * expoOut(t), 0)
			local fade = if t > 0.65 then (t - 0.65) / 0.35 else 0
			textLabel.TextTransparency = fade
			textLabel.TextStrokeTransparency = 0.2 + 0.8 * fade
		end, function()
			gui:Destroy()
		end)
	end
	return gui
end

-- ======================================================================= punch
local function hitStop(seconds: number)
	hold = math.max(hold, seconds)
end

type Shake = { Born: number, Life: number, Strength: number }
local shakes: { Shake } = {}

local function shake(at: Vector3, strength: number, life: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local focus = camera.CFrame.Position + camera.CFrame.LookVector * 60
	local felt = strength * math.clamp(1 - Vector3.new(at.X - focus.X, 0, at.Z - focus.Z).Magnitude / 60, 0, 1)
	if felt > 0.01 then
		table.insert(shakes, { Born = os.clock(), Life = life, Strength = felt })
	end
end

RunService:BindToRenderStep("PlutusFxShake" .. HttpService:GenerateGUID(false), Enum.RenderPriority.Camera.Value + 5, function()
	local camera = workspace.CurrentCamera
	if #shakes == 0 or not camera then
		return
	end
	local at = os.clock()
	local amount = 0
	for i = #shakes, 1, -1 do
		local t = (at - shakes[i].Born) / shakes[i].Life
		if t >= 1 then
			table.remove(shakes, i)
		else
			amount = math.max(amount, shakes[i].Strength * (1 - t) ^ 2)
		end
	end
	if amount > 0 then
		local x = math.noise(at * 28, 0.5) * 2
		local y = math.noise(0.5, at * 28) * 2
		camera.CFrame *= CFrame.new(x * amount, y * amount, 0)
	end
end)

-- ======================================================================= body glows and afterimages
-- Tints `model`'s body for `duration` (a newer glow with the same key takes over its timer). With `fadeLast`
-- the fill fades out over that many final seconds.
local glowTokens: { [Model]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any
local function glow(model: Model, key: string, fill: Color3, fillTransparency: number, outline: Color3, duration: number, fadeLast: number?)
	local tokens = glowTokens[model] or {}
	glowTokens[model] = tokens
	local token = (tokens[key] or 0) + 1
	tokens[key] = token
	HighlightController.SetGlow(model, key, fill, fillTransparency, outline)
	local fadeTime = math.min(fadeLast or 0, duration)
	if fadeTime > 0 then
		later(duration - fadeTime, function()
			if tokens[key] ~= token then
				return
			end
			animate(fadeTime, function(t)
				if tokens[key] == token then
					HighlightController.SetGlow(model, key, fill, fillTransparency + (1 - fillTransparency) * t, outline)
				end
			end)
		end)
	end
	later(duration, function()
		if tokens[key] == token then
			HighlightController.SetGlow(model, key, nil)
		end
	end)
end

local function unglow(model: Model, key: string)
	local tokens = glowTokens[model]
	if tokens then
		tokens[key] = (tokens[key] or 0) + 1
	end
	HighlightController.SetGlow(model, key, nil)
end

-- A ghost of `model` left where it stands: a faint fill and a bright outline, fading.
local function afterimage(model: Model, color: Color3, life: number)
	local archivable = model.Archivable
	model.Archivable = true
	local ok, copy = pcall(function()
		return model:Clone()
	end)
	model.Archivable = archivable
	if not ok or not copy then
		return
	end
	-- scenery: no tags or attributes, so nothing (health bars, camera, aim) takes it for a combatant
	for _, d in { copy, unpack(copy:GetDescendants()) } do
		for _, tag in d:GetTags() do
			d:RemoveTag(tag)
		end
		for name in d:GetAttributes() do
			d:SetAttribute(name, nil)
		end
	end
	local parts = {}
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
			if d.Transparency < 1 then
				d.Color = color
				d.Material = LIT
				d.Transparency = 0.86
				if d:IsA("MeshPart") then
					d.TextureID = ""
				end
				table.insert(parts, d)
			end
		elseif d:IsA("BodyColors") or d:IsA("Clothing") or d:IsA("Decal") or d:IsA("Texture") or d:IsA("LuaSourceContainer") or d:IsA("Highlight")
			or d:IsA("BillboardGui") or d:IsA("ParticleEmitter") or d:IsA("Sound") or d:IsA("Constraint") or d:IsA("Trail")
		then
			d:Destroy()
		end
	end
	local humanoid = copy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:Destroy()
	end
	local edge = Instance.new("Highlight")
	edge.FillColor = color
	edge.FillTransparency = 0.9
	edge.OutlineColor = WHITE
	edge.OutlineTransparency = 0
	edge.DepthMode = Enum.HighlightDepthMode.Occluded
	edge.Parent = copy
	copy.Parent = folder
	animate(life, function(t)
		local fade = if t > 0.4 then (t - 0.4) / 0.6 else 0
		for _, p in parts do
			p.Transparency = 0.86 + 0.14 * fade
		end
		edge.OutlineTransparency = fade
		edge.FillTransparency = 0.9 + 0.1 * fade
	end, function()
		copy:Destroy()
	end)
end

-- Hides (or shows again) a character's body on this client (Burrow).
local function setHidden(model: Model, amount: number)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") or d:IsA("Decal") then
			(d :: any).LocalTransparencyModifier = amount
		end
	end
end

-- ======================================================================= Covetous Staff (LMB)
local CLEAVE_BANDS = {
	{ Color = rgb(K.Cleave[1]), Material = LIT, Transparency = 0 },
	{ Color = rgb(K.Cleave[2]), Material = LIT, Transparency = 0 },
	{ Color = rgb(K.Cleave[3]), Material = LIT, Transparency = 0 },
	{ Color = neon(K.Cleave[4]), Material = NEON, Transparency = 0 },
}
local ECHO_BANDS = {
	{ Color = rgb(K.CleaveEcho[1]), Material = LIT, Transparency = 0 },
	{ Color = rgb(K.CleaveEcho[2]), Material = LIT, Transparency = 0 },
	{ Color = rgb(K.CleaveEcho[3]), Material = LIT, Transparency = 0 },
	{ Color = neon(K.CleaveEcho[4]), Material = NEON, Transparency = 0 },
}
local CLEAVE_Y = 1.2 -- the crescent's height above his feet in the kit
local CLEAVE_TILT = math.rad(18)
local CLEAVE_STAGE = 1 / 30 -- one 30 fps frame each
local ECHO_SCALE = 0.82

-- A stage's parts: its ink backing and colour bands (the echo's in violet).
local function cleaveStage(stage: number, echo: boolean): { MeshPart }
	local looks = if echo then ECHO_BANDS else CLEAVE_BANDS
	local parts = { mesh("CleaveS" .. stage .. "Ink", if echo then rgb(K.CleaveEcho[1]):Lerp(CLEAVE_INK, 0.5) else CLEAVE_INK, 0, LIT) }
	for band = 0, 3 do
		local name = "CleaveS" .. stage .. "B" .. band
		if templates[name] then
			local look = looks[band + 1]
			table.insert(parts, mesh(name, look.Color, look.Transparency, look.Material))
		end
	end
	return parts
end

local function chipHit(at: Vector3, popSize: number, ringSize: number, count: number)
	flash(at, popSize, 0.1)
	faceRing(at, neon(K.Ring), ringSize * 0.3, ringSize, 0.2)
	chips(at, count, 7, 0.35)
	sparks(at, 10, 13, 0.55, rgb(SAPPHIRE[2]))
	sparks(at, 5, 9, 0.45, rgb(VIOLET[2]))
end

local function cleave(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster or not root then
		return
	end
	local mirrored = data.ComboStep == 2
	local d = flat(data.Direction)
	local scale = SCALE
	-- locked to him: placed at his feet every frame, facing the swing, tilted about his forward axis
	local function frame(): CFrame
		local base = feet(root)
		local pivot = CFrame.new(0, CLEAVE_Y * scale, 0)
		local f = CFrame.lookAt(base, base + d) * pivot * CFrame.Angles(0, 0, if mirrored then -CLEAVE_TILT else CLEAVE_TILT)
		if mirrored then
			f = f * CFrame.Angles(0, 0, math.pi) -- turned over about forward: the return swing
		end
		return f * pivot:Inverse()
	end
	for stage = 0, 3 do
		local life = if stage < 3 then CLEAVE_STAGE else 0.2
		later(0.03 + stage * CLEAVE_STAGE, function()
			run(cleaveStage(stage, false), life, function(t)
				return frame(), scale * (1 + (if stage == 3 then 0.05 * t else 0))
			end, if stage < 3 then 0.01 else 0.5)
		end)
		-- the violet echo, a frame behind and a little smaller
		later(0.03 + (stage + 1) * CLEAVE_STAGE, function()
			run(cleaveStage(stage, true), life, function()
				return frame() * CFrame.new(0, -0.02, 0), scale * ECHO_SCALE
			end, if stage < 3 then 0.01 else 0.5)
		end)
	end
	-- the sweep's flash: a bright trail and a stream of crystal sparkles riding the crescent's rim
	local palette = if mirrored then VIOLET else SAPPHIRE
	local tipPart = holder(frame())
	local sweepTrail = trail(tipPart, 0.55 * scale, 0.16, if mirrored then K.TrailViolet else K.Trail)
	sweepTrail.LightEmission = 1
	local innerTrail = trail(tipPart, 0.25 * scale, 0.1, K.Trail, Vector3.new(0, -0.5, 0))
	innerTrail.LightEmission = 1
	emitter(tipPart, sparkleProps(220, palette, 0.45))
	emitter(tipPart, glowProps(90, rgb(palette[3]), 1.1, 0.16))
	local sweep = 4 * CLEAVE_STAGE
	local total = 0.03 + sweep
	animate(total, function(t)
		local u = math.clamp((t * total - 0.03) / sweep, 0, 1)
		local a = 1.5 - 3 * expoOut(u)
		local r = 2.15 * scale
		tipPart.CFrame = frame() * CFrame.new(-math.sin(a) * r, CLEAVE_Y * scale, -(math.cos(a) * r + 0.3 * scale))
	end, function()
		letFade(tipPart, 0.6)
	end)
	-- glints off the rim along the sweep
	for i = 0, 6 do
		local a = 1.4 - 2.8 * i / 6
		local r = 2.1 * scale
		local point = Vector3.new(-math.sin(a) * r, CLEAVE_Y * scale, -(math.cos(a) * r + 0.3 * scale))
		later(0.03 + i / 6 * 3 * CLEAVE_STAGE, function()
			glints(frame():PointToWorldSpace(point), 1, 5, 0.32)
		end)
	end
	for _, target in data.Hits or {} do
		local hitRoot = rootOf(target)
		if hitRoot then
			later(0.08, chipHit, hitRoot.Position + UP * 0.4 - d * 0.6, 0.4 * SCALE, 0.9 * SCALE, 3)
		end
	end
end

-- The pierce: a crystal lance grows out of the staff and rides ahead of him through the lunge.
type Lance = { Parts: { MeshPart }, Holder: Part, Trail: Trail, Piece: Piece, Burst: () -> () }
local lances: { [Model]: Lance } = setmetatable({}, { __mode = "k" }) :: any

local function streakBeam(from: Vector3, to: Vector3, height: number, color: Color3, life: number)
	local a = holder(CFrame.new(ground(from, height)))
	local b = holder(CFrame.new(ground(to, height)))
	local a0 = Instance.new("Attachment")
	a0.Parent = a
	local a1 = Instance.new("Attachment")
	a1.Parent = b
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.FaceCamera = true
	beam.LightEmission = 0.8
	beam.LightInfluence = 0
	beam.Color = ColorSequence.new(rgb(SAPPHIRE[2]), WHITE)
	beam.Width0 = 0.04
	beam.Width1 = 0.12
	beam.Segments = 1
	beam.Parent = a
	animate(life, function(t)
		beam.Transparency = NumberSequence.new(math.min(t * 1.4, 1))
	end, function()
		a:Destroy()
		b:Destroy()
	end)
end

local function pierce(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster or not root then
		return
	end
	local d = flat(data.To - data.From)
	local travel = data.Startup + data.Duration
	afterimage(caster, rgb(SAPPHIRE[3]), 0.23)
	later(travel * 0.5, function()
		if caster.Parent then
			afterimage(caster, rgb(SAPPHIRE[3]), 0.23)
		end
	end)
	for _, h in { 0.7, 1.35, 1.95 } do
		streakBeam(data.From - d * 0.5, data.To, h * SCALE, WHITE, 0.25)
	end
	local parts = { mesh("Lance", rgb(SAPPHIRE[2]), 0, LIT), mesh("LanceCore", neon(K.Core), 0, NEON), ink("Lance") }
	local tip = holder(CFrame.new(staffHead(root, d)))
	local lanceTrail = trail(tip, 0.32 * SCALE * 0.7, 0.14, K.Trail)
	lanceTrail.LightEmission = 1
	local lanceSparkles = emitter(tip, sparkleProps(180, SAPPHIRE, 0.45))
	local lanceGlow = emitter(tip, glowProps(70, rgb(SAPPHIRE[3]), 1.3, 0.14))
	local burst = false
	local born = now()
	local piece = run(parts, 2, function()
		local grow = math.min((now() - born) / (2 / 30), 1)
		local at = feet(root) + d * 1.5 * SCALE + UP * 1.36 * SCALE
		tip.CFrame = CFrame.new(at - d * 0.6 * SCALE)
		return CFrame.lookAt(at, at + d), SCALE * math.max(grow, 0.05)
	end, 0.05)
	local lance: Lance
	lance = {
		Parts = parts,
		Holder = tip,
		Trail = lanceTrail,
		Piece = piece,
		Burst = function()
			if burst then
				return
			end
			burst = true
			lanceTrail.Enabled = false
			local at = parts[1].Position
			piece.Gone = true
			chips(at, 10, 8, 0.4, 5)
			glints(at, 4, 6, 0.3)
			sparks(at, 12, 12, 0.5, rgb(SAPPHIRE[2]))
			letFade(tip, 0.6)
			if lances[caster] == lance then
				lances[caster] = nil
			end
		end,
	}
	lances[caster] = lance
	-- the trail snaps shut on the stop; the lance holds 0.17s after it, then bursts
	later(travel, function()
		lanceTrail.Enabled = false
		lanceSparkles.Rate = 40
		lanceGlow.Enabled = false
	end)
	later(travel + 0.17, lance.Burst)
end

local function pierceHit(data)
	local target = rootOf(data.Target)
	if not target then
		return
	end
	local at = target.Position + UP * 0.6
	chipHit(at, 0.5 * SCALE, 1.1 * SCALE, 6)
	hitStop(0.04)
	shake(at, 0.12, 0.15)
end

-- ======================================================================= Crystal Barrage (RMB)
local SHARD_SCALE = 2.2

type Shot = { Parts: { MeshPart }, Holder: Part, Origin: Vector3, Direction: Vector3, Speed: number, Range: number, StartTime: number, Palette: { { number } }, Piece: Piece, NextGlint: number }
local shots: { [number]: Shot } = {}

local function channelStarted(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster or not root then
		return
	end
	-- motes keep being drawn into the staff head through the channel
	gather(root, (data.Count - 1) * data.Interval + 0.1, 30)
end

-- The barrage's 0.5s wind-up: crystal gathers into the staff head, a gem of light swelling there.
local function barrageWindUp(data)
	local root = rootOf(data.Caster)
	if not root then
		return
	end
	gather(root, data.Duration, 70)
	later(data.Duration * 0.6, function()
		if root.Parent then
			flash(staffHead(root, flat(root.CFrame.LookVector)), 0.5, data.Duration * 0.4 + 0.05, neon(SAPPHIRE[3]))
		end
	end)
end

local function shotPosition(shot: Shot): (Vector3, number)
	local elapsed = math.max(workspace:GetServerTimeNow() - shot.StartTime, 0)
	local travelled = math.min(shot.Speed * elapsed, shot.Range)
	return shot.Origin + shot.Direction * travelled, travelled
end

local function shotSpawned(data)
	local palette = if data.Style == "Violet" then VIOLET else SAPPHIRE
	local parts = { mesh("Shard", rgb(palette[2]), 0, LIT), mesh("ShardCore", neon(K.Core), 0, NEON), ink("Shard") }
	local tip = holder(CFrame.new(data.Origin))
	-- twin trails (the shot's colour, a thinner one in the other above it), a sparkle stream and a glowing core
	local main = trail(tip, 0.3 * SHARD_SCALE, 0.2, if data.Style == "Violet" then K.TrailViolet else K.Trail)
	main.LightEmission = 1
	local second = trail(tip, 0.14 * SHARD_SCALE, 0.16, if data.Style == "Violet" then K.Trail else K.TrailViolet, Vector3.new(0, 0.22 * SHARD_SCALE, 0))
	second.LightEmission = 1
	emitter(tip, sparkleProps(120, palette, 0.4, { Lifetime = NumberRange.new(0.25, 0.45) }))
	emitter(tip, glowProps(70, rgb(palette[2]), 1.2, 0.12))
	local d = flat(data.Direction)
	local shot: Shot
	shot = {
		Parts = parts,
		Holder = tip,
		Origin = data.Origin,
		Direction = d,
		Speed = data.Speed,
		Range = data.Range,
		StartTime = data.StartTime,
		Palette = palette,
		Piece = nil :: any,
		NextGlint = 0.07,
	}
	shot.Piece = run(parts, 4, function(_, age)
		local at, travelled = shotPosition(shot)
		tip.CFrame = CFrame.new(at - d * 0.3 * SHARD_SCALE)
		if age >= shot.NextGlint then
			shot.NextGlint += 0.07
			sparks(at - d * 0.6, 1, 2, 0.28, rgb(palette[3]))
		end
		local grow = math.min(travelled / 1.2 + 0.4, 1)
		return CFrame.lookAt(at, at + d), SHARD_SCALE * grow
	end, 0.02)
	shots[data.Id] = shot
	-- the muzzle flash at the staff head
	flash(data.Origin + d * 1, 0.14 * SCALE, 0.08)
end

local function shotEnded(data): boolean
	local shot = shots[data.Id]
	if not shot then
		return false
	end
	shots[data.Id] = nil
	shot.Piece.Gone = true
	letFade(shot.Holder, 0.6)
	local at = data.Position or shotPosition(shot)
	if data.Reason == "Hit" then
		flash(at, 0.26 * SCALE, 0.08)
		chips(at, 4, 6, 0.3, 4)
		sparks(at, 9, 11, 0.5, rgb(shot.Palette[2]))
	elseif data.Reason == "Wall" or data.Reason == "Countered" then
		flash(at, 0.22 * SCALE, 0.08)
		chips(at, 5, 6, 0.3, 4)
		sparks(at, 5, 8, 0.4, ORANGE)
	elseif data.Reason == "Expired" then
		chips(at, 3, 3, 0.25, 2)
	end
	return true
end

-- Marks: crystals stuck in the enemy and pips over its head (3 diamonds, dark until filled).
type Marked = { Crystals: { { Piece: Piece, Offset: CFrame } }, Gui: BillboardGui, Pips: { Frame }, Token: number }
local marked: { [Model]: Marked } = setmetatable({}, { __mode = "k" }) :: any

local function pipBoard(root: BasePart): (BillboardGui, { Frame })
	local gui = Instance.new("BillboardGui")
	gui.Name = "PlutusPips"
	gui.Adornee = root
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromOffset(66, 22)
	gui.StudsOffset = Vector3.new(0, 4.1, 0)
	local pips = {}
	for i = 1, 3 do
		local pip = Instance.new("Frame")
		pip.AnchorPoint = Vector2.new(0.5, 0.5)
		pip.Position = UDim2.fromScale((i - 0.5) / 3, 0.5)
		pip.Size = UDim2.fromOffset(11, 11)
		pip.Rotation = 45
		pip.BackgroundColor3 = INK
		pip.BorderSizePixel = 0
		local edge = Instance.new("UIStroke")
		edge.Color = rgb(SAPPHIRE[3])
		edge.Thickness = 1.5
		edge.Parent = pip
		pip.Parent = gui
		pips[i] = pip
	end
	gui.Parent = folder
	return gui, pips
end

local function clearMark(target: Model, burst: boolean)
	local entry = marked[target]
	if not entry then
		return
	end
	marked[target] = nil
	for _, stuck in entry.Crystals do
		local piece = stuck.Piece
		if burst then
			-- swell, then gone
			local fn = piece.Fn
			local swellFrom = now()
			piece.Fn = function(t, age)
				local frame, scale = fn(t, age)
				local u = math.min((now() - swellFrom) / 0.1, 1)
				return frame, scale * (1 + 0.7 * u)
			end
			later(0.1, function()
				piece.Gone = true
			end)
		else
			fadeOut(piece, 0.3)
		end
	end
	if burst then
		for _, pip in entry.Pips do
			pip.BackgroundColor3 = WHITE
		end
		animate(0.25, function(t)
			for _, pip in entry.Pips do
				pip.BackgroundTransparency = t
				pip.Size = UDim2.fromOffset(11 + 8 * t, 11 + 8 * t)
			end
		end, function()
			entry.Gui:Destroy()
		end)
	else
		animate(0.3, function(t)
			for _, pip in entry.Pips do
				pip.BackgroundTransparency = t
			end
		end, function()
			entry.Gui:Destroy()
		end)
	end
end

local function crystalBurst(target: Model)
	local root = rootOf(target)
	if not root then
		return
	end
	local centre = root.Position + UP * 0.3
	for i = 1, 7 do
		local a = i / 7 * TAU + rand(-0.2, 0.2)
		local outward = Vector3.new(math.cos(a), 0, math.sin(a))
		local along = (outward * 0.8 + UP * rand(0.5, 1.1)).Unit
		local height = rand(1.2, 1.7) * SCALE * 0.8
		local palette = crystalOf(i)
		local parts = crystalPiece("Crystal", palette)
		local base = outward * 0.3
		run(parts, 0.5, function(t, age)
			local grow = math.min(age / (2 / 30), 1)
			local frame = pointing(root.Position + UP * 0.3 + base, along)
			return frame, 1, Vector3.new(0.95 * SCALE, height * grow, 0.95 * SCALE)
		end, 0.2)
		later(0.43, function()
			chips(centre + along * height * 0.6, 2, 6, 0.35, 5)
		end)
	end
	flash(centre, 0.3 * SCALE, 0.1)
	faceRing(centre, neon(K.Ring), 0.4, 1.4 * SCALE, 0.25)
	glints(centre, 5, 6, 0.3)
	shake(centre, 0.15, 0.18)
end

local function markStacks(data)
	local target: Model? = data.Target
	local root = rootOf(target)
	if not target or not root then
		return
	end
	if data.Proc then
		later(0.13, function()
			clearMark(target, true)
			crystalBurst(target)
		end)
		return
	end
	if data.Stacks == 0 then
		clearMark(target, false)
		return
	end
	local entry = marked[target]
	if not entry then
		local gui, pips = pipBoard(root)
		entry = { Crystals = {}, Gui = gui, Pips = pips, Token = 0 }
		marked[target] = entry
	end
	entry.Token += 1
	local token = entry.Token
	for i, pip in entry.Pips do
		pip.BackgroundColor3 = if i <= data.Stacks then WHITE else INK
	end
	-- a crystal sticks in them, pointing back at Plutus
	local source = rootOf(data.Source)
	local toward = if source then flat(source.Position - root.Position) else flat(-root.CFrame.LookVector)
	local base = root.Position + toward * 0.9 + UP * rand(-0.3, 0.9) + toward:Cross(UP) * rand(-0.5, 0.5)
	local world = pointing(base, (toward + UP * 0.25).Unit)
	local offset = root.CFrame:ToObjectSpace(world)
	local palette = crystalOf(data.Stacks)
	local parts = crystalPiece("Crystal", palette)
	local piece = run(parts, (data.Window or 2.8) + 0.3, function(_, age)
		local s = if age < 0.1 then 1.4 - 0.4 * age / 0.1 else 1
		return root.CFrame * offset, s, Vector3.new(0.7, 0.9, 0.7) * SCALE
	end, 0.1)
	table.insert(entry.Crystals, { Piece = piece, Offset = offset })
	-- the stacks lapse after the window without another hit
	later(data.Window or 2.8, function()
		local current = marked[target]
		if current and current.Token == token then
			clearMark(target, false)
		end
	end)
end

-- ======================================================================= Burrow (SPACE)
local burrowing: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any -- token while underground

local function heaveSlabs(at: Vector3, count: number, radius: number, hold: number)
	for i = 1, count do
		local a = i / count * TAU + rand(-0.25, 0.25)
		local outward = Vector3.new(math.cos(a), 0, math.sin(a))
		local tilt = math.rad(rand(25, 45))
		local name = if i % 2 == 0 then "Slab" else "Slab2"
		local parts = toon(name, rgb(STONE[if i % 3 == 0 then 3 else 2]))
		local spot = ground(at + outward * radius)
		local yaw = CFrame.lookAt(spot, spot + outward)
		local s = rand(0.9, 1.3) * SCALE * 1.4
		run(parts, hold + 0.6, function(t, age)
			local rise = backOut(math.min(age / 0.12, 1))
			local settle = if age > hold then math.min((age - hold) / 0.4, 1) else 0
			local lean = tilt * rise * (1 - settle * 0.8)
			return yaw * CFrame.new(0, -0.05 - 0.15 * settle, 0) * CFrame.Angles(lean, 0, 0), s
		end, 0.35)
	end
end

local function burrowStarted(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster or not root then
		return
	end
	local token = (burrowing[caster] or 0) + 1
	burrowing[caster] = token
	local hole = feet(root)
	-- the slam at 0.13, then he sinks out of sight in 0.2s
	later(0.13, function()
		heaveSlabs(hole, 7, 0.9 * SCALE, 1)
		floorRing(hole, neon(K.RingPale), 0.4, 1.5 * SCALE, 0.3)
		dust(hole, 2.4, 6)
		grit(hole + UP * 0.3, 6, 5, 0.4)
		chips(hole + UP * 0.3, 4, 5, 0.3, 5)
		shake(hole, 0.1, 0.15)
	end)
	animate(0.33, function(t)
		if burrowing[caster] == token then
			setHidden(caster, math.clamp((t - 0.4) / 0.6, 0, 1))
		end
	end)
	-- his own player sees where he will burst out: a ring of the surfacing radius following him, pulsing,
	-- over a faint crystal floor
	if caster == Players.LocalPlayer.Character then
		local radius = AbilityDefinitions.Burrow.Burrow.Radius
		local function grown(age: number): number
			return backOut(math.min(age / 0.2, 1))
		end
		local previews = {
			run({ mesh("Ring", neon(K.Ring), 0.25, NEON) }, 60, function(_, age)
				return CFrame.new(feet(root) + UP * 0.08), radius * grown(age) * (1 + 0.03 * math.sin(age * 9))
			end, 0.001),
			run({ mesh("Ring", neon(VIOLET[2]), 0.5, NEON) }, 60, function(_, age)
				return CFrame.new(feet(root) + UP * 0.07) * CFrame.Angles(0, age * 1.5, 0), radius * 0.62 * grown(age)
			end, 0.001),
			run({ mesh("AuraFill", rgb(SAPPHIRE[2]), 0.82, NEON) }, 60, function(_, age)
				return CFrame.new(feet(root) + UP * 0.06), radius / 4.5 * grown(age)
			end, 0.001),
		}
		local function previewGone()
			if burrowing[caster] ~= token then
				for _, piece in previews do
					fadeOut(piece, 0.12)
				end
				return
			end
			later(0.05, previewGone)
		end
		later(0.05, previewGone)
	end
	-- the tunnel: rocks and dust hop up along his path while he is down
	local pops = 0
	local function tunnel()
		if burrowing[caster] ~= token or not caster.Parent then
			return
		end
		setHidden(caster, 1)
		pops += 1
		local at = feet(root)
		for _ = 1, 3 do
			local parts = toon("Rock", rgb(STONE[math.random(1, 2)]))
			fling(parts, at + around() * 0.3, around() * rand(0.55, 1.2) + UP * rand(3.5, 5.5), 0.45, rand(0.1, 0.18) * SCALE, 26)
		end
		dust(at, 1.4, 2)
		if pops % 4 == 0 then
			local parts = crystalPiece("Crystal", crystalOf(pops // 4))
			local spot = at + around() * 0.4
			run(parts, 0.45, function(t)
				local h = math.sin(t * math.pi)
				return CFrame.new(spot), 1, Vector3.new(0.45, 0.45 * h + 0.01, 0.45) * SCALE
			end, 0.2)
		end
		later(0.1, tunnel)
	end
	later(0.33, tunnel)
end

-- The pause before he bursts out: everyone sees the area that will erupt, filling in over the pause, the
-- ground rumbling and cracking open over him. It sits under him (the server erupts where he is when the
-- pause ends; his own client has already stopped him where he pressed).
local function burrowSurfacing(data)
	local root = rootOf(data.Caster)
	local at = ground(data.Position)
	local function centre(): Vector3
		if root and root.Parent then
			at = feet(root)
		end
		return at
	end
	centre()
	local radius = data.Radius
	local duration = data.Duration
	local born = now()
	local function fill(): number
		return math.min((now() - born) / duration, 1)
	end
	run({ mesh("Ring", neon(K.Ring), 0.1, NEON) }, duration + 0.1, function(_, age)
		return CFrame.new(centre() + UP * 0.09), radius * (1 + 0.04 * math.sin(age * 30))
	end, 0.3)
	run({ mesh("Ring", neon(VIOLET[2]), 0.3, NEON) }, duration + 0.1, function()
		return CFrame.new(centre() + UP * 0.08), math.max(radius * fill(), 0.05)
	end, 0.3)
	run({ mesh("AuraFill", rgb(SAPPHIRE[2]), 0.78, NEON) }, duration + 0.1, function()
		return CFrame.new(centre() + UP * 0.07), radius / 4.5 * math.max(fill(), 0.02)
	end, 0.3)
	for k = 0, 3 do
		later(duration * k / 4, function()
			grit(at + UP * 0.2 + around() * rand(0, radius * 0.5), 3, 4, 0.35)
			dust(at + around() * rand(0, radius * 0.6), 1.6, 2)
			glints(at + around() * rand(0, radius * 0.8) + UP * 0.3, 2, 3, 0.25)
		end)
	end
	shake(at, 0.08, duration)
end

local function burrowSurfaced(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster then
		return
	end
	burrowing[caster] = (burrowing[caster] or 0) + 1
	local at = ground(data.Position)
	if root and caster == Players.LocalPlayer.Character and ((feet(root) - at) * Vector3.new(1, 0, 1)).Magnitude < 3 then
		at = feet(root) -- ours: right under us, not where the server last saw us
	end
	-- up in 0.13s
	animate(0.13, function(t)
		if caster.Parent then
			setHidden(caster, 1 - backOut(t))
		end
	end, function()
		if caster.Parent then
			setHidden(caster, 0)
		end
	end)
	-- the eruption over the whole surfacing area
	local radius = data.Radius or 3
	flash(at + UP * 1.2, 0.5 * SCALE, 0.14)
	floorRing(at, neon(K.Ring), 0.5, radius, 0.35)
	floorRing(at, neon(VIOLET[2]), 0.3, radius * 0.7, 0.3)
	shockwave(at, radius * 1.15, 0.4, rgb(SAPPHIRE[2]))
	floorBurst(at, radius * 5, 46)
	dust(at, 3.5, 10)
	chips(at + UP * 0.5, 14, 10, 0.4, 9)
	grit(at + UP * 0.3, 10, 9, 0.45)
	local fountain = holder(CFrame.new(at + UP * 0.5))
	emitter(fountain, sparkleProps(0, SAPPHIRE, 0.55, {
		Lifetime = NumberRange.new(0.4, 0.7),
		Speed = NumberRange.new(8, 16),
		SpreadAngle = Vector2.new(35, 35),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -20, 0),
	})):Emit(30)
	expire(fountain, 1)
	shake(at, 0.32, 0.26)
	hitStop(0.03)
	-- an inner ring of shorter spikes
	for i = 1, 8 do
		local a = i / 8 * TAU + 0.3
		local outward = Vector3.new(math.cos(a), 0, math.sin(a))
		local spot = at + outward * radius * 0.5
		local height = rand(0.5, 0.8) * SCALE
		local parts = crystalPiece("Crystal", crystalOf(i + 1))
		run(parts, 0.7, function(_, age)
			local grow = backOut(math.min(math.max(age - 0.04, 0) / 0.1, 1))
			return pointing(spot, (UP + outward * 0.7).Unit), 1, Vector3.new(SCALE * 0.9, height * grow + 0.01, SCALE * 0.9)
		end, 0.3)
	end
	-- slabs flung
	for i = 1, 10 do
		local parts = toon(if i % 2 == 0 then "Slab" else "Slab2", rgb(STONE[if i % 3 == 0 then 3 else 2]))
		fling(parts, at + UP * 0.3 + around() * 1.2, around() * rand(1.5, 3.5) + UP * rand(3, 6), 1, rand(0.6, 0.9) * SCALE, 18)
	end
	-- a ring of crystal spikes round the edge of the area, leaning out
	for i = 1, 10 do
		local a = i / 10 * TAU + rand(-0.15, 0.15)
		local outward = Vector3.new(math.cos(a), 0, math.sin(a))
		local spot = at + outward * radius
		local height = rand(0.8, 1.3) * SCALE
		local parts = crystalPiece("Crystal", crystalOf(i))
		run(parts, 0.85, function(_, age)
			local grow = backOut(math.min(age / 0.1, 1))
			return pointing(spot, (UP + outward * 0.45).Unit), 1, Vector3.new(SCALE * 1.1, height * grow, SCALE * 1.1)
		end, 0.3)
	end
	-- each enemy hit: a stunned crystal coat, glints, and a gem chip arcing into him
	for i, target in data.Hits or {} do
		local hitRoot = rootOf(target)
		if hitRoot then
			glow(target, "PlutusStun", rgb(K.StunCoat), 0.8, rgb(SAPPHIRE[3]), 0.25, 0.2)
			glints(hitRoot.Position + UP, 4, 5, 0.3)
			if root then
				local gem = toon("Gem", rgb(K.Gems[GEM_ORDER[(i - 1) % #GEM_ORDER + 1]]))
				local from = hitRoot.Position + UP
				run(gem, 0.3, function(t)
					local to = root.Position + UP * 0.5
					local p = from:Lerp(to, t) + UP * math.sin(t * math.pi) * 1.6
					return CFrame.new(p) * CFrame.Angles(t * 6, t * 4, 0), 0.22 * SCALE
				end, 0.15)
			end
		end
	end
	-- the shield coat, 0.4s after surfacing, for its duration (fading over the last second)
	local shield = data.Shield or 0
	if shield > 0 and root then
		local duration = data.ShieldDuration or 3
		later(0.4, function()
			if not alive(caster) then
				return
			end
			glow(caster, "PlutusShield", rgb(K.ShieldCoat), 0.66, rgb(SAPPHIRE[3]), duration - 0.4, 1)
			label(root, "+" .. shield, rgb(K.ShieldCoat), 0.9, 24)
			for i = 1, 4 do
				local parts = crystalPiece("Crystal", crystalOf(i), 3)
				local phase = i / 4 * TAU
				run(parts, duration - 0.4, function(_, age)
					local a = phase + age * 2.2
					local at2 = feet(root) + Vector3.new(math.cos(a), 0, math.sin(a)) * 0.75 * SCALE + UP * (1.1 + 0.2 * math.sin(age * 3 + i)) * SCALE
					return pointing(at2, (UP + Vector3.new(math.cos(a), 0, math.sin(a)) * 0.3).Unit), 1, Vector3.new(0.5, 0.32, 0.5) * SCALE
				end, 1 / (duration - 0.4))
			end
		end)
	end
end

-- ======================================================================= Crystal Bulwark (Q)
type Wall = { Id: number, Centre: Vector3, Radius: number, Pillars: { { Piece: Piece, Angle: number, Pulse: number } }, Slabs: { Piece }, Lowered: number? }
local walls: { [number]: Wall } = {}
local PILLAR_SCALE = 1.25
local PILLAR_STRETCH = Vector3.new(1, 1.65, 1)

local function wallRaised(data)
	local centre = ground(data.Position)
	local radius = data.Radius
	local count = data.Segments or 22
	local wall: Wall = { Id = data.Id, Centre = centre, Radius = radius, Pillars = {}, Slabs = {} }
	walls[data.Id] = wall
	local caster: Model? = data.Caster
	local casterRoot = rootOf(caster)
	if casterRoot then
		flash(staffHead(casterRoot, flat(casterRoot.CFrame.LookVector)), 0.3, 0.1)
	end
	-- the slam: a thin ring runs out past the wall's line
	later(0.07, function()
		floorRing(centre, neon(K.RingPale), 0.6, radius + 0.4, 0.3)
		dust(centre + Vector3.new(radius, 0, 0), 2, 3)
		shake(centre, 0.12, 0.18)
	end)
	for i = 1, count do
		local angle = (i - 0.5) / count * TAU
		local outward = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local spot = centre + outward * radius
		local heightScale = rand(2.2, 2.7) / 2.5
		local palette = crystalOf(i)
		local parts = crystalPiece("Pillar", palette)
		local heart: { MeshPart }? = nil
		if i % 3 == 0 then
			heart = toon("Gem", rgb(K.Gems[GEM_ORDER[(i // 3 - 1) % #GEM_ORDER + 1]]))
		end
		local entry = { Piece = nil :: any, Angle = angle, Pulse = -10 }
		local startAt = 0.05 + (i - 1) / count * 0.25 -- the 0.25s cast was the wind-up
		local frame = CFrame.lookAt(spot, spot + outward)
		local born = now()
		entry.Piece = run(parts, 60, function()
			local age = now() - born
			local grow = if age < startAt then 0 else backOut(math.min((age - startAt) / 0.1, 1))
			if wall.Lowered then
				local sinkStart = wall.Lowered + (i - 1) / count * 0.2
				local u = math.clamp((now() - sinkStart) / 0.17, 0, 1)
				grow *= 1 - u * u
			end
			local pulse = math.max(0, 1 - (now() - entry.Pulse) / 0.17)
			local s = PILLAR_SCALE * (1 + 0.12 * pulse)
			return frame, s, Vector3.new(PILLAR_STRETCH.X, PILLAR_STRETCH.Y * heightScale * math.max(grow, 0.01), PILLAR_STRETCH.Z)
		end, 0.001)
		if heart then
			local gemPiece = run(heart, 60, function()
				local pillar = entry.Piece
				local h = pillar.Parts[1].Size.Y
				return frame * CFrame.new(0, h * 0.42, -0.25 * PILLAR_SCALE), 0.13 * SCALE * math.min(h / 2, 1)
			end, 0.001)
			table.insert(wall.Slabs, gemPiece)
		end
		table.insert(wall.Pillars, entry)
	end
	-- base slabs tilted up round the outside (12 to every 3.6 studs of radius) and crystal dust along the line
	local slabCount = math.floor(12 * radius / 3.6 + 0.5)
	later(0.2, function()
		for i = 1, 8 do
			local a = i / 8 * TAU
			floorBurst(centre + Vector3.new(math.cos(a), 0, math.sin(a)) * radius, 6, 8)
		end
	end)
	for i = 1, slabCount do
		local angle = (i - 0.5) / slabCount * TAU + rand(-0.1, 0.1)
		local outward = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local spot = ground(centre + outward * (radius + 0.9))
		local yaw = CFrame.lookAt(spot, spot + outward)
		local parts = toon(if i % 2 == 0 then "Slab" else "Slab2", rgb(STONE[if i % 3 == 0 then 3 else 2]))
		local s = rand(0.7, 1) * SCALE
		local born = now()
		local piece = run(parts, 60, function()
			local age = now() - born
			local rise = backOut(math.clamp((age - 0.15) / 0.15, 0, 1))
			local lean = math.rad(20) * rise
			if wall.Lowered then
				lean *= 1 - math.clamp((now() - wall.Lowered) / 0.3, 0, 1)
			end
			return yaw * CFrame.Angles(-lean, 0, 0), s
		end, 0.001)
		table.insert(wall.Slabs, piece)
	end
	-- a safety net if WallLowered is lost
	later((data.Duration or 5) + 1, function()
		if walls[data.Id] == wall and not wall.Lowered then
			wall.Lowered = now()
		end
	end)
end

local function wallLowered(data)
	local wall = walls[data.Id]
	if not wall or wall.Lowered then
		return
	end
	wall.Lowered = now()
	local caster: Model? = data.Caster
	local casterRoot = rootOf(caster)
	if casterRoot then
		dust(feet(casterRoot) + flat(casterRoot.CFrame.LookVector) * 1.2, 1.4, 3)
	end
	-- shedding chips as they go down
	for i, entry in wall.Pillars do
		if i % 2 == 0 then
			later((i - 1) / #wall.Pillars * 0.2 + 0.05, function()
				local spot = wall.Centre + Vector3.new(math.cos(entry.Angle), 0, math.sin(entry.Angle)) * wall.Radius
				chips(spot + UP * 1.5, 4, 4, 0.35, 4)
			end)
		end
	end
	later(0.45, function()
		for _, entry in wall.Pillars do
			entry.Piece.Gone = true
		end
	end)
	-- the slabs settle and fade
	later(0.3, function()
		for _, slab in wall.Slabs do
			fadeOut(slab, 0.4)
		end
	end)
	walls[data.Id] = nil
end

-- A shot that struck a standing wall: it shatters there and the nearest pillar pulses.
local function wallStruck(position: Vector3)
	for _, wall in walls do
		if not wall.Lowered then
			local offset = Vector3.new(position.X - wall.Centre.X, 0, position.Z - wall.Centre.Z)
			if math.abs(offset.Magnitude - wall.Radius) < 1.6 then
				local angle = math.atan2(offset.Z, offset.X) % TAU
				local best, bestGap = nil, math.huge
				for _, entry in wall.Pillars do
					local gap = math.abs(((entry.Angle - angle + math.pi) % TAU) - math.pi)
					if gap < bestGap then
						best, bestGap = entry, gap
					end
				end
				if best then
					best.Pulse = now()
				end
				flash(position, 0.5, 0.08)
				sparks(position, 6, 9, 0.4, ORANGE)
				chips(position, 4, 5, 0.3, 4)
				return
			end
		end
	end
end

-- ======================================================================= Avarice Aura (E)
type Aura = { Id: number, Caster: Model, Ended: number?, Duration: number }
local auras: { [number]: Aura } = {}
local AURA_PARTS = { "AuraHem", "AuraWall", "AuraCrown", "AuraEdge", "AuraFill" }
local AURA_KEY = { AuraHem = "Hem", AuraWall = "Wall", AuraCrown = "Crown", AuraEdge = "Edge", AuraFill = "Fill" }
local AURA_STRETCH = 1.6 -- the field's height on a Roblox body

local hexed: { [Model]: { Aura: number, Label: BillboardGui, Motes: ParticleEmitter } } = setmetatable({}, { __mode = "k" }) :: any

local function setHexed(model: Model, aura: Aura?, auraId: number?)
	local current = hexed[model]
	if aura and not current then
		local root = rootOf(model)
		if not root then
			return
		end
		HighlightController.SetGlow(model, "PlutusHex", rgb(K.HexCoat), 0.74, rgb(K.HexMoteDeep))
		local tag = label(root, "-20%", rgb(K.HexMote), 0, 20)
		tag.StudsOffset = Vector3.new(0, 4.4, 0)
		local motes = riding(root, Vector3.new(0, -2.6, 0), 60, {
			Texture = SOFT,
			Color = ColorSequence.new(rgb(K.HexMote), rgb(K.HexMoteDeep)),
			Rate = 8,
			Lifetime = NumberRange.new(0.4, 0.6),
			Speed = NumberRange.new(1, 2),
			SpreadAngle = Vector2.new(60, 60),
			EmissionDirection = Enum.NormalId.Top,
			Size = sequence(0, 0.2, 1, 0),
		})
		hexed[model] = { Aura = auraId :: number, Label = tag, Motes = motes }
	elseif not aura and current then
		hexed[model] = nil
		HighlightController.SetGlow(model, "PlutusHex", nil)
		current.Label:Destroy()
		current.Motes.Enabled = false
	end
end

local function auraCreated(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster or not root then
		return
	end
	local radius = data.Radius
	local duration = data.Duration
	local aura: Aura = { Id = data.Id, Caster = caster, Duration = duration }
	auras[data.Id] = aura
	local scale = radius / 4.5
	local born = now()
	flash(root.Position + UP * 0.6, 0.3 * SCALE, 0.12, neon(K.Aura.Hem))
	glow(caster, "PlutusHexGlow", rgb(K.HexGlowPlutus), 0.87, rgb(K.Aura.Edge), duration)
	-- how far up the field stands: rises from flat in 0.23s, sinks back over its last 0.4s
	local function rise(): (number, number)
		local age = now() - born
		local up = backOut(math.min(age / 0.23, 1))
		local fade = 0
		local endAt = aura.Ended or (born + duration)
		local left = endAt - now()
		if left < 0.4 then
			local u = math.clamp(1 - left / 0.4, 0, 1)
			up *= 1 - u
			fade = u
		end
		return math.max(up, 0.01), fade
	end
	for _, name in AURA_PARTS do
		local part = mesh(name, neon(K.Aura[AURA_KEY[name]]), K.AuraTransparency[AURA_KEY[name]], NEON)
		local base = part.Transparency
		run({ part }, duration + 0.6, function()
			local up, fade = rise()
			part.Transparency = base + (1 - base) * fade
			return CFrame.new(feet(root) + UP * 0.03), scale, Vector3.new(1, AURA_STRETCH * up, 1)
		end, 0.001)
	end
	-- pulse rings every second
	for k = 0, math.floor(duration - 0.5) do
		later(k + 0.3, function()
			if auras[data.Id] ~= aura or aura.Ended then
				return
			end
			local part = mesh("PulseRing", neon(K.Aura.Pulse), 0.1, NEON)
			run({ part }, 0.73, function(t)
				return CFrame.new(feet(root) + UP * 0.05), 0.4 + (radius - 0.4) * sineOut(t)
			end, 0.5)
			local glowRing = mesh("PulseRing", neon(K.Aura.Wall), 0.35, NEON)
			run({ glowRing }, 0.9, function(t)
				return CFrame.new(feet(root) + UP * 0.04), 0.3 + (radius * 0.9 - 0.3) * sineOut(t)
			end, 0.6)
			floorBurst(feet(root), 3, 10)
		end)
	end
	-- motes rising off the wall
	local function mote()
		if auras[data.Id] ~= aura or aura.Ended or now() - born > duration - 0.3 then
			return
		end
		local a = math.random() * TAU
		local spot = feet(root) + Vector3.new(math.cos(a), 0, math.sin(a)) * radius + UP * 0.3
		local part = holder(CFrame.new(spot))
		emitter(part, {
			Texture = SOFT,
			Color = ColorSequence.new(if math.random() < 0.5 then rgb(K.HexMote) else rgb(K.HexMoteDeep)),
			Lifetime = NumberRange.new(0.47),
			Speed = NumberRange.new(rand(1, 1.7) * SCALE / 0.47),
			EmissionDirection = Enum.NormalId.Top,
			Drag = 2,
			Size = sequence(0, 0.25, 1, 0),
		}):Emit(1)
		expire(part, 0.8)
		later(0.1, mote)
	end
	later(0.2, mote)
	-- six gems burst out and orbit at the field's edge, dragging trails
	for i = 1, 6 do
		local gem = toon("Gem", rgb(K.Gems[GEM_ORDER[i]]))
		local tip = holder(CFrame.new(root.Position))
		trail(tip, 0.2 * SCALE * 0.6, 1.1 / 1.35, if i % 2 == 0 then K.TrailViolet else K.Trail)
		local phase = i / 6 * TAU
		run(gem, duration + 0.4, function()
			local age = now() - born
			local out = expoOut(math.min(age / 0.27, 1))
			local endAt = aura.Ended or (born + duration)
			local left = endAt - now()
			if left < 0.3 then
				out *= math.clamp(left / 0.3, 0, 1)
			end
			local a = phase + age * 1.35
			local at = feet(root) + Vector3.new(math.cos(a), 0, math.sin(a)) * radius * out + UP * 0.95 * SCALE
			tip.CFrame = CFrame.new(at)
			return CFrame.new(at) * CFrame.Angles(age * 2, age * 3, 0), 0.55 * SCALE * math.max(out, 0.3)
		end, 0.15)
		expire(tip, duration + 1.2)
	end
	-- the field's edge breathes particles: hex motes and sparkles rising off the rim, twinkles over its
	-- floor, all riding with him
	local rim = holder(CFrame.new(feet(root) + UP * 0.2))
	rim.Size = Vector3.new(radius * 2, 0.2, radius * 2)
	emitter(rim, {
		Texture = SOFT,
		Color = ColorSequence.new(rgb(K.HexMote), rgb(K.Aura.Wall)),
		Rate = 45,
		Shape = Enum.ParticleEmitterShape.Cylinder,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		EmissionDirection = Enum.NormalId.Top,
		Lifetime = NumberRange.new(0.6, 1),
		Speed = NumberRange.new(2.5, 4.5),
		Drag = 1.5,
		Size = sequence(0, 0.45, 0.6, 0.3, 1, 0),
		Transparency = sequence(0, 0.2, 1, 1),
	})
	emitter(rim, sparkleProps(35, VIOLET, 0.4, {
		Shape = Enum.ParticleEmitterShape.Cylinder,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(3, 6),
		Lifetime = NumberRange.new(0.4, 0.7),
		Acceleration = Vector3.new(0, 1, 0),
	}))
	emitter(rim, sparkleProps(25, SAPPHIRE, 0.3, {
		Shape = Enum.ParticleEmitterShape.Disc,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(0.3, 1),
		Lifetime = NumberRange.new(0.5, 0.9),
		Acceleration = Vector3.zero,
	}))
	animate(duration, function()
		if root.Parent then
			rim.CFrame = CFrame.new(feet(root) + UP * 0.2)
		end
	end, function()
		letFade(rim, 1.2)
	end)
	-- enemies inside glow violet with a -20% tag
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local done = auras[data.Id] ~= aura or aura.Ended ~= nil or now() - born > duration or not caster.Parent
		local team = caster:GetAttribute("TeamId")
		for _, model in CollectionService:GetTagged("Combatant") do
			if model ~= caster and model:IsA("Model") then
				local r = rootOf(model)
				local inside = not done and r ~= nil and alive(model) and model:GetAttribute("TeamId") ~= team
					and Vector3.new(r.Position.X - root.Position.X, 0, r.Position.Z - root.Position.Z).Magnitude <= radius
				local current = hexed[model]
				if inside and not current then
					setHexed(model, aura, data.Id)
				elseif not inside and current and current.Aura == data.Id then
					setHexed(model, nil)
				end
			end
		end
		if done then
			connection:Disconnect()
		end
	end)
end

local function auraEnded(data): boolean
	local aura = auras[data.Id]
	if not aura then
		return false
	end
	if not aura.Ended then
		aura.Ended = now() + 0.4
	end
	later(1, function()
		if auras[data.Id] == aura then
			auras[data.Id] = nil
		end
	end)
	return true
end

-- ======================================================================= Shatterquake (R)
local QUAKE_SPEED = 40

local function quakeCast(data)
	local root = rootOf(data.Caster)
	if not root then
		return
	end
	local d = flat(data.Direction)
	local duration = data.Duration
	-- the staff raised for the whole cast: crystal pours into its head, a glow swelling there, the ground
	-- in front of him glittering more and more
	gather(root, duration, 80)
	glints(staffHead(root, d) + UP * 0.6, 3, 3, 0.3)
	later(duration * 0.5, function()
		if root.Parent then
			flash(staffHead(root, flat(root.CFrame.LookVector)), 0.7, duration * 0.5, neon(SAPPHIRE[3]))
		end
	end)
	for k = 1, 4 do
		later(duration * k / 5, function()
			if root.Parent then
				local look = flat(root.CFrame.LookVector)
				floorBurst(feet(root) + look * (2 + k * 1.5), 2 + k, 6 + k * 3)
			end
		end)
	end
	-- the slam
	later(duration, function()
		if not root.Parent then
			return
		end
		local look = flat(root.CFrame.LookVector)
		local head = feet(root) + look * 1.3 * SCALE
		flash(head + UP * 0.3, 0.45 * SCALE, 0.12)
		shockwave(head, 2.5, 0.3, rgb(SAPPHIRE[2]))
		dust(head, 2.2, 6)
		grit(head + UP * 0.3, 6, 6, 0.4)
	end)
end

-- One spike of the break: a crystal bursting out of the floor at `spot`, leaning along `lean`, `height`
-- studs tall, holding for `holdTime` and then sinking back into chips.
local function quakeSpike(spot: Vector3, lean: Vector3, height: number, width: number, palette: { { number } }, holdTime: number)
	local parts = crystalPiece("Crystal", palette, if math.random() < 0.3 then 3 else 2)
	run(parts, holdTime + 0.3, function(_, age)
		local grow = backOut(math.min(age / 0.11, 1))
		local sink = if age > holdTime then math.min((age - holdTime) / 0.25, 1) else 0
		local h = math.max(height * grow * (1 - sink * sink), 0.01)
		return pointing(spot - UP * 0.15, lean), 1, Vector3.new(width, h, width)
	end, 0.25)
	later(holdTime + 0.05, function()
		chips(spot + UP * height * 0.4, 3, 6, 0.35, 5)
	end)
end

local function quakeBreak(data)
	local d = flat(data.Direction)
	local origin = ground(data.Origin)
	local range = data.Range
	local half = math.rad(data.Angle / 2)
	shake(origin, 0.4, 0.35)
	hitStop(0.04)
	local rows = math.floor((range - 1) / 1.1) + 1
	local row = 0
	local distance = 1.1
	while distance <= range do
		row += 1
		local rowDistance = distance
		local share = row / rows -- 0 near him .. 1 at the far end
		local delay = rowDistance / QUAKE_SPEED
		local arc = 2 * rowDistance * math.sin(half)
		local count = math.max(1, math.floor(arc / 0.95 + 0.5))
		local holdTime = 0.95 - 0.25 * share
		later(delay, function()
			for k = 1, count do
				local a = if count == 1 then 0 else -half + 2 * half * (k - 0.5) / count
				local dir = CFrame.Angles(0, a + rand(-0.06, 0.06), 0):VectorToWorldSpace(d)
				local spot = origin + dir * (rowDistance + rand(-0.3, 0.3))
				local side = dir:Cross(UP) * rand(-0.25, 0.25)
				local lean = (UP + dir * rand(0.35, 0.65) + side).Unit
				local height = rand(1.1, 1.9) * (0.85 + 0.5 * share) * SCALE * 0.7
				local width = rand(2.2, 2.9)
				quakeSpike(spot, lean, height, width, crystalOf(k + row), holdTime)
				-- a small cracked slab heaved up beside every other spike
				if (k + row) % 2 == 0 then
					local slabSpot = spot - dir * 0.5 + dir:Cross(UP) * 0.5
					local yaw = CFrame.lookAt(slabSpot, slabSpot + dir) * CFrame.Angles(0, rand(-0.6, 0.6), 0)
					local parts = toon(if k % 2 == 0 then "Slab" else "Slab2", rgb(STONE[if k % 3 == 0 then 3 else 2]))
					local s = rand(0.8, 1.1) * SCALE
					local tilt = math.rad(rand(15, 30))
					run(parts, holdTime + 0.5, function(_, age)
						local heave = backOut(math.min(age / 0.1, 1))
						local settle = if age > holdTime then math.min((age - holdTime) / 0.4, 1) else 0
						return yaw * CFrame.new(0, 0.1 * heave * (1 - settle), 0) * CFrame.Angles(tilt * heave * (1 - settle), 0, 0), s
					end, 0.4)
				end
			end
			-- the break's front: crystal sparkles and dust thrown up along the row
			local mid = origin + d * rowDistance
			floorBurst(mid, 4 + rowDistance * 0.4, 6 + count * 2)
			dust(mid, 1.4 + rowDistance * 0.12, 2 + math.floor(count / 2))
		end)
		distance += 1.1
	end
	-- a shockwave and the ring of the slam at his feet
	shockwave(origin + d * 1.5, 3, 0.35, rgb(SAPPHIRE[2]))
	for _, target in data.Hits or {} do
		local hitRoot = rootOf(target)
		if hitRoot then
			local reach = Vector3.new(hitRoot.Position.X - origin.X, 0, hitRoot.Position.Z - origin.Z).Magnitude
			later(reach / QUAKE_SPEED, function()
				flash(hitRoot.Position + UP * 0.3, 0.4 * SCALE, 0.1)
				faceRing(hitRoot.Position, neon(K.Ring), 0.3, 1 * SCALE, 0.22)
				sparks(hitRoot.Position, 12, 12, 0.5, rgb(SAPPHIRE[2]))
			end)
		end
	end
end

-- Crystal climbs the target: 5 bands from the feet up, one every ~0.36s, each with two small spikes.
type Encased = { Pieces: { Piece }, Token: number, Saved: { [Instance]: { any } }?, Frozen: RBXScriptConnection?, Label: BillboardGui? }
local encased: { [Model]: Encased } = setmetatable({}, { __mode = "k" }) :: any
local BAND_SCALE = SCALE * 1.45
-- character parts that are not the body (the floor ring, the crest plate): left as they are
local NOT_BODY = { HumanoidRootPart = true, CombatantRing = true, ChampionCrest = true }

local function crystallizing(data)
	local target: Model? = data.Target
	local root = rootOf(target)
	if not target or not root then
		return
	end
	local entry = encased[target] or { Pieces = {}, Token = 0 }
	encased[target] = entry
	entry.Token += 1
	local token = entry.Token
	local duration = data.Duration or 2
	local step = duration / 5.5
	for i = 1, 5 do
		later(step * (i - 1), function()
			if encased[target] ~= entry or entry.Token ~= token or not alive(target) then
				return
			end
			local height = -2.8 + (i - 0.5) * 0.95
			local palette = crystalOf(i)
			local parts = crystalPiece("Band", palette)
			local spin = math.random() * TAU
			local piece = run(parts, duration - step * (i - 1) + 2.2, function(_, age)
				local grow = backOut(math.min(age / 0.12, 1))
				local base = root.Position * Vector3.new(1, 0, 1) + Vector3.new(0, root.Position.Y + height, 0)
				return CFrame.new(base) * CFrame.Angles(0, spin, 0), BAND_SCALE, Vector3.new(grow, math.max(grow, 0.2) * 0.55, grow)
			end, 0.1)
			table.insert(entry.Pieces, piece)
			for k = 1, 2 do
				local a = spin + k * math.pi + rand(-0.4, 0.4)
				local outward = Vector3.new(math.cos(a), 0, math.sin(a))
				local cparts = crystalPiece("Crystal", crystalOf(i + k))
				local spike = run(cparts, duration - step * (i - 1) + 2.2, function(_, age)
					local grow = backOut(math.min(age / 0.12, 1))
					local base = root.Position * Vector3.new(1, 0, 1) + Vector3.new(0, root.Position.Y + height, 0) + outward * 0.85
					return pointing(base, (outward + UP * 0.6).Unit), 1, Vector3.new(0.5, 0.55 * grow + 0.01, 0.5) * SCALE
				end, 0.1)
				table.insert(entry.Pieces, spike)
			end
			glints(root.Position + UP * height, 2, 3, 0.25)
		end)
	end
	-- if it ends without a petrify (cleansed), the bands fade away
	later(duration + 0.4, function()
		if encased[target] == entry and entry.Token == token and not entry.Saved then
			for _, piece in entry.Pieces do
				fadeOut(piece, 0.3)
			end
			encased[target] = nil
		end
	end)
end

-- Turned to crystal: the bands vanish into a crystal shell over the whole body until the petrify ends.
local function petrified(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local entry = encased[target] or { Pieces = {}, Token = 0 }
	encased[target] = entry
	for _, piece in entry.Pieces do
		piece.Gone = true
	end
	entry.Pieces = {}
	if not entry.Saved then
		local saved = {}
		for _, part in target:GetDescendants() do
			if part:IsA("BasePart") and not NOT_BODY[part.Name] and part.Transparency < 1 then
				saved[part] = { part.Color, part.Material, part.Reflectance }
				part.Color = rgb(SAPPHIRE[2])
				part.Material = Enum.Material.Ice
				part.Reflectance = 0.15
			end
		end
		entry.Saved = saved
		local humanoid = target:FindFirstChildOfClass("Humanoid")
		local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
		entry.Frozen = RunService.Heartbeat:Connect(function()
			if animator then
				for _, track in animator:GetPlayingAnimationTracks() do
					track:AdjustSpeed(0)
				end
			end
		end)
	end
	HighlightController.SetGlow(target, "PlutusCrystal", rgb(SAPPHIRE[3]), 0.7, rgb(SAPPHIRE[3]))
	local at = root.Position
	flash(at + UP * 0.4, 0.42 * SCALE, 0.12)
	faceRing(at, neon(K.Ring), 0.4, 1.2 * SCALE, 0.25)
	chips(at + UP, 8, 7, 0.35, 6)
	glints(at + UP, 5, 5, 0.3)
	shake(at, 0.12, 0.15)
	-- four spikes jut from the shell
	for i = 1, 4 do
		local a = i / 4 * TAU + 0.4
		local outward = Vector3.new(math.cos(a), 0, math.sin(a))
		local h = -1.6 + i * 0.9
		local parts = crystalPiece("Crystal", crystalOf(i))
		local piece = run(parts, duration + 0.3, function(_, age)
			local grow = backOut(math.min(age / 0.1, 1))
			return pointing(root.Position + UP * h + outward * 0.8, (outward + UP * 0.5).Unit), 1, Vector3.new(0.6, 0.9 * grow + 0.01, 0.6) * SCALE
		end, 0.15)
		table.insert(entry.Pieces, piece)
	end
	entry.Label = label(root, "PETRIFIED", rgb(SAPPHIRE[3]), 0, 22)
	-- the shell comes off when the status clears
	local connection
	connection = target:GetAttributeChangedSignal("Status_Petrified"):Connect(function()
		if target:GetAttribute("Status_Petrified") ~= nil then
			return
		end
		connection:Disconnect()
		if encased[target] ~= entry then
			return
		end
		encased[target] = nil
		if entry.Frozen then
			entry.Frozen:Disconnect()
		end
		for part, look in entry.Saved or {} do
			if part.Parent then
				part.Color, part.Material, part.Reflectance = look[1], look[2], look[3]
			end
		end
		if target.Parent then
			HighlightController.SetGlow(target, "PlutusCrystal", nil)
			local humanoid = target:FindFirstChildOfClass("Humanoid")
			local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
			if animator then
				for _, track in animator:GetPlayingAnimationTracks() do
					track:AdjustSpeed(1)
				end
			end
		end
		for _, piece in entry.Pieces do
			piece.Gone = true
		end
		if entry.Label then
			entry.Label:Destroy()
		end
		local r = rootOf(target)
		if r then
			chips(r.Position + UP, 14, 9, 0.4, 7)
			glints(r.Position + UP, 6, 6, 0.3)
			flash(r.Position + UP * 0.4, 0.35 * SCALE, 0.1)
		end
	end)
end

-- ======================================================================= events
local function fromPlutus(data): boolean
	return isPlutus(data.Source)
end

-- Draws the event if it is one of Plutus'; returns true when it replaces the generic effect.
function PlutusFx.Handle(kind: string, data): boolean
	if kind == "ConeStrike" then
		if data.AbilityId == "CovetousStaff" then
			cleave(data)
			return true
		elseif data.AbilityId == "Shatterquake" then
			quakeBreak(data)
			return true
		end
	elseif kind == "Dash" and data.AbilityId == "CovetousStaff" then
		pierce(data)
		return true
	elseif kind == "DashCollided" and data.AbilityId == "CovetousStaff" then
		pierceHit(data)
		local lance = data.Caster and lances[data.Caster]
		if lance then
			later(0.17, lance.Burst)
		end
		return true
	elseif kind == "CastStarted" and data.AbilityId == "Shatterquake" then
		quakeCast(data)
		return false -- the generic cast bar and cone telegraph still show
	elseif kind == "CastStarted" and data.AbilityId == "CrystalBarrage" then
		barrageWindUp(data)
		return false
	elseif kind == "CastStarted" and data.AbilityId == "CrystalBulwark" then
		local root = rootOf(data.Caster)
		if root then
			gather(root, data.Duration, 60)
		end
		return false
	elseif kind == "ChannelStarted" and data.AbilityId == "CrystalBarrage" then
		channelStarted(data)
		return true
	elseif kind == "ProjectileSpawned" and data.AbilityId == "CrystalBarrage" then
		shotSpawned(data)
		return true
	elseif kind == "ProjectileEnded" then
		if shotEnded(data) then
			return true
		end
		if data.Reason == "Wall" and data.Position then
			wallStruck(data.Position)
		end
	elseif kind == "MarkStacks" and (data.AbilityId == "CrystalBarrage" or (data.AbilityId == nil and fromPlutus(data))) then
		markStacks(data)
		return true
	elseif kind == "BurrowStarted" then
		burrowStarted(data)
		return true
	elseif kind == "BurrowSurfacing" then
		burrowSurfacing(data)
		return true
	elseif kind == "BurrowSurfaced" then
		burrowSurfaced(data)
		return true
	elseif kind == "WallRaised" then
		wallRaised(data)
		return true
	elseif kind == "WallLowered" then
		wallLowered(data)
		return true
	elseif kind == "ZoneCreated" and data.AbilityId == "AvariceAura" then
		auraCreated(data)
		return true
	elseif kind == "ZoneEnded" then
		return auraEnded(data)
	elseif kind == "Crystallizing" then
		crystallizing(data)
		return true
	elseif kind == "StatusApplied" and data.Status == "Petrified" and data.Target and encased[data.Target] then
		petrified(data.Target, data.Duration or 1.5)
		return true
	elseif kind == "PetrifyEnded" and data.Target and encased[data.Target] then
		return true -- the shell shatters when Status_Petrified clears
	elseif kind == "Death" and data.Target then
		local entry = marked[data.Target]
		if entry then
			clearMark(data.Target, false)
		end
		setHexed(data.Target, nil)
		for _, key in { "PlutusStun", "PlutusShield", "PlutusHexGlow" } do
			unglow(data.Target, key)
		end
		if burrowing[data.Target] then
			burrowing[data.Target] += 1
			setHidden(data.Target, 0)
		end
	end
	return false
end

-- The effect clock: timers and pieces advance each frame by the frame time * TimeScale (and hold still
-- during hit-stop), so effects can be frozen (TimeScale 0) and stepped (Advance) to inspect them.
PlutusFx.TimeScale = 1

local function step(dt: number)
	if hold > 0 then
		hold -= dt
		return
	end
	clock += dt
	local i = 1
	while i <= #timers do
		local timer = timers[i]
		if clock >= timer.At then
			table.remove(timers, i)
			task.spawn(timer.Fn, table.unpack(timer.Args, 1, timer.Args.n))
		else
			i += 1
		end
	end
	stepPieces()
end

RunService.RenderStepped:Connect(function(dt)
	if PlutusFx.TimeScale > 0 then
		step(dt * PlutusFx.TimeScale)
	end
end)

-- Steps the effect clock by `seconds` in 1/60 s steps (for inspecting frozen effects).
function PlutusFx.Advance(seconds: number)
	for _ = 1, math.max(math.round(seconds * 60), 1) do
		step(1 / 60)
	end
end

local _ = Players
return PlutusFx
