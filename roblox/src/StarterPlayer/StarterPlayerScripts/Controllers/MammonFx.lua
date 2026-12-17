-- Mammon's kit in the Myth toon style (ArenaVFX/MammonToon: README.md has each ability frame by frame,
-- sheets/ the reference renders), built from MammonToonMeshes (MamFx_<Name>, export_mammon_toon.py) and
-- the ring borrowed from LioraMeshes. The README's style rules: hard colour bands, no gradients (band
-- meshes; B3 and white glow in Neon, the colour bands are Neon at 0.1-0.2 transparency, anything dark is
-- SmoothPlastic); oil black behind the gold; white flashes smaller than a body; nothing pops off (every
-- piece fades out over the last third of its life, motion eases out); statuses tint the target's own
-- body (HighlightController.SetGlow), never a plain oval.
--
-- EffectsController hands every combat event to Handle first, which returns true for the events it
-- draws in place of the generic effects.
--   Gilded Rend (LMB)        ConeStrike: the crescent (stages S0..S3, alternating sides) over its
--                            oil-black backing, sparks off the rim; on each hit a small pop, a gold
--                            ring, sparks, coins.
--   Alchemist's Gamble (RMB) CastStarted: the picker plate over his head, the selector hopping and
--                            slowing. GambleThrown: it lands on the pick, which flashes, and the flask is
--                            lobbed. GambleLanded: it shatters into crimson blast puffs and a scorch, a
--                            lingering mint poison cloud, or frost and an ice patch; Toxin and the slow
--                            tint the body (green, cold blue), bubbles rising or ice crusting the feet.
--   Coin Rush (SPACE)        Dash: an oil splat and droplets kicked up, a gold ring, a gold-white smear
--                            trailing him, outlined afterimages (gold, violet) along the path, a bundle of
--                            speed streaks, coins shaken loose, skid dust.
--   Midas Hoard (Q)          StatueStarted: gold climbs him onto a gold pedestal; heal rings climb him
--                            and coins spiral in while motes drift up; hits spark off the gold.
--                            StatueBurst: a body-sized flash, gold puffs, two rings, shards, coins, drips.
--   Black Tithe (E)          OilThrown: a glob lobbed, stretched along its flight. OilPoolCreated: a
--                            black puddle with a violet rim and sheen swirls, bubbles blooping; Oiled
--                            targets go black with a violet edge, dripping, a swirl at their feet.
--                            OilPoolEnded: it dries up, or bursts into flame when ignited.
--   Gilded Pyre (R)          CastStarted: fire flickers in his hands, the blast's ring fills. AreaImpact:
--                            a flash, a ring of flame cards racing out over an ember line, torn smoke, a
--                            scorch. Ignited: the target goes up in a column of flame and keeps burning,
--                            an ember pop every second.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local MAMMON = require(script.Parent.MammonToonMeshes)
local LIORA_MESHES = require(script.Parent.LioraMeshes)
local MeshLibrary = require(script.Parent.MeshLibrary)
local HighlightController = require(script.Parent.HighlightController)

local MammonFx = {}
-- False when some meshes could not be loaded; EffectsController then keeps the generic effects.
MammonFx.Ready = false

-- The anime layer's sprites (white; tinted by each emitter), shared with MarenFx.
local SPARKLE = "rbxassetid://139504827476109" -- four-point star
local SOFT = "rbxassetid://111795129603891" -- soft round glow
local STREAK = "rbxassetid://139144218791860" -- speed line, long along its width
local STREAK_SQUASH = NumberSequence.new(-2)
local STREAK_LENGTH = 4.8
local SHOCK = "rbxassetid://134389549587360" -- shockwave ring
local TRAIL = "rbxassetid://79626073838039" -- trail strip

local UP = Vector3.yAxis
local TAU = math.pi * 2
local GRAVITY = 22
local NEON, LIT = Enum.Material.Neon, Enum.Material.SmoothPlastic
local FLOOR_Y = Config.Arena.FloorY
-- The Blender kit's stand-in is 2.5 studs tall; a Roblox character about 5.
local SCALE = 2

-- ======================================================================= colour
-- Neon brightens what it is given steeply (measured in the arena, input -> rendered: 40 -> 8, 60 -> 32,
-- 80 -> 82, 100 -> 146, 120 -> 198, 140 -> 241, 160+ -> 255), so Neon colours go through its inverse
-- (at 0.86 of the Blender colour, as for Maren) to render as the Blender kit's.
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

local K = MAMMON.Colors
local WHITE = Color3.new(1, 1, 1)
local INK = rgb(K.Ink)
local SLASH_INK = rgb(K.SlashInk)
local VIOLET = { 173, 110, 226 }
local GOLD_DARK, GOLD, GOLD_LIGHT = K.Gold[1], K.Gold[2], K.Gold[3]
local GOLD_SPRITE = rgb(GOLD)
local OIL = rgb(K.Oil)
local EMBER = Color3.fromRGB(255, 150, 60)
local DUST = Color3.fromRGB(150, 128, 104)
local SMOKE = Color3.fromRGB(46, 38, 40)
local POTION_KEY = { Explosion = "Explosion", Poison = "Poison", Slow = "Slow" }
-- the picker's flask icons (muted, as on the plate in sheet_gambleui.png)
local POTION_UI = { Explosion = Color3.fromRGB(205, 92, 70), Poison = Color3.fromRGB(96, 165, 110), Slow = Color3.fromRGB(105, 150, 195) }
local ORDER = { "Explosion", "Poison", "Slow" }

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

function MammonFx.Init(parent: Instance)
	folder = parent
	local own, ownReady = MeshLibrary.Load("MamFx_", MAMMON.Meshes)
	local ring, ringReady = MeshLibrary.Load("LioraFx_", { Ring = LIORA_MESHES.Ring })
	templates = own
	templates.Ring = ring.Ring
	for name, data in MAMMON.Meshes do
		offsets[name] = data.O
	end
	offsets.Ring = LIORA_MESHES.Ring.O
	MammonFx.Ready = ownReady and ringReady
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

-- A lit toon piece and its outline.
local function toon(name: string, color: Color3, material: Enum.Material?, transparency: number?): { MeshPart }
	return { mesh(name, color, transparency or 0, material), ink(name) }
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

-- A plain anchored part that touches nothing (dashes of a ring, slabs, crack lines).
local function plainPart(color: Color3, material: Enum.Material): Part
	local part = Instance.new("Part")
	part.Name = "MammonFx"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Color = color
	part.Material = material
	part.Parent = folder
	return part
end

local function holder(cframe: CFrame): Part
	local part = Instance.new("Part")
	part.Name = "MammonFx"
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

-- A frame at `at` whose +Z faces the camera, kept upright: for the flat cards (flames, shards). From the
-- high game camera a card turned only about Y is seen nearly edge-on, so it leans back to face it.
local function facingCamera(at: Vector3): CFrame
	local toCamera = (cameraPosition(at) - at).Unit
	return CFrame.lookAt(at, at - toCamera, UP)
end

local function rootOf(model: Model?): BasePart?
	return model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function alive(model: Model?): boolean
	return model ~= nil and model.Parent ~= nil and (model:GetAttribute("Health") or 0) > 0
end

-- ======================================================================= pieces
-- Every solid piece runs through here: fn(t, age) gives its frame, scale and stretch each frame, and it
-- fades out (its Transparency to 1) over the last `fade` of its life, then is removed.
type Piece = { Parts: { MeshPart }, Base: { number }, Born: number, Life: number, Fade: number, Fn: (number, number) -> (CFrame, number, Vector3?) }
local pieces: { Piece } = {}

local function run(parts: { MeshPart }, life: number, fn: (number, number) -> (CFrame, number, Vector3?), fade: number?)
	local base = {}
	for i, p in parts do
		base[i] = p.Transparency
	end
	local piece = { Parts = parts, Base = base, Born = now(), Life = life, Fade = fade or 0.35, Fn = fn }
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
		if t >= 1 or not piece.Parts[1].Parent then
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
		local floor = FLOOR_Y + 0.08
		if g > 0 and position.Y < floor then
			position = Vector3.new(position.X, floor, position.Z)
			v = Vector3.new(v.X * 0.35, 0, v.Z * 0.35)
			spin *= 0.8
		end
		local grow = if t < 0.12 then 0.5 + 0.5 * t / 0.12 else 1
		local frame = if align and v.Magnitude > 0.5
			then CFrame.lookAt(position, position + v)
			else CFrame.new(position) * turn * CFrame.Angles(spin.X * age, spin.Y * age, spin.Z * age)
		return frame, scale * grow
	end)
end

-- A toon puff hurled from `from` to `to` (exponential ease out), popping in past full size (Back Out),
-- drifting on and shrinking away at the end.
local function puff(color: Color3, from: Vector3, to: Vector3, life: number, size: number, drift: Vector3?, material: Enum.Material?)
	local parts = toon("Puff", color, material)
	local spin = CFrame.Angles(rand(-0.5, 0.5), math.random() * TAU, rand(-0.5, 0.5))
	local d = drift or Vector3.zero
	run(parts, life, function(t)
		local at = from:Lerp(to, expoOut(math.min(t / 0.4, 1))) + d * t
		local s = if t < 0.25 then backOut(t / 0.25) elseif t < 0.7 then 1 else 1 - 0.6 * (t - 0.7) / 0.3
		return CFrame.new(at) * spin * CFrame.Angles(0, t * 0.8, 0), size * s
	end)
end

local function coin(from: Vector3, velocity: Vector3, life: number?)
	fling(toon("Coin", rgb(K.Coin)), from, velocity, life or rand(0.8, 1.1), rand(0.2, 0.28))
end

local function coins(at: Vector3, count: number, speed: number, up: number)
	for _ = 1, count do
		coin(at, around() * rand(speed * 0.4, speed) + UP * rand(up * 0.6, up))
	end
end

-- Gold, glass or ice shards (the flat Shard card), flung out spinning.
local function shards(at: Vector3, count: number, color: Color3, material: Enum.Material, transparency: number, speed: number, size: number)
	for _ = 1, count do
		local part = mesh("Shard", color, transparency, material)
		fling({ part }, at, around() * rand(speed * 0.4, speed) + UP * rand(3, 8), rand(0.45, 0.7), size * rand(0.7, 1.2))
	end
end

-- The scale that makes the borrowed Ring (a torus) 1 stud in radius; stretch it by (r, thickness, r).
local function ringUnit(): number
	return 2 / templates.Ring.Size.X
end

-- A ring (torus) growing from r0 to r1 studs, thinning and fading; frame's Y axis is the ring's axis.
local function ring(frame: CFrame, color: Color3, r0: number, r1: number, life: number, thick: number?)
	local part = mesh("Ring", color, 0.05, NEON)
	local depth = thick or 1
	run({ part }, life, function(t)
		local r = r0 + (r1 - r0) * expoOut(t)
		return frame, ringUnit(), Vector3.new(r, depth * (1 - 0.6 * t), r)
	end, 0.5)
end

-- A ring lying on the floor at `at`.
local function floorRing(at: Vector3, color: Color3, r0: number, r1: number, life: number, thick: number?)
	ring(CFrame.new(ground(at, 0.08)), color, r0, r1, life, thick)
end

-- A ring standing up facing the camera at `at`.
local function faceRing(at: Vector3, color: Color3, r0: number, r1: number, life: number)
	ring(CFrame.lookAt(at, cameraPosition(at)) * CFrame.Angles(math.rad(90), 0, 0), color, r0, r1, life, 0.6)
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

-- Four-point star sparks thrown out of `at`, slowing, twinkling out.
local function sparks(at: Vector3, count: number, speed: number, size: number, color: Color3?)
	local part = holder(CFrame.new(at))
	emitter(part, {
		Texture = SPARKLE,
		Color = ColorSequence.new(WHITE, color or GOLD_SPRITE),
		Lifetime = NumberRange.new(0.3, 0.55),
		Speed = NumberRange.new(speed * 0.35, speed),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 4,
		Acceleration = Vector3.new(0, -8, 0),
		Size = sequence(0, size * 0.4, 0.15, size, 1, 0),
	}):Emit(count)
	expire(part, 1)
end

-- A soft glowing pop at `at`, `size` studs across (white pops stay smaller than a body).
local function pop(at: Vector3, size: number, life: number, color: Color3?)
	local part = holder(CFrame.new(at))
	emitter(part, {
		Texture = SOFT,
		Color = ColorSequence.new(color or WHITE),
		Lifetime = NumberRange.new(life),
		Speed = NumberRange.new(0),
		Size = sequence(0, size * 0.4, 0.25, size * 0.5, 1, size * 0.55),
		Transparency = sequence(0, 0, 0.4, 0.2, 1, 1),
	}):Emit(1)
	expire(part, life + 0.1)
end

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
		Size = sequence(0, radius * 0.15, 0.35, radius * 1.05, 1, radius * 1.25),
		Transparency = sequence(0, 0, 0.5, 0.2, 1, 1),
	}):Emit(1)
	expire(part, life + 0.1)
end

-- Speed streaks flying along `direction` from `count` points spread across `width` round `at`.
local function streaks(at: Vector3, direction: Vector3, count: number, width: number, length: number, color: Color3?)
	local d = flat(direction)
	local across = d:Cross(UP)
	for _ = 1, count do
		local from = at + across * rand(-width, width) + UP * rand(0.6, 3.6)
		local part = holder(CFrame.lookAt(from, from + d))
		emitter(part, {
			Texture = STREAK,
			Color = ColorSequence.new(WHITE, color or GOLD_SPRITE),
			Orientation = Enum.ParticleOrientation.VelocityParallel,
			EmissionDirection = Enum.NormalId.Front,
			Speed = NumberRange.new(18, 26),
			Lifetime = NumberRange.new(0.14, 0.22),
			Drag = 3,
			Squash = STREAK_SQUASH,
			Size = sequence(0, length / STREAK_LENGTH * 0.5, 0.2, length / STREAK_LENGTH, 1, 0),
		}):Emit(1)
		expire(part, 0.6)
	end
end

-- A steady emitter on an attachment riding with `root` for `duration` (bubbles, drips, motes, ash).
local function riding(root: BasePart, offset: Vector3, duration: number, props: { [string]: any })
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

-- Flame sprites: soft blobs born white-hot, burning yellow to orange to a dark red as they rise and
-- shrink, licking upward. `size` is their width in studs, `rate` a second; extra props override.
local FIRE_COLOR = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 246, 210)),
	ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 200, 70)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(245, 100, 30)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(130, 30, 12)),
})
local function fireProps(rate: number, size: number, extra: { [string]: any }?): { [string]: any }
	local props: { [string]: any } = {
		Texture = SOFT,
		Color = FIRE_COLOR,
		LightEmission = 0.85,
		Brightness = 2,
		Rate = rate,
		Lifetime = NumberRange.new(0.3, 0.55),
		Speed = NumberRange.new(2, 5),
		SpreadAngle = Vector2.new(18, 18),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, 7, 0),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-90, 90),
		Size = sequence(0, size * 0.55, 0.3, size, 1, size * 0.15),
		Transparency = sequence(0, 0.15, 0.6, 0.35, 1, 1),
	}
	for key, value in extra or {} do
		props[key] = value
	end
	return props
end

-- Embers: little orange sparks streaming up off a fire.
local function emberProps(rate: number, extra: { [string]: any }?): { [string]: any }
	local props: { [string]: any } = {
		Texture = SPARKLE,
		Color = ColorSequence.new(Color3.fromRGB(255, 236, 160), EMBER),
		Rate = rate,
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(4, 9),
		SpreadAngle = Vector2.new(30, 30),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, 4, 0),
		Drag = 1.5,
		Size = sequence(0, 0.22, 1, 0),
	}
	for key, value in extra or {} do
		props[key] = value
	end
	return props
end

-- Fire burning over a patch of floor for `life`: flames over a disc of `radius`, embers rising.
local function fireDisc(at: Vector3, radius: number, life: number, rate: number)
	local part = holder(CFrame.new(ground(at, 0.2)))
	part.Size = Vector3.new(radius * 2, 0.2, radius * 2)
	local flames = emitter(part, fireProps(rate, 1.3, { Shape = Enum.ParticleEmitterShape.Disc, ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume }))
	local embers = emitter(part, emberProps(rate * 0.3, { Shape = Enum.ParticleEmitterShape.Disc }))
	later(life, function()
		flames.Enabled = false
		embers.Enabled = false
	end)
	expire(part, life + 1.2)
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

RunService:BindToRenderStep("MammonFxShake" .. HttpService:GenerateGUID(false), Enum.RenderPriority.Camera.Value + 5, function()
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
-- Tints `model`'s body for `duration` (a newer glow with the same key takes over its timer).
local glowTokens: { [Model]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any
local function glow(model: Model, key: string, fill: Color3, fillTransparency: number, outline: Color3, duration: number)
	local tokens = glowTokens[model] or {}
	glowTokens[model] = tokens
	local token = (tokens[key] or 0) + 1
	tokens[key] = token
	HighlightController.SetGlow(model, key, fill, fillTransparency, outline)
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

-- A ghost of `model` left where it stands: a faint fill and a bright outline in `color`, fading.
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
	-- The copy is scenery: without its tags and attributes, nothing (health bars, camera, aim) takes it
	-- for a combatant.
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
				d.Transparency = 0.82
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
	edge.FillTransparency = 0.88
	edge.OutlineColor = color:Lerp(WHITE, 0.35)
	edge.OutlineTransparency = 0
	edge.DepthMode = Enum.HighlightDepthMode.Occluded
	edge.Parent = copy
	copy.Parent = folder
	animate(life, function(t)
		local fade = if t > 0.5 then (t - 0.5) / 0.5 else 0
		for _, p in parts do
			p.Transparency = 0.82 + 0.18 * fade
		end
		edge.OutlineTransparency = fade
		edge.FillTransparency = 0.88 + 0.12 * fade
	end, function()
		copy:Destroy()
	end)
end

-- ======================================================================= Gilded Rend (LMB)
local SLASH_Y = 1.25 -- the crescent's height above his feet in the kit
local SLASH_BANDS = {
	{ Color = rgb(K.Slash[1]), Material = LIT, Transparency = 0 },
	{ Color = neon(K.Slash[2]), Material = NEON, Transparency = 0.15 },
	{ Color = neon(K.Slash[3]), Material = NEON, Transparency = 0.1 },
	{ Color = neon(K.Slash[4]), Material = NEON, Transparency = 0 },
}
local SLASH_SIZE = 1.2 -- the crescent drawn 1.2x the kit's
local STAGE_TIME = 1 / 54 -- each stage shows for a little over half a frame of the 30 fps reference: a quick slash
local swingSide: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

-- The violet sheen along its back edge: a copy of the backing a little wider and just below it.
local RIM_STRETCH = Vector3.new(1.05, 0.98, 1.05)

-- A stage's parts (the backing and its bands), and its violet rim.
local function slashStage(stage: number): ({ MeshPart }, MeshPart)
	local parts = {}
	local rim = mesh("SlashS" .. stage .. "Ink", neon(VIOLET), 0.2, NEON)
	table.insert(parts, mesh("SlashS" .. stage .. "Ink", SLASH_INK, 0, LIT))
	for band = 0, 3 do
		local name = "SlashS" .. stage .. "B" .. band
		if templates[name] then
			local look = SLASH_BANDS[band + 1]
			table.insert(parts, mesh(name, look.Color, look.Transparency, look.Material))
		end
	end
	return parts, rim
end

local function hitSpark(at: Vector3)
	pop(at, 2.2, 0.14)
	faceRing(at, neon(GOLD), 0.3, 1.5, 0.22)
	sparks(at, 6, 12, 0.55)
	coins(at, 3, 4, 7)
end

local function rendDash(data)
	local caster: Model? = data.Caster
	if not caster then
		return
	end
	local d = flat(data.To - data.From)
	afterimage(caster, rgb(GOLD), 0.15)
	streaks(data.From - d * 0.5, d, 3, 0.8, 2.4)
	puff(DUST, ground(data.From, 0.3), ground(data.From, 0.5) - d * 0.8, 0.35, 0.35, UP * 0.4)
end

local function rendSlash(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster or not root then
		return
	end
	local side = -(swingSide[caster] or -1)
	swingSide[caster] = side
	local d = flat(data.Direction)
	-- the crescent's drawn size is fixed (the cleave's hitbox reaches a little past it, so hits at its tip land)
	local scale = SCALE * SLASH_SIZE
	-- locked to him: every frame it is placed at his feet, facing the swing's direction
	local function frame(): CFrame
		local feet = ground(root.Position)
		local f = CFrame.lookAt(feet, feet + d)
		if side < 0 then
			-- the return swing: the flat crescent turned over about his forward axis (a mirror)
			local pivot = CFrame.new(0, SLASH_Y * scale, 0)
			f = f * pivot * CFrame.Angles(0, 0, math.pi) * pivot:Inverse()
		end
		return f
	end
	for stage = 0, 3 do
		later(stage * STAGE_TIME, function()
			local parts, rim = slashStage(stage)
			-- stages 0-2 show for one step each; the last lingers and fades
			local life = if stage < 3 then STAGE_TIME else STAGE_TIME * 5.6
			local fade = if stage < 3 then 0.01 else 1
			run(parts, life, function(t)
				return frame(), scale * (1 + (if stage == 3 then 0.04 * t else 0))
			end, fade)
			run({ rim }, life, function(t)
				return frame(), scale * (1 + (if stage == 3 then 0.04 * t else 0)), RIM_STRETCH
			end, fade)
		end)
	end
	-- sparks flung off the rim along the swing (in the crescent's own frame, so they follow its side)
	for i = 0, 8 do
		local a = 1.5 - 3 * i / 8
		local r = 2.7 * scale
		local point = Vector3.new(-math.sin(a) * r, SLASH_Y * scale, -(math.cos(a) * r + 0.3 * scale))
		later(i / 8 * 3 * STAGE_TIME, function()
			sparks(frame():PointToWorldSpace(point), 1, 8, 0.45)
		end)
	end
	for _, target in data.Hits or {} do
		local hitRoot = rootOf(target)
		if hitRoot then
			hitSpark(hitRoot.Position + UP * 0.4 - d * 0.6)
		end
	end
end

-- ======================================================================= Alchemist's Gamble (RMB)
type Picker = { Gui: BillboardGui, Slots: { { Frame: Frame, Scale: UIScale } }, Selector: Frame, Token: number }
local pickers: { [Model]: Picker } = setmetatable({}, { __mode = "k" }) :: any
local pickerToken = 0

local function corner(parent: Instance, radius: UDim)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function slotPosition(i: number): UDim2
	return UDim2.fromScale(0.2 + (i - 1) * 0.3, 0.5)
end

local function highlightSlot(picker: Picker, index: number)
	for i, slot in picker.Slots do
		local lit = i == index
		slot.Scale.Scale = if lit then 1.22 else 0.92
		slot.Frame.Position = slotPosition(i) + (if lit then UDim2.fromScale(0, -0.08) else UDim2.new())
	end
	picker.Selector.Position = slotPosition(index) + UDim2.fromScale(0, -0.08)
	picker.Selector.Visible = true
end

-- The picker for a Toggle shuffle: the lit flask follows the server's clock (one every `interval` from
-- `startedAt`), so the one the player sees lit is the one they get.
local function newPicker(caster: Model, root: BasePart, startedAt: number, interval: number, duration: number)
	local old = pickers[caster]
	if old then
		old.Gui:Destroy()
	end
	pickerToken += 1
	local gui = Instance.new("BillboardGui")
	gui.Name = "MammonPicker"
	gui.Adornee = root
	gui.Size = UDim2.fromScale(4.4, 1.5)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 4.6, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Parent = folder
	local plate = Instance.new("Frame")
	plate.AnchorPoint = Vector2.new(0.5, 0.5)
	plate.Position = UDim2.fromScale(0.5, 0.5)
	plate.Size = UDim2.fromScale(1, 1)
	plate.BackgroundColor3 = Color3.fromRGB(26, 20, 38)
	plate.Parent = gui
	corner(plate, UDim.new(0.28, 0))
	stroke(plate, Color3.fromRGB(255, 226, 110), 3)
	local grow = Instance.new("UIScale")
	grow.Scale = 0
	grow.Parent = plate
	local slots = {}
	for i, kind in ORDER do
		local flask = Instance.new("Frame")
		flask.AnchorPoint = Vector2.new(0.5, 0.5)
		flask.Position = slotPosition(i)
		flask.Size = UDim2.fromScale(0.24, 0.72)
		flask.BackgroundColor3 = POTION_UI[kind]
		flask.ZIndex = 2
		flask.Parent = plate
		corner(flask, UDim.new(1, 0))
		stroke(flask, Color3.fromRGB(20, 14, 26), 2)
		local aspect = Instance.new("UIAspectRatioConstraint")
		aspect.Parent = flask
		local shine = Instance.new("Frame")
		shine.AnchorPoint = Vector2.new(0.5, 0.5)
		shine.Position = UDim2.fromScale(0.42, 0.55)
		shine.Size = UDim2.fromScale(0.1, 0.5)
		shine.Rotation = 12
		shine.BackgroundColor3 = WHITE
		shine.BackgroundTransparency = 0.15
		shine.BorderSizePixel = 0
		shine.ZIndex = 3
		shine.Parent = flask
		corner(shine, UDim.new(1, 0))
		local cap = Instance.new("Frame")
		cap.AnchorPoint = Vector2.new(0.5, 0.5)
		cap.Position = UDim2.fromScale(0.5, 0.04)
		cap.Size = UDim2.fromScale(0.32, 0.32)
		cap.BackgroundColor3 = Color3.fromRGB(255, 226, 110)
		cap.ZIndex = 3
		cap.Parent = flask
		corner(cap, UDim.new(1, 0))
		local scale = Instance.new("UIScale")
		scale.Scale = 0.92
		scale.Parent = flask
		table.insert(slots, { Frame = flask, Scale = scale })
	end
	local selector = Instance.new("Frame")
	selector.AnchorPoint = Vector2.new(0.5, 0.5)
	selector.Size = UDim2.fromScale(0.32, 0.95)
	selector.BackgroundTransparency = 1
	selector.Visible = false
	selector.ZIndex = 4
	selector.Parent = plate
	corner(selector, UDim.new(1, 0))
	stroke(selector, WHITE, 3)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.Parent = selector
	local picker: Picker = { Gui = gui, Slots = slots, Selector = selector, Token = pickerToken }
	pickers[caster] = picker
	-- pops in (Back Out); the selector snaps to the lit flask with a little pop each time it changes
	animate(0.1, function(t)
		grow.Scale = backOut(t)
	end)
	local lit = 0
	local connection
	connection = RunService.RenderStepped:Connect(function()
		if pickers[caster] ~= picker then
			connection:Disconnect()
			return
		end
		local index = math.floor(math.max(workspace:GetServerTimeNow() - startedAt, 0) / interval) % #ORDER + 1
		if index ~= lit then
			lit = index
			highlightSlot(picker, index)
			local slot = picker.Slots[index]
			animate(0.12, function(t)
				if pickers[caster] == picker then
					slot.Scale.Scale = 1.22 + 0.18 * (1 - t)
				end
			end)
		end
	end)
	-- in case the end is lost: it closes by itself
	later(duration + 1.2, function()
		if pickers[caster] == picker then
			pickers[caster] = nil
			gui:Destroy()
		end
	end)
end

-- The pick: the selector lands on it, it flashes its colour with a ring, the other two shrink away.
local function closePicker(caster: Model, pick: string)
	local picker = pickers[caster]
	if not picker then
		return
	end
	pickers[caster] = nil
	local index = table.find(ORDER, pick) or 1
	highlightSlot(picker, index)
	local chosen = picker.Slots[index]
	local flare = Instance.new("Frame")
	flare.AnchorPoint = Vector2.new(0.5, 0.5)
	flare.Position = UDim2.fromScale(0.5, 0.5)
	flare.Size = UDim2.fromScale(1, 1)
	flare.BackgroundTransparency = 1
	flare.ZIndex = 5
	flare.Parent = chosen.Frame
	corner(flare, UDim.new(1, 0))
	local edge = stroke(flare, POTION_UI[pick]:Lerp(WHITE, 0.4), 4)
	chosen.Frame.BackgroundColor3 = POTION_UI[pick]:Lerp(WHITE, 0.5)
	animate(0.3, function(t)
		flare.Size = UDim2.fromScale(1 + 1.4 * expoOut(t), 1 + 1.4 * expoOut(t))
		edge.Transparency = t
		chosen.Frame.BackgroundColor3 = POTION_UI[pick]:Lerp(WHITE, 0.5 * (1 - t))
		for i, slot in picker.Slots do
			if i ~= index then
				slot.Scale.Scale = 0.92 * (1 - expoOut(t))
			end
		end
	end, function()
		picker.Gui:Destroy()
	end)
end

local function flask(kind: string): { MeshPart }
	local liquid = K.Potion[POTION_KEY[kind]]
	return {
		mesh("FlaskGlass", rgb(liquid):Lerp(WHITE, 0.45), 0.45, LIT), -- (Glass renders near-black in the arena's light)
		mesh("FlaskLiquid", neon(liquid), 0.05, NEON),
		mesh("FlaskCap", rgb(GOLD), 0, LIT),
		ink("Flask"),
	}
end

local function gambleThrown(data)
	local caster: Model? = data.Caster
	if caster then
		closePicker(caster, data.Pick)
	end
	local from = data.From + UP * 1.6
	local to = ground(data.Position, 0.3)
	local height = 2.5 + (to - from).Magnitude * 0.12
	local function at(t: number): Vector3
		return from:Lerp(to, t) + UP * 4 * height * t * (1 - t)
	end
	run(flask(data.Pick), data.FlightTime, function(t)
		return CFrame.new(at(t)) * CFrame.Angles(t * 9, t * 3, t * 5), SCALE * 1.2
	end, 0.05)
	local liquid = rgb(K.Potion[POTION_KEY[data.Pick]])
	for i = 1, 4 do
		later(data.FlightTime * i / 5, function()
			local p = at(i / 5)
			fling({ mesh("Puff", liquid, 0, LIT) }, p, UP * -2, 0.35, 0.09)
		end)
	end
end

local function scorch(at: Vector3, radius: number, life: number)
	local parts = { mesh("Puddle", Color3.fromRGB(42, 26, 22), 0.25, LIT) }
	local turn = CFrame.Angles(0, math.random() * TAU, 0)
	run(parts, life, function(t)
		return CFrame.new(ground(at, 0.03)) * turn, radius * (0.8 + 0.2 * expoOut(t * 4))
	end, 0.6)
end

local function blast(at: Vector3, radius: number)
	local colors = K.BlastPuff
	pop(at + UP * 1, 3, 0.16)
	for i = 1, 22 do
		local c = if i % 5 == 0 then colors[3] elseif i % 4 == 0 then colors[1] else colors[2]
		local material = if i % 5 == 0 then NEON else LIT
		local to = at + around() * rand(0.3, 1) * radius + UP * rand(0.4, 1.8)
		puff(if material == NEON then neon(c) else rgb(c), at + UP * 0.6, to, rand(0.45, 0.75), rand(0.8, 1.3), UP * 0.6, material)
	end
	floorRing(at, neon(colors[2]), 0.5, radius * 1.2, 0.35)
	floorRing(at, neon(GOLD), 0.4, radius * 0.9, 0.3, 0.6)
	sparks(at + UP, 18, 16, 0.6, EMBER)
	scorch(at, radius, 1.3)
	for i = 1, 6 do
		later(0.18 + i * 0.05, puff, SMOKE, at + around() * rand(0.5, 1.5) + UP * 1, at + around() * rand(0.5, 1.5) + UP * rand(2.5, 4), rand(0.7, 1), rand(0.35, 0.5))
	end
	shake(at, 0.35, 0.25)
end

local function poisonCloud(at: Vector3, radius: number)
	local colors = K.PoisonPuff
	for i = 1, 26 do
		local c = if i % 6 == 0 then colors[1] elseif i % 5 == 0 then colors[3] else colors[2]
		local to = at + around() * rand(0.2, 1) * radius + UP * rand(0.2, 1.1)
		puff(rgb(c), at + UP * 0.4, to, rand(1.1, 1.5), rand(0.8, 1.25), around() * 0.6 + UP * 0.3)
	end
	local part = holder(CFrame.new(ground(at, 0.4)))
	emitter(part, {
		Texture = SOFT,
		Color = ColorSequence.new(rgb(colors[3]), rgb(colors[2])),
		Lifetime = NumberRange.new(0.8, 1.2),
		Speed = NumberRange.new(2, 4),
		SpreadAngle = Vector2.new(35, 35),
		EmissionDirection = Enum.NormalId.Top,
		Shape = Enum.ParticleEmitterShape.Disc,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		RotSpeed = NumberRange.new(-120, 120),
		Size = sequence(0, 0.2, 0.3, 0.55, 1, 0),
		Transparency = sequence(0, 0.2, 0.7, 0.5, 1, 1),
	}):Emit(8)
	part.Size = Vector3.new(radius * 2, 0.2, radius * 2)
	expire(part, 2)
	floorRing(at, neon(colors[2]), 0.4, radius * 1.1, 0.35)
end

local function frost(at: Vector3, radius: number)
	local colors = K.FrostPuff
	for i = 1, 14 do
		local to = at + around() * rand(0.2, 1) * radius + UP * rand(0.2, 1)
		puff(rgb(colors[(i % 3 == 0) and 2 or 1]), at + UP * 0.4, to, rand(0.5, 0.8), rand(0.6, 1.0), UP * 0.3)
	end
	floorRing(at, neon({ 170, 226, 255 }), 0.4, radius * 1.2, 0.35)
	sparks(at + UP * 0.8, 14, 9, 0.5, Color3.fromRGB(200, 240, 255))
	local patch = { mesh("Puddle", Color3.fromRGB(196, 232, 255), 0.25, Enum.Material.Ice) }
	local turn = CFrame.Angles(0, math.random() * TAU, 0)
	run(patch, 1.6, function(t)
		return CFrame.new(ground(at, 0.03)) * turn, radius * 0.9 * backOut(math.min(t * 6, 1))
	end, 0.4)
end

-- Toxin on a target: its body glows green and little green bubbles rise off it.
local function toxin(model: Model, duration: number)
	local root = rootOf(model)
	if not root then
		return
	end
	local colors = K.PoisonPuff
	glow(model, "Toxin", Color3.fromRGB(80, 205, 105), 0.4, rgb(colors[3]), duration)
	riding(root, Vector3.zero, duration, {
		Texture = SOFT,
		Color = ColorSequence.new(rgb(colors[3]), rgb(colors[2])),
		Rate = 10,
		Lifetime = NumberRange.new(0.6, 0.9),
		Speed = NumberRange.new(1.5, 3),
		SpreadAngle = Vector2.new(30, 30),
		EmissionDirection = Enum.NormalId.Top,
		Size = sequence(0, 0.12, 0.5, 0.28, 1, 0),
	})
end

-- The slow: ice crystals crust round the feet, the body glows cold blue, frost motes drift.
local function chill(model: Model, duration: number)
	local root = rootOf(model)
	if not root then
		return
	end
	local ice = { 170, 226, 255 }
	glow(model, "Frost", Color3.fromRGB(105, 185, 255), 0.4, WHITE, duration)
	local feet = ground(root.Position)
	for i = 1, 7 do
		local a = i / 7 * TAU + rand(-0.2, 0.2)
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		local base = feet + out * rand(0.6, 1)
		local tilt = CFrame.lookAt(base, base + out) * CFrame.Angles(math.rad(rand(15, 35)) * -1, 0, 0)
		local size = rand(0.6, 1.1)
		run(toon("Crystal", rgb(ice)), duration, function(t)
			return tilt, size * backOut(math.min(t * duration / 0.18, 1))
		end, 0.15)
	end
	riding(root, Vector3.new(0, -1, 0), duration, {
		Texture = SPARKLE,
		Color = ColorSequence.new(WHITE, rgb(ice)),
		Rate = 6,
		Lifetime = NumberRange.new(0.5, 0.8),
		Speed = NumberRange.new(0.5, 1.5),
		SpreadAngle = Vector2.new(180, 180),
		Size = sequence(0, 0, 0.3, 0.3, 1, 0),
	})
end

local function gambleLanded(data)
	local at = ground(data.Position)
	local liquid = rgb(K.Potion[POTION_KEY[data.Pick]])
	shards(at + UP * 0.5, 10, liquid:Lerp(WHITE, 0.6), LIT, 0.2, 6, 0.9)
	if data.Pick == "Explosion" then
		blast(at, data.Radius)
	elseif data.Pick == "Poison" then
		poisonCloud(at, data.Radius)
		for _, target in data.Hits or {} do
			toxin(target, 4.2)
		end
	else
		frost(at, data.Radius)
		for _, target in data.Hits or {} do
			chill(target, 3)
		end
	end
end

-- ======================================================================= Coin Rush (SPACE)
local function oilDroplets(at: Vector3, direction: Vector3, count: number)
	for _ = 1, count do
		local v = (flat(direction) * rand(1, 3) + around() * rand(1, 3)) + UP * rand(4, 7)
		fling(toon("Glob", OIL), at, v, rand(0.4, 0.6), rand(0.08, 0.14))
	end
end

local function splat(at: Vector3, radius: number, life: number)
	local parts = { mesh("PuddleRim", neon(K.OilSheen[1]), 0.15, NEON), mesh("Puddle", OIL, 0, LIT) }
	local turn = CFrame.Angles(0, math.random() * TAU, 0)
	run(parts, life, function(t)
		return CFrame.new(ground(at, 0.03)) * turn, radius * backOut(math.min(t * 5, 1))
	end, 0.5)
end

-- A smear trailing the body: a trail between the feet and the head of `root` for `duration`.
local function smear(root: BasePart, duration: number, color: Color3)
	local low = Instance.new("Attachment")
	low.Position = Vector3.new(0, -2.2, 0)
	low.Parent = root
	local high = Instance.new("Attachment")
	high.Position = Vector3.new(0, 1.8, 0)
	high.Parent = root
	local t = Instance.new("Trail")
	t.Attachment0 = low
	t.Attachment1 = high
	t.Texture = TRAIL
	t.TextureMode = Enum.TextureMode.Stretch
	t.LightEmission = 1
	t.LightInfluence = 0
	t.Brightness = 1.6
	t.FaceCamera = false
	t.Lifetime = 0.22
	t.MinLength = 0.05
	t.Color = ColorSequence.new(WHITE, color)
	t.Transparency = sequence(0, 0.15, 0.6, 0.6, 1, 1)
	t.WidthScale = sequence(0, 1, 1, 0.3)
	t.Parent = root
	later(duration, function()
		t.Enabled = false
	end)
	expire(t, duration + 0.4)
	expire(low, duration + 0.4)
	expire(high, duration + 0.4)
end

local function rush(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	local from, to = ground(data.From), ground(data.To)
	local d = flat(to - from)
	local duration = data.Startup + data.Duration
	-- the kick-off: oil splashed up, a splat, a gold ring and a white pop
	oilDroplets(from + UP * 0.3, -d, 8)
	splat(from, 0.9, 0.9)
	floorRing(from, neon(GOLD), 0.6, 3, 0.32, 1.2)
	pop(from + UP * 1.5, 2.2, 0.12)
	if root then
		smear(root, duration, rgb(GOLD))
	end
	-- ghosts strung along the path, alternately gold and violet
	if caster then
		for i, color in { rgb(GOLD_LIGHT), neon(VIOLET), rgb(GOLD_LIGHT) } do
			later(duration * (i - 1) / 3, afterimage, caster, color, 0.32)
		end
	end
	-- a bundle of speed streaks flying on ahead of him
	for i = 0, 4 do
		later(duration * i / 5, streaks, from:Lerp(to, i / 5) - d * 1.5, d, 3, 0.9, 4)
	end
	for i = 1, 5 do
		later(duration * i / 6, function()
			coin(from:Lerp(to, i / 6) + UP * 2, -d * rand(1, 3) + around() * 1.5 + UP * rand(3, 6), rand(1, 1.3))
			sparks(from:Lerp(to, i / 6) + UP * 1.5, 1, 3, 0.4)
		end)
	end
	later(duration, function()
		for _ = 1, 3 do
			puff(DUST, to + UP * 0.3, to + d * rand(0.5, 1.2) + around() * 0.5 + UP * 0.4, 0.4, rand(0.3, 0.42), UP * 0.3)
		end
	end)
end

-- ======================================================================= Midas Hoard (Q)
-- He turns to solid gold himself (on each client, locally): his parts go gold from the feet up, his
-- clothes and face give way to the gold, his animation freezes, a white shine plays over him; he stands on
-- a gold hexagon; cracks spread over him before it bursts and everything is put back.
type Gilt = { Part: BasePart, Color: Color3, Material: Enum.Material, Reflectance: number, Texture: string?, Done: boolean }
type Statue = { Model: Model, Parts: { Gilt }, Restore: { () -> () }, Revealed: number, Pieces: { Instance }, Done: boolean }
local statues: { [Model]: Statue } = setmetatable({}, { __mode = "k" }) :: any
local STATUE_GOLD = Color3.fromRGB(255, 184, 36)

-- A bright ring climbing the body from the feet to the head.
local function climbingRing(root: BasePart, life: number, color: Color3, radius: number?)
	local part = mesh("Ring", color, 0, NEON)
	local r0 = radius or 1.6
	run({ part }, life, function(t)
		local feet = ground(root.Position, 0.1)
		local r = r0 - 0.4 * t
		return CFrame.new(feet + UP * 5 * expoOut(t)), ringUnit(), Vector3.new(r, 0.6, r)
	end, 0.4)
end

local function goldStatue(model: Model): Statue
	local statue: Statue = { Model = model, Parts = {}, Restore = {}, Revealed = 0, Pieces = {}, Done = false }
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			table.insert(statue.Parts, {
				Part = d,
				Color = d.Color,
				Material = d.Material,
				Reflectance = d.Reflectance,
				Texture = if d:IsA("MeshPart") then d.TextureID else nil,
				Done = false,
			})
		elseif d:IsA("Shirt") then
			local template = d.ShirtTemplate
			d.ShirtTemplate = ""
			table.insert(statue.Restore, function()
				d.ShirtTemplate = template
			end)
		elseif d:IsA("Pants") then
			local template = d.PantsTemplate
			d.PantsTemplate = ""
			table.insert(statue.Restore, function()
				d.PantsTemplate = template
			end)
		elseif d:IsA("ShirtGraphic") then
			local graphic = d.Graphic
			d.Graphic = ""
			table.insert(statue.Restore, function()
				d.Graphic = graphic
			end)
		elseif d:IsA("Decal") then
			local transparency = d.Transparency
			d.Transparency = 1
			table.insert(statue.Restore, function()
				d.Transparency = transparency
			end)
		end
	end
	-- frozen in place: every animation playing on him holds its pose
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	if animator then
		for _, track in animator:GetPlayingAnimationTracks() do
			local speed = track.Speed
			track:AdjustSpeed(0)
			table.insert(statue.Restore, function()
				if track.IsPlaying then
					track:AdjustSpeed(speed)
				end
			end)
		end
	end
	HighlightController.SetGlow(model, "Gilded", WHITE, 0.92, rgb(GOLD_LIGHT))
	return statue
end

-- Each frame while it stands, the gold climbs past the reveal line; Done puts him back.
local function holdStatue(statue: Statue)
	local connection
	connection = RunService.RenderStepped:Connect(function()
		if statue.Done then
			connection:Disconnect()
			for _, gilt in statue.Parts do
				if gilt.Done and gilt.Part.Parent then
					gilt.Part.Color = gilt.Color
					gilt.Part.Material = gilt.Material
					gilt.Part.Reflectance = gilt.Reflectance
					if gilt.Texture then
						(gilt.Part :: MeshPart).TextureID = gilt.Texture
					end
				end
			end
			for _, restore in statue.Restore do
				pcall(restore)
			end
			HighlightController.SetGlow(statue.Model, "Gilded", nil)
			destroyAll(statue.Pieces)
			return
		end
		local line = FLOOR_Y + statue.Revealed
		for _, gilt in statue.Parts do
			local part = gilt.Part
			if not gilt.Done and part.Parent and part.Position.Y - part.Size.Y / 2 < line then
				gilt.Done = true
				part.Color = STATUE_GOLD
				part.Material = LIT
				part.Reflectance = 0.18
				if gilt.Texture then
					(part :: MeshPart).TextureID = ""
				end
			end
		end
	end)
end

-- The gold hexagon he stands on (three crossed slabs make a hexagon) over a darker rim, springing in.
local function pedestal(at: Vector3, radius: number, life: number)
	local slabs = {}
	for _, layer in { { Color = rgb(GOLD_DARK), Radius = radius * 1.1, Height = 0.28 }, { Color = rgb(GOLD), Radius = radius, Height = 0.4 } } do
		for k = 0, 2 do
			local slab = plainPart(layer.Color, LIT)
			slab.Reflectance = 0.1
			table.insert(slabs, { Part = slab, Radius = layer.Radius, Height = layer.Height, Turn = math.rad(30 + k * 60) })
		end
	end
	animate(life, function(t)
		local age = t * life
		local s = backOut(math.min(age / 0.15, 1))
		for _, slab in slabs do
			local r = slab.Radius * s
			slab.Part.Size = Vector3.new(math.max(r, 0.05), slab.Height, math.max(r * math.sqrt(3), 0.05))
			slab.Part.CFrame = CFrame.new(ground(at, slab.Height / 2)) * CFrame.Angles(0, slab.Turn, 0)
			slab.Part.Transparency = if t > 0.85 then (t - 0.85) / 0.15 else 0
		end
	end, function()
		for _, slab in slabs do
			slab.Part:Destroy()
		end
	end)
end

-- Dark cracks spreading over the gold: thin lines laid on the statue's camera-facing side.
local function crack(statue: Statue, count: number, over: number)
	local candidates = {}
	for _, gilt in statue.Parts do
		if gilt.Part.Size.Magnitude > 1 then
			table.insert(candidates, gilt.Part)
		end
	end
	if #candidates == 0 then
		return
	end
	for i = 1, count do
		later(over * i / count, function()
			if statue.Done then
				return
			end
			local part = candidates[math.random(#candidates)]
			local toCamera = (cameraPosition(part.Position) - part.Position).Unit
			local reach = math.min(part.Size.X, part.Size.Z) * 0.5
			local at = part.Position + toCamera * reach + part.CFrame.RightVector * rand(-0.4, 0.4) * part.Size.X + UP * rand(-0.4, 0.4) * part.Size.Y
			local line = plainPart(Color3.fromRGB(60, 36, 8), LIT)
			line.Size = Vector3.new(0.07, rand(0.4, 0.9), 0.07)
			line.CFrame = CFrame.lookAt(at, at + toCamera) * CFrame.Angles(0, 0, rand(-1.2, 1.2))
			table.insert(statue.Pieces, line)
		end)
	end
end

-- A dashed ring racing out along the floor to `radius` (thin arcs with gaps), turning a little, fading.
local function dashedRing(at: Vector3, radius: number, life: number, color: Color3, dashes: number?)
	local n = dashes or 18
	local parts = {}
	for i = 1, n do
		parts[i] = plainPart(color, NEON)
	end
	local spin = math.random() * TAU
	animate(life, function(t)
		local r = radius * (0.55 + 0.45 * expoOut(t))
		local arc = TAU * r / n * 0.55
		for i, p in parts do
			local a = spin + i / n * TAU + t * 0.3
			local pos = ground(at, 0.1) + Vector3.new(math.cos(a), 0, math.sin(a)) * r
			p.Size = Vector3.new(0.34 * (1 - 0.5 * t), 0.06, arc)
			p.CFrame = CFrame.lookAt(pos, pos + Vector3.new(-math.sin(a), 0, math.cos(a)))
			p.Transparency = if t > 0.6 then (t - 0.6) / 0.4 else 0
		end
	end, function()
		destroyAll(parts)
	end)
end

local function statueStarted(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster or not root then
		return
	end
	local duration = data.Duration
	local feet = ground(root.Position)
	-- gold climbs him: the statue revealed from the feet up under a ring sweeping up, a ring on the floor
	floorRing(feet, neon(GOLD), 0.6, 3.4, 0.4)
	climbingRing(root, 0.3, neon(GOLD_LIGHT))
	local statue = goldStatue(caster)
	do
		statues[caster] = statue
		holdStatue(statue)
		animate(0.3, function(t)
			statue.Revealed = 5.8 * t
		end)
		later(duration + 0.6, function()
			statue.Done = true -- in case the burst is lost
		end)
		-- it gives way: cracks spread over the gold in its last moments
		later(duration - 0.3, crack, statue, 14, 0.25)
	end
	later(0.3, function()
		pop(root.Position + UP * 1.2, 2.2, 0.14)
		sparks(root.Position + UP * 2, 8, 9, 0.5)
	end)
	pedestal(feet, 1.7, duration + 0.45)
	-- motes drifting up the whole time
	riding(root, Vector3.new(0, -2, 0), duration, {
		Texture = SOFT,
		Color = ColorSequence.new(rgb(GOLD_LIGHT), rgb(GOLD)),
		Rate = 14,
		Lifetime = NumberRange.new(0.6, 1),
		Speed = NumberRange.new(2, 4),
		SpreadAngle = Vector2.new(25, 25),
		EmissionDirection = Enum.NormalId.Top,
		Shape = Enum.ParticleEmitterShape.Cylinder,
		Size = sequence(0, 0.1, 0.5, 0.22, 1, 0),
	})
	-- the heal: every 0.5s a bright ring climbs him and four coins spiral in to his chest
	for k = 1, math.floor(duration / 0.5) do
		later(0.2 + (k - 1) * 0.5, function()
			if not alive(caster) then
				return
			end
			climbingRing(root, 0.35, neon({ 255, 248, 216 }), 1.4)
			for c = 1, 4 do
				local a0 = c / 4 * TAU
				run(toon("Coin", rgb(K.Coin)), 0.4, function(t)
					local a = a0 + t * 4
					local r = 2.4 * (1 - t)
					local chest = root.Position + UP * 0.6
					local at = chest + Vector3.new(math.cos(a) * r, 1.2 * (1 - t), math.sin(a) * r)
					return CFrame.lookAt(at, chest) * CFrame.Angles(math.rad(90), 0, 0), 0.22
				end, 0.25)
			end
		end)
	end
end

local function statueBurst(data)
	local caster: Model? = data.Caster
	local statue = caster and statues[caster]
	if caster then
		statues[caster] = nil
	end
	if statue then
		statue.Done = true
	end
	local centre = ground(data.Position)
	local body = centre + UP * 2.2
	pop(body, 4.6, 0.2, Color3.fromRGB(255, 250, 225))
	-- a white-hot mass of gold puffs
	for i = 1, 16 do
		-- mostly glowing gold, a few white-hot, a few darker gold
		local c = if i % 5 == 0 then GOLD_LIGHT elseif i % 4 == 0 then GOLD_DARK else GOLD
		local material = if c == GOLD_DARK then LIT else NEON
		local to = centre + around() * rand(0.4, 1) * data.Radius + UP * rand(0.6, 2.4)
		puff(if material == NEON then neon(c) else rgb(c), body, to, rand(0.55, 0.85), rand(1.0, 1.5), UP * 0.5, material)
	end
	floorRing(centre, neon(GOLD), 0.6, data.Radius, 0.35, 1.6)
	floorRing(centre, neon({ 255, 250, 225 }), 0.4, data.Radius * 0.8, 0.3, 0.8)
	later(0.06, dashedRing, centre, data.Radius * 1.2, 0.55, neon(GOLD))
	shards(body, 32, rgb(GOLD), LIT, 0, 12, 1.4)
	for _ = 1, 18 do -- coins scattered, left lying on the floor a moment
		coin(body, around() * rand(4, 10) + UP * rand(5, 9), rand(1.3, 1.8))
	end
	sparks(body, 16, 18, 0.65)
	for _ = 1, 8 do -- molten drips running off him
		local from = body + around() * 0.7 + UP * rand(-1, 1.5)
		fling(toon("Glob", rgb(GOLD)), from, around() * rand(1, 3) + UP * rand(1, 3), rand(0.5, 0.8), rand(0.12, 0.2), GRAVITY, true)
	end
	-- the aftermath: dark smoke left hanging where the gold burst
	for i = 1, 8 do
		local out = around()
		later(0.25 + i * 0.03, puff, SMOKE, centre + out * rand(0.6, 1.4) + UP * 1.2, centre + out * rand(1.5, 2.8) + UP * rand(1.5, 3), rand(0.8, 1.1), rand(0.4, 0.6))
	end
	shake(centre, 0.6, 0.3)
	hitStop(0.05)
end

-- Hits on the gold spark off it (no flinch).
local function immune(data)
	local target: Model? = data.Target
	local root = rootOf(target)
	if not target or not root then
		return
	end
	local untilTime = target:GetAttribute("Status_Gilded")
	if typeof(untilTime) ~= "number" or untilTime < workspace:GetServerTimeNow() then
		return
	end
	local at = root.Position + around() * 0.8 + UP * rand(0, 1.5)
	sparks(at, 7, 10, 0.5)
	faceRing(at, neon(GOLD_LIGHT), 0.2, 1, 0.18)
end

-- ======================================================================= Black Tithe (E)
local function oilThrown(data)
	local from = data.From + UP * 1.6
	local to = ground(data.Position, 0.3)
	local height = 2.4 + (to - from).Magnitude * 0.1
	local function at(t: number): Vector3
		return from:Lerp(to, t) + UP * 4 * height * t * (1 - t)
	end
	local glob = toon("Glob", OIL)
	run(glob, data.FlightTime, function(t)
		local p = at(t)
		local ahead = at(math.min(t + 0.05, 1)) - p
		local frame = if ahead.Magnitude > 0.01 then CFrame.lookAt(p, p + ahead) else CFrame.new(p)
		return frame, 0.45, Vector3.new(0.85, 0.85, 1.5) -- stretched along its flight
	end, 0.05)
	for i = 1, 4 do
		later(data.FlightTime * i / 5, function()
			fling(toon("Glob", OIL), at(i / 5), UP * -2, 0.35, 0.1)
		end)
	end
end

type Pool = { Parts: { MeshPart }, Swirls: { { Part: MeshPart, Offset: Vector3, Radius: number, Speed: number } }, Position: Vector3, Radius: number, Born: number, Ending: boolean }
local pools: { [number]: Pool } = {}

local function oilPoolCreated(data)
	local at = ground(data.Position)
	local radius = data.Radius
	pop(at + UP * 0.5, 1.6, 0.12)
	oilDroplets(at + UP * 0.3, Vector3.new(1, 0, 0), 16)
	floorRing(at, neon(K.OilSheen[1]), 0.5, radius * 1.3, 0.35)
	local rim = mesh("PuddleRim", neon(K.OilSheen[1]), 0.15, NEON)
	local body = mesh("Puddle", OIL, 0, LIT)
	local swirls = {}
	for i = 1, 6 do
		local color = K.OilSheen[(i - 1) % 3 + 1]
		local part = mesh("Ring", neon(color), 0, NEON)
		table.insert(swirls, { Part = part, Offset = around() * rand(0.15, 0.55) * radius, Radius = rand(0.22, 0.5) * radius, Speed = rand(-0.8, 0.8) })
	end
	local pool: Pool = { Parts = { rim, body }, Swirls = swirls, Position = at, Radius = radius, Born = now(), Ending = false }
	pools[data.Id] = pool
	local turn = CFrame.Angles(0, math.random() * TAU, 0)
	local unit = templates.Ring.Size * ringUnit()
	local nextBubble = 0.3
	local connection
	connection = RunService.RenderStepped:Connect(function()
		if pools[data.Id] ~= pool or not body.Parent then
			connection:Disconnect()
			return
		end
		local age = now() - pool.Born
		local grow = backOut(math.min(age / 0.25, 1))
		place({ rim }, CFrame.new(ground(at, 0.02)) * turn, radius * grow)
		place({ body }, CFrame.new(ground(at, 0.03)) * turn, radius * grow)
		for _, swirl in swirls do
			local r = swirl.Radius * grow * (1 + 0.12 * math.sin(age * 2 + swirl.Speed * 5))
			swirl.Part.Size = Vector3.new(unit.X * r, unit.Y, unit.Z * r)
			swirl.Part.CFrame = CFrame.new(ground(at + swirl.Offset * grow, 0.045)) * CFrame.Angles(0, age * swirl.Speed, 0)
		end
		if age > nextBubble then
			nextBubble = age + rand(0.25, 0.5)
			local spot = ground(at + around() * rand(0, 0.8) * radius, 0.1)
			run(toon("Glob", OIL), 0.35, function(t)
				return CFrame.new(spot + UP * 0.15 * t), 0.14 * backOut(math.min(t * 3, 1)) * (1 + 0.4 * t)
			end, 0.3)
		end
	end)
	-- in case the end is lost
	later(data.Duration + 1, function()
		if pools[data.Id] == pool then
			pools[data.Id] = nil
			destroyAll(pool.Parts)
			for _, swirl in swirls do
				swirl.Part:Destroy()
			end
		end
	end)
end

-- A flame card (red, orange, yellow core over its dark edge). The bands are opaque: any see-through
-- lets the dark edge behind them muddy them brown. The outer band is a step brighter than the Blender
-- colour, which reads too dark here without Blender's strong bloom.
local FLAME_BANDS = {
	{ Name = "FlameB0", Color = neon({ 225, 115, 28 }), Transparency = 0 },
	{ Name = "FlameB1", Color = neon(K.Flame[2]), Transparency = 0 },
	{ Name = "FlameB2", Color = neon(K.Flame[3]), Transparency = 0 },
}
-- The pyre's flames as on its sheet: yellow-white tufts over an orange base.
local PYRE_BANDS = {
	{ Name = "FlameB0", Color = neon({ 245, 150, 40 }), Transparency = 0 },
	{ Name = "FlameB1", Color = neon({ 255, 218, 90 }), Transparency = 0 },
	{ Name = "FlameB2", Color = neon({ 255, 250, 232 }), Transparency = 0 },
}
-- (the pyre's dark edge is a warm deep red, as on its sheet, rather than black)
local PYRE_EDGE = Color3.fromRGB(105, 34, 12)
local function flameCard(bands: { any }?): { MeshPart }
	local parts = { mesh("FlameInk", if bands == PYRE_BANDS then PYRE_EDGE else rgb(K.FlameInk), 0, LIT) }
	for _, band in bands or FLAME_BANDS do
		table.insert(parts, mesh(band.Name, band.Color, band.Transparency, NEON))
	end
	return parts
end

-- Flames licking up over a patch of floor (an ignited puddle).
local function flamePatch(at: Vector3, radius: number, life: number, count: number)
	fireDisc(at, radius, life, 30 + radius * 18)
	for _ = 1, count do
		local spot = ground(at + around() * math.sqrt(math.random()) * radius)
		local size = rand(1.4, 2.1)
		local delay = rand(0, 0.15)
		later(delay, function()
			run(flameCard(), life, function(t, age)
				local h = backOut(math.min(t * 5, 1)) * (1 + 0.15 * math.sin(age * 30 + spot.X))
				return facingCamera(spot), size, Vector3.new(1, h, 1)
			end, 0.4)
		end)
	end
end

local function oilPoolEnded(data)
	local pool = pools[data.Id]
	if not pool then
		return
	end
	pools[data.Id] = nil
	local parts = pool.Parts
	for _, swirl in pool.Swirls do
		table.insert(parts, swirl.Part)
	end
	local start = {}
	for i, p in parts do
		start[i] = { Size = p.Size, Transparency = p.Transparency }
	end
	if data.Reason == "Ignited" then
		-- the oil turns to burning lava, flames licking up off it, cooling dark
		local lava = { mesh("Puddle", neon({ 255, 120, 40 }), 0, NEON) }
		local turn = CFrame.Angles(0, math.random() * TAU, 0)
		run(lava, 1.6, function(t)
			lava[1].Color = neon({ 255, 120, 40 }):Lerp(Color3.fromRGB(60, 30, 22), math.clamp((t - 0.35) / 0.4, 0, 1))
			return CFrame.new(ground(pool.Position, 0.035)) * turn, pool.Radius * 0.95
		end, 0.3)
		sparks(pool.Position + UP * 0.6, 12, 6, 0.4, EMBER)
		flamePatch(pool.Position, pool.Radius, 0.9, math.round(6 + pool.Radius * 4))
		for i = 1, 6 do
			later(0.1 + i * 0.05, puff, SMOKE, pool.Position + around() * pool.Radius * 0.6 + UP, pool.Position + around() * pool.Radius + UP * rand(2.5, 4), rand(0.7, 1), rand(0.35, 0.5))
		end
	end
	animate(0.4, function(t)
		for i, p in parts do
			p.Transparency = start[i].Transparency + (1 - start[i].Transparency) * t
			p.Size = start[i].Size * (1 - 0.2 * t)
		end
	end, function()
		destroyAll(parts)
	end)
end

-- Oiled: the body goes black with a violet edge, oil dripping off it, a swirl turning at its feet.
local oiled: { [Model]: { Swirl: MeshPart, Token: number } } = setmetatable({}, { __mode = "k" }) :: any
local oilToken = 0
local function coatInOil(model: Model, duration: number)
	local root = rootOf(model)
	if not root then
		return
	end
	glow(model, "Oil", Color3.fromRGB(16, 10, 24), 0.12, neon(K.OilSheen[1]), duration)
	-- a splash as it gets on them
	oilDroplets(ground(root.Position, 0.4), Vector3.new(1, 0, 0), 6)
	local drips = riding(root, Vector3.new(0, 0.5, 0), duration, {
		Texture = SOFT,
		Color = ColorSequence.new(Color3.fromRGB(14, 10, 20)),
		LightEmission = 0,
		Rate = 7,
		Lifetime = NumberRange.new(0.4, 0.6),
		Speed = NumberRange.new(0.5, 1),
		Acceleration = Vector3.new(0, -14, 0),
		Shape = Enum.ParticleEmitterShape.Cylinder,
		Size = sequence(0, 0.18, 1, 0.1),
	})
	drips.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
	oilToken += 1
	local token = oilToken
	local entry = oiled[model]
	if entry then
		entry.Token = token
	else
		local unit = templates.Ring.Size * ringUnit()
		local swirl = mesh("Ring", neon(K.OilSheen[1]), 0.2, NEON)
		swirl.Size = unit * 1.3
		entry = { Swirl = swirl, Token = token }
		oiled[model] = entry
		local connection
		connection = RunService.RenderStepped:Connect(function()
			if oiled[model] ~= entry or not root.Parent then
				connection:Disconnect()
				swirl:Destroy()
				return
			end
			swirl.CFrame = CFrame.new(ground(root.Position, 0.06)) * CFrame.Angles(0, now() * 1.5, 0)
		end)
	end
	later(duration, function()
		if oiled[model] == entry and entry.Token == token then
			oiled[model] = nil
		end
	end)
end

local function clearOil(model: Model)
	unglow(model, "Oil")
	oiled[model] = nil
end

-- ======================================================================= Gilded Pyre (R)
local function pyreCast(root: BasePart, duration: number, radius: number)
	-- fire flickering in his raised hands
	for _, side in { -1, 1 } do
		run(flameCard(PYRE_BANDS), duration, function(t, age)
			local hand = root.CFrame * Vector3.new(side * 1.3, 1.6 + 0.6 * t, -0.3)
			local h = backOut(math.min(t * 4, 1)) * (1 + 0.2 * math.sin(age * 34 + side))
			return facingCamera(hand), 1.1 + 0.4 * t, Vector3.new(1, h, 1)
		end, 0.2)
	end
	-- the blast's ring filling out on the floor: a cast preview, so only for his own team
	local ringPart = mesh("Ring", neon(K.Flame[2]), 0.55, NEON)
	local EffectsController = require(script.Parent.EffectsController) -- lazily: it requires this module
	if not EffectsController.SeesCastPreview(root.Parent) then
		ringPart.LocalTransparencyModifier = 1
	end
	run({ ringPart }, duration, function(t)
		local r = 0.5 + (radius - 0.5) * t
		return CFrame.new(ground(root.Position, 0.06)), ringUnit(), Vector3.new(r, 0.5, r)
	end, 0.1)
	for _, side in { -1, 1 } do
		riding(root, Vector3.new(side * 1.3, 1.9, -0.3), duration, fireProps(40, 0.9))
		riding(root, Vector3.new(side * 1.3, 1.9, -0.3), duration, emberProps(10))
	end
	sparks(root.Position + UP * 2, 6, 5, 0.4, EMBER)
end

-- Lava cracks webbing the floor inside the blast: lines between scattered points (each to its nearest
-- few), lit as the flames pass over them, glowing orange, cooling to dark, fading.
local function crackWeb(centre: Vector3, radius: number, reach: number, life: number)
	local seeds = { ground(centre) }
	for _ = 1, math.round(radius * 6) do
		table.insert(seeds, ground(centre + around() * radius * 0.95 * math.sqrt(math.random())))
	end
	local seen = {}
	for i, a in seeds do
		local near = {}
		for j, b in seeds do
			if j ~= i then
				table.insert(near, { J = j, D = (a - b).Magnitude })
			end
		end
		table.sort(near, function(x, y)
			return x.D < y.D
		end)
		for k = 1, 3 do
			local j = near[k].J
			local key = math.min(i, j) .. ":" .. math.max(i, j)
			if not seen[key] then
				seen[key] = true
				local p, q = a, seeds[j]
				local mid = (p + q) / 2
				local line = plainPart(neon({ 255, 150, 60 }), NEON)
				line.Size = Vector3.new(0.42, 0.04, (q - p).Magnitude + 0.3)
				line.CFrame = CFrame.lookAt(ground(mid, 0.06), ground(q, 0.06))
				line.Transparency = 1
				local delay = math.min((mid - ground(centre)).Magnitude / radius, 1) * reach
				later(delay, function()
					animate(life, function(t)
						local hot = if t < 0.25 then neon({ 255, 150, 60 }) else neon({ 235, 90, 40 }):Lerp(Color3.fromRGB(58, 36, 28), math.clamp((t - 0.25) / 0.35, 0, 1))
						line.Color = hot
						line.Material = if t > 0.6 then LIT else NEON
						line.Transparency = if t > 0.8 then (t - 0.8) / 0.2 else 0
					end, function()
						line:Destroy()
					end)
				end)
			end
		end
	end
end

local function pyreBurst(data)
	local centre = ground(data.Position)
	local radius = data.Radius
	-- the slam: a body-sized flash, gold rings round him, coins bouncing
	pop(centre + UP * 1.8, 4.2, 0.18, Color3.fromRGB(255, 244, 210))
	floorRing(centre, neon(GOLD), 0.6, 2.8, 0.3, 1.2)
	floorRing(centre, neon(GOLD_LIGHT), 0.4, 2.0, 0.25, 0.7)
	coins(centre + UP * 1.2, 6, 5, 8)
	shockwave(centre, radius * 1.05, 0.35, EMBER)
	shake(centre, 0.6, 0.32)
	hitStop(0.04)
	-- the scorched ground, and a darker burnt fringe outside it
	local floor = { mesh("Puddle", Color3.fromRGB(86, 60, 50), 0.1, LIT) }
	local fringe = { mesh("Puddle", Color3.fromRGB(38, 28, 26), 0.4, LIT) }
	local turn = CFrame.Angles(0, math.random() * TAU, 0)
	run(floor, 2.4, function(t, age)
		return CFrame.new(ground(centre, 0.035)) * turn, radius * expoOut(math.min(age / 0.33, 1))
	end, 0.35)
	run(fringe, 1.3, function(t, age)
		return CFrame.new(ground(centre, 0.03)) * turn * CFrame.Angles(0, 0.3, 0), radius * 1.14 * expoOut(math.min(age / 0.33, 1))
	end, 0.5)
	crackWeb(centre, radius, 0.33, 1.9)
	-- the white ring at the front of the flames
	local front = mesh("Ring", neon({ 255, 250, 235 }), 0, NEON)
	run({ front }, 0.6, function(t, age)
		local r = radius * 1.02 * expoOut(math.min(age / 0.33, 1))
		return CFrame.new(ground(centre, 0.12)), ringUnit(), Vector3.new(r, 1.4 * (1 - 0.5 * t), r)
	end, 0.4)
	-- a dense band of flame tufts racing out to the edge and burning there a while
	for _, row in { { Count = math.round(radius * 10), Reach = 1, Size = 2.1 }, { Count = math.round(radius * 6), Reach = 0.88, Size = 1.7 } } do
		for i = 1, row.Count do
			local a = (i + rand(-0.3, 0.3)) / row.Count * TAU
			local out = Vector3.new(math.cos(a), 0, math.sin(a))
			local size = row.Size * rand(0.85, 1.15)
			run(flameCard(PYRE_BANDS), rand(1.0, 1.3), function(t, age)
				local r = radius * row.Reach * expoOut(math.min(age / 0.33, 1))
				local h = (if t < 0.12 then backOut(t / 0.12) else 1 - 0.6 * math.max(t - 0.55, 0) / 0.45) * (1 + 0.15 * math.sin(age * 28 + i))
				return facingCamera(centre + out * r), size, Vector3.new(1, math.max(h, 0.05), 1)
			end, 0.35)
		end
	end
	-- flame particles streaming off the band as it races out and burns at the edge
	local band = holder(CFrame.new(ground(centre, 0.3)))
	local sources = {}
	for i = 1, 30 do
		local a = i / 30 * TAU
		local attachment = Instance.new("Attachment")
		attachment.Parent = band
		local flames = emitter(attachment, fireProps(26, 1.6))
		local embers = emitter(attachment, emberProps(6))
		table.insert(sources, { Attachment = attachment, Out = Vector3.new(math.cos(a), 0, math.sin(a)), Emitters = { flames, embers } })
	end
	animate(1.15, function(t)
		local r = radius * expoOut(math.min(t * 1.15 / 0.33, 1))
		for _, s in sources do
			s.Attachment.Position = s.Out * r
		end
		if t >= 1 then
			for _, s in sources do
				for _, e in s.Emitters do
					e.Enabled = false
				end
			end
		end
	end)
	expire(band, 2.4)
	sparks(centre + UP, 24, 22, 0.5, EMBER)
	-- black smoke torn off the flames and rising off the scorched ground
	for i = 1, 14 do
		local out = around()
		local from = centre + out * radius * rand(0.3, 0.95) + UP * 0.6
		later(0.12 + i * 0.035, puff, SMOKE, from, from + out * 0.8 + UP * rand(1.5, 3.2), rand(1.0, 1.4), rand(0.55, 0.9))
	end
	for _, target in data.Hits or {} do
		local root = rootOf(target)
		if root then
			pop(root.Position + UP * 0.4, 2, 0.12)
			faceRing(root.Position + UP * 0.4, neon(K.Flame[2]), 0.3, 1.4, 0.2)
			sparks(root.Position, 5, 8, 0.45, EMBER)
		end
	end
end

-- Ignited: the oil coat goes up in a column of flame that keeps burning (2 a second): flames licking
-- up the body, gold ash and smoke, an ember pop every second.
local function ignited(data)
	local target: Model? = data.Target
	local root = rootOf(target)
	if not target or not root then
		return
	end
	clearOil(target)
	local duration = data.Duration or 5
	pop(root.Position + UP * 0.6, 2.6, 0.16, Color3.fromRGB(255, 236, 200))
	faceRing(root.Position + UP * 0.6, neon(K.Flame[2]), 0.4, 2, 0.25)
	glow(target, "Burning", rgb({ 255, 140, 50 }), 0.6, rgb(K.Flame[3]), duration)
	-- the column as it goes up
	for i = 1, 6 do
		local a = i / 6 * TAU
		local offset = Vector3.new(math.cos(a) * 0.7, 0, math.sin(a) * 0.7)
		run(flameCard(), 0.6, function(t, age)
			local h = backOut(math.min(t * 4, 1)) * 1.8 * (1 - 0.4 * t) * (1 + 0.15 * math.sin(age * 30 + i))
			return facingCamera(ground(root.Position) + offset), 2.1, Vector3.new(1, h, 1)
		end, 0.4)
	end
	-- flames licking up the body for as long as it burns
	for i = 1, 3 do
		local offset = Vector3.new((i - 2) * 0.6, -1.2 + (i % 2) * 0.9, 0.2)
		run(flameCard(), duration, function(t, age)
			local h = (1 + 0.25 * math.sin(age * (22 + i * 5) + i)) * (if t > 0.9 then (1 - t) / 0.1 else 1)
			return facingCamera(root.Position + offset), 1.4, Vector3.new(1, math.max(h, 0.05), 1)
		end, 0.1)
	end
	riding(root, Vector3.new(0, -0.6, 0), duration, fireProps(45, 1.3, { Shape = Enum.ParticleEmitterShape.Cylinder, ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume }))
	riding(root, Vector3.new(0, 0, 0), duration, emberProps(14))
	riding(root, Vector3.new(0, 1.5, 0), duration, {
		Texture = SOFT,
		Color = ColorSequence.new(rgb(GOLD_LIGHT), EMBER),
		Rate = 10,
		Lifetime = NumberRange.new(0.6, 1),
		Speed = NumberRange.new(2, 4),
		SpreadAngle = Vector2.new(30, 30),
		EmissionDirection = Enum.NormalId.Top,
		Size = sequence(0, 0.12, 1, 0),
	})
	for tick = 1, math.floor(duration) do
		later(tick, function()
			if alive(target) then
				sparks(root.Position + UP * 0.5, 6, 8, 0.45, EMBER)
				pop(root.Position + UP * 0.5, 1.4, 0.1, EMBER)
				puff(SMOKE, root.Position + UP * 1.5, root.Position + UP * 3.2, 0.7, 0.35, UP * 0.5)
			end
		end)
	end
end

-- ======================================================================= events
local RUSH_DASHES = { CoinRush = true }

-- Draws the event if it is one of Mammon's; returns true when it replaces the generic effect.
function MammonFx.Handle(kind: string, data): boolean
	if kind == "Dash" then
		if data.AbilityId == "GildedRend" then
			rendDash(data)
			return true
		elseif RUSH_DASHES[data.AbilityId] then
			rush(data)
			return true
		end
	elseif kind == "ConeStrike" and data.AbilityId == "GildedRend" then
		rendSlash(data)
		return true
	elseif kind == "CastStarted" then
		local root = rootOf(data.Caster)
		if root and data.AbilityId == "GildedPyre" then
			pyreCast(root, data.Duration, AbilityDefinitions.GildedPyre.Area.Radius)
		end
		return false -- the generic cast bar and target preview still show
	elseif kind == "CastCancelled" or kind == "Interrupted" then
		local picker = data.Target and pickers[data.Target]
		if picker then
			pickers[data.Target] = nil
			picker.Gui:Destroy()
		end
	elseif kind == "ToggleStarted" and data.AbilityId == "AlchemistsGamble" then
		local root = rootOf(data.Caster)
		if root then
			newPicker(data.Caster, root, data.StartedAt, data.Interval, data.Duration)
		end
		return true
	elseif kind == "ToggleEnded" and data.AbilityId == "AlchemistsGamble" then
		-- stopped without a throw (timed out, cancelled, died): the plate shrinks away
		local picker = data.Caster and pickers[data.Caster]
		if picker and data.Reason ~= "Used" then
			pickers[data.Caster] = nil
			local plate = picker.Gui:FindFirstChildOfClass("Frame")
			local grow = plate and plate:FindFirstChildOfClass("UIScale")
			animate(0.12, function(t)
				if grow then
					grow.Scale = 1 - t
				end
			end, function()
				picker.Gui:Destroy()
			end)
		end
		return true
	elseif kind == "GambleThrown" then
		gambleThrown(data)
		return true
	elseif kind == "GambleLanded" then
		gambleLanded(data)
		return true
	elseif kind == "StatueStarted" then
		statueStarted(data)
		return true
	elseif kind == "StatueBurst" then
		statueBurst(data)
		return true
	elseif kind == "Immune" then
		immune(data)
	elseif kind == "OilThrown" then
		oilThrown(data)
		return true
	elseif kind == "OilPoolCreated" then
		oilPoolCreated(data)
		return true
	elseif kind == "OilPoolEnded" then
		oilPoolEnded(data)
		return true
	elseif kind == "StatusApplied" and data.Status == "Oiled" and data.Target then
		coatInOil(data.Target, data.Duration)
	elseif kind == "Ignited" then
		ignited(data)
		return true
	elseif kind == "AreaImpact" and data.AbilityId == "GildedPyre" then
		pyreBurst(data)
		return true
	elseif kind == "Death" and data.Target then
		clearOil(data.Target)
		for _, key in { "Gilded", "Toxin", "Frost", "Burning" } do
			unglow(data.Target, key)
		end
	end
	return false
end

-- The effect clock: timers and pieces advance each frame by the frame time * TimeScale (and hold still
-- during hit-stop), so effects can be frozen (TimeScale 0) and stepped (Advance) to inspect them.
MammonFx.TimeScale = 1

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
	if MammonFx.TimeScale > 0 then
		step(dt * MammonFx.TimeScale)
	end
end)

-- Steps the effect clock by `seconds` in 1/60 s steps (for inspecting frozen effects).
function MammonFx.Advance(seconds: number)
	for _ = 1, math.max(math.round(seconds * 60), 1) do
		step(1 / 60)
	end
end

return MammonFx
