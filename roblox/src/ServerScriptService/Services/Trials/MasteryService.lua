-- Champion Mastery on the server (roblox/TRIALS.md "Mastery"; curve and rewards in Shared/Trials/Mastery).
--
-- Data lives in ProgressService's Trials_v1 profile (Mastery = { [championId] = { Xp, Level, Day?, Tint? } }); this
-- module awards XP at run end, applies the run-start perks and gates signature Aspects:
--   BeginRun(player, championId, member)   at run start (TrialService.startRun, after the Altar bonuses): +1 reroll
--                                          (Lv4) and +30 obols (Lv6) on the run member, the MasteryTint player
--                                          attribute (Lv8), and the Chosen Start offer (Lv5; Rare+ from Lv9).
--   EndRun(player, championId, run, victory?)  at run end / when a player leaves a run: XP from the run summary,
--                                          once per player per run (a second call for the same run does nothing).
--   HasSignatureUnlocked(player, championId)  read by BoonService.MakeOffer (signature Aspects need Lv2).
-- Chosen Start is a separate offer (TrialEvent "MasteryOffer" { OfferId, ChampionId, Choices = {{Id, Rarity}} },
-- picked with TrialAction("MasteryPick", offerId, index), handled here; TrialService ignores actions it doesn't
-- know). Tints: TrialAction("MasterySetTint", championId, tintId) in the lobby.
-- At run end each player hears TrialEvent "MasteryAward" { RunId, ChampionId, Gained, Lines = {{Label, Xp}},
-- FromXp, ToXp, FromLevel, ToLevel, Unlocks = {{Level, Name, Description}} }.
-- Elite / boss kills are counted here from CombatService.Died (mob attributes Elite / Boss / RunId), so the run
-- code needs no extra bookkeeping.
-- Debug: MasteryGrant(playerName?, championId?, xp), MasterySetLevel(playerName?, championId?, level),
-- MasteryReset(playerName?, championId?), MasteryState(playerName?), MasteryOffer(playerName?) (re-sends Chosen Start).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local RemoteGuard = require(script.Parent.Parent.RemoteGuard) -- the global per-player remote budget (ONLINE.md "Launch readiness")
local Boons = require(ReplicatedStorage.Shared.Trials.Boons)
local Mastery = require(ReplicatedStorage.Shared.Trials.Mastery)
local Services = script.Parent.Parent
local ProgressService = require(script.Parent.ProgressService)

local MasteryService = {}

type Offer = { Id: number, RunId: any, ChampionId: string, Choices: { { Id: string, Rarity: string } } }

local started = false
local nextOfferId = 0
local offers: { [Player]: Offer } = {}
local awarded: { [Player]: { [string]: boolean } } = {} -- run ids already awarded, per player
local lastAction: { [Player]: number } = {}
-- elite / boss kills per run id: { Elites, Bosses, At }
local runKills: { [string]: { Elites: number, Bosses: number, At: number } } = {}
local counted: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local rng = Random.new()

local function boonService(): any?
	local module = script.Parent:FindFirstChild("BoonService")
	if not module then
		return nil
	end
	local ok, service = pcall(require, module)
	return if ok then service else nil
end

local function trialEvent(): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("TrialEvent")
	return if remote and remote:IsA("RemoteEvent") then remote else nil
end

local function fire(player: Player, kind: string, data: any)
	local remote = trialEvent()
	if remote and player.Parent then
		remote:FireClient(player, kind, data)
	end
end

local function validChampion(championId: any): boolean
	return typeof(championId) == "string" and ChampionDefinitions[championId] ~= nil
end

local function championName(championId: string): string
	local champion = ChampionDefinitions[championId]
	return if champion and champion.DisplayName then champion.DisplayName else championId
end

local function today(): number
	return os.time() // 86400
end

----------------------------------------------------------------------------------------------------
-- Queries
----------------------------------------------------------------------------------------------------

-- { Xp, Level, Into, Need, Tint? } for the player's champion (level 1 / 0 XP when unknown or not loaded).
function MasteryService.Get(player: Player, championId: string)
	local entry = if validChampion(championId) then ProgressService.GetMastery(player, championId) else nil
	local xp = if entry then entry.Xp else 0
	local level, into, need = Mastery.Progress(xp)
	return { Xp = xp, Level = level, Into = into, Need = need, Tint = entry and entry.Tint }
end

function MasteryService.Level(player: Player, championId: string): number
	local entry = if validChampion(championId) then ProgressService.GetMastery(player, championId) else nil
	return if entry then Mastery.LevelFor(entry.Xp) else 1
end

function MasteryService.HasSignatureUnlocked(player: Player, championId: string): boolean
	return Mastery.Unlocked(MasteryService.Level(player, championId), "Signature")
end

-- Extra Aspect rerolls per run from mastery.
function MasteryService.Rerolls(player: Player, championId: string): number
	return if Mastery.Unlocked(MasteryService.Level(player, championId), "Reroll") then Mastery.RerollBonus else 0
end

-- Extra starting obols per run from mastery.
function MasteryService.StartingObols(player: Player, championId: string): number
	return if Mastery.Unlocked(MasteryService.Level(player, championId), "StartingObols") then Mastery.StartingObols else 0
end

function MasteryService.HasChosenStart(player: Player, championId: string): boolean
	return Mastery.Unlocked(MasteryService.Level(player, championId), "ChosenStart")
end

-- The selected effect tint colour (nil = default or not unlocked).
function MasteryService.TintColor(player: Player, championId: string): Color3?
	local info = MasteryService.Get(player, championId)
	if not Mastery.Unlocked(info.Level, "Tint") then
		return nil
	end
	return Mastery.TintColor(info.Tint)
end

----------------------------------------------------------------------------------------------------
-- Awarding
----------------------------------------------------------------------------------------------------

-- Adds `xp` to the champion's mastery. Returns the award table (also sent as "MasteryAward" when `notify`).
local function addXp(player: Player, championId: string, xp: number, lines: { any }, extra: { [string]: any }?, notify: boolean): any?
	local entry = ProgressService.GetMastery(player, championId)
	if not entry then
		return nil
	end
	local fromXp = entry.Xp
	local toXp = math.max(fromXp + math.floor(xp), 0)
	local fromLevel = Mastery.LevelFor(fromXp)
	local toLevel = Mastery.LevelFor(toXp)
	local fields: any = { Xp = toXp }
	if extra and extra.Day then
		fields.Day = extra.Day
	end
	ProgressService.SetMastery(player, championId, fields)
	local unlocks = {}
	for _, reward in Mastery.RewardsBetween(fromLevel, toLevel) do
		table.insert(unlocks, { Level = reward.Level, Name = reward.Name, Description = reward.Description })
	end
	local award = {
		RunId = extra and extra.RunId,
		ChampionId = championId,
		Gained = toXp - fromXp,
		Lines = lines,
		FromXp = fromXp,
		ToXp = toXp,
		FromLevel = fromLevel,
		ToLevel = toLevel,
		Unlocks = unlocks,
	}
	if notify then
		fire(player, "MasteryAward", award)
	end
	return award
end

-- Awards a run's Mastery XP. summary = { RoomsCleared, EliteKills?, BossKills?, Victory?, Difficulty?, RunId? }.
-- Returns the award (nil if the champion is unknown or the profile isn't loaded).
function MasteryService.AwardRun(player: Player, championId: string, summary: any): any?
	if not validChampion(championId) or not ProgressService.IsLoaded(player) then
		return nil
	end
	local s = if type(summary) == "table" then summary else {}
	local entry = ProgressService.GetMastery(player, championId)
	local day = today()
	local rooms = tonumber(s.RoomsCleared) or 0
	local firstToday = entry ~= nil and entry.Day ~= day and rooms >= Mastery.Xp.FirstRunMinRooms
	local xp, lines = Mastery.ComputeXp(s, firstToday)
	return addXp(player, championId, xp, lines, { Day = if firstToday then day else nil, RunId = s.RunId }, true)
end

-- A run table (TrialService's) -> a mastery summary. Reads fields defensively so run-flow rewrites don't break it.
function MasteryService.SummarizeRun(run: any, victory: boolean?)
	local r = if type(run) == "table" then run else {}
	local kills = runKills[tostring(r.Id)]
	local won = if victory ~= nil then victory else r.Victory == true
	return {
		RunId = r.Id,
		RoomsCleared = tonumber(r.RoomsCleared) or 0,
		EliteKills = if kills then kills.Elites else 0,
		-- a won run always counts its boss, even if the kill wasn't seen (e.g. a fallback mob)
		BossKills = math.max(if kills then kills.Bosses else 0, if won then 1 else 0),
		Victory = won,
		-- a mob difficulty when runs get one; run.Difficulty is the AI allies' skill (harder = stronger allies), so not it
		Difficulty = r.MobDifficulty or r.TrialDifficulty,
	}
end

-- Run end hook (TrialService): awards the run once per player per run and closes any open Chosen Start offer.
function MasteryService.EndRun(player: Player?, championId: string?, run: any, victory: boolean?): any?
	if not player or typeof(championId) ~= "string" then
		return nil
	end
	local ok, result = pcall(function()
		local runKey = tostring(if type(run) == "table" then run.Id else run)
		local done = awarded[player]
		if not done then
			done = {}
			awarded[player] = done
		end
		if done[runKey] then
			return nil
		end
		done[runKey] = true
		offers[player] = nil
		player:SetAttribute("MasteryTint", nil)
		return MasteryService.AwardRun(player, championId, MasteryService.SummarizeRun(run, victory))
	end)
	if not ok then
		warn(`[MasteryService] EndRun failed for {player.Name}: {result}`)
		return nil
	end
	return result
end

----------------------------------------------------------------------------------------------------
-- Run start: rerolls, obols, tint, Chosen Start
----------------------------------------------------------------------------------------------------

local function sendOffer(player: Player, offer: Offer)
	fire(player, "MasteryOffer", { OfferId = offer.Id, ChampionId = offer.ChampionId, Choices = offer.Choices })
end

local function makeChosenStart(player: Player, championId: string, runId: any)
	local boons = boonService()
	if not boons or not boons.IsEnabled(player) then
		return
	end
	local choices = boons.MakeOffer(player, Mastery.ChosenStartChoices, false)
	if #choices == 0 then
		return
	end
	if Mastery.Unlocked(MasteryService.Level(player, championId), "BlessedStart") then
		for _, choice in choices do
			if choice.Rarity == "Common" then
				choice.Rarity = "Rare"
			end
		end
	end
	nextOfferId += 1
	local offer: Offer = { Id = nextOfferId, RunId = runId, ChampionId = championId, Choices = choices }
	offers[player] = offer
	sendOffer(player, offer)
end

-- Run start hook (TrialService.startRun, once per human member after BoonService.Enable and the Altar bonuses).
-- Adds the mastery perks to `member` (its Rerolls / Obols numbers), sets the MasteryTint player attribute and, at
-- Lv5+, sends the Chosen Start offer a moment later (once the character is in the room).
function MasteryService.BeginRun(player: Player?, championId: string?, member: any?)
	if not player or not validChampion(championId) then
		return
	end
	local champ = championId :: string
	local ok, err = pcall(function()
		if type(member) == "table" then
			if typeof(member.Rerolls) == "number" then
				member.Rerolls += MasteryService.Rerolls(player, champ)
			end
			if typeof(member.Obols) == "number" then
				member.Obols += MasteryService.StartingObols(player, champ)
			end
		end
		player:SetAttribute("MasteryTint", MasteryService.TintColor(player, champ))
		offers[player] = nil
		if MasteryService.HasChosenStart(player, champ) then
			local runId = player:GetAttribute("TrialRunId")
			task.delay(2.5, function()
				if player.Parent and player:GetAttribute("TrialRunId") == runId and runId ~= nil then
					makeChosenStart(player, champ, runId)
				end
			end)
		end
	end)
	if not ok then
		warn(`[MasteryService] BeginRun failed for {player.Name}: {err}`)
	end
end

local function onPick(player: Player, offerId: any, index: any)
	local offer = offers[player]
	if not offer or offer.Id ~= offerId or typeof(index) ~= "number" then
		return
	end
	if player:GetAttribute("TrialRunId") ~= offer.RunId then
		offers[player] = nil
		return
	end
	local choice = offer.Choices[math.floor(index)]
	if not choice then
		return
	end
	offers[player] = nil
	local boons = boonService()
	if boons and boons.IsEnabled(player) then
		boons.Grant(player, choice.Id, choice.Rarity)
		fire(player, "MasteryOfferClosed", { OfferId = offer.Id, Picked = choice.Id })
	end
end

local function onSetTint(player: Player, championId: any, tintId: any)
	if not validChampion(championId) or typeof(tintId) ~= "string" or not Mastery.Tints[tintId] then
		return
	end
	if not Mastery.Unlocked(MasteryService.Level(player, championId), "Tint") then
		return
	end
	ProgressService.SetMastery(player, championId, { Tint = tintId })
end

local function onAction(player: Player, action: any, a: any, b: any)
	if action ~= "MasteryPick" and action ~= "MasterySetTint" then
		return
	end
	local t = os.clock()
	if t - (lastAction[player] or 0) < 0.25 then
		return
	end
	lastAction[player] = t
	if action == "MasteryPick" then
		onPick(player, a, b)
	else
		onSetTint(player, a, b)
	end
end

local function onDied(model: Model, _killer: Model?)
	if counted[model] or not model:GetAttribute("IsMob") then
		return
	end
	local runId = model:GetAttribute("RunId")
	local elite = model:GetAttribute("Elite")
	local boss = model:GetAttribute("Boss") == true
	if runId == nil or model:GetAttribute("MobSummoned") or not (boss or (elite ~= nil and elite ~= false)) then
		return
	end
	counted[model] = true
	local runKey = tostring(runId)
	local entry = runKills[runKey]
	if not entry then
		entry = { Elites = 0, Bosses = 0, At = os.clock() }
		runKills[runKey] = entry
	end
	if boss then
		entry.Bosses += 1
	else
		entry.Elites += 1
	end
	entry.At = os.clock()
	-- forget runs that have been quiet for two hours
	for k, e in runKills do
		if os.clock() - e.At > 7200 then
			runKills[k] = nil
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

-- (playerName?, championId?, ...) with the player name optional: a first argument that is a champion id (and not
-- a player's name) or a number is shifted to the champion / value.
local function targetArgs(a: any, b: any, c: any): (Player?, string?, any)
	if (validChampion(a) and not Players:FindFirstChild(a)) or typeof(a) == "number" then
		a, b, c = nil, a, b
	end
	if typeof(b) == "number" then
		b, c = nil, b
	end
	local target = findPlayer(a)
	local championId = if validChampion(b) then b elseif target then target:GetAttribute("ChampionId") else nil
	return target, if validChampion(championId) then championId else nil, c
end

local function stateOf(player: Player)
	local out = {}
	for championId, entry in ProgressService.GetAllMastery(player) do
		local level, into, need = Mastery.Progress(entry.Xp)
		out[championId] = { Xp = entry.Xp, Level = level, Into = into, Need = need, Tint = entry.Tint, Day = entry.Day }
	end
	return out
end

local function registerDebug()
	local trainingModule = Services:FindFirstChild("TrainingService")
	if not trainingModule then
		return
	end
	local TrainingService = require(trainingModule) :: any
	if type(TrainingService.RegisterDebugCommand) ~= "function" then
		return
	end
	-- Adds mastery XP (shows the run-end award popup on the client too, without a run).
	TrainingService.RegisterDebugCommand("MasteryGrant", function(a: any, b: any, c: any)
		local target, championId, xp = targetArgs(a, b, c)
		if not target then
			return "no player"
		end
		if not championId then
			return "unknown champion"
		end
		local amount = math.floor(tonumber(xp) or 150)
		local award = addXp(target, championId, amount, { { Label = "Debug grant", Xp = amount } }, nil, true)
		return if award then { ChampionId = championId, Xp = award.ToXp, Level = award.ToLevel } else "not loaded"
	end)
	TrainingService.RegisterDebugCommand("MasterySetLevel", function(a: any, b: any, c: any)
		local target, championId, level = targetArgs(a, b, c)
		if not target then
			return "no player"
		end
		if not championId then
			return "unknown champion"
		end
		local xp = Mastery.Threshold(tonumber(level) or Mastery.MaxLevel)
		ProgressService.SetMastery(target, championId, { Xp = xp })
		return { ChampionId = championId, Xp = xp, Level = Mastery.LevelFor(xp) }
	end)
	TrainingService.RegisterDebugCommand("MasteryReset", function(a: any, b: any)
		if validChampion(a) and not Players:FindFirstChild(a) then
			a, b = nil, a
		end
		local target = findPlayer(a)
		if not target then
			return "no player"
		end
		ProgressService.ResetMastery(target, if validChampion(b) then b else nil)
		if awarded[target] then
			table.clear(awarded[target])
		end
		return stateOf(target)
	end)
	TrainingService.RegisterDebugCommand("MasteryState", function(a: any)
		local target = findPlayer(a)
		if not target then
			return "no player"
		end
		return stateOf(target)
	end)
	-- Re-rolls and re-sends the Chosen Start offer (in a run), whatever the level.
	TrainingService.RegisterDebugCommand("MasteryOffer", function(a: any)
		local target = findPlayer(a)
		if not target then
			return "no player"
		end
		local championId = target:GetAttribute("ChampionId")
		local runId = target:GetAttribute("TrialRunId")
		if not validChampion(championId) or runId == nil then
			return "not in a run"
		end
		makeChosenStart(target, championId, runId)
		return if offers[target] then offers[target].Choices else "no offer (no Aspects left?)"
	end)
end

----------------------------------------------------------------------------------------------------
-- Start (called from ProgressService.Start; safe to call again)
----------------------------------------------------------------------------------------------------

local function listen()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
	local remote = remotes and remotes:WaitForChild("TrialAction", 30)
	if remote and remote:IsA("RemoteEvent") then
		remote.OnServerEvent:Connect(RemoteGuard.Wrap("MasteryAction", onAction))
	else
		warn("[MasteryService] TrialAction remote not found; Chosen Start picks and tints won't work this session.")
	end
end

function MasteryService.Start()
	if started then
		return
	end
	started = true
	task.spawn(listen)
	local combatModule = Services:FindFirstChild("CombatService")
	if combatModule then
		local CombatService = require(combatModule) :: any
		if CombatService.Died and type(CombatService.Died.Connect) == "function" then
			CombatService.Died:Connect(onDied)
		end
	end
	local ok, err = pcall(registerDebug)
	if not ok then
		warn(`[MasteryService] debug commands not registered: {err}`)
	end
	Players.PlayerRemoving:Connect(function(player)
		offers[player] = nil
		awarded[player] = nil
		lastAction[player] = nil
	end)
end

-- The champion's signature Aspect ids (Boons with Champion = id); empty for champions without any yet.
function MasteryService.SignatureAspects(championId: string): { string }
	local out = {}
	for _, boon in Boons.ForChampion(championId) do
		table.insert(out, boon.Id)
	end
	return out
end

return MasteryService
