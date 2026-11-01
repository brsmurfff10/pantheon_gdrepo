-- Combatant registry and the single damage/heal/status pipeline every ability goes through.
--
-- Health lives in character attributes (Health, MaxHealth, Shield) rather than Humanoid.Health so
-- shields, immunity and death are fully controlled here. The Humanoid is only killed to trigger the
-- death presentation and Roblox's respawn.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local CharacterStateService = require(script.Parent.CharacterStateService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

local COMBATANT_TAG = "Combatant"

export type Combatant = {
	Model: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	Player: Player?,
	TeamId: string,
	ChampionId: string,
	Alive: boolean,
}

local CombatService = {}
CombatService.Died = Signal.new() -- (model, killer: Model?)
CombatService.Damaged = Signal.new() -- (target, amount, source: Model?, abilityId: string?)

local combatants: { [Model]: Combatant } = {}

-- Active petrifications: the part of the target's Shield that is the stone shell. Damage it absorbs
-- comes out of the shell first; when the shell is gone the petrify ends.
local petrified: { [Model]: { Shell: number, Token: number } } = {}
local petrifyToken = 0

-- Active damage over time (poison, burning), by the status it shows as: remaining one-second ticks
-- and who applied them.
type Dot = { Source: Model?, Damage: number, AbilityId: string?, Remaining: number }
local dots: { [string]: { [Model]: Dot } } = {
	[CombatTypes.Status.Poisoned] = {},
	[CombatTypes.Status.Burning] = {},
}

local function clearDots(model: Model)
	for _, active in dots do
		active[model] = nil
	end
end

local function endPetrify(model: Model, reason: string)
	local entry = petrified[model]
	if not entry then
		return
	end
	petrified[model] = nil
	if entry.Shell > 0 then
		model:SetAttribute("Shield", math.max((model:GetAttribute("Shield") or 0) - entry.Shell, 0))
	end
	CharacterStateService.Remove(model, CombatTypes.Status.Petrified)
	CombatEvent:FireAllClients("PetrifyEnded", { Target = model, Reason = reason })
end

function CombatService.Register(model: Model, info: { TeamId: string, ChampionId: string, MaxHealth: number, Player: Player? }): Combatant
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	assert(humanoid and root and root:IsA("BasePart"), `{model.Name} is missing Humanoid or HumanoidRootPart`)

	local combatant: Combatant = {
		Model = model,
		Humanoid = humanoid,
		Root = root,
		Player = info.Player,
		TeamId = info.TeamId,
		ChampionId = info.ChampionId,
		Alive = true,
	}
	combatants[model] = combatant

	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	model:SetAttribute("TeamId", info.TeamId)
	model:SetAttribute("ChampionId", info.ChampionId)
	model:SetAttribute("MaxHealth", info.MaxHealth)
	model:SetAttribute("Health", info.MaxHealth)
	model:SetAttribute("Shield", 0)
	CollectionService:AddTag(model, COMBATANT_TAG)

	-- Deaths not routed through the pipeline (e.g. humanoid destroyed) still resolve cleanly.
	humanoid.Died:Connect(function()
		if combatant.Alive then
			CombatService.Kill(model, nil)
		end
	end)
	model.Destroying:Connect(function()
		combatants[model] = nil
	end)
	return combatant
end

function CombatService.Get(model: Model?): Combatant?
	return if model then combatants[model] else nil
end

function CombatService.GetCombatants(): { [Model]: Combatant }
	return combatants
end

function CombatService.IsAlive(model: Model): boolean
	local combatant = combatants[model]
	return combatant ~= nil and combatant.Alive
end

-- Whether an effect from `source` with the given Affects rule ("Enemies" | "Allies" | "All") may touch `target`.
function CombatService.CanAffect(source: Model, target: Model, affects: string): boolean
	local a, b = combatants[source], combatants[target]
	if not a or not b or not b.Alive then
		return false
	end
	local allied = a.TeamId == b.TeamId
	if affects == "Allies" then
		return allied
	elseif affects == "All" then
		return true
	end
	return source ~= target and (not allied or Config.Combat.FriendlyFire)
end

local function sourceCanAct(source: Model?): boolean
	-- Environmental damage (no source) is always allowed; dead combatants deal nothing.
	return source == nil or CombatService.IsAlive(source)
end

export type DamageRequest = {
	Target: Model,
	Amount: number,
	Source: Model?,
	AbilityId: string?,
	DamageType: string?,
}

-- Returns the damage actually applied (after shields count as applied; immunity returns 0).
function CombatService.ApplyDamage(request: DamageRequest): number
	local target = combatants[request.Target]
	if not target or not target.Alive or not sourceCanAct(request.Source) then
		return 0
	end
	if request.Source and request.Source ~= request.Target and not CombatService.CanAffect(request.Source, request.Target, "Enemies") then
		return 0
	end
	local model = target.Model
	if CharacterStateService.Has(model, CombatTypes.Status.Invulnerable) then
		CombatEvent:FireAllClients("Immune", { Target = model })
		return 0
	end

	local amount = math.max(request.Amount, 0)
	local shield = model:GetAttribute("Shield") or 0
	local absorbed = math.min(shield, amount)
	if absorbed > 0 then
		model:SetAttribute("Shield", shield - absorbed)
	end
	local stone = petrified[model]
	if stone and absorbed > 0 then
		stone.Shell -= absorbed
		if stone.Shell <= 0 then
			stone.Shell = 0
			endPetrify(model, "Broken")
		end
	end
	local health = math.max((model:GetAttribute("Health") or 0) - (amount - absorbed), 0)
	model:SetAttribute("Health", health)

	CombatEvent:FireAllClients("Damage", {
		Target = model,
		Source = request.Source,
		Amount = amount,
		Absorbed = absorbed,
		AbilityId = request.AbilityId,
	})
	CombatService.Damaged:Fire(model, amount, request.Source, request.AbilityId)

	if health <= 0 then
		CombatService.Kill(model, request.Source)
	end
	return amount
end

function CombatService.Heal(source: Model?, targetModel: Model, amount: number): number
	local target = combatants[targetModel]
	if not target or not target.Alive or not sourceCanAct(source) then
		return 0
	end
	local health = targetModel:GetAttribute("Health") or 0
	local maxHealth = targetModel:GetAttribute("MaxHealth") or health
	local healed = math.min(math.max(amount, 0), maxHealth - health)
	if healed <= 0 then
		return 0
	end
	targetModel:SetAttribute("Health", health + healed)
	CombatEvent:FireAllClients("Heal", { Target = targetModel, Source = source, Amount = healed })
	return healed
end

-- Adds a shield that absorbs damage; any unspent portion of this shield is removed after duration.
function CombatService.AddShield(targetModel: Model, amount: number, duration: number)
	if not CombatService.IsAlive(targetModel) then
		return
	end
	targetModel:SetAttribute("Shield", (targetModel:GetAttribute("Shield") or 0) + amount)
	task.delay(duration, function()
		if CombatService.IsAlive(targetModel) then
			local current = targetModel:GetAttribute("Shield") or 0
			targetModel:SetAttribute("Shield", math.max(current - amount, 0))
		end
	end)
end

-- Damage over time shown as `status`: `damage` every second for `ticks` seconds. Re-applying
-- refreshes it (it does not stack). Returns false if the target was immune.
local function applyDot(status: string, source: Model?, targetModel: Model, damage: number, ticks: number, abilityId: string?): boolean
	-- The status outlasts the last tick slightly so that tick still sees it.
	if not CombatService.ApplyStatus(source, targetModel, status, ticks + 0.25) then
		return false
	end
	local active = dots[status]
	local entry = active[targetModel]
	if entry then
		entry.Source, entry.Damage, entry.AbilityId = source, damage, abilityId
		entry.Remaining = math.max(entry.Remaining, ticks)
		return true
	end
	local dot: Dot = { Source = source, Damage = damage, AbilityId = abilityId, Remaining = ticks }
	active[targetModel] = dot
	task.spawn(function()
		while dot.Remaining > 0 do
			task.wait(1)
			-- Cleansed, dead, or replaced: stop.
			if active[targetModel] ~= dot or not CombatService.IsAlive(targetModel)
				or not CharacterStateService.Has(targetModel, status)
			then
				break
			end
			dot.Remaining -= 1
			CombatService.ApplyDamage({
				Target = targetModel,
				Source = dot.Source,
				Amount = dot.Damage,
				AbilityId = dot.AbilityId,
				DamageType = CombatTypes.DamageType.Magic,
			})
		end
		if active[targetModel] == dot then
			active[targetModel] = nil
			CharacterStateService.Remove(targetModel, status)
		end
	end)
	return true
end

-- Poisons the target for `ticks` seconds: `damage` every second.
function CombatService.Poison(source: Model?, targetModel: Model, damage: number, ticks: number, abilityId: string?): boolean
	return applyDot(CombatTypes.Status.Poisoned, source, targetModel, damage, ticks, abilityId)
end

-- Sets the target burning for `ticks` seconds: `damage` every second.
function CombatService.Burn(source: Model?, targetModel: Model, damage: number, ticks: number, abilityId: string?): boolean
	return applyDot(CombatTypes.Status.Burning, source, targetModel, damage, ticks, abilityId)
end

-- Turns the target to stone for `duration`: it cannot move, turn or act, and gains a stone shell
-- of `shell` shield. Damage that breaks the shell ends the petrify early; any shell left when it
-- ends is removed. Returns false if the target was immune.
function CombatService.Petrify(source: Model?, targetModel: Model, duration: number, shell: number): boolean
	if petrified[targetModel] then
		endPetrify(targetModel, "Replaced")
	end
	if not CombatService.ApplyStatus(source, targetModel, CombatTypes.Status.Petrified, duration) then
		return false
	end
	petrifyToken += 1
	local token = petrifyToken
	petrified[targetModel] = { Shell = shell, Token = token }
	targetModel:SetAttribute("Shield", (targetModel:GetAttribute("Shield") or 0) + shell)
	task.delay(duration, function()
		local entry = petrified[targetModel]
		if entry and entry.Token == token then
			endPetrify(targetModel, "Expired")
		end
	end)
	return true
end

-- Removes every debuff (CombatTypes.CrowdControl) from the target, including a petrify's stone
-- shell and any poison or burning. Returns the names of the statuses that were removed.
function CombatService.Cleanse(targetModel: Model): { string }
	local removed = {}
	if not CombatService.IsAlive(targetModel) then
		return removed
	end
	if petrified[targetModel] then
		table.insert(removed, CombatTypes.Status.Petrified)
		endPetrify(targetModel, "Cleansed")
	end
	clearDots(targetModel)
	for status in CombatTypes.CrowdControl do
		if CharacterStateService.Has(targetModel, status) then
			table.insert(removed, status)
			CharacterStateService.Remove(targetModel, status)
		end
	end
	return removed
end

-- Applies a status. Hostile crowd control respects Invulnerable and requires a living source.
function CombatService.ApplyStatus(source: Model?, targetModel: Model, status: string, duration: number): boolean
	if not CombatService.IsAlive(targetModel) or not sourceCanAct(source) then
		return false
	end
	if CombatTypes.CrowdControl[status] and CharacterStateService.Has(targetModel, CombatTypes.Status.Invulnerable) then
		CombatEvent:FireAllClients("Immune", { Target = targetModel })
		return false
	end
	CharacterStateService.Apply(targetModel, status, duration)
	if CombatTypes.CrowdControl[status] then
		CombatEvent:FireAllClients("StatusApplied", { Target = targetModel, Source = source, Status = status, Duration = duration })
	end
	return true
end

function CombatService.Kill(model: Model, killer: Model?)
	local combatant = combatants[model]
	if not combatant or not combatant.Alive then
		return
	end
	combatant.Alive = false
	petrified[model] = nil
	clearDots(model)
	model:SetAttribute("Health", 0)
	model:SetAttribute("Shield", 0)
	model:SetAttribute("Dead", true)
	CharacterStateService.ClearAll(model)
	CharacterStateService.SetBaseMoveSpeed(model, 0)
	combatant.Humanoid.Health = 0

	CombatEvent:FireAllClients("Death", { Target = model, Killer = killer, Position = combatant.Root.Position })
	CombatService.Died:Fire(model, killer)
end

return CombatService
