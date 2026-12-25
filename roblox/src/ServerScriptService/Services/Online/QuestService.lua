-- Pantheon Online quests (roblox/ONLINE.md "Overhaul: the Godforged" / Content; builder E1): runs Shared/Online/Quests
-- for every hero: accepting (through NPC dialogs), objective credit, steps, turn-ins, rewards, the daily bounty board,
-- the quest log events and the map markers.
--
-- Hero data (ProfileService.Active(player) = the hero; string keys / dense arrays only, saved as JSON):
--   Hero.Quests = {
--     Active = { [questId] = { Step = n, Progress = { n per objective of the step }, Tracked = bool, Ready = bool?,
--                              Day = utcDay } },
--     Done = { [questId] = true },                          story quests (bounties are never "done" for good)
--     Daily = { Day = utcDay, Offered = { questId }, Taken = { questId } },   the hero's bounty board for that day
--   }
-- Credit:
--   Kill / KillElite / KillBoss / Collect   MobService.Died for world mobs (no RunId): every player who damaged the
--       mob (CombatService.DamagedListeners tags, summons count for their owner) and the killer's player, InWorld.
--       Matches the mob's MobId / Camp / Elite / WorldBoss attributes and the quest's zone (ZoneId attribute).
--       Collect rolls its Chance per kill per player: quest-only drops, never in the bag.
--   Explore / Waypoint / ReachLevel   a 0.5 s check of in-world players (position in radius, Hero.Waypoints, level)
--   Talk       NpcService dialogs (QuestService.DialogEntries); an objective whose SetFlag is already set is done
--   Dungeon    DungeonGateService.DungeonCleared signal (player | { Player }, dungeonId) when it exists, or a direct
--              call to QuestService.DungeonCleared(player, dungeonId) (either works; both count once)
-- A finished last step makes the quest Ready (turn it in at its TurnIn NPC) or completes it at once (no TurnIn).
-- Rewards: Xp (ProgressionService.AddXp), Gold (InventoryService.AddGold), an Item (ItemService.Grant / RollDrop ->
--   InventoryService.Give, on the ground through LootService.Drop when the bag is full), Echo (LoadoutService.GrantEcho:
--   the first ability of the pool the hero hasn't unlocked, else the first), Runes (LoadoutService.GrantRune),
--   Essence (LoadoutService.AddEssence). Bounties scale XP (XpPct of a level) and gold (GoldScale) with the hero level.
--
-- OnlineAction handled: GetState, AcceptQuest(questId) (in range of its giver), AbandonQuest(questId),
--   TrackQuest(questId, on?), TurnIn(questId) (in range of its TurnIn NPC), DebugQuest(op, questId?) (Studio:
--   "accept" | "complete" | "finish" | "reset").
-- OnlineEvent fired:
--   "Quests" { Active = { QuestView }, Done = { questId }, Markers = { { QuestId, Kind, Position, Radius, ZoneId,
--              Label } }, Indicators = { [npcId] = "TurnIn" | "Talk" | "Available" | "Active" },
--              Bounties = { Day, Offered = { id }, Taken = { id } } }
--     QuestView = { Id, Name, Kind, Zone, Level, Summary, Step, Steps, StepText, Objectives = { { Text, Have, Need,
--                   Done } }, Tracked, Ready, TurnIn, TurnInName, Rewards = RewardView }
--     RewardView = { Xp?, Gold?, Item = { Rarity, Slot?, Text }?, Echo = { Id, Name }?, Runes = { { Id, Count } }?,
--                    Essence? }
--     Marker kinds: "Kill", "Elite", "Boss", "Collect", "Explore", "Talk", "Waypoint", "Dungeon", "TurnIn", "Available"
--   "QuestUpdate" { Id, Name, Event = "Accepted" | "Progress" | "Collected" | "StepDone" | "Ready" | "Completed" |
--              "Abandoned" | "Expired", Text?, Have?, Need?, Rewards?, Quest? }
-- Wave 4 (builder D: questlines and guidance):
--   * objective.Zone: an objective in another zone than its quest (kill credit, explore, markers follow it).
--   * Interact objectives: one object per position (Workspace.World.<Zone>.QuestObjects, tag "QuestObject",
--     attributes QuestId, Step, Objective, Slot, ZoneId) with a ProximityPrompt (F); the server checks the hero's
--     quest, the step and the range, and counts each position once (entry.Used = { "step:objective:slot" }). Every
--     player sees the objects; QuestGuide hides the prompts of objects that aren't the local hero's to use.
--   * Deliver objectives (Talk with an Item), Talk Replies (flavour answers), offer Ask questions, Accept / Decline.
--   * Indicators gain "Low" (a quest you are too low level for: grey "!"); markers gain "AvailableLow" and
--     "Interact", every objective marker carries Objective (index) and Step, and each marker's ZoneId is where the
--     thing really is (an NPC's zone for Talk / TurnIn / Available).
--   * QuestView gains Chapter, Line, GiverName and per-objective Type / Zone / Npc / Item.
--   * First entry: "QuestOffer" { Quest = QuestView, From, FromId, Lines, FirstTime = true } offers the first story
--     quest from anywhere; OnlineAction AcceptOffer(questId) / DeclineOffer() answer it (Hero.Quests.AutoOffered).
--   * Bounty boards per zone (Quests.OfferedBounties); a new Quests.BoardVersion re-rolls today's boards once.
-- Main story (ONLINE.md "Main Story"; data Shared/Online/Story, runtime Services/Online/StoryService):
--   * Kind = "Main" quests: never count toward MaxActive / MaxTracked, are always tracked (pinned first), can't be
--     abandoned or untracked; StoryService accepts them as they unlock (no giver).
--   * Objective types: Choice (a Talk whose options are recorded in Hero.Story.Choices[Key]), Enter (inside a Regions
--     region), Patron (a patron god pledged for the current class) here; Escort / Defend / StoryBoss progress comes from
--     StoryService through QuestService.AddProgress. Markers: "Defend", "Escort", "Boss" (StoryBoss), "Explore" (Enter).
--   * QuestService.AddProgress(player, questId, index, amount, event?), QuestService.Objectives(player) -> { { QuestId,
--     Def, Entry, Step, Index, Objective } } (unfinished objectives of active quests), Signal StepChanged(player,
--     questId, step) (also step 1 on accept), QuestService.MarkerHooks: { fn(player, def, entry, index, objective) ->
--     (Vector3?, radius?) } asked for Escort markers.
-- Wave 9 (stream A):
--   * Tally objectives: progress = Hero.Tally[Stat] (AchievementService) minus its value when the objective began
--     (entry.Base = { ["step:index"] = n }), or the whole tally with Ever = true; read by the 0.5 s poll.
--   * Weekly contracts (def.Weekly, Kind "Bounty"): Hero.Quests.Weekly = { Week, Offered, Taken } (UTC weeks from
--     Monday, Quests.Week), rolled like the daily boards; "Quests" gains Weeklies = { Week, Offered, Taken, ResetIn }.
--   * def.Faction ("Concord" | "Pact" | "Any"): only heroes sworn to that banner (Hero.War.Faction) can take it.
--   * Rewards.GoldPerLevel and Rewards.Shards (CraftService.AddShards; RewardView.Shards = { { Id, Count } }).
--   * QuestView gains Weekly and Faction. Telemetry.Progression(player, "Quest<Kind>", questId) on completion.
-- API (server): QuestService.State(player, questId) -> "Done" | "Ready" | "Active" | "Available" | "Locked",
--   Accept(player, questId, npcId?) -> boolean, TurnIn(player, questId, npcId?) -> boolean, Abandon(player, questId),
--   DialogEntries(player, npcId) -> { { Text, Icon, Kind, Open = fn() -> node | "Root" | nil } } (NpcService),
--   DungeonCleared(player, dungeonId), Publish(player), Markers(player) -> { marker },
--   Signals Accepted(player, questId), Completed(player, questId).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local Quests: any = nil
local Npcs: any = nil
local AbilityDefinitions: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Quests)
	if ok then
		Quests = result
	else
		warn(`[QuestService] Shared/Online/Quests failed to load: {result}`)
	end
	ok, result = pcall(require, ReplicatedStorage.Shared.Online.Npcs)
	Npcs = if ok then result else nil
	ok, result = pcall(require, ReplicatedStorage.Shared.AbilityDefinitions)
	AbilityDefinitions = if ok then result else {}
end

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getProgressionService = OnlineNet.Lazy("Online/ProgressionService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getItemService = OnlineNet.Lazy("Online/ItemService")
local getLootService = OnlineNet.Lazy("Online/LootService")
local getLoadoutService = OnlineNet.Lazy("Online/LoadoutService")
local getDungeonGateService = OnlineNet.Lazy("Online/DungeonGateService")
local getMobService = OnlineNet.Lazy("Trials/MobService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getPartyService = OnlineNet.Lazy("Online/PartyService") -- wave 3: shared party kill credit
local getCraftService = OnlineNet.Lazy("Online/CraftService") -- wave 9: Forge shard rewards
local getTelemetry = OnlineNet.Lazy("Online/Telemetry") -- wave 9: quest progression analytics (optional)

local Story: any = nil -- main story data (Codex titles for the Lore reward)
local Mounts: any = nil -- mounts unlocked by finishing a quest (shown in the reward list)
local Regions: any = nil -- Enter objectives
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Story)
	Story = if ok then result else nil
	local okMounts, mounts = pcall(require, ReplicatedStorage.Shared.Online.Mounts)
	if okMounts then
		Mounts = mounts
	end
	ok, result = pcall(require, ReplicatedStorage.Shared.Online.Regions)
	Regions = if ok then result else nil
end

local QuestService = {}
QuestService.Accepted = Signal.new() -- (player, questId)
QuestService.Completed = Signal.new() -- (player, questId)
QuestService.StepChanged = Signal.new() -- (player, questId, step): a quest's step begins (step 1 on accept)
QuestService.MarkerHooks = {} :: { (player: Player, def: any, entry: any, index: number, objective: any) -> (Vector3?, number?) }

local POLL = 0.5
local DAILY_CHECK = 30
local started = false
local warned: { [string]: boolean } = {}
local pending: { [Player]: boolean } = {}
local rng = Random.new()
-- mob Model -> { [Player] = true }; weak keys so mobs removed without dying don't leak
local tags: { [Model]: { [Player]: boolean } } = setmetatable({}, { __mode = "k" }) :: any
-- Hero.Quests tables already repaired this session (questsOf); weak so a replaced table is checked again
local repaired: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn("[QuestService] " .. message)
	end
end

local function call(module: any, fn: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[fn]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[fn], ...)
	if not ok then
		warnOnce("call:" .. fn, `{fn} failed: {result}`)
	end
	return ok, result
end

----------------------------------------------------------------------------------------------------
-- Hero data
----------------------------------------------------------------------------------------------------

local function heroOf(player: Player): any
	local ps = getProfileService()
	if not ps then
		return nil
	end
	local ok, loaded = call(ps, "IsLoaded", player)
	if ok and loaded == false then
		return nil
	end
	local _, hero = call(ps, "Active", player)
	return if type(hero) == "table" then hero else nil
end

local function markDirty(player: Player)
	call(getProfileService(), "MarkDirty", player)
end

local function levelOf(hero: any): number
	return math.clamp(math.floor(tonumber(hero and hero.Level) or 1), 1, Leveling.MaxLevel or 80)
end

local function stringList(t: any): { string }
	local out = {}
	if type(t) == "table" then
		for _, v in t do
			if type(v) == "string" and Quests and Quests.Get(v) then
				table.insert(out, v)
			end
		end
	end
	return out
end

-- Hero.Quests, created / repaired in place: unknown quests dropped, progress arrays sized to the step.
local function questsOf(hero: any): any
	if type(hero.Quests) ~= "table" then
		hero.Quests = {}
	end
	local q = hero.Quests
	if type(q.Active) ~= "table" then
		q.Active = {}
	end
	if type(q.Done) ~= "table" then
		q.Done = {}
	end
	if type(q.Daily) ~= "table" then
		q.Daily = { Day = 0, Offered = {}, Taken = {} }
	end
	if type(q.Weekly) ~= "table" then
		q.Weekly = { Week = 0, Offered = {}, Taken = {} } -- wave 9: weekly contracts (older heroes have none)
	end
	if not repaired[q] then
		repaired[q] = true
		for id, entry in q.Active do
			local def = Quests and Quests.Get(id)
			if not def or type(entry) ~= "table" then
				q.Active[id] = nil
				continue
			end
			entry.Step = math.clamp(math.floor(tonumber(entry.Step) or 1), 1, #def.Steps)
			if type(entry.Progress) ~= "table" then
				entry.Progress = {}
			end
			local objectives = def.Steps[entry.Step].Objectives
			local progress = {}
			for i, objective in objectives do
				progress[i] = math.clamp(math.floor(tonumber(entry.Progress[i]) or 0), 0, Quests.Need(objective))
			end
			entry.Progress = progress
			entry.Tracked = entry.Tracked == true
			entry.Ready = if entry.Ready == true then true else nil
			if entry.Used ~= nil then
				local used = {}
				for _, key in (if type(entry.Used) == "table" then entry.Used else {}) do
					if type(key) == "string" and #used < 64 then
						table.insert(used, key)
					end
				end
				entry.Used = used
			end
			if entry.Base ~= nil then
				-- Tally objectives' starting counts ("step:objective" -> number)
				local base = {}
				local n = 0
				for key, value in (if type(entry.Base) == "table" then entry.Base else {}) do
					if type(key) == "string" and type(value) == "number" and n < 16 then
						base[key] = value
						n += 1
					end
				end
				entry.Base = base
			end
		end
		q.Weekly.Offered = stringList(q.Weekly.Offered)
		q.Weekly.Taken = stringList(q.Weekly.Taken)
		q.Weekly.Week = tonumber(q.Weekly.Week) or 0
		q.Daily.Offered = stringList(q.Daily.Offered)
		q.Daily.Taken = stringList(q.Daily.Taken)
		q.Daily.Day = tonumber(q.Daily.Day) or 0
		q.Daily.Version = tonumber(q.Daily.Version)
		q.AutoOffered = if q.AutoOffered == true then true else nil
	end
	return q
end

-- Rolls new bounty boards at the UTC day change (or once when Quests.BoardVersion changes: today's taken bounties
-- stay taken). Returns true when they changed.
local function ensureDaily(player: Player, hero: any, q: any): boolean
	if not Quests then
		return false
	end
	local day = Quests.Day()
	local version = Quests.BoardVersion or 1
	local level = levelOf(hero)
	if q.Daily.Day == day and (q.Daily.Version or 1) == version then
		-- Levelled since today's roll: boards that offered nothing at the old level (a new zone's) get today's
		-- offers now, instead of standing empty until the next UTC day. Boards already offered keep theirs.
		if type(q.Daily.Level) == "number" and level <= q.Daily.Level then
			return false
		end
		q.Daily.Level = level
		local offered = if type(q.Daily.Offered) == "table" then q.Daily.Offered else {}
		q.Daily.Offered = offered
		local boardsWith = {}
		for _, id in offered do
			local def = Quests.Get(id)
			if def then
				boardsWith[def.Giver or "BountyBoard"] = true
			end
		end
		local added = false
		for _, id in Quests.OfferedBounties(day, player.UserId, level) do
			local def = Quests.Get(id)
			local board = def and (def.Giver or "BountyBoard")
			if board and not boardsWith[board] and not table.find(offered, id) then
				table.insert(offered, id)
				added = true
			end
		end
		markDirty(player)
		return added
	end
	local taken = if q.Daily.Day == day and type(q.Daily.Taken) == "table" then q.Daily.Taken else {}
	q.Daily = { Day = day, Version = version, Level = level, Offered = Quests.OfferedBounties(day, player.UserId, level), Taken = taken }
	markDirty(player)
	return true
end

-- Rolls the hero's weekly contracts at the UTC week change (Monday 00:00). Returns true when they changed.
local function ensureWeekly(player: Player, hero: any, q: any): boolean
	if not Quests or type(Quests.Week) ~= "function" or type(Quests.OfferedWeeklies) ~= "function" then
		return false
	end
	local week = Quests.Week()
	if q.Weekly.Week == week then
		return false
	end
	q.Weekly = { Week = week, Offered = Quests.OfferedWeeklies(week, player.UserId, levelOf(hero)), Taken = {} }
	markDirty(player)
	return true
end

-- Tally objectives (wave 9): an AchievementService stat on the hero (Hero.Tally[Stat]), counted from when the
-- objective began (entry.Base["step:index"], set on first sight) or in full with Ever = true.
local function tallyOf(hero: any, stat: any): number
	local tally = hero.Tally
	return if type(tally) == "table" and type(stat) == "string" then tonumber(tally[stat]) or 0 else 0
end

local function tallyHave(hero: any, entry: any, index: number, objective: any): number
	local value = tallyOf(hero, objective.Stat)
	if objective.Ever then
		return value
	end
	if type(entry.Base) ~= "table" then
		entry.Base = {}
	end
	local key = `{entry.Step}:{index}`
	local base = tonumber(entry.Base[key])
	if base == nil then
		entry.Base[key] = value
		return 0
	end
	return math.max(value - base, 0)
end

-- Notes the starting count of every Tally objective of the entry's current step (on accept and on each new step).
local function primeTally(hero: any, def: any, entry: any)
	local step = def.Steps[entry.Step]
	for index, objective in (if step then step.Objectives else {}) do
		if objective.Type == "Tally" and not objective.Ever then
			tallyHave(hero, entry, index, objective)
		end
	end
end

-- A def's banner requirement (def.Faction: "Concord" | "Pact" | "Any"; Hero.War.Faction).
local function factionOk(hero: any, def: any): boolean
	if def.Faction == nil then
		return true
	end
	local war = hero.War
	local faction = if type(war) == "table" then war.Faction else nil
	if faction ~= "Concord" and faction ~= "Pact" then
		return false
	end
	return def.Faction == "Any" or def.Faction == faction
end

-- The zone an objective happens in (its own Zone, else its quest's).
local function objZone(def: any, objective: any): string?
	return (type(objective) == "table" and objective.Zone) or def.Zone
end

local function isTalk(objective: any): boolean
	return objective.Type == "Talk" or objective.Type == "Deliver" or objective.Type == "Choice"
end

local function npcZone(npcId: string?): string?
	local def = npcId and Npcs and Npcs.Get(npcId)
	return def and def.Zone or nil
end

local function objectivesOf(def: any, entry: any): { any }
	local step = def.Steps[entry.Step]
	return if step then step.Objectives else {}
end

local function have(entry: any, index: number): number
	return tonumber(entry.Progress[index]) or 0
end

local function stepComplete(def: any, entry: any): boolean
	for i, objective in objectivesOf(def, entry) do
		if have(entry, i) < Quests.Need(objective) then
			return false
		end
	end
	return true
end

local function npcName(npcId: any): string?
	local def = Npcs and Npcs.Get(npcId)
	return def and def.Name
end

local function inWorld(player: Player): boolean
	return player.Parent == Players and player:GetAttribute("InWorld") == true
end

----------------------------------------------------------------------------------------------------
-- Availability
----------------------------------------------------------------------------------------------------

local function available(player: Player, hero: any, q: any, def: any, ignoreLevel: boolean?): boolean
	if q.Active[def.Id] then
		return false
	end
	if not ignoreLevel and levelOf(hero) < (def.MinLevel or 1) then
		return false
	end
	for _, required in def.Requires or {} do
		if q.Done[required] ~= true then
			return false
		end
	end
	if not factionOk(hero, def) then
		return false
	end
	if def.Kind == "Bounty" and def.Weekly then
		ensureWeekly(player, hero, q)
		return table.find(q.Weekly.Offered, def.Id) ~= nil and table.find(q.Weekly.Taken, def.Id) == nil
	end
	if def.Kind == "Bounty" then
		ensureDaily(player, hero, q)
		return table.find(q.Daily.Offered, def.Id) ~= nil and table.find(q.Daily.Taken, def.Id) == nil
	end
	return q.Done[def.Id] ~= true
end

-- A story / side quest that only the hero's level keeps back (the grey "!").
local function tooLow(player: Player, hero: any, q: any, def: any): boolean
	return def.Kind ~= "Bounty" and levelOf(hero) < (def.MinLevel or 1) and available(player, hero, q, def, true)
end

function QuestService.State(player: Player, questId: string): string
	local def = Quests and Quests.Get(questId)
	local hero = heroOf(player)
	if not def or not hero then
		return "Locked"
	end
	local q = questsOf(hero)
	local entry = q.Active[questId]
	if entry then
		return if entry.Ready then "Ready" else "Active"
	end
	if def.Kind ~= "Bounty" and q.Done[questId] == true then
		return "Done"
	end
	if def.Kind == "Bounty" and def.Weekly then
		if q.Weekly.Week == Quests.Week() and table.find(q.Weekly.Taken, questId) then
			return "Done" -- finished this week
		end
	elseif def.Kind == "Bounty" and q.Daily.Day == Quests.Day() and table.find(q.Daily.Taken, questId) then
		return "Done" -- finished today
	end
	return if available(player, hero, q, def) then "Available" else "Locked"
end

----------------------------------------------------------------------------------------------------
-- Rewards
----------------------------------------------------------------------------------------------------

local function abilityName(id: string): string
	local def = AbilityDefinitions and AbilityDefinitions[id]
	return if type(def) == "table" and type(def.DisplayName) == "string" then def.DisplayName else id
end

local function echoCandidate(hero: any, pool: any): string?
	if type(pool) ~= "table" or #pool == 0 then
		return nil
	end
	local unlocked = if type(hero.Abilities) == "table" then hero.Abilities else {}
	for _, id in pool do
		if unlocked[id] == nil then
			return id
		end
	end
	return pool[1]
end

local function rewardNumbers(hero: any, def: any): (number, number)
	local r = def.Rewards or {}
	local level = levelOf(hero)
	local xp = tonumber(r.Xp) or 0
	if tonumber(r.XpPct) then
		xp += math.floor(Leveling.XpToNext(level) * r.XpPct)
	end
	local gold = tonumber(r.Gold) or 0
	if tonumber(r.GoldPerLevel) then
		gold += r.GoldPerLevel * level -- weekly contracts: grows with the hero
	end
	if r.GoldScale then
		gold = math.floor(gold * Leveling.Power(level) + 0.5)
	end
	return math.floor(xp), math.floor(gold)
end

local function rewardView(hero: any, def: any): any
	local r = def.Rewards or {}
	local xp, gold = rewardNumbers(hero, def)
	local view: any = {}
	if xp > 0 then
		view.Xp = xp
	end
	if gold > 0 then
		view.Gold = gold
	end
	if type(r.Item) == "table" then
		local rarity = r.Item.Rarity or r.Item.MinRarity or "Magic"
		view.Item = {
			Rarity = rarity,
			Slot = r.Item.Slot,
			Text = (if r.Item.Rarity then rarity else rarity .. " or better") .. " " .. string.lower(r.Item.Slot or "item"),
		}
	end
	local echo = echoCandidate(hero, r.Echo)
	if echo then
		view.Echo = { Id = echo, Name = abilityName(echo) }
	end
	if type(r.Runes) == "table" and #r.Runes > 0 then
		local runes = {}
		for _, rune in r.Runes do
			table.insert(runes, { Id = rune.Id, Count = rune.Count or 1 })
		end
		view.Runes = runes
	end
	if tonumber(r.Essence) then
		view.Essence = r.Essence
	end
	if type(r.Shards) == "table" then -- Forge shards (CraftService.AddShards), in Crafting.ShardOrder
		local shards = {}
		for _, id in { "Dust", "Shard", "Ember" } do
			local n = tonumber(r.Shards[id])
			if n and n > 0 then
				table.insert(shards, { Id = id, Count = n })
			end
		end
		if #shards > 0 then
			view.Shards = shards
		end
	end
	if type(r.Lore) == "string" then
		local page = Story and Story.Codex and Story.Codex[r.Lore]
		view.Lore = { Id = r.Lore, Title = if page then page.Title else r.Lore }
	end
	if Mounts and def.Id then -- a mount this quest unlocks (Mounts.Defs[*].Unlock = { Kind = "Quest", Quest })
		for id, mount in Mounts.Defs do
			local unlock = mount.Unlock
			if type(unlock) == "table" and unlock.Kind == "Quest" and unlock.Quest == def.Id then
				view.Mount = { Id = id, Name = mount.Name }
				break
			end
		end
	end
	return view
end

local function rootPosition(player: Player): Vector3?
	local character = player.Character
	local root = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function grantRewards(player: Player, hero: any, def: any): any
	local r = def.Rewards or {}
	local view = rewardView(hero, def)
	local position = rootPosition(player)
	if view.Xp then
		local progression = getProgressionService()
		if not call(progression, "AddXp", player, view.Xp, position) then
			warnOnce("xp", "ProgressionService.AddXp unavailable: quest XP not granted.")
		end
	end
	if view.Gold then
		call(getInventoryService(), "AddGold", player, view.Gold)
	end
	if type(r.Item) == "table" then
		local items = getItemService()
		local level = math.max(levelOf(hero), def.Level or 1)
		local item = nil
		if r.Item.Rarity then
			local _, granted = call(items, "Grant", r.Item.Rarity, r.Item.Slot, level, { ChampionId = hero.ChampionId })
			item = granted
		else
			local _, rolled = call(items, "RollDrop", level, { MinRarity = r.Item.MinRarity, Slot = r.Item.Slot, ChampionId = hero.ChampionId })
			item = rolled
		end
		if type(item) == "table" then
			item.Bound = true -- quest rewards are soulbound (Shared/Online/Exchange.IsBound)
			local _, given = call(getInventoryService(), "Give", player, item)
			if given == true then
				local _, name = call(items, "Name", item)
				view.Item.Name = if type(name) == "string" then name else nil
				view.Item.Rarity = item.Rarity
			elseif position then
				call(getLootService(), "Drop", player, "Item", item, position)
				OnlineNet.Toast(player, "Your bag is full: the quest reward is on the ground.", "Warn")
			end
		end
	end
	local loadout = getLoadoutService()
	if view.Echo then
		if not call(loadout, "GrantEcho", player, view.Echo.Id) then
			warnOnce("echo", "LoadoutService.GrantEcho unavailable: quest Echo rewards are not granted.")
		end
	end
	for _, rune in view.Runes or {} do
		if not call(loadout, "GrantRune", player, rune.Id, rune.Count) then
			warnOnce("rune", "LoadoutService.GrantRune unavailable: quest rune rewards are not granted.")
		end
	end
	if view.Essence then
		if not call(loadout, "AddEssence", player, view.Essence) then
			warnOnce("essence", "LoadoutService.AddEssence unavailable: quest Essence rewards are not granted.")
		end
	end
	if view.Shards then
		local shards = {}
		for _, s in view.Shards do
			shards[s.Id] = s.Count
		end
		if not call(getCraftService(), "AddShards", player, shards) then
			warnOnce("shards", "CraftService.AddShards unavailable: quest shard rewards are not granted.")
		end
	end
	return view
end

----------------------------------------------------------------------------------------------------
-- Views, markers, publishing
----------------------------------------------------------------------------------------------------

local function questView(hero: any, def: any, entry: any?): any
	local view: any = {
		Id = def.Id,
		Name = def.Name,
		Kind = def.Kind,
		Zone = def.Zone,
		Level = def.Level or 1,
		Summary = def.Summary,
		Steps = #def.Steps,
		TurnIn = def.TurnIn,
		TurnInName = npcName(def.TurnIn),
		TurnInZone = npcZone(def.TurnIn),
		Giver = def.Giver,
		GiverName = npcName(def.Giver),
		Chapter = def.Chapter,
		Line = def.Line,
		Act = def.Act,
		Index = def.Index,
		Weekly = if def.Weekly then true else nil,
		Faction = def.Faction,
		Rewards = rewardView(hero, def),
	}
	local step = if entry then entry.Step else 1
	view.Step = step
	view.StepText = def.Steps[step] and def.Steps[step].Text or ""
	local objectives = {}
	for i, objective in def.Steps[step].Objectives do
		local need = Quests.Need(objective)
		local count = if entry then math.min(have(entry, i), need) else 0
		objectives[i] = {
			Text = Quests.ObjectiveText(objective), Have = count, Need = need, Done = count >= need,
			Type = objective.Type, Zone = objZone(def, objective), Npc = objective.Npc, Item = objective.Item,
		}
	end
	view.Objectives = objectives
	view.Tracked = entry ~= nil and entry.Tracked == true
	view.Ready = entry ~= nil and entry.Ready == true
	return view
end

local function getZone(zoneId: string?): any
	local world = getWorldService()
	if not world or type(world.GetZone) ~= "function" then
		return nil
	end
	local ok, zone = pcall(world.GetZone, zoneId)
	return if ok and type(zone) == "table" then zone else nil
end

local function zoneWorld(zone: any, p: Vector3): Vector3?
	if type(zone.World) == "function" then
		local ok, result = pcall(zone.World, p)
		if ok and typeof(result) == "Vector3" then
			return result
		end
	end
	if typeof(zone.Origin) == "Vector3" then
		return Vector3.new(zone.Origin.X + p.X, zone.FloorY or zone.Origin.Y, zone.Origin.Z + p.Z)
	end
	return nil
end

local function campsWith(zone: any, mobId: string?, campId: string?): { any }
	local out = {}
	if campId then
		local camp = zone.Camps and zone.Camps[campId]
		if camp then
			table.insert(out, camp)
		end
		return out
	end
	for _, camp in zone.CampList or {} do
		local listed = mobId == nil
		for _, entry in (camp.Def and camp.Def.Mobs) or {} do
			if entry[1] == mobId then
				listed = true
			end
		end
		if listed then
			table.insert(out, camp)
		end
	end
	return out
end

local function addMarker(markers: { any }, questId: string, kind: string, position: Vector3?, radius: number, zoneId: string?, label: string?, objective: number?, step: number?)
	if typeof(position) == "Vector3" then
		table.insert(markers, { QuestId = questId, Kind = kind, Position = position, Radius = radius, ZoneId = zoneId, Label = label, Objective = objective, Step = step })
	end
end

local function npcPosition(npcId: string?): Vector3?
	if not npcId then
		return nil
	end
	local _, position = call(getNpcService(), "Position", npcId)
	return if typeof(position) == "Vector3" then position else nil
end

local function markersFor(player: Player, hero: any, q: any): { any }
	local markers = {}
	for id, entry in q.Active do
		local def = Quests.Get(id)
		if not def then
			continue
		end
		if entry.Ready then
			addMarker(markers, id, "TurnIn", npcPosition(def.TurnIn), 6, npcZone(def.TurnIn) or def.Zone, npcName(def.TurnIn), nil, entry.Step)
			continue
		end
		local used: { [string]: boolean } = {}
		for _, key in (if type(entry.Used) == "table" then entry.Used else {}) do
			used[key] = true
		end
		for i, objective in objectivesOf(def, entry) do
			if have(entry, i) >= Quests.Need(objective) then
				continue
			end
			local t = objective.Type
			local label = Quests.ObjectiveText(objective)
			local zoneId = objZone(def, objective)
			local zone = getZone(zoneId)
			if t == "Kill" or t == "Collect" or (t == "KillElite" and objective.Camp) then
				if zone then
					local kind = if t == "Collect" then "Collect" elseif t == "KillElite" then "Elite" else "Kill"
					for _, camp in campsWith(zone, objective.Mob, objective.Camp) do
						addMarker(markers, id, kind, camp.Center, camp.Radius or 40, zoneId, label, i, entry.Step)
					end
				end
			elseif t == "KillElite" then
				-- any elite of the zone: every camp with elites is a lead
				if zone then
					for _, camp in campsWith(zone, objective.Mob, nil) do
						if (camp.Def and tonumber(camp.Def.EliteChance) or 0) > 0 then
							addMarker(markers, id, "Elite", camp.Center, camp.Radius or 40, zoneId, label, i, entry.Step)
						end
					end
				end
			elseif t == "KillBoss" then
				if zone and zone.Boss then
					addMarker(markers, id, "Boss", zone.Boss.Center, zone.Boss.Radius or 50, zoneId, label, i, entry.Step)
				end
			elseif t == "Explore" then
				if zone and typeof(objective.Position) == "Vector3" then
					addMarker(markers, id, "Explore", zoneWorld(zone, objective.Position), objective.Radius or 20, zoneId, label, i, entry.Step)
				end
			elseif t == "Interact" then
				if zone then
					for slot, p in Quests.Positions(objective) do
						if not used[`{entry.Step}:{i}:{slot}`] then
							addMarker(markers, id, "Interact", zoneWorld(zone, p), 6, zoneId, label, i, entry.Step)
						end
					end
				end
			elseif t == "Talk" or t == "Deliver" or t == "Choice" then
				addMarker(markers, id, "Talk", npcPosition(objective.Npc), 6, npcZone(objective.Npc) or zoneId, label, i, entry.Step)
			elseif t == "Defend" then
				if zone and typeof(objective.Position) == "Vector3" then
					addMarker(markers, id, "Defend", zoneWorld(zone, objective.Position), objective.Radius or 18, zoneId, label, i, entry.Step)
				end
			elseif t == "StoryBoss" then
				local boss = Story and Story.Bosses and Story.Bosses[objective.Boss]
				local bossZone = if boss then getZone(boss.Zone) else nil
				if boss and bossZone then
					addMarker(markers, id, "Boss", zoneWorld(bossZone, boss.Position), 30, boss.Zone, label, i, entry.Step)
				end
			elseif t == "Enter" then
				local region = zone and Regions and type(Regions.Get) == "function" and Regions.Get(zoneId, objective.Region)
				if region and typeof(region.Center) == "Vector3" then
					addMarker(markers, id, "Explore", zoneWorld(zone, region.Center), region.Radius or 40, zoneId, label, i, entry.Step)
				end
			elseif t == "Escort" then
				local at, radius = nil, nil
				for _, hook in QuestService.MarkerHooks do
					local ok, p, r = pcall(hook, player, def, entry, i, objective)
					if ok and typeof(p) == "Vector3" then
						at, radius = p, r
						break
					end
				end
				if not at and zone and type(objective.Path) == "table" and typeof(objective.Path[1]) == "Vector3" then
					at = zoneWorld(zone, objective.Path[1])
				end
				addMarker(markers, id, "Escort", at, radius or 8, zoneId, label, i, entry.Step)
			elseif t == "Waypoint" then
				local wp = zone and zone.Waypoints and zone.Waypoints[objective.Waypoint]
				if wp then
					addMarker(markers, id, "Waypoint", wp.Position, 10, zoneId, label, i, entry.Step)
				end
			elseif t == "Dungeon" then
				if zone and zone.Gate then
					addMarker(markers, id, "Dungeon", zone.Gate.Position, 14, zoneId, label, i, entry.Step)
				end
			end
		end
	end
	-- givers with something to offer (gold "!"), or only the hero's level keeps back (grey "!")
	local offered: { [string]: string } = {}
	for _, def in Quests.Defs do
		if not def.Giver or offered[def.Giver] == "Available" then
			continue
		end
		if available(player, hero, q, def) then
			offered[def.Giver] = "Available"
		elseif offered[def.Giver] == nil and tooLow(player, hero, q, def) then
			offered[def.Giver] = "AvailableLow"
		end
	end
	for npcId, kind in offered do
		local def = Npcs and Npcs.Get(npcId)
		addMarker(markers, "", kind, npcPosition(npcId), 6, npcZone(npcId), if def then def.Name else nil)
	end
	return markers
end

local INDICATOR_RANK = { Low = 0, Active = 1, Available = 2, Talk = 3, TurnIn = 4 }

local function indicatorsFor(player: Player, hero: any, q: any): { [string]: string }
	local out: { [string]: string } = {}
	local function set(npcId: string?, kind: string)
		if npcId and (out[npcId] == nil or INDICATOR_RANK[kind] > INDICATOR_RANK[out[npcId]]) then
			out[npcId] = kind
		end
	end
	for id, entry in q.Active do
		local def = Quests.Get(id)
		if not def then
			continue
		end
		if entry.Ready then
			set(def.TurnIn, "TurnIn")
		else
			set(def.TurnIn, "Active")
			for i, objective in objectivesOf(def, entry) do
				if isTalk(objective) and have(entry, i) < Quests.Need(objective) then
					set(objective.Npc, "Talk")
				end
			end
		end
	end
	for _, def in Quests.Defs do
		if def.Giver then
			if available(player, hero, q, def) then
				set(def.Giver, "Available")
			elseif tooLow(player, hero, q, def) then
				set(def.Giver, "Low")
			end
		end
	end
	return out
end

function QuestService.Markers(player: Player): { any }
	local hero = heroOf(player)
	if not hero or not Quests then
		return {}
	end
	return markersFor(player, hero, questsOf(hero))
end

function QuestService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero or not Quests then
		return
	end
	local q = questsOf(hero)
	ensureDaily(player, hero, q)
	ensureWeekly(player, hero, q)
	local active = {}
	for id, entry in q.Active do
		local def = Quests.Get(id)
		if def then
			table.insert(active, questView(hero, def, entry))
		end
	end
	local kindRank = { Main = 0, Story = 1, Side = 2, Bounty = 3 }
	table.sort(active, function(a, b)
		if a.Kind ~= b.Kind then
			return (kindRank[a.Kind] or 4) < (kindRank[b.Kind] or 4)
		end
		if (a.Zone or "") ~= (b.Zone or "") then
			return (a.Zone or "") < (b.Zone or "")
		end
		return a.Id < b.Id
	end)
	local done = {}
	for id, value in q.Done do
		if value == true then
			table.insert(done, id)
		end
	end
	table.sort(done)
	OnlineNet.Fire(player, "Quests", {
		Active = active,
		Done = done,
		Markers = markersFor(player, hero, q),
		Indicators = indicatorsFor(player, hero, q),
		Bounties = { Day = q.Daily.Day, Offered = table.clone(q.Daily.Offered), Taken = table.clone(q.Daily.Taken) },
		Weeklies = {
			Week = q.Weekly.Week, Offered = table.clone(q.Weekly.Offered), Taken = table.clone(q.Weekly.Taken),
			ResetIn = if type(Quests.WeekResetIn) == "function" then Quests.WeekResetIn() else nil,
		},
	})
end

local function publishSoon(player: Player)
	if pending[player] then
		return
	end
	pending[player] = true
	task.delay(0.15, function()
		pending[player] = nil
		if player.Parent == Players then
			QuestService.Publish(player)
		end
	end)
end

local function update(player: Player, def: any, event: string, extra: { [string]: any }?)
	local data: any = { Id = def.Id, Name = def.Name, Kind = def.Kind, Event = event, Weekly = if def.Weekly then true else nil }
	for k, value in extra or {} do
		data[k] = value
	end
	OnlineNet.Fire(player, "QuestUpdate", data)
end

----------------------------------------------------------------------------------------------------
-- Progress
----------------------------------------------------------------------------------------------------

local complete: (player: Player, hero: any, q: any, def: any) -> any
local choiceNode: (player: Player, hero: any, q: any, questId: string, index: number, step: number, objective: any) -> any

-- Whether an objective is true by the hero's state (attuned waypoints, level, a Talk whose flag is already set).
local function instantDone(player: Player, hero: any, def: any, objective: any): boolean
	local t = objective.Type
	if t == "ReachLevel" then
		return levelOf(hero) >= (objective.Level or 1)
	elseif t == "Waypoint" then
		local waypoints = if type(hero.Waypoints) == "table" then hero.Waypoints else {}
		if waypoints[objective.Waypoint] == true then
			return true
		end
		local zone = getZone(objZone(def, objective))
		return zone ~= nil and zone.StartWaypoint == objective.Waypoint
	elseif t == "Faction" then
		-- a Faction War banner pledged (FactionService: hero.War.Faction)
		local war = hero.War
		return type(war) == "table" and (war.Faction == "Concord" or war.Faction == "Pact")
	elseif t == "Patron" then
		local class = hero.Class
		local patrons = if type(hero.Patrons) == "table" then hero.Patrons else {}
		return type(class) == "string" and type(patrons[class]) == "string" and patrons[class] ~= ""
	elseif t == "Enter" then
		local zoneId = player:GetAttribute("OnlineZone")
		local where = objZone(def, objective)
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local zone = zoneId == where and getZone(where)
		if not (zone and root and root:IsA("BasePart") and Regions and type(Regions.RegionAt) == "function") then
			return false
		end
		local origin = if typeof(zone.Origin) == "Vector3" then zone.Origin else Vector3.zero
		local ok, region = pcall(Regions.RegionAt, where, Vector3.new(root.Position.X - origin.X, 0, root.Position.Z - origin.Z))
		return ok and type(region) == "table" and region.Id == objective.Region
	elseif t == "Tally" and objective.Ever then
		-- a whole-life tally (the epilogue's raid clear): true the moment it is reached, even before the quest
		return tallyOf(hero, objective.Stat) >= Quests.Need(objective)
	elseif (t == "Talk" or t == "Deliver") and objective.SetFlag then
		local _, flagged = call(getNpcService(), "HasFlag", player, objective.SetFlag)
		return flagged == true
	end
	return false
end

local function instant(player: Player, hero: any, def: any, entry: any): boolean
	local changed = false
	for i, objective in objectivesOf(def, entry) do
		local need = Quests.Need(objective)
		if have(entry, i) < need and instantDone(player, hero, def, objective) then
			entry.Progress[i] = need
			changed = true
		end
	end
	return changed
end

-- Moves a quest on through finished steps: next step, Ready, or (no TurnIn) complete.
local function settle(player: Player, hero: any, q: any, questId: string)
	local def = Quests.Get(questId)
	for _ = 1, #def.Steps + 1 do
		local entry = q.Active[questId]
		if not entry or entry.Ready then
			return
		end
		instant(player, hero, def, entry)
		if not stepComplete(def, entry) then
			return
		end
		if entry.Step < #def.Steps then
			entry.Step += 1
			entry.Progress = table.create(#def.Steps[entry.Step].Objectives, 0)
			primeTally(hero, def, entry)
			update(player, def, "StepDone", { Text = def.Steps[entry.Step].Text })
			QuestService.StepChanged:Fire(player, questId, entry.Step)
		else
			entry.Ready = true
			if def.TurnIn then
				-- past the last step: lets StoryService set that step's flag now (m8_sister's turn-in god, StoryNyx, is
				-- hidden until story_nyx, which would otherwise only be set on completion: an unfinishable quest)
				QuestService.StepChanged:Fire(player, questId, #def.Steps + 1)
				update(player, def, "Ready", { Text = `Return to {npcName(def.TurnIn) or "the quest giver"}.` })
			else
				complete(player, hero, q, def)
			end
			return
		end
	end
end

local function addProgress(player: Player, hero: any, q: any, questId: string, index: number, amount: number, event: string?)
	local def = Quests.Get(questId)
	local entry = q.Active[questId]
	if not def or not entry or entry.Ready then
		return
	end
	local objective = objectivesOf(def, entry)[index]
	if not objective then
		return
	end
	local need = Quests.Need(objective)
	local before = have(entry, index)
	if before >= need then
		return
	end
	local now = math.min(before + amount, need)
	entry.Progress[index] = now
	update(player, def, event or "Progress", { Text = Quests.ObjectiveText(objective), Have = now, Need = need, Item = objective.Item })
	settle(player, hero, q, questId)
	markDirty(player)
	publishSoon(player)
end

complete = function(player: Player, hero: any, q: any, def: any): any
	q.Active[def.Id] = nil
	if def.Kind ~= "Bounty" then
		q.Done[def.Id] = true
	end
	local rewards = grantRewards(player, hero, def)
	update(player, def, "Completed", { Rewards = rewards, Text = def.Complete and def.Complete[#def.Complete] or nil })
	markDirty(player)
	call(getProfileService(), "SaveSoon", player)
	publishSoon(player)
	QuestService.Completed:Fire(player, def.Id)
	-- analytics (Telemetry is optional: call() is a no-op while it or its Progression is missing)
	local kind = if def.Weekly then "Weekly" else def.Kind
	call(getTelemetry(), "Progression", player, "Quest" .. tostring(kind), def.Id, { Act = def.Act, Zone = def.Zone })
	return rewards
end

function QuestService.Accept(player: Player, questId: any, _npcId: string?): boolean
	if not Quests or type(questId) ~= "string" then
		return false
	end
	local def = Quests.Get(questId)
	local hero = heroOf(player)
	if not def or not hero then
		return false
	end
	local q = questsOf(hero)
	if not available(player, hero, q, def) then
		return false
	end
	local count, tracked = 0, 0
	for otherId, entry in q.Active do
		local other = Quests.Get(otherId)
		if other and other.Kind == "Main" then
			continue -- the main story never takes a log or tracker slot
		end
		count += 1
		if entry.Tracked then
			tracked += 1
		end
	end
	local main = def.Kind == "Main"
	if count >= (Quests.MaxActive or 20) and not main then
		OnlineNet.Toast(player, "Your quest log is full.", "Warn")
		return false
	end
	-- auto-track: a full tracker gives up one bounty (or, for a story quest, a side quest) to make room
	if tracked >= (Quests.MaxTracked or 5) and def.Kind ~= "Bounty" and not main then
		local giveUp: string? = nil
		for id, entry in q.Active do
			local other = Quests.Get(id)
			if entry.Tracked and other and (other.Kind == "Bounty" or (def.Kind == "Story" and other.Kind == "Side")) then
				if giveUp == nil or other.Kind == "Bounty" then
					giveUp = id
				end
			end
		end
		if giveUp then
			q.Active[giveUp].Tracked = false
			tracked -= 1
		end
	end
	q.Active[questId] = {
		Step = 1,
		Progress = table.create(#def.Steps[1].Objectives, 0),
		Tracked = main or tracked < (Quests.MaxTracked or 5),
		Day = Quests.Day(),
	}
	if def.Kind == "Bounty" and def.Weekly then
		table.insert(q.Weekly.Taken, questId)
	elseif def.Kind == "Bounty" then
		table.insert(q.Daily.Taken, questId)
	end
	primeTally(hero, def, q.Active[questId])
	update(player, def, "Accepted", { Quest = questView(hero, def, q.Active[questId]) })
	QuestService.StepChanged:Fire(player, questId, 1)
	settle(player, hero, q, questId)
	markDirty(player)
	publishSoon(player)
	QuestService.Accepted:Fire(player, questId)
	return true
end

function QuestService.TurnIn(player: Player, questId: any, npcId: string?): boolean
	if not Quests or type(questId) ~= "string" then
		return false
	end
	local def = Quests.Get(questId)
	local hero = heroOf(player)
	if not def or not hero then
		return false
	end
	local q = questsOf(hero)
	local entry = q.Active[questId]
	if not entry or not entry.Ready then
		return false
	end
	if def.TurnIn and npcId ~= def.TurnIn then
		return false
	end
	complete(player, hero, q, def)
	return true
end

function QuestService.Abandon(player: Player, questId: any)
	if not Quests or type(questId) ~= "string" then
		return
	end
	local def = Quests.Get(questId)
	local hero = heroOf(player)
	if not def or not hero then
		return
	end
	local q = questsOf(hero)
	if not q.Active[questId] then
		return
	end
	if def.Kind == "Main" then
		OnlineNet.Toast(player, "The main story can't be abandoned.", "Info")
		return
	end
	q.Active[questId] = nil
	if def.Kind == "Bounty" then
		local list = if def.Weekly then q.Weekly.Taken else q.Daily.Taken
		local at = table.find(list, questId)
		if at then
			table.remove(list, at) -- can be taken again today (this week)
		end
	end
	update(player, def, "Abandoned")
	markDirty(player)
	publishSoon(player)
end

function QuestService.DungeonCleared(player: Player, dungeonId: any)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or not Quests then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	local q = questsOf(hero)
	for id, entry in q.Active do
		local def = Quests.Get(id)
		if not def or entry.Ready then
			continue
		end
		for i, objective in objectivesOf(def, entry) do
			if objective.Type == "Dungeon" then
				local zone = getZone(objZone(def, objective))
				local gateId = zone and zone.Gate and zone.Gate.Id
				if dungeonId == nil or dungeonId == objective.Dungeon or (gateId ~= nil and dungeonId == gateId) then
					addProgress(player, hero, q, id, i, 1)
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Credit: kills, the position poll
----------------------------------------------------------------------------------------------------

local function playerOf(source: any): Player?
	if typeof(source) ~= "Instance" then
		return nil
	end
	local player = Players:GetPlayerFromCharacter(source)
	if player then
		return player
	end
	local owner = source:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value then
		return Players:GetPlayerFromCharacter(owner.Value)
	end
	return nil
end

local function onDamaged(target: Model, amount: number, source: Model?)
	if typeof(target) ~= "Instance" or target:GetAttribute("IsMob") ~= true or not (amount and amount > 0) then
		return
	end
	local player = playerOf(source)
	if not player then
		return
	end
	local set = tags[target]
	if not set then
		set = {}
		tags[target] = set
	end
	set[player] = true
end

local function truthy(v: any): boolean
	return v ~= nil and v ~= false and v ~= ""
end

local function mobMatches(objective: any, mobId: string?, camp: any): boolean
	if objective.Mob and objective.Mob ~= mobId then
		return false
	end
	if objective.Camp and objective.Camp ~= camp then
		return false
	end
	return true
end

local function onMobDied(model: Model, killer: Model?, mobId: any, runId: any)
	if not Quests or typeof(model) ~= "Instance" or runId ~= nil then
		return
	end
	local set = tags[model] or {}
	tags[model] = nil
	local killerPlayer = playerOf(killer)
	if killerPlayer then
		set[killerPlayer] = true
	end
	if next(set) == nil then
		return
	end
	-- wave 3 (PartyService): party members near the mob share the kill
	local party = getPartyService()
	if party and type(party.ExpandCredit) == "function" then
		pcall(party.ExpandCredit, set, model)
	end
	local id = if type(mobId) == "string" then mobId else model:GetAttribute("MobId")
	local zoneId = model:GetAttribute("ZoneId")
	local camp = model:GetAttribute("Camp")
	local elite = truthy(model:GetAttribute("Elite"))
	local worldBoss = model:GetAttribute("WorldBoss")
	local isBoss = model:GetAttribute("Boss") == true or worldBoss ~= nil
	for player in set do
		if not inWorld(player) then
			continue
		end
		local hero = heroOf(player)
		if not hero then
			continue
		end
		local q = questsOf(hero)
		for questId, entry in q.Active do
			local def = Quests.Get(questId)
			if not def or entry.Ready then
				continue
			end
			for i, objective in objectivesOf(def, entry) do
				local t = objective.Type
				local where = objZone(def, objective)
				if zoneId ~= nil and where ~= nil and where ~= zoneId then
					continue
				end
				if t == "Kill" and mobMatches(objective, id, camp) then
					addProgress(player, hero, q, questId, i, 1)
				elseif t == "KillElite" and elite and mobMatches(objective, id, camp) then
					addProgress(player, hero, q, questId, i, 1)
				elseif t == "KillBoss" and isBoss then
					if (objective.Boss and objective.Boss == worldBoss) or (not objective.Boss and objective.Mob == id) then
						addProgress(player, hero, q, questId, i, 1)
					end
				elseif t == "Collect" and mobMatches(objective, id, camp) then
					if rng:NextNumber() < (tonumber(objective.Chance) or 1) then
						addProgress(player, hero, q, questId, i, 1, "Collected")
					end
				end
			end
		end
	end
end

local function pollPlayer(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	local q = questsOf(hero)
	local position = rootPosition(player)
	for questId, entry in q.Active do
		local def = Quests.Get(questId)
		if not def or entry.Ready then
			continue
		end
		for i, objective in objectivesOf(def, entry) do
			local t = objective.Type
			if have(entry, i) >= Quests.Need(objective) then
				continue
			end
			if t == "Explore" and position and typeof(objective.Position) == "Vector3" then
				local where = objZone(def, objective)
				local zone = getZone(where)
				local target = zone and zoneWorld(zone, objective.Position)
				local zoneId = player:GetAttribute("OnlineZone")
				if target and (zoneId == nil or zoneId == where) then
					local d = position - target
					if Vector3.new(d.X, 0, d.Z).Magnitude <= (objective.Radius or 20) then
						addProgress(player, hero, q, questId, i, Quests.Need(objective))
					end
				end
			elseif (t == "Waypoint" or t == "ReachLevel" or t == "Enter" or t == "Patron" or t == "Faction") and instantDone(player, hero, def, objective) then
				addProgress(player, hero, q, questId, i, Quests.Need(objective))
			elseif t == "Tally" then
				local now = math.min(tallyHave(hero, entry, i, objective), Quests.Need(objective))
				local before = have(entry, i)
				if now > before then
					addProgress(player, hero, q, questId, i, now - before)
				end
			end
			if q.Active[questId] ~= entry or entry.Ready then
				break -- the quest moved on (next step, ready or complete)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Dialog entries (NpcService)
----------------------------------------------------------------------------------------------------

local function continueChoice(): any
	return { Text = "Continue.", Icon = "›", Run = function()
		return "Root"
	end }
end

-- A Talk / Deliver objective's conversation: its lines, then its flavour Replies (each answered, then back to the
-- NPC), then Continue.
local function talkNode(objective: any): any
	local choices = {}
	for _, reply in (if type(objective.Replies) == "table" then objective.Replies else {}) do
		if type(reply) == "table" and type(reply.Text) == "string" then
			table.insert(choices, { Text = reply.Text, Icon = "?", Kind = "Ask", Run = function()
				return { Lines = reply.Lines or { "..." }, Choices = { continueChoice() }, NoLeave = true }
			end })
		end
	end
	table.insert(choices, continueChoice())
	return { Lines = objective.Lines or { "..." }, Choices = choices, NoLeave = true }
end

-- A Choice objective's conversation: its lines, then its Options; picking one records it in Hero.Story.Choices[Key],
-- finishes the objective and answers with that option's lines.
choiceNode = function(player: Player, hero: any, q: any, questId: string, index: number, step: number, objective: any): any
	local choices = {}
	for _, option in (if type(objective.Options) == "table" then objective.Options else {}) do
		if type(option) == "table" and type(option.Text) == "string" then
			table.insert(choices, { Text = option.Text, Icon = "›", Kind = "Talk", Run = function()
				local now = q.Active[questId]
				if now and now.Step == step and not now.Ready and have(now, index) < Quests.Need(objective) then
					if type(hero.Story) ~= "table" then
						hero.Story = {}
					end
					if type(hero.Story.Choices) ~= "table" then
						hero.Story.Choices = {}
					end
					if type(objective.Key) == "string" and type(option.Id) == "string" then
						hero.Story.Choices[objective.Key] = option.Id
					end
					addProgress(player, hero, q, questId, index, Quests.Need(objective))
				end
				return { Lines = option.Lines or { "..." }, Choices = { continueChoice() }, NoLeave = true }
			end })
		end
	end
	if #choices == 0 then
		table.insert(choices, continueChoice())
	end
	return { Lines = objective.Lines or { "..." }, Choices = choices, NoLeave = true }
end

function QuestService.DialogEntries(player: Player, npcId: string): { any }
	local entries = {}
	local hero = heroOf(player)
	if not hero or not Quests then
		return entries
	end
	local q = questsOf(hero)
	ensureDaily(player, hero, q)
	-- turn-ins first
	for id, entry in q.Active do
		local def = Quests.Get(id)
		if def and entry.Ready and def.TurnIn == npcId then
			table.insert(entries, {
				Text = def.Name, Icon = "?", Kind = "TurnIn",
				Open = function()
					return {
						Lines = def.Complete or { "Well done." },
						Quest = questView(hero, def, q.Active[id]),
						NoLeave = true,
						Choices = {
							{ Text = "Complete the quest.", Icon = "✔", Kind = "Complete", Run = function()
								QuestService.TurnIn(player, id, npcId)
								return "Root"
							end },
							{ Text = "Not yet.", Icon = "›", Run = function()
								return "Root"
							end },
						},
					}
				end,
			})
		end
	end
	-- Talk / Deliver objectives with this NPC
	for id, entry in q.Active do
		local def = Quests.Get(id)
		if not def or entry.Ready then
			continue
		end
		for i, objective in objectivesOf(def, entry) do
			if isTalk(objective) and objective.Npc == npcId and have(entry, i) < Quests.Need(objective) then
				local step = entry.Step
				local deliver = objective.Type == "Deliver"
				if objective.Type == "Choice" then
					table.insert(entries, {
						Text = objective.Choice or objective.Text, Icon = if def.Kind == "Main" then "★" else "…", Kind = "Talk",
						Open = function()
							return choiceNode(player, hero, q, id, i, step, objective)
						end,
					})
					continue
				end
				table.insert(entries, {
					Text = objective.Choice or (if deliver and objective.Item then `Hand over the {objective.Item}.` else objective.Text),
					Icon = if deliver then "◆" elseif def.Kind == "Main" then "★" else "…",
					Kind = "Talk",
					Open = function()
						local now = q.Active[id]
						if now and now.Step == step and not now.Ready then
							if objective.SetFlag then
								call(getNpcService(), "SetFlag", player, objective.SetFlag, true)
							end
							addProgress(player, hero, q, id, i, Quests.Need(objective))
						end
						return talkNode(objective)
					end,
				})
			end
		end
	end
	-- offers
	local offers = {}
	for _, def in Quests.Defs do
		if def.Giver == npcId and available(player, hero, q, def) then
			table.insert(offers, def)
		end
	end
	table.sort(offers, function(a, b)
		local ra = if a.Kind == "Main" then 0 elseif a.Kind == "Story" then 1 elseif a.Kind == "Side" then 2 else 3
		local rb = if b.Kind == "Main" then 0 elseif b.Kind == "Story" then 1 elseif b.Kind == "Side" then 2 else 3
		if ra ~= rb then
			return ra < rb
		end
		if (a.Order or 0) ~= (b.Order or 0) then
			return (a.Order or 0) < (b.Order or 0)
		end
		return a.Id < b.Id
	end)
	for _, def in offers do
		local offerNode: (lines: { string }?) -> any
		offerNode = function(lines: { string }?): any
			local choices = {
				{ Text = "Accept.", Icon = "✔", Kind = "Accept", Run = function()
					QuestService.Accept(player, def.Id, npcId)
					return "Root"
				end },
			}
			for _, ask in (if type(def.Ask) == "table" then def.Ask else {}) do
				if type(ask) == "table" and type(ask.Text) == "string" then
					table.insert(choices, { Text = ask.Text, Icon = "?", Kind = "Ask", Run = function()
						return offerNode(ask.Lines or { "..." })
					end })
				end
			end
			table.insert(choices, { Text = "Decline.", Icon = "›", Kind = "Decline", Run = function()
				return "Root"
			end })
			return {
				Lines = lines or def.Offer or { def.Summary },
				Quest = questView(hero, def, nil),
				NoLeave = true,
				Choices = choices,
			}
		end
		table.insert(entries, {
			Text = def.Name, Icon = "!", Kind = "Offer",
			Open = function()
				return offerNode(nil)
			end,
		})
	end
	-- quests the hero is too low for: say so instead of hiding them
	for _, def in Quests.Defs do
		if def.Giver == npcId and tooLow(player, hero, q, def) then
			table.insert(entries, {
				Text = `{def.Name} (level {def.MinLevel or 1})`, Icon = "!", Kind = "Locked",
				Open = function()
					return {
						Lines = { `Come back when you're stronger, champion. Level {def.MinLevel or 1}, at least.` },
						Quest = questView(hero, def, nil),
						Choices = { continueChoice() },
						NoLeave = true,
					}
				end,
			})
			break
		end
	end
	-- progress lines from the giver / the turn-in NPC
	for id, entry in q.Active do
		local def = Quests.Get(id)
		if def and not entry.Ready and def.Progress and (def.TurnIn == npcId or def.Giver == npcId) then
			table.insert(entries, {
				Text = def.Name, Icon = "…", Kind = "Progress",
				Open = function()
					return { Lines = def.Progress, Quest = questView(hero, def, q.Active[id]), Choices = { continueChoice() }, NoLeave = true }
				end,
			})
		end
	end
	return entries
end

----------------------------------------------------------------------------------------------------
-- Main story API (StoryService)
----------------------------------------------------------------------------------------------------

-- Adds progress to an objective of an active quest's current step (Escort legs, Defend seconds, a StoryBoss kill).
function QuestService.AddProgress(player: Player, questId: string, index: number, amount: number, event: string?)
	local hero = heroOf(player)
	if hero and Quests then
		addProgress(player, hero, questsOf(hero), questId, index, amount, event)
	end
end

-- Every unfinished objective of the hero's active (not ready) quests' current steps.
function QuestService.Objectives(player: Player): { any }
	local out = {}
	local hero = heroOf(player)
	if not hero or not Quests then
		return out
	end
	for id, entry in questsOf(hero).Active do
		local def = Quests.Get(id)
		if not def or entry.Ready then
			continue
		end
		for i, objective in objectivesOf(def, entry) do
			if have(entry, i) < Quests.Need(objective) then
				table.insert(out, { QuestId = id, Def = def, Entry = entry, Step = entry.Step, Index = i, Objective = objective, Have = have(entry, i) })
			end
		end
	end
	return out
end

-- Re-sends the quest state soon (StoryService after it changes what markers show).
function QuestService.PublishSoon(player: Player)
	publishSoon(player)
end

----------------------------------------------------------------------------------------------------
-- Interact objectives: quest objects in the world
----------------------------------------------------------------------------------------------------

local OBJECT_TAG = "QuestObject"
local OBJECT_RANGE = 16 -- server-side slack over the prompt's 10
local objectFolders: { [string]: Instance } = {} -- zoneId -> its QuestObjects folder
local interactZones: { [string]: boolean }? = nil

local function zonesWithObjects(): { [string]: boolean }
	if interactZones then
		return interactZones
	end
	local set = {}
	for _, def in (Quests and Quests.Defs or {}) do
		for _, step in def.Steps do
			for _, objective in step.Objectives do
				if objective.Type == "Interact" then
					local zoneId = objZone(def, objective)
					if zoneId then
						set[zoneId] = true
					end
				end
			end
		end
	end
	interactZones = set
	return set
end

local function objectPart(model: Model, name: string, shape: Enum.PartType?, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, neon: boolean?): BasePart
	local part = Instance.new("Part")
	part.Name = name
	if shape then
		part.Shape = shape
	end
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = if neon then Enum.Material.Neon else material
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = not neon
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = model
	return part
end

-- A small greybox object per Object kind, standing on the floor at `feet`; returns the model and the part that
-- carries the prompt.
local function buildObject(kind: string, feet: Vector3, yaw: number): (Model, BasePart)
	local model = Instance.new("Model")
	local base = CFrame.new(feet) * CFrame.Angles(0, yaw, 0)
	local stone = Color3.fromRGB(132, 128, 120)
	local glow = Color3.fromRGB(255, 196, 110)
	local main: BasePart
	if kind == "Lantern" then
		main = objectPart(model, "Post", nil, Vector3.new(1.3, 3, 1.3), base * CFrame.new(0, 1.5, 0), stone, Enum.Material.Slate)
		objectPart(model, "Firebox", nil, Vector3.new(1.6, 1.2, 1.6), base * CFrame.new(0, 3.6, 0), Color3.fromRGB(110, 106, 100), Enum.Material.Slate)
		objectPart(model, "Roof", Enum.PartType.Wedge, Vector3.new(2.4, 0.6, 2.4), base * CFrame.new(0, 4.5, 0), Color3.fromRGB(96, 92, 88), Enum.Material.Slate)
		objectPart(model, "Wick", Enum.PartType.Ball, Vector3.new(0.6, 0.6, 0.6), base * CFrame.new(0, 3.6, 0), glow, Enum.Material.Neon, true)
	elseif kind == "Shrine" or kind == "Altar" then
		main = objectPart(model, "Altar", nil, Vector3.new(4, 2, 2.4), base * CFrame.new(0, 1, 0), stone, Enum.Material.Marble)
		objectPart(model, "Top", nil, Vector3.new(4.6, 0.4, 2.9), base * CFrame.new(0, 2.2, 0), Color3.fromRGB(150, 144, 134), Enum.Material.Marble)
		objectPart(model, "Candle", Enum.PartType.Cylinder, Vector3.new(0.9, 0.35, 0.35), base * CFrame.new(-1.2, 2.85, 0) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(240, 232, 214), Enum.Material.SmoothPlastic)
		objectPart(model, "Flame", Enum.PartType.Ball, Vector3.new(0.4, 0.4, 0.4), base * CFrame.new(-1.2, 3.45, 0), glow, Enum.Material.Neon, true)
	elseif kind == "Cocoon" then
		main = objectPart(model, "Cocoon", Enum.PartType.Ball, Vector3.new(3.2, 3.2, 3.2), base * CFrame.new(0, 2.2, 0), Color3.fromRGB(232, 228, 220), Enum.Material.Fabric)
		objectPart(model, "Silk", Enum.PartType.Cylinder, Vector3.new(4, 0.25, 0.25), base * CFrame.new(0, 4, 0) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(246, 244, 240), Enum.Material.Fabric)
	elseif kind == "Grave" or kind == "Seal" then
		main = objectPart(model, "Stone", nil, Vector3.new(2.4, 3.4, 0.7), base * CFrame.new(0, 1.7, 0), Color3.fromRGB(112, 112, 116), Enum.Material.Slate)
		objectPart(model, "Mound", nil, Vector3.new(2.8, 0.5, 4), base * CFrame.new(0, 0.25, 1.8), Color3.fromRGB(86, 74, 60), Enum.Material.Ground)
		objectPart(model, "Ofuda", nil, Vector3.new(0.6, 1.6, 0.08), base * CFrame.new(0, 2.1, 0.4), Color3.fromRGB(250, 240, 210), Enum.Material.Neon, kind == "Seal")
	elseif kind == "Chest" then
		main = objectPart(model, "Chest", nil, Vector3.new(2.6, 1.5, 1.7), base * CFrame.new(0, 0.75, 0), Color3.fromRGB(110, 74, 44), Enum.Material.Wood)
		objectPart(model, "Lid", nil, Vector3.new(2.7, 0.4, 1.8), base * CFrame.new(0, 1.7, 0), Color3.fromRGB(96, 64, 38), Enum.Material.Wood)
		objectPart(model, "Band", nil, Vector3.new(0.3, 1.95, 1.85), base * CFrame.new(0, 1, 0), Color3.fromRGB(214, 168, 64), Enum.Material.Metal)
	elseif kind == "Urn" then
		main = objectPart(model, "Urn", Enum.PartType.Ball, Vector3.new(1.8, 1.8, 1.8), base * CFrame.new(0, 1.1, 0), Color3.fromRGB(176, 104, 64), Enum.Material.Slate)
		objectPart(model, "Neck", Enum.PartType.Cylinder, Vector3.new(0.8, 1, 1), base * CFrame.new(0, 2.2, 0) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(160, 92, 56), Enum.Material.Slate)
	elseif kind == "Brazier" then
		main = objectPart(model, "Stand", Enum.PartType.Cylinder, Vector3.new(2.6, 0.7, 0.7), base * CFrame.new(0, 1.3, 0) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(70, 66, 64), Enum.Material.Metal)
		objectPart(model, "Bowl", Enum.PartType.Cylinder, Vector3.new(0.6, 2.4, 2.4), base * CFrame.new(0, 2.8, 0) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(84, 78, 74), Enum.Material.Metal)
		objectPart(model, "Coals", Enum.PartType.Ball, Vector3.new(1.4, 0.6, 1.4), base * CFrame.new(0, 3.1, 0), Color3.fromRGB(120, 170, 200), Enum.Material.Neon, true)
	else -- "Item": something small half-buried, glinting
		main = objectPart(model, "Item", nil, Vector3.new(1.4, 0.7, 1), base * CFrame.new(0, 0.35, 0) * CFrame.Angles(0, 0, math.rad(12)), Color3.fromRGB(150, 120, 80), Enum.Material.Wood)
		objectPart(model, "Glint", Enum.PartType.Ball, Vector3.new(0.5, 0.5, 0.5), base * CFrame.new(0.3, 0.8, 0), Color3.fromRGB(255, 236, 170), Enum.Material.Neon, true)
	end
	model.PrimaryPart = main
	return model, main
end

local function onObjectTriggered(player: Player, model: Model)
	if not Quests or not inWorld(player) then
		return
	end
	local questId = model:GetAttribute("QuestId")
	local step = model:GetAttribute("Step")
	local index = model:GetAttribute("Objective")
	local slot = model:GetAttribute("Slot")
	local def = type(questId) == "string" and Quests.Get(questId)
	local hero = heroOf(player)
	if not def or not hero then
		return
	end
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local pivot = model:GetPivot().Position
	if not (root and root:IsA("BasePart")) or (root.Position - pivot).Magnitude > OBJECT_RANGE then
		return
	end
	local q = questsOf(hero)
	local entry = q.Active[questId]
	local objective = entry and not entry.Ready and entry.Step == step and objectivesOf(def, entry)[index]
	if not objective or objective.Type ~= "Interact" then
		OnlineNet.Toast(player, "Nothing here for you right now.", "Info")
		return
	end
	if have(entry, index) >= Quests.Need(objective) then
		return
	end
	local key = `{step}:{index}:{slot}`
	if type(entry.Used) ~= "table" then
		entry.Used = {}
	end
	if table.find(entry.Used, key) then
		OnlineNet.Toast(player, "You've already done that here.", "Info")
		return
	end
	table.insert(entry.Used, key)
	addProgress(player, hero, q, questId, index, 1, "Interacted")
end

local function spawnObjects(zoneId: string, zone: any)
	local folder = Instance.new("Folder")
	folder.Name = "QuestObjects"
	for _, def in Quests.Defs do
		for stepIndex, step in def.Steps do
			for index, objective in step.Objectives do
				if objective.Type ~= "Interact" or objZone(def, objective) ~= zoneId then
					continue
				end
				for slot, p in Quests.Positions(objective) do
					local world = zoneWorld(zone, p)
					if not world then
						continue
					end
					local feet = Vector3.new(world.X, tonumber(zone.FloorY) or world.Y, world.Z)
					local yaw = math.rad(((slot * 67 + index * 31) % 360))
					local model, main = buildObject(tostring(objective.Object or "Item"), feet, yaw)
					model.Name = `{def.Id}_{stepIndex}_{index}_{slot}`
					model:SetAttribute("QuestId", def.Id)
					model:SetAttribute("Step", stepIndex)
					model:SetAttribute("Objective", index)
					model:SetAttribute("Slot", slot)
					model:SetAttribute("ZoneId", zoneId)
					model:SetAttribute("Object", tostring(objective.Object or "Item"))
					local prompt = Instance.new("ProximityPrompt")
					prompt.Name = "QuestPrompt"
					prompt.ActionText = tostring(objective.Prompt or "Use")
					prompt.ObjectText = tostring(objective.Name or objective.Item or objective.Object or "")
					prompt.KeyboardKeyCode = Enum.KeyCode.F
					prompt.HoldDuration = 0.6
					prompt.MaxActivationDistance = 10
					prompt.RequiresLineOfSight = false
					prompt.Parent = main
					prompt.Triggered:Connect(function(player: Player)
						local ok, err = pcall(onObjectTriggered, player, model)
						if not ok then
							warnOnce("interact", `quest object failed: {err}`)
						end
					end)
					model.Parent = folder
					CollectionService:AddTag(model, OBJECT_TAG)
				end
			end
		end
	end
	folder.Parent = zone.Folder
	objectFolders[zoneId] = folder
end

local function pollObjects()
	if not Quests then
		return
	end
	for zoneId in zonesWithObjects() do
		local zone = getZone(zoneId)
		if zone and zone.Built and typeof(zone.Folder) == "Instance" and zone.Folder.Parent then
			local folder = objectFolders[zoneId]
			if not folder or folder.Parent ~= zone.Folder then
				if folder then
					folder:Destroy()
				end
				local ok, err = pcall(spawnObjects, zoneId, zone)
				if not ok then
					warnOnce("objects:" .. zoneId, `placing the quest objects of {zoneId} failed: {err}`)
					local stub = Instance.new("Folder")
					stub.Name = "QuestObjects"
					stub.Parent = zone.Folder
					objectFolders[zoneId] = stub -- a rebuild retries
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- First entry: offer the first story quest from anywhere
----------------------------------------------------------------------------------------------------

local function firstQuest(): any
	local default = "Outskirts"
	local ok, index = pcall(function()
		return require(ReplicatedStorage.Shared.Online.Zones.Index)
	end)
	if ok and type(index) == "table" and type(index.Default) == "string" then
		default = index.Default
	end
	return Quests.Story(default)[1]
end

local function autoOffer(player: Player)
	local hero = heroOf(player)
	if not hero or not Quests or not inWorld(player) then
		return
	end
	local q = questsOf(hero)
	if q.AutoOffered then
		return
	end
	if next(q.Active) ~= nil or next(q.Done) ~= nil then
		q.AutoOffered = true -- not a new hero
		markDirty(player)
		return
	end
	local def = firstQuest()
	if not def or not available(player, hero, q, def) then
		return
	end
	local npc = Npcs and Npcs.Get(def.Giver)
	OnlineNet.Fire(player, "QuestOffer", {
		Quest = questView(hero, def, nil),
		From = npc and npc.Name or nil,
		FromId = def.Giver,
		Portrait = npc and npc.Portrait or nil,
		Lines = def.Offer or { def.Summary },
		FirstTime = true,
	})
end

local function onAcceptOffer(player: Player, questId: any)
	if not Quests or not OnlineNet.IsString(questId, 40) then
		return
	end
	local hero = heroOf(player)
	local def = firstQuest()
	if not hero or not def or def.Id ~= questId then
		return
	end
	local q = questsOf(hero)
	if q.AutoOffered then
		return
	end
	q.AutoOffered = true
	markDirty(player)
	QuestService.Accept(player, questId, def.Giver)
end

local function onDeclineOffer(player: Player)
	local hero = heroOf(player)
	if hero and Quests then
		local q = questsOf(hero)
		if not q.AutoOffered then
			q.AutoOffered = true
			markDirty(player)
			OnlineNet.Toast(player, "Captain Nebet waits in Helios' Rest: look for the gold ! over her head.", "Info")
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local function inRangeOf(player: Player, npcId: string?): boolean
	if not npcId then
		return true
	end
	local npcs = getNpcService()
	if not npcs or type(npcs.InRange) ~= "function" then
		return false
	end
	local ok, near = pcall(npcs.InRange, player, npcId, 20)
	return ok and near == true
end

local function onAccept(player: Player, questId: any)
	if not OnlineNet.IsString(questId, 40) or not Quests then
		return
	end
	local def = Quests.Get(questId)
	if def and inRangeOf(player, def.Giver) then
		QuestService.Accept(player, questId, def.Giver)
	end
end

local function onTurnIn(player: Player, questId: any)
	if not OnlineNet.IsString(questId, 40) or not Quests then
		return
	end
	local def = Quests.Get(questId)
	if def and inRangeOf(player, def.TurnIn) then
		QuestService.TurnIn(player, questId, def.TurnIn)
	end
end

local function onAbandon(player: Player, questId: any)
	if OnlineNet.IsString(questId, 40) then
		QuestService.Abandon(player, questId)
	end
end

local function onTrack(player: Player, questId: any, on: any)
	if not OnlineNet.IsString(questId, 40) or (on ~= nil and type(on) ~= "boolean") then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	local q = questsOf(hero)
	local entry = q.Active[questId]
	if not entry then
		return
	end
	local def = Quests.Get(questId)
	if def and def.Kind == "Main" then
		entry.Tracked = true -- the main story stays pinned
		publishSoon(player)
		return
	end
	local want = if on == nil then not entry.Tracked else on
	if want and not entry.Tracked then
		local tracked = 0
		for otherId, other in q.Active do
			local otherDef = Quests.Get(otherId)
			if other.Tracked and not (otherDef and otherDef.Kind == "Main") then
				tracked += 1
			end
		end
		if tracked >= (Quests.MaxTracked or 5) then
			OnlineNet.Toast(player, `You can track {Quests.MaxTracked or 5} quests at a time.`, "Warn")
			return
		end
	end
	entry.Tracked = want
	markDirty(player)
	publishSoon(player)
end

local function onDebug(player: Player, op: any, questId: any)
	if not OnlineNet.IsStudio or not OnlineNet.IsString(op, 20) then
		return
	end
	local hero = heroOf(player)
	if not hero or not Quests then
		return
	end
	local q = questsOf(hero)
	if op == "reset" then
		hero.Quests = nil
		local npc = hero.Npcs
		if type(npc) == "table" then
			npc.Flags = {}
		end
		markDirty(player)
		publishSoon(player)
		OnlineNet.Toast(player, "Quests reset.", "Info")
		return
	end
	if op == "use" then
		-- DEBUG (Studio, bot tooling): use the nearest quest object in range, as its prompt would
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local best, bestD = nil, OBJECT_RANGE
		for _, folder in objectFolders do
			for _, model in folder:GetChildren() do
				if model:IsA("Model") and root and root:IsA("BasePart") then
					local d = (model:GetPivot().Position - root.Position).Magnitude
					if d <= bestD then
						best, bestD = model, d
					end
				end
			end
		end
		if best then
			onObjectTriggered(player, best)
		end
		return
	end
	if not OnlineNet.IsString(questId, 40) then
		return
	end
	local def = Quests.Get(questId)
	if not def then
		return
	end
	if op == "accept" then
		for _, required in def.Requires or {} do
			q.Done[required] = true
		end
		if def.Kind == "Bounty" and def.Weekly then
			ensureWeekly(player, hero, q)
			if not table.find(q.Weekly.Offered, questId) then
				table.insert(q.Weekly.Offered, questId)
			end
		elseif def.Kind == "Bounty" then
			ensureDaily(player, hero, q)
			if not table.find(q.Daily.Offered, questId) then
				table.insert(q.Daily.Offered, questId)
			end
		end
		QuestService.Accept(player, questId)
	elseif op == "complete" or op == "finish" then
		local entry = q.Active[questId]
		if not entry then
			return
		end
		-- every step's objectives done; "finish" also turns it in
		for _ = 1, #def.Steps do
			if entry.Ready then
				break
			end
			for i, objective in objectivesOf(def, entry) do
				entry.Progress[i] = Quests.Need(objective)
			end
			settle(player, hero, q, questId)
		end
		if op == "finish" and q.Active[questId] then
			QuestService.TurnIn(player, questId, def.TurnIn)
		end
		markDirty(player)
		publishSoon(player)
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local dungeonHooked = false
local function hookDungeon()
	if dungeonHooked then
		return
	end
	local gates = getDungeonGateService()
	local signal = gates and gates.DungeonCleared
	if type(signal) == "table" and type(signal.Connect) == "function" then
		dungeonHooked = true
		signal:Connect(function(who: any, dungeonId: any)
			if typeof(who) == "Instance" and who:IsA("Player") then
				QuestService.DungeonCleared(who, dungeonId)
			elseif type(who) == "table" then
				for key, value in who do
					local p = if typeof(value) == "Instance" then value elseif typeof(key) == "Instance" then key else nil
					if p and p:IsA("Player") then
						QuestService.DungeonCleared(p, dungeonId)
					end
				end
			end
		end)
	end
end

function QuestService.Start()
	if started then
		return
	end
	started = true
	if not Quests then
		return
	end
	OnlineNet.Start()
	OnlineNet.On("GetState", QuestService.Publish)
	OnlineNet.On("AcceptQuest", onAccept)
	OnlineNet.On("AbandonQuest", onAbandon)
	OnlineNet.On("TrackQuest", onTrack)
	OnlineNet.On("TurnIn", onTurnIn)
	OnlineNet.On("DebugQuest", onDebug)
	OnlineNet.On("AcceptOffer", onAcceptOffer)
	OnlineNet.On("DeclineOffer", onDeclineOffer)

	local combat = getCombatService()
	if combat and type(combat.DamagedListeners) == "table" then
		table.insert(combat.DamagedListeners, onDamaged)
	else
		warn("[QuestService] CombatService.DamagedListeners unavailable; only killers get quest credit.")
	end
	local mobs = getMobService()
	if mobs and mobs.Died and type(mobs.Died.Connect) == "function" then
		mobs.Died:Connect(onMobDied)
	else
		warn("[QuestService] MobService.Died unavailable; kill objectives won't count this session.")
	end

	local function watch(player: Player)
		player:GetAttributeChangedSignal("InWorld"):Connect(function()
			if player:GetAttribute("InWorld") == true then
				task.delay(1.5, function()
					if player.Parent == Players then
						QuestService.Publish(player) -- markers need the built zone
					end
				end)
				task.delay(4, function()
					if player.Parent == Players then
						local ok, err = pcall(autoOffer, player)
						if not ok then
							warnOnce("offer", `auto-offer failed: {err}`)
						end
					end
				end)
			end
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(player)
		pending[player] = nil
		for _, set in tags do
			set[player] = nil
		end
	end)

	task.spawn(function()
		-- DungeonGateService starts after this service: hook its signal once it's there
		for _ = 1, 20 do
			hookDungeon()
			if dungeonHooked then
				break
			end
			task.wait(3)
		end
	end)
	task.spawn(function()
		local sinceDaily = 0
		local sinceObjects = 0
		while true do
			task.wait(POLL)
			sinceDaily += POLL
			sinceObjects += POLL
			if sinceObjects >= 2 then
				sinceObjects = 0
				local ok, err = pcall(pollObjects)
				if not ok then
					warnOnce("objects", `quest objects poll failed: {err}`)
				end
			end
			local daily = sinceDaily >= DAILY_CHECK
			if daily then
				sinceDaily = 0
			end
			for _, player in Players:GetPlayers() do
				if inWorld(player) then
					local ok, err = pcall(pollPlayer, player)
					if not ok then
						warnOnce("poll", `poll failed: {err}`)
					end
					if daily then
						local hero = heroOf(player)
						if hero and ensureDaily(player, hero, questsOf(hero)) then
							OnlineNet.Toast(player, "New bounties are posted on the town boards.", "Info")
							publishSoon(player)
						end
						if hero and ensureWeekly(player, hero, questsOf(hero)) then
							OnlineNet.Toast(player, "New weekly contracts are posted on the Helios' Rest board.", "Info")
							publishSoon(player)
						end
					end
				end
			end
		end
	end)
end

return QuestService
