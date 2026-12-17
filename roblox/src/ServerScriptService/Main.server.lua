--!strict
-- Server entry point: starts services in dependency order. Services without a Start
-- (CombatService, CharacterStateService, CooldownService, ForcedMovementService, ...) are
-- loaded on demand by the services that require them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Services = script.Parent:WaitForChild("Services")

-- Trials of the Pantheon: Workspace.Trials (rooms and mobs; ArenaQuery and MobService expect it) and the
-- TrialEvent / TrialAction remotes exist before any service starts, so nothing waiting on them can hang.
if not workspace:FindFirstChild("Trials") then
	local trials = Instance.new("Folder")
	trials.Name = "Trials"
	trials.Parent = workspace
end
local remotes = ReplicatedStorage:WaitForChild("Remotes")
-- Pantheon Online (ONLINE.md): Workspace.World holds the zones; OnlineEvent / OnlineAction are its remotes.
if not workspace:FindFirstChild("World") then
	local world = Instance.new("Folder")
	world.Name = "World"
	world.Parent = workspace
end
for _, name in { "TrialEvent", "TrialAction", "OnlineEvent", "OnlineAction" } do
	if not remotes:FindFirstChild(name) then
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = remotes
	end
end

local START_ORDER = {
	"TeamService",
	"MovementValidationService",
	"LagCompensation",
	"ProjectileService",
	"AbilityService",
	"CharacterService",
	"TrainingService",
	"PracticeService",
	"RatingService",
	"SettingsService",
	"BotService",
	"ArenaEventService",
	"MatchService",
	"Trials/ProgressService",
	"Trials/BoonService",
	"Trials/MobService",
	"Trials/TrialService",
	-- Pantheon Online (ONLINE.md wave 1); each optional like the Trials services.
	"Online/OnlineNet",
	"Online/EmoteService",
	"Online/WorldClockService",
	"Online/ProfileService",
	"Online/ItemService",
	"Online/InventoryService",
	"Online/ProgressionService",
	"Online/GearStatService",
	"Online/LootService",
	"Online/WorldService",
	-- Pantheon Online wave 2 (ONLINE.md "Overhaul: the Godforged")
	"Online/LoadoutService",
	"Online/DiscoveryService",
	"Online/NpcService",
	"Online/QuestService",
	"Online/VendorService",
	"Online/DungeonGateService",
	"Online/PartyService",
	"Online/TradeService",
	"Online/WorldEventService",
	"Online/MountService",
	"Online/AchievementService",
	"Online/PortalService",
}
-- Started if present (the VS AI bots; MatchService also requires it lazily). Its Start drives the bots every
-- frame (the Godot server's per-frame bots.tick).
-- The Trials services are optional too (MobService is required lazily by TrialService as well), and a Trials
-- service that fails to load or start is warned about rather than stopping the rest of the server.
local OPTIONAL: { [string]: boolean } = {
	BotService = true,
	["Trials/ProgressService"] = true,
	["Trials/BoonService"] = true,
	["Trials/MobService"] = true,
	["Trials/TrialService"] = true,
	["Online/OnlineNet"] = true,
	["Online/EmoteService"] = true,
	["Online/WorldClockService"] = true,
	["Online/ProfileService"] = true,
	["Online/ItemService"] = true,
	["Online/InventoryService"] = true,
	["Online/ProgressionService"] = true,
	["Online/GearStatService"] = true,
	["Online/LootService"] = true,
	["Online/WorldService"] = true,
	["Online/LoadoutService"] = true,
	["Online/DiscoveryService"] = true,
	["Online/NpcService"] = true,
	["Online/QuestService"] = true,
	["Online/VendorService"] = true,
	["Online/DungeonGateService"] = true,
	["Online/PartyService"] = true,
	["Online/TradeService"] = true,
	["Online/WorldEventService"] = true,
	["Online/MountService"] = true,
	["Online/AchievementService"] = true,
	["Online/PortalService"] = true,
}

local function findModule(name: string): Instance?
	local folderName, moduleName = string.match(name, "^(.-)/(.+)$")
	if folderName and moduleName then
		local folder = Services:FindFirstChild(folderName)
		return if folder then folder:FindFirstChild(moduleName) else nil
	end
	return if OPTIONAL[name] then Services:FindFirstChild(name) else Services:WaitForChild(name)
end

for _, name in START_ORDER do
	local module = findModule(name)
	if module then
		if string.find(name, "/") then
			local ok, err = pcall(function()
				local service = require(module :: ModuleScript) :: any
				if type(service.Start) == "function" then
					service.Start()
				end
			end)
			if not ok then
				warn(`{name} failed to start: {err}`)
			end
		else
			local service = require(module :: ModuleScript) :: any
			if type(service.Start) == "function" then
				service.Start()
			end
		end
	end
end

-- Champion services (Services/Champions/<Champ>Service): loaded after the core services have started;
-- each one's Start (if any) hooks it into them (CombatService.DamageFilters, DiedListeners, ...).
local champions = Services:FindFirstChild("Champions")
if champions then
	for _, module in champions:GetChildren() do
		if module:IsA("ModuleScript") then
			local ok, service = pcall(require, module)
			if not ok then
				warn(`Champion service {module.Name} failed to load: {service}`)
			elseif type(service) == "table" and type((service :: any).Start) == "function" then
				(service :: any).Start()
			end
		end
	end
end
