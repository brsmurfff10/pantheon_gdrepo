-- Pantheon Online achievements, titles, daily tasks and the login streak (roblox/ONLINE.md "Wave 3: the Living World",
-- stream E). Definitions: Shared/Online/Achievements.
--
-- Hero data (ProfileService.Active(player); Version 3 fields): Achievements = { [id] = unlock time }, Tally =
-- { [statKey] = number }, Title = achievementId?, Login = { Last, Streak, Claimed } (UTC days), Dailies = { Day,
-- Tasks = { taskId }, Base = { [statKey] = number } (the tally when the day began), Done = { [taskId] = true } }.
--
-- PUBLIC API (any service may call it; every call is safe before the profile loads: it is ignored):
--   AchievementService.Progress(player, statKey, amount?)    adds `amount` (default 1) to a "sum" stat, then unlocks
--                                                            whatever it completes. Use it for things you count.
--   AchievementService.SetMax(player, statKey, value)       raises a "max" stat to `value` (levels, percentages,
--                                                            counts recomputed from scratch); never lowers it.
--   AchievementService.Get(player, statKey) -> number
--   AchievementService.Has(player, achievementId) -> boolean
--   AchievementService.Unlock(player, achievementId) -> boolean   (forced; debug / scripted moments)
--   AchievementService.Title(player) -> string?               the equipped title's display text
--   AchievementService.Points(player) -> number               the hero's achievement points (LeaderboardService)
--   Earned titles (Wave 9, Stream C): titles granted outside achievements (rift season milestones, arena season
--   rewards) live in Hero.Endgame.Titles (EndgameData). SetTitle("T:<text>") equips one of them (stored as
--   hero.Title = "T:<text>"); "Journal" lists them as ExtraTitles = { text }.
--   AchievementService.Publish(player)                         re-sends "Journal"
--   AchievementService.Unlocked                                Signal (player, achievementId)
--   Stat keys and what feeds them: see the header of Shared/Online/Achievements. Builder D (world events) calls
--   Progress(player, "WorldEvents") for every participant when an event ends and Progress(player, "WorldEventWins")
--   when it was won (optionally Progress(player, "Event:<eventId>")); builder C (trades) calls Progress(player,
--   "Trades") for both sides of a completed trade. A statKey is [%w_:%-] up to 64 characters.
--
-- Fed here: kills of world / Online-run mobs (CombatService.DamagedListeners tags + MobService.Died; Kills, EliteKills,
--   BossKills (WorldBoss attribute), Kill:<mobId>, Family:<family>, PartyKills), ProgressionService.LevelChanged
--   (Level), LoadoutService.Changed (AbilitiesLearned, MaxRank), QuestService.Completed (QuestsCompleted,
--   BountiesCompleted, Quest:<id>), DungeonGateService.DungeonCleared (DungeonsCleared, PartyDungeons), the PartyId
--   player attribute (Partied), a 1 s poll (GoldEarned from the profile's gold going up, Waypoints, ZonesDiscovered,
--   Explored:<zone> via DiscoveryService.Count), MountService (MountsOwned), the login streak (LoginStreak), daily
--   tasks (DailiesDone), unlocks (Achievements).
-- Rewards on unlock: Gold (InventoryService.AddGold), Essence (LoadoutService.AddEssence), Rune (LoadoutService.
--   GrantRune), Mount (MountService.Grant), Pet (PetService.Grant; ONLINE.md "Mounts and Companions").
--   MountService / PetService also feed MountsOwned, MountRides, PetsOwned and PetMaxLevel. Login rewards' gold is x Leveling.Power(level).
-- Titles: player attribute Title = the equipped title's text (nameplates draw it; builder C).
--
-- OnlineAction handled: GetState / GetJournal (re-send "Journal"), SetTitle(achievementId | ""), ClaimDaily().
--   Studio only: DebugAchievement(id | "all"), DebugStat(statKey, amount), DebugStreak(streak), DebugResetJournal().
-- OnlineEvent fired:
--   "Journal" { Achievements = { [id] = time }, Tally = { [statKey] = number } (the keys the definitions use),
--               Title = id | false, Points, Dailies = { Day, ResetIn, Tasks = { { Id, Have, Need, Done } } },
--               Login = { Streak, Index (1-7: today's reward), Claimable } }
--   "AchievementUnlocked" { Id }                         the client draws the unlock toast with its fanfare
--   "DailyDone" { Id }                                   a daily task finished (its rewards were paid)
--   "DailyReward" { Streak, Index, Claimable, Gold, Essence?, Rune? }   on entering the world while claimable, and
--               { Claimed = true, ... } after ClaimDaily
--   "Toast"
-- Debug (TrainingService.RegisterDebugCommand, Studio's ServerStorage.DebugCommand):
--   UnlockAchievement(playerName?, id | "all"), AchievementProgress(playerName?, statKey, amount?),
--   SetLoginStreak(playerName?, streak), ResetJournal(playerName?)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Achievements = require(ReplicatedStorage.Shared.Online.Achievements)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getLoadoutService = OnlineNet.Lazy("Online/LoadoutService")
local getProgressionService = OnlineNet.Lazy("Online/ProgressionService")
local getQuestService = OnlineNet.Lazy("Online/QuestService")
local getDungeonGateService = OnlineNet.Lazy("Online/DungeonGateService")
local getDiscoveryService = OnlineNet.Lazy("Online/DiscoveryService")
local getMountService = OnlineNet.Lazy("Online/MountService")
local getPetService = OnlineNet.Lazy("Online/PetService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getMobService = OnlineNet.Lazy("Trials/MobService")
local getTrainingService = OnlineNet.Lazy("TrainingService")
local getEndgameData = OnlineNet.Lazy("Online/EndgameData")

local AchievementService = {}
AchievementService.Unlocked = Signal.new() -- (player, achievementId)

local MAX_TALLY_KEYS = 400 -- ProfileService keeps this many
local PUBLISH_GAP = 0.4
local POLL_EVERY = 1
local ZONES = { "Outskirts", "Yomi", "Asphodel" }

local started = false
local publishPending: { [Player]: boolean } = {}
local lastGold: { [Player]: number } = {}
local tags: { [Model]: { [Player]: boolean } } = setmetatable({}, { __mode = "k" }) :: any

-- the tally keys the definitions read (sent to the client)
local trackedKeys: { string } = {}
do
	local seen = {}
	local function track(key: string)
		if not seen[key] then
			seen[key] = true
			table.insert(trackedKeys, key)
		end
	end
	for _, def in Achievements.List() do
		track(def.Stat)
	end
	for _, job in Achievements.Dailies do
		track(job.Stat)
	end
end

----------------------------------------------------------------------------------------------------
-- Hero data
----------------------------------------------------------------------------------------------------

local function heroOf(player: Player): any
	local profiles = getProfileService()
	if not profiles or typeof(player) ~= "Instance" or not player:IsA("Player") then
		return nil
	end
	local ok, hero = pcall(profiles.Active, player)
	if not ok or type(hero) ~= "table" then
		return nil
	end
	-- a hero loaded before Version 3 code ran in this server (hot reload) or a blank one: make the fields exist
	hero.Achievements = if type(hero.Achievements) == "table" then hero.Achievements else {}
	hero.Tally = if type(hero.Tally) == "table" then hero.Tally else {}
	hero.Mounts = if type(hero.Mounts) == "table" then hero.Mounts else {}
	if type(hero.Login) ~= "table" then
		hero.Login = { Last = 0, Streak = 0, Claimed = 0 }
	end
	if type(hero.Dailies) ~= "table" then
		hero.Dailies = { Day = 0, Tasks = {}, Base = {}, Done = {} }
	end
	return hero
end

local function markDirty(player: Player)
	local profiles = getProfileService()
	if profiles then
		pcall(profiles.MarkDirty, player)
	end
end

local function saveSoon(player: Player)
	local profiles = getProfileService()
	if profiles and type(profiles.SaveSoon) == "function" then
		pcall(profiles.SaveSoon, player)
	end
end

local function validKey(statKey: any): boolean
	return typeof(statKey) == "string" and #statKey > 0 and #statKey <= 64 and string.match(statKey, "^[%w_:%-]+$") ~= nil
end

local function countKeys(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

----------------------------------------------------------------------------------------------------
-- Journal event
----------------------------------------------------------------------------------------------------

local function points(hero: any): number
	local total = 0
	for id in hero.Achievements do
		local def = Achievements.Get(id)
		if def then
			total += def.Points
		end
	end
	return total
end

function AchievementService.Points(player: Player): number
	local hero = heroOf(player)
	return if hero then points(hero) else 0
end

-- Titles granted outside achievements (EndgameData's Hero.Endgame.Titles), sorted.
local function extraTitles(player: Player): { string }
	local list = {}
	local endgame = getEndgameData()
	if endgame and type(endgame.Titles) == "function" then
		local ok, titles = pcall(endgame.Titles, player)
		if ok and type(titles) == "table" then
			for text, on in titles do
				if type(text) == "string" and on == true then
					table.insert(list, text)
				end
			end
		end
	end
	table.sort(list)
	return list
end

local EXTRA_PREFIX = "T:"

local function dailyView(hero: any): any
	local daily = hero.Dailies
	local tasks = {}
	for _, id in daily.Tasks do
		local job = Achievements.DailyGet(id)
		if job then
			local have = math.max((hero.Tally[job.Stat] or 0) - (daily.Base[job.Stat] or 0), 0)
			table.insert(tasks, { Id = id, Have = math.min(have, job.Need), Need = job.Need, Done = daily.Done[id] == true })
		end
	end
	return { Day = daily.Day, ResetIn = 86400 - (os.time() % 86400), Tasks = tasks }
end

local function loginView(hero: any): any
	local today = Achievements.Day()
	local streak = math.max(hero.Login.Streak, 1)
	local _, index = Achievements.LoginReward(streak)
	return { Streak = hero.Login.Streak, Index = index, Claimable = hero.Login.Claimed < today and hero.Login.Last == today }
end

function AchievementService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	local tally = {}
	for _, key in trackedKeys do
		tally[key] = hero.Tally[key] or 0
	end
	local unlocked = {}
	for id, at in hero.Achievements do
		if Achievements.Get(id) then
			unlocked[id] = at
		end
	end
	OnlineNet.Fire(player, "Journal", {
		Achievements = unlocked,
		Tally = tally,
		Title = hero.Title or false,
		Points = points(hero),
		ExtraTitles = extraTitles(player),
		Dailies = dailyView(hero),
		Login = loginView(hero),
	})
end

local function publishSoon(player: Player)
	if publishPending[player] then
		return
	end
	publishPending[player] = true
	task.delay(PUBLISH_GAP, function()
		publishPending[player] = nil
		if player.Parent then
			AchievementService.Publish(player)
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Titles
----------------------------------------------------------------------------------------------------

function AchievementService.Title(player: Player): string?
	local hero = heroOf(player)
	if hero and type(hero.Title) == "string" and string.sub(hero.Title, 1, #EXTRA_PREFIX) == EXTRA_PREFIX then
		local text = string.sub(hero.Title, #EXTRA_PREFIX + 1)
		return if table.find(extraTitles(player), text) then text else nil
	end
	return hero and hero.Title and Achievements.TitleOf(hero.Title) or nil
end

local function applyTitle(player: Player)
	player:SetAttribute("Title", AchievementService.Title(player))
end

local function setTitle(player: Player, id: any)
	local hero = heroOf(player)
	if not hero then
		return
	end
	if id == "" or id == false or id == nil then
		hero.Title = nil
	elseif OnlineNet.IsString(id, 64) and hero.Achievements[id] and Achievements.TitleOf(id) then
		hero.Title = id
	elseif OnlineNet.IsString(id, 80) and string.sub(id, 1, #EXTRA_PREFIX) == EXTRA_PREFIX
		and table.find(extraTitles(player), string.sub(id, #EXTRA_PREFIX + 1)) then
		hero.Title = id
	else
		OnlineNet.Toast(player, "You haven't earned that title.", "Warn")
		return
	end
	applyTitle(player)
	markDirty(player)
	publishSoon(player)
end

----------------------------------------------------------------------------------------------------
-- Rewards
----------------------------------------------------------------------------------------------------

local function grantRewards(player: Player, rewards: any, source: string)
	if type(rewards) ~= "table" then
		return
	end
	if rewards.Gold and rewards.Gold > 0 then
		local inventory = getInventoryService()
		if inventory then
			pcall(inventory.AddGold, player, rewards.Gold)
		end
	end
	local loadout = getLoadoutService()
	if rewards.Essence and rewards.Essence > 0 and loadout then
		pcall(loadout.AddEssence, player, rewards.Essence)
	end
	if rewards.Rune and loadout then
		local id = if type(rewards.Rune) == "table" then rewards.Rune.Id else rewards.Rune
		local count = if type(rewards.Rune) == "table" then rewards.Rune.Count or 1 else 1
		pcall(loadout.GrantRune, player, id, count)
	end
	if rewards.Mount then
		local mounts = getMountService()
		if mounts and type(mounts.Grant) == "function" then
			pcall(mounts.Grant, player, rewards.Mount, source)
		end
	end
	if rewards.Pet then
		local pets = getPetService()
		if pets and type(pets.Grant) == "function" then
			pcall(pets.Grant, player, rewards.Pet, source)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Stats and unlocks
----------------------------------------------------------------------------------------------------

local checkStat: (Player, any, string) -> ()

local function unlock(player: Player, hero: any, def: any, quiet: boolean?): boolean
	if hero.Achievements[def.Id] then
		return false
	end
	hero.Achievements[def.Id] = os.time()
	grantRewards(player, def.Rewards, "Achievement")
	markDirty(player)
	saveSoon(player)
	if not quiet then
		OnlineNet.Fire(player, "AchievementUnlocked", { Id = def.Id })
	end
	AchievementService.Unlocked:Fire(player, def.Id)
	-- the meta stat
	local count = 0
	for id in hero.Achievements do
		if Achievements.Get(id) and id ~= "godforged" then
			count += 1
		end
	end
	if count > (hero.Tally.Achievements or 0) then
		hero.Tally.Achievements = count
		checkStat(player, hero, "Achievements")
	end
	publishSoon(player)
	return true
end

local function checkDailies(player: Player, hero: any, statKey: string)
	local daily = hero.Dailies
	for _, id in daily.Tasks do
		local job = Achievements.DailyGet(id)
		if job and job.Stat == statKey and not daily.Done[id] then
			local have = (hero.Tally[statKey] or 0) - (daily.Base[statKey] or 0)
			if have >= job.Need then
				daily.Done[id] = true
				grantRewards(player, job.Rewards, "Daily")
				OnlineNet.Fire(player, "DailyDone", { Id = id })
				hero.Tally.DailiesDone = (hero.Tally.DailiesDone or 0) + 1
				checkStat(player, hero, "DailiesDone")
				markDirty(player)
			end
		end
	end
end

checkStat = function(player: Player, hero: any, statKey: string)
	local value = hero.Tally[statKey] or 0
	for _, def in Achievements.ForStat(statKey) do
		if not hero.Achievements[def.Id] and value >= def.Need then
			unlock(player, hero, def)
		end
	end
	checkDailies(player, hero, statKey)
end

local function roomFor(hero: any, statKey: string): boolean
	return hero.Tally[statKey] ~= nil or countKeys(hero.Tally) < MAX_TALLY_KEYS
end

function AchievementService.Progress(player: Player, statKey: string, amount: number?)
	if not validKey(statKey) then
		return
	end
	local n = if amount == nil then 1 else amount
	if not OnlineNet.IsNumber(n, 0, 1e12) or n == 0 then
		return
	end
	local hero = heroOf(player)
	if not hero or not roomFor(hero, statKey) then
		return
	end
	hero.Tally[statKey] = math.min((hero.Tally[statKey] or 0) + n, 1e15)
	markDirty(player)
	checkStat(player, hero, statKey)
	publishSoon(player)
end

function AchievementService.SetMax(player: Player, statKey: string, value: number)
	if not validKey(statKey) or not OnlineNet.IsNumber(value, 0, 1e15) then
		return
	end
	local hero = heroOf(player)
	if not hero or value <= (hero.Tally[statKey] or 0) or not roomFor(hero, statKey) then
		return
	end
	hero.Tally[statKey] = value
	markDirty(player)
	checkStat(player, hero, statKey)
	publishSoon(player)
end

function AchievementService.Get(player: Player, statKey: string): number
	local hero = heroOf(player)
	return if hero and validKey(statKey) then hero.Tally[statKey] or 0 else 0
end

function AchievementService.Has(player: Player, id: string): boolean
	local hero = heroOf(player)
	return hero ~= nil and hero.Achievements[id] ~= nil
end

function AchievementService.Unlock(player: Player, id: string): boolean
	local hero = heroOf(player)
	local def = Achievements.Get(id)
	if not hero or not def then
		return false
	end
	return unlock(player, hero, def)
end

-- Every definition whose stat already meets its need (stats set while this service was missing, old heroes).
local function recheckAll(player: Player, hero: any)
	for _, def in Achievements.List() do
		if not hero.Achievements[def.Id] and (hero.Tally[def.Stat] or 0) >= def.Need then
			unlock(player, hero, def)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Daily tasks and the login streak
----------------------------------------------------------------------------------------------------

local function rollDay(player: Player, hero: any): boolean
	local today = Achievements.Day()
	local changed = false
	-- login streak
	local login = hero.Login
	if login.Last ~= today then
		login.Streak = if login.Last == today - 1 then login.Streak + 1 else 1
		login.Last = today
		changed = true
		if (hero.Tally.LoginStreak or 0) < login.Streak then
			hero.Tally.LoginStreak = login.Streak
			checkStat(player, hero, "LoginStreak")
		end
	end
	-- daily tasks
	local daily = hero.Dailies
	if daily.Day ~= today then
		daily.Day = today
		daily.Tasks = Achievements.DailyPick(today, player.UserId)
		daily.Done = {}
		daily.Base = {}
		for _, id in daily.Tasks do
			local job = Achievements.DailyGet(id)
			if job then
				daily.Base[job.Stat] = hero.Tally[job.Stat] or 0
			end
		end
		changed = true
	end
	if changed then
		markDirty(player)
	end
	return changed
end

local function loginOffer(player: Player, hero: any, claimed: boolean?): any
	local reward, index = Achievements.LoginReward(math.max(hero.Login.Streak, 1))
	local level = tonumber(hero.Level) or 1
	return {
		Streak = hero.Login.Streak,
		Index = index,
		Claimable = hero.Login.Claimed < Achievements.Day() and hero.Login.Last == Achievements.Day(),
		Claimed = claimed or nil,
		Gold = if reward.Gold then math.floor(reward.Gold * Leveling.Power(level)) else nil,
		Essence = reward.Essence,
		Rune = reward.Rune,
	}
end

local function offerLogin(player: Player)
	local hero = heroOf(player)
	if hero and hero.Login.Claimed < Achievements.Day() and player:GetAttribute("InWorld") == true then
		OnlineNet.Fire(player, "DailyReward", loginOffer(player, hero))
	end
end

local function claimDaily(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	rollDay(player, hero)
	local today = Achievements.Day()
	if hero.Login.Claimed >= today then
		OnlineNet.Toast(player, "You've already claimed today's reward. Come back tomorrow!", "Warn")
		return
	end
	local offer = loginOffer(player, hero, true)
	hero.Login.Claimed = today
	grantRewards(player, { Gold = offer.Gold, Essence = offer.Essence, Rune = offer.Rune }, "Login")
	markDirty(player)
	saveSoon(player)
	offer.Claimable = false
	OnlineNet.Fire(player, "DailyReward", offer)
	publishSoon(player)
end

----------------------------------------------------------------------------------------------------
-- Feeds
----------------------------------------------------------------------------------------------------

local function playerOf(source: Model?): Player?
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
	local list = tags[target]
	if not list then
		list = {}
		tags[target] = list
	end
	list[player] = true
end

local function inParty(player: Player): boolean
	local party = player:GetAttribute("PartyId")
	return typeof(party) == "string" and party ~= ""
end

local function onMobDied(model: Model, killer: Model?, mobId: string?, _runId: string?)
	if typeof(model) ~= "Instance" then
		return
	end
	local world = model:GetAttribute("World") == true or model:GetAttribute("OnlineRun") == true
	if not world then
		return
	end
	local credited = tags[model] or {}
	tags[model] = nil
	local killerPlayer = playerOf(killer)
	if killerPlayer then
		credited[killerPlayer] = true
	end
	local id = mobId or model:GetAttribute("MobId")
	local family = Achievements.FamilyOf(id)
	local elite = model:GetAttribute("Elite") == true
	local boss = model:GetAttribute("WorldBoss") ~= nil
	for player in credited do
		if player.Parent == Players and (player:GetAttribute("InWorld") == true or player:GetAttribute("InOnlineRun") == true) then
			AchievementService.Progress(player, "Kills", 1)
			if typeof(id) == "string" then
				AchievementService.Progress(player, "Kill:" .. id, 1)
			end
			if family then
				AchievementService.Progress(player, "Family:" .. family, 1)
			end
			if elite then
				AchievementService.Progress(player, "EliteKills", 1)
			end
			if boss then
				AchievementService.Progress(player, "BossKills", 1)
			end
			if inParty(player) then
				AchievementService.Progress(player, "PartyKills", 1)
			end
		end
	end
end

local function recountAbilities(player: Player, hero: any)
	if type(hero) ~= "table" or type(hero.Abilities) ~= "table" then
		return
	end
	local learned, best = 0, 0
	for _, entry in hero.Abilities do
		learned += 1
		if type(entry) == "table" and tonumber(entry.Rank) then
			best = math.max(best, entry.Rank)
		end
	end
	AchievementService.SetMax(player, "AbilitiesLearned", learned)
	AchievementService.SetMax(player, "MaxRank", best)
end

local function onQuestCompleted(player: Player, questId: string)
	AchievementService.Progress(player, "QuestsCompleted", 1)
	local okQuests, Quests = pcall(function()
		return require(ReplicatedStorage.Shared.Online.Quests)
	end)
	local def = okQuests and type(Quests) == "table" and Quests.Get(questId)
	if def and def.Kind == "Bounty" then
		AchievementService.Progress(player, "BountiesCompleted", 1)
	elseif typeof(questId) == "string" then
		AchievementService.SetMax(player, "Quest:" .. questId, 1)
	end
end

local function onDungeonCleared(who: any, _realmId: string?)
	local list = if typeof(who) == "Instance" then { who } elseif type(who) == "table" then who else {}
	for _, player in list do
		if typeof(player) == "Instance" and player:IsA("Player") then
			AchievementService.Progress(player, "DungeonsCleared", 1)
			if inParty(player) then
				AchievementService.Progress(player, "PartyDungeons", 1)
			end
		end
	end
end

-- The 1 s poll: gold earned, waypoints, map discovery, day rollover.
local function poll(player: Player)
	local hero = heroOf(player)
	local profiles = getProfileService()
	local profile = profiles and profiles.Get(player)
	if not hero or not profile then
		lastGold[player] = nil
		return
	end
	local gold = tonumber(profile.Gold) or 0
	local before = lastGold[player]
	lastGold[player] = gold
	if before and gold > before then
		AchievementService.Progress(player, "GoldEarned", gold - before)
	end
	if rollDay(player, hero) then
		publishSoon(player)
		offerLogin(player)
	end
	if type(hero.Waypoints) == "table" then
		AchievementService.SetMax(player, "Waypoints", countKeys(hero.Waypoints))
	end
	if type(hero.Discovered) == "table" then
		local zones = 0
		for _, cells in hero.Discovered do
			if type(cells) == "table" and #cells > 0 then
				zones += 1
			end
		end
		AchievementService.SetMax(player, "ZonesDiscovered", zones)
	end
	local discovery = getDiscoveryService()
	if discovery and type(discovery.Count) == "function" and player:GetAttribute("InWorld") == true then
		for _, zoneId in ZONES do
			local ok, found, total = pcall(discovery.Count, player, zoneId)
			if ok and type(found) == "number" and type(total) == "number" and total > 0 then
				AchievementService.SetMax(player, "Explored:" .. zoneId, math.floor(100 * found / total))
			end
		end
	end
	if inParty(player) then
		AchievementService.SetMax(player, "Partied", 1)
	end
end

local function onHeroReady(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	lastGold[player] = nil
	rollDay(player, hero)
	AchievementService.SetMax(player, "Level", tonumber(hero.Level) or 1)
	recountAbilities(player, hero)
	local mounts = 0
	for _ in hero.Mounts do
		mounts += 1
	end
	AchievementService.SetMax(player, "MountsOwned", mounts)
	recheckAll(player, hero)
	applyTitle(player)
	AchievementService.Publish(player)
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function debugTarget(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function debugUnlock(player: Player, id: any): number
	local hero = heroOf(player)
	if not hero then
		return 0
	end
	local n = 0
	if id == "all" then
		for _, def in Achievements.List() do
			if unlock(player, hero, def, true) then
				n += 1
			end
		end
		AchievementService.Publish(player)
		OnlineNet.Toast(player, `[Debug] {n} achievements unlocked.`, "Info")
	elseif Achievements.Get(id) then
		n = if unlock(player, hero, Achievements.Get(id)) then 1 else 0
	else
		-- the first locked one (to see the toast)
		for _, def in Achievements.List() do
			if not hero.Achievements[def.Id] then
				n = if unlock(player, hero, def) then 1 else 0
				break
			end
		end
	end
	return n
end

local function debugStreak(player: Player, streak: any)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsInt(streak, 1, 1000) then
		return
	end
	local today = Achievements.Day()
	hero.Login.Streak = streak
	hero.Login.Last = today
	hero.Login.Claimed = 0
	if (hero.Tally.LoginStreak or 0) < streak then
		hero.Tally.LoginStreak = streak
		checkStat(player, hero, "LoginStreak")
	end
	markDirty(player)
	AchievementService.Publish(player)
	OnlineNet.Fire(player, "DailyReward", loginOffer(player, hero))
end

local function debugReset(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	hero.Achievements = {}
	hero.Tally = {}
	hero.Title = nil
	hero.Login = { Last = 0, Streak = 0, Claimed = 0 }
	hero.Dailies = { Day = 0, Tasks = {}, Base = {}, Done = {} }
	markDirty(player)
	onHeroReady(player)
	OnlineNet.Toast(player, "[Debug] Journal reset.", "Info")
end

local function registerDebugCommands()
	local training = getTrainingService()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	training.RegisterDebugCommand("UnlockAchievement", function(name: any, id: any)
		local player = debugTarget(name)
		return if player then debugUnlock(player, id) else "no player"
	end)
	training.RegisterDebugCommand("AchievementProgress", function(name: any, statKey: any, amount: any)
		local player = debugTarget(name)
		if not player then
			return "no player"
		end
		AchievementService.Progress(player, statKey, tonumber(amount) or 1)
		return AchievementService.Get(player, statKey)
	end)
	training.RegisterDebugCommand("SetLoginStreak", function(name: any, streak: any)
		local player = debugTarget(name)
		if player then
			debugStreak(player, tonumber(streak) or 1)
		end
		return player ~= nil
	end)
	training.RegisterDebugCommand("ResetJournal", function(name: any)
		local player = debugTarget(name)
		if player then
			debugReset(player)
		end
		return player ~= nil
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function watchPlayer(player: Player)
	player:GetAttributeChangedSignal("PartyId"):Connect(function()
		if inParty(player) then
			AchievementService.SetMax(player, "Partied", 1)
		end
	end)
	player:GetAttributeChangedSignal("InWorld"):Connect(function()
		if player:GetAttribute("InWorld") == true then
			local hero = heroOf(player)
			if hero then
				rollDay(player, hero)
				AchievementService.Publish(player)
				task.delay(2.5, offerLogin, player) -- after the zone banner
			end
		end
	end)
end

function AchievementService.Start()
	if started then
		return
	end
	started = true

	local profiles = getProfileService()
	if profiles then
		profiles.Loaded:Connect(function(player)
			task.defer(onHeroReady, player)
		end)
		profiles.ActiveChanged:Connect(function(player)
			task.defer(onHeroReady, player)
		end)
	end
	local progression = getProgressionService()
	if progression and progression.LevelChanged then
		progression.LevelChanged:Connect(function(player, level)
			AchievementService.SetMax(player, "Level", tonumber(level) or 1)
		end)
	end
	local loadout = getLoadoutService()
	if loadout and loadout.Changed then
		loadout.Changed:Connect(function(player, hero)
			recountAbilities(player, hero)
		end)
	end
	local quests = getQuestService()
	if quests and quests.Completed then
		quests.Completed:Connect(onQuestCompleted)
	end
	local gates = getDungeonGateService()
	if gates and gates.DungeonCleared then
		gates.DungeonCleared:Connect(onDungeonCleared)
	end
	local combat = getCombatService()
	if combat and type(combat.DamagedListeners) == "table" then
		table.insert(combat.DamagedListeners, onDamaged)
	end
	local mobs = getMobService()
	if mobs and mobs.Died then
		mobs.Died:Connect(onMobDied)
	end

	OnlineNet.On("GetState", function(player)
		AchievementService.Publish(player)
	end)
	OnlineNet.On("GetJournal", function(player)
		AchievementService.Publish(player)
	end)
	OnlineNet.On("SetTitle", setTitle)
	OnlineNet.On("ClaimDaily", claimDaily)
	OnlineNet.On("DebugAchievement", function(player, id)
		if OnlineNet.IsStudio then
			debugUnlock(player, id)
		end
	end)
	OnlineNet.On("DebugStat", function(player, statKey, amount)
		if OnlineNet.IsStudio then
			AchievementService.Progress(player, statKey, tonumber(amount) or 1)
		end
	end)
	OnlineNet.On("DebugStreak", function(player, streak)
		if OnlineNet.IsStudio then
			debugStreak(player, streak)
		end
	end)
	OnlineNet.On("DebugResetJournal", function(player)
		if OnlineNet.IsStudio then
			debugReset(player)
		end
	end)
	if OnlineNet.IsStudio then
		task.defer(registerDebugCommands)
	end

	for _, player in Players:GetPlayers() do
		watchPlayer(player)
		task.defer(onHeroReady, player)
	end
	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerRemoving:Connect(function(player)
		lastGold[player] = nil
		publishPending[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(POLL_EVERY)
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(poll, player)
				if not ok then
					warn(`[AchievementService] poll failed for {player.Name}: {err}`)
				end
			end
		end
	end)
end

return AchievementService
