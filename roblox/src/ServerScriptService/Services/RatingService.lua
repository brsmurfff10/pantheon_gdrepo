-- Ranked profiles (rating, wins, losses) per arena mode, Elo updates after matches, the global leaderboard, and arena
-- seasons (ONLINE.md "Wave 9", Stream C).
--
-- Modes: every Config.Match.QueueModes entry ("2v2", "3v3") has its own rating, wins and losses. The 2v2 record keeps
-- the old top-level fields (Rating / Wins / Losses), so profiles written before modes existed load as 2v2 and older
-- readers still see a 2v2 rating; other modes live in Modes[mode].
--
-- Persistence: profiles in a DataStore (Config.Ranked.ProfileStore, key u_<userId>), ratings mirrored to
-- OrderedDataStores for the leaderboards (RatingService.BoardStore): "ArenaRating_v1" (2v2, the original board),
-- "ArenaRating_v1_<mode>" (other modes) and "ArenaRating_v1_<mode>_<seasonId>" (the season's board). In Studio
-- persistence is off unless Config.Ranked.PersistInStudio, so test matches never touch real player data. If a profile
-- fails to load, that profile is never saved this session, so a DataStore outage cannot overwrite real ratings.
--
-- Seasons (Shared/Online/Seasons): profile.Season is the season the ratings belong to. When a profile is loaded (or a
-- server notices the season changed) in a new season, the old season's best tier (Peak rating of a mode with
-- Config.Match.SeasonMinGames games) becomes Pending[oldSeason] = tierId, and every rating is pulled
-- Config.Match.SeasonSoftReset of the way back to the starting rating. Pending rewards (Seasons.ArenaRewardsFor: gold,
-- cosmetics, a title) are granted once the player has an Online hero loaded; Claimed[season] = tierId marks them paid
-- (grants are idempotent anyway: CosmeticService.Grant skips owned items, titles are a set).
--
-- MatchEvent "Profile" { Rating, Wins, Losses, Tier (2v2, as before), Modes = { [mode] = { Rating, Wins, Losses, Tier,
--   Peak, Games } }, Season }; "Leaderboard" (the 2v2 top list, as before).
-- API: GetRating(player, mode?), AverageRating(players, mode?), ApplyMatchResult(teams, winner, mode?),
--   ApplyLeaverPenalty(player, opponentRating, mode?), GetLeaderboard(), Summary(player) -> table?,
--   BoardStore(mode, seasonId?) -> string, Persisted() -> boolean, Start().
-- Debug: SetRating(playerName, rating, mode?), ArenaSeasonRoll(playerName?) (runs the season check now).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local DataStores = require(script.Parent.DataStores)
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Ranks = require(ReplicatedStorage.Shared.Ranks)
local TrainingService = require(script.Parent.TrainingService)

local Seasons: any = nil
do
	local online = ReplicatedStorage.Shared:FindFirstChild("Online")
	local module = online and online:FindFirstChild("Seasons")
	if module then
		local ok, result = pcall(require, module)
		Seasons = if ok then result else nil
	end
end

local MatchEvent = ReplicatedStorage.Remotes.MatchEvent
local settings = Config.Ranked
local matchSettings = Config.Match :: any
local DEFAULT_MODE = matchSettings.Mode
local QUEUE_MODES: { string } = matchSettings.QueueModes or { DEFAULT_MODE }
local SOFT_RESET = matchSettings.SeasonSoftReset or 0.5
local MIN_GAMES = matchSettings.SeasonMinGames or 5

export type Record = { Rating: number, Wins: number, Losses: number }
export type Profile = {
	Name: string,
	Ratings: { [string]: Record },
	Peak: { [string]: number },
	Games: { [string]: number },
	Season: string?,
	Pending: { [string]: string },
	Claimed: { [string]: string },
}
export type RatingChange = { Old: number, New: number, Delta: number, OldTier: string, NewTier: string }

local RatingService = {}

local persistenceEnabled = not RunService:IsStudio() or settings.PersistInStudio
local profileStore: DataStore? = nil
local orderedStores: { [string]: OrderedDataStore } = {}
local profiles: { [Player]: Profile } = {}
local canSave: { [Player]: boolean } = {}
local nameCache: { [number]: string } = {}
local leaderboard = {}

local function profileKey(userId: number): string
	return "u_" .. userId
end

local function validMode(mode: any): string
	if type(mode) == "string" and matchSettings.Modes[mode] then
		return mode
	end
	return DEFAULT_MODE
end

-- The OrderedDataStore name a mode's board lives in (the season's own board when seasonId is given).
function RatingService.BoardStore(mode: string, seasonId: string?): string
	local base = if mode == "2v2" then settings.RatingStore else `{settings.RatingStore}_{mode}`
	if seasonId then
		return if mode == "2v2" then `{settings.RatingStore}_2v2_{seasonId}` else `{base}_{seasonId}`
	end
	return base
end

function RatingService.Persisted(): boolean
	return persistenceEnabled == true
end

local function orderedStore(name: string): OrderedDataStore?
	if not persistenceEnabled then
		return nil
	end
	local store = orderedStores[name]
	if store then
		return store
	end
	local ok, result = pcall(DataStores.ForceGetOrdered, name)
	if ok and result then
		orderedStores[name] = result
		return result
	end
	warn(`[RatingService] OrderedDataStore {name} unavailable: {result}`)
	return nil
end

local function record(profile: Profile, mode: string): Record
	local r = profile.Ratings[mode]
	if not r then
		r = { Rating = settings.StartingRating, Wins = 0, Losses = 0 }
		profile.Ratings[mode] = r
	end
	return r
end

local function currentSeason(): any?
	if not Seasons then
		return nil
	end
	local ok, season = pcall(Seasons.Current)
	return if ok then season else nil
end

local function publicProfile(profile: Profile)
	local main = record(profile, DEFAULT_MODE)
	local modes = {}
	for _, mode in QUEUE_MODES do
		local r = record(profile, mode)
		modes[mode] = {
			Rating = math.floor(r.Rating),
			Wins = r.Wins,
			Losses = r.Losses,
			Tier = Ranks.ForRating(r.Rating).Id,
			Peak = math.floor(profile.Peak[mode] or r.Rating),
			Games = profile.Games[mode] or 0,
		}
	end
	return {
		Rating = main.Rating,
		Wins = main.Wins,
		Losses = main.Losses,
		Tier = Ranks.ForRating(main.Rating).Id,
		Modes = modes,
		Season = profile.Season,
	}
end

-- A player's arena state for the Online UI (DuelService "ColiseumInfo", LeaderboardService).
function RatingService.Summary(player: Player): any?
	local profile = profiles[player]
	if not profile then
		return nil
	end
	local view = publicProfile(profile)
	local claimed = {}
	for season, tier in profile.Claimed do
		table.insert(claimed, { Season = season, Tier = tier })
	end
	view.Claimed = claimed
	return view
end

local function updateLeaderstats(player: Player, profile: Profile)
	local stats = player:FindFirstChild("leaderstats")
	if not stats then
		stats = Instance.new("Folder")
		stats.Name = "leaderstats"
		local rank = Instance.new("StringValue")
		rank.Name = "Rank"
		rank.Parent = stats
		local rating = Instance.new("IntValue")
		rating.Name = "Rating"
		rating.Parent = stats
		stats.Parent = player
	end
	local main = record(profile, DEFAULT_MODE)
	local rankValue = stats:FindFirstChild("Rank") :: StringValue
	local ratingValue = stats:FindFirstChild("Rating") :: IntValue
	rankValue.Value = Ranks.ForRating(main.Rating).Name
	ratingValue.Value = math.floor(main.Rating)
	player:SetAttribute("Rating", math.floor(main.Rating))
	for _, mode in QUEUE_MODES do
		player:SetAttribute("Rating_" .. mode, math.floor(record(profile, mode).Rating))
	end
end

local function publish(player: Player)
	local profile = profiles[player]
	if profile then
		updateLeaderstats(player, profile)
		MatchEvent:FireClient(player, "Profile", publicProfile(profile))
	end
end

local function num(v: any, default: number): number
	local n = tonumber(v)
	return if n and n == n and n > -1e9 and n < 1e9 then n else default
end

local function readRecord(raw: any): Record
	local r = { Rating = settings.StartingRating, Wins = 0, Losses = 0 }
	if type(raw) == "table" then
		r.Rating = math.max(num(raw.Rating, r.Rating), 0)
		r.Wins = math.max(math.floor(num(raw.Wins, 0)), 0)
		r.Losses = math.max(math.floor(num(raw.Losses, 0)), 0)
	end
	return r
end

local function stringMap(raw: any): { [string]: string }
	local out = {}
	if type(raw) == "table" then
		for k, v in raw do
			if type(k) == "string" and type(v) == "string" then
				out[k] = v
			end
		end
	end
	return out
end

local function numberMap(raw: any): { [string]: number }
	local out = {}
	if type(raw) == "table" then
		for k, v in raw do
			if type(k) == "string" and type(v) == "number" and v == v then
				out[k] = v
			end
		end
	end
	return out
end

local function blankProfile(name: string): Profile
	return { Name = name, Ratings = {}, Peak = {}, Games = {}, Season = nil, Pending = {}, Claimed = {} }
end

local function decode(raw: any, name: string): Profile
	local profile = blankProfile(name)
	if type(raw) ~= "table" then
		return profile
	end
	profile.Ratings[DEFAULT_MODE] = readRecord(raw) -- the legacy top-level fields
	if type(raw.Modes) == "table" then
		for mode, r in raw.Modes do
			if type(mode) == "string" and mode ~= DEFAULT_MODE and matchSettings.Modes[mode] then
				profile.Ratings[mode] = readRecord(r)
			end
		end
	end
	profile.Peak = numberMap(raw.Peak)
	profile.Games = numberMap(raw.Games)
	profile.Season = if type(raw.Season) == "string" then raw.Season else nil
	profile.Pending = stringMap(raw.Pending)
	profile.Claimed = stringMap(raw.Claimed)
	return profile
end

local function encode(profile: Profile): any
	local main = record(profile, DEFAULT_MODE)
	local modes = {}
	for mode, r in profile.Ratings do
		if mode ~= DEFAULT_MODE then
			modes[mode] = { Rating = r.Rating, Wins = r.Wins, Losses = r.Losses }
		end
	end
	return {
		Rating = main.Rating,
		Wins = main.Wins,
		Losses = main.Losses,
		Name = profile.Name,
		Modes = modes,
		Peak = profile.Peak,
		Games = profile.Games,
		Season = profile.Season,
		Pending = profile.Pending,
		Claimed = profile.Claimed,
	}
end

-- Season rollover (see the header). True when the profile changed.
local function rollSeason(profile: Profile): boolean
	local season = currentSeason()
	if not season then
		return false -- between seasons: ratings and peaks carry on
	end
	if profile.Season == nil then
		profile.Season = season.Id -- a profile from before arena seasons: it joins the running season
		return true
	end
	if profile.Season == season.Id then
		return false
	end
	local ended = profile.Season :: string
	local best: any = nil
	for mode, r in profile.Ratings do
		if (profile.Games[mode] or 0) >= MIN_GAMES then
			local tier = Ranks.ForRating(math.max(profile.Peak[mode] or r.Rating, r.Rating))
			if not best or tier.MinRating > best.MinRating then
				best = tier
			end
		end
	end
	if best and not profile.Claimed[ended] then
		profile.Pending[ended] = best.Id
	end
	local start = settings.StartingRating
	for _, r in profile.Ratings do
		r.Rating = math.floor(start + (r.Rating - start) * (1 - SOFT_RESET) + 0.5)
	end
	profile.Peak = {}
	profile.Games = {}
	profile.Season = season.Id
	return true
end

local saveProfile: (player: Player, profile: Profile) -> ()

local function loadProfile(player: Player)
	local profile: Profile = blankProfile(player.Name)
	local loaded = false
	if profileStore then
		local ok, result = pcall(profileStore.GetAsync, profileStore, profileKey(player.UserId))
		if ok then
			loaded = true
			profile = decode(result, player.Name)
		else
			warn(`[RatingService] Could not load {player.Name}'s profile ({result}); their rating will not be saved this session.`)
		end
	end
	if not player.Parent then
		return
	end
	for _, mode in QUEUE_MODES do
		record(profile, mode)
	end
	profiles[player] = profile
	canSave[player] = loaded
	nameCache[player.UserId] = player.Name
	if rollSeason(profile) then
		task.spawn(saveProfile, player, profile)
	end
	publish(player)
end

local function writeOrdered(storeName: string, userId: number, value: number)
	local store = orderedStore(storeName)
	if not store then
		return
	end
	local ok, err = pcall(store.SetAsync, store, tostring(userId), math.max(math.floor(value), 0))
	if not ok then
		warn(`[RatingService] Failed to write {storeName} for {userId}: {err}`)
	end
end

-- dirtyModes: the modes whose board values changed (nil: none; profile only)
local function saveWith(player: Player, profile: Profile, dirtyModes: { string }?)
	if not (profileStore and canSave[player]) then
		return
	end
	local ok, err = pcall(profileStore.SetAsync, profileStore, profileKey(player.UserId), encode(profile), { player.UserId })
	if not ok then
		warn(`[RatingService] Failed to save {player.Name}'s profile: {err}`)
	end
	if dirtyModes then
		local season = currentSeason()
		for _, mode in dirtyModes do
			local rating = record(profile, mode).Rating
			writeOrdered(RatingService.BoardStore(mode, nil), player.UserId, rating)
			if season and profile.Season == season.Id then
				writeOrdered(RatingService.BoardStore(mode, season.Id), player.UserId, rating)
			end
		end
	end
end

saveProfile = function(player: Player, profile: Profile)
	saveWith(player, profile, nil)
end

local function resolveName(userId: number): string
	local cached = nameCache[userId]
	if cached then
		return cached
	end
	local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
	if ok then
		nameCache[userId] = name
		return name
	end
	warn(`[RatingService] Could not resolve name for user {userId}: {name}`)
	return "Player " .. userId
end

-- The original lobby leaderboard: the 2v2 board (MatchEvent "Leaderboard").
local function rebuildLeaderboard()
	local byUser: { [number]: any } = {}
	local ratingStore = orderedStore(RatingService.BoardStore(DEFAULT_MODE, nil))
	if ratingStore then
		local ok, pages = pcall(ratingStore.GetSortedAsync, ratingStore, false, settings.LeaderboardSize)
		if ok then
			for _, item in pages:GetCurrentPage() do
				local userId = tonumber(item.key)
				if userId then
					byUser[userId] = { UserId = userId, Name = resolveName(userId), Rating = item.value }
				end
			end
		else
			warn(`[RatingService] Leaderboard fetch failed: {pages}`)
		end
	end
	-- Players in this server always appear with their live values (and are the whole board when
	-- persistence is off).
	for player, profile in profiles do
		local main = record(profile, DEFAULT_MODE)
		byUser[player.UserId] = {
			UserId = player.UserId,
			Name = player.Name,
			Rating = math.floor(main.Rating),
			Wins = main.Wins,
			Losses = main.Losses,
		}
	end

	local entries = {}
	for _, entry in byUser do
		table.insert(entries, entry)
	end
	table.sort(entries, function(a, b)
		return a.Rating > b.Rating
	end)
	leaderboard = {}
	for position = 1, math.min(#entries, settings.LeaderboardSize) do
		local entry = entries[position]
		entry.Position = position
		entry.Tier = Ranks.ForRating(entry.Rating).Id
		table.insert(leaderboard, entry)
	end
	MatchEvent:FireAllClients("Leaderboard", leaderboard)
end

local function averageRating(players: { Player }, mode: string): number
	local total, count = 0, 0
	for _, player in players do
		local profile = profiles[player]
		if profile then
			total += record(profile, mode).Rating
			count += 1
		end
	end
	return if count > 0 then total / count else settings.StartingRating
end

local function applyResult(player: Player, opponentRating: number, won: boolean, mode: string): RatingChange?
	local profile = profiles[player]
	if not profile then
		return nil
	end
	rollSeason(profile)
	local r = record(profile, mode)
	local old = r.Rating
	local expected = 1 / (1 + 10 ^ ((opponentRating - old) / 400))
	local delta = math.round(settings.KFactor * ((if won then 1 else 0) - expected))
	r.Rating = math.max(old + delta, 0)
	if won then
		r.Wins += 1
	else
		r.Losses += 1
	end
	profile.Games[mode] = (profile.Games[mode] or 0) + 1
	profile.Peak[mode] = math.max(profile.Peak[mode] or 0, r.Rating)
	publish(player)
	task.spawn(saveWith, player, profile, { mode })
	return {
		Old = old,
		New = r.Rating,
		Delta = r.Rating - old,
		OldTier = Ranks.ForRating(old).Id,
		NewTier = Ranks.ForRating(r.Rating).Id,
	}
end

function RatingService.GetRating(player: Player, mode: string?): number
	local profile = profiles[player]
	return if profile then record(profile, validMode(mode)).Rating else settings.StartingRating
end

function RatingService.AverageRating(players: { Player }, mode: string?): number
	return averageRating(players, validMode(mode))
end

-- teams: { A = { Player }, B = { Player } } (connected humans only). Each player's change is
-- computed against the opposing team's average. Returns changes keyed by tostring(UserId).
function RatingService.ApplyMatchResult(teams: { [string]: { Player } }, winnerTeamId: string, mode: string?): { [string]: RatingChange }
	local m = validMode(mode)
	local averages = { A = averageRating(teams.A, m), B = averageRating(teams.B, m) }
	local changes = {}
	for teamId, players in teams do
		local opponent = if teamId == "A" then averages.B else averages.A
		for _, player in players do
			changes[tostring(player.UserId)] = applyResult(player, opponent, teamId == winnerTeamId, m)
		end
	end
	if m == DEFAULT_MODE then
		task.spawn(rebuildLeaderboard)
	end
	return changes
end

-- A player who leaves a match in progress takes a loss against the opposing team's average.
function RatingService.ApplyLeaverPenalty(player: Player, opponentRating: number, mode: string?)
	applyResult(player, opponentRating, false, validMode(mode))
end

function RatingService.GetLeaderboard()
	return leaderboard
end

----------------------------------------------------------------------------------------------------
-- Season rewards (granted into the Online profile once a hero is loaded)
----------------------------------------------------------------------------------------------------

local onlineFolder = script.Parent:FindFirstChild("Online")
local function onlineModule(name: string): any?
	local module = onlineFolder and onlineFolder:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function grantPending(player: Player)
	local profile = profiles[player]
	if not profile or next(profile.Pending) == nil or not Seasons then
		return
	end
	local endgame = onlineModule("EndgameData")
	local titles = endgame and endgame.Titles and endgame.Titles(player)
	if not titles then
		return -- no Online hero loaded yet: try again later
	end
	local cosmetics = onlineModule("CosmeticService")
	local inventory = onlineModule("InventoryService")
	local net = onlineModule("OnlineNet")
	local granted = false
	for seasonId, tierId in table.clone(profile.Pending) do
		if not profile.Claimed[seasonId] then
			local lines = {}
			for _, row in Seasons.ArenaRewardsFor(tierId) do
				if row.Gold and inventory and type(inventory.AddGold) == "function" then
					pcall(inventory.AddGold, player, row.Gold)
				end
				if row.Cosmetic and cosmetics and type(cosmetics.Grant) == "function" then
					pcall(cosmetics.Grant, player, row.Cosmetic, "ArenaSeason")
				end
			end
			local title = Seasons.ArenaTitle(tierId, seasonId)
			if title then
				titles[title] = true
				table.insert(lines, `the title "{title}"`)
			end
			profile.Claimed[seasonId] = tierId
			granted = true
			if net and type(net.Toast) == "function" then
				local tier = Ranks.Get(tierId)
				pcall(net.Toast, player, `⚔ Arena season {seasonId} ended at {if tier then tier.Name else tierId}: your rewards are in{if #lines > 0 then " (" .. table.concat(lines, ", ") .. ")" else ""}.`, "Level")
			end
		end
		profile.Pending[seasonId] = nil
	end
	if granted then
		if endgame and type(endgame.Dirty) == "function" then
			pcall(endgame.Dirty, player, true)
		end
		task.spawn(saveProfile, player, profile)
		publish(player)
	end
end

function RatingService.Start()
	if persistenceEnabled then
		profileStore = DataStores.ForceGet(settings.ProfileStore) -- "_Studio" names in Studio
	else
		print("[RatingService] Studio session: ratings are session-only (Config.Ranked.PersistInStudio = false).")
	end

	Players.PlayerAdded:Connect(function(player)
		loadProfile(player)
		MatchEvent:FireClient(player, "Leaderboard", leaderboard)
		task.spawn(rebuildLeaderboard)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(loadProfile, player)
	end

	Players.PlayerRemoving:Connect(function(player)
		-- Deferred so match handlers (leaver penalties) run against the profile first.
		task.defer(function()
			local profile = profiles[player]
			if profile then
				saveProfile(player, profile)
			end
			profiles[player] = nil
			canSave[player] = nil
		end)
	end)

	game:BindToClose(function()
		local pending = 0
		for player, profile in profiles do
			pending += 1
			task.spawn(function()
				saveProfile(player, profile)
				pending -= 1
			end)
		end
		local deadline = os.clock() + 20
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)

	task.spawn(function()
		while true do
			rebuildLeaderboard()
			task.wait(settings.LeaderboardRefresh)
		end
	end)

	-- season rollovers during a session and pending season rewards (a hero may load long after the arena profile)
	task.spawn(function()
		while true do
			task.wait(5)
			for player, profile in profiles do
				if player.Parent == Players then
					local ok, err = pcall(function()
						if rollSeason(profile) then
							task.spawn(saveProfile, player, profile)
							publish(player)
						end
						grantPending(player)
					end)
					if not ok then
						warn(`[RatingService] season check for {player.Name} failed: {err}`)
					end
				end
			end
		end
	end)

	TrainingService.RegisterDebugCommand("SetRating", function(playerName: string, rating: number, mode: string?)
		local player = Players:FindFirstChild(playerName) :: Player?
		local profile = player and profiles[player]
		if not player or not profile then
			return "no profile"
		end
		local m = validMode(mode)
		record(profile, m).Rating = rating
		profile.Peak[m] = math.max(profile.Peak[m] or 0, rating)
		profile.Games[m] = math.max(profile.Games[m] or 0, MIN_GAMES)
		publish(player)
		rebuildLeaderboard()
		return true
	end)
	-- ArenaSeasonRoll(playerName?): run the season check now (use with SetSeason to test a rollover and its rewards)
	TrainingService.RegisterDebugCommand("ArenaSeasonRoll", function(playerName: string?)
		local player = (if playerName then Players:FindFirstChild(playerName) else Players:GetPlayers()[1]) :: Player?
		local profile = player and profiles[player]
		if not player or not profile then
			return "no profile"
		end
		local rolled = rollSeason(profile)
		grantPending(player)
		publish(player)
		return { Rolled = rolled, Season = profile.Season, Pending = profile.Pending, Claimed = profile.Claimed }
	end)
end

return RatingService
