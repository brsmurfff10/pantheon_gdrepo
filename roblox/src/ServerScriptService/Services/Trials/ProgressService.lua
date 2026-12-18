-- Trials meta progress: Ichor and Altar ranks (Shared/Trials/Altar), kept in the "Trials_v1" DataStore.
--
-- Persistence follows RatingService: off in Studio unless Config.Trials.PersistInStudio (Studio sessions never touch
-- real player data), and a profile that failed to load is never saved that session, so an outage can't overwrite
-- real progress with defaults. Profiles save when bought into, when the player leaves and at shutdown.
-- Clients hear TrialEvent "Progress" { Ichor, Altar = {[upgradeId] = rank} } on load and on every change.
-- TrialService routes the BuyAltar and GetProgress actions here and awards Ichor at run end (AddIchor).
-- Tutorial: TutorialDone (the first-run how-to-play, Controllers/Trials/TutorialController) is saved here too and
-- mirrored to the player attribute TrialsTutorialDone so the client can read it without asking. The client marks it
-- with TrialAction("TutorialDone"); this module listens for that one action itself (TrialService ignores actions
-- it doesn't know), so the run code needs no change. Studio only: TrialAction("ResetTutorial") clears it again.
-- Mastery: per-champion Mastery XP (Shared/Trials/Mastery; awarded and applied by MasteryService) is saved here as
-- Mastery = { [championId] = { Xp, Level, Day?, Tint? } } (Xp is the running total, Level is derived from it on
-- load; profiles from before mastery load with an empty table). It is mirrored to player attributes
-- MasteryXp_<championId> / MasteryTint_<championId> and is part of the "Progress" event (Mastery field).
-- ProgressService.Start also starts MasteryService (idempotent), so no extra Main.server wiring is needed.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local DataStores = require(script.Parent.Parent.DataStores)
local RemoteGuard = require(script.Parent.Parent.RemoteGuard) -- the global per-player remote budget (ONLINE.md "Launch readiness")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Altar = require(ReplicatedStorage.Shared.Trials.Altar)
local Mastery = require(ReplicatedStorage.Shared.Trials.Mastery)
local Realms = require(ReplicatedStorage.Shared.Trials.Realms)

local settings = Config.Trials

local ProgressService = {}

type MasteryEntry = { Xp: number, Level: number, Day: number?, Tint: string? }
type Profile = {
	Ichor: number,
	Altar: { [string]: number },
	Runs: number,
	Victories: number,
	TutorialDone: boolean,
	Mastery: { [string]: MasteryEntry },
	Clears: { [string]: number }, -- realm id -> times its boss was beaten (Realms.IsUnlocked)
}

local persistenceEnabled = not RunService:IsStudio() or settings.PersistInStudio
local store: DataStore? = nil
local profiles: { [Player]: Profile } = {}
local canSave: { [Player]: boolean } = {}
local dirty: { [Player]: boolean } = {}
local TUTORIAL_ATTRIBUTE = "TrialsTutorialDone"
-- Players who had finished this many runs before the tutorial existed are treated as having done it.
local TUTORIAL_VETERAN_RUNS = 3
local lastTutorialAction: { [Player]: number } = {}

local function key(userId: number): string
	return "u_" .. userId
end

local function trialEvent(): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("TrialEvent")
	return if remote and remote:IsA("RemoteEvent") then remote else nil
end

local function blank(): Profile
	local ranks = {}
	for _, id in Altar.Order do
		ranks[id] = 0
	end
	return { Ichor = 0, Altar = ranks, Runs = 0, Victories = 0, TutorialDone = false, Mastery = {}, Clears = {} }
end

-- A saved mastery table -> clean entries (unknown shapes dropped; Level re-derived from Xp).
local function loadMastery(saved: any): { [string]: MasteryEntry }
	local out = {}
	if type(saved) ~= "table" then
		return out
	end
	for championId, entry in saved do
		if typeof(championId) == "string" and #championId <= 40 and type(entry) == "table" then
			local xp = math.max(math.floor(tonumber(entry.Xp) or 0), 0)
			out[championId] = {
				Xp = xp,
				Level = Mastery.LevelFor(xp),
				Day = if typeof(entry.Day) == "number" then math.floor(entry.Day) else nil,
				Tint = if typeof(entry.Tint) == "string" and Mastery.Tints[entry.Tint] then entry.Tint else nil,
			}
		end
	end
	return out
end

local function copyMastery(mastery: { [string]: MasteryEntry }): { [string]: MasteryEntry }
	local out = {}
	for championId, entry in mastery do
		out[championId] = { Xp = entry.Xp, Level = entry.Level, Day = entry.Day, Tint = entry.Tint }
	end
	return out
end

local function mirrorMastery(player: Player, championId: string, entry: MasteryEntry?)
	if not player.Parent then
		return
	end
	player:SetAttribute(Mastery.XpAttribute(championId), if entry then entry.Xp else nil)
	player:SetAttribute(Mastery.TintAttribute(championId), if entry then entry.Tint else nil)
end

local function publicView(profile: Profile)
	return {
		Ichor = profile.Ichor,
		Altar = table.clone(profile.Altar),
		Runs = profile.Runs,
		Victories = profile.Victories,
		TutorialDone = profile.TutorialDone,
		Mastery = copyMastery(profile.Mastery),
		Clears = table.clone(profile.Clears),
	}
end

function ProgressService.Publish(player: Player)
	local profile = profiles[player]
	local remote = trialEvent()
	if profile and remote and player.Parent then
		remote:FireClient(player, "Progress", publicView(profile))
	end
end

local function load(player: Player)
	local profile = blank()
	local loaded = store == nil -- nothing to load from: session-only, nothing to protect either
	if store then
		local ok, result = pcall(store.GetAsync, store, key(player.UserId))
		if ok then
			loaded = true
			if type(result) == "table" then
				profile.Ichor = math.max(math.floor(tonumber(result.Ichor) or 0), 0)
				profile.Runs = math.max(math.floor(tonumber(result.Runs) or 0), 0)
				profile.Victories = math.max(math.floor(tonumber(result.Victories) or 0), 0)
				profile.TutorialDone = result.TutorialDone == true or profile.Runs >= TUTORIAL_VETERAN_RUNS
				profile.Mastery = loadMastery(result.Mastery) -- older profiles: no Mastery field -> {}
				if type(result.Clears) == "table" then -- older profiles: none
					for realmId, count in result.Clears do
						if type(realmId) == "string" and tonumber(count) then
							profile.Clears[realmId] = math.max(math.floor(tonumber(count) :: number), 0)
						end
					end
				end
				-- profiles from before realm clears were recorded: a won run was a Necropolis clear
				if profile.Victories > 0 and profile.Clears.Necropolis == nil then
					profile.Clears.Necropolis = profile.Victories
				end
				if type(result.Altar) == "table" then
					for _, id in Altar.Order do
						profile.Altar[id] = math.clamp(math.floor(tonumber(result.Altar[id]) or 0), 0, Altar.MaxRank)
					end
				end
			end
		else
			warn(`[ProgressService] Could not load {player.Name}'s Trials progress ({result}); it will not be saved this session.`)
		end
	end
	if not player.Parent then
		return
	end
	profiles[player] = profile
	canSave[player] = loaded and store ~= nil
	player:SetAttribute(TUTORIAL_ATTRIBUTE, profile.TutorialDone)
	for championId, entry in profile.Mastery do
		mirrorMastery(player, championId, entry)
	end
	ProgressService.Publish(player)
end

local function save(player: Player)
	local profile = profiles[player]
	if not (store and profile and canSave[player]) then
		return
	end
	dirty[player] = nil
	local ok, err = pcall(store.SetAsync, store, key(player.UserId), {
		Ichor = profile.Ichor,
		Altar = profile.Altar,
		Runs = profile.Runs,
		Victories = profile.Victories,
		TutorialDone = profile.TutorialDone,
		Mastery = copyMastery(profile.Mastery),
		Clears = profile.Clears,
	})
	if not ok then
		warn(`[ProgressService] Failed to save {player.Name}'s Trials progress: {err}`)
	end
end

local function saveSoon(player: Player)
	if dirty[player] then
		return
	end
	dirty[player] = true
	task.delay(5, function()
		if dirty[player] and player.Parent then
			save(player)
		end
	end)
end

function ProgressService.GetProgress(player: Player)
	local profile = profiles[player]
	return if profile then publicView(profile) else nil
end

function ProgressService.GetRank(player: Player, upgradeId: string): number
	local profile = profiles[player]
	return if profile then profile.Altar[upgradeId] or 0 else 0
end

function ProgressService.GetIchor(player: Player): number
	local profile = profiles[player]
	return if profile then profile.Ichor else 0
end

-- Adds Ichor (run rewards). `victory` counts a won run.
function ProgressService.AddIchor(player: Player, amount: number, finishedRun: boolean?, victory: boolean?)
	local profile = profiles[player]
	if not profile then
		return
	end
	profile.Ichor += math.max(math.floor(amount), 0)
	if finishedRun then
		profile.Runs += 1
	end
	if victory then
		profile.Victories += 1
	end
	ProgressService.Publish(player)
	saveSoon(player)
end

-- Records a cleared realm (its boss beaten): the next realm in Realms.Order unlocks.
function ProgressService.RecordClear(player: Player, realmId: string)
	local profile = profiles[player]
	if not profile or type(realmId) ~= "string" then
		return
	end
	profile.Clears[realmId] = (profile.Clears[realmId] or 0) + 1
	ProgressService.Publish(player)
	saveSoon(player)
end

-- The player's realm clears ({ [realmId] = count }; empty before their profile loads).
function ProgressService.GetClears(player: Player): { [string]: number }
	local profile = profiles[player]
	return if profile then profile.Clears else {}
end

-- Debug: marks every realm cleared once, so all of them are open.
function ProgressService.UnlockAllRealms(player: Player)
	local profile = profiles[player]
	if not profile then
		return
	end
	for id in Realms.Realms do
		profile.Clears[id] = math.max(profile.Clears[id] or 0, 1)
	end
	ProgressService.Publish(player)
	saveSoon(player)
end

-- Buys the next rank of an Altar upgrade. Returns (ok, reason?).
function ProgressService.BuyAltar(player: Player, upgradeId: any): (boolean, string?)
	local profile = profiles[player]
	if typeof(upgradeId) ~= "string" or not Altar.Upgrades[upgradeId] then
		return false, "Unknown"
	end
	if not profile then
		return false, "NotLoaded"
	end
	local rank = profile.Altar[upgradeId] or 0
	local cost = Altar.NextCost(upgradeId, rank)
	if not cost then
		return false, "Maxed"
	end
	if profile.Ichor < cost then
		return false, "Ichor"
	end
	profile.Ichor -= cost
	profile.Altar[upgradeId] = rank + 1
	ProgressService.Publish(player)
	saveSoon(player)
	return true
end

function ProgressService.IsTutorialDone(player: Player): boolean
	local profile = profiles[player]
	return profile ~= nil and profile.TutorialDone
end

-- Records that the player finished (or skipped) the Trials how-to-play; `done` = false clears it (Studio testing).
function ProgressService.SetTutorialDone(player: Player, done: boolean)
	local profile = profiles[player]
	if not profile or profile.TutorialDone == done then
		return
	end
	profile.TutorialDone = done
	player:SetAttribute(TUTORIAL_ATTRIBUTE, done)
	ProgressService.Publish(player)
	saveSoon(player)
end

-- The tutorial's own TrialAction kinds. TrialService handles (and rate-limits) every other kind on the same remote.
local function onTutorialAction(player: Player, action: any)
	if action ~= "TutorialDone" and action ~= "ResetTutorial" then
		return
	end
	local t = os.clock()
	if t - (lastTutorialAction[player] or 0) < 0.5 then
		return
	end
	lastTutorialAction[player] = t
	if action == "TutorialDone" then
		ProgressService.SetTutorialDone(player, true)
	elseif RunService:IsStudio() then
		ProgressService.SetTutorialDone(player, false)
	end
end

local function listenForTutorialActions()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
	local remote = remotes and remotes:WaitForChild("TrialAction", 30)
	if remote and remote:IsA("RemoteEvent") then
		remote.OnServerEvent:Connect(RemoteGuard.Wrap("TrialAction", onTutorialAction))
	else
		warn("[ProgressService] TrialAction remote not found; the tutorial-done flag won't be saved this session.")
	end
end

-- Mastery (MasteryService is the only writer) ------------------------------------------------------------

function ProgressService.IsLoaded(player: Player): boolean
	return profiles[player] ~= nil
end

-- A copy of the champion's mastery entry ({ Xp = 0, Level = 1 } when never played; nil if not loaded).
function ProgressService.GetMastery(player: Player, championId: string): MasteryEntry?
	local profile = profiles[player]
	if not profile then
		return nil
	end
	local entry = profile.Mastery[championId]
	return if entry then { Xp = entry.Xp, Level = entry.Level, Day = entry.Day, Tint = entry.Tint } else { Xp = 0, Level = 1 }
end

-- Copies of every champion's entry.
function ProgressService.GetAllMastery(player: Player): { [string]: MasteryEntry }
	local profile = profiles[player]
	return if profile then copyMastery(profile.Mastery) else {}
end

-- Writes a champion's entry (fields Xp / Day / Tint; Level is derived). False if the profile isn't loaded.
function ProgressService.SetMastery(player: Player, championId: string, fields: { Xp: number?, Day: number?, Tint: string? }): boolean
	local profile = profiles[player]
	if not profile or typeof(championId) ~= "string" or championId == "" then
		return false
	end
	local entry = profile.Mastery[championId] or { Xp = 0, Level = 1 }
	if fields.Xp ~= nil then
		entry.Xp = math.max(math.floor(tonumber(fields.Xp) or 0), 0)
	end
	if fields.Day ~= nil then
		entry.Day = math.floor(tonumber(fields.Day) or 0)
	end
	if fields.Tint ~= nil then
		entry.Tint = if fields.Tint ~= "Default" and Mastery.Tints[fields.Tint] then fields.Tint else nil
	end
	entry.Level = Mastery.LevelFor(entry.Xp)
	profile.Mastery[championId] = entry
	mirrorMastery(player, championId, entry)
	ProgressService.Publish(player)
	saveSoon(player)
	return true
end

-- Clears one champion's mastery, or every champion's when `championId` is nil (debug).
function ProgressService.ResetMastery(player: Player, championId: string?)
	local profile = profiles[player]
	if not profile then
		return
	end
	local ids = {}
	if championId then
		table.insert(ids, championId)
	else
		for id in profile.Mastery do
			table.insert(ids, id)
		end
	end
	for _, id in ids do
		profile.Mastery[id] = nil
		mirrorMastery(player, id, nil)
	end
	ProgressService.Publish(player)
	saveSoon(player)
end

-- Debug: sets a player's Ichor.
function ProgressService.SetIchor(player: Player, amount: number)
	local profile = profiles[player]
	if profile then
		profile.Ichor = math.max(math.floor(amount), 0)
		ProgressService.Publish(player)
	end
end

function ProgressService.Start()
	if persistenceEnabled then
		store = DataStores.ForceGet(settings.StoreName) -- "_Studio" in Studio
	else
		print("[ProgressService] Studio session: Trials progress is session-only (Config.Trials.PersistInStudio = false).")
	end
	task.spawn(listenForTutorialActions)
	Players.PlayerAdded:Connect(load)
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end
	-- Champion mastery rides on these profiles; its service starts here (MasteryService.Start is idempotent, so
	-- also listing it in Main.server's START_ORDER is harmless).
	local okMastery, masteryErr = pcall(function()
		local masteryModule = script.Parent:FindFirstChild("MasteryService")
		if masteryModule then
			(require(masteryModule) :: any).Start()
		end
	end)
	if not okMastery then
		warn(`[ProgressService] MasteryService failed to start: {masteryErr}`)
	end
	Players.PlayerRemoving:Connect(function(player)
		-- deferred so TrialService's leave handler can still award the run's Ichor first
		task.defer(function()
			save(player)
			profiles[player] = nil
			canSave[player] = nil
			dirty[player] = nil
			lastTutorialAction[player] = nil
		end)
	end)
	game:BindToClose(function()
		local pending = 0
		for player in profiles do
			pending += 1
			task.spawn(function()
				save(player)
				pending -= 1
			end)
		end
		local deadline = os.clock() + 20
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return ProgressService
