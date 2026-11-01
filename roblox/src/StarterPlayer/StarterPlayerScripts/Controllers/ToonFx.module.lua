-- Cartoon-style effect primitives built from plain parts: bold flat colours, shapes that pop in
-- with overshoot, and shapes that shrink away instead of fading (the classic toon read).
-- Purely cosmetic and client-only. EffectsController calls Init with its effects folder.

local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local ToonFx = {}

local folder: Instance? = nil
local rng = Random.new()

local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)
local TINY = Vector3.one * 0.05

function ToonFx.Init(parent: Instance)
	folder = parent
end

function ToonFx.Lighten(color: Color3, amount: number): Color3
	return color:Lerp(WHITE, amount)
end

function ToonFx.Darken(color: Color3, amount: number): Color3
	return color:Lerp(BLACK, amount)
end

-- Neon washes pastel colours out to white, so glowing shapes use a deeper, more saturated
-- version of the ability colour to keep a clear hue.
function ToonFx.Vivid(color: Color3): Color3
	local h, s, v = color:ToHSV()
	return Color3.fromHSV(h, math.min(1, s * 1.5 + 0.25), v * 0.8)
end

function ToonFx.Part(props: { [string]: any }): Part
	assert(folder, "ToonFx.Init must be called before creating effects")
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(part :: any)[key] = value
	end
	part.Parent = folder
	return part
end

local function tween(instance: Instance, time: number, style: Enum.EasingStyle, direction: Enum.EasingDirection, goals)
	local t = TweenService:Create(instance, TweenInfo.new(time, style, direction), goals)
	t:Play()
	return t
end

-- Pops a part to its full size with overshoot, then shrinks it to nothing.
local function popAndShrink(part: BasePart, size: Vector3, lifetime: number, finalCFrame: CFrame?)
	local grow = lifetime * 0.3
	tween(part, grow, Enum.EasingStyle.Back, Enum.EasingDirection.Out, { Size = size })
	task.delay(grow, function()
		if part.Parent then
			local goals: { [string]: any } = { Size = TINY }
			if finalCFrame then
				goals.CFrame = finalCFrame
			end
			tween(part, lifetime - grow, Enum.EasingStyle.Quad, Enum.EasingDirection.In, goals)
		end
	end)
	Debris:AddItem(part, lifetime)
end

local function randomDirection(upBias: number): Vector3
	local v = Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(0, upBias), rng:NextNumber(-1, 1))
	return if v.Magnitude > 0.01 then v.Unit else Vector3.xAxis
end

local function spreadDirection(direction: Vector3, degrees: number): Vector3
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 0.01 then
		return randomDirection(0.5)
	end
	local yaw = math.rad(rng:NextNumber(-degrees, degrees))
	local pitch = math.rad(rng:NextNumber(0, degrees * 0.5))
	return (CFrame.lookAt(Vector3.zero, flat) * CFrame.Angles(pitch, yaw, 0)).LookVector
end

-- A soft cartoon smoke ball that drifts while it pops and shrinks.
function ToonFx.Puff(position: Vector3, color: Color3, size: number, lifetime: number, drift: Vector3?)
	local travel = drift or Vector3.zero
	local part = ToonFx.Part({
		Name = "Puff",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.SmoothPlastic,
		Color = color,
		Size = Vector3.one * size * 0.3,
		Position = position,
	})
	tween(part, lifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, { Position = position + travel })
	popAndShrink(part, Vector3.one * size, lifetime)
end

-- A cluster of puffs spreading outward from a point.
function ToonFx.Puffs(position: Vector3, color: Color3, count: number, spread: number, size: number, lifetime: number)
	for _ = 1, count do
		local direction = randomDirection(0.6)
		local start = position + direction * spread * 0.25
		local scale = rng:NextNumber(0.7, 1.2)
		ToonFx.Puff(start, color, size * scale, lifetime * rng:NextNumber(0.8, 1.15), direction * spread)
	end
end

-- Diamond shards that streak outward and shrink. With a direction they spray in a cone.
function ToonFx.Sparks(
	position: Vector3,
	color: Color3,
	count: number,
	distance: number,
	lifetime: number,
	direction: Vector3?,
	coneDegrees: number?
)
	local vivid = ToonFx.Vivid(color)
	for _ = 1, count do
		local dir = if direction then spreadDirection(direction, coneDegrees or 35) else randomDirection(0.7)
		local travel = distance * rng:NextNumber(0.6, 1.1)
		local length = rng:NextNumber(0.8, 1.6)
		local part = ToonFx.Part({
			Name = "Spark",
			Color = if rng:NextNumber() < 0.3 then ToonFx.Lighten(color, 0.6) else vivid,
			Size = Vector3.new(0.28, 0.28, length),
			CFrame = CFrame.lookAt(position, position + dir) * CFrame.Angles(0, 0, math.rad(45)),
		})
		local finish = CFrame.lookAt(position + dir * travel, position + dir * (travel + 1)) * CFrame.Angles(0, 0, math.rad(45))
		local time = lifetime * rng:NextNumber(0.75, 1.1)
		tween(part, time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, { CFrame = finish, Size = Vector3.new(0.05, 0.05, 0.1) })
		Debris:AddItem(part, time)
	end
end

-- A bright core that pops and vanishes: the "impact frame" at the centre of a hit.
function ToonFx.Core(position: Vector3, color: Color3, size: number, lifetime: number)
	local part = ToonFx.Part({
		Name = "Core",
		Shape = Enum.PartType.Ball,
		Color = ToonFx.Lighten(color, 0.75),
		Size = Vector3.one * size * 0.4,
		Position = position,
	})
	popAndShrink(part, Vector3.one * size, lifetime)
end

-- Flat spikes radiating in the floor plane, like a comic-book impact star.
function ToonFx.Starburst(position: Vector3, color: Color3, radius: number, lifetime: number, count: number?)
	local spikes = count or 8
	local vivid = ToonFx.Vivid(color)
	local offset = rng:NextNumber(0, math.pi)
	for i = 1, spikes do
		local angle = offset + i / spikes * math.pi * 2
		local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local reach = radius * (if i % 2 == 0 then 1 else 0.65)
		local part = ToonFx.Part({
			Name = "Spike",
			Color = if i % 2 == 0 then color else vivid,
			Size = Vector3.new(0.7, 0.12, 0.2),
			CFrame = CFrame.lookAt(position, position + dir),
		})
		local middle = position + dir * reach * 0.75
		tween(part, lifetime, Enum.EasingStyle.Quart, Enum.EasingDirection.Out, {
			CFrame = CFrame.lookAt(middle, middle + dir),
			Size = Vector3.new(0.05, 0.12, reach * 0.5),
		})
		Debris:AddItem(part, lifetime)
	end
end

local function ringSegment(center: Vector3, angle: number, radius: number, count: number): (CFrame, number)
	local point = center + Vector3.new(math.cos(angle), 0, math.sin(angle)) * radius
	local tangent = Vector3.new(-math.sin(angle), 0, math.cos(angle))
	return CFrame.lookAt(point, point + tangent), math.max(2 * math.pi * radius / count * 1.08, 0.05)
end

-- Parts for a flat ring placed with PlaceRing (parts cannot be hollow, so rings are segmented).
function ToonFx.NewRing(count: number, color: Color3, transparency: number?): { BasePart }
	local parts = {}
	for i = 1, count do
		parts[i] = ToonFx.Part({
			Name = "RingSegment",
			Color = color,
			Transparency = transparency or 0,
			Size = TINY,
		})
	end
	return parts
end

function ToonFx.PlaceRing(parts: { BasePart }, center: Vector3, radius: number, thickness: number, spin: number?)
	local count = #parts
	for i, part in parts do
		local frame, length = ringSegment(center, (spin or 0) + i / count * math.pi * 2, radius, count)
		part.CFrame = frame
		part.Size = Vector3.new(thickness, 0.08, length)
	end
end

-- A thick shockwave ring that expands outward while it thins away.
function ToonFx.Shockwave(center: Vector3, color: Color3, diameter: number, lifetime: number, thickness: number?)
	local count = math.clamp(math.floor(diameter * 1.6), 14, 30)
	local width = thickness or 0.7
	local startRadius = math.min(diameter * 0.12, 1)
	local endRadius = diameter / 2
	for i, part in ToonFx.NewRing(count, ToonFx.Vivid(color)) do
		local angle = i / count * math.pi * 2
		local startFrame, startLength = ringSegment(center, angle, startRadius, count)
		local endFrame, endLength = ringSegment(center, angle, endRadius, count)
		part.CFrame = startFrame
		part.Size = Vector3.new(width, 0.08, startLength)
		tween(part, lifetime, Enum.EasingStyle.Quart, Enum.EasingDirection.Out, {
			CFrame = endFrame,
			Size = Vector3.new(0.05, 0.08, endLength),
		})
		Debris:AddItem(part, lifetime)
	end
end

-- A sweeping crescent: segments appear one after another across the arc (white-hot leading
-- edge cooling to the ability colour), then thin away. The arc is tapered at both ends.
function ToonFx.Slash(origin: Vector3, direction: Vector3, range: number, angle: number, color: Color3, lifetime: number)
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 0.01 then
		return
	end
	flat = flat.Unit
	local radius = range * 0.72
	local band = range * 0.38
	local count = math.max(math.ceil(angle / 7), 6)
	local sweep = lifetime * 0.3
	local step = math.rad(angle) / count
	local facing = CFrame.lookAt(origin, origin + flat)
	for i = 0, count - 1 do
		local yaw = -math.rad(angle) / 2 + step * (i + 0.5)
		local dir = (facing * CFrame.Angles(0, -yaw, 0)).LookVector
		local point = origin + dir * radius
		local tangent = dir:Cross(Vector3.yAxis)
		local taper = math.sin(math.pi * (i + 0.5) / count) ^ 0.7
		local width = band * taper
		local length = radius * step * 1.25
		local part = ToonFx.Part({
			Name = "Slash",
			Color = ToonFx.Lighten(color, 0.85),
			Size = Vector3.new(0.05, 0.1, length),
			CFrame = CFrame.lookAt(point, point + tangent),
			Transparency = 1,
		})
		local delay = sweep * i / count
		task.delay(delay, function()
			if not part.Parent then
				return
			end
			part.Transparency = 0
			part.Size = Vector3.new(width, 0.1, length)
			local rest = lifetime - delay
			tween(part, rest * 0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, { Color = ToonFx.Vivid(color) })
			tween(part, rest, Enum.EasingStyle.Quad, Enum.EasingDirection.In, {
				Size = Vector3.new(0.05, 0.1, length),
				CFrame = CFrame.lookAt(point + dir * width * 0.4, point + dir * width * 0.4 + tangent),
			})
		end)
		Debris:AddItem(part, lifetime)
	end
end

-- Chunky rocks thrown out in an arc that land on the floor and shrink away.
function ToonFx.Rocks(position: Vector3, color: Color3, count: number, distance: number, lifetime: number, floorY: number)
	for _ = 1, count do
		local dir = randomDirection(0)
		local size = rng:NextNumber(0.5, 1.1)
		local landing = Vector3.new(position.X, floorY + size / 2, position.Z) + Vector3.new(dir.X, 0, dir.Z) * distance * rng:NextNumber(0.5, 1)
		local peak = (position + landing) / 2 + Vector3.new(0, rng:NextNumber(2, 4), 0)
		local spin = CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), rng:NextNumber(0, 6))
		local part = ToonFx.Part({
			Name = "Rock",
			Material = Enum.Material.SmoothPlastic,
			Color = ToonFx.Darken(color, rng:NextNumber(0, 0.25)),
			Size = Vector3.one * size,
			CFrame = CFrame.new(position) * spin,
		})
		local up = lifetime * 0.35
		local down = lifetime * 0.35
		tween(part, up, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, { CFrame = CFrame.new(peak) * spin * CFrame.Angles(2, 1, 0) })
		task.delay(up, function()
			if part.Parent then
				tween(part, down, Enum.EasingStyle.Quad, Enum.EasingDirection.In, { CFrame = CFrame.new(landing) * spin * CFrame.Angles(4, 2, 0) })
			end
		end)
		task.delay(up + down, function()
			if part.Parent then
				tween(part, lifetime - up - down, Enum.EasingStyle.Quad, Enum.EasingDirection.In, { Size = TINY })
			end
		end)
		Debris:AddItem(part, lifetime)
	end
end

export type Orb = { Core: BasePart, Shell: BasePart, Stretch: number }

-- A two-tone projectile: pale core inside a saturated shell, stretched along its travel, with a
-- tapered solid-colour tail. Move it with PlaceOrb.
function ToonFx.NewOrb(color: Color3, radius: number, stretch: number): Orb
	local function sphere(name: string, partColor: Color3, size: number, transparency: number): BasePart
		local part = ToonFx.Part({
			Name = name,
			Color = partColor,
			Size = Vector3.one * size,
			Transparency = transparency,
		})
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Scale = Vector3.new(1, 1, stretch)
		mesh.Parent = part
		return part
	end
	local vivid = ToonFx.Vivid(color)
	local shell = sphere("OrbShell", vivid, radius * 2, 0.15)
	local core = sphere("OrbCore", ToonFx.Lighten(color, 0.8), radius * 1.15, 0)

	local left = Instance.new("Attachment")
	left.Position = Vector3.new(-radius * 0.9, 0, 0)
	left.Parent = shell
	local right = Instance.new("Attachment")
	right.Position = Vector3.new(radius * 0.9, 0, 0)
	right.Parent = shell
	local trail = Instance.new("Trail")
	trail.Attachment0 = left
	trail.Attachment1 = right
	trail.Lifetime = 0.2
	trail.MinLength = 0.05
	trail.Color = ColorSequence.new(color, vivid)
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(0.7, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new(1, 0)
	trail.LightEmission = 0.4
	trail.Parent = shell

	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 7
	light.Brightness = 2
	light.Parent = shell
	return { Core = core, Shell = shell, Stretch = stretch }
end

function ToonFx.PlaceOrb(orb: Orb, position: Vector3, direction: Vector3)
	local frame = if direction.Magnitude > 0.01 then CFrame.lookAt(position, position + direction) else CFrame.new(position)
	orb.Shell.CFrame = frame
	orb.Core.CFrame = frame * CFrame.new(0, 0, -orb.Core.Size.X * 0.15)
end

-- Hides an orb at its final position; its tail finishes drawing before the parts are removed.
function ToonFx.EndOrb(orb: Orb, position: Vector3)
	orb.Shell.Position = position
	orb.Shell.Transparency = 1
	orb.Core:Destroy()
	for _, child in orb.Shell:GetChildren() do
		if child:IsA("Light") then
			child.Enabled = false
		end
	end
	Debris:AddItem(orb.Shell, 0.25)
end

return ToonFx
