-- Target bodies ("dummies") and Studio test tooling. Dummies are ordinary combatants, so they
-- exercise the exact same damage, team and status rules as players.
--   * SpawnBot: MatchService fills empty match slots in Studio (Config.Debug.FillMatchWithBots).
--   * Practice dummies: the practice range's respawning stations (StartPractice / StopPractice,
--     driven by PracticeService while anyone is practising). Shooters cast at practising players,
--     brawlers cast at the ally dummies, so there is incoming fire to dodge and allies to keep alive.
--   * ServerStorage.DebugCommand: Studio-only hook for test tooling (Config.Debug.CommandHook);
--     other services can add commands with RegisterDebugCommand.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local AbilityService = require(script.Parent.AbilityService)
local ProjectileService = require(script.Parent.ProjectileService)
local MovementValidationService = require(script.Parent.MovementValidationService)
local ForcedMovementService = require(script.Parent.ForcedMovementService)
local LagCompensation = require(script.Parent.LagCompensation)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

local CHAMPION_ID = "TrainingDummy"

-- Practice range stations. Position is an offset from Config.Practice.Center, Facing a planar look
-- direction. Behavior: nil stands still; Strafe walks back and forth along Strafe; Shooter casts
-- Attack at the nearest practising player within Reach it can see; Brawler casts Attack at the
-- nearest ally dummy within Reach. Interval is the seconds between attacks (jittered).
local PRACTICE_SPECS = {
	{ Name = "Target Dummy", TeamId = "B", Position = Vector3.new(-36, 0, -12), Facing = Vector3.xAxis },
	{ Name = "Strafing Dummy", TeamId = "B", Position = Vector3.new(-25, 0, -2), Facing = Vector3.xAxis, Strafe = Vector3.new(0, 0, 8) },
	{ Name = "Heavy Dummy", TeamId = "B", Position = Vector3.new(-36, 0, 9), Facing = Vector3.xAxis, MaxHealth = 2000 },
	{ Name = "Shooter Dummy", TeamId = "B", Position = Vector3.new(20, 0, -24), Facing = Vector3.zAxis, Behavior = "Shooter", Attack = "ArcaneBolt", Interval = 1.6, Reach = 48 },
	{ Name = "Shooter Dummy", TeamId = "B", Position = Vector3.new(34, 0, -24), Facing = Vector3.zAxis, Behavior = "Shooter", Attack = "ArcaneBolt", Interval = 1.6, Reach = 48 },
	{ Name = "Ally Dummy", TeamId = "A", Position = Vector3.new(29, 0, 14), Facing = Vector3.xAxis, MaxHealth = 300 },
	{ Name = "Ally Dummy", TeamId = "A", Position = Vector3.new(38, 0, 23), Facing = Vector3.xAxis, MaxHealth = 300 },
	{ Name = "Brawler Dummy", TeamId = "B", Position = Vector3.new(32.5, 0, 14), Facing = -Vector3.xAxis, Behavior = "Brawler", Attack = "KorrinJab", Interval = 1.4, Reach = 7 },
	{ Name = "Brawler Dummy", TeamId = "B", Position = Vector3.new(41.5, 0, 23), Facing = -Vector3.xAxis, Behavior = "Brawler", Attack = "KorrinJab", Interval = 1.4, Reach = 7 },
}

local TEAM_COLORS = {
	A = Color3.fromRGB(70, 140, 220),
	B = Color3.fromRGB(220, 110, 60),
}

local TrainingService = {}

local specByModel: { [Model]: any } = {} -- practice dummies only; match bots never respawn
local practiceGeneration = 0 -- bumped on every start/stop so stale respawns and behaviours end
local practiceActive = false
local extraCommands: { [string]: (...any) -> any } = {}

-- The practice session's scoreboard per practising player, since the range opened (CombatService
-- StatListeners); sent to everyone once a second as "PracticeStats", shaped like a match's scoreboard with
-- a single "round" (the session).
local STAT_KEYS = { "Damage", "Objective", "Healing", "Shielding", "Disable", "Disables" }
local sessionStats: { [Player]: { [string]: number } } = {}

local function blankStats(): { [string]: number }
	local stats = {}
	for _, key in STAT_KEYS do
		stats[key] = 0
	end
	return stats
end

-- Rounded for the wire (Disable to a tenth of a second, the rest whole), with Protection = Healing + Shielding.
local function roundedStats(stats: { [string]: number }): { [string]: number }
	local out = {}
	for _, key in STAT_KEYS do
		local value = stats[key] or 0
		out[key] = if key == "Disable" then math.round(value * 10) / 10 else math.round(value)
	end
	out.Protection = out.Healing + out.Shielding
	return out
end

local function onStat(source: Model, stat: string, amount: number, _target: Model?)
	if not practiceActive then
		return
	end
	local player = Players:GetPlayerFromCharacter(source)
	if not player or player:GetAttribute("Practicing") ~= true then
		return
	end
	local stats = sessionStats[player]
	if not stats then
		stats = blankStats()
		sessionStats[player] = stats
	end
	stats[stat] = (stats[stat] or 0) + amount
end

-- The session scoreboard: { Mode, Round, Phase, Participants = { { Name, TeamId, Slot, ChampionId, IsBot,
-- Player, Alive, Stats = { Rounds = { stats }, Total = stats } } } }.
function TrainingService.GetPracticeStats()
	local roster = {}
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("Practicing") == true then
			local stats = roundedStats(sessionStats[player] or blankStats())
			table.insert(roster, {
				Name = player.DisplayName,
				TeamId = "A",
				Slot = #roster + 1,
				ChampionId = player:GetAttribute("ChampionId"),
				IsBot = false,
				Player = player,
				Alive = true,
				Stats = { Rounds = { stats }, Total = table.clone(stats) },
			})
		end
	end
	return { Mode = "Practice", Round = 1, Phase = "Practice", Participants = roster }
end

local function getFolder(name: string): Folder
	local folder = workspace:FindFirstChild(name)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = name
		folder.Parent = workspace
	end
	return folder :: Folder
end

local function buildDummy(spec): Model
	local description = Instance.new("HumanoidDescription")
	local color = TEAM_COLORS[spec.TeamId]
	description.HeadColor = Color3.fromRGB(200, 200, 205)
	description.TorsoColor = color
	description.LeftArmColor = color
	description.RightArmColor = color
	description.LeftLegColor = Color3.fromRGB(60, 60, 70)
	description.RightLegColor = Color3.fromRGB(60, 60, 70)

	local model = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	model.Name = spec.Name
	return model
end

-- Builds, places and registers a dummy. `facing` is a planar look direction.
local function spawnBody(spec, parent: Instance, facing: Vector3): Model
	local model = buildDummy(spec)
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	-- Arena combatants never trip or ragdoll; knockback is applied explicitly by abilities.
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	local height = Config.Arena.FloorY + humanoid.HipHeight + root.Size.Y / 2
	local position = Vector3.new(spec.Position.X, height, spec.Position.Z)
	model:PivotTo(CFrame.lookAt(position, position + facing))
	model.Parent = parent
	root:SetNetworkOwner(nil)

	local champion = ChampionDefinitions[CHAMPION_ID]
	CombatService.Register(model, { TeamId = spec.TeamId, ChampionId = CHAMPION_ID, MaxHealth = spec.MaxHealth or champion.MaxHealth })
	CharacterStateService.SetBaseMoveSpeed(model, champion.MoveSpeed)

	if spec.Strafe then
		task.spawn(function()
			local sign = 1
			while CombatService.IsAlive(model) do
				humanoid:MoveTo(position + spec.Strafe * sign)
				humanoid.MoveToFinished:Wait()
				sign = -sign
			end
		end)
	end
	return model
end

-- The nearest living enemy of `model` within `reach` that `accepts`, or nil.
local function nearestEnemy(model: Model, reach: number, accepts: (any) -> boolean): Model?
	local me = CombatService.Get(model)
	if not me then
		return nil
	end
	local best, bestDistance = nil, reach
	for other, combatant in CombatService.GetCombatants() do
		if combatant.Alive and combatant.TeamId ~= me.TeamId and accepts(combatant) then
			local distance = Vector3.new(combatant.Root.Position.X - me.Root.Position.X, 0, combatant.Root.Position.Z - me.Root.Position.Z).Magnitude
			if distance <= bestDistance then
				best, bestDistance = other, distance
			end
		end
	end
	return best
end

local function pickTarget(model: Model, spec): Model?
	if spec.Behavior == "Shooter" then
		-- Line of sight at projectile flight height, so cover walls and pillars really block it.
		local height = Config.Arena.FloorY + Config.Combat.ProjectileHeight
		local origin = (model:FindFirstChild("HumanoidRootPart") :: BasePart).Position
		local from = Vector3.new(origin.X, height, origin.Z)
		return nearestEnemy(model, spec.Reach, function(combatant)
			local at = combatant.Root.Position
			return combatant.Player ~= nil and not ArenaQuery.IsBlocked(from, Vector3.new(at.X, height, at.Z))
		end)
	end
	return nearestEnemy(model, spec.Reach, function(combatant)
		return combatant.Player == nil
	end)
end

-- Turns to face and casts spec.Attack at a target every spec.Interval (jittered) while alive.
local function runAttacks(model: Model, spec, generation: number)
	task.spawn(function()
		while true do
			task.wait(spec.Interval * (0.8 + 0.4 * math.random()))
			if generation ~= practiceGeneration or not model.Parent or not CombatService.IsAlive(model) then
				return
			end
			local target = pickTarget(model, spec)
			local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
			local targetRoot = target and target:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root and targetRoot then
				local aim = Vector3.new(targetRoot.Position.X, root.Position.Y, targetRoot.Position.Z)
				root.CFrame = CFrame.lookAt(root.Position, aim)
				local ok, err = pcall(AbilityService.ForceCast, model, spec.Attack, targetRoot.Position)
				if not ok then
					warn(`{model.Name} could not cast {spec.Attack}: {err}`)
				end
			end
		end
	end)
end

local function spawnPracticeDummy(spec)
	local placed = table.clone(spec)
	placed.Position = Config.Practice.Center + spec.Position
	local model = spawnBody(placed, getFolder("PracticeDummies"), spec.Facing)
	specByModel[model] = spec
	if spec.Behavior then
		runAttacks(model, spec, practiceGeneration)
	end
end

-- Fills the practice range's stations (no-op if they are up).
function TrainingService.StartPractice()
	if practiceActive then
		return
	end
	practiceActive = true
	practiceGeneration += 1
	table.clear(sessionStats)
	for _, spec in PRACTICE_SPECS do
		spawnPracticeDummy(spec)
	end
	local generation = practiceGeneration
	task.spawn(function()
		while true do
			task.wait(1)
			if generation ~= practiceGeneration then
				return
			end
			CombatEvent:FireAllClients("PracticeStats", TrainingService.GetPracticeStats())
		end
	end)
end

-- Removes every practice dummy.
function TrainingService.StopPractice()
	if not practiceActive then
		return
	end
	practiceActive = false
	practiceGeneration += 1
	for model in specByModel do
		ProjectileService.CancelOwnedBy(model)
		model:Destroy()
	end
	table.clear(specByModel)
end

-- Spawns a stationary target bot for a match slot at `position`, facing `facing`.
function TrainingService.SpawnBot(name: string, teamId: string, position: Vector3, facing: Vector3): Model
	return spawnBody({ Name = name, TeamId = teamId, Position = position }, getFolder("MatchBots"), facing)
end

-- Adds a command to the Studio debug hook (no-op outside Studio).
function TrainingService.RegisterDebugCommand(name: string, handler: (...any) -> any)
	extraCommands[name] = handler
end

local function findCombatant(name: string): Model?
	for model in CombatService.GetCombatants() do
		if model.Name == name then
			return model
		end
	end
	return nil
end

-- Lag compensation probe: where the combatant `name` is now and was `ago` seconds ago, and a player's rewind.
TrainingService.RegisterDebugCommand("Rewind", function(name: string, ago: number, playerName: string?)
	local model = findCombatant(name)
	local player = playerName and Players:FindFirstChild(playerName) :: Player?
	return {
		Now = model and CombatService.Get(model).Root.Position,
		Then = model and LagCompensation.PositionAt(model, ago),
		RoundTrip = LagCompensation.RoundTrip(player),
		Rewind = LagCompensation.RewindFor(player),
	}
end)

-- Studio-only test hook: ServerStorage.DebugCommand:Invoke(command, targetName, ...).
-- Lets Studio test tooling drive the live services (module requires from the command bar get a
-- separate module instance, so they cannot observe or mutate game state).
local function createDebugHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DebugCommand"
	hook.OnInvoke = function(command: string, targetName: string?, ...)
		local extra = extraCommands[command]
		if extra then
			return extra(targetName, ...)
		end
		if command == "Stats" then
			local stats = AbilityService.GetStats()
			stats.ActiveProjectiles = ProjectileService.GetActiveCount()
			return stats
		elseif command == "ForceCast" then
			-- targetName casts abilityId at the combatant named aimAt.
			local abilityId, aimAt = ...
			local caster = findCombatant(targetName or "")
			local aimModel = findCombatant(aimAt or "")
			if not caster or not aimModel then
				return `no combatant named {targetName} or {aimAt}`
			end
			AbilityService.ForceCast(caster, abilityId, (aimModel :: any).HumanoidRootPart.Position)
			return true
		elseif command == "SetChampion" then
			-- targetName is a player name; respawns them as the given champion.
			local player = Players:FindFirstChild(targetName or "") :: Player?
			local championId = ...
			if not player or not ChampionDefinitions[championId] then
				return `bad player or champion {championId}`
			end
			player:SetAttribute("ChampionId", championId)
			player:LoadCharacter()
			return true
		end
		local model = targetName and findCombatant(targetName)
		if not model then
			return `no combatant named {targetName}`
		end
		if command == "ApplyStatus" then
			return CombatService.ApplyStatus(nil, model, ...)
		elseif command == "Damage" then
			return CombatService.ApplyDamage({ Target = model, Amount = (...) })
		elseif command == "Shield" then
			CombatService.AddShield(model, ...)
			return true
		elseif command == "Kill" then
			CombatService.Kill(model, nil)
			return true
		elseif command == "Push" then
			local direction, distance, duration = ...
			ForcedMovementService.Push(model, direction, distance, duration)
			return true
		elseif command == "Teleport" then
			local position: Vector3 = ...
			local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
			local target = CFrame.new(position.X, root.Position.Y, position.Z) * root.CFrame.Rotation
			if Players:GetPlayerFromCharacter(model) then
				MovementValidationService.Teleport(model, target)
			else
				model:PivotTo(target)
			end
			return true
		elseif command == "ProjectileBurst" then
			-- Fires `count` projectiles from `model` in a fan toward +X (stress / multi-hit testing).
			local count, damage = ...
			local origin = (model:FindFirstChild("HumanoidRootPart") :: BasePart).Position
			for i = 1, count do
				local angle = math.rad((i / count - 0.5) * 120)
				ProjectileService.Fire({
					Owner = model,
					AbilityId = "ArcaneBolt",
					Origin = origin,
					Direction = Vector3.new(math.cos(angle), 0, math.sin(angle)),
					Speed = 40,
					Radius = 0.6,
					Range = 60,
					Affects = "Enemies",
					OnHit = function(target)
						CombatService.ApplyDamage({ Target = target, Source = model, Amount = damage, AbilityId = "ArcaneBolt" })
					end,
				})
			end
			return count
		end
		return `unknown command {command}`
	end
	hook.Parent = ServerStorage
end

function TrainingService.Start()
	table.insert(CombatService.StatListeners, onStat)
	Players.PlayerRemoving:Connect(function(player)
		sessionStats[player] = nil
	end)

	-- Fallen practice dummies come back at their station.
	CombatService.Died:Connect(function(model)
		local spec = specByModel[model]
		if not spec then
			return
		end
		specByModel[model] = nil
		local generation = practiceGeneration
		task.delay(Config.Practice.RespawnDelay, function()
			model:Destroy()
			if generation == practiceGeneration then
				spawnPracticeDummy(spec)
			end
		end)
	end)

	if RunService:IsStudio() and Config.Debug.CommandHook then
		createDebugHook()
	end
end

return TrainingService
