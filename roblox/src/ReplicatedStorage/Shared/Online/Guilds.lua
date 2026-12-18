--!strict
-- Pantheon Online guilds (roblox/ONLINE.md "Guilds and housing"): shared rules and data for GuildService (server) and
-- GuildUi (client). Pure data + helpers.
--
--   Guilds.CreateCost                   gold to found a guild
--   Guilds.MaxMembers                   roster cap
--   Guilds.Ranks / RankOrder            "Leader" > "Officer" > "Member" (RankOrder[rank] = 3 / 2 / 1)
--   Guilds.ValidName(raw) -> name?      trimmed, 3-24 letters / digits / spaces / ' and - (TextService still filters it)
--   Guilds.ValidTag(raw) -> tag?        2-4 letters / digits, upper-cased (TextService still filters it)
--   Guilds.XpToNext(level) -> number    guild XP from `level` to the next; MaxLevel
--   Guilds.Perks                        { { Level, Id, Text } } unlocked by guild level (cumulative)
--   Guilds.PerkValues(level) -> { XpBonus, GoldFind, BankSlots, HallTier }
--   Guilds.Contribution                 { [tallyKey] = guild XP per point } (members' achievement tally deltas)
--   Guilds.QuestPool / Guilds.WeeklyQuests(guildId, week) -> { quest }   three per week, stable per guild and week
--   Guilds.Week(t?) -> number, Guilds.WeekEndsIn(t?) -> seconds        weeks reset Monday 00:00 UTC
--   Guilds.Bank                         { BaseSlots, OfficerDailyGold } (the leader withdraws without a limit)
--   Guilds.CanDo(rank, action) -> boolean   Invite / Kick / Promote / Withdraw / WithdrawGold / Motd / Hall

local Guilds = {}

Guilds.CreateCost = 2500
Guilds.MaxMembers = 50
Guilds.MaxLevel = 10
Guilds.NameMin, Guilds.NameMax = 3, 24
Guilds.TagMin, Guilds.TagMax = 2, 4
Guilds.MotdMax = 120
Guilds.ChatMax = 160
Guilds.LogMax = 30

Guilds.Ranks = table.freeze({ "Leader", "Officer", "Member" })
Guilds.RankOrder = table.freeze({ Leader = 3, Officer = 2, Member = 1 }) :: { [string]: number }
Guilds.RankGlyph = table.freeze({ Leader = "★", Officer = "◆", Member = "●" }) :: { [string]: string }

Guilds.Bank = table.freeze({
	BaseSlots = 12,
	OfficerDailyGold = 5000,
	MaxGold = 1e12,
})

-- What each rank may do (Leader: everything).
local PERMISSIONS: { [string]: number } = table.freeze({
	Invite = 2, -- Officer+
	Kick = 2, -- Officer+ (and only lower ranks)
	Promote = 3, -- Leader only (Member <-> Officer, or hand over the lead)
	Withdraw = 2, -- bank items: Officer+
	WithdrawGold = 2, -- Officer+ (Officers: OfficerDailyGold per UTC day)
	Motd = 2,
	Hall = 1, -- every member may enter the guild hall
})

function Guilds.CanDo(rank: any, action: string): boolean
	local need = PERMISSIONS[action]
	local have = Guilds.RankOrder[rank]
	return need ~= nil and have ~= nil and have >= need
end

local function trim(s: string): string
	return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

function Guilds.ValidName(raw: any): string?
	if typeof(raw) ~= "string" or #raw > 64 or utf8.len(raw) == nil then
		return nil
	end
	local name = string.gsub(trim(raw), "%s+", " ")
	if #name < Guilds.NameMin or #name > Guilds.NameMax then
		return nil
	end
	if not string.match(name, "^[%w '%-]+$") or not string.match(name, "%a") then
		return nil
	end
	return name
end

function Guilds.ValidTag(raw: any): string?
	if typeof(raw) ~= "string" or #raw > 16 then
		return nil
	end
	local tag = string.upper(trim(raw))
	if #tag < Guilds.TagMin or #tag > Guilds.TagMax or not string.match(tag, "^[%w]+$") then
		return nil
	end
	return tag
end

-- Guild levels ------------------------------------------------------------------------------------------------

function Guilds.XpToNext(level: number): number
	if level >= Guilds.MaxLevel then
		return 0
	end
	return math.floor(4000 * level ^ 1.6)
end

-- Cumulative: a guild of level L has every perk with Level <= L. Values apply to online members (player attributes
-- GuildXpBonus / GuildGoldFind, read by ProgressionService.AddXp and LootService's gold drops).
Guilds.Perks = table.freeze({
	table.freeze({ Level = 2, Id = "xp1", Text = "+3% experience for every member" }),
	table.freeze({ Level = 3, Id = "gold1", Text = "+5% gold find for every member" }),
	table.freeze({ Level = 4, Id = "bank1", Text = "Guild bank: +6 item slots" }),
	table.freeze({ Level = 5, Id = "hall1", Text = "Guild hall: braziers and banners of renown" }),
	table.freeze({ Level = 6, Id = "xp2", Text = "+6% experience (replaces +3%)" }),
	table.freeze({ Level = 7, Id = "gold2", Text = "+10% gold find (replaces +5%)" }),
	table.freeze({ Level = 8, Id = "bank2", Text = "Guild bank: +6 more item slots" }),
	table.freeze({ Level = 9, Id = "hall2", Text = "Guild hall: the golden colossus" }),
	table.freeze({ Level = 10, Id = "max", Text = "+10% experience and +15% gold find" }),
})

function Guilds.PerkValues(level: number): { XpBonus: number, GoldFind: number, BankSlots: number, HallTier: number }
	local xp = if level >= 10 then 0.10 elseif level >= 6 then 0.06 elseif level >= 2 then 0.03 else 0
	local gold = if level >= 10 then 0.15 elseif level >= 7 then 0.10 elseif level >= 3 then 0.05 else 0
	local slots = Guilds.Bank.BaseSlots + (if level >= 4 then 6 else 0) + (if level >= 8 then 6 else 0)
	local hall = if level >= 9 then 2 elseif level >= 5 then 1 else 0
	return { XpBonus = xp, GoldFind = gold, BankSlots = slots, HallTier = hall }
end

-- Guild XP per point of a member's achievement tally (Shared/Online/Achievements stat keys) gained while in the guild.
Guilds.Contribution = table.freeze({
	Kills = 1,
	EliteKills = 5,
	BossKills = 60,
	QuestsCompleted = 15,
	WorldEvents = 25,
	DungeonsCleared = 40,
})

-- Weekly guild quests ----------------------------------------------------------------------------------------------

export type Quest = { Id: string, Text: string, Stat: string, Need: number, Xp: number, Gold: number }

local function quest(id: string, text: string, stat: string, need: number, xp: number, gold: number): Quest
	return table.freeze({ Id = id, Text = text, Stat = stat, Need = need, Xp = xp, Gold = gold })
end

Guilds.QuestPool = table.freeze({
	quest("kills", "Slay 2,000 monsters as a guild", "Kills", 2000, 3000, 3000),
	quest("kills_big", "Slay 5,000 monsters as a guild", "Kills", 5000, 6000, 6000),
	quest("bosses", "Defeat 5 world bosses", "BossKills", 5, 3500, 4000),
	quest("elites", "Slay 150 elites", "EliteKills", 150, 3000, 3000),
	quest("quests", "Complete 40 quests", "QuestsCompleted", 40, 2500, 2500),
	quest("events", "Take part in 15 world events", "WorldEvents", 15, 3000, 3000),
	quest("dungeons", "Clear 10 dungeons", "DungeonsCleared", 10, 4000, 4500),
})

local WEEK = 7 * 86400
local MONDAY_OFFSET = 4 * 86400 -- the Unix epoch was a Thursday

function Guilds.Week(t: number?): number
	return math.floor(((t or os.time()) - MONDAY_OFFSET) / WEEK)
end

function Guilds.WeekEndsIn(t: number?): number
	local now = t or os.time()
	return (Guilds.Week(now) + 1) * WEEK + MONDAY_OFFSET - now
end

-- Three quests per (guild, week): the first is always a kill quest, then two others, picked by a stable hash.
function Guilds.WeeklyQuests(guildId: string, week: number): { Quest }
	local seed = week * 7919
	for i = 1, #guildId do
		seed = (seed * 31 + string.byte(guildId, i)) % 2147483647
	end
	local rng = Random.new(seed)
	local kills, others = {}, {}
	for _, q in Guilds.QuestPool do
		table.insert(if q.Stat == "Kills" then kills else others, q)
	end
	local out = { kills[rng:NextInteger(1, #kills)] }
	while #out < 3 and #others > 0 do
		table.insert(out, table.remove(others, rng:NextInteger(1, #others)))
	end
	return out
end

-- The tag shown on nameplates and in chat: "[TAG]".
function Guilds.TagText(tag: any): string
	return if typeof(tag) == "string" and tag ~= "" then "[" .. tag .. "]" else ""
end

return table.freeze(Guilds)
