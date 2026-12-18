-- Entry point for every client ability request.
--
-- Request: AbilityRequest:FireServer(slot: string, aimPoint: Vector3, pick: number?, origin: Vector3?)
-- pick: a Toggle's lit option, or the Combo step the client is on (see comboStep).
-- origin: where the client stands as it casts. Melee cones strike from it (if it is within reach of the
-- server's copy, see originAllowance), since the server's copy of a moving player trails it by their latency.
-- EndOnRecast abilities last until they run out or the slot is pressed again; their cooldown starts
-- when they end (the handler calls context.Hold).
-- Toggle abilities (definition.Toggle) take two presses: the first starts a shuffle (no cooldown),
-- the second fires the option lit at that moment (pick: the one the client saw lit).
-- Release: AbilityRelease:FireServer(slot: string, aimPoint: Vector3), sent by the client when its
-- local cast finishes. Casts with a CastTime aim at the release point (late aim), so a player can
-- wind up facing away and flick onto a target at the last moment. Without a release in time the
-- cast uses the caster's current facing. Instant abilities (dashes) aim at the request point.
-- Validation order: rate limit -> argument shape -> living combatant -> slot owns an ability ->
-- state (stun/silence/root/cast/dash) -> cooldown. Rejections are reported to the requester so its
-- predicted cooldown can be corrected; malformed or rate-limited requests are dropped silently.
-- AI bots press slots through the same validation (AbilityService.BotRequest), and get the outcome back
-- instead of an AbilityRejected event.
-- The ability in a slot comes from Shared/Loadout (a Pantheon Online hero's Ability_<slot> attribute, else the
-- champion kit, so arena / VS AI / practice / Trials are unchanged). A slot whose attribute is "" is locked (a hero
-- below its unlock level, or an empty loadout slot): its requests are rejected "Locked".
-- Nine Tails costs (definition.Tails) are only paid by a body with the Tails resource (Tamamo's Vessel: attribute
-- Tails); on any other body those abilities cost no tails. Hold-to-charge (ChargeStart) works for any slot whose
-- ability has Javelin.
-- AbilityService.CastListeners: { (context) -> () }, called (pcall'd) after every ability fires, with the cast
-- context (Caster, Player, Definition, Slot...); empty outside Pantheon Online (LoadoutService's rune OnCast effects).
-- AbilityService.CastChecks: { (model, definition, aimPoint, player?) -> (allowed?, reason?) }, run after the
-- cooldown check; false rejects the cast with that reason (Online ClassAbilities).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local RemoteGuard = require(script.Parent.RemoteGuard) -- the global per-player remote budget (ONLINE.md "Launch readiness")
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local AbilityDefinitions = require(ReplicatedStorage.Shared.AbilityDefinitions)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local Geometry = require(ReplicatedStorage.Shared.Util.Geometry)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local CooldownService = require(script.Parent.CooldownService)
local Handlers = require(script.Parent.AbilityHandlers)
local CounterService = require(script.Parent.CounterService)
local MovementValidationService = require(script.Parent.MovementValidationService)
local RodService = require(script.Parent.RodService)
local LagCompensation = require(script.Parent.LagCompensation)

local Remotes = ReplicatedStorage.Remotes
local CombatEvent = Remotes.CombatEvent

local AbilityService = {}

-- (context) -> (): run after an ability fires (header).
AbilityService.CastListeners = {} :: { (any) -> () }
-- (model, definition, aimPoint, player?) -> (allowed: boolean?, reason: string?): run before a cast is accepted;
-- returning false rejects it with `reason` (nothing paid). Empty outside Pantheon Online (ClassAbilities).
AbilityService.CastChecks = {} :: { (Model, any, Vector3, Player?) -> (boolean?, string?) }

local VALID_SLOTS = {}
for _, slot in CombatTypes.Slots do
	VALID_SLOTS[slot] = true
end
local MAX_COORDINATE = 10000

-- The ability in `slot` for this combatant (Shared/Loadout), or nil (and true) when the slot is locked: its
-- Ability_<slot> attribute is "".
local function slotAbility(model: Model, slot: string, championId: string?): (string?, boolean)
	if model:GetAttribute(Loadout.Attribute(slot)) == "" then
		return nil, true
	end
	return Loadout.AbilityId(model, slot, championId), false
end

-- Whether this body pays Nine Tails costs (Tamamo's Vessel carries the Tails attribute; CombatService.Register).
local function paysTails(model: Model): boolean
	return model:GetAttribute("Tails") ~= nil
end

type Bucket = { Tokens: number, Last: number }
local buckets: { [Player]: Bucket } = {}
local stats = { Accepted = 0, Rejected = 0, Malformed = 0, RateLimited = 0, Released = 0, ReleaseTimeouts = 0, Cancelled = 0, CountersEnded = 0 }

type PendingCast = {
	Slot: string,
	Token: number,
	EarliestRelease: number, -- os.clock() before which a release is held until this time
	ReleasePoint: Vector3?,
	Finished: boolean,
	Finish: (() -> ())?,
	Dash: boolean?, -- a braced dash, whose travel was authorised when the cast started
	Cancellable: boolean, -- false: the Cancel Cast key is ignored (definition.Cancellable)
}
-- By requester: the Player, or an AI bot's Model.
local pendingCasts: { [any]: PendingCast } = {}

-- Toggle = { Interval, Duration, MoveSpeedMultiplier, Options }: the first press starts a shuffle through
-- Options choices, one lit every Interval seconds (by server time from StartedAt); the caster moves at
-- MoveSpeedMultiplier meanwhile. The second press fires the ability with the lit one (context.Pick) and
-- starts its cooldown. The shuffle ends by itself after Duration (no cooldown), or with the Cancel Cast
-- key. Everyone hears ToggleStarted / ToggleEnded.
type Toggle = { Slot: string, AbilityId: string, StartedAt: number }
local toggles: { [Model]: Toggle } = setmetatable({}, { __mode = "k" }) :: any
-- How long after the lit choice changes a press still counts for the one before (network latency).
local TOGGLE_GRACE = 0.3

local function endToggle(model: Model, reason: string)
	local active = toggles[model]
	if not active then
		return
	end
	toggles[model] = nil
	CharacterStateService.Remove(model, CombatTypes.Status.Encumbered)
	CombatEvent:FireAllClients("ToggleEnded", { Caster = model, Slot = active.Slot, AbilityId = active.AbilityId, Reason = reason })
end

local function startToggle(model: Model, slot: string, abilityId: string, toggle)
	local entry: Toggle = { Slot = slot, AbilityId = abilityId, StartedAt = workspace:GetServerTimeNow() }
	toggles[model] = entry
	CharacterStateService.BeginEncumber(model, toggle.Duration, toggle.MoveSpeedMultiplier)
	CombatEvent:FireAllClients("ToggleStarted", {
		Caster = model,
		Slot = slot,
		AbilityId = abilityId,
		StartedAt = entry.StartedAt,
		Interval = toggle.Interval,
		Duration = toggle.Duration,
	})
	task.delay(toggle.Duration, function()
		if toggles[model] == entry then
			endToggle(model, "Timeout")
		end
	end)
end

-- The option lit now (1-based); the client's claim is taken if it was lit within TOGGLE_GRACE.
local function litOption(entry: Toggle, toggle, claimed: any): number
	local elapsed = workspace:GetServerTimeNow() - entry.StartedAt
	local step = math.floor(elapsed / toggle.Interval)
	local lit = step % toggle.Options + 1
	if typeof(claimed) == "number" and claimed == (step - 1) % toggle.Options + 1 and elapsed - step * toggle.Interval <= TOGGLE_GRACE then
		return claimed
	end
	return lit
end

-- Sustained effects (definition.EndOnRecast) by caster and slot. End(reason) finishes the effect and
-- starts the slot's cooldown; pressing the slot again calls it (after SUSTAIN_MIN, so a double tap
-- does not end it at once). The owner's client hears the window as a RecastWindow.
type Sustain = { StartedAt: number, End: (reason: string) -> () }
local sustains: { [Model]: { [string]: Sustain } } = setmetatable({}, { __mode = "k" }) :: any
local SUSTAIN_MIN = 0.3

-- context.Hold(duration, finish): keeps the effect up for `duration` seconds or until recast, then
-- calls finish(reason) ("Expired", "Recast" or "Died") and starts the cooldown.
local function holdFor(player: Player?, model: Model, slot: string, definition)
	return function(duration: number, finish: (reason: string) -> ())
		local bySlot = sustains[model] or {}
		sustains[model] = bySlot
		local entry: Sustain
		entry = {
			StartedAt = os.clock(),
			End = function(reason: string)
				if bySlot[slot] ~= entry then
					return
				end
				bySlot[slot] = nil
				finish(reason)
				if slot ~= "Forced" then
					if player then
						CombatEvent:FireClient(player, "RecastWindow", { Slot = slot, EndsAt = 0 })
					end
					CooldownService.Start(model, slot, definition.Cooldown, player)
				end
			end,
		}
		bySlot[slot] = entry
		if player and slot ~= "Forced" then
			CombatEvent:FireClient(player, "RecastWindow", { Slot = slot, EndsAt = workspace:GetServerTimeNow() + duration })
		end
		task.delay(duration, entry.End, "Expired")
	end
end

local function takeToken(player: Player): boolean
	local now = os.clock()
	local bucket = buckets[player]
	if not bucket then
		bucket = { Tokens = Config.Combat.RequestBurst, Last = now }
		buckets[player] = bucket
	end
	bucket.Tokens = math.min(bucket.Tokens + (now - bucket.Last) * Config.Combat.RequestRate, Config.Combat.RequestBurst)
	bucket.Last = now
	if bucket.Tokens < 1 then
		return false
	end
	bucket.Tokens -= 1
	return true
end

local function isFiniteVector(value: any): boolean
	if typeof(value) ~= "Vector3" then
		return false
	end
	for _, component in { value.X, value.Y, value.Z } do
		-- NaN fails both comparisons.
		if not (component >= -MAX_COORDINATE and component <= MAX_COORDINATE) then
			return false
		end
	end
	return true
end

local function reject(player: Player?, slot: string, reason: string, character: Model?)
	stats.Rejected += 1
	if not player then
		return -- a bot (or server tooling): the reason is returned to it instead
	end
	CombatEvent:FireClient(player, "AbilityRejected", {
		Slot = slot,
		Reason = reason,
		ReadyAt = if character then CooldownService.GetReadyAt(character, slot) else 0,
		ChargesFullAt = if character then CooldownService.GetChargesFullAt(character, slot) else 0,
	})
end

-- Planar unit direction from the root toward aimPoint (facing when degenerate), and the floor
-- point along it clamped to the ability's Range (or exactly Range away with FixedRange).
local function aimFrom(root: BasePart, aimPoint: Vector3, definition, from: Vector3?): (Vector3, Vector3)
	local position = from or root.Position
	local flat = Geometry.Flatten(aimPoint - position)
	local direction = if flat.Magnitude > 0.01 then flat.Unit else Geometry.Flatten(root.CFrame.LookVector).Unit
	local reach = if definition.FixedRange then definition.Range else math.min(flat.Magnitude, definition.Range or math.huge)
	local targetPoint = Geometry.Flatten(position) + direction * reach + Vector3.new(0, Config.Arena.FloorY, 0)
	return direction, targetPoint
end

-- How far a client's claimed origin may sit from the server's copy: slack plus the distance they could
-- cover in their round trip, at the faster of their walk speed and their recent real speed (a dash).
local function originAllowance(player: Player, model: Model, humanoid: Humanoid): number
	local combat = Config.Combat
	local lag = math.clamp(LagCompensation.RoundTrip(player), combat.OriginLagMin, combat.OriginLagMax)
	local speed = math.max(humanoid.WalkSpeed, LagCompensation.RecentSpeed(model, 0.2))
	return math.min(combat.OriginSlack + speed * lag, combat.OriginTolerance)
end

-- Combo abilities (definition.Combo): each use advances to the next step, resetting to the first
-- after the last step or when Combo.Window seconds pass between uses. A step overrides the base
-- definition's fields (Cone, Damage, CastTime, Cooldown, ...), so the rest of the cast pipeline
-- treats it as an ordinary ability. PrimeCombo (on another ability) sets the next step directly.
-- PrimedUntil: a primed step waits this long instead of Combo.Window.
local comboState: { [Model]: { Step: number, LastAt: number, PrimedUntil: number? } } = setmetatable({}, { __mode = "k" }) :: any

-- Recast (definition.Recast): after a teleport dash, its slot can be used again within Recast.Window
-- seconds, whatever its cooldown, to return to where the dash started (swapping places with the rod
-- it left there, if that is still standing). The owner's client hears when the window opens and
-- closes ("RecastWindow").
type Recast = { Origin: Vector3, Rod: RodService.Rod?, Until: number }
local recasts: { [Model]: { [string]: Recast } } = setmetatable({}, { __mode = "k" }) :: any

local function setRecast(player: Player?, model: Model, slot: string, origin: Vector3?, window: number, rod: RodService.Rod?)
	local bySlot = recasts[model] or {}
	recasts[model] = bySlot
	local entry = if origin then { Origin = origin, Rod = rod, Until = os.clock() + window } else nil
	bySlot[slot] = entry
	if player then
		CombatEvent:FireClient(player, "RecastWindow", { Slot = slot, EndsAt = if origin then workspace:GetServerTimeNow() + window else 0 })
	end
	if entry then
		task.delay(window, function()
			if bySlot[slot] == entry then
				setRecast(player, model, slot, nil, 0)
			end
		end)
	end
end

-- The recast: back to where the dash started. A rod still standing there swaps places with the caster.
local function recastReturn(model: Model, root: BasePart, definition, recast: Recast)
	local from = root.Position
	local origin = recast.Origin
	local rod = recast.Rod
	if rod and RodService.IsStanding(rod) then
		origin = rod.Position
		RodService.Move(rod, from)
	end
	local destination = Vector3.new(origin.X, from.Y, origin.Z)
	MovementValidationService.Teleport(model, CFrame.new(destination) * root.CFrame.Rotation)
	CharacterStateService.Remove(model, CombatTypes.Status.Invisible)
	CombatEvent:FireAllClients("Dash", {
		Caster = model,
		AbilityId = definition.Id,
		From = from,
		To = destination,
		Startup = 0,
		Duration = 0,
		Teleport = true,
	})
end

-- Runs the ability's effect, then plants the caster for definition.PlantedTime, keeps them slowed for
-- definition.Encumber, primes their combo for definition.PrimeCombo and opens a Recast window.
local function fire(handler, context)
	local origin = context.Root.Position
	local definition = context.Definition
	-- cosmetic: clients pose the caster's body for the release / press
	CombatEvent:FireAllClients("AbilityFired", {
		Caster = context.Caster,
		AbilityId = definition.Id,
		ComboStep = context.ComboStep or 0,
		Direction = context.Direction,
		TargetPoint = context.TargetPoint,
	})
	handler(context)
	if #AbilityService.CastListeners > 0 then
		for _, listener in AbilityService.CastListeners do
			local ok, err = pcall(listener, context)
			if not ok then
				warn(`[AbilityService] cast listener failed: {err}`)
			end
		end
	end
	definition = context.Definition
	if definition.Recast and context.Slot ~= "Forced" then
		setRecast(context.Player, context.Caster, context.Slot, origin, definition.Recast.Window, context.PlantedRod)
	end
	local planted = definition.PlantedTime
	if planted and CombatService.IsAlive(context.Caster) then
		CharacterStateService.Apply(context.Caster, CombatTypes.Status.Planted, planted)
	end
	local encumber = definition.Encumber
	if encumber and CombatService.IsAlive(context.Caster) then
		CharacterStateService.BeginEncumber(context.Caster, encumber.Duration, encumber.Multiplier)
	end
	local prime = definition.PrimeCombo
	if prime then
		local now = os.clock()
		comboState[context.Caster] = { Step = prime.Step - 1, LastAt = now, PrimedUntil = now + prime.Window }
	end
end

-- Airborne casts: the caster's client lifts them (AbilityController); they are invulnerable until they
-- come down as the cast ends, and may be that high above the floor meanwhile.
local function beginAirborne(model: Model, definition)
	local airborne = definition.Airborne
	if airborne then
		CombatService.ApplyStatus(nil, model, CombatTypes.Status.Invulnerable, definition.CastTime)
		MovementValidationService.GrantHeight(model, airborne.Height + 1, definition.CastTime + Config.Combat.ReleaseGrace + 1)
	end
end

-- The client tracks its combo too (so it can predict a step that dashes). Latency can put the two either
-- side of the Window's edge, so the client's step wins a close call: within COMBO_TOLERANCE of the edge.
local COMBO_TOLERANCE = 0.25

local function comboStep(model: Model, definition, claimed: any?): (any, number?)
	local combo = definition.Combo
	if not combo then
		return definition, nil
	end
	local now = os.clock()
	local state = comboState[model]
	local step = 1
	local waiting = state and (now - state.LastAt <= combo.Window or (state.PrimedUntil ~= nil and now <= state.PrimedUntil))
	if state and waiting and state.Step < #combo.Steps then
		step = state.Step + 1
	end
	if typeof(claimed) == "number" and claimed ~= step and state and state.PrimedUntil == nil
		and math.abs(now - state.LastAt - combo.Window) <= COMBO_TOLERANCE
		and (claimed == 1 or (claimed == state.Step + 1 and state.Step < #combo.Steps))
	then
		step = claimed
	end
	comboState[model] = { Step = step, LastAt = now }
	local variant = table.clone(definition)
	for key, value in combo.Steps[step] do
		variant[key] = value
	end
	return variant, step
end

-- The outcome of a request, returned to bots: { Ok, Reason, Fired }, Fired = { Definition, Direction,
-- AimPoint, TargetPoint, CastTime } for an ability that started (nil for a recast, a toggle start or a
-- sustain end).
export type Outcome = { Ok: boolean, Reason: string, Fired: { [string]: any }? }

local function outcome(ok: boolean, reason: string, fired: { [string]: any }?): Outcome
	return { Ok = ok, Reason = reason, Fired = fired }
end

-- The AI bots' danger map (BotIntel), when that service exists.
local function botIntel(): any?
	local module = script.Parent:FindFirstChild("BotIntel")
	return if module then require(module) :: any else nil
end

-- Champion services (Services/Champions/<Champ>Service), required when first needed.
local function championService(name: string): any
	return require((script.Parent :: any).Champions[name .. "Service"]) :: any
end

-- The AI bots read the wind-up of an area or a long cone as an area about to be hit (BotIntel).
-- Pantheon Online: a melee basic attack steps the hero forward as it winds up (Config.Movement.MeleeLunge), so
-- swings close small gaps and feel weighty. It stops StopShort studs before the nearest enemy ahead (never runs
-- into or through them) and is driven by the caster's own client.
local function meleeLunge(player: Player?, model: Model, root: BasePart, direction: Vector3, definition)
	local tuning = Config.Movement.MeleeLunge
	if not tuning or not player or not (player:GetAttribute("InWorld") == true or player:GetAttribute("InOnlineRun") == true) then
		return
	end
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 1e-3 then
		return
	end
	flat = flat.Unit
	local distance = tuning.Distance
	local reach = (definition.Cone and definition.Cone.Range or 7) + tuning.Distance
	local origin = root.Position
	for other, combatant in CombatService.GetCombatants() do
		if other ~= model and combatant.Alive and CombatService.CanAffect(model, other, "Enemies") then
			local offset = combatant.Root.Position - origin
			local ahead = offset.X * flat.X + offset.Z * flat.Z
			if ahead > 0 and ahead < reach then
				local side = math.abs(offset.X * flat.Z - offset.Z * flat.X)
				if side < 3.5 then
					distance = math.min(distance, ahead - tuning.StopShort)
				end
			end
		end
	end
	if distance >= 0.4 then
		-- The caster's own client drives the step (DrivePush) and validation simply allows the extra travel. Not a
		-- ForcedMovementService push: that pins the hero to the push's end point, which snapped them back when they
		-- kept walking through the swing.
		local duration = tuning.Duration * distance / tuning.Distance
		MovementValidationService.GrantDisplacement(model, distance + 1.5, duration + 1)
		CombatEvent:FireClient(player, "DrivePush", { Target = model, Velocity = flat * (distance / duration), Duration = duration })
	end
end

local function markWindUp(model: Model, root: BasePart, definition, direction: Vector3, targetPoint: Vector3)
	local intel = botIntel()
	if not intel then
		return
	end
	local area = definition.Area
	if type(area) == "table" and area.Radius and definition.Targeting == CombatTypes.Targeting.SelfArea then
		intel.Mark(model, root.Position, area.Radius, definition.CastTime + 0.2)
	elseif type(area) == "table" and area.Radius and definition.Targeting == CombatTypes.Targeting.GroundArea and definition.Affects ~= "Allies" then
		intel.Mark(model, targetPoint, area.Radius, definition.CastTime + (area.Warning or 0) + 0.2)
	elseif type(definition.Cone) == "table" and definition.CastTime >= 0.4 then
		local coneRange = definition.Cone.Range
		intel.Mark(model, root.Position + direction * coneRange * 0.5, coneRange * 0.55, definition.CastTime + 0.1)
	end
end

-- A request to use `slot`, from a player (whose character casts) or an AI bot (`bot` true, player nil, its
-- model given). Bots go through exactly the same checks; they are only spared the rate limit and the
-- client origin, and get the outcome returned. Pending casts are keyed by the requester: the Player, or
-- the bot's Model.
local function handleRequest(player: Player?, character: Model?, slot: any, aimPoint: any, pick: any, origin: any, bot: boolean): Outcome
	if not bot and not takeToken(player :: Player) then
		stats.RateLimited += 1
		return outcome(false, "RateLimited")
	end
	if typeof(slot) ~= "string" or not VALID_SLOTS[slot] or not isFiniteVector(aimPoint) then
		stats.Malformed += 1
		return outcome(false, "Malformed")
	end

	local combatant = CombatService.Get(character)
	if not combatant or not combatant.Alive then
		reject(player, slot, "Dead")
		return outcome(false, "Dead")
	end
	local abilityId, locked = slotAbility(combatant.Model, slot, combatant.ChampionId)
	if not abilityId then
		local why = if locked then "Locked" else "NoAbility"
		reject(player, slot, why)
		return outcome(false, why)
	end
	local definition = AbilityDefinitions[abilityId]

	local model = combatant.Model
	local requester: any = if bot then model else player
	-- A sustained effect of this slot: the press ends it.
	local held = sustains[model] and sustains[model][slot]
	if held then
		if os.clock() - held.StartedAt >= SUSTAIN_MIN then
			stats.Accepted += 1
			held.End("Recast")
			return outcome(true, "Recast")
		end
		return outcome(false, "TooSoon")
	end
	local ok, reason = CharacterStateService.CanUse(model, slot, definition)
	if not ok then
		reject(player, slot, reason :: string, model)
		return outcome(false, reason :: string)
	end
	local recast = recasts[model] and recasts[model][slot]
	if recast and os.clock() <= recast.Until + Config.Combat.CooldownTolerance then
		stats.Accepted += 1
		setRecast(player, model, slot, nil, 0)
		recastReturn(model, combatant.Root, definition, recast)
		return outcome(true, "Recast")
	end
	if not CooldownService.IsReady(model, slot, Config.Combat.CooldownTolerance) then
		reject(player, slot, "Cooldown", model)
		return outcome(false, "Cooldown")
	end
	if definition.Charges and not CooldownService.HasCharge(model, slot, definition.Charges, Config.Combat.CooldownTolerance) then
		reject(player, slot, "Cooldown", model)
		return outcome(false, "Cooldown")
	end
	if definition.Storm and #RodService.OwnedBy(model) == 0 then
		reject(player, slot, "NoRods", model)
		return outcome(false, "NoRods")
	end
	-- pre-cast checks (Online ClassAbilities: Backstab needs an enemy in reach); before any cost is paid
	for _, check in AbilityService.CastChecks do
		local okCheck, allowed, why = pcall(check, model, definition, aimPoint, player)
		if okCheck and allowed == false then
			local reasonText = if type(why) == "string" then why else "Invalid"
			reject(player, slot, reasonText, model)
			return outcome(false, reasonText)
		end
	end
	if definition.Tails and paysTails(model) and not championService("Tamamo").CanPay(model, definition) then
		-- Tamamo's Nine Tails
		reject(player, slot, "NoTails", model)
		return outcome(false, "NoTails")
	end
	local toggle = definition.Toggle
	local litPick: number? = nil
	if toggle then
		local active = toggles[model]
		if not active or active.Slot ~= slot then
			stats.Accepted += 1
			startToggle(model, slot, abilityId, toggle)
			return outcome(true, "Toggle")
		end
		litPick = litOption(active, toggle, pick)
		endToggle(model, "Used")
	end

	local root = combatant.Root
	local step
	definition, step = comboStep(model, definition, if toggle then nil else pick)
	-- a melee cone (or a colliding dash, like a lunge) starts from where the caster's client stands, if
	-- that is plausible. AimAtCursor (Liora's Tumble): the dash runs from where the client stands toward
	-- its cursor, so the roll goes exactly where the player pointed.
	local collides = definition.Dash and definition.Dash.Collide and not definition.Dash.Collide.Carry and not definition.Dash.Teleport
	local castOrigin: Vector3? = nil
	if not bot and player and (definition.Targeting == CombatTypes.Targeting.Cone or collides or definition.AimAtCursor)
		and isFiniteVector(origin)
		and Geometry.Flatten(origin - root.Position).Magnitude <= originAllowance(player, model, combatant.Humanoid)
	then
		castOrigin = Vector3.new(origin.X, root.Position.Y, origin.Z)
	end
	local direction, targetPoint = aimFrom(root, aimPoint, definition, castOrigin)

	stats.Accepted += 1
	if not definition.EndOnRecast then
		CooldownService.Start(model, slot, definition.Cooldown, player)
	end
	if definition.Charges then
		CooldownService.UseCharge(model, slot, definition.Charges, player)
	end
	if definition.Tails and paysTails(model) then
		championService("Tamamo").Spend(model, definition)
	end
	-- Acting reveals an invisible combatant.
	CharacterStateService.Remove(model, CombatTypes.Status.Invisible)

	local context = {
		Caster = model,
		Root = root,
		Player = player,
		Definition = definition,
		Slot = slot,
		Direction = direction,
		AimPoint = aimPoint,
		TargetPoint = targetPoint,
		ComboStep = step,
		Pick = litPick,
		Origin = castOrigin,
		Rewind = LagCompensation.RewindFor(player),
		Hold = holdFor(player, model, slot, definition),
		OnBeat = nil :: any,
	}
	if CombatService.PassiveOf(model) == "Lyra" then
		-- Tempo: judged at the request (LyraService.Judge); an Online hero's passive follows its patron
		context.OnBeat = championService("Lyra").Judge(model, player, bot, definition)
	end
	local handler = Handlers[definition.Targeting]
	local fired = {
		Definition = definition,
		Direction = direction,
		AimPoint = aimPoint,
		TargetPoint = targetPoint,
		CastTime = definition.CastTime,
	}

	if definition.CastTime <= 0 then
		fire(handler, context)
		return outcome(true, "", fired)
	end

	local token = CharacterStateService.BeginCast(
		model,
		definition.CastTime + Config.Combat.ReleaseGrace,
		definition.CastMoveSpeedMultiplier,
		definition.Interruptible
	)
	-- A braced dash: the caster's client starts the dash the moment its cast ends, before the release
	-- reaches the server, so its travel is authorised now (executeDash then does not add it again).
	if CombatTypes.MovementTargeting[definition.Targeting] then
		local dash = definition.Dash
		local window = definition.CastTime + Config.Combat.ReleaseGrace + dash.Startup + dash.Duration + dash.Recovery + 1
		MovementValidationService.GrantDisplacement(model, dash.Distance + 3, window)
		context.DisplacementGranted = true
	end
	beginAirborne(model, definition)
	CombatEvent:FireAllClients("CastStarted", {
		Caster = model,
		AbilityId = abilityId,
		Duration = definition.CastTime,
		Origin = root.Position,
		Direction = direction,
		TargetPoint = targetPoint,
		ComboStep = step,
		Cone = definition.Cone, -- a combo step may change the cone
	})
	markWindUp(model, root, definition, direction, targetPoint)
	if slot == "Primary" and definition.Targeting == CombatTypes.Targeting.Cone then
		meleeLunge(player, model, root, direction, definition)
	end
	if slot ~= "Primary" and definition.Targeting == CombatTypes.Targeting.DirectionalProjectile and definition.Projectile then
		-- a skillshot winding up (clients show its cast indicator to everyone): bots may side-step out of its lane
		local intel = botIntel()
		if intel then
			intel.MarkLane(model, definition.Projectile.Radius, definition.Projectile.Range, definition.CastTime + 0.05)
		end
	end

	local pending: PendingCast = {
		Slot = slot,
		Token = token,
		EarliestRelease = os.clock() + definition.CastTime - Config.Combat.ReleaseEarlyTolerance,
		ReleasePoint = nil,
		Finished = false,
		Finish = nil,
		Dash = context.DisplacementGranted,
		Cancellable = definition.Cancellable ~= false,
	}
	pending.Finish = function()
		if pending.Finished then
			return
		end
		pending.Finished = true
		if pendingCasts[requester] == pending then
			pendingCasts[requester] = nil
		end
		if not CharacterStateService.EndCast(model, token) or not CombatService.IsAlive(model) then
			return
		end
		-- Re-aim from where the caster stands now.
		local finalAim = pending.ReleasePoint or (root.Position + Geometry.Flatten(root.CFrame.LookVector) * (aimPoint - root.Position).Magnitude)
		if pending.ReleasePoint then
			stats.Released += 1
		else
			stats.ReleaseTimeouts += 1
		end
		context.Direction, context.TargetPoint = aimFrom(root, finalAim, definition)
		context.AimPoint = finalAim
		fire(handler, context)
	end
	pendingCasts[requester] = pending

	-- A release that arrived early fires at the earliest allowed time; none at all fires on timeout.
	task.delay(math.max(pending.EarliestRelease - os.clock(), 0), function()
		if pending.ReleasePoint then
			(pending.Finish :: () -> ())()
		end
	end)
	task.delay(definition.CastTime + Config.Combat.ReleaseGrace, pending.Finish :: () -> ())
	return outcome(true, "", fired)
end

local function onRequest(player: Player, slot: any, aimPoint: any, pick: any, origin: any)
	handleRequest(player, player.Character, slot, aimPoint, pick, origin, false)
end

-- The release for the requester's cast in progress (it fires at aimPoint). Returns whether it was taken.
local function releaseFor(requester: any, slot: any, aimPoint: any): boolean
	if typeof(slot) ~= "string" or not isFiniteVector(aimPoint) then
		stats.Malformed += 1
		return false
	end
	local pending = pendingCasts[requester]
	if not pending or pending.Slot ~= slot or pending.ReleasePoint then
		return false -- stale (interrupted, timed out) or duplicate release
	end
	pending.ReleasePoint = aimPoint
	if os.clock() >= pending.EarliestRelease then
		(pending.Finish :: () -> ())()
	end
	return true
end

local function onRelease(player: Player, slot: any, aimPoint: any)
	if not takeToken(player) then
		stats.RateLimited += 1
		return
	end
	releaseFor(player, slot, aimPoint)
end

-- Cancels a pending wind-up before it fires and refunds its cooldown. `requester` keys pendingCasts
-- (the Player, or a bot's Model); `player` is nil for bots. Returns whether it was cancelled.
local function cancelWindup(requester: any, player: Player?, combatant: any, pending: any): boolean
	local model = combatant.Model
	if not pending.Cancellable or not CharacterStateService.CancelCast(model) then
		return false
	end
	pending.Finished = true
	pendingCasts[requester] = nil
	stats.Cancelled += 1
	if pending.Dash then
		MovementValidationService.RevokeDisplacement(model) -- the braced dash's authorised travel
	end
	CooldownService.Reset(model, pending.Slot, player)
	local cancelledId = slotAbility(model, pending.Slot, combatant.ChampionId)
	local cancelled = cancelledId and AbilityDefinitions[cancelledId]
	if cancelled and cancelled.Tails and paysTails(model) then
		championService("Tamamo").Refund(model, cancelled) -- Nine Tails: a cancelled wind-up gives its tails back
	end
	CombatEvent:FireAllClients("CastCancelled", { Target = model, Slot = pending.Slot })
	return true
end

-- The Cancel Cast key. During a wind-up it cancels the cast before it fires and refunds the
-- ability's cooldown; during a counter stance it ends the stance early.
local function onCancel(player: Player)
	if not takeToken(player) then
		stats.RateLimited += 1
		return
	end
	local pending = pendingCasts[player]
	local combatant = CombatService.Get(player.Character)
	if not combatant then
		return
	end
	if toggles[combatant.Model] then
		endToggle(combatant.Model, "Cancelled")
		return
	end
	if not pending or pending.Finished then
		if CounterService.Cancel(combatant.Model) then
			stats.CountersEnded += 1
		end
		return
	end
	cancelWindup(player, player, combatant, pending)
end

-- Server-initiated cast for bots and Studio debug tooling. Skips request validation and cooldowns;
-- aims at aimPoint when the cast starts (bots have no cursor to release).
function AbilityService.ForceCast(model: Model, abilityId: string, aimPoint: Vector3)
	local combatant = CombatService.Get(model)
	local definition = AbilityDefinitions[abilityId]
	assert(combatant and combatant.Alive, `{model.Name} is not a living combatant`)
	assert(definition, `Unknown ability {abilityId}`)
	local step
	definition, step = comboStep(model, definition)
	local root = combatant.Root
	local direction, targetPoint = aimFrom(root, aimPoint, definition)
	CharacterStateService.Remove(model, CombatTypes.Status.Invisible)
	local context = {
		Caster = model,
		Root = root,
		Player = combatant.Player,
		Definition = definition,
		Slot = "Forced",
		Direction = direction,
		AimPoint = aimPoint,
		TargetPoint = targetPoint,
		ComboStep = step,
		Hold = holdFor(nil, model, "Forced", definition),
		OnBeat = nil :: any,
	}
	if CombatService.PassiveOf(model) == "Lyra" then
		context.OnBeat = championService("Lyra").Judge(model, nil, true, definition)
	end
	local handler = Handlers[definition.Targeting]
	if definition.CastTime <= 0 then
		fire(handler, context)
		return
	end
	local token = CharacterStateService.BeginCast(model, definition.CastTime, definition.CastMoveSpeedMultiplier, definition.Interruptible)
	beginAirborne(model, definition)
	CombatEvent:FireAllClients("CastStarted", {
		Caster = model,
		AbilityId = abilityId,
		Duration = definition.CastTime,
		Origin = root.Position,
		Direction = direction,
		TargetPoint = targetPoint,
		ComboStep = step,
		Cone = definition.Cone, -- a combo step may change the cone
	})
	task.delay(definition.CastTime, function()
		if CharacterStateService.EndCast(model, token) and CombatService.IsAlive(model) then
			fire(handler, context)
		end
	end)
end

-- AI bots (BotService) -------------------------------------------------------------------------------

-- A bot presses `slot` aiming at `aimPoint`, through the same checks as a player. Returns the Outcome.
function AbilityService.BotRequest(model: Model, slot: string, aimPoint: Vector3, pick: any?): Outcome
	return handleRequest(nil, model, slot, aimPoint, pick, nil, true)
end

-- A bot's late aim: the point its cast in progress fires at. Returns whether it was taken.
function AbilityService.BotRelease(model: Model, slot: string, aimPoint: Vector3): boolean
	return releaseFor(model, slot, aimPoint)
end

-- Whether the bot's slot is off cooldown (and has a charge) right now.
function AbilityService.BotReady(model: Model, slot: string): boolean
	local combatant = CombatService.Get(model)
	local abilityId = combatant and slotAbility(model, slot, combatant.ChampionId)
	local definition = abilityId and AbilityDefinitions[abilityId]
	if not definition or not CooldownService.IsReady(model, slot, 0) then
		return false
	end
	return not definition.Charges or CooldownService.HasCharge(model, slot, definition.Charges, 0)
end

-- Whether the bot holds a sustained effect (Burrow, a ring wall) or a running Toggle on `slot`.
function AbilityService.BotHolding(model: Model, slot: string): boolean
	if sustains[model] and sustains[model][slot] then
		return true
	end
	local toggle = toggles[model]
	return toggle ~= nil and toggle.Slot == slot
end

-- Forgets a bot's cast in progress (it left the game).
function AbilityService.ForgetBot(model: Model)
	pendingCasts[model] = nil
end

-- A bot's Cancel Cast (Godot abilities.on_cancel(-cid)): cancels its wind-up and refunds the cooldown.
function AbilityService.BotCancel(model: Model): boolean
	local pending = pendingCasts[model]
	local combatant = CombatService.Get(model)
	if not combatant or not pending or pending.Finished then
		return false
	end
	return cancelWindup(model, nil, combatant, pending)
end

-- A bot's open recast window on `slot` (Godot abilities._recasts): { Origin, Until (os.clock) } or nil.
function AbilityService.BotRecast(model: Model, slot: string): { Origin: Vector3, Until: number }?
	local entry = recasts[model] and recasts[model][slot]
	if entry and entry.Until > os.clock() then
		return { Origin = entry.Origin, Until = entry.Until }
	end
	return nil
end

function AbilityService.GetStats()
	return table.clone(stats)
end

function AbilityService.Start()
	for id, definition in AbilityDefinitions do
		assert(Handlers[definition.Targeting], `Ability {id} uses targeting {definition.Targeting}, which has no handler`)
	end

	CharacterStateService.Interrupted:Connect(function(model)
		CombatEvent:FireAllClients("Interrupted", { Target = model })
	end)
	CombatService.Died:Connect(function(model)
		endToggle(model, "Died")
		for _, entry in table.clone(sustains[model] or {}) do
			entry.End("Died")
		end
	end)

	Remotes.AbilityRequest.OnServerEvent:Connect(RemoteGuard.Wrap("AbilityRequest", onRequest))
	Remotes.AbilityRelease.OnServerEvent:Connect(RemoteGuard.Wrap("AbilityRelease", onRelease))
	Remotes.CancelCast.OnServerEvent:Connect(RemoteGuard.Wrap("CancelCast", onCancel))
	-- ChargeStart:FireServer(slot): a hold-to-charge press (Skadi's Frost Javelin); the release is the
	-- AbilityRequest. Created here since the Remotes folder lives in the place, not the repo.
	local chargeStart = Remotes:FindFirstChild("ChargeStart")
	if not chargeStart then
		chargeStart = Instance.new("RemoteEvent")
		chargeStart.Name = "ChargeStart"
		chargeStart.Parent = Remotes
	end
	local chargeRemote = chargeStart :: RemoteEvent
	chargeRemote.OnServerEvent:Connect(RemoteGuard.Wrap("Charge", function(player: Player, slot: any)
		if not takeToken(player) or typeof(slot) ~= "string" or not VALID_SLOTS[slot] then
			return
		end
		local combatant = CombatService.Get(player.Character)
		if combatant and combatant.Alive then
			-- any slot whose ability charges (definition.Javelin; SkadiService.BeginCharge checks it)
			local abilityId = slotAbility(combatant.Model, slot, combatant.ChampionId)
			local definition = abilityId and AbilityDefinitions[abilityId]
			if definition and definition.Javelin then
				championService("Skadi").BeginCharge(player, combatant.Model, slot)
			end
		end
	end))
	Players.PlayerRemoving:Connect(function(player)
		buckets[player] = nil
		pendingCasts[player] = nil
	end)
end

return AbilityService
