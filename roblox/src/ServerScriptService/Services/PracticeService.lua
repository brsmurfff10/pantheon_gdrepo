--!strict
-- Practice mode: a player who enters it leaves the lobby for the practice range (Config.Practice),
-- where they fight as their selected champion on team A against TrainingService's dummies. The
-- dummies exist only while someone is practising. A fallen player respawns in the range.
-- MatchService routes the EnterPractice / LeavePractice lobby actions here; CharacterService asks
-- IsPracticing when placing a character. The player attribute "Practicing" mirrors it to clients.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatService = require(script.Parent.CombatService)
local TrainingService = require(script.Parent.TrainingService)

local PracticeService = {}

local practicing: { [Player]: boolean } = {}

local function release(player: Player)
	practicing[player] = nil
	player:SetAttribute("Practicing", nil)
	if next(practicing) == nil then
		TrainingService.StopPractice()
	end
end

function PracticeService.IsPracticing(player: Player): boolean
	return practicing[player] == true
end

function PracticeService.Enter(player: Player)
	if practicing[player] then
		return
	end
	practicing[player] = true
	player:SetAttribute("Practicing", true)
	TrainingService.StartPractice()
	player:LoadCharacter()
end

-- Back to the lobby. `respawn` false skips the lobby character (MatchService's VS AI loads its own).
function PracticeService.Leave(player: Player, respawn: boolean?)
	if not practicing[player] then
		return
	end
	release(player)
	if player.Parent and respawn ~= false then
		player:LoadCharacter()
	end
end

-- Respawns a practising player in the range (after a champion change).
function PracticeService.Respawn(player: Player)
	if practicing[player] then
		player:LoadCharacter()
	end
end

function PracticeService.Start()
	CombatService.Died:Connect(function(model)
		local player = Players:GetPlayerFromCharacter(model)
		if player and practicing[player] then
			task.delay(Config.Practice.RespawnDelay, function()
				if practicing[player] and player.Character == model then
					player:LoadCharacter()
				end
			end)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		if practicing[player] then
			release(player)
		end
	end)
end

return PracticeService
