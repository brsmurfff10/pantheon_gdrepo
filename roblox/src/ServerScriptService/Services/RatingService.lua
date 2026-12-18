-- Ranked profiles (rating, wins, losses), Elo updates after matches, and the global leaderboard.
--
-- Persistence: profiles in a DataStore, ratings mirrored to an OrderedDataStore for the leaderboard.
-- In Studio persistence is off unless Config.Ranked.PersistInStudio, so test matches never touch
-- real player data. If a profile fails to load, that profile is never saved this session, so a
-- DataStore outage cannot overwrite real ratings with defaults.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local DataStores = require(script.Parent.DataStores)
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Ranks = require(ReplicatedStorage.Shared.Ranks)
local TrainingService = require(script.Parent.TrainingService)

local MatchEvent = ReplicatedStorage.Remotes.MatchEvent
local settings = Config.Ranked

export type Profile = { Rating: number, Wins: number, Losses: number, Name: string }
export type RatingChange = { Old: number, New: number, Delta: number, OldTier: string, NewTier: string }

local RatingService = {}

local persistenceEnabled = not RunService:IsStudio() or settings.PersistInStudio
local profileStore: DataStore? = nil
local ratingStore: OrderedDataStore? = nil
local profiles: { [Player]: Profile } = {}
local canSave: { [Player]: boolean } = {}
local nameCache: { [number]: string } = {}
local leaderboard = {}

local function profileKey(userId: number): string
	return "u_" .. userId
end

local function publicProfile(profile: Profile)
	return {
		Rating = profile.Rating,
		Wins = profile.Wins,
		Losses = profile.Losses,
		Tier = Ranks.ForRating(profile.Rating).Id,
	}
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
	local rankValue = stats:FindFirstChild("Rank") :: StringValue
	local ratingValue = stats:FindFirstChild("Rating") :: IntValue
	rankValue.Value = Ranks.ForRating(profile.Rating).Name
	ratingValue.Value = math.floor(profile.Rating)
	player:SetAttribute("Rating", math.floor(profile.Rating))
end

local function publish(player: Player)
	local profile = profiles[player]
	if profile then
		updateLeaderstats(player, profile)
		MatchEvent:FireClient(player, "Profile", publicProfile(profile))
	end
end

local function loadProfile(player: Player)
	local profile: Profile = { Rating = settings.StartingRating, Wins = 0, Losses = 0, Name = player.Name }
	local loaded = false
	if profileStore then
		local ok, result = pcall(profileStore.GetAsync, profileStore, profileKey(player.UserId))
		if ok then
			loaded = true
			if type(result) == "table" then
				profile.Rating = tonumber(result.Rating) or profile.Rating
				profile.Wins = tonumber(result.Wins) or 0
				profile.Losses = tonumber(result.Losses) or 0
			end
		else
			warn(`[RatingService] Could not load {player.Name}'s profile ({result}); their rating will not be saved this session.`)
		end
	end
	if not player.Parent then
		return
	end
	profiles[player] = profile
	canSave[player] = loaded
	nameCache[player.UserId] = player.Name
	publish(player)
end

local function saveProfile(player: Player, profile: Profile)
	if not (profileStore and ratingStore and canSave[player]) then
		return
	end
	local ok, err = pcall(profileStore.SetAsync, profileStore, profileKey(player.UserId), {
		Rating = profile.Rating,
		Wins = profile.Wins,
		Losses = profile.Losses,
		Name = profile.Name,
	})
	if not ok then
		warn(`[RatingService] Failed to save {player.Name}'s profile: {err}`)
	end
	local okRating, errRating = pcall(ratingStore.SetAsync, ratingStore, tostring(player.UserId), math.floor(profile.Rating))
	if not okRating then
		warn(`[RatingService] Failed to save {player.Name}'s leaderboard rating: {errRating}`)
	end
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

local function rebuildLeaderboard()
	local byUser: { [number]: any } = {}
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
		byUser[player.UserId] = {
			UserId = player.UserId,
			Name = player.Name,
			Rating = math.floor(profile.Rating),
			Wins = profile.Wins,
			Losses = profile.Losses,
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

local function averageRating(players: { Player }): number
	local total, count = 0, 0
	for _, player in players do
		local profile = profiles[player]
		if profile then
			total += profile.Rating
			count += 1
		end
	end
	return if count > 0 then total / count else settings.StartingRating
end

local function applyResult(player: Player, opponentRating: number, won: boolean): RatingChange?
	local profile = profiles[player]
	if not profile then
		return nil
	end
	local old = profile.Rating
	local expected = 1 / (1 + 10 ^ ((opponentRating - old) / 400))
	local delta = math.round(settings.KFactor * ((if won then 1 else 0) - expected))
	profile.Rating = math.max(old + delta, 0)
	if won then
		profile.Wins += 1
	else
		profile.Losses += 1
	end
	publish(player)
	task.spawn(saveProfile, player, profile)
	return {
		Old = old,
		New = profile.Rating,
		Delta = profile.Rating - old,
		OldTier = Ranks.ForRating(old).Id,
		NewTier = Ranks.ForRating(profile.Rating).Id,
	}
end

function RatingService.GetRating(player: Player): number
	local profile = profiles[player]
	return if profile then profile.Rating else settings.StartingRating
end

function RatingService.AverageRating(players: { Player }): number
	return averageRating(players)
end

-- teams: { A = { Player }, B = { Player } } (connected humans only). Each player's change is
-- computed against the opposing team's average. Returns changes keyed by tostring(UserId).
function RatingService.ApplyMatchResult(teams: { [string]: { Player } }, winnerTeamId: string): { [string]: RatingChange }
	local averages = { A = averageRating(teams.A), B = averageRating(teams.B) }
	local changes = {}
	for teamId, players in teams do
		local opponent = if teamId == "A" then averages.B else averages.A
		for _, player in players do
			changes[tostring(player.UserId)] = applyResult(player, opponent, teamId == winnerTeamId)
		end
	end
	task.spawn(rebuildLeaderboard)
	return changes
end

-- A player who leaves a match in progress takes a loss against the opposing team's average.
function RatingService.ApplyLeaverPenalty(player: Player, opponentRating: number)
	applyResult(player, opponentRating, false)
end

function RatingService.GetLeaderboard()
	return leaderboard
end

function RatingService.Start()
	if persistenceEnabled then
		profileStore = DataStores.ForceGet(settings.ProfileStore) -- "_Studio" names in Studio
		ratingStore = DataStores.ForceGetOrdered(settings.RatingStore)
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

	TrainingService.RegisterDebugCommand("SetRating", function(playerName: string, rating: number)
		local player = Players:FindFirstChild(playerName) :: Player?
		local profile = player and profiles[player]
		if not player or not profile then
			return "no profile"
		end
		profile.Rating = rating
		publish(player)
		rebuildLeaderboard()
		return true
	end)
end

return RatingService
