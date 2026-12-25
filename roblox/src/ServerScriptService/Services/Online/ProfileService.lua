-- Pantheon Online account profiles (ONLINE.md "Profile" and "Overhaul: the Godforged" / "The hero"): one
-- session-locked profile per account in the DataStore Config.Online.StoreName ("Online_v1"), key "u_<userId>": the
-- account's single hero (bag, equipment, level, ability loadout...), the stash, gold, settings.
--
-- Session lock (ONLINE.md "Launch readiness"). Loading is an UpdateAsync that writes Lock = { JobId = game.JobId,
-- Time = os.time() } unless another server holds it. A held lock is handled in three steps:
--   1. ask: a MessagingService message (topic "ProfileLock_v1") asks the holder to let go; a live holder that has the
--      player saves with release and kicks its copy ("opened on another server"); a holder that doesn't have the
--      player (a leaked lock) just clears it;
--   2. confirm gone: once the holder has had Config.Online.LockAskGrace (10 s) to answer, a lock that hasn't been
--      refreshed for Config.Online.LockSilent (300 s; autosaves refresh it every 90 s) is stolen: its server is dead;
--      any lock older than Config.Online.LockStale (1800 s) is stolen without asking;
--   3. give up: still locked after Config.Online.LockWaitMax (90 s) -> the player is kicked with a friendly message
--      (rejoining a minute later works). Until then IsLoaded is false and the arena / Trials still work.
-- Load errors (not locks) are retried with backoff (1, 2, 4, 8, 16 s); a profile that can't be read at all (DataStore
-- outage) is replaced by a session-only blank profile that is never saved, so an outage can't overwrite real data.
-- Every save is an UpdateAsync that only writes while the lock is still ours (else the session stops saving and the
-- player is told); it refreshes Lock.Time, and the release (PlayerRemoving, BindToClose) clears it.
-- Autosave every Config.Online.AutosaveInterval (90 s) for every loaded profile (also keeps the lock fresh); autosaves
-- wait (up to 20 s) for UpdateAsync request budget first, releases never wait. BindToClose releases everyone in
-- parallel and waits up to 25 s. A record over Config.Online.SizeWarn (3 MB) warns; over SizeTrim (3.8 MB) the
-- trimmable logs (map discovery cells, then the profession journal) are halved; a record still over the 4 MB limit
-- is not written (kept dirty, warned) rather than lost to an error.
-- Stores (Services/DataStores.lua): live servers use Config.Online.StoreName ("Online_v1", key "u_<userId>": the
-- RTBF template is "u_{UserId}"). Studio uses "Online_v1_Studio", and only when Config.Online.PersistInStudio is
-- true (needs Enable Studio Access to API Services) or "Mock" (an in-memory store with the DataStore API, for
-- testing locks and saves); false (default) = memory-only (profiles survive a rejoin within the same Studio server).
-- Saved data: sparse numeric maps (Bag, Stash.Items) are stored with string keys ("1", "7") because data stores can't
-- hold arrays with holes; loading accepts both. Version + MIGRATIONS upgrade older saves; a profile saved by a newer
-- version is loaded read-only (never saved by this server). Every loaded field is sanitized.
-- Other modules writing into opaque tables (Quests, Talents, Npcs, Unlocks, Cosmetics, Settings) must use string
-- keys or dense arrays.
--
-- The hero (Version 2). profile.Hero = a wave-1 Character (Id, ChampionId = the Vessel, Level, Xp, Bag, Equipment,
-- Zone, Waypoint, Waypoints, Quests, Talents, Played, Created) plus Name, Loadout = { [slot] = abilityId },
-- Abilities = { [abilityId] = { Rank } }, Runes = { [runeId] = count }, Sockets = { [abilityId] = { runeId | false,
-- runeId | false } }, Essence, Discovered = { [zoneId] = { cell index } }, Npcs = {}, Unlocks = {}. A new hero starts
-- with its Vessel's kit unlocked at rank 1 and loaded into its slots (LoadoutService owns them afterwards).
-- Classes (ONLINE.md "Classes"): Hero.Class (Shared/Online/Classes) is the character: chosen at creation (else the
-- class of the creation body; an older hero gets its body's class from LoadoutService), and
-- Hero.ClassLoadouts = { [classId] = { [slot] = abilityId } } (the loadouts parked by a class change). The body
-- (Hero.ChampionId, shown to players as the "Appearance") is cosmetic and shared by every class. No Version bump: the
-- fields are optional and filled in on load.
-- Patrons and looks (ONLINE.md "Patrons" / "Look"; no Version bump, filled in on load): Hero.Patrons = { [classId] =
-- championId } (Shared/Online/Patrons; PatronService owns it; an entry outside its class is dropped) and Hero.Look =
-- { Palette, Glow, Frame, Hair, Skin, HairColor, Primary, Secondary } (Shared/Online/HeroLook: the class base body's
-- frame, head style and colours; unknown or missing ids -> the class defaults; a hero saved before the base bodies
-- starts in the frame of the champion body it wore and its class's colours). CreateHero takes the look and, when the chosen
-- body isn't the class's DefaultBody, starts the hero with the CLASS's starter kit (not the body's).
-- Progression toys (Version 3, wave 3 stream E: MountService / AchievementService own them): Hero.Mounts = { [mountId]
-- = true }, Hero.Mount = mountId? (the default mount), Hero.Achievements = { [achievementId] = unlock unix time },
-- Hero.Tally = { [statKey] = number } (achievement stats), Hero.Title = achievementId? (the equipped title),
-- Hero.Login = { Last = utc day, Streak = n, Claimed = utc day }, Hero.Dailies = { Day = utc day, Tasks = { taskId },
-- Base = { [statKey] = number }, Done = { [taskId] = true } }. Migration 2 -> 3 seeds Tally from what the hero has
-- already done (story quests completed, abilities learned, waypoints) so old heroes get their achievements.
-- Gathering and professions (ProfessionService owns them; no Version bump, filled in on load): Hero.Materials =
-- { [materialId] = count }, Hero.Professions = { Skills, Journal, Bag, Daily, ... } (opaque here, validated there).
-- The Forge (CraftService owns them; no Version bump, filled in on load): Hero.Shards = { [shardId] = count },
-- Hero.Wardrobe = { [baseId] = true }, Hero.Transmog = { [equipSlot] = baseId }; items keep Set, Rerolls, RerollIndex
-- and Upgrades through SanitizeItem.
-- The Agora Exchange (ExchangeService owns it; no Version bump, filled in on load): Profile.Exchange = { Open =
-- { [listingId] = claim } } (account-wide, like Gold); items keep Bound (soulbound) through SanitizeItem.
-- Migration 1 -> 2: the highest-level wave-1 character (then most Xp, then most played) becomes the hero; the other
-- characters' bags and equipment go to the stash where they fit (then the hero's bag; anything left is dropped with
-- a warning) and a "Toast" explains it on load. profile.Characters is a runtime-only alias { [1] = hero } (or {})
-- kept for wave-1 code that walks it (InventoryService); it is never saved.
--
-- API (server):
--   ProfileService.Get(player) -> Profile?             the live profile table (mutate, then MarkDirty)
--   ProfileService.IsLoaded(player) -> boolean
--   ProfileService.Active(player) -> Hero?              the hero (nil before it is created or while loading)
--   ProfileService.Hero(player) -> Hero?                same
--   ProfileService.ActiveSlot(player) -> number?        1 while a hero exists (wave-1 callers)
--   ProfileService.SetActive(player, slot?) -> boolean   ignores the slot: true when the hero exists (and its Vessel is
--                                                        valid); kept for WorldService's EnterWorld
--   ProfileService.CreateHero(player, championId, name?, classId?, look?) -> boolean   first time only (yields: name
--                                                        filtering); look = a HeroLook look (checked for the class)
--   ProfileService.FilterName(player, raw) -> (name?, reason?)        validated + TextService-filtered (yields)
--   ProfileService.MarkDirty(player)                     saved at the next autosave / release
--   ProfileService.SaveSoon(player)                      saved within ~6 s (important changes)
--   ProfileService.SaveNow(player) -> boolean             saves now (yields); true only when it landed (purchases)
--   ProfileService.CanSave(player) -> boolean             this session's changes can be persisted
--   ProfileService.PublishProfile(player), PublishCharacter(player)
--   ProfileService.RefreshAttributes(player)             re-sets OnlineSlot / OnlineLevel / OnlineHero from the hero
--   ProfileService.SanitizeItem(raw) -> Item?            a clean copy of an Item, or nil when malformed
--   ProfileService.FitsSlot(itemSlot, equipSlot) -> boolean   ("Ring" fits Ring1 / Ring2)
--   ProfileService.EquipSlots, ProfileService.Rarities   frozen arrays (in display / rarity order)
--   Signals (Shared/Util/Signal): Loaded(player, profile), ActiveChanged(player, slot?, hero?) (fires when the hero is
--   created), CharacterDeleted(player, slot, character) (never fires now: heroes can't be deleted)
-- OnlineAction handled: GetState, CreateHero(championId, name?, classId?, look?), RenameHero(name),
--   CreateCharacter(championId) (wave-1 alias: CreateHero without a name when no hero exists),
--   DeleteCharacter(slot, typedName) (refused with a Toast: heroes can't be deleted).
-- OnlineEvent fired: "Profile" { Hero = { Name, ChampionId, Level }?, Gold, Essence } (plus the wave-1 fields
--   MaxSlots = 1, Characters = {{ Slot = 1, Id, ChampionId, Level }}, ActiveSlot? so the old CharacterSelect still
--   works), "Character" { Slot, Id, Name, ChampionId, Level, Xp, XpToNext, Gold, Essence, Stats, Power } (the hero's
--   live state; Stats from GearStatService.GetStats when it exists, else Leveling.LevelStats), "Toast".
-- Player attributes: OnlineSlot (1 with a hero), OnlineLevel, OnlineHero (the hero's name).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local MessagingService = game:GetService("MessagingService")

local Config = require(ReplicatedStorage.Shared.Config)
local DataStores = require(script.Parent.Parent.DataStores)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local AbilityDefinitions = require(ReplicatedStorage.Shared.AbilityDefinitions)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local HeroLook = require(ReplicatedStorage.Shared.Online.HeroLook)
local OnlineNet = require(script.Parent.OnlineNet)

local settings = (Config :: any).Online
local getGearStatService = OnlineNet.Lazy("Online/GearStatService")
local getTelemetry = OnlineNet.Lazy("Online/Telemetry") -- analytics (ONLINE.md "Launch readiness")

local ProfileService = {}
ProfileService.Loaded = Signal.new() -- (player, profile)
ProfileService.ActiveChanged = Signal.new() -- (player, slot: number?, character?)
ProfileService.CharacterDeleted = Signal.new() -- (player, slot, character)

local CURRENT_VERSION = 3
local SAVE_SOON_DELAY = 6
local MAX_ITEM_LEVEL = 90 -- ItemGen.MAX_ITEM_LEVEL
local MAX_AFFIXES = 8
local MAX_RANK = 10
local MAX_ESSENCE = 1e12
local MAX_RUNE_STACK = 99999
local MAX_DISCOVERED = 20000 -- cells kept per zone
local MAX_TALLY_KEYS = 400 -- achievement stat keys kept per hero
local MAX_TOY_KEYS = 400 -- mounts / achievements kept per hero
local NAME_MIN, NAME_MAX = 2, 20
local RENAME_COOLDOWN = 30

local EQUIP_SLOTS = { "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring1", "Ring2", "Relic" }
local RARITIES = { "Common", "Magic", "Rare", "Legendary", "Set", "Mythic" }
ProfileService.EquipSlots = table.freeze(table.clone(EQUIP_SLOTS))
ProfileService.Rarities = table.freeze(table.clone(RARITIES))

local equipSlotSet: { [string]: boolean } = {}
for _, slot in EQUIP_SLOTS do
	equipSlotSet[slot] = true
end
local baseSlotSet: { [string]: boolean } = { Ring = true }
for _, slot in EQUIP_SLOTS do
	if slot ~= "Ring1" and slot ~= "Ring2" then
		baseSlotSet[slot] = true
	end
end
local raritySet: { [string]: boolean } = {}
for _, rarity in RARITIES do
	raritySet[rarity] = true
end

-- Raw sparse map (number or numeric-string keys) -> { [index] = value } (also used by the migrations below).
local function rawSparse(raw: any): { [number]: any }
	local out = {}
	if type(raw) ~= "table" then
		return out
	end
	for k, value in raw do
		local index = tonumber(k)
		if index and index % 1 == 0 and index >= 1 then
			out[index] = value
		end
	end
	return out
end

local function rawNumber(v: any): number
	return if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then v else 0
end

-- Migrations: MIGRATIONS[v](data) upgrades a raw saved table from version v to v + 1 in place (before sanitizing).
local MIGRATIONS: { [number]: (any) -> () } = {
	-- 1 -> 2: character slots -> one hero. The best character becomes data.Hero; the others' items are listed in
	-- data._MigratedItems (sanitizeProfile puts them in the stash) and data._MigratedCount says how many characters
	-- were folded in.
	[1] = function(data)
		local best, bestSlot = nil, math.huge
		local characters = rawSparse(data.Characters)
		local function better(a: any, b: any): boolean
			local la, lb = rawNumber(a.Level), rawNumber(b.Level)
			if la ~= lb then
				return la > lb
			end
			local xa, xb = rawNumber(a.Xp), rawNumber(b.Xp)
			if xa ~= xb then
				return xa > xb
			end
			return rawNumber(a.Played) > rawNumber(b.Played)
		end
		for slot, character in characters do
			if type(character) == "table" and type(character.ChampionId) == "string" then
				if best == nil or better(character, best) or (not better(best, character) and slot < bestSlot) then
					best, bestSlot = character, slot
				end
			end
		end
		local moved, folded = {}, 0
		for slot, character in characters do
			if slot ~= bestSlot and type(character) == "table" then
				folded += 1
				for _, item in rawSparse(character.Bag) do
					table.insert(moved, item)
				end
				if type(character.Equipment) == "table" then
					for _, item in character.Equipment do
						table.insert(moved, item)
					end
				end
			end
		end
		data.Hero = best
		data.Characters = nil
		data.MaxSlots = nil
		data._MigratedItems = moved
		data._MigratedCount = folded
	end,
	-- 2 -> 3: progression toys (mounts, achievements, titles, login streak, dailies). Seeds the achievement tally from
	-- what the hero has already done; everything else starts empty (the sanitizer fills the defaults).
	[2] = function(data)
		local hero = data.Hero
		if type(hero) ~= "table" then
			return
		end
		local tally = if type(hero.Tally) == "table" then hero.Tally else {}
		local quests = type(hero.Quests) == "table" and hero.Quests or {}
		local done = 0
		if type(quests.Done) == "table" then
			for questId, on in quests.Done do
				if on == true and type(questId) == "string" then
					done += 1
					tally["Quest:" .. questId] = 1
				end
			end
		end
		tally.QuestsCompleted = math.max(rawNumber(tally.QuestsCompleted), done)
		local waypoints = 0
		if type(hero.Waypoints) == "table" then
			for _, on in hero.Waypoints do
				if on == true then
					waypoints += 1
				end
			end
		end
		tally.Waypoints = math.max(rawNumber(tally.Waypoints), waypoints)
		hero.Tally = tally
		hero.Mounts = if type(hero.Mounts) == "table" then hero.Mounts else {}
		hero.Achievements = if type(hero.Achievements) == "table" then hero.Achievements else {}
	end,
}

export type Item = {
	Guid: string,
	Base: string,
	Slot: string,
	Rarity: string,
	ItemLevel: number,
	Implicit: { Id: string, Value: number }?,
	Affixes: { { Id: string, Tier: number, Value: number } },
	Legendary: string?,
	Seed: number,
	-- the Forge (CraftService; ONLINE.md "Section 3"): set id, affix rerolls (count + the one affix they're locked to)
	Set: string?,
	Rerolls: number?,
	RerollIndex: number?,
	Upgrades: number?,
	Bound: boolean?, -- soulbound (Shared/Online/Exchange.IsBound)
}
export type Character = {
	Id: string,
	ChampionId: string,
	Level: number,
	Xp: number,
	Bag: { [number]: Item },
	Equipment: { [string]: Item },
	Zone: string,
	Waypoint: string,
	Waypoints: { [string]: boolean },
	Quests: { [any]: any },
	Talents: { [any]: any },
	Played: number,
	Created: number,
	-- the hero (wave 2)
	Name: string?,
	Class: string?,
	ClassLoadouts: { [string]: { [string]: string } },
	Loadout: { [string]: string },
	Abilities: { [string]: { Rank: number } },
	Runes: { [string]: number },
	Sockets: { [string]: { any } },
	Essence: number,
	Discovered: { [string]: { number } },
	Npcs: { [any]: any },
	Unlocks: { [any]: any },
	Secrets: { [string]: boolean }, -- wave 5b: found secrets (SecretsService; Shared/Online/Secrets ids)
	-- progression toys (wave 3; Version 3)
	Mounts: { [string]: boolean },
	Mount: string?,
	-- mounts and companions (MountService / PetService own it; ONLINE.md "Mounts and Companions"): { FavMounts, Pets =
	-- { [petId] = { Xp, Level, Name? } }, Pet, LastPet, FavPets }
	Stable: { [string]: any },
	War: { [string]: any },
	Achievements: { [string]: number },
	Tally: { [string]: number },
	Title: string?,
	Login: { Last: number, Streak: number, Claimed: number },
	Dailies: { Day: number, Tasks: { string }, Base: { [string]: number }, Done: { [string]: boolean } },
	-- gathering, fishing and professions (ProfessionService owns them; ONLINE.md "Gathering, fishing, professions")
	Materials: { [string]: number },
	Professions: { [any]: any },
	-- housing (HousingService owns it; ONLINE.md "Guilds and housing")
	Housing: { [any]: any },
	-- endgame loops (RiftService / ParagonService / WeeklyChallengeService own it; ONLINE.md "Endgame loops")
	Endgame: { [string]: any },
	-- the main story (StoryService owns it; ONLINE.md "Main Story"): { Seen = { [sceneId] = true }, Acts = { [n] = true }
	-- (string keys "1".."8"), Choices = { [key] = optionId }, Codex = { [codexId] = true } }; quest progress is Hero.Quests
	Story: { [string]: any },
	-- the Forge (CraftService owns them; ONLINE.md "Section 3"): salvage shards, transmog wardrobe + per-slot looks
	Shards: { [string]: number },
	Wardrobe: { [string]: boolean },
	Transmog: { [string]: string },
	-- patron gods and the look (PatronService owns them; ONLINE.md "Patrons" / "Look")
	Patrons: { [string]: string },
	Look: { Palette: string, Glow: string },
}
export type Hero = Character
export type Profile = {
	Version: number,
	Hero: Hero?,
	Characters: { [number]: Character }, -- runtime alias { [1] = Hero } (never saved)
	Stash: { Tabs: number, Items: { [number]: Item } },
	Gold: number,
	Cosmetics: { [any]: any },
	BattlePass: { [any]: any }, -- account-wide Season Pass (BattlePassService owns it; opaque here)
	Exchange: { [any]: any }, -- the Agora Exchange's escrow / mailbox claims (ExchangeService owns it; opaque here)
	Settings: { [any]: any },
	Created: number,
	LastSeen: number,
}

local store: any = nil -- DataStore, or DataStores' mock (Studio "Mock")
local storeMode = "Off" -- DataStores mode: "Live" | "Studio" | "Mock" | "Off"
local LOCK_TOPIC = DataStores.Name("ProfileLock_v1")
local LOCK_STALE = settings.LockStale or 1800
local LOCK_SILENT = settings.LockSilent or 300
local LOCK_ASK_GRACE = settings.LockAskGrace or 10
local LOCK_WAIT_MAX = settings.LockWaitMax or 90
local SIZE_WARN = settings.SizeWarn or 3000000
local SIZE_TRIM = settings.SizeTrim or 3800000
local SIZE_LIMIT = 4194304 - 20000 -- DataStore value limit (4 MB) with headroom for the lock
local started = false

local profiles: { [Player]: Profile } = {}
local canSave: { [Player]: boolean } = {}
local dirty: { [Player]: boolean } = {}
local saveSoonPending: { [Player]: boolean } = {}
local saving: { [Player]: boolean } = {}
local activeSince: { [Player]: number } = {}
local creating: { [Player]: boolean } = {}
local lastRename: { [Player]: number } = {}
local releases: { [Player]: { Done: boolean } } = {}
local releasingUsers: { [number]: boolean } = {}
local lastWrite: { [Player]: number } = {} -- os.clock() of the last UpdateAsync (MIN_WRITE_GAP)
local MIN_WRITE_GAP = 6
local memoryProfiles: { [number]: Profile } = {} -- Studio memory-only: kept across a rejoin to the same server

-- Value helpers ----------------------------------------------------------------------------------------------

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
	if typeof(v) == "string" and #v > 0 and #v <= maxLen and utf8.len(v) ~= nil then
		return v
	end
	return nil
end

-- A copy holding only data-store-safe values (strings, finite numbers, booleans, tables with string / number keys).
local function jsonSafe(v: any, depth: number?): any
	local d = depth or 0
	local t = typeof(v)
	if t == "string" then
		return if utf8.len(v) ~= nil then v else nil
	elseif t == "boolean" then
		return v
	elseif t == "number" then
		return if finite(v) then v else nil
	elseif t == "table" and d < 8 then
		local out = {}
		for k, value in v do
			if (typeof(k) == "string" and utf8.len(k) ~= nil) or (finite(k) and k % 1 == 0) then
				out[k] = jsonSafe(value, d + 1)
			end
		end
		return out
	end
	return nil
end

local function tableOr(v: any): { [any]: any }
	return if type(v) == "table" then (jsonSafe(v) or {}) else {}
end

-- Sparse numeric maps: stored as { ["7"] = value }; loads accept number or numeric-string keys.
local function encodeSparse(map: { [number]: any }, encode: (any) -> any): { [string]: any }
	local out = {}
	for index, value in map do
		out[tostring(index)] = encode(value)
	end
	return out
end

local function decodeSparse(raw: any, maxIndex: number): { [number]: any }
	local out = {}
	if type(raw) ~= "table" then
		return out
	end
	for k, value in raw do
		local index = tonumber(k)
		if index and index % 1 == 0 and index >= 1 and index <= maxIndex then
			out[index] = value
		end
	end
	return out
end

-- Items ------------------------------------------------------------------------------------------------------

function ProfileService.FitsSlot(itemSlot: any, equipSlot: any): boolean
	if itemSlot == "Ring" then
		return equipSlot == "Ring1" or equipSlot == "Ring2"
	end
	return typeof(itemSlot) == "string" and itemSlot == equipSlot and equipSlotSet[equipSlot] == true
end

function ProfileService.SanitizeItem(raw: any): Item?
	if type(raw) ~= "table" then
		return nil
	end
	local guid = str(raw.Guid, 64)
	local base = str(raw.Base, 64)
	local slot = str(raw.Slot, 16)
	local rarity = str(raw.Rarity, 16)
	if not (guid and base and slot and rarity and baseSlotSet[slot] and raritySet[rarity]) then
		return nil
	end
	local item: Item = {
		Guid = guid,
		Base = base,
		Slot = slot,
		Rarity = rarity,
		ItemLevel = int(raw.ItemLevel, 1, 1, MAX_ITEM_LEVEL),
		Affixes = {},
		Seed = if finite(raw.Seed) then math.floor(raw.Seed) else 0,
	}
	if type(raw.Implicit) == "table" then
		local id = str(raw.Implicit.Id, 64)
		if id and finite(raw.Implicit.Value) then
			item.Implicit = { Id = id, Value = raw.Implicit.Value }
		end
	end
	if type(raw.Affixes) == "table" then
		for _, affix in ipairs(raw.Affixes) do
			if #item.Affixes >= MAX_AFFIXES then
				break
			end
			local id = type(affix) == "table" and str(affix.Id, 64)
			if id and finite(affix.Value) then
				table.insert(item.Affixes, { Id = id, Tier = int(affix.Tier, 1, 1, 99), Value = affix.Value })
			end
		end
	end
	item.Legendary = str(raw.Legendary, 64)
	-- the Forge (CraftService): set pieces and reroll / upgrade history survive copies and saves
	item.Set = str(raw.Set, 64)
	if finite(raw.Rerolls) and raw.Rerolls >= 1 then
		item.Rerolls = int(raw.Rerolls, 0, 0, 999)
		item.RerollIndex = if finite(raw.RerollIndex) then int(raw.RerollIndex, 1, 1, MAX_AFFIXES) else nil
	end
	if finite(raw.Upgrades) and raw.Upgrades >= 1 then
		item.Upgrades = int(raw.Upgrades, 0, 0, 999)
	end
	-- soulbound (Shared/Online/Exchange.IsBound): quest rewards, Umbral Caches; never listed, traded or banked
	if raw.Bound == true then
		item.Bound = true
	end
	return item
end

local function copyItem(item: Item): Item
	return ProfileService.SanitizeItem(item) :: Item -- also a deep copy
end

-- Characters and profiles ------------------------------------------------------------------------------------

local function championValid(championId: any): boolean
	local def = typeof(championId) == "string" and ChampionDefinitions[championId]
	return def ~= nil and def ~= false and (def :: any).Playable ~= false and type((def :: any).Abilities) == "table"
		and next((def :: any).Abilities) ~= nil
end

-- The Vessel's kit: { [slot] = abilityId } (the hero's starting loadout).
local function kitOf(championId: string): { [string]: string }
	local out = {}
	local champion = ChampionDefinitions[championId] :: any
	for _, slot in Loadout.Slots do
		local id = champion and champion.Abilities and champion.Abilities[slot]
		if type(id) == "string" and AbilityDefinitions[id] then
			out[slot] = id
		end
	end
	return out
end

local function blankCharacter(championId: string): Character
	local kit = kitOf(championId)
	local abilities = {}
	for _, id in kit do
		abilities[id] = { Rank = 1 }
	end
	return {
		Id = HttpService:GenerateGUID(false),
		ChampionId = championId,
		Level = 1,
		Xp = 0,
		Bag = {},
		Equipment = {},
		Zone = "Outskirts",
		Waypoint = "Outskirts_Town",
		Waypoints = {},
		Quests = {},
		Talents = {},
		Played = 0,
		Created = os.time(),
		Name = nil,
		Class = Classes.ForChampion(championId),
		ClassLoadouts = {},
		Loadout = kit,
		Abilities = abilities,
		Runes = {},
		Sockets = {},
		Essence = 0,
		Discovered = {},
		Npcs = {},
		Unlocks = {},
		Secrets = {},
		Mounts = {},
		Mount = nil,
		Stable = {}, -- MountService / PetService (ONLINE.md "Mounts and Companions")
		War = {}, -- FactionService / WarService (ONLINE.md "Factions"): Faction, PledgedAt, Marks, Season, Honor, ...
		Achievements = {},
		Tally = {},
		Title = nil,
		Login = { Last = 0, Streak = 0, Claimed = 0 },
		Dailies = { Day = 0, Tasks = {}, Base = {}, Done = {} },
		Housing = {}, -- HousingService (ONLINE.md "Guilds and housing"): { Owned, Layout = { "id|x|z|r|t" }, Privacy }
		Materials = {},
		Professions = {},
		Endgame = {},
		Story = {}, -- StoryService (ONLINE.md "Main Story")
		Shards = {}, -- CraftService (ONLINE.md "Section 3"): { [shardId] = count }
		Wardrobe = {}, -- { [baseId] = true }: every base ever looted
		Transmog = {}, -- { [equipSlot] = baseId }: the look shown for that slot
		Patrons = {}, -- { [classId] = championId } (PatronService)
		Look = HeroLook.Default(), -- HeroLook (filled in per class on load / CreateHero)
	}
end

local function blankProfile(): Profile
	return {
		Version = CURRENT_VERSION,
		Hero = nil,
		Characters = {},
		Stash = { Tabs = settings.StashTabsDefault, Items = {} },
		Gold = 0,
		Cosmetics = {},
		BattlePass = {},
		Exchange = {},
		Settings = {},
		Created = os.time(),
		LastSeen = os.time(),
	}
end

-- Puts each overflow item into the first free index of `map` (1..size); returns the ones that didn't fit.
local function place(map: { [number]: Item }, size: number, items: { Item }): { Item }
	local left = {}
	local index = 1
	for _, item in items do
		while index <= size and map[index] do
			index += 1
		end
		if index <= size then
			map[index] = item
		else
			table.insert(left, item)
		end
	end
	return left
end

-- The hero's ability fields (wave 2). Only shapes are checked here (known slots, ability ids, ranks, counts);
-- LoadoutService validates what may be equipped (Codex) when it applies the loadout.
local function sanitizeAbilityFields(character: Character, raw: any)
	if type(raw.Loadout) == "table" then
		local loadout = {}
		for _, slot in Loadout.Slots do
			local id = str(raw.Loadout[slot], 64)
			if id and AbilityDefinitions[id] then
				loadout[slot] = id
			end
		end
		character.Loadout = loadout
	end
	if type(raw.Abilities) == "table" and next(raw.Abilities) ~= nil then
		local abilities = {}
		for id, entry in raw.Abilities do
			-- unknown ids are kept (an ability renamed in data must not cost the player its ranks)
			if str(id, 64) then
				local rank = if type(entry) == "table" then entry.Rank else entry
				abilities[id] = { Rank = int(rank, 1, 1, MAX_RANK) }
			end
		end
		character.Abilities = abilities
	end
	-- the loadout only holds unlocked abilities of the hero's own; anything else is dropped from its slot
	for slot, id in character.Loadout do
		if not character.Abilities[id] then
			character.Loadout[slot] = nil
		end
	end
	if type(raw.Runes) == "table" then
		for id, count in raw.Runes do
			local n = int(count, 0, 0, MAX_RUNE_STACK)
			if str(id, 64) and n > 0 then
				character.Runes[id] = n
			end
		end
	end
	if type(raw.Sockets) == "table" then
		for id, sockets in raw.Sockets do
			if str(id, 64) and type(sockets) == "table" then
				local a = str(sockets[1] or sockets["1"], 64) or false
				local b = str(sockets[2] or sockets["2"], 64) or false
				if a or b then
					character.Sockets[id] = { a, b }
				end
			end
		end
	end
	character.Essence = int(raw.Essence, 0, 0, MAX_ESSENCE)
	if type(raw.Discovered) == "table" then
		for zoneId, cells in raw.Discovered do
			if str(zoneId, 64) and type(cells) == "table" then
				local list = {}
				for _, cell in ipairs(cells) do
					if #list >= MAX_DISCOVERED then
						break
					end
					if finite(cell) and cell % 1 == 0 and cell >= 0 and cell <= 1e7 then
						table.insert(list, cell)
					end
				end
				character.Discovered[zoneId] = list
			end
		end
	end
	character.Npcs = tableOr(raw.Npcs)
	character.Unlocks = tableOr(raw.Unlocks)
	-- wave 5b: found secrets (string ids -> true; SecretsService ignores ids it doesn't know)
	character.Secrets = {}
	if type(raw.Secrets) == "table" then
		local n = 0
		for id, on in raw.Secrets do
			if typeof(id) == "string" and #id > 0 and #id <= 48 and on == true and n < 1000 then
				character.Secrets[id] = true
				n += 1
			end
		end
	end
	character.Name = str(raw.Name, 64)
	-- classes (LoadoutService validates the parked loadouts like the live one when they come back)
	local class = str(raw.Class, 32)
	character.Class = if Classes.IsValid(class) then class else Classes.ForChampion(character.ChampionId)
	-- a class wears only its own champions' bodies: an older hero in another class's body takes its class's default
	if Classes.IsValid(character.Class) and not Classes.BodyAllowed(character.Class, character.ChampionId) then
		character.ChampionId = Classes.DefaultBody(character.Class) or character.ChampionId
	end
	if type(raw.ClassLoadouts) == "table" then
		for classId, parked in raw.ClassLoadouts do
			if Classes.IsValid(classId) and type(parked) == "table" then
				local loadout = {}
				for _, slot in Loadout.Slots do
					local id = str(parked[slot], 64)
					if id and AbilityDefinitions[id] then
						loadout[slot] = id
					end
				end
				character.ClassLoadouts[classId] = loadout
			end
		end
	end
	-- patron gods: one per class, from that class's champions
	if type(raw.Patrons) == "table" then
		for classId, championId in raw.Patrons do
			if Classes.IsValid(classId) and Classes.HasChampion(classId, championId) then
				character.Patrons[classId] = championId
			end
		end
	end
	-- the look (class base body): a save from before the base bodies keeps the frame of the champion body it wore
	character.Look = HeroLook.Sanitize(raw.Look, character.Class, if type(raw.ChampionId) == "string" then raw.ChampionId else character.ChampionId)
end

-- Wave 3 progression toys (MountService / AchievementService validate ids against their own definitions).
local function idKey(k: any): boolean
	return typeof(k) == "string" and #k > 0 and #k <= 64 and utf8.len(k) ~= nil
end

local function sanitizeToyFields(character: Character, raw: any)
	local n = 0
	if type(raw.Mounts) == "table" then
		for id, on in raw.Mounts do
			if idKey(id) and on == true and n < MAX_TOY_KEYS then
				character.Mounts[id] = true
				n += 1
			end
		end
	end
	local mount = str(raw.Mount, 64)
	character.Mount = if mount and character.Mounts[mount] then mount else nil
	n = 0
	if type(raw.Achievements) == "table" then
		for id, at in raw.Achievements do
			if idKey(id) and finite(at) and n < MAX_TOY_KEYS then
				character.Achievements[id] = math.clamp(math.floor(at), 0, 1e12)
				n += 1
			end
		end
	end
	n = 0
	if type(raw.Tally) == "table" then
		for k, value in raw.Tally do
			if idKey(k) and finite(value) and n < MAX_TALLY_KEYS then
				character.Tally[k] = math.clamp(value, 0, 1e15)
				n += 1
			end
		end
	end
	local title = str(raw.Title, 80) -- SetTitle accepts up to 80 ("T:" + text)
	-- an achievement id, or an earned title text "T:<text>" (season / arena titles, Hero.Endgame.Titles; wave 9)
	character.Title = if title and (character.Achievements[title] or (string.sub(title, 1, 2) == "T:" and #title > 2)) then title else nil
	local login = type(raw.Login) == "table" and raw.Login or {}
	character.Login = {
		Last = int(login.Last, 0, 0, 1e7),
		Streak = int(login.Streak, 0, 0, 1e6),
		Claimed = int(login.Claimed, 0, 0, 1e7),
	}
	local dailies = type(raw.Dailies) == "table" and raw.Dailies or {}
	local tasks, base, done = {}, {}, {}
	if type(dailies.Tasks) == "table" then
		for _, id in ipairs(dailies.Tasks) do
			if idKey(id) and #tasks < 8 then
				table.insert(tasks, id)
			end
		end
	end
	if type(dailies.Base) == "table" then
		for k, value in dailies.Base do
			if idKey(k) and finite(value) then
				base[k] = value
			end
		end
	end
	if type(dailies.Done) == "table" then
		for id, on in dailies.Done do
			if idKey(id) and on == true then
				done[id] = true
			end
		end
	end
	character.Dailies = { Day = int(dailies.Day, 0, 0, 1e7), Tasks = tasks, Base = base, Done = done }
	-- materials bag (ProfessionService; string ids -> whole counts) and the opaque professions table it validates
	n = 0
	if type(raw.Materials) == "table" then
		for id, count in raw.Materials do
			if idKey(id) and finite(count) and count >= 1 and n < MAX_TOY_KEYS then
				character.Materials[id] = math.clamp(math.floor(count), 1, 1e6)
				n += 1
			end
		end
	end
	character.Professions = tableOr(raw.Professions)
end

local function sanitizeCharacter(raw: any, seen: { [string]: boolean }, userId: number): Character?
	if type(raw) ~= "table" then
		return nil
	end
	local championId = str(raw.ChampionId, 40)
	if not championId then
		return nil
	end
	if not ChampionDefinitions[championId] then
		-- kept (never delete data over a renamed champion); it just can't enter the world until fixed
		warn(`[ProfileService] User {userId} has a hero of unknown champion {championId}.`)
	end
	local character = blankCharacter(championId)
	character.Id = str(raw.Id, 64) or character.Id
	character.Level = int(raw.Level, 1, 1, Leveling.MaxLevel)
	character.Xp = int(raw.Xp, 0, 0, math.max(Leveling.XpToNext(character.Level) - 1, 0))
	character.Zone = str(raw.Zone, 64) or character.Zone
	character.Waypoint = str(raw.Waypoint, 64) or character.Waypoint
	if type(raw.Waypoints) == "table" then
		for id, on in raw.Waypoints do
			if str(id, 64) and on == true then
				character.Waypoints[id] = true
			end
		end
	end
	character.Quests = tableOr(raw.Quests)
	character.Talents = tableOr(raw.Talents)
	character.Played = int(raw.Played, 0, 0, 1e12)
	character.Created = int(raw.Created, os.time(), 0, 1e12)
	sanitizeAbilityFields(character, raw)
	sanitizeToyFields(character, raw)
	character.Housing = tableOr(raw.Housing) -- HousingService validates its contents
	character.Stable = tableOr(raw.Stable) -- MountService / PetService sanitize their keys on use
	character.War = tableOr(raw.War) -- FactionService sanitizes it on use
	character.Endgame = tableOr(raw.Endgame) -- opaque; RiftService / ParagonService sanitize their parts on use
	character.Story = tableOr(raw.Story) -- StoryService sanitizes it on use (ONLINE.md "Main Story")
	character.Shards = tableOr(raw.Shards) -- CraftService validates ids / counts on use
	character.Wardrobe = tableOr(raw.Wardrobe)
	character.Transmog = tableOr(raw.Transmog)

	local overflow: { Item } = {}
	local function accept(rawItem: any): Item?
		local item = ProfileService.SanitizeItem(rawItem)
		if not item then
			return nil
		end
		if seen[item.Guid] then
			warn(`[ProfileService] User {userId}: dropped a duplicate of item {item.Guid}.`)
			return nil
		end
		seen[item.Guid] = true
		return item
	end
	if type(raw.Equipment) == "table" then
		for slot, rawItem in raw.Equipment do
			local item = accept(rawItem)
			if item then
				if ProfileService.FitsSlot(item.Slot, slot) and not character.Equipment[slot] then
					character.Equipment[slot] = item
				else
					table.insert(overflow, item)
				end
			end
		end
	end
	for index, rawItem in decodeSparse(raw.Bag, math.huge) do
		local item = accept(rawItem)
		if item then
			if index <= settings.BagSize then
				character.Bag[index] = item
			else
				table.insert(overflow, item)
			end
		end
	end
	local lost = place(character.Bag, settings.BagSize, overflow)
	if #lost > 0 then
		-- the caller puts these in the stash
		(character :: any)._Overflow = lost
	end
	return character
end

local function sanitizeProfile(raw: any, userId: number): Profile
	local profile = blankProfile()
	if type(raw) ~= "table" then
		return profile
	end
	profile.Gold = int(raw.Gold, 0, 0, settings.MaxGold)
	profile.Cosmetics = tableOr(raw.Cosmetics)
	profile.BattlePass = tableOr(raw.BattlePass)
	profile.Exchange = tableOr(raw.Exchange) -- ExchangeService validates its entries on load
	profile.Settings = tableOr(raw.Settings)
	profile.Created = int(raw.Created, os.time(), 0, 1e12)
	profile.LastSeen = int(raw.LastSeen, os.time(), 0, 1e12)

	local seen: { [string]: boolean } = {}
	local overflow: { Item } = {}
	local hero = sanitizeCharacter(raw.Hero, seen, userId)
	if hero then
		for _, item in (hero :: any)._Overflow or {} do
			table.insert(overflow, item)
		end
		(hero :: any)._Overflow = nil
		profile.Hero = hero
		profile.Characters = { [1] = hero }
	end

	local stash = type(raw.Stash) == "table" and raw.Stash or {}
	profile.Stash.Tabs = int(stash.Tabs, settings.StashTabsDefault, 1, settings.StashTabsCap)
	local stashSize = profile.Stash.Tabs * settings.StashTabSize
	for index, rawItem in decodeSparse(stash.Items, math.huge) do
		local item = ProfileService.SanitizeItem(rawItem)
		if item and not seen[item.Guid] then
			seen[item.Guid] = true
			if index <= stashSize then
				profile.Stash.Items[index] = item
			else
				table.insert(overflow, item)
			end
		end
	end
	-- migration 1 -> 2: the folded characters' items (after the stash's own)
	local migrated = 0
	if type(raw._MigratedItems) == "table" then
		for _, rawItem in raw._MigratedItems do
			local item = ProfileService.SanitizeItem(rawItem)
			if item and not seen[item.Guid] then
				seen[item.Guid] = true
				table.insert(overflow, item)
				migrated += 1
			end
		end
	end
	local lost = place(profile.Stash.Items, stashSize, overflow)
	if #lost > 0 and profile.Hero then
		lost = place(profile.Hero.Bag, settings.BagSize, lost)
	end
	for _, item in lost do
		warn(`[ProfileService] User {userId}: no room for item {item.Guid} ({item.Base}); dropped.`)
	end
	local folded = int(raw._MigratedCount, 0, 0, 1e3)
	if folded > 0 or migrated > 0 then
		(profile :: any)._MigrationNote = if folded > 0
			then `Your characters are now one hero{if profile.Hero then ` ({profile.Hero.ChampionId}, level {profile.Hero.Level})` else ""}. The other {folded} character{if folded == 1 then "'s" else "s'"} items ({migrated}) moved to your stash{if #lost > 0 then `; {#lost} didn't fit` else ""}.`
			else "Your characters are now one hero."
	elseif raw._MigratedCount ~= nil and profile.Hero then
		(profile :: any)._MigrationNote = "Your character is now your hero."
	end
	return profile
end

-- Raw saved data -> (profile, saveable). Migrates first; a failed migration or a newer Version is read-only.
local function fromStored(raw: any, userId: number): (Profile, boolean)
	if type(raw) ~= "table" then
		return blankProfile(), true
	end
	local version = int(raw.Version, 1, 1, 1e6)
	if version > CURRENT_VERSION then
		warn(`[ProfileService] User {userId}'s profile is Version {version} (this server knows {CURRENT_VERSION}); read-only.`)
		return sanitizeProfile(raw, userId), false
	end
	local ok, err = pcall(function()
		while version < CURRENT_VERSION do
			local migrate = MIGRATIONS[version]
			if migrate then
				migrate(raw)
			end
			version += 1
		end
	end)
	if not ok then
		warn(`[ProfileService] User {userId}'s profile failed to migrate ({err}); read-only this session.`)
		return sanitizeProfile(raw, userId), false
	end
	local profile = sanitizeProfile(raw, userId)
	profile.Version = CURRENT_VERSION
	return profile, true
end

local function serializeCharacter(character: Character)
	local equipment = {}
	for slot, item in character.Equipment do
		equipment[slot] = copyItem(item)
	end
	local loadout = {}
	for _, slot in Loadout.Slots do
		local id = character.Loadout[slot]
		if type(id) == "string" then
			loadout[slot] = id
		end
	end
	local sockets = {}
	for id, pair in character.Sockets do
		if type(pair) == "table" and (pair[1] or pair[2]) then
			sockets[id] = { pair[1] or false, pair[2] or false }
		end
	end
	return {
		Id = character.Id,
		ChampionId = character.ChampionId,
		Level = character.Level,
		Xp = character.Xp,
		Bag = encodeSparse(character.Bag, copyItem),
		Equipment = equipment,
		Zone = character.Zone,
		Waypoint = character.Waypoint,
		Waypoints = jsonSafe(character.Waypoints) or {},
		Quests = jsonSafe(character.Quests) or {},
		Talents = jsonSafe(character.Talents) or {},
		Played = character.Played,
		Created = character.Created,
		Name = character.Name,
		Class = character.Class,
		ClassLoadouts = jsonSafe(character.ClassLoadouts) or {},
		Loadout = loadout,
		Abilities = jsonSafe(character.Abilities) or {},
		Runes = jsonSafe(character.Runes) or {},
		Sockets = jsonSafe(sockets) or {},
		Essence = character.Essence,
		Discovered = jsonSafe(character.Discovered) or {},
		Npcs = jsonSafe(character.Npcs) or {},
		Unlocks = jsonSafe(character.Unlocks) or {},
		Secrets = jsonSafe(character.Secrets) or {},
		Mounts = jsonSafe(character.Mounts) or {},
		Mount = character.Mount,
		Stable = jsonSafe(character.Stable) or {},
		War = jsonSafe(character.War) or {},
		Achievements = jsonSafe(character.Achievements) or {},
		Tally = jsonSafe(character.Tally) or {},
		Title = character.Title,
		Login = jsonSafe(character.Login) or {},
		Dailies = jsonSafe(character.Dailies) or {},
		Housing = jsonSafe(character.Housing) or {},
		Materials = jsonSafe(character.Materials) or {},
		Professions = jsonSafe(character.Professions) or {},
		Endgame = jsonSafe(character.Endgame) or {},
		Story = jsonSafe(character.Story) or {},
		Shards = jsonSafe(character.Shards) or {},
		Wardrobe = jsonSafe(character.Wardrobe) or {},
		Transmog = jsonSafe(character.Transmog) or {},
		Patrons = jsonSafe(character.Patrons) or {},
		Look = HeroLook.Sanitize(character.Look, Classes.Of(character), character.ChampionId),
	}
end

local function serialize(profile: Profile)
	return {
		Version = CURRENT_VERSION,
		Hero = if profile.Hero then serializeCharacter(profile.Hero) else nil,
		Stash = { Tabs = profile.Stash.Tabs, Items = encodeSparse(profile.Stash.Items, copyItem) },
		Gold = profile.Gold,
		Cosmetics = jsonSafe(profile.Cosmetics) or {},
		BattlePass = jsonSafe(profile.BattlePass) or {},
		Exchange = jsonSafe(profile.Exchange) or {},
		Settings = jsonSafe(profile.Settings) or {},
		Created = profile.Created,
		LastSeen = profile.LastSeen,
	}
end

-- Events -----------------------------------------------------------------------------------------------------

local function key(userId: number): string
	return "u_" .. userId
end

-- The hero, once the profile is loaded (and not being released).
local function activeCharacter(player: Player): Character?
	local profile = profiles[player]
	return if profile and not releases[player] then profile.Hero else nil
end

function ProfileService.RefreshAttributes(player: Player)
	if not player.Parent then
		return
	end
	local hero = activeCharacter(player)
	player:SetAttribute("OnlineSlot", if hero then 1 else nil)
	player:SetAttribute("OnlineLevel", if hero then hero.Level else nil)
	player:SetAttribute("OnlineHero", if hero then hero.Name or player.DisplayName else nil)
end

function ProfileService.PublishProfile(player: Player)
	local profile = profiles[player]
	if not profile then
		return
	end
	local hero = profile.Hero
	OnlineNet.Fire(player, "Profile", {
		Hero = if hero then { Name = hero.Name or player.DisplayName, ChampionId = hero.ChampionId, Class = Classes.Of(hero), Level = hero.Level } else nil,
		Gold = profile.Gold,
		Essence = if hero then hero.Essence else 0,
		-- wave-1 fields (the old CharacterSelect reads these until HeroSetup replaces it)
		MaxSlots = 1,
		Characters = if hero then { { Slot = 1, Id = hero.Id, ChampionId = hero.ChampionId, Level = hero.Level } } else {},
		ActiveSlot = if hero then 1 else nil,
	})
end

local function statsFor(player: Player, character: Character): { [string]: number }
	local gear = getGearStatService()
	if gear and type(gear.GetStats) == "function" then
		local ok, stats = pcall(gear.GetStats, player)
		if ok and type(stats) == "table" then
			return stats
		end
	end
	return Leveling.LevelStats(character.Level)
end

function ProfileService.PublishCharacter(player: Player)
	local profile = profiles[player]
	local character = activeCharacter(player)
	if not (profile and character) then
		return
	end
	OnlineNet.Fire(player, "Character", {
		Slot = 1,
		Id = character.Id,
		Name = character.Name or player.DisplayName,
		ChampionId = character.ChampionId,
		Class = Classes.Of(character),
		Level = character.Level,
		Xp = character.Xp,
		XpToNext = Leveling.XpToNext(character.Level),
		Gold = profile.Gold,
		Essence = character.Essence,
		Stats = statsFor(player, character),
		Power = Leveling.Power(character.Level),
	})
end

-- Saving -----------------------------------------------------------------------------------------------------

local function accruePlayed(player: Player)
	local profile = profiles[player]
	local character = profile and profile.Hero -- also while releasing (the final save)
	local since = activeSince[player]
	local now = os.time()
	if character and since then
		character.Played += math.max(now - since, 0)
	end
	activeSince[player] = if character then now else nil
end

-- Size guard: the serialized record's JSON length; over SIZE_TRIM the trimmable logs are halved (map discovery
-- cells per zone, then the profession journal) until it fits. Returns the size after trimming.
local warnedSize: { [number]: boolean } = {}
local function jsonSize(data: any): number
	local ok, encoded = pcall(HttpService.JSONEncode, HttpService, data)
	return if ok then #encoded else math.huge
end
local function guardSize(userId: number, data: any): number
	local size = jsonSize(data)
	if size > SIZE_WARN and not warnedSize[userId] then
		warnedSize[userId] = true
		warn(`[ProfileService] User {userId}'s profile is {math.floor(size / 1024)} KB (warn at {math.floor(SIZE_WARN / 1024)} KB).`)
	end
	local hero = data.Hero
	local rounds = 0
	while size > SIZE_TRIM and type(hero) == "table" and rounds < 6 do
		rounds += 1
		if type(hero.Discovered) == "table" then
			for zoneId, cells in hero.Discovered do
				if type(cells) == "table" and #cells > 50 then
					local kept = {}
					for i = 1, math.floor(#cells / 2) do
						kept[i] = cells[i]
					end
					hero.Discovered[zoneId] = kept
				end
			end
		end
		local professions = hero.Professions
		if type(professions) == "table" and type(professions.Journal) == "table" and rounds > 1 then
			professions.Journal = {}
		end
		size = jsonSize(data)
		warn(`[ProfileService] Trimmed user {userId}'s profile logs to {math.floor(size / 1024)} KB.`)
	end
	return size
end

-- Returns true when the write landed (or there was nothing to write).
local function save(player: Player, release: boolean): boolean
	while saving[player] do
		task.wait(0.1)
	end
	local profile = profiles[player]
	if not profile then
		return true
	end
	accruePlayed(player)
	profile.LastSeen = os.time()
	dirty[player] = nil
	if not store then
		if release then
			memoryProfiles[player.UserId] = profile
		end
		return true
	end
	if not canSave[player] then
		return true
	end
	saving[player] = true
	local userId = player.UserId
	local data = serialize(profile) -- snapshot now: later edits go in the next save
	if guardSize(userId, data) > SIZE_LIMIT then
		saving[player] = nil
		dirty[player] = true
		warn(`[ProfileService] {player.Name}'s profile is over the 4 MB DataStore limit even after trimming; not written.`)
		return false
	end
	if not release then
		-- one write per key per 6 s (the DataStore per-key limit): a burst of SaveSoon / SaveNow calls queues here
		local gap = (lastWrite[player] or -math.huge) + MIN_WRITE_GAP - os.clock()
		if gap > 0 then
			task.wait(gap)
		end
		if storeMode ~= "Mock" then
			-- autosaves / SaveSoon wait a little for request budget; releases (leave, shutdown) never wait
			DataStores.WaitForBudget(Enum.DataStoreRequestType.UpdateAsync, 20)
		end
	end
	lastWrite[player] = os.clock()
	local lost = false
	local ok, err = pcall(function()
		store:UpdateAsync(key(userId), function(old)
			lost = false
			local lock = type(old) == "table" and old.Lock
			if type(lock) ~= "table" or lock.JobId ~= game.JobId then
				lost = true -- another server took (and maybe released) the profile: our copy is stale
				return nil
			end
			data.Lock = if release then nil else { JobId = game.JobId, Time = os.time() }
			return data, { userId }
		end)
	end)
	saving[player] = nil
	if not ok then
		dirty[player] = true
		warn(`[ProfileService] Failed to save {player.Name}'s Online profile: {err}`)
		return false
	end
	if lost then
		canSave[player] = false
		warn(`[ProfileService] {player.Name}'s Online profile was opened by another server; this session stops saving it.`)
		OnlineNet.Toast(player, "Your profile was opened on another server. Progress here is no longer saved.", "Warn")
	end
	return true
end

function ProfileService.MarkDirty(player: Player)
	if profiles[player] then
		dirty[player] = true
	end
end

function ProfileService.SaveSoon(player: Player)
	if not profiles[player] then
		return
	end
	dirty[player] = true
	if saveSoonPending[player] then
		return
	end
	saveSoonPending[player] = true
	task.delay(SAVE_SOON_DELAY, function()
		saveSoonPending[player] = nil
		if profiles[player] and not releases[player] and dirty[player] then
			save(player, false)
		end
	end)
end

-- True when this session's changes to the profile can be persisted (loaded, not a session-only outage profile, the
-- lock still ours). Studio without a data store counts as saveable (memory profiles).
function ProfileService.CanSave(player: Player): boolean
	if not profiles[player] then
		return false
	end
	if not store then
		return OnlineNet.IsStudio
	end
	return canSave[player] == true
end

-- Saves now (yields) and returns true only when the write landed with our lock: purchases (CosmeticService's
-- ProcessReceipt) grant only after this succeeds.
function ProfileService.SaveNow(player: Player): boolean
	if not ProfileService.CanSave(player) then
		return false
	end
	if not store then
		return true
	end
	dirty[player] = true
	local ok = save(player, false)
	return ok and canSave[player] == true
end

-- Saves with release (retried a few times), once per player even when PlayerRemoving and BindToClose both ask.
local function release(player: Player)
	local existing = releases[player]
	if existing then
		while not existing.Done do
			task.wait(0.1)
		end
		return
	end
	local state = { Done = false }
	releases[player] = state
	releasingUsers[player.UserId] = true
	if profiles[player] then
		for attempt = 1, 3 do
			if save(player, true) then
				break
			end
			if attempt < 3 then
				task.wait(attempt * 1.5)
			end
		end
	end
	profiles[player] = nil
	canSave[player] = nil
	dirty[player] = nil
	activeSince[player] = nil
	creating[player] = nil
	lastRename[player] = nil
	lastWrite[player] = nil
	releasingUsers[player.UserId] = nil
	state.Done = true
	task.delay(5, function()
		if releases[player] == state then
			releases[player] = nil
		end
	end)
end

-- Loading ----------------------------------------------------------------------------------------------------

-- One UpdateAsync that takes the lock. Status: "ok" (data = raw table or nil for a new account), "locked" (lock =
-- the holder's { JobId, Time }), "newer" (read-only: lock not taken), "error". A lock held by another server is
-- stolen when it is older than `staleAfter` seconds (LOCK_STALE, or LOCK_SILENT once the holder had its chance).
local function tryLoad(userId: number, staleAfter: number): (string, any, any, any)
	local status, data, lockInfo = "error", nil, nil
	local ok, err = pcall(function()
		store:UpdateAsync(key(userId), function(old)
			-- may run more than once and must not yield: only plain assignments in here
			local now = os.time()
			data, lockInfo = nil, nil
			if type(old) == "table" then
				local lock = old.Lock
				if type(lock) == "table" and lock.JobId ~= game.JobId and now - (tonumber(lock.Time) or 0) < staleAfter then
					status = "locked"
					lockInfo = { JobId = tostring(lock.JobId), Time = tonumber(lock.Time) or 0 }
					return nil
				end
				if (tonumber(old.Version) or 1) > CURRENT_VERSION then
					status = "newer"
					data = old
					return nil
				end
			end
			local value = if type(old) == "table" then old else { Version = CURRENT_VERSION, Created = now }
			value.Lock = { JobId = game.JobId, Time = now }
			status = "ok"
			data = value
			return value, { userId }
		end)
	end)
	if not ok then
		return "error", nil, err, nil
	end
	return status, data, nil, lockInfo
end

-- Clears our lock without writing anything else (the player left while their profile was loading, or another server
-- asked about a lock we hold without having the player).
local function dropLock(userId: number)
	pcall(function()
		store:UpdateAsync(key(userId), function(old)
			if type(old) == "table" and type(old.Lock) == "table" and old.Lock.JobId == game.JobId then
				old.Lock = nil
				return old, { userId }
			end
			return nil
		end)
	end)
end

-- Lock hand-over across servers (MessagingService). Message { U = userId, H = holder JobId, F = asking JobId }.
local releaseHandler: ((number) -> ())? = nil -- set in Start
local function askRelease(userId: number, holder: string)
	if storeMode == "Mock" then
		-- one Studio server: deliver locally (a simulated holder from SimulateLock never answers)
		if holder == game.JobId and releaseHandler then
			task.spawn(releaseHandler, userId)
		end
		return
	end
	task.spawn(function()
		local ok, err = pcall(MessagingService.PublishAsync, MessagingService, LOCK_TOPIC, { U = userId, H = holder, F = game.JobId })
		if not ok then
			warn(`[ProfileService] Couldn't ask server {holder} to release user {userId}'s profile: {err}`)
		end
	end)
end

local function load(player: Player)
	local userId = player.UserId
	local waitUntil = os.clock() + 30
	while releasingUsers[userId] and os.clock() < waitUntil do
		task.wait(0.25) -- they rejoined this server before their release finished
	end
	if profiles[player] or not player.Parent then
		return
	end

	local profile: Profile? = nil
	local saveable = false
	if not store then
		profile = memoryProfiles[userId] or blankProfile()
		memoryProfiles[userId] = nil
	else
		local attempts = settings.LoadAttempts or 6
		local lastStatus, lastErr = "error", nil
		local errors = 0
		local lockedSince: number? = nil
		local askedHolder: string? = nil
		while player.Parent do
			local staleAfter = LOCK_STALE
			if lockedSince and os.clock() - lockedSince >= LOCK_ASK_GRACE then
				staleAfter = LOCK_SILENT -- the holder had its chance to let go: a silent lock means a dead server
			end
			local status, data, err, lockInfo = tryLoad(userId, staleAfter)
			if status == "ok" then
				profile, saveable = fromStored(data, userId)
				if lockedSince then
					print(`[ProfileService] {player.Name}'s profile lock was handed over after {math.floor(os.clock() - lockedSince)} s.`)
				end
				break
			elseif status == "newer" then
				profile = fromStored(data, userId)
				saveable = false
				break
			end
			lastStatus, lastErr = status, err
			if status == "locked" then
				local now = os.clock()
				if not lockedSince then
					lockedSince = now
					OnlineNet.Toast(player, "Your hero is still open on another server; asking it to let go...", "Warn")
				end
				local holder = lockInfo and lockInfo.JobId or "?"
				if askedHolder ~= holder then
					askedHolder = holder
					askRelease(userId, holder)
				end
				if now - (lockedSince :: number) >= LOCK_WAIT_MAX then
					warn(`[ProfileService] {player.Name}'s profile stayed locked by {holder} for {LOCK_WAIT_MAX} s; kicking.`)
					player:Kick("Your hero is still being saved on another server. Please rejoin in a minute - nothing is lost.")
					return
				end
				task.wait(3)
			else
				errors += 1
				if errors >= attempts then
					break -- outage: fall back to a session-only profile below
				end
				task.wait(2 ^ (errors - 1))
			end
		end
		if not player.Parent or releases[player] then
			if profile and saveable then
				dropLock(userId)
			end
			return
		end
		if not profile then
			warn(`[ProfileService] Could not load {player.Name}'s Online profile ({lastStatus}: {lastErr}); it will not be saved this session.`)
			profile = blankProfile()
			saveable = false
			OnlineNet.Toast(player, "Couldn't load your profile. Progress this session will not be saved.", "Warn")
		end
	end
	local loaded = profile :: Profile
	profiles[player] = loaded
	canSave[player] = saveable and store ~= nil
	if loaded.Hero then
		loaded.Characters = { [1] = loaded.Hero }
		if not loaded.Hero.Name then
			loaded.Hero.Name = player.DisplayName -- a migrated wave-1 character takes the Roblox name
		end
		activeSince[player] = os.time()
	end
	local loadedAny = loaded :: any
	local note = loadedAny._MigrationNote
	loadedAny._MigrationNote = nil
	ProfileService.RefreshAttributes(player)
	ProfileService.PublishProfile(player)
	ProfileService.PublishCharacter(player)
	ProfileService.Loaded:Fire(player, loaded)
	if type(note) == "string" then
		OnlineNet.Toast(player, note, "Info")
	end
	if canSave[player] then
		ProfileService.SaveSoon(player) -- writes the sanitized / migrated shape back early
	end
end

-- Public API -------------------------------------------------------------------------------------------------

function ProfileService.Get(player: Player): Profile?
	return profiles[player]
end

function ProfileService.IsLoaded(player: Player): boolean
	return profiles[player] ~= nil and releases[player] == nil
end

function ProfileService.Active(player: Player): Character?
	return activeCharacter(player)
end

function ProfileService.Hero(player: Player): Character?
	return activeCharacter(player)
end

function ProfileService.ActiveSlot(player: Player): number?
	return if activeCharacter(player) then 1 else nil
end

-- Wave-1 callers select a character slot; there is only the hero now, so the slot is ignored. True when the hero
-- exists and its Vessel is playable.
function ProfileService.SetActive(player: Player, _slot: number?): boolean
	local hero = activeCharacter(player)
	if not hero then
		return false
	end
	if not championValid(hero.ChampionId) then
		OnlineNet.Toast(player, "Your hero's appearance is not available.", "Warn")
		return false
	end
	if not activeSince[player] then
		activeSince[player] = os.time()
	end
	return true
end

-- Actions ----------------------------------------------------------------------------------------------------

local function trim(s: string): string
	return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

-- A hero name the player typed: trimmed, NAME_MIN..NAME_MAX characters of letters, digits, spaces, ' and -, then
-- filtered by TextService (FilterStringAsync -> GetNonChatStringForBroadcastAsync). Yields. Returns (name, nil) or
-- (nil, reason) with reason "Invalid" (shape) or "Filtered" (the filter hid part of it, or failed).
function ProfileService.FilterName(player: Player, raw: any): (string?, string?)
	if type(raw) ~= "string" or #raw > 64 or utf8.len(raw) == nil then
		return nil, "Invalid"
	end
	local name = string.gsub(trim(raw), "%s+", " ")
	if #name < NAME_MIN or #name > NAME_MAX or not string.match(name, "^[%w '%-]+$") or not string.match(name, "%a") then
		return nil, "Invalid"
	end
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(name, player.UserId, Enum.TextFilterContext.PublicChat)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	if not ok or type(result) ~= "string" or result == "" or string.find(result, "#", 1, true) then
		return nil, "Filtered"
	end
	return result, nil
end

function ProfileService.CreateHero(player: Player, championId: any, name: any?, classId: any?, look: any?): boolean
	local profile = profiles[player]
	if not profile or releases[player] or creating[player] then
		return false
	end
	if profile.Hero then
		OnlineNet.Toast(player, "You already have a hero.", "Warn")
		return false
	end
	if not (OnlineNet.IsString(championId, 40) and championValid(championId)) then
		OnlineNet.Toast(player, "Unknown appearance.", "Warn")
		return false
	end
	creating[player] = true
	local heroName = player.DisplayName
	if name ~= nil and name ~= "" then
		local filtered, reason = ProfileService.FilterName(player, name)
		if filtered then
			heroName = filtered
		else
			OnlineNet.Toast(player, if reason == "Invalid"
				then `Names are {NAME_MIN}-{NAME_MAX} letters, digits, spaces, ' or -. Using your Roblox name.`
				else "That name can't be used. Using your Roblox name.", "Warn")
		end
	end
	creating[player] = nil
	-- filtering yields: the profile may have gone, or a hero been made meanwhile
	if profiles[player] ~= profile or releases[player] or profile.Hero then
		return false
	end
	-- a class wears only its own champions' bodies (Classes.BodyAllowed)
	if Classes.IsValid(classId) and not Classes.BodyAllowed(classId, championId) then
		championId = Classes.DefaultBody(classId) or championId
	end
	local hero = blankCharacter(championId)
	hero.Name = heroName
	if Classes.IsValid(classId) then
		hero.Class = classId -- the class is the character; the body is only its starting appearance
		-- any body for any class: the first loadout is the CLASS's starter kit, whatever the body
		local starter = Classes.DefaultBody(classId)
		if starter and starter ~= championId then
			local kit = kitOf(starter)
			hero.Loadout = kit
			hero.Abilities = {}
			for _, id in kit do
				hero.Abilities[id] = { Rank = 1 }
			end
		end
	end
	hero.Look = HeroLook.Sanitize(look, Classes.Of(hero), championId)
	profile.Hero = hero
	profile.Characters = { [1] = hero }
	activeSince[player] = os.time()
	ProfileService.RefreshAttributes(player)
	ProfileService.PublishProfile(player)
	ProfileService.PublishCharacter(player)
	ProfileService.ActiveChanged:Fire(player, 1, hero)
	ProfileService.SaveSoon(player)
	do -- onboarding funnel: class picked, look chosen, awakened (one CreateHero carries all three)
		local telemetry = getTelemetry()
		if telemetry then
			for _, step in { "Class", "Look", "Awaken" } do
				pcall(telemetry.Onboarding, player, step)
			end
		end
	end
	local class = Classes.Get(Classes.Of(hero))
	OnlineNet.Toast(player, `{heroName} the {if class then class.DisplayName else "hero"} awakens.`, "Info")
	return true
end

local function onGetState(player: Player)
	if not ProfileService.IsLoaded(player) then
		OnlineNet.Toast(player, "Loading your profile...", "Info")
		return
	end
	ProfileService.PublishProfile(player)
	ProfileService.PublishCharacter(player)
end

local function onCreateHero(player: Player, championId: any, name: any, classId: any, look: any)
	if name ~= nil and not OnlineNet.IsString(name, 64, 0) then
		return
	end
	if classId ~= nil and not OnlineNet.IsString(classId, 32) then
		return
	end
	if look ~= nil and type(look) ~= "table" then
		look = nil
	end
	ProfileService.CreateHero(player, championId, name, classId, look)
end

local function onRenameHero(player: Player, name: any)
	local hero = activeCharacter(player)
	if not hero or not OnlineNet.IsString(name, 64) then
		return
	end
	local t = os.clock()
	if t - (lastRename[player] or -math.huge) < RENAME_COOLDOWN then
		OnlineNet.Toast(player, "Wait a little before renaming again.", "Warn")
		return
	end
	lastRename[player] = t
	local filtered, reason = ProfileService.FilterName(player, name)
	if not filtered then
		OnlineNet.Toast(player, if reason == "Invalid"
			then `Names are {NAME_MIN}-{NAME_MAX} letters, digits, spaces, ' or -.`
			else "That name can't be used.", "Warn")
		return
	end
	if activeCharacter(player) ~= hero then
		return
	end
	hero.Name = filtered
	ProfileService.RefreshAttributes(player)
	ProfileService.PublishProfile(player)
	ProfileService.PublishCharacter(player)
	ProfileService.SaveSoon(player)
	OnlineNet.Toast(player, `Your hero is now known as {filtered}.`, "Info")
end

-- Wave-1 alias: create the hero (Roblox name) when there is none.
local function onCreateCharacter(player: Player, championId: any)
	ProfileService.CreateHero(player, championId, nil)
end

-- Wave-1 alias: heroes can't be deleted.
local function onDeleteCharacter(player: Player, _slot: any, _typedName: any)
	if profiles[player] then
		OnlineNet.Toast(player, "Your hero can't be deleted. Change class or appearance at the shrine of Helios' Rest instead.", "Warn")
	end
end

-- Debug commands (Studio only; ServerStorage.DebugCommand:Invoke(name, playerName?, ...)) ---------------------

local registerDebugCommands: () -> ()
local function debugTarget(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

registerDebugCommands = function()
	local training = OnlineNet.Lazy("TrainingService")()
	if not OnlineNet.IsStudio or not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	-- SaveNow(playerName?) -> { Landed, Mode, Bytes }
	training.RegisterDebugCommand("SaveNow", function(name: any)
		local player = debugTarget(name)
		local profile = player and profiles[player]
		if not player or not profile then
			return "no loaded profile"
		end
		dirty[player] = true
		local landed = if store then save(player, false) and canSave[player] == true else true
		return { Landed = landed, Mode = storeMode, Bytes = jsonSize(serialize(profile)) }
	end)
	-- ProfileDump(playerName?) -> a summary of the live profile and, for "Mock" / "Studio", the stored record's lock
	training.RegisterDebugCommand("ProfileDump", function(name: any)
		local player = debugTarget(name)
		local profile = player and profiles[player]
		if not player or not profile then
			return "no loaded profile"
		end
		local hero = profile.Hero
		local bagCount = 0
		if hero then
			for _ in hero.Bag do
				bagCount += 1
			end
		end
		local stored = if storeMode == "Mock" then DataStores.MockPeek(settings.StoreName, key(player.UserId)) else nil
		local stores = {}
		for _, entry in DataStores.Registry() do
			table.insert(stores, `{entry.Name} [{entry.Kind}] {entry.Mode}`)
		end
		return {
			Mode = storeMode,
			Store = DataStores.Name(settings.StoreName),
			Key = key(player.UserId),
			CanSave = ProfileService.CanSave(player),
			Dirty = dirty[player] == true,
			Bytes = jsonSize(serialize(profile)),
			Version = CURRENT_VERSION,
			Gold = profile.Gold,
			Hero = hero and { Name = hero.Name, Level = hero.Level, Class = (hero :: any).Class, Bag = bagCount },
			StoredLock = stored and stored.Lock,
			StoredLevel = stored and stored.Hero and stored.Hero.Level,
			JobId = game.JobId,
			Stores = stores,
		}
	end)
	-- SimulateLock(playerName?, kind) ("Mock" store only): writes another server's lock into the player's record.
	-- kind "dead" = a lock last refreshed 10 minutes ago by a server that never answers (stolen after LockAskGrace);
	-- "live" = a fresh lock that never answers (the player is kicked after LockWaitMax); "ours" = our own lock.
	-- Then call ProfileReload to run the load path against it.
	training.RegisterDebugCommand("SimulateLock", function(name: any, kind: any)
		if storeMode ~= "Mock" then
			return "SimulateLock needs Config.Online.PersistInStudio = \"Mock\""
		end
		local player = debugTarget(name)
		if not player then
			return "no player"
		end
		local record = DataStores.MockPeek(settings.StoreName, key(player.UserId)) or { Version = CURRENT_VERSION }
		local age = if kind == "live" then 0 else 600
		record.Lock = { JobId = if kind == "ours" then game.JobId else "SIMULATED-" .. tostring(kind or "dead"), Time = os.time() - age }
		DataStores.MockPoke(settings.StoreName, key(player.UserId), record)
		return record.Lock
	end)
	-- ProfileReload(playerName?): drops the in-memory profile WITHOUT saving or releasing it, then loads it again
	-- from the store (tests locks, migrations and that the last save round-trips).
	training.RegisterDebugCommand("ProfileReload", function(name: any)
		local player = debugTarget(name)
		if not player then
			return "no player"
		end
		profiles[player] = nil
		canSave[player] = nil
		dirty[player] = nil
		task.spawn(load, player)
		return "reloading"
	end)
	-- MockFail(count): the mock profile store errors on its next `count` calls (retry / backoff paths)
	training.RegisterDebugCommand("MockFail", function(count: any)
		DataStores.MockFail(settings.StoreName, tonumber(count) or 1)
		return "ok"
	end)
end

-- Start ------------------------------------------------------------------------------------------------------

function ProfileService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	store, storeMode = DataStores.Get(settings.StoreName, nil, settings.PersistInStudio)
	if storeMode == "Off" then
		print("[ProfileService] Studio session: Online profiles are memory-only (Config.Online.PersistInStudio = false).")
	elseif storeMode ~= "Live" then
		print(`[ProfileService] Studio session: Online profiles persist to {DataStores.Name(settings.StoreName)} ({storeMode}).`)
	end

	-- Lock hand-over: another server asks us to let go of a profile we hold (see the header).
	releaseHandler = function(userId: number)
		for player, _ in profiles do
			if player.UserId == userId and not releases[player] then
				release(player)
				if player.Parent then
					player:Kick("Your hero was opened on another server.")
				end
				return
			end
		end
		if not releasingUsers[userId] then
			dropLock(userId) -- a lock we hold without the player (left mid-load): clear it
		end
	end
	if storeMode == "Live" or storeMode == "Studio" then
		task.spawn(function()
			local ok, err = pcall(MessagingService.SubscribeAsync, MessagingService, LOCK_TOPIC, function(packet)
				local message = type(packet) == "table" and packet.Data
				if type(message) ~= "table" or message.H ~= game.JobId or message.F == game.JobId then
					return
				end
				local userId = tonumber(message.U)
				if userId and releaseHandler then
					task.spawn(releaseHandler, userId)
				end
			end)
			if not ok then
				warn(`[ProfileService] Lock hand-over topic unavailable ({err}); held locks wait for LockSilent.`)
			end
		end)
	end
	registerDebugCommands()

	OnlineNet.On("GetState", onGetState)
	OnlineNet.On("CreateHero", onCreateHero)
	OnlineNet.On("RenameHero", onRenameHero)
	OnlineNet.On("CreateCharacter", onCreateCharacter)
	OnlineNet.On("DeleteCharacter", onDeleteCharacter)

	Players.PlayerAdded:Connect(load)
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		-- deferred so other services' leave handlers can still write into the profile first
		task.defer(release, player)
	end)

	task.spawn(function()
		while true do
			task.wait(settings.AutosaveInterval)
			local list = {}
			for player in profiles do
				table.insert(list, player)
			end
			for _, player in list do
				if profiles[player] and not releases[player] then
					task.spawn(save, player, false)
					task.wait(0.2) -- spread the writes
				end
			end
		end
	end)

	game:BindToClose(function()
		-- Roblox gives BindToClose 30 s in all; release everyone in parallel and stop waiting at 25 s.
		local pending = 0
		local list = {}
		for player in profiles do
			table.insert(list, player)
		end
		for _, player in list do
			pending += 1
			task.spawn(function()
				release(player)
				pending -= 1
			end)
		end
		local deadline = os.clock() + 25
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return ProfileService
