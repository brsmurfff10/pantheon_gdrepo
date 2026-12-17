-- Bront's kit, rebuilt from Roblox primitives in the house style (the Godot build plays Blender exports,
-- pantheon/scripts/client/fx/champions/bront_fx.gd; the beats, timings and colours follow it).
-- Forged iron: steel-grey bands, white-hot edges, amber sparks, tan arena dust, chunky rocks.
--   LMB  ConeStrike #1 overhead chop (a blade arc + the floor bite), #2 heavy sweep; hits get a hot core and sparks
--   RMB  ProjectileSpawned: a spinning axe moved along the projectile; ProjectileEnded: hit -> impact + the axe
--        drops, countered -> knocked back, else the axe bites the floor at a slant
--   Q    CounterStarted (Hold): riveted iron plates riding in front of him + a guard glow for the stance;
--        Countered: a ping (shots) / a block burst (melee)
--   E    Dash: brace (dust kicked back, sparks), then the rush wake along the path + a bow wave riding him;
--        Damage: the contact hit; StatusApplied Stunned not caused by the Bulwark: the wall slam + stun stars
--   R    TeamShield: war-cry shockwaves scaled to the radius, a glow on him + each ally as the wave reaches them
--   SPACE Dash: the launch + meteor tail on the way down; LeapStarted: the ring of rock teeth at the landing
--        (timed to the air time); LeapLanded: crater + shockwaves
--   Snared (the axe) / Slowed (the leap) from Bront: chains round the feet loosening link by link.
-- Not ported: the leap's visual height arc on the body (Godot lifts the drawn body; Roblox characters are
-- physical, so the leap stays on the floor and the meteor rides the body).
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local BrontFx = {}

local player = Players.LocalPlayer
local rng = Random.new()

local UP = Vector3.yAxis
local AXE_H = 3.4 -- studs above the floor the axe flies at
local FRONT = 2.04 -- the bulwark plates' reach in front of him
local STEEL = Color3.new(0.82, 0.86, 0.92)
local AMBER = Color3.new(1, 0.6, 0.16)
local MOLTEN = Color3.fromRGB(255, 165, 55)
local IRON = Color3.fromRGB(78, 72, 76)
local IRON_DARK = Color3.fromRGB(34, 30, 32)
local IRON_LIGHT = Color3.fromRGB(124, 116, 118)
local DUST = Color3.fromRGB(125, 100, 72)
local WHITE = Color3.new(1, 1, 1)
local TINY = Vector3.one * 0.05

local function floorY(): number
	return Config.Arena.FloorY
end

local function ground(p: Vector3, lift: number?): Vector3
	return Vector3.new(p.X, floorY() + (lift or 0), p.Z)
end

local function flat(v: Vector3?): Vector3
	if not v then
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

local function isBront(model: any): boolean
	return typeof(model) == "Instance" and model:GetAttribute("ChampionId") == "Bront"
end

local function facingOf(root: BasePart): Vector3
	return flat(root.CFrame.LookVector)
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
	tween(p, time, { Transparency = 1 })
	Debris:AddItem(p, time)
end

local function flash(model: any, color: Color3)
	if typeof(model) == "Instance" and model:IsA("Model") and model.Parent then
		HighlightController.Flash(model, color)
	end
end

-- A flat disc on the floor.
local function disk(at: Vector3, radius: number, color: Color3, transparency: number): Part
	return part({
		Name = "BrontDisk",
		Shape = Enum.PartType.Cylinder,
		Color = color,
		Transparency = transparency,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
	})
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

-- ----------------------------------------------------------------------- LMB Cleaving Axe

local function hitBurst(target: Model, dir: Vector3, big: boolean)
	local root = rootOf(target)
	if not root then
		return
	end
	local at = root.Position + UP * 0.4
	ToonFx.Core(at, MOLTEN, if big then 2.6 else 1.8, 0.18)
	ToonFx.Sparks(at, AMBER, if big then 9 else 6, if big then 5 else 3.5, 0.3, dir, 40)
	if big then
		GlowFx.Impact(at, AMBER, 0.9, DUST)
	end
	flash(target, WHITE)
end

-- The overhead chop: the axe blade comes down in front of him and bites the floor.
local function chop(root: BasePart, dir: Vector3, range: number)
	local bite = ground(root.Position + dir * 3)
	local blade = part({
		Name = "BrontChop",
		Color = STEEL,
		Size = Vector3.new(0.25, 2.6, 1.1),
		CFrame = CFrame.lookAt(root.Position + UP * 3, root.Position + UP * 3 + dir),
	})
	local edge = part({ Name = "BrontChopEdge", Color = MOLTEN, Size = Vector3.new(0.3, 0.3, 1.2) })
	local start = os.clock()
	everyFrame(function()
		local t = math.clamp((os.clock() - start) / 0.1, 0, 1)
		if not blade.Parent then
			return false
		end
		-- swings from overhead (pointing up) down onto the bite point
		local pivot = (if root.Parent then root.Position else bite) + UP * 1.2
		local frame = CFrame.lookAt(pivot, pivot + dir) * CFrame.Angles(math.rad(80 - 170 * t), 0, 0)
		blade.CFrame = frame * CFrame.new(0, 1.9, 0)
		edge.CFrame = frame * CFrame.new(0, 3.2, 0)
		return t < 1
	end)
	task.delay(0.1, function()
		fadeOut(blade, 0.15)
		fadeOut(edge, 0.15)
		ToonFx.Starburst(ground(bite, 0.08), AMBER, 2.2, 0.3, 8)
		ToonFx.Rocks(ground(bite, 0.4), DUST, 4, 2.5, 0.6, floorY())
		ToonFx.Puffs(ground(bite, 0.5), DUST, 4, 1.8, 1.4, 0.55)
		local crack = disk(ground(bite, 0.04), 1.1, IRON_DARK, 0.2)
		task.delay(0.4, fadeOut, crack, 0.5)
	end)
	ToonFx.Slash(ground(root.Position, 1.4), dir, range * 0.8, 50, STEEL, 0.22)
end

local function coneStrike(data): boolean
	if data.AbilityId ~= "BrontCleaves" then
		return false
	end
	local step = math.clamp(data.ComboStep or 1, 1, 2)
	local dir = flat(data.Direction)
	local root = rootOf(data.Caster)
	local origin: Vector3 = if root then root.Position else data.Origin
	local range = data.Range or 7
	local angle = data.Angle or 110
	if step == 1 and root then
		chop(root, dir, range)
		shake(ground(origin) + dir * 3, 0.18, 0.15)
	else
		ToonFx.Slash(ground(origin, 1.2), dir, range, angle, AMBER, 0.32)
		GlowFx.Slash(ground(origin, 1.2), dir, range, angle, MOLTEN, DUST)
		ToonFx.Puffs(ground(origin + dir * range * 0.6, 0.5), DUST, 5, 2.2, 1.3, 0.5)
		shake(ground(origin) + dir * 3, 0.22, 0.18)
	end
	for _, target in data.Hits or {} do
		local targetRoot = rootOf(target)
		if targetRoot then
			hitBurst(target, flat(targetRoot.Position - origin), step == 2)
		end
	end
	return true
end

-- ----------------------------------------------------------------------- RMB Axe Throw

type Axe = { Parts: { BasePart }, Head: BasePart, Origin: Vector3, Direction: Vector3, Speed: number, Range: number, StartTime: number }
local axes: { [any]: Axe } = {}

-- The thrown axe: two iron blades with molten edges on a dark haft, spinning end over end, an amber trail.
local function newAxe(at: Vector3): Axe
	local head = part({ Name = "BrontAxeHaft", Material = Enum.Material.SmoothPlastic, Color = IRON_DARK, Size = Vector3.new(0.3, 2.2, 0.3) })
	local parts = { head }
	for _, side in { -1, 1 } do
		table.insert(parts, part({ Name = "BrontAxeBlade", Material = Enum.Material.SmoothPlastic, Color = if side < 0 then IRON else IRON_LIGHT, Size = Vector3.new(0.25, 1.0, 1.1) }))
		table.insert(parts, part({ Name = "BrontAxeEdge", Color = MOLTEN, Size = Vector3.new(0.3, 1.1, 0.18) }))
	end
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 1.0, 0)
	a0.Parent = head
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, 0.2, 0)
	a1.Parent = head
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(MOLTEN, AMBER)
	trail.Transparency = NumberSequence.new(0.2, 1)
	trail.Lifetime = 0.18
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.Parent = head
	for _, p in parts do
		p.CFrame = CFrame.new(at)
	end
	return { Parts = parts, Head = head, Origin = at, Direction = Vector3.zAxis, Speed = 1, Range = 1, StartTime = 0 }
end

local function placeAxe(axe: Axe, at: Vector3, dir: Vector3, spin: number)
	local frame = CFrame.lookAt(at, at + dir) * CFrame.Angles(-spin, 0, 0)
	axe.Head.CFrame = frame
	local k = 2
	for _, side in { -1, 1 } do
		-- blades on either face of the haft's top, their edges outward
		axe.Parts[k].CFrame = frame * CFrame.new(0, 0.7, side * 0.6)
		axe.Parts[k + 1].CFrame = frame * CFrame.new(0, 0.7, side * 1.2)
		k += 2
	end
end

local function axeSpawned(data): boolean
	if data.AbilityId ~= "AxeThrow" or not isBront(data.Owner) then
		return false
	end
	local dir = flat(data.Direction)
	local origin = ground(data.Origin, AXE_H)
	local axe = newAxe(origin)
	axe.Origin = origin
	axe.Direction = dir
	axe.Speed = data.Speed or 44.1
	axe.Range = data.Range or 32
	axe.StartTime = data.StartTime or workspace:GetServerTimeNow()
	placeAxe(axe, origin, dir, 0)
	axes[data.Id] = axe
	return true
end

local function dropAxe(axe: Axe, at: Vector3, dir: Vector3)
	-- the axe tumbles to the floor beside the target and fades
	local landing = ground(at + dir * 1.2, 0.4)
	local start = os.clock()
	everyFrame(function()
		local t = math.clamp((os.clock() - start) / 0.35, 0, 1)
		if not axe.Head.Parent then
			return false
		end
		local p = at:Lerp(landing, t) + UP * 2 * t * (1 - t)
		placeAxe(axe, p, dir, 8 + t * 6)
		return t < 1
	end)
	task.delay(0.6, function()
		for _, p in axe.Parts do
			fadeOut(p, 0.3)
		end
	end)
end

local function finishAxe(id: any, at: Vector3, reason: string?, target: any)
	local axe = axes[id]
	axes[id] = nil
	if not axe then
		return
	end
	local dir = axe.Direction
	local trail = axe.Head:FindFirstChildOfClass("Trail")
	if trail then
		trail.Enabled = false
	end
	if reason == "Hit" then
		local root = rootOf(target)
		local spot = if root then root.Position else at
		GlowFx.Impact(spot, AMBER, 1, DUST)
		ToonFx.Sparks(spot, MOLTEN, 8, 4, 0.3, dir, 45)
		flash(target, WHITE)
		dropAxe(axe, spot, dir)
	elseif reason == "Countered" then
		ToonFx.Sparks(at, STEEL, 6, 3, 0.25, -dir, 50)
		dropAxe(axe, at, -dir)
	elseif reason == "Cancelled" then
		for _, p in axe.Parts do
			p:Destroy()
		end
	else
		-- Wall / Obstacle / Expired: the axe bites the floor at a slant
		local bite = ground(at, 0.9)
		placeAxe(axe, bite, dir, math.rad(120))
		ToonFx.Rocks(ground(at, 0.3), DUST, 3, 1.6, 0.5, floorY())
		ToonFx.Puffs(ground(at, 0.4), DUST, 3, 1.2, 1, 0.45)
		task.delay(0.9, function()
			for _, p in axe.Parts do
				fadeOut(p, 0.3)
			end
		end)
	end
end

local function stepAxes()
	if next(axes) == nil then
		return
	end
	local now = workspace:GetServerTimeNow()
	for id, axe in axes do
		local elapsed = now - axe.StartTime
		local distance = math.clamp(axe.Speed * elapsed, 0, axe.Range)
		local at = axe.Origin + axe.Direction * distance
		placeAxe(axe, at, axe.Direction, elapsed * 22)
		if elapsed > axe.Range / math.max(axe.Speed, 0.01) + 2 then -- an end event lost: drop it
			finishAxe(id, at, "Expired", nil)
		end
	end
end

local function axeEnded(data): boolean
	if not axes[data.Id] then
		return false
	end
	finishAxe(data.Id, data.Position or axes[data.Id].Origin, data.Reason, data.Target)
	return true
end

-- ----------------------------------------------------------------------- Q Bulwark

type Guard = { Stop: () -> () }
local guards: { [Model]: Guard } = {}
local blocks: { [Model]: number } = {} -- attacker -> time a Bulwark block stunned them (not a wall slam)

local function bulwarkEnd(model: any)
	local guard = guards[model]
	if guard then
		guards[model] = nil
		guard.Stop()
	end
end

-- Riveted iron plates in a shallow arc in front of him, amber-rimmed, turning with his facing.
local function bulwark(data): boolean
	if data.AbilityId ~= "Bulwark" then
		return false
	end
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not caster then
		return true
	end
	bulwarkEnd(caster)
	if not root then
		return true
	end
	local plates, rims = {}, {}
	for i = 1, 5 do
		plates[i] = part({ Name = "BulwarkPlate", Material = Enum.Material.SmoothPlastic, Color = if i % 2 == 0 then IRON_LIGHT else IRON, Size = TINY })
		rims[i] = part({ Name = "BulwarkRim", Color = AMBER, Size = TINY })
	end
	HighlightController.SetGlow(caster, "BrontBulwark", AMBER, 0.85, AMBER)
	local born = os.clock()
	local stopped = false
	local function stop()
		if stopped then
			return
		end
		stopped = true
		HighlightController.SetGlow(caster, "BrontBulwark", nil)
		for i = 1, 5 do
			tween(plates[i], 0.18, { Size = TINY }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			tween(rims[i], 0.18, { Size = TINY }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			Debris:AddItem(plates[i], 0.2)
			Debris:AddItem(rims[i], 0.2)
		end
	end
	guards[caster] = { Stop = stop }
	local duration = math.max((data.Duration or 3) - 0.15, 0.2)
	everyFrame(function()
		if stopped then
			return false
		end
		if not root.Parent or os.clock() - born >= duration then
			if guards[caster] and guards[caster].Stop == stop then
				guards[caster] = nil
			end
			stop()
			return false
		end
		local grow = math.clamp((os.clock() - born) / 0.12, 0.1, 1)
		local base = CFrame.lookAt(root.Position, root.Position + facingOf(root))
		for i = 1, 5 do
			local yaw = math.rad(-50 + 25 * (i - 1))
			local frame = base * CFrame.Angles(0, -yaw, 0) * CFrame.new(0, 0.2, -FRONT * grow)
			plates[i].CFrame = frame
			plates[i].Size = Vector3.new(1.0 * grow, 3.6 * grow, 0.3)
			rims[i].CFrame = frame * CFrame.new(0, 1.8 * grow, 0)
			rims[i].Size = Vector3.new(1.05 * grow, 0.2, 0.34)
		end
		return true
	end)
	shake(ground(root.Position), 0.15, 0.15)
	return true
end

local function countered(data): boolean
	if data.AbilityId ~= "Bulwark" then
		return false
	end
	local me = rootOf(data.Target)
	if not me then
		return true
	end
	local attacker = rootOf(data.Attacker)
	local toward = flat(if attacker then attacker.Position - me.Position else me.CFrame.LookVector)
	local at = me.Position + toward * FRONT + UP * 0.4
	if data.Delivery == "Projectile" then
		-- a shot glances off: a small ping
		ToonFx.Core(at, AMBER, 1.2, 0.15)
		ToonFx.Sparks(at, STEEL, 5, 2.5, 0.25, toward, 50)
	else
		-- a melee blow meets the plates: a block burst, and the attacker reels (their stun is not a wall slam)
		GlowFx.Impact(at, AMBER, 0.9, DUST)
		ToonFx.Starburst(at, STEEL, 2, 0.25, 8)
		ToonFx.Sparks(at, MOLTEN, 8, 3.5, 0.3, toward, 55)
		shake(at, 0.2, 0.15)
		if typeof(data.Attacker) == "Instance" then
			blocks[data.Attacker] = os.clock()
		end
	end
	return true
end

-- ----------------------------------------------------------------------- E Charge

local charges: { [any]: { Dir: Vector3, Until: number } } = {}

local function charge(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	local from: Vector3 = data.From
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.22
	local duration = math.max(data.Duration or 0.44, 0.05)
	local dir = flat(to - from)
	if caster then
		charges[caster] = { Dir = dir, Until = os.clock() + startup + duration + 0.6 }
	end
	-- the lane for teammates (the caster's own client drew it on press)
	local EffectsController = require(Controllers.EffectsController)
	if caster ~= player.Character and EffectsController.SeesCastPreview(caster) then
		EffectsController.ChargeLane(caster, AbilityDefinitions.Charge, from, to, startup)
	end
	-- the brace: dust kicked back from his heels, sparks rising
	ToonFx.Puffs(ground(from - dir * 1.2, 0.4), DUST, 4, 1.4, 1.2, startup + 0.2)
	ToonFx.Sparks(ground(from, 1), AMBER, 5, 2.5, startup + 0.1, UP, 35)
	task.delay(startup, function()
		local travel = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
		if travel.Magnitude < 1 then
			return
		end
		-- the rush wake along the path
		GlowFx.Streak(ground(from, 1), ground(to, 1), AMBER, DUST)
		for i = 1, 5 do
			task.delay(duration * i / 5, function()
				ToonFx.Puffs(ground(from:Lerp(to, i / 5), 0.4), DUST, 2, 1.2, 1.1, 0.5)
			end)
		end
		-- the bow wave riding him: a chevron of hot iron in front
		if root then
			local arms = {}
			for _, side in { -1, 1 } do
				table.insert(arms, { Part = part({ Name = "BrontBow", Color = MOLTEN, Size = Vector3.new(0.3, 2.2, 2.4), Transparency = 0.2 }), Side = side })
			end
			local born = os.clock()
			everyFrame(function()
				local t = (os.clock() - born) / duration
				if t >= 1 or not root.Parent then
					for _, arm in arms do
						fadeOut(arm.Part, 0.15)
					end
					return false
				end
				local base = CFrame.lookAt(root.Position, root.Position + dir) * CFrame.new(0, -0.3, -1.6)
				for _, arm in arms do
					arm.Part.CFrame = base * CFrame.Angles(0, arm.Side * math.rad(35), 0) * CFrame.new(0, 0, 1.1)
				end
				return true
			end)
		end
	end)
end

local function chargeHit(data)
	if data.AbilityId ~= "Charge" then
		return
	end
	local root = rootOf(data.Target)
	if not root then
		return
	end
	local source = rootOf(data.Source)
	local entry = data.Source and charges[data.Source]
	local dir = if entry then entry.Dir elseif source then flat(root.Position - source.Position) else facingOf(root)
	GlowFx.Impact(root.Position, AMBER, 1.2, DUST)
	ToonFx.Starburst(ground(root.Position, 0.1), AMBER, 2.6, 0.3, 10)
	ToonFx.Sparks(root.Position, MOLTEN, 8, 4, 0.3, dir, 40)
	flash(data.Target, WHITE)
end

-- Stun stars: three hot iron diamonds circling the head.
local stuns: { [Model]: { Stop: () -> () } } = {}
local function stunned(target: Model, source: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local old = stuns[target]
	if old then
		old.Stop()
	end
	local stars = {}
	for i = 1, 3 do
		stars[i] = part({ Name = "BrontStunStar", Color = if i == 2 then STEEL else AMBER, Size = Vector3.one * 0.45 })
	end
	local born = os.clock()
	local done = false
	local function stop()
		if done then
			return
		end
		done = true
		if stuns[target] and stuns[target].Stop == stop then
			stuns[target] = nil
		end
		for _, star in stars do
			tween(star, 0.2, { Size = TINY })
			Debris:AddItem(star, 0.22)
		end
	end
	stuns[target] = { Stop = stop }
	everyFrame(function()
		if done then
			return false
		end
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			stop()
			return false
		end
		for i, star in stars do
			local a = age * 6 + (i - 1) * math.pi * 2 / 3
			star.CFrame = CFrame.new(root.Position + Vector3.new(math.cos(a) * 1.2, 3 + 0.15 * math.sin(age * 9 + i), math.sin(a) * 1.2))
				* CFrame.Angles(math.rad(45), a, math.rad(45))
		end
		return true
	end)
	-- not the Bulwark's stun: the charge drove them into a wall
	local blocked = os.clock() - (blocks[target] or -10) < 0.5
	local entry = charges[source]
	if not blocked and entry and os.clock() < entry.Until then
		local dir = entry.Dir
		local at = root.Position + dir * 0.9
		GlowFx.Impact(at, AMBER, 1.5, DUST)
		ToonFx.Starburst(at, MOLTEN, 3, 0.35, 10)
		ToonFx.Rocks(at, DUST, 6, 2.5, 0.7, floorY())
		ToonFx.Puffs(at, DUST, 5, 2, 1.4, 0.6)
		flash(target, WHITE)
		shake(ground(root.Position), 0.4, 0.25)
	end
end

-- Chains round the target's feet, loosening link by link over the snare.
local snares: { [Model]: { Stop: () -> () } } = {}
local function snared(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local old = snares[target]
	if old then
		old.Stop()
	end
	local COUNT = 10
	local links = {}
	for i = 1, COUNT do
		links[i] = part({
			Name = "BrontChain",
			Material = Enum.Material.SmoothPlastic,
			Color = if i % 2 == 0 then IRON_LIGHT else IRON,
			Size = Vector3.new(0.22, 0.32, 0.62),
		})
	end
	ToonFx.Puffs(ground(root.Position, 0.4), DUST, 4, 1.4, 1.1, 0.5)
	local born = os.clock()
	local done = false
	local fallen = 0
	local function stop()
		if done then
			return
		end
		done = true
		if snares[target] and snares[target].Stop == stop then
			snares[target] = nil
		end
		for _, link in links do
			if link.Parent then
				fadeOut(link, 0.2)
			end
		end
	end
	snares[target] = { Stop = stop }
	everyFrame(function()
		if done then
			return false
		end
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			stop()
			return false
		end
		-- the links drop away one by one as the snare loosens
		local loose = math.floor(age / duration * COUNT)
		while fallen < loose do
			fallen += 1
			local link = links[fallen]
			tween(link, 0.25, { CFrame = link.CFrame - UP * 0.6, Transparency = 1 })
			Debris:AddItem(link, 0.26)
		end
		local feet = ground(root.Position, 0.5)
		for i = fallen + 1, COUNT do
			local a = (i - 1) / COUNT * math.pi * 2 + age * 0.6
			local point = feet + Vector3.new(math.cos(a), 0.12 * math.sin(i * 1.7), math.sin(a)) * 1.5
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			links[i].CFrame = CFrame.lookAt(point, point + tangent) * CFrame.Angles(0, 0, if i % 2 == 0 then 0 else math.rad(90))
		end
		return true
	end)
end

-- ----------------------------------------------------------------------- R Iron Rally

local function rally(data): boolean
	if data.AbilityId ~= "IronRally" then
		return false
	end
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	if not root then
		return true
	end
	local radius = data.Radius or 12
	local centre = ground(root.Position, 0.1)
	ToonFx.Shockwave(centre, AMBER, radius * 2, 0.6, 0.9)
	task.delay(0.12, ToonFx.Shockwave, centre, STEEL, radius * 1.6, 0.5, 0.6)
	GlowFx.Nova(ground(root.Position, 1), AMBER, 4, DUST)
	shake(centre, 0.3, 0.25)
	local hold = math.max((data.Duration or 3) - 0.4, 0.3)
	for _, who in data.Targets or {} do
		local whoRoot = rootOf(who)
		if whoRoot then
			local isSelf = who == caster
			-- as the first wave reaches them (it expands over ~0.6 s, fast at first)
			local u = math.clamp(Vector3.new(whoRoot.Position.X - root.Position.X, 0, whoRoot.Position.Z - root.Position.Z).Magnitude / math.max(radius, 1), 0, 1)
			local delay = if isSelf then 0.05 else 0.07 + 0.6 * (1 - (1 - u) ^ 0.4)
			task.delay(delay, function()
				if not whoRoot.Parent then
					return
				end
				flash(who, AMBER)
				ToonFx.Core(whoRoot.Position + UP * 0.5, AMBER, 2, 0.25)
				HighlightController.SetGlow(who, "BrontRally", AMBER, 0.8, AMBER)
				local born = os.clock()
				everyFrame(function()
					local shield = who:GetAttribute("Shield")
					local broken = typeof(shield) == "number" and shield <= 0 and os.clock() - born > 0.3
					if os.clock() - born >= hold - delay or broken or not who.Parent then
						HighlightController.SetGlow(who, "BrontRally", nil)
						return false
					end
					return true
				end)
			end)
		end
	end
	return true
end

-- ----------------------------------------------------------------------- SPACE Mountain Leap

local leaps: { [any]: { Teeth: { BasePart }, Fill: BasePart?, Ring: { BasePart } } } = {}

local function leap(data)
	local caster: Model? = data.Caster
	local root = rootOf(caster)
	local from: Vector3 = data.From
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.05
	local duration = math.max(data.Duration or 0.9, 0.1)
	local dir = flat(to - from)
	task.delay(startup, function()
		-- the launch: a ring of dust and rock thrown up where he left the ground
		ToonFx.Shockwave(ground(from, 0.1), DUST, 6, 0.4, 0.7)
		ToonFx.Rocks(ground(from, 0.5), DUST, 5, 2.5, 0.6, floorY())
		ToonFx.Puffs(ground(from, 0.5), DUST, 5, 2, 1.4, 0.55)
	end)
	if not root then
		return
	end
	-- the meteor tail on the way down (the second half of the air time)
	local start = os.clock() + startup
	local nextPuff = 0
	everyFrame(function()
		local u = (os.clock() - start) / duration
		if u >= 1 or not root.Parent then
			return false
		end
		if u >= 0.55 and os.clock() >= nextPuff then
			nextPuff = os.clock() + 0.04
			local at = root.Position + UP * 1.5 - dir * 0.6
			ToonFx.Puff(at, if rng:NextNumber() < 0.5 then MOLTEN else AMBER, 1.2, 0.3, -dir * 2 + UP * 1.5)
		end
		return true
	end)
end

local function leapStarted(data): boolean
	if data.AbilityId ~= "BrontLeap" then
		return false
	end
	-- the landing ring, shown to everyone for the whole air time: rock teeth rising round the rim as the
	-- disc fills
	local at = ground(data.Position, 0.06)
	local radius = data.Radius or 7.8
	local duration = math.max((data.Duration or 0.95) - 0.05, 0.1)
	local ring = ToonFx.NewRing(math.clamp(math.floor(radius * 3), 20, 40), AMBER, 0.2)
	ToonFx.PlaceRing(ring, at, radius, 0.3)
	local base = disk(at, radius, AMBER, 0.8)
	local fill = disk(ground(data.Position, 0.08), 0.05, MOLTEN, 0.45)
	tween(fill, duration, { Size = Vector3.new(0.05, radius * 2, radius * 2) }, Enum.EasingStyle.Linear)
	local teeth = {}
	local COUNT = math.clamp(math.floor(radius * 1.4), 8, 14)
	for i = 1, COUNT do
		local a = (i - 1) / COUNT * math.pi * 2 + rng:NextNumber(-0.1, 0.1)
		local point = at + Vector3.new(math.cos(a), 0, math.sin(a)) * radius
		local height = rng:NextNumber(1.2, 2)
		local tooth = part({
			Name = "BrontTooth",
			Material = Enum.Material.SmoothPlastic,
			Color = if i % 2 == 0 then IRON_LIGHT else DUST,
			Size = Vector3.new(0.9, height, 0.9),
			CFrame = CFrame.new(point - UP * height / 2) * CFrame.Angles(rng:NextNumber(-0.3, 0.3), a, rng:NextNumber(-0.3, 0.3)),
		})
		-- each tooth rises over the air time, staggered round the ring
		local rise = duration * (0.3 + 0.6 * (i - 1) / COUNT)
		tween(tooth, rise, { CFrame = tooth.CFrame + UP * height * 0.85 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		table.insert(teeth, tooth)
	end
	for _, segment in ring do
		Debris:AddItem(segment, duration + 0.4)
	end
	Debris:AddItem(base, duration + 0.4)
	Debris:AddItem(fill, duration + 0.4)
	for _, tooth in teeth do
		Debris:AddItem(tooth, duration + 2)
	end
	if data.Caster then
		leaps[data.Caster] = { Teeth = teeth, Fill = fill, Ring = ring }
	end
	return true
end

local function leapLanded(data): boolean
	if data.AbilityId ~= "BrontLeap" then
		return false
	end
	local at = ground(data.Position, 0.1)
	local radius = data.Radius or 7.8
	ToonFx.Shockwave(at, AMBER, radius * 2, 0.5, 1)
	task.delay(0.08, ToonFx.Shockwave, at, STEEL, radius * 1.5, 0.45, 0.6)
	ToonFx.Rocks(ground(data.Position, 0.6), DUST, 10, radius * 0.8, 0.9, floorY())
	ToonFx.Puffs(ground(data.Position, 0.6), DUST, 8, radius * 0.5, 2, 0.8)
	GlowFx.Nova(ground(data.Position, 0.8), AMBER, radius * 0.6, DUST)
	ToonFx.Starburst(at, MOLTEN, radius * 0.7, 0.4, 12)
	-- the crater: a dark scorched disc that fades
	local crater = disk(ground(data.Position, 0.05), radius * 0.55, IRON_DARK, 0.25)
	task.delay(0.8, fadeOut, crater, 0.9)
	shake(at, 0.55, 0.35)
	local entry = data.Caster and leaps[data.Caster]
	if entry then
		leaps[data.Caster] = nil
		-- the teeth crumble back into the floor
		for _, tooth in entry.Teeth do
			if tooth.Parent then
				task.delay(rng:NextNumber(0.3, 0.7), function()
					if tooth.Parent then
						tween(tooth, 0.35, { CFrame = tooth.CFrame - UP * 2, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
					end
				end)
			end
		end
	end
	return true
end

-- ----------------------------------------------------------------------- events

function BrontFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	if kind == "ConeStrike" then
		return coneStrike(data)
	elseif kind == "ProjectileSpawned" then
		return axeSpawned(data)
	elseif kind == "ProjectileEnded" then
		return axeEnded(data)
	elseif kind == "CounterStarted" then
		if isBront(data.Caster) then
			return bulwark(data)
		end
	elseif kind == "CounterEnded" then
		if data.AbilityId == "Bulwark" then
			bulwarkEnd(data.Caster)
		end
		return false -- the generic handler still clears the caster's telegraphs
	elseif kind == "Countered" then
		return countered(data)
	elseif kind == "Dash" then
		if data.AbilityId == "Charge" then
			charge(data)
			return true
		elseif data.AbilityId == "BrontLeap" then
			leap(data)
			return true
		end
	elseif kind == "Damage" then
		chargeHit(data)
		return false -- the damage numbers still show
	elseif kind == "TeamShield" then
		return rally(data)
	elseif kind == "LeapStarted" then
		return leapStarted(data)
	elseif kind == "LeapLanded" then
		return leapLanded(data)
	elseif kind == "StatusApplied" then
		local source, target = data.Source, data.Target
		if isBront(source) and typeof(target) == "Instance" and target:IsA("Model") and target ~= source then
			if data.Status == "Stunned" then
				stunned(target, source, data.Duration or 0.75)
			elseif data.Status == "Snared" then
				snared(target, data.Duration or 1.5)
			elseif data.Status == "Slowed" and (data.Duration or 0) >= 1 then
				-- the leap's fading snare (not a refreshed tick slow)
				snared(target, data.Duration or 2)
			end
		end
		return false -- the status label still floats up
	elseif kind == "Death" then
		local target = data.Target
		if target then
			if stuns[target] then
				stuns[target].Stop()
			end
			if snares[target] then
				snares[target].Stop()
			end
			bulwarkEnd(target)
			leaps[target] = nil
			charges[target] = nil
		end
		return false
	end
	return false
end

function BrontFx.Start()
	RunService:BindToRenderStep("BrontFx", Enum.RenderPriority.Camera.Value + 5, function(dt: number)
		stepAxes()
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

return BrontFx
