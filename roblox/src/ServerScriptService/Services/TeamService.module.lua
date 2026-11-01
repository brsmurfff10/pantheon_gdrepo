--!strict
-- Tracks which team and spawn slot each player occupies in the current match.
-- MatchService decides assignments; other services read them.

local Players = game:GetService("Players")

export type Membership = { TeamId: string, Slot: number }

local TeamService = {}

TeamService.TeamIds = table.freeze({ "A", "B" })

local memberships: { [Player]: Membership } = {}

function TeamService.Set(player: Player, teamId: string, slot: number)
	memberships[player] = table.freeze({ TeamId = teamId, Slot = slot })
	player:SetAttribute("MatchTeam", teamId)
end

function TeamService.Clear(player: Player)
	memberships[player] = nil
	player:SetAttribute("MatchTeam", nil)
end

function TeamService.Get(player: Player): Membership?
	return memberships[player]
end

function TeamService.Start()
	Players.PlayerRemoving:Connect(function(player)
		memberships[player] = nil
	end)
end

return TeamService
