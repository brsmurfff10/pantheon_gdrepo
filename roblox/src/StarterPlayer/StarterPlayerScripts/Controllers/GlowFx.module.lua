-- Glowing particle effects: layered additive sprites (energy wisps, sparks, flares, smoke and
-- shockwaves) rendered in Blender (see ArenaVFX/Nyx/poe). All sprites are white with alpha, so
-- each emitter tints them. Purely cosmetic and client-only; EffectsController calls Init.

local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local GlowFx = {}

local TEXTURES = {
	Wisp = "rbxassetid://89098456622187", -- 4x4 flipbook
	Smoke = "rbxassetid://85978123583046", -- 4x4 flipbook
	Spark = "rbxassetid://110902944443310",
	Flare = "rbxassetid://130671782879476",
	Shockwave = "rbxassetid://103756160072557",
	Strands = "rbxassetid://112649324719448",
}

local folder: Instance? = nil

function GlowFx.Init(parent: Instance)
	folder = parent
end

local function lighten(color: Color3, amount: number): Color3
	return color:Lerp(Color3.new(1, 1, 1), amount)
end

-- Ability colours are pastel; additive glow washes pastels to white, so effects use a richer
-- version that keeps its hue under bloom.
function GlowFx.Vivid(color: Color3): Color3
	local h, s, v = color:ToHSV()
	return Color3.fromHSV(h, math.min(1, s * 1.35 + 0.15), math.max(v, 0.85))
end

local function sequence(...: number): NumberSequence
	local points = {}
	local values = { ... }
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local function holder(position: Vector3): Part
	assert(folder, "GlowFx.Init must be called before creating effects")
	local part = Instance.new("Part")
	part.Name = "GlowFx"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.one * 0.2
	part.Position = position
	part.Parent = folder
	return part
end

-- Emitters default to additive glow (LightEmission 1) and do not emit on their own unless Rate
-- is given; one-shot effects call :Emit.
local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.LightEmission = 1
	e.LightInfluence = 0
	-- Additive sprites stack quickly under the arena's bloom; at 1 they keep their hue instead of
	-- clipping to white.
	e.Brightness = 1
	e.Rate = 0
	e.Speed = NumberRange.new(0)
	e.Lifetime = NumberRange.new(0.3)
	e.Rotation = NumberRange.new(0, 360)
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

export type Projectile = { Part: Part, Emitters: { ParticleEmitter }, Trail: Trail, Light: PointLight }

-- A glowing bolt: hot flickering core, an energy wake left behind it, sparks shed backwards,
-- a short strand trail and a travelling light. Move it with PlaceProjectile.
function GlowFx.NewProjectile(color: Color3, radius: number, position: Vector3): Projectile
	local part = holder(position)
	color = GlowFx.Vivid(color)
	local hot = lighten(color, 0.25)
	local emitters = {
		emitter(part, {
			Name = "Core",
			Texture = TEXTURES.Flare,
			LockedToPart = true,
			Rate = 40,
			Lifetime = NumberRange.new(0.06, 0.1),
			Size = sequence(0, radius * 4, 1, radius * 3),
			Transparency = sequence(0, 0.2, 1, 0.5),
			Color = ColorSequence.new(hot),
			ZOffset = 1,
		}),
		emitter(part, {
			Name = "Wake",
			Texture = TEXTURES.Wisp,
			FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
			FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
			Rate = 70,
			Lifetime = NumberRange.new(0.25, 0.4),
			Size = sequence(0, radius * 2.5, 1, radius * 5),
			Transparency = sequence(0, 0.35, 1, 1),
			Color = ColorSequence.new(hot, color),
			Speed = NumberRange.new(0.5, 1.5),
			SpreadAngle = Vector2.new(180, 180),
			Drag = 4,
		}),
		emitter(part, {
			Name = "Sparks",
			Texture = TEXTURES.Spark,
			Orientation = Enum.ParticleOrientation.VelocityParallel,
			EmissionDirection = Enum.NormalId.Back,
			Rate = 30,
			Lifetime = NumberRange.new(0.15, 0.3),
			Size = sequence(0, 0.9, 1, 0),
			Color = ColorSequence.new(hot),
			Speed = NumberRange.new(6, 12),
			SpreadAngle = Vector2.new(35, 35),
			Drag = 5,
			Rotation = NumberRange.new(0),
		}),
	}
	local left = Instance.new("Attachment")
	left.Position = Vector3.new(-radius * 1.1, 0, 0)
	left.Parent = part
	local right = Instance.new("Attachment")
	right.Position = Vector3.new(radius * 1.1, 0, 0)
	right.Parent = part
	local trail = Instance.new("Trail")
	trail.Attachment0 = left
	trail.Attachment1 = right
	trail.Texture = TEXTURES.Strands
	trail.TextureMode = Enum.TextureMode.Stretch
	trail.Lifetime = 0.16
	trail.MinLength = 0.05
	trail.FaceCamera = true
	trail.LightEmission = 1
	trail.LightInfluence = 0
	trail.Brightness = 1
	trail.Color = ColorSequence.new(hot, color)
	trail.Transparency = sequence(0, 0.1, 1, 1)
	trail.WidthScale = sequence(0, 1, 1, 0.2)
	trail.Parent = part
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 10
	light.Brightness = 3
	light.Parent = part
	return { Part = part, Emitters = emitters, Trail = trail, Light = light }
end

function GlowFx.PlaceProjectile(projectile: Projectile, position: Vector3, direction: Vector3)
	projectile.Part.CFrame = if direction.Magnitude > 0.01
		then CFrame.lookAt(position, position + direction)
		else CFrame.new(position)
end

-- Stops emitting at the final position and lets the wake and trail finish before cleanup.
function GlowFx.EndProjectile(projectile: Projectile, position: Vector3)
	projectile.Part.Position = position
	for _, e in projectile.Emitters do
		e.Enabled = false
	end
	projectile.Light.Enabled = false
	Debris:AddItem(projectile.Part, 0.5)
end

-- Impact: a white-hot flash, an energy burst, a spray of sparks that fall, a ground shockwave,
-- lingering smoke and a light pulse. scale 1 suits a dagger hit.
function GlowFx.Impact(position: Vector3, color: Color3, scale: number, smokeColor: Color3?)
	local part = holder(position)
	color = GlowFx.Vivid(color)
	local hot = lighten(color, 0.3)
	emitter(part, {
		Texture = TEXTURES.Flare,
		Lifetime = NumberRange.new(0.16),
		Size = sequence(0, 2 * scale, 0.3, 5 * scale, 1, 4 * scale),
		Transparency = sequence(0, 0.1, 0.4, 0.35, 1, 1),
		Color = ColorSequence.new(hot),
		ZOffset = 2,
	}):Emit(1)
	emitter(part, {
		Texture = TEXTURES.Wisp,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		Lifetime = NumberRange.new(0.35, 0.55),
		Size = sequence(0, 2 * scale, 1, 5 * scale),
		Transparency = sequence(0, 0.25, 1, 1),
		Color = ColorSequence.new(hot, color),
		Speed = NumberRange.new(4 * scale, 9 * scale),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 7,
		RotSpeed = NumberRange.new(-90, 90),
	}):Emit(6)
	emitter(part, {
		Texture = TEXTURES.Spark,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Lifetime = NumberRange.new(0.25, 0.5),
		Size = sequence(0, 1.1 * scale, 1, 0),
		Color = ColorSequence.new(hot),
		Speed = NumberRange.new(14 * scale, 28 * scale),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, -35, 0),
		Drag = 4,
		Rotation = NumberRange.new(0),
	}):Emit(math.round(16 * scale))
	emitter(part, {
		Texture = TEXTURES.Shockwave,
		Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
		EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(0.01),
		Lifetime = NumberRange.new(0.32),
		Size = sequence(0, 1 * scale, 1, 9 * scale),
		Transparency = sequence(0, 0.2, 0.6, 0.45, 1, 1),
		Color = ColorSequence.new(color),
	}):Emit(1)
	emitter(part, {
		Texture = TEXTURES.Smoke,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		LightEmission = 0,
		Brightness = 1,
		Lifetime = NumberRange.new(0.7, 1),
		Size = sequence(0, 2.5 * scale, 1, 6 * scale),
		Transparency = sequence(0, 0.35, 1, 1),
		Color = ColorSequence.new(smokeColor or color:Lerp(Color3.new(0, 0, 0), 0.6)),
		Speed = NumberRange.new(1, 2.5),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 2,
		RotSpeed = NumberRange.new(-40, 40),
		ZOffset = -1,
	}):Emit(3)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 14 * scale
	light.Brightness = 4
	light.Parent = part
	TweenService:Create(light, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
	Debris:AddItem(part, 1.2)
end

-- Small one-shot helpers shared by the effects below.
local function emitWisps(part: BasePart, color: Color3, count: number, size: number, speed: number, lifetime: number)
	emitter(part, {
		Texture = TEXTURES.Wisp,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		Lifetime = NumberRange.new(lifetime * 0.8, lifetime * 1.2),
		Size = sequence(0, size, 1, size * 2),
		Transparency = sequence(0, 0.25, 1, 1),
		Color = ColorSequence.new(lighten(color, 0.3), color),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 5,
		RotSpeed = NumberRange.new(-90, 90),
	}):Emit(count)
end

local function emitSparks(part: BasePart, color: Color3, count: number, speed: number, gravity: number)
	emitter(part, {
		Texture = TEXTURES.Spark,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Lifetime = NumberRange.new(0.2, 0.45),
		Size = sequence(0, 1, 1, 0),
		Color = ColorSequence.new(lighten(color, 0.3)),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, -gravity, 0),
		Drag = 4,
		Rotation = NumberRange.new(0),
	}):Emit(count)
end

local function emitSmoke(part: BasePart, color: Color3, count: number, size: number, lifetime: number)
	emitter(part, {
		Texture = TEXTURES.Smoke,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		LightEmission = 0,
		Lifetime = NumberRange.new(lifetime * 0.8, lifetime * 1.2),
		Size = sequence(0, size, 1, size * 2.2),
		Transparency = sequence(0, 0.3, 1, 1),
		Color = ColorSequence.new(color),
		Speed = NumberRange.new(0.8, 2.2),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 2,
		RotSpeed = NumberRange.new(-40, 40),
		ZOffset = -1,
	}):Emit(count)
end

local function flash(part: BasePart, color: Color3, size: number, lifetime: number)
	emitter(part, {
		Texture = TEXTURES.Flare,
		Lifetime = NumberRange.new(lifetime),
		Size = sequence(0, size * 0.4, 0.3, size, 1, size * 0.8),
		Transparency = sequence(0, 0.1, 0.4, 0.35, 1, 1),
		Color = ColorSequence.new(lighten(color, 0.3)),
		ZOffset = 2,
	}):Emit(1)
end

local function pulseLight(part: BasePart, color: Color3, range: number, brightness: number, time: number)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Parent = part
	TweenService:Create(light, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
end

-- A puff of smoke shot through with energy: blinks, vanishing, fizzled casts.
function GlowFx.Poof(position: Vector3, color: Color3, scale: number, smokeColor: Color3)
	color = GlowFx.Vivid(color)
	local part = holder(position)
	flash(part, color, 3.5 * scale, 0.16)
	emitWisps(part, color, math.round(5 * scale + 1), 1.8 * scale, 6 * scale, 0.45)
	emitSmoke(part, smokeColor, math.round(4 * scale + 1), 2.4 * scale, 0.8)
	emitSparks(part, color, math.round(8 * scale), 12 * scale, 20)
	pulseLight(part, color, 10 * scale, 3, 0.3)
	Debris:AddItem(part, 1.3)
end

-- Large ground strike (Earthshatter, Astral Barrage, Nightfall's arrival): an Impact at the
-- centre plus energy, sparks and smoke spread across the whole area and a wide shockwave.
function GlowFx.Nova(position: Vector3, color: Color3, radius: number, smokeColor: Color3)
	GlowFx.Impact(position, color, math.clamp(radius / 3, 0.8, 2.5), smokeColor)
	color = GlowFx.Vivid(color)
	local area = holder(position)
	area.Size = Vector3.new(radius * 1.6, 0.5, radius * 1.6)
	local scatter = { Shape = Enum.ParticleEmitterShape.Box, EmissionDirection = Enum.NormalId.Top }
	local wisps = emitter(area, {
		Texture = TEXTURES.Wisp,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		Shape = scatter.Shape,
		EmissionDirection = scatter.EmissionDirection,
		Lifetime = NumberRange.new(0.4, 0.7),
		Size = sequence(0, 2, 1, 4),
		Transparency = sequence(0, 0.3, 1, 1),
		Color = ColorSequence.new(lighten(color, 0.3), color),
		Speed = NumberRange.new(2, 6),
		SpreadAngle = Vector2.new(25, 25),
		Drag = 3,
	})
	wisps:Emit(math.round(radius * 1.6))
	emitter(area, {
		Texture = TEXTURES.Spark,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Shape = scatter.Shape,
		EmissionDirection = scatter.EmissionDirection,
		Lifetime = NumberRange.new(0.3, 0.6),
		Size = sequence(0, 1.2, 1, 0),
		Color = ColorSequence.new(lighten(color, 0.3)),
		Speed = NumberRange.new(10, 22),
		SpreadAngle = Vector2.new(30, 30),
		Acceleration = Vector3.new(0, -40, 0),
		Rotation = NumberRange.new(0),
	}):Emit(math.round(radius * 3))
	emitter(area, {
		Texture = TEXTURES.Smoke,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		LightEmission = 0,
		Shape = scatter.Shape,
		EmissionDirection = scatter.EmissionDirection,
		Lifetime = NumberRange.new(0.8, 1.3),
		Size = sequence(0, 3, 1, 7),
		Transparency = sequence(0, 0.35, 1, 1),
		Color = ColorSequence.new(smokeColor),
		Speed = NumberRange.new(1, 3),
		Drag = 1.5,
		RotSpeed = NumberRange.new(-30, 30),
		ZOffset = -1,
	}):Emit(math.round(radius * 0.8))
	emitter(area, {
		Texture = TEXTURES.Shockwave,
		Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
		EmissionDirection = Enum.NormalId.Top,
		Shape = Enum.ParticleEmitterShape.Box,
		Speed = NumberRange.new(0.01),
		Lifetime = NumberRange.new(0.45),
		Size = sequence(0, radius * 0.6, 1, radius * 2.6),
		Transparency = sequence(0, 0.15, 0.6, 0.4, 1, 1),
		Color = ColorSequence.new(color),
	}):Emit(1)
	pulseLight(area, color, radius * 3, 5, 0.5)
	Debris:AddItem(area, 1.6)
end

-- Melee swing: energy sweeps across the arc in quick steps, throwing sparks outward.
function GlowFx.Slash(origin: Vector3, direction: Vector3, range: number, angle: number, color: Color3, smokeColor: Color3?)
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 0.01 then
		return
	end
	color = GlowFx.Vivid(color)
	flat = flat.Unit
	local steps = math.max(math.ceil(angle / 15), 4)
	local radius = range * 0.7
	local facing = CFrame.lookAt(origin, origin + flat)
	for i = 0, steps - 1 do
		local yaw = math.rad(-angle / 2 + angle * (i + 0.5) / steps)
		local outward = (facing * CFrame.Angles(0, -yaw, 0)).LookVector
		local tangent = outward:Cross(Vector3.yAxis)
		local point = origin + outward * radius
		task.delay(0.12 * i / steps, function()
			local part = holder(point)
			part.CFrame = CFrame.lookAt(point, point + tangent)
			emitter(part, {
				Texture = TEXTURES.Wisp,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
				EmissionDirection = Enum.NormalId.Front,
				Lifetime = NumberRange.new(0.2, 0.32),
				Size = sequence(0, range * 0.35, 1, range * 0.55),
				Transparency = sequence(0, 0.2, 1, 1),
				Color = ColorSequence.new(lighten(color, 0.35), color),
				Speed = NumberRange.new(6, 10),
				SpreadAngle = Vector2.new(15, 15),
				Drag = 8,
			}):Emit(2)
			local sparks = emitter(part, {
				Texture = TEXTURES.Spark,
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				Lifetime = NumberRange.new(0.15, 0.3),
				Size = sequence(0, 0.9, 1, 0),
				Color = ColorSequence.new(lighten(color, 0.3)),
				Speed = NumberRange.new(10, 18),
				SpreadAngle = Vector2.new(25, 25),
				Drag = 4,
				Rotation = NumberRange.new(0),
			})
			part.CFrame = CFrame.lookAt(point, point + outward)
			sparks.EmissionDirection = Enum.NormalId.Front
			sparks:Emit(2)
			if smokeColor then
				emitSmoke(part, smokeColor, 1, 1.6, 0.6)
			end
			Debris:AddItem(part, 1)
		end)
	end
	local center = holder(origin + flat * radius * 0.6)
	pulseLight(center, color, range * 1.6, 3, 0.25)
	Debris:AddItem(center, 0.4)
end

-- A dash or knockback path: energy and smoke left along it, front to back.
function GlowFx.Streak(from: Vector3, to: Vector3, color: Color3?, smokeColor: Color3)
	local vivid = color and GlowFx.Vivid(color)
	local length = (to - from).Magnitude
	local steps = math.clamp(math.floor(length / 1.6), 2, 10)
	for i = 0, steps do
		local point = from:Lerp(to, i / steps)
		task.delay(0.02 * i, function()
			local part = holder(point)
			if vivid then
				emitWisps(part, vivid, 1, 1.6, 2, 0.35)
				if i % 2 == 0 then
					emitSparks(part, vivid, 1, 6, 10)
				end
			end
			emitSmoke(part, smokeColor, 1, 1.4, 0.6)
			Debris:AddItem(part, 1)
		end)
	end
end

-- Persistent effects return a handle; the caller moves them each frame and stops them.
export type Persistent = { Part: Part, Emitters: { ParticleEmitter }, Light: PointLight?, Core: ParticleEmitter? }

local function stopPersistent(effect: Persistent, linger: number)
	for _, e in effect.Emitters do
		e.Enabled = false
	end
	if effect.Light then
		effect.Light.Enabled = false
	end
	Debris:AddItem(effect.Part, linger)
end
GlowFx.Stop = stopPersistent

-- Cast wind-up: sparks streak inward to the hand while a core of light grows.
function GlowFx.NewGather(color: Color3, position: Vector3): Persistent
	color = GlowFx.Vivid(color)
	local part = holder(position)
	part.Size = Vector3.one * 4.5
	local converge = emitter(part, {
		Texture = TEXTURES.Spark,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		Rate = 45,
		Lifetime = NumberRange.new(0.28),
		Speed = NumberRange.new(7, 8),
		Size = sequence(0, 0.3, 0.6, 0.8, 1, 0.1),
		Transparency = sequence(0, 1, 0.3, 0.1, 1, 0.3),
		Color = ColorSequence.new(lighten(color, 0.3)),
		Rotation = NumberRange.new(0),
	})
	local swirl = emitter(part, {
		Texture = TEXTURES.Wisp,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		Rate = 18,
		Lifetime = NumberRange.new(0.3),
		Speed = NumberRange.new(6),
		Size = sequence(0, 1.6, 1, 0.6),
		Transparency = sequence(0, 0.8, 0.5, 0.3, 1, 1),
		Color = ColorSequence.new(color),
	})
	local core = emitter(part, {
		Texture = TEXTURES.Flare,
		LockedToPart = true,
		Rate = 35,
		Lifetime = NumberRange.new(0.08),
		Size = sequence(0, 0.6, 1, 0.5),
		Color = ColorSequence.new(lighten(color, 0.4)),
		ZOffset = 1,
	})
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 8
	light.Brightness = 1
	light.Parent = part
	return { Part = part, Emitters = { converge, swirl, core }, Light = light, Core = core }
end

function GlowFx.UpdateGather(effect: Persistent, position: Vector3, progress: number)
	effect.Part.Position = position
	local size = 0.6 + 2.4 * progress
	;(effect.Core :: ParticleEmitter).Size = sequence(0, size, 1, size * 0.85)
	;(effect.Light :: PointLight).Brightness = 1 + 3 * progress
end

-- Counter stance: a shimmering shell of energy around the combatant. Move with Move.
function GlowFx.NewShell(color: Color3, position: Vector3, diameter: number): Persistent
	color = GlowFx.Vivid(color)
	local part = holder(position)
	part.Size = Vector3.one * diameter
	local shimmer = emitter(part, {
		Texture = TEXTURES.Wisp,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		LockedToPart = true,
		Rate = 45,
		Lifetime = NumberRange.new(0.25, 0.4),
		Speed = NumberRange.new(0),
		Size = sequence(0, 1.2, 1, 2),
		Transparency = sequence(0, 0.45, 1, 1),
		Color = ColorSequence.new(lighten(color, 0.3), color),
	})
	local motes = emitter(part, {
		Texture = TEXTURES.Flare,
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		Rate = 20,
		Lifetime = NumberRange.new(0.3, 0.5),
		Speed = NumberRange.new(0.5, 1),
		Size = sequence(0, 0.5, 1, 0),
		Color = ColorSequence.new(lighten(color, 0.4)),
	})
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = diameter * 1.6
	light.Brightness = 2
	light.Parent = part
	return { Part = part, Emitters = { shimmer, motes }, Light = light }
end

-- Lingering zone (Nightfall): smoke rolling off the rim and energy drifting up inside.
function GlowFx.NewAura(position: Vector3, radius: number, color: Color3, smokeColor: Color3): Persistent
	color = GlowFx.Vivid(color)
	local part = holder(position)
	part.Size = Vector3.new(radius * 2, 0.4, radius * 2)
	part.CFrame = CFrame.new(position)
	local rim = emitter(part, {
		Texture = TEXTURES.Smoke,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		LightEmission = 0,
		Shape = Enum.ParticleEmitterShape.Cylinder,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		Rate = radius * 3,
		Lifetime = NumberRange.new(1, 1.6),
		Speed = NumberRange.new(0.3, 1),
		Acceleration = Vector3.new(0, 1.5, 0),
		Size = sequence(0, 3, 1, 6),
		Transparency = sequence(0, 1, 0.25, 0.4, 1, 1),
		Color = ColorSequence.new(smokeColor),
		RotSpeed = NumberRange.new(-20, 20),
	})
	local inside = emitter(part, {
		Texture = TEXTURES.Wisp,
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		Shape = Enum.ParticleEmitterShape.Cylinder,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Rate = radius * 1.2,
		Lifetime = NumberRange.new(0.8, 1.2),
		Speed = NumberRange.new(0.5, 1.5),
		EmissionDirection = Enum.NormalId.Top,
		Size = sequence(0, 1.5, 1, 3),
		Transparency = sequence(0, 1, 0.3, 0.4, 1, 1),
		-- Zone colours tend to be dark (Nightfall); lift them so the energy reads against the floor.
		Color = ColorSequence.new(lighten(color, 0.4), color),
	})
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = radius * 1.5
	light.Brightness = 1.5
	light.Parent = part
	return { Part = part, Emitters = { rim, inside }, Light = light }
end

-- A glowing bolt that falls from the sky onto a point over `duration`, used as the warning for
-- area strikes. The landing itself is a separate Nova.
function GlowFx.Comet(from: Vector3, to: Vector3, duration: number, color: Color3)
	local comet = GlowFx.NewProjectile(color, 0.9, from)
	GlowFx.PlaceProjectile(comet, from, to - from)
	TweenService:Create(comet.Part, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		CFrame = CFrame.lookAt(to, to + (to - from)),
	}):Play()
	task.delay(duration, GlowFx.EndProjectile, comet, to)
end

return GlowFx
