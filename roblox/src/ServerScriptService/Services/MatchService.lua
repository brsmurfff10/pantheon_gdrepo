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
-- lobby for the next one. Every Config.Match.QueueModes entry ("2v2", "3v3") is its own queue: a lobby player's
-- readiness counts for their chosen mode (lobby action SetQueueMode, MatchService.SetReady's mode; default
-- Config.Match.Mode), the first mode with enough ready players starts (the longest-waiting player's mode first), and
-- the match is rated in that mode's rating (RatingService). The State snapshot's Mode / TeamSize are the running
-- match's (else the default mode's) and Queues = { [mode] = { Ready, Required, TeamSize } } shows every queue.
-- In Studio, empty slots are filled with target bots (Config.Debug.FillMatchWithBots).
-- Lobby players can also enter practice (PracticeService); a practising player cannot ready up.
--
-- VS AI (the Godot build's match_service.gd), a second mode on the same arena, started from the main menu:
-- an unranked match, Config.Bots.VsAITeamSize a side: the player (team A) and AI bots (BotService) in every
-- other slot, each team one Melee, one Ranged and one Healer (the player's champion covers its own lane), no
-- champion twice on a team. Every fighter takes wounds. It starts at once (no lobby or countdown) and runs
-- PreRound -> Fighting (no round timer: ArenaEventService's centre orb appears OrbSpawnTime in and its storm
-- closes from StormStartTime; Config.Bots.RoundSafetyLimit is a backstop) -> RoundEnd -> ... -> MatchEnd
-- (results, PLAY AGAIN or MAIN MENU), then the player goes back to the lobby / main menu. Spectate AI runs
-- the same flow all-AI (one random champion per lane a side) for a player with no body. Only one match
-- (ranked or VS AI) holds the arena at a time; ranked waits for a VS AI match to finish and vice versa.
-- Per round every VS AI participant's scoreboard stats (CombatService.StatListeners: Damage, Objective,
-- Healing, Shielding, Disable, Disables) are kept; they ride on "MatchState" and, once a second, "MatchStats".
-- VS AI events go only to the match's player and spectators (MatchEvent):
--   "MatchState" (see vsStateData), "MatchStats" (see vsStatsData), "MatchClosed" {}, "Notice" { Text }.
-- Lobby actions: PlayVsAI { ChampionId, Difficulty }, SpectateAI difficulty, LeaveMatch, Rematch (shared
-- with ranked).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local RemoteGuard = require(script.Parent.RemoteGuard) -- the global per-player remote budget (ONLINE.md "Launch readiness")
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
local ArenaEventService = require(script.Parent.ArenaEventService)
local SummonService = require(script.Parent.SummonService)

local Remotes = ReplicatedStorage.Remotes
local MatchEvent = Remotes.MatchEvent
local LobbyAction = Remotes.LobbyAction

local settings = Config.Match
local mode = settings.Modes[settings.Mode]
assert(mode, `Unknown match mode {settings.Mode}`)
local DEFAULT_MODE = settings.Mode
local QUEUE_MODES: { string } = (settings :: any).QueueModes or { DEFAULT_MODE }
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
	Mode: string,
	TeamSize: number,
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

local lobby: { [Player]: { Ready: boolean, ReadyAt: number, Mode: string } } = {}
local match: Match? = nil
local phase = Phase.Lobby
local phaseEndsAt = 0
local phaseToken = 0
local actionBuckets: { [Player]: { Tokens: number, Last: number } } = {}
-- The VS AI / Spectate AI match while one runs (see the VS AI section).
local vs: any = nil

local function now(): number
	return workspace:GetServerTimeNow()
end

local function teamSizeOf(modeId: string?): number
	local def = settings.Modes[modeId or DEFAULT_MODE] or mode
	return def.TeamSize
end

local function queueMode(value: any): string?
	if typeof(value) ~= "string" then
		return nil
	end
	for _, id in QUEUE_MODES do
		if id == value then
			return id
		end
	end
	return nil
end

local function humansRequired(modeId: string?): number
	if RunService:IsStudio() and Config.Debug.FillMatchWithBots then
		return 1
	end
	return teamSizeOf(modeId) * 2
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
			Mode = entry.Mode,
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
	local shownMode = if match then match.Mode else DEFAULT_MODE
	local queues = {}
	for _, id in QUEUE_MODES do
		local ready = 0
		for _, entry in lobby do
			if entry.Ready and entry.Mode == id then
				ready += 1
			end
		end
		queues[id] = { Ready = ready, Required = humansRequired(id), TeamSize = teamSizeOf(id) }
	end
	return {
		Phase = phase,
		PhaseEndsAt = phaseEndsAt,
		Mode = shownMode,
		TeamSize = teamSizeOf(shownMode),
		Required = humansRequired(shownMode),
		Queues = queues,
		Lobby = lobbyList,
		Match = matchView,
		ArenaBusy = vs ~= nil, -- a VS AI match holds the arena; ranked starts once it ends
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

local function readyPlayers(modeId: string?): { Player }
	local ready = {}
	for player, entry in lobby do
		-- InTrial: in a Trials run (TrialService); InWorld: in the Online world (WorldService). Never drafted meanwhile.
		if entry.Ready and (modeId == nil or entry.Mode == modeId) and not participantOf(player) and not player:GetAttribute("InTrial") and not player:GetAttribute("InWorld") then
			table.insert(ready, player)
		end
	end
	table.sort(ready, function(a, b)
		return lobby[a].ReadyAt < lobby[b].ReadyAt
	end)
	return ready
end

local startMatch: () -> ()

-- The queue that can start now: of the modes with enough ready players, the one whose longest-waiting player readied
-- first. nil when none can.
local function startableMode(): string?
	local best: string? = nil
	local bestAt = math.huge
	for _, id in QUEUE_MODES do
		local ready = readyPlayers(id)
		if #ready >= humansRequired(id) then
			local at = lobby[ready[1]].ReadyAt
			if at < bestAt then
				best, bestAt = id, at
			end
		end
	end
	return best
end

local function evaluateLobby()
	local enough = startableMode() ~= nil and vs == nil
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
	current.RatingChanges = RatingService.ApplyMatchResult(teams, winner, current.Mode)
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
local function draftTeams(players: { Player }, modeId: string): { [Player]: string }
	table.sort(players, function(a, b)
		return RatingService.GetRating(a, modeId) > RatingService.GetRating(b, modeId)
	end)
	local assignment = {}
	for index, player in players do
		local position = (index - 1) % 4
		assignment[player] = if position == 0 or position == 3 then "A" else "B"
	end
	return assignment
end

startMatch = function()
	local modeId = startableMode()
	if not modeId or vs ~= nil then
		setPhase(Phase.Lobby)
		return
	end
	local teamSize = teamSizeOf(modeId)
	local ready = readyPlayers(modeId)
	local selected = {}
	for index = 1, math.min(#ready, teamSize * 2) do
		table.insert(selected, ready[index])
	end
	local assignment = draftTeams(selected, modeId)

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
		while slots[teamId] < teamSize do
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
		Mode = modeId,
		TeamSize = teamSize,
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
-- VS AI and Spectate AI (the Godot build's match_service.gd)
----------------------------------------------------------------------------------------------------

local LANES = { "Melee", "Ranged", "Healer" }
-- One round's (or the match's) scoreboard figures for a participant.
local STAT_KEYS = { "Damage", "Objective", "Healing", "Shielding", "Disable", "Disables" }
local STATS_INTERVAL = 1 -- seconds between MatchStats broadcasts
local BUSY_NOTICE = "The arena is busy. Try again when the current match ends."

type VsParticipant = {
	Player: Player?,
	UserId: number?,
	Name: string,
	TeamId: string,
	Slot: number,
	ChampionId: string,
	IsBot: boolean,
	Difficulty: string,
	Model: Model?,
	Alive: boolean,
	Damage: number,
	Kills: number,
	Rounds: { { [string]: number } },
}

local vsPhase = "None"
local vsEndsAt = 0
local vsGeneration = 0 -- bumped on every phase change, so stale timers do nothing
local vsRandom = Random.new()

-- The centre orb and the closing storm (tests can turn them off).
MatchService.ArenaEventsEnabled = true

-- BotService / BotIntel are optional: required on first use (the bots port may land after this file).
local function botService(): any
	local module = script.Parent:FindFirstChild("BotService")
	return if module then require(module) :: any else nil
end

local function botIntel(): any
	local module = script.Parent:FindFirstChild("BotIntel")
	return if module then require(module) :: any else nil
end

local function vsParticipantOf(player: Player): VsParticipant?
	if not vs then
		return nil
	end
	for _, p in vs.Participants do
		if p.Player == player and not p.IsBot then
			return p
		end
	end
	return nil
end

local function vsParticipantOfModel(model: Model?): VsParticipant?
	if not vs or model == nil then
		return nil
	end
	for _, p in vs.Participants do
		if p.Model == model then
			return p
		end
	end
	return nil
end

local function isSpectator(player: Player): boolean
	return vs ~= nil and table.find(vs.Spectators, player) ~= nil
end

-- Everyone who hears this match's events: its human participants and its spectators.
local function vsAudience(): { Player }
	local list = {}
	if vs then
		for _, p in vs.Participants do
			if p.Player and p.Player.Parent then
				table.insert(list, p.Player)
			end
		end
		for _, player in vs.Spectators do
			if player.Parent and not table.find(list, player) then
				table.insert(list, player)
			end
		end
	end
	return list
end

local function vsSend(kind: string, data: any)
	for _, player in vsAudience() do
		MatchEvent:FireClient(player, kind, data)
	end
end

local function blankStats(): { [string]: number }
	local stats = {}
	for _, key in STAT_KEYS do
		stats[key] = 0
	end
	return stats
end

-- A stats table rounded for the wire (Disable to a tenth of a second, the rest whole), with Protection
-- (Healing + Shielding) added.
local function roundedStats(stats: { [string]: number }): { [string]: number }
	local out = {}
	for _, key in STAT_KEYS do
		local value = stats[key] or 0
		out[key] = if key == "Disable" then math.round(value * 10) / 10 else math.round(value)
	end
	out.Protection = out.Healing + out.Shielding
	return out
end

-- A participant's scoreboard: { Rounds = { per-round stats }, Total = stats }.
local function participantStats(p: VsParticipant)
	local rounds = {}
	local total = blankStats()
	for _, roundStats in p.Rounds do
		table.insert(rounds, roundedStats(roundStats))
		for _, key in STAT_KEYS do
			total[key] += roundStats[key] or 0
		end
	end
	return { Rounds = rounds, Total = roundedStats(total) }
end

local function spectatorIds(): { number }
	local ids = {}
	if vs then
		for _, player in vs.Spectators do
			table.insert(ids, player.UserId)
		end
	end
	return ids
end

-- The whole match for its clients ("MatchState").
local function vsStateData()
	local current = vs
	local orb = ArenaEventService.LiveOrb()
	local storm = ArenaEventService.Storm
	local roster = {}
	for _, p in current.Participants do
		table.insert(roster, {
			Name = p.Name,
			TeamId = p.TeamId,
			Slot = p.Slot,
			ChampionId = p.ChampionId,
			IsBot = p.IsBot,
			UserId = p.UserId,
			Model = p.Model,
			Alive = p.Alive,
			Damage = math.round(p.Damage),
			Kills = p.Kills,
			Stats = participantStats(p),
		})
	end
	return {
		Mode = "VsAI",
		Phase = vsPhase,
		EndsAt = vsEndsAt,
		Round = current.Round,
		Score = table.clone(current.Score),
		RoundsToWin = current.RoundsToWin,
		Winner = current.Winner,
		LastRoundWinner = current.LastRoundWinner,
		Difficulty = current.Difficulty,
		TeamSize = current.TeamSize,
		Participants = roster,
		Orbs = table.clone(current.Orbs),
		RoundStartedAt = current.RoundStartedAt,
		Storm = if vsPhase == "Fighting" and storm then storm else nil,
		OrbSpawnsAt = if vsPhase == "Fighting" and storm then ArenaEventService.OrbSpawnsAt else 0,
		Orb = orb,
		Spectators = spectatorIds(),
	}
end

-- The scoreboard alone (the once-a-second "MatchStats"): the round, the phase and each participant's identity
-- and stats, in roster order.
local function vsStatsData()
	local current = vs
	if not current then
		return {}
	end
	local roster = {}
	for _, p in current.Participants do
		table.insert(roster, {
			Name = p.Name,
			TeamId = p.TeamId,
			Slot = p.Slot,
			ChampionId = p.ChampionId,
			IsBot = p.IsBot,
			UserId = p.UserId,
			Alive = p.Alive,
			Stats = participantStats(p),
		})
	end
	return { Mode = "VsAI", Round = current.Round, Phase = vsPhase, Participants = roster, Spectators = spectatorIds() }
end

local function vsBroadcast()
	if vs then
		vsSend("MatchState", vsStateData())
	end
end

local function setVsPhase(newPhase: string, duration: number, onExpire: (() -> ())?)
	vsGeneration += 1
	vsPhase = newPhase
	vsEndsAt = if duration > 0 then now() + duration else 0
	if onExpire and duration > 0 then
		local generation = vsGeneration
		task.delay(duration, function()
			if generation == vsGeneration then
				onExpire()
			end
		end)
	end
	vsBroadcast()
end

local function vsFreezeAllLiving(duration: number)
	if not vs then
		return
	end
	for _, p in vs.Participants do
		if p.Model and CombatService.IsAlive(p.Model) then
			freeze(p.Model, duration, 0)
		end
	end
end

-- The round's fighters, for the storm and the orb's reward.
local function vsRoundCombatants(): { Model }
	local list = {}
	if vs then
		for _, p in vs.Participants do
			if p.Model and p.Model.Parent then
				table.insert(list, p.Model)
			end
		end
	end
	return list
end

local function clearVsArena()
	ArenaEventService.StopRound()
	ProjectileService.CancelAll()
	local intel = botIntel()
	if intel and type(intel.Clear) == "function" then
		intel.Clear()
	end
	if not vs then
		return
	end
	local bots = botService()
	for _, p in vs.Participants do
		local model = p.Model
		if model and p.IsBot then
			if bots and type(bots.Remove) == "function" then
				bots.Remove(model)
			end
			SummonService.Despawn(model)
		end
		-- a player's body stays until the next round's LoadCharacter (or the lobby) replaces it
		p.Model = nil
	end
end

-- A champion for `lane` not already `taken` on the team (BotService.PickChampion when the bots are in).
local function pickChampion(lane: string, taken: { [string]: boolean }): string
	local bots = botService()
	if bots and type(bots.PickChampion) == "function" then
		return bots.PickChampion(lane, taken)
	end
	local pool = Config.Bots.Lanes[lane] or Config.Bots.Lanes.Melee
	local free = {}
	for _, id in pool do
		if not taken[id] and ChampionDefinitions[id] then
			table.insert(free, id)
		end
	end
	local from = if #free > 0 then free else pool
	return from[vsRandom:NextInteger(1, #from)]
end

-- A bot's body at its spawn, driven by BotService; without BotService (not ported yet) a standing figure in
-- the champion's look, so the match flow can still be played through.
local function spawnVsBot(p: VsParticipant, position: Vector3, facing: Vector3): Model
	local bots = botService()
	if bots and type(bots.Spawn) == "function" then
		return bots.Spawn(p.Name, p.TeamId, p.ChampionId, p.Difficulty, position, facing)
	end
	local model = SummonService.Spawn({
		Name = p.Name,
		TeamId = p.TeamId,
		ChampionId = p.ChampionId,
		Position = position,
		Facing = facing,
		Wounds = true,
		Figure = true,
	})
	model:SetAttribute("IsBot", true)
	return model
end

-- Takes a spectator's body away (they watch from the camera alone) and keeps the arena streamed in for them.
local function removeBody(player: Player)
	local character = player.Character
	player.Character = nil
	if character then
		SummonService.Despawn(character)
	end
	local events = workspace:FindFirstChild("ArenaEvents")
	local dais = events and events:FindFirstChild("OrbDais")
	if dais then
		player.ReplicationFocus = dais :: BasePart
	end
end

local vsEndRound: (winner: string) -> ()
local vsClose: (notify: boolean, toLobby: boolean) -> ()

-- A round still going long after the storm has closed (a backstop; the storm normally forces the end):
-- more remaining health (as a fraction of the team's total) wins; equal is a draw.
local function onVsSafetyLimit()
	if not vs then
		return
	end
	local totals = { A = 0, B = 0 }
	for _, p in vs.Participants do
		local model = p.Model
		if p.Alive and model then
			local maxHealth = math.max(model:GetAttribute("MaxHealth") or 1, 1)
			totals[p.TeamId] += (model:GetAttribute("Health") or 0) / maxHealth
		end
	end
	if math.abs(totals.A - totals.B) < 1e-3 then
		vsEndRound("")
	else
		vsEndRound(if totals.A > totals.B then "A" else "B")
	end
end

local function vsBeginFight()
	if not vs then
		return
	end
	vs.RoundStartedAt = now()
	if MatchService.ArenaEventsEnabled then
		ArenaEventService.StartRound(vs.RoundStartedAt, vsRoundCombatants, vsAudience)
	end
	setVsPhase("Fighting", Config.Bots.RoundSafetyLimit, onVsSafetyLimit)
end

local function vsStartRound()
	local current = vs
	if not current then
		return
	end
	clearVsArena()
	current.Round += 1
	current.LastRoundWinner = ""
	current.OrbSpawned = false
	setVsPhase("PreRound", settings.PreRoundDuration, vsBeginFight)
	for _, p in current.Participants do
		p.Alive = true
		table.insert(p.Rounds, blankStats())
		local spawnCFrame = SpawnService.GetSpawnCFrame(p.TeamId, p.Slot, 0)
		if p.IsBot then
			local model = spawnVsBot(p, spawnCFrame.Position, spawnCFrame.LookVector)
			p.Model = model
			freeze(model, settings.PreRoundDuration, settings.SpawnProtection)
		else
			local player = p.Player :: Player
			TeamService.Set(player, p.TeamId, p.Slot)
			player:SetAttribute("ChampionId", p.ChampionId)
			-- LoadCharacter yields; MatchCharacterReady records the body and applies the freeze.
			task.spawn(function()
				if player.Parent then
					player:LoadCharacter()
				end
			end)
		end
	end
	vsBroadcast()
end

local function vsCheckRoundEnd()
	if not vs or vsPhase ~= "Fighting" then
		return
	end
	local alive = { A = 0, B = 0 }
	for _, p in vs.Participants do
		if p.Alive then
			alive[p.TeamId] += 1
		end
	end
	if alive.A == 0 and alive.B == 0 then
		vsEndRound("")
	elseif alive.A == 0 then
		vsEndRound("B")
	elseif alive.B == 0 then
		vsEndRound("A")
	end
end

local function vsEndMatch(winner: string)
	local current = vs
	if not current then
		return
	end
	current.Winner = winner
	ProjectileService.CancelAll()
	vsFreezeAllLiving(settings.ResultsDuration + 1)
	setVsPhase("MatchEnd", settings.ResultsDuration, function()
		vsClose(true, true)
	end)
end

vsEndRound = function(winner: string)
	local current = vs
	if not current then
		return
	end
	current.LastRoundWinner = if winner ~= "" then winner else "Draw"
	table.insert(current.RoundDurations, now() - current.RoundStartedAt)
	if winner ~= "" then
		current.Score[winner] += 1
	end
	ArenaEventService.StopRound()
	ProjectileService.CancelAll()
	vsFreezeAllLiving(settings.RoundEndDuration + 1)
	if winner ~= "" and current.Score[winner] >= current.RoundsToWin then
		setVsPhase("RoundEnd", settings.RoundEndDuration, function()
			vsEndMatch(winner)
		end)
	else
		setVsPhase("RoundEnd", settings.RoundEndDuration, vsStartRound)
	end
end

-- humans: { { Player, ChampionId, TeamId } }; preset: champion ids per team for the bot slots (missing slots
-- get lane picks); spectators: players watching without a body.
local function vsBegin(humans: { any }, preset: { [string]: { string } }, teamSize: number, difficulty: string, roundsToWin: number?, spectators: { Player }?)
	if not Config.Bots.Difficulties[difficulty] then
		difficulty = Config.Bots.DefaultDifficulty
	end
	local participants: { VsParticipant } = {}
	local slots = { A = 0, B = 0 }
	local function add(player: Player?, name: string, teamId: string, championId: string, isBot: boolean)
		slots[teamId] += 1
		table.insert(participants, {
			Player = player,
			UserId = if player then player.UserId else nil,
			Name = name,
			TeamId = teamId,
			Slot = slots[teamId],
			ChampionId = championId,
			IsBot = isBot,
			Difficulty = difficulty,
			Model = nil,
			Alive = true,
			Damage = 0,
			Kills = 0,
			Rounds = {},
		})
	end
	for _, human in humans do
		add(human.Player, human.Player.DisplayName, human.TeamId, human.ChampionId, false)
	end
	for _, teamId in TEAM_IDS do
		local covered, taken = {}, {}
		for _, p in participants do
			if p.TeamId == teamId then
				local champion = ChampionDefinitions[p.ChampionId]
				covered[champion and champion.Lane or ""] = true
				taken[p.ChampionId] = true
			end
		end
		local lanes = {}
		for _, lane in LANES do
			if not covered[lane] then
				table.insert(lanes, lane)
			end
		end
		local picks = table.clone(preset[teamId] or {})
		while slots[teamId] < teamSize do
			local championId: string
			if #picks > 0 then
				championId = table.remove(picks, 1) :: string
				local champion = ChampionDefinitions[championId]
				local at = table.find(lanes, champion and champion.Lane or "")
				if at then
					table.remove(lanes, at)
				end
			else
				local lane = if #lanes > 0 then table.remove(lanes, 1) :: string else LANES[vsRandom:NextInteger(1, #LANES)]
				championId = pickChampion(lane, taken)
			end
			taken[championId] = true
			local champion = ChampionDefinitions[championId]
			add(nil, `{if champion then champion.DisplayName else championId} (AI)`, teamId, championId, true)
		end
	end
	local this = {
		Participants = participants,
		TeamSize = teamSize,
		Difficulty = difficulty,
		Round = 0,
		Score = { A = 0, B = 0 },
		Orbs = { A = 0, B = 0 },
		OrbClaims = {},
		OrbSpawned = false,
		RoundsToWin = if roundsToWin and roundsToWin > 0 then roundsToWin else settings.RoundsToWin,
		Winner = "",
		LastRoundWinner = "",
		RoundStartedAt = 0,
		StartedAt = now(),
		RoundDurations = {},
		Spectators = table.clone(spectators or {}),
	}
	vs = this
	for _, player in this.Spectators do
		TeamService.Clear(player)
		removeBody(player)
	end
	task.spawn(function()
		while vs == this do
			task.wait(STATS_INTERVAL)
			if vs ~= this then
				return
			end
			vsSend("MatchStats", vsStatsData())
		end
	end)
	vsStartRound()
	broadcast() -- the lobby snapshot's ArenaBusy
end

local function arenaFree(): boolean
	return vs == nil and match == nil and phase == Phase.Lobby
end

-- VS AI for one player: their champion on team A, bots everywhere else. False if the arena is busy.
function MatchService.StartVsAI(player: Player, championId: string, difficulty: string, roundsToWin: number?): boolean
	if not arenaFree() then
		return false
	end
	vsBegin({ { Player = player, ChampionId = championId, TeamId = "A" } }, { A = {}, B = {} }, Config.Bots.VsAITeamSize, difficulty, roundsToWin)
	return true
end

-- Spectate AI: an all-AI match (each side one random champion per lane, at `difficulty`) watched by `player`,
-- who has no body (MatchState.Spectators lists them; the client follows a fighter). False if the arena is busy.
function MatchService.StartSpectate(player: Player, difficulty: string, roundsToWin: number?): boolean
	if not arenaFree() then
		return false
	end
	vsBegin({}, { A = {}, B = {} }, Config.Bots.VsAITeamSize, difficulty, roundsToWin, { player })
	return true
end

-- An all-AI match nobody watches (tests): `teamA` / `teamB` are champion ids (missing slots get lane picks).
function MatchService.StartAllAI(teamA: { string }, teamB: { string }, difficulty: string, roundsToWin: number?): boolean
	if not arenaFree() then
		return false
	end
	vsBegin({}, { A = teamA, B = teamB }, Config.Bots.VsAITeamSize, difficulty, roundsToWin or 1)
	return true
end

-- Clears the arena and ends the match (the results timer, a leave, or a rematch). Its players hear
-- "MatchClosed" unless `notify` is false (a rematch follows at once); `toLobby` sends them back to the lobby
-- (a fresh lobby character, the main menu over it).
vsClose = function(notify: boolean, toLobby: boolean)
	if not vs then
		return
	end
	local audience = vsAudience()
	clearVsArena()
	vs = nil
	vsGeneration += 1
	vsPhase = "None"
	vsEndsAt = 0
	for _, player in audience do
		TeamService.Clear(player)
		player.ReplicationFocus = nil
		if notify then
			MatchEvent:FireClient(player, "MatchClosed", {})
		end
		if toLobby then
			sendToLobby(player)
		end
	end
	evaluateLobby()
end

-- Plays the same line-up again (the results screen's PLAY AGAIN / WATCH AGAIN), new bots and all.
local function vsRematch(player: Player)
	if not vs or vsPhase ~= "MatchEnd" then
		return
	end
	local difficulty, toWin = vs.Difficulty, vs.RoundsToWin
	if isSpectator(player) then
		vsClose(false, false)
		if not MatchService.StartSpectate(player, difficulty, toWin) then -- fresh random line-ups
			MatchEvent:FireClient(player, "MatchClosed", {})
			MatchEvent:FireClient(player, "Notice", { Text = BUSY_NOTICE })
			sendToLobby(player)
		end
		return
	end
	local p = vsParticipantOf(player)
	if not p then
		return
	end
	local championId = p.ChampionId
	vsClose(false, false)
	if not MatchService.StartVsAI(player, championId, difficulty, toWin) then
		-- a ranked match took the arena in between: back to the menu
		MatchEvent:FireClient(player, "MatchClosed", {})
		MatchEvent:FireClient(player, "Notice", { Text = BUSY_NOTICE })
		sendToLobby(player)
	end
end

-- The player (or the spectator) leaves: the match is abandoned (bots alone don't play on).
local function vsLeave(player: Player, toLobby: boolean)
	if vsParticipantOf(player) or isSpectator(player) then
		vsClose(true, toLobby)
	end
end

-- Testing (the ArenaSkip debug command): jumps the running round's clock forward by `seconds`; the storm
-- follows and an orb due by then is spawned afresh.
function MatchService.DebugSkipRoundClock(seconds: number)
	if not vs or vsPhase ~= "Fighting" or not MatchService.ArenaEventsEnabled then
		return
	end
	vs.RoundStartedAt -= seconds
	ArenaEventService.StartRound(vs.RoundStartedAt, vsRoundCombatants, vsAudience)
	vsBroadcast()
end

-- Scoreboard stats (CombatService.StatListeners) for this round of the participant behind `source`.
-- Damage is effective damage to enemy fighters (the centre orb counts separately as Objective).
local function onVsStat(source: Model, stat: string, amount: number, _target: Model?)
	local p = vsParticipantOfModel(source)
	if not p or #p.Rounds == 0 then
		return
	end
	local roundStats = p.Rounds[#p.Rounds]
	roundStats[stat] = (roundStats[stat] or 0) + amount
	if stat == "Damage" then
		p.Damage += amount
	end
end

local function onVsDied(model: Model, killer: Model?)
	local p = vsParticipantOfModel(model)
	if not p or not p.Alive then
		return
	end
	p.Alive = false
	local k = vsParticipantOfModel(killer)
	if k and k ~= p then
		k.Kills += 1
	end
	vsBroadcast()
	-- deferred so simultaneous deaths in the same frame resolve as a draw
	task.defer(vsCheckRoundEnd)
end

-- The centre orb was destroyed: its team's tally (the reward itself is ArenaEventService's).
local function onOrbClaimed(teamId: string)
	if not vs or vsPhase ~= "Fighting" then
		return
	end
	if vs.Orbs[teamId] then
		vs.Orbs[teamId] += 1
	end
	table.insert(vs.OrbClaims, { TeamId = teamId, Round = vs.Round, At = now() - vs.RoundStartedAt })
	vsBroadcast()
end

-- The orb appeared or went.
local function onArenaChanged()
	if not vs then
		return
	end
	if ArenaEventService.LiveOrb() then
		vs.OrbSpawned = true
	end
	vsBroadcast()
end

-- The match so far (tests): the MatchState plus round durations, orb claims and the elapsed time.
function MatchService.GetVsResult()
	if not vs then
		return {}
	end
	local data = vsStateData()
	data.RoundDurations = table.clone(vs.RoundDurations)
	data.OrbClaims = table.clone(vs.OrbClaims)
	data.OrbSpawned = vs.OrbSpawned
	data.Duration = now() - vs.StartedAt
	return data
end

function MatchService.IsVsActive(): boolean
	return vs ~= nil
end

function MatchService.GetVsPhase(): string
	return vsPhase
end

-- Whether `player` is in a ranked match or a VS AI / Spectate AI match (TrialService won't start a run for them).
function MatchService.IsPlayerBusy(player: Player): boolean
	return participantOf(player) ~= nil or vsParticipantOf(player) ~= nil or isSpectator(player)
end

-- Drops a player's lobby readiness (TrialService, as they start a run).
function MatchService.ClearReady(player: Player)
	local entry = lobby[player]
	if entry and entry.Ready then
		entry.Ready = false
		evaluateLobby()
	end
end

-- Readies (or unreadies) a lobby player for ranked from another service (Pantheon Online's Coliseum NPC,
-- Online/DuelService), with the SetReady lobby action's checks. `modeId` (a Config.Match.QueueModes entry) picks the
-- queue; nil keeps the player's current one. True when the readiness was set.
function MatchService.SetReady(player: Player, ready: boolean, modeId: string?): boolean
	local entry = lobby[player]
	if not entry or participantOf(player) or vsParticipantOf(player) or isSpectator(player)
		or PracticeService.IsPracticing(player) or player:GetAttribute("InTrial") or player:GetAttribute("InWorld")
	then
		return false
	end
	local chosen = queueMode(modeId)
	if chosen then
		entry.Mode = chosen
		player:SetAttribute("QueueMode", chosen)
	end
	entry.Ready = ready == true
	entry.ReadyAt = os.clock()
	evaluateLobby()
	return true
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
	if player:GetAttribute("InTrial") or player:GetAttribute("InWorld") then
		return -- in a Trials run / the Online world: TrialService / WorldService own their body until they leave it
	end
	local participant = participantOf(player)
	local inVs = vsParticipantOf(player) ~= nil or isSpectator(player)

	if action == "SelectChampion" then
		local champion = typeof(value) == "string" and ChampionDefinitions[value]
		if not champion or not champion.Playable or (participant and ACTIVE_PHASES[phase]) or inVs then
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
		if typeof(value) ~= "boolean" or not entry or participant or inVs or PracticeService.IsPracticing(player) then
			return
		end
		entry.Ready = value
		entry.ReadyAt = os.clock()
		evaluateLobby()
	elseif action == "SetQueueMode" then
		-- value: a Config.Match.QueueModes id; the player's readiness carries over to the new queue
		local entry = lobby[player]
		local chosen = queueMode(value)
		if not entry or not chosen or participant or inVs then
			return
		end
		entry.Mode = chosen
		entry.ReadyAt = os.clock()
		player:SetAttribute("QueueMode", chosen)
		evaluateLobby()
	elseif action == "Rematch" then
		if inVs then
			vsRematch(player)
		elseif match and phase == Phase.MatchEnd and participant then
			match.RematchVotes[player] = true
			checkRematch()
		end
	elseif action == "EnterPractice" then
		local entry = lobby[player]
		if inVs then
			vsLeave(player, false)
		end
		if entry and not participant then
			entry.Ready = false
			PracticeService.Enter(player)
			evaluateLobby()
		end
	elseif action == "LeavePractice" then
		PracticeService.Leave(player)
	elseif action == "PlayVsAI" then
		-- value: { ChampionId, Difficulty } (a bare champion id also works)
		local championId = if typeof(value) == "table" then value.ChampionId elseif typeof(value) == "string" then value else championOf(player)
		local difficulty = if typeof(value) == "table" and typeof(value.Difficulty) == "string" then value.Difficulty else Config.Bots.DefaultDifficulty
		local champion = typeof(championId) == "string" and ChampionDefinitions[championId]
		if not champion or not champion.Playable or participant or inVs then
			return
		end
		if not arenaFree() then
			MatchEvent:FireClient(player, "Notice", { Text = BUSY_NOTICE })
			return
		end
		local entry = lobby[player]
		if entry then
			entry.Ready = false
		end
		player:SetAttribute("ChampionId", championId)
		PracticeService.Leave(player, false)
		MatchService.StartVsAI(player, championId, difficulty)
	elseif action == "SpectateAI" then
		-- value: the AI difficulty
		if participant or inVs then
			return
		end
		if not arenaFree() then
			MatchEvent:FireClient(player, "Notice", { Text = BUSY_NOTICE })
			return
		end
		local entry = lobby[player]
		if entry then
			entry.Ready = false
		end
		PracticeService.Leave(player, false)
		MatchService.StartSpectate(player, if typeof(value) == "string" then value else Config.Bots.DefaultDifficulty)
	elseif action == "LeaveMatch" then
		vsLeave(player, true)
	elseif action == "ReturnToLobby" then
		if inVs then
			vsLeave(player, true)
		elseif match and phase == Phase.MatchEnd and participant then
			participant.Left = true
			match.RematchVotes[player] = nil
			sendToLobby(player)
			broadcast()
		end
	end
end

local function onPlayerAdded(player: Player)
	lobby[player] = { Ready = false, ReadyAt = 0, Mode = DEFAULT_MODE }
	player:SetAttribute("QueueMode", DEFAULT_MODE)
	sendToLobby(player)
	broadcast()
end

local function onPlayerRemoving(player: Player)
	lobby[player] = nil
	actionBuckets[player] = nil
	if vsParticipantOf(player) or isSpectator(player) then
		vsClose(false, false)
	end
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
			RatingService.ApplyLeaverPenalty(player, RatingService.AverageRating(opponents, match.Mode), match.Mode)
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
		local vsParticipant = vsParticipantOf(player)
		if vsParticipant then
			vsParticipant.Model = character
			if vsPhase == "PreRound" then
				freeze(character, math.max(vsEndsAt - now(), 0), settings.SpawnProtection)
			end
			vsBroadcast()
			return
		end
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

	CombatService.Died:Connect(function(model, killer)
		onVsDied(model, killer)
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

	table.insert(CombatService.StatListeners, onVsStat)
	table.insert(ArenaEventService.ClaimedListeners, onOrbClaimed)
	table.insert(ArenaEventService.ChangedListeners, onArenaChanged)

	LobbyAction.OnServerEvent:Connect(RemoteGuard.Wrap("LobbyAction", onLobbyAction))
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
		local current = match or vs
		if not current then
			return "no match"
		end
		local killed = 0
		for _, participant in current.Participants do
			if participant.TeamId == teamId and participant.Model and CombatService.IsAlive(participant.Model) then
				CombatService.Kill(participant.Model, nil)
				killed += 1
			end
		end
		return killed
	end)

	-- VS AI testing: starts a VS AI match for a player (default: the first one in the server).
	local function findPlayer(name: string?): Player?
		if typeof(name) == "string" and name ~= "" then
			return Players:FindFirstChild(name) :: Player?
		end
		return Players:GetPlayers()[1]
	end
	TrainingService.RegisterDebugCommand("VsAI", function(playerName: string?, championId: string?, difficulty: string?, roundsToWin: number?)
		local target = findPlayer(playerName)
		if not target then
			return "no player"
		end
		local id = if typeof(championId) == "string" and ChampionDefinitions[championId] then championId else championOf(target)
		PracticeService.Leave(target, false)
		target:SetAttribute("ChampionId", id)
		return MatchService.StartVsAI(target, id, difficulty or Config.Bots.DefaultDifficulty, roundsToWin)
	end)
	TrainingService.RegisterDebugCommand("SpectateAI", function(playerName: string?, difficulty: string?, roundsToWin: number?)
		local target = findPlayer(playerName)
		if not target then
			return "no player"
		end
		PracticeService.Leave(target, false)
		return MatchService.StartSpectate(target, difficulty or Config.Bots.DefaultDifficulty, roundsToWin)
	end)
	TrainingService.RegisterDebugCommand("AllAI", function(teamA: { string }?, teamB: { string }?, difficulty: string?, roundsToWin: number?)
		return MatchService.StartAllAI(teamA or {}, teamB or {}, difficulty or Config.Bots.DefaultDifficulty, roundsToWin)
	end)
	TrainingService.RegisterDebugCommand("VsState", function()
		return MatchService.GetVsResult()
	end)
	TrainingService.RegisterDebugCommand("VsClose", function()
		vsClose(true, true)
		return true
	end)
	-- Jumps the VS AI round clock forward (the storm follows; an orb due by then spawns).
	TrainingService.RegisterDebugCommand("ArenaSkip", function(seconds: number?)
		MatchService.DebugSkipRoundClock(seconds or 30)
		return true
	end)
end

return MatchService
