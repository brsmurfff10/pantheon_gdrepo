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
	-- Damage lowers MaxHealth (see CombatService.Register and Config.Combat.WoundGrace).
	Wounds: boolean,
}

local CombatService = {}
CombatService.Died = Signal.new() -- (model, killer: Model?)
CombatService.Damaged = Signal.new() -- (target, amount, source: Model?, abilityId: string?)

-- Hook arrays (the Godot build's listener lists); champion services table.insert into them from Start().
-- DiedListeners: (victim, killer?), called just before the Died signal fires.
CombatService.DiedListeners = {} :: { (Model, Model?) -> () }
-- DamagedListeners: (target, amount, source?, abilityId?, periodic), called just before the Damaged signal fires
-- (periodic: a Burn / Poison tick).
CombatService.DamagedListeners = {} :: { (Model, number, Model?, string?, boolean) -> () }
-- Scoreboard stats (MatchService / TrainingService tally them): (source, stat, amount, target?).
-- stat is one of "Damage" (effective damage to an enemy fighter: shield absorbed plus health lost, no
-- overkill), "Objective" (the same against the centre orb), "Healing" (health restored, no overheal),
-- "Shielding" (damage a shield this source granted absorbed, whoever wore it), "Disable" (seconds of
-- crowd control newly applied to an enemy: Disables statuses and forced movement) and "Disables" (1 per
-- fresh application).
CombatService.StatListeners = {} :: { (Model, string, number, Model?) -> () }
-- (target, amount, source?, abilityId?) -> number: may change the damage a hit deals before shields take
-- it (Ostra's Dawnlink takes a share of it; Second Sunrise records it). Run in order.
CombatService.DamageFilters = {} :: { (Model, number, Model?, string?) -> number }
-- (target, source?) -> boolean: a blow that would kill the target leaves it at 1 health instead when any
-- returns true (Ostra's Second Sunrise).
CombatService.LethalGuards = {} :: { (Model, Model?) -> boolean }
-- (source, target) -> boolean: two combatants of the SAME team count as enemies (not allies) for CanAffect when any
-- returns true (Pantheon Online duels, Online/DuelService: world players share team "World"). Empty everywhere
-- else, so the arena, VS AI and Trials are unchanged. Hooks resolve summon owners themselves.
CombatService.HostilityOverrides = {} :: { (Model, Model) -> boolean }
-- (source?, target, status, duration) -> number: may change a status's duration before it is applied (Pantheon
-- Online's Faction War, Online/WarService: crowd control between the banners is shorter, with diminishing returns).
-- A result <= 0 makes the target immune to it. Empty outside Pantheon Online. Run in order.
CombatService.StatusDurationFilters = {} :: { (Model?, Model, string, number) -> number }
-- (source?, target, amount, kind?, nested) -> number: may change a heal before it lands (Pantheon Online patron
-- passives, Online/PatronPassives). kind: the Heal caller's tag ("Lifesteal", "Regen", "Potion", "Proc", "Patron"; nil
-- for an ability's heal); nested: a heal made while another heal is landing (the bonus heals Healing StatListeners
-- add). Empty outside Pantheon Online. Run in order.
CombatService.HealFilters = {} :: { (Model?, Model, number, string?, boolean) -> number }
-- (source?, target, amount, healed, kind?, nested): after every heal of amount > 0, also one that restored nothing
-- (overheal = amount - healed). Empty outside Pantheon Online.
CombatService.HealListeners = {} :: { (Model?, Model, number, number, string?, boolean) -> () }
-- A DamageFilter sets this true to mark the hit it is filtering as a critical strike (Pantheon Online gear crits,
-- GearStatService); that hit's "Damage" event then carries Crit = true. Reset around every hit, so it stays false
-- (and the event unchanged) when nothing sets it.
CombatService.HitCrit = false

-- The crowd control the scoreboard counts (DoTs and the Oiled / Scorched / Crystallizing marks are left
-- out: their damage counts as damage, and Crystallizing counts once it petrifies).
CombatService.Disables = table.freeze({
	Stunned = true,
	Rooted = true,
	Snared = true,
	Slowed = true,
	Silenced = true,
	Petrified = true,
	Frozen = true,
	Charmed = true,
})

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

-- Who granted each shield a combatant wears (for the scoreboard's Shielding), oldest first. A petrify's
-- stone shell is not in here (it is consumed first and credits nobody).
export type ShieldLayer = { Source: Model, Amount: number }
local shields: { [Model]: { ShieldLayer } } = {}

local function stat(source: Model?, statName: string, amount: number, target: Model?)
	if amount <= 0 or source == nil or combatants[source] == nil then
		return
	end
	if target ~= nil and target:GetAttribute("Decoy") ~= nil then
		return -- Tamamo's Mirror Fox is not a fighter: nothing done to it (or for it) counts
	end
	for _, fn in CombatService.StatListeners do
		fn(source, statName, amount, target)
	end
end

-- Credits `source` with damage it took in an ally's place (Dawnlink): Shielding on the scoreboard.
function CombatService.RecordProtection(source: Model?, amount: number, target: Model?)
	stat(source, "Shielding", amount, target)
end

-- Forced movement and statuses: credits `source` with `seconds` of crowd control on an enemy `target`
-- (counted as one disable when `fresh`, default true).
function CombatService.RecordDisable(source: Model?, target: Model?, seconds: number, fresh: boolean?)
	if source == nil or target == nil or source == target then
		return
	end
	local a, b = combatants[source], combatants[target]
	if not a or not b or a.TeamId == b.TeamId then
		return
	end
	if target:GetAttribute("Objective") == true or target:GetAttribute("Summon") == true or target:GetAttribute("Decoy") ~= nil then
		return
	end
	stat(source, "Disable", seconds, target)
	if fresh ~= false then
		stat(source, "Disables", 1, target)
	end
end

-- Spends `absorbed` shield from the target's granted shields, oldest first, crediting each granter.
local function consumeShields(target: Model, absorbed: number)
	local layers = shields[target]
	if not layers then
		return
	end
	while absorbed > 0 and #layers > 0 do
		local layer = layers[1]
		local take = math.min(layer.Amount, absorbed)
		layer.Amount -= take
		absorbed -= take
		stat(layer.Source, "Shielding", take, target)
		if layer.Amount <= 0.001 then
			table.remove(layers, 1)
		end
	end
end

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

-- Wounds (info.Wounds): health lost more than Config.Combat.WoundGrace below MaxHealth lowers MaxHealth by
-- the same amount (MaxHealth never drops below Health + WoundGrace), so heals cannot bring it all back. On
-- for every player and AI fighter; training dummies are exempt.
function CombatService.Register(
	model: Model,
	info: { TeamId: string, ChampionId: string, MaxHealth: number, Player: Player?, Wounds: boolean? }
): Combatant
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
		Wounds = info.Wounds == true,
	}
	combatants[model] = combatant

	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	model:SetAttribute("TeamId", info.TeamId)
	model:SetAttribute("ChampionId", info.ChampionId)
	model:SetAttribute("BaseMaxHealth", info.MaxHealth)
	model:SetAttribute("MaxHealth", info.MaxHealth)
	model:SetAttribute("Health", info.MaxHealth)
	model:SetAttribute("Shield", 0)
	model:SetAttribute("Dead", nil)
	shields[model] = nil
	if info.ChampionId == "Lyra" and model:GetAttribute("TempoStart") == nil then
		-- her beat's phase, from this body's first spawn (LyraLogic)
		model:SetAttribute("TempoStart", workspace:GetServerTimeNow())
	end
	if info.ChampionId == "Tamamo" then
		-- Nine Tails: every life starts full (TamamoService)
		local championLogic = ReplicatedStorage.Shared:FindFirstChild("Champions")
		local tamamoLogic = championLogic and championLogic:FindFirstChild("TamamoLogic")
		model:SetAttribute("Tails", if tamamoLogic then (require(tamamoLogic) :: any).MaxTails() else 9)
	end
	CollectionService:AddTag(model, COMBATANT_TAG)

	-- Deaths not routed through the pipeline (e.g. humanoid destroyed) still resolve cleanly.
	humanoid.Died:Connect(function()
		if combatant.Alive then
			CombatService.Kill(model, nil)
		end
	end)
	model.Destroying:Connect(function()
		combatants[model] = nil
		shields[model] = nil
	end)
	return combatant
end

function CombatService.Get(model: Model?): Combatant?
	return if model then combatants[model] else nil
end

-- Whose champion PASSIVE this body has (Sand Armour, Chill ice speed, Tempo, Nine Tails): its own ChampionId, except
-- a Pantheon Online hero body (attribute PatronGate, set by Online/PatronService), whose passive follows its patron
-- god (attribute Patron; none before level 25). Arena / VS AI / practice / Trials bodies never carry PatronGate.
function CombatService.PassiveOf(model: Model?): string?
	local combatant = if model then combatants[model] else nil
	if not combatant then
		return nil
	end
	if combatant.Model:GetAttribute("PatronGate") == true then
		local patron = combatant.Model:GetAttribute("Patron")
		return if typeof(patron) == "string" and patron ~= "" then patron else nil
	end
	return combatant.ChampionId
end

function CombatService.GetCombatants(): { [Model]: Combatant }
	return combatants
end

-- Extra studs of reach for hit tests against `model`: how much wider its body is than the default hitbox
-- (attribute HitboxRadius, set by Trials' MobService on big mobs and bosses). 0 for every champion, bot,
-- summon and dummy, so add it to any `reach` without changing PvP.
function CombatService.HitboxBonus(model: Model?): number
	local radius = if model then model:GetAttribute("HitboxRadius") else nil
	if type(radius) ~= "number" then
		return 0
	end
	return math.max(radius - Config.Combat.HitboxRadius, 0)
end

function CombatService.IsAlive(model: Model): boolean
	local combatant = combatants[model]
	return combatant ~= nil and combatant.Alive
end

-- Whether any HostilityOverrides hook makes `source` and `target` enemies (a duel pair) right now.
function CombatService.IsHostileOverride(source: Model?, target: Model?): boolean
	if source == nil or target == nil or source == target or #CombatService.HostilityOverrides == 0 then
		return false
	end
	for _, hook in CombatService.HostilityOverrides do
		if hook(source, target) then
			return true
		end
	end
	return false
end

-- Whether an effect from `source` with the given Affects rule ("Enemies" | "Allies" | "All") may touch `target`.
function CombatService.CanAffect(source: Model, target: Model, affects: string): boolean
	local a, b = combatants[source], combatants[target]
	if not a or not b or not b.Alive then
		return false
	end
	local allied = a.TeamId == b.TeamId
	if allied and source ~= target and #CombatService.HostilityOverrides > 0 and CombatService.IsHostileOverride(source, target) then
		allied = false -- a duel (Online/DuelService)
	end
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
	Periodic: boolean?, -- a damage-over-time tick (Burn / Poison): the "Damage" event carries Dot = true (client numbers merge)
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

	local source = request.Source
	local amount = math.max(request.Amount, 0)
	if CharacterStateService.Has(model, CombatTypes.Status.Berserk) then
		amount *= 1 - (model:GetAttribute("BerserkReduction") or 0)
	end
	CombatService.HitCrit = false
	for _, filter in CombatService.DamageFilters do
		amount = math.max(filter(model, amount, source, request.AbilityId), 0)
	end
	local crit = CombatService.HitCrit == true
	CombatService.HitCrit = false
	local shield = model:GetAttribute("Shield") or 0
	local absorbed = math.min(shield, amount)
	if absorbed > 0 then
		model:SetAttribute("Shield", shield - absorbed)
	end
	local stone = petrified[model]
	local grantedAbsorbed = absorbed
	if stone and absorbed > 0 then
		grantedAbsorbed = math.max(absorbed - stone.Shell, 0)
		stone.Shell -= absorbed
		if stone.Shell <= 0 then
			stone.Shell = 0
			endPetrify(model, "Broken")
		end
	end
	if grantedAbsorbed > 0 then
		consumeShields(model, grantedAbsorbed)
	end
	local healthBefore = model:GetAttribute("Health") or 0
	local health = math.max(healthBefore - (amount - absorbed), 0)
	if health <= 0 then
		for _, guard in CombatService.LethalGuards do
			if guard(model, source) then
				health = math.min(1, healthBefore)
				break
			end
		end
	end
	model:SetAttribute("Health", health)
	if target.Wounds and health > 0 then
		local cap = math.ceil(health + Config.Combat.WoundGrace)
		if cap < (model:GetAttribute("MaxHealth") or cap) then
			model:SetAttribute("MaxHealth", cap)
		end
	end

	CombatEvent:FireAllClients("Damage", {
		Target = model,
		Source = request.Source,
		Amount = amount,
		Absorbed = absorbed,
		AbilityId = request.AbilityId,
		Crit = if crit then true else nil,
		Dot = if request.Periodic then true else nil,
	})
	for _, fn in CombatService.DamagedListeners do
		fn(model, amount, source, request.AbilityId, request.Periodic == true)
	end
	CombatService.Damaged:Fire(model, amount, source, request.AbilityId)
	if source ~= model and model:GetAttribute("Summon") ~= true then
		-- a summon (Skadi's owl) is not a fighter: no Damage stat
		local dealt = absorbed + math.min(amount - absorbed, healthBefore)
		stat(source, if model:GetAttribute("Objective") == true then "Objective" else "Damage", dealt, model)
	end

	if health <= 0 then
		CombatService.Kill(model, request.Source)
	end
	return amount
end

-- kind (optional): what the heal is when it isn't an ability's ("Lifesteal", "Regen", "Potion", "Proc", "Patron"), for
-- HealFilters / HealListeners.
local healDepth = 0
function CombatService.Heal(source: Model?, targetModel: Model, amount: number, kind: string?): number
	local target = combatants[targetModel]
	if not target or not target.Alive or not sourceCanAct(source) then
		return 0
	end
	local nested = healDepth > 0
	amount = math.max(amount, 0)
	if amount > 0 then
		for _, filter in CombatService.HealFilters do
			amount = math.max(filter(source, targetModel, amount, kind, nested), 0)
		end
	end
	local health = targetModel:GetAttribute("Health") or 0
	local maxHealth = targetModel:GetAttribute("MaxHealth") or health
	local healed = math.max(math.min(amount, maxHealth - health), 0)
	if healed > 0 then
		targetModel:SetAttribute("Health", health + healed)
		CombatEvent:FireAllClients("Heal", { Target = targetModel, Source = source, Amount = healed })
		healDepth += 1
		local ok, err = pcall(stat, source, "Healing", healed, targetModel)
		healDepth -= 1
		if not ok then
			warn(`[CombatService] heal listener failed: {err}`)
		end
	end
	if amount > 0 and #CombatService.HealListeners > 0 then
		for _, fn in CombatService.HealListeners do
			fn(source, targetModel, amount, healed, kind, nested)
		end
	end
	return healed
end

-- Gives back up to `amount` of the MaxHealth lost to wounds (never above BaseMaxHealth). Returns how much
-- was restored.
function CombatService.RestoreMaxHealth(targetModel: Model, amount: number): number
	if not CombatService.IsAlive(targetModel) then
		return 0
	end
	local maxHealth = targetModel:GetAttribute("MaxHealth") or 0
	local base = targetModel:GetAttribute("BaseMaxHealth") or maxHealth
	local restored = math.clamp(amount, 0, math.max(base - maxHealth, 0))
	if restored > 0 then
		targetModel:SetAttribute("MaxHealth", maxHealth + restored)
	end
	return restored
end

-- Adds a shield granted by `source` (the wearer if nil: a self shield) that absorbs damage; any unspent
-- portion of this shield is removed after duration. Damage it absorbs counts as the granter's Shielding
-- (scoreboard). Returns the layer ({ Source, Amount }: Amount drops as it absorbs), or nil if the target
-- is dead (Khepri's Sand Armour tracks it).
function CombatService.AddShield(targetModel: Model, amount: number, duration: number, source: Model?): ShieldLayer?
	if not CombatService.IsAlive(targetModel) then
		return nil
	end
	targetModel:SetAttribute("Shield", (targetModel:GetAttribute("Shield") or 0) + amount)
	local layers = shields[targetModel]
	if not layers then
		layers = {}
		shields[targetModel] = layers
	end
	local layer: ShieldLayer = {
		Source = if source and combatants[source] then source else targetModel,
		Amount = amount,
	}
	table.insert(layers, layer)
	task.delay(duration, function()
		local current = shields[targetModel]
		local index = current and table.find(current, layer)
		if current and index then
			table.remove(current, index)
		end
		if CombatService.IsAlive(targetModel) then
			local shieldNow = targetModel:GetAttribute("Shield") or 0
			targetModel:SetAttribute("Shield", math.max(shieldNow - amount, 0))
		end
	end)
	return layer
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
				Periodic = true,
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
	if targetModel:GetAttribute("Objective") == true then
		return false -- the centre orb: a stone shell would only be extra health
	end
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
	if CombatTypes.CrowdControl[status]
		and (CharacterStateService.Has(targetModel, CombatTypes.Status.Invulnerable)
			or CharacterStateService.Has(targetModel, CombatTypes.Status.Unstoppable))
	then
		CombatEvent:FireAllClients("Immune", { Target = targetModel })
		return false
	end
	for _, filter in CombatService.StatusDurationFilters do
		local ok, result = pcall(filter, source, targetModel, status, duration)
		if ok and type(result) == "number" then
			duration = result
		end
	end
	if duration <= 0 then
		if CombatTypes.CrowdControl[status] then
			CombatEvent:FireAllClients("Immune", { Target = targetModel })
		end
		return false
	end
	if CombatService.Disables[status] and source ~= nil then
		-- only the time this adds counts (re-applying a longer-running status adds nothing)
		local wasActive = CharacterStateService.Has(targetModel, status)
		local endsBefore = targetModel:GetAttribute("Status_" .. status)
		local t = workspace:GetServerTimeNow()
		local start = if wasActive and typeof(endsBefore) == "number" then math.max(t, endsBefore) else t
		local gained = t + duration - start
		if gained > 0.01 then
			CombatService.RecordDisable(source, targetModel, gained, not wasActive)
		end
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
	shields[model] = nil
	clearDots(model)
	model:SetAttribute("Health", 0)
	model:SetAttribute("Shield", 0)
	model:SetAttribute("Dead", true)
	CharacterStateService.ClearAll(model)
	CharacterStateService.SetBaseMoveSpeed(model, 0)
	combatant.Humanoid.Health = 0

	CombatEvent:FireAllClients("Death", { Target = model, Killer = killer, Position = combatant.Root.Position })
	for _, fn in CombatService.DiedListeners do
		fn(model, killer)
	end
	CombatService.Died:Fire(model, killer)
end

return CombatService
