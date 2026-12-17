-- Lyra, the Songweaver (support healer): the parts of her kit no generic handler covers (AbilityHandlers and
-- AbilityService route here). Port of pantheon/scripts/server/lyra_service.gd. Settings: AbilityDefinitions
-- (NoteShot.NoteBounce, Chorus.Chorus, Crescendo.Crescendo, Discord.Discord, GrandFinale.Finale, Waltz.Waltz)
-- and ChampionDefinitions Lyra.Passive.Tempo.
--
-- TEMPO (passive): a beat every Tempo.Period s on the server clock, phased per Lyra from her spawn (attribute
--   TempoStart, LyraLogic). A cast requested within Tempo.Window s of a beat is ON BEAT: its numbers are
--   Tempo.Bonus (30%) stronger -- damage, heals, shields and buff strength (not durations or knockback
--   distance). Event OnBeat.
--   WHEN THE BEAT IS JUDGED: at the request's arrival, minus the player's one-way latency (its measured round
--   trip / 2, capped at Tempo.LatencyCap), with the window widened by Tempo.NetSlack for players. Bots and
--   ForceCast use the exact window. Why not the client's own press time: nothing in it could be checked (a
--   client could always claim the beat), and the server's own RTT estimate is what lag compensation already
--   trusts; the cap and the small slack keep a laggy or jittery link from either losing every beat or
--   widening it much.
-- Note Shot (LMB): a projectile; the first enemy struck takes Damage, then a note flies on from there to the
--   nearest ally within NoteBounce.Range in sight (never Lyra) and heals them NoteBounce.Heal when it arrives
--   (distance / NoteBounce.Speed). Nothing struck, nothing healed.
-- Chorus (RMB): Chorus.Duration s of song she can move through; every Tick s she and the allies within Radius
--   of where she is then heal HealPerSecond * Tick. A new Chorus replaces the old.
-- Crescendo (Q): the ally nearest the cursor within Range (or Lyra) moves Speed x faster (Hasted) and deals
--   Damage x more (a CombatService damage filter) for Duration s.
-- Discord (E): after its CastTime a cone (the generic strike, ConeStrike event); enemies struck take Damage and
--   are Slowed to Discord.Slow for Discord.Duration s (on beat the slow is 30% deeper: 0.7 -> 0.61).
-- Grand Finale (R): a rooted, interruptible 1.5 s channel (the generic cast), then within Finale.Radius: allies
--   (Lyra too) heal Heal and gain a Shield for ShieldDuration s; enemies are knocked Knockback.Distance straight
--   away from her (credited as her disables). Event FinaleBlast.
-- Waltz (Space): with an ally within Waltz.CursorReach of the cursor and Waltz.Range of her
--   (LyraLogic.WaltzPartner) she twirls (Dashing SwapStartup s) and they swap places: both are relocated by the
--   server (MovementValidationService.Teleport), their statuses untouched (a rooted or frozen ally stays so,
--   just elsewhere), any server-driven push on them ends, and the jump crosses no Labyrinth ring or thread
--   (AriadneService.Relocated, when that service has it). With no partner it is the plain Dash toward the
--   cursor (DashController predicts the same choice through LyraLogic).
--
-- Events (combatants are Models): OnBeat, NoteBounce, ChorusStarted, ChorusTick, ChorusEnded, CrescendoStarted,
-- CrescendoEnded, FinaleBlast, WaltzSwap (at the cast), WaltzSwapped (the relocation).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local LyraLogic = require(ReplicatedStorage.Shared.Champions.LyraLogic)
local Loadout = require(ReplicatedStorage.Shared.Loadout)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local ProjectileService = require(Services.ProjectileService)
local ForcedMovementService = require(Services.ForcedMovementService)
local MovementValidationService = require(Services.MovementValidationService)
local LagCompensation = require(Services.LagCompensation)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local Status = CombatTypes.Status

local LyraService = {}

-- AbilityHandlers requires the champion services lazily; this side does the same so neither load order matters.
local function handlers(): any
	return require(Services.AbilityHandlers) :: any
end

type ChorusEntry = { Token: number, Until: number }
type CrescendoEntry = { Caster: Model, Until: number, Damage: number, Token: number }

local chorus: { [Model]: ChorusEntry } = {} -- caster -> the song running
local crescendo: { [Model]: CrescendoEntry } = {} -- target -> the lift on them
local token = 0

-- Test instrumentation (Godot's bot_test prints the tally): the last 64 judgements and running counts.
LyraService.Judged = {} :: { { any } } -- { ability id, on beat, offset }
LyraService.Tally = { Casts = 0, OnBeat = 0, Bounces = 0, Swaps = 0, Finales = 0 }

local function clock(): number
	return os.clock()
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function floorOf(v: Vector3): Vector3
	return Vector3.new(v.X, Config.Arena.FloorY, v.Z)
end

local function positionOf(model: Model): Vector3?
	local combatant = CombatService.Get(model)
	return if combatant then combatant.Root.Position else nil
end

local function teamOf(model: Model): string?
	local combatant = CombatService.Get(model)
	return if combatant then combatant.TeamId else nil
end

local function facingOf(model: Model): Vector3
	local combatant = CombatService.Get(model)
	local look = if combatant then flat(combatant.Root.CFrame.LookVector) else Vector3.zero
	return if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
end

-- A copy of `definition` (frozen) with some fields replaced: the generic helpers read Damage from it.
local function withFields(definition, fields: { [string]: any })
	return setmetatable(fields, { __index = definition })
end

-- The multiplier an On Beat cast's numbers get (1 off the beat).
function LyraService.Boost(context): number
	return if context.OnBeat == true then 1 + LyraLogic.Bonus() else 1
end

-- The slot holding `abilityId` (Shared/Loadout: a hero's loadout, else the kit), "" if none.
local function slotOf(model: Model, abilityId: string): string
	local combatant = CombatService.Get(model)
	return Loadout.SlotOf(model, abilityId, combatant and combatant.ChampionId) or ""
end

-- ------------------------------------------------------------------ Tempo

-- Whether a cast of `definition` requested now by `model` (from `player`; `bot`: a server-driven body) is On
-- Beat. Fires OnBeat when it is.
function LyraService.Judge(model: Model, player: Player?, bot: boolean, definition): boolean
	local tempo = LyraLogic.Tempo()
	local t = workspace:GetServerTimeNow()
	local slack = 0
	if not bot and player then
		t -= math.min(LagCompensation.RoundTrip(player) * 0.5, tempo.LatencyCap or 0.12)
		slack = tempo.NetSlack or 0.04
	end
	local offset = LyraLogic.BeatOffset(model, t)
	local ok = math.abs(offset) <= LyraLogic.Window() + slack
	local abilityId = tostring(definition.Id or "")
	table.insert(LyraService.Judged, { abilityId, ok, offset })
	if #LyraService.Judged > 64 then
		table.remove(LyraService.Judged, 1)
	end
	LyraService.Tally.Casts += 1
	if ok then
		LyraService.Tally.OnBeat += 1
		CombatEvent:FireAllClients("OnBeat", {
			Caster = model,
			AbilityId = abilityId,
			Slot = slotOf(model, abilityId),
			Offset = offset,
			Beat = LyraLogic.BeatIndex(model, t),
		})
	end
	return ok
end

-- ------------------------------------------------------------------ Note Shot

-- The ally a note bouncing off `from` goes to: the nearest living one within `range` (+ half a hitbox), in
-- sight, not Lyra, not a summon or the orb, not underground; or nil.
function LyraService.BounceTarget(caster: Model, from: Vector3, range: number): Model?
	local team = teamOf(caster)
	local height = Vector3.new(0, Config.Arena.FloorY + Config.Combat.ProjectileHeight, 0)
	local best: Model? = nil
	local bestDistance = range + Config.Combat.HitboxRadius * 0.5
	for model, combatant in CombatService.GetCombatants() do
		if model == caster or not combatant.Alive or combatant.TeamId ~= team then
			continue
		end
		if model:GetAttribute("Summon") == true or model:GetAttribute("Objective") == true then
			continue
		end
		if CharacterStateService.Has(model, Status.Burrowed) then
			continue
		end
		local distance = flat(combatant.Root.Position - from).Magnitude
		if distance > bestDistance then
			continue
		end
		if ArenaQuery.IsBlocked(flat(from) + height, flat(combatant.Root.Position) + height) then
			continue
		end
		best = model
		bestDistance = distance
	end
	return best
end

local function bounce(context, from: Vector3, struck: Model?, mult: number)
	local caster: Model = context.Caster
	local settings = context.Definition.NoteBounce
	local ally = LyraService.BounceTarget(caster, from, settings.Range)
	local allyAt = ally and positionOf(ally)
	if not ally or not allyAt then
		return
	end
	local flight = flat(allyAt - from).Magnitude / math.max(settings.Speed or 40, 1)
	local amount = settings.Heal * mult
	LyraService.Tally.Bounces += 1
	CombatEvent:FireAllClients("NoteBounce", {
		Caster = caster,
		Target = ally,
		Struck = struck,
		From = floorOf(from),
		FlightTime = flight,
		Amount = amount,
		OnBeat = mult > 1,
	})
	task.delay(flight, function()
		if CombatService.IsAlive(ally) and caster.Parent then
			CombatService.Heal(caster, ally, amount)
		end
	end)
end

function LyraService.NoteShot(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local projectile = definition.Projectile
	local mult = LyraService.Boost(context)
	local damage = definition.Damage * mult
	local ctx = table.clone(context)
	ctx.Definition = withFields(definition, { Damage = damage })
	ProjectileService.Fire({
		Owner = caster,
		AbilityId = definition.Id,
		Origin = context.Root.Position,
		Direction = context.Direction,
		Speed = projectile.Speed,
		Radius = projectile.Radius,
		Range = projectile.Range,
		Pierce = false,
		Affects = definition.Affects,
		Style = if mult > 1 then "OnBeat" else nil,
		OnHit = function(target: Model, position: Vector3): boolean
			local countered = handlers().Hit(ctx, target, damage, CombatTypes.Delivery.Projectile, {})
			if not countered and CombatService.IsAlive(caster) then
				bounce(context, positionOf(target) or position, target, mult)
			end
			return countered
		end,
	})
end

-- ------------------------------------------------------------------ Chorus

function LyraService.Chorus(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Chorus
	local duration = settings.Duration
	local tick = settings.Tick or 0.5
	local amount = settings.HealPerSecond * tick * LyraService.Boost(context)
	local radius = settings.Radius
	if chorus[caster] then
		CombatEvent:FireAllClients("ChorusEnded", { Caster = caster, Reason = "Replaced" })
	end
	token += 1
	local mine = token
	chorus[caster] = { Token = mine, Until = clock() + duration }
	CombatEvent:FireAllClients("ChorusStarted", {
		Caster = caster,
		AbilityId = definition.Id,
		Duration = duration,
		Radius = radius,
		Amount = amount,
		Tick = tick,
		OnBeat = context.OnBeat == true,
	})
	local ticks = math.round(duration / tick)
	local done = 0
	-- One tick; false when the song is over (replaced, Lyra dead, or its last tick).
	local function step(): boolean
		local entry = chorus[caster]
		if not entry or entry.Token ~= mine then
			return false
		end
		local at = CombatService.IsAlive(caster) and positionOf(caster)
		if not at then
			chorus[caster] = nil
			return false
		end
		local team = teamOf(caster)
		local reach = radius + Config.Combat.HitboxRadius * 0.5
		local healed = {}
		for model, combatant in CombatService.GetCombatants() do
			if combatant.Alive and combatant.TeamId == team and model:GetAttribute("Summon") ~= true
				and model:GetAttribute("Objective") ~= true and flat(combatant.Root.Position - at).Magnitude <= reach
			then
				CombatService.Heal(caster, model, amount)
				table.insert(healed, model)
			end
		end
		CombatEvent:FireAllClients("ChorusTick", { Caster = caster, Healed = healed, Amount = amount, Position = floorOf(at) })
		done += 1
		if done >= ticks then
			chorus[caster] = nil
			CombatEvent:FireAllClients("ChorusEnded", { Caster = caster, Reason = "Expired" })
			return false
		end
		return true
	end
	task.spawn(function()
		-- the first tick comes one Tick in (Godot's sched.every(tick, step, tick))
		local nextAt = clock() + tick
		while true do
			task.wait(math.max(nextAt - clock(), 0))
			nextAt += tick
			if not step() then
				return
			end
		end
	end)
end

-- Whether `model` is singing a Chorus now (the bots keep their allies inside it).
function LyraService.Singing(model: Model?): boolean
	return model ~= nil and chorus[model :: Model] ~= nil
end

-- ------------------------------------------------------------------ Crescendo

-- Crescendo's target: the ally (never Lyra herself, nor summons / the orb) nearest the cursor within `range` of
-- her; with no ally in range, herself.
function LyraService.CrescendoTarget(caster: Model, aimPoint: Vector3, range: number): Model
	local me = positionOf(caster)
	if not me then
		return caster
	end
	local best: Model? = nil
	local bestDistance = math.huge
	for model, combatant in CombatService.GetCombatants() do
		if model == caster or not combatant.Alive or model:GetAttribute("Objective") == true or model:GetAttribute("Summon") == true then
			continue
		end
		if not CombatService.CanAffect(caster, model, "Allies") or flat(combatant.Root.Position - me).Magnitude > range then
			continue
		end
		local distance = flat(combatant.Root.Position - aimPoint).Magnitude
		if distance < bestDistance then
			best = model
			bestDistance = distance
		end
	end
	return best or caster
end

function LyraService.Crescendo(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Crescendo
	local target = LyraService.CrescendoTarget(caster, context.AimPoint or context.Root.Position, settings.Range)
	local mult = LyraService.Boost(context)
	local speed = 1 + (settings.Speed - 1) * mult
	local damage = 1 + (settings.Damage - 1) * mult
	local duration = settings.Duration
	token += 1
	local mine = token
	crescendo[target] = { Caster = caster, Until = clock() + duration, Damage = damage, Token = mine }
	CharacterStateService.BeginHaste(target, duration, speed)
	CombatEvent:FireAllClients("CrescendoStarted", {
		Caster = caster,
		Target = target,
		AbilityId = definition.Id,
		Duration = duration,
		Speed = speed,
		Damage = damage,
		OnBeat = mult > 1,
	})
	task.delay(duration, function()
		local entry = crescendo[target]
		if entry and entry.Token == mine then
			crescendo[target] = nil
			CombatEvent:FireAllClients("CrescendoEnded", { Caster = caster, Target = target })
		end
	end)
end

-- The damage multiplier `model` deals now (1 without a Crescendo).
function LyraService.DamageBonus(model: Model?): number
	local entry = model and crescendo[model :: Model]
	if not entry or clock() >= entry.Until then
		return 1
	end
	return entry.Damage
end

local function crescendoFilter(_target: Model, amount: number, source: Model?, _abilityId: string?): number
	if source == nil or next(crescendo) == nil then
		return amount
	end
	return amount * LyraService.DamageBonus(source)
end

-- ------------------------------------------------------------------ Discord

function LyraService.Discord(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Discord
	local mult = LyraService.Boost(context)
	local ctx = table.clone(context)
	ctx.Definition = withFields(definition, { Damage = definition.Damage * mult })
	local struck = handlers().StrikeCone(ctx, context.Origin or context.Root.Position, context.Direction, definition.Cone)
	local slow = 1 - (1 - settings.Slow) * mult
	local duration = settings.Duration
	for _, model in struck do
		if CombatService.IsAlive(model) and CombatService.ApplyStatus(caster, model, Status.Slowed, duration) then
			CharacterStateService.BeginSlow(model, duration, slow)
		end
	end
end

-- ------------------------------------------------------------------ Grand Finale

function LyraService.Finale(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Finale
	local mult = LyraService.Boost(context)
	local centre = floorOf(positionOf(caster) or context.Root.Position)
	local radius = settings.Radius
	local reach = radius + Config.Combat.HitboxRadius * 0.5
	local knockback = settings.Knockback or {}
	local team = teamOf(caster)
	local casterCombatant = CombatService.Get(caster)
	local driver = if casterCombatant then casterCombatant.Player else nil
	local healed, shielded, knocked = {}, {}, {}
	for model, combatant in CombatService.GetCombatants() do
		if not combatant.Alive or model:GetAttribute("Objective") == true or flat(combatant.Root.Position - centre).Magnitude > reach + CombatService.HitboxBonus(model) then
			continue
		end
		if combatant.TeamId == team then
			if model:GetAttribute("Summon") == true then
				continue
			end
			CombatService.Heal(caster, model, settings.Heal * mult)
			table.insert(healed, model)
			if CombatService.AddShield(model, settings.Shield * mult, settings.ShieldDuration, caster) then
				table.insert(shielded, model)
			end
		elseif CombatService.CanAffect(caster, model, "Enemies") and not CharacterStateService.Has(model, Status.Burrowed) then
			if CharacterStateService.Has(model, Status.Invulnerable) or CharacterStateService.Has(model, Status.Unstoppable)
				or model:GetAttribute("Summon") == true
			then
				continue
			end
			local away = flat(combatant.Root.Position - centre)
			local direction = if away.Magnitude > 0.001 then away.Unit else facingOf(caster)
			-- driven by Lyra's own client (as the generic OnHit.Knockback is), credited to her as a disable
			ForcedMovementService.Push(model, direction, knockback.Distance or 4, knockback.Duration or 0.3, driver, caster)
			table.insert(knocked, model)
		end
	end
	LyraService.Tally.Finales += 1
	CombatEvent:FireAllClients("FinaleBlast", {
		Caster = caster,
		AbilityId = definition.Id,
		Position = centre,
		Radius = radius,
		Healed = healed,
		Shielded = shielded,
		Knocked = knocked,
		OnBeat = mult > 1,
	})
end

-- ------------------------------------------------------------------ Waltz

-- A server relocation: keeps the body's height and facing; tracked players go through movement validation
-- so the accepted position moves with them.
local function relocate(model: Model, to: Vector3)
	local combatant = CombatService.Get(model)
	if not combatant then
		return
	end
	local root = combatant.Root
	local frame = CFrame.new(to.X, root.Position.Y, to.Z) * root.CFrame.Rotation
	if MovementValidationService.IsTracked(model) then
		MovementValidationService.Teleport(model, frame)
	else
		root.AssemblyLinearVelocity = Vector3.zero
		model:PivotTo(frame)
	end
	-- the jump is not a path: it crosses no Labyrinth thread or ring (AriadneService, if it has the hook)
	local ariadne = script.Parent:FindFirstChild("AriadneService")
	if ariadne then
		local ok, service = pcall(require, ariadne)
		if ok and type(service) == "table" and type((service :: any).Relocated) == "function" then
			(service :: any).Relocated(model)
		end
	end
end

local function swap(caster: Model, partner: Model)
	if not CombatService.IsAlive(caster) or not CombatService.IsAlive(partner) or not caster.Parent or not partner.Parent then
		return
	end
	if CharacterStateService.Has(partner, Status.Unstoppable) or CharacterStateService.Has(partner, Status.Burrowed)
		or CharacterStateService.Has(caster, Status.Stunned) or CharacterStateService.Has(caster, Status.Petrified)
	then
		CombatEvent:FireAllClients("WaltzSwapped", { Caster = caster, Partner = partner, Cancelled = true })
		return
	end
	local a = floorOf(positionOf(caster) :: Vector3)
	local b = floorOf(positionOf(partner) :: Vector3)
	for _, pair in { { caster, b }, { partner, a } } do
		local model, to = pair[1] :: Model, pair[2] :: Vector3
		ForcedMovementService.Stop(model) -- any push on them ends
		relocate(model, to)
	end
	LyraService.Tally.Swaps += 1
	CombatEvent:FireAllClients("WaltzSwapped", { Caster = caster, Partner = partner, CasterTo = b, PartnerTo = a, Cancelled = false })
end

-- Called first by the dash handler: a swap with the partner by the cursor (true), or false (the plain dash runs).
function LyraService.Waltz(context, origin: Vector3): boolean
	local caster: Model = context.Caster
	local definition = context.Definition
	local partner = LyraLogic.WaltzPartner(caster, origin, context.AimPoint or origin, definition)
	local partnerAt = partner and positionOf(partner)
	if not partner or not partnerAt then
		return false
	end
	local startup = definition.Waltz.SwapStartup or 0.18
	CharacterStateService.Apply(caster, Status.Dashing, startup + 0.05)
	CombatEvent:FireAllClients("WaltzSwap", {
		Caster = caster,
		Partner = partner,
		AbilityId = definition.Id,
		From = floorOf(origin),
		To = floorOf(partnerAt),
		Startup = startup,
		OnBeat = context.OnBeat == true,
	})
	task.delay(startup, swap, caster, partner)
	return true
end

-- ------------------------------------------------------------------ lifecycle

local function onDied(model: Model, _killer: Model?)
	if chorus[model] then
		chorus[model] = nil
		CombatEvent:FireAllClients("ChorusEnded", { Caster = model, Reason = "Died" })
	end
	local entry = crescendo[model]
	if entry then
		crescendo[model] = nil
		CombatEvent:FireAllClients("CrescendoEnded", { Caster = entry.Caster, Target = model })
	end
end

function LyraService.Start()
	table.insert(CombatService.DiedListeners, onDied)
	table.insert(CombatService.DamageFilters, crescendoFilter)
end

return LyraService
