-- Pantheon Online Season Pass and weekly tasks (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass").
-- Data: Shared/Online/BattlePass. Client: Controllers/Online/BattlePassUi.
--
-- Saved account-wide in profile.BattlePass (ProfileService keeps it as an opaque table; string keys only):
--   { Season = id, Xp = n, Premium = bool, Free = { ["tier"] = true }, Prem = { ["tier"] = true },
--     Seen = { [statKey] = tally value already paid for }, Weekly = { Week, Tasks = { id }, Base = { [stat] = n },
--     Done = { [id] = true } } }
-- A new season id (BattlePass.Season(): Shared/Online/Seasons when present, else the default) resets the pass.
--
-- Pass XP: every POLL seconds the hero's achievement tallies (AchievementService.Get) are compared with Seen; each
-- increase of a BattlePass.TallyXp stat pays its XP (the first look only records the values: nothing retroactive).
-- Weekly tasks finish on the same tallies (progress = tally - Base at the week's start) and pay Weekly.Rewards
-- (gold x Leveling.Power(level), Essence) and Weekly.Xp pass XP. Other services may call BattlePassService.AddXp.
--
-- OnlineAction handled: GetState / GetPass (re-send), ClaimPassTier(track "Free" | "Premium", tier), ClaimPassAll(),
--   BuyPremiumPass() (BattlePass.PremiumCost Ambrosia through CosmeticService.SpendAmbrosia). Studio only:
--   DebugPassXp(n).
-- OnlineEvent fired: "BattlePass" { Season, Name, EndsAt?, Xp, Tier, Into, XpPerTier, Tiers, Premium, PremiumCost,
--   Free = { tier }, Prem = { tier }, Weekly = { Week, ResetIn, Tasks = { { Id, Text, Have, Need, Done } } } },
--   "PassXp" { Amount, Sources = { { Key, Amount } }, Tier, TierUp? }, "Toast".
-- API: BattlePassService.AddXp(player, amount, sourceKey?), BattlePassService.Publish(player), Start().
-- Debug (TrainingService.RegisterDebugCommand): PassXp(playerName?, n), PassReset(playerName?).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BattlePass = require(ReplicatedStorage.Shared.Online.BattlePass)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getAchievementService = OnlineNet.Lazy("Online/AchievementService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getLoadoutService = OnlineNet.Lazy("Online/LoadoutService")
local getCosmeticService = OnlineNet.Lazy("Online/CosmeticService")
local getTrainingService = OnlineNet.Lazy("TrainingService")

local Cosmetics: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Cosmetics)
	Cosmetics = if ok then result else nil
end

local BattlePassService = {}

local POLL = 2
local ACTION_COOLDOWN = 0.3
local MAX_XP = 1e9

local started = false
local lastAction: { [Player]: number } = {}
local cleaned: { [any]: string } = setmetatable({}, { __mode = "k" }) :: any -- pass table -> season it was checked for

local function call(module: any, fn: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[fn]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[fn], ...)
	if not ok then
		warn(`[BattlePassService] {fn} failed: {result}`)
	end
	return ok, result
end

local function int(v: any, lo: number, hi: number): number
	local n = tonumber(v)
	if not n or n ~= n then
		return lo
	end
	return math.clamp(math.floor(n), lo, hi)
end

local function boolMap(t: any): { [string]: boolean }
	local out = {}
	if type(t) == "table" then
		for k, v in t do
			if v == true and tonumber(k) then
				out[tostring(math.floor(tonumber(k) :: number))] = true
			end
		end
	end
	return out
end

local function numMap(t: any): { [string]: number }
	local out = {}
	if type(t) == "table" then
		for k, v in t do
			if type(k) == "string" and tonumber(v) then
				out[k] = tonumber(v) :: number
			end
		end
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local function profileOf(player: Player): any
	local profiles = getProfileService()
	if not profiles then
		return nil
	end
	local ok, loaded = call(profiles, "IsLoaded", player)
	if not ok or not loaded then
		return nil
	end
	local _, profile = call(profiles, "Get", player)
	return if type(profile) == "table" then profile else nil
end

local function heroOf(player: Player): any
	local profiles = getProfileService()
	local _, hero = call(profiles, "Active", player)
	return if type(hero) == "table" then hero else nil
end

-- profile.BattlePass, sanitized in place and rolled to the current season (nil before the profile loads).
local function passOf(player: Player): any
	local profile = profileOf(player)
	if not profile then
		return nil
	end
	local pass = profile.BattlePass
	if type(pass) ~= "table" then
		pass = {}
		profile.BattlePass = pass
	end
	local season = BattlePass.Season()
	if cleaned[pass] ~= season then
		cleaned[pass] = season
		if pass.Season ~= season then
			-- a new season (or a new pass): start over; Seen is kept so old tallies don't pay out
			pass.Season = season
			pass.Xp = 0
			pass.Premium = false
			pass.Free = {}
			pass.Prem = {}
		end
		pass.Xp = int(pass.Xp, 0, MAX_XP)
		pass.Premium = pass.Premium == true
		pass.Free = boolMap(pass.Free)
		pass.Prem = boolMap(pass.Prem)
		pass.Seen = numMap(pass.Seen)
		local weekly = if type(pass.Weekly) == "table" then pass.Weekly else {}
		pass.Weekly = {
			Week = int(weekly.Week, 0, 1e7),
			Tasks = {},
			Base = numMap(weekly.Base),
			Done = {},
		}
		for _, id in (type(weekly.Tasks) == "table" and weekly.Tasks or {}) do
			if BattlePass.WeeklyGet(id) then
				table.insert(pass.Weekly.Tasks, id)
			end
		end
		for id, v in (type(weekly.Done) == "table" and weekly.Done or {}) do
			if v == true and BattlePass.WeeklyGet(id) then
				pass.Weekly.Done[id] = true
			end
		end
	end
	return pass
end

local function markDirty(player: Player, soon: boolean?)
	local profiles = getProfileService()
	if profiles then
		call(profiles, "MarkDirty", player)
		if soon then
			call(profiles, "SaveSoon", player)
		end
	end
end

local function tally(player: Player, statKey: string): number?
	local achievements = getAchievementService()
	if not achievements then
		return nil
	end
	local ok, value = call(achievements, "Get", player, statKey)
	return if ok and type(value) == "number" then value else nil
end

local function weeklyView(player: Player, pass: any): any
	local tasks = {}
	for _, id in pass.Weekly.Tasks do
		local task = BattlePass.WeeklyGet(id)
		if task then
			local have = math.max((tally(player, task.Stat) or 0) - (pass.Weekly.Base[task.Stat] or 0), 0)
			table.insert(tasks, {
				Id = id,
				Text = task.Text,
				Have = math.min(have, task.Need),
				Need = task.Need,
				Done = pass.Weekly.Done[id] == true,
			})
		end
	end
	return { Week = pass.Weekly.Week, ResetIn = BattlePass.WeekResetIn(), Tasks = tasks }
end

local function claimedList(map: { [string]: boolean }): { number }
	local out = {}
	for k in map do
		table.insert(out, tonumber(k) :: number)
	end
	table.sort(out)
	return out
end

function BattlePassService.Publish(player: Player)
	local pass = passOf(player)
	if not pass then
		return
	end
	local season, name, endsAt = BattlePass.Season()
	local tier, into = BattlePass.TierOf(pass.Xp)
	OnlineNet.Fire(player, "BattlePass", {
		Season = season,
		Name = name,
		EndsAt = endsAt,
		Xp = pass.Xp,
		Tier = tier,
		Into = into,
		XpPerTier = BattlePass.XpPerTier,
		Tiers = BattlePass.Tiers,
		Premium = pass.Premium,
		PremiumCost = BattlePass.PremiumCost,
		Free = claimedList(pass.Free),
		Prem = claimedList(pass.Prem),
		Weekly = weeklyView(player, pass),
	})
end

----------------------------------------------------------------------------------------------------
-- XP
----------------------------------------------------------------------------------------------------

-- Adds pass XP (sources: { { Key, Amount } } for the client's "+XP" line). Returns the new tier.
local function addXp(player: Player, pass: any, amount: number, sources: { any }): number
	local before = BattlePass.TierOf(pass.Xp)
	pass.Xp = math.min(pass.Xp + math.max(math.floor(amount), 0), MAX_XP)
	local after = BattlePass.TierOf(pass.Xp)
	markDirty(player, after > before)
	OnlineNet.Fire(player, "PassXp", {
		Amount = math.floor(amount),
		Sources = sources,
		Tier = after,
		TierUp = if after > before then true else nil,
	})
	if after > before then
		OnlineNet.Toast(player, `★ Season Pass tier {after} reached! Open the pass to claim your rewards.`, "Level")
	end
	return after
end

function BattlePassService.AddXp(player: Player, amount: number, sourceKey: string?)
	local pass = passOf(player)
	if not pass or not OnlineNet.IsNumber(amount, 1, 1e7) then
		return
	end
	addXp(player, pass, amount, { { Key = sourceKey or "Bonus", Amount = math.floor(amount) } })
	BattlePassService.Publish(player)
end

-- Rolls the weekly tasks over at a new week; true when changed.
local function rollWeek(player: Player, pass: any): boolean
	local week = BattlePass.Week()
	if pass.Weekly.Week == week and #pass.Weekly.Tasks > 0 then
		return false
	end
	pass.Weekly.Week = week
	pass.Weekly.Tasks = BattlePass.WeeklyPick(week, player.UserId)
	pass.Weekly.Done = {}
	pass.Weekly.Base = {}
	for _, id in pass.Weekly.Tasks do
		local task = BattlePass.WeeklyGet(id)
		if task then
			pass.Weekly.Base[task.Stat] = tally(player, task.Stat) or 0
		end
	end
	markDirty(player)
	return true
end

local function grantWeeklyRewards(player: Player)
	local rewards = BattlePass.Weekly.Rewards
	local hero = heroOf(player)
	local level = hero and tonumber(hero.Level) or 1
	if rewards.Gold then
		call(getInventoryService(), "AddGold", player, math.floor(rewards.Gold * Leveling.Power(level)))
	end
	if rewards.Essence then
		call(getLoadoutService(), "AddEssence", player, rewards.Essence)
	end
end

local function poll(player: Player)
	local pass = passOf(player)
	if not pass or not heroOf(player) then
		return
	end
	local changed = rollWeek(player, pass)
	-- tallies -> pass XP
	local gained = 0
	local sources = {}
	for statKey, xpEach in BattlePass.TallyXp do
		local value = tally(player, statKey)
		if value ~= nil then
			local seen = pass.Seen[statKey]
			if seen == nil or value < seen then
				pass.Seen[statKey] = value -- first look (or a reset journal): record only
				changed = true
			elseif value > seen then
				local amount = math.floor((value - seen) * xpEach)
				pass.Seen[statKey] = value
				if amount > 0 then
					gained += amount
					table.insert(sources, { Key = statKey, Amount = amount })
				end
				changed = true
			end
		end
	end
	-- weekly tasks
	for _, id in pass.Weekly.Tasks do
		local task = BattlePass.WeeklyGet(id)
		if task and not pass.Weekly.Done[id] then
			local have = (tally(player, task.Stat) or 0) - (pass.Weekly.Base[task.Stat] or 0)
			if have >= task.Need then
				pass.Weekly.Done[id] = true
				grantWeeklyRewards(player)
				gained += BattlePass.Weekly.Xp
				table.insert(sources, { Key = "Weekly", Amount = BattlePass.Weekly.Xp })
				OnlineNet.Toast(player, `◆ Weekly task complete: {task.Text}`, "Loot")
				changed = true
			end
		end
	end
	if gained > 0 then
		addXp(player, pass, gained, sources)
	end
	if changed then
		markDirty(player)
		BattlePassService.Publish(player)
	end
end

----------------------------------------------------------------------------------------------------
-- Claims
----------------------------------------------------------------------------------------------------

local function throttled(player: Player): boolean
	local now = os.clock()
	if now - (lastAction[player] or -math.huge) < ACTION_COOLDOWN then
		return true
	end
	lastAction[player] = now
	return false
end

local function cosmeticName(id: string): string?
	local def = Cosmetics and Cosmetics.Get(id)
	return def and def.Name or nil
end

-- Pays one reward; false when it can't be paid right now (no hero, a service missing).
local function grant(player: Player, reward: any): boolean
	local hero = heroOf(player)
	if not hero then
		return false
	end
	if reward.Gold then
		local level = tonumber(hero.Level) or 1
		local ok, done = call(getInventoryService(), "AddGold", player, math.floor(reward.Gold * Leveling.Power(level)))
		return ok and done ~= false
	elseif reward.Essence then
		local ok, done = call(getLoadoutService(), "AddEssence", player, reward.Essence)
		return ok and done ~= false
	elseif reward.Rune then
		local ok, done = call(getLoadoutService(), "GrantRune", player, reward.Rune, reward.Count or 1)
		return ok and done ~= false
	elseif reward.Cosmetic then
		local cosmetics = getCosmeticService()
		if not cosmetics then
			return false
		end
		local _, owns = call(cosmetics, "Owns", player, reward.Cosmetic)
		if owns then
			call(getLoadoutService(), "AddEssence", player, BattlePass.CosmeticDupeEssence)
			OnlineNet.Toast(player, `You already own {cosmeticName(reward.Cosmetic) or reward.Cosmetic}: +{BattlePass.CosmeticDupeEssence} Essence instead.`, "Info")
			return true
		end
		local ok, done = call(cosmetics, "Grant", player, reward.Cosmetic, "BattlePass")
		return ok and done == true
	end
	return false
end

-- Claims one tier of one track; returns the reward text or nil.
local function claimOne(player: Player, pass: any, track: string, tier: number): string?
	local reached = BattlePass.TierOf(pass.Xp)
	if tier < 1 or tier > reached then
		return nil
	end
	local key = tostring(tier)
	local list, claimed
	if track == "Free" then
		list, claimed = BattlePass.Free, pass.Free
	elseif track == "Premium" then
		if not pass.Premium then
			return nil
		end
		list, claimed = BattlePass.Premium, pass.Prem
	else
		return nil
	end
	local reward = list[tier]
	if not reward or claimed[key] then
		return nil
	end
	claimed[key] = true -- before paying: a yield can't pay twice
	if not grant(player, reward) then
		claimed[key] = nil
		return nil
	end
	return BattlePass.RewardText(reward, cosmeticName)
end

local function claimTier(player: Player, track: any, tier: any)
	if throttled(player) or not OnlineNet.IsOneOf(track, { "Free", "Premium" }) or not OnlineNet.IsInt(tier, 1, BattlePass.Tiers) then
		return
	end
	local pass = passOf(player)
	if not pass then
		return
	end
	local text = claimOne(player, pass, track, tier)
	if text then
		OnlineNet.Toast(player, `Season Pass tier {tier}: {text}`, "Loot")
		markDirty(player, true)
	else
		OnlineNet.Toast(player, "That reward can't be claimed yet.", "Warn")
	end
	BattlePassService.Publish(player)
end

local function claimAll(player: Player)
	if throttled(player) then
		return
	end
	local pass = passOf(player)
	if not pass then
		return
	end
	local count = 0
	local reached = BattlePass.TierOf(pass.Xp)
	for tier = 1, reached do
		if claimOne(player, pass, "Free", tier) then
			count += 1
		end
		if pass.Premium and claimOne(player, pass, "Premium", tier) then
			count += 1
		end
	end
	if count > 0 then
		OnlineNet.Toast(player, `Claimed {count} Season Pass reward{if count == 1 then "" else "s"}.`, "Loot")
		markDirty(player, true)
	else
		OnlineNet.Toast(player, "Nothing to claim yet.", "Info")
	end
	BattlePassService.Publish(player)
end

local function buyPremium(player: Player)
	if throttled(player) then
		return
	end
	local pass = passOf(player)
	if not pass then
		return
	end
	if pass.Premium then
		OnlineNet.Toast(player, "Your premium track is already unlocked.", "Info")
		return
	end
	local cosmetics = getCosmeticService()
	if not cosmetics or type(cosmetics.SpendAmbrosia) ~= "function" then
		OnlineNet.Toast(player, "The premium track can't be bought right now.", "Warn")
		return
	end
	local ok, spent = call(cosmetics, "SpendAmbrosia", player, BattlePass.PremiumCost, "BattlePass")
	if not ok or spent ~= true then
		OnlineNet.Toast(player, `Not enough Ambrosia ({BattlePass.PremiumCost} needed).`, "Warn")
		return
	end
	pass.Premium = true
	markDirty(player, true)
	OnlineNet.Toast(player, "★ Premium track unlocked! Every premium reward you've reached is ready to claim.", "Success")
	BattlePassService.Publish(player)
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function debugXp(player: Player, n: any): number
	local pass = passOf(player)
	local amount = tonumber(n) or BattlePass.XpPerTier
	if not pass or amount <= 0 then
		return 0
	end
	addXp(player, pass, math.min(amount, BattlePass.MaxXp()), { { Key = "Debug", Amount = math.floor(amount) } })
	BattlePassService.Publish(player)
	return pass.Xp
end

local function registerDebugCommands()
	local training = getTrainingService()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local function target(name: any): Player?
		if typeof(name) == "string" and name ~= "" then
			return Players:FindFirstChild(name) :: Player?
		end
		return Players:GetPlayers()[1]
	end
	training.RegisterDebugCommand("PassXp", function(name: any, n: any)
		local player = target(name)
		return if player then debugXp(player, n) else "no player"
	end)
	training.RegisterDebugCommand("PassReset", function(name: any)
		local player = target(name)
		local profile = player and profileOf(player)
		if not profile then
			return "no profile"
		end
		profile.BattlePass = {}
		markDirty(player :: Player)
		BattlePassService.Publish(player :: Player)
		return "reset"
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function BattlePassService.Start()
	if started then
		return
	end
	started = true

	OnlineNet.On("GetState", BattlePassService.Publish)
	OnlineNet.On("GetPass", BattlePassService.Publish)
	OnlineNet.On("ClaimPassTier", claimTier)
	OnlineNet.On("ClaimPassAll", claimAll)
	OnlineNet.On("BuyPremiumPass", buyPremium)
	OnlineNet.On("DebugPassXp", function(player, n)
		if OnlineNet.IsStudio then
			debugXp(player, n)
		end
	end)
	if OnlineNet.IsStudio then
		task.defer(registerDebugCommands)
	end

	local profiles = getProfileService()
	if profiles and profiles.Loaded then
		profiles.Loaded:Connect(function(player: Player)
			task.defer(BattlePassService.Publish, player)
		end)
	end
	Players.PlayerRemoving:Connect(function(player)
		lastAction[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(POLL)
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(poll, player)
				if not ok then
					warn(`[BattlePassService] poll failed for {player.Name}: {err}`)
				end
			end
		end
	end)
end

return BattlePassService
