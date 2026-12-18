-- Khepri's kit, rebuilt from Roblox primitives in the house style (the Godot build plays Blender exports,
-- pantheon/scripts/client/fx/champions/khepri_fx.gd; the beats, timings and colours follow it).
-- Sun-baked sand that flows as ribbons and hardens into sandstone, coppery bronze scarab shell, turquoise inlay.
--   The maul: a bronze scarab maul with turquoise bands, conjured at his right shoulder for each action and
--        swung through the kit's poses (wind-up, the two combo swings, the wall / sinkhole slam, the brace, the
--        charge), then crumbling to sand once he rests. (Godot poses the arms + maul of his model; Roblox bodies
--        have no such rig, so the maul is drawn on its own.)
--   LMB  CastStarted: wind-up; ConeStrike #1 a heavy horizontal sweep, #2 an overhead slam that cracks the floor
--   Passive SandArmour: visible stacks of sandstone plates (bronze-gold rims, lapis glyphs) orbiting the body, one
--        per quarter layer: an inner ring at level 1, an outer counter-turning ring + a sun-disc on the floor at
--        level 2; plates spiral up out of the floor on sand ribbons and click in, crack off as chips on absorbed
--        hits, and the last goes in a sand burst (see the section)
--   RMB  SandwallRaised: a sand wave runs out to the point and a curved sandstone wall (bronze cap, turquoise
--        inlay) bursts up along the arc; SandwallLowered: it sinks back into the floor; KnockedUp: a sand geyser
--        under whoever stood on its line; ProjectileEnded on the wall: sand spray off its face
--   Q    DuneShell: a sand vortex, then two bronze scarab elytra rise from the floor and clamp shut over him (gold
--        seam, scarab glyph turning on the floor, sand trickling), sand ribbons + a golden grain coat on allies in
--        range; at the end the case cracks along the seam and folds back into sand; Damage on him while shelled:
--        a bronze ping toward the attacker and the seam flares (see the section)
--   E    SinkholeMarked: cracks spreading in a ring as the disc fills over the delay; SinkholeOpened: the pit
--        caves in (dark sand discs, a sandstone rim, spiral arms of sand turning toward the centre);
--        SinkholeClosed: it fills back in
--   R    RollStarted: he curls up in a swirl of sand, the body hides and a bronze sun-ball rolls (turquoise bands
--        tumbling, a sand wake every 0.1 s); RollHit: impact + scatter; RollEnded: he unfurls
--   SPACE Dash (SandSurge): a sand wave runs the path with a crest riding him, then the slam where it ends;
--        ForcedMovement meanwhile: the carried enemy is gripped by sand
--   Stunned by Khepri: bronze scarabs circling the head + a turquoise glow; Slowed by Khepri: sand swirling round
--   the feet.
-- Not ported: the knock-up's visual lift of the body (Godot lifts the drawn body; Roblox characters are
-- physical, so it stays on the floor and the geyser carries the read).
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local KhepriFx = {}

local rng = Random.new()

local UP = Vector3.yAxis
local FPS = 30
local WAKE_EVERY = 0.1
local BALL_R = 1.86 -- the sun-ball's radius in studs (the kit's 0.62 x 3)
local SAND = Color3.new(0.95, 0.78, 0.5)
local BRONZE = Color3.new(0.9, 0.45, 0.2)
local TURQ = Color3.new(0.35, 0.95, 0.8)
local IVORY = Color3.new(1, 0.95, 0.82)
local SANDSTONE = Color3.fromRGB(214, 172, 112)
local SANDSTONE_DARK = Color3.fromRGB(160, 118, 70)
local BRONZE_DARK = Color3.fromRGB(128, 62, 28)
local PIT = Color3.fromRGB(96, 66, 38)
local PIT_DEEP = Color3.fromRGB(52, 34, 20)
local DUST = Color3.fromRGB(200, 164, 108)
local TINY = Vector3.one * 0.05

local function floorY(): number
	return Config.Arena.FloorY
end

local function ground(p: Vector3, lift: number?): Vector3
	return Vector3.new(p.X, floorY() + (lift or 0), p.Z)
end

local function flat(v: Vector3?): Vector3
	if typeof(v) ~= "Vector3" then
		return Vector3.new(0, 0, -1)
	end
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.001 then f.Unit else Vector3.new(0, 0, -1)
end

local function rootOf(model: any): BasePart?
	if typeof(model) ~= "Instance" or not model.Parent then
		return nil
	end
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function isModel(model: any): boolean
	return typeof(model) == "Instance" and model:IsA("Model")
end

local function isKhepri(model: any): boolean
	return typeof(model) == "Instance" and model:GetAttribute("ChampionId") == "Khepri"
end

local function facingOf(root: BasePart): Vector3
	return flat(root.CFrame.LookVector)
end

-- A frame on the floor under the root, turned with its facing (what riders hang off).
local function bodyFrame(root: BasePart): CFrame
	local p = root.Position
	return CFrame.lookAt(p, p + facingOf(root))
end

local function part(props: { [string]: any }): Part
	return ToonFx.Part(props)
end

local function tween(instance: Instance, time: number, goals, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	t:Play()
	return t
end

-- Fades a part out over `time` and removes it.
local function fadeOut(p: BasePart, time: number)
	if not p.Parent then
		return
	end
	tween(p, time, { Transparency = 1 })
	Debris:AddItem(p, time)
end

-- Shrinks a part to nothing over `time` and removes it.
local function shrinkOut(p: BasePart, time: number)
	if not p.Parent then
		return
	end
	tween(p, time, { Size = TINY, Transparency = math.max(p.Transparency, 0.3) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Debris:AddItem(p, time)
end

local function flash(model: any, color: Color3)
	if isModel(model) and model.Parent then
		HighlightController.Flash(model, color)
	end
end

local function setGlow(model: any, key: string, fill: Color3?, fillTransparency: number?, outline: Color3?)
	if isModel(model) then
		HighlightController.SetGlow(model, key, fill, fillTransparency, outline)
	end
end

-- A flat disc on the floor.
local function disk(at: Vector3, radius: number, color: Color3, transparency: number, material: Enum.Material?): Part
	return part({
		Name = "KhepriDisk",
		Shape = Enum.PartType.Cylinder,
		Material = material or Enum.Material.Neon,
		Color = color,
		Transparency = transparency,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
	})
end

local function diskSize(radius: number): Vector3
	return Vector3.new(0.05, radius * 2, radius * 2)
end

-- Hides (or shows again) a character's body on this client (the Rolling Sun ball replaces it).
local function setHidden(model: any, amount: number)
	if not isModel(model) then
		return
	end
	for _, d in model:GetDescendants() do
		if (d:IsA("BasePart") and d.Name ~= "CombatantRing") or d:IsA("Decal") then
			(d :: any).LocalTransparencyModifier = amount
		end
	end
end

-- ----------------------------------------------------------------------- frame loop + camera shake

-- Per-frame jobs: each returns false when done.
local jobs: { (dt: number) -> boolean } = {}
local function everyFrame(job: (dt: number) -> boolean)
	table.insert(jobs, job)
end

local shakes: { { Born: number, Life: number, Strength: number } } = {}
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

-- ----------------------------------------------------------------------- the maul

-- Kit poses as { Pitch, Yaw } in degrees about his right shoulder: pitch 0 = haft straight up, negative tips
-- it forward (-90 level ahead, -180 straight down), positive back; yaw positive turns it to his left.
type Pose = { number }
local REST: Pose = { -150, -15 }
local WIND1: Pose = { -60, -130 }
local RAISE: Pose = { 10, 0 }
local SLAM: Pose = { -127, 0 }
local BRACE: Pose = { -145, -12 }
local CHARGE: Pose = { 25, -10 }
local SLAM2_START: Pose = { 22, 0 }

local function lerpPose(a: Pose, b: Pose, t: number): Pose
	return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t }
end

-- The first combo swing: a level sweep from behind his right to ahead on his left.
local function sweep1(t: number): Pose
	return { -95, -130 + 195 * t }
end

-- The second: overhead and down into the floor ahead.
local function sweep2(t: number): Pose
	return { 22 - 164 * t, 0 }
end

type Maul = {
	Model: Model,
	Haft: BasePart,
	Head: BasePart,
	Bands: { BasePart },
	Trail: Trail,
	Fn: (t: number) -> Pose,
	Start: number,
	Len: number,
	Last: Pose,
}
local mauls: { [Model]: Maul } = {}

local function newMaul(model: Model): Maul
	local haft = part({ Name = "KhepriMaulHaft", Material = Enum.Material.SmoothPlastic, Color = BRONZE_DARK, Size = Vector3.new(0.26, 3.2, 0.26) })
	local head = part({ Name = "KhepriMaulHead", Material = Enum.Material.SmoothPlastic, Color = BRONZE, Size = Vector3.new(1.0, 1.0, 1.8) })
	local bands = {}
	for _ = 1, 2 do
		table.insert(bands, part({ Name = "KhepriMaulBand", Color = TURQ, Size = Vector3.new(1.06, 1.06, 0.2) }))
	end
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0.5, 0)
	a0.Parent = head
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -0.9, 0)
	a1.Parent = head
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(IVORY, SAND)
	trail.Transparency = NumberSequence.new(0.15, 1)
	trail.Lifetime = 0.16
	trail.LightEmission = 0.6
	trail.FaceCamera = true
	trail.Parent = head
	local root = rootOf(model)
	if root then
		ToonFx.Puffs(root.Position + UP * 1.5, SAND, 3, 1, 0.8, 0.35)
	end
	return { Model = model, Haft = haft, Head = head, Bands = bands, Trail = trail, Fn = function()
		return REST
	end, Start = os.clock(), Len = 0, Last = REST }
end

local function placeMaul(maul: Maul, root: BasePart, pose: Pose)
	local shoulder = bodyFrame(root) * CFrame.new(0.95, 0.9, -0.2)
	local frame = shoulder * CFrame.Angles(0, math.rad(pose[2]), 0) * CFrame.Angles(math.rad(pose[1]), 0, 0)
	maul.Haft.CFrame = frame * CFrame.new(0, 1.6, 0)
	local head = frame * CFrame.new(0, 3.3, 0)
	maul.Head.CFrame = head
	maul.Bands[1].CFrame = head * CFrame.new(0, 0, 0.5)
	maul.Bands[2].CFrame = head * CFrame.new(0, 0, -0.5)
end

local function dropMaul(maul: Maul)
	maul.Trail.Enabled = false
	local at = maul.Head.Position
	ToonFx.Puffs(at, SAND, 3, 1, 0.7, 0.35)
	for _, p in { maul.Haft, maul.Head, maul.Bands[1], maul.Bands[2] } do
		shrinkOut(p, 0.22)
	end
end

local function removeMaul(model: any)
	local maul = mauls[model]
	if maul then
		mauls[model] = nil
		dropMaul(maul)
	end
end

-- Plays `fn(t)` (t in seconds) on his maul for `seconds`, then it eases back to rest and crumbles.
local function animate(model: any, fn: (t: number) -> Pose, seconds: number)
	if not isModel(model) or not rootOf(model) then
		return
	end
	local maul = mauls[model]
	if not maul then
		maul = newMaul(model)
		mauls[model] = maul
	end
	maul.Fn = fn
	maul.Start = os.clock()
	maul.Len = seconds
	maul.Last = fn(0)
end

local function easeTo(model: any, pose: Pose, seconds: number, hold: number)
	local maul = isModel(model) and mauls[model]
	local from: Pose = if maul then maul.Last else REST
	animate(model, function(t: number): Pose
		return lerpPose(from, pose, math.clamp(t / math.max(seconds, 0.03), 0, 1))
	end, seconds + hold)
end

local function stepMauls()
	local t0 = os.clock()
	for model, maul in mauls do
		local root = rootOf(model)
		if not root or not maul.Head.Parent then
			removeMaul(model)
			continue
		end
		local t = t0 - maul.Start
		if t < maul.Len then
			maul.Last = maul.Fn(t)
			placeMaul(maul, root, maul.Last)
		else
			local u = math.clamp((t - maul.Len) / 0.3, 0, 1)
			placeMaul(maul, root, lerpPose(maul.Last, REST, u * u * (3 - 2 * u)))
			if u >= 1 then
				removeMaul(model)
			end
		end
	end
end

-- ----------------------------------------------------------------------- LMB Scarab Maul

local function castStarted(data)
	local caster = data.Caster
	local duration = data.Duration or 0.3
	local id = data.AbilityId
	if id == "ScarabMaul" then
		local step = math.clamp(data.ComboStep or 1, 1, 2)
		easeTo(caster, if step == 1 then WIND1 else SLAM2_START, duration, 0.1)
	elseif id == "Sandwall" or id == "Sinkhole" then
		easeTo(caster, RAISE, duration, 0.1)
	end
end

local function hitBurst(target: Model, dir: Vector3, big: boolean)
	local root = rootOf(target)
	if not root then
		return
	end
	local at = root.Position + UP * 0.4 - dir * 0.5
	ToonFx.Core(at, IVORY, if big then 2.4 else 1.7, 0.18)
	ToonFx.Sparks(at, SAND, if big then 9 else 6, if big then 4.5 else 3.2, 0.3, dir, 45)
	ToonFx.Puffs(at, DUST, if big then 4 else 2, 1.2, 1, 0.4)
	if big then
		GlowFx.Impact(at, SAND, 0.9, DUST)
	end
	flash(target, IVORY)
end

local function coneStrike(data): boolean
	if data.AbilityId ~= "ScarabMaul" then
		return false
	end
	local caster = data.Caster
	local step = math.clamp(data.ComboStep or 1, 1, 2)
	local dir = flat(data.Direction)
	local root = rootOf(caster)
	local origin: Vector3 = if typeof(data.Origin) == "Vector3" then data.Origin elseif root then root.Position else Vector3.zero
	local range = data.Range or 7.5
	local angle = data.Angle or 90
	local sweepTime = 0.13
	if step == 1 then
		animate(caster, function(t: number): Pose
			return sweep1(math.clamp(t / sweepTime, 0, 1.12))
		end, sweepTime + 0.25)
		ToonFx.Slash(ground(origin, 1.3), dir, range, angle, SAND, 0.26)
		GlowFx.Slash(ground(origin, 1.3), dir, range, angle, BRONZE, DUST)
		ToonFx.Puffs(ground(origin + dir * range * 0.6, 0.5), DUST, 3, 1.6, 1.1, 0.45)
	else
		animate(caster, function(t: number): Pose
			return sweep2(math.clamp(t / sweepTime, 0, 1))
		end, sweepTime + 0.25)
		-- the slam: the maul cracks the floor ahead
		local bite = ground(origin + dir * 3.3)
		ToonFx.Slash(ground(origin, 1.3), dir, range, angle * 0.6, BRONZE, 0.22)
		task.delay(sweepTime * 0.7, function()
			GlowFx.Impact(ground(bite, 0.6), BRONZE, 1, DUST)
			ToonFx.Starburst(ground(bite, 0.08), SAND, 2.6, 0.32, 9)
			ToonFx.Shockwave(ground(bite, 0.1), SAND, 5, 0.4, 0.6)
			ToonFx.Rocks(ground(bite, 0.4), SANDSTONE, 6, 2.8, 0.65, floorY())
			ToonFx.Puffs(ground(bite, 0.5), DUST, 5, 2, 1.4, 0.55)
			local crack = disk(ground(bite, 0.04), 1.3, PIT_DEEP, 0.25, Enum.Material.SmoothPlastic)
			task.delay(0.45, fadeOut, crack, 0.5)
		end)
		shake(ground(origin) + dir * 3, 0.25, 0.2)
	end
	for _, target in data.Hits or {} do
		local targetRoot = rootOf(target)
		if targetRoot then
			hitBurst(target, flat(targetRoot.Position - origin), step == 2)
		end
	end
	return true
end

-- ----------------------------------------------------------------------- Sand Armour (passive)
-- Visible stacks. Every quarter of a passive layer (Passive.Amount / 4 shield) is one plate: curved-looking
-- sandstone (bronze-gold rim on its top edge, a lapis glyph on its face) leaning in against the body and orbiting
-- it. Layer 1 is an inner ring of 4 plates at mid-torso; layer 2 an outer, counter-turning ring of 4 bigger plates
-- at the shoulders plus a faint golden sun-disc (wash, ring, rays) on the ground.
--   gain: each new plate spirals up out of the floor on a sand ribbon (its Trail) with grains puffing off the
--         ground, growing as it climbs; when the last one lands the set CLICKS in (plates kick inward and back,
--         a glint sweeps gold across the glyphs, a few gold sparks)
--   hit:  a hit the armour absorbs jolts the plates with a dull stone clack; each plate it costs cracks off as
--         chips that spray out and fall to the floor, with sand grains and dust
--   break: the last plate goes in a sand burst (grains, dust, a sand ring on the floor) and the set is removed
-- What is drawn follows the server: min(Shield attribute, SandArmour level x Amount), read every frame (so the
-- regen that does not change the level is seen too); Damage events (Absorbed) give the clack and the hit side.
-- Cheap: one pool of 8 plates (3 parts) + the halo per armoured body, made when it first gains a plate; one loop
-- (stepArmours, from the render step) places every set with BulkMoveTo; nothing is made per frame.

local PASSIVE = ((ChampionDefinitions :: any).Khepri and (ChampionDefinitions :: any).Khepri.Passive) or { Amount = 20, Max = 40 }
local PER_PLATE = PASSIVE.Amount / 4
local MAX_PLATES = 8
local RISE = 0.5 -- a new plate's climb from the floor
local STAGGER = 0.08 -- between plates called up together
local GOLD = Color3.fromRGB(240, 186, 82)
local LAPIS = Color3.fromRGB(34, 74, 178)
local SHELL_BRONZE = Color3.fromRGB(184, 116, 54)
local GRAIN_TEXTURE = "rbxassetid://110902944443310" -- GlowFx's spark sprite (white; tinted)
local SMOKE_TEXTURE = "rbxassetid://85978123583046" -- GlowFx's smoke, a 4x4 flipbook

-- The floor under a body (the open world's ground is not the arena's FloorY): the root rides HipHeight + half its
-- height above the feet.
local function feetY(model: Model, root: BasePart): number
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		return root.Position.Y - (humanoid.HipHeight + root.Size.Y / 2)
	end
	return root.Position.Y - root.Size.Y / 2 - 2
end

-- The root's height over the feet (3 for a default R15 body): what the riders here scale with.
local function hipOf(model: Model, root: BasePart): number
	return math.clamp(root.Position.Y - feetY(model, root), 1.5, 6)
end

local function sequence(...: number): NumberSequence
	local points = {}
	local values = { ... }
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

-- An invisible box the sand emitters below sit on (they emit from its volume, toward its top by default).
local function holderPart(size: Vector3): Part
	return part({ Name = "KhepriEmitter", Transparency = 1, Size = size })
end

-- Sand grains (the spark sprite, tinted, barely glowing: sand, not light).
local function grains(parent: BasePart, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = GRAIN_TEXTURE
	e.LightEmission = 0.1
	e.LightInfluence = 0.5
	e.Rate = 0
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-180, 180)
	e.Color = ColorSequence.new(SAND, DUST)
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

-- Dust clouds (the smoke flipbook, unlit-additive off: it should read as dust from above).
local function dust(parent: BasePart, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = SMOKE_TEXTURE
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4
	e.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	e.LightEmission = 0
	e.LightInfluence = 0.8
	e.Rate = 0
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-30, 30)
	e.Color = ColorSequence.new(DUST)
	e.Lifetime = NumberRange.new(0.6, 0.9)
	e.Speed = NumberRange.new(1, 3)
	e.SpreadAngle = Vector2.new(60, 60)
	e.Size = sequence(0, 1.2, 1, 2.6)
	e.Transparency = sequence(0, 0.45, 1, 1)
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

-- A sand ribbon behind a moving part (off until enabled).
local function ribbon(p: BasePart, width: number, life: number): Trail
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, width / 2, 0)
	a0.Parent = p
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -width / 2, 0)
	a1.Parent = p
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(SAND, DUST)
	trail.Transparency = sequence(0, 0.15, 1, 1)
	trail.WidthScale = sequence(0, 1, 1, 0.3)
	trail.Lifetime = life
	trail.LightEmission = 0.1
	trail.FaceCamera = true
	trail.Enabled = false
	trail.Parent = p
	return trail
end

-- Sandstone chips knocked off: thrown out along `dir` and up, they land on the floor and shrink away.
local function chips(at: Vector3, dir: Vector3, count: number, floor: number, scale: number)
	for _ = 1, count do
		local out = flat(dir + Vector3.new(rng:NextNumber(-0.8, 0.8), 0, rng:NextNumber(-0.8, 0.8)))
		local size = rng:NextNumber(0.22, 0.42) * scale
		local spin = CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), rng:NextNumber(0, 6))
		local chip = part({
			Name = "KhepriChip",
			Material = Enum.Material.Sandstone,
			Color = SANDSTONE:Lerp(SANDSTONE_DARK, rng:NextNumber(0, 0.7)),
			Size = Vector3.new(size, size * 0.5, size * 1.3),
			CFrame = CFrame.new(at) * spin,
		})
		local landing = Vector3.new(at.X, floor + size * 0.25, at.Z) + out * rng:NextNumber(1.2, 2.6) * scale
		local peak = (at + landing) / 2 + UP * rng:NextNumber(0.6, 1.4)
		local up, down = 0.14, 0.2
		tween(chip, up, { CFrame = CFrame.new(peak) * spin * CFrame.Angles(2, 1, 0) })
		task.delay(up, function()
			if chip.Parent then
				tween(chip, down, { CFrame = CFrame.new(landing) * spin * CFrame.Angles(4, 2, 0) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			end
		end)
		task.delay(up + down + 0.25, shrinkOut, chip, 0.3)
	end
end

-- The dull stone "clack": a quick pale pop, not a glow.
local function clack(at: Vector3, size: number)
	local p = part({
		Name = "KhepriClack",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.SmoothPlastic,
		Color = IVORY,
		Transparency = 0.3,
		Size = Vector3.one * size * 0.5,
		Position = at,
	})
	tween(p, 0.14, { Size = Vector3.one * size, Transparency = 1 })
	Debris:AddItem(p, 0.15)
end

-- Rings in units of the hip height (radius, height over the feet), lean in degrees (top tipped in), plate size at
-- hip 3, turn speed in rad/s, and the angle offset of its 4 plates.
local RINGS = {
	{ Radius = 0.58, Height = 1.15, Lean = 32, Size = Vector3.new(1.05, 1.15, 0.2), Speed = 0.55, Offset = 0 },
	{ Radius = 0.8, Height = 1.42, Lean = 42, Size = Vector3.new(1.3, 1.3, 0.22), Speed = -0.4, Offset = math.pi / 4 },
}
local HALO_RAYS = 8
local HALO_SEGMENTS = 12

type Plate = {
	Body: BasePart,
	Rim: BasePart,
	Glyph: BasePart,
	Trail: Trail,
	Ring: number,
	Slot: number,
	Shown: boolean,
	Born: number,
	Scale: number, -- the size factor last written (-1: write it)
	Alpha: number, -- the body transparency last written
	TrailOn: boolean,
	Gold: boolean, -- glyph lit
}

type Armour = {
	Model: Model,
	Root: BasePart,
	Hip: number,
	Scale: number,
	Level: number,
	SeenLevel: any, -- the SandArmour attribute last read (a change overrides Level)
	Count: number, -- plates shown
	Plates: { Plate },
	Halo: { BasePart },
	HaloFrames: { CFrame },
	HaloBase: { number },
	HaloAlpha: number,
	HaloSet: number, -- the alpha last written
	Feet: BasePart,
	Torso: BasePart,
	Rise: ParticleEmitter,
	Dust: ParticleEmitter,
	Burst: ParticleEmitter,
	Trickle: ParticleEmitter,
	Spin1: number,
	Spin2: number,
	SpinHalo: number,
	SnapAt: number?,
	Kick: number,
	Jolt: number,
	Glint: number,
	HitDir: Vector3?,
	LastClack: number,
}
local armours: { [Model]: Armour } = {}
local bulkParts: { BasePart } = {}
local bulkFrames: { CFrame } = {}
local armourWarned = false

local function newArmour(model: Model, root: BasePart): Armour
	local hip = hipOf(model, root)
	local scale = hip / 3
	local plates = {}
	for ring = 1, 2 do
		local size = RINGS[ring].Size * scale
		for slot = 1, 4 do
			local body = part({
				Name = "KhepriPlate",
				Material = Enum.Material.Sandstone,
				Color = if ring == 1 then SANDSTONE else SANDSTONE:Lerp(SANDSTONE_DARK, 0.25),
				Size = size,
				Transparency = 1,
			})
			local rim = part({
				Name = "KhepriPlateRim",
				Material = Enum.Material.Metal,
				Color = GOLD,
				Size = Vector3.new(size.X * 1.04, 0.14 * scale, size.Z * 1.6),
				Transparency = 1,
			})
			local glyph = part({
				Name = "KhepriPlateGlyph",
				Color = LAPIS,
				Size = Vector3.new(0.34, 0.34, 0.06) * scale,
				Transparency = 1,
			})
			table.insert(plates, {
				Body = body,
				Rim = rim,
				Glyph = glyph,
				Trail = ribbon(body, 0.45 * scale, 0.3),
				Ring = ring,
				Slot = slot,
				Shown = false,
				Born = 0,
				Scale = -1,
				Alpha = 1,
				TrailOn = false,
				Gold = false,
			})
		end
	end
	-- the sun-disc: a wash, a ring and rays (local frames about the centre, made once)
	local radius = 0.95 * hip
	local halo, frames, base = {}, {}, {}
	local wash = part({
		Name = "KhepriSunDisc",
		Shape = Enum.PartType.Cylinder,
		Color = GOLD,
		Transparency = 1,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
	})
	table.insert(halo, wash)
	table.insert(frames, CFrame.Angles(0, 0, math.rad(90)))
	table.insert(base, 0.9)
	local length = 2 * math.pi * radius / HALO_SEGMENTS * 1.08
	for i = 1, HALO_SEGMENTS do
		table.insert(halo, part({ Name = "KhepriSunRing", Color = GOLD, Transparency = 1, Size = Vector3.new(length, 0.06, 0.2 * scale) }))
		table.insert(frames, CFrame.Angles(0, i / HALO_SEGMENTS * math.pi * 2, 0) * CFrame.new(0, 0.01, -radius))
		table.insert(base, 0.5)
	end
	for i = 1, HALO_RAYS do
		table.insert(halo, part({ Name = "KhepriSunRay", Color = GOLD, Transparency = 1, Size = Vector3.new(0.14 * scale, 0.06, 0.6 * scale) }))
		table.insert(frames, CFrame.Angles(0, (i + 0.5) / HALO_RAYS * math.pi * 2, 0) * CFrame.new(0, 0.01, -(radius + 0.55 * scale)))
		table.insert(base, 0.55)
	end
	local floor = Vector3.new(root.Position.X, root.Position.Y - hip, root.Position.Z)
	local feet = holderPart(Vector3.new(2.4, 0.2, 2.4) * scale)
	feet.CFrame = CFrame.new(floor + UP * 0.2)
	local torso = holderPart(Vector3.new(1.8, 0.2, 1.8) * scale)
	torso.CFrame = CFrame.new(floor + UP * hip * 1.2)
	local entry: Armour = {
		Model = model,
		Root = root,
		Hip = hip,
		Scale = scale,
		Level = 0,
		SeenLevel = model:GetAttribute("SandArmour"),
		Count = 0,
		Plates = plates,
		Halo = halo,
		HaloFrames = frames,
		HaloBase = base,
		HaloAlpha = 0,
		HaloSet = 0,
		Feet = feet,
		Torso = torso,
		-- grains blasting up off the floor as plates are called up
		Rise = grains(feet, {
			Lifetime = NumberRange.new(0.5, 0.8),
			Speed = NumberRange.new(6, 10),
			SpreadAngle = Vector2.new(25, 25),
			Acceleration = Vector3.new(0, -14, 0),
			Drag = 1.5,
			Size = sequence(0, 0.3 * scale, 1, 0.06),
		}),
		Dust = dust(feet, {}),
		-- grains sprayed off a cracked plate / the final burst
		Burst = grains(torso, {
			Lifetime = NumberRange.new(0.45, 0.75),
			Speed = NumberRange.new(6, 11),
			SpreadAngle = Vector2.new(80, 80),
			Acceleration = Vector3.new(0, -30, 0),
			Size = sequence(0, 0.32 * scale, 1, 0.08),
		}),
		-- a little sand always sloughing off the plates
		Trickle = grains(torso, {
			EmissionDirection = Enum.NormalId.Bottom,
			Lifetime = NumberRange.new(0.5, 0.7),
			Speed = NumberRange.new(0.5, 1),
			Acceleration = Vector3.new(0, -10, 0),
			Size = sequence(0, 0.18 * scale, 1, 0.04),
			Transparency = sequence(0, 0.2, 1, 1),
		}),
		Spin1 = rng:NextNumber(0, math.pi * 2),
		Spin2 = rng:NextNumber(0, math.pi * 2),
		SpinHalo = 0,
		SnapAt = nil,
		Kick = 0,
		Jolt = 0,
		Glint = os.clock(),
		HitDir = nil,
		LastClack = 0,
	}
	return entry
end

local function setPlateAlpha(plate: Plate, alpha: number)
	if plate.Alpha == alpha then
		return
	end
	plate.Alpha = alpha
	plate.Body.Transparency = alpha
	local trim = if alpha >= 1 then 1 else math.clamp(alpha * 1.6, 0, 1)
	plate.Rim.Transparency = trim
	plate.Glyph.Transparency = if alpha >= 1 then 1 else math.clamp(0.15 + trim, 0, 1)
end

local function setTrail(plate: Plate, on: boolean)
	if plate.TrailOn ~= on then
		plate.TrailOn = on
		plate.Trail.Enabled = on
	end
end

-- A plate cracks off: hidden back into the pool, chips spray out (away from the body, toward the hit side).
local function shatter(entry: Armour, plate: Plate, now: number)
	plate.Shown = false
	setTrail(plate, false)
	local at = plate.Body.Position
	setPlateAlpha(plate, 1)
	local out = flat(at - entry.Root.Position)
	if entry.HitDir then
		out = flat(out - entry.HitDir * 0.6)
	end
	local floor = feetY(entry.Model, entry.Root)
	chips(at, out, 3, floor, entry.Scale)
	clack(at, 1.5 * entry.Scale)
	ToonFx.Puffs(at, DUST, 2, 0.9, 0.7 * entry.Scale, 0.35)
	entry.Burst:Emit(8)
	entry.Jolt = now
end

local function setCount(entry: Armour, want: number, now: number)
	local shown = entry.Count
	if want == shown then
		return
	end
	if want > shown then
		for i = shown + 1, want do
			local plate = entry.Plates[i]
			plate.Shown = true
			plate.Born = now + (i - shown - 1) * STAGGER
			plate.Scale = -1
		end
		entry.SnapAt = now + (want - shown - 1) * STAGGER + RISE
		entry.Rise:Emit(8 + 4 * (want - shown))
		entry.Dust:Emit(3)
	else
		for i = shown, want + 1, -1 do
			shatter(entry, entry.Plates[i], now)
		end
	end
	entry.Count = want
	entry.Trickle.Rate = want * 0.8
end

-- Removes a body's armour: `burst` breaks what is left in a sand burst, else it just goes (death, cleanup).
local function dropArmour(model: any, burst: boolean)
	local entry = armours[model]
	if not entry then
		return
	end
	armours[model] = nil
	local root = entry.Root
	local now = os.clock()
	-- (the Shield attribute can reach 0 a frame before the level does: plates just cracked off still count)
	if burst and (entry.Count > 0 or now - entry.Jolt < 0.4) and root.Parent then
		for i = entry.Count, 1, -1 do
			shatter(entry, entry.Plates[i], now)
		end
		local floor = feetY(entry.Model, root)
		local feet = Vector3.new(root.Position.X, floor, root.Position.Z)
		entry.Burst:Emit(30)
		entry.Dust:Emit(10)
		ToonFx.Shockwave(feet + UP * 0.1, SAND, 5.5 * entry.Scale, 0.32, 0.35)
		ToonFx.Puffs(root.Position, DUST, 5, 2.2, 1.1 * entry.Scale, 0.5)
		flash(model, SAND)
	end
	for _, plate in entry.Plates do
		plate.Body:Destroy() -- its rim trail goes with it
		plate.Rim:Destroy()
		plate.Glyph:Destroy()
	end
	for _, p in entry.Halo do
		p:Destroy()
	end
	-- the emitters finish what they were emitting
	for _, holder in { entry.Feet, entry.Torso } do
		for _, e in holder:GetChildren() do
			if e:IsA("ParticleEmitter") then
				e.Enabled = false
			end
		end
		Debris:AddItem(holder, 1)
	end
end

local function ensureArmour(model: any): Armour?
	local entry = armours[model]
	if entry then
		return entry
	end
	local root = rootOf(model)
	if not root or not isModel(model) then
		return nil
	end
	entry = newArmour(model, root)
	armours[model] = entry
	return entry
end

local function sandArmour(data)
	local model = data.Caster
	if not isModel(model) then
		return
	end
	local level = data.Level or 0
	if level <= 0 then
		dropArmour(model, (data.Prev or 0) > 0)
		return
	end
	local entry = ensureArmour(model)
	if entry then
		entry.Level = level
	end
end

-- A hit the armour soaked: the side it came from (for the chips) and a clack + jolt even when no plate is lost.
local function armourHit(data)
	local target = data.Target
	if not isModel(target) or (data.Absorbed or 0) <= 0 then
		return
	end
	local entry = armours[target]
	if not entry and (target:GetAttribute("SandArmour") or 0) > 0 then
		entry = ensureArmour(target)
		if entry then
			entry.Level = target:GetAttribute("SandArmour")
		end
	end
	if not entry or entry.Count <= 0 then
		return
	end
	local root = entry.Root
	local source = rootOf(data.Source)
	entry.HitDir = if source then flat(root.Position - source.Position) else nil
	local now = os.clock()
	if now - entry.LastClack < 0.08 then
		return
	end
	entry.LastClack = now
	entry.Jolt = now
	-- the plate facing the attacker takes it
	local toward = if entry.HitDir then -entry.HitDir else facingOf(root)
	local best, bestDot = nil, -2
	for i = 1, entry.Count do
		local plate = entry.Plates[i]
		local d = flat(plate.Body.Position - root.Position):Dot(toward)
		if d > bestDot then
			best, bestDot = plate, d
		end
	end
	if best then
		local at = best.Body.Position
		clack(at, 1.1 * entry.Scale)
		chips(at, flat(at - root.Position), 2, feetY(entry.Model, root), entry.Scale * 0.8)
	end
end

local function stepArmours(dt: number)
	local now = os.clock()
	table.clear(bulkParts)
	table.clear(bulkFrames)
	for model, entry in armours do
		local root = entry.Root
		if not root.Parent or not model.Parent then
			dropArmour(model, false)
			continue
		end
		-- the server's level (its attribute, when it changes; the SandArmour event may land first)
		local seen = model:GetAttribute("SandArmour")
		if seen ~= entry.SeenLevel then
			entry.SeenLevel = seen
			entry.Level = if type(seen) == "number" then seen else 0
		end
		if entry.Level <= 0 then
			dropArmour(model, true)
			continue
		end
		local cap = entry.Level * PASSIVE.Amount
		local shield = model:GetAttribute("Shield")
		local left = math.min(if type(shield) == "number" then shield else cap, cap)
		setCount(entry, math.clamp(math.ceil(left / PER_PLATE - 0.001), 0, MAX_PLATES), now)
		-- the click into place once the last called-up plate has landed
		if entry.SnapAt and now >= entry.SnapAt then
			entry.SnapAt = nil
			entry.Kick = now
			entry.Glint = now
			ToonFx.Sparks(root.Position + UP * 0.4 * entry.Hip, GOLD, 5, 1.8 * entry.Scale, 0.22)
		end
		-- an idle glint sweep every few seconds
		if now - entry.Glint > 3.5 then
			entry.Glint = now
		end
		entry.Spin1 += dt * RINGS[1].Speed
		entry.Spin2 += dt * RINGS[2].Speed
		entry.SpinHalo += dt * 0.25
		local hip, scale = entry.Hip, entry.Scale
		local floor = feetY(model, root)
		local centre = Vector3.new(root.Position.X, floor, root.Position.Z)
		local kickT = (now - entry.Kick) / 0.18
		local kick = if kickT < 1 then math.sin(kickT * math.pi) else 0
		local joltT = (now - entry.Jolt) / 0.22
		local jolt = if joltT < 1 then math.sin(joltT * math.pi * 3) * (1 - joltT) else 0
		local order = 0
		for _, plate in entry.Plates do
			if not plate.Shown then
				continue
			end
			order += 1
			local ring = RINGS[plate.Ring]
			local age = now - plate.Born
			if age < 0 then
				setPlateAlpha(plate, 1)
				continue
			end
			local u = math.clamp(age / RISE, 0, 1)
			local e = 1 - (1 - u) ^ 2
			local spin = if plate.Ring == 1 then entry.Spin1 else entry.Spin2
			local angle = spin + ring.Offset + (plate.Slot - 1) * math.pi / 2 + (1 - e) * 2.6
			local radius = ring.Radius * hip * (1 + 0.7 * (1 - e)) * (1 - 0.14 * kick) + 0.12 * jolt * scale
			local height = 0.2 + (ring.Height * hip - 0.2) * e + 0.07 * math.sin(now * 2.2 + order)
			local grow = (0.25 + 0.75 * e) * (1 + 0.08 * kick)
			if math.abs(grow - plate.Scale) > 0.004 then
				plate.Scale = grow
				local size = ring.Size * scale * grow
				plate.Body.Size = size
				plate.Rim.Size = Vector3.new(size.X * 1.04, 0.14 * scale, size.Z * 1.6)
			end
			local frame = CFrame.new(centre + UP * height)
				* CFrame.Angles(0, angle, 0)
				* CFrame.new(0, 0, -radius)
				* CFrame.Angles(math.rad(ring.Lean), 0, 0)
			if u < 1 and not plate.TrailOn then
				plate.Body.CFrame = frame -- before its ribbon starts (else it streaks from where it last was)
			end
			setTrail(plate, u < 1)
			setPlateAlpha(plate, math.floor((1 - e) * 0.6 * 20 + 0.5) / 20)
			local size = plate.Body.Size
			table.insert(bulkParts, plate.Body)
			table.insert(bulkFrames, frame)
			table.insert(bulkParts, plate.Rim)
			table.insert(bulkFrames, frame * CFrame.new(0, size.Y / 2, 0))
			table.insert(bulkParts, plate.Glyph)
			table.insert(bulkFrames, frame * CFrame.new(0, -0.05 * scale, -size.Z / 2 - 0.02) * CFrame.Angles(0, 0, math.rad(45)))
			-- the glint: a gold sweep round the glyphs in order
			local g = now - entry.Glint - order * 0.05
			local gold = u >= 1 and g >= 0 and g < 0.18
			if gold ~= plate.Gold then
				plate.Gold = gold
				plate.Glyph.Color = if gold then GOLD else LAPIS
				plate.Rim.Color = if gold then IVORY else GOLD
			end
		end
		-- the sun-disc with the second layer
		local target = if entry.Count > 4 then 1 else 0
		entry.HaloAlpha += (target - entry.HaloAlpha) * math.min(dt * 5, 1)
		local alpha = if entry.HaloAlpha < 0.01 then 0 else entry.HaloAlpha
		if math.abs(alpha - entry.HaloSet) > 0.01 or (alpha == 0 and entry.HaloSet ~= 0) then
			entry.HaloSet = alpha
			for i, p in entry.Halo do
				p.Transparency = 1 - (1 - entry.HaloBase[i]) * alpha
			end
		end
		if alpha > 0 then
			local disc = CFrame.new(centre + UP * 0.06) * CFrame.Angles(0, entry.SpinHalo, 0)
			for i, p in entry.Halo do
				table.insert(bulkParts, p)
				table.insert(bulkFrames, disc * entry.HaloFrames[i])
			end
		end
		table.insert(bulkParts, entry.Feet)
		table.insert(bulkFrames, CFrame.new(centre + UP * 0.2))
		table.insert(bulkParts, entry.Torso)
		table.insert(bulkFrames, CFrame.new(centre + UP * hip * 1.2))
	end
	if #bulkParts > 0 then
		workspace:BulkMoveTo(bulkParts, bulkFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- ----------------------------------------------------------------------- RMB Sandwall

type WallArc = { Centre: Vector3, Radius: number, From: number, To: number }
type WallFx = { Arc: WallArc, Pieces: { { Parts: { BasePart }, Drop: number } }, Up: boolean }
local walls: { [any]: WallFx } = {}

local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

-- KhepriService.OnArc (the server module is out of the client's reach).
local function onArc(arc: WallArc, p: Vector3, band: number): boolean
	local offset = Vector3.new(p.X - arc.Centre.X, 0, p.Z - arc.Centre.Z)
	local d = offset.Magnitude
	if math.abs(d - arc.Radius) > band then
		return false
	end
	local a = math.atan2(offset.Z, offset.X)
	local rel = wrapAngle(a - (arc.From + arc.To) * 0.5)
	return math.abs(rel) <= (arc.To - arc.From) * 0.5 + band / math.max(arc.Radius, 0.1)
end

local function lowerWall(id: any)
	local wall = walls[id]
	walls[id] = nil
	if not wall or not wall.Up then
		return
	end
	wall.Up = false
	for i, piece in wall.Pieces do
		task.delay((i % 3) * 0.04, function()
			for _, p in piece.Parts do
				if p.Parent then
					tween(p, 0.4, { CFrame = p.CFrame - UP * piece.Drop, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
					Debris:AddItem(p, 0.42)
				end
			end
			local base = piece.Parts[1]
			if base.Parent then
				ToonFx.Puffs(ground(base.Position, 0.5), DUST, 2, 1.2, 1.2, 0.5)
				ToonFx.Rocks(ground(base.Position, 0.8), SANDSTONE, 1, 1.2, 0.5, floorY())
			end
		end)
	end
end

local function sandwall(data)
	local caster = data.Caster
	local at = ground(typeof(data.Position) == "Vector3" and data.Position or Vector3.zero)
	local aim = flat(data.Direction)
	local centre: Vector3 = typeof(data.Centre) == "Vector3" and data.Centre or at
	local arc: WallArc = { Centre = centre, Radius = data.Radius or 6, From = data.From or 0, To = data.To or 0 }
	local height = data.Height or 4.5
	local thickness = data.Thickness or 1.2
	local duration = data.Duration or 3
	-- drawn in twice the server's segments, so the curve reads smooth
	local count = math.max((data.Segments or 6) * 2, 2)
	local span = arc.To - arc.From
	local chord = 2 * arc.Radius * math.sin(span / count / 2) + thickness * 0.4
	local wall: WallFx = { Arc = arc, Pieces = {}, Up = true }
	if walls[data.Id] then
		lowerWall(data.Id)
	end
	walls[data.Id] = wall
	-- the wave runs out from him to the point, then the stone bursts up from the middle outward
	local root = rootOf(caster)
	local runFrom = if root then ground(root.Position + aim * 3) else at
	local runTime = 0.12
	if root then
		GlowFx.Streak(ground(runFrom, 0.6), ground(at, 0.6), SAND, DUST)
		for i = 1, 4 do
			task.delay(runTime * i / 4, function()
				ToonFx.Puffs(ground(runFrom:Lerp(at, i / 4), 0.4), DUST, 2, 1, 1, 0.4)
			end)
		end
		animate(caster, function(t: number): Pose
			return lerpPose(RAISE, SLAM, math.clamp(t / 0.08, 0, 1))
		end, 0.4)
	end
	for i = 1, count do
		local angle = arc.From + (i - 0.5) / count * span
		local position = Vector3.new(centre.X + math.cos(angle) * arc.Radius, floorY() + height / 2, centre.Z + math.sin(angle) * arc.Radius)
		local frame = CFrame.lookAt(position, Vector3.new(centre.X, position.Y, centre.Z))
			* CFrame.Angles(math.rad(rng:NextNumber(-3, 3)), 0, math.rad(rng:NextNumber(-2, 2)))
		local h = height * rng:NextNumber(0.92, 1.06)
		local stone = part({
			Name = "KhepriWall",
			Material = Enum.Material.Sandstone,
			Color = if i % 2 == 0 then SANDSTONE else SANDSTONE:Lerp(SANDSTONE_DARK, 0.3),
			Size = Vector3.new(chord, h, thickness),
		})
		local cap = part({
			Name = "KhepriWallCap",
			Material = Enum.Material.SmoothPlastic,
			Color = BRONZE,
			Size = Vector3.new(chord, 0.28, thickness + 0.16),
		})
		local inlay = part({ Name = "KhepriWallInlay", Color = TURQ, Size = Vector3.new(chord, 0.2, thickness + 0.06) })
		local finals = {
			[stone] = frame * CFrame.new(0, (h - height) / 2, 0),
			[cap] = frame * CFrame.new(0, h - height / 2 + 0.1, 0),
			[inlay] = frame * CFrame.new(0, h * 0.68 - height / 2, 0),
		}
		local drop = h + 0.4
		local parts = { stone, cap, inlay }
		for _, p in parts do
			p.CFrame = finals[p] - UP * drop
		end
		table.insert(wall.Pieces, { Parts = parts, Drop = drop })
		local rise = runTime + math.abs(i - (count + 1) / 2) * 0.025
		task.delay(rise, function()
			if not wall.Up then
				return
			end
			for _, p in parts do
				tween(p, 0.2, { CFrame = finals[p] }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			end
			ToonFx.Rocks(ground(position, 0.8), SANDSTONE, 2, 2, 0.55, floorY())
			ToonFx.Puffs(ground(position, 0.5), DUST, 2, 1.4, 1.3, 0.5)
		end)
	end
	task.delay(runTime, function()
		ToonFx.Shockwave(ground(at, 0.1), SAND, (data.Radius or 6) * 1.6, 0.4, 0.7)
		ToonFx.Starburst(ground(at, 0.08), SAND, 3, 0.3, 10)
		shake(at, 0.3, 0.25)
	end)
	-- sand trickling off the top while it stands
	local born = os.clock()
	local nextTrickle = born + 0.4
	everyFrame(function()
		if not wall.Up then
			return false
		end
		if os.clock() - born > duration + 2 then -- the lowered event was lost: bring it down anyway
			if walls[data.Id] == wall then
				lowerWall(data.Id)
			end
			return false
		end
		if os.clock() >= nextTrickle then
			nextTrickle = os.clock() + 0.25
			local piece = wall.Pieces[rng:NextInteger(1, #wall.Pieces)]
			local top = piece.Parts[2]
			if top.Parent then
				ToonFx.Puff(top.Position + UP * 0.1, SAND, 0.6, 0.6, -UP * (height * 0.8))
			end
		end
		return true
	end)
end

local function wallStruck(data): boolean
	if next(walls) == nil or data.Reason ~= "Wall" or typeof(data.Position) ~= "Vector3" then
		return false
	end
	local at: Vector3 = data.Position
	for _, wall in walls do
		if onArc(wall.Arc, at, 1.8) then
			local offset = Vector3.new(at.X - wall.Arc.Centre.X, 0, at.Z - wall.Arc.Centre.Z)
			local out = flat(offset)
			local face = if offset.Magnitude > wall.Arc.Radius then out else -out
			ToonFx.Core(at, IVORY, 1.2, 0.15)
			ToonFx.Sparks(at, SAND, 6, 2.6, 0.3, face, 50)
			ToonFx.Puffs(at, DUST, 3, 1, 0.9, 0.4)
			return false -- the generic impact still pops
		end
	end
	return false
end

-- A sand geyser bursting up under whoever stood on the wall's line.
local function knockedUp(data)
	local target = data.Target
	local root = rootOf(target)
	if not root then
		return
	end
	local duration = data.Duration or 0.5
	local feet = ground(root.Position)
	local column = part({
		Name = "KhepriGeyser",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Sand,
		Color = SAND,
		Transparency = 0.15,
		Size = Vector3.new(0.3, 2.2, 2.2),
		CFrame = CFrame.new(feet + UP * 0.15) * CFrame.Angles(0, 0, math.rad(90)),
	})
	local top = 3.4
	tween(column, duration * 0.35, { Size = Vector3.new(top, 1.6, 1.6), CFrame = CFrame.new(feet + UP * top / 2) * CFrame.Angles(0, 0, math.rad(90)) }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	task.delay(duration * 0.5, function()
		if column.Parent then
			tween(column, duration * 0.5, { Size = Vector3.new(0.2, 0.4, 0.4), CFrame = CFrame.new(feet + UP * 0.1) * CFrame.Angles(0, 0, math.rad(90)), Transparency = 0.6 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		end
	end)
	Debris:AddItem(column, duration + 0.05)
	ToonFx.Starburst(ground(feet, 0.08), SAND, 2, 0.3, 8)
	ToonFx.Rocks(ground(feet, 0.5), SANDSTONE, 4, 1.8, 0.6, floorY())
	for i = 1, 4 do
		local a = i / 4 * math.pi * 2
		ToonFx.Puff(feet + Vector3.new(math.cos(a) * 0.6, 0.6, math.sin(a) * 0.6), SAND, 1.1, 0.55, UP * 3 + Vector3.new(math.cos(a), 0, math.sin(a)))
	end
	flash(target, IVORY)
end

-- ----------------------------------------------------------------------- Q Dune Shell
-- A scarab's carapace shuts over the caster (any body: sized from its hip height, planted with its facing at cast):
--   0.00 s  a sand vortex erupts: three sand ribbons corkscrew up round the body, grains blast up and fall, dust
--           rolls out, a sand ring runs across the floor; two bronze elytra (stretched-sphere wing cases with a
--           lapis stripe and a gold rim line) rise out of the floor on either side, lying open
--   0.28 s  they swing up and CLAMP shut over him, accelerating (a beetle's back, seen from above)
--   0.40 s  the thump: the gold seam along the top flares, a gold pop at the crown, a camera kick, a dust ring +
--           puffs at the base; the case turns semi-translucent (he stays visible inside); a scarab glyph (gold ring,
--           sun rays, four lapis scarabs walking the ring) fades in on the floor and turns; sand trickles off the
--           flanks; the seam pulses (and flares when a hit lands on him); allies in range get a sand ribbon arcing
--           out to them, then a golden grainy coat rides them till the end
--   end     (DuneShellEnded, else Duration + 0.5 s) the seam flashes and splits, the halves kick apart, then fold
--           back out and down into the floor, crumbling to chips and sand; the glyph fades; the coats blow away
-- Every part is made at the cast and placed by this one job (BulkMoveTo); all of it goes when he does.

type ShellFx = { Stop: () -> (), Allies: { () -> () }, Ping: () -> () }
type Half = { Side: number, Shell: BasePart, Centre: CFrame, Hinge: Vector3, Trims: { { Part: BasePart, Local: CFrame } } }
local shells: { [Model]: ShellFx } = {}
local pings: { [Model]: number } = {}

local CLAMP_AT = 0.28 -- the halves have risen; they swing shut
local SHUT_AT = 0.4 -- they meet
local OPEN_TIME = 0.45 -- the fold-back at the end
local SHELL_LAPSE = 0.5 -- the case's see-through once shut

local function shellEnded(model: any)
	local entry = shells[model]
	shells[model] = nil
	if not entry then
		return
	end
	entry.Stop()
	for _, stop in entry.Allies do
		stop()
	end
end

-- The sand ribbon from him to an ally: two ribbon heads arcing from body to body (both may move) over 0.32 s.
local function sandLink(from: BasePart, to: BasePart, height: number)
	local heads = {}
	for i = 1, 2 do
		local head = part({ Name = "KhepriLink", Transparency = 1, Size = Vector3.one * 0.2 })
		local trail = ribbon(head, if i == 1 then 0.5 else 0.3, 0.28)
		heads[i] = { Part = head, Trail = trail }
	end
	local born = os.clock()
	local started = false
	everyFrame(function()
		local u = (os.clock() - born) / 0.32
		if u >= 1 or not from.Parent or not to.Parent then
			for _, head in heads do
				head.Trail.Enabled = false
				Debris:AddItem(head.Part, 0.4)
			end
			return false
		end
		local a = from.Position + UP * height * 0.3
		local c = to.Position + UP * height * 0.3
		local b = (a + c) / 2 + UP * height
		local side = flat(c - a):Cross(UP)
		for i, head in heads do
			local w = if i == 1 then 0 else math.sin(u * math.pi * 3) * 0.6
			local p = a:Lerp(b, u):Lerp(b:Lerp(c, u), u) + side * w
			head.Part.CFrame = CFrame.new(p)
			if not started then
				head.Trail.Enabled = true
			end
		end
		started = true
		return true
	end)
end

-- The sand coat on an ally under his shell: golden grains shimmering up off them, a little dust, a sand glow.
local function allyCoat(ally: Model, endsAt: number): () -> ()
	local root = rootOf(ally)
	if not root then
		return function() end
	end
	local hip = hipOf(ally, root)
	local scale = hip / 3
	local holder = holderPart(Vector3.new(1.8 * scale, hip * 1.5, 1.8 * scale))
	local function place()
		holder.CFrame = CFrame.new(Vector3.new(root.Position.X, feetY(ally, root) + hip * 0.85, root.Position.Z))
	end
	place()
	local sparkle = grains(holder, {
		Rate = 26,
		LightEmission = 0.45,
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(0.4, 1.2),
		Size = sequence(0, 0.22 * scale, 0.6, 0.16 * scale, 1, 0),
		Color = ColorSequence.new(GOLD, SAND),
	})
	local haze = dust(holder, {
		Rate = 5,
		Color = ColorSequence.new(SAND),
		Speed = NumberRange.new(0.3, 0.8),
		Size = sequence(0, 1.2 * scale, 1, 2 * scale),
		Transparency = sequence(0, 0.75, 1, 1),
	})
	setGlow(ally, "KhepriCoat", SAND, 0.86, GOLD)
	sparkle:Emit(12)
	local stopped = false
	local function stop()
		if stopped then
			return
		end
		stopped = true
		sparkle.Enabled = false
		haze.Enabled = false
		if holder.Parent then
			-- blown away
			sparkle.Speed = NumberRange.new(4, 7)
			sparkle.SpreadAngle = Vector2.new(70, 70)
			sparkle:Emit(14)
		end
		Debris:AddItem(holder, 1)
		setGlow(ally, "KhepriCoat", nil)
	end
	everyFrame(function()
		if stopped then
			return false
		end
		if not root.Parent or os.clock() >= endsAt then
			stop()
			return false
		end
		place()
		return true
	end)
	return stop
end

-- Points over the top of the shut case where the two halves meet (body frame), found on the right half's
-- surface by bisection (its local x where the world x crosses 0).
local function seamPoints(closed: CFrame, a: number, b: number, c: number, count: number): { Vector3 }
	local points = {}
	for i = 0, count - 1 do
		local th = math.rad(-72 + 144 * i / (count - 1))
		local function at(x: number): Vector3
			local k = math.sqrt(math.max(1 - (x / a) ^ 2, 0))
			return closed * Vector3.new(x, b * k * math.cos(th), c * k * math.sin(th))
		end
		local lo, hi = -a * 0.98, 0
		for _ = 1, 14 do
			local mid = (lo + hi) / 2
			if at(mid).X > 0 then
				hi = mid
			else
				lo = mid
			end
		end
		local p = at((lo + hi) / 2)
		table.insert(points, Vector3.new(0, p.Y + 0.06, p.Z))
	end
	return points
end

local function duneShell(data)
	local caster = data.Caster
	shellEnded(caster)
	local root = rootOf(caster)
	if not root or not isModel(caster) then
		return
	end
	local duration = data.Duration or 3
	local born = os.clock()
	local endsAt = born + duration + 0.5 -- the ended event normally comes first
	local hip = hipOf(caster, root)
	local scale = hip / 3
	local H = hip * 1.75 -- the case's height
	local A, B, C = 0.38 * H, 0.62 * H, 0.55 * H -- each elytron's half extents (x across, y up, z along)
	local facing = facingOf(root)
	local function baseFrame(): CFrame
		local feet = Vector3.new(root.Position.X, feetY(caster, root), root.Position.Z)
		return CFrame.lookAt(feet, feet + facing)
	end
	local owned: { BasePart } = {}
	local function own<T>(p: T): T
		table.insert(owned, p :: any)
		return p
	end

	-- the two elytra: a stretched sphere each (a SpecialMesh scales to the part), plus a lapis stripe and a gold
	-- rim line laid on its surface along its length (local frames, made once)
	local halves: { Half } = {}
	for _, side in { 1, -1 } do
		local shell = own(part({
			Name = "KhepriElytron",
			Material = Enum.Material.Metal,
			Color = SHELL_BRONZE,
			Reflectance = 0.08,
			Transparency = 1,
			Size = Vector3.new(2 * A, 2 * B, 2 * C),
		}))
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = shell
		local trims = {}
		for _, spec in { { X = 0.3, Color = LAPIS, Material = Enum.Material.SmoothPlastic, Width = 0.24 }, { X = 0.74, Color = GOLD, Material = Enum.Material.Metal, Width = 0.16 } } do
			local x = side * spec.X * A
			local k = math.sqrt(1 - spec.X ^ 2)
			local points, normals = {}, {}
			for i = 0, 4 do
				local th = math.rad(-64 + 32 * i)
				local p = Vector3.new(x, B * k * math.cos(th), C * k * math.sin(th))
				local n = Vector3.new(p.X / (A * A), p.Y / (B * B), p.Z / (C * C)).Unit
				points[i + 1] = p + n * 0.05
				normals[i + 1] = n
			end
			for i = 1, 4 do
				local p0, p1 = points[i], points[i + 1]
				local trim = own(part({
					Name = "KhepriElytronTrim",
					Material = spec.Material,
					Color = spec.Color,
					Transparency = 1,
					Size = Vector3.new(spec.Width * scale, 0.07, (p1 - p0).Magnitude + 0.05),
				}))
				table.insert(trims, { Part = trim, Local = CFrame.lookAt((p0 + p1) / 2, p1, (normals[i] + normals[i + 1]).Unit) })
			end
		end
		table.insert(halves, {
			Side = side,
			Shell = shell,
			Centre = CFrame.new(side * 0.16 * H, 0.4 * H, 0.05 * H) * CFrame.Angles(0, 0, side * math.rad(8)),
			Hinge = Vector3.new(side * 0.54 * H, 0, 0),
			Trims = trims,
		})
	end
	local function halfFrame(base: CFrame, half: Half, phi: number, sink: number): CFrame
		return base
			* CFrame.new(half.Hinge - UP * sink)
			* CFrame.Angles(0, 0, -half.Side * phi)
			* CFrame.new(-half.Hinge)
			* half.Centre
	end

	-- the seam: a gold arc over the top where they meet
	local seam: { { Part: BasePart, Local: CFrame } } = {}
	local seamWidth = 0.26 * scale
	do
		local points = seamPoints(halves[1].Centre, A, B, C, 6)
		local middle = Vector3.new(0, 0.4 * H, 0.05 * H)
		for i = 1, #points - 1 do
			local p0, p1 = points[i], points[i + 1]
			local mid = (p0 + p1) / 2
			table.insert(seam, {
				Part = own(part({ Name = "KhepriSeam", Color = GOLD, Transparency = 1, Size = Vector3.new(seamWidth, 0.12, (p1 - p0).Magnitude + 0.08) })),
				Local = CFrame.lookAt(mid, p1, (mid - middle).Unit),
			})
		end
	end

	-- the scarab glyph on the floor: a ring, sun rays and four lapis scarabs walking it
	local glyph: { { Part: BasePart, Local: CFrame, Base: number } } = {}
	do
		local radius = 0.66 * H
		local count = 14
		local length = 2 * math.pi * radius / count * 1.08
		for i = 1, count do
			table.insert(glyph, {
				Part = own(part({ Name = "KhepriGlyphRing", Color = GOLD, Transparency = 1, Size = Vector3.new(length, 0.06, 0.2 * scale) })),
				Local = CFrame.Angles(0, i / count * math.pi * 2, 0) * CFrame.new(0, 0, -radius),
				Base = 0.5,
			})
		end
		for i = 1, 8 do
			table.insert(glyph, {
				Part = own(part({ Name = "KhepriGlyphRay", Color = GOLD, Transparency = 1, Size = Vector3.new(0.14 * scale, 0.06, 0.55 * scale) })),
				Local = CFrame.Angles(0, i / 8 * math.pi * 2, 0) * CFrame.new(0, 0, -(radius + 0.5 * scale)),
				Base = 0.55,
			})
		end
		for i = 1, 4 do
			local walk = CFrame.Angles(0, (i - 0.5) / 4 * math.pi * 2, 0)
				* CFrame.new(0, 0.01, -(radius + 0.6 * scale))
				* CFrame.Angles(0, math.rad(90), 0)
			for j, spec in { { Size = Vector3.new(0.55, 0.08, 0.8), Color = LAPIS, At = 0 }, { Size = Vector3.new(0.36, 0.08, 0.3), Color = GOLD, At = -0.5 } } do
				local bit = own(part({ Name = "KhepriGlyphScarab", Color = spec.Color, Transparency = 1, Size = spec.Size * scale }))
				local mesh = Instance.new("SpecialMesh")
				mesh.MeshType = Enum.MeshType.Sphere
				mesh.Parent = bit
				table.insert(glyph, { Part = bit, Local = walk * CFrame.new(0, 0, spec.At * scale), Base = if j == 1 then 0.25 else 0.35 })
			end
		end
	end

	-- sand: the vortex ribbons, the floor emitters and the trickle off the flanks
	local start = baseFrame()
	local feet0 = start.Position
	local swirls: { { Part: BasePart, Trail: Trail, Phase: number } } = {}
	for i = 1, 3 do
		local phase = i / 3 * math.pi * 2
		local head = own(part({
			Name = "KhepriSwirl",
			Transparency = 1,
			Size = Vector3.one * 0.2,
			-- where its corkscrew starts (its ribbon must not streak in from elsewhere)
			CFrame = start * CFrame.new(math.cos(phase) * 0.5 * H, 0, math.sin(phase) * 0.5 * H),
		}))
		table.insert(swirls, { Part = head, Trail = ribbon(head, 0.6 * scale, 0.25), Phase = phase })
	end
	-- (not owned: they outlive the case by a second so their last grains finish)
	local floorHolder = holderPart(Vector3.new(0.9 * H, 0.2, 0.9 * H))
	floorHolder.CFrame = CFrame.new(feet0 + UP * 0.2)
	local flankHolder = holderPart(Vector3.new(1.0 * H, 0.1, 0.9 * H))
	flankHolder.CFrame = CFrame.new(feet0 + UP * 0.75 * H)
	local vortex = grains(floorHolder, {
		Lifetime = NumberRange.new(0.6, 0.9),
		Speed = NumberRange.new(9, 15),
		SpreadAngle = Vector2.new(20, 20),
		Acceleration = Vector3.new(0, -22, 0),
		Size = sequence(0, 0.35 * scale, 1, 0.08),
	})
	local cloud = dust(floorHolder, { Size = sequence(0, 1.4 * scale, 1, 3 * scale) })
	local trickle = grains(flankHolder, {
		EmissionDirection = Enum.NormalId.Bottom,
		Lifetime = NumberRange.new(0.4, 0.6),
		Speed = NumberRange.new(0.5, 1.5),
		Acceleration = Vector3.new(0, -14, 0),
		Size = sequence(0, 0.2 * scale, 1, 0.05),
	})

	vortex:Emit(45)
	cloud:Emit(10)
	ToonFx.Shockwave(feet0 + UP * 0.1, SAND, 1.6 * H, 0.4, 0.45)
	shake(feet0, 0.12, 0.12)

	local stopped = false
	local opening: number? = nil
	local shut = false
	local crumbled = false
	local pingAt = -1
	local function stop()
		if stopped then
			return
		end
		stopped = true
		opening = os.clock()
		trickle.Rate = 0
		setGlow(caster, "KhepriShell", nil)
	end
	local function destroyAll()
		for _, p in owned do
			p:Destroy()
		end
		for _, e in { vortex, cloud, trickle } do
			e.Enabled = false
		end
		Debris:AddItem(floorHolder, 1)
		Debris:AddItem(flankHolder, 1)
	end
	local parts: { BasePart } = {}
	local frames: { CFrame } = {}
	local function put(p: BasePart, frame: CFrame)
		table.insert(parts, p)
		table.insert(frames, frame)
	end
	local function setShellAlpha(alpha: number, trimAlpha: number)
		for _, half in halves do
			half.Shell.Transparency = alpha
			for _, trim in half.Trims do
				trim.Part.Transparency = trimAlpha
			end
		end
	end
	local glyphSpin = 0
	local glyphPeak = 0 -- its alpha when the fold-back began
	local glyphSet = 0 -- the alpha last written
	everyFrame(function(dt: number)
		if not root.Parent or not caster.Parent then
			if not stopped then
				stop()
			end
			destroyAll()
			return false
		end
		local now = os.clock()
		if not stopped and now >= endsAt then
			if shells[caster] and shells[caster].Stop == stop then
				shells[caster] = nil
			end
			stop()
		end
		local t = now - born
		local base = baseFrame()
		table.clear(parts)
		table.clear(frames)

		-- the halves: rise open, clamp, settle; at the end pop apart and fold back down
		local phi, sink = 0, 0
		if opening then
			local o = now - opening
			if o >= OPEN_TIME then
				destroyAll()
				return false
			end
			if o < 0.08 then
				phi = math.rad(6 * o / 0.08)
			else
				local u = (o - 0.08) / (OPEN_TIME - 0.08)
				local e = 1 - (1 - u) ^ 2
				phi = math.rad(6 + 104 * e)
				sink = 0.4 * H * u * u
				setShellAlpha(SHELL_LAPSE + (1 - SHELL_LAPSE) * u, 0.15 + 0.85 * u)
			end
			if not crumbled and o >= 0.1 then
				crumbled = true
				local floor = base.Position.Y
				for _, half in halves do
					local at = half.Shell.Position
					chips(at, base.RightVector * half.Side, 4, floor, scale)
					ToonFx.Puffs(Vector3.new(at.X, floor + 0.6, at.Z), DUST, 3, 1.6, 1.1 * scale, 0.45)
				end
				vortex:Emit(20)
				cloud:Emit(10)
				ToonFx.Shockwave(base.Position + UP * 0.1, DUST, 1.4 * H, 0.3, 0.3)
			end
		elseif t < CLAMP_AT then
			local e = 1 - (1 - t / CLAMP_AT) ^ 2
			phi = math.rad(105 - 65 * e)
			sink = 0.55 * H * (1 - e)
			if t > 0 then
				setShellAlpha(math.clamp(0.6 - t * 5, 0.05, 1), math.clamp(0.6 - t * 5, 0.05, 1))
			end
		elseif t < SHUT_AT then
			local u = (t - CLAMP_AT) / (SHUT_AT - CLAMP_AT)
			phi = math.rad(40 - 43 * u * u)
			setShellAlpha(0.05, 0.05)
		else
			local u = math.clamp((t - SHUT_AT) / 0.12, 0, 1)
			phi = math.rad(-3 + 3 * u)
			local lapse = math.clamp((t - SHUT_AT) / 0.3, 0, 1)
			setShellAlpha(0.05 + (SHELL_LAPSE - 0.05) * lapse, 0.05 + 0.1 * lapse)
		end
		for _, half in halves do
			local frame = halfFrame(base, half, phi, sink)
			put(half.Shell, frame)
			for _, trim in half.Trims do
				put(trim.Part, frame * trim.Local)
			end
		end

		-- the thump as they meet
		if not shut and t >= SHUT_AT and not opening then
			shut = true
			local crown = base * Vector3.new(0, 0.98 * H, 0)
			ToonFx.Core(crown, GOLD, 2.2 * scale, 0.16)
			ToonFx.Sparks(crown, GOLD, 6, 2.4 * scale, 0.25)
			ToonFx.Shockwave(base.Position + UP * 0.1, DUST, 1.9 * H, 0.32, 0.3)
			ToonFx.Puffs(base.Position + UP * 0.5, DUST, 6, 2.4, 1.2 * scale, 0.5)
			cloud:Emit(8)
			shake(base.Position, 0.32, 0.2)
			flash(caster, GOLD)
			setGlow(caster, "KhepriShell", GOLD, 0.92, GOLD)
			trickle.Rate = 22
		end

		-- the seam: hidden till they meet, then a slow pulse (a flare on a hit); the crack flash at the end
		local seamAlpha = 1
		local seamGrow = 1
		if opening then
			local o = now - opening
			if shut and o < 0.1 then
				seamAlpha = 0
				seamGrow = 1 + o / 0.1
			end
		elseif shut then
			local since = t - SHUT_AT
			seamAlpha = 0.15 + 0.3 * (0.5 + 0.5 * math.sin(since * 7))
			if since < 0.15 then
				seamAlpha = since / 0.15 * seamAlpha
			end
			if now - pingAt < 0.12 then
				seamAlpha = 0
				seamGrow = 1.4
			end
		end
		for _, s in seam do
			s.Part.Transparency = seamAlpha
			if seamAlpha < 1 then
				put(s.Part, base * s.Local * CFrame.new(0, 0.03 * seamGrow, 0))
				local size = s.Part.Size
				if math.abs(size.X - seamWidth * seamGrow) > 0.01 then
					s.Part.Size = Vector3.new(seamWidth * seamGrow, size.Y, size.Z)
				end
			end
		end

		-- the glyph: fades in once shut, turns, fades out on the fold-back
		local glyphAlpha = 0
		if opening then
			glyphAlpha = glyphPeak * (1 - math.clamp((now - opening) / 0.35, 0, 1))
		elseif shut then
			glyphAlpha = math.clamp((t - SHUT_AT) / 0.3, 0, 1)
			glyphPeak = glyphAlpha
		end
		glyphSpin += dt * 0.6
		if glyphAlpha ~= glyphSet then
			glyphSet = glyphAlpha
			for _, g in glyph do
				g.Part.Transparency = 1 - (1 - g.Base) * glyphAlpha
			end
		end
		if glyphAlpha > 0 then
			local disc = CFrame.new(base.Position + UP * 0.05) * CFrame.Angles(0, glyphSpin, 0)
			for _, g in glyph do
				put(g.Part, disc * g.Local)
			end
		end

		-- the vortex ribbons: corkscrew up his body over the first 0.45 s
		local u = t / 0.45
		for _, swirl in swirls do
			if u < 1 then
				local angle = swirl.Phase + u * math.pi * 4
				local radius = 0.5 * H * (1 - 0.35 * u)
				put(swirl.Part, base * CFrame.new(math.cos(angle) * radius, u * 1.15 * H, math.sin(angle) * radius))
				swirl.Trail.Enabled = true
			elseif swirl.Trail.Enabled then
				swirl.Trail.Enabled = false
			end
		end

		put(floorHolder, CFrame.new(base.Position + UP * 0.2))
		put(flankHolder, CFrame.new(base.Position + UP * 0.75 * H))
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
		return true
	end)

	local entry: ShellFx = {
		Stop = stop,
		Allies = {},
		Ping = function()
			pingAt = os.clock()
		end,
	}
	shells[caster] = entry
	local allies = data.Allies or {}
	if #allies > 0 then
		task.delay(SHUT_AT, function()
			if shells[caster] ~= entry or not root.Parent then
				return
			end
			for _, ally in allies do
				local allyRoot = rootOf(ally)
				if allyRoot and isModel(ally) then
					sandLink(root, allyRoot, 0.9 * hip)
					task.delay(0.28, function()
						if shells[caster] == entry and rootOf(ally) then
							table.insert(entry.Allies, allyCoat(ally, endsAt))
						end
					end)
				end
			end
		end)
	end
end

-- A hit on him while shelled: a bronze ping on the case toward the attacker, and the seam flares.
local function shellPing(data)
	local target = data.Target
	if not isModel(target) or not shells[target] or (data.Amount or 0) <= 0 or os.clock() < (pings[target] or 0) then
		return
	end
	pings[target] = os.clock() + 0.3
	local root = rootOf(target)
	if not root then
		return
	end
	shells[target].Ping()
	local hip = hipOf(target, root)
	local source = rootOf(data.Source)
	local from = flat(if source then source.Position - root.Position else root.CFrame.LookVector)
	local at = Vector3.new(root.Position.X, feetY(target, root) + hip * 1.1, root.Position.Z) + from * 0.6 * hip
	ToonFx.Core(at, BRONZE, 1.2, 0.15)
	ToonFx.Sparks(at, GOLD, 4, 2.2, 0.25, from, 50)
end

-- ----------------------------------------------------------------------- E Sinkhole

type PitFx = { Stop: (reason: string?) -> () }
local marks: { [any]: { BasePart } } = {}
local pits: { [any]: PitFx } = {}

local function clearMark(id: any, fade: boolean)
	local parts = marks[id]
	marks[id] = nil
	if not parts then
		return
	end
	for _, p in parts do
		if fade then
			fadeOut(p, 0.15)
		else
			p:Destroy()
		end
	end
end

local function sinkholeMarked(data)
	local at = ground(typeof(data.Position) == "Vector3" and data.Position or Vector3.zero)
	local radius = data.Radius or 5
	local delay = data.Delay or 0.6
	local parts = {}
	local ring = ToonFx.NewRing(math.clamp(math.floor(radius * 4), 16, 32), SAND, 0.25)
	ToonFx.PlaceRing(ring, ground(at, 0.07), radius, 0.3)
	for _, p in ring do
		table.insert(parts, p)
	end
	local base = disk(ground(at, 0.04), radius, SAND, 0.8)
	local fill = disk(ground(at, 0.05), 0.05, PIT, 0.35, Enum.Material.Sand)
	tween(fill, delay, { Size = diskSize(radius) }, Enum.EasingStyle.Linear)
	table.insert(parts, base)
	table.insert(parts, fill)
	-- cracks spreading out to the rim over the delay
	local CRACKS = 7
	for i = 1, CRACKS do
		local a = (i - 1) / CRACKS * math.pi * 2 + rng:NextNumber(-0.25, 0.25)
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local crack = part({
			Name = "KhepriCrack",
			Material = Enum.Material.SmoothPlastic,
			Color = PIT_DEEP,
			Size = Vector3.new(0.18, 0.06, 0.1),
			CFrame = CFrame.lookAt(ground(at, 0.07), ground(at, 0.07) + dir),
		})
		local length = radius * rng:NextNumber(0.75, 1)
		tween(crack, delay, {
			Size = Vector3.new(0.22, 0.06, length),
			CFrame = CFrame.lookAt(ground(at + dir * length / 2, 0.07), ground(at + dir * length, 0.07)),
		}, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		table.insert(parts, crack)
	end
	-- grit jumping on the floor
	for i = 1, 5 do
		task.delay(delay * (i - 1) / 5, function()
			local a = rng:NextNumber(0, math.pi * 2)
			local r = rng:NextNumber(0, radius * 0.8)
			ToonFx.Puff(ground(at + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r), 0.3), DUST, 0.7, 0.35, UP * 0.8)
		end)
	end
	marks[data.Id] = parts
	task.delay(delay + 0.3, function()
		if marks[data.Id] == parts then
			clearMark(data.Id, true)
		end
	end)
	animate(data.Caster, function(t: number): Pose
		return lerpPose(RAISE, SLAM, math.clamp(t / 0.08, 0, 1))
	end, 0.45)
end

local function sinkholeOpened(data)
	clearMark(data.Id, false)
	if pits[data.Id] then
		pits[data.Id].Stop()
	end
	local at = ground(typeof(data.Position) == "Vector3" and data.Position or Vector3.zero)
	local radius = data.Radius or 5
	local duration = data.Duration or 2
	local outer = disk(ground(at, 0.04), 0.05, PIT, 0, Enum.Material.Sand)
	local inner = disk(ground(at, 0.05), 0.05, PIT:Lerp(PIT_DEEP, 0.5), 0, Enum.Material.Sand)
	local core = disk(ground(at, 0.06), 0.05, PIT_DEEP, 0, Enum.Material.SmoothPlastic)
	local discs = { { outer, radius }, { inner, radius * 0.6 }, { core, radius * 0.28 } }
	for _, d in discs do
		tween(d[1], 0.2, { Size = diskSize(d[2]) }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	local rim = ToonFx.NewRing(math.clamp(math.floor(radius * 4), 16, 32), SANDSTONE, 0)
	for _, p in rim do
		p.Material = Enum.Material.Sandstone
	end
	-- spiral arms of sand turning toward the centre
	local ARMS, BITS = 3, 6
	local bits = {}
	for arm = 1, ARMS do
		for k = 1, BITS do
			table.insert(bits, {
				Part = part({ Name = "KhepriSwirl", Material = Enum.Material.Sand, Color = if k % 2 == 0 then SAND else DUST, Size = TINY }),
				Arm = arm,
				K = k,
			})
		end
	end
	ToonFx.Shockwave(ground(at, 0.1), SAND, radius * 2.2, 0.45, 0.8)
	ToonFx.Rocks(ground(at, 0.6), SANDSTONE, 10, radius * 0.8, 0.8, floorY())
	ToonFx.Puffs(ground(at, 0.6), DUST, 8, radius * 0.5, 1.8, 0.7)
	shake(at, 0.35, 0.3)
	local born = os.clock()
	local closing: number? = nil
	local spin = 0
	local nextPuff = born
	local function stop()
		if not closing then
			closing = os.clock()
			ToonFx.Puffs(ground(at, 0.5), DUST, 5, radius * 0.4, 1.4, 0.5)
		end
	end
	pits[data.Id] = { Stop = stop }
	everyFrame(function(dt: number)
		local t = os.clock()
		if not closing and t - born > duration + 1.5 then -- the closed event was lost
			if pits[data.Id] and pits[data.Id].Stop == stop then
				pits[data.Id] = nil
			end
			stop()
		end
		local grow = math.clamp((t - born) / 0.2, 0, 1)
		local shrink = 1
		if closing then
			shrink = 1 - math.clamp((t - closing) / 0.4, 0, 1)
			if shrink <= 0 then
				for _, d in discs do
					d[1]:Destroy()
				end
				for _, p in rim do
					p:Destroy()
				end
				for _, b in bits do
					b.Part:Destroy()
				end
				return false
			end
			for _, d in discs do
				d[1].Size = diskSize(math.max(d[2] * shrink, 0.03))
			end
		end
		local r = radius * grow * shrink
		ToonFx.PlaceRing(rim, ground(at, 0.09), math.max(r, 0.05), 0.45 * shrink)
		spin += dt * 2.6
		for _, b in bits do
			local u = (b.K - 1) / BITS
			local rr = r * (0.92 - 0.75 * u)
			local a = spin + (b.Arm - 1) / ARMS * math.pi * 2 + u * 2.2
			local p = ground(at + Vector3.new(math.cos(a), 0, math.sin(a)) * rr, 0.12)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			b.Part.CFrame = CFrame.lookAt(p, p + tangent)
			b.Part.Size = Vector3.new(0.35, 0.12, 0.9 - 0.4 * u) * shrink * grow + TINY
		end
		-- sand sliding in off the rim
		if not closing and t >= nextPuff then
			nextPuff = t + 0.12
			local a = rng:NextNumber(0, math.pi * 2)
			local dir = Vector3.new(math.cos(a), 0, math.sin(a))
			ToonFx.Puff(ground(at + dir * radius, 0.3), DUST, 0.8, 0.5, -dir * radius * 0.5)
		end
		return true
	end)
end

local function sinkholeClosed(data)
	clearMark(data.Id, true)
	local pit = pits[data.Id]
	pits[data.Id] = nil
	if pit then
		pit.Stop()
	end
end

-- ----------------------------------------------------------------------- crowd control from Khepri

type Rider = { Until: number, Stop: () -> () }
local coats: { [Model]: Rider } = {}
local stuns: { [Model]: Rider } = {}

-- Sand swirling round the feet (his sinkhole's slow, the surge's carry).
local function slowed(target: Model, duration: number)
	local coat = coats[target]
	if coat then
		coat.Until = math.max(coat.Until, os.clock() + duration)
		return
	end
	local root = rootOf(target)
	if not root then
		return
	end
	local COUNT = 8
	local bits = {}
	for i = 1, COUNT do
		bits[i] = part({ Name = "KhepriCoat", Material = Enum.Material.Sand, Color = if i % 2 == 0 then SAND else DUST, Size = Vector3.new(0.4, 0.3, 0.7) })
	end
	local band = disk(ground(root.Position, 0.06), 1.4, SAND, 0.6)
	local born = os.clock()
	local done = false
	local entry: Rider
	local function stop()
		if done then
			return
		end
		done = true
		if coats[target] == entry then
			coats[target] = nil
		end
		for _, b in bits do
			shrinkOut(b, 0.2)
		end
		fadeOut(band, 0.2)
	end
	entry = { Until = os.clock() + duration, Stop = stop }
	coats[target] = entry
	everyFrame(function()
		if done then
			return false
		end
		if not root.Parent or os.clock() >= entry.Until then
			stop()
			return false
		end
		local age = os.clock() - born
		local feet = ground(root.Position)
		band.CFrame = CFrame.new(feet + UP * 0.06) * CFrame.Angles(0, 0, math.rad(90))
		for i, b in bits do
			local a = age * 3.2 + (i - 1) / COUNT * math.pi * 2
			local p = feet + Vector3.new(math.cos(a) * 1.25, 0.35 + 0.2 * math.sin(age * 5 + i), math.sin(a) * 1.25)
			b.CFrame = CFrame.lookAt(p, p + Vector3.new(-math.sin(a), 0.15, math.cos(a)))
		end
		return true
	end)
end

-- Bronze scarabs circling the head, a turquoise glow on the body.
local function stunned(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local old = stuns[target]
	if old then
		old.Stop()
	end
	local scarabs = {}
	for i = 1, 3 do
		local shell = part({ Name = "KhepriScarab", Shape = Enum.PartType.Ball, Material = Enum.Material.SmoothPlastic, Color = BRONZE, Size = Vector3.new(0.5, 0.34, 0.7) })
		local back = part({ Name = "KhepriScarabBack", Color = TURQ, Size = Vector3.new(0.08, 0.1, 0.5) })
		scarabs[i] = { Shell = shell, Back = back }
	end
	setGlow(target, "KhepriStun", TURQ, 0.85, IVORY)
	local show = math.max(duration - 0.33, 0.1)
	local born = os.clock()
	local done = false
	local entry: Rider
	local function stop()
		if done then
			return
		end
		done = true
		if stuns[target] == entry then
			stuns[target] = nil
		end
		for _, s in scarabs do
			shrinkOut(s.Shell, 0.2)
			shrinkOut(s.Back, 0.2)
		end
	end
	entry = { Until = born + duration, Stop = stop }
	stuns[target] = entry
	task.delay(duration, function()
		-- a newer stun keeps its glow
		if stuns[target] == nil or stuns[target] == entry then
			setGlow(target, "KhepriStun", nil)
		end
	end)
	everyFrame(function()
		if done then
			return false
		end
		local age = os.clock() - born
		if age >= show or not root.Parent then
			stop()
			return false
		end
		for i, s in scarabs do
			local a = age * 5.5 + (i - 1) * math.pi * 2 / 3
			local p = root.Position + Vector3.new(math.cos(a) * 1.15, 2.9 + 0.12 * math.sin(age * 8 + i), math.sin(a) * 1.15)
			local frame = CFrame.lookAt(p, p + Vector3.new(-math.sin(a), 0, math.cos(a)))
			s.Shell.CFrame = frame
			s.Back.CFrame = frame * CFrame.new(0, 0.16, 0)
		end
		return true
	end)
end

-- ----------------------------------------------------------------------- R Rolling Sun

type RollFx = {
	Parts: { BasePart }?,
	Ball: BasePart?,
	Dist: number,
	Last: Vector3,
	WakeAt: number,
	Until: number,
	Hidden: boolean,
}
local rolls: { [Model]: RollFx } = {}

local function buildBall(at: Vector3): { BasePart }
	local ball = part({
		Name = "KhepriBall",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.SmoothPlastic,
		Color = BRONZE,
		Size = Vector3.one * BALL_R * 2,
		CFrame = CFrame.new(at),
	})
	local bandA = part({ Name = "KhepriBallBand", Shape = Enum.PartType.Cylinder, Color = TURQ, Size = Vector3.new(0.28, BALL_R * 2 + 0.08, BALL_R * 2 + 0.08) })
	local bandB = part({ Name = "KhepriBallBand", Shape = Enum.PartType.Cylinder, Color = BRONZE_DARK, Material = Enum.Material.SmoothPlastic, Size = Vector3.new(0.2, BALL_R * 2 + 0.05, BALL_R * 2 + 0.05) })
	local light = Instance.new("PointLight")
	light.Color = BRONZE
	light.Range = 10
	light.Brightness = 1.5
	light.Parent = ball
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, -BALL_R * 0.2, 0)
	a0.Parent = ball
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -BALL_R * 0.95, 0)
	a1.Parent = ball
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(SAND, DUST)
	trail.Transparency = NumberSequence.new(0.35, 1)
	trail.Lifetime = 0.35
	trail.FaceCamera = true
	trail.Parent = ball
	return { ball, bandA, bandB }
end

local function placeBall(parts: { BasePart }, at: Vector3, heading: Vector3, spin: number)
	-- rolling forward: the top turns toward the heading (about his side axis)
	local frame = CFrame.lookAt(at, at + heading)
	parts[1].CFrame = frame -- the trail stays level behind it
	local spun = frame * CFrame.Angles(-spin, 0, 0)
	parts[2].CFrame = spun * CFrame.Angles(0, math.rad(90), 0) -- a band across the rolling direction
	parts[3].CFrame = spun * CFrame.Angles(0, 0, math.rad(90))
end

local function rollEnded(data, unfurl: boolean)
	local model = data.Caster
	local entry = isModel(model) and rolls[model]
	if not entry then
		return
	end
	rolls[model] = nil
	if entry.Parts then
		local trail = (entry.Parts[1] :: BasePart):FindFirstChildOfClass("Trail")
		if trail then
			trail.Enabled = false
		end
		for _, p in entry.Parts do
			shrinkOut(p, 0.15)
		end
	end
	if entry.Hidden then
		setHidden(model, 0)
	end
	local root = rootOf(model)
	if unfurl and root then
		local at = ground(typeof(data.Position) == "Vector3" and data.Position or root.Position)
		local heading = flat(if typeof(data.Heading) == "Vector3" then data.Heading else root.CFrame.LookVector)
		ToonFx.Core(at + UP * 1.5, BRONZE, 2.6, 0.2)
		ToonFx.Shockwave(ground(at, 0.1), SAND, 6, 0.4, 0.7)
		ToonFx.Puffs(ground(at, 0.6), DUST, 6, 2, 1.4, 0.55)
		ToonFx.Rocks(ground(at, 0.5), SANDSTONE, 4, 2, 0.55, floorY())
		ToonFx.Sparks(at + UP * 1.2, SAND, 5, 3, 0.3, heading, 40)
		easeTo(model, BRACE, 0.05, 0.3)
		shake(at, 0.25, 0.2)
	end
end

local function rollStarted(data)
	local model = data.Caster
	local root = rootOf(model)
	if not root or not isModel(model) then
		return
	end
	rollEnded({ Caster = model }, false)
	removeMaul(model)
	local duration = data.Duration or 2.5
	local heading = flat(if typeof(data.Heading) == "Vector3" then data.Heading else root.CFrame.LookVector)
	-- the curl: sand spiralling in round him and a bronze flare
	for i = 1, 8 do
		task.delay(0.3 * (i - 1) / 8, function()
			if not root.Parent then
				return
			end
			local a = i * 0.9
			local dir = Vector3.new(math.cos(a), 0, math.sin(a))
			ToonFx.Puff(root.Position + dir * 1.8 + UP * (0.2 + i * 0.2), SAND, 1, 0.35, -dir * 1.6)
		end)
	end
	ToonFx.Sparks(root.Position + UP, BRONZE, 5, 2.4, 0.3, heading, 60)
	local entry: RollFx = {
		Parts = nil,
		Ball = nil,
		Dist = 0,
		Last = root.Position,
		WakeAt = os.clock() + 0.3,
		Until = os.clock() + duration + 1,
		Hidden = false,
	}
	rolls[model] = entry
	task.delay(0.3, function()
		if rolls[model] ~= entry or not root.Parent then
			return
		end
		ToonFx.Core(ground(root.Position, BALL_R), BRONZE, 3.4, 0.2)
		setHidden(model, 1)
		entry.Hidden = true
		local parts = buildBall(ground(root.Position, BALL_R))
		entry.Parts = parts
		entry.Ball = parts[1]
		entry.Last = root.Position
	end)
end

local function wake(at: Vector3, heading: Vector3)
	ToonFx.Puffs(ground(at - heading * BALL_R, 0.4), DUST, 2, 0.9, 1, 0.45)
	if rng:NextNumber() < 0.35 then
		ToonFx.Rocks(ground(at, 0.4), SANDSTONE, 1, 1.2, 0.4, floorY())
	end
	local track = disk(ground(at, 0.04), 0.9, SAND, 0.45, Enum.Material.Sand)
	task.delay(0.25, fadeOut, track, 0.5)
end

local function stepRolls()
	local t = os.clock()
	for model, entry in rolls do
		local root = rootOf(model)
		if not root or t > entry.Until then
			rollEnded({ Caster = model }, false)
			continue
		end
		local parts = entry.Parts
		if not parts or not (parts[1] :: BasePart).Parent then
			continue
		end
		local p = root.Position
		local moved = Vector3.new(p.X - entry.Last.X, 0, p.Z - entry.Last.Z).Magnitude
		entry.Last = p
		entry.Dist += moved
		local heading = facingOf(root)
		placeBall(parts, ground(p, BALL_R), heading, entry.Dist / BALL_R)
		if t >= entry.WakeAt and moved > 0 then
			entry.WakeAt = t + WAKE_EVERY
			wake(p, heading)
		end
	end
end

local function rollHit(data)
	local target = data.Target
	local root = rootOf(target)
	if not root then
		return
	end
	local side = flat(data.Direction)
	local at = root.Position - side * 0.6
	GlowFx.Impact(at, SAND, 1.1, DUST)
	ToonFx.Starburst(ground(at, 0.1), BRONZE, 2.6, 0.3, 10)
	ToonFx.Sparks(at, IVORY, 7, 4, 0.3, side, 40)
	ToonFx.Rocks(ground(at, 0.5), SANDSTONE, 3, 2, 0.5, floorY())
	flash(target, IVORY)
	shake(ground(root.Position), 0.35, 0.2)
end

-- ----------------------------------------------------------------------- SPACE Sand Surge

local surges: { [Model]: number } = {}

local function surge(data)
	local caster = data.Caster
	local from: Vector3 = typeof(data.From) == "Vector3" and data.From or Vector3.zero
	local to: Vector3 = typeof(data.To) == "Vector3" and data.To or from
	local startup = data.Startup or 0.03
	local duration = math.max(data.Duration or 0.27, 0.05)
	local dir = flat(to - from)
	if isModel(caster) then
		surges[caster] = os.clock() + startup + duration + 0.2
	end
	local root = rootOf(caster)
	task.delay(math.max(startup - 1 / FPS, 0), function()
		-- the wave runs the path, a crest of sand riding in front of him
		GlowFx.Streak(ground(from, 0.8), ground(to, 0.8), SAND, DUST)
		for i = 1, 5 do
			task.delay(duration * i / 5, function()
				ToonFx.Puffs(ground(from:Lerp(to, i / 5), 0.4), DUST, 2, 1.3, 1.2, 0.5)
			end)
		end
		if not root then
			return
		end
		local crest = {}
		for _, side in { -1, 1 } do
			table.insert(crest, {
				Part = part({ Name = "KhepriCrest", Material = Enum.Material.Sand, Color = SAND, Size = Vector3.new(0.5, 1.8, 2.6) }),
				Lip = part({ Name = "KhepriCrestLip", Color = IVORY, Size = Vector3.new(0.3, 0.25, 2.6) }),
				Side = side,
			})
		end
		local born = os.clock()
		everyFrame(function()
			local t = (os.clock() - born) / (duration + 1 / FPS)
			if t >= 1 or not root.Parent then
				for _, c in crest do
					shrinkOut(c.Part, 0.15)
					shrinkOut(c.Lip, 0.15)
				end
				return false
			end
			local base = CFrame.lookAt(ground(root.Position, 0.6), ground(root.Position, 0.6) + dir) * CFrame.new(0, 0, -1.4)
			for _, c in crest do
				local frame = base * CFrame.Angles(0, c.Side * math.rad(38), 0) * CFrame.new(0, 0, 1.2) * CFrame.Angles(math.rad(-15), 0, 0)
				c.Part.CFrame = frame
				c.Lip.CFrame = frame * CFrame.new(0, 0.95, -0.1)
			end
			return true
		end)
	end)
	local d = startup + duration
	animate(caster, function(t: number): Pose
		return if t < d then CHARGE else lerpPose(CHARGE, SLAM, math.clamp((t - d) / 0.08, 0, 1))
	end, d + 0.3)
	task.delay(d, function()
		local at = ground(to + dir * 2)
		GlowFx.Impact(ground(at, 0.6), BRONZE, 1, DUST)
		ToonFx.Starburst(ground(at, 0.08), SAND, 2.6, 0.3, 9)
		ToonFx.Shockwave(ground(at, 0.1), SAND, 5, 0.4, 0.6)
		ToonFx.Rocks(ground(at, 0.5), SANDSTONE, 5, 2.4, 0.6, floorY())
		ToonFx.Puffs(ground(at, 0.5), DUST, 5, 1.8, 1.3, 0.55)
		shake(ground(to), 0.3, 0.2)
	end)
end

-- The carry pins whoever is forced meanwhile: sand gripping their legs.
local function forced(data)
	if next(surges) == nil then
		return
	end
	local t = os.clock()
	local target = data.Target
	for caster, untilTime in surges do
		if t > untilTime then
			surges[caster] = nil
			continue
		end
		if isModel(target) and rootOf(target) and rootOf(caster) and target:GetAttribute("TeamId") ~= caster:GetAttribute("TeamId") then
			slowed(target, (data.Duration or 0.2) + 0.4)
		end
	end
end

-- ----------------------------------------------------------------------- events

function KhepriFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	if kind == "CastStarted" then
		if isKhepri(data.Caster) then
			castStarted(data)
		end
		return false
	elseif kind == "ConeStrike" then
		return coneStrike(data)
	elseif kind == "SandArmour" then
		sandArmour(data)
		return true
	elseif kind == "SandwallRaised" then
		sandwall(data)
		return true
	elseif kind == "SandwallLowered" then
		lowerWall(data.Id)
		return true
	elseif kind == "KnockedUp" then
		knockedUp(data)
		return true
	elseif kind == "ProjectileEnded" then
		return wallStruck(data)
	elseif kind == "DuneShell" then
		duneShell(data)
		return true
	elseif kind == "DuneShellEnded" then
		shellEnded(data.Caster)
		return true
	elseif kind == "Damage" then
		shellPing(data)
		armourHit(data)
		return false -- the damage numbers still show
	elseif kind == "SinkholeMarked" then
		sinkholeMarked(data)
		return true
	elseif kind == "SinkholeOpened" then
		sinkholeOpened(data)
		return true
	elseif kind == "SinkholeClosed" then
		sinkholeClosed(data)
		return true
	elseif kind == "RollStarted" then
		rollStarted(data)
		return true
	elseif kind == "RollHit" then
		rollHit(data)
		return true
	elseif kind == "RollEnded" then
		rollEnded(data, true)
		return true
	elseif kind == "Dash" then
		if data.AbilityId == "SandSurge" then
			surge(data)
			return true
		end
	elseif kind == "ForcedMovement" then
		forced(data)
		return false
	elseif kind == "StatusApplied" then
		local source, target = data.Source, data.Target
		if isKhepri(source) and isModel(target) and rootOf(target) then
			if data.Status == "Stunned" then
				stunned(target, data.Duration or 0.75)
			elseif data.Status == "Slowed" then
				slowed(target, data.Duration or 0.4)
			end
		end
		return false -- the status label still floats up
	elseif kind == "Death" then
		local target = data.Target
		if isModel(target) then
			setGlow(target, "KhepriStun", nil)
			if stuns[target] then
				stuns[target].Stop()
			end
			if coats[target] then
				coats[target].Stop()
			end
			dropArmour(target, false)
			shellEnded(target)
			rollEnded({ Caster = target }, false)
			removeMaul(target)
			surges[target] = nil
			pings[target] = nil
		end
		return false
	end
	return false
end

function KhepriFx.Start()
	RunService:BindToRenderStep("KhepriFx", Enum.RenderPriority.Camera.Value + 5, function(dt: number)
		stepRolls()
		stepMauls()
		local ok, err = pcall(stepArmours, dt)
		if not ok and not armourWarned then
			armourWarned = true
			warn("KhepriFx Sand Armour:", err)
		end
		for i = #jobs, 1, -1 do
			local ok, keep = pcall(jobs[i], dt)
			if not ok or not keep then
				table.remove(jobs, i)
			end
		end
		-- camera shake (after the camera has placed itself this frame)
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
end

return KhepriFx
