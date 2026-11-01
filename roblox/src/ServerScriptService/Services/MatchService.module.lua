-- Lobby, champion select and the match lifecycle.
--
-- Phases:
--   Lobby     players pick champions and ready up.
--   Starting  enough players are ready; countdown (cancelled if readiness drops).
--   PreRound  everyone spawns at team spawns, frozen and invulnerable.
--   Fighting  until a team is eliminated or the round timer expires.
--   RoundEnd  result banner; then the next round, or MatchEnd once a team has RoundsToWin.
--   MatchEnd  results and rating changes; rematch vote, then everyone returns to the lobby.
--
-- One match runs at a time (one arena). Players who join or ready up during a match wait in the
-- lobby for the next one. Team size comes from Config.Match.Mode, so 1v1/3v3 need no code changes.
-- In Studio, empty slots are filled with target bots (Config.Debug.FillMatchWithBots).
-- Lobby players can also enter practice (PracticeService); a practising player cannot ready up.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local TeamService = require(script.Parent.TeamService)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local CharacterService = require(script.Parent.CharacterService)
local ProjectileService = require(script.Parent.ProjectileService)
local RatingService = require(script.Parent.RatingService)
local TrainingService = require(script.Parent.TrainingService)
local SpawnService = require(script.Parent.SpawnService)
local PracticeService = require(script.Parent.PracticeService)

local Remotes = ReplicatedStorage.Remotes
local MatchEvent = Remotes.MatchEvent
local LobbyAction = Remotes.LobbyAction

local settings = Config.Match
local mode = settings.Modes[settings.Mode]
assert(mode, `Unknown match mode {settings.Mode}`)
local TEAM_SIZE = mode.TeamSize
local TEAM_IDS = TeamService.TeamIds

local Phase = table.freeze({
	Lobby = "Lobby",
	Starting = "Starting",
	PreRound = "PreRound",
	Fighting = "Fighting",
	RoundEnd = "RoundEnd",
	MatchEnd = "MatchEnd",
})
-- Phases during which participants are locked into the match.
local ACTIVE_PHASES = { PreRound = true, Fighting = true, RoundEnd = true }

type Participant = {
	Player: Player?,
	UserId: number?,
	Name: string,
	TeamId: string,
	Slot: number,
	ChampionId: string,
	IsBot: boolean,
	Model: Model?,
	Alive: boolean,
	Connected: boolean,
	Left: boolean, -- returned to lobby or disconnected
}

type Match = {
	Participants: { Participant },
	Score: { [string]: number },
	Round: number,
	RoundStartedAt: number,
	LastRoundWinner: string?,
	Winner: string?,
	Forfeit: boolean,
	RatingChanges: { [string]: any },
	RematchVotes: { [Player]: boolean },
}

local MatchService = {}

local lobby: { [Player]: { Ready: boolean, ReadyAt: number } } = {}
local match: Match? = nil
local phase = Phase.Lobby
local phaseEndsAt = 0
local phaseToken = 0
local actionBuckets: { [Player]: { Tokens: number, Last: number } } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function humansRequired(): number
	if RunService:IsStudio() and Config.Debug.FillMatchWithBots then
		return 1
	end
	return TEAM_SIZE * 2
end

local function championOf(player: Player): string
	local id = player:GetAttribute("ChampionId")
	local champion = ChampionDefinitions[id]
	return if champion and champion.Playable then id else Config.Combat.DefaultChampion
end

local function participantOf(player: Player): Participant?
	if not match then
		return nil
	end
	for _, participant in match.Participants do
		if participant.Player == player and not participant.Left then
			return participant
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- State broadcast
----------------------------------------------------------------------------------------------------

local function snapshot()
	local lobbyList = {}
	for player, entry in lobby do
		table.insert(lobbyList, {
			UserId = player.UserId,
			Name = player.DisplayName,
			ChampionId = championOf(player),
			Ready = entry.Ready,
			InMatch = participantOf(player) ~= nil,
		})
	end
	local matchView = nil
	if match then
		local teams = { A = {}, B = {} }
		for _, participant in match.Participants do
			table.insert(teams[participant.TeamId], {
				UserId = participant.UserId,
				Name = participant.Name,
				ChampionId = participant.ChampionId,
				Alive = participant.Alive,
				IsBot = participant.IsBot,
				Connected = participant.Connected and not participant.Left,
			})
		end
		local votes = {}
		for player in match.RematchVotes do
			table.insert(votes, player.UserId)
		end
		matchView = {
			Teams = teams,
			Score = match.Score,
			Round = match.Round,
			RoundsToWin = settings.RoundsToWin,
			RoundStartedAt = match.RoundStartedAt,
			RoundTimeLimit = settings.RoundTimeLimit,
			LastRoundWinner = match.LastRoundWinner,
			Winner = match.Winner,
			Forfeit = match.Forfeit,
			RatingChanges = match.RatingChanges,
			RematchVotes = votes,
		}
	end
	return {
		Phase = phase,
		PhaseEndsAt = phaseEndsAt,
		Mode = settings.Mode,
		TeamSize = TEAM_SIZE,
		Required = humansRequired(),
		Lobby = lobbyList,
		Match = matchView,
	}
end

local function broadcast()
	MatchEvent:FireAllClients("State", snapshot())
end

-- Changes phase; `onExpire` runs after `duration` unless another phase change happens first.
local function setPhase(newPhase: string, duration: number?, onExpire: (() -> ())?)
	phaseToken += 1
	local token = phaseToken
	phase = newPhase
	phaseEndsAt = if duration then now() + duration else 0
	broadcast()
	if duration and onExpire then
		task.delay(duration, function()
			if phaseToken == token then
				onExpire()
			end
		end)
	end
end

----------------------------------------------------------------------------------------------------
-- Lobby
----------------------------------------------------------------------------------------------------

local function sendToLobby(player: Player)
	TeamService.Clear(player)
	local entry = lobby[player]
	if entry then
		entry.Ready = false
	end
	if player.Parent then
		player:LoadCharacter()
	end
end

local function readyPlayers(): { Player }
	local ready = {}
	for player, entry in lobby do
		if entry.Ready and not participantOf(player) then
			table.insert(ready, player)
		end
	end
	table.sort(ready, function(a, b)
		return lobby[a].ReadyAt < lobby[b].ReadyAt
	end)
	return ready
end

local startMatch: () -> ()

local function evaluateLobby()
	local enough = #readyPlayers() >= humansRequired()
	if phase == Phase.Lobby and enough then
		setPhase(Phase.Starting, settings.StartCountdown, startMatch)
	elseif phase == Phase.Starting and not enough then
		setPhase(Phase.Lobby)
	else
		broadcast()
	end
end

----------------------------------------------------------------------------------------------------
-- Rounds
----------------------------------------------------------------------------------------------------

local function freeze(model: Model, duration: number, protection: number)
	if duration > 0 then
		CharacterStateService.Apply(model, CombatTypes.Status.Preparing, duration)
	end
	CharacterStateService.Apply(model, CombatTypes.Status.Invulnerable, duration + protection)
end

local function freezeAllLiving(duration: number)
	if not match then
		return
	end
	for _, participant in match.Participants do
		if participant.Model and CombatService.IsAlive(participant.Model) then
			freeze(participant.Model, duration, 0)
		end
	end
end

local function teamCounts(): ({ [string]: number }, { [string]: number })
	local alive, humans = { A = 0, B = 0 }, { A = 0, B = 0 }
	if match then
		for _, participant in match.Participants do
			if participant.Alive then
				alive[participant.TeamId] += 1
			end
			if not participant.IsBot and participant.Connected and not participant.Left then
				humans[participant.TeamId] += 1
			end
		end
	end
	return alive, humans
end

local endRound: (winner: string?) -> ()
local endMatch: (winner: string, forfeit: boolean) -> ()
local returnAllToLobby: () -> ()

local function onRoundTimeout()
	-- More remaining health (as a fraction of the team's total) wins; equal is a draw.
	local totals = { A = 0, B = 0 }
	if match then
		for _, participant in match.Participants do
			local model = participant.Model
			if participant.Alive and model then
				local maxHealth = math.max(model:GetAttribute("MaxHealth") or 1, 1)
				totals[participant.TeamId] += (model:GetAttribute("Health") or 0) / maxHealth
			end
		end
	end
	if math.abs(totals.A - totals.B) < 1e-3 then
		endRound(nil)
	else
		endRound(if totals.A > totals.B then "A" else "B")
	end
end

local function beginFight()
	if not match then
		return
	end
	match.RoundStartedAt = now()
	setPhase(Phase.Fighting, settings.RoundTimeLimit, onRoundTimeout)
end

local function spawnBot(participant: Participant)
	local spawnCFrame = SpawnService.GetSpawnCFrame(participant.TeamId, participant.Slot, 0)
	local model = TrainingService.SpawnBot(participant.Name, participant.TeamId, spawnCFrame.Position, spawnCFrame.LookVector)
	participant.Model = model
	freeze(model, math.max(phaseEndsAt - now(), 0), settings.SpawnProtection)
end

local function startRound()
	local current = match
	if not current then
		return
	end
	current.Round += 1
	current.LastRoundWinner = nil
	ProjectileService.CancelAll()
	for _, participant in current.Participants do
		if participant.IsBot and participant.Model then
			participant.Model:Destroy()
		end
		participant.Model = nil
		participant.Alive = participant.Connected and not participant.Left
		if participant.Player and participant.Alive then
			participant.ChampionId = championOf(participant.Player)
		end
	end
	setPhase(Phase.PreRound, settings.PreRoundDuration, beginFight)
	for _, participant in current.Participants do
		if participant.Alive then
			if participant.IsBot then
				spawnBot(participant)
			else
				-- LoadCharacter yields; MatchCharacterReady applies the freeze.
				task.spawn(function()
					(participant.Player :: Player):LoadCharacter()
				end)
			end
		end
	end
	broadcast()
end

local function checkRoundEnd()
	if phase ~= Phase.Fighting then
		return
	end
	local alive = teamCounts()
	if alive.A == 0 and alive.B == 0 then
		endRound(nil)
	elseif alive.A == 0 then
		endRound("B")
	elseif alive.B == 0 then
		endRound("A")
	end
end

-- A team with no connected humans forfeits; with no humans left at all the match is abandoned.
-- Returns true if the match ended.
local function checkForfeit(): boolean
	if not match or match.Winner or not ACTIVE_PHASES[phase] then
		return false
	end
	local _, humans = teamCounts()
	if humans.A == 0 and humans.B == 0 then
		returnAllToLobby()
		return true
	elseif humans.A == 0 then
		endMatch("B", true)
		return true
	elseif humans.B == 0 then
		endMatch("A", true)
		return true
	end
	return false
end

endRound = function(winner: string?)
	local current = match
	if not current then
		return
	end
	current.LastRoundWinner = winner or "Draw"
	if winner then
		current.Score[winner] += 1
	end
	ProjectileService.CancelAll()
	freezeAllLiving(settings.RoundEndDuration + 1)
	if winner and current.Score[winner] >= settings.RoundsToWin then
		setPhase(Phase.RoundEnd, settings.RoundEndDuration, function()
			endMatch(winner, false)
		end)
	else
		setPhase(Phase.RoundEnd, settings.RoundEndDuration, startRound)
	end
end

endMatch = function(winner: string, forfeit: boolean)
	local current = match
	if not current then
		return
	end
	current.Winner = winner
	current.Forfeit = forfeit
	ProjectileService.CancelAll()
	freezeAllLiving(settings.ResultsDuration + 1)

	local teams = { A = {}, B = {} }
	for _, participant in current.Participants do
		if participant.Player and participant.Connected and not participant.Left then
			table.insert(teams[participant.TeamId], participant.Player)
		end
	end
	current.RatingChanges = RatingService.ApplyMatchResult(teams, winner)
	setPhase(Phase.MatchEnd, settings.ResultsDuration, returnAllToLobby)
end

returnAllToLobby = function()
	local current = match
	match = nil
	if current then
		for _, participant in current.Participants do
			if participant.IsBot and participant.Model then
				participant.Model:Destroy()
			elseif participant.Player and participant.Connected and not participant.Left then
				sendToLobby(participant.Player)
			end
		end
	end
	ProjectileService.CancelAll()
	setPhase(Phase.Lobby)
	evaluateLobby()
end

local function rematch()
	local current = match
	if not current then
		return
	end
	current.Score = { A = 0, B = 0 }
	current.Round = 0
	current.Winner = nil
	current.Forfeit = false
	current.RatingChanges = {}
	current.RematchVotes = {}
	startRound()
end

-- Snake draft by rating (1st -> A, 2nd/3rd -> B, 4th/5th -> A, ...) keeps teams balanced.
local function draftTeams(players: { Player }): { [Player]: string }
	table.sort(players, function(a, b)
		return RatingService.GetRating(a) > RatingService.GetRating(b)
	end)
	local assignment = {}
	for index, player in players do
		local position = (index - 1) % 4
		assignment[player] = if position == 0 or position == 3 then "A" else "B"
	end
	return assignment
end

startMatch = function()
	local ready = readyPlayers()
	if #ready < humansRequired() then
		setPhase(Phase.Lobby)
		return
	end
	local selected = {}
	for index = 1, math.min(#ready, TEAM_SIZE * 2) do
		table.insert(selected, ready[index])
	end
	local assignment = draftTeams(selected)

	local participants: { Participant } = {}
	local slots = { A = 0, B = 0 }
	for _, player in selected do
		local teamId = assignment[player]
		slots[teamId] += 1
		lobby[player].Ready = false
		TeamService.Set(player, teamId, slots[teamId])
		table.insert(participants, {
			Player = player,
			UserId = player.UserId,
			Name = player.DisplayName,
			TeamId = teamId,
			Slot = slots[teamId],
			ChampionId = championOf(player),
			IsBot = false,
			Model = nil,
			Alive = true,
			Connected = true,
			Left = false,
		})
	end
	for _, teamId in TEAM_IDS do
		while slots[teamId] < TEAM_SIZE do
			slots[teamId] += 1
			table.insert(participants, {
				Player = nil,
				UserId = nil,
				Name = `Bot {teamId}{slots[teamId]}`,
				TeamId = teamId,
				Slot = slots[teamId],
				ChampionId = "TrainingDummy",
				IsBot = true,
				Model = nil,
				Alive = true,
				Connected = true,
				Left = false,
			})
		end
	end

	match = {
		Participants = participants,
		Score = { A = 0, B = 0 },
		Round = 0,
		RoundStartedAt = 0,
		LastRoundWinner = nil,
		Winner = nil,
		Forfeit = false,
		RatingChanges = {},
		RematchVotes = {},
	}
	startRound()
end

----------------------------------------------------------------------------------------------------
-- Player actions
----------------------------------------------------------------------------------------------------

local function takeActionToken(player: Player): boolean
	local t = os.clock()
	local bucket = actionBuckets[player]
	if not bucket then
		bucket = { Tokens = 6, Last = t }
		actionBuckets[player] = bucket
	end
	bucket.Tokens = math.min(bucket.Tokens + (t - bucket.Last) * 4, 6)
	bucket.Last = t
	if bucket.Tokens < 1 then
		return false
	end
	bucket.Tokens -= 1
	return true
end

local function checkRematch()
	local current = match
	if not current or phase ~= Phase.MatchEnd then
		return
	end
	local humans = 0
	for _, participant in current.Participants do
		if participant.Player and participant.Connected and not participant.Left then
			humans += 1
			if not current.RematchVotes[participant.Player] then
				broadcast()
				return
			end
		end
	end
	if humans > 0 then
		rematch()
	end
end

local function onLobbyAction(player: Player, action: any, value: any)
	if not takeActionToken(player) or typeof(action) ~= "string" then
		return
	end
	local participant = participantOf(player)

	if action == "SelectChampion" then
		local champion = typeof(value) == "string" and ChampionDefinitions[value]
		if not champion or not champion.Playable or (participant and ACTIVE_PHASES[phase]) then
			return
		end
		player:SetAttribute("ChampionId", value)
		if PracticeService.IsPracticing(player) then
			PracticeService.Respawn(player)
		else
			CharacterService.RefreshLobbyLook(player)
		end
		broadcast()
	elseif action == "SetReady" then
		local entry = lobby[player]
		if typeof(value) ~= "boolean" or not entry or participant or PracticeService.IsPracticing(player) then
			return
		end
		entry.Ready = value
		entry.ReadyAt = os.clock()
		evaluateLobby()
	elseif action == "Rematch" then
		if match and phase == Phase.MatchEnd and participant then
			match.RematchVotes[player] = true
			checkRematch()
		end
	elseif action == "EnterPractice" then
		local entry = lobby[player]
		if entry and not participant then
			entry.Ready = false
			PracticeService.Enter(player)
			evaluateLobby()
		end
	elseif action == "LeavePractice" then
		PracticeService.Leave(player)
	elseif action == "ReturnToLobby" then
		if match and phase == Phase.MatchEnd and participant then
			participant.Left = true
			match.RematchVotes[player] = nil
			sendToLobby(player)
			broadcast()
		end
	end
end

local function onPlayerAdded(player: Player)
	lobby[player] = { Ready = false, ReadyAt = 0 }
	sendToLobby(player)
	broadcast()
end

local function onPlayerRemoving(player: Player)
	lobby[player] = nil
	actionBuckets[player] = nil
	local participant = participantOf(player)
	if participant and match then
		participant.Connected = false
		participant.Alive = false
		match.RematchVotes[player] = nil
		if ACTIVE_PHASES[phase] and not match.Winner then
			local opponents = {}
			for _, other in match.Participants do
				if other.Player and other.TeamId ~= participant.TeamId then
					table.insert(opponents, other.Player)
				end
			end
			RatingService.ApplyLeaverPenalty(player, RatingService.AverageRating(opponents))
			if not checkForfeit() then
				checkRoundEnd()
				broadcast()
			end
		else
			checkRematch()
		end
	else
		evaluateLobby()
	end
end

function MatchService.GetPhase(): string
	return phase
end

function MatchService.Start()
	CharacterService.MatchCharacterReady:Connect(function(player, character)
		local participant = participantOf(player)
		if not participant then
			return
		end
		participant.Model = character
		if phase == Phase.PreRound then
			freeze(character, math.max(phaseEndsAt - now(), 0), settings.SpawnProtection)
		end
		broadcast()
	end)

	CombatService.Died:Connect(function(model)
		if not match then
			return
		end
		for _, participant in match.Participants do
			if participant.Model == model and participant.Alive then
				participant.Alive = false
				broadcast()
				-- Deferred so simultaneous deaths in the same frame resolve as a draw.
				task.defer(checkRoundEnd)
				return
			end
		end
	end)

	LobbyAction.OnServerEvent:Connect(onLobbyAction)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	TrainingService.RegisterDebugCommand("MatchState", function()
		return snapshot()
	end)
	-- Runs the disconnect handler for a player who stays connected (forfeit/leaver testing with a
	-- single Studio client), then puts them back in the lobby as if they had rejoined.
	TrainingService.RegisterDebugCommand("SimulateDisconnect", function(playerName: string)
		local target = Players:FindFirstChild(playerName) :: Player?
		if not target then
			return "no player"
		end
		onPlayerRemoving(target)
		onPlayerAdded(target)
		return true
	end)
	-- Kills every living member of a team (round-loss testing).
	TrainingService.RegisterDebugCommand("KillTeam", function(teamId: string)
		if not match then
			return "no match"
		end
		local killed = 0
		for _, participant in match.Participants do
			if participant.TeamId == teamId and participant.Model and CombatService.IsAlive(participant.Model) then
				CombatService.Kill(participant.Model, nil)
				killed += 1
			end
		end
		return killed
	end)
end

return MatchService
