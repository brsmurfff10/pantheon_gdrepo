-- Pantheon Online boss intros (roblox/ONLINE.md "Wave 9: Closing the gaps", stream D). Every boss the world, a
-- dungeon, the raid or a rift throws at a hero gets the main story's entrance (Controllers/Online/Cutscene
-- BossIntro): the first time a hero meets that boss, a short camera swing onto it (at most PAN_MAX s, skippable) and
-- its name card; every time after, the name card alone over the HUD.
--
-- Reuses the story's OnlineEvent "StoryBossIntro" { Key, Name, Epithet, Model, Full, Color, Pan } (no new remote):
-- Pan (seconds) makes the client play the short swing instead of the story's long one.
--
-- Never a lock in a fight under way: with opts.Engaged (the boss is already fighting) nobody gets the camera, only the
-- card. Otherwise the boss is stunned for the swing (CombatService "Stunned"), so it can't open on a hero whose camera
-- is busy.
--
-- Seen per hero: Hero.Endgame.Intro.Bosses = { [bossKey] = true } (Hero.Endgame is opaque to ProfileService and saved
-- as is; missing on old heroes = nothing seen yet). The main story's own bosses keep StoryService's Story.Seen.
--
-- API:
--   BossIntroService.Play(players, bossKey, displayName, model, opts?) -> number (heroes who got the full swing)
--     players      a Player or a list of them (those not loaded / not in the game are skipped)
--     bossKey      a stable id ("achlys", a mob id): what "seen" is keyed by
--     displayName  the name ("Achlys, the Death-Mist" is split at the comma when no epithet is known)
--     model        the boss's Model (the camera's focus; the stun target)
--     opts         { Epithet?, Color? (Color3: the epithet's), Engaged? (card only), Stun? (false: don't), Pan? (s),
--                    MobId? (for the epithet lookup) }
--   BossIntroService.Describe(bossKey, displayName, mobId?) -> (name, epithet)
--   BossIntroService.Seen(player, bossKey) -> boolean
--   BossIntroService.Epithets   { [bossKey or mobId] = "epithet" }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local OnlineNet = require(script.Parent.OnlineNet)
local EndgameData = require(script.Parent.EndgameData)

local getCombat = OnlineNet.Lazy("CombatService")

local BossRoster: any = nil
do
	local online = ReplicatedStorage.Shared.Online
	local module = online:FindFirstChild("BossRoster")
	if module then
		local ok, result = pcall(require, module)
		BossRoster = if ok then result else nil
	end
end

local BossIntroService = {}

local PAN = 2.2 -- s: the camera swing (the card stays up a little longer over the HUD)
local PAN_MAX = 2.5
local STUN_PAD = 0.3 -- s past the swing before the boss may act
local REPEAT_GAP = 20 -- s: the same boss model never re-announces itself to the same hero sooner

-- Epithets for bosses whose data carries no title (the Myth roster's Title is used otherwise).
BossIntroService.Epithets = {
	-- the raid (RaidService keys)
	achlys = "Mist of Sorrow",
	erebus = "The Primordial Dark",
	raid_achlys = "Mist of Sorrow",
	raid_erebus = "The Primordial Dark",
	-- dungeon wardens (Shared/Trials realms' Boss mob ids) and zone bosses
	golem_warden = "Keeper of the Sunken Halls",
	shuten_doji = "King of the Oni",
	cerberus = "Hound of the Underworld",
	hrimthurs = "Frost-Giant of the Drowned Glacier",
	talos = "Bronze Sentinel of Olympus",
	boss_moloch = "The Devourer of Offerings",
	boss_lucifer = "The Morning Star",
	boss_zodd = "The Immortal",
	-- Myth bosses without a roster title
	boss_atlach_nacha = "Weaver of the Lantern Road",
	-- rift guardians (RiftService may pass its own; a fallback)
	rift_guardian = "Warden of the Rift",
}

local lastShown: { [Model]: { [Player]: number } } = setmetatable({}, { __mode = "k" }) :: any

local function introData(player: Player): { [string]: boolean }?
	local endgame = EndgameData.Get(player)
	if not endgame then
		return nil
	end
	local intro = if type(endgame.Intro) == "table" then endgame.Intro else {}
	endgame.Intro = intro
	local bosses = {}
	if type(intro.Bosses) == "table" then
		for key, on in intro.Bosses do
			if type(key) == "string" and #key <= 48 and on == true then
				bosses[key] = true
			end
		end
	end
	intro.Bosses = bosses
	return bosses
end

function BossIntroService.Seen(player: Player, bossKey: string): boolean
	local bosses = introData(player)
	return bosses ~= nil and bosses[bossKey] == true
end

local function titleOf(mobId: string?): string?
	local entry = BossRoster and type(BossRoster.Bosses) == "table" and mobId and BossRoster.Bosses[mobId]
	local title = entry and entry.Title
	return if type(title) == "string" and title ~= "" then title else nil
end

-- (name, epithet) for the card: opts / table / roster title, else the part after the name's comma.
function BossIntroService.Describe(bossKey: string, displayName: string?, mobId: string?): (string, string)
	local name = if type(displayName) == "string" and displayName ~= "" then displayName else bossKey
	local epithet = BossIntroService.Epithets[bossKey] or (mobId and BossIntroService.Epithets[mobId]) or titleOf(mobId) or titleOf(bossKey)
	local head, tail = string.match(name, "^(.-),%s*(.+)$")
	if head and tail and head ~= "" then
		name = head
		epithet = epithet or tail
	end
	return name, epithet or ""
end

local function playersOf(players: any): { Player }
	local list = {}
	if typeof(players) == "Instance" and players:IsA("Player") then
		players = { players }
	end
	if type(players) ~= "table" then
		return list
	end
	for _, p in players do
		if typeof(p) == "Instance" and p:IsA("Player") and p.Parent == Players then
			table.insert(list, p)
		end
	end
	return list
end

function BossIntroService.Play(players: any, bossKey: string, displayName: string?, model: Model?, opts: { [string]: any }?): number
	local o = opts or {}
	if type(bossKey) ~= "string" or bossKey == "" then
		return 0
	end
	local mobId = if type(o.MobId) == "string" then o.MobId elseif typeof(model) == "Instance" then model:GetAttribute("MobId") else nil
	local name, epithet = BossIntroService.Describe(bossKey, displayName, if type(mobId) == "string" then mobId else nil)
	if type(o.Epithet) == "string" and o.Epithet ~= "" then
		epithet = o.Epithet
	end
	local pan = math.clamp(tonumber(o.Pan) or PAN, 0.8, PAN_MAX)
	local engaged = o.Engaged == true
	local validModel = typeof(model) == "Instance" and model:IsA("Model") and model.Parent ~= nil
	local shown = validModel and lastShown[model :: Model]
	if validModel and not shown then
		shown = {}
		lastShown[model :: Model] = shown
	end
	local now = os.clock()
	local fulls = 0
	for _, player in playersOf(players) do
		if shown and shown[player] and now - shown[player] < REPEAT_GAP then
			continue
		end
		if shown then
			shown[player] = now
		end
		local full = false
		if not engaged and validModel then
			local bosses = introData(player)
			if bosses and not bosses[bossKey] then
				bosses[bossKey] = true
				EndgameData.Dirty(player)
				full = true
			end
		end
		if full then
			fulls += 1
		end
		OnlineNet.Fire(player, "StoryBossIntro", {
			Key = bossKey,
			Name = name,
			Epithet = epithet,
			Model = if validModel then model else nil,
			Full = full,
			Color = if typeof(o.Color) == "Color3" then o.Color else nil,
			Pan = pan,
		})
	end
	-- the boss holds still while anyone's camera is on it (never once the fight is on)
	if fulls > 0 and validModel and o.Stun ~= false then
		local combat = getCombat()
		if combat and type(combat.ApplyStatus) == "function" then
			pcall(combat.ApplyStatus, nil, model, "Stunned", pan + STUN_PAD)
		end
	end
	return fulls
end

return BossIntroService
