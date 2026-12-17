-- Lyra, the Songweaver: the beat and the Waltz partner every peer reads the same way (the server, her own
-- client, the FX, the bots). Port of pantheon/scripts/shared/lyra_logic.gd.
--
-- TEMPO: a beat every Tempo.Period (0.8 s) on the server clock (workspace:GetServerTimeNow()), phased per Lyra
--   from her spawn: her attribute TempoStart (the server time she was first registered; CombatService.Register
--   sets it once per body). Beat k is at TempoStart + k * Period. A cast within Tempo.Window (0.15 s) of a beat
--   is On Beat (LyraService.Judge decides it at request time).
-- WALTZ: the partner of a swap is the living ally (never Lyra) within Waltz.CursorReach of the aim point and
--   Waltz.Range of her, nearest the cursor, in sight; not Unstoppable, Burrowed, Dashing, Rolling, a summon,
--   a decoy or the orb. Rooted / Frozen / Stunned / trapped allies are eligible (the swap is how she rescues
--   them).
-- Everything here reads replicated state only (attributes, the Combatant tag), so the client's prediction
-- and the server's decision agree whenever both see the same world.

local CollectionService = game:GetService("CollectionService")

local Shared = script.Parent.Parent
local Config = require(Shared.Config)
local ChampionDefinitions = require(Shared.ChampionDefinitions)
local ArenaQuery = require(Shared.Util.ArenaQuery)

local LyraLogic = {}

local PERIOD = 0.8
local WINDOW = 0.15
local BONUS = 0.3

local function now(): number
	return workspace:GetServerTimeNow()
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Lyra's Passive.Tempo settings (Period, Window, Bonus, NetSlack, LatencyCap).
function LyraLogic.Tempo(): { [string]: any }
	local lyra = ChampionDefinitions.Lyra
	local passive = lyra and lyra.Passive
	return (passive and passive.Tempo) or {}
end

function LyraLogic.Period(): number
	return math.max(LyraLogic.Tempo().Period or PERIOD, 0.05)
end

function LyraLogic.Window(): number
	return LyraLogic.Tempo().Window or WINDOW
end

function LyraLogic.Bonus(): number
	return LyraLogic.Tempo().Bonus or BONUS
end

-- The beat phase origin of this Lyra (server time of beat 0); 0 when unknown.
function LyraLogic.StartOf(model: Instance?): number
	if typeof(model) ~= "Instance" then
		return 0
	end
	local start = (model :: Instance):GetAttribute("TempoStart")
	return if typeof(start) == "number" then start else 0
end

-- Signed seconds from time `t` (server clock) to the nearest beat (negative: the beat is still to come).
function LyraLogic.BeatOffset(model: Instance?, t: number): number
	local p = LyraLogic.Period()
	local x = (t - LyraLogic.StartOf(model)) % p -- Luau's % is floored: always in [0, p)
	return if x <= p * 0.5 then x else x - p
end

-- Seconds from `t` until the next beat (0 exactly on one).
function LyraLogic.NextBeatIn(model: Instance?, t: number): number
	local p = LyraLogic.Period()
	local x = (t - LyraLogic.StartOf(model)) % p
	return if x < 1e-6 then 0 else p - x
end

-- Beat number at `t` (the nearest one).
function LyraLogic.BeatIndex(model: Instance?, t: number): number
	return math.round((t - LyraLogic.StartOf(model)) / LyraLogic.Period())
end

-- Whether time `t` is within `slack` (+ the window) of a beat.
function LyraLogic.OnBeat(model: Instance?, t: number, slack: number?): boolean
	return math.abs(LyraLogic.BeatOffset(model, t)) <= LyraLogic.Window() + (slack or 0)
end

-- Whether a status (CharacterStateService's Status_<Name> end-time attribute) is running on `model`.
local function statusActive(model: Instance, status: string): boolean
	local ends = model:GetAttribute("Status_" .. status)
	return typeof(ends) == "number" and ends > now()
end

local function alive(model: Instance): boolean
	if not model.Parent or model:GetAttribute("Dead") == true then
		return false
	end
	local health = model:GetAttribute("Health")
	return typeof(health) ~= "number" or health > 0
end

-- Who a Waltz cast at `aimPoint` swaps with (or nil: the fallback dash).
function LyraLogic.WaltzPartner(caster: Model?, origin: Vector3, aimPoint: Vector3, definition): Model?
	if typeof(caster) ~= "Instance" or not (caster :: Model).Parent then
		return nil
	end
	local w = (definition and definition.Waltz) or {}
	local reach = w.CursorReach or 15
	local range = w.Range or 20
	local team = (caster :: Model):GetAttribute("TeamId")
	local height = Vector3.new(0, Config.Arena.FloorY + Config.Combat.ProjectileHeight, 0)
	local best: Model? = nil
	local bestDistance = math.huge
	for _, instance in CollectionService:GetTagged("Combatant") do
		if instance == caster or not instance:IsA("Model") or not alive(instance) then
			continue
		end
		if team == nil or instance:GetAttribute("TeamId") ~= team then
			continue
		end
		if instance:GetAttribute("Summon") == true or instance:GetAttribute("Objective") == true or instance:GetAttribute("Decoy") ~= nil then
			continue
		end
		if statusActive(instance, "Unstoppable") or statusActive(instance, "Burrowed") or statusActive(instance, "Dashing")
			or statusActive(instance, "Rolling")
		then
			continue
		end
		local root = instance:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			continue
		end
		local position = root.Position
		local fromMe = flat(position - origin).Magnitude
		local fromAim = flat(position - aimPoint).Magnitude
		if fromMe > range or fromAim > reach or fromAim >= bestDistance then
			continue
		end
		if ArenaQuery.IsBlocked(flat(origin) + height, flat(position) + height) then
			continue
		end
		best = instance :: Model
		bestDistance = fromAim
	end
	return best
end

return LyraLogic
