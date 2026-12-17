-- Khepri's kit, rebuilt from Roblox primitives in the house style (the Godot build plays Blender exports,
-- pantheon/scripts/client/fx/champions/khepri_fx.gd; the beats, timings and colours follow it).
-- Sun-baked sand that flows as ribbons and hardens into sandstone, coppery bronze scarab shell, turquoise inlay.
--   The maul: a bronze scarab maul with turquoise bands, conjured at his right shoulder for each action and
--        swung through the kit's poses (wind-up, the two combo swings, the wall / sinkhole slam, the brace, the
--        charge), then crumbling to sand once he rests. (Godot poses the arms + maul of his model; Roblox bodies
--        have no such rig, so the maul is drawn on its own.)
--   LMB  CastStarted: wind-up; ConeStrike #1 a heavy horizontal sweep, #2 an overhead slam that cracks the floor
--   Passive SandArmour: sandstone plates on his body (level 1: chest plates, level 2: + pauldrons and a back
--        plate), turned with his facing; a level lost crumbles off
--   RMB  SandwallRaised: a sand wave runs out to the point and a curved sandstone wall (bronze cap, turquoise
--        inlay) bursts up along the arc; SandwallLowered: it sinks back into the floor; KnockedUp: a sand geyser
--        under whoever stood on its line; ProjectileEnded on the wall: sand spray off its face
--   Q    DuneShell: bronze elytra plates clamp shut round him + a bronze shimmer; a sand link to each ally in
--        range, then a sand coat on them; Damage on him while shelled: a bronze ping toward the attacker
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

type Plates = { Stop: (crumble: boolean) -> () }
local armour: { [Model]: { [number]: Plates } } = {}

-- Plate layouts in his body frame: { offset CFrame, size }.
local PLATES = {
	[1] = {
		{ CFrame.new(0, 0.35, -0.95) * CFrame.Angles(math.rad(-8), 0, 0), Vector3.new(1.1, 1.2, 0.22) },
		{ CFrame.Angles(0, math.rad(62), 0) * CFrame.new(0, 0.3, -1.0) * CFrame.Angles(math.rad(-6), 0, 0), Vector3.new(0.85, 1.05, 0.22) },
		{ CFrame.Angles(0, math.rad(-62), 0) * CFrame.new(0, 0.3, -1.0) * CFrame.Angles(math.rad(-6), 0, 0), Vector3.new(0.85, 1.05, 0.22) },
	},
	[2] = {
		{ CFrame.new(1.05, 1.25, 0) * CFrame.Angles(0, 0, math.rad(-28)), Vector3.new(0.95, 0.24, 1.15) },
		{ CFrame.new(-1.05, 1.25, 0) * CFrame.Angles(0, 0, math.rad(28)), Vector3.new(0.95, 0.24, 1.15) },
		{ CFrame.new(0, 0.5, 0.95) * CFrame.Angles(math.rad(8), 0, 0), Vector3.new(1.2, 1.4, 0.22) },
	},
}

local function newPlates(model: Model, level: number): Plates?
	local root = rootOf(model)
	if not root then
		return nil
	end
	local pieces = {}
	for _, layout in PLATES[level] do
		local plate = part({ Name = "KhepriPlate", Material = Enum.Material.Sandstone, Color = SANDSTONE, Size = TINY })
		local inlay = part({ Name = "KhepriPlateInlay", Color = TURQ, Size = TINY })
		table.insert(pieces, { Plate = plate, Inlay = inlay, Offset = layout[1], Size = layout[2] })
	end
	ToonFx.Puffs(root.Position + UP * 0.6, SAND, 4, 1.4, 1, 0.4)
	local born = os.clock()
	local stopped = false
	local function stop(crumble: boolean)
		if stopped then
			return
		end
		stopped = true
		for _, piece in pieces do
			if crumble then
				local p: BasePart = piece.Plate
				tween(p, 0.35, { CFrame = p.CFrame - UP * 1.6, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				Debris:AddItem(p, 0.36)
				fadeOut(piece.Inlay, 0.15)
				ToonFx.Rocks(p.Position, SANDSTONE, 2, 1.2, 0.45, floorY())
			else
				shrinkOut(piece.Plate, 0.2)
				shrinkOut(piece.Inlay, 0.2)
			end
		end
	end
	everyFrame(function()
		if stopped then
			return false
		end
		if not root.Parent then
			stop(false)
			return false
		end
		local grow = math.clamp((os.clock() - born) / 0.15, 0.05, 1)
		local base = bodyFrame(root)
		for _, piece in pieces do
			local frame = base * piece.Offset
			local size: Vector3 = piece.Size * grow
			piece.Plate.CFrame = frame
			piece.Plate.Size = size
			-- the inlay strip across the plate's face (its thin axis is the plate's thinnest)
			local thin = math.min(size.X, size.Y, size.Z)
			if thin == size.Y then
				piece.Inlay.Size = Vector3.new(size.X * 0.7, thin + 0.04, 0.12)
			else
				piece.Inlay.Size = Vector3.new(size.X * 0.7, 0.12, thin + 0.04)
			end
			piece.Inlay.CFrame = frame
		end
		return true
	end)
	return { Stop = stop }
end

local function sandArmour(data)
	local model = data.Caster
	if not isModel(model) then
		return
	end
	local level = data.Level or 0
	local set = armour[model]
	if not set then
		set = {}
		armour[model] = set
	end
	for lv = 1, 2 do
		local plates = set[lv]
		if level >= lv and not plates then
			set[lv] = newPlates(model, lv)
		elseif level < lv and plates then
			plates.Stop(true)
			set[lv] = nil
			flash(model, SAND)
		end
	end
	if level <= 0 then
		armour[model] = nil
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

type ShellFx = { Stop: () -> (), Allies: { () -> () } }
local shells: { [Model]: ShellFx } = {}
local pings: { [Model]: number } = {}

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

-- A sand coat on an ally under his shell: a sand shimmer and glow riding them.
local function allyCoat(ally: Model, endsAt: number): () -> ()
	local root = rootOf(ally)
	if not root then
		return function() end
	end
	local shimmer = GlowFx.NewShell(SAND, root.Position, 4.2)
	setGlow(ally, "KhepriCoat", SAND, 0.82, SAND)
	ToonFx.Puffs(root.Position, SAND, 4, 1.4, 1, 0.4)
	local stopped = false
	local function stop()
		if stopped then
			return
		end
		stopped = true
		GlowFx.Stop(shimmer, 0.5)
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
		shimmer.Part.Position = root.Position
		return true
	end)
	return stop
end

local function duneShell(data)
	local caster = data.Caster
	shellEnded(caster)
	local root = rootOf(caster)
	if not root or not isModel(caster) then
		return
	end
	local duration = data.Duration or 3
	local endsAt = os.clock() + duration + 0.5 -- the ended event normally comes first
	-- six bronze elytra plates, open, then clamping shut round him
	local COUNT = 6
	local plates = {}
	for i = 1, COUNT do
		local plate = part({
			Name = "KhepriShell",
			Material = Enum.Material.SmoothPlastic,
			Color = if i % 2 == 0 then BRONZE else BRONZE:Lerp(BRONZE_DARK, 0.35),
			Size = Vector3.new(1.45, 3.6, 0.24),
		})
		local inlay = part({ Name = "KhepriShellInlay", Color = TURQ, Size = Vector3.new(0.22, 2.8, 0.28) })
		table.insert(plates, { Plate = plate, Inlay = inlay, Angle = (i - 0.5) / COUNT * math.pi * 2 })
	end
	local shimmer = GlowFx.NewShell(BRONZE, root.Position, 4.8)
	setGlow(caster, "KhepriShell", BRONZE, 0.88, IVORY)
	ToonFx.Core(root.Position, BRONZE, 2.2, 0.2)
	shake(ground(root.Position), 0.15, 0.15)
	easeTo(caster, BRACE, 0.1, duration)
	local born = os.clock()
	local stopped = false
	local opening: number? = nil
	local function stop()
		if stopped then
			return
		end
		stopped = true
		opening = os.clock()
		GlowFx.Stop(shimmer, 0.5)
		setGlow(caster, "KhepriShell", nil)
	end
	everyFrame(function()
		if not root.Parent then
			for _, p in plates do
				p.Plate:Destroy()
				p.Inlay:Destroy()
			end
			if not stopped then
				stop()
			end
			return false
		end
		if not stopped and os.clock() >= endsAt then
			if shells[caster] and shells[caster].Stop == stop then
				shells[caster] = nil
			end
			stop()
		end
		-- clamp: radius 2.4 leaning out -> 1.5 leaning in over 0.12 s; on the end, the reverse and a fade
		local close
		if opening then
			local u = math.clamp((os.clock() - opening) / 0.25, 0, 1)
			close = 1 - u
			if u >= 1 then
				for _, p in plates do
					p.Plate:Destroy()
					p.Inlay:Destroy()
				end
				return false
			end
			for _, p in plates do
				p.Plate.Transparency = u
				p.Inlay.Transparency = u
			end
		else
			local u = math.clamp((os.clock() - born) / 0.12, 0, 1)
			close = 1 - (1 - u) ^ 3
		end
		local radius = 2.4 - 0.9 * close
		local lean = math.rad(-14 + 26 * close)
		local base = bodyFrame(root) * CFrame.new(0, 0.1, 0)
		for _, p in plates do
			local frame = base * CFrame.Angles(0, p.Angle, 0) * CFrame.new(0, 0, -radius) * CFrame.Angles(lean, 0, 0)
			p.Plate.CFrame = frame
			p.Inlay.CFrame = frame * CFrame.new(0, 0, -0.03)
		end
		if not stopped then
			shimmer.Part.Position = root.Position
		end
		return true
	end)
	local entry: ShellFx = { Stop = stop, Allies = {} }
	shells[caster] = entry
	for _, ally in data.Allies or {} do
		local allyRoot = rootOf(ally)
		if allyRoot then
			GlowFx.Streak(root.Position, allyRoot.Position, SAND, DUST)
			task.delay(0.12, function()
				if shells[caster] == entry and rootOf(ally) then
					table.insert(entry.Allies, allyCoat(ally, endsAt))
				end
			end)
		end
	end
end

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
	local source = rootOf(data.Source)
	local from = flat(if source then source.Position - root.Position else root.CFrame.LookVector)
	local at = root.Position + from * 1.7 + UP * 0.3
	ToonFx.Core(at, BRONZE, 1.2, 0.15)
	ToonFx.Sparks(at, IVORY, 4, 2.2, 0.25, from, 50)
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
			sandArmour({ Caster = target, Level = 0 })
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
