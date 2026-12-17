-- Client mirror of match/lobby state, ranked profile and leaderboard, plus lobby actions.
-- The server is authoritative; this module only caches what it broadcasts.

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

local player = Players.LocalPlayer
local state = nil
local leaderboard = {}
local profile = nil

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
		end
	end)
end

return MatchController
