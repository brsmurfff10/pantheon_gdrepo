-- Combat feel (client, cosmetic only): damage numbers, hit-stop, screen shake, hit knock, kill bursts, the
-- hurt vignette and obol pickup feedback. Works in Trials runs and in arena matches (it only reads the
-- CombatEvent / TrialEvent remotes and model attributes; nothing here changes server timing).
--
-- Damage numbers: one small BillboardGui per number, anchored to a world point (an Attachment under Terrain),
-- so a number outlives the model it came from and always finishes its pop -> drift -> fade. Your own hits are
-- big and warm, big hits (or killing blows) bigger and orange with "!", damage you take red, heals green,
-- shield absorbs pale blue, and everyone else's numbers small and muted. Hits on one target inside
-- MERGE_WINDOW add into the number already showing. Numbers fly out on a short arc (up, sideways, settling a
-- little), so a burst of hits fans out instead of stacking. Critical strikes ("Damage" Crit = true) are the
-- biggest: gold with a red outline and an extra-hard pop. Damage-over-time ticks ("Damage" Dot = true,
-- CombatService burn / poison) are small and muted and keep adding into one running number per target and
-- ability while they tick (DOT_MERGE), so a DoT never spams. They replace EffectsController's numbers only when it
-- offers SetDamageNumbers(on) (then this turns those off); otherwise EffectsController keeps drawing its own
-- and this draws none, so numbers never show twice. Player attribute "DamageNumbers" = false hides them.
--
-- Hit-stop / knock: your big hits and kills freeze the mob body for HITSTOP_* seconds (MobBody.Freeze) and
-- knock it along the hit (MobBody.Punch), with a short directional camera nudge (CameraController.Shake).
-- Shake: taking damage, your big hits, boss / elite slams landing near you (TrialEvent "Telegraph" at fire
-- time), boss phase roars, elite / boss deaths. Scaled by the "ScreenShake" player attribute (CameraController).
-- Kill bursts: a toon core + starburst + sparks (+ a shockwave for elites / bosses) where a mob dies, on top of
-- MobBody's own death effect. Obols: coins pop out of a drop and fly to you, "+N" over your head.
--
-- Polish step 8 ("combat feel"):
--  * Numbers use the Online UI palette (warm white, gold crits with an ink-red edge, Bad red for damage taken, Good
--    green heals, muted parchment DoTs at ~60% size), ink strokes, and declutter: a number never starts over the
--    hero (it is pushed out of a HERO_CLEAR radius and drifts away from the hero on screen), numbers on one target
--    stack upward in lanes, the cap follows Gfx_Quality (NUMBER_CAP) and at the cap muted numbers (other players',
--    DoTs) are dropped before your own are evicted. Damage you take floats beside the hero, not over it.
--  * Impact sparks: a few pooled Neon slivers at the hit, along the hit direction, in the ability's colour (gold for
--    crits); count scales with hit weight, and the pool size with Gfx_Quality (SPARK_CAP). Nothing is created per hit.
--  * Shake is subtle by default (the user can turn it to 0 in Settings > Controls > Screen Shake): your own hits nudge
--    0.1-0.16 studs, a crit or a kill a little more, damage taken at most 0.45, boss slams 0.6.
--  * Kill bursts are small coloured pops (no white core blowout); when many mobs die at once (an AoE), only the first
--    KILL_BURSTS in each KILL_WINDOW get the full burst, the rest a few sparks.
--  * Combat startles ambient life: kills, big hits and slams call AmbientLife.Startle so nearby birds and critters
--    scatter.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Controllers = script.Parent.Parent
local CameraController = require(Controllers:WaitForChild("CameraController"))
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local AbilityDefinitions = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AbilityDefinitions"))

local CombatFeelController = {}

local player = Players.LocalPlayer

local MERGE_WINDOW = 0.1 -- s: hits on one target this close together add into one number
local NUMBER_LIFE = 0.85 -- s: pop, drift, fade
local NUMBER_FADE = 0.3 -- s: the fade at the end of the life
local NUMBER_RISE = 2.6 -- studs
local NUMBER_SIDE = 1.6 -- studs: the arc's sideways reach (crits fly further)
local DOT_MERGE = 1.4 -- s: a DoT tick this soon after the last one adds into its running number (ticks are 1 s apart)
local DOT_LIFE = 1.35 -- s: a DoT number's life, renewed by every tick it absorbs
local NUMBER_CAP = { Low = 16, Medium = 26, High = 40, Ultra = 48 } -- by Gfx_Quality
local HERO_CLEAR = 3.2 -- studs: a number never starts closer than this to the hero's head
local LANE = 0.85 -- studs between stacked numbers on one target
local SPARK_CAP = { Low = 24, Medium = 48, High = 90, Ultra = 120 } -- pooled impact slivers by Gfx_Quality
local KILL_BURSTS = 4 -- full kill bursts per KILL_WINDOW (the rest of an AoE wipe gets sparks only)
local KILL_WINDOW = 0.25
-- one AoE sweep: the first AOE_FULL own numbers inside AOE_WINDOW show full size, the rest at AOE_SHRINK
local AOE_WINDOW = 0.15
local AOE_FULL = 3
local AOE_SHRINK = 0.72
local aoeAt, aoeCount = 0, 0
local BIG_HIT = 35 -- damage at or above which a hit is "big" (also any killing blow)
local HITSTOP_BIG = 0.05
local HITSTOP_KILL = 0.07
local HITSTOP_CRIT = 0.065
-- The Online UI palette (Controllers/Online/OnlineUi tokens, step 7), so numbers read as part of the HUD.
local COLORS = {
	Own = Color3.fromRGB(255, 244, 222), -- warm white
	OwnBig = Color3.fromRGB(255, 186, 96), -- amber
	Crit = Color3.fromRGB(255, 214, 90), -- OnlineUi.Gold, brighter
	CritStroke = Color3.fromRGB(110, 22, 8),
	Stroke = Color3.fromRGB(24, 15, 8), -- OnlineUi.Ink
	Dot = Color3.fromRGB(210, 200, 180), -- parchment grey
	Taken = Color3.fromRGB(255, 104, 84), -- OnlineUi.Bad
	Other = Color3.fromRGB(186, 174, 152), -- OnlineUi.Subtext
	Heal = Color3.fromRGB(110, 230, 120), -- OnlineUi.Good
	Absorb = Color3.fromRGB(150, 200, 255), -- OnlineUi.Essence
	Obol = Color3.fromRGB(255, 205, 70),
	Kill = Color3.fromRGB(255, 196, 120),
	Elite = Color3.fromRGB(255, 150, 60),
	Boss = Color3.fromRGB(236, 120, 92), -- OnlineUi.Raid (ember): bosses no longer burst violet
}

-- ------------------------------------------------------------------ helpers

local function isOwnSource(source: any): boolean
	if typeof(source) ~= "Instance" then
		return false
	end
	local character = player.Character
	if character and source == character then
		return true
	end
	local owner = source:GetAttribute("SummonOwner")
	return owner ~= nil and (owner == player.Name or (character ~= nil and owner == character.Name))
end

local function rootOf(model: Instance?): BasePart?
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return nil
	end
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function isMob(model: Instance?): boolean
	return typeof(model) == "Instance" and (model:GetAttribute("IsMob") == true or model:GetAttribute("TeamId") == "Mobs")
end

local function numberAttr(model: Instance, name: string, default: number): number
	local value = model:GetAttribute(name)
	return if typeof(value) == "number" then value else default
end

-- The top of a model (where numbers start) and its floor point.
local function topOf(model: Model): Vector3?
	local root = rootOf(model)
	if not root then
		return nil
	end
	local height = 5
	if isMob(model) then
		local ok, size = pcall(function()
			return model:GetExtentsSize()
		end)
		height = if ok then math.clamp(size.Y, 3, 30) else 5
		return root.Position - Vector3.new(0, root.Size.Y / 2, 0) + Vector3.new(0, height + 0.6, 0)
	end
	local head = model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head.Position + Vector3.new(0, 1.6, 0)
	end
	return root.Position + Vector3.new(0, 3.5, 0)
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function floorBelow(position: Vector3): Vector3
	local exclude = {}
	for _, name in { "ClientEffects", "TrialsMobBodies" } do
		local folder = workspace:FindFirstChild(name)
		if folder then
			table.insert(exclude, folder)
		end
	end
	local mobs = workspace:FindFirstChild("Trials") and workspace.Trials:FindFirstChild("Mobs")
	if mobs then
		table.insert(exclude, mobs)
	end
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	rayParams.FilterDescendantsInstances = exclude
	local hit = workspace:Raycast(position + Vector3.new(0, 2, 0), Vector3.new(0, -40, 0), rayParams)
	return if hit then hit.Position + Vector3.new(0, 0.1, 0) else position - Vector3.new(0, 2.5, 0)
end

local shakeBroken = false
local function shake(intensity: number, duration: number, direction: Vector3?)
	if shakeBroken then
		return
	end
	local fn = (CameraController :: any).Shake
	local ok, err = pcall(fn, intensity, duration, direction)
	if not ok then
		shakeBroken = true -- an older CameraController without Shake: warn once, then stay quiet
		warn("[CombatFeel] Shake unavailable:", err)
	end
end

-- MobBody is optional (another Trials module): looked up lazily.
local mobBody: any = nil
local mobBodyLooked = false
local function getMobBody(): any
	if not mobBodyLooked then
		mobBodyLooked = true
		local module = script.Parent:FindFirstChild("MobBody")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok and type(result) == "table" then
				mobBody = result
			end
		end
	end
	return mobBody
end

local function hitStop(model: Model, seconds: number, direction: Vector3?, knock: number)
	local mb = getMobBody()
	if mb and isMob(model) then
		if type(mb.Freeze) == "function" then
			pcall(mb.Freeze, model, seconds)
		end
		if direction and type(mb.Punch) == "function" then
			pcall(mb.Punch, model, direction, knock)
		end
	end
end

-- The Gfx_Quality preset (GraphicsSettings), for the effect caps.
local function quality(): string
	local q = player:GetAttribute("Gfx_Quality")
	return if type(q) == "string" and NUMBER_CAP[q] then q else "High"
end

-- AmbientLife (Online) is optional: looked up lazily; Startle scatters birds and critters near combat.
local ambientLife: any = nil
local ambientLooked = false
local lastStartle = 0
local function startle(position: Vector3?, radius: number)
	if typeof(position) ~= "Vector3" then
		return
	end
	local now = os.clock()
	if now - lastStartle < 0.2 then
		return
	end
	lastStartle = now
	if not ambientLooked then
		ambientLooked = true
		local online = Controllers:FindFirstChild("Online")
		local module = online and online:FindFirstChild("AmbientLife")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok and type(result) == "table" and type(result.Startle) == "function" then
				ambientLife = result
			end
		end
	end
	if ambientLife then
		pcall(ambientLife.Startle, position, radius)
	end
end

local function fxSafe(fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		warn("[CombatFeel] effect:", err)
	end
end

-- ------------------------------------------------------------------ damage numbers

type Number = {
	Billboard: BillboardGui,
	Label: TextLabel,
	Scale: UIScale,
	Anchor: Attachment,
	Start: Vector3,
	Drift: Vector3,
	BornAt: number,
	PoppedAt: number,
	BaseSize: number,
	InitSize: number,
	Dim: number,
	Amount: number,
	Prefix: string,
	Suffix: string,
	Key: string?,
	Target: Instance?,
	Life: number, -- s (NUMBER_LIFE; DoT numbers DOT_LIFE)
	Style: string?, -- nil | "crit" | "dot"
	MergeWindow: number,
}

local playerGui: PlayerGui? = nil
local numbersEnabled = false
local active: { Number } = {}
local pool: { Number } = {}
local lastByKey: { [Instance]: { [string]: Number } } = {}
local takenSide = 1 -- the side of the hero the next "taken" number floats on

local function newNumber(): Number
	local anchor = Instance.new("Attachment")
	anchor.Name = "DamageNumberAnchor"
	anchor.Parent = workspace.Terrain
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "DamageNumber"
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.ResetOnSpawn = false
	billboard.MaxDistance = 400
	billboard.Size = UDim2.fromOffset(160, 44)
	billboard.Adornee = anchor
	billboard.Enabled = false
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextStrokeTransparency = 0
	label.TextStrokeColor3 = COLORS.Stroke
	label.Parent = billboard
	local scale = Instance.new("UIScale")
	scale.Parent = label
	billboard.Parent = playerGui
	return {
		Billboard = billboard,
		Label = label,
		Scale = scale,
		Anchor = anchor,
		Start = Vector3.zero,
		Drift = Vector3.zero,
		BornAt = 0,
		PoppedAt = 0,
		BaseSize = 1,
		InitSize = 1,
		Dim = 0,
		Amount = 0,
		Prefix = "",
		Suffix = "",
		Key = nil,
		Target = nil,
		Life = NUMBER_LIFE,
		Style = nil,
		MergeWindow = MERGE_WINDOW,
	}
end

local function release(entry: Number)
	entry.Billboard.Enabled = false
	if entry.Target and entry.Key then
		local byKey = lastByKey[entry.Target]
		if byKey and byKey[entry.Key] == entry then
			byKey[entry.Key] = nil
			if next(byKey) == nil then
				lastByKey[entry.Target] = nil
			end
		end
	end
	entry.Target = nil
	entry.Key = nil
	table.insert(pool, entry)
end

local function formatAmount(amount: number): string
	return tostring(math.max(math.round(amount), 1))
end

local function refreshText(entry: Number)
	entry.Label.Text = entry.Prefix .. formatAmount(entry.Amount) .. entry.Suffix
end

-- Shows (or adds into) a number over `target`. size: 1 = a normal own hit; dim: 0 crisp .. 0.5 muted.
-- style: nil, "crit" (bigger pop, red outline) or "dot" (a running total that each tick renews).
local function showNumber(target: Model, key: string, amount: number, color: Color3, size: number, dim: number, prefix: string?, suffix: string?, style: string?)
	if not playerGui or amount <= 0 then
		return
	end
	local now = os.clock()
	local byKey = lastByKey[target]
	local existing = byKey and byKey[key]
	if existing and existing.Style == "dot" and style == "dot" and now - existing.PoppedAt <= existing.MergeWindow and now - existing.BornAt < existing.Life then
		-- a DoT tick: add in, renew its life where it floats now (no jump back to the start)
		existing.Amount += amount
		existing.PoppedAt = now
		existing.Start = existing.Anchor.WorldPosition
		existing.BornAt = now - 0.16
		existing.Label.TextTransparency = existing.Dim
		existing.Label.TextStrokeTransparency = math.min(existing.Dim + 0.1, 0.8)
		refreshText(existing)
		return
	end
	if existing and style ~= "dot" and existing.Style ~= "dot" and now - existing.PoppedAt <= MERGE_WINDOW + 0.05 and now - existing.BornAt < existing.Life - NUMBER_FADE then
		existing.Amount += amount
		existing.PoppedAt = now
		existing.BaseSize = math.max(existing.BaseSize, size) + 0.04
		existing.Label.TextColor3 = color
		if style == "crit" and existing.Style ~= "crit" then
			existing.Style = "crit"
			existing.Label.TextStrokeColor3 = COLORS.CritStroke
		end
		if suffix then
			existing.Suffix = suffix
		end
		refreshText(existing)
		return
	end
	local top = topOf(target)
	if not top then
		return
	end
	-- the cap (by graphics preset): at the cap muted numbers are dropped, else the oldest muted one (or the oldest)
	-- makes room
	local cap = NUMBER_CAP[quality()] or 40
	if #active >= cap then
		if dim >= 0.3 or style == "dot" then
			return
		end
		local victim = 1
		for i, other in active do
			if other.Dim >= 0.3 or other.Style == "dot" then
				victim = i
				break
			end
		end
		release(table.remove(active, victim) :: Number)
	end
	local entry: Number = if #pool > 0 then table.remove(pool) :: Number else newNumber()
	-- lanes: a fresh number on a target that already shows one starts a step higher (at most three steps)
	local lane = 0
	for _, other in active do
		if other.Target == target and now - other.BornAt < 0.45 then
			lane += 1
		end
	end
	top += Vector3.new(0, math.min(lane, 3) * LANE, 0)
	-- the arc: sideways (screen-relative, so it reads the same at any camera yaw), away from the hero on screen
	local camera = workspace.CurrentCamera
	local right = if camera then camera.CFrame.RightVector else Vector3.xAxis
	right = Vector3.new(right.X, 0, right.Z)
	right = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis
	local sideSign = if math.random() < 0.5 then -1 else 1
	local offset = sideSign * (0.3 + math.random() * 0.9)
	local character = player.Character
	local heroRoot = rootOf(character)
	if target == character and heroRoot then
		-- damage you take: beside the hero (alternating sides), never over the body
		takenSide = -takenSide
		sideSign = takenSide
		offset = sideSign * (2 + math.random() * 0.4)
		top -= Vector3.new(0, 1.2, 0)
	elseif heroRoot and camera then
		local head = heroRoot.Position + Vector3.new(0, 2.5, 0)
		local heroScreen = camera:WorldToViewportPoint(head)
		local startScreen = camera:WorldToViewportPoint(top)
		local dx = startScreen.X - heroScreen.X
		if math.abs(dx) > 6 then
			sideSign = if dx > 0 then 1 else -1
			offset = sideSign * math.abs(offset)
		end
		-- too close to the hero on screen: push the start out sideways (about HERO_CLEAR studs)
		local gap = Vector2.new(dx, startScreen.Y - heroScreen.Y).Magnitude
		local pixelsPerStud = math.max((Vector2.new(camera:WorldToViewportPoint(head + right).X, 0) - Vector2.new(heroScreen.X, 0)).Magnitude, 1)
		local clear = HERO_CLEAR * pixelsPerStud
		if gap < clear then
			offset = sideSign * (math.abs(offset) + (clear - gap) / pixelsPerStud)
		end
	end
	entry.Start = top + right * offset
	if style == "dot" then
		entry.Drift = right * (sideSign * 0.25) + Vector3.new(0, NUMBER_RISE * 0.55, 0)
	else
		local reach = NUMBER_SIDE * (if style == "crit" then 1.5 else 1) * (0.6 + math.random() * 0.5)
		entry.Drift = right * (sideSign * reach) + Vector3.new(0, NUMBER_RISE * (if style == "crit" then 1.15 else 1), 0)
	end
	entry.Style = style
	entry.Life = if style == "dot" then DOT_LIFE elseif style == "crit" then NUMBER_LIFE + 0.2 else NUMBER_LIFE
	entry.MergeWindow = if style == "dot" then DOT_MERGE else MERGE_WINDOW
	entry.Label.TextStrokeColor3 = if style == "crit" then COLORS.CritStroke else COLORS.Stroke
	entry.BornAt = now
	entry.PoppedAt = now
	entry.BaseSize = size
	entry.InitSize = size
	entry.Dim = dim
	entry.Amount = amount
	entry.Prefix = prefix or ""
	entry.Suffix = suffix or ""
	entry.Key = key
	entry.Target = target
	entry.Label.TextColor3 = color
	entry.Label.TextTransparency = dim
	entry.Label.TextStrokeTransparency = math.min(dim + 0.1, 0.8)
	entry.Billboard.Size = UDim2.fromOffset(math.round(150 * size), math.round(40 * size))
	entry.Anchor.WorldPosition = entry.Start
	entry.Scale.Scale = 0.3
	refreshText(entry)
	entry.Billboard.Enabled = true
	table.insert(active, entry)
	lastByKey[target] = lastByKey[target] or {}
	lastByKey[target][key] = entry
end

local function stepNumbers()
	if #active == 0 then
		return
	end
	local now = os.clock()
	local i = 1
	while i <= #active do
		local entry = active[i]
		local age = now - entry.BornAt
		local life = entry.Life
		if age >= life then
			table.remove(active, i)
			release(entry)
			continue
		end
		-- pop: from small to an overshoot in 0.07 s, settling by 0.16 s; a merged hit re-pops it from full size.
		-- Crits overshoot harder; DoT ticks only nudge.
		local sinceHit = now - entry.PoppedAt
		local style = entry.Style
		local overshoot = if style == "crit" then 0.6 elseif style == "dot" then 0.12 else 0.3
		local pop = 1
		if entry.PoppedAt == entry.BornAt then
			if sinceHit < 0.07 then
				pop = 0.3 + (0.7 + overshoot) * (sinceHit / 0.07)
			elseif sinceHit < 0.16 then
				pop = 1 + overshoot - overshoot * ((sinceHit - 0.07) / 0.09)
			end
		elseif sinceHit < 0.12 then
			pop = 1 + (if style == "dot" then 0.12 else 0.25) * math.sin(sinceHit / 0.12 * math.pi)
		end
		entry.Scale.Scale = pop * math.clamp(entry.BaseSize / entry.InitSize, 1, 1.4)
		-- the arc: sideways eases out, height rises fast then settles back a little (peak ~70% through)
		local u = age / life
		local side = 1 - (1 - u) * (1 - u)
		local lift = if style == "dot" then side else 2.4 * u - 1.7 * u * u
		local drift = entry.Drift
		entry.Anchor.WorldPosition = entry.Start + Vector3.new(drift.X * side, drift.Y * lift, drift.Z * side)
		-- fade at the end
		local fadeStart = life - NUMBER_FADE
		local base = entry.Dim
		if age > fadeStart then
			local f = (age - fadeStart) / NUMBER_FADE
			entry.Label.TextTransparency = base + (1 - base) * f
			entry.Label.TextStrokeTransparency = math.min(base + 0.1, 0.8) + (1 - math.min(base + 0.1, 0.8)) * f
		end
		i += 1
	end
end

-- ------------------------------------------------------------------ impact sparks (pooled)
-- Thin Neon slivers flung from the hit point along the hit, fading as they fly. A fixed pool (SPARK_CAP by quality),
-- reused round-robin: an AoE that hits twenty mobs recycles the oldest slivers instead of creating parts.

type Spark = { Part: BasePart, From: Vector3, Dir: Vector3, Travel: number, Born: number, Life: number, Length: number, Live: boolean }
local sparks: { Spark } = {}
local sparkNext = 1
local sparkFolder: Folder? = nil
local sparkLive = 0
local HIDDEN = CFrame.new(0, -10000, 0)

local function sparkPart(): BasePart
	local part = Instance.new("Part")
	part.Name = "ImpactSpark"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Size = Vector3.new(0.14, 0.14, 1)
	part.CFrame = HIDDEN
	part.Transparency = 1
	part.Parent = sparkFolder
	return part
end

-- count slivers of `color` from `position`, flung along `direction` (a cone; nil = all round, upward-biased).
local function impactSparks(position: Vector3, color: Color3, count: number, reach: number, direction: Vector3?)
	if not sparkFolder then
		return
	end
	local cap = SPARK_CAP[quality()] or 90
	if count <= 0 or cap <= 0 then
		return
	end
	local now = os.clock()
	local flat = if direction and direction.Magnitude > 1e-3 then Vector3.new(direction.X, 0, direction.Z) else nil
	flat = if flat and flat.Magnitude > 1e-3 then flat.Unit else nil
	local hot = color:Lerp(Color3.new(1, 1, 1), 0.3)
	for _ = 1, count do
		if sparkNext > cap then
			sparkNext = 1
		end
		local spark = sparks[sparkNext]
		if not spark then
			spark = { Part = sparkPart(), From = position, Dir = Vector3.yAxis, Travel = 1, Born = 0, Life = 0.2, Length = 1, Live = false }
			sparks[sparkNext] = spark
		end
		sparkNext += 1
		local dir: Vector3
		if flat then
			local yaw = (math.random() - 0.5) * math.rad(80)
			local d = CFrame.Angles(0, yaw, 0):VectorToWorldSpace(flat)
			dir = (d + Vector3.new(0, 0.25 + math.random() * 0.6, 0)).Unit
		else
			local a = math.random() * math.pi * 2
			dir = Vector3.new(math.cos(a), 0.4 + math.random() * 0.8, math.sin(a)).Unit
		end
		if not spark.Live then
			sparkLive += 1
		end
		spark.Live = true
		spark.From = position
		spark.Dir = dir
		spark.Travel = reach * (0.55 + math.random() * 0.6)
		spark.Born = now
		spark.Life = 0.16 + math.random() * 0.1
		spark.Length = 0.7 + math.random() * 0.7
		spark.Part.Color = if math.random() < 0.35 then hot else color
	end
end

local sparkParts: { BasePart } = {}
local sparkFrames: { CFrame } = {}
local function stepSparks()
	if sparkLive <= 0 then
		return
	end
	table.clear(sparkParts)
	table.clear(sparkFrames)
	local now = os.clock()
	for _, spark in sparks do
		if spark.Live then
			local u = (now - spark.Born) / spark.Life
			if u >= 1 then
				spark.Live = false
				sparkLive -= 1
				spark.Part.Transparency = 1
				table.insert(sparkParts, spark.Part)
				table.insert(sparkFrames, HIDDEN)
			else
				local e = 1 - (1 - u) * (1 - u)
				local at = spark.From + spark.Dir * spark.Travel * e
				local length = spark.Length * (1 - u * 0.7)
				spark.Part.Size = Vector3.new(0.14, 0.14, length)
				spark.Part.Transparency = u * u
				table.insert(sparkParts, spark.Part)
				table.insert(sparkFrames, CFrame.lookAt(at, at + spark.Dir))
			end
		end
	end
	if #sparkParts > 0 then
		workspace:BulkMoveTo(sparkParts, sparkFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- The colour of a hit's sparks: the ability's own colour (its "damage type"), kept saturated; gold for crits.
local function hitColor(abilityId: any, crit: boolean): Color3
	if crit then
		return COLORS.Crit
	end
	local definition = type(abilityId) == "string" and AbilityDefinitions[abilityId]
	local color = if definition and typeof(definition.Color) == "Color3" then definition.Color else COLORS.Own
	local h, sat, v = color:ToHSV()
	return Color3.fromHSV(h, math.clamp(sat * 1.1, 0, 0.85), math.clamp(v, 0.7, 0.95))
end

-- ------------------------------------------------------------------ hurt vignette

local vignette: { Frame } = {}
local vignetteTween: { Tween } = {}

local function buildVignette()
	if not playerGui then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "CombatFeel"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 5
	gui.Parent = playerGui
	-- four edge strips fading toward the middle (UIGradient transparency)
	local sides = {
		{ Size = UDim2.new(1, 0, 0.22, 0), Position = UDim2.fromScale(0, 0), Rotation = 90 },
		{ Size = UDim2.new(1, 0, 0.22, 0), Position = UDim2.fromScale(0, 0.78), Rotation = -90 },
		{ Size = UDim2.new(0.16, 0, 1, 0), Position = UDim2.fromScale(0, 0), Rotation = 0 },
		{ Size = UDim2.new(0.16, 0, 1, 0), Position = UDim2.fromScale(0.84, 0), Rotation = 180 },
	}
	for _, side in sides do
		local frame = Instance.new("Frame")
		frame.BorderSizePixel = 0
		frame.BackgroundColor3 = Color3.fromRGB(200, 20, 30)
		frame.BackgroundTransparency = 1
		frame.Size = side.Size
		frame.Position = side.Position
		frame.Active = false
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = side.Rotation
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		})
		gradient.Parent = frame
		frame.Parent = gui
		table.insert(vignette, frame)
	end
end

local function hurtFlash(strength: number)
	for i, frame in vignette do
		if vignetteTween[i] then
			vignetteTween[i]:Cancel()
		end
		frame.BackgroundTransparency = math.clamp(1 - strength, 0.35, 0.9)
		local tween = TweenService:Create(frame, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 })
		vignetteTween[i] = tween
		tween:Play()
	end
end

-- ------------------------------------------------------------------ combat events

local function onDamage(data)
	local target = data.Target
	if typeof(target) ~= "Instance" or not target:IsA("Model") or not target.Parent then
		return
	end
	local amount = tonumber(data.Amount) or 0
	local absorbed = tonumber(data.Absorbed) or 0
	local dealt = math.max(amount - absorbed, 0)
	local source = data.Source
	local own = isOwnSource(source)
	local isSelf = target == player.Character
	local maxHealth = numberAttr(target, "MaxHealth", 100)
	local health = numberAttr(target, "Health", 1)
	local lethal = health <= 0 and dealt > 0
	-- data.Crit: a gear critical strike (Pantheon Online, CombatService.HitCrit) always reads as a big hit
	local big = own and (data.Crit == true or dealt >= BIG_HIT or lethal or (dealt >= maxHealth * 0.3 and maxHealth >= 150))
	local showNumbers = numbersEnabled and player:GetAttribute("DamageNumbers") ~= false

	if showNumbers then
		if dealt > 0 and data.Dot == true and (own or isSelf) then
			-- a burn / poison tick: one running number per target and ability
			local key = "dot:" .. tostring(data.AbilityId or "")
			showNumber(target, key, dealt, if isSelf then COLORS.Taken else COLORS.Dot, 0.6, 0.15, nil, nil, "dot")
		elseif dealt > 0 and data.Dot == true then
			showNumber(target, "dot:other", dealt, COLORS.Other, 0.5, 0.45, nil, nil, "dot")
		elseif dealt > 0 then
			if isSelf then
				showNumber(target, "taken", dealt, COLORS.Taken, 0.85, 0)
			elseif own then
				local size = math.clamp(0.9 + dealt / 90, 0.9, 1.3)
				-- AoE declutter: past the first few numbers of one sweep, the rest come in smaller
				local clock = os.clock()
				if clock - aoeAt > AOE_WINDOW then
					aoeAt, aoeCount = clock, 0
				end
				aoeCount += 1
				local shrink = if aoeCount > AOE_FULL then AOE_SHRINK else 1
				if data.Crit == true then
					showNumber(target, "own", dealt, COLORS.Crit, (math.max(size, 1.3) + 0.3) * shrink, 0, nil, "!", "crit")
				elseif big then
					showNumber(target, "own", dealt, COLORS.OwnBig, (math.max(size, 1.25) + 0.15) * shrink, 0, nil, "!")
				else
					showNumber(target, "own", dealt, COLORS.Own, size * shrink, 0)
				end
			else
				showNumber(target, "other", dealt, COLORS.Other, 0.62, 0.35)
			end
		end
		if absorbed > 0 and (own or isSelf) then
			showNumber(target, "absorb", absorbed, COLORS.Absorb, 0.7, 0.15)
		end
	end

	local sourceRoot = rootOf(source)
	local targetRoot = rootOf(target)
	local direction = if sourceRoot and targetRoot then targetRoot.Position - sourceRoot.Position else nil
	if isSelf and dealt > 0 then
		local fraction = dealt / math.max(maxHealth, 1)
		if data.Dot ~= true then
			shake(math.clamp(fraction * 2, 0.1, 0.45), 0.2)
		end
		hurtFlash(math.clamp(0.25 + fraction * 2, 0.3, 0.65))
	elseif own and dealt > 0 then
		local crit = data.Crit == true
		if data.Dot ~= true and targetRoot then
			-- impact sparks along the hit, in the ability's colour; more for heavier hits
			local count = if crit then 7 elseif lethal or big then 5 else 3
			local at = targetRoot.Position + Vector3.new(0, 0.6, 0)
			local flat = if direction then Vector3.new(direction.X, 0, direction.Z) else nil
			if flat and flat.Magnitude > 1e-3 then
				at -= flat.Unit * math.min(numberAttr(target, "HitboxRadius", 1.5) * 0.6, 2)
			end
			impactSparks(at, hitColor(data.AbilityId, crit), count, if crit then 4.5 elseif big then 3.6 else 2.6, direction)
		end
		if lethal then
			hitStop(target, HITSTOP_KILL, direction, 1)
			shake(0.12, 0.12, direction)
		elseif crit then
			hitStop(target, HITSTOP_CRIT, direction, 1)
			shake(0.16, 0.12, direction)
			startle(if targetRoot then targetRoot.Position else nil, 26)
		elseif big then
			hitStop(target, HITSTOP_BIG, direction, 0.8)
			shake(0.1, 0.1, direction)
			startle(if targetRoot then targetRoot.Position else nil, 22)
		elseif data.Dot ~= true then
			hitStop(target, 0, direction, 0.35) -- the flinch (a DoT tick does not knock)
		end
	end
end

local function onHeal(data)
	local target = data.Target
	if not numbersEnabled or player:GetAttribute("DamageNumbers") == false then
		return
	end
	if typeof(target) ~= "Instance" or not target:IsA("Model") or not target.Parent then
		return
	end
	local amount = tonumber(data.Amount) or 0
	if amount <= 0 then
		return
	end
	local mine = target == player.Character or isOwnSource(data.Source)
	if not mine and isMob(target) then
		return -- (polish step 8) a mob's regen / leash reset is not news: no green numbers over enemies
	end
	showNumber(target, "heal", amount, COLORS.Heal, if mine then 0.8 else 0.55, if mine then 0 else 0.35, "+")
end

-- Kill bursts are small coloured pops: a translucent core (never a white bloom blob), a floor star and sparks, plus a
-- shockwave for elites / bosses. In an AoE wipe only the first KILL_BURSTS per KILL_WINDOW get the full burst.
local burstTimes: { number } = {}
local function killBurst(position: Vector3, color: Color3, scale: number, wave: boolean)
	local floor = floorBelow(position)
	local center = floor + Vector3.new(0, 1.6 * math.min(scale, 2), 0)
	local now = os.clock()
	for i = #burstTimes, 1, -1 do
		if now - burstTimes[i] > KILL_WINDOW then
			table.remove(burstTimes, i)
		end
	end
	local full = wave or #burstTimes < (if quality() == "Low" then 2 else KILL_BURSTS)
	if not full then
		impactSparks(center, color, 3, 3 * scale, nil)
		return
	end
	table.insert(burstTimes, now)
	local core = color:Lerp(Color3.new(1, 1, 1), 0.25)
	fxSafe(function()
		local part = ToonFx.Part({
			Name = "KillCore",
			Shape = Enum.PartType.Ball,
			Color = core,
			Transparency = 0.45,
			Size = Vector3.one * 0.6,
			Position = center,
		})
		local size = 2.2 * math.min(scale, 2.2)
		TweenService:Create(part, TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.one * size }):Play()
		task.delay(0.07, function()
			if part.Parent then
				TweenService:Create(part, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Size = Vector3.one * 0.1, Transparency = 1 }):Play()
			end
		end)
		Debris:AddItem(part, 0.25)
	end)
	fxSafe(ToonFx.Starburst, floor + Vector3.new(0, 0.15, 0), color, 3.2 * scale, 0.24, 8)
	impactSparks(center, color, math.round(5 * math.min(scale, 2)), 4.5 * scale, nil)
	if wave then
		fxSafe(ToonFx.Shockwave, floor + Vector3.new(0, 0.1, 0), color, 10 * scale, 0.4)
	end
end

local function onDeath(data)
	local target = data.Target
	if typeof(target) ~= "Instance" or not isMob(target) then
		return
	end
	local position = data.Position
	if typeof(position) ~= "Vector3" then
		local root = rootOf(target)
		position = root and root.Position
	end
	if typeof(position) ~= "Vector3" then
		return
	end
	local boss = target:GetAttribute("Boss") == true
	local elite = target:GetAttribute("Elite")
	elite = elite ~= nil and elite ~= false and elite ~= ""
	local own = isOwnSource(data.Killer)
	local scale = math.clamp(numberAttr(target, "HitboxRadius", 1.5) / 1.5, 0.8, 3)
	local color = if boss then COLORS.Boss elseif elite then COLORS.Elite elseif own then COLORS.Kill else Color3.fromRGB(235, 225, 210)
	killBurst(position, color, if own then scale else scale * 0.8, boss or elite)
	startle(position, if boss then 60 elseif elite then 40 else 28)
	if boss then
		shake(0.7, 0.6)
	elseif elite then
		shake(0.3, 0.28)
	end
end

-- ------------------------------------------------------------------ trials events

local pendingSlams: { [number]: thread } = {}

local function distanceToMe(position: Vector3): number
	local root = rootOf(player.Character)
	if not root then
		return math.huge
	end
	local d = root.Position - position
	return Vector2.new(d.X, d.Z).Magnitude
end

local function onTelegraph(data)
	local id = data.Id
	if data.Cancel then
		local thread = if typeof(id) == "number" then pendingSlams[id] else nil
		if thread then
			pendingSlams[id] = nil
			pcall(task.cancel, thread)
		end
		return
	end
	local danger = data.Danger
	if danger ~= "Boss" and danger ~= "Elite" then
		return
	end
	local position = data.Position
	if typeof(position) ~= "Vector3" then
		return
	end
	local duration = tonumber(data.Duration) or 0
	local at = tonumber(data.At)
	local delay = duration
	if at then
		delay = math.max(at + duration - workspace:GetServerTimeNow(), 0)
	end
	local reach = (tonumber(data.Radius) or tonumber(data.Length) or 10) + 25
	local thread = task.delay(math.min(delay, 6), function()
		if typeof(id) == "number" then
			pendingSlams[id] = nil
		end
		local distance = distanceToMe(position)
		if distance > reach then
			return
		end
		local falloff = 1 - math.clamp(distance / reach, 0, 1) * 0.6
		startle(position, reach)
		if danger == "Boss" then
			shake(0.6 * falloff, 0.32)
		else
			shake(0.25 * falloff, 0.2)
		end
	end)
	if typeof(id) == "number" then
		pendingSlams[id] = thread
	end
end

local function onMobFx(data)
	local model = data.Model
	if typeof(model) ~= "Instance" then
		return
	end
	if data.Kind == "Special" and data.Phase ~= nil and model:GetAttribute("Boss") == true then
		shake(0.35, 0.5)
	end
end

local function coinBurst(from: Vector3, count: number)
	local character = player.Character
	local root = rootOf(character)
	for k = 1, count do
		local coin = ToonFx.Part({
			Name = "Obol",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Neon,
			Color = COLORS.Obol,
			Size = Vector3.new(0.18, 0.9, 0.9),
			CFrame = CFrame.new(from + Vector3.new(0, 1, 0)) * CFrame.Angles(0, math.random() * 6.28, math.rad(90)),
		})
		local up = from + Vector3.new((math.random() - 0.5) * 3, 3 + math.random() * 1.5, (math.random() - 0.5) * 3)
		local t1 = 0.18 + math.random() * 0.06
		TweenService:Create(coin, TweenInfo.new(t1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			CFrame = CFrame.new(up) * CFrame.Angles(math.random() * 6.28, 0, math.rad(90)),
		}):Play()
		task.delay(t1 + k * 0.03, function()
			if not coin.Parent then
				return
			end
			local goal = if root and root.Parent then root.Position + Vector3.new(0, 1.5, 0) else up + Vector3.new(0, 3, 0)
			TweenService:Create(coin, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				CFrame = CFrame.new(goal),
				Size = Vector3.new(0.05, 0.3, 0.3),
			}):Play()
		end)
		Debris:AddItem(coin, t1 + k * 0.03 + 0.25)
	end
end

local lastObols: number? = nil

local function onRunState(data)
	local obols = data.Obols
	local mine = if type(obols) == "table" then (obols[player.UserId] or obols[tostring(player.UserId)]) else nil
	mine = tonumber(mine)
	if data.Phase == "Ended" then
		lastObols = nil
		return
	end
	if mine then
		if lastObols and mine > lastObols then
			local character = player.Character
			if character and character.Parent and player:GetAttribute("DamageNumbers") ~= false then
				showNumber(character, "obols", mine - lastObols, COLORS.Obol, 0.8, 0, "+", " obols")
			end
		end
		lastObols = mine
	end
end

local function onReward(data)
	local position = data.Position
	if typeof(position) ~= "Vector3" then
		return
	end
	if data.Kind == "Obols" and data.Drop then
		local amount = tonumber(data.Amount) or 1
		fxSafe(coinBurst, position, math.clamp(math.round(amount / 2), 2, 6))
	else
		local color = if data.Kind == "Obols" then COLORS.Obol elseif data.Kind == "Heal" then COLORS.Heal else Color3.fromRGB(255, 240, 200)
		local floor = floorBelow(position)
		fxSafe(ToonFx.Starburst, floor + Vector3.new(0, 0.15, 0), color, 5, 0.35, 12)
		fxSafe(ToonFx.Shockwave, floor + Vector3.new(0, 0.1, 0), color, 9, 0.45)
	end
end

-- ------------------------------------------------------------------ start

local function enableNumbers()
	-- Take over EffectsController's numbers only when it lets us switch them off (no doubles).
	local module = Controllers:FindFirstChild("EffectsController")
	if module and module:IsA("ModuleScript") then
		local ok, effects = pcall(require, module)
		if ok and type(effects) == "table" and type(effects.SetDamageNumbers) == "function" then
			local switched = pcall(effects.SetDamageNumbers, false)
			numbersEnabled = switched
		end
	end
	if not numbersEnabled and player:GetAttribute("FeelDamageNumbers") == true then
		numbersEnabled = true -- testing override (both sets will show)
	end
end

local function guard(name: string, fn: (any) -> ())
	return function(data)
		if type(data) ~= "table" then
			return
		end
		local ok, err = pcall(fn, data)
		if not ok then
			warn(`[CombatFeel] {name}: {err}`)
		end
	end
end

function CombatFeelController.Start()
	playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	enableNumbers()
	buildVignette()

	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local combatEvent = remotes:WaitForChild("CombatEvent")
	local handlers = {
		Damage = guard("Damage", onDamage),
		Heal = guard("Heal", onHeal),
		Death = guard("Death", onDeath),
	}
	combatEvent.OnClientEvent:Connect(function(kind, data)
		local handler = handlers[kind]
		if handler then
			handler(data)
		end
	end)

	local trialHandlers = {
		Telegraph = guard("Telegraph", onTelegraph),
		MobFx = guard("MobFx", onMobFx),
		RunState = guard("RunState", onRunState),
		Reward = guard("Reward", onReward),
		RunEnd = guard("RunEnd", function()
			lastObols = nil
		end),
	}
	task.spawn(function()
		-- TrialService creates the remote at server start; it may not exist in an older server
		local trialEvent = remotes:WaitForChild("TrialEvent", 30)
		if trialEvent and trialEvent:IsA("RemoteEvent") then
			trialEvent.OnClientEvent:Connect(function(kind, data)
				local handler = trialHandlers[kind]
				if handler then
					handler(data)
				end
			end)
		end
	end)

	local sparkHolder = Instance.new("Folder")
	sparkHolder.Name = "ImpactSparks"
	sparkHolder.Parent = workspace
	sparkFolder = sparkHolder
	RunService.RenderStepped:Connect(function()
		local ok, err = pcall(stepNumbers)
		if not ok then
			warn("[CombatFeel] numbers:", err)
		end
		local okSparks, errSparks = pcall(stepSparks)
		if not okSparks then
			warn("[CombatFeel] sparks:", errSparks)
		end
	end)
	player.CharacterAdded:Connect(function()
		table.clear(lastByKey)
	end)
end

return CombatFeelController
