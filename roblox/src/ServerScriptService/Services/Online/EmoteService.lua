-- Pantheon Online emotes (ONLINE.md "Wave 3", stream A). Sets the player attribute `Emote` (an id from
-- Shared/Online/Emotes) that every client's HeroAnimator plays on that player's hero, and clears it after the
-- emote's Duration.
--
-- OnlineAction ("Emote", id): id must be in Emotes.Defs, or "" to stop the current emote. Rejected while the player
-- has no living character, is Mounted, or within Emotes.Cooldown seconds of their last emote (on top of OnlineNet's
-- per-player action bucket). The attribute is also cleared when the character respawns or dies.
--
-- API:
--   EmoteService.Start()
--   EmoteService.Play(player, id) -> boolean   (server-side callers, e.g. a quest NPC making players bow)
--   EmoteService.Stop(player)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Emotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Emotes"))
local OnlineNet = require(script.Parent:WaitForChild("OnlineNet"))

local EmoteService = {}

local ATTRIBUTE = "Emote"

local lastAt: { [Player]: number } = {}
local tokens: { [Player]: number } = {}
local started = false

local function livingCharacter(player: Player): Model?
	local character = player.Character
	if not character or not character.Parent then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then
		return nil
	end
	local health = character:GetAttribute("Health")
	if typeof(health) == "number" and health <= 0 then
		return nil
	end
	if character:GetAttribute("Dead") == true or character:GetAttribute("Downed") == true then
		return nil
	end
	return character
end

function EmoteService.Stop(player: Player)
	tokens[player] = (tokens[player] or 0) + 1
	if player:GetAttribute(ATTRIBUTE) ~= nil then
		player:SetAttribute(ATTRIBUTE, nil)
	end
end

function EmoteService.Play(player: Player, id: string): boolean
	local def = Emotes.Defs[id]
	if not def or not livingCharacter(player) or player:GetAttribute("Mounted") == true then
		return false
	end
	local token = (tokens[player] or 0) + 1
	tokens[player] = token
	-- re-sending the same emote restarts it: clear first so every client sees a change
	if player:GetAttribute(ATTRIBUTE) == id then
		player:SetAttribute(ATTRIBUTE, nil)
	end
	player:SetAttribute(ATTRIBUTE, id)
	task.delay(def.Duration, function()
		if tokens[player] == token and player.Parent then
			player:SetAttribute(ATTRIBUTE, nil)
		end
	end)
	return true
end

local function onEmote(player: Player, id: any)
	if id == "" or id == nil then
		EmoteService.Stop(player)
		return
	end
	if not Emotes.Valid(id) then
		return
	end
	local now = os.clock()
	if now - (lastAt[player] or -math.huge) < Emotes.Cooldown then
		return
	end
	lastAt[player] = now
	EmoteService.Play(player, id)
end

local function watch(player: Player)
	player.CharacterAdded:Connect(function(character)
		EmoteService.Stop(player)
		local humanoid = character:WaitForChild("Humanoid", 10)
		if humanoid and humanoid:IsA("Humanoid") then
			humanoid.Died:Connect(function()
				if player.Character == character then
					EmoteService.Stop(player)
				end
			end)
		end
	end)
	player:GetAttributeChangedSignal("Mounted"):Connect(function()
		if player:GetAttribute("Mounted") == true then
			EmoteService.Stop(player)
		end
	end)
end

function EmoteService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.On("Emote", onEmote)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(player)
		lastAt[player] = nil
		tokens[player] = nil
	end)
end

return EmoteService
