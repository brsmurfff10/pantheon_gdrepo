-- Nyx's Nightfall as the "Low Fog Pool" approved in Blender (ArenaVFX/Nyx/nightfall, variant 1):
-- dense dark shadow fog hugging the ground across the zone, spreading out from Nyx when it is
-- cast, slowly churning while it lasts, with a few mint motes drifting up through it. The fog
-- sprite is a flipbook rendered from a smoke simulation with the same settings (fog_sprite.py).

local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local NightfallFx = {}

local FOG = "rbxassetid://120009489169857" -- 4x4 flipbook, white, the patch fills ~half of each cell
local MOTE = "rbxassetid://107282696611538" -- banded soft dot
local FOG_COLOR = Color3.fromRGB(30, 18, 52)
local FOG_EDGE = Color3.fromRGB(46, 32, 74)
local MINT = Color3.fromRGB(90, 255, 200)

local folder: Instance? = nil

function NightfallFx.Init(parent: Instance)
	folder = parent
end

local function sequence(...: number): NumberSequence
	local values = { ... }
	local points = {}
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	e.LightInfluence = 0
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

local function fogEmitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local base = {
		Texture = FOG,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		LightEmission = 0,
		Brightness = 1,
		Color = ColorSequence.new(FOG_EDGE, FOG_COLOR),
		Orientation = Enum.ParticleOrientation.FacingCamera,
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-12, 12),
	}
	for key, value in props do
		base[key] = value
	end
	return emitter(parent, base)
end

export type Pool = { Part: Part, Emitters: { ParticleEmitter }, Light: PointLight }

-- Starts the pool at `center` (floor level). Call Stop when the zone ends.
function NightfallFx.Start(center: Vector3, radius: number): Pool
	assert(folder, "NightfallFx.Init must be called first")
	local part = Instance.new("Part")
	part.Name = "NightfallPool"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.new(radius * 1.45, 0.2, radius * 1.45)
	part.CFrame = CFrame.new(center + Vector3.new(0, 0.25, 0))
	part.Parent = folder

	-- The cast: fog erupts from Nyx's feet and rolls outward to the pool's edge. These puffs stand
	-- up (camera-facing), so they start above the floor and are drawn in front of it.
	local burstHolder = Instance.new("Attachment")
	burstHolder.Position = Vector3.new(0, 1.8, 0)
	burstHolder.Parent = part
	local burst = fogEmitter(burstHolder, {
		EmissionDirection = Enum.NormalId.Top,
		SpreadAngle = Vector2.new(180, 0), -- a flat ring of directions around Nyx
		Lifetime = NumberRange.new(0.9, 1.3),
		Speed = NumberRange.new(12, 18),
		Drag = 2.6,
		Size = sequence(0, 6, 1, 13),
		Transparency = sequence(0, 0.4, 0.5, 0.45, 1, 1),
		ZOffset = 2,
	})
	burst:Emit(24)

	-- The pool: wide fog patches lying flat on the ground (moving straight up so they orient flat,
	-- barely moving), overlapping across the area, churning as their flipbook plays.
	local flat = {
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
		EmissionDirection = Enum.NormalId.Top,
		SpreadAngle = Vector2.new(0, 0),
		Speed = NumberRange.new(0.05, 0.15),
	}
	local function flatFog(props)
		for key, value in flat do
			props[key] = value
		end
		return fogEmitter(part, props)
	end
	local pool = flatFog({
		Rate = 44,
		Lifetime = NumberRange.new(1.8, 2.4),
		Size = sequence(0, 11, 1, 15),
		Transparency = sequence(0, 0.3, 1, 1),
		RotSpeed = NumberRange.new(-15, 15),
	})
	-- A denser layer near the centre, where Nyx hides.
	local core = flatFog({
		Rate = 8,
		Lifetime = NumberRange.new(1.6, 2.2),
		Size = sequence(0, 9, 1, 12),
		Transparency = sequence(0, 0.3, 1, 1),
		Color = ColorSequence.new(FOG_COLOR),
	})
	core.Shape = Enum.ParticleEmitterShape.Disc
	-- Lay down the first flat patches at once so the pool is there as soon as the burst rolls out.
	pool:Emit(26)
	core:Emit(6)
	-- Low drifting wisps standing just above the floor, so the pool has some height at its edges.
	local wisps = fogEmitter(part, {
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Rate = 10,
		Lifetime = NumberRange.new(1.6, 2.2),
		Speed = NumberRange.new(0.4, 1.2),
		SpreadAngle = Vector2.new(180, 180),
		Size = sequence(0, 5, 1, 8),
		Transparency = sequence(0, 0.55, 1, 1),
		ZOffset = 1.5,
	})

	-- Mint motes drifting up through the fog.
	local motes = emitter(part, {
		Texture = MOTE,
		Shape = Enum.ParticleEmitterShape.Cylinder,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		LightEmission = 1,
		Brightness = 2,
		Rate = 14,
		Lifetime = NumberRange.new(1.4, 2.2),
		Speed = NumberRange.new(0.3, 1),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, 0.8, 0),
		Size = sequence(0, 0, 0.2, 0.22, 0.8, 0.18, 1, 0),
		Transparency = sequence(0, 0.2, 1, 1),
		Color = ColorSequence.new(MINT),
		ZOffset = 1,
	})

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(110, 60, 200)
	light.Range = radius * 1.4
	light.Brightness = 0
	light.Parent = part
	TweenService:Create(light, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0.8 }):Play()

	return { Part = part, Emitters = { pool, core, wisps, motes }, Light = light }
end

-- Ends the pool: stops feeding fog and lets the live patches dissolve on their own.
function NightfallFx.Stop(pool: Pool)
	for _, e in pool.Emitters do
		e.Enabled = false
	end
	TweenService:Create(pool.Light, TweenInfo.new(1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
	Debris:AddItem(pool.Part, 2.6)
end

return NightfallFx
