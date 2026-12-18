-- Pantheon Online guilds (roblox/ONLINE.md "Guilds and housing"). Rules and quests: Shared/Online/Guilds.
--
-- Storage: DataStore "Guilds_v1" (Studio: memory only unless Config.Online.PersistInStudio), every write an UpdateAsync
-- that re-checks the rule against the stored record (two servers can never both spend the last bank gold or both fill
-- the last roster seat), retried with backoff:
--   "g_<guildId>"   the guild record (below)
--   "m_<userId>"    the guild id a player belongs to (a hint: the record's Members is the truth; a stale pointer, e.g.
--                   kicked while offline, is cleared on load)
--   "n_<lowername>" the guild id holding that name (names are unique; freed when the guild disbands)
-- Record = { Id, Name, Tag, Created, Level, Xp, Gold, Motd, Members = { ["<userId>"] = { Rank, Name, Class, Level,
--   Joined, Seen, Contrib } }, Bank = { ["<slot>"] = Item }, Week, Progress = { [statKey] = n }, Done = { [questId] =
--   true }, Withdrawn = { ["<userId>"] = { Day, Gold } }, Log = { { T, Text } } }
-- Cross-server: MessagingService topic "PantheonGuilds" { G = guildId, K = "U" (record changed: reload) | "C" (chat,
--   already filtered) | "D" (disbanded), S = JobId, ... }. Every server with members of that guild reloads / relays.
-- Contribution: every FLUSH_EVERY (60 s) each server adds its present members' achievement tally deltas
--   (Guilds.Contribution keys: Kills, BossKills, ... from AchievementService's Hero.Tally) to the week's Progress and
--   the guild XP, stamps their Seen / Name / Class / Level (the roster's online status: Seen within ONLINE_WINDOW),
--   rolls the week over (Monday 00:00 UTC), completes weekly quests (guild XP + bank gold) and levels the guild.
-- Perks (Guilds.PerkValues): player attributes GuildXpBonus (ProgressionService.AddXp) and GuildGoldFind (LootService
--   gold drops); bank slots; the guild hall's decoration tier.
-- Guild hall: an instanced room (HousingService.EnterRoom, key "hall_<guildId>") decorated from the record: banners with
--   the tag, the week's quest board, braziers / banners / colossus by level.
-- Chat: OnlineAction GuildChat(text) or the chat command "/g <text>" ("/guild"): TextService-filtered for broadcast,
--   delivered to members on every server as OnlineEvent "GuildChat" (GuildUi shows it in its chat tab and in the
--   Roblox chat window as a system message). "/ginvite <name>" invites.
-- Names, tags and the message of the day are TextService-filtered (FilterStringAsync -> GetNonChatStringForBroadcastAsync);
-- a name or tag the filter touches is refused.
-- Player attributes: GuildId, GuildName, GuildTag (Nameplates draw "[TAG]"), GuildRank, GuildXpBonus, GuildGoldFind.
--
-- OnlineAction handled: GuildGet, GuildCreate(name, tag), GuildInvite(userId | name), GuildAccept(guildId),
--   GuildDecline(guildId), GuildLeave(), GuildKick(userId), GuildPromote(userId), GuildDemote(userId), GuildMotd(text),
--   GuildChat(text), GuildDeposit(bagIndex), GuildWithdraw(slot), GuildDepositGold(n), GuildWithdrawGold(n), GuildHall().
-- OnlineEvent fired: "Guild" { Id = string | false, Name, Tag, Level, Xp, XpToNext, Gold, Motd, MyRank, Members =
--   {{ UserId, Name, Rank, Class, Level, Online, Contrib }}, Bank = { Item | false } (BankSlots long), BankSlots,
--   Quests = {{ Id, Text, Have, Need, Done, Xp, Gold }}, WeekEndsIn, Perks = {{ Level, Text, Active }},
--   Log = {{ T, Text }}, Invites = {{ GuildId, Name, Tag, FromName, Expires }}, CreateCost, CanWithdrawGold },
--   "GuildInvite" { GuildId, Name, Tag, FromName, Expires }, "GuildChat" { From, Tag, Rank, Text, T }, "Toast".
-- API: GuildService.GuildOf(player) -> guildId?, GuildService.Record(guildId) -> record? (do not mutate),
--   GuildService.Start().
-- Debug (TrainingService.RegisterDebugCommand): GuildCreate(name, tag, playerName?) (free), GuildXp(amount, playerName?),
--   GuildFlush(), GuildProgress(statKey, amount, playerName?).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local MessagingService = game:GetService("MessagingService")
local HttpService = game:GetService("HttpService")
local TextService = game:GetService("TextService")

local Config = require(ReplicatedStorage.Shared.Config)
local Guilds = require(ReplicatedStorage.Shared.Online.Guilds)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local Furniture = require(ReplicatedStorage.Shared.Online.Furniture)
local Exchange = require(ReplicatedStorage.Shared.Online.Exchange) -- IsBound: soulbound items stay out of the bank
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getPartyService = OnlineNet.Lazy("Online/PartyService")
local getHousingService = OnlineNet.Lazy("Online/HousingService")
local getTrainingService = OnlineNet.Lazy("TrainingService")

local GuildService = {}

local settings = (Config :: any).Online or {}
local STORE_NAME = "Guilds_v1"
local TOPIC = require(script.Parent.Parent.DataStores).Name("PantheonGuilds") -- "_Studio" in Studio
local FLUSH_EVERY = 60
local ONLINE_WINDOW = 150
local INVITE_TTL = 120
local CHAT_COOLDOWN = 1
local ACTION_COOLDOWN = 0.5
local RETRIES = 4

type Member = { Rank: string, Name: string, Class: string?, Level: number, Joined: number, Seen: number, Contrib: number }
type Record = {
	Id: string,
	Name: string,
	Tag: string,
	Created: number,
	Level: number,
	Xp: number,
	Gold: number,
	Motd: string,
	Members: { [string]: Member },
	Bank: { [string]: any },
	Week: number,
	Progress: { [string]: number },
	Done: { [string]: boolean },
	Withdrawn: { [string]: { Day: number, Gold: number } },
	Log: { { T: number, Text: string } },
}

local started = false
local persist = not RunService:IsStudio() or settings.PersistInStudio == true
local store: DataStore? = nil
local memory: { [string]: any } = {}

local records: { [string]: Record } = {} -- guilds with members on this server
local guildOf: { [Player]: string } = {}
local loading: { [Player]: boolean } = {}
local baseline: { [Player]: { [string]: number } } = {}
local invites: { [Player]: { [string]: { From: Player, FromName: string, Name: string, Tag: string, Expires: number } } } = {}
local lastUse: { [Player]: { [string]: number } } = {}
-- Bank moves are each an UpdateAsync + a MessagingService publish: a per-player bucket (BANK_BURST, one more every
-- BANK_REFILL s) keeps a 1-gold deposit loop from eating the server's DataStore budget.
local BANK_BURST = 8
local BANK_REFILL = 3
local bankBudget: { [Player]: { Tokens: number, Last: number } } = {}
local creating: { [Player]: boolean } = {}

-- Helpers -------------------------------------------------------------------------------------------------------

local function call(service: any, name: string, ...): (boolean, any)
	if type(service) ~= "table" or type(service[name]) ~= "function" then
		return false, nil
	end
	return pcall(service[name], ...)
end

local function bankToken(player: Player): boolean
	local now = os.clock()
	local b = bankBudget[player]
	if not b then
		b = { Tokens = BANK_BURST, Last = now }
		bankBudget[player] = b
	end
	b.Tokens = math.min(b.Tokens + (now - b.Last) / BANK_REFILL, BANK_BURST)
	b.Last = now
	if b.Tokens < 1 then
		return false
	end
	b.Tokens -= 1
	return true
end

local function cooldown(player: Player, key: string, seconds: number): boolean
	local now = os.clock()
	local uses = lastUse[player]
	if not uses then
		uses = {}
		lastUse[player] = uses
	end
	if uses[key] and now - uses[key] < seconds then
		return false
	end
	uses[key] = now
	return true
end

local function hero(player: Player): any
	local ps = getProfileService()
	if not (ps and ps.IsLoaded(player)) then
		return nil
	end
	return ps.Active(player)
end

local function heroName(player: Player): string
	local name = player:GetAttribute("OnlineHero")
	return if typeof(name) == "string" and name ~= "" then name else player.DisplayName
end

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind or "Info")
end

local function utcDay(): number
	return math.floor(os.time() / 86400)
end

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, value in v do
		out[k] = deepCopy(value)
	end
	return out
end

local function finite(v: any): boolean
	return typeof(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function int(v: any, default: number, min: number, max: number): number
	if not finite(v) then
		return default
	end
	return math.clamp(math.floor(v), min, max)
end

local function str(v: any, maxLen: number): string?
	return if typeof(v) == "string" and #v > 0 and #v <= maxLen and utf8.len(v) ~= nil then v else nil
end

-- Store --------------------------------------------------------------------------------------------------------------

local function getStore(): DataStore?
	if not persist then
		return nil
	end
	if not store then
		local ok, result = pcall(DataStoreService.GetDataStore, DataStoreService, require(script.Parent.Parent.DataStores).Name(STORE_NAME))
		if ok then
			store = result
		else
			warn(`[GuildService] DataStore unavailable ({result}); guilds are session-only.`)
			persist = false
		end
	end
	return store
end

local function retry<T...>(label: string, fn: () -> T...): (boolean, T...)
	local wait = 1
	for attempt = 1, RETRIES do
		local result = table.pack(pcall(fn))
		if result[1] then
			return true, table.unpack(result, 2, result.n)
		end
		if attempt == RETRIES then
			warn(`[GuildService] {label} failed: {result[2]}`)
		else
			task.wait(wait)
			wait *= 2
		end
	end
	return false
end

local function storeGet(key: string): (boolean, any)
	local s = getStore()
	if not s then
		return true, deepCopy(memory[key])
	end
	return retry("GetAsync " .. key, function()
		return (s :: DataStore):GetAsync(key)
	end)
end

-- fn(old) -> new | nil (nil: no write). Returns (ok, value written or nil).
local function storeUpdate(key: string, fn: (any) -> any): (boolean, any)
	local s = getStore()
	if not s then
		local new = fn(deepCopy(memory[key]))
		if new ~= nil then
			memory[key] = deepCopy(new)
		end
		return true, new
	end
	local written: any = nil
	local ok = retry("UpdateAsync " .. key, function()
		written = nil
		;(s :: DataStore):UpdateAsync(key, function(old)
			local new = fn(old)
			written = new
			return new
		end)
	end)
	return ok, written
end

-- A fresh read (UpdateAsync that writes nothing): GetAsync may serve this server's 4 s cache, which can miss another
-- server's write that a "U" message just announced.
local function storeGetFresh(key: string): (boolean, any)
	local s = getStore()
	if not s then
		return true, deepCopy(memory[key])
	end
	local seen: any = nil
	local ok = retry("UpdateAsync(read) " .. key, function()
		local store = s :: DataStore
		store:UpdateAsync(key, function(old)
			seen = old
			return nil
		end)
	end)
	return ok, seen
end

local function storeRemove(key: string, onlyIf: string?)
	storeUpdate(key, function(old)
		if onlyIf ~= nil and old ~= onlyIf then
			return nil
		end
		return if old == nil then nil else false -- false: "no value" (a cleared pointer / name)
	end)
end

-- Records ------------------------------------------------------------------------------------------------------------

local function sanitize(raw: any): Record?
	if type(raw) ~= "table" then
		return nil
	end
	local id, name, tag = str(raw.Id, 40), str(raw.Name, 64), str(raw.Tag, 8)
	if not (id and name and tag) then
		return nil
	end
	local members: { [string]: Member } = {}
	if type(raw.Members) == "table" then
		for uid, m in raw.Members do
			if typeof(uid) == "string" and tonumber(uid) and type(m) == "table" and Guilds.RankOrder[m.Rank] then
				members[uid] = {
					Rank = m.Rank,
					Name = str(m.Name, 40) or ("#" .. uid),
					Class = str(m.Class, 40),
					Level = int(m.Level, 1, 1, 1000),
					Joined = int(m.Joined, 0, 0, 1e12),
					Seen = int(m.Seen, 0, 0, 1e12),
					Contrib = int(m.Contrib, 0, 0, 1e15),
				}
			end
		end
	end
	local bank = {}
	if type(raw.Bank) == "table" then
		for slot, item in raw.Bank do
			local index = tonumber(slot)
			if index and index >= 1 and index <= 64 and type(item) == "table" then
				bank[tostring(math.floor(index))] = item
			end
		end
	end
	local progress, done, withdrawn = {}, {}, {}
	if type(raw.Progress) == "table" then
		for k, n in raw.Progress do
			if typeof(k) == "string" and finite(n) then
				progress[k] = math.max(n, 0)
			end
		end
	end
	if type(raw.Done) == "table" then
		for k, on in raw.Done do
			if typeof(k) == "string" and on == true then
				done[k] = true
			end
		end
	end
	if type(raw.Withdrawn) == "table" then
		for uid, w in raw.Withdrawn do
			if typeof(uid) == "string" and type(w) == "table" then
				withdrawn[uid] = { Day = int(w.Day, 0, 0, 1e7), Gold = int(w.Gold, 0, 0, 1e12) }
			end
		end
	end
	local log = {}
	if type(raw.Log) == "table" then
		for _, entry in ipairs(raw.Log) do
			if type(entry) == "table" and str(entry.Text, 200) and #log < Guilds.LogMax then
				table.insert(log, { T = int(entry.T, 0, 0, 1e12), Text = entry.Text })
			end
		end
	end
	return {
		Id = id,
		Name = name,
		Tag = tag,
		Created = int(raw.Created, os.time(), 0, 1e12),
		Level = int(raw.Level, 1, 1, Guilds.MaxLevel),
		Xp = int(raw.Xp, 0, 0, 1e15),
		Gold = int(raw.Gold, 0, 0, Guilds.Bank.MaxGold),
		Motd = str(raw.Motd, 400) or "",
		Members = members,
		Bank = bank,
		Week = int(raw.Week, Guilds.Week(), 0, 1e7),
		Progress = progress,
		Done = done,
		Withdrawn = withdrawn,
		Log = log,
	}
end

local function addLog(rec: Record, text: string)
	table.insert(rec.Log, 1, { T = os.time(), Text = text })
	while #rec.Log > Guilds.LogMax do
		table.remove(rec.Log)
	end
end

local function memberCount(rec: Record): number
	local n = 0
	for _ in rec.Members do
		n += 1
	end
	return n
end

local function rankOf(rec: Record?, userId: number): string?
	local m = rec and rec.Members[tostring(userId)]
	return if m then m.Rank else nil
end

-- Rolls the record's week over (in a mutate), then completes quests and levels the guild. Returns notices.
local function settle(rec: Record): { string }
	local notices = {}
	local week = Guilds.Week()
	if rec.Week ~= week then
		rec.Week = week
		rec.Progress = {}
		rec.Done = {}
	end
	for _, q in Guilds.WeeklyQuests(rec.Id, rec.Week) do
		if not rec.Done[q.Id] and (rec.Progress[q.Stat] or 0) >= q.Need then
			rec.Done[q.Id] = true
			rec.Xp += q.Xp
			rec.Gold = math.min(rec.Gold + q.Gold, Guilds.Bank.MaxGold)
			addLog(rec, `Weekly quest complete: {q.Text} (+{q.Xp} guild XP, +{q.Gold} gold to the bank)`)
			table.insert(notices, `Guild quest complete: {q.Text}!`)
		end
	end
	while rec.Level < Guilds.MaxLevel and rec.Xp >= Guilds.XpToNext(rec.Level) do
		rec.Xp -= Guilds.XpToNext(rec.Level)
		rec.Level += 1
		addLog(rec, `The guild reached level {rec.Level}.`)
		table.insert(notices, `Your guild reached level {rec.Level}!`)
	end
	if rec.Level >= Guilds.MaxLevel then
		rec.Xp = 0
	end
	return notices
end

-- Local members, attributes, publishing ---------------------------------------------------------------------------

local function localMembers(guildId: string): { Player }
	local out = {}
	for player, gid in guildOf do
		if gid == guildId and player.Parent == Players then
			table.insert(out, player)
		end
	end
	return out
end

local function setAttributes(player: Player, rec: Record?)
	if not player.Parent then
		return
	end
	local perks = if rec then Guilds.PerkValues(rec.Level) else nil
	player:SetAttribute("GuildId", if rec then rec.Id else nil)
	player:SetAttribute("GuildName", if rec then rec.Name else nil)
	player:SetAttribute("GuildTag", if rec then rec.Tag else nil)
	player:SetAttribute("GuildRank", if rec then rankOf(rec, player.UserId) else nil)
	player:SetAttribute("GuildXpBonus", if perks and perks.XpBonus > 0 then perks.XpBonus else nil)
	player:SetAttribute("GuildGoldFind", if perks and perks.GoldFind > 0 then perks.GoldFind else nil)
end

local function invitesView(player: Player): { any }
	local out = {}
	local now = os.clock()
	for gid, inv in invites[player] or {} do
		if inv.Expires > now then
			table.insert(out, { GuildId = gid, Name = inv.Name, Tag = inv.Tag, FromName = inv.FromName, Expires = inv.Expires - now })
		end
	end
	return out
end

local function sanitizeItem(item: any): any
	local ps = getProfileService()
	if ps and type(ps.SanitizeItem) == "function" then
		local ok, clean = pcall(ps.SanitizeItem, item)
		return if ok then clean else nil
	end
	return nil
end

local function view(player: Player): any
	local gid = guildOf[player]
	local rec = gid and records[gid]
	if not rec then
		return { Id = false, Invites = invitesView(player), CreateCost = Guilds.CreateCost }
	end
	local now = os.time()
	local members = {}
	for uid, m in rec.Members do
		local userId = tonumber(uid) :: number
		local here = Players:GetPlayerByUserId(userId)
		table.insert(members, {
			UserId = userId,
			Name = if here then heroName(here) else m.Name,
			Rank = m.Rank,
			Class = m.Class or false,
			Level = if here and tonumber(here:GetAttribute("OnlineLevel")) then here:GetAttribute("OnlineLevel") else m.Level,
			Online = (here ~= nil and guildOf[here] == gid) or now - m.Seen < ONLINE_WINDOW,
			Contrib = m.Contrib,
		})
	end
	table.sort(members, function(a, b)
		if a.Online ~= b.Online then
			return a.Online
		end
		local ra, rb = Guilds.RankOrder[a.Rank], Guilds.RankOrder[b.Rank]
		if ra ~= rb then
			return ra > rb
		end
		return a.Name < b.Name
	end)
	local perks = Guilds.PerkValues(rec.Level)
	local bank = {}
	for slot = 1, perks.BankSlots do
		local item = rec.Bank[tostring(slot)]
		bank[slot] = if item then (sanitizeItem(item) or false) else false
	end
	local week = Guilds.Week()
	local quests = {}
	for _, q in Guilds.WeeklyQuests(rec.Id, week) do
		local have = if rec.Week == week then (rec.Progress[q.Stat] or 0) else 0
		table.insert(quests, {
			Id = q.Id,
			Text = q.Text,
			Have = math.min(have, q.Need),
			Need = q.Need,
			Done = rec.Week == week and rec.Done[q.Id] == true,
			Xp = q.Xp,
			Gold = q.Gold,
		})
	end
	local perkList = {}
	for _, p in Guilds.Perks do
		table.insert(perkList, { Level = p.Level, Text = p.Text, Active = rec.Level >= p.Level })
	end
	local myRank = rankOf(rec, player.UserId) or "Member"
	local withdrawn = rec.Withdrawn[tostring(player.UserId)]
	local usedToday = if withdrawn and withdrawn.Day == utcDay() then withdrawn.Gold else 0
	return {
		Id = rec.Id,
		Name = rec.Name,
		Tag = rec.Tag,
		Level = rec.Level,
		Xp = rec.Xp,
		XpToNext = Guilds.XpToNext(rec.Level),
		Gold = rec.Gold,
		Motd = rec.Motd,
		MyRank = myRank,
		Members = members,
		Bank = bank,
		BankSlots = perks.BankSlots,
		Quests = quests,
		WeekEndsIn = Guilds.WeekEndsIn(),
		Perks = perkList,
		Log = rec.Log,
		Invites = invitesView(player),
		CreateCost = Guilds.CreateCost,
		CanWithdrawGold = if myRank == "Leader" then -1 elseif myRank == "Officer" then math.max(Guilds.Bank.OfficerDailyGold - usedToday, 0) else 0,
	}
end

local function publish(player: Player)
	OnlineNet.Fire(player, "Guild", view(player))
end

local function publishGuild(guildId: string)
	for _, player in localMembers(guildId) do
		setAttributes(player, records[guildId])
		publish(player)
	end
end

local redecorate: (string) -> ()

local function announce(guildId: string)
	local ok, err = pcall(function()
		MessagingService:PublishAsync(TOPIC, { G = guildId, K = "U", S = game.JobId })
	end)
	if not ok and persist then
		warn(`[GuildService] PublishAsync failed: {err}`)
	end
end

-- Runs fn(record) -> (ok, reason?) against the stored record (UpdateAsync). On success the cache is updated, local
-- members are re-sent the guild and other servers told. Returns (ok, reason?).
local function mutate(guildId: string, fn: (Record) -> (boolean, string?), quiet: boolean?): (boolean, string?)
	local reason: string? = nil
	local ok, written = storeUpdate("g_" .. guildId, function(old)
		local rec = sanitize(old)
		if not rec then
			reason = "That guild no longer exists."
			return nil
		end
		local fine, why = fn(rec)
		if not fine then
			reason = why
			return nil
		end
		reason = nil
		return rec
	end)
	if not ok then
		return false, "The guild archive is busy. Try again."
	end
	local rec = sanitize(written)
	if not rec then
		return false, reason
	end
	records[guildId] = rec
	if not quiet then
		publishGuild(guildId)
		announce(guildId)
		redecorate(guildId)
	end
	return true, nil
end

-- Joining / leaving locally ---------------------------------------------------------------------------------------

local function tallySnapshot(player: Player): { [string]: number }
	local h = hero(player)
	local tally = h and type(h.Tally) == "table" and h.Tally or {}
	local snap = {}
	for key in Guilds.Contribution do
		snap[key] = tonumber(tally[key]) or 0
	end
	return snap
end

local function attach(player: Player, rec: Record)
	guildOf[player] = rec.Id
	records[rec.Id] = rec
	baseline[player] = tallySnapshot(player)
	setAttributes(player, rec)
	publish(player)
end

local function detach(player: Player)
	local gid = guildOf[player]
	guildOf[player] = nil
	baseline[player] = nil
	setAttributes(player, nil)
	if gid and #localMembers(gid) == 0 then
		records[gid] = nil
	end
	local housing = getHousingService()
	if housing and gid and housing.RoomOf(player) == "hall_" .. gid then
		task.spawn(housing.Leave, player)
	end
end

local function loadFor(player: Player)
	if loading[player] or guildOf[player] then
		return
	end
	loading[player] = true
	local ok, gid = storeGet("m_" .. player.UserId)
	if ok and typeof(gid) == "string" and gid ~= "" and player.Parent then
		local okRec, raw = storeGet("g_" .. gid)
		local rec = okRec and sanitize(raw)
		if rec and rec.Members[tostring(player.UserId)] then
			attach(player, records[gid] or rec)
		elseif okRec then
			storeRemove("m_" .. player.UserId, gid) -- kicked while away, or the guild disbanded
			publish(player)
		end
	else
		publish(player)
	end
	loading[player] = nil
end

-- Filtering ----------------------------------------------------------------------------------------------------------

local function filterBroadcast(player: Player, text: string): string?
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(text, player.UserId, Enum.TextFilterContext.PublicChat)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	return if ok and typeof(result) == "string" then result else nil
end

-- Actions: create / invite / membership -----------------------------------------------------------------------------

local function onCreate(player: Player, rawName: any, rawTag: any, free: boolean?): (boolean, string?)
	if creating[player] or not hero(player) then
		return false, "No hero."
	end
	if guildOf[player] then
		return false, "You are already in a guild."
	end
	local name, tag = Guilds.ValidName(rawName), Guilds.ValidTag(rawTag)
	if not name then
		return false, `Guild names are {Guilds.NameMin}-{Guilds.NameMax} letters, digits, spaces, ' or -.`
	end
	if not tag then
		return false, `Tags are {Guilds.TagMin}-{Guilds.TagMax} letters or digits.`
	end
	local ps = getProfileService()
	local profile = ps and ps.Get(player)
	if not free and (not profile or (profile.Gold or 0) < Guilds.CreateCost) then
		return false, `Founding a guild costs {Guilds.CreateCost} gold.`
	end
	creating[player] = true
	local result: string? = nil
	local okRun, okAll = pcall(function(): boolean
		local fName, fTag = filterBroadcast(player, name), filterBroadcast(player, tag)
		if not fName or fName ~= name or not fTag or fTag ~= tag then
			result = "That name or tag isn't allowed."
			return false
		end
		local id = "G" .. string.sub(string.gsub(HttpService:GenerateGUID(false), "-", ""), 1, 14)
		local nameKey = "n_" .. string.lower(name)
		local okName, claimed = storeUpdate(nameKey, function(old)
			if typeof(old) == "string" and old ~= "" then
				return nil
			end
			return id
		end)
		if not okName or claimed ~= id then
			result = if okName then "A guild with that name already exists." else "The guild archive is busy. Try again."
			return false
		end
		if not free then
			local okPay, paid = call(getInventoryService(), "SpendGold", player, Guilds.CreateCost)
			if not (okPay and paid) then
				storeRemove(nameKey, id)
				result = `Founding a guild costs {Guilds.CreateCost} gold.`
				return false
			end
		end
		local h = hero(player)
		local rec: Record = {
			Id = id,
			Name = name,
			Tag = tag,
			Created = os.time(),
			Level = 1,
			Xp = 0,
			Gold = 0,
			Motd = "",
			Members = {
				[tostring(player.UserId)] = {
					Rank = "Leader",
					Name = heroName(player),
					Class = h and Classes.Of(h) or nil,
					Level = h and h.Level or 1,
					Joined = os.time(),
					Seen = os.time(),
					Contrib = 0,
				},
			},
			Bank = {},
			Week = Guilds.Week(),
			Progress = {},
			Done = {},
			Withdrawn = {},
			Log = {},
		}
		addLog(rec, `{heroName(player)} founded {name} [{tag}].`)
		local okWrite = storeUpdate("g_" .. id, function()
			return rec
		end)
		if not okWrite then
			if not free then
				call(getInventoryService(), "AddGold", player, Guilds.CreateCost)
			end
			storeRemove(nameKey, id)
			result = "The guild archive is busy. Try again."
			return false
		end
		storeUpdate("m_" .. player.UserId, function()
			return id
		end)
		call(getProfileService(), "SaveSoon", player)
		attach(player, rec)
		invites[player] = nil
		toast(player, `{name} [{tag}] is founded!`, "Level")
		return true
	end)
	creating[player] = nil
	if not okRun then
		warn(`[GuildService] create failed: {okAll}`)
		return false, "Couldn't found the guild."
	end
	return okAll == true, result
end

local function invite(player: Player, target: Player?)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	if not rec then
		toast(player, "You aren't in a guild.", "Warn")
		return
	end
	if not Guilds.CanDo(rankOf(rec, player.UserId), "Invite") then
		toast(player, "Only officers and the leader can invite.", "Warn")
		return
	end
	if not target or target == player or not hero(target) then
		toast(player, "No hero by that name is on this server.", "Warn")
		return
	end
	if guildOf[target] then
		toast(player, `{heroName(target)} is already in a guild.`, "Warn")
		return
	end
	if memberCount(rec) >= Guilds.MaxMembers then
		toast(player, "The guild is full.", "Warn")
		return
	end
	local list = invites[target]
	if not list then
		list = {}
		invites[target] = list
	end
	list[rec.Id] = { From = player, FromName = heroName(player), Name = rec.Name, Tag = rec.Tag, Expires = os.clock() + INVITE_TTL }
	OnlineNet.Fire(target, "GuildInvite", { GuildId = rec.Id, Name = rec.Name, Tag = rec.Tag, FromName = heroName(player), Expires = INVITE_TTL })
	publish(target)
	toast(player, `Invited {heroName(target)} to {rec.Name}.`, "Info")
end

local function findPlayer(text: any, except: Player?): Player?
	local party = getPartyService()
	local ok, found = call(party, "FindPlayer", text, except)
	return if ok then found else nil
end

local function onInvite(player: Player, who: any)
	if not cooldown(player, "Invite", 1) then
		return
	end
	local target: Player? = nil
	if OnlineNet.IsInt(who, 1) then
		target = Players:GetPlayerByUserId(who)
	elseif OnlineNet.IsString(who, 40) then
		target = findPlayer(who, player)
	end
	invite(player, target)
end

local function onAccept(player: Player, guildId: any)
	if typeof(guildId) ~= "string" or not hero(player) or not cooldown(player, "Accept", 1) then
		return
	end
	local inv = invites[player] and invites[player][guildId]
	if not inv or inv.Expires < os.clock() then
		toast(player, "That invitation has expired.", "Warn")
		return
	end
	if guildOf[player] then
		toast(player, "Leave your guild first.", "Warn")
		return
	end
	local h = hero(player)
	local name = heroName(player)
	local ok, reason = mutate(guildId, function(rec)
		if rec.Members[tostring(player.UserId)] then
			return true
		end
		if memberCount(rec) >= Guilds.MaxMembers then
			return false, "The guild is full."
		end
		rec.Members[tostring(player.UserId)] = {
			Rank = "Member",
			Name = name,
			Class = h and Classes.Of(h) or nil,
			Level = h and h.Level or 1,
			Joined = os.time(),
			Seen = os.time(),
			Contrib = 0,
		}
		addLog(rec, `{name} joined the guild.`)
		return true
	end, true)
	if not ok then
		toast(player, reason or "Couldn't join.", "Warn")
		return
	end
	invites[player] = nil
	storeUpdate("m_" .. player.UserId, function()
		return guildId
	end)
	attach(player, records[guildId])
	publishGuild(guildId)
	announce(guildId)
	for _, member in localMembers(guildId) do
		if member ~= player then
			toast(member, `{name} joined the guild.`, "Info")
		end
	end
	toast(player, `Welcome to {records[guildId].Name}!`, "Level")
end

local function onDecline(player: Player, guildId: any)
	if typeof(guildId) == "string" and invites[player] then
		invites[player][guildId] = nil
		publish(player)
	end
end

-- Removes userId from the guild (leave or kick). The last member leaving disbands it.
local function removeMember(guildId: string, userId: number, byText: string): (boolean, string?, boolean)
	local disband = false
	local ok, reason = mutate(guildId, function(rec)
		local uid = tostring(userId)
		local m = rec.Members[uid]
		if not m then
			return false, "They aren't in the guild."
		end
		rec.Members[uid] = nil
		disband = next(rec.Members) == nil
		if m.Rank == "Leader" and not disband then
			-- the lead passes to the highest rank, then the longest-standing member
			local best, bestUid = nil, nil
			for otherUid, other in rec.Members do
				if not best or Guilds.RankOrder[other.Rank] > Guilds.RankOrder[best.Rank] or (Guilds.RankOrder[other.Rank] == Guilds.RankOrder[best.Rank] and other.Joined < best.Joined) then
					best, bestUid = other, otherUid
				end
			end
			if best and bestUid then
				best.Rank = "Leader"
				addLog(rec, `{best.Name} now leads the guild.`)
			end
		end
		addLog(rec, byText)
		return true
	end, true)
	return ok, reason, disband
end

local function afterRemoval(guildId: string, userId: number, disband: boolean)
	storeRemove("m_" .. userId, guildId)
	local gone = Players:GetPlayerByUserId(userId)
	if gone and guildOf[gone] == guildId then
		detach(gone)
		publish(gone)
	end
	if disband then
		local rec = records[guildId]
		if rec then
			storeRemove("n_" .. string.lower(rec.Name), guildId)
		end
		storeUpdate("g_" .. guildId, function()
			return false
		end)
		records[guildId] = nil
		pcall(function()
			MessagingService:PublishAsync(TOPIC, { G = guildId, K = "D", S = game.JobId })
		end)
	else
		publishGuild(guildId)
		announce(guildId)
	end
end

local function onLeave(player: Player)
	local gid = guildOf[player]
	if not gid or not cooldown(player, "Leave", 2) then
		return
	end
	local ok, reason, disband = removeMember(gid, player.UserId, `{heroName(player)} left the guild.`)
	if not ok then
		toast(player, reason or "Couldn't leave.", "Warn")
		return
	end
	toast(player, if disband then "You were the last member: the guild is disbanded." else "You left the guild.", "Info")
	afterRemoval(gid, player.UserId, disband)
end

local function onKick(player: Player, userId: any)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	if not rec or not OnlineNet.IsInt(userId, 1) or userId == player.UserId or not cooldown(player, "Kick", 1) then
		return
	end
	local mine = rankOf(rec, player.UserId)
	local theirs = rankOf(rec, userId)
	if not Guilds.CanDo(mine, "Kick") or not theirs or Guilds.RankOrder[theirs] >= Guilds.RankOrder[mine] then
		toast(player, "You can only remove members of a lower rank.", "Warn")
		return
	end
	local name = rec.Members[tostring(userId)].Name
	local ok, reason = removeMember(gid, userId, `{heroName(player)} removed {name} from the guild.`)
	if not ok then
		toast(player, reason or "Couldn't remove them.", "Warn")
		return
	end
	local gone = Players:GetPlayerByUserId(userId)
	if gone then
		toast(gone, `You were removed from {rec.Name}.`, "Warn")
	end
	afterRemoval(gid, userId, false)
end

local function setRank(player: Player, userId: any, up: boolean)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	if not rec or not OnlineNet.IsInt(userId, 1) or userId == player.UserId or not cooldown(player, "Rank", 1) then
		return
	end
	if not Guilds.CanDo(rankOf(rec, player.UserId), "Promote") then
		toast(player, "Only the leader can change ranks.", "Warn")
		return
	end
	local ok, reason = mutate(gid, function(r)
		local me = r.Members[tostring(player.UserId)]
		local them = r.Members[tostring(userId)]
		if not me or me.Rank ~= "Leader" or not them then
			return false, "They aren't in the guild."
		end
		if up then
			if them.Rank == "Member" then
				them.Rank = "Officer"
				addLog(r, `{them.Name} was promoted to Officer.`)
			elseif them.Rank == "Officer" then
				them.Rank = "Leader"
				me.Rank = "Officer"
				addLog(r, `{me.Name} handed the lead to {them.Name}.`)
			else
				return false, "They already lead."
			end
		else
			if them.Rank ~= "Officer" then
				return false, "Only officers can be demoted."
			end
			them.Rank = "Member"
			addLog(r, `{them.Name} is a Member again.`)
		end
		return true
	end)
	if not ok then
		toast(player, reason or "Couldn't change their rank.", "Warn")
	end
end

local function onMotd(player: Player, text: any)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	if not rec or not cooldown(player, "Motd", 3) then
		return
	end
	if not Guilds.CanDo(rankOf(rec, player.UserId), "Motd") then
		toast(player, "Only officers and the leader can set the message.", "Warn")
		return
	end
	if typeof(text) ~= "string" or #text > Guilds.MotdMax * 4 or utf8.len(text) == nil then
		return
	end
	local trimmed = string.sub(string.gsub(text, "^%s+", ""), 1, Guilds.MotdMax)
	local filtered = if trimmed == "" then "" else filterBroadcast(player, trimmed)
	if not filtered then
		toast(player, "Couldn't set that message.", "Warn")
		return
	end
	mutate(gid, function(r)
		r.Motd = filtered
		return true
	end)
end

-- Chat ----------------------------------------------------------------------------------------------------------------

local function deliverChat(guildId: string, payload: any)
	for _, member in localMembers(guildId) do
		OnlineNet.Fire(member, "GuildChat", payload)
	end
end

local function onChat(player: Player, text: any)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	if not rec then
		toast(player, "You aren't in a guild.", "Warn")
		return
	end
	if typeof(text) ~= "string" or #text > Guilds.ChatMax * 4 or utf8.len(text) == nil or not cooldown(player, "Chat", CHAT_COOLDOWN) then
		return
	end
	local trimmed = string.gsub(string.gsub(text, "^%s+", ""), "%s+$", "")
	if trimmed == "" then
		return
	end
	if #trimmed > Guilds.ChatMax then
		trimmed = string.sub(trimmed, 1, Guilds.ChatMax)
		if utf8.len(trimmed) == nil then
			return
		end
	end
	local filtered = filterBroadcast(player, trimmed)
	if not filtered then
		return
	end
	local payload = { From = heroName(player), Tag = rec.Tag, Rank = rankOf(rec, player.UserId) or "Member", Text = filtered, T = os.time() }
	deliverChat(gid, payload)
	pcall(function()
		MessagingService:PublishAsync(TOPIC, { G = gid, K = "C", S = game.JobId, P = payload })
	end)
end

-- Bank ----------------------------------------------------------------------------------------------------------------

local function freeBankSlot(rec: Record): number?
	for slot = 1, Guilds.PerkValues(rec.Level).BankSlots do
		if not rec.Bank[tostring(slot)] then
			return slot
		end
	end
	return nil
end

local function onDeposit(player: Player, bagIndex: any)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	local inv = getInventoryService()
	if not rec or not inv or not OnlineNet.IsInt(bagIndex, 1, 200) or not cooldown(player, "Bank", ACTION_COOLDOWN) or not bankToken(player) then
		return
	end
	if not freeBankSlot(rec) then
		toast(player, "The guild bank is full.", "Warn")
		return
	end
	local okBag, bag = call(inv, "GetBag", player)
	local item = okBag and type(bag) == "table" and bag[bagIndex]
	if not item then
		return
	end
	local bound, why = Exchange.IsBound(item)
	if bound then
		toast(player, `{why or "Soulbound"}: it can't go into the guild bank.`, "Warn")
		return
	end
	local okTake, taken = call(inv, "TakeItem", player, bagIndex, "GuildBank")
	if not okTake or not taken then
		return
	end
	local stored = deepCopy(taken)
	local ok, reason = mutate(gid, function(r)
		local slot = freeBankSlot(r)
		if not slot then
			return false, "The guild bank is full."
		end
		r.Bank[tostring(slot)] = stored
		addLog(r, `{heroName(player)} deposited an item.`)
		return true
	end)
	if not ok then
		local back = deepCopy(taken)
		back.Guid = HttpService:GenerateGUID(false)
		call(inv, "Give", player, back)
		toast(player, reason or "Couldn't deposit that.", "Warn")
	end
	call(getProfileService(), "SaveSoon", player)
end

local function onWithdraw(player: Player, slot: any)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	local inv = getInventoryService()
	if not rec or not inv or not OnlineNet.IsInt(slot, 1, 64) or not cooldown(player, "Bank", ACTION_COOLDOWN) or not bankToken(player) then
		return
	end
	if not Guilds.CanDo(rankOf(rec, player.UserId), "Withdraw") then
		toast(player, "Only officers and the leader can take items from the bank.", "Warn")
		return
	end
	local okFree, free = call(inv, "FreeBagSlots", player)
	if not okFree or (free or 0) < 1 then
		toast(player, "Your bag is full.", "Warn")
		return
	end
	local got: any = nil
	local ok, reason = mutate(gid, function(r)
		got = nil
		if not Guilds.CanDo(rankOf(r, player.UserId), "Withdraw") then
			return false, "You may not take items from the bank."
		end
		local item = r.Bank[tostring(slot)]
		if not item then
			return false, "That slot is empty."
		end
		r.Bank[tostring(slot)] = nil
		got = item
		addLog(r, `{heroName(player)} took an item from the bank.`)
		return true
	end)
	if not ok or not got then
		toast(player, reason or "Couldn't take that.", "Warn")
		return
	end
	local item = sanitizeItem(got)
	if item then
		item.Guid = HttpService:GenerateGUID(false)
	end
	local okGive, given = call(inv, "Give", player, item)
	if not (okGive and given) then
		mutate(gid, function(r)
			local back = freeBankSlot(r)
			if back then
				r.Bank[tostring(back)] = got
			end
			return back ~= nil
		end)
		toast(player, "Couldn't take that.", "Warn")
	end
	call(getProfileService(), "SaveSoon", player)
end

local function onDepositGold(player: Player, amount: any)
	local gid = guildOf[player]
	if not gid or not OnlineNet.IsInt(amount, 1, 1e12) or not cooldown(player, "Bank", ACTION_COOLDOWN) or not bankToken(player) then
		return
	end
	local okPay, paid = call(getInventoryService(), "SpendGold", player, amount)
	if not (okPay and paid) then
		toast(player, "You don't have that much gold.", "Warn")
		return
	end
	local ok, reason = mutate(gid, function(r)
		if r.Gold + amount > Guilds.Bank.MaxGold then
			return false, "The guild coffers are full."
		end
		r.Gold += amount
		addLog(r, `{heroName(player)} deposited {amount} gold.`)
		return true
	end)
	if not ok then
		call(getInventoryService(), "AddGold", player, amount)
		toast(player, reason or "Couldn't deposit gold.", "Warn")
	end
	call(getProfileService(), "SaveSoon", player)
end

local function onWithdrawGold(player: Player, amount: any)
	local gid = guildOf[player]
	if not gid or not OnlineNet.IsInt(amount, 1, 1e12) or not cooldown(player, "Bank", ACTION_COOLDOWN) or not bankToken(player) then
		return
	end
	local day = utcDay()
	local ok, reason = mutate(gid, function(r)
		local rank = rankOf(r, player.UserId)
		if not Guilds.CanDo(rank, "WithdrawGold") then
			return false, "Only officers and the leader can take gold."
		end
		if r.Gold < amount then
			return false, "The guild doesn't have that much gold."
		end
		if rank == "Officer" then
			local uid = tostring(player.UserId)
			local w = r.Withdrawn[uid]
			local used = if w and w.Day == day then w.Gold else 0
			if used + amount > Guilds.Bank.OfficerDailyGold then
				return false, `Officers may take {Guilds.Bank.OfficerDailyGold} gold a day ({math.max(Guilds.Bank.OfficerDailyGold - used, 0)} left today).`
			end
			r.Withdrawn[uid] = { Day = day, Gold = used + amount }
		end
		r.Gold -= amount
		addLog(r, `{heroName(player)} took {amount} gold.`)
		return true
	end)
	if not ok then
		toast(player, reason or "Couldn't take gold.", "Warn")
		return
	end
	call(getInventoryService(), "AddGold", player, amount)
	call(getProfileService(), "SaveSoon", player)
end

-- Guild hall -----------------------------------------------------------------------------------------------------------

local function hallDecor(rec: Record): (Model, Vector3) -> ()
	local snapshot = deepCopy(rec)
	return function(parent: Model, origin: Vector3)
		local base = CFrame.new(origin)
		local perks = Guilds.PerkValues(snapshot.Level)
		local function place(id: string, x: number, z: number, yaw: number, trophy: string?)
			local model = Furniture.Build(id, trophy)
			model:PivotTo(base * CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(yaw), 0))
			model.Parent = parent
		end
		-- the long table, the leader's throne, rugs
		place("rug_lapis", 0, -6, 0)
		place("rug_crimson", 0, 8, 0)
		place("table_long", -4, -6, 0)
		place("table_long", 4, -6, 0)
		place("throne", 0, -24, 0)
		for _, x in { -6, 6 } do
			place("bench", x, -2, 180)
			place("bench", x, -10, 0)
		end
		-- banners along the back wall, with the tag
		for _, x in { -20, -12, 12, 20 } do
			place(if perks.HallTier >= 1 then "banner_ember" else "banner_gold", x, -27, 0)
		end
		place("bookshelf", -22, -16, 90)
		place("weapon_rack", 22, -16, -90)
		place("chest", 18, 4, 0)
		place("chest", 22, 4, 0)
		for _, p in { { -26, -26 }, { 26, -26 }, { -26, 22 }, { 26, 22 } } do
			place(if perks.HallTier >= 1 then "brazier" else "lamp", p[1], p[2], 0)
		end
		if perks.HallTier >= 1 then
			place("palm", -26, 0, 0)
			place("palm", 26, 0, 0)
			place("planter", -16, 16, 0)
			place("planter", 16, 16, 0)
		end
		if perks.HallTier >= 2 then
			-- the golden colossus behind the throne
			local colossus = Instance.new("Model")
			colossus.Name = "Colossus"
			local function block(size: Vector3, at: Vector3, material: Enum.Material?)
				local p = Instance.new("Part")
				p.Anchored = true
				p.CanTouch = false
				p.Size = size
				p.CFrame = base * CFrame.new(at)
				p.Color = Color3.fromRGB(214, 162, 52)
				p.Material = material or Enum.Material.Metal
				p.Parent = colossus
			end
			block(Vector3.new(6, 2, 3), Vector3.new(0, 1, -28))
			block(Vector3.new(4, 7, 2.4), Vector3.new(0, 5.5, -28))
			block(Vector3.new(2.6, 2.6, 2.4), Vector3.new(0, 10.3, -28))
			block(Vector3.new(1.2, 1.2, 0.4), Vector3.new(0, 10.6, -26.7), Enum.Material.Neon)
			colossus.Parent = parent
		end
		-- the tag over the throne and the weekly quest board
		local board = Instance.new("Part")
		board.Name = "QuestBoard"
		board.Anchored = true
		board.CanTouch = false
		board.Size = Vector3.new(12, 7, 0.6)
		board.CFrame = base * CFrame.new(-16, 4.5, 26) * CFrame.Angles(0, math.rad(180), 0)
		board.Color = Color3.fromRGB(84, 56, 34)
		board.Material = Enum.Material.Wood
		board.Parent = parent
		local gui = Instance.new("SurfaceGui")
		gui.Face = Enum.NormalId.Front
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 30
		gui.LightInfluence = 0
		gui.Parent = board
		local lines = { `<b>{snapshot.Name} [{snapshot.Tag}]</b>  ·  Level {snapshot.Level}`, "<b>This week</b>" }
		local week = Guilds.Week()
		for _, q in Guilds.WeeklyQuests(snapshot.Id, week) do
			local have = if snapshot.Week == week then math.min(snapshot.Progress[q.Stat] or 0, q.Need) else 0
			local done = snapshot.Week == week and snapshot.Done[q.Id] == true
			table.insert(lines, `{if done then "✚" else "●"} {q.Text}: {have}/{q.Need}`)
		end
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.new(1, -20, 1, -20)
		label.Position = UDim2.fromOffset(10, 10)
		label.RichText = true
		label.TextScaled = true
		label.TextWrapped = true
		label.Font = Enum.Font.GothamBold
		label.TextColor3 = Color3.fromRGB(240, 220, 170)
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.Text = table.concat(lines, "\n")
		label.Parent = gui
		local tagPlate = Instance.new("Part")
		tagPlate.Name = "TagPlate"
		tagPlate.Anchored = true
		tagPlate.CanCollide = false
		tagPlate.CanTouch = false
		tagPlate.Size = Vector3.new(14, 3.2, 0.4)
		tagPlate.CFrame = base * CFrame.new(0, 8.5, -29.6)
		tagPlate.Color = Color3.fromRGB(60, 40, 26)
		tagPlate.Material = Enum.Material.Wood
		tagPlate.Parent = parent
		local tagGui = gui:Clone()
		tagGui:ClearAllChildren()
		tagGui.Parent = tagPlate
		local tagLabel = label:Clone()
		tagLabel.TextXAlignment = Enum.TextXAlignment.Center
		tagLabel.TextYAlignment = Enum.TextYAlignment.Center
		tagLabel.Font = Enum.Font.GothamBlack
		tagLabel.TextColor3 = Color3.fromRGB(255, 200, 90)
		tagLabel.Text = `◆ {snapshot.Tag} ◆`
		tagLabel.Parent = tagGui
	end
end

redecorate = function(guildId: string)
	local rec = records[guildId]
	local housing = getHousingService()
	if rec and housing and type(housing.Redecorate) == "function" then
		pcall(housing.Redecorate, "hall_" .. guildId, hallDecor(rec))
	end
end

local function onHall(player: Player)
	local gid = guildOf[player]
	local rec = gid and records[gid]
	local housing = getHousingService()
	if not rec or not housing then
		toast(player, "You aren't in a guild.", "Warn")
		return
	end
	if not Guilds.CanDo(rankOf(rec, player.UserId), "Hall") or not cooldown(player, "Hall", 2) then
		return
	end
	local ok, reason = housing.EnterRoom(player, "hall_" .. rec.Id, { Kind = "Hall", Title = `{rec.Name} Guild Hall`, Decorate = hallDecor(rec) })
	if not ok and reason then
		toast(player, reason, "Warn")
	end
end

-- Contribution flush ----------------------------------------------------------------------------------------------------

local function flushGuild(guildId: string)
	local members = localMembers(guildId)
	if #members == 0 then
		return
	end
	local deltas: { [Player]: { [string]: number } } = {}
	local stamps: { [string]: { Name: string, Class: string?, Level: number } } = {}
	for _, player in members do
		local now = tallySnapshot(player)
		local base = baseline[player] or now
		local d = {}
		for key, value in now do
			local diff = value - (base[key] or value)
			if diff > 0 then
				d[key] = diff
			end
		end
		deltas[player] = d
		local h = hero(player)
		stamps[tostring(player.UserId)] = { Name = heroName(player), Class = h and Classes.Of(h) or nil, Level = h and h.Level or 1 }
	end
	local notices: { string } = {}
	local before = records[guildId] and records[guildId].Level or 1
	local ok = mutate(guildId, function(rec)
		local week = Guilds.Week()
		if rec.Week ~= week then
			rec.Week = week
			rec.Progress = {}
			rec.Done = {}
		end
		for player, d in deltas do
			local m = rec.Members[tostring(player.UserId)]
			if m then
				local xp = 0
				for key, n in d do
					rec.Progress[key] = (rec.Progress[key] or 0) + n
					xp += n * (Guilds.Contribution[key] or 0)
				end
				rec.Xp += xp
				m.Contrib += xp
			end
		end
		for uid, stamp in stamps do
			local m = rec.Members[uid]
			if m then
				m.Seen = os.time()
				m.Name = stamp.Name
				m.Class = stamp.Class
				m.Level = stamp.Level
			end
		end
		notices = settle(rec)
		return true
	end, true)
	if ok then
		for player, d in deltas do
			local base = baseline[player]
			if base then
				for key, n in d do
					base[key] = (base[key] or 0) + n
				end
			end
		end
		local rec = records[guildId]
		publishGuild(guildId)
		if #notices > 0 or (rec and rec.Level ~= before) then
			announce(guildId)
			for _, member in localMembers(guildId) do
				for _, text in notices do
					toast(member, text, "Level")
				end
			end
		end
		redecorate(guildId)
	end
end

local function flushAll()
	local ids: { [string]: boolean } = {}
	for _, gid in guildOf do
		ids[gid] = true
	end
	for gid in ids do
		local ok, err = pcall(flushGuild, gid)
		if not ok then
			warn(`[GuildService] flush of {gid} failed: {err}`)
		end
	end
end

-- Cross-server ----------------------------------------------------------------------------------------------------------

local function onMessage(message: any)
	local data = type(message) == "table" and message.Data
	if type(data) ~= "table" or typeof(data.G) ~= "string" or data.S == game.JobId then
		return
	end
	local gid = data.G
	if #localMembers(gid) == 0 then
		return
	end
	if data.K == "C" and type(data.P) == "table" then
		deliverChat(gid, data.P)
	elseif data.K == "U" then
		local ok, raw = storeGetFresh("g_" .. gid)
		local rec = ok and sanitize(raw)
		if rec then
			records[gid] = rec
			for _, player in localMembers(gid) do
				if not rec.Members[tostring(player.UserId)] then
					detach(player)
					publish(player)
					toast(player, `You are no longer in {rec.Name}.`, "Warn")
				end
			end
			publishGuild(gid)
			redecorate(gid)
		end
	elseif data.K == "D" then
		for _, player in localMembers(gid) do
			detach(player)
			publish(player)
		end
		records[gid] = nil
	end
end

-- Debug -----------------------------------------------------------------------------------------------------------------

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
	training.RegisterDebugCommand("GuildCreate", function(name: any, tag: any, playerName: any)
		local player = target(playerName)
		if not player then
			return "no player"
		end
		local ok, reason = onCreate(player, name or "Debug Guild", tag or "DBG", true)
		return if ok then "created" else tostring(reason)
	end)
	training.RegisterDebugCommand("GuildXp", function(amount: any, playerName: any)
		local player = target(playerName)
		local gid = player and guildOf[player]
		if not gid then
			return "not in a guild"
		end
		mutate(gid, function(rec)
			rec.Xp += tonumber(amount) or 1000
			settle(rec)
			return true
		end)
		return records[gid] and records[gid].Level
	end)
	training.RegisterDebugCommand("GuildProgress", function(key: any, amount: any, playerName: any)
		local player = target(playerName)
		local gid = player and guildOf[player]
		if not gid or typeof(key) ~= "string" then
			return "not in a guild / no stat"
		end
		mutate(gid, function(rec)
			rec.Progress[key] = (rec.Progress[key] or 0) + (tonumber(amount) or 1)
			settle(rec)
			return true
		end)
		return "ok"
	end)
	training.RegisterDebugCommand("GuildFlush", function()
		flushAll()
		return "ok"
	end)
end

-- Start -----------------------------------------------------------------------------------------------------------------

function GuildService.GuildOf(player: Player): string?
	return guildOf[player]
end

function GuildService.Record(guildId: string): any
	return records[guildId]
end

function GuildService.Start()
	if started then
		return
	end
	started = true
	getStore()

	OnlineNet.On("GuildGet", function(player)
		-- a guildless lookup reads the DataStore: at most one client-asked lookup per player every 10 s
		if not guildOf[player] and not loading[player] and hero(player) and cooldown(player, "Load", 10) then
			loadFor(player)
		else
			publish(player)
		end
	end)
	OnlineNet.On("GetState", function(player)
		if hero(player) and not guildOf[player] and not loading[player] and cooldown(player, "Load", 10) then
			loadFor(player)
		end
	end)
	OnlineNet.On("GuildCreate", function(player, name, tag)
		if not cooldown(player, "Create", 3) then
			return
		end
		local ok, reason = onCreate(player, name, tag, false)
		if not ok and reason then
			toast(player, reason, "Warn")
		end
		publish(player)
	end)
	OnlineNet.On("GuildInvite", onInvite)
	OnlineNet.On("GuildAccept", onAccept)
	OnlineNet.On("GuildDecline", onDecline)
	OnlineNet.On("GuildLeave", onLeave)
	OnlineNet.On("GuildKick", onKick)
	OnlineNet.On("GuildPromote", function(player, userId)
		setRank(player, userId, true)
	end)
	OnlineNet.On("GuildDemote", function(player, userId)
		setRank(player, userId, false)
	end)
	OnlineNet.On("GuildMotd", onMotd)
	OnlineNet.On("GuildChat", onChat)
	OnlineNet.On("GuildDeposit", onDeposit)
	OnlineNet.On("GuildWithdraw", onWithdraw)
	OnlineNet.On("GuildDepositGold", onDepositGold)
	OnlineNet.On("GuildWithdrawGold", onWithdrawGold)
	OnlineNet.On("GuildHall", onHall)

	-- membership loads with the profile
	local ps = getProfileService()
	if ps and ps.Loaded then
		ps.Loaded:Connect(function(player)
			task.spawn(loadFor, player)
		end)
	end
	if ps and ps.ActiveChanged then
		ps.ActiveChanged:Connect(function(player)
			task.spawn(loadFor, player)
		end)
	end
	for _, player in Players:GetPlayers() do
		if hero(player) then
			task.spawn(loadFor, player)
		end
	end

	Players.PlayerRemoving:Connect(function(player)
		local gid = guildOf[player]
		if gid then
			pcall(flushGuild, gid) -- their last contribution and Seen
		end
		guildOf[player] = nil
		baseline[player] = nil
		invites[player] = nil
		lastUse[player] = nil
		bankBudget[player] = nil
		loading[player] = nil
		creating[player] = nil
		if gid and #localMembers(gid) == 0 then
			records[gid] = nil
		end
	end)

	pcall(function()
		MessagingService:SubscribeAsync(TOPIC, onMessage)
	end)

	-- chat commands (PartyService owns the TextChatCommand folder)
	local party = getPartyService()
	if party and type(party.AddChatCommand) == "function" then
		party.AddChatCommand("PantheonGuildChat", "/g", "/guild", function(player, argument)
			if argument == "" then
				OnlineNet.Fire(player, "OpenScreen", { Screen = "Guild" })
				return
			end
			onChat(player, argument)
		end)
		party.AddChatCommand("PantheonGuildInvite", "/ginvite", "/gi", function(player, argument)
			if argument == "" then
				toast(player, "Usage: /ginvite <name>", "Info")
				return
			end
			invite(player, findPlayer(argument, player))
		end)
	end

	task.spawn(function()
		while true do
			task.wait(FLUSH_EVERY)
			flushAll()
		end
	end)

	if OnlineNet.IsStudio then
		registerDebugCommands()
	end
end

return GuildService
