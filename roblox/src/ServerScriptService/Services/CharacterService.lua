--!strict
-- Configures every spawned character. Common setup: no jumping and cursor-facing orientation
-- (client drives AimAlign.CFrame). Then, by player state:
--   In a match (TeamService membership): champion kit, combat registration, team spawn in the
--     arena, arena-bounded movement validation, then MatchCharacterReady fires.
--   Practising (PracticeService): champion kit and combat registration on team A, practice range
--     spawn and practice-bounded validation.
--   In the lobby: walking only (not a combatant), lobby spawn, lobby-bounded validation, and the
--     selected champion's look as a preview.
-- Characters are only spawned by MatchService (Players.CharacterAutoLoads is off).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local TeamService = require(script.Parent.TeamService)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local CooldownService = require(script.Parent.CooldownService)
local AppearanceService = require(script.Parent.AppearanceService)
local SpawnService = require(script.Parent.SpawnService)
local MovementValidationService = require(script.Parent.MovementValidationService)
local PracticeService = require(script.Parent.PracticeService)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local CharacterService = {}
CharacterService.MatchCharacterReady = Signal.new() -- (player, character)

local function getChampion(player: Player)
	local championId = player:GetAttribute("ChampionId")
	local champion = ChampionDefinitions[championId] or ChampionDefinitions[Config.Combat.DefaultChampion]
	assert(champion, "Default champion is missing")
	return champion
end

-- Avatar assets stream in after CharacterAdded; wait (bounded) so they are stripped rather than
-- re-added after we restyle the character.
local function applyLookWhenLoaded(player: Player, character: Model, champion)
	task.spawn(function()
		local deadline = os.clock() + 5
		while not player:HasAppearanceLoaded() and os.clock() < deadline do
			task.wait(0.1)
		end
		if character.Parent then
			AppearanceService.Apply(character, champion)
		end
	end)
end

local function addAimAlignment(root: BasePart, initialRotation: CFrame)
	local attachment = Instance.new("Attachment")
	attachment.Name = "AimAttachment"
	attachment.Parent = root

	local align = Instance.new("AlignOrientation")
	align.Name = "AimAlign"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false
	align.Responsiveness = Config.Aim.TurnResponsiveness
	align.MaxTorque = math.huge
	align.CFrame = initialRotation
	align.Parent = root
end

local function onCharacterAdded(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart

	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid.AutoRotate = false
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)

	local champion = getChampion(player)
	local rootHeight = humanoid.HipHeight + root.Size.Y / 2
	local membership = TeamService.Get(player)

	if not membership and PracticeService.IsPracticing(player) then
		CombatService.Register(character, {
			TeamId = "A",
			ChampionId = champion.Id,
			MaxHealth = champion.MaxHealth,
			Player = player,
			Wounds = true, -- every player fighter takes wounds (CombatService.Register)
		})
		CharacterStateService.SetBaseMoveSpeed(character, champion.MoveSpeed)
		CooldownService.ResetAll(character, player)
		local spawnCFrame = SpawnService.GetPracticeCFrame(rootHeight)
		addAimAlignment(root, spawnCFrame.Rotation)
		MovementValidationService.Track(character, spawnCFrame, Config.Practice)
		applyLookWhenLoaded(player, character, champion)
		return
	end

	if not membership then
		local spawnCFrame = SpawnService.GetLobbyCFrame(player, rootHeight)
		character:SetAttribute("MoveSpeed", Config.Movement.WalkSpeed)
		humanoid.WalkSpeed = Config.Movement.WalkSpeed
		addAimAlignment(root, spawnCFrame.Rotation)
		MovementValidationService.Track(character, spawnCFrame, Config.Lobby)
		applyLookWhenLoaded(player, character, champion)
		return
	end

	CombatService.Register(character, {
		TeamId = membership.TeamId,
		ChampionId = champion.Id,
		MaxHealth = champion.MaxHealth,
		Player = player,
		Wounds = true,
	})
	CharacterStateService.SetBaseMoveSpeed(character, champion.MoveSpeed)
	CooldownService.ResetAll(character, player)

	local spawnCFrame = SpawnService.GetSpawnCFrame(membership.TeamId, membership.Slot, rootHeight)
	addAimAlignment(root, spawnCFrame.Rotation)
	MovementValidationService.Track(character, spawnCFrame, Config.Arena)
	applyLookWhenLoaded(player, character, champion)
	CharacterService.MatchCharacterReady:Fire(player, character)
end

-- Re-applies the selected champion's look to a lobby character (champion select preview).
function CharacterService.RefreshLobbyLook(player: Player)
	local character = player.Character
	if character and character.Parent and not TeamService.Get(player) then
		AppearanceService.Apply(character, getChampion(player))
	end
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	if player.Character then
		onCharacterAdded(player, player.Character)
	end
end

function CharacterService.Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return CharacterService
