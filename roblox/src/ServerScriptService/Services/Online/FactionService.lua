-- Pantheon Online: the hero side of the Faction War (roblox/ONLINE.md "Factions", project 5). Data in
-- Shared/Online/Factions; the warzone itself (shrines, soldiers, PvP rules, the weekly score) is WarService.
--
-- Hero.War (ProfileService) = {
--   Faction ("Concord" | "Pact" | nil), PledgedAt (unix), Pledges (count), Marks (War Marks), Earned (lifetime Marks),
--   Season (Seasons.Current id the Honor belongs to), Honor (this season), BestRank (any season), Kills, Deaths,
--   Captures, Bounties, PlayedWeek (the last war week the hero fought in), ClaimedWeek (the last week result claimed)
-- }
--
-- Pledging: OnlineAction "FactionPledge" (faction) near Eris (Npcs "WarHerald"; any NPC that opened the pledge screen in
-- Studio), level >= Factions.MinLevel. A re-pledge costs Factions.Repledge.Gold, waits Repledge.Cooldown (Studio:
-- StudioCooldown) after the last pledge and wipes this season's Honour; not while in the Sundered Fields. Sets the NPC
-- flags faction_pledged / faction_concord / faction_pact (Eris's dialog) and the player attribute Faction (Nameplates,
-- the character sheet, the Social panel, WarService). The quest "war_pledge" completes through its Faction objective.
--
-- The quartermaster: OnlineAction "WarVendorBuy" (entry id) near Eris or your banner's quartermaster: Factions.Vendor
-- entries for War Marks, gated by PvP rank (the best of this season's and BestRank). Set pieces and War Chests are
-- soulbound items; the mount, cape and title unlock through their hidden achievements (MountService / CosmeticService
-- grant on Achievement unlock).
--
-- PvP rank: Factions.RankOf(Honor) (player attribute WarRank; achievement stat WarRank by SetMax).
-- The weekly war: WarService closes each week and calls FactionService.SetWeekResult({ Week, Winner, Concord, Pact });
-- the winner's heroes get player attributes WarXpBonus / WarGoldFind (ProgressionService / LootService) for the week
-- after, and every hero who fought that week claims Marks / Honour once (Factions.War.Marks.WeekWin / WeekTook).
--
-- Network (OnlineNet): server -> client "War" (the hero's war summary, below), "FactionPledged" { Faction, First };
-- client -> server "WarInfo", "FactionPledge" (faction), "WarVendorBuy" (id).
-- "War" = { Faction?, Marks, Earned, Honor, Rank, RankName, RankInto, RankNeed, BestRank, Season, SeasonName, Kills,
--   Deaths, Captures, Bounties, CanPledge (level ok), MinLevel, RepledgeAt (unix, when a re-pledge opens), RepledgeGold,
--   Buff (this week's winner bonus, 0 or Factions.War.WeekBuff), LastWeek = { Week, Winner, Concord, Pact }?,
--   Week = WarService.WeekView() }
--
-- API: FactionService.Of(player) -> faction?, FactionService.Data(player) -> war?, FactionService.AddMarks(player, n,
-- reason?), FactionService.AddHonor(player, n), FactionService.AddStat(player, key, n), FactionService.Publish(player),
-- FactionService.SetWeekResult(result), FactionService.WeekResult() -> result?, FactionService.SetFaction(player,
-- faction?) (debug), FactionService.Pledged (Signal: player, faction).
-- Debug (Studio): FactionSet(name?, faction), WarMarks(n, name?).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Factions = require(ReplicatedStorage.Shared.Online.Factions)
local Seasons = require(ReplicatedStorage.Shared.Online.Seasons)
local Achievements = require(ReplicatedStorage.Shared.Online.Achievements)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getNpcs = OnlineNet.Lazy("Online/NpcService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getCraft = OnlineNet.Lazy("Online/CraftService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getQuests = OnlineNet.Lazy("Online/QuestService")
local getPortal = OnlineNet.Lazy("Online/PortalService")
local getWar = OnlineNet.Lazy("Online/WarService")
local getTraining = OnlineNet.Lazy("TrainingService")

local FactionService = {}
FactionService.Pledged = Signal.new() -- (player, faction)

local W = Factions.War
local VENDOR_RANGE = 20
local MAX_COUNT = 1e9

local weekResult: any = nil -- the last closed week's result (WarService)

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn("[FactionService] " .. message)
	end
end

local function call(module: any, name: string, ...): (boolean, any, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil, nil
	end
	local results = table.pack(pcall(module[name], ...))
	if not results[1] then
		warnOnce("call:" .. name .. tostring(results[2]), `{name} failed: {results[2]}`)
	end
	return results[1], results[2], results[3]
end

local function heroOf(player: Player): any
	local ok, hero = call(getProfile(), "Hero", player)
	return if ok and type(hero) == "table" then hero else nil
end

local function markDirty(player: Player)
	call(getProfile(), "MarkDirty", player)
end

local function count(v: any): number
	return math.clamp(math.floor(tonumber(v) or 0), 0, MAX_COUNT)
end

local function seasonId(): string
	local season = Seasons.Current()
	return if season then season.Id else "Offseason"
end

-- The hero's War table, sanitized in place (and rolled to the current season).
local function warOf(hero: any): any
	if type(hero.War) ~= "table" then
		hero.War = {}
	end
	local war = hero.War
	if not Factions.IsValid(war.Faction) then
		war.Faction = nil
	end
	for _, key in { "PledgedAt", "Pledges", "Marks", "Earned", "Honor", "BestRank", "Kills", "Deaths", "Captures", "Bounties", "PlayedWeek", "ClaimedWeek" } do
		war[key] = count(war[key])
	end
	local season = seasonId()
	if war.Season ~= season then
		war.Season = season
		war.Honor = 0
	end
	war.BestRank = math.max(war.BestRank, Factions.RankOf(war.Honor))
	return war
end

function FactionService.Data(player: Player): any
	local hero = heroOf(player)
	return if hero then warOf(hero) else nil
end

function FactionService.Of(player: Player): string?
	local war = FactionService.Data(player)
	return if war then war.Faction else nil
end

local function levelOf(player: Player): number
	local hero = heroOf(player)
	return if hero then tonumber(hero.Level) or 1 else 1
end

local function repledgeCooldown(): number
	return if OnlineNet.IsStudio then Factions.Repledge.StudioCooldown else Factions.Repledge.Cooldown
end

----------------------------------------------------------------------------------------------------
-- Attributes and publishing
----------------------------------------------------------------------------------------------------

local function buffFor(faction: string?): number
	if faction and type(weekResult) == "table" and weekResult.Winner == faction then
		return W.WeekBuff
	end
	return 0
end

local function applyAttributes(player: Player)
	local war = FactionService.Data(player)
	local faction = war and war.Faction
	player:SetAttribute("Faction", faction)
	player:SetAttribute("WarRank", if war and faction then Factions.RankOf(war.Honor) else nil)
	local buff = buffFor(faction)
	player:SetAttribute("WarXpBonus", if buff > 0 then buff else nil)
	player:SetAttribute("WarGoldFind", if buff > 0 then buff else nil)
end

function FactionService.Publish(player: Player)
	local war = FactionService.Data(player)
	if not war then
		return
	end
	applyAttributes(player)
	local rank = Factions.RankOf(war.Honor)
	local into, need = Factions.RankProgress(war.Honor)
	local season = Seasons.Current()
	local _, weekView = call(getWar(), "WeekView")
	-- the one-off unlocks (mount, cloak, title) this hero already owns: the quartermaster shows them OWNED
	local owned = {}
	if war.Faction then
		for _, entry in Factions.Vendor do
			local side = entry[war.Faction]
			if type(side) == "table" and side.Achievement then
				local ok, has = call(getAchievements(), "Has", player, side.Achievement)
				if ok and has == true then
					table.insert(owned, entry.Id)
				end
			end
		end
	end
	OnlineNet.Fire(player, "War", {
		Owned = owned,
		Faction = war.Faction,
		Marks = war.Marks,
		Earned = war.Earned,
		Honor = war.Honor,
		Rank = rank,
		RankName = Factions.RankName(war.Faction, rank),
		RankInto = into,
		RankNeed = need,
		BestRank = war.BestRank,
		Season = war.Season,
		SeasonName = if season then season.Name else "Between seasons",
		Kills = war.Kills,
		Deaths = war.Deaths,
		Captures = war.Captures,
		Bounties = war.Bounties,
		CanPledge = levelOf(player) >= Factions.MinLevel,
		MinLevel = Factions.MinLevel,
		RepledgeAt = if war.Faction then war.PledgedAt + repledgeCooldown() else 0,
		RepledgeGold = Factions.Repledge.Gold,
		Buff = buffFor(war.Faction),
		LastWeek = weekResult,
		Week = if type(weekView) == "table" then weekView else nil,
	})
end

----------------------------------------------------------------------------------------------------
-- Marks, Honour, stats
----------------------------------------------------------------------------------------------------

function FactionService.AddMarks(player: Player, amount: number, _reason: string?): number
	local war = FactionService.Data(player)
	local n = math.floor(tonumber(amount) or 0)
	if not war or not war.Faction or n == 0 then
		return 0
	end
	war.Marks = math.clamp(war.Marks + n, 0, MAX_COUNT)
	if n > 0 then
		war.Earned = math.clamp(war.Earned + n, 0, MAX_COUNT)
	end
	markDirty(player)
	return n
end

function FactionService.AddHonor(player: Player, amount: number)
	local war = FactionService.Data(player)
	local n = math.floor(tonumber(amount) or 0)
	if not war or not war.Faction or n <= 0 then
		return
	end
	local before = Factions.RankOf(war.Honor)
	war.Honor = math.clamp(war.Honor + n, 0, MAX_COUNT)
	local after = Factions.RankOf(war.Honor)
	war.BestRank = math.max(war.BestRank, after)
	markDirty(player)
	if after > before then
		player:SetAttribute("WarRank", after)
		OnlineNet.Toast(player, `PvP rank {after}: {Factions.RankName(war.Faction, after)}`, "Loot")
		call(getAchievements(), "SetMax", player, "WarRank", after)
	end
end

-- Kills / Deaths / Captures / Bounties (and PlayedWeek = week).
function FactionService.AddStat(player: Player, key: string, amount: number?)
	local war = FactionService.Data(player)
	if not war or not war.Faction then
		return
	end
	if key == "PlayedWeek" then
		war.PlayedWeek = count(amount)
	elseif key == "Kills" or key == "Deaths" or key == "Captures" or key == "Bounties" then
		war[key] = math.clamp(war[key] + count(amount or 1), 0, MAX_COUNT)
	end
	markDirty(player)
end

----------------------------------------------------------------------------------------------------
-- The weekly war's result
----------------------------------------------------------------------------------------------------

local function claimWeek(player: Player)
	local war = FactionService.Data(player)
	if not war or not war.Faction or type(weekResult) ~= "table" then
		return
	end
	local week = count(weekResult.Week)
	if week <= 0 or war.ClaimedWeek >= week or war.PlayedWeek ~= week then
		return
	end
	war.ClaimedWeek = week
	local won = weekResult.Winner == war.Faction
	local marks = if won then W.Marks.WeekWin else W.Marks.WeekTook
	FactionService.AddMarks(player, marks, "Week")
	if won then
		FactionService.AddHonor(player, W.Honor.WeekWin)
		call(getAchievements(), "Progress", player, "WarWeeksWon", 1)
	end
	OnlineNet.Toast(player, if won then `Your banner won the week's war: +{marks} War Marks.` else `The war week is over: +{marks} War Marks for fighting.`, "Loot")
	markDirty(player)
end

function FactionService.SetWeekResult(result: any)
	if type(result) ~= "table" or type(result.Winner) ~= "string" then
		return
	end
	weekResult = {
		Week = count(result.Week),
		Winner = result.Winner,
		Concord = count(result.Concord),
		Pact = count(result.Pact),
	}
	for _, player in Players:GetPlayers() do
		if heroOf(player) then
			claimWeek(player)
			FactionService.Publish(player)
		end
	end
end

function FactionService.WeekResult(): any
	return weekResult
end

----------------------------------------------------------------------------------------------------
-- Pledging
----------------------------------------------------------------------------------------------------

local function nearAny(player: Player, npcIds: { string }): boolean
	if OnlineNet.IsStudio then
		return true
	end
	for _, id in npcIds do
		local ok, inRange = call(getNpcs(), "InRange", player, id, VENDOR_RANGE)
		if ok and inRange == true then
			return true
		end
	end
	return false
end

local function setFlags(player: Player, faction: string?)
	local npcs = getNpcs()
	call(npcs, "SetFlag", player, "faction_pledged", faction ~= nil)
	call(npcs, "SetFlag", player, "faction_concord", faction == "Concord")
	call(npcs, "SetFlag", player, "faction_pact", faction == "Pact")
end

-- Sets (or clears) the hero's banner with no checks or costs (debug, and the end of a pledge).
function FactionService.SetFaction(player: Player, faction: string?): boolean
	local war = FactionService.Data(player)
	if not war or (faction ~= nil and not Factions.IsValid(faction)) then
		return false
	end
	local first = war.Pledges == 0 and faction ~= nil
	war.Faction = faction
	if faction then
		war.PledgedAt = os.time()
		war.Pledges += 1
	end
	if first then
		FactionService.AddMarks(player, Factions.PledgeMarks, "Pledge")
		call(getAchievements(), "Progress", player, "WarPledged", 1)
	end
	setFlags(player, faction)
	markDirty(player)
	call(getQuests(), "Publish", player)
	FactionService.Publish(player)
	if faction then
		OnlineNet.Fire(player, "FactionPledged", { Faction = faction, First = first })
		FactionService.Pledged:Fire(player, faction)
	end
	return true
end

local function pledge(player: Player, faction: any)
	if not Factions.IsValid(faction) then
		return
	end
	local war = FactionService.Data(player)
	if not war then
		return
	end
	if levelOf(player) < Factions.MinLevel then
		OnlineNet.Toast(player, `The banners take champions of level {Factions.MinLevel} and up.`, "Warn")
		return
	end
	if not nearAny(player, { "WarHerald" }) then
		OnlineNet.Toast(player, "Speak to Eris in Helios' Rest to pledge.", "Warn")
		return
	end
	if war.Faction == faction then
		OnlineNet.Toast(player, `You already fight for {Factions.Get(faction).Name}.`, "Info")
		return
	end
	if war.Faction ~= nil then
		if player:GetAttribute("OnlineZone") == Factions.ZoneId then
			OnlineNet.Toast(player, "Leave the Sundered Fields before you turn your coat.", "Warn")
			return
		end
		local opensAt = war.PledgedAt + repledgeCooldown()
		if os.time() < opensAt then
			local left = opensAt - os.time()
			local text = if left >= 86400 then `{math.ceil(left / 86400)} days` elseif left >= 3600 then `{math.ceil(left / 3600)} hours` else `{math.ceil(left / 60)} minutes`
			OnlineNet.Toast(player, `Your oath still binds you: you can change banners in {text}.`, "Warn")
			return
		end
		local okSpend, spent = call(getInventory(), "SpendGold", player, Factions.Repledge.Gold)
		if not (okSpend and spent == true) then
			OnlineNet.Toast(player, `Breaking an oath costs {Factions.Repledge.Gold} gold.`, "Warn")
			return
		end
		war.Honor = 0 -- a turncoat starts the season's ranks again
	end
	FactionService.SetFaction(player, faction)
	OnlineNet.Toast(player, `You have pledged to {Factions.Get(faction).Name}.`, "Loot")
end

----------------------------------------------------------------------------------------------------
-- The quartermaster
----------------------------------------------------------------------------------------------------

local function quartermasterOf(faction: string): string
	return if faction == "Concord" then "ConcordQuartermaster" else "PactQuartermaster"
end

local function soulbound(player: Player, item: any): boolean
	item.Bound = true -- bought with War Marks: soulbound (Shared/Online/Exchange.IsBound)
	local okGive, given = call(getInventory(), "Give", player, item)
	if not (okGive and given == true) then
		return false
	end
	OnlineNet.Fire(player, "LootDrop", { Kind = "Item", Item = item })
	return true
end

local function buy(player: Player, id: any)
	local entry = Factions.VendorItem(id)
	local war = FactionService.Data(player)
	if not entry or not war then
		return
	end
	local faction = war.Faction
	if not faction then
		OnlineNet.Toast(player, "Pledge to a banner first.", "Warn")
		return
	end
	if not nearAny(player, { "WarHerald", quartermasterOf(faction) }) then
		OnlineNet.Toast(player, "Your banner's quartermaster is too far away.", "Warn")
		return
	end
	local rank = math.max(Factions.RankOf(war.Honor), war.BestRank)
	if rank < entry.Rank then
		OnlineNet.Toast(player, `That needs PvP rank {entry.Rank} ({Factions.RankName(faction, entry.Rank)}).`, "Warn")
		return
	end
	if war.Marks < entry.Cost then
		OnlineNet.Toast(player, `You need {entry.Cost} War Marks.`, "Warn")
		return
	end
	local name = Factions.VendorName(entry, faction)
	local level = levelOf(player)
	if entry.Kind == "Mount" or entry.Kind == "Cosmetic" or entry.Kind == "Title" then
		local side = entry[faction]
		local achievementId = side and side.Achievement
		local def = achievementId and Achievements.Get(achievementId)
		if not def then
			return
		end
		local okHas, has = call(getAchievements(), "Has", player, achievementId)
		if okHas and has == true then
			OnlineNet.Toast(player, "You already own that.", "Warn")
			return
		end
		war.Marks -= entry.Cost
		call(getAchievements(), "Progress", player, def.Stat, 1)
		call(getAchievements(), "Unlock", player, achievementId)
	else
		local okFree, free = call(getInventory(), "FreeBagSlots", player)
		if not okFree or (tonumber(free) or 0) < 1 then
			OnlineNet.Toast(player, "Your bag is full.", "Warn")
			return
		end
		local item = nil
		if entry.Kind == "SetPiece" then
			local okItem, made = call(getCraft(), "CreateSetItem", Factions.SetOf[faction], entry.Slot, level)
			item = if okItem and type(made) == "table" then made else nil
		else
			local stats = {}
			local okStats, sheet = call(getGear(), "GetStats", player)
			if okStats and type(sheet) == "table" then
				stats = sheet
			end
			local hero = heroOf(player)
			local okItem, rolled = call(getItems(), "RollDrop", level, {
				MinRarity = "Legendary",
				Boss = true,
				MagicFind = stats.MagicFind or 0,
				ChampionId = hero and hero.ChampionId,
			})
			item = if okItem and type(rolled) == "table" then rolled else nil
		end
		if not item or not soulbound(player, item) then
			OnlineNet.Toast(player, "The quartermaster has nothing of that kind for you.", "Warn")
			return
		end
		war.Marks -= entry.Cost
	end
	markDirty(player)
	OnlineNet.Toast(player, `Bought {name} for {entry.Cost} War Marks.`, "Loot")
	FactionService.Publish(player)
end

----------------------------------------------------------------------------------------------------
-- Gates (Waygates to the Sundered Fields)
----------------------------------------------------------------------------------------------------

local function travelGate(player: Player, worldId: string): (string?, string?)
	if worldId ~= Factions.ZoneId then
		return nil, nil
	end
	local faction = FactionService.Of(player)
	if not faction then
		return "Only champions sworn to a banner may enter the Sundered Fields. Speak to Eris in Helios' Rest.", nil
	end
	return nil, Factions.Get(faction).Waypoint
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		local p = Players:FindFirstChild(name)
		if p and p:IsA("Player") then
			return p
		end
	end
	return Players:GetPlayers()[1]
end

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	-- FactionSet(faction) / FactionSet(name, faction): sets the banner (no costs; "none" clears it)
	training.RegisterDebugCommand("FactionSet", function(a: any, b: any)
		local name, faction = a, b
		if b == nil then
			name, faction = nil, a
		end
		local player = findPlayer(name)
		if not player then
			return "no player"
		end
		if faction == "none" or faction == nil then
			FactionService.SetFaction(player, nil)
			return "faction cleared"
		end
		if not Factions.IsValid(faction) then
			return "faction must be Concord, Pact or none"
		end
		local war = FactionService.Data(player)
		if war then
			war.PledgedAt = 0
		end
		return if FactionService.SetFaction(player, faction) then `{player.Name} -> {faction}` else "no hero"
	end)
	training.RegisterDebugCommand("WarMarks", function(n: any, name: any)
		local player = findPlayer(name)
		if not player then
			return "no player"
		end
		local war = FactionService.Data(player)
		if not war or not war.Faction then
			return "pledge first (FactionSet)"
		end
		FactionService.AddMarks(player, tonumber(n) or 1000, "Debug")
		FactionService.Publish(player)
		return `{player.Name}: {war.Marks} War Marks`
	end)
	training.RegisterDebugCommand("WarHonor", function(n: any, name: any)
		local player = findPlayer(name)
		if not player then
			return "no player"
		end
		FactionService.AddHonor(player, tonumber(n) or 1000)
		FactionService.Publish(player)
		local war = FactionService.Data(player)
		return `{player.Name}: {war and war.Honor or 0} honour, rank {war and Factions.RankOf(war.Honor) or 1}`
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false
function FactionService.Start()
	if started then
		return
	end
	started = true

	OnlineNet.On("WarInfo", function(player: Player)
		FactionService.Publish(player)
	end)
	OnlineNet.On("FactionPledge", function(player: Player, faction: any)
		if OnlineNet.IsString(faction, 16) then
			pledge(player, faction)
		end
	end)
	OnlineNet.On("WarVendorBuy", function(player: Player, id: any)
		if OnlineNet.IsString(id, 32) then
			buy(player, id)
		end
	end)

	local function ready(player: Player)
		task.defer(function()
			local war = FactionService.Data(player)
			if not war then
				return
			end
			setFlags(player, war.Faction)
			claimWeek(player)
			FactionService.Publish(player)
		end)
	end
	local profiles = getProfile()
	if profiles and type(profiles.Loaded) == "table" then
		profiles.Loaded:Connect(ready)
	end
	if profiles and type(profiles.ActiveChanged) == "table" then
		profiles.ActiveChanged:Connect(ready)
	end
	for _, player in Players:GetPlayers() do
		ready(player)
	end

	task.defer(function()
		local portal = getPortal()
		if portal and type(portal.TravelGates) == "table" then
			table.insert(portal.TravelGates, travelGate)
		end
		if OnlineNet.IsStudio then
			registerDebug()
		end
	end)
end

return FactionService
