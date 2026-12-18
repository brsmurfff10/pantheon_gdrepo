-- Authoritative per-character, per-slot cooldowns (server time). Owners are told when a cooldown
-- starts so their HUD and input prediction stay in sync.
-- Charged slots (definition.Charges) also keep the time at which every charge is back: with
-- fullAt - now = t, the slot is missing ceil(t / Recharge) charges, so one number tracks them all.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

local CooldownService = {}

-- (model, slot, duration) -> duration: may shorten a cooldown as it starts (Trials boons: BoonService). Run in
-- order; empty outside Trials, so nothing changes there.
CooldownService.DurationFilters = {} :: { (Model, string, number) -> number }

local readyAt: { [Model]: { [string]: number } } = {}
local chargesFullAt: { [Model]: { [string]: number } } = {}
local lengths: { [Model]: { [string]: number } } = {} -- each running cooldown's full length (Reduce keeps the HUD sweep)

local function slotsFor(model: Model): { [string]: number }
	local slots = readyAt[model]
	if not slots then
		slots = {}
		readyAt[model] = slots
		model.Destroying:Connect(function()
			readyAt[model] = nil
			chargesFullAt[model] = nil
			lengths[model] = nil
		end)
	end
	return slots
end

-- tolerance: seconds of remaining cooldown to forgive (client/server clock and latency slack).
function CooldownService.IsReady(model: Model, slot: string, tolerance: number): boolean
	local slots = readyAt[model]
	local ready = slots and slots[slot]
	return ready == nil or ready - workspace:GetServerTimeNow() <= tolerance
end

function CooldownService.GetReadyAt(model: Model, slot: string): number
	local slots = readyAt[model]
	return slots and slots[slot] or 0
end

function CooldownService.Start(model: Model, slot: string, duration: number, owner: Player?)
	for _, filter in CooldownService.DurationFilters do
		duration = math.max(filter(model, slot, duration), 0)
	end
	local endsAt = workspace:GetServerTimeNow() + duration
	slotsFor(model)[slot] = endsAt
	local own = lengths[model]
	if not own then
		own = {}
		lengths[model] = own
	end
	own[slot] = duration
	if owner then
		CombatEvent:FireClient(owner, "Cooldown", { Slot = slot, EndsAt = endsAt, Duration = duration })
	end
end

-- Makes one slot ready immediately.
function CooldownService.Reset(model: Model, slot: string, owner: Player?)
	local now = workspace:GetServerTimeNow()
	slotsFor(model)[slot] = now
	if owner then
		CombatEvent:FireClient(owner, "Cooldown", { Slot = slot, EndsAt = now, Duration = 0 })
	end
end

-- Takes `seconds` off a running cooldown (and off a charged slot's recharge), never below now (Online
-- PatronPassives: Ariadne's Thread of Fate). Returns whether anything changed.
function CooldownService.Reduce(model: Model, slot: string, seconds: number, owner: Player?): boolean
	if seconds <= 0 then
		return false
	end
	local now = workspace:GetServerTimeNow()
	local changed = false
	local slots = readyAt[model]
	local ready = slots and slots[slot]
	if slots and ready and ready > now then
		local endsAt = math.max(ready - seconds, now)
		slots[slot] = endsAt
		changed = true
		if owner then
			local own = lengths[model]
			local length = own and own[slot] or (endsAt - now)
			CombatEvent:FireClient(owner, "Cooldown", { Slot = slot, EndsAt = endsAt, Duration = length })
		end
	end
	local charged = chargesFullAt[model]
	local fullAt = charged and charged[slot]
	if charged and fullAt and fullAt > now then
		local newFull = math.max(fullAt - seconds, now)
		charged[slot] = newFull
		changed = true
		if owner then
			CombatEvent:FireClient(owner, "Charges", { Slot = slot, FullAt = newFull })
		end
	end
	return changed
end

-- Charged slots: whether a charge is available (with the same tolerance as IsReady).
function CooldownService.HasCharge(model: Model, slot: string, charges, tolerance: number): boolean
	local slots = chargesFullAt[model]
	local fullAt = slots and slots[slot] or 0
	return fullAt - workspace:GetServerTimeNow() <= (charges.Count - 1) * charges.Recharge + tolerance
end

function CooldownService.GetChargesFullAt(model: Model, slot: string): number
	local slots = chargesFullAt[model]
	return slots and slots[slot] or 0
end

-- Spends one charge; it starts recharging after any charges already recharging.
function CooldownService.UseCharge(model: Model, slot: string, charges, owner: Player?)
	slotsFor(model)
	local slots = chargesFullAt[model]
	if not slots then
		slots = {}
		chargesFullAt[model] = slots
	end
	local fullAt = math.max(slots[slot] or 0, workspace:GetServerTimeNow()) + charges.Recharge
	slots[slot] = fullAt
	if owner then
		CombatEvent:FireClient(owner, "Charges", { Slot = slot, FullAt = fullAt })
	end
end

function CooldownService.ResetAll(model: Model, owner: Player?)
	readyAt[model] = nil
	chargesFullAt[model] = nil
	lengths[model] = nil
	if owner then
		CombatEvent:FireClient(owner, "CooldownsReset", {})
	end
end

return CooldownService
