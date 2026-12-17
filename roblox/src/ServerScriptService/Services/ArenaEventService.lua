-- Round events in the arena (Config.ArenaEvents), started by MatchService's VS AI mode when a round's fight
-- begins (the ranked flow keeps its round timer and has none of this):
--   The centre orb: OrbSpawnTime after FIGHT a neutral combatant (TeamId "Neutral", ChampionId "CenterOrb",
--     attribute Objective) appears over the arena centre (SummonService). Every ability can hit it like an
--     enemy; it never moves, takes no wounds and cannot be petrified. Whoever lands the killing blow (or else
--     the last hit) wins it for their team: each living member gets OrbMaxHealth of lost MaxHealth back
--     (CombatService.RestoreMaxHealth), then OrbHeal health. OrbRespawnTime after it breaks, a fresh orb
--     appears again, for as long as the round runs.
--   The storm (Shared.Storm): StormStartTime after FIGHT the safe circle closes in on the centre over
--     StormCloseTime and stays at StormEndRadius. A round fighter continuously outside it for StormDelay takes
--     a tick, then one every StormTickInterval while it stays out (stepping back in resets the timer). A tick
--     deals StormDamage (AbilityId "Storm") and lowers MaxHealth by StormMaxHealthLoss for the rest of the
--     round (on top of wounds; Health is clamped to it). MaxHealth reaching 0 kills, credited to nobody. The
--     orb's restore can give storm losses back too, never above BaseMaxHealth.
-- MatchService sends Storm and the orb's model in its MatchState. Clients also hear
-- Remotes.ArenaEvent (kind, data): "OrbSpawned" { Position, Orb } / "OrbDestroyed" { TeamId, Position } /
-- "StormClosing" {}, sent to the round's audience (the match's players and spectators).
--
-- The arena: the orb stands where the Studio map's centre Monolith was. Start moves the Monolith (and its
-- MonolithCore) out of Workspace.Arena into ServerStorage.ArenaStash and lays a flat orb dais in its place
-- (Workspace.ArenaEvents), matching the Godot arena (OrbDais / OrbDaisInlay). The storm's look is the
-- client's (ArenaEventController).
-- (The Godot build's arena_event_service.gd.)

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local Storm = require(ReplicatedStorage.Shared.Storm)
local CombatService = require(script.Parent.CombatService)
local SummonService = require(script.Parent.SummonService)
local ForcedMovementService = require(script.Parent.ForcedMovementService)

local ArenaEvent = ReplicatedStorage.Remotes.ArenaEvent

local ORB_TEAM = "Neutral"

local ArenaEventService = {}

-- The running round's storm (Shared.Storm's table), or nil with no round running. Read it fresh each time
-- (it is replaced, not mutated); BotService steers by it.
ArenaEventService.Storm = nil :: Storm.StormData?
-- Server time the next orb appears (only meaningful while a round runs).
ArenaEventService.OrbSpawnsAt = 0
-- Whether this round's first orb has appeared.
ArenaEventService.OrbSpawned = false
-- (teamId) -> (): the orb was destroyed and credited to teamId ("" if nobody could be credited).
ArenaEventService.ClaimedListeners = {} :: { (string) -> () }
-- () -> (): the orb appeared or went (the match state changed).
ArenaEventService.ChangedListeners = {} :: { () -> () }
-- Per fighter this round: { Ticks, MaxHealthLost } (tests; cleared when a round starts).
ArenaEventService.StormLog = {} :: { [Model]: { Ticks: number, MaxHealthLost: number } }

local settings = Config.ArenaEvents
local token = 0
local roundCombatants: (() -> { Model })? = nil
local roundAudience: (() -> { Player })? = nil
local orb: Model? = nil
local orbHome = Vector3.zero
local lastHitTeam = ""
local outside: { [Model]: number } = {} -- server time of a fighter's next storm tick while it stays outside

local function now(): number
	return workspace:GetServerTimeNow()
end

local function fire(kind: string, data: { [string]: any })
	if roundAudience then
		for _, player in roundAudience() do
			if player.Parent then
				ArenaEvent:FireClient(player, kind, data)
			end
		end
	else
		ArenaEvent:FireAllClients(kind, data)
	end
end

local function notifyChanged()
	for _, fn in ArenaEventService.ChangedListeners do
		task.spawn(fn)
	end
end

local function fighters(): { Model }
	return if roundCombatants then roundCombatants() else {}
end

local function rootOf(model: Model): BasePart?
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- The orb while it stands, else nil.
function ArenaEventService.LiveOrb(): Model?
	local current = orb
	if current and current.Parent and CombatService.IsAlive(current) then
		return current
	end
	return nil
end

function ArenaEventService.GetStorm(): Storm.StormData?
	return ArenaEventService.Storm
end

local function removeOrb()
	local current = orb
	orb = nil
	lastHitTeam = ""
	if current then
		SummonService.Despawn(current)
	end
end

local function spawnOrb()
	removeOrb()
	local centre = Config.Arena.Center
	local model = SummonService.Spawn({
		Name = "Arcane Orb",
		TeamId = ORB_TEAM,
		ChampionId = "CenterOrb",
		Position = centre,
		Facing = -Vector3.zAxis,
		MaxHealth = settings.OrbHealth,
		Wounds = false,
		MoveSpeed = 0,
		Height = settings.OrbHeight,
	})
	model:SetAttribute("Objective", true)
	orb = model
	ArenaEventService.OrbSpawned = true
	local root = rootOf(model)
	orbHome = if root then root.Position else Vector3.new(centre.X, Config.Arena.FloorY + settings.OrbHeight, centre.Z)
	fire("OrbSpawned", { Position = orbHome, Orb = model })
	notifyChanged()
end

-- Starts the orb and storm timers for a round whose fight began at `startedAt` (server time).
-- `combatants` returns the round's fighters (storm damage, the orb's reward); `audience` the players who hear
-- ArenaEvent (nil: everyone).
function ArenaEventService.StartRound(startedAt: number, combatants: () -> { Model }, audience: (() -> { Player })?)
	ArenaEventService.StopRound()
	local current = token
	roundCombatants = combatants
	roundAudience = audience
	table.clear(ArenaEventService.StormLog)
	ArenaEventService.OrbSpawnsAt = startedAt + settings.OrbSpawnTime
	local storm: Storm.StormData = table.freeze({
		StartsAt = startedAt + settings.StormStartTime,
		ClosedAt = startedAt + settings.StormStartTime + settings.StormCloseTime,
		StartRadius = settings.StormStartRadius,
		EndRadius = settings.StormEndRadius,
		Centre = Config.Arena.Center,
	})
	ArenaEventService.Storm = storm
	task.delay(math.max(ArenaEventService.OrbSpawnsAt - now(), 0), function()
		if token == current then
			spawnOrb()
		end
	end)
	task.delay(math.max(storm.StartsAt - now(), 0), function()
		if token == current then
			fire("StormClosing", {})
		end
	end)
end

-- Ends the round's events: removes the orb and the storm.
function ArenaEventService.StopRound()
	token += 1
	roundCombatants = nil
	ArenaEventService.Storm = nil
	ArenaEventService.OrbSpawned = false
	table.clear(outside)
	removeOrb()
	-- the audience stays until the next StartRound so a late OrbDestroyed still reaches the same players
end

local function onDamaged(target: Model, _amount: number, source: Model?, _abilityId: string?)
	if target ~= orb or source == nil then
		return
	end
	local record = CombatService.Get(source)
	if record and record.TeamId ~= ORB_TEAM then
		lastHitTeam = record.TeamId
	end
end

local function onDied(victim: Model, killer: Model?)
	local dead = orb
	if dead == nil or victim ~= dead then
		return
	end
	local team = lastHitTeam
	local killerRecord = CombatService.Get(killer)
	if killerRecord and killerRecord.TeamId ~= ORB_TEAM then
		team = killerRecord.TeamId
	end
	if team ~= "" then
		for _, member in fighters() do
			local record = CombatService.Get(member)
			if record and record.Alive and record.TeamId == team then
				CombatService.RestoreMaxHealth(member, settings.OrbMaxHealth)
				CombatService.Heal(nil, member, settings.OrbHeal)
			end
		end
	end
	fire("OrbDestroyed", { TeamId = team, Position = orbHome })
	for _, fn in ArenaEventService.ClaimedListeners do
		task.spawn(fn, team)
	end
	local current = token
	task.delay(0.2, function()
		if token == current and orb == dead then
			removeOrb()
			notifyChanged()
		end
	end)
	-- the next orb
	ArenaEventService.OrbSpawnsAt = now() + settings.OrbRespawnTime
	task.delay(settings.OrbRespawnTime, function()
		if token == current and (orb == nil or orb == dead) then
			spawnOrb()
		end
	end)
end

-- One storm tick: StormDamage, then StormMaxHealthLoss off MaxHealth (Health clamped to it; 0 kills).
local function stormTick(model: Model)
	local entry = ArenaEventService.StormLog[model]
	if not entry then
		entry = { Ticks = 0, MaxHealthLost = 0 }
		ArenaEventService.StormLog[model] = entry
	end
	entry.Ticks += 1
	CombatService.ApplyDamage({
		Target = model,
		Amount = settings.StormDamage,
		Source = nil,
		AbilityId = "Storm",
		DamageType = CombatTypes.DamageType.Magic,
	})
	if not CombatService.IsAlive(model) then
		return
	end
	local maxHealth = model:GetAttribute("MaxHealth") or 0
	local lowered = math.max(maxHealth - settings.StormMaxHealthLoss, 0)
	entry.MaxHealthLost += maxHealth - lowered
	model:SetAttribute("MaxHealth", lowered)
	if lowered <= 0 then
		CombatService.Kill(model, nil)
	elseif (model:GetAttribute("Health") or 0) > lowered then
		model:SetAttribute("Health", lowered)
	end
end

-- Every frame: keeps the orb in place and burns everyone outside the storm.
local function tick()
	local standing = ArenaEventService.LiveOrb()
	if standing then
		-- the orb never moves (pulls and knockbacks may try)
		local root = rootOf(standing)
		if root then
			local drift = root.Position - orbHome
			if Vector2.new(drift.X, drift.Z).Magnitude > 0.05 then
				ForcedMovementService.Stop(standing)
				root.CFrame = CFrame.new(orbHome) * root.CFrame.Rotation
			end
		end
	end
	local storm = ArenaEventService.Storm
	if not storm then
		return
	end
	local t = now()
	local phase = Storm.Phase(storm, t)
	if phase == "" or phase == "Waiting" then
		return
	end
	for _, model in fighters() do
		local root = rootOf(model)
		if not root or not CombatService.IsAlive(model) or not Storm.IsOutside(storm, root.Position, t) then
			outside[model] = nil -- back inside (or gone): the delay starts over
			continue
		end
		local due = outside[model]
		if due == nil then
			outside[model] = t + settings.StormDelay
		elseif t >= due then
			outside[model] = due + settings.StormTickInterval
			stormTick(model)
		end
	end
end

-- The Godot arena has a flat orb dais at the centre where the Studio map still has the Monolith (solid, and
-- in the orb's way): stash the Monolith and lay the dais.
local function prepareArena()
	local arena = workspace:FindFirstChild("Arena")
	if arena then
		local stash = ServerStorage:FindFirstChild("ArenaStash")
		for _, path in { { "Collision", "Monolith" }, { "Decor", "MonolithCore" } } do
			local folder = arena:FindFirstChild(path[1])
			local part = folder and folder:FindFirstChild(path[2])
			if part then
				if not stash then
					stash = Instance.new("Folder")
					stash.Name = "ArenaStash"
					stash.Parent = ServerStorage
				end
				part.Parent = stash
			end
		end
	end
	if workspace:FindFirstChild("ArenaEvents") then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "ArenaEvents"
	local centre = Config.Arena.Center
	local floorY = Config.Arena.FloorY
	local function disc(name: string, diameter: number, thickness: number, color: Color3, material: Enum.Material)
		local part = Instance.new("Part")
		part.Name = name
		part.Shape = Enum.PartType.Cylinder
		part.Size = Vector3.new(thickness, diameter, diameter)
		-- a cylinder's axis is its X: stand it on end so it lies flat on the floor
		part.CFrame = CFrame.new(centre.X, floorY + thickness / 2, centre.Z) * CFrame.Angles(0, 0, math.pi / 2)
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Color = color
		part.Material = material
		part.Parent = folder
	end
	disc("OrbDais", 7, 0.02, Color3.fromRGB(68, 68, 72), Enum.Material.Marble)
	disc("OrbDaisInlay", 3.2, 0.035, Color3.fromRGB(150, 110, 255), Enum.Material.Neon)
	folder.Parent = workspace
end

function ArenaEventService.Start()
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.DiedListeners, onDied)
	prepareArena()
	RunService.Heartbeat:Connect(tick)
end

return ArenaEventService
