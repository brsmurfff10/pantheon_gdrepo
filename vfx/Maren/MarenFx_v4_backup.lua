-- Maren's kit in the toon style approved in Blender (ArenaVFX/Maren/maren_kit.blend), rebuilt from the
-- same meshes (MarenMeshes, exported by export_for_roblox.py; the foam cloud, impact star, ring, orb
-- and plus are borrowed from LioraMeshes). Every solid piece carries an ink outline: the "<Name>Ink"
-- hull, inside out and single-sided, so only its rim shows. Each mesh is centred on its bounding box;
-- its O offset puts the model origin (a wave's centre, a geyser's base) back where it was modelled.
--
-- Colour follows the Blender materials: the toon pieces (drops, ropes, billows, foam) are lit
-- SmoothPlastic; the breaking-wave water (crowns, crests, barrels, petals, columns) is unlit and banded
-- up its height from deep blue to a white foam lip, drawn as the "<Name>B0".."B3" band meshes in Neon;
-- the whirlpool's basin is banded in rings darkening toward its eye. Glowing pieces (bubbles, the
-- shock dome) are translucent Neon with a ForceField twin for the bright rim Blender's rim material
-- gives them; the Riptide dome is glass. Wet ground is the caustic web (textures/caustic.png, drawn by
-- make_caustic.py).
--
-- Over the solid pieces runs an anime layer of additive sprites (make_fx_textures.py): star glints,
-- soft flares, speed lines, shockwaves laid along the floor. Big hits add punch: hit-stop on the
-- effect clock, camera shake and a brief brightness pop, felt more the nearer they are to the view.
--
--   Tide Orb (LMB)         NewCast("Orb"): a bubble swells in her hand; Spawn/Move/Finish: a wobbling
--                          bubble with a glowing rim, shedding a trail of little bubbles and drips; it
--                          bursts into a heal (+ signs, a green ring) on an ally, or a splash (crown,
--                          drops, spray) on anything else.
--   Undertow (RMB)         NewCast("Undertow"): water gathers into a ball in her hands, a small wave
--                          spinning under it; Undertow: a curling breaker rises at her feet and races
--                          out across the cone (a crest with a foam lip, spray thrown off it, a low surge
--                          behind), splashing the enemies as it reaches them and healing the allies it
--                          washes over, then crashes at full reach in foam, crowns and drops.
--   Surf (SPACE)           Surf: she rides a board of water as a great wave curls over her from behind
--                          (spray off its lip, foam at its foot, a V of wake), crashing as she lands;
--                          HasteStream: hasted, she skates on a trail of water.
--   Riptide Bubble (Q)     NewDome: a geyser bursts up at the spot and falls back into a dome of water,
--                          currents winding up its sides, a ring of foam round its foot, bubbles rising
--                          inside; DomeHit: a crown of water bursts from the surface where a projectile
--                          is swallowed; it bursts from within when it ends.
--   Whirlpool (E)          Whirlpool: a vortex opens and spins up (basin, foam arms, rolling rim,
--                          debris spiralling in), then collapses with suction lines rushing to the
--                          centre; WhirlpoolBurst: an anime blast (white-hot flash, a mushrooming column
--                          of water and foam billows, rings of billows rolling out along the floor, jets
--                          of water, rain, wet ground). StunBubbles circle the heads of the stunned.
--   High Tide (R)          NewCast("Tide"): three ropes of water spiral up into an orb overhead, motes
--                          drawn into it, which she brings down; HighTide: a crown of water, a flower of
--                          breaking waves racing outward, a glowing shock dome, geysers under the
--                          enemies, rain and wet ground, and a cleansing shower over every ally it
--                          cleansed.

local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")

local MAREN_MESHES = require(script.Parent.MarenMeshes)
local LIORA_MESHES = require(script.Parent.LioraMeshes)
local MeshLibrary = require(script.Parent.MeshLibrary)

local MarenFx = {}
-- False when some meshes could not be loaded; EffectsController then uses the generic glow effects.
MarenFx.Ready = false

local FLARE = "rbxassetid://130671782879476" -- glint
local TRAIL = "rbxassetid://79626073838039"

local CAUSTIC = "rbxassetid://137692909234871" -- textures/caustic.png
-- The anime layer's sprites (white; tinted by each emitter), drawn by make_fx_textures.py.
local SPARKLE = "rbxassetid://139504827476109" -- textures/sparkle.png: four-point star
local SOFT = "rbxassetid://111795129603891" -- textures/glow.png: soft round glow
local STREAK = "rbxassetid://139144218791860" -- textures/streak.png: speed line, long along its width
-- A streak is drawn along its motion: Roblox lays a VelocityParallel particle's width along its
-- velocity, and a negative Squash stretches it that way (to about 4.8 times its Size in length).
local STREAK_SQUASH = NumberSequence.new(-2)
local STREAK_LENGTH = 4.8
local SHOCK = "rbxassetid://134389549587360" -- textures/shock.png: shockwave ring (edge at 80% of its half-width)
local BUBBLE_SPRITE = "rbxassetid://104498315622659" -- textures/bubble.png

local WHITE = Color3.new(1, 1, 1)
local INK = Color3.fromRGB(10, 18, 28)
local WATER = Color3.fromRGB(70, 170, 225) -- lit toon water
local WATER_LIGHT = Color3.fromRGB(150, 228, 255)
local GLOW = Color3.fromRGB(70, 140, 175) -- translucent Neon bubbles (Neon renders it a bright cyan)
local RIM = Color3.fromRGB(180, 245, 255) -- their ForceField rims
local BUBBLE = Color3.fromRGB(120, 205, 255) -- the Riptide dome's glass
local FOAM = Color3.fromRGB(225, 245, 255)
local HEAL = Color3.fromRGB(90, 240, 175)

-- The wave material's bands, deep to foam. The three water bands are Neon (unlit, like Blender's
-- emission): Neon brightens and saturates its colour, so these are greyed to render as Blender's
-- WAVE_BANDS (calibrated against swatches in the arena). The white foam lip is lit SmoothPlastic: in
-- Neon it sets off the arena's wide bloom and hazes the whole screen.
local NEON, LIT = Enum.Material.Neon, Enum.Material.SmoothPlastic
local WAVE_BANDS = { Color3.fromRGB(60, 95, 120), Color3.fromRGB(88, 128, 148), Color3.fromRGB(122, 156, 170), Color3.fromRGB(240, 250, 255) }
-- The basin's rings from the eye out (mat_vortex: the toon water darkened in steps toward the centre),
-- pushed more saturated than Blender's so they hold up against the dark arena floor.
local BASIN_BANDS = { Color3.fromRGB(14, 52, 150), Color3.fromRGB(22, 112, 215), Color3.fromRGB(45, 170, 250), Color3.fromRGB(110, 215, 255) }
-- Meshes exported in colour bands, with each band's colour and material.
local BANDED: { [string]: { Colors: { Color3 }, Materials: { Enum.Material } } } = {}
for _, name in { "Crown", "WaveSmall", "Crest", "Barrel", "Petal", "Column" } do
	BANDED[name] = { Colors = WAVE_BANDS, Materials = { NEON, NEON, NEON, LIT } }
end
BANDED.Basin = { Colors = BASIN_BANDS, Materials = { LIT, LIT, LIT, LIT } }

local GRAVITY = 22 -- studs/s^2 for lobbed drops (the kit's)
local UP = Vector3.new(0, 1, 0)
local TAU = math.pi * 2

-- ======================================================================= time
-- Every effect runs on this clock: each frame it advances by the frame time * MarenFx.TimeScale, so
-- effects can be slowed or frozen (SetTimeScale) and stepped (Advance) to inspect them.
MarenFx.TimeScale = 1
local clock = 0
local function now(): number
	return clock
end

type Timer = { At: number, Fn: (...any) -> (), Args: { [number]: any, n: number } }
local timers: { Timer } = {}

-- Calls fn(...) once `seconds` have passed on the effect clock.
local function later(seconds: number, fn: (...any) -> (), ...: any)
	table.insert(timers, { At = clock + seconds, Fn = fn, Args = table.pack(...) })
end

local function runTimers()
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
end

local function expire(instance: Instance, seconds: number)
	later(seconds, function()
		instance:Destroy()
	end)
end

-- Particle emitters follow the clock too.
local emitters: { [ParticleEmitter]: boolean } = setmetatable({}, { __mode = "k" }) :: any

function MarenFx.SetTimeScale(scale: number)
	MarenFx.TimeScale = scale
	for e in emitters do
		e.TimeScale = math.clamp(scale, 0, 1)
	end
end

-- Meshes borrowed from Liora's kit (already imported as LioraFx_*).
local BORROWED = { "Cloud", "CloudInk", "Impact", "Ring", "Orb", "Plus", "PlusInk" }

local folder: Instance? = nil
local templates: { [string]: MeshPart } = {}
local offsets: { [string]: { number } } = {}

function MarenFx.Init(parent: Instance)
	folder = parent
	local own, ownReady = MeshLibrary.Load("MarenFx_", MAREN_MESHES)
	local shared = {}
	for _, name in BORROWED do
		shared[name] = LIORA_MESHES[name]
	end
	local borrowed, borrowedReady = MeshLibrary.Load("LioraFx_", shared)
	templates = own
	for name, part in borrowed do
		templates[name] = part
	end
	for name, data in MAREN_MESHES do
		offsets[name] = data.O
	end
	for _, name in BORROWED do
		offsets[name] = LIORA_MESHES[name].O
	end
	MarenFx.Ready = ownReady and borrowedReady
end

-- Runs fn(t) every frame for `duration` seconds (t from 0 to 1), then once with t = 1, then done().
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

local function easeOut(t: number): number
	return 1 - (1 - t) ^ 2
end

-- Tweens properties of `instance` to `goals` over `duration` on the effect clock (eased out, or in).
local function tween(instance: Instance, duration: number, goals: { [string]: any }, easeIn: boolean?)
	local start = {}
	for key in goals do
		start[key] = (instance :: any)[key]
	end
	animate(duration, function(t)
		local u = if easeIn then t * t else 1 - (1 - t) ^ 2
		for key, goal in goals do
			local from = start[key]
			;(instance :: any)[key] = if type(from) == "number" then from + (goal - from) * u else from:Lerp(goal, u)
		end
	end)
end

-- ======================================================================= building blocks
local function sequence(...: number): NumberSequence
	local values = { ... }
	local points = {}
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local function mesh(name: string, color: Color3, transparency: number, scale: number?, material: Enum.Material?): MeshPart
	assert(folder, "MarenFx.Init must be called first")
	local part = templates[name]:Clone()
	part.Color = color
	part.Transparency = transparency
	part.Size = templates[name].Size * (scale or 1)
	part.Material = material or Enum.Material.SmoothPlastic
	part:SetAttribute("Mesh", name)
	part:SetAttribute("Scale", scale or 1)
	part.Parent = folder
	return part
end

-- A cartoon piece: the body and its ink outline hull, placed and sized together. A banded mesh's body is
-- its four band meshes in their own colours (`color` is not used for it).
local function toon(name: string, color: Color3, scale: number?, material: Enum.Material?): { MeshPart }
	local parts = {}
	local bands = BANDED[name]
	if bands then
		for k = 0, 3 do
			table.insert(parts, mesh(name .. "B" .. k, bands.Colors[k + 1], 0, scale, bands.Materials[k + 1]))
		end
	else
		table.insert(parts, mesh(name, color, 0, scale, material))
	end
	local ink = mesh(name .. "Ink", INK, 0, scale)
	ink.DoubleSided = false -- only the hull's far side draws: an outline around the body
	table.insert(parts, ink)
	return parts
end

-- The bright silhouette of Blender's rim material (bubbles, the dome): a ForceField twin of a mesh
-- piece, which Roblox draws as a fresnel glow, bright at the silhouette and clear where it faces you.
-- Placed with its body (same mesh, same size).
local function rim(name: string): MeshPart
	return mesh(name, RIM, 0, 0.01, Enum.Material.ForceField)
end

-- The spiral meshes as first imported (MarenMeshes.glb) came in mirrored left to right (see
-- export_vfx_meshes.py). Placed at their own offset they stick out of the dome and the whirlpool like
-- loose tentacles, so their offsets are mirrored too: the spirals then sit where they belong, just
-- winding the other way. Empty this once MarenMeshesPatch.glb's corrected meshes replace them.
local MIRRORED_IMPORT = { "VortexArm", "Rope", "DomeStream" }

local function mirroredImport(name: string): boolean
	for _, prefix in MIRRORED_IMPORT do
		if string.sub(name, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

-- Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre;
-- stretch (per axis, on top of the scale) squashes or stretches it about that origin.
local function placeStretched(parts: { MeshPart }, frame: CFrame, scale: number, stretch: Vector3)
	for _, p in parts do
		local name = p:GetAttribute("Mesh")
		p.Size = templates[name].Size * scale * stretch
		p:SetAttribute("Scale", scale)
		local o = offsets[name]
		local x = if mirroredImport(name) then -o[1] else o[1]
		p.CFrame = frame * CFrame.new(x * scale * stretch.X, o[2] * scale * stretch.Y, o[3] * scale * stretch.Z)
	end
end

local function placeAll(parts: { MeshPart }, frame: CFrame, scale: number)
	placeStretched(parts, frame, scale, Vector3.one)
end

local function destroyAll(parts: { Instance })
	for _, p in parts do
		p:Destroy()
	end
end

-- The scale at which a borrowed Orb (a sphere) is `diameter` studs across.
local function orbScale(diameter: number): number
	return diameter / templates.Orb.Size.Y
end

local function holder(cframe: CFrame): Part
	assert(folder, "MarenFx.Init must be called first")
	local part = Instance.new("Part")
	part.Name = "MarenFx"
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

-- A pop of light. Roblox's point lights flood the floor far harder than the kit's pop lights, so the
-- brightness given (the kit's scale) is drawn at a third.
local function flash(position: Vector3, color: Color3, range: number, brightness: number, life: number)
	local part = holder(CFrame.new(position))
	local l = light(part, color, range, brightness * 0.35)
	tween(l, life, { Brightness = 0 })
	expire(part, life + 0.05)
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Brightness = 1.6
	e.Rate = 0
	e.Rotation = NumberRange.new(0)
	e.TimeScale = math.clamp(MarenFx.TimeScale, 0, 1)
	emitters[e] = true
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

local function around(): Vector3
	local a = math.random() * TAU
	return Vector3.new(math.cos(a), 0, math.sin(a))
end

local function cameraPosition(fallback: Vector3): Vector3
	local camera = workspace.CurrentCamera
	return if camera then camera.CFrame.Position else fallback + Vector3.new(0, 40, 25)
end

-- A frame at `at` whose Y axis is `up`.
local function upright(at: Vector3, up: Vector3): CFrame
	if up.Y > 0.999 then
		return CFrame.new(at)
	end
	local right = up:Cross(UP)
	right = if right.Magnitude > 0.01 then right.Unit else Vector3.new(1, 0, 0)
	return CFrame.fromMatrix(at, right, up)
end

local function ground(position: Vector3, floorY: number, lift: number?): Vector3
	return Vector3.new(position.X, floorY + (lift or 0), position.Z)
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
	t.LightEmission = 0.6
	t.LightInfluence = 0.3
	t.Brightness = 1.4
	t.FaceCamera = faceCamera
	t.Lifetime = lifetime
	t.MinLength = 0.05
	t.Color = color
	t.Transparency = sequence(0, 0.1, 0.6, 0.45, 1, 1)
	t.WidthScale = sequence(0, 1, 1, 0.2)
	t.Parent = parent
	return t, a0, a1
end

local WATER_TRAIL = ColorSequence.new({ ColorSequenceKeypoint.new(0, WHITE), ColorSequenceKeypoint.new(0.3, WATER_LIGHT), ColorSequenceKeypoint.new(1, WATER) })

-- ======================================================================= moving pieces
-- Flyers: thrown pieces under gravity. Aligned ones (drops, jets) point along their motion; others tumble.
type Flyer = { Parts: { MeshPart }, Position: Vector3, Velocity: Vector3, Gravity: number, Drag: number, Spin: Vector3, Align: boolean, Born: number, Life: number, Scale: number }
local flyers: { Flyer } = {}

local function fling(parts: { MeshPart }, from: Vector3, velocity: Vector3, life: number, scale: number, gravity: number, align: boolean, drag: number?)
	table.insert(flyers, {
		Parts = parts,
		Position = from,
		Velocity = velocity,
		Gravity = gravity,
		Drag = drag or 0.6,
		Spin = Vector3.new(math.random(-10, 10), math.random(-10, 10), math.random(-10, 10)),
		Align = align,
		Born = now(),
		Life = life,
		Scale = scale,
	})
	placeAll(parts, CFrame.new(from), 0.01)
end

local function drop(from: Vector3, velocity: Vector3, life: number, scale: number)
	fling(toon("Drop", WATER, scale), from, velocity, life, scale, GRAVITY, true)
end

-- Drops lobbed out of `at`, round `forward` within `degrees` (180 = all round).
local function drops(at: Vector3, forward: Vector3, degrees: number, count: number, speed: NumberRange, up: NumberRange, scale: number)
	for _ = 1, count do
		local v = coneDirection(forward, degrees) * (speed.Min + math.random() * (speed.Max - speed.Min)) + UP * (up.Min + math.random() * (up.Max - up.Min))
		drop(at, v, 0.45 + math.random() * 0.25, scale * (0.9 + math.random() * 0.5))
	end
end

-- A little glowing bubble drifting along `velocity`, slowing and shrinking away (the kit's motes).
local function mote(from: Vector3, velocity: Vector3, life: number, size: number, color: Color3?)
	fling({ mesh("Orb", color or WATER_LIGHT, 0.15, 0.01, Enum.Material.Neon) }, from, velocity, life, orbScale(0.28 * size), 0, false, 2.5)
end

-- Puffs: pop in past full size, settle, then shrink away while drifting (foam).
type Puff = { Parts: { MeshPart }, At: Vector3, Drift: Vector3, Yaw: number, Born: number, Life: number, Size: number }
local puffs: { Puff } = {}

local function puff(name: string, color: Color3, at: Vector3, life: number, size: number, drift: Vector3)
	local parts = toon(name, color, 0.01)
	table.insert(puffs, { Parts = parts, At = at, Drift = drift, Yaw = math.random() * TAU, Born = now(), Life = life, Size = size })
	placeAll(parts, CFrame.new(at), 0.01)
end

local function foam(at: Vector3, life: number, size: number, drift: Vector3)
	puff("Cloud", FOAM, at, life, size, drift)
end

-- Billows: explosion clouds hurled from one point to another, swelling with an overshoot, hanging, then
-- drifting on and shrinking away.
type Billow = { Parts: { MeshPart }, From: Vector3, To: Vector3, Drift: Vector3, Spin: Vector3, Born: number, Rise: number, Life: number, Size: number }
local billows: { Billow } = {}

local function billow(white: boolean, from: Vector3, to: Vector3, rise: number, life: number, size: number, drift: Vector3)
	local variant = math.random(0, 2) + (if white then 0 else 3)
	local parts = toon("Billow" .. variant, if white then FOAM else WATER, 0.01)
	table.insert(billows, {
		Parts = parts,
		From = from,
		To = to,
		Drift = drift,
		Spin = Vector3.new((math.random() - 0.5) * 0.8, math.random() * TAU, (math.random() - 0.5) * 0.8),
		Born = now(),
		Rise = rise,
		Life = life,
		Size = size,
	})
	placeAll(parts, CFrame.new(from), 0.01)
end

local function updatePieces(dt: number)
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
			local grow = if t < 0.12 then 0.6 + 0.4 * t / 0.12 elseif t < 0.6 then 1 else 1 - (t - 0.6) / 0.4
			local frame
			if f.Align and f.Velocity.Magnitude > 0.1 then
				frame = CFrame.lookAt(f.Position, f.Position + f.Velocity)
			else
				local age = clock - f.Born
				frame = CFrame.new(f.Position) * CFrame.Angles(f.Spin.X * age, f.Spin.Y * age, f.Spin.Z * age)
			end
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
				s = 0.3 + (1.18 - 0.3) * easeOut(t / 0.12)
			elseif t < 0.22 then
				s = 1.18 - 0.18 * (t - 0.12) / 0.1
			else
				s = 1 - ((t - 0.22) / 0.78) ^ 2
			end
			local drift = p.Drift * easeOut(t)
			placeAll(p.Parts, CFrame.new(p.At + drift) * CFrame.Angles(0, p.Yaw + t * 0.6, 0), math.max(p.Size * s, 0.01))
		end
	end
	for i = #billows, 1, -1 do
		local b = billows[i]
		local age = clock - b.Born
		local t = age / b.Life
		if t >= 1 then
			destroyAll(b.Parts)
			table.remove(billows, i)
		else
			local u = math.min(age / b.Rise, 1)
			local s
			if age < b.Rise then
				s = 0.25 + (1.15 - 0.25) * easeOut(u)
			elseif age < b.Rise + 0.08 then
				s = 1.15 - 0.15 * (age - b.Rise) / 0.08
			elseif t < 0.7 then
				s = 1 - 0.15 * (t - (b.Rise + 0.08) / b.Life) / math.max(0.7 - (b.Rise + 0.08) / b.Life, 0.01)
			else
				s = 0.85 * (1 - ((t - 0.7) / 0.3) ^ 1.5)
			end
			local at = b.From:Lerp(b.To, easeOut(u)) + b.Drift * math.max(t - b.Rise / b.Life, 0)
			local turn = CFrame.Angles(b.Spin.X * t, b.Spin.Y + t * 0.8, b.Spin.Z * t)
			placeAll(b.Parts, CFrame.new(at) * turn, math.max(b.Size * s, 0.01))
		end
	end
end

-- ======================================================================= shared bursts
-- The anime impact frame: a jagged white star facing the camera that snaps open for a few frames.
local function impact(position: Vector3, size: number)
	local star = mesh("Impact", WHITE, 0, 0.05, Enum.Material.Neon)
	local frame = CFrame.lookAt(position, cameraPosition(position)) * CFrame.Angles(math.rad(90), 0, 0) * CFrame.Angles(0, math.random() * TAU, 0)
	animate(0.12, function(t)
		local s = if t < 0.25 then size * (0.4 + 0.6 * t / 0.25) else size * (1 + 0.1 * t)
		placeAll({ star }, frame, s)
	end, function()
		star:Destroy()
	end)
end

-- One-shot spray of water streaks from `at` along its LookVector (cone half-angle `spread`), drawn thin
-- along their flight like the kit's spray spikes, about 2.6 * `size` studs long.
local function spray(at: CFrame, count: number, spread: number, speed: NumberRange, size: number, color: Color3?)
	local part = holder(at)
	emitter(part, {
		Texture = STREAK,
		Color = ColorSequence.new(WHITE, color or WATER_LIGHT),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Front,
		SpreadAngle = Vector2.new(spread, spread),
		Speed = speed,
		Lifetime = NumberRange.new(0.15, 0.28),
		Drag = 5,
		Squash = STREAK_SQUASH,
		Size = sequence(0, size * 0.55, 1, 0),
	}):Emit(count)
	expire(part, 1)
end

-- Glinting motes thrown out of `at`.
local function glints(at: Vector3, count: number, speed: number, size: number, color: Color3?)
	local part = holder(CFrame.new(at))
	emitter(part, {
		Texture = FLARE,
		Color = ColorSequence.new(WHITE, color or WATER_LIGHT),
		Lifetime = NumberRange.new(0.35, 0.6),
		Speed = NumberRange.new(speed * 0.4, speed),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 4, 0),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-200, 200),
		Drag = 2,
		Size = sequence(0, size, 1, 0),
	}):Emit(count)
	expire(part, 1)
end

-- A ring (torus) growing from r0 to r1 studs and fading; frame's Y axis is the ring's axis.
local function ringPulse(frame: CFrame, color: Color3, r0: number, r1: number, life: number)
	local unit = templates.Ring.Size / (templates.Ring.Size.X / 2)
	local ring = mesh("Ring", color, 0.05, 1, Enum.Material.Neon)
	ring.Size = unit * r0
	ring.CFrame = frame
	tween(ring, life, {
		Size = Vector3.new(unit.X * r1, unit.Y * 0.5, unit.Z * r1),
		Transparency = 1,
	})
	expire(ring, life + 0.05)
end

-- A crown of water bursting up (or back along `axis`) and flaring out, drops flung from its spike tips,
-- then sinking away. `size` is its base radius in studs.
local function crown(at: Vector3, size: number, life: number, axis: Vector3?, withDrops: boolean?)
	local parts = toon("Crown", WATER)
	local up = if axis then axis.Unit else UP
	local frame = upright(at, up) * CFrame.Angles(0, math.random() * TAU, 0)
	animate(life, function(t)
		local flare, height
		if t < 0.25 then
			local u = easeOut(t / 0.25)
			flare, height = 0.45 + 0.65 * u, 0.2 + 1.15 * u
		elseif t < 0.6 then
			local u = (t - 0.25) / 0.35
			flare, height = 1.1 + 0.4 * u, 1.35 - 0.35 * u
		else
			local u = (t - 0.6) / 0.4
			flare, height = 1.5 + 0.25 * u, 1 - u
		end
		placeStretched(parts, frame, size, Vector3.new(flare, math.max(height, 0.01), flare))
	end, function()
		destroyAll(parts)
	end)
	if withDrops ~= false then
		for i = 1, 6 do
			local a = (i / 6 + math.random() * 0.05) * TAU
			local out = (frame - frame.Position):VectorToWorldSpace(Vector3.new(math.cos(a), 0, math.sin(a)))
			local tip = at + out * 1.4 * size + up * 1.3 * size
			later(life * 0.2, drop, tip, out * (2.5 + math.random() * 2) * size + up * (4 + math.random() * 2), 0.33 + math.random() * 0.13, math.min(size, 1.6) * (1 + math.random() * 0.3))
		end
	end
end

-- Water striking something: an impact frame, a crown thrown back toward where it came from, drops,
-- spray and foam.
local function splash(at: Vector3, direction: Vector3, size: number)
	impact(at, 1.6 * size)
	crown(at, 0.55 * size, 0.27, -flat(direction), false)
	drops(at, -flat(direction), 120, math.round(8 * size), NumberRange.new(3, 7), NumberRange.new(4, 8), size)
	spray(CFrame.lookAt(at, at - flat(direction) + UP * 0.3), math.round(8 * size), 60, NumberRange.new(14, 24), 1.1 * size)
	for i = 1, 3 do
		foam(at + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 1.2, 0.4, 0.45 * size, UP * 0.8)
	end
	flash(at, WATER_LIGHT, 12 * size, 2.5, 0.25)
end

-- A heal landing: a soft splash, + signs rising, motes spiralling up, a green ring at the feet.
local function healBurst(at: Vector3, floorY: number)
	local feet = ground(at, floorY, 0.08)
	ringPulse(CFrame.new(feet), HEAL, 0.4, 2.6, 0.3)
	drops(at, Vector3.new(1, 0, 0), 180, 5, NumberRange.new(2, 4), NumberRange.new(3, 6), 0.85)
	glints(at, 10, 6, 0.45, HEAL)
	for i = 1, 3 do
		local plus = toon("Plus", HEAL, 0.01, Enum.Material.Neon)
		local start = at + Vector3.new((math.random() - 0.5) * 1.6, (math.random() - 0.3) * 1.2, (math.random() - 0.5) * 1)
		later((i - 1) * 0.06, function()
			animate(0.5, function(t)
				local s = if t < 0.15 then 1.3 * easeOut(t / 0.15) elseif t < 0.25 then 1.3 - 0.2 * (t - 0.15) / 0.1 else 1.1 * (1 - ((t - 0.25) / 0.75) ^ 2)
				local frame = CFrame.lookAt(start + UP * 2.4 * t, cameraPosition(start))
				placeAll(plus, frame, math.max(s * 1.4, 0.01))
			end, function()
				destroyAll(plus)
			end)
		end)
	end
	flash(at, HEAL, 12, 2, 0.3)
end

-- Wet ground: a glowing web of caustic light lines over a faint tint that spreads to `radius` in 0.2s,
-- shimmers (turning slowly) and dries away over `life` (mat_caustic's fade: full, then 0.7, then gone).
local function wetGround(at: Vector3, radius: number, floorY: number, life: number)
	local sheen = holder(CFrame.new(ground(at, floorY, 0.05)))
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.LightInfluence = 0
	gui.Brightness = 1.6
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.Parent = sheen
	local web = Instance.new("ImageLabel")
	web.BackgroundTransparency = 1
	web.Size = UDim2.fromScale(1, 1)
	web.Image = CAUSTIC
	web.ImageColor3 = WATER_LIGHT
	web.ImageTransparency = 1
	web.Parent = gui
	local spin = math.random() * TAU
	animate(life, function(t)
		local age = t * life
		local d = radius * 2 * (0.23 + 0.77 * easeOut(math.min(age / 0.2, 1)))
		sheen.Size = Vector3.new(d, 0.05, d)
		sheen.CFrame = CFrame.new(ground(at, floorY, 0.05)) * CFrame.Angles(0, spin + age * 0.25, 0)
		local strength = if age < 0.1 then age / 0.1 elseif t < 0.45 then 1 - 0.3 * t / 0.45 else 0.7 * (1 - (t - 0.45) / 0.55) ^ 2
		web.ImageTransparency = 1 - math.clamp(strength, 0, 1)
	end, function()
		sheen:Destroy()
	end)
end

-- The water thrown up falls back: drops raining down across a circle, a little after `delay`.
local function rain(centre: Vector3, radius: number, floorY: number, count: number, delay: number)
	for _ = 1, count do
		local land = ground(centre, floorY, 0.2) + around() * math.random() * radius
		later(delay + math.random() * 0.4, drop, land + UP * 9, -UP * 38, 0.25, 1.2)
	end
end

-- ======================================================================= punch
-- What sells a big hit on screen: the effects hold still for a moment (hit-stop, on the effect clock
-- only; the game itself never pauses), the camera shakes, and the screen pops brighter. Shake and pop
-- are felt in proportion to how close the hit is to what the camera is looking at.
local hold = 0 -- seconds of real time the effect clock stays still

local function hitStop(seconds: number)
	hold = math.max(hold, seconds)
end

-- How strongly a hit at `at` is felt: 1 at the centre of the view, fading to 0 by `reach` studs away.
local function nearness(at: Vector3, reach: number): number
	local camera = workspace.CurrentCamera
	if not camera then
		return 0
	end
	local look = camera.CFrame.LookVector
	local eye = camera.CFrame.Position
	local focus = if look.Y < -0.05 then eye + look * ((eye.Y - at.Y) / -look.Y) else at
	local d = Vector3.new(at.X - focus.X, 0, at.Z - focus.Z).Magnitude
	return math.clamp(1 - d / reach, 0, 1)
end

type Shake = { Born: number, Life: number, Strength: number }
local shakes: { Shake } = {}

-- Shakes the camera by up to `strength` studs, dying away over `life` seconds (real time). Applied after
-- the game camera has placed itself each frame, so it never builds up.
local function shake(at: Vector3, strength: number, life: number)
	local felt = strength * nearness(at, 60)
	if felt > 0.01 then
		table.insert(shakes, { Born = os.clock(), Life = life, Strength = felt })
	end
end

RunService:BindToRenderStep("MarenFxShake" .. HttpService:GenerateGUID(false), Enum.RenderPriority.Camera.Value + 5, function()
	local camera = workspace.CurrentCamera
	if #shakes == 0 or not camera or MarenFx.TimeScale <= 0 then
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
		camera.CFrame *= CFrame.new(x * amount, y * amount, 0) * CFrame.Angles(0, 0, math.rad(x * amount * 1.5))
	end
end)

-- The whole screen flashes brighter and harder for a few frames (on the effect clock).
local function pop(at: Vector3, strength: number, life: number)
	local felt = strength * nearness(at, 50)
	if felt <= 0.01 then
		return
	end
	local grade = Instance.new("ColorCorrectionEffect")
	grade.Name = "MarenFxPop"
	grade.Parent = Lighting
	animate(life, function(t)
		local u = (1 - t) ^ 2
		grade.Brightness = 0.15 * felt * u
		grade.Contrast = 0.5 * felt * u
		grade.Saturation = 0.25 * felt * u
	end, function()
		grade:Destroy()
	end)
end

-- ======================================================================= anime particle layer
-- Glowing sprites over the solid pieces: emitters are additive (LightEmission 1), so they glow by
-- themselves without large Neon surfaces, which set off the arena's bloom.

-- Four-point star glints thrown out of `at` in every direction, slowing, twinkling out.
local function sparkles(at: Vector3, count: number, speed: number, size: number, color: Color3?)
	local part = holder(CFrame.new(at))
	emitter(part, {
		Texture = SPARKLE,
		Color = ColorSequence.new(WHITE, color or WATER_LIGHT),
		Lifetime = NumberRange.new(0.45, 0.8),
		Speed = NumberRange.new(speed * 0.35, speed),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 4,
		Acceleration = Vector3.new(0, -6, 0),
		Rotation = NumberRange.new(0, 0),
		Size = sequence(0, size * 0.4, 0.15, size, 1, 0),
	}):Emit(count)
	expire(part, 1)
end

-- A soft glowing flare at `at`: snaps to `size` studs across and fades over `life`.
local function flare(at: Vector3, size: number, life: number, color: Color3)
	local part = holder(CFrame.new(at))
	emitter(part, {
		Texture = SOFT,
		Color = ColorSequence.new(color),
		Lifetime = NumberRange.new(life),
		Speed = NumberRange.new(0),
		Size = sequence(0, size * 0.5, 0.2, size, 1, size * 1.1),
		Transparency = sequence(0, 0, 0.3, 0.2, 1, 1),
	}):Emit(1)
	expire(part, life + 0.1)
end

-- A shockwave racing out along the floor: the ring sprite laid flat at `at` (on the floor), growing to
-- `radius` studs over `life`, its edge thinning out as it goes.
local function shockwave(at: Vector3, radius: number, life: number, color: Color3)
	local part = holder(CFrame.new(at))
	emitter(part, {
		Texture = SHOCK,
		Color = ColorSequence.new(WHITE, color),
		Brightness = 3,
		Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
		EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(0.01),
		Lifetime = NumberRange.new(life),
		-- Size is the sprite's half-width, so the ring's edge is at 0.8 * Size
		Size = sequence(0, radius * 0.15, 0.3, radius * 0.95, 1, radius * 1.25),
		Transparency = sequence(0, 0, 0.5, 0.15, 1, 1),
	}):Emit(1)
	expire(part, life + 0.1)
end

-- Emitters on `count` attachments round a circle of `radius` about `part`, each aimed straight out from
-- the centre (or in to it), tilted up by about `lift`. One emitter per direction: particles all start
-- where their emitter is at the next simulation step, so one emitter swung round a loop and emitting at
-- each stop would put every particle in the same place.
local function ringEmitters(part: BasePart, count: number, radius: number, inward: boolean, lift: number, props: { [string]: any }): { ParticleEmitter }
	local list = {}
	for i = 1, count do
		local a = (i - 1 + math.random() * 0.6) / count * TAU
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		local at = out * radius
		local attachment = Instance.new("Attachment")
		attachment.CFrame = CFrame.lookAt(at, at + (if inward then -out else out) + UP * lift * (0.5 + math.random()))
		attachment.Parent = part
		local e = emitter(attachment, props)
		e.EmissionDirection = Enum.NormalId.Front
		table.insert(list, e)
	end
	return list
end

-- Speed lines flung straight out all round from a ring `start` studs about `at`, low over the floor
-- (`lift` up from flat), each about `length` studs long.
local function speedLines(at: Vector3, count: number, start: number, speed: NumberRange, length: number, lift: number, color: Color3?)
	local part = holder(CFrame.new(at))
	for _, lines in ringEmitters(part, count, start, false, lift, {
		Texture = STREAK,
		Color = ColorSequence.new(WHITE, color or WATER_LIGHT),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Speed = speed,
		Lifetime = NumberRange.new(0.16, 0.26),
		Drag = 3,
		Size = sequence(0, length / STREAK_LENGTH * 0.5, 0.2, length / STREAK_LENGTH, 1, 0),
		Squash = STREAK_SQUASH,
	}) do
		lines:Emit(1)
	end
	expire(part, 1)
end

-- ======================================================================= Tide Orb (LMB)
export type Handle = { Body: MeshPart, Rim: MeshPart, Glint: MeshPart, Carrier: Part, Born: number, NextMote: number, NextDrip: number }

local ORB_SIZE = 1.4 -- the bubble's diameter

-- The bubble: translucent glowing water with a bright rim and a white glint, popping in with an
-- overshoot (a muzzle flash at her hand).
function MarenFx.Spawn(origin: Vector3, direction: Vector3): Handle
	local body = mesh("Orb", GLOW, 0.45, 0.01, Enum.Material.Neon)
	local glint = mesh("Orb", WHITE, 0, 0.01, Enum.Material.Neon)
	local carrier = holder(CFrame.lookAt(origin, origin + direction))
	light(carrier, WATER_LIGHT, 9, 0.7)
	impact(origin, 0.5)
	local handle = { Body = body, Rim = rim("Orb"), Glint = glint, Carrier = carrier, Born = now(), NextMote = now(), NextDrip = now() }
	MarenFx.Move(handle, origin, direction)
	return handle
end

-- Moves the bubble, wobbling and tumbling, shedding little bubbles that drift back and up, and drips.
function MarenFx.Move(handle: Handle, position: Vector3, direction: Vector3)
	local age = now() - handle.Born
	local dir = flat(direction)
	local grow = if age < 0.033 then 0.5 + 0.6 * age / 0.033 elseif age < 0.07 then 1.1 - 0.1 * (age - 0.033) / 0.037 else 1
	local wobble = 1 + 0.15 * math.sin(age * 69)
	local spin = CFrame.Angles(age * 15, age * 21, 0)
	local size = templates.Orb.Size * orbScale(ORB_SIZE) * grow
	handle.Body.Size = size * Vector3.new(wobble, 1 / wobble, wobble)
	handle.Body.CFrame = CFrame.new(position) * spin
	handle.Rim.Size = handle.Body.Size
	handle.Rim.CFrame = handle.Body.CFrame
	handle.Glint.Size = templates.Orb.Size * orbScale(0.25) * grow
	handle.Glint.CFrame = CFrame.new(position + Vector3.new(-0.22, 0.32, 0.2) * grow)
	handle.Carrier.CFrame = CFrame.lookAt(position, position + dir)
	local at = now()
	if at >= handle.NextMote then
		handle.NextMote = at + 1 / 45
		local jitter = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 0.8
		local drift = -dir * (1 + math.random() * 2) + side(dir) * (math.random() - 0.5) * 2.4 + UP * (0.4 + math.random() * 1.6)
		mote(position + jitter, drift, 0.3 + math.random() * 0.23, 0.7 + math.random() * 0.5)
	end
	if at >= handle.NextDrip then
		handle.NextDrip = at + 1 / 30
		drop(position, -dir * math.random() * 1.5 + side(dir) * (math.random() - 0.5) * 2 + UP * 1.5, 0.3, 0.8)
	end
end

-- healed: it reached an ally (a heal) rather than an enemy or a wall (a splash).
function MarenFx.Finish(handle: Handle, position: Vector3, direction: Vector3, reason: string, healed: boolean, floorY: number)
	handle.Body:Destroy()
	handle.Rim:Destroy()
	handle.Glint:Destroy()
	handle.Carrier:Destroy()
	if reason == "Cancelled" then
		return
	end
	if reason == "Hit" and healed then
		healBurst(position, floorY)
		for _ = 1, 6 do
			mote(position, around() * (3 + math.random() * 3) + UP * (2 + math.random() * 2), 0.4, 0.85, HEAL)
		end
	elseif reason == "Hit" or reason == "Countered" then
		splash(position, direction, 1)
	else
		splash(position, direction, 0.6)
	end
end

-- ======================================================================= casts (wind-ups)
export type Cast = { Parts: { Instance }, Update: (number, BasePart, Vector3) -> () }

local function hand(root: BasePart, facing: Vector3): Vector3
	return root.Position + flat(facing) * 1.1 + UP * 0.6
end

local function append(list: { Instance }, parts: { Instance })
	for _, p in parts do
		table.insert(list, p)
	end
end

-- Motes drawn in to a point over a cast (the kit's cast_gather): each starts somewhere round it, within
-- `radius`, at its own moment, and flies in, shrinking away as it arrives. Returns the motes and an
-- update(progress, centre).
local function gatherer(count: number, radius: number): ({ Instance }, (number, Vector3) -> ())
	local motes = {}
	local parts: { Instance } = {}
	for _ = 1, count do
		local offset = Vector3.new(math.random() * 2 - 1, math.random() * 2 - 1, math.random() * 1.3 - 0.5)
		offset = (if offset.Magnitude > 0.01 then offset.Unit else UP) * radius * (0.7 + math.random() * 0.3)
		local start = math.random() * 0.7
		local part = mesh("Orb", WATER_LIGHT, 1, 0.01, Enum.Material.Neon)
		table.insert(motes, { Part = part, Offset = offset, Start = start, Length = math.max(1 - start - math.random() * 0.1, 0.15), Size = 0.6 + math.random() * 0.4 })
		table.insert(parts, part)
	end
	return parts, function(progress: number, centre: Vector3)
		for _, m in motes do
			local t = (progress - m.Start) / m.Length
			if t <= 0 or t >= 1 then
				m.Part.Transparency = 1
			else
				local s = if t < 0.17 then 0.6 + 0.4 * t / 0.17 else 1 - (t - 0.17) / 0.83
				m.Part.Transparency = 0.15
				m.Part.Size = templates.Orb.Size * orbScale(0.28 * m.Size * math.max(s, 0.05))
				m.Part.CFrame = CFrame.new(centre + m.Offset * (1 - easeOut(t)))
			end
		end
	end
end

-- Tide Orb: a bubble swells in her hand.
local function orbCast(): Cast
	local bubble = mesh("Orb", GLOW, 0.45, 0.01, Enum.Material.Neon)
	local edge = rim("Orb")
	return {
		Parts = { bubble, edge },
		Update = function(progress: number, root: BasePart, facing: Vector3)
			local d = 1.1 * easeOut(progress)
			bubble.Size = templates.Orb.Size * orbScale(math.max(d, 0.01))
			bubble.CFrame = CFrame.new(hand(root, facing)) * CFrame.Angles(progress * 6, progress * 9, 0)
			edge.Size = bubble.Size
			edge.CFrame = bubble.CFrame
		end,
	}
end

-- Undertow: water drawn into a wobbling ball in her hands, a small wave spinning faster and faster under
-- it; at the release the ball is thrown forward.
local function undertowCast(): Cast
	local ball = toon("OrbWater", WATER)
	local swirl = toon("WaveSmall", WATER)
	local motes, gather = gatherer(16, 2.4)
	local parts: { Instance } = {}
	append(parts, ball)
	append(parts, swirl)
	append(parts, motes)
	return {
		Parts = parts,
		Update = function(progress: number, root: BasePart, facing: Vector3)
			local at = hand(root, facing)
			gather(progress, at)
			local wobble = 0.08 * math.sin(progress * 35)
			local size = 0.15 + 0.4 * easeOut(progress)
			if progress > 0.94 then
				local u = (progress - 0.94) / 0.06
				at += flat(facing) * 0.8 * u
				size *= 1 - u
			end
			placeStretched(ball, CFrame.new(at), math.max(size, 0.01), Vector3.new(1 + wobble, 1 - wobble, 1))
			placeAll(swirl, CFrame.new(hand(root, facing) - UP * 0.55) * CFrame.Angles(0, progress * progress * TAU * 1.5, 0), 0.2 + 0.55 * progress * progress)
		end,
	}
end

-- High Tide: three ropes of water spiral up round her into an orb overhead, motes drawn into it as it
-- swells and wobbles; at the end she brings it down on herself, squashing it.
local function tideCast(floorY: number): Cast
	local ropes = { toon("Rope0", WATER), toon("Rope1", WATER), toon("Rope2", WATER) }
	local orb = toon("OrbWater", WATER)
	local glint = mesh("Orb", WHITE, 0, 0.01, Enum.Material.Neon)
	local motes, gather = gatherer(20, 3.2)
	local glow = holder(CFrame.new())
	local l = light(glow, WATER_LIGHT, 14, 0)
	local parts: { Instance } = { glint, glow }
	for _, rope in ropes do
		append(parts, rope)
	end
	append(parts, orb)
	append(parts, motes)
	return {
		Parts = parts,
		Update = function(progress: number, root: BasePart, _facing: Vector3)
			local feet = ground(root.Position, floorY)
			-- the ropes rise in the first 0.4 of the cast, turn 1.2 times by 0.7, then draw in by 0.83
			local spin = CFrame.Angles(0, math.min(progress / 0.7, 1) * TAU * 1.2, 0)
			local rise = math.min(progress / 0.4, 1)
			local thin = if progress < 0.7 then 1 else math.max(1 - (progress - 0.7) / 0.13, 0.01)
			for _, rope in ropes do
				placeStretched(rope, CFrame.new(feet + UP * 0.05) * spin, 1, Vector3.new(thin, math.max(easeOut(rise), 0.01), thin))
			end
			-- the orb: appears at 0.2, swells to 1.45 by 0.83 (lifting a little), then is brought down,
			-- stretching as it falls and squashing flat on her
			local top = feet + UP * 7.4
			local at, stretch, size = top, Vector3.one, 0.01
			if progress >= 0.2 and progress < 0.83 then
				local wobble = 0.07 * math.sin(progress * 60)
				size = 0.4 + 1.1 * progress
				stretch = Vector3.new(1 + wobble, 1 - wobble, 1 - wobble)
			elseif progress >= 0.83 then
				local u = (progress - 0.83) / 0.17
				if u < 0.75 then
					local v = u / 0.75
					at = (top + UP * 0.5):Lerp(feet + UP * 2, v * v)
					size = 1.45 + (1.1 - 1.45) * v
					stretch = Vector3.new(1, 1 + (1.8 / 1.1 - 1) * v, 1)
				else
					local v = (u - 0.75) / 0.25
					at = (feet + UP * 2):Lerp(feet + UP * 1, v)
					size = 1.1 + 0.8 * v
					stretch = Vector3.new(1, (1.8 / 1.1) * (1 - v) + (0.7 / 1.9) * v, 1)
				end
			end
			placeStretched(orb, CFrame.new(at), math.max(size, 0.01), stretch)
			glint.Size = templates.Orb.Size * orbScale(0.36 * size)
			glint.CFrame = CFrame.new(at + Vector3.new(-0.38, 0.5, 0.55) * size)
			glint.Transparency = if progress >= 0.2 and progress < 0.97 then 0 else 1
			gather(math.clamp((progress - 0.2) / 0.63, 0, 1), top)
			glow.CFrame = CFrame.new(at)
			l.Brightness = if progress < 0.2 then 0 else 0.35 + 0.9 * math.min((progress - 0.2) / 0.63, 1)
		end,
	}
end

function MarenFx.NewCast(kind: string, floorY: number): Cast
	if kind == "Orb" then
		return orbCast()
	elseif kind == "Undertow" then
		return undertowCast()
	end
	return tideCast(floorY)
end

-- ======================================================================= Undertow (RMB)
local UNDERTOW_SEGMENTS = 9
local UNDERTOW_TRAVEL = 0.35 -- seconds for the front to reach full range
local UNDERTOW_CRASH = 0.17

-- A curling breaker rises at her feet and races out across the cone to `range`: crest segments laid side
-- by side along the front (so it widens as it travels without the crest itself growing; the middle
-- leads and stands tallest), each with a foam billow riding its lip and spray thrown off it, a low surge
-- of water following behind. Enemies are splashed as the front reaches them, allies healed as it washes
-- over them; at full range it topples forward and crashes in foam, crowns and drops.
function MarenFx.Undertow(root: BasePart, direction: Vector3, range: number, angle: number, hits: { BasePart }, healed: { BasePart }, floorY: number)
	local dir = flat(direction)
	local origin = ground(root.Position, floorY, 0.02)
	impact(hand(root, dir) + dir * 0.8, 1.4)
	flash(origin + dir * 4 + UP * 1.5, WATER_LIGHT, 22, 3, 0.37)
	local function reach(t: number): number
		return 1.2 + (range - 1.2) * (1 - (1 - t) ^ 1.6)
	end
	-- when the front (the middle of it) reaches `distance`
	local function arrival(distance: number): number
		local u = math.clamp((distance - 1.2) / (range - 1.2), 0, 1)
		return (1 - (1 - u) ^ (1 / 1.6)) * UNDERTOW_TRAVEL
	end
	local step = math.rad(angle / UNDERTOW_SEGMENTS)
	local total = UNDERTOW_TRAVEL + UNDERTOW_CRASH + 0.1
	for i = 0, UNDERTOW_SEGMENTS - 1 do
		local d = CFrame.Angles(0, -math.rad(angle / 2) + step * (i + 0.5), 0) * dir
		local crest = toon("Crest", WATER)
		local surge = toon("Surge", WATER)
		local lip = toon("Billow" .. i % 3, FOAM)
		local stagger = math.abs(i - (UNDERTOW_SEGMENTS - 1) / 2) * 0.5
		local tall = 1 - 0.25 * (stagger / 2) ^ 2
		local rEnd = reach(1) - stagger * 0.3
		local sprayer = holder(CFrame.new(origin))
		local streaks = emitter(sprayer, {
			Texture = STREAK,
			Color = ColorSequence.new(WHITE, WATER_LIGHT),
			Orientation = Enum.ParticleOrientation.VelocityParallel,
			EmissionDirection = Enum.NormalId.Front,
			SpreadAngle = Vector2.new(12, 12),
			Speed = NumberRange.new(9, 15),
			Lifetime = NumberRange.new(0.15, 0.2),
			Drag = 3,
			Rate = 20,
			Squash = STREAK_SQUASH,
			Size = sequence(0, 0.6, 1, 0),
		})
		local nextDrip = now() + 0.05
		animate(total, function(u)
			local age = u * total
			if age <= UNDERTOW_TRAVEL then
				local t = age / UNDERTOW_TRAVEL
				local r = reach(math.min(t * (1 + 0.02 * stagger), 1)) - stagger * 0.3
				local rise = math.min(t / 0.15, 1)
				local h = math.max((1 - (1 - rise) ^ 2) * tall, 0.02)
				local at = origin + d * r
				placeStretched(crest, CFrame.lookAt(at, at + d), 1, Vector3.new(r * step * 1.7, h, 1))
				local rs = math.max(r - 1.9, 0.5)
				local behind = origin + d * rs + UP * -0.01
				placeStretched(surge, CFrame.lookAt(behind, behind + d), 1, Vector3.new(rs * step * 1.8, h, 1))
				local top = origin + d * (r + 0.5) + UP * 2.9 * h
				placeAll(lip, CFrame.lookAt(top, top + d) * CFrame.Angles(0, t * 2, 0), 0.38 * h + 0.01)
				local lipAt = origin + d * (reach(t) + 0.6) + UP * 2.4 * h
				sprayer.CFrame = CFrame.lookAt(lipAt, lipAt + d * 11 + UP * 4.5)
				if now() >= nextDrip then
					nextDrip = now() + 0.1
					drop(lipAt, d * (4 + math.random() * 3) + UP * (3 + math.random() * 2), 0.37, 1.1)
				end
			else
				streaks.Enabled = false
				-- the crash: the crest topples forward and sinks, the surge drains away after it
				local e = easeOut(math.min((age - UNDERTOW_TRAVEL) / UNDERTOW_CRASH, 1))
				local at = origin + d * (rEnd + 1.2 * e)
				placeStretched(crest, CFrame.lookAt(at, at + d) * CFrame.Angles(math.rad(-40) * e, 0, 0), 1, Vector3.new(rEnd * step * (1.7 + 0.05 * e), math.max(tall * (1 - e), 0.01), 1 + 0.1 * e))
				local e2 = easeOut(math.min((age - UNDERTOW_TRAVEL) / (UNDERTOW_CRASH + 0.1), 1))
				local rs = rEnd - 1.9 + 1.3 * e2
				local behind = origin + d * rs + UP * -0.01
				placeStretched(surge, CFrame.lookAt(behind, behind + d), 1, Vector3.new((rEnd - 1.9) * step * (1.8 + 0.05 * e2), math.max(tall * (1 - e2), 0.01), 1))
				local l = math.min((age - UNDERTOW_TRAVEL) / 0.07, 1)
				local top = origin + d * (rEnd + 0.5) + UP * 2.9 * tall
				placeAll(lip, CFrame.lookAt(top, top + d) * CFrame.Angles(0, 2, 0), math.max((0.38 * tall + 0.01) * (1 - l), 0.01))
			end
		end, function()
			destroyAll(crest)
			destroyAll(surge)
			destroyAll(lip)
			expire(sprayer, 0.3)
		end)
		-- the crash at full reach: foam rolling on, drops, and a crown on every fourth segment
		later(UNDERTOW_TRAVEL, function()
			local front = origin + d * (rEnd + 0.8)
			for k = 0, 1 do
				later(0.033 + k * 0.033, foam, front + Vector3.new((math.random() - 0.5) * 1.2, 0.6, (math.random() - 0.5) * 1.2), 0.5, 0.9 + math.random() * 0.3, d * 1.6 + UP * 0.8)
			end
			later(0.05, drops, front + UP * 1.2, d, 40, 3, NumberRange.new(3, 6), NumberRange.new(4, 7), 0.75)
			if i % 4 == 0 then
				later(0.067, crown, front, 1, 0.33)
			end
		end)
	end
	for _, target in hits do
		local away = flat(target.Position - origin)
		later(arrival(Vector3.new(target.Position.X - origin.X, 0, target.Position.Z - origin.Z).Magnitude), function()
			if target.Parent then
				splash(target.Position, away, 0.9)
			end
		end)
	end
	for _, target in healed do
		later(arrival(Vector3.new(target.Position.X - origin.X, 0, target.Position.Z - origin.Z).Magnitude), function()
			if target.Parent then
				healBurst(target.Position, floorY)
			end
		end)
	end
end

-- ======================================================================= Surf (SPACE)
-- She rides a board of water while a great wave curls over her from behind (spray off its lip, foam
-- churning at its foot, a V of wake); it crashes forward as she lands.
function MarenFx.Surf(root: BasePart, from: Vector3, to: Vector3, startup: number, duration: number, floorY: number)
	local dir = flat(to - from)
	local barrel = toon("Barrel", WATER)
	local board = toon("Board", WATER_LIGHT)
	local lip = holder(CFrame.new(from))
	local lipSpray = emitter(lip, {
		Texture = STREAK,
		Color = ColorSequence.new(WHITE, WATER_LIGHT),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		EmissionDirection = Enum.NormalId.Front,
		SpreadAngle = Vector2.new(25, 40),
		Speed = NumberRange.new(10, 18),
		Lifetime = NumberRange.new(0.15, 0.25),
		Drag = 4,
		Rate = 90,
		Squash = STREAK_SQUASH,
		Size = sequence(0, 0.6, 1, 0),
	})
	lipSpray.Enabled = false
	local total = startup + duration
	local nextWake = 0
	animate(total + 0.18, function(t)
		local age = t * (total + 0.18)
		local feet = ground(root.Position, floorY)
		local riding = age >= startup and age <= total
		local u = math.clamp((age - startup) / duration, 0, 1)
		-- the barrel stands 5 studs behind her (its crest 2 behind, its lip curling over her)
		local grow = math.min(math.max(age - startup + 0.05, 0) / 0.08, 1)
		local height = if age <= total then easeOut(grow) else 1 - (age - total) / 0.18
		local reach = if age <= total then 0 else (age - total) / 0.18 * 2
		local base = feet - dir * (5 - reach)
		placeStretched(barrel, CFrame.lookAt(base, base + dir), 1, Vector3.new(1, math.max(height, 0.01), 1))
		placeStretched(board, CFrame.lookAt(feet + UP * 0.35, feet + UP * 0.35 + dir), if riding then 1.3 * grow + 0.01 else 0.01, Vector3.one)
		lip.CFrame = CFrame.lookAt(feet + UP * 4 + dir * 0.3, feet + UP * 3.5 + dir * 3)
		lipSpray.Enabled = riding
		if riding and now() >= nextWake then
			nextWake = now() + 0.03
			local across = side(dir)
			for _, s in { -1, 1 } do
				foam(feet - dir * 2.4 + across * s * 2.4 + UP * 0.15, 0.55, 0.85 + math.random() * 0.2, (-dir + across * s * 2.6) * 1)
			end
			foam(feet - dir * 1.4 + across * (math.random() - 0.5) * 3.6 + UP * 0.35, 0.37, 0.9 + math.random() * 0.3, -dir * 1.5 + UP * 0.6)
			drop(feet + UP * 3.9 + dir * 0.6 + across * (math.random() - 0.5) * 3.2, dir * (4 + math.random() * 4) + UP * 2, 0.37, 1)
		end
		if u >= 1 and lip:GetAttribute("Crashed") == nil then
			lip:SetAttribute("Crashed", true)
			local at = feet + dir * 1.2
			crown(at, 1.4, 0.33)
			splash(at + UP * 1.6, dir, 0.8)
			for i = 1, 6 do
				local a = (math.random() - 0.5) * 2.4
				later(i * 0.015, foam, at + dir * (0.6 + math.random() * 1.5) + side(dir) * a * 1.6 + UP * 0.4, 0.5, 0.9 + math.random() * 0.3, dir * 1.4 + side(dir) * a + UP * 0.6)
			end
			flash(at + UP * 2, WATER_LIGHT, 18, 3, 0.3)
		end
	end, function()
		destroyAll(barrel)
		destroyAll(board)
		expire(lip, 0.3)
		lipSpray.Enabled = false
	end)
end

-- Hasted: she skates on a stream of water laid down behind her as she moves, water streaming back off
-- her shoulders and splashing up from her feet, for `duration`.
function MarenFx.HasteStream(root: BasePart, duration: number, floorY: number)
	local trails = {}
	for _, s in { -1, 1 } do
		local t, a0, a1 = trail(root, Vector3.new(s * 0.75, 1.4, 0.2), Vector3.new(s * 0.75, 0.2, 0.2), WATER_TRAIL, 0.3, false)
		table.insert(trails, { t, a0, a1 })
	end
	local last = root.Position
	local nextStreak, nextSplash = 0, now() + 0.2
	animate(duration, function(t)
		if not root.Parent then
			return
		end
		local at = now()
		local moved = Vector3.new(root.Position.X - last.X, 0, root.Position.Z - last.Z)
		last = root.Position
		if moved.Magnitude < 0.02 or t >= 1 then
			return
		end
		local heading = moved.Unit
		local feet = ground(root.Position, floorY, 0.08)
		if at >= nextStreak then
			nextStreak = at + 0.035
			-- a flat streak of water on the floor, pointing back along her path, thinning away
			local streak = toon("Drop", WATER_LIGHT, 0.01)
			local frame = CFrame.lookAt(feet, feet - heading)
			animate(0.5, function(u)
				placeStretched(streak, frame, 2.4, Vector3.new(math.max(2.4 * (1 - u) + 0.2, 0.01), 0.35 * (1 - u) + 0.05, 2.6 - u))
			end, function()
				destroyAll(streak)
			end)
		end
		if at >= nextSplash then
			nextSplash = at + 0.2
			crown(feet - heading * 0.4, 0.45, 0.23, nil, false)
			drops(feet + UP * 0.3, -heading, 60, 3, NumberRange.new(2, 4), NumberRange.new(3, 5), 0.8)
		end
	end, function()
		for _, pieces in trails do
			pieces[2].Position = Vector3.new(0, 0.8, 0)
			pieces[3].Position = Vector3.new(0, 0.8, 0)
			expire(pieces[1], 0.4)
			expire(pieces[2], 0.4)
			expire(pieces[3], 0.4)
		end
	end)
end

-- ======================================================================= Riptide Bubble (Q)
local DOME_SQUASH = 0.85 -- the shell's height over its radius
local DOME_RISE = 0.067 -- from the geyser bursting up to the dome forming

type Dome = { Shell: MeshPart, Tint: MeshPart, Rim: MeshPart, Streams: { { MeshPart } }, Foam: { MeshPart }, Glints: { MeshPart }, Centre: Vector3, Radius: number, Born: number, EndsAt: number, Hit: number, NextBubble: number }
local domes: { [number]: Dome } = {}

-- Cast at the cursor: a geyser bursts out of the ground at `position` (with a crown of water) and falls
-- back into a dome of water `radius` round it: a glass shell with a glowing lining, three currents
-- winding up its sides and a ring of foam round its foot (turning slowly), glints on its face, bubbles
-- rising inside. After `duration` it bursts.
function MarenFx.NewDome(id: number, position: Vector3, radius: number, duration: number, floorY: number)
	local centre = ground(position, floorY, 0.02)
	local geyser = toon("Column", WATER)
	animate(0.22, function(t)
		local w, h
		if t < 0.38 then
			local u = easeOut(t / 0.38)
			w, h = 0.9 + 0.2 * u, 1.7 * u
		else
			local u = easeOut((t - 0.38) / 0.62)
			w, h = 1.1 + 0.5 * u, 1.7 * (1 - u)
		end
		placeStretched(geyser, CFrame.new(centre), 1, Vector3.new(w, math.max(h, 0.01), w))
	end, function()
		destroyAll(geyser)
	end)
	crown(centre, 1.4, 0.3)
	flash(centre + UP * 2, WATER_LIGHT, 18, 3, 0.27)
	local dome: Dome = {
		-- Glass: the arena's sky and lights glint off it, so it reads as a bubble from the game camera;
		-- a faint glowing lining just inside gives it its water colour
		Shell = mesh("DomeShell", BUBBLE, 0.35, 0.01, Enum.Material.Glass),
		Tint = mesh("DomeShell", GLOW, 0.82, 0.01, Enum.Material.Neon),
		Rim = rim("DomeShell"),
		Streams = { toon("DomeStream0", WATER, 0.01), toon("DomeStream1", WATER, 0.01), toon("DomeStream2", WATER, 0.01) },
		Foam = toon("DomeFoam", FOAM, 0.01),
		Glints = {},
		Centre = centre,
		Radius = radius,
		Born = now() + DOME_RISE,
		EndsAt = now() + duration,
		Hit = -1,
		NextBubble = now() + 0.2,
	}
	for _ = 1, 3 do
		local g = mesh("Orb", WHITE, 0, 0.01, Enum.Material.Neon)
		g.Transparency = 1
		table.insert(dome.Glints, g)
	end
	domes[id] = dome
end

-- An enemy projectile swallowed at `position`: a crown of water bursts out of the surface where it
-- landed (with an impact frame and drops), and the dome jolts.
function MarenFx.DomeHit(id: number, position: Vector3): boolean
	local dome = domes[id]
	if not dome then
		return false
	end
	dome.Hit = now()
	local out = Vector3.new(position.X - dome.Centre.X, 0, position.Z - dome.Centre.Z)
	out = if out.Magnitude > 0.01 then out.Unit else Vector3.new(1, 0, 0)
	local height = math.clamp(position.Y - dome.Centre.Y, 0.3, dome.Radius * DOME_SQUASH * 0.9)
	-- the point on the shell at that height, and the shell's normal there
	local across = dome.Radius * math.sqrt(math.max(1 - (height / (dome.Radius * DOME_SQUASH)) ^ 2, 0.04))
	local contact = dome.Centre + out * across * 0.98 + UP * height
	local normal = (out * (across / dome.Radius) + UP * (height / (dome.Radius * DOME_SQUASH * DOME_SQUASH))).Unit
	crown(contact, 0.55, 0.27, normal, true)
	impact(contact, 1.2)
	drops(contact, out, 70, 6, NumberRange.new(3, 6), NumberRange.new(3, 6), 0.8)
	flash(contact, WATER_LIGHT, 10, 2, 0.2)
	return true
end

-- The dome bursts from within: an impact frame, a crown, billows of water and foam thrown out round
-- it, drops and spray.
local function burstDome(dome: Dome)
	local R = dome.Radius
	local top = dome.Centre + UP * R * DOME_SQUASH * 0.6
	impact(top, 2.6)
	crown(dome.Centre, R * 0.45, 0.37)
	for i = 0, 9 do
		local a = i / 10 * TAU
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		billow(i % 2 == 1, dome.Centre + UP, dome.Centre + out * R * 0.9 + UP * (0.6 + (i % 3) * 0.8), 0.117, 0.43, 0.7 + math.random() * 0.25, out * 1.2 + UP * 0.6)
	end
	drops(top, Vector3.new(1, 0, 0), 180, 16, NumberRange.new(4, 8), NumberRange.new(5, 9), 0.75)
	spray(CFrame.lookAt(top, top + UP), 10, 90, NumberRange.new(10, 16), 1.2)
	flash(top, WATER_LIGHT, 18, 3, 0.3)
end

local function updateDomes()
	local at = now()
	for id, dome in domes do
		local age = at - dome.Born
		local left = dome.EndsAt - at
		if left <= 0 then
			dome.Shell:Destroy()
			dome.Tint:Destroy()
			dome.Rim:Destroy()
			destroyAll(dome.Glints)
			for _, stream in dome.Streams do
				destroyAll(stream)
			end
			destroyAll(dome.Foam)
			domes[id] = nil
			burstDome(dome)
			continue
		end
		local R = dome.Radius
		-- forming: out of the geyser, overshooting tall, then settling; swelling just before it bursts
		local wide, tall
		if age < 0 then
			wide, tall = 0.01, 0.01
		elseif age < 0.117 then
			local u = easeOut(age / 0.117)
			wide, tall = 0.1 + 1.02 * u, 1.25 * u
		elseif age < 0.2 then
			local u = (age - 0.117) / 0.083
			wide, tall = 1.12 - 0.12 * u, 1.25 - 0.25 * u
		else
			wide, tall = 1, 1
		end
		if left < 0.067 then
			local u = 1 - left / 0.067
			wide, tall = 1 + 0.15 * u, 1 + 0.2 * u
		end
		-- a jolt where a shot struck: pinched in and stretched up, then back
		local since = at - dome.Hit
		local jolt = if since < 0.05 then since / 0.05 elseif since < 0.15 then 1 - (since - 0.05) / 0.1 else 0
		local stretch = Vector3.new(wide * (1 - 0.05 * jolt), math.max(tall * (1 + 0.06 * jolt), 0.01), wide * (1 + 0.04 * jolt))
		local frame = CFrame.new(dome.Centre)
		local turn = frame * CFrame.Angles(0, math.max(age, 0) * TAU * 0.35, 0)
		placeStretched({ dome.Shell, dome.Rim }, frame, R, stretch)
		placeStretched({ dome.Tint }, frame, R * 0.96, stretch)
		for _, stream in dome.Streams do
			placeStretched(stream, turn, R, stretch)
		end
		placeStretched(dome.Foam, turn, R, stretch)
		-- glints on its face toward the camera's side, high on the left
		local shown = age > 0.067 and left > 0.067
		for i, glint in dome.Glints do
			local a = math.rad(125 + (i - 1) * 13)
			glint.Transparency = if shown then 0 else 1
			glint.Size = templates.Orb.Size * orbScale(0.25 * R)
			glint.CFrame = CFrame.new(dome.Centre + Vector3.new(math.cos(a) * 0.55 * R * stretch.X, (math.sin(a) * 0.55 * DOME_SQUASH + 0.25) * R * stretch.Y, 0.62 * R * stretch.Z))
		end
		-- bubbles rising inside
		if age > 0.2 and at >= dome.NextBubble then
			dome.NextBubble = at + 0.1
			mote(dome.Centre + around() * R * 0.55 + UP * 0.3, UP * (2 + math.random() * 1.2), 0.5, 0.9 + math.random() * 0.4)
		end
	end
end

-- ======================================================================= Whirlpool (E)
local BASIN_RADIUS = 5.05 -- the basin mesh's rim

-- The vortex opens at `position` and spins up over `gather` seconds (basin, foam arms, a rolling foam
-- rim, foam and drops spiralling down into its eye), then collapses with suction lines rushing in.
function MarenFx.Whirlpool(position: Vector3, radius: number, gather: number, floorY: number)
	local centre = ground(position, floorY, 0.02)
	local k = radius / BASIN_RADIUS
	local pieces = { toon("Basin", WATER), toon("RimFoam", FOAM) }
	for i = 0, 3 do
		table.insert(pieces, toon("VortexArm" .. i, FOAM))
	end
	local total = gather + 0.27
	local glow = holder(CFrame.new(centre + UP * 1.5))
	local l = light(glow, WATER_LIGHT, radius * 2.5, 0)
	tween(l, gather, { Brightness = 0.9 }, true)
	expire(glow, total)
	-- the anime layer: a glow welling up in the eye, suction lines and sparkles drawn in from all round
	-- the rim (faster and thicker as it spins up), and a glowing ring closing in on the eye
	local eye = holder(CFrame.new(centre + UP * 0.8))
	local eyeGlow = emitter(eye, {
		Texture = SOFT,
		Color = ColorSequence.new(WATER_LIGHT),
		Lifetime = NumberRange.new(0.2),
		Speed = NumberRange.new(0),
		Rate = 30,
		Size = sequence(0, 0.1, 1, 0.1),
		Transparency = sequence(0, 0.45, 1, 1),
	})
	local rimRing = holder(CFrame.new(centre + UP * 1.1))
	local suction = ringEmitters(rimRing, 14, radius * 1.25, true, 0, {
		Texture = STREAK,
		Color = ColorSequence.new(WHITE, WATER_LIGHT),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Speed = NumberRange.new(radius * 1.1 / 0.28),
		Lifetime = NumberRange.new(0.24, 0.28),
		Size = sequence(0, 0.35, 0.4, 0.8, 1, 0),
		Squash = STREAK_SQUASH,
		Transparency = sequence(0, 1, 0.2, 0, 1, 0.3),
	})
	local drawn = ringEmitters(rimRing, 10, radius * 1.2, true, 0, {
		Texture = SPARKLE,
		Color = ColorSequence.new(WHITE, WATER_LIGHT),
		Speed = NumberRange.new(radius * 1.1 / 0.55),
		SpreadAngle = Vector2.new(12, 12),
		Lifetime = NumberRange.new(0.5, 0.55),
		Size = sequence(0, 0, 0.2, 0.9, 1, 0.2),
	})
	local function setRate(list: { ParticleEmitter }, total: number)
		for _, e in list do
			e.Rate = total / #list
		end
	end
	-- the pull ring: a glowing ring on the floor just outside the basin, closing in on it, again and again
	for i = 0, math.floor(gather / 0.25) do
		later(i * 0.25, function()
			local part = holder(CFrame.new(ground(centre, floorY, 0.1)))
			emitter(part, {
				Texture = SHOCK,
				Color = ColorSequence.new(WATER_LIGHT),
				Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
				EmissionDirection = Enum.NormalId.Top,
				Speed = NumberRange.new(0.01),
				Lifetime = NumberRange.new(0.4),
				-- its edge (0.8 * Size) closes from 1.5 to 1 times the radius
				Size = sequence(0, radius * 1.9, 1, radius * 1.25),
				Transparency = sequence(0, 1, 0.3, 0.25, 1, 1),
			}):Emit(1)
			expire(part, 0.5)
		end)
	end
	later(gather + 0.067, function()
		eyeGlow.Rate = 0
		setRate(suction, 0)
		setRate(drawn, 0)
	end)
	expire(eye, total + 0.4)
	expire(rimRing, total + 0.6)
	animate(total, function(t)
		local age = t * total
		local charge = math.min(age / gather, 1)
		if age < gather + 0.067 then
			setRate(suction, 25 + 140 * charge * charge)
			setRate(drawn, 12 + 40 * charge)
		end
		local eyeSize = radius * (0.25 + 0.35 * charge * charge)
		eyeGlow.Size = sequence(0, eyeSize, 1, eyeSize * 1.3)
		-- spinning faster and faster (the kit's angles: Blender's +Z turn is Roblox's +Y turn)
		local spin = -TAU * 3.2 * t * t
		-- opening wide and tall with an overshoot, settling, holding, then collapsing to a point
		local wide, tall
		if age < 0.15 then
			local u = easeOut(age / 0.15)
			wide, tall = 0.15 + 0.93 * u, 1.25 * u
		elseif age < 0.233 then
			local u = (age - 0.15) / 0.083
			wide, tall = 1.08 - 0.08 * u, 1.25 - 0.25 * u
		elseif age < gather + 0.067 then
			wide, tall = 1, 1
		else
			local u = easeOut(math.min((age - gather - 0.067) / 0.183, 1))
			wide, tall = 1 - 0.8 * u, 1 - 0.5 * u
		end
		local frame = CFrame.new(centre) * CFrame.Angles(0, spin, 0)
		for _, piece in pieces do
			placeStretched(piece, frame, math.max(wide * k, 0.01), Vector3.new(1, math.max(tall / wide, 0.01), 1))
		end
	end, function()
		for _, piece in pieces do
			destroyAll(piece)
		end
	end)
	-- foam, bubbles and drops drawn round and down into the eye; the kit's angle a (Blender x = cos a,
	-- y = sin a) is Roblox (cos a, -sin a), Blender's y running along Roblox's -Z
	for i = 1, 18 do
		local life = 0.37 + math.random() * 0.2
		local r0, a0 = radius * (0.75 + math.random() * 0.25), math.random() * TAU
		later(0.067 + (i - 1) * 0.033, function()
			local kind = i % 4
			local piece = if kind == 2 then { mesh("Orb", WATER_LIGHT, 0.15, 0.01, Enum.Material.Neon) } elseif kind == 3 then toon("Drop", WATER, 0.01) else toon("Cloud", FOAM, 0.01)
			local size = if kind == 2 then orbScale(0.28 * 1.1) elseif kind == 3 then 1.2 else 0.5
			animate(life, function(t)
				local r = r0 * (1 - t) + 0.3 * t
				local a = a0 - 1.4 * TAU * t
				local floor = 0.05 + 1.0 * (math.min(r, radius) / radius) ^ 1.8
				placeAll(piece, CFrame.new(centre + Vector3.new(math.cos(a) * r, floor * k + 0.35, -math.sin(a) * r)) * CFrame.Angles(0, a, 0), math.max(size * (1 - t ^ 3), 0.01))
			end, function()
				destroyAll(piece)
			end)
		end)
	end
	-- the collapse: streaks rushing in from all round to the centre
	later(math.max(gather - 0.12, 0), function()
		for i = 1, 18 do
			local a = i / 18 * TAU + (math.random() - 0.5) * 0.2
			local from = centre + Vector3.new(math.cos(a), 0, math.sin(a)) * (radius + 1 + math.random() * 2) + UP * (0.5 + math.random() * 2.3)
			later(math.random() * 0.12, spray, CFrame.lookAt(from, centre + UP * 1.4), 1, 0, NumberRange.new(40, 50), 1.1)
		end
	end)
end

-- The whirlpool erupts: a white-hot flash, a column of water and foam billows mushrooming up, rings of
-- billows rolling out along the floor, jets of water, drops thrown high and raining back, wet ground.
function MarenFx.WhirlpoolBurst(position: Vector3, radius: number, floorY: number)
	local centre = ground(position, floorY)
	local k = radius / 4.6 -- the kit's pool was 4.6 studs across
	-- the punch: everything holds on the white-hot first frame, the camera kicks, the screen pops
	hitStop(0.07)
	shake(centre, 0.9 * k, 0.45)
	pop(centre, 1, 0.16)
	-- the glow and anime layer over the blast: a flare, two shockwaves racing along the floor, speed
	-- lines and star glints flung out, glowing motes left hanging and drifting up
	flare(centre + UP * 2, 10 * k, 0.25, WATER_LIGHT)
	-- (out past the ring of billows rolling along the floor, about 7 * k)
	shockwave(ground(centre, floorY, 0.12), 15 * k, 0.35, WATER_LIGHT)
	later(0.06, shockwave, ground(centre, floorY, 0.1), 12 * k, 0.5, WATER_LIGHT)
	speedLines(centre + UP * 0.8, 30, 2.5 * k, NumberRange.new(55, 75), 6 * k, 0.15)
	sparkles(centre + UP * 5, 36, 60 * k, 1.6)
	local dust = holder(CFrame.new(centre + UP * 1.5))
	dust.Size = Vector3.new(radius * 2.2, 2, radius * 2.2)
	emitter(dust, {
		Texture = SOFT,
		Color = ColorSequence.new(WATER_LIGHT),
		Shape = Enum.ParticleEmitterShape.Box,
		Speed = NumberRange.new(0.5, 2),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 2.5, 0),
		Lifetime = NumberRange.new(1, 1.7),
		Size = sequence(0, 0, 0.15, 0.9, 1, 0),
		Transparency = sequence(0, 0, 0.7, 0.2, 1, 1),
	}):Emit(40)
	expire(dust, 1.8)
	local core = mesh("Orb", WHITE, 0, 0.01, Enum.Material.Neon)
	animate(0.14, function(t)
		local d = 0.65 * (if t < 0.35 then 0.9 + 4.7 * easeOut(t / 0.35) elseif t < 0.6 then 5.6 + 1.4 * (t - 0.35) / 0.25 else 7 * (1 - (t - 0.6) / 0.4))
		core.Size = templates.Orb.Size * orbScale(math.max(d * k, 0.01))
		core.CFrame = CFrame.new(centre + UP * 1.8)
	end, function()
		core:Destroy()
	end)
	impact(centre + UP * 2.2, 4.8 * k)
	later(0.05, impact, centre + UP * 4, 3.4 * k)
	-- the column, mushrooming at the top
	for i = 0, 17 do
		local t = i / 17
		local a = math.random() * TAU
		local spread = (0.6 + 1.6 * t * t) * (0.6 + math.random() * 0.4) * k
		local to = centre + Vector3.new(math.cos(a) * spread, 1.2 + 8 * t, math.sin(a) * spread)
		local white = t > 0.55 or i % 3 == 0
		later(t * 0.08, billow, white, centre + UP, to, 0.1 + 0.08 * t, 0.8 + math.random() * 0.23, (1.2 + 1.1 * t) * (0.9 + math.random() * 0.2) * k, Vector3.new(math.cos(a) * 0.8, 1.5, math.sin(a) * 0.8))
	end
	for i = 1, 7 do
		local a = i / 7 * TAU + (math.random() - 0.5) * 0.4
		local to = centre + Vector3.new(math.cos(a) * 3 * k, 9 + (math.random() - 0.5) * 1.2, math.sin(a) * 3 * k)
		later(0.08, billow, true, centre + UP * 6, to, 0.17, 0.77 + math.random() * 0.17, (1.6 + math.random() * 0.4) * k, Vector3.new(math.cos(a) * 1.6, 1, math.sin(a) * 1.6))
	end
	-- the ground shock: two uneven rings of billows rolling out along the floor
	for rank, ring in { { 26, 6.6, 0.02, true, 1.25 }, { 16, 4.2, 0.05, false, 1.05 } } do
		local count, reach, delay, white, size = ring[1], ring[2], ring[3], ring[4], ring[5]
		for i = 1, count do
			local a = (i + 0.5 * (rank - 1) + (math.random() - 0.5) * 0.7) / count * TAU
			local d = Vector3.new(math.cos(a), 0, math.sin(a))
			local r = (reach + (math.random() - 0.5) * 1.4) * k
			later(delay + math.random() * 0.03, billow, white, centre + d * k + UP * 0.5, centre + d * r + UP * (0.5 + math.random() * 0.7), 0.13 + math.random() * 0.07, 0.4 + math.random() * 0.2, size * (0.8 + math.random() * 0.5) * k, d * 1.4 + UP * 0.4)
		end
	end
	-- jets of water, spray, drops lobbed high
	for _ = 1, 16 do
		local dir = (around() + UP * (0.25 + math.random() * 1.15)).Unit
		fling(toon("Jet", WATER, 1), centre + UP * 1.5, dir * (24 + math.random() * 10) * k, 0.23 + math.random() * 0.1, 1 + math.random() * 0.4, GRAVITY * 0.5, true, 2)
	end
	spray(CFrame.lookAt(centre + UP * 2, centre + UP * 10), 22, 90, NumberRange.new(20, 32), 1.8)
	drops(centre + UP * 3, Vector3.new(1, 0, 0), 180, 24, NumberRange.new(6, 12), NumberRange.new(8, 14), 1.1)
	flash(centre + UP * 3, WATER_LIGHT, 24 * k, 4, 0.4)
	local column = holder(CFrame.new(centre + UP * 5))
	local glow = light(column, WATER_LIGHT, 30 * k, 1.1)
	tween(glow, 0.8, { Brightness = 0 })
	expire(column, 0.85)
	rain(centre, 5.5 * k, floorY, 20, 0.33)
	wetGround(centre, 6.8 * k, floorY, 1.7)
end

-- Stunned by Maren: three bubbles circling the head for `duration`.
function MarenFx.StunBubbles(root: BasePart, duration: number)
	local bubbles = {}
	for _ = 1, 3 do
		table.insert(bubbles, { mesh("Orb", GLOW, 0.4, 0.01, Enum.Material.Neon), mesh("Orb", WHITE, 0, 0.01, Enum.Material.Neon) })
	end
	local born = now()
	animate(duration, function(t)
		if not root.Parent then
			return
		end
		local age = now() - born
		local grow = if age < 0.08 then age / 0.08 * 1.2 elseif age < 0.13 then 1.2 - (age - 0.08) / 0.05 * 0.2 else 1
		if t > 0.85 then
			grow *= (1 - t) / 0.15
		end
		local centre = root.Position + Vector3.new(0, 3.2, 0)
		for i, pair in bubbles do
			local a = age * 8 + i / 3 * TAU
			local p = centre + Vector3.new(math.cos(a), 0.18 * math.sin(a * 2), math.sin(a))
			pair[1].Size = templates.Orb.Size * orbScale(math.max(0.7 * grow, 0.01))
			pair[1].CFrame = CFrame.new(p)
			pair[2].Size = templates.Orb.Size * orbScale(math.max(0.16 * grow, 0.01))
			pair[2].CFrame = CFrame.new(p + Vector3.new(-0.15, 0.17, 0))
		end
	end, function()
		for _, pair in bubbles do
			local at = pair[1].Position
			destroyAll(pair)
			glints(at, 4, 4, 0.3)
		end
	end)
end

-- ======================================================================= High Tide (R)
local PETAL_WIDTH = 4.5 -- the petal mesh's width across

-- The orb comes down and the tide explodes out of her: a crown of water, two ranks of breaking waves
-- racing outward like a flower opening, a shock of spray, geysers under every enemy struck (and round
-- the edge), the water raining back down on wet ground, and a cleansing shower over each ally cleansed.
function MarenFx.HighTide(position: Vector3, radius: number, hits: { BasePart }, cleansed: { BasePart }, floorY: number)
	local centre = ground(position, floorY)
	local k = radius / 8 -- the kit's tide reached 8 studs
	impact(centre + UP * 2.5, 3.4 * k)
	crown(centre, 2.6 * k, 0.43)
	for rank, wave in { { 8, 0, 7.6, 1 }, { 8, 0.08, 5.4, 0.75 } } do
		local count, delay, reach, size = wave[1], wave[2], wave[3] * k, wave[4] * k
		for i = 1, count do
			local a = (i + 0.5 * (rank - 1)) / count * TAU
			local out = Vector3.new(math.cos(a), 0, math.sin(a))
			later(delay, function()
				local petal = toon("Petal", WATER)
				animate(0.37, function(t)
					local r, sx, sy, sz
					if t < 0.32 then
						local u = easeOut(t / 0.32)
						r, sx, sy, sz = 1 + (reach * 0.55 - 1) * u, 0.35 + 0.4 * u, 0.3 + 1.2 * u, 0.6 + 0.4 * u
					elseif t < 0.68 then
						local u = (t - 0.32) / 0.36
						r, sx, sy, sz = reach * (0.55 + 0.35 * u), 0.75 + 0.25 * u, 1.5 - 0.35 * u, 1
					else
						local u = (t - 0.68) / 0.32
						r, sx, sy, sz = reach * (0.9 + 0.1 * u), 1 + 0.1 * u, 1.15 * (1 - u), 1 - 0.1 * u
					end
					local at = centre + out * r + UP * 0.02
					placeStretched(petal, CFrame.lookAt(at, at + out), size, Vector3.new(sx, math.max(sy, 0.01), sz))
				end, function()
					destroyAll(petal)
				end)
			end)
		end
	end
	-- the shock: a glowing dome of water swelling out over the circle and flattening away
	local shock = mesh("DomeShell", GLOW, 0.6, 0.01, Enum.Material.Neon)
	local edge = rim("DomeShell")
	animate(0.22, function(t)
		local r, h
		if t < 0.77 then
			local u = easeOut(t / 0.77)
			r, h = 1 + 7 * u, 0.6 + 2 * u
		else
			local u = (t - 0.77) / 0.23
			r, h = 8 + 0.6 * u, 2.6 * (1 - u)
		end
		placeStretched({ shock, edge }, CFrame.new(centre), r * k, Vector3.new(1, math.max(h / (r * DOME_SQUASH), 0.01), 1))
		shock.Transparency = 0.6 + 0.3 * t
		edge.Transparency = t
	end, function()
		shock:Destroy()
		edge:Destroy()
	end)
	spray(CFrame.lookAt(centre + UP * 1.2, centre + UP * 10), 22, 90, NumberRange.new(18, 28), 1.6)
	flash(centre + UP * 3, WATER_LIGHT, 40 * k, 6, 0.37)
	wetGround(centre, radius, floorY, 1.8)
	-- geysers: under each enemy struck, and smaller ones round the edge
	local spots: { { At: Vector3, Size: number } } = {}
	for _, target in hits do
		table.insert(spots, { At = ground(target.Position, floorY), Size = 0.75 })
	end
	for i = 1, 5 do
		local a = math.rad(30 + i * 72)
		table.insert(spots, { At = centre + Vector3.new(math.cos(a), 0, math.sin(a)) * 7.4 * k, Size = 0.5 })
	end
	for i, spot in spots do
		local at, size = spot.At, spot.Size
		local delay = 0.15 + (if i <= #hits then 0 else 0.03 + math.random() * 0.09)
		later(delay, function()
			local geyser = toon("Column", WATER)
			animate(0.37, function(t)
				local w, h
				if t < 0.23 then
					local u = easeOut(t / 0.23)
					w, h = 1 + 0.1 * u, 1.6 * u
				elseif t < 0.64 then
					local u = (t - 0.23) / 0.41
					w, h = 1.1 - 0.1 * u, 1.6 - 0.3 * u
				else
					local u = (t - 0.64) / 0.36
					w, h = 1 - 0.6 * u, 1.3 * (1 - u)
				end
				placeStretched(geyser, CFrame.new(at), size, Vector3.new(w, math.max(h, 0.01), w))
			end, function()
				destroyAll(geyser)
			end)
			crown(at, size * 1.3, 0.3, nil, i <= #hits)
		end)
	end
	rain(centre, radius, floorY, 26, 0.23)
	-- the cleansing shower: water pouring down over each ally cleansed, washing them clean
	for _, target in cleansed do
		later(0.2, function()
			if not target.Parent then
				return
			end
			local feet = ground(target.Position, floorY)
			for i = 0, 5 do
				later(i * 0.03, spray, CFrame.lookAt(feet + UP * 9 + around() * 0.6, feet), 3, 6, NumberRange.new(36, 44), 1.4, WHITE)
			end
			later(0.13, crown, feet, 0.9, 0.3)
			later(0.23, healBurst, target.Position, floorY)
			later(0.23, glints, target.Position + UP * 0.5, 14, 8, 0.5, WHITE)
		end)
	end
end

-- The clock and everything driven from it. A plain connection, not a named render step, so separate
-- copies of this module (each with its own clock) never replace one another's.
local function step(dt: number)
	clock += dt
	runTimers()
	updatePieces(dt)
	updateDomes()
end

RunService.RenderStepped:Connect(function(dt)
	if hold > 0 then
		hold -= dt
		step(0)
	else
		step(dt * MarenFx.TimeScale)
	end
end)

-- Steps every effect on by `seconds`, a sixtieth at a time (with the clock frozen, to look at a given
-- moment; what animates per frame is drawn at the new time on the next frame).
function MarenFx.Advance(seconds: number)
	local count = math.max(math.ceil(seconds * 60), 1)
	for _ = 1, count do
		step(seconds / count)
	end
end

return MarenFx
