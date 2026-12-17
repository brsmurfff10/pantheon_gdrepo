-- Ostra, the Dawnkeeper: the parts of her kit no generic handler covers (AbilityHandlers routes to these).
-- Ported from pantheon/scripts/server/ostra_service.gd (the source of truth for behaviour).
--
-- Ray of Dawn (Targeting "Beam"): a held channel. Every request (the client repeats it while Primary is held,
-- once per Cooldown) locks onto the combatant nearest the cursor within Range (an ally, never herself, or an
-- enemy; the current target wins ties by Beam.SwitchMargin studs) and renews a Beam.Lease. While the lease
-- runs, every Beam.Interval the target is healed AllyHeal/s or burnt Damage/s, and Ostra heals SelfHeal/s.
-- The beam breaks when the lease runs out (released), out of Range (+ RangeSlack) or sight, or on death.
-- Replicated as caster attributes BeamTarget (the target model's Name: attributes cannot hold instances;
-- absent = none) and BeamMode ("Heal" / "Burn"), plus events.
-- Morning Bloom (GroundArea + Bloom): a bud lobbed to the target point; after Delay it blooms and heals allies
-- within Area.Radius; the same bloom bursts on every enemy inside it (Damage, Rooted).
-- Dawnlink (SelfBuff + Link): an ally takes Share less damage, which Ostra takes instead, and heals over time.
-- Second Sunrise (SelfBuff + Sunrise): damage taken while marked is paid back (HealFraction) when the mark ends,
-- with up to MaxHealthRestore max health lost to wounds; a killing blow leaves them at 1 and ends it at once.
-- Sunstep (dash + PassAllies): allies on the dash's path heal and are hasted as she passes them.
--
-- Events (combatants are Models): BeamStarted / BeamTick / BeamEnded, BloomThrown / BloomBloomed / BloomBurst,
-- LinkStarted / LinkShared / LinkEnded, SunriseMarked / SunriseHeld / SunriseEnded, SunstepTouched (and Hasted).
-- Bot-facing helpers: HasSight, BeamTarget, BeamTargetOf, Buds, NearestAlly, LinkTargetOf, SunriseMarked.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CooldownService = require(Services.CooldownService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local Status = CombatTypes.Status

local OstraService = {}

-- Trials boons (Services/Trials/BoonService), when that service exists: whether `model` holds a champion ability
-- boon, and its number. Always false / `default` outside a Trials run, so nothing changes elsewhere.
local boonModule: any = nil
local function boons(): any
	if boonModule == nil then
		local trials = Services:FindFirstChild("Trials")
		local module = trials and trials:FindFirstChild("BoonService")
		boonModule = if module then require(module) else false
	end
	return boonModule
end
local function hasBoon(model: Model?, id: string): boolean
	local module = boons()
	return module ~= false and module.Has(model, id)
end
local function boonValue(model: Model?, id: string, default: number): number
	local module = boons()
	return if module ~= false then module.Value(model, id, default) else default
end

local BREAKING = { Status.Stunned, Status.Petrified, Status.Gilded, Status.Burrowed }

type BeamEntry = {
	Caster: Model,
	Target: Model,
	Mode: string,
	LeaseUntil: number,
	Definition: any,
	SelfOwed: number,
}
type LinkEntry = { Caster: Model, Target: Model, Until: number, Definition: any }
type SunriseMark = { Caster: Model, Target: Model, Until: number, Taken: number, Held: boolean, Definition: any }
type Bud = { Id: number, Caster: Model, Position: Vector3, BloomsAt: number, Done: boolean, Definition: any }

local beams: { [Model]: BeamEntry } = {} -- caster -> beam
local links: { [Model]: LinkEntry } = {} -- target -> link
local sunrises: { [Model]: SunriseMark } = {} -- target -> mark
local blooms: { [number]: Bud } = {} -- id -> bud
local nextBloom = 0
local redirecting = false

local function now(): number
	return workspace:GetServerTimeNow()
end

local function fire(kind: string, data)
	CombatEvent:FireAllClients(kind, data)
end

-- Godot's is_instance_valid: the model still exists in the world.
local function valid(model: any): boolean
	return typeof(model) == "Instance" and model.Parent ~= nil
end

local function isAlive(model: Model?): boolean
	return model ~= nil and CombatService.IsAlive(model)
end

local function position(model: Model): Vector3
	local record = CombatService.Get(model)
	if record and record.Root then
		return record.Root.Position
	end
	return model:GetPivot().Position
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

-- Calls fn every `interval` seconds (the first call after `first`) until it returns false (Sched.every).
-- An error stops the loop with a warning, then runs `onError` (so a broken tick never leaves state stuck).
local function every(interval: number, fn: () -> boolean, first: number?, onError: (() -> ())?)
	task.spawn(function()
		task.wait(first or interval)
		while true do
			local ok, keep = pcall(fn)
			if not ok then
				warn("[OstraService] tick failed:", keep)
				if onError then
					onError()
				end
				return
			end
			if not keep then
				return
			end
			task.wait(interval)
		end
	end)
end

-- Line of sight between two combatants at projectile height.
function OstraService.HasSight(a: Model, b: Model): boolean
	local y = Config.Arena.FloorY + Config.Combat.ProjectileHeight
	local pa, pb = position(a), position(b)
	return not ArenaQuery.IsBlocked(Vector3.new(pa.X, y, pa.Z), Vector3.new(pb.X, y, pb.Z))
end

local function hidden(model: Model): boolean
	return CharacterStateService.Has(model, Status.Invisible) or CharacterStateService.Has(model, Status.Burrowed)
end

-- ------------------------------------------------------------------ Ray of Dawn

-- Who a beam aimed at `aimPoint` locks onto (nil: nobody in range and sight). `current` keeps it unless
-- someone else stands SwitchMargin studs nearer the cursor.
function OstraService.BeamTarget(caster: Model, aimPoint: Vector3, definition, current: Model?): Model?
	local margin = (definition.Beam and definition.Beam.SwitchMargin) or 0
	local casterAt = position(caster)
	local best: Model? = nil
	local bestDistance = math.huge
	for model, record in CombatService.GetCombatants() do
		if model == caster or not record.Alive then
			continue
		end
		local ally = CombatService.CanAffect(caster, model, "Allies")
		if ally and model:GetAttribute("Objective") == true then
			continue
		end
		if not ally and (not CombatService.CanAffect(caster, model, "Enemies") or hidden(model)) then
			continue
		end
		if flatDistance(record.Root.Position, casterAt) > definition.Range then
			continue
		end
		if not OstraService.HasSight(caster, model) then
			continue
		end
		local distance = flatDistance(record.Root.Position, aimPoint)
		if model == current then
			distance -= margin
		end
		if distance < bestDistance then
			best = model
			bestDistance = distance
		end
	end
	return best
end

local function beamMode(caster: Model, target: Model): string
	return if CombatService.CanAffect(caster, target, "Allies") then "Heal" else "Burn"
end

local function announceBeam(entry: BeamEntry)
	local caster = entry.Caster
	caster:SetAttribute("BeamTarget", entry.Target.Name)
	caster:SetAttribute("BeamMode", entry.Mode)
	fire("BeamStarted", { Caster = caster, Target = entry.Target, Mode = entry.Mode, AbilityId = entry.Definition.Id })
end

-- Why the beam must stop now, or "".
local function beamBreak(entry: BeamEntry): string
	local caster, target = entry.Caster, entry.Target
	if not isAlive(caster) or not isAlive(target) then
		return "Died"
	end
	if now() > entry.LeaseUntil then
		return "Released"
	end
	for _, status in BREAKING do
		if CharacterStateService.Has(caster, status) then
			return "Interrupted"
		end
	end
	local settings = entry.Definition.Beam
	if flatDistance(position(caster), position(target)) > entry.Definition.Range + (settings.RangeSlack or 0) then
		return "Range"
	end
	if (entry.Mode == "Burn" and hidden(target)) or not OstraService.HasSight(caster, target) then
		return "Sight"
	end
	return ""
end

function OstraService.EndBeam(caster: Model?, reason: string)
	if caster == nil then
		return
	end
	local entry = beams[caster]
	if not entry then
		return
	end
	beams[caster] = nil
	if not valid(caster) then
		return
	end
	caster:SetAttribute("BeamTarget", nil)
	caster:SetAttribute("BeamMode", nil)
	CharacterStateService.Remove(caster, Status.Encumbered)
	fire("BeamEnded", { Caster = caster, Target = entry.Target, Reason = reason })
end

local function beamTick(entry: BeamEntry): boolean
	local caster = entry.Caster
	if not valid(caster) then
		if beams[caster] == entry then
			beams[caster] = nil
		end
		return false
	end
	if beams[caster] ~= entry then
		return false
	end
	local reason = beamBreak(entry)
	if reason ~= "" then
		OstraService.EndBeam(caster, reason)
		return false
	end
	local definition = entry.Definition
	local interval = definition.Beam.Interval
	local amount = 0
	if entry.Mode == "Heal" then
		amount = CombatService.Heal(caster, entry.Target, definition.AllyHeal * interval)
	else
		amount = CombatService.ApplyDamage({
			Target = entry.Target,
			Amount = definition.Damage * interval,
			Source = caster,
			AbilityId = definition.Id,
			DamageType = definition.DamageType,
		})
		-- Trials boon Split Ray: a second ray scorches the nearest other enemy near the target
		if hasBoon(caster, "OstraSplitBeam") and valid(entry.Target) then
			local from = position(entry.Target)
			local best, bestDistance = nil, 10 + Config.Combat.HitboxRadius * 0.5
			for model, record in CombatService.GetCombatants() do
				if model ~= entry.Target and record.Alive and model:GetAttribute("Objective") ~= true
					and CombatService.CanAffect(caster, model, "Enemies")
				then
					local distance = flatDistance(record.Root.Position, from) - CombatService.HitboxBonus(model)
					if distance <= bestDistance then
						best, bestDistance = model, distance
					end
				end
			end
			if best then
				CombatService.ApplyDamage({
					Target = best,
					Amount = definition.Damage * interval * boonValue(caster, "OstraSplitBeam", 0.5),
					Source = caster,
					AbilityId = definition.Id,
					DamageType = definition.DamageType,
				})
				fire("BeamSplit", { Caster = caster, From = entry.Target, Target = best })
			end
		end
	end
	-- her own trickle lands once a second (a quarter-point heal every tick spammed "+0" numbers)
	entry.SelfOwed += (definition.SelfHeal or 0) * interval
	if entry.SelfOwed >= 1 - 1e-4 and isAlive(caster) then
		CombatService.Heal(caster, caster, entry.SelfOwed)
		entry.SelfOwed = 0
	end
	if valid(entry.Target) then
		fire("BeamTick", { Caster = caster, Target = entry.Target, Mode = entry.Mode, Amount = amount })
	end
	return true
end

function OstraService.Beam(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Beam
	local entry = beams[caster]
	local current = if entry and isAlive(entry.Target) then entry.Target else nil
	local target = OstraService.BeamTarget(caster, context.AimPoint, definition, current)
	if target == nil then
		return -- nobody to pour into: the beam (if any) runs out with its lease
	end
	if entry == nil then
		local fresh: BeamEntry = {
			Caster = caster,
			Target = target,
			Mode = beamMode(caster, target),
			LeaseUntil = 0,
			Definition = definition,
			SelfOwed = 0,
		}
		entry = fresh
		beams[caster] = fresh
		announceBeam(fresh)
		every(settings.Interval, function()
			return beamTick(fresh)
		end, settings.Interval, function()
			if beams[caster] == fresh then
				OstraService.EndBeam(caster, "Interrupted")
			end
		end)
	elseif entry.Target ~= target then
		fire("BeamEnded", { Caster = caster, Target = entry.Target, Reason = "Retarget" })
		entry.Target = target
		entry.Mode = beamMode(caster, target)
		announceBeam(entry)
	end
	local live = entry :: BeamEntry
	live.LeaseUntil = now() + settings.Lease
	CharacterStateService.BeginEncumber(caster, settings.Lease, settings.MoveSpeedMultiplier or 1)
end

-- The combatant the caster's beam pours into, or nil (bots, tests).
function OstraService.BeamTargetOf(caster: Model?): Model?
	local entry = if caster then beams[caster] else nil
	return if entry and valid(entry.Target) then entry.Target else nil
end

-- ------------------------------------------------------------------ Morning Bloom

local function finishBloom(bud: Bud)
	bud.Done = true
	blooms[bud.Id] = nil
end

local function bloomTick(bud: Bud): boolean
	if bud.Done or blooms[bud.Id] ~= bud then
		return false
	end
	local caster = bud.Caster
	local definition = bud.Definition
	local bloom = definition.Bloom
	if not isAlive(caster) then
		finishBloom(bud)
		fire("BloomBloomed", { Id = bud.Id, Caster = caster, Position = bud.Position, Radius = definition.Area.Radius, Targets = {}, Fizzled = true })
		return false
	end
	if now() < bud.BloomsAt then
		return true
	end
	finishBloom(bud)
	-- Trials boon Full Bloom: a wider bloom that bursts harder
	local fullBloom = hasBoon(caster, "OstraFullBloom")
	local bloomRadius = definition.Area.Radius * (if fullBloom then 1.4 else 1)
	local burstDamage = definition.Damage * (if fullBloom then 1 + boonValue(caster, "OstraFullBloom", 0.6) else 1)
	local reach = bloomRadius + Config.Combat.HitboxRadius * 0.5
	local healed = {}
	for model, record in CombatService.GetCombatants() do
		if record.Alive and CombatService.CanAffect(caster, model, "Allies") and model:GetAttribute("Objective") ~= true
			and flatDistance(record.Root.Position, bud.Position) <= reach
		then
			CombatService.Heal(caster, model, bloom.Heal)
			table.insert(healed, model)
		end
	end
	fire("BloomBloomed", { Id = bud.Id, Caster = caster, Position = bud.Position, Radius = bloomRadius, Targets = healed })
	-- the bloom's burst roots every enemy caught in it
	local rooted = {}
	for model, record in CombatService.GetCombatants() do
		if record.Alive and CombatService.CanAffect(caster, model, "Enemies") and model:GetAttribute("Objective") ~= true
			and not CharacterStateService.Has(model, Status.Burrowed)
			and flatDistance(record.Root.Position, bud.Position) <= reach
		then
			table.insert(rooted, model)
		end
	end
	-- (collected first: damage can kill and reshape the registry mid-loop)
	for _, model in rooted do
		CombatService.ApplyDamage({
			Target = model,
			Amount = burstDamage,
			Source = caster,
			AbilityId = definition.Id,
			DamageType = definition.DamageType,
		})
		CombatService.ApplyStatus(caster, model, Status.Rooted, bloom.RootDuration)
	end
	if #rooted > 0 then
		fire("BloomBurst", { Id = bud.Id, Caster = caster, Position = bud.Position, Targets = rooted, RootDuration = bloom.RootDuration })
	end
	return false
end

function OstraService.ThrowBloom(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local bloom = definition.Bloom
	local centre: Vector3 = context.TargetPoint
	nextBloom += 1
	local id = nextBloom
	fire("BloomThrown", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		From = position(caster),
		Position = centre,
		Radius = definition.Area.Radius,
		FlightTime = bloom.FlightTime,
		Delay = bloom.Delay,
	})
	task.delay(bloom.FlightTime, function()
		if not isAlive(caster) then
			fire("BloomBloomed", { Id = id, Caster = caster, Position = centre, Radius = definition.Area.Radius, Targets = {}, Fizzled = true })
			return
		end
		local bud: Bud = { Id = id, Caster = caster, Position = centre, BloomsAt = now() + bloom.Delay, Done = false, Definition = definition }
		blooms[id] = bud
		every(0.05, function()
			return bloomTick(bud)
		end, nil, function()
			finishBloom(bud)
		end)
	end)
end

-- Buds waiting on the ground (bots read where they are): { {Id, Caster, Position, BloomsAt, ...} }.
function OstraService.Buds(): { Bud }
	local out = {}
	for _, bud in blooms do
		table.insert(out, bud)
	end
	return out
end

-- ------------------------------------------------------------------ Dawnlink

-- The living ally (never the caster, never the orb) within `range` of the caster nearest `aimPoint`, or nil.
function OstraService.NearestAlly(caster: Model, aimPoint: Vector3, range: number): Model?
	local casterAt = position(caster)
	local best: Model? = nil
	local bestDistance = math.huge
	for model, record in CombatService.GetCombatants() do
		if model == caster or not record.Alive or model:GetAttribute("Objective") == true or not CombatService.CanAffect(caster, model, "Allies") then
			continue
		end
		if flatDistance(record.Root.Position, casterAt) > range then
			continue
		end
		local distance = flatDistance(record.Root.Position, aimPoint)
		if distance < bestDistance then
			best = model
			bestDistance = distance
		end
	end
	return best
end

local function endLink(target: Model, reason: string)
	local entry = links[target]
	if not entry then
		return
	end
	links[target] = nil
	fire("LinkEnded", { Caster = entry.Caster, Target = target, Reason = reason })
end

function OstraService.Link(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Link
	local target = OstraService.NearestAlly(caster, context.AimPoint, settings.Range)
	if target == nil then
		-- nobody to bind: the press is given back
		CooldownService.Reset(caster, context.Slot, context.Player)
		return
	end
	local bound: Model = target
	local mine = {}
	for linked, entry in links do
		if entry.Caster == caster then
			table.insert(mine, linked)
		end
	end
	for _, linked in mine do
		endLink(linked, "Replaced")
	end
	if links[bound] then
		endLink(bound, "Replaced")
	end
	local entry: LinkEntry = { Caster = caster, Target = bound, Until = now() + settings.Duration, Definition = definition }
	links[bound] = entry
	fire("LinkStarted", { Caster = caster, Target = bound, AbilityId = definition.Id, Duration = settings.Duration })
	local interval = settings.TickInterval
	every(interval, function()
		if not valid(bound) then
			if links[bound] == entry then
				links[bound] = nil
			end
			return false
		end
		if links[bound] ~= entry then
			return false
		end
		if not isAlive(caster) or not isAlive(bound) then
			endLink(bound, "Died")
			return false
		end
		if flatDistance(position(caster), position(bound)) > settings.Range + 1 then
			endLink(bound, "Range")
			return false
		end
		CombatService.Heal(caster, bound, settings.HealPerSecond * interval)
		if now() >= entry.Until - 0.01 then
			endLink(bound, "Expired")
			return false
		end
		return true
	end, interval, function()
		if links[bound] == entry then
			endLink(bound, "Expired")
		end
	end)
end

-- The ally the caster's Dawnlink binds, or nil.
function OstraService.LinkTargetOf(caster: Model?): Model?
	for _, entry in links do
		if entry.Caster == caster and valid(entry.Target) then
			return entry.Target
		end
	end
	return nil
end

-- ------------------------------------------------------------------ Second Sunrise

local function paySunrise(mark: SunriseMark)
	local target = mark.Target
	if not valid(target) or sunrises[target] ~= mark then
		return
	end
	sunrises[target] = nil
	local settings = mark.Definition.Sunrise
	local restored = 0
	local healed = 0
	if isAlive(target) then
		restored = CombatService.RestoreMaxHealth(target, settings.MaxHealthRestore)
		local source = if isAlive(mark.Caster) then mark.Caster else nil
		healed = CombatService.Heal(source, target, mark.Taken * settings.HealFraction)
	end
	fire("SunriseEnded", {
		Caster = mark.Caster,
		Target = target,
		Healed = healed,
		Restored = restored,
		Held = mark.Held,
		Taken = mark.Taken,
	})
end

function OstraService.Sunrise(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Sunrise
	-- required here: AbilityHandlers loads the champion services lazily, so no cycle at load time
	local AbilityHandlers = require(Services.AbilityHandlers) :: any
	local target: Model = AbilityHandlers.AllyShieldTarget(caster, context.AimPoint, settings.Range)
	local old = sunrises[target]
	local mark: SunriseMark = {
		Caster = caster,
		Target = target,
		Until = now() + settings.Duration,
		Taken = if old then old.Taken else 0,
		Held = false,
		Definition = definition,
	}
	sunrises[target] = mark
	fire("SunriseMarked", { Caster = caster, Target = target, AbilityId = definition.Id, Duration = settings.Duration })
	task.delay(settings.Duration, function()
		if not mark.Held then
			paySunrise(mark)
		end
	end)
end

-- Whether `model` carries a Second Sunrise mark (bots, tests).
function OstraService.SunriseMarked(model: Model?): boolean
	return model ~= nil and valid(model) and sunrises[model] ~= nil
end

-- ------------------------------------------------------------------ damage hooks (CombatService)

-- Dawnlink takes its share before shields; Second Sunrise records what is left.
local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or not valid(target) then
		return amount
	end
	local entry = links[target]
	if entry and not redirecting and source ~= nil and CombatService.Get(source) ~= nil and valid(source) and source ~= target
		and isAlive(entry.Caster) and now() < entry.Until
	then
		local share = amount * entry.Definition.Link.Share
		amount -= share
		redirecting = true
		-- pcall so a failing hit can never leave the redirect latch stuck on
		local ok, err = pcall(CombatService.ApplyDamage, { Target = entry.Caster, Amount = share, Source = source, AbilityId = abilityId })
		redirecting = false
		if not ok then
			warn("[OstraService] Dawnlink redirect failed:", err)
		end
		CombatService.RecordProtection(entry.Caster, share, target)
		fire("LinkShared", { Caster = entry.Caster, Target = target, Amount = share })
	end
	local mark = sunrises[target]
	if mark then
		local room = (target:GetAttribute("Health") or 0) + (target:GetAttribute("Shield") or 0)
		mark.Taken += math.min(amount, room)
	end
	return amount
end

-- A killing blow on a marked ally leaves them at 1 and the sun sets at once (paid out right after the hit).
local function guardLethal(target: Model, _source: Model?): boolean
	local mark = if valid(target) then sunrises[target] else nil
	if not mark then
		return false
	end
	if not mark.Held then
		mark.Held = true
		fire("SunriseHeld", { Caster = mark.Caster, Target = target })
		task.defer(paySunrise, mark)
	end
	return true
end

local function onDied(victim: Model, _killer: Model?)
	OstraService.EndBeam(victim, "Died")
	local casters = {}
	for caster, entry in beams do
		if entry.Target == victim then
			table.insert(casters, caster)
		end
	end
	for _, caster in casters do
		OstraService.EndBeam(caster, "Died")
	end
	local ended = {}
	for target, entry in links do
		if entry.Caster == victim or entry.Target == victim then
			table.insert(ended, target)
		end
	end
	for _, target in ended do
		endLink(target, "Died")
	end
	sunrises[victim] = nil
end

-- ------------------------------------------------------------------ Sunstep

-- Allies within PassAllies.Reach of the dash's path heal and are hasted as she reaches them.
function OstraService.Sunstep(context, origin: Vector3, destination: Vector3, duration: number)
	local caster: Model = context.Caster
	local definition = context.Definition
	local passing = definition.PassAllies
	local path = Vector3.new(destination.X - origin.X, 0, destination.Z - origin.Z)
	local length = path.Magnitude
	local direction: Vector3 = if length > 0.01 then path / length else context.Direction
	-- Trials boon Dawnfire Step: enemies on the path take damage and burn as she passes them
	local blaze = if hasBoon(caster, "OstraBlazingStep") then boonValue(caster, "OstraBlazingStep", 10) else 0
	if blaze > 0 then
		for model, record in CombatService.GetCombatants() do
			if model == caster or not record.Alive or model:GetAttribute("Objective") == true or not CombatService.CanAffect(caster, model, "Enemies") then
				continue
			end
			local offset = Vector3.new(record.Root.Position.X - origin.X, 0, record.Root.Position.Z - origin.Z)
			local along = offset:Dot(direction)
			if along < -1 or along > length + 1 or (offset - direction * math.clamp(along, 0, length)).Magnitude > passing.Reach + 1 then
				continue
			end
			local enemy: Model = model
			task.delay(definition.Dash.Startup + duration * (math.clamp(along, 0, length) / math.max(length, 0.01)), function()
				if isAlive(enemy) and isAlive(caster) then
					CombatService.ApplyDamage({ Target = enemy, Amount = blaze, Source = caster, AbilityId = definition.Id, DamageType = definition.DamageType })
					CombatService.Burn(caster, enemy, math.max(math.round(blaze * 0.3), 1), 3, definition.Id)
				end
			end)
		end
	end
	for model, record in CombatService.GetCombatants() do
		if model == caster or not record.Alive or model:GetAttribute("Objective") == true or not CombatService.CanAffect(caster, model, "Allies") then
			continue
		end
		local at = record.Root.Position
		local offset = Vector3.new(at.X - origin.X, 0, at.Z - origin.Z)
		local along = offset:Dot(direction)
		if along < -1 or along > length + 1 then
			continue
		end
		local clamped = math.clamp(along, 0, length)
		if (offset - direction * clamped).Magnitude > passing.Reach then
			continue
		end
		local ally: Model = model
		local delay = definition.Dash.Startup + duration * (clamped / math.max(length, 0.01))
		task.delay(delay, function()
			if not isAlive(ally) or not isAlive(caster) then
				return
			end
			local healed = CombatService.Heal(caster, ally, passing.Heal)
			local haste = passing.Haste
			if haste ~= nil and not CharacterStateService.Has(ally, Status.Hasted) then
				CharacterStateService.BeginHaste(ally, haste.Duration, haste.Multiplier)
				fire("Hasted", { Target = ally, AbilityId = definition.Id, Duration = haste.Duration })
			end
			fire("SunstepTouched", { Caster = caster, Target = ally, Heal = healed })
		end)
	end
end

function OstraService.Start()
	table.insert(CombatService.DamageFilters, filterDamage)
	table.insert(CombatService.LethalGuards, guardLethal)
	table.insert(CombatService.DiedListeners, onDied)
end

return OstraService
