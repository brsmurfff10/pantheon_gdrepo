-- Timed combat statuses (Casting, Dashing, Stunned, Silenced, Rooted, Invulnerable, Countering, ...),
-- cast tokens for interrupts, and the derived MoveSpeed.
--
-- Each active status is mirrored to the character as attribute "Status_<Name>" = server end time
-- (workspace:GetServerTimeNow()) so clients can predict restrictions and render indicators.
-- This service does no team/immunity checks; callers go through CombatService.ApplyStatus for hostile effects.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local Status = CombatTypes.Status

-- Speed while Slowed, as a fraction of what it would otherwise be.
local SLOW_MULTIPLIER = 0.8

local CharacterStateService = {}
CharacterStateService.Interrupted = Signal.new() -- (model)

type State = {
	Statuses: { [string]: number }, -- status -> end time
	CastToken: number,
	CastMoveMultiplier: number,
	CastInterruptible: boolean,
	CounterMoveMultiplier: number,
	PhaseMoveMultiplier: number,
	BurrowMoveMultiplier: number,
	HasteMultiplier: number,
	EncumberMultiplier: number,
	SnareStart: number,
	SnareDuration: number,
	BaseMoveSpeed: number,
}

local states: { [Model]: State } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function getState(model: Model): State
	local state = states[model]
	if not state then
		state = {
			Statuses = {},
			CastToken = 0,
			CastMoveMultiplier = 1,
			CastInterruptible = true,
			CounterMoveMultiplier = 1,
			PhaseMoveMultiplier = 1,
			BurrowMoveMultiplier = 1,
			HasteMultiplier = 1,
			EncumberMultiplier = 1,
			SnareStart = 0,
			SnareDuration = 1,
			BaseMoveSpeed = 0,
		}
		states[model] = state
		model.Destroying:Connect(function()
			states[model] = nil
		end)
	end
	return state
end

local function recomputeMoveSpeed(model: Model)
	local state = getState(model)
	local speed = state.BaseMoveSpeed
	if CharacterStateService.Has(model, Status.Stunned)
		or CharacterStateService.Has(model, Status.Rooted)
		or CharacterStateService.Has(model, Status.Petrified)
		or CharacterStateService.Has(model, Status.Preparing)
		or CharacterStateService.Has(model, Status.Planted)
		or CharacterStateService.Has(model, Status.Gilded)
	then
		speed = 0
	elseif CharacterStateService.Has(model, Status.Casting) then
		speed *= state.CastMoveMultiplier
	elseif CharacterStateService.Has(model, Status.Countering) then
		speed *= state.CounterMoveMultiplier
	elseif CharacterStateService.Has(model, Status.Phased) then
		speed *= state.PhaseMoveMultiplier
	elseif CharacterStateService.Has(model, Status.Burrowed) then
		speed *= state.BurrowMoveMultiplier
	elseif CharacterStateService.Has(model, Status.Encumbered) then
		speed *= state.EncumberMultiplier
	end
	if CharacterStateService.Has(model, Status.Hasted) then
		speed *= state.HasteMultiplier
	end
	if CharacterStateService.Has(model, Status.Slowed) then
		speed *= SLOW_MULTIPLIER
	end
	if CharacterStateService.Has(model, Status.Snared) then
		speed *= math.clamp((now() - state.SnareStart) / state.SnareDuration, 0, 1)
	end
	model:SetAttribute("MoveSpeed", speed)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.WalkSpeed = speed
	end
end

local function clear(model: Model, status: string)
	local state = states[model]
	if not state or state.Statuses[status] == nil then
		return
	end
	state.Statuses[status] = nil
	model:SetAttribute("Status_" .. status, nil)
	recomputeMoveSpeed(model)
end

function CharacterStateService.Has(model: Model, status: string): boolean
	local state = states[model]
	local endsAt = state and state.Statuses[status]
	return endsAt ~= nil and endsAt > now()
end

-- Applies or extends a status. Never shortens an existing longer application.
function CharacterStateService.Apply(model: Model, status: string, duration: number)
	assert(Status[status], `Unknown status {status}`)
	local state = getState(model)
	local endsAt = now() + duration
	if (state.Statuses[status] or 0) >= endsAt then
		return
	end
	state.Statuses[status] = endsAt
	model:SetAttribute("Status_" .. status, endsAt)

	if CombatTypes.InterruptingStatus[status] then
		CharacterStateService.Interrupt(model)
	end
	recomputeMoveSpeed(model)

	task.delay(duration, function()
		if states[model] and states[model].Statuses[status] == endsAt then
			clear(model, status)
		end
	end)
end

function CharacterStateService.Remove(model: Model, status: string)
	clear(model, status)
end

function CharacterStateService.ClearAll(model: Model)
	local state = states[model]
	if not state then
		return
	end
	state.CastToken += 1
	for status in state.Statuses do
		model:SetAttribute("Status_" .. status, nil)
	end
	table.clear(state.Statuses)
	recomputeMoveSpeed(model)
end

function CharacterStateService.SetBaseMoveSpeed(model: Model, speed: number)
	getState(model).BaseMoveSpeed = speed
	recomputeMoveSpeed(model)
end

-- Starts a cast; returns a token that EndCast must present. Interrupts invalidate the token.
function CharacterStateService.BeginCast(model: Model, duration: number, moveMultiplier: number, interruptible: boolean): number
	local state = getState(model)
	state.CastToken += 1
	state.CastMoveMultiplier = moveMultiplier
	state.CastInterruptible = interruptible
	CharacterStateService.Apply(model, Status.Casting, duration)
	return state.CastToken
end

-- Enters a counter stance (see CounterService); movement is scaled by moveMultiplier while it lasts.
function CharacterStateService.BeginCounter(model: Model, duration: number, moveMultiplier: number)
	getState(model).CounterMoveMultiplier = moveMultiplier
	CharacterStateService.Apply(model, Status.Countering, duration)
end

-- The caster cancels their own cast (always allowed, unlike Interrupt). Returns true if a cast
-- was in progress; its token is invalidated so it never fires.
function CharacterStateService.CancelCast(model: Model): boolean
	local state = states[model]
	if not state or state.Statuses[Status.Casting] == nil then
		return false
	end
	state.CastToken += 1
	clear(model, Status.Casting)
	return true
end

-- Dissolves the combatant into smoke (see AbilityHandlers SelfBuff); movement is scaled by
-- moveMultiplier while it lasts. Invulnerability is applied separately by the caller.
function CharacterStateService.BeginPhase(model: Model, duration: number, moveMultiplier: number)
	getState(model).PhaseMoveMultiplier = moveMultiplier
	CharacterStateService.Apply(model, Status.Phased, duration)
end

-- Sends the combatant underground (see AbilityHandlers SelfBuff Burrow); movement is scaled by
-- moveMultiplier while it lasts. Invulnerability is applied separately by the caller.
function CharacterStateService.BeginBurrow(model: Model, duration: number, moveMultiplier: number)
	getState(model).BurrowMoveMultiplier = moveMultiplier
	CharacterStateService.Apply(model, Status.Burrowed, duration)
end

-- Speeds the combatant up by `multiplier` for `duration` seconds.
function CharacterStateService.BeginHaste(model: Model, duration: number, multiplier: number)
	getState(model).HasteMultiplier = multiplier
	CharacterStateService.Apply(model, Status.Hasted, duration)
end

-- Keeps the combatant at `multiplier` speed for `duration` seconds after an ability (Encumber), so a
-- cast's slow carries over between casts fired in succession.
function CharacterStateService.BeginEncumber(model: Model, duration: number, multiplier: number)
	getState(model).EncumberMultiplier = multiplier
	CharacterStateService.Apply(model, Status.Encumbered, duration)
end

-- Prepares a fading snare of `duration` seconds; the caller then applies Status.Snared (through
-- CombatService.ApplyStatus, so invulnerability blocks it). While it lasts, speed is recomputed
-- every 0.1s as it recovers.
function CharacterStateService.BeginSnareFade(model: Model, duration: number)
	local state = getState(model)
	state.SnareStart = now()
	state.SnareDuration = math.max(duration, 0.05)
	local started = state.SnareStart
	task.spawn(function()
		task.wait()
		while states[model] == state and state.SnareStart == started and CharacterStateService.Has(model, Status.Snared) do
			recomputeMoveSpeed(model)
			task.wait(0.1)
		end
	end)
end

-- Returns true if the cast identified by token completed without interruption.
function CharacterStateService.EndCast(model: Model, token: number): boolean
	local state = states[model]
	if not state or state.CastToken ~= token then
		return false
	end
	clear(model, Status.Casting)
	return true
end

-- True while the cast identified by token is still running (a channel checking between its shots).
function CharacterStateService.IsCasting(model: Model, token: number): boolean
	local state = states[model]
	return state ~= nil and state.CastToken == token and CharacterStateService.Has(model, Status.Casting)
end

-- Cancels an interruptible cast in progress. Uninterruptible casts are unaffected.
function CharacterStateService.Interrupt(model: Model)
	local state = states[model]
	if not state or state.Statuses[Status.Casting] == nil or not state.CastInterruptible then
		return
	end
	state.CastToken += 1
	clear(model, Status.Casting)
	CharacterStateService.Interrupted:Fire(model)
end

-- Whether the model may start the given ability right now. Returns (ok, reason).
function CharacterStateService.CanUse(model: Model, slot: string, definition): (boolean, string?)
	if CharacterStateService.Has(model, Status.Preparing) then
		return false, "Preparing"
	end
	if CharacterStateService.Has(model, Status.Stunned) then
		return false, "Stunned"
	end
	if CharacterStateService.Has(model, Status.Petrified) then
		return false, "Petrified"
	end
	if CharacterStateService.Has(model, Status.Gilded) then
		return false, "Gilded"
	end
	if CharacterStateService.Has(model, Status.Casting) then
		return false, "Casting"
	end
	if CharacterStateService.Has(model, Status.Dashing) then
		return false, "Dashing"
	end
	if CharacterStateService.Has(model, Status.Countering) then
		return false, "Countering"
	end
	if CharacterStateService.Has(model, Status.Phased) then
		return false, "Phased"
	end
	if CharacterStateService.Has(model, Status.Burrowed) then
		return false, "Burrowed"
	end
	if slot ~= "Primary" and CharacterStateService.Has(model, Status.Silenced) then
		return false, "Silenced"
	end
	if CombatTypes.MovementTargeting[definition.Targeting] and CharacterStateService.Has(model, Status.Rooted) then
		return false, "Rooted"
	end
	if CombatTypes.MovementTargeting[definition.Targeting] and CharacterStateService.Has(model, Status.Planted) then
		return false, "Planted"
	end
	return true, nil
end

return CharacterStateService
