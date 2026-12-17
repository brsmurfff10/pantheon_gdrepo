-- Nyx's thrown dagger (Umbral Dagger, Shadow Blades): the 3D look approved in Blender
-- (ArenaVFX/Nyx/dagger3d), rebuilt from the same meshes (NyxDaggerMeshes) at runtime.
--
--   Cast (NewCast): a lane on the floor whose fill races to its arrow tip over the cast time,
--     shadow glints streaming into the hand, and the blade growing there.
--   Flight (Spawn/Move): a spinning dark blade inside a glowing mint edge shell, three fading
--     afterimages, three corkscrew energy ribbons (trails from orbiting attachments), a glint
--     particle trail and a travelling light.
--   End (Finish): "Hit" sweeps a fanged crescent across the target with shards and a shadow burst;
--     anything else shatters the blade into drifting shards. Never an explosion.
--
-- play(origin, direction) simulates a whole flight for testing.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local MESHES = require(script.Parent.NyxDaggerMeshes)
local MeshLibrary = require(script.Parent.MeshLibrary)

local NyxDaggerFx = {}
-- False when some meshes could not be loaded; EffectsController then uses the generic glow effects.
NyxDaggerFx.Ready = false

local TEX = {
	Shard = "rbxassetid://118736531110491",
	Sliver = "rbxassetid://133070052878787",
	Trail = "rbxassetid://79626073838039",
	Smoke = "rbxassetid://85978123583046", -- 4x4 flipbook, white, tinted here
}
local MINT = Color3.fromRGB(80, 255, 195)
local STEEL = Color3.fromRGB(24, 18, 40)
local SHADOW = Color3.fromRGB(70, 40, 120)
local WHITE = Color3.new(1, 1, 1)

local BLADE_CENTER = 1.7 -- studs from the guard to the middle of the blade (mesh origin is the guard)
local SPIN_RATE = 7 * math.pi * 2 -- blade roll, radians per second
local RIBBON_SPIN = -5 * math.pi * 2
local GHOST_SPACING = 1.6 -- studs between afterimages
local GHOSTS = { 0.62, 0.76, 0.88 } -- transparency, nearest first

local folder: Instance? = nil
local templates: { [string]: MeshPart } = {}

function NyxDaggerFx.Init(parent: Instance)
	folder = parent
	local ready
	templates, ready = MeshLibrary.Load("NyxFx_", MESHES)
	NyxDaggerFx.Ready = ready
end

local function sequence(...: number): NumberSequence
	local values = { ... }
	local points = {}
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local function mesh(name: string, props: { [string]: any }): MeshPart
	assert(folder, "NyxDaggerFx.Init must be called first")
	local part = templates[name]:Clone()
	for key, value in props do
		(part :: any)[key] = value
	end
	part.Parent = folder
	return part
end

local function glowMesh(name: string, transparency: number): MeshPart
	return mesh(name, { Material = Enum.Material.Neon, Color = MINT, Transparency = transparency })
end

local function holder(cframe: CFrame): Part
	assert(folder, "NyxDaggerFx.Init must be called first")
	local part = Instance.new("Part")
	part.Name = "NyxDaggerFx"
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
	e.Brightness = 1.5
	e.Rate = 0
	e.Color = ColorSequence.new(WHITE)
	e.Rotation = NumberRange.new(0)
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

-- One-shot spray of sprites from `at` along its LookVector.
local function spray(at: CFrame, texture: string, count: number, props: { [string]: any }, linger: number?)
	local part = holder(at)
	local e = emitter(part, {
		Texture = texture,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Front,
		Lifetime = NumberRange.new(0.12, 0.2),
		Speed = NumberRange.new(16, 26),
		SpreadAngle = Vector2.new(30, 30),
		Drag = 5,
		Size = sequence(0, 1.1, 1, 0),
		Transparency = sequence(0, 0, 0.7, 0.2, 1, 1),
	})
	for key, value in props do
		(e :: any)[key] = value
	end
	e:Emit(count)
	Debris:AddItem(part, linger or 1.2)
end

local function smokePuff(at: Vector3, count: number, size: number)
	spray(CFrame.new(at), TEX.Smoke, count, {
		FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot,
		Orientation = Enum.ParticleOrientation.FacingCamera,
		LightEmission = 0,
		Brightness = 1,
		Color = ColorSequence.new(SHADOW),
		Lifetime = NumberRange.new(0.6, 0.9),
		Speed = NumberRange.new(1, 3),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 2,
		Size = sequence(0, size, 1, size * 2.2),
		Transparency = sequence(0, 0.25, 1, 1),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-40, 40),
	}, 2)
end

-- A 3D crystal shard flung along `velocity`, spinning, slowing and shrinking away.
local function flingShard(from: Vector3, velocity: Vector3, life: number, scale: number, gravity: number?)
	local shard = glowMesh("Shard", 0.05)
	local base = shard.Size * scale
	shard.Size = base * 0.6
	local spin = CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
	shard.CFrame = CFrame.lookAt(from, from + velocity) * spin
	local finish = from + velocity * life + Vector3.new(0, -(gravity or 0), 0)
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

local function coneDirection(forward: Vector3, degrees: number, lift: number): Vector3
	local yaw = math.rad((math.random() * 2 - 1) * degrees)
	local flat = (CFrame.Angles(0, yaw, 0) * Vector3.new(forward.X, 0, forward.Z)).Unit
	return (flat + Vector3.new(0, math.random() * lift, 0)).Unit
end

export type Ribbon = { A0: Attachment, A1: Attachment, Radius: number, Width: number, Phase: number }
export type Handle = {
	Part: Part, -- invisible carrier of the ribbons, particle trail and light
	Core: MeshPart,
	Edge: MeshPart,
	Ghosts: { MeshPart },
	Ribbons: { Ribbon },
	Trails: { Trail },
	Emitters: { ParticleEmitter },
	Light: PointLight,
	Born: number,
	Path: { Vector3 }, -- recent positions, newest first (for the afterimages)
	Finished: boolean,
}

local function bladeFrame(position: Vector3, direction: Vector3, roll: number): CFrame
	return CFrame.lookAt(position, position + direction) * CFrame.Angles(0, 0, roll) * CFrame.new(0, 0, BLADE_CENTER)
end

-- Throw burst at the hand: a fan of streaks, a few shards and a gust of shadow smoke.
local function burst(origin: Vector3, direction: Vector3)
	local at = CFrame.lookAt(origin, origin + direction)
	spray(at, TEX.Sliver, 8, { SpreadAngle = Vector2.new(38, 20) })
	for _ = 1, 4 do
		flingShard(origin, coneDirection(direction, 70, 0.5) * (5 + math.random() * 4), 0.22, 0.7)
	end
	smokePuff(origin + direction * 0.8, 2, 2.2)
end

function NyxDaggerFx.Spawn(origin: Vector3, direction: Vector3): Handle
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	local carrier = holder(CFrame.lookAt(origin, origin + dir))
	local handle: Handle = {
		Part = carrier,
		Core = mesh("Blade", { Material = Enum.Material.Metal, Color = STEEL, Reflectance = 0.15 }),
		Edge = glowMesh("BladeEdge", 0.3),
		Ghosts = {},
		Ribbons = {},
		Trails = {},
		Emitters = {},
		Light = Instance.new("PointLight"),
		Born = os.clock(),
		Path = { origin },
		Finished = false,
	}
	for i, transparency in GHOSTS do
		handle.Ghosts[i] = glowMesh("BladeEdge", transparency)
	end
	-- Corkscrew ribbons: a Trail between two attachments that orbit the flight axis.
	for _, spec in { { 0.8, 0.55, 0, 0.085 }, { 0.8, 0.55, math.pi, 0.085 }, { 0.42, 0.3, math.pi / 2, 0.06 } } do
		local a0 = Instance.new("Attachment")
		a0.Parent = carrier
		local a1 = Instance.new("Attachment")
		a1.Parent = carrier
		local trail = Instance.new("Trail")
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Texture = TEX.Trail
		trail.TextureMode = Enum.TextureMode.Stretch
		trail.LightEmission = 1
		trail.LightInfluence = 0
		trail.Brightness = 1.6
		trail.FaceCamera = false
		trail.Lifetime = spec[4]
		trail.MinLength = 0.02
		trail.Transparency = sequence(0, 0.05, 0.6, 0.45, 1, 1)
		trail.WidthScale = sequence(0, 1, 1, 0.3)
		trail.Parent = carrier
		table.insert(handle.Trails, trail)
		table.insert(handle.Ribbons, { A0 = a0, A1 = a1, Radius = spec[1], Width = spec[2], Phase = spec[3] })
	end
	-- Particle trail: tumbling glints drifting up and back, and sparks peeling off behind.
	table.insert(handle.Emitters, emitter(carrier, {
		Texture = TEX.Shard,
		Rate = 70,
		Lifetime = NumberRange.new(0.25, 0.45),
		Speed = NumberRange.new(1.5, 4),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 5, 0),
		Drag = 2,
		Size = sequence(0, 0.45, 1, 0),
		Transparency = sequence(0, 0.05, 1, 1),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-300, 300),
	}))
	table.insert(handle.Emitters, emitter(carrier, {
		Texture = TEX.Sliver,
		Rate = 35,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Back,
		Lifetime = NumberRange.new(0.1, 0.18),
		Speed = NumberRange.new(6, 10),
		SpreadAngle = Vector2.new(20, 20),
		Size = sequence(0, 0.7, 1, 0),
	}))
	handle.Light.Color = MINT
	handle.Light.Range = 12
	handle.Light.Brightness = 2.5
	handle.Light.Parent = carrier

	burst(origin, dir)
	NyxDaggerFx.Move(handle, origin, dir)
	return handle
end

function NyxDaggerFx.Move(handle: Handle, position: Vector3, direction: Vector3)
	if handle.Finished then
		return
	end
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	local age = os.clock() - handle.Born
	local grow = math.clamp(age / 0.05, 0.35, 1) -- the blade snaps in over its first frames
	handle.Part.CFrame = CFrame.lookAt(position, position + dir)
	local frame = bladeFrame(position, dir, age * SPIN_RATE)
	handle.Core.CFrame = frame
	handle.Edge.CFrame = frame
	handle.Core.Size = templates.Blade.Size * grow
	handle.Edge.Size = templates.BladeEdge.Size * grow
	-- Afterimages trail along the path actually travelled.
	local path = handle.Path
	if (path[1] - position).Magnitude > 0.05 then
		table.insert(path, 1, position)
		path[12] = nil
	end
	for i, ghost in handle.Ghosts do
		local back = GHOST_SPACING * i
		local at = position - dir * math.min(back, (position - path[#path]).Magnitude)
		ghost.CFrame = bladeFrame(at, dir, age * SPIN_RATE - i * 0.6)
		ghost.Size = templates.BladeEdge.Size * grow
	end
	-- Ribbon attachments orbit the flight axis; their trails draw the corkscrews.
	local angle = age * RIBBON_SPIN
	for _, ribbon in handle.Ribbons do
		local a = angle + ribbon.Phase
		local radial = Vector3.new(math.cos(a), math.sin(a), 0)
		local scale = math.clamp(age / 0.07, 0.15, 1)
		ribbon.A0.Position = radial * (ribbon.Radius - ribbon.Width / 2) * scale + Vector3.new(0, 0, 0.6)
		ribbon.A1.Position = radial * (ribbon.Radius + ribbon.Width / 2) * scale + Vector3.new(0, 0, 0.6)
	end
end

local function retire(handle: Handle)
	handle.Finished = true
	for _, e in handle.Emitters do
		e.Enabled = false
	end
	for _, t in handle.Trails do
		t.Enabled = false
	end
	TweenService:Create(handle.Light, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
	local fade = TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	for _, part in { handle.Core, handle.Edge, table.unpack(handle.Ghosts) } do
		TweenService:Create(part, fade, { Transparency = 1, Size = part.Size * 0.6 }):Play()
		Debris:AddItem(part, 0.12)
	end
	Debris:AddItem(handle.Part, 0.6)
end

-- Fanged crescent sweeping across whatever was hit.
local function slash(point: Vector3, direction: Vector3)
	local crescent = glowMesh("Slash", 0.05)
	local base = templates.Slash.Size
	local yaw = CFrame.lookAt(point, point + direction)
	crescent.Size = base * 1.0
	crescent.CFrame = yaw * CFrame.Angles(0, math.rad(40), 0) * CFrame.Angles(math.rad(-12), 0, 0)
	local sweep = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(crescent, TweenInfo.new(0.08, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = base * 2.4 }):Play()
	TweenService:Create(crescent, sweep, { CFrame = yaw * CFrame.Angles(0, math.rad(-25), 0) * CFrame.Angles(math.rad(-12), 0, 0) }):Play()
	task.delay(0.08, function()
		if crescent.Parent then
			TweenService:Create(crescent, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = base * 2.8,
				Transparency = 1,
			}):Play()
		end
	end)
	Debris:AddItem(crescent, 0.32)
end

function NyxDaggerFx.Finish(handle: Handle, position: Vector3, direction: Vector3, reason: string)
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	NyxDaggerFx.Move(handle, position, dir)
	retire(handle)
	local at = CFrame.lookAt(position, position + dir)
	if reason == "Hit" then
		slash(position - dir * 0.6, dir)
		spray(at, TEX.Sliver, 6, { SpreadAngle = Vector2.new(28, 20), Speed = NumberRange.new(18, 28) })
		for _ = 1, 5 do
			flingShard(position, coneDirection(dir, 45, 0.6) * (8 + math.random() * 6), 0.3, 0.75, 1.2)
		end
		-- Shadow wound: glints burst off the target's body, and a puff of shadow smoke.
		spray(CFrame.new(position), TEX.Shard, 12, {
			Orientation = Enum.ParticleOrientation.FacingCamera,
			EmissionDirection = Enum.NormalId.Top,
			SpreadAngle = Vector2.new(180, 180),
			Speed = NumberRange.new(4, 9),
			Lifetime = NumberRange.new(0.2, 0.3),
			Size = sequence(0, 0.6, 1, 0),
			Rotation = NumberRange.new(0, 360),
			RotSpeed = NumberRange.new(-300, 300),
		})
		smokePuff(position + dir * 0.4, 3, 2.6)
	else
		-- Break-up at max range (or a wall / counter): the blade shatters into drifting shards.
		for _ = 1, 10 do
			flingShard(position, coneDirection(dir, 30, 0.3) * (5 + math.random() * 7), 0.45, 0.55, 0.4)
		end
		spray(at, TEX.Sliver, 7, { SpreadAngle = Vector2.new(22, 15), Speed = NumberRange.new(6, 12), Lifetime = NumberRange.new(0.15, 0.25) })
	end
end

-- Small directional hit on a combatant struck in melee: crescent across them, slivers and shards
-- carrying on in the strike direction, a shadow puff.
function NyxDaggerFx.HitImpact(position: Vector3, direction: Vector3)
	local dir = Vector3.new(direction.X, 0, direction.Z)
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(0, 0, -1)
	local at = CFrame.lookAt(position, position + dir)
	slash(position - dir * 0.4, dir)
	spray(at, TEX.Sliver, 5, { SpreadAngle = Vector2.new(28, 20), Speed = NumberRange.new(16, 24) })
	for _ = 1, 3 do
		flingShard(position, coneDirection(dir, 45, 0.6) * (7 + math.random() * 5), 0.26, 0.6, 1)
	end
	smokePuff(position + dir * 0.3, 2, 2)
end

-- Melee blade: a copy of the dagger (dark core + glowing edge) that fades out after `life`.
local function meleeBlade(scale: number): { MeshPart }
	local core = mesh("Blade", { Material = Enum.Material.Metal, Color = STEEL, Reflectance = 0.15 })
	local edge = glowMesh("BladeEdge", 0.25)
	core.Size = templates.Blade.Size * scale
	edge.Size = templates.BladeEdge.Size * scale
	return { core, edge }
end

local function placeBlade(parts: { MeshPart }, frame: CFrame)
	for _, part in parts do
		part.CFrame = frame
	end
end

local function fadeBlade(parts: { MeshPart }, time: number)
	for _, part in parts do
		TweenService:Create(part, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Transparency = 1 }):Play()
		Debris:AddItem(part, time + 0.02)
	end
end

-- Runs `update(alpha)` every frame for `duration` seconds (alpha 0..1, quad-out eased), then `done`.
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

-- Melee effects follow the attacker: `root` is the caster's HumanoidRootPart, and every frame the
-- effect is placed relative to where the caster is now, so it stays attached while they move.
-- The strike direction is fixed at the moment of the swing.

-- Combo stab: the blade thrusts out from beside Nyx to the end of the cone and snaps back, with a
-- thrust streak. `side` (1 or -1) alternates the hand so stab 1 and stab 2 read as different hits.
function NyxDaggerFx.Stab(root: BasePart, direction: Vector3, range: number, side: number)
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	local right = dir:Cross(Vector3.yAxis)
	local offset = Vector3.new(0, 0.3, 0) + right * 0.6 * side
	local blade = meleeBlade(0.8)
	local reach = range - 2.2
	local streak = holder(CFrame.lookAt(root.Position + offset, root.Position + offset + dir))
	local streakEmitter = emitter(streak, {
		Texture = TEX.Sliver,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Front,
		LockedToPart = true, -- the streak moves with Nyx
		SpreadAngle = Vector2.new(8, 8),
		Speed = NumberRange.new(40, 55),
		Lifetime = NumberRange.new(0.08, 0.12),
		Drag = 10,
		Size = sequence(0, 1.4, 1, 0),
		Transparency = sequence(0, 0, 0.7, 0.2, 1, 1),
	})
	streakEmitter:Emit(6)
	Debris:AddItem(streak, 0.3)
	local function place(alpha: number)
		local base = root.Position + offset
		streak.CFrame = CFrame.lookAt(base, base + dir)
		local tip = base + dir * (0.6 + reach * alpha)
		placeBlade(blade, CFrame.lookAt(tip, tip + dir) * CFrame.new(0, 0, 1.1))
	end
	animate(0.07, place, function()
		fadeBlade(blade, 0.12)
		-- keep the fading blade with Nyx at full reach
		animate(0.12, function()
			if root.Parent then
				place(1)
			end
		end)
	end)
end

-- Combo finisher: the blade sweeps across the whole arc leaving afterimages, then a large fanged
-- crescent cuts across the front and shards fly outward.
function NyxDaggerFx.Cleave(root: BasePart, direction: Vector3, range: number, angle: number)
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	local half = math.rad(angle) / 2
	local blade = meleeBlade(1.0)
	local radius = range * 0.55
	local facingAt = function(): CFrame
		local center = root.Position + Vector3.new(0, 0.2, 0)
		return CFrame.lookAt(center, center + dir)
	end
	local ghosts: { { Part: MeshPart, Alpha: number } } = {}
	local lastGhost = 0
	local function frameAt(alpha: number): CFrame
		local facing = facingAt()
		local yaw = half - 2 * half * alpha -- sweeps from one side of the arc to the other
		local outward = (facing * CFrame.Angles(0, yaw, 0)).LookVector
		local point = facing.Position + outward * radius
		return CFrame.lookAt(point, point + outward) * CFrame.Angles(0, 0, math.rad(90))
	end
	-- The crescent lies across the front of the swing, sized to the cone.
	local crescent = glowMesh("Slash", 0.05)
	local size = templates.Slash.Size
	local widen = range / 2.2
	local crescentStart = os.clock()
	local function placeCrescent()
		local t = math.min((os.clock() - crescentStart) / 0.3, 1)
		local eased = 1 - (1 - t) ^ 2
		local grow = math.min(t / 0.33, 1)
		crescent.Size = size * widen * (0.6 + 0.4 * (1 - (1 - grow) ^ 3) + 0.15 * math.max(t - 0.33, 0))
		crescent.Transparency = 0.05 + 0.95 * math.max((t - 0.33) / 0.67, 0)
		crescent.CFrame = facingAt() * CFrame.new(0, 0, -range * 0.15) * CFrame.Angles(0, math.rad(25 - 50 * eased), 0)
		for _, ghost in ghosts do
			ghost.Part.CFrame = frameAt(ghost.Alpha)
		end
	end
	local follow = RunService.RenderStepped:Connect(function()
		if root.Parent and crescent.Parent then
			placeCrescent()
		end
	end)
	placeCrescent()
	task.delay(0.32, function()
		follow:Disconnect()
		crescent:Destroy()
	end)
	animate(0.13, function(alpha)
		placeBlade(blade, frameAt(alpha))
		if alpha - lastGhost >= 0.2 then
			lastGhost = alpha
			local ghost = glowMesh("BladeEdge", 0.55)
			ghost.CFrame = frameAt(alpha)
			table.insert(ghosts, { Part = ghost, Alpha = alpha })
			TweenService:Create(ghost, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Transparency = 1 }):Play()
			Debris:AddItem(ghost, 0.2)
		end
	end, function()
		fadeBlade(blade, 0.12)
		animate(0.12, function()
			if root.Parent then
				placeBlade(blade, frameAt(1))
			end
		end)
	end)
	local center = root.Position + Vector3.new(0, 0.2, 0)
	for _ = 1, 6 do
		flingShard(center + dir * radius, coneDirection(dir, angle / 2, 0.4) * (8 + math.random() * 6), 0.3, 0.6, 0.6)
	end
end

-- Preview: the floor lane, a cast preview EffectsController hides from enemies.
export type Cast = { Parts: { Instance }, Update: (progress: number, root: BasePart, facing: Vector3) -> (), Preview: { Instance }? }

-- Cast telegraph for the dagger, driven by EffectsController's telegraph loop: a lane on the floor
-- (faint, with a bright fill racing to the arrow tip), glints streaming into the hand and the blade
-- growing there. `floorY` is the arena floor height; `length` is the lane's length in studs (the
-- ability's range), measured from where it starts in front of the caster.
function NyxDaggerFx.NewCast(floorY: number, length: number): Cast
	local LANE, WIDTH, HEAD = length, 1.1, 1.4
	local function floorPart(name: string, size: Vector3, transparency: number): Part
		local p = holder(CFrame.identity)
		p.Name = name
		p.Material = Enum.Material.Neon
		p.Color = MINT
		p.Transparency = transparency
		p.Size = size
		return p
	end
	local base = floorPart("LaneBase", Vector3.new(WIDTH, 0.05, LANE - HEAD), 0.82)
	local fill = floorPart("LaneFill", Vector3.new(WIDTH * 0.8, 0.05, 0.05), 0.35)
	local headLeft = floorPart("LaneHead", Vector3.new(0.22, 0.05, HEAD * 1.3), 0.3)
	local headRight = floorPart("LaneHead", Vector3.new(0.22, 0.05, HEAD * 1.3), 0.3)
	local gather = holder(CFrame.identity)
	gather.Size = Vector3.one * 5
	emitter(gather, {
		Texture = TEX.Shard,
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		Rate = 70,
		Lifetime = NumberRange.new(0.16),
		Speed = NumberRange.new(14, 16),
		Size = sequence(0, 0.25, 0.6, 0.5, 1, 0.1),
		Transparency = sequence(0, 1, 0.3, 0.1, 1, 0.4),
		Rotation = NumberRange.new(0, 360),
	})
	local core = mesh("Blade", { Material = Enum.Material.Metal, Color = STEEL })
	local edge = glowMesh("BladeEdge", 0.3)
	local parts: { Instance } = { base, fill, headLeft, headRight, gather, core, edge }
	return {
		Parts = parts,
		Preview = { base, fill, headLeft, headRight },
		Update = function(progress: number, root: BasePart, facing: Vector3)
			local start = Vector3.new(root.Position.X, floorY + 0.06, root.Position.Z) + facing * 1.0
			local lane = CFrame.lookAt(start, start + facing)
			base.CFrame = lane * CFrame.new(0, 0, -(LANE - HEAD) / 2)
			local filled = math.max((LANE - HEAD) * progress, 0.05)
			fill.Size = Vector3.new(WIDTH * 0.8, 0.05, filled)
			fill.CFrame = lane * CFrame.new(0, 0.01, -filled / 2)
			fill.Transparency = 0.35 - 0.25 * progress
			local tip = lane * CFrame.new(0, 0.01, -LANE)
			headLeft.CFrame = tip * CFrame.Angles(0, math.rad(-35), 0) * CFrame.new(0, 0, HEAD * 0.65)
			headRight.CFrame = tip * CFrame.Angles(0, math.rad(35), 0) * CFrame.new(0, 0, HEAD * 0.65)
			local headAlpha = if progress >= 0.95 then 0.05 else 0.6
			headLeft.Transparency = headAlpha
			headRight.Transparency = headAlpha
			local hand = root.Position + facing * 1.2 + Vector3.new(0, 0.4, 0)
			gather.CFrame = CFrame.new(hand)
			local grow = 0.05 + 0.7 * progress * progress -- eases in, like the Blender version
			local frame = bladeFrame(hand, facing, 0)
			core.CFrame = frame
			edge.CFrame = frame
			core.Size = templates.Blade.Size * grow
			edge.Size = templates.BladeEdge.Size * grow
		end,
	}
end

-- Test helper: a full flight from origin along direction. `HitAt` (distance) ends it with an
-- impact instead of a break-up.
function NyxDaggerFx.play(origin: Vector3, direction: Vector3, options: { Speed: number?, Range: number?, HitAt: number? }?)
	local opts = options or {}
	local dir = Vector3.new(direction.X, 0, direction.Z).Unit
	local speed = opts.Speed or 100
	local range = opts.HitAt or opts.Range or 40
	local handle = NyxDaggerFx.Spawn(origin, dir)
	local start = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local distance = math.min((os.clock() - start) * speed, range)
		NyxDaggerFx.Move(handle, origin + dir * distance, dir)
		if distance >= range then
			connection:Disconnect()
			NyxDaggerFx.Finish(handle, origin + dir * range, dir, if opts.HitAt then "Hit" else "Expired")
		end
	end)
	return handle
end

return NyxDaggerFx
