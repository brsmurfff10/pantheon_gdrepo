-- Pantheon Online interactive environment (roblox/ONLINE.md "A living, interactive world", part 5): things in
-- the world you hit, break and lure monsters into. Server-authoritative; everything you see is anchored parts built
-- here (no assets), so it replicates as is.
--
-- Breakables (also the SecretsService walls and urns): a breakable is a tiny combatant while a hero is near: a Model
-- { HumanoidRootPart (invisible hitbox), Humanoid, visual parts } registered with CombatService on team "Props" with
-- MaxHealth = its hits, attributes Prop = kind, PropId, Objective = true (so mobs never target it: MobService's
-- hostile() skips Objective, and HealthBarController draws it neutral). Any player hit chips one hit off (a
-- CombatService DamageFilter clamps every hit on a prop to 1), so click-to-attack, abilities and AoE all break them.
-- It only exists as a combatant while a hero is within ACTIVATE_RANGE (props past that are just not built), so idle
-- zones cost nothing in the per-mob target scans. Broken props leave rubble and come back after their Respawn time
-- once nobody stands on them.
--   Barrel   (1 hit) explodes: EXPLOSION radius, a share of every mob's max health (less for elites / bosses), light
--            damage to heroes, and sets off other barrels in the blast (chains). Damage is credited to the hero who
--            broke it (loot / XP tagging works as for any hit).
--   Pillar   (3 hits) topples away from the hero who broke it and crushes the mobs under it (damage + a stun).
--   Wall / Urn  SecretsService's (no effect of their own; OnBreak / OnRestore callbacks).
-- Traps (not combatants; they tick only with a hero near):
--   Spike    a plate that arms when anything steps on it (telegraph), then spikes everything on it: mobs hard,
--            heroes lightly. Lure mobs across it.
--   Fire     a vent that breathes fire on a cycle (warning glow first): mobs burn hard, heroes lightly.
-- Placement: per built zone, per camp (Zones/<Id>.Camps; never inside a safe zone), deterministic from the camp id:
-- BARRELS_PER_CAMP barrels, one trap (spike or fire, alternating by hash), a pillar on every other camp. Spots are the
-- camp centre plus hashed offsets, nudged out of the zone collision on a fixed spiral.
--
-- API:
--   InteractablesService.Start()
--   InteractablesService.AddBreakable(spec) -> record   spec = { Id, ZoneId, Kind = "Barrel"|"Pillar"|"Wall"|"Urn",
--       Position (world floor point), Yaw? (radians), Hits?, Respawn? (seconds), Mark? (bool: a gold glint, the urn
--       hiding a cache), OnBreak? fn(record, player?, killer?), OnRestore? fn(record) }
--   InteractablesService.IsBroken(id) -> boolean
--   InteractablesService.FreeSpot(zone, worldPoint, radius) -> Vector3   deterministic collision nudge (SecretsService)
--   InteractablesService.Explode(zoneId, position, radius, source?, power?)   a barrel blast anywhere
-- Debug (ServerStorage.DebugCommand, Studio): InteractablesState(), InteractablesRespawn() (every broken prop back).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Online = ReplicatedStorage.Shared.Online
local OnlineNet = require(script.Parent.OnlineNet)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local getWorld = OnlineNet.Lazy("Online/WorldService")
local getTraining = OnlineNet.Lazy("TrainingService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")

local InteractablesService = {}

local PROP_TEAM = "Props"
local PROP_CHAMPION = "CenterOrb" -- a figureless, ability-less champion def (the arena orb's)
local ACTIVATE_RANGE = 170
local DEACTIVATE_GRACE = 25
local RESTORE_CLEAR = 10 -- nobody within this of a broken prop when it comes back
local BARRELS_PER_CAMP = 2
local EXPLOSION_RADIUS = 14
local PILLAR_LENGTH = 17
local PILLAR_WIDTH = 7
local TRAP_RANGE = 150 -- traps tick only with a hero this near
local SPIKE_RADIUS = 3.4
local SPIKE_ARM = 0.6
local SPIKE_COOLDOWN = 3.2
local FIRE_RADIUS = 4.2
local FIRE_CYCLE = 6.5
local FIRE_WARN = 0.9
local FIRE_BURN = 1.8
local FIRE_TICK = 0.3

-- share of a mob's max health per kind of hit (normal / elite / boss), and of a hero's
local SHARE = {
	Barrel = { 0.32, 0.14, 0.04, Hero = 0.05 },
	Pillar = { 0.45, 0.2, 0.06, Hero = 0.06 },
	Spike = { 0.18, 0.08, 0.02, Hero = 0.05 },
	Fire = { 0.05, 0.022, 0.006, Hero = 0.018 }, -- per FIRE_TICK
}

local KIND = {
	Barrel = { Name = "Powder Keg", Hits = 1, Respawn = 75, Hitbox = Vector3.new(3, 4, 3) },
	Pillar = { Name = "Cracked Pillar", Hits = 3, Respawn = 160, Hitbox = Vector3.new(4, 9, 4) },
	Wall = { Name = "Cracked Wall", Hits = 3, Respawn = 150, Hitbox = Vector3.new(8, 7, 3) },
	Urn = { Name = "Old Urn", Hits = 1, Respawn = 150, Hitbox = Vector3.new(2.6, 3.4, 2.6) },
}

local rng = Random.new()
local started = false
local records: { [string]: any } = {}
local byModel: { [Model]: any } = {}
local traps: { any } = {}
local builtZones: { [string]: boolean } = {}

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[InteractablesService] {message}`)
	end
end

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	return pcall(module[name], ...)
end

local ZoneIndex: any = nil
do
	local ok, result = pcall(require, Online.Zones.Index)
	ZoneIndex = if ok then result else nil
end

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function hash(s: string): number
	local h = 5381
	for i = 1, #s do
		h = (h * 33 + string.byte(s, i)) % 2147483647
	end
	return h
end

local function zoneRecord(zoneId: string): any?
	local ok, zone = call(getWorld(), "GetZone", zoneId)
	return if ok and type(zone) == "table" and zone.Built then zone else nil
end

local function zoneOf(player: Player): string?
	local ok, zoneId = call(getWorld(), "ZoneOf", player)
	return if ok and type(zoneId) == "string" then zoneId else nil
end

local function heroRoots(zoneId: string): { BasePart }
	local list = {}
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("InWorld") == true and zoneOf(player) == zoneId then
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and CombatService.IsAlive(character) then
				table.insert(list, root)
			end
		end
	end
	return list
end

local function anyHeroWithin(zoneId: string, position: Vector3, range: number): boolean
	for _, root in heroRoots(zoneId) do
		if flat(root.Position - position).Magnitude <= range then
			return true
		end
	end
	return false
end

local overlapByZone: { [any]: OverlapParams } = {}
local function freeAt(zone: any, position: Vector3, radius: number): boolean
	if not zone.Collision then
		return true
	end
	local params = overlapByZone[zone]
	if not params then
		params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { zone.Collision }
		overlapByZone[zone] = params
	end
	return #workspace:GetPartBoundsInRadius(Vector3.new(position.X, zone.FloorY + 3, position.Z), radius, params) == 0
end

local function inSafe(zone: any, position: Vector3, pad: number?): boolean
	for _, s in zone.SafeZones or {} do
		if flat(position - s.Center).Magnitude <= s.Radius + (pad or 0) then
			return true
		end
	end
	return false
end

local function insideRegion(zone: any, p: Vector3, margin: number): boolean
	local region = zone.Region
	return math.abs(p.X - region.Center.X) < region.HalfSizeX - margin and math.abs(p.Z - region.Center.Z) < region.HalfSizeZ - margin
end

-- A free floor point near `point`, on a fixed spiral (the same answer on every server for the same zone build).
function InteractablesService.FreeSpot(zone: any, point: Vector3, radius: number): Vector3
	local base = Vector3.new(point.X, zone.FloorY, point.Z)
	for _, r in { 0, 6, 12, 18, 26, 34, 44, 56, 70 } do
		local steps = if r == 0 then 1 else 10
		for i = 0, steps - 1 do
			local a = i * math.pi * 2 / steps + r * 0.37
			local p = base + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
			if insideRegion(zone, p, 14) and not inSafe(zone, p, 4) and freeAt(zone, p, radius) then
				return p
			end
		end
	end
	return base
end

local function folderOf(zone: any): Folder?
	local root = zone.Folder
	if not root then
		return nil
	end
	local folder = root:FindFirstChild("Interactables")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Interactables"
		folder.Parent = root
	end
	return folder :: Folder
end

----------------------------------------------------------------------------------------------------
-- Parts and effects
----------------------------------------------------------------------------------------------------

local function part(props: { [string]: any }, parent: Instance?): BasePart
	local p = Instance.new(props.ClassName or "Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CastShadow = props.CastShadow == true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		if k ~= "ClassName" and k ~= "CastShadow" then
			(p :: any)[k] = v
		end
	end
	p.Parent = parent
	return p :: BasePart
end

local function light(parent: Instance, color: Color3, range: number, brightness: number): PointLight
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range
	l.Brightness = brightness
	l.Shadows = false
	l.Parent = parent
	return l
end

local function emitter(parent: Instance, color: Color3, rate: number, props: { [string]: any }?): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Color = ColorSequence.new(color)
	e.LightEmission = 0.8
	e.Rate = rate
	e.Lifetime = NumberRange.new(0.6, 1.2)
	e.Speed = NumberRange.new(2, 5)
	e.SpreadAngle = Vector2.new(25, 25)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	for k, v in props or {} do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

local function fxFolder(): Instance
	local f = workspace:FindFirstChild("OnlineFx")
	if not f then
		f = Instance.new("Folder")
		f.Name = "OnlineFx"
		f.Parent = workspace
	end
	return f
end

-- A flash ball + ring + chunks at `at` (world, floor height).
local function blast(at: Vector3, radius: number, color: Color3, chunkColor: Color3?)
	local parent = fxFolder()
	local ball = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 2, Material = Enum.Material.Neon, Color = color, Transparency = 0.1, CFrame = CFrame.new(at + Vector3.new(0, 2, 0)) }, parent)
	light(ball, color, radius * 1.6, 4)
	TweenService:Create(ball, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.one * radius * 2, Transparency = 1 }):Play()
	Debris:AddItem(ball, 0.6)
	local ring = part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 2, 2), Material = Enum.Material.Neon, Color = color, Transparency = 0.2, CFrame = CFrame.new(at + Vector3.new(0, 0.3, 0)) * CFrame.Angles(0, 0, math.rad(90)) }, parent)
	TweenService:Create(ring, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.new(0.3, radius * 2.2, radius * 2.2), Transparency = 1 }):Play()
	Debris:AddItem(ring, 0.6)
	local smoke = part({ Size = Vector3.one, Transparency = 1, CFrame = CFrame.new(at + Vector3.new(0, 1, 0)) }, parent)
	local e = emitter(smoke, chunkColor or Color3.fromRGB(70, 60, 56), 0, {
		Speed = NumberRange.new(8, 18),
		SpreadAngle = Vector2.new(80, 80),
		Lifetime = NumberRange.new(0.6, 1.4),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 3) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) }),
		LightEmission = 0.1,
		Acceleration = Vector3.new(0, 6, 0),
	})
	e:Emit(18)
	Debris:AddItem(smoke, 2)
	for _ = 1, 6 do
		local chunk = part({ Size = Vector3.new(0.7, 0.5, 0.6), Color = chunkColor or Color3.fromRGB(90, 60, 40), Material = Enum.Material.Wood, CFrame = CFrame.new(at + Vector3.new(0, 1.5, 0)) }, parent)
		local dir = Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1))
		dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.xAxis
		local goal = at + dir * rng:NextNumber(3, radius * 0.6) + Vector3.new(0, 0.3, 0)
		TweenService:Create(chunk, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = CFrame.new(goal) * CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), 0), Transparency = 0.2 }):Play()
		task.delay(1.6, function()
			if chunk.Parent then
				TweenService:Create(chunk, TweenInfo.new(0.6), { Transparency = 1 }):Play()
			end
		end)
		Debris:AddItem(chunk, 2.4)
	end
end

----------------------------------------------------------------------------------------------------
-- Damage
----------------------------------------------------------------------------------------------------

local function isWorldMob(model: Model): boolean
	return model:GetAttribute("IsMob") == true and model:GetAttribute("RunId") == nil
end

local function shareFor(model: Model, share: any): number
	if model:GetAttribute("Boss") == true then
		return share[3]
	end
	local elite = model:GetAttribute("Elite")
	if elite ~= nil and elite ~= false and elite ~= "" then
		return share[2]
	end
	return share[1]
end

local function validSource(source: Model?): Model?
	return if source and source.Parent and CombatService.IsAlive(source) then source else nil
end

-- Every living world mob and hero whose root passes `test(flatOffset)`; deals the kind's share to each.
-- Returns how many mobs it hit.
local function hurtArea(zoneId: string, kind: string, test: (Vector3) -> boolean, source: Model?, credit: Player?, opts: { Stun: number? }?): number
	local share = SHARE[kind]
	local hits = 0
	local src = validSource(source)
	for model, record in CombatService.GetCombatants() do
		if not record.Alive or not model.Parent or model:GetAttribute("Prop") ~= nil then
			continue
		end
		local root = record.Root
		if not root or not test(root.Position) then
			continue
		end
		if isWorldMob(model) then
			if model:GetAttribute("ZoneId") ~= nil and model:GetAttribute("ZoneId") ~= zoneId then
				continue
			end
			local max = tonumber(model:GetAttribute("MaxHealth")) or 100
			local amount = math.max(max * shareFor(model, share), 1)
			local dealt = CombatService.ApplyDamage({ Target = model, Amount = amount, Source = src, AbilityId = "Env_" .. kind })
			if dealt > 0 then
				hits += 1
				if opts and opts.Stun and CombatService.IsAlive(model) then
					pcall(CombatService.ApplyStatus, src, model, "Stunned", opts.Stun)
				end
				if credit and not CombatService.IsAlive(model) then
					call(getAchievements(), "Progress", credit, "PropKills", 1)
				end
			end
		elseif record.Player and record.Player:GetAttribute("InWorld") == true then
			local ok, safe = call(getWorld(), "InSafeZone", root.Position, zoneId)
			if not (ok and safe) then
				local max = tonumber(model:GetAttribute("MaxHealth")) or 100
				CombatService.ApplyDamage({ Target = model, Amount = max * share.Hero, Source = nil, AbilityId = "Env_" .. kind })
			end
		end
	end
	return hits
end

----------------------------------------------------------------------------------------------------
-- Breakables
----------------------------------------------------------------------------------------------------

local breakRecord: (rec: any, player: Player?, killer: Model?) -> ()

local function buildVisual(rec: any, parent: Instance, cf: CFrame)
	local kind = rec.Kind
	if kind == "Barrel" then
		local wood = Color3.fromRGB(122, 62, 40)
		part({ Name = "Keg", Shape = Enum.PartType.Cylinder, Size = Vector3.new(3.4, 2.6, 2.6), Color = wood, Material = Enum.Material.Wood, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 1.7, 0) * CFrame.Angles(0, 0, math.rad(90)) }, parent)
		for _, y in { 0.55, 2.85 } do
			part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.32, 2.72, 2.72), Color = Color3.fromRGB(46, 40, 38), Material = Enum.Material.Metal, CanQuery = true, CFrame = cf * CFrame.new(0, y, 0) * CFrame.Angles(0, 0, math.rad(90)) }, parent)
		end
		part({ Size = Vector3.new(1.3, 0.05, 1.3), Color = Color3.fromRGB(255, 210, 60), Material = Enum.Material.Neon, CanQuery = true, CFrame = cf * CFrame.new(0, 1.7, -1.31) * CFrame.Angles(math.rad(90), 0, math.rad(45)) }, parent)
		local fuse = part({ Name = "Fuse", Shape = Enum.PartType.Ball, Size = Vector3.one * 0.5, Color = Color3.fromRGB(255, 150, 60), Material = Enum.Material.Neon, CanQuery = true, CFrame = cf * CFrame.new(0, 3.55, 0) }, parent)
		light(fuse, Color3.fromRGB(255, 150, 60), 8, 1.4)
		emitter(fuse, Color3.fromRGB(255, 200, 120), 6, { Speed = NumberRange.new(1, 2), Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) }) })
	elseif kind == "Pillar" then
		local stone = rec.Color or Color3.fromRGB(196, 182, 156)
		local column = Instance.new("Model")
		column.Name = "Column"
		column.Parent = parent
		part({ Size = Vector3.new(4.2, 1, 4.2), Color = stone, Material = Enum.Material.Limestone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 0.5, 0) }, column)
		part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(13, 3, 3), Color = stone, Material = Enum.Material.Limestone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 7.5, 0) * CFrame.Angles(0, 0, math.rad(90)) }, column)
		part({ Size = Vector3.new(4, 1.1, 4), Color = stone, Material = Enum.Material.Limestone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 14.4, 0) }, column)
		for i = 1, 3 do
			part({ Size = Vector3.new(0.12, rng:NextNumber(2, 4), 0.3), Color = Color3.fromRGB(60, 50, 44), Material = Enum.Material.Slate, CanQuery = true, CFrame = cf * CFrame.Angles(0, i * 2.1, 0) * CFrame.new(0, 3 + i * 2.6, -1.5) * CFrame.Angles(0, 0, rng:NextNumber(-0.5, 0.5)) }, column)
		end
		column.PrimaryPart = column:FindFirstChildWhichIsA("BasePart")
	elseif kind == "Wall" then
		local stone = rec.Color or Color3.fromRGB(176, 150, 112)
		part({ Name = "Wall", Size = Vector3.new(8, 7, 1.6), Color = stone, Material = Enum.Material.Sandstone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 3.5, 0) }, parent)
		for i = 1, 4 do
			part({ Size = Vector3.new(0.18, rng:NextNumber(1.8, 3.2), 0.2), Color = Color3.fromRGB(70, 56, 44), Material = Enum.Material.Slate, CanQuery = true, CFrame = cf * CFrame.new(rng:NextNumber(-3, 3), rng:NextNumber(2, 5), -0.82) * CFrame.Angles(0, 0, rng:NextNumber(-0.9, 0.9)) }, parent)
		end
		local glint = part({ Size = Vector3.new(1, 1, 0.1), Color = Color3.fromRGB(255, 220, 140), Material = Enum.Material.Neon, Transparency = 0.6, CanQuery = true, CFrame = cf * CFrame.new(0.8, 2.2, -0.85) }, parent)
		emitter(glint, Color3.fromRGB(255, 230, 160), 1.2, { Speed = NumberRange.new(0.3, 0.8), Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 0) }) })
	elseif kind == "Urn" then
		local clay = rec.Color or Color3.fromRGB(164, 96, 62)
		part({ Name = "Belly", Shape = Enum.PartType.Ball, Size = Vector3.new(2.4, 2.4, 2.4), Color = clay, Material = Enum.Material.Slate, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 1.3, 0) }, parent)
		part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(1.2, 1.1, 1.1), Color = clay, Material = Enum.Material.Slate, CanQuery = true, CFrame = cf * CFrame.new(0, 2.8, 0) * CFrame.Angles(0, 0, math.rad(90)) }, parent)
		part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.25, 1.5, 1.5), Color = Color3.fromRGB(40, 30, 26), Material = Enum.Material.Slate, CanQuery = true, CFrame = cf * CFrame.new(0, 1.4, 0) * CFrame.Angles(0, 0, math.rad(90)) }, parent)
		if rec.Mark then
			local mark = part({ Size = Vector3.new(0.6, 0.6, 0.05), Color = Color3.fromRGB(255, 214, 110), Material = Enum.Material.Neon, CanQuery = true, CFrame = cf * CFrame.new(0, 1.4, -1.22) * CFrame.Angles(0, 0, math.rad(45)) }, parent)
			emitter(mark, Color3.fromRGB(255, 230, 160), 0.8, { Speed = NumberRange.new(0.3, 0.8), Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) }) })
		end
	end
end

local function propCFrame(rec: any): CFrame
	return CFrame.new(rec.Position) * CFrame.Angles(0, rec.Yaw or 0, 0)
end

local function destroyModel(rec: any)
	local model = rec.Model
	rec.Model = nil
	if model then
		byModel[model] = nil
		model:Destroy()
	end
end

local function buildModel(rec: any)
	local zone = zoneRecord(rec.ZoneId)
	local folder = zone and folderOf(zone)
	if not folder then
		return
	end
	local info = KIND[rec.Kind]
	local model = Instance.new("Model")
	model.Name = info.Name
	local cf = propCFrame(rec)
	local root = part({ Name = "HumanoidRootPart", Size = info.Hitbox, Transparency = 1, CanQuery = false, CFrame = cf * CFrame.new(0, 3, 0) }, model)
	model.PrimaryPart = root
	local humanoid = Instance.new("Humanoid")
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.EvaluateStateMachine = false
	humanoid.Parent = model
	buildVisual(rec, model, cf)
	model:SetAttribute("Prop", rec.Kind)
	model:SetAttribute("PropId", rec.Id)
	model:SetAttribute("Objective", true)
	model:SetAttribute("ZoneId", rec.ZoneId)
	model.Parent = folder
	local ok, err = pcall(CombatService.Register, model, { TeamId = PROP_TEAM, ChampionId = PROP_CHAMPION, MaxHealth = rec.Hits, Wounds = false })
	if not ok then
		warnOnce("register", `registering a prop failed: {err}`)
		model:Destroy()
		return
	end
	rec.Model = model
	byModel[model] = rec
end

-- The rubble a broken prop leaves (plain parts, no combatant).
local function buildRubble(rec: any): Model?
	local zone = zoneRecord(rec.ZoneId)
	local folder = zone and folderOf(zone)
	if not folder then
		return nil
	end
	local m = Instance.new("Model")
	m.Name = "Rubble_" .. rec.Id
	local cf = propCFrame(rec)
	local color = if rec.Kind == "Barrel" then Color3.fromRGB(40, 32, 30) elseif rec.Kind == "Urn" then Color3.fromRGB(120, 74, 50) else Color3.fromRGB(150, 132, 108)
	local count = if rec.Kind == "Wall" then 6 elseif rec.Kind == "Pillar" then 3 else 3
	for i = 1, count do
		local h = hash(rec.Id .. i)
		part({ Size = Vector3.new(0.8 + (h % 7) / 6, 0.4 + (h % 5) / 8, 0.8 + (h % 3) / 3), Color = color, Material = if rec.Kind == "Barrel" then Enum.Material.Wood else Enum.Material.Slate, CFrame = cf * CFrame.new(((h % 9) - 4) * 0.5, 0.25, (((h // 9) % 9) - 4) * 0.4) * CFrame.Angles(0, h % 6, 0) }, m)
	end
	if rec.Kind == "Barrel" then
		part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.1, 6, 6), Color = Color3.fromRGB(20, 16, 16), Material = Enum.Material.Slate, Transparency = 0.3, CFrame = cf * CFrame.new(0, 0.06, 0) * CFrame.Angles(0, 0, math.rad(90)) }, m)
	end
	m.Parent = folder
	return m
end

local function restore(rec: any)
	rec.Broken = false
	rec.RespawnAt = nil
	if rec.Rubble then
		rec.Rubble:Destroy()
		rec.Rubble = nil
	end
	if rec.OnRestore then
		local ok, err = pcall(rec.OnRestore, rec)
		if not ok then
			warn(`[InteractablesService] restore {rec.Id}: {err}`)
		end
	end
end

local function playerOf(model: Model?): Player?
	if not model then
		return nil
	end
	local combatant = CombatService.Get(model)
	if combatant and combatant.Player then
		return combatant.Player
	end
	local owner = model:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") then
		return Players:GetPlayerFromCharacter(owner.Value)
	end
	return Players:GetPlayerFromCharacter(model)
end

-- Topples the pillar's column away from `from`, then crushes what it lands on.
local function topple(rec: any, model: Model, from: Vector3?, player: Player?, killer: Model?)
	local column = model:FindFirstChild("Column")
	local base = rec.Position
	local dir = if from then flat(base - from) else Vector3.zero
	if dir.Magnitude < 0.1 then
		local a = rng:NextNumber(0, math.pi * 2)
		dir = Vector3.new(math.cos(a), 0, math.sin(a))
	end
	dir = dir.Unit
	local zone = zoneRecord(rec.ZoneId)
	local folder = zone and folderOf(zone)
	if not column or not column:IsA("Model") or not folder then
		return
	end
	column.Parent = folder
	column.Name = "Fallen_" .. rec.Id
	rec.Rubble = column
	-- rotate round the hinge on the base edge, toward dir
	local hingePos = base + dir * 1.6
	local axis = Vector3.yAxis:Cross(dir).Unit
	local hinge = CFrame.fromMatrix(hingePos, axis, Vector3.yAxis)
	local offsets = {}
	for _, p in column:GetDescendants() do
		if p:IsA("BasePart") then
			offsets[p] = hinge:ToObjectSpace(p.CFrame)
		end
	end
	local value = Instance.new("NumberValue")
	value.Value = 0
	value.Changed:Connect(function(angle: number)
		-- hinge's local Z is `dir` (X = axis, Y up), so a positive turn about X tips the column's top toward dir
		local turned = hinge * CFrame.fromAxisAngle(Vector3.xAxis, math.rad(angle))
		for p, offset in offsets do
			if p.Parent then
				p.CFrame = turned * offset
			end
		end
	end)
	local tween = TweenService:Create(value, TweenInfo.new(0.75, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Value = 88 })
	tween:Play()
	tween.Completed:Connect(function()
		value:Destroy()
		local mid = base + dir * (PILLAR_LENGTH * 0.5)
		blast(mid, 8, Color3.fromRGB(230, 210, 170), Color3.fromRGB(170, 156, 130))
		hurtArea(rec.ZoneId, "Pillar", function(p: Vector3): boolean
			local off = flat(p - base)
			local along = off:Dot(dir)
			local side = math.abs(off:Dot(axis))
			return along >= -1 and along <= PILLAR_LENGTH + 1 and side <= PILLAR_WIDTH * 0.5
		end, killer, player, { Stun = 1.5 })
	end)
end

local function explode(zoneId: string, at: Vector3, radius: number, source: Model?, credit: Player?, chainFrom: any?)
	blast(at, radius, Color3.fromRGB(255, 150, 50), Color3.fromRGB(80, 44, 30))
	hurtArea(zoneId, "Barrel", function(p: Vector3): boolean
		return flat(p - at).Magnitude <= radius
	end, source, credit)
	-- chains: intact barrels in the blast go up a moment later
	for _, other in records do
		if other ~= chainFrom and other.Kind == "Barrel" and not other.Broken and other.ZoneId == zoneId and flat(other.Position - at).Magnitude <= radius then
			task.delay(0.22, function()
				if not other.Broken then
					breakRecord(other, credit, source)
				end
			end)
		end
	end
end

function InteractablesService.Explode(zoneId: string, position: Vector3, radius: number?, source: Model?)
	explode(zoneId, position, radius or EXPLOSION_RADIUS, source, source and playerOf(source) or nil, nil)
end

breakRecord = function(rec: any, player: Player?, killer: Model?)
	if rec.Broken then
		return
	end
	rec.Broken = true
	rec.RespawnAt = os.clock() + rec.Respawn
	local model = rec.Model
	local from = nil
	if killer and killer.Parent then
		local root = killer:FindFirstChild("HumanoidRootPart")
		from = if root and root:IsA("BasePart") then root.Position else nil
	end
	if rec.Kind == "Pillar" and model then
		topple(rec, model, from, player, killer)
	elseif rec.Kind == "Barrel" then
		rec.Rubble = buildRubble(rec)
		explode(rec.ZoneId, rec.Position, EXPLOSION_RADIUS, killer, player, rec)
	else
		blast(rec.Position, 5, Color3.fromRGB(255, 226, 170), if rec.Kind == "Urn" then Color3.fromRGB(164, 96, 62) else Color3.fromRGB(176, 150, 112))
		rec.Rubble = buildRubble(rec)
	end
	task.defer(function()
		if rec.Model == model then
			destroyModel(rec)
		end
	end)
	if rec.OnBreak then
		local ok, err = pcall(rec.OnBreak, rec, player, killer)
		if not ok then
			warn(`[InteractablesService] break {rec.Id}: {err}`)
		end
	end
end

function InteractablesService.AddBreakable(spec: any): any
	assert(type(spec) == "table" and type(spec.Id) == "string" and KIND[spec.Kind], "AddBreakable: bad spec")
	local existing = records[spec.Id]
	if existing then
		return existing
	end
	local info = KIND[spec.Kind]
	local rec = {
		Id = spec.Id,
		ZoneId = spec.ZoneId,
		Kind = spec.Kind,
		Position = spec.Position,
		Yaw = spec.Yaw or 0,
		Hits = spec.Hits or info.Hits,
		Respawn = spec.Respawn or info.Respawn,
		Mark = spec.Mark == true,
		Color = spec.Color,
		OnBreak = spec.OnBreak,
		OnRestore = spec.OnRestore,
		Broken = false,
		RespawnAt = nil :: number?,
		Model = nil :: Model?,
		Rubble = nil :: Instance?,
		LastNear = 0,
	}
	records[spec.Id] = rec
	return rec
end

function InteractablesService.IsBroken(id: string): boolean
	local rec = records[id]
	return rec ~= nil and rec.Broken
end

----------------------------------------------------------------------------------------------------
-- Traps
----------------------------------------------------------------------------------------------------

local function buildTrap(zone: any, trap: any)
	local folder = folderOf(zone)
	if not folder then
		return
	end
	local m = Instance.new("Model")
	m.Name = trap.Kind .. "Trap"
	local cf = CFrame.new(trap.Position)
	if trap.Kind == "Spike" then
		trap.Plate = part({ Size = Vector3.new(6, 0.25, 6), Color = Color3.fromRGB(62, 56, 54), Material = Enum.Material.DiamondPlate, CFrame = cf * CFrame.new(0, 0.13, 0) }, m)
		trap.Glow = part({ Size = Vector3.new(5.4, 0.05, 5.4), Color = Color3.fromRGB(255, 70, 50), Material = Enum.Material.Neon, Transparency = 1, CFrame = cf * CFrame.new(0, 0.28, 0) }, m)
		trap.Spikes = {}
		for ix = -1, 1 do
			for iz = -1, 1 do
				local spike = part({ ClassName = "WedgePart", Size = Vector3.new(0.5, 1.8, 0.7), Color = Color3.fromRGB(150, 146, 150), Material = Enum.Material.Metal, CFrame = cf * CFrame.new(ix * 1.8, -1, iz * 1.8) }, m)
				table.insert(trap.Spikes, { Part = spike, Down = spike.CFrame, Up = spike.CFrame + Vector3.new(0, 1.9, 0) })
			end
		end
	else
		trap.Plate = part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 5, 5), Color = Color3.fromRGB(46, 40, 40), Material = Enum.Material.Basalt, CFrame = cf * CFrame.new(0, 0.15, 0) * CFrame.Angles(0, 0, math.rad(90)) }, m)
		for i = -2, 2 do
			part({ Size = Vector3.new(0.25, 0.08, 4), Color = Color3.fromRGB(28, 24, 24), Material = Enum.Material.Metal, CFrame = cf * CFrame.new(i * 0.8, 0.32, 0) }, m)
		end
		trap.Glow = part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.06, 4.4, 4.4), Color = Color3.fromRGB(255, 110, 40), Material = Enum.Material.Neon, Transparency = 0.85, CFrame = cf * CFrame.new(0, 0.2, 0) * CFrame.Angles(0, 0, math.rad(90)) }, m)
		trap.Light = light(trap.Glow, Color3.fromRGB(255, 120, 50), 14, 0)
		trap.Flames = emitter(trap.Glow, Color3.fromRGB(255, 140, 50), 0, {
			Speed = NumberRange.new(14, 22),
			SpreadAngle = Vector2.new(10, 10),
			Lifetime = NumberRange.new(0.4, 0.7),
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.2), NumberSequenceKeypoint.new(1, 0.4) }),
			Acceleration = Vector3.new(0, 10, 0),
			EmissionDirection = Enum.NormalId.Top,
		})
	end
	m.Parent = folder
	trap.Model = m
end

local function setGlow(trap: any, transparency: number)
	if trap.Glow then
		trap.Glow.Transparency = transparency
	end
end

local function stepSpike(trap: any, t: number)
	if trap.State == "Idle" then
		if t < trap.ReadyAt then
			return
		end
		local triggered = false
		for model, record in CombatService.GetCombatants() do
			if record.Alive and model:GetAttribute("Prop") == nil and (isWorldMob(model) or record.Player) and record.Root and flat(record.Root.Position - trap.Position).Magnitude <= SPIKE_RADIUS then
				triggered = true
				break
			end
		end
		if triggered then
			trap.State = "Armed"
			trap.FireAt = t + SPIKE_ARM
			setGlow(trap, 0.25)
		end
	elseif trap.State == "Armed" and t >= trap.FireAt then
		trap.State = "Idle"
		trap.ReadyAt = t + SPIKE_COOLDOWN
		setGlow(trap, 1)
		for _, s in trap.Spikes or {} do
			TweenService:Create(s.Part, TweenInfo.new(0.08), { CFrame = s.Up }):Play()
			task.delay(1.1, function()
				if s.Part.Parent then
					TweenService:Create(s.Part, TweenInfo.new(0.4), { CFrame = s.Down }):Play()
				end
			end)
		end
		hurtArea(trap.ZoneId, "Spike", function(p: Vector3): boolean
			return flat(p - trap.Position).Magnitude <= SPIKE_RADIUS + 0.6
		end, nil, nil, { Stun = 0.6 })
	end
end

local function stepFire(trap: any, t: number)
	local phase = (t + trap.Offset) % FIRE_CYCLE
	local warnStart = FIRE_CYCLE - FIRE_BURN - FIRE_WARN
	local burning = phase >= FIRE_CYCLE - FIRE_BURN
	local warning = phase >= warnStart and not burning
	if burning ~= trap.Burning then
		trap.Burning = burning
		if trap.Flames then
			trap.Flames.Rate = if burning then 70 else 0
		end
		if trap.Light then
			trap.Light.Brightness = if burning then 3 else 0
		end
	end
	setGlow(trap, if burning then 0.1 elseif warning then 0.4 + 0.3 * math.sin(t * 20) else 0.85)
	if burning and t >= (trap.NextTick or 0) then
		trap.NextTick = t + FIRE_TICK
		hurtArea(trap.ZoneId, "Fire", function(p: Vector3): boolean
			return flat(p - trap.Position).Magnitude <= FIRE_RADIUS
		end, nil, nil, nil)
	end
end

----------------------------------------------------------------------------------------------------
-- Zone population
----------------------------------------------------------------------------------------------------

local STONE_BY_ZONE: { [string]: Color3 } = {
	Outskirts = Color3.fromRGB(206, 178, 132),
	Yomi = Color3.fromRGB(150, 140, 132),
	Asphodel = Color3.fromRGB(150, 146, 160),
	Olympus = Color3.fromRGB(226, 222, 214),
	Frostveil = Color3.fromRGB(170, 182, 196),
	Labyrinth = Color3.fromRGB(176, 170, 150),
	Gehenna = Color3.fromRGB(110, 70, 64),
	Pandemonium = Color3.fromRGB(110, 100, 116),
}

local function populate(zone: any)
	local stone = STONE_BY_ZONE[zone.Id]
	for _, camp in zone.CampList or {} do
		if inSafe(zone, camp.Center, 20) then
			continue
		end
		local h = hash(zone.Id .. ":" .. camp.Id)
		local radius = camp.Radius or 40
		local function spot(i: number, frac: number, r: number): Vector3
			local a = math.rad((h // (i * 7 + 1)) % 360)
			local d = radius * frac
			return InteractablesService.FreeSpot(zone, camp.Center + Vector3.new(math.cos(a) * d, 0, math.sin(a) * d), r)
		end
		for i = 1, BARRELS_PER_CAMP do
			InteractablesService.AddBreakable({
				Id = `P_{zone.Id}_{camp.Id}_B{i}`,
				ZoneId = zone.Id,
				Kind = "Barrel",
				Position = spot(i, 0.45 + 0.2 * (i - 1), 2.5),
				Yaw = math.rad((h + i * 40) % 360),
			})
		end
		if h % 2 == 0 then
			InteractablesService.AddBreakable({
				Id = `P_{zone.Id}_{camp.Id}_P`,
				ZoneId = zone.Id,
				Kind = "Pillar",
				Position = spot(5, 0.7, 3),
				Yaw = math.rad(h % 90),
				Color = stone,
			})
		end
		local trap = {
			Id = `T_{zone.Id}_{camp.Id}`,
			ZoneId = zone.Id,
			Kind = if (h // 3) % 2 == 0 then "Spike" else "Fire",
			Position = spot(9, 0.3, 3.5),
			State = "Idle",
			ReadyAt = 0,
			FireAt = 0,
			Offset = (h % 100) / 100 * FIRE_CYCLE,
		}
		buildTrap(zone, trap)
		table.insert(traps, trap)
	end
end

----------------------------------------------------------------------------------------------------
-- Tick
----------------------------------------------------------------------------------------------------

local function zoneIds(): { string }
	return if ZoneIndex and type(ZoneIndex.Zones) == "table" then ZoneIndex.Zones else { "Outskirts" }
end

local function slowTick()
	for _, zoneId in zoneIds() do
		if not builtZones[zoneId] then
			local zone = zoneRecord(zoneId)
			if zone then
				builtZones[zoneId] = true
				local ok, err = pcall(populate, zone)
				if not ok then
					warn(`[InteractablesService] populating {zoneId} failed: {err}`)
				end
			end
		end
	end
	local t = os.clock()
	local rootsByZone: { [string]: { BasePart } } = {}
	for _, rec in records do
		local roots = rootsByZone[rec.ZoneId]
		if not roots then
			roots = heroRoots(rec.ZoneId)
			rootsByZone[rec.ZoneId] = roots
		end
		local nearest = math.huge
		for _, root in roots do
			nearest = math.min(nearest, flat(root.Position - rec.Position).Magnitude)
		end
		if nearest <= ACTIVATE_RANGE then
			rec.LastNear = t
		end
		if rec.Broken then
			if rec.RespawnAt and t >= rec.RespawnAt and nearest > RESTORE_CLEAR then
				restore(rec)
			end
		elseif rec.Model then
			if not rec.Model.Parent then
				rec.Model = nil
			elseif t - rec.LastNear > DEACTIVATE_GRACE then
				destroyModel(rec)
			end
		elseif nearest <= ACTIVATE_RANGE then
			buildModel(rec)
		end
	end
	for _, trap in traps do
		local roots = rootsByZone[trap.ZoneId] or heroRoots(trap.ZoneId)
		rootsByZone[trap.ZoneId] = roots
		local near = false
		for _, root in roots do
			if flat(root.Position - trap.Position).Magnitude <= TRAP_RANGE then
				near = true
				break
			end
		end
		trap.Active = near
	end
end

local function onDied(model: Model, killer: Model?)
	local rec = byModel[model]
	if not rec then
		return
	end
	breakRecord(rec, playerOf(killer), killer)
end

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	training.RegisterDebugCommand("InteractablesState", function()
		local counts = { Breakables = 0, Active = 0, Broken = 0, Traps = #traps, ActiveTraps = 0 }
		for _, rec in records do
			counts.Breakables += 1
			if rec.Model then
				counts.Active += 1
			end
			if rec.Broken then
				counts.Broken += 1
			end
		end
		for _, trap in traps do
			if trap.Active then
				counts.ActiveTraps += 1
			end
		end
		return counts
	end)
	training.RegisterDebugCommand("InteractablesRespawn", function()
		local n = 0
		for _, rec in records do
			if rec.Broken then
				restore(rec)
				n += 1
			end
		end
		return n
	end)
end

function InteractablesService.Start()
	if started then
		return
	end
	started = true

	-- every hit on a prop chips exactly one hit off
	table.insert(CombatService.DamageFilters, function(target: Model, amount: number, _source: Model?, _abilityId: string?): number
		if amount > 0 and byModel[target] then
			return 1
		end
		return amount
	end)
	CombatService.Died:Connect(onDied)

	local slowClock, trapClock = 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		slowClock += dt
		trapClock += dt
		if slowClock >= 1 then
			slowClock = 0
			local ok, err = pcall(slowTick)
			if not ok then
				warnOnce("slow", `tick failed: {err}`)
			end
		end
		if trapClock >= 0.1 then
			trapClock = 0
			local t = os.clock()
			for _, trap in traps do
				if trap.Active then
					local ok, err = pcall(if trap.Kind == "Spike" then stepSpike else stepFire, trap, t)
					if not ok then
						warnOnce("trap", `trap step failed: {err}`)
					end
				elseif trap.Burning then
					trap.Burning = false
					if trap.Flames then
						trap.Flames.Rate = 0
					end
					if trap.Light then
						trap.Light.Brightness = 0
					end
				end
			end
		end
	end)
	task.defer(registerDebug)
end

return InteractablesService
