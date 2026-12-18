-- Pantheon Online analytics (ONLINE.md "Launch readiness"): AnalyticsService events from the server only (the client
-- is never trusted for them). Events only reach the dashboards from a published place; in Studio every call is
-- printed instead ("[Analytics] ...") so the wiring can be checked in a playtest.
--
-- Onboarding funnel (LogOnboardingFunnelStepEvent; one-time per player, repeats are ignored by Roblox and deduped
-- here per session to save rate limit):
--   1 Menu (joined) · 2 Class Picked · 3 Look Chosen · 4 Awakened (hero created) · 5 First Kill · 6 First Quest Done ·
--   7 Level 5 · 8 First Dungeon · 9 Patron Pledged
-- Economy (LogEconomyEvent, currency "Gold"): every InventoryService.AddGold (Source) / SpendGold (Sink) and the
-- direct sinks (respec, patron change, talents, vendors). The transaction type comes from the calling service
-- (LootService -> Gameplay "Loot", VendorService -> Shop, AchievementService -> TimedReward, ...) and the itemSku
-- names the source. Sources are summed per player and type and flushed every 60 s (and on leave), so gold piles from
-- every kill never hit the rate limit (120 + 20 x CCU per minute).
--
-- API (server):
--   Telemetry.Onboarding(player, stepKey)          stepKey: "Menu" | "Class" | "Look" | "Awaken" | "FirstKill" |
--                                                  "FirstQuest" | "Level5" | "FirstDungeon" | "Patron"
--   Telemetry.Gold(player, flow: "Source" | "Sink", amount, endingBalance, source: string?)   source = a service
--                                                  name or reason ("Vendor", "Respec"); nil = taken from the caller
--   Telemetry.Start()                              hooks QuestService / ProgressionService / MobService / dungeon
--                                                  signals (each optional)

local Players = game:GetService("Players")
local AnalyticsService = game:GetService("AnalyticsService")

local OnlineNet = require(script.Parent.OnlineNet)

local Telemetry = {}

local IS_STUDIO = OnlineNet.IsStudio
local FLUSH_EVERY = 60

local STEPS: { [string]: { Index: number, Name: string } } = {
	Menu = { Index = 1, Name = "Menu" },
	Class = { Index = 2, Name = "Class Picked" },
	Look = { Index = 3, Name = "Look Chosen" },
	Awaken = { Index = 4, Name = "Awakened" },
	FirstKill = { Index = 5, Name = "First Kill" },
	FirstQuest = { Index = 6, Name = "First Quest Done" },
	Level5 = { Index = 7, Name = "Level 5" },
	FirstDungeon = { Index = 8, Name = "First Dungeon" },
	Patron = { Index = 9, Name = "Patron Pledged" },
}

-- calling service -> (transaction type, sku)
local SOURCE_TYPES: { [string]: string } = {
	LootService = "Gameplay",
	QuestService = "Gameplay",
	DungeonGateService = "Gameplay",
	RiftService = "Gameplay",
	RaidService = "Gameplay",
	WorldEventService = "Gameplay",
	RareSpawnService = "Gameplay",
	StoryService = "Gameplay",
	WarService = "Gameplay",
	FactionService = "Gameplay",
	SecretsService = "Gameplay",
	InteractablesService = "Gameplay",
	FishingService = "Gameplay",
	GatheringService = "Gameplay",
	ProfessionService = "Gameplay",
	AchievementService = "TimedReward",
	BattlePassService = "TimedReward",
	WeeklyChallengeService = "TimedReward",
	VendorService = "Shop",
	ExchangeService = "Shop",
	TradeService = "Trade",
	GuildService = "Guild",
	CraftService = "Gameplay",
	InventoryService = "Shop", -- salvage / sell
	Respec = "Gameplay",
	Patron = "Gameplay",
	Talents = "Gameplay",
}

local logged: { [Player]: { [string]: boolean } } = {}
local pending: { [Player]: { [string]: { Amount: number, Balance: number } } } = {}
local started = false

local function typeFor(source: string): string
	local kind = SOURCE_TYPES[source]
	if kind then
		return kind
	end
	return Enum.AnalyticsEconomyTransactionType.Gameplay.Name
end

-- The ModuleScript that called into the gold API: walks up the stack past Telemetry, InventoryService and C frames
-- (pcall) to the first other script: "LootService", "VendorService", ... Salvage (InventoryService alone) stays
-- "InventoryService".
local function callerName(): string
	local sawInventory = false
	for level = 2, 12 do
		local ok, source = pcall(debug.info, level, "s")
		if not ok or source == nil then
			break
		end
		local name = type(source) == "string" and string.match(source, "([%w_]+)$")
		if name and name ~= "Telemetry" then
			if name == "InventoryService" then
				sawInventory = true
			else
				return name
			end
		end
	end
	return if sawInventory then "InventoryService" else "Unknown"
end

function Telemetry.Onboarding(player: Player, stepKey: string)
	local step = STEPS[stepKey]
	if not step or typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	local seen = logged[player]
	if not seen then
		seen = {}
		logged[player] = seen
	end
	if seen[stepKey] then
		return
	end
	seen[stepKey] = true
	if IS_STUDIO then
		print(`[Analytics] onboarding {step.Index} {step.Name} ({player.Name})`)
		return
	end
	pcall(AnalyticsService.LogOnboardingFunnelStepEvent, AnalyticsService, player, step.Index, step.Name)
end

local function logEconomy(player: Player, flow: string, amount: number, balance: number, source: string)
	local kind = typeFor(source)
	if IS_STUDIO then
		print(`[Analytics] economy Gold {flow} {amount} (balance {balance}) {kind}/{source} ({player.Name})`)
		return
	end
	local flowType = if flow == "Sink" then Enum.AnalyticsEconomyFlowType.Sink else Enum.AnalyticsEconomyFlowType.Source
	pcall(AnalyticsService.LogEconomyEvent, AnalyticsService, player, flowType, "Gold", amount, balance, kind, source)
end

function Telemetry.Gold(player: Player, flow: string, amount: number, endingBalance: number, source: string?)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or type(amount) ~= "number" or amount <= 0 then
		return
	end
	local from = source or callerName()
	local balance = math.floor(tonumber(endingBalance) or 0)
	if flow == "Sink" then
		logEconomy(player, "Sink", math.floor(amount), balance, from)
		return
	end
	local byPlayer = pending[player]
	if not byPlayer then
		byPlayer = {}
		pending[player] = byPlayer
	end
	local entry = byPlayer[from]
	if not entry then
		entry = { Amount = 0, Balance = balance }
		byPlayer[from] = entry
	end
	entry.Amount += math.floor(amount)
	entry.Balance = balance
end

local function flush(player: Player)
	local byPlayer = pending[player]
	if not byPlayer then
		return
	end
	pending[player] = nil
	for source, entry in byPlayer do
		if entry.Amount > 0 then
			logEconomy(player, "Source", entry.Amount, entry.Balance, source)
		end
	end
end

function Telemetry.Start()
	if started then
		return
	end
	started = true
	local function connect(path: string, signalName: string, fn: (...any) -> ())
		local module = OnlineNet.Lazy(path)()
		local signal = module and module[signalName]
		if signal and type(signal.Connect) == "function" then
			signal:Connect(fn)
		end
	end
	connect("Online/QuestService", "Completed", function(player: Player)
		Telemetry.Onboarding(player, "FirstQuest")
	end)
	connect("Online/ProgressionService", "LevelChanged", function(player: Player, level: number)
		if type(level) == "number" and level >= 5 then
			Telemetry.Onboarding(player, "Level5")
		end
	end)
	connect("Online/DungeonGateService", "DungeonCleared", function(player: Player)
		Telemetry.Onboarding(player, "FirstDungeon")
	end)
	connect("Trials/MobService", "Died", function(_model: Model, killer: Model?, _mobId: string, runId: string?)
		if runId == nil and killer then
			local player = Players:GetPlayerFromCharacter(killer)
			if player then
				Telemetry.Onboarding(player, "FirstKill")
			end
		end
	end)
	Players.PlayerAdded:Connect(function(player)
		Telemetry.Onboarding(player, "Menu")
	end)
	for _, player in Players:GetPlayers() do
		Telemetry.Onboarding(player, "Menu")
	end
	Players.PlayerRemoving:Connect(function(player)
		flush(player)
		logged[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(FLUSH_EVERY)
			for player in table.clone(pending) do
				flush(player)
			end
		end
	end)
end

return Telemetry
