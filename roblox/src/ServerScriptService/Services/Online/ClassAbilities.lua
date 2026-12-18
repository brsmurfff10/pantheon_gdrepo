-- Pantheon Online class-only abilities (ONLINE.md "Class-only abilities"): one per class, in no champion kit. Their
-- definitions (every number) are in Shared/AbilityDefinitions (field ClassAbility), their Codex entries come from
-- Codex CLASS_ONLY (Class set, ClassOnly = true: only that class can equip them, never in another class's flex slot).
-- They are only reachable through a hero's loadout (Ability_<slot> attributes), so the arena / VS AI / practice /
-- Trials never cast them.
--
--   Taunt     (Guardian Skill, SelfBuff)   monsters within Radius must target the caster for Duration
--             (MobService.Taunt: chooseTarget override + threat); enemy players there are slowed instead.
--             +Resolve, granted after ClassService's Skill spend (so it banks for the next Skill).
--   Execute   (Slayer Skill, Cone)         the Cone handler strikes; a DamageFilter adds Bonus + Fury x PerFury
--             against targets under Threshold health (Fury read before ClassService spends it); a kill by it
--             within ResetWindow resets the slot holding it.
--   Backstab  (Shadow Skill, SelfBuff)     CastCheck refuses it ("NoTarget", nothing paid) without an enemy within
--             Range; blinks behind the enemy nearest the cursor (wall-clamped), stabs (+BehindBonus from behind,
--             +PerCombo per Combo point, Melee delivery so counters apply), then +Combo after the spend.
--   Vent      (Arcanist Skill, SelfBuff)   spends all Overload now: a nova of BaseDamage + PerOverload x Overload in
--             BaseRadius + RadiusPerOverload x Overload; Overload back to 0 (also the cast's own gain), no silence.
--   Resurrect (Oracle Ultimate, SelfBuff, CastTime channel)   an Online player who dies in the world leaves a
--             soul where they fell for SoulTime seconds (the world still respawns them at their waypoint). At the
--             end of the channel, the nearest other player's soul within Range (same zone) is raised: their body
--             (as soon as it is back in the world) returns to that spot with at least HealthFraction health and
--             Protect seconds of invulnerability. No soul in reach: GroupHeal heals allies around the caster.
--
-- CombatEvent fired: "ClassAbility" { Kind, ... } for ClassAbilityFx (client): Taunt, Execute, ExecuteReset,
--   Backstab, Vent, Soul, SoulCleared, Resurrect, Revived, ResurrectHeal.
-- Hooks: AbilityHandlers (SelfBuff with ClassAbility -> Cast), AbilityService CastChecks / CastListeners,
--   CombatService DamageFilters / DiedListeners, MobService.Taunt.
-- Studio: ServerStorage.DebugCommand:Invoke("ClassAbility", playerName?, abilityId?)  learn + equip (and switch to
--   its class, raise the level to the slot's); ("ClassKill", playerName?) kills a world player (leaves a soul).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local AbilityDefinitions = require(ReplicatedStorage.Shared.AbilityDefinitions)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local Codex = require(ReplicatedStorage.Shared.Online.Codex)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CooldownService = require(Services.CooldownService)
local MovementValidationService = require(Services.MovementValidationService)
local OnlineNet = require(script.Parent.OnlineNet)

local ClassAbilities = {}
-- fn(caster, center, range, healthFraction) -> Model? (the body raised): tried by Resurrect before the world souls
ClassAbilities.ResurrectHooks = {} :: { (Model, Vector3, number, number) -> Model? }

local IS_STUDIO = RunService:IsStudio()
local SLOTS = { "Q", "E", "R", "Primary", "Secondary", "Space" }
local ABILITY_IDS = { "Taunt", "Execute", "Backstab", "Vent", "Resurrect" }
local REVIVE_TIMEOUT = 15 -- seconds a raised soul waits for its player's body to be back in the world
local REVIVE_SETTLE = 0.35 -- after the body is tracked again (WorldService has placed it), before moving it
local TICK = 0.2

local getClassService = OnlineNet.Lazy("Online/ClassService")
local getMobService = OnlineNet.Lazy("Trials/MobService")
local getAbilityService = OnlineNet.Lazy("AbilityService")
local getLoadoutService = OnlineNet.Lazy("Online/LoadoutService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getProfiles = OnlineNet.Lazy("Online/ProfileService")

type Soul = { Position: Vector3, Until: number, Zone: any, Id: number }
type Pending = { Position: Vector3, Caster: Model?, Until: number, Fraction: number, Protect: number, SeenAt: number? }

local souls: { [Player]: Soul } = {}
local pendingRevives: { [Player]: Pending } = {}
local executeHits: { [Model]: { Source: Model, At: number } } = setmetatable({}, { __mode = "k" }) :: any
local toastAt: { [Player]: number } = {}
local soulCounter = 0
local started = false
local combatEvent: RemoteEvent? = nil

-- Helpers ------------------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function fx(data: { [string]: any })
	if not combatEvent then
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local remote = remotes and remotes:FindFirstChild("CombatEvent")
		combatEvent = if remote and remote:IsA("RemoteEvent") then remote else nil
	end
	if combatEvent then
		combatEvent:FireAllClients("ClassAbility", data)
	end
end

local function toast(player: Player?, text: string, kind: string?)
	if not player then
		return
	end
	local t = os.clock()
	if t < (toastAt[player] or 0) then
		return
	end
	toastAt[player] = t + 1.2
	pcall(OnlineNet.Toast, player, text, kind or "Warn")
end

local function handlers(): any
	return require(Services.AbilityHandlers) :: any
end

-- The class resource of `model` if it is `classId`'s (ClassService), else nil.
local function resource(model: Model, classId: string): number?
	local service = getClassService()
	if not service then
		return nil
	end
	local class, value = service.Get(model)
	return if class == classId then value else nil
end

local function setResource(model: Model, classId: string, value: number)
	local service = getClassService()
	if service and resource(model, classId) ~= nil then
		service.DebugSet(model, value)
	end
end

-- Runs after the cast's listeners (ClassService's spend / gain), then sets or adds to the resource.
local function afterCast(fn: () -> ())
	task.defer(function()
		local ok, err = pcall(fn)
		if not ok then
			warn(`[ClassAbilities] {err}`)
		end
	end)
end

local function isEnemy(caster: Model, model: Model, combatant: any): boolean
	return model ~= caster
		and combatant.Alive
		and model.Parent ~= nil
		and model:GetAttribute("Objective") ~= true
		and model:GetAttribute("Downed") ~= true
		and not CharacterStateService.Has(model, CombatTypes.Status.Burrowed)
		and CombatService.CanAffect(caster, model, "Enemies")
end

-- A server relocation: tracked players go through movement validation so the accepted position moves with them.
local function relocate(model: Model, frame: CFrame)
	local root = model:FindFirstChild("HumanoidRootPart")
	if MovementValidationService.IsTracked(model) then
		MovementValidationService.Teleport(model, frame)
	else
		if root and root:IsA("BasePart") then
			root.AssemblyLinearVelocity = Vector3.zero
		end
		model:PivotTo(frame)
	end
end

local function slotOf(model: Model, abilityId: string): string?
	for _, slot in SLOTS do
		if Loadout.AbilityId(model, slot) == abilityId then
			return slot
		end
	end
	return nil
end

-- Taunt --------------------------------------------------------------------------------------------------------------

local function taunt(context: any)
	local caster: Model = context.Caster
	local definition = context.Definition
	local t = definition.Taunt
	local center = context.Root.Position
	local mobs = getMobService()
	local taunted = {}
	for model, combatant in CombatService.GetCombatants() do
		if isEnemy(caster, model, combatant)
			and flat(combatant.Root.Position - center).Magnitude <= t.Radius + CombatService.HitboxBonus(model)
		then
			if mobs and mobs.IsMob(model) then
				if mobs.Taunt(model, caster, t.Duration, t.Threat) then
					table.insert(taunted, model)
				end
			elseif Players:GetPlayerFromCharacter(model) and t.PlayerSlow
				and not CharacterStateService.Has(model, CombatTypes.Status.Invulnerable)
				and not CharacterStateService.Has(model, CombatTypes.Status.Unstoppable)
			then
				CharacterStateService.BeginSlow(model, t.PlayerSlow.Duration, t.PlayerSlow.Multiplier)
				table.insert(taunted, model)
			end
		end
	end
	afterCast(function()
		local value = resource(caster, "Guardian")
		if value ~= nil then
			setResource(caster, "Guardian", value + t.Resolve)
		end
	end)
	fx({ Kind = "Taunt", Caster = caster, Position = center, Radius = t.Radius, Targets = taunted, Duration = t.Duration })
end

-- Execute ------------------------------------------------------------------------------------------------------------

local function executeFilter(target: Model, amount: number, source: Model?, abilityId: string?): number
	if abilityId ~= "Execute" or source == nil or amount <= 0 then
		return amount
	end
	local e = AbilityDefinitions.Execute.Execute
	executeHits[target] = { Source = source, At = os.clock() }
	local health = target:GetAttribute("Health")
	local maxHealth = target:GetAttribute("MaxHealth")
	if type(health) ~= "number" or type(maxHealth) ~= "number" or maxHealth <= 0 or health / maxHealth >= e.Threshold then
		return amount
	end
	-- read before ClassService's cast listener spends it (the Cone handler runs first)
	local fury = resource(source, "Slayer") or 0
	return amount * (1 + e.Bonus + fury * e.PerFury)
end

local function onDied(model: Model, killer: Model?)
	local hit = executeHits[model]
	executeHits[model] = nil
	if hit and killer ~= nil and hit.Source == killer
		and os.clock() - hit.At <= AbilityDefinitions.Execute.Execute.ResetWindow
	then
		local slot = slotOf(killer, "Execute")
		if slot then
			afterCast(function()
				CooldownService.Reset(killer, slot, Players:GetPlayerFromCharacter(killer))
			end)
			local root = killer:FindFirstChild("HumanoidRootPart")
			fx({ Kind = "ExecuteReset", Caster = killer, Target = model, Position = if root and root:IsA("BasePart") then root.Position else nil })
		end
	end
	-- an Online player falling in the world leaves a soul for an Oracle's Resurrect
	local player = Players:GetPlayerFromCharacter(model)
	if player and player:GetAttribute("InWorld") == true then
		local root = model:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			soulCounter += 1
			local r = AbilityDefinitions.Resurrect.Resurrect
			local soul: Soul = { Position = root.Position, Until = os.clock() + r.SoulTime, Zone = player:GetAttribute("OnlineZone"), Id = soulCounter }
			souls[player] = soul
			pendingRevives[player] = nil
			fx({ Kind = "Soul", UserId = player.UserId, Name = player.DisplayName, Position = soul.Position, Duration = r.SoulTime, Id = soul.Id })
		end
	end
end

-- Backstab -----------------------------------------------------------------------------------------------------------

-- The enemy nearest the cursor (within CursorReach of it), else the one nearest the caster; within Range.
local function backstabTarget(caster: Model, aimPoint: Vector3, b: any): (Model?, any)
	local root = caster:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil, nil
	end
	local from = root.Position
	local byCursor, cursorRecord, cursorBest = nil, nil, math.huge
	local byMe, meRecord, meBest = nil, nil, math.huge
	for model, combatant in CombatService.GetCombatants() do
		if isEnemy(caster, model, combatant) and not CharacterStateService.Has(model, CombatTypes.Status.Invisible) then
			local position = combatant.Root.Position
			local distance = flat(position - from).Magnitude
			if distance <= b.Range + CombatService.HitboxBonus(model) then
				local toCursor = flat(position - aimPoint).Magnitude
				if toCursor <= b.CursorReach and toCursor < cursorBest then
					byCursor, cursorRecord, cursorBest = model, combatant, toCursor
				end
				if distance < meBest then
					byMe, meRecord, meBest = model, combatant, distance
				end
			end
		end
	end
	if byCursor then
		return byCursor, cursorRecord
	end
	return byMe, meRecord
end

local function backstab(context: any)
	local caster: Model = context.Caster
	local definition = context.Definition
	local b = definition.Backstab
	local target, record = backstabTarget(caster, context.AimPoint or context.Root.Position, b)
	if not target or not record then
		return
	end
	local from = context.Root.Position
	local targetPosition = record.Root.Position
	local facing = flat(record.Root.CFrame.LookVector)
	if facing.Magnitude < 0.01 then
		facing = flat(targetPosition - from)
	end
	facing = if facing.Magnitude > 0.01 then facing.Unit else Vector3.new(0, 0, -1)
	local reach = b.Behind + CombatService.HitboxBonus(target) * 0.5
	-- behind it; then behind-left / behind-right; then the near side (a wall at its back)
	local candidates = {
		-facing,
		(CFrame.Angles(0, math.rad(50), 0) * -facing),
		(CFrame.Angles(0, math.rad(-50), 0) * -facing),
	}
	local near = flat(from - targetPosition)
	if near.Magnitude > 0.01 then
		table.insert(candidates, near.Unit)
	end
	local destination = nil
	for _, direction in candidates do
		local floorPoint = Vector3.new(targetPosition.X, from.Y, targetPosition.Z)
		local point = ArenaQuery.ResolveSweep(floorPoint, direction, reach, 1)
		if flat(point - floorPoint).Magnitude >= reach * 0.6 then
			destination = point
			break
		end
	end
	if not destination then
		destination = from
	end
	local look = flat(targetPosition - destination)
	local frame = if look.Magnitude > 0.01
		then CFrame.lookAt(Vector3.new(destination.X, from.Y, destination.Z), Vector3.new(targetPosition.X, from.Y, targetPosition.Z))
		else CFrame.new(destination.X, from.Y, destination.Z) * context.Root.CFrame.Rotation
	relocate(caster, frame)
	-- from behind: on the side the target faces away from
	local side = flat(destination - targetPosition)
	local behind = side.Magnitude > 0.01 and facing:Dot(side.Unit) < -0.3
	local mult = 1 + (if behind then b.BehindBonus else 0) + (resource(caster, "Shadow") or 0) * b.PerCombo
	handlers().Hit(context, target, definition.Damage * mult, CombatTypes.Delivery.Melee)
	afterCast(function()
		local value = resource(caster, "Shadow")
		if value ~= nil then
			setResource(caster, "Shadow", value + b.Combo)
		end
	end)
	fx({ Kind = "Backstab", Caster = caster, Target = target, From = from, To = frame.Position, Behind = behind })
end

-- Vent ---------------------------------------------------------------------------------------------------------------

local function vent(context: any)
	local caster: Model = context.Caster
	local definition = context.Definition
	local v = definition.Vent
	local overload = resource(caster, "Arcanist") or 0
	setResource(caster, "Arcanist", 0) -- spent now: the nova is scaled here, not by ClassService's Overload bonus
	local damage = v.BaseDamage + v.PerOverload * overload
	local radius = v.BaseRadius + v.RadiusPerOverload * overload
	local center = context.Root.Position
	local struck = {}
	local hit = handlers().Hit
	for model, combatant in CombatService.GetCombatants() do
		if isEnemy(caster, model, combatant)
			and flat(combatant.Root.Position - center).Magnitude <= radius + CombatService.HitboxBonus(model) * 0.5
		then
			hit(context, model, damage, nil) -- an area burst: no counters
			table.insert(struck, model)
		end
	end
	afterCast(function()
		setResource(caster, "Arcanist", 0) -- and not the cast's own Overload gain
	end)
	fx({ Kind = "Vent", Caster = caster, Position = center, Radius = radius, Overload = overload, Hits = struck })
end

-- Resurrect ----------------------------------------------------------------------------------------------------------

local function nearestSoul(caster: Model, center: Vector3, range: number): (Player?, Soul?)
	local casterPlayer = Players:GetPlayerFromCharacter(caster)
	local zone = if casterPlayer then casterPlayer:GetAttribute("OnlineZone") else nil
	local t = os.clock()
	local best, bestSoul, bestDistance = nil, nil, math.huge
	for player, soul in souls do
		if player ~= casterPlayer and player.Parent and t <= soul.Until and soul.Zone == zone then
			local distance = flat(soul.Position - center).Magnitude
			if distance <= range and distance < bestDistance then
				best, bestSoul, bestDistance = player, soul, distance
			end
		end
	end
	return best, bestSoul
end

local function resurrect(context: any)
	local caster: Model = context.Caster
	local r = context.Definition.Resurrect
	local center = context.Root.Position
	-- group content (FinderService): a downed dungeon / raid member in reach is raised on the spot
	for _, hook in ClassAbilities.ResurrectHooks do
		local ok, raised = pcall(hook, caster, center, r.Range, r.HealthFraction)
		if ok and typeof(raised) == "Instance" then
			local root = raised:FindFirstChild("HumanoidRootPart")
			fx({ Kind = "Resurrect", Caster = caster, Position = if root and root:IsA("BasePart") then root.Position else center })
			return
		end
	end
	local player, soul = nearestSoul(caster, center, r.Range)
	if player and soul then
		souls[player] = nil
		fx({ Kind = "SoulCleared", Id = soul.Id, Raised = true })
		pendingRevives[player] = {
			Position = soul.Position,
			Caster = caster,
			Until = os.clock() + REVIVE_TIMEOUT,
			Fraction = r.HealthFraction,
			Protect = r.Protect,
			SeenAt = nil,
		}
		fx({ Kind = "Resurrect", Caster = caster, Position = soul.Position, UserId = player.UserId })
		toast(player, `{caster.Name} is raising you...`, "Info")
		return
	end
	-- nobody to raise: a big group heal
	local heal = r.GroupHeal
	local healed = {}
	for model, combatant in CombatService.GetCombatants() do
		if combatant.Alive and (model == caster or CombatService.CanAffect(caster, model, "Allies"))
			and flat(combatant.Root.Position - center).Magnitude <= heal.Radius
		then
			CombatService.Heal(caster, model, heal.Heal)
			table.insert(healed, model)
		end
	end
	fx({ Kind = "ResurrectHeal", Caster = caster, Position = center, Radius = heal.Radius, Targets = healed })
end

-- Moves a raised player's body (once the world has it back) to where they fell.
local function tryRevive(player: Player, pending: Pending, t: number): boolean
	local character = player.Character
	local combatant = character and CombatService.Get(character)
	if not character or not combatant or not combatant.Alive or not MovementValidationService.IsTracked(character) then
		pending.SeenAt = nil
		return false
	end
	if not pending.SeenAt then
		pending.SeenAt = t
		return false
	end
	if t - pending.SeenAt < REVIVE_SETTLE then
		return false
	end
	local root = combatant.Root
	local at = pending.Position
	relocate(character, CFrame.new(at.X, at.Y + 0.25, at.Z) * root.CFrame.Rotation) -- the root height where they fell
	local maxHealth = character:GetAttribute("MaxHealth")
	local health = character:GetAttribute("Health")
	if type(maxHealth) == "number" and type(health) == "number" then
		character:SetAttribute("Health", math.max(health, maxHealth * pending.Fraction))
	end
	if pending.Protect > 0 then
		CharacterStateService.Apply(character, CombatTypes.Status.Invulnerable, pending.Protect)
	end
	fx({ Kind = "Revived", Target = character, Position = at })
	local casterPlayer = pending.Caster and Players:GetPlayerFromCharacter(pending.Caster)
	toastAt[player] = nil
	toast(player, "You have been resurrected.", "Info")
	if casterPlayer then
		toastAt[casterPlayer] = nil
		toast(casterPlayer, `{player.DisplayName} lives again.`, "Info")
	end
	return true
end

local function tick()
	local t = os.clock()
	for player, soul in souls do
		if not player.Parent or t > soul.Until or player:GetAttribute("InWorld") ~= true then
			souls[player] = nil
			fx({ Kind = "SoulCleared", Id = soul.Id, Raised = false })
		end
	end
	for player, pending in pendingRevives do
		if not player.Parent or t > pending.Until or player:GetAttribute("InWorld") ~= true then
			pendingRevives[player] = nil
		elseif tryRevive(player, pending, t) then
			pendingRevives[player] = nil
		end
	end
end

-- Entry points -------------------------------------------------------------------------------------------------------

local CASTS: { [string]: (any) -> () } = {
	Taunt = taunt,
	Backstab = backstab,
	Vent = vent,
	Resurrect = resurrect,
}

-- AbilityHandlers' SelfBuff handler, for a definition with ClassAbility.
function ClassAbilities.Cast(context: any)
	local fn = CASTS[context.Definition.ClassAbility]
	if fn then
		fn(context)
	end
end

local function castCheck(model: Model, definition: any, aimPoint: Vector3, player: Player?): (boolean?, string?)
	if definition.ClassAbility == "Backstab" then
		if not backstabTarget(model, aimPoint, definition.Backstab) then
			toast(player, "No enemy close enough to Backstab.")
			return false, "NoTarget"
		end
	end
	return true, nil
end

local function onCast(context: any)
	local definition = context.Definition
	if definition and definition.ClassAbility == "Execute" then
		fx({
			Kind = "Execute",
			Caster = context.Caster,
			Origin = context.Origin or context.Root.Position,
			Direction = context.Direction,
			Range = definition.Cone.Range,
		})
	end
end

-- Studio debug -------------------------------------------------------------------------------------------------------

local function debugTarget(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function debugLearn(name: any, abilityId: any): string
	local player = debugTarget(name)
	local profiles = getProfiles()
	local loadout = getLoadoutService()
	if not player or not profiles or not loadout then
		return "no player / ProfileService / LoadoutService"
	end
	local hero = profiles.Active(player)
	if type(hero) ~= "table" then
		return "no active hero (create one and enter the world)"
	end
	local id = abilityId
	if type(id) ~= "string" or id == "" then
		-- the hero's own class's
		for _, candidate in ABILITY_IDS do
			local entry = Codex.Get(candidate)
			if entry and entry.Class == hero.Class then
				id = candidate
			end
		end
	end
	local entry = Codex.Get(id)
	if not entry or not entry.ClassOnly then
		return `not a class-only ability: {tostring(id)} (Taunt, Execute, Backstab, Vent, Resurrect)`
	end
	if hero.Class ~= entry.Class then
		local ok, reason = loadout.ChangeClass(player, entry.Class)
		if not ok then
			return `ChangeClass {entry.Class} failed: {reason or "?"}`
		end
		hero = profiles.Active(player)
	end
	local slot = if entry.Group == "Ultimate" then "R" else "Q"
	local need = Codex.SlotUnlockLevel(slot)
	if (tonumber(hero.Level) or 1) < need then
		local progression = getProgression()
		if progression and type(progression.SetLevel) == "function" then
			pcall(progression.SetLevel, player, need)
		end
	end
	if not (type(hero.Abilities) == "table" and hero.Abilities[id]) then
		loadout.Grant(player, "Echo", { AbilityId = id })
	end
	local ok, reason = loadout.SetLoadout(player, slot, id)
	return `{id} ({entry.Class}) -> {slot}: {ok} {reason or ""}`
end

local function debugKill(name: any): string
	local player = debugTarget(name)
	local character = player and player.Character
	if not character or not CombatService.IsAlive(character) then
		return "no living character"
	end
	CombatService.Kill(character, nil)
	return `{player and player.Name} killed (soul: {player and player:GetAttribute("InWorld") == true})`
end

-- Start --------------------------------------------------------------------------------------------------------------

function ClassAbilities.Start()
	if started then
		return
	end
	started = true
	table.insert(CombatService.DamageFilters, executeFilter)
	table.insert(CombatService.DiedListeners, function(model: Model, killer: Model?)
		local ok, err = pcall(onDied, model, killer)
		if not ok then
			warn(`[ClassAbilities] {err}`)
		end
	end)
	local abilities = getAbilityService()
	if abilities and type(abilities.CastChecks) == "table" and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastChecks, castCheck)
		table.insert(abilities.CastListeners, onCast)
	else
		warn("[ClassAbilities] AbilityService hooks unavailable; Backstab won't check for a target.")
	end
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= TICK then
			acc = 0
			if next(souls) ~= nil or next(pendingRevives) ~= nil then
				tick()
			end
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		local soul = souls[player]
		if soul then
			fx({ Kind = "SoulCleared", Id = soul.Id, Raised = false })
		end
		souls[player] = nil
		pendingRevives[player] = nil
		toastAt[player] = nil
	end)
	local training = OnlineNet.Lazy("TrainingService")()
	if IS_STUDIO and training and type(training.RegisterDebugCommand) == "function" then
		training.RegisterDebugCommand("ClassAbility", debugLearn)
		training.RegisterDebugCommand("ClassKill", debugKill)
	end
end

return ClassAbilities
