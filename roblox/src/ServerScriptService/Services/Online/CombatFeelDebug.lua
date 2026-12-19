-- Studio debug commands for the combat feel and telegraphs (ONLINE.md "Combat feel and telegraphs"). Server only;
-- registers with TrainingService.RegisterDebugCommand (ServerStorage.DebugCommand:Invoke(command, ...), Studio only).
-- Nothing here runs outside the debug hook.
--
--   "Telegraphs" (playerName?, danger?)        draws one of each shape (Circle, Cone, Line, Ring) round the player's
--                                              hero, 2 s wind-ups, no damage. danger: "Mob" (default) | "Elite" | "Boss"
--   "Feel" (playerName?, kind, count?)          plays a client moment (CombatFeelOnline): multi | massacre | elite |
--                                              boss | crit (sets the player attribute DebugFeel)
--   "FeelSwarm" (playerName?, count?, kind?, mobId?)   spawns `count` (default 6) one-hit world mobs in a ring round the
--                                              hero to test the multi-kill banner; kind "elite" / "boss" spawns one
--                                              elite / boss instead (one-hit too: the kill cam). They swing at you,
--                                              so their telegraphs show as well. healthMult (5th, optional): their
--                                              health multiplier instead of one-hit (e.g. 1 = normal health, for
--                                              damage-number and AoE frame-time tests). damageMult (6th, optional):
--                                              their damage multiplier (default 0.2; 0.01 keeps a test hero alive).
--
-- API: CombatFeelDebug.Start() (Main.server.lua).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CombatFeelDebug = {}

local Services = script.Parent.Parent
local started = false
local nextId = 2 ^ 30 -- well clear of MobService's telegraph ids

local function playerOf(name: string?): Player?
	if type(name) == "string" then
		local found = Players:FindFirstChild(name)
		if found and found:IsA("Player") then
			return found
		end
	end
	return Players:GetPlayers()[1]
end

local function rootOf(player: Player?): BasePart?
	local character = player and player.Character
	local root = character and (character.PrimaryPart or character:FindFirstChild("HumanoidRootPart"))
	return if root and root:IsA("BasePart") then root else nil
end

local function floorUnder(player: Player, root: BasePart): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character :: Instance }
	local hit = workspace:Raycast(root.Position, Vector3.new(0, -50, 0), params)
	return if hit then hit.Position else root.Position - Vector3.new(0, 3, 0)
end

local function trialEvent(): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("TrialEvent")
	return if remote and remote:IsA("RemoteEvent") then remote else nil
end

local function telegraphs(playerName: string?, dangerLevel: string?)
	local player = playerOf(playerName)
	local root = rootOf(player)
	local remote = trialEvent()
	if not player or not root or not remote then
		return "no hero / remote"
	end
	local floor = floorUnder(player, root)
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
	local right = Vector3.new(-look.Z, 0, look.X)
	local danger = if dangerLevel == "Elite" or dangerLevel == "Boss" then dangerLevel else "Mob"
	local shapes = {
		{ Shape = "Circle", Position = floor + look * 14, Radius = 5 },
		{ Shape = "Cone", Position = floor + right * 12, Direction = look, Radius = 9, Angle = 90 },
		{ Shape = "Line", Position = floor - right * 12, Direction = look, Length = 18, Width = 4 },
		{ Shape = "Ring", Position = floor - look * 16, Radius = 8, Width = 3 },
	}
	for _, data in shapes do
		nextId += 1
		data.Id = nextId
		data.Direction = data.Direction or look
		data.Duration = 2
		data.Danger = danger
		data.At = workspace:GetServerTimeNow()
		remote:FireClient(player, "Telegraph", data)
	end
	return `drew 4 {danger} telegraphs`
end

local function feel(playerName: string?, kind: string?, count: number?)
	local player = playerOf(playerName)
	if not player then
		return "no player"
	end
	player:SetAttribute("DebugFeel", `{kind or "multi"}:{if count then tostring(count) else ""}:{os.clock()}`)
	return true
end

local function swarm(playerName: string?, count: number?, kind: string?, mobId: string?, healthMult: number?, damageMult: number?)
	local player = playerOf(playerName)
	local root = rootOf(player)
	if not player or not root then
		return "no hero"
	end
	local mobService = require(Services:WaitForChild("Trials"):WaitForChild("MobService")) :: any
	local Mobs = require(ReplicatedStorage.Shared.Trials.Mobs) :: any
	local id = if type(mobId) == "string" and Mobs.Defs[mobId] then mobId else "sand_wraith"
	local floor = floorUnder(player, root)
	local region = { Center = floor, HalfSizeX = 70, HalfSizeZ = 70, FloorY = floor.Y }
	local opts: any = {
		Region = region,
		World = true,
		Level = player:GetAttribute("OnlineLevel") or 1,
		HealthMult = if type(healthMult) == "number" and healthMult > 0 then healthMult else 0.001, -- one hit by default
		DamageMult = if type(damageMult) == "number" and damageMult >= 0 then damageMult else 0.2,
		Leash = { Center = floor, Radius = 60 },
	}
	local n = math.clamp(tonumber(count) or 6, 1, 20)
	if kind == "elite" then
		n = 1
		for affix in Mobs.Affixes do
			if affix ~= "Shielded" then -- a shield would soak the one hit
				opts.Elite = affix
				break
			end
		end
	elseif kind == "boss" then
		n = 1
		opts.Boss = true
	end
	local spawned = 0
	for i = 1, n do
		local angle = (i / n) * math.pi * 2
		local at = floor + Vector3.new(math.cos(angle) * 7, 0, math.sin(angle) * 7)
		local ok, model = pcall(mobService.Spawn, id, at, opts)
		if ok and typeof(model) == "Instance" then
			spawned += 1
		else
			warn("[CombatFeelDebug] spawn failed:", model)
		end
	end
	return `spawned {spawned} {id}`
end

function CombatFeelDebug.Start()
	if started then
		return
	end
	started = true
	local ok, training = pcall(require, Services:WaitForChild("TrainingService"))
	if not ok or type(training) ~= "table" or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	training.RegisterDebugCommand("Telegraphs", telegraphs)
	training.RegisterDebugCommand("Feel", feel)
	training.RegisterDebugCommand("FeelSwarm", swarm)
end

return CombatFeelDebug
