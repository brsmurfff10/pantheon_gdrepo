-- Client mirror of match/lobby state, ranked profile and leaderboard, plus lobby actions.
-- The server is authoritative; this module only caches what it broadcasts.
-- Also the VS AI / Spectate AI match this client takes part in (MatchService's "MatchState" / "MatchStats" /
-- "MatchClosed", sent only to that match's player and spectators) and server notices ("Notice" { Text }).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MatchEvent = Remotes:WaitForChild("MatchEvent")
local LobbyAction = Remotes:WaitForChild("LobbyAction")

local MatchController = {}
MatchController.StateChanged = Signal.new() -- (state)
MatchController.LeaderboardChanged = Signal.new() -- (entries)
MatchController.ProfileChanged = Signal.new() -- (profile)
MatchController.VsStateChanged = Signal.new() -- (state): a VS AI MatchState
MatchController.VsStatsChanged = Signal.new() -- (stats): the once-a-second MatchStats
MatchController.VsClosed = Signal.new() -- (): the VS AI match ended (back to the menu)
MatchController.Notice = Signal.new() -- (text)

local player = Players.LocalPlayer
local state = nil
local leaderboard = {}
local profile = nil
local vsState = nil

function MatchController.GetState()
	return state
end

function MatchController.GetLeaderboard()
	return leaderboard
end

function MatchController.GetProfile()
	return profile
end

function MatchController.Send(action: string, value: any)
	LobbyAction:FireServer(action, value)
end

-- The local player's team id and roster entry in the current match, or nil.
function MatchController.GetMyTeam(): (string?, any)
	local match = state and state.Match
	if not match then
		return nil, nil
	end
	for teamId, members in match.Teams do
		for _, member in members do
			if member.UserId == player.UserId then
				return teamId, member
			end
		end
	end
	return nil, nil
end

-- The running VS AI match's latest MatchState (nil when this client is in none).
function MatchController.GetVsState()
	return vsState
end

-- True while this client plays or watches a VS AI / Spectate AI match.
function MatchController.InVsMatch(): boolean
	return vsState ~= nil
end

-- True while this client watches a Spectate AI match (no body).
function MatchController.IsSpectating(): boolean
	return vsState ~= nil and type(vsState.Spectators) == "table" and table.find(vsState.Spectators, player.UserId) ~= nil
end

-- The local player's VS AI roster entry, or nil (a spectator, or no match).
function MatchController.GetVsParticipant(): any
	if not vsState then
		return nil
	end
	for _, p in vsState.Participants or {} do
		if not p.IsBot and p.UserId == player.UserId then
			return p
		end
	end
	return nil
end

-- The team the VS AI match is seen as: the local player's, else "A" (a spectator sees A blue, B red).
function MatchController.GetVsTeam(): string
	local p = MatchController.GetVsParticipant()
	return if p then p.TeamId else "A"
end

-- True while the local player is taking part in the current match (not after returning to lobby).
function MatchController.IsInMatch(): boolean
	local _, member = MatchController.GetMyTeam()
	return member ~= nil and member.Connected
end

function MatchController.Start()
	MatchEvent.OnClientEvent:Connect(function(kind: string, data)
		if kind == "State" then
			state = data
			MatchController.StateChanged:Fire(state)
		elseif kind == "Leaderboard" then
			leaderboard = data
			MatchController.LeaderboardChanged:Fire(leaderboard)
		elseif kind == "Profile" then
			profile = data
			MatchController.ProfileChanged:Fire(profile)
		elseif kind == "MatchState" then
			vsState = data
			MatchController.VsStateChanged:Fire(data)
		elseif kind == "MatchStats" then
			if vsState then
				MatchController.VsStatsChanged:Fire(data)
			end
		elseif kind == "MatchClosed" then
			vsState = nil
			MatchController.VsClosed:Fire()
		elseif kind == "Notice" then
			MatchController.Notice:Fire(if type(data) == "table" then tostring(data.Text or "") else tostring(data))
		end
	end)
end

return MatchController
