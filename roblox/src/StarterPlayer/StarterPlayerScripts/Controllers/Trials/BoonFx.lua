-- Trials Aspect ("boon") effects (client): draws the server's TrialEvent "BoonFx" events, which had no visuals.
-- Built from the house FX helpers (ToonFx shapes, GlowFx particles; both initialised by EffectsController), tinted
-- with the boon's god (Shared/Trials/Boons Gods: Color, Accent).
--
-- Event: "BoonFx" { BoonId, God, Kind, Source (the holder's character), Position, Targets = { Model },
--   Radius?, Trigger? ("Hit" | "Kill" | "Dash"), Duration?, Direction?, To?, Speed?, Range?, StartTime? }
-- Kinds from BoonService's procs:
--   Burn            a flare on the struck enemy, embers rising
--   Chill           frost shards round each chilled enemy (an ice shockwave from the holder for Cold Snap)
--   ChainLightning  a jagged bolt hopping from the struck enemy (or the holder) through every enemy it hits
--   Explode         a burst ring of the given Radius (Solar Flare, Blazing Step, Rupture)
--   HealSelf        green motes rising round the holder
--   Shield          a shimmering shell that rides the holder for Duration
--   Strike          a crimson cross-cut on the struck enemy (Doom Strike)
-- Kinds from the champion Aspect hooks in AbilityHandlers (BoonService.Fx):
--   Starburst  (Vex)   a star flash at the hand as the two side shards fan out (they fly as Vex's own shards)
--   Return     (Vex)   a cyan flare where Piercing Bolt turns back (the returning lance is Vex's own effect)
--   QuickMark  (Vex)   a frost star on the enemy when Binding Stars pops the mark early
--   CleaveWave (Bront) a crimson crescent shockwave racing forward with the wave projectile, kicking up dust
--   Ricochet   (Bront) a spark streak from where the axe bounces to its next target
--   Quake      (Bront) the Earthquake landing: a cracked crimson shockwave, rocks and dust over the leap's ring
--
-- Start() is called once by ClientMain (startTrials("BoonFx")).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Boons = require(Shared:WaitForChild("Trials"):WaitForChild("Boons"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))

local BoonFx = {}

local UP = Vector3.yAxis
local WHITE = Color3.new(1, 1, 1)
local EMBER = Color3.fromRGB(255, 120, 30)
local FROST = Color3.fromRGB(150, 225, 255)
local LIFE = Color3.fromRGB(110, 230, 110)
local BLOOD = Color3.fromRGB(205, 30, 45)
local DUST = Color3.fromRGB(125, 100, 72)
local SMOKE = Color3.fromRGB(70, 60, 55)
local rng = Random.new()

type Job = (dt: number) -> boolean
local jobs: { Job } = {}
local started = false

local function floorY(): number
	return Config.Arena.FloorY or 0
end

local function ground(p: Vector3, lift: number?): Vector3
	return Vector3.new(p.X, floorY() + (lift or 0), p.Z)
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function unitFlat(v: any, fallback: Vector3?): Vector3
	if typeof(v) ~= "Vector3" then
		return fallback or Vector3.new(0, 0, -1)
	end
	local f = flat(v)
	return if f.Magnitude > 1e-3 then f.Unit else (fallback or Vector3.new(0, 0, -1))
end

local function rootOf(model: any): BasePart?
	if typeof(model) ~= "Instance" or not model:IsA("Model") or model.Parent == nil then
		return nil
	end
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	return if root and root:IsA("BasePart") then root else nil
end

-- A body's centre (a big mob's chest, not its feet): its root.
local function centreOf(model: any, fallback: Vector3?): Vector3?
	local root = rootOf(model)
	return if root then root.Position else fallback
end

local function godColors(data): (Color3, Color3)
	local god = Boons.Gods[data.God] or (Boons.Get(data.BoonId or "") and Boons.Gods[Boons.Get(data.BoonId).God])
	if god then
		return god.Color, god.Accent
	end
	return WHITE, WHITE
end

local function everyFrame(job: Job)
	table.insert(jobs, job)
end

local function fadeOut(part: BasePart, time: number)
	TweenService:Create(part, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Transparency = 1 }):Play()
	Debris:AddItem(part, time + 0.05)
end

-- A jagged lightning bolt from `a` to `b`: a few kinked neon segments that flicker out.
local function bolt(a: Vector3, b: Vector3, color: Color3, width: number?)
	local span = b - a
	local length = span.Magnitude
	if length < 0.2 then
		return
	end
	local kinks = math.clamp(math.floor(length / 3), 2, 7)
	local side = span:Cross(UP)
	side = if side.Magnitude > 1e-3 then side.Unit else Vector3.xAxis
	local points = { a }
	for i = 1, kinks - 1 do
		local t = i / kinks
		local jitter = side * rng:NextNumber(-1, 1) * math.min(length * 0.12, 1.4) + UP * rng:NextNumber(-0.4, 0.6)
		table.insert(points, a + span * t + jitter)
	end
	table.insert(points, b)
	local w = width or 0.32
	for i = 1, #points - 1 do
		local p, q = points[i], points[i + 1]
		local seg = (q - p).Magnitude
		local core = ToonFx.Part({
			Name = "BoonBolt",
			Color = ToonFx.Lighten(color, 0.55),
			Size = Vector3.new(w, w, seg + w * 0.5),
			CFrame = CFrame.lookAt((p + q) / 2, q),
		})
		local glow = ToonFx.Part({
			Name = "BoonBoltGlow",
			Color = ToonFx.Vivid(color),
			Transparency = 0.45,
			Size = Vector3.new(w * 2.6, w * 2.6, seg + w),
			CFrame = CFrame.lookAt((p + q) / 2, q),
		})
		task.delay(0.06, function()
			if core.Parent then
				core.Transparency = 0.5
			end
		end)
		task.delay(0.1, function()
			if core.Parent then
				core.Transparency = 0
			end
		end)
		fadeOut(core, 0.28)
		fadeOut(glow, 0.22)
	end
end

----------------------------------------------------------------------------------------------------
-- Proc payloads (BoonService)
----------------------------------------------------------------------------------------------------

local function burn(data, color: Color3, accent: Color3)
	for _, target in data.Targets or {} do
		local at = centreOf(target)
		if at then
			ToonFx.Core(at, EMBER, 1.6, 0.2)
			ToonFx.Sparks(at, color, 6, 3, 0.45, UP, 35)
			ToonFx.Puffs(at + UP * 0.6, accent, 3, 1.2, 0.9, 0.45)
		end
	end
end

local function chill(data, color: Color3, accent: Color3)
	local radius = data.Radius
	if typeof(radius) == "number" and radius > 0 then
		-- Cold Snap: a frost wave out from the holder
		local centre = ground(data.Position or Vector3.zero, 0.12)
		ToonFx.Shockwave(centre, color, radius * 2, 0.45, 0.8)
		ToonFx.Starburst(centre, accent, radius * 0.6, 0.35, 10)
	end
	for _, target in data.Targets or {} do
		local root = rootOf(target)
		if root then
			local feet = ground(root.Position, 0.1)
			ToonFx.Starburst(feet, FROST, 2.4, 0.4, 6)
			ToonFx.Sparks(root.Position, accent, 5, 2.2, 0.35)
			ToonFx.Core(root.Position, color, 1.2, 0.18)
		end
	end
end

local function chainLightning(data, color: Color3, accent: Color3)
	local from: Vector3? = nil
	if data.Trigger == "Dash" then
		from = centreOf(data.Source, data.Position)
		if from then
			ToonFx.Core(from, accent, 1.8, 0.2)
		end
	else
		from = data.Position
	end
	for _, target in data.Targets or {} do
		local to = centreOf(target)
		if to then
			if from then
				bolt(from, to, color)
			end
			ToonFx.Core(to, accent, 1.4, 0.18)
			ToonFx.Sparks(to, color, 5, 2.5, 0.3)
			from = to
		end
	end
end

local function explode(data, color: Color3, accent: Color3)
	local radius = if typeof(data.Radius) == "number" then data.Radius else 6
	local at = data.Position or Vector3.zero
	local centre = ground(at, 0.12)
	ToonFx.Core(Vector3.new(at.X, floorY() + 2, at.Z), accent, math.clamp(radius * 0.45, 1.6, 4), 0.25)
	ToonFx.Shockwave(centre, color, radius * 2, 0.4, 0.9)
	ToonFx.Starburst(centre, color, radius * 0.8, 0.3, 10)
	ToonFx.Sparks(Vector3.new(at.X, floorY() + 1.5, at.Z), accent, 8, radius * 0.7, 0.4)
	pcall(GlowFx.Impact, Vector3.new(at.X, floorY() + 1.5, at.Z), color, math.clamp(radius / 5, 0.7, 1.6), SMOKE)
end

local function healSelf(data, _color: Color3, accent: Color3)
	local root = rootOf(data.Source)
	if not root then
		return
	end
	for _ = 1, 5 do
		local offset = Vector3.new(rng:NextNumber(-1.2, 1.2), rng:NextNumber(-1.5, 0.5), rng:NextNumber(-1.2, 1.2))
		local mote = ToonFx.Part({
			Name = "BoonHealMote",
			Shape = Enum.PartType.Ball,
			Color = LIFE,
			Size = Vector3.one * 0.45,
			Position = root.Position + offset,
		})
		local life = rng:NextNumber(0.5, 0.75)
		TweenService:Create(mote, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = root.Position + offset + UP * rng:NextNumber(2, 3.2),
			Size = Vector3.one * 0.1,
			Color = accent,
		}):Play()
		Debris:AddItem(mote, life)
	end
	ToonFx.Core(root.Position, LIFE, 1.4, 0.22)
end

local function shield(data, color: Color3, _accent: Color3)
	local root = rootOf(data.Source)
	if not root then
		return
	end
	local duration = if typeof(data.Duration) == "number" then data.Duration else 3
	local ok, shell = pcall(GlowFx.NewShell, color, root.Position, 6)
	if not ok or not shell then
		return
	end
	local born = os.clock()
	everyFrame(function()
		local body = rootOf(data.Source)
		local age = os.clock() - born
		-- (the Shield attribute is only trusted after a moment: it may replicate a frame after this event)
		local done = age >= duration or body == nil or data.Source:GetAttribute("Dead") == true
			or (age > 0.3 and (data.Source:GetAttribute("Shield") or 1) <= 0)
		if done then
			GlowFx.Stop(shell, 0.5)
			return false
		end
		shell.Part.CFrame = CFrame.new((body :: BasePart).Position)
		return true
	end)
	ToonFx.Shockwave(ground(root.Position, 0.12), color, 5, 0.3, 0.5)
end

local function strike(data, color: Color3, accent: Color3)
	for _, target in data.Targets or {} do
		local at = centreOf(target)
		if at then
			for _, yaw in { 45, -45 } do
				local dir = (CFrame.Angles(0, math.rad(yaw), 0) * CFrame.new(0, 0, -1)).Position
				local cut = ToonFx.Part({
					Name = "BoonCut",
					Color = ToonFx.Lighten(color, 0.4),
					Size = Vector3.new(0.35, 0.35, 0.2),
					CFrame = CFrame.lookAt(at, at + dir),
				})
				TweenService:Create(cut, TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Size = Vector3.new(0.35, 0.35, 4.5),
				}):Play()
				fadeOut(cut, 0.3)
			end
			ToonFx.Core(at, BLOOD, 1.8, 0.2)
			ToonFx.Sparks(at, accent, 6, 3, 0.3)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Champion Aspects (AbilityHandlers -> BoonService.Fx)
----------------------------------------------------------------------------------------------------

local function starburst(data, color: Color3, accent: Color3)
	local at = centreOf(data.Source, data.Position)
	if not at then
		return
	end
	local dir = unitFlat(data.Direction)
	local hand = at + dir * 1.6
	ToonFx.Core(hand, accent, 1.6, 0.18)
	ToonFx.Sparks(hand, color, 7, 3.5, 0.3, dir, 40)
	ToonFx.Starburst(ground(at + dir * 1.5, 0.1), color, 2.6, 0.3, 6)
end

local function turnBack(data, color: Color3, accent: Color3)
	local at = data.Position
	if typeof(at) ~= "Vector3" then
		return
	end
	local dir = unitFlat(data.Direction)
	ToonFx.Core(at, accent, 1.8, 0.22)
	ToonFx.Sparks(at, color, 8, 3, 0.35, dir, 50)
	ToonFx.Shockwave(ground(at, 0.12), color, 4, 0.3, 0.45)
end

local function quickMark(data, color: Color3, accent: Color3)
	for _, target in data.Targets or {} do
		local root = rootOf(target)
		if root then
			ToonFx.Starburst(ground(root.Position, 0.1), color, 3, 0.4, 8)
			ToonFx.Core(root.Position + UP * 0.5, accent, 1.6, 0.2)
			ToonFx.Sparks(root.Position, FROST, 6, 2.5, 0.35)
		end
	end
end

local function cleaveWave(data, color: Color3, accent: Color3)
	local origin = data.Position
	if typeof(origin) ~= "Vector3" then
		return
	end
	local dir = unitFlat(data.Direction)
	local speed = if typeof(data.Speed) == "number" then data.Speed else 48
	local range = if typeof(data.Range) == "number" then data.Range else 18
	local startTime = if typeof(data.StartTime) == "number" then data.StartTime else workspace:GetServerTimeNow()
	local base = ground(origin, 1.1)
	local lastDrop = -1
	local lastDust = -1
	everyFrame(function()
		local elapsed = workspace:GetServerTimeNow() - startTime
		local travelled = math.clamp(elapsed * speed, 0, range)
		local front = base + dir * travelled
		-- a fresh crescent at the wave front every few studs; each sweeps and thins away on its own
		local drop = math.floor(travelled / 2.4)
		if drop ~= lastDrop then
			lastDrop = drop
			ToonFx.Slash(front - dir * 2.2, dir, 3.4, 110, if drop % 2 == 0 then color else accent, 0.3)
		end
		local dust = math.floor(travelled / 4.5)
		if dust ~= lastDust then
			lastDust = dust
			ToonFx.Puffs(ground(front, 0.4), DUST, 2, 1.4, 1.1, 0.4)
		end
		if travelled >= range then
			ToonFx.Starburst(ground(front, 0.08), color, 2.4, 0.3, 6)
			return false
		end
		return elapsed < range / math.max(speed, 1) + 1
	end)
end

local function ricochet(data, color: Color3, accent: Color3)
	local from = data.Position
	if typeof(from) ~= "Vector3" then
		return
	end
	local to = data.To
	local target = (data.Targets or {})[1]
	to = centreOf(target, if typeof(to) == "Vector3" then to else nil)
	ToonFx.Core(from, accent, 1.4, 0.18)
	ToonFx.Sparks(from, color, 6, 2.5, 0.3)
	if to then
		bolt(from, to, color, 0.2)
	end
end

local function quake(data, color: Color3, accent: Color3)
	local at = data.Position
	if typeof(at) ~= "Vector3" then
		return
	end
	local radius = if typeof(data.Radius) == "number" then data.Radius else 6
	local centre = ground(at, 0.12)
	ToonFx.Shockwave(centre, color, radius * 2.4, 0.5, 1.1)
	task.delay(0.08, function()
		ToonFx.Shockwave(centre, accent, radius * 1.6, 0.4, 0.6)
	end)
	ToonFx.Starburst(centre, color, radius * 0.9, 0.4, 12)
	ToonFx.Rocks(ground(at, 0.5), DUST, 7, radius * 0.8, 0.8, floorY())
	ToonFx.Puffs(ground(at, 0.6), DUST, 6, radius * 0.6, 1.6, 0.6)
	-- the cracks: dark slabs fanning out over the ring
	for i = 1, 6 do
		local angle = i / 6 * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
		local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local length = radius * rng:NextNumber(0.6, 1)
		local mid = centre + dir * length * 0.5
		local crack = ToonFx.Part({
			Name = "BoonQuakeCrack",
			Material = Enum.Material.SmoothPlastic,
			Color = ToonFx.Darken(color, 0.55),
			Size = Vector3.new(0.35, 0.06, length),
			CFrame = CFrame.lookAt(mid, mid + dir),
		})
		task.delay(0.5, fadeOut, crack, 0.45)
	end
	for _, target in data.Targets or {} do
		local root = rootOf(target)
		if root then
			ToonFx.Core(root.Position, accent, 1.6, 0.2)
		end
	end
end

local KINDS: { [string]: (any, Color3, Color3) -> () } = {
	Burn = burn,
	Chill = chill,
	ChainLightning = chainLightning,
	Explode = explode,
	HealSelf = healSelf,
	Shield = shield,
	Strike = strike,
	Starburst = starburst,
	Return = turnBack,
	QuickMark = quickMark,
	CleaveWave = cleaveWave,
	Ricochet = ricochet,
	Quake = quake,
}

local warned: { [string]: boolean } = {}

local function onBoonFx(data)
	if typeof(data) ~= "table" or typeof(data.Kind) ~= "string" then
		return
	end
	local draw = KINDS[data.Kind]
	if not draw then
		return
	end
	local color, accent = godColors(data)
	local ok, err = pcall(draw, data, color, accent)
	if not ok and not warned[data.Kind] then
		warned[data.Kind] = true
		warn(`[BoonFx] {data.Kind}: {err}`)
	end
end

function BoonFx.Start()
	if started then
		return
	end
	started = true
	RunService.Heartbeat:Connect(function(dt)
		for i = #jobs, 1, -1 do
			local ok, keep = pcall(jobs[i], dt)
			if not ok or not keep then
				table.remove(jobs, i)
			end
		end
	end)
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes")
		local event = remotes:WaitForChild("TrialEvent", 30)
		if not event or not event:IsA("RemoteEvent") then
			-- TrialService creates it at server start; keep waiting quietly
			event = remotes:WaitForChild("TrialEvent")
		end
		(event :: RemoteEvent).OnClientEvent:Connect(function(kind: string, data)
			if kind == "BoonFx" then
				onBoonFx(data)
			end
		end)
	end)
end

return BoonFx
