-- Non-player combatants that abilities and round events bring into the arena: Skadi's Frost Sentinel
-- (SkadiOwl), Tamamo's Mirror Fox (TamamoClone), the centre orb (CenterOrb). They are ordinary
-- combatants (CombatService.Register), so damage, team and status rules apply to them as to anyone; the
-- caller marks what they are with attributes (Summon / SummonOwner, Decoy, Objective) right after Spawn.
-- (The Godot build's server.spawn_combatant / server.despawn.)
--
-- Bodies: a champion whose Role is "Summon" or "Objective" gets no figure, only an invisible anchored
-- HumanoidRootPart (its client FX draw it from the model's attributes); any other champion (a decoy) gets
-- a humanoid figure in that champion's look, like TrainingService's dummies, which the server moves.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local ProjectileService = require(script.Parent.ProjectileService)
local MovementValidationService = require(script.Parent.MovementValidationService)
local AppearanceService = require(script.Parent.AppearanceService)

local SummonService = {}

export type SpawnInfo = {
	Name: string, -- the model's name (shown nowhere by default; a decoy should copy its caster's)
	TeamId: string,
	ChampionId: string, -- ChampionDefinitions id
	Position: Vector3, -- where it stands (planar; the floor height is taken from Config.Arena)
	Facing: Vector3?, -- planar look direction (default -Z)
	MaxHealth: number?, -- default: the champion's MaxHealth
	Wounds: boolean?, -- default false
	MoveSpeed: number?, -- base move speed; default: the champion's MoveSpeed
	Height: number?, -- figureless bodies only: root height above the floor (default 3, projectile height)
	Figure: boolean?, -- override whether it gets a humanoid figure (default: by the champion's Role)
}

local TEAM_COLORS = {
	A = Color3.fromRGB(70, 140, 220),
	B = Color3.fromRGB(220, 110, 60),
}

local function getFolder(): Folder
	local folder = workspace:FindFirstChild("Summons")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Summons"
		folder.Parent = workspace
	end
	return folder :: Folder
end

-- An invisible anchored root and a Humanoid: what CombatService needs of a body, and nothing to see.
local function buildMarker(info: SpawnInfo, facing: Vector3): Model
	local model = Instance.new("Model")
	model.Name = info.Name
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 2, 1)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanTouch = false
	root.CanQuery = false
	root.CastShadow = false
	local position = Vector3.new(info.Position.X, Config.Arena.FloorY + (info.Height or 3), info.Position.Z)
	root.CFrame = CFrame.lookAt(position, position + facing)
	root.Parent = model
	model.PrimaryPart = root
	local humanoid = Instance.new("Humanoid")
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.Parent = model
	return model
end

-- A humanoid figure in the champion's look (a decoy), standing on the floor.
local function buildFigure(info: SpawnInfo, champion, facing: Vector3): Model
	local description = Instance.new("HumanoidDescription")
	local color = TEAM_COLORS[info.TeamId] or Color3.fromRGB(200, 200, 205)
	description.HeadColor = Color3.fromRGB(200, 200, 205)
	description.TorsoColor = color
	description.LeftArmColor = color
	description.RightArmColor = color
	description.LeftLegColor = Color3.fromRGB(60, 60, 70)
	description.RightLegColor = Color3.fromRGB(60, 60, 70)
	local model = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	model.Name = info.Name
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	-- Arena combatants never trip or ragdoll; knockback is applied explicitly by abilities.
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid.AutoRotate = true
	local height = Config.Arena.FloorY + humanoid.HipHeight + root.Size.Y / 2
	local position = Vector3.new(info.Position.X, height, info.Position.Z)
	model:PivotTo(CFrame.lookAt(position, position + facing))
	AppearanceService.Apply(model, champion)
	return model
end

-- Spawns, places and registers a non-player combatant. Returns its model (already in Workspace.Summons).
function SummonService.Spawn(info: SpawnInfo): Model
	local champion = ChampionDefinitions[info.ChampionId]
	assert(champion, `Unknown champion {info.ChampionId}`)
	local facing = if info.Facing and Vector3.new(info.Facing.X, 0, info.Facing.Z).Magnitude > 0.01
		then Vector3.new(info.Facing.X, 0, info.Facing.Z).Unit
		else -Vector3.zAxis
	local figure = info.Figure
	if figure == nil then
		figure = champion.Role ~= "Summon" and champion.Role ~= "Objective"
	end
	local model = if figure then buildFigure(info, champion, facing) else buildMarker(info, facing)
	model.Parent = getFolder()
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	if not root.Anchored then
		root:SetNetworkOwner(nil)
	end
	CombatService.Register(model, {
		TeamId = info.TeamId,
		ChampionId = info.ChampionId,
		MaxHealth = info.MaxHealth or champion.MaxHealth,
		Wounds = info.Wounds == true,
	})
	CharacterStateService.SetBaseMoveSpeed(model, info.MoveSpeed or champion.MoveSpeed or 0)
	return model
end

-- Removes a combatant spawned here (or any non-player body): its projectiles end and the model goes.
-- It is not killed (no Death event); kill it first through CombatService if it should die.
function SummonService.Despawn(model: Model?)
	if not model or not model.Parent then
		return
	end
	ProjectileService.CancelOwnedBy(model)
	if MovementValidationService.IsTracked(model) then
		MovementValidationService.Untrack(model)
	end
	model:Destroy()
end

return SummonService
