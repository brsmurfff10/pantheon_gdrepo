-- Pantheon Online analytics (ONLINE.md "Launch readiness"): AnalyticsService events from the server only (the client
-- is never trusted for them). Events only reach the dashboards from a published place; in Studio every call is
-- printed instead ("[Analytics] ...") so the wiring can be checked in a playtest.
--
-- Onboarding funnel (LogOnboardingFunnelStepEvent; one-time per player, repeats are ignored by Roblox and deduped
-- here per session to save rate limit):
--   1 Menu (joined) · 2 Class Picked · 3 Look Chosen · 4 Awakened (hero created) · 5 First Quest Done (Ithra) ·
--   6 First Kill · 7 Level 2 (Q unlocks) · 8 First Ability Used (Q / E / R) · 9 Colossus Rises (the first hour's set
--   piece, StoryService) · 10 Champion Form (the borrowed god form, StoryService) · 11 Colossus Defeated (m1_unlit) ·
--   12 First Ride (first mounted) · 13 Level 5 · 14 First Dungeon · 15 Level 10 · 16 Patron Pledged
-- (2026-12-18 first-hour overhaul: steps 7-12 and 15 added, First Quest moved before First Kill: Ithra comes first.)
-- Economy (LogEconomyEvent, currency "Gold"): every InventoryService.AddGold (Source) / SpendGold (Sink) and the
-- direct sinks (respec, patron change, talents, vendors). The transaction type comes from the calling service
-- (LootService -> Gameplay "Loot", VendorService -> Shop, AchievementService -> TimedReward, ...) and the itemSku
-- names the source. Sources are summed per player and type and flushed every 60 s (and on leave), so gold piles from
-- every kill never hit the rate limit (120 + 20 x CCU per minute).
--
-- API (server):
--   Telemetry.Onboarding(player, stepKey)          stepKey: "Menu" | "Class" | "Look" | "Awaken" | "FirstQuest" |
--                                                  "FirstKill" | "Level2" | "FirstAbility" | "SetPiece" |
--                                                  "ChampionForm" | "SetPieceWon" | "FirstRide" | "Level5" |
--                                                  "FirstDungeon" | "Level10" | "Patron"
--   Telemetry.Gold(player, flow: "Source" | "Sink", amount, endingBalance, source: string?)   source = a service
--                                                  name or reason ("Vendor", "Respec"); nil = taken from the caller
--   Telemetry.Start()                              hooks QuestService / ProgressionService / MobService / dungeon
--                                                  signals (each optional)
--
-- Recurring funnels (LogFunnelStepEvent, wave 9; at most 9 besides onboarding, so only these four):
--   Dungeon  1 Queued (gate or Finder) · 2 Entered · 3 Warden · 4 Cleared
--   Raid     1 Entered · 2 Achlys Engaged · 3 Achlys Defeated · 4 Erebus Engaged · 5 Cleared
--   Rift     1 Started · 2 Guardian · 3 Completed        (a timeout ends the session at 2; see Custom "RiftResult")
--   Shop     1 Opened · 2 Previewed · 3 Purchase Attempt · 4 Purchased
-- Each (player, funnel) has one open session: step 1 always opens a new one (a fresh GUID), a later step joins the
-- open one (or opens one: Roblox then counts the skipped steps as done), a step at or below the session's last is
-- dropped (a wipe and re-pull doesn't log "Achlys Engaged" twice). Custom fields go on step 1 (the dashboard
-- segments by the first step's).
-- Custom events (LogCustomEvent; at most 100 names, so few names and custom fields): "Progression" (kind, id,
-- detail) and whatever Telemetry.Custom names (RaidWipe, WorldBoss, RiftResult ...).
--
--   Telemetry.Funnel(player, funnel, step, name?, fields?)   funnel: "Dungeon" | "Raid" | "Rift" | "Shop"; step: a
--                                                  number or a step name from FUNNELS ("Warden"); fields: up to three
--                                                  strings ({ "Dungeon - Yomi", "Level - 20" }) for step 1
--   Telemetry.EndFunnel(player, funnel)            closes the open session (the next step starts a new one)
--   Telemetry.Progression(player, kind, id, extra?) a milestone: Custom "Progression" { "Kind - <kind>", "Id - <id>",
--                                                  extra (a string, or { Value = n, Detail = string }) }
--   Telemetry.Custom(player, name, value?, fields?) LogCustomEvent (value defaults to 1; fields as Funnel's)

local Players = game:GetService("Players")
local AnalyticsService = game:GetService("AnalyticsService")
local HttpService = game:GetService("HttpService")

local OnlineNet = require(script.Parent.OnlineNet)

local Telemetry = {}

local IS_STUDIO = OnlineNet.IsStudio
local FLUSH_EVERY = 60

local STEPS: { [string]: { Index: number, Name: string } } = {
	Menu = { Index = 1, Name = "Menu" },
	Class = { Index = 2, Name = "Class Picked" },
	Look = { Index = 3, Name = "Look Chosen" },
	Awaken = { Index = 4, Name = "Awakened" },
	FirstQuest = { Index = 5, Name = "First Quest Done" },
	FirstKill = { Index = 6, Name = "First Kill" },
	Level2 = { Index = 7, Name = "Level 2" },
	FirstAbility = { Index = 8, Name = "First Ability Used" },
	SetPiece = { Index = 9, Name = "Colossus Rises" },
	ChampionForm = { Index = 10, Name = "Champion Form" },
	SetPieceWon = { Index = 11, Name = "Colossus Defeated" },
	FirstRide = { Index = 12, Name = "First Ride" },
	Level5 = { Index = 13, Name = "Level 5" },
	FirstDungeon = { Index = 14, Name = "First Dungeon" },
	Level10 = { Index = 15, Name = "Level 10" },
	Patron = { Index = 16, Name = "Patron Pledged" },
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

----------------------------------------------------------------------------------------------------
-- Recurring funnels, progression and custom events (wave 9)
----------------------------------------------------------------------------------------------------

local FUNNELS: { [string]: { string } } = {
	Dungeon = { "Queued", "Entered", "Warden", "Cleared" },
	Raid = { "Entered", "Achlys Engaged", "Achlys Defeated", "Erebus Engaged", "Cleared" },
	Rift = { "Started", "Guardian", "Completed" },
	Shop = { "Opened", "Previewed", "Purchase Attempt", "Purchased" },
}
Telemetry.Funnels = FUNNELS

local MAX_CUSTOM_NAMES = 100
local FIELD_KEYS = { "CustomField01", "CustomField02", "CustomField03" }

local sessions: { [Player]: { [string]: { Id: string, Last: number } } } = {}
local customNames: { [string]: boolean } = {}
local customCount = 0

local function isPlayer(player: any): boolean
	return typeof(player) == "Instance" and player:IsA("Player")
end

-- { "A - b", ... } or { CustomField01 = ... } -> the AnalyticsService custom-field map (strings, at most 3), or nil.
local function fieldsOf(fields: any): { [string]: string }?
	if type(fields) ~= "table" then
		return nil
	end
	local out: { [string]: string } = {}
	local any = false
	for i, key in FIELD_KEYS do
		local v = fields[i]
		if v == nil then
			v = fields[key]
		end
		if v ~= nil then
			local text = string.sub(tostring(v), 1, 60)
			if text ~= "" then
				out[(Enum.AnalyticsCustomFieldKeys :: any)[key].Name] = text
				any = true
			end
		end
	end
	return if any then out else nil
end

local function fieldsText(fields: { [string]: string }?): string
	if not fields then
		return ""
	end
	local parts = {}
	for _, key in FIELD_KEYS do
		if fields[key] then
			table.insert(parts, fields[key])
		end
	end
	return if #parts > 0 then " {" .. table.concat(parts, ", ") .. "}" else ""
end

function Telemetry.Funnel(player: Player, funnel: string, step: any, name: string?, fields: any?)
	local steps = FUNNELS[funnel]
	if not steps or not isPlayer(player) then
		return
	end
	local index: number? = nil
	if type(step) == "number" then
		index = math.floor(step)
	elseif type(step) == "string" then
		index = table.find(steps, step)
	end
	if not index or index < 1 or index > #steps then
		return
	end
	local stepName = if type(name) == "string" and name ~= "" then name else steps[index]
	local byPlayer = sessions[player]
	if not byPlayer then
		byPlayer = {}
		sessions[player] = byPlayer
	end
	local session = byPlayer[funnel]
	if index == 1 or not session then
		session = { Id = HttpService:GenerateGUID(false), Last = 0 }
		byPlayer[funnel] = session
	elseif index <= session.Last then
		return -- already logged in this session (a wipe and re-pull, a second preview)
	end
	session.Last = index
	local custom = fieldsOf(fields)
	if IS_STUDIO then
		print(`[Analytics] funnel {funnel}#{string.sub(session.Id, 1, 8)} {index} {stepName} ({player.Name}){fieldsText(custom)}`)
		return
	end
	pcall(AnalyticsService.LogFunnelStepEvent, AnalyticsService, player, funnel, session.Id, index, stepName, custom)
end

function Telemetry.EndFunnel(player: Player, funnel: string)
	local byPlayer = sessions[player]
	if byPlayer then
		byPlayer[funnel] = nil
	end
end

function Telemetry.Custom(player: Player, name: string, value: number?, fields: any?)
	if not isPlayer(player) or type(name) ~= "string" or name == "" then
		return
	end
	if not customNames[name] then
		if customCount >= MAX_CUSTOM_NAMES then
			return -- Roblox's cap on custom event names: never spend it on a typo
		end
		customNames[name] = true
		customCount += 1
	end
	local amount = if type(value) == "number" and value == value then value else 1
	local custom = fieldsOf(fields)
	if IS_STUDIO then
		print(`[Analytics] custom {name} {amount} ({player.Name}){fieldsText(custom)}`)
		return
	end
	pcall(AnalyticsService.LogCustomEvent, AnalyticsService, player, name, amount, custom)
end

-- A milestone (a dungeon cleared, a raid boss felled, a world boss slain, a rift tier, ...). Kept to one event name
-- ("Progression") with the kind and id in custom fields, so it never eats the 100-name budget.
function Telemetry.Progression(player: Player, kind: string, id: any, extra: any?)
	if type(kind) ~= "string" then
		return
	end
	local value = 1
	local detail: string? = nil
	if type(extra) == "table" then
		value = if type(extra.Value) == "number" then extra.Value else 1
		detail = if extra.Detail ~= nil then tostring(extra.Detail) else nil
	elseif extra ~= nil then
		detail = tostring(extra)
	end
	Telemetry.Custom(player, "Progression", value, { `Kind - {kind}`, `Id - {tostring(id)}`, detail })
end

function Telemetry.Start()
	if started then
		return
	end
	started = true
	-- the wave 9 tutorial tips' server half (Services/Online/TutorialService): started here too, so the cards work
	-- before Main.server.lua lists it (its Start is idempotent)
	task.defer(function()
		local tutorial = OnlineNet.Lazy("Online/TutorialService")()
		if tutorial and type(tutorial.Start) == "function" then
			local ok, err = pcall(tutorial.Start)
			if not ok then
				warn(`[Telemetry] TutorialService failed to start: {err}`)
			end
		end
	end)
	local function connect(path: string, signalName: string, fn: (...any) -> ())
		local module = OnlineNet.Lazy(path)()
		local signal = module and module[signalName]
		if signal and type(signal.Connect) == "function" then
			signal:Connect(fn)
		end
	end
	connect("Online/QuestService", "Completed", function(player: Player, questId: string?)
		Telemetry.Onboarding(player, "FirstQuest")
		if questId == "m1_unlit" then
			Telemetry.Onboarding(player, "SetPieceWon")
		end
	end)
	connect("Online/ProgressionService", "LevelChanged", function(player: Player, level: number)
		if type(level) ~= "number" then
			return
		end
		if level >= 2 then
			Telemetry.Onboarding(player, "Level2")
		end
		if level >= 5 then
			Telemetry.Onboarding(player, "Level5")
		end
		if level >= 10 then
			Telemetry.Onboarding(player, "Level10")
		end
	end)
	-- the first Q / E / R cast in the world (AbilityService.CastListeners; context.Player is set for players)
	local abilities = OnlineNet.Lazy("AbilityService")()
	if abilities and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastListeners, function(context: any)
			local slot = context and context.Slot
			local player = context and context.Player
			if (slot == "Q" or slot == "E" or slot == "R") and typeof(player) == "Instance" and player:GetAttribute("InWorld") == true then
				Telemetry.Onboarding(player, "FirstAbility")
			end
		end)
	end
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
	local function joined(player: Player)
		Telemetry.Onboarding(player, "Menu")
		-- the first ride (MountService's player attribute Mounted)
		player:GetAttributeChangedSignal("Mounted"):Connect(function()
			if player:GetAttribute("Mounted") == true then
				Telemetry.Onboarding(player, "FirstRide")
			end
		end)
	end
	Players.PlayerAdded:Connect(joined)
	for _, player in Players:GetPlayers() do
		joined(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		flush(player)
		logged[player] = nil
		sessions[player] = nil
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
